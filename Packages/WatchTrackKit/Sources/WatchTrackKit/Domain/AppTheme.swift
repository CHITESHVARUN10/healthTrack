import Foundation

/// The look the user picked in Settings. Stored in the synced profile so the watch, the phone and the
/// Live Activity all use the same one. Colours and fonts live with the UI; this is only the choice.
public enum AppTheme: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case imprint
    case switchback

    /// Older profiles and in-flight Live Activities can contain retired theme IDs.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .imprint
    }

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .imprint: "Imprint"
        case .switchback: "Switchback"
        }
    }
}
