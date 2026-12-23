import Foundation

public enum GlucoseZone: String, Equatable, Sendable {
    case hypoglycemic = "Hypoglycemic"
    case normal = "Normal"
    case elevated = "Elevated"
}

public enum GlucoseGraphBand: String, CaseIterable, Equatable, Sendable {
    case hypoglycemic = "Hypoglycemic"
    case normal = "Normal"
    case highNormal = "High normal"
    case hyperglycemic = "Hyperglycemic"
}

public enum GlucoseRanges {
    public static let hypoglycemicUpper: Double = 70
    public static let normalUpper: Double = 100
    public static let elevatedLower: Double = 140

    public static func zone(for mgdL: Double) -> GlucoseZone {
        if mgdL < hypoglycemicUpper { return .hypoglycemic }
        if mgdL >= elevatedLower { return .elevated }
        return .normal
    }

    public static func graphBand(for mgdL: Double) -> GlucoseGraphBand {
        if mgdL < hypoglycemicUpper { return .hypoglycemic }
        if mgdL < normalUpper { return .normal }
        if mgdL < elevatedLower { return .highNormal }
        return .hyperglycemic
    }
}

public enum GraphRange: String, CaseIterable, Identifiable, Sendable {
    case daily = "Daily"
    case threeDay = "3-day"
    case sevenDay = "7-day"
    case fourteenDay = "14-day"
    case thirtyDay = "30-day"
    case ninetyDay = "90-day"
    case all = "All"

    public var id: String { rawValue }

    public var dayCount: Int? {
        switch self {
        case .daily: return 1
        case .threeDay: return 3
        case .sevenDay: return 7
        case .fourteenDay: return 14
        case .thirtyDay: return 30
        case .ninetyDay: return 90
        case .all: return nil
        }
    }
}

public enum AveragesRange: Int, CaseIterable, Identifiable, Sendable {
    case seven = 7
    case fourteen = 14
    case thirty = 30
    case ninety = 90
    case all = 0

    public var id: Int { rawValue }

    public var title: String {
        self == .all ? "All days" : "\(rawValue) days"
    }

    public var subtitle: String {
        self == .all ? "All days" : "Past \(rawValue) days"
    }

    public var dayCount: Int? {
        self == .all ? nil : rawValue
    }
}

public struct GlucoseSummary: Equatable, Sendable {
    public let hypoglycemicCount: Int
    public let normalCount: Int
    public let elevatedCount: Int
    public let totalCount: Int
    public let averageMgdL: Double?

    public init(hypoglycemicCount: Int, normalCount: Int, elevatedCount: Int, averageMgdL: Double?) {
        self.hypoglycemicCount = hypoglycemicCount
        self.normalCount = normalCount
        self.elevatedCount = elevatedCount
        self.totalCount = hypoglycemicCount + normalCount + elevatedCount
        self.averageMgdL = averageMgdL
    }
}

public enum GlucoseAnalytics {
    public static func startDate(forDays days: Int, now: Date, calendar: Calendar) -> Date {
        let todayStart = calendar.startOfDay(for: now)
        guard days > 1 else { return todayStart }
        return calendar.date(byAdding: .day, value: -(days - 1), to: todayStart) ?? todayStart
    }

    public static func latestReadingToday(
        from readings: [GlucoseReading],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> GlucoseReading? {
        let todayStart = calendar.startOfDay(for: now)
        guard let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart) else { return nil }
        return readings
            .filter { $0.date >= todayStart && $0.date < tomorrowStart }
            .max { lhs, rhs in
                if lhs.date != rhs.date { return lhs.date < rhs.date }
                return lhs.sequence < rhs.sequence
            }
    }

    /// Returns readings matching the selected graph range, sorted chronologically (oldest first).
    public static func filter(
        _ readings: [GlucoseReading],
        range: GraphRange,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [GlucoseReading] {
        let filtered: [GlucoseReading]
        if let days = range.dayCount {
            let start = startDate(forDays: days, now: now, calendar: calendar)
            filtered = readings.filter { $0.date >= start && $0.date <= now.addingTimeInterval(300) }
        } else {
            filtered = readings
        }
        return filtered.sorted { lhs, rhs in
            if lhs.date != rhs.date { return lhs.date < rhs.date }
            return lhs.sequence < rhs.sequence
        }
    }

    public static func filter(
        _ readings: [GlucoseReading],
        range: AveragesRange,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [GlucoseReading] {
        guard let days = range.dayCount else { return readings }
        let start = startDate(forDays: days, now: now, calendar: calendar)
        return readings.filter { $0.date >= start && $0.date <= now.addingTimeInterval(300) }
    }

    public static func summarize(_ readings: [GlucoseReading]) -> GlucoseSummary {
        var low = 0
        var normal = 0
        var high = 0
        var sum = 0.0
        for reading in readings {
            switch GlucoseRanges.zone(for: reading.mgdL) {
            case .hypoglycemic: low += 1
            case .normal: normal += 1
            case .elevated: high += 1
            }
            sum += reading.mgdL
        }
        let total = readings.count
        let average = total > 0 ? sum / Double(total) : nil
        return GlucoseSummary(
            hypoglycemicCount: low,
            normalCount: normal,
            elevatedCount: high,
            averageMgdL: average
        )
    }

    /// Allocates horizontal bar widths so total matches availableWidth while keeping every segment readable.
    public static func segmentWidths(
        counts: [Int],
        totalWidth: Double,
        minWidth: Double = 30
    ) -> [Double] {
        let n = counts.count
        guard n > 0, totalWidth > 0 else { return Array(repeating: 0, count: n) }
        let clampedMin = min(minWidth, totalWidth / Double(n))
        let total = counts.reduce(0, +)
        guard total > 0 else {
            return Array(repeating: totalWidth / Double(n), count: n)
        }
        let remaining = max(0, totalWidth - clampedMin * Double(n))
        return counts.map { count in
            clampedMin + remaining * (Double(count) / Double(total))
        }
    }
}
