import Foundation
import Testing
@testable import DynamicNotiCore

@Suite("IslandStateMachine Tests")
struct IslandStateMachineTests {

    @Test("Hover dwell expands idle island and hover exit collapses back to idle")
    func hoverExpandAndCollapseFromIdle() {
        var state = IslandMachineState(phase: .idle, selectedTab: .media)
        state = IslandStateMachine.reduce(state: state, event: .hoverDwellCompleted)
        #expect(state.phase == .expanded(.media))
        #expect(state.isPinnedOpen == false)

        state = IslandStateMachine.reduce(state: state, event: .hoverExited)
        #expect(state.phase == .idle)
    }

    @Test("Click pins island open so hover exit does not collapse until Escape or hotkey")
    func clickPinsOpenAndEscapeDismisses() {
        var state = IslandMachineState(phase: .compact, selectedTab: .timer, hasActiveActivities: true)
        state = IslandStateMachine.reduce(state: state, event: .clicked)
        #expect(state.phase == .expanded(.timer))
        #expect(state.isPinnedOpen == true)

        // Hover exit should keep pinned expanded state open
        state = IslandStateMachine.reduce(state: state, event: .hoverExited)
        #expect(state.phase == .expanded(.timer))

        // Escape unpins and returns to resting compact state
        state = IslandStateMachine.reduce(state: state, event: .escapePressed)
        #expect(state.phase == .compact)
        #expect(state.isPinnedOpen == false)
    }

    @Test("Clicking inside a hover-opened or tab-selected deck pins it open")
    func clickPinsAlreadyExpandedDeck() {
        for opening in [IslandEvent.hoverDwellCompleted, .selectTab(.notes)] {
            var state = IslandMachineState(phase: .idle, selectedTab: .notes)
            state = IslandStateMachine.reduce(state: state, event: opening)
            #expect(state.isPinnedOpen == false)

            state = IslandStateMachine.reduce(state: state, event: .clicked)
            state = IslandStateMachine.reduce(state: state, event: .hoverExited)
            #expect(state.phase == .expanded(.notes))

            state = IslandStateMachine.reduce(state: state, event: .escapePressed)
            #expect(state.phase == .idle)
            #expect(state.isPinnedOpen == false)
        }
    }

    @Test("Hover reopens unpinned after a drag interrupted a pinned deck")
    func hoverAfterDragIsNotPinned() {
        var state = IslandMachineState(phase: .expanded(.shelf), selectedTab: .shelf, isPinnedOpen: true)
        for event in [IslandEvent.dragEnteredTopZone, .dragExitedTopZone, .hoverDwellCompleted, .hoverExited] {
            state = IslandStateMachine.reduce(state: state, event: event)
        }
        #expect(state.phase == .idle)
    }

    @Test("Transient HUD preempts compact state and restores compact on expiry")
    func transientHUDPreemptsAndRestores() {
        var state = IslandMachineState(phase: .compact, hasActiveActivities: true)
        let volHUD = SystemHUDKind.volume(level: 0.72, isMuted: false)

        state = IslandStateMachine.reduce(state: state, event: .presentHUD(volHUD))
        #expect(state.phase == .transientHUD(volHUD))

        state = IslandStateMachine.reduce(state: state, event: .hudExpired)
        #expect(state.phase == .compact)
    }

    @Test("Transient HUD does not hijack an already expanded interactive deck")
    func transientHUDDoesNotInterruptExpanded() {
        var state = IslandMachineState(phase: .expanded(.shelf), selectedTab: .shelf, isPinnedOpen: true)
        state = IslandStateMachine.reduce(state: state, event: .presentHUD(.volume(level: 0.5, isMuted: false)))
        #expect(state.phase == .expanded(.shelf))
    }

