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
/// The side of the wave where the wrist sat before moving is the *rest side*. A rep is leaving the rest
/// side and coming back to it; that is counted the moment the wrist returns, so the haptic tick lands at
/// the end of each rep.
///
/// **Not reps.** Walking (sharp heel-strike jolts at step cadence around the "rep") is ignored. A single movement followed
/// by stillness is forgotten. Once a set has four or more reps, any whose size or length is far from the
/// set's typical rep (unracking, re-racking, adjusting grip) is dropped, judged against the whole set.
///
/// **Set end.** After at least `minRepsForAutoEnd` reps and nothing mid-rep, `idleSeconds` without a new rep
/// ends the set. The wait grows with slow tempos (rep length and the gap between reps).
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
        /// Seconds with no new rep before the set is considered over.
        public var idleSeconds: Double = 3.5
        public var minRepsForAutoEnd: Int = 2
        /// Hysteresis band as a fraction of the half-range of the recent signal.
        public var hysteresis: Double = 0.4
        /// Longest wait for the next rep, however slow the tempo.
        public var maxIdleSeconds: Double = 9
        /// Reps smaller than this share of the set's median size (or more than its inverse) are dropped.
        public var minRelativeAmplitude: Double = 0.4
        /// The movement's natural signal, counted first.
        public var preferred = Signal.tilt
        /// Signals that may take over when they clearly count more reps than the preferred one.
        public var alternates: Set<Signal> = [.travel]
        /// Ignore "reps" with heel strikes in them (walking between sets). Off for walking lunges.
        public var rejectsSteps = true
        /// A jolt along gravity sharper than this (m/s², after removing the smooth part) counts as a step.
        public var stepJolt: Double = 1.0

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

    enum Side { case low, high }

    /// One signal and the reps found in it.
    struct Channel {
        let minAmplitude: Double
        /// Travel is high-passed by the leaky integrator, so its wave crosses back about halfway through a rep:
        /// its "reps" measure roughly half the real duration. Tilt follows the arm directly.
        let durationScale: Double
        var smoothed: Double?
        var history: [(t: TimeInterval, v: Double)] = []
        var side: Side?
        var restSide: Side?
        var repStart: TimeInterval?
        var repMin = Double.infinity
        var repMax = -Double.infinity
        var shakeSum = 0.0
        var shakeCount = 0
        var candidates: [DetectedRep] = []

        init(minAmplitude: Double, durationScale: Double = 1) {
            self.minAmplitude = minAmplitude
            self.durationScale = durationScale
        }

        func inRep(at time: TimeInterval, maxSeconds: Double) -> Bool {
            repStart.map { time - $0 < maxSeconds } ?? false
        }

        /// Forget the rest position and a lone movement, so the next real rep is judged afresh.
        mutating func forget() {
            candidates = []
            side = nil
            restSide = nil
            repStart = nil
        }
    }

    public let configuration: Configuration
    public var reps: [DetectedRep] { Self.consistent(channels[leader].candidates, configuration) }
    public var repCount: Int { reps.count }
    /// Raw reps per signal (in `Signal` order), for tests and diagnostics.
    var channelCandidates: [[DetectedRep]] { channels.map(\.candidates) }

    private var buffer: [MotionSample] = []
    private var axis: SIMD3<Double>?
    private var gravityMean: SIMD3<Double>?
    private var velocity = 0.0
    private var travel = 0.0
    private var yaw = 0.0
    private var sweepAxis: SIMD3<Double>?
    /// Horizontal velocity and position as vectors in the watch's frame, so the axis can be chosen afterwards.
    private var sweepVelocity = SIMD3<Double>(repeating: 0)
    private var sweepPosition = SIMD3<Double>(repeating: 0)
    private var sweepHistory: [(t: TimeInterval, p: SIMD3<Double>)] = []
    private var lastAxisUpdate: TimeInterval?
    private var lastTime: TimeInterval?
    private var shakeBaseline: Double?
    private var smoothUp: Double?
    private var quickUp: Double?
    private var lastJolt: TimeInterval = -.infinity
    private var jolts: [TimeInterval] = []
    /// Indexed by `Signal.rawValue`.
    private var channels: [Channel]
    private var leader: Int
    private var emitted = 0
    private var ended = false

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
        buffer = []
        axis = nil
        gravityMean = nil
        velocity = 0
        travel = 0
        yaw = 0
        sweepAxis = nil
        sweepVelocity = .zero
        sweepPosition = .zero
        sweepHistory = []
        lastAxisUpdate = nil
        lastTime = nil
        shakeBaseline = nil
        smoothUp = nil
        quickUp = nil
        lastJolt = -.infinity
        jolts = []
        channels = Self.freshChannels(configuration)
        leader = configuration.preferred.rawValue
        emitted = 0
        ended = false
    }

    /// Forgets reps that started before `time` (movement before the set began, e.g. unracking).
    public func discardReps(before time: TimeInterval) {
        for i in channels.indices { channels[i].candidates.removeAll { $0.start < time } }
        leader = pickLeader()
        emitted = min(emitted, repCount)
    }

    /// Feed samples in time order. Returns any events this sample produced.
    @discardableResult
    public func process(_ sample: MotionSample) -> [RepDetectorEvent] {
        guard !ended else { return [] }
        let cfg = configuration
        var events: [RepDetectorEvent] = []

        // Real time step, clamped so a long gap (sensor paused) can't blow up the integrators.
        if let lastTime, sample.time <= lastTime { return [] }
        let dt = lastTime.map { min(max(sample.time - $0, 0.001), 0.1) } ?? 1 / cfg.sampleRate
        lastTime = sample.time
        let t = sample.time

        buffer.append(sample)
        if let keep = buffer.firstIndex(where: { $0.time >= t - cfg.windowSeconds }), keep > 0 { buffer.removeFirst(keep) }

        // Vertical travel (metres, up = positive): leaky double integral of acceleration against gravity.
        let leak = exp(-dt / 1.2)
        let down = normalize(sample.gravity)
        let up = -dot(sample.userAcceleration, down) * 9.81
        velocity = (velocity + up * dt) * leak
        travel = (travel + velocity * dt) * leak

        // Turn about the vertical (radians): leaky integral of the gyroscope's spin around gravity.
        yaw = (yaw + dot(sample.rotationRate, down) * dt) * exp(-dt / 3)

        // Horizontal travel (metres), integrated as a vector; counted along its main direction below.
        let across = (sample.userAcceleration - down * dot(sample.userAcceleration, down)) * 9.81
        sweepVelocity = (sweepVelocity + across * dt) * leak
        sweepPosition = (sweepPosition + sweepVelocity * dt) * leak
        sweepHistory.append((t, sweepPosition))
        if let keep = sweepHistory.firstIndex(where: { $0.t >= t - cfg.windowSeconds }), keep > 0 { sweepHistory.removeFirst(keep) }

        // Steps: a sharp jolt along gravity (lightly smoothed to drop sensor noise) that a 0.15 s average doesn't explain.
        let quick = quickUp.map { $0 + (1 - exp(-dt / 0.02)) * (up - $0) } ?? up
        quickUp = quick
        let slow = smoothUp.map { $0 + (1 - exp(-dt / 0.15)) * (up - $0) } ?? up
        smoothUp = slow
        if quick - slow > cfg.stepJolt, t - lastJolt > 0.25 {
            lastJolt = t
            jolts.append(t)
            if let keep = jolts.firstIndex(where: { $0 >= t - cfg.maxRepSeconds - 1 }), keep > 0 { jolts.removeFirst(keep) }
        }

        // Re-aim at once if the wrist is clearly travelling off the sweep axis (the first rep after resting).
        let reach = length(sweepPosition)
        let missesSweep = reach > cfg.minSweep / 3 && abs(dot(sweepPosition, sweepAxis ?? .zero)) < reach * 0.7
        if axis == nil || t - (lastAxisUpdate ?? -.infinity) >= 0.5 || (missesSweep && t - (lastAxisUpdate ?? -.infinity) >= 0.05) {
            updateAxis()
            lastAxisUpdate = t
        }

        // Shake: high-pass of acceleration magnitude (what a 0.1 s average does not explain).
        let alpha = 1 - exp(-dt / 0.1)
        let mag = length(sample.userAcceleration)
        let base = shakeBaseline.map { $0 + alpha * (mag - $0) } ?? mag
        shakeBaseline = base
        let shake = (mag - base) * (mag - base)

        if let axis {
            step(Signal.tilt.rawValue, t: t, raw: dot(sample.gravity - (gravityMean ?? sample.gravity), axis), alpha: alpha, shake: shake)
        }
        step(Signal.travel.rawValue, t: t, raw: travel, alpha: alpha, shake: shake)
        step(Signal.yaw.rawValue, t: t, raw: yaw, alpha: alpha, shake: shake)
        if let sweepAxis { step(Signal.sweep.rawValue, t: t, raw: dot(sweepPosition, sweepAxis), alpha: alpha, shake: shake) }

        // A lone movement followed by stillness isn't the start of a set.
        for i in channels.indices {
            if channels[i].candidates.count == 1, !channels[i].inRep(at: t, maxSeconds: cfg.maxRepSeconds),
               let last = channels[i].candidates.last, t - last.end > cfg.maxIdleSeconds {
                channels[i].forget()
            }
        }

        leader = pickLeader()
        let counted = reps
        if counted.count > emitted {
            events += counted.suffix(counted.count - emitted).map { .rep($0) }
        }
        emitted = counted.count

        // Set end: enough reps, nothing mid-rep, and quiet for long enough.
        let lead = channels[leader]
        if counted.count >= cfg.minRepsForAutoEnd, let last = lead.candidates.last,
           !lead.inRep(at: t, maxSeconds: cfg.maxRepSeconds),
           t - last.end >= idleLimit {
            ended = true
            events.append(.setEnded(lastRepEnd: counted.last?.end ?? last.end))
        }
        return events
    }

    /// Ends the set now (manual stop). Counts a rep that is out but not yet back if it is long enough.
    public func finish(at time: TimeInterval) -> [DetectedRep] {
        var lead = channels[leader]
        if !ended, let start = lead.repStart, time - start >= configuration.minRepSeconds * lead.durationScale,
           time - start <= configuration.maxRepSeconds, lead.repMax - lead.repMin >= lead.minAmplitude {
            lead.candidates.append(DetectedRep(index: lead.candidates.count, start: start, end: time,
                                               amplitude: lead.repMax - lead.repMin, tremor: Self.tremor(lead)))
            channels[leader] = lead
        }
        ended = true
        return reps
    }

    /// Seconds without a rep before the set ends: the configured wait, or longer for slow tempos — about two
    /// rep-lengths, or one and a half times the usual gap from one rep to the next, whichever is longer.
    var idleLimit: TimeInterval {
        let counted = reps
        guard !counted.isEmpty else { return configuration.idleSeconds }
        let durations = counted.map(\.duration).sorted()
        var wait = durations[durations.count / 2] * 2.2
        if counted.count >= 2 {
            let gaps = zip(counted.dropFirst(), counted).map { $0.end - $1.end }.sorted()
            wait = max(wait, gaps[gaps.count / 2] * 1.5)
        }
        return min(max(configuration.idleSeconds, wait), configuration.maxIdleSeconds)
    }

    /// The movement's natural signal leads unless an alternate is clearly counting more.
    private func pickLeader() -> Int {
        let preferred = configuration.preferred.rawValue
        let p = Self.consistent(channels[preferred].candidates, configuration).count
        var best = preferred, o = 0
        for signal in Signal.allCases where configuration.alternates.contains(signal) && signal.rawValue != preferred {
            let n = Self.consistent(channels[signal.rawValue].candidates, configuration).count
            if n > o { best = signal.rawValue; o = n }
        }
        return o > p && (p == 0 || o >= p + 2) ? best : preferred
    }

    /// Drops reps far from the set's typical size or length, once there are enough to know what's typical.
    static func consistent(_ candidates: [DetectedRep], _ cfg: Configuration) -> [DetectedRep] {
        guard candidates.count >= 4 else { return candidates }
        let sizes = candidates.map(\.amplitude).sorted()
        let lengths = candidates.map(\.duration).sorted()
        let size = sizes[sizes.count / 2], length = lengths[lengths.count / 2]
        let lo = cfg.minRelativeAmplitude
        return candidates
            .filter { $0.amplitude >= size * lo && $0.amplitude <= size / lo && $0.duration >= length / 3 && $0.duration <= length * 3 }
            .enumerated().map { i, rep in var r = rep; r.index = i; return r }
    }

    private static func tremor(_ c: Channel) -> Double {
        c.shakeCount > 0 ? (c.shakeSum / Double(c.shakeCount)).squareRoot() : 0
    }

    /// Advances one channel by one sample.
    private func step(_ i: Int, t: TimeInterval, raw: Double, alpha: Double, shake: Double) {
        let cfg = configuration
        var c = channels[i]
        defer { channels[i] = c }

        // 1-D wave, smoothed with a ~0.1 s time constant.
        let s = c.smoothed.map { $0 + alpha * (raw - $0) } ?? raw
        c.smoothed = s
        c.history.append((t, s))
        if let keep = c.history.firstIndex(where: { $0.t >= t - cfg.windowSeconds }), keep > 0 { c.history.removeFirst(keep) }

        if c.repStart != nil {
            c.shakeSum += shake
            c.shakeCount += 1
            c.repMin = min(c.repMin, s)
            c.repMax = max(c.repMax, s)
            // Out for far too long: that wasn't a rep (the wrist just settled somewhere else). Re-learn where rest is.
            if let start = c.repStart, t - start > cfg.maxRepSeconds {
                c.repStart = nil
                c.restSide = nil
                c.side = nil
            }
        }

        // Thresholds from recent spread.
        var lo = Double.infinity, hi = -Double.infinity
        for h in c.history { lo = min(lo, h.v); hi = max(hi, h.v) }
        guard hi - lo >= c.minAmplitude else {
            // The wrist has been still for a whole window: whatever was "under way" wasn't a rep.
            c.repStart = nil
            return
        }
        let mid = (lo + hi) / 2
        let band = (hi - lo) / 2 * cfg.hysteresis
        let newSide: Side? = s > mid + band ? .high : (s < mid - band ? .low : nil)

        guard let restSide = c.restSide else {
            // First time the movement is big enough: work out where the wrist started.
            let firstSide: Side = (c.history.first?.v ?? s) > mid ? .high : .low
            c.restSide = firstSide
            c.side = firstSide
            if let newSide, newSide != firstSide {
                // Already mid-rep: start it where the wave crossed into the far band, as later reps do.
                let left = c.history.last(where: { firstSide == .low ? $0.v <= mid + band : $0.v >= mid - band })?.t ?? t
                begin(&c, at: left, value: s)
                c.side = newSide
            }
            return
        }
        guard let newSide, newSide != c.side else { return }
        if newSide == restSide {
            if var start = c.repStart {
                // The first rep began before the thresholds were calibrated; re-measure it now.
                if c.candidates.isEmpty { start = Self.refinedFirstStart(c, fallback: start, mid: mid, band: band) }
                c.repStart = nil
                let duration = t - start
                let walking = cfg.rejectsSteps && isWalking(from: start - 1.5, to: t + 0.2)
                if duration >= cfg.minRepSeconds * c.durationScale, duration <= cfg.maxRepSeconds, !walking {
                    c.candidates.append(DetectedRep(index: c.candidates.count, start: start, end: t,
                                                    amplitude: c.repMax - c.repMin, tremor: Self.tremor(c)))
                }
            }
        } else {
            begin(&c, at: t, value: s)
        }
        c.side = newSide
    }

    /// Three heel-strike jolts in a steady walking rhythm (0.3–0.8 s apart, evenly spaced) around a "rep" mean
    /// the lifter was walking. One-off jolts (racking, a bounce) and random noise don't line up like that.
    private func isWalking(from: TimeInterval, to: TimeInterval) -> Bool {
        let near = jolts.filter { $0 >= from && $0 <= to }
        guard near.count >= 3 else { return false }
        for i in 0..<(near.count - 2) {
            let a = near[i + 1] - near[i], b = near[i + 2] - near[i + 1]
            if (0.3...0.8).contains(a), (0.3...0.8).contains(b), abs(a - b) < 0.2 { return true }
        }
        return false
    }

    private func begin(_ c: inout Channel, at time: TimeInterval, value: Double) {
        c.repStart = time
        c.repMin = value
        c.repMax = value
        c.shakeSum = 0
        c.shakeCount = 0
    }

    private static func refinedFirstStart(_ c: Channel, fallback: TimeInterval, mid: Double, band: Double) -> TimeInterval {
        guard let restSide = c.restSide else { return fallback }
        let far = restSide == .low ? mid + band : mid - band
        let window = c.history.filter { $0.t >= fallback }
        guard let peak = restSide == .low ? window.max(by: { $0.v < $1.v }) : window.min(by: { $0.v < $1.v }) else { return fallback }
        let crossing = window.last { $0.t <= peak.t && (restSide == .low ? $0.v <= far : $0.v >= far) }
        return crossing?.t ?? fallback
    }

    /// Principal axes over the buffer: of the gravity vector (tilt) and of horizontal position (sweep).
    private func updateAxis() {
        guard buffer.count >= 10 else { return }
        let n = Double(buffer.count)
        let mean = buffer.reduce(SIMD3<Double>(repeating: 0)) { $0 + $1.gravity } / n
        // Freeze the reference point while the tilt wave is being counted so it does not drift mid-set.
        if channels[Signal.tilt.rawValue].restSide == nil || gravityMean == nil { gravityMean = mean }
        axis = Self.principalAxis(buffer.map { $0.gravity - mean }, previous: axis)
        sweepAxis = Self.principalAxis(sweepHistory.map(\.p), previous: sweepAxis)
    }

    /// Main direction of a cloud of vectors (power iteration on the 3×3 covariance about zero), with its
    /// sign kept stable so the wave does not flip between updates.
    private static func principalAxis(_ points: [SIMD3<Double>], previous: SIMD3<Double>?) -> SIMD3<Double> {
        var c = (SIMD3<Double>(repeating: 0), SIMD3<Double>(repeating: 0), SIMD3<Double>(repeating: 0))
        for d in points {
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
