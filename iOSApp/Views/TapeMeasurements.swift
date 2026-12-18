import SwiftData
import SwiftUI
import WatchTrackKit

extension LengthUnit {
    func string(_ number: Double) -> String {
        number.formatted(.number.grouping(.never).precision(.fractionLength(self == .cm ? 1...1 : 0...3)))
    }
    func label(cm: Double) -> String { "\(string(fromCentimetres(cm))) \(symbol)" }
}

struct TapeMeasurements: View {
    @Environment(PhoneAppModel.self) private var model
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    @Query(sort: \TapeCheckIn.date) private var rows: [TapeCheckIn]
    @Query(sort: \BodyMeasurement.date) private var weighIns: [BodyMeasurement]
    @State private var range = 30
    @State private var site: BodySite?
    @State private var measuring = false
    @State private var history = false
    @State private var editing: TapeCheckIn?
    @State private var reviewed = false

    var body: some View {
        let unit = model.profile.lengthUnit
        let since = range == 0 ? nil : Calendar.current.date(byAdding: .day, value: -range, to: .now)
        let readings = rows.map { (id: $0.id, date: $0.date, readings: $0.readings) }
        let waists = weighIns.compactMap { row in row.waistCm.map { (date: row.date, cm: $0) } }
        let changes = BodySite.guidedOrder.compactMap { site in
            TapeMath.change(site: site, series: TapeMath.series(site, checkIns: readings, weighInWaists: waists), since: since)
        }
        VStack(alignment: .leading, spacing: 16) {
            AdaptiveRow {
                PageHeading("Tape measurements")
                Spacer()
                if !rows.isEmpty { Button("History") { history = true }.frame(minHeight: 44) }
            }
            if changes.isEmpty {
                TapeFigure(site: .upperArmLeft)
                Text("Use a soft tape. Choose the parts you want to measure and follow the illustrated steps.")
            }
            Button("Measure now") { measuring = true }.buttonStyle(LiftButton())
            if !changes.isEmpty {
                Picker("Compare with", selection: $range) {
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                    Text("All time").tag(0)
                }.pickerStyle(.segmented)
                Label("A check marks growth, or a smaller waist or hips.", systemImage: "checkmark")
                    .font(.footnote).foregroundStyle(.logSecondary)
            }
            ForEach(BodyPart.allCases) { part in
                let sides = readings.map(\.readings)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(part.sites) { item in
                        let change = changes.first { $0.site == item }
                        Button { site = item } label: {
                            AdaptiveRow {
                                Text(item.displayName).font(.headline)
                                Spacer()
                                if let change {
                                    Text(unit.label(cm: change.latest.cm)).font(theme.figure(22))
                                    TapeDelta(site: item, cm: change.delta, unit: unit)
                                        .frame(minWidth: 86, alignment: .trailing)
                                } else { Text("How to measure").font(.subheadline).foregroundStyle(theme.accent(mode)) }
                                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.logSecondary)
                            }.padding(.vertical, 5).frame(minHeight: 46).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    if let delta = TapeMath.asymmetry(part, checkIns: sides),
                       let paired = readings.last(where: { row in part.sites.allSatisfy { row.readings[$0] != nil } }) {
                        let diff = abs(delta) < 0.05 ? "Both sides equal" :
                            "\(delta > 0 ? "Left" : "Right") larger by \(unit.label(cm: abs(delta)))"
                        Text("\(diff) on \(paired.date.formatted(.dateTime.month().day()))")
                            .font(.footnote).foregroundStyle(.logSecondary).padding(.bottom, 9)
                    }
                    Divider()
                }
            }
        }
        .navigationDestination(item: $site) { TapeDetail(site: $0) }
        .navigationDestination(isPresented: $history) { TapeHistory() }
        .sheet(isPresented: $measuring) { TapeWalkthrough() }
        .sheet(item: $editing) { TapeEdit(row: $0, unit: unit) }
        #if DEBUG
        .onAppear {
            guard !reviewed else { return }
            reviewed = true
            if Review.isOneOf("measureGuide", "measureParts", "measureSummary") { measuring = true }
            if Review.isOneOf("measureSite", "measureHow") { site = Review.tapeSite ?? .upperArmLeft }
            if Review.isOneOf("measureHistory") { history = true }
            if Review.isOneOf("measureEdit") { editing = rows.last }
        }
        #endif
    }
}

