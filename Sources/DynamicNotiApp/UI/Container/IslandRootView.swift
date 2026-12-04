import DynamicNotiCore
import SwiftUI

/// Root morphing Dynamic Island container anchored top-center inside IslandPanel.
/// Animates shape & dimensions smoothly on GPU without resizing the host NSWindow.
public struct IslandRootView: View {
    @Bindable var coordinator: IslandCoordinator

    public init(coordinator: IslandCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        let dims = coordinator.currentDimensions
        let phase = coordinator.phase
        let earPadding: CGFloat = dims.usesConcaveEars ? 14 : 0
        let totalWidth = dims.width + earPadding * 2

        ZStack(alignment: .top) {
            Color.clear

            if phase.isVisible {
                islandPill(dims: dims, phase: phase, earPadding: earPadding, totalWidth: totalWidth)
                    .offset(y: dims.topOffset)
                    .transition(.opacity)
            }
        }
        .frame(
            width: coordinator.geometry.panelSize.width,
            height: coordinator.geometry.panelSize.height,
            alignment: .top
        )
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func islandPill(
        dims: IslandVisualDimensions,
        phase: IslandPhase,
        earPadding: CGFloat,
        totalWidth: CGFloat
    ) -> some View {
        let shape = NotchShape(
            topCornerRadius: dims.topCornerRadius,
            bottomCornerRadius: dims.bottomCornerRadius,
            earRadius: dims.usesConcaveEars ? 11 : 0
        )

        ZStack {
            // Pure obsidian background matching MacBook notch bezel
            Color.black

            // Subtle ambient accent tint when expanded on Media tab
            if case .expanded(.media) = phase, let track = coordinator.currentTrack {
                RadialGradient(
                    colors: [
                        track.accentColor.swiftUIColor.opacity(0.24),
                        track.accentColor.swiftUIColor.opacity(0.06),
                        Color.clear
                    ],
                    center: .topLeading,
                    startRadius: 10,
                    endRadius: 260
                )
                .allowsHitTesting(false)
            }

            // State-specific interior content
            contentView(for: phase, dims: dims)
                .padding(.horizontal, earPadding)
        }
        .frame(width: totalWidth, height: dims.height)
        .clipShape(shape)
        .overlay {
            let borderOpacity: Double = {
                switch phase {
                case .expanded, .dragTarget:
                    return 0.16
                case .transientHUD:
                    return 0.14
                case .compact:
                    return dims.usesConcaveEars ? 0.08 : 0.16
                case .idle, .hidden:
                    return dims.usesConcaveEars ? 0.0 : 0.16
                }
            }()

            if borderOpacity > 0 {
                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(borderOpacity * 1.1),
                                Color.white.opacity(borderOpacity * 0.45)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
            }
        }
        .shadow(
            color: Color.black.opacity(phase == .idle && dims.usesConcaveEars ? 0.0 : 0.45),
            radius: phase.isExpanded ? 22 : 10,
            x: 0,
            y: phase.isExpanded ? 10 : 4
        )
        .contentShape(shape)
        .onTapGesture {
            if !phase.isExpanded {
                if coordinator.isRecordingVideo {
                    coordinator.dispatch(.selectTab(.mirror))
                } else if case .transientHUD(.screenshot) = phase {
                    coordinator.dispatch(.selectTab(.shelf))
                } else if case .transientHUD(.downloadComplete) = phase {
                    coordinator.dispatch(.selectTab(.shelf))
                }
                coordinator.dispatch(.clicked)
            }
        }
    }

    @ViewBuilder
    private func contentView(for phase: IslandPhase, dims: IslandVisualDimensions) -> some View {
        switch phase {
        case .hidden:
            EmptyView()

        case .idle:
            if !dims.usesConcaveEars {
                // Subtle dot on floating pill so user sees where the island rests
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 5, height: 5)
                    Spacer()
                    Circle()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 7, height: 7)
                }
                .padding(.horizontal, 14)
            } else {
                Color.clear
            }

        case .compact:
            CompactWingView(coordinator: coordinator)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))

        case .transientHUD(let hud):
            TransientHUDView(hud: hud, geometry: coordinator.geometry)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))

        case .dragTarget:
            DragDropOverlayView(coordinator: coordinator)
                .transition(.opacity.combined(with: .scale(scale: 0.95)))

        case .expanded(let tab):
            ExpandedDeckView(coordinator: coordinator, activeTab: tab)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
        }
    }
}
