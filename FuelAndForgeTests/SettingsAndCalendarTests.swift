import Foundation
import HealthKit
import SwiftData
import Testing
@testable import FuelAndForge

@Suite("Macro Targets, DayStatus Snapshots, Provisioning & Workout Dedupe")
struct SettingsAndCalendarTests {
    @Test("100%-locked macro split rebalancing always sums to 100 with and without a locked axis")
    func macroSplitRebalancing() {
        let base = MacroPercentageSplit(carbs: 45, fat: 25, protein: 30)
        let unlocked = MacroTargetCalculator.rebalance(current: base, changing: .protein, to: 40, locked: nil)
        #expect(unlocked.total == 100)
        #expect(unlocked.protein == 40)

        let lockedProtein = MacroTargetCalculator.rebalance(current: base, changing: .carbs, to: 50, locked: .protein)
        #expect(lockedProtein.total == 100)
        #expect(lockedProtein.protein == 30)
        #expect(lockedProtein.carbs == 50)
        #expect(lockedProtein.fat == 20)

        // Verify integer rounding consistency (XM-07)
        let resolved = MacroTargetCalculator.resolve(calories: 2500, carbsPercent: 45, fatPercent: 25, proteinPercent: 30)
        #expect(resolved.proteinGrams == 188)
        #expect(resolved.carbsGrams == 281)
        #expect(resolved.fatGrams == 69)
        #expect(resolved.roundedMacroCalories == 2497)
    }

    @Test("Editing Settings restamps today while preserving yesterday's historical target snapshot (R-11)")
    @MainActor
    func settingsRestampPreservesHistory() throws {
        let container = try FuelAndForgePersistence.makeModelContainer(inMemory: true)
        let ctx = container.mainContext
        let settings = AppSettingsRepository.canonical(in: ctx)
        settings.dailyCalorieTarget = 2500

        let yesterday = DayKey.yesterday()
        let today = DayKey.today()

        _ = DayStatusRepository.ensureStamped(for: yesterday, settings: settings, in: ctx)
        _ = DayStatusRepository.ensureStamped(for: today, settings: settings, in: ctx)

        settings.dailyCalorieTarget = 2200
        settings.toleranceMode = .calories
        settings.ringToleranceCalories = 125
        _ = DayStatusRepository.ensureStamped(for: today, settings: settings, forceRestampIfToday: true, in: ctx)

        let yStatus = DayStatusRepository.canonical(for: yesterday, in: ctx)!
        let tStatus = DayStatusRepository.canonical(for: today, in: ctx)!
        #expect(yStatus.resolvedTarget(fallback: settings).calories == 2500)
        #expect(yStatus.resolvedTarget(fallback: settings).toleranceMode == .percent)
        #expect(tStatus.resolvedTarget(fallback: settings).calories == 2200)
        #expect(tStatus.resolvedTarget(fallback: settings).toleranceMode == .calories)
    }

    @Test("MobileProvisionParser detects 7-day Personal Team profile expiry warning on Day 6 (R-06)")
    func personalTeamProfileExpiryParser() {
        let plistXML = """
        junk-cms-header<?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>CreationDate</key>
            <date>2026-12-22T12:00:00Z</date>
            <key>ExpirationDate</key>
            <date>2026-12-29T12:00:00Z</date>
        </dict>
        </plist>junk-cms-footer
        """
        let day6 = ISO8601DateFormatter().date(from: "2026-12-28T12:00:00Z")!
        let parsed = MobileProvisionParser.parse(profileData: Data(plistXML.utf8), now: day6)
        #expect(parsed != nil)
        #expect(parsed?.isShortLivedPersonalTeam == true)
        #expect(parsed?.daysRemaining == 1)
        #expect(parsed?.shouldShowExpiryWarning == true)
    }

    @Test("WorkoutDeduplicator collapses >= 80% Watch + Strava overlap and prefers Apple Watch (R-15)")
    func workoutOverlapDeduplication() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let strava = WorkoutSummary(
            id: UUID(), dayKey: "2026-12-29", activityType: .running,
            displayName: "Running", symbolName: "figure.run",
            startDate: t0, endDate: t0.addingTimeInterval(1800), durationSeconds: 1800,
            activeCaloriesKcal: 310, totalDistanceMeters: 5000,
            averageHeartRateBPM: nil, maxHeartRateBPM: nil,
            sourceName: "Strava", isAppleWatchSource: false
        )
        let watch = WorkoutSummary(
            id: UUID(), dayKey: "2026-12-29", activityType: .running,
            displayName: "Running", symbolName: "figure.run",
            startDate: t0.addingTimeInterval(30), endDate: t0.addingTimeInterval(1810), durationSeconds: 1780,
            activeCaloriesKcal: 325, totalDistanceMeters: 5000,
            averageHeartRateBPM: 152, maxHeartRateBPM: 174,
            sourceName: "Apple Watch", isAppleWatchSource: true
        )

        let deduped = WorkoutDeduplicator.deduplicateForTotals([strava, watch])
        #expect(deduped.count == 1)
        #expect(deduped.first?.isAppleWatchSource == true)
    }
}
