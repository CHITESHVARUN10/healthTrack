import CoreMotion
import Foundation
import HealthKit
import SwiftData
import WatchTrackKit

/// Runs a strength workout on the watch.
///
/// Flow: start → choose exercise → reps are counted from wrist motion → the set ends on its own when the
/// reps stop (or on a tap) → confirm weight and reps → rest while heart-rate recovery is measured →
/// lifting again starts the next set automatically → … → finish exercise → … → end workout.
///
/// The watch is the single authority for a running workout. Every change produces a `LiveSnapshot`
/// that is mirrored to the phone; the phone answers with `LiveCommand`s, handled by `handle(_:)`.
@MainActor
@Observable
final class StrengthWorkoutController: NSObject {
    // MARK: Observable state for the UI

    private(set) var phase: LivePhase = .choosingExercise
    private(set) var isActive = false
    private(set) var dayTitle = ""
    private(set) var startedAt: Date?
    private(set) var heartRate: Double?
    private(set) var activeEnergy: Double?
    private(set) var dayMuscles: [MuscleGroup] = []
    private(set) var plannedExercises: [ExerciseDefinition] = []
    private(set) var completedExerciseIDs: [String] = []
    private(set) var currentExercise: ExerciseDefinition?
    /// Reps counted so far in the current set.
    private(set) var liveReps: [TimedRep] = []
    /// The set waiting for weight/reps confirmation.
    private(set) var pending: PendingSet?
    /// Sets logged for the current exercise in this session.
    private(set) var loggedSets: [LoggedSetSummary] = []
    private(set) var restEndsAt: Date?
    private(set) var unit: WeightUnit = .kg
    private(set) var summary: WorkoutSummary?
    /// Records the last saved set beat. Cleared when the next set starts.
    private(set) var newRecords: [PersonalRecord] = []
    /// Records beaten during this workout, for the summary.
    private(set) var workoutRecords: [PersonalRecord] = []
    var errorMessage: String?

    var setNumber: Int { loggedSets.count + 1 }
    var canCountReps: Bool { currentExercise?.pattern.isTrackable ?? false }
    /// The smallest load change you can make on this exercise (5 kg on a barbell, 2.5 kg dumbbells…).
    var weightStep: Double { WeightSteps.step(for: currentExercise, unit: unit) }

    // MARK: Private

    private let container: ModelContainer
    private let motion = MotionTracker()
    private var hkSession: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var session: WorkoutSession?
    private var entry: ExerciseEntry?
    private var profile = AthleteProfile.load()
    private var heartSamples: [(date: Date, bpm: Double)] = []
    private var setStartedAt: Date?
    private var pendingTimes: (start: Date, end: Date, reason: SetEndReason, metrics: SetMetrics, reps: [TimedRep])?
    /// Reps seen while resting; three alike in a row start the next set hands-free.
    private var restReps: [TimedRep] = []
    private var startGate = SetStartGate()
    /// Set by a hands-free start: the set is shown and counted from the first rep, but stays provisional until
    /// three alike reps confirm it. If it stops short (walking, adjusting, unracking), it is dropped and the
    /// screen goes back to where it was. Holds the phase to go back to.
    private var provisional: LivePhase?
    private(set) var isStarting = false
    /// When the last set was saved: re-racking and walking away right after a set never start the next one.
    private var lastLoggedAt: Date?
    /// Drops a provisional set when no further rep follows (one stray movement never ends a set on its own).
    private var provisionalTimeout: Task<Void, Never>?
    /// Steps counted by the watch during the workout, to tell walking between sets from reps.
    private let pedometer = CMPedometer()
    private var stepLog: [(date: Date, steps: Int)] = []
    private var restTask: Task<Void, Never>?
    /// Set once the weight or reps of the pending set have been changed (see `pendingTouched`).
    private var isPendingTouched = false

    private var writer: SessionWriter { SessionWriter(context: container.mainContext) }
    private var queries: TrainingQueries { TrainingQueries(context: container.mainContext) }

    init(container: ModelContainer) {
        self.container = container
        super.init()
        motion.onEvent = { [weak self] event in self?.handle(motion: event) }
    }

    // MARK: - Lifecycle

