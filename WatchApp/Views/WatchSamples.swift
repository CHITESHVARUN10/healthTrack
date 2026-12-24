#if DEBUG
import SwiftUI
import WatchTrackKit

/// Launch with -watchSample live -reviewTheme imprint. Uses inert workout
/// actions, so simulator reviews never create workouts or Health samples.
enum WatchSample: String, CaseIterable, View {
    case longLog = "long-log", longReady = "long-ready", longLive = "long-live"
    case home, days, free, restDay = "rest-day", modes, treadmillModes = "treadmill-modes"
    case logLarge = "log-large", restLarge = "rest-large", runLarge = "run-large", discard, reps
    case legBrowser = "leg-browser", armBrowser = "arm-browser"
    case picker, muscles, search, empty, ready, manual, manualLive = "manual-live", live, first
    case liveDim = "live-dim", liveLarge = "live-large", controls, history, log, record, effort
    case rest, best, restDim = "rest-dim", strengthSummary = "strength-summary"
    case walk, run, treadmill, treadmillWalk = "treadmill-walk", sprint, recovery
    case cardioDim = "cardio-dim", paused, cardioControls = "cardio-controls", intervals
    case runSummary = "run-summary", treadmillSummary = "treadmill-summary", corrected, correction
    case liftBest = "lift-best", runBest = "run-best", homeLarge = "home-large", homeDone = "home-done", swap, gps

