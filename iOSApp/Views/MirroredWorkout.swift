import SwiftUI
import WatchTrackKit

struct MirroredWorkout: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(LiveWorkoutMirror.self) private var live
    @Environment(PhoneAppModel.self) private var model
    let snapshot: LiveSnapshot
    @State private var confirm = false
    @State private var discard = false

    var body: some View {
        LogPage {
            if snapshot.phase != .lifting {
                AdaptiveRow {
                    Label(snapshot.dayTitle, systemImage: "applewatch").font(.headline)
                    Spacer()
                    HeartReading(bpm: snapshot.heartRate)
                }
            }
            if snapshot.phase == .choosingExercise {
                WorkoutChoices(ids: snapshot.plannedExerciseIDs, completed: snapshot.completedExerciseIDs, mirrored: true) {
                    live.send(.selectExercise(id: $0.id))
                }
            } else {
                if snapshot.phase != .lifting || theme.id != .switchback || !counts {
                    VStack(spacing: 5) {
                        Text(snapshot.exerciseName ?? "Exercise").font(theme.heading(40))
                        if snapshot.phase != .logging {
                            Text("Set \(snapshot.setNumber)").font(.subheadline.bold()).foregroundStyle(.logSecondary)
                        }
                    }.frame(maxWidth: .infinity).multilineTextAlignment(.center)
                }
                controls
                if snapshot.phase == .ready || snapshot.phase == .resting {
                    Button("Finish exercise") { live.send(.finishExercise) }.buttonStyle(LiftButton(secondary: true))
                }
                ForEach(snapshot.loggedSets.indices, id: \.self) { i in
                    let set = snapshot.loggedSets[i]
                    LabeledContent("Set \(i + 1)", value: "\(WorkoutFormat.number(set.weight)) \(snapshot.unit.rawValue) × \(set.reps)")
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

    private var counts: Bool {
        snapshot.exerciseID.flatMap(model.queries.exercise)?.pattern.isTrackable ?? true
    }

    @ViewBuilder private var controls: some View {
        switch snapshot.phase {
        case .logging:
            if let pending = snapshot.pending {
                SetEditor(unit: snapshot.unit, weight: pending.suggestedWeight, reps: pending.detectedReps,
                          number: snapshot.setNumber, grind: pending.grind, target: snapshot.loggedSets.last?.reps,
                          durations: snapshot.repDurations ?? []) { weight, reps, felt in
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
                RecoveryScene(end: end, reps: snapshot.loggedSets.last?.reps ?? 0)
                Button("Skip rest") { live.send(.skipRest) }.buttonStyle(LiftButton(secondary: true))
            }
            Text(counts ? "Lift to start the next set automatically." : "Start the set here and enter reps when you finish.")
            Button("Start set") { live.send(.startSet) }.buttonStyle(LiftButton())
        case .lifting:
            if counts {
                if theme.id == .imprint {
                    RepPrint(count: snapshot.liveReps, durations: snapshot.repDurations ?? [])
                        .frame(maxWidth: 354).frame(maxWidth: .infinity)
                    SetReadings(snapshot: snapshot)
                } else {
                    ClimbReadout(snapshot: snapshot)
                }
            } else {
                HeartReading(bpm: snapshot.heartRate)
                Text("Enter reps after the set.")
            }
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
    let target: Int
    let durations: [Double]
    let save: (Double, Int, Int?) -> Void
    @State private var weightText: String
    @State private var repsText: String
    @State private var felt: Int?

    init(unit: WeightUnit, weight: Double, reps: Int, number: Int, grind: Double?,
         target: Int? = nil, durations: [Double] = [], save: @escaping (Double, Int, Int?) -> Void) {
        self.unit = unit
        self.number = number
        self.grind = grind
        self.target = max(1, target ?? 10)
        self.durations = durations
        self.save = save
        _weightText = State(initialValue: WorkoutFormat.number(weight))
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
            if theme.id == .imprint {
                ImprintBloom(count: max(0, reps ?? 0), durations: durations).frame(height: 122)
            } else if theme.id == .switchback {
                TrailScene(progress: Double(reps ?? 0) / Double(target)).frame(height: 128).clipShape(PixelKey())
            }
            field("Weight in \(unit.rawValue)", $weightText, decimal: true) { direction in
                weightText = WorkoutFormat.number(min(9999, max(0, (load ?? 0) + unit.step * Double(direction))))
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
