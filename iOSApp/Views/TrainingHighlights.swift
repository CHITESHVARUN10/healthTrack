import SwiftUI
import WatchTrackKit

/// Seven actual days ending today. The calendar menu still selects any split
/// day, including one that hasn't been trained this week.
struct TrainingWeek: View {
    let sessions: [WorkoutSession]
    let split: TrainingSplit
    /// The day planned for today, shown until something has been trained.
    let today: SplitDay?
    @Binding var selected: UUID?

    var body: some View {
        let calendar = Calendar.current
        HStack(spacing: 5) {
            ForEach(-6...0, id: \.self) { offset in
                let date = calendar.date(byAdding: .day, value: offset, to: .now) ?? .now
                let session = sessions.first { $0.isFinished && calendar.isDate($0.startedAt, inSameDayAs: date) }
                let day = session.flatMap(split.day(for:))
                let active = offset == 0
                let target = active ? day ?? today : day
                Button { selected = active ? nil : target?.id } label: {
                    DayCell(date: date, index: target.flatMap { split.position(of: $0) }, today: active)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(target == nil)
                    .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).day().month()))
                    .accessibilityValue((target?.title ?? "No split workout") + (active && day != nil ? ", done" : ""))
                    .accessibilityHint(target == nil ? "" : "Choose this split day")
            }
        }
    }
}

private struct DayCell: View {
    @Environment(\.trainingTheme) private var theme
    let date: Date
    let index: Int?
    let today: Bool

    var body: some View {
        let letter = date.formatted(.dateTime.weekday(.narrow))
        let color = index.map(theme.day) ?? theme.panel
        VStack(spacing: 5) {
            Text(letter).font(.caption.bold())
            if theme.id == .imprint {
                Circle().fill(color).frame(width: 12, height: 12)
                    .overlay { if today { Circle().stroke(TrainingTheme.lilac, lineWidth: 2).padding(-4) } }
            } else {
                Image(systemName: today ? "flag.fill" : "diamond.fill")
                    .font(.caption).foregroundStyle(color)
            }
        }
    }
}

struct TrainingHighlight: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(PhoneAppModel.self) private var model
    let exercise: ExerciseDefinition
    @State private var recent = Memo<[SessionRecord]>()

    var body: some View {
        let end = Date.now
        let unit = model.profile.unit
        let start = end.addingTimeInterval(-30 * 86400)
        let records = recent.value(for: [AnyHashable(model.stamp), AnyHashable(exercise.id)]) {
            model.queries.records(since: start.addingTimeInterval(-30 * 86400), exerciseID: exercise.id)
        }
        let points = ProgressAnalytics.points(for: exercise.id, in: records, unit: unit)
        let previous = points.filter { $0.date < start }.map(\.topWeight).max()
        let top = points.filter { $0.date >= start }.map(\.topWeight).max()
        if let top, top > 0, points.count > 1 {
            let verdict = ProgressAnalytics.verdict(for: exercise.id, in: records, unit: unit, end: end)
            let recent = Array(points.suffix(12))
            let values = recent.map(\.topWeight)
            let floor = (values.min() ?? 0) * 0.92
            let span = max(0.01, (values.max() ?? 0) - floor)
            NavigationLink { ExerciseDetail(exercise: exercise) } label: {
                VStack(alignment: .leading, spacing: 9) {
                    AdaptiveRow {
                        Text(exercise.name).font(.headline)
                        Spacer()
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(WorkoutFormat.number(top)).font(theme.figure(38))
                            Text(unit.rawValue).font(.headline)
                        }.accessibilityLabel("Top weight \(WorkoutFormat.number(top)) \(unit.rawValue)")
                    }
                    TrainingMarks(values: values.map { ($0 - floor) / span }).frame(height: 65)
                    AdaptiveRow {
                        if let previous {
                            let change = top - previous
                            Text(change == 0 ? "Same top weight" :
                                    "\(change > 0 ? "+" : "")\(WorkoutFormat.number(change)) \(unit.rawValue) in 30 days")
                        }
                        if let delta = verdict.grindChangeAtMatchedWeight {
                            let points = Int(abs(delta).rounded())
                            let label = delta < 0 ? "less grind" : "more grind"
                            Text(points == 0 ? "Same effort" : "\(points) points \(label)")
                                .accessibilityLabel("\(points) points \(label) at matched weights")
                        }
                    }.font(.subheadline.weight(.semibold))
                }.modifier(TrainingPanel()).multilineTextAlignment(.leading)
            }.buttonStyle(.plain)
        }
    }
}
