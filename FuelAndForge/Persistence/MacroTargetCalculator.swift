import Foundation

public nonisolated enum MacroAxis: String, CaseIterable, Sendable, Identifiable {
    case protein
    case carbs
    case fat
    public var id: String { rawValue }
}

public nonisolated struct MacroPercentageSplit: Sendable, Equatable {
    public let carbs: Int
    public let fat: Int
    public let protein: Int

    public init(carbs: Int, fat: Int, protein: Int) {
        self.carbs = carbs
        self.fat = fat
        self.protein = protein
    }

    public var total: Int { carbs + fat + protein }
    public var isValid: Bool { total == 100 && carbs >= 0 && fat >= 0 && protein >= 0 }
}

public nonisolated struct ResolvedDayTarget: Sendable, Equatable {
    public let calories: Int
    public let proteinGrams: Int
    public let carbsGrams: Int
    public let fatGrams: Int
    public let toleranceMode: RingToleranceMode
    public let tolerancePercent: Double
    public let toleranceCalories: Int

    public init(
        calories: Int,
        proteinGrams: Int,
        carbsGrams: Int,
        fatGrams: Int,
        toleranceMode: RingToleranceMode,
        tolerancePercent: Double,
        toleranceCalories: Int
    ) {
        self.calories = calories
        self.proteinGrams = proteinGrams
        self.carbsGrams = carbsGrams
        self.fatGrams = fatGrams
        self.toleranceMode = toleranceMode
        self.tolerancePercent = tolerancePercent
        self.toleranceCalories = toleranceCalories
    }

    /// Reconciled integer macro calories (4P + 4C + 9F).
    public var roundedMacroCalories: Int {
        (proteinGrams * 4) + (carbsGrams * 4) + (fatGrams * 9)
    }

    /// Absolute +/- calorie band that earns a Green Ring for this target.
    public var greenBandKcal: Double {
        switch toleranceMode {
        case .percent:
            return (Double(calories) * tolerancePercent).rounded()
        case .calories:
            return Double(toleranceCalories)
        }
    }

    public var greenLowerBound: Int {
        max(0, calories - Int(greenBandKcal.rounded()))
    }

    public var greenUpperBound: Int {
        calories + Int(greenBandKcal.rounded())
    }

    public func isWithinGreenTolerance(loggedCalories: Double) -> Bool {
        guard loggedCalories > 0 else { return false }
        return abs(loggedCalories - Double(calories)) <= greenBandKcal
    }
}

public nonisolated enum DayRingState: Sendable, Equatable {
    case targetMet(progress: Double)
    case loggedOutsideTolerance(progress: Double, isOver: Bool)
    case intentionalFast
    case unlogged
    case future
}

public nonisolated enum MacroTargetCalculator {
    /// Computes canonical integer-rounded gram targets used identically across Settings, Diary, Trends, and DayStatus snapshots.
    public static func resolve(
        calories: Int,
        carbsPercent: Int,
        fatPercent: Int,
        proteinPercent: Int,
        toleranceMode: RingToleranceMode = .percent,
        tolerancePercent: Double = 0.10,
        toleranceCalories: Int = 150
    ) -> ResolvedDayTarget {
        let clampedCals = max(500, calories)
        let p = Int((Double(clampedCals) * (Double(proteinPercent) / 100.0) / 4.0).rounded())
        let c = Int((Double(clampedCals) * (Double(carbsPercent)   / 100.0) / 4.0).rounded())
        let f = Int((Double(clampedCals) * (Double(fatPercent)     / 100.0) / 9.0).rounded())
        return ResolvedDayTarget(
            calories: clampedCals,
            proteinGrams: p,
            carbsGrams: c,
            fatGrams: f,
            toleranceMode: toleranceMode,
            tolerancePercent: tolerancePercent,
            toleranceCalories: toleranceCalories
        )
    }

    /// Rebalances macro percentages so `carbs + fat + protein == 100` is mathematically guaranteed on every interaction.
    public static func rebalance(
        current: MacroPercentageSplit,
        changing axis: MacroAxis,
        to rawValue: Int,
        locked: MacroAxis?
    ) -> MacroPercentageSplit {
        if locked == axis { return current }

        if let lockedAxis = locked {
            let lockedVal: Int
            switch lockedAxis {
            case .protein: lockedVal = current.protein
            case .carbs:   lockedVal = current.carbs
            case .fat:     lockedVal = current.fat
            }
            let maxAllowed = max(0, 100 - lockedVal)
            let newVal = min(maxAllowed, max(0, rawValue))
            let otherVal = maxAllowed - newVal

            var p = current.protein, c = current.carbs, f = current.fat
            switch (axis, lockedAxis) {
            case (.protein, .carbs): p = newVal; f = otherVal
            case (.protein, .fat):   p = newVal; c = otherVal
            case (.carbs, .protein): c = newVal; f = otherVal
            case (.carbs, .fat):     c = newVal; p = otherVal
            case (.fat, .protein):   f = newVal; c = otherVal
            case (.fat, .carbs):     f = newVal; p = otherVal
            default: break
            }
            return MacroPercentageSplit(carbs: c, fat: f, protein: p)
        }

        // Zero macros locked: proportional largest-remainder integer rebalancing across the other two macros
        let newVal = min(100, max(0, rawValue))
        let remaining = 100 - newVal

        let other1: Int
        let other2: Int
        switch axis {
        case .protein: other1 = current.carbs; other2 = current.fat
        case .carbs:   other1 = current.protein; other2 = current.fat
        case .fat:     other1 = current.protein; other2 = current.carbs
        }

        let otherSum = other1 + other2
        let new1: Int
        let new2: Int
        if otherSum == 0 {
            new1 = remaining / 2
            new2 = remaining - new1
        } else {
            let exact1 = Double(remaining) * (Double(other1) / Double(otherSum))
            let exact2 = Double(remaining) * (Double(other2) / Double(otherSum))
            let floor1 = Int(floor(exact1))
            let floor2 = Int(floor(exact2))
            let leftover = remaining - (floor1 + floor2)
            let rem1 = exact1 - Double(floor1)
            let rem2 = exact2 - Double(floor2)
            if leftover == 1 {
                if rem1 >= rem2 {
                    new1 = floor1 + 1; new2 = floor2
                } else {
                    new1 = floor1; new2 = floor2 + 1
                }
            } else {
                new1 = floor1; new2 = floor2
            }
        }

        switch axis {
        case .protein: return MacroPercentageSplit(carbs: new1, fat: new2, protein: newVal)
        case .carbs:   return MacroPercentageSplit(carbs: newVal, fat: new2, protein: new1)
        case .fat:     return MacroPercentageSplit(carbs: new2, fat: newVal, protein: new1)
        }
    }

    /// Evaluates deterministic 5-state ring status for a day.
    public static func ringState(
        dayKey: String,
        todayKey: String,
        loggedCalories: Double,
        isIntentionalFast: Bool,
        target: ResolvedDayTarget
    ) -> DayRingState {
        // Safety invariant: logged food takes precedence over stale fast flags (XM-10)
        if loggedCalories > 0 {
            let progress = min(1.0, loggedCalories / max(1.0, Double(target.calories)))
            if target.isWithinGreenTolerance(loggedCalories: loggedCalories) {
                return .targetMet(progress: progress)
            }
            return .loggedOutsideTolerance(progress: progress, isOver: loggedCalories > Double(target.calories))
        }
        if isIntentionalFast {
            return .intentionalFast
        }
        if dayKey > todayKey {
            return .future
        }
        return .unlogged
    }
}