    @Test("Dragging file near notch enters dragTarget and drop pins Shelf tab open")
    func dragAndDropFlow() {
        var state = IslandMachineState(phase: .idle, selectedTab: .media)
        state = IslandStateMachine.reduce(state: state, event: .dragEnteredTopZone)
        #expect(state.phase == .dragTarget)

        state = IslandStateMachine.reduce(state: state, event: .fileDropped)
        #expect(state.phase == .expanded(.shelf))
        #expect(state.selectedTab == .shelf)
        #expect(state.isPinnedOpen == true)
    }

    @Test("Fullscreen hides island when hideInFullscreen is enabled and restores on exit")
    func fullscreenHideAndRestore() {
        var state = IslandMachineState(phase: .compact, hasActiveActivities: true)
        state = IslandStateMachine.reduce(state: state, event: .fullscreenChanged(isFullscreen: true, hideInFullscreen: true))
        #expect(state.phase == .hidden)
        #expect(state.isFullscreenHidden == true)

        state = IslandStateMachine.reduce(state: state, event: .fullscreenChanged(isFullscreen: false, hideInFullscreen: true))
        #expect(state.phase == .compact)
        #expect(state.isFullscreenHidden == false)
    }

    @Test("Disabling island hides immediately and ignores hover/HUD events")
    func disabledIgnoresEvents() {
        var state = IslandMachineState(phase: .compact, hasActiveActivities: true)
        state = IslandStateMachine.reduce(state: state, event: .setEnabled(false))
        #expect(state.phase == .hidden)

        state = IslandStateMachine.reduce(state: state, event: .hoverDwellCompleted)
        state = IslandStateMachine.reduce(state: state, event: .presentHUD(.volume(level: 0.4, isMuted: false)))
        #expect(state.phase == .hidden)

        state = IslandStateMachine.reduce(state: state, event: .setEnabled(true))
        #expect(state.phase == .compact)
    }

    @Test("Pin button keeps the deck open through outside clicks, pointer exit, and file drags")
    func lockKeepsDeckOpen() {
        func run(_ events: [IslandEvent], from state: IslandMachineState = IslandMachineState()) -> IslandMachineState {
            events.reduce(state) { IslandStateMachine.reduce(state: $0, event: $1) }
        }

        let clicked = run([.clicked, .clickedOutside])
        #expect(clicked.phase == .idle)

        let locked = run([.hoverDwellCompleted, .selectTab(.system), .lockToggled])
        #expect(locked.isLockedOpen)
        #expect(run([.hoverExited, .clickedOutside], from: locked).phase == .expanded(.system))
        #expect(run([.dragEnteredTopZone, .dragExitedTopZone], from: locked).phase == .expanded(.system))

        for close in [IslandEvent.escapePressed, .hotkeyToggled] {
            let closed = run([close], from: locked)
            #expect(closed.phase == .idle)
            #expect(!closed.isLockedOpen)
        }

        let unlocked = run([.lockToggled], from: locked)
        #expect(unlocked.phase == .expanded(.system))
        #expect(run([.clickedOutside], from: unlocked).phase == .idle)
        #expect(!run([.lockToggled]).isLockedOpen)
    }

    @Test("Hovering a banner with something to click keeps the banner")
    func hoverKeepsActionBanner() {
        func hover(_ hud: SystemHUDKind) -> IslandPhase {
            let shown = IslandStateMachine.reduce(state: IslandMachineState(), event: .presentHUD(hud))
            return IslandStateMachine.reduce(state: shown, event: .hoverDwellCompleted).phase
        }
        let screenshot = SystemHUDKind.screenshot(fileName: "a.png", isVideo: false)
        #expect(hover(screenshot) == .transientHUD(screenshot))
        let toast = SystemHUDKind.customToast(title: "A", subtitle: nil, symbolName: "x", accentColor: .accentBlue, appBundleID: "a.b")
        #expect(hover(toast) == .transientHUD(toast))
        #expect(hover(.screenshot(fileName: "a.mov", isVideo: true)).isExpanded)
        #expect(hover(.volume(level: 1, isMuted: false)).isExpanded)
    }
}
