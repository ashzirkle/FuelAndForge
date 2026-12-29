import Foundation

// MARK: - Canonical Calendar Day Key ("yyyy-MM-dd")

public nonisolated enum DayKey {
    /// Produces a locale-independent local civil date key ("yyyy-MM-dd").
    public static func from(_ date: Date, calendar: Calendar = .autoupdatingCurrent) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let year = comps.year ?? 1970
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    public static func from(_ date: Date, timeZoneIdentifier: String?) -> String {
        var cal = Calendar.autoupdatingCurrent
        if let tzID = timeZoneIdentifier, let tz = TimeZone(identifier: tzID) {
            cal.timeZone = tz
        }
        return from(date, calendar: cal)
    }

    public static func today(calendar: Calendar = .autoupdatingCurrent) -> String {
        from(Date(), calendar: calendar)
    }

    public static func yesterday(calendar: Calendar = .autoupdatingCurrent) -> String {
        adding(days: -1, to: today(calendar: calendar), calendar: calendar) ?? today(calendar: calendar)
    }

    /// Parses a "yyyy-MM-dd" key back to local midnight Date in the given calendar.
    public static func date(from key: String, calendar: Calendar = .autoupdatingCurrent) -> Date? {
        let parts = key.split(separator: "-")
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]),
              (1...12).contains(month),
              (1...31).contains(day) else {
            return nil
        }
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = 0
        comps.minute = 0
        comps.second = 0
        guard let constructed = calendar.date(from: comps) else { return nil }
        // Guard against rollover dates like 2026-02-31
        let verify = calendar.dateComponents([.year, .month, .day], from: constructed)
        guard verify.year == year, verify.month == month, verify.day == day else { return nil }
        return constructed
    }

    /// Offsets a dayKey by +/- N calendar days safely across DST boundaries.
    public static func adding(days: Int, to key: String, calendar: Calendar = .autoupdatingCurrent) -> String? {
        guard let base = date(from: key, calendar: calendar),
              let shifted = calendar.date(byAdding: .day, value: days, to: base) else {
            return nil
        }
        return from(shifted, calendar: calendar)
    }

    /// Signed integer calendar-day difference (to - from).
    public static func daysBetween(_ fromKey: String, and toKey: String, calendar: Calendar = .autoupdatingCurrent) -> Int? {
        guard let d1 = date(from: fromKey, calendar: calendar),
              let d2 = date(from: toKey, calendar: calendar) else {
            return nil
        }
        return calendar.dateComponents([.day], from: d1, to: d2).day
    }

    /// Generates a contiguous array of dayKeys from `startKey` through `endKey` inclusive.
    public static func contiguousRange(from startKey: String, through endKey: String, calendar: Calendar = .autoupdatingCurrent) -> [String] {
        guard startKey <= endKey,
              let count = daysBetween(startKey, and: endKey, calendar: calendar),
              count >= 0 else {
            return []
        }
        var result: [String] = []
        result.reserveCapacity(count + 1)
        for offset in 0...count {
            if let key = adding(days: offset, to: startKey, calendar: calendar) {
                result.append(key)
            }
        }
        return result
    }

    /// Parses timezone-less Fitdays ISO-8601 strings ("2026-12-29T07:15:00" or "2026-12-29") in local calendar.
    public static func parseLocalISO8601(_ raw: String, calendar: Calendar = .autoupdatingCurrent) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // If explicit timezone suffix exists (Z or +/-HH:MM), use ISO8601DateFormatter
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: trimmed) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: trimmed) { return d }

        // Timezone-less "YYYY-MM-DDTHH:mm:ss" or "YYYY-MM-DD HH:mm:ss" or "YYYY-MM-DDTHH:mm"
        let normalized = trimmed.replacingOccurrences(of: " ", with: "T")
        let parts = normalized.split(separator: "T")
        guard let datePart = parts.first,
              let baseMidnight = date(from: String(datePart), calendar: calendar) else {
            return nil
        }
        guard parts.count == 2 else { return baseMidnight }

        let timeParts = parts[1].split(separator: ":")
        let hour = timeParts.count > 0 ? (Int(timeParts[0]) ?? 0) : 0
        let minute = timeParts.count > 1 ? (Int(timeParts[1]) ?? 0) : 0
        let second = timeParts.count > 2 ? (Int(timeParts[2].prefix(2)) ?? 0) : 0

        var comps = calendar.dateComponents([.year, .month, .day], from: baseMidnight)
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        return calendar.date(from: comps) ?? baseMidnight
    }

    /// Normalizes food/preset names for consistent grouping & search.
    public static func normalizeName(_ raw: String) -> String {
        raw.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .lowercased()
    }
}

// MARK: - Week & Month Calendar Helper

