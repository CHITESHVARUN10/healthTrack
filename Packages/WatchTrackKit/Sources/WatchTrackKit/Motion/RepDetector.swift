import Foundation

/// One device-motion sample. On the watch this comes from `CMDeviceMotion` (gravity and user acceleration in g,
/// bias-corrected rotation rate in rad/s, all in the watch's own frame).
public struct MotionSample: Sendable, Hashable {
    public var time: TimeInterval
    public var gravity: SIMD3<Double>
    public var userAcceleration: SIMD3<Double>
    public var rotationRate: SIMD3<Double>

    public init(time: TimeInterval, gravity: SIMD3<Double>, userAcceleration: SIMD3<Double>,
                rotationRate: SIMD3<Double> = .zero) {
        self.time = time
        self.gravity = gravity
        self.userAcceleration = userAcceleration
        self.rotationRate = rotationRate
    }
}

public struct DetectedRep: Sendable, Hashable {
    public var index: Int
    /// When the wrist left its rest position.
    public var start: TimeInterval
    /// When it came back.
    public var end: TimeInterval
    /// Peak-to-trough size of the rep on the tracked axis.
    public var amplitude: Double
    /// RMS of high-frequency acceleration during the rep (shake). Rises near failure.
    public var tremor: Double

    public var duration: TimeInterval { end - start }
}

public enum RepDetectorEvent: Sendable, Hashable {
    case rep(DetectedRep)
    /// Reps stopped for long enough that the set is over. `lastRepEnd` is when the final rep finished.
    case setEnded(lastRepEnd: TimeInterval)
    /// The set carried on after `setEnded`: at least two more reps like the others. Holds every rep of the set.
    case setResumed([DetectedRep])
    /// The count was corrected (e.g. setup movements turned out not to be reps). Holds the reps that stand.
    case recounted([DetectedRep])
}

/// Counts reps from wrist motion and notices when a set is over.
///
/// **Several signals at once.** Most arm movements swing the forearm through an arc, which rotates the gravity
/// vector the watch feels: twice a second we find the axis gravity swings along (PCA over the last few
/// seconds) and project onto it, giving one clean wave per rep (*tilt*). Squats, deadlifts and presses move
/// the wrist up and down without much tilt, so we also integrate acceleration along gravity twice, with a
/// leak so it settles between reps (*travel*). Flys and pec deck swing the arm around a vertical axis, which
/// leaves gravity where it was: the gyroscope's turn about gravity, integrated with a leak, sees those (*yaw*).
/// Seated rows slide the wrist forwards and back: acceleration across gravity, along its main direction and
/// integrated twice, sees those (*sweep*). All are counted side by side. The movement's natural signal is
/// preferred; one of its alternates takes over only when it is clearly counting more reps. Nothing is
/// locked in by a stray movement: gripping the bar or unracking can't stop the squats that follow from counting.
///
/// **Counting.** Thresholds come from the wave's own recent spread, so small and big movements both work.
/// One side of the wave is the *rest side* (see `Channel`). A rep is leaving the rest side and coming back to it;
/// that is counted the moment the wrist returns, so the haptic tick lands at the end of each rep.
///
/// **Not reps.** Walking is ignored: quick arm swings with evenly spaced heel strikes. Shaking under a heavy weight,
/// sticking points and a weight stack landing also jolt the wrist, so a movement as slow as a rep, or one that
/// matches the reps before it, is not taken for walking. A single movement followed by stillness is forgotten. Once a
/// set has four or more reps, those unlike the largest group of similar ones (unracking, re-racking, adjusting
/// grip) are dropped.
///
/// **Set end.** The set is over when no rep has come for a while. How long depends on the arm: once it has left the
/// path the reps took (weight put down) or the lifter walks, `idleSeconds` is enough, a little longer for slow
/// tempos. While it is still on that path the lifter is probably holding the weight and breathing, or stuck
/// part way through a hard rep, so it waits `holdSeconds`. After the set has ended it keeps watching: two more reps
/// like the others reopen it.
///
/// **Timing.** Integration and smoothing use each sample's real timestamp, so dropped or jittered samples and
/// any sensor rate (50–200 Hz) give the same result. Windows are measured in seconds, not samples.
public final class RepDetector {
    /// The signals reps can be counted from (see the type's documentation).
    public enum Signal: Int, CaseIterable, Sendable {
        case tilt, travel, yaw, sweep
    }

