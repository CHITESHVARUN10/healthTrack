import Foundation
import SwiftData
import Testing
@testable import WatchTrackKit

/// The quick paths must give the same answers as reading the whole history.
/// Run these optimised as well (`swift test -c release -Xswiftc -enable-testing`): SwiftData can accept a query in a
/// debug build and stop the app on it in a release one.
@MainActor @Suite struct SpeedTests {
    let container: ModelContainer
    let writer: SessionWriter
    let queries: TrainingQueries
    let curl = ExerciseCatalog.definition(for: "barbell-curl")!
    let press = ExerciseCatalog.definition(for: "dumbbell-press")!

    init() throws {
        container = try WatchTrackSchema.makeContainer(inMemory: true)
        writer = SessionWriter(context: container.mainContext)
        queries = TrainingQueries(context: container.mainContext)
    }

    @discardableResult
    func log(_ exercise: ExerciseDefinition, daysAgo: Double, weights: [Double], detected: Int? = 9, finished: Bool = true,
             title: String = "Day") -> WorkoutSession {
        let at = Date.now.addingTimeInterval(-daysAgo * 86_400)
        let session = writer.startSession(dayTitle: title, splitID: nil, dayIndex: nil, source: .watch, at: at)
        let entry = writer.entry(for: exercise, in: session)
        for (i, weight) in weights.enumerated() {
            let start = at.addingTimeInterval(Double(i) * 120)
            writer.addSet(to: entry, startedAt: start, endedAt: start.addingTimeInterval(30), reps: 10, detectedReps: detected, weight: weight,
                          unit: .kg, endReason: .autoDetected, metrics: SetMetrics(repDurations: [2, 2.5], grind: 40))
        }
        if finished { writer.finish(session, at: at.addingTimeInterval(1800)) }
        _ = writer.commit(session)
        return session
    }

    @Test func previousSetsSkipsWhatItShould() {
        for i in 0..<9 { log(press, daysAgo: Double(i) + 0.5, weights: [30]) }
        log(curl, daysAgo: 20, weights: [20, 22.5])
        let empty = log(curl, daysAgo: 12, weights: [])
        let open = log(curl, daysAgo: 1, weights: [25], finished: false)
        #expect(empty.entries.count == 1)
        #expect(queries.previousSets(exerciseID: curl.id).map(\.weight) == [25])
        #expect(queries.previousSets(exerciseID: curl.id, finishedOnly: true).map(\.weight) == [20, 22.5])
        #expect(queries.previousSets(exerciseID: curl.id, excluding: open.id).map(\.weight) == [20, 22.5])
        #expect(queries.previousSets(exerciseID: "kickback").isEmpty)
    }

    /// More empty or excluded sessions than one page holds: it keeps looking further back.
    @Test func previousSetsLooksPastManyEmptySessions() {
        log(curl, daysAgo: 40, weights: [17.5])
        for i in 0..<11 { log(curl, daysAgo: Double(i) + 1, weights: []) }
        #expect(queries.previousSets(exerciseID: curl.id).map(\.weight) == [17.5])
    }

    @Test func repCorrectionsAreTheNewestEight() {
        for i in 0..<6 { log(curl, daysAgo: Double(i) + 1, weights: [20, 20, 20], detected: i) }
        log(curl, daysAgo: 0.2, weights: [20], detected: nil)
        let found = queries.repCorrections(exerciseID: curl.id)
        #expect(found.map(\.detected) == [0, 0, 0, 1, 1, 1, 2, 2])
    }

    @Test func recentRecordsMatchTheSessions() {
        log(curl, daysAgo: 70, weights: [15])
        let a = log(curl, daysAgo: 30, weights: [20, 22.5]), b = log(press, daysAgo: 2, weights: [30, 32.5, 35])
        log(curl, daysAgo: 0.1, weights: [25], finished: false)
        let cutoff = Date.now.addingTimeInterval(-60 * 86_400)
        #expect(queries.records(since: cutoff) == [a.record, b.record])
        #expect(queries.records(since: cutoff, exerciseID: curl.id) == [a.record])
    }

