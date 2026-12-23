import HealthKit
import SwiftUI
import WatchTrackKit

struct CardioStart: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(PhoneCardioTracker.self) private var cardio
    @Environment(LiveWorkoutMirror.self) private var live
    @State private var mode: CardioMode?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if theme.id == .imprint {
                LogPage {
                    ImprintTitle("Cardio")
                    PaceWaves(pace: 305).frame(height: 130).padding(.horizontal, -24)
                    VStack(spacing: 0) {
                        ForEach(CardioMode.allCases) { activity in
                            Button { mode = activity } label: {
                                ImprintEntry(title: activity.displayName, value: activity.isIndoor ? "Watch" : "", icon: activity.symbol)
                            }.buttonStyle(.plain)
                            ImprintRule()
                        }
                    }
                }
            } else {
                List {
                    ForEach([false, true], id: \.self) { indoor in
                        Section(indoor ? "Treadmill on watch" : "Outdoors") {
                            ForEach(CardioMode.allCases.filter { $0.isIndoor == indoor }) { activity in
                                Button { mode = activity } label: {
                                    Label(activity.displayName, systemImage: activity.symbol)
                                        .font(.headline).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                }
                            }
                        }
                    }
                }
            }
        }
        .printNavigation(theme, title: "Cardio", context: "Choose activity").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        .confirmationDialog(mode?.displayName ?? "Cardio", isPresented: Binding(get: { mode != nil }, set: {
            if !$0 { mode = nil }
        }), titleVisibility: .visible, presenting: mode) { activity in
            if !activity.isIndoor {
                // The phone measures cardio with GPS, which can't follow a treadmill.
                Button("Start on iPhone") { dismiss(); cardio.start(activity) }
            }
            Button("Start on watch") {
                dismiss()
                Task { await live.startOnWatch(activity) }
            }
        } message: { activity in
            Text(activity == .sprintIntervals ? "On watch, Run detects sprints automatically. Watch results appear in History after sync." :
                 "Watch cardio controls stay on your wrist. Results appear in History after sync.")
        }
    }
}

struct PhoneCardioView: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(PhoneCardioTracker.self) private var cardio
    @State private var finishing = false
    @Binding var summary: CardioSession?

    var body: some View {
        LogPage {
            if theme.id == .imprint {
                let pace = cardio.speed > 0.3 ? 1000 / cardio.speed : nil
                ImprintTitle(cardio.mode.displayName)
                ImprintNumber(value: WorkoutFormat.number(cardio.distance / 1000), unit: "km", size: 81)
                Text("Distance").printHint()
                if cardio.route.count > 1 {
                    LiveRouteMap(route: cardio.route).frame(height: 240)
                } else {
                    PaceWaves(pace: pace).frame(height: 200).padding(.horizontal, -24)
                }
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    ImprintStats(items: [("Moving time", WorkoutFormat.time(cardio.elapsed(at: time.date))),
                                         ("Pace / km", pace.map(WorkoutFormat.time) ?? "–"),
                                         ("Heart rate", cardio.heartRate.map { "\(Int($0)) bpm" } ?? "–")])
                }
                if !cardio.status.isEmpty { Text(cardio.status).printHint() }
                AdaptiveRow {
                    Button("End workout") {
                        if !cardio.paused { cardio.toggle() }
                        finishing = true
                    }.buttonStyle(LiftButton(secondary: true))
                    Button(cardio.paused ? "Resume" : "Pause", systemImage: cardio.paused ? "play.fill" : "pause.fill") {
                        cardio.toggle()
                    }.buttonStyle(LiftButton())
                }
            } else {
                AdaptiveRow {
                    Text(cardio.paused ? "Paused" : cardio.sprinting ? "Sprinting" : "Recording").font(.headline)
                    Spacer()
                    HeartReading(bpm: cardio.heartRate)
                }
                Text("\(WorkoutFormat.number(cardio.distance / 1000)) km").font(theme.figure(64))
                    .frame(maxWidth: .infinity, alignment: .center)
                if cardio.route.count > 1 {
                    LiveRouteMap(route: cardio.route).frame(height: 240)
                } else if theme.id == .imprint {
                    PaceWaves(pace: cardio.speed > 0.3 ? 1000 / cardio.speed : nil)
                        .frame(height: 164).padding(.horizontal, -22)
                } else if theme.id == .switchback {
                    TrailScene(progress: cardio.distance.truncatingRemainder(dividingBy: 1000) / 1000, camp: cardio.paused)
                        .frame(height: 225).padding(.horizontal, -22)
                }
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    LabeledContent("Moving time", value: WorkoutFormat.time(cardio.elapsed(at: time.date)))
                }
                LabeledContent("Pace", value: cardio.speed > 0.3 ? "\(WorkoutFormat.time(1000 / cardio.speed)) /km" : "–")
                if !cardio.status.isEmpty { Text(cardio.status).foregroundStyle(.logSecondary) }
                Button(cardio.paused ? "Resume" : "Pause") { cardio.toggle() }.buttonStyle(LiftButton())
                Button("End workout") {
                    if !cardio.paused { cardio.toggle() }
                    finishing = true
                }.buttonStyle(LiftButton(secondary: true))
            }
            SprintRows(intervals: cardio.intervals)
        }
        .printNavigation(theme, title: cardio.mode.displayName, context: cardio.paused ? "Paused" : cardio.sprinting ? "Sprinting" : "Recording")
        .sheet(isPresented: $finishing) {
            FinishCardio(meters: cardio.distance) { summary = $0 }
        }
    }
}

private struct FinishCardio: View {
    @Environment(PhoneAppModel.self) private var model
    @Environment(PhoneCardioTracker.self) private var cardio
    @Environment(\.dismiss) private var dismiss
    @State private var distance: String
    @State private var saveFailed = false
    @State private var discard = false
    let saved: (CardioSession) -> Void

    init(meters: Double, saved: @escaping (CardioSession) -> Void) {
        _distance = State(initialValue: WorkoutFormat.number(meters / 1000, digits: 3))
        self.saved = saved
    }

    var body: some View {
        let km = distance.decimal
        let valid = (0...1000).contains(km ?? -1)
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Distance in km") {
                        TextField("Distance", text: $distance).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                } footer: {
                    Text(valid ? "Check the distance before saving. You can enter it by hand if GPS missed part of your route."
                               : "Enter a distance from 0 to 1,000 km.")
                }
                Button("Save workout") {
                    guard let km, valid else { return }
                    do {
                        if let record = try cardio.save(model, meters: km * 1000) { saved(record) }
                    } catch { saveFailed = true }
                }.disabled(!valid)
                Button("Discard workout", role: .destructive) { discard = true }
            }
            .navigationTitle("End workout")
            .toolbar { Button("Back") { dismiss() } }
            .alert("Couldn’t save. Check available storage and try again.", isPresented: $saveFailed) { Button("OK") {} }
            .confirmationDialog("Discard this workout?", isPresented: $discard, titleVisibility: .visible) {
                Button("Discard workout", role: .destructive) { cardio.stop() }
            }
        }
    }
}
