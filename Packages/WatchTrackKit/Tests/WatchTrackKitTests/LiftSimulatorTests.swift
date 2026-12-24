import Foundation
import Testing
@testable import WatchTrackKit

// Whole sets as the watch feels them: setup, reps, putting the weight down and walking off, with shaking under load,
// sticking points, pauses between hard reps, weight stacks landing and sensor noise. The arm and forearm move in
// three dimensions, and what the sensors read is worked out from that, so nothing is tuned to one signal.
//
// `LIFT_REPORT=1 swift test -c release -Xswiftc -enable-testing --filter LiftSimulator` prints the score per exercise.


typealias V = SIMD3<Double>
private func dot(_ a: V, _ b: V) -> Double { (a * b).sum() }
private func cross(_ a: V, _ b: V) -> V { V(a.y*b.z-a.z*b.y, a.z*b.x-a.x*b.z, a.x*b.y-a.y*b.x) }
private func unit(_ a: V) -> V { a / dot(a, a).squareRoot() }
struct Rot { // columns = watch axes in the world
    var x: V, y: V, z: V
    func toWatch(_ v: V) -> V { V(dot(x, v), dot(y, v), dot(z, v)) }
    func turned(_ axis: V, _ angle: Double) -> Rot {
        func r(_ v: V) -> V { v * cos(angle) + cross(axis, v) * sin(angle) + axis * (dot(axis, v) * (1 - cos(angle))) }
        return Rot(x: r(x), y: r(y), z: r(z))
    }
}
struct LiftRandom { var s: UInt64
    init(_ seed: UInt64) { s = seed &* 0x9E3779B97F4A7C15 }
    mutating func u() -> Double { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53) }
    mutating func r(_ a: Double, _ b: Double) -> Double { a + (b - a) * u() }
    mutating func g() -> Double { (-2 * log(max(u(), 1e-12))).squareRoot() * cos(2 * .pi * u()) }
    mutating func dir() -> V { unit(V(g(), g(), g())) }
}
private func ease(_ u: Double) -> Double { let u = min(max(u, 0), 1); return u*u*u*(10 - 15*u + 6*u*u) }

/// A movement: the forearm turns `sweep` about `axis`, on a lever, while the wrist also slides by `slide`.
struct Move { var id: String; var forearm: V; var back: V; var axis: V; var sweep: Double; var lever: V; var slide: V = .zero; var tempo: ClosedRange<Double>; var clank = false }
/// x forward, y left, z up
private let X = V(1, 0, 0), Y = V(0, 1, 0), Z = V(0, 0, 1)
private func deg(_ d: Double) -> Double { d * .pi / 180 }
let moves: [Move] = [
    // forearm = direction of watch x (towards the hand) at the start; lever = joint → wrist at the start.
    Move(id: "barbell-curl", forearm: -Z, back: -X, axis: -Y, sweep: deg(135), lever: -Z*0.26, tempo: 1.6...2.6),
    Move(id: "hammer-curl", forearm: -Z, back: Y, axis: -Y, sweep: deg(125), lever: -Z*0.26, tempo: 1.6...2.8),
    Move(id: "tricep-pushdown", forearm: unit(X+Z*0.5), back: unit(Z-X*0.5), axis: Y, sweep: deg(105), lever: unit(X+Z*0.5)*0.26, tempo: 1.5...2.4, clank: true),
    Move(id: "overhead-extension", forearm: Z, back: -X, axis: -Y, sweep: deg(120), lever: Z*0.26, tempo: 1.8...3.2),
    Move(id: "single-arm-extension", forearm: Z, back: Y, axis: -Y, sweep: deg(115), lever: Z*0.26, tempo: 1.6...2.8),
    Move(id: "lateral-raise", forearm: -Z, back: Y, axis: X, sweep: deg(80), lever: -Z*0.58, tempo: 1.5...2.4),
    Move(id: "rear-delt-fly", forearm: X, back: Z, axis: Z, sweep: deg(85), lever: X*0.58, tempo: 1.6...2.6, clank: true), // done on the machine
    Move(id: "reverse-pec-deck", forearm: X, back: Y, axis: Z, sweep: deg(85), lever: X*0.58, tempo: 1.6...2.6, clank: true),
    Move(id: "pec-deck", forearm: Y, back: -X, axis: -Z, sweep: deg(75), lever: Y*0.58, tempo: 1.6...2.8, clank: true),
    Move(id: "cable-fly", forearm: unit(Y+Z*0.2), back: unit(-X), axis: unit(-Z+Y*0.25), sweep: deg(80), lever: Y*0.58, tempo: 1.6...2.6, clank: true),
    Move(id: "seated-cable-row", forearm: X, back: Y, axis: -Y, sweep: deg(-12), lever: X*0.05, slide: -X*0.38, tempo: 1.6...2.6, clank: true),
    Move(id: "lat-pulldown", forearm: unit(Z+X*0.2), back: -X, axis: Y, sweep: deg(22), lever: Z*0.05, slide: -Z*0.48, tempo: 1.8...2.8, clank: true),
    Move(id: "incline-dumbbell-press", forearm: Z, back: X, axis: Y, sweep: deg(12), lever: Z*0.05, slide: Z*0.36+X*0.08, tempo: 1.8...2.8),
    Move(id: "bench-press", forearm: Z, back: X, axis: Y, sweep: deg(6), lever: Z*0.02, slide: -Z*0.36, tempo: 1.8...2.8),
    Move(id: "back-squat", forearm: unit(Z+X*0.6), back: X, axis: Y, sweep: deg(10), lever: Z*0.1, slide: -Z*0.48, tempo: 2.2...3.4),
    Move(id: "romanian-deadlift", forearm: -Z, back: X, axis: Y, sweep: deg(5), lever: -Z*0.1, slide: -Z*0.45+X*0.05, tempo: 2.2...3.6),
    Move(id: "face-pull", forearm: X, back: Z, axis: -Y, sweep: deg(25), lever: X*0.1, slide: -X*0.4, tempo: 1.6...2.4, clank: true),
]

