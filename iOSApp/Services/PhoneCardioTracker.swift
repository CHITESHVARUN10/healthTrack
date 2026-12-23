import CoreLocation
import HealthKit
import Observation
import WatchTrackKit

/// Phone-only outdoor recording. The thinned GPS track is saved with the session for the route map.
@MainActor @Observable
final class PhoneCardioTracker: NSObject, CLLocationManagerDelegate {
    private let location = CLLocationManager()
    private var last: CLLocation?
    /// Distance is added up between smoothed positions, so GPS jitter isn't counted as movement.
    private var smoother = LocationSmoother()
    private var lastSmoothed: CLLocation?
    private var pausedAt: Date?
    private var pauseDuration: TimeInterval = 0
    private var sprint: (offset: Double, distance: Double, peak: Double)?
    private var fast = 0
    private var heartTask: Task<Void, Never>?
    private var pulses: [Double] = []
    private var recorder: RouteRecorder?
    /// The track so far, for a live map.
    private(set) var route: [RoutePoint] = []
    private(set) var mode: CardioMode = .run
    private(set) var startedAt: Date?
    private(set) var distance = 0.0
    private(set) var speed = 0.0
    private(set) var intervals: [CardioInterval] = []
    private(set) var status = ""
    var paused: Bool { pausedAt != nil }
    var sprinting: Bool { sprint != nil }
    var heartRate: Double? { pulses.last }

    func start(_ mode: CardioMode) {
        guard startedAt == nil else { return }
        self.mode = mode
        startedAt = .now
        pausedAt = nil
        pauseDuration = 0
        last = nil
        lastSmoothed = nil
        smoother.reset()
        speed = 0
        distance = 0
        fast = 0
        sprint = nil
        intervals = []
        pulses = []
        recorder = mode.isIndoor ? nil : RouteRecorder(startedAt: startedAt ?? .now)
        route = []
        location.delegate = self
        location.activityType = .fitness
        location.desiredAccuracy = kCLLocationAccuracyBest
        location.allowsBackgroundLocationUpdates = true
        location.showsBackgroundLocationIndicator = true
        // iOS would otherwise switch GPS off at a long stop and not switch it back on.
        location.pausesLocationUpdatesAutomatically = false
        if location.authorizationStatus == .notDetermined { location.requestWhenInUseAuthorization() }
        updateGPS()
        heartTask = Task { [weak self] in
            try? await HealthService.shared.requestAuthorization()
            var cursor = Date.now
            while !Task.isCancelled {
                let predicate = HKQuery.predicateForSamples(withStart: cursor, end: nil, options: .strictStartDate)
                let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(.heartRate), predicate: predicate)],
                                                    sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 1)
                if let sample = try? await query.result(for: HealthService.shared.store).first, !Task.isCancelled {
                    cursor = sample.endDate.addingTimeInterval(0.001)
                    if self?.paused == false { self?.pulses.append(sample.quantity.doubleValue(for: .beatsPerMinute)) }
                }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    func elapsed(at now: Date) -> TimeInterval {
        max(0, (pausedAt ?? now).timeIntervalSince(startedAt ?? now) - pauseDuration)
    }

    func toggle() {
        if let pausedAt {
            pauseDuration += Date.now.timeIntervalSince(pausedAt)
            self.pausedAt = nil
            updateGPS()
        } else {
            pausedAt = .now
            closeSprint(at: .now)
            location.stopUpdatingLocation()
            last = nil
            lastSmoothed = nil
            smoother.reset()
            speed = 0
            fast = 0
        }
    }

    func save(_ model: PhoneAppModel, meters: Double?) throws -> CardioSession? {
        guard let startedAt else { return nil }
        if !paused { toggle() }
        let record = CardioSession(mode: mode, startedAt: startedAt, endedAt: startedAt.addingTimeInterval(elapsed(at: .now)),
                                   distanceMeters: meters ?? distance, intervals: intervals, source: .phone)
        if !pulses.isEmpty {
            record.averageHeartRate = pulses.reduce(0,+) / Double(pulses.count)
            record.maxHeartRate = pulses.max()
        }
        if let points = recorder?.points, points.count > 1 { record.route = points }
        try model.saveCardio(record)
        stop()
        return record
    }

    func stop() {
        heartTask?.cancel()
        location.stopUpdatingLocation()
        startedAt = nil
    }

    private func updateGPS() {
        guard startedAt != nil, !paused else { return }
        if [.denied, .restricted].contains(location.authorizationStatus) {
            status = "Location is off. Allow access in Settings or enter distance at the end."
        } else {
            status = "Waiting for GPS…"
            location.startUpdatingLocation()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.updateGPS() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            for location in locations { self.consume(location) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.status = "GPS unavailable. Enter distance when you finish." }
    }

    private func consume(_ reading: CLLocation) {
        guard let startedAt, !paused, reading.timestamp >= startedAt,
              (0...30).contains(reading.horizontalAccuracy), reading.timestamp > (last?.timestamp ?? .distantPast) else { return }
        status = ""
        if recorder?.add(lat: reading.coordinate.latitude, lon: reading.coordinate.longitude, altitude: reading.altitude,
                         verticalAccuracy: reading.verticalAccuracy, speed: reading.speed,
                         horizontalAccuracy: reading.horizontalAccuracy, at: reading.timestamp) == true {
            route = recorder?.points ?? route
        }
        let smooth = smoother.add(lat: reading.coordinate.latitude, lon: reading.coordinate.longitude,
                                  accuracy: reading.horizontalAccuracy, time: reading.timestamp.timeIntervalSinceReferenceDate)
        let point = CLLocation(coordinate: CLLocationCoordinate2D(latitude: smooth.lat, longitude: smooth.lon),
                               altitude: reading.altitude, horizontalAccuracy: reading.horizontalAccuracy,
                               verticalAccuracy: reading.verticalAccuracy, timestamp: reading.timestamp)
        defer { last = reading; lastSmoothed = point }
        guard let previous = lastSmoothed else { return }
        let dt = reading.timestamp.timeIntervalSince(previous.timestamp)
        guard dt > 0 else { return }
        let meters = point.distance(from: previous)
        // Doppler speed is read straight from the signal; trust it when the receiver says it's within ~1 m/s.
        let doppler = reading.speed >= 0 && reading.speedAccuracy >= 0 && reading.speedAccuracy <= 1
        speed = doppler ? reading.speed : meters / dt
        if speed > 0.45, meters / dt < 14 { distance += meters }
        guard mode.detectsSprints else { return }
        if let open = sprint {
            sprint?.peak = max(open.peak, speed)
            if speed < mode.sprintThreshold * 0.8 { closeSprint(at: reading.timestamp) }
        } else {
            fast = speed >= mode.sprintThreshold ? fast + 1 : 0
            if fast >= 2 { sprint = (elapsed(at: reading.timestamp), distance, speed) }
        }
    }

    private func closeSprint(at date: Date) {
        guard let open = sprint else { return }
        intervals.append(CardioInterval(startOffset: open.offset, duration: elapsed(at: date) - open.offset,
                                        distanceMeters: distance - open.distance, peakSpeed: open.peak, isSprint: true))
        sprint = nil
        fast = 0
    }
}
