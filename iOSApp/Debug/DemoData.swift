#if DEBUG
import Foundation
import SwiftData
import WatchTrackKit

enum DemoData {
    #if targetEnvironment(simulator)
    static func mirrorSet(_ live: LiveWorkoutMirror) {
        let pending = PendingSet(setID: UUID(), detectedReps: 10, suggestedWeight: 27.5,
                                 durationSeconds: 29, grind: 47)
        var snapshot = LiveSnapshot(sessionID: UUID(), dayTitle: "Arms", startedAt: .now,
                                            phase: .logging, unit: .kg, heartRate: 142,
                                            exerciseID: "barbell-curl", exerciseName: "Barbell curl",
                                            setNumber: 2, liveReps: 10, pending: pending,
                                            loggedSets: [LoggedSetSummary(reps: 10, weight: 27.5, grind: 43)])
        snapshot.repDurations = [2.2, 2.4, 2.1, 2.5, 2.8, 2.4, 2.5, 2.7, 3.0, 3.5]
        if Review.isOneOf("liveSet"), Review.isOneOf("longSet"), let times = snapshot.repDurations {
            snapshot.repDurations = times + times + times
            snapshot.liveReps = 3 * times.count
        }
        if Review.isOneOf("liveRest", "liveSet", "choose") {
            snapshot.pending = nil
            snapshot.phase = Review.isOneOf("liveRest") ? .resting : Review.isOneOf("liveSet") ? .lifting : .choosingExercise
            let day = SplitTemplates.days(for: .broSplit)[Review.isOneOf("legDay") ? 2 : 0]
            snapshot.dayTitle = day.title
            snapshot.plannedExerciseIDs = day.exerciseIDs
            snapshot.dayMuscles = ExerciseCatalog.browseMuscles(title: day.title, configured: day.muscles,
                                                               planned: day.exerciseIDs.compactMap(ExerciseCatalog.definition))
            if snapshot.phase == .resting {
                snapshot.restEndsAt = .now.addingTimeInterval(90)
                snapshot.lastSetRecords = [.heaviestWeight, .bestEstimatedMax]
            }
        }
        live.receive(.snapshot(snapshot))
    }
    #endif

    private static let name = "Six days a week"
    private static let weights: [[Double]] = [
        [25, 12.5, 30, 17.5, 7.5, 7.5],
        [65, 22.5, 15, 55, 50, 45],
        [80, 65, 120, 35, 55, 0]
    ]

