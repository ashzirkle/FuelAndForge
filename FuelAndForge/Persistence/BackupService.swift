import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Lossless JSON Backup Envelope (Excludes Keychain API Key & Local-Only HealthKit Cache)

public nonisolated struct FuelAndForgeBackupV1: Codable, Sendable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let exportedAt: Date
    public let appVersion: String
    public let appBuild: String

    public let settings: SettingsDTO?
    public let foodEntries: [FoodEntryDTO]
    public let mealPresets: [MealPresetDTO]
    public let cachedBarcodeFoods: [CachedBarcodeFoodDTO]
    public let dayStatuses: [DayStatusDTO]
    public let fitdaysOCRReports: [FitdaysOCRReportDTO]

    public nonisolated struct SettingsDTO: Codable, Sendable {
        public let id: UUID
        public let dailyCalorieTarget: Int
        public let carbsPercent: Int
        public let fatPercent: Int
        public let proteinPercent: Int
        public let ringTolerancePercent: Double
        public let ringToleranceCalories: Int
        public let toleranceMode: RingToleranceMode
        public let weightUnit: WeightUnit
        public let weekStartsOnMonday: Bool
        public let updatedAt: Date
    }

    public nonisolated struct FoodEntryDTO: Codable, Sendable {
        public let id: UUID
        public let dayKey: String
        public let mealSlot: MealSlot
        public let name: String
        public let brand: String?
        public let source: FoodEntrySource
        public let barcode: String?
        public let servingDescription: String
        public let servings: Double
        public let calories: Double
        public let proteinGrams: Double
        public let carbsGrams: Double
        public let fatGrams: Double
        public let aiAssumptions: String?
        public let aiConfidence: AIConfidence?
        public let sourcePresetID: UUID?
        public let loggedAt: Date
        public let updatedAt: Date
    }

    public nonisolated struct MealPresetItemDTO: Codable, Sendable {
        public let id: UUID
        public let sortOrder: Int
        public let name: String
        public let brand: String?
        public let barcode: String?
        public let servingDescription: String
        public let servings: Double
        public let calories: Double
        public let proteinGrams: Double
        public let carbsGrams: Double
        public let fatGrams: Double
    }

    public nonisolated struct MealPresetDTO: Codable, Sendable {
        public let id: UUID
        public let name: String
        public let defaultMealSlot: MealSlot?
        public let notes: String?
        public let usageCount: Int
        public let lastUsedAt: Date?
        public let isFavorite: Bool
        public let createdAt: Date
        public let updatedAt: Date
        public let items: [MealPresetItemDTO]
    }

    public nonisolated struct CachedBarcodeFoodDTO: Codable, Sendable {
        public let id: UUID
        public let canonicalBarcode: String
        public let name: String
        public let brand: String?
        public let source: FoodEntrySource
        public let servingDescription: String
        public let servingWeightGrams: Double?
        public let perServingCalories: Double?
        public let perServingProteinGrams: Double?
        public let perServingCarbsGrams: Double?
        public let perServingFatGrams: Double?
        public let per100gCalories: Double?
        public let per100gProteinGrams: Double?
        public let per100gCarbsGrams: Double?
        public let per100gFatGrams: Double?
        public let updatedAt: Date
    }

    public nonisolated struct DayStatusDTO: Codable, Sendable {
        public let id: UUID
        public let dayKey: String
        public let isIntentionalFast: Bool
        public let isExcludedFromTDEE: Bool
        public let isPartialLogConfirmedComplete: Bool
        public let targetCaloriesSnapshot: Int?
        public let targetProteinGramsSnapshot: Int?
        public let targetCarbsGramsSnapshot: Int?
        public let targetFatGramsSnapshot: Int?
        public let ringTolerancePercentSnapshot: Double?
        public let ringToleranceCaloriesSnapshot: Int?
        public let toleranceModeSnapshot: RingToleranceMode?
        public let notes: String?
        public let updatedAt: Date
    }

    public nonisolated struct FitdaysOCRReportDTO: Codable, Sendable {
        public let id: UUID
        public let dayKey: String
        public let recordedAt: Date
        public let weightKg: Double?
        public let bodyFatPercent: Double?
        public let leanBodyMassKg: Double?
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
        public let notes: String?
        public let updatedAt: Date
    }
}

public nonisolated enum BackupImportMode: String, Sendable, CaseIterable, Identifiable {
    case merge
    case replace
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .merge: return "Merge (Keep Newer)"
        case .replace: return "Replace All Data"
        }
    }
}

public nonisolated struct BackupImportSummary: Sendable, Equatable {
    public var foodEntriesInserted = 0
    public var foodEntriesUpdated = 0
    public var foodEntriesSkipped = 0
    public var mealPresetsMerged = 0
    public var cachedBarcodesMerged = 0
    public var dayStatusesMerged = 0
    public var fitdaysReportsMerged = 0
    public var settingsUpdated = false
}

public nonisolated enum BackupError: LocalizedError, Sendable {
    case unsupportedSchemaVersion(Int)
    case invalidMacroSplit(carbs: Int, fat: Int, protein: Int)
    case invalidDayKey(String)
    case malformedCSVHeader

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchemaVersion(let v):
            return "Backup version \(v) is newer than this app supports (v\(FuelAndForgeBackupV1.currentSchemaVersion))."
        case .invalidMacroSplit(let c, let f, let p):
            return "Invalid macro split (\(c)% C / \(f)% F / \(p)% P) — must equal 100%."
        case .invalidDayKey(let key):
            return "Invalid day key '\(key)' (expected yyyy-MM-dd)."
        case .malformedCSVHeader:
            return "CSV header does not match Fuel & Forge FoodLog or BodyLog format."
        }
    }
}

