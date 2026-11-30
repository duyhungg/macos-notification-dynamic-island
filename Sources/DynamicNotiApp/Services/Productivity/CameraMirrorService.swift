@preconcurrency import AVFoundation
import AppKit
import Foundation

/// Privacy-first on-demand webcam preview controller.
/// Starts hardware capture ONLY while the Mirror tab is actively visible and
/// tears down AVCaptureSession immediately upon collapse or tab switch.
@MainActor
public final class CameraMirrorService {
    public enum CameraStatus: Equatable, Sendable {
        case idle
        case requestingPermission
        case running
        case denied
        case unavailable
    }

    public var onStatusChanged: ((CameraStatus) -> Void)?
    public var onPermissionJustGranted: (() -> Void)?
    public private(set) var status: CameraStatus = .idle
    public let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(label: "com.duyhung.dynamicnoti.camera")
    private var isConfigured = false
    private var wantsPreview = false

    public init() {}

    public func startPreview() {
        wantsPreview = true
        let auth = AVCaptureDevice.authorizationStatus(for: .video)
        switch auth {
        case .authorized:
            configureAndStart()
        case .notDetermined:
            updateStatus(.requestingPermission)
            Task { @MainActor [weak self] in
                let granted = await Self.requestVideoAccessOffActor()
                guard let self else { return }
                if granted {
                    self.wantsPreview = true
                    self.onPermissionJustGranted?()
                    self.configureAndStart()
                } else {
                    self.updateStatus(.denied)
                }
            }
        case .denied, .restricted:
            updateStatus(.denied)
        @unknown default:
            updateStatus(.unavailable)
        }
    }

    public func stopPreview() {
        wantsPreview = false
        Self.stopSessionOffActor(session: session, queue: sessionQueue)
        if status == .running || status == .requestingPermission {
            updateStatus(.idle)
        }
    }

    private func configureAndStart() {
        let captureSession = session
        let alreadyConfigured = isConfigured
        let queue = sessionQueue

        Task { @MainActor [weak self] in
            let (didConfigure, finalStatus) = await Self.configureAndStartOffActor(
                session: captureSession,
                alreadyConfigured: alreadyConfigured,
                queue: queue
            )
            guard let self else { return }
            if didConfigure {
                self.isConfigured = true
            }
            if self.wantsPreview {
                self.updateStatus(finalStatus)
            } else {
                Self.stopSessionOffActor(session: captureSession, queue: queue)
                self.updateStatus(.idle)
            }
        }
    }

    private func updateStatus(_ newStatus: CameraStatus) {
        status = newStatus
        onStatusChanged?(newStatus)
    }

    // MARK: - Non-Isolated AVFoundation Workers (Swift 6 safe)

    private nonisolated static func requestVideoAccessOffActor() async -> Bool {
        await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .video) { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    private nonisolated static func stopSessionOffActor(session: AVCaptureSession, queue: DispatchQueue) {
        queue.async {
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    private nonisolated static func configureAndStartOffActor(
        session: AVCaptureSession,
        alreadyConfigured: Bool,
        queue: DispatchQueue
    ) async -> (Bool, CameraStatus) {
        await withCheckedContinuation { continuation in
            queue.async {
                var configuredNow = alreadyConfigured
                var finalStatus: CameraStatus = .running

                if !alreadyConfigured {
                    session.beginConfiguration()
                    session.sessionPreset = .medium

                    if let device = AVCaptureDevice.default(for: .video),
                       let input = try? AVCaptureDeviceInput(device: device),
                       session.canAddInput(input) {
                        session.addInput(input)
                        session.commitConfiguration()
                        configuredNow = true
                    } else {
                        session.commitConfiguration()
                        finalStatus = .unavailable
                    }
                }

                if finalStatus == .running && !session.isRunning {
                    session.startRunning()
                }

                continuation.resume(returning: (configuredNow, finalStatus))
            }
        }
    }
}
