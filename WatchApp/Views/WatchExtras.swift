import SwiftUI
import WatchTrackKit

struct CrownScale: View {
    @Environment(\.trainingTheme) private var theme
    @FocusState private var focused: Bool
    @Binding var value: Double
    let unit: String
    let step: Double
    let range: ClosedRange<Double>
    var suspended = false
    var effort = false

    var body: some View {
        VStack(alignment: .leading, spacing: W.tight) {
            HStack(alignment: .firstTextBaseline, spacing: W.gap) {
                Text(Forge.number(value)).font(theme.figure(W.dial)).lineLimit(1)
                    .minimumScaleFactor(W.figureScale).displayInk(large: true)
                Text(unit).fitLine(W.title).foregroundStyle(W.detail)
                Spacer(minLength: W.flush)
                Image(systemName: "digitalcrown.arrow.clockwise").font(W.note).foregroundStyle(theme.action)
            }.frame(maxHeight: .infinity).layoutPriority(1)
            if effort {
                ScaleTrack(mode: .effort, values: (1...10).map { $0 <= Int(value) }, pointer: Int(value) - 1)
                    .frame(height: W.trace)
            } else {
                let offset = Int((value / step).rounded())
                ScaleTrack(mode: .dial, values: (-10...10).map { $0 + offset >= 0 && $0 <= 0 },
                           pointer: 10, phase: offset).frame(height: W.section)
            }
        }.frame(maxHeight: .infinity)
            .layoutPriority(1)
            .contentShape(Rectangle()).focusable().focused($focused)
            .digitalCrownRotation($value, from: range.lowerBound, through: range.upperBound, by: step,
                                  sensitivity: effort ? .low : .medium, isContinuous: false, isHapticFeedbackEnabled: true)
            .onTapGesture { focused = true }
            .onAppear { focused = true }
            .onChange(of: suspended) { if !suspended { focused = true } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(effort ? "Effort" : unit == "reps" ? "Reps" : unit == "km" ? "Distance" : "Weight")
            .accessibilityValue("\(Forge.number(value)) \(unit)")
            .accessibilityAdjustableAction { direction in
                value = min(range.upperBound, max(range.lowerBound, value + (direction == .increment ? step : -step)))
            }
    }
}

struct LogFace: View {
    @Environment(\.trainingTheme) private var theme
    let number: Int
    let unit: WeightUnit
    let bests: RecordRules.StrengthBests
    @State var weight: Double
    @State var reps: Int
    @State var effort: Int?
    @State var adjustingReps = false
    let save: (Double, Int, Int?) -> Void
    let discard: () -> Void
    @State private var rating = false
    @State var confirm = false

    private var record: Bool {
        RecordRules.strength(weightKg: unit.convert(weight, to: .kg), reps: reps, bests: bests)
            .contains { !$0.isBaseline }
    }

    var body: some View {
        GeometryReader { proxy in
            editor.frame(width: proxy.size.width, height: proxy.size.height)
        }.ignoresSafeArea(.container, edges: .vertical)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: W.tight) {
            IndexLine("Set \(number)")
            if adjustingReps {
                CrownScale(value: Binding(get: { Double(reps) }, set: { reps = Int($0.rounded()) }),
                           unit: "reps", step: 1, range: 0...Double(max(999, reps)), suspended: rating || confirm)
            } else {
                CrownScale(value: $weight, unit: unit.rawValue, step: unit.step,
                           range: 0...max(1500, weight), suspended: rating || confirm)
            }
            HStack(spacing: W.space) {
                Button { adjustingReps.toggle() } label: {
                    HStack(spacing: W.gap) {
                        Image(systemName: "arrow.up.arrow.down").font(W.note)
                        Text(adjustingReps ? "\(Forge.number(weight)) \(unit.rawValue)" : "\(reps) reps")
                    }.fitLine().frame(maxWidth: .infinity, minHeight: W.touch).contentShape(Rectangle())
                }.accessibilityHint(adjustingReps ? "Adjust weight with the Crown" : "Adjust reps with the Crown")
                Button { rating = true } label: {
                    Text(effort.map { "Effort \($0)" } ?? "Effort +")
                        .fitLine().frame(maxWidth: .infinity, minHeight: W.touch).contentShape(Rectangle())
                }
            }.foregroundStyle(theme.action)
            HStack(spacing: W.gap) {
                Button { confirm = true } label: {
                    Image(systemName: "trash").font(W.reading).foregroundStyle(W.warning)
                        .frame(width: W.touch, height: W.touch).contentShape(Rectangle())
                }.accessibilityLabel("Discard set")
                Button {
                    guard !rating && !confirm && reps > 0 else { return }
                    save(weight, reps, effort)
                } label: {
                    HStack(spacing: W.gap) {
                        Text("Save set").fitLine()
                        Image(systemName: record ? "trophy.fill" : "checkmark")
                            .font(W.title).frame(width: W.touch, height: W.touch)
                            .foregroundStyle(W.field).background(record ? theme.plate : theme.action, in: Circle())
                            .accessibilityHidden(true)
                    }.frame(maxWidth: .infinity, alignment: .trailing).contentShape(Rectangle())
                }.handGestureShortcut(.primaryAction).disabled(reps == 0)
                    .accessibilityHint(record ? "This set would beat a personal record" : "Log this set and rest")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, W.inset).padding(.bottom, W.section)
        .sheet(isPresented: $rating) {
            EffortFace(value: Double(effort ?? 5)) { effort = $0; rating = false }
        }
        .confirmationDialog("Discard set \(number)?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Discard set", role: .destructive, action: discard)
        } message: { Text("This set won’t appear in your workout.") }
    }
}

