import SwiftData
import SwiftUI
import WatchTrackKit

@main
struct WatchTrackApp: App {
    @State private var model = PhoneAppModel.shared

    var body: some Scene {
        WindowGroup {
            PhoneRootView()
                .environment(model)
                .environment(model.live)
        }
        .modelContainer(model.container)
    }
}

/// Owns the long-lived pieces of the phone app.
@MainActor
@Observable
final class PhoneAppModel {
    static let shared = PhoneAppModel()

    let container: ModelContainer
    let live = LiveWorkoutMirror()
    var profile = AthleteProfile.load() {
        didSet { profile.save() }
    }

    private init() {
        do {
            container = try WatchTrackSchema.makeContainer()
        } catch {
            print("WatchTrack: persistent store failed (\(error)); using in-memory store")
            container = try! WatchTrackSchema.makeContainer(inMemory: true)
        }
        live.install()
        let sync = SyncEngine.shared
        sync.onLiveMessage = { [weak self] message in self?.live.receive(message) }
        sync.onProfile = { [weak self] profile in self?.profile = profile }
        sync.activate(container: container)
    }

    var writer: SessionWriter { SessionWriter(context: container.mainContext) }
    var queries: TrainingQueries { TrainingQueries(context: container.mainContext) }

    /// Saves profile changes locally and on the watch.
    func updateProfile(_ change: (inout AthleteProfile) -> Void) {
        var p = profile
        change(&p)
        p.updatedAt = .now
        profile = p
        SyncEngine.shared.send(.profile(p))
    }

    /// Pulls resting heart rate and age from Health.
    func refreshFromHealth() async {
        try? await HealthService.shared.requestAuthorization()
        let refreshed = await HealthService.shared.refresh(profile)
        if refreshed != profile {
            profile = refreshed
            SyncEngine.shared.send(.profile(refreshed))
        }
    }
}
