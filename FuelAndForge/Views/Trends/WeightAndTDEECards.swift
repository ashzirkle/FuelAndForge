import Charts
import SwiftData
import SwiftUI

// MARK: - 1. Scale Weight vs. Smoothed EMA Trend Weight Card

struct WeightTrendCard: View {
    enum WindowDays: Int, CaseIterable, Identifiable {
        case d14 = 14
        case d30 = 30
        case d90 = 90
        var id: Int { rawValue }
        var label: String { "\(rawValue)D" }
    }

    let trendPoints: [TrendWeightPoint]
    let weightUnit: WeightUnit

    @State private var windowDays: WindowDays = .d30
    @State private var selectedDate: Date?

    private var visiblePoints: [TrendWeightPoint] {
        let cutoff = DayKey.adding(days: -(windowDays.rawValue - 1), to: DayKey.today()) ?? ""
        return trendPoints.filter { $0.dayKey >= cutoff }
    }

    private var latestPoint: TrendWeightPoint? { visiblePoints.last ?? trendPoints.last }
    private var latestScalePoint: TrendWeightPoint? { trendPoints.last { $0.scaleWeightKg != nil } }

    private var weeklyRateText: String? {
        guard visiblePoints.count >= 8,
              let last = visiblePoints.last,
              let prev = visiblePoints.dropLast(7).last else { return nil }
        let deltaKg = last.trendWeightKg - prev.trendWeightKg
        let deltaUnit = weightUnit.fromKilograms(deltaKg)
        let sign = deltaUnit >= 0 ? "+" : ""
        return String(format: "%@%.1f %@/wk", sign, deltaUnit, weightUnit.unitLabel)
    }

    private var inspectedPoint: TrendWeightPoint? {
        guard let selectedDate else { return nil }
        return visiblePoints.min {
            abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate))
        }
    }

    private var yDomain: ClosedRange<Double> {
        let vals = visiblePoints.flatMap { p -> [Double] in
            var arr = [weightUnit.fromKilograms(p.trendWeightKg)]
            if let s = p.scaleWeightKg { arr.append(weightUnit.fromKilograms(s)) }
            return arr
        }
        guard let minVal = vals.min(), let maxVal = vals.max() else { return 100...200 }
        let pad = max(1.0, (maxVal - minVal) * 0.15)
        return (minVal - pad)...(maxVal + pad)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Weight Trend")
                    .font(.headline)
                Spacer()
                Picker("Window", selection: $windowDays) {
                    ForEach(WindowDays.allCases) { w in
                        Text(w.label).tag(w)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 155)
            }

            if visiblePoints.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "scalemass")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("No Weight Data Yet")
                        .font(.subheadline.weight(.semibold))
                    Text("Weigh-ins from Fitdays / Apple Health or imported Fitdays screenshots will plot your Scale vs. Smoothed Trend Weight here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            } else {
                // Header Readout
                HStack(alignment: .firstTextBaseline) {
                    if let inspected = inspectedPoint {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(WeekCalendarHelper.navTitle(for: inspected.dayKey))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text("Trend \(weightUnit.formatted(inspected.trendWeightKg))")
                                .font(.system(.title3, design: .rounded).weight(.bold))
                                .monospacedDigit()
                        }
                        Spacer()
                        if let scale = inspected.scaleWeightKg {
                            Text("Scale \(weightUnit.formatted(scale))")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    } else if let latest = latestPoint {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Smoothed Trend")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(weightUnit.formatted(latest.trendWeightKg))
                                    .font(.system(.title2, design: .rounded).weight(.bold))
                                    .monospacedDigit()
                                if let rate = weeklyRateText {
                                    Text(rate)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            }
                        }
                        Spacer()
                        if let scalePt = latestScalePoint, let scaleKg = scalePt.scaleWeightKg {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("Latest Scale")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(weightUnit.formatted(scaleKg))
                                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                                    .monospacedDigit()
                            }
                        }
                    }
                }

                // Chart: Low-contrast Scale PointMarks + Bold Segmented EMA Trend LineMark
                Chart {
                    ForEach(visiblePoints) { pt in
                        LineMark(
                            x: .value("Date", pt.date),
                            y: .value("Trend", weightUnit.fromKilograms(pt.trendWeightKg)),
                            series: .value("Segment", pt.segmentID)
                        )
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 2.8, lineCap: .round))
                        .foregroundStyle(Color.accentColor)

                        if let scaleKg = pt.scaleWeightKg {
                            PointMark(
                                x: .value("Date", pt.date),
                                y: .value("Scale", weightUnit.fromKilograms(scaleKg))
                            )
                            .symbolSize(24)
                            .foregroundStyle(Color.secondary.opacity(0.45))
                        }
                    }

                    if let inspected = inspectedPoint {
                        RuleMark(x: .value("Selected", inspected.date))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                            .foregroundStyle(.secondary.opacity(0.5))
                    }
                }
                .chartYScale(domain: yDomain)
                .chartXSelection(value: $selectedDate)
                .frame(height: 185)
                .sensoryFeedback(.selection, trigger: inspectedPoint?.dayKey)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }
}

// MARK: - 2. Adaptive TDEE Card (21-Day Rolling, 4 Confidence States + Partial-Log Review)

struct AdaptiveTDEECard: View {
    @Environment(\.modelContext) private var modelContext

    let series: AdaptiveTDEESeries
    let settings: AppSettings
    let onOpenDay: (String) -> Void

    @State private var showMethodologySheet = false

