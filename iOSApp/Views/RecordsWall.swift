import SwiftData
import SwiftUI
import WatchTrackKit

private extension PersonalRecord {
    func label(_ amount: Double, in unit: WeightUnit) -> String {
        switch kind {
        case .fastestPace: return "\(WorkoutFormat.time(amount)) /km"
        case .longestDistance: return "\(WorkoutFormat.number(amount / 1000)) km"
        case .topSprintSpeed: return "\(WorkoutFormat.number(amount * 3.6, digits: 1)) km/h"
        case .mostReps: return "\(Int(amount)) reps"
        case .manual where subjectID.hasPrefix("cardio-"): return "\(WorkoutFormat.number(amount / 1000)) km"
        default: return "\(WorkoutFormat.number(WeightUnit.kg.convert(amount, to: unit))) \(unit.rawValue)"
        }
    }
}

struct RecordNotice: View {
    @Environment(\.trainingTheme) private var theme
    let kinds: [RecordKind]
    var body: some View {
        if !kinds.isEmpty {
            HStack(spacing: 12) {
                Image(systemName: "trophy.fill").font(.title2).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(kinds.count == 1 ? "New personal record" : "\(kinds.count) personal records").font(.headline)
                    Text(kinds.map(\.displayName).joined(separator: ", ")).font(.subheadline)
                }
                Spacer()
            }
            .padding(14).foregroundStyle(TrainingTheme.midnight)
            .background(theme.plate, in: RoundedRectangle(cornerRadius: 14))
            .accessibilityElement(children: .combine)
        }
    }
}

struct FreshRecords: View {
    let subjectID: String
    @Environment(PhoneAppModel.self) private var model
    var body: some View {
        let records = model.freshRecords.filter { $0.subjectID == subjectID }
        let ids = records.map(\.id)
        if !ids.isEmpty {
            RecordNotice(kinds: records.map(\.kind))
                .task(id: ids) {
                    do { try await Task.sleep(for: .seconds(7)) } catch { return }
                    if model.freshRecords.map(\.id) == ids { model.freshRecords = [] }
                }
                .onDisappear { if model.freshRecords.map(\.id) == ids { model.freshRecords = [] } }
        }
    }
}

