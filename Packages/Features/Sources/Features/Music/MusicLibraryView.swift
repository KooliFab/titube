import Core
import DesignSystem
import SwiftUI

/// The Music library home: a short summary that leads to the liked tracks, the playlists, the downloads and the
/// recently played tracks, each on its own screen.
struct MusicLibraryView: View {
    let musicLibrary: any MusicLibraryStore
    let player: any PlayerControlling
    let settings: PlaybackSettings
    let bottomInset: CGFloat
    let onOpenPlaylist: (MusicPlaylist) -> Void
    let onAddTrackToPlaylist: (MusicTrack) -> Void
    let onOpen: (MusicLibraryDestination) -> Void

    @Environment(\.presentTVReceiver) private var presentTVReceiver
    @Environment(\.offlineLibrary) private var offline
    @Environment(\.colorScheme) private var colorScheme
    @State private var showCreatePlaylist = false

    private static let recentPreviewCount = 5

    var body: some View {
        let liked = musicLibrary.likedTracks()
        let playlists = musicLibrary.playlists()
        let recent = musicLibrary.musicHistory()

        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let offline {
                    MusicDownloadsBanner(jobs: offline.jobs.filter { $0.quality.isAudioOnly }) {
                        onOpen(.downloads)
                    }
                    .padding(.horizontal, 16)
                }

                entries(liked: liked, playlists: playlists)

                playlistsPreview(playlists)

                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        MusicLibrarySectionHeader("Recently played") {
                            if recent.count > Self.recentPreviewCount {
                                Button("Show all") { onOpen(.recent) }
                            }
                        }
                        MusicLibraryTrackRows(
                            tracks: Array(recent.prefix(Self.recentPreviewCount)),
                            musicLibrary: musicLibrary,
                            player: player,
                            onAddTrackToPlaylist: onAddTrackToPlaylist
                        )
                        .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, bottomInset + 24)
        }
        .modifier(MusicNewPlaylistAlert(isPresented: $showCreatePlaylist, musicLibrary: musicLibrary))
    }

    // MARK: Entries

    private func entries(liked: [MusicTrack], playlists: [MusicPlaylist]) -> some View {
        let saved = (offline?.savedVideos ?? []).filter { $0.quality.isAudioOnly }
        let savedIDs = Set(saved.map(\.id))
        let likedOffline = Set(liked.map(\.id)).intersection(savedIDs).count
        let likedCount = liked.count == 1 ? String(localized: "1 track") : String(localized: "\(liked.count) tracks")
        var downloads = MusicDownloadsView.summary(saved)
        if settings.downloadLikedMusicOnWiFi { downloads += " · " + String(localized: "Auto on Wi-Fi") }

        return VStack(spacing: 0) {
            entry(
                .liked,
                title: String(localized: "Liked tracks"),
                subtitle: likedOffline > 0 ? "\(likedCount) · \(String(localized: "\(likedOffline) offline"))" : likedCount,
                symbol: "heart.fill",
                tint: .pink
            )
            Divider().padding(.leading, 62)
            entry(
                .playlists,
                title: String(localized: "Playlists"),
                subtitle: playlists.count == 1 ? String(localized: "1 playlist") : String(localized: "\(playlists.count) playlists"),
                symbol: "music.note.list",
                tint: .purple
            )
            if offline != nil {
                Divider().padding(.leading, 62)
                entry(
                    .downloads,
                    title: String(localized: "Downloads"),
                    subtitle: downloads,
                    symbol: "arrow.down.circle.fill",
                    tint: .green
                )
            }
            Divider().padding(.leading, 62)
            entry(
                .recent,
                title: String(localized: "Recently played"),
                subtitle: nil,
                symbol: "clock.arrow.circlepath",
                tint: .blue
            )
        }
        .musicCard()
    }

    private func entry(
        _ destination: MusicLibraryDestination,
        title: String,
        subtitle: String?,
        symbol: String,
        tint: Color
    ) -> some View {
        Button {
            TiTubeHaptics.selection()
            onOpen(destination)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    if let subtitle {
                        Text(verbatim: subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("music.library.\(String(describing: destination))")
    }

    // MARK: Playlists

    private func playlistsPreview(_ playlists: [MusicPlaylist]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            MusicLibrarySectionHeader("Your playlists") {
                HStack(spacing: 16) {
                    Button {
                        TiTubeHaptics.light()
                        showCreatePlaylist = true
                    } label: {
                        Label("New", systemImage: "plus")
                    }
                    .accessibilityIdentifier("music.library.newPlaylist")
                    if !playlists.isEmpty {
                        Button("Show all") { onOpen(.playlists) }
                    }
                }
            }

            if playlists.isEmpty {
                Text("Create your own playlists with no account required and download them as .m4a audio.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(playlists) { playlist in
                            playlistTile(playlist)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    private func playlistTile(_ playlist: MusicPlaylist) -> some View {
        Button {
            TiTubeHaptics.light()
            onOpenPlaylist(playlist)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                MusicArtworkView(url: playlist.artworkURL, seed: playlist.id, cornerRadius: 12)
                    .frame(width: 128, height: 128)
                Text(verbatim: playlist.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(MusicPlaylistRow<EmptyView>.statusText(playlist: playlist, offline: offline))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 128, alignment: .leading)
        }
        .buttonStyle(TiTubePressStyle(scale: 0.97))
        .contextMenu {
            if let offline, !playlist.tracks.isEmpty,
               !MusicDownloadStatus(tracks: playlist.tracks, offline: offline).isComplete {
                Button("Download", systemImage: "arrow.down.circle") {
                    MusicDownloadButton.download(playlist.tracks, offline: offline)
                }
            }
            if let presentTVReceiver, !playlist.tracks.isEmpty {
                Button("Send playlist to TV…", systemImage: "tv") {
                    presentTVReceiver(playlist.tracks.map(\.videoSummary), false)
                }
            }
        }
    }
}