enum LiftFeel: String, CaseIterable { case easy, shaky, grinding, paused }

struct Take { var samples: [MotionSample]; var truth: [(start: Double, end: Double)]; var began: Double; var finished: Double }

/// Setup → set → put the weight down and walk off. 100 Hz, with real sensor noise.
func take(_ m: Move, reps: Int, feel: LiftFeel, seed: UInt64, sign: Double = 1, setup: Bool = true, tail: Double = 20) -> Take {
    var rng = LiftRandom(seed)
    let dt = 0.01
    var phase: [Double] = []          // s(t): 0 rest … 1 far
    var hits: [(Double, Double)] = [] // clanks (time, size)
    var truth: [(start: Double, end: Double)] = []
    var shake: [Double] = []
    var t: Double { Double(phase.count) * dt }
    func hold(_ secs: Double, _ value: Double, _ sh: Double) { for _ in 0..<Int(secs/dt) { phase.append(value); shake.append(sh) } }
    let setupTime = setup ? rng.r(3, 7) : 1.5
    hold(setupTime, 0, 0.01)
    let base = rng.r(m.tempo.lowerBound, m.tempo.upperBound)
    let began = t
    for i in 0..<reps {
        let fatigue = Double(i) / Double(max(reps - 1, 1))
        let hard = max(0, (fatigue - 0.45) / 0.55)
        var sh = 0.012
        if feel == .shaky { sh = 0.05 + 0.12 * fatigue } else if feel == .grinding { sh = 0.03 + 0.10 * hard } else if feel == .paused { sh = 0.03 + 0.05 * hard }
        sh *= rng.r(0.7, 1.3)
        let size = rng.r(0.9, 1.0) * (feel == .grinding ? 1 - 0.15 * hard : 1)
        var up = base * rng.r(0.4, 0.5), down = base * rng.r(0.5, 0.6)
        var stick = 0.0
        if feel == .grinding { up *= 1 + 0.9 * hard; stick = hard > 0.3 ? rng.r(0.4, 2.4) * hard : 0; down *= rng.r(0.8, 1.1) }
        let from = t
        let at = rng.r(0.35, 0.6)
        // Up, maybe stuck part way (creeping, with small pulses).
        if stick > 0 {
            let n1 = Int(up * 0.5 / dt); for k in 0..<n1 { phase.append(size * at * ease(Double(k)/Double(n1))); shake.append(sh) }
            let n2 = Int(stick / dt), pulses = rng.r(1.4, 2.6)
            for k in 0..<n2 { let x = Double(k)*dt; phase.append(size * (at + 0.03 * sin(2 * .pi * pulses * x) * ease(x/0.3) * ease((stick - x)/0.3))); shake.append(sh * 1.6) }
            let n3 = Int(up * 0.7 / dt); for k in 0..<n3 { phase.append(size * (at + (1-at) * ease(Double(k)/Double(n3)))); shake.append(sh) }
        } else {
            let n = Int(up/dt); for k in 0..<n { phase.append(size * ease(Double(k)/Double(n))); shake.append(sh) }
        }
        hold(rng.r(0.05, 0.35), size, sh)
        let n = Int(down/dt); for k in 0..<n { phase.append(size * (1 - ease(Double(k)/Double(n)))); shake.append(sh) }
        truth.append((from, t))
        if m.clank { hits.append((t, rng.r(0.1, 0.7))) }
        if i < reps - 1 {
            var gap = rng.r(0.1, 0.5)
            if feel == .grinding { gap += hard * rng.r(0, 1.8) }
            if feel == .paused, fatigue > 0.4 { gap = rng.r(1.5, 6.5) } // breathes, then goes again
            hold(gap, 0, sh * 0.6)
        }
    }
    let finished = t
    hold(tail, 0, 0.01)

    // World pose for each sample.
    let count = phase.count
    var rots: [Rot] = [], pos: [V] = []
    let back = unit(m.back - m.forearm * dot(m.back, m.forearm))
    var start = Rot(x: m.forearm, y: cross(back, m.forearm), z: back)
    start = start.turned(rng.dir(), rng.r(0, 0.25))       // watch fit, grip
    let axis = unit(m.axis + rng.dir() * 0.08)
    // Setup and putting the weight down: a few big unrelated moves that end/start at the rest pose.
    struct Odd { var from: Double, to: Double; var axis: V, angle: Double, slide: V }
    var odd: [Odd] = []
    if setup {
        var a = 0.4
        while a < began - 1.2 { let len = rng.r(0.8, 1.8); odd.append(Odd(from: a, to: min(a + len, began - 0.3), axis: rng.dir(), angle: rng.r(0.4, 2.0), slide: rng.dir() * rng.r(0.1, 0.5))); a += len + rng.r(0.1, 0.8) }
    }
    let rack = finished + rng.r(0.4, 1.6), rackAxis = rng.dir(), rackAngle = rng.r(0.8, 2.2), rackSlide = rng.dir() * rng.r(0.2, 0.7)
    let walkFrom = rack + rng.r(2, 6), cadence = rng.r(0.5, 0.62), swing = rng.r(0.25, 0.5)
    // Tremor: a few incommensurate sines, 4–9 Hz, along random directions.
    let tones = (0..<5).map { _ in (f: rng.r(4, 9), p: rng.r(0, 6.28), d: rng.dir()) }
    for i in 0..<count {
        let t = Double(i) * dt, s = phase[i]
        var r = start.turned(axis, m.sweep * s)
        let lever = Rot(x: m.lever, y: Y, z: Z).turned(axis, m.sweep * s).x
        var p = lever + m.slide * s
        for o in odd where t > o.from && t < o.to { let u = (t - o.from)/(o.to - o.from), b = ease(min(u, 1-u)*2); r = r.turned(o.axis, o.angle*b); p += o.slide*b }
        if t > rack { let u = ease((t - rack)/1.2); r = r.turned(rackAxis, rackAngle*u); p += rackSlide*u }
        if t > walkFrom { let x = t - walkFrom, w = Double.pi/cadence; r = r.turned(Y, swing * sin(w*x)); p += X*(0.55*swing*sin(w*x)) + Z*(0.02*sin(2*w*x)) }
        rots.append(r); pos.append(p)
    }
    var samples: [MotionSample] = []
    samples.reserveCapacity(count)
    let g = V(0,0,-1)
    for i in 0..<count {
        let t = Double(i)*dt
        let a = i > 0 && i < count-1 ? (pos[i+1] - pos[i]*2 + pos[i-1])/(dt*dt)/9.81 : .zero
        var acc = rots[i].toWatch(a)
        for tone in tones { acc += tone.d * (shake[i] * sin(2 * .pi * tone.f * t + tone.p) * 0.9) }
        for h in hits where t >= h.0 && t < h.0+0.35 { let x = t - h.0; acc += rots[i].toWatch(Z) * (h.1 * exp(-x/0.05) * cos(2 * .pi * 14 * x)) }
        if t > walkFrom { let ph = (t - walkFrom).truncatingRemainder(dividingBy: cadence); if ph < 0.08 { acc += rots[i].toWatch(Z) * (0.35 * sin(.pi*ph/0.08)) } }
        // gyro
        var w = V.zero
        if i > 0 { let q = rots[i-1], r = rots[i]
            let wx = 0.5*(cross(q.x, r.x)+cross(q.y, r.y)+cross(q.z, r.z))/dt; w = r.toWatch(wx) }
        func n(_ s: Double) -> V { V(rng.g(), rng.g(), rng.g())*s }
        samples.append(MotionSample(time: t, gravity: unit(rots[i].toWatch(g)) + n(0.004), userAcceleration: acc*sign + n(0.012), rotationRate: w + n(0.02)))
    }
    return Take(samples: samples, truth: truth, began: began, finished: finished)
}
/// No lifting at all: strolling between machines, standing about, using a phone, drinking, changing plates.
enum RestKind: String, CaseIterable { case strolling, brisk, fidgeting, phone, plates }
func rest(_ kind: RestKind, seconds: Double, seed: UInt64) -> [MotionSample] {
    var rng = LiftRandom(seed &+ 5000)
    let dt = 0.01, n = Int(seconds/dt)
    let hang = Rot(x: -Z, y: X, z: Y).turned(rng.dir(), rng.r(0, 0.3))
    let cadence = kind == .strolling ? rng.r(0.58, 0.75) : rng.r(0.48, 0.56), swing = kind == .strolling ? rng.r(0.12, 0.35) : rng.r(0.3, 0.6)
    struct Odd { var from: Double, len: Double, axis: V, angle: Double, slide: V, stay: Double }
    var odd: [Odd] = []; var a = rng.r(0.5, 2)
    while a < seconds {
        switch kind {
        case .strolling, .brisk: a = seconds
        case .fidgeting: let l = rng.r(0.6, 2); odd.append(Odd(from: a, len: l, axis: rng.dir(), angle: rng.r(0.2, 1.2), slide: rng.dir()*rng.r(0.05, 0.25), stay: rng.r(0, 1))); a += l*2 + rng.r(0.5, 5)
        case .phone: let l = rng.r(0.8, 1.4); odd.append(Odd(from: a, len: l, axis: -Y, angle: rng.r(1.4, 2.0), slide: Z*0.2, stay: rng.r(2, 9))); a += l*2 + rng.r(3, 9)
        case .plates: let l = rng.r(0.7, 1.5); odd.append(Odd(from: a, len: l, axis: rng.dir(), angle: rng.r(0.5, 1.8), slide: rng.dir()*rng.r(0.3, 0.8), stay: rng.r(0.2, 1.5))); a += l*2 + rng.r(0.3, 3)
        }
    }
    var R: [Rot] = [], P: [V] = []
    for i in 0..<n {
        let t = Double(i)*dt; var r = hang, p = V.zero
        if kind == .strolling || kind == .brisk { let w = Double.pi/cadence; r = r.turned(Y, swing*sin(w*t)); p = X*(0.55*swing*sin(w*t)) + Z*(0.02*sin(2*w*t)); r = r.turned(Z, 0.08*sin(w*t)) }
        for o in odd where t > o.from && t < o.from + o.len*2 + o.stay {
            let x = t - o.from, b = x < o.len ? ease(x/o.len) : x < o.len + o.stay ? 1 : 1 - ease((x - o.len - o.stay)/o.len)
            r = r.turned(o.axis, o.angle*b); p += o.slide*b }
        R.append(r); P.append(p)
    }
    let sign: Double = seed % 2 == 0 ? 1 : -1
    return (0..<n).map { i in
        let t = Double(i)*dt
        var acc = i > 0 && i < n-1 ? R[i].toWatch((P[i+1]-P[i]*2+P[i-1])/(dt*dt)/9.81) : .zero
        if kind == .strolling || kind == .brisk { let ph = t.truncatingRemainder(dividingBy: cadence); if ph < 0.08 { acc += R[i].toWatch(Z)*((kind == .brisk ? 0.4 : 0.22)*rng.r(0.85, 1.15)*sin(.pi*ph/0.08)) } }
        var w = V.zero
        if i > 0 { let q = R[i-1], r = R[i]; w = r.toWatch(0.5*(cross(q.x,r.x)+cross(q.y,r.y)+cross(q.z,r.z))/dt) }
        func N(_ s: Double) -> V { V(rng.g(), rng.g(), rng.g())*s }
        return MotionSample(time: t, gravity: unit(R[i].toWatch(V(0,0,-1))) + N(0.004), userAcceleration: acc*sign + N(0.012), rotationRate: w + N(0.02))
    }
}

