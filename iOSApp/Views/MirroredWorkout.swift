import SwiftUI
import WatchTrackKit

struct MirroredWorkout: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(LiveWorkoutMirror.self) private var live
    @Environment(PhoneAppModel.self) private var model
    let snapshot: LiveSnapshot
    @State private var confirm = false
    @State private var discard = false
    @State private var overview = false
    @State private var showTabs = false
    @Environment(\.colorScheme) private var mode

    var body: some View {
        Group {
            if theme.id == .imprint && snapshot.phase != .choosingExercise {
                imprint
            } else {
                standard
            }
        }
        .confirmationDialog("End workout?", isPresented: $confirm, titleVisibility: .visible) {
            Button("End workout", role: .destructive) {
                if live.snapshot?.sessionID == snapshot.sessionID, live.snapshot?.phase != .logging {
                    live.send(.endWorkout)
                }
            }
        } message: { Text("Only saved sets will appear in History.") }
    }

    private var standard: some View {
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
    }

    private var imprint: some View {
        let rest = snapshot.phase == .resting
        let logging = snapshot.phase == .logging
        let exercise = snapshot.exerciseName ?? "Exercise"
        let saved = snapshot.loggedSets.last
        let title = rest ? "Set \(snapshot.loggedSets.count) saved" : logging ? "Check your set" : exercise
        return ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 7) {
                    Text(title).font(.imprint(title.count > 13 ? 34 : 46, .heavy)).tracking(-1.9)
                        .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.65)
                    if rest, let saved {
                        Text("\(saved.reps) reps  ×  \(WorkoutFormat.number(saved.weight)) \(snapshot.unit.rawValue)")
                    } else if logging, let pending = snapshot.pending {
                        Text(exercise + "  ·  " + WorkoutFormat.time(pending.durationSeconds)).printHint()
                    } else {
                        HStack(spacing: 11) {
                            Text("Set \(snapshot.setNumber)")
                            if let times = snapshot.repDurations, !times.isEmpty, snapshot.phase == .lifting {
                                Text("·")
                                Label(WorkoutFormat.time(times.reduce(0, +)), systemImage: "timer")
                                    .accessibilityLabel("Total rep time \(WorkoutFormat.time(times.reduce(0, +)))")
                            }
                        }.foregroundStyle(Color.printMuted)
                    }
                }.font(.imprint(17, .medium)).padding(.top, 14)
                if rest, let end = snapshot.restEndsAt {
                    RecoveryScene(end: end, reps: saved?.reps ?? 0, fullPage: true)
                    VStack(spacing: 3) {
                        Text("Up next").font(.imprint(16, .medium)).opacity(0.86)
                        Text("\(exercise) · Set \(snapshot.setNumber)").font(.imprint(22, .bold))
                    }.multilineTextAlignment(.center)
                    HStack(spacing: 12) {
                        Button("Skip rest") { live.send(.skipRest) }
                            .frame(maxWidth: .infinity, minHeight: 60).background(.white.opacity(0.14), in: Capsule())
                        Button("Next set") { live.send(.startSet) }
                            .frame(maxWidth: .infinity, minHeight: 60).foregroundStyle(TrainingTheme.iris)
                            .background(.white, in: Capsule())
                    }.font(.imprint(18, .bold)).buttonStyle(.plain)
                    if let kinds = snapshot.lastSetRecords { RecordNotice(kinds: kinds) }
                } else if snapshot.phase == .ready {
                    ZStack {
                        ImprintBloom(count: saved?.reps ?? 8)
                        if let saved {
                            VStack(spacing: 0) {
                                Text(WorkoutFormat.number(saved.weight)).font(.imprint(32, .heavy))
                                Text(snapshot.unit.rawValue).printHint()
                            }.frame(maxWidth: 93).lineLimit(1).minimumScaleFactor(0.45)
                        }
                    }.aspectRatio(1, contentMode: .fit).frame(maxWidth: 320)
                    Text(counts ? "Lift when ready" : "Use the timer").font(.imprint(22, .bold))
                    Text(counts ? "The first rep starts your set automatically." : "Start and end this set by hand.").printHint()
                    Button("Start set", systemImage: "play.fill") { live.send(.startSet) }.buttonStyle(LiftButton())
                } else {
                    controls
                }
            }.padding(.horizontal, 24).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
        }
        .id(snapshot.phase)
        .scrollDismissesKeyboard(.interactively)
        .foregroundStyle(rest ? .white : Color.printText)
        .background {
            if rest { Color(rgb: mode == .dark ? 0x27208C : 0x3128C4).ignoresSafeArea() } else { ImprintPaper() }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(rest ? .dark : nil, for: .navigationBar)
        .toolbar(showTabs ? .visible : .hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(showTabs ? "Full screen" : "Show tabs", systemImage: showTabs ? "chevron.up" : "chevron.down") {
                    showTabs.toggle()
                }.tint(rest ? .white : Color.printAccent)
            }
            ToolbarItem(placement: .principal) {
                Group {
                    if rest { HeartReading(bpm: snapshot.heartRate).labelStyle(.titleAndIcon) }
                    else if logging { Text("Set \(snapshot.setNumber)") }
                    else { Label("Live on Watch", systemImage: "applewatch").labelStyle(.titleAndIcon) }
                }.font(.imprint(15, .bold)).foregroundStyle(rest ? .white : Color.printAccent)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Workout options", systemImage: "ellipsis") {
                    Button("Set history") { overview = true }
                    if rest || snapshot.phase == .ready {
                        Button("Finish exercise") { live.send(.finishExercise) }
                    }
                    if !logging { Button("End workout", role: .destructive) { confirm = true } }
                }.tint(rest ? .white : Color.printAccent)
            }
        }
        .sheet(isPresented: $overview) {
            NavigationStack {
                LogPage {
                    ImprintTitle(exercise)
                    if snapshot.loggedSets.isEmpty { Text("No saved sets yet").printHint() }
                    ForEach(snapshot.loggedSets.indices.reversed(), id: \.self) { i in
                        let set = snapshot.loggedSets[i]
                        ImprintEntry(title: "Set \(i + 1)", value: "\(WorkoutFormat.number(set.weight)) \(snapshot.unit.rawValue) × \(set.reps)",
                                     petals: set.reps, arrow: false)
                    }
                }.navigationTitle(snapshot.dayTitle).navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { overview = false } }
            }.presentationDetents([.medium, .large])
        }
    }

    private var counts: Bool {
        snapshot.exerciseID.flatMap(model.queries.exercise)?.pattern.isTrackable ?? true
    }

    @ViewBuilder private var controls: some View {
        switch snapshot.phase {
        case .logging:
            if let pending = snapshot.pending {
                SetEditor(unit: snapshot.unit, step: WeightSteps.step(for: snapshot.exerciseID.flatMap(model.queries.exercise), unit: snapshot.unit),
                          weight: pending.suggestedWeight, reps: pending.detectedReps,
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
            if theme.id == .imprint {
                Button("End set", systemImage: "stop.fill") { live.send(.endSet) }.buttonStyle(LiftButton())
            } else {
                Button("End set") { live.send(.endSet) }.buttonStyle(LiftButton())
            }
        default: EmptyView()
        }
    }
}

struct SetEditor: View {
    @Environment(\.trainingTheme) private var theme
    let unit: WeightUnit
    /// Weight change per − / + press for this exercise (5 kg barbell, 2.5 kg dumbbells…).
    let step: Double
    let number: Int
    let grind: Double?
    let target: Int
    let durations: [Double]
    let save: (Double, Int, Int?) -> Void
    @State private var weightText: String
    @State private var repsText: String
    @State private var felt: Int?

    init(unit: WeightUnit, step: Double? = nil, weight: Double, reps: Int, number: Int, grind: Double?,
         target: Int? = nil, durations: [Double] = [], save: @escaping (Double, Int, Int?) -> Void) {
        self.unit = unit
        self.step = step ?? unit.step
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
            if theme.id == .imprint {
                RepPrint(count: max(0, reps ?? 0), durations: durations).frame(maxWidth: 235)
                if let grind { Text("Grind \(Int(grind)) / 100").printHint() }
            } else {
                AdaptiveRow {
                    Text("Set \(number)").font(.headline)
                    Spacer()
                    if let grind { Text("Grind \(Int(grind)) / 100").foregroundStyle(.logSecondary) }
                }
                TrailScene(progress: Double(reps ?? 0) / Double(target)).frame(height: 128).clipShape(PixelKey())
            }
            field("Weight in \(unit.rawValue)", $weightText, decimal: true) { direction in
                weightText = WorkoutFormat.number(min(9999, WeightSteps.snap((load ?? 0) + step * Double(direction), step: step)))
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
            Button {
                if let load, let reps { save(load, reps, felt) }
            } label: {
                if theme.id == .imprint { Label("Save set", systemImage: "checkmark") }
                else { Text("Save set") }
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
        .buttonBorderShape(theme.id == .imprint ? .circle : .automatic)
    }
}
