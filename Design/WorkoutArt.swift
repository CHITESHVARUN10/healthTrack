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
    /// The 60 directions around a petal's outline.
    private static let around = (0..<60).map { (sin: sin(Double($0) * .pi / 30), cos: cos(Double($0) * .pi / 30)) }

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 356
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: scale, y: scale)
            let dark = mode == .dark
            let n = min(count, Self.capacity)
            let pitch = Self.pitch(n)
            let layers = scale < 0.2 ? 15 : 46
            // List icons are a few millimetres across: every second point of the outline is still finer than a pixel.
            let step = scale < 0.2 ? 2 : 1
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
                petal.opacity = selected == nil || focus ? 0.86 : 0.29
                let palette: [UInt32] = focus ? [0xA62A10, 0xFF5838, 0xFF965F, 0xFF5635] :
                    dark ? [0x6044FF, 0x977AFF, 0x60BAFF, 0x96FBFF] : [0x150471, 0x5021F2, 0x325AFF, 0x23B7FF]
                for i in 0..<layers {
                    let t = Double(i) / Double(layers - 1)
                    let inner = 65 + t * 10
                    let outer = length - 34 * pow(1 - t, 1.8)
                    let breadth = min(1, pitch / 0.785) * (34 + 16 * sin(t * .pi))
                    var path = Path()
                    for k in stride(from: 0, to: 60, by: step) {
                        let a = Self.around[k]
                        let y = breadth * a.sin
                        let r = (inner + outer + (outer - inner) * a.cos) / 2
                        let b = 0.41 * (t - 0.5) + (r - 110) * 0.005 + a.sin * 0.02
                        let sinB = sin(b), cosB = cos(b)
                        let point = CGPoint(x: r * sinB + y * cosB, y: -r * cosB + y * sinB)
                        if k == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    path.closeSubpath()
                    let index = min(2, Int(t * 3))
                    let blend = t * 3 - Double(index)
                    func channel(_ shift: Int) -> Double {
                        let from = Double((palette[index] >> shift) & 255)
                        let to = Double((palette[index + 1] >> shift) & 255)
                        return (from + (to - from) * blend) / 255
                    }
                    let color = Color(red: channel(16), green: channel(8), blue: channel(0))
                    petal.stroke(path, with: .color(color), lineWidth: scale < 0.2 ? 3 : dark ? 1.35 : 1)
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
            let waves = Double(min(12, max(1, reps)))
            for i in 0...54 {
                let t = Double(i) / 54
                var path = Path()
                for k in 0..<200 {
                    let a = Double(k) * .pi / 100
                    let offset = 23 * sin(waves * a + 3 * t) + 14 * sin(3 * a + 5 * t)
                    let r = 125 + min(1, max(0, fraction)) * offset + 8 * t
                    let point = CGPoint(x: cos(a) * r, y: sin(a) * r)
                    if k == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                path.closeSubpath()
                context.stroke(path, with: .color(Color(red: (140 + t * 105) / 255, green: (210 + 40 * sin(3 * t)) / 255, blue: 1, opacity: 0.78)),
                               lineWidth: 0.9)
            }
        }.accessibilityHidden(true)
    }
}

struct PaceWaves: View {
    let pace: Double?

    @Environment(\.colorScheme) private var mode

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 400, y: size.height / 200)
            let rate = min(1, max(0.1, 240 / max(1, pace ?? 2400)))
            let wrist = size.width < 240
            let layers = wrist ? 38 : 76
            for i in 0..<layers {
                let t = Double(i) / Double(layers - 1)
                var path = Path()
                for k in 0...200 {
                    let a = Double(k) / 200
                    let b = a + 0.11 * (t - 0.5) + 0.024 * sin(10 * a + t * 3)
                    // A tempo-driven motif, not an invented pace history.
                    let height = 0.42 + rate * (0.28 * cos(b * 15) - 0.19 * sin(b * 28))
                    let y = 149 - height * (122 - 80*t) + 34*t + sin(12*a + t*5)*13 + 8*cos(19*a - 4*t)
                    let point = CGPoint(x: a * 400, y: y)
                    if k == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                let light = (mode == .dark ? 0.75 : 0.53) - 0.14*t
                let colors = [203.0,246,268,231,188].map { hue in
                    Color.imprintInk(hue - 22*t, saturation: 0.98, lightness: light).opacity(0.85 - 0.32*t)
                }
                context.stroke(path, with: .linearGradient(Gradient(colors: colors), startPoint: .zero,
                                                           endPoint: CGPoint(x: 400, y: 0)), lineWidth: wrist ? 2.4 : 1.05)
            }
        }.accessibilityHidden(true)
    }
}
