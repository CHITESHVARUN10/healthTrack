import AVKit
import PhotosUI
import SwiftData
import SwiftUI
import WatchTrackKit

struct PhotosGate<Content: View>: View {
    @Environment(MediaLibrary.self) private var library
    @Environment(\.openURL) private var openURL
    @ViewBuilder let content: () -> Content

    var body: some View {
        switch library.access {
        case .unknown, .denied:
            ContentUnavailableView {
                Label("Progress photos", systemImage: "photo.on.rectangle")
            } description: {
                Text("Allow Photos access to line up poses, compare dates and save videos. Originals stay in your library.")
            } actions: {
                if library.access == .unknown {
                    Button("Allow Photos access") { Task { await library.requestAccess() } }.buttonStyle(LiftButton())
                } else { settings }
            }
        case .limited, .full:
            if library.access == .limited {
                Text("Only selected photos are visible. Give access to more photos to restore hidden check-ins.")
                    .font(.subheadline)
                settings
            }
            content()
        }
    }

    private var settings: some View {
        Button("Open Photos permissions", systemImage: "gearshape") {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }.buttonStyle(.bordered).controlSize(.large)
    }
}

struct MediaTimeline: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(RecentRemoval.self) private var removal
    @Environment(PhoneAppModel.self) private var model
    @Environment(MediaLibrary.self) private var library
    @Query(sort: \ProgressMedia.capturedAt, order: .reverse) private var rows: [ProgressMedia]
    @State private var clean = false
    @State private var importing = false
    @Binding var comparing: Bool
    @State private var capture: CaptureMode?
    @State private var viewing: ProgressMedia?
    @State private var reviewed = false

    private struct Grouping: Hashable {
        let session: UUID?
        let day: Date?
    }

    private var groups: [[ProgressMedia]] {
        Dictionary(grouping: rows) { row in
            Grouping(session: row.checkInID, day: row.checkInID == nil ? Calendar.current.startOfDay(for: row.capturedAt) : nil)
        }.values.sorted { ($0.first?.capturedAt ?? .distantPast) > ($1.first?.capturedAt ?? .distantPast) }
    }

    var body: some View {
        PhotosGate {
            if theme.id == .switchback {
                VStack(spacing: 8) {
                    Button("Guided check-in", systemImage: "camera") { capture = .guided }.buttonStyle(LiftButton())
                    AdaptiveRow {
                        Button("Record video", systemImage: "video") { capture = .video }
                        Spacer()
                        Button("Import", systemImage: "photo.on.rectangle") { importing = true }
                    }.font(.headline).buttonStyle(.bordered).controlSize(.large)
                }
            }
            if library.missingCount > 0 && library.access == .full {
                VStack(alignment: .leading) {
                    Text("\(library.missingCount) missing from Photos").font(.headline)
                    Text("Restore the originals in Photos to see them here again.").font(.subheadline)
                    Button("Remove missing", role: .destructive) { clean = true }.buttonStyle(.bordered).controlSize(.large)
                }
            }
            if rows.isEmpty {
                ContentUnavailableView("Line up your first pose", systemImage: "person.crop.rectangle",
                                       description: Text("Follow six poses or import older photos. Add the same pose twice to compare."))
            } else {
                if theme.id == .switchback {
                    AdaptiveRow {
                        PageHeading("Timeline")
                        Spacer()
                        Button("Compare", systemImage: "rectangle.split.2x1") { comparing = true }.buttonStyle(.bordered).controlSize(.large)
                    }
                }
                LazyVStack(alignment: .leading, spacing: 26) {
                    ForEach(groups, id: \.first?.id) { group in
                        if let first = group.first {
                            MediaGroup(date: first.capturedAt, rows: group, choose: { viewing = $0 })
                        }
                    }
                }
            }
            if theme.id == .imprint {
                VStack(spacing: 0) {
                    Button { capture = .video } label: { ImprintEntry(title: "Record video") }
                    ImprintRule()
                    Button { importing = true } label: { ImprintEntry(title: "Import media") }
                }.buttonStyle(.plain)
                Button("Guided check-in", systemImage: "camera") { capture = .guided }.buttonStyle(LiftButton())
            }
        }
        .confirmationDialog("Remove missing entries?", isPresented: $clean, titleVisibility: .visible) {
            Button("Remove missing", role: .destructive) {
                guard library.access == .full, PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return }
                library.reconcile()
                removal.rememberLinks(rows.filter(\.isMissing), model: model)
                library.removeAllMissing()
            }
        } message: { Text("This removes unavailable links from WatchTrack. It leaves your Photos library alone.") }
        .sheet(isPresented: $importing) { ImportMedia() }
        .fullScreenCover(item: $capture) { CaptureScreen(mode: $0) }
        .navigationDestination(item: $viewing) { MediaDetail(row: $0) }
        #if DEBUG
        .task(id: rows.count) {
            guard Review.isOneOf("media", "camera", "import", "video"), !reviewed else { return }
            if Review.isOneOf("media") && rows.isEmpty { return }
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            reviewed = true
            if Review.isOneOf("camera") { capture = .guided }
            if Review.isOneOf("video") { capture = .video }
            if Review.isOneOf("media") { viewing = rows.first }
            if Review.isOneOf("import") { importing = true }
        }
        #endif
    }
}

