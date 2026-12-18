import Foundation
import Testing
@testable import WatchTrackKit

struct ThemeTests {
    @Test func olderProfilesDefaultToImprint() throws {
        let legacy = #"{"restingHeartRate":60,"unit":"kg","defaultRestSeconds":90}"#
        let profile = try JSONDecoder().decode(AthleteProfile.self, from: Data(legacy.utf8))
        #expect(profile.theme == .imprint)
    }

    @Test(arguments: AppTheme.allCases) func themeSurvivesSync(theme: AppTheme) throws {
        let profile = AthleteProfile(theme: theme, updatedAt: .now)
        let decoded = try JSONDecoder().decode(AthleteProfile.self, from: JSONEncoder().encode(profile))
        #expect(decoded.theme == theme)
    }

    @Test func optionalRepTiming() throws {
        var snapshot = LiveSnapshot(sessionID: UUID(), dayTitle: "Push", startedAt: .now,
                                    phase: .lifting, unit: .kg, liveReps: 2)
        let legacy = try JSONEncoder().encode(snapshot)
        #expect(try JSONDecoder().decode(LiveSnapshot.self, from: legacy).repDurations == nil)
        snapshot.repDurations = [2.3, 3.1]
        let payload = try JSONEncoder().encode(snapshot)
        #expect(try JSONDecoder().decode(LiveSnapshot.self, from: payload) == snapshot)
    }

    @Test func onlyCurrentThemesAreAvailable() {
        #expect(AppTheme.allCases == [.imprint, .switchback])
        #expect(AthleteProfile().theme == .imprint)
    }

    @Test(arguments: ["forge", "bumperPlate", "thermal", "meetPoster", "wallTimer"])
    func retiredThemeKeepsProfileSettings(id: String) throws {
        let data = Data(#"{"theme":"\#(id)","unit":"lb","defaultRestSeconds":125}"#.utf8)
        let profile = try JSONDecoder().decode(AthleteProfile.self, from: data)
        #expect(profile.theme == .imprint)
        #expect(profile.unit == .lb)
        #expect(profile.defaultRestSeconds == 125)
        #expect(AppTheme(rawValue: id) == nil)
        let encoded = try JSONEncoder().encode(profile)
        #expect(String(decoding: encoded, as: UTF8.self).contains(#""theme":"imprint""#))
    }

    @Test func unknownThemeFallsBack() throws {
        let future = #"{"theme":"neon","unit":"kg"}"#
        let profile = try JSONDecoder().decode(AthleteProfile.self, from: Data(future.utf8))
        #expect(profile.theme == .imprint)
    }
}
