import SwiftData
import SwiftUI
import WatchTrackKit

struct TodayView: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(PhoneAppModel.self) private var model
    @Environment(LiveWorkoutMirror.self) private var live
    @Environment(PhoneCardioTracker.self) private var cardio
    @Environment(\.colorScheme) private var mode
    @Environment(\.dynamicTypeSize) private var type
    @Query(filter: #Predicate<TrainingSplit> { $0.isActive }) private var splits: [TrainingSplit]
    @Query(sort: \WorkoutSession.startedAt, order: .reverse) private var sessions: [WorkoutSession]
    @Binding var setup: Bool
    @State private var selected: UUID?
    @State private var starting = false
    @State private var showCardio = false
    @State private var summary: WorkoutSession?
    @State private var cardioSummary: CardioSession?

    private var open: WorkoutSession? {
        sessions.first { !$0.isFinished && $0.source == .phone }
    }

    var body: some View {
        let split = splits.first
        let suggested = split.flatMap(model.queries.suggestedDay)
        let day = split?.days.first { $0.id == selected } ?? suggested
        Group {
            if live.isLive, let snapshot = live.snapshot {
                MirroredWorkout(snapshot: snapshot)
            } else if let open {
                ManualWorkout(session: open) { summary = $0 }
            } else if let record = cardioSummary {
                CardioDetail(record: record).toolbar { Button("Done") { cardioSummary = nil } }
            } else if cardio.startedAt != nil {
                PhoneCardioView(summary: $cardioSummary)
            } else {
                LogPage {
                    if let day, let split {
                        if theme.id == .forge {
                            DayHeading(title: day.title, index: day.index, count: split.days.count)
                            CyclePicker(split: split, day: day, selection: $selected)
                                .padding(.top, type.isAccessibilitySize ? 0 : -12)
                        } else {
                            VStack(alignment: .leading, spacing: 10) {
                                Menu {
                                    ForEach(split.orderedDays) { item in
                                        Button("Day \(item.index + 1)  \(item.title)") { selected = item.id }
                                    }
                                } label: {
                                    DayHeading(title: day.title, index: day.index, count: split.days.count)
                                }.buttonStyle(.plain).accessibilityHint("Choose another day")
                                TrainingWeek(sessions: sessions, split: split, today: suggested ?? day, selected: $selected)
                            }
                        }
                    } else {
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
                                    Task { await live.startOnWatch(); starting = false }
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
                    if theme.id != .forge, let day, !day.isRest,
                       let id = day.exerciseIDs.first, let exercise = model.queries.exercise(id: id) {
                        TrainingHighlight(exercise: exercise, sessions: sessions)
                    }
                    CheckInPrompt()
                    if let day, !day.isRest, !day.exerciseIDs.isEmpty {
                        plan(day)
                    }
                }
                .navigationTitle(Date.now.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                .navigationBarTitleDisplayMode(.inline)
                .sheet(isPresented: $showCardio) {
                    NavigationStack { CardioStart() }
                        .presentationDetents([.large])
                }
                #if DEBUG
                .onAppear { if Review.isOneOf("activities") { showCardio = true } }
                #endif
                .toolbar {
                    if let split {
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu("Choose day", systemImage: "calendar") {
                                ForEach(split.orderedDays) { day in
                                    Button("Day \(day.index + 1)  \(day.title)") { selected = day.id }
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
                                Text("\(Forge.number(best.unit.convert(best.weight, to: model.profile.unit))) \(model.profile.unit.rawValue) × \(best.reps)")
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
    @Environment(PhoneAppModel.self) private var model
    let ids: [String]
    let completed: [String]
    var mirrored = false
    let choose: (ExerciseDefinition) -> Void
    @State private var browsing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PageHeading("Choose exercise")
            ForEach(ids, id: \.self) { id in
                if let exercise = model.queries.exercise(id: id) {
                    Button { choose(exercise) } label: {
                        HStack {
                            Text(exercise.name).font(.headline)
                            Spacer()
                            Image(systemName: completed.contains(id) ? "checkmark.circle.fill" : "plus.circle")
                                .accessibilityLabel(completed.contains(id) ? "Completed" : "Select")
                        }.frame(minHeight: 46).contentShape(Rectangle())
                    }
                }
            }
            Button("Browse all exercises") { browsing = true }.buttonStyle(LiftButton(secondary: true))
        }
        .sheet(isPresented: $browsing) { ExerciseChooser(allowCreation: !mirrored, choose: choose) }
    }
}

struct ManualWorkout: View {
    @Environment(PhoneAppModel.self) private var model
    let session: WorkoutSession
    let completed: (WorkoutSession) -> Void
    @State private var exercise: ExerciseDefinition?
    @State private var rest: Date?
    @State private var confirm = false
    @State private var timerStart: Date?

    private var planned: [String] {
        guard let split = model.queries.activeSplit(), split.id == session.splitID else { return [] }
        return split.days.first { $0.index == session.splitDayIndex }?.exerciseIDs ?? []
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
                        HStack {
                            if context.date < rest {
                                RestClock(end: rest)
                                Spacer()
                                Button("Skip rest") { self.rest = nil }.buttonStyle(.bordered).controlSize(.large)
                            } else { Text("Ready for the next set").font(.headline) }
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
                    LabeledContent("Set \(set.order + 1)", value: "\(Forge.number(set.weight)) \(set.unit.rawValue) × \(set.reps)")
                }
            } else {
                let logged = session.orderedEntries.map(\.exerciseID)
                WorkoutChoices(ids: planned + logged.filter { !planned.contains($0) }, completed: logged) { exercise = $0 }
            }
            Button(session.entries.isEmpty ? "Discard workout" : "End workout", role: .destructive) { confirm = true }
                .buttonStyle(.bordered).controlSize(.large)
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
            previousSets: previous.map { ($0.unit.convert($0.weight, to: unit), $0.reps, $0.metrics?.grind) }, unit: unit)
        return SetEditor(unit: unit, weight: load ?? 0, reps: sets.last?.reps ?? previous.first?.reps ?? 10,
                         number: sets.count + 1, grind: nil) { weight, reps, effort in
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

private struct CyclePicker: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    let split: TrainingSplit
    let day: SplitDay
    @Binding var selection: UUID?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 16) {
                    ForEach(split.orderedDays) { item in
                        let active = item.id == day.id
                        Button { selection = item.id } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Day \(item.index + 1)").font(.caption.weight(.semibold))
                                Text(item.title).font(.subheadline.weight(active ? .bold : .medium))
                                    .lineLimit(2).fixedSize(horizontal: true, vertical: true)
                                Capsule().fill(active ? theme.accent(mode) : .clear).frame(height: 4)
                            }
                            .frame(minWidth: 74, minHeight: 52, alignment: .leading)
                            .foregroundStyle(active ? theme.accent(mode) : theme.ink(mode).opacity(0.76))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).id(item.id)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)
            .onChange(of: day.id, initial: true) { proxy.scrollTo(day.id, anchor: .center) }
            .sensoryFeedback(.selection, trigger: day.id)
        }
    }
}
