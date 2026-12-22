import Core
import DesignSystem
import SwiftUI

struct MusicDiscoverView: View {
    let catalog: any MusicCatalog
    let musicLibrary: any MusicLibraryStore
    let player: any PlayerControlling
    let bottomInset: CGFloat
    let onOpenPlaylist: (MusicPlaylist) -> Void
    let onOpenAlbum: (MusicAlbum) -> Void
    let onOpenArtist: (MusicArtist) -> Void
    let onAddTrackToPlaylist: (MusicTrack) -> Void
    let onSwitchToOfflineLibrary: () -> Void

    @State private var selectedMood: MusicMood = .all
    @State private var feed = MusicHomeFeed()
    @State private var suggestions: [MusicTrack] = []
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var loadedMoodID: String?

    @Environment(\.offlineLibrary) private var offline
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack
    @Environment(\.titubeLayoutMode) private var layoutMode

    private var offlineIDs: Set<String> {
        Set((offline?.musicDownloads ?? []).map(\.id))
    }

    private var audioOfflineCount: Int {
        offline?.musicDownloads.count ?? 0
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                MoodChipBar(
                    moods: feed.moods.isEmpty ? MusicMood.defaults : feed.moods,
                    selected: selectedMood
                ) { next in
                    selectedMood = next
                }
                .padding(.top, 2)

                if let loadError {
                    offlineOrErrorCard(message: loadError)
                        .padding(.horizontal, 16)
                }

                if isLoading && feed.quickPicks.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Loading your music…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                }

