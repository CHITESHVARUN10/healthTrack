import SwiftData
import SwiftUI
import WatchTrackKit

struct WatchRootView: View {
    @Environment(WatchAppModel.self) private var model
    private var theme: TrainingTheme {
        #if DEBUG
        if let review = TrainingTheme.review { return TrainingTheme(review) }
        #endif
        return TrainingTheme(model.profile.theme)
    }

    @Environment(StrengthWorkoutController.self) private var strength
    @Environment(CardioWorkoutController.self) private var cardio
    @State private var busy = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.isLuminanceReduced) private var dim

    var body: some View {
        #if DEBUG
        if let fixture = WatchSample.launch {
            fixture.environment(\.trainingTheme, theme)
        } else {
            app.environment(\.trainingTheme, theme)
        }
        #else
        app.environment(\.trainingTheme, theme)
        #endif
    }

    private var app: some View {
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
        .tint(dim ? WatchTheme.lowPower : theme.action)
        .foregroundStyle(dim ? WatchTheme.lowPower : WatchTheme.ink)
        .background(WatchTheme.field)
        .transaction { if dim || reduce { $0.disablesAnimations = true } }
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
                VStack(spacing: WatchTheme.gap) {
                    if let split {
                        NavigationLink {
                            WatchDayList(split: split) { day in
                                selection = day?.id
                                free = day == nil
                            }
                        } label: {
                            if let day {
                                WristDay(title: day.title, index: day.index, count: split.days.count)
                            } else {
                                Label("Choose day", systemImage: "calendar").frame(minHeight: WatchTheme.touch)
                            }
                        }.buttonStyle(.plain)
                    } else {
                        Text("Free session").wristFigure(WatchTheme.day)
                        Text("Set up your split on iPhone.").font(WatchTheme.note).foregroundStyle(WatchTheme.detail)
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
                    }.buttonStyle(WristButton()).wristPrimary()
                    WatchCheckIn {
                        NavigationLink {
                            List(CardioMode.allCases) { mode in
                                Button {
                                    busy = true
                                    Task {
                                        await model.cardio.start(mode: mode)
                                        busy = false
                                    }
                                } label: {
                                    Label(mode.displayName, systemImage: mode.symbol).font(WatchTheme.reading)
                                        .frame(minHeight: WatchTheme.touch)
                                }
                            }.navigationTitle("Cardio")
                        } label: {
                            Text("Cardio")
                        }.buttonStyle(WristButton(role: .secondary))
                    }
                }.padding(.horizontal, WatchTheme.inset).multilineTextAlignment(.center)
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
                Button("\(day.index + 1). \(day.title)") { choose(day); dismiss() }.frame(minHeight: WatchTheme.touch)
            }
            Button("Free session") { choose(nil); dismiss() }.frame(minHeight: WatchTheme.touch)
        }.navigationTitle("Choose day")
    }
}

private struct WatchPicker: View {
    @State private var search = ""
    @Environment(StrengthWorkoutController.self) private var strength
    @Environment(WatchAppModel.self) private var model

    var body: some View {
        let exercises = model.queries.allExercises()
        let groups = Dictionary(grouping: exercises, by: \.muscle)
        NavigationStack {
            List {
                if search.isEmpty {
                    ForEach(strength.plannedExercises) { exercise in row(exercise) }
                    if !strength.plannedExercises.isEmpty { WatchEnd() }
                    Section("By muscle") {
                        ForEach(MuscleGroup.allCases.filter { groups[$0] != nil }) { muscle in
                            NavigationLink(muscle.displayName) {
                                List(groups[muscle] ?? []) { row($0) }
                                    .navigationTitle(muscle.displayName)
                            }.frame(minHeight: WatchTheme.touch)
                        }
                    }
                    if strength.plannedExercises.isEmpty { WatchEnd() }
                } else {
                    let matches = exercises.filter {
                        $0.name.localizedStandardContains(search) || $0.muscle.displayName.localizedStandardContains(search)
                    }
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
            WristExercise(name: exercise.name, complete: strength.completedExerciseIDs.contains(exercise.id))
        }
    }
}

struct WatchEnd: View {
    @Environment(StrengthWorkoutController.self) private var strength
    @State private var confirm = false
    @State private var ending = false

    var body: some View {
        Button("End workout", role: .destructive) { confirm = true }
            .buttonStyle(WristButton(role: .destructive))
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
