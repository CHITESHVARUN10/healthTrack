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
            snapshot.plannedExerciseIDs = SplitTemplates.days(for: .broSplit).first?.exerciseIDs ?? []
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
        if (try? context.fetchCount(FetchDescriptor<PersonalRecord>(predicate: #Predicate { $0.setID != nil }))) == 0 { model.rebuildRecords() }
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
        session.averageHeartRate = mode == .walk ? 98 : 143
        session.maxHeartRate = mode == .walk ? 115 : 176
        return session
    }
}
#endif
