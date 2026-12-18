import SwiftUI
import WatchTrackKit

extension View {
    func wristPrimary() -> some View {
        #if os(watchOS)
        handGestureShortcut(.primaryAction)
        #else
        self
        #endif
    }

    func wristLine(_ font: Font = WatchTheme.reading) -> some View {
        self.font(font).lineLimit(1).minimumScaleFactor(WatchTheme.scale)
    }

    func wristFigure(_ font: Font) -> some View {
        self.font(font).lineLimit(1).minimumScaleFactor(WatchTheme.figureScale)
    }
}

/// Five display bands of heart-rate reserve. Same profile and reserve floor
/// as Effort. The first and last zones include readings outside 50–100%.
struct WristPulse: View {
    @Environment(\.trainingTheme) private var theme
    let bpm: Double?
    let profile: AthleteProfile
    var peak: Double?
    @Environment(\.isLuminanceReduced) private var dim

    var body: some View {
        HStack(spacing: WatchTheme.gap) {
            Image(systemName: "heart.fill").accessibilityHidden(true)
            if let bpm {
                let rate = Int(bpm.rounded())
                Text("\(rate)").accessibilityLabel("\(rate) beats per minute")
                if let peak {
                    let drop = max(0, Int(peak.rounded()) - rate)
                    if drop > 0 {
                        Label("\(drop)", systemImage: "arrow.down")
                            .foregroundStyle(dim ? WatchTheme.lowPower : theme.action)
                            .accessibilityLabel("Down \(drop) beats per minute from peak during rest")
                    }
                } else {
                    let reserve = max(profile.maxHeartRate() - profile.restingHeartRate, 40)
                    let zone = min(5, max(1, Int((bpm - profile.restingHeartRate) * 10 / reserve) - 4))
                    Text("Z\(zone)").foregroundStyle(dim ? WatchTheme.lowPower : theme.action)
                        .accessibilityLabel("Estimated zone \(zone)")
                }
            } else {
                Text("–").accessibilityLabel("Waiting for heart rate")
            }
        }.wristLine().foregroundStyle(dim ? WatchTheme.lowPower : theme.heart).accessibilityElement(children: .combine)
    }
}

struct WristBest: View {
    @Environment(\.trainingTheme) private var theme
    let count: Int
    var body: some View {
        Label(count == 1 ? "New best" : "\(count) new bests", systemImage: "trophy.fill")
            .wristLine(WatchTheme.title).foregroundStyle(theme.plate)
    }
}

struct WristRow: View {
    let name: String
    let value: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: WatchTheme.gap) {
                Text(name).foregroundStyle(WatchTheme.detail).fixedSize()
                Spacer(minLength: WatchTheme.flush)
                Text(value).bold().fixedSize()
            }
            VStack(alignment: .leading, spacing: WatchTheme.tight) {
                Text(name).foregroundStyle(WatchTheme.detail)
                Text(value).bold()
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.font(WatchTheme.note).accessibilityElement(children: .combine)
    }
}

struct WristDay: View {
    @Environment(\.trainingTheme) private var theme
    let title: String
    let index: Int
    let count: Int
    var body: some View {
        VStack(spacing: WatchTheme.tight) {
            HStack(spacing: WatchTheme.gap) {
                Text("Day \(index + 1) of \(count)").wristLine(WatchTheme.note)
                Image(systemName: "chevron.down").font(WatchTheme.small)
            }.foregroundStyle(theme.action)
            HStack(spacing: WatchTheme.space) {
                Text(title).wristFigure(theme.heading(WatchTheme.daySize))
                if theme.id == .forge {
                    Sleeve(count: count, selected: index).frame(width: WatchTheme.halfBar, height: WatchTheme.sleeve)
                } else {
                    TrainingMarks(values: (0..<count).map { $0 == index ? 1 : 0.58 }, selected: index)
                        .frame(width: WatchTheme.halfBar, height: WatchTheme.sleeve)
                }
            }
        }.frame(maxWidth: .infinity).contentShape(Rectangle())
            .accessibilityElement(children: .combine).accessibilityHint("Choose another day")
    }
}

