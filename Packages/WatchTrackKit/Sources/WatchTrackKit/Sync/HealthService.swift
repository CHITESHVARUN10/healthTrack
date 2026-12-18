#if canImport(HealthKit)
import Foundation
import HealthKit

/// HealthKit permissions and the few lookups both apps need.
@MainActor
public final class HealthService {
    public static let shared = HealthService()

    public let store = HKHealthStore()

    public var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private var shareTypes: Set<HKSampleType> {
        [HKObjectType.workoutType(),
         HKSeriesType.workoutRoute(),
         HKQuantityType(.activeEnergyBurned),
         HKQuantityType(.distanceWalkingRunning),
         HKQuantityType(.heartRate),
         HKQuantityType(.bodyMass),
         HKQuantityType(.height),
         HKQuantityType(.bodyFatPercentage)]
    }

    private var readTypes: Set<HKObjectType> {
        [HKObjectType.workoutType(),
         HKSeriesType.workoutRoute(),
         HKQuantityType(.heartRate),
         HKQuantityType(.restingHeartRate),
         HKQuantityType(.activeEnergyBurned),
         HKQuantityType(.distanceWalkingRunning),
         HKQuantityType(.runningSpeed),
         HKQuantityType(.stepCount),
         HKQuantityType(.bodyMass),
         HKQuantityType(.height),
         HKQuantityType(.bodyFatPercentage),
         HKCharacteristicType(.dateOfBirth)]
    }

    public func requestAuthorization() async throws {
        guard isAvailable else { return }
        try await store.requestAuthorization(toShare: shareTypes, read: readTypes)
    }

    /// Most recent resting heart rate in the last 30 days.
    public func latestRestingHeartRate() async -> Double? {
        guard isAvailable else { return nil }
        let type = HKQuantityType(.restingHeartRate)
        let predicate = HKQuery.predicateForSamples(withStart: .now.addingTimeInterval(-30 * 86_400), end: .now)
        let descriptor = HKSampleQueryDescriptor(predicates: [.quantitySample(type: type, predicate: predicate)],
                                                 sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 1)
        let samples = try? await descriptor.result(for: store)
        return samples?.first?.quantity.doubleValue(for: .count().unitDivided(by: .minute()))
    }

    // MARK: Body

    /// Newest body-weight sample in Health (e.g. from a smart scale), in kg.
    public func latestBodyMass() async -> (kg: Double, date: Date)? {
        await latest(.bodyMass, unit: .gramUnit(with: .kilo)).map { ($0.value, $0.date) }
    }

    public func latestHeightCm() async -> Double? {
        await latest(.height, unit: .meterUnit(with: .centi))?.value
    }

    /// Writes a weigh-in to Health so other apps see it too. Failures are ignored (Health is optional).
    public func save(weightKg: Double?, heightCm: Double?, bodyFatPercent: Double?, date: Date) async {
        guard isAvailable else { return }
        var samples: [HKQuantitySample] = []
        if let weightKg {
            samples.append(HKQuantitySample(type: HKQuantityType(.bodyMass), quantity: HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: weightKg), start: date, end: date))
        }
        if let heightCm {
            samples.append(HKQuantitySample(type: HKQuantityType(.height), quantity: HKQuantity(unit: .meterUnit(with: .centi), doubleValue: heightCm), start: date, end: date))
        }
        if let bodyFatPercent {
            samples.append(HKQuantitySample(type: HKQuantityType(.bodyFatPercentage), quantity: HKQuantity(unit: .percent(), doubleValue: bodyFatPercent / 100), start: date, end: date))
        }
        guard !samples.isEmpty else { return }
        try? await store.save(samples)
    }

    // MARK: Steps

    /// Everyday steps come from Health: the watch and phone already count them all day,
    /// including steps outside workouts. Returns one value per day, oldest first.
    public func dailySteps(days: Int, now: Date = .now) async -> [(day: Date, steps: Double)] {
        await dailySums(.stepCount, unit: .count(), days: days, now: now)
    }

    /// Daily walking + running distance in metres, oldest first.
    public func dailyWalkingDistance(days: Int, now: Date = .now) async -> [(day: Date, steps: Double)] {
        await dailySums(.distanceWalkingRunning, unit: .meter(), days: days, now: now)
    }

    public func steps(from start: Date, to end: Date) async -> Double? {
        guard isAvailable else { return nil }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(.stepCount), predicate: predicate), options: .cumulativeSum)
        return try? await descriptor.result(for: store)?.sumQuantity()?.doubleValue(for: .count())
    }

    private func dailySums(_ id: HKQuantityTypeIdentifier, unit: HKUnit, days: Int, now: Date) async -> [(day: Date, steps: Double)] {
        guard isAvailable, days > 0 else { return [] }
        let calendar = Calendar.current
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let start = calendar.date(byAdding: .day, value: -days, to: end) ?? now
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(id), predicate: predicate),
            options: .cumulativeSum, anchorDate: start, intervalComponents: DateComponents(day: 1))
        guard let collection = try? await descriptor.result(for: store) else { return [] }
        var out: [(day: Date, steps: Double)] = []
        collection.enumerateStatistics(from: start, to: end) { stats, _ in
            out.append((stats.startDate, stats.sumQuantity()?.doubleValue(for: unit) ?? 0))
        }
        return out
    }

    private func latest(_ id: HKQuantityTypeIdentifier, unit: HKUnit) async -> (value: Double, date: Date)? {
        guard isAvailable else { return nil }
        let descriptor = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(id))],
                                                 sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 1)
        guard let sample = try? await descriptor.result(for: store).first else { return nil }
        return (sample.quantity.doubleValue(for: unit), sample.endDate)
    }

    public func birthYear() -> Int? {
        try? store.dateOfBirthComponents().year
    }

    /// A robust recent maximum heart rate: the second-highest daily peak over the last 180 days, so a single
    /// optical glitch (a 230 bpm spike) doesn't count. Nil with fewer than five days of data.
    public func observedMaxHeartRate(now: Date = .now) async -> Double? {
        guard isAvailable else { return nil }
        let calendar = Calendar.current
        let end = calendar.startOfDay(for: now).addingTimeInterval(86_400)
        let start = end.addingTimeInterval(-180 * 86_400)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.heartRate), predicate: predicate),
            options: .discreteMax, anchorDate: start, intervalComponents: DateComponents(day: 1))
        guard let collection = try? await descriptor.result(for: store) else { return nil }
        var peaks: [Double] = []
        collection.enumerateStatistics(from: start, to: end) { stats, _ in
            if let v = stats.maximumQuantity()?.doubleValue(for: .beatsPerMinute), v < 230 { peaks.append(v) }
        }
        guard peaks.count >= 5 else { return nil }
        return peaks.sorted(by: >)[1]
    }

    /// Fills the profile's resting heart rate, age and observed maximum from Health when they are available.
    public func refresh(_ profile: AthleteProfile) async -> AthleteProfile {
        var p = profile
        var changed = false
        if let peak = await observedMaxHeartRate(), abs(peak - (p.observedMaxHeartRate ?? 0)) >= 1 {
            p.observedMaxHeartRate = peak.rounded()
            changed = true
        }
        if let resting = await latestRestingHeartRate(), abs(resting - p.restingHeartRate) >= 1 {
            p.restingHeartRate = resting.rounded()
            changed = true
        }
        if p.birthYear == nil, let year = birthYear() {
            p.birthYear = year
            changed = true
        }
        if changed { p.updatedAt = .now }
        return p
    }
}

public extension HKUnit {
    static let beatsPerMinute = HKUnit.count().unitDivided(by: .minute())
}
#endif
