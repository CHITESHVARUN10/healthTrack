import Foundation
import SwiftData
import Testing
@testable import WatchTrackKit

struct RotationTests {
    let arms = RotationDay(id: UUID(), index: 0, title: "Arms")
    let chest = RotationDay(id: UUID(), index: 1, title: "Chest & back")
    let legs = RotationDay(id: UUID(), index: 2, title: "Legs & abs")
    var days: [RotationDay] { [arms, chest, legs] }
    let cal = Calendar(identifier: .gregorian)

    func date(_ day: Int, _ hour: Int = 18) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    func done(_ day: RotationDay, on d: Int, oneOff: Bool = false) -> RotationHistoryItem {
        RotationHistoryItem(dayID: day.id, dayIndex: day.index, title: day.title, startedAt: date(d), countsInRotation: !oneOff)
    }

    @Test func plainRotationCycles() {
        let next = SplitScheduler.nextDay(days: days, plan: .init(), cycles: true, history: [done(arms, on: 14), done(chest, on: 15)],
                                          now: date(16), calendar: cal)
        #expect(next == legs)
        let wrap = SplitScheduler.nextDay(days: days, plan: .init(), cycles: true, history: [done(legs, on: 16)], now: date(17), calendar: cal)
        #expect(wrap == arms)
    }

    @Test func justOnceSwapLeavesRotationAlone() {
        // Rotation says Arms; today is swapped to Legs just this once.
        let plan = RotationPlan(swap: .init(date: cal.startOfDay(for: date(18)), dayID: legs.id, justOnce: true))
        let history = [done(legs, on: 17)]
        #expect(SplitScheduler.nextDay(days: days, plan: plan, cycles: true, history: history, now: date(18, 7), calendar: cal) == legs)
        // After the legs session is finished, the rotation is untouched: still Arms.
        let after = history + [done(legs, on: 18, oneOff: true)]
        #expect(SplitScheduler.nextDay(days: days, plan: plan, cycles: true, history: after, now: date(18, 20), calendar: cal) == arms)
        // And the swap doesn't leak into tomorrow.
        #expect(SplitScheduler.nextDay(days: days, plan: plan, cycles: true, history: after, now: date(19), calendar: cal) == arms)
    }

    @Test func continuingSwapMovesRotation() {
        let plan = RotationPlan(swap: .init(date: cal.startOfDay(for: date(18)), dayID: legs.id, justOnce: false))
        let history = [done(arms, on: 17), done(legs, on: 18)]
        #expect(SplitScheduler.nextDay(days: days, plan: plan, cycles: true, history: history, now: date(19), calendar: cal) == arms)
    }

    @Test func restartFromMondayUsesNewOrder() {
        // From Monday 21 Dec: Legs, Chest & back, Arms.
        let plan = RotationPlan(restart: .init(from: cal.startOfDay(for: date(21)), order: [legs.id, chest.id, arms.id]))
        let history = [done(arms, on: 18), done(chest, on: 19)]
        // Before Monday the old order still runs.
        #expect(SplitScheduler.nextDay(days: days, plan: plan, cycles: true, history: history, now: date(20), calendar: cal) == legs)
        // Monday starts the new order from its first day, whatever happened before.
        #expect(SplitScheduler.nextDay(days: days, plan: plan, cycles: true, history: history, now: date(21, 6), calendar: cal) == legs)
        let monday = history + [done(legs, on: 21)]
        #expect(SplitScheduler.nextDay(days: days, plan: plan, cycles: true, history: monday, now: date(22), calendar: cal) == chest)
        let tuesday = monday + [done(chest, on: 22)]
        #expect(SplitScheduler.nextDay(days: days, plan: plan, cycles: true, history: tuesday, now: date(23), calendar: cal) == arms)
        let wednesday = tuesday + [done(arms, on: 23)]
        #expect(SplitScheduler.nextDay(days: days, plan: plan, cycles: true, history: wednesday, now: date(24), calendar: cal) == legs)
    }

