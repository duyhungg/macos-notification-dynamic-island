import Foundation
import Testing
@testable import DynamicNotiCore

@Suite("YouTubeMediaParser Tests")
struct YouTubeMediaParserTests {

    @Test("Extracts video IDs from watch, music, shorts, live, and youtu.be URLs")
    func extractsVideoIDs() {
        #expect(YouTubeMediaParser.extractVideoID(from: "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s") == "dQw4w9WgXcQ")
        #expect(YouTubeMediaParser.extractVideoID(from: "https://music.youtube.com/watch?v=5qap5aO4i9A&list=RDAMVM") == "5qap5aO4i9A")
        #expect(YouTubeMediaParser.extractVideoID(from: "https://youtu.be/jfKfPfyJRdk?si=abc") == "jfKfPfyJRdk")
        #expect(YouTubeMediaParser.extractVideoID(from: "https://www.youtube.com/shorts/abcdefghijk") == "abcdefghijk")
        #expect(YouTubeMediaParser.extractVideoID(from: "https://www.youtube.com/live/1234567890_") == "1234567890_")
        #expect(YouTubeMediaParser.extractVideoID(from: "https://www.youtube.com/") == nil)
        #expect(YouTubeMediaParser.extractVideoID(from: "https://example.com/watch?v=dQw4w9WgXcQ") == nil)
    }

    @Test("Cleans notification prefix and YouTube suffixes and parses artist/song")
    func parsesArtistAndSongFromTitle() throws {
        let parsed = try #require(YouTubeMediaParser.parse(
            tabTitle: "(4) Sơn Tùng M-TP - Chúng Ta Của Tương Lai - YouTube",
            urlString: "https://www.youtube.com/watch?v=zoEtcR5EW08",
            browserName: "Chrome"
        ))

        #expect(parsed.videoID == "zoEtcR5EW08")
        #expect(parsed.title == "Chúng Ta Của Tương Lai")
        #expect(parsed.artist == "Sơn Tùng M-TP")
        #expect(parsed.source == .youtube)
        #expect(parsed.thumbnailURL.absoluteString == "https://i.ytimg.com/vi/zoEtcR5EW08/hqdefault.jpg")
    }

    @Test("Recognizes YouTube Music source and prefers explicit channel artist when provided")
    func parsesYouTubeMusicWithExplicitArtist() throws {
        let parsed = try #require(YouTubeMediaParser.parse(
            tabTitle: "Lofi Hip Hop Radio - YouTube Music",
            urlString: "https://music.youtube.com/watch?v=jfKfPfyJRdk",
            browserName: "Arc",
            explicitArtist: "Lofi Girl"
        ))

        #expect(parsed.source == .youtubeMusic)
        #expect(parsed.title == "Lofi Hip Hop Radio")
        #expect(parsed.artist == "Lofi Girl")
    }
}
