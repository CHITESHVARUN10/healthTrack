import SwiftUI
import SwiftData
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
                        .foregroundStyle(dim ? Forge.chalk : cardio.isSprinting ? Forge.saffron : Forge.powder)
                        .lineLimit(2).minimumScaleFactor(0.75)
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
                if cardio.mode.detectsSprints && !dim {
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
    @State private var correcting = false
    @Query private var records: [PersonalRecord]
    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text(record.mode.displayName).font(.headline)
                Text("\(Forge.number(record.effectiveDistanceMeters / 1000)) km").font(Forge.figure(42)).lineLimit(1).minimumScaleFactor(0.6)
                if record.mode.isIndoor {
                    Button(record.reportedDistanceMeters == nil ? "Enter treadmill distance" : "Edit treadmill distance") {
                        correcting = true
                    }.buttonStyle(LiftButton(secondary: true))
                    if record.reportedDistanceMeters != nil { Text("Console distance").font(.footnote) }
                }
                if record.reportedDistanceMeters == nil {
                    WatchRecords(records: cardio.newRecords)
                } else {
                    WatchRecords(records: records.filter { $0.cardioID == record.id && $0.previousValue != nil })
                }
                Text(Forge.time(record.duration))
                if let steps = record.steps { Text("\(Int(steps)) steps") }
                if let pace = record.averagePace { Text("\(Forge.time(pace)) /km") }
                if let bpm = record.averageHeartRate { HeartReading(bpm: bpm) }
                if let kcal = record.activeEnergyKcal { Text("\(Int(kcal)) kcal") }
                SprintRows(intervals: record.intervals)
                Button("Done") { cardio.dismissSummary() }.buttonStyle(LiftButton())
            }
        }
        .sheet(isPresented: $correcting) {
            CrownEntry(title: "Treadmill distance", suffix: "km", initial: record.effectiveDistanceMeters / 1000,
                       step: 0.01, maximum: 250) { km in cardio.correctDistance(meters: km * 1000) }
        }
    }
}

#Preview("Cardio") { WatchCardio().environment(WatchAppModel.shared.cardio).frame(width: 205, height: 251) }

#Preview("Treadmill summary") {
    let model = WatchAppModel.shared
    let run = CardioSession(mode: .treadmillRun, startedAt: .now.addingTimeInterval(-1600),
                            endedAt: .now, distanceMeters: 4420)
    CardioSummary(record: run).environment(model.cardio).modelContainer(model.container)
        .frame(width: 205, height: 251)
}
