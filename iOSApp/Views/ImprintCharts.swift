import SwiftUI

/// Both plots use one horizontal hit area, including the gaps between marks.
/// The reading stays selected when the finger lifts.
private struct PlotSelection: ViewModifier {
    let data: [Sample]
    let inset: CGFloat
    @Binding var selected: Date?
    let description: SeriesDescription

    func body(content: Content) -> some View {
        content.overlay {
            GeometryReader { proxy in
                let width = proxy.size.width
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { point in select(point.x, width) }
                    .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { drag in
                        if abs(drag.translation.width) > abs(drag.translation.height) {
                            select(drag.location.x, width)
                        }
                    })
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(description.title)
        .accessibilityValue(accessibleReading)
        .accessibilityAdjustableAction { direction in
            let i = data.firstIndex { $0.date == selected } ?? data.count - 1
            let next = i + (direction == .increment ? 1 : -1)
            if data.indices.contains(next) { selected = data[next].date }
        }
        .accessibilityChartDescriptor(description)
        .sensoryFeedback(.selection, trigger: selected) { old, new in old != new && new != nil }
    }

    private var accessibleReading: String {
        guard let point = data.first(where: { $0.date == selected }) ?? data.last else { return "" }
        let value = description.pace ? WorkoutFormat.time(point.value) : WorkoutFormat.number(point.value)
        return "\(point.date.formatted(date: .abbreviated, time: .omitted)), \(value) \(description.unit)"
    }

    private func select(_ x: CGFloat, _ width: CGFloat) {
        guard !data.isEmpty else { return }
        let fraction = (x / max(1, width) - inset) / max(0.001, 1 - inset * 2)
        let i = Int((fraction * CGFloat(data.count - 1)).rounded())
        selected = data[min(data.count - 1, max(0, i))].date
    }
}

struct ImprintTrace: View {
    @Environment(\.colorScheme) private var mode
    let series: SeriesDescription
    @Binding var selected: Date?
    private var data: [Sample] { series.data }

    var body: some View {
        if let first = data.first, let last = data.last {
            VStack(spacing: 12) {
                Canvas { context, size in
                    context.scaleBy(x: size.width / 340, y: size.height / 197)
                    draw(in: &context)
                }.frame(height: 163)
                    .modifier(PlotSelection(data: data, inset: 14 / 340, selected: $selected, description: series))
                HStack {
                    Text(first.date.formatted(.dateTime.day().month(.abbreviated)))
                    Spacer()
                    if data.count > 1 { Text(last.date.formatted(.dateTime.day().month(.abbreviated))) }
                }.font(.imprint(13, .medium)).foregroundStyle(Color.printMuted)
            }.padding(.vertical, 6)
        }
    }

    private func draw(in context: inout GraphicsContext) {
        let values = data.map(\.value)
        guard let low = values.min(), let high = values.max() else { return }
        let step = 312 / Double(max(data.count - 1, 1))
        let points = values.enumerated().map { i, value in
            CGPoint(x: values.count == 1 ? 170 : 14 + step * Double(i),
                    y: high == low ? 93 : 155 - 124 * (value - low) / (high - low))
        }
        let index = data.firstIndex { $0.date == selected } ?? data.count - 1
        var guide = Path()
        guide.move(to: CGPoint(x: points[index].x, y: 5))
        guide.addLine(to: CGPoint(x: points[index].x, y: 186))
        context.stroke(guide, with: .color(.printMuted.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
        var path = Path()
        path.move(to: points[0])
        for i in points.indices.dropFirst() {
            let p = points[i]
            // Shorten the handles for dense histories so a curve never doubles back.
            path.addCurve(to: p, control1: CGPoint(x: p.x - min(24, step * 0.46), y: points[i-1].y),
                          control2: CGPoint(x: p.x - min(28, step * 0.54), y: p.y))
        }
        var ink = context
        for i in 0..<24 {
            let color = Color.imprintInk(245 - Double(i) * 1.9, saturation: 0.95, lightness: mode == .dark ? 0.73 : 0.55)
            ink.stroke(path, with: .color(color.opacity(1 - Double(i) * 0.038)), lineWidth: i == 0 ? 3.4 : 0.84)
            ink.translateBy(x: 0, y: 1.13)
        }
        for i in points.indices where i != index && (step >= 9 || series.corrected.contains(data[i].date)) {
            marker(&context, points[i], corrected: series.corrected.contains(data[i].date), radius: min(3, step * 0.35))
        }
        marker(&context, points[index], corrected: series.corrected.contains(data[index].date), radius: 7)
    }

    private func marker(_ context: inout GraphicsContext, _ point: CGPoint, corrected: Bool, radius: CGFloat) {
        let rect = CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius)
        let shape = corrected ? Path(rect) : Path(ellipseIn: rect)
        context.fill(shape, with: .color(.printPaper))
        context.stroke(shape, with: .color(.printAccent), lineWidth: 3)
    }
}

struct ImprintSteps: View {
    let data: [Sample]
    let current: Sample
    let distance: Double?
    let total: Double
    @Binding var selected: Date?

