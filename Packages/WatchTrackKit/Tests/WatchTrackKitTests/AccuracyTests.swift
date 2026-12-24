import Foundation
import Testing
@testable import WatchTrackKit

@Suite struct DetectorTimingTests {
    /// 100 Hz with random timing jitter and a few dropped samples should count the same as clean 50 Hz.
    @Test func jitteredHighRateCountsTheSame() {
        var synth = Synth()
        synth.rate = 100
        synth.noise = 0.03
        synth.restAfter = 12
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

/// Patterns from a real gym session: setup movements, walking between sets, slow hinges.
@Suite struct GymScenarioTests {
    static func setupTwist(_ u: Double?) -> (gravity: SIMD3<Double>, accel: SIMD3<Double>) {
        let angle = Synth.position(u) * 1.5   // gripping the bar, ducking under it
        return (SIMD3(-cos(angle), 0.05, -sin(angle)), .zero)
    }

    /// Squat with the bar on the back: wrist drops 50 cm and the torso leans a little.
    static func squat(_ u: Double?) -> (gravity: SIMD3<Double>, accel: SIMD3<Double>) {
        let lean = Synth.position(u) * 0.12
        let g = SIMD3(-sin(lean), 0.0, -cos(lean))
        guard let u else { return (g, .zero) }
        let w = 2 * Double.pi / 2.5
        return (g, g * (0.5 * w * w / 2 * cos(2 * .pi * u) / 9.81))  // down first: acceleration along gravity
    }

    @Test func unrackingDoesNotStopSquatsAtTwo() {
        var a = Synth(); a.rate = 100; a.restAfter = 1.5
        let setup = a.samples(durations: [1.4, 1.4], pause: 0.6, shape: Self.setupTwist)
        var b = Synth(restBefore: 0.5, restAfter: 14); b.rate = 100; b.rng = SplitMix(seed: 21)
        let squats = b.samples(durations: Array(repeating: 2.5, count: 8), pause: 0.6, shape: Self.squat)
        let offset = (setup.last?.time ?? 0) + 0.01
        let (detector, events) = run(setup + squats.map { MotionSample(time: $0.time + offset, gravity: $0.gravity, userAcceleration: $0.userAcceleration) },
                                     config: .tuned(for: .wholeBody))
        let ends = events.compactMap { if case .setEnded(let t) = $0 { t } else { nil } }
        #expect(ends.count == 1)
        #expect((ends.first ?? 0) > offset + 15)  // not before the squats were done
        #expect(detector.repCount == 8 || detector.repCount == 10)
        detector.discardReps(before: offset)
        #expect(detector.repCount == 8)
    }

    @Test func walkingIsNotReps() {
        var rng = SplitMix(seed: 4)
        var samples: [MotionSample] = []
        for i in 0..<(30 * 100) {
            let t = Double(i) / 100
            let swing = 0.45 * sin(2 * .pi * t / 1.1)            // arm swing, one per two steps
            let g = SIMD3(-cos(swing), 0.05, -sin(swing))
            let phase = t.truncatingRemainder(dividingBy: 0.55)
            let jolt = phase < 0.04 ? -0.3 : 0                   // heel strike, upwards jolt (against gravity)
            let a = g * jolt + SIMD3(rng.gauss(), rng.gauss(), rng.gauss()) * 0.02
            samples.append(MotionSample(time: t, gravity: g, userAcceleration: a))
        }
        for pattern in [MotionPattern.elbowHinge, .wholeBody, .linearPush] {
            let (detector, events) = run(samples, config: .tuned(for: pattern))
            #expect(detector.repCount == 0, "\(pattern)")
            #expect(!events.contains { if case .rep = $0 { true } else { false } }, "\(pattern)")
        }
    }

    @Test func slowRomanianDeadliftsCount() {
        var synth = Synth(); synth.rate = 100; synth.restAfter = 10
        let rdl: (Double?) -> (gravity: SIMD3<Double>, accel: SIMD3<Double>) = { u in
            guard let u else { return (SIMD3(0, 0, -1), .zero) }
            let w = 2 * Double.pi / 4.5
            return (SIMD3(0, 0, -1), SIMD3(0, 0, -1) * (0.45 * w * w / 2 * cos(2 * .pi * u) / 9.81))
        }
        let (detector, _) = run(synth.samples(durations: Array(repeating: 4.5, count: 8), pause: 0.8, shape: rdl),
                                config: .tuned(for: .wholeBody))
        #expect(detector.repCount == 8)
    }

    @Test func loneMovementIsForgotten() {
        var a = Synth(); a.restAfter = 8
        let lone = a.samples(durations: [1.5], shape: Self.setupTwist)
        var b = Synth(restBefore: 0.5); b.rng = SplitMix(seed: 2)
        let curls = b.samples(durations: Array(repeating: 1.8, count: 6), shape: Synth.curl)
        let offset = (lone.last?.time ?? 0) + 0.02
        let (detector, events) = run(lone + curls.map { MotionSample(time: $0.time + offset, gravity: $0.gravity, userAcceleration: $0.userAcceleration) },
                                     config: .tuned(for: .elbowHinge))
        #expect(detector.repCount == 6)
        // The lone movement is reported live (it could have been a first rep) but isn't kept.
        #expect(events.filter { if case .rep(let r) = $0 { r.start > offset } else { false } }.count == 6)
    }

    @Test func gateNeedsThreeAlikeReps() {
        var gate = SetStartGate()
        #expect(!add(&gate, .init(start: 0, end: 1.5, amplitude: 1.4)))   // grip
        #expect(!add(&gate, .init(start: 2, end: 3.4, amplitude: 1.3)))   // unrack
        #expect(!add(&gate, .init(start: 6, end: 8.5, amplitude: 0.5)))   // first squat: different, run restarts
        #expect(!add(&gate, .init(start: 9, end: 11.4, amplitude: 0.52)))
        #expect(add(&gate, .init(start: 12, end: 14.6, amplitude: 0.48)))
        #expect(gate.run.first?.start == 6)
        gate.reset()
        #expect(!add(&gate, .init(start: 0, end: 1, amplitude: 0.5)))
        #expect(!add(&gate, .init(start: 9, end: 10, amplitude: 0.5)))    // long gap
        #expect(gate.run.count == 1)
    }
}

private func add(_ gate: inout SetStartGate, _ rep: SetStartGate.Rep) -> Bool { gate.add(rep) }

@Suite struct WeightStepTests {
    func step(_ id: String, _ unit: WeightUnit = .kg) -> Double { WeightSteps.step(for: ExerciseCatalog.definition(for: id), unit: unit) }

    @Test func stepsMatchTheGym() {
        #expect(step("back-squat") == 5)            // 2.5 kg plate each side
        #expect(step("romanian-deadlift") == 5)
        #expect(step("leg-extension") == 5)
        #expect(step("leg-press") == 5)
        #expect(step("lat-pulldown") == 5)
        #expect(step("cable-fly") == 5)
        #expect(step("pec-deck") == 5)
        #expect(step("seated-calf-raise") == 2.5)   // one peg
        #expect(step("cable-crunch") == 2.5)        // abs
        #expect(step("dumbbell-curl") == 2.5)       // 2.5, 5, 7.5 … rack
        #expect(step("back-squat", .lb) == 10)
        #expect(step("dumbbell-curl", .lb) == 5)
    }

    @Test func suggestionsAreLoadsYouCanMake() {
        // Comfortable last time → one real step up, not 2.5 kg on a barbell.
        let easy = [(weight: 60.0, reps: 10, grind: Optional(30.0))]
        #expect(LoadAdvisor.suggestedWeight(currentSets: [], previousSets: easy, unit: .kg, step: 5) == 65)
        #expect(LoadAdvisor.suggestedWeight(currentSets: [], previousSets: [(weight: 12.5, reps: 10, grind: Optional(30.0))],
                                            unit: .kg, step: 2.5) == 15)
        // A grind drops one step; odd old weights snap to the nearest real load.
        #expect(LoadAdvisor.suggestedWeight(currentSets: [(weight: 60, reps: 6, grind: Optional(90.0))], previousSets: [],
                                            unit: .kg, step: 5) == 55)
        #expect(LoadAdvisor.suggestedWeight(currentSets: [(weight: 61.25, reps: 8, grind: nil)], previousSets: [],
                                            unit: .kg, step: 5) == 60)
    }
}