    @Test func oldSessionsResolveByIndex() {
        let legacy = RotationHistoryItem(dayID: nil, dayIndex: 1, title: "Chest & back", startedAt: date(17))
        #expect(SplitScheduler.nextDay(days: days, plan: .init(), cycles: true, history: [legacy], now: date(18), calendar: cal) == legs)
    }

    @Test func nextMonday() {
        let friday = date(18)
        let monday = SplitScheduler.next(weekday: 2, after: friday, calendar: cal)
        #expect(cal.component(.weekday, from: monday) == 2)
        #expect(cal.component(.day, from: monday) == 21)
    }

    @Test func planSurvivesSync() throws {
        let plan = RotationPlan(swap: .init(date: date(18), dayID: legs.id, justOnce: true),
                                restart: .init(from: date(21), order: [legs.id, chest.id, arms.id]))
        let record = SplitRecord(id: UUID(), name: "Bro", kind: .broSplit, cycles: true, isActive: true, createdAt: .now,
                                 updatedAt: .now, days: [], plan: plan)
        let decoded = try JSONDecoder().decode(SplitRecord.self, from: JSONEncoder().encode(record))
        #expect(decoded.plan == plan)
    }
}

struct TapeTests {
    @Test func everySiteHasAGuideAndPairsMirror() {
        for site in BodySite.allCases {
            #expect(!site.part.guide.steps.isEmpty)
            if let mirror = site.mirror { #expect(mirror.mirror == site && mirror.part == site.part) }
        }
        #expect(Set(BodySite.guidedOrder) == Set(BodySite.allCases))
    }

    @Test func changesAndAsymmetry() {
        let d1 = Date(timeIntervalSince1970: 1_700_000_000), d2 = d1.addingTimeInterval(30 * 86_400)
        let a: [BodySite: Double] = [.upperArmLeft: 38.0, .upperArmRight: 38.6, .waist: 84]
        let b: [BodySite: Double] = [.upperArmLeft: 39.1, .upperArmRight: 39.4, .waist: 82.5]
        let checkIns = [(UUID(), d1, a), (UUID(), d2, b)].map { (id: $0.0, date: $0.1, readings: $0.2) }
        let arm = TapeMath.change(site: .upperArmLeft, series: TapeMath.series(.upperArmLeft, checkIns: checkIns), since: nil)
        #expect(abs((arm?.delta ?? 0) - 1.1) < 0.0001)
        #expect(arm?.isImprovement == true)
        let waist = TapeMath.change(site: .waist, series: TapeMath.series(.waist, checkIns: checkIns), since: nil)
        #expect(waist?.isImprovement == true)
        #expect(abs((TapeMath.asymmetry(.upperArm, checkIns: [a, b]) ?? 0) - (-0.3)) < 0.0001)
    }

    @Test func weighInWaistMergesWithoutDuplicates() {
        let d = Date(timeIntervalSince1970: 1_700_000_000)
        let series = TapeMath.series(.waist, checkIns: [(UUID(), d, [.waist: 83])], weighInWaists: [(d, 85), (d.addingTimeInterval(-7 * 86_400), 86)])
        #expect(series.map(\.cm) == [86, 83])
    }

    @MainActor @Test func tapeSyncRoundTrip() throws {
        let source = try WatchTrackSchema.makeContainer(inMemory: true)
        let target = try WatchTrackSchema.makeContainer(inMemory: true)
        let (_, item) = TapeLog(context: source.mainContext).log([.chest: 40, .calfLeft: 15], unit: .inch)
        let data = try JSONEncoder().encode(item)
        try SyncApplier(context: target.mainContext).apply(JSONDecoder().decode(SyncItem.self, from: data))
        let copy = try #require(TapeLog(context: target.mainContext).latest())
        #expect(abs((copy.readings[.chest] ?? 0) - 101.6) < 0.0001)
        #expect(copy.readings.count == 2)
    }
}

private func add(_ r: inout RouteRecorder, lat: Double, lon: Double, altitude: Double?, speed: Double,
                 horizontalAccuracy: Double, at date: Date) -> Bool {
    r.add(lat: lat, lon: lon, altitude: altitude, speed: speed, horizontalAccuracy: horizontalAccuracy, at: date)
}

struct RouteTests {
    /// A straight line north from a point, one fix a second at the given speeds.
    func line(speeds: [Double], start: Double = 0) -> [RoutePoint] {
        var lat = 37.77, t = start
        var points = [RoutePoint(t: t, lat: lat, lon: -122.45, speed: speeds.first)]
        for s in speeds {
            t += 1
            lat += s / 111_195
            points.append(RoutePoint(t: t, lat: lat, lon: -122.45, speed: s))
        }
        return points
    }

