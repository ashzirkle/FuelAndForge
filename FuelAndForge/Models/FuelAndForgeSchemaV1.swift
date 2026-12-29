import Foundation
import SwiftData

public nonisolated enum FuelAndForgeSchemaV1: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    public static var models: [any PersistentModel.Type] {
        [
            FoodEntry.self,
            MealPreset.self,
            MealPresetItem.self,
            CachedBarcodeFood.self,
            DayStatus.self,
            FitdaysOCRReport.self,
            AppSettings.self,
            HealthKitBodyCache.self
        ]
    }

    public static var syncedModels: [any PersistentModel.Type] {
        [
            FoodEntry.self,
            MealPreset.self,
            MealPresetItem.self,
            CachedBarcodeFood.self,
            DayStatus.self,
            FitdaysOCRReport.self,
            AppSettings.self
        ]
    }

    /// Permanently local-only models (Apple Guideline 5.1.3: HealthKit data never syncs to iCloud).
    public static var localOnlyModels: [any PersistentModel.Type] {
        [
            HealthKitBodyCache.self
        ]
    }

    // MARK: - 1. FoodEntry (Synced Store)

    @Model
    public final class FoodEntry {
        #Index<FoodEntry>(
            [\.dayKey],
            [\.dayKey, \.mealSlotRaw],
            [\.normalizedName],
            [\.barcode],
            [\.loggedAt]
        )

        public var id: UUID = UUID()
        public var dayKey: String = ""
        public var mealSlotRaw: String = MealSlot.breakfast.rawValue

        public var name: String = ""
        public var normalizedName: String = ""
        public var brand: String?

        public var sourceRaw: String = FoodEntrySource.manual.rawValue
        public var barcode: String?

        public var servingDescription: String = "1 serving"
        public var servings: Double = 1.0

        // Total logged macros for this entry (Calories, Protein, Carbs, Fat ONLY)
        public var calories: Double = 0
        public var proteinGrams: Double = 0
        public var carbsGrams: Double = 0
        public var fatGrams: Double = 0

        public var aiAssumptions: String?
        public var aiConfidenceRaw: String?

        /// Soft reference to MealPreset.id so preset edits/deletes never alter historical logs.
        public var sourcePresetID: UUID?

        public var loggedAt: Date = Date()
        public var updatedAt: Date = Date()

        public init(
            id: UUID = UUID(),
            dayKey: String = DayKey.today(),
            mealSlot: MealSlot = .breakfast,
            name: String = "",
            brand: String? = nil,
            source: FoodEntrySource = .manual,
            barcode: String? = nil,
            servingDescription: String = "1 serving",
            servings: Double = 1.0,
            calories: Double = 0,
            proteinGrams: Double = 0,
            carbsGrams: Double = 0,
            fatGrams: Double = 0,
            aiAssumptions: String? = nil,
            aiConfidence: AIConfidence? = nil,
            sourcePresetID: UUID? = nil,
            loggedAt: Date = Date(),
            updatedAt: Date = Date()
        ) {
            self.id = id
            self.dayKey = dayKey
            self.mealSlotRaw = mealSlot.rawValue
            self.name = name
            self.normalizedName = DayKey.normalizeName(name)
            self.brand = brand
            self.sourceRaw = source.rawValue
            self.barcode = barcode
            self.servingDescription = servingDescription
            self.servings = max(servings, 0.01)
            self.calories = max(calories, 0)
            self.proteinGrams = max(proteinGrams, 0)
            self.carbsGrams = max(carbsGrams, 0)
            self.fatGrams = max(fatGrams, 0)
            self.aiAssumptions = aiAssumptions
            self.aiConfidenceRaw = aiConfidence?.rawValue
            self.sourcePresetID = sourcePresetID
            self.loggedAt = loggedAt
            self.updatedAt = updatedAt
        }

        public var mealSlot: MealSlot {
            get { MealSlot(rawValue: mealSlotRaw) ?? .snacks }
            set { mealSlotRaw = newValue.rawValue }
        }

        public var source: FoodEntrySource {
            get { FoodEntrySource(rawValue: sourceRaw) ?? .manual }
            set { sourceRaw = newValue.rawValue }
        }

        public var aiConfidence: AIConfidence? {
            get { aiConfidenceRaw.flatMap(AIConfidence.init(rawValue:)) }
            set { aiConfidenceRaw = newValue?.rawValue }
        }

        public var caloriesPerServing: Double { servings > 0 ? calories / servings : calories }
        public var proteinPerServing: Double { servings > 0 ? proteinGrams / servings : proteinGrams }
        public var carbsPerServing: Double { servings > 0 ? carbsGrams / servings : carbsGrams }
        public var fatPerServing: Double { servings > 0 ? fatGrams / servings : fatGrams }
    }

    // MARK: - 2. MealPreset (Synced Store)

    @Model
    public final class MealPreset {
        #Index<MealPreset>(
            [\.normalizedName],
            [\.lastUsedAt],
            [\.usageCount]
        )

        public var id: UUID = UUID()
        public var name: String = ""
        public var normalizedName: String = ""
        public var defaultMealSlotRaw: String?
        public var notes: String?

        public var usageCount: Int = 0
        public var lastUsedAt: Date?
        public var isFavorite: Bool = false

        public var createdAt: Date = Date()
        public var updatedAt: Date = Date()

        @Relationship(deleteRule: .cascade, inverse: \MealPresetItem.preset)
        public var items: [MealPresetItem]? = []

        public init(
            id: UUID = UUID(),
            name: String = "",
            defaultMealSlot: MealSlot? = nil,
            notes: String? = nil,
            usageCount: Int = 0,
            lastUsedAt: Date? = nil,
            isFavorite: Bool = false,
            items: [MealPresetItem] = [],
            createdAt: Date = Date(),
            updatedAt: Date = Date()
        ) {
            self.id = id
            self.name = name
            self.normalizedName = DayKey.normalizeName(name)
            self.defaultMealSlotRaw = defaultMealSlot?.rawValue
            self.notes = notes
            self.usageCount = usageCount
            self.lastUsedAt = lastUsedAt
            self.isFavorite = isFavorite
            self.items = items
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }

        public var defaultMealSlot: MealSlot? {
            get { defaultMealSlotRaw.flatMap(MealSlot.init(rawValue:)) }
            set { defaultMealSlotRaw = newValue?.rawValue }
        }

        public var sortedItems: [MealPresetItem] {
            (items ?? []).sorted {
                if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
                return $0.id.uuidString < $1.id.uuidString
            }
        }

        public var totalCalories: Double { (items ?? []).reduce(0) { $0 + $1.calories } }
        public var totalProteinGrams: Double { (items ?? []).reduce(0) { $0 + $1.proteinGrams } }
        public var totalCarbsGrams: Double { (items ?? []).reduce(0) { $0 + $1.carbsGrams } }
        public var totalFatGrams: Double { (items ?? []).reduce(0) { $0 + $1.fatGrams } }
    }

    // MARK: - 3. MealPresetItem (Synced Store)

    @Model
    public final class MealPresetItem {
        public var id: UUID = UUID()
        public var sortOrder: Int = 0
        public var name: String = ""
        public var brand: String?
        public var barcode: String?
        public var servingDescription: String = "1 serving"
        public var servings: Double = 1.0
        public var calories: Double = 0
        public var proteinGrams: Double = 0
        public var carbsGrams: Double = 0
        public var fatGrams: Double = 0

        public var preset: MealPreset?

        public init(
            id: UUID = UUID(),
            sortOrder: Int = 0,
            name: String = "",
            brand: String? = nil,
            barcode: String? = nil,
            servingDescription: String = "1 serving",
            servings: Double = 1.0,
            calories: Double = 0,
            proteinGrams: Double = 0,
            carbsGrams: Double = 0,
            fatGrams: Double = 0
        ) {
            self.id = id
            self.sortOrder = sortOrder
            self.name = name
            self.brand = brand
            self.barcode = barcode
            self.servingDescription = servingDescription
            self.servings = max(servings, 0.01)
            self.calories = max(calories, 0)
            self.proteinGrams = max(proteinGrams, 0)
            self.carbsGrams = max(carbsGrams, 0)
            self.fatGrams = max(fatGrams, 0)
        }
    }

    // MARK: - 4. CachedBarcodeFood (Synced Store — Decoupled Offline Barcode & Label Cache)

    @Model
    public final class CachedBarcodeFood {
        #Index<CachedBarcodeFood>([\.canonicalBarcode], [\.updatedAt])

        public var id: UUID = UUID()
        public var canonicalBarcode: String = ""
        public var name: String = ""
        public var brand: String?
        public var sourceRaw: String = FoodEntrySource.barcode.rawValue
        public var servingDescription: String = "1 serving"
        public var servingWeightGrams: Double?

        public var perServingCalories: Double?
        public var perServingProteinGrams: Double?
        public var perServingCarbsGrams: Double?
        public var perServingFatGrams: Double?

        public var per100gCalories: Double?
        public var per100gProteinGrams: Double?
        public var per100gCarbsGrams: Double?
        public var per100gFatGrams: Double?

        public var updatedAt: Date = Date()

        public init(
            id: UUID = UUID(),
            canonicalBarcode: String = "",
            name: String = "",
            brand: String? = nil,
            source: FoodEntrySource = .barcode,
            servingDescription: String = "1 serving",
            servingWeightGrams: Double? = nil,
            perServingCalories: Double? = nil,
            perServingProteinGrams: Double? = nil,
            perServingCarbsGrams: Double? = nil,
            perServingFatGrams: Double? = nil,
            per100gCalories: Double? = nil,
            per100gProteinGrams: Double? = nil,
            per100gCarbsGrams: Double? = nil,
            per100gFatGrams: Double? = nil,
            updatedAt: Date = Date()
        ) {
            self.id = id
            self.canonicalBarcode = canonicalBarcode
            self.name = name
            self.brand = brand
            self.sourceRaw = source.rawValue
            self.servingDescription = servingDescription
            self.servingWeightGrams = servingWeightGrams
            self.perServingCalories = perServingCalories
            self.perServingProteinGrams = perServingProteinGrams
            self.perServingCarbsGrams = perServingCarbsGrams
            self.perServingFatGrams = perServingFatGrams
            self.per100gCalories = per100gCalories
            self.per100gProteinGrams = per100gProteinGrams
            self.per100gCarbsGrams = per100gCarbsGrams
            self.per100gFatGrams = per100gFatGrams
            self.updatedAt = updatedAt
        }

        public var source: FoodEntrySource {
            get { FoodEntrySource(rawValue: sourceRaw) ?? .barcode }
            set { sourceRaw = newValue.rawValue }
        }
    }

    // MARK: - 5. DayStatus (Synced Store — Fast Days, TDEE Overrides & Historical Target Snapshots)

    @Model
    public final class DayStatus {
        #Index<DayStatus>([\.dayKey])

        public var id: UUID = UUID()
        public var dayKey: String = ""
        public var isIntentionalFast: Bool = false
        public var isExcludedFromTDEE: Bool = false
        public var isPartialLogConfirmedComplete: Bool = false

        public var targetCaloriesSnapshot: Int?
        public var targetProteinGramsSnapshot: Int?
        public var targetCarbsGramsSnapshot: Int?
        public var targetFatGramsSnapshot: Int?
        public var ringTolerancePercentSnapshot: Double?
        public var ringToleranceCaloriesSnapshot: Int?
        public var toleranceModeRawSnapshot: String?

        public var notes: String?
        public var updatedAt: Date = Date()

        public init(
            id: UUID = UUID(),
            dayKey: String = DayKey.today(),
            isIntentionalFast: Bool = false,
            isExcludedFromTDEE: Bool = false,
            isPartialLogConfirmedComplete: Bool = false,
            targetCaloriesSnapshot: Int? = nil,
            targetProteinGramsSnapshot: Int? = nil,
            targetCarbsGramsSnapshot: Int? = nil,
            targetFatGramsSnapshot: Int? = nil,
            ringTolerancePercentSnapshot: Double? = nil,
            ringToleranceCaloriesSnapshot: Int? = nil,
            toleranceModeSnapshot: RingToleranceMode? = nil,
            notes: String? = nil,
            updatedAt: Date = Date()
        ) {
            self.id = id
            self.dayKey = dayKey
            self.isIntentionalFast = isIntentionalFast
            self.isExcludedFromTDEE = isExcludedFromTDEE
            self.isPartialLogConfirmedComplete = isPartialLogConfirmedComplete
            self.targetCaloriesSnapshot = targetCaloriesSnapshot
            self.targetProteinGramsSnapshot = targetProteinGramsSnapshot
            self.targetCarbsGramsSnapshot = targetCarbsGramsSnapshot
            self.targetFatGramsSnapshot = targetFatGramsSnapshot
            self.ringTolerancePercentSnapshot = ringTolerancePercentSnapshot
            self.ringToleranceCaloriesSnapshot = ringToleranceCaloriesSnapshot
            self.toleranceModeRawSnapshot = toleranceModeSnapshot?.rawValue
            self.notes = notes
            self.updatedAt = updatedAt
        }

        public var toleranceModeSnapshot: RingToleranceMode? {
            get { toleranceModeRawSnapshot.flatMap(RingToleranceMode.init(rawValue:)) }
            set { toleranceModeRawSnapshot = newValue?.rawValue }
        }

        public func resolvedTarget(fallback settings: AppSettings) -> ResolvedDayTarget {
            let fallback = settings.resolvedTarget
            let cals = targetCaloriesSnapshot ?? fallback.calories
            let p = targetProteinGramsSnapshot ?? fallback.proteinGrams
            let c = targetCarbsGramsSnapshot ?? fallback.carbsGrams
            let f = targetFatGramsSnapshot ?? fallback.fatGrams
            let mode = toleranceModeSnapshot ?? fallback.toleranceMode
            let pct = ringTolerancePercentSnapshot ?? fallback.tolerancePercent
            let kcalTol = ringToleranceCaloriesSnapshot ?? fallback.toleranceCalories
            return ResolvedDayTarget(
                calories: cals,
                proteinGrams: p,
                carbsGrams: c,
                fatGrams: f,
                toleranceMode: mode,
                tolerancePercent: pct,
                toleranceCalories: kcalTol
            )
        }
    }

    // MARK: - 6. FitdaysOCRReport (Synced Store — User-Imported 18+ Metric Body Comp)

    @Model
    public final class FitdaysOCRReport {
        #Index<FitdaysOCRReport>([\.dayKey], [\.recordedAt])

        public var id: UUID = UUID()
        public var dayKey: String = ""
        public var recordedAt: Date = Date()

        // Canonical SI kg & 0...100% scale
        public var weightKg: Double?
        public var bodyFatPercent: Double?
        public var leanBodyMassKg: Double?
        public var bmi: Double?
        public var muscleRatePercent: Double?
        public var muscleMassKg: Double?
        public var skeletalMusclePercent: Double?
        public var subcutaneousFatPercent: Double?
        public var visceralFatIndex: Double?
        public var bodyWaterPercent: Double?
        public var boneMassKg: Double?
        public var proteinPercent: Double?
        public var proteinMassKg: Double?
        public var fatMassKg: Double?
        public var bmrKcal: Int?
        public var metabolicAgeYears: Int?
        public var standardWeightKg: Double?
        public var obesityDegreePercent: Double?
        public var bodyScore: Double?
        public var bodyType: String?
        public var heartRateBpm: Int?
        public var heartIndex: Double?
        public var notes: String?
        public var updatedAt: Date = Date()

        public init(
            id: UUID = UUID(),
            dayKey: String = DayKey.today(),
            recordedAt: Date = Date(),
            weightKg: Double? = nil,
            bodyFatPercent: Double? = nil,
            leanBodyMassKg: Double? = nil,
            bmi: Double? = nil,
            muscleRatePercent: Double? = nil,
            muscleMassKg: Double? = nil,
            skeletalMusclePercent: Double? = nil,
            subcutaneousFatPercent: Double? = nil,
            visceralFatIndex: Double? = nil,
            bodyWaterPercent: Double? = nil,
            boneMassKg: Double? = nil,
            proteinPercent: Double? = nil,
            proteinMassKg: Double? = nil,
            fatMassKg: Double? = nil,
            bmrKcal: Int? = nil,
            metabolicAgeYears: Int? = nil,
            standardWeightKg: Double? = nil,
            obesityDegreePercent: Double? = nil,
            bodyScore: Double? = nil,
            bodyType: String? = nil,
            heartRateBpm: Int? = nil,
            heartIndex: Double? = nil,
            notes: String? = nil,
            updatedAt: Date = Date()
        ) {
            self.id = id
            self.dayKey = dayKey
            self.recordedAt = recordedAt
            self.weightKg = weightKg
            self.bodyFatPercent = bodyFatPercent
            self.leanBodyMassKg = leanBodyMassKg
            self.bmi = bmi
            self.muscleRatePercent = muscleRatePercent
            self.muscleMassKg = muscleMassKg
            self.skeletalMusclePercent = skeletalMusclePercent
            self.subcutaneousFatPercent = subcutaneousFatPercent
            self.visceralFatIndex = visceralFatIndex
            self.bodyWaterPercent = bodyWaterPercent
            self.boneMassKg = boneMassKg
            self.proteinPercent = proteinPercent
            self.proteinMassKg = proteinMassKg
            self.fatMassKg = fatMassKg
            self.bmrKcal = bmrKcal
            self.metabolicAgeYears = metabolicAgeYears
            self.standardWeightKg = standardWeightKg
            self.obesityDegreePercent = obesityDegreePercent
            self.bodyScore = bodyScore
            self.bodyType = bodyType
            self.heartRateBpm = heartRateBpm
            self.heartIndex = heartIndex
            self.notes = notes
            self.updatedAt = updatedAt
        }
    }

    // MARK: - 7. AppSettings (Synced Store — Deterministic Singleton)

    @Model
    public final class AppSettings {
        public var id: UUID = UUID()
        public var dailyCalorieTarget: Int = 2500
        public var carbsPercent: Int = 45
        public var fatPercent: Int = 25
        public var proteinPercent: Int = 30
        public var ringTolerancePercent: Double = 0.10
        public var ringToleranceCalories: Int = 150
        public var toleranceModeRaw: String = RingToleranceMode.percent.rawValue
        public var weightUnitRaw: String = WeightUnit.lb.rawValue
        public var weekStartsOnMonday: Bool = false
        public var hasDismissedQuickSetup: Bool = false
        public var updatedAt: Date = Date()

        public init(
            id: UUID = UUID(),
            dailyCalorieTarget: Int = 2500,
            carbsPercent: Int = 45,
            fatPercent: Int = 25,
            proteinPercent: Int = 30,
            ringTolerancePercent: Double = 0.10,
            ringToleranceCalories: Int = 150,
            toleranceMode: RingToleranceMode = .percent,
            weightUnit: WeightUnit = .lb,
            weekStartsOnMonday: Bool = false,
            hasDismissedQuickSetup: Bool = false,
            updatedAt: Date = Date()
        ) {
            self.id = id
            self.dailyCalorieTarget = dailyCalorieTarget
            self.carbsPercent = carbsPercent
            self.fatPercent = fatPercent
            self.proteinPercent = proteinPercent
            self.ringTolerancePercent = ringTolerancePercent
            self.ringToleranceCalories = ringToleranceCalories
            self.toleranceModeRaw = toleranceMode.rawValue
            self.weightUnitRaw = weightUnit.rawValue
            self.weekStartsOnMonday = weekStartsOnMonday
            self.hasDismissedQuickSetup = hasDismissedQuickSetup
            self.updatedAt = updatedAt
        }

        public var toleranceMode: RingToleranceMode {
            get { RingToleranceMode(rawValue: toleranceModeRaw) ?? .percent }
            set { toleranceModeRaw = newValue.rawValue }
        }

        public var weightUnit: WeightUnit {
            get { WeightUnit(rawValue: weightUnitRaw) ?? .lb }
            set { weightUnitRaw = newValue.rawValue }
        }

        public var macroSplit: MacroPercentageSplit {
            MacroPercentageSplit(carbs: carbsPercent, fat: fatPercent, protein: proteinPercent)
        }

        public var resolvedTarget: ResolvedDayTarget {
            MacroTargetCalculator.resolve(
                calories: dailyCalorieTarget,
                carbsPercent: carbsPercent,
                fatPercent: fatPercent,
                proteinPercent: proteinPercent,
                toleranceMode: toleranceMode,
                tolerancePercent: ringTolerancePercent,
                toleranceCalories: ringToleranceCalories
            )
        }
    }

    // MARK: - 8. HealthKitBodyCache (PERMANENTLY Local-Only Store — Guideline 5.1.3)

    @Model
    public final class HealthKitBodyCache {
        #Index<HealthKitBodyCache>([\.dayKey], [\.healthKitSampleUUID])

        public var id: UUID = UUID()
        public var dayKey: String = ""
        public var recordedAt: Date = Date()
        public var healthKitSampleUUID: String = ""
        public var weightKg: Double = 0
        public var bodyFatPercent: Double?
        public var leanBodyMassKg: Double?
        public var isLeanMassDerived: Bool = false
        public var sourceName: String = ""
        public var updatedAt: Date = Date()

        public init(
            id: UUID = UUID(),
            dayKey: String = DayKey.today(),
            recordedAt: Date = Date(),
            healthKitSampleUUID: String = "",
            weightKg: Double = 0,
            bodyFatPercent: Double? = nil,
            leanBodyMassKg: Double? = nil,
            isLeanMassDerived: Bool = false,
            sourceName: String = "",
            updatedAt: Date = Date()
        ) {
            self.id = id
            self.dayKey = dayKey
            self.recordedAt = recordedAt
            self.healthKitSampleUUID = healthKitSampleUUID
            self.weightKg = weightKg
            self.bodyFatPercent = bodyFatPercent
            self.leanBodyMassKg = leanBodyMassKg
            self.isLeanMassDerived = isLeanMassDerived
            self.sourceName = sourceName
            self.updatedAt = updatedAt
        }
    }
}

// MARK: - Top-Level Typealiases

public typealias FoodEntry = FuelAndForgeSchemaV1.FoodEntry
public typealias MealPreset = FuelAndForgeSchemaV1.MealPreset
public typealias MealPresetItem = FuelAndForgeSchemaV1.MealPresetItem
public typealias CachedBarcodeFood = FuelAndForgeSchemaV1.CachedBarcodeFood
public typealias DayStatus = FuelAndForgeSchemaV1.DayStatus
public typealias FitdaysOCRReport = FuelAndForgeSchemaV1.FitdaysOCRReport
public typealias AppSettings = FuelAndForgeSchemaV1.AppSettings
public typealias HealthKitBodyCache = FuelAndForgeSchemaV1.HealthKitBodyCache