/// Flys and seated rows barely change the gravity the watch feels, so they need the gyroscope and horizontal travel.
@Suite struct HorizontalMovementTests {
    /// Still → reps → still at 100 Hz, with sensor noise on every channel. `shape` gets the fraction through the
    /// current rep and the rep's length, and returns (gravity, user acceleration in g, rotation rate in rad/s).
    static func samples(reps: Int, duration: Double, pause: Double = 0.4, restBefore: Double = 3, restAfter: Double = 12,
                        seed: UInt64 = 5,
                        shape: (Double?, Double) -> (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>)) -> [MotionSample] {
        var rng = SplitMix(seed: seed)
        var out: [MotionSample] = []
        var t = 0.0
        func emit(_ u: Double?) {
            let (g, a, w) = shape(u, duration)
            func n(_ s: Double) -> SIMD3<Double> { SIMD3(rng.gauss(), rng.gauss(), rng.gauss()) * s }
            out.append(MotionSample(time: t, gravity: g + n(0.01), userAcceleration: a + n(0.02), rotationRate: w + n(0.02)))
            t += 0.01
        }
        for _ in 0..<Int(restBefore * 100) { emit(nil) }
        for _ in 0..<reps {
            let n = Int(duration * 100)
            for i in 0..<n { emit(Double(i) / Double(n)) }
            for _ in 0..<Int(pause * 100) { emit(nil) }
        }
        for _ in 0..<Int(restAfter * 100) { emit(nil) }
        return out
    }

