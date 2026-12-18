import SwiftData
import SwiftUI
import WatchTrackKit

struct WatchCheckIn: View {
    @Environment(WatchAppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Environment(\.isLuminanceReduced) private var dim
    @Query(sort: \BodyMeasurement.date, order: .reverse) private var entries: [BodyMeasurement]
    @State private var steps: Double?
    @State private var editing = false

    var body: some View {
        let last = entries.first { $0.weightKg != nil }
        let unit = model.profile.unit
        let due = CheckInSchedule(lastWeighIn: last?.date, hasHeight: true,
                                  intervalDays: model.profile.weighInIntervalDays).isWeightDue()
        VStack(spacing: 8) {
            if !dim {
                Button(due ? "Weigh-in due" : "Weigh in", systemImage: "scalemass") { editing = true }
                    .buttonStyle(LiftButton(secondary: !due))
                if let steps, steps > 0 {
                    Label("\(Int(steps)) steps", systemImage: "figure.walk").font(.footnote)
                }
            }
        }
        .sheet(isPresented: $editing) {
            CrownEntry(title: "Weigh in", suffix: unit.rawValue,
                       initial: last?.weightKg.map { WeightUnit.kg.convert($0, to: unit) } ?? (unit == .kg ? 70 : 155),
                       step: 0.1, maximum: unit == .kg ? 650 : 1433) { weight in
                let log = BodyLog(context: model.container.mainContext)
                let (_, item) = log.log(weight: weight, unit: unit, source: "watch")
                SyncEngine.shared.send(item)
            }
        }
        .task(id: "\(phase)-\(dim)") {
            if phase == .active && !dim {
                steps = await HealthService.shared.steps(from: Calendar.current.startOfDay(for: .now), to: .now)
            }
        }
    }
}

struct CrownEntry: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Bool
    @Environment(\.isLuminanceReduced) private var dim
    let title: String
    let suffix: String
    let step: Double
    let maximum: Double
    let save: (Double) -> Void
    @State private var value: Double

    init(title: String, suffix: String, initial: Double, step: Double, maximum: Double,
         save: @escaping (Double) -> Void) {
        self.title = title
        self.suffix = suffix
        self.step = step
        self.maximum = maximum
        self.save = save
        _value = State(initialValue: min(maximum, max(0, (initial / step).rounded() * step)))
    }

    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(.headline).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
            Text("\(Forge.number(value)) \(suffix)")
                .font(Forge.figure(46)).lineLimit(1).minimumScaleFactor(0.5)
                .foregroundStyle(dim ? Forge.chalk : Forge.powder)
                .focusable().focused($focus)
                .digitalCrownRotation($value, from: 0, through: maximum, by: step, sensitivity: .high,
                                      isContinuous: false, isHapticFeedbackEnabled: true)
                .accessibilityAdjustableAction { direction in
                    value = min(maximum, max(0, value + (direction == .increment ? step : -step)))
                }
            if !dim { Text("Turn the Crown").font(.footnote).foregroundStyle(.secondary) }
            Button("Save") {
                save((value / step).rounded() * step)
                Haptics.saved()
                dismiss()
            }.buttonStyle(LiftButton()).disabled((value / step).rounded() <= 0)
        }.onAppear { focus = true }
    }
}

struct WatchRecords: View {
    @Environment(\.isLuminanceReduced) private var dim
    let records: [PersonalRecord]
    var compact = false
    var body: some View {
        if !records.isEmpty && !dim {
            VStack(spacing: 4) {
                Label(records.count == 1 ? "New best" : "\(records.count) new bests", systemImage: "trophy.fill")
                    .font(.headline).foregroundStyle(Forge.saffron)
                if !compact {
                    ForEach(records) { record in
                        Text(record.kind.displayName).font(.footnote.bold())
                        Text(record.subjectName).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

#Preview("Treadmill correction") {
    CrownEntry(title: "Treadmill distance", suffix: "km", initial: 4.75, step: 0.01, maximum: 250) { _ in }
        .frame(width: 205, height: 251)
}

#Preview("Weigh in") {
    CrownEntry(title: "Weigh in", suffix: "kg", initial: 79.6, step: 0.1, maximum: 650) { _ in }
        .frame(width: 205, height: 251)
}

#Preview("New best during rest") {
    let record = PersonalRecord(kind: .heaviestWeight, subjectID: "barbell-curl", subjectName: "Barbell curl",
                                value: 32.5, achievedAt: .now, previousValue: 30)
    VStack {
        Text("Barbell curl").font(.headline)
        WatchRecords(records: [record], compact: true)
        RestClock(end: .now.addingTimeInterval(85))
        Button("Skip rest") {}.buttonStyle(LiftButton())
    }.frame(width: 185).frame(width: 205, height: 251)
}
