# Fuel & Forge — Native iOS Architecture & Build Specification (`SPEC.md`)

**Platform:** Native iOS 26.2 (`IPHONEOS_DEPLOYMENT_TARGET = 26.2`, Xcode 26, Swift 5 language mode with Approachable Concurrency + `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`)  
**Primary Device:** iPhone 16 (`393 × 852 pt`) with clean architectural headroom for iPad  
**Repository Baseline:** `ashzirkle/FuelAndForge` (`PRODUCT_BUNDLE_IDENTIFIER = com.zirkle.FuelAndForge`, `DEVELOPMENT_TEAM = P95HMR6TJ3`, `PBXFileSystemSynchronizedRootGroup`)  
**Architecture Status:** Reconciled across all 5 swarm tracks (UX, HealthKit/TDEE, AI/Barcode, SwiftData, and Red-Team Audit). All 14 cross-spec mismatches and 12 pre-code blockers are resolved inline below.

> [!IMPORTANT]
> **Locked Scope (v1):** Calories (`kcal`), Protein (`g`), Carbs (`g`), and Fat (`g`) **only** (no micronutrients). Local-first with zero external backend/Firebase. Apple Watch Active Burn & Exercise Minutes are **strictly display-only** (never added back to remaining daily calories). Workouts tab is **strictly read-only** (`HKWorkout`). **No Apple Shortcuts** (neither for Watch data nor for v1 Fitdays handoff).

---

## 1. System Architecture & Repository File Tree

### 1.1 High-Level Data & Integration Flow

```mermaid
flowchart TD
    subgraph UI["SwiftUI 4-Tab App (iOS 26.2)"]
        T1["Tab 1: Diary (Rings, Macros, 5 Slots, AI/Barcode Logger)"]
        T2["Tab 2: Trends (Wallet Charts, Weight EMA, Adaptive TDEE, Fitdays)"]
        T3["Tab 3: Workouts (Read-Only HKWorkout History)"]
        T4["Tab 4: Settings (Targets, 100% Macro Split, Keychain, JSON/CSV)"]
    end

    subgraph Services["Domain & On-Device Services"]
        HK["HealthKitManager (Read-Only Async Descriptors)"]
        TDEE["AdaptiveTDEEEngine (Pure Forward-Pass Huber-IRLS + EMA)"]
        BC["OpenFoodFactsClient + BarcodeNormalizer"]
        AI["GeminiClient (gemini-3.5-flash-lite, store: false)"]
        IMG["ImagePreprocessor (ImageIO Downscale + EXIF/GPS Strip)"]
        KC["KeychainHelper (WhenUnlockedThisDeviceOnly)"]
        BK["BackupService (FuelAndForgeBackupV1 JSON + RFC 4180 CSV)"]
    end

    subgraph Storage["Dual-Configuration SwiftData ModelContainer"]
        S1["FuelAndForgeSynced.store (CloudKit-Ready: FoodEntry, MealPreset, DayStatus, AppSettings, CachedBarcodeFood, FitdaysOCRReport)"]
        S2["FuelAndForgeLocal.store (PERMANENTLY Local .none: HealthKitBodyCache - Guideline 5.1.3)"]
    end

    subgraph External["Direct On-Device HTTPS & Apple Frameworks"]
        AH["Apple Health (Watch + Fitdays Core)"]
        OFF["Open Food Facts API v2"]
        GEM["Gemini Interactions API v1 (POST /v1/interactions)"]
    end

    T1 --> S1
    T1 --> BC
    T1 --> IMG
    T2 --> S1
    T2 --> S2
    T2 --> TDEE
    T2 --> IMG
    T3 --> HK
    T4 --> S1
    T4 --> KC
    T4 --> BK
    HK --> AH
    HK --> S2
    BC --> S1
    BC --> OFF
    IMG --> AI
    KC --> AI
    AI --> GEM
    AI --> S1
```

### 1.2 Target Repository Layout (`PBXFileSystemSynchronizedRootGroup`)

Because `FuelAndForge.xcodeproj` uses `objectVersion = 77` with `PBXFileSystemSynchronizedRootGroup`, every `.swift` file placed under `FuelAndForge/` compiles into the app target automatically without `.pbxproj` file-reference edits. **Tests MUST live in a sibling `FuelAndForgeTests/` directory outside the synced app folder.**

