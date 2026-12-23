import SwiftUI
import WatchTrackKit

extension Color {
    nonisolated private static func imprint(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(Color(rgb: traits.userInterfaceStyle == .dark ? dark : light))
        })
    }

    static let printMuted = imprint(0x565A78, 0xC4C5E2)
    static let printLine = imprint(0xDCDEEE, 0x353656)
    static let printTile = imprint(0xE8EAFA, 0x252545)
    static let printPaper = imprint(0xFFFFFF, 0x202038)
    static let printAccent = imprint(0x4336EF, 0xB7B2FF)
    static let printText = imprint(0x131338, 0xF2F2FF)
}

struct ImprintPaper: View {
    @Environment(\.colorScheme) private var mode
    var body: some View {
        LinearGradient(stops: mode == .dark
            ? [.init(color: Color(rgb: 0x101022), location: 0), .init(color: Color(rgb: 0x1C1B39), location: 1)]
            : [.init(color: Color(rgb: 0xFDFDFF), location: 0.12), .init(color: Color(rgb: 0xF1F2FF), location: 0.65),
               .init(color: Color(rgb: 0xFAFAFF), location: 1)],
                       startPoint: .init(x: 0.11, y: 0), endPoint: .init(x: 0.89, y: 1)).ignoresSafeArea()
    }
}

struct ImprintTitle: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title).font(.imprint(title.count > 15 ? 33 : 40, .heavy)).tracking(-1.9)
            .accessibilityAddTraits(.isHeader).padding(.bottom, 4)
    }
}

extension View {
    @ViewBuilder func printNavigation(_ theme: TrainingTheme, title: String, context: String) -> some View {
        if theme.id == .imprint {
            self.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Text(context).font(.imprint(15, .bold)).tracking(-0.34).foregroundStyle(Color.printAccent)
                    }
                }
        } else {
            self.navigationTitle(title)
        }
    }

    func printHint() -> some View {
        font(.imprint(15, .medium)).tracking(-0.18).foregroundStyle(Color.printMuted).lineSpacing(2)
    }
}

struct ImprintTabs: View {
    let names: [String]
    @Binding var selection: Int
    @Environment(\.colorScheme) private var mode
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let selectedInk = mode == .dark ? TrainingTheme.midnight : Color.printAccent
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        layout {
            ForEach(names.indices, id: \.self) { i in
                let active = i == selection
                Button { selection = i } label: {
                    Text(names[i]).font(.imprint(15, .bold)).tracking(-0.34)
                        .lineLimit(2).minimumScaleFactor(0.72)
                        .foregroundStyle(active ? selectedInk : .printMuted)
                        .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            if active { Capsule().fill(mode == .dark ? TrainingTheme.lilac : Color.printPaper).shadow(color: .black.opacity(0.06), radius: 3, y: 2) }
                        }
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            }
        }.padding(3).background(Color.printTile, in: RoundedRectangle(cornerRadius: 25))
    }
}

struct ImprintEntry: View {
    let title: String
    var value = ""
    var note = ""
    var petals: Int?
    var times: [Double] = []
    var icon: String?
    /// A walk or run with a GPS track: its shape replaces the icon.
    var route: CardioSession?
    var arrow = true
    var menu = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        HStack(spacing: 10) {
            if let petals {
                ImprintBloom(count: petals, durations: times).frame(width: 42, height: 42)
            } else if let route {
                RouteSketch(record: route).frame(width: 42, height: 42)
            } else if let icon {
                Image(systemName: icon).font(.system(size: 26)).foregroundStyle(Color.printAccent).frame(width: 42)
            }
            AdaptiveRow {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.imprint(16, .bold)).tracking(-0.4).foregroundStyle(Color.printText)
                    if !note.isEmpty {
                        Text(note).font(.imprint(14, .medium)).tracking(-0.2).foregroundStyle(Color.printMuted)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                if !value.isEmpty {
                    Text(value).font(.imprint(15, .bold)).monospacedDigit().tracking(-0.3).foregroundStyle(Color.printAccent)
                        .multilineTextAlignment(type.isAccessibilitySize ? .leading : .trailing)
                        .minimumScaleFactor(0.85).layoutPriority(1)
                }
            }
            if arrow {
                Image(systemName: menu ? "chevron.down" : "chevron.right").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.printMuted).accessibilityHidden(true)
            }
        }.padding(.vertical, 12).frame(minHeight: note.isEmpty ? 51 : 66)
            .contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

struct ImprintRule: View {
    var body: some View { Rectangle().fill(Color.printLine).frame(height: 1) }
}

struct ImprintNumber: View {
    let value: String
    let unit: String
    var size: CGFloat = 57
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(value).font(.imprint(size, .heavy)).monospacedDigit().tracking(-size * 0.046)
            Text(unit).font(.imprint(23)).tracking(-0.9).foregroundStyle(Color.printMuted)
        }.lineLimit(1).minimumScaleFactor(0.48).accessibilityElement(children: .combine)
    }
}

struct ImprintStats: View {
    let items: [(String, String)]
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            ForEach(items.indices, id: \.self) { i in
                if i != 0, !type.isAccessibilitySize { Rectangle().fill(Color.printLine).frame(width: 1, height: 43) }
                VStack(spacing: 4) {
                    Text(items[i].0).font(.imprint(13, .medium)).foregroundStyle(Color.printMuted)
                    Text(items[i].1).font(.imprint(21, .heavy)).tracking(-0.85).lineLimit(1).minimumScaleFactor(0.56)
                }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
            }
        }.padding(.vertical, 8)
    }
}

extension View {
    @ViewBuilder func imprintForm(_ theme: TrainingTheme) -> some View {
        if theme.id == .imprint {
            self.scrollContentBackground(.hidden).background { ImprintPaper() }
                .font(.imprint(16)).foregroundStyle(Color.printText)
        } else { self }
    }
}
