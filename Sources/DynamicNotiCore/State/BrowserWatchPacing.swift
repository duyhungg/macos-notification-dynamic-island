import Foundation

/// Decides how long to wait before asking the browsers again what they are playing.
/// Audio starting or stopping, app switches and playback controls all trigger a probe of their own,
/// so this only has to catch changes that raise no event, such as the next song in a playlist.
public struct BrowserWatchPacing: Sendable, Equatable {
    public enum Observation: Sendable, Equatable {
        /// `remaining` is nil when the browser does not expose the playback position.
        case playing(remaining: TimeInterval?)
        case paused(isAudioActive: Bool)
        case nothingFound
    }

    public static let activeInterval: TimeInterval = 4
    public static let pausedInterval: TimeInterval = 10
    public static let maximumInterval: TimeInterval = 15

    private var consecutiveMisses = 0
    private var hasCheckedTrackEnd = false

    public init() {}

    public mutating func nextDelay(after observation: Observation) -> TimeInterval {
        guard observation != .nothingFound else {
            let delay = Self.activeInterval * pow(2, Double(min(consecutiveMisses, 4)))
            consecutiveMisses += 1
            return min(delay, Self.maximumInterval)
        }

        consecutiveMisses = 0
        switch observation {
        case .playing(let remaining?) where remaining < Self.activeInterval:
            // Look again just after the track ends, so the next title shows up promptly.
            // Only once: a live stream always looks like it is about to end.
            guard !hasCheckedTrackEnd else { return Self.activeInterval }
            hasCheckedTrackEnd = true
            return min(Self.activeInterval, max(1, remaining + 0.6))
        case .playing(remaining: .some):
            hasCheckedTrackEnd = false
            return Self.activeInterval
        case .playing, .paused(isAudioActive: true):
            return Self.activeInterval
        case .paused, .nothingFound:
            return Self.pausedInterval
        }
    }
}