                if !feed.featuredAlbums.isEmpty {
                    MusicLibrarySectionHeader("Featured albums")
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(feed.featuredAlbums) { album in
                                Button { onOpenAlbum(album) } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        MusicArtworkView(url: album.artworkURL, seed: album.id, cornerRadius: 14)
                                            .frame(width: 146, height: 146)
                                        Text(verbatim: album.title).font(.subheadline.bold()).lineLimit(2)
                                        Text(verbatim: [album.artist, album.year].compactMap { $0 }.joined(separator: " · "))
                                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    }.frame(width: 146, alignment: .leading)
                                }.buttonStyle(.plain)
                            }
                        }.padding(.horizontal, 16)
                    }
                }
                if !feed.quickPicks.isEmpty {
                    quickPicksSection
                }

                let recent = musicLibrary.musicHistory()
                if !recent.isEmpty {
                    listenAgainSection(tracks: Array(recent.prefix(12)))
                }

                if !suggestions.isEmpty && selectedMood.id == MusicMood.all.id {
                    VStack(alignment: .leading, spacing: 8) {
                        MusicLibrarySectionHeader("More like this")
                        MusicLibraryTrackRows(tracks: suggestions, musicLibrary: musicLibrary, player: player,
                                              onAddTrackToPlaylist: onAddTrackToPlaylist)
                            .padding(.horizontal, 16)
                    }
                }
                if !feed.featuredPlaylists.isEmpty {
                    featuredPlaylistsSection
                }

                if !feed.featuredArtists.isEmpty {
                    featuredArtistsSection
                }
            }
            .padding(.bottom, bottomInset + 24)
        }
        .background(alignment: .top) {
            if !pureBlack {
                let tint = Color(hue: selectedMood.accentHue, saturation: 0.58, brightness: colorScheme == .dark ? 0.65 : 0.58)
                LinearGradient(
                    colors: [tint.opacity(colorScheme == .dark ? 0.16 : 0.08), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 220)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
            }
        }
        .refreshable {
            await loadFeed(force: true)
        }
        .task(id: musicLibrary.musicHistory().first?.id) {
            suggestions = []
            guard let id = musicLibrary.musicHistory().first?.id else { return }
            let related = try? await catalog.related(for: id)
            guard !Task.isCancelled else { return }
            suggestions = Array((related ?? []).filter { $0.id != id }.prefix(4))
        }
        .task(id: selectedMood.id) {
            await loadFeed(force: false)
        }
    }

    // MARK: - Quick Picks (4-row horizontal snapped grid, YouTube Music signature)

    private var quickPicksSection: some View {
        let chunks = stride(from: 0, to: feed.quickPicks.count, by: 4).map {
            Array(feed.quickPicks[$0..<min($0 + 4, feed.quickPicks.count)])
        }
        let columnWidth: CGFloat = layoutMode.isWide ? 340 : 312

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("START RADIO")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .tracking(0.6)
                    Text("Quick Picks")
                        .font(.title3.weight(.bold))
                }
                Spacer()
                Button {
                    TiTubeHaptics.medium()
                    if let first = feed.quickPicks.first {
                        player.playMusic(first, queue: feed.quickPicks, startExpanded: false)
                    }
                } label: {
                    Text("Play all")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                            in: Capsule(style: .continuous)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.75)
                        )
                }
                .buttonStyle(TiTubePressStyle(scale: 0.95))
                .accessibilityIdentifier("music.quickPicks.playAll")
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(Array(chunks.enumerated()), id: \.offset) { _, group in
                        VStack(spacing: 4) {
                            ForEach(group) { track in
                                MusicTrackRow(
                                    track: track,
                                    isCurrent: player.mode == .music && player.currentTrack?.id == track.id,
                                    isPlaying: player.isPlaying,
                                    isOffline: offlineIDs.contains(track.id),
                                    isLiked: musicLibrary.isTrackLiked(videoID: track.id),
                                    onPlay: {
                                        player.playMusic(track, queue: feed.quickPicks, startExpanded: false)
                                    }
                                ) {
                                    trackContextMenu(for: track)
                                }
                            }
                        }
                        .frame(width: columnWidth)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 12)
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }

    // MARK: - Listen Again (Local SwiftData Music History)

    private func listenAgainSection(tracks: [MusicTrack]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Listen Again")
                    .font(.title3.weight(.bold))
                Spacer()
                Text("Local history")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(tracks) { track in
                        let isCurrent = player.mode == .music && player.currentTrack?.id == track.id
                        Button {
                            TiTubeHaptics.light()
                            player.playMusic(track, queue: tracks, startExpanded: false)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                MusicArtworkView(
                                    url: track.artworkURL,
                                    seed: track.id,
                                    cornerRadius: 12,
                                    isPlayingOverlay: isCurrent,
                                    isPlaying: player.isPlaying
                                )
                                .frame(width: 112, height: 112)

                                Text(verbatim: track.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(isCurrent ? TiTubeColors.accent(colorScheme: colorScheme) : Color.primary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)

                                if !track.artist.isEmpty {
                                    Text(verbatim: track.artist)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(width: 112, alignment: .topLeading)
                        }
                        .buttonStyle(TiTubePressStyle(scale: 0.96))
                        .contextMenu { trackContextMenu(for: track) }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    // MARK: - Featured Playlists & Mixes

    private var featuredPlaylistsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Mixes & Playlists")
                .font(.title3.weight(.bold))
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(feed.featuredPlaylists) { playlist in
                        Button {
                            TiTubeHaptics.light()
                            onOpenPlaylist(playlist)
                        } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                MusicArtworkView(
                                    url: playlist.artworkURL,
                                    seed: playlist.id,
                                    cornerRadius: 14
                                )
                                .frame(width: 148, height: 148)

                                Text(verbatim: playlist.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)

                                if let subtitle = playlist.subtitle, !subtitle.isEmpty {
                                    Text(verbatim: subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: 148, alignment: .leading)
                        }
                        .buttonStyle(TiTubePressStyle(scale: 0.96))
                        .accessibilityIdentifier("music.playlist.\(playlist.id)")
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    // MARK: - Featured Artists (Circular Avatars)

    private var featuredArtistsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Artists")
                .font(.title3.weight(.bold))
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(feed.featuredArtists) { artist in
                        Button {
                            TiTubeHaptics.light()
                            onOpenArtist(artist)
                        } label: {
                            VStack(spacing: 8) {
                                ChannelAvatarView(url: artist.avatarURL, name: artist.name, size: 84)
                                Text(verbatim: artist.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(width: 92)
                        }
                        .buttonStyle(TiTubePressStyle(scale: 0.95))
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    // MARK: - Offline / Error Card

    private func offlineOrErrorCard(message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Online catalog unavailable", systemImage: "wifi.exclamationmark")
                .font(.headline)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("Retry") {
                    Task { await loadFeed(force: true) }
                }
                .buttonStyle(.borderedProminent)

                if audioOfflineCount > 0 {
                    Button("Listen offline (\(audioOfflineCount))") {
                        onSwitchToOfflineLibrary()
                    }
                    .buttonStyle(.bordered)
                }
            }
            .controlSize(.small)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
            in: RoundedRectangle(cornerRadius: TiTubeRadius.card, style: .continuous)
        )
    }

    @ViewBuilder
    private func trackContextMenu(for track: MusicTrack) -> some View {
        Button("Play next", systemImage: "text.insert") {
            player.enqueueNext(track)
        }
        Button("Add to queue", systemImage: "text.append") {
            player.appendToQueue(track)
        }
        Divider()
        let liked = musicLibrary.isTrackLiked(videoID: track.id)
        Button(liked ? String(localized: "Remove from liked tracks") : String(localized: "Like track"), systemImage: liked ? "heart.slash" : "heart") {
            musicLibrary.toggleLike(track)
        }
        Button("Add to playlist…", systemImage: "text.badge.plus") {
            onAddTrackToPlaylist(track)
        }
        if let offline {
            if offlineIDs.contains(track.id) {
                Button("Remove download", systemImage: "trash", role: .destructive) {
                    offline.remove(videoID: track.id)
                }
            } else {
                Button("Download audio (.m4a)", systemImage: "arrow.down.circle") {
                    offline.enqueueMusic(track, automatic: false)
                }
            }
        }
    }

    private func loadFeed(force: Bool) async {
        if !force, loadedMoodID == selectedMood.id, !feed.quickPicks.isEmpty {
            return
        }
        isLoading = true
        loadError = nil
        let targetMood = selectedMood
        do {
            let loaded = try await catalog.homeFeed(mood: targetMood.id == MusicMood.all.id ? nil : targetMood)
            guard !Task.isCancelled, selectedMood.id == targetMood.id else { return }
            if loaded.quickPicks.isEmpty && loaded.featuredAlbums.isEmpty &&
                loaded.featuredPlaylists.isEmpty && loaded.featuredArtists.isEmpty {
                loadError = String(localized: "No results")
            }
            feed = loaded
            loadedMoodID = targetMood.id
        } catch {
            guard !Task.isCancelled else { return }
            loadError = String(localized: "Check your internet connection or listen to your saved tracks in the Library.")
        }
        isLoading = false
    }
}
