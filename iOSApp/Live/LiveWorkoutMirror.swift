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
            snapshot = snap
            lastUpdate = .now
            activities.apply(snap, profile: AthleteProfile.load())
        case .ended(let id):
            if snapshot?.sessionID == id { snapshot = nil }
            mirrored = nil
            activities.end(sessionID: id)
        case .command:
            break
        }
    }

    /// Called when the app comes to the foreground. iOS only lets a Live Activity start from the foreground,
    /// so this is when a workout begun on the watch gets its lock screen card.
    func refreshActivity() {
        guard let snapshot, isLive else { return }
        activities.apply(snapshot, profile: AthleteProfile.load())
    }

    /// Sends a command to the watch.
    func send(_ command: LiveCommand) {
        let message = LiveMessage.command(command)
        guard let data = try? message.encoded() else { return }
        if let mirrored {
            Task {
                do { try await mirrored.sendToRemoteWorkoutSession(data: data) }
                catch {
                    if !SyncEngine.shared.sendLive(message) { self.errorMessage = "The watch isn't reachable right now." }
                }
            }
        } else if !SyncEngine.shared.sendLive(message) {
            errorMessage = "The watch isn't reachable right now."
        }
    }

    /// Opens the watch app and starts today's strength workout there.
    func startOnWatch(activity: HKWorkoutActivityType = .traditionalStrengthTraining, indoor: Bool? = nil) async {
        let config = HKWorkoutConfiguration()
        config.activityType = activity
        config.locationType = (indoor ?? (activity == .traditionalStrengthTraining)) ? .indoor : .outdoor
        do {
            try await health.requestAuthorization()
            try await health.store.startWatchApp(toHandle: config)
        } catch {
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
        if toState == .ended || toState == .stopped {
            Task { @MainActor in
                self.mirrored = nil
            }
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
