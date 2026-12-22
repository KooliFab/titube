import Core
import DesignSystem
import SwiftUI

public struct MusicRootView: View {
    public enum Section: String, CaseIterable, Identifiable {
        case discover = "Discover"
        case library = "My Music"

        public var id: String { rawValue }
    }

    private let catalog: any MusicCatalog
    private let musicLibrary: any MusicLibraryStore
    private let player: any PlayerControlling
    private let settings: PlaybackSettings
    private let bottomInset: CGFloat
    private let resetTrigger: Int
    private let onSettings: (() -> Void)?

    private enum Route: Hashable {
        case playlist(MusicPlaylist), artist(MusicArtist), album(MusicAlbum), library(MusicLibraryDestination)
    }
    private var route: Route?
    @State private var next: Route?
    @State private var section: Section = .discover
    @State private var showSearch = false
    @State private var searchTerm = ""
    @State private var searchFilter: MusicSearchFilter = .all
    @State private var addedTo: MusicPlaylist?
    @AccessibilityFocusState private var searchFocused: Bool
    @State private var trackForPlaylistPicker: MusicTrack?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.titubeLayoutMode) private var layoutMode

    public init(
        catalog: any MusicCatalog,
        musicLibrary: any MusicLibraryStore,
        player: any PlayerControlling,
        settings: PlaybackSettings,
        bottomInset: CGFloat,
        resetTrigger: Int = 0,
        onSettings: (() -> Void)? = nil
    ) {
        self.catalog = catalog
        self.musicLibrary = musicLibrary
        self.player = player
        self.settings = settings
        self.bottomInset = bottomInset
        self.resetTrigger = resetTrigger
        self.onSettings = onSettings
    }

    public init(catalog: any MusicCatalog, musicLibrary: any MusicLibraryStore, player: any PlayerControlling,
                settings: PlaybackSettings, link: MusicLink) {
        self.init(catalog: catalog, musicLibrary: musicLibrary, player: player, settings: settings, bottomInset: 0)
        switch link {
        case .artist(let track):
            if let id = track.artistID, !id.isEmpty {
                route = .artist(MusicArtist(id: id, name: track.artist))
            } else {
                _searchTerm = State(initialValue: track.artist)
                _searchFilter = State(initialValue: .artists)
                _showSearch = State(initialValue: true)
            }
        case .album(let track):
            if let id = track.albumID, !id.isEmpty {
                route = .album(MusicAlbum(id: id, title: track.album ?? "", artist: track.artist))
            } else {
                _searchTerm = State(initialValue: track.album ?? "")
                _searchFilter = State(initialValue: .albums)
                _showSearch = State(initialValue: true)
            }
        }
    }

    private var home: some View {
        VStack(spacing: 0) {
            if showsSectionInContent {
                sectionPicker
                    .frame(maxWidth: layoutMode.isWide ? 320 : .infinity)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
            switch section {
            case .discover:
                MusicDiscoverView(
                    catalog: catalog,
                    musicLibrary: musicLibrary,
                    player: player,
                    bottomInset: bottomInset,
                    onOpenPlaylist: { next = .playlist($0) },
                    onOpenAlbum: { next = .album($0) },
                    onOpenArtist: { next = .artist($0) },
                    onAddTrackToPlaylist: { trackForPlaylistPicker = $0 },
                    onSwitchToOfflineLibrary: {
                        TiTubeHaptics.selection()
                        section = .library
                        next = .library(.downloads)
                    }
                )
            case .library:
                MusicLibraryView(
                    musicLibrary: musicLibrary,
                    player: player,
                    settings: settings,
                    bottomInset: bottomInset,
                    onOpenPlaylist: { next = .playlist($0) },
                    onAddTrackToPlaylist: { trackForPlaylistPicker = $0 },
                    onOpenArtist: { next = .artist($0) },
                    onOpen: { next = .library($0) }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .titubeCanvasBackground()
        .navigationTitle("Music")
        .titubeInlineNavigationTitle()
    }

    public var body: some View {
        content
            .accessibilityHidden(showSearch)
            .disabled(showSearch)
            .overlay {
                if showSearch {
                    ZStack(alignment: .bottom) {
                        Color.black.opacity(0.32).ignoresSafeArea().onTapGesture { closeSearch() }
                        search
                            .clipShape(RoundedRectangle(cornerRadius: 22))
                            .padding(.top, 22)
                            .accessibilityAddTraits(.isModal)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .toolbar {
                if route == nil && !showsSectionInContent {
                    ToolbarItem(placement: .principal) { sectionPicker.frame(maxWidth: 250) }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        if showSearch { closeSearch() }
                        else { showSearch = true }
                    } label: {
                        Image(systemName: showSearch ? "xmark" : "magnifyingglass")
                    }
                    .accessibilityLabel(showSearch ? "Close" : "Search music")
                    .accessibilityIdentifier(showSearch ? "music.search.close" : "music.searchButton")
                    .accessibilityFocused($searchFocused)
                    if let onSettings {
                        Button("Settings", systemImage: "gearshape", action: onSettings)
                            .accessibilityIdentifier("navigation.settings")
                    }
                }
            }
            .navigationDestination(item: $next) { destination in
                destinationView(destination)
            }
            .sheet(item: $trackForPlaylistPicker) { track in
                AddToMusicPlaylistSheet(track: track, musicLibrary: musicLibrary, onSaved: { addedTo = $0 })
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .overlay(alignment: .bottom) {
                if let addedTo {
                    Button("View playlist") {
                        next = .playlist(addedTo)
                        self.addedTo = nil
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.bottom, bottomInset + 12)
                    .task(id: addedTo.id) {
                        do { try await Task.sleep(for: .seconds(5)) } catch { return }
                        self.addedTo = nil
                    }
                }
            }
            .onChange(of: section) { _, _ in TiTubeHaptics.selection() }
            .onChange(of: resetTrigger) { _, _ in
                next = nil
                closeSearch()
            }
    }

    private func closeSearch() {
        showSearch = false
        searchTerm = ""
        searchFilter = .all
        searchFocused = true
    }

    private func destinationView(_ destination: Route) -> MusicRootView {
        var screen = MusicRootView(catalog: catalog, musicLibrary: musicLibrary, player: player,
                                   settings: settings, bottomInset: bottomInset, resetTrigger: resetTrigger, onSettings: onSettings)
        screen.route = destination
        return screen
    }

    private var search: some View {
            MusicSearchView(
                catalog: catalog,
                musicLibrary: musicLibrary,
                player: player,
                settings: settings,
                bottomInset: bottomInset,
                onOpenPlaylist: { next = .playlist($0) },
                onOpenArtist: { next = .artist($0) },
                onOpenAlbum: { next = .album($0) },
                onAddTrackToPlaylist: { trackForPlaylistPicker = $0 },
                query: searchTerm, filter: searchFilter
            )
    }

    @ViewBuilder private var content: some View {
        switch route {
        case nil: home
        case let .library(destination): libraryScreen(destination)
        case let .playlist(playlist):
            MusicPlaylistDetailView(
                playlist: playlist,
                catalog: catalog,
                musicLibrary: musicLibrary,
                player: player,
                bottomInset: bottomInset,
                onAddTrackToPlaylist: { trackForPlaylistPicker = $0 },
                onSearch: { showSearch = true }
            )
        case let .artist(artist):
            MusicArtistDetailView(
                onSimilarArtist: { next = .artist($0) },
                artist: artist,
                catalog: catalog,
                musicLibrary: musicLibrary,
                player: player,
                bottomInset: bottomInset,
                onOpenAlbum: { next = .album($0) },
                onAddTrackToPlaylist: { trackForPlaylistPicker = $0 }
            )
        case let .album(album):
            MusicAlbumDetailView(
                onVersion: { next = .album($0) },
                onArtist: { name, id in
                    if let id, !id.isEmpty {
                        next = .artist(MusicArtist(id: id, name: name))
                    } else {
                        searchTerm = name
                        searchFilter = .artists
                        showSearch = true
                    }
                },
                album: album,
                catalog: catalog,
                musicLibrary: musicLibrary,
                player: player,
                bottomInset: bottomInset,
                onAddTrackToPlaylist: { trackForPlaylistPicker = $0 }
            )
        }
    }
    @ViewBuilder private func libraryScreen(_ destination: MusicLibraryDestination) -> some View {
        switch destination {
        case .liked, .recent:
            MusicTrackListScreen(
                kind: destination == .liked ? .liked : .recent,
                musicLibrary: musicLibrary,
                player: player,
                settings: settings,
                bottomInset: bottomInset,
                onAddTrackToPlaylist: { trackForPlaylistPicker = $0 },
                onOpenDownloads: { next = .library(.downloads) }
            )
        case .playlists:
            MusicPlaylistsScreen(
                musicLibrary: musicLibrary,
                bottomInset: bottomInset,
                onOpenPlaylist: { next = .playlist($0) }
            )
        case .manage:
            MusicDownloadManager(settings: settings, bottomInset: bottomInset)
        case .downloads:
            MusicDownloadsView(
                musicLibrary: musicLibrary,
                player: player,
                settings: settings,
                bottomInset: bottomInset,
                onOpenPlaylist: { next = .playlist($0) },
                onAddTrackToPlaylist: { trackForPlaylistPicker = $0 },
                onManage: { next = .library(.manage) }, onSearch: { showSearch = true }
            )
        }
    }

    private var showsSectionInContent: Bool { !layoutMode.isWide || dynamicTypeSize.isAccessibilitySize }

    private var sectionPicker: some View {
        Picker("Music section", selection: $section) {
            ForEach(Section.allCases) { item in
                Text(LocalizedStringKey(item.rawValue)).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("music.segment")
    }

}
