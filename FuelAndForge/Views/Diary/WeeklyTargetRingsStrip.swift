import SwiftUI

struct WeeklyTargetRingsStrip: View {
    @Binding var selectedDayKey: String
    let weekStartsOnMonday: Bool
    let settings: AppSettings
    let entriesByDay: [String: [FoodEntry]]
    let statusesByDay: [String: DayStatus]

    private var todayKey: String { DayKey.today() }

    private var weekDays: [String] {
        WeekCalendarHelper.weekDayKeys(
            containing: selectedDayKey,
            weekStartsOnMonday: weekStartsOnMonday
        )
    }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                shiftWeek(by: -7)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Previous Week")

            HStack(spacing: 0) {
                ForEach(weekDays, id: \.self) { dayKey in
                    let isSelected = (dayKey == selectedDayKey)
                    let state = computeRingState(for: dayKey)

                    Button {
                        withAnimation(.snappy(duration: 0.25)) {
                            selectedDayKey = dayKey
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Text(WeekCalendarHelper.shortWeekdayLetter(for: dayKey))
                                .font(.caption2.weight(isSelected ? .bold : .medium))
                                .foregroundStyle(isSelected ? .primary : .secondary)

                            ZStack {
                                ringGraphic(for: state)
                                    .frame(width: 30, height: 30)

                                if case .intentionalFast = state {
                                    Image(systemName: "moon.stars.fill")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Color.indigo)
                                } else {
                                    Text("\(WeekCalendarHelper.dayNumber(for: dayKey))")
                                        .font(.system(size: 12, weight: isSelected ? .bold : .medium, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(dayNumberColor(for: state, isSelected: isSelected))
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(isSelected ? Color(.secondarySystemFill) : .clear)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(accessibilityText(for: dayKey, state: state))
                }
            }

            Button {
                shiftWeek(by: 7)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next Week")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 36)
                .onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
                    if value.translation.width < -36 {
                        shiftWeek(by: 7)
                    } else if value.translation.width > 36 {
                        shiftWeek(by: -7)
                    }
                }
        )
        .sensoryFeedback(.selection, trigger: selectedDayKey)
    }

    private func shiftWeek(by days: Int) {
        if let shifted = DayKey.adding(days: days, to: selectedDayKey) {
            withAnimation(.snappy(duration: 0.25)) {
                selectedDayKey = shifted
            }
        }
    }

    private func computeRingState(for dayKey: String) -> DayRingState {
        let dayEntries = entriesByDay[dayKey] ?? []
        let loggedKcal = dayEntries.reduce(0.0) { $0 + $1.calories }
        let status = statusesByDay[dayKey]
        let target = status?.resolvedTarget(fallback: settings) ?? settings.resolvedTarget
        return MacroTargetCalculator.ringState(
            dayKey: dayKey,
            todayKey: todayKey,
            loggedCalories: loggedKcal,
            isIntentionalFast: status?.isIntentionalFast ?? false,
            target: target
        )
    }

    @ViewBuilder
    private func ringGraphic(for state: DayRingState) -> some View {
        switch state {
        case .targetMet(let progress):
            ZStack {
                Circle()
                    .stroke(Color.green.opacity(0.22), lineWidth: 3.5)
                Circle()
                    .trim(from: 0, to: max(0.08, progress))
                    .stroke(Color.green, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }

        case .loggedOutsideTolerance(let progress, _):
            ZStack {
                Circle()
                    .stroke(Color.orange.opacity(0.18), lineWidth: 3.5)
                Circle()
                    .trim(from: 0, to: max(0.08, progress))
                    .stroke(Color.orange.opacity(0.82), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }

        case .intentionalFast:
            Circle()
                .stroke(Color.indigo.opacity(0.75), style: StrokeStyle(lineWidth: 3, dash: [4, 2.5]))

        case .unlogged:
            Circle()
                .stroke(Color(.tertiaryLabel).opacity(0.5), style: StrokeStyle(lineWidth: 2, dash: [3, 3]))

        case .future:
            Circle()
                .stroke(Color(.quaternaryLabel).opacity(0.6), lineWidth: 2)
        }
    }

    private func dayNumberColor(for state: DayRingState, isSelected: Bool) -> Color {
        if isSelected { return .primary }
        switch state {
        case .targetMet, .loggedOutsideTolerance: return .primary
        case .intentionalFast: return .indigo
        case .unlogged: return .secondary
        case .future: return Color(.tertiaryLabel)
        }
    }

    private func accessibilityText(for dayKey: String, state: DayRingState) -> String {
        let label = WeekCalendarHelper.navTitle(for: dayKey)
        switch state {
        case .targetMet: return "\(label), target met"
        case .loggedOutsideTolerance: return "\(label), logged outside tolerance"
        case .intentionalFast: return "\(label), intentional fast day"
        case .unlogged: return "\(label), unlogged"
        case .future: return "\(label), future day"
        }
    }
}
