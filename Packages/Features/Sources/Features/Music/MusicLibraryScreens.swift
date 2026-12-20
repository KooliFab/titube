import Core
import DesignSystem
import SwiftUI

/// The screens the Music library opens from its home.
enum MusicLibraryDestination: Hashable, Identifiable {
    case liked, playlists, downloads, recent

    var id: Self { self }
}

// MARK: - Shared pieces

/// A section title with an optional action on the right, such as "Show all".
struct MusicLibrarySectionHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: LocalizedStringKey, @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.title = title
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.title3.weight(.bold))
            Spacer()
            trailing()
                .font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 16)
    }
}

/// Library track rows with the usual actions: play next, add to a playlist, like, and download or remove the audio.
struct MusicLibraryTrackRows: View {
    let tracks: [MusicTrack]
    let musicLibrary: any MusicLibraryStore
    let player: any PlayerControlling
    let onAddTrackToPlaylist: (MusicTrack) -> Void

    @Environment(\.offlineLibrary) private var offline

    var body: some View {
        let offlineIDs = Set((offline?.savedVideos ?? []).map(\.id))
        LazyVStack(spacing: 4) {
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
    }
}

/// Play and Shuffle for a list of tracks, from the downloaded files when asked.
struct MusicPlayButtons: View {
    let tracks: [MusicTrack]
    let player: any PlayerControlling
    var downloaded = false

