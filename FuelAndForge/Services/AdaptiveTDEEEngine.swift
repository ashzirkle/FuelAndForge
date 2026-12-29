import Foundation

public nonisolated struct DailyEnergyInput: Sendable, Equatable {
    public let dayKey: String
    public let scaleWeightKg: Double?
    public let loggedCalories: Double
    public let targetCalories: Int
    public let isIntentionalFast: Bool
    public let isExcludedFromTDEE: Bool
    public let isPartialLogConfirmedComplete: Bool

    public init(
        dayKey: String,
        scaleWeightKg: Double? = nil,
        loggedCalories: Double = 0,
        targetCalories: Int = 2500,
        isIntentionalFast: Bool = false,
        isExcludedFromTDEE: Bool = false,
        isPartialLogConfirmedComplete: Bool = false
    ) {
        self.dayKey = dayKey
        self.scaleWeightKg = scaleWeightKg
        self.loggedCalories = loggedCalories
        self.targetCalories = targetCalories
        self.isIntentionalFast = isIntentionalFast
        self.isExcludedFromTDEE = isExcludedFromTDEE
        self.isPartialLogConfirmedComplete = isPartialLogConfirmedComplete
    }

    /// True if past day has suspiciously low non-fasting intake (< max(500, 40% target)) not yet confirmed.
    public func isSuspectedPartialLog(todayKey: String) -> Bool {
        guard dayKey < todayKey else { return false }
        guard !isIntentionalFast, !isExcludedFromTDEE, !isPartialLogConfirmedComplete else { return false }
        let threshold = max(500.0, 0.40 * Double(max(1000, targetCalories)))
        return loggedCalories > 0 && loggedCalories < threshold
    }

    /// Effective intake for Adaptive TDEE:
    /// - Logged food (> 0) wins over stale fast flag (XM-10), unless excluded or suspected partial.
    /// - Intentional fast (0 kcal) is explicitly included as 0.0 kcal.
    /// - Unlogged day returns nil (excluded).
    public func validIntakeKcal(todayKey: String) -> Double? {
        if isExcludedFromTDEE { return nil }
        if loggedCalories > 0 {
            if isSuspectedPartialLog(todayKey: todayKey) { return nil }
            return loggedCalories
        }
        if isIntentionalFast {
            return 0.0
        }
        return nil
    }
}

public nonisolated struct TrendWeightPoint: Identifiable, Sendable, Equatable {
    public let dayKey: String
    public let date: Date
    public let scaleWeightKg: Double?
    public let trendWeightKg: Double
    /// Increments whenever a weigh-in gap exceeds 14 days so Swift Charts breaks the line segment cleanly.
    public let segmentID: Int
    public var id: String { dayKey }
}

public nonisolated enum TDEEConfidence: Sendable, Equatable {
    case insufficientData(validIntakeDays: Int, requiredIntakeDays: Int, weighIns: Int, requiredWeighIns: Int)
    case lowConfidence(reason: String)
    case active
    case paused(reason: String)

    public var badgeLabel: String {
        switch self {
        case .insufficientData: return "Calibrating"
        case .lowConfidence:    return "Early Estimate"
        case .active:           return "High Confidence"
        case .paused:           return "Paused"
        }
    }
}

public nonisolated struct AdaptiveTDEEResult: Sendable, Equatable {
    public let dayKey: String
    public let estimatedTDEE: Double?
    public let rawWindowTDEE: Double?
    public let weeklyWeightSlopeKg: Double?
    public let meanValidIntakeKcal: Double?
    public let validIntakeDays: Int
    public let intentionalFastDays: Int
    public let excludedUnloggedDays: Int
    public let excludedPartialDays: Int
    public let weighInCount: Int
    public let confidence: TDEEConfidence
}

public nonisolated struct AdaptiveTDEESparkPoint: Identifiable, Sendable, Equatable {
    public let dayKey: String
    public let date: Date
    public let tdee: Double
    public var id: String { dayKey }
}

