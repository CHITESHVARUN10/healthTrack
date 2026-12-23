import SwiftData
import SwiftUI
import WatchTrackKit

struct SplitSetup: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var mode
    let existing: TrainingSplit?
    @State private var choosing = false

    var body: some View {
        NavigationStack {
            if let existing, !choosing {
                SplitEditor(kind: existing.kind, existing: existing, done: { dismiss() }, replace: { choosing = true })
            } else {
                LogPage {
                    if theme.id == .imprint {
                        ImprintTitle("Choose your split")
                        ImprintBloom(count: 8).frame(height: 162)
                        Text("Start with a rotation, then pick the exercises you want on your watch.").printHint()
                    } else {
                        Text("Choose your split").font(.largeTitle.weight(.heavy).width(.condensed))
                        Text("Start with a rotation, then pick the exercises you want on your watch.")
                    }
                    ForEach(SplitKind.allCases) { kind in
                        let days = SplitTemplates.days(for: kind)
                        NavigationLink {
                            SplitEditor(kind: kind, existing: nil, done: { dismiss() }, replace: nil)
                        } label: {
                            if theme.id == .imprint {
                                ImprintEntry(title: kind.displayName, note: kind == .custom ? "Begin with one empty day" :
                                             days.map(\.title).joined(separator: ", "), petals: max(6, days.count * 2))
                            } else {
                                AdaptiveRow {
                                    DayMark(count: days.count, index: 0).frame(width: 67, height: 36)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(kind.displayName).font(.headline)
                                        Text(kind == .custom ? "Begin with one empty day" : days.map(\.title).joined(separator: ", "))
                                            .font(.subheadline).foregroundStyle(.logSecondary)
                                    }
                                    Spacer()
                                }.frame(minHeight: 56)
                            }
                        }.buttonStyle(.plain)
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(existing == nil ? "Later" : "Back") {
                            if existing == nil { dismiss() } else { choosing = false }
                        }
                    }
                }
            }
        }
    }
}

private struct SplitEditor: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(PhoneAppModel.self) private var model
    @Environment(\.colorScheme) private var mode
    let kind: SplitKind
    let existing: TrainingSplit?
    let done: () -> Void
    let replace: (() -> Void)?
    @State private var days: [SplitDayDraft]
    @State private var cycles: Bool
    @State private var name: String
    @State private var editing = EditMode.inactive
    @State private var removal = RecentRemoval()
    @State private var confirmSave = false

    private var dropsTraining: Bool {
        guard let existing else { return false }
        return existing.days.contains { old in
            guard let draft = days.first(where: { $0.id == old.id }) else { return true }
            return !old.exerciseIDs.isEmpty && (draft.isRest || !Set(old.exerciseIDs).isSubset(of: draft.exerciseIDs))
        }
    }

    init(kind: SplitKind, existing: TrainingSplit?, done: @escaping () -> Void, replace: (() -> Void)?) {
        self.kind = kind
        self.existing = existing
        self.done = done
        self.replace = replace
        _days = State(initialValue: existing?.orderedDays.map {
            SplitDayDraft(id: $0.id, title: $0.title, muscles: $0.muscles, exerciseIDs: $0.exerciseIDs, isRest: $0.isRest)
        } ?? SplitTemplates.days(for: kind))
        _cycles = State(initialValue: existing?.cycles ?? true)
        _name = State(initialValue: existing?.name ?? (kind == .custom ? "My split" : kind.displayName))
    }

    var body: some View {
        List {
            Section {
                AdaptiveRow {
                    TextField("Split name", text: $name).font(.title2.bold().width(.condensed))
                    DayMark(count: days.count, index: 0).frame(width: 88, height: 45)
                }
                Toggle("Repeat this cycle", isOn: $cycles)
            }
            Section {
                ForEach($days) { $day in
                    let i = days.firstIndex { $0.id == day.id } ?? 0
                    NavigationLink {
                        DayEditor(day: $day)
                    } label: {
                        HStack(spacing: 16) {
                            Text("\(i + 1)").font(theme.figure(36)).foregroundStyle(theme.accent(mode))
                                .frame(minWidth: 26)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(day.title).font(.headline)
                                Text(day.isRest ? "Rest day" : "\(day.exerciseIDs.count) exercises")
                                    .font(.subheadline).foregroundStyle(.logSecondary)
                            }
                        }.padding(.vertical, 5)
                    }
                }.onMove { days.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { offsets in
                        let removed = offsets.map { ($0, days[$0]) }
                        days.remove(atOffsets: offsets)
                        removal.remember("Day removed") {
                            for (index, day) in removed { days.insert(day, at: min(index, days.count)) }
                        }
                    }
            } header: {
                HStack {
                    Text("Training order")
                    Spacer()
                    Button(editing.isEditing ? "Done" : "Reorder") { editing = editing.isEditing ? .inactive : .active }
                }.textCase(nil)
            } footer: {
                Text("Tap a day to edit its exercises. Swipe left to remove it.")
            }
            Section {
                Button("Add training day", systemImage: "plus") {
                    days.append(SplitDayDraft(title: "Day \(days.count + 1)", muscles: []))
                }
                Button("Add rest day", systemImage: "moon") {
                    days.append(SplitDayDraft(title: "Rest", muscles: [], isRest: true))
                }
                if let replace { Button("Choose another split", action: replace) }
            }
        }
        .imprintForm(theme)
        .environment(\.editMode, $editing)
        .safeAreaInset(edge: .bottom) { UndoNotice(removal: removal) }
        .confirmationDialog("Remove days or exercises from this split?", isPresented: $confirmSave, titleVisibility: .visible) {
            Button("Save changes", role: .destructive, action: save)
        } message: { Text("Past workouts will stay in History.") }
        .navigationTitle(existing == nil ? "Set up split" : "Edit split")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if existing != nil {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: done) }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { if dropsTraining { confirmSave = true } else { save() } }
                    .disabled(name.trimmed.isEmpty || !days.contains { !$0.isRest } || days.contains { $0.title.trimmed.isEmpty })
            }
        }
    }

    private func save() {
        let drafts = days.map {
            SplitDayDraft(id: $0.id, title: $0.title.trimmed, muscles: $0.isRest ? [] : $0.muscles,
                          exerciseIDs: $0.isRest ? [] : $0.exerciseIDs, isRest: $0.isRest)
        }
        if let existing {
            existing.name = name.trimmed
            existing.cycles = cycles
            let original = existing.days
            for old in original where !drafts.contains(where: { $0.id == old.id }) {
                model.container.mainContext.delete(old)
            }
            existing.days = drafts.enumerated().map { index, draft in
                let day = original.first { $0.id == draft.id } ??
                    SplitDay(id: draft.id, index: index, title: draft.title, muscles: [], exerciseIDs: [])
                day.title = draft.title
                day.index = index
                day.isRest = draft.isRest
                day.musclesRaw = draft.muscles.map(\.rawValue)
                day.exerciseIDs = draft.exerciseIDs
                return day
            }
            SyncEngine.shared.send(model.writer.commit(existing))
        } else {
            let (_, item) = model.writer.saveSplit(name: name.trimmed, kind: kind, cycles: cycles, days: drafts)
            SyncEngine.shared.send(item)
        }
        done()
    }
}

