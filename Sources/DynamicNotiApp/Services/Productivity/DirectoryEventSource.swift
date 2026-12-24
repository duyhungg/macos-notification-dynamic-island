import Foundation

/// Creates kernel directory watchers whose handlers run on a background queue.
///
/// Must stay outside any `@MainActor` type: a handler closure written inside one inherits its isolation,
/// and Swift 6 then traps (SIGTRAP) as soon as Dispatch calls it off the main thread.
enum DirectoryEventSource {
    /// Returns a running watcher, or `nil` if the directory cannot be opened. Cancelling it closes the descriptor.
    static func start(
        watching directory: URL,
        eventMask: DispatchSource.FileSystemEvent,
        onEvent: @escaping @Sendable () -> Void
    ) -> (any DispatchSourceFileSystemObject)? {
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { return nil }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: eventMask,
            queue: DispatchQueue.global(qos: .utility)
        )
        source.setEventHandler { onEvent() }
        source.setCancelHandler { close(fd) }
        source.resume()
        return source
    }
}