struct WristHomeTools<Cardio: View>: View {
    let due: Bool
    let steps: Double?
    let weigh: () -> Void
    @ViewBuilder let cardio: () -> Cardio
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: WatchTheme.gap))
            : AnyLayout(HStackLayout(spacing: WatchTheme.gap))
        layout {
            cardio()
            Button(due ? "Weigh-in due" : "Weigh in", action: weigh)
                .buttonStyle(WristButton(role: .secondary))
        }
        if let steps {
            Label("\(Int(steps).formatted()) steps", systemImage: "figure.walk")
                .font(WatchTheme.note).foregroundStyle(WatchTheme.detail)
        }
    }
}

struct WristExercise: View {
    @Environment(\.trainingTheme) private var theme
    let name: String
    let complete: Bool
    var body: some View {
        HStack(spacing: WatchTheme.gap) {
            Text(name).font(WatchTheme.reading).multilineTextAlignment(.leading)
            Spacer(minLength: WatchTheme.flush)
            if complete {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.action)
                    .accessibilityLabel("Completed")
            }
        }.frame(minHeight: WatchTheme.touch).accessibilityElement(children: .combine)
    }
}

struct WristSet: View {
    @Environment(\.trainingTheme) private var theme
    let exercise: String
    let number: Int
    let pulse: WristPulse
    let tracking: Bool
    let lifting: Bool
    let durations: [Double]
    let previous: String?
    let unilateral: Bool
    var records = 0
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.isLuminanceReduced) private var dim
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(spacing: WatchTheme.tight) {
            if type.isAccessibilitySize {
                Text("\(exercise), set \(number)").wristFigure(WatchTheme.reading)
                pulse
            } else {
                Text(exercise).wristLine(WatchTheme.title)
                HStack(spacing: WatchTheme.gap) {
                    Text("Set \(number)").wristLine()
                    Spacer(minLength: WatchTheme.flush)
                    pulse
                }
            }
            if lifting && tracking && theme.id != .forge {
                WorkoutCounter(durations: durations, previous: previous)
            } else if lifting && tracking {
                HStack(spacing: WatchTheme.space) {
                    Text("\(durations.count)")
                        .wristFigure(WatchTheme.count)
                        .contentTransition(.numericText(value: Double(durations.count)))
                        .animation(reduce || dim ? nil : WatchTheme.landing, value: durations.count)
                        .accessibilityLabel("\(durations.count) reps")
                    if !dim {
                        VStack(alignment: .leading, spacing: WatchTheme.tight) {
                            if let duration = durations.last {
                                let seconds = Forge.number(duration, digits: 1)
                                Text("\(seconds) s/rep").wristLine()
                                    .foregroundStyle(theme.action)
                                    .accessibilityLabel("Last rep, \(seconds) seconds")
                            } else {
                                Text("Reps").wristLine()
                            }
                            if let previous, !type.isAccessibilitySize {
                                Text("Last set").font(WatchTheme.note).foregroundStyle(WatchTheme.detail)
                                Text(previous).wristLine(WatchTheme.note)
                            }
                        }
                    }
                }.frame(maxHeight: .infinity)
                if !dim && !type.isAccessibilitySize && !durations.isEmpty {
                    Sleeve(count: durations.count, selected: durations.count - 1, durations: durations)
                        .frame(maxWidth: WatchTheme.barWidth).frame(height: WatchTheme.trace)
                        .padding(.bottom, WatchTheme.gap)
                }
            } else {
                VStack(spacing: WatchTheme.gap) {
                    Text(tracking ? "Lift to start" : lifting ? "Set in progress" : "Manual reps")
                        .wristFigure(WatchTheme.split).foregroundStyle(dim ? WatchTheme.lowPower : theme.action)
                    if !dim {
                        if records > 0 { WristBest(count: records) }
                        if !tracking && lifting {
                            Text("Enter reps when you finish.").font(WatchTheme.note)
                        } else if let previous {
                            Text("Last \(previous)").wristLine(WatchTheme.note)
                        }
                        if unilateral && tracking { Text("Watch arm only").wristLine(WatchTheme.note) }
                    }
                }.frame(maxHeight: .infinity)
            }
            if !dim {
                Button(lifting ? "End set" : "Start set", action: action)
                    .buttonStyle(WristButton()).wristPrimary()
            }
        }.multilineTextAlignment(.center)
            .foregroundStyle(dim ? WatchTheme.lowPower : WatchTheme.ink)
    }
}

