import AppKit
import DynamicNotiCore
import Foundation

public struct BrowserYouTubeSnapshot: Sendable, Equatable {
    public let browser: SupportedBrowser
    public let windowIndex: Int
    public let tabIndex: Int
    public let parsed: ParsedYouTubeTab
    public let isPlaying: Bool
    public let currentTime: TimeInterval
    public let duration: TimeInterval
    public let hasJavaScriptAccess: Bool
}

public struct SupportedBrowser: Sendable, Equatable {
    public enum Engine: Sendable, Equatable {
        case chromium
        case safari
    }

    public let bundleID: String
    public let appName: String
    public let shortName: String
    public let engine: Engine

    public static let all: [SupportedBrowser] = [
        SupportedBrowser(bundleID: "com.google.Chrome", appName: "Google Chrome", shortName: "Chrome", engine: .chromium),
        SupportedBrowser(bundleID: "com.apple.Safari", appName: "Safari", shortName: "Safari", engine: .safari),
        SupportedBrowser(bundleID: "company.thebrowser.Browser", appName: "Arc", shortName: "Arc", engine: .chromium),
        SupportedBrowser(bundleID: "com.brave.Browser", appName: "Brave Browser", shortName: "Brave", engine: .chromium),
        SupportedBrowser(bundleID: "com.microsoft.edgemac", appName: "Microsoft Edge", shortName: "Edge", engine: .chromium),
        SupportedBrowser(bundleID: "com.vivaldi.Vivaldi", appName: "Vivaldi", shortName: "Vivaldi", engine: .chromium),
        SupportedBrowser(bundleID: "com.operasoftware.Opera", appName: "Opera", shortName: "Opera", engine: .chromium)
    ]
}

/// Native multi-browser YouTube & YouTube Music detector using macOS Automation.
/// Works out of the box with tab title + URL + HD YouTube thumbnail + CoreAudio playback state,
/// and automatically upgrades to exact playback position, duration, scrubbing, and channel name
/// if the user has enabled "Allow JavaScript from Apple Events" in their browser.
public enum BrowserMediaAdapter {
    private static let fieldSep = "||DN||"

    private static let jsMetadataSnippet: String = """
    (function(){
      var v=document.querySelector('video');
      var ms=(navigator.mediaSession&&navigator.mediaSession.metadata)?navigator.mediaSession.metadata:null;
      var playing=v?(!v.paused&&!v.ended&&v.readyState>2):false;
      var ct=(v&&isFinite(v.currentTime))?v.currentTime:0;
      var dur=(v&&isFinite(v.duration))?v.duration:0;
      var artist=(ms&&ms.artist)?ms.artist:'';
      if(!artist){
        var ch=document.querySelector('ytd-channel-name a, #owner #channel-name a, .subtitle.ytmusic-player-bar a');
        if(ch&&ch.textContent) artist=ch.textContent.trim();
      }
      var title=(ms&&ms.title)?ms.title:'';
      return (playing?'1':'0')+'::'+ct+'::'+dur+'::'+artist+'::'+title;
    })();
    """

    /// Probes currently running browsers (frontmost browser prioritized) for a YouTube / YouTube Music tab.
    public static func probeRunningBrowsers(
        runningBundleIDs: Set<String>,
        frontmostBundleID: String?,
        isAudioOutputActive: Bool
    ) async -> BrowserYouTubeSnapshot? {
        var candidates = SupportedBrowser.all.filter { runningBundleIDs.contains($0.bundleID) }
        guard !candidates.isEmpty else { return nil }

        // Prioritize the frontmost browser if user is actively in it
        if let frontID = frontmostBundleID,
           let idx = candidates.firstIndex(where: { $0.bundleID == frontID }),
           idx != 0 {
            let front = candidates.remove(at: idx)
            candidates.insert(front, at: 0)
        }

        var fallbackPausedMatch: BrowserYouTubeSnapshot?

        for browser in candidates {
            if let snap = await probe(browser: browser, isAudioOutputActive: isAudioOutputActive) {
                if snap.isPlaying {
                    return snap
                }
                if fallbackPausedMatch == nil {
                    fallbackPausedMatch = snap
                }
            }
        }

        return fallbackPausedMatch
    }

