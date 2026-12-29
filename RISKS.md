# Fuel & Forge — Red-Team Risk Checklist & Reconciliation Audit (`RISKS.md`)

**Audit Date:** December 29, 2026  
**Scope Audited:** UX Spec, HealthKit/Fitdays/TDEE Spec, AI/Barcode/Keychain Spec, SwiftData/CloudKit/Backup Spec, and live repository `ashzirkle/FuelAndForge` (`project.pbxproj`, entitlements, and Swift stubs).  
**Summary:** **14 cross-spec contradictions** identified and resolved in `SPEC.md`; **19 risks** ranked (**6 CRITICAL · 6 HIGH · 5 MEDIUM · 2 LOW**) with concrete engineering mitigations and verification tests.

---

## 1. Severity-Ranked Risk Checklist

### CRITICAL Risks (Blockers if Unmitigated)

| ID | Area | Failure Mode | Concrete Engineering Mitigation (Locked in `SPEC.md`) | Verification Test |
|---|---|---|---|---|
| **R-01** | CloudKit / Compliance | Storing HealthKit-derived body metrics in the CloudKit-bound SwiftData store violates **Apple Guideline 5.1.3** upon Paid ADP upgrade. | **Dual `ModelConfiguration`s** in one `ModelContainer`: `FuelAndForgeSynced.store` (CloudKit-ready; holds `FitdaysOCRReport`) vs. `FuelAndForgeLocal.store` (permanently `cloudKitDatabase: .none`; holds `HealthKitBodyCache`). Merge in memory by `dayKey`. | `CloudKitShapeTests` asserts `HealthKitBodyCache` is excluded from the synced configuration and zero `healthKitSampleUUID` attributes exist in synced models. |
| **R-02** | Adaptive TDEE Math | Single-day TDEE computation with unpersisted `previousSmoothedTDEE`, in-progress `today` in the intake window, and sparse array indexing causes same-day double-stepping and `-200` to `-500 kcal` morning errors. | Pure deterministic forward-pass `computeSeries(from:through: yesterdayKey)` over a dense contiguous calendar grid ending on **`yesterday`** for intake, with exact `dayIndex` offsets for Huber-IRLS. | Unit tests: (1) logging today's breakfast does not alter TDEE; (2) calling engine 10× returns byte-identical TDEE; (3) sparse vs. padded input gives identical slope; (4) 21-day worked fixture hits `2,470 ± 10 kcal`. |
| **R-03** | Adaptive TDEE Behavior | **Partial Logging Poisoning:** Logging only Breakfast (`450 kcal`) and forgetting Lunch/Dinner leaves `totalCalories > 0`, tanking the 21-day intake mean by `~100 kcal` per forgotten day. | Add `isExcludedFromTDEE` & `isPartialLogConfirmedComplete` to `DayStatus`. Flag past non-fast days with `0 < kcal < max(500, 0.40 * target)`, conservatively exclude until confirmed, and surface a 1-tap Diary/Trends review banner (`[Finish Logging]` · `[Exclude from TDEE]` · `[Keep]`). | Unit test: 20 days at `2,500 kcal` + 1 forgotten `450 kcal` day produces identical TDEE to 20-day dataset; confirms `450/2500` flags while `2100/2500` passes. |
| **R-04** | Repo / Xcode 26 Build | Committed repo fails to build & crashes at runtime: `Item.swift` deleted while still referenced in `FuelAndForgeApp.swift` & `ContentView.swift`; `FuelAndForge.entitlements` is `<dict/>`; `CODE_SIGN_ENTITLEMENTS`, `NSHealthShareUsageDescription`, `NSCameraUsageDescription`, and `FuelAndForgeTests` are all missing. | Phase 1 Step 1 removes `Item` refs, wires `CODE_SIGN_ENTITLEMENTS`, populates HealthKit entitlements, adds HealthKit & Camera `INFOPLIST_KEY_*` descriptions in Debug & Release, and adds `FuelAndForgeTests` outside the synced app folder. | Clean `xcodebuild` + physical iPhone 16 launch requesting HealthKit & Camera with zero TCC crashes. |
| **R-05** | Xcode 26 Concurrency | `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` + `MEMBER_IMPORT_VISIBILITY = YES` cause `@MainActor`-isolated `Codable` DTOs/engines to fail compilation or stall the main thread inside `actor` clients and `@ModelActor` backup tasks. | Explicitly mark every pure DTO, enum, error, `AdaptiveTDEEEngine`, `BarcodeNormalizer`, `ImagePreprocessor`, `KeychainHelper`, `VersionedSchema`, and `SchemaMigrationPlan` as `nonisolated` with explicit module imports. | Zero concurrency warnings under Xcode 26 Approachable Concurrency; off-MainActor decode/export unit tests pass. |
| **R-06** | Free Personal Team Signing | **7-Day Profile Expiry & Paid ADP Team-Switch Wipe:** Deleting an expired app on Day 8 OR migrating from Free Team `P95HMR6TJ3` to a new Paid ADP Team ID forces uninstall and **permanently wipes SwiftData & Keychain**. | (1) `MobileProvisionParser` reads `embedded.mobileprovision` `ExpirationDate` and shows a calm Day 5–6 reminder (*"Re-run from Xcode — do NOT delete app & export JSON"*). (2) Prominent JSON backup warning before ADP Team upgrade. (3) Keep `KeychainHelper.accessGroup = nil` on Free Team (prevents `errSecMissingEntitlement -34018`). (4) Omit Share Extension in v1. | Unit test `MobileProvisionParser` against sample plist XML; manual test verifying `⌘R` re-sign preserves SwiftData + Keychain. |

