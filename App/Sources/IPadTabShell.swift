import Core
import DesignSystem
import Features
import PlayerUI
import SwiftUI

/// iPad navigation keeps the feed mounted while switching between library and receiver playback.
struct IPadTabShell: View {
    enum Tab: String, CaseIterable, Identifiable {
        case home
        case music
        case search
        case myVideos
        case tv

        var id: String { rawValue }

        var title: String {
            switch self {
            case .home: String(localized: "Videos")
            case .music: String(localized: "Music")
            case .search: String(localized: "Search")
            case .myVideos: String(localized: "Library")
            case .tv: String(localized: "TV")
            }
        }

        var symbol: String {
            switch self {
            case .home: "play.rectangle"
            case .music: "music.note"
            case .search: "magnifyingglass"
            case .myVideos: "books.vertical"
            case .tv: "tv"
            }
        }

        var selectedSymbol: String {
            switch self {
            case .home: "play.rectangle.fill"
            case .music: "music.note"
            case .search: "magnifyingglass"
            case .myVideos: "books.vertical.fill"
            case .tv: "tv.fill"
            }
        }

        var accessibilityID: String {
            switch self {
            case .home: "ipad.tab.home"
            case .music: "ipad.tab.music"
            case .search: "ipad.tab.search"
            case .myVideos: "ipad.tab.myVideos"
            case .tv: "ipad.tab.tv"
            }
        }
    }

    let services: AppServices
    let navigation: AppNavigationState
    let reservedHeight: CGFloat
    @Binding var channelDestination: ChannelSummary?
    @Binding var miniBottomInset: CGFloat
    let openDirectLink: (String) -> Bool