    private var latest: AdaptiveTDEEResult { series.latest }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Adaptive TDEE")
                    .font(.headline)
                Spacer()
                confidencePill
                Button {
                    showMethodologySheet = true
                } label: {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            switch latest.confidence {
            case .insufficientData(let validDays, let reqDays, let weighIns, let reqWeighIns):
                VStack(alignment: .leading, spacing: 8) {
                    Text("Calibrating Your True Expenditure")
                        .font(.subheadline.weight(.semibold))
                    Text("Unlocks after 14 days with at least 10 valid food/fast days and 6 scale weigh-ins.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Valid Food / Fast Days")
                                .font(.caption2)
                            Spacer()
                            Text("\(validDays) / \(reqDays)")
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                        }
                        ProgressView(value: min(1.0, Double(validDays) / Double(max(1, reqDays))))
                            .tint(.green)

                        HStack {
                            Text("Scale Weigh-Ins")
                                .font(.caption2)
                            Spacer()
                            Text("\(weighIns) / \(reqWeighIns)")
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                        }
                        ProgressView(value: min(1.0, Double(weighIns) / Double(max(1, reqWeighIns))))
                            .tint(.blue)
                    }
                }

            case .lowConfidence(let reason):
                tdeeHeroView(dimmed: false, subtitle: reason)

            case .active:
                tdeeHeroView(dimmed: false, subtitle: "21-day rolling · Huber-IRLS")

            case .paused(let reason):
                tdeeHeroView(dimmed: true, subtitle: "Paused — \(reason)")
            }

            if !series.suspectedPartialDays.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Label("\(series.suspectedPartialDays.count) partial day\(series.suspectedPartialDays.count == 1 ? "" : "s") excluded from TDEE", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                    ForEach(series.suspectedPartialDays.prefix(3)) { day in
                        HStack {
                            Text("\(WeekCalendarHelper.navTitle(for: day.dayKey)) · \(day.loggedCalories) kcal")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Edit") { onOpenDay(day.dayKey) }
                                .font(.caption2.weight(.semibold))
                            Button("Keep") {
                                let status = DayStatusRepository.ensureStamped(for: day.dayKey, settings: settings, in: modelContext)
                                status.isPartialLogConfirmedComplete = true
                                status.isExcludedFromTDEE = false
                                status.updatedAt = Date()
                                try? modelContext.save()
                            }
                            .font(.caption2.weight(.semibold))
                        }
                    }
                }
            }

            Text("Unlogged days are excluded. Intentional Fast days (0 kcal) are included.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .sheet(isPresented: $showMethodologySheet) {
            methodologySheet
        }
    }

    @ViewBuilder
    private func tdeeHeroView(dimmed: Bool, subtitle: String) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let est = latest.estimatedTDEE {
                        Text("\(Int(est.rounded()))")
                            .font(.system(.largeTitle, design: .rounded).weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(dimmed ? .secondary : .primary)
                        Text("kcal/day")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("—")
                            .font(.system(.largeTitle, design: .rounded).weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let delta = series.sevenDayDeltaKcal {
                let sign = delta >= 0 ? "+" : ""
                Text("\(sign)\(delta) vs 7d")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color(.tertiarySystemFill)))
            }
        }

        if series.sparkline30d.count >= 3 {
            Chart(series.sparkline30d) { pt in
                LineMark(
                    x: .value("Date", pt.date),
                    y: .value("TDEE", pt.tdee)
                )
                .interpolationMethod(.catmullRom)
                .foregroundStyle(dimmed ? Color.secondary : Color.green)
                .lineStyle(StrokeStyle(lineWidth: 2))
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartYScale(domain: .automatic(includesZero: false))
            .frame(height: 44)
        }

        HStack(spacing: 12) {
            Text("\(latest.validIntakeDays)/21 logged days")
            Text("·")
            Text("\(latest.weighInCount) weigh-ins")
            if latest.intentionalFastDays > 0 {
                Text("·")
                Text("\(latest.intentionalFastDays) fast\(latest.intentionalFastDays == 1 ? "" : "s")")
            }
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }

    private var confidencePill: some View {
        let color: Color
        switch latest.confidence {
        case .active: color = .green
        case .lowConfidence: color = .orange
        case .insufficientData: color = .blue
        case .paused: color = .secondary
        }
        return Text(latest.confidence.badgeLabel)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.16)))
            .foregroundStyle(color)
    }

    private var methodologySheet: some View {
        NavigationStack {
            List {
                Section("Window Inputs (21-Day Rolling Through Yesterday)") {
                    LabeledContent("Valid Intake Days", value: "\(latest.validIntakeDays)")
                    LabeledContent("Intentional Fast Days (0 kcal)", value: "\(latest.intentionalFastDays)")
                    LabeledContent("Excluded Unlogged Days", value: "\(latest.excludedUnloggedDays)")
                    LabeledContent("Excluded Partial Days", value: "\(latest.excludedPartialDays)")
                    LabeledContent("Scale Weigh-Ins", value: "\(latest.weighInCount)")
                    if let mean = latest.meanValidIntakeKcal {
                        LabeledContent("Mean Valid Intake", value: "\(Int(mean.rounded())) kcal/day")
                    }
                    if let raw = latest.rawWindowTDEE {
                        LabeledContent("Raw Window TDEE", value: "\(Int(raw.rounded())) kcal/day")
                    }
                }
                Section("How It Works") {
                    Text("Fuel & Forge estimates your true expenditure from your logged intake and robust Huber-IRLS weight slope (7,700 kcal/kg), damped by ±25 kcal/day to ignore single-day sodium or travel spikes. Today's incomplete food log is excluded until midnight. Note: starting or stopping creatine causes a temporary ~2-week water shift before settling.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Adaptive TDEE Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showMethodologySheet = false }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
