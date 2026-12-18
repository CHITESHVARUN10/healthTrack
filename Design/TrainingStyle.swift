import SwiftUI
import WatchTrackKit

enum Forge {
    static let chalk = Color(red: 242/255, green: 246/255, blue: 250/255)
    static let iron = Color(red: 23/255, green: 39/255, blue: 60/255)
    static let lapis = Color(red: 38/255, green: 78/255, blue: 199/255)
    static let powder = Color(red: 144/255, green: 202/255, blue: 1)
    static let saffron = Color(red: 1, green: 199/255, blue: 84/255)

    static func accent(_ mode: ColorScheme) -> Color { mode == .dark ? powder : lapis }
    static func ink(_ mode: ColorScheme) -> Color { mode == .dark ? chalk : iron }
    static func page(_ mode: ColorScheme) -> Color { mode == .dark ? .black : chalk }

    static func figure(_ size: CGFloat) -> Font {
        .system(size: size, weight: .heavy).width(.compressed).monospacedDigit()
    }

    static func number(_ value: Double, digits: Int = 2) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)))
    }

    static func time(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        return s < 3600 ? String(format: "%d:%02d", s / 60, s % 60) :
            String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
}

extension CardioMode {
    var symbol: String {
        switch self {
        case .walk: "figure.walk"
        case .run: "figure.run"
        case .sprintIntervals: "bolt.fill"
        case .treadmillWalk: "figure.walk.treadmill"
        case .treadmillRun: "figure.run.treadmill"
        }
    }
}

struct LiftButton: ButtonStyle {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isLuminanceReduced) private var dim
    @Environment(\.dynamicTypeSize) private var type
    var secondary = false

    func makeBody(configuration: Configuration) -> some View {
        let muted = secondary || dim
        let ink = theme.ink(mode)
        let keyInk = theme.id == .thermal || theme.id == .bumperPlate ? Color.white : TrainingTheme.printInk
        let primary = theme.id == .forge ? (mode == .dark ? Forge.iron : Forge.chalk) : keyInk
        configuration.label
            .font(theme.id == .wallTimer ? .custom("BarlowSemiCondensed-Bold", size: 19, relativeTo: .headline) : .headline)
            .foregroundStyle(muted ? ink : primary)
            .frame(maxWidth: .infinity, minHeight: 46)
            .padding(.vertical, type.isAccessibilitySize ? 8 : 0)
            .padding(.horizontal, 4)
            .background {
                if theme.id == .forge {
                    RoundedRectangle(cornerRadius: theme.corner, style: .continuous)
                        .fill(muted ? ink.opacity(0.11) : theme.accent(mode))
                } else { ThemeKey(secondary: muted) }
            }
            .opacity(enabled ? configuration.isPressed ? 0.65 : 1 : 0.45)
            .contentShape(Rectangle())
    }
}

/// One edge per day or rep. In a tempo trace, the tallest edge is the slowest rep.
struct Sleeve: View {
    var count: Int
    var selected: Int?
    var durations: [Double] = []
    @Environment(\.colorScheme) private var mode
    @Environment(\.isLuminanceReduced) private var dim

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let steel = Forge.ink(mode)
            let inset = min(w * 0.17, h * 0.72)
            let pitch = min(h * 0.39, (w - inset * 2) / CGFloat(max(1, count)))
            let origin = (w - pitch * CGFloat(count)) / 2
            func block(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ color: Color, _ radius: CGFloat) {
                let rect = CGRect(x: x, y: y, width: width, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(color))
            }
            block(0, h * 0.435, w, h * 0.13, steel.opacity(0.65), 2)
            block(origin - inset * 0.52, h * 0.34, w - origin + inset * 0.52, h * 0.32, steel, 3)
            block(origin - inset * 0.52, h * 0.39, w - origin + inset * 0.52, h * 0.045, Forge.powder.opacity(0.65), 1)
            block(origin - inset * 0.52, h * 0.26, inset * 0.4, h * 0.48, steel, 2)
            let longest = max(durations.max() ?? 1, 0.01)
            for i in 0..<count {
                let chosen = i == selected
                let ratio = durations.indices.contains(i) ? durations[i] / longest : (chosen || selected == nil ? 1.0 : 0.79)
                let height = h * max(0.15, ratio)
                let x = origin + CGFloat(i) * pitch
                let y = (h - height) / 2
                let plate = chosen ? Forge.saffron : Forge.accent(mode)
                let r = pitch * 0.19
                block(x, y, pitch * 0.92, height, Forge.iron, r)
                block(x, y, pitch * 0.79, height, plate, r)
                block(x + pitch * 0.12, y + height * 0.08, pitch * 0.1, height * 0.84, .white.opacity(0.37), r)
                for edge in [0.14, 0.82] {
                    block(x, y + height * edge, pitch * 0.79, height * 0.04, Forge.iron.opacity(0.32), 0)
                }
            }
        }
        .opacity(dim ? 0.42 : 1)
        .accessibilityHidden(true)
    }
}

