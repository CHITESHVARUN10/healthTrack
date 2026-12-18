import Foundation
import SwiftData
import Testing
@testable import WatchTrackKit

@Suite struct SyncTests {
    @Test @MainActor func roundTripsSessionAndKeepsNewest() throws {
        let watch = try WatchTrackSchema.makeContainer(inMemory: true)
        let phone = try WatchTrackSchema.makeContainer(inMemory: true)

        let session = WorkoutSession(dayTitle: "Arms", source: .watch)
        watch.mainContext.insert(session)
        let entry = ExerciseEntry(order: 0, exercise: ExerciseCatalog.definition(for: "hammer-curl")!)
        session.entries = [entry]
        entry.sets = [SetLog(order: 0, startedAt: .now, endedAt: .now, reps: 10, detectedReps: 9, weight: 14, unit: .kg,
                             endReason: .autoDetected, metrics: SetMetrics(repDurations: [1, 1.2], grind: 44))]
        try watch.mainContext.save()

        // Encode like WatchConnectivity would, then apply on the phone.
        let wire = try JSONEncoder().encode([SyncItem.session(session.record)])
        let items = try JSONDecoder().decode([SyncItem].self, from: wire)
        let applier = SyncApplier(context: phone.mainContext)
        #expect(try applier.apply(items[0]))
        #expect(try applier.apply(items[0]) == false) // same version is ignored

        let stored = try phone.mainContext.fetch(FetchDescriptor<WorkoutSession>())
        #expect(stored.count == 1)
        let set = try #require(stored.first?.orderedEntries.first?.orderedSets.first)
        #expect(set.reps == 10)
        #expect(set.metrics?.grind == 44)

        // A newer edit replaces it, an older one does not.
        var newer = session.record
        newer.updatedAt = .now.addingTimeInterval(10)
        newer.entries[0].sets[0].reps = 11
        #expect(try applier.apply(.session(newer)))
        var older = newer
        older.updatedAt = .distantPast
        older.entries[0].sets[0].reps = 3
        #expect(try applier.apply(.session(older)) == false)
        let after = try phone.mainContext.fetch(FetchDescriptor<WorkoutSession>())
        #expect(after.count == 1)
        #expect(after.first?.orderedEntries.first?.orderedSets.first?.reps == 11)
    }

    @Test @MainActor func onlyOneActiveSplit() throws {
        let container = try WatchTrackSchema.makeContainer(inMemory: true)
        let applier = SyncApplier(context: container.mainContext)
        func record(_ name: String) -> SplitRecord {
            SplitRecord(id: UUID(), name: name, kind: .broSplit, cycles: true, isActive: true, createdAt: .now, updatedAt: .now,
                        days: SplitTemplates.days(for: .broSplit).enumerated().map {
                            .init(id: $1.id, index: $0, title: $1.title, muscles: $1.muscles, exerciseIDs: $1.exerciseIDs, isRest: false)
                        })
        }
        try applier.apply(.split(record("A")))
        try applier.apply(.split(record("B")))
        let active = try container.mainContext.fetch(FetchDescriptor<TrainingSplit>(predicate: #Predicate { $0.isActive }))
        #expect(active.map(\.name) == ["B"])
        #expect(active.first?.orderedDays.map(\.title) == ["Arms", "Chest & back", "Legs & abs"])
    }

    @Test func liveMessageRoundTrip() throws {
        let snap = LiveSnapshot(sessionID: UUID(), dayTitle: "Arms", startedAt: .now, phase: .logging, unit: .kg, heartRate: 132,
                                exerciseID: "barbell-curl", exerciseName: "Barbell curl", setNumber: 2, liveReps: 9,
                                pending: PendingSet(setID: UUID(), detectedReps: 9, suggestedWeight: 30, durationSeconds: 31, grind: 58))
        let decoded = try LiveMessage.decode(LiveMessage.snapshot(snap).encoded())
        #expect(decoded == .snapshot(snap))
    }
}
