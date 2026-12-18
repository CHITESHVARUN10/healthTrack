import SwiftUI
import WatchTrackKit

struct MirroredWorkout: View {
    @Environment(LiveWorkoutMirror.self) private var live
    @Environment(PhoneAppModel.self) private var model
    let snapshot: LiveSnapshot
    @State private var confirm = false
    @State private var discard = false

    var body: some View {
        LogPage {
            AdaptiveRow {
                Label(snapshot.dayTitle, systemImage: "applewatch").font(.headline)
                Spacer()
                HeartReading(bpm: snapshot.heartRate)
            }
            if snapshot.phase == .choosingExercise {
                WorkoutChoices(ids: snapshot.plannedExerciseIDs, completed: snapshot.completedExerciseIDs, mirrored: true) {
                    live.send(.selectExercise(id: $0.id))
                }
            } else {
                Text(snapshot.exerciseName ?? "Exercise").font(.largeTitle.weight(.heavy).width(.condensed))
                if snapshot.phase != .logging { PageHeading("Set \(snapshot.setNumber)") }
                controls
                if snapshot.phase == .ready || snapshot.phase == .resting {
                    Button("Finish exercise") { live.send(.finishExercise) }.buttonStyle(LiftButton(secondary: true))
                }
                ForEach(snapshot.loggedSets.indices, id: \.self) { i in
                    let set = snapshot.loggedSets[i]
                    LabeledContent("Set \(i + 1)", value: "\(Forge.number(set.weight)) \(snapshot.unit.rawValue) × \(set.reps)")
                }
            }
            if snapshot.phase != .logging {
                Button("End workout", role: .destructive) { confirm = true }.buttonStyle(.bordered).controlSize(.large)
            }
        }
        .id(snapshot.phase)
        .navigationTitle("On your watch").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("End workout?", isPresented: $confirm, titleVisibility: .visible) {
            Button("End workout", role: .destructive) {
                if live.snapshot?.sessionID == snapshot.sessionID, live.snapshot?.phase != .logging {
                    live.send(.endWorkout)
                }
            }
        } message: { Text("Only saved sets will appear in History.") }
    }

    @ViewBuilder private var controls: some View {
        let counts = snapshot.exerciseID.flatMap(model.queries.exercise)?.pattern.isTrackable ?? true
        switch snapshot.phase {
        case .logging:
            if let pending = snapshot.pending {
                SetEditor(unit: snapshot.unit, weight: pending.suggestedWeight, reps: pending.detectedReps,
                          number: snapshot.setNumber, grind: pending.grind) { weight, reps, felt in
                    live.send(.logSet(setID: pending.setID, weight: weight, reps: reps, feltEffort: felt))
                }.id(pending.setID)
                Button("Discard set", systemImage: "trash", role: .destructive) { discard = true }
                    .buttonStyle(.bordered).controlSize(.large)
                    .confirmationDialog("Discard this set?", isPresented: $discard, titleVisibility: .visible) {
                        Button("Discard set", role: .destructive) { live.send(.discardSet(setID: pending.setID)) }
                    }
            }
        case .resting, .ready:
            if let kinds = snapshot.lastSetRecords, !snapshot.loggedSets.isEmpty {
                RecordNotice(kinds: kinds)
            }
            if snapshot.phase == .resting, let end = snapshot.restEndsAt {
                RestClock(end: end)
                Button("Skip rest") { live.send(.skipRest) }.buttonStyle(.bordered).controlSize(.large)
            }
            Text(counts ? "Lift to start the next set automatically." : "Start the set here and enter reps when you finish.")
            Button("Start set") { live.send(.startSet) }.buttonStyle(LiftButton())
        case .lifting:
            if counts {
                RepReadout(count: snapshot.liveReps).frame(maxWidth: .infinity)
            } else { Text("Enter reps after the set.") }
            Button("End set") { live.send(.endSet) }.buttonStyle(LiftButton())
        default: EmptyView()
        }
    }
}

struct SetEditor: View {
    @Environment(\.trainingTheme) private var theme
    let unit: WeightUnit
    let number: Int
    let grind: Double?
    let save: (Double, Int, Int?) -> Void
    @State private var weightText: String
    @State private var repsText: String
    @State private var felt: Int?

    init(unit: WeightUnit, weight: Double, reps: Int, number: Int, grind: Double?,
         save: @escaping (Double, Int, Int?) -> Void) {
        self.unit = unit
        self.number = number
        self.grind = grind
        self.save = save
        _weightText = State(initialValue: Forge.number(weight))
        _repsText = State(initialValue: String(reps))
    }

    private var load: Double? { weightText.decimal }
    private var reps: Int? { Int(repsText) }

    var body: some View {
        VStack(spacing: 16) {
            AdaptiveRow {
                Text("Set \(number)").font(.headline)
                Spacer()
                if let grind { Text("Grind \(Int(grind)) / 100").foregroundStyle(.logSecondary) }
            }
            field("Weight in \(unit.rawValue)", $weightText, decimal: true) { direction in
                weightText = Forge.number(min(9999, max(0, (load ?? 0) + unit.step * Double(direction))))
            }
            field("Reps", $repsText, decimal: false) { direction in
                repsText = String(max(0, min(9999, reps ?? 0) + direction))
            }
            AdaptiveRow {
                Text("Effort")
                Spacer(minLength: 0)
                Picker("How hard was it?", selection: $felt) {
                    Text("Optional").tag(nil as Int?)
                    ForEach(1...10, id: \.self) { n in
                        Text(n == 1 ? "1  Easy" : n == 10 ? "10  All out" : "\(n)").tag(Optional(n))
                    }
                }.pickerStyle(.menu).labelsHidden().frame(minHeight: 44)
            }
            Button("Save set") {
                if let load, let reps { save(load, reps, felt) }
            }.buttonStyle(LiftButton()).disabled(!(0...9999).contains(load ?? -1) || !(1...9999).contains(reps ?? 0))
        }
    }

    private func field(_ title: String, _ value: Binding<String>, decimal: Bool, adjust: @escaping (Int) -> Void) -> some View {
        HStack {
            Button { adjust(-1) } label: { Image(systemName: "minus").frame(width: 48, height: 48) }
                .accessibilityLabel("Decrease \(title)")
            VStack(spacing: 0) {
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.logSecondary)
                TextField(title, text: value)
                    .multilineTextAlignment(.center).keyboardType(decimal ? .decimalPad : .numberPad)
                    .font(theme.figure(40)).minimumScaleFactor(0.65)
            }
            Button { adjust(1) } label: { Image(systemName: "plus").frame(width: 48, height: 48) }
                .accessibilityLabel("Increase \(title)")
        }
        .buttonStyle(.bordered)
    }
}
