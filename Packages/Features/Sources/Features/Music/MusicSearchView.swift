import Core
import DesignSystem
import SwiftUI

struct MusicSearchView: View {
    let catalog: any MusicCatalog
    let musicLibrary: any MusicLibraryStore
    let player: any PlayerControlling
    let settings: PlaybackSettings
    let bottomInset: CGFloat
    let onOpenPlaylist: (MusicPlaylist) -> Void
    let onOpenArtist: (MusicArtist) -> Void
    let onOpenAlbum: (MusicAlbum) -> Void
    let onAddTrackToPlaylist: (MusicTrack) -> Void

    @State var query: String
    @State var filter: MusicSearchFilter
    @State private var lastSearch: String?
    @State private var results = CatalogResults<MusicSearchResult>(id: \.id)
    @FocusState private var fieldFocused: Bool

    @Environment(\.offlineLibrary) private var offline
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack

    private var offlineIDs: Set<String> {
        Set((offline?.musicDownloads ?? []).map(\.id))
    }

    private var tracksInResults: [MusicTrack] {
        results.items.compactMap {
            if case let .track(track) = $0 { return track }
            return nil
        }
    }

    var body: some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        VStack(spacing: 0) {
            // Embedded Search Field
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Tracks, artists, albums, playlists…", text: $query)
                    .textFieldStyle(.plain)
                    .focused($fieldFocused)
                    .submitLabel(.search)
                    .onSubmit {
                        if !trimmed.isEmpty {
                            settings.recordMusicSearch(trimmed)
                            fieldFocused = false
                        }
                    }
                    .accessibilityIdentifier("music.search.field")

                if !query.isEmpty {
                    Button {
                        query = ""
                        results.clear()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.75)
            )
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 10)

