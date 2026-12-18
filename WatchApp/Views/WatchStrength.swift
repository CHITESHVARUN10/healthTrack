import SwiftUI
import WatchTrackKit

struct WatchSet: View {
    @Environment(StrengthWorkoutController.self) private var strength
    @Environment(WatchAppModel.self) private var model
    @State private var closing = false
    @State private var previous: [String] = []
    @State private var peak: Double?
    @State private var profile = AthleteProfile.load()
    @State private var began = Date.now

    private var exercise: String { strength.currentExercise?.name ?? strength.dayTitle }
    private var records: [PersonalRecord] {
        strength.newRecords.filter { $0.subjectID == strength.currentExercise?.id }
    }
    private var logged: [String] {
        strength.loggedSets.map { "\(Forge.number($0.weight)) \(strength.unit.rawValue) × \($0.reps)" }
    }

    var body: some View {
        let lifting = strength.phase == .lifting
        let resting = strength.phase == .resting
        let pulse = PulseLine(bpm: strength.heartRate, profile: profile, peak: resting ? peak : nil)
        WorkoutPages {
            LiftControls(lifting: lifting, resting: resting, start: strength.startSet, close: endSet,
                         skip: strength.skipRest, finish: strength.finishExercise, end: strength.endWorkout)
        } metrics: {
            if resting, let end = strength.restEndsAt {
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    RestFace(remaining: end.timeIntervalSince(tick.date), total: end.timeIntervalSince(began),
                             pulse: pulse, next: strength.setNumber, tracking: strength.canCountReps,
                             records: records.count, skip: strength.skipRest)
                }
            } else if lifting && strength.canCountReps {
                RepFace(exercise: exercise, number: strength.setNumber, pulse: pulse,
                        durations: strength.liveReps.map(\.duration))
            } else {
                ReadyFace(exercise: exercise, number: strength.setNumber, tracking: strength.canCountReps,
                          lifting: lifting, previous: logged.last ?? previous.first, began: began,
                          unilateral: strength.currentExercise?.unilateral == true,
                          action: lifting ? endSet : strength.startSet)
            }
        } details: {
            SetHistory(exercise: exercise, current: logged, previous: previous, records: records)
        }
        .disabled(closing)
        .onChange(of: strength.heartRate, initial: true) {
            if resting, let bpm = strength.heartRate { peak = max(peak ?? bpm, bpm) }
        }
        .task(id: strength.currentExercise?.id) {
            guard let id = strength.currentExercise?.id else { return }
            previous = model.queries.previousSets(exerciseID: id, excluding: strength.snapshot?.sessionID).map {
                let weight = $0.unit.convert($0.weight, to: strength.unit)
                return "\(Forge.number(weight)) \(strength.unit.rawValue) × \($0.reps)"
            }
        }
    }

    private func endSet() {
        guard !closing, strength.phase == .lifting else { return }
        closing = true
        Task { await strength.endSet() }
    }
}

struct LiftControls: View {
    let lifting: Bool
    let resting: Bool
    let start: () -> Void
    let close: () -> Void
    let skip: () -> Void
    let finish: () -> Void
    let end: () async -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: W.tight) {
            IndexLine("Controls")
            Spacer(minLength: W.flush)
            Button(action: lifting ? close : resting ? skip : start) {
                ActionLine(title: lifting ? "End set" : resting ? "Skip rest" : "Start set",
                           symbol: lifting ? "checkmark" : resting ? "forward.end.fill" : "play.fill")
            }.handGestureShortcut(.primaryAction)
            if !lifting {
                Button(action: finish) {
                    HStack(spacing: W.gap) {
                        Text("Finish exercise").fitLine()
                        Spacer(minLength: W.flush)
                        Image(systemName: "checkmark").font(W.title)
                            .frame(width: W.touch, height: W.touch).background(W.surface, in: Circle())
                    }.contentShape(Rectangle())
                }
            }
            EndWorkout(losesSet: lifting, end: end)
            Spacer(minLength: W.flush)
        }.buttonStyle(.plain)
    }
}

struct RepFace: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.isLuminanceReduced) private var dim
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduce
    let exercise: String
    let number: Int
    let pulse: PulseLine
    let durations: [Double]

    var body: some View {
        let count = durations.count
        let digits = theme.id == .wallTimer && count < 10 ? "0\(count)" : "\(count)"
        VStack(alignment: .leading, spacing: W.tight) {
            IndexLine("Set \(number)")
            Text(exercise).fitLine(W.title)
            HStack(alignment: .lastTextBaseline, spacing: W.space) {
                Text(digits).font(theme.figure(W.display)).lineLimit(1).minimumScaleFactor(0.28)
                    .displayInk(large: true)
                    .contentTransition(.numericText(value: Double(count)))
                    .animation(dim || reduce ? nil : W.landing, value: count)
                VStack(alignment: .leading, spacing: W.tight) {
                    Text(count == 1 ? "rep" : "reps").glance(W.title)
                    if !dim, let last = durations.last {
                        Text("\(Forge.number(last, digits: 1)) s per rep").fitLine(W.note)
                            .foregroundStyle(W.detail)
                    }
                }
            }.frame(maxHeight: .infinity)
                .accessibilityElement(children: .combine)
            if !dim && !durations.isEmpty && !type.isAccessibilitySize {
                let maxTime = max(0.01, durations.max() ?? 1)
                let minTime = durations.min() ?? 0
                let heat = durations.map { ($0 - minTime) / max(0.5, maxTime - minTime) + 0.15 }
                TrainingMarks(values: durations.map { $0 / maxTime }, heat: heat, reps: true)
                    .frame(height: W.sleeve)
            }
            pulse.padding(.top, W.gap)
        }
    }
}

