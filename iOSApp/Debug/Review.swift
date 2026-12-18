#if DEBUG
import Foundation
import Photos
import SwiftData
import WatchTrackKit

enum Review {
    static func isOneOf(_ names: String...) -> Bool {
        names.contains { ProcessInfo.processInfo.arguments.contains("-" + $0) }
    }

    #if targetEnvironment(simulator)
    /// Opt-in simulator fixtures. Only the local links get sample dates. Photos is read-only.
    static func linkSamples(_ model: PhoneAppModel) {
        let context = model.container.mainContext
        guard model.media.access == .full,
              (try? context.fetchCount(FetchDescriptor<ProgressMedia>())) == 0 else { return }
        let options = PHFetchOptions()
        options.fetchLimit = 6
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        guard assets.count >= 2 else { return }
        let sessions = [UUID(), UUID()]
        let log = BodyLog(context: context)
        for i in 0..<assets.count {
            let asset = assets.object(at: i)
            let pose = [BodyPose.front, .sideLeft, .back][i / 2]
            let group = i % 2
            let date = Calendar.current.date(byAdding: .day, value: group == 0 ? -49 : -7, to: Date.now) ?? .now
            if let row = model.media.linkExisting(assetIdentifiers: [asset.localIdentifier], pose: pose).first {
                row.checkInID = sessions[group]
                row.capturedAt = date.addingTimeInterval(Double(i * 60))
                row.bodyWeightKg = log.weightKg(near: date)
            }
        }
        try? context.save()
    }
    #endif
}
#endif