private struct MediaGroup: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(PhoneAppModel.self) private var model
    let date: Date
    let rows: [ProgressMedia]
    let choose: (ProgressMedia) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if theme.id == .imprint {
                ImprintEntry(title: date.formatted(.dateTime.day().month(.wide).year()),
                             value: rows.compactMap(\.bodyWeightKg).first.map(model.weightLabel) ?? "", arrow: false)
            } else {
                AdaptiveRow {
                    Text(date.formatted(date: .abbreviated, time: rows.first?.checkInID == nil ? .omitted : .shortened))
                        .font(.headline)
                    Spacer()
                    if let weight = rows.compactMap(\.bodyWeightKg).first { Text(model.weightLabel(weight)) }
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 98, maximum: 175), spacing: 8)], alignment: .leading, spacing: 12) {
                ForEach(rows.reversed()) { row in
                    Button { choose(row) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            MediaImage(row: row)
                                .aspectRatio(0.76, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                                .overlay(alignment: .bottomLeading) {
                                    if row.kind == .video {
                                        Label(row.durationSeconds.map(WorkoutFormat.time) ?? "Video", systemImage: "play.fill")
                                            .font(.caption.bold()).padding(6).foregroundStyle(.white)
                                            .background(.black.opacity(0.72), in: Capsule()).padding(5)
                                    }
                                }
                            Text(row.linkedRecordID == nil ? row.pose.displayName : "Record video")
                                .font(.footnote.weight(.medium)).multilineTextAlignment(.leading)
                        }.accessibilityElement(children: .combine)
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

struct MediaImage: View {
    @Environment(MediaLibrary.self) private var library
    let row: ProgressMedia
    var full = false
    var fill = true
    @State private var image: UIImage?
    @State private var shown: UUID?
    @State private var loading = true
    @State private var retry = 0

    var body: some View {
        Color.secondary.opacity(0.10)
            .overlay {
                if row.isMissing {
                    Label(library.access == .limited ? "Hidden" : "Missing", systemImage: "photo.badge.exclamationmark")
                        .font(.caption).multilineTextAlignment(.center)
                } else if let image {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
                        .accessibilityHidden(!full)
                        .accessibilityLabel(row.pose.displayName)
                } else if loading {
                    ProgressView("Loading").controlSize(.small)
                } else if full {
                    Button("Retry") { retry += 1 }
                } else { Image(systemName: "icloud.slash").accessibilityLabel("Unavailable") }
            }
            .clipped()
            .task(id: "\(row.id)-\(library.revision)-\(retry)") {
                // Another photo's picture must go at once; an older copy of this one can stay until the new one is here.
                if shown != row.id || row.isMissing { image = nil }
                guard !row.isMissing else { return }
                loading = true
                let size = full ? CGSize(width: 600, height: 850) : CGSize(width: 180, height: 240)
                let result = await library.image(for: row, size: size, contentMode: fill ? .aspectFill : .aspectFit)
                guard !Task.isCancelled else { return }
                image = result
                shown = row.id
                loading = false
            }
    }
}

struct ImportMedia: View {
    @Environment(MediaLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var items: [PhotosPickerItem] = []
    @State private var pose = BodyPose.front
    @State private var error = ""
    var record: PersonalRecord?

    var body: some View {
        NavigationStack {
            Form {
                if let record {
                    Text(record.subjectName).font(.headline)
                } else {
                    Section {
                        Picker("Pose", selection: $pose) {
                            ForEach(BodyPose.allCases) { Text($0.displayName).tag($0) }
                        }
                    } footer: { Text("Select one pose per import. Original dates come from Photos.") }
                }
                Section {
                    let pickerLabel = record == nil ? "Choose photos or videos" : "Choose video"
                    PhotosPicker(selection: $items, maxSelectionCount: record == nil ? 30 : 1,
                                 matching: record == nil ? .any(of: [.images, .videos]) : .videos,
                                 photoLibrary: .shared()) {
                        Label(pickerLabel, systemImage: "photo.on.rectangle").foregroundStyle(.tint)
                    }
                    if !items.isEmpty { Text("\(items.count) selected") }
                    if !error.isEmpty { Label(error, systemImage: "exclamationmark.triangle").font(.subheadline) }
                } footer: {
                    Text("WatchTrack stores a link. The original stays in Photos.")
                }
            }
            .navigationTitle(record == nil ? "Import" : "Attach video")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(record == nil ? "Import" : "Attach") {
                        let added = library.linkExisting(assetIdentifiers: items.compactMap(\.itemIdentifier),
                                                         pose: record == nil ? pose : .custom,
                                                         linkedRecordID: record?.id, exerciseID: record?.subjectID)
                        guard added.count == items.count else {
                            error = "Linked \(added.count) of \(items.count). Check Photos permissions for the remaining items."
                            items = []
                            return
                        }
                        dismiss()
                    }.disabled(items.isEmpty).opacity(items.isEmpty ? 0.5 : 1)
                }
            }
        }
    }
}

struct MediaDetail: View {
    @Environment(RecentRemoval.self) private var removal
    @Environment(MediaLibrary.self) private var library
    @Environment(PhoneAppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let row: ProgressMedia
    @State private var player: AVPlayer?
    @State private var confirm = false
    @State private var failed = false
    @State private var revision = 0
    @State private var removing = false

    var body: some View {
        LogPage {
            if !removing {
                PhotosGate {
                    if row.kind == .video && !row.isMissing {
                        Group {
                            if let player {
                                VideoPlayer(player: player).onDisappear { player.pause() }
                            } else if failed {
                                Button("Retry video") { revision += 1 }
                            } else { ProgressView("Loading video…") }
                        }
                        .frame(maxWidth: .infinity, minHeight: 390)
                        .task(id: "\(library.revision)-\(revision)") {
                            failed = false
                            if let box = await library.playerItem(for: row) {
                                player = AVPlayer(playerItem: box.item)
                            } else { failed = true }
                        }
                    } else {
                        MediaImage(row: row, full: true, fill: false).aspectRatio(0.8, contentMode: .fit)
                    }
                    AdaptiveRow {
                        Text(row.capturedAt.formatted(date: .abbreviated, time: .shortened))
                        Spacer()
                        if let kg = row.bodyWeightKg { Text(model.weightLabel(kg)).bold() }
                    }
                    if let note = row.note { Text(note) }
                    Button("Remove from WatchTrack", systemImage: "trash", role: .destructive) { confirm = true }
                        .buttonStyle(.bordered).controlSize(.large)
                }
            }
        }
        .navigationTitle(removing ? "" : row.linkedRecordID != nil ? "Record video" : row.pose.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove this link?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Remove from WatchTrack", role: .destructive) {
                removal.rememberLinks([row], model: model)
                removing = true
                Task { await library.remove(row, alsoFromPhotos: false); dismiss() }
            }
        } message: { Text("The original will stay in Photos.") }
    }
}

struct PoseComparison: View {
    @Environment(MediaLibrary.self) private var library
    @Environment(PhoneAppModel.self) private var model
    @Query(sort: \ProgressMedia.capturedAt) private var media: [ProgressMedia]
    @State private var pose: BodyPose?
    @State private var left: UUID?
    @State private var right: UUID?
    @State private var overlay = false
    @State private var opacity = 0.5

    var body: some View {
        let photos = media.filter { !$0.isMissing && $0.kind == .photo && $0.linkedRecordID == nil }
        let grouped = Dictionary(grouping: photos, by: \.pose)
        let poses = BodyPose.allCases.filter { (grouped[$0]?.count ?? 0) > 1 }
        let choice = pose.flatMap { poses.contains($0) ? $0 : nil } ?? poses.first
        let matches = choice.flatMap { grouped[$0] } ?? []
        LogPage {
            PhotosGate {
                if let first = matches.first, let last = matches.last {
                    let before = matches.first { $0.id == left } ?? first
                    let after = matches.first { $0.id == right && $0.id != before.id } ?? (before.id == last.id ? first : last)
                    Menu {
                        ForEach(poses) { item in
                            Button(item.displayName) { pose = item; left = nil; right = nil }
                        }
                    } label: {
                        Label(first.pose.displayName, systemImage: "chevron.down").font(.title2.bold()).frame(minHeight: 44)
                    }
                    Picker("Layout", selection: $overlay) {
                        Text("Side by side").tag(false)
                        Text("Overlay").tag(true)
                    }.pickerStyle(.segmented)
                    AdaptiveRow {
                        dateMenu(before, other: after, choices: matches, selection: $left)
                        Spacer(minLength: 0)
                        dateMenu(after, other: before, choices: matches, selection: $right)
                    }
                    let ratio = min(aspect(before), aspect(after))
                    if overlay {
                        Slider(value: $opacity) { Text("Second photo opacity") }
                            minimumValueLabel: { Text("First") } maximumValueLabel: { Text("Second") }
                        ZStack {
                            MediaImage(row: before, full: true, fill: false)
                            MediaImage(row: after, full: true, fill: false).opacity(opacity)
                        }.aspectRatio(ratio, contentMode: .fit)
                    } else {
                        HStack(spacing: 4) {
                            MediaImage(row: before, full: true, fill: false)
                            MediaImage(row: after, full: true, fill: false)
                        }.aspectRatio(2 * ratio, contentMode: .fit)
                    }
                } else {
                    ContentUnavailableView("Repeat a pose", systemImage: "rectangle.split.2x1",
                                           description: Text("Capture or import two photos of the same pose to compare them."))
                }
            }
        }
        .navigationTitle("Compare").navigationBarTitleDisplayMode(.inline)
        #if DEBUG
        .onAppear { if Review.isOneOf("overlay") { overlay = true } }
        #endif
    }

    private func aspect(_ row: ProgressMedia) -> CGFloat {
        guard let asset = library.asset(for: row), asset.pixelHeight > 0 else { return 0.75 }
        return max(0.5, CGFloat(asset.pixelWidth) / CGFloat(asset.pixelHeight))
    }

    private func dateMenu(_ current: ProgressMedia, other: ProgressMedia, choices: [ProgressMedia],
                          selection: Binding<UUID?>) -> some View {
        Menu {
            ForEach(choices) { item in
                Button(item.capturedAt.formatted(date: .abbreviated, time: .shortened)) {
                    selection.wrappedValue = item.id
                }.disabled(item.id == other.id)
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                let sameDay = Calendar.current.isDate(current.capturedAt, inSameDayAs: other.capturedAt)
                Label(current.capturedAt.formatted(date: .abbreviated, time: sameDay ? .shortened : .omitted), systemImage: "chevron.down")
                    .font(.subheadline.bold())
                let kg = current.bodyWeightKg ?? BodyLog(context: model.container.mainContext).weightKg(near: current.capturedAt)
                Text(kg.map(model.weightLabel) ?? "No weigh-in").font(.footnote)
            }.frame(minHeight: 48)
        }
    }
}
