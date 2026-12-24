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
                Text(WorkoutFormat.number(value)).font(theme.figure(W.dial)).monospacedDigit().lineLimit(1)
                    .minimumScaleFactor(W.figureScale)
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
            .accessibilityValue("\(WorkoutFormat.number(value)) \(unit)")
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
    var exercise: String = ""
    /// Weight change per crown click or button press for this exercise.
    var step: Double? = nil
    @FocusState private var crown: Bool
    @State var weight: Double
    @State var reps: Int
    @State var effort: Int?
    @State var adjustingReps = false
    let save: (Double, Int, Int?) -> Void
    let discard: () -> Void
    /// Called when anything on this screen is changed or opened.
    var touched: () -> Void = {}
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
            .onChange(of: weight) { touched() }
            .onChange(of: reps) { touched() }
            .onChange(of: effort) { touched() }
            .onChange(of: rating || confirm || adjustingReps) { touched() }
    }

    private func stepper(_ value: Binding<Double>, unit: String, step: Double, limit: Double, isReps: Bool) -> some View {
        let active = adjustingReps == isReps
        let amount = WorkoutFormat.number(value.wrappedValue)
        let field = isReps ? "reps" : "weight"
        func adjust(_ offset: Double) {
            adjustingReps = isReps
            crown = true
            value.wrappedValue = min(limit, max(0, value.wrappedValue + offset))
        }
        return HStack(spacing: 0) {
            Button { adjust(-step) } label: {
                Image(systemName: "minus").frame(width: W.touch, height: W.touch).contentShape(Rectangle())
            }.accessibilityLabel("Decrease " + field).disabled(value.wrappedValue <= 0)
            Button { adjustingReps = isReps; crown = true } label: {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(amount).font(.system(size: 24, weight: .bold))
                        Text(unit).font(.system(size: 13, weight: .medium))
                    }.fixedSize()
                    VStack(spacing: -1) {
                        Text(amount).fitLine(.system(size: 21, weight: .bold))
                        Text(unit).font(.system(size: 11, weight: .medium))
                    }
                }.monospacedDigit().frame(maxWidth: .infinity, minHeight: W.touch)
                    .foregroundStyle(active ? TrainingTheme.lilac : W.ink)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(field).accessibilityValue("\(amount) \(unit)")
            .accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityHint("Adjust with the Digital Crown")
            .accessibilityAdjustableAction { adjust($0 == .increment ? step : -step) }
            Button { adjust(step) } label: {
                Image(systemName: "plus").frame(width: W.touch, height: W.touch).contentShape(Rectangle())
            }.accessibilityLabel("Increase " + field).disabled(value.wrappedValue >= limit)
        }
        .font(.system(size: 17, weight: .semibold)).foregroundStyle(TrainingTheme.lilac)
        .background(active ? Wrist.key : Wrist.tile, in: Capsule())
        .overlay { Capsule().strokeBorder(TrainingTheme.lilac, lineWidth: active ? 1.5 : 0).allowsHitTesting(false) }
    }

    private var weightStep: Double { step ?? unit.step }

    private var adjustments: some View {
        let count = Binding<Double>(get: { Double(reps) }, set: { reps = Int($0.rounded()) })
        return VStack(spacing: Wrist.compact ? 2 : 5) {
            Text(exercise).fitLine(.system(size: Wrist.compact ? 15 : 18, weight: .semibold))
                .frame(maxWidth: .infinity)
            Spacer(minLength: 0)
            stepper($weight, unit: unit.rawValue, step: weightStep, limit: max(1500, weight), isReps: false)
            stepper(count, unit: "reps", step: 1, limit: Double(max(999, reps)), isReps: true)
            Spacer(minLength: 0)
        }.focusable().focused($crown)
            .digitalCrownRotation(adjustingReps ? count : $weight, from: 0,
                                  through: adjustingReps ? Double(max(999, reps)) : max(1500, weight),
                                  by: adjustingReps ? 1 : weightStep, isContinuous: false, isHapticFeedbackEnabled: true)
            .onAppear { crown = true }
            .onChange(of: rating || confirm) { if !rating && !confirm { crown = true } }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: W.tight) {
            if theme.id == .imprint {
                HStack(spacing: 4) {
                    Text("Set \(number)").lineLimit(1).fixedSize()
                    Button { rating = true } label: {
                        Text(effort.map { "Effort \($0)" } ?? "Effort +")
                            .lineLimit(1).minimumScaleFactor(0.85).foregroundStyle(theme.action)
                            .frame(minWidth: 50, minHeight: 32).contentShape(Rectangle())
                    }.accessibilityLabel(effort.map { "Effort \($0) of 10" } ?? "Add effort rating")
                }.font(.system(size: Wrist.compact ? 13 : 15, weight: .semibold))
                    .padding(.leading, Wrist.compact ? 5 : 12)
                    .frame(height: Wrist.compact ? 29 : 44, alignment: .bottom)
                    .offset(y: Wrist.compact ? 2 : 0)
                adjustments
            } else {
                IndexLine("Set \(number)")
                if adjustingReps {
                    CrownScale(value: Binding(get: { Double(reps) }, set: { reps = Int($0.rounded()) }),
                               unit: "reps", step: 1, range: 0...Double(max(999, reps)), suspended: rating || confirm)
                } else {
                    CrownScale(value: $weight, unit: unit.rawValue, step: weightStep,
                               range: 0...max(1500, weight), suspended: rating || confirm)
                }
                HStack(spacing: W.space) {
                    Button { adjustingReps.toggle() } label: {
                        HStack(spacing: W.gap) {
                            Image(systemName: "arrow.up.arrow.down").font(W.note)
                            Text(adjustingReps ? "\(WorkoutFormat.number(weight)) \(unit.rawValue)" : "\(reps) reps")
                        }.fitLine().frame(maxWidth: .infinity, minHeight: W.touch).contentShape(Rectangle())
                    }.accessibilityHint(adjustingReps ? "Adjust weight with the Crown" : "Adjust reps with the Crown")
                    Button { rating = true } label: {
                        Text(effort.map { "Effort \($0)" } ?? "Effort +")
                            .fitLine().frame(maxWidth: .infinity, minHeight: W.touch).contentShape(Rectangle())
                    }
                }.foregroundStyle(theme.action)
            }
            HStack(spacing: W.gap) {
                Button { confirm = true } label: {
                    Image(systemName: "trash").font(W.reading).foregroundStyle(W.warning)
                        .frame(width: W.touch, height: W.touch).contentShape(Rectangle())
                }.accessibilityLabel("Discard set")
                Button {
                    guard !rating && !confirm && reps > 0 else { return }
                    save(weight, reps, effort)
                } label: {
                    ActionLine(title: theme.id == .imprint && Wrist.compact ? "Save" : "Save set", symbol: record ? "trophy.fill" : "checkmark")
                }.handGestureShortcut(.primaryAction).disabled(reps == 0).accessibilityLabel("Save set")
                    .accessibilityHint(record ? "This set would beat a personal record" : "Log this set and rest")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, theme.id == .imprint ? 6 : W.inset)
        .padding(.bottom, theme.id == .imprint ? Wrist.bottom : W.section)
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
                Text("Effort").foregroundStyle(theme.action).accessibilityAddTraits(.isHeader)
                Spacer(minLength: W.flush)
                Text(description)
            }.fitLine(W.title).fixedSize(horizontal: false, vertical: true)
            CrownScale(value: $value, unit: "of 10", step: 1, range: 1...10, effort: true)
            HStack(spacing: theme.id == .imprint ? 6 : W.section) {
                Button { choose(nil) } label: {
                    if theme.id == .imprint { WristKey(title: "Skip") }
                    else { Text("Skip").frame(minWidth: W.touch, minHeight: W.touch).contentShape(Rectangle()) }
                }
                Button { choose(Int(value.rounded())) } label: {
                    if theme.id == .imprint { WristKey(title: "Done", primary: true) }
                    else { ActionLine(title: "Done", symbol: "checkmark") }
                }.handGestureShortcut(.primaryAction)
            }
        }.padding(.horizontal, theme.id == .imprint ? Wrist.inset : W.section).buttonStyle(.plain)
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
    @State private var resultPage = 0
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
        TabView(selection: $resultPage) {
            Group {
                if theme.id == .imprint {
                    VStack(spacing: 2) {
                        IndexLine("Complete")
                        if unit == "km" {
                            Spacer(minLength: 0)
                            Text(title).fitLine(Wrist.heading)
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text(number).fitLine(.imprint(40, .heavy)).tracking(-1.4)
                                Text(unit).font(W.title).foregroundStyle(Wrist.secondary)
                            }.accessibilityElement(children: .combine)
                            Text(WorkoutFormat.time(duration)).fitLine(W.reading).foregroundStyle(Wrist.secondary)
                                .accessibilityLabel("Duration \(WorkoutFormat.time(duration))")
                            Spacer(minLength: 0)
                        } else {
                            GeometryReader { geo in
                                let size = min(geo.size.width, geo.size.height)
                                ZStack {
                                    ImprintBloom(count: min(12, max(6, Int(number) ?? 8)))
                                    Text(number).fitLine(.imprint(size * 0.24, .heavy))
                                        .frame(width: size * 0.32, height: size * 0.32)
                                        .background(.black, in: Circle())
                                }.accessibilityElement(children: .ignore).accessibilityLabel("\(title), \(number) \(unit)")
                            }
                            Text("\(unit) · \(WorkoutFormat.time(duration))").fitLine(W.note).foregroundStyle(Wrist.secondary)
                        }
                        HStack(spacing: 6) {
                            if let correct {
                                Button(action: correct) { WristKey(title: corrected == true ? "Edit" : "Adjust") }
                                    .accessibilityLabel("Edit treadmill distance")
                            } else if !records.isEmpty {
                                Button { resultPage = 1 } label: { WristKey(title: records.count == 1 ? "Best" : "Bests") }
                                    .accessibilityLabel("Show new personal records")
                            }
                            Button(action: done) { WristKey(title: "Done", primary: true) }
                                .handGestureShortcut(.primaryAction)
                        }.buttonStyle(.plain).padding(.top, 5)
                    }
                } else {
                    VStack(alignment: .leading, spacing: W.tight) {
                        IndexLine("Finished")
                        Text(title).fitLine(W.title)
                        Reading(number, unit, size: W.dial).frame(maxHeight: .infinity)
                        MetricLine(name: "Time", value: WorkoutFormat.time(duration))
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
                    }
                }
            }.instrumentPage().tag(0)
            ForEach(Array(records.enumerated()), id: \.element.id) { i, record in
                BestPage(record: record, unit: weightUnit, done: done).instrumentPage().tag(i + 1)
            }
            WatchColumn {
                Text("Workout details").font(W.title).foregroundStyle(theme.action)
                if corrected == true { Label("Console distance", systemImage: "checkmark").font(W.note) }
                details()
                Button(action: done) { ActionLine(title: "Done", symbol: "checkmark") }
            }.containerBackground(W.field, for: .tabView).tag(records.count + 1)
        }.tabViewStyle(.verticalPage)
    }

}