            // Filter Pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(MusicSearchFilter.allCases) { item in
                        let selected = filter == item
                        Button {
                            TiTubeHaptics.selection()
                            filter = item
                        } label: {
                            Text(LocalizedStringKey(item.rawValue))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selected ? (colorScheme == .dark ? Color.black : Color.white) : Color.primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    selected
                                        ? TiTubeColors.accent(colorScheme: colorScheme)
                                        : TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                                    in: Capsule(style: .continuous)
                                )
                        }
                        .buttonStyle(TiTubePressStyle(scale: 0.95))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }

            // Content
            if trimmed.isEmpty {
                recentSearchesContent
            } else if results.isLoading && results.items.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Searching YouTube Music…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if results.failed && results.items.isEmpty {
                ContentUnavailableView {
                    Label("Search unavailable", systemImage: "wifi.exclamationmark")
                } description: {
                    Text("Unable to load music results.")
                    let local = offline?.downloadedTracks.filter {
                        ($0.title + " " + $0.artist).localizedCaseInsensitiveContains(trimmed)
                    } ?? []
                    ForEach(local.prefix(5)) { track in
                        Button(track.title) {
                            player.playDownloadedMusic([track] + local.filter { $0.id != track.id }, shuffled: false)
                        }
                    }
                } actions: {
                    Button("Retry") {
                        Task { await runSearch(term: trimmed, activeFilter: filter, debounce: .zero) }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.bottom, bottomInset)
            } else if results.items.isEmpty {
                ContentUnavailableView(
                    "No results",
                    systemImage: "music.note",
                    description: Text("Try a different track, artist, or album.")
                )
                .padding(.bottom, bottomInset)
            } else {
                resultsList(term: trimmed)
            }
        }
        .titubeCanvasBackground()
        .navigationTitle("Music Search")
        .titubeInlineNavigationTitle()
        .onAppear {
            if query.isEmpty { fieldFocused = true }
        }
        .task(id: "\(trimmed)|\(filter.rawValue)") {
            guard !trimmed.isEmpty else {
                results.clear()
                lastSearch = nil
                return
            }
            let key = "\(trimmed)|\(filter.rawValue)"
            guard lastSearch != key else { return }
            await runSearch(term: trimmed, activeFilter: filter, debounce: .milliseconds(300))
            if !Task.isCancelled { lastSearch = key }
        }
    }

    private var recentSearchesContent: some View {
        Group {
            if settings.recentMusicSearches.isEmpty {
                ContentUnavailableView(
                    "Search music",
                    systemImage: "music.magnifyingglass",
                    description: Text("Find tracks, albums, artists, and playlists.")
                )
                .padding(.bottom, bottomInset)
            } else {
                List {
                    Section {
                        ForEach(settings.recentMusicSearches, id: \.self) { item in
                            Button {
                                query = item
                                fieldFocused = false
                            } label: {
                                Label(item, systemImage: "clock.arrow.circlepath")
                                    .foregroundStyle(.primary)
                            }
                            .swipeActions {
                                Button("Delete", role: .destructive) {
                                    settings.removeMusicSearch(item)
                                }
                            }
                        }
                    } header: {
                        HStack {
                            Text("Recent searches")
                            Spacer()
                            Button("Clear") {
                                settings.clearRecentMusicSearches()
                            }
                            .font(.caption)
                        }
                    }
                }
                .titubeCollectionListStyle()
                .contentMargins(.bottom, bottomInset, for: .scrollContent)
            }
        }
    }

    private func resultsList(term: String) -> some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                ForEach(results.items) { result in
                    resultRow(result)
                        .onAppear {
                            if result.id == results.items.last?.id, results.nextToken != nil {
                                Task {
                                    await results.more { token in
                                        try await catalog.search(term, filter: filter, token: token)
                                    }
                                }
                            }
                        }
                }

                if results.isLoading && !results.items.isEmpty {
                    ProgressView()
                        .padding(.vertical, 16)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, bottomInset + 20)
        }
    }

    @ViewBuilder
    private func resultRow(_ result: MusicSearchResult) -> some View {
        switch result {
        case let .track(track):
            MusicTrackRow(
                track: track,
                isCurrent: player.mode == .music && player.currentTrack?.id == track.id,
                isPlaying: player.isPlaying,
                isOffline: offlineIDs.contains(track.id),
                isLiked: musicLibrary.isTrackLiked(videoID: track.id),
                onPlay: {
                    dismissPlatformKeyboard()
                    settings.recordMusicSearch(query)
                    player.playMusic(track, queue: tracksInResults, startExpanded: false)
                }
            ) {
                Button("Play next", systemImage: "text.insert") { player.enqueueNext(track) }
                Button("Add to queue", systemImage: "text.append") { player.appendToQueue(track) }
                Button("Add to playlist…", systemImage: "text.badge.plus") { onAddTrackToPlaylist(track) }
                if let offline, !offlineIDs.contains(track.id) {
                    Button("Download audio (.m4a)", systemImage: "arrow.down.circle") {
                        offline.enqueueMusic(track, automatic: false)
                    }
                }
            }

        case let .album(album):
            Button {
                dismissPlatformKeyboard()
                onOpenAlbum(album)
            } label: {
                HStack(spacing: 12) {
                    MusicArtworkView(url: album.artworkURL, seed: album.id, cornerRadius: 8)
                        .frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: album.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(verbatim: "Album · \([album.artist, album.year].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

        case let .artist(artist):
            Button {
                dismissPlatformKeyboard()
                onOpenArtist(artist)
            } label: {
                HStack(spacing: 12) {
                    ChannelAvatarView(url: artist.avatarURL, name: artist.name, size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: artist.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(verbatim: artist.subtitle ?? String(localized: "Artist"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

        case let .playlist(playlist):
            Button {
                dismissPlatformKeyboard()
                onOpenPlaylist(playlist)
            } label: {
                HStack(spacing: 12) {
                    MusicArtworkView(url: playlist.artworkURL, seed: playlist.id, cornerRadius: 8)
                        .frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: playlist.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(verbatim: "Playlist · \(playlist.subtitle ?? "YouTube Music")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func runSearch(term: String, activeFilter: MusicSearchFilter, debounce: Duration) async {
        await results.reload(debounce: debounce) { token in
            try await catalog.search(term, filter: activeFilter, token: token)
        }
    }
}
