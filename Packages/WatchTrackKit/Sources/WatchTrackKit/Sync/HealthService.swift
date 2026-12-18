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
         HKQuantityType(.activeEnergyBurned),
         HKQuantityType(.distanceWalkingRunning),
         HKQuantityType(.heartRate)]
    }

    private var readTypes: Set<HKObjectType> {
        [HKObjectType.workoutType(),
         HKQuantityType(.heartRate),
         HKQuantityType(.restingHeartRate),
         HKQuantityType(.activeEnergyBurned),
         HKQuantityType(.distanceWalkingRunning),
         HKQuantityType(.runningSpeed),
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

    public func birthYear() -> Int? {
        try? store.dateOfBirthComponents().year
    }

    /// Fills the profile's resting heart rate and age from Health when they are available.
    public func refresh(_ profile: AthleteProfile) async -> AthleteProfile {
        var p = profile
        var changed = false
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
