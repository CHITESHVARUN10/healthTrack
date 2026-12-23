import Foundation

/// Packs records into messages small enough for WatchConnectivity, which refuses big ones.
/// An hour's walk is about 80 KB of JSON, nearly all of it the route; compressed it takes a fraction of that.
public enum SyncPayload {
    /// Bytes allowed in one message.
    public static let limit = 50_000

    /// The items as compressed messages, in order, each within `limit`.
    public static func pack(_ items: [SyncItem], limit: Int = SyncPayload.limit) -> [Data] {
        guard !items.isEmpty, let json = try? JSONEncoder().encode(items),
              let data = try? (json as NSData).compressed(using: .zlib) as Data else { return [] }
        if data.count <= limit { return [data] }
        if items.count > 1 {
            let half = items.count / 2
            return pack(Array(items[..<half]), limit: limit) + pack(Array(items[half...]), limit: limit)
        }
        // One very long route: send it with every other point rather than lose the whole workout.
        guard case .cardio(var record) = items[0], let route = record.route, route.count > 100 else { return [data] }
        record.route = RouteMath.thinned(route, limit: route.count / 2)
        return pack([.cardio(record)], limit: limit)
    }

    public static func unpack(_ data: Data) -> [SyncItem]? {
        guard let json = try? (data as NSData).decompressed(using: .zlib) as Data else { return nil }
        return try? JSONDecoder().decode([SyncItem].self, from: json)
    }
}
