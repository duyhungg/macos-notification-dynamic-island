import AppKit
import Foundation

/// Instant macOS screen capture service (Region/Area or Full Screen) using `/usr/sbin/screencapture`.
/// Automatically copies the captured PNG image to `NSPasteboard.general` so the user can press `⌘V`
/// immediately in any app, and also saves a copy to `~/Pictures/Notch Space` for the File Shelf.
@MainActor
public final class QuickScreenshotService {
    public enum CaptureMode: Sendable {
        case area
        case fullScreen

        public var label: String {
            switch self {
            case .area: return "Area Screenshot"
            case .fullScreen: return "Full Screen"
            }
        }
    }

    public var onCaptureCompleted: ((URL, CaptureMode) -> Void)?
    public var onCaptureFailed: ((String) -> Void)?
    public private(set) var isCapturing = false

    public init() {}

    public func capture(_ mode: CaptureMode, beforeCapture: @escaping () -> Void) {
        guard !isCapturing else { return }
        isCapturing = true
        beforeCapture()

        Task { @MainActor [weak self] in
            // Give the expanded notch 160ms to collapse cleanly out of the captured frame
            try? await Task.sleep(nanoseconds: 160_000_000)
            guard let self else { return }

            let outputURL = Self.makeOutputURL(mode: mode)
            let result = await Task.detached(priority: .userInitiated) {
                Self.runScreenCapture(mode: mode, outputURL: outputURL)
            }.value

            self.isCapturing = false

            switch result {
            case .captured(let url, let pngData):
                let copied = Self.copyImageToClipboard(pngData: pngData)
                if copied {
                    self.onCaptureCompleted?(url, mode)
                } else {
                    self.onCaptureFailed?("Captured image could not be copied to clipboard.")
                }
            case .cancelled:
                break
            case .failed(let message):
                self.onCaptureFailed?(message)
            }
        }
    }

    // MARK: - Private Helpers

    private enum CaptureResult: Sendable {
        case captured(URL, Data)
        case cancelled
        case failed(String)
    }

    private nonisolated static func makeOutputURL(mode: CaptureMode) -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Pictures", isDirectory: true)
        let dir = base.appendingPathComponent("Notch Space", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let stamp = formatter.string(from: Date())
        let tag = mode == .area ? "Area" : "Full"
        return dir.appendingPathComponent("NotchSpace_\(tag)_\(stamp).png")
    }

    private nonisolated static func runScreenCapture(mode: CaptureMode, outputURL: URL) -> CaptureResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        switch mode {
        case .area:
            // -i: interactive selection (Esc cancels, Space snaps to window), -t png: lossless PNG
            process.arguments = ["-i", "-t", "png", outputURL.path]
        case .fullScreen:
            process.arguments = ["-t", "png", outputURL.path]
        }

        let errPipe = Pipe()
        process.standardError = errPipe
        process.standardOutput = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return .failed("Failed to launch screencapture: \(error.localizedDescription)")
        }

        let fm = FileManager.default
        guard fm.fileExists(atPath: outputURL.path) else {
            // User pressed Escape to cancel interactive selection
            return .cancelled
        }

        guard let data = try? Data(contentsOf: outputURL), !data.isEmpty else {
            try? fm.removeItem(at: outputURL)
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failed(errText?.isEmpty == false ? errText! : "Screen capture returned empty image.")
        }

        return .captured(outputURL, data)
    }

    private static func copyImageToClipboard(pngData: Data) -> Bool {
        let pb = NSPasteboard.general
        pb.clearContents()
        var wrote = pb.setData(pngData, forType: .png)
        if let image = NSImage(data: pngData), let tiff = image.tiffRepresentation {
            wrote = pb.setData(tiff, forType: .tiff) || wrote
        }
        return wrote
    }
}
