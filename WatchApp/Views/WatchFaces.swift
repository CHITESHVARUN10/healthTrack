import SwiftUI
import WatchTrackKit

typealias W = WatchTheme

extension View {
    func glance(_ font: Font = W.reading) -> some View {
        self.font(font).lineLimit(1).minimumScaleFactor(W.scale)
    }

    func fitLine(_ font: Font = W.reading) -> some View {
        self.font(font).lineLimit(1).minimumScaleFactor(0.52)
    }

    func instrumentPage() -> some View {
        modifier(InstrumentInsets())
    }
}

private struct InstrumentInsets: ViewModifier {
    @Environment(\.trainingTheme) private var theme
    func body(content: Content) -> some View {
        content.padding(.horizontal, theme.id == .imprint ? Wrist.inset : W.section)
            .padding(.bottom, theme.id == .imprint ? Wrist.bottom : W.section)
            .ignoresSafeArea(.container, edges: .vertical)
            .containerBackground(W.field, for: .tabView)
    }
}

/// Align the context with the system clock. Keep a short status word here,
/// with longer exercise names on a full-width line below it.
struct IndexLine: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.isLuminanceReduced) private var dim
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).glance(theme.id == .imprint ? .system(size: 16, weight: .semibold) : W.title)
            .foregroundStyle(dim ? W.lowPower : theme.action)
            .padding(.leading, W.gap)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: theme.id == .imprint ? Wrist.status : W.status, alignment: .bottomLeading)
            .padding(.trailing, W.badge)
            .padding(.bottom, W.gap)
            .accessibilityAddTraits(.isHeader)
    }
}

struct Reading: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.isLuminanceReduced) private var dim
    let value: String
    var unit = ""
    var size = W.clock

    init(_ value: String, _ unit: String = "", size: CGFloat = W.clock) {
        self.value = value
        self.unit = unit
        self.size = size
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: W.space) {
            Text(value).font(theme.figure(size)).lineLimit(1).minimumScaleFactor(W.figureScale)
                .foregroundStyle(dim ? W.lowPower : theme.work)
            if !unit.isEmpty {
                Text(unit).glance(W.title).foregroundStyle(dim ? W.lowPower : W.detail)
                    .layoutPriority(1)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }
}

struct MetricLine: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    let name: String
    let value: String
    var body: some View {
        if theme.id == .imprint && type.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(W.note).foregroundStyle(Wrist.secondary)
                Text(value).fitLine(W.reading).bold()
            }.accessibilityElement(children: .combine)
        } else {
            HStack(spacing: W.gap) {
                Text(name).foregroundStyle(W.detail)
                Spacer(minLength: W.flush)
                Text(value).bold().monospacedDigit().layoutPriority(1)
            }.fitLine().accessibilityElement(children: .combine)
        }
    }
}

struct PulseLine: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.isLuminanceReduced) private var dim
    let bpm: Double?
    let profile: AthleteProfile
    var peak: Double?

    var body: some View {
        HStack(spacing: W.gap) {
            Image(systemName: "heart.fill").font(W.note).foregroundStyle(dim ? W.lowPower : theme.heart)
            if let bpm {
                let rate = Int(bpm.rounded())
                Text("\(rate)").bold().accessibilityLabel("\(rate) beats per minute")
                Spacer(minLength: W.flush)
                if let peak {
                    let drop = max(0, Int(peak.rounded()) - rate)
                    Text(drop > 0 ? "Down \(drop) bpm" : "Peak \(rate) bpm").fitLine(W.note)
                        .accessibilityLabel("Down \(drop) beats per minute from peak during rest")
                } else {
                    // Same reserve floor as Effort. These are estimates, not Health zones.
                    let reserve = max(profile.maxHeartRate() - profile.restingHeartRate, 40)
                    let zone = min(5, max(1, Int((bpm - profile.restingHeartRate) * 10 / reserve) - 4))
                    Text("Heart zone \(zone)").fitLine(W.note).accessibilityLabel("Estimated heart zone \(zone)")
                }
            } else { Text("Finding pulse…") }
        }.fitLine().accessibilityElement(children: .combine)
    }
}

/// The entire row is tappable, including the space between text and symbol.
struct ActionLine: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.isEnabled) private var enabled
    let title: String
    let symbol: String
    var destructive = false

    var body: some View {
        if theme.id == .imprint {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 14, weight: .bold)).accessibilityHidden(true)
                Text(title).fitLine(W.title)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: W.touch)
            .foregroundStyle(destructive ? W.warning : TrainingTheme.midnight)
            .background(destructive ? W.warning.opacity(0.15) : TrainingTheme.lilac, in: Capsule())
            .opacity(enabled ? 1 : W.disabled)
            .contentShape(Rectangle())
        } else if !destructive {
            Label(title, systemImage: symbol)
                .fitLine(theme.heading(22))
                .foregroundStyle(TrainingTheme.midnight)
                .frame(maxWidth: .infinity, minHeight: W.touch)
                .background { ThemeKey(secondary: false, wrist: true) }
                .opacity(enabled ? 1 : W.disabled)
                .contentShape(Rectangle())
        } else {
            let color = W.warning
            HStack(spacing: W.gap) {
                Text(title).glance(W.reading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: symbol).font(W.title)
                    .foregroundStyle(color)
                    .frame(width: W.touch, height: W.touch)
                    .background(color.opacity(0.18), in: Circle())
                    .accessibilityHidden(true)
            }.foregroundStyle(W.warning)
                .opacity(enabled ? 1 : W.disabled)
                .contentShape(Rectangle())
        }
    }
}