    @Test func distanceSplitsAndSegments() {
        let route = RouteAnalysis(line(speeds: Array(repeating: 2.5, count: 400) + Array(repeating: 5, count: 400)))
        #expect(abs(route.distance - 3000) < 15)
        let splits = route.splits()
        #expect(splits.count == 3)
        #expect(abs(splits[0].pace - 400) < 5)   // 1 km at 2.5 m/s
        #expect(abs(splits[2].pace - 200) < 5)   // 1 km at 5 m/s
        let segments = route.segments(bands: 5)
        #expect(segments.first?.band == 0)
        #expect(segments.last?.band == 4)
        #expect(segments.first?.range.lowerBound == 0)
        #expect(segments.last?.range.upperBound == route.points.count - 1)
    }

    @Test func pausesBreakTheLineAndHoldTheReplay() {
        let first = line(speeds: Array(repeating: 3, count: 60))
        let second = line(speeds: Array(repeating: 3, count: 60), start: 200).map {
            RoutePoint(t: $0.t, lat: $0.lat + 0.002, lon: $0.lon, speed: $0.speed)
        }
        let route = RouteAnalysis(first + second)
        #expect(route.breaks == [61])
        #expect(abs(route.movingTime - 120) < 0.001)
        #expect(!route.segments().contains { $0.range.contains(60) && $0.range.contains(61) })
        let held = route.sample(at: 120)
        #expect(held?.lat == first.last?.lat)
        #expect(held?.speed == 0)
        // Heading north along the line.
        let moving = route.sample(at: 30)
        #expect(abs((moving?.heading ?? 90) - 0) < 1 || abs((moving?.heading ?? 90) - 360) < 1)
    }

    @Test func walkingPaceKeepsItsRoute() {
        // An hour's walk at 1.3 m/s with a three-minute stop: every stretch is kept and the stop doesn't break the line.
        let start = Date.now
        var recorder = RouteRecorder(startedAt: start)
        var metres = 0.0
        for second in 0..<3600 {
            let standing = (1200..<1380).contains(second)
            if !standing { metres += 1.3 }
            recorder.add(lat: 13.0 + metres / 111_195, lon: 80, altitude: 10, verticalAccuracy: 3, speed: standing ? 0 : 1.3,
                         horizontalAccuracy: 6, at: start.addingTimeInterval(Double(second)))
        }
        let analysis = RouteAnalysis(recorder.points)
        #expect(abs(analysis.distance - metres) < 10)
        #expect(analysis.breaks.isEmpty)
        #expect(!analysis.segments().isEmpty)
        #expect(analysis.splits().count == 5)
    }

    @Test func outlineFitsASquareNorthUp() {
        // 300 m north, then 100 m east.
        let north = 10.0 / 111_195, east = north / cos(13 * Double.pi / 180)
        var points: [RoutePoint] = []
        for i in 0...30 { points.append(RoutePoint(t: Double(i), lat: 13 + Double(i) * north, lon: 80)) }
        for i in 1...10 { points.append(RoutePoint(t: Double(30 + i), lat: 13 + 30 * north, lon: 80 + Double(i) * east)) }
        let shape = RouteMath.outline(points)
        #expect(shape.allSatisfy { (-0.001...1.001).contains($0.x) && (-0.001...1.001).contains($0.y) })
        #expect(abs(shape[0].y - 1) < 0.01 && abs(shape.last!.y) < 0.01) // north is up
        #expect(abs((shape.last!.x - shape[0].x) - 1.0 / 3) < 0.02)      // proportions kept
        #expect(RouteMath.outline([RoutePoint(t: 0, lat: 13, lon: 80), RoutePoint(t: 5, lat: 13.00001, lon: 80)]).isEmpty)
    }

