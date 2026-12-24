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
        strength.loggedSets.map { "\(WorkoutFormat.number($0.weight)) \(strength.unit.rawValue) × \($0.reps)" }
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
                             pulse: pulse, next: strength.setNumber,
                             records: records.count, reps: strength.loggedSets.last?.reps ?? 0, skip: strength.skipRest)
                }
            } else if lifting && strength.canCountReps {
                RepFace(exercise: exercise, number: strength.setNumber, pulse: pulse,
                        durations: strength.liveReps.map(\.duration),
                        target: strength.loggedSets.last?.reps ?? 10, close: endSet)
            } else {
                ReadyFace(exercise: exercise, number: strength.setNumber, tracking: strength.canCountReps,
                          lifting: lifting, previous: logged.last ?? previous.first, began: began,
                          unilateral: strength.currentExercise?.unilateral == true,
                          action: lifting ? endSet : strength.startSet)
            }
        } details: {
            SetHistory(exercise: exercise, current: logged, previous: previous, records: records,
                       pulse: lifting ? pulse : nil,
                       lastRep: strength.liveReps.last?.duration)
        }
        .disabled(closing)
        .onChange(of: strength.heartRate, initial: true) {
            if resting, let bpm = strength.heartRate { peak = max(peak ?? bpm, bpm) }
        }
        .task(id: strength.currentExercise?.id) {
            guard let id = strength.currentExercise?.id else { return }
            previous = model.queries.previousSets(exerciseID: id, excluding: strength.snapshot?.sessionID).map {
                let weight = $0.unit.convert($0.weight, to: strength.unit)
                return "\(WorkoutFormat.number(weight)) \(strength.unit.rawValue) × \($0.reps)"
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
    @Environment(\.trainingTheme) private var theme
    let lifting: Bool
    let resting: Bool
    let start: () -> Void
    let close: () -> Void
    let skip: () -> Void
    let finish: () -> Void
    let end: () async -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: theme.id == .imprint ? 5 : W.tight) {
            IndexLine("Controls")
            Spacer(minLength: W.flush)
            Button(action: lifting ? close : resting ? skip : start) {
                ActionLine(title: lifting ? "End set" : resting ? "Skip rest" : "Start set",
                           symbol: lifting ? "checkmark" : resting ? "forward.end.fill" : "play.fill")
            }.handGestureShortcut(.primaryAction)
            if !lifting {
                Button(action: finish) {
                    if theme.id == .imprint {
                        WristKey(title: "Finish exercise")
                    } else {
                        HStack(spacing: W.gap) {
                            Text("Finish exercise").fitLine()
                            Spacer(minLength: W.flush)
                            Image(systemName: "checkmark").font(W.title)
                                .frame(width: W.touch, height: W.touch).background(W.surface, in: Circle())
                        }.contentShape(Rectangle())
                    }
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
    let exercise: String
    let number: Int
    let pulse: PulseLine
    let durations: [Double]
    var target = 10
    let close: () -> Void

    var body: some View {
        if !dim {
            let count = durations.count
            VStack(spacing: 0) {
                if theme.id == .imprint {
                    WristPulse(pulse: pulse)
                    Text(exercise).font(Wrist.heading).lineLimit(2).minimumScaleFactor(0.72)
                        .multilineTextAlignment(.center).padding(.horizontal, 4)
                        .accessibilityLabel("\(exercise), set \(number)")
                    if count == 0 {
                        Spacer()
                        Text("0").font(.imprint(46, .heavy))
                        Text("Waiting for a rep").fitLine(W.note)
                        Spacer()
                    } else {
                        WristPrint(count: count, times: durations)
                    }
                } else {
                    HStack(spacing: 3) {
                        Image(systemName: "heart.fill").foregroundStyle(theme.heart)
                        Text(pulse.bpm.map { WorkoutFormat.number($0, digits: 0) } ?? "–")
                        Spacer()
                    }.glance(W.note).padding(.leading, 7)
                        .frame(height: W.status, alignment: .bottomLeading)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(pulse.bpm.map { "\(Int($0)) beats per minute" } ?? "Finding pulse")
                    Text("\(exercise) · Set \(number)").fitLine(theme.heading(18))
                    TrailScene(progress: Double(count) / Double(max(1, target)), showSky: true)
                        .overlay(alignment: .top) {
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                Text("\(count)").font(theme.figure(36))
                                Text("/ \(target)").font(theme.figure(18))
                            }.foregroundStyle(TrainingTheme.midnight).lineLimit(1).minimumScaleFactor(0.5)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("\(count) reps, flag at \(target)")
                        }.padding(.horizontal, -W.section).padding(.vertical, 4)
                }
                Button(action: close) {
                    ActionLine(title: "End set", symbol: theme.id == .imprint ? "stop.fill" : "checkmark")
                }.buttonStyle(.plain)
            }
        } else {
            let count = durations.count
            VStack(alignment: .leading, spacing: W.tight) {
                IndexLine("Set \(number)")
                Text(exercise).fitLine(W.title)
                Reading("\(count)", count == 1 ? "rep" : "reps", size: W.display)
                    .frame(maxHeight: .infinity)
                pulse.padding(.top, W.gap)
            }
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
        if theme.id == .imprint && !dim {
            VStack(spacing: W.tight) {
                IndexLine("Set \(number)")
                Spacer(minLength: 0)
                Text(exercise).font(Wrist.heading).lineLimit(2).minimumScaleFactor(0.72)
                    .multilineTextAlignment(.center).padding(.horizontal, 4)
                if lifting {
                    Text(began, style: .timer).fitLine(.imprint(42, .heavy)).monospacedDigit().multilineTextAlignment(.center)
                    Text("Enter reps after set").fitLine(W.note).foregroundStyle(Wrist.secondary)
                } else {
                    if let previous {
                        Text(number > 1 ? "Last set" : "Last workout").fitLine(W.note).foregroundStyle(Wrist.secondary)
                        Text(previous).fitLine(.imprint(29, .heavy)).tracking(-0.8)
                            .monospacedDigit().padding(.horizontal, 2)
                    }
                    Text(tracking ? unilateral ? "Lift with your watch arm" : "Lift to start" : "Count your reps")
                        .fitLine(W.note).foregroundStyle(TrainingTheme.lilac)
                }
                Spacer(minLength: 0)
                Button(action: action) {
                    ActionLine(title: lifting ? "End set" : "Start set", symbol: lifting ? "stop.fill" : "play.fill")
                }.buttonStyle(.plain).handGestureShortcut(.primaryAction)
            }
        } else {
            let centerManual = theme.id == .switchback && lifting && !tracking
            VStack(alignment: centerManual ? .center : .leading, spacing: W.gap) {
                IndexLine("Set \(number)")
                if !dim && !lifting {
                    ZStack(alignment: .leading) {
                        TrailScene(progress: 0)
                            .overlay(LinearGradient(colors: [.black.opacity(0.78), .clear], startPoint: .leading, endPoint: .trailing))
                            .clipShape(PixelKey())
                        Text(exercise).fitLine(theme.heading(W.minor)).padding(.horizontal, 6)
                            .shadow(color: .black, radius: 2)
                    }.frame(maxHeight: .infinity)
                } else {
                    Text(exercise).font(theme.heading(W.minor)).minimumScaleFactor(W.scale).lineLimit(2)
                        .multilineTextAlignment(centerManual ? .center : .leading)
                }
                if lifting {
                    Text(began, style: .timer).font(theme.figure(W.heading)).monospacedDigit()
                        .multilineTextAlignment(centerManual ? .center : .leading)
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
}

struct RestFace: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.isLuminanceReduced) private var dim
    let remaining: TimeInterval
    let total: TimeInterval
    let pulse: PulseLine
    let next: Int
    let records: Int
    var reps: Int
    let skip: () -> Void

    var body: some View {
        if !dim && theme.id == .imprint {
            VStack(spacing: 0) {
                WristPulse(pulse: pulse)
                if records > 0 {
                    Label("New best", systemImage: "trophy.fill").fitLine(Wrist.heading)
                        .foregroundStyle(TrainingTheme.mint)
                } else {
                    Text("Set \(max(1, next - 1)) saved").fitLine(Wrist.heading)
                }
                GeometryReader { proxy in
                    let side = min(proxy.size.width, proxy.size.height)
                    ZStack {
                        RestRipple(fraction: remaining / max(1, total), reps: reps).scaleEffect(1.07)
                        VStack(spacing: -2) {
                            Text(WorkoutFormat.time(ceil(remaining)))
                                .fitLine(.imprint(side * 0.205, .heavy)).monospacedDigit().tracking(-0.7)
                            Text("Rest").font(.system(size: min(13, max(10, side * 0.1)), weight: .medium))
                                .foregroundStyle(Wrist.secondary)
                        }.frame(width: side * 0.49)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(Int(max(0, ceil(remaining)))) seconds of rest remaining")
                    }
                }
                Button(action: skip) { ActionLine(title: "Skip rest", symbol: "forward.end.fill") }
                    .buttonStyle(.plain).handGestureShortcut(.primaryAction).accessibilityLabel("Skip rest")
            }
        } else if !dim {
            VStack(spacing: W.tight) {
                IndexLine(records > 0 ? "New best" : "Rest")
                ZStack(alignment: .top) {
                    TrailScene(progress: 0, camp: true, showSky: true).padding(.horizontal, -W.section)
                    Text(WorkoutFormat.time(ceil(remaining)))
                        .fitLine(theme.figure(39))
                        .foregroundStyle(theme.work)
                        .shadow(color: .black, radius: 2)
                        .accessibilityLabel("\(Int(max(0, ceil(remaining)))) seconds of rest remaining")
                }.frame(maxHeight: .infinity)
                pulse
                Button(action: skip) {
                    ActionLine(title: "Skip · Set \(next)", symbol: "forward.end.fill")
                }.buttonStyle(.plain).handGestureShortcut(.primaryAction).accessibilityLabel("Skip rest")
            }
        } else {
            VStack(alignment: .leading, spacing: W.gap) {
                IndexLine("Rest")
                Reading(WorkoutFormat.time(ceil(remaining)), "left")
                    .frame(maxHeight: .infinity)
                    .accessibilityLabel("\(Int(max(0, ceil(remaining)))) seconds of rest remaining")
                pulse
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
    var pulse: PulseLine?
    var lastRep: Double?

    var body: some View {
        WatchColumn {
            Text(exercise).font(W.title)
            if let pulse {
                pulse
                if let lastRep { MetricLine(name: "Last rep", value: "\(WorkoutFormat.number(lastRep)) s") }
            }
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
                Text(label).font(W.note).foregroundStyle(theme.action).accessibilityAddTraits(.isHeader)
                    .padding(.top, theme.id == .imprint ? 5 : 0)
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
        LogFace(number: strength.setNumber, unit: strength.unit, bests: bests, exercise: strength.currentExercise?.name ?? strength.dayTitle,
                step: strength.weightStep, weight: pending.suggestedWeight, reps: pending.detectedReps) { weight, reps, effort in
            guard strength.pending?.setID == pending.setID else { return }
            strength.logPendingSet(weight: weight, reps: reps, feltEffort: effort)
        } discard: {
            if strength.pending?.setID == pending.setID { strength.discardPendingSet() }
        } touched: {
            strength.pendingTouched()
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
            MetricLine(name: "Lifted", value: "\(WorkoutFormat.number(summary.volume)) \(strength.unit.rawValue)")
            Vitals(heart: summary.averageHeartRate, energy: summary.activeEnergy)
        }
    }
}
