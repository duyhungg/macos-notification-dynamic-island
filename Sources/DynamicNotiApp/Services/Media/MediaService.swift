import AppKit
import DynamicNotiCore
import Foundation

/// Event-driven Now Playing engine supporting Apple Music and Spotify via
/// DistributedNotificationCenter + AppleScript (avoiding macOS 15.4+ private MediaRemote lockouts),
/// plus universal hardware media-key dispatch fallback for browsers (YouTube, Chrome, Safari, Arc).
@MainActor
public final class MediaService {
    public var onTrackChanged: ((MediaTrack?) -> Void)?
    public private(set) var currentTrack: MediaTrack?

    private var musicObserver: NSObjectProtocol?
    private var spotifyObserver: NSObjectProtocol?
    private var artworkFetchTask: Task<Void, Never>?
    private var lastArtworkKey: String = ""

    public init() {}

    public func start() {
        stop()

        let dnc = DistributedNotificationCenter.default()

        musicObserver = dnc.addObserver(
            forName: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let info = Self.extractSendableDictionary(notification.userInfo)
            Task { @MainActor in
                self?.handleAppleMusicNotification(info)
            }
        }

        spotifyObserver = dnc.addObserver(
            forName: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let info = Self.extractSendableDictionary(notification.userInfo)
            Task { @MainActor in
                self?.handleSpotifyNotification(info)
            }
        }

        // One-time initial snapshot if Music or Spotify is already running
        Task {
            await probeRunningPlayersOnce()
        }
    }

    public func stop() {
        let dnc = DistributedNotificationCenter.default()
        if let obs = musicObserver { dnc.removeObserver(obs); musicObserver = nil }
        if let obs = spotifyObserver { dnc.removeObserver(obs); spotifyObserver = nil }
        artworkFetchTask?.cancel()
    }

    // MARK: - Playback Controls

    public func togglePlayPause() {
        let source = currentTrack?.source ?? .unknown
        switch source {
        case .appleMusic:
            runAppleScriptAsync("tell application \"Music\" to playpause")
            optimisticTogglePlaying()
        case .spotify:
            runAppleScriptAsync("tell application \"Spotify\" to playpause")
            optimisticTogglePlaying()
        case .system, .unknown:
            Self.sendSystemMediaKey(keyType: 16) // NX_KEYTYPE_PLAY
        }
    }

    public func nextTrack() {
        let source = currentTrack?.source ?? .unknown
        switch source {
        case .appleMusic:
            runAppleScriptAsync("tell application \"Music\" to next track")
        case .spotify:
            runAppleScriptAsync("tell application \"Spotify\" to next track")
        case .system, .unknown:
            Self.sendSystemMediaKey(keyType: 17) // NX_KEYTYPE_NEXT
        }
    }

    public func previousTrack() {
        let source = currentTrack?.source ?? .unknown
        switch source {
        case .appleMusic:
            runAppleScriptAsync("tell application \"Music\" to previous track")
        case .spotify:
            runAppleScriptAsync("tell application \"Spotify\" to previous track")
        case .system, .unknown:
            Self.sendSystemMediaKey(keyType: 18) // NX_KEYTYPE_PREVIOUS
        }
    }

    public func seek(to seconds: TimeInterval) {
        guard var track = currentTrack else { return }
        let clamped = min(max(0, seconds), max(0, track.duration))
        track.elapsed = clamped
        track.updatedAt = Date()
        currentTrack = track
        onTrackChanged?(track)

        let secFormatted = String(format: "%.2f", clamped)
        switch track.source {
        case .appleMusic:
            runAppleScriptAsync("tell application \"Music\" to set player position to \(secFormatted)")
        case .spotify:
            runAppleScriptAsync("tell application \"Spotify\" to set player position to \(secFormatted)")
        case .system, .unknown:
            break
        }
    }

    // MARK: - Notification Handlers

    private func handleAppleMusicNotification(_ info: [String: String]) {
        let state = info["Player State"] ?? ""
        if state == "Stopped" {
            if currentTrack?.source == .appleMusic {
                currentTrack = nil
                onTrackChanged?(nil)
            }
            return
        }

        let title = info["Name"] ?? "Unknown Track"
        let artist = info["Artist"] ?? "Apple Music"
        let album = info["Album"] ?? ""
        let totalMs = Double(info["Total Time"] ?? "0") ?? 0
        let duration = totalMs > 1000 ? totalMs / 1000.0 : totalMs
        let isPlaying = state == "Playing"

        let existingArtwork = (currentTrack?.title == title && currentTrack?.artist == artist) ? currentTrack?.artworkData : nil
        let existingAccent = (currentTrack?.title == title && currentTrack?.artist == artist) ? (currentTrack?.accentColor ?? .accentRed) : .accentRed

        let track = MediaTrack(
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            elapsed: 0,
            isPlaying: isPlaying,
            source: .appleMusic,
            artworkData: existingArtwork,
            accentColor: existingAccent,
            updatedAt: Date()
        )
        currentTrack = track
        onTrackChanged?(track)

        refreshAppleMusicPositionAndArtwork(trackKey: "music|\(title)|\(artist)")
    }

