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
            switch message {
            case .command(let command): self?.strength.handle(command)
            case .start(let request): self?.receive(start: request)
            default: break
            }
        }
        sync.activate(container: container)
        TrainingQueries(context: container.mainContext).backfillDayIDs()
        // If the app closed mid-workout, carry on where it was. watchOS usually relaunches us with the running
        // HealthKit workout (see `handleActiveWorkoutRecovery`); give that a moment, then carry on without it.
        Task { [strength, cardio] in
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
            // Simulator check of GPS on walks: record a short one along the simulated location, then save it.
            if ProcessInfo.processInfo.arguments.contains("-debugStartWalk"), !cardio.isActive {
                await cardio.start(mode: .walk)
                try? await Task.sleep(for: .seconds(25))
                await cardio.end()
            }
            #endif
        }
    }

    var queries: TrainingQueries { TrainingQueries(context: container.mainContext) }

    /// The phone's latest "start this day", kept briefly so the launch from the phone can use it.
    private var startRequest: StartRequest?
    private static let usedStartKey = "start.lastUsedRequest"

    /// A start request from the phone: bring the split up to date with the phone's copy (so a swap made a moment
    /// ago counts), then start that day. Each request is used once; old ones (kept by the system) are ignored.
    func receive(start request: StartRequest) {
        guard request.isFresh, UserDefaults.standard.string(forKey: Self.usedStartKey) != request.id.uuidString else { return }
        if let split = request.split { _ = try? SyncApplier(context: container.mainContext).apply(.split(split)) }
        startRequest = request
        Task { await startRequested() }
    }

    private func startRequested() async {
        guard let request = startRequest, request.isFresh else { return }
        let split = request.split.flatMap { record in queries.split(id: record.id) } ?? queries.activeSplit()
        let day = request.dayID.flatMap { id in split?.days.first { $0.id == id } } ?? split.flatMap(queries.suggestedDay(for:))
        // A start already under way (a tap on the watch) finishes first.
        for _ in 0..<100 where strength.isStarting { try? await Task.sleep(for: .milliseconds(100)) }
        if strength.isActive {
            // Already started from the watch, maybe before the swap arrived: follow the phone while nothing is logged.
            if let day, let split { strength.switchDay(to: day, split: split) }
        } else {
            await strength.start(day: day, split: split)
        }
        startRequest = nil
        UserDefaults.standard.set(request.id.uuidString, forKey: Self.usedStartKey)
    }

    /// Starts the day the phone asked for, or today's suggested day (used when the phone launches the watch app).
    /// The phone's request travels separately from the launch, so wait a moment for it before choosing alone.
    func startSuggestedWorkout() async {
        for _ in 0..<15 where startRequest == nil && !strength.isActive { try? await Task.sleep(for: .milliseconds(200)) }
        if startRequest != nil { await startRequested(); return }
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