    /// Starts a workout for a split day (or an empty free session when `day` is nil).
    /// `oneOff` marks a swapped day that shouldn't move the rotation; nil follows today's swap, if any.
    func start(day: SplitDay?, split: TrainingSplit?, oneOff: Bool? = nil) async {
        // One start at a time: the phone's launch and a tap on the watch can arrive together, and the second
        // used to replace the first (that's how a swapped day turned back into Arms).
        guard !isActive, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        // A workout cut short by the app closing carries on rather than starting over.
        if await resume(recovered: nil) { return }
        errorMessage = nil
        let health = HealthService.shared
        var asksHealth = true
        #if DEBUG
        asksHealth = !ProcessInfo.processInfo.arguments.contains("-debugStartCurl") // simulator check, no prompt to tap
        #endif
        if asksHealth {
            do { try await health.requestAuthorization() } catch { errorMessage = "Health access is needed to read heart rate." }
        }
        profile = await health.refresh(AthleteProfile.load())
        profile.save()
        unit = profile.unit

        let title = day?.title ?? "Free session"
        dayTitle = title
        plannedExercises = (day?.exerciseIDs ?? []).compactMap(queries.exercise(id:))
        dayMuscles = day.map {
            ExerciseCatalog.browseMuscles(title: $0.title, configured: $0.muscles, planned: plannedExercises)
        } ?? []
        completedExerciseIDs = []
        heartSamples = []
        summary = nil
        newRecords = []
        workoutRecords = []
        let now = Date.now
        startedAt = now
        let skipsRotation = oneOff ?? (day.flatMap { d in split.map { queries.isOneOff(d, in: $0, now: now) } } ?? false)
        session = writer.startSession(dayTitle: title, splitID: split?.id, dayIndex: day?.index, dayID: day?.id,
                                      oneOff: skipsRotation, source: .watch, at: now)

        await beginHealthSession(at: now)
        startStepCounting(from: now)
        isActive = true
        phase = .choosingExercise
        Haptics.started()
        publish()
    }

    /// Changes which day a workout that has only just begun is for: the phone asked for a different day than
    /// the one the watch picked (a tap on the watch beat the phone's request). Only before anything is logged.
    @discardableResult
    func switchDay(to day: SplitDay, split: TrainingSplit) -> Bool {
        guard isActive, let session, session.splitDayID != day.id, pending == nil, liveReps.isEmpty,
              session.entries.allSatisfy({ $0.sets.isEmpty }) else { return false }
        dayTitle = day.title
        plannedExercises = day.exerciseIDs.compactMap(queries.exercise(id:))
        dayMuscles = ExerciseCatalog.browseMuscles(title: day.title, configured: day.muscles, planned: plannedExercises)
        session.dayTitle = day.title
        session.splitID = split.id
        session.splitDayIndex = day.index
        session.splitDayID = day.id
        session.oneOff = queries.isOneOff(day, in: split, now: session.startedAt) ? true : nil
        SyncEngine.shared.send(writer.commit(session))
        saveResumeState()
        publish()
        return true
    }

