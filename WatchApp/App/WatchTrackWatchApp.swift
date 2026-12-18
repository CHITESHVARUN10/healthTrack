import HealthKit
import SwiftData
import SwiftUI
import WatchKit
import WatchTrackKit

@main
struct WatchTrackWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: WatchAppDelegate
    @State private var model = WatchAppModel.shared

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(model)
                .environment(model.strength)
                .environment(model.cardio)
        }
        .modelContainer(model.container)
    }
}

/// Owns the long-lived pieces of the watch app.
@MainActor
@Observable
final class WatchAppModel {
    static let shared = WatchAppModel()

    let container: ModelContainer
    let strength: StrengthWorkoutController
    let cardio: CardioWorkoutController
    var profile = AthleteProfile.load()

    private init() {
        do {
            container = try WatchTrackSchema.makeContainer()
        } catch {
            // A broken store should not brick the app at the gym; fall back to memory and say so in logs.
            print("WatchTrack: persistent store failed (\(error)); using in-memory store")
            container = try! WatchTrackSchema.makeContainer(inMemory: true)
        }
        strength = StrengthWorkoutController(container: container)
        cardio = CardioWorkoutController(container: container)

        let sync = SyncEngine.shared
        sync.onProfile = { [weak self] profile in self?.profile = profile }
        sync.onLiveMessage = { [weak self] message in
            if case .command(let command) = message { self?.strength.handle(command) }
        }
        sync.activate(container: container)
        TrainingQueries(context: container.mainContext).backfillDayIDs()
    }

    var queries: TrainingQueries { TrainingQueries(context: container.mainContext) }

    /// Starts today's suggested day (used when the phone launches the watch app).
    func startSuggestedWorkout() async {
        let split = queries.activeSplit()
        let day = split.flatMap(queries.suggestedDay(for:))
        await strength.start(day: day, split: split)
    }
}

final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    /// The phone's "Start on watch" button lands here via `HKHealthStore.startWatchApp(toHandle:)`.
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        Task { @MainActor in
            let model = WatchAppModel.shared
            switch workoutConfiguration.activityType {
            case .running:
                await model.cardio.start(mode: workoutConfiguration.locationType == .indoor ? .treadmillRun : .run)
            case .walking:
                await model.cardio.start(mode: workoutConfiguration.locationType == .indoor ? .treadmillWalk : .walk)
            default: await model.startSuggestedWorkout()
            }
        }
    }
}
