#if os(iOS) || os(macOS)
import AVFoundation
import Core
import DesignSystem
import SwiftUI
#if os(iOS)
import UIKit
public typealias PlatformPlayerView = UIView
#elseif os(macOS)
import AppKit
public typealias PlatformPlayerView = NSView
#endif

/// Thin public facade delegating to the platform-appropriate player shell (`PlayerContainer` on iOS/iPadOS, `MacPlayerOverlay` on macOS).
@MainActor
public struct PlayerOverlay: View {
    private let player: any PlayerControlling
    private let viewport: PlayerViewportState
    private let playerLayer: AVPlayerLayer?
    private let webView: PlatformPlayerView?
    private let catalog: any VideoCatalog
    private let musicCatalog: (any MusicCatalog)?
    private let library: (any LibraryStore)?
    private let musicLibrary: (any MusicLibraryStore)?
    private let offline: (any OfflineLibrary)?
    private let settings: PlaybackSettings?
    private let miniBottomInset: CGFloat
    private let onOpenChannel: ((ChannelSummary) -> Void)?
    private let onPictureInPictureChange: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pureBlackDarkMode) private var pureBlackDarkMode
    #if os(iOS)
    @Environment(\.presentTVReceiver) private var presentTVReceiver
    @Environment(\.remoteTVCaster) private var remoteTV
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    public init(
        player: any PlayerControlling,
        viewport: PlayerViewportState = PlayerViewportState(),
        playerLayer: AVPlayerLayer? = nil,
        webView: PlatformPlayerView? = nil,
        catalog: any VideoCatalog,
        musicCatalog: (any MusicCatalog)? = nil,
        library: (any LibraryStore)? = nil,
        musicLibrary: (any MusicLibraryStore)? = nil,
        offline: (any OfflineLibrary)? = nil,
        settings: PlaybackSettings? = nil,
        miniBottomInset: CGFloat,
        onOpenChannel: ((ChannelSummary) -> Void)? = nil,
        onPictureInPictureChange: @escaping (Bool) -> Void = { _ in }
    ) {
        self.player = player
        self.viewport = viewport
        self.playerLayer = playerLayer
        self.webView = webView
        self.catalog = catalog
        self.musicCatalog = musicCatalog
        self.library = library
        self.musicLibrary = musicLibrary
        self.offline = offline
        self.settings = settings
        self.miniBottomInset = miniBottomInset
        self.onOpenChannel = onOpenChannel
        self.onPictureInPictureChange = onPictureInPictureChange
    }

    public static func reservedHeight(
        for presentation: PlayerPresentation,
        mode: PlaybackMode = .video,
        isWide: Bool = false
    ) -> CGFloat {
        if mode == .music {
            return presentation == .minimized ? 76 : 0
        }
        return PlayerLayout.reservedHeight(for: presentation, isWide: isWide)
    }

    public var body: some View {
        let isMusicMode = player.mode == .music
        let presentation = player.presentation
        let currentTrack: Core.MusicTrack? = player.currentTrack ?? player.current.map { Core.MusicTrack(video: $0) }

        ZStack(alignment: .bottom) {
            #if os(iOS)
            let playingVideo = isMusicMode ? nil : player.current
            let activeStandby = isMusicMode ? nil : player.standbyTab
            let isStandby = presentation == .expanded && activeStandby != nil
            let video = isMusicMode ? nil : (presentation == .minimized ? playingVideo : (activeStandby?.video ?? playingVideo))
            let standbyPosition = isStandby ? (activeStandby.flatMap { library?.position(videoID: $0.id) } ?? 0) : nil
            let videoPresentation: PlayerPresentation = isMusicMode ? .hidden : presentation
            let channel = ChannelSummary(id: video?.channelID ?? "", name: video?.channelName ?? "")
            let isRegular = TiTubeDevice.isPad && horizontalSizeClass == .regular
            GeometryReader { geometry in
                let isCompactLandscapeExpanded = !isRegular && videoPresentation == .expanded && geometry.size.width > geometry.size.height
                OverlayBridge(
                    player: player,
                    viewport: viewport,
                    video: video,
                    miniVideo: playingVideo ?? video,
                    standbyTab: isStandby ? activeStandby : nil,
                    standbyPosition: standbyPosition,
                    presentation: videoPresentation,
                    isPlaying: isStandby ? false : player.isPlaying,
                    usingFallback: player.usingFallback,
                    playerLayer: isMusicMode ? nil : playerLayer,
                    webView: isMusicMode ? nil : webView,
                    catalog: catalog,
                    miniBottomInset: miniBottomInset,
                    isLoading: isStandby ? false : player.isLoading,
                    isBuffering: isStandby ? false : player.isBuffering,
                    playbackError: isStandby ? nil : player.playbackError,
                    channel: channel,
                    library: library,
                    offline: offline,
                    seekInterval: settings?.seekInterval ?? .ten,
                    autoPiP: settings?.autoPiP ?? true,
                    pureBlackDarkMode: pureBlackDarkMode,
                    remoteTV: remoteTV,
                    presentTVReceiver: presentTVReceiver,
                    onOpenChannel: onOpenChannel,
                    onPictureInPictureChange: onPictureInPictureChange,
                    reduceMotion: reduceMotion
                )
                .contentShape(.interaction, PlayerHitShape(
                    presentation: videoPresentation,
                    topInset: CGFloat(viewport.miniTopInset),
                    inset: miniBottomInset,
                    isRegularWidth: isRegular,
                    useLargeMini: TiTubeDevice.isPad,
                    miniCorner: viewport.miniCorner
                ))
                .allowsHitTesting(videoPresentation != .hidden)
                .accessibilityHidden(videoPresentation == .hidden)
                .statusBarHidden(isCompactLandscapeExpanded)
                .persistentSystemOverlays(isCompactLandscapeExpanded ? .hidden : .automatic)
            }
            .ignoresSafeArea()
            #elseif os(macOS)
            if !isMusicMode {
                MacPlayerOverlay(
                    player: player,
                    viewport: viewport,
                    playerLayer: playerLayer,
                    webView: webView,
                    catalog: catalog,
                    library: library,
                    offline: offline,
                    settings: settings,
                    onOpenChannel: onOpenChannel,
                    onPictureInPictureChange: onPictureInPictureChange
                )
            }
            #endif

            if isMusicMode, let currentTrack, presentation != .hidden {
                if presentation == .expanded {
                    MusicFullPlayerView(
                        player: player,
                        track: currentTrack,
                        playerLayer: playerLayer,
                        webView: webView,
                        musicCatalog: musicCatalog,
                        musicLibrary: musicLibrary,
                        offline: offline,
                        settings: settings
                    )
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                } else if presentation == .minimized {
                    MusicMiniPlayerBar(
                        player: player,
                        track: currentTrack,
                        musicLibrary: musicLibrary,
                        offline: offline,
                        bottomInset: miniBottomInset
                    )
                    .ignoresSafeArea(.container, edges: .bottom)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.9), value: presentation)
    }
}

