import Core
import DesignSystem
import Features
import PlayerUI
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Compact navigation adds the receiver destination while a TV session is active.
struct CompactTabShell: View {
    enum Tab { case home, music, myVideos, tv }

    let services: AppServices
    let navigation: AppNavigationState
    let reservedHeight: CGFloat
    @Binding var tab: Tab
    @Binding var homeChannelDestination: ChannelSummary?
    @Binding var myVideosChannelDestination: ChannelSummary?
    @Binding var miniBottomInset: CGFloat
    let openDirectLink: (String) -> Bool

    var body: some View {
        @Bindable var navigation = navigation
        let player = services.player
        let library = services.library
        let catalog = services.catalog
        let settings = services.settings

        let tabSelection = Binding<Tab>(
            get: { tab },
            set: { next in
                if next == .home && tab == .home {
                    navigation.homeResetTrigger += 1
                } else if next == .music && tab == .music {
                    navigation.musicResetTrigger += 1
                }
                tab = next
            }
        )

        TabView(selection: tabSelection) {
            NavigationStack {
                YouTubeHomeView(
                    useTestPage: services.useTestYouTubeBrowser,
                    bottomInset: reservedHeight,
                    resetTrigger: navigation.homeResetTrigger,
                    preferDesktop: false,
                    showNavigationToolbar: false,
                    hideNavigationBar: false,
                    controller: navigation.browserController,
                    channelToConfirm: $navigation.channelToConfirm,
                    onOpenDirectLink: nil,
                    onVideo: { link in services.requests.open(link) },
                    onWatchLater: { action in services.handleHomeWatchLater(action) }
                )
                .modifier(HomeVideoTitle(services: services, isActive: tab == .home))
                .toolbar { AppToolbar(services: services, navigation: navigation) }
                .navigationDestination(item: $homeChannelDestination) { channel in
                    ChannelView(
                        channel: channel,
                        catalog: catalog,
                        library: library,
                        onPlay: player.play,
                        bottomInset: reservedHeight
                    )
                }
            }
            .tabItem { Label("Videos", systemImage: "play.rectangle") }
            .tag(Tab.home)

            NavigationStack {
                MusicRootView(
                    catalog: services.musicCatalog,
                    musicLibrary: services.musicLibrary,
                    player: player,
                    settings: settings,
                    bottomInset: reservedHeight,
                    resetTrigger: navigation.musicResetTrigger,
                    onSettings: { navigation.showSettings = true }
                )
                .toolbar { AppToolbar(services: services, navigation: navigation, isMusic: true) }
            }
            .tabItem { Label("Music", systemImage: "music.note") }
            .tag(Tab.music)

            NavigationStack {
                MyVideosView(
                    library: library,
                    onPlay: player.play,
                    onPlayDownload: services.playDownload,
                    onOpenChannel: { myVideosChannelDestination = $0 },
                    onOpenDirectLink: openDirectLink,
                    bottomInset: reservedHeight
                )
                .toolbar { AppToolbar(services: services, navigation: navigation) }
                .navigationDestination(item: $myVideosChannelDestination) { channel in
                    ChannelView(
                        channel: channel,
                        catalog: catalog,
                        library: library,
                        onPlay: player.play,
                        bottomInset: reservedHeight
                    )
                }
            }
            .tabItem { Label("Library", systemImage: "books.vertical") }
            .tag(Tab.myVideos)

            if let caster = services.remoteTV, caster.hasReceiverActivity {
                NavigationStack {
                    TVSessionView(caster: caster, player: player, settings: settings)
                        .safeAreaPadding(.bottom, reservedHeight)
                        .toolbar { AppToolbar(services: services, navigation: navigation) }
                }
                .tabItem { Label("TV", systemImage: "tv") }
                .tag(Tab.tv)
            }
        }
        .onChange(of: services.remoteTV?.hasReceiverActivity) { _, active in
            if active != true && tab == .tv { tab = .home }
        }
        #if os(iOS)
        .background {
            TabBarProbe { miniBottomInset = $0 }
        }
        #endif
    }
}

#if os(iOS)
private struct TabBarProbe: UIViewRepresentable {
    var update: (CGFloat) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView(frame: .zero)
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.report = update
        view.measure()
    }

    final class ProbeView: UIView {
        var report: ((CGFloat) -> Void)?
        private var lastHeight: CGFloat?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            measure()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            measure()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            measure()
        }

        func measure() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let window else { return }
                let fallback = window.safeAreaInsets.bottom + 49
                let measured = visibleTabBar(in: window).map {
                    window.bounds.maxY - $0.convert($0.bounds, to: window).minY
                }
                let height = measured.flatMap { range in (25...150).contains(range) ? range : nil } ?? fallback
                guard lastHeight != height else { return }
                lastHeight = height
                report?(height)
            }
        }

        private func visibleTabBar(in view: UIView) -> UITabBar? {
            if let bar = view as? UITabBar, !bar.bounds.isEmpty {
                return bar
            }
            return view.subviews.lazy
                .filter { !$0.isHidden && $0.alpha > 0.01 }
                .compactMap { [self] in visibleTabBar(in: $0) }
                .first
        }
    }
}
#endif
