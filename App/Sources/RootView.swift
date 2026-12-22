import Core
import DesignSystem
import Features
import PlayerUI
import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    let services: AppServices
    let navigation: AppNavigationState

    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @State private var compactTab: CompactTabShell.Tab = .home
    @State private var homeChannelDestination: ChannelSummary?
    @State private var myVideosChannelDestination: ChannelSummary?
    @State private var sidebarChannelDestination: ChannelSummary?
    @State private var padChannelDestination: ChannelSummary?
    @State private var miniBottomInset: CGFloat = 83
    @State private var directLinkText = ""
    @State private var invalidDirectLink = false
    @State private var watchReporter = YouTubeWatchReporter()
    /// The track whose play was already counted, so resuming after a pause does not count it again.
    @State private var musicLink: MusicLink?
    @State private var countedMusicPlayID: String?

    private var policy: PlatformPolicy {
        #if os(macOS)
        .mac
        #else
        PlatformPolicy.resolve(isRegularHorizontalClass: horizontalSizeClass == .regular)
        #endif
    }

    private var shellWithPlayer: some View {
        @Bindable var navigation = navigation
        let player = services.player
        let library = services.library
        let catalog = services.catalog
        let google = services.googleSubscriptions
        let settings = services.settings
        let currentPolicy = policy
        let reservedHeight = PlayerOverlay.reservedHeight(
            for: player.presentation,
            mode: player.mode,
            isWide: currentPolicy.isWide || currentPolicy.usesPadBottomBar
        )

        return Group {
            if currentPolicy.usesSidebarNavigation {
                SidebarSplitShell(
                    services: services,
                    navigation: navigation,
                    reservedHeight: reservedHeight,
                    channelDestination: $sidebarChannelDestination,
                    onPromptDirectLink: {
                        directLinkText = ""
                        navigation.showDirectLinkPrompt = true
                    },
                    openDirectLink: openDirectLink
                )
            } else if currentPolicy.usesPadBottomBar {
                IPadTabShell(
                    services: services,
                    navigation: navigation,
                    reservedHeight: reservedHeight,
                    channelDestination: $padChannelDestination,
                    miniBottomInset: $miniBottomInset,
                    openDirectLink: openDirectLink
                )
            } else {
                CompactTabShell(
                    services: services,
                    navigation: navigation,
                    reservedHeight: reservedHeight,
                    tab: $compactTab,
                    homeChannelDestination: $homeChannelDestination,
                    myVideosChannelDestination: $myVideosChannelDestination,
                    miniBottomInset: $miniBottomInset,
                    openDirectLink: openDirectLink
                )
            }
        }
        .environment(\.offlineLibrary, services.offlineDownloads)
        .environment(\.remoteTVCaster, services.remoteTV)
        .environment(\.titubeLayoutMode, currentPolicy.layoutMode)
        .environment(\.platformPolicy, currentPolicy)
        .task(id: scenePhase) {
            if scenePhase == .active { await google.refresh() }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            services.setOfflineForeground(phase == .active)
            services.setRemoteTVForeground(phase == .active)
        }
        .onChange(of: player.current?.id) { _, id in
            if id != countedMusicPlayID { countedMusicPlayID = nil }
        }
        .onChange(of: player.isPlaying ? player.current : nil, initial: true) { _, video in
            if let video {
                if player.mode == .music {
                    guard countedMusicPlayID != video.id else { return }
                    countedMusicPlayID = video.id
                    services.musicLibrary.recordMusicPlay(player.currentTrack ?? MusicTrack(video: video))
                } else {
                    library.recordWatch(video)
                }
            }
        }
        .modifier(WatchReportingModifier(
            reporter: watchReporter,
            player: player,
            settings: settings,
            browserController: navigation.browserController,
            disabled: services.useTestYouTubeBrowser
        ))
        .onChange(of: settings.defaultSpeed) { _, newSpeed in
            player.setSpeed(newSpeed)
        }
        .accessibilityHidden(player.presentation == .expanded)
        .overlay {
            PlayerOverlay(
                player: player,
                viewport: navigation.playerViewport,
                playerLayer: services.nativePlayer?.playerLayer,
                webView: services.webPlayer?.view,
                catalog: catalog,
                musicCatalog: services.musicCatalog,
                library: library,
                musicLibrary: services.musicLibrary,
                offline: services.offlineDownloads,
                settings: settings,
                miniBottomInset: currentPolicy.usesSidebarNavigation ? 0 : miniBottomInset,
                onOpenChannel: { channel in
                    player.presentation = .minimized
                    if currentPolicy.usesSidebarNavigation {
                        sidebarChannelDestination = channel
                    } else if currentPolicy.usesPadBottomBar {
                        padChannelDestination = channel
                    } else {
                        switch compactTab {
                        case .home: homeChannelDestination = channel
                        case .music: homeChannelDestination = channel
                        case .myVideos: myVideosChannelDestination = channel
                        case .tv: compactTab = .home; homeChannelDestination = channel
                        }
                    }
                },
                onPictureInPictureChange: { services.nativePlayer?.isPictureInPictureActive = $0 }
            )
            .environment(\.remoteTVCaster, services.remoteTV)
            .environment(\.titubeLayoutMode, currentPolicy.layoutMode)
            .environment(\.platformPolicy, currentPolicy)
            .environment(\.openMusicLink, { link in musicLink = link })
            #if os(iOS)
            .ignoresSafeArea(.keyboard)
            #endif
        }
        .overlay(alignment: .bottom) {
            if services.offlineDownloads?.canUndoMusicRemoval == true || player.canRestoreQueue {
                HStack {
                    if let downloads = services.offlineDownloads, downloads.canUndoMusicRemoval {
                        Button("Undo removal") { downloads.undoMusicRemoval() }
                            .accessibilityIdentifier("music.undoRemoval")
                    } else {
                        Button("Restore queue") { player.restoreQueue() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .padding(.bottom, player.presentation == .expanded ? 64 : reservedHeight + miniBottomInset + 6)
            }
        }
        .sheet(item: $musicLink) { link in
            NavigationStack {
                MusicRootView(catalog: services.musicCatalog, musicLibrary: services.musicLibrary,
                              player: player, settings: settings, link: link)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { musicLink = nil } } }
            }
            .environment(\.offlineLibrary, services.offlineDownloads)
        }
    }

    private var videoIDs: [String] {
        let tabs = services.videoTabs
        let current = services.player.mode == .video ? services.player.current?.id : nil
        let priority = [current, tabs?.activeID].compactMap { $0 }
        var seen = Set<String>()
        return (priority + (tabs?.tabs.map(\.id) ?? [])).filter { seen.insert($0).inserted }
    }

    var body: some View {
        @Bindable var navigation = navigation
        let player = services.player
        let library = services.library
        let catalog = services.catalog
        let google = services.googleSubscriptions
        let settings = services.settings
        let currentPolicy = policy
        @Bindable var browser = navigation.browserController
        return shellWithPlayer
        .task(id: videoIDs) {
            guard let native = services.nativePlayer else { return }
            for id in videoIDs {
                guard !Task.isCancelled else { return }
                if let title = await catalog.originalTitle(videoID: id), !Task.isCancelled {
                    native.applyOriginalTitle(title, videoID: id)
                }
            }
        }
        .environment(\.presentTVReceiver, services.remoteTV == nil ? nil : navigation)
        .environment(\.openVideoTab, services.tabOpener)
        .environment(\.videoCache, services.videoCache)
        .sheet(item: $navigation.tvSheet) { selection in
            if let caster = services.remoteTV {
                NavigationStack {
                    TVSessionView(caster: caster, player: player, settings: settings, videos: selection.videos,
                                  fromPlayer: selection.fromPlayer, presented: true)
                }
                #if os(macOS)
                .frame(minWidth: 540, minHeight: 480)
                #endif
            }
        }
        .sheet(isPresented: $navigation.showSettings) {
            Group {
                SettingsView(catalog: catalog, library: library, settings: settings, onPlay: player.play,
                             bottomInset: 0, isEmbeddedTab: false, showImporter: $navigation.showImporter) {
                    GoogleSubscriptionSection(sync: google, musicImport: services.youTubeMusicImport) {
                        navigation.showYouTubeConnect = true
                    }
                }
                .sheet(isPresented: $navigation.showYouTubeConnect) {
                    YouTubeConnectSheet(sync: google, onConnected: { channel in
                        navigation.channelToConfirm = channel
                        navigation.showYouTubeConnect = false
                        navigation.showSettings = false
                        navigation.select(.home)
                        compactTab = .home
                    }, onSkip: { navigation.showYouTubeConnect = false })
                }
            }
            .environment(\.offlineLibrary, services.offlineDownloads)
            .environment(\.remoteTVCaster, services.remoteTV)
        }
        .sheet(item: $browser.actionVideo) { video in
            WithOriginalVideoTitle(video) { FeedVideoActionsView(video: $0, services: services) }
        }
        .onDrop(of: [.url, .plainText], isTargeted: nil) { providers in
            VideoDropHandler.handle(providers) { link in
                services.requests.open(link)
            }
        }
        .sheet(isPresented: Binding(get: { navigation.showYouTubeConnect && !navigation.showSettings },
                                    set: { navigation.showYouTubeConnect = $0 })) {
            YouTubeConnectSheet(
                sync: google,
                onConnected: { channelName in
                    navigation.channelToConfirm = channelName
                    navigation.showYouTubeConnect = false
                    navigation.select(.home)
                    compactTab = .home
                },
                onSkip: {
                    navigation.showYouTubeConnect = false
                    navigation.select(.home)
                    compactTab = .home
                }
            )
            .environment(\.platformPolicy, currentPolicy)
            .preferredColorScheme(settings.appearanceMode.colorScheme)
            .environment(\.pureBlackDarkMode, settings.pureBlackDarkMode)
        }
        .alert("Open YouTube Link", isPresented: $navigation.showDirectLinkPrompt) {
            TextField("https://youtu.be/…", text: $directLinkText)
                .titubeURLInput()
            Button("Open") {
                if openDirectLink(directLinkText) {
                    TiTubeHaptics.medium()
                    directLinkText = ""
                } else {
                    invalidDirectLink = true
                }
            }
            Button("Cancel", role: .cancel) {
                directLinkText = ""
            }
        } message: {
            Text("Paste a YouTube video URL to play it in the native player.")
        }
        .alert("Invalid Link", isPresented: $invalidDirectLink) {
            Button("OK") {}
        } message: {
            Text("This link does not point to a supported YouTube video.")
        }
        .environment(\.videoTitleCatalog, catalog)
    }

    private func openDirectLink(_ text: String) -> Bool {
        guard let link = SharedVideoLink(sharedText: text) else { return false }
        services.requests.open(link)
        return true
    }
}