// MARK: - RFC 4180 CSV Formatter & Parser (with Text-Only Formula-Injection Hygiene R-18)

public nonisolated enum CSVFormatter {
    public static func escapeText(_ raw: String) -> String {
        var safe = raw
        if let first = safe.first, first == "=" || first == "+" || first == "@" || first == "\t" {
            safe = "'" + safe
        }
        return escapeRaw(safe)
    }

    public static func escapeRaw(_ field: String) -> String {
        if field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r") {
            return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return field
    }

    public static func formatDecimal(_ value: Double?, maxFractionDigits: Int = 2) -> String {
        guard let value, value.isFinite else { return "" }
        let factor = pow(10.0, Double(maxFractionDigits))
        let rounded = (value * factor).rounded() / factor
        if rounded.truncatingRemainder(dividingBy: 1) == 0 {
            return String(Int64(rounded))
        }
        return String(format: "%.\(maxFractionDigits)f", locale: Locale(identifier: "en_US_POSIX"), rounded)
            .replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\.$"#, with: "", options: .regularExpression)
    }

    public static func parseRows(from csvString: String) -> [[String]] {
        var text = csvString
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        var rows: [[String]] = []
        var currentRow: [String] = []
        var currentField = ""
        var inQuotes = false
        let chars = Array(text)
        var i = 0

        while i < chars.count {
            let ch = chars[i]
            if inQuotes {
                if ch == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        currentField.append("\"")
                        i += 2
                        continue
                    } else {
                        inQuotes = false
                    }
                } else {
                    currentField.append(ch)
                }
            } else {
                if ch == "\"" {
                    inQuotes = true
                } else if ch == "," {
                    currentRow.append(currentField)
                    currentField = ""
                } else if ch == "\r" {
                    if i + 1 < chars.count && chars[i + 1] == "\n" { i += 1 }
                    currentRow.append(currentField)
                    rows.append(currentRow)
                    currentRow = []
                    currentField = ""
                } else if ch == "\n" {
                    currentRow.append(currentField)
                    rows.append(currentRow)
                    currentRow = []
                    currentField = ""
                } else {
                    currentField.append(ch)
                }
            }
            i += 1
        }
        if !currentField.isEmpty || !currentRow.isEmpty {
            currentRow.append(currentField)
            rows.append(currentRow)
        }
        return rows.filter { row in !(row.count == 1 && row[0].trimmingCharacters(in: .whitespaces).isEmpty) }
    }
}

// MARK: - SwiftUI FileDocument Wrappers