struct WristRest: View {
    @Environment(\.trainingTheme) private var theme
    let remaining: TimeInterval
    let pulse: WristPulse
    let next: Int
    let tracking: Bool
    let records: Int
    let skip: () -> Void
    @Environment(\.isLuminanceReduced) private var dim

    var body: some View {
        VStack(spacing: WatchTheme.tight) {
            if records > 0 && !dim { WristBest(count: records) }
            else { Text("Rest").wristLine(WatchTheme.title) }
            Text(Forge.time(ceil(remaining))).wristFigure(theme.figure(WatchTheme.clockSize)).displayInk(rest: true, large: true)
                .frame(maxHeight: .infinity)
                .accessibilityLabel("Rest remaining, \(Int(max(0, ceil(remaining)))) seconds")
            pulse
            if !dim {
                Text(tracking ? "Lift to start set \(next)" : "Next up, set \(next)")
                    .wristLine(WatchTheme.note).foregroundStyle(WatchTheme.detail)
                    .padding(.bottom, WatchTheme.gap)
                Button("Skip rest", action: skip).buttonStyle(WristButton()).wristPrimary()
            }
        }.foregroundStyle(dim ? WatchTheme.lowPower : WatchTheme.ink)
    }
}

/// Shared Crown field for plates, body weight and treadmill corrections.
/// Keep the suggested value intact until the wearer turns the Crown.
struct WristDial: View {
    @Environment(\.trainingTheme) private var theme
    @Binding var value: Double
    let unit: String
    let step: Double
    let maximum: Double
    var suspended = false
    @FocusState private var focused: Bool
    @Environment(\.isLuminanceReduced) private var dim

    var body: some View {
        HStack(spacing: WatchTheme.gap) {
            if theme.id == .forge {
                Text("\(Forge.number(value)) \(unit)").wristFigure(WatchTheme.value)
            } else {
                Text(Forge.number(value)).wristFigure(theme.figure(WatchTheme.valueSize)).displayInk()
                Text(unit).wristLine()
            }
            if !dim { Image(systemName: "digitalcrown.arrow.clockwise").font(WatchTheme.note) }
        }
        .foregroundStyle(dim ? WatchTheme.lowPower : theme.action)
        .frame(maxWidth: .infinity, minHeight: WatchTheme.touch)
        .contentShape(Rectangle())
        #if os(watchOS)
        .focusable().focused($focused)
        .digitalCrownRotation($value, from: 0, through: maximum, by: step,
                              sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
        .onTapGesture { focused = true }
        .onChange(of: suspended, initial: true) { if !suspended { focused = true } }
        #endif
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(unit == "km" ? "Distance" : "Weight")
        .accessibilityValue("\(Forge.number(value)) \(unit)")
        .accessibilityAdjustableAction { direction in
            value = min(maximum, max(0, value + (direction == .increment ? step : -step)))
        }
    }
}

struct WristLog: View {
    @Environment(\.trainingTheme) private var theme
    let number: Int
    let unit: WeightUnit
    @Binding var weight: Double
    @Binding var reps: Int
    let effort: Int?
    let grind: Double?
    let bests: RecordRules.StrengthBests
    let editing: Bool
    let options: () -> Void
    let save: () -> Void
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let hits = RecordRules.strength(weightKg: unit.convert(weight, to: .kg), reps: reps,
                                        bests: bests).filter { !$0.isBaseline }
        VStack(spacing: WatchTheme.gap) {
            Button(action: options) {
                VStack(spacing: WatchTheme.tight) {
                    HStack(spacing: WatchTheme.gap) {
                        Text("Set \(number)")
                        Spacer(minLength: WatchTheme.flush)
                        Text(effort.map { "Effort \($0)/10" } ?? "Effort")
                        Image(systemName: "ellipsis.circle").foregroundStyle(theme.action)
                    }.wristLine(WatchTheme.note)
                    if !hits.isEmpty {
                        Label(hits.count == 1 ? "New best if saved" : "\(hits.count) bests if saved", systemImage: "trophy.fill")
                            .wristLine(WatchTheme.small).foregroundStyle(theme.plate)
                    } else if let grind, !type.isAccessibilitySize {
                        Text("Grind \(Int(grind.rounded()))").wristLine(WatchTheme.small).foregroundStyle(WatchTheme.detail)
                    }
                }
            }.buttonStyle(WristButton(role: .quiet)).accessibilityHint("Rate effort or discard set")
            WristDial(value: $weight, unit: unit.rawValue, step: unit.step,
                      maximum: max(1500, weight), suspended: editing)
            HStack(spacing: WatchTheme.gap) {
                Button { reps -= 1 } label: { Image(systemName: "minus") }
                    .frame(width: WatchTheme.touch).disabled(reps == 0).accessibilityLabel("Remove rep")
                Text(type.isAccessibilitySize ? "\(reps)" : reps == 1 ? "1 rep" : "\(reps) reps").wristLine()
                    .accessibilityLabel("\(reps) reps")
                    .frame(maxWidth: .infinity)
                Button { reps += 1 } label: { Image(systemName: "plus") }
                    .frame(width: WatchTheme.touch).accessibilityLabel("Add rep")
            }.buttonStyle(WristButton(role: .secondary))
            Button("Save set", action: save).buttonStyle(WristButton()).wristPrimary().disabled(reps == 0)
        }.foregroundStyle(WatchTheme.ink)
    }
}

