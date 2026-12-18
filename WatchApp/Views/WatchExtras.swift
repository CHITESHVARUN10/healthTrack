import SwiftData
import SwiftUI
import WatchTrackKit

struct WatchCheckIn<Cardio: View>: View {
    @ViewBuilder let cardio: () -> Cardio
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
        WristHomeTools(due: due, steps: steps, weigh: { editing = true }, cardio: cardio)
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
        VStack(spacing: WatchTheme.space) {
            Text(title).font(WatchTheme.title).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(WatchTheme.scale)
            WristDial(value: $value, unit: suffix, step: step, maximum: maximum)
            Text("Turn the Crown").font(WatchTheme.note).foregroundStyle(WatchTheme.detail)
            Button("Save") {
                save((value / step).rounded() * step)
                Haptics.saved()
                dismiss()
            }.buttonStyle(WristButton()).wristPrimary().disabled((value / step).rounded() <= 0)
        }.padding(.horizontal, WatchTheme.inset)
    }
}
