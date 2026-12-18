import SwiftUI
import WatchTrackKit

extension EnvironmentValues {
    @Entry var trainingTheme = TrainingTheme(.forge)
}

extension Color {
    init(rgb: UInt32) {
        self.init(red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

/// Value tokens only. No model container, application singleton or preferences
/// lookup, so a widget can render any profile and previews can coexist.
struct TrainingTheme: Sendable, Equatable {
    let id: AppTheme
    init(_ id: AppTheme) { self.id = id }

    #if DEBUG
    static var review: AppTheme? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-reviewTheme"), args.indices.contains(index + 1) else { return nil }
        return AppTheme(rawValue: args[index + 1])
    }
    #endif

    static let rubber = Color(rgb: 0x2B2B2E)
    static let plates = [0xD7263D, 0x1E4DD8, 0xFFC300, 0x179E5C].map { Color(rgb: $0) }
    static let heat = [0x2B0B5E, 0x7B1FA2, 0xE0218A, 0xFF6A13, 0xFFD84A, 0xFFF6D6].map { Color(rgb: $0) }
    static let pink = Color(rgb: 0xFF48B0)
    static let blue = Color(rgb: 0x0078BF)
    static let yellow = Color(rgb: 0xFFE800)
    static let printInk = Color(rgb: 0x101820)
    static let amber = Color(rgb: 0xFFB000)
    static let red = Color(rgb: 0xFF4438)
    static let cyan = Color(rgb: 0x5ADFFF)
    static let steel = Color(rgb: 0x2A3A44)
    static let rose = Color(rgb: 0xFF8CCA)

    var scheme: ColorScheme? {
        switch id {
        case .forge: nil
        case .bumperPlate, .meetPoster: .light
        case .thermal, .wallTimer: .dark
        }
    }

    func page(_ mode: ColorScheme) -> Color {
        switch id {
        case .forge: Forge.page(mode)
        case .bumperPlate: Color(rgb: 0xF7F7F5)
        case .thermal: Color(rgb: 0x140A2E)
        case .meetPoster: Color(rgb: 0xF3F5F7)
        case .wallTimer: .black
        }
    }

    func ink(_ mode: ColorScheme) -> Color {
        switch id {
        case .forge: Forge.ink(mode)
        case .bumperPlate: .black
        case .thermal: Color(rgb: 0xF5EDFF)
        case .meetPoster: Self.printInk
        case .wallTimer: .white
        }
    }

    func accent(_ mode: ColorScheme) -> Color {
        switch id {
        case .forge: Forge.accent(mode)
        case .bumperPlate: Self.plates[1]
        case .thermal: Self.rose
        case .meetPoster: Color(rgb: 0x00649F)
        case .wallTimer: Self.amber
        }
    }

    var panel: Color {
        switch id {
        case .forge: .clear
        case .bumperPlate, .meetPoster: .white
        case .thermal: Color(rgb: 0x28164C)
        case .wallTimer: Color(rgb: 0x121C22)
        }
    }

    var corner: CGFloat {
        switch id {
        case .forge: 15
        case .bumperPlate: 18
        case .thermal: 24
        case .meetPoster: 0
        case .wallTimer: 11
        }
    }

    var action: Color {
        switch id {
        case .forge: Forge.powder
        case .bumperPlate: Self.plates[2]
        case .thermal: Self.rose
        case .meetPoster: Self.yellow
        case .wallTimer: Self.amber
        }
    }

    var plate: Color {
        switch id {
        case .forge: Forge.saffron
        case .bumperPlate: Self.plates[2]
        case .thermal: Self.heat[4]
        case .meetPoster: Self.yellow
        case .wallTimer: Self.cyan
        }
    }

    var heart: Color {
        switch id {
        case .forge: WatchTheme.ink
        case .bumperPlate: Color(rgb: 0xFF8495)
        case .thermal: Self.rose
        case .meetPoster: Self.pink
        case .wallTimer: Self.cyan
        }
    }

    var work: Color {
        switch id {
        case .forge: WatchTheme.ink
        case .bumperPlate: .white
        case .thermal: Self.heat[5]
        case .meetPoster: Self.pink
        case .wallTimer: Self.amber
        }
    }

    func figure(_ size: CGFloat) -> Font {
        switch id {
        case .forge: Forge.figure(size)
        case .bumperPlate: .custom("TrackBigShouldersDisplay", fixedSize: size)
        case .thermal: .custom("TrackUnbounded", fixedSize: size * 0.83)
        case .meetPoster: .custom("TrackBricolageGrotesque", fixedSize: size)
        case .wallTimer: .custom("TrackDoto", fixedSize: size)
        }
    }

    func heading(_ size: CGFloat) -> Font {
        id == .wallTimer ? .custom("BarlowSemiCondensed-Bold", fixedSize: size) : figure(size)
    }

    var section: Font {
        switch id {
        case .forge: .title2.weight(.heavy).width(.condensed)
        case .bumperPlate: .custom("TrackBigShouldersDisplay", size: 26, relativeTo: .title2)
        case .thermal: .custom("TrackUnbounded", size: 17, relativeTo: .title2)
        case .meetPoster: .custom("TrackBricolageGrotesque", size: 25, relativeTo: .title2)
        case .wallTimer: .custom("BarlowSemiCondensed-Bold", size: 24, relativeTo: .title2)
        }
    }

    func day(_ index: Int) -> Color {
        switch id {
        case .forge: Forge.powder
        case .bumperPlate: Self.plates[index % Self.plates.count]
        case .thermal: Self.heat[1 + index % 4]
        case .meetPoster: [Self.pink, Self.blue, Self.yellow][index % 3]
        case .wallTimer: Self.amber
        }
    }

    static func temperature(_ fraction: Double) -> Color {
        heat[min(5, max(0, Int((fraction * 5).rounded())))]
    }
}

/// Apply typography and ink separately so text remains searchable and VoiceOver
/// reads one value even when there are two impressions of the type.
struct DisplayInk: ViewModifier {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.isLuminanceReduced) private var dim
    let rest: Bool
    let large: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if dim { content.foregroundStyle(WatchTheme.lowPower) }
        else {
            switch theme.id {
            case .forge, .bumperPlate: content
            case .thermal:
                content.foregroundStyle(theme.work)
                    .shadow(color: reduce ? .clear : TrainingTheme.heat[3].opacity(0.85), radius: large ? 9 : 3)
            case .meetPoster:
                content.foregroundStyle(TrainingTheme.pink)
                    .shadow(color: TrainingTheme.blue, radius: 0, x: large ? 4 : 2, y: large ? 3 : 2)
            case .wallTimer:
                let color = rest ? TrainingTheme.red : TrainingTheme.amber
                content.foregroundStyle(color).shadow(color: reduce ? .clear : color.opacity(0.5), radius: large ? 4 : 2)
            }
        }
    }
}

