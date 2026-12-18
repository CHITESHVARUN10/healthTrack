import Foundation
import SwiftData

/// Weigh-ins and height: reading, writing, and when to ask next.
@MainActor
public struct BodyLog {
    public let context: ModelContext

    public init(context: ModelContext) { self.context = context }

    public func all() -> [BodyMeasurement] {
        (try? context.fetch(FetchDescriptor<BodyMeasurement>(sortBy: [SortDescriptor(\.date)]))) ?? []
    }

    public func latestWeight() -> BodyMeasurement? {
        var d = FetchDescriptor<BodyMeasurement>(predicate: #Predicate { $0.weightKg != nil }, sortBy: [SortDescriptor(\.date, order: .reverse)])
        d.fetchLimit = 1
        return (try? context.fetch(d))?.first
    }

    public func latestHeightCm() -> Double? {
        var d = FetchDescriptor<BodyMeasurement>(predicate: #Predicate { $0.heightCm != nil }, sortBy: [SortDescriptor(\.date, order: .reverse)])
        d.fetchLimit = 1
        return (try? context.fetch(d))?.first?.heightCm
    }

    public func schedule(profile: AthleteProfile) -> CheckInSchedule {
        CheckInSchedule(lastWeighIn: latestWeight()?.date, hasHeight: latestHeightCm() != nil, intervalDays: profile.weighInIntervalDays)
    }

    /// Weight series in kilograms, oldest first.
    public func weightSeries(since: Date = .distantPast) -> [(date: Date, kg: Double)] {
        all().compactMap { m in m.weightKg.map { (m.date, $0) } }.filter { $0.date >= since }
    }

    public var currentBMI: Double? {
        guard let kg = latestWeight()?.weightKg, let cm = latestHeightCm() else { return nil }
        return BodyMath.bmi(weightKg: kg, heightCm: cm)
    }

    /// Saves a check-in. Pass weight in the lifter's unit; it is stored in kg.
    public func log(weight: Double?, unit: WeightUnit = .kg, heightCm: Double? = nil, bodyFatPercent: Double? = nil, waistCm: Double? = nil,
                    note: String? = nil, date: Date = .now, source: String = "manual") -> (BodyMeasurement, SyncItem) {
        let m = BodyMeasurement(date: date, weightKg: weight.map { unit.convert($0, to: .kg) }, heightCm: heightCm,
                                bodyFatPercent: bodyFatPercent, waistCm: waistCm, note: note, source: source)
        context.insert(m)
        try? context.save()
        return (m, .measurement(m.record))
    }

    public func delete(_ m: BodyMeasurement) -> SyncItem {
        let tomb = Tombstone(kind: .measurement, id: m.id.uuidString)
        context.delete(m)
        try? context.save()
        return .delete(tomb)
    }

    /// Body weight closest to a date (within two weeks), for labelling progress photos.
    public func weightKg(near date: Date) -> Double? {
        weightSeries().filter { abs($0.date.timeIntervalSince(date)) < 14 * 86_400 }
            .min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }?.kg
    }
}
