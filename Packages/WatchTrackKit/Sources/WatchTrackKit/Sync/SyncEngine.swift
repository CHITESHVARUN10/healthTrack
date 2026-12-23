#if canImport(WatchConnectivity)
import Foundation
import SwiftData
import WatchConnectivity

/// Keeps the watch and phone databases in step over WatchConnectivity.
///
/// - Saved records go through `transferUserInfo`, which the system queues and delivers even if the
///   other device is asleep or out of range, then replays in order.
/// - Live workout messages go through `sendMessageData` when the other side is reachable. (While a
///   workout is running the apps also use HealthKit's mirrored-session channel, which keeps the phone
///   app alive in the background; see `LiveTransport` in each app.)
@MainActor
@Observable
public final class SyncEngine: NSObject {
    public static let shared = SyncEngine()

    public private(set) var isReachable = false
    public private(set) var isPaired = false
    public private(set) var lastReceivedAt: Date?

    /// Set by the app at launch.
    public var container: ModelContainer?
    /// Called for live messages from the other device.
    public var onLiveMessage: ((LiveMessage) -> Void)?
    /// Called after synced records from the other device have been saved.
    public var onItems: (([SyncItem]) -> Void)?
    /// Called when a synced profile arrives.
    public var onProfile: ((AthleteProfile) -> Void)?

    private let session: WCSession? = WCSession.isSupported() ? .default : nil
    private static let initialSyncKey = "sync.didInitialTransfer.v1"

    public func activate(container: ModelContainer) {
        self.container = container
        session?.delegate = self
        session?.activate()
    }

    /// Queue records for guaranteed delivery.
    public func send(_ items: [SyncItem]) {
        guard let session, session.activationState == .activated, !items.isEmpty else { return }
        // userInfo payloads must stay small; chunk large resyncs.
        for chunk in stride(from: 0, to: items.count, by: 20).map({ Array(items[$0..<min($0 + 20, items.count)]) }) {
            for data in SyncPayload.pack(chunk) { session.transferUserInfo(["packed": data]) }
        }
    }

    public func send(_ item: SyncItem) { send([item]) }

    /// Best-effort live message. Returns false when the other side is not reachable right now.
    @discardableResult
    public func sendLive(_ message: LiveMessage) -> Bool {
        guard let session, session.activationState == .activated, session.isReachable,
              let data = try? message.encoded() else { return false }
        session.sendMessageData(data, replyHandler: nil, errorHandler: nil)
        return true
    }

    /// Asks the watch to start a day. Goes as application context (delivered when the watch app launches, even if
    /// it isn't running yet) and, when the watch is reachable, as a live message too.
    public func sendStart(_ request: StartRequest) {
        guard let session, session.activationState == .activated,
              let data = try? LiveMessage.start(request).encoded() else { return }
        try? session.updateApplicationContext(["start": data])
        sendLive(.start(request))
    }

    private func receive(context: [String: Any]) {
        guard let data = context["start"] as? Data, let message = try? LiveMessage.decode(data) else { return }
        onLiveMessage?(message)
    }

    /// Sends everything this device has. Used on first activation and from Settings → Resync.
    public func sendEverything() {
        guard let container else { return }
        let items = (try? SyncApplier(context: container.mainContext).snapshot()) ?? []
        send(items)
        send(.profile(AthleteProfile.load()))
    }

    private func receive(items: [SyncItem]) {
        guard let container else { return }
        let applier = SyncApplier(context: container.mainContext)
        for item in items {
            if case .profile(let incoming) = item {
                let current = AthleteProfile.load()
                if incoming.updatedAt > current.updatedAt {
                    incoming.save()
                    onProfile?(incoming)
                }
                continue
            }
            _ = try? applier.apply(item)
        }
        lastReceivedAt = .now
        onItems?(items)
    }

    private func updateState() {
        isReachable = session?.isReachable ?? false
        #if os(iOS)
        isPaired = (session?.isPaired ?? false) && (session?.isWatchAppInstalled ?? false)
        #else
        isPaired = session?.isCompanionAppInstalled ?? false
        #endif
    }

    private func didActivate() {
        updateState()
        // A start request sent while this app wasn't running.
        if let context = session?.receivedApplicationContext, !context.isEmpty { receive(context: context) }
        if !UserDefaults.standard.bool(forKey: Self.initialSyncKey) {
            sendEverything()
            UserDefaults.standard.set(true, forKey: Self.initialSyncKey)
        }
    }
}

extension SyncEngine: WCSessionDelegate {
    nonisolated public func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.didActivate() }
    }

    nonisolated public func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.updateState() }
    }

    nonisolated public func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        // "items" is the uncompressed form older versions sent; some may still be queued.
        let packed = (userInfo["packed"] as? Data).flatMap(SyncPayload.unpack)
        let plain = (userInfo["items"] as? Data).flatMap { try? JSONDecoder().decode([SyncItem].self, from: $0) }
        guard let items = packed ?? plain else { return }
        Task { @MainActor in self.receive(items: items) }
    }

    nonisolated public func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext["start"] as? Data else { return }
        Task { @MainActor in self.receive(context: ["start": data]) }
    }

    nonisolated public func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        guard let message = try? LiveMessage.decode(messageData) else { return }
        Task { @MainActor in self.onLiveMessage?(message) }
    }

    #if os(iOS)
    nonisolated public func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated public func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    nonisolated public func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.updateState() }
    }
    #endif
}
#endif
