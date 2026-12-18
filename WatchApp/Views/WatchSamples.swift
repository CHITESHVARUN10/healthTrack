#if DEBUG
import SwiftUI
import WatchTrackKit

/// Native watch DEBUG fixtures, also available via "-watchSample live" etc.
/// They take values and inert actions so reviews never save fake workouts.
enum WatchSample: String, CaseIterable, View {
    case home, days, free, restDay = "rest-day", modes, treadmillModes = "treadmill-modes", checkIn = "check-in"
    case logLarge = "log-large", restLarge = "rest-large", runLarge = "run-large", discard
    case picker, muscles, search, empty, ready, manual, manualLive = "manual-live", live, first
    case liveDim = "live-dim", liveLarge = "live-large", controls, history, log, record, effort
    case rest, best, restDim = "rest-dim", strengthSummary = "strength-summary"
    case walk, run, treadmill, treadmillWalk = "treadmill-walk", sprint, recovery
    case cardioDim = "cardio-dim", paused, cardioControls = "cardio-controls", intervals
    case runSummary = "run-summary", treadmillSummary = "treadmill-summary", corrected, correction, weight

    private var pulse: WristPulse { WristPulse(bpm: 142, profile: AthleteProfile()) }

    static var launch: Self? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let i = arguments.firstIndex(of: "-watchSample"), arguments.indices.contains(i + 1) else { return nil }
        return Self(rawValue: arguments[i + 1])
    }

    private var dim: Bool { [.liveDim, .restDim, .cardioDim].contains(self) }
    private var large: Bool { [.liveLarge, .logLarge, .restLarge, .runLarge].contains(self) }

    var body: some View {
        screen
            .foregroundStyle(WatchTheme.ink)
            .tint(TrainingTheme(TrainingTheme.review ?? .forge).action)
            .background(WatchTheme.field)
            .environment(\.isLuminanceReduced, dim)
            .environment(\.dynamicTypeSize, large ? .accessibility1 : .large)
    }

    @ViewBuilder private var screen: some View {
        switch self {
        case .home, .restDay, .free, .checkIn:
            NavigationStack {
                ScrollView { face.padding(.horizontal, WatchTheme.inset).multilineTextAlignment(.center) }
            }
        case .ready, .manual, .manualLive, .live, .liveDim, .liveLarge, .first, .rest, .restDim, .restLarge, .best:
            WorkoutPages { WatchSample.controls.face } metrics: { face } details: { WatchSample.history.face }
        case .walk, .run, .runLarge, .treadmill, .treadmillWalk, .sprint, .recovery, .paused, .cardioDim:
            WorkoutPages { WatchSample.cardioControls.face } metrics: { face } details: { WatchSample.intervals.face }
        case .picker, .search, .days, .muscles, .modes, .treadmillModes:
            NavigationStack { face }
        case .effort, .discard:
            ScrollView { WristEffort(effort: 7, choose: { _ in }, discard: {}).padding(.horizontal, WatchTheme.inset) }
                .defaultScrollAnchor(self == .effort ? .top : .bottom)
        case .strengthSummary, .runSummary, .treadmillSummary, .corrected, .history, .intervals:
            ScrollView { face.padding(.horizontal, WatchTheme.inset) }
        default: face.padding(.horizontal, WatchTheme.inset)
        }
    }

    @ViewBuilder private var face: some View {
        switch self {
        case .home, .restDay, .free, .checkIn:
            VStack(spacing: WatchTheme.gap) {
                if self == .free {
                    Text("Free session").wristFigure(WatchTheme.day)
                    Text("Set up your split on iPhone.").font(WatchTheme.note).multilineTextAlignment(.center)
                } else {
                    WristDay(title: self == .restDay ? "Rest day" : "Push", index: self == .restDay ? 3 : 2, count: 7)
                }
                Button(self == .restDay ? "Mark rest day" : self == .free ? "Start free session" : "Start") {}
                    .buttonStyle(WristButton())
                WristHomeTools(due: self == .checkIn, steps: 8142, weigh: {}) {
                    Button("Cardio") {}.buttonStyle(WristButton(role: .secondary))
                }
            }
        case .days: choices("Choose day", ["1. Legs", "2. Pull", "3. Push"])
        case .modes, .treadmillModes:
            List {
                ForEach(CardioMode.allCases.filter { $0.isIndoor == (self == .treadmillModes) }) { mode in
                    Button {} label: { Label(mode.displayName, systemImage: mode.symbol).font(WatchTheme.reading)
                        .frame(minHeight: WatchTheme.touch) }
                }
            }.navigationTitle("Cardio")
        case .picker: choices("Push", ["Bench press", "Chest fly", "Triceps pushdown"], done: "Bench press")
        case .muscles: choices("By muscle", ["Biceps", "Triceps", "Forearms"])
        case .search: choices("Curl", ["Barbell curl", "Hammer curl", "Cable curl"])
        case .empty: Text("Try another exercise name.")
        case .effort, .discard: WristEffort(effort: 7, choose: { _ in }, discard: {})
        case .ready, .manual, .manualLive, .live, .liveDim, .liveLarge, .first:
            let tracked = self != .manual && self != .manualLive
            WristSet(exercise: tracked ? "Barbell curl" : "Leg press", number: 3,
                     pulse: self == .first ? WristPulse(bpm: nil, profile: AthleteProfile()) : pulse,
                     tracking: tracked, lifting: self != .manual && self != .ready,
                     durations: self == .first ? [] : [1.6, 1.7, 1.6, 1.7, 1.8, 2.2, 2.3, 2.4],
                     previous: "30 kg × 9", unilateral: false, action: {})
        case .controls, .cardioControls:
            VStack(spacing: WatchTheme.space) {
                Text(self == .controls ? "Bench press" : "Outdoor run").wristLine(WatchTheme.title)
                Button(self == .controls ? "Start set" : "Pause") {}.buttonStyle(WristButton())
                if self == .controls { Button("Finish exercise") {}.buttonStyle(WristButton(role: .secondary)) }
                Button("End workout") {}.buttonStyle(WristButton(role: .destructive))
            }
        case .history:
            VStack(spacing: WatchTheme.space) {
                Text("Bench press").font(WatchTheme.title)
                WristHistory(current: ["80 kg × 10", "82.5 kg × 9"], previous: ["80 kg × 9", "80 kg × 8"])
            }
        case .log, .record, .logLarge:
            WristLog(number: 3, unit: .kg, weight: .constant(85), reps: .constant(8), effort: self == .log ? 7 : nil,
                     grind: 46, bests: .init(heaviestKg: self == .log ? 85 : 82.5), editing: false, options: {}, save: {})
        case .rest, .best, .restDim, .restLarge:
            WristRest(remaining: 72, pulse: WristPulse(bpm: 126, profile: AthleteProfile(), peak: 148),
                      next: 4, tracking: true, records: self == .best ? 2 : 0, skip: {})
        case .strengthSummary, .runSummary:
            let lift = self == .strengthSummary
            VStack(spacing: WatchTheme.space) {
                WristFinish(title: lift ? "Push" : "Outdoor run", result: lift ? "16 sets" : "5.12 km", duration: lift ? 2470 : 1480)
                WatchRecords(records: [PersonalRecord(kind: lift ? .heaviestWeight : .fastestPace, subjectID: "test",
                    subjectName: lift ? "Bench press" : "Outdoor run", value: lift ? 85 : 289,
                    achievedAt: .now, cardioID: lift ? nil : UUID(), previousValue: lift ? 82.5 : 302)], unit: .kg)
            }
        case .walk, .run, .runLarge, .treadmill, .treadmillWalk, .sprint, .recovery, .paused, .cardioDim:
            let mode: CardioMode = switch self {
            case .walk: .walk
            case .treadmill: .treadmillRun
            case .treadmillWalk: .treadmillWalk
            case .sprint, .recovery: .sprintIntervals
            default: .run
            }
            WristCardio(mode: mode, distance: 3420, pace: mode.isWalking ? 582 : self == .sprint ? 172 : 305,
                        elapsed: mode.isWalking ? 1980 : 1160, pulse: pulse, paused: self == .paused,
                        sprinting: self == .sprint, completed: 3, toggle: {})
        case .intervals:
            VStack(spacing: WatchTheme.space) {
                Text("2 sprints").font(WatchTheme.title).foregroundStyle(WatchTheme.plate)
                WristIntervals(intervals: [CardioInterval(startOffset: 22, duration: 20, distanceMeters: 102, peakSpeed: 5.7, isSprint: true),
                                           CardioInterval(startOffset: 84, duration: 23, distanceMeters: 112, peakSpeed: 5.5, isSprint: true)])
            }
        case .treadmillSummary, .corrected:
            VStack(spacing: WatchTheme.space) {
                WristFinish(title: "Treadmill run", result: self == .corrected ? "5 km" : "4.86 km", duration: 1520)
                Button(self == .corrected ? "Edit treadmill distance" : "Enter treadmill distance") {}
                    .buttonStyle(WristButton(role: .secondary))
                if self == .corrected { Label("Console distance", systemImage: "checkmark").font(WatchTheme.note) }
            }
        case .correction, .weight:
            VStack(spacing: WatchTheme.space) {
                Text(self == .correction ? "Treadmill distance" : "Weigh in").font(WatchTheme.title)
                WristDial(value: .constant(self == .correction ? 4.95 : 79.6), unit: self == .correction ? "km" : "kg",
                          step: 0.1, maximum: 650)
                Text("Turn the Crown").font(WatchTheme.note).foregroundStyle(WatchTheme.detail)
                Button("Save") {}.buttonStyle(WristButton())
            }
        }
    }

    private func choices(_ title: String, _ items: [String], done: String? = nil) -> some View {
        List(items, id: \.self) { name in
            Button {} label: { WristExercise(name: name, complete: name == done) }
        }.navigationTitle(title)
    }
}

#if os(watchOS)
#Preview("Home") { WatchSample.home }
#Preview("Days") { WatchSample.days }
#Preview("Free") { WatchSample.free }
#Preview("Rest day") { WatchSample.restDay }
#Preview("Modes") { WatchSample.modes }
#Preview("Treadmill modes") { WatchSample.treadmillModes }
#Preview("Check in") { WatchSample.checkIn }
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
#Preview("Log large") { WatchSample.logLarge }
#Preview("Rest large") { WatchSample.restLarge }
#Preview("Run large") { WatchSample.runLarge }
#Preview("Discard") { WatchSample.discard }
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
#Preview("Weight") { WatchSample.weight }
#endif
#endif
