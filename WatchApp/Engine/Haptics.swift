import WatchKit

/// Every haptic the app plays, named by what it means, so the wrist learns the vocabulary.
enum Haptics {
    /// A rep was counted.
    static func rep() { WKInterfaceDevice.current().play(.click) }
    /// The watch decided the set is over.
    static func setEnded() { WKInterfaceDevice.current().play(.stop) }
    /// A set was saved.
    static func saved() { WKInterfaceDevice.current().play(.success) }
    /// Rest is over; time for the next set.
    static func restOver() { WKInterfaceDevice.current().play(.notification) }
    /// Workout started.
    static func started() { WKInterfaceDevice.current().play(.start) }
    /// The set just saved beat a personal record.
    static func personalRecord() {
        WKInterfaceDevice.current().play(.success)
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            WKInterfaceDevice.current().play(.directionUp)
        }
    }
    /// A sprint interval began or ended.
    static func intervalChange() { WKInterfaceDevice.current().play(.directionUp) }
}