    public struct Configuration: Sendable {
        public var sampleRate: Double = 50
        /// Seconds of history used to find the movement axis and set thresholds.
        public var windowSeconds: Double = 4
        public var minRepSeconds: Double = 0.5
        public var maxRepSeconds: Double = 8
        /// Ignore gravity swings smaller than this (g), i.e. fidgeting.
        public var minTiltAmplitude: Double = 0.25
        /// Ignore vertical travel smaller than this (metres, after leaky double integration).
        public var minTravel: Double = 0.06
        /// Ignore turns about the vertical smaller than this (radians, after leaky integration).
        public var minYaw: Double = 0.35
        /// Ignore horizontal travel smaller than this (metres, after leaky double integration).
        public var minSweep: Double = 0.08
        /// Seconds with no new rep before the set is considered over, once the arm has left the reps' path.
        public var idleSeconds: Double = 3.5
        /// The same while the arm is still where the reps were: resting under the weight between hard reps.
        public var holdSeconds: Double = 10
        /// Seconds after a set has ended during which more reps reopen it.
        public var resumeSeconds: Double = 60
        public var minRepsForAutoEnd: Int = 2
        /// Hysteresis band as a fraction of the half-range of the recent signal.
        public var hysteresis: Double = 0.4
        /// Longest wait for the next rep, however slow the tempo.
        public var maxIdleSeconds: Double = 9
        /// Reps smaller than this share of the set's median size (or more than its inverse) are dropped.
        public var minRelativeAmplitude: Double = 0.4
        /// The movement's natural signal, counted first.
        public var preferred = Signal.tilt
        /// Signals that may take over when they clearly count more reps than the preferred one. Any other signal can
        /// too, but only when these see next to nothing (the lift was done on a different machine, say).
        public var alternates: Set<Signal> = [.travel]
        /// Ignore "reps" with heel strikes in them (walking between sets). Off for walking lunges.
        public var rejectsSteps = true
        /// A jolt along gravity sharper than this (m/s², after removing the smooth part) can be a step.
        public var stepJolt: Double = 1.0
        /// An arm swing while walking is out for half of two steps. Anything out for longer than this is not a swing.
        public var longestSwing: Double = 0.95

        public init() {}

        public static func tuned(for pattern: MotionPattern) -> Configuration {
            var c = Configuration()
            switch pattern {
            case .elbowHinge, .shoulderArc:
                c.minTiltAmplitude = 0.3
            case .linearPush:
                c.minTiltAmplitude = 0.18
                c.minRepSeconds = 0.7
                c.preferred = .travel
                c.alternates = [.tilt]
            case .wholeBody:
                c.minTiltAmplitude = 0.15
                c.minRepSeconds = 0.9
                c.idleSeconds = 4.5
                c.preferred = .travel
                c.alternates = [.tilt]
            case .horizontalArc:
                // Flys done high-to-low also tilt the wrist and slide it across; either can carry the count.
                c.minTiltAmplitude = 0.3
                c.minRepSeconds = 0.6
                c.preferred = .yaw
                c.alternates = [.sweep, .tilt]
            case .horizontalPull:
                c.minTiltAmplitude = 0.18
                c.minRepSeconds = 0.7
                c.preferred = .sweep
                c.alternates = [.tilt, .yaw, .travel]
            case .stationary:
                break
            }
            return c
        }

        /// Pattern settings plus a few exercises whose movement is unusually small.
        public static func tuned(for exercise: ExerciseDefinition) -> Configuration {
            var c = tuned(for: exercise.pattern)
            switch exercise.id {
            case "shrug", "barbell-shrug":
                // The wrist rises only 5–10 cm.
                c.minTravel = 0.03
                c.minRepSeconds = 0.5
            default:
                break
            }
            return c
        }
    }

    enum Side: Int { case low, high }

    /// Reps found when the wrist is taken to rest on one side of the wave.
    struct Track {
        let rest: Side
        var repStart: TimeInterval?
        var repMin = Double.infinity
        var repMax = -Double.infinity
        var shakeSum = 0.0
        var shakeCount = 0
        /// Reps found so far. `consistent` is worked out from them once per change, not once per sample.
        var candidates: [DetectedRep] = [] { didSet { changed = true } }
        private(set) var consistent: [DetectedRep] = []
        /// Typical size and length of the counted reps, once there are three.
        private(set) var typical: (size: Double, length: Double)?
        private var changed = false

        init(rest: Side) { self.rest = rest }

        /// Brings `consistent` up to date. Returns false when nothing has changed since the last call.
        mutating func refresh(_ configuration: Configuration) -> Bool {
            guard changed else { return false }
            consistent = RepDetector.consistent(candidates, configuration)
            typical = consistent.count >= 3 ? (RepDetector.median(consistent.map(\.amplitude)), RepDetector.median(consistent.map(\.duration))) : nil
            changed = false
            return true
        }

        mutating func begin(at time: TimeInterval, value: Double) {
            repStart = time
            repMin = value
            repMax = value
            shakeSum = 0
            shakeCount = 0
        }

        mutating func follow(_ value: Double, shake: Double) {
            shakeSum += shake
            shakeCount += 1
            repMin = min(repMin, value)
            repMax = max(repMax, value)
        }

        var tremor: Double { shakeCount > 0 ? (shakeSum / Double(shakeCount)).squareRoot() : 0 }
    }

    /// One signal and the reps found in it.
    ///
    /// Which side of the wave is rest can't be known at the start (gripping and unracking come first), and taking
    /// the wrong one loses a rep. So both are followed, and the one that explains more reps wins: a set that starts
    /// and ends at rest visits the far side once per rep, and rest once less in between.
    struct Channel {
        let minAmplitude: Double
        /// Travel is high-passed by the leaky integrator, so its wave crosses back about halfway through a rep:
        /// its "reps" measure roughly half the real duration. Tilt follows the arm directly.
        let durationScale: Double
        var smoothed: Double?
        var history = SlidingWindow<Double>()
        var range = SlidingRange()
        var side: Side?
        /// Indexed by `Side.rawValue`.
        var tracks = [Track(rest: .low), Track(rest: .high)]
        var rest = Side.low
        /// Seconds spent on each side, to choose between them when they explain equally many reps.
        var dwell = [0.0, 0.0]

