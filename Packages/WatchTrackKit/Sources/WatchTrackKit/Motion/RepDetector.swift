import Foundation

/// One device-motion sample. On the watch this comes from `CMDeviceMotion` (gravity and user acceleration in g).
public struct MotionSample: Sendable, Hashable {
    public var time: TimeInterval
    public var gravity: SIMD3<Double>
    public var userAcceleration: SIMD3<Double>

    public init(time: TimeInterval, gravity: SIMD3<Double>, userAcceleration: SIMD3<Double>) {
        self.time = time
        self.gravity = gravity
        self.userAcceleration = userAcceleration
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
/// **Signal.** Most gym movements swing the forearm through an arc, which rotates the gravity vector the
/// watch feels. Twice a second we find the axis gravity swings along (PCA over the last few seconds),
/// project gravity's deviation from its recent average onto it, and get one clean wave per rep. If the
/// wrist barely tilts (presses, squats) we use vertical travel instead: acceleration along gravity,
/// integrated twice with a leak so it settles back to zero between reps.
///
/// **Counting.** Thresholds come from the wave's own recent spread, so small and big movements both work.
/// The side of the wave where the wrist sat before moving is the *rest side*. A rep is leaving the rest
/// side and coming back to it; that is counted the moment the wrist returns, so the haptic tick lands
/// at the end of each rep.
///
/// **Set end.** After at least `minRepsForAutoEnd` reps, `idleSeconds` without a new rep ends the set. Slow-tempo
/// sets get longer: the wait grows with rep length and the gap between reps, so a 4-second tempo set doesn't end between reps.
///
/// **Timing.** Integration and smoothing use each sample's real timestamp, so dropped or jittered samples and any
/// sensor rate (50–200 Hz) give the same result. Windows are measured in seconds, not samples.
///
/// **Partial movements.** After two reps, a "rep" with less than a third of the typical range (re-racking,
/// adjusting grip) is not counted.
public final class RepDetector {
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
        /// Seconds with no new rep before the set is considered over.
        public var idleSeconds: Double = 3.5
        public var minRepsForAutoEnd: Int = 2
        /// Hysteresis band as a fraction of the half-range of the recent signal.
        public var hysteresis: Double = 0.4
        /// Longest wait for the next rep, however slow the tempo.
        public var maxIdleSeconds: Double = 9
        /// A rep smaller than this share of the median range so far is treated as a partial movement.
        public var minRelativeAmplitude: Double = 0.35

        public init() {}

        public static func tuned(for pattern: MotionPattern) -> Configuration {
            var c = Configuration()
            switch pattern {
            case .elbowHinge, .shoulderArc:
                c.minTiltAmplitude = 0.3
            case .linearPush:
                c.minTiltAmplitude = 0.18
                c.minRepSeconds = 0.7
            case .wholeBody:
                c.minTiltAmplitude = 0.15
                c.minRepSeconds = 0.9
                c.idleSeconds = 4.5
            case .stationary:
                break
            }
            return c
        }
    }

    private enum Side { case low, high }

    public let configuration: Configuration
    public private(set) var reps: [DetectedRep] = []
    public var repCount: Int { reps.count }

    private var buffer: [MotionSample] = []
    private var axis: SIMD3<Double>?
    private var gravityMean: SIMD3<Double>?
    private var useAcceleration = false
    private var velocity = 0.0
    private var travel = 0.0
    private var travelHistory: [Double] = []
    private var lastAxisUpdate: TimeInterval?
    private var lastTime: TimeInterval?
    private var smoothed: Double?
    private var history: [(t: TimeInterval, v: Double)] = []

    private var side: Side?
    private var restSide: Side?
    private var repStart: TimeInterval?
    private var repMin = Double.infinity
    private var repMax = -Double.infinity
    private var shakeBaseline: Double?
    private var shakeSum = 0.0
    private var shakeCount = 0
    private var ended = false

    public init(configuration: Configuration = .init()) {
        self.configuration = configuration
    }

    /// Clears everything for a fresh set.
    public func reset() {
        reps = []
        buffer = []
        axis = nil
        gravityMean = nil
        useAcceleration = false
        velocity = 0
        travel = 0
        travelHistory = []
        lastAxisUpdate = nil
        lastTime = nil
        smoothed = nil
        history = []
        side = nil
        restSide = nil
        repStart = nil
        resetRepStats()
        shakeBaseline = nil
        ended = false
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

        buffer.append(sample)
        let cutoff = sample.time - cfg.windowSeconds
        if let keep = buffer.firstIndex(where: { $0.time >= cutoff }), keep > 0 { buffer.removeFirst(keep) }

        // Vertical travel (metres, up = positive): leaky double integral of acceleration against gravity.
        let leak = exp(-dt / 1.2)
        let up = -dot(sample.userAcceleration, normalize(sample.gravity)) * 9.81
        velocity = (velocity + up * dt) * leak
        travel = (travel + velocity * dt) * leak
        travelHistory.append(travel)
        // One travel value per buffered sample.
        if travelHistory.count > buffer.count { travelHistory.removeFirst(travelHistory.count - buffer.count) }
        if axis == nil || sample.time - (lastAxisUpdate ?? -.infinity) >= 0.5 {
            updateAxis()
            lastAxisUpdate = sample.time
        }
        guard let axis else { return [] }

        // 1-D wave, smoothed with a ~0.1 s time constant.
        let raw = useAcceleration
            ? travel
            : dot(sample.gravity - (gravityMean ?? sample.gravity), axis)
        let alpha = 1 - exp(-dt / 0.1)
        let s = smoothed.map { $0 + alpha * (raw - $0) } ?? raw
        smoothed = s
        history.append((sample.time, s))
        let cut = sample.time - cfg.windowSeconds
        if let keep = history.firstIndex(where: { $0.t >= cut }), keep > 0 { history.removeFirst(keep) }

        // Shake: high-pass of acceleration magnitude (what a 0.1 s average does not explain).
        let mag = length(sample.userAcceleration)
        let base = shakeBaseline.map { $0 + alpha * (mag - $0) } ?? mag
        shakeBaseline = base
        if repStart != nil {
            shakeSum += (mag - base) * (mag - base)
            shakeCount += 1
            repMin = min(repMin, s)
            repMax = max(repMax, s)
        }

        // Thresholds from recent spread.
        var lo = Double.infinity, hi = -Double.infinity
        for h in history { lo = min(lo, h.v); hi = max(hi, h.v) }
        let minAmp = useAcceleration ? cfg.minTravel : cfg.minTiltAmplitude
        if hi - lo >= minAmp {
            let mid = (lo + hi) / 2
            let band = (hi - lo) / 2 * cfg.hysteresis
            let newSide: Side? = s > mid + band ? .high : (s < mid - band ? .low : nil)

            if restSide == nil {
                // First time the movement is big enough: work out where the wrist started.
                let firstSide: Side = (history.first?.v ?? s) > mid ? .high : .low
                restSide = firstSide
                side = firstSide
                if let newSide, newSide != firstSide {
                    // Already mid-rep: start it where the wave crossed into the far band, as later reps do.
                    let left = history.last(where: { firstSide == .low ? $0.v <= mid + band : $0.v >= mid - band })?.t ?? sample.time
                    beginRep(at: left, value: s)
                    side = newSide
                }
            } else if let newSide, newSide != side {
                if newSide == restSide {
                    if var start = repStart {
                        // The first rep began before the thresholds were calibrated; re-measure it now.
                        if reps.isEmpty { start = refinedFirstStart(fallback: start, mid: mid, band: band) }
                        finishRep(start: start, end: sample.time, into: &events)
                    }
                } else {
                    beginRep(at: sample.time, value: s)
                }
                side = newSide
            }
        }

        // Set end.
        if let last = reps.last, reps.count >= cfg.minRepsForAutoEnd, sample.time - last.end >= idleLimit {
            ended = true
            events.append(.setEnded(lastRepEnd: last.end))
        }
        return events
    }

    /// Ends the set now (manual stop). Counts a rep that is out but not yet back if it is long enough.
    public func finish(at time: TimeInterval) -> [DetectedRep] {
        let minAmp = useAcceleration ? configuration.minTravel : configuration.minTiltAmplitude
        if !ended, let start = repStart, time - start >= configuration.minRepSeconds, repMax - repMin >= minAmp {
            var ignored: [RepDetectorEvent] = []
            finishRep(start: start, end: time, into: &ignored)
        }
        ended = true
        return reps
    }

    /// Seconds without a rep before the set ends: the configured wait, or longer for slow tempos — about two
    /// rep-lengths, or one and a half times the usual gap from one rep to the next, whichever is longer.
    var idleLimit: TimeInterval {
        guard !reps.isEmpty else { return configuration.idleSeconds }
        let durations = reps.map(\.duration).sorted()
        var wait = durations[durations.count / 2] * 2.2
        if reps.count >= 2 {
            let gaps = zip(reps.dropFirst(), reps).map { $0.end - $1.end }.sorted()
            wait = max(wait, gaps[gaps.count / 2] * 1.5)
        }
        return min(max(configuration.idleSeconds, wait), configuration.maxIdleSeconds)
    }

    private func refinedFirstStart(fallback: TimeInterval, mid: Double, band: Double) -> TimeInterval {
        guard let restSide else { return fallback }
        let far = restSide == .low ? mid + band : mid - band
        let window = history.filter { $0.t >= fallback }
        guard let peak = restSide == .low ? window.max(by: { $0.v < $1.v }) : window.min(by: { $0.v < $1.v }) else { return fallback }
        let crossing = window.last { $0.t <= peak.t && (restSide == .low ? $0.v <= far : $0.v >= far) }
        return crossing?.t ?? fallback
    }

    private func beginRep(at time: TimeInterval, value: Double) {
        repStart = time
        resetRepStats()
        repMin = value
        repMax = value
    }

    private func finishRep(start: TimeInterval, end: TimeInterval, into events: inout [RepDetectorEvent]) {
        repStart = nil
        let duration = end - start
        guard duration >= configuration.minRepSeconds, duration <= configuration.maxRepSeconds else { return }
        let amplitude = repMax - repMin
        if reps.count >= 2 {
            let sizes = reps.map(\.amplitude).sorted()
            if amplitude < sizes[sizes.count / 2] * configuration.minRelativeAmplitude { return }
        }
        let rep = DetectedRep(index: reps.count, start: start, end: end, amplitude: amplitude,
                              tremor: shakeCount > 0 ? (shakeSum / Double(shakeCount)).squareRoot() : 0)
        reps.append(rep)
        events.append(.rep(rep))
    }

    private func resetRepStats() {
        repMin = .infinity
        repMax = -.infinity
        shakeSum = 0
        shakeCount = 0
    }

    /// Principal axis of the gravity vector over the buffer (power iteration on the 3×3 covariance).
    private func updateAxis() {
        guard buffer.count >= 10 else { return }
        let n = Double(buffer.count)
        let mean = buffer.reduce(SIMD3<Double>(repeating: 0)) { $0 + $1.gravity } / n
        // Freeze the reference point once counting starts so the wave does not drift mid-set.
        if restSide == nil || gravityMean == nil { gravityMean = mean }
        var c = (SIMD3<Double>(repeating: 0), SIMD3<Double>(repeating: 0), SIMD3<Double>(repeating: 0))
        for s in buffer {
            let d = s.gravity - mean
            c.0 += d * d.x
            c.1 += d * d.y
            c.2 += d * d.z
        }
        var v = axis ?? normalize(SIMD3<Double>(1, 0.6, 0.3))
        for _ in 0..<12 {
            let next = c.0 * v.x + c.1 * v.y + c.2 * v.z
            let len = length(next)
            guard len > 1e-9 else { break }
            v = next / len
        }
        // Keep the sign stable so the wave does not flip between updates.
        if let old = axis, dot(old, v) < 0 { v = -v }

        // Pick tilt vs. vertical-travel mode, but only before the first rep so a set never double counts.
        if reps.isEmpty && repStart == nil {
            let tilt = buffer.map { dot($0.gravity, v) }
            let tiltSpread = (tilt.max() ?? 0) - (tilt.min() ?? 0)
            let travelSpread = (travelHistory.max() ?? 0) - (travelHistory.min() ?? 0)
            let wantsAccel = tiltSpread < configuration.minTiltAmplitude && travelSpread >= configuration.minTravel
            if wantsAccel != useAcceleration {
                useAcceleration = wantsAccel
                // Rebuild the recent wave in the new mode so a rep already under way is not lost.
                if wantsAccel {
                    history = zip(buffer, travelHistory.suffix(buffer.count)).map { ($0.time, $1) }
                    smoothed = travelHistory.last
                } else {
                    let ref = gravityMean ?? mean
                    history = buffer.map { ($0.time, dot($0.gravity - ref, v)) }
                    smoothed = history.last?.v
                }
                side = nil
                restSide = nil
            }
        }
        axis = v
    }
}

@inline(__always) private func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { (a * b).sum() }
@inline(__always) private func length(_ a: SIMD3<Double>) -> Double { dot(a, a).squareRoot() }
@inline(__always) private func normalize(_ a: SIMD3<Double>) -> SIMD3<Double> {
    let l = length(a)
    return l > 0 ? a / l : a
}
