@preconcurrency import AVFoundation
import CoreImage
import Foundation

enum QRCodeReader {
    /// Text of every QR code in the picture.
    static func texts(in image: CIImage) -> [String] {
        let detector = CIDetector(
            ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        )
        return (detector?.features(in: image) ?? []).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
    }
}

/// Camera that only looks for QR codes; no picture is kept.
@MainActor
final class QRCodeScanner {
    enum Status: Equatable {
        case off, askingPermission, starting, running, denied, unavailable
    }

    var onStatusChanged: ((Status) -> Void)?
    var onPermissionJustGranted: (() -> Void)?
    var onText: ((String) -> Void)?
    private(set) var session: AVCaptureSession?
    private var status = Status.off {
        didSet {
            if status != oldValue { onStatusChanged?(status) }
        }
    }
    private var delegate: Delegate?
    private let queue = DispatchQueue(label: "com.duyhung.notchspace.qr-camera")

    func start() {
        guard status != .askingPermission, session == nil else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            launch()
        case .notDetermined:
            status = .askingPermission
            Task { @MainActor [weak self] in
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                guard let self else { return }
                self.status = granted ? .off : .denied
                if granted { self.onPermissionJustGranted?() }
            }
        default:
            status = .denied
        }
    }

    func stop() {
        guard status != .askingPermission else { return }
        if let session {
            Self.tearDown(session, on: queue)
            self.session = nil
            delegate = nil
        }
        status = .off
    }

    private func launch() {
        let session = AVCaptureSession()
        let delegate = Delegate { [weak self] text in
            Task { @MainActor [weak self] in
                guard let self, self.session === session else { return }
                self.onText?(text)
            }
        }
        self.session = session
        self.delegate = delegate
        status = .starting
        let queue = queue
        Task { @MainActor [weak self] in
            let isRunning = await Self.configure(session, delegate: delegate, on: queue)
            guard let self, self.session === session else { return }
            if isRunning {
                self.status = .running
            } else {
                self.stop()
                self.status = .unavailable
            }
        }
    }

    private nonisolated static func configure(
        _ session: AVCaptureSession, delegate: Delegate, on queue: DispatchQueue
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                let output = AVCaptureMetadataOutput()
                session.beginConfiguration()
                // An export of ten accounts is a dense code, so use all the detail there is
                session.sessionPreset = session.canSetSessionPreset(.hd1920x1080) ? .hd1920x1080 : .high
                guard let camera = AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: camera),
                      session.canAddInput(input), session.canAddOutput(output) else {
                    session.commitConfiguration()
                    continuation.resume(returning: false)
                    return
                }
                session.addInput(input)
                session.addOutput(output)
                guard output.availableMetadataObjectTypes.contains(.qr) else {
                    session.commitConfiguration()
                    continuation.resume(returning: false)
                    return
                }
                output.setMetadataObjectsDelegate(delegate, queue: queue)
                output.metadataObjectTypes = [.qr]
                session.commitConfiguration()
                session.startRunning()
                continuation.resume(returning: session.isRunning)
            }
        }
    }

    private nonisolated static func tearDown(_ session: AVCaptureSession, on queue: DispatchQueue) {
        queue.async {
            session.stopRunning()
            session.inputs.forEach(session.removeInput)
            session.outputs.forEach(session.removeOutput)
        }
    }

    private final class Delegate: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
        private let onText: @Sendable (String) -> Void
        /// Only touched on the camera queue: the same code is seen many times per second.
        private var lastText: String?

        init(onText: @escaping @Sendable (String) -> Void) {
            self.onText = onText
        }

        func metadataOutput(
            _ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection
        ) {
            for case let object as AVMetadataMachineReadableCodeObject in objects {
                guard let text = object.stringValue, text != lastText else { continue }
                lastText = text
                onText(text)
            }
        }
    }
}
