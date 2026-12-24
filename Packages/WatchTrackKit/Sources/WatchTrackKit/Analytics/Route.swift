import Foundation

/// One GPS fix kept from an outdoor session.
public struct RoutePoint: Codable, Hashable, Sendable {
    /// Seconds since the session started (wall clock, so pauses show up as gaps).
    public var t: Double
    public var lat: Double
    public var lon: Double
    /// Metres above sea level, when the fix had a usable altitude.
    public var alt: Double?
    /// Metres per second as reported by the GPS, when valid.
    public var speed: Double?

    public init(t: Double, lat: Double, lon: Double, alt: Double? = nil, speed: Double? = nil) {
        self.t = t
        self.lat = lat
        self.lon = lon
        self.alt = alt
        self.speed = speed
    }
}

/// Thins raw GPS fixes down to what a map needs. One fix every couple of seconds or few metres keeps an
/// hour-long run under about 2 000 points, small enough to sync to the phone in one message.
public struct RouteRecorder: Sendable {
    public private(set) var points: [RoutePoint] = []
    public let startedAt: Date

    /// Fixes worse than this (metres) are dropped.
    public var maxAccuracy: Double = 30
    public var minSeconds: Double = 2
    public var minMeters: Double = 4
    /// A point is kept at least this often while standing still, so pauses keep their place.
    public var heartbeatSeconds: Double = 20

    public init(startedAt: Date) { self.startedAt = startedAt }

    /// Offers a fix. Returns true when it was kept.
    @discardableResult
    public mutating func add(lat: Double, lon: Double, altitude: Double?, verticalAccuracy: Double = -1, speed: Double,
                             horizontalAccuracy: Double, at date: Date) -> Bool {
        guard horizontalAccuracy >= 0, horizontalAccuracy <= maxAccuracy, date >= startedAt else { return false }
        let t = date.timeIntervalSince(startedAt)
        // Rounded so the synced JSON stays small: 1e-6° is about 10 cm.
        func round(_ v: Double, _ places: Double) -> Double { (v * places).rounded() / places }
        let point = RoutePoint(t: round(t, 10), lat: round(lat, 1e6), lon: round(lon, 1e6),
                               alt: (verticalAccuracy >= 0 && verticalAccuracy <= 20) ? altitude.map { round($0, 10) } : nil,
                               speed: speed >= 0 ? round(speed, 100) : nil)
        if let last = points.last {
            let dt = t - last.t
            guard dt > 0 else { return false }
            let moved = RouteMath.distance(last, point)
            // A jump faster than 15 m/s on foot is a GPS glitch.
            if moved / dt > 15 { return false }
            guard (dt >= minSeconds && moved >= minMeters) || dt >= heartbeatSeconds else { return false }
        }
        points.append(point)
        return true
    }
}

/// A run of consecutive points that share a pace band, for drawing the route in pace colours.
public struct RouteSegment: Hashable, Sendable {
    /// Indices into `RouteAnalysis.points`, inclusive. Neighbouring segments share their joining point.
    public var range: ClosedRange<Int>
    /// 0 = slowest band … `bands - 1` = fastest band.
    public var band: Int
    public var averageSpeed: Double
}

/// One kilometre (or mile) split.
public struct RouteSplit: Hashable, Sendable {
    public var index: Int
    /// Metres covered; shorter than the split length for the final partial split.
    public var meters: Double
    public var seconds: Double
    public var elevationChange: Double?
    /// Seconds per kilometre.
    public var pace: Double { meters > 0 ? seconds / (meters / 1000) : 0 }
}

/// Where the athlete was at a moment, for the animated replay.
public struct RouteSample: Hashable, Sendable {
    public var lat: Double
    public var lon: Double
    /// Degrees clockwise from north, direction of travel.
    public var heading: Double
    public var speed: Double
    public var meters: Double
    public var t: Double
}

/// Everything the route map needs, worked out once from the saved points.
public struct RouteAnalysis: Sendable {
    public let points: [RoutePoint]
    /// Metres travelled up to each point.
    public let cumulative: [Double]
    /// Smoothed speed at each point, m/s.
    public let speeds: [Double]
    /// Index of points that start a new stretch after a pause or signal loss. The line is not drawn into them.
    public let breaks: Set<Int>
    /// The slow and fast ends of the colour scale: the 10th and 90th percentile of moving speed,
    /// so a single stop or a downhill burst doesn't wash everything else into one colour.
    public let speedScale: ClosedRange<Double>
    /// Index of the fastest point, for the "fastest here" marker.
    public let fastestIndex: Int?

