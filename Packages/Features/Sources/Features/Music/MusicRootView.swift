import Core
import DesignSystem
import SwiftUI

public struct MusicRootView: View {
    public enum Section: String, CaseIterable, Identifiable {
        case library = "Library"
        case discover = "Discover"

        public var id: String { rawValue }
    }

    private let catalog: any MusicCatalog
    private let musicLibrary: any MusicLibraryStore
    private let player: any PlayerControlling
    private let settings: PlaybackSettings
    private let bottomInset: CGFloat
    private let resetTrigger: Int

    @State private var section: Section = .library
    @State private var showSearch = false
    @State private var selectedPlaylist: MusicPlaylist?
    @State private var selectedArtist: MusicArtist?
    @State private var selectedAlbum: MusicAlbum?
    @State private var libraryDestination: MusicLibraryDestination?
    @State private var trackForPlaylistPicker: MusicTrack?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.titubeLayoutMode) private var layoutMode

    public init(
        catalog: any MusicCatalog,
        musicLibrary: any MusicLibraryStore,
        player: any PlayerControlling,
        settings: PlaybackSettings,
        bottomInset: CGFloat,
        resetTrigger: Int = 0
    ) {
        self.catalog = catalog
        self.musicLibrary = musicLibrary
        self.player = player
        self.settings = settings
        self.bottomInset = bottomInset
        self.resetTrigger = resetTrigger
    }

    public var body: some View {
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
                    onOpenPlaylist: { selectedPlaylist = $0 },
                    onOpenArtist: { selectedArtist = $0 },
                    onAddTrackToPlaylist: { trackForPlaylistPicker = $0 },
                    onSwitchToOfflineLibrary: {
                        TiTubeHaptics.selection()
                        section = .library
                        libraryDestination = .downloads
                    }
                )
            case .library:
                MusicLibraryView(
                    musicLibrary: musicLibrary,
                    player: player,
                    settings: settings,
                    bottomInset: bottomInset,
                    onOpenPlaylist: { selectedPlaylist = $0 },
                    onAddTrackToPlaylist: { trackForPlaylistPicker = $0 },
                    onOpen: { libraryDestination = $0 }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .titubeCanvasBackground()
        .navigationTitle("Music")
        .titubeInlineNavigationTitle()
        .toolbar {
            if !showsSectionInContent {
                ToolbarItem(placement: .principal) {
                    sectionPicker.frame(maxWidth: 230)
                }
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    TiTubeHaptics.light()
                    showSearch = true
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .help("Search music")
                .accessibilityLabel("Search music")
                .accessibilityIdentifier("music.searchButton")
            }
        }
        .navigationDestination(isPresented: $showSearch) {
            MusicSearchView(
                catalog: catalog,
                musicLibrary: musicLibrary,
                player: player,
                settings: settings,
                bottomInset: bottomInset,
                onOpenPlaylist: { selectedPlaylist = $0 },
                onOpenArtist: { selectedArtist = $0 },
                onOpenAlbum: { selectedAlbum = $0 },
                onAddTrackToPlaylist: { trackForPlaylistPicker = $0 }
            )
        }
        .navigationDestination(item: $libraryDestination) { destination in
            libraryScreen(destination)
        }
        .navigationDestination(item: $selectedPlaylist) { playlist in
            MusicPlaylistDetailView(
                playlist: playlist,
                catalog: catalog,
                musicLibrary: musicLibrary,
                player: player,
                bottomInset: bottomInset,
                onAddTrackToPlaylist: { trackForPlaylistPicker = $0 }
            )
        }
        .navigationDestination(item: $selectedArtist) { artist in
            MusicArtistDetailView(
                artist: artist,
                catalog: catalog,
                musicLibrary: musicLibrary,
                player: player,
                bottomInset: bottomInset,
                onOpenAlbum: { selectedAlbum = $0 },
                onAddTrackToPlaylist: { trackForPlaylistPicker = $0 }
            )
        }
        .navigationDestination(item: $selectedAlbum) { album in
            MusicAlbumDetailView(
                album: album,
                catalog: catalog,
                musicLibrary: musicLibrary,
                player: player,
                bottomInset: bottomInset,
                onAddTrackToPlaylist: { trackForPlaylistPicker = $0 }
            )
        }
        .sheet(item: $trackForPlaylistPicker) { track in
            AddToMusicPlaylistSheet(track: track, musicLibrary: musicLibrary)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .onChange(of: section) { _, _ in
            TiTubeHaptics.selection()
        }
        .onChange(of: resetTrigger) { _, _ in
            showSearch = false
            selectedPlaylist = nil
            selectedArtist = nil
            selectedAlbum = nil
            libraryDestination = nil
            section = .library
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
                onOpenDownloads: { libraryDestination = .downloads }
            )
        case .playlists:
            MusicPlaylistsScreen(
                musicLibrary: musicLibrary,
                bottomInset: bottomInset,
                onOpenPlaylist: { selectedPlaylist = $0 }
            )
        case .downloads:
            MusicDownloadsView(
                musicLibrary: musicLibrary,
                player: player,
                settings: settings,
                bottomInset: bottomInset,
                onOpenPlaylist: { selectedPlaylist = $0 },
                onAddTrackToPlaylist: { trackForPlaylistPicker = $0 }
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
