import Foundation
import SwiftData
import Testing
@testable import WatchTrackKit

@Suite struct CheckInTests {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return c
    }()

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    @Test func dueWithNoHistoryAndHeightAskedOnce() {
        let s = CheckInSchedule(lastWeighIn: nil, hasHeight: false, intervalDays: 7)
        #expect(s.isWeightDue(now: date(2026, 12, 18), calendar: calendar))
        #expect(s.isHeightDue)
        #expect(!CheckInSchedule(lastWeighIn: nil, hasHeight: true, intervalDays: 7).isHeightDue)
    }

    @Test func weeklyCadenceAndStaysDueUntilEntered() {
        let s = CheckInSchedule(lastWeighIn: date(2026, 12, 10, 7), hasHeight: true, intervalDays: 7)
        #expect(!s.isWeightDue(now: date(2026, 12, 16), calendar: calendar))
        #expect(s.isWeightDue(now: date(2026, 12, 17, 0), calendar: calendar))
        // Still due days later, because nothing was entered.
        #expect(s.isWeightDue(now: date(2026, 12, 25), calendar: calendar))
        #expect(s.daysOverdue(now: date(2026, 12, 20), calendar: calendar) == 3)
    }

    @Test func fortnightlyCadence() {
        let s = CheckInSchedule(lastWeighIn: date(2026, 12, 1), hasHeight: true, intervalDays: 14)
        #expect(!s.isWeightDue(now: date(2026, 12, 14), calendar: calendar))
        #expect(s.isWeightDue(now: date(2026, 12, 15), calendar: calendar))
    }

    @Test func remindersRepeatDailyFromDueDay() {
        let s = CheckInSchedule(lastWeighIn: date(2026, 12, 10), hasHeight: true, intervalDays: 7)
        let dates = s.reminderDates(hour: 8, count: 3, now: date(2026, 12, 12), calendar: calendar)
        #expect(dates == [date(2026, 12, 17, 8), date(2026, 12, 18, 8), date(2026, 12, 19, 8)])
        // Overdue and past today's hour: start tomorrow.
        let overdue = s.reminderDates(hour: 8, count: 1, now: date(2026, 12, 20, 9), calendar: calendar)
        #expect(overdue == [date(2026, 12, 21, 8)])
    }

    @Test func bmiAndTrend() {
        #expect(abs(BodyMath.bmi(weightKg: 80, heightCm: 180)! - 24.69) < 0.01)
        let start = Date(timeIntervalSince1970: 0)
        let points = (0..<5).map { (start.addingTimeInterval(Double($0) * 7 * 86_400), 80 + 0.25 * Double($0)) }
        #expect(abs(BodyMath.weeklyTrend(points)! - 0.25) < 1e-9)
    }

    @Test func oldProfilesStillDecode() throws {
        let old = #"{"restingHeartRate":58,"unit":"kg","defaultRestSeconds":120,"updatedAt":0}"#.data(using: .utf8)!
        let p = try JSONDecoder().decode(AthleteProfile.self, from: old)
        #expect(p.defaultRestSeconds == 120)
        #expect(p.weighInIntervalDays == 7)
    }
}

@Suite struct RecordTests {
    @Test func strengthRules() {
        // First time: baselines only.
        let first = RecordRules.strength(weightKg: 30, reps: 10, bests: .init())
        let allBaseline = first.allSatisfy { $0.isBaseline }
        #expect(allBaseline)
        #expect(Set(first.map(\.kind)) == [.heaviestWeight, .bestEstimatedMax, .bestSetVolume, .mostReps])

        let bests = RecordRules.StrengthBests(heaviestKg: 30, estimatedMaxKg: 40, setVolumeKg: 300, mostReps: (10, 30))
        // Same weight, same reps: nothing.
        #expect(RecordRules.strength(weightKg: 30, reps: 10, bests: bests).isEmpty)
        // One more rep at the same weight: most reps, e1RM and volume.
        let more = Set(RecordRules.strength(weightKg: 30, reps: 11, bests: bests).map(\.kind))
        #expect(more == [.mostReps, .bestEstimatedMax, .bestSetVolume])
        // More reps at a lighter weight is not a rep record.
        #expect(!RecordRules.strength(weightKg: 20, reps: 20, bests: bests).map(\.kind).contains(.mostReps))
        // Heavier single.
        #expect(RecordRules.strength(weightKg: 32.5, reps: 1, bests: bests).map(\.kind) == [.heaviestWeight])
    }

