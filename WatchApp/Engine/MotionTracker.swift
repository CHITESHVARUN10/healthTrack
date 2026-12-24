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
    /// The lifter carried on after the set had ended. Every rep of the set.
    case setResumed([TimedRep])
    /// The count was corrected. The reps that stand.
    case recounted([TimedRep])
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
    /// The last two minutes of motion, for `keepRecording`.
    private var recent: [MotionSample] = []
    private static let recentSeconds = 120.0

    /// Called on the main actor.
    var onEvent: (@MainActor @Sendable (MotionEvent) -> Void)?

    var isAvailable: Bool { manager.isDeviceMotionAvailable }

    /// Starts (or restarts) counting for a fresh set with settings tuned for this movement.
    func arm(for exercise: ExerciseDefinition) {
        let configuration = RepDetector.Configuration.tuned(for: exercise)
        serial.async {
            self.detector = RepDetector(configuration: configuration)
            self.paused = false
            self.recent.removeAll(keepingCapacity: true)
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

    /// Forgets reps that began before `date` (setup movement before the set).
    func discardReps(before date: Date) {
        let uptime = Self.uptime(date)
        serial.async { self.detector.discardReps(before: uptime) }
    }

    /// The lifter started a set by hand: what came before was setup, and what follows is reps.
    func begin(at date: Date) {
        let uptime = Self.uptime(date)
        serial.async { self.detector.begin(at: uptime) }
    }

    /// The reps counted so far, still listening for more.
    func counted() async -> [TimedRep] {
        await withCheckedContinuation { continuation in
            serial.async { continuation.resume(returning: self.detector.reps.map(self.timed)) }
        }
    }

    /// Keeps the motion of a set that was just saved, on this watch only, so a miscounted lift can be looked into.
    func keepRecording(of exerciseID: String, from start: Date, to end: Date, detected: Int, logged: Int) {
        let from = Self.uptime(start), to = Self.uptime(end)
        serial.async {
            // A few seconds either side show the setup and how the weight was put down.
            let samples = self.recent.filter { $0.time >= from - 8 && $0.time <= to + 15 }
            guard let first = samples.first else { return }
            let recording = MotionRecording(exerciseID: exerciseID, recordedAt: start, setStart: from - first.time, setEnd: to - first.time,
                                            detected: detected, logged: logged, samples: samples)
            DispatchQueue.global(qos: .utility).async {
                try? recording.save(in: URL.applicationSupportDirectory.appending(path: "Motion"), keep: 60)
            }
        }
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
        recent.append(sample)
        if recent.count > 1000, sample.time - recent[0].time > Self.recentSeconds + 10 {
            recent.removeFirst(recent.firstIndex { $0.time >= sample.time - Self.recentSeconds } ?? 0)
        }
        for event in detector.process(sample) {
            let mapped: MotionEvent
            switch event {
            case .rep(let rep): mapped = .rep(timed(rep))
            case .setEnded(let end): mapped = .setEnded(lastRepEnd: Self.date(end))
            case .setResumed(let reps): mapped = .setResumed(reps.map(timed))
            case .recounted(let reps): mapped = .recounted(reps.map(timed))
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

    private static func uptime(_ date: Date) -> TimeInterval {
        ProcessInfo.processInfo.systemUptime + date.timeIntervalSinceNow
    }
}
