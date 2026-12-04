import DynamicNotiCore
import Foundation

/// Event-driven kernel `DispatchSource` watcher for `~/Downloads`.
/// Surfaces active browser downloads (`.crdownload`, `.download`, `.part`) in the notch wings
/// and automatically routes completed downloads into File Shelf with a quick notification banner.
@MainActor
public final class DownloadsWatcherService {
    public var onActiveDownloadChanged: (((fileName: String, bytesDownloaded: UInt64)?) -> Void)?
    public var onDownloadCompleted: ((URL) -> Void)?

    private var directoryDescriptor: Int32 = -1
    private var dispatchSource: (any DispatchSourceFileSystemObject)?
    private var downloadsDirURL: URL?
    private var knownCompletedNames: Set<String> = []
    private var activeTempTrackTask: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?

    public init() {}

    public func start() {
        stop()
        guard let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            return
        }
        downloadsDirURL = dir
        knownCompletedNames = snapshotNonTempNames(in: dir)

        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        directoryDescriptor = fd

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend],
            queue: DispatchQueue.global(qos: .utility)
        )

        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleInspect()
            }
        }
        source.setCancelHandler {
            close(fd)
        }

        dispatchSource = source
        source.resume()
    }

    public func stop() {
        debounceTask?.cancel()
        debounceTask = nil
        activeTempTrackTask?.cancel()
        activeTempTrackTask = nil
        if let source = dispatchSource {
            source.cancel()
            dispatchSource = nil
        } else if directoryDescriptor >= 0 {
            close(directoryDescriptor)
        }
        directoryDescriptor = -1
        downloadsDirURL = nil
        onActiveDownloadChanged?(nil)
    }

    private func scheduleInspect() {
        debounceTask?.cancel()
        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let self else { return }
            self.inspectDownloadsDirectory()
        }
    }

    private func inspectDownloadsDirectory() {
        guard let dir = downloadsDirURL else { return }
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        // 1. Check active in-progress browser downloads
        let activeTemps = urls.filter { DownloadFileClassifier.isActiveTempDownload(fileName: $0.lastPathComponent) }
        if let newestTemp = activeTemps.max(by: {
            let d0 = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let d1 = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return d0 < d1
        }) {
            let size = UInt64((try? newestTemp.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let display = DownloadFileClassifier.cleanDisplayName(fromTempName: newestTemp.lastPathComponent)
            onActiveDownloadChanged?((fileName: display, bytesDownloaded: size))
            ensureActiveTempTrackerRunning()
        } else {
            activeTempTrackTask?.cancel()
            activeTempTrackTask = nil
            onActiveDownloadChanged?(nil)
        }

        // 2. Check newly completed files
        let completedURLs = urls.filter { !DownloadFileClassifier.isActiveTempDownload(fileName: $0.lastPathComponent) }
        let currentCompletedNames = Set(completedURLs.map(\.lastPathComponent))
        let newlyAdded = completedURLs.filter { !knownCompletedNames.contains($0.lastPathComponent) }
        knownCompletedNames = currentCompletedNames

        let now = Date()
        for url in newlyAdded {
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey])
            guard vals?.isRegularFile == true, (vals?.fileSize ?? 0) > 0 else { continue }
            if let mod = vals?.contentModificationDate, now.timeIntervalSince(mod) > 30 {
                continue
            }
            onDownloadCompleted?(url)
        }
    }

    private func ensureActiveTempTrackerRunning() {
        guard activeTempTrackTask == nil else { return }
        activeTempTrackTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self else { break }
                self.inspectDownloadsDirectory()
                if self.activeTempTrackTask == nil {
                    break
                }
            }
        }
    }

    private func snapshotNonTempNames(in dir: URL) -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return Set(names.filter { !DownloadFileClassifier.isActiveTempDownload(fileName: $0) })
    }
}