    @discardableResult static func seed(_ model: PhoneAppModel) -> String {
        let context = model.container.mainContext
        let stored = (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? []
        let defaults = UserDefaults.standard
        if let id = defaults.string(forKey: "demoFirstSession"), stored.contains(where: { $0.id.uuidString == id }) {
            completeDemo(model)
            return "Sample workouts are already in History."
        }
        let days = SplitTemplates.days(for: .broSplit)
        var splitID: UUID?
        if model.queries.activeSplit() == nil {
            let (split, item) = model.writer.saveSplit(name: name, kind: .broSplit, cycles: true, days: days)
            SyncEngine.shared.send(item)
            splitID = split.id
        }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        for offset in 0..<56 {
            let morning = calendar.date(byAdding: .day, value: offset - 56, to: today)!.addingTimeInterval(7 * 3600)
            let weekday = offset % 7, week = offset / 7
            if weekday < 6 {
                let index = weekday % 3
                let day = days[index]
                let session = model.writer.startSession(dayTitle: day.title, splitID: splitID, dayIndex: index,
                                                        source: .watch, at: morning)
                SyncEngine.shared.send(model.writer.commit(session))
                if offset == 0 { defaults.set(session.id.uuidString, forKey: "demoFirstSession") }
                for (i, id) in day.exerciseIDs.enumerated() {
                    guard let exercise = ExerciseCatalog.definition(for: id) else { continue }
                    let entry = model.writer.entry(for: exercise, in: session)
                    let base = weights[index][i]
                    for j in 0..<3 {
                        let start = morning.addingTimeInterval(Double(i * 440 + j * 127 + 180))
                        let wave = sin(Double(offset * 13 + i + j))
                        let strain = 0.76 - Double(week) * 0.066 + Double(j) * 0.105 + 0.06 * wave
                        let reps = [10, 10, 8][j]
                        let rise = Double((week + (i % 3)) / 2) * (base > 40 ? 5 : base > 15 ? 2.5 : 1.25)
                        let weight = base == 0 ? 0 : base + (j == 0 ? 0 : j == 1 ? rise / 2 : rise)
                        let metrics = sampleMetrics(reps, strain, exercise.pattern.isTrackable, model.profile)
                        let duration = metrics.repDurations.isEmpty ? 31 : metrics.repDurations.reduce(0,+)
                        model.writer.addSet(to: entry, startedAt: start, endedAt: start.addingTimeInterval(duration),
                                            reps: reps, detectedReps: exercise.pattern.isTrackable ? reps : nil,
                                            weight: (weight / 1.25).rounded() * 1.25, unit: .kg,
                                            endReason: exercise.pattern.isTrackable ? .autoDetected : .manual, metrics: metrics)
                    }
                }
                model.writer.finish(session, at: morning.addingTimeInterval(Double(2750 + offset % 5 * 42)),
                                    averageHeartRate: Double(125 - week + index * 3),
                                    maxHeartRate: Double(165 - week + index * 4), activeEnergyKcal: Double(275 + index * 37))
                SyncEngine.shared.send(model.writer.commit(session))
            }
            if [1, 4, 6].contains(weekday) {
                do { try model.saveCardio(cardio(weekday, week, morning.addingTimeInterval(11 * 3600))) }
                catch { return "Couldn’t save sample cardio. Check available storage." }
            }
        }
        completeDemo(model)
        return "Added eight weeks of lifting, walks, runs, sprints and weigh-ins."
    }

    private static func completeDemo(_ model: PhoneAppModel) {
        model.freshRecords = []
        let context = model.container.mainContext
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date.now)
        if Review.isOneOf("doneToday"), let split = model.queries.activeSplit(), let day = split.orderedDays.first,
           model.queries.finishedToday(split: split) == nil {
            let start = Date.now.addingTimeInterval(-3900)
            let session = model.writer.startSession(dayTitle: day.title, splitID: split.id, dayIndex: day.index, dayID: day.id, source: .watch, at: start)
            for (i, id) in day.exerciseIDs.prefix(5).enumerated() {
                guard let exercise = ExerciseCatalog.definition(for: id) else { continue }
                let entry = model.writer.entry(for: exercise, in: session)
                for j in 0..<3 {
                    let at = start.addingTimeInterval(Double(i * 600 + j * 150))
                    model.writer.addSet(to: entry, startedAt: at, endedAt: at.addingTimeInterval(30), reps: 12 - i, detectedReps: 12 - i, weight: 20 + Double(j) * 2.5,
                                        unit: .kg, endReason: .autoDetected, metrics: sampleMetrics(12 - i, 0.5, true, model.profile))
                }
            }
            model.writer.finish(session, at: .now.addingTimeInterval(-300))
            _ = model.writer.commit(session)
        }
        if (try? context.fetchCount(FetchDescriptor<PersonalRecord>(predicate: #Predicate { $0.setID != nil }))) == 0 { model.rebuildRecords() }
        // Stores seeded before routes were kept get a sample route on each outdoor session.
        for run in (try? context.fetch(FetchDescriptor<CardioSession>())) ?? [] where !run.mode.isIndoor && !run.hasRoute {
            run.route = DemoRoute.loop(meters: run.distanceMeters, seconds: run.duration, intervals: run.intervals,
                                       seed: run.startedAt.timeIntervalSince1970.truncatingRemainder(dividingBy: 17))
        }
        try? context.save()
        if (try? context.fetchCount(FetchDescriptor<TapeCheckIn>())) == 0 {
            // Fortnightly tape check-ins: arms, shoulders and chest creeping up, waist coming down.
            let tape = TapeLog(context: context)
            for n in 0..<5 {
                let date = calendar.date(byAdding: .day, value: n * 14 - 63, to: today)!.addingTimeInterval(7.6 * 3600)
                let g = Double(n)
                var readings: [BodySite: Double] = [
                    .neck: 38.6 + g * 0.1, .shoulders: 118.5 + g * 0.6, .chest: 101.2 + g * 0.55,
                    .upperArmLeft: 37.4 + g * 0.3, .upperArmRight: 37.9 + g * 0.28,
                    .forearmLeft: 29.6 + g * 0.12, .forearmRight: 30.1 + g * 0.12,
                    .waist: 84.8 - g * 0.45, .hips: 97.5 - g * 0.15,
                    .thighLeft: 57.2 + g * 0.3, .thighRight: 57.6 + g * 0.28,
                    .calfLeft: 37.1 + g * 0.08, .calfRight: 37.4 + g * 0.1,
                ]
                // Not every check-in covers everything.
                if n == 1 { readings[.neck] = nil; readings[.hips] = nil }
                let (_, item) = tape.log(readings.mapValues { ($0 * 10).rounded() / 10 }, date: date)
                SyncEngine.shared.send(item)
            }
        }
        if (try? context.fetchCount(FetchDescriptor<BodyMeasurement>())) != 0 { return }
        // Weekly weigh-ins: a slow lean gain, plus height once.
        let body = BodyLog(context: context)
        for week in 0..<8 {
            let date = calendar.date(byAdding: .day, value: week * 7 - 56, to: today)!.addingTimeInterval(7.5 * 3600)
            let (_, item) = body.log(weight: 78.4 + Double(week) * 0.18 + (week % 2 == 0 ? 0.1 : -0.1), unit: .kg,
                                     heightCm: week == 0 ? 178 : nil, date: date)
            SyncEngine.shared.send(item)
        }
        for week in (0..<5).reversed() {
            let date = today.addingTimeInterval(-Double(week * 7 + 2) * 86400 + 18 * 3600)
            let run = CardioSession(mode: .treadmillRun, startedAt: date,
                endedAt: date.addingTimeInterval(1600 + Double(week * 12)), distanceMeters: 4420 - Double(week * 75))
            run.reportedDistanceMeters = 4750 - Double(week * 120)
            run.steps = 5400 - Double(week * 110)
            try? model.saveCardio(run)
        }
        model.freshRecords = []
    }

    private enum DemoRoute {
        /// A wobbly park loop near Golden Gate Park, lapped until `meters`, with pace that varies by section
        /// (slower on the climb) and bursts where `intervals` say there were sprints. One point every 3 s.
        static func loop(meters: Double, seconds: Double, intervals: [CardioInterval], seed: Double) -> [RoutePoint] {
            let centre = (lat: 37.7694, lon: -122.4862)
            let radius = 520.0
            func shape(_ a: Double) -> (x: Double, y: Double) {
                let r = radius * (1 + 0.2 * sin(3 * a + seed) + 0.07 * sin(7 * a))
                return (r * cos(a) * 1.5, r * sin(a))
            }
            // Arc-length table for one lap.
            var table: [(a: Double, s: Double)] = [(0, 0)]
            var prev = shape(0)
            for i in 1...720 {
                let a = Double(i) / 720 * 2 * .pi
                let p = shape(a)
                table.append((a, table.last!.s + hypot(p.x - prev.x, p.y - prev.y)))
                prev = p
            }
            let lap = table.last!.s
            func position(_ s: Double) -> (lat: Double, lon: Double, a: Double) {
                let within = s.truncatingRemainder(dividingBy: lap)
                let i = max(1, table.firstIndex { $0.s >= within } ?? table.count - 1)
                let f = (within - table[i - 1].s) / max(table[i].s - table[i - 1].s, 0.001)
                let a = table[i - 1].a + (table[i].a - table[i - 1].a) * f
                let p = shape(a)
                return (centre.lat + p.y / 111_195, centre.lon + p.x / (111_195 * cos(centre.lat * .pi / 180)), a)
            }
            let base = meters / seconds
            var points: [RoutePoint] = []
            var s = 0.0, t = 0.0
            while s < meters, t <= seconds * 1.4 {
                let p = position(s)
                let sprint = intervals.contains { t >= $0.startOffset && t <= $0.startOffset + $0.duration }
                // Uphill on the north side of the loop, downhill on the south.
                var v = base * (1 - 0.16 * sin(p.a) + 0.05 * sin(t / 41 + seed))
                if sprint { v = max(v * 1.9, 6.2) }
                points.append(RoutePoint(t: t, lat: (p.lat * 1e6).rounded() / 1e6, lon: (p.lon * 1e6).rounded() / 1e6,
                                         alt: ((28 + 14 * sin(p.a)) * 10).rounded() / 10, speed: (v * 100).rounded() / 100))
                t += 3
                s += v * 3
            }
            return points
        }
    }

    private static func sampleMetrics(_ reps: Int, _ strain: Double, _ tracked: Bool, _ profile: AthleteProfile) -> SetMetrics {
        var m = SetMetrics(heartRateAtStart: 98 + 15 * strain, heartRatePeak: 114 + 46 * strain,
                           heartRateAtEnd: 112 + 45 * strain, heartRateRecovery60: (42 - strain * 21).rounded())
        if tracked {
            for rep in 0..<reps {
                let fraction = Double(rep) / Double(reps - 1)
                let fatigue = strain * fraction * fraction
                m.repDurations.append(2.18 + 1.23 * fatigue + 0.12 * sin(Double(rep * 2)))
                m.repAmplitudes.append(1.1 - 0.32 * fatigue)
                m.repTremor.append(0.05 + 0.073 * fatigue)
            }
        }
        m.grind = Effort.grind(metrics: m, profile: profile)
        return m
    }

    private static func cardio(_ day: Int, _ week: Int, _ start: Date) -> CardioSession {
        let mode: CardioMode = day == 6 ? .walk : day == 1 ? .run : .sprintIntervals
        let distance = (mode == .run ? 4100.0 : 2200.0) + Double(week * 135) + sin(Double(week)) * 95
        let seconds = distance / 1000 * ((mode == .walk ? 615 : mode == .run ? 355 : 402) - Double(week * 5))
        var intervals: [CardioInterval] = []
        if mode == .sprintIntervals {
            for n in 0..<6 {
                let peak = 6.8 + Double(week) * 0.16 - Double(n) * 0.08
                intervals.append(CardioInterval(startOffset: Double(145 + n * 114), duration: 18,
                                                distanceMeters: peak * 15, peakSpeed: peak, isSprint: true))
            }
        }
        let session = CardioSession(mode: mode, startedAt: start, endedAt: start.addingTimeInterval(seconds),
                                    distanceMeters: distance, intervals: intervals)
        session.route = DemoRoute.loop(meters: distance, seconds: seconds, intervals: intervals, seed: Double(day * 7 + week))
        session.averageHeartRate = mode == .walk ? 98 : 143
        session.maxHeartRate = mode == .walk ? 115 : 176
        return session
    }
}
#endif