    @State private var selectedTab: Tab = .home
    @State private var searchQuery = ""
    @State private var bottomBarContentHeight: CGFloat = 74
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.platformPolicy) private var policy

    private var contentBottomInset: CGFloat {
        reservedHeight + bottomBarContentHeight
    }

    var body: some View {
        @Bindable var navigation = navigation
        let library = services.library
        let catalog = services.catalog
        let player = services.player
        let settings = services.settings
        let isHomeActive = selectedTab == .home

        ZStack {
            NavigationStack {
                YouTubeHomeView(
                    useTestPage: services.useTestYouTubeBrowser,
                    bottomInset: contentBottomInset,
                    resetTrigger: navigation.homeResetTrigger,
                    preferDesktop: policy.usesDesktopYouTube,
                    showNavigationToolbar: false,
                    hideNavigationBar: false,
                    controller: navigation.browserController,
                    channelToConfirm: $navigation.channelToConfirm,
                    onOpenDirectLink: nil,
                    onVideo: { link in services.requests.open(link) },
                    onWatchLater: { action in services.handleHomeWatchLater(action) }
                )
                .titubeCanvasBackground()
                .navigationTitle("Videos")
                .titubeInlineNavigationTitle()
                .toolbar { AppToolbar(services: services, navigation: navigation) }
                .navigationDestination(item: $channelDestination) { channel in
                    ChannelView(
                        channel: channel,
                        catalog: catalog,
                        library: library,
                        onPlay: player.play,
                        bottomInset: contentBottomInset
                    )
                }
            }
            .opacity(isHomeActive ? 1 : 0)
            .allowsHitTesting(isHomeActive)
            .accessibilityHidden(!isHomeActive)

            if !isHomeActive {
                NavigationStack {
                    secondaryTabView(
                        tab: selectedTab,
                        catalog: catalog,
                        library: library,
                        player: player,
                        settings: settings
                    )
                    .toolbar { AppToolbar(services: services, navigation: navigation) }
                    .navigationDestination(item: $channelDestination) { channel in
                        ChannelView(
                            channel: channel,
                            catalog: catalog,
                            library: library,
                            onPlay: player.play,
                            bottomInset: contentBottomInset
                        )
                    }
                }
                .id(selectedTab)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            GeometryReader { barGeo in
                let safeBottom = barGeo.safeAreaInsets.bottom
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    bottomBar(safeBottom: safeBottom)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear {
                    updateMiniBottomInset(safeBottom: safeBottom)
                }
                .onChange(of: safeBottom) { _, next in
                    updateMiniBottomInset(safeBottom: next)
                }
                .onChange(of: bottomBarContentHeight) { _, _ in
                    updateMiniBottomInset(safeBottom: safeBottom)
                }
            }
            #if os(iOS)
            .ignoresSafeArea(.keyboard)
            #endif
        }
        .onChange(of: services.remoteTV?.hasReceiverActivity) { _, active in
            if active != true && selectedTab == .tv { selectTab(.home) }
        }
        .onChange(of: navigation.selectedDestination) { _, destination in
            syncFromNavigationDestination(destination)
        }
    }

    private func bottomBar(safeBottom: CGFloat) -> some View {
        let pillShape = Capsule(style: .continuous)

        return HStack(spacing: 4) {
            ForEach(Tab.allCases.filter { $0 != .tv || services.remoteTV?.hasReceiverActivity == true }) { tab in
                let isSelected = selectedTab == tab
                Button {
                    selectTab(tab)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: isSelected ? tab.selectedSymbol : tab.symbol)
                            .font(.system(size: 18, weight: isSelected ? .semibold : .medium))
                            .symbolRenderingMode(.hierarchical)
                        Text(tab.title)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? TiTubeColors.accent(colorScheme: colorScheme) : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background {
                        if isSelected {
                            pillShape
                                .fill(TiTubeColors.accent(colorScheme: colorScheme).opacity(colorScheme == .dark ? 0.22 : 0.14))
                        }
                    }
                    .contentShape(pillShape)
                }
                .buttonStyle(.plain)
                #if os(iOS)
                .hoverEffect(.highlight)
                #endif
                .accessibilityLabel(tab.title)
                .accessibilityIdentifier(tab.accessibilityID)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(5)
        .titubeGlass(cornerRadius: 30)
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.14),
            radius: 16,
            y: 6
        )
        .frame(maxWidth: 560)
        .padding(.horizontal, 16)
        .padding(.bottom, max(safeBottom > 0 ? 4 : 12, 4))
        .background {
            GeometryReader { barProxy in
                Color.clear
                    .onAppear {
                        let height = barProxy.size.height
                        if height > 20, abs(bottomBarContentHeight - height) > 0.5 {
                            bottomBarContentHeight = height
                        }
                    }
                    .onChange(of: barProxy.size.height) { _, next in
                        if next > 20, abs(bottomBarContentHeight - next) > 0.5 {
                            bottomBarContentHeight = next
                        }
                    }
            }
        }
        #if os(iOS)
        .ignoresSafeArea(.keyboard)
        #endif
    }

    @ViewBuilder
    private func secondaryTabView(
        tab: Tab,
        catalog: any VideoCatalog,
        library: any LibraryStore & YouTubeSubscriptionStore,
        player: any PlayerControlling,
        settings: PlaybackSettings
    ) -> some View {
        @Bindable var navigation = navigation
        switch tab {
        case .home:
            EmptyView()
        case .music:
            MusicRootView(
                catalog: services.musicCatalog,
                musicLibrary: services.musicLibrary,
                player: player,
                settings: settings,
                bottomInset: contentBottomInset,
                resetTrigger: navigation.musicResetTrigger
            )
        case .search:
            SearchView(
                catalog: catalog,
                library: library,
                settings: settings,
                onPlay: { video in
                    dismissPlatformKeyboard()
                    player.play(video)
                },
                onOpenDirectLink: openDirectLink,
                bottomInset: contentBottomInset,
                externalQuery: $searchQuery,
                usesEmbeddedSearchBar: true,
                focusTrigger: navigation.searchFocusTrigger
            )
        case .myVideos:
            MyVideosView(
                library: library,
                onPlay: player.play,
                onPlayDownload: services.playDownload,
                onOpenChannel: { channelDestination = $0 },
                onOpenDirectLink: openDirectLink,
                bottomInset: contentBottomInset
            )
        case .tv:
            if let caster = services.remoteTV {
                TVSessionView(caster: caster, player: player, settings: settings)
                    .safeAreaPadding(.bottom, contentBottomInset)
            }
        }
    }

    private func selectTab(_ tab: Tab) {
        TiTubeHaptics.selection()
        channelDestination = nil
        if tab == .home && selectedTab == .home {
            navigation.homeResetTrigger += 1
            return
        }
        if tab == .music && selectedTab == .music {
            navigation.musicResetTrigger += 1
            return
        }
        if tab == .search && selectedTab == .search {
            navigation.searchFocusTrigger += 1
            return
        }
        if tab != .search {
            dismissPlatformKeyboard()
        }
        selectedTab = tab
        switch tab {
        case .home: navigation.selectedDestination = .home
        case .music: navigation.selectedDestination = .music
        case .search:
            navigation.searchFocusTrigger += 1
            navigation.selectedDestination = .search
        case .myVideos: navigation.selectedDestination = .watchLater
        case .tv: navigation.selectedDestination = .tv
        }
    }

    private func syncFromNavigationDestination(_ destination: SidebarDestination) {
        switch destination {
        case .home:
            selectedTab = .home
        case .music:
            selectedTab = .music
        case .search:
            selectedTab = .search
        case .watchLater, .history, .offline:
            selectedTab = .myVideos
        case .tv:
            selectedTab = .tv
        case .settings:
            navigation.showSettings = true
        case .subscriptionsFeed, .channels, .tabs:
            break
        }
    }

    private func updateMiniBottomInset(safeBottom: CGFloat) {
        let measured = bottomBarContentHeight + safeBottom
        if abs(miniBottomInset - measured) > 0.5 {
            miniBottomInset = measured
        }
    }
}
