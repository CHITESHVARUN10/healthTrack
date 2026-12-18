import Foundation
import SwiftData
import UserNotifications
import WatchTrackKit

/// Weekly weigh-ins, one-time height, and the reminders that keep asking until a weigh-in is entered.
///
/// Reminder behaviour:
/// - After a weigh-in, the next reminder is `profile.weighInIntervalDays` later at `profile.checkInHour`.
/// - From then on it repeats every day until a weigh-in is entered (14 days are queued ahead; they are
///   re-queued every time the app opens, so it never runs dry).
/// - Height is asked in-app until it has been entered once.
@MainActor
@Observable
final class BodyTracker {
    private let container: ModelContainer
    private(set) var schedule = CheckInSchedule(lastWeighIn: nil, hasHeight: false, intervalDays: 7)
    /// A newer weigh-in found in Health (e.g. from a smart scale) that is not in WatchTrack yet.
    private(set) var healthSuggestion: (kg: Double, date: Date)?
    private(set) var notificationsAllowed: Bool?

    static let reminderPrefix = "weigh-in-reminder-"

    init(container: ModelContainer) {
        self.container = container
    }

    private var log: BodyLog { BodyLog(context: container.mainContext) }

    var isWeightDue: Bool { schedule.isWeightDue() }
    var isHeightDue: Bool { schedule.isHeightDue }
    var latestWeightKg: Double? { log.latestWeight()?.weightKg }
    var latestHeightCm: Double? { log.latestHeightCm() }
    var bmi: Double? { log.currentBMI }

    /// Call on launch and whenever the app comes to the foreground.
    func refresh(profile: AthleteProfile) async {
        schedule = log.schedule(profile: profile)
        await checkHealthForNewerWeight()
        await rescheduleReminders(profile: profile)
    }

    /// Saves a weigh-in (weight in the lifter's unit), writes it to Health, syncs it to the watch and pushes reminders out.
    @discardableResult
    func logCheckIn(weight: Double?, unit: WeightUnit, heightCm: Double?, bodyFatPercent: Double? = nil, waistCm: Double? = nil,
                    note: String? = nil, date: Date = .now, profile: AthleteProfile, source: String = "manual") async -> BodyMeasurement {
        let (row, item) = log.log(weight: weight, unit: unit, heightCm: heightCm, bodyFatPercent: bodyFatPercent, waistCm: waistCm,
                                  note: note, date: date, source: source)
        SyncEngine.shared.send(item)
        if source != "health" {
            await HealthService.shared.save(weightKg: row.weightKg, heightCm: heightCm, bodyFatPercent: bodyFatPercent, date: date)
        }
        healthSuggestion = nil
        await refresh(profile: profile)
        return row
    }

    /// Accepts the weigh-in Health already has.
    func acceptHealthSuggestion(profile: AthleteProfile) async {
        guard let s = healthSuggestion else { return }
        await logCheckIn(weight: s.kg, unit: .kg, heightCm: nil, date: s.date, profile: profile, source: "health")
    }

    func delete(_ m: BodyMeasurement, profile: AthleteProfile) async {
        SyncEngine.shared.send(log.delete(m))
        await refresh(profile: profile)
    }

    // MARK: Health

    private func checkHealthForNewerWeight() async {
        guard let latest = await HealthService.shared.latestBodyMass() else { healthSuggestion = nil; return }
        let ours = log.latestWeight()?.date ?? .distantPast
        // Ignore samples we wrote ourselves (same minute as one of ours).
        healthSuggestion = latest.date.timeIntervalSince(ours) > 60 ? latest : nil
    }

    // MARK: Notifications

    func requestNotificationPermission() async {
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        notificationsAllowed = granted
    }

    private func rescheduleReminders(profile: AthleteProfile) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        notificationsAllowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.reminderPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        guard notificationsAllowed == true else { return }

        let calendar = Calendar.current
        for (i, date) in schedule.reminderDates(hour: profile.checkInHour, count: 14).enumerated() {
            let content = UNMutableNotificationContent()
            content.title = i == 0 ? "Time to weigh in" : "Weigh-in still open"
            content.body = i == 0
                ? "Step on the scale before breakfast and log it in WatchTrack."
                : "Your weekly weigh-in hasn't been logged yet. It takes ten seconds."
            content.sound = .default
            content.categoryIdentifier = "WEIGH_IN"
            let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            let request = UNNotificationRequest(identifier: "\(Self.reminderPrefix)\(i)", content: content,
                                                trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
            try? await center.add(request)
        }
    }
}