#if os(iOS)
private struct PlayerHitShape: Shape {
    let presentation: PlayerPresentation
    let topInset: CGFloat
    let inset: CGFloat
    let isRegularWidth: Bool
    let useLargeMini: Bool
    let miniCorner: MiniPlayerCorner

    func path(in rect: CGRect) -> Path {
        switch presentation {
        case .hidden: return Path()
        case .expanded: return Path(rect)
        case .minimized:
            let layout = PlayerFrames(
                size: rect.size,
                topInset: topInset,
                bottomInset: inset,
                progress: 1,
                isRegularWidth: isRegularWidth,
                useLargeMini: useLargeMini,
                miniCorner: miniCorner
            )
            return Path(layout.tray.offsetBy(dx: rect.minX, dy: rect.minY))
        }
    }
}

struct OverlayBridge: UIViewControllerRepresentable {
    let player: any PlayerControlling
    var viewport: PlayerViewportState = PlayerViewportState()
    let video: VideoSummary?
    var miniVideo: VideoSummary? = nil
    var standbyTab: VideoTab? = nil
    var standbyPosition: TimeInterval? = nil
    let presentation: PlayerPresentation
    var isPlaying: Bool = false
    let usingFallback: Bool
    let playerLayer: AVPlayerLayer?
    let webView: UIView?
    let catalog: any VideoCatalog
    let miniBottomInset: CGFloat
    let isLoading: Bool
    var isBuffering: Bool = false
    let playbackError: String?
    let channel: ChannelSummary
    var library: (any LibraryStore)? = nil
    var offline: (any OfflineLibrary)? = nil
    var seekInterval: SeekInterval = .ten
    var autoPiP: Bool = true
    var pureBlackDarkMode: Bool = false
    var remoteTV: (any RemoteTVCasting)?
    var presentTVReceiver: (any TVReceiverPresenting)?
    var onOpenChannel: ((ChannelSummary) -> Void)? = nil
    let onPictureInPictureChange: (Bool) -> Void
    let reduceMotion: Bool

    func makeUIViewController(context: Context) -> PlayerContainer {
        PlayerContainer()
    }

    func updateUIViewController(_ controller: PlayerContainer, context: Context) {
        controller.apply(self)
    }

    static func dismantleUIViewController(_ controller: PlayerContainer, coordinator: ()) {
        controller.tearDown()
    }
}
#endif
#endif
