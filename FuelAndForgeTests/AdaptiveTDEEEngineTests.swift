import Foundation
import Testing
@testable import FuelAndForge

@Suite("Adaptive TDEE & EMA Trend Weight Engine")
struct AdaptiveTDEEEngineTests {
    @Test("21-day worked cut fixture with unlogged day, 0-kcal fast, and +1.5kg sodium spike hits 2,470 ± 25 kcal")
    func worked21DayFixture() {
        let weights: [Double?] = [
            85.0, 84.9, 85.1, 84.7, nil, 84.6, 84.5,
            84.6, 84.4, 84.3, 84.2, 84.1, nil, 84.0,
            83.8, 83.4, 83.6, 85.1, 84.2, 83.6, 83.5
        ]
        let intakes: [(kcal: Double, fast: Bool)] = [
            (2050, false), (1980, false), (2020, false), (1950, false), (2100, false), (1990, false), (2010, false),
            (2040, false), (1960, false), (2000, false), (1980, false), (0, false),    (2030, false), (1970, false),
            (0, true),     (2150, false), (2010, false), (2250, false), (1950, false), (1990, false), (2000, false)
        ]

        let startKey = "2026-12-01"
        var inputs: [DailyEnergyInput] = []
        for i in 0..<21 {
            let key = DayKey.adding(days: i, to: startKey)!
            inputs.append(DailyEnergyInput(
                dayKey: key,
                scaleWeightKg: weights[i],
                loggedCalories: intakes[i].kcal,
                targetCalories: 2500,
                isIntentionalFast: intakes[i].fast
            ))
        }

        // todayKey is Day 22 so all 21 days are completed days through yesterday
        let todayKey = DayKey.adding(days: 21, to: startKey)!
        let series = AdaptiveTDEEEngine.computeSeries(from: inputs, todayKey: todayKey)

        #expect(series.latest.confidence == .active)
        #expect(series.latest.validIntakeDays == 20)
        #expect(series.latest.intentionalFastDays == 1)
        #expect(series.latest.excludedUnloggedDays == 1)
        #expect(series.latest.weighInCount == 19)

        if let raw = series.latest.rawWindowTDEE {
            #expect(abs(raw - 2470.0) <= 15.0)
        } else {
            Issue.record("Expected non-nil rawWindowTDEE")
        }

        // R-02: Logging 450 kcal breakfast on todayKey must NOT change displayed TDEE
        var withToday = inputs
        withToday.append(DailyEnergyInput(dayKey: todayKey, loggedCalories: 450, targetCalories: 2500))
        let seriesWithToday = AdaptiveTDEEEngine.computeSeries(from: withToday, todayKey: todayKey)
        #expect(seriesWithToday.latest.estimatedTDEE == series.latest.estimatedTDEE)
    }

    @Test("Partial logging (< 40% target) is flagged and excluded until confirmed (R-03)")
    func partialLoggingGuardrail() {
        let startKey = "2026-12-01"
        var inputs: [DailyEnergyInput] = []
        for i in 0..<21 {
            let key = DayKey.adding(days: i, to: startKey)!
            let cals: Double = (i == 10) ? 450 : 2500
            inputs.append(DailyEnergyInput(
                dayKey: key,
                scaleWeightKg: 80.0,
                loggedCalories: cals,
                targetCalories: 2500
            ))
        }
        let todayKey = DayKey.adding(days: 21, to: startKey)!
        let series = AdaptiveTDEEEngine.computeSeries(from: inputs, todayKey: todayKey)

        #expect(series.suspectedPartialDays.count == 1)
        #expect(series.latest.excludedPartialDays == 1)
        #expect(series.latest.meanValidIntakeKcal == 2500.0)
        #expect(series.latest.estimatedTDEE == 2500.0)
    }

    @Test("8-14 day weigh-in gap applies continuous-time catch-up decay and >14 day gap breaks segment (R-12)")
    func trendWeightGapBehavior() {
        let d0 = "2026-11-01"
        let d10 = DayKey.adding(days: 10, to: d0)!
        let d30 = DayKey.adding(days: 30, to: d0)!

        let inputs = [
            DailyEnergyInput(dayKey: d0, scaleWeightKg: 85.0),
            DailyEnergyInput(dayKey: d10, scaleWeightKg: 83.5), // 10-day gap: ~65.1% catch-up
            DailyEnergyInput(dayKey: d30, scaleWeightKg: 82.0)  // 20-day gap: re-anchor + new segment
        ]

        let points = AdaptiveTDEEEngine.computeTrendWeights(from: inputs, through: d30)
        let pt10 = points.first { $0.dayKey == d10 }!
        let pt30 = points.first { $0.dayKey == d30 }!

        let expectedAlpha10 = 1.0 - pow(0.9, 10.0)
        let expectedTrend10 = expectedAlpha10 * 83.5 + (1.0 - expectedAlpha10) * 85.0
        #expect(abs(pt10.trendWeightKg - expectedTrend10) < 0.01)
        #expect(pt10.segmentID == 0)

        #expect(pt30.segmentID == 1)
        #expect(abs(pt30.trendWeightKg - 82.0) < 0.001)
    }
}
