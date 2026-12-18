import Foundation

/// When to ask for a weigh-in and height.
///
/// Rules:
/// - Height is asked once, until it has been entered. It can be updated any time.
/// - Weight is due `intervalDays` after the last weigh-in, and stays due (asked every day) until one is entered.
/// - With no weigh-in at all, weight is due now.
public struct CheckInSchedule: Hashable, Sendable {
    public var lastWeighIn: Date?
    public var hasHeight: Bool
    public var intervalDays: Int

    public init(lastWeighIn: Date?, hasHeight: Bool, intervalDays: Int) {
        self.lastWeighIn = lastWeighIn
        self.hasHeight = hasHeight
        self.intervalDays = max(intervalDays, 1)
    }

    /// Start of the day the next weigh-in becomes due.
    public func nextWeighInDue(calendar: Calendar = .current) -> Date? {
        guard let lastWeighIn else { return nil }
        let day = calendar.startOfDay(for: lastWeighIn)
        return calendar.date(byAdding: .day, value: intervalDays, to: day)
    }

    public func isWeightDue(now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard let due = nextWeighInDue(calendar: calendar) else { return true }
        return now >= due
    }

    public var isHeightDue: Bool { !hasHeight }

    /// Days overdue (0 on the due day). Nil when not due.
    public func daysOverdue(now: Date = .now, calendar: Calendar = .current) -> Int? {
        guard isWeightDue(now: now, calendar: calendar) else { return nil }
        guard let due = nextWeighInDue(calendar: calendar) else { return 0 }
        return calendar.dateComponents([.day], from: due, to: calendar.startOfDay(for: now)).day
    }

    /// Reminder times: the due day at `hour`, then every following day, `count` in total.
    /// Asking daily until the weigh-in is entered is what makes the reminder persistent.
    public func reminderDates(hour: Int, count: Int = 14, now: Date = .now, calendar: Calendar = .current) -> [Date] {
        let firstDay: Date
        if let due = nextWeighInDue(calendar: calendar), due > now {
            firstDay = due
        } else {
            // Already due: start today if the hour has not passed, otherwise tomorrow.
            let today = calendar.startOfDay(for: now)
            let todayAtHour = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: today) ?? today
            firstDay = todayAtHour > now ? today : (calendar.date(byAdding: .day, value: 1, to: today) ?? today)
        }
        return (0..<count).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: firstDay) else { return nil }
            return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)
        }
    }
}

public enum BodyMath {
    /// Body-mass index, kg / m².
    public static func bmi(weightKg: Double, heightCm: Double) -> Double? {
        guard weightKg > 0, heightCm > 0 else { return nil }
        let m = heightCm / 100
        return weightKg / (m * m)
    }

    /// Average weekly change in kg from a series of (date, kg), by least squares. Nil with fewer than two points.
    public static func weeklyTrend(_ points: [(date: Date, kg: Double)]) -> Double? {
        guard points.count >= 2, let first = points.map(\.date).min() else { return nil }
        let xs = points.map { $0.date.timeIntervalSince(first) / (7 * 86_400) }
        let ys = points.map(\.kg)
        let mx = xs.reduce(0, +) / Double(xs.count), my = ys.reduce(0, +) / Double(ys.count)
        let sxx = zip(xs, xs).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - mx) }
        guard sxx > 0 else { return nil }
        let sxy = zip(xs, ys).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }
        return sxy / sxx
    }
}