### HIGH Risks

| ID | Area | Failure Mode | Concrete Engineering Mitigation | Verification Test |
|---|---|---|---|---|
| **R-07** | Barcode Cache | Deriving local barcode cache from mutable `FoodEntry` loses `per100g`/`servingWeightGrams`, breaks on edit/delete/`>90d`, and 24h in-memory OFF `.notFound` cache blocks re-scans after Label OCR. | Dedicated CloudKit-safe `CachedBarcodeFood` `@Model` checked first; reduce OFF in-memory `.notFound` TTL to `5 min`; invalidate `.notFound` immediately when saving a Label OCR item. | Unit test: OFF miss → Label OCR save → delete `FoodEntry` → offline re-scan resolves `< 50 ms` with full per-serving & per-100g macros. |
| **R-08** | Fitdays OCR | Capping `targetMaxEdge = 2048` shrinks tall scrolling Fitdays screenshots (`1179 × 6000`, `5:1`) to `402 px` wide, smudging small table digits; standard `ISO8601DateFormatter` fails on timezone-less timestamps. | For `.fitdaysReport` with `aspectRatio > 2.5`, preserve **short edge `>= 900 px`** (up to `4096 px` long edge, or 2 overlapping vertical tiles if height `> 3600 px`). Parse timezone-less `measured_at_iso8601` in `Calendar.autoupdatingCurrent`. | Unit test `ImagePreprocessor` on synthetic `1179 × 6000` PNG (`min(w,h) >= 800`, `< 4 MB`); test `FitdaysDateParser` on `"2026-12-29T07:15:00"` and `"2026-12-29"`. |
| **R-09** | Privacy / Gemini API | `store: true` retains meal photos on Google servers (1d Free / 55d Paid) and introduces expired-`previous_interaction_id` failure modes on ~80% of meals that never enter chat refinement. | Default **all 4 flows to `"store": false`**. Multi-turn `"Refine in Chat"` sends compact prior JSON + chat history (`~300` tokens, zero photo re-upload, zero Google server retention). | `URLProtocol` mock test asserts `"store": false` in serialized HTTP body across all 4 endpoints and verifies multi-turn stateless refinement. |
| **R-10** | Timezone / Midnight / DST | Caching `Calendar.current` at init breaks after flights/DST; leaving the app open past midnight leaves Diary stuck on yesterday and 30s HealthKit cooldown suppresses refresh. | Always call `Calendar.autoupdatingCurrent` dynamically; observe `.NSCalendarDayChanged` + `UIApplication.significantTimeChangeNotification` to auto-advance `selectedDayKey` and force HealthKit refresh; honor `HKMetadataKeyTimeZone` on body mass samples. | Unit tests for `LAX → NYC` shift, 23h/25h DST transitions, and `.NSCalendarDayChanged` midnight rollover. |
| **R-11** | Settings / Rings | Editing targets in Settings leaves today's `DayStatus` stale (`forceRestampIfToday = false`); historical rings read live tolerance instead of snapshots; integer macro rounding (`2,497 ≠ 2,500`) causes false footer arithmetic. | Settings edits call `ensureStamped(..., forceRestampIfToday: true)`; `DayStatus.resolvedTarget(fallback:)` reads historical snapshots; shared `MacroTargetCalculator` outputs integer grams everywhere with honest `≈ 2,497 kcal rounded` copy. | Unit test: edit `2,500 → 2,200 kcal` mid-day → today updates to `2,200`, yesterday stays `2,500` with yesterday's tolerance snapshot. |
| **R-12** | TDEE Gap Decay | An `8–14` day weigh-in gap holds EMA flat and applies only a single-day `α = 0.10` step on return; sustained creatine water loading shifts slope for ~2 weeks. | Apply continuous-time catch-up `α_gap = 1 - pow(0.9, Double(gap))` for `8...14` day gaps (`> 14` days re-anchors + breaks chart line segment); document creatine settling in TDEE methodology sheet. | Unit test: 10-day gap with `-1.5 kg` real loss moves trend weight by `~65%` (`1 - 0.9^10`) on return rather than `10%`. |

