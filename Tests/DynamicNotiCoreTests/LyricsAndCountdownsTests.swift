import Foundation
import Testing
@testable import DynamicNotiCore

@Suite("LyricsAndCountdowns Tests")
struct LyricsAndCountdownsTests {

    @Test("LRCParser parses synced timestamps, multi-tag lines, and resolves active line")
    func parsesSyncedLRCAndResolvesLine() throws {
        let lrc = """
        [ti:Midnight City]
        [00:12.50] Waiting in a car
        [00:16.00][00:48.00] Waiting for a ride in the dark
        [00:22.250] The night city grows
        """

        let parsed = try #require(LRCParser.parse(syncedLRC: lrc))
        #expect(parsed.isSynced == true)
        #expect(parsed.lines.count == 4)
        #expect(parsed.lines[0].text == "Waiting in a car")
        #expect(abs(parsed.lines[0].time - 12.5) < 0.01)
        #expect(abs(parsed.lines[2].time - 22.25) < 0.01)
        #expect(abs(parsed.lines[3].time - 48.0) < 0.01)

        #expect(parsed.activeLineIndex(at: 5.0) == nil)
        #expect(parsed.activeLineIndex(at: 13.0) == 0)
        #expect(parsed.activeLineIndex(at: 18.0) == 1)
        #expect(parsed.activeLineIndex(at: 49.0) == 3)
    }

    @Test("LRCParser falls back cleanly to plain unsynced lyrics")
    func parsesPlainFallbackLyrics() throws {
        let parsed = try #require(LRCParser.parse(syncedLRC: nil, plainLyrics: "Line one\n\nLine two"))
        #expect(parsed.isSynced == false)
        #expect(parsed.lines.map(\.text) == ["Line one", "Line two"])
    }

    @Test("VietnameseMilestoneGenerator finds exact upcoming Tet and holidays")
    func computesUpcomingMilestones() {
        let ref = Date(timeIntervalSince1970: 1_796_058_000) // ~2026-12-01 UTC+7
        let milestones = VietnameseMilestoneGenerator.upcomingMilestones(from: ref)
        #expect(milestones.count == 4)
        #expect(milestones.contains { $0.id == "milestone:tet" && $0.daysRemaining(from: ref) > 0 })
        #expect(milestones.contains { $0.id == "milestone:newyear" && $0.daysRemaining(from: ref) > 0 })
    }

    @Test("DownloadFileClassifier detects browser temporary downloads and cleans display name")
    func classifiesDownloads() {
        #expect(DownloadFileClassifier.isActiveTempDownload(fileName: "Xcode_16.xip.crdownload") == true)
        #expect(DownloadFileClassifier.isActiveTempDownload(fileName: "installer.dmg.download") == true)
        #expect(DownloadFileClassifier.isActiveTempDownload(fileName: "archive.zip.part") == true)
        #expect(DownloadFileClassifier.isActiveTempDownload(fileName: "DynamicNoti.zip") == false)
        #expect(DownloadFileClassifier.cleanDisplayName(fromTempName: "installer.dmg.crdownload") == "installer.dmg")
    }
}