```text
FuelAndForge/
├── FuelAndForge/
│   ├── FuelAndForgeApp.swift                # Dual-store ModelContainer, midnight rollover observer, HealthKit scenePhase trigger
│   ├── FuelAndForge.entitlements            # com.apple.developer.healthkit = true (+ empty access array)
│   ├── Models/
│   │   ├── DomainEnums.swift                # nonisolated MealSlot, FoodEntrySource, RingToleranceMode, WeightUnit, DayKey, BodyMetricBounds
│   │   ├── FuelAndForgeSchemaV1.swift       # VersionedSchema V1 (7 synced + 1 local-only @Model classes)
│   │   └── FuelAndForgePersistence.swift    # SchemaMigrationPlan + Dual ModelConfiguration container + legacy default.store cleanup
│   ├── Persistence/
│   │   ├── Repositories.swift               # AppSettingsRepository, DayStatusRepository, BodyCompositionService, RecentFoodsService
│   │   ├── MacroTargetCalculator.swift      # Single source of truth for 100%-locked split & integer gram rounding
│   │   └── BackupService.swift              # FuelAndForgeBackupV1 JSON (Merge/Replace + rollback) & RFC 4180 CSV
│   ├── Services/
│   │   ├── HealthKitManager.swift           # @Observable @MainActor read-only HealthKit sync (30s debounce + single-flight)
│   │   ├── AdaptiveTDEEEngine.swift         # nonisolated forward-pass EMA trend weight + 21d Huber-IRLS TDEE + partial-log guard
│   │   ├── KeychainHelper.swift             # nonisolated Security wrapper + RedactedSecret (accessGroup = nil)
│   │   ├── BarcodeNormalizer.swift          # GS1 Mod-10 check digit, UPC-A/EAN-13/UPC-E normalization
│   │   ├── OpenFoodFactsClient.swift        # actor OFF v2 minimal-fields client + kJ/kcal + sanity flags
│   │   ├── ImagePreprocessor.swift          # Off-MainActor ImageIO downscale, scrolling Fitdays width guard, EXIF/GPS strip
│   │   ├── GeminiClient.swift               # actor Interactions API v1 (gemini-3.5-flash-lite, store: false) + 4 schemas
│   │   └── MobileProvisionParser.swift      # Reads embedded.mobileprovision ExpirationDate for Day 5–6 Personal Team reminder
│   └── Views/
│       ├── RootTabView.swift                # iOS 26 TabView (.sidebarAdaptable, .tabBarMinimizeBehavior(.onScrollDown))
│       ├── Diary/
│       │   ├── DiaryView.swift
│       │   ├── WeeklyTargetRingsStrip.swift
│       │   ├── DailySummaryCard.swift
│       │   ├── WatchActivityStrip.swift     # Structurally isolated display-only pill
│       │   ├── MealSlotCard.swift
│       │   ├── FoodLoggerSheet.swift        # Zero-typing default (Presets | Recents + Multi-Add Plate | Search)
│       │   ├── BarcodeScannerView.swift     # VisionKit DataScannerViewController + in-camera Label OCR fallback
│       │   ├── AILoggerView.swift           # Photo/Voice/Text -> Best-Guess Macro Card
│       │   └── AIRefineChatSheet.swift      # Stateless multi-turn chat drawer with pinned live macro card
│       ├── Trends/
│       │   ├── TrendsView.swift
│       │   ├── MacroTrendsCard.swift        # Apple Wallet-style Week|Month chartXSelection bar chart
│       │   ├── WeightTrendCard.swift        # Scale dots + bold EWMA Trend Weight curve
│       │   ├── AdaptiveTDEECard.swift       # 21d rolling TDEE (4 states: Calibrating, Low, Active, Paused)
│       │   ├── FitdaysBodyCompCard.swift    # HealthKit + Fitdays summary + 1-tap PhotosPicker & PasteButton
│       │   └── FitdaysImportReviewSheet.swift
│       ├── Workouts/
│       │   └── WorkoutsView.swift           # Read-only HKWorkout history + Weekly summary + detail sheet
│       └── Settings/
│           └── SettingsView.swift           # Targets, 100%-locked Macro Split, Ring Tolerance, Keychain, Backup, HealthKit
└── FuelAndForgeTests/                       # Separate Xcode Swift Testing target (outside synced app group)
    ├── CloudKitShapeTests.swift
    ├── AdaptiveTDEEEngineTests.swift
    ├── BarcodeAndOFFTests.swift
    ├── GeminiClientTests.swift
    ├── BackupServiceTests.swift
    └── DayKeyAndSettingsTests.swift
```

---

## 2. Free Personal Team Signing & Fitdays Extension Verdict

Verified against Apple's *Supported capabilities (iOS)* and Xcode 26 physical-device signing rules (Dec 2026):

| Capability / Limit | Free Personal Team (`P95HMR6TJ3`) | Paid ADP (\$99/yr) | Fuel & Forge v1 Decision |
|---|---|---|---|
| **HealthKit (`com.apple.developer.healthkit`)** | **Supported (GO)** | Supported | **Enabled in v1.** Wire `CODE_SIGN_ENTITLEMENTS` + `NSHealthShareUsageDescription` in Debug & Release. |
| **App Groups (`com.apple.security.application-groups`)** | **BLOCKED (NO-GO)** | Supported | **Omit in v1.** iOS App Groups require paid portal registration (`group.<id>`). |
| **Share Extension (`FuelAndForgeShare.appex`)** | **NO-GO (Blocked)** | Supported | **Defer to Paid ADP v2.** Without App Groups, an iOS Share Extension cannot share images/files with the host app, cannot open the host app (`NSExtensionContext.open` unsupported), and burns a 2nd App ID against the 10 App IDs / 7-day cap. |
| **iCloud / CloudKit** | **BLOCKED (NO-GO)** | Supported | **Local-only in v1** (`cloudKitEnabled = false`), schema verified CloudKit-safe via `CloudKitShapeTests`. |
| **Provisioning Profile & Quotas** | **7-day expiry**, 3 apps/device, 10 App IDs/7d | 1-yr Dev / 90d TestFlight | Ship `MobileProvisionParser` to warn on Day 5–6 to re-run `⌘R` from Xcode (**never delete the app**) and export JSON backup. |

### Fitdays 18-Metric Import Architecture
- **v1 Primary (Free Personal Team & Permanent Fallback):**
  1. **Out-of-process `PhotosPicker`** (`PhotosUI`) inside Trends → Body Composition (`"Import Fitdays"`): zero Photo Library permission prompt or `NSPhotoLibraryUsageDescription` needed.
  2. **One-tap `PasteButton`** (`supportedContentTypes: [.image]`): supports iOS's zero-clutter *"Screenshot in Fitdays → Copy and Delete → Paste in Fuel & Forge"* workflow with no iOS paste banner.
- **v2 Upgrade Path (Paid ADP \$99/yr):**
  - Add `FuelAndForgeShare` (`com.zirkle.FuelAndForge.ShareExtension`) + App Group `group.com.zirkle.FuelAndForge`.
  - Strict `NSExtensionActivationRule` (`public.image` count == 1; never `TRUEPREDICATE`).
  - Extension uses `ImageIO` (`CGImageSourceCreateThumbnailAtIndex`, `<= 15 MB` RAM to stay far under the 120 MB extension jetsam cap) to stage atomic files in `PendingFitdaysScans/{uuid}.jpg` + `.json`, then dismisses. Host app drains `PendingFitdaysScans/` on foreground activation and runs `gemini-3.5-flash-lite` OCR using its own private Keychain. **Never open SwiftData or run Gemini inside the extension.**

---

## 3. SwiftData Persistence, CloudKit Readiness & Data Model Diagram

### 3.1 Dual `ModelConfiguration` Architecture (Apple Guideline 5.1.3 Compliance)

> [!CAUTION]
> Apple App Review **Guideline 5.1.3** prohibits storing HealthKit-derived data in iCloud/CloudKit. To keep SwiftData CloudKit-ready without violating Guideline 5.1.3, Fuel & Forge uses **two configurations inside one `ModelContainer`**:
> 1. **`FuelAndForgeSynced.store`** (CloudKit-ready; `cloudKitDatabase: .none` in v1, `.private("iCloud.com.zirkle.FuelAndForge")` on Paid ADP): `FoodEntry`, `MealPreset`, `MealPresetItem`, `DayStatus`, `AppSettings`, `CachedBarcodeFood`, `FitdaysOCRReport`.
> 2. **`FuelAndForgeLocal.store`** (**permanently** `cloudKitDatabase: .none`): `HealthKitBodyCache`. Has **zero** `@Relationship` references to synced models; merged in memory by `dayKey` inside `BodyCompositionService`.