        init(minAmplitude: Double, durationScale: Double = 1) {
            self.minAmplitude = minAmplitude
            self.durationScale = durationScale
        }

        var track: Track { tracks[rest.rawValue] }
        var consistent: [DetectedRep] { tracks[rest.rawValue].consistent }
        var candidates: [DetectedRep] { tracks[rest.rawValue].candidates }

        mutating func refresh(_ configuration: Configuration) -> Bool {
            let low = tracks[0].refresh(configuration), high = tracks[1].refresh(configuration)
            guard low || high else { return false }
            let other: Side = rest == .low ? .high : .low
            let mine = tracks[rest.rawValue].consistent.count, theirs = tracks[other.rawValue].consistent.count
            if theirs > mine || (theirs == mine && dwell[other.rawValue] > dwell[rest.rawValue] * 1.3 + 1) { rest = other }
            return true
        }

        func inRep(at time: TimeInterval, maxSeconds: Double) -> Bool {
            track.repStart.map { time - $0 < maxSeconds } ?? false
        }

        /// Forget reps that began before `time`.
        mutating func forget(before time: TimeInterval) {
            for i in tracks.indices { tracks[i].candidates.removeAll { $0.start < time } }
            dwell = [0, 0]
        }

        /// Forget the rest position and a lone movement, so the next real rep is judged afresh.
        mutating func forget() {
            for i in tracks.indices { tracks[i].candidates = []; tracks[i].repStart = nil }
            side = nil
            dwell = [0, 0]
        }
    }

    public let configuration: Configuration
    public var reps: [DetectedRep] { channels[leader].consistent }
    public var repCount: Int { reps.count }
    /// Raw reps per signal (in `Signal` order), for tests and diagnostics.
    var channelCandidates: [[DetectedRep]] { channels.map(\.candidates) }

    private var gravity = SlidingWindow<SIMD3<Double>>()
    private var axis: SIMD3<Double>?
    private var gravityMean: SIMD3<Double>?
    private var shakes = SlidingWindow<Double>()
    /// The direction each signal's stored wave was read along (see `reread`).
    private var readAxis: [Signal: SIMD3<Double>] = [:]
    private var velocity = 0.0
    private var travel = 0.0
    private var yaw = 0.0
    private var sweepAxis: SIMD3<Double>?
    /// Horizontal velocity and position as vectors in the watch's frame, so the axis can be chosen afterwards.
    private var sweepVelocity = SIMD3<Double>(repeating: 0)
    private var sweepPosition = SIMD3<Double>(repeating: 0)
    private var sweepHistory = SlidingWindow<SIMD3<Double>>()
    private var lastAxisUpdate: TimeInterval?
    private var lastTime: TimeInterval?
    private var shakeBaseline: Double?
    private var smoothUp: Double?
    private var quickUp: Double?
    /// Sharp jolts along gravity in the last few seconds, and the one being felt now.
    private var jolts: [Jolt] = []
    private var risingJolt: Jolt?
    /// The lifter said the set has begun, so what follows is taken for reps rather than walking.
    private var begun = false
    /// Which way was down, ten times a second for the last few seconds, and where it pointed during the counted reps.
    private var poses = SlidingWindow<SIMD3<Double>>()
    private var lastPose: TimeInterval = -.infinity
    private var path: [SIMD3<Double>] = []
    /// When the arm left the reps' path (nil while it is on it).
    private var leftPath: TimeInterval?
    /// Indexed by `Signal.rawValue`.
    private var channels: [Channel]
    private var leader: Int
    /// The reps reported so far.
    private var reported: [DetectedRep] = []
    /// Set once the set is over; more reps can still reopen it. `stopped` is final.
    private var endedAt: TimeInterval?
    private var stopped = false
    /// How long to wait for the next rep; changes only when a rep is counted.
    private var idleLimit: TimeInterval = 0
    /// Set when a rep was added or dropped, so the count and leader need another look.
    private var countChanged = true

    public init(configuration: Configuration = .init()) {
        self.configuration = configuration
        channels = Self.freshChannels(configuration)
        leader = configuration.preferred.rawValue
    }

    private static func freshChannels(_ c: Configuration) -> [Channel] {
        // Leaky integrals cross back before the rep is over, so their "reps" read shorter than the real thing.
        [Channel(minAmplitude: c.minTiltAmplitude), Channel(minAmplitude: c.minTravel, durationScale: 0.5),
         Channel(minAmplitude: c.minYaw, durationScale: 0.75), Channel(minAmplitude: c.minSweep, durationScale: 0.5)]
    }

    /// Clears everything for a fresh set.
    public func reset() {
        gravity.removeAll()
        shakes.removeAll()
        axis = nil
        readAxis = [:]
        gravityMean = nil
        velocity = 0
        travel = 0
        yaw = 0
        sweepAxis = nil
        sweepVelocity = .zero
        sweepPosition = .zero
        sweepHistory.removeAll()
        lastAxisUpdate = nil
        lastTime = nil
        shakeBaseline = nil
        smoothUp = nil
        quickUp = nil
        jolts = []
        risingJolt = nil
        begun = false
        poses.removeAll()
        lastPose = -.infinity
        path = []
        leftPath = nil
        channels = Self.freshChannels(configuration)
        leader = configuration.preferred.rawValue
        reported = []
        endedAt = nil
        stopped = false
        countChanged = true
    }

