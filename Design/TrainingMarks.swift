import SwiftUI

/// One normalized column per session or rep.
struct TrainingMarks: View {
    @Environment(\.trainingTheme) private var theme
    let values: [Double]
    var selected: Int?

    var body: some View {
        Canvas { context, size in
            guard !values.isEmpty else { return }
            let pitch = size.width / CGFloat(values.count)
            let width = pitch * 0.82
            for (i, value) in values.enumerated() {
                let height = size.height * min(1, max(0.04, value))
                let x = pitch * CGFloat(i) + (pitch - width) / 2
                let rect = CGRect(x: x, y: size.height - height, width: width, height: height)
                let chosen = i == selected
                switch theme.id {
                case .imprint:
                    let shade = Gradient(colors: [chosen ? .orange : TrainingTheme.iris, Color(rgb: 0x50BEFF)])
                    context.fill(Path(roundedRect: rect, cornerRadius: width / 2),
                                 with: .linearGradient(shade, startPoint: CGPoint(x: x, y: rect.minY),
                                                       endPoint: CGPoint(x: x, y: rect.maxY)))
                case .switchback:
                    let step = max(4, min(width, 9))
                    for y in stride(from: rect.maxY, to: rect.minY, by: -step) {
                        let tile = CGRect(x: x, y: max(rect.minY, y - step), width: width, height: min(step - 1, y - rect.minY))
                        context.fill(Path(tile), with: .color(chosen || y - step <= rect.minY ? TrainingTheme.gold : TrainingTheme.mint))
                    }
                }
            }
        }.accessibilityHidden(true)
    }
}

struct DayMark: View {
    @Environment(\.trainingTheme) private var theme
    let count: Int
    let index: Int

    var body: some View {
        switch theme.id {
        case .imprint:
            ImprintBloom(count: max(6, count), selected: index)
        case .switchback:
            TrailScene(progress: Double(index + 1) / Double(max(1, count))).clipShape(PixelKey())
        }
    }
}