    /// The watch sits at an odd angle on the wrist; gravity stays put in its frame during a fly.
    static let down = SIMD3<Double>(0.35, -0.25, -0.9) / (0.35 * 0.35 + 0.25 * 0.25 + 0.81).squareRoot()
    static let across: SIMD3<Double> = {
        let v = SIMD3<Double>(1, 0, 0) - down * down.x
        return v / (v * v).sum().squareRoot()
    }()
    static let radial = SIMD3(down.y * across.z - down.z * across.y, down.z * across.x - down.x * across.z,
                              down.x * across.y - down.y * across.x)

    /// Fly: the hand swings `sweep` radians around the shoulder on a 0.55 m arm, out and back.
    static func fly(sweep: Double) -> (Double?, Double) -> (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>) {
        { u, T in
            guard let u else { return (down, .zero, .zero) }
            let w = 2 * Double.pi / T
            let rate = sweep / 2 * w * sin(w * u * T)          // θ'
            let accel = sweep / 2 * w * w * cos(w * u * T)     // θ''
            let a = (across * (0.55 * accel) - radial * (0.55 * rate * rate)) / 9.81
            return (down, a, down * rate)
        }
    }

    /// Row: the wrist slides `distance` metres towards the body and back, forearm level.
    static func row(distance: Double) -> (Double?, Double) -> (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>) {
        { u, T in
            guard let u else { return (down, .zero, .zero) }
            let w = 2 * Double.pi / T
            return (down, across * (distance / 2 * w * w * cos(w * u * T) / 9.81), .zero)
        }
    }

    @Test func cableFlysCount() {
        for (sweep, duration) in [(1.2, 2.2), (0.8, 1.8), (1.4, 3.2)] {
            let samples = Self.samples(reps: 10, duration: duration, shape: Self.fly(sweep: sweep))
            let (detector, events) = run(samples, config: .tuned(for: .horizontalArc))
            #expect(detector.repCount == 10, "sweep \(sweep) over \(duration)s")
            #expect(events.contains { if case .setEnded = $0 { true } else { false } })
        }
    }