struct RepReadout: View {
    @Environment(\.trainingTheme) private var theme
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.isLuminanceReduced) private var dim
    var body: some View {
        VStack(spacing: 0) {
            Text("\(count)")
                #if os(watchOS)
                .font(theme.figure(66))
                #else
                .font(theme.figure(80))
                #endif
                .lineLimit(1).minimumScaleFactor(0.55)
                .displayInk(large: true)
                .contentTransition(.numericText(value: Double(count)))
                .animation(reduce || dim ? nil : .snappy(duration: 0.18), value: count)
                .accessibilityLabel("\(count) reps")
            if !dim {
                if theme.id == .forge { Sleeve(count: count, selected: count - 1).frame(maxWidth: 170).frame(height: 18) }
                else { RepProgress(durations: Array(repeating: 1, count: count)) }
            }
        }
    }
}

struct RestClock: View {
    @Environment(\.trainingTheme) private var theme
    let end: Date
    @Environment(\.isLuminanceReduced) private var dim

    var body: some View {
        TimelineView(.periodic(from: .now, by: dim ? 60 : 1)) { tick in
            Text(Forge.time(ceil(end.timeIntervalSince(tick.date))))
                .font(theme.figure(56)).displayInk(rest: true, large: true).minimumScaleFactor(0.6).lineLimit(1)
                .accessibilityLabel("Rest remaining, \(Forge.time(ceil(end.timeIntervalSince(tick.date))))")
        }
    }
}

struct HeartReading: View {
    let bpm: Double?
    var body: some View {
        Label(bpm.map { Forge.number($0, digits: 0) } ?? "–", systemImage: "heart.fill")
            .monospacedDigit()
            .accessibilityLabel(bpm.map { "\(Int($0)) beats per minute" } ?? "Waiting for heart rate")
    }
}

struct SprintRows: View {
    let intervals: [CardioInterval]
    var body: some View {
        ForEach(intervals.indices.reversed(), id: \.self) { i in
            let interval = intervals[i]
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Sprint \(i + 1)").bold()
                    Spacer()
                    Text(Forge.time(interval.duration))
                }
                Text("\(Int(interval.distanceMeters)) m at up to \(Forge.number(interval.peakSpeed * 3.6, digits: 1)) km/h")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// The wrist uses the same iron, chalk and plate colours as the phone. Keep
/// watch geometry here so changing a typeface or control shape is a single edit.
enum WatchTheme {
    static let field = Forge.page(.dark)
    static let ink = Forge.ink(.dark)
    static let detail = ink.opacity(0.78)
    static let action = Forge.accent(.dark)
    static let plate = Forge.saffron
    static let surface = Forge.iron
    static let warning = Color(red: 1, green: 0.58, blue: 0.55)
    static let lowPower = ink.opacity(0.68)
    static let pressed = 0.68
    static let disabled = 0.45

    static let title = Font.headline
    static let reading = Font.body.weight(.semibold).monospacedDigit()
    static let note = Font.footnote.weight(.medium).monospacedDigit()
    static let small = Font.caption2.weight(.semibold)
    static let daySize: CGFloat = 36
    static let repSize: CGFloat = 84
    static let clockSize: CGFloat = 60
    static let valueSize: CGFloat = 48
    static let day = Forge.figure(daySize)
    static let count = Forge.figure(76)
    static let clock = Forge.figure(clockSize)
    static let value = Forge.figure(valueSize)
    static let split = Forge.figure(30)
    static let scale: CGFloat = 0.72
    static let figureScale: CGFloat = 0.5

    static let flush: CGFloat = 0
    static let tight: CGFloat = 2
    static let gap: CGFloat = 5
    static let space: CGFloat = 9
    static let section: CGFloat = 14
    static let touch: CGFloat = 44
    static let corner: CGFloat = 16
    static let sleeve: CGFloat = 31
    static let trace: CGFloat = 19
    static let barWidth: CGFloat = 130
    static let landing = Animation.snappy(duration: 0.18)
    static let inset: CGFloat = 8
    static let status: CGFloat = 38
    static let halfBar: CGFloat = 80
}

struct WristButton: ButtonStyle {
    @Environment(\.trainingTheme) private var theme
    enum Role { case primary, secondary, quiet, destructive }
    var role: Role = .primary
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isLuminanceReduced) private var dim

    private var foreground: Color {
        if dim { return WatchTheme.lowPower }
        switch role {
        case .primary: return theme.id == .thermal ? .white : theme.id == .forge ? WatchTheme.surface : .black
        case .destructive: return WatchTheme.warning
        default: return WatchTheme.ink
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(WatchTheme.title)
            .lineLimit(2).minimumScaleFactor(WatchTheme.scale)
            .multilineTextAlignment(.center)
            .foregroundStyle(foreground)
            .padding(.horizontal, WatchTheme.gap)
            .frame(maxWidth: .infinity, minHeight: WatchTheme.touch)
            .background {
                if role != .quiet && !dim {
                    if theme.id == .forge {
                        RoundedRectangle(cornerRadius: WatchTheme.corner, style: .continuous)
                            .fill(role == .primary ? theme.action : WatchTheme.surface)
                    } else { ThemeKey(secondary: role != .primary, wrist: true) }
                }
            }
            .contentShape(Rectangle())
            .opacity(enabled ? configuration.isPressed ? WatchTheme.pressed : 1 : WatchTheme.disabled)
    }
}
