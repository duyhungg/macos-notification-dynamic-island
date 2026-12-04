import Foundation

/// Event-driven kernel kqueue (`DispatchSource`) watcher for macOS screenshots and screen recordings.
/// Consumes 0% CPU when idle and automatically surfaces newly captured files in DynamicNoti.
@MainActor
public final class ScreenshotWatcherService {
    public var onCaptureDetected: ((URL, Bool) -> Void)?

    private var directoryDescriptor: Int32 = -1
    private var dispatchSource: (any DispatchSourceFileSystemObject)?
    private var watchedDirectoryURL: URL?
    private var knownFileNames: Set<String> = []
    private var pendingDebounceTask: Task<Void, Never>?

    public init() {}

    public func start() {
        stop()

        let dirURL = Self.resolveScreenshotDirectory()
        watchedDirectoryURL = dirURL
        knownFileNames = Self.snapshotFileNames(in: dirURL)

        let fd = open(dirURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        directoryDescriptor = fd

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .extend],
            queue: DispatchQueue.global(qos: .utility)
        )

        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleDirectoryScan()
            }
        }

        source.setCancelHandler {
            close(fd)
        }

        dispatchSource = source
        source.resume()
    }

    public func stop() {
        pendingDebounceTask?.cancel()
        pendingDebounceTask = nil
        if let source = dispatchSource {
            source.cancel()
            dispatchSource = nil
        } else if directoryDescriptor >= 0 {
            close(directoryDescriptor)
        }
        directoryDescriptor = -1
        watchedDirectoryURL = nil
    }

    private func scheduleDirectoryScan() {
        pendingDebounceTask?.cancel()
        pendingDebounceTask = Task { @MainActor [weak self] in
            // Wait briefly for macOS screencapture to finish writing & renaming from temp dotfile
            try? await Task.sleep(nanoseconds: 420_000_000)
            guard !Task.isCancelled, let self else { return }
            self.scanForNewCaptures()
        }
    }

    private func scanForNewCaptures() {
        guard let dirURL = watchedDirectoryURL else { return }
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.creationDateKey, .fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        let currentNames = Set(contents.map(\.lastPathComponent))
        let added = contents.filter { !knownFileNames.contains($0.lastPathComponent) }
        knownFileNames = currentNames

        let now = Date()
        for fileURL in added.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = fileURL.lastPathComponent
            let ext = fileURL.pathExtension.lowercased()
            guard let isVideo = Self.classifyCapture(fileName: name, ext: ext) else {
                continue
            }

            let values = try? fileURL.resourceValues(forKeys: [.creationDateKey, .fileSizeKey, .isRegularFileKey])
            guard values?.isRegularFile == true, (values?.fileSize ?? 0) > 0 else {
                continue
            }
            if let created = values?.creationDate, now.timeIntervalSince(created) > 15 {
                continue
            }

            onCaptureDetected?(fileURL, isVideo)
        }
    }

    private static func classifyCapture(fileName: String, ext: String) -> Bool? {
        let lower = fileName.lowercased()
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff"]
        let videoExts: Set<String> = ["mov", "mp4"]

        let isScreenShotName = lower.hasPrefix("screenshot")
            || lower.hasPrefix("ảnh màn hình")
            || lower.hasPrefix("screen shot")
            || lower.hasPrefix("cleanshot")
        let isScreenRecName = lower.hasPrefix("screen recording")
            || lower.hasPrefix("ghi màn hình")

        if isScreenRecName && videoExts.contains(ext) {
            return true
        }
        if isScreenShotName && imageExts.contains(ext) {
            return false
        }
        return nil
    }

    private static func snapshotFileNames(in dirURL: URL) -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dirURL.path)) ?? []
        return Set(names)
    }

    public static func resolveScreenshotDirectory() -> URL {
        if let custom = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"),
           !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let expanded = NSString(string: custom).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded, isDirectory: true)
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Desktop", isDirectory: true)
    }
}
