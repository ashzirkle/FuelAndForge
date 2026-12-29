import Foundation
import HealthKit
import Observation
import SwiftData

// MARK: - nonisolated Sendable DTOs (Isolated from Calorie Budget)

/// Display-only activity metrics. Structurally NEVER added to calorie budget.
public nonisolated struct DailyActivitySummary: Identifiable, Sendable, Equatable {
    public let dayKey: String
    public let date: Date
    public let activeCaloriesKcal: Double
    public let exerciseMinutes: Double
    public var id: String { dayKey }
}

/// Strictly read-only workout representation for the Workouts tab.
public nonisolated struct WorkoutSummary: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let dayKey: String
    public let activityType: HKWorkoutActivityType
    public let displayName: String
    public let symbolName: String
    public let startDate: Date
    public let endDate: Date
    public let durationSeconds: TimeInterval
    public let activeCaloriesKcal: Double?
    public let totalDistanceMeters: Double?
    public let averageHeartRateBPM: Double?
    public let maxHeartRateBPM: Double?
    public let sourceName: String
    public let isAppleWatchSource: Bool
}

/// Deduplicated daily representative body composition sample from HealthKit (stored in local HealthKitBodyCache only).
public nonisolated struct HealthKitBodyMeasurement: Identifiable, Sendable, Equatable {
    public let healthKitSampleUUID: String
    public let dayKey: String
    public let recordedAt: Date
    public let weightKg: Double
    public let bodyFatPercent: Double?
    public let leanBodyMassKg: Double?
    public let isLeanMassDerived: Bool
    public let sourceName: String
    public var id: String { dayKey }
}

public nonisolated enum HealthKitAuthState: Sendable, Equatable {
    case unavailable
    case notDetermined
    case requested
}

// MARK: - Workout Deduplication Utility (Test-Friendly)

public nonisolated enum WorkoutDeduplicator {
    /// Deduplicates overlapping workouts (>= 80% overlap of shorter duration, same activity type)
    /// preferring Apple Watch or HR-equipped sessions for weekly summary totals.
    public static func deduplicateForTotals(_ workouts: [WorkoutSummary]) -> [WorkoutSummary] {
        guard workouts.count > 1 else { return workouts }
        let sorted = workouts.sorted { $0.startDate < $1.startDate }
        var kept: [WorkoutSummary] = []

        for candidate in sorted {
            if let matchIdx = kept.firstIndex(where: { existing in
                guard existing.activityType == candidate.activityType else { return false }
                let overlapStart = max(existing.startDate, candidate.startDate)
                let overlapEnd = min(existing.endDate, candidate.endDate)
                let overlap = overlapEnd.timeIntervalSince(overlapStart)
                guard overlap > 0 else { return false }
                let shorter = max(1.0, min(existing.durationSeconds, candidate.durationSeconds))
                return (overlap / shorter) >= 0.80
            }) {
                let existing = kept[matchIdx]
                if qualityScore(candidate) > qualityScore(existing) {
                    kept[matchIdx] = candidate
                }
            } else {
                kept.append(candidate)
            }
        }
        return kept.sorted { $0.startDate > $1.startDate }
    }

    private static func qualityScore(_ w: WorkoutSummary) -> Int {
        var score = 0
        if w.isAppleWatchSource { score += 10 }
        if w.averageHeartRateBPM != nil { score += 5 }
        if w.activeCaloriesKcal != nil { score += 2 }
        return score
    }
}

// MARK: - HealthKitManager

@Observable
@MainActor
public final class HealthKitManager {
    private let healthStore = HKHealthStore()

    public private(set) var authState: HealthKitAuthState = .notDetermined
    public private(set) var dailyActivity30d: [DailyActivitySummary] = []
    public private(set) var recentWorkouts: [WorkoutSummary] = []
    public private(set) var bodyMeasurements: [HealthKitBodyMeasurement] = []
    public private(set) var isSyncing: Bool = false
    public private(set) var lastSuccessfulSyncAt: Date?
    public private(set) var lastErrorMessage: String?

    private let minForegroundCooldown: TimeInterval = 30
    private var inFlightTask: Task<Void, Never>?
    private var hrFallbackCache: [UUID: (avg: Double?, max: Double?)] = [:]

