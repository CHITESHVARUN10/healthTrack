import Foundation
import HealthKit
import SwiftData
import WatchTrackKit

/// Walks, runs and sprint intervals. Uses the Ultra's GPS through HealthKit's live workout builder.
///
/// Sprint detection: speed above `sprintSpeed` for two readings in a row opens an interval; dropping
/// under 80 % of it closes the interval. Each interval keeps its distance, time and top speed, so the
/// phone can show whether sprints are getting faster and whether they hold up longer.
@MainActor
@Observable
final class CardioWorkoutController: NSObject {
    private(set) var mode: CardioMode = .run
    private(set) var isActive = false
    private(set) var isPaused = false
    private(set) var startedAt: Date?
    private(set) var distanceMeters: Double = 0
    private(set) var heartRate: Double?
    private(set) var activeEnergy: Double?
    /// Metres per second, most recent.
    private(set) var speed: Double?
    private(set) var intervals: [CardioInterval] = []
    private(set) var isSprinting = false
    private(set) var lastFinished: CardioSession?
    /// Records the finished session beat.
    private(set) var newRecords: [PersonalRecord] = []
    var errorMessage: String?

    /// Metres per second that counts as a sprint. Walks and treadmill sessions never open intervals.
    var sprintSpeed: Double { mode.sprintThreshold }

    /// Seconds per kilometre.
    var currentPace: Double? { speed.flatMap { $0 > 0.3 ? 1000 / $0 : nil } }

    private let container: ModelContainer
    private var hkSession: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var heartSamples: [Double] = []
    private var lastDistanceReading: (date: Date, meters: Double)?
    private var fastReadings = 0
    private var openInterval: (start: Date, startMeters: Double, peak: Double)?

    init(container: ModelContainer) {
        self.container = container
        super.init()
    }