    /// Starts the HealthKit workout (heart rate, calories, keeps the app running) and mirrors it to the phone.
    private func beginHealthSession(at date: Date) async {
        let health = HealthService.shared
        let config = HKWorkoutConfiguration()
        config.activityType = .traditionalStrengthTraining
        config.locationType = .indoor
        do {
            let hk = try HKWorkoutSession(healthStore: health.store, configuration: config)
            let builder = hk.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: health.store, workoutConfiguration: config)
            hk.delegate = self
            builder.delegate = self
            self.hkSession = hk
            self.builder = builder
            hk.startActivity(with: date)
            try await builder.beginCollection(at: date)
            // Mirror to the iPhone so it can show the set live and send weights back.
            try? await hk.startMirroringToCompanionDevice()
        } catch {
            errorMessage = "Couldn't start the workout session: \(error.localizedDescription)"
        }
    }

    // MARK: - Carrying on after the app closes

    /// Where the workout was, saved on every change so a crash or the system closing the app loses nothing.
    private struct ResumeState: Codable {
        var sessionID: UUID
        var plannedExerciseIDs: [String]
        var dayMuscles: [MuscleGroup]?
        var completedExerciseIDs: [String]
        var currentExerciseID: String?
        var phase: LivePhase
        var setStartedAt: Date?
        var liveRepCount: Int
        var restEndsAt: Date?
        var pending: PendingSet?
        var pendingStart: Date?
        var pendingEnd: Date?
        var pendingReason: SetEndReason?
        var pendingMetrics: SetMetrics?
        var pendingDetected: Int?
    }

    private static let resumeKey = "strength.resume.v1"
    private var lastSavedResume: Data?

    private func saveResumeState() {
        guard isActive, let session else { return }
        let state = ResumeState(sessionID: session.id, plannedExerciseIDs: plannedExercises.map(\.id),
                                dayMuscles: dayMuscles, completedExerciseIDs: completedExerciseIDs, currentExerciseID: currentExercise?.id,
                                phase: phase, setStartedAt: setStartedAt, liveRepCount: liveReps.count, restEndsAt: restEndsAt,
                                pending: pending, pendingStart: pendingTimes?.start, pendingEnd: pendingTimes?.end,
                                pendingReason: pendingTimes?.reason, pendingMetrics: pendingTimes?.metrics,
                                pendingDetected: pendingTimes?.reps.count)
        guard let data = try? JSONEncoder().encode(state), data != lastSavedResume else { return }
        lastSavedResume = data
        UserDefaults.standard.set(data, forKey: Self.resumeKey)
    }

    private func clearResumeState() {
        lastSavedResume = nil
        UserDefaults.standard.removeObject(forKey: Self.resumeKey)
    }

    /// Picks the workout back up after the app was closed mid-workout: same session, exercise, logged sets, and
    /// the set that was being lifted or confirmed. `recovered` is HealthKit's running workout, when watchOS
    /// relaunched the app to recover it. Returns false when there's nothing to carry on.
    @discardableResult
    func resume(recovered: HKWorkoutSession?) async -> Bool {
        guard !isActive else {
            // Already carried on with a fresh HealthKit workout: close the recovered one so it saves to Health.
            if let recovered, recovered !== hkSession { await Self.close(recovered) }
            return isActive
        }
        guard let data = UserDefaults.standard.data(forKey: Self.resumeKey),
              let state = try? JSONDecoder().decode(ResumeState.self, from: data) else {
            if let recovered { await Self.close(recovered) }
            return false
        }
        let id = state.sessionID
        let stored = try? container.mainContext.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })).first
        guard let stored, stored.endedAt == nil else {
            clearResumeState()
            if let recovered { await Self.close(recovered) }
            return false
        }
        // Too old to be the same visit to the gym: close it where the last set ended.
        let lastActivity = stored.entries.flatMap(\.sets).map(\.endedAt).max() ?? stored.startedAt
        if Date.now.timeIntervalSince(lastActivity) > 3 * 3600 {
            writer.finish(stored, at: lastActivity)
            SyncEngine.shared.send(writer.commit(stored))
            clearResumeState()
            if let recovered { await Self.close(recovered) }
            return false
        }

        profile = AthleteProfile.load()
        unit = profile.unit
        session = stored
        dayTitle = stored.dayTitle
        startedAt = stored.startedAt
        plannedExercises = state.plannedExerciseIDs.compactMap(queries.exercise(id:))
        if let saved = state.dayMuscles {
            dayMuscles = saved
        } else if stored.splitID != nil {
            let day = queries.activeSplit()?.day(for: stored)
            dayMuscles = ExerciseCatalog.browseMuscles(title: stored.dayTitle, configured: day?.muscles ?? [],
                                                      planned: plannedExercises)
        } else {
            dayMuscles = []
        }
        completedExerciseIDs = state.completedExerciseIDs
        heartSamples = []
        summary = nil
        newRecords = []
        workoutRecords = []
        restReps = []
        startGate.reset()
        provisional = nil
        currentExercise = state.currentExerciseID.flatMap(queries.exercise(id:))
        entry = currentExercise.map { writer.entry(for: $0, in: stored) }
        loggedSets = (entry?.orderedSets ?? []).map { LoggedSetSummary(reps: $0.reps, weight: $0.weight, grind: $0.metrics?.grind) }
        liveReps = []
        setStartedAt = nil
        pending = nil
        pendingTimes = nil

        if let recovered {
            let builder = recovered.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: HealthService.shared.store,
                                                         workoutConfiguration: recovered.workoutConfiguration)
            recovered.delegate = self
            builder.delegate = self
            hkSession = recovered
            self.builder = builder
            try? await recovered.startMirroringToCompanionDevice()
        } else {
            await beginHealthSession(at: .now)
        }
        startStepCounting(from: .now)
        isActive = true

        let placeholders = { (count: Int, at: Date) in
            (0..<count).map { TimedRep(index: $0, start: at, end: at, amplitude: 0, tremor: 0) }
        }
        if currentExercise != nil, let saved = state.pending, let start = state.pendingStart, let end = state.pendingEnd {
            // A set was waiting for weight and reps: put it back exactly as it was.
            pending = saved
            pendingTimes = (start, end, state.pendingReason ?? .manual, state.pendingMetrics ?? SetMetrics(),
                            placeholders(state.pendingDetected ?? saved.detectedReps, end))
            liveReps = pendingTimes?.reps ?? []
            phase = .logging
        } else if let currentExercise, state.phase == .lifting, let start = state.setStartedAt, state.liveRepCount > 0 || !canCountReps {
            // Mid-set: keep the reps counted so far as a set to confirm, so the lifter only checks the numbers.
            let reps = placeholders(state.liveRepCount, start)
            let previous = queries.previousSets(exerciseID: currentExercise.id, excluding: stored.id)
                .map { (weight: $0.unit.convert($0.weight, to: unit), reps: $0.reps, grind: $0.metrics?.grind) }
            let suggested = LoadAdvisor.suggestedWeight(currentSets: loggedSets.map { (weight: $0.weight, reps: $0.reps, grind: $0.grind) },
                                                        previousSets: previous, unit: unit, step: weightStep) ?? 0
            let repGuess = canCountReps ? state.liveRepCount : (loggedSets.last?.reps ?? 10)
            let now = Date.now
            pending = PendingSet(setID: UUID(), detectedReps: repGuess, suggestedWeight: suggested,
                                 durationSeconds: now.timeIntervalSince(start), grind: nil)
            pendingTimes = (start, now, .manual, SetMetrics(), reps)
            liveReps = reps
            phase = .logging
        } else if let currentExercise {
            phase = .ready
            if canCountReps { motion.arm(for: currentExercise) }
            if state.phase == .resting, let ends = state.restEndsAt, ends > .now { beginRest(until: ends) }
        } else {
            phase = .choosingExercise
        }
        Haptics.started()
        publish()
        return true
    }

    /// Ends a HealthKit workout we can't use, saving what it recorded to Health.
    private static func close(_ session: HKWorkoutSession) async {
        let builder = session.associatedWorkoutBuilder()
        session.end()
        try? await builder.endCollection(at: .now)
        _ = try? await builder.finishWorkout()
    }

    func selectExercise(_ exercise: ExerciseDefinition) {
        guard let session, phase != .logging else { return }
        cancelRest()
        currentExercise = exercise
        entry = writer.entry(for: exercise, in: session)
        loggedSets = (entry?.orderedSets ?? []).map { LoggedSetSummary(reps: $0.reps, weight: $0.weight, grind: $0.metrics?.grind) }
        if !plannedExercises.contains(where: { $0.id == exercise.id }) { plannedExercises.append(exercise) }
        liveReps = []
        restReps = []
        startGate.reset()
        provisional = nil
        setStartedAt = nil
        phase = .ready
        if exercise.pattern.isTrackable { motion.arm(for: exercise) } else { motion.stop() }
        publish()
    }

    /// Manual start, for movements the watch cannot count (leg press, planks) or when the lifter prefers to tap.
    func startSet() {
        guard phase == .ready || phase == .resting else { return }
        cancelRest()
        newRecords = []
        let now = Date.now
        setStartedAt = now
        liveReps = []
        restReps = []
        startGate.reset()
        // Anything counted before the tap was setup (walking over, gripping, unracking).
        if canCountReps { motion.begin(at: now.addingTimeInterval(-0.5)) }
        phase = .lifting
        publish()
    }

    /// Manual end. The watch also ends sets on its own when the reps stop.
    func endSet() async {
        guard phase == .lifting || (phase == .ready && !liveReps.isEmpty) else { return }
        let reps = canCountReps ? await motion.finish() : []
        closeSet(reps: reps.isEmpty ? liveReps : reps, end: .now, reason: .manual)
    }

    /// The lifter is changing the weight or reps: they're done lifting, so arm movement no longer reopens the set.
    func pendingTouched() {
        guard phase == .logging, !isPendingTouched else { return }
        isPendingTouched = true
    }

    func logPendingSet(weight: Double, reps: Int, feltEffort: Int?) {
        guard let pending, var times = pendingTimes, let entry, let session else { return }
        if canCountReps {
            motion.keepRecording(of: entry.exerciseID, from: times.start, to: times.end, detected: times.reps.count, logged: reps)
        }
        // How hard it felt counts for half the grind score, so fold it in before saving.
        times.metrics.grind = Effort.grind(metrics: times.metrics, profile: profile, feltEffort: feltEffort)
        let set = writer.addSet(to: entry, id: pending.setID, startedAt: times.start, endedAt: times.end, reps: reps,
                                detectedReps: canCountReps ? times.reps.count : nil, weight: weight, unit: unit,
                                feltEffort: feltEffort, endReason: times.reason, metrics: times.metrics)
        SyncEngine.shared.send(writer.commit(session))
        let outcome = RecordKeeper(context: container.mainContext)
            .evaluate(set: set, exerciseID: entry.exerciseID, exerciseName: entry.exerciseName, sessionID: session.id)
        SyncEngine.shared.send(outcome.sync)
        newRecords = outcome.beaten
        workoutRecords += outcome.beaten
        if !outcome.beaten.isEmpty { Haptics.personalRecord() }
        loggedSets.append(LoggedSetSummary(reps: reps, weight: weight, grind: times.metrics.grind))
        lastLoggedAt = .now
        Haptics.saved()
        scheduleRecoveryMeasurement(setID: pending.setID, start: times.start, end: times.end)
        self.pending = nil
        pendingTimes = nil
        beginRest()
    }

    func discardPendingSet() {
        guard pending != nil else { return }
        pending = nil
        pendingTimes = nil
        liveReps = []
        phase = .ready
        if let currentExercise, canCountReps { motion.arm(for: currentExercise) }
        publish()
    }

    func skipRest() {
        guard phase == .resting else { return }
        cancelRest()
        phase = .ready
        publish()
    }

    func finishExercise() {
        if pending != nil, let suggested = pending?.suggestedWeight, let reps = pending?.detectedReps {
            logPendingSet(weight: suggested, reps: reps, feltEffort: nil)
        }
        cancelRest()
        motion.stop()
        if let currentExercise, !loggedSets.isEmpty, !completedExerciseIDs.contains(currentExercise.id) {
            completedExerciseIDs.append(currentExercise.id)
        }
        currentExercise = nil
        entry = nil
        loggedSets = []
        provisional = nil
        liveReps = []
        phase = .choosingExercise
        publish()
    }

    /// Ends the workout. The summary shows at once; HealthKit is wrapped up afterwards.
    ///
    /// Order matters: the phone is told first (over the mirrored session, which closes with the workout),
    /// then the HealthKit session is ended, and only then is the builder finished. `finishWorkout` waits for
    /// the session to end, so finishing first left the watch stuck on "Ending…" until it timed out.
    func endWorkout() async {
        guard isActive, let session else { return }
        if let pending { logPendingSet(weight: pending.suggestedWeight, reps: pending.detectedReps, feltEffort: nil) }
        cancelRest()
        motion.stop()
        pedometer.stopUpdates()
        let end = Date.now

        // 1. Save and show the summary straight away (heart rate from our own samples for now).
        for e in session.entries where e.sets.isEmpty { container.mainContext.delete(e) }
        writer.finish(session, at: end, averageHeartRate: heartSamples.map(\.bpm).average,
                      maxHeartRate: heartSamples.map(\.bpm).max(), activeEnergyKcal: activeEnergy)
        SyncEngine.shared.send(writer.commit(session))
        clearResumeState()
        phase = .finished
        // Ending during an exercise finishes it.
        if let currentExercise, !loggedSets.isEmpty, !completedExerciseIDs.contains(currentExercise.id) {
            completedExerciseIDs.append(currentExercise.id)
        }
        let finalSnapshot = snapshot
        summary = WorkoutSummary(session: session)
        isActive = false   // a second End press (watch or phone) now does nothing
        let hk = hkSession, builder = self.builder
        hkSession = nil
        self.builder = nil
        self.session = nil
        currentExercise = nil

        // 2. Tell the phone while the mirrored channel is still open, on both channels, without waiting long.
        if let hk {
            for message in [finalSnapshot.map(LiveMessage.snapshot), .ended(sessionID: session.id)].compactMap({ $0 }) {
                if let data = try? message.encoded() { hk.sendToRemoteWorkoutSession(data: data) { @Sendable _, _ in } }
            }
        }
        if let finalSnapshot { SyncEngine.shared.sendLive(.snapshot(finalSnapshot)) }
        SyncEngine.shared.sendLive(.ended(sessionID: session.id))
        try? await Task.sleep(for: .seconds(1.5))

        // 3. End HealthKit, then finish the builder, then fill in Health's heart rate and calories.
        hk?.end()
        guard let builder else { return }
        try? await builder.endCollection(at: end)
        _ = try? await builder.finishWorkout()
        let hr = builder.statistics(for: HKQuantityType(.heartRate))
        let avg = hr?.averageQuantity()?.doubleValue(for: .beatsPerMinute)
        let max = hr?.maximumQuantity()?.doubleValue(for: .beatsPerMinute)
        let kcal = builder.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
        guard avg != nil || max != nil || kcal != nil else { return }
        writer.finish(session, at: end, averageHeartRate: avg, maxHeartRate: max, activeEnergyKcal: kcal)
        SyncEngine.shared.send(writer.commit(session))
        if summary != nil { summary = WorkoutSummary(session: session) }
    }

    /// Clears the summary after it has been shown.
    func dismissSummary() {
        summary = nil
        phase = .choosingExercise
    }

    // MARK: - Commands from the phone

    func handle(_ command: LiveCommand) {
        switch command {
        case .selectExercise(let id):
            if let def = queries.exercise(id: id) { selectExercise(def) }
        case .startSet: startSet()
        case .endSet: Task { await endSet() }
        case .logSet(let setID, let weight, let reps, let felt):
            if pending?.setID == setID { logPendingSet(weight: weight, reps: reps, feltEffort: felt) }
        case .discardSet(let setID):
            if pending?.setID == setID { discardPendingSet() }
        case .skipRest: skipRest()
        case .finishExercise: finishExercise()
        case .endWorkout: Task { await endWorkout() }
        }
    }

    // MARK: - Motion

    private func handle(motion event: MotionEvent) {
        switch event {
        case .rep(let rep):
            received(rep)
        case .recounted(let reps):
            recounted(reps)
        case .setResumed(let reps):
            // More reps while the weight is waiting to be confirmed: the set wasn't over, so carry on with it.
            guard phase == .logging, pendingTimes?.reason == .autoDetected, !isPendingTouched else { return }
            pending = nil
            pendingTimes = nil
            liveReps = duringSet(reps)
            phase = .lifting
            Haptics.rep()
            publish()
        case .setEnded(let lastRepEnd):
            if provisional != nil, phase == .lifting {
                // Stopped before three alike reps: not a set after all.
                dropProvisionalSet()
                return
            }
            guard phase == .lifting else {
                // Stray movement ended a "set" that never started: re-arm so the real set is still counted.
                restReps = []
                startGate.reset()
                if let currentExercise, canCountReps, phase == .ready || phase == .resting { motion.arm(for: currentExercise) }
                return
            }
            Task {
                // Keep listening: two more reps like these reopen the set.
                let reps = await motion.counted()
                guard phase == .lifting else { return }
                closeSet(reps: reps.isEmpty ? liveReps : reps, end: lastRepEnd, reason: .autoDetected)
            }
        }
    }

    /// Drops stray reps from before the set began (e.g. picking the dumbbells up).
    private func duringSet(_ reps: [TimedRep]) -> [TimedRep] {
        setStartedAt.map { start in reps.filter { $0.start >= start.addingTimeInterval(-0.5) } } ?? reps
    }

    /// The count was corrected: earlier movements turned out to be setup, or another signal sees the reps better.
    private func recounted(_ reps: [TimedRep]) {
        switch phase {
        case .lifting where provisional == nil:
            liveReps = duringSet(reps)
            publish()
        case .lifting:
            // Not confirmed yet: judge the corrected reps from the start.
            guard !reps.isEmpty else { return dropProvisionalSet() }
            startGate.reset()
            liveReps = []
            for rep in reps where phase == .lifting { received(rep) }
        case .ready, .resting:
            for rep in reps { received(rep) }
        default:
            break
        }
    }

    private func received(_ rep: TimedRep) {
        switch phase {
        case .lifting:
            if provisional != nil {
                // Still provisional: keep checking the reps look like one steady set.
                let confirmed = startGate.add(gateRep(rep))
                if startGate.run.count == 1 {
                    // Didn't match the earlier ones (setup movement first): the set starts here instead.
                    liveReps = [rep]
                    setStartedAt = rep.start
                    motion.discardReps(before: rep.start.addingTimeInterval(-0.3))
                } else {
                    liveReps.append(rep)
                }
                // Step counts arrive a few seconds late, so keep checking: walking drops the provisional set.
                if steps(from: liveReps[0].start.addingTimeInterval(-3), to: rep.end) >= 3 {
                    dropProvisionalSet()
                    return
                }
                if confirmed {
                    if steps(from: liveReps[0].start.addingTimeInterval(-2), to: rep.end) >= 4 {
                        // The watch counted steps meanwhile: that was walking around, not a set.
                        dropProvisionalSet()
                        return
                    }
                    provisional = nil
                    provisionalTimeout?.cancel()
                    startGate.reset()
                    cancelRest()
                }
            } else {
                liveReps.append(rep)
            }
            if provisional != nil { scheduleProvisionalTimeout(after: rep) }
            Haptics.rep()
        case .ready, .resting:
            // Show the set from the very first rep so the lifter knows it's counting. It's provisional until
            // three alike reps confirm it (see `provisional`); walking with steps never opens one.
            guard !isWalking(around: rep), lastLoggedAt.map({ rep.start.timeIntervalSince($0) > 8 }) ?? true else { return }
            provisional = phase
            startGate.reset()
            _ = startGate.add(gateRep(rep))
            newRecords = []
            setStartedAt = rep.start
            liveReps = [rep]
            restReps = []
            motion.discardReps(before: rep.start.addingTimeInterval(-0.3))
            phase = .lifting
            scheduleProvisionalTimeout(after: rep)
            Haptics.rep()
        default:
            return
        }
        publish()
    }

    /// The watch counted steps just before or during this movement: walking between sets, not a rep.
    private func isWalking(around rep: TimedRep) -> Bool {
        steps(from: rep.start.addingTimeInterval(-8), to: rep.end) >= 4
    }

    private func gateRep(_ rep: TimedRep) -> SetStartGate.Rep {
        .init(start: rep.start.timeIntervalSinceReferenceDate, end: rep.end.timeIntervalSinceReferenceDate, amplitude: rep.amplitude)
    }

    /// Waits about two rep-lengths (5–9 s) for the next rep; if none comes, the provisional set is dropped.
    private func scheduleProvisionalTimeout(after rep: TimedRep) {
        provisionalTimeout?.cancel()
        let wait = min(max(rep.duration * 2.5, 5), 9)
        provisionalTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self, self.provisional != nil, self.phase == .lifting,
                  self.liveReps.last == rep else { return }
            self.dropProvisionalSet()
        }
    }

    /// Takes back a provisional hands-free set: back to the rest timer (if it's still running) or ready.
    private func dropProvisionalSet() {
        let back = provisional
        provisional = nil
        provisionalTimeout?.cancel()
        startGate.reset()
        liveReps = []
        restReps = []
        setStartedAt = nil
        if back == .resting, let ends = restEndsAt, ends > .now {
            phase = .resting
        } else {
            restEndsAt = nil
            phase = .ready
        }
        if let currentExercise, canCountReps { motion.arm(for: currentExercise) }
        publish()
    }

    private func closeSet(reps allReps: [TimedRep], end: Date, reason: SetEndReason) {
        // Ending a set by hand confirms it, however many reps it has.
        provisional = nil
        provisionalTimeout?.cancel()
        guard let currentExercise else { return }
        let reps = duringSet(allReps)
        let start = setStartedAt ?? reps.first?.start ?? end.addingTimeInterval(-30)
        var metrics = SetMetrics(
            heartRateAtStart: heartRate(at: start),
            heartRatePeak: peakHeartRate(from: start, to: end.addingTimeInterval(10)),
            heartRateAtEnd: heartRate(at: end),
            repDurations: reps.map(\.duration),
            repAmplitudes: reps.map(\.amplitude),
            repTremor: reps.map(\.tremor)
        )
        metrics.grind = Effort.grind(metrics: metrics, profile: profile)

        let previous = queries.previousSets(exerciseID: currentExercise.id, excluding: session?.id)
            .map { (weight: $0.unit.convert($0.weight, to: unit), reps: $0.reps, grind: $0.metrics?.grind) }
        let current = loggedSets.map { (weight: $0.weight, reps: $0.reps, grind: $0.grind) }
        let suggested = LoadAdvisor.suggestedWeight(currentSets: current, previousSets: previous, unit: unit, step: weightStep) ?? 0

        let id = UUID()
        // Untracked movements start the reps field from the last set instead of zero. Tracked ones add the
        // correction this lifter keeps making for this exercise (e.g. the watch always misses the last rep).
        let learned = canCountReps ? RepCalibration.offset(queries.repCorrections(exerciseID: currentExercise.id, since: RepCalibration.trustedSince)) : 0
        let repGuess = canCountReps ? max(reps.count + (reps.isEmpty ? 0 : learned), 0) : (loggedSets.last?.reps ?? 10)
        pending = PendingSet(setID: id, detectedReps: repGuess, suggestedWeight: suggested,
                             durationSeconds: end.timeIntervalSince(start), grind: metrics.grind)
        pendingTimes = (start, end, reason, metrics, reps)
        liveReps = reps
        isPendingTouched = false
        phase = .logging
        Haptics.setEnded()
        publish()
    }

    // MARK: - Rest & recovery

    private func beginRest(until end: Date? = nil) {
        phase = .resting
        restReps = []
        startGate.reset()
        let ends = end ?? Date.now.addingTimeInterval(TimeInterval(profile.defaultRestSeconds))
        restEndsAt = ends
        if let currentExercise, canCountReps { motion.arm(for: currentExercise) }
        restTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(ends.timeIntervalSinceNow, 0)))
            guard !Task.isCancelled, let self, self.phase == .resting else { return }
            Haptics.restOver()
            self.restEndsAt = nil
            self.phase = .ready
            self.publish()
        }
        publish()
    }

    private func cancelRest() {
        restTask?.cancel()
        restTask = nil
        restEndsAt = nil
    }

    /// 60 s after a set, record how far heart rate has fallen from its peak and refine the grind score.
    private func scheduleRecoveryMeasurement(setID: UUID, start: Date, end: Date) {
        guard let session else { return }
        Task { [weak self, session] in
            try? await Task.sleep(for: .seconds(max(end.addingTimeInterval(62).timeIntervalSinceNow, 0)))
            guard let self else { return }
            guard let set = session.entries.flatMap(\.sets).first(where: { $0.id == setID }), var metrics = set.metrics else { return }
            // Heart rate lags effort by several seconds, so take the peak up to 20 s after the set.
            let peak = self.peakHeartRate(from: start, to: end.addingTimeInterval(20)) ?? metrics.heartRatePeak
            metrics.heartRatePeak = peak
            if let peak, let later = self.heartRate(at: end.addingTimeInterval(60)), self.heartSamples.last.map({ $0.date >= end.addingTimeInterval(50) }) == true {
                metrics.heartRateRecovery60 = max(peak - later, 0)
            }
            metrics.grind = Effort.grind(metrics: metrics, profile: self.profile, feltEffort: set.feltEffort)
            set.metrics = metrics
            SyncEngine.shared.send(self.writer.commit(session))
        }
    }

    // MARK: - Heart rate helpers

    private func heartRate(at date: Date) -> Double? {
        heartSamples.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }?.bpm
    }

    private func peakHeartRate(from: Date, to: Date) -> Double? {
        heartSamples.filter { $0.date >= from && $0.date <= to }.map(\.bpm).max() ?? heartRate(at: to)
    }

    fileprivate func receive(heartRate bpm: Double, at date: Date) {
        heartSamples.append((date, bpm))
        if heartSamples.count > 4000 { heartSamples.removeFirst(1000) }
        heartRate = bpm
        sendSnapshot() // nothing to resume changed, so only the phone needs to know
    }

    fileprivate func receive(energy: Double) {
        activeEnergy = energy
    }

    // MARK: - Live mirroring

    var snapshot: LiveSnapshot? {
        guard let session else { return nil }
        var snap = LiveSnapshot(sessionID: session.id, dayTitle: dayTitle, startedAt: startedAt ?? session.startedAt, phase: phase, unit: unit,
                            heartRate: heartRate, activeEnergyKcal: activeEnergy, exerciseID: currentExercise?.id,
                            exerciseName: currentExercise?.name, setNumber: setNumber, liveReps: liveReps.count, pending: pending,
                            loggedSets: loggedSets, restEndsAt: restEndsAt, plannedExerciseIDs: plannedExercises.map(\.id),
                            completedExerciseIDs: completedExerciseIDs)
        snap.dayMuscles = dayMuscles
        if !liveReps.isEmpty { snap.repDurations = liveReps.map(\.duration) }
        snap.lastSetRecords = newRecords.isEmpty ? nil : newRecords.map(\.kind)
        return snap
    }

    private func publish() {
        saveResumeState()
        sendSnapshot()
    }

    private func sendSnapshot() {
        guard let snapshot else { return }
        send(.snapshot(snapshot))
    }

    // MARK: - Steps

    private func startStepCounting(from date: Date) {
        stepLog = []
        guard CMPedometer.isStepCountingAvailable() else { return }
        // @Sendable: CoreMotion calls this on its own queue. A closure formed here would otherwise be
        // main-actor isolated, and Swift traps the moment it runs off the main thread (the gym crash).
        pedometer.startUpdates(from: date) { @Sendable [weak self] data, _ in
            guard let data else { return }
            let entry = (date: data.endDate, steps: data.numberOfSteps.intValue)
            Task { @MainActor in
                guard let self else { return }
                self.stepLog.append(entry)
                if self.stepLog.count > 2000 { self.stepLog.removeFirst(500) }
            }
        }
    }

    /// Steps the watch counted between two moments, from the pedometer's running totals (0 if unknown).
    private func steps(from: Date, to: Date) -> Int {
        guard let last = stepLog.last(where: { $0.date <= to.addingTimeInterval(3) }) else { return 0 }
        let before = stepLog.last(where: { $0.date <= from })?.steps ?? stepLog.first?.steps ?? 0
        return max(last.steps - before, 0)
    }

    private func send(_ message: LiveMessage) {
        guard let data = try? message.encoded() else { return }
        if let hkSession {
            Task {
                do { try await hkSession.sendToRemoteWorkoutSession(data: data) }
                catch { SyncEngine.shared.sendLive(message) }
            }
        } else {
            SyncEngine.shared.sendLive(message)
        }
    }
}

