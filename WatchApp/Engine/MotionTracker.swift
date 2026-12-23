import CoreMotion
import Foundation
import WatchTrackKit

/// A rep with wall-clock times, ready for the UI and for storage.
struct TimedRep: Sendable, Hashable {
    var index: Int
    var start: Date
    var end: Date
    var amplitude: Double
    var tremor: Double

    var duration: TimeInterval { end.timeIntervalSince(start) }
}

enum MotionEvent: Sendable {
    case rep(TimedRep)
    case setEnded(lastRepEnd: Date)
}

/// Streams 100 Hz device motion into a `RepDetector` off the main thread and reports reps back on main.
///
/// Motion keeps flowing with the wrist down because the strength workout session keeps the app running.
nonisolated final class MotionTracker: @unchecked Sendable {
    private let manager = CMMotionManager()
    private let serial = DispatchQueue(label: "watchtrack.motion")
    private let queue: OperationQueue

    init() {
        queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.underlyingQueue = serial
    }

    // Touched only on `serial`.
    private var detector = RepDetector()
    private var paused = false

    /// Called on the main actor.
    var onEvent: (@MainActor @Sendable (MotionEvent) -> Void)?

    var isAvailable: Bool { manager.isDeviceMotionAvailable }

    /// Starts (or restarts) counting for a fresh set with settings tuned for this movement.
    func arm(for exercise: ExerciseDefinition) {
        let configuration = RepDetector.Configuration.tuned(for: exercise)
        serial.async {
            self.detector = RepDetector(configuration: configuration)
            self.paused = false
        }
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        // 100 Hz is CMMotionManager's ceiling; the detector uses real timestamps so the rate only adds detail.
        manager.deviceMotionUpdateInterval = 1 / 100
        manager.startDeviceMotionUpdates(to: queue) { [weak self] motion, _ in
            guard let self, let motion else { return }
            self.handle(motion)
        }
    }

    /// Ignores motion (e.g. while the lifter is turning the crown to enter a weight).
    func pause() {
        serial.async { self.paused = true }
    }

    /// Forgets reps that began before `date` (setup movement before a set the lifter started by hand).
    func discardReps(before date: Date) {
        let uptime = ProcessInfo.processInfo.systemUptime + date.timeIntervalSinceNow
        serial.async { self.detector.discardReps(before: uptime) }
    }

    /// Stops the sensor entirely.
    func stop() {
        manager.stopDeviceMotionUpdates()
        serial.async { self.paused = true }
    }

    /// Ends the current set now and returns every rep counted, including a final one that is out but not back.
    func finish() async -> [TimedRep] {
        await withCheckedContinuation { continuation in
            serial.async {
                let now = ProcessInfo.processInfo.systemUptime
                let reps = self.detector.finish(at: now).map(self.timed)
                self.paused = true
                continuation.resume(returning: reps)
            }
        }
    }

    private func handle(_ motion: CMDeviceMotion) {
        guard !paused else { return }
        let sample = MotionSample(time: motion.timestamp,
                                  gravity: SIMD3(motion.gravity.x, motion.gravity.y, motion.gravity.z),
                                  userAcceleration: SIMD3(motion.userAcceleration.x, motion.userAcceleration.y, motion.userAcceleration.z),
                                  rotationRate: SIMD3(motion.rotationRate.x, motion.rotationRate.y, motion.rotationRate.z))
        for event in detector.process(sample) {
            let mapped: MotionEvent
            switch event {
            case .rep(let rep): mapped = .rep(timed(rep))
            case .setEnded(let end): mapped = .setEnded(lastRepEnd: Self.date(end))
            }
            if let onEvent {
                Task { @MainActor in onEvent(mapped) }
            }
        }
    }

    private func timed(_ rep: DetectedRep) -> TimedRep {
        TimedRep(index: rep.index, start: Self.date(rep.start), end: Self.date(rep.end),
                 amplitude: rep.amplitude, tremor: rep.tremor)
    }

    /// CoreMotion timestamps are seconds of uptime, which stops counting while the watch sleeps. Converting with
    /// a boot date fixed at launch drifts by every sleep since, so the offset is taken fresh each time.
    private static func date(_ uptime: TimeInterval) -> Date {
        Date(timeIntervalSinceNow: uptime - ProcessInfo.processInfo.systemUptime)
    }
}
