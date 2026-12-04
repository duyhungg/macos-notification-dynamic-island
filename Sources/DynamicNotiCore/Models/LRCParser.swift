import Foundation

public struct LyricLine: Sendable, Equatable, Identifiable {
    public let id: Int
    public let time: TimeInterval
    public let text: String

    public init(id: Int, time: TimeInterval, text: String) {
        self.id = id
        self.time = max(0, time)
        self.text = text
    }
}

public struct ParsedLyrics: Sendable, Equatable {
    public let isSynced: Bool
    public let lines: [LyricLine]

    public init(isSynced: Bool, lines: [LyricLine]) {
        self.isSynced = isSynced
        self.lines = lines
    }

    public func activeLineIndex(at elapsed: TimeInterval) -> Int? {
        guard isSynced, !lines.isEmpty else { return nil }
        let target = elapsed + 0.15 // slight anticipation feels tighter visually
        var match: Int?
        for (idx, line) in lines.enumerated() {
            if line.time <= target {
                match = idx
            } else {
                break
            }
        }
        return match
    }
}

/// Parses standard LRC timestamps (`[mm:ss.xx]` or `[mm:ss.xxx]`, including multi-timestamp lines)
/// and falls back cleanly to unsynced plain lyrics when timestamps are absent.
public enum LRCParser {
    public static func parse(syncedLRC: String?, plainLyrics: String? = nil) -> ParsedLyrics? {
        if let syncedLRC, !syncedLRC.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let parsedLines = parseSynced(syncedLRC)
            if !parsedLines.isEmpty {
                return ParsedLyrics(isSynced: true, lines: parsedLines)
            }
        }

        if let plainLyrics, !plainLyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let lines = plainLyrics
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .enumerated()
                .map { LyricLine(id: $0.offset, time: 0, text: $0.element) }
            if !lines.isEmpty {
                return ParsedLyrics(isSynced: false, lines: lines)
            }
        }

        return nil
    }

    private static func parseSynced(_ raw: String) -> [LyricLine] {
        let pattern = "\\[(\\d{1,2}):(\\d{2})(?:[.:](\\d{1,3}))?\\]"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }

        var rawEntries: [(time: TimeInterval, text: String)] = []

        for line in raw.components(separatedBy: .newlines) {
            let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedLine.isEmpty else { continue }

            let nsRange = NSRange(trimmedLine.startIndex..., in: trimmedLine)
            let matches = regex.matches(in: trimmedLine, range: nsRange)
            guard !matches.isEmpty else { continue }

            // Text after the last timestamp tag
            guard let lastMatch = matches.last,
                  let lastRange = Range(lastMatch.range, in: trimmedLine) else { continue }
            let lyricText = String(trimmedLine[lastRange.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !lyricText.isEmpty else { continue }

            for match in matches {
                guard let minRange = Range(match.range(at: 1), in: trimmedLine),
                      let secRange = Range(match.range(at: 2), in: trimmedLine),
                      let mins = Double(trimmedLine[minRange]),
                      let secs = Double(trimmedLine[secRange]) else {
                    continue
                }
                var frac: Double = 0
                if match.range(at: 3).location != NSNotFound,
                   let fracRange = Range(match.range(at: 3), in: trimmedLine) {
                    let fracStr = String(trimmedLine[fracRange])
                    if let val = Double(fracStr) {
                        frac = fracStr.count == 3 ? val / 1000.0 : (fracStr.count == 2 ? val / 100.0 : val / 10.0)
                    }
                }
                rawEntries.append((time: mins * 60.0 + secs + frac, text: lyricText))
            }
        }

        return rawEntries
            .sorted { $0.time < $1.time }
            .enumerated()
            .map { LyricLine(id: $0.offset, time: $0.element.time, text: $0.element.text) }
    }
}