    @Test func cardioRules() {
        let hits = RecordRules.cardio(distanceMeters: 5000, duration: 1500, topSprintSpeed: 7.2,
                                      bests: .init(longestMeters: 4000, fastestPace: 310, topSprintSpeed: 7.5))
        #expect(Set(hits.map(\.kind)) == [.longestDistance, .fastestPace])
        #expect(hits.first { $0.kind == .fastestPace }?.value == 300)
    }

    @Test @MainActor func keeperCelebratesOnlyRealRecordsAndRebuilds() throws {
        let container = try WatchTrackSchema.makeContainer(inMemory: true)
        let ctx = container.mainContext
        let writer = SessionWriter(context: ctx)
        let keeper = RecordKeeper(context: ctx)
        let curl = ExerciseCatalog.definition(for: "barbell-curl")!

        let s1 = writer.startSession(dayTitle: "Arms", splitID: nil, dayIndex: 0, source: .watch, at: Date(timeIntervalSince1970: 0))
        let e1 = writer.entry(for: curl, in: s1)
        let a = writer.addSet(to: e1, startedAt: s1.startedAt, endedAt: s1.startedAt.addingTimeInterval(30), reps: 10, detectedReps: 10,
                              weight: 30, unit: .kg, endReason: .autoDetected)
        _ = writer.commit(s1)
        #expect(keeper.evaluate(set: a, exerciseID: curl.id, exerciseName: curl.name, sessionID: s1.id).beaten.isEmpty)

        let s2 = writer.startSession(dayTitle: "Arms", splitID: nil, dayIndex: 0, source: .watch, at: Date(timeIntervalSince1970: 7 * 86_400))
        let e2 = writer.entry(for: curl, in: s2)
        let b = writer.addSet(to: e2, startedAt: s2.startedAt, endedAt: s2.startedAt.addingTimeInterval(30), reps: 8, detectedReps: 8,
                              weight: 35, unit: .kg, endReason: .autoDetected)
        _ = writer.commit(s2)
        let outcome = keeper.evaluate(set: b, exerciseID: curl.id, exerciseName: curl.name, sessionID: s2.id)
        #expect(Set(outcome.beaten.map(\.kind)) == [.heaviestWeight, .bestEstimatedMax]) // 35×8 = 280 < 300, so no volume record
        #expect(outcome.beaten.first { $0.kind == .heaviestWeight }?.previousValue == 30)

        let heaviestID = keeper.currentRecords(subjectID: curl.id).first { $0.kind == .heaviestWeight }?.id
        let before = try ctx.fetchCount(FetchDescriptor<PersonalRecord>())
        keeper.rebuild()
        let after = try ctx.fetchCount(FetchDescriptor<PersonalRecord>())
        #expect(after == before)
        #expect(keeper.bests(exerciseID: curl.id).heaviestKg == 35)
        // Ids survive a rebuild, so linked PR videos stay attached.
        #expect(keeper.currentRecords(subjectID: curl.id).first { $0.kind == .heaviestWeight }?.id == heaviestID)
    }

    @Test @MainActor func bodyLogStoresKilograms() throws {
        let container = try WatchTrackSchema.makeContainer(inMemory: true)
        let log = BodyLog(context: container.mainContext)
        _ = log.log(weight: 176.37, unit: .lb, heightCm: 178)
        #expect(abs(log.latestWeight()!.weightKg! - 80) < 0.01)
        #expect(log.latestHeightCm() == 178)
        #expect(!log.schedule(profile: AthleteProfile()).isWeightDue())
        #expect(!log.schedule(profile: AthleteProfile()).isHeightDue)
    }
}