public nonisolated enum WeekCalendarHelper {
    /// Returns the 7 dayKeys for the calendar week containing `anchorKey`.
    /// When `weekStartsOnMonday == false`, starts on Sunday (`S M T W T F S`).
    public static func weekDayKeys(
        containing anchorKey: String,
        weekStartsOnMonday: Bool,
        calendar baseCalendar: Calendar = .autoupdatingCurrent
    ) -> [String] {
        guard let anchorDate = DayKey.date(from: anchorKey, calendar: baseCalendar) else { return [] }
        let weekday = baseCalendar.component(.weekday, from: anchorDate) // 1 = Sun ... 7 = Sat
        let firstWeekday = weekStartsOnMonday ? 2 : 1
        let offsetToStart = -((weekday - firstWeekday + 7) % 7)
        guard let weekStartKey = DayKey.adding(days: offsetToStart, to: anchorKey, calendar: baseCalendar) else {
            return []
        }
        return (0..<7).compactMap { DayKey.adding(days: $0, to: weekStartKey, calendar: baseCalendar) }
    }

    /// Single-letter weekday symbol ("S", "M", "T", ...) for a given `dayKey`.
    public static func shortWeekdayLetter(for dayKey: String, calendar: Calendar = .autoupdatingCurrent) -> String {
        guard let date = DayKey.date(from: dayKey, calendar: calendar) else { return "" }
        let weekdayIndex = calendar.component(.weekday, from: date) - 1
        let symbols = calendar.veryShortWeekdaySymbols
        guard symbols.indices.contains(weekdayIndex) else { return "" }
        return symbols[weekdayIndex]
    }

    /// Day-of-month number (1...31) for a given `dayKey`.
    public static func dayNumber(for dayKey: String, calendar: Calendar = .autoupdatingCurrent) -> Int {
        guard let date = DayKey.date(from: dayKey, calendar: calendar) else { return 0 }
        return calendar.component(.day, from: date)
    }

    /// All dayKeys in the calendar month containing `anchorKey`.
    public static func monthDayKeys(
        containing anchorKey: String,
        calendar: Calendar = .autoupdatingCurrent
    ) -> [String] {
        guard let anchorDate = DayKey.date(from: anchorKey, calendar: calendar),
              let range = calendar.range(of: .day, in: .month, for: anchorDate) else {
            return []
        }
        let comps = calendar.dateComponents([.year, .month], from: anchorDate)
        guard let y = comps.year, let m = comps.month else { return [] }
        return range.map { day in String(format: "%04d-%02d-%02d", y, m, day) }
    }

    /// Formats a dayKey for Diary navigation titles ("Today", "Yesterday", "Tomorrow", or "Mon, Dec 28").
    public static func navTitle(for dayKey: String, calendar: Calendar = .autoupdatingCurrent) -> String {
        let today = DayKey.today(calendar: calendar)
        if dayKey == today { return "Today" }
        if dayKey == DayKey.adding(days: -1, to: today, calendar: calendar) { return "Yesterday" }
        if dayKey == DayKey.adding(days: 1, to: today, calendar: calendar) { return "Tomorrow" }
        guard let date = DayKey.date(from: dayKey, calendar: calendar) else { return dayKey }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

// MARK: - Meal Slot

public nonisolated enum MealSlot: String, Codable, CaseIterable, Sendable, Identifiable {
    case postWorkout = "post_workout"
    case breakfast   = "breakfast"
    case lunch       = "lunch"
    case dinner      = "dinner"
    case snacks      = "snacks"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .postWorkout: return "Post-Workout"
        case .breakfast:   return "Breakfast"
        case .lunch:       return "Lunch"
        case .dinner:      return "Dinner"
        case .snacks:      return "Snacks"
        }
    }

    public var symbolName: String {
        switch self {
        case .postWorkout: return "bolt.fill"
        case .breakfast:   return "sunrise.fill"
        case .lunch:       return "sun.max.fill"
        case .dinner:      return "moon.stars.fill"
        case .snacks:      return "leaf.fill"
        }
    }

    public var sortOrder: Int {
        switch self {
        case .postWorkout: return 0
        case .breakfast:   return 1
        case .lunch:       return 2
        case .dinner:      return 3
        case .snacks:      return 4
        }
    }
}

// MARK: - Food Entry Source

public nonisolated enum FoodEntrySource: String, Codable, CaseIterable, Sendable {
    case manual  = "manual"
    case barcode = "barcode"
    case aiPhoto = "ai_photo"
    case aiText  = "ai_text"
    case aiLabel = "ai_label"
    case preset  = "preset"
    case copied  = "copied"
}

// MARK: - AI Confidence

public nonisolated enum AIConfidence: String, Codable, CaseIterable, Sendable {
    case high   = "high"
    case medium = "medium"
    case low    = "low"
}

// MARK: - Weekly Ring Tolerance Mode (Locked to 2 Modes)

public nonisolated enum RingToleranceMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case percent  = "percent"   // Default ±10%
    case calories = "calories"  // Default ±150 kcal

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .percent:  return "Percentage (%)"
        case .calories: return "Fixed (kcal)"
        }
    }
}

// MARK: - Preferred Weight Unit

public nonisolated enum WeightUnit: String, Codable, CaseIterable, Sendable, Identifiable {
    case lb = "lb"
    case kg = "kg"

    public var id: String { rawValue }

    public static let poundsPerKilogram: Double = 2.20462262185

    public var unitLabel: String { rawValue }

    public func fromKilograms(_ kg: Double) -> Double {
        switch self {
        case .kg: return kg
        case .lb: return kg * Self.poundsPerKilogram
        }
    }

    public func toKilograms(_ value: Double) -> Double {
        switch self {
        case .kg: return value
        case .lb: return value / Self.poundsPerKilogram
        }
    }

    public func formatted(_ kg: Double, fractionDigits: Int = 1) -> String {
        let converted = fromKilograms(kg)
        return String(format: "%.\(fractionDigits)f %@", converted, unitLabel)
    }
}

// MARK: - Shared Body Composition Plausibility Bounds (XM-04)

public nonisolated enum BodyMetricBounds {
    public static let weightKg: ClosedRange<Double> = 25.0...350.0
    public static let bodyFatPercent: ClosedRange<Double> = 2.0...75.0
    public static let leanBodyMassKg: ClosedRange<Double> = 15.0...250.0
    public static let bmi: ClosedRange<Double> = 10.0...80.0
    public static let bmrKcal: ClosedRange<Int> = 600...5500
    public static let bodyScore: ClosedRange<Double> = 0.0...100.0
    public static let heartRateBpm: ClosedRange<Int> = 30...220
}
