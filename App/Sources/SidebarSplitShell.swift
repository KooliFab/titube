import Core
import DesignSystem
import Features
import PlayerUI
import SwiftUI
import UniformTypeIdentifiers
import YTData

/// Dedicated iPad Regular & macOS `NavigationSplitView` shell keeping the YouTube feed alive across section switches.
struct SidebarSplitShell: View {
    let services: AppServices
    let navigation: AppNavigationState
    let reservedHeight: CGFloat
    @Binding var channelDestination: ChannelSummary?
    let onPromptDirectLink: () -> Void
    let openDirectLink: (String) -> Bool

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var takeoutImporter = SettingsViewModel()
    @State private var showImportFeedback = false
    @State private var searchQuery = ""
    #if os(macOS)
    @State private var sidebarMouseDown: NSEvent?
    @State private var isDraggingWindow = false
    #endif
    @Environment(\.platformPolicy) private var policy

    var body: some View {
        @Bindable var navigation = navigation
        let library = services.library
        let catalog = services.catalog
        let player = services.player
        let settings = services.settings
        let google = services.googleSubscriptions
        let watchLaterCount = library.watchLater().count
        let offlineCount = services.offlineDownloads?.savedVideos.count ?? 0
        let activeDownloads = services.offlineDownloads?.jobs.count ?? 0
        let subscriptionCount = library.subscriptions().count

        let selectionBinding = Binding<SidebarDestination?>(
            get: { navigation.selectedDestination },
            set: { next in
                #if os(macOS)
                guard !isDraggingWindow else { return }
                #endif
                guard let next else { return }
                channelDestination = nil
                navigation.select(next)
            }
        )

        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: selectionBinding) {
                Section("Discover") {
                    sidebarRow(.home)
                    sidebarRow(.music)
                    sidebarRow(.subscriptionsFeed, badge: subscriptionCount > 0 ? subscriptionCount : nil)
                    sidebarRow(.channels)
                    sidebarRow(.search)
                }

                Section("Library") {
                    if let tabs = services.videoTabs {
                        sidebarRow(.tabs, badge: tabs.tabs.isEmpty ? nil : tabs.tabs.count)
                    }
                    if services.offlineDownloads != nil {
                        sidebarRow(.offline, badge: activeDownloads > 0 ? activeDownloads : (offlineCount > 0 ? offlineCount : nil))
                    }
                    sidebarRow(.watchLater, badge: watchLaterCount > 0 ? watchLaterCount : nil)
                    sidebarRow(.history)
                }

                if services.remoteTV?.hasReceiverActivity == true { Section { sidebarRow(.tv) } }
                if !policy.usesMacSettingsScene {
                    Section {
                        sidebarRow(.settings)
                    }
                }
            }
            .listStyle(.sidebar)
            #if os(macOS)
            .simultaneousGesture(sidebarWindowDrag)
            #endif
            .navigationTitle("TiTube")
            .navigationSplitViewColumnWidth(min: 205, ideal: 232, max: 280)
            .toolbar {
                AppToolbar(services: services, navigation: navigation)
                if policy.isDesktop {
                    ToolbarItem(placement: .primaryAction) {
                        Button(action: onPromptDirectLink) {
                            Image(systemName: "link.badge.plus")
                        }
                        .help("Open YouTube Link (⌘L)")
                        .accessibilityLabel("Open YouTube Link")
                    }
                }
            }
        } detail: {
            let isHomeActive = navigation.selectedDestination == .home
            let showHomeToolbar = isHomeActive && player.presentation != .expanded
            ZStack {
                NavigationStack {
                    YouTubeHomeView(
                        useTestPage: services.useTestYouTubeBrowser,
                        bottomInset: reservedHeight,
                        resetTrigger: navigation.homeResetTrigger,
                        preferDesktop: policy.usesDesktopYouTube,
                        showNavigationToolbar: showHomeToolbar,
                        controller: navigation.browserController,
                        channelToConfirm: $navigation.channelToConfirm,
                        onOpenDirectLink: policy.isDesktop ? nil : onPromptDirectLink,
                        onVideo: { link in services.requests.open(link) },
                        onWatchLater: { action in services.handleHomeWatchLater(action) }
                    )
                    .modifier(HomeVideoTitle(services: services, isActive: isHomeActive))
                    .navigationDestination(item: $channelDestination) { channel in
                        ChannelView(
                            channel: channel,
                            catalog: catalog,
                            library: library,
                            onPlay: player.play,
                            bottomInset: reservedHeight
                        )
                    }
                }
                .opacity(isHomeActive ? 1 : 0)
                .allowsHitTesting(isHomeActive)
                .accessibilityHidden(!isHomeActive)

                if !isHomeActive {
                    NavigationStack {
                        secondaryView(
                            destination: navigation.selectedDestination,
                            catalog: catalog,
                            library: library,
                            player: player,
                            settings: settings,
                            google: google
                        )
                        .navigationDestination(item: $channelDestination) { channel in
                            ChannelView(
                                channel: channel,
                                catalog: catalog,
                                library: library,
                                onPlay: player.play,
                                bottomInset: reservedHeight
                            )
                        }
                    }
                    .id(navigation.selectedDestination)
                }
            }
        }
        .onChange(of: services.remoteTV?.hasReceiverActivity) { _, active in
            if active != true && navigation.selectedDestination == .tv { navigation.select(.home) }
        }
        .navigationSplitViewStyle(.balanced)
        .fileImporter(
            isPresented: Binding(
                get: { navigation.showImporter && navigation.selectedDestination != .settings },
                set: { navigation.showImporter = $0 }
            ),
            allowedContentTypes: [.commaSeparatedText, .plainText]
        ) { result in
            Task {
                await takeoutImporter.importTakeoutSelection(result, into: library)
                if takeoutImporter.importMessage != nil {
                    showImportFeedback = true
                }
            }
        }
        .alert(
            takeoutImporter.importSucceeded ? "Subscriptions Imported" : "Import Failed",
            isPresented: $showImportFeedback
        ) {
            Button("OK") { takeoutImporter.importMessage = nil }
        } message: {
            Text(takeoutImporter.importMessage ?? "")
        }
    }

    #if os(macOS)
    private var sidebarWindowDrag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard let event = NSApp.currentEvent else { return }
                if event.type == .leftMouseDown {
                    // AppKit needs the original mouse-down once movement crosses the click threshold.
                    sidebarMouseDown = event
                    isDraggingWindow = false
                } else if event.type == .leftMouseDragged, let start = sidebarMouseDown,
                          hypot(value.translation.width, value.translation.height) >= 4 {
                    sidebarMouseDown = nil
                    isDraggingWindow = true
                    start.window?.performDrag(with: start)
                }
            }
            .onEnded { _ in
                sidebarMouseDown = nil
                // The list processes the same mouse-up after the gesture finishes.
                if isDraggingWindow {
                    DispatchQueue.main.async { isDraggingWindow = false }
                }
            }
    }
    #endif

    private func sidebarRow(_ destination: SidebarDestination, badge: Int? = nil) -> some View {
        NavigationLink(value: destination) {
            Label(destination.title, systemImage: destination.symbol)
        }
        .badge(badge ?? 0)
        #if os(macOS)
        .tag(destination)
        .selectionDisabled(isDraggingWindow)
        #endif
    }

    @ViewBuilder
    private func secondaryView(
        destination: SidebarDestination,
        catalog: any VideoCatalog,
        library: any LibraryStore & YouTubeSubscriptionStore,
        player: any PlayerControlling,
        settings: PlaybackSettings,
        google: YouTubeSubscriptionSync
    ) -> some View {
        @Bindable var navigation = navigation
        switch destination {
        case .home:
            EmptyView()
        case .music:
            MusicRootView(
                catalog: services.musicCatalog,
                musicLibrary: services.musicLibrary,
                player: player,
                settings: settings,
                bottomInset: reservedHeight,
                resetTrigger: navigation.musicResetTrigger
            )
        case .subscriptionsFeed:
            HomeView(
                catalog: catalog,
                library: library,
                settings: settings,
                onPlay: player.play,
                bottomInset: reservedHeight,
                onConnect: google.isConfigured ? { navigation.showYouTubeConnect = true } : nil,
                beforeRefresh: { await google.refresh() },
                onImport: { navigation.showImporter = true }
            )
        case .channels:
            SubscriptionsView(
                catalog: catalog,
                library: library,
                onPlay: player.play,
                bottomInset: reservedHeight,
                onOpenSettings: policy.usesMacSettingsScene ? nil : { navigation.select(.settings) }
            )
        case .search:
            SearchView(
                catalog: catalog,
                library: library,
                settings: settings,
                onPlay: player.play,
                onOpenDirectLink: openDirectLink,
                bottomInset: reservedHeight,
                externalQuery: $searchQuery,
                usesEmbeddedSearchBar: true,
                focusTrigger: navigation.searchFocusTrigger
            )
        case .history:
            MyVideosView(
                library: library,
                onPlay: player.play,
                onPlayDownload: services.playDownload,
                onOpenChannel: { channelDestination = $0 },
                onOpenDirectLink: policy.isDesktop ? nil : openDirectLink,
                bottomInset: reservedHeight,
                lockedSegment: .history
            )
        case .watchLater:
            MyVideosView(
                library: library,
                onPlay: player.play,
                onPlayDownload: services.playDownload,
                onOpenChannel: { channelDestination = $0 },
                onOpenDirectLink: policy.isDesktop ? nil : openDirectLink,
                bottomInset: reservedHeight,
                lockedSegment: .watchLater
            )
        case .offline:
            MyVideosView(
                library: library,
                onPlay: player.play,
                onPlayDownload: services.playDownload,
                onOpenChannel: { channelDestination = $0 },
                onOpenDirectLink: policy.isDesktop ? nil : openDirectLink,
                bottomInset: reservedHeight,
                lockedSegment: .offline
            )
        case .tv:
            if let caster = services.remoteTV {
                TVSessionView(caster: caster, player: player, settings: settings)
                    .safeAreaPadding(.bottom, reservedHeight)
            }
        case .tabs:
            if let tabs = services.videoTabs {
                VideoTabsListView(player: player, tabs: tabs, library: library, bottomInset: reservedHeight)
            }
        case .settings:
            SettingsView(
                catalog: catalog,
                library: library,
                settings: settings,
                onPlay: player.play,
                bottomInset: reservedHeight,
                isEmbeddedTab: true,
                showImporter: $navigation.showImporter
            ) {
                GoogleSubscriptionSection(sync: google, musicImport: services.youTubeMusicImport) {
                    navigation.showYouTubeConnect = true
                }
            }
        }
    }
}
