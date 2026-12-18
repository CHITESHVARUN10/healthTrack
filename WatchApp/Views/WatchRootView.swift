import SwiftData
import SwiftUI
import WatchTrackKit

struct WatchRootView: View {
    @Environment(StrengthWorkoutController.self) private var strength
    @Environment(CardioWorkoutController.self) private var cardio
    @State private var busy = false
    @Environment(\.isLuminanceReduced) private var dim

    var body: some View {
        Group {
            if strength.isActive {
                if strength.phase == .choosingExercise {
                    WatchPicker()
                } else if let pending = strength.pending, strength.phase == .logging {
                    WatchLog(pending: pending).id(pending.setID)
                } else {
                    WatchSet().id(strength.phase)
                }
            } else if cardio.isActive {
                WatchCardio()
            } else if let summary = strength.summary {
                StrengthSummary(summary: summary)
            } else if let record = cardio.lastFinished {
                CardioSummary(record: record)
            } else if busy {
                ProgressView("Starting…")
            } else {
                WatchHome(busy: $busy)
            }
        }
        .tint(dim ? Forge.chalk.opacity(0.6) : Forge.powder)
        .transaction { if dim { $0.disablesAnimations = true } }
        .alert("Workout update", isPresented: Binding(get: {
            strength.errorMessage != nil || cardio.errorMessage != nil
        }, set: { if !$0 { strength.errorMessage = nil; cardio.errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(strength.errorMessage ?? cardio.errorMessage ?? "")
        }
    }
}

private struct WatchHome: View {
    @Environment(WatchAppModel.self) private var model
    @Query(filter: #Predicate<TrainingSplit> { $0.isActive }) private var splits: [TrainingSplit]
    @Query(sort: \WorkoutSession.startedAt, order: .reverse) private var sessions: [WorkoutSession]
    @Binding var busy: Bool
    @State private var selection: UUID?
    @State private var free = false

    var body: some View {
        let split = splits.first
        let day = free ? nil : split?.days.first { $0.id == selection } ?? split.flatMap(model.queries.suggestedDay)
        NavigationStack {
            ScrollView {
                VStack(spacing: 7) {
                    if let day, let split {
                        Text("Day \(day.index + 1) of \(split.days.count)").font(.footnote)
                        Text(day.title).font(Forge.figure(36)).lineLimit(2).minimumScaleFactor(0.65)
                        Sleeve(count: split.days.count, selected: day.index).frame(width: 105, height: 32)
                    } else {
                        Text("Free session").font(.title3.bold())
                        if split == nil {
                            Text("Set up your split on iPhone.").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Button(day?.isRest == true ? "Mark rest day" : day == nil ? "Start free session" : "Start") {
                        if let day, day.isRest {
                            let writer = SessionWriter(context: model.container.mainContext)
                            let session = writer.startSession(dayTitle: day.title, splitID: split?.id, dayIndex: day.index, source: .watch)
                            writer.finish(session)
                            SyncEngine.shared.send(writer.commit(session))
                            selection = nil
                        } else {
                            busy = true
                            Task {
                                await model.strength.start(day: day, split: day == nil ? nil : split)
                                busy = false
                            }
                        }
                    }.buttonStyle(LiftButton())
                    NavigationLink("Cardio") {
                        List(CardioMode.allCases) { mode in
                            Button {
                                busy = true
                                Task {
                                    await model.cardio.start(mode: mode)
                                    busy = false
                                }
                            } label: { Label(mode.displayName, systemImage: mode.symbol) }
                        }.navigationTitle("Cardio")
                    }.buttonStyle(LiftButton(secondary: true))
                    if let split {
                        NavigationLink("Choose day") {
                            WatchDayList(split: split) { day in
                                selection = day?.id
                                free = day == nil
                            }
                        }
                    }
                    WatchCheckIn()
                }.multilineTextAlignment(.center)
            }
        }
        .onChange(of: sessions.first?.endedAt) { selection = nil; free = false }
    }
}

private struct WatchDayList: View {
    @Environment(\.dismiss) private var dismiss
    let split: TrainingSplit
    let choose: (SplitDay?) -> Void
    var body: some View {
        List {
            ForEach(split.orderedDays) { day in
                Button("\(day.index + 1). \(day.title)") { choose(day); dismiss() }
            }
            Button("Free session") { choose(nil); dismiss() }
        }.navigationTitle("Choose day")
    }
}

private struct WatchPicker: View {
    @State private var search = ""
    @Environment(StrengthWorkoutController.self) private var strength
    @Environment(WatchAppModel.self) private var model

    var body: some View {
        NavigationStack {
            List {
                if search.isEmpty {
                    ForEach(strength.plannedExercises) { exercise in row(exercise) }
                    Section("By muscle") {
                        ForEach(MuscleGroup.allCases) { muscle in
                            NavigationLink(muscle.displayName) {
                                List(model.queries.allExercises().filter { $0.muscle == muscle }) { row($0) }
                                    .navigationTitle(muscle.displayName)
                            }
                        }
                    }
                    WatchEnd()
                } else {
                    let matches = model.queries.allExercises().filter { $0.name.localizedCaseInsensitiveContains(search) }
                    if matches.isEmpty { Text("Try another exercise name.") }
                    ForEach(matches) { row($0) }
                }
            }
            .searchable(text: $search, prompt: "Exercise")
            .navigationTitle(strength.dayTitle)
        }
    }

    private func row(_ exercise: ExerciseDefinition) -> some View {
        Button { strength.selectExercise(exercise) } label: {
            HStack {
                Text(exercise.name)
                if strength.completedExerciseIDs.contains(exercise.id) {
                    Image(systemName: "checkmark").foregroundStyle(Forge.powder).accessibilityLabel("Completed")
                }
            }.frame(minHeight: 44)
        }
    }
}

struct WatchEnd: View {
    @Environment(StrengthWorkoutController.self) private var strength
    @State private var confirm = false
    @State private var ending = false

    var body: some View {
        Button("End workout", role: .destructive) { confirm = true }
            .disabled(ending)
            .confirmationDialog("End workout?", isPresented: $confirm, titleVisibility: .visible) {
                Button("End workout", role: .destructive) {
                    ending = true
                    Task { await strength.endWorkout() }
                }
            } message: {
                Text(strength.phase == .lifting ? "The current set won’t be saved." : "Keep all saved sets.")
            }
    }
}

#Preview("Home") {
    let model = WatchAppModel.shared
    WatchRootView().environment(model).environment(model.strength).environment(model.cardio)
        .modelContainer(model.container).frame(width: 205, height: 251)
}