    /// A rear delt fly logged as the dumbbell one but done on the machine: tilt and travel see nothing, so the turning
    /// signal takes over.
    @Test func machineFlyCountsUnderTheDumbbellName() {
        let samples = Self.samples(reps: 10, duration: 2.2, shape: Self.fly(sweep: 1.4))
        let (detector, _) = run(samples, config: .tuned(for: ExerciseCatalog.definition(for: "rear-delt-fly")!))
        #expect(detector.repCount == 10)
    }

    @Test func seatedRowsCount() {
        for (distance, duration) in [(0.4, 2.2), (0.28, 1.8), (0.45, 3.0)] {
            let samples = Self.samples(reps: 10, duration: duration, shape: Self.row(distance: distance))
            let (detector, _) = run(samples, config: .tuned(for: .horizontalPull))
            #expect(detector.repCount == 10, "\(distance) m over \(duration)s")
        }
    }

    /// First rep from a standstill counts too (the set screen shows it from rep 1).
    @Test func firstFlyCounts() {
        let samples = Self.samples(reps: 3, duration: 2.0, restAfter: 0.5, shape: Self.fly(sweep: 1.1))
        let (detector, _) = run(samples, config: .tuned(for: .horizontalArc))
        #expect(detector.repCount == 3)
    }

    @Test func shrugsCount() {
        let shrug: (Double?, Double) -> (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>) = { u, T in
            guard let u else { return (SIMD3(0, 0, -1), .zero, .zero) }
            let w = 2 * Double.pi / T
            return (SIMD3(0, 0, -1), SIMD3(0, 0, 0.07 / 2 * w * w * cos(w * u * T) / 9.81), .zero)
        }
        let samples = Self.samples(reps: 12, duration: 1.5, pause: 0.3, shape: shrug)
        let exercise = ExerciseCatalog.definition(for: "shrug")!
        let (detector, _) = run(samples, config: .tuned(for: exercise))
        #expect(detector.repCount == 12)
    }

    @Test func stillnessIsNotReps() {
        let samples = Self.samples(reps: 0, duration: 1, restBefore: 30, restAfter: 0) { _, _ in (Self.down, .zero, .zero) }
        for pattern in [MotionPattern.horizontalArc, .horizontalPull] {
            #expect(run(samples, config: .tuned(for: pattern)).0.repCount == 0, "\(pattern)")
        }
    }

    /// Walking with the arm swinging: the gyroscope and horizontal travel both move, but heel strikes give it away.
    @Test func walkingIsNotFlysOrRows() {
        var rng = SplitMix(seed: 9)
        var samples: [MotionSample] = []
        for i in 0..<(30 * 100) {
            let t = Double(i) / 100
            let w = 2 * Double.pi / 1.1
            let swing = 0.45 * sin(w * t)
            let g = SIMD3(-cos(swing), 0.05, -sin(swing))
            let tangent = SIMD3(sin(swing), 0, -cos(swing))
            let phase = t.truncatingRemainder(dividingBy: 0.55)
            let jolt = phase < 0.04 ? -0.3 : 0
            let a = g * jolt + tangent * (0.6 * -0.45 * w * w * sin(w * t) / 9.81) + SIMD3(rng.gauss(), rng.gauss(), rng.gauss()) * 0.02
            // Swing about y, plus the body turning a little with each stride.
            let rotation = SIMD3(0, 0.45 * w * cos(w * t), 0) + g * (0.25 * cos(w * t))
            samples.append(MotionSample(time: t, gravity: g, userAcceleration: a, rotationRate: rotation))
        }
        for pattern in [MotionPattern.horizontalArc, .horizontalPull] {
            let (detector, _) = run(samples, config: .tuned(for: pattern))
            #expect(detector.repCount == 0, "\(pattern)")
        }
    }
}
