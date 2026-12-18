import SwiftUI
import WatchTrackKit

/// Seven actual days ending today. The calendar menu still selects any split
/// day, including one that hasn't been trained this week.
struct TrainingWeek: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    let sessions: [WorkoutSession]
    let split: TrainingSplit
    let today: SplitDay
    @Binding var selected: UUID?

    var body: some View {
        let calendar = Calendar.current
        HStack(spacing: theme.id == .wallTimer ? 0 : 5) {
            ForEach(-6...0, id: \.self) { offset in
                let date = calendar.date(byAdding: .day, value: offset, to: .now) ?? .now
                let session = sessions.first { $0.isFinished && calendar.isDate($0.startedAt, inSameDayAs: date) }
                let day = session?.splitID == split.id ? split.days.first { $0.index == session?.splitDayIndex } : nil
                let active = offset == 0
                let target = active ? today : day
                let scores = session?.entries.flatMap(\.sets).compactMap { $0.metrics?.grind } ?? []
                let grind = scores.isEmpty ? nil : scores.reduce(0,+) / Double(scores.count)
                Button { selected = target?.id } label: {
                    DayCell(date: date, index: target?.index, grind: grind, today: active)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(target == nil)
                    .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).day().month()))
                    .accessibilityValue(target?.title ?? "No split workout")
                    .accessibilityHint(target == nil ? "" : "Choose this split day")
            }
        }
        .padding(.horizontal, theme.id == .wallTimer ? 6 : 0)
        .background(theme.id == .wallTimer ? theme.panel : .clear, in: RoundedRectangle(cornerRadius: theme.corner))
    }
}

private struct DayCell: View {
    @Environment(\.trainingTheme) private var theme
    let date: Date
    let index: Int?
    let grind: Double?
    let today: Bool

    var body: some View {
        let letter = date.formatted(.dateTime.weekday(.narrow))
        let color = index.map(theme.day) ?? theme.ink(theme.scheme ?? .light).opacity(0.12)
        switch theme.id {
        case .forge: EmptyView()
        case .bumperPlate:
            VStack(spacing: 4) {
                Text(letter).font(.caption.bold())
                RoundedRectangle(cornerRadius: 5)
                    .fill(color.opacity(today ? 1 : 0.4)).frame(height: 25)
                    .overlay { if today { RoundedRectangle(cornerRadius: 5).strokeBorder(.black, lineWidth: 2) } }
            }
        case .thermal:
            VStack(spacing: 4) {
                Text(letter).font(.caption.bold())
                Capsule().fill(grind.map { TrainingTheme.temperature($0 / 100) } ?? theme.panel)
                    .frame(height: 24)
                    .overlay { if today { Capsule().strokeBorder(.white, lineWidth: 2) } }
            }
        case .meetPoster:
            Text(today ? "Today" : letter).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.65)
                .foregroundStyle(today || color == TrainingTheme.blue ? .white : TrainingTheme.printInk)
                .frame(maxWidth: .infinity, minHeight: 35)
                .background(today ? TrainingTheme.printInk : color)
        case .wallTimer:
            Text(letter).font(.custom("TrackDoto", size: 21, relativeTo: .headline))
                .foregroundStyle(today ? .black : index == nil ? Color(rgb: 0x9FB3BF) : TrainingTheme.amber)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(today ? TrainingTheme.amber : .clear, in: RoundedRectangle(cornerRadius: 6))
        }
    }
}

struct TrainingHighlight: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(PhoneAppModel.self) private var model
    let exercise: ExerciseDefinition
    let sessions: [WorkoutSession]

    var body: some View {
        let end = Date.now
        let unit = model.profile.unit
        let start = end.addingTimeInterval(-30 * 86400)
        let records = sessions.filter { $0.isFinished && $0.startedAt >= start.addingTimeInterval(-30 * 86400) }.map(\.record)
        let points = ProgressAnalytics.points(for: exercise.id, in: records, unit: unit)
        let previous = points.filter { $0.date < start }.map(\.topWeight).max()
        let top = points.filter { $0.date >= start }.map(\.topWeight).max()
        if let top, top > 0, points.count > 1 {
            let verdict = ProgressAnalytics.verdict(for: exercise.id, in: records, unit: unit, end: end)
            let recent = Array(points.suffix(12))
            let scores = recent.compactMap(\.averageGrind)
            let thermal = theme.id == .thermal && scores.count == recent.count
            let values = recent.map(\.topWeight)
            let floor = (values.min() ?? 0) * 0.92
            let span = max(0.01, (values.max() ?? 0) - floor)
            NavigationLink { ExerciseDetail(exercise: exercise) } label: {
                VStack(alignment: .leading, spacing: 9) {
                    AdaptiveRow {
                        Text(exercise.name).font(.headline)
                        Spacer()
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(Forge.number(top)).font(theme.figure(38)).displayInk()
                            Text(unit.rawValue).font(.headline)
                        }.accessibilityLabel("Top weight \(Forge.number(top)) \(unit.rawValue)")
                    }
                    if thermal { Text("Grind by session, oldest first").font(.caption) }
                    TrainingMarks(values: thermal ? scores.map { _ in 1 } : values.map { ($0 - floor) / span },
                                  heat: thermal ? scores.map { $0 / 100 } : [],
                                  selected: theme.id == .meetPoster ? recent.count - 1 : nil)
                        .frame(height: thermal ? 45 : 65)
                    AdaptiveRow {
                        if let previous {
                            let change = top - previous
                            Text(change == 0 ? "Same top weight" :
                                    "\(change > 0 ? "+" : "")\(Forge.number(change)) \(unit.rawValue) in 30 days")
                        }
                        if let delta = verdict.grindChangeAtMatchedWeight {
                            let points = Int(abs(delta).rounded())
                            let label = thermal ? (delta < 0 ? "cooler" : "hotter") : (delta < 0 ? "less grind" : "more grind")
                            Text(points == 0 ? "Same effort" : "\(points) points \(label)")
                                .background(theme.id == .meetPoster ? TrainingTheme.yellow : .clear)
                                .accessibilityLabel("\(points) points \(label) at matched weights")
                        }
                    }.font(.subheadline.weight(.semibold))
                }.modifier(TrainingPanel()).multilineTextAlignment(.leading)
            }.buttonStyle(.plain)
        }
    }
}
