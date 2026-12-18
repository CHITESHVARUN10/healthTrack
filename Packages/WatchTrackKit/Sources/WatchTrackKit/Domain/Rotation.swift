import Foundation

/// Changes to which day comes next, on top of the split's normal order.
///
/// - `swap`: "today is a different day". Set from the phone the day before or on the day, or chosen on the
///   watch when starting. `justOnce` keeps the rotation where it was; otherwise the rotation carries on
///   from the swapped day.
/// - `restart`: "from this date, run the days in this order, starting with the first". Used after a break
///   or to reorder the week, e.g. from next Monday: Legs, Chest & back, Arms.
public struct RotationPlan: Codable, Hashable, Sendable {
    public struct Swap: Codable, Hashable, Sendable {
        /// Start of the calendar day the swap is for.
        public var date: Date
        public var dayID: UUID
        /// True: this session doesn't move the rotation. False: the rotation continues from this day.
        public var justOnce: Bool

        public init(date: Date, dayID: UUID, justOnce: Bool) {
            self.date = date
            self.dayID = dayID
            self.justOnce = justOnce
        }
    }

    public struct Restart: Codable, Hashable, Sendable {
        /// Start of the first calendar day of the new order.
        public var from: Date
        /// Day ids in the new order. Days missing from it keep their old relative order at the end.
        public var order: [UUID]

        public init(from: Date, order: [UUID]) {
            self.from = from
            self.order = order
        }
    }

    public var swap: Swap?
    public var restart: Restart?

    public init(swap: Swap? = nil, restart: Restart? = nil) {
        self.swap = swap
        self.restart = restart
    }

    public var isEmpty: Bool { swap == nil && restart == nil }

    /// The restart that is in force at `date`, if any.
    public func activeRestart(at date: Date) -> Restart? {
        guard let restart, date >= restart.from else { return nil }
        return restart
    }

    /// A restart that has been set but whose first day hasn't come yet.
    public func upcomingRestart(at date: Date) -> Restart? {
        guard let restart, date < restart.from else { return nil }
        return restart
    }

    /// The swap for the calendar day containing `date`, if any.
    public func swap(on date: Date, calendar: Calendar = .current) -> Swap? {
        guard let swap, calendar.isDate(swap.date, inSameDayAs: date) else { return nil }
        return swap
    }

    static func encode(_ plan: RotationPlan) -> Data? {
        plan.isEmpty ? nil : try? JSONEncoder().encode(plan)
    }

    static func decode(_ data: Data?) -> RotationPlan {
        guard let data else { return RotationPlan() }
        return (try? JSONDecoder().decode(RotationPlan.self, from: data)) ?? RotationPlan()
    }
}

/// The parts of a split day the scheduler needs.
public struct RotationDay: Hashable, Sendable {
    public var id: UUID
    public var index: Int
    public var title: String

    public init(id: UUID, index: Int, title: String) {
        self.id = id
        self.index = index
        self.title = title
    }
}

/// The parts of a finished session the scheduler needs.
public struct RotationHistoryItem: Hashable, Sendable {
    public var dayID: UUID?
    public var dayIndex: Int?
    public var title: String
    public var startedAt: Date
    public var countsInRotation: Bool

    public init(dayID: UUID?, dayIndex: Int?, title: String, startedAt: Date, countsInRotation: Bool = true) {
        self.dayID = dayID
        self.dayIndex = dayIndex
        self.title = title
        self.startedAt = startedAt
        self.countsInRotation = countsInRotation
    }
}

public extension SplitScheduler {
    /// Days in the order the rotation runs at `date`: the restart's order once it has begun, otherwise the saved order.
    static func order(of days: [RotationDay], plan: RotationPlan, at date: Date) -> [RotationDay] {
        let saved = days.sorted { $0.index < $1.index }
        guard let restart = plan.activeRestart(at: date) else { return saved }
        return reorder(saved, by: restart.order)
    }

    /// `days` rearranged to follow `ids`; days not named keep their relative order after the named ones.
    static func reorder(_ days: [RotationDay], by ids: [UUID]) -> [RotationDay] {
        let byID = Dictionary(uniqueKeysWithValues: days.map { ($0.id, $0) })
        var seen = Set<UUID>()
        var result: [RotationDay] = []
        for id in ids where !seen.contains(id) {
            if let day = byID[id] { result.append(day); seen.insert(id) }
        }
        result += days.filter { !seen.contains($0.id) }
        return result
    }

    /// Which day the athlete should train at `now`.
    ///
    /// 1. A swap for today wins, until a session of that day has been finished today.
    /// 2. Otherwise the day after the last finished session that counts toward the rotation. Once a restart
    ///    has begun, sessions from before it are ignored, so the first session after it is the order's first day.
    /// 3. With nothing to go on, the first day.
    ///
    /// Returns nil when a non-cycling split has run out of days.
    static func nextDay(days: [RotationDay], plan: RotationPlan, cycles: Bool, history: [RotationHistoryItem],
                        now: Date = .now, calendar: Calendar = .current) -> RotationDay? {
        let order = order(of: days, plan: plan, at: now)
        guard let first = order.first else { return nil }

        if let swap = plan.swap(on: now, calendar: calendar), let day = order.first(where: { $0.id == swap.dayID }) {
            let done = history.contains { calendar.isDate($0.startedAt, inSameDayAs: now) && resolve($0, in: days)?.id == day.id }
            if !done { return day }
        }

        let restartFrom = plan.activeRestart(at: now)?.from
        let counted = history.filter { item in item.countsInRotation && (restartFrom.map { item.startedAt >= $0 } ?? true) }
        guard let last = counted.max(by: { $0.startedAt < $1.startedAt }),
              let lastDay = resolve(last, in: days),
              let position = order.firstIndex(where: { $0.id == lastDay.id }) else { return first }
        let next = position + 1
        if next < order.count { return order[next] }
        return cycles ? first : nil
    }

    /// The split day a past session was, by id, then by saved index, then by title.
    static func resolve(_ item: RotationHistoryItem, in days: [RotationDay]) -> RotationDay? {
        if let id = item.dayID, let day = days.first(where: { $0.id == id }) { return day }
        if let index = item.dayIndex, let day = days.first(where: { $0.index == index }) { return day }
        return days.first { $0.title == item.title }
    }

    /// The next calendar day that falls on `weekday` (1 = Sunday … 2 = Monday), strictly after `date`'s day.
    static func next(weekday: Int, after date: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: date)
        let components = DateComponents(weekday: weekday)
        return calendar.nextDate(after: start, matching: components, matchingPolicy: .nextTime) ?? start.addingTimeInterval(7 * 86_400)
    }
}
