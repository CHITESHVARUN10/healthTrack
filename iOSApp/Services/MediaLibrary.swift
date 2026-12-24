import Foundation
import Photos
import SwiftData
import UIKit
import WatchTrackKit

/// Progress photos and videos live in the Photos library, in a "WatchTrack" album, so they are backed up
/// with the rest of the gallery and can be shared from Photos. WatchTrack's database keeps only the
/// asset identifier plus what the photo shows (pose, date, body weight, linked PR).
///
/// Deleted from Photos? `reconcile()` (run on launch and whenever Photos reports a change) marks the
/// row `isMissing`. The row stays, so the timeline shows a gap rather than silently losing the date;
/// the lifter can remove it or re-link it.
@MainActor
@Observable
final class MediaLibrary: NSObject {
    enum Access { case unknown, full, limited, denied }

    private(set) var access: Access = .unknown
    /// Bumped whenever Photos changes one of our photos, so views reload thumbnails.
    private(set) var revision = 0
    private(set) var missingCount = 0

    private let container: ModelContainer
    /// Our photos as Photos last had them, to tell a change to one of them from any other change in the gallery.
    private var tracked: PHFetchResult<PHAsset>?
    private let imageManager = PHCachingImageManager()
    private static let albumName = "WatchTrack"

    init(container: ModelContainer) {
        self.container = container
        super.init()
        updateAccess(PHPhotoLibrary.authorizationStatus(for: .readWrite))
        if access == .full || access == .limited { PHPhotoLibrary.shared().register(self) }
    }