    func start(mode: CardioMode) async {
        guard !isActive else { return }
        self.mode = mode
        errorMessage = nil
        distanceMeters = 0
        intervals = []
        heartSamples = []
        speed = nil
        lastDistanceReading = nil
        openInterval = nil
        isSprinting = false
        lastFinished = nil
        let health = HealthService.shared
        try? await health.requestAuthorization()

        let config = HKWorkoutConfiguration()
        config.activityType = mode.isWalking ? .walking : .running
        // Indoor tells watchOS to estimate distance from arm swing and stride instead of GPS.
        config.locationType = mode.isIndoor ? .indoor : .outdoor
        let now = Date.now
        do {
            let hk = try HKWorkoutSession(healthStore: health.store, configuration: config)
            let builder = hk.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: health.store, workoutConfiguration: config)
            hk.delegate = self
            builder.delegate = self
            hkSession = hk
            self.builder = builder
            hk.startActivity(with: now)
            try await builder.beginCollection(at: now)
        } catch {
            errorMessage = "Couldn't start the workout session: \(error.localizedDescription)"
            return
        }
        startedAt = now
        isActive = true
        Haptics.started()
    }

    func togglePause() {
        guard let hkSession else { return }
        if isPaused { hkSession.resume() } else { hkSession.pause() }
        isPaused.toggle()
    }

    func end() async {
        guard isActive, let startedAt else { return }
        let end = Date.now
        closeInterval(at: end)
        hkSession?.end()
        var avg: Double?, max: Double?, kcal: Double?
        if let builder {
            try? await builder.endCollection(at: end)
            _ = try? await builder.finishWorkout()
            let hr = builder.statistics(for: HKQuantityType(.heartRate))
            avg = hr?.averageQuantity()?.doubleValue(for: .beatsPerMinute)
            max = hr?.maximumQuantity()?.doubleValue(for: .beatsPerMinute)
            kcal = builder.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
        }
        let record = CardioSession(mode: mode, startedAt: startedAt, endedAt: end, distanceMeters: distanceMeters,
                                   intervals: intervals, source: .watch)
        record.averageHeartRate = avg ?? heartSamples.average
        record.maxHeartRate = max ?? heartSamples.max()
        record.activeEnergyKcal = kcal ?? activeEnergy
        record.steps = await HealthService.shared.steps(from: startedAt, to: end)
        container.mainContext.insert(record)
        try? container.mainContext.save()
        SyncEngine.shared.send(.cardio(record.record))
        let outcome = RecordKeeper(context: container.mainContext).evaluate(cardio: record)
        SyncEngine.shared.send(outcome.sync)
        newRecords = outcome.beaten
        if !outcome.beaten.isEmpty { Haptics.personalRecord() }
        lastFinished = record
        isActive = false
        isPaused = false
        hkSession = nil
        builder = nil
    }

    /// Treadmill consoles are usually more accurate indoors: replace the watch's distance with the console reading.
    func correctDistance(meters: Double) {
        guard let session = lastFinished, meters > 0 else { return }
        session.reportedDistanceMeters = meters
        session.updatedAt = .now
        try? container.mainContext.save()
        SyncEngine.shared.send(.cardio(session.record))
        // Distance and pace records depend on it, so replay them.
        SyncEngine.shared.send(RecordKeeper(context: container.mainContext).rebuild())
    }

    func dismissSummary() {
        lastFinished = nil
        newRecords = []
    }

    // MARK: - Live data

    fileprivate func receive(distance: Double?, speedReading: Double?, heart: Double?, energy: Double?, at date: Date) {
        if let heart {
            heartRate = heart
            heartSamples.append(heart)
        }
        if let energy { activeEnergy = energy }
        if let distance {
            if speedReading == nil, let last = lastDistanceReading, date.timeIntervalSince(last.date) >= 1 {
                speed = max(distance - last.meters, 0) / date.timeIntervalSince(last.date)
            }
            distanceMeters = distance
            lastDistanceReading = (date, distance)
        }
        if let speedReading { speed = speedReading }
        trackIntervals(at: date)
    }

    private func trackIntervals(at date: Date) {
        guard mode.detectsSprints, let speed, !isPaused, let startedAt else { return }
        if var open = openInterval {
            open.peak = max(open.peak, speed)
            openInterval = open
            if speed < sprintSpeed * 0.8 { closeInterval(at: date) }
        } else if speed >= sprintSpeed {
            fastReadings += 1
            if fastReadings >= 2 {
                openInterval = (date, distanceMeters, speed)
                isSprinting = true
                Haptics.intervalChange()
            }
        } else {
            fastReadings = 0
        }
        _ = startedAt
    }

    private func closeInterval(at date: Date) {
        guard let open = openInterval, let startedAt else { return }
        intervals.append(CardioInterval(startOffset: open.start.timeIntervalSince(startedAt), duration: date.timeIntervalSince(open.start),
                                        distanceMeters: max(distanceMeters - open.startMeters, 0), peakSpeed: open.peak, isSprint: true))
        openInterval = nil
        fastReadings = 0
        isSprinting = false
        Haptics.intervalChange()
    }
}

extension CardioWorkoutController: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {}

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in self.errorMessage = message }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        func value(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, sum: Bool = false) -> Double? {
            let type = HKQuantityType(id)
            guard collectedTypes.contains(type), let stats = workoutBuilder.statistics(for: type) else { return nil }
            return (sum ? stats.sumQuantity() : stats.mostRecentQuantity())?.doubleValue(for: unit)
        }
        let distance = value(.distanceWalkingRunning, .meter(), sum: true)
        let speed = value(.runningSpeed, .meter().unitDivided(by: .second()))
        let heart = value(.heartRate, .beatsPerMinute)
        let energy = value(.activeEnergyBurned, .kilocalorie(), sum: true)
        Task { @MainActor in
            self.receive(distance: distance, speedReading: speed, heart: heart, energy: energy, at: .now)
        }
    }
}