    /// A gap longer than this (seconds) is treated as a pause.
    public static let pauseGap: Double = 25

    public init(_ points: [RoutePoint]) {
        self.points = points
        var cumulative: [Double] = []
        var raw: [Double] = []
        var breaks = Set<Int>()
        var total = 0.0
        for (i, p) in points.enumerated() {
            if i == 0 {
                cumulative.append(0)
                raw.append(p.speed ?? 0)
                continue
            }
            let prev = points[i - 1]
            let dt = p.t - prev.t
            let d = RouteMath.distance(prev, p)
            if dt > Self.pauseGap {
                breaks.insert(i)
                raw.append(p.speed ?? 0)
            } else {
                total += d
                raw.append(p.speed ?? (dt > 0 ? d / dt : 0))
            }
            cumulative.append(total)
        }
        self.cumulative = cumulative
        self.breaks = breaks
        // Five-point moving average, so one noisy fix doesn't paint a stripe.
        let speeds = raw.indices.map { i in
            let window = raw[max(0, i - 2)...min(raw.count - 1, i + 2)]
            return window.reduce(0, +) / Double(window.count)
        }
        self.speeds = speeds
        // Every point's colour needs the scale, so it's worked out once here.
        speedScale = Self.scale(speeds, breaks: breaks)
        fastestIndex = speeds.indices.filter { !breaks.contains($0) }.max { speeds[$0] < speeds[$1] }
    }

    public var isEmpty: Bool { points.count < 2 }
    public var distance: Double { cumulative.last ?? 0 }
    public var duration: Double { (points.last?.t ?? 0) - (points.first?.t ?? 0) }

    /// Seconds spent moving: the duration minus the pauses.
    public var movingTime: Double {
        guard points.count > 1 else { return 0 }
        var time = 0.0
        for i in 1..<points.count where !breaks.contains(i) { time += points[i].t - points[i - 1].t }
        return time
    }

    /// Total climb in metres, ignoring wobbles under 2 m.
    public var elevationGain: Double? {
        let alts = points.compactMap(\.alt)
        guard alts.count > 1 else { return nil }
        var gain = 0.0
        var anchor = alts[0]
        for a in alts.dropFirst() {
            if a - anchor >= 2 { gain += a - anchor; anchor = a }
            else if anchor - a >= 2 { anchor = a }
        }
        return gain
    }

    /// Height along the way for a small chart: at most about `limit` readings, keeping the lowest and highest of each
    /// short stretch so no peak is lost.
    public func elevationProfile(limit: Int = 300) -> [(km: Double, meters: Double)] {
        let readings = points.indices.compactMap { i in points[i].alt.map { (km: cumulative[i] / 1000, meters: $0) } }
        guard readings.count > limit, limit >= 4 else { return readings }
        let stretches = (limit - 2) / 2
        var kept = [0]
        for k in 0..<stretches {
            let from = 1 + k * (readings.count - 2) / stretches, to = 1 + (k + 1) * (readings.count - 2) / stretches
            guard let low = (from..<to).min(by: { readings[$0].meters < readings[$1].meters }),
                  let high = (from..<to).max(by: { readings[$0].meters < readings[$1].meters }) else { continue }
            kept += low == high ? [low] : [min(low, high), max(low, high)]
        }
        return (kept + [readings.count - 1]).map { readings[$0] }
    }

    private static func scale(_ speeds: [Double], breaks: Set<Int>) -> ClosedRange<Double> {
        let moving = speeds.enumerated().filter { !breaks.contains($0.offset) && $0.element > 0.3 }.map(\.element).sorted()
        guard let lo = RouteMath.percentile(moving, 0.1), let hi = RouteMath.percentile(moving, 0.9), hi > lo + 0.05 else {
            let s = moving.first ?? 1
            return s * 0.9...s * 1.1 + 0.1
        }
        return lo...hi
    }

    /// 0 (slowest) … 1 (fastest) for a point, on `speedScale`.
    public func paceFraction(at index: Int) -> Double {
        let scale = speedScale
        return min(max((speeds[index] - scale.lowerBound) / (scale.upperBound - scale.lowerBound), 0), 1)
    }