    /// Forgets reps that started before `time` (movement before the set began, e.g. unracking).
    public func discardReps(before time: TimeInterval) {
        for i in channels.indices { channels[i].forget(before: time) }
        recount()
        reported = reps
        path = []
        countChanged = true
    }

    /// The lifter started the set by hand at `time`: forget what came before, and expect reps from here on.
    public func begin(at time: TimeInterval) {
        discardReps(before: time)
        begun = true
    }

    /// Feed samples in time order. Returns any events this sample produced.
    @discardableResult
    public func process(_ sample: MotionSample) -> [RepDetectorEvent] {
        guard !stopped else { return [] }
        let cfg = configuration
        var events: [RepDetectorEvent] = []

        // Real time step, clamped so a long gap (sensor paused) can't blow up the integrators.
        if let lastTime, sample.time <= lastTime { return [] }
        let dt = lastTime.map { min(max(sample.time - $0, 0.001), 0.1) } ?? 1 / cfg.sampleRate
        lastTime = sample.time
        let t = sample.time

        gravity.append(sample.gravity, at: t, keeping: cfg.windowSeconds)

        // Vertical travel (metres, up = positive): leaky double integral of acceleration against gravity.
        let leak = exp(-dt / 1.2)
        let down = normalize(sample.gravity)
        let up = -dot(sample.userAcceleration, down) * 9.81
        velocity = (velocity + up * dt) * leak
        travel = (travel + velocity * dt) * leak

        // Turn about the vertical (radians): leaky integral of the gyroscope's spin around gravity.
        yaw = (yaw + dot(sample.rotationRate, down) * dt) * exp(-dt / 8)

        // Horizontal travel (metres), integrated as a vector; counted along its main direction below.
        let across = (sample.userAcceleration - down * dot(sample.userAcceleration, down)) * 9.81
        sweepVelocity = (sweepVelocity + across * dt) * leak
        sweepPosition = (sweepPosition + sweepVelocity * dt) * leak
        sweepHistory.append(sweepPosition, at: t, keeping: cfg.windowSeconds)

        // Steps: a sharp jolt along gravity (lightly smoothed to drop sensor noise) that a 0.15 s average doesn't explain.
        let quick = quickUp.map { $0 + (1 - exp(-dt / 0.02)) * (up - $0) } ?? up
        quickUp = quick
        let slow = smoothUp.map { $0 + (1 - exp(-dt / 0.15)) * (up - $0) } ?? up
        smoothUp = slow
        note(jolt: quick - slow, at: t)

        if t - lastPose >= 0.1 {
            lastPose = t
            poses.append(down, at: t, keeping: cfg.maxRepSeconds + 2)
            if !path.isEmpty { leftPath = isOnPath(down) ? nil : leftPath ?? t }
        }

        // Shake: high-pass of acceleration magnitude (what a 0.1 s average does not explain).
        let alpha = 1 - exp(-dt / 0.1)
        let mag = length(sample.userAcceleration)
        let base = shakeBaseline.map { $0 + alpha * (mag - $0) } ?? mag
        shakeBaseline = base
        let shake = (mag - base) * (mag - base)
        shakes.append(shake, at: t, keeping: cfg.windowSeconds)

        // Re-aim at once if the wrist is clearly travelling off the sweep axis (the first rep after resting).
        let reach = length(sweepPosition)
        let missesSweep = reach > cfg.minSweep / 3 && abs(dot(sweepPosition, sweepAxis ?? .zero)) < reach * 0.7
        if axis == nil || t - (lastAxisUpdate ?? -.infinity) >= 0.5 || (missesSweep && t - (lastAxisUpdate ?? -.infinity) >= 0.05) {
            updateAxis()
            lastAxisUpdate = t
        }

        if let axis {
            step(Signal.tilt.rawValue, t: t, dt: dt, raw: dot(sample.gravity - (gravityMean ?? sample.gravity), axis), alpha: alpha, shake: shake)
        }
        step(Signal.travel.rawValue, t: t, dt: dt, raw: travel, alpha: alpha, shake: shake)
        step(Signal.yaw.rawValue, t: t, dt: dt, raw: yaw, alpha: alpha, shake: shake)
        if let sweepAxis { step(Signal.sweep.rawValue, t: t, dt: dt, raw: dot(sweepPosition, sweepAxis), alpha: alpha, shake: shake) }

        // A lone movement followed by stillness isn't the start of a set.
        for i in channels.indices {
            if channels[i].candidates.count == 1, channels[i].tracks.allSatisfy({ $0.candidates.count <= 1 }),
               !channels[i].inRep(at: t, maxSeconds: cfg.maxRepSeconds),
               let last = channels[i].candidates.last, t - last.end > cfg.maxIdleSeconds {
                channels[i].forget()
            }
        }

        // Between reps nothing here can have changed, so most samples skip it.
        if recount() || countChanged {
            countChanged = false
            let counted = reps
            if let endedAt {
                // The set was over, but the lifter went on.
                if counted.count >= reported.count + 2 {
                    self.endedAt = nil
                    leftPath = nil
                    events.append(.setResumed(counted))
                    reported = counted
                } else if t - endedAt > cfg.resumeSeconds {
                    stopped = true
                }
            } else if counted != reported {
                let kept = reported.count
                if counted.count > kept, zip(counted, reported).allSatisfy({ $0.start == $1.start }) {
                    events += counted[kept...].map { .rep($0) }
                } else {
                    events.append(.recounted(counted))
                }
                reported = counted
            }
            if endedAt == nil, let last = counted.last { learnPath(from: last) }
        }

        if endedAt == nil, isOver(at: t) {
            endedAt = t
            events.append(.setEnded(lastRepEnd: reps.last?.end ?? t))
        }
        return events
    }

