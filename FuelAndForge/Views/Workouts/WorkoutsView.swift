import HealthKit
import SwiftData
import SwiftUI

struct WorkoutsView: View {
    @Environment(\.modelContext) private var modelContext
    let healthKitManager: HealthKitManager

    @State private var selectedFilterName: String = "All"
    @State private var inspectedWorkout: WorkoutSummary?

    private var distinctTypes: [String] {
        let names = Set(healthKitManager.recentWorkouts.map(\.displayName)).sorted()
        return names.count > 1 ? (["All"] + names) : []
    }

    private var filteredWorkouts: [WorkoutSummary] {
        guard selectedFilterName != "All" else { return healthKitManager.recentWorkouts }
        return healthKitManager.recentWorkouts.filter { $0.displayName == selectedFilterName }
    }

    private var thisWeekSummary: (sessions: Int, minutes: Int, activeKcal: Int) {
        let cal = Calendar.autoupdatingCurrent
        let weekKeys = Set(WeekCalendarHelper.weekDayKeys(containing: DayKey.today(), weekStartsOnMonday: false, calendar: cal))
        let weekWorkouts = healthKitManager.recentWorkouts.filter { weekKeys.contains($0.dayKey) }
        // R-15: Overlap deduplication prevents Apple Watch + Strava double-counting weekly totals
        let deduped = WorkoutDeduplicator.deduplicateForTotals(weekWorkouts)
        let mins = Int((deduped.reduce(0.0) { $0 + $1.durationSeconds } / 60.0).rounded())
        let cals = Int(deduped.compactMap(\.activeCaloriesKcal).reduce(0, +).rounded())
        return (deduped.count, mins, cals)
    }

