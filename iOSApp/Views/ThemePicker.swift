import SwiftUI
import WatchTrackKit

struct ThemePicker: View {
    @Environment(PhoneAppModel.self) private var model
    @Environment(\.trainingTheme) private var current
    @Environment(\.colorScheme) private var mode
    @State private var reps = 8

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                AdaptiveRow {
                    Text("Your watch follows your iPhone.").font(.subheadline)
                    Spacer()
                    Button("Try a rep", systemImage: "plus.circle") { reps = reps == 12 ? 1 : reps + 1 }
                        .font(.subheadline.bold()).frame(minHeight: 44)
                }
                ForEach(AppTheme.allCases) { id in
                    let selected = current.id == id
                    let theme = TrainingTheme(id)
                    Button {
                        if model.profile.theme != id { model.updateProfile { $0.theme = id } }
                    } label: {
                        ThemeExample(reps: reps, selected: selected)
                            .environment(\.trainingTheme, theme)
                            .environment(\.colorScheme, theme.scheme ?? mode)
                    }.buttonStyle(.plain)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(id.displayName)
                        .accessibilityValue("\(reps) reps")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityHint("Use this theme on iPhone and Apple Watch")
                }
            }.padding(.horizontal, 20).padding(.bottom, 28)
        }
        .background(current.page(mode))
        .foregroundStyle(current.ink(mode))
        .navigationTitle("Theme")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: current.id)
    }
}

private struct ThemeExample: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric private var size: CGFloat = 25
    let reps: Int
    let selected: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: theme.corner, style: .continuous)
        let values = (0..<reps).map { 1.4 + Double($0 * $0) * 0.02 }
        AdaptiveRow {
            VStack(alignment: .leading, spacing: 7) {
                Text(theme.id.displayName)
                    .font(theme.id == .forge ? .title2.bold().width(.condensed) : theme.heading(size))
                    .minimumScaleFactor(0.8)
                RepProgress(durations: values).frame(height: 32)
            }
            Spacer(minLength: 0)
            HStack(spacing: 14) {
                Text(theme.id == .wallTimer ? String(format: "%02d", reps) : "\(reps)")
                    .font(theme.figure(type.isAccessibilitySize ? 60 : 54))
                    .displayInk(large: true).lineLimit(1).minimumScaleFactor(0.55)
                    .contentTransition(.numericText(value: Double(reps)))
                    .animation(reduce ? nil : WatchTheme.landing, value: reps)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(theme.accent(mode))
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 13)
        .foregroundStyle(theme.ink(mode))
        .background(theme.id == .forge ? theme.ink(mode).opacity(0.07) : theme.panel, in: shape)
        .overlay {
            if selected || theme.id == .meetPoster {
                shape.strokeBorder(selected ? theme.accent(mode) : TrainingTheme.printInk, lineWidth: selected ? 3 : 2)
            }
        }
        .background {
            if theme.id == .meetPoster { shape.fill(TrainingTheme.printInk).offset(x: 3, y: 3) }
        }
        .contentShape(shape)
    }
}
