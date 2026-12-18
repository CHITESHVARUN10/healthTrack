import Foundation
import Testing
@testable import WatchTrackKit

@Suite struct EffortTests {
    let profile = AthleteProfile(birthYear: 1996, restingHeartRate: 60, maxHeartRateOverride: 190)

    @Test func easySetScoresLow() {
        let m = SetMetrics(heartRateAtStart: 90, heartRatePeak: 100, repDurations: [1.5, 1.5, 1.5, 1.5, 1.5],
                           repAmplitudes: [1, 1, 1, 1, 1], repTremor: [0.02, 0.02, 0.02, 0.02, 0.02])
        let grind = Effort.grind(metrics: m, profile: profile)!
        #expect(grind < 20)
    }

    @Test func failureSetScoresHigh() {
        let m = SetMetrics(heartRateAtStart: 95, heartRatePeak: 160, repDurations: [1.4, 1.5, 1.8, 2.2, 2.6, 2.9],
                           repAmplitudes: [1, 1, 0.9, 0.8, 0.7, 0.6], repTremor: [0.02, 0.02, 0.03, 0.04, 0.05, 0.06])
        let grind = Effort.grind(metrics: m, profile: profile)!
        #expect(grind > 70)
    }

    @Test func missingSignalsAreSkippedNotZeroed() {
        let heartOnly = SetMetrics(heartRateAtStart: 95, heartRatePeak: 160)
        let grind = Effort.grind(metrics: heartOnly, profile: profile)!
        #expect(grind > 40)
        #expect(Effort.grind(metrics: SetMetrics(), profile: profile) == nil)
    }

    @Test func epley() {
        #expect(Strength.estimatedOneRepMax(weight: 100, reps: 1) == 100)
        #expect(abs(Strength.estimatedOneRepMax(weight: 100, reps: 10) - 133.33) < 0.01)
        #expect(Strength.estimatedOneRepMax(weight: 100, reps: 30) == Strength.estimatedOneRepMax(weight: 100, reps: 12))
    }
}

@Suite struct ProgressTests {
    func session(daysAgo: Double, weight: Double, reps: Int, grind: Double, recovery: Double, now: Date) -> SessionRecord {
        let start = now.addingTimeInterval(-daysAgo * 86_400)
        let sets = (0..<3).map { i in
            SetRecord(id: UUID(), order: i, startedAt: start, endedAt: start.addingTimeInterval(40), reps: reps, detectedReps: reps,
                      weight: weight, unit: .kg, feltEffort: nil, endReason: .autoDetected,
                      metrics: SetMetrics(heartRateRecovery60: recovery, grind: grind))
        }
        return SessionRecord(id: UUID(), startedAt: start, endedAt: start.addingTimeInterval(3600), splitID: nil, splitDayIndex: 0,
                             dayTitle: "Arms", source: .watch, updatedAt: start,
                             entries: [EntryRecord(id: UUID(), order: 0, exerciseID: "barbell-curl", exerciseName: "Barbell curl",
                                                   muscle: .biceps, sets: sets)])
    }

    @Test func monthOverMonthVerdict() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sessions = [
            session(daysAgo: 55, weight: 30, reps: 10, grind: 70, recovery: 20, now: now),
            session(daysAgo: 40, weight: 30, reps: 10, grind: 68, recovery: 21, now: now),
            session(daysAgo: 20, weight: 30, reps: 10, grind: 55, recovery: 26, now: now),
            session(daysAgo: 5, weight: 32.5, reps: 10, grind: 66, recovery: 27, now: now),
        ]
        let v = ProgressAnalytics.verdict(for: "barbell-curl", in: sessions, unit: .kg, end: now)
        #expect(v.sessions == 2)
        #expect(v.strength == .up)
        #expect(v.endurance == .up)
        #expect(v.recovery == .up)
        #expect(!v.sentences.isEmpty)
    }

    @Test func scheduler() {
        #expect(SplitScheduler.nextDayIndex(dayCount: 3, cycles: true, lastCompletedIndex: nil) == 0)
        #expect(SplitScheduler.nextDayIndex(dayCount: 3, cycles: true, lastCompletedIndex: 1) == 2)
        #expect(SplitScheduler.nextDayIndex(dayCount: 3, cycles: true, lastCompletedIndex: 2) == 0)
        #expect(SplitScheduler.nextDayIndex(dayCount: 3, cycles: false, lastCompletedIndex: 2) == nil)
    }
}
