@preconcurrency import AVFoundation
import AppKit
import Foundation

/// Privacy-first on-demand webcam controller supporting:
/// - Instant mirrored live preview
/// - Genuine JPEG photo capture (`AVCapturePhotoOutput`, validated/re-encoded to standard JPEG)
/// - QuickTime-compatible H.264 `.mov` video recording with optional mic audio (`AVCaptureMovieFileOutput`)
@MainActor
public final class CameraMirrorService {
    public enum CameraStatus: Equatable, Sendable {
        case idle
        case requestingPermission
        case starting
        case running
        case denied
        case unavailable
    }

    public struct CapturedMedia: Equatable, Sendable {
        public let url: URL
        public let isVideo: Bool
        public let capturedAt: Date
    }

    public var onStatusChanged: ((CameraStatus, UUID) -> Void)?
    public var onPermissionJustGranted: (() -> Void)?
    public var onRecordingStateChanged: ((Bool, TimeInterval) -> Void)?
    public var onMediaCaptured: ((CapturedMedia) -> Void)?

    public private(set) var status: CameraStatus = .idle
    public private(set) var sessionID = UUID()
    public private(set) var activeSession: AVCaptureSession?
    public private(set) var isRecording: Bool = false
    public private(set) var recordingElapsed: TimeInterval = 0
    public private(set) var isCapturingPhoto: Bool = false
    public private(set) var lastCapturedMedia: CapturedMedia?
    public var recordWithAudio: Bool = true

    private let sessionQueue = DispatchQueue(label: "com.duyhung.dynamicnoti.camera")
    private var photoOutput: AVCapturePhotoOutput?
    private var movieOutput: AVCaptureMovieFileOutput?
    private var activePhotoDelegate: PhotoCaptureDelegate?
    private var activeMovieDelegate: MovieRecordingDelegate?

    private var wantsPreview = false
    private var isAwaitingVideoPermission = false
    private var isStartingRecording = false
    private var pendingForceStopAfterRecording = false
    private var generation: UInt64 = 0
    private var recordingTickTask: Task<Void, Never>?
    private var recordingStartDate: Date?

    public static var capturesDirectory: URL {
        let base = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("Notch Space", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public init() {}

    // MARK: - Preview Lifecycle

    public func startPreview() {
        wantsPreview = true

        if status == .running || status == .starting || isAwaitingVideoPermission {
            return
        }

        let auth = AVCaptureDevice.authorizationStatus(for: .video)
        switch auth {
        case .authorized:
            launchFreshSession()
        case .notDetermined:
            isAwaitingVideoPermission = true
            updateStatus(.requestingPermission)
            Task { @MainActor [weak self] in
                let granted = await Self.requestMediaAccessOffActor(for: .video)
                guard let self else { return }
                self.isAwaitingVideoPermission = false
                if granted {
                    self.wantsPreview = true
                    self.launchFreshSession()
                    self.onPermissionJustGranted?()
                } else {
                    self.wantsPreview = false
                    self.updateStatus(.denied)
                }
            }
        case .denied, .restricted:
            wantsPreview = false
            updateStatus(.denied)
        @unknown default:
            wantsPreview = false
            updateStatus(.unavailable)
        }
    }

    public func stopPreview(force: Bool = false) {
        wantsPreview = false

        if !force && (isRecording || isStartingRecording || isAwaitingVideoPermission) {
            return
        }

        // If force-stopping while recording, flush the movie trailer BEFORE tearing down the session
        if isRecording && force {
            pendingForceStopAfterRecording = true
            stopRecording()
            return
        }

        generation &+= 1
        photoOutput = nil
        movieOutput = nil

        if let oldSession = activeSession {
            activeSession = nil
            Self.teardownSessionOffActor(session: oldSession, queue: sessionQueue)
        }

        if status != .idle {
            sessionID = UUID()
            updateStatus(.idle)
        }
    }

    // MARK: - Photo Capture

    public func capturePhoto() {
        guard status == .running, let photoOutput, !isCapturingPhoto else { return }
        isCapturingPhoto = true

        let outputURL = Self.makeCaptureURL(prefix: "Photo", ext: "jpg")
        let delegate = PhotoCaptureDelegate { [weak self] savedURL in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.activePhotoDelegate = nil
                self.isCapturingPhoto = false
                if let savedURL {
                    NSSound(named: NSSound.Name("Pop"))?.play()
                    let media = CapturedMedia(url: savedURL, isVideo: false, capturedAt: Date())
                    self.lastCapturedMedia = media
                    self.onMediaCaptured?(media)
                }
            }
        }
        activePhotoDelegate = delegate

        Self.capturePhotoOffActor(
            output: photoOutput,
            destinationURL: outputURL,
            delegate: delegate,
            queue: sessionQueue
        )
    }

    // MARK: - Video Recording

    public func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    public func startRecording() {
        guard status == .running, !isRecording, !isStartingRecording, let session = activeSession else {
            return
        }
        isStartingRecording = true

        let wantAudio = recordWithAudio
        Task { @MainActor [weak self] in
            guard let self else { return }

            var allowAudio = false
            if wantAudio {
                let audioAuth = AVCaptureDevice.authorizationStatus(for: .audio)
                switch audioAuth {
                case .authorized:
                    allowAudio = true
                case .notDetermined:
                    allowAudio = await Self.requestMediaAccessOffActor(for: .audio)
                default:
                    allowAudio = false
                }
            }

            guard self.status == .running, !self.isRecording, self.activeSession === session else {
                self.isStartingRecording = false
                return
            }

            let freshMovieOutput = AVCaptureMovieFileOutput()
            self.movieOutput = freshMovieOutput
            let outputURL = Self.makeCaptureURL(prefix: "Video", ext: "mov")

            let delegate = MovieRecordingDelegate(
                onStarted: { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.handleRecordingStarted()
                    }
                },
                onFinished: { [weak self] savedURL in
                    Task { @MainActor [weak self] in
                        self?.handleRecordingFinished(savedURL: savedURL)
                    }
                }
            )
            self.activeMovieDelegate = delegate

            Self.startMovieRecordingOffActor(
                session: session,
                movieOutput: freshMovieOutput,
                attachAudio: allowAudio,
                destinationURL: outputURL,
                delegate: delegate,
                queue: self.sessionQueue
            )
        }
    }