struct WristHistory: View {
    @Environment(\.trainingTheme) private var theme
    let current: [String]
    let previous: [String]

    var body: some View {
        if current.isEmpty && previous.isEmpty {
            Text("Save your first set to see it here.").font(WatchTheme.note)
        } else {
            rows("This workout", current)
            rows("Last workout", previous)
        }
    }

    @ViewBuilder private func rows(_ title: String, _ sets: [String]) -> some View {
        if !sets.isEmpty {
            Text(title).font(WatchTheme.title).foregroundStyle(theme.action)
            ForEach(sets.indices, id: \.self) { index in
                WristRow(name: "Set \(index + 1)", value: sets[index])
            }
        }
    }
}

struct WristFinish: View {
    @Environment(\.trainingTheme) private var theme
    let title: String
    let result: String
    let duration: TimeInterval

    var body: some View {
        VStack(spacing: WatchTheme.tight) {
            Text(title).wristLine(WatchTheme.title)
            Text(result).wristFigure(theme.figure(WatchTheme.valueSize)).displayInk()
            Text(Forge.time(duration)).wristLine().foregroundStyle(WatchTheme.detail)
                .accessibilityLabel("Elapsed time, \(Forge.time(duration))")
        }
    }
}

struct WristVitals: View {
    let heart: Double?
    let energy: Double?

    var body: some View {
        if let heart { WristRow(name: "Avg heart rate", value: "\(Int(heart.rounded())) bpm") }
        if let energy { WristRow(name: "Energy", value: "\(Int(energy)) kcal") }
    }
}

struct WatchRecords: View {
    @Environment(\.trainingTheme) private var theme
    let records: [PersonalRecord]
    let unit: WeightUnit