    /// Sends a JavaScript control command directly to the matching YouTube / YouTube Music tab
    /// (matched dynamically by videoID so shifting tabs never breaks control).
    /// Returns `true` if JS execution succeeded, `false` if browser has JS from Apple Events disabled.
    public static func control(
        snapshot: BrowserYouTubeSnapshot,
        action: ControlAction
    ) async -> Bool {
        let js: String
        switch action {
        case .togglePlayPause:
            js = """
            (function(){
              var btn=document.querySelector('#play-pause-button, .ytp-play-button');
              if(btn && btn.offsetParent !== null){ btn.click(); return '1'; }
              var v=document.querySelector('video');
              if(!v) return '0';
              if(v.paused){ var p=v.play(); if(p&&p.catch)p.catch(function(){}); } else { v.pause(); }
              return '1';
            })();
            """
        case .nextTrack:
            js = """
            (function(){
              var btn=document.querySelector('.next-button, .ytp-next-button');
              if(btn && btn.offsetParent !== null){ btn.click(); return '1'; }
              var a=document.querySelector('a.ytp-next-button');
              if(a && a.href){ window.location.href=a.href; return '1'; }
              return '0';
            })();
            """
        case .previousTrack:
            js = """
            (function(){
              var v=document.querySelector('video');
              var ytMusicPrev=document.querySelector('.previous-button');
              if(ytMusicPrev && ytMusicPrev.offsetParent !== null){ ytMusicPrev.click(); return '1'; }
              if(v && v.currentTime > 4){ v.currentTime = 0; return '1'; }
              var ytPrev=document.querySelector('.ytp-prev-button');
              if(ytPrev && ytPrev.offsetParent !== null && ytPrev.getAttribute('href')){ ytPrev.click(); return '1'; }
              if(window.history.length > 1){ window.history.back(); return '1'; }
              if(v){ v.currentTime = 0; return '1'; }
              return '0';
            })();
            """
        case .seek(let seconds):
            let clamped = String(format: "%.2f", max(0, seconds))
            js = "(function(){var v=document.querySelector('video');if(!v)return '0';v.currentTime=\(clamped);return '1';})();"
        }

        let escapedJS = escapeForAppleScriptString(js)
        let videoID = escapeForAppleScriptString(snapshot.parsed.videoID)
        let script: String
        switch snapshot.browser.engine {
        case .chromium:
            script = """
            tell application "\(snapshot.browser.appName)"
                if (count of windows) = 0 then return "0"
                set maxWins to count of windows
                if maxWins > 4 then set maxWins to 4
                -- Pass 1: exact videoID match
                repeat with wIdx from 1 to maxWins
                    set tabCount to count of tabs of window wIdx
                    repeat with tIdx from 1 to tabCount
                        set tURL to URL of tab tIdx of window wIdx
                        if tURL contains "\(videoID)" then
                            try
                                return (execute tab tIdx of window wIdx javascript "\(escapedJS)") as string
                            on error
                                return "NOJS"
                            end try
                        end if
                    end repeat
                end repeat
                -- Pass 2: any open YouTube watch/music tab
                repeat with wIdx from 1 to maxWins
                    set tabCount to count of tabs of window wIdx
                    repeat with tIdx from 1 to tabCount
                        set tURL to URL of tab tIdx of window wIdx
                        if tURL contains "youtube.com/watch" or tURL contains "music.youtube.com/watch" or tURL contains "youtube.com/shorts/" or tURL contains "youtube.com/live/" then
                            try
                                return (execute tab tIdx of window wIdx javascript "\(escapedJS)") as string
                            on error
                                return "NOJS"
                            end try
                        end if
                    end repeat
                end repeat
                return "0"
            end tell
            """
        case .safari:
            script = """
            tell application "Safari"
                if (count of windows) = 0 then return "0"
                set maxWins to count of windows
                if maxWins > 4 then set maxWins to 4
                repeat with wIdx from 1 to maxWins
                    set tabCount to count of tabs of window wIdx
                    repeat with tIdx from 1 to tabCount
                        set tURL to URL of tab tIdx of window wIdx
                        if tURL contains "\(videoID)" or tURL contains "youtube.com/watch" or tURL contains "music.youtube.com/watch" then
                            try
                                return (do JavaScript "\(escapedJS)" in tab tIdx of window wIdx) as string
                            on error
                                return "NOJS"
                            end try
                        end if
                    end repeat
                end repeat
                return "0"
            end tell
            """
        }

        let output = await runOsascript(script)
        return output == "1"
    }

    public enum ControlAction: Sendable {
        case togglePlayPause
        case nextTrack
        case previousTrack
        case seek(TimeInterval)
    }

    // MARK: - Private Browser Probing