struct RecordsWall: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(PhoneAppModel.self) private var model
    @State private var manual = false
    @State private var filter = ""
    @State private var showingCardio = false
    @State private var reviewed = false
    @State private var best = Memo<[PersonalRecord]>()

    var body: some View {
        let subjects = best.value(for: [model.revision, showingCardio ? 1 : 0]) { model.records.headlines(cardio: showingCardio) }
            .filter { filter.isEmpty || $0.subjectName.localizedCaseInsensitiveContains(filter) }
        LogPage {
            if theme.id == .imprint {
                ImprintTitle("Records")
                ImprintTabs(names: ["Lifting", "Cardio"], selection: Binding(get: { showingCardio ? 1 : 0 },
                                                                            set: { showingCardio = $0 == 1 }))
                if let hero = subjects.max(by: { $0.achievedAt < $1.achievedAt }) {
                    NavigationLink { SubjectRecords(id: hero.subjectID, name: hero.subjectName) } label: {
                        VStack(spacing: 3) {
                            RecordPrint(row: hero, size: 166)
                            Text(hero.subjectName).font(.imprint(21, .bold)).tracking(-0.5)
                            Text(hero.kind.displayName).printHint()
                        }.multilineTextAlignment(.center)
                    }.buttonStyle(.plain).accessibilityLabel(hero.subjectName + ", " + hero.label(hero.value, in: model.profile.unit))
                }
            } else {
                Picker("Activity", selection: $showingCardio) {
                    Text("Lifting").tag(false)
                    Text("Cardio").tag(true)
                }.pickerStyle(.segmented)
            }
            if subjects.isEmpty {
                ContentUnavailableView {
                    Label(filter.isEmpty ? "Set a baseline" : "No matches", systemImage: "trophy")
                } description: {
                    Text(filter.isEmpty ? "Your first set or run sets a baseline. Each improvement stays here." : "Try another name.")
                } actions: { Button("Add record") { manual = true } }
            }
            LazyVStack(spacing: theme.id == .imprint ? 0 : 22) {
                ForEach(subjects) { row in
                    NavigationLink {
                        SubjectRecords(id: row.subjectID, name: row.subjectName)
                    } label: {
                        if theme.id == .imprint {
                            ImprintEntry(title: row.subjectName, value: row.label(row.value, in: model.profile.unit),
                                         note: row.isManual ? "Added by hand" : row.achievedAt.formatted(.dateTime.day().month(.wide)),
                                         petals: row.reps ?? 8)
                        } else {
                            AdaptiveRow {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(row.subjectName).font(.headline)
                                    Text(row.isManual ? "Added by hand" : row.achievedAt.formatted(date: .abbreviated, time: .omitted))
                                        .font(.subheadline).foregroundStyle(.logSecondary)
                                }
                                Spacer()
                                Text(row.label(row.value, in: model.profile.unit)).font(theme.figure(30))
                                Image(systemName: "chevron.right").font(.footnote).accessibilityHidden(true)
                            }.frame(minHeight: 48).multilineTextAlignment(.leading).contentShape(Rectangle())
                        }
                    }.buttonStyle(.plain)
                    if theme.id == .imprint { ImprintRule() }
                }
            }
            if theme.id == .imprint {
                Button("Add record", systemImage: "plus") { manual = true }.buttonStyle(LiftButton())
            }
        }
        .printNavigation(theme, title: "Records", context: "Personal bests")
        .searchable(text: $filter, prompt: "Find a record")
        .toolbar { Button("Add record", systemImage: "plus") { manual = true } }
        .sheet(isPresented: $manual) { ManualRecord(cardio: showingCardio) { showingCardio = $0; filter = "" } }
        #if DEBUG
        .onAppear {
            if !reviewed {
                reviewed = true
                manual = Review.isOneOf("manual", "picker")
                showingCardio = Review.isOneOf("cardioRecords")
            }
        }
        #endif
    }
}

