import ActivityKit
import Foundation
import WatchTrackKit

/// The Live Activity shown on the iPhone lock screen and in the Dynamic Island while a workout runs on the watch.
/// Compiled into the app (which starts and updates it) and the widget extension (which draws it).
nonisolated struct WorkoutActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable, Hashable {
            case choosing, ready, lifting, logging, resting, finished
        }

        var phase: Phase
        var exercise: String?
        /// 1-based set being done or logged.
        var setNumber: Int
        /// Reps counted so far (lifting) or detected for the set being logged.
        var reps: Int
        var previousReps: Int?
        var heartRate: Int?
        var restStartedAt: Date?
        var restEndsAt: Date?
        /// The last few logged sets of the current exercise, oldest first, e.g. "32.5 × 8".
        var recent: [String]
        /// Records the last saved set beat.
        var records: Int
        var exercisesDone: Int
        var exercisesPlanned: Int
        var theme: AppTheme
        /// Set when the workout ends, so the card shows its length instead of a running clock.
        var endedAt: Date?

        var restRange: ClosedRange<Date>? {
            guard phase == .resting, let end = restEndsAt else { return nil }
            let start = min(restStartedAt ?? end, end)
            return start...max(end, start.addingTimeInterval(1))
        }
    }

    var sessionID: UUID
    var dayTitle: String
    var startedAt: Date
}

nonisolated extension WorkoutActivityAttributes.ContentState {
    /// Builds the activity state from the watch's broadcast. `restStartedAt` is tracked by the app because the
    /// snapshot only carries the end of the rest.
    init(snapshot: LiveSnapshot, theme: AppTheme, restStartedAt: Date?) {
        switch snapshot.phase {
        case .choosingExercise: phase = .choosing
        case .ready: phase = .ready
        case .lifting: phase = .lifting
        case .logging: phase = .logging
        case .resting: phase = .resting
        case .finished: phase = .finished
        }
        exercise = snapshot.exerciseName
        setNumber = snapshot.setNumber
        reps = snapshot.phase == .logging ? snapshot.pending?.detectedReps ?? snapshot.liveReps : snapshot.liveReps
        previousReps = snapshot.loggedSets.last?.reps
        heartRate = snapshot.heartRate.map { Int($0.rounded()) }
        self.restStartedAt = restStartedAt
        restEndsAt = snapshot.restEndsAt
        recent = snapshot.loggedSets.suffix(3).map { set in
            "\(set.weight.formatted(.number.precision(.fractionLength(0...2)))) × \(set.reps)"
        }
        records = snapshot.lastSetRecords?.count ?? 0
        exercisesDone = snapshot.completedExerciseIDs.count
        exercisesPlanned = snapshot.plannedExerciseIDs.count
        self.theme = theme
    }
}

#if DEBUG
nonisolated extension WorkoutActivityAttributes {
    static let sample = WorkoutActivityAttributes(sessionID: UUID(), dayTitle: "Arms", startedAt: .now.addingTimeInterval(-1800))
}

nonisolated extension WorkoutActivityAttributes.ContentState {
    static func sample(_ phase: Phase, theme: AppTheme, now: Date = .now) -> Self {
        Self(phase: phase, exercise: "Barbell curl", setNumber: phase == .resting ? 4 : 3, reps: 8, heartRate: phase == .resting ? 128 : 142,
             restStartedAt: now.addingTimeInterval(-18), restEndsAt: now.addingTimeInterval(72),
             recent: ["30 × 10", "32.5 × 9", "32.5 × 8"], records: phase == .resting ? 1 : 0,
             exercisesDone: 1, exercisesPlanned: 5, theme: theme)
    }
}
#endif
