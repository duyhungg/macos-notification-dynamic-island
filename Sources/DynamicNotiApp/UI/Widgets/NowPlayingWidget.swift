import AppKit
import DynamicNotiCore
import SwiftUI

/// Flagship Now Playing media controller with dominant-color glow,
/// interactive scrubber, equalizer bars, and CoreAudio output device switcher.
public struct NowPlayingWidget: View {
    @Bindable var coordinator: IslandCoordinator
    @State private var isScrubbing = false
    @State private var scrubProgress: Double = 0
    @State private var showLyrics = false

    public init(coordinator: IslandCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        if let track = coordinator.currentTrack {
            activeTrackView(track: track)
        } else {
            emptyMediaView
        }
    }

    @ViewBuilder
    private func activeTrackView(track: MediaTrack) -> some View {
        VStack(spacing: 10) {
            if showLyrics {
                lyricsDeckView(track: track)
                    .frame(height: 66)
            } else {
                HStack(spacing: 14) {
                    artworkView(track: track)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(track.title)
                                .font(.system(size: 14.5, weight: .bold))
                                .foregroundStyle(Color.white)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            EqualizerBarsView(
                                isAnimating: track.isPlaying,
                                color: track.accentColor.swiftUIColor,
                                barCount: 5,
                                maxHeight: 16
                            )
                        }

                        Text(track.artist)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.68))
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            Label(track.source.rawValue, systemImage: track.source.symbolName)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(track.accentColor.swiftUIColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(track.accentColor.swiftUIColor.opacity(0.16), in: Capsule())

                            if !track.album.isEmpty {
                                Text(track.album)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Color.white.opacity(0.45))
                                    .lineLimit(1)
                            }
                        }
                        .padding(.top, 2)
                    }
                }
            }

            // Interactive Scrubber (or sleek live browser status bar when duration isn't exposed)
            if track.duration > 0 {
                TimelineView(.periodic(from: .now, by: track.isPlaying && !isScrubbing ? 0.5 : 3600)) { ctx in
                    let currentElapsed = isScrubbing ? scrubProgress * track.duration : track.estimatedElapsed(at: ctx.date)
                    let currentProgress = isScrubbing ? scrubProgress : track.progress(at: ctx.date)

                    HStack(spacing: 8) {
                        Text(MediaTrack.formatDuration(currentElapsed))
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Color.white.opacity(0.55))
                            .frame(width: 34, alignment: .trailing)

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.white.opacity(0.16))
                                    .frame(height: 4.5)
                                Capsule()
                                    .fill(track.accentColor.swiftUIColor)
                                    .frame(width: max(4, geo.size.width * currentProgress), height: 4.5)
                            }
                            .frame(height: 14)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        guard track.duration > 0 else { return }
                                        isScrubbing = true
                                        scrubProgress = min(max(value.location.x / max(1, geo.size.width), 0), 1)
                                    }
                                    .onEnded { value in
                                        guard track.duration > 0 else { return }
                                        let ratio = min(max(value.location.x / max(1, geo.size.width), 0), 1)
                                        coordinator.mediaService.seek(to: ratio * track.duration)
                                        isScrubbing = false
                                    }
                            )
                        }
                        .frame(height: 14)

                        Text(MediaTrack.formatDuration(track.duration))
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Color.white.opacity(0.55))
                            .frame(width: 34, alignment: .leading)
                    }
                }
            } else if let hint = coordinator.mediaControlPermissionHint {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.orange)
                    Text(hint)
                        .font(.system(size: 9.8, weight: .medium))
                        .foregroundStyle(Color.orange.opacity(0.95))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Accessibility") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.orange, in: Capsule())
                    .buttonStyle(IslandButtonStyle())
                }
                .frame(height: 16)
            } else {
                HStack(spacing: 8) {
                    Circle()
                        .fill(track.isPlaying ? track.accentColor.swiftUIColor : Color.white.opacity(0.35))
                        .frame(width: 6, height: 6)
                    Text(track.isPlaying ? "Playing in \(track.album.isEmpty ? "Browser" : track.album)" : "Paused")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.58))
                    Spacer()
                    Text("Enable JS from Apple Events for timeline")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.white.opacity(0.36))
                }
                .frame(height: 14)
            }

            // Controls Row
            HStack {
                audioOutputMenu

                Spacer()

                HStack(spacing: 14) {
                    controlButton(symbol: "backward.fill", size: 15) {
                        coordinator.mediaService.previousTrack()
                    }
                    controlButton(symbol: track.isPlaying ? "pause.fill" : "play.fill", size: 21) {
                        coordinator.mediaService.togglePlayPause()
                    }
                    controlButton(symbol: "forward.fill", size: 15) {
                        coordinator.mediaService.nextTrack()
                    }
                }

                Spacer()

                HStack(spacing: 6) {
                    if coordinator.preferences.enableLiveLyrics {
                        Button {
                            withAnimation(IslandMotion.snappy) {
                                showLyrics.toggle()
                            }
                        } label: {
                            Image(systemName: showLyrics ? "quote.bubble.fill" : "quote.bubble")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(showLyrics ? Color.black : Color.white.opacity(0.72))
                                .frame(width: 28, height: 26)
                                .background(
                                    showLyrics ? track.accentColor.swiftUIColor : Color.white.opacity(0.08),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(IslandButtonStyle())
                        .help("Toggle Live Synced Lyrics")
                    }

                    Button {
                        coordinator.audioService.setMuted(!coordinator.isMuted)
                    } label: {
                        Image(systemName: coordinator.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(coordinator.isMuted ? Color.red : Color.white.opacity(0.7))
                            .frame(width: 28, height: 26)
                            .background(Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(IslandButtonStyle())
                    .help("Mute / Unmute")
                }
            }
        }
    }

    @ViewBuilder
    private func lyricsDeckView(track: MediaTrack) -> some View {
        if coordinator.isLoadingLyrics {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Searching synced lyrics for \(track.title)…")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.white.opacity(0.65))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else if let lyrics = coordinator.currentLyrics, !lyrics.lines.isEmpty {
            TimelineView(.periodic(from: .now, by: track.isPlaying && lyrics.isSynced ? 0.35 : 3600)) { ctx in
                let elapsed = track.estimatedElapsed(at: ctx.date)
                let activeIdx = lyrics.activeLineIndex(at: elapsed)

                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(lyrics.lines) { line in
                                let isCurrent = activeIdx == line.id
                                Button {
                                    if lyrics.isSynced && track.duration > 0 {
                                        coordinator.mediaService.seek(to: line.time)
                                    }
                                } label: {
                                    Text(line.text)
                                        .font(.system(size: isCurrent ? 12.5 : 11, weight: isCurrent ? .bold : .medium))
                                        .foregroundStyle(
                                            isCurrent
                                                ? Color.white
                                                : (lyrics.isSynced ? Color.white.opacity(0.45) : Color.white.opacity(0.78))
                                        )
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(IslandButtonStyle())
                                .id(line.id)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                    }
                    .onChange(of: activeIdx) { _, newIdx in
                        if let newIdx {
                            withAnimation(.easeOut(duration: 0.25)) {
                                proxy.scrollTo(newIdx, anchor: .center)
                            }
                        }
                    }
                }
            }
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            VStack(spacing: 3) {
                Text("No lyrics found for \"\(track.title)\"")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.7))
                    .lineLimit(1)
                Text("Synced lyrics via LRCLIB")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.white.opacity(0.42))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    @ViewBuilder
    private func artworkView(track: MediaTrack) -> some View {
        Group {
            if let data = track.artworkData, let img = NSImage(data: data) {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(
                        colors: [
                            track.accentColor.swiftUIColor.opacity(0.75),
                            track.accentColor.swiftUIColor.opacity(0.25)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: track.source.symbolName)
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(Color.white)
                }
            }
        }
        .frame(width: 66, height: 66)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .scaleEffect(track.isPlaying ? 1.0 : 0.92)
        .animation(IslandMotion.snappy, value: track.isPlaying)
        .shadow(color: track.accentColor.swiftUIColor.opacity(0.35), radius: 10, x: 0, y: 4)
    }

    private var emptyMediaView: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.14), Color.white.opacity(0.05)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "music.note")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.5))
            }
            .frame(width: 68, height: 68)

            VStack(alignment: .leading, spacing: 6) {
                Text("Nothing Playing")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                Text("Play something in Music, Spotify or YouTube to control it here.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.white.opacity(0.58))
                    .lineLimit(2)

                HStack(spacing: 8) {
                    controlButton(symbol: "backward.fill", size: 14) {
                        coordinator.mediaService.previousTrack()
                    }
                    controlButton(symbol: "playpause.fill", size: 16) {
                        coordinator.mediaService.togglePlayPause()
                    }
                    controlButton(symbol: "forward.fill", size: 14) {
                        coordinator.mediaService.nextTrack()
                    }
                    Spacer()
                    audioOutputMenu
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var audioOutputMenu: some View {
        Menu {
            ForEach(coordinator.audioOutputDevices) { device in
                Button {
                    coordinator.audioService.setDefaultOutputDevice(device.id)
                } label: {
                    HStack {
                        Image(systemName: device.symbolName)
                        Text(device.name)
                        if device.isDefault {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            let currentSymbol = coordinator.audioOutputDevices.first(where: \.isDefault)?.symbolName ?? "airplayaudio"
            Image(systemName: currentSymbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.75))
                .frame(width: 28, height: 26)
                .background(Color.white.opacity(0.08), in: Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(IslandButtonStyle())
        .menuIndicator(.hidden)
        .frame(width: 30)
        .help("Audio Output Device")
    }

    private func controlButton(symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 38, height: 32)
        }
        .buttonStyle(IslandButtonStyle())
    }
}