/// What the lifter sees when the set closes. The set is started by hand just before the first rep.
private func play(_ take: Take, _ id: String) -> (counted: Int, closed: Double?) {
    let d = RepDetector(configuration: .tuned(for: ExerciseCatalog.definition(for: id)!))
    var told = false, closed: Double?, count = 0
    for s in take.samples {
        if !told, s.time >= take.began - 0.8 { told = true; d.begin(at: s.time) }
        for event in d.process(s) {
            if case .setEnded = event, told, closed == nil { closed = s.time; count = d.repCount }
            if case .setResumed = event { closed = nil }
        }
    }
    return (closed == nil ? d.repCount : count, closed)
}

@Suite struct LiftSimulatorTests {
    struct Score { var sets = 0, exact = 0, near = 0, early = 0, missed = 0; var wait: [Double] = [] }

    private static func score(_ move: Move, _ feel: LiftFeel, sets: Int) -> Score {
        var score = Score()
        for k in 0..<sets {
            var rng = LiftRandom(UInt64(k) &* 977 &+ 13)
            let reps = 5 + Int(rng.u() * 9)
            let t = take(move, reps: reps, feel: feel, seed: UInt64(k + 1), sign: k % 2 == 0 ? 1 : -1)
            let result = play(t, move.id), off = result.counted - reps
            score.sets += 1
            score.exact += off == 0 ? 1 : 0
            score.near += abs(off) <= 1 ? 1 : 0
            score.missed += off
            if let closed = result.closed { if closed < t.finished - 0.2 { score.early += 1 } else { score.wait.append(closed - t.finished) } }
        }
        return score
    }

