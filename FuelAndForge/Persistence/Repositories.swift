import Foundation
import SwiftData

// MARK: - 1. AppSettings Singleton Repository

@MainActor
public enum AppSettingsRepository {
    /// Deterministic singleton read-repair (safe without @Attribute(.unique) for future CloudKit sync).
    public static func canonical(in context: ModelContext) -> AppSettings {
        let descriptor = FetchDescriptor<AppSettings>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        let rows = (try? context.fetch(descriptor)) ?? []
        if rows.isEmpty {
            let fresh = AppSettings()
            context.insert(fresh)
            try? context.save()
            return fresh
        }
        if rows.count == 1 {
            return rows[0]
        }
        let sorted = rows.sorted {
            if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
            return $0.id.uuidString < $1.id.uuidString
        }
        let winner = sorted[0]
        for duplicate in sorted.dropFirst() {
            context.delete(duplicate)
        }
        try? context.save()
        return winner
    }
}

// MARK: - 2. DayStatus Per-Day Repository

@MainActor
public enum DayStatusRepository {
    public static func canonical(for dayKey: String, in context: ModelContext) -> DayStatus? {
        let descriptor = FetchDescriptor<DayStatus>(
            predicate: #Predicate<DayStatus> { $0.dayKey == dayKey },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        let rows = (try? context.fetch(descriptor)) ?? []
        guard !rows.isEmpty else { return nil }
        if rows.count == 1 { return rows[0] }

        let sorted = rows.sorted {
            if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
            return $0.id.uuidString < $1.id.uuidString
        }
        let winner = sorted[0]
        // Coalesce any missing snapshots from older duplicates before deleting them
        for dup in sorted.dropFirst() {
            if winner.targetCaloriesSnapshot == nil { winner.targetCaloriesSnapshot = dup.targetCaloriesSnapshot }
            if winner.targetProteinGramsSnapshot == nil { winner.targetProteinGramsSnapshot = dup.targetProteinGramsSnapshot }
            if winner.targetCarbsGramsSnapshot == nil { winner.targetCarbsGramsSnapshot = dup.targetCarbsGramsSnapshot }
            if winner.targetFatGramsSnapshot == nil { winner.targetFatGramsSnapshot = dup.targetFatGramsSnapshot }
            if winner.ringTolerancePercentSnapshot == nil { winner.ringTolerancePercentSnapshot = dup.ringTolerancePercentSnapshot }
            if winner.ringToleranceCaloriesSnapshot == nil { winner.ringToleranceCaloriesSnapshot = dup.ringToleranceCaloriesSnapshot }
            if winner.toleranceModeRawSnapshot == nil { winner.toleranceModeRawSnapshot = dup.toleranceModeRawSnapshot }
            context.delete(dup)
        }
        try? context.save()
        return winner
    }

    @discardableResult
    public static func ensureStamped(
        for dayKey: String,
        settings: AppSettings,
        forceRestampIfToday: Bool = false,
        in context: ModelContext
    ) -> DayStatus {
        let resolved = settings.resolvedTarget
        let isToday = (dayKey == DayKey.today())

        if let existing = canonical(for: dayKey, in: context) {
            let needsStamp = existing.targetCaloriesSnapshot == nil || (forceRestampIfToday && isToday)
            if needsStamp {
                existing.targetCaloriesSnapshot = resolved.calories
                existing.targetProteinGramsSnapshot = resolved.proteinGrams
                existing.targetCarbsGramsSnapshot = resolved.carbsGrams
                existing.targetFatGramsSnapshot = resolved.fatGrams
                existing.ringTolerancePercentSnapshot = resolved.tolerancePercent
                existing.ringToleranceCaloriesSnapshot = resolved.toleranceCalories
                existing.toleranceModeRawSnapshot = resolved.toleranceMode.rawValue
                existing.updatedAt = Date()
                try? context.save()
            }
            return existing
        }

        let fresh = DayStatus(
            dayKey: dayKey,
            targetCaloriesSnapshot: resolved.calories,
            targetProteinGramsSnapshot: resolved.proteinGrams,
            targetCarbsGramsSnapshot: resolved.carbsGrams,
            targetFatGramsSnapshot: resolved.fatGrams,
            ringTolerancePercentSnapshot: resolved.tolerancePercent,
            ringToleranceCaloriesSnapshot: resolved.toleranceCalories,
            toleranceModeSnapshot: resolved.toleranceMode
        )
        context.insert(fresh)
        try? context.save()
        return fresh
    }

    /// Toggles Intentional Fast Day cleanly. When setting `true`, clears any existing entries for that day.
    public static func setIntentionalFast(
        _ isFast: Bool,
        for dayKey: String,
        clearExistingFood: Bool = false,
        settings: AppSettings,
        in context: ModelContext
    ) {
        if isFast && clearExistingFood {
            let desc = FetchDescriptor<FoodEntry>(predicate: #Predicate { $0.dayKey == dayKey })
            let existingEntries = (try? context.fetch(desc)) ?? []
            for entry in existingEntries {
                context.delete(entry)
            }
        }
        let status = ensureStamped(for: dayKey, settings: settings, in: context)
        status.isIntentionalFast = isFast
        if isFast {
            status.isExcludedFromTDEE = false
        }
        status.updatedAt = Date()
        try? context.save()
    }
}

// MARK: - 3. Food Log Write Helper (Enforces Fast-Day & Stamping Invariants)

@MainActor
public enum FoodLogRepository {
    /// Logs an entry, stamps today's/day's targets, and automatically clears `isIntentionalFast` (returns true if a Fast Day was cleared).
    @discardableResult
    public static func logEntry(
        _ entry: FoodEntry,
        settings: AppSettings,
        in context: ModelContext
    ) -> Bool {
        context.insert(entry)
        let status = DayStatusRepository.ensureStamped(for: entry.dayKey, settings: settings, in: context)
        var clearedFast = false
        if status.isIntentionalFast {
            status.isIntentionalFast = false
            clearedFast = true
        }
        status.updatedAt = Date()
        try? context.save()
        return clearedFast
    }

    /// Logs all items in a MealPreset into `targetDayKey` and `slot` with optional multiplier.
    @discardableResult
    public static func logPreset(
        _ preset: MealPreset,
        toDayKey dayKey: String,
        slot: MealSlot,
        multiplier: Double = 1.0,
        settings: AppSettings,
        in context: ModelContext
    ) -> Bool {
        let now = Date()
        let scale = max(0.1, multiplier)
        var clearedFast = false
        for item in preset.sortedItems {
            let entry = FoodEntry(
                dayKey: dayKey,
                mealSlot: slot,
                name: item.name,
                brand: item.brand,
                source: .preset,
                barcode: item.barcode,
                servingDescription: scale == 1.0 ? item.servingDescription : "\(formatMultiplier(scale))× \(item.servingDescription)",
                servings: item.servings * scale,
                calories: item.calories * scale,
                proteinGrams: item.proteinGrams * scale,
                carbsGrams: item.carbsGrams * scale,
                fatGrams: item.fatGrams * scale,
                sourcePresetID: preset.id,
                loggedAt: now,
                updatedAt: now
            )
            if logEntry(entry, settings: settings, in: context) {
                clearedFast = true
            }
        }
        preset.usageCount += 1
        preset.lastUsedAt = now
        preset.updatedAt = now
        try? context.save()
        return clearedFast
    }

    /// Copies entries from `sourceDayKey` (optionally filtered to selected slots) into `destinationDayKey`.
    @discardableResult
    public static func copyEntries(
        from sourceDayKey: String,
        to destinationDayKey: String,
        slots: Set<MealSlot>? = nil,
        destinationSlotOverride: MealSlot? = nil,
        settings: AppSettings,
        in context: ModelContext
    ) -> Int {
        let desc = FetchDescriptor<FoodEntry>(
            predicate: #Predicate { $0.dayKey == sourceDayKey },
            sortBy: [SortDescriptor(\.loggedAt, order: .forward)]
        )
        let sourceEntries = (try? context.fetch(desc)) ?? []
        let filtered = sourceEntries.filter { entry in
            guard let slots else { return true }
            return slots.contains(entry.mealSlot)
        }
        guard !filtered.isEmpty else { return 0 }
        let now = Date()
        for src in filtered {
            let copy = FoodEntry(
                dayKey: destinationDayKey,
                mealSlot: destinationSlotOverride ?? src.mealSlot,
                name: src.name,
                brand: src.brand,
                source: .copied,
                barcode: src.barcode,
                servingDescription: src.servingDescription,
                servings: src.servings,
                calories: src.calories,
                proteinGrams: src.proteinGrams,
                carbsGrams: src.carbsGrams,
                fatGrams: src.fatGrams,
                sourcePresetID: src.sourcePresetID,
                loggedAt: now,
                updatedAt: now
            )
            logEntry(copy, settings: settings, in: context)
        }
        return filtered.count
    }

    /// Saves a MealSlot's current items as a reusable MealPreset.
    @discardableResult
    public static func saveSlotAsPreset(
        name: String,
        slot: MealSlot,
        entries: [FoodEntry],
        in context: ModelContext
    ) -> MealPreset {
        let now = Date()
        let preset = MealPreset(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            defaultMealSlot: slot,
            createdAt: now,
            updatedAt: now
        )
        var items: [MealPresetItem] = []
        for (idx, e) in entries.enumerated() {
            let item = MealPresetItem(
                sortOrder: idx,
                name: e.name,
                brand: e.brand,
                barcode: e.barcode,
                servingDescription: e.servingDescription,
                servings: e.servings,
                calories: e.calories,
                proteinGrams: e.proteinGrams,
                carbsGrams: e.carbsGrams,
                fatGrams: e.fatGrams
            )
            items.append(item)
        }
        preset.items = items
        context.insert(preset)
        try? context.save()
        return preset
    }

    private static func formatMultiplier(_ value: Double) -> String {
        if value.truncatingRemainder(dividingBy: 1) == 0 {
            return String(Int(value))
        }
        return String(format: "%.2g", value)
    }
}

// MARK: - 4. Dedicated Offline Barcode Cache Repository (XM-05 / R-07)

@MainActor
public enum BarcodeCacheRepository {
    public static func lookup(canonicalBarcode: String, in context: ModelContext) -> CachedBarcodeFood? {
        let desc = FetchDescriptor<CachedBarcodeFood>(
            predicate: #Predicate { $0.canonicalBarcode == canonicalBarcode },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        let rows = (try? context.fetch(desc)) ?? []
        guard let winner = rows.first else { return nil }
        if rows.count > 1 {
            for dup in rows.dropFirst() { context.delete(dup) }
            try? context.save()
        }
        return winner
    }

    @discardableResult
    public static func upsert(
        canonicalBarcode: String,
        name: String,
        brand: String?,
        source: FoodEntrySource,
        servingDescription: String,
        servingWeightGrams: Double?,
        perServing: (kcal: Double?, p: Double?, c: Double?, f: Double?),
        per100g: (kcal: Double?, p: Double?, c: Double?, f: Double?),
        in context: ModelContext
    ) -> CachedBarcodeFood {
        if let existing = lookup(canonicalBarcode: canonicalBarcode, in: context) {
            existing.name = name
            existing.brand = brand
            existing.source = source
            existing.servingDescription = servingDescription
            existing.servingWeightGrams = servingWeightGrams
            existing.perServingCalories = perServing.kcal
            existing.perServingProteinGrams = perServing.p
            existing.perServingCarbsGrams = perServing.c
            existing.perServingFatGrams = perServing.f
            existing.per100gCalories = per100g.kcal
            existing.per100gProteinGrams = per100g.p
            existing.per100gCarbsGrams = per100g.c
            existing.per100gFatGrams = per100g.f
            existing.updatedAt = Date()
            try? context.save()
            return existing
        }

        let fresh = CachedBarcodeFood(
            canonicalBarcode: canonicalBarcode,
            name: name,
            brand: brand,
            source: source,
            servingDescription: servingDescription,
            servingWeightGrams: servingWeightGrams,
            perServingCalories: perServing.kcal,
            perServingProteinGrams: perServing.p,
            perServingCarbsGrams: perServing.c,
            perServingFatGrams: perServing.f,
            per100gCalories: per100g.kcal,
            per100gProteinGrams: per100g.p,
            per100gCarbsGrams: per100g.c,
            per100gFatGrams: per100g.f
        )
        context.insert(fresh)
        try? context.save()
        return fresh
    }
}

// MARK: - 5. Recent Foods Service (Frequency × Exponential Recency Decay)

public nonisolated struct RecentFoodSuggestion: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let brand: String?
    public let barcode: String?
    public let servingDescription: String
    public let defaultServings: Double
    public let calories: Double
    public let proteinGrams: Double
    public let carbsGrams: Double
    public let fatGrams: Double
    public let logCount: Int
    public let lastLoggedAt: Date
    public let score: Double
}

@MainActor
public enum RecentFoodsService {
    /// Derives deduplicated recent foods from the last 90 days (cap 1,500 rows) using 14-day half-life decay.
    public static func fetchSuggestions(
        query: String = "",
        limit: Int = 40,
        in context: ModelContext
    ) -> [RecentFoodSuggestion] {
        let now = Date()
        let cutoff = Calendar.autoupdatingCurrent.date(byAdding: .day, value: -90, to: now) ?? .distantPast
        var desc = FetchDescriptor<FoodEntry>(
            predicate: #Predicate { $0.loggedAt >= cutoff },
            sortBy: [SortDescriptor(\.loggedAt, order: .reverse)]
        )
        desc.fetchLimit = 1500
        let entries = (try? context.fetch(desc)) ?? []
        let normalizedQuery = DayKey.normalizeName(query)

        struct Bucket {
            var latest: FoodEntry
            var count: Int
            var score: Double
        }

        var buckets: [String: Bucket] = [:]
        let halfLifeDays: Double = 14.0
        let lambda = log(2.0) / halfLifeDays

        for entry in entries {
            if !normalizedQuery.isEmpty {
                let brandNorm = entry.brand.map(DayKey.normalizeName) ?? ""
                if !entry.normalizedName.contains(normalizedQuery) && !brandNorm.contains(normalizedQuery) {
                    continue
                }
            }
            let key: String
            if let bc = entry.barcode, !bc.isEmpty {
                key = "bc:\(bc)"
            } else {
                key = "nm:\(entry.normalizedName)"
            }
            let ageDays = max(0, now.timeIntervalSince(entry.loggedAt) / 86_400.0)
            let decay = exp(-lambda * ageDays)

            if var existing = buckets[key] {
                existing.count += 1
                existing.score += decay
                buckets[key] = existing
            } else {
                buckets[key] = Bucket(latest: entry, count: 1, score: decay)
            }
        }

        return buckets.map { key, bucket in
            let e = bucket.latest
            return RecentFoodSuggestion(
                id: key,
                name: e.name,
                brand: e.brand,
                barcode: e.barcode,
                servingDescription: e.servingDescription,
                defaultServings: e.servings,
                calories: e.calories,
                proteinGrams: e.proteinGrams,
                carbsGrams: e.carbsGrams,
                fatGrams: e.fatGrams,
                logCount: bucket.count,
                lastLoggedAt: e.loggedAt,
                score: bucket.score
            )
        }
        .sorted {
            if abs($0.score - $1.score) > 1e-6 { return $0.score > $1.score }
            return $0.lastLoggedAt > $1.lastLoggedAt
        }
        .prefix(limit)
        .map { $0 }
    }
}

// MARK: - 6. Merged Body Composition Projection (Guideline 5.1.3 In-Memory Join)

public nonisolated enum MergedBodySource: String, Sendable, Equatable {
    case healthKit = "Apple Health"
    case fitdaysOCR = "Fitdays OCR"
    case merged = "HealthKit + Fitdays"
}

public nonisolated struct MergedBodyDay: Identifiable, Sendable, Equatable {
    public let dayKey: String
    public let recordedAt: Date
    public let source: MergedBodySource
    public let weightKg: Double?
    public let bodyFatPercent: Double?
    public let leanBodyMassKg: Double?
    public let isLeanMassDerived: Bool
    public let bmi: Double?
    public let muscleRatePercent: Double?
    public let muscleMassKg: Double?
    public let skeletalMusclePercent: Double?
    public let subcutaneousFatPercent: Double?
    public let visceralFatIndex: Double?
    public let bodyWaterPercent: Double?
    public let boneMassKg: Double?
    public let proteinPercent: Double?
    public let proteinMassKg: Double?
    public let fatMassKg: Double?
    public let bmrKcal: Int?
    public let metabolicAgeYears: Int?
    public let standardWeightKg: Double?
    public let obesityDegreePercent: Double?
    public let bodyScore: Double?
    public let bodyType: String?
    public let heartRateBpm: Int?
    public let heartIndex: Double?

    public var id: String { dayKey }
}

@MainActor
public enum BodyCompositionService {
    /// Joins permanently-local `HealthKitBodyCache` with CloudKit-ready `FitdaysOCRReport` in memory by `dayKey`.
    public static func mergedTimeline(
        hkCaches: [HealthKitBodyCache],
        fitdaysReports: [FitdaysOCRReport]
    ) -> [MergedBodyDay] {
        var hkByDay: [String: HealthKitBodyCache] = [:]
        for item in hkCaches {
            if let existing = hkByDay[item.dayKey] {
                if item.updatedAt > existing.updatedAt { hkByDay[item.dayKey] = item }
            } else {
                hkByDay[item.dayKey] = item
            }
        }

        var ocrByDay: [String: FitdaysOCRReport] = [:]
        for report in fitdaysReports {
            if let existing = ocrByDay[report.dayKey] {
                if report.updatedAt > existing.updatedAt { ocrByDay[report.dayKey] = report }
            } else {
                ocrByDay[report.dayKey] = report
            }
        }

        let allKeys = Set(hkByDay.keys).union(ocrByDay.keys).sorted()
        return allKeys.compactMap { key in
            let hk = hkByDay[key]
            let ocr = ocrByDay[key]
            guard hk != nil || ocr != nil else { return nil }

            let source: MergedBodySource
            if hk != nil && ocr != nil {
                source = .merged
            } else if ocr != nil {
                source = .fitdaysOCR
            } else {
                source = .healthKit
            }

            let recordedAt = ocr?.recordedAt ?? hk?.recordedAt ?? Date()
            return MergedBodyDay(
                dayKey: key,
                recordedAt: recordedAt,
                source: source,
                weightKg: hk?.weightKg ?? ocr?.weightKg,
                bodyFatPercent: ocr?.bodyFatPercent ?? hk?.bodyFatPercent,
                leanBodyMassKg: ocr?.leanBodyMassKg ?? hk?.leanBodyMassKg,
                isLeanMassDerived: (ocr?.leanBodyMassKg == nil) ? (hk?.isLeanMassDerived ?? false) : false,
                bmi: ocr?.bmi,
                muscleRatePercent: ocr?.muscleRatePercent,
                muscleMassKg: ocr?.muscleMassKg,
                skeletalMusclePercent: ocr?.skeletalMusclePercent,
                subcutaneousFatPercent: ocr?.subcutaneousFatPercent,
                visceralFatIndex: ocr?.visceralFatIndex,
                bodyWaterPercent: ocr?.bodyWaterPercent,
                boneMassKg: ocr?.boneMassKg,
                proteinPercent: ocr?.proteinPercent,
                proteinMassKg: ocr?.proteinMassKg,
                fatMassKg: ocr?.fatMassKg,
                bmrKcal: ocr?.bmrKcal,
                metabolicAgeYears: ocr?.metabolicAgeYears,
                standardWeightKg: ocr?.standardWeightKg,
                obesityDegreePercent: ocr?.obesityDegreePercent,
                bodyScore: ocr?.bodyScore,
                bodyType: ocr?.bodyType,
                heartRateBpm: ocr?.heartRateBpm,
                heartIndex: ocr?.heartIndex
            )
        }
    }

    /// Upserts deduplicated HealthKit measurements exclusively into local `HealthKitBodyCache`.
    public static func syncHealthKitCache(
        measurements: [HealthKitBodyMeasurement],
        in context: ModelContext
    ) {
        guard !measurements.isEmpty else { return }
        let existing = (try? context.fetch(FetchDescriptor<HealthKitBodyCache>())) ?? []
        var byUUID: [String: HealthKitBodyCache] = [:]
        var byDay: [String: HealthKitBodyCache] = [:]
        for row in existing {
            if !row.healthKitSampleUUID.isEmpty { byUUID[row.healthKitSampleUUID] = row }
            byDay[row.dayKey] = row
        }

        let now = Date()
        for m in measurements {
            if let match = byUUID[m.healthKitSampleUUID] ?? byDay[m.dayKey] {
                match.dayKey = m.dayKey
                match.recordedAt = m.recordedAt
                match.healthKitSampleUUID = m.healthKitSampleUUID
                match.weightKg = m.weightKg
                match.bodyFatPercent = m.bodyFatPercent
                match.leanBodyMassKg = m.leanBodyMassKg
                match.isLeanMassDerived = m.isLeanMassDerived
                match.sourceName = m.sourceName
                match.updatedAt = now
            } else {
                let fresh = HealthKitBodyCache(
                    dayKey: m.dayKey,
                    recordedAt: m.recordedAt,
                    healthKitSampleUUID: m.healthKitSampleUUID,
                    weightKg: m.weightKg,
                    bodyFatPercent: m.bodyFatPercent,
                    leanBodyMassKg: m.leanBodyMassKg,
                    isLeanMassDerived: m.isLeanMassDerived,
                    sourceName: m.sourceName,
                    updatedAt: now
                )
                context.insert(fresh)
                byUUID[m.healthKitSampleUUID] = fresh
                byDay[m.dayKey] = fresh
            }
        }
        try? context.save()
    }
}