    /// Whether the set has ended (see the type's documentation).
    private func isOver(at t: TimeInterval) -> Bool {
        guard reported.count >= configuration.minRepsForAutoEnd, let last = reported.last else { return false }
        let quiet = t - last.end
        guard quiet >= idleLimit else { return false }
        // Two movements may still be setup: give the set time to get going.
        let few = reported.count < 3
        if !few, let leftPath, t - leftPath >= 1 { return true }
        if !few, isWalking(from: t - 3.5, to: t, steps: 4) { return true }
        // Still on the path of the reps. Out of the rest position means part way through one, perhaps stuck.
        let midRep = channels[leader].inRep(at: t, maxSeconds: configuration.maxRepSeconds)
        return quiet >= max(configuration.holdSeconds, idleLimit) + (midRep ? 4 : 0)
    }

    /// Ends the set now (manual stop). Counts a rep that is out but not yet back if it is long enough.
    public func finish(at time: TimeInterval) -> [DetectedRep] {
        let channel = channels[leader], lead = channel.track
        if !stopped, endedAt == nil, let start = lead.repStart, time - start >= configuration.minRepSeconds * channel.durationScale,
           time - start <= configuration.maxRepSeconds, lead.repMax - lead.repMin >= channel.minAmplitude {
            channels[leader].tracks[channel.rest.rawValue].candidates.append(
                DetectedRep(index: lead.candidates.count, start: start, end: time, amplitude: lead.repMax - lead.repMin, tremor: lead.tremor))
            _ = channels[leader].refresh(configuration)
        }
        stopped = true
        return reps
    }

    /// Seconds without a rep before the set ends: the configured wait, or longer for slow tempos — about two
    /// rep-lengths, or one and a half times the usual gap from one rep to the next, whichever is longer.
    private func waitAfterLastRep() -> TimeInterval {
        let counted = reps
        guard !counted.isEmpty else { return configuration.idleSeconds }
        var wait = Self.median(counted.map(\.duration)) * 2.2
        if counted.count >= 2 { wait = max(wait, Self.median(zip(counted.dropFirst(), counted).map { $0.end - $1.end }) * 1.5) }
        return min(max(configuration.idleSeconds, wait), configuration.maxIdleSeconds)
    }

    /// Brings the counted reps, the leading signal and the idle limit up to date. Returns true if anything changed.
    @discardableResult
    private func recount() -> Bool {
        var changed = false
        for i in channels.indices where channels[i].refresh(configuration) { changed = true }
        if changed {
            leader = pickLeader()
            idleLimit = waitAfterLastRep()
        }
        return changed
    }

    /// The movement's natural signal leads unless an alternate is clearly counting more, or neither sees the reps
    /// and another signal does.
    private func pickLeader() -> Int {
        let preferred = configuration.preferred.rawValue
        let p = channels[preferred].consistent.count
        var best = preferred, o = 0, other = preferred, n = 0
        for signal in Signal.allCases where signal.rawValue != preferred {
            let count = channels[signal.rawValue].consistent.count
            if configuration.alternates.contains(signal) {
                if count > o { best = signal.rawValue; o = count }
            } else if count > n { other = signal.rawValue; n = count }
        }
        let natural = o > p && (p == 0 || o >= p + 2) ? best : preferred
        return n >= 3 && n > 2 * max(p, o) ? other : natural
    }

    /// The reps that belong together: the largest group of similar size and length. With fewer than four there is no
    /// telling yet, so all of them stand.
    static func consistent(_ candidates: [DetectedRep], _ cfg: Configuration) -> [DetectedRep] {
        guard candidates.count >= 4 else { return candidates }
        let lo = cfg.minRelativeAmplitude
        func alike(_ a: DetectedRep, _ b: DetectedRep) -> Bool {
            a.amplitude >= b.amplitude * lo && a.amplitude <= b.amplitude / lo && a.duration >= b.duration / 3 && a.duration <= b.duration * 3
        }
        // Judged against the group's middle rep; on a tie the later group wins, since setup comes first.
        var group: [DetectedRep] = []
        for centre in candidates {
            let near = candidates.filter { alike($0, centre) }
            if near.count >= group.count { group = near }
        }
        let size = median(group.map(\.amplitude)), length = median(group.map(\.duration))
        let middle = DetectedRep(index: 0, start: 0, end: length, amplitude: size, tremor: 0)
        return candidates.filter { alike($0, middle) }.enumerated().map { i, rep in var r = rep; r.index = i; return r }
    }

