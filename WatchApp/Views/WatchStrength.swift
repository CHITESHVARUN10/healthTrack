import SwiftUI
import WatchTrackKit

/// Keep paging and the focusable Crown dial mutually exclusive.
struct WorkoutPages<Controls: View, Metrics: View, Details: View>: View {
    @ViewBuilder let controls: () -> Controls
    @ViewBuilder let metrics: () -> Metrics
    @ViewBuilder let details: () -> Details
    @Environment(\.isLuminanceReduced) private var dim
    @State private var page = 1

    var body: some View {
        if dim {
            metrics().padding(.horizontal, WatchTheme.section)
        } else {
            TabView(selection: $page) {
                controls().padding(.horizontal, WatchTheme.section).tag(0)
                metrics().padding(.horizontal, WatchTheme.section)
                    .padding(.top, WatchTheme.status)
                    .padding(.bottom, WatchTheme.space)
                    .ignoresSafeArea(.container, edges: .vertical)
                    .tag(1)
                    .accessibilityHint("Turn the Crown up for controls or down for details.")
                details().padding(.horizontal, WatchTheme.section).tag(2)
            }.tabViewStyle(.verticalPage)
        }
    }
}

struct WatchSet: View {
    @Environment(StrengthWorkoutController.self) private var strength
    @Environment(WatchAppModel.self) private var model
    @State private var closing = false
    @State private var previous: [String] = []
    @State private var peak: Double?
    @State private var profile = AthleteProfile.load()

    private var exercise: String { strength.currentExercise?.name ?? strength.dayTitle }
    private var records: [PersonalRecord] {
        strength.newRecords.filter { $0.subjectID == strength.currentExercise?.id }
    }
    private var logged: [String] {
        strength.loggedSets.map { "\(Forge.number($0.weight)) \(strength.unit.rawValue) × \($0.reps)" }
    }

    var body: some View {
        WorkoutPages {
            VStack(spacing: WatchTheme.space) {
                Text(exercise).wristLine(WatchTheme.title)
                if strength.phase == .lifting {
                    Button("End set", action: endSet).buttonStyle(WristButton()).disabled(closing)
                } else {
                    if strength.phase == .resting {
                        Button("Start set") { strength.startSet() }.buttonStyle(WristButton())
                    }
                    Button("Finish exercise") { strength.finishExercise() }
                        .buttonStyle(WristButton(role: .secondary))
                }
                WatchEnd()
            }
        } metrics: {
            if strength.phase == .resting, let end = strength.restEndsAt {
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    WristRest(remaining: end.timeIntervalSince(tick.date),
                              pulse: WristPulse(bpm: strength.heartRate, profile: profile, peak: peak),
                              next: strength.setNumber, tracking: strength.canCountReps,
                              records: records.count, skip: strength.skipRest)
                }
            } else {
                let lifting = strength.phase == .lifting
                WristSet(exercise: exercise, number: strength.setNumber,
                         pulse: WristPulse(bpm: strength.heartRate, profile: profile),
                         tracking: strength.canCountReps, lifting: lifting,
                         durations: strength.liveReps.map(\.duration), previous: logged.last ?? previous.first,
                         unilateral: strength.currentExercise?.unilateral == true, records: records.count,
                         action: lifting ? endSet : strength.startSet)
                    .disabled(closing)
            }
        } details: {
            ScrollView {
                VStack(spacing: WatchTheme.space) {
                    Text(exercise).font(WatchTheme.title)
                    if strength.currentExercise?.unilateral == true && strength.canCountReps {
                        Text("Only the watch arm is counted.").font(WatchTheme.note)
                    }
                    WatchRecords(records: records, unit: strength.unit)
                    WristHistory(current: logged, previous: previous)
                }
            }
        }
        .onChange(of: strength.heartRate, initial: true) {
            if strength.phase == .resting, let bpm = strength.heartRate { peak = max(peak ?? bpm, bpm) }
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

struct WatchLog: View {
    @Environment(StrengthWorkoutController.self) private var strength
    @Environment(WatchAppModel.self) private var model
    let pending: PendingSet
    @State private var weight: Double
    @State private var reps: Int
    @State private var effort: Int?
    @State private var options = false
    @State private var discard = false
    @State private var bests = RecordRules.StrengthBests()

    init(pending: PendingSet) {
        self.pending = pending
        _weight = State(initialValue: pending.suggestedWeight)
        _reps = State(initialValue: pending.detectedReps)
    }

    var body: some View {
        WristLog(number: strength.setNumber, unit: strength.unit, weight: $weight, reps: $reps,
                 effort: effort, grind: pending.grind, bests: bests, editing: options,
                 options: { options = true }) {
            guard strength.pending?.setID == pending.setID, reps > 0, !options else { return }
            strength.logPendingSet(weight: weight, reps: reps, feltEffort: effort)
        }
        .padding(.horizontal, WatchTheme.inset)
        .sensoryFeedback(.selection, trigger: reps)
        .task(id: pending.setID) {
            guard let id = strength.currentExercise?.id else { return }
            bests = RecordKeeper(context: model.container.mainContext).bests(exerciseID: id)
        }
        .sheet(isPresented: $options) {
            ScrollView {
                WristEffort(effort: effort, choose: { effort = $0; options = false }, discard: { discard = true })
                    .padding(.horizontal, WatchTheme.inset)
            }
            .confirmationDialog("Discard this set?", isPresented: $discard, titleVisibility: .visible) {
                Button("Discard set", role: .destructive) {
                    if strength.pending?.setID == pending.setID { strength.discardPendingSet() }
                }
            }
        }
    }
}

struct StrengthSummary: View {
    @Environment(StrengthWorkoutController.self) private var strength
    let summary: WorkoutSummary

    var body: some View {
        ScrollView {
            VStack(spacing: WatchTheme.space) {
                WristFinish(title: summary.title, result: summary.sets == 1 ? "1 set" : "\(summary.sets) sets",
                            duration: summary.duration)
                WatchRecords(records: strength.workoutRecords, unit: strength.unit)
                WristRow(name: "Exercises", value: "\(summary.exercises)")
                WristRow(name: "Lifted", value: "\(Forge.number(summary.volume)) \(strength.unit.rawValue)")
                if let grind = summary.averageGrind { WristRow(name: "Avg grind", value: "\(Int(grind.rounded()))") }
                WristVitals(heart: summary.averageHeartRate, energy: summary.activeEnergy)
                Button("Done", action: strength.dismissSummary).buttonStyle(WristButton()).wristPrimary()
            }.padding(.horizontal, WatchTheme.inset)
        }
    }
}
