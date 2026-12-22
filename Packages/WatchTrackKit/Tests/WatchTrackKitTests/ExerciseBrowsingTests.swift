import Foundation
import Testing
@testable import WatchTrackKit

struct ExerciseBrowsingTests {
    private func groups(_ day: SplitDayDraft) -> [MuscleGroup] {
        ExerciseCatalog.browseMuscles(title: day.title, configured: day.muscles,
                                      planned: day.exerciseIDs.compactMap(ExerciseCatalog.definition))
    }

    @Test func includesUnplannedMusclesForExistingSplits() {
        let days = SplitTemplates.days(for: .broSplit)
        #expect(groups(days[0]) == [.biceps, .triceps, .forearms, .shoulders])
        #expect(groups(days[1]) == [.chest, .back])
        #expect(groups(days[2]) == [.quads, .hamstrings, .glutes, .calves, .abs])
        #expect(groups(SplitTemplates.days(for: .pushPullLegs)[2]) == [.quads, .hamstrings, .glutes, .calves])
    }

    @Test(arguments: ["Legs", "LEG DAY", "Lower body"])
    func dayNameWithoutPlannedExercises(_ title: String) {
        #expect(groups(.init(title: title, muscles: [])) == [.quads, .hamstrings, .glutes, .calves])
    }

    @Test func customLiftsAndExplicitGroups() {
        let custom = ExerciseDefinition(id: "custom-1", name: "Cable press", muscle: .chest,
                                        equipment: .cable, pattern: .linearPush)
        let groups = ExerciseCatalog.browseMuscles(title: "Single arm", configured: [.abs, .chest], planned: [custom])
        #expect(groups == [.chest, .abs])
        #expect(ExerciseCatalog.browseMuscles(title: "Day 1", configured: [], planned: [custom]) == [.chest])
        #expect(ExerciseCatalog.browseMuscles(title: "Free session", configured: [], planned: []).isEmpty)
    }

    @Test func mirroredGroupsAreOptionalAndIndependentOfExtraLifts() throws {
        var snapshot = LiveSnapshot(sessionID: UUID(), dayTitle: "Day 2", startedAt: .now,
                                    phase: .choosingExercise, unit: .kg, plannedExerciseIDs: ["leg-press", "barbell-curl"])
        let older = try LiveMessage.snapshot(snapshot).encoded()
        #expect(try LiveMessage.decode(older) == .snapshot(snapshot))
        snapshot.dayMuscles = [.quads, .glutes]
        #expect(try LiveMessage.decode(LiveMessage.snapshot(snapshot).encoded()) == .snapshot(snapshot))
    }
}