public nonisolated struct JSONBackupDocument: FileDocument {
    public static var readableContentTypes: [UTType] { [.json] }
    public let data: Data

    public init(data: Data) { self.data = data }

    public init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

public nonisolated struct CSVExportDocument: FileDocument {
    public static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    public let data: Data

    public init(data: Data) { self.data = data }

    public init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// MARK: - BackupService (Export & Deterministic Merge / Replace Import)

@MainActor
public enum BackupService {
    private static func makeEncoder() -> JSONEncoder {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return enc
    }

    private static func makeDecoder() -> JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }

    // MARK: - JSON Export

    public static func buildJSONBackup(in context: ModelContext) throws -> Data {
        let settings = AppSettingsRepository.canonical(in: context)
        let entries = try context.fetch(FetchDescriptor<FoodEntry>(sortBy: [SortDescriptor(\.dayKey), SortDescriptor(\.loggedAt)]))
        let presets = try context.fetch(FetchDescriptor<MealPreset>(sortBy: [SortDescriptor(\.createdAt)]))
        let barcodes = try context.fetch(FetchDescriptor<CachedBarcodeFood>(sortBy: [SortDescriptor(\.canonicalBarcode)]))
        let statuses = try context.fetch(FetchDescriptor<DayStatus>(sortBy: [SortDescriptor(\.dayKey)]))
        let reports = try context.fetch(FetchDescriptor<FitdaysOCRReport>(sortBy: [SortDescriptor(\.dayKey), SortDescriptor(\.recordedAt)]))

        let appVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0"
        let appBuild = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "1"

        let envelope = FuelAndForgeBackupV1(
            schemaVersion: FuelAndForgeBackupV1.currentSchemaVersion,
            exportedAt: Date(),
            appVersion: appVersion,
            appBuild: appBuild,
            settings: .init(
                id: settings.id,
                dailyCalorieTarget: settings.dailyCalorieTarget,
                carbsPercent: settings.carbsPercent,
                fatPercent: settings.fatPercent,
                proteinPercent: settings.proteinPercent,
                ringTolerancePercent: settings.ringTolerancePercent,
                ringToleranceCalories: settings.ringToleranceCalories,
                toleranceMode: settings.toleranceMode,
                weightUnit: settings.weightUnit,
                weekStartsOnMonday: settings.weekStartsOnMonday,
                updatedAt: settings.updatedAt
            ),
            foodEntries: entries.map { e in
                .init(
                    id: e.id, dayKey: e.dayKey, mealSlot: e.mealSlot, name: e.name, brand: e.brand,
                    source: e.source, barcode: e.barcode, servingDescription: e.servingDescription,
                    servings: e.servings, calories: e.calories, proteinGrams: e.proteinGrams,
                    carbsGrams: e.carbsGrams, fatGrams: e.fatGrams, aiAssumptions: e.aiAssumptions,
                    aiConfidence: e.aiConfidence, sourcePresetID: e.sourcePresetID,
                    loggedAt: e.loggedAt, updatedAt: e.updatedAt
                )
            },
            mealPresets: presets.map { p in
                .init(
                    id: p.id, name: p.name, defaultMealSlot: p.defaultMealSlot, notes: p.notes,
                    usageCount: p.usageCount, lastUsedAt: p.lastUsedAt, isFavorite: p.isFavorite,
                    createdAt: p.createdAt, updatedAt: p.updatedAt,
                    items: p.sortedItems.map { item in
                        .init(
                            id: item.id, sortOrder: item.sortOrder, name: item.name, brand: item.brand,
                            barcode: item.barcode, servingDescription: item.servingDescription,
                            servings: item.servings, calories: item.calories,
                            proteinGrams: item.proteinGrams, carbsGrams: item.carbsGrams,
                            fatGrams: item.fatGrams
                        )
                    }
                )
            },
            cachedBarcodeFoods: barcodes.map { b in
                .init(
                    id: b.id, canonicalBarcode: b.canonicalBarcode, name: b.name, brand: b.brand,
                    source: b.source, servingDescription: b.servingDescription,
                    servingWeightGrams: b.servingWeightGrams,
                    perServingCalories: b.perServingCalories, perServingProteinGrams: b.perServingProteinGrams,
                    perServingCarbsGrams: b.perServingCarbsGrams, perServingFatGrams: b.perServingFatGrams,
                    per100gCalories: b.per100gCalories, per100gProteinGrams: b.per100gProteinGrams,
                    per100gCarbsGrams: b.per100gCarbsGrams, per100gFatGrams: b.per100gFatGrams,
                    updatedAt: b.updatedAt
                )
            },
            dayStatuses: statuses.map { s in
                .init(
                    id: s.id, dayKey: s.dayKey, isIntentionalFast: s.isIntentionalFast,
                    isExcludedFromTDEE: s.isExcludedFromTDEE,
                    isPartialLogConfirmedComplete: s.isPartialLogConfirmedComplete,
                    targetCaloriesSnapshot: s.targetCaloriesSnapshot,
                    targetProteinGramsSnapshot: s.targetProteinGramsSnapshot,
                    targetCarbsGramsSnapshot: s.targetCarbsGramsSnapshot,
                    targetFatGramsSnapshot: s.targetFatGramsSnapshot,
                    ringTolerancePercentSnapshot: s.ringTolerancePercentSnapshot,
                    ringToleranceCaloriesSnapshot: s.ringToleranceCaloriesSnapshot,
                    toleranceModeSnapshot: s.toleranceModeSnapshot,
                    notes: s.notes, updatedAt: s.updatedAt
                )
            },
            fitdaysOCRReports: reports.map { r in
                .init(
                    id: r.id, dayKey: r.dayKey, recordedAt: r.recordedAt,
                    weightKg: r.weightKg, bodyFatPercent: r.bodyFatPercent, leanBodyMassKg: r.leanBodyMassKg,
                    bmi: r.bmi, muscleRatePercent: r.muscleRatePercent, muscleMassKg: r.muscleMassKg,
                    skeletalMusclePercent: r.skeletalMusclePercent, subcutaneousFatPercent: r.subcutaneousFatPercent,
                    visceralFatIndex: r.visceralFatIndex, bodyWaterPercent: r.bodyWaterPercent,
                    boneMassKg: r.boneMassKg, proteinPercent: r.proteinPercent, proteinMassKg: r.proteinMassKg,
                    fatMassKg: r.fatMassKg, bmrKcal: r.bmrKcal, metabolicAgeYears: r.metabolicAgeYears,
                    standardWeightKg: r.standardWeightKg, obesityDegreePercent: r.obesityDegreePercent,
                    bodyScore: r.bodyScore, bodyType: r.bodyType, heartRateBpm: r.heartRateBpm,
                    heartIndex: r.heartIndex, notes: r.notes, updatedAt: r.updatedAt
                )
            }
        )
        return try makeEncoder().encode(envelope)
    }

    // MARK: - JSON Pre-Flight Decode & Validate

    public static func decodeAndValidateJSON(_ data: Data) throws -> FuelAndForgeBackupV1 {
        let backup = try makeDecoder().decode(FuelAndForgeBackupV1.self, from: data)
        guard backup.schemaVersion <= FuelAndForgeBackupV1.currentSchemaVersion else {
            throw BackupError.unsupportedSchemaVersion(backup.schemaVersion)
        }
        if let s = backup.settings {
            guard s.carbsPercent + s.fatPercent + s.proteinPercent == 100, s.dailyCalorieTarget > 0 else {
                throw BackupError.invalidMacroSplit(carbs: s.carbsPercent, fat: s.fatPercent, protein: s.proteinPercent)
            }
        }
        for e in backup.foodEntries where DayKey.date(from: e.dayKey) == nil {
            throw BackupError.invalidDayKey(e.dayKey)
        }
        for d in backup.dayStatuses where DayKey.date(from: d.dayKey) == nil {
            throw BackupError.invalidDayKey(d.dayKey)
        }
        for r in backup.fitdaysOCRReports where DayKey.date(from: r.dayKey) == nil {
            throw BackupError.invalidDayKey(r.dayKey)
        }
        return backup
    }

    // MARK: - JSON Import (Deterministic Merge or Rollback-Safe Replace)

    public static func importJSON(
        _ data: Data,
        mode: BackupImportMode,
        in context: ModelContext
    ) throws -> BackupImportSummary {
        let backup = try decodeAndValidateJSON(data)
        var summary = BackupImportSummary()

        if mode == .replace {
            // Save pre-restore safety snapshot to temporary directory
            if let rollbackData = try? buildJSONBackup(in: context) {
                let rollbackURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("FuelAndForge-PreRestore-\(Int(Date().timeIntervalSince1970)).json")
                try? rollbackData.write(to: rollbackURL, options: .atomic)
            }

            do {
                try deleteAll(FoodEntry.self, in: context)
                try deleteAll(MealPreset.self, in: context)
                try deleteAll(CachedBarcodeFood.self, in: context)
                try deleteAll(DayStatus.self, in: context)
                try deleteAll(FitdaysOCRReport.self, in: context)
                try deleteAll(AppSettings.self, in: context)

                if let s = backup.settings {
                    let fresh = AppSettings(
                        id: s.id, dailyCalorieTarget: s.dailyCalorieTarget,
                        carbsPercent: s.carbsPercent, fatPercent: s.fatPercent, proteinPercent: s.proteinPercent,
                        ringTolerancePercent: s.ringTolerancePercent, ringToleranceCalories: s.ringToleranceCalories,
                        toleranceMode: s.toleranceMode, weightUnit: s.weightUnit,
                        weekStartsOnMonday: s.weekStartsOnMonday, updatedAt: s.updatedAt
                    )
                    context.insert(fresh)
                    summary.settingsUpdated = true
                }
                for dto in backup.foodEntries {
                    context.insert(makeFoodEntry(from: dto))
                    summary.foodEntriesInserted += 1
                }
                for dto in backup.mealPresets {
                    context.insert(makePreset(from: dto))
                    summary.mealPresetsMerged += 1
                }
                for dto in backup.cachedBarcodeFoods {
                    context.insert(makeBarcodeFood(from: dto))
                    summary.cachedBarcodesMerged += 1
                }
                for dto in backup.dayStatuses {
                    context.insert(makeDayStatus(from: dto))
                    summary.dayStatusesMerged += 1
                }
                for dto in backup.fitdaysOCRReports {
                    context.insert(makeFitdaysReport(from: dto))
                    summary.fitdaysReportsMerged += 1
                }
                try context.save()
                return summary
            } catch {
                context.rollback()
                throw error
            }
        }

        // Mode .merge (Strictly idempotent LWW by UUID + updatedAt)
        let existingEntries = try context.fetch(FetchDescriptor<FoodEntry>())
        var entryByID = Dictionary(uniqueKeysWithValues: existingEntries.map { ($0.id, $0) })

        for dto in backup.foodEntries {
            if let existing = entryByID[dto.id] {
                if dto.updatedAt > existing.updatedAt {
                    existing.dayKey = dto.dayKey
                    existing.mealSlot = dto.mealSlot
                    existing.name = dto.name
                    existing.normalizedName = DayKey.normalizeName(dto.name)
                    existing.brand = dto.brand
                    existing.source = dto.source
                    existing.barcode = dto.barcode
                    existing.servingDescription = dto.servingDescription
                    existing.servings = dto.servings
                    existing.calories = dto.calories
                    existing.proteinGrams = dto.proteinGrams
                    existing.carbsGrams = dto.carbsGrams
                    existing.fatGrams = dto.fatGrams
                    existing.aiAssumptions = dto.aiAssumptions
                    existing.aiConfidence = dto.aiConfidence
                    existing.sourcePresetID = dto.sourcePresetID
                    existing.loggedAt = dto.loggedAt
                    existing.updatedAt = dto.updatedAt
                    summary.foodEntriesUpdated += 1
                } else {
                    summary.foodEntriesSkipped += 1
                }
            } else {
                let inserted = makeFoodEntry(from: dto)
                context.insert(inserted)
                entryByID[dto.id] = inserted
                summary.foodEntriesInserted += 1
            }
        }

        let existingPresets = try context.fetch(FetchDescriptor<MealPreset>())
        var presetByID = Dictionary(uniqueKeysWithValues: existingPresets.map { ($0.id, $0) })
        for dto in backup.mealPresets {
            if let existing = presetByID[dto.id] {
                if dto.updatedAt > existing.updatedAt {
                    existing.name = dto.name
                    existing.normalizedName = DayKey.normalizeName(dto.name)
                    existing.defaultMealSlot = dto.defaultMealSlot
                    existing.notes = dto.notes
                    existing.usageCount = max(existing.usageCount, dto.usageCount)
                    existing.lastUsedAt = dto.lastUsedAt
                    existing.isFavorite = dto.isFavorite
                    existing.updatedAt = dto.updatedAt
                    for oldItem in existing.items ?? [] { context.delete(oldItem) }
                    existing.items = dto.items.map(makePresetItem(from:))
                    summary.mealPresetsMerged += 1
                }
            } else {
                let inserted = makePreset(from: dto)
                context.insert(inserted)
                presetByID[dto.id] = inserted
                summary.mealPresetsMerged += 1
            }
        }

        let existingBarcodes = try context.fetch(FetchDescriptor<CachedBarcodeFood>())
        var barcodeByCode = Dictionary(uniqueKeysWithValues: existingBarcodes.map { ($0.canonicalBarcode, $0) })
        for dto in backup.cachedBarcodeFoods {
            if let existing = barcodeByCode[dto.canonicalBarcode] {
                if dto.updatedAt > existing.updatedAt {
                    existing.name = dto.name
                    existing.brand = dto.brand
                    existing.source = dto.source
                    existing.servingDescription = dto.servingDescription
                    existing.servingWeightGrams = dto.servingWeightGrams
                    existing.perServingCalories = dto.perServingCalories
                    existing.perServingProteinGrams = dto.perServingProteinGrams
                    existing.perServingCarbsGrams = dto.perServingCarbsGrams
                    existing.perServingFatGrams = dto.perServingFatGrams
                    existing.per100gCalories = dto.per100gCalories
                    existing.per100gProteinGrams = dto.per100gProteinGrams
                    existing.per100gCarbsGrams = dto.per100gCarbsGrams
                    existing.per100gFatGrams = dto.per100gFatGrams
                    existing.updatedAt = dto.updatedAt
                    summary.cachedBarcodesMerged += 1
                }
            } else {
                let inserted = makeBarcodeFood(from: dto)
                context.insert(inserted)
                barcodeByCode[dto.canonicalBarcode] = inserted
                summary.cachedBarcodesMerged += 1
            }
        }

        let existingStatuses = try context.fetch(FetchDescriptor<DayStatus>())
        var statusByDay = Dictionary(uniqueKeysWithValues: existingStatuses.map { ($0.dayKey, $0) })
        for dto in backup.dayStatuses {
            if let existing = statusByDay[dto.dayKey] {
                if dto.updatedAt > existing.updatedAt {
                    existing.isIntentionalFast = dto.isIntentionalFast
                    existing.isExcludedFromTDEE = dto.isExcludedFromTDEE
                    existing.isPartialLogConfirmedComplete = dto.isPartialLogConfirmedComplete
                    existing.targetCaloriesSnapshot = dto.targetCaloriesSnapshot ?? existing.targetCaloriesSnapshot
                    existing.targetProteinGramsSnapshot = dto.targetProteinGramsSnapshot ?? existing.targetProteinGramsSnapshot
                    existing.targetCarbsGramsSnapshot = dto.targetCarbsGramsSnapshot ?? existing.targetCarbsGramsSnapshot
                    existing.targetFatGramsSnapshot = dto.targetFatGramsSnapshot ?? existing.targetFatGramsSnapshot
                    existing.ringTolerancePercentSnapshot = dto.ringTolerancePercentSnapshot ?? existing.ringTolerancePercentSnapshot
                    existing.ringToleranceCaloriesSnapshot = dto.ringToleranceCaloriesSnapshot ?? existing.ringToleranceCaloriesSnapshot
                    existing.toleranceModeSnapshot = dto.toleranceModeSnapshot ?? existing.toleranceModeSnapshot
                    existing.notes = dto.notes
                    existing.updatedAt = dto.updatedAt
                    summary.dayStatusesMerged += 1
                }
            } else {
                let inserted = makeDayStatus(from: dto)
                context.insert(inserted)
                statusByDay[dto.dayKey] = inserted
                summary.dayStatusesMerged += 1
            }
        }

        let existingReports = try context.fetch(FetchDescriptor<FitdaysOCRReport>())
        var reportByID = Dictionary(uniqueKeysWithValues: existingReports.map { ($0.id, $0) })
        var reportByDay = Dictionary(uniqueKeysWithValues: existingReports.map { ($0.dayKey, $0) })
        for dto in backup.fitdaysOCRReports {
            if let existing = reportByID[dto.id] ?? reportByDay[dto.dayKey] {
                if dto.updatedAt > existing.updatedAt {
                    existing.recordedAt = dto.recordedAt
                    existing.weightKg = dto.weightKg ?? existing.weightKg
                    existing.bodyFatPercent = dto.bodyFatPercent ?? existing.bodyFatPercent
                    existing.leanBodyMassKg = dto.leanBodyMassKg ?? existing.leanBodyMassKg
                    existing.bmi = dto.bmi ?? existing.bmi
                    existing.muscleRatePercent = dto.muscleRatePercent ?? existing.muscleRatePercent
                    existing.muscleMassKg = dto.muscleMassKg ?? existing.muscleMassKg
                    existing.skeletalMusclePercent = dto.skeletalMusclePercent ?? existing.skeletalMusclePercent
                    existing.subcutaneousFatPercent = dto.subcutaneousFatPercent ?? existing.subcutaneousFatPercent
                    existing.visceralFatIndex = dto.visceralFatIndex ?? existing.visceralFatIndex
                    existing.bodyWaterPercent = dto.bodyWaterPercent ?? existing.bodyWaterPercent
                    existing.boneMassKg = dto.boneMassKg ?? existing.boneMassKg
                    existing.proteinPercent = dto.proteinPercent ?? existing.proteinPercent
                    existing.proteinMassKg = dto.proteinMassKg ?? existing.proteinMassKg
                    existing.fatMassKg = dto.fatMassKg ?? existing.fatMassKg
                    existing.bmrKcal = dto.bmrKcal ?? existing.bmrKcal
                    existing.metabolicAgeYears = dto.metabolicAgeYears ?? existing.metabolicAgeYears
                    existing.standardWeightKg = dto.standardWeightKg ?? existing.standardWeightKg
                    existing.obesityDegreePercent = dto.obesityDegreePercent ?? existing.obesityDegreePercent
                    existing.bodyScore = dto.bodyScore ?? existing.bodyScore
                    existing.bodyType = dto.bodyType ?? existing.bodyType
                    existing.heartRateBpm = dto.heartRateBpm ?? existing.heartRateBpm
                    existing.heartIndex = dto.heartIndex ?? existing.heartIndex
                    existing.notes = dto.notes ?? existing.notes
                    existing.updatedAt = dto.updatedAt
                    summary.fitdaysReportsMerged += 1
                }
            } else {
                let inserted = makeFitdaysReport(from: dto)
                context.insert(inserted)
                reportByID[dto.id] = inserted
                reportByDay[dto.dayKey] = inserted
                summary.fitdaysReportsMerged += 1
            }
        }

        if let s = backup.settings {
            let local = AppSettingsRepository.canonical(in: context)
            if s.updatedAt > local.updatedAt {
                local.dailyCalorieTarget = s.dailyCalorieTarget
                local.carbsPercent = s.carbsPercent
                local.fatPercent = s.fatPercent
                local.proteinPercent = s.proteinPercent
                local.ringTolerancePercent = s.ringTolerancePercent
                local.ringToleranceCalories = s.ringToleranceCalories
                local.toleranceMode = s.toleranceMode
                local.weightUnit = s.weightUnit
                local.weekStartsOnMonday = s.weekStartsOnMonday
                local.updatedAt = s.updatedAt
                summary.settingsUpdated = true
            }
        }

        try context.save()
        return summary
    }

    // MARK: - CSV Export (RFC 4180 + UTF-8 BOM + CRLF)

    public static func buildFoodLogCSV(in context: ModelContext) throws -> Data {
        let entries = try context.fetch(FetchDescriptor<FoodEntry>(sortBy: [SortDescriptor(\.dayKey), SortDescriptor(\.loggedAt)]))
        let iso = ISO8601DateFormatter()
        var lines: [String] = [
            "id,day_key,logged_at_iso,meal_slot,name,brand,serving_description,servings,calories,protein_g,carbs_g,fat_g,source,barcode,ai_assumptions"
        ]
        for e in entries {
            let fields: [String] = [
                CSVFormatter.escapeRaw(e.id.uuidString),
                CSVFormatter.escapeRaw(e.dayKey),
                CSVFormatter.escapeRaw(iso.string(from: e.loggedAt)),
                CSVFormatter.escapeRaw(e.mealSlotRaw),
                CSVFormatter.escapeText(e.name),
                CSVFormatter.escapeText(e.brand ?? ""),
                CSVFormatter.escapeText(e.servingDescription),
                CSVFormatter.formatDecimal(e.servings),
                CSVFormatter.formatDecimal(e.calories),
                CSVFormatter.formatDecimal(e.proteinGrams),
                CSVFormatter.formatDecimal(e.carbsGrams),
                CSVFormatter.formatDecimal(e.fatGrams),
                CSVFormatter.escapeRaw(e.sourceRaw),
                CSVFormatter.escapeRaw(e.barcode ?? ""),
                CSVFormatter.escapeText(e.aiAssumptions ?? "")
            ]
            lines.append(fields.joined(separator: ","))
        }
        let body = "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
        return Data(body.utf8)
    }

    public static func buildBodyLogCSV(in context: ModelContext) throws -> Data {
        let hk = try context.fetch(FetchDescriptor<HealthKitBodyCache>())
        let ocr = try context.fetch(FetchDescriptor<FitdaysOCRReport>())
        let merged = BodyCompositionService.mergedTimeline(hkCaches: hk, fitdaysReports: ocr)
        let iso = ISO8601DateFormatter()

        var lines: [String] = [
            "day_key,recorded_at_iso,source,weight_kg,weight_lb,body_fat_pct,lean_body_mass_kg,bmi,muscle_rate_pct,muscle_mass_kg,skeletal_muscle_pct,subcutaneous_fat_pct,visceral_fat_index,body_water_pct,bone_mass_kg,protein_pct,protein_mass_kg,fat_mass_kg,bmr_kcal,metabolic_age_years,standard_weight_kg,obesity_degree_pct,body_score,body_type,heart_rate_bpm,heart_index"
        ]
        for row in merged {
            let weightLb = row.weightKg.map { WeightUnit.lb.fromKilograms($0) }
            let fields: [String] = [
                CSVFormatter.escapeRaw(row.dayKey),
                CSVFormatter.escapeRaw(iso.string(from: row.recordedAt)),
                CSVFormatter.escapeRaw(row.source.rawValue),
                CSVFormatter.formatDecimal(row.weightKg),
                CSVFormatter.formatDecimal(weightLb),
                CSVFormatter.formatDecimal(row.bodyFatPercent),
                CSVFormatter.formatDecimal(row.leanBodyMassKg),
                CSVFormatter.formatDecimal(row.bmi),
                CSVFormatter.formatDecimal(row.muscleRatePercent),
                CSVFormatter.formatDecimal(row.muscleMassKg),
                CSVFormatter.formatDecimal(row.skeletalMusclePercent),
                CSVFormatter.formatDecimal(row.subcutaneousFatPercent),
                CSVFormatter.formatDecimal(row.visceralFatIndex),
                CSVFormatter.formatDecimal(row.bodyWaterPercent),
                CSVFormatter.formatDecimal(row.boneMassKg),
                CSVFormatter.formatDecimal(row.proteinPercent),
                CSVFormatter.formatDecimal(row.proteinMassKg),
                CSVFormatter.formatDecimal(row.fatMassKg),
                row.bmrKcal.map(String.init) ?? "",
                row.metabolicAgeYears.map(String.init) ?? "",
                CSVFormatter.formatDecimal(row.standardWeightKg),
                CSVFormatter.formatDecimal(row.obesityDegreePercent),
                CSVFormatter.formatDecimal(row.bodyScore),
                CSVFormatter.escapeText(row.bodyType ?? ""),
                row.heartRateBpm.map(String.init) ?? "",
                CSVFormatter.formatDecimal(row.heartIndex)
            ]
            lines.append(fields.joined(separator: ","))
        }
        let body = "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
        return Data(body.utf8)
    }

    // MARK: - CSV Merge Import (Auto-Detects FoodLog vs BodyLog)

    public static func importCSV(_ data: Data, in context: ModelContext) throws -> BackupImportSummary {
        let text = String(decoding: data, as: UTF8.self)
        let rows = CSVFormatter.parseRows(from: text)
        guard let header = rows.first else { throw BackupError.malformedCSVHeader }
        let idx = Dictionary(uniqueKeysWithValues: header.enumerated().map { ($0.element.lowercased().trimmingCharacters(in: .whitespaces), $0.offset) })
        let iso = ISO8601DateFormatter()
        var summary = BackupImportSummary()

        if idx["meal_slot"] != nil && idx["calories"] != nil {
            let existing = try context.fetch(FetchDescriptor<FoodEntry>())
            var byID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })

            for row in rows.dropFirst() {
                func col(_ key: String) -> String {
                    guard let i = idx[key], row.indices.contains(i) else { return "" }
                    return row[i].trimmingCharacters(in: .whitespacesAndNewlines)
                }
                let dayKey = col("day_key")
                guard DayKey.date(from: dayKey) != nil else { continue }
                let id = UUID(uuidString: col("id")) ?? UUID()
                if byID[id] != nil {
                    summary.foodEntriesSkipped += 1
                    continue
                }
                let entry = FoodEntry(
                    id: id,
                    dayKey: dayKey,
                    mealSlot: MealSlot(rawValue: col("meal_slot")) ?? .snacks,
                    name: col("name").isEmpty ? "Imported Food" : col("name"),
                    brand: col("brand").isEmpty ? nil : col("brand"),
                    source: FoodEntrySource(rawValue: col("source")) ?? .manual,
                    barcode: col("barcode").isEmpty ? nil : col("barcode"),
                    servingDescription: col("serving_description").isEmpty ? "1 serving" : col("serving_description"),
                    servings: Double(col("servings")) ?? 1.0,
                    calories: Double(col("calories")) ?? 0,
                    proteinGrams: Double(col("protein_g")) ?? 0,
                    carbsGrams: Double(col("carbs_g")) ?? 0,
                    fatGrams: Double(col("fat_g")) ?? 0,
                    aiAssumptions: col("ai_assumptions").isEmpty ? nil : col("ai_assumptions"),
                    loggedAt: iso.date(from: col("logged_at_iso")) ?? DayKey.date(from: dayKey) ?? Date()
                )
                context.insert(entry)
                byID[id] = entry
                summary.foodEntriesInserted += 1
            }
            try context.save()
            return summary
        }

        if idx["weight_kg"] != nil || idx["weight_lb"] != nil {
            for row in rows.dropFirst() {
                func col(_ key: String) -> String {
                    guard let i = idx[key], row.indices.contains(i) else { return "" }
                    return row[i].trimmingCharacters(in: .whitespacesAndNewlines)
                }
                let dayKey = col("day_key")
                guard DayKey.date(from: dayKey) != nil else { continue }
                let kg = Double(col("weight_kg")) ?? Double(col("weight_lb")).map { WeightUnit.lb.toKilograms($0) }
                let report = FitdaysOCRReport(
                    dayKey: dayKey,
                    recordedAt: iso.date(from: col("recorded_at_iso")) ?? DayKey.date(from: dayKey) ?? Date(),
                    weightKg: kg,
                    bodyFatPercent: Double(col("body_fat_pct")),
                    leanBodyMassKg: Double(col("lean_body_mass_kg")),
                    bmi: Double(col("bmi")),
                    muscleRatePercent: Double(col("muscle_rate_pct")),
                    muscleMassKg: Double(col("muscle_mass_kg")),
                    skeletalMusclePercent: Double(col("skeletal_muscle_pct")),
                    subcutaneousFatPercent: Double(col("subcutaneous_fat_pct")),
                    visceralFatIndex: Double(col("visceral_fat_index")),
                    bodyWaterPercent: Double(col("body_water_pct")),
                    boneMassKg: Double(col("bone_mass_kg")),
                    proteinPercent: Double(col("protein_pct")),
                    proteinMassKg: Double(col("protein_mass_kg")),
                    fatMassKg: Double(col("fat_mass_kg")),
                    bmrKcal: Int(col("bmr_kcal")),
                    metabolicAgeYears: Int(col("metabolic_age_years")),
                    standardWeightKg: Double(col("standard_weight_kg")),
                    obesityDegreePercent: Double(col("obesity_degree_pct")),
                    bodyScore: Double(col("body_score")),
                    bodyType: col("body_type").isEmpty ? nil : col("body_type"),
                    heartRateBpm: Int(col("heart_rate_bpm")),
                    heartIndex: Double(col("heart_index"))
                )
                context.insert(report)
                summary.fitdaysReportsMerged += 1
            }
            try context.save()
            return summary
        }

        throw BackupError.malformedCSVHeader
    }

    // MARK: - Private Builders

    private static func deleteAll<T: PersistentModel>(_ type: T.Type, in context: ModelContext) throws {
        let rows = try context.fetch(FetchDescriptor<T>())
        for row in rows { context.delete(row) }
    }

    private static func makeFoodEntry(from dto: FuelAndForgeBackupV1.FoodEntryDTO) -> FoodEntry {
        FoodEntry(
            id: dto.id, dayKey: dto.dayKey, mealSlot: dto.mealSlot, name: dto.name, brand: dto.brand,
            source: dto.source, barcode: dto.barcode, servingDescription: dto.servingDescription,
            servings: dto.servings, calories: dto.calories, proteinGrams: dto.proteinGrams,
            carbsGrams: dto.carbsGrams, fatGrams: dto.fatGrams, aiAssumptions: dto.aiAssumptions,
            aiConfidence: dto.aiConfidence, sourcePresetID: dto.sourcePresetID,
            loggedAt: dto.loggedAt, updatedAt: dto.updatedAt
        )
    }

    private static func makePresetItem(from dto: FuelAndForgeBackupV1.MealPresetItemDTO) -> MealPresetItem {
        MealPresetItem(
            id: dto.id, sortOrder: dto.sortOrder, name: dto.name, brand: dto.brand, barcode: dto.barcode,
            servingDescription: dto.servingDescription, servings: dto.servings, calories: dto.calories,
            proteinGrams: dto.proteinGrams, carbsGrams: dto.carbsGrams, fatGrams: dto.fatGrams
        )
    }

    private static func makePreset(from dto: FuelAndForgeBackupV1.MealPresetDTO) -> MealPreset {
        MealPreset(
            id: dto.id, name: dto.name, defaultMealSlot: dto.defaultMealSlot, notes: dto.notes,
            usageCount: dto.usageCount, lastUsedAt: dto.lastUsedAt, isFavorite: dto.isFavorite,
            items: dto.items.map(makePresetItem(from:)), createdAt: dto.createdAt, updatedAt: dto.updatedAt
        )
    }

    private static func makeBarcodeFood(from dto: FuelAndForgeBackupV1.CachedBarcodeFoodDTO) -> CachedBarcodeFood {
        CachedBarcodeFood(
            id: dto.id, canonicalBarcode: dto.canonicalBarcode, name: dto.name, brand: dto.brand,
            source: dto.source, servingDescription: dto.servingDescription,
            servingWeightGrams: dto.servingWeightGrams,
            perServingCalories: dto.perServingCalories, perServingProteinGrams: dto.perServingProteinGrams,
            perServingCarbsGrams: dto.perServingCarbsGrams, perServingFatGrams: dto.perServingFatGrams,
            per100gCalories: dto.per100gCalories, per100gProteinGrams: dto.per100gProteinGrams,
            per100gCarbsGrams: dto.per100gCarbsGrams, per100gFatGrams: dto.per100gFatGrams,
            updatedAt: dto.updatedAt
        )
    }

    private static func makeDayStatus(from dto: FuelAndForgeBackupV1.DayStatusDTO) -> DayStatus {
        DayStatus(
            id: dto.id, dayKey: dto.dayKey, isIntentionalFast: dto.isIntentionalFast,
            isExcludedFromTDEE: dto.isExcludedFromTDEE,
            isPartialLogConfirmedComplete: dto.isPartialLogConfirmedComplete,
            targetCaloriesSnapshot: dto.targetCaloriesSnapshot,
            targetProteinGramsSnapshot: dto.targetProteinGramsSnapshot,
            targetCarbsGramsSnapshot: dto.targetCarbsGramsSnapshot,
            targetFatGramsSnapshot: dto.targetFatGramsSnapshot,
            ringTolerancePercentSnapshot: dto.ringTolerancePercentSnapshot,
            ringToleranceCaloriesSnapshot: dto.ringToleranceCaloriesSnapshot,
            toleranceModeSnapshot: dto.toleranceModeSnapshot,
            notes: dto.notes, updatedAt: dto.updatedAt
        )
    }

    private static func makeFitdaysReport(from dto: FuelAndForgeBackupV1.FitdaysOCRReportDTO) -> FitdaysOCRReport {
        FitdaysOCRReport(
            id: dto.id, dayKey: dto.dayKey, recordedAt: dto.recordedAt,
            weightKg: dto.weightKg, bodyFatPercent: dto.bodyFatPercent, leanBodyMassKg: dto.leanBodyMassKg,
            bmi: dto.bmi, muscleRatePercent: dto.muscleRatePercent, muscleMassKg: dto.muscleMassKg,
            skeletalMusclePercent: dto.skeletalMusclePercent, subcutaneousFatPercent: dto.subcutaneousFatPercent,
            visceralFatIndex: dto.visceralFatIndex, bodyWaterPercent: dto.bodyWaterPercent,
            boneMassKg: dto.boneMassKg, proteinPercent: dto.proteinPercent, proteinMassKg: dto.proteinMassKg,
            fatMassKg: dto.fatMassKg, bmrKcal: dto.bmrKcal, metabolicAgeYears: dto.metabolicAgeYears,
            standardWeightKg: dto.standardWeightKg, obesityDegreePercent: dto.obesityDegreePercent,
            bodyScore: dto.bodyScore, bodyType: dto.bodyType, heartRateBpm: dto.heartRateBpm,
            heartIndex: dto.heartIndex, notes: dto.notes, updatedAt: dto.updatedAt
        )
    }
}
