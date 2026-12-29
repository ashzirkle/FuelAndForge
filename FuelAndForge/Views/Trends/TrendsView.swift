import SwiftData
import SwiftUI

struct TrendsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @Query(sort: \FoodEntry.dayKey, order: .forward) private var allEntries: [FoodEntry]
    @Query private var allStatuses: [DayStatus]
    @Query private var settingsRows: [AppSettings]
    @Query(sort: \HealthKitBodyCache.dayKey, order: .forward) private var hkCaches: [HealthKitBodyCache]
    @Query(sort: \FitdaysOCRReport.dayKey, order: .forward) private var fitdaysReports: [FitdaysOCRReport]

    let healthKitManager: HealthKitManager
    let onOpenDay: (String) -> Void
    let onOpenSettings: () -> Void

    private var settings: AppSettings {
        settingsRows.first ?? AppSettingsRepository.canonical(in: modelContext)
    }

    private var entriesByDay: [String: [FoodEntry]] {
        Dictionary(grouping: allEntries, by: \.dayKey)
    }

    private var statusesByDay: [String: DayStatus] {
        var map: [String: DayStatus] = [:]
        for s in allStatuses {
            if let existing = map[s.dayKey] {
                if s.updatedAt > existing.updatedAt { map[s.dayKey] = s }
            } else {
                map[s.dayKey] = s
            }
        }
        return map
    }

    private var mergedBodyDays: [MergedBodyDay] {
        BodyCompositionService.mergedTimeline(hkCaches: hkCaches, fitdaysReports: fitdaysReports)
    }

    private var dailyEnergyInputs: [DailyEnergyInput] {
        let weightByDay = Dictionary(uniqueKeysWithValues: mergedBodyDays.compactMap { d -> (String, Double)? in
            guard let kg = d.weightKg else { return nil }
            return (d.dayKey, kg)
        })
        let allKeys = Set(entriesByDay.keys)
            .union(statusesByDay.keys)
            .union(weightByDay.keys)
            .sorted()

        return allKeys.map { key in
            let entries = entriesByDay[key] ?? []
            let cals = entries.reduce(0.0) { $0 + $1.calories }
            let status = statusesByDay[key]
            let targetCals = status?.resolvedTarget(fallback: settings).calories ?? settings.dailyCalorieTarget
            return DailyEnergyInput(
                dayKey: key,
                scaleWeightKg: weightByDay[key],
                loggedCalories: cals,
                targetCalories: targetCals,
                isIntentionalFast: status?.isIntentionalFast ?? false,
                isExcludedFromTDEE: status?.isExcludedFromTDEE ?? false,
                isPartialLogConfirmedComplete: status?.isPartialLogConfirmedComplete ?? false
            )
        }
    }

    private var trendWeights: [TrendWeightPoint] {
        AdaptiveTDEEEngine.computeTrendWeights(from: dailyEnergyInputs, through: DayKey.today())
    }

    private var tdeeSeries: AdaptiveTDEESeries {
        AdaptiveTDEEEngine.computeSeries(from: dailyEnergyInputs, todayKey: DayKey.today())
    }

    var body: some View {
        ScrollView {
            let columns: [GridItem] = horizontalSizeClass == .regular
                ? [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
                : [GridItem(.flexible())]

            LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                MacroTrendsCard(
                    settings: settings,
                    entriesByDay: entriesByDay,
                    statusesByDay: statusesByDay,
                    onOpenDay: onOpenDay
                )

                WeightTrendCard(
                    trendPoints: trendWeights,
                    weightUnit: settings.weightUnit
                )

                AdaptiveTDEECard(
                    series: tdeeSeries,
                    settings: settings,
                    onOpenDay: onOpenDay
                )

                FitdaysBodyCompCard(
                    mergedDays: mergedBodyDays,
                    weightUnit: settings.weightUnit,
                    onOpenSettings: onOpenSettings
                )
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Trends")
        .refreshable {
            await healthKitManager.refreshIfNeeded(force: true, modelContext: modelContext)
        }
    }
}