    @MainActor @Test func longWalksFitInOneMessage() throws {
        // Two and a half hours with realistic GPS wobble, the longest route that syncs.
        var random = SystemRandomNumberGenerator()
        func wobble(_ size: Double) -> Double { Double.random(in: -size...size, using: &random) }
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let walk = CardioSession(mode: .walk, startedAt: start, endedAt: start.addingTimeInterval(9000), distanceMeters: 11_700, source: .watch)
        walk.route = (0..<2500).map { i in
            RoutePoint(t: Double(i) * 3.6, lat: ((13 + Double(i) * 4.2e-5 + wobble(2e-5)) * 1e6).rounded() / 1e6,
                       lon: ((80 + wobble(3e-5)) * 1e6).rounded() / 1e6, alt: (wobble(200)).rounded() / 10, speed: (130 + wobble(40)).rounded() / 100)
        }
        let item = SyncItem.cardio(walk.record)
        #expect(try JSONEncoder().encode([item]).count > 150_000)
        let messages = SyncPayload.pack([item, item, item])
        #expect(messages.allSatisfy { $0.count <= SyncPayload.limit })
        let received = messages.compactMap(SyncPayload.unpack).flatMap { $0 }
        #expect(received.count == 3)
        guard case .cardio(let record) = received[0] else { Issue.record("not a walk"); return }
        #expect(record.route?.count ?? 0 >= 1250)
        #expect(record.route?.last == walk.record.route?.last)

        // A normal hour goes across untouched, in one message.
        walk.route = Array(walk.route.prefix(1200))
        let hour = SyncPayload.pack([.cardio(walk.record)])
        #expect(hour.count == 1)
        #expect(SyncPayload.unpack(hour[0]) == [.cardio(walk.record)])
    }

    @Test func recorderThinsAndRejectsGlitches() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var recorder = RouteRecorder(startedAt: start)
        #expect(add(&recorder, lat: 37.77, lon: -122.45, altitude: 10, speed: 3, horizontalAccuracy: 5, at: start))
        // One second later: too soon.
        #expect(!add(&recorder, lat: 37.77003, lon: -122.45, altitude: 10, speed: 3, horizontalAccuracy: 5, at: start.addingTimeInterval(1)))
        // Poor accuracy.
        #expect(!add(&recorder, lat: 37.7701, lon: -122.45, altitude: 10, speed: 3, horizontalAccuracy: 80, at: start.addingTimeInterval(3)))
        // A 1 km jump in 3 s.
        #expect(!add(&recorder, lat: 37.78, lon: -122.45, altitude: 10, speed: 3, horizontalAccuracy: 5, at: start.addingTimeInterval(3)))
        #expect(add(&recorder, lat: 37.77008, lon: -122.45, altitude: 10, speed: 3, horizontalAccuracy: 5, at: start.addingTimeInterval(3)))
        #expect(recorder.points.count == 2)
    }

    @MainActor @Test func routeSurvivesSync() throws {
        let source = try WatchTrackSchema.makeContainer(inMemory: true)
        let target = try WatchTrackSchema.makeContainer(inMemory: true)
        let cardio = CardioSession(mode: .run, endedAt: .now, distanceMeters: 1000)
        cardio.route = line(speeds: [3, 3, 3])
        source.mainContext.insert(cardio)
        let data = try JSONEncoder().encode(SyncItem.cardio(cardio.record))
        try SyncApplier(context: target.mainContext).apply(JSONDecoder().decode(SyncItem.self, from: data))
        let copy = try #require(try target.mainContext.fetch(FetchDescriptor<CardioSession>()).first)
        #expect(copy.route == cardio.route)
    }
}
