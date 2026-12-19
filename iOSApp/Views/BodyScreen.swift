import SwiftData
import SwiftUI
import UserNotifications
import WatchTrackKit

struct BodyScreen: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(RecentRemoval.self) private var removal
    @Environment(PhoneAppModel.self) private var model
    @Environment(BodyTracker.self) private var tracker
    @Query(sort: \BodyMeasurement.date, order: .reverse) private var rows: [BodyMeasurement]
    @State private var section = 0
    @State private var comparing = false
    @State private var weighing = false
    @State private var deleting: BodyMeasurement?
    @State private var history = false

    var body: some View {
        NavigationStack {
            LogPage {
                if theme.id == .imprint {
                    ImprintTitle("Body")
                    ImprintTabs(names: ["Weight", "Tape", "Photos"], selection: $section)
                } else {
                    Picker("Body", selection: $section) {
                        Text("Weight").tag(0)
                        Text("Tape").tag(1)
                        Text("Photos").tag(2)
                    }.pickerStyle(.segmented)
                }
                if section == 1 { TapeMeasurements() } else if section == 2 { MediaTimeline(comparing: $comparing) } else { measurements }
            }
            .printNavigation(theme, title: "Body", context: section == 2 ? "Progress photos" : section == 1 ? "Tape measurements" : "Check-ins")
            .toolbar {
                if section == 2 && theme.id == .imprint {
                    Button("Compare photos", systemImage: "square.grid.2x2") { comparing = true }
                } else if section == 0 {
                    Button("Weigh in", systemImage: "plus") { weighing = true }.labelStyle(.titleAndIcon)
                }
            }
            .sheet(isPresented: $weighing) { WeighInSheet() }
            .navigationDestination(isPresented: $comparing) { PoseComparison() }
            .navigationDestination(isPresented: $history) {
                MeasurementHistory(deleting: $deleting)
            }
            #if DEBUG
            .onAppear {
                guard !reviewed else { return }
                reviewed = true
                section = Review.isOneOf("photos", "compare", "overlay", "camera", "video", "media", "import") ? 2 : 0
                if Review.isOneOf("measure", "measureGuide", "measureParts", "measureSummary", "measureSite", "measureHow", "measureHistory", "measureEdit") { section = 1 }
                weighing = Review.isOneOf("weigh")
                history = Review.isOneOf("measurements")
                comparing = Review.isOneOf("compare", "overlay")
            }
            #endif
        }
        .confirmationDialog("Delete this check-in?", isPresented: Binding(get: { deleting != nil },
            set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { row in
            Button("Delete check-in", role: .destructive) {
                let entry = row.record
                Task {
                    await tracker.delete(row, profile: model.profile)
                    removal.remember("Check-in deleted") {
                        // Restore locally without writing a duplicate sample to Health.
                        let log = BodyLog(context: model.container.mainContext)
                        let (_, item) = log.log(weight: entry.weightKg, heightCm: entry.heightCm,
                                                bodyFatPercent: entry.bodyFatPercent, waistCm: entry.waistCm,
                                                note: entry.note, date: entry.date, source: entry.source)
                        SyncEngine.shared.send(item)
                        Task { await tracker.refresh(profile: model.profile) }
                    }
                }
            }
        } message: { _ in Text("It will be removed from WatchTrack on both devices. The entry in Health stays.") }
    }

    #if DEBUG
    @State private var reviewed = false
    #endif

    @ViewBuilder private var measurements: some View {
        let unit = model.profile.unit
        let series = rows.reversed().compactMap { row in
            row.weightKg.map { (date: row.date, kg: $0) }
        }
        if theme.id != .imprint, let suggestion = tracker.healthSuggestion {
            Button("Review \(model.weightLabel(suggestion.kg)) from Health", systemImage: "heart") {
                weighing = true
            }.buttonStyle(LiftButton(secondary: true))
        }
        if series.isEmpty {
            ContentUnavailableView {
                Label("Your first weigh-in", systemImage: "scalemass")
            } description: {
                Text("Save your weight now. A second check-in starts your trend.")
            } actions: { Button("Weigh in") { weighing = true }.buttonStyle(LiftButton()) }
        } else {
            let rate = BodyMath.weeklyTrend(series)
            TrendPlot(title: "Weight", suffix: unit.rawValue,
                      data: series.map { Sample($0.date, WeightUnit.kg.convert($0.kg, to: unit)) },
                      note: rate.map { value in
                          let converted = WeightUnit.kg.convert(value, to: unit)
                          return "\(converted > 0 ? "+" : "")\(WorkoutFormat.number(converted)) \(unit.rawValue) per week across \(series.count) weigh-ins"
                      } ?? "Add another weigh-in to see your weekly rate.")
            if theme.id == .imprint {
                let change = series.count < 2 ? nil : WeightUnit.kg.convert(series[series.count - 1].kg - series[0].kg, to: unit)
                ImprintStats(items: [
                    ("Height", tracker.latestHeightCm.map { "\(WorkoutFormat.number($0)) cm" } ?? "–"),
                    ("BMI", tracker.bmi.map { WorkoutFormat.number($0, digits: 1) } ?? "–"),
                    ("Change", change.map { "\($0 > 0 ? "+" : "")\(WorkoutFormat.number($0)) \(unit.rawValue)" } ?? "–")
                ])
            } else {
                VStack(spacing: 12) {
                    if let height = tracker.latestHeightCm {
                        LabeledContent("Height", value: "\(WorkoutFormat.number(height)) cm")
                    }
                    if let bmi = tracker.bmi {
                        LabeledContent("Body mass index", value: WorkoutFormat.number(bmi, digits: 1))
                    }
                    CheckInPrompt(always: true)
                }
            }
        }
        if theme.id == .imprint && rows.isEmpty, let suggestion = tracker.healthSuggestion {
            Button { weighing = true } label: {
                ImprintEntry(title: "Review Health weight", value: model.weightLabel(suggestion.kg))
            }
        }
        if !rows.isEmpty {
            if theme.id == .imprint {
                VStack(spacing: 0) {
                    Button { history = true } label: { ImprintEntry(title: "Check-in history", value: "View all") }
                    if let suggestion = tracker.healthSuggestion {
                        ImprintRule()
                        Button { weighing = true } label: {
                            ImprintEntry(title: "Review Health weight", value: model.weightLabel(suggestion.kg))
                        }
                    }
                }.buttonStyle(.plain)
                CheckInPrompt(always: true)
            } else {
                Button { history = true } label: {
                    HStack {
                        PageHeading("Check-ins")
                        Spacer()
                        Text("All \(rows.count)")
                        Image(systemName: "chevron.right").font(.footnote)
                    }.frame(minHeight: 44)
                }
                ForEach(rows.prefix(4)) { row in
                    MeasurementRow(row: row)
                        .contextMenu { Button("Delete check-in", role: .destructive) { deleting = row } }
                }
            }
        }
    }
}

private struct MeasurementHistory: View {
    @Environment(\.trainingTheme) private var theme
    @Query(sort: \BodyMeasurement.date, order: .reverse) private var rows: [BodyMeasurement]
    @Binding var deleting: BodyMeasurement?
    var body: some View {
        List(rows) { row in
            MeasurementRow(row: row)
                .padding(.vertical, 6)
                .swipeActions(allowsFullSwipe: false) {
                    Button("Delete", systemImage: "trash", role: .destructive) { deleting = row }
                }
                .accessibilityAction(named: "Delete check-in") { deleting = row }
        }
        .overlay {
            if rows.isEmpty {
                ContentUnavailableView("No check-ins", systemImage: "scalemass",
                                       description: Text("Return to Body and tap Weigh in to add a measurement."))
            }
        }
        .imprintForm(theme)
        .navigationTitle("Check-ins")
    }
}

private struct MeasurementRow: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(PhoneAppModel.self) private var model
    let row: BodyMeasurement
    private var details: String {
        [row.heightCm.map { "\(WorkoutFormat.number($0)) cm tall" },
         row.bodyFatPercent.map { "\(WorkoutFormat.number($0))% body fat" },
         row.waistCm.map { "\(WorkoutFormat.number($0)) cm waist" },
         row.source == "health" ? "From Health" : nil,
         row.source == "watch" ? "From watch" : nil].compactMap { $0 }.joined(separator: ", ")
    }
    var body: some View {
        if theme.id == .imprint {
            let note = [details, row.note ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            ImprintEntry(title: row.date.formatted(date: .abbreviated, time: .shortened),
                         value: row.weightKg.map(model.weightLabel) ?? "", note: note, petals: 8, arrow: false)
        } else {
            VStack(alignment: .leading, spacing: 5) {
                LabeledContent(row.date.formatted(date: .abbreviated, time: .shortened)) {
                    if let weight = row.weightKg { Text(model.weightLabel(weight)).font(.headline.monospacedDigit()).foregroundStyle(.primary) }
                }
                if !details.isEmpty { Text(details).font(.subheadline).foregroundStyle(.logSecondary) }
                if let note = row.note { Text(note).font(.subheadline) }
            }.accessibilityElement(children: .combine)
        }
    }
}

extension PhoneAppModel {
    func weightLabel(_ kg: Double) -> String {
        "\(WorkoutFormat.number(WeightUnit.kg.convert(kg, to: profile.unit))) \(profile.unit.rawValue)"
    }
}

struct CheckInPrompt: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(BodyTracker.self) private var tracker
    @Environment(PhoneAppModel.self) private var model
    @Environment(\.colorScheme) private var mode
    @Query(sort: \BodyMeasurement.date, order: .reverse) private var rows: [BodyMeasurement]
    @State private var editing = false
    @State private var addingHeight = false
    var always = false

    var body: some View {
        let schedule = CheckInSchedule(lastWeighIn: rows.first { $0.weightKg != nil }?.date,
                                       hasHeight: rows.contains { $0.heightCm != nil },
                                       intervalDays: model.profile.weighInIntervalDays)
        let due = schedule.isWeightDue()
        let suggestion = tracker.healthSuggestion != nil && !always
        VStack {
            if always || due || schedule.isHeightDue || suggestion {
                prompt(schedule, due: due, suggestion: suggestion)
            }
        }
        .sheet(isPresented: $editing) { WeighInSheet(heightOnly: addingHeight) }
    }

    private func prompt(_ schedule: CheckInSchedule, due: Bool, suggestion: Bool) -> some View {
        Button {
            addingHeight = !due && schedule.isHeightDue && !suggestion
            editing = true
        } label: {
            AdaptiveRow {
                HStack(spacing: 12) {
                    Image(systemName: "scalemass.fill")
                        .font(.title2).foregroundStyle(theme.accent(mode))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(suggestion ? "New weight in Health" : due ? "Weigh-in due" :
                                schedule.isHeightDue ? "Add your height" : "Next weigh-in").font(.headline)
                        if suggestion, let sample = tracker.healthSuggestion {
                            Text(model.weightLabel(sample.kg)).font(.subheadline)
                        } else if schedule.isHeightDue {
                            Text("Enter height once to see your BMI.").font(.subheadline)
                        } else if let date = schedule.nextWeighInDue() {
                            Text(date.formatted(date: .abbreviated, time: .omitted)).font(.subheadline)
                        }
                    }
                }
                Spacer(minLength: 0)
                Text(suggestion ? "Review" : due || !schedule.isHeightDue ? "Weigh in" : "Add height")
                    .font(.headline).foregroundStyle(theme.accent(mode))
            }
            .multilineTextAlignment(.leading).padding(14)
            .background(theme.accent(mode).opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }
}

private struct HealthWeight: View {
    @Environment(BodyTracker.self) private var tracker
    @Environment(PhoneAppModel.self) private var model
    @Binding var saving: Bool
    let saved: () -> Void
    var body: some View {
        if let suggestion = tracker.healthSuggestion {
            VStack(alignment: .leading, spacing: 6) {
                Text("From Health").font(.headline)
                Text(suggestion.date.formatted(date: .abbreviated, time: .shortened)).font(.subheadline)
                Button("Use \(model.weightLabel(suggestion.kg))") {
                    saving = true
                    Task {
                        await tracker.acceptHealthSuggestion(profile: model.profile)
                        saved()
                    }
                }.disabled(saving).buttonStyle(LiftButton(secondary: true))
            }
        }
    }
}

struct WeighInSheet: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(PhoneAppModel.self) private var model
    @Environment(BodyTracker.self) private var tracker
    @State private var weight = ""
    @State private var height = ""
    @State private var fat = ""
    @State private var waist = ""
    @State private var note = ""
    @State private var saving = false
    @State private var loaded = false
    @State private var remind = false
    @State private var showExtras = false
    @State private var healthStatus = ""
    @AppStorage("offeredReminders") private var offered = false
    @FocusState private var focused: Bool
    var heightOnly = false

    private func valid(_ text: String, in limits: ClosedRange<Double>) -> Bool {
        text.isEmpty || text.decimal.map(limits.contains) == true
    }

    private var isValid: Bool {
        (!weight.isEmpty || !height.isEmpty || !fat.isEmpty || !waist.isEmpty) &&
        valid(weight, in: 0.1...1500) && valid(height, in: 1...300) &&
        valid(fat, in: 0...100) && valid(waist, in: 1...500)
    }

    var body: some View {
        NavigationStack {
            Form {
                if tracker.healthSuggestion != nil {
                    Section { HealthWeight(saving: $saving, saved: { finish(weightSaved: true) }) }
                }
                Section {
                    if theme.id == .imprint {
                        ZStack {
                            ImprintBloom(count: 8)
                            VStack(spacing: 0) {
                                TextField("Weight", text: $weight).keyboardType(.decimalPad).focused($focused)
                                    .font(.imprint(26, .heavy)).multilineTextAlignment(.center).minimumScaleFactor(0.5)
                                Text(model.profile.unit.rawValue).printHint()
                            }.frame(width: 82)
                        }.frame(height: 246).listRowBackground(Color.clear)

                    } else {
                        HStack {
                            TextField("Weight", text: $weight)
                                .font(theme.figure(48)).keyboardType(.decimalPad).focused($focused)
                            Text(model.profile.unit.rawValue).font(.title2.bold())
                        }
                    }
                    if tracker.isHeightDue || heightOnly {
                        field("Height", $height, "cm")
                    }
                    DisclosureGroup("More measurements", isExpanded: $showExtras) {
                        if !tracker.isHeightDue && !heightOnly {
                            field("Height", $height, "cm", placeholder: tracker.latestHeightCm.map { WorkoutFormat.number($0) } ?? "")
                        }
                        field("Body fat", $fat, "%")
                        field("Waist", $waist, "cm")
                        TextField("Note", text: $note, axis: .vertical)
                    }
                } footer: {
                    if !isValid && [weight, height, fat, waist].contains(where: { !$0.isEmpty }) {
                        Text("Check the measurements. Use positive numbers and a body fat percentage from 0 to 100.")
                    } else {
                        Text("Leave weight blank to update only your other measurements.")
                    }
                }
                Section {
                    Button("Check Health for a weigh-in", systemImage: "heart") {
                        focused = false
                        Task {
                            try? await HealthService.shared.requestAuthorization()
                            await tracker.refresh(profile: model.profile)
                            healthStatus = tracker.healthSuggestion == nil ? "No newer weight found. Check Health access or enter it above." : ""
                        }
                    }
                } footer: {
                    Text(healthStatus.isEmpty ? "If you allow access, WatchTrack reads your scale and saves new measurements to Health." : healthStatus)
                }
            }
            .imprintForm(theme)
            .navigationTitle(heightOnly ? "Add height" : "Weigh in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) { Button(saving ? "Saving…" : "Save", action: save).disabled(!isValid || saving) }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if !heightOnly, let last = tracker.latestWeightKg {
                    weight = WorkoutFormat.number(WeightUnit.kg.convert(last, to: model.profile.unit))
                }
                focused = !heightOnly && tracker.healthSuggestion == nil
            }
            .alert("Remind you next time?", isPresented: $remind) {
                Button("Enable reminders") {
                    Task {
                        await tracker.requestNotificationPermission()
                        await tracker.refresh(profile: model.profile)
                        dismiss()
                    }
                }
                Button("Not now", role: .cancel) { dismiss() }
            } message: {
                Text("Your check-in is saved. When your next weigh-in is due, get a daily reminder until you log it.")
            }
        }.interactiveDismissDisabled(saving)
    }

    private func field(_ label: String, _ text: Binding<String>, _ suffix: String, placeholder: String = "Optional") -> some View {
        LabeledContent(label) {
            TextField(placeholder, text: text).multilineTextAlignment(.trailing).keyboardType(.decimalPad)
                .accessibilityLabel(label)
            Text(suffix)
        }
    }

    private func save() {
        guard !saving, isValid else { return }
        saving = true
        focused = false
        let savedWeight = weight.decimal
        Task {
            await tracker.logCheckIn(weight: savedWeight, unit: model.profile.unit, heightCm: height.decimal,
                                     bodyFatPercent: fat.decimal, waistCm: waist.decimal,
                                     note: note.trimmed.isEmpty ? nil : note.trimmed, profile: model.profile)
            finish(weightSaved: savedWeight != nil)
        }
    }

    private func finish(weightSaved: Bool) {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        if weightSaved && !offered && tracker.notificationsAllowed != true {
            offered = true
            remind = true
        } else { dismiss() }
    }
}

