import Charts
import SwiftUI

struct MacroTrendsCard: View {
    enum RangeMode: String, CaseIterable, Identifiable {
        case week = "Week"
        case month = "Month"
        var id: String { rawValue }
    }

    enum MetricKind: String, CaseIterable, Identifiable {
        case calories = "Calories"
        case protein = "Protein"
        case carbs = "Carbs"
        case fat = "Fat"
        var id: String { rawValue }

        var unit: String { self == .calories ? "kcal" : "g" }

        var tint: Color {
            switch self {
            case .calories: return .orange
            case .protein: return .blue
            case .carbs: return .teal
            case .fat: return .purple
            }
        }
    }

    struct BarDatum: Identifiable {
        let dayKey: String
        let date: Date
        let shortLabel: String
        let value: Double
        let target: ResolvedDayTarget
        let isIntentionalFast: Bool
        let isLogged: Bool
        var id: String { dayKey }
    }

    let settings: AppSettings
    let entriesByDay: [String: [FoodEntry]]
    let statusesByDay: [String: DayStatus]
    let onOpenDay: (String) -> Void

    @State private var rangeMode: RangeMode = .week
    @State private var metric: MetricKind = .calories
    @State private var periodOffset: Int = 0 // 0 = current week/month, -1 = previous, etc.
    @State private var selectedBarKey: String?

    private var anchorKey: String {
        let today = DayKey.today()
        if rangeMode == .week {
            return DayKey.adding(days: periodOffset * 7, to: today) ?? today
        } else {
            let cal = Calendar.autoupdatingCurrent
            guard let todayDate = DayKey.date(from: today, calendar: cal),
                  let shifted = cal.date(byAdding: .month, value: periodOffset, to: todayDate) else {
                return today
            }
            return DayKey.from(shifted, calendar: cal)
        }
    }

    private var periodDayKeys: [String] {
        switch rangeMode {
        case .week:
            return WeekCalendarHelper.weekDayKeys(
                containing: anchorKey,
                weekStartsOnMonday: settings.weekStartsOnMonday
            )
        case .month:
            return WeekCalendarHelper.monthDayKeys(containing: anchorKey)
        }
    }

    private var periodTitle: String {
        guard let first = periodDayKeys.first.flatMap({ DayKey.date(from: $0) }),
              let last = periodDayKeys.last.flatMap({ DayKey.date(from: $0) }) else { return "" }
        if rangeMode == .month {
            return first.formatted(.dateTime.month(.wide).year())
        }
        return "\(first.formatted(.dateTime.month(.abbreviated).day())) – \(last.formatted(.dateTime.month(.abbreviated).day()))"
    }

    private var barData: [BarDatum] {
        periodDayKeys.map { key in
            let entries = entriesByDay[key] ?? []
            let status = statusesByDay[key]
            let target = status?.resolvedTarget(fallback: settings) ?? settings.resolvedTarget
            let totalCals = entries.reduce(0.0) { $0 + $1.calories }
            let val: Double
            switch metric {
            case .calories: val = totalCals
            case .protein:  val = entries.reduce(0.0) { $0 + $1.proteinGrams }
            case .carbs:    val = entries.reduce(0.0) { $0 + $1.carbsGrams }
            case .fat:      val = entries.reduce(0.0) { $0 + $1.fatGrams }
            }
            let isFast = (totalCals == 0) && (status?.isIntentionalFast ?? false)
            let label = rangeMode == .week
                ? WeekCalendarHelper.shortWeekdayLetter(for: key)
                : "\(WeekCalendarHelper.dayNumber(for: key))"
            return BarDatum(
                dayKey: key,
                date: DayKey.date(from: key) ?? Date(),
                shortLabel: label,
                value: val,
                target: target,
                isIntentionalFast: isFast,
                isLogged: totalCals > 0
            )
        }
    }

    private var targetLineValue: Double {
        let t = settings.resolvedTarget
        switch metric {
        case .calories: return Double(t.calories)
        case .protein:  return Double(t.proteinGrams)
        case .carbs:    return Double(t.carbsGrams)
        case .fat:      return Double(t.fatGrams)
        }
    }

    private var inspectedDatum: BarDatum? {
        guard let selectedBarKey else { return nil }
        return barData.first { $0.dayKey == selectedBarKey }
    }

    private var periodAverage: Int {
        let valid = barData.filter { $0.isLogged || $0.isIntentionalFast }
        guard !valid.isEmpty else { return 0 }
        let sum = valid.reduce(0.0) { $0 + $1.value }
        return Int((sum / Double(valid.count)).rounded())
    }

