import Core
import DesignSystem
import SwiftUI

/// Docked full-width YouTube Music-style mini-player bar positioned above the bottom tab bar.
@MainActor
struct MusicMiniPlayerBar: View {
    let player: any PlayerControlling
    let track: MusicTrack
    let musicLibrary: (any MusicLibraryStore)?
    let offline: (any OfflineLibrary)?
    let bottomInset: CGFloat

    @State private var dragOffset: CGSize = .zero
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.titubeLayoutMode) private var layoutMode

    private var progressFraction: Double {
        let d = player.duration.isFinite ? max(0, player.duration) : 0
        let p = player.position.isFinite ? max(0, player.position) : 0
        return d > 0 ? min(1, max(0, p / d)) : 0
    }

    private var isLiked: Bool {
        musicLibrary?.isTrackLiked(videoID: track.id) ?? false
    }

    private var isOfflineSaved: Bool {
        offline?.musicDownloads.contains(where: { $0.id == track.id }) ?? false
    }

    private var accentColor: Color {
        TiTubeColors.accent(colorScheme: colorScheme)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    TiTubeHaptics.light()
                    player.presentation = .expanded
                } label: {
                    HStack(spacing: 10) {
                        MusicArtworkView(
                            url: track.artworkURL,
                            seed: track.id,
                            cornerRadius: 8
                        )
                        .frame(width: 44, height: 44)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: track.title.isEmpty ? String(localized: "Music track") : track.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            if !dynamicTypeSize.isAccessibilitySize && (isOfflineSaved || !track.artist.isEmpty) {
                                HStack(spacing: 4) {
                                    if isOfflineSaved {
                                        Image(systemName: "arrow.down.circle.fill")
                                            .font(.system(size: 10))
                                            .foregroundStyle(accentColor)
                                    }
                                    if !track.artist.isEmpty {
                                        Text(verbatim: track.artist)
                                            .font(.caption)
                                            .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.74) : Color.secondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Expand music player, \(track.title)")
                .accessibilityIdentifier("music.miniExpand")

                HStack(spacing: 2) {
                    if let musicLibrary, !dynamicTypeSize.isAccessibilitySize {
                        Button {
                            TiTubeHaptics.selection()
                            musicLibrary.toggleLike(track)
                        } label: {
                            Image(systemName: isLiked ? "heart.fill" : "heart")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(
                                    isLiked
                                        ? accentColor
                                        : (colorScheme == .dark ? Color.white.opacity(0.84) : Color.primary.opacity(0.75))
                                )
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(TiTubePressStyle(scale: 0.9))
                        .accessibilityLabel(isLiked ? "Remove from liked tracks" : "Like this track")
                        .accessibilityIdentifier("music.miniLike")
                    }

                    Button {
                        TiTubeHaptics.light()
                        player.togglePlay()
                    } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.primary)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TiTubePressStyle(scale: 0.9))
                    .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                    .accessibilityIdentifier("music.miniPlayPause")

                    Button {
                        TiTubeHaptics.light()
                        player.nextTrack()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(
                                player.canPlayNext
                                    ? Color.primary
                                    : (colorScheme == .dark ? Color.white.opacity(0.32) : Color.secondary.opacity(0.45))
                            )
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TiTubePressStyle(scale: 0.9))
                    .disabled(!player.canPlayNext)
                    .accessibilityLabel("Next track")
                    .accessibilityIdentifier("music.miniNext")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Rectangle().fill(TiTubeColors.hairline(colorScheme: colorScheme))
                    Rectangle()
                        .fill(accentColor)
                        .frame(width: geometry.size.width * progressFraction)
                }
            }
            .frame(height: 2.5)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .titubeGlass(cornerRadius: 16, darkOverlay: colorScheme == .dark)
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.38 : 0.14),
            radius: 14,
            y: 6
        )
        .frame(maxWidth: layoutMode.isWide ? 560 : .infinity)
        .padding(.horizontal, 16)
        .padding(.bottom, bottomInset + 8)
        .offset(x: dragOffset.width * 0.45, y: max(-24, dragOffset.height))
        .opacity(dragOffset.height > 20 ? max(0.35, 1 - dragOffset.height / 110) : 1)
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    dragOffset = value.translation
                }
                .onEnded { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    if abs(dx) > abs(dy), abs(dx) > 48 {
                        if dx < 0, player.canPlayNext {
                            TiTubeHaptics.light()
                            player.nextTrack()
                        } else if dx > 0, player.canPlayPrevious {
                            TiTubeHaptics.light()
                            player.previousTrack()
                        }
                    } else if dy < -36 {
                        TiTubeHaptics.light()
                        player.presentation = .expanded
                    } else if dy > 56 {
                        TiTubeHaptics.light()
                        player.close()
                    }
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85)) {
                        dragOffset = .zero
                    }
                }
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("music.miniPlayer")
    }
}