    /// Shaking, sticking and pausing used to be taken for walking or for the end of the set: only about a third of hard
    /// sets came within a rep, and two thirds ended early.
    @Test(arguments: LiftFeel.allCases) func setsCount(feel: LiftFeel) {
        let report = ProcessInfo.processInfo.environment["LIFT_REPORT"] != nil
        let sets = report ? 24 : 3
        var all = Score()
        for move in moves {
            let s = Self.score(move, feel, sets: sets)
            all.sets += s.sets; all.exact += s.exact; all.near += s.near; all.early += s.early; all.wait += s.wait
            if report {
                print(String(format: "REPORT %@ %@ exact %d%% within one %d%% ended early %d%% average off %+.1f", feel.rawValue, move.id,
                             s.exact * 100 / sets, s.near * 100 / sets, s.early * 100 / sets, Double(s.missed) / Double(sets)))
            }
        }
        all.wait.sort()
        if report {
            print(String(format: "REPORT %@ ALL exact %d%% within one %d%% ended early %d%%, closes after %.1f s (half) %.1f s (nine in ten)", feel.rawValue,
                         all.exact * 100 / all.sets, all.near * 100 / all.sets, all.early * 100 / all.sets,
                         all.wait[all.wait.count / 2], all.wait[all.wait.count * 9 / 10]))
        }
        let expected = [LiftFeel.easy: 0.92, .shaky: 0.9, .grinding: 0.8, .paused: 0.75][feel]!
        #expect(Double(all.near) / Double(all.sets) >= expected)
        #expect(Double(all.early) / Double(all.sets) <= 0.15)
    }

