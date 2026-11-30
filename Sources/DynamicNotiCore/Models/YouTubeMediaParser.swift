import Foundation

public struct ParsedYouTubeTab: Sendable, Equatable {
    public let videoID: String
    public let title: String
    public let artist: String
    public let source: MediaSource
    public let thumbnailURL: URL

    public init(
        videoID: String,
        title: String,
        artist: String,
        source: MediaSource,
        thumbnailURL: URL
    ) {
        self.videoID = videoID
        self.title = title
        self.artist = artist
        self.source = source
        self.thumbnailURL = thumbnailURL
    }
}

public enum YouTubeMediaParser {
    /// Extracts a valid 11-character YouTube video ID from watch, shorts, live, or youtu.be URLs.
    public static func extractVideoID(from urlString: String) -> String? {
        guard let url = URL(string: urlString),
              let host = url.host?.lowercased() else {
            return nil
        }

        let isYouTubeHost = host == "youtube.com"
            || host.hasSuffix(".youtube.com")
            || host == "youtu.be"
        guard isYouTubeHost else { return nil }

        if host == "youtu.be" {
            let candidate = url.pathComponents.dropFirst().first ?? ""
            return isValidVideoID(candidate) ? candidate : nil
        }

        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let v = components.queryItems?.first(where: { $0.name == "v" })?.value,
           isValidVideoID(v) {
            return v
        }

        let parts = url.pathComponents
        if parts.count >= 3, (parts[1] == "shorts" || parts[1] == "live" || parts[1] == "embed") {
            let candidate = parts[2]
            return isValidVideoID(candidate) ? candidate : nil
        }

        return nil
    }

    /// Parses a browser tab title + URL into clean YouTube / YouTube Music track metadata.
    public static func parse(
        tabTitle: String,
        urlString: String,
        browserName: String,
        explicitArtist: String? = nil
    ) -> ParsedYouTubeTab? {
        guard let videoID = extractVideoID(from: urlString),
              let url = URL(string: urlString),
              let thumbURL = URL(string: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg") else {
            return nil
        }

        let host = url.host?.lowercased() ?? ""
        let isYTMusic = host == "music.youtube.com"
        let source: MediaSource = isYTMusic ? .youtubeMusic : .youtube

        let cleaned = cleanTabTitle(tabTitle)
        let defaultArtist = isYTMusic ? "YouTube Music • \(browserName)" : "YouTube • \(browserName)"

        if let explicit = explicitArtist?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            return ParsedYouTubeTab(
                videoID: videoID,
                title: cleaned.isEmpty ? "YouTube Video" : cleaned,
                artist: explicit,
                source: source,
                thumbnailURL: thumbURL
            )
        }

        // Heuristically split "Artist - Track Title" for music videos when unambiguous
        if let range = cleaned.range(of: " - ") {
            let left = String(cleaned[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let right = String(cleaned[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !left.isEmpty && !right.isEmpty && left.count <= 42 {
                return ParsedYouTubeTab(
                    videoID: videoID,
                    title: right,
                    artist: left,
                    source: source,
                    thumbnailURL: thumbURL
                )
            }
        }

        return ParsedYouTubeTab(
            videoID: videoID,
            title: cleaned.isEmpty ? "YouTube Video" : cleaned,
            artist: defaultArtist,
            source: source,
            thumbnailURL: thumbURL
        )
    }

    public static func cleanTabTitle(_ rawTitle: String) -> String {
        var title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip leading unread notification count like "(3) " or "(99+) "
        if let regex = try? NSRegularExpression(pattern: "^\\(\\d+\\+?\\)\\s*") {
            let range = NSRange(title.startIndex..., in: title)
            title = regex.stringByReplacingMatches(in: title, range: range, withTemplate: "")
        }

        // Strip standard YouTube suffixes
        let suffixes = [" - YouTube Music", " - YouTube", " — YouTube Music", " — YouTube"]
        for suffix in suffixes where title.hasSuffix(suffix) {
            title = String(title.dropLast(suffix.count))
            break
        }

        return title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isValidVideoID(_ id: String) -> Bool {
        guard id.count == 11 else { return false }
        return id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }
}