    var body: some View {
        HStack(spacing: 8) {
            Button {
                guard let first = tracks.first else { return }
                TiTubeHaptics.medium()
                if downloaded { player.playDownloadedMusic(tracks, shuffled: false) }
                else { player.playMusic(first, queue: tracks, startExpanded: false) }
            } label: {
                Label("Play", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)

            Button {
                TiTubeHaptics.medium()
                if downloaded {
                    player.playDownloadedMusic(tracks, shuffled: true)
                } else {
                    let order = tracks.shuffled()
                    if let first = order.first { player.playMusic(first, queue: order, startExpanded: false) }
                }
            } label: {
                Label("Shuffle", systemImage: "shuffle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .controlSize(.large)
        .disabled(tracks.isEmpty)
    }
}

/// A playlist in a list: its artwork, its title and how much of it is on the device.
struct MusicPlaylistRow<Actions: View>: View {
    let playlist: MusicPlaylist
    let onOpen: () -> Void
    @ViewBuilder var actions: () -> Actions

    @Environment(\.offlineLibrary) private var offline
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 12) {
            Button {
                TiTubeHaptics.light()
                onOpen()
            } label: {
                HStack(spacing: 12) {
                    MusicArtworkView(url: playlist.artworkURL, seed: playlist.id, cornerRadius: 10)
                        .frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: playlist.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        Text(Self.statusText(playlist: playlist, offline: offline))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                actions()
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    @MainActor
    static func statusText(playlist: MusicPlaylist, offline: (any OfflineLibrary)?) -> String {
        let count = playlist.tracks.count
        let tracksText = count == 1 ? String(localized: "1 track") : String(localized: "\(count) tracks")
        guard let offline, count > 0 else { return tracksText }
        let status = MusicDownloadStatus(tracks: playlist.tracks, offline: offline)
        if status.active > 0 { return String(localized: "Downloading \(status.saved)/\(status.total)") }
        if status.isComplete {
            return status.total == 1
                ? String(localized: "Available offline · 1 track")
                : String(localized: "Available offline · \(status.total) tracks")
        }
        if status.saved > 0 { return String(localized: "\(status.saved) of \(status.total) downloaded") }
        return tracksText
    }
}

/// Asks for a name and creates an empty playlist.
struct MusicNewPlaylistAlert: ViewModifier {
    @Binding var isPresented: Bool
    let musicLibrary: any MusicLibraryStore
    @State private var title = ""

    func body(content: Content) -> some View {
        content.alert("New playlist", isPresented: $isPresented) {
            TextField("Playlist name", text: $title)
            Button("Create") {
                musicLibrary.createPlaylist(title: title, initialTracks: [])
                TiTubeHaptics.success()
                title = ""
            }
            Button("Cancel", role: .cancel) { title = "" }
        }
    }
}

/// A rounded card behind grouped rows.
private struct MusicCard: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack

    func body(content: Content) -> some View {
        content
            .padding(.vertical, 4)
            .background(
                TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                in: RoundedRectangle(cornerRadius: TiTubeRadius.card, style: .continuous)
            )
            .padding(.horizontal, 16)
    }
}

extension View {
    func musicCard() -> some View { modifier(MusicCard()) }
}

// MARK: - Liked and recent tracks

/// All the liked tracks, or all the recently played ones, with play, shuffle and, for liked tracks, download.
struct MusicTrackListScreen: View {
    enum Kind { case liked, recent }

    let kind: Kind
    let musicLibrary: any MusicLibraryStore
    let player: any PlayerControlling
    let settings: PlaybackSettings
    let bottomInset: CGFloat
    let onAddTrackToPlaylist: (MusicTrack) -> Void
    let onOpenDownloads: () -> Void

    @Environment(\.offlineLibrary) private var offline
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let tracks = kind == .liked ? musicLibrary.likedTracks() : musicLibrary.musicHistory()
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if tracks.isEmpty {
                    ContentUnavailableView(
                        kind == .liked ? String(localized: "No liked tracks") : String(localized: "No recent plays"),
                        systemImage: kind == .liked ? "heart" : "clock.arrow.circlepath",
                        description: Text(kind == .liked
                            ? String(localized: "Tap the heart on your favorite tracks to find them here right away.")
                            : String(localized: "Tracks played from the Music tab will appear here."))
                    )
                    .padding(.top, 40)
                } else {
                    header(tracks)
                    MusicLibraryTrackRows(
                        tracks: tracks,
                        musicLibrary: musicLibrary,
                        player: player,
                        onAddTrackToPlaylist: onAddTrackToPlaylist
                    )
                    .padding(.horizontal, 16)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, bottomInset + 24)
        }
        .titubeCanvasBackground()
        .navigationTitle(kind == .liked ? String(localized: "Liked tracks") : String(localized: "Recently played"))
        .titubeInlineNavigationTitle()
    }

    private func header(_ tracks: [MusicTrack]) -> some View {
        let savedIDs = Set((offline?.savedVideos ?? []).map(\.id))
        let saved = Set(tracks.map(\.id)).intersection(savedIDs).count
        let countText = tracks.count == 1 ? String(localized: "1 track") : String(localized: "\(tracks.count) tracks")
        return VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: saved > 0 ? "\(countText) · \(String(localized: "\(saved) offline"))" : countText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            MusicPlayButtons(tracks: tracks, player: player)
            if kind == .liked, offline != nil {
                HStack(spacing: 8) {
                    MusicDownloadButton(tracks: tracks)
                    if settings.downloadLikedMusicOnWiFi {
                        Button {
                            TiTubeHaptics.light()
                            onOpenDownloads()
                        } label: {
                            Label("Auto on Wi-Fi", systemImage: "wifi")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(TiTubeColors.accent(colorScheme: colorScheme))
                                .padding(.horizontal, 12)
                                .frame(minHeight: 32)
                                .background(TiTubeColors.accentTint(colorScheme: colorScheme), in: Capsule(style: .continuous))
                        }
                        .buttonStyle(TiTubePressStyle(scale: 0.95))
                        .accessibilityHint("Opens downloads")
                    }
                }
            }
        }
        .padding(.horizontal, 16)
    }
}

// MARK: - Playlists

/// Every local playlist, with how much of each is offline, and the actions to manage them.
struct MusicPlaylistsScreen: View {
    let musicLibrary: any MusicLibraryStore
    let bottomInset: CGFloat
    let onOpenPlaylist: (MusicPlaylist) -> Void

    @Environment(\.presentTVReceiver) private var presentTVReceiver
    @Environment(\.offlineLibrary) private var offline
    @State private var showCreatePlaylist = false
    @State private var renamingPlaylist: MusicPlaylist?
    @State private var renameText = ""

    var body: some View {
        let playlists = musicLibrary.playlists()
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if playlists.isEmpty {
                    ContentUnavailableView {
                        Label("No local playlists", systemImage: "music.note.list")
                    } description: {
                        Text("Create your own playlists with no account required and download them as .m4a audio.")
                    } actions: {
                        Button("New playlist") { showCreatePlaylist = true }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(.top, 40)
                } else {
                    VStack(spacing: 0) {
                        ForEach(playlists) { playlist in
                            MusicPlaylistRow(playlist: playlist, onOpen: { onOpenPlaylist(playlist) }) {
                                actions(for: playlist)
                            }
                            if playlist.id != playlists.last?.id {
                                Divider().padding(.leading, 76)
                            }
                        }
                    }
                    .musicCard()
                }
            }
            .padding(.top, 8)
            .padding(.bottom, bottomInset + 24)
        }
        .titubeCanvasBackground()
        .navigationTitle("Playlists")
        .titubeInlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    TiTubeHaptics.light()
                    showCreatePlaylist = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("New playlist")
                .accessibilityIdentifier("music.library.newPlaylist")
            }
        }
        .modifier(MusicNewPlaylistAlert(isPresented: $showCreatePlaylist, musicLibrary: musicLibrary))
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