    private var groupedSections: [(title: String, items: [WorkoutSummary])] {
        let cal = Calendar.autoupdatingCurrent
        let today = Date()
        let currentWeek = cal.dateInterval(of: .weekOfYear, for: today)
        let lastWeekDate = cal.date(byAdding: .weekOfYear, value: -1, to: today) ?? today
        let lastWeek = cal.dateInterval(of: .weekOfYear, for: lastWeekDate)

        var order: [String] = []
        var groups: [String: [WorkoutSummary]] = [:]

        for w in filteredWorkouts {
            let sectionTitle: String
            if let cw = currentWeek, cw.contains(w.startDate) {
                sectionTitle = "This Week"
            } else if let lw = lastWeek, lw.contains(w.startDate) {
                sectionTitle = "Last Week"
            } else {
                sectionTitle = w.startDate.formatted(.dateTime.month(.wide).year())
            }
            if groups[sectionTitle] == nil { order.append(sectionTitle) }
            groups[sectionTitle, default: []].append(w)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    var body: some View {
        Group {
            if healthKitManager.authState == .notDetermined {
                ContentUnavailableView {
                    Label("Connect Apple Health", systemImage: "heart.text.square")
                } description: {
                    Text("Fuel & Forge reads your Apple Watch workouts automatically—no manual workout entry required.")
                } actions: {
                    Button("Connect Apple Health") {
                        Task { await healthKitManager.requestAuthorization(modelContext: modelContext) }
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else if healthKitManager.recentWorkouts.isEmpty {
                ContentUnavailableView {
                    Label("No Workouts Found", systemImage: "figure.run")
                } description: {
                    Text("Workouts recorded on your Apple Watch or synced to Apple Health over the last 90 days will appear here automatically. If you expect workouts, verify read access in Apple Health → Sharing → Apps → Fuel & Forge.")
                } actions: {
                    Button("Refresh") {
                        Task { await healthKitManager.refreshIfNeeded(force: true, modelContext: modelContext) }
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                List {
                    Section {
                        HStack(spacing: 0) {
                            summaryStat(title: "This Week", value: "\(thisWeekSummary.sessions)", subtitle: "sessions")
                            Divider().frame(height: 36)
                            summaryStat(title: "Duration", value: formatDuration(TimeInterval(thisWeekSummary.minutes * 60)), subtitle: "total")
                            Divider().frame(height: 36)
                            summaryStat(title: "Active Burn", value: "\(thisWeekSummary.activeKcal)", subtitle: "kcal")
                        }
                        .padding(.vertical, 6)
                    }

                    if !distinctTypes.isEmpty {
                        Section {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(distinctTypes, id: \.self) { name in
                                        let isSelected = (selectedFilterName == name)
                                        Button {
                                            selectedFilterName = name
                                        } label: {
                                            Text(name)
                                                .font(.caption.weight(.semibold))
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 6)
                                                .background(
                                                    Capsule().fill(isSelected ? Color.accentColor : Color(.tertiarySystemFill))
                                                )
                                                .foregroundStyle(isSelected ? .white : .primary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                        }
                    }

                    ForEach(groupedSections, id: \.title) { section in
                        Section(section.title) {
                            ForEach(section.items) { workout in
                                Button {
                                    inspectedWorkout = workout
                                } label: {
                                    WorkoutRowView(workout: workout)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Section {
                        EmptyView()
                    } footer: {
                        Text("Synced from Apple Health · Read-only")
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable {
                    await healthKitManager.refreshIfNeeded(force: true, modelContext: modelContext)
                }
            }
        }
        .navigationTitle("Workouts")
        .sheet(item: $inspectedWorkout) { workout in
            WorkoutDetailSheet(workout: workout)
        }
    }

    private func summaryStat(title: String, value: String, subtitle: String) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.system(.headline, design: .rounded).weight(.bold)).monospacedDigit()
            Text(subtitle).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let totalMinutes = Int((seconds / 60).rounded())
        let h = totalMinutes / 60
        let m = totalMinutes % 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }
}

private struct WorkoutRowView: View {
    let workout: WorkoutSummary

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: workout.symbolName)
                .font(.body.weight(.semibold))
                .foregroundStyle(.green)
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color.green.opacity(0.15)))

            VStack(alignment: .leading, spacing: 3) {
                Text(workout.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(workout.startDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 3) {
                Text("\(max(1, Int((workout.durationSeconds / 60).rounded()))) min")
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .monospacedDigit()

                HStack(spacing: 6) {
                    if let cals = workout.activeCaloriesKcal {
                        Text("\(Int(cals.rounded())) kcal")
                    }
                    if let hr = workout.averageHeartRateBPM {
                        Text("♥ \(Int(hr.rounded()))")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
        }
        .padding(.vertical, 2)
    }
}

private struct WorkoutDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let workout: WorkoutSummary

    var body: some View {
        NavigationStack {
            List {
                Section("Summary") {
                    LabeledContent("Activity", value: workout.displayName)
                    LabeledContent("Started", value: workout.startDate.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Ended", value: workout.endDate.formatted(date: .omitted, time: .shortened))
                    LabeledContent("Duration", value: "\(max(1, Int((workout.durationSeconds / 60).rounded()))) min")
                }

                Section("Metrics") {
                    if let cals = workout.activeCaloriesKcal {
                        LabeledContent("Active Energy", value: "\(Int(cals.rounded())) kcal")
                    }
                    if let avgHR = workout.averageHeartRateBPM {
                        LabeledContent("Average Heart Rate", value: "\(Int(avgHR.rounded())) bpm")
                    }
                    if let maxHR = workout.maxHeartRateBPM {
                        LabeledContent("Peak Heart Rate", value: "\(Int(maxHR.rounded())) bpm")
                    }
                    if let meters = workout.totalDistanceMeters, meters > 0 {
                        let miles = meters / 1609.344
                        LabeledContent("Distance", value: String(format: "%.2f mi", miles))
                    }
                }

                Section("Source") {
                    LabeledContent("Recorded By", value: workout.sourceName)
                }
            }
            .navigationTitle(workout.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