    private var greenDaysCount: Int {
        barData.filter { $0.isLogged && $0.target.isWithinGreenTolerance(loggedCalories: entriesByDay[$0.dayKey]?.reduce(0) { $0 + $1.calories } ?? 0) }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 1. Top Control Row: Week | Month + Period Nav
            HStack {
                Picker("Range", selection: $rangeMode) {
                    ForEach(RangeMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
                .onChange(of: rangeMode) { _, _ in
                    periodOffset = 0
                    selectedBarKey = nil
                }

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        periodOffset -= 1
                        selectedBarKey = nil
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.caption.weight(.bold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)

                    Text(periodTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()

                    Button {
                        periodOffset = min(0, periodOffset + 1)
                        selectedBarKey = nil
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .disabled(periodOffset >= 0)
                    .opacity(periodOffset >= 0 ? 0.35 : 1)
                }
            }

            // 2. Metric Pills: Calories | Protein | Carbs | Fat
            HStack(spacing: 6) {
                ForEach(MetricKind.allCases) { kind in
                    let isSelected = (metric == kind)
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { metric = kind }
                    } label: {
                        Text(kind.rawValue)
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(isSelected ? kind.tint.opacity(0.18) : Color(.tertiarySystemFill))
                            )
                            .foregroundStyle(isSelected ? kind.tint : .secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            // 3. Apple Wallet Dynamic Readout Header
            HStack(alignment: .firstTextBaseline) {
                if let inspected = inspectedDatum {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(WeekCalendarHelper.navTitle(for: inspected.dayKey))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(inspected.isIntentionalFast ? "Fast Day (0 \(metric.unit))" : "\(Int(inspected.value.rounded())) \(metric.unit)")
                                .font(.system(.title2, design: .rounded).weight(.bold))
                                .monospacedDigit()
                            if metric == .calories && inspected.isLogged && inspected.target.isWithinGreenTolerance(loggedCalories: inspected.value) {
                                Text("On Target")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.green.opacity(0.18)))
                                    .foregroundStyle(.green)
                            }
                        }
                    }
                    Spacer()
                    Button("Open Day") {
                        onOpenDay(inspected.dayKey)
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(rangeMode.rawValue) Daily Average")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(periodAverage) \(metric.unit)")
                                .font(.system(.title2, design: .rounded).weight(.bold))
                                .monospacedDigit()
                            if metric == .calories {
                                Text("· \(greenDaysCount)/\(barData.count) green")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.green)
                                    .monospacedDigit()
                            }
                        }
                    }
                    Spacer()
                    Text("Target \(Int(targetLineValue.rounded())) \(metric.unit)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            // 4. Swift Charts Interactive Bar Graph
            Chart {
                if metric == .calories {
                    let t = settings.resolvedTarget
                    RectangleMark(
                        yStart: .value("TolLow", Double(t.greenLowerBound)),
                        yEnd: .value("TolHigh", Double(t.greenUpperBound))
                    )
                    .foregroundStyle(Color.green.opacity(0.08))
                }

                RuleMark(y: .value("Target", targetLineValue))
                    .lineStyle(StrokeStyle(lineWidth: 1.4, dash: [5, 4]))
                    .foregroundStyle(.secondary.opacity(0.75))

                ForEach(barData) { item in
                    let isDimmed = (selectedBarKey != nil && selectedBarKey != item.dayKey)
                    let displayVal = item.isIntentionalFast ? max(targetLineValue * 0.04, 1.0) : item.value

                    BarMark(
                        x: .value("Day", item.dayKey),
                        y: .value(metric.rawValue, displayVal)
                    )
                    .cornerRadius(rangeMode == .week ? 6 : 3)
                    .foregroundStyle(barColor(for: item).opacity(isDimmed ? 0.30 : 1.0))
                }

                if let selectedBarKey {
                    RuleMark(x: .value("Selected", selectedBarKey))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                        .foregroundStyle(.secondary.opacity(0.5))
                }
            }
            .chartXSelection(value: $selectedBarKey)
            .chartXAxis {
                AxisMarks(values: xAxisKeys) { value in
                    AxisValueLabel {
                        if let key = value.as(String.self) {
                            Text(rangeMode == .week
                                 ? WeekCalendarHelper.shortWeekdayLetter(for: key)
                                 : "\(WeekCalendarHelper.dayNumber(for: key))")
                                .font(.caption2)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 4))
            }
            .frame(height: 195)
            .sensoryFeedback(.selection, trigger: selectedBarKey)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var xAxisKeys: [String] {
        if rangeMode == .week { return periodDayKeys }
        let wantedDays: Set<Int> = [1, 8, 15, 22, 29]
        return periodDayKeys.filter { wantedDays.contains(WeekCalendarHelper.dayNumber(for: $0)) }
    }

    private func barColor(for item: BarDatum) -> Color {
        if item.isIntentionalFast { return .indigo }
        if !item.isLogged { return .clear }
        if metric == .calories {
            return item.target.isWithinGreenTolerance(loggedCalories: item.value)
                ? .green
                : Color.orange.opacity(0.80)
        }
        return metric.tint
    }
}
