import SwiftUI
import WatchTrackKit

enum WorkoutFormat {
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
        let primary = theme.id == .imprint ? Color.white : TrainingTheme.midnight
        let font: Font = theme.id == .switchback ? .custom("Jersey10-Regular", size: 25, relativeTo: .headline) : .imprint(18, .bold)
        configuration.label
            .font(font)
            .minimumScaleFactor(0.8)
            .foregroundStyle(muted ? ink : primary)
            .frame(maxWidth: .infinity, minHeight: theme.id == .imprint ? 58 : 52)
            .padding(.vertical, type.isAccessibilitySize ? 8 : 0)
            .padding(.horizontal, 4)
            .background { ThemeKey(secondary: muted) }
            .opacity(enabled ? configuration.isPressed ? 0.65 : 1 : 0.45)
            .contentShape(Rectangle())
    }
}

struct HeartReading: View {
    let bpm: Double?
    var body: some View {
        Label(bpm.map { WorkoutFormat.number($0, digits: 0) } ?? "–", systemImage: "heart.fill")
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
                    Text(WorkoutFormat.time(interval.duration))
                }
                Text("\(Int(interval.distanceMeters)) m at up to \(WorkoutFormat.number(interval.peakSpeed * 3.6, digits: 1)) km/h")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

enum WatchTheme {
    static let field = Color.black
    static let ink = Color(rgb: 0xF2F6FA)
    static let detail = ink.opacity(0.78)
    static let surface = TrainingTheme.midnight
    static let warning = Color(red: 1, green: 0.58, blue: 0.55)
    static let lowPower = ink.opacity(0.68)
    static let disabled = 0.45

    static let title = Font.headline.weight(.bold)
    static let reading = Font.body.weight(.semibold).monospacedDigit()
    static let note = Font.footnote.weight(.medium).monospacedDigit()
    static let label = Font.caption.weight(.semibold)
    static let icon = Font.title3.bold()
    static let display: CGFloat = 112
    static let clock: CGFloat = 78
    static let dial: CGFloat = 65
    static let heading: CGFloat = 43
    static let minor: CGFloat = 28
    static let scale: CGFloat = 0.72
    static let figureScale: CGFloat = 0.38
    static let status: CGFloat = 38
    static let badge: CGFloat = 54
    static let touch: CGFloat = 44
    static let inset: CGFloat = 11
    static let flush: CGFloat = 0
    static let tight: CGFloat = 2
    static let gap: CGFloat = 5
    static let space: CGFloat = 9
    static let section: CGFloat = 14
    static let sleeve: CGFloat = 31
    static let trace: CGFloat = 19
    static let barWidth: CGFloat = 130
    static let landing = Animation.snappy(duration: 0.18)
}
