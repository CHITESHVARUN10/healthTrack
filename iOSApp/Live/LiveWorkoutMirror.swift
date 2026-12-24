import Foundation
import HealthKit
import WatchTrackKit

/// The phone's view of a workout running on the watch.
///
/// When the watch starts a strength workout it mirrors its HealthKit session to the phone. iOS then
/// wakes this app in the background and hands us the mirrored session; snapshots arrive on it and
/// commands go back on it. If mirroring is unavailable, WatchConnectivity messages are used instead.
@MainActor
@Observable
final class LiveWorkoutMirror: NSObject {
    /// The latest state from the watch. Nil when no workout is running.
    private(set) var snapshot: LiveSnapshot?
    private(set) var lastUpdate: Date?
    var errorMessage: String?

    var isLive: Bool { snapshot != nil && snapshot?.phase != .finished }

    private var mirrored: HKWorkoutSession?
    private var requestedLift: (id: String, requestedAt: Date)?
    /// The last workout that ended. Snapshots travel on two channels, so one can still arrive after the end.
    private var endedID: UUID?
    /// Whether a workout has been saved as finished (set by the app; looks in the synced database).
    @ObservationIgnored var isFinished: (UUID) -> Bool = { _ in false }
    private let health = HealthService.shared
    /// Lock screen and Dynamic Island card for the running workout.
    @ObservationIgnored let activities = LiveActivityController()

    /// Must be called at launch, before the app finishes launching, so background wake-ups are not missed.
    func install() {
        health.store.workoutSessionMirroringStartHandler = { [weak self] session in
            Task { @MainActor in self?.attach(session) }
        }
    }

    func receive(_ message: LiveMessage) {
        switch message {
        case .snapshot(let snap):
            guard snap.sessionID != endedID else { return }
            if let request = requestedLift {
                requestedLift = nil
                if snap.phase == .choosingExercise, snap.plannedExerciseIDs.contains(request.id),
                   snap.startedAt >= request.requestedAt.addingTimeInterval(-2),
                   Date.now.timeIntervalSince(request.requestedAt) < 60 {
                    send(.selectExercise(id: request.id))
                }
            }
            snapshot = snap
            lastUpdate = .now
            activities.apply(snap, profile: AthleteProfile.load())
        case .ended(let id):
            workoutEnded(id)
        case .command, .start:
            break
        }
    }

    /// Called when the app comes to the foreground. iOS only lets a Live Activity start from the foreground,
    /// so this is when a workout begun on the watch gets its lock screen card.
    func refreshActivity() {
        reconcile()
        guard let snapshot, isLive else {
            // Nothing running: make sure no old card is left on the lock screen.
            activities.endAll()
            return
        }
        activities.apply(snapshot, profile: AthleteProfile.load())
    }

    /// The workout is over: clear the live state and close its lock screen card.
    func workoutEnded(_ id: UUID) {
        endedID = id
        if snapshot?.sessionID == id {
            snapshot = nil
            mirrored = nil
        }
        activities.end(sessionID: id)
    }

    /// Drops a live state the watch can no longer be updating: the workout was saved as finished, or nothing
    /// has been heard for a long time without a mirrored session (the "ended" message was lost).
    func reconcile() {
        guard let snapshot else { return }
        let silent = mirrored == nil && (lastUpdate.map { Date.now.timeIntervalSince($0) > 20 * 60 } ?? true)
        if snapshot.phase == .finished || isFinished(snapshot.sessionID) || silent { workoutEnded(snapshot.sessionID) }
    }

    /// Sends a command to the watch.
    func send(_ command: LiveCommand) {
        let message = LiveMessage.command(command)
        guard let data = try? message.encoded() else { return }
        if let mirrored {
            Task {
                do { try await mirrored.sendToRemoteWorkoutSession(data: data) }
                catch {
                    if !SyncEngine.shared.sendLive(message) {
                        self.reconcile()
                        if self.isLive { self.errorMessage = "The watch isn't reachable right now. Open WatchTrack on your watch and try again." }
                    }
                }
            }
        } else if !SyncEngine.shared.sendLive(message) {
            reconcile()
            // Already over on the watch: nothing to send, so no error.
            guard isLive else { return }
            errorMessage = "The watch isn't reachable right now. Open WatchTrack on your watch and try again."
        }
    }

    /// Opens the watch app and starts today's strength workout there. `day` and `split` say exactly which day: the
    /// watch would otherwise pick its own, and a swap made a moment ago might not have reached it yet.
    func startOnWatch(activity: HKWorkoutActivityType = .traditionalStrengthTraining, indoor: Bool? = nil, firstLift: String? = nil,
                      day: SplitDay? = nil, split: TrainingSplit? = nil) async {
        if activity == .traditionalStrengthTraining {
            SyncEngine.shared.sendStart(StartRequest(split: split?.record, dayID: day?.id))
        }
        let config = HKWorkoutConfiguration()
        config.activityType = activity
        config.locationType = (indoor ?? (activity == .traditionalStrengthTraining)) ? .indoor : .outdoor
        do {
            try await health.requestAuthorization()
            requestedLift = firstLift.map { ($0, .now) }
            try await health.store.startWatchApp(toHandle: config)
        } catch {
            requestedLift = nil
            errorMessage = "Couldn't open WatchTrack on your watch: \(error.localizedDescription)"
        }
    }

    /// Opens the watch app on a cardio mode (outdoor or treadmill).
    func startOnWatch(_ mode: CardioMode) async {
        await startOnWatch(activity: mode.isWalking ? .walking : .running, indoor: mode.isIndoor)
    }

    private func attach(_ session: HKWorkoutSession) {
        mirrored = session
        session.delegate = self
    }
}

extension LiveWorkoutMirror: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {
        // The watch ends its session only when the workout ends, so this is the workout finishing even if
        // the "ended" message itself didn't make it.
        if toState == .ended {
            Task { @MainActor in
                if let id = self.snapshot?.sessionID { self.workoutEnded(id) }
                self.mirrored = nil
            }
        } else if toState == .stopped {
            Task { @MainActor in self.mirrored = nil }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {}

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        let messages = data.compactMap { try? LiveMessage.decode($0) }
        Task { @MainActor in messages.forEach(self.receive) }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {
        Task { @MainActor in self.mirrored = nil }
    }
}