    private func handleSpotifyNotification(_ info: [String: String]) {
        let state = info["Player State"] ?? ""
        if state == "Stopped" {
            if currentTrack?.source == .spotify {
                currentTrack = nil
                onTrackChanged?(nil)
            }
            return
        }

        let title = info["Name"] ?? "Unknown Track"
        let artist = info["Artist"] ?? "Spotify"
        let album = info["Album"] ?? ""
        let duration = (Double(info["Duration"] ?? "0") ?? 0) / 1000.0
        let position = Double(info["Playback Position"] ?? "0") ?? 0
        let isPlaying = state == "Playing"

        let existingArtwork = (currentTrack?.title == title && currentTrack?.artist == artist) ? currentTrack?.artworkData : nil
        let existingAccent = (currentTrack?.title == title && currentTrack?.artist == artist) ? (currentTrack?.accentColor ?? .accentGreen) : .accentGreen

        let track = MediaTrack(
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            elapsed: position,
            isPlaying: isPlaying,
            source: .spotify,
            artworkData: existingArtwork,
            accentColor: existingAccent,
            updatedAt: Date()
        )
        currentTrack = track
        onTrackChanged?(track)

        refreshSpotifyArtwork(trackKey: "spotify|\(title)|\(artist)")
    }

    private func optimisticTogglePlaying() {
        guard var track = currentTrack else { return }
        let now = Date()
        track.elapsed = track.estimatedElapsed(at: now)
        track.isPlaying.toggle()
        track.updatedAt = now
        currentTrack = track
        onTrackChanged?(track)
    }

    // MARK: - Initial Probe & Artwork Fetching

