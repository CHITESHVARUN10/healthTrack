import HealthKit
import SwiftUI
import WatchTrackKit

struct CardioStart: View {
    @Environment(PhoneCardioTracker.self) private var cardio
    @Environment(LiveWorkoutMirror.self) private var live
    @State private var mode: CardioMode?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageHeading("Cardio")
            HStack {
                ForEach(CardioMode.allCases) { activity in
                    Button { mode = activity } label: {
                        VStack(spacing: 6) {
                            Image(systemName: activity.symbol)
                            Text(activity.displayName).font(.subheadline.bold())
                        }.frame(maxWidth: .infinity, minHeight: 60)
                    }.buttonStyle(LiftButton(secondary: true))
                }
            }
        }
        .confirmationDialog(mode?.displayName ?? "Cardio", isPresented: Binding(get: { mode != nil }, set: {
            if !$0 { mode = nil }
        }), titleVisibility: .visible, presenting: mode) { activity in
            if !activity.isIndoor {
                // The phone measures cardio with GPS, which can't follow a treadmill.
                Button("Start on iPhone") { cardio.start(activity) }
            }
            Button("Start on watch") {
                Task { await live.startOnWatch(activity) }
            }
        } message: { activity in
            Text(activity == .sprintIntervals ? "On watch, Run detects sprints automatically. Watch results appear in History after sync." :
                 "Watch cardio controls stay on your wrist. Results appear in History after sync.")
        }
    }
}

struct PhoneCardioView: View {
    @Environment(PhoneCardioTracker.self) private var cardio
    @Environment(PhoneAppModel.self) private var model
    @State private var finishing = false
    @State private var distance = ""
    @State private var saveFailed = false
    @State private var discard = false
    @Binding var summary: CardioSession?

    var body: some View {
        LogPage {
            HStack {
                Text(cardio.paused ? "Paused" : cardio.sprinting ? "Sprinting" : "Recording").font(.headline)
                Spacer()
                HeartReading(bpm: cardio.heartRate)
            }
            Text("\(Forge.number(cardio.distance / 1000)) km").font(Forge.figure(64))
            TimelineView(.periodic(from: .now, by: 1)) { time in
                LabeledContent("Moving time", value: Forge.time(cardio.elapsed(at: time.date)))
            }
            LabeledContent("Pace", value: cardio.speed > 0.3 ? "\(Forge.time(1000 / cardio.speed)) /km" : "–")
            if !cardio.status.isEmpty { Text(cardio.status).foregroundStyle(.secondary) }
            Button(cardio.paused ? "Resume" : "Pause") { cardio.toggle() }.buttonStyle(LiftButton())
            Button("End workout") {
                if !cardio.paused { cardio.toggle() }
                distance = Forge.number(cardio.distance / 1000, digits: 3)
                finishing = true
            }.buttonStyle(LiftButton(secondary: true))
            SprintRows(intervals: cardio.intervals)
        }
        .navigationTitle(cardio.mode.displayName)
        .sheet(isPresented: $finishing) {
            NavigationStack {
                Form {
                    let km = try? Double(distance, format: .number, lenient: false)
                    LabeledContent("Distance in km") {
                        TextField("Distance", text: $distance).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    Button("Save workout") {
                        guard let km else { return }
                        do { summary = try cardio.save(model, meters: km * 1000); finishing = false }
                        catch { saveFailed = true }
                    }.disabled(!(0...1000).contains(km ?? -1))
                    Button("Discard workout", role: .destructive) { discard = true }
                }
                .navigationTitle("End workout")
                .toolbar { Button("Back") { finishing = false } }
                .alert("Couldn’t save. Check available storage and try again.", isPresented: $saveFailed) { Button("OK") {} }
                .confirmationDialog("Discard this workout?", isPresented: $discard) {
                    Button("Discard workout", role: .destructive) { cardio.stop(); finishing = false }
                }
            }
        }
    }
}
