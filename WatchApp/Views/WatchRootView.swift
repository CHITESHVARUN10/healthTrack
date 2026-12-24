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
    @Environment(\.trainingTheme) private var theme
    @Environment(WatchAppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Query(filter: #Predicate<TrainingSplit> { $0.isActive }) private var splits: [TrainingSplit]
    /// Recent enough for this week's marks and the last time each day was trained; not the whole history.
    @Query private var sessions: [WorkoutSession]
    @Query private var runs: [CardioSession]
    @Binding var busy: Bool
    @State private var selection: UUID?
    @State private var free = false
    @State private var steps: Double?
    /// For a day picked here that isn't the suggested one: true = just today, false = rotation continues from it.
    @State private var oneOff: Bool?
    @State private var asking: UUID?

    init(busy: Binding<Bool>) {
        _busy = busy
        let today = Calendar.current.startOfDay(for: .now)
        let month = today.addingTimeInterval(-45 * 86_400), week = today.addingTimeInterval(-8 * 86_400)
        _sessions = Query(filter: #Predicate { $0.startedAt >= month }, sort: \WorkoutSession.startedAt, order: .reverse)
        _runs = Query(filter: #Predicate { $0.startedAt >= week }, sort: \CardioSession.startedAt, order: .reverse)
    }

    var body: some View {
        let split = splits.first
        let suggested = split.flatMap(model.queries.suggestedDay)
        let planned = split.flatMap { model.queries.rotationDay(for: $0) }
        let day = free ? nil : split?.days.first { $0.id == selection } ?? suggested
        let swapNote: String? = {
            guard let day, let planned, day.id != planned.id else { return nil }
            if selection != nil, let oneOff { return oneOff ? "Just today, not \(planned.title)" : "Rotation moves to \(day.title)" }
            if selection == nil, let split, let swap = split.plan.swap(on: .now), swap.dayID == day.id {
                return swap.justOnce ? "Swapped on iPhone, not \(planned.title)" : "Swapped on iPhone"
            }
            return nil
        }()
        let last = sessions.first {
            $0.isFinished && !$0.entries.isEmpty && day != nil && day?.split?.day(for: $0)?.id == day?.id
        }
        let lifts = (day?.exerciseIDs ?? []).compactMap { model.queries.exercise(id: $0) }
        let names = lifts.map(\.name)
        let previous = theme.id == .imprint ? lifts.map { lift -> TodayPlan.Previous? in
            let sets = model.queries.previousSets(exerciseID: lift.id, finishedOnly: true)
            let unit = model.profile.unit
            guard let set = sets.max(by: { $0.unit.convert($0.weight, to: unit) < $1.unit.convert($1.weight, to: unit) }) else { return nil }
            let weight = WorkoutFormat.number(set.unit.convert(set.weight, to: unit))
            return TodayPlan.Previous(reps: set.reps, times: set.metrics?.repDurations ?? [],
                                      detail: "\(sets.count) \(sets.count == 1 ? "set" : "sets") · \(weight) \(unit.rawValue)")
        } : []
        let data = TodayPlan(title: day?.title, index: day.flatMap { d in split?.position(of: d) }, days: split?.days.count ?? 0,
                             isRest: day?.isRest ?? false, exercises: names, previous: previous,
                             previousSets: last?.entries.reduce(0) { $0 + $1.sets.count },
                             steps: steps.map(Int.init), week: week, swapNote: swapNote,
                             doneToday: selection == nil && !free ? model.queries.finishedToday(split: split)?.dayTitle : nil)
        Dashboard(plan: data) { first in
            if let day, day.isRest {
                let writer = SessionWriter(context: model.container.mainContext)
                let session = writer.startSession(dayTitle: day.title, splitID: split?.id, dayIndex: day.index, dayID: day.id,
                                                  oneOff: oneOff ?? split.map { model.queries.isOneOff(day, in: $0) } ?? false,
                                                  source: .watch)
                writer.finish(session)
                SyncEngine.shared.send(writer.commit(session))
                selection = nil
                Haptics.saved()
            } else {
                busy = true
                Task {
                    await model.strength.start(day: day, split: day == nil ? nil : split, oneOff: selection == nil ? nil : oneOff)
                    if let first, lifts.indices.contains(first), model.strength.phase == .choosingExercise {
                        model.strength.selectExercise(lifts[first])
                    }
                    busy = false
                }
            }
        } days: {
            if let split {
                let order = split.rotationDays()
                DayBrowser(items: order.map { ($0.title, $0.isRest ? "Rest" : "\($0.exerciseIDs.count) exercises") },
                           current: order.firstIndex { $0.id == day?.id }) { chosen in
                    let id = chosen.map { order[$0].id }
                    free = chosen == nil
                    oneOff = nil
                    if let id, id != suggested?.id, let planned, id != planned.id {
                        asking = id
                    } else {
                        selection = id == suggested?.id ? nil : id
                    }
                }
            }
        } cardio: {
            CardioBrowser { mode in
                busy = true
                Task { await model.cardio.start(mode: mode); busy = false }
            }
        }
        .confirmationDialog("Change today's day?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                            titleVisibility: .visible) {
            Button("Just today") { selection = asking; oneOff = true; asking = nil }
            Button("Continue rotation from here") { selection = asking; oneOff = false; asking = nil }
        } message: {
            if let planned { Text("The plan says \(planned.title). Just today keeps the rotation where it is.") }
        }
        .task(id: phase) {
            if phase == .active {
                steps = await HealthService.shared.steps(from: Calendar.current.startOfDay(for: .now), to: .now)
            }
        }
    }

    private var week: [Bool] {
        let cal = Calendar.current
        guard let start = cal.dateInterval(of: .weekOfYear, for: .now)?.start else { return [] }
        let lifts = sessions.prefix { $0.startedAt >= start }.filter { $0.isFinished && !$0.entries.isEmpty }.map(\.startedAt)
        let cardio = runs.prefix { $0.startedAt >= start }.filter { $0.endedAt != nil }.map(\.startedAt)
        let trained = Set((lifts + cardio).map { cal.startOfDay(for: $0) })
        return (0..<7).map { cal.date(byAdding: .day, value: $0, to: start).map(trained.contains) ?? false }
    }
}

struct TodayPlan {
    struct Previous {
        let reps: Int
        let times: [Double]
        let detail: String
    }
    var title: String?
    var index: Int?
    var days = 0
    var isRest = false
    var exercises: [String] = []
    var previous: [Previous?] = []
    var previousSets: Int?
    var steps: Int?
    var week: [Bool]
    /// Shown instead of "Day 2 of 3" when today's day was swapped.
    var swapNote: String?
    /// Title of the workout already finished today; the plan is then the next one.
    var doneToday: String?
}

struct Dashboard<Days: View, Cardio: View>: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    let plan: TodayPlan
    let start: (Int?) -> Void
    @ViewBuilder let days: () -> Days
    @ViewBuilder let cardio: () -> Cardio
    @State private var choosing = false
    @State private var running = false

    var body: some View {
        NavigationStack {
            Group {
                if theme.id == .imprint {
                    WristPlan(plan: plan, start: start, choosing: $choosing, running: $running)
                } else {
                    WatchColumn {
                        VStack(spacing: W.gap) {
                            ZStack {
                                TrailScene(progress: Double((plan.index ?? 0) + 1) / Double(max(1, plan.days)), camp: plan.isRest)
                                    .overlay(LinearGradient(colors: [.black.opacity(0.65), .clear],
                                                            startPoint: .leading, endPoint: .trailing))
                                    .clipShape(PixelKey())
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(plan.doneToday.map { "\($0) done. Next up" } ?? plan.swapNote ?? plan.index.map { "Day \($0 + 1) of \(plan.days)" } ?? "Today").glance(W.note)
                                        .foregroundStyle(theme.action)
                                    Text(plan.title ?? "Strength").fitLine(theme.heading(36))
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                    .shadow(color: .black, radius: 2, y: 1).padding(.horizontal, W.gap)
                            }.frame(height: 86)
                            Button { start(nil) } label: {
                                ActionLine(title: plan.isRest ? "Mark rest day" : "Start workout",
                                           symbol: plan.isRest ? "checkmark" : "play.fill")
                            }.buttonStyle(.plain).handGestureShortcut(.primaryAction)
                        }
                        VStack(alignment: .leading, spacing: W.tight) {
                            if let first = plan.exercises.first {
                                Text(plan.exercises.count == 1 ? first : "\(first) +\(plan.exercises.count - 1)")
                                    .glance().accessibilityLabel(plan.exercises.joined(separator: ", "))
                            } else if plan.isRest {
                                Text("Rest day").font(W.reading)
                            } else {
                                Text("Pick lifts as you go").glance(W.reading)
                            }
                            if let sets = plan.previousSets {
                                Text("\(sets) sets last time").glance(W.note).foregroundStyle(W.detail)
                            }
                        }
                        HStack(alignment: .bottom, spacing: W.space) {
                            VStack(alignment: .leading, spacing: W.tight) {
                                Text("This week").fitLine(W.note).foregroundStyle(W.detail)
                                ScaleTrack(mode: .week, values: plan.week).frame(height: W.trace)
                            }.accessibilityElement(children: .ignore)
                                .accessibilityLabel("\(plan.week.filter { $0 }.count) days trained this week")
                            VStack(alignment: .leading, spacing: W.flush) {
                                Text("Steps").glance(W.note).foregroundStyle(W.detail)
                                Text(plan.steps?.formatted() ?? "–").fitLine(W.title).monospacedDigit()
                            }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
                        }.padding(.vertical, type.isAccessibilitySize ? W.flush : W.gap)
                        if !plan.exercises.isEmpty {
                            Text("Planned exercises").font(W.title).foregroundStyle(theme.action).padding(.top, W.badge)
                            ForEach(plan.exercises.indices, id: \.self) { i in
                                Text(plan.exercises[i]).font(W.reading).padding(.vertical, W.gap)
                            }
                        }
                    }
                    .toolbar {
                        if plan.days > 0 {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("Days") { choosing = true }.tint(W.surface).accessibilityLabel("Change day")
                            }
                        }
                        ToolbarItem(placement: plan.days > 0 ? .topBarTrailing : .topBarLeading) {
                            Button("Cardio") { running = true }.tint(W.surface)
                        }
                    }
                }
            }
            .navigationDestination(isPresented: $choosing, destination: days)
            .navigationDestination(isPresented: $running, destination: cardio)
        }
    }
}

struct DayBrowser: View {
    @Environment(\.dismiss) private var dismiss
    let items: [(String, String)]
    let current: Int?
    let choose: (Int?) -> Void
    var body: some View {
        WatchColumn {
            ForEach(items.indices, id: \.self) { i in
                Button { choose(i); dismiss() } label: {
                    IndexRow(title: items[i].0, detail: items[i].1, number: i + 1, selected: i == current)
                }
            }
            Button { choose(nil); dismiss() } label: {
                IndexRow(title: "Free session", symbol: "plus", selected: current == nil)
            }
        }.navigationTitle("Change day")
    }
}

struct CardioBrowser: View {
    var modes = CardioMode.allCases
    let start: (CardioMode) -> Void

    var body: some View {
        WatchColumn {
            ForEach(modes) { mode in
                Button { start(mode) } label: {
                    IndexRow(title: mode.displayName, detail: mode.isIndoor ? "Stride estimate" :
                                mode == .sprintIntervals ? "Auto intervals" : "GPS", symbol: mode.symbol)
                }
            }
        }.navigationTitle("Cardio")
    }
}

private struct WatchPicker: View {
    @Environment(StrengthWorkoutController.self) private var strength
    @Environment(WatchAppModel.self) private var model

    var body: some View {
        ExerciseBrowser(title: strength.dayTitle, plan: strength.plannedExercises, dayMuscles: strength.dayMuscles,
                        all: model.queries.allExercises(), completed: strength.completedExerciseIDs,
                        select: strength.selectExercise, end: strength.endWorkout)
    }
}

struct ExerciseBrowser: View {
    @Environment(\.trainingTheme) private var theme
    let title: String
    let plan: [ExerciseDefinition]
    let dayMuscles: [MuscleGroup]
    let all: [ExerciseDefinition]
    let completed: [String]
    let select: (ExerciseDefinition) -> Void
    let end: () async -> Void
    @State var search = ""
    @State var muscles = false
    @State var browsing = false
    @State private var ending = false

    var body: some View {
        let query = theme.id == .imprint ? search.trimmingCharacters(in: .whitespacesAndNewlines) : search
        NavigationStack {
            WatchColumn {
                if query.isEmpty {
                    rows(plan)
                    if dayMuscles.isEmpty {
                        allMuscles
                    } else {
                        Button { browsing = true } label: {
                            IndexRow(title: "Browse exercises", symbol: "magnifyingglass", navigates: true)
                        }
                    }
                } else {
                    let matches = all.filter {
                        theme.id == .imprint ? $0.matchesExerciseSearch(query) :
                            $0.name.localizedStandardContains(search) || $0.muscle.displayName.localizedStandardContains(search)
                    }
                    if matches.isEmpty {
                        if theme.id == .imprint {
                            Text("No matches").font(W.title)
                            Text("Try a lift, muscle or equipment.").font(W.note).foregroundStyle(Wrist.secondary)
                        } else {
                            Text("No matches. Try a lift or muscle name.").font(W.reading)
                        }
                    }
                    rows(matches)
                }
                if query.isEmpty {
                    Button { ending = true } label: {
                        ActionLine(title: "End workout", symbol: "stop.fill", destructive: true)
                    }
                } else {
                    if theme.id == .imprint {
                        Button { search = "" } label: { WristKey(title: "Clear search") }
                    } else {
                        Button("Clear search") { search = "" }.frame(minHeight: W.touch)
                    }
                }
            }
            .navigationTitle(title)
            .searchable(text: $search, prompt: "Find a lift")
            .confirmationDialog("End workout?", isPresented: $ending, titleVisibility: .visible) {
                Button("End workout", role: .destructive) { Task { await end() } }
            }
            .navigationDestination(isPresented: $browsing) {
                let groups = Dictionary(grouping: all, by: \.muscle)
                WatchColumn {
                    allMuscles
                    ForEach(dayMuscles) { muscle in
                        if let options = groups[muscle] {
                            Text(muscle.displayName).font(W.title).foregroundStyle(theme.action)
                                .padding(.top, W.gap).accessibilityAddTraits(.isHeader)
                            rows(options)
                        }
                    }
                }.navigationTitle(title)
            }
            .navigationDestination(isPresented: $muscles) {
                let groups = Dictionary(grouping: all, by: \.muscle)
                WatchColumn {
                    ForEach(MuscleGroup.allCases) { muscle in
                        if let options = groups[muscle] {
                            NavigationLink {
                                WatchColumn { rows(options) }.navigationTitle(muscle.displayName)
                            } label: {
                                IndexRow(title: muscle.displayName, detail: "\(options.count) exercises", tally: options.count)
                            }
                        }
                    }
                }.navigationTitle("By muscle")
            }
        }
    }

    private var allMuscles: some View {
        Button { muscles = true } label: {
            IndexRow(title: dayMuscles.isEmpty ? "By muscle" : "All muscles",
                     symbol: dayMuscles.isEmpty ? "figure.strengthtraining.traditional" : nil, navigates: true)
        }
    }

    private func rows(_ exercises: [ExerciseDefinition]) -> some View {
        ForEach(exercises) { exercise in
            Button { select(exercise) } label: {
                IndexRow(title: exercise.name, detail: exercise.pattern.isTrackable ? nil : "Manual reps",
                         symbol: "dumbbell.fill", completed: completed.contains(exercise.id), isExercise: true)
            }
        }
    }
}