    /// Consecutive points grouped into `bands` pace bands. Pauses end a segment and are not bridged.
    public func segments(bands: Int = 5) -> [RouteSegment] {
        guard points.count > 1, bands > 0 else { return [] }
        func band(_ i: Int) -> Int { min(Int(paceFraction(at: i) * Double(bands)), bands - 1) }
        var result: [RouteSegment] = []
        var start = 0
        var current = band(1)
        func close(_ end: Int) {
            guard end > start else { return }
            let slice = speeds[(start + 1)...end]
            result.append(RouteSegment(range: start...end, band: current, averageSpeed: slice.reduce(0, +) / Double(slice.count)))
        }
        for i in 1..<points.count {
            if breaks.contains(i) {
                close(i - 1)
                start = i
                if i + 1 < points.count { current = band(i + 1) }
                continue
            }
            let b = band(i)
            if b != current {
                close(i)
                start = i
                current = b
            }
        }
        close(points.count - 1)
        return result
    }

    /// Splits every `length` metres (1000 for km, 1609.344 for miles).
    public func splits(every length: Double = 1000) -> [RouteSplit] {
        guard points.count > 1, length > 0 else { return [] }
        var result: [RouteSplit] = []
        var splitStartT = points[0].t
        var splitStartAlt = points[0].alt
        var splitStartMeters = 0.0
        var pausedInSplit = 0.0
        for i in 1..<points.count {
            if breaks.contains(i) { pausedInSplit += points[i].t - points[i - 1].t }
            while cumulative[i] - splitStartMeters >= length {
                // Interpolate the moment the boundary was crossed.
                let boundary = splitStartMeters + length
                let span = cumulative[i] - cumulative[i - 1]
                let f = span > 0 ? (boundary - cumulative[i - 1]) / span : 1
                let t = points[i - 1].t + f * (points[i].t - points[i - 1].t)
                let alt = RouteMath.lerp(points[i - 1].alt, points[i].alt, f)
                result.append(RouteSplit(index: result.count, meters: length, seconds: t - splitStartT - pausedInSplit,
                                         elevationChange: pair(alt, splitStartAlt).map { $0.0 - $0.1 }))
                splitStartT = t
                splitStartAlt = alt
                splitStartMeters = boundary
                pausedInSplit = 0
            }
        }
        let rest = distance - splitStartMeters
        if rest >= 50, let last = points.last {
            result.append(RouteSplit(index: result.count, meters: rest, seconds: last.t - splitStartT - pausedInSplit,
                                     elevationChange: pair(last.alt, splitStartAlt).map { $0.0 - $0.1 }))
        }
        return result
    }

    /// Position, heading and speed at `t` seconds into the session, for the replay. Clamped to the route.
    public func sample(at t: Double) -> RouteSample? {
        guard let first = points.first, let last = points.last else { return nil }
        if t <= first.t || points.count == 1 {
            return RouteSample(lat: first.lat, lon: first.lon, heading: heading(from: 0), speed: speeds.first ?? 0, meters: 0, t: first.t)
        }
        if t >= last.t {
            let i = points.count - 1
            return RouteSample(lat: last.lat, lon: last.lon, heading: heading(from: max(i - 1, 0)), speed: speeds[i], meters: distance, t: last.t)
        }
        let lo = index(at: t), hi = lo + 1
        let a = points[lo], b = points[hi]
        let f = b.t > a.t ? (t - a.t) / (b.t - a.t) : 0
        // During a pause, hold at the last position instead of gliding across the gap.
        if breaks.contains(hi) {
            return RouteSample(lat: a.lat, lon: a.lon, heading: heading(from: max(lo - 1, 0)), speed: 0, meters: cumulative[lo], t: t)
        }
        return RouteSample(lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f, heading: heading(from: lo),
                           speed: speeds[lo] + (speeds[hi] - speeds[lo]) * f,
                           meters: cumulative[lo] + (cumulative[hi] - cumulative[lo]) * f, t: t)
    }

