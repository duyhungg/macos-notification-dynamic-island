import AppKit
import DynamicNotiCore
import Foundation

/// Event-driven Now Playing engine supporting:
/// 1. Apple Music & Spotify via DistributedNotificationCenter + AppleScript (zero idle polling)
/// 2. YouTube & YouTube Music in browsers (Chrome, Safari, Arc, Brave, Edge, Vivaldi, Opera)
///    triggered by CoreAudio output-active events + browser Automation
/// 3. Universal hardware media-key dispatch fallback for all other apps.
@MainActor
public final class MediaService {
    public var onTrackChanged: ((MediaTrack?) -> Void)?
    public var onControlPermissionNeeded: ((String) -> Void)?
    public var onControlSucceeded: (() -> Void)?
    public private(set) var currentTrack: MediaTrack?

    private var musicObserver: NSObjectProtocol?
    private var spotifyObserver: NSObjectProtocol?
    private var appActivateObserver: NSObjectProtocol?
    private var artworkFetchTask: Task<Void, Never>?
    private var browserWatchTask: Task<Void, Never>?
    private var lastArtworkKey: String = ""

    private var activeBrowserSnapshot: BrowserYouTubeSnapshot?
    private var isAudioOutputActive: Bool = false
    private var youtubeArtworkCache: [String: (Data?, IslandColor)] = [:]
    private var browserProbeInFlight = false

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

        appActivateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleFrontmostAppChanged()
            }
        }

        // One-time initial snapshot for Apple Music, Spotify, or open YouTube tabs
        Task {
            let foundNative = await probeRunningPlayersOnce()
            if !foundNative {
                await probeBrowsersNow()
            }
            updateBrowserWatchLoop()
        }
    }

    public func stop() {
        let dnc = DistributedNotificationCenter.default()
        if let obs = musicObserver { dnc.removeObserver(obs); musicObserver = nil }
        if let obs = spotifyObserver { dnc.removeObserver(obs); spotifyObserver = nil }
        if let obs = appActivateObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            appActivateObserver = nil
        }
        artworkFetchTask?.cancel()
        browserWatchTask?.cancel()
        browserWatchTask = nil
    }

    /// Driven by CoreAudio kAudioDevicePropertyDeviceIsRunningSomewhere on the default output device.
    public func setAudioOutputActive(_ active: Bool) {
        let changed = active != isAudioOutputActive
        isAudioOutputActive = active

        if active {
            if !isNativePlayerActivelyPlaying {
                Task {
                    await probeBrowsersNow()
                    updateBrowserWatchLoop()
                }
            }
        } else if changed {
            // Immediately reflect pause state for browser tracks without JS access
            if let snap = activeBrowserSnapshot, !snap.hasJavaScriptAccess, var track = currentTrack,
               (track.source == .youtube || track.source == .youtubeMusic) {
                track.isPlaying = false
                track.updatedAt = Date()
                currentTrack = track
                onTrackChanged?(track)
            }
            Task {
                await probeBrowsersNow()
                updateBrowserWatchLoop()
            }
        }
    }

    // MARK: - Playback Controls

    public func togglePlayPause() {
        let source = currentTrack?.source ?? .unknown
        switch source {
        case .appleMusic:
            runAppleScriptAsync("tell application \"Music\" to playpause")
            optimisticTogglePlaying()
            onControlSucceeded?()
        case .spotify:
            runAppleScriptAsync("tell application \"Spotify\" to playpause")
            optimisticTogglePlaying()
            onControlSucceeded?()
        case .youtube, .youtubeMusic:
            performBrowserOrSystemControl(
                browserAction: .togglePlayPause,
                mediaKey: .playPause,
                toggleOptimisticallyOnSuccess: true
            )
        case .system, .unknown:
            dispatchMediaKeyOrPrompt(.playPause, browserHint: "Browser")
        }
    }

    public func nextTrack() {
        let source = currentTrack?.source ?? .unknown
        switch source {
        case .appleMusic:
            runAppleScriptAsync("tell application \"Music\" to next track")
            onControlSucceeded?()
        case .spotify:
            runAppleScriptAsync("tell application \"Spotify\" to next track")
            onControlSucceeded?()
        case .youtube, .youtubeMusic:
            performBrowserOrSystemControl(
                browserAction: .nextTrack,
                mediaKey: .next,
                toggleOptimisticallyOnSuccess: false
            )
        case .system, .unknown:
            dispatchMediaKeyOrPrompt(.next, browserHint: "Browser")
        }
    }

    public func previousTrack() {
        let source = currentTrack?.source ?? .unknown
        switch source {
        case .appleMusic:
            runAppleScriptAsync("tell application \"Music\" to previous track")
            onControlSucceeded?()
        case .spotify:
            runAppleScriptAsync("tell application \"Spotify\" to previous track")
            onControlSucceeded?()
        case .youtube, .youtubeMusic:
            performBrowserOrSystemControl(
                browserAction: .previousTrack,
                mediaKey: .previous,
                toggleOptimisticallyOnSuccess: false
            )
        case .system, .unknown:
            dispatchMediaKeyOrPrompt(.previous, browserHint: "Browser")
        }
    }

    private func performBrowserOrSystemControl(
        browserAction: BrowserMediaAdapter.ControlAction,
        mediaKey: MediaKeyDispatcher.Key,
        toggleOptimisticallyOnSuccess: Bool
    ) {
        let browserHint = activeBrowserSnapshot?.browser.shortName ?? "Browser"
        if let snap = activeBrowserSnapshot {
            Task { @MainActor [weak self] in
                guard let self else { return }
                let handledByJS = await BrowserMediaAdapter.control(snapshot: snap, action: browserAction)
                if handledByJS {
                    if toggleOptimisticallyOnSuccess {
                        self.optimisticTogglePlaying()
                    }
                    self.onControlSucceeded?()
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    await self.probeBrowsersNow()
                    return
                }

                // Fallback to genuine IOKit HID media key (requires Accessibility permission)
                if MediaKeyDispatcher.send(mediaKey) {
                    if toggleOptimisticallyOnSuccess {
                        self.optimisticTogglePlaying()
                    }
                    self.onControlSucceeded?()
                    try? await Task.sleep(nanoseconds: 650_000_000)
                    await self.probeBrowsersNow()
                } else {
                    _ = MediaKeyDispatcher.requestAccessibilityAccess()
                    self.onControlPermissionNeeded?(browserHint)
                }
            }
        } else {
            dispatchMediaKeyOrPrompt(mediaKey, browserHint: browserHint)
        }
    }

    private func dispatchMediaKeyOrPrompt(_ key: MediaKeyDispatcher.Key, browserHint: String) {
        if MediaKeyDispatcher.send(key) {
            onControlSucceeded?()
        } else {
            _ = MediaKeyDispatcher.requestAccessibilityAccess()
            onControlPermissionNeeded?(browserHint)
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
        case .youtube, .youtubeMusic:
            if let snap = activeBrowserSnapshot {
                Task {
                    _ = await BrowserMediaAdapter.control(snapshot: snap, action: .seek(clamped))
                }
            }
        case .system, .unknown:
            break
        }
    }

    // MARK: - Browser YouTube Engine

    private var isNativePlayerActivelyPlaying: Bool {
        guard let track = currentTrack else { return false }
        return (track.source == .appleMusic || track.source == .spotify) && track.isPlaying
    }

    private func handleFrontmostAppChanged() {
        guard !isNativePlayerActivelyPlaying else { return }
        guard let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return }
        let isSupportedBrowser = SupportedBrowser.all.contains { $0.bundleID == frontBundle }
        if isSupportedBrowser || activeBrowserSnapshot != nil {
            Task {
                await probeBrowsersNow()
                updateBrowserWatchLoop()
            }
        }
    }

    private func updateBrowserWatchLoop() {
        let hasYouTubeTrack = currentTrack?.source == .youtube || currentTrack?.source == .youtubeMusic
        let shouldWatch = !isNativePlayerActivelyPlaying && (isAudioOutputActive || hasYouTubeTrack)

        if shouldWatch {
            guard browserWatchTask == nil else { return }
            browserWatchTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 2_400_000_000)
                    guard !Task.isCancelled, let self else { break }
                    if self.isNativePlayerActivelyPlaying {
                        break
                    }
                    await self.probeBrowsersNow()

                    let stillActive = self.isAudioOutputActive
                        || self.currentTrack?.source == .youtube
                        || self.currentTrack?.source == .youtubeMusic
                    if !stillActive {
                        break
                    }
                }
                self?.browserWatchTask = nil
            }
        } else {
            browserWatchTask?.cancel()
            browserWatchTask = nil
        }
    }

    private func probeBrowsersNow() async {
        guard !browserProbeInFlight, !isNativePlayerActivelyPlaying else { return }
        browserProbeInFlight = true
        defer { browserProbeInFlight = false }

        let runningBundles = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let audioActive = isAudioOutputActive

        let snapshot = await BrowserMediaAdapter.probeRunningBrowsers(
            runningBundleIDs: runningBundles,
            frontmostBundleID: frontBundle,
            isAudioOutputActive: audioActive
        )

        // Native player may have started while probing
        guard !isNativePlayerActivelyPlaying else { return }

        guard let snapshot else {
            activeBrowserSnapshot = nil
            if currentTrack?.source == .youtube || currentTrack?.source == .youtubeMusic {
                currentTrack = nil
                onTrackChanged?(nil)
            }
            return
        }

        // Only surface a paused YouTube tab if it was already active or audio is playing / JS confirmed playing
        let alreadyShowingYouTube = currentTrack?.source == .youtube || currentTrack?.source == .youtubeMusic
        if !snapshot.isPlaying && !alreadyShowingYouTube {
            activeBrowserSnapshot = snapshot
            return
        }

        activeBrowserSnapshot = snapshot
        let videoID = snapshot.parsed.videoID
        let cachedArt = youtubeArtworkCache[videoID]
        let defaultAccent: IslandColor = snapshot.parsed.source == .youtubeMusic
            ? IslandColor(red: 1.0, green: 0.22, blue: 0.32)
            : IslandColor(red: 1.0, green: 0.20, blue: 0.20)

        let newTrack = MediaTrack(
            title: snapshot.parsed.title,
            artist: snapshot.parsed.artist,
            album: snapshot.browser.shortName,
            duration: snapshot.duration,
            elapsed: snapshot.currentTime,
            isPlaying: snapshot.isPlaying,
            source: snapshot.parsed.source,
            artworkData: cachedArt?.0,
            accentColor: cachedArt?.1 ?? defaultAccent,
            updatedAt: Date()
        )

        let isSameTrack = currentTrack?.title == newTrack.title
            && currentTrack?.artist == newTrack.artist
            && currentTrack?.source == newTrack.source
            && currentTrack?.isPlaying == newTrack.isPlaying
            && abs((currentTrack?.duration ?? 0) - newTrack.duration) < 1.0
            && (currentTrack?.artworkData != nil) == (newTrack.artworkData != nil)

        if !isSameTrack || abs((currentTrack?.estimatedElapsed() ?? 0) - newTrack.elapsed) > 2.5 {
            currentTrack = newTrack
            onTrackChanged?(newTrack)
        }

        if cachedArt == nil {
            fetchYouTubeThumbnail(videoID: videoID, url: snapshot.parsed.thumbnailURL)
        }
    }

    private func fetchYouTubeThumbnail(videoID: String, url: URL) {
        let expectedKey = "yt|\(videoID)"
        guard expectedKey != lastArtworkKey else { return }
        lastArtworkKey = expectedKey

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

            guard !Task.isCancelled, let self, let (resized, accent) = fetched else { return }

            if self.youtubeArtworkCache.count >= 12, let firstKey = self.youtubeArtworkCache.keys.first {
                self.youtubeArtworkCache.removeValue(forKey: firstKey)
            }
            self.youtubeArtworkCache[videoID] = (resized, accent)

            guard self.activeBrowserSnapshot?.parsed.videoID == videoID,
                  var track = self.currentTrack,
                  (track.source == .youtube || track.source == .youtubeMusic) else {
                return
            }
            track.artworkData = resized
            track.accentColor = accent
            self.currentTrack = track
            self.onTrackChanged?(track)
        }
    }

    // MARK: - Apple Music & Spotify Handlers

    private func handleAppleMusicNotification(_ info: [String: String]) {
        let state = info["Player State"] ?? ""
        if state == "Stopped" {
            if currentTrack?.source == .appleMusic {
                currentTrack = nil
                onTrackChanged?(nil)
                updateBrowserWatchLoop()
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
        activeBrowserSnapshot = nil
        currentTrack = track
        onTrackChanged?(track)
        updateBrowserWatchLoop()

        refreshAppleMusicPositionAndArtwork(trackKey: "music|\(title)|\(artist)")
    }

    private func handleSpotifyNotification(_ info: [String: String]) {
        let state = info["Player State"] ?? ""
        if state == "Stopped" {
            if currentTrack?.source == .spotify {
                currentTrack = nil
                onTrackChanged?(nil)
                updateBrowserWatchLoop()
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
        activeBrowserSnapshot = nil
        currentTrack = track
        onTrackChanged?(track)
        updateBrowserWatchLoop()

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

    // MARK: - Initial Probe & Native Artwork Fetching

    @discardableResult
    private func probeRunningPlayersOnce() async -> Bool {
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
                    return isPlaying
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
                    return isPlaying
                }
            }
        }

        return false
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
}