    var body: some View {
        if !records.isEmpty {
            WristBest(count: records.count)
            ForEach(records) { record in
                VStack(alignment: .leading, spacing: WatchTheme.tight) {
                    if record.cardioID == nil {
                        Text(record.subjectName).font(WatchTheme.note).foregroundStyle(WatchTheme.detail)
                    }
                    Text(record.kind.displayName).font(WatchTheme.title)
                    Text(formatted(record.value, record.kind)).font(WatchTheme.reading)
                        .foregroundStyle(theme.plate)
                    if let previous = record.previousValue {
                        Text("Was \(formatted(previous, record.kind))").font(WatchTheme.note)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func formatted(_ value: Double, _ kind: RecordKind) -> String {
        switch kind {
        case .mostReps: "\(Int(value)) reps"
        case .longestDistance: "\(Forge.number(value / 1000)) km"
        case .fastestPace: "\(Forge.time(value)) /km"
        case .topSprintSpeed: "\(Forge.number(value * 3.6, digits: 1)) km/h"
        default: "\(Forge.number(WeightUnit.kg.convert(value, to: unit))) \(unit.rawValue)"
        }
    }
}

struct WristEffort: View {
    let effort: Int?
    let choose: (Int?) -> Void
    let discard: () -> Void

    var body: some View {
        VStack(spacing: WatchTheme.gap) {
            Text("How hard was it?").font(WatchTheme.title)
            Text("1 easy, 10 all out").font(WatchTheme.note).foregroundStyle(WatchTheme.detail)
            Grid(horizontalSpacing: WatchTheme.tight, verticalSpacing: WatchTheme.gap) {
                ForEach(0..<2, id: \.self) { row in
                    GridRow {
                        ForEach(1...4, id: \.self) { column in rating(row * 4 + column) }
                    }
                }
                GridRow {
                    rating(9)
                    rating(10)
                    Button("Skip") { choose(nil) }.buttonStyle(WristButton(role: .secondary))
                        .accessibilityLabel("Skip rating").gridCellColumns(2)
                }
            }
            Button("Discard set", role: .destructive, action: discard)
                .buttonStyle(WristButton(role: .destructive)).padding(.top, WatchTheme.space)
        }
    }

    private func rating(_ n: Int) -> some View {
        Button { choose(n) } label: {
            Text(effort == n ? "✓\(n)" : "\(n)").wristLine()
        }.buttonStyle(WristButton(role: effort == n ? .primary : .secondary))
            .accessibilityLabel("Effort \(n) of 10")
            .accessibilityAddTraits(effort == n ? .isSelected : [])
    }
}

/// Alternative wrist composition. The previous load and tempo share one line
/// so a double-digit count still has the width of the entire face.
struct WorkoutCounter: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.isLuminanceReduced) private var dim
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var type
    let durations: [Double]
    let previous: String?

    private var showsMarks: Bool { !dim && !type.isAccessibilitySize && !durations.isEmpty }

    var body: some View {
        let count = durations.count
        let digits = theme.id == .wallTimer && count < 10 ? "0\(count)" : "\(count)"
        VStack(spacing: WatchTheme.tight) {
            if !dim {
                HStack(spacing: WatchTheme.gap) {
                    if let previous, !type.isAccessibilitySize {
                        Text("Last \(previous)")
                        Spacer(minLength: WatchTheme.flush)
                    }
                    if let last = durations.last {
                        Text("\(Forge.number(last, digits: 1)) s/rep")
                    }
                }.wristLine(WatchTheme.note).foregroundStyle(WatchTheme.detail)
            }
            Text(digits).wristFigure(theme.figure(WatchTheme.repSize))
                .displayInk(large: true)
                .contentTransition(.numericText(value: Double(count)))
                .animation(reduce || dim ? nil : WatchTheme.landing, value: count)
                .accessibilityLabel("\(count) reps")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showsMarks {
                RepProgress(durations: durations).padding(.bottom, WatchTheme.tight)
            }
        }
        .background {
            if !dim && theme.id == .thermal && !reduce {
                RadialGradient(colors: [TrainingTheme.heat[3].opacity(min(0.58, Double(count) * 0.055)),
                                         TrainingTheme.heat[2].opacity(0.2), .clear],
                               center: .bottom, startRadius: WatchTheme.flush, endRadius: WatchTheme.halfBar + WatchTheme.inset)
            } else if !dim && theme.id == .meetPoster {
                Halftone().opacity(0.56).frame(maxWidth: .infinity, alignment: .trailing).padding(.top, WatchTheme.section)
            }
        }
    }
}
