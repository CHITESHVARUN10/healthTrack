import SwiftUI
import WatchTrackKit

/// One shape per rep or session. Values are normalized heights, heat is
/// independent of height so a falling effort score can appear at a higher load.
struct TrainingMarks: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.isLuminanceReduced) private var dim
    let values: [Double]
    var heat: [Double] = []
    var reps = false
    var selected: Int?

    var body: some View {
        if theme.id == .forge {
            Sleeve(count: values.count, selected: selected ?? values.indices.last, durations: values)
        } else if reps && theme.id == .bumperPlate {
            ZStack {
                Rectangle().fill(WatchTheme.detail.opacity(0.6)).frame(height: WatchTheme.gap)
                HStack(spacing: WatchTheme.tight) {
                    ForEach(values.indices, id: \.self) { index in
                        RoundedRectangle(cornerRadius: WatchTheme.tight)
                            .fill(TrainingTheme.plates[(index / 2) % 4])
                            .frame(maxWidth: WatchTheme.space)
                            .transition(reduce || dim ? .identity : .move(edge: .trailing))
                    }
                }.padding(.horizontal, WatchTheme.section)
            }.clipped().animation(reduce || dim ? nil : WatchTheme.landing, value: values.count)
                .accessibilityHidden(true)
        } else {
            Canvas { context, size in
                let n = reps && theme.id == .meetPoster ? max(10, values.count) : values.count
                guard n > 0 else { return }
                let pitch = size.width / CGFloat(n)
                let width = pitch * (theme.id == .wallTimer ? 0.89 : 0.82)
                for i in 0..<n {
                    let active = i < values.count
                    let value = active ? min(1, max(0.04, values[i])) : 0
                    let height = size.height * value
                    let x = pitch * CGFloat(i) + (pitch - width) / 2
                    let rect = CGRect(x: x, y: size.height - height, width: width, height: height)
                    let chosen = i == selected
                    switch theme.id {
                    case .forge: break
                    case .bumperPlate:
                        let color = TrainingTheme.plates[min(3, Int((1 - value) * 4))]
                        let plate = Path(roundedRect: rect, cornerRadius: min(5, width / 5))
                        context.fill(plate, with: .color(color))
                        context.stroke(plate, with: .color(TrainingTheme.rubber.opacity(0.55)), lineWidth: chosen ? 2 : 1)
                    case .thermal:
                        let level = heat.indices.contains(i) ? heat[i] : value
                        let bar = Path(roundedRect: rect, cornerRadius: min(7, width / 4))
                        context.fill(bar, with: .color(TrainingTheme.temperature(level)))
                        if chosen { context.stroke(bar, with: .color(.white), lineWidth: 1.5) }
                    case .meetPoster:
                        if reps {
                            let block = Path(CGRect(x: x, y: size.height * 0.4, width: width, height: size.height * 0.32))
                            if active { context.fill(block, with: .color(TrainingTheme.pink)) }
                            else { context.stroke(block, with: .color(TrainingTheme.pink), lineWidth: 1) }
                        } else if chosen {
                            context.fill(Path(rect), with: .color(TrainingTheme.pink))
                        } else {
                            Self.dots(in: rect, color: TrainingTheme.pink, pitch: min(5, width / 2), context: &context)
                        }
                    case .wallTimer:
                        let columns = max(1, Int(width / 5))
                        let step = width / CGFloat(columns)
                        let rows = max(1, Int(size.height / max(3, step)))
                        let dy = size.height / CGFloat(rows)
                        for row in 0..<rows {
                            let lit = row < max(1, Int((Double(rows) * value).rounded()))
                            for column in 0..<columns {
                                let dot = CGRect(x: x + CGFloat(column) * step, y: size.height - CGFloat(row + 1) * dy,
                                                 width: step * 0.7, height: dy * 0.7)
                                context.fill(Path(roundedRect: dot, cornerRadius: 0.7),
                                             with: .color(lit ? chosen ? TrainingTheme.cyan : TrainingTheme.amber : TrainingTheme.steel))
                            }
                        }
                    }
                }
            }.accessibilityHidden(true)
        }
    }

    static func dots(in box: CGRect, color: Color, pitch: CGFloat, context: inout GraphicsContext) {
        let step = max(1, pitch)
        let diameter = step * 0.56
        var path = Path()
        for x in stride(from: box.minX, to: box.maxX, by: step) {
            for y in stride(from: box.maxY - diameter, through: box.minY, by: -step) {
                path.addEllipse(in: CGRect(x: x, y: y, width: diameter, height: diameter))
            }
        }
        context.fill(path, with: .color(color))
    }
}

struct Halftone: View {
    var body: some View {
        Canvas { context, size in
            TrainingMarks.dots(in: CGRect(origin: .zero, size: size), color: TrainingTheme.blue,
                               pitch: 6, context: &context)
        }.clipShape(Circle()).accessibilityHidden(true)
    }
}

struct RepProgress: View {
    @Environment(\.trainingTheme) private var theme
    let durations: [Double]

    var body: some View {
        let longest = max(0.01, durations.max() ?? 1)
        let fastest = durations.min() ?? 0
        let levels = durations.map { min(1, ($0 - fastest) / max(0.5, longest - fastest) + 0.12) }
        TrainingMarks(values: durations.map { $0 / longest }, heat: levels, reps: true)
            .frame(maxWidth: WatchTheme.barWidth)
            .frame(height: theme.id == .forge ? WatchTheme.trace : Self.band)
    }

    /// The wrist gives every point it can to the count, so the marks get a slimmer band there.
    #if os(watchOS)
    private static let band: CGFloat = 22
    #else
    private static let band = WatchTheme.sleeve
    #endif
}

struct DayMark: View {
    @Environment(\.trainingTheme) private var theme
    let count: Int
    let index: Int
    var body: some View {
        switch theme.id {
        case .forge: Sleeve(count: count, selected: index).rotationEffect(.degrees(-9))
        case .bumperPlate:
            ZStack {
                Rectangle().fill(TrainingTheme.rubber).frame(height: 9)
                HStack(spacing: 3) {
                    ForEach(0..<3) { i in
                        RoundedRectangle(cornerRadius: 6).fill(theme.day(index + i))
                            .frame(width: 17, height: CGFloat(72 - i * 11))
                    }
                }
            }
        case .thermal: EmptyView()
        case .meetPoster: Halftone().opacity(0.55)
        case .wallTimer: Text("D\(index + 1)").font(theme.figure(43)).displayInk().lineLimit(1).minimumScaleFactor(0.5)
        }
    }
}