### 3.2 CloudKit-Ready Rules Enforced from Day 1 (Verified by `CloudKitShapeTests`)
1. **Zero `@Attribute(.unique)` / `#Unique`** — replaced by deterministic read-repair repositories (`updatedAt DESC, id ASC`).
2. **Inline default values on every non-optional stored property** (not only in `init`).
3. **Optional `@Relationship` on both sides** with explicit parent-side `inverse:` and `.cascade` / `.nullify` only (no `.deny`; explicit `sortOrder: Int` on unordered `MealPresetItem`).
4. **Primitive `String` backing (`*Raw`) for all enums** — safe for `#Predicate`, CloudKit, and iOS 26 SwiftData casts.
5. **No raw meal/Fitdays image blobs in SwiftData** — processed ephemerally in memory; keeps 10 years of data ~5–8 MB and 1 year JSON backup ~1–2 MB.
6. **Civil calendar `dayKey: String` (`"yyyy-MM-dd"`)** generated via `Calendar.autoupdatingCurrent` stored alongside UTC `loggedAt` / `recordedAt` so timezone travel never shifts historical logs or Weekly Rings.
7. **Xcode 26 `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` hygiene** — every enum, DTO, `VersionedSchema`, `SchemaMigrationPlan`, and pure service is explicitly `nonisolated Sendable`.
8. **Named Store Migration Cleanup** — production stores live at `FuelAndForgeSynced.store` and `FuelAndForgeLocal.store`, cleanly sidestepping and pruning the broken Xcode template `default.store` (`Item.self`).

### 3.3 Entity Relationship Diagram

```mermaid
erDiagram
    MealPreset ||--o{ MealPresetItem : "contains_cascade"
    MealPreset o|..o{ FoodEntry : "soft_ref_sourcePresetID"
    DayStatus o|..o{ FoodEntry : "aligned_by_dayKey"
    DayStatus o|..o| FitdaysOCRReport : "aligned_by_dayKey"
    DayStatus o|..o| HealthKitBodyCache : "in_memory_join_by_dayKey"
    CachedBarcodeFood o|..o{ FoodEntry : "matched_by_barcode"

    FoodEntry {
        UUID id
        String dayKey
        String mealSlotRaw
        String name
        String normalizedName
        String brand
        String sourceRaw
        String barcode
        String servingDescription
        Double servings
        Double calories
        Double proteinGrams
        Double carbsGrams
        Double fatGrams
        String aiAssumptions
        String aiConfidenceRaw
        UUID sourcePresetID
        Date loggedAt
        Date updatedAt
    }

    MealPreset {
        UUID id
        String name
        String normalizedName
        String defaultMealSlotRaw
        String notes
        Int usageCount
        Date lastUsedAt
        Bool isFavorite
        Date createdAt
        Date updatedAt
    }

    MealPresetItem {
        UUID id
        Int sortOrder
        String name
        String brand
        String barcode
        String servingDescription
        Double servings
        Double calories
        Double proteinGrams
        Double carbsGrams
        Double fatGrams
    }

    CachedBarcodeFood {
        UUID id
        String canonicalBarcode
        String name
        String brand
        String sourceRaw
        String servingDescription
        Double servingWeightGrams
        Double perServingCalories
        Double perServingProteinGrams
        Double perServingCarbsGrams
        Double perServingFatGrams
        Double per100gCalories
        Double per100gProteinGrams
        Double per100gCarbsGrams
        Double per100gFatGrams
        Date updatedAt
    }

    DayStatus {
        UUID id
        String dayKey
        Bool isIntentionalFast
        Bool isExcludedFromTDEE
        Bool isPartialLogConfirmedComplete
        Int targetCaloriesSnapshot
        Int targetProteinGramsSnapshot
        Int targetCarbsGramsSnapshot
        Int targetFatGramsSnapshot
        Double ringTolerancePercentSnapshot
        Int ringToleranceCaloriesSnapshot
        String toleranceModeRawSnapshot
        String notes
        Date updatedAt
    }

    FitdaysOCRReport {
        UUID id
        String dayKey
        Date recordedAt
        Double weightKg
        Double bodyFatPercent
        Double leanBodyMassKg
        Double bmi
        Double muscleRatePercent
        Double muscleMassKg
        Double skeletalMusclePercent
        Double subcutaneousFatPercent
        Double visceralFatIndex
        Double bodyWaterPercent
        Double boneMassKg
        Double proteinPercent
        Double proteinMassKg
        Double fatMassKg
        Int bmrKcal
        Int metabolicAgeYears
        Double standardWeightKg
        Double obesityDegreePercent
        Double bodyScore
        String bodyType
        Int heartRateBpm
        Double heartIndex
        String notes
        Date updatedAt
    }

    HealthKitBodyCache {
        UUID id
        String dayKey
        Date recordedAt
        String healthKitSampleUUID
        Double weightKg
        Double bodyFatPercent
        Double leanBodyMassKg
        Bool isLeanMassDerived
        String sourceName
        Date updatedAt
    }

    AppSettings {
        UUID id
        Int dailyCalorieTarget
        Int carbsPercent
        Int fatPercent
        Int proteinPercent
        Double ringTolerancePercent
        Int ringToleranceCalories
        String toleranceModeRaw
        String weightUnitRaw
        Bool weekStartsOnMonday
        Date updatedAt
    }
```

### 3.4 Exact Swift `@Model` Schemas (`FuelAndForgeSchemaV1.swift`)