    private static func probe(
        browser: SupportedBrowser,
        isAudioOutputActive: Bool
    ) async -> BrowserYouTubeSnapshot? {
        let escapedJS = escapeForAppleScriptString(jsMetadataSnippet)
        let script: String

        switch browser.engine {
        case .chromium:
            script = """
            tell application "\(browser.appName)"
                if (count of windows) = 0 then return ""
                set foundWin to 0
                set foundTab to 0
                set foundURL to ""
                set foundTitle to ""

                -- Fast path: check active tab of front window first
                try
                    set activeIdx to active tab index of window 1
                    set tURL to URL of active tab of window 1
                    if tURL contains "youtube.com/watch" or tURL contains "music.youtube.com/watch" or tURL contains "youtube.com/shorts/" or tURL contains "youtube.com/live/" or tURL contains "youtu.be/" then
                        set foundWin to 1
                        set foundTab to activeIdx
                        set foundURL to tURL
                        set foundTitle to title of active tab of window 1
                    end if
                end try

                -- Background tab scan (up to first 4 windows to keep latency ultra low)
                if foundWin = 0 then
                    set maxWins to count of windows
                    if maxWins > 4 then set maxWins to 4
                    repeat with wIdx from 1 to maxWins
                        -- One request for all URLs instead of one per tab
                        set tabURLs to {}
                        try
                            set tabURLs to URL of tabs of window wIdx
                        end try
                        repeat with tIdx from 1 to count of tabURLs
                            set tURL to (item tIdx of tabURLs) as string
                            if tURL contains "youtube.com/watch" or tURL contains "music.youtube.com/watch" or tURL contains "youtube.com/shorts/" or tURL contains "youtube.com/live/" or tURL contains "youtu.be/" then
                                set foundWin to wIdx
                                set foundTab to tIdx
                                set foundURL to tURL
                                set foundTitle to title of tab tIdx of window wIdx
                                exit repeat
                            end if
                        end repeat
                        if foundWin > 0 then exit repeat
                    end repeat
                end if

                if foundWin = 0 then return ""

                set jsResult to "NOJS"
                try
                    set jsResult to execute tab foundTab of window foundWin javascript "\(escapedJS)"
                end try

                return (foundWin as string) & "\(fieldSep)" & (foundTab as string) & "\(fieldSep)" & foundURL & "\(fieldSep)" & foundTitle & "\(fieldSep)" & jsResult
            end tell
            """

        case .safari:
            script = """
            tell application "Safari"
                if (count of windows) = 0 then return ""
                set foundWin to 0
                set foundTab to 0
                set foundURL to ""
                set foundTitle to ""

                try
                    set curTab to current tab of window 1
                    set tURL to URL of curTab
                    if tURL contains "youtube.com/watch" or tURL contains "music.youtube.com/watch" or tURL contains "youtube.com/shorts/" or tURL contains "youtube.com/live/" or tURL contains "youtu.be/" then
                        set foundWin to 1
                        set foundTab to index of curTab
                        set foundURL to tURL
                        set foundTitle to name of curTab
                    end if
                end try

                if foundWin = 0 then
                    set maxWins to count of windows
                    if maxWins > 4 then set maxWins to 4
                    repeat with wIdx from 1 to maxWins
                        -- One request for all URLs instead of one per tab
                        set tabURLs to {}
                        try
                            set tabURLs to URL of tabs of window wIdx
                        end try
                        repeat with tIdx from 1 to count of tabURLs
                            set tURL to (item tIdx of tabURLs) as string
                            if tURL contains "youtube.com/watch" or tURL contains "music.youtube.com/watch" or tURL contains "youtube.com/shorts/" or tURL contains "youtube.com/live/" or tURL contains "youtu.be/" then
                                set foundWin to wIdx
                                set foundTab to tIdx
                                set foundURL to tURL
                                set foundTitle to name of tab tIdx of window wIdx
                                exit repeat
                            end if
                        end repeat
                        if foundWin > 0 then exit repeat
                    end repeat
                end if

                if foundWin = 0 then return ""

                set jsResult to "NOJS"
                try
                    set jsResult to do JavaScript "\(escapedJS)" in tab foundTab of window foundWin
                end try

                return (foundWin as string) & "\(fieldSep)" & (foundTab as string) & "\(fieldSep)" & foundURL & "\(fieldSep)" & foundTitle & "\(fieldSep)" & jsResult
            end tell
            """
        }

        guard let raw = await runOsascript(script), !raw.isEmpty else {
            return nil
        }

        let parts = raw.components(separatedBy: fieldSep)
        guard parts.count >= 5,
              let winIdx = Int(parts[0]),
              let tabIdx = Int(parts[1]) else {
            return nil
        }

        let urlString = parts[2]
        let rawTitle = parts[3]
        let jsPayload = parts[4]

        var hasJS = false
        var isPlaying = isAudioOutputActive
        var currentTime: TimeInterval = 0
        var duration: TimeInterval = 0
        var explicitArtist: String?
        var effectiveTitle = rawTitle

        if jsPayload != "NOJS" && !jsPayload.isEmpty {
            let jsParts = jsPayload.components(separatedBy: "::")
            if jsParts.count >= 5 {
                hasJS = true
                isPlaying = jsParts[0] == "1"
                currentTime = Double(jsParts[1]) ?? 0
                duration = Double(jsParts[2]) ?? 0
                if !jsParts[3].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    explicitArtist = jsParts[3]
                }
                if !jsParts[4].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    effectiveTitle = jsParts[4]
                }
            }
        }

        guard let parsed = YouTubeMediaParser.parse(
            tabTitle: effectiveTitle,
            urlString: urlString,
            browserName: browser.shortName,
            explicitArtist: explicitArtist
        ) else {
            return nil
        }

        return BrowserYouTubeSnapshot(
            browser: browser,
            windowIndex: winIdx,
            tabIndex: tabIdx,
            parsed: parsed,
            isPlaying: isPlaying,
            currentTime: currentTime,
            duration: duration,
            hasJavaScriptAccess: hasJS
        )
    }

    private static func escapeForAppleScriptString(_ input: String) -> String {
        input
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func runOsascript(_ script: String) async -> String? {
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
}
