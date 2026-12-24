import SwiftData
import SwiftUI
import WatchTrackKit

struct TodayView: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(PhoneAppModel.self) private var model
    @Environment(LiveWorkoutMirror.self) private var live
    @Environment(PhoneCardioTracker.self) private var cardio
    @Environment(\.colorScheme) private var mode
    @Query(filter: #Predicate<TrainingSplit> { $0.isActive }) private var splits: [TrainingSplit]
    /// The last 60 days: this week's strip, the last month's highlight and anything still open. Loading every workout
    /// ever made this screen slower with each one.
    @Query private var sessions: [WorkoutSession]
    @Binding var setup: Bool
    @Environment(\.dynamicTypeSize) private var type
    @State private var selected: UUID?
    @State private var choice: String?
    @State private var starting = false
    @State private var showCardio = false
    @State private var summary: WorkoutSession?
    @State private var cardioSummary: CardioSession?
    /// Changes at midnight and on return to the app, so "done today" doesn't linger into the next day.
    @State private var today = Calendar.current.startOfDay(for: .now)
    @Environment(\.scenePhase) private var phase

    init(setup: Binding<Bool>) {
        _setup = setup
        let cutoff = Calendar.current.startOfDay(for: .now.addingTimeInterval(-60 * 86_400))
        _sessions = Query(filter: #Predicate { $0.startedAt >= cutoff }, sort: \WorkoutSession.startedAt, order: .reverse)
    }

    private var open: WorkoutSession? {
        sessions.first { !$0.isFinished && $0.source == .phone }
    }

    var body: some View {
        let split = splits.first
        let suggested = split.flatMap(model.queries.suggestedDay)
        let day = split?.days.first { $0.id == selected } ?? suggested
        let done = selected == nil ? model.queries.finishedToday(split: split, now: max(today, .now)) : nil
        Group {
            if live.isLive, let snapshot = live.snapshot {
                MirroredWorkout(snapshot: snapshot)
            } else if let open {
                ManualWorkout(session: open, initialID: theme.id == .imprint ? choice : nil) { summary = $0 }
            } else if let record = cardioSummary {
                CardioDetail(record: record).toolbar { Button("Done") { cardioSummary = nil } }
            } else if cardio.startedAt != nil {
                PhoneCardioView(summary: $cardioSummary)
            } else {
                LogPage {
                    if let done {
                        DoneToday(session: done, next: suggested) { showCardio = true } trainNext: { selected = suggested?.id }
                        if let split {
                            TrainingWeek(sessions: sessions, split: split, today: suggested, selected: $selected)
                            RotationStrip(split: split, done: true)
                        }
                        CheckInPrompt()
                    } else if theme.id == .imprint, let day, let split, !day.isRest, !day.exerciseIDs.isEmpty {
                        let lifts = day.exerciseIDs.compactMap { id -> PlannedLift? in
                            guard let exercise = model.queries.exercise(id: id) else { return nil }
                            return PlannedLift(exercise: exercise, sets: model.queries.previousSets(exerciseID: id, finishedOnly: true))
                        }
                        let first = lifts.first { $0.id == choice }?.exercise ?? lifts.first?.exercise
                        ImprintPlan(day: day, lifts: lifts, unit: model.profile.unit, choice: $choice) {
                            AdaptiveRow {
                                if day.id == suggested?.id {
                                    Button(starting ? "Opening watch…" : "Start on Watch", systemImage: "applewatch") {
                                        starting = true
                                        Task { await live.startOnWatch(firstLift: first?.id, day: day, split: split); starting = false }
                                    }.buttonStyle(LiftButton()).disabled(starting)
                                } else {
                                    Text("Choose this day on your watch to start it there.").printHint()
                                }
                                if type.isAccessibilitySize {
                                    cardioButton
                                } else {
                                    Button { showCardio = true } label: {
                                        Image(systemName: "figure.run").font(.title2).frame(width: 58, height: 58)
                                            .background(Color.printTile, in: Circle())
                                    }.accessibilityLabel("Cardio")
                                }
                            }
                            Button("Log on iPhone", systemImage: "iphone") {
                                _ = model.startPhoneSession(day)
                                selected = nil
                            }.buttonStyle(LiftButton(secondary: true))
                        }
                        RotationStrip(split: split)
                        TrainingWeek(sessions: sessions, split: split, today: suggested ?? day, selected: $selected)
                        CheckInPrompt()
                    } else {
                        if let day, let split {
                            VStack(alignment: .leading, spacing: 10) {
                                Menu {
                                    ForEach(Array(split.rotationDays().enumerated()), id: \.element.id) { place, item in
                                        Button("Day \(place + 1)  \(item.title)") { selected = item.id }
                                    }
                                } label: {
                                    DayHeading(title: day.title, index: split.position(of: day) ?? 0, count: split.days.count)
                                }.buttonStyle(.plain).accessibilityHint("Choose another day")
                                TrainingWeek(sessions: sessions, split: split, today: suggested ?? day, selected: $selected)
                                RotationStrip(split: split)
                            }
                        } else {
                            if theme.id == .switchback {
                                TrailScene(progress: 0).frame(height: 190).clipShape(PixelKey())
                            } else if theme.id == .imprint {
                                ImprintBloom(count: 8).frame(height: 190)
                            }
                            Text(split == nil ? "Free session" : "Split complete")
                                .font(.largeTitle.weight(.heavy).width(.condensed))
                            Button(split == nil ? "Set up split" : "Edit split") { setup = true }
                        }
                        VStack(spacing: 10) {
                            if day?.isRest == true {
                                Button("Mark rest day") {
                                    model.finishPhoneSession(model.startPhoneSession(day))
                                    selected = nil
                                }.buttonStyle(LiftButton())
                            } else {
                                if day?.id == suggested?.id {
                                    Button(starting ? "Opening watch…" : "Start on watch", systemImage: "applewatch") {
                                        starting = true
                                        Task { await live.startOnWatch(day: day, split: split); starting = false }
                                    }.buttonStyle(LiftButton()).disabled(starting)
                                } else {
                                    Text("To start this day on your watch, use Choose day there.")
                                        .font(.footnote).foregroundStyle(.logSecondary)
                                }
                                AdaptiveRow {
                                    Button("Log on iPhone", systemImage: "iphone") {
                                        _ = model.startPhoneSession(day)
                                        selected = nil
                                    }.buttonStyle(LiftButton(secondary: true))
                                    cardioButton
                                }
                            }
                        }
                        if day?.isRest == true { cardioButton }
                        if let day, !day.isRest,
                           let id = day.exerciseIDs.first, let exercise = model.queries.exercise(id: id) {
                            TrainingHighlight(exercise: exercise)
                        }
                        CheckInPrompt()
                        if let day, !day.isRest, !day.exerciseIDs.isEmpty {
                            plan(day)
                        }
                    }
                }
                .onChange(of: selected) { choice = nil }
                .onChange(of: phase) { noticeDay() }
                .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in noticeDay() }
                .navigationTitle(theme.id == .imprint ? "" : Date.now.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                .navigationBarTitleDisplayMode(.inline)
                .sheet(isPresented: $showCardio) {
                    NavigationStack { CardioStart() }
                        .presentationDetents([.large])
                }
                #if DEBUG
                .onAppear { if Review.isOneOf("activities") { showCardio = true } }
                #endif
                .toolbar {
                    if theme.id == .imprint {
                        ToolbarItem(placement: .topBarLeading) {
                            HStack(spacing: 6) {
                                ImprintBloom(count: 8).frame(width: 32, height: 32)
                                Text("WatchTrack").font(.imprint(22, .heavy)).tracking(-1.15)
                            }.foregroundStyle(Color.printText).fixedSize()
                        }.sharedBackgroundVisibility(.hidden)
                    }
                    if let split {
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu("Choose day", systemImage: theme.id == .imprint ? "chevron.down" : "calendar") {
                                ForEach(Array(split.rotationDays().enumerated()), id: \.element.id) { place, day in
                                    Button("Day \(place + 1)  \(day.title)") { selected = day.id }
                                }
                                Button("Free session on iPhone") { _ = model.startPhoneSession(nil) }
                                Button("Edit split") { setup = true }
                            }
                        }
                    }
                }
            }
        }
        .sheet(item: $summary) { session in
            NavigationStack {
                SessionDetail(session: session)
                    .toolbar { Button("Done") { summary = nil } }
            }
        }
    }

    private func noticeDay() {
        let now = Calendar.current.startOfDay(for: .now)
        guard now != today else { return }
        today = now
        selected = nil
    }

    private var cardioButton: some View {
        Button("Cardio", systemImage: "figure.run") { showCardio = true }.buttonStyle(LiftButton(secondary: true))
    }

    private func plan(_ day: SplitDay) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            AdaptiveRow {
                PageHeading("Exercises")
                Spacer()
                Text("Last top set").font(.subheadline).foregroundStyle(.logSecondary)
            }.padding(.bottom, 8)
            ForEach(day.exerciseIDs, id: \.self) { id in
                if let exercise = model.queries.exercise(id: id) {
                    let previous = model.queries.previousSets(exerciseID: id)
                    let best = previous.max { $0.unit.convert($0.weight, to: .kg) < $1.unit.convert($1.weight, to: .kg) }
                    NavigationLink {
                        ExerciseDetail(exercise: exercise)
                    } label: {
                        AdaptiveRow {
                            Text(exercise.name).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                            Spacer()
                            if let best {
                                Text("\(WorkoutFormat.number(best.unit.convert(best.weight, to: model.profile.unit))) \(model.profile.unit.rawValue) × \(best.reps)")
                                    .font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(theme.accent(mode))
                                    .fixedSize()
                            }
                        }.frame(minHeight: 46).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

struct WorkoutChoices: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(PhoneAppModel.self) private var model
    let ids: [String]
    let completed: [String]
    var dayMuscles: [MuscleGroup]
    var mirrored = false
    let choose: (ExerciseDefinition) -> Void
    @State private var browsing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if theme.id == .imprint { ImprintTitle("Choose exercise") }
            else { PageHeading("Choose exercise") }
            ForEach(ids, id: \.self) { id in
                if let exercise = model.queries.exercise(id: id) {
                    Button { choose(exercise) } label: {
                        if theme.id == .imprint {
                            ImprintEntry(title: exercise.name, value: completed.contains(id) ? "Completed" : "", petals: 8)
                        } else {
                            HStack {
                                Text(exercise.name).font(.headline)
                                Spacer()
                                Image(systemName: completed.contains(id) ? "checkmark.circle.fill" : "plus.circle")
                                    .accessibilityLabel(completed.contains(id) ? "Completed" : "Select")
                            }.frame(minHeight: 46).contentShape(Rectangle())
                        }
                    }
                    if theme.id == .imprint { ImprintRule() }
                }
            }
            Button(dayMuscles.isEmpty ? "Browse all exercises" : "Browse exercises") { browsing = true }.buttonStyle(LiftButton(secondary: true))
        }
        .sheet(isPresented: $browsing) {
            ExerciseChooser(dayMuscles: dayMuscles, allowCreation: !mirrored, choose: choose)
        }
    }
}

struct ManualWorkout: View {
    @Environment(PhoneAppModel.self) private var model
    let session: WorkoutSession
    var initialID: String?
    let completed: (WorkoutSession) -> Void
    @State private var exercise: ExerciseDefinition?
    @State private var rest: Date?
    @State private var confirm = false
    @State private var timerStart: Date?
    @State private var appliedInitialLift = false

    private var plannedDay: SplitDay? {
        model.queries.activeSplit()?.day(for: session)
    }

    var body: some View {
        LogPage {
            AdaptiveRow {
                Text(session.dayTitle).font(.headline)
                Spacer()
                Text(session.startedAt, style: .timer).monospacedDigit().multilineTextAlignment(.trailing)
            }
            if let exercise {
                let sets = session.entries.first { $0.exerciseID == exercise.id }?.orderedSets ?? []
                PageHeading(exercise.name)
                FreshRecords(subjectID: exercise.id)
                if let rest {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        if context.date < rest {
                            RecoveryScene(end: rest, reps: sets.last?.reps ?? 0)
                            Button("Skip rest") { self.rest = nil }.buttonStyle(LiftButton(secondary: true))
                        } else {
                            Text("Ready for the next set").font(.headline)
                        }
                    }
                }
                if let timerStart {
                    AdaptiveRow { Text("Set \(sets.count + 1)"); Spacer(); Text(timerStart, style: .timer).multilineTextAlignment(.trailing) }
                } else {
                    Button("Start set timer", systemImage: "stopwatch") { timerStart = .now; rest = nil }.buttonStyle(.bordered).controlSize(.large)
                }
                editor(for: exercise, sets: sets).id("\(exercise.id)-\(sets.count)")
                Button("Finish exercise") { self.exercise = nil; rest = nil; timerStart = nil }
                    .buttonStyle(LiftButton(secondary: true))
                ForEach(sets) { set in
                    LabeledContent("Set \(set.order + 1)", value: "\(WorkoutFormat.number(set.weight)) \(set.unit.rawValue) × \(set.reps)")
                }
            } else {
                let logged = session.orderedEntries.map(\.exerciseID)
                let day = plannedDay
                let planned = day?.exerciseIDs ?? []
                let groups = day.map {
                    ExerciseCatalog.browseMuscles(title: $0.title, configured: $0.muscles,
                                                  planned: planned.compactMap(model.queries.exercise(id:)))
                } ?? []
                WorkoutChoices(ids: planned + logged.filter { !planned.contains($0) }, completed: logged,
                               dayMuscles: groups) { exercise = $0 }
            }
            Button(session.entries.isEmpty ? "Discard workout" : "End workout", role: .destructive) { confirm = true }
                .buttonStyle(.bordered).controlSize(.large)
        }
        .onAppear {
            if !appliedInitialLift, let initialID, plannedDay?.exerciseIDs.contains(initialID) == true {
                appliedInitialLift = true
                exercise = model.queries.exercise(id: initialID)
            }
        }
        .navigationTitle("Log on iPhone").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(session.entries.isEmpty ? "Discard this workout?" : "End workout?", isPresented: $confirm, titleVisibility: .visible) {
            if session.entries.isEmpty {
                Button("Discard workout", role: .destructive) { SyncEngine.shared.send(model.writer.delete(session)) }
            } else {
                Button("End workout") { model.finishPhoneSession(session); completed(session) }
            }
        } message: { Text("Only saved sets will appear in History.") }
    }

    private func editor(for exercise: ExerciseDefinition, sets: [SetLog]) -> some View {
        let unit = model.profile.unit
        let previous = model.queries.previousSets(exerciseID: exercise.id, excluding: session.id)
        let load = LoadAdvisor.suggestedWeight(
            currentSets: sets.map { ($0.unit.convert($0.weight, to: unit), $0.reps, $0.metrics?.grind) },
            previousSets: previous.map { ($0.unit.convert($0.weight, to: unit), $0.reps, $0.metrics?.grind) }, unit: unit,
            step: exercise.weightStep(in: unit))
        return SetEditor(unit: unit, step: exercise.weightStep(in: unit), weight: load ?? 0, reps: sets.last?.reps ?? previous.first?.reps ?? 10,
                         number: sets.count + 1, grind: nil, target: sets.last?.reps) { weight, reps, effort in
            let now = Date.now
            let entry = model.writer.entry(for: exercise, in: session)
            let set = model.writer.addSet(to: entry, startedAt: timerStart ?? now, endedAt: now, reps: reps, detectedReps: nil,
                                          weight: weight, unit: unit, feltEffort: effort, endReason: timerStart == nil ? .loggedOnly : .manual)
            SyncEngine.shared.send(model.writer.commit(session))
            model.checkRecords(for: set, in: entry, session: session)
            rest = now.addingTimeInterval(Double(model.profile.defaultRestSeconds))
            timerStart = nil
        }
    }
}
