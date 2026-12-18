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
    @Environment(\.colorScheme) private var mode
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isLuminanceReduced) private var dim
    @Environment(\.dynamicTypeSize) private var type
    var secondary = false

    func makeBody(configuration: Configuration) -> some View {
        let muted = secondary || dim
        configuration.label
            .font(.headline)
            .foregroundStyle(muted ? Forge.ink(mode) : mode == .dark ? Forge.iron : Forge.chalk)
            .frame(maxWidth: .infinity, minHeight: 46)
            .padding(.vertical, type.isAccessibilitySize ? 8 : 0)
            .padding(.horizontal, 4)
            .background(muted ? Forge.ink(mode).opacity(0.11) : Forge.accent(mode),
                        in: RoundedRectangle(cornerRadius: 15, style: .continuous))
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
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.isLuminanceReduced) private var dim
    var body: some View {
        VStack(spacing: 0) {
            Text("\(count)")
                #if os(watchOS)
                .font(Forge.figure(66))
                #else
                .font(Forge.figure(80))
                #endif
                .lineLimit(1).minimumScaleFactor(0.55)
                .contentTransition(.numericText(value: Double(count)))
                .animation(reduce || dim ? nil : .snappy(duration: 0.18), value: count)
                .accessibilityLabel("\(count) reps")
            if !dim { Sleeve(count: count, selected: count - 1).frame(maxWidth: 170).frame(height: 18) }
        }
    }
}

struct RestClock: View {
    let end: Date
    @Environment(\.isLuminanceReduced) private var dim

    var body: some View {
        TimelineView(.periodic(from: .now, by: dim ? 60 : 1)) { tick in
            Text(Forge.time(ceil(end.timeIntervalSince(tick.date))))
                .font(Forge.figure(56)).minimumScaleFactor(0.6).lineLimit(1)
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