    /// Between sets, three alike reps in a row open one hands-free. Without the step counter the watch also has.
    @Test(arguments: RestKind.allCases) func restingRarelyStartsASet(kind: RestKind) {
        let report = ProcessInfo.processInfo.environment["LIFT_REPORT"] != nil
        let seeds = report ? 24 : 4
        let ids = ["barbell-curl", "tricep-pushdown", "lateral-raise", "rear-delt-fly", "pec-deck", "seated-cable-row", "lat-pulldown",
                   "bench-press", "back-squat"]
        var found = 0
        for k in 0..<seeds {
            let samples = rest(kind, seconds: 60, seed: UInt64(k + 1))
            for id in ids {
                let c = RepDetector.Configuration.tuned(for: ExerciseCatalog.definition(for: id)!)
                var d = RepDetector(configuration: c), gate = SetStartGate()
                for s in samples {
                    for event in d.process(s) {
                        switch event {
                        case .rep(let r):
                            guard gate.add(.init(start: r.start, end: r.end, amplitude: r.amplitude)) else { continue }
                            found += 1
                            d = RepDetector(configuration: c); gate.reset()
                        case .setEnded: d = RepDetector(configuration: c); gate.reset()
                        default: break
                        }
                    }
                }
            }
        }
        let perMinute = Double(found) / Double(seeds * ids.count)
        if report { print(String(format: "REPORT resting %@: %.2f false starts a minute", kind.rawValue, perMinute)) }
        #expect(perMinute <= (kind == .strolling ? 1.6 : 0.6))
    }
}