    static var launch: Self? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-watchSample"), args.indices.contains(i + 1) else { return nil }
        return Self(rawValue: args[i + 1])
    }

    private var pulse: PulseLine { PulseLine(bpm: 142, profile: AthleteProfile()) }
    private var dim: Bool { [.liveDim, .restDim, .cardioDim].contains(self) }
    private var large: Bool { [.liveLarge, .logLarge, .restLarge, .runLarge, .homeLarge].contains(self) }

    var body: some View {
        face.foregroundStyle(dim ? W.lowPower : W.ink)
            .tint(TrainingTheme(TrainingTheme.review ?? .imprint).action).background(W.field)
            .environment(\.isLuminanceReduced, dim)
            .environment(\.dynamicTypeSize, large ? .accessibility1 : .large)
    }

    private var daysView: some View {
        DayBrowser(items: [("Legs", "5 exercises"), ("Pull", "4 exercises"), ("Push", "3 exercises"), ("Rest", "Rest day")],
                   current: 2) { _ in }
    }

    private var bestResult: PersonalRecord {
        let lift = self == .strengthSummary || self == .liftBest
        return PersonalRecord(kind: lift ? .heaviestWeight : .fastestPace, subjectID: "test",
                              subjectName: lift ? "Bench press" : "Outdoor run", value: lift ? 85 : 289,
                              achievedAt: .now, cardioID: lift ? nil : UUID(), previousValue: lift ? 82.5 : 302)
    }

    @ViewBuilder private var face: some View {
        switch self {
        case .home, .homeDone, .homeLarge, .restDay, .free, .swap:
            let plan = TodayPlan(title: self == .free ? nil : self == .restDay ? "Recovery" : self == .swap ? "Legs & abs" : "Push",
                                 index: self == .free ? nil : self == .restDay ? 3 : 2,
                                 days: self == .free ? 0 : 7, isRest: self == .restDay,
                                 exercises: self == .free || self == .restDay ? [] : ["Bench press", "Cable fly", "Tricep pushdown"],
                                 previous: [.init(reps: 8, times: [2,2.2,2.1,2.4,2.4,2.5,2.7,2.9], detail: "3 sets · 82.5 kg")],
                                 previousSets: self == .free || self == .restDay ? nil : 10,
                                 steps: 8142, week: [true, true, false, true, false, false, false],
                                 swapNote: self == .swap ? "Swapped on iPhone, not Arms" : nil,
                                 doneToday: self == .homeDone ? "Arms" : nil)
            Dashboard(plan: plan, start: { _ in }) { daysView } cardio: { CardioBrowser { _ in } }
        case .days: NavigationStack { daysView }
        case .modes, .treadmillModes:
            NavigationStack {
                CardioBrowser(modes: CardioMode.allCases.filter { self == .modes || $0.isIndoor }) { _ in }
            }
        case .legBrowser, .armBrowser:
            let day = SplitTemplates.days(for: .broSplit)[self == .legBrowser ? 2 : 0]
            let plan = day.exerciseIDs.compactMap(ExerciseCatalog.definition)
            ExerciseBrowser(title: day.title, plan: plan,
                            dayMuscles: ExerciseCatalog.browseMuscles(title: day.title, configured: day.muscles, planned: plan),
                            all: ExerciseCatalog.all, completed: [], select: { _ in }, end: {}, browsing: true)
        case .picker, .muscles, .search, .empty:
            let lifts = ExerciseCatalog.all
            ExerciseBrowser(title: "Push", plan: ["bench-press", "cable-fly", "tricep-pushdown"].compactMap(ExerciseCatalog.definition),
                            dayMuscles: [.chest, .shoulders, .triceps], all: lifts, completed: ["bench-press"],
                            select: { _ in }, end: {}, search: self == .search ? "Curl" : self == .empty ? "Xxy" : "",
                            muscles: self == .muscles)
        case .longLog, .log, .logLarge, .reps, .record, .discard:
            LogFace(number: 3, unit: .kg, bests: .init(heaviestKg: self == .record ? 80 : 85),
                    exercise: self == .longLog ? "Single-arm tricep extension" : "Bench press",
                    weight: self == .longLog ? 1234.75 : 82.5, reps: self == .longLog ? 100 : 8, effort: self == .log ? 7 : nil, adjustingReps: self == .reps,
                    save: { _, _, _ in }, discard: {}, confirm: self == .discard)
        case .effort:
            EffortFace(value: 7) { _ in }
        case .controls: liftControls.instrumentPage()
        case .history: historyView
        case .longReady, .longLive, .ready, .manual, .manualLive, .live, .liveDim, .liveLarge, .first, .rest, .restLarge, .best, .restDim:
            WorkoutPages { liftControls } metrics: { liftMetrics } details: { historyView }
        case .walk, .run, .runLarge, .treadmill, .treadmillWalk, .sprint, .recovery, .paused, .cardioDim, .gps:
            WorkoutPages { cardioButtons } metrics: { cardioMetrics } details: { laps }
        case .cardioControls: cardioButtons.instrumentPage()
        case .intervals: laps
        case .strengthSummary, .runSummary, .treadmillSummary, .corrected:
            let lift = self == .strengthSummary
            let indoor = self == .treadmillSummary || self == .corrected
            Results(title: lift ? "Push" : indoor ? "Treadmill run" : "Outdoor run",
                    number: lift ? "16" : self == .corrected ? "5" : indoor ? "4.86" : "5.12",
                    unit: lift ? "sets" : "km", duration: lift ? 2470 : 1480, records: indoor ? [] : [bestResult],
                    corrected: self == .corrected, correct: indoor ? {} : nil, done: {}) {
                Vitals(heart: 136, energy: 325)
            }
        case .liftBest, .runBest:
            BestPage(record: bestResult, unit: .kg).instrumentPage()
        case .correction: DistanceEntry(km: 4.95) { _ in }
        }
    }

    private var liftControls: some View {
        LiftControls(lifting: [.live, .liveLarge, .first, .manualLive].contains(self),
                     resting: self == .rest, start: {}, close: {}, skip: {}, finish: {}, end: {})
    }

    private var historyView: some View {
        SetHistory(exercise: "Bench press", current: ["80 kg × 10", "82.5 kg × 9"], previous: ["80 kg × 9", "80 kg × 8"])
    }

    @ViewBuilder private var liftMetrics: some View {
        switch self {
        case .rest, .best, .restDim, .restLarge:
            RestFace(remaining: 72, total: 120, pulse: PulseLine(bpm: 126, profile: AthleteProfile(), peak: 148),
                     next: 4, records: self == .best ? 2 : 0, reps: 8, skip: {})
        case .longReady, .ready, .manual, .manualLive:
            ReadyFace(exercise: self == .longReady ? "Single-arm tricep extension" : self == .ready ? "Bench press" : "Leg press", number: 3, tracking: self == .ready,
                      lifting: self == .manualLive, previous: "82.5 kg × 9", began: .now.addingTimeInterval(-23), action: {})
        default:
            RepFace(exercise: self == .longLive ? "Single-arm tricep extension" : "Barbell curl", number: 3,
                    pulse: self == .first ? PulseLine(bpm: nil, profile: AthleteProfile()) : pulse,
                    durations: self == .first ? [] : [1.6, 1.7, 1.6, 1.7, 1.8, 2.2, 2.3, 2.4], close: {})
        }
    }

    private var cardioButtons: some View { CardioControls(paused: self == .paused, toggle: {}, end: {}) }
    private var cardioMetrics: some View {
        let mode: CardioMode = switch self {
        case .walk: .walk
        case .treadmill: .treadmillRun
        case .treadmillWalk: .treadmillWalk
        case .sprint, .recovery: .sprintIntervals
        default: .run
        }
        return CardioFace(mode: mode, distance: 3420, pace: mode.isWalking ? 582 : self == .sprint ? 172 : 305,
                          elapsed: mode.isWalking ? 1980 : 1160, pulse: pulse, paused: self == .paused,
                          sprinting: self == .sprint, completed: 3, waitingForGPS: self == .gps)
    }

    private var laps: some View {
        WatchColumn {
            IntervalList(intervals: [CardioInterval(startOffset: 22, duration: 20, distanceMeters: 102, peakSpeed: 5.7, isSprint: true),
                                     CardioInterval(startOffset: 84, duration: 23, distanceMeters: 112, peakSpeed: 5.5, isSprint: true)])
        }
    }
}
#Preview("Long exercise") { WatchSample.longReady }
#Preview("Long live exercise") { WatchSample.longLive }
#Preview("Large weight") { WatchSample.longLog }
#Preview("Home") { WatchSample.home }
#Preview("Days") { WatchSample.days }
#Preview("Free") { WatchSample.free }
#Preview("Rest day") { WatchSample.restDay }
#Preview("Modes") { WatchSample.modes }
#Preview("Treadmill modes") { WatchSample.treadmillModes }
#Preview("Log large") { WatchSample.logLarge }
#Preview("Rest large") { WatchSample.restLarge }
#Preview("Run large") { WatchSample.runLarge }
#Preview("Discard") { WatchSample.discard }
#Preview("Reps") { WatchSample.reps }
#Preview("Picker") { WatchSample.picker }
#Preview("Muscles") { WatchSample.muscles }
#Preview("Search") { WatchSample.search }
#Preview("Empty") { WatchSample.empty }
#Preview("Ready") { WatchSample.ready }
#Preview("Manual") { WatchSample.manual }
#Preview("Manual live") { WatchSample.manualLive }
#Preview("Live") { WatchSample.live }
#Preview("First") { WatchSample.first }
#Preview("Live dim") { WatchSample.liveDim }
#Preview("Live large") { WatchSample.liveLarge }
#Preview("Controls") { WatchSample.controls }
#Preview("History") { WatchSample.history }
#Preview("Log") { WatchSample.log }
#Preview("Record") { WatchSample.record }
#Preview("Effort") { WatchSample.effort }
#Preview("Rest") { WatchSample.rest }
#Preview("Best") { WatchSample.best }
#Preview("Rest dim") { WatchSample.restDim }
#Preview("Strength summary") { WatchSample.strengthSummary }
#Preview("Walk") { WatchSample.walk }
#Preview("Run") { WatchSample.run }
#Preview("Treadmill") { WatchSample.treadmill }
#Preview("Treadmill walk") { WatchSample.treadmillWalk }
#Preview("Sprint") { WatchSample.sprint }
#Preview("Recovery") { WatchSample.recovery }
#Preview("Cardio dim") { WatchSample.cardioDim }
#Preview("Paused") { WatchSample.paused }
#Preview("Cardio controls") { WatchSample.cardioControls }
#Preview("Intervals") { WatchSample.intervals }
#Preview("Run summary") { WatchSample.runSummary }
#Preview("Treadmill summary") { WatchSample.treadmillSummary }
#Preview("Corrected") { WatchSample.corrected }
#Preview("Correction") { WatchSample.correction }
#Preview("Lift best") { WatchSample.liftBest }
#Preview("Run best") { WatchSample.runBest }
#Preview("Home large") { WatchSample.homeLarge }
#endif
