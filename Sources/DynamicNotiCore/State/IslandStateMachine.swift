import Foundation

public enum IslandPhase: Sendable, Equatable {
    case hidden
    case idle
    case compact
    case transientHUD(SystemHUDKind)
    case expanded(IslandTab)
    case dragTarget

    public var isExpanded: Bool {
        if case .expanded = self { return true }
        return false
    }

    public var isInteractive: Bool {
        switch self {
        case .expanded, .dragTarget:
            return true
        case .hidden, .idle, .compact, .transientHUD:
            return false
        }
    }

    public var isVisible: Bool {
        if case .hidden = self { return false }
        return true
    }
}

public enum IslandEvent: Sendable, Equatable {
    case hoverDwellCompleted
    case hoverExited
    case clicked
    case hotkeyToggled
    case escapePressed
    case selectTab(IslandTab)
    case dragEnteredTopZone
    case dragExitedTopZone
    case fileDropped
    case presentHUD(SystemHUDKind)
    case hudExpired
    case activitiesChanged(hasActive: Bool)
    case fullscreenChanged(isFullscreen: Bool, hideInFullscreen: Bool)
    case setEnabled(Bool)
}

public struct IslandMachineState: Sendable, Equatable {
    public var phase: IslandPhase
    public var selectedTab: IslandTab
    public var hasActiveActivities: Bool
    public var isFullscreenHidden: Bool
    public var isEnabled: Bool
    public var isPinnedOpen: Bool

    public init(
        phase: IslandPhase = .idle,
        selectedTab: IslandTab = .media,
        hasActiveActivities: Bool = false,
        isFullscreenHidden: Bool = false,
        isEnabled: Bool = true,
        isPinnedOpen: Bool = false
    ) {
        self.phase = phase
        self.selectedTab = selectedTab
        self.hasActiveActivities = hasActiveActivities
        self.isFullscreenHidden = isFullscreenHidden
        self.isEnabled = isEnabled
        self.isPinnedOpen = isPinnedOpen
    }

    public var restingPhase: IslandPhase {
        guard isEnabled, !isFullscreenHidden else { return .hidden }
        return hasActiveActivities ? .compact : .idle
    }
}

public enum IslandStateMachine {
    public static func reduce(
        state: IslandMachineState,
        event: IslandEvent
    ) -> IslandMachineState {
        var next = state

        switch event {
        case .setEnabled(let enabled):
            next.isEnabled = enabled
            next.isPinnedOpen = false
            next.phase = enabled ? next.restingPhase : .hidden

        case .fullscreenChanged(let isFullscreen, let hideInFullscreen):
            next.isFullscreenHidden = isFullscreen && hideInFullscreen
            if next.isFullscreenHidden {
                next.isPinnedOpen = false
                next.phase = .hidden
            } else if next.phase == .hidden && next.isEnabled {
                next.phase = next.restingPhase
            }

        case .activitiesChanged(let hasActive):
            next.hasActiveActivities = hasActive
            switch next.phase {
            case .idle, .compact:
                next.phase = next.restingPhase
            case .hidden, .transientHUD, .expanded, .dragTarget:
                break
            }

        case .hoverDwellCompleted:
            guard next.isEnabled, !next.isFullscreenHidden else { break }
            switch next.phase {
            case .idle, .compact, .transientHUD:
                next.phase = .expanded(next.selectedTab)
            case .expanded, .dragTarget, .hidden:
                break
            }

        case .hoverExited:
            guard next.isEnabled else { break }
            if case .expanded = next.phase, !next.isPinnedOpen {
                next.phase = next.restingPhase
            } else if case .dragTarget = next.phase {
                next.phase = next.restingPhase
            }

        case .clicked:
            guard next.isEnabled, !next.isFullscreenHidden else { break }
            switch next.phase {
            case .idle, .compact, .transientHUD:
                next.isPinnedOpen = true
                next.phase = .expanded(next.selectedTab)
            case .expanded:
                break
            case .dragTarget:
                next.selectedTab = .shelf
                next.isPinnedOpen = true
                next.phase = .expanded(.shelf)
            case .hidden:
                break
            }

        case .hotkeyToggled:
            guard next.isEnabled else { break }
            if case .expanded = next.phase {
                next.isPinnedOpen = false
                next.phase = next.restingPhase
            } else {
                next.isFullscreenHidden = false
                next.isPinnedOpen = true
                next.phase = .expanded(next.selectedTab)
            }

        case .escapePressed:
            if next.phase.isInteractive {
                next.isPinnedOpen = false
                next.phase = next.restingPhase
            }

        case .selectTab(let tab):
            next.selectedTab = tab
            guard next.isEnabled else { break }
            next.isFullscreenHidden = false
            next.phase = .expanded(tab)

        case .dragEnteredTopZone:
            guard next.isEnabled, !next.isFullscreenHidden else { break }
            next.phase = .dragTarget

        case .dragExitedTopZone:
            if case .dragTarget = next.phase {
                next.phase = next.restingPhase
            }

        case .fileDropped:
            guard next.isEnabled else { break }
            next.selectedTab = .shelf
            next.isPinnedOpen = true
            next.phase = .expanded(.shelf)

        case .presentHUD(let hud):
            guard next.isEnabled, !next.isFullscreenHidden else { break }
            switch next.phase {
            case .idle, .compact, .transientHUD:
                next.phase = .transientHUD(hud)
            case .expanded, .dragTarget, .hidden:
                // Never hijack an actively interacted expanded deck or file drop target.
                break
            }

        case .hudExpired:
            if case .transientHUD = next.phase {
                next.phase = next.restingPhase
            }
        }

        return next
    }
}