extension View {
    func displayInk(rest: Bool = false, large: Bool = false) -> some View {
        modifier(DisplayInk(rest: rest, large: large))
    }
}

struct TrainingPanel: ViewModifier {
    @Environment(\.trainingTheme) private var theme
    @ViewBuilder func body(content: Content) -> some View {
        if theme.id == .forge { content }
        else {
            let print = theme.id == .meetPoster
            let shape = RoundedRectangle(cornerRadius: theme.corner, style: .continuous)
            content.padding(16)
                .background(theme.panel, in: shape)
                .overlay { if print { shape.strokeBorder(TrainingTheme.printInk, lineWidth: 2) } }
                .background {
                    if print { shape.fill(TrainingTheme.printInk).offset(x: 3, y: 3) }
                }
        }
    }
}

struct ThemeKey: View {
    @Environment(\.trainingTheme) private var theme
    let secondary: Bool
    var wrist = false

    var body: some View {
        let print = theme.id == .meetPoster
        let radius = theme.id == .thermal ? 40 : theme.corner
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if secondary {
                shape.fill(wrist ? TrainingTheme.steel : theme.id == .bumperPlate ? Color(rgb: 0xE5E6E3) : theme.panel)
            } else if theme.id == .thermal {
                shape.fill(LinearGradient(colors: [Color(rgb: 0xAD1060), Color(rgb: 0xC53708)],
                                          startPoint: .leading, endPoint: .trailing))
            } else {
                shape.fill(theme.id == .bumperPlate && !wrist ? .black : theme.action)
            }
        }
        .overlay { if print && !wrist { shape.strokeBorder(TrainingTheme.printInk, lineWidth: 2) } }
        .background {
            if print { shape.fill(wrist ? TrainingTheme.blue : TrainingTheme.printInk).offset(x: 3, y: 3) }
        }
    }
}