    static func median(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.sorted()[values.count / 2]
    }

    /// Advances one channel by one sample.
    private func step(_ i: Int, t: TimeInterval, dt: TimeInterval, raw: Double, alpha: Double, shake: Double) {
        advance(&channels[i], t: t, dt: dt, raw: raw, alpha: alpha, shake: shake)
    }

    /// Works on the channel in place: copying it would copy its whole history on every sample.
    private func advance(_ c: inout Channel, t: TimeInterval, dt: TimeInterval, raw: Double, alpha: Double, shake: Double) {
        let cfg = configuration

        // 1-D wave, smoothed with a ~0.1 s time constant.
        let s = c.smoothed.map { $0 + alpha * (raw - $0) } ?? raw
        c.smoothed = s
        c.history.append(s, at: t, keeping: cfg.windowSeconds)
        c.range.append(s, at: t, keeping: cfg.windowSeconds)

        for i in c.tracks.indices {
            guard let start = c.tracks[i].repStart else { continue }
            c.tracks[i].follow(s, shake: shake)
            // Out for far too long: that wasn't a rep (the wrist just settled somewhere else).
            if t - start > cfg.maxRepSeconds { c.tracks[i].repStart = nil }
        }

        // Thresholds from recent spread.
        let lo = c.range.lowest, hi = c.range.highest
        guard hi - lo >= c.minAmplitude else {
            // The wrist has been still for a whole window: whatever was "under way" wasn't a rep.
            for i in c.tracks.indices { c.tracks[i].repStart = nil }
            if let side = c.side { c.dwell[side.rawValue] += dt }
            return
        }
        let mid = (lo + hi) / 2
        let band = (hi - lo) / 2 * cfg.hysteresis
        let newSide: Side? = s > mid + band ? .high : (s < mid - band ? .low : nil)

        guard let side = c.side else {
            // First time the movement is big enough: work out where the wrist started.
            let firstSide: Side = (c.history.values.first ?? s) > mid ? .high : .low
            c.side = firstSide
            c.rest = firstSide
            if let newSide, newSide != firstSide {
                // Already mid-rep: start it where the wave crossed into the far band, as later reps do.
                let left = c.history.values.lastIndex { firstSide == .low ? $0 <= mid + band : $0 >= mid - band }
                    .map { c.history.times[$0] } ?? t
                c.tracks[firstSide.rawValue].begin(at: left, value: s)
                c.side = newSide
            }
            return
        }
        c.dwell[side.rawValue] += dt
        guard let newSide, newSide != side else { return }
        // Arriving on one side completes a rep for the track that rests there, and begins one for the other.
        let i = newSide.rawValue
        if var start = c.tracks[i].repStart {
            // The first rep began before the thresholds were calibrated; re-measure it now.
            if c.tracks[i].candidates.isEmpty { start = Self.refinedFirstStart(c, rest: newSide, fallback: start, mid: mid, band: band) }
            c.tracks[i].repStart = nil
            let duration = t - start, size = c.tracks[i].repMax - c.tracks[i].repMin
            if duration >= cfg.minRepSeconds * c.durationScale, duration <= cfg.maxRepSeconds, isRep(c.tracks[i], size: size, from: start, to: t) {
                c.tracks[i].candidates.append(DetectedRep(index: c.tracks[i].candidates.count, start: start, end: t,
                                                          amplitude: size, tremor: c.tracks[i].tremor))
            }
        }
        c.tracks[1 - i].begin(at: t, value: s)
        c.side = newSide
    }

    /// Whether a movement out and back is a rep of this set, rather than walking or putting the weight away.
    private func isRep(_ track: Track, size: Double, from start: TimeInterval, to end: TimeInterval) -> Bool {
        let cfg = configuration
        var needed = begun ? 5 : 3
        if let typical = track.typical, let last = track.consistent.last {
            let ratio = size / typical.size
            // A long pause, or a set that already ended: only what looks and starts like the other reps counts.
            if endedAt != nil || start - last.end > max(2.5, idleLimit) {
                guard (endedAt == nil ? 0.6...2 : 0.65...1.8).contains(ratio), (0.4...3).contains((end - start) / typical.length),
                      isOnPath(pose(at: start)), isOnPath(pose(at: end)) else { return false }
            }
            if (0.6...1.7).contains(ratio) { needed = 5 }
        }
        guard cfg.rejectsSteps, end - start <= cfg.longestSwing else { return true }
        return !isWalking(from: start - 0.55 * Double(needed) - 0.2, to: end + 0.2, steps: needed)
    }

    private struct Jolt {
        var time: TimeInterval
        var size: Double
    }

    /// Follows one jolt up to its peak and stores it once it has passed, so shaking shows as many quick jolts.
    private func note(jolt size: Double, at t: TimeInterval) {
        let floor = configuration.stepJolt * 0.6
        if let rising = risingJolt {
            if size > rising.size { risingJolt = Jolt(time: t, size: size) }
            else if size < max(floor, rising.size * 0.4) {
                jolts.append(rising)
                risingJolt = nil
                if let keep = jolts.firstIndex(where: { $0.time >= t - configuration.maxRepSeconds - 1 }), keep > 0 { jolts.removeFirst(keep) }
            }
        } else if size > floor {
            risingJolt = Jolt(time: t, size: size)
        }
    }