    public func stopRecording() {
        guard (isRecording || isStartingRecording), let movieOutput else { return }
        Self.stopMovieRecordingOffActor(movieOutput: movieOutput, queue: sessionQueue)
    }

    public var hasUnfinishedRecording: Bool { isRecording || isStartingRecording }

    /// Stops recording and waits until the video file is complete, for use before quitting.
    public func finishRecording(timeout: TimeInterval = 10) async {
        let deadline = Date().addingTimeInterval(timeout)
        var didRequestStop = false
        while hasUnfinishedRecording, Date() < deadline {
            if isRecording, !didRequestStop {
                didRequestStop = true
                stopRecording()
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    public func openCapturesFolder() {
        NSWorkspace.shared.open(Self.capturesDirectory)
    }

    public func openLastCapture() {
        guard let url = lastCapturedMedia?.url else {
            openCapturesFolder()
            return
        }
        NSWorkspace.shared.open(url)
    }

    public func revealLastCapture() {
        guard let url = lastCapturedMedia?.url else {
            openCapturesFolder()
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - Private Session Setup & Recording State

    private func launchFreshSession() {
        generation &+= 1
        let myGen = generation

        if let oldSession = activeSession {
            activeSession = nil
            Self.teardownSessionOffActor(session: oldSession, queue: sessionQueue)
        }

        let freshSession = AVCaptureSession()
        let freshPhotoOutput = AVCapturePhotoOutput()
        let freshID = UUID()

        activeSession = freshSession
        photoOutput = freshPhotoOutput
        movieOutput = nil
        sessionID = freshID
        updateStatus(.starting)

        let queue = sessionQueue
        Task { @MainActor [weak self] in
            let finalStatus = await Self.configureAndStartOffActor(
                session: freshSession,
                photoOutput: freshPhotoOutput,
                queue: queue
            )
            guard let self else {
                Self.teardownSessionOffActor(session: freshSession, queue: queue)
                return
            }

            guard self.generation == myGen, (self.wantsPreview || self.isRecording) else {
                Self.teardownSessionOffActor(session: freshSession, queue: queue)
                return
            }

            if finalStatus == .running {
                self.updateStatus(.running)
            } else {
                self.activeSession = nil
                self.photoOutput = nil
                Self.teardownSessionOffActor(session: freshSession, queue: queue)
                self.updateStatus(finalStatus)
            }
        }
    }

    private func handleRecordingStarted() {
        isStartingRecording = false
        isRecording = true
        recordingStartDate = Date()
        recordingElapsed = 0
        NSSound(named: NSSound.Name("Tink"))?.play()
        onRecordingStateChanged?(true, 0)

        recordingTickTask?.cancel()
        recordingTickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, let self, self.isRecording else { break }
                self.recordingElapsed = max(0, Date().timeIntervalSince(self.recordingStartDate ?? Date()))
                self.onRecordingStateChanged?(true, self.recordingElapsed)
            }
        }
    }

    private func handleRecordingFinished(savedURL: URL?) {
        recordingTickTask?.cancel()
        recordingTickTask = nil
        activeMovieDelegate = nil
        isStartingRecording = false
        isRecording = false
        recordingElapsed = 0
        recordingStartDate = nil
        onRecordingStateChanged?(false, 0)

        if let session = activeSession, let oldMovieOutput = movieOutput {
            movieOutput = nil
            Self.detachMovieOutputOffActor(session: session, movieOutput: oldMovieOutput, queue: sessionQueue)
        }

        if let savedURL {
            NSSound(named: NSSound.Name("Glass"))?.play()
            let media = CapturedMedia(url: savedURL, isVideo: true, capturedAt: Date())
            lastCapturedMedia = media
            onMediaCaptured?(media)
        }

        if !wantsPreview || pendingForceStopAfterRecording {
            pendingForceStopAfterRecording = false
            stopPreview(force: true)
        }
    }

    private func updateStatus(_ newStatus: CameraStatus) {
        status = newStatus
        onStatusChanged?(newStatus, sessionID)
    }

    private static func makeCaptureURL(prefix: String, ext: String) -> URL {
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd_HHmmss"
        let stamp = df.string(from: Date())
        return capturesDirectory.appendingPathComponent("NotchSpace_\(prefix)_\(stamp).\(ext)")
    }

    // MARK: - Non-Isolated AVFoundation Workers (Swift 6 safe)

    private nonisolated static func requestMediaAccessOffActor(for mediaType: AVMediaType) async -> Bool {
        await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: mediaType) { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    private nonisolated static func teardownSessionOffActor(session: AVCaptureSession, queue: DispatchQueue) {
        queue.async {
            if session.isRunning {
                session.stopRunning()
            }
            session.beginConfiguration()
            for input in session.inputs {
                session.removeInput(input)
            }
            for output in session.outputs {
                session.removeOutput(output)
            }
            session.commitConfiguration()
        }
    }

    private nonisolated static func configureAndStartOffActor(
        session: AVCaptureSession,
        photoOutput: AVCapturePhotoOutput,
        queue: DispatchQueue
    ) async -> CameraStatus {
        await withCheckedContinuation { continuation in
            queue.async {
                session.beginConfiguration()
                if session.canSetSessionPreset(.hd1280x720) {
                    session.sessionPreset = .hd1280x720
                } else {
                    session.sessionPreset = .medium
                }

                guard let device = AVCaptureDevice.default(for: .video),
                      let videoInput = try? AVCaptureDeviceInput(device: device),
                      session.canAddInput(videoInput) else {
                    session.commitConfiguration()
                    continuation.resume(returning: .unavailable)
                    return
                }

                session.addInput(videoInput)

                if session.canAddOutput(photoOutput) {
                    session.addOutput(photoOutput)
                }

                session.commitConfiguration()
                session.startRunning()
                continuation.resume(returning: session.isRunning ? .running : .unavailable)
            }
        }
    }

    private nonisolated static func capturePhotoOffActor(
        output: AVCapturePhotoOutput,
        destinationURL: URL,
        delegate: PhotoCaptureDelegate,
        queue: DispatchQueue
    ) {
        queue.async {
            delegate.destinationURL = destinationURL
            let settings: AVCapturePhotoSettings
            if output.availablePhotoCodecTypes.contains(.jpeg) {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            } else {
                settings = AVCapturePhotoSettings()
            }
            output.capturePhoto(with: settings, delegate: delegate)
        }
    }

    private nonisolated static func startMovieRecordingOffActor(
        session: AVCaptureSession,
        movieOutput: AVCaptureMovieFileOutput,
        attachAudio: Bool,
        destinationURL: URL,
        delegate: MovieRecordingDelegate,
        queue: DispatchQueue
    ) {
        queue.async {
            session.beginConfiguration()

            if attachAudio {
                let hasAudio = session.inputs.contains {
                    ($0 as? AVCaptureDeviceInput)?.device.hasMediaType(.audio) == true
                }
                if !hasAudio,
                   let audioDevice = AVCaptureDevice.default(for: .audio),
                   let audioInput = try? AVCaptureDeviceInput(device: audioDevice),
                   session.canAddInput(audioInput) {
                    session.addInput(audioInput)
                }
            }

            if session.canAddOutput(movieOutput) {
                session.addOutput(movieOutput)
            }
            movieOutput.movieFragmentInterval = .invalid
            session.commitConfiguration()

            // Explicitly configure H.264 for universal QuickTime / Finder / AirDrop compatibility
            if let videoConnection = movieOutput.connection(with: .video) {
                movieOutput.setOutputSettings(
                    [AVVideoCodecKey: AVVideoCodecType.h264],
                    for: videoConnection
                )
            }

            // Allow 250ms for newly attached movie + audio connections to deliver active frames
            // so the .mov file always begins cleanly with a valid keyframe and moov atom.
            queue.asyncAfter(deadline: .now() + 0.25) {
                guard session.isRunning, !movieOutput.isRecording else { return }
                movieOutput.startRecording(to: destinationURL, recordingDelegate: delegate)
            }
        }
    }

    private nonisolated static func stopMovieRecordingOffActor(
        movieOutput: AVCaptureMovieFileOutput,
        queue: DispatchQueue
    ) {
        queue.async {
            if movieOutput.isRecording {
                movieOutput.stopRecording()
            }
        }
    }

    private nonisolated static func detachMovieOutputOffActor(
        session: AVCaptureSession,
        movieOutput: AVCaptureMovieFileOutput,
        queue: DispatchQueue
    ) {
        queue.async {
            session.beginConfiguration()
            session.removeOutput(movieOutput)
            for input in session.inputs {
                if (input as? AVCaptureDeviceInput)?.device.hasMediaType(.audio) == true {
                    session.removeInput(input)
                }
            }
            session.commitConfiguration()
        }
    }
}

// MARK: - Non-Isolated AVFoundation Delegates (Prevents Swift 6 MainActor Runtime Assertions)

private final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    var destinationURL: URL?
    private let completion: @Sendable (URL?) -> Void

    init(completion: @escaping @Sendable (URL?) -> Void) {
        self.completion = completion
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: (any Error)?
    ) {
        guard error == nil, let url = destinationURL else {
            completion(nil)
            return
        }

        // Guarantee genuine standard JPEG bytes (0xFF 0xD8) so Preview/QuickLook/Finder always open cleanly
        let jpegData: Data? = {
            if let raw = photo.fileDataRepresentation(), raw.count > 2 {
                if raw[0] == 0xFF && raw[1] == 0xD8 {
                    return raw
                }
                if let rep = NSBitmapImageRep(data: raw),
                   let converted = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.92]) {
                    return converted
                }
            }
            if let cgImage = photo.cgImageRepresentation() {
                let rep = NSBitmapImageRep(cgImage: cgImage)
                return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.92])
            }
            return nil
        }()

        guard let jpegData, !jpegData.isEmpty else {
            completion(nil)
            return
        }

        do {
            try jpegData.write(to: url, options: .atomic)
            completion(url)
        } catch {
            completion(nil)
        }
    }
}

private final class MovieRecordingDelegate: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    private let onStarted: @Sendable () -> Void
    private let onFinished: @Sendable (URL?) -> Void

    init(
        onStarted: @escaping @Sendable () -> Void,
        onFinished: @escaping @Sendable (URL?) -> Void
    ) {
        self.onStarted = onStarted
        self.onFinished = onFinished
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didStartRecordingTo fileURL: URL,
        from connections: [AVCaptureConnection]
    ) {
        onStarted()
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: (any Error)?
    ) {
        let finishedOK: Bool
        if let nsErr = error as NSError? {
            finishedOK = (nsErr.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true
        } else {
            finishedOK = true
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: outputFileURL.path)
        let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

        if finishedOK && fileSize > 0 {
            onFinished(outputFileURL)
        } else {
            try? FileManager.default.removeItem(at: outputFileURL)
            onFinished(nil)
        }
    }
}
