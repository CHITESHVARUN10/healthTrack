import Foundation
import SwiftData

// MARK: - Tape measurements

/// One tape-measure check-in: any number of body sites measured on one day. Values are in centimetres.
@Model
public final class TapeCheckIn {
    @Attribute(.unique) public var id: UUID
    public var date: Date
    /// JSON `[BodySite.rawValue: centimetres]`. Stored as data so new sites never need a migration.
    public var readingsData: Data
    public var note: String?
    public var updatedAt: Date

    public init(id: UUID = UUID(), date: Date = .now, readings: [BodySite: Double] = [:], note: String? = nil, updatedAt: Date = .now) {
        self.id = id
        self.date = date
        self.readingsData = Self.encode(readings)
        self.note = note
        self.updatedAt = updatedAt
    }

    public var readings: [BodySite: Double] {
        get { Self.decode(readingsData) }
        set { readingsData = Self.encode(newValue) }
    }

    public var record: TapeCheckInRecord {
        TapeCheckInRecord(id: id, date: date, readings: Self.decode(readingsData).reduce(into: [:]) { $0[$1.key.rawValue] = $1.value },
                          note: note, updatedAt: updatedAt)
    }

    static func encode(_ readings: [BodySite: Double]) -> Data {
        let plain = readings.reduce(into: [String: Double]()) { $0[$1.key.rawValue] = $1.value }
        return (try? JSONEncoder().encode(plain)) ?? Data()
    }

    static func decode(_ data: Data) -> [BodySite: Double] {
        let plain = (try? JSONDecoder().decode([String: Double].self, from: data)) ?? [:]
        return plain.reduce(into: [:]) { result, pair in
            if let site = BodySite(rawValue: pair.key) { result[site] = pair.value }
        }
    }
}

public struct TapeCheckInRecord: Codable, Hashable, Sendable {
    public var id: UUID
    public var date: Date
    /// Keyed by `BodySite.rawValue` so unknown sites from a newer app version survive the trip.
    public var readings: [String: Double]
    public var note: String?
    public var updatedAt: Date
}

/// One point in a site's history.
public struct TapePoint: Hashable, Sendable {
    public var date: Date
    public var cm: Double
    public var checkInID: UUID?
}

/// How a site has moved over a period.
public struct TapeChange: Hashable, Sendable {
    public var site: BodySite
    public var latest: TapePoint
    public var baseline: TapePoint?
    /// Centimetres, latest minus baseline.
    public var delta: Double? { baseline.map { latest.cm - $0.cm } }
    /// True when the change is in the direction the lifter usually wants (arms up, waist down).
    public var isImprovement: Bool? {
        guard let delta, abs(delta) >= 0.05 else { return nil }
        return site.growthIsGood ? delta > 0 : delta < 0
    }
}

/// Reading and writing tape check-ins, and the numbers the measurement screens show.
@MainActor
public struct TapeLog {
    public let context: ModelContext

    public init(context: ModelContext) { self.context = context }

    /// Every check-in, oldest first.
    public func all() -> [TapeCheckIn] {
        (try? context.fetch(FetchDescriptor<TapeCheckIn>(sortBy: [SortDescriptor(\.date)]))) ?? []
    }

    public func latest() -> TapeCheckIn? {
        var d = FetchDescriptor<TapeCheckIn>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        d.fetchLimit = 1
        return (try? context.fetch(d))?.first
    }

    /// Saves a check-in. `readings` are in the lifter's unit and are stored in centimetres.
    /// Sites left out are simply not measured this time.
    public func log(_ readings: [BodySite: Double], unit: LengthUnit = .cm, note: String? = nil, date: Date = .now) -> (TapeCheckIn, SyncItem) {
        let cm = readings.reduce(into: [BodySite: Double]()) { $0[$1.key] = unit.toCentimetres($1.value) }
        let checkIn = TapeCheckIn(date: date, readings: cm, note: note)
        context.insert(checkIn)
        try? context.save()
        return (checkIn, .tape(checkIn.record))
    }

    /// Saves edits made to an existing check-in.
    public func commit(_ checkIn: TapeCheckIn) -> SyncItem {
        checkIn.updatedAt = .now
        try? context.save()
        return .tape(checkIn.record)
    }

    public func delete(_ checkIn: TapeCheckIn) -> SyncItem {
        let tomb = Tombstone(kind: .tape, id: checkIn.id.uuidString)
        context.delete(checkIn)
        try? context.save()
        return .delete(tomb)
    }

    /// History of one site, oldest first. The waist also includes waist numbers typed into weigh-ins.
    public func series(_ site: BodySite, since: Date = .distantPast) -> [TapePoint] {
        TapeMath.series(site, checkIns: all().map { ($0.id, $0.date, $0.readings) },
                        weighInWaists: site == .waist ? BodyLog(context: context).all().compactMap { m in m.waistCm.map { (m.date, $0) } } : [])
            .filter { $0.date >= since }
    }

    /// Latest value of every measured site against its value at `since` (or the first ever value when nil).
    public func changes(since: Date? = nil) -> [TapeChange] {
        BodySite.guidedOrder.compactMap { TapeMath.change(site: $0, series: series($0), since: since) }
    }
}

/// The pure maths behind `TapeLog`, kept separate so it can be tested without a store.
public enum TapeMath {
    public static func series(_ site: BodySite, checkIns: [(id: UUID, date: Date, readings: [BodySite: Double])],
                              weighInWaists: [(date: Date, cm: Double)] = []) -> [TapePoint] {
        let tape = checkIns.compactMap { c in c.readings[site].map { TapePoint(date: c.date, cm: $0, checkInID: c.id) } }
        // A weigh-in waist on the same day as a tape check-in is a duplicate; the tape one wins.
        let tapeDays = Set(tape.map { Calendar.current.startOfDay(for: $0.date) })
        let extra = weighInWaists.filter { !tapeDays.contains(Calendar.current.startOfDay(for: $0.date)) }
            .map { TapePoint(date: $0.date, cm: $0.cm, checkInID: nil) }
        return (tape + extra).sorted { $0.date < $1.date }
    }

    /// Latest point against the last point on or before `since`, or the first point when `since` is nil
    /// or earlier than all history. Nil when the site has never been measured.
    public static func change(site: BodySite, series: [TapePoint], since: Date?) -> TapeChange? {
        guard let latest = series.last else { return nil }
        let baseline: TapePoint?
        if let since {
            baseline = series.last { $0.date <= since } ?? series.first
        } else {
            baseline = series.first
        }
        return TapeChange(site: site, latest: latest, baseline: baseline?.date == latest.date ? nil : baseline)
    }

    /// Difference between left and right for a paired part, in centimetres (left minus right), from the
    /// most recent check-in that has both. Nil when no check-in measured both sides.
    public static func asymmetry(_ part: BodyPart, checkIns: [[BodySite: Double]]) -> Double? {
        guard part.isPaired else { return nil }
        let sites = part.sites
        guard let left = sites.first(where: { $0.side == .left }), let right = sites.first(where: { $0.side == .right }) else { return nil }
        for readings in checkIns.reversed() {
            if let l = readings[left], let r = readings[right] { return l - r }
        }
        return nil
    }
}