    private func probeRunningPlayersOnce() async {
        let runningBundles = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))

        if runningBundles.contains("com.spotify.client") {
            let script = """
            tell application "Spotify"
                if player state is playing or player state is paused then
                    set st to (player state as string)
                    set tName to name of current track
                    set tArtist to artist of current track
                    set tAlbum to album of current track
                    set tDur to (duration of current track) / 1000.0
                    set tPos to player position
                    set tArt to artwork url of current track
                    return st & "|||" & tName & "|||" & tArtist & "|||" & tAlbum & "|||" & tDur & "|||" & tPos & "|||" & tArt
                end if
            end tell
            """
            if let out = await Self.executeOsascript(script), !out.isEmpty {
                let parts = out.components(separatedBy: "|||")
                if parts.count >= 6 {
                    let isPlaying = parts[0].lowercased().contains("playing")
                    let track = MediaTrack(
                        title: parts[1],
                        artist: parts[2],
                        album: parts[3],
                        duration: Double(parts[4]) ?? 0,
                        elapsed: Double(parts[5]) ?? 0,
                        isPlaying: isPlaying,
                        source: .spotify,
                        accentColor: .accentGreen
                    )
                    currentTrack = track
                    onTrackChanged?(track)
                    if parts.count >= 7, let url = URL(string: parts[6]) {
                        fetchArtworkFromURL(url, expectedKey: "spotify|\(track.title)|\(track.artist)")
                    }
                    return
                }
            }
        }

        if runningBundles.contains("com.apple.Music") {
            let script = """
            tell application "Music"
                if player state is playing or player state is paused then
                    set st to (player state as string)
                    set tName to name of current track
                    set tArtist to artist of current track
                    set tAlbum to album of current track
                    set tDur to duration of current track
                    set tPos to player position
                    return st & "|||" & tName & "|||" & tArtist & "|||" & tAlbum & "|||" & tDur & "|||" & tPos
                end if
            end tell
            """
            if let out = await Self.executeOsascript(script), !out.isEmpty {
                let parts = out.components(separatedBy: "|||")
                if parts.count >= 6 {
                    let isPlaying = parts[0].lowercased().contains("playing")
                    let track = MediaTrack(
                        title: parts[1],
                        artist: parts[2],
                        album: parts[3],
                        duration: Double(parts[4]) ?? 0,
                        elapsed: Double(parts[5]) ?? 0,
                        isPlaying: isPlaying,
                        source: .appleMusic,
                        accentColor: .accentRed
                    )
                    currentTrack = track
                    onTrackChanged?(track)
                    refreshAppleMusicPositionAndArtwork(trackKey: "music|\(track.title)|\(track.artist)")
                }
            }
        }
    }

    private func refreshAppleMusicPositionAndArtwork(trackKey: String) {
        let shouldFetchArt = trackKey != lastArtworkKey
        artworkFetchTask?.cancel()
        artworkFetchTask = Task { [weak self] in
            let posOut = await Self.executeOsascript("tell application \"Music\" to return player position")
            if let pos = posOut.flatMap(Double.init) {
                await MainActor.run {
                    guard let self, var track = self.currentTrack, track.source == .appleMusic else { return }
                    track.elapsed = pos
                    track.updatedAt = Date()
                    self.currentTrack = track
                    self.onTrackChanged?(track)
                }
            }

            guard shouldFetchArt else { return }
            let tempPath = "/tmp/dynamicnoti_music_art.dat"
            let artScript = """
            tell application "Music"
                if (count of artworks of current track) > 0 then
                    set rawData to raw data of artwork 1 of current track
                    set outFile to open for access POSIX file "\(tempPath)" with write permission
                    set eof of outFile to 0
                    write rawData to outFile
                    close access outFile
                    return "OK"
                end if
            end tell
            """
            let res = await Self.executeOsascript(artScript)
            guard res == "OK", let rawData = try? Data(contentsOf: URL(fileURLWithPath: tempPath)) else { return }
            try? FileManager.default.removeItem(atPath: tempPath)

            let resized = DominantColorExtractor.downsampleArtwork(rawData)
            let accent = DominantColorExtractor.extractAccent(from: resized)
            await MainActor.run {
                guard let self, var track = self.currentTrack, track.source == .appleMusic else { return }
                self.lastArtworkKey = trackKey
                track.artworkData = resized
                track.accentColor = accent
                self.currentTrack = track
                self.onTrackChanged?(track)
            }
        }
    }

    private func refreshSpotifyArtwork(trackKey: String) {
        guard trackKey != lastArtworkKey else { return }
        artworkFetchTask?.cancel()
        artworkFetchTask = Task { [weak self] in
            guard let urlStr = await Self.executeOsascript("tell application \"Spotify\" to return artwork url of current track"),
                  let url = URL(string: urlStr.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                return
            }
            await MainActor.run {
                self?.fetchArtworkFromURL(url, expectedKey: trackKey)
            }
        }
    }

    private func fetchArtworkFromURL(_ url: URL, expectedKey: String) {
        artworkFetchTask?.cancel()
        artworkFetchTask = Task { @MainActor [weak self] in
            let fetched: (Data?, IslandColor)? = await Task.detached(priority: .utility) {
                guard let (data, _) = try? await URLSession.shared.data(from: url) else {
                    return nil
                }
                let resized = DominantColorExtractor.downsampleArtwork(data)
                let accent = DominantColorExtractor.extractAccent(from: resized)
                return (resized, accent)
            }.value

            guard !Task.isCancelled,
                  let self,
                  let (resized, accent) = fetched,
                  var track = self.currentTrack else {
                return
            }
            self.lastArtworkKey = expectedKey
            track.artworkData = resized
            track.accentColor = accent
            self.currentTrack = track
            self.onTrackChanged?(track)
        }
    }

    // MARK: - Helpers

    private func runAppleScriptAsync(_ source: String) {
        Task.detached(priority: .userInitiated) {
            _ = await Self.executeOsascript(source)
        }
    }

    private nonisolated static func executeOsascript(_ script: String) async -> String? {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()
            process.terminationHandler = { _ in
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let out = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: out)
            }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: nil)
            }
        }
    }

    private nonisolated static func extractSendableDictionary(_ userInfo: [AnyHashable: Any]?) -> [String: String] {
        guard let userInfo else { return [:] }
        var result: [String: String] = [:]
        for (k, v) in userInfo {
            let key = String(describing: k)
            result[key] = String(describing: v)
        }
        return result
    }

    /// Universal macOS hardware media key dispatch (works with Chrome, Safari, YouTube, VLC, etc.).
    private static func sendSystemMediaKey(keyType: Int32) {
        func post(down: Bool) {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = Int((keyType << 16) | (down ? 0xA00 : 0xB00))
            guard let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            ) else { return }
            event.cgEvent?.post(tap: .cghidEventTap)
        }
        post(down: true)
        post(down: false)
    }
}