    private var week: Bool { data.count <= 7 }
    private var date: String {
        Calendar.current.isDateInToday(current.date) ? "Today" : current.date.formatted(.dateTime.day().month(.wide))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(date).printHint()
            ImprintNumber(value: Int(current.value.rounded()).formatted(), unit: "steps", size: 66)
            VStack(spacing: 10) {
                Canvas { context, size in
                    let pitch = size.width / CGFloat(data.count)
                    let width = max(2, (pitch - 3) * 0.82)
                    let ceiling = max(1, (data.map(\.value).max() ?? 1) * 1.06)
                    for (i, point) in data.enumerated() {
                        let height = max(2, size.height * point.value / ceiling)
                        let rect = CGRect(x: (CGFloat(i) + 0.5) * pitch - width / 2, y: size.height - height,
                                          width: width, height: height)
                        drawBar(context, rect: rect, selected: point.date == current.date)
                    }
                }.frame(height: week ? 150 : 175)
                HStack(spacing: 0) {
                    if week {
                        ForEach(data) { sample in
                            let chosen = sample.date == current.date
                            Text(sample.date.formatted(.dateTime.weekday(.abbreviated)))
                                .font(.imprint(13, chosen ? .heavy : .medium))
                                .foregroundStyle(chosen ? Color.printAccent : .printMuted)
                                .lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity)
                        }
                    } else if let start = data.first, let end = data.last {
                        Text(start.date.formatted(.dateTime.day().month(.abbreviated)))
                        Spacer()
                        Text(end.date.formatted(.dateTime.day().month(.abbreviated)))
                    }
                }.font(.imprint(13, .medium)).foregroundStyle(Color.printMuted)
            }.padding(.vertical, 10)
                .modifier(PlotSelection(data: data, inset: 0.5 / CGFloat(data.count), selected: $selected,
                                         description: SeriesDescription(title: "Steps", unit: "steps", data: data)))
            ImprintStats(items: [
                ("Distance", distance.map { "\(WorkoutFormat.number($0 / 1000)) km" } ?? "–"),
                ("Daily average", Int((total / Double(data.count)).rounded()).formatted())
            ])
            ImprintRule().padding(.vertical, 4)
            Text("\(Int(total.rounded()).formatted()) steps in \(data.count) days").font(.imprint(16, .bold))
            Text("Includes iPhone and Watch readings. Days without readings count as zero.").printHint()
        }
    }

    private func drawBar(_ context: GraphicsContext, rect: CGRect, selected: Bool) {
        var ink = context
        let radius = rect.width / 2
        let foot = min(14, radius)
        let corners = RectangleCornerRadii(topLeading: radius, bottomLeading: foot, bottomTrailing: foot, topTrailing: radius)
        let path = UnevenRoundedRectangle(cornerRadii: corners, style: .circular).path(in: rect)
        if selected {
            ink.fill(path, with: .linearGradient(Gradient(colors: [Color(rgb: 0x21BFED), Color(rgb: 0x4226E4)]),
                                                startPoint: rect.origin, endPoint: CGPoint(x: rect.minX, y: rect.minY + 0.75 * rect.height)))
        } else {
            ink.fill(path, with: .color(Color(rgb: 0xA6A3FF)))
            ink.clip(to: path)
            var hatch = Path()
            let run = rect.height * tan(.pi / 18)
            for x in stride(from: rect.minX, through: rect.maxX + run, by: 3.046) {
                hatch.move(to: CGPoint(x: x, y: rect.minY))
                hatch.addLine(to: CGPoint(x: x - run, y: rect.maxY))
            }
            ink.stroke(hatch, with: .color(Color(rgb: 0x644BE2)), lineWidth: 1)
        }
    }
}
