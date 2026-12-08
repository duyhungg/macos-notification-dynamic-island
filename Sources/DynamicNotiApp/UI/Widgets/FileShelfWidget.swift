import AppKit
import DynamicNotiCore
import SwiftUI

/// Temporary drag-and-drop file tray with native Finder drag-out and 1-click AirDrop sharing.
public struct FileShelfWidget: View {
    @Bindable var coordinator: IslandCoordinator

    public init(coordinator: IslandCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("File Shelf")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.white)

                if !coordinator.shelfItems.isEmpty {
                    Text("\(coordinator.shelfItems.count)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.blue)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.blue.opacity(0.18), in: Capsule())
                }

                Spacer()

                HStack(spacing: 6) {
                    Button {
                        coordinator.captureScreenshot(.area)
                    } label: {
                        Label("Area", systemImage: "viewfinder")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.9))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.11), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Capture screen area & auto-copy (⌘⇧S)")

                    Button {
                        coordinator.captureScreenshot(.fullScreen)
                    } label: {
                        Label("Full", systemImage: "macwindow")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.9))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.11), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Capture full screen & auto-copy (⌘⇧F)")

                    if !coordinator.shelfItems.isEmpty {
                        Button {
                            coordinator.shelfService.shareViaAirDrop(coordinator.shelfItems.map(\.url))
                        } label: {
                            Label("AirDrop", systemImage: "airplayaudio")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.blue.opacity(0.75), in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            coordinator.shelfService.clearAll()
                        } label: {
                            Text("Clear")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.6))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.white.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        openFilePicker()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.85))
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Add Files to Shelf")
                }
            }

            if coordinator.shelfItems.isEmpty {
                VStack(spacing: 5) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.45))
                    Text("Drag any file to the notch to stash it here")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.65))
                    Text("Drag files back out to any app or share via AirDrop")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.white.opacity(0.42))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(Color.white.opacity(0.16))
                )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(coordinator.shelfItems) { item in
                            shelfCard(item: item)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func shelfCard(item: ShelfItem) -> some View {
        VStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                Image(nsImage: coordinator.shelfService.icon(for: item))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 36, height: 36)
                    .padding(.top, 4)

                Button {
                    coordinator.shelfService.removeItem(id: item.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.65))
                }
                .buttonStyle(.plain)
                .offset(x: 14, y: -2)
            }

            Text(item.fileName)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.9))
                .lineLimit(1)
                .truncationMode(.middle)

            Text(item.formattedSize)
                .font(.system(size: 9.5))
                .foregroundStyle(Color.white.opacity(0.45))
        }
        .frame(width: 84, height: 86)
        .padding(.horizontal, 6)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .draggable(item.url)
        .onTapGesture {
            coordinator.shelfService.openItem(item)
        }
        .contextMenu {
            Button("Copy") { coordinator.shelfService.copyItemToPasteboard(item) }
            Button("Open") { coordinator.shelfService.openItem(item) }
            Button("Reveal in Finder") { coordinator.shelfService.revealInFinder(item) }
            Button("Share via AirDrop") { coordinator.shelfService.shareViaAirDrop([item.url]) }
            Divider()
            Button("Remove from Shelf") { coordinator.shelfService.removeItem(id: item.id) }
        }
    }

    private func openFilePicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        if panel.runModal() == .OK {
            coordinator.shelfService.addFiles(panel.urls)
        }
    }
}