    /// The Progress list from the last 60 days, against the same numbers worked out from every workout.
    @Test func progressLinesMatchTheWholeHistory() {
        let row = ExerciseCatalog.definition(for: "seated-cable-row")!, fly = ExerciseCatalog.definition(for: "cable-fly")!
        for i in 0..<30 { log(curl, daysAgo: Double(i) * 3 + 0.3, weights: [20 + Double(i % 4), 22.5]) }
        for i in 0..<5 { log(press, daysAgo: Double(i) * 9 + 33, weights: [30, 30 + Double(i)]) }
        log(row, daysAgo: 100, weights: [50, 55])
        log(fly, daysAgo: 1, weights: [15], finished: false) // still open: not shown
        log(fly, daysAgo: 2, weights: [])
        let now = Date.now, start = now.addingTimeInterval(-30 * 86_400)
        let history = ((try? container.mainContext.fetch(FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startedAt)]))) ?? [])
            .filter(\.isFinished).map(\.record)
        let wanted = ExerciseCatalog.all.filter { e in history.contains { $0.entries.contains { $0.exerciseID == e.id && !$0.sets.isEmpty } } }
        for unit in [WeightUnit.kg, .lb] {
            let lines = queries.liftSummaries(of: ExerciseCatalog.all, unit: unit, now: now)
            #expect(lines.map(\.id) == wanted.map(\.id))
            #expect(Set(lines.map(\.id)) == [curl.id, press.id, row.id])
            for line in lines {
                let points = ProgressAnalytics.points(for: line.id, in: history, unit: unit)
                    .filter { $0.date >= start.addingTimeInterval(-30 * 86_400) && $0.date < now }
                let last = history.last { $0.entries.contains { $0.exerciseID == line.id && !$0.sets.isEmpty } }!
                    .entries.first { $0.exerciseID == line.id }!.sets.last!
                #expect(line.top == points.filter { $0.date >= start }.map(\.topWeight).max())
                #expect(line.previousTop == points.filter { $0.date < start }.map(\.topWeight).max())
                #expect(line.recentTops == points.suffix(10).map(\.topWeight))
                #expect(line.grindChange == ProgressAnalytics.verdict(for: line.id, in: history, unit: unit, end: now).grindChangeAtMatchedWeight)
                #expect(line.lastReps == last.reps && line.lastRepDurations == last.metrics?.repDurations)
            }
        }
    }

    /// History in pages shows the same list as loading everything, whatever is searched for.
    @Test func historyPagesMatchTheWholeList() throws {
        let context = container.mainContext
        for i in 0..<25 { log(i % 3 == 0 ? press : curl, daysAgo: Double(i) + 0.5, weights: [20], title: i % 5 == 0 ? "Legs" : "Arms") }
        log(curl, daysAgo: 0.1, weights: [20], finished: false)
        for i in 0..<40 {
            let at = Date.now.addingTimeInterval(-Double(i) * 40_000 - 100)
            context.insert(CardioSession(mode: i % 2 == 0 ? .walk : .treadmillRun, startedAt: at, endedAt: i == 3 ? nil : at.addingTimeInterval(900)))
        }
        try context.save()
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>()).filter(\.isFinished)
        let cardio = try context.fetch(FetchDescriptor<CardioSession>()).filter { $0.endedAt != nil }
        for search in ["", "arms", "CURL", "press", "walk", "run", "e", "nothing like this"] {
            let wanted = (sessions.filter { s in
                search.isEmpty || s.dayTitle.localizedCaseInsensitiveContains(search)
                    || s.entries.contains { $0.exerciseName.localizedCaseInsensitiveContains(search) }
            }.map(Visit.lift) + cardio.filter { search.isEmpty || $0.mode.displayName.localizedCaseInsensitiveContains(search) }.map(Visit.cardio))
                .sorted { $0.date > $1.date }.map(\.id)
            var limit = 4, page = queries.visits(matching: search, limit: limit)
            while page.more {
                #expect(page.visits.map(\.id) == Array(wanted.prefix(page.visits.count)))
                #expect(page.visits.count >= limit)
                limit *= 2
                page = queries.visits(matching: search, limit: limit)
            }
            #expect(page.visits.map(\.id) == wanted, "\(search)")
        }
    }

    /// One record per exercise, chosen as it was when every record was loaded.
    @Test func recordHeadlinesMatchEveryRecord() throws {
        let context = container.mainContext, keeper = RecordKeeper(context: context)
        for i in 0..<12 { log(i % 2 == 0 ? curl : press, daysAgo: 30 - Double(i), weights: [20 + Double(i), 25 + Double(i % 5)]) }
        log(ExerciseCatalog.definition(for: "pull-up")!, daysAgo: 3, weights: [0, 0])
        let run = CardioSession(mode: .run, startedAt: .now.addingTimeInterval(-9_000), endedAt: .now.addingTimeInterval(-7_000), distanceMeters: 5_000)
        context.insert(run)
        _ = keeper.rebuild()
        _ = keeper.addManual(name: "Deadlift", value: 180, weight: 180, reps: 1, unit: .kg, achievedAt: .now, note: nil)
        _ = keeper.addManual(name: curl.name, subjectID: curl.id, value: 60, weight: 60, reps: 1, unit: .kg, achievedAt: .now, note: nil)
        let rows = try context.fetch(FetchDescriptor<PersonalRecord>(sortBy: [SortDescriptor(\.achievedAt, order: .reverse)]))
        for cardio in [false, true] {
            let grouped = Dictionary(grouping: rows.filter { $0.subjectID.hasPrefix("cardio-") == cardio }, by: \.subjectID)
            let wanted = grouped.values.compactMap { values in
                values.first { $0.kind == (cardio ? .longestDistance : .heaviestWeight) } ?? values.first
            }.sorted { $0.subjectName.localizedStandardCompare($1.subjectName) == .orderedAscending }
            let found = keeper.headlines(cardio: cardio)
            #expect(found.map(\.subjectID) == wanted.map(\.subjectID))
            #expect(found.map(\.value) == wanted.map(\.value))
            #expect(found.count == (cardio ? 1 : 4))
        }
    }

    /// The thinned elevation chart keeps the ends, the lowest and highest points, and the order.
    @Test func elevationProfileKeepsPeaks() {
        func height(_ i: Int) -> Double? {
            switch i {
            case 1_234: return 140
            case 777: return -12
            default: return i % 50 == 7 ? nil : 60 + 20 * sin(Double(i) / 90)
            }
        }
        let points: [RoutePoint] = (0..<2_400).map { i in
            RoutePoint(t: Double(i) * 2, lat: 12.9 + Double(i) * 4e-5, lon: 77.6, alt: height(i))
        }
        let route = RouteAnalysis(points), thin = route.elevationProfile(), all = route.elevationProfile(limit: 10_000)
        #expect(all.count == points.filter { $0.alt != nil }.count)
        #expect(thin.count <= 300 && thin.count > 200)
        #expect(thin.map(\.meters).max() == 140 && thin.map(\.meters).min() == -12)
        #expect(thin.first?.km == all.first?.km && thin.last?.km == all.last?.km)
        #expect(zip(thin, thin.dropFirst()).allSatisfy { $0.km <= $1.km })
        #expect(RouteAnalysis(Array(points.prefix(40))).elevationProfile().count == 39)
        #expect(RouteAnalysis([]).elevationProfile().isEmpty)
    }

    /// The phone's screens refresh when the database says it was saved. That has to arrive before `save()` returns.
    @Test func savingTellsTheScreens() throws {
        let context = container.mainContext
        nonisolated(unsafe) var saves = 0
        let token = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: nil) { @Sendable _ in saves += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        let session = log(curl, daysAgo: 1, weights: [20])
        #expect(saves > 0)
        let before = saves
        _ = writer.delete(session)
        #expect(saves > before)
    }

    /// Only today's sessions and the newest one that counts decide the day; a one-off in between doesn't.
    @Test func suggestedDayIgnoresOneOffs() {
        let days = (0..<3).map { SplitDayDraft(title: ["Arms", "Chest", "Legs"][$0], muscles: [], exerciseIDs: []) }
        let (split, _) = writer.saveSplit(name: "Three", kind: .custom, cycles: true, days: days)
        let ordered = split.orderedDays
        func train(_ day: Int, daysAgo: Double, oneOff: Bool = false) {
            let at = Date.now.addingTimeInterval(-daysAgo * 86_400)
            let s = writer.startSession(dayTitle: ordered[day].title, splitID: split.id, dayIndex: day, dayID: ordered[day].id, oneOff: oneOff,
                                        source: .watch, at: at)
            writer.addSet(to: writer.entry(for: curl, in: s), startedAt: at, endedAt: at, reps: 8, detectedReps: 8, weight: 20, unit: .kg, endReason: .manual)
            writer.finish(s, at: at.addingTimeInterval(60))
            _ = writer.commit(s)
        }
        #expect(queries.suggestedDay(for: split)?.title == "Arms")
        train(0, daysAgo: 4)
        #expect(queries.suggestedDay(for: split)?.title == "Chest")
        train(2, daysAgo: 3, oneOff: true)
        #expect(queries.suggestedDay(for: split)?.title == "Chest")
        train(1, daysAgo: 2)
        #expect(queries.suggestedDay(for: split)?.title == "Legs")
        // A swap for today holds until that day has been done today.
        _ = writer.swap(split, to: ordered[0], justOnce: true)
        #expect(queries.suggestedDay(for: split)?.title == "Arms")
        train(0, daysAgo: 0, oneOff: true)
        #expect(queries.suggestedDay(for: split)?.title == "Legs")
        #expect(queries.rotationDay(for: split)?.title == "Legs")
    }

    /// After Arms, Today shows Arms as done and Chest as next. A swap for a second workout brings the plan back.
    @Test func finishedTodayWaitsForNextDay() {
        let days = (0..<3).map { SplitDayDraft(title: ["Arms", "Chest", "Legs"][$0], muscles: [], exerciseIDs: []) }
        let (split, _) = writer.saveSplit(name: "Three", kind: .custom, cycles: true, days: days)
        let ordered = split.orderedDays
        func train(_ day: SplitDay, sets: Bool) -> WorkoutSession {
            let s = writer.startSession(dayTitle: day.title, splitID: split.id, dayIndex: day.index, dayID: day.id, source: .watch, at: .now)
            if sets { writer.addSet(to: writer.entry(for: curl, in: s), startedAt: .now, endedAt: .now, reps: 8, detectedReps: 8, weight: 20, unit: .kg, endReason: .manual) }
            writer.finish(s)
            _ = writer.commit(s)
            return s
        }
        #expect(queries.finishedToday(split: split) == nil)
        // Started by accident and ended at once: nothing was trained, so nothing moves on.
        _ = train(ordered[0], sets: false)
        #expect(queries.finishedToday(split: split) == nil)
        #expect(queries.suggestedDay(for: split)?.title == "Arms")
        let arms = train(ordered[0], sets: true)
        #expect(queries.finishedToday(split: split)?.id == arms.id)
        #expect(queries.suggestedDay(for: split)?.title == "Chest")
        #expect(queries.finishedToday(split: split, now: .now.addingTimeInterval(86_400)) == nil)
        _ = writer.swap(split, to: ordered[2], justOnce: true)
        #expect(queries.finishedToday(split: split) == nil)
        let legs = train(ordered[2], sets: true)
        #expect(queries.finishedToday(split: split)?.id == legs.id)
    }

    @Test func correctionsToTheOldCounterAreForgotten() {
        for i in 0..<4 { log(curl, daysAgo: Double(i) + 1, weights: [20], detected: 9) }
        let since = Date.now.addingTimeInterval(-2.5 * 86_400)
        #expect(queries.repCorrections(exerciseID: curl.id).count == 4)
        #expect(queries.repCorrections(exerciseID: curl.id, since: since).count == 2)
    }

    @Test func recordingsKeepTheMotion() throws {
        var synth = Synth(); synth.rate = 100; synth.restAfter = 12
        let samples = synth.samples(durations: Array(repeating: 2, count: 8), shape: Synth.curl)
        func recording(_ n: Int) -> MotionRecording {
            MotionRecording(exerciseID: "barbell-curl", recordedAt: Date(timeIntervalSince1970: 1_800_000_000 + Double(n)), setStart: 2, setEnd: 20,
                            detected: 7, logged: 8, samples: samples)
        }
        let data = try recording(0).encoded()
        let back = try MotionRecording.decode(data)
        #expect(back.logged == 8 && back.samples.count == samples.count)
        #expect(zip(back.samples, samples).allSatisfy { abs($0.time - $1.time) < 0.0006 && abs($0.gravity.x - $1.gravity.x) < 0.0001 })
        #expect(run(back.samples, config: .tuned(for: .elbowHinge)).0.repCount == 8) // counts the same when replayed
        #expect(data.count < samples.count * 20)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        for n in 0..<5 { try recording(n).save(in: folder, keep: 3) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 3)
    }

    /// Only what changed goes to the other device, and records that still stand keep their id.
    @Test func rebuildSendsOnlyChanges() throws {
        let keeper = RecordKeeper(context: container.mainContext)
        log(curl, daysAgo: 9, weights: [20])
        let best = log(curl, daysAgo: 6, weights: [30])
        log(curl, daysAgo: 3, weights: [32.5])
        #expect(!keeper.rebuild().isEmpty)
        #expect(keeper.rebuild().isEmpty)
        let newest = keeper.currentRecords(subjectID: curl.id).first { $0.kind == .heaviestWeight }
        #expect(newest?.previousValue == 30)
        let id = newest?.id

        _ = writer.delete(best)
        let items = keeper.rebuild()
        let deleted = items.filter { if case .delete = $0 { true } else { false } }.count
        #expect(deleted == 3 && items.count == 6) // heaviest, estimated max and volume: gone for 30, updated for 32.5
        let after = keeper.currentRecords(subjectID: curl.id).first { $0.kind == .heaviestWeight }
        #expect(after?.id == id && after?.value == 32.5 && after?.previousValue == 20)
    }

    @Test func batchesApplyEverything() throws {
        let sessions = (0..<5).map { log(curl, daysAgo: Double($0) + 1, weights: [20, 21]) }
        let items = sessions.map { SyncItem.session($0.record) }
        let other = try WatchTrackSchema.makeContainer(inMemory: true)
        let applier = SyncApplier(context: other.mainContext)
        applier.apply(items)
        applier.apply(items) // the same message twice changes nothing
        applier.apply([.delete(Tombstone(kind: .session, id: sessions[0].id.uuidString))])
        let stored = try other.mainContext.fetch(FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)]))
        #expect(stored.map(\.record) == sessions.dropFirst().map(\.record))
        #expect(try other.mainContext.fetchCount(FetchDescriptor<SetLog>()) == 8)
    }

    @Test func routesKeepEveryValue() throws {
        var recorder = RouteRecorder(startedAt: Date(timeIntervalSince1970: 0))
        for i in 1...400 {
            recorder.add(lat: -33.86 + Double(i) * 0.00007, lon: 151.21 - sin(Double(i) / 9) * 0.001, altitude: i % 7 == 0 ? nil : 12.34 + Double(i) / 3,
                         verticalAccuracy: 4, speed: i % 5 == 0 ? -1 : 1.4567, horizontalAccuracy: 5, at: Date(timeIntervalSince1970: Double(i) * 3.3))
        }
        let route = recorder.points
        #expect(route.count > 300)
        let compact = try #require(RouteMath.encode(route)), json = try JSONEncoder().encode(route)
        #expect(RouteMath.decode(compact) == route)
        #expect(compact.count * 5 < json.count)
        #expect(RouteMath.decode(json) == route) // routes saved by earlier versions
        // Values off the recorder's steps are kept exactly too, as JSON.
        let odd = [RoutePoint(t: 0.123456, lat: 1.23456789, lon: 2), RoutePoint(t: 5, lat: 1.3, lon: 2.1, alt: 4)]
        #expect(RouteMath.decode(RouteMath.encode(odd)) == odd)
        #expect(RouteMath.decode(Data("WTR1 damaged".utf8)).isEmpty)
        #expect(RouteMath.encode([]) == nil)
    }
}