public nonisolated struct SuspectedPartialDay: Identifiable, Sendable, Equatable {
    public let dayKey: String
    public let loggedCalories: Int
    public let targetCalories: Int
    public var id: String { dayKey }
}

public nonisolated struct AdaptiveTDEESeries: Sendable, Equatable {
    public let latest: AdaptiveTDEEResult
    public let sevenDayDeltaKcal: Int?
    public let sparkline30d: [AdaptiveTDEESparkPoint]
    public let suspectedPartialDays: [SuspectedPartialDay]
}

public nonisolated enum AdaptiveTDEEEngine {
    public static let kcalPerKg: Double = 7700.0
    public static let trendAlpha: Double = 0.10
    public static let huberDeltaKg: Double = 0.50
    public static let maxInternalGapDays: Int = 7
    public static let resetGapDays: Int = 14
    public static let targetWindowDays: Int = 21
    public static let minUnlockDays: Int = 14
    public static let outerSmoothingEta: Double = 0.20
    public static let maxDailyTDEEStepKcal: Double = 25.0

    // MARK: - 1. EMA Trend Weight Series (alpha = 0.10, <=7d interp, 8..14d catch-up, >14d re-anchor)

    public static func computeTrendWeights(
        from sparseInputs: [DailyEnergyInput],
        through endDayKey: String,
        calendar: Calendar = .autoupdatingCurrent
    ) -> [TrendWeightPoint] {
        let weighted = sparseInputs.filter { $0.scaleWeightKg != nil }.sorted { $0.dayKey < $1.dayKey }
        guard let firstObs = weighted.first else { return [] }
        let effectiveEnd = max(endDayKey, weighted.last!.dayKey)
        let denseKeys = DayKey.contiguousRange(from: firstObs.dayKey, through: effectiveEnd, calendar: calendar)
        guard !denseKeys.isEmpty else { return [] }

        var weightByKey: [String: Double] = [:]
        for w in weighted { weightByKey[w.dayKey] = w.scaleWeightKg }

        let denseWeights: [Double?] = denseKeys.map { weightByKey[$0] }

        // Precompute next observed index for bounded <= 7d linear interpolation
        var nextObsIndices = Array(repeating: Int?.none, count: denseKeys.count)
        var nextObs: Int? = nil
        for i in stride(from: denseKeys.count - 1, through: 0, by: -1) {
            if denseWeights[i] != nil { nextObs = i }
            nextObsIndices[i] = nextObs
        }

        var result: [TrendWeightPoint] = []
        result.reserveCapacity(denseKeys.count)

        var lastTrend = denseWeights[0]!
        var lastObsIndex = 0
        var segmentID = 0

        for i in 0..<denseKeys.count {
            let key = denseKeys[i]
            let date = DayKey.date(from: key, calendar: calendar) ?? Date()

            if let observed = denseWeights[i] {
                let gap = i - lastObsIndex
                if i == 0 {
                    lastTrend = observed
                } else if gap > resetGapDays {
                    // > 14d gap: re-anchor cleanly & break chart segment
                    segmentID += 1
                    lastTrend = observed
                } else if gap > maxInternalGapDays {
                    // R-12: 8..14d gap continuous-time catch-up decay
                    let alphaGap = 1.0 - pow(1.0 - trendAlpha, Double(gap))
                    lastTrend = alphaGap * observed + (1.0 - alphaGap) * lastTrend
                } else {
                    lastTrend = trendAlpha * observed + (1.0 - trendAlpha) * lastTrend
                }
                lastObsIndex = i
            } else if let nextIdx = nextObsIndices[i],
                      let prevW = denseWeights[lastObsIndex],
                      let nextW = denseWeights[nextIdx],
                      (nextIdx - lastObsIndex) <= maxInternalGapDays {
                // Bounded linear interpolation for <= 7d internal gaps
                let fraction = Double(i - lastObsIndex) / Double(nextIdx - lastObsIndex)
                let interpolated = prevW + fraction * (nextW - prevW)
                lastTrend = trendAlpha * interpolated + (1.0 - trendAlpha) * lastTrend
            }
            // Trailing days or 8..14d mid-gap hold lastTrend flat

            result.append(TrendWeightPoint(
                dayKey: key,
                date: date,
                scaleWeightKg: denseWeights[i],
                trendWeightKg: lastTrend,
                segmentID: segmentID
            ))
        }
        return result
    }

    // MARK: - 2. Pure Deterministic Forward-Pass Adaptive TDEE Series (R-02 & R-03)

    /// Runs a pure forward pass over a dense calendar grid ending strictly at `yesterdayKey`
    /// so incomplete `today` logs never distort Adaptive TDEE and repeated calls are byte-identical.
    public static func computeSeries(
        from sparseInputs: [DailyEnergyInput],
        todayKey: String = DayKey.today(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> AdaptiveTDEESeries {
        let yesterdayKey = DayKey.adding(days: -1, to: todayKey, calendar: calendar) ?? todayKey
        let byKey = Dictionary(uniqueKeysWithValues: sparseInputs.map { ($0.dayKey, $0) })

        let suspected = sparseInputs
            .filter { $0.isSuspectedPartialLog(todayKey: todayKey) }
            .sorted { $0.dayKey > $1.dayKey }
            .prefix(7)
            .map { SuspectedPartialDay(dayKey: $0.dayKey, loggedCalories: Int($0.loggedCalories.rounded()), targetCalories: $0.targetCalories) }

        let relevantKeys = sparseInputs
            .filter { $0.dayKey <= yesterdayKey && ($0.loggedCalories > 0 || $0.isIntentionalFast || $0.scaleWeightKg != nil) }
            .map(\.dayKey)
            .sorted()

        guard let firstKey = relevantKeys.first else {
            let empty = AdaptiveTDEEResult(
                dayKey: yesterdayKey, estimatedTDEE: nil, rawWindowTDEE: nil,
                weeklyWeightSlopeKg: nil, meanValidIntakeKcal: nil,
                validIntakeDays: 0, intentionalFastDays: 0, excludedUnloggedDays: 0,
                excludedPartialDays: suspected.count, weighInCount: 0,
                confidence: .insufficientData(validIntakeDays: 0, requiredIntakeDays: 10, weighIns: 0, requiredWeighIns: 6)
            )
            return AdaptiveTDEESeries(latest: empty, sevenDayDeltaKcal: nil, sparkline30d: [], suspectedPartialDays: Array(suspected))
        }

        let denseKeys = DayKey.contiguousRange(from: firstKey, through: yesterdayKey, calendar: calendar)
        let denseGrid: [DailyEnergyInput] = denseKeys.map { key in
            byKey[key] ?? DailyEnergyInput(dayKey: key)
        }

        var smoothedTDEE: Double? = nil
        var latestResult: AdaptiveTDEEResult? = nil
        var sparkline: [AdaptiveTDEESparkPoint] = []

        for endIdx in 0..<denseGrid.count {
            let startIdx = max(0, endIdx - targetWindowDays + 1)
            let window = Array(denseGrid[startIdx...endIdx])
            let result = evaluateWindow(
                window: window,
                todayKey: todayKey,
                previousSmoothedTDEE: smoothedTDEE
            )
            if let est = result.estimatedTDEE {
                smoothedTDEE = est
                let key = window.last!.dayKey
                let date = DayKey.date(from: key, calendar: calendar) ?? Date()
                sparkline.append(AdaptiveTDEESparkPoint(dayKey: key, date: date, tdee: est))
            }
            latestResult = result
        }

        let finalResult = latestResult ?? AdaptiveTDEEResult(
            dayKey: yesterdayKey, estimatedTDEE: nil, rawWindowTDEE: nil,
            weeklyWeightSlopeKg: nil, meanValidIntakeKcal: nil,
            validIntakeDays: 0, intentionalFastDays: 0, excludedUnloggedDays: 0,
            excludedPartialDays: suspected.count, weighInCount: 0,
            confidence: .insufficientData(validIntakeDays: 0, requiredIntakeDays: 10, weighIns: 0, requiredWeighIns: 6)
        )

        let last30 = Array(sparkline.suffix(30))
        var delta7d: Int? = nil
        if let latestVal = finalResult.estimatedTDEE, sparkline.count >= 8 {
            let priorVal = sparkline[sparkline.count - 8].tdee
            delta7d = Int((latestVal - priorVal).rounded())
        }

        return AdaptiveTDEESeries(
            latest: finalResult,
            sevenDayDeltaKcal: delta7d,
            sparkline30d: last30,
            suspectedPartialDays: Array(suspected)
        )
    }

    private static func evaluateWindow(
        window: [DailyEnergyInput],
        todayKey: String,
        previousSmoothedTDEE: Double?
    ) -> AdaptiveTDEEResult {
        let endKey = window.last?.dayKey ?? todayKey
        let windowLen = window.count

        var validIntakes: [Double] = []
        var fastDays = 0
        var unloggedDays = 0
        var partialDays = 0
        var observedWeights: [(x: Double, y: Double)] = []

        for (offset, day) in window.enumerated() {
            if let w = day.scaleWeightKg {
                observedWeights.append((x: Double(offset), y: w))
            }
            if let kcal = day.validIntakeKcal(todayKey: todayKey) {
                validIntakes.append(kcal)
                if kcal == 0 && day.isIntentionalFast { fastDays += 1 }
            } else if day.isSuspectedPartialLog(todayKey: todayKey) || day.isExcludedFromTDEE {
                partialDays += 1
            } else {
                unloggedDays += 1
            }
        }

        let requiredIntake = max(10, Int(ceil(Double(min(windowLen, targetWindowDays)) * 0.70)))
        let requiredWeighIns = windowLen < targetWindowDays ? 6 : 9

        // Gate 1: Cold-start 14-day unlock
        if windowLen < minUnlockDays || validIntakes.count < 10 || observedWeights.count < 6 {
            return AdaptiveTDEEResult(
                dayKey: endKey,
                estimatedTDEE: previousSmoothedTDEE,
                rawWindowTDEE: nil,
                weeklyWeightSlopeKg: nil,
                meanValidIntakeKcal: nil,
                validIntakeDays: validIntakes.count,
                intentionalFastDays: fastDays,
                excludedUnloggedDays: unloggedDays,
                excludedPartialDays: partialDays,
                weighInCount: observedWeights.count,
                confidence: previousSmoothedTDEE == nil
                    ? .insufficientData(
                        validIntakeDays: validIntakes.count,
                        requiredIntakeDays: requiredIntake,
                        weighIns: observedWeights.count,
                        requiredWeighIns: requiredWeighIns
                    )
                    : .paused(reason: "Need more recent logs or weigh-ins")
            )
        }

        // Gate 2: Recent activity check (pause if stale)
        let last7 = Array(window.suffix(7))
        let recentValidIntakes = last7.compactMap { $0.validIntakeKcal(todayKey: todayKey) }.count
        let daysSinceLastWeighIn = windowLen - 1 - Int(observedWeights.last!.x)

        if daysSinceLastWeighIn > 7 || recentValidIntakes < 4 {
            let reason = daysSinceLastWeighIn > 7
                ? "No weigh-in for \(daysSinceLastWeighIn) days"
                : "Fewer than 4 logged days in the past week"
            return AdaptiveTDEEResult(
                dayKey: endKey,
                estimatedTDEE: previousSmoothedTDEE,
                rawWindowTDEE: nil,
                weeklyWeightSlopeKg: nil,
                meanValidIntakeKcal: nil,
                validIntakeDays: validIntakes.count,
                intentionalFastDays: fastDays,
                excludedUnloggedDays: unloggedDays,
                excludedPartialDays: partialDays,
                weighInCount: observedWeights.count,
                confidence: .paused(reason: reason)
            )
        }

        guard let slopeKgPerDay = huberIRLSSlope(points: observedWeights, delta: huberDeltaKg) else {
            return AdaptiveTDEEResult(
                dayKey: endKey,
                estimatedTDEE: previousSmoothedTDEE,
                rawWindowTDEE: nil,
                weeklyWeightSlopeKg: nil,
                meanValidIntakeKcal: nil,
                validIntakeDays: validIntakes.count,
                intentionalFastDays: fastDays,
                excludedUnloggedDays: unloggedDays,
                excludedPartialDays: partialDays,
                weighInCount: observedWeights.count,
                confidence: .paused(reason: "Insufficient weigh-in spread")
            )
        }

        let meanIntake = validIntakes.reduce(0, +) / Double(validIntakes.count)
        let rawTDEE = min(6500.0, max(1000.0, meanIntake - kcalPerKg * slopeKgPerDay))

        let confidence: TDEEConfidence
        let gain: Double
        if windowLen < targetWindowDays {
            confidence = .lowConfidence(reason: "Calibrating (\(windowLen)/\(targetWindowDays) days)")
            gain = outerSmoothingEta * 0.5
        } else if validIntakes.count < requiredIntake || observedWeights.count < requiredWeighIns || daysSinceLastWeighIn > 3 {
            confidence = .lowConfidence(reason: "Sparse recent logs or weigh-ins")
            gain = outerSmoothingEta * 0.5
        } else {
            confidence = .active
            gain = outerSmoothingEta
        }

        let smoothed: Double
        if let prev = previousSmoothedTDEE {
            let step = min(maxDailyTDEEStepKcal, max(-maxDailyTDEEStepKcal, gain * (rawTDEE - prev)))
            smoothed = prev + step
        } else {
            smoothed = rawTDEE
        }

        return AdaptiveTDEEResult(
            dayKey: endKey,
            estimatedTDEE: smoothed.rounded(),
            rawWindowTDEE: rawTDEE.rounded(),
            weeklyWeightSlopeKg: slopeKgPerDay * 7.0,
            meanValidIntakeKcal: meanIntake.rounded(),
            validIntakeDays: validIntakes.count,
            intentionalFastDays: fastDays,
            excludedUnloggedDays: unloggedDays,
            excludedPartialDays: partialDays,
            weighInCount: observedWeights.count,
            confidence: confidence
        )
    }

    /// 15-iteration Huber-IRLS robust linear regression (downweights travel/sodium spikes > 0.5 kg).
    public static func huberIRLSSlope(points: [(x: Double, y: Double)], delta: Double = huberDeltaKg) -> Double? {
        guard points.count >= 2 else { return nil }
        let n = Double(points.count)
        let xMean = points.map(\.x).reduce(0, +) / n
        let yMean = points.map(\.y).reduce(0, +) / n
        let denom = points.map { ($0.x - xMean) * ($0.x - xMean) }.reduce(0, +)
        guard denom > 1e-9 else { return nil }

        var b1 = points.map { ($0.x - xMean) * ($0.y - yMean) }.reduce(0, +) / denom
        var b0 = yMean - b1 * xMean

        for _ in 0..<15 {
            var sumW = 0.0, sumWX = 0.0, sumWY = 0.0
            var weights = [Double](repeating: 1.0, count: points.count)
            for (idx, p) in points.enumerated() {
                let r = abs(p.y - (b0 + b1 * p.x))
                let w = r <= delta ? 1.0 : (delta / r)
                weights[idx] = w
                sumW += w
                sumWX += w * p.x
                sumWY += w * p.y
            }
            guard sumW > 1e-9 else { break }
            let xBar = sumWX / sumW
            let yBar = sumWY / sumW
            var num = 0.0, den = 0.0
            for (idx, p) in points.enumerated() {
                let dx = p.x - xBar
                num += weights[idx] * dx * (p.y - yBar)
                den += weights[idx] * dx * dx
            }
            guard den > 1e-9 else { break }
            b1 = num / den
            b0 = yBar - b1 * xBar
        }
        return b1
    }
}