// MARK: - HealthKit delegates

extension StrengthWorkoutController: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {}

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in self.errorMessage = message }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        let commands = data.compactMap { try? LiveMessage.decode($0) }
        Task { @MainActor in
            for case .command(let command) in commands { self.handle(command) }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {}

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let hrType = HKQuantityType(.heartRate)
        let energyType = HKQuantityType(.activeEnergyBurned)
        var heart: (Double, Date)?
        var energy: Double?
        if collectedTypes.contains(hrType), let stats = workoutBuilder.statistics(for: hrType),
           let q = stats.mostRecentQuantity() {
            heart = (q.doubleValue(for: .beatsPerMinute), stats.mostRecentQuantityDateInterval()?.end ?? .now)
        }
        if collectedTypes.contains(energyType) {
            energy = workoutBuilder.statistics(for: energyType)?.sumQuantity()?.doubleValue(for: .kilocalorie())
        }
        Task { @MainActor in
            if let heart { self.receive(heartRate: heart.0, at: heart.1) }
            if let energy { self.receive(energy: energy) }
        }
    }
}

// MARK: - Summary

struct WorkoutSummary: Hashable {
    var title: String
    var duration: TimeInterval
    var exercises: Int
    var sets: Int
    var volume: Double
    var averageGrind: Double?
    var averageHeartRate: Double?
    var activeEnergy: Double?

    init(session: WorkoutSession) {
        let sets = session.entries.flatMap(\.sets)
        title = session.dayTitle
        duration = (session.endedAt ?? .now).timeIntervalSince(session.startedAt)
        exercises = session.entries.filter { !$0.sets.isEmpty }.count
        self.sets = sets.count
        volume = sets.reduce(0) { $0 + $1.weight * Double($1.reps) }
        averageGrind = sets.compactMap { $0.metrics?.grind }.average
        averageHeartRate = session.averageHeartRate
        activeEnergy = session.activeEnergyKcal
    }
}

extension Array where Element == Double {
    var average: Double? { isEmpty ? nil : reduce(0, +) / Double(count) }
}
