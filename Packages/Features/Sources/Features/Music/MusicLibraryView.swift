import Core
import DesignSystem
import SwiftUI

struct MusicLibraryView: View {
    private enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case playlists = "Playlists"
        case liked = "Liked tracks"
        case offline = "Offline (.m4a)"
        case recent = "Recent"

        var id: String { rawValue }
        var localizedTitle: LocalizedStringKey { LocalizedStringKey(rawValue) }
    }

    let musicLibrary: any MusicLibraryStore
    let player: any PlayerControlling
    let settings: PlaybackSettings
    let bottomInset: CGFloat
    let onOpenPlaylist: (MusicPlaylist) -> Void
    let onAddTrackToPlaylist: (MusicTrack) -> Void

    @Environment(\.presentTVReceiver) private var presentTVReceiver
    @State private var filter: Filter = .all
    @State private var showCreatePlaylist = false
    @State private var newPlaylistTitle = ""
    @State private var renamingPlaylist: MusicPlaylist?
    @State private var renameText = ""

    @Environment(\.offlineLibrary) private var offline
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.pureBlackDarkMode) private var pureBlack

    private var offlineAudioItems: [OfflineVideo] {
        (offline?.savedVideos ?? []).filter { $0.quality.isAudioOnly }
    }

    private var offlineAudioTracks: [MusicTrack] {
        offlineAudioItems.map { MusicTrack(video: $0.video) }
    }

    private var offlineAudioBytes: Int64 {
        offlineAudioItems.reduce(0) { $0 + $1.byteCount }
    }

    private var offlineIDs: Set<String> {
        Set((offline?.savedVideos ?? []).map(\.id))
    }

    var body: some View {
        let liked = musicLibrary.likedTracks()
        let ids = offlineIDs
        let groups = Dictionary(grouping: musicLibrary.playlists()) { playlist -> Int in
            let count = playlist.tracks.filter { ids.contains($0.id) }.count
            if count == 0 { return 2 }
            return count == playlist.tracks.count ? 0 : 1
        }
        let playlists = [0, 1, 2].flatMap { groups[$0] ?? [] }
        let recent = musicLibrary.musicHistory()

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                MusicDownloadsSection(jobs: (offline?.jobs ?? []).filter { $0.quality.isAudioOnly })

                if filter == .all || filter == .playlists {
                    playlistsSection(playlists: playlists)
                }

                let tileLayout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 8))
                    : AnyLayout(HStackLayout(spacing: 12))
                tileLayout {
                    quickAccessTile(
                        title: String(localized: "Liked tracks"),
                        subtitle: liked.count == 1 ? String(localized: "1 track") : String(localized: "\(liked.count) tracks"),
                        symbol: "heart.fill",
                        isActive: filter == .liked
                    ) {
                        TiTubeHaptics.selection()
                        filter = filter == .liked ? .all : .liked
                    }

                    quickAccessTile(
                        title: String(localized: "Offline audio"),
                        subtitle: offlineAudioItems.isEmpty
                            ? String(localized: "No .m4a files")
                            : "\(offlineAudioItems.count) · \(ByteCountFormatter.string(fromByteCount: offlineAudioBytes, countStyle: .file))",
                        symbol: "arrow.down.circle.fill",
                        isActive: filter == .offline
                    ) {
                        TiTubeHaptics.selection()
                        filter = filter == .offline ? .all : .offline
                    }
                }
                .padding(.horizontal, 16)

                // Filter Chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Filter.allCases) { item in
                            let selected = filter == item
                            Button {
                                TiTubeHaptics.selection()
                                filter = item
                            } label: {
                                Text(item.localizedTitle)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(selected ? (colorScheme == .dark ? Color.black : Color.white) : Color.primary)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 7)
                                    .background(
                                        selected
                                            ? Color.primary
                                            : TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                                        in: Capsule(style: .continuous)
                                    )
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(selected ? Color.clear : TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.75)
                                    )
                            }
                            .buttonStyle(TiTubePressStyle(scale: 0.95))
                        }
                    }
                    .padding(.horizontal, 16)
                }

                // Offline Audio (.m4a)
                if filter == .offline || (filter == .all && !offlineAudioTracks.isEmpty) {
                    trackCollectionSection(
                        title: String(localized: "Offline audio (.m4a)"),
                        emptyTitle: String(localized: "No offline audio tracks"),
                        emptySymbol: "arrow.down.circle",
                        emptyMessage: String(localized: "Tap \"Audio .m4a\" on a track or playlist to listen offline."),
                        tracks: offlineAudioTracks,
                        showEmpty: filter == .offline
                    )
                }

                // Liked Tracks
                if filter == .liked || (filter == .all && !liked.isEmpty) {
                    trackCollectionSection(
                        title: String(localized: "Liked tracks"),
                        emptyTitle: String(localized: "No liked tracks"),
                        emptySymbol: "heart",
                        emptyMessage: String(localized: "Tap the heart on your favorite tracks to find them here right away."),
                        tracks: liked,
                        showEmpty: filter == .liked,
                        accessory: AnyView(likedDownloadControls(liked))
                    )
                }

                // Recent Music History
                if filter == .recent || (filter == .all && !recent.isEmpty) {
                    trackCollectionSection(
                        title: String(localized: "Recently played"),
                        emptyTitle: String(localized: "No recent plays"),
                        emptySymbol: "clock.arrow.circlepath",
                        emptyMessage: String(localized: "Tracks played from the Music tab will appear here."),
                        tracks: recent,
                        showEmpty: filter == .recent
                    )
                }
            }
            .padding(.top, 8)
            .padding(.bottom, bottomInset + 24)
        }
        .alert("New playlist", isPresented: $showCreatePlaylist) {
            TextField("Playlist name", text: $newPlaylistTitle)
            Button("Create") {
                musicLibrary.createPlaylist(title: newPlaylistTitle, initialTracks: [])
                TiTubeHaptics.success()
                newPlaylistTitle = ""
            }
            Button("Cancel", role: .cancel) {
                newPlaylistTitle = ""
            }
        }
        .alert("Rename playlist", isPresented: Binding(
            get: { renamingPlaylist != nil },
            set: { if !$0 { renamingPlaylist = nil } }
        )) {
            TextField("New name", text: $renameText)
            Button("Save") {
                if let target = renamingPlaylist {
                    musicLibrary.renamePlaylist(id: target.id, title: renameText)
                }
                renamingPlaylist = nil
            }
            Button("Cancel", role: .cancel) { renamingPlaylist = nil }
        }
    }

    private func quickAccessTile(
        title: String,
        subtitle: String,
        symbol: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: TiTubeRadius.card, style: .continuous)
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(TiTubeColors.accent(colorScheme: colorScheme))
                    .frame(width: 36, height: 36)
                    .background(TiTubeColors.accentTint(colorScheme: colorScheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: shape)
            .overlay(
                shape.strokeBorder(
                    isActive ? TiTubeColors.accent(colorScheme: colorScheme) : TiTubeColors.hairline(colorScheme: colorScheme),
                    lineWidth: isActive ? 1.5 : 0.75
                )
            )
        }
        .buttonStyle(TiTubePressStyle(scale: 0.97))
    }

    private func playlistsSection(playlists: [MusicPlaylist]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Your playlists")
                    .font(.title3.weight(.bold))
                Spacer()
                Button {
                    TiTubeHaptics.light()
                    newPlaylistTitle = ""
                    showCreatePlaylist = true
                } label: {
                    Label("New", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TiTubeColors.accent(colorScheme: colorScheme))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(TiTubeColors.accentTint(colorScheme: colorScheme), in: Capsule(style: .continuous))
                }
                .buttonStyle(TiTubePressStyle(scale: 0.95))
                .accessibilityIdentifier("music.library.newPlaylist")
            }
            .padding(.horizontal, 16)

            if playlists.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "music.note.list")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("No local playlists")
                        .font(.subheadline.weight(.semibold))
                    Text("Create your own playlists with no account required and download them as .m4a audio.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(20)
                .background(
                    TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                    in: RoundedRectangle(cornerRadius: TiTubeRadius.card, style: .continuous)
                )
                .padding(.horizontal, 16)
            } else {
                VStack(spacing: 8) {
                    ForEach(playlists) { playlist in
                        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                        let downloaded = playlist.tracks.filter { offlineIDs.contains($0.id) }
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 12) {
                                Button {
                                    TiTubeHaptics.light()
                                    onOpenPlaylist(playlist)
                                } label: {
                                    HStack(spacing: 12) {
                                        MusicArtworkView(url: playlist.artworkURL, seed: playlist.id, cornerRadius: 10)
                                            .frame(width: 52, height: 52)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(verbatim: playlist.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                            Text(downloaded.count == playlist.tracks.count && !downloaded.isEmpty
                                                     ? (downloaded.count == 1
                                                        ? String(localized: "Available offline · 1 track")
                                                        : String(localized: "Available offline · \(downloaded.count) tracks"))
                                                     : String(localized: "\(downloaded.count) of \(playlist.tracks.count) downloaded"))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Menu {
                                    if let presentTVReceiver, !playlist.tracks.isEmpty {
                                        Button("Send playlist to TV…", systemImage: "tv") {
                                            presentTVReceiver(playlist.tracks.map(\.videoSummary), false)
                                        }
                                    }
                                    Button("Rename", systemImage: "pencil") {
                                        renameText = playlist.title
                                        renamingPlaylist = playlist
                                    }
                                    Button("Delete", systemImage: "trash", role: .destructive) {
                                        TiTubeHaptics.warning()
                                        musicLibrary.deletePlaylist(id: playlist.id)
                                    }
                                } label: {
                                    Image(systemName: "ellipsis")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 44, height: 44)
                                }
                                .buttonStyle(.plain)
                            }
                            if !downloaded.isEmpty {
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: 8) { offlineButtons(downloaded) }
                                        .fixedSize(horizontal: true, vertical: false)
                                    VStack(alignment: .leading, spacing: 8) { offlineButtons(downloaded) }
                                }
                            }
                            if downloaded.count < playlist.tracks.count {
                                MusicDownloadButton(tracks: playlist.tracks)
                            }
                        }
                        .padding(12)
                        .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: shape)
                        .overlay(shape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    /// Download all liked tracks now, or keep them downloaded on Wi-Fi as they are liked.
    @ViewBuilder private func likedDownloadControls(_ liked: [MusicTrack]) -> some View {
        if offline != nil {
            @Bindable var settings = settings
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $settings.downloadLikedMusicOnWiFi) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Download on Wi-Fi automatically")
                            .font(.subheadline.weight(.semibold))
                        Text("Each song you like is saved, never over cellular data.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(TiTubeColors.accent(colorScheme: colorScheme))
                .accessibilityIdentifier("music.liked.autoDownload")
                if !liked.isEmpty && !settings.downloadLikedMusicOnWiFi {
                    MusicDownloadButton(tracks: liked)
                }
            }
            .padding(12)
            .background(
                TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
        }
    }

    @ViewBuilder private func offlineButtons(_ tracks: [MusicTrack]) -> some View {
        Button(tracks.count == 1 ? String(localized: "Play track") : String(localized: "Play \(tracks.count) tracks"), systemImage: "play.fill") {
            player.playDownloadedMusic(tracks, shuffled: false)
        }.buttonStyle(.borderedProminent)
        Button("Shuffle", systemImage: "shuffle") {
            player.playDownloadedMusic(tracks, shuffled: true)
        }.buttonStyle(.bordered)
    }

    @ViewBuilder
    private func trackCollectionSection(
        title: String,
        emptyTitle: String,
        emptySymbol: String,
        emptyMessage: String,
        tracks: [MusicTrack],
        showEmpty: Bool,
        accessory: AnyView? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.title3.weight(.bold))
                Spacer()
                if let first = tracks.first {
                    Button("Play all") {
                        TiTubeHaptics.medium()
                        player.playMusic(first, queue: tracks, startExpanded: false)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(TiTubeColors.accent(colorScheme: colorScheme))
                }
            }
            .padding(.horizontal, 16)

            if let accessory {
                accessory
                    .padding(.horizontal, 16)
            }

            if tracks.isEmpty {
                if showEmpty {
                    ContentUnavailableView(
                        emptyTitle,
                        systemImage: emptySymbol,
                        description: Text(emptyMessage)
                    )
                    .padding(.vertical, 20)
                }
            } else {
                VStack(spacing: 4) {
                    ForEach(tracks) { track in
                        MusicTrackRow(
                            track: track,
                            isCurrent: player.mode == .music && player.currentTrack?.id == track.id,
                            isPlaying: player.isPlaying,
                            isOffline: offlineIDs.contains(track.id),
                            isLiked: musicLibrary.isTrackLiked(videoID: track.id),
                            onPlay: {
                                player.playMusic(track, queue: tracks, startExpanded: false)
                            }
                        ) {
                            Button("Play next", systemImage: "text.insert") {
                                player.enqueueNext(track)
                            }
                            Button("Add to playlist…", systemImage: "text.badge.plus") {
                                onAddTrackToPlaylist(track)
                            }
                            let liked = musicLibrary.isTrackLiked(videoID: track.id)
                            Button(liked ? String(localized: "Unlike") : String(localized: "Like"), systemImage: liked ? "heart.slash" : "heart") {
                                musicLibrary.toggleLike(track)
                            }
                            if let offline {
                                if offlineIDs.contains(track.id) {
                                    Button("Remove download", systemImage: "trash", role: .destructive) {
                                        offline.remove(videoID: track.id)
                                    }
                                } else {
                                    Button("Download audio (.m4a)", systemImage: "arrow.down.circle") {
                                        offline.enqueue(track.videoSummary, quality: .audioOnly)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }
}
