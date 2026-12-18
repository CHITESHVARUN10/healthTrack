import SwiftUI
import WatchTrackKit

/// Cropped anatomical plates. The arm faces the reader. The legs and shoulder
/// blades are seen from behind, so the left side of the page is the left leg.
struct TapeFigure: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    @Environment(\.accessibilityReduceMotion) private var reduce
    let site: BodySite
    @State private var wrapped = false

    private var caption: String {
        switch site.part {
        case .shoulders, .chest, .hips, .thigh, .calf: "Back view"
        default: "Front view"
        }
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Canvas { context, size in
                let scale = min(size.width / 320, size.height / 200)
                context.translateBy(x: (size.width - 320 * scale) / 2, y: (size.height - 200 * scale) / 2)
                context.scaleBy(x: scale, y: scale)
                let drawing = Anatomy(site: site, pixel: theme.id == .switchback, dark: mode == .dark)
                drawing.figure(&context)
            }
            Canvas { context, size in
                let scale = min(size.width / 320, size.height / 200)
                context.translateBy(x: (size.width - 320 * scale) / 2, y: (size.height - 200 * scale) / 2)
                context.scaleBy(x: scale, y: scale)
                Anatomy(site: site, pixel: theme.id == .switchback, dark: mode == .dark).band(&context)
            }
            .mask {
                Rectangle().scaleEffect(x: wrapped || reduce ? 1 : 0, anchor: .leading)
            }
            Text(caption).font(.caption.weight(.semibold)).foregroundStyle(theme.ink(mode))
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(theme.page(mode).opacity(0.94), in: RoundedRectangle(cornerRadius: theme.corner / 2))
                .padding(10)
        }
        .aspectRatio(1.6, contentMode: .fit)
        .background(theme.id == .switchback ? theme.panel : theme.accent(mode).opacity(0.09))
        .clipShape(RoundedRectangle(cornerRadius: theme.corner))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(caption). \(site.displayName). \(site.part.guide.landmark).")
        .onAppear {
            if !reduce { withAnimation(.easeInOut(duration: 0.68)) { wrapped = true } }
        }
    }
}

private struct Anatomy {
    let site: BodySite
    let pixel: Bool
    let dark: Bool
    var ink: Color { pixel ? TrainingTheme.mint : dark ? TrainingTheme.lilac : TrainingTheme.iris }
    var base: Color { pixel ? Color(rgb: 0x224451) : dark ? Color(rgb: 0x32305E) : Color(rgb: 0xC2C6FF) }
    var tape: Color { pixel ? TrainingTheme.gold : dark ? TrainingTheme.mint : TrainingTheme.iris }
    var ticks: Color { pixel || dark ? TrainingTheme.midnight : .white }

