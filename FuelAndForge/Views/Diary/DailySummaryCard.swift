import SwiftUI

struct DailySummaryCard: View {
    let target: ResolvedDayTarget
    let loggedCalories: Double
    let loggedProtein: Double
    let loggedCarbs: Double
    let loggedFat: Double
    let isIntentionalFast: Bool
    let onStepDay: (Int) -> Void

    @State private var showConsumed: Bool = false

    private var isInGreenZone: Bool {
        target.isWithinGreenTolerance(loggedCalories: loggedCalories)
    }

    private var ringProgress: Double {
        guard target.calories > 0 else { return 0 }
        return min(1.0, loggedCalories / Double(target.calories))
    }

    private var remainingCalories: Int {
        target.calories - Int(loggedCalories.rounded())
    }

    var body: some View {
        HStack(spacing: 18) {
            // Left: Interactive Calorie Progress Ring
            Button {
                withAnimation(.snappy(duration: 0.22)) {
                    showConsumed.toggle()
                }
            } label: {
                ZStack {
                    if isIntentionalFast && loggedCalories == 0 {
                        Circle()
                            .stroke(Color.indigo.opacity(0.72), style: StrokeStyle(lineWidth: 10, dash: [7, 5]))
                        VStack(spacing: 2) {
                            Image(systemName: "moon.stars.fill")
                                .font(.subheadline)
                                .foregroundStyle(.indigo)
                            Text("Fast Day")
                                .font(.system(.subheadline, design: .rounded).weight(.bold))
                            Text("0 kcal")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Circle()
                            .stroke(ringColor.opacity(0.18), lineWidth: 11)
                        Circle()
                            .trim(from: 0, to: ringProgress)
                            .stroke(ringColor, style: StrokeStyle(lineWidth: 11, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.spring(response: 0.45, dampingFraction: 0.8), value: ringProgress)
                            .animation(.spring(response: 0.45, dampingFraction: 0.8), value: isInGreenZone)

                        VStack(spacing: 2) {
                            if showConsumed {
                                Text("\(Int(loggedCalories.rounded()))")
                                    .font(.system(.title3, design: .rounded).weight(.bold))
                                    .monospacedDigit()
                                    .contentTransition(.numericText())
                                Text("of \(target.calories)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            } else if remainingCalories >= 0 {
                                Text("\(remainingCalories)")
                                    .font(.system(.title3, design: .rounded).weight(.bold))
                                    .monospacedDigit()
                                    .contentTransition(.numericText())
                                Text("kcal left")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("+\(abs(remainingCalories))")
                                    .font(.system(.title3, design: .rounded).weight(.bold))
                                    .monospacedDigit()
                                    .contentTransition(.numericText())
                                Text("kcal over")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(width: 116, height: 116)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Calorie ring, tap to switch remaining and consumed")

            // Right: Strictly Protein / Carbs / Fat Progress Bars
            VStack(spacing: 12) {
                MacroProgressBarRow(
                    title: "Protein",
                    current: loggedProtein,
                    target: target.proteinGrams,
                    color: .blue
                )
                MacroProgressBarRow(
                    title: "Carbs",
                    current: loggedCarbs,
                    target: target.carbsGrams,
                    color: .teal
                )
                MacroProgressBarRow(
                    title: "Fat",
                    current: loggedFat,
                    target: target.fatGrams,
                    color: .purple
                )
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        // R-16: Horizontal day-stepping restricted strictly to the Summary Card (never on MealSlotsList)
        .gesture(
            DragGesture(minimumDistance: 36)
                .onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
                    if value.translation.width < -36 {
                        onStepDay(1)
                    } else if value.translation.width > 36 {
                        onStepDay(-1)
                    }
                }
        )
        .sensoryFeedback(.success, trigger: isInGreenZone)
    }

    private var ringColor: Color {
        if isInGreenZone { return .green }
        return .orange
    }
}

private struct MacroProgressBarRow: View {
    let title: String
    let current: Double
    let target: Int
    let color: Color

    private var ratio: Double {
        guard target > 0 else { return 0 }
        return min(1.0, current / Double(target))
    }

    private var remaining: Int {
        target - Int(current.rounded())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text("\(Int(current.rounded())) / \(target)g")
                    .font(.system(.caption, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                Text(remaining >= 0 ? "· \(remaining)g left" : "· +\(abs(remaining))g")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(color.opacity(0.18))
                    Capsule()
                        .fill(color)
                        .frame(width: max(0, geo.size.width * ratio))
                        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: ratio)
                }
            }
            .frame(height: 7)
        }
    }
}

// MARK: - Structurally Isolated Display-Only Watch Activity Strip

struct WatchActivityStrip: View {
    let authState: HealthKitAuthState
    let activity: DailyActivitySummary?
    let onConnectHealthKit: () -> Void

    @State private var showInfoPopover = false

    var body: some View {
        Group {
            if authState == .notDetermined {
                Button(action: onConnectHealthKit) {
                    HStack(spacing: 8) {
                        Image(systemName: "applewatch")
                            .foregroundStyle(.secondary)
                        Text("Connect Apple Health for Watch activity")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("Connect")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.blue)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    showInfoPopover = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "applewatch")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 4) {
                            Image(systemName: "flame.fill")
                                .font(.caption)
                                .foregroundStyle(.pink.opacity(0.8))
                            Text("\(Int((activity?.activeCaloriesKcal ?? 0).rounded())) kcal")
                                .font(.system(.caption, design: .rounded).weight(.semibold))
                                .monospacedDigit()
                            Text("Active")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        HStack(spacing: 4) {
                            Image(systemName: "figure.run")
                                .font(.caption)
                                .foregroundStyle(.green.opacity(0.8))
                            Text("\(Int((activity?.exerciseMinutes ?? 0).rounded())) min")
                                .font(.system(.caption, design: .rounded).weight(.semibold))
                                .monospacedDigit()
                        }

                        Spacer()

                        HStack(spacing: 4) {
                            Text("Display only")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                            Image(systemName: "info.circle")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showInfoPopover) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Display-Only Watch Activity", systemImage: "applewatch")
                            .font(.headline)
                        Text("Apple Watch active burn and exercise minutes are shown for daily context only and are never added back into your remaining calories. Your Adaptive TDEE in Trends automatically learns your true expenditure over time.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                    .frame(maxWidth: 320)
                    .presentationCompactAdaptation(.popover)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color(.separator).opacity(0.35), style: StrokeStyle(lineWidth: 0.75, dash: [4, 3]))
        )
    }
}
