import SwiftUI

/// Standard style for every button on the island: highlights on hover, dips when pressed, dims when disabled.
public struct IslandButtonStyle: ButtonStyle {
    private let cornerRadius: CGFloat

    /// The default radius is large enough to read as a capsule (or a circle on square buttons).
    public init(cornerRadius: CGFloat = 100) {
        self.cornerRadius = cornerRadius
    }

    public func makeBody(configuration: Configuration) -> some View {
        StyledLabel(configuration: configuration, cornerRadius: cornerRadius)
    }

    private struct StyledLabel: View {
        let configuration: Configuration
        let cornerRadius: CGFloat
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var isHovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            let isHighlighted = isHovering && isEnabled

            configuration.label
                .overlay {
                    shape
                        .fill(Color.white.opacity(configuration.isPressed ? 0.22 : (isHighlighted ? 0.13 : 0)))
                        .allowsHitTesting(false)
                }
                .contentShape(shape)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
                .opacity(isEnabled ? 1 : 0.45)
                .onHover { isHovering = $0 }
                .animation(IslandMotion.subtle, value: isHovering)
                .animation(IslandMotion.subtle, value: configuration.isPressed)
        }
    }
}

/// Destructive button that asks for a second click, so one stray click never wipes user content.
struct IslandConfirmButton: View {
    let title: String
    let confirmTitle: String
    let action: () -> Void

    @State private var isArmed = false
    @State private var disarmTask: Task<Void, Never>?

    var body: some View {
        Button {
            disarmTask?.cancel()
            if isArmed {
                isArmed = false
                action()
            } else {
                isArmed = true
                disarmTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    guard !Task.isCancelled else { return }
                    isArmed = false
                }
            }
        } label: {
            Text(isArmed ? confirmTitle : title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isArmed ? Color.white : Color.white.opacity(0.7))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(isArmed ? Color.red.opacity(0.85) : Color.white.opacity(0.08), in: Capsule())
        }
        .buttonStyle(IslandButtonStyle())
        .animation(IslandMotion.subtle, value: isArmed)
    }
}

/// Copies the text inside an image and shows how that went.
struct TextCopyButton: View {
    let phase: IslandCoordinator.TextCopy.Phase?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if phase == .reading {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tint)
                }
            }
            .frame(width: 22, height: 22)
            .background(Color.white.opacity(0.1), in: Circle())
        }
        .buttonStyle(IslandButtonStyle())
        .disabled(phase == .reading)
        .help(phase == .noText ? "No text found" : "Copy the text in this image")
        .accessibilityLabel("Copy text from image")
    }

    private var symbol: String {
        switch phase {
        case .copied: return "checkmark"
        case .noText, .failed: return "exclamationmark"
        case .reading, nil: return "text.viewfinder"
        }
    }

    private var tint: Color {
        switch phase {
        case .copied: return .green
        case .noText, .failed: return .orange
        case .reading, nil: return .white.opacity(0.75)
        }
    }
}
