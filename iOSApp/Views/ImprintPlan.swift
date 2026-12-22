import SwiftUI
import WatchTrackKit

/// The ribbon and weight both refer to the same top set from the last session.
struct PlannedLift: Identifiable {
    let exercise: ExerciseDefinition
    let sets: [SetLog]
    var id: String { exercise.id }
    var top: SetLog? {
        sets.max { $0.unit.convert($0.weight, to: .kg) < $1.unit.convert($1.weight, to: .kg) }
    }
}

struct ImprintPlan<Actions: View>: View {
    let day: SplitDay
    let lifts: [PlannedLift]
    let unit: WeightUnit
    @Binding var choice: String?
    @ViewBuilder let actions: () -> Actions

    private var index: Int { lifts.firstIndex { $0.id == choice } ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            AdaptiveRow {
                Text(day.title).font(.imprint(47, .heavy)).tracking(-2.5).lineLimit(2).minimumScaleFactor(0.62)
                Spacer()
                Text(Date.now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    .font(.imprint(14, .medium)).foregroundStyle(Color.printMuted).fixedSize()
            }
            let count = lifts.reduce(0) { $0 + $1.sets.count }
            let exercises = lifts.count == 1 ? "1 exercise" : "\(lifts.count) exercises"
            let sets = count == 1 ? "1 set" : "\(count) sets"
            Text(exercises + (count == 0 ? "" : "  ·  \(sets) last time")).printHint()
            if !lifts.isEmpty {
                ribbon
                NavigationLink { ExerciseDetail(exercise: lifts[index].exercise) } label: {
                    HStack(spacing: 6) {
                        Text(lifts[index].exercise.name).font(.imprint(21, .bold)).tracking(-0.6)
                        Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Color.printAccent)
                    }.frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("View progress")
                VStack(spacing: 10, content: actions).padding(.vertical, 10)
                AdaptiveRow {
                    PageHeading("Start with")
                    Spacer(minLength: 0)
                    Text("Last top set").printHint()
                }.padding(.top, 10).padding(.bottom, 5)
                ForEach(lifts) { lift in
                    let active = lift.id == lifts[index].id
                    Button { choice = lift.id } label: {
                        HStack(spacing: 12) {
                            Circle().strokeBorder(active ? Color.printAccent : Color.printMuted.opacity(0.5), lineWidth: active ? 5 : 1.5)
                                .frame(width: 19, height: 19)
                            AdaptiveRow {
                                Text(lift.exercise.name).font(.imprint(16)).tracking(-0.4).multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if let set = lift.top {
                                    Text("\(WorkoutFormat.number(set.unit.convert(set.weight, to: unit))) \(unit.rawValue) × \(set.reps)")
                                        .font(.imprint(14, .medium)).monospacedDigit()
                                        .foregroundStyle(active ? Color.printAccent : .printMuted)
                                        .lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
                                }
                            }
                        }.foregroundStyle(active ? Color.printAccent : .printText)
                            .padding(.horizontal, 12).padding(.vertical, 6).frame(minHeight: 46)
                            .background(active ? Color.printTile : .clear, in: RoundedRectangle(cornerRadius: 16))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                        .contextMenu {
                            NavigationLink("View progress") { ExerciseDetail(exercise: lift.exercise) }
                        }
                }
            } else {
                VStack(spacing: 10, content: actions)
            }
        }
    }

    private var ribbon: some View {
        let set = lifts[index].top
        return ZStack {
            if lifts.count > 1 {
                HStack {
                    neighbor((index + lifts.count - 1) % lifts.count, left: true)
                    Spacer()
                    neighbor((index + 1) % lifts.count, left: false)
                }
            }
            NavigationLink {
                ExerciseDetail(exercise: lifts[index].exercise)
            } label: {
                ZStack {
                    ImprintBloom(count: set?.reps ?? 8, durations: set?.metrics?.repDurations ?? [])
                    VStack(spacing: -2) {
                        Text(set.map { String($0.reps) } ?? "–").font(.imprint(36, .heavy)).tracking(-1.8)
                        Text(set?.reps == 1 ? "rep" : "reps").font(.imprint(12)).foregroundStyle(Color.printMuted)
                    }.frame(width: 55, height: 58).lineLimit(1).minimumScaleFactor(0.5)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                }.frame(width: 170, height: 170).contentShape(Circle())
            }.buttonStyle(.plain).accessibilityLabel("View progress for \(lifts[index].exercise.name)")
                .accessibilityValue(set.map { "\($0.reps) reps last time" } ?? "First session")
        }.frame(maxWidth: .infinity).clipped().padding(.horizontal, -24)
    }

    private func neighbor(_ i: Int, left: Bool) -> some View {
        let set = lifts[i].top
        return Button { choice = lifts[i].id } label: {
            ImprintBloom(count: set?.reps ?? 8, durations: set?.metrics?.repDurations ?? [])
                .frame(width: 168, height: 168).opacity(0.36)
                .frame(width: 79, alignment: left ? .trailing : .leading).clipped().contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("Choose \(lifts[i].exercise.name)")
    }
}
