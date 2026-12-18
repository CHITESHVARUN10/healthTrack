import SwiftUI
import SwiftData
import WatchTrackKit

struct WatchCardio: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(CardioWorkoutController.self) private var cardio
    @State private var confirm = false
    @State private var ending = false
    @State private var profile = AthleteProfile.load()

    var body: some View {
        WorkoutPages {
            VStack(spacing: WatchTheme.space) {
                Text(cardio.mode.displayName).wristLine(WatchTheme.title)
                Button(cardio.isPaused ? "Resume" : "Pause", action: cardio.togglePause)
                    .buttonStyle(WristButton())
                Button("End workout", role: .destructive) { confirm = true }
                    .buttonStyle(WristButton(role: .destructive))
            }
        } metrics: {
            TimelineView(.periodic(from: .now, by: 1)) { tick in
                WristCardio(mode: cardio.mode, distance: cardio.distanceMeters, pace: cardio.currentPace,
                            elapsed: tick.date.timeIntervalSince(cardio.startedAt ?? tick.date),
                            pulse: WristPulse(bpm: cardio.heartRate, profile: profile),
                            paused: cardio.isPaused, sprinting: cardio.isSprinting,
                            completed: cardio.intervals.count, toggle: cardio.togglePause)
            }
        } details: {
            ScrollView {
                VStack(spacing: WatchTheme.space) {
                    Text(cardio.mode.displayName).font(WatchTheme.title)
                    if cardio.mode.isIndoor {
                        Text("Watch estimate. Enter the treadmill distance when you finish.").font(WatchTheme.note)
                    }
                    if let speed = cardio.speed {
                        WristRow(name: "Speed", value: "\(Forge.number(speed * 3.6, digits: 1)) km/h")
                    }
                    if let energy = cardio.activeEnergy { WristRow(name: "Energy", value: "\(Int(energy)) kcal") }
                    if cardio.mode.detectsSprints {
                        Text(cardio.isSprinting ? "Sprint \(cardio.intervals.count + 1) in progress" :
                                "\(cardio.intervals.count) sprints")
                            .font(WatchTheme.title).foregroundStyle(theme.plate)
                        if cardio.intervals.isEmpty && !cardio.isSprinting {
                            Text("Sprints start above \(Forge.number(cardio.sprintSpeed * 3.6, digits: 1)) km/h.")
                                .font(WatchTheme.note)
                        }
                        WristIntervals(intervals: cardio.intervals)
                    }
                }
            }
        }
        .disabled(ending)
        .confirmationDialog("End workout?", isPresented: $confirm, titleVisibility: .visible) {
            Button("End workout", role: .destructive) {
                guard !ending else { return }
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

    private var beaten: [PersonalRecord] {
        if record.reportedDistanceMeters == nil { return cardio.newRecords }
        return records.filter { $0.cardioID == record.id && $0.previousValue != nil }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: WatchTheme.space) {
                WristFinish(title: record.mode.displayName,
                            result: "\(Forge.number(record.effectiveDistanceMeters / 1000)) km", duration: record.duration)
                if record.mode.isIndoor {
                    Button(record.reportedDistanceMeters == nil ? "Enter treadmill distance" : "Edit treadmill distance") {
                        correcting = true
                    }.buttonStyle(WristButton(role: .secondary))
                    if record.reportedDistanceMeters != nil {
                        Label("Console distance", systemImage: "checkmark").font(WatchTheme.note)
                    }
                }
                WatchRecords(records: beaten, unit: .kg)
                if let pace = record.averagePace { WristRow(name: "Avg pace", value: "\(Forge.time(pace)) /km") }
                if let steps = record.steps { WristRow(name: "Steps", value: Int(steps).formatted()) }
                WristVitals(heart: record.averageHeartRate, energy: record.activeEnergyKcal)
                WristIntervals(intervals: record.intervals)
                Button("Done", action: cardio.dismissSummary).buttonStyle(WristButton()).wristPrimary()
            }.padding(.horizontal, WatchTheme.inset)
        }
        .sheet(isPresented: $correcting) {
            CrownEntry(title: "Treadmill distance", suffix: "km", initial: record.effectiveDistanceMeters / 1000,
                       step: 0.01, maximum: 250) { km in cardio.correctDistance(meters: km * 1000) }
        }
    }
}
