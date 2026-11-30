import Foundation
import Testing
@testable import DynamicNotiCore

@Suite("LiveActivityManager Tests")
struct LiveActivityManagerTests {

    @Test("Higher priority activity becomes primary and lower priority becomes secondary")
    func priorityOrderingAndDualSlots() {
        var manager = LiveActivityManager()
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        manager.upsert(LiveActivityItem(
            id: "media",
            kind: .media(title: "Midnight City", artist: "M83", isPlaying: true, accentColor: .accentPurple),
            priority: 50,
            createdAt: baseDate
        ))
        manager.upsert(LiveActivityItem(
            id: "timer",
            kind: .timer(label: "Focus", remaining: 600, total: 1500, isRunning: true),
            priority: 80,
            createdAt: baseDate.addingTimeInterval(5)
        ))
        manager.upsert(LiveActivityItem(
            id: "mic",
            kind: .microphone(appHint: "Zoom"),
            priority: 95,
            createdAt: baseDate.addingTimeInterval(10)
        ))

        #expect(manager.hasActiveActivities == true)
        #expect(manager.hasDualActivities == true)
        #expect(manager.primaryActivity?.id == "mic")
        #expect(manager.secondaryActivity?.id == "timer")
        #expect(manager.allItems.map(\.id) == ["mic", "timer", "media"])
    }

    @Test("Expired activities are pruned accurately")
    func expiresActivitiesByTTL() {
        var manager = LiveActivityManager()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        manager.upsert(LiveActivityItem(
            id: "build",
            kind: .custom(id: "build", title: "Compiling", subtitle: nil, progress: 0.5, symbolName: "hammer.fill", accentColor: .accentBlue),
            priority: 70,
            createdAt: t0,
            expiresAt: t0.addingTimeInterval(30)
        ))
        manager.upsert(LiveActivityItem(
            id: "media",
            kind: .media(title: "Song", artist: "Artist", isPlaying: true, accentColor: .accentGreen),
            priority: 50,
            createdAt: t0,
            expiresAt: nil
        ))

        let removedBefore = manager.pruneExpired(at: t0.addingTimeInterval(20))
        #expect(removedBefore.isEmpty)
        #expect(manager.allItems.count == 2)

        let removedAfter = manager.pruneExpired(at: t0.addingTimeInterval(31))
        #expect(removedAfter == ["build"])
        #expect(manager.primaryActivity?.id == "media")
        #expect(manager.hasDualActivities == false)
    }
}