    /// `steps` heel strikes in a row, 0.4–0.8 s apart and evenly spaced, with nothing nearly as sharp in between.
    /// Shaking is quicker than that, and the jolts of heavy reps don't come at an even beat.
    private func isWalking(from: TimeInterval, to: TimeInterval, steps: Int) -> Bool {
        var near = jolts.filter { $0.time >= from && $0.time <= to }
        if let risingJolt, risingJolt.time >= from, risingJolt.time <= to { near.append(risingJolt) }
        guard near.count >= steps else { return false }
        let sharp = max(near.map(\.size).sorted()[near.count - 2] * 0.5, configuration.stepJolt * 0.6)
        // Before a set is under way there is less to lose, so softer steps (a stroll) count as well.
        return isSteady(near, sharperThan: max(sharp, configuration.stepJolt), steps: steps)
            || (steps < 4 && isSteady(near, sharperThan: sharp, steps: steps))
    }

    private func isSteady(_ near: [Jolt], sharperThan sharp: Double, steps: Int) -> Bool {
        let strikes = near.filter { $0.size >= sharp }.map(\.time)
        var run = 1, gap: Double?
        for (a, b) in zip(strikes, strikes.dropFirst()) {
            let step = b - a
            if !(0.4...0.8).contains(step) { run = 1; gap = nil }
            else if let last = gap, abs(step - last) > 0.2 * last { run = 2; gap = step }
            else { run += 1; gap = step }
            if run >= steps { return true }
        }
        return false
    }

    private func pose(at time: TimeInterval) -> SIMD3<Double>? {
        let times = poses.times
        guard let i = times.lastIndex(where: { $0 <= time }) ?? times.indices.first else { return nil }
        return poses.values[i]
    }

    /// Remembers where the arm was during the last few reps.
    private func learnPath(from rep: DetectedRep) {
        let times = poses.times
        for i in times.indices where times[i] >= rep.start - 0.3 && times[i] <= rep.end + 0.1 { path.append(poses.values[i]) }
        if path.count > 90 { path.removeFirst(path.count - 90) }
        leftPath = nil
    }

    /// Within about 25° of somewhere the arm was during the reps.
    private func isOnPath(_ down: SIMD3<Double>?) -> Bool {
        guard let down, !path.isEmpty else { return true }
        return path.contains { dot($0, down) > 0.906 }
    }

    private static func refinedFirstStart(_ c: Channel, rest restSide: Side, fallback: TimeInterval, mid: Double, band: Double) -> TimeInterval {
        let far = restSide == .low ? mid + band : mid - band
        let window = zip(c.history.times, c.history.values).map { (t: $0, v: $1) }.filter { $0.t >= fallback }
        guard let peak = restSide == .low ? window.max(by: { $0.v < $1.v }) : window.min(by: { $0.v < $1.v }) else { return fallback }
        let crossing = window.last { $0.t <= peak.t && (restSide == .low ? $0.v <= far : $0.v >= far) }
        return crossing?.t ?? fallback
    }

    /// Principal axes over the window: of the gravity vector (tilt) and of horizontal position (sweep).
    private func updateAxis() {
        let recent = gravity.values
        guard recent.count >= 10 else { return }
        let mean = recent.reduce(SIMD3<Double>(repeating: 0)) { $0 + $1 } / Double(recent.count)
        // Freeze the reference point while the tilt wave is being counted so it does not drift mid-set.
        if channels[Signal.tilt.rawValue].side == nil || gravityMean == nil { gravityMean = mean }
        let tilt = Self.principalAxis(recent, about: mean, previous: axis), sweep = Self.principalAxis(sweepHistory.values, about: .zero, previous: sweepAxis)
        axis = tilt
        sweepAxis = sweep
        if reread(.tilt, recent, along: tilt, about: mean) { gravityMean = mean }
        _ = reread(.sweep, sweepHistory.values, along: sweep, about: .zero)
    }

    /// Setup movements and the first rep swing the main direction around, and what was stored along the old one
    /// hides the reps in it. When the direction has turned, go through the last few seconds again along the new one,
    /// and keep the result if it explains at least as many reps.
    private func reread(_ signal: Signal, _ points: ArraySlice<SIMD3<Double>>, along axis: SIMD3<Double>, about centre: SIMD3<Double>) -> Bool {
        guard endedAt == nil, let old = readAxis[signal] else {
            if endedAt == nil { readAxis[signal] = axis }
            return false
        }
        guard abs(dot(old, axis)) < 0.9 else { return false }
        let i = signal.rawValue
        let extent = points.reduce(into: (lo: Double.infinity, hi: -Double.infinity)) { r, p in
            let v = dot(p - centre, axis)
            r = (min(r.lo, v), max(r.hi, v))
        }
        guard extent.hi - extent.lo >= channels[i].minAmplitude, let from = shakes.times.first else { return false }
        readAxis[signal] = axis
        var fresh = Self.freshChannels(configuration)[i]
        fresh.rest = channels[i].rest
        for side in 0...1 { fresh.tracks[side].candidates = channels[i].tracks[side].candidates.filter { $0.end < from } }
        var last: TimeInterval?
        for ((point, shake), t) in zip(zip(points, shakes.values), shakes.times) {
            let dt = last.map { min(max(t - $0, 0.001), 0.1) } ?? 0.01
            last = t
            advance(&fresh, t: t, dt: dt, raw: dot(point - centre, axis), alpha: 1 - exp(-dt / 0.1), shake: shake)
        }
        _ = fresh.refresh(configuration)
        guard fresh.consistent.count >= channels[i].consistent.count else { return false }
        channels[i] = fresh
        countChanged = true
        return true
    }