    /// The last point reached by `t` seconds into the session, leaving at least one point after it.
    public func index(at t: Double) -> Int {
        var lo = 0, hi = points.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if points[mid].t <= t { lo = mid } else { hi = mid }
        }
        return lo
    }

    /// The first point at least `meters` along the route, or nil past the end. Distances never go down, so a
    /// binary search finds it.
    private func firstIndex(atLeast meters: Double) -> Int? {
        guard distance >= meters else { return nil }
        var lo = 0, hi = cumulative.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if cumulative[mid] >= meters { hi = mid } else { lo = mid + 1 }
        }
        return lo
    }

    /// Same as `sample(at:)` but by distance, for scrubbing along the route.
    public func sample(atMeters meters: Double) -> RouteSample? {
        guard points.count > 1 else { return sample(at: 0) }
        let target = min(max(meters, 0), distance)
        guard let hi = firstIndex(atLeast: target), hi > 0 else { return sample(at: points[0].t) }
        let span = cumulative[hi] - cumulative[hi - 1]
        let f = span > 0 ? (target - cumulative[hi - 1]) / span : 0
        return sample(at: points[hi - 1].t + f * (points[hi].t - points[hi - 1].t))
    }

    /// Bearing looking ahead about 25 m, so the replay camera doesn't twitch at every fix.
    func heading(from index: Int) -> Double {
        guard points.count > 1 else { return 0 }
        let a = points[min(index, points.count - 2)]
        let goal = cumulative[min(index, points.count - 1)] + 25
        let ahead = firstIndex(atLeast: goal) ?? points.count - 1
        let b = points[max(ahead, min(index + 1, points.count - 1))]
        return RouteMath.bearing(a, b)
    }

    /// South-west and north-east corners, with a little padding.
    public var bounds: (minLat: Double, minLon: Double, maxLat: Double, maxLon: Double)? {
        guard let first = points.first else { return nil }
        var b = (minLat: first.lat, minLon: first.lon, maxLat: first.lat, maxLon: first.lon)
        for p in points {
            b.minLat = min(b.minLat, p.lat); b.maxLat = max(b.maxLat, p.lat)
            b.minLon = min(b.minLon, p.lon); b.maxLon = max(b.maxLon, p.lon)
        }
        return b
    }
}

public enum RouteMath {
    /// Great-circle distance in metres.
    public static func distance(_ a: RoutePoint, _ b: RoutePoint) -> Double {
        distance(lat1: a.lat, lon1: a.lon, lat2: b.lat, lon2: b.lon)
    }

    public static func distance(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r = 6_371_000.0
        let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180
        let dp = p2 - p1, dl = (lon2 - lon1) * .pi / 180
        let h = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * atan2(sqrt(h), sqrt(1 - h))
    }

    /// Initial bearing from a to b, degrees clockwise from north.
    public static func bearing(_ a: RoutePoint, _ b: RoutePoint) -> Double {
        let p1 = a.lat * .pi / 180, p2 = b.lat * .pi / 180
        let dl = (b.lon - a.lon) * .pi / 180
        let y = sin(dl) * cos(p2)
        let x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)
        let deg = atan2(y, x) * 180 / .pi
        return (deg + 360).truncatingRemainder(dividingBy: 360)
    }

    static func percentile(_ sorted: [Double], _ p: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }
        return sorted[min(Int(Double(sorted.count - 1) * p), sorted.count - 1)]
    }

    static func lerp(_ a: Double?, _ b: Double?, _ f: Double) -> Double? {
        guard let a, let b else { return a ?? b }
        return a + (b - a) * f
    }

    /// Every n-th point so at most `limit` remain (first and last always kept). Used for sync.
    public static func thinned(_ points: [RoutePoint], limit: Int = 2500) -> [RoutePoint] {
        guard points.count > limit, limit > 1 else { return points }
        let stride = Double(points.count - 1) / Double(limit - 1)
        return (0..<limit).map { points[min(Int((Double($0) * stride).rounded()), points.count - 1)] }
    }

    /// The route's shape for a small picture: up to `limit` points in a 0…1 square, north up, proportions kept,
    /// centred. Empty when it never really left the spot.
    public static func outline(_ points: [RoutePoint], limit: Int = 60) -> [(x: Double, y: Double)] {
        let kept = thinned(points, limit: limit)
        guard kept.count > 1, let first = kept.first else { return [] }
        let squeeze = cos(first.lat * .pi / 180) // a degree of longitude is shorter away from the equator
        let xs = kept.map { ($0.lon - first.lon) * squeeze }, ys = kept.map { first.lat - $0.lat }
        let minX = xs.min() ?? 0, minY = ys.min() ?? 0
        let width = (xs.max() ?? 0) - minX, height = (ys.max() ?? 0) - minY
        let side = max(width, height)
        guard side > 1e-4 else { return [] } // about 11 m
        return zip(xs, ys).map { (x: ($0 - minX + (side - width) / 2) / side, y: ($1 - minY + (side - height) / 2) / side) }
    }

    /// The route for storage: `RouteCodec`'s compact form, or JSON if that can't hold these exact values.
    public static func encode(_ points: [RoutePoint]) -> Data? {
        points.isEmpty ? nil : RouteCodec.encode(points) ?? (try? JSONEncoder().encode(points))
    }

    /// Reads both forms; routes saved before the compact one are JSON.
    public static func decode(_ data: Data?) -> [RoutePoint] {
        guard let data else { return [] }
        if let points = RouteCodec.decode(data) { return points }
        return (try? JSONDecoder().decode([RoutePoint].self, from: data)) ?? []
    }
}

