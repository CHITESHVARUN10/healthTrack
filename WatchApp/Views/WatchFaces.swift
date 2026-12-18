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
        self.padding(.horizontal, W.section)
            .padding(.bottom, W.section)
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
        Text(text).glance(W.title)
            .foregroundStyle(dim ? W.lowPower : theme.action)
            .padding(.leading, W.gap)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: W.status, alignment: .bottomLeading)
            .padding(.trailing, W.badge)
            .padding(.bottom, W.gap)
            .accessibilityAddTraits(.isHeader)
    }
}

struct Reading: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.isLuminanceReduced) private var dim
    let value: String
    var unit = ""
    var size = W.clock
    var rest = false
    var count: Int?

    init(_ value: String, _ unit: String = "", size: CGFloat = W.clock, rest: Bool = false, count: Int? = nil) {
        self.value = value
        self.unit = unit
        self.size = size
        self.rest = rest
        self.count = count
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: W.space) {
            Text(value).font(theme.figure(size)).lineLimit(1).minimumScaleFactor(W.figureScale)
                .displayInk(rest: rest, large: true)
                .foregroundStyle(dim ? W.lowPower : theme.work)
                .contentTransition(.numericText(value: Double(count ?? 0)))
                .animation(reduce || dim || count == nil ? nil : W.landing, value: count)
            if !unit.isEmpty {
                Text(unit).glance(W.title).foregroundStyle(dim ? W.lowPower : W.detail)
                    .layoutPriority(1)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }
}

struct MetricLine: View {
    let name: String
    let value: String
    var body: some View {
        HStack(spacing: W.gap) {
            Text(name).foregroundStyle(W.detail)
            Spacer(minLength: W.flush)
            Text(value).bold().monospacedDigit().layoutPriority(1)
        }.fitLine().accessibilityElement(children: .combine)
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

/// An open label and a single, thumb-sized circular target. The entire row
/// shares the same hit region, including the space between text and symbol.
struct ActionLine: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.isEnabled) private var enabled
    let title: String
    let symbol: String
    var destructive = false

    var body: some View {
        let color = destructive ? W.warning : theme.action
        HStack(spacing: W.gap) {
            Text(title).glance(destructive ? W.reading : W.title)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: symbol).font(W.title)
                .foregroundStyle(destructive ? color : W.field)
                .frame(width: W.touch, height: W.touch)
                .background(destructive ? color.opacity(0.18) : color, in: Circle())
                .accessibilityHidden(true)
        }.foregroundStyle(destructive ? W.warning : W.ink)
            .opacity(enabled ? 1 : W.disabled)
            .contentShape(Rectangle())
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

    var body: some View {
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
    @ViewBuilder let content: () -> Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: W.gap, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, W.inset).padding(.bottom, W.section)
        }.buttonStyle(.plain)
    }
}

/// The theme marks are the scale itself. An unlit slice is still drawn, so
/// the number of slices remaining is readable in monochrome.
struct ScaleTrack: View {
    enum Mode { case remaining, week, effort, dial }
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
                let fraction = Double(i + 1) / Double(values.count)
                let color: Color = switch theme.id {
                case .forge: marked ? theme.plate : theme.action
                case .bumperPlate: TrainingTheme.plates[(i / 2) % 4]
                case .thermal: TrainingTheme.temperature(0.18 + fraction * 0.82)
                case .meetPoster: marked ? theme.action : TrainingTheme.pink
                case .wallTimer: mode == .remaining ? TrainingTheme.red : theme.action
                }
                let fill = dim ? W.lowPower : color
                let h = size.height * (marked ? 1 : mode == .dial ? (i + phase).isMultiple(of: 5) ? 0.7 : 0.36 : on ? 0.8 : 0.33)
                let rect = CGRect(x: CGFloat(i) * pitch + gap / 2, y: (size.height - h) / 2,
                                  width: pitch - gap, height: h)
                if theme.id == .meetPoster && on && !marked && mode != .dial {
                    TrainingMarks.dots(in: rect, color: fill, pitch: min(4, pitch / 2), context: &context)
                } else {
                    let corner: CGFloat = theme.id == .wallTimer || theme.id == .meetPoster ? 0 : min(3, pitch / 4)
                    let path = Path(roundedRect: rect, cornerRadius: corner)
                    context.fill(path, with: .color(marked || on ? fill : W.ink.opacity(0.32)))
                }
            }
        }.accessibilityHidden(true)
    }
}

struct WorkoutPages<Controls: View, Metrics: View, Details: View>: View {
    @Environment(\.isLuminanceReduced) private var dim
    @State private var page = 1
    @ViewBuilder let controls: () -> Controls
    @ViewBuilder let metrics: () -> Metrics
    @ViewBuilder let details: () -> Details

    var body: some View {
        if dim {
            metrics().padding(.horizontal, W.section).padding(.bottom, W.section)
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
