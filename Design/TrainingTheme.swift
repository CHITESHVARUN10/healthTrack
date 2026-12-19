import SwiftUI
import WatchTrackKit

extension EnvironmentValues {
    @Entry var trainingTheme = TrainingTheme(.imprint)
}

extension Color {
    nonisolated init(rgb: UInt32) {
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

    static let iris = Color(rgb: 0x4336EF)
    static let lilac = Color(rgb: 0xB5B1FF)
    static let gold = Color(rgb: 0xFFCF48)
    static let mint = Color(rgb: 0x70E6CC)
    static let midnight = Color(rgb: 0x1A192E)
    static let cream = Color(rgb: 0xFFF3D4)
    static let cyan = Color(rgb: 0x5ADFFF)

    var scheme: ColorScheme? {
        switch id {
        case .imprint: nil
        case .switchback: .dark
        }
    }

    func page(_ mode: ColorScheme) -> Color {
        switch id {
        case .imprint: mode == .dark ? .black : Color(rgb: 0xF4F5FF)
        case .switchback: Self.midnight
        }
    }

    func ink(_ mode: ColorScheme) -> Color {
        switch id {
        case .imprint: mode == .dark ? .white : Color(rgb: 0x131338)
        case .switchback: Self.cream
        }
    }

    func accent(_ mode: ColorScheme) -> Color {
        switch id {
        case .imprint: mode == .dark ? Self.lilac : Self.iris
        case .switchback: Self.gold
        }
    }

    var panel: Color {
        switch id {
        case .imprint: Color.primary.opacity(0.065)
        case .switchback: Color(rgb: 0x2C2B47)
        }
    }

    var corner: CGFloat {
        switch id {
        case .imprint: 25
        case .switchback: 4
        }
    }

    var action: Color {
        switch id {
        case .imprint: Self.lilac
        case .switchback: Self.gold
        }
    }

    var plate: Color {
        switch id {
        case .imprint: Self.lilac
        case .switchback: Self.mint
        }
    }

    var heart: Color {
        switch id {
        case .imprint: Color(rgb: 0xFF977E)
        case .switchback: Color(rgb: 0xFF9487)
        }
    }

    var work: Color {
        switch id {
        case .imprint: .white
        case .switchback: Self.cream
        }
    }

    func figure(_ size: CGFloat) -> Font {
        switch id {
        case .imprint: .custom("ManropeExtraLight-ExtraBold", fixedSize: size * 0.88)
        case .switchback: .custom("Jersey10-Regular", fixedSize: size * 1.15)
        }
    }

    func heading(_ size: CGFloat) -> Font {
        figure(size)
    }

    var section: Font {
        switch id {
        case .imprint: .custom("ManropeExtraLight-ExtraBold", size: 21, relativeTo: .title2)
        case .switchback: .custom("Jersey10-Regular", size: 30, relativeTo: .title2)
        }
    }

    func day(_ index: Int) -> Color {
        switch id {
        case .imprint: [Self.iris, Color(rgb: 0x337EFF), Color(rgb: 0x7265F9)][index % 3]
        case .switchback: [Self.gold, Self.mint, Color(rgb: 0xFF9976)][index % 3]
        }
    }
}

struct TrainingPanel: ViewModifier {
    @Environment(\.trainingTheme) private var theme

    func body(content: Content) -> some View {
        content.padding(16)
            .background(theme.panel, in: RoundedRectangle(cornerRadius: theme.corner, style: .continuous))
    }
}

struct ThemeKey: View {
    @Environment(\.trainingTheme) private var theme
    let secondary: Bool
    var wrist = false

    var body: some View {
        switch theme.id {
        case .switchback:
            PixelKey().fill(secondary ? theme.panel : TrainingTheme.gold)
                .shadow(color: secondary ? .black : Color(rgb: 0xCB762D), radius: 0, y: 3)
        case .imprint:
            Capsule().fill(secondary ? theme.panel : wrist ? TrainingTheme.lilac : TrainingTheme.iris)
        }
    }
}

extension Font {
    static func imprint(_ size: CGFloat, _ weight: Weight = .semibold) -> Font {
        let face = switch weight {
        case .heavy, .black: "ExtraBold"
        case .bold: "Bold"
        case .medium, .regular: "Medium"
        default: "SemiBold"
        }
        return .custom("ManropeExtraLight-\(face)", size: size, relativeTo: .body)
    }
}

extension Color {
    /// Convert the reference's HSL inks to SwiftUI's HSV coordinates.
    static func imprintInk(_ degrees: Double, saturation: Double, lightness: Double) -> Color {
        let v = lightness + saturation * min(lightness, 1 - lightness)
        return Color(hue: degrees / 360, saturation: 2 * (1 - lightness / v), brightness: v)
    }
}
