import SwiftUI
import WatchTrackKit

struct WristPulse: View {
    let pulse: PulseLine
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "heart.fill").foregroundStyle(Color(rgb: 0xFF514D))
            Text(pulse.bpm.map { WorkoutFormat.number($0, digits: 0) } ?? "–")
            Spacer()
        }.glance(.system(size: 16, weight: .semibold)).padding(.leading, 8)
            .frame(height: W.status, alignment: .bottomLeading)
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
                VStack(spacing: -side * 0.045) {
                    Text(placeholder ? "–" : String(count))
                        .font(.custom("ManropeExtraLight-ExtraBold", fixedSize: side * (count > 9 ? 0.218 : 0.247)))
                        .tracking(-side * 0.012)
                    Text(count == 1 ? "rep" : "reps").font(.system(size: min(12, side * 0.086), weight: .medium))
                        .foregroundStyle(Color(rgb: 0xD2D4EF))
                }.lineLimit(1).minimumScaleFactor(0.42).frame(width: side * 0.32)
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
                    VStack(spacing: 1) {
                        Color.clear.frame(height: W.status)
                        if let index {
                            WristPrint(count: previous?.reps ?? 0, times: previous?.times ?? [], placeholder: previous == nil)
                            Button { selecting = true } label: {
                                HStack(spacing: 4) {
                                    Text(plan.exercises[index]).fitLine(.system(size: 17, weight: .semibold))
                                    Image(systemName: "chevron.right").font(.caption2)
                                }.frame(maxWidth: .infinity, minHeight: 25).contentShape(Rectangle())
                            }
                            Text(previous?.detail ?? "First session").fitLine(.system(size: 15)).foregroundStyle(W.detail)
                        } else {
                            ZStack {
                                ImprintBloom(count: 8)
                                Text(plan.isRest ? plan.steps?.formatted() ?? "–" : "+")
                                    .fitLine(.imprint(20, .heavy)).frame(maxWidth: 46)
                            }
                            Text(plan.isRest ? "Steps today" : "Pick lifts as you go").fitLine(W.note)
                        }
                        Button { start(index) } label: {
                            ActionLine(title: plan.isRest ? "Mark rest day" : "Start", symbol: plan.isRest ? "checkmark" : "play.fill")
                        }.padding(.top, 6).handGestureShortcut(.primaryAction)
                    }.frame(height: max(192, proxy.size.height - 15)).padding(.bottom, 12)
                    if let note = plan.swapNote { Text(note).font(W.note).foregroundStyle(W.detail) }
                    if plan.days > 0 {
                        Button { choosing = true } label: { IndexRow(title: "Choose day", symbol: "calendar") }
                    }
                    Button { running = true } label: { IndexRow(title: "Cardio", symbol: "figure.run") }
                    MetricLine(name: "Steps", value: plan.steps?.formatted() ?? "–")
                    MetricLine(name: "This week", value: "\(plan.week.filter { $0 }.count) days")
                    if let sets = plan.previousSets { MetricLine(name: "Last time", value: "\(sets) sets") }
                }.padding(.horizontal, W.section).padding(.bottom, W.section)
            }.buttonStyle(.plain)
            .overlay(alignment: .topLeading) {
                Button { choosing = true } label: {
                    IndexLine(plan.title ?? "Free").padding(.horizontal, W.section)
                }.buttonStyle(.plain).disabled(plan.days == 0)
                    .background(.black).accessibilityHint("Choose day")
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
