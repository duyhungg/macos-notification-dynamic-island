import DynamicNotiCore
import SwiftUI

/// Instant persistent scratchpad directly inside the Dynamic Island.
/// Automatically pins the island open when typing so focus is smooth and uninterrupted.
public struct QuickNotesWidget: View {
    @Bindable var coordinator: IslandCoordinator
    @State private var copiedFeedback = false

    public init(coordinator: IslandCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        let textBinding = Binding<String>(
            get: { coordinator.quickNotesText },
            set: { newValue in
                if !coordinator.machineState.isPinnedOpen {
                    coordinator.dispatch(.clicked)
                }
                coordinator.notesService.updateText(newValue)
            }
        )

        VStack(spacing: 7) {
            // Header toolbar
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "note.text")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.yellow)
                    Text("Scratchpad")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white)
                    Text("• \(coordinator.quickNotesText.count) chars")
                        .font(.system(size: 10, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.45))
                }

                Spacer()

                Button {
                    coordinator.dispatch(.clicked)
                    coordinator.notesService.appendTimestampedLine()
                } label: {
                    Label("Time", systemImage: "clock")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.82))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.1), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Insert current timestamp bullet")

                Button {
                    coordinator.notesService.copyAllToClipboard()
                    copiedFeedback = true
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        copiedFeedback = false
                    }
                } label: {
                    Label(copiedFeedback ? "Copied" : "Copy", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(copiedFeedback ? Color.black : Color.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(copiedFeedback ? Color.green : Color.blue.opacity(0.75), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(coordinator.quickNotesText.isEmpty)

                if !coordinator.quickNotesText.isEmpty {
                    Button {
                        coordinator.notesService.clear()
                    } label: {
                        Text("Clear")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.6))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            // Editor Area
            ZStack(alignment: .topLeading) {
                if coordinator.quickNotesText.isEmpty {
                    Text("Jot down phone numbers, links, tasks, or meeting notes…")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.35))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }

                TextEditor(text: textBinding)
                    .scrollContentBackground(.hidden)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.94))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .onTapGesture {
                        coordinator.dispatch(.clicked)
                    }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75)
                    )
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