    /// Main direction of a cloud of vectors (power iteration on the 3×3 covariance about `centre`), with its
    /// sign kept stable so the wave does not flip between updates.
    private static func principalAxis(_ points: ArraySlice<SIMD3<Double>>, about centre: SIMD3<Double>,
                                      previous: SIMD3<Double>?) -> SIMD3<Double> {
        var c = (SIMD3<Double>(repeating: 0), SIMD3<Double>(repeating: 0), SIMD3<Double>(repeating: 0))
        for p in points {
            let d = p - centre
            c.0 += d * d.x
            c.1 += d * d.y
            c.2 += d * d.z
        }
        var v = previous ?? normalize(SIMD3<Double>(1, 0.6, 0.3))
        for _ in 0..<12 {
            let next = c.0 * v.x + c.1 * v.y + c.2 * v.z
            let len = length(next)
            guard len > 1e-9 else { break }
            v = next / len
        }
        if let previous, dot(previous, v) < 0 { v = -v }
        return v
    }
}

/// The last few seconds of a signal, oldest first. Old readings are skipped over and cleared out in bulk, so adding
/// one costs the same however long the window is.
struct SlidingWindow<Value> {
    private var allTimes: [TimeInterval] = []
    private var allValues: [Value] = []
    private var start = 0

    /// Both share the same indices.
    var times: ArraySlice<TimeInterval> { allTimes[start...] }
    var values: ArraySlice<Value> { allValues[start...] }

    mutating func append(_ value: Value, at time: TimeInterval, keeping seconds: Double) {
        allTimes.append(time)
        allValues.append(value)
        while allTimes[start] < time - seconds { start += 1 }
        if start > 256, start * 2 > allTimes.count {
            allTimes.removeFirst(start)
            allValues.removeFirst(start)
            start = 0
        }
    }

    mutating func removeAll() {
        allTimes.removeAll(keepingCapacity: true)
        allValues.removeAll(keepingCapacity: true)
        start = 0
    }
}

/// Lowest and highest value of the last few seconds. Keeps only readings that can still become the answer (each
/// lower, or higher, than all that follow), so there is no scan through the window.
struct SlidingRange {
    private var lows = SlidingWindow<Double>()
    private var highs = SlidingWindow<Double>()

    var lowest: Double { lows.values.first ?? .infinity }
    var highest: Double { highs.values.first ?? -.infinity }

    mutating func append(_ value: Double, at time: TimeInterval, keeping seconds: Double) {
        lows.dropLast { $0 >= value }
        lows.append(value, at: time, keeping: seconds)
        highs.dropLast { $0 <= value }
        highs.append(value, at: time, keeping: seconds)
    }
}

extension SlidingWindow {
    /// Removes the newest readings for as long as they match.
    mutating func dropLast(while matches: (Value) -> Bool) {
        while allValues.count > start, let last = allValues.last, matches(last) {
            allValues.removeLast()
            allTimes.removeLast()
        }
    }
}

@inline(__always) private func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { (a * b).sum() }
@inline(__always) private func length(_ a: SIMD3<Double>) -> Double { dot(a, a).squareRoot() }
@inline(__always) private func normalize(_ a: SIMD3<Double>) -> SIMD3<Double> {
    let l = length(a)
    return l > 0 ? a / l : a
}

/// Decides when movement between sets is really the next set starting, so walking around or setting up
/// doesn't open a set. Needs three reps in a row that look alike (similar size and length, no long gap).
public struct SetStartGate: Sendable {
    public struct Rep: Sendable, Hashable {
        public var start: Double, end: Double, amplitude: Double
        public init(start: Double, end: Double, amplitude: Double) { self.start = start; self.end = end; self.amplitude = amplitude }
        var duration: Double { end - start }
    }

    public var needed = 3
    public var maxGap: Double = 6
    public private(set) var run: [Rep] = []

    public init() {}

    public mutating func reset() { run = [] }

    /// Adds a rep seen while resting. Returns true once the run is long enough to start the set; the run's
    /// first rep is where the set began.
    public mutating func add(_ rep: Rep) -> Bool {
        if let last = run.last, rep.start - last.end > maxGap || !Self.alike(rep, run) { run = [] }
        run.append(rep)
        return run.count >= needed
    }

    static func alike(_ rep: Rep, _ run: [Rep]) -> Bool {
        let sizes = run.map(\.amplitude).sorted(), lengths = run.map(\.duration).sorted()
        let size = sizes[sizes.count / 2], length = lengths[lengths.count / 2]
        guard size > 0, length > 0 else { return true }
        return (0.5...2).contains(rep.amplitude / size) && (0.5...2).contains(rep.duration / length)
    }
}