### MEDIUM & LOW Risks

| ID | Severity | Area | Failure Mode | Concrete Mitigation |
|---|---|---|---|---|
| **R-13** | **MEDIUM** | Open Food Facts | Crowdsourced OFF entries frequently copy `per_100g` verbatim into `per_serving` (3× calorie error on 30g bars). | Add `.servingVs100gMismatch` flag when `|perServing - per100g * g/100| > max(20, 25%)` + 1-tap Label OCR verify. |
| **R-14** | **MEDIUM** | VisionKit / Camera | `DataScannerViewController` throws on Simulator/unsupported hardware; rapid frames fire duplicate lookups; denied camera leaves blank screen. | Gate on `isSupported && isAvailable` + camera auth check; call `stopScanning()` on first valid Mod-10 read; render clean fallback (`[Open Settings]`, `[Type Barcode]`, `[Pick Label Photo]`). |
| **R-15** | **MEDIUM** | HealthKit Workouts | `limit: 100` truncates 90-day history for 2-a-day athletes; Watch + Strava overlap double-counts weekly sessions. | Raise `fetchWorkouts` limit to `500`; implement `>= 80%` overlap deduplication preferring Apple Watch / HR-equipped record for weekly summary totals. |
| **R-16** | **MEDIUM** | SwiftUI Gestures | Horizontal day-swipe over `MealSlotsList` collides with trailing swipe-to-delete and vertical scroll. | Restrict horizontal swipe strictly to `WeeklyTargetRingsStrip` and `DailySummaryCard`; keep `MealSlotsList` unimpeded for native `.swipeActions`. |
| **R-17** | **MEDIUM** | Gemini API | Ignoring `response.status != "completed"` decodes truncated JSON; strict schema grammar can reject nuanced nullable+enum rules with `400`. | Verify `status == "completed"` before decoding (`"incomplete"` retries once with higher token cap); run a Phase 3 live smoke test on all 4 schemas against `POST /v1/interactions`. |
| **R-18** | **LOW** | Backup / CSV | Unsanitized CSV text cells starting with `=`, `+`, `@`, `\t` trigger spreadsheet formula execution; failed `.replace` leaves dirty context. | Prefix dangerous leading chars on **text-only** CSV columns; call `context.rollback()` in `.replace` `catch` block. |
| **R-19** | **LOW** | Xcode Hygiene | `PBXFileSystemSynchronizedRootGroup` compiles any stray `.swift` file placed inside `FuelAndForge/FuelAndForge/`. | Keep `FuelAndForgeTests/` as a sibling directory outside the synced app folder and keep scratch docs out of `FuelAndForge/`. |