extension String {
    var decimal: Double? {
        guard !trimmed.isEmpty, let n = try? Double(trimmed, format: .number, lenient: false), n.isFinite else { return nil }
        return n
    }
}

struct ReminderSettings: View {
    @Environment(BodyTracker.self) private var tracker
    @Environment(PhoneAppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var denied = false

    var body: some View {
        Section {
            Picker("Weigh in", selection: Binding(get: { model.profile.weighInIntervalDays }, set: { days in
                model.updateProfile { $0.weighInIntervalDays = days }
            })) {
                Text("Weekly").tag(7)
                Text("Every two weeks").tag(14)
            }
            Picker("Reminder time", selection: Binding(get: { model.profile.checkInHour }, set: { hour in
                model.updateProfile { $0.checkInHour = hour }
            })) {
                ForEach(0..<24, id: \.self) { hour in
                    Text(Date.now.formattedHour(hour)).tag(hour)
                }
            }
            if tracker.notificationsAllowed == true || denied {
                Button(tracker.notificationsAllowed == true ? "Manage notifications" : "Allow notifications in Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
            } else {
                Button("Enable weigh-in reminders") {
                    Task {
                        await tracker.requestNotificationPermission()
                        await tracker.refresh(profile: model.profile)
                        denied = tracker.notificationsAllowed != true
                    }
                }
            }
        } header: { Text("Weigh-ins") } footer: {
            Text("Reminders repeat daily from the due date until you log a weight.")
        }
        .onChange(of: model.profile.weighInIntervalDays) { refresh() }
        .onChange(of: model.profile.checkInHour) { refresh() }
    }

    private func refresh() { Task { await tracker.refresh(profile: model.profile) } }
}

private extension Date {
    func formattedHour(_ hour: Int) -> String {
        (Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: self) ?? self)
            .formatted(date: .omitted, time: .shortened)
    }
}