struct ReadyFace: View {
    @Environment(\.isLuminanceReduced) private var dim
    @Environment(\.trainingTheme) private var theme
    let exercise: String
    let number: Int
    let tracking: Bool
    let lifting: Bool
    let previous: String?
    let began: Date
    var unilateral = false
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: W.gap) {
            IndexLine("Set \(number)")
            Text(exercise).font(theme.heading(W.minor)).minimumScaleFactor(W.scale).lineLimit(2)
            if lifting {
                Text(began, style: .timer).font(theme.figure(W.heading)).monospacedDigit()
                    .accessibilityLabel("Set time")
                Text("Enter reps after this set").glance(W.note)
            } else {
                if let previous { Text("Last set  \(previous)").glance(W.note).foregroundStyle(W.detail) }
                Text(tracking ? unilateral ? "Lift with your watch arm" : "Lift to start" : "Count your reps")
                    .glance().foregroundStyle(theme.plate)
            }
            Spacer(minLength: W.flush)
            if !dim {
                Button(action: action) {
                    ActionLine(title: lifting ? "End set" : "Start set", symbol: lifting ? "checkmark" : "play.fill")
                }.buttonStyle(.plain).handGestureShortcut(.primaryAction)
            }
        }
    }
}

struct RestFace: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.isLuminanceReduced) private var dim
    let remaining: TimeInterval
    let total: TimeInterval
    let pulse: PulseLine
    let next: Int
    let tracking: Bool
    let records: Int
    let skip: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: W.gap) {
            IndexLine("Rest")
            if records > 0 && !dim {
                Label(records == 1 ? "New best" : "\(records) new bests", systemImage: "trophy.fill")
                    .glance().foregroundStyle(theme.plate)
            }
            Reading(Forge.time(ceil(remaining)), "left", rest: true)
                .frame(maxHeight: .infinity)
                .accessibilityLabel("\(Int(max(0, ceil(remaining)))) seconds of rest remaining")
            if !dim {
                let slots = 16
                let lit = Int(ceil(max(0, remaining) / max(total, 1) * Double(slots)))
                ScaleTrack(mode: .remaining, values: (0..<slots).map { $0 < lit }, pointer: lit - 1)
                    .frame(height: W.section)
            }
            pulse
            if !dim {
                Button(action: skip) {
                    HStack(spacing: W.gap) {
                        Text(tracking ? "Lift for set \(next)" : "Next, set \(next)").foregroundStyle(W.detail)
                        Spacer(minLength: W.flush)
                        Text("Skip").bold().foregroundStyle(theme.action)
                        Image(systemName: "forward.end.fill").foregroundStyle(theme.action)
                    }.glance(W.note).frame(minHeight: W.touch).contentShape(Rectangle())
                }.buttonStyle(.plain).handGestureShortcut(.primaryAction).accessibilityLabel("Skip rest")
            }
        }
    }
}

struct SetHistory: View {
    @Environment(\.trainingTheme) private var theme
    let exercise: String
    let current: [String]
    let previous: [String]
    var records: [PersonalRecord] = []

    var body: some View {
        WatchColumn {
            Text(exercise).font(W.title)
            ForEach(records) { record in
                Label(record.kind.displayName, systemImage: "trophy.fill").font(W.note).foregroundStyle(theme.plate)
            }
            if current.isEmpty && previous.isEmpty {
                Text("Your sets will appear here after you save them.").font(W.reading)
            } else {
                rows("This workout", current)
                rows("Last workout", previous)
            }
        }
    }

    @ViewBuilder private func rows(_ label: String, _ sets: [String]) -> some View {
        if !sets.isEmpty {
            VStack(alignment: .leading, spacing: W.tight) {
                Text(label).font(W.note).foregroundStyle(theme.action)
                ForEach(sets.indices, id: \.self) { i in
                    MetricLine(name: "Set \(i + 1)", value: sets[i])
                }
            }
        }
    }
}

struct WatchLog: View {
    @Environment(StrengthWorkoutController.self) private var strength
    @Environment(WatchAppModel.self) private var model
    let pending: PendingSet
    @State private var bests = RecordRules.StrengthBests()

    var body: some View {
        LogFace(number: strength.setNumber, unit: strength.unit, bests: bests,
                weight: pending.suggestedWeight, reps: pending.detectedReps) { weight, reps, effort in
            guard strength.pending?.setID == pending.setID else { return }
            strength.logPendingSet(weight: weight, reps: reps, feltEffort: effort)
        } discard: {
            if strength.pending?.setID == pending.setID { strength.discardPendingSet() }
        }
        .task(id: pending.setID) {
            guard let id = strength.currentExercise?.id else { return }
            bests = RecordKeeper(context: model.container.mainContext).bests(exerciseID: id)
        }
    }
}

struct StrengthSummary: View {
    @Environment(StrengthWorkoutController.self) private var strength
    let summary: WorkoutSummary

    var body: some View {
        Results(title: summary.title, number: "\(summary.sets)", unit: summary.sets == 1 ? "set" : "sets",
                duration: summary.duration, records: strength.workoutRecords, weightUnit: strength.unit,
                done: strength.dismissSummary) {
            MetricLine(name: "Exercises", value: "\(summary.exercises)")
            MetricLine(name: "Lifted", value: "\(Forge.number(summary.volume)) \(strength.unit.rawValue)")
            Vitals(heart: summary.averageHeartRate, energy: summary.activeEnergy)
        }
    }
}
