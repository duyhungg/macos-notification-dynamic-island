import AVFoundation
import AppKit
import DynamicNotiCore
import SwiftUI

/// Instant mirrored webcam preview with native Photo Capture and Video Recording (+ optional mic audio).
/// Captures save to ~/Pictures/DynamicNoti and automatically appear in File Shelf for drag/AirDrop.
public struct CameraMirrorWidget: View {
    @Bindable var coordinator: IslandCoordinator
    @State private var shutterFlashOpacity: Double = 0
    @State private var isMirroredPreview: Bool = true

    public init(coordinator: IslandCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        ZStack {
            switch coordinator.cameraStatus {
            case .running:
                if let session = coordinator.cameraService.activeSession {
                    liveCameraBody(session: session)
                }

            case .requestingPermission, .starting, .idle:
                VStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Starting camera preview…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.white.opacity(0.65))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .denied:
                VStack(spacing: 7) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Color.orange)
                    Text("Camera Permission Denied")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                    Button("Open Camera Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .unavailable:
                VStack(spacing: 6) {
                    Image(systemName: "video.slash.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Color.white.opacity(0.45))
                    Text("No Camera Available")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.75))
                    Button("Retry") {
                        coordinator.cameraService.stopPreview(force: true)
                        coordinator.cameraService.startPreview()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            coordinator.ensureCameraStartedForMirror()
        }
        .onDisappear {
            coordinator.cameraService.stopPreview(force: false)
        }
    }

    @ViewBuilder
    private func liveCameraBody(session: AVCaptureSession) -> some View {
        ZStack {
            CameraPreviewRepresentable(session: session)
                .id(coordinator.cameraSessionID)
                .scaleEffect(x: isMirroredPreview ? -1 : 1, y: 1)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            coordinator.isRecordingVideo ? Color.red.opacity(0.75) : Color.white.opacity(0.14),
                            lineWidth: coordinator.isRecordingVideo ? 1.5 : 0.75
                        )
                )

            // Crisp camera shutter flash overlay
            if shutterFlashOpacity > 0 {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(shutterFlashOpacity))
                    .allowsHitTesting(false)
            }

            // Top & Bottom Floating Camera HUD Overlays
            VStack {
                // Top Row: Live/REC badge + Saved/Folder quick button
                HStack(spacing: 6) {
                    if coordinator.isRecordingVideo {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(Color.red)
                                .frame(width: 7, height: 7)
                            Text("REC \(MediaTrack.formatDuration(coordinator.recordingElapsed))")
                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(Color.white)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Color.red.opacity(0.85), in: Capsule())
                    } else {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 6, height: 6)
                            Text("Live")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.92))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Color.black.opacity(0.55), in: Capsule())
                    }

                    Spacer()

                    if let notice = coordinator.lastCameraCaptureNotice {
                        Button {
                            coordinator.cameraService.openLastCapture()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(Color.green)
                                Text(notice)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color.white)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Color.black.opacity(0.72), in: Capsule())
                        }
                        .buttonStyle(IslandButtonStyle())
                        .help("Open captured file in Preview / QuickTime")
                    }

                    Button {
                        coordinator.cameraService.openCapturesFolder()
                    } label: {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.88))
                            .frame(width: 24, height: 24)
                            .background(Color.black.opacity(0.55), in: Circle())
                    }
                    .buttonStyle(IslandButtonStyle())
                    .help("Open ~/Pictures/Notch Space")
                }
                .padding(.horizontal, 8)
                .padding(.top, 8)

                Spacer()

                // Bottom Control Bar: Mirror Flip • Photo Shutter • Video Record/Stop • Mic Audio Toggle
                HStack(spacing: 12) {
                    // Flip horizontal preview
                    Button {
                        isMirroredPreview.toggle()
                    } label: {
                        Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(isMirroredPreview ? Color.white : Color.white.opacity(0.55))
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.14), in: Circle())
                    }
                    .buttonStyle(IslandButtonStyle())
                    .help("Flip Mirror Preview")

                    // Photo Shutter Button
                    Button {
                        triggerShutterFlash()
                        coordinator.cameraService.capturePhoto()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "camera.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("Photo")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white, in: Capsule())
                    }
                    .buttonStyle(IslandButtonStyle())
                    .help("Take Photo (saves to ~/Pictures/Notch Space & File Shelf)")

                    // Video Record / Stop Button
                    Button {
                        coordinator.cameraService.toggleRecording()
                    } label: {
                        HStack(spacing: 6) {
                            ZStack {
                                Circle()
                                    .strokeBorder(Color.white, lineWidth: 1.6)
                                    .frame(width: 15, height: 15)
                                if coordinator.isRecordingVideo {
                                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                                        .fill(Color.red)
                                        .frame(width: 7, height: 7)
                                } else {
                                    Circle()
                                        .fill(Color.red)
                                        .frame(width: 10, height: 10)
                                }
                            }
                            Text(coordinator.isRecordingVideo ? "Stop" : "Record")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.white)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            coordinator.isRecordingVideo ? Color.red.opacity(0.85) : Color.white.opacity(0.16),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(IslandButtonStyle())
                    .help(coordinator.isRecordingVideo ? "Stop Video Recording" : "Record Video")

                    // Microphone Audio Toggle for Video Recording
                    Button {
                        coordinator.toggleCameraRecordWithAudio()
                    } label: {
                        Image(systemName: coordinator.cameraRecordWithAudio ? "mic.fill" : "mic.slash.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(coordinator.cameraRecordWithAudio ? Color.white : Color.red.opacity(0.85))
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.14), in: Circle())
                    }
                    .buttonStyle(IslandButtonStyle())
                    .disabled(coordinator.isRecordingVideo)
                    .opacity(coordinator.isRecordingVideo ? 0.5 : 1.0)
                    .help(coordinator.cameraRecordWithAudio ? "Recording Audio: ON" : "Recording Audio: OFF")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.62), in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
                )
                .padding(.bottom, 8)
            }
        }
    }

    private func triggerShutterFlash() {
        shutterFlashOpacity = 0.75
        withAnimation(.easeOut(duration: 0.28)) {
            shutterFlashOpacity = 0.0
        }
    }
}

private struct CameraPreviewRepresentable: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> PreviewNSView {
        let view = PreviewNSView()
        view.attach(session: session)
        return view
    }

    func updateNSView(_ nsView: PreviewNSView, context: Context) {
        nsView.attach(session: session)
    }

    static func dismantleNSView(_ nsView: PreviewNSView, coordinator: ()) {
        nsView.detach()
    }

    final class PreviewNSView: NSView {
        private var previewLayer: AVCaptureVideoPreviewLayer?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.backgroundColor = NSColor.black.cgColor
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func attach(session: AVCaptureSession) {
            if previewLayer?.session === session {
                updateLayerFrame()
                return
            }
            detach()

            let avLayer = AVCaptureVideoPreviewLayer(session: session)
            avLayer.videoGravity = .resizeAspectFill
            avLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            layer?.addSublayer(avLayer)
            previewLayer = avLayer
            updateLayerFrame()
        }

        func detach() {
            previewLayer?.session = nil
            previewLayer?.removeFromSuperlayer()
            previewLayer = nil
        }

        override func layout() {
            super.layout()
            updateLayerFrame()
        }

        private func updateLayerFrame() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            previewLayer?.frame = bounds
            CATransaction.commit()
        }
    }
}
