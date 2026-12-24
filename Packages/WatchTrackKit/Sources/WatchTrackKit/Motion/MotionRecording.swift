import Foundation

/// The wrist motion of one set, kept on the watch so a miscounted lift can be replayed through `RepDetector` later.
/// Never synced or uploaded.
public struct MotionRecording: Codable, Sendable {
    public var exerciseID: String
    public var recordedAt: Date
    /// Seconds into the recording at which the set began and ended.
    public var setStart: Double
    public var setEnd: Double
    /// What the watch counted, and what the lifter saved.
    public var detected: Int
    public var logged: Int
    private var firstTime: Double
    private var readings: Data

    /// Steps small enough to be below sensor noise: g, g, rad/s; milliseconds for time.
    private static let scale = (gravity: 16_000.0, acceleration: 2_000.0, rotation: 900.0)

    public init(exerciseID: String, recordedAt: Date, setStart: Double, setEnd: Double, detected: Int, logged: Int, samples: [MotionSample]) {
        self.exerciseID = exerciseID
        self.recordedAt = recordedAt
        self.setStart = setStart
        self.setEnd = setEnd
        self.detected = detected
        self.logged = logged
        firstTime = samples.first?.time ?? 0
        var values: [Int16] = []
        values.reserveCapacity(samples.count * 10)
        var last = samples.first?.time ?? 0
        func add(_ v: SIMD3<Double>, _ scale: Double) {
            for i in 0..<3 { values.append(Int16(max(-32_767, min(32_767, (v[i] * scale).rounded())))) }
        }
        for s in samples {
            let step = min(((s.time - last) * 1000).rounded(), 32_767)
            last += step / 1000
            values.append(Int16(step))
            add(s.gravity, Self.scale.gravity)
            add(s.userAcceleration, Self.scale.acceleration)
            add(s.rotationRate, Self.scale.rotation)
        }
        readings = values.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    public var samples: [MotionSample] {
        let values = readings.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        var time = firstTime
        return stride(from: 0, to: values.count - values.count % 10, by: 10).map { i in
            func vector(_ offset: Int, _ scale: Double) -> SIMD3<Double> {
                SIMD3(Double(values[i + offset]), Double(values[i + offset + 1]), Double(values[i + offset + 2])) / scale
            }
            time += Double(values[i]) / 1000
            return MotionSample(time: time, gravity: vector(1, Self.scale.gravity), userAcceleration: vector(4, Self.scale.acceleration),
                                rotationRate: vector(7, Self.scale.rotation))
        }
    }

    public func encoded() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try (encoder.encode(self) as NSData).compressed(using: .zlib) as Data
    }

    public static func decode(_ data: Data) throws -> MotionRecording {
        try PropertyListDecoder().decode(MotionRecording.self, from: (data as NSData).decompressed(using: .zlib) as Data)
    }

    /// Saves this set and drops all but the newest `keep`.
    public func save(in folder: URL, keep: Int) throws {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "\(Int(recordedAt.timeIntervalSince1970))-\(exerciseID).motion"
        try encoded().write(to: folder.appending(path: name), options: .atomic)
        // Names start with the time, so they sort by age.
        let all = try files.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".motion") }.sorted()
        for old in all.dropLast(keep) { try? files.removeItem(at: folder.appending(path: old)) }
    }
}