    @ViewBuilder private func actions(for playlist: MusicPlaylist) -> some View {
        if let offline, !playlist.tracks.isEmpty,
           !MusicDownloadStatus(tracks: playlist.tracks, offline: offline).isComplete {
            Button("Download", systemImage: "arrow.down.circle") {
                TiTubeHaptics.medium()
                MusicDownloadButton.download(playlist.tracks, offline: offline)
            }
        }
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
    }
}

// MARK: - Downloads

/// Everything about offline music in one place: the automatic download of liked tracks, the downloads under way,
/// the failures grouped by cause, and what is already on the device.
struct MusicDownloadsView: View {
    private enum SavedTab: String, CaseIterable, Identifiable {
        case tracks = "Tracks"
        case playlists = "Playlists"
        var id: Self { self }
    }

    let musicLibrary: any MusicLibraryStore
    let player: any PlayerControlling
    let settings: PlaybackSettings
    let bottomInset: CGFloat
    let onOpenPlaylist: (MusicPlaylist) -> Void
    let onAddTrackToPlaylist: (MusicTrack) -> Void

    @Environment(\.offlineLibrary) private var offline
    @Environment(\.colorScheme) private var colorScheme
    @State private var showAllActive = false
    @State private var expandedFailure: String?
    @State private var savedTab: SavedTab = .tracks