private struct DayEditor: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(PhoneAppModel.self) private var model
    @Binding var day: SplitDayDraft
    @State private var removal = RecentRemoval()
    @State private var picking = false

    var body: some View {
        Form {
            TextField("Day name", text: $day.title)
            Toggle("Rest day", isOn: $day.isRest)
            if !day.isRest {
                Section("Exercises") {
                    ForEach(day.exerciseIDs, id: \.self) { id in
                        Text(model.queries.exercise(id: id)?.name ?? id)
                    }
                    .onDelete { offsets in
                        let removed = offsets.map { ($0, day.exerciseIDs[$0]) }
                        day.exerciseIDs.remove(atOffsets: offsets)
                        removal.remember("Exercise removed") {
                            for (index, id) in removed where !day.exerciseIDs.contains(id) {
                                day.exerciseIDs.insert(id, at: min(index, day.exerciseIDs.count))
                            }
                        }
                    }
                    .onMove { day.exerciseIDs.move(fromOffsets: $0, toOffset: $1) }
                    Button("Add exercise", systemImage: "plus") { picking = true }
                }
                Section("Muscles") {
                    ForEach(MuscleGroup.allCases) { group in
                        Toggle(group.displayName, isOn: Binding(get: { day.muscles.contains(group) }, set: { on in
                            if on { day.muscles.append(group) } else { day.muscles.removeAll { $0 == group } }
                        }))
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { UndoNotice(removal: removal) }
        .imprintForm(theme)
        .navigationTitle("Edit day")
        .toolbar { EditButton() }
        .sheet(isPresented: $picking) {
            let groups = ExerciseCatalog.browseMuscles(title: day.title, configured: day.muscles,
                                                      planned: day.exerciseIDs.compactMap(model.queries.exercise(id:)))
            ExerciseChooser(excluded: day.exerciseIDs, dayMuscles: groups, dayLabel: "This day") { exercise in
                day.exerciseIDs.append(exercise.id)
                if !day.muscles.contains(exercise.muscle) { day.muscles.append(exercise.muscle) }
            }
        }
    }
}

struct ExerciseChooser: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Query private var custom: [CustomExercise]
    var excluded: [String] = []
    var dayMuscles: [MuscleGroup] = []
    var dayLabel = "Today"
    var allowCreation = true
    let choose: (ExerciseDefinition) -> Void
    @State private var search = ""
    @State private var showAll = false
    @State private var muscle: MuscleGroup?
    @State private var creating = false

    var body: some View {
        let focused = !dayMuscles.isEmpty && !showAll
        let groups = focused ? dayMuscles : muscle.map { [$0] } ?? MuscleGroup.allCases
        let exercises = (ExerciseCatalog.all + custom.map(\.definition)).filter {
            !excluded.contains($0.id) && groups.contains($0.muscle) &&
            (search.isEmpty || (theme.id == .imprint ? $0.matchesExerciseSearch(search) : $0.name.localizedCaseInsensitiveContains(search)))
        }
        NavigationStack {
            List {
                if !dayMuscles.isEmpty {
                    Picker("Show exercises", selection: $showAll) {
                        Text(dayLabel).tag(false)
                        Text("All exercises").tag(true)
                    }.pickerStyle(.segmented)
                    if focused {
                        Text(dayMuscles.map(\.displayName).formatted(.list(type: .and)))
                            .font(.subheadline).foregroundStyle(.logSecondary)
                    }
                }
                if !focused {
                    Picker("Muscle", selection: $muscle) {
                        Text("All muscles").tag(nil as MuscleGroup?)
                        ForEach(MuscleGroup.allCases) { group in Text(group.displayName).tag(Optional(group)) }
                    }
                }
                if allowCreation {
                    Button("Create exercise", systemImage: "plus") { creating = true }
                }
                ForEach(groups) { group in
                    let matches = exercises.filter { $0.muscle == group }
                    if !matches.isEmpty {
                        Section(group.displayName) {
                            ForEach(matches) { exercise in
                                Button(exercise.name) { choose(exercise); dismiss() }
                            }
                        }
                    }
                }
                if exercises.isEmpty {
                    if focused {
                        Text(search.isEmpty ? "All exercises for this day are already in the plan." : "No matches for this day.")
                        Button("Show all exercises") { showAll = true; muscle = nil }
                    } else {
                        Text("No matches. Try another muscle or name.")
                    }
                    if !search.isEmpty || (!focused && muscle != nil) {
                        Button("Clear filters") { search = ""; muscle = nil }
                    }
                }
            }
            .onChange(of: showAll) { muscle = nil }
            .searchable(text: $search, prompt: theme.id == .imprint ? "Lift, muscle or equipment" : "Exercise name")
            .imprintForm(theme)
            .navigationTitle("Choose exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .navigationDestination(isPresented: $creating) {
                CustomExerciseForm { exercise in choose(exercise); dismiss() }
            }
        }
    }
}

private struct CustomExerciseForm: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(PhoneAppModel.self) private var model
    let choose: (ExerciseDefinition) -> Void
    @State private var name = ""
    @State private var muscle = MuscleGroup.biceps
    @State private var equipment = Equipment.dumbbell
    @State private var pattern = MotionPattern.elbowHinge
    @State private var unilateral = false

    var body: some View {
        Form {
            TextField("Exercise name", text: $name)
            Picker("Muscle", selection: $muscle) {
                ForEach(MuscleGroup.allCases) { Text($0.displayName).tag($0) }
            }
            Picker("Equipment", selection: $equipment) {
                ForEach(Equipment.allCases, id: \.self) {
                    Text($0 == .ezBar ? "EZ bar" : $0.rawValue.capitalized).tag($0)
                }
            }
            Section {
                Picker("Wrist motion", selection: $pattern) {
                    Text("Curl or extension").tag(MotionPattern.elbowHinge)
                    Text("Raise or dumbbell fly").tag(MotionPattern.shoulderArc)
                    Text("Cable or machine fly").tag(MotionPattern.horizontalArc)
                    Text("Press, pulldown or bent-over row").tag(MotionPattern.linearPush)
                    Text("Seated row").tag(MotionPattern.horizontalPull)
                    Text("Squat or hinge").tag(MotionPattern.wholeBody)
                    Text("Stationary").tag(MotionPattern.stationary)
                }
                Toggle("One arm at a time", isOn: $unilateral)
            } footer: {
                Text("Choose stationary to enter reps by hand. The watch only counts movement on the arm wearing it.")
            }
        }
        .imprintForm(theme)
        .navigationTitle("Create exercise").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Save") {
                let exercise = ExerciseDefinition(id: "custom-\(UUID().uuidString)", name: name.trimmed, muscle: muscle,
                                                  equipment: equipment, pattern: pattern, unilateral: unilateral)
                SyncEngine.shared.send(model.writer.saveCustomExercise(exercise))
                choose(exercise)
            }.disabled(name.trimmed.isEmpty)
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