---

## 2. Free Personal Team 7-Day Expiry & Migration Survival Matrix

| Scenario | SwiftData (`Synced` + `Local` Stores) | Keychain (Gemini API Key) | User Guidance |
|---|---|---|---|
| **Day 8 Re-Sign via Xcode (`⌘R`)** *(same Team `P95HMR6TJ3` + Bundle ID `com.zirkle.FuelAndForge`)* | **SURVIVES 100%** | **SURVIVES 100%** | Standard weekly refresh; never uninstall first. |
| **Delete Expired App Icon, Then Reinstall** | **WIPED PERMANENTLY** | Orphaned / lost | Prevent via Day 5–6 `MobileProvisionParser` warning banner. |
| **Upgrade to Paid \$99/yr ADP (New Team ID)** | **WIPED ON REINSTALL** | **UNREADABLE** (new `AppIdentifierPrefix`) | **Mandatory:** Export `FuelAndForge-Backup-*.json` to iCloud Drive/Files BEFORE switching Team IDs, then restore via JSON Import + re-enter Gemini key. |
| **Add `FuelAndForgeShare` on Free Personal Team** | Automatic Signing fails immediately (`App Groups` unsupported) | N/A | **Locked out of v1.** Enable only after Paid ADP enrollment. |

---

## 3. Cross-Spec Reconciliation Log (All 14 Mismatches Resolved in `SPEC.md`)

1. **XM-01 (HealthKit vs. CloudKit Guideline 5.1.3):** Split `BodySnapshot` into synced `FitdaysOCRReport` + permanently local `HealthKitBodyCache`.
2. **XM-02 (Missing `healthKitSampleUUID`):** Added `healthKitSampleUUID: String` to `HealthKitBodyMeasurement` → `HealthKitBodyCache`.
3. **XM-03 (Fitdays Field Names & Missing Metrics):** Locked canonical names (`leanBodyMassKg`, `visceralFatIndex`, `metabolicAgeYears`, `standardWeightKg`, `obesityDegreePercent`, `proteinMassKg`, `fatMassKg`) and added `protein_mass` + `fat_mass` to Gemini Schema 4.
4. **XM-04 (Body Plausibility Bounds):** Unified into one shared `BodyMetricBounds` constant struct (`25...350 kg`, `2...75%` body fat).
5. **XM-05 (Barcode Cache & Label Source):** Added dedicated `CachedBarcodeFood` `@Model` and locked Label OCR entries to `FoodEntrySource.aiLabel`.
6. **XM-06 (Ring Tolerance Modes):** Locked `RingToleranceMode` to 2 cases (`.percent` / `.calories`) matching Settings UI + historical `DayStatus.resolvedTarget(fallback:)`.
7. **XM-07 (Macro Rounding Drift):** Unified `MacroTargetCalculator` integer grams everywhere + honest rounded calorie footer copy (`≈ 2,497 kcal rounded`).
8. **XM-08 (Partial-Log TDEE Fields):** Added `isExcludedFromTDEE` & `isPartialLogConfirmedComplete` to `DayStatus`, `DailyEnergyInput`, `FuelAndForgeBackupV1`, and UI.
9. **XM-09 (Adaptive TDEE Window & States):** Locked to **21-day rolling** (Day-14 unlock) across math & UI + added the 4th **`.paused`** UI card state.
10. **XM-10 (Fast Day + Food Precedence):** Enforced write-path invariants + read-path safety (`loggedCalories > 0` wins and repairs stale `isIntentionalFast`).
11. **XM-11 (Share Extension & Shortcuts Scope):** Dropped `AppIntent` Shortcut from v1 (strictly honoring "No Apple Shortcuts"); unified paid v2 App Group inbox folder to `PendingFitdaysScans` (no URL-scheme hacks).
12. **XM-12 (Week Start Day):** Exposed `weekStartsOnMonday` (default `false` → `S M T W T F S`) in Settings driving both Diary Weekly Rings and Trends `Week` chart.
13. **XM-13 (Voice Dictation Permissions):** Locked v1 to native iOS keyboard dictation (zero mic permissions/TCC crash risk); custom `SFSpeechRecognizer` mic button requires wiring `NSMicrophoneUsageDescription` + `NSSpeechRecognitionUsageDescription`.
14. **XM-14 (Calendar & Timezone Safety):** Banned stored `Calendar.current`; enforced `Calendar.autoupdatingCurrent` everywhere.

