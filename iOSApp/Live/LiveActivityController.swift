import ActivityKit
import Foundation
import UIKit
import WatchTrackKit

/// Mirrors the watch workout into a Live Activity on the lock screen and in the Dynamic Island.
///
/// iOS lets an app *start* a Live Activity only while it is in the foreground, and this app has no push
/// server. So the activity starts when the workout is started from the phone (Start on watch), or the first
/// time the app is opened while a watch workout is running. After that, snapshots from the watch keep it
/// updated in the background, and it ends when the workout ends.
@MainActor
final class LiveActivityController {
    private var activity: Activity<WorkoutActivityAttributes>?
    private var lastState: LiveState?
    private var lastPush = Date.distantPast
    private var restStart: (end: Date, start: Date)?

    init() {
        // Pick up an activity left running by a previous launch of the app.
        activity = Activity<WorkoutActivityAttributes>.activities.first { $0.activityState == .active }
    }

    /// Applies a snapshot from the watch. Starts the activity when allowed, then updates it.
    func apply(_ snapshot: LiveSnapshot, profile: AthleteProfile) {
        if snapshot.phase == .finished {
            end(sessionID: snapshot.sessionID, final: state(for: snapshot, profile: profile))
            return
        }
        let state = state(for: snapshot, profile: profile)
        if let activity, activity.attributes.sessionID != snapshot.sessionID {
            let stale = activity.id
            Task { await Self.end(stale, nil, dismissal: .immediate) }
            self.activity = nil
        }
        if activity == nil { start(snapshot, state: state) }
        push(state)
    }

    /// Ends the activity for a finished workout. The final card shows the total time for half a minute, or goes at
    /// once when the app is open and showing the result itself.
    func end(sessionID: UUID, final: LiveState? = nil) {
        guard let activity, activity.attributes.sessionID == sessionID else { return }
        self.activity = nil
        lastState = nil
        restStart = nil
        var last = final ?? activity.content.state
        last.phase = .finished
        last.endedAt = .now
        let content = ActivityContent(state: last, staleDate: nil)
        let id = activity.id
        let dismissal: ActivityUIDismissalPolicy = UIApplication.shared.applicationState == .active ? .immediate : .after(.now.addingTimeInterval(30))
        Task { await Self.end(id, content, dismissal: dismissal) }
    }

    /// Ends every WatchTrack card (used when no workout is running, to clear one left behind).
    func endAll() {
        activity = nil
        lastState = nil
        restStart = nil
        let ids = Activity<WorkoutActivityAttributes>.activities.map(\.id)
        for id in ids { Task { await Self.end(id, nil, dismissal: .immediate) } }
    }

    /// Re-themes a running activity right after the user picks a new theme.
    func retheme(_ theme: AppTheme) {
        guard var state = lastState, state.theme != theme else { return }
        state.theme = theme
        push(state, force: true)
    }

    private func state(for snapshot: LiveSnapshot, profile: AthleteProfile) -> LiveState {
        var started: Date?
        if snapshot.phase == .resting, let end = snapshot.restEndsAt {
            if restStart?.end != end {
                // The snapshot only carries the end of the rest. When the phone joins mid-rest, assume the
                // usual rest length so the bar starts from the right place.
                let usual = end.addingTimeInterval(-Double(profile.defaultRestSeconds))
                restStart = (end, min(Date.now, max(usual, Date.now.addingTimeInterval(-3600))))
            }
            started = restStart?.start
        } else {
            restStart = nil
        }
        return LiveState(snapshot: snapshot, theme: profile.theme, restStartedAt: started)
    }

    private func start(_ snapshot: LiveSnapshot, state: LiveState) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = WorkoutActivityAttributes(sessionID: snapshot.sessionID, dayTitle: snapshot.dayTitle,
                                                   startedAt: snapshot.startedAt)
        do {
            activity = try Activity.request(attributes: attributes, content: content(state), pushType: nil)
            lastState = state
            lastPush = .now
        } catch {
            // Most often: the app is in the background. It starts the next time the app is opened.
            activity = nil
        }
    }

    /// Rep and phase changes go out at once. Heart-rate-only changes are batched, to stay inside the
    /// update budget and save battery.
    private func push(_ state: LiveState, force: Bool = false) {
        guard let activity, force || state != lastState else { return }
        var quiet = lastState
        quiet?.heartRate = state.heartRate
        let onlyHeart = quiet == state
        if !force && onlyHeart && Date.now.timeIntervalSince(lastPush) < 5 { return }
        lastState = state
        lastPush = .now
        let content = content(state)
        let id = activity.id
        Task { await Self.update(id, content) }
    }

    // Activities are looked up by id off the main actor, so no non-Sendable handle crosses actors.
    nonisolated private static func find(_ id: String) -> Activity<WorkoutActivityAttributes>? {
        Activity<WorkoutActivityAttributes>.activities.first { $0.id == id }
    }

    nonisolated private static func update(_ id: String, _ content: ActivityContent<LiveState>) async {
        await find(id)?.update(content)
    }

    nonisolated private static func end(_ id: String, _ content: ActivityContent<LiveState>?,
                                        dismissal: ActivityUIDismissalPolicy) async {
        await find(id)?.end(content, dismissalPolicy: dismissal)
    }

    private func content(_ state: LiveState) -> ActivityContent<LiveState> {
        // If the watch goes quiet, iOS marks the card stale rather than showing old numbers as live.
        ActivityContent(state: state, staleDate: .now.addingTimeInterval(state.phase == .resting ? 15 * 60 : 3 * 60),
                        relevanceScore: state.phase == .resting || state.phase == .lifting ? 100 : 50)
    }
}