struct EffortFace: View {
    @Environment(\.trainingTheme) private var theme
    @State var value: Double
    let choose: (Int?) -> Void
    private var description: String {
        switch Int(value) {
        case ...2: "Very easy"
        case 3...4: "Easy"
        case 5...6: "Moderate"
        case 7...8: "Hard"
        case 9: "Very hard"
        default: "All out"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: W.gap) {
            HStack(spacing: W.gap) {
                Text("Effort").foregroundStyle(theme.action)
                Spacer(minLength: W.flush)
                Text(description)
            }.fitLine(W.title).fixedSize(horizontal: false, vertical: true)
            CrownScale(value: $value, unit: "of 10", step: 1, range: 1...10, effort: true)
            HStack(spacing: W.section) {
                Button { choose(nil) } label: { Text("Skip").frame(minWidth: W.touch, minHeight: W.touch).contentShape(Rectangle()) }
                Button { choose(Int(value.rounded())) } label: {
                    ActionLine(title: "Done", symbol: "checkmark")
                }.handGestureShortcut(.primaryAction)
            }
        }.padding(.horizontal, W.section).buttonStyle(.plain)
    }
}

struct DistanceEntry: View {
    @Environment(\.dismiss) private var dismiss
    @State var km: Double
    let save: (Double) -> Void
    var body: some View {
        NavigationStack {
            CrownScale(value: $km, unit: "km", step: 0.01, range: 0...250)
                .padding(.horizontal, W.section)
                .padding(.bottom, W.section)
                .navigationTitle("Distance")
                .toolbar {
                    ToolbarItem(placement: .bottomBar) {
                        Button("Save distance") {
                            save((km * 100).rounded() * 10)
                            Haptics.saved()
                            dismiss()
                        }.tint(W.surface).handGestureShortcut(.primaryAction).disabled(km < 0.005)
                    }
                }
        }
    }
}

struct Results<Details: View>: View {
    @Environment(\.trainingTheme) private var theme
    let title: String
    let number: String
    let unit: String
    let duration: TimeInterval
    let records: [PersonalRecord]
    var weightUnit: WeightUnit = .kg
    var corrected: Bool?
    var correct: (() -> Void)?
    let done: () -> Void
    @ViewBuilder let details: () -> Details

    var body: some View {
        TabView {
            VStack(alignment: .leading, spacing: W.tight) {
                IndexLine("Finished")
                Text(title).fitLine(W.title)
                Reading(number, unit, size: W.dial).frame(maxHeight: .infinity)
                MetricLine(name: "Time", value: Forge.time(duration))
                if let correct {
                    Button(action: correct) {
                        Label(corrected == true ? "Edit treadmill distance" : "Enter treadmill distance",
                              systemImage: "figure.run.treadmill").glance(W.note)
                            .foregroundStyle(theme.action).frame(minHeight: W.touch)
                    }.buttonStyle(.plain).handGestureShortcut(.primaryAction)
                    Text("Swipe up for details").glance(W.note).foregroundStyle(W.detail)
                } else if !records.isEmpty {
                    Label(records.count == 1 ? "1 new best" : "\(records.count) new bests", systemImage: "trophy.fill")
                        .glance().foregroundStyle(theme.plate)
                }
                if correct == nil {
                    Button(action: done) { ActionLine(title: "Done", symbol: "checkmark") }
                        .buttonStyle(.plain).handGestureShortcut(.primaryAction)
                }
            }.instrumentPage()
            ForEach(records) { record in
                BestPage(record: record, unit: weightUnit).instrumentPage()
            }
            WatchColumn {
                Text("Workout details").font(W.title).foregroundStyle(theme.action)
                if corrected == true { Label("Console distance", systemImage: "checkmark").font(W.note) }
                details()
                Button(action: done) { ActionLine(title: "Done", symbol: "checkmark") }
            }.containerBackground(W.field, for: .tabView)
        }.tabViewStyle(.verticalPage)
    }
}

struct BestPage: View {
    @Environment(\.trainingTheme) private var theme
    let record: PersonalRecord
    let unit: WeightUnit

    private func value(_ raw: Double) -> String {
        switch record.kind {
        case .mostReps: "\(Int(raw)) reps"
        case .longestDistance: "\(Forge.number(raw / 1000)) km"
        case .fastestPace: "\(Forge.time(raw)) /km"
        case .topSprintSpeed: "\(Forge.number(raw * 3.6, digits: 1)) km/h"
        default: "\(Forge.number(WeightUnit.kg.convert(raw, to: unit))) \(unit.rawValue)"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: W.space) {
            IndexLine("New best")
            Label(record.kind.displayName, systemImage: "trophy.fill").glance(W.title).foregroundStyle(theme.plate)
            Text(record.subjectName).glance()
            Text(value(record.value)).font(theme.heading(W.heading)).lineLimit(1).minimumScaleFactor(W.figureScale)
                .frame(maxHeight: .infinity)
            if let old = record.previousValue { MetricLine(name: "Previous", value: value(old)) }
        }
    }
}

struct Vitals: View {
    let heart: Double?
    let energy: Double?
    var body: some View {
        if let heart { MetricLine(name: "Avg pulse", value: "\(Int(heart.rounded())) bpm") }
        if let energy { MetricLine(name: "Energy", value: "\(Int(energy)) kcal") }
    }
}