    func requestAccess() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        updateAccess(status)
        if access == .full || access == .limited {
            PHPhotoLibrary.shared().register(self)
            reconcile()
        }
    }

    // MARK: Saving

    /// Saves a photo to the WatchTrack album and records it. Returns nil when Photos refused.
    func savePhoto(_ data: Data, pose: BodyPose, checkInID: UUID?, capturedAt: Date = .now, note: String? = nil,
                   linkedRecordID: UUID? = nil, exerciseID: String? = nil) async throws -> ProgressMedia {
        let id = try await createAsset { request in request.addResource(with: .photo, data: data, options: nil) }
        return insert(kind: .photo, pose: pose, assetID: id, capturedAt: capturedAt, duration: nil, checkInID: checkInID, note: note,
                      linkedRecordID: linkedRecordID, exerciseID: exerciseID)
    }

    /// Saves a recorded video file (e.g. a PR attempt or a pose routine) and records it.
    func saveVideo(at url: URL, pose: BodyPose, duration: Double?, checkInID: UUID? = nil, capturedAt: Date = .now, note: String? = nil,
                   linkedRecordID: UUID? = nil, exerciseID: String? = nil) async throws -> ProgressMedia {
        let id = try await createAsset { request in
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = true
            request.addResource(with: .video, fileURL: url, options: options)
        }
        return insert(kind: .video, pose: pose, assetID: id, capturedAt: capturedAt, duration: duration, checkInID: checkInID, note: note,
                      linkedRecordID: linkedRecordID, exerciseID: exerciseID)
    }

    /// Links photos or videos the lifter already has in the gallery (picked with PhotosPicker, which returns identifiers).
    func linkExisting(assetIdentifiers: [String], pose: BodyPose, linkedRecordID: UUID? = nil, exerciseID: String? = nil) -> [ProgressMedia] {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: assetIdentifiers, options: nil)
        var rows: [ProgressMedia] = []
        assets.enumerateObjects { asset, _, _ in
            rows.append(self.insert(kind: asset.mediaType == .video ? .video : .photo, pose: pose, assetID: asset.localIdentifier,
                                    capturedAt: asset.creationDate ?? .now, duration: asset.mediaType == .video ? asset.duration : nil,
                                    checkInID: nil, note: nil, linkedRecordID: linkedRecordID, exerciseID: exerciseID))
        }
        return rows
    }

    private func insert(kind: MediaKind, pose: BodyPose, assetID: String, capturedAt: Date, duration: Double?, checkInID: UUID?,
                        note: String?, linkedRecordID: UUID?, exerciseID: String?) -> ProgressMedia {
        let ctx = container.mainContext
        let row = ProgressMedia(kind: kind, pose: pose, assetIdentifier: assetID, capturedAt: capturedAt, durationSeconds: duration,
                                bodyWeightKg: BodyLog(context: ctx).weightKg(near: capturedAt), checkInID: checkInID,
                                linkedRecordID: linkedRecordID, exerciseID: exerciseID, note: note)
        ctx.insert(row)
        try? ctx.save()
        return row
    }

    private func createAsset(_ configure: @escaping (PHAssetCreationRequest) -> Void) async throws -> String {
        if access != .full && access != .limited { await requestAccess() }
        guard access == .full || access == .limited else { throw MediaError.noAccess }
        let album = try await album()
        var placeholderID: String?
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            configure(request)
            placeholderID = request.placeholderForCreatedAsset?.localIdentifier
            if let album, let placeholder = request.placeholderForCreatedAsset {
                PHAssetCollectionChangeRequest(for: album)?.addAssets([placeholder] as NSArray)
            }
        }
        guard let placeholderID else { throw MediaError.saveFailed }
        return placeholderID
    }

    /// The WatchTrack album, created on first use. Nil with limited access (albums can't be created then).
    private func album() async throws -> PHAssetCollection? {
        guard access == .full else { return nil }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", Self.albumName)
        if let existing = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: options).firstObject {
            return existing
        }
        var id: String?
        try await PHPhotoLibrary.shared().performChanges {
            id = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: Self.albumName)
                .placeholderForCreatedAssetCollection.localIdentifier
        }
        return id.flatMap { PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [$0], options: nil).firstObject }
    }

    // MARK: Loading

    func asset(for media: ProgressMedia) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [media.assetIdentifier], options: nil).firstObject
    }

    /// Thumbnail or full image. Returns nil (and marks the row) if the asset has been deleted.
    func image(for media: ProgressMedia, size: CGSize, contentMode: PHImageContentMode = .aspectFill) async -> UIImage? {
        guard let asset = asset(for: media) else {
            markMissing(media)
            return nil
        }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true // the original may be in iCloud
        options.resizeMode = .fast
        let scale = UIScreen.main.scale
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        return await withCheckedContinuation { continuation in
            // @Sendable: Photos may answer on a background queue, where a main-actor closure would crash.
            imageManager.requestImage(for: asset, targetSize: target, contentMode: contentMode, options: options) { @Sendable image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    /// A player item for a video row.
    func playerItem(for media: ProgressMedia) async -> AVPlayerItemBox? {
        guard let asset = asset(for: media) else {
            markMissing(media)
            return nil
        }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .automatic
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { @Sendable item, _ in
                continuation.resume(returning: item.map(AVPlayerItemBox.init))
            }
        }
    }

    // MARK: Deleted assets

    /// Checks every stored identifier against Photos and flags the ones that are gone (or back again).
    func reconcile() {
        guard access == .full || access == .limited else { return }
        let ctx = container.mainContext
        let rows = (try? ctx.fetch(FetchDescriptor<ProgressMedia>())) ?? []
        guard !rows.isEmpty else { missingCount = 0; tracked = nil; return }
        let found = PHAsset.fetchAssets(withLocalIdentifiers: rows.map(\.assetIdentifier), options: nil)
        var present = Set<String>()
        found.enumerateObjects { asset, _, _ in present.insert(asset.localIdentifier) }
        tracked = found
        var changed = false
        for row in rows {
            let missing = !present.contains(row.assetIdentifier)
            if row.isMissing != missing {
                row.isMissing = missing
                row.updatedAt = .now
                changed = true
            }
        }
        if changed {
            try? ctx.save()
            revision += 1
        }
        missingCount = rows.filter(\.isMissing).count
    }

    /// Removes the WatchTrack entry. `alsoFromPhotos` deletes the file from the gallery too (iOS asks to confirm).
    func remove(_ media: ProgressMedia, alsoFromPhotos: Bool) async {
        if alsoFromPhotos, let asset = asset(for: media) {
            try? await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets([asset] as NSArray) }
        }
        container.mainContext.delete(media)
        try? container.mainContext.save()
        reconcile()
    }

    /// Removes every row whose photo or video is gone from Photos.
    func removeAllMissing() {
        let ctx = container.mainContext
        for row in (try? ctx.fetch(FetchDescriptor<ProgressMedia>(predicate: #Predicate { $0.isMissing }))) ?? [] { ctx.delete(row) }
        try? ctx.save()
        reconcile()
    }

    private func markMissing(_ media: ProgressMedia) {
        guard !media.isMissing else { return }
        media.isMissing = true
        try? container.mainContext.save()
        missingCount += 1
    }

    private func updateAccess(_ status: PHAuthorizationStatus) {
        switch status {
        case .authorized: access = .full
        case .limited: access = .limited
        case .denied, .restricted: access = .denied
        default: access = .unknown
        }
    }

    enum MediaError: LocalizedError {
        case noAccess, saveFailed
        var errorDescription: String? {
            switch self {
            case .noAccess: "WatchTrack needs access to Photos to save progress photos. Turn it on in Settings › Privacy › Photos."
            case .saveFailed: "Photos didn't save the file. Check free space and try again."
            }
        }
    }
}

extension MediaLibrary: PHPhotoLibraryChangeObserver {
    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor in
            if let tracked, changeInstance.changeDetails(for: tracked) != nil { revision += 1 }
            reconcile()
        }
    }
}

import AVFoundation

/// Wraps AVPlayerItem so it can cross the continuation boundary.
nonisolated final class AVPlayerItemBox: @unchecked Sendable {
    let item: AVPlayerItem
    init(_ item: AVPlayerItem) { self.item = item }
}
