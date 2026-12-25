import AppKit
import DynamicNotiCore
import SwiftUI

/// Interactive Clipboard History manager inside the Dynamic Island.
/// Supports instant search, pinning important snippets, color swatches, image previews, and 1-click re-copy.
public struct ClipboardWidget: View {
    @Bindable var coordinator: IslandCoordinator
    @State private var searchQuery: String = ""
    @State private var copiedEntryID: UUID?
    @State private var hoveredEntryID: UUID?

    public init(coordinator: IslandCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        let filtered = coordinator.clipboardService.store.filtered(by: searchQuery)

        VStack(spacing: 8) {
            // Header bar: Search + Pause + Clear
            HStack(spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.45))

                    TextField("Search clipboard…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.white)
                        .onTapGesture {
                            coordinator.dispatch(.clicked)
                        }

                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.white.opacity(0.45))
                        }
                        .buttonStyle(IslandButtonStyle())
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.08), in: Capsule())

                Button {
                    coordinator.clipboardService.setPaused(!coordinator.isClipboardPaused)
                } label: {
                    Image(systemName: coordinator.isClipboardPaused ? "play.circle.fill" : "pause.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(coordinator.isClipboardPaused ? Color.orange : Color.white.opacity(0.7))
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(IslandButtonStyle())
                .help(coordinator.isClipboardPaused ? "Resume Clipboard Tracking" : "Pause Clipboard Tracking")

                if !coordinator.clipboardEntries.isEmpty {
                    IslandConfirmButton(title: "Clear", confirmTitle: "Clear all?") {
                        coordinator.clipboardService.clearUnpinned()
                    }
                    .help("Clear everything except pinned items")
                }
            }

            if coordinator.isClipboardPaused {
                HStack(spacing: 6) {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.orange)
                    Text("Clipboard tracking paused")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.orange)
                    Spacer()
                }
                .padding(.horizontal, 4)
            }

            if filtered.isEmpty {
                emptyView
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 5) {
                        ForEach(filtered) { entry in
                            entryRow(entry)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func entryRow(_ entry: ClipboardEntry) -> some View {
        let justCopied = copiedEntryID == entry.id

        return HStack(spacing: 9) {
            leadingBadge(for: entry)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(entry.previewText)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .lineLimit(1)

                Text(Self.relativeTime(since: entry.copiedAt))
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.white.opacity(0.42))
            }

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                Button {
                    coordinator.clipboardService.togglePin(id: entry.id)
                } label: {
                    Image(systemName: entry.isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(entry.isPinned ? Color.yellow : Color.white.opacity(0.45))
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(entry.isPinned ? 0.14 : 0.05), in: Circle())
                }
                .buttonStyle(IslandButtonStyle())
                .help(entry.isPinned ? "Unpin" : "Pin to top")

                Button {
                    copy(entry)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: justCopied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 9.5, weight: .bold))
                        Text(justCopied ? "Copied" : "Copy")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(justCopied ? Color.black : Color.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(justCopied ? Color.green : Color.blue.opacity(0.72), in: Capsule())
                }
                .buttonStyle(IslandButtonStyle())

                Button {
                    coordinator.clipboardService.remove(id: entry.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.42))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(IslandButtonStyle())
                .help("Remove")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5.5)
        .background(
            justCopied
                ? Color.green.opacity(0.22)
                : Color.white.opacity(hoveredEntryID == entry.id ? 0.14 : 0.065),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture { copy(entry) }
        .onHover { inside in
            if inside {
                hoveredEntryID = entry.id
            } else if hoveredEntryID == entry.id {
                hoveredEntryID = nil
            }
        }
        .help("Click to copy")
    }

    private func copy(_ entry: ClipboardEntry) {
        coordinator.clipboardService.copyEntry(entry)
        copiedEntryID = entry.id
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            if copiedEntryID == entry.id {
                copiedEntryID = nil
            }
        }
    }

    @ViewBuilder
    private func leadingBadge(for entry: ClipboardEntry) -> some View {
        switch entry.kind {
        case .colorHex(_, let color):
            Circle()
                .fill(color.swiftUIColor)
                .frame(width: 24, height: 24)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1))

        case .url:
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.cyan.opacity(0.18))
                Image(systemName: "link")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.cyan)
            }
            .frame(width: 24, height: 24)

        case .image(let data, _, _):
            if let img = NSImage(data: entry.thumbnail ?? data) {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.purple)
                    .frame(width: 24, height: 24)
            }

        case .text:
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(0.1))
                Image(systemName: "text.alignleft")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.75))
            }
            .frame(width: 24, height: 24)
        }
    }

    private var emptyView: some View {
        VStack(spacing: 5) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 20))
                .foregroundStyle(Color.white.opacity(0.45))
            Text(searchQuery.isEmpty ? "Copy anything (⌘C) to save it here" : "No matches")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.68))
            Text("Supports text, links, hex colors, and screenshots")
                .font(.system(size: 10))
                .foregroundStyle(Color.white.opacity(0.42))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private static func relativeTime(since date: Date) -> String {
        Date().timeIntervalSince(date) < 10 ? "Just now" : relativeFormatter.localizedString(for: date, relativeTo: Date())
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let rf = RelativeDateTimeFormatter()
        rf.unitsStyle = .abbreviated
        return rf
    }()
}
