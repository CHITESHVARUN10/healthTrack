import SwiftUI
import WatchTrackKit

struct WatchCardio: View {
    @Environment(CardioWorkoutController.self) private var cardio
    @Environment(\.isLuminanceReduced) private var dim
    @State private var confirm = false
    @State private var ending = false

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                HStack {
                    Text(cardio.isPaused ? "Paused" : cardio.isSprinting ? "Sprinting" : cardio.mode.displayName)
                        .foregroundStyle(cardio.isSprinting ? Forge.saffron : Forge.powder)
                    Spacer()
                    HeartReading(bpm: cardio.heartRate)
                }.font(.headline)
                Text("\(Forge.number(cardio.distanceMeters / 1000)) km")
                    .font(Forge.figure(46)).minimumScaleFactor(0.55).lineLimit(1)
                Text("\(cardio.currentPace.map(Forge.time) ?? "–:––") /km").monospacedDigit()
                HStack {
                    Button(cardio.isPaused ? "Resume" : "Pause") { cardio.togglePause() }
                        .buttonStyle(LiftButton())
                    Button("End") { confirm = true }.buttonStyle(LiftButton(secondary: true))
                }.disabled(ending)
                if let start = cardio.startedAt, !dim {
                    HStack { Text("Elapsed"); Spacer(); Text(start, style: .timer).multilineTextAlignment(.trailing) }
                }
                if cardio.mode.detectsSprints {
                    Text("\(cardio.intervals.count) sprints").font(.headline)
                    SprintRows(intervals: cardio.intervals)
                }
            }
        }.confirmationDialog("End workout?", isPresented: $confirm, titleVisibility: .visible) {
            Button("End workout", role: .destructive) {
                ending = true
                Task { await cardio.end() }
            }
        }
    }
}

struct CardioSummary: View {
    @Environment(CardioWorkoutController.self) private var cardio
    let record: CardioSession
    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text(record.mode.displayName).font(.headline)
                Text("\(Forge.number(record.effectiveDistanceMeters / 1000)) km").font(Forge.figure(42))
                Text(Forge.time(record.duration))
                if let pace = record.averagePace { Text("\(Forge.time(pace)) /km") }
                if let bpm = record.averageHeartRate { HeartReading(bpm: bpm) }
                if let kcal = record.activeEnergyKcal { Text("\(Int(kcal)) kcal") }
                SprintRows(intervals: record.intervals)
                Button("Done") { cardio.dismissSummary() }.buttonStyle(LiftButton())
            }
        }
    }
}

#Preview("Cardio") { WatchCardio().environment(WatchAppModel.shared.cardio) }