struct SubjectRecords: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(PhoneAppModel.self) private var model
    /// Not a `@Query`: one filtered in `init` starts over with every redraw behind a navigation link, without end.
    @State private var saved = Memo<[PersonalRecord]>()
    private var rows: [PersonalRecord] {
        saved.value(for: [AnyHashable(model.revision), AnyHashable(id)]) {
            let id = id
            return (try? model.container.mainContext.fetch(FetchDescriptor<PersonalRecord>(
                predicate: #Predicate { $0.subjectID == id }, sortBy: [SortDescriptor(\.achievedAt, order: .reverse)]))) ?? []
        }
    }
    @State private var expanded: Set<RecordKind> = []
    let id: String
    let name: String
    @State private var manual = false
    @State private var detail: PersonalRecord?
    @State private var reviewed = false

    var body: some View {
        let grouped = Dictionary(grouping: rows, by: \.kind)
        LogPage {
            if theme.id == .imprint {
                ImprintTitle(name)
                if let hero = grouped[.heaviestWeight]?.first ?? grouped[.fastestPace]?.first ?? rows.first {
                    RecordPrint(row: hero, size: 240)
                }
            }
            if grouped.isEmpty {
                ContentUnavailableView("No records yet", systemImage: "trophy",
                                       description: Text("Log a workout or add your best by hand."))
            }
            ForEach(RecordKind.allCases, id: \.self) { kind in
                let sequence = grouped[kind] ?? []
                if let current = sequence.first {
                    VStack(alignment: .leading, spacing: 8) {
                        PageHeading(kind == .manual ? "Added by hand" : kind.displayName)
                        entry(current, current: true)
                        if sequence.count > 1 {
                            let open = expanded.contains(kind)
                            Button {
                                if open { expanded.remove(kind) } else { expanded.insert(kind) }
                            } label: {
                                Label(open ? "Hide earlier results" : "Earlier results (\(sequence.count - 1))",
                                      systemImage: open ? "chevron.up" : "chevron.down")
                                    .font(.subheadline.bold()).frame(minHeight: 44)
                                    .foregroundStyle(.tint)
                            }
                            if open {
                                ForEach(sequence.dropFirst()) { row in entry(row, current: false) }
                            }
                        }
                    }
                }
            }
        }
        .printNavigation(theme, title: name, context: "Personal bests").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Add record", systemImage: "plus") { manual = true } }
        .sheet(isPresented: $manual) { ManualRecord(subjectID: id, subjectName: name) }
        .navigationDestination(item: $detail) { RecordDetail(record: $0) }
        #if DEBUG
        .onAppear {
            if !reviewed {
                reviewed = true
                if Review.isOneOf("record", "attach") { detail = rows.first { $0.kind == .heaviestWeight } }
            }
        }
        #endif
    }

    private func entry(_ row: PersonalRecord, current: Bool) -> some View {
        Button { detail = row } label: {
            AdaptiveRow {
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.label(row.value, in: model.profile.unit)).font(theme.figure(current ? 38 : 26))
                    if let prior = row.previousValue {
                        Text("Previously \(row.label(prior, in: model.profile.unit))").font(.subheadline).foregroundStyle(.logSecondary)
                    }
                }
                Spacer()
                Text(row.achievedAt.formatted(date: .abbreviated, time: .omitted)).font(.subheadline)
                Image(systemName: "chevron.right").font(.footnote).accessibilityHidden(true)
            }.multilineTextAlignment(.leading).frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint("View details or attach a video")
    }
}

private struct RecordDetail: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(PhoneAppModel.self) private var model
    @Environment(\.colorScheme) private var mode
    @State private var linked = Memo<[ProgressMedia]>()
    private var videos: [ProgressMedia] {
        linked.value(for: [AnyHashable(model.revision), AnyHashable(record.id)]) {
            let id: UUID? = record.id
            return (try? model.container.mainContext.fetch(FetchDescriptor<ProgressMedia>(
                predicate: #Predicate { $0.linkedRecordID == id }, sortBy: [SortDescriptor(\.capturedAt)]))) ?? []
        }
    }
    let record: PersonalRecord
    @State private var importing = false
    @State private var recording = false
    @State private var reviewed = false

    var body: some View {
        LogPage {
            VStack(alignment: .leading, spacing: 8) {
                PageHeading(record.kind.displayName)
                Text(record.label(record.value, in: model.profile.unit))
                    .font(theme.figure(58)).foregroundStyle(theme.accent(mode))
                Text(record.achievedAt.formatted(date: .long, time: .shortened))
                if let previous = record.previousValue {
                    Text("Previously \(record.label(previous, in: model.profile.unit))").foregroundStyle(.logSecondary)
                } else { Text(record.isManual ? "Added by hand" : "First result").foregroundStyle(.logSecondary) }
                if let weight = record.weight, let unit = record.unit, let reps = record.reps {
                    Text("\(WorkoutFormat.number(weight)) \(unit.rawValue) × \(reps) reps").font(.headline)
                }
                if let note = record.note { Text(note) }
            }
            PageHeading("Videos")
            PhotosGate {
                ForEach(videos) { row in
                    NavigationLink { MediaDetail(row: row) } label: {
                        HStack {
                            MediaImage(row: row).frame(width: 75, height: 80).clipShape(RoundedRectangle(cornerRadius: 8))
                            Text(row.capturedAt.formatted(date: .abbreviated, time: .shortened))
                            Spacer()
                            Image(systemName: "play.circle.fill")
                        }
                    }
                }
                Button("Record video", systemImage: "video") { recording = true }.buttonStyle(LiftButton())
                Button("Attach video", systemImage: "photo.on.rectangle") { importing = true }.buttonStyle(LiftButton(secondary: true))
            }
        }
        .navigationTitle(record.subjectName)
        #if DEBUG
        .onAppear {
            if !reviewed { reviewed = true; importing = Review.isOneOf("attach") }
        }
        #endif
        .sheet(isPresented: $importing) { ImportMedia(record: record) }
        .fullScreenCover(isPresented: $recording) { CaptureScreen(mode: .video, record: record) }
    }
}

private struct ManualRecord: View {
    @Environment(PhoneAppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var subjectID: String?
    var subjectName: String?
    @State private var cardio: Bool
    var onSaved: ((Bool) -> Void)?

    init(subjectID: String? = nil, subjectName: String? = nil, cardio: Bool = false, onSaved: ((Bool) -> Void)? = nil) {
        self.subjectID = subjectID
        self.subjectName = subjectName
        self.onSaved = onSaved
        _cardio = State(initialValue: cardio)
    }
    @State private var mode = CardioMode.run
    @State private var exercise: ExerciseDefinition?
    @State private var picker = false
    @State private var date = Date.now
    @State private var amount = ""
    @State private var reps = 1
    @State private var note = ""

    private var isDistance: Bool { subjectID?.hasPrefix("cardio-") ?? cardio }
    private var id: String? { subjectID ?? (cardio ? "cardio-\(mode.rawValue)" : exercise?.id) }
    private var name: String? { subjectName ?? (cardio ? mode.displayName : exercise?.name) }

    var body: some View {
        NavigationStack {
            Form {
                if subjectID == nil {
                    Picker("Activity", selection: $cardio) {
                        Text("Lifting").tag(false)
                        Text("Cardio").tag(true)
                    }.pickerStyle(.segmented).onChange(of: cardio) { amount = "" }
                    if cardio {
                        Picker("Activity", selection: $mode) {
                            ForEach(CardioMode.allCases) { Text($0.displayName).tag($0) }
                        }
                    } else { Button(exercise?.name ?? "Choose exercise") { picker = true } }
                } else if let name { Text(name).font(.headline) }
                Section {
                    LabeledContent(isDistance ? "Distance in km" : "Weight in \(model.profile.unit.rawValue)") {
                        TextField("0", text: $amount).multilineTextAlignment(.trailing).keyboardType(.decimalPad)
                    }
                    if !isDistance { Stepper(reps == 1 ? "1 rep" : "\(reps) reps", value: $reps, in: 1...999) }
                    DatePicker("Achieved", selection: $date, in: ...Date.now)
                    TextField("Note", text: $note, axis: .vertical)
                } footer: { Text("Manual results stay separate from automatic workout bests.") }
            }
            .navigationTitle("Add record")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(id == nil || !(0.001...99999).contains(amount.decimal ?? 0))
                }
            }
            .sheet(isPresented: $picker) { ExerciseChooser { exercise = $0 } }
            #if DEBUG
            .task { if Review.isOneOf("picker") { picker = true } }
            #endif
        }
    }

    private func save() {
        guard let id, let name, let value = amount.decimal else { return }
        let unit = model.profile.unit
        let (_, item) = model.records.addManual(name: name, subjectID: id,
            value: isDistance ? value * 1000 : unit.convert(value, to: .kg),
            weight: isDistance ? nil : value, reps: isDistance ? nil : reps, unit: isDistance ? nil : unit,
            achievedAt: date, note: note.trimmed.isEmpty ? nil : note.trimmed)
        SyncEngine.shared.send(item)
        onSaved?(isDistance)
        dismiss()
    }
}

private struct RecordPrint: View {
    @Environment(PhoneAppModel.self) private var model
    let row: PersonalRecord
    let size: CGFloat
    var body: some View {
        let value = row.label(row.value, in: model.profile.unit).split(separator: " ", maxSplits: 1)
        ZStack {
            ImprintBloom(count: row.reps ?? 8)
            VStack(spacing: 0) {
                Text(value.first ?? "").font(.imprint(size * 0.116, .heavy)).tracking(-1)
                if value.count > 1 { Text(value[1]).font(.imprint(14)).foregroundStyle(Color.printMuted) }
            }.lineLimit(1).minimumScaleFactor(0.45).frame(width: size * 0.33, height: size * 0.33)
        }.frame(height: size).frame(maxWidth: .infinity)
    }
}
