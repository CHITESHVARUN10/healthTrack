import SwiftUI
import WatchTrackKit

struct WatchSet: View {
    @Environment(StrengthWorkoutController.self) private var strength
    @Environment(WatchAppModel.self) private var model
    @State private var closing = false
    @Environment(\.isLuminanceReduced) private var dim

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Text(strength.currentExercise?.name ?? strength.dayTitle)
                    .font(.headline).lineLimit(2).minimumScaleFactor(0.75)
                HStack {
                    Text("Set \(strength.setNumber)")
                    Spacer()
                    HeartReading(bpm: strength.heartRate)
                }.font(.subheadline.bold())
                if strength.phase == .resting, let rest = strength.restEndsAt {
                    WatchRecords(records: strength.newRecords, compact: true)
                    RestClock(end: rest)
                    if !dim {
                        Button("Skip rest") { strength.skipRest() }.buttonStyle(LiftButton())
                        if strength.canCountReps { Text("Lift to start the next set.").font(.footnote) }
                        Button("Start set") { strength.startSet() }
                    }
                } else if strength.phase == .lifting {
                    if strength.canCountReps {
                        RepReadout(count: strength.liveReps.count)
                    } else {
                        Text("Enter reps after the set.").font(.headline).padding(.vertical)
                    }
                    Button("End set") {
                        closing = true
                        Task { await strength.endSet() }
                    }.buttonStyle(LiftButton()).disabled(closing)
                } else {
                    if !strength.loggedSets.isEmpty {
                        WatchRecords(records: strength.newRecords.filter { $0.subjectID == strength.currentExercise?.id }, compact: true)
                    }
                    Text(strength.canCountReps ? "Lift to start" : "Manual reps")
                        .font(.title3.bold()).foregroundStyle(Forge.powder).padding(.vertical, 6)
                    Button("Start set") { strength.startSet() }.buttonStyle(LiftButton())
                }
                if strength.phase != .lifting {
                    Button("Finish exercise") { strength.finishExercise() }
                }
                if strength.currentExercise?.unilateral == true {
                    Text("Only the watch arm is counted.").font(.footnote)
                }
                if !strength.loggedSets.isEmpty {
                    Text("This workout").font(.headline)
                    ForEach(strength.loggedSets.indices, id: \.self) { i in
                        let set = strength.loggedSets[i]
                        setRow(i + 1, set.weight, set.reps)
                    }
                }
                if let exercise = strength.currentExercise {
                    let previous = model.queries.previousSets(exerciseID: exercise.id, excluding: strength.snapshot?.sessionID)
                    if !previous.isEmpty {
                        Text("Last workout").font(.headline)
                        ForEach(previous) { set in
                            setRow(set.order + 1, set.unit.convert(set.weight, to: strength.unit), set.reps)
                        }
                    }
                }
                WatchEnd()
            }.multilineTextAlignment(.center)
        }
    }

    private func setRow(_ number: Int, _ weight: Double, _ reps: Int) -> some View {
        HStack {
            Text("Set \(number)").foregroundStyle(.secondary)
            Spacer()
            Text("\(Forge.number(weight)) \(strength.unit.rawValue) × \(reps)")
        }.font(.footnote)
    }
}

struct WatchLog: View {
    @Environment(StrengthWorkoutController.self) private var strength
    let pending: PendingSet
    @State private var weight: Double
    @State private var reps: Int
    @State private var effort: Int?
    @State private var options = false
    @State private var discard = false
    @FocusState private var focused: Bool

