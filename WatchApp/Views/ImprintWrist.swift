import SwiftUI
import WatchKit
import WatchTrackKit

/// The SE clock sits closer to the top edge than on the larger rounded displays.
enum Wrist {
    private static let height = WKInterfaceDevice.current().screenBounds.height
    static let compact = height < 210
    static let status: CGFloat = compact ? 25 : height < 240 ? 30 : 37
    static let bottom: CGFloat = compact ? 8 : 14
    static let inset: CGFloat = compact ? 8 : 12
    static let tile = Color(rgb: 0x21212E)
    static let key = Color(rgb: 0x2B2B3D)
    static let secondary = Color(rgb: 0xC0C1D9)
    static let heading = Font.headline.weight(.semibold)
}

struct WristPulse: View {
    let pulse: PulseLine
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "heart.fill").foregroundStyle(TrainingTheme(.imprint).heart)
            Text(pulse.bpm.map { WorkoutFormat.number($0, digits: 0) } ?? "–")
            Spacer()
        }.glance(.system(size: 16, weight: .semibold).monospacedDigit()).padding(.leading, Wrist.compact ? 3 : 8)
            .frame(height: Wrist.status, alignment: .bottomLeading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(pulse.bpm.map { "\(Int($0)) beats per minute" } ?? "Finding pulse")
    }
}

struct WristPrint: View {
    let count: Int
    var times: [Double] = []
    var placeholder = false

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                ImprintBloom(count: placeholder ? 8 : count, durations: times).scaleEffect(1.07)
                // Drop the unit before it would touch a petal on a small thumbnail.
                VStack(spacing: -2) {
                    Text(placeholder ? "–" : String(count))
                        .font(.custom("ManropeExtraLight-ExtraBold", fixedSize: max(16, side * 0.245)))
                        .monospacedDigit()
                    if side >= 76 && !placeholder {
                        Text(count == 1 ? "rep" : "reps").font(.system(size: min(12, max(9, side * 0.10)), weight: .medium))
                            .foregroundStyle(Wrist.secondary)
                    }
                }.lineLimit(1).minimumScaleFactor(0.5).frame(width: max(24, side * 0.35))
                    .background(Circle().fill(.black).frame(width: side * 0.43, height: side * 0.43))
            }.accessibilityElement(children: .ignore).accessibilityLabel(placeholder ? "First session" : "\(count) reps")
        }
    }
}

struct WristPlan: View {
    let plan: TodayPlan
    let start: (Int?) -> Void
    @Binding var choosing: Bool
    @Binding var running: Bool
    @State private var lift = 0
    @State private var selecting = false

    private var index: Int? { plan.exercises.indices.contains(lift) ? lift : plan.exercises.indices.first }
    private var previous: TodayPlan.Previous? {
        guard let index, plan.previous.indices.contains(index) else { return nil }
        return plan.previous[index]
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 6) {
                    VStack(spacing: 2) {
                        Color.clear.frame(height: Wrist.status)
                        if let index {
                            Button { selecting = true } label: {
                                VStack(spacing: 1) {
                                    WristPrint(count: previous?.reps ?? 0, times: previous?.times ?? [], placeholder: previous == nil)
                                    HStack(spacing: 4) {
                                        Text(plan.exercises[index]).fitLine(Wrist.heading)
                                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(TrainingTheme.lilac)
                                    }
                                    if let done = plan.doneToday {
                                        Text("\(done) done. This is next").fitLine(W.note).foregroundStyle(TrainingTheme.mint)
                                    } else {
                                        Text(previous?.detail ?? "First session")
                                            .fitLine(W.note).foregroundStyle(Wrist.secondary)
                                    }
                                }.frame(maxWidth: .infinity).contentShape(Rectangle())
                            }.accessibilityHint("Choose a different first exercise")
                        } else if plan.isRest {
                            Spacer(minLength: 0)
                            Image(systemName: "figure.walk").foregroundStyle(TrainingTheme.mint)
                            Text(plan.steps?.formatted() ?? "–").fitLine(.imprint(39, .heavy)).tracking(-1)
                            Text("Steps today").fitLine(W.note).foregroundStyle(Wrist.secondary)
                            Spacer(minLength: 0)
                        } else {
                            ZStack {
                                ImprintBloom(count: 8)
                                Image(systemName: "plus").font(.headline.bold()).accessibilityHidden(true)
                            }
                            Text("Pick lifts as you go").fitLine(W.note).foregroundStyle(Wrist.secondary)
                        }
                        Button { start(index) } label: {
                            ActionLine(title: plan.isRest ? "Log rest day" : "Start", symbol: plan.isRest ? "checkmark" : "play.fill")
                        }.padding(.top, 4).handGestureShortcut(.primaryAction)
                    }.frame(height: proxy.size.height - Wrist.bottom).padding(.bottom, Wrist.bottom)
                    if let note = plan.swapNote { Text(note).font(W.note).foregroundStyle(W.detail) }
                    if plan.days > 0 {
                        Button { choosing = true } label: { IndexRow(title: "Choose day", symbol: "calendar", navigates: true) }
                    }
                    Button { running = true } label: { IndexRow(title: "Cardio", symbol: "figure.run", navigates: true) }
                    if !plan.isRest { MetricLine(name: "Steps", value: plan.steps?.formatted() ?? "–") }
                    let days = plan.week.filter { $0 }.count
                    MetricLine(name: "This week", value: "\(days) \(days == 1 ? "day" : "days")")
                    ScaleTrack(mode: .week, values: plan.week).frame(height: W.trace)
                    if let sets = plan.previousSets { MetricLine(name: "Last time", value: sets == 1 ? "1 set" : "\(sets) sets") }
                }.padding(.horizontal, Wrist.inset).padding(.bottom, W.section)
            }.buttonStyle(.plain)
            .overlay(alignment: .topLeading) {
                if plan.days > 0 {
                    Button { choosing = true } label: {
                        IndexLine(plan.title ?? "Free").padding(.horizontal, Wrist.inset)
                            .background(.black).frame(minHeight: 40, alignment: .topLeading)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("Choose day")
                } else {
                    IndexLine("Free").padding(.horizontal, Wrist.inset).background(.black)
                }
            }
        }.ignoresSafeArea(.container, edges: .vertical)
        .sheet(isPresented: $selecting) {
            WatchColumn {
                Text("First lift").font(W.title).foregroundStyle(TrainingTheme.lilac)
                ForEach(plan.exercises.indices, id: \.self) { i in
                    Button { lift = i; selecting = false } label: {
                        IndexRow(title: plan.exercises[i], selected: index == i)
                    }
                }
            }
        }
        .onChange(of: plan.exercises) { lift = 0 }
    }
}

/// A fixed touch area keeps adjacent actions aligned as the labels change.
struct WristKey: View {
    let title: String
    var primary = false

    var body: some View {
        Text(title).fitLine(W.title).padding(.horizontal, 7)
            .frame(maxWidth: .infinity, minHeight: W.touch)
            .foregroundStyle(primary ? TrainingTheme.midnight : W.ink)
            .background(primary ? TrainingTheme.lilac : Wrist.key, in: Capsule())
            .contentShape(Rectangle())
    }
}
