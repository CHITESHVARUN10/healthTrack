import SwiftUI

nonisolated struct PixelKey: Shape {
    func path(in rect: CGRect) -> Path {
        let d = min(5, rect.height / 4, rect.width / 4)
        var path = Path()
        path.addRect(rect.insetBy(dx: d, dy: 0))
        path.addRect(rect.insetBy(dx: 0, dy: d))
        return path
    }
}

/// The ridge and transparent sprite share a 156 × 236 pixel coordinate system.
/// Follow the terrain at the hiker's feet and keep the flag visible in short crops.
struct TrailScene: View {
    let progress: Double
    var camp = false
    var showSky = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    private func ground(_ x: Double) -> Double {
        floor(193 - 31 * min(1, max(0, (x - 20) / 110)) + 2 * sin(x * 0.086))
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let scale = width / 156
            let yScale = min(scale, height / (showSky ? 209 : 115))
            let x = 30 + (min(1, max(0, progress)) * 87).rounded()
            // Keep the characters square even when a narrow watch crop compresses the sky.
            let unit = min(scale, height / (camp ? 68 : 40))
            ZStack {
                Image(camp ? .camp : .ridge).interpolation(.none).resizable()
                if camp {
                    Image(.campfire).interpolation(.none).resizable()
                        .frame(width: 84 * unit, height: 56 * unit)
                        .position(x: width / 2, y: 189 * yScale - 28 * unit)
                } else {
                    Image(.hiker).interpolation(.none).resizable()
                        .frame(width: 32 * unit, height: 24 * unit)
                        .position(x: x * scale, y: (ground(x) - 2) * yScale - 12 * unit)
                        .animation(reduce ? nil : .easeInOut(duration: 0.4), value: x)
                }
            }
            .frame(width: width, height: 236 * yScale)
            .offset(y: min(0, height - 209 * yScale))
        }.clipped().accessibilityHidden(true)
    }
}

struct ImprintBloom: View {
    let count: Int
    var durations: [Double] = []
    var selected: Int?
    @Environment(\.colorScheme) private var mode

    /// Longer sets use a moving window on the wrist and paged prints on iPhone.
    static let capacity = 24
    static func pitch(_ count: Int) -> Double { 2 * .pi / Double(max(6, count)) }

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 356
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: scale, y: scale)
            let dark = mode == .dark
            let n = min(count, Self.capacity)
            let pitch = Self.pitch(n)
            let layers = scale > 0.6 ? 36 : 18
            if n == 0 {
                let circle = Path(ellipseIn: CGRect(x: -139, y: -139, width: 278, height: 278))
                context.stroke(circle, with: .color(TrainingTheme.lilac), style: StrokeStyle(lineWidth: 3, dash: [3, 10]))
            }
            for j in 0..<n {
                let index = max(0, count - n) + j
                let duration = durations.indices.contains(index) ? durations[index] : 2.4
                let length = min(170, max(132, 154 + (duration - 2.4) * 27))
                let focus = selected == j
                var petal = context
                petal.rotate(by: .radians(pitch * Double(j) - 0.22))
                petal.opacity = selected == nil || focus ? 0.9 : 0.29
                for i in 0..<layers {
                    let t = Double(i) / Double(layers - 1)
                    let inner = 65 + t * 10
                    let outer = length - 34 * pow(1 - t, 1.8)
                    let breadth = min(1, pitch / 0.785) * (34 + 16 * sin(t * .pi))
                    var path = Path()
                    for k in 0..<60 {
                        let a = Double(k) * .pi / 30
                        let y = breadth * sin(a)
                        let r = (inner + outer + (outer - inner) * cos(a)) / 2
                        let b = 0.41 * (t - 0.5) + (r - 110) * 0.005 + sin(a) * 0.02
                        let point = CGPoint(x: r * sin(b) + y * cos(b), y: -r * cos(b) + y * sin(b))
                        if k == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    path.closeSubpath()
                    let hue = focus ? 0.025 + t * 0.05 : 0.72 - t * 0.17
                    let color = Color(hue: hue, saturation: dark ? 0.78 - 0.38 * t : 0.92,
                                      brightness: dark || focus ? 1 : min(1, 0.5 + t * 1.4))
                    petal.stroke(path, with: .color(color), lineWidth: scale > 0.6 ? 1.15 : 2.4)
                }
            }
        }.accessibilityHidden(true)
    }
}

struct RestRipple: View {
    let fraction: Double
    let reps: Int

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 356
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: scale, y: scale)
            let waves = Double(min(12, max(3, reps)))
            for i in 0...26 {
                let t = Double(i) / 26
                var path = Path()
                for k in 0..<200 {
                    let a = Double(k) * .pi / 100
                    let offset = 23 * sin(waves * a + 3 * t) + 14 * sin(3 * a + 5 * t)
                    let r = 125 + min(1, max(0, fraction)) * offset + 8 * t
                    let point = CGPoint(x: cos(a) * r, y: sin(a) * r)
                    if k == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                path.closeSubpath()
                context.stroke(path, with: .color(Color(red: 0.48 + t * 0.5, green: 0.8 + 0.18 * sin(3 * t), blue: 1)),
                               lineWidth: 1.45)
            }
        }.accessibilityHidden(true)
    }
}

struct PaceWaves: View {
    let pace: Double?

    var body: some View {
        Canvas { context, size in
            let rate = min(1, max(0.1, 240 / max(1, pace ?? 2400)))
            for i in 0..<34 {
                let t = Double(i) / 33
                var path = Path()
                for k in 0...120 {
                    let x = Double(k) / 120
                    let a = x * .pi * (2 + 2 * rate)
                    let wave = 0.28 * sin(a + t * 3) + 0.1 * cos(2 * a - t)
                    let y = 0.28 + t * 0.44 + rate * wave * sin(.pi * x)
                    let point = CGPoint(x: x * size.width, y: y * size.height)
                    if k == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                context.stroke(path, with: .color(Color(hue: 0.72 - t * 0.17, saturation: 0.8, brightness: 1)), lineWidth: 1)
            }
        }.accessibilityHidden(true)
    }
}
