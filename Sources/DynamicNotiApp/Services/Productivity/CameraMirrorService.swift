@preconcurrency import AVFoundation
import AppKit
import Foundation

/// Privacy-first on-demand webcam preview controller.
/// Starts hardware capture ONLY while the Mirror tab is actively visible and
/// tears down AVCaptureSession immediately upon collapse or tab switch.
@MainActor
public final class CameraMirrorService {
    public enum CameraStatus: Equatable {
        case idle
        case requestingPermission
        case running
        case denied
        case unavailable
    }

    public var onStatusChanged: ((CameraStatus) -> Void)?
    public private(set) var status: CameraStatus = .idle
    public let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(label: "com.duyhung.dynamicnoti.camera")
    private var isConfigured = false

    public init() {}

    public func startPreview() {
        let auth = AVCaptureDevice.authorizationStatus(for: .video)
        switch auth {
        case .authorized:
            configureAndStart()
        case .notDetermined:
            updateStatus(.requestingPermission)
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor in
                    guard let self else { return }
                    if granted {
                        self.configureAndStart()
                    } else {
                        self.updateStatus(.denied)
                    }
                }
            }
        case .denied, .restricted:
            updateStatus(.denied)
        @unknown default:
            updateStatus(.unavailable)
        }
    }

    public func stopPreview() {
        let captureSession = session
        sessionQueue.async {
            if captureSession.isRunning {
                captureSession.stopRunning()
            }
        }
        if status == .running || status == .requestingPermission {
            updateStatus(.idle)
        }
    }

    private func configureAndStart() {
        let captureSession = session
        let alreadyConfigured = isConfigured
        sessionQueue.async { [weak self] in
            var configuredNow = alreadyConfigured
            var finalStatus: CameraStatus = .running

            if !alreadyConfigured {
                captureSession.beginConfiguration()
                captureSession.sessionPreset = .medium

                if let device = AVCaptureDevice.default(for: .video),
                   let input = try? AVCaptureDeviceInput(device: device),
                   captureSession.canAddInput(input) {
                    captureSession.addInput(input)
                    captureSession.commitConfiguration()
                    configuredNow = true
                } else {
                    captureSession.commitConfiguration()
                    finalStatus = .unavailable
                }
            }

            if finalStatus == .running && !captureSession.isRunning {
                captureSession.startRunning()
            }

            let didConfigure = configuredNow
            let statusResult = finalStatus
            Task { @MainActor [weak self] in
                guard let self else { return }
                if didConfigure {
                    self.isConfigured = true
                }
                self.updateStatus(statusResult)
            }
        }
    }

    private func updateStatus(_ newStatus: CameraStatus) {
        status = newStatus
        onStatusChanged?(newStatus)
    }
}
