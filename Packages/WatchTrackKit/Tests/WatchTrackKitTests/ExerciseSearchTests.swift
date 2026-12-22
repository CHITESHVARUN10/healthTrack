import Testing
@testable import WatchTrackKit

struct ExerciseSearchTests {
    @Test(arguments: ["  CURL   cab ", "bicep, curl", "cable curl", "curl.", " "])
    func partialTerms(_ query: String) throws {
        let lift = try #require(ExerciseCatalog.definition(for: "cable-curl"))
        #expect(lift.matchesExerciseSearch(query))
    }

    @Test func matchesAcrossFields() throws {
        let lift = try #require(ExerciseCatalog.definition(for: "preacher-curl"))
        #expect(lift.matchesExerciseSearch("EZ-bar preacher"))
        #expect(!lift.matchesExerciseSearch("cable preacher"))
        #expect(!lift.matchesExerciseSearch("..."))
    }
}