private struct FeedVideoActionsView: View {
    let video: VideoSummary
    let services: AppServices
    @State private var sending = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            if sending, let caster = services.remoteTV {
                TVSessionView(caster: caster, player: services.player, settings: services.settings,
                              videos: [video], presented: true)
            } else {
                List {
                    Section {
                        Text(video.title).font(.headline)
                        if !video.channelName.isEmpty { Text(video.channelName).foregroundStyle(.secondary) }
                    }
                    if let openTab = services.tabOpener {
                        Section {
                            Button("Open in Tab", systemImage: "plus.rectangle.on.rectangle") {
                                openTab(video, inBackground: false)
                                dismiss()
                            }
                            Button("Open in Background Tab", systemImage: "rectangle.stack.badge.plus") {
                                openTab(video, inBackground: true)
                                dismiss()
                            }
                        }
                    }
                    Section {
                        let saved = services.library.isInWatchLater(videoID: video.id)
                        Button(saved ? "Remove from Watch Later" : "Watch Later", systemImage: "bookmark") {
                            services.library.setWatchLater(!saved, video: video)
                            dismiss()
                        }
                        if let offline = services.offlineDownloads {
                            if let saved = offline.savedVideos.first(where: { $0.id == video.id }) {
                                DownloadReplacementAction(saved: saved, offline: offline) { dismiss() }
                            } else {
                                Button("Download Video", systemImage: "arrow.down.circle") {
                                    offline.enqueue(video, quality: .standard)
                                    dismiss()
                                }
                                Button("Download Audio Only", systemImage: "headphones") {
                                    offline.enqueue(video, quality: .audioOnly)
                                    dismiss()
                                }
                            }
                        }
                        if services.remoteTV != nil {
                            Button("Stream to TV…", systemImage: "play.tv") { sending = true }
                        }
                    }
                }
                .navigationTitle("TiTube Actions")
                .titubeInlineNavigationTitle()
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 540, minHeight: 480)
        #endif
    }
}

