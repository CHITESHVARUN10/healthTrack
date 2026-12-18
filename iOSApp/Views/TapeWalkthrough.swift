import SwiftUI
import WatchTrackKit

#if DEBUG
extension Review {
    static var tapeSite: BodySite? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(where: { ["-measureGuide", "-measureSite", "-measureHow"].contains($0) }),
              args.indices.contains(i+1) else { return nil }
        return BodySite(rawValue: args[i+1])
    }
}
#endif

struct TapeInstructions: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    let site: BodySite
    var body: some View {
        let guide = site.part.guide
        VStack(alignment: .leading, spacing: 14) {
            TapeFigure(site: site).id(site)
            PageHeading(guide.landmark)
            ForEach(guide.steps.indices, id: \.self) { i in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(i + 1)").font(theme.figure(21)).foregroundStyle(theme.accent(mode)).frame(width: 20)
                    Text(guide.steps[i]).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(guide.tip).font(.callout).foregroundStyle(.logSecondary)
                .padding(.leading, 14).overlay(alignment: .leading) { Rectangle().fill(theme.accent(mode)).frame(width: 3) }
        }
    }
}

struct TapeWalkthrough: View {
    @Environment(PhoneAppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    @Environment(\.dynamicTypeSize) private var type
    var only: BodySite?
    @State private var parts = Set(BodyPart.allCases)
    @State private var index = -1
    @State private var values: [BodySite: Double] = [:]
    @State private var entry = ""
    @State private var note = ""
    @State private var warning = false
    @State private var cancel = false
    @State private var previous: [BodySite: TapePoint] = [:]
    @FocusState private var typing: Bool
    private var sites: [BodySite] { only.map { [$0] } ?? BodySite.guidedOrder.filter { parts.contains($0.part) } }
    private var unit: LengthUnit { model.profile.lengthUnit }
    private var current: BodySite? { sites.indices.contains(index) ? sites[index] : nil }

    var body: some View {
        NavigationStack {
            Group {
                if let site = current {
                    LogPage { TapeInstructions(site: site) }.id(site)
                        .safeAreaInset(edge: .bottom, spacing: 0) { input(site) }
                        .navigationTitle("\(site.displayName)  \(index + 1) of \(sites.count)")
                } else if index < 0 { selection }
                else { summary }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") {
                        if values.isEmpty && entry.isEmpty { dismiss() } else { cancel = true }
                    }
                }
            }
            .confirmationDialog("Discard this check-in?", isPresented: $cancel, titleVisibility: .visible) {
                Button("Discard check-in", role: .destructive) { dismiss() }
            }
            .alert("Check this measurement", isPresented: $warning) {
                Button("Edit", role: .cancel) {}
                Button("Use reading") { advance() }
            } message: {
                if let site = current {
                    Text("The usual range for this site is \(unit.label(cm: site.plausibleRange.lowerBound)) to \(unit.label(cm: site.plausibleRange.upperBound)). You entered \(entry) \(unit.symbol).")
                }
            }
            .onAppear {
                let log = TapeLog(context: model.container.mainContext)
                previous = Dictionary(uniqueKeysWithValues: log.changes().map { ($0.site, $0.latest) })
                if only != nil { go(0) }
                #if DEBUG
                if Review.isOneOf("measureGuide") {
                    go(sites.firstIndex(of: Review.tapeSite ?? .chest) ?? 0)
                    if let current, let point = previous[current] { entry = unit.string(unit.fromCentimetres(point.cm)) }
                } else if Review.isOneOf("measureSummary") {
                    for site in sites.prefix(8) {
                        if let point = previous[site] {
                            values[site] = unit.fromCentimetres(point.cm + (site.growthIsGood ? 0.3 : -0.5))
                        }
                    }
                    go(sites.count)
                }
                #endif
            }
        }.interactiveDismissDisabled(!values.isEmpty || !entry.isEmpty)
    }

    private var selection: some View {
        LogPage {
            AdaptiveRow {
                PageHeading("What will you measure?")
                Spacer()
                Button(parts.count == BodyPart.allCases.count ? "Clear all" : "Select all") {
                    parts = parts.count == BodyPart.allCases.count ? [] : Set(BodyPart.allCases)
                }
            }
            VStack(spacing: 0) {
                ForEach(BodyPart.allCases) { part in
                    Button {
                        if !parts.insert(part).inserted { parts.remove(part) }
                    } label: {
                        HStack {
                            Text(part.displayName).font(.headline)
                            Spacer()
                            if part.isPaired { Text("Left and right").font(.subheadline).foregroundStyle(.logSecondary) }
                            Image(systemName: parts.contains(part) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(theme.accent(mode)).font(.title2)
                        }.frame(minHeight: 53).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(parts.contains(part) ? .isSelected : [])
                }
            }
        }.navigationTitle("Tape check-in")
            .safeAreaInset(edge: .bottom) {
                Button("Start measuring") { values = values.filter { parts.contains($0.key.part) }; go(0) }
                    .buttonStyle(LiftButton()).disabled(parts.isEmpty).padding().background(theme.page(mode))
            }
    }

    private func input(_ site: BodySite) -> some View {
        VStack(spacing: 8) {
            if let point = previous[site] {
                Button {
                    entry = unit.string((unit.fromCentimetres(point.cm) / unit.step).rounded() * unit.step)
                } label: {
                    Text("Last \(unit.label(cm: point.cm)) on \(point.date.formatted(date: .abbreviated, time: .omitted))")
                        .font(.subheadline.weight(.medium))
                }.accessibilityHint("Use last reading")
            }
            HStack {
                adjust(-1, site)
                TextField("0", text: $entry)
                    .keyboardType(.decimalPad).focused($typing).multilineTextAlignment(.trailing)
                    .font(theme.figure(type.isAccessibilitySize ? 32 : 39)).minimumScaleFactor(0.55)
                    .accessibilityLabel("\(site.displayName) in \(unit.symbol)")
                Text(unit.symbol).font(.headline)
                Spacer()
                adjust(1, site)
            }
            HStack(spacing: 14) {
                if only == nil { Button("Back") { go(index - 1) }.frame(minHeight: 44) }
                if only == nil { Button("Skip") { values[site] = nil; go(index + 1) }.frame(minHeight: 44) }
                Button(index == sites.count - 1 ? "Review" : "Next") {
                    if let value = entry.decimal, site.plausibleRange.contains(unit.toCentimetres(value)) { advance() }
                    else { warning = true }
                }.buttonStyle(LiftButton()).disabled((entry.decimal ?? 0) <= 0)
            }
        }.padding(.horizontal, 22).padding(.vertical, 12).background(theme.page(mode))
    }

    private func adjust(_ direction: Double, _ site: BodySite) -> some View {
        Button {
            let base = entry.decimal ?? previous[site].map { unit.fromCentimetres($0.cm) } ?? unit.fromCentimetres(site.plausibleRange.lowerBound)
            entry = unit.string(max(1, (base / unit.step).rounded() + direction) * unit.step)
        } label: {
            Image(systemName: direction < 0 ? "minus" : "plus").font(.title3.bold())
                .frame(width: 52, height: 48).background(ThemeKey(secondary: true))
        }.buttonRepeatBehavior(.enabled)
            .accessibilityLabel("\(direction < 0 ? "Decrease" : "Increase") by \(unit.string(unit.step)) \(unit.symbol)")
    }

    private func advance() {
        guard let current, let value = entry.decimal else { return }
        values[current] = value
        go(index + 1)
    }

    private func go(_ destination: Int) {
        typing = false
        index = destination
        entry = current.flatMap { values[$0] }.map(unit.string) ?? ""
    }

    private var summary: some View {
        LogPage {
            PageHeading("Since your last readings")
            if values.isEmpty { Text("No readings yet. Go back to measure a site.") }
            ForEach(sites) { site in
                if let value = values[site] {
                    Button { if let i = sites.firstIndex(of: site) { go(i) } } label: {
                        AdaptiveRow {
                            Text(site.displayName).font(.headline)
                            Spacer()
                            Text("\(unit.string(value)) \(unit.symbol)").monospacedDigit()
                            TapeDelta(site: site, cm: previous[site].map { unit.toCentimetres(value) - $0.cm }, unit: unit)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("Change reading")
                }
            }
            TextField("Add a note", text: $note, axis: .vertical).textFieldStyle(.roundedBorder)
        }.navigationTitle("Review check-in")
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 18) {
                    Button("Back") { go(sites.count - 1) }
                    Button("Save check-in") {
                        model.logTape(values, note: note.trimmed.isEmpty ? nil : note.trimmed)
                        dismiss()
                    }.buttonStyle(LiftButton()).disabled(values.isEmpty)
                }.padding().background(theme.page(mode))
            }
    }
}
