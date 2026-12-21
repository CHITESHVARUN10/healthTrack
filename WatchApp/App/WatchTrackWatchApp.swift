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
        // If the app closed mid-workout, carry on where it was. watchOS usually relaunches us with the running
        // HealthKit workout (see `handleActiveWorkoutRecovery`); give that a moment, then carry on without it.
        Task { [strength] in
            try? await Task.sleep(for: .seconds(3))
            await strength.resume(recovered: nil)
            #if DEBUG
            // Simulator check of carrying on after a crash: start a workout mid-set, kill the app, relaunch.
            if ProcessInfo.processInfo.arguments.contains("-debugStartCurl"), !strength.isActive,
               let curl = ExerciseCatalog.definition(for: "barbell-curl") {
                await strength.start(day: nil, split: nil)
                strength.selectExercise(curl)
                strength.startSet()
            }
            #endif
        }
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
    /// watchOS relaunched the app after it closed during a workout; HealthKit kept the workout running.
    func handleActiveWorkoutRecovery() {
        HealthService.shared.store.recoverActiveWorkoutSession { @Sendable session, _ in
            guard let session else { return }
            Task { @MainActor in
                let model = WatchAppModel.shared
                switch session.workoutConfiguration.activityType {
                case .running, .walking:
                    // Runs aren't carried on yet: end it so what was recorded still reaches Health.
                    session.end()
                default:
                    await model.strength.resume(recovered: session)
                }
            }
        }
    }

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