struct IndexRow: View {
    @Environment(\.trainingTheme) private var theme
    let title: String
    var detail: String?
    var symbol: String?
    var number: Int?
    var selected = false
    var completed = false
    var tally: Int?
    var navigates = false
    var isExercise = false

    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if theme.id == .imprint { imprintRow } else { trailRow }
    }

    private var imprintRow: some View {
        // A lift opens immediately. Reserve the chevron for navigation, and
        // let long exercise names use the whole row on narrow screens.
        let showIcon = symbol != nil && !isExercise && !type.isAccessibilitySize
        let marked = selected || completed
        return HStack(spacing: 6) {
            if showIcon, let symbol {
                Image(systemName: symbol).font(.system(size: 17, weight: .medium))
                    .frame(width: 20).foregroundStyle(theme.action).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(W.ink)
                if let detail { Text(detail).font(W.note).foregroundStyle(Wrist.secondary) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if marked {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 16))
                    .foregroundStyle(TrainingTheme.mint).accessibilityLabel(completed ? "Completed" : "Selected")
            } else if navigates || tally != nil {
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Wrist.secondary).accessibilityHidden(true)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(minHeight: 46)
        .background(selected ? TrainingTheme.lilac.opacity(0.22) : Wrist.tile, in: RoundedRectangle(cornerRadius: 17))
        .contentShape(Rectangle()).accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var trailRow: some View {
        HStack(spacing: W.space) {
            Group {
                if completed { Image(systemName: "checkmark.circle.fill").accessibilityLabel("Completed") }
                else if let tally {
                    let n = min(10, tally)
                    TrainingMarks(values: (0..<n).map { $0 == n - 1 ? 1 : 0.75 })
                        .frame(height: W.trace)
                } else if let number {
                    Text("\(number)").font(theme.heading(W.minor)).accessibilityLabel("Day \(number)")
                } else if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
            }.font(W.icon).frame(width: W.minor).foregroundStyle(completed ? theme.plate : theme.action)
            VStack(alignment: .leading, spacing: W.tight) {
                Text(title).font(W.reading).foregroundStyle(W.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail).font(W.note).foregroundStyle(W.detail)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: W.flush)
            if selected {
                Image(systemName: "checkmark").foregroundStyle(theme.plate)
            } else if tally != nil {
                Image(systemName: "chevron.right").font(W.label).foregroundStyle(W.detail)
            }
        }.multilineTextAlignment(.leading).frame(minHeight: W.touch)
            .padding(.vertical, W.gap)
            .contentShape(Rectangle()).accessibilityElement(children: .combine)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct WatchColumn<Content: View>: View {
    @Environment(\.trainingTheme) private var theme
    @ViewBuilder let content: () -> Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: W.gap, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, theme.id == .imprint ? 6 : W.inset).padding(.bottom, W.section)
        }.buttonStyle(.plain)
    }
}

/// The theme marks are the scale itself. An unlit slice is still drawn, so
/// the number of slices remaining is readable in monochrome.
struct ScaleTrack: View {
    enum Mode { case week, effort, dial }
    @Environment(\.trainingTheme) private var theme
    @Environment(\.isLuminanceReduced) private var dim
    var mode: Mode
    var values: [Bool]
    var pointer: Int?
    var phase = 0

    var body: some View {
        Canvas { context, size in
            let pitch = size.width / CGFloat(max(values.count, 1))
            let gap = min(W.tight, pitch * 0.24)
            for (i, on) in values.enumerated() {
                let marked = i == pointer
                let color = marked ? theme.plate : theme.action
                let fill = dim ? W.lowPower : color
                let h = size.height * (marked ? 1 : mode == .dial ? (i + phase).isMultiple(of: 5) ? 0.7 : 0.36 : on ? 0.8 : 0.33)
                let rect = CGRect(x: CGFloat(i) * pitch + gap / 2, y: (size.height - h) / 2,
                                  width: pitch - gap, height: h)
                let corner: CGFloat = theme.id == .switchback ? 0 : min(3, pitch / 4)
                let path = Path(roundedRect: rect, cornerRadius: corner)
                context.fill(path, with: .color(marked || on ? fill : W.ink.opacity(0.32)))
            }
        }.accessibilityHidden(true)
    }
}

struct WorkoutPages<Controls: View, Metrics: View, Details: View>: View {
    @Environment(\.isLuminanceReduced) private var dim
    @Environment(\.trainingTheme) private var theme
    @State private var page = 1
    @ViewBuilder let controls: () -> Controls
    @ViewBuilder let metrics: () -> Metrics
    @ViewBuilder let details: () -> Details

    var body: some View {
        if dim {
            metrics().padding(.horizontal, theme.id == .imprint ? Wrist.inset : W.section)
                .padding(.bottom, theme.id == .imprint ? Wrist.bottom : W.section)
                .ignoresSafeArea(.container, edges: .vertical).foregroundStyle(W.lowPower)
        } else {
            TabView(selection: $page) {
                controls().instrumentPage().tag(0)
                metrics().instrumentPage()
                    .accessibilityHint("Swipe down for controls or up for details.")
                    .tag(1)
                details().containerBackground(W.field, for: .tabView).tag(2)
            }.tabViewStyle(.verticalPage)
        }
    }
}

struct EndWorkout: View {
    @State private var confirm = false
    @State private var ending = false
    var losesSet = false
    let end: () async -> Void

    var body: some View {
        Button { confirm = true } label: {
            ActionLine(title: ending ? "Ending…" : "End workout", symbol: "stop.fill", destructive: true)
        }.buttonStyle(.plain).disabled(ending)
            .confirmationDialog("End workout?", isPresented: $confirm, titleVisibility: .visible) {
                Button("End workout", role: .destructive) {
                    guard !ending else { return }
                    ending = true
                    Task { await end() }
                }
            } message: {
                Text(losesSet ? "The current set won’t be saved." : "Your saved workout will appear in History.")
            }
    }
}