---

## 4. "Must-Fix Before Phase 1" Go/No-Go Checklist

- [ ] **1.** Remove deleted `Item.self` refs; populate `FuelAndForge.entitlements` (HealthKit); wire `CODE_SIGN_ENTITLEMENTS`, `NSHealthShareUsageDescription`, and `NSCameraUsageDescription` into Debug & Release.
- [ ] **2.** Add sibling `FuelAndForgeTests` Swift Testing target outside the synced `FuelAndForge/` app group.
- [ ] **3.** Implement dual `ModelConfiguration` (`FuelAndForgeSynced.store` + permanently local `FuelAndForgeLocal.store` for `HealthKitBodyCache`).
- [ ] **4.** Lock canonical 22-field Fitdays OCR + `BodyMetricBounds` mapping (including `protein_mass`, `fat_mass`, `healthKitSampleUUID`).
- [ ] **5.** Implement `CachedBarcodeFood` `@Model`, `5 min` OFF `.notFound` TTL, `.servingVs100gMismatch` guard, and `FoodEntrySource.aiLabel`.
- [ ] **6.** Implement pure forward-pass `AdaptiveTDEEEngine.computeSeries(through: yesterdayKey)` with `< 40%` partial-log guardrail, 8–14d gap decay, and 21-day rolling + `.paused` UI state.
- [ ] **7.** Implement `MacroTargetCalculator`, 2-mode `RingToleranceMode`, historical `DayStatus.resolvedTarget(fallback:)`, and `forceRestampIfToday: true` on Settings edits.
- [ ] **8.** Mark all pure DTOs, enums, engines, `KeychainHelper`, `VersionedSchema`, and `SchemaMigrationPlan` `nonisolated` with explicit module imports.
- [ ] **9.** Preserve `>= 900 px` width on scrolling Fitdays screenshots, parse local ISO dates, default Gemini `store: false` across all 4 flows, and validate `status == "completed"`.
- [ ] **10.** Enforce `Calendar.autoupdatingCurrent`, observe `.NSCalendarDayChanged` + `significantTimeChangeNotification`, wire `weekStartsOnMonday`, and raise `fetchWorkouts` limit to `500` with overlap dedupe.
- [ ] **11.** Keep Share Extension & Shortcuts out of v1; implement `MobileProvisionParser` Day 5–6 expiry reminder and Paid ADP backup notice.
- [ ] **12.** Guard `DataScannerViewController` (`isSupported && isAvailable` + `stopScanning()` on first valid read) and keep horizontal day-swipe off `MealSlotsList`.
