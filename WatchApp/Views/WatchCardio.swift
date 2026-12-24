import SwiftData
import SwiftUI
import WatchTrackKit

struct WatchCardio: View {
    @Environment(CardioWorkoutController.self) private var cardio
    @Environment(\.trainingTheme) private var theme
    @State private var profile = AthleteProfile.load()

    var body: some View {
        WorkoutPages {
            CardioControls(paused: cardio.isPaused, toggle: cardio.togglePause, end: cardio.end)
        } metrics: {
            TimelineView(.periodic(from: .now, by: 1)) { tick in
                CardioFace(mode: cardio.mode, distance: cardio.distanceMeters, pace: cardio.currentPace,
                           elapsed: tick.date.timeIntervalSince(cardio.startedAt ?? tick.date),
                           pulse: PulseLine(bpm: cardio.heartRate, profile: profile),
                           paused: cardio.isPaused, sprinting: cardio.isSprinting, completed: cardio.intervals.count,
                           waitingForGPS: !cardio.mode.isIndoor && cardio.routePointCount == 0,
                           locationOff: cardio.locationOff,
                           toggle: cardio.togglePause, end: cardio.end)
            }
        } details: {
            WatchColumn {
                Text(cardio.mode.displayName).font(W.title).foregroundStyle(theme.action)
                if cardio.mode.isIndoor {
                    Text("Watch estimate. Enter the treadmill distance when you finish.").font(W.note)
                }
                if cardio.locationOff {
                    Text("No map without location. Allow WatchTrack in Settings, Privacy & Security, Location Services.").font(W.note)
                }
                if let speed = cardio.speed {
                    MetricLine(name: "Speed", value: "\(WorkoutFormat.number(speed * 3.6, digits: 1)) km/h")
                }
                if let energy = cardio.activeEnergy { MetricLine(name: "Energy", value: "\(Int(energy)) kcal") }
                if cardio.mode.detectsSprints {
                    if cardio.isSprinting { Text("Sprint \(cardio.intervals.count + 1) in progress").font(W.title) }
                    if cardio.intervals.isEmpty && !cardio.isSprinting {
                        Text("Sprints start above \(WorkoutFormat.number(cardio.sprintSpeed * 3.6, digits: 1)) km/h.").font(W.note)
                    }
                    IntervalList(intervals: cardio.intervals)
                }
            }
        }
    }
}

struct CardioSummary: View {
    @Environment(CardioWorkoutController.self) private var cardio
    let record: CardioSession
    @State private var correcting = false
    @Environment(\.modelContext) private var context

    /// Starts the console-distance entry near the likely answer: the watch's distance scaled by how far off it
    /// has been on this machine before (learned from earlier corrections).
    private var startingDistance: Double {
        if let reported = record.reportedDistanceMeters { return reported }
        let factor = TrainingQueries(context: context).treadmillFactor(for: record.mode) ?? 1
        return record.distanceMeters * factor
    }

    private var beaten: [PersonalRecord] {
        if record.reportedDistanceMeters == nil { return cardio.newRecords }
        let id: UUID? = record.id
        let records = try? context.fetch(FetchDescriptor<PersonalRecord>(predicate: #Predicate { $0.cardioID == id }))
        return (records ?? []).filter { $0.previousValue != nil }
    }

    var body: some View {
        Results(title: record.mode.displayName, number: WorkoutFormat.number(record.effectiveDistanceMeters / 1000),
                unit: "km", duration: record.duration, records: beaten, corrected: record.reportedDistanceMeters != nil,
                correct: record.mode.isIndoor ? { correcting = true } : nil,
                done: cardio.dismissSummary) {
            if let pace = record.averagePace { MetricLine(name: "Avg pace", value: "\(WorkoutFormat.time(pace)) /km") }
            if let steps = record.steps { MetricLine(name: "Steps", value: Int(steps).formatted()) }
            Vitals(heart: record.averageHeartRate, energy: record.activeEnergyKcal)
            IntervalList(intervals: record.intervals)
            if !record.mode.isIndoor {
                Text(record.hasRoute ? "Route saved. The map is in History on your iPhone." : "No route saved. GPS didn't find your position.")
                    .font(W.note)
            }
        }
        .sheet(isPresented: $correcting) {
            DistanceEntry(km: min(250, (startingDistance / 10).rounded() / 100), save: cardio.correctDistance)
        }
    }
}