    /// Strictly 7 read-only types (zero write permissions).
    public static let readTypes: Set<HKObjectType> = [
        HKQuantityType(.activeEnergyBurned),
        HKQuantityType(.appleExerciseTime),
        HKQuantityType(.bodyMass),
        HKQuantityType(.bodyFatPercentage),
        HKQuantityType(.leanBodyMass),
        HKObjectType.workoutType(),
        HKQuantityType(.heartRate)
    ]

    public init() {}

    public func activity(for dayKey: String) -> DailyActivitySummary? {
        dailyActivity30d.first { $0.dayKey == dayKey }
    }

    public var todayActivity: DailyActivitySummary? {
        activity(for: DayKey.today())
    }

    // MARK: - Authorization

    public func checkAuthorizationStatus() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            authState = .unavailable
            return
        }
        do {
            let status = try await healthStore.statusForAuthorizationRequest(
                toShare: [],
                read: Self.readTypes
            )
            authState = (status == .shouldRequest) ? .notDetermined : .requested
        } catch {
            authState = .notDetermined
        }
    }

    public func requestAuthorization(modelContext: ModelContext? = nil) async {
        guard HKHealthStore.isHealthDataAvailable() else {
            authState = .unavailable
            return
        }
        do {
            try await healthStore.requestAuthorization(toShare: [], read: Self.readTypes)
            authState = .requested
            await refreshIfNeeded(force: true, modelContext: modelContext)
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Launch & Foreground Sync (30s Debounce + Single-Flight)

    public func refreshIfNeeded(force: Bool = false, modelContext: ModelContext? = nil) async {
        guard HKHealthStore.isHealthDataAvailable() else {
            authState = .unavailable
            return
        }
        if authState == .notDetermined {
            await checkAuthorizationStatus()
            guard authState == .requested else { return }
        }
        if !force, let last = lastSuccessfulSyncAt,
           Date().timeIntervalSince(last) < minForegroundCooldown {
            return
        }
        if let existing = inFlightTask {
            await existing.value
            return
        }

        let task = Task { [weak self] in
            guard let self else { return }
            self.isSyncing = true
            defer {
                self.isSyncing = false
                self.inFlightTask = nil
            }
            await self.performFullSync(modelContext: modelContext)
        }
        inFlightTask = task
        await task.value
    }

    private func performFullSync(modelContext: ModelContext?) async {
        let now = Date()
        let bodyLookbackDays = bodyMeasurements.isEmpty ? 180 : 30
        do {
            async let activity = fetchDailyActivity(days: 30, endingAt: now)
            async let workouts = fetchWorkouts(days: 90, endingAt: now)
            async let body = fetchBodyComposition(days: bodyLookbackDays, endingAt: now)

            let (fetchedActivity, fetchedWorkouts, fetchedBody) = try await (activity, workouts, body)
            self.dailyActivity30d = fetchedActivity
            self.recentWorkouts = fetchedWorkouts
            if bodyLookbackDays == 180 || self.bodyMeasurements.isEmpty {
                self.bodyMeasurements = fetchedBody
            } else {
                var mergedByDay = Dictionary(uniqueKeysWithValues: self.bodyMeasurements.map { ($0.dayKey, $0) })
                for item in fetchedBody { mergedByDay[item.dayKey] = item }
                self.bodyMeasurements = mergedByDay.values.sorted { $0.dayKey < $1.dayKey }
            }
            if let modelContext {
                BodyCompositionService.syncHealthKitCache(measurements: fetchedBody, in: modelContext)
            }
            self.lastSuccessfulSyncAt = Date()
            self.lastErrorMessage = nil
        } catch let hkError as HKError where hkError.code == .errorDatabaseInaccessible {
            // Locked device: preserve existing cached values silently.
            return
        } catch {
            self.lastErrorMessage = error.localizedDescription
        }
    }

    // MARK: - 1. Daily Active Burn & Exercise Minutes (Deduplicated .cumulativeSum)

    private func fetchDailyActivity(days: Int, endingAt now: Date) async throws -> [DailyActivitySummary] {
        let cal = Calendar.autoupdatingCurrent
        let todayStart = cal.startOfDay(for: now)
        guard let startDate = cal.date(byAdding: .day, value: -(days - 1), to: todayStart),
              let endDate = cal.date(byAdding: .day, value: 1, to: todayStart) else {
            return []
        }

        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: endDate, options: .strictStartDate)
        let interval = DateComponents(day: 1)

        let energyDesc = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.activeEnergyBurned), predicate: predicate),
            options: .cumulativeSum,
            anchorDate: todayStart,
            intervalComponents: interval
        )
        let exerciseDesc = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.appleExerciseTime), predicate: predicate),
            options: .cumulativeSum,
            anchorDate: todayStart,
            intervalComponents: interval
        )

        async let energyCollection = energyDesc.result(for: healthStore)
        async let exerciseCollection = exerciseDesc.result(for: healthStore)
        let (eCol, exCol) = try await (energyCollection, exerciseCollection)

        var kcalByDay: [String: Double] = [:]
        var minsByDay: [String: Double] = [:]
        var dateByDay: [String: Date] = [:]

        eCol.enumerateStatistics(from: startDate, to: now) { stats, _ in
            let key = DayKey.from(stats.startDate, calendar: cal)
            dateByDay[key] = stats.startDate
            kcalByDay[key] = stats.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0
        }
        exCol.enumerateStatistics(from: startDate, to: now) { stats, _ in
            let key = DayKey.from(stats.startDate, calendar: cal)
            dateByDay[key] = stats.startDate
            minsByDay[key] = stats.sumQuantity()?.doubleValue(for: .minute()) ?? 0
        }

        return dateByDay.keys.sorted().map { key in
            DailyActivitySummary(
                dayKey: key,
                date: dateByDay[key] ?? todayStart,
                activeCaloriesKcal: kcalByDay[key] ?? 0,
                exerciseMinutes: minsByDay[key] ?? 0
            )
        }
    }

    // MARK: - 2. Read-Only Workouts (limit: 500 + Bounded HR Fallback)

    private func fetchWorkouts(days: Int, endingAt now: Date) async throws -> [WorkoutSummary] {
        let cal = Calendar.autoupdatingCurrent
        let startDate = cal.date(byAdding: .day, value: -days, to: now) ?? now
        let datePred = HKQuery.predicateForSamples(withStart: startDate, end: now, options: .strictStartDate)

        let desc = HKSampleQueryDescriptor(
            predicates: [.workout(datePred)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)],
            limit: 500
        )
        let workouts = try await desc.result(for: healthStore)
        let bpmUnit = HKUnit.count().unitDivided(by: .minute())
        let energyType = HKQuantityType(.activeEnergyBurned)
        let hrType = HKQuantityType(.heartRate)

        var summaries: [WorkoutSummary] = []
        summaries.reserveCapacity(workouts.count)

        for (index, workout) in workouts.enumerated() {
            let activeKcal = workout.statistics(for: energyType)?.sumQuantity()?.doubleValue(for: .kilocalorie())
            var avgHR = workout.statistics(for: hrType)?.averageQuantity()?.doubleValue(for: bpmUnit)
            var maxHR = workout.statistics(for: hrType)?.maximumQuantity()?.doubleValue(for: bpmUnit)

            // Bounded fallback for recent third-party workouts lacking embedded HR statistics
            if avgHR == nil && index < 20 {
                if let cached = hrFallbackCache[workout.uuid] {
                    avgHR = cached.avg
                    maxHR = cached.max
                } else {
                    let hrPred = HKQuery.predicateForSamples(
                        withStart: workout.startDate,
                        end: workout.endDate,
                        options: .strictStartDate
                    )
                    let hrDesc = HKStatisticsQueryDescriptor(
                        predicate: .quantitySample(type: hrType, predicate: hrPred),
                        options: [.discreteAverage, .discreteMax]
                    )
                    if let hrStats = try? await hrDesc.result(for: healthStore) {
                        avgHR = hrStats.averageQuantity()?.doubleValue(for: bpmUnit)
                        maxHR = hrStats.maximumQuantity()?.doubleValue(for: bpmUnit)
                    }
                    hrFallbackCache[workout.uuid] = (avgHR, maxHR)
                }
            }

            let distanceMeters = workout.totalDistance?.doubleValue(for: .meter())
            let mapped = Self.mapWorkoutActivity(workout.workoutActivityType)
            let sourceName = workout.sourceRevision.source.name
            let bundleID = workout.sourceRevision.source.bundleIdentifier.lowercased()
            let isWatch = bundleID.contains("com.apple.health") || sourceName.lowercased().contains("watch")
            let tzID = workout.metadata?[HKMetadataKeyTimeZone] as? String
            let key = DayKey.from(workout.startDate, timeZoneIdentifier: tzID)

            summaries.append(WorkoutSummary(
                id: workout.uuid,
                dayKey: key,
                activityType: workout.workoutActivityType,
                displayName: mapped.name,
                symbolName: mapped.symbol,
                startDate: workout.startDate,
                endDate: workout.endDate,
                durationSeconds: workout.duration,
                activeCaloriesKcal: activeKcal,
                totalDistanceMeters: distanceMeters,
                averageHeartRateBPM: avgHR,
                maxHeartRateBPM: maxHR,
                sourceName: sourceName,
                isAppleWatchSource: isWatch
            ))
        }
        return summaries
    }

    // MARK: - 3. Smart Scale / Fitdays Body Composition (Burst Collapse + Morning-First + Triad Alignment)

    private func fetchBodyComposition(days: Int, endingAt now: Date) async throws -> [HealthKitBodyMeasurement] {
        let cal = Calendar.autoupdatingCurrent
        let startDate = cal.date(byAdding: .day, value: -days, to: now) ?? now
        let datePred = HKQuery.predicateForSamples(withStart: startDate, end: now, options: .strictStartDate)

        let massDesc = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.bodyMass), predicate: datePred)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .forward)]
        )
        let fatDesc = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.bodyFatPercentage), predicate: datePred)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .forward)]
        )
        let leanDesc = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.leanBodyMass), predicate: datePred)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .forward)]
        )

        async let massSamples = massDesc.result(for: healthStore)
        async let fatSamples = fatDesc.result(for: healthStore)
        async let leanSamples = leanDesc.result(for: healthStore)
        let (masses, fats, leans) = try await (massSamples, fatSamples, leanSamples)

        let validMasses = masses.filter {
            let kg = $0.quantity.doubleValue(for: .gramUnit(with: .kilo))
            return BodyMetricBounds.weightKg.contains(kg)
        }
        guard !validMasses.isEmpty else { return [] }

        var massByDay: [String: [HKQuantitySample]] = [:]
        for sample in validMasses {
            let tzID = sample.metadata?[HKMetadataKeyTimeZone] as? String
            let key = DayKey.from(sample.startDate, timeZoneIdentifier: tzID)
            massByDay[key, default: []].append(sample)
        }

        var fatByDay: [String: [HKQuantitySample]] = [:]
        for sample in fats {
            let tzID = sample.metadata?[HKMetadataKeyTimeZone] as? String
            let key = DayKey.from(sample.startDate, timeZoneIdentifier: tzID)
            fatByDay[key, default: []].append(sample)
        }

        var leanByDay: [String: [HKQuantitySample]] = [:]
        for sample in leans {
            let tzID = sample.metadata?[HKMetadataKeyTimeZone] as? String
            let key = DayKey.from(sample.startDate, timeZoneIdentifier: tzID)
            leanByDay[key, default: []].append(sample)
        }

        var results: [HealthKitBodyMeasurement] = []
        for dayKey in massByDay.keys.sorted() {
            guard let dayMasses = massByDay[dayKey],
                  let rep = Self.selectDailyRepresentative(dayMasses, calendar: cal) else {
                continue
            }
            let weightKg = rep.quantity.doubleValue(for: .gramUnit(with: .kilo))
            let repBundle = rep.sourceRevision.source.bundleIdentifier

            let matchedFat = Self.matchTriadSample(
                around: rep.startDate,
                preferredBundleID: repBundle,
                candidates: fatByDay[dayKey] ?? []
            ).flatMap { sample -> Double? in
                let raw = sample.quantity.doubleValue(for: .percent())
                let pct = raw <= 1.0 ? raw * 100.0 : raw
                return BodyMetricBounds.bodyFatPercent.contains(pct) ? pct : nil
            }

            let directLean = Self.matchTriadSample(
                around: rep.startDate,
                preferredBundleID: repBundle,
                candidates: leanByDay[dayKey] ?? []
            ).flatMap { sample -> Double? in
                let kg = sample.quantity.doubleValue(for: .gramUnit(with: .kilo))
                return (BodyMetricBounds.leanBodyMassKg.contains(kg) && kg <= weightKg) ? kg : nil
            }

            let finalLean: Double?
            let isDerived: Bool
            if let directLean {
                finalLean = directLean
                isDerived = false
            } else if let matchedFat {
                let derived = weightKg * (1.0 - matchedFat / 100.0)
                finalLean = BodyMetricBounds.leanBodyMassKg.contains(derived) ? derived : nil
                isDerived = finalLean != nil
            } else {
                finalLean = nil
                isDerived = false
            }

            results.append(HealthKitBodyMeasurement(
                healthKitSampleUUID: rep.uuid.uuidString,
                dayKey: dayKey,
                recordedAt: rep.startDate,
                weightKg: weightKg,
                bodyFatPercent: matchedFat,
                leanBodyMassKg: finalLean,
                isLeanMassDerived: isDerived,
                sourceName: rep.sourceRevision.source.name
            ))
        }
        return results
    }

    private static func sourcePriority(_ sample: HKQuantitySample) -> Int {
        let bid = sample.sourceRevision.source.bundleIdentifier.lowercased()
        let name = sample.sourceRevision.source.name.lowercased()
        if bid.contains("fitdays") || bid.contains("icomon") || bid.contains("myfit") || name.contains("fitdays") {
            return 3
        }
        if sample.device != nil { return 2 }
        return 1
    }

    private static func selectDailyRepresentative(
        _ samples: [HKQuantitySample],
        calendar: Calendar
    ) -> HKQuantitySample? {
        let sorted = samples.sorted { $0.startDate < $1.startDate }
        guard !sorted.isEmpty else { return nil }

        // Collapse 5-minute bursts / sync duplicates
        var clusters: [[HKQuantitySample]] = []
        for s in sorted {
            let sKg = s.quantity.doubleValue(for: .gramUnit(with: .kilo))
            if var lastCluster = clusters.last,
               let prev = lastCluster.last,
               s.startDate.timeIntervalSince(prev.startDate) <= 300,
               abs(sKg - prev.quantity.doubleValue(for: .gramUnit(with: .kilo))) <= 0.25 {
                lastCluster.append(s)
                clusters[clusters.count - 1] = lastCluster
            } else {
                clusters.append([s])
            }
        }

        let reps: [HKQuantitySample] = clusters.compactMap { cluster in
            if cluster.count == 1 { return cluster[0] }
            let highestPriority = cluster.map(sourcePriority).max() ?? 1
            let topTier = cluster.filter { sourcePriority($0) == highestPriority }
            // Pick settled (last) reading within top-priority tier
            return topTier.last
        }

        // Morning-first selection (04:00...11:59 local time)
        let morningReps = reps.filter { sample in
            var sampleCal = calendar
            if let tzID = sample.metadata?[HKMetadataKeyTimeZone] as? String, let tz = TimeZone(identifier: tzID) {
                sampleCal.timeZone = tz
            }
            let hour = sampleCal.component(.hour, from: sample.startDate)
            return (4...11).contains(hour)
        }
        return morningReps.first ?? reps.first
    }

    private static func matchTriadSample(
        around targetDate: Date,
        preferredBundleID: String,
        candidates: [HKQuantitySample]
    ) -> HKQuantitySample? {
        guard !candidates.isEmpty else { return nil }
        let near = candidates.filter { abs($0.startDate.timeIntervalSince(targetDate)) <= 120 }
        let pool = near.isEmpty ? candidates : near
        return pool.min { lhs, rhs in
            let lMatch = lhs.sourceRevision.source.bundleIdentifier == preferredBundleID
            let rMatch = rhs.sourceRevision.source.bundleIdentifier == preferredBundleID
            if lMatch != rMatch { return lMatch }
            return abs(lhs.startDate.timeIntervalSince(targetDate)) < abs(rhs.startDate.timeIntervalSince(targetDate))
        }
    }

    public static func mapWorkoutActivity(_ type: HKWorkoutActivityType) -> (name: String, symbol: String) {
        switch type {
        case .traditionalStrengthTraining, .functionalStrengthTraining:
            return ("Strength Training", "dumbbell.fill")
        case .running: return ("Running", "figure.run")
        case .walking: return ("Walking", "figure.walk")
        case .cycling: return ("Cycling", "figure.outdoor.cycle")
        case .highIntensityIntervalTraining: return ("HIIT", "flame.fill")
        case .coreTraining: return ("Core Training", "figure.core.training")
        case .rowing: return ("Rowing", "figure.rower")
        case .swimming: return ("Swimming", "figure.pool.swim")
        case .yoga: return ("Yoga", "figure.yoga")
        case .elliptical: return ("Elliptical", "figure.elliptical")
        case .stairClimbing, .stairs: return ("Stair Stepper", "figure.stair.stepper")
        case .crossTraining, .mixedCardio: return ("Cross Training", "figure.mixed.cardio")
        case .hiking: return ("Hiking", "figure.hiking")
        default: return ("Workout", "figure.run.circle.fill")
        }
    }
}
