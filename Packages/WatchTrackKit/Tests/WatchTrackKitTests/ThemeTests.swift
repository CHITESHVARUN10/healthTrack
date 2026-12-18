import Foundation
import Testing
@testable import WatchTrackKit

struct ThemeTests {
    @Test func olderProfilesDefaultToForge() throws {
        let legacy = #"{"restingHeartRate":60,"unit":"kg","defaultRestSeconds":90}"#
        let profile = try JSONDecoder().decode(AthleteProfile.self, from: Data(legacy.utf8))
        #expect(profile.theme == .forge)
    }

    @Test func themeSurvivesSync() throws {
        let profile = AthleteProfile(theme: .wallTimer, updatedAt: .now)
        let decoded = try JSONDecoder().decode(AthleteProfile.self, from: JSONEncoder().encode(profile))
        #expect(decoded.theme == .wallTimer)
    }

    @Test func unknownThemeFallsBack() throws {
        let future = #"{"theme":"neon","unit":"kg"}"#
        let profile = try JSONDecoder().decode(AthleteProfile.self, from: Data(future.utf8))
        #expect(profile.theme == .forge)
    }
}