struct BestPage: View {
    @Environment(\.trainingTheme) private var theme
    let record: PersonalRecord
    let unit: WeightUnit
    var done: () -> Void = {}

    private func value(_ raw: Double) -> String {
        switch record.kind {
        case .mostReps: "\(Int(raw)) reps"
        case .longestDistance: "\(WorkoutFormat.number(raw / 1000)) km"
        case .fastestPace: "\(WorkoutFormat.time(raw)) /km"
        case .topSprintSpeed: "\(WorkoutFormat.number(raw * 3.6, digits: 1)) km/h"
        default: "\(WorkoutFormat.number(WeightUnit.kg.convert(raw, to: unit))) \(unit.rawValue)"
        }
    }

    var body: some View {
        if theme.id == .imprint {
            VStack(spacing: W.tight) {
                IndexLine("New best")
                Spacer(minLength: 0)
                Text(record.kind.displayName).fitLine(W.note).foregroundStyle(TrainingTheme.mint)
                Text(value(record.value)).fitLine(.imprint(Wrist.compact ? 30 : 39, .heavy)).tracking(-1)
                Text(record.subjectName).fitLine(W.title)
                if let old = record.previousValue { Text("Previous · " + value(old)).fitLine(W.note).foregroundStyle(W.detail) }
                Spacer(minLength: 0)
                Button(action: done) { ActionLine(title: "Done", symbol: "checkmark") }.buttonStyle(.plain)
            }
        } else {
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
}

struct Vitals: View {
    let heart: Double?
    let energy: Double?
    var body: some View {
        if let heart { MetricLine(name: "Avg pulse", value: "\(Int(heart.rounded())) bpm") }
        if let energy { MetricLine(name: "Energy", value: "\(Int(energy)) kcal") }
    }
}