```swift
import Foundation
import SwiftData

// MARK: - Canonical Shared Enums & Calculators (nonisolated for Xcode 26 MainActor default)

public nonisolated enum MealSlot: String, Codable, CaseIterable, Sendable, Identifiable {
    case postWorkout = "post_workout"
    case breakfast   = "breakfast"
    case lunch       = "lunch"
    case dinner      = "dinner"
    case snacks      = "snacks"
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .postWorkout: "Post-Workout"
        case .breakfast:   "Breakfast"
        case .lunch:       "Lunch"
        case .dinner:      "Dinner"
        case .snacks:      "Snacks"
        }
    }
    public var sortOrder: Int {
        switch self {
        case .postWorkout: 0; case .breakfast: 1; case .lunch: 2; case .dinner: 3; case .snacks: 4
        }
    }
}

public nonisolated enum FoodEntrySource: String, Codable, CaseIterable, Sendable {
    case manual = "manual", barcode = "barcode", aiPhoto = "ai_photo"
    case aiText = "ai_text", aiLabel = "ai_label", preset = "preset", copied = "copied"
}

public nonisolated enum AIConfidence: String, Codable, CaseIterable, Sendable {
    case high = "high", medium = "medium", low = "low"
}

public nonisolated enum RingToleranceMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case percent = "percent"    // Default: ±10% of daily target
    case calories = "calories"  // Default: ±150 kcal fixed
    public var id: String { rawValue }
}

public nonisolated enum WeightUnit: String, Codable, CaseIterable, Sendable, Identifiable {
    case lb = "lb", kg = "kg"
    public var id: String { rawValue }
    public static let lbPerKg = 2.20462262185
    public func fromKg(_ kg: Double) -> Double { self == .kg ? kg : kg * Self.lbPerKg }
    public func toKg(_ value: Double) -> Double { self == .kg ? value : value / Self.lbPerKg }
}

public nonisolated struct ResolvedMacroTargets: Sendable, Equatable {
    public let calories: Int
    public let proteinGrams: Int
    public let carbsGrams: Int
    public let fatGrams: Int
    public var roundedMacroCalories: Int { proteinGrams * 4 + carbsGrams * 4 + fatGrams * 9 }
}

public nonisolated enum MacroTargetCalculator {
    public static func compute(calories: Int, carbsPct: Int, fatPct: Int, proteinPct: Int) -> ResolvedMacroTargets {
        let p = Int((Double(calories) * (Double(proteinPct) / 100.0) / 4.0).rounded())
        let c = Int((Double(calories) * (Double(carbsPct)   / 100.0) / 4.0).rounded())
        let f = Int((Double(calories) * (Double(fatPct)     / 100.0) / 9.0).rounded())
        return ResolvedMacroTargets(calories: calories, proteinGrams: p, carbsGrams: c, fatGrams: f)
    }
}

public nonisolated enum BodyMetricBounds {
    public static let weightKg: ClosedRange<Double> = 25.0...350.0
    public static let bodyFatPercent: ClosedRange<Double> = 2.0...75.0
    public static let leanBodyMassKg: ClosedRange<Double> = 15.0...250.0
    public static let bmi: ClosedRange<Double> = 10.0...80.0
    public static let bmrKcal: ClosedRange<Int> = 600...5500
    public static let bodyScore: ClosedRange<Double> = 0.0...100.0
}

// MARK: - VersionedSchema V1

public nonisolated enum FuelAndForgeSchemaV1: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    public static var models: [any PersistentModel.Type] {
        [
            FoodEntry.self, MealPreset.self, MealPresetItem.self,
            CachedBarcodeFood.self, DayStatus.self, FitdaysOCRReport.self,
            AppSettings.self, HealthKitBodyCache.self
        ]
    }

    @Model public final class FoodEntry {
        #Index<FoodEntry>([\.dayKey], [\.dayKey, \.mealSlotRaw], [\.normalizedName], [\.barcode], [\.loggedAt])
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
        public var calories: Double = 0
        public var proteinGrams: Double = 0
        public var carbsGrams: Double = 0
        public var fatGrams: Double = 0
        public var aiAssumptions: String?
        public var aiConfidenceRaw: String?
        public var sourcePresetID: UUID?
        public var loggedAt: Date = Date()
        public var updatedAt: Date = Date()
        public init() {}
    }

    @Model public final class MealPreset {
        #Index<MealPreset>([\.normalizedName], [\.lastUsedAt], [\.usageCount])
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
        public init() {}
    }

    @Model public final class MealPresetItem {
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
        public init() {}
    }

    /// Dedicated local/CloudKit barcode cache decoupled from mutable FoodEntry logs.
    @Model public final class CachedBarcodeFood {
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
        public init() {}
    }

    @Model public final class DayStatus {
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
        public init() {}
    }

    /// User-imported Fitdays 18+ metric OCR / manual snapshots (CloudKit-safe synced store).
    @Model public final class FitdaysOCRReport {
        #Index<FitdaysOCRReport>([\.dayKey], [\.recordedAt])
        public var id: UUID = UUID()
        public var dayKey: String = ""
        public var recordedAt: Date = Date()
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
        public init() {}
    }

    /// HealthKit-derived body comp cache (PERMANENTLY local-only store — NEVER CloudKit!).
    @Model public final class HealthKitBodyCache {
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
        public init() {}
    }

    @Model public final class AppSettings {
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
        public var updatedAt: Date = Date()
        public init() {}
    }
}
```

### 3.5 Recent Foods & Backup / Restore Contracts
- **Recent Foods:** Derived via indexed `#Predicate` query over the last 90 days (cap 1,500 rows) of `FoodEntry`, grouped by `barcode ?? normalizedName` and ranked by exponential recency-decay × frequency score (`14`-day half-life). Zero extra sync counters or merge conflicts; executes in `< 2 ms` on iPhone 16.
- **Lossless JSON Backup (`FuelAndForgeBackupV1`):**
  - Filename: `FuelAndForge-Backup-yyyy-MM-dd-HHmm.json` (UTF-8, ISO-8601 timestamps).
  - Exports all 7 synced entities (`settings`, `foodEntries`, `mealPresets`, `cachedBarcodeFoods`, `dayStatuses`, `fitdaysOCRReports`) — **hard-excludes** Keychain Gemini API key and HealthKit-only cache.
  - **Import Modes:**
    - **`.merge` (Default — Strictly Idempotent):** Pre-flight validates `schemaVersion`, `dayKey`, and `carbs + fat + protein == 100`. Upserts by `UUID` (LWW via `updatedAt`) with secondary `dayKey` / `canonicalBarcode` coalescing. Re-importing the same file yields `inserted = 0, updated = 0`.
    - **`.replace` (Clean Restore):** Requires confirmation, writes a temporary pre-restore rollback snapshot to `temporaryDirectory`, wraps wipe+insert in a single `do { try context.save() } catch { context.rollback(); throw error }`.