/// Stores a route in about a tenth of the space of JSON and reads it back many times faster.
///
/// The recorder already rounds every reading (0.1 s, 0.000001°, 0.1 m, 0.01 m/s), so each is a whole number of
/// those steps. They're kept as the change from the point before, one kind of reading after another, then compressed.
enum RouteCodec {
    private static let marker = Data("WTR1".utf8) // JSON starts with "[", so the two can't be confused
    private static let missing = Int32.min
    private static let steps = (t: 10.0, degrees: 1e6, alt: 10.0, speed: 100.0)

    /// Nil when a value isn't on its step, so nothing is ever rounded away.
    static func encode(_ points: [RoutePoint]) -> Data? {
        var columns: [Int32] = []
        columns.reserveCapacity(points.count * 5)
        var exact = true
        func whole(_ value: Double, _ step: Double) -> Int32 {
            guard let n = Int32(exactly: (value * step).rounded()), n != missing, Double(n) / step == value else { exact = false; return 0 }
            return n
        }
        func add(_ reading: (RoutePoint) -> Int32) {
            var last: Int32 = 0
            for point in points {
                let n = reading(point)
                guard n != missing else { columns.append(missing); continue }
                let (change, tooBig) = n.subtractingReportingOverflow(last)
                if tooBig || change == missing { exact = false }
                columns.append(change)
                last = n
            }
        }
        add { whole($0.t, steps.t) }
        add { whole($0.lat, steps.degrees) }
        add { whole($0.lon, steps.degrees) }
        add { $0.alt.map { whole($0, steps.alt) } ?? missing }
        add { $0.speed.map { whole($0, steps.speed) } ?? missing }
        guard exact else { return nil }
        let bytes = columns.withUnsafeBytes { Data($0) } // every Apple device is little-endian
        return (try? (bytes as NSData).compressed(using: .zlib) as Data).map { marker + $0 }
    }

    static func decode(_ data: Data) -> [RoutePoint]? {
        guard data.starts(with: marker),
              let bytes = try? (Data(data.dropFirst(marker.count)) as NSData).decompressed(using: .zlib) as Data,
              bytes.count.isMultiple(of: 5 * MemoryLayout<Int32>.size) else { return nil }
        let count = bytes.count / (5 * MemoryLayout<Int32>.size)
        return bytes.withUnsafeBytes { raw in
            var last: (Int32, Int32, Int32, Int32, Int32) = (0, 0, 0, 0, 0)
            func next(_ column: Int, _ i: Int, _ last: inout Int32) -> Int32? {
                let change = raw.loadUnaligned(fromByteOffset: (column * count + i) * MemoryLayout<Int32>.size, as: Int32.self)
                guard change != missing else { return nil }
                last &+= change
                return last
            }
            return (0..<count).map { i in
                RoutePoint(t: Double(next(0, i, &last.0) ?? 0) / steps.t, lat: Double(next(1, i, &last.1) ?? 0) / steps.degrees,
                           lon: Double(next(2, i, &last.2) ?? 0) / steps.degrees, alt: next(3, i, &last.3).map { Double($0) / steps.alt },
                           speed: next(4, i, &last.4).map { Double($0) / steps.speed })
            }
        }
    }
}

private func pair(_ a: Double?, _ b: Double?) -> (Double, Double)? {
    guard let a, let b else { return nil }
    return (a, b)
}
