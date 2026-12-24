import SwiftUI
import WatchTrackKit

/// Today's finished workout, shown instead of a plan. The next day waits below until tomorrow, or until it's asked for.
struct DoneToday: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    @Environment(PhoneAppModel.self) private var model
    let session: WorkoutSession
    let next: SplitDay?
    let cardio: () -> Void
    let trainNext: () -> Void

    var body: some View {
        let entries = session.orderedEntries.filter { !$0.sets.isEmpty }
        let sets = entries.flatMap(\.sets)
        let unit = model.profile.unit
        let volume = sets.reduce(0.0) { $0 + $1.unit.convert($1.weight, to: unit) * Double($1.reps) }
        let ended = session.endedAt ?? session.startedAt
        let length = WorkoutFormat.time(ended.timeIntervalSince(session.startedAt))
        VStack(alignment: .leading, spacing: theme.id == .imprint ? 12 : 20) {
            if theme.id == .imprint {
                VStack(alignment: .leading, spacing: 3) {
                    AdaptiveRow {
                        Text("\(session.dayTitle) done").font(.imprint(47, .heavy)).tracking(-2.5).lineLimit(2).minimumScaleFactor(0.62)
                        Spacer()
                        Text(Date.now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                            .font(.imprint(14, .medium)).foregroundStyle(Color.printMuted).fixedSize()
                    }
                    Text("Finished at \(ended.formatted(date: .omitted, time: .shortened))").printHint()
                }
                if !entries.isEmpty {
                    // One bloom per exercise, from its longest set.
                    HStack(spacing: -12) {
                        ForEach(entries.prefix(4)) { entry in
                            let top = entry.sets.max { $0.reps < $1.reps }
                            ImprintBloom(count: top?.reps ?? 0, durations: top?.metrics?.repDurations ?? []).aspectRatio(1, contentMode: .fit)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: 150).accessibilityHidden(true)
                    ImprintStats(items: [("Duration", length), ("Sets", String(sets.count)),
                                         ("Volume", "\(WorkoutFormat.number(volume, digits: 0)) \(unit.rawValue)")])
                }
            } else {
                TrailScene(progress: 1, camp: true).frame(height: 190).clipShape(PixelKey())
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(session.dayTitle) done").font(theme.heading(46)).lineLimit(2).minimumScaleFactor(0.6)
                    Text("Finished at \(ended.formatted(date: .omitted, time: .shortened))").foregroundStyle(.logSecondary)
                }
                if !entries.isEmpty {
                    AdaptiveRow {
                        Text(length)
                        Spacer()
                        Text(sets.count == 1 ? "1 set" : "\(sets.count) sets")
                        Spacer()
                        Text("\(WorkoutFormat.number(volume, digits: 0)) \(unit.rawValue)")
                    }.font(.title3.bold().monospacedDigit())
                }
            }
            if !entries.isEmpty {
                NavigationLink("See workout") { SessionDetail(session: session) }.buttonStyle(LiftButton())
            }
            Button("Cardio", systemImage: "figure.run", action: cardio).buttonStyle(LiftButton(secondary: true))
            if let next {
                AdaptiveRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Next workout").font(.subheadline).foregroundStyle(theme.id == .imprint ? Color.printMuted : Color.logSecondary)
                        PageHeading(next.title)
                    }.accessibilityElement(children: .combine)
                    Spacer(minLength: 8)
                    Button(next.isRest ? "Open now" : "Train now", action: trainNext)
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                        .foregroundStyle(theme.accent(mode))
                        .accessibilityHint("Shows \(next.title) today instead of waiting")
                }.padding(.top, 6)
            }
        }
    }
}
