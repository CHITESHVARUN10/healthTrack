import Foundation
import Testing
@testable import WatchTrackKit

@Suite struct DetectorTimingTests {
    /// 100 Hz with random timing jitter and a few dropped samples should count the same as clean 50 Hz.
    @Test func jitteredHighRateCountsTheSame() {
        var synth = Synth()
        synth.rate = 100
        synth.noise = 0.03
        var rng = SplitMix(seed: 11)
        let clean = synth.samples(durations: Array(repeating: 1.8, count: 10), shape: Synth.curl)
        let jittered = clean.enumerated().compactMap { i, s -> MotionSample? in
            if i % 37 == 0 { return nil } // dropped samples
            var j = s
            j.time += (rng.next() - 0.5) * 0.004
            return j
        }
        let (detector, events) = run(jittered)
        #expect(detector.repCount == 10)
        #expect(events.contains { if case .setEnded = $0 { true } else { false } })
    }

    /// A 4-second tempo with long pauses between reps must not end the set early.
    @Test func slowTempoDoesNotEndEarly() {
        var synth = Synth()
        synth.restAfter = 12
        let (detector, events) = run(synth.samples(durations: Array(repeating: 4.0, count: 6), pause: 3.8, shape: Synth.curl))
        #expect(detector.repCount == 6)
        let ends = events.filter { if case .setEnded = $0 { true } else { false } }
        #expect(ends.count == 1)
    }

    /// Re-racking or adjusting grip after the set (a small half-movement) isn't counted as a rep.
    @Test func partialMovementIsNotARep() {
        var synth = Synth()
        synth.restAfter = 0
        var samples = synth.samples(durations: Array(repeating: 1.8, count: 6), shape: Synth.curl)
        var tail = Synth(restBefore: 0.4, restAfter: 6)
        tail.rng = SplitMix(seed: 3)
        let offset = (samples.last?.time ?? 0) + 0.02
        let small: (Double?) -> (gravity: SIMD3<Double>, accel: SIMD3<Double>) = { u in
            let angle = Synth.position(u) * 2.1 * 0.22
            return (SIMD3(-cos(angle), 0.05, -sin(angle)), .zero)
        }
        samples += tail.samples(durations: [1.4], shape: small).map {
            MotionSample(time: $0.time + offset, gravity: $0.gravity, userAcceleration: $0.userAcceleration)
        }
        let (detector, _) = run(samples)
        #expect(detector.repCount == 6)
    }
}

@Suite struct EffortAccuracyTests {
    let profile = AthleteProfile(birthYear: 1995, restingHeartRate: 60)

    /// A slow first rep (unracking) shouldn't hide the slowdown at the end of the set.
    @Test func slowFirstRepDoesNotMaskSlowdown() {
        let m = SetMetrics(repDurations: [2.6, 1.8, 1.8, 1.9, 2.3, 2.8])
        let slowdown = Effort.breakdown(metrics: m, profile: profile).slowdown ?? 0
        // Fastest early rep 1.8 s → last two average 2.55 s → 42 % slower.
        #expect(abs(slowdown - (2.55 / 1.8 - 1) / 0.6) < 0.001)
    }

    @Test func feltEffortIsHalfTheScore() {
        let m = SetMetrics(repDurations: [2, 2, 2, 2, 2, 2])  // no slowdown at all → sensors say 0
        #expect(Effort.grind(metrics: m, profile: profile) == 0)
        #expect(Effort.grind(metrics: m, profile: profile, feltEffort: 10) == 50)
        #expect(Effort.grind(metrics: SetMetrics(), profile: profile, feltEffort: 9) == 80)
    }

    @Test func observedMaxRaisesTheEstimate() {
        var p = AthleteProfile(birthYear: 1990, restingHeartRate: 60)
        let estimate = p.maxHeartRate(now: Date(timeIntervalSince1970: 1_798_000_000))
        p.observedMaxHeartRate = estimate + 9
        #expect(p.maxHeartRate(now: Date(timeIntervalSince1970: 1_798_000_000)) == estimate + 9)
        p.observedMaxHeartRate = 250 // glitch, ignored
        #expect(p.maxHeartRate(now: Date(timeIntervalSince1970: 1_798_000_000)) == estimate)
        p.maxHeartRateOverride = 180
        #expect(p.maxHeartRate() == 180)
    }
}

@Suite struct CalibrationTests {
    @Test func consistentCorrectionIsLearned() {
        #expect(RepCalibration.offset([(9, 10), (7, 8), (9, 10), (8, 8)]) == 1)
        #expect(RepCalibration.offset([(10, 9), (10, 9), (8, 7)]) == -1)
    }

    @Test func oneOffCorrectionsAreIgnored() {
        #expect(RepCalibration.offset([(9, 10), (8, 8), (10, 10), (7, 7)]) == 0)
        #expect(RepCalibration.offset([(9, 10), (9, 10)]) == 0)  // too few sets
        #expect(RepCalibration.offset([(4, 12), (4, 12), (4, 12)]) == 0)  // not a counting habit
    }

    @Test func treadmillFactorFromConsoleReadings() {
        #expect(TreadmillCalibration.factor([(4000, 4400)]) == nil)
        let f = TreadmillCalibration.factor([(4000, 4400), (5000, 5450), (3000, 3330), (4000, 9000)])
        #expect(f.map { abs($0 - 1.1) < 0.001 } == true)
    }

    /// Standing still with ±10 m GPS noise: raw fix-to-fix distance invents hundreds of metres; smoothed doesn't.
    @Test func smootherCutsNoiseDistance() {
        var rng = SplitMix(seed: 5)
        var smoother = LocationSmoother()
        var raw = 0.0, smooth = 0.0
        var lastRaw: RoutePoint?, lastSmooth: RoutePoint?
        for t in 0..<300 {
            let lat = 37.77 + rng.gauss() * 8 / 111_195
            let lon = -122.45 + rng.gauss() * 8 / 88_000
            let p = RoutePoint(t: Double(t), lat: lat, lon: lon)
            let s = smoother.add(lat: lat, lon: lon, accuracy: 10, time: Double(t))
            let q = RoutePoint(t: Double(t), lat: s.lat, lon: s.lon)
            if let lastRaw { raw += RouteMath.distance(lastRaw, p) }
            if let lastSmooth { smooth += RouteMath.distance(lastSmooth, q) }
            lastRaw = p; lastSmooth = q
        }
        #expect(raw > 2000)
        #expect(smooth < raw * 0.35)
    }

    /// Moving at 3 m/s with noise: the smoothed track keeps the real distance within a few per cent.
    @Test func smootherKeepsRealMovement() {
        var rng = SplitMix(seed: 9)
        var smoother = LocationSmoother()
        var total = 0.0
        var last: RoutePoint?
        for t in 0..<600 {
            let lat = 37.77 + Double(t) * 3 / 111_195 + rng.gauss() * 4 / 111_195
            let s = smoother.add(lat: lat, lon: -122.45, accuracy: 5, time: Double(t))
            let q = RoutePoint(t: Double(t), lat: s.lat, lon: s.lon)
            if let last { total += RouteMath.distance(last, q) }
            last = q
        }
        #expect(abs(total - 1797) / 1797 < 0.08)
    }
}