    private static let previewCount = 5

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let offline {
                    content(offline)
                } else {
                    ContentUnavailableView("No offline audio tracks", systemImage: "arrow.down.circle")
                        .padding(.top, 40)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, bottomInset + 24)
        }
        .titubeCanvasBackground()
        .navigationTitle("Downloads")
        .titubeInlineNavigationTitle()
        .accessibilityIdentifier("music.downloads")
    }

    @ViewBuilder private func content(_ offline: any OfflineLibrary) -> some View {
        let jobs = offline.jobs.filter { $0.quality.isAudioOnly }
        let active = jobs.filter { !$0.state.canRetry }
        let failures = MusicDownloadFailureGroup.groups(jobs)
        let saved = offline.savedVideos
            .filter { $0.quality.isAudioOnly }
            .sorted { $0.savedAt > $1.savedAt }

        Text(verbatim: Self.summary(saved))
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)

        automaticCard

        if !active.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                MusicLibrarySectionHeader("In progress") {
                    Button("Cancel all", role: .destructive) {
                        TiTubeHaptics.warning()
                        for job in active { offline.cancel(videoID: job.id) }
                    }
                }
                VStack(spacing: 0) {
                    let visible = showAllActive ? active : Array(active.prefix(Self.previewCount))
                    ForEach(visible) { job in
                        MusicDownloadJobRow(job: job, offline: offline)
                        if job.id != visible.last?.id { Divider().padding(.leading, 60) }
                    }
                    if active.count > Self.previewCount {
                        Divider()
                        Button(showAllActive ? String(localized: "Show less") : String(localized: "Show all \(active.count)")) {
                            withAnimation(.snappy) { showAllActive.toggle() }
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .musicCard()
            }
        }

        if !failures.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                MusicLibrarySectionHeader("Failed")
                ForEach(failures) { group in
                    failureCard(group, offline: offline)
                }
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            MusicLibrarySectionHeader("On this device")
            if saved.isEmpty {
                Text("Tap \"Audio .m4a\" on a track or playlist to listen offline.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            } else {
                Picker("Show", selection: $savedTab) {
                    ForEach(SavedTab.allCases) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                switch savedTab {
                case .tracks:
                    let tracks = saved.map { MusicTrack(video: $0.video) }
                    MusicPlayButtons(tracks: tracks, player: player, downloaded: true)
                        .padding(.horizontal, 16)
                    MusicLibraryTrackRows(
                        tracks: tracks,
                        musicLibrary: musicLibrary,
                        player: player,
                        onAddTrackToPlaylist: onAddTrackToPlaylist
                    )
                    .padding(.horizontal, 16)
                case .playlists:
                    let savedIDs = Set(saved.map(\.id))
                    let playlists = musicLibrary.playlists().filter { $0.tracks.contains { savedIDs.contains($0.id) } }
                    if playlists.isEmpty {
                        Text("No playlist is downloaded yet.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(playlists) { playlist in
                                MusicPlaylistRow(playlist: playlist, onOpen: { onOpenPlaylist(playlist) }) {
                                    Button("Remove downloads", systemImage: "trash", role: .destructive) {
                                        TiTubeHaptics.warning()
                                        for track in playlist.tracks where savedIDs.contains(track.id) {
                                            offline.remove(videoID: track.id)
                                        }
                                    }
                                }
                                if playlist.id != playlists.last?.id { Divider().padding(.leading, 76) }
                            }
                        }
                        .musicCard()
                    }
                }
            }
        }
    }

    private var automaticCard: some View {
        @Bindable var settings = settings
        return Toggle(isOn: $settings.downloadLikedMusicOnWiFi) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Download liked songs on Wi-Fi")
                    .font(.subheadline.weight(.semibold))
                Text("Each song you like is saved, never over cellular data.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .tint(TiTubeColors.accent(colorScheme: colorScheme))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .musicCard()
        .accessibilityIdentifier("music.liked.autoDownload")
    }

    private func failureCard(_ group: MusicDownloadFailureGroup, offline: any OfflineLibrary) -> some View {
        let expanded = expandedFailure == group.message
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: group.message)
                        .font(.subheadline.weight(.semibold))
                    Text(group.jobs.count == 1 ? String(localized: "1 track") : String(localized: "\(group.jobs.count) tracks"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 16) {
                Button("Retry all") {
                    TiTubeHaptics.light()
                    for job in group.jobs { offline.retry(job) }
                }
                Button("Clear", role: .destructive) {
                    TiTubeHaptics.warning()
                    for job in group.jobs { offline.cancel(videoID: job.id) }
                }
                Spacer()
                Button(expanded ? String(localized: "Hide tracks") : String(localized: "Show tracks")) {
                    withAnimation(.snappy) { expandedFailure = expanded ? nil : group.message }
                }
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.borderless)

            if expanded {
                LazyVStack(spacing: 0) {
                    ForEach(group.jobs) { job in
                        MusicDownloadJobRow(job: job, offline: offline)
                    }
                }
            }
        }
        .padding(12)
        .musicCard()
    }

    static func summary(_ saved: [OfflineVideo]) -> String {
        guard !saved.isEmpty else { return String(localized: "No downloads yet") }
        let count = saved.count == 1 ? String(localized: "1 track") : String(localized: "\(saved.count) tracks")
        let size = ByteCountFormatter.string(fromByteCount: saved.reduce(0) { $0 + $1.byteCount }, countStyle: .file)
        return "\(count) · \(size)"
    }
}