struct TapeDelta: View {
    let site: BodySite
    let cm: Double?
    let unit: LengthUnit
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    var body: some View {
        if let cm, abs(cm) >= 0.05 {
            let good = (cm > 0) == site.growthIsGood
            HStack(spacing: 3) {
                if good { Image(systemName: "checkmark").accessibilityLabel("Improved") }
                Text((cm > 0 ? "+" : "−") + unit.label(cm: abs(cm)))
            }.font(.subheadline.bold().monospacedDigit())
                .foregroundStyle(good ? theme.accent(mode) : .logSecondary)
                .accessibilityElement(children: .combine)
        } else {
            Text(cm == nil ? "—" : "Same").font(.subheadline).foregroundStyle(.logSecondary)
                .accessibilityLabel(cm == nil ? "No earlier reading in this period" : "No change")
        }
    }
}

private struct TapeDetail: View {
    @Environment(PhoneAppModel.self) private var model
    @Query(sort: \TapeCheckIn.date) private var rows: [TapeCheckIn]
    @State private var guide = false
    @State private var editing: TapeCheckIn?
    @State private var measuring = false
    let site: BodySite
    var body: some View {
        let unit = model.profile.lengthUnit
        let points = TapeLog(context: model.container.mainContext).series(site)
        LogPage {
            if !points.isEmpty {
                TrendPlot(title: "Measurement", suffix: unit.symbol,
                          data: points.map { Sample($0.date, unit.fromCentimetres($0.cm)) })
            } else { Text("Measure your \(site.displayName.lowercased()) to start its history.") }
            Button("How to measure") { guide = true }.buttonStyle(LiftButton(secondary: true))
            Button("Measure \(site.displayName.lowercased())") { measuring = true }.buttonStyle(LiftButton())
            if !points.isEmpty { PageHeading("Check-ins") }
            ForEach(Array(points.reversed().enumerated()), id: \.offset) { _, point in
                let row = rows.first { $0.id == point.checkInID }
                Button { editing = row } label: {
                    AdaptiveRow {
                        VStack(alignment: .leading) {
                            Text(point.date.formatted(date: .abbreviated, time: .omitted)).font(.headline)
                            if let note = row?.note { Text(note).font(.subheadline).foregroundStyle(.logSecondary) }
                            if row == nil { Text("From weigh-in").font(.footnote).foregroundStyle(.logSecondary) }
                        }
                        Spacer()
                        Text(unit.label(cm: point.cm)).monospacedDigit()
                        if row != nil { Image(systemName: "pencil").accessibilityLabel("Edit") }
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(row == nil)
            }
        }
        .navigationTitle(site.displayName)
        .sheet(item: $editing) { TapeEdit(row: $0, unit: unit) }
        .sheet(isPresented: $measuring) { TapeWalkthrough(only: site) }
        .sheet(isPresented: $guide) {
            NavigationStack {
                LogPage { TapeInstructions(site: site) }
                    .navigationTitle(site.displayName).navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { guide = false } }
            }
        }
        #if DEBUG
        .onAppear { guide = Review.isOneOf("measureHow") }
        #endif
    }
}

private struct TapeHistory: View {
    @Environment(PhoneAppModel.self) private var model
    @Environment(RecentRemoval.self) private var removal
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    @Query(sort: \TapeCheckIn.date, order: .reverse) private var rows: [TapeCheckIn]
    @State private var editing: TapeCheckIn?
    @State private var deleting: TapeCheckIn?
    var body: some View {
        List {
            ForEach(rows) { row in
                Button { editing = row } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        AdaptiveRow {
                            Text(row.date.formatted(date: .abbreviated, time: .omitted)).font(theme.section)
                            Spacer()
                            Text("Edit").foregroundStyle(theme.accent(mode))
                        }
                        Text("\(row.readings.count) measurements").font(.subheadline)
                        if let note = row.note { Text(note).foregroundStyle(.logSecondary) }
                    }.padding(.vertical, 8).contentShape(Rectangle())
                }.buttonStyle(.plain).listRowBackground(Color.clear)
                    .swipeActions { Button("Delete", role: .destructive) { deleting = row } }
                    .contextMenu { Button("Delete check-in", role: .destructive) { deleting = row } }
            }
        }.listStyle(.plain).scrollContentBackground(.hidden).background(theme.page(mode))
            .navigationTitle("Tape history")
            .overlay { if rows.isEmpty { Text("Use Measure now in Body to add a check-in.") } }
            .sheet(item: $editing) { TapeEdit(row: $0, unit: model.profile.lengthUnit) }
            .confirmationDialog("Delete this tape check-in from both devices?", isPresented: Binding(
                get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { row in
                Button("Delete check-in", role: .destructive) {
                    let cm = row.readings, date = row.date, note = row.note
                    model.deleteTape(row)
                    removal.remember("Check-in deleted") {
                        model.logTape(cm.mapValues(model.profile.lengthUnit.fromCentimetres), note: note, date: date)
                    }
                }
            }
    }
}

private struct TapeEdit: View {
    @Environment(PhoneAppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    let row: TapeCheckIn
    let unit: LengthUnit
    @State private var values: [BodySite: String]
    @State private var date: Date
    @State private var note: String
    @State private var warning = false

    init(row: TapeCheckIn, unit: LengthUnit) {
        self.row = row
        self.unit = unit
        _values = State(initialValue: row.readings.mapValues { unit.string(unit.fromCentimetres($0)) })
        _date = State(initialValue: row.date)
        _note = State(initialValue: row.note ?? "")
    }

    var body: some View {
        let filled = values.filter { !$0.value.trimmed.isEmpty }
        let valid = !filled.isEmpty && filled.values.allSatisfy { ($0.decimal ?? 0) > 0 }
        NavigationStack {
            Form {
                DatePicker("Date", selection: $date, in: ...Date.now, displayedComponents: .date)
                TextField("Note", text: $note, axis: .vertical)
                Section("Clear a value to remove it") {
                    ForEach(BodySite.guidedOrder) { site in field(site, text: filled[site]) }
                }
            }.scrollContentBackground(.hidden).background(theme.page(mode))
                .navigationTitle("Edit check-in").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            if filled.contains(where: { !$0.key.plausibleRange.contains(unit.toCentimetres($0.value.decimal ?? 0)) }) {
                                warning = true
                            } else { save() }
                        }.disabled(!valid)
                    }
                }
                .alert("Some measurements are outside the usual range.", isPresented: $warning) {
                    Button("Check again", role: .cancel) {}
                    Button("Save anyway") { save() }
                }
        }
    }

    @ViewBuilder private func field(_ site: BodySite, text: String?) -> some View {
        let binding = Binding<String>(get: { values[site] ?? "" }, set: { values[site] = $0 })
        LabeledContent(site.displayName) {
            TextField("—", text: binding).multilineTextAlignment(.trailing)
                .keyboardType(.decimalPad).accessibilityLabel(site.displayName)
            Text(unit.symbol)
        }
        if let text, !site.plausibleRange.contains(unit.toCentimetres(text.decimal ?? 0)) {
            Text("Check the \(site.displayName.lowercased()) reading.").foregroundStyle(theme.accent(mode))
        }
    }

    private func save() {
        let original = row.readings
        var result: [BodySite: Double] = [:]
        for (site, text) in values {
            guard let number = text.decimal else { continue }
            // Editing a note in inches should never round an untouched cm reading.
            if let cm = original[site], text == unit.string(unit.fromCentimetres(cm)) { result[site] = cm }
            else { result[site] = unit.toCentimetres(number) }
        }
        row.readings = result
        row.date = date
        row.note = note.trimmed.isEmpty ? nil : note.trimmed
        model.saveTape(row)
        dismiss()
    }
}
