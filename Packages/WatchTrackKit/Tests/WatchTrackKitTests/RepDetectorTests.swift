import Foundation
import Testing
@testable import WatchTrackKit

/// Builds synthetic wrist motion: still → reps → still.
struct Synth {
    var rate = 50.0
    var restBefore = 2.0
    var restAfter = 6.0
    var noise = 0.02
    var rng = SplitMix(seed: 7)

    /// Each rep lasts `durations[i]`, with a short pause between reps. `shape` gets the fraction through
    /// the current rep (0…1), or nil while resting.
    mutating func samples(durations: [Double], pause: Double = 0.3,
                          shape: (Double?) -> (gravity: SIMD3<Double>, accel: SIMD3<Double>)) -> [MotionSample] {
        var out: [MotionSample] = []
        var t = 0.0
        func emit(_ u: Double?, into out: inout [MotionSample], rng: inout SplitMix) {
            var (g, a) = shape(u)
            g += SIMD3(rng.gauss(), rng.gauss(), rng.gauss()) * noise
            a += SIMD3(rng.gauss(), rng.gauss(), rng.gauss()) * noise
            out.append(MotionSample(time: t, gravity: g, userAcceleration: a))
            t += 1 / rate
        }
        for _ in 0..<Int(restBefore * rate) { emit(nil, into: &out, rng: &rng) }
        for d in durations {
            let n = Int(d * rate)
            for i in 0..<n { emit(Double(i) / Double(n), into: &out, rng: &rng) }
            for _ in 0..<Int(pause * rate) { emit(nil, into: &out, rng: &rng) }
        }
        for _ in 0..<Int(restAfter * rate) { emit(nil, into: &out, rng: &rng) }
        return out
    }

    static func position(_ u: Double?) -> Double { u.map { (1 - cos(2 * .pi * $0)) / 2 } ?? 0 }

    /// Curl: forearm swings ~120°, which rotates gravity in the watch's x–z plane.
    static func curl(_ u: Double?) -> (gravity: SIMD3<Double>, accel: SIMD3<Double>) {
        let angle = position(u) * 2.1
        return (SIMD3(-cos(angle), 0.05, -sin(angle)), SIMD3(0, 0, 0))
    }

    /// Press for a 2 s rep: wrist travels 0.45 m straight up and back without tilting.
    /// Gravity points along −z, so upward acceleration is +z… in user-acceleration terms that is −(−z) = +z.
    static func press(_ u: Double?) -> (gravity: SIMD3<Double>, accel: SIMD3<Double>) {
        guard let u else { return (SIMD3(0, 0, -1), .zero) }
        // x(t) = A(1 − cos ωt)/2  →  a(t) = A ω²/2 · cos ωt, with T = 2 s.
        let omega = 2 * Double.pi / 2.0
        let accelMS2 = 0.45 * omega * omega / 2 * cos(2 * .pi * u)
        return (SIMD3(0, 0, -1), SIMD3(0, 0, accelMS2 / 9.81))
    }
}

struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> Double {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }
    mutating func gauss() -> Double {
        let u1 = max(next(), 1e-12), u2 = next()
        return (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
    }
}

func run(_ samples: [MotionSample], config: RepDetector.Configuration = .init()) -> (RepDetector, [RepDetectorEvent]) {
    let detector = RepDetector(configuration: config)
    let events = samples.flatMap { detector.process($0) }
    return (detector, events)
}

@Suite struct RepDetectorTests {
    @Test func countsTenCurls() {
        var synth = Synth()
        synth.restAfter = 12
        let (detector, events) = run(synth.samples(durations: Array(repeating: 2.0, count: 10), shape: Synth.curl))
        #expect(detector.repCount == 10)
        #expect(events.contains { if case .setEnded = $0 { true } else { false } })
    }

    @Test(arguments: [3, 6, 8, 12, 15])
    func countsVariousRepCounts(reps: Int) {
        var synth = Synth()
        synth.noise = 0.03
        let (detector, _) = run(synth.samples(durations: Array(repeating: 1.6, count: reps), shape: Synth.curl))
        #expect(detector.repCount == reps)
    }

    @Test func slowingRepsShowUpInDurations() {
        var synth = Synth()
        let durations = [1.5, 1.5, 1.6, 1.7, 1.9, 2.2, 2.6, 3.1]
        let (detector, _) = run(synth.samples(durations: durations, shape: Synth.curl))
        #expect(detector.repCount == durations.count)
        let measured = detector.reps.map(\.duration)
        #expect(measured.last! > measured.first! * 1.6)
    }

    @Test func countsPressesFromVerticalTravel() {
        var synth = Synth()
        synth.noise = 0.01
        let (detector, _) = run(synth.samples(durations: Array(repeating: 2.0, count: 8), shape: Synth.press),
                                config: .tuned(for: .linearPush))
        #expect(detector.repCount == 8)
    }

    @Test func ignoresFidgeting() {
        var synth = Synth()
        synth.noise = 0.03
        let tiny: (Double?) -> (gravity: SIMD3<Double>, accel: SIMD3<Double>) = { u in
            let angle = Synth.position(u) * 0.12
            return (SIMD3(-cos(angle), 0, -sin(angle)), .zero)
        }
        let (detector, events) = run(synth.samples(durations: Array(repeating: 1.5, count: 6), shape: tiny))
        #expect(detector.repCount == 0)
        #expect(events.isEmpty)
    }

    @Test func manualFinishKeepsCompletedReps() {
        var synth = Synth()
        synth.restAfter = 0.5
        let samples = synth.samples(durations: Array(repeating: 2.0, count: 5), shape: Synth.curl)
        let (detector, _) = run(samples)
        let reps = detector.finish(at: samples.last!.time)
        #expect(reps.count == 5)
    }
}
