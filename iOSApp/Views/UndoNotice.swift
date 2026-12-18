import SwiftData
import SwiftUI
import WatchTrackKit

/// Keep one reversible removal available across navigation, including after closing a photo.
@Observable @MainActor
final class RecentRemoval {
    struct Action: Identifiable {
        let id = UUID()
        let message: String
        let restore: () throws -> Void
    }

    var action: Action?

    func remember(_ message: String, restore: @escaping () throws -> Void) {
        action = Action(message: message, restore: restore)
    }

    func rememberLinks(_ rows: [ProgressMedia], model: PhoneAppModel) {
        guard !rows.isEmpty else { return }
        // Photos links are local to this phone. An identifier cannot be resolved by the watch.
        let copies = rows.map { row in
            let copy = ProgressMedia(id: row.id, kind: row.kind, pose: row.pose, assetIdentifier: row.assetIdentifier,
                                     capturedAt: row.capturedAt, durationSeconds: row.durationSeconds,
                                     bodyWeightKg: row.bodyWeightKg, checkInID: row.checkInID,
                                     linkedRecordID: row.linkedRecordID, linkedSessionID: row.linkedSessionID,
                                     exerciseID: row.exerciseID, note: row.note)
            copy.isMissing = row.isMissing
            return copy
        }
        remember(copies.count == 1 ? "Link removed" : "\(copies.count) links removed") {
            let context = model.container.mainContext
            for row in copies { context.insert(row) }
            try context.save()
            model.media.reconcile()
        }
    }
}

struct UndoNotice: View {
    let removal: RecentRemoval
    @State private var failed = false
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        if let action = removal.action {
            AdaptiveRow {
                Text(action.message).font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
                Button("Undo", systemImage: "arrow.uturn.backward") {
                    do {
                        try action.restore()
                        removal.action = nil
                    } catch { failed = true }
                }.buttonStyle(.bordered).controlSize(.large)
                if voiceOver {
                    Button("Dismiss") { removal.action = nil }.buttonStyle(.bordered).controlSize(.large)
                }
            }
            .padding(.horizontal).padding(.vertical, 6)
            .background(.regularMaterial)
            .task(id: action.id) {
                guard !voiceOver else { return }
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                if removal.action?.id == action.id { removal.action = nil }
            }
            .alert("Couldn’t restore the link", isPresented: $failed) {
                Button("OK") {}
            } message: { Text("Check available storage and try again.") }
        }
    }
}