- **CSV Export & Merge Import:**
  - Two standalone RFC 4180 UTF-8 (with BOM for Excel) files: `FuelAndForge-FoodLog-yyyy-MM-dd.csv` (15 columns) and `FuelAndForge-BodyLog-yyyy-MM-dd.csv` (28 columns, exporting both canonical `weight_kg` and convenience `weight_lb`).
  - POSIX dot-decimals (`en_US_POSIX`), CRLF (`\r\n`), and formula-injection sanitization on free-text columns starting with `=`, `+`, `@`, or `\t`.

---

## 4. API Contracts & Keychain Security

### 4.1 Open Food Facts API v2 (`OpenFoodFactsClient.swift`)

- **Endpoint:** `GET https://world.openfoodfacts.org/api/v2/product/{code}.json?fields=code,product_name,product_name_en,brands,quantity,serving_size,serving_quantity,serving_quantity_unit,product_quantity,product_quantity_unit,nutrition_data_per,nutriments` (~1.5–3 KB vs ~120 KB unfiltered).
- **Required Header:** `User-Agent: FuelAndForge/<version> (iOS; https://github.com/ashzirkle/FuelAndForge)`
- **Lookup Cascade:**
  1. Validate GS1 Mod-10 check digit via `BarcodeNormalizer` (handles VisionKit's leading-`0` EAN-13 representation of 12-digit UPC-A, plus UPC-E expansion; stops scanning immediately on first valid read).
  2. Check SwiftData `CachedBarcodeFood` first (`< 50 ms`, 100% offline).
  3. Check actor in-memory cache (`24h` TTL for `.found`/`.incomplete`, **`5 min` TTL for `.notFound`**; invalidated immediately if user saves a Label OCR result for that barcode).
  4. Query OFF v2 with 13-digit canonical code; if HTTP 200 **or** HTTP 404 returns `status == 0`, retry 12-digit UPC-A fallback once.
- **Nutrient Normalization & Quality Guards:**
  - Defensive `FlexibleDouble` decoder (handles stringified numbers & European commas).
  - Energy chain per basis: `energy-kcal_*` → `energy-kj_* / 4.184` → `energy_*` (default kJ unless `energy_unit == "kcal"`).
  - Default basis: `1 Serving` if per-serving macros exist, else editable `100 g` with live gram scaling.
  - **Quality Flags:** `.missingMacros`, `.macroCalorieMismatch` (`|reported - (4P+4C+9F)| > max(25, 20%)`), `.impossiblePer100gTotal` (`P+C+F > 105g`), `.possibleKJAsKcal` (`kcal_100g > 950`), and **`.servingVs100gMismatch`** (catches crowdsourced per-100g copied into per-serving).
  - Any `.notFound` or `.incomplete` triggers an in-camera 1-tap transition to **Gemini Nutrition Label OCR**, carrying `pendingBarcode` to populate `CachedBarcodeFood`.

### 4.2 Gemini Interactions API v1 (`GeminiClient.swift`, `gemini-3.5-flash-lite`)

Verified against December 2026 Google AI Studio documentation:
- **Endpoint:** `POST https://generativelanguage.googleapis.com/v1/interactions` (GA on `v1`; uses `steps[]` response format — legacy `outputs` & `response_mime_type` were sunset June 8, 2026).
- **Auth Header:** `x-goog-api-key: <RedactedSecret.exposeForHeader()>` (**NEVER** in URL query string; **NEVER** logged).
- **Privacy-First Stateless Default:** Pass **`"store": false`** across **all 4 flows** so personal meal photos and Fitdays body-composition screenshots are **never** retained on Google servers (1d Free / 55d Paid). For the ~15–20% of meals where the user taps **"Refine in Chat"**, send the compact prior `FoodEstimationResponse` JSON + conversation turns (`~300` tokens, zero photo re-upload, zero expired-interaction errors; optionally re-attach the downscaled JPEG only if user taps visual re-check).
- **Model Parameters:** Omit `top_k` (400 error) and `temperature`/`top_p` (ignored on Gemini 3/4). Use `generation_config.thinking_level` (`"low"` for food estimation/refinement, `"minimal"` for label & Fitdays OCR) and `max_output_tokens: 2048`. Check `response.status == "completed"` before decoding `outputText`.
- **Image Pre-Processing (`ImagePreprocessor.swift`):** Off-MainActor `ImageIO` (`CGImageSourceCreateThumbnailAtIndex`) with `kCGImageSourceCreateThumbnailWithTransform = true` + clean JPEG re-encode (**100% EXIF/GPS stripped**, `< 4 MB` cap):
  - Food Photo: `1024 px` long edge, JPEG `0.78`, Gemini `resolution: "medium"`.
  - Nutrition Label: `1536 px` long edge, JPEG `0.82`, Gemini `resolution: "high"`.
  - Fitdays Report: `1536 px` standard; if scrolling screenshot (`aspectRatio > 2.5`), enforce **short edge `>= 900 px`** (up to `4096 px` long edge, or 2 overlapping vertical tiles in `input[]` if height `> 3600 px`), JPEG `0.85`, Gemini `resolution: "high"`.

#### The 4 Constrained-Decoding Schemas (`response_format: { type: "text", mime_type: "application/json", schema: ... }`)
All objects set `"additionalProperties": false`, list every key in `required`, and use `["<type>", "null"]` for nullable fields:

| # | Flow | Key Output Fields | Client Safeguards |
|---|---|---|---|
| **1** | **Food Photo / Text / Voice Estimation** | `meal_name`, `items[]` (`name`, `portion_description`, `estimated_grams`, `calories`, `protein_grams`, `carbs_grams`, `fat_grams`), `total_*`, `confidence`, `assumptions[]`, `clarifying_hint` | Recompute `total_*` from `items` if sum differs by `> 2 kcal`; map directly to immediate Best-Guess Card. |
| **2** | **Multi-Turn "Refine in Chat"** | `assistant_reply` (1–2 sentences), `meal_name`, `items[]`, `total_*`, `delta_calories`, `delta_protein_grams`, `delta_carbs_grams`, `delta_fat_grams`, `confidence`, `assumptions[]` | Stateless JSON-seeded turns (`store: false`); updates pinned live macro card atomically. |
| **3** | **Nutrition Facts Label OCR** | `is_nutrition_label`, `product_name`, `brand`, `serving_size_description`, `serving_weight_grams`, `serving_volume_ml`, `servings_per_container`, `per_serving{4 macros}`, `per_100g{4 macros}?`, `confidence`, `warnings[]` | Converts kJ-only labels (`÷ 4.184`); persists `FoodEntry(source: .aiLabel)` + saves to `CachedBarcodeFood` if `pendingBarcode != nil`. |
| **4** | **Fitdays 18+ Metric Report OCR** | `is_fitdays_report`, `measured_at_iso8601`, `weight_unit` (`"lb" \| "kg" \| null`), all 22 nullable metrics (`weight`, `bmi`, `body_fat_percent`, `fat_free_body_weight`, `muscle_rate_percent`, `muscle_mass`, `skeletal_muscle_percent`, `subcutaneous_fat_percent`, `visceral_fat`, `body_water_percent`, `bone_mass`, `protein_percent`, `protein_mass`, `fat_mass`, `bmr_kcal`, `metabolic_age`, `body_type`, `body_score`, `heart_rate_bpm`, `heart_index`, `standard_weight`, `obesity_degree_percent`), `confidence`, `warnings[]` | Converts masses to canonical `kg`; parses timezone-less ISO dates using `Calendar.autoupdatingCurrent`; validates against `BodyMetricBounds` in editable review sheet before saving `FitdaysOCRReport`. |

- **Settings "Test Connection":** Minimal `store: false` ping (`"Reply with OK."`, `thinking_level: "minimal"`, `max_output_tokens: 8`, ~15 tokens / ~\$0.000001).

### 4.3 `KeychainHelper.swift` Security Contract
- Pure `Security` framework (`SecItemUpdate` → fallback `SecItemAdd` atomic upsert), `nonisolated Sendable`.
- Accessibility: **`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`** + `kSecAttrSynchronizable = kCFBooleanFalse`.
- `accessGroup: String? = nil` by default (prevents `errSecMissingEntitlement -34018` on Free Personal Team).
- Exposed only via `RedactedSecret` (`description` prints `"<REDACTED_SECRET>"`; `maskedPreview` returns `"AIza••••••••a9F2"`).

---

## 5. HealthKit Query Strategy & Adaptive TDEE Mathematics

### 5.1 HealthKit Read-Only Contract (`HealthKitManager.swift`)
- **Zero write permissions** (`toShare: []`). **7 read types only:** `activeEnergyBurned`, `appleExerciseTime`, `bodyMass`, `bodyFatPercentage`, `leanBodyMass`, `workoutType()`, `heartRate`.
- **Daily Active Burn & Exercise Minutes (30d):** `HKStatisticsCollectionQueryDescriptor` with `.cumulativeSum` anchored to `Calendar.autoupdatingCurrent.startOfDay(for:)` and `DateComponents(day: 1)` (natively deduplicates Watch + iPhone intervals and handles 23h/25h DST days). Output stored in isolated `DailyActivitySummary` — structurally inaccessible to calorie budget math.
- **Workouts (90d, `limit: 500`):** `HKSampleQueryDescriptor` reading `workout.statistics(for: .activeEnergyBurned)` and `workout.statistics(for: .heartRate)` (with bounded fallback `HKStatisticsQueryDescriptor` only for recent third-party workouts lacking embedded HR stats). Cross-app `>= 80%` overlap deduplication prefers Apple Watch / HR-equipped record for weekly totals.
- **Fitdays / Smart Scale Body Comp (180d initial / 30d incremental):**
  1. Normalize `bodyMass`/`leanBodyMass` to `kg` and `bodyFatPercentage` (`raw <= 1.0 ? raw * 100 : raw`) clamped to `BodyMetricBounds`.
  2. Derive `dayKey` honoring `sample.metadata?[HKMetadataKeyTimeZone]` before falling back to `Calendar.autoupdatingCurrent`.
  3. 5-minute burst/duplicate collapse (priority: Fitdays > Bluetooth scale > manual; settled last reading on intentional re-weigh) → **Morning-First** daily representative (`04:00–11:59` earliest cluster, else earliest of day) → `±120s` triad alignment → persist `healthKitSampleUUID` into local-only `HealthKitBodyCache`.
- **Lifecycle & Midnight Rollover:** Sync on launch + `scenePhase == .active` (30s debounce + single-flight task coalescing + silent preservation on `HKError.errorDatabaseInaccessible`). Observe `.NSCalendarDayChanged` and `UIApplication.significantTimeChangeNotification` to auto-advance `selectedDayKey` at midnight and force a fresh HealthKit sync.

### 5.2 Trend Weight & Adaptive TDEE Engine (`AdaptiveTDEEEngine.swift`)

All math runs in canonical `kg` with $E_{\text{tissue}} = 7{,}700.0\text{ kcal/kg}$ inside a **pure, deterministic, `nonisolated` forward-pass engine** (`computeSeries(from:through: yesterdayKey)`):

1. **UI Trend Weight (Causal EMA, $\alpha = 0.10$, half-life $6.58\text{ d}$):**
   $$T_t = \alpha \tilde{W}_t + (1 - \alpha) T_{t-1}, \qquad T_0 = W_0$$
   - Short internal gaps ($\Delta t \le 7\text{ d}$): bounded linear interpolation.
   - Medium gaps ($8 \le \Delta t \le 14\text{ d}$): hold flat, then apply continuous-time catch-up $\alpha_{\Delta t} = 1 - (1 - 0.10)^{\Delta t}$ on return.
   - Long gaps ($\Delta t > 14\text{ d}$): re-anchor $T = W_{\text{return}}$ and increment chart segment ID to break the trend line cleanly.
2. **Adaptive TDEE (21-Day Rolling Window, Day-14 Unlock):**
   - **Intake Cutoff:** Strictly ends on **`yesterdayKey`** (never includes incomplete `today`).
   - **Intake Classification:**
     - **Logged Day** (`loggedCalories > 0`, not excluded, not suspected partial): **Included** ($I_d = \text{loggedCalories}$).
     - **Intentional Fast Day** (`DayStatus.isIntentionalFast == true` and `loggedCalories == 0`): **Included as `0 kcal`**.
     - **Unlogged Day** (`loggedCalories == 0 && !isIntentionalFast`): **Excluded**.
     - **Partial-Logging Guardrail:** Past days with `0 < loggedCalories < max(500, 0.40 * target)` and `!isIntentionalFast && !isPartialLogConfirmedComplete` are flagged for 1-tap review (`[Finish Logging]`, `[Exclude from TDEE]`, `[Keep as Complete]`) and conservatively excluded until confirmed so a forgotten afternoon never collapses TDEE.
   - **Robust Slope ($\hat{\beta}$ in `kg/day`):** 15-iteration **Huber-IRLS linear regression** ($\delta = 0.50\text{ kg}$) over observed scale weights indexed by exact dense calendar offset `dayIndex` (eliminates the ~264 kcal EMA startup lag bias and resists $\pm 1.5\text{ kg}$ travel/sodium spikes):
     $$\text{TDEE}_{\text{raw}}(t) = \text{clamp}\!\left(\bar{I}_w - 7{,}700.0 \cdot \hat{\beta}_{\text{Huber}},\; 1000,\; 6500\right)$$
   - **Damped Forward-Pass Outer Update:** Chronological pass from Day-14 unlock through `yesterdayKey`, stepping by $\Delta_t = \text{clamp}(\eta (\text{TDEE}_{\text{raw}}(t) - \text{TDEE}_{t-1}), -25, +25)$ ($\eta = 0.20$ when `.active`, $\eta = 0.10$ when `.lowConfidence`, flat hold when `.paused`). Zero persisted TDEE state needed; automatically generates the 30-day sparkline.
   - **4 Confidence States:** `.insufficientData` (`<14d`, `<10` valid intake days, or `<6` weigh-ins), `.lowConfidence` (`14–20d` or sparse coverage), `.active` (`>=21d`, `>=15/21` valid days, `>=4/7` last week, `>=9/21` weigh-ins, weigh-in `<=3d` old), `.paused(reason:)` (weigh-in `>7d` old or `<4/7` recent intake days).

---

## 6. SwiftUI UX & 4-Tab Layout Hierarchy

- **Visual System:** Adherence-neutral palette (MacroFactor-inspired: `Color.green` for in-tolerance, `Color.blue` Protein, `Color.teal` Carbs, `Color.purple` Fat, `Color.indigo` Intentional Fast, neutral `Color.orange` out-of-tolerance — **never shaming red**). Native iOS 26 Liquid Glass strictly on navigation chrome, floating tab bar (`.tabBarMinimizeBehavior(.onScrollDown)`), toolbars, and sheets; content cards stay crisp on `Color(.secondarySystemGroupedBackground)`. Root `TabView` uses `.tabViewStyle(.sidebarAdaptable)` for future iPad support.
- **Tab 1 — Diary (`DiaryView`):**
  - Top 7-day **Weekly Target Rings** (`S M T W T F S`, configurable Monday start via `weekStartsOnMonday` in Settings) with 5 deterministic states (Green within tolerance, Neutral Out-of-Tolerance, Slate/Indigo Intentional Fast, Dashed Unlogged, Faint Future). Horizontal day-swipe restricted strictly to the rings strip & summary card (never on `MealSlotsList`, preserving native row `.swipeActions`).
  - **Daily Summary Card:** `116 pt` Calorie Ring (tap flips Remaining ↔ Consumed; turns Green when entering tolerance band) + 3 horizontal macro bars (P/C/F only) using `MacroTargetCalculator` integer targets.
  - **Isolated Display-Only Watch Strip:** Muted `tertiarySystemGroupedBackground` capsule below the budget card showing Active Burn + Exercise Minutes + `"Display only"` pill (never `+`, never changes remaining calories).
  - **Contextual Intentional Fast Toggle:** Appears inline when `loggedKcal == 0` on today/past days (and always in `...` menu), with confirmation dialog if food exists and auto-clear + Undo toast if food is logged onto a Fast Day. Also surfaces yesterday's suspected partial-log banner if `< 40%` target.
  - **5 Fixed Meal Slots:** `Post-Workout`, `Breakfast`, `Lunch`, `Dinner`, `Snacks` — slim `52 pt` row when empty with conditional 1-tap `Copy Yesterday` chip.
  - **Zero-Typing `FoodLoggerSheet`:** Quick-Action Row (`AI Log`, `Barcode`, `Copy Prev`, `Quick Macros`) + `[ Presets | Recents (Multi-Add Plate) | Search ]`. AI Logger supports Photo + Text + native iOS keyboard dictation (zero mic permissions needed in v1; optional `SFSpeechRecognizer` only if Mic+Speech keys are added), returns an immediate editable Best-Guess Macro Card + optional `"Refine in Chat"` drawer with pinned live totals.
- **Tab 2 — Trends (`TrendsView`):**
  - **Apple Wallet-Style Macro Bar Chart:** `[ Week | Month ]` segmented control + `[ Calories | Protein | Carbs | Fat ]` pills + `.chartXSelection` tap/scrub with `.selection` haptics, dimmed unselected bars, dynamic readout header, dashed target `RuleMark`, and soft green tolerance band on Calories.
  - **Weight Trend Card:** `14D | 30D | 90D` muted scale dots + bold EWMA Trend Weight curve (line-broken across `>14d` gaps).
  - **Adaptive TDEE Card:** 21-day rolling estimate, 4 confidence states (`.insufficientData`, `.lowConfidence`, `.active`, `.paused`), 30-day sparkline, and methodology breakdown sheet (explicitly listing excluded unlogged days, included 0-kcal fast days, and any excluded partial days).
  - **Fitdays Body Comp Card:** Core 2×3 tile grid + 1-tap `PhotosPicker` (`Import Fitdays`) + `PasteButton` + drill-down to all 18+ metrics.
- **Tab 3 — Workouts (`WorkoutsView`):** Strictly read-only `HKWorkout` chronological list with compact weekly summary card, auto-hidden type filter chips, optional read-only detail sheet, and privacy-accurate `ContentUnavailableView`.
- **Tab 4 — Settings (`SettingsView`):**
  - Daily Calorie Target (default `2,500 kcal`).
  - **100%-Locked Macro Split** (default `45% C / 25% F / 30% P`): single-macro padlock + largest-remainder integer rebalancing guarantees `C + F + P == 100%` on every drag; honest rounded-calorie footer (`"188g P · 281g C · 69g F (≈ 2,497 kcal rounded · 100%)"`); restamps today's `DayStatus` (`forceRestampIfToday: true`) on edit while preserving past days' snapshots.
  - **Green Ring Tolerance:** `[ Percentage (%) | Fixed (kcal) ]` (default `±10%` / `±150 kcal`) with live green-zone preview.
  - **Gemini API Key:** Masked `SecureField`, Keychain status badge, `"Test Connection"`, `"Remove Key"`.
  - **HealthKit Status** (privacy-accurate: `Not Requested` / `Active · Last sample ...` / `Requested · No data found` — never misusing write-only `authorizationStatus`).
  - **Backup & Personal Team Safety:** JSON Export/Import (`Merge` vs `Replace`), Food/Body CSV Export/Import, Day 5–6 Free Personal Team expiry banner (from `MobileProvisionParser`), and Paid ADP Team-Switch backup warning.

---

## 7. Phased Implementation Plan (Phases 1–4)

Starting cleanly from the existing `ashzirkle/FuelAndForge` Xcode project:

### Phase 1 — Repo Repair, Foundation, Persistence & HealthKit Core
1. **Fix Repo & Signing Wiring:** Remove deleted `Item.self` references in `FuelAndForgeApp.swift` & `ContentView.swift`; populate `FuelAndForge.entitlements` (`com.apple.developer.healthkit = true`, empty `access` array); wire `CODE_SIGN_ENTITLEMENTS`, `INFOPLIST_KEY_NSHealthShareUsageDescription`, and `INFOPLIST_KEY_NSCameraUsageDescription` into Debug & Release; create sibling `FuelAndForgeTests` Swift Testing target.
2. **Persistence & Domain Core:** Implement `DomainEnums.swift`, `MacroTargetCalculator.swift`, `FuelAndForgeSchemaV1.swift`, `FuelAndForgePersistence.swift` (dual `ModelConfiguration` + `default.store` cleanup), and `Repositories.swift`.
3. **HealthKit & Lifecycle:** Implement `HealthKitManager.swift` (7 read types, `.cumulativeSum` daily activity, `limit: 500` workouts + overlap dedupe, Fitdays body comp triad alignment → local `HealthKitBodyCache`, 30s debounce + locked-device guard) and `MobileProvisionParser.swift`.
4. **Root Navigation & Midnight Rollover:** Build `RootTabView.swift` with `.NSCalendarDayChanged` / `significantTimeChangeNotification` observers and Settings v1 (Targets, 100%-locked Macro Split, Ring Tolerance, HealthKit status).
5. **Phase 1 Verification Gate:** `CloudKitShapeTests`, `DayKeyAndSettingsTests`, and clean physical iPhone 16 build + HealthKit smoke test.

### Phase 2 — Diary Tab, Rapid Logging & Read-Only Workouts
1. **Diary Core UI:** Implement `WeeklyTargetRingsStrip`, `DailySummaryCard`, isolated `WatchActivityStrip`, contextual `IntentionalFastBanner`, and the 5 fixed `MealSlotCard`s (`Post-Workout`, `Breakfast`, `Lunch`, `Dinner`, `Snacks`).
2. **Minimal-Typing Logger (`FoodLoggerSheet`):** Implement 1-tap `MealPreset` management & logging, `RecentFoodsService` with Multi-Add Draft Plate, `Copy Previous Day` checklist & `Copy Specific Meal Slot`, `Quick Macros`, and `EditFoodEntrySheet` with Undo toasts.
3. **Workouts Tab (`WorkoutsView`):** Implement read-only `HKWorkout` chronological list, weekly summary card, type filter chips, and detail sheet.
4. **Phase 2 Verification Gate:** Full offline logging, copy-day, fast-day conflict guard, and midnight rollover tests on iPhone 16.

### Phase 3 — Barcode Scanner, Gemini 3.5 Flash-Lite Pipeline & Keychain
1. **Security & Image Pipeline:** Implement `KeychainHelper.swift` (`WhenUnlockedThisDeviceOnly`, `RedactedSecret`) + Settings API Key UI with `"Test Connection"`, and `ImagePreprocessor.swift` (ImageIO downscaling, scrolling Fitdays width guard, 100% EXIF/GPS strip).
2. **Barcode Pipeline:** Implement `BarcodeNormalizer.swift`, `OpenFoodFactsClient.swift` (12-field v2 query, dual 200/404 `status == 0`, kJ/kcal + `.servingVs100gMismatch` guard), `CachedBarcodeFood` lookup, and `BarcodeScannerView.swift` (`DataScannerViewController` with simulator/denied fallback & in-camera Label OCR transition).
3. **Gemini Multimodal Flows (`GeminiClient.swift`):** Wire all 4 `v1/interactions` schemas (`store: false`), run live schema compilation smoke test against `gemini-3.5-flash-lite`, then build `AILoggerView` (immediate Best-Guess Macro Card + native keyboard dictation) and `AIRefineChatSheet` (stateless multi-turn drawer with pinned live totals).
4. **Phase 3 Verification Gate:** `BarcodeAndOFFTests`, `GeminiClientTests` (`URLProtocol` mocks for 401/429/503/incomplete/fenced JSON + live smoke test), and end-to-end barcode miss → label OCR → offline re-scan verification.

### Phase 4 — Trends Tab, Adaptive TDEE, Fitdays OCR & Lossless Backup
1. **Adaptive TDEE & Weight Engine:** Implement `AdaptiveTDEEEngine.swift` (pure forward-pass `computeSeries(through: yesterdayKey)`, Huber-IRLS, 8–14d gap decay, `<40%` partial-log guardrail) and verify against the 21-day worked unit test fixture (`2,470 kcal ± 10 kcal`).
2. **Trends UI (`TrendsView`):** Build Apple Wallet-style `MacroTrendsCard` (`Week | Month`, `chartXSelection`, haptic ticks, dashed target line), `WeightTrendCard` (scale dots + segmented EWMA curve), and `AdaptiveTDEECard` (all 4 states + methodology breakdown + partial-log review banner).
3. **Fitdays 18-Metric OCR:** Build `FitdaysBodyCompCard` (`PhotosPicker` + `PasteButton` + `BodyCompositionService` in-memory merge of `HealthKitBodyCache` & `FitdaysOCRReport`) and `FitdaysImportReviewSheet`.
4. **Lossless JSON & CSV Backup (`BackupService.swift`):** Wire `FuelAndForgeBackupV1` JSON Export/Import (`Merge` & `Replace` with rollback) and RFC 4180 `FoodLog.csv` / `BodyLog.csv` Export/Import in Settings.
5. **Phase 4 Verification Gate:** `AdaptiveTDEEEngineTests`, `BackupServiceTests` (idempotent re-import, rollback on error, CSV formula-injection hygiene), and full physical-device end-to-end QA pass (light/dark mode, offline mode, Day 5–6 expiry banner).