    init(pending: PendingSet) {
        self.pending = pending
        _weight = State(initialValue: pending.suggestedWeight)
        _reps = State(initialValue: pending.detectedReps)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 5) {
                Button { options = true } label: {
                    HStack(spacing: 5) {
                        Text("Set \(strength.setNumber)")
                        Spacer()
                        if let grind = pending.grind { Text("Grind \(Int(grind))") }
                        Image(systemName: "ellipsis.circle").foregroundStyle(Forge.powder)
                    }.font(.footnote.bold()).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("Rate effort or discard set")
                HStack(spacing: 5) {
                    Text("\(Forge.number(weight)) \(strength.unit.rawValue)")
                        .font(Forge.figure(40)).minimumScaleFactor(0.55).lineLimit(1)
                    Image(systemName: "digitalcrown.arrow.clockwise").font(.footnote)
                }
                .foregroundStyle(Forge.powder)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
                .focusable()
                .focused($focused)
                .digitalCrownRotation($weight, from: 0, through: max(weight, 1500), by: strength.unit.step,
                                      sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
                .onTapGesture { focused = true }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Weight, \(Forge.number(weight)) \(strength.unit.rawValue)")
                .accessibilityAdjustableAction { direction in
                    weight = max(0, weight + (direction == .increment ? 1 : -1) * strength.unit.step)
                }
                HStack(spacing: 4) {
                    Button { reps -= 1 } label: { Image(systemName: "minus").frame(width: 44, height: 44) }
                        .disabled(reps == 0).accessibilityLabel("Remove rep")
                    Text("\(reps) reps").font(.headline).minimumScaleFactor(0.65).lineLimit(1)
                        .frame(maxWidth: .infinity)
                    Button { reps += 1 } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
                        .accessibilityLabel("Add rep")
                }.buttonStyle(.plain)
                Button("Save set") {
                    guard strength.pending?.setID == pending.setID else { return }
                    strength.logPendingSet(weight: weight, reps: reps, feltEffort: effort)
                }.buttonStyle(LiftButton()).disabled(reps == 0)
                if let effort { Text("Effort \(effort)/10").font(.footnote) }
                WatchRecords(records: strength.newRecords, compact: true)
            }
        }
        .onAppear { focused = true }
        .sheet(isPresented: $options, onDismiss: { focused = true }) {
            List {
                Button("Discard set", role: .destructive) { discard = true }
                    .confirmationDialog("Discard this set?", isPresented: $discard, titleVisibility: .visible) {
                        Button("Discard set", role: .destructive) {
                            if strength.pending?.setID == pending.setID { strength.discardPendingSet() }
                        }
                    }
                Section("How hard was it?") {
                    Button("Skip rating") { effort = nil; options = false }
                    ForEach(1...10, id: \.self) { n in
                        Button(n == 1 ? "1  Easy" : n == 10 ? "10  All out" : "\(n)") {
                            effort = n
                            options = false
                        }
                    }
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
            VStack(spacing: 8) {
                Text(summary.title).font(.headline)
                Text("\(summary.sets) sets").font(Forge.figure(42))
                Text("\(summary.exercises) exercises")
                Text(Forge.time(summary.duration)).monospacedDigit()
                WatchRecords(records: strength.workoutRecords)
                Text("\(Forge.number(summary.volume)) \(strength.unit.rawValue) lifted")
                if let grind = summary.averageGrind { Text("Avg grind \(Int(grind.rounded()))") }
                if let bpm = summary.averageHeartRate { HeartReading(bpm: bpm) }
                if let energy = summary.activeEnergy { Text("\(Int(energy)) kcal") }
                Button("Done") { strength.dismissSummary() }.buttonStyle(LiftButton())
            }
        }
    }
}

#Preview("Rep landed") {
    VStack(spacing: 4) {
        Text("Barbell curl").font(.headline)
        HStack { Text("Set 2"); Spacer(); HeartReading(bpm: 138) }
        RepReadout(count: 8)
        Button("End set") {}.buttonStyle(LiftButton())
    }.frame(maxWidth: 185).frame(width: 205, height: 251)
}

#Preview("Log set") {
    WatchLog(pending: PendingSet(setID: UUID(), detectedReps: 10, suggestedWeight: 27.5,
                                 durationSeconds: 29, grind: 45))
        .environment(WatchAppModel.shared.strength).frame(width: 205, height: 251)
}

#Preview("Rest, always on") {
    RestClock(end: .now.addingTimeInterval(90))
        .environment(\.isLuminanceReduced, true)
        .frame(width: 205, height: 251)
}

#Preview("Strength summary") {
    let session = WorkoutSession(startedAt: .now.addingTimeInterval(-2700), endedAt: .now,
                                 dayTitle: "Arms", source: .watch)
    StrengthSummary(summary: WorkoutSummary(session: session))
        .environment(WatchAppModel.shared.strength).frame(width: 205, height: 251)
}