private struct WatchReportingModifier: ViewModifier {
    let reporter: YouTubeWatchReporter
    let player: any PlayerControlling
    let settings: PlaybackSettings
    let browserController: YouTubeBrowserController
    let disabled: Bool

    private var taskKey: String {
        "\(player.current?.id ?? "")|\(player.isPlaying)|\(settings.syncYouTubeWatchHistory)"
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: player.current?.id) { _, _ in
                guard !disabled else { return }
                reporter.handleStateChange(
                    video: player.current,
                    position: player.position,
                    duration: player.duration,
                    isPlaying: player.isPlaying,
                    enabled: settings.syncYouTubeWatchHistory,
                    webView: browserController.webView
                )
            }
            .onChange(of: player.isPlaying) { _, playing in
                guard !disabled else { return }
                reporter.handleStateChange(
                    video: player.current,
                    position: player.position,
                    duration: player.duration,
                    isPlaying: playing,
                    enabled: settings.syncYouTubeWatchHistory,
                    webView: browserController.webView
                )
            }
            .task(id: taskKey) {
                guard !disabled,
                      settings.syncYouTubeWatchHistory,
                      player.isPlaying,
                      player.current != nil else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    guard !Task.isCancelled else { break }
                    reporter.tick(
                        video: player.current,
                        position: player.position,
                        duration: player.duration,
                        isPlaying: player.isPlaying,
                        enabled: settings.syncYouTubeWatchHistory,
                        webView: browserController.webView
                    )
                }
            }
    }
}

private enum VideoDropHandler {
    static func handle(_ providers: [NSItemProvider], onLink: @escaping @MainActor (SharedVideoLink) -> Void) -> Bool {
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, let link = SharedVideoLink(url: url) else { return }
                    Task { @MainActor in onLink(link) }
                }
                return true
            }
            if provider.canLoadObject(ofClass: String.self) {
                _ = provider.loadObject(ofClass: String.self) { text, _ in
                    guard let text, let link = SharedVideoLink(sharedText: text) else { return }
                    Task { @MainActor in onLink(link) }
                }
                return true
            }
        }
        return false
    }
}
