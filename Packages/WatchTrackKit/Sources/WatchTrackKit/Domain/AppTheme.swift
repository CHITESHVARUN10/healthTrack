import Foundation

/// The look the user picked in Settings. Stored in the synced profile so the watch, the phone and the
/// Live Activity all use the same one. Colours and fonts live with the UI; this is only the choice.
public enum AppTheme: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    /// The original look (blue lapis on chalk, saffron plate). The default.
    case forge
    /// Olympic bumper-plate colours; weights drawn as loaded plates.
    case bumperPlate
    /// Effort as heat on a thermal-camera scale, violet to white-hot.
    case thermal
    /// Hand-printed meet flyer: fluoro pink and riso blue, off-register numbers, halftone charts.
    case meetPoster
    /// LED gym interval timer: dot-matrix digits, amber work, red rest, cyan heart.
    case wallTimer

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .forge: "Forge"
        case .bumperPlate: "Bumper plate"
        case .thermal: "Thermal"
        case .meetPoster: "Meet poster"
        case .wallTimer: "Wall timer"
        }
    }
}
