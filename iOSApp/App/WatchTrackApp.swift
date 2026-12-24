import SwiftData
import SwiftUI
import WatchTrackKit

@main
struct WatchTrackApp: App {
    @State private var model = PhoneAppModel.shared

    private var theme: TrainingTheme {
        #if DEBUG
        if let review = TrainingTheme.review { return TrainingTheme(review) }
        #endif
        return TrainingTheme(model.profile.theme)
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-liveReview") {
                LiveReview(theme: theme.id)
            } else {
                root
            }
            #else
            root
            #endif
        }
        .modelContainer(model.container)
    }

    private var root: some View {
            PhoneRootView()
                .environment(\.trainingTheme, theme)
                .preferredColorScheme(theme.scheme)
                .environment(model)
                .environment(model.live)
                .environment(model.body)
                .environment(model.media)
    }
}

/// Owns the long-lived pieces of the phone app.
@MainActor
@Observable
final class PhoneAppModel {
    static let shared = PhoneAppModel()

    let container: ModelContainer
    let live = LiveWorkoutMirror()
    let body: BodyTracker
    let media: MediaLibrary
    /// Records beaten by the most recent set or run logged on the phone. The UI shows them and clears this.
    var freshRecords: [PersonalRecord] = []
    var profile = AthleteProfile.load() {
        didSet { profile.save() }
    }
    /// Goes up each time the database is saved, here or by a sync.
    private(set) var revision = 0

    /// What the numbers on a screen depend on: the saved data, the unit, and the hour ("last 30 days" moves on).
    struct Stamp: Hashable {
        let revision: Int
        let unit: WeightUnit
        let hour: Int
    }
    var stamp: Stamp { Stamp(revision: revision, unit: profile.unit, hour: Int(Date.now.timeIntervalSinceReferenceDate / 3600)) }

    private init() {
        do {
            container = try WatchTrackSchema.makeContainer()
        } catch {
            print("WatchTrack: persistent store failed (\(error)); using in-memory store")
            container = try! WatchTrackSchema.makeContainer(inMemory: true)
        }
        body = BodyTracker(container: container)
        media = MediaLibrary(container: container)
        // The main context saves on the main thread, and tells observers before `save()` returns.
        NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: container.mainContext, queue: nil) { @Sendable _ in
            MainActor.assumeIsolated { PhoneAppModel.shared.revision += 1 }
        }
        live.install()
        let sync = SyncEngine.shared
        sync.onLiveMessage = { [weak self] message in self?.live.receive(message) }
        sync.onProfile = { [weak self] profile in self?.profile = profile }
        // A finished workout record from the watch closes the live card, even if the "ended" message was lost.
        sync.onItems = { [weak self] items in
            for case .session(let record) in items where record.endedAt != nil { self?.live.workoutEnded(record.id) }
        }
        live.isFinished = { [weak self] id in
            guard let context = self?.container.mainContext else { return false }
            let found = try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id && $0.endedAt != nil })).first
            return found != nil
        }
        sync.activate(container: container)
        TrainingQueries(context: container.mainContext).backfillDayIDs()
        applyChestAndBackRoutine()
    }

    /// One time: the lifter's own Chest & back day, in the order they train it.
    private func applyChestAndBackRoutine() {
        let key = "routine.chestBack.v1"
        guard !UserDefaults.standard.bool(forKey: key), let split = queries.activeSplit() else { return }
        let routine = ["cable-fly", "pec-deck", "incline-dumbbell-press", "dumbbell-press",
                       "lat-pulldown", "seated-cable-row", "shrug", "back-extension"]
        guard let day = split.days.first(where: {
            let title = $0.title.lowercased()
            return !$0.isRest && title.contains("chest") && title.contains("back")
        }) else { return }
        day.exerciseIDs = routine
        for muscle in [MuscleGroup.chest, .back, .shoulders] where !day.musclesRaw.contains(muscle.rawValue) {
            day.musclesRaw.append(muscle.rawValue)
        }
        SyncEngine.shared.send(writer.commit(split))
        UserDefaults.standard.set(true, forKey: key)
    }

    var writer: SessionWriter { SessionWriter(context: container.mainContext) }
    var queries: TrainingQueries { TrainingQueries(context: container.mainContext) }
    var records: RecordKeeper { RecordKeeper(context: container.mainContext) }

    /// Call after a set logged on the phone has been saved. Checks for personal records, syncs them,
    /// and returns the ones that beat a previous best (empty the first time an exercise is done).
    @discardableResult
    func checkRecords(for set: SetLog, in entry: ExerciseEntry, session: WorkoutSession) -> [PersonalRecord] {
        let outcome = records.evaluate(set: set, exerciseID: entry.exerciseID, exerciseName: entry.exerciseName, sessionID: session.id)
        SyncEngine.shared.send(outcome.sync)
        freshRecords = outcome.beaten
        return outcome.beaten
    }

    /// Recomputes every automatic PR from history (after deleting sessions, editing sets, or loading demo data).
    func rebuildRecords() {
        SyncEngine.shared.send(records.rebuild())
    }

    /// Run on launch and when returning to the foreground.
    func refreshOnForeground() async {
        live.refreshActivity()
        await body.refresh(profile: profile)
        media.reconcile()
    }

    /// Saves profile changes locally and on the watch.
    func updateProfile(_ change: (inout AthleteProfile) -> Void) {
        var p = profile
        change(&p)
        p.updatedAt = .now
        profile = p
        SyncEngine.shared.send(.profile(p))
        live.activities.retheme(p.theme)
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
