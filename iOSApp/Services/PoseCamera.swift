import AVFoundation
import SwiftUI
import UIKit

/// Camera for progress photos and videos.
///
/// The UI drives it: `start()`, `capturePhoto()`, `startRecording()` / `stopRecording()`, `flip()`.
/// Pair it with `CameraPreview` and, for consistent framing week to week, lay last time's photo of the
/// same pose over the preview at low opacity (the "ghost") so the lifter can line up before shooting.
@MainActor
@Observable
final class PoseCamera: NSObject {
    enum State: Equatable { case idle, needsPermission, denied, ready, recording, failed(String) }

    private(set) var state: State = .idle
    private(set) var position: AVCaptureDevice.Position = .back
    private(set) var recordingStartedAt: Date?

    nonisolated(unsafe) let session = AVCaptureSession()
    nonisolated(unsafe) private let photoOutput = AVCapturePhotoOutput()
    nonisolated(unsafe) private let movieOutput = AVCaptureMovieFileOutput()
    private let sessionQueue = DispatchQueue(label: "watchtrack.camera")

    private var photoContinuation: CheckedContinuation<Data, Error>?
    private var movieContinuation: CheckedContinuation<URL, Error>?

    /// Asks for camera (and microphone, for video) access, configures, and starts the preview.
    func start(withAudio: Bool = true) async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined:
            state = .needsPermission
            guard await AVCaptureDevice.requestAccess(for: .video) else { state = .denied; return }
        case .denied, .restricted:
            state = .denied
            return
        default: break
        }
        if withAudio, AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
        let position = self.position
        let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            sessionQueue.async { c.resume(returning: self.configure(position: position, withAudio: withAudio)) }
        }
        state = ok ? .ready : .failed("The camera couldn't start. Close other camera apps and try again.")
    }

    func stop() {
        sessionQueue.async { if self.session.isRunning { self.session.stopRunning() } }
        state = .idle
    }

    /// Switches between the back camera (someone else shoots, or a tripod) and the front camera (selfie).
    func flip() async {
        guard state == .ready else { return }
        position = position == .back ? .front : .back
        let position = self.position
        _ = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            sessionQueue.async { c.resume(returning: self.configure(position: position, withAudio: true)) }
        }
    }

    /// Takes a photo and returns HEIC/JPEG data ready for `MediaLibrary.savePhoto`.
    func capturePhoto() async throws -> Data {
        guard state == .ready else { throw CameraError.notReady }
        return try await withCheckedThrowingContinuation { continuation in
            photoContinuation = continuation
            let settings = AVCapturePhotoSettings()
            settings.photoQualityPrioritization = .quality
            photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    /// Starts recording a video to a temporary file.
    func startRecording() {
        guard state == .ready, !movieOutput.isRecording else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("watchtrack-\(UUID().uuidString).mov")
        movieOutput.startRecording(to: url, recordingDelegate: self)
        recordingStartedAt = .now
        state = .recording
    }

    /// Stops recording and returns the file URL and its length in seconds.
    func stopRecording() async throws -> (url: URL, duration: Double) {
        guard movieOutput.isRecording else { throw CameraError.notReady }
        let started = recordingStartedAt ?? .now
        let url = try await withCheckedThrowingContinuation { continuation in
            movieContinuation = continuation
            movieOutput.stopRecording()
        }
        state = .ready
        recordingStartedAt = nil
        return (url, Date.now.timeIntervalSince(started))
    }

    nonisolated private func configure(position: AVCaptureDevice.Position, withAudio: Bool) -> Bool {
        let ok = applyConfiguration(position: position, withAudio: withAudio)
        // Start only after the configuration is committed; starting inside begin/commit can raise on device.
        if ok, !session.isRunning { session.startRunning() }
        return ok
    }

    nonisolated private func applyConfiguration(position: AVCaptureDevice.Position, withAudio: Bool) -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .high
        for input in session.inputs { session.removeInput(input) }
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
              let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return false }
        session.addInput(input)
        if withAudio, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
           let mic = AVCaptureDevice.default(for: .audio), let micInput = try? AVCaptureDeviceInput(device: mic), session.canAddInput(micInput) {
            session.addInput(micInput)
        }
        if !session.outputs.contains(photoOutput), session.canAddOutput(photoOutput) { session.addOutput(photoOutput) }
        if !session.outputs.contains(movieOutput), session.canAddOutput(movieOutput) { session.addOutput(movieOutput) }
        if let connection = movieOutput.connection(with: .video), connection.isVideoMirroringSupported {
            connection.isVideoMirrored = position == .front
        }
        return true
    }

    enum CameraError: LocalizedError {
        case notReady, captureFailed
        var errorDescription: String? {
            switch self {
            case .notReady: "The camera isn't ready yet."
            case .captureFailed: "The photo didn't save. Try again."
            }
        }
    }
}

extension PoseCamera: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = photo.fileDataRepresentation()
        Task { @MainActor in
            if let data { self.photoContinuation?.resume(returning: data) }
            else { self.photoContinuation?.resume(throwing: error ?? CameraError.captureFailed) }
            self.photoContinuation = nil
        }
    }
}

extension PoseCamera: AVCaptureFileOutputRecordingDelegate {
    nonisolated func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                                from connections: [AVCaptureConnection], error: Error?) {
        // AVFoundation reports a benign error when a recording simply stops; the file is still fine.
        let finished = (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool ?? (error == nil)
        Task { @MainActor in
            if finished { self.movieContinuation?.resume(returning: outputFileURL) }
            else { self.movieContinuation?.resume(throwing: error ?? CameraError.captureFailed) }
            self.movieContinuation = nil
        }
    }
}

/// Live camera preview for SwiftUI.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}
