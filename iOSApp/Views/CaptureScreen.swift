import AVKit
import SwiftData
import SwiftUI
import WatchTrackKit

enum CaptureMode: String, Identifiable {
    case guided, video
    var id: String { rawValue }
}

struct CaptureScreen: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @Environment(MediaLibrary.self) private var library
    @Environment(\.openURL) private var openURL
    @Query(sort: \ProgressMedia.capturedAt, order: .reverse) private var media: [ProgressMedia]
    let mode: CaptureMode
    var record: PersonalRecord?

    @State private var camera = PoseCamera()
    @State private var checkIn = UUID()
    @State private var index = 0
    @State private var videoPose = BodyPose.custom
    @State private var ghost: UIImage?
    @State private var opacity = 0.28
    @State private var delay = 5
    @State private var remaining: Int?
    @State private var timer: Task<Void, Never>?
    @State private var photo: Data?
    @State private var movie: URL?
    @State private var duration = 0.0
    @State private var player: AVPlayer?
    @State private var busy = false
    @State private var error = ""
    @State private var abandon = false
    @State private var importer = false
    @State private var captured = Date.now

    private var poses: [BodyPose] { BodyPose.guidedSequence }
    private var pose: BodyPose { mode == .guided ? poses[index] : videoPose }
    private var reviewing: Bool { movie != nil || photo != nil }
    private var recording: Bool { camera.state == .recording }

    var body: some View {
        NavigationStack {
            GeometryReader { bounds in
                ScrollView {
                    VStack(spacing: 12) {
                        if mode == .guided {
                            Text("Pose \(index + 1) of \(poses.count)").font(.subheadline)
                            Text(pose.displayName).font(.title2.bold().width(.condensed))
                        } else if let record {
                            Text(record.subjectName).font(.title2.bold())
                        } else {
                            Picker("Pose", selection: $videoPose) {
                                ForEach(BodyPose.allCases) { Text($0.displayName).tag($0) }
                            }.disabled(reviewing || busy || remaining != nil || recording)
                        }
                        if reviewing {
                            review
                        } else {
                            preview
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom)
                    .frame(minHeight: bounds.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .navigationTitle(mode == .guided ? "Guided check-in" : "Record video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(index == 0 ? "Close" : "Finish") {
                        if reviewing { abandon = true } else { dismiss() }
                    }.disabled(busy || recording)
                }
                if camera.state == .ready && !reviewing && remaining == nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Flip camera", systemImage: "camera.rotate") {
                            busy = true
                            Task { await camera.flip(); busy = false }
                        }.disabled(busy)
                    }
                }
            }
            .alert("Capture failed", isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } })) {
                Button("OK") {}
            } message: { Text(error) }
            .confirmationDialog("Discard this take?", isPresented: $abandon, titleVisibility: .visible) {
                Button("Discard take", role: .destructive) { discard(); dismiss() }
            } message: { Text("Earlier poses you kept are already in Photos.") }
            .sheet(isPresented: $importer, onDismiss: { dismiss() }) { ImportMedia(record: record) }
        }
        .preferredColorScheme(.dark)
        .foregroundStyle(theme.ink(.dark), theme.ink(.dark).opacity(0.8))
        .tint(theme.accent(.dark))
        .interactiveDismissDisabled(reviewing || recording || busy)
        .task { await start() }
        .task(id: pose) {
            ghost = nil
            guard record == nil, library.access == .full || library.access == .limited, let previous = media.first(where: {
                $0.pose == pose && $0.kind == .photo && !$0.isMissing && $0.checkInID != checkIn
            }) else { return }
            let image = await library.image(for: previous, size: CGSize(width: 480, height: 780), contentMode: .aspectFit)
            if !Task.isCancelled { ghost = image }
        }
        .onChange(of: scene) {
            if scene != .active { cancelTimer() }
            if scene == .active && camera.state == .denied { Task { await start() } }
            if scene == .background && recording { stopVideo() }
        }
        .onDisappear { cancelTimer(); camera.stop(); discard() }
    }

    private func start() async {
        #if !targetEnvironment(simulator)
        await camera.start(withAudio: mode == .video)
        if Task.isCancelled { camera.stop() }
        #endif
    }

    @ViewBuilder private var preview: some View {
        #if targetEnvironment(simulator)
        unavailable("Use a device with a camera for guided photos or video. You can import from Photos here.")
        #else
        switch camera.state {
        case .idle, .needsPermission:
            ProgressView("Starting camera…").frame(maxHeight: .infinity)
        case .denied:
            unavailable("Enable the camera in Settings to take photos and record video.")
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        case .failed(let message):
            unavailable(message)
            Button("Retry camera") { Task { await start() } }
        case .ready, .recording:
            Color.black.overlay {
                CameraPreview(session: camera.session)
                if let ghost {
                    Image(uiImage: ghost).resizable().scaledToFill().opacity(opacity).allowsHitTesting(false)
                }
                if let remaining {
                    Text("\(remaining)").font(theme.figure(110)).padding()
                        .background(.black.opacity(0.6), in: Circle())
                        .accessibilityLabel("Capturing in \(remaining) seconds")
                }
            }.frame(minHeight: 325).clipped()
            if ghost != nil && !recording {
                AdaptiveRow {
                    Text("Previous pose")
                    Slider(value: $opacity, in: 0...0.85).accessibilityLabel("Previous photo opacity")
                    Text(opacity.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
                }
            }
            if recording {
                if let start = camera.recordingStartedAt { Text(start, style: .timer).monospacedDigit() }
                Button("Stop recording", systemImage: "stop.fill", action: stopVideo).buttonStyle(LiftButton()).disabled(busy)
            } else if remaining != nil {
                Button("Cancel timer", action: cancelTimer).buttonStyle(LiftButton(secondary: true))
            } else {
                Picker("Self-timer", selection: $delay) {
                    ForEach([0, 3, 5, 10, 15], id: \.self) { n in Text(n == 0 ? "Off" : "\(n)s").tag(n) }
                }.pickerStyle(.segmented)
                Button(mode == .guided ? "Take photo" : "Start recording",
                       systemImage: mode == .guided ? "camera.fill" : "video.fill", action: shutter)
                    .buttonStyle(LiftButton()).disabled(busy)
            }
        }
        #endif
    }

    private func unavailable(_ message: String) -> some View {
        ContentUnavailableView {
            Label("Camera unavailable", systemImage: "camera")
        } description: { Text(message) } actions: {
            Button("Import from Photos") { importer = true }.buttonStyle(LiftButton())
        }
    }

    @ViewBuilder private var review: some View {
        if let photo, let image = UIImage(data: photo) {
            Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: .infinity)
        } else if let player {
            VideoPlayer(player: player).frame(minHeight: 325, maxHeight: .infinity)
        }
        AdaptiveRow {
            Button("Retake", action: discard).buttonStyle(LiftButton(secondary: true))
            Button(busy ? "Saving…" : "Keep", action: keep).buttonStyle(LiftButton())
        }.disabled(busy)
    }

    private func cancelTimer() { timer?.cancel(); remaining = nil }

    private func shutter() {
        guard !busy, remaining == nil else { return }
        timer = Task {
            for n in (0..<delay).reversed() {
                remaining = n + 1
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
            remaining = nil
            guard !Task.isCancelled else { return }
            captured = .now
            if mode == .video {
                camera.startRecording()
            } else {
                busy = true
                do { photo = try await camera.capturePhoto() }
                catch { self.error = error.localizedDescription }
                busy = false
            }
        }
    }

    private func stopVideo() {
        guard !busy else { return }
        busy = true
        Task {
            do {
                let result = try await camera.stopRecording()
                movie = result.url
                duration = result.duration
                player = AVPlayer(url: result.url)
            } catch {
                self.error = error.localizedDescription
                camera.stop()
                await start()
            }
            busy = false
        }
    }

    private func discard() {
        player?.pause()
        player = nil
        if let movie { try? FileManager.default.removeItem(at: movie) }
        movie = nil
        photo = nil
    }

    private func keep() {
        guard !busy else { return }
        busy = true
        player?.pause()
        Task {
            defer { busy = false }
            do {
                if let photo {
                    _ = try await library.savePhoto(photo, pose: pose, checkInID: checkIn, capturedAt: captured)
                } else if let movie {
                    _ = try await library.saveVideo(at: movie, pose: pose, duration: duration, checkInID: checkIn,
                                                   capturedAt: captured, linkedRecordID: record?.id, exerciseID: record?.subjectID)
                } else { return }
                discard()
                if mode == .guided && index + 1 < poses.count { index += 1 } else { dismiss() }
            } catch { self.error = error.localizedDescription }
        }
    }
}
