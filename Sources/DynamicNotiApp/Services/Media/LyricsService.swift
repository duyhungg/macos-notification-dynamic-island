import DynamicNotiCore
import Foundation

/// On-demand synced & plain lyrics fetcher powered by the public LRCLIB catalog.
/// Caches lookups in memory so repeated opens cost zero network calls.
@MainActor
public final class LyricsService {
    public var onLyricsUpdated: ((ParsedLyrics?, Bool) -> Void)?

    public private(set) var currentLyrics: ParsedLyrics?
    public private(set) var isLoading = false

    private var cache: [String: ParsedLyrics?] = [:]
    private var fetchTask: Task<Void, Never>?
    private var lastTrackKey: String = ""

    public init() {}

    public func loadLyricsIfNeeded(for track: MediaTrack?) {
        guard let track else {
            fetchTask?.cancel()
            lastTrackKey = ""
            currentLyrics = nil
            isLoading = false
            onLyricsUpdated?(nil, false)
            return
        }

        let cleanTitle = Self.sanitizeQueryComponent(track.title)
        let cleanArtist = Self.sanitizeArtist(track.artist)
        let key = "\(cleanTitle.lowercased())|\(cleanArtist.lowercased())"
        guard key != lastTrackKey else { return }
        lastTrackKey = key

        if let cached = cache[key] {
            fetchTask?.cancel()
            isLoading = false
            currentLyrics = cached
            onLyricsUpdated?(cached, false)
            return
        }

        fetchTask?.cancel()
        isLoading = true
        currentLyrics = nil
        onLyricsUpdated?(nil, true)

        let duration = track.duration
        fetchTask = Task { @MainActor [weak self] in
            let parsed = await Task.detached(priority: .utility) {
                await Self.fetchFromLRCLIB(title: cleanTitle, artist: cleanArtist, duration: duration)
            }.value

            guard !Task.isCancelled, let self, self.lastTrackKey == key else { return }
            if self.cache.count >= 24, let first = self.cache.keys.first {
                self.cache.removeValue(forKey: first)
            }
            self.cache[key] = parsed
            self.isLoading = false
            self.currentLyrics = parsed
            self.onLyricsUpdated?(parsed, false)
        }
    }

    private nonisolated static func fetchFromLRCLIB(
        title: String,
        artist: String,
        duration: TimeInterval
    ) async -> ParsedLyrics? {
        guard !title.isEmpty else { return nil }

        // 1. Exact endpoint
        var comps = URLComponents(string: "https://lrclib.net/api/get")
        var items = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist)
        ]
        if duration > 10 {
            items.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded()))))
        }
        comps?.queryItems = items

        if let url = comps?.url, let parsed = await querySingle(url: url) {
            return parsed
        }

        // 2. Fuzzy search fallback (great for YouTube titles that include extra channel/MV labels)
        var searchComps = URLComponents(string: "https://lrclib.net/api/search")
        let query = artist.isEmpty ? title : "\(artist) \(title)"
        searchComps?.queryItems = [URLQueryItem(name: "q", value: query)]
        if let searchURL = searchComps?.url, let parsed = await querySearch(url: searchURL) {
            return parsed
        }

        return nil
    }

    private nonisolated static func querySingle(url: URL) async -> ParsedLyrics? {
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("DynamicNoti/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let record = try? JSONDecoder().decode(LRCLIBRecord.self, from: data) else {
            return nil
        }
        return LRCParser.parse(syncedLRC: record.syncedLyrics, plainLyrics: record.plainLyrics)
    }

    private nonisolated static func querySearch(url: URL) async -> ParsedLyrics? {
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("DynamicNoti/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let list = try? JSONDecoder().decode([LRCLIBRecord].self, from: data) else {
            return nil
        }
        if let syncedFirst = list.first(where: { !($0.syncedLyrics ?? "").isEmpty }),
           let parsed = LRCParser.parse(syncedLRC: syncedFirst.syncedLyrics, plainLyrics: syncedFirst.plainLyrics) {
            return parsed
        }
        for item in list {
            if let parsed = LRCParser.parse(syncedLRC: item.syncedLyrics, plainLyrics: item.plainLyrics) {
                return parsed
            }
        }
        return nil
    }

    private nonisolated static func sanitizeQueryComponent(_ raw: String) -> String {
        var cleaned = raw
        let junkPatterns = [
            "\\s*\\(Official[^)]*\\)",
            "\\s*\\[Official[^\\]]*\\]",
            "\\s*\\(Lyrics[^)]*\\)",
            "\\s*\\[Lyrics[^\\]]*\\]",
            "\\s*\\(M/V\\)",
            "\\s*\\|.*"
        ]
        for pattern in junkPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                cleaned = regex.stringByReplacingMatches(
                    in: cleaned,
                    range: NSRange(cleaned.startIndex..., in: cleaned),
                    withTemplate: ""
                )
            }
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private nonisolated static func sanitizeArtist(_ raw: String) -> String {
        if raw.contains("YouTube •") || raw.contains("YouTube Music •") {
            return ""
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct LRCLIBRecord: Decodable {
    let syncedLyrics: String?
    let plainLyrics: String?
}