    func figure(_ c: inout GraphicsContext) {
        let arm = site.part == .upperArm || site.part == .forearm
        if arm && site.side == .right { reflect(&c) }
        func shape(_ d: String, _ fill: Color? = nil, _ width: CGFloat = 1.6) {
            guard let path = Path(d) else { return }
            if let fill { c.fill(path, with: .color(fill)) }
            c.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        func shade(_ d: String) {
            if let path = Path(d) { c.fill(path, with: .color(ink.opacity(0.19))) }
        }
        if arm {
            // Two different poses. In both, the thumb crosses the curled fingers.
            if site.part == .upperArm {
                shape("9 211 m 26 154 15 112 49 98 c 73 89 80 98 93 101 c 113 100 125 70 154 90 c 171 101 175 113 191 116 c 181 90 194 62 176 44 c 202 35 l 224 88 245 128 232 151 c 218 170 202 158 178 155 c 145 162 111 162 88 145 c 71 159 75 185 65 211 c", base)
                shade("80 133 m 125 150 155 132 194 143 c 211 147 231 147 235 135 c 227 180 206 151 178 155 c 143 162 117 163 88 146 c 68 162 83 192 65 211 c 35 211 l h")
                shape("43 103 m 64 103 77 116 88 136 c 101 147 128 140 141 133 c 157 125 174 123 191 128 c 185 115 l 194 122 m 211 118 219 114 220 100 c", nil, 1)
                shape("176 48 m 163 44 159 40 150 39 c 141 38 135 30 143 24 c 137 15 143 11 150 10 c 164 5 171 8 181 12 c 193 19 202 26 202 35 c 185 44 l", base)
                shape("143 24 m 158 21 l 168 26 l 151 29 m 164 32 l 174 37 l 159 12 m 171 15 182 24 185 28 c", nil, 1.3)
            } else {
                shape("-4 204 m 10 167 6 116 32 95 c 48 80 75 101 91 102 c 115 98 124 108 133 106 c 155 88 184 97 210 104 c 228 109 251 107 260 103 c 262 126 l 217 136 189 149 148 139 c 126 144 94 147 68 139 c 46 147 55 179 44 207 c", base)
                shade("47 126 m 96 135 123 126 141 126 c 194 139 215 117 258 118 c 260 126 l 211 138 186 147 148 139 c 125 144 96 147 68 139 c 49 151 61 183 44 207 c 14 208 l h")
                shape("32 94 m 53 92 61 113 68 131 c 86 135 106 132 123 118 c 131 109 m 144 113 149 127 143 135 c 168 109 m 188 109 205 116 223 115 c", nil, 1)
                shape("256 104 m 265 99 264 91 271 89 c 277 87 282 91 281 97 c 286 88 293 91 294 96 c 301 93 305 99 304 105 c 312 109 305 121 298 124 c 284 131 274 124 260 126 c", base)
                shape("281 97 m 276 107 l 294 96 m 288 108 l 304 105 m 299 113 l 262 108 m 274 105 285 112 286 118 c 266 116 l", nil, 1.3)
            }
            return
        }

        for side in [BodySide.left, .right] {
            let fill = site.side == side ? ink.opacity(0.32) : base
            switch site.part {
            case .hips, .thigh:
                shape("107 -5 m 110 24 93 35 93 74 c 85 120 99 167 110 205 c 150 205 l 150 169 164 134 159 90 c 161 83 l 161 -5 l", fill)
                shade("108 5 m 125 28 113 37 108 56 c 98 80 112 132 125 140 c 118 172 129 177 128 205 c 110 205 l 100 172 85 124 93 74 c 91 43 110 23 108 5 c")
                shape("97 69 m 108 97 146 106 159 85 c 158 63 161 49 161 49 c 111 22 m 124 24 145 32 155 43 c 110 108 m 120 134 131 155 135 189 c", nil, 1.1)
            case .calf:
                shape("94 -5 m 94 29 101 34 93 59 c 76 101 105 130 107 169 c 109 189 100 192 101 207 c 134 207 l 124 170 143 130 143 103 c 150 79 132 54 136 27 c 140 -5 l", fill)
                shade("97 50 m 102 90 130 118 110 157 c 107 138 78 99 97 50 c")
                shape("98 32 m 107 43 128 42 135 27 c 118 51 m 115 69 129 102 136 108 c 100 115 m 109 129 116 146 116 170 c", nil, 1.2)
            default:
                let front = site.part == .neck || site.part == .waist
                if site.part == .waist { c.translateBy(x: 0, y: -82) }
                shape("160 21 m 138 14 l 139 46 138 48 106 60 c 78 60 56 76 58 113 c 52 148 43 162 39 209 c 68 209 l 81 182 86 159 93 136 c 99 170 117 188 106 222 c 100 246 93 250 94 292 c 161 292 l", base)
                shade("59 105 m 70 85 80 81 103 73 c 93 94 87 107 93 136 c 86 159 80 187 69 210 c 46 210 l 66 161 64 142 59 105 c")
                shade("94 137 m 121 154 117 207 153 219 c 144 241 124 227 103 244 c 117 202 102 164 94 137 c")
                shape("93 136 m 86 119 83 102 99 87 c 80 118 m 71 132 65 148 65 162 c", nil, 1.1)
                if front {
                    shape("109 65 m 128 66 134 73 153 74 c 140 46 m 147 54 151 66 154 68 c 94 127 m 111 147 145 144 155 133 c 128 154 m 134 149 144 149 151 154 c 130 178 m 135 174 143 175 151 179 c 118 227 m 125 235 136 243 149 251 c", nil, 1.3)
                } else {
                    shape("135 45 m 146 65 151 69 160 87 c 104 70 m 128 72 138 85 142 110 c 148 133 141 139 134 152 c 122 135 106 136 98 114 c 117 155 m 131 181 150 180 155 202 c", nil, 1.2)
                    shade("105 81 m 129 84 136 100 135 129 c 113 118 109 100 105 81 c")
                }
                if site.part == .waist { c.translateBy(x: 0, y: 82) }
            }
            reflect(&c)
        }
        if [.neck, .chest, .shoulders].contains(site.part) {
            shape("129 -10 m 124 0 128 8 129 13 c 122 7 123 25 133 25 c 138 39 149 45 160 46 c 170 45 183 38 187 25 c 198 22 196 10 191 13 c 194 -10 l", base)
            if site.part == .neck {
                shape("147 30 m 156 32 163 32 172 30 c 157 8 m 152 20 l 161 21 l", nil, 1.3)
            } else {
                shade("129 -3 m 191 -3 l 187 17 l 177 29 l 160 25 l 144 29 l 132 18 l h")
                shape("160 84 m 160 171 l", nil, 1.2)
            }
        }
        if site.part == .waist { shape("158 125 m 159 129 161 129 162 125 c") }
    }

    private func reflect(_ c: inout GraphicsContext) {
        c.translateBy(x: 320, y: 0)
        c.scaleBy(x: -1, y: 1)
    }

    func band(_ c: inout GraphicsContext) {
        if site.side == .right { reflect(&c) }
        let x: CGFloat, y: CGFloat, width: CGFloat, vertical: Bool
        switch site.part {
        case .neck: (x,y,width,vertical) = (160, 53, 67, false)
        case .shoulders: (x,y,width,vertical) = (160, 97, 207, false)
        case .chest: (x,y,width,vertical) = (160, 140, 137, false)
        case .waist: (x,y,width,vertical) = (160, 123, 110, false)
        case .hips: (x,y,width,vertical) = (160, 69, 138, false)
        case .thigh: (x,y,width,vertical) = (125, 106, 72, false)
        case .calf: (x,y,width,vertical) = (117, 85, 58, false)
        case .upperArm: (x,y,width,vertical) = (141, 122, 79, true)
        case .forearm: (x,y,width,vertical) = (171, 119, 48, true)
        }
        c.translateBy(x: x, y: y)
        if vertical { c.rotate(by: .degrees(90)) }
        // The short returns at the edges disappear around the far side.
        var path = Path()
        path.move(to: CGPoint(x: -width/2, y: -3))
        path.addQuadCurve(to: CGPoint(x: width/2, y: -3), control: CGPoint(x: 0, y: 6))
        c.stroke(path, with: .color(ticks), lineWidth: 15)
        c.stroke(path, with: .color(tape), lineWidth: 12)
        let n = Int(width / 4)
        for i in 1..<n {
            let f = CGFloat(i)/CGFloat(n)
            let p = CGPoint(x: width * (f - 0.5), y: -8 + 18*f*(1-f))
            var tick = Path()
            tick.move(to: p)
            tick.addLine(to: CGPoint(x: p.x, y: p.y + (i % 5 == 0 ? 8 : 4)))
            c.stroke(tick, with: .color(ticks), lineWidth: 1.2)
        }
    }
}
