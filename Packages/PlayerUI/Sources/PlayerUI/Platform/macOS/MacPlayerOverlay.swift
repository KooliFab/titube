#if os(macOS)
import AppKit
import AVFoundation
import Core
import DesignSystem
import SwiftUI

@MainActor
struct MacPlayerOverlay: View {
    let player: any PlayerControlling
    let viewport: PlayerViewportState
    let playerLayer: AVPlayerLayer?
    let webView: NSView?
    let catalog: any VideoCatalog
    let library: (any LibraryStore)?
    let offline: (any OfflineLibrary)?
    let settings: PlaybackSettings?
    let onOpenChannel: ((ChannelSummary) -> Void)?
    let onPictureInPictureChange: (Bool) -> Void

    @State private var hudState = PlayerHUDState()
    @State private var pip = PictureInPicture()
    @State private var detailsLoader = VideoDetailsLoader()
    @State private var commentsLoader = VideoCommentsLoader()
    @State private var keyboardMonitor = MacPlayerKeyboardMonitor()
    @State private var fullscreenController = MacWindowFullscreenController()
    @State private var viewportOwner = UUID()
    @State private var miniDragOffset: CGSize = .zero
    @State private var miniDismissAlpha: Double = 1
    @State private var isDraggingMini = false
    @State private var dismissingMini = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let presentation = player.presentation
        let playingVideo = player.current
        let standbyTab = presentation == .expanded ? player.standbyTab : nil
        let video = presentation == .minimized ? playingVideo : (standbyTab?.video ?? playingVideo)
        let miniVideo = playingVideo ?? video

        GeometryReader { geometry in
            if presentation != .hidden, let video {
                let isTwoColumn = !viewport.isFullscreen && geometry.size.width >= PlayerLayout.theaterTwoColumnThreshold
                let channel = ChannelSummary(id: video.channelID, name: video.channelName)

                ZStack {
                    if presentation == .expanded {
                        expandedOverlay(
                            video: video,
                            standbyTab: standbyTab,
                            channel: channel,
                            size: geometry.size,
                            isTwoColumn: isTwoColumn
                        )
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    } else if presentation == .minimized, let miniVideo {
                        let bounds = PlayerLayout.miniBounds(
                            in: geometry.size,
                            topInset: 0,
                            bottomInset: 0,
                            isWide: true
                        )
                        let miniRect = PlayerLayout.miniRect(
                            in: geometry.size,
                            topInset: 0,
                            bottomInset: 0,
                            isWide: true,
                            corner: viewport.miniCorner
                        )
                        minimizedFloatingCard(video: miniVideo, size: miniRect.size)
                            .opacity(miniDismissAlpha)
                            .position(
                                x: miniRect.midX + miniDragOffset.width,
                                y: miniRect.midY + miniDragOffset.height
                            )
                            .highPriorityGesture(miniDragGesture(in: geometry.size, bounds: bounds, baseOrigin: miniRect.origin))
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .coordinateSpace(name: "macPlayerViewport")
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.9), value: presentation)
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.92), value: viewport.isFullscreen)
        .background {
            MacWindowObserverView { window in
                fullscreenController.attach(window: window)
            }
            .allowsHitTesting(false)
        }
        .onAppear {
            syncRuntimeAdapters(startMonitor: true)
        }
        .onDisappear {
            keyboardMonitor.stop()
            fullscreenController.detach()
            unbindViewport()
        }
        .onChange(of: reduceMotion) { _, _ in
            syncRuntimeAdapters(startMonitor: false)
        }
        .onChange(of: playerLayer != nil) { _, _ in
            syncRuntimeAdapters(startMonitor: false)
        }
        .onChange(of: video?.id, initial: true) { _, newID in
            if let newID {
                viewport.fillsScreen = false
                hudState.landscapeFill = false
                hudState.revealAndScheduleHide(reduceMotion: reduceMotion)
                detailsLoader.load(videoID: newID, catalog: catalog)
            } else {
                setFullscreen(false)
                hudState.reset()
                detailsLoader.reset()
                commentsLoader.reset()
            }
            syncHUD()
            syncPiP()
        }
        .onChange(of: standbyTab?.id) { _, _ in
            hudState.revealAndScheduleHide(reduceMotion: reduceMotion)
            syncHUD()
        }
        .onChange(of: presentation, initial: true) { _, next in
            miniDragOffset = .zero
            miniDismissAlpha = 1
            isDraggingMini = false
            dismissingMini = false
            if next == .minimized {
                setFullscreen(false)
            } else if next == .expanded {
                hudState.revealAndScheduleHide(reduceMotion: reduceMotion)
            } else {
                setFullscreen(false)
                hudState.reset()
            }
            syncHUD()
            syncPiP()
        }
        .onChange(of: player.isPlaying) { _, _ in syncHUD() }
        .onChange(of: player.isLoading) { _, _ in syncHUD() }
        .onChange(of: player.isBuffering) { _, _ in syncHUD() }
        .onChange(of: player.playbackError) { _, _ in syncHUD() }
        .onChange(of: player.usingFallback) { _, _ in syncPiP() }
    }

    @ViewBuilder
    private func expandedOverlay(
        video: VideoSummary,
        standbyTab: VideoTab?,
        channel: ChannelSummary,
        size: CGSize,
        isTwoColumn: Bool
    ) -> some View {
        ZStack {
            TiTubeColors.canvas(colorScheme: colorScheme, pureBlack: pureBlack)
                .ignoresSafeArea()

            if viewport.isFullscreen {
                videoStage(video: video, standbyTab: standbyTab, cornerRadius: 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea()
            } else {
                VStack(spacing: 0) {
                    if let tabs = player.videoTabs, tabs.tabs.count > 1 {
                        VideoTabStrip(player: player, tabs: tabs, library: library)
                            .padding(.horizontal, 20)
                            .padding(.top, 10)
                    }
                    windowedContent(
                        video: video,
                        standbyTab: standbyTab,
                        channel: channel,
                        size: size,
                        isTwoColumn: isTwoColumn
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func windowedContent(
        video: VideoSummary,
        standbyTab: VideoTab?,
        channel: ChannelSummary,
        size: CGSize,
        isTwoColumn: Bool
    ) -> some View {
        Group {
            if isTwoColumn {
                let sidebarWidth = min(376, max(320, round(size.width * 0.29)))
                let leftWidth = max(460, size.width - sidebarWidth - 60)
                let maxVideoHeight = max(280, size.height * 0.68)
                let videoHeight = min(round(leftWidth * 9 / 16), maxVideoHeight)

                HStack(alignment: .top, spacing: 20) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            videoStage(video: video, standbyTab: standbyTab, cornerRadius: PlayerLayout.theaterVideoCornerRadius)
                                .frame(height: videoHeight)
                                .shadow(color: .black.opacity(colorScheme == .dark ? 0.42 : 0.14), radius: 18, y: 8)

                            PlayerInformation(
                                video: video,
                                player: player,
                                catalog: catalog,
                                channel: channel,
                                library: library,
                                offline: offline,
                                onOpenChannel: onOpenChannel,
                                sectionMode: .detailsOnly,
                                useGridForRelated: false,
                                inlineExpandDescription: true,
                                sharedLoader: detailsLoader,
                                sharedCommentsLoader: commentsLoader
                            )
                        }
                        .padding(.bottom, 24)
                    }
                    .frame(maxWidth: .infinity)

                    ScrollView {
                        PlayerInformation(
                            video: video,
                            player: player,
                            catalog: catalog,
                            channel: channel,
                            library: library,
                            offline: offline,
                            onOpenChannel: onOpenChannel,
                            sectionMode: .relatedOnly,
                            useGridForRelated: false,
                            inlineExpandDescription: false,
                            sharedLoader: detailsLoader
                        )
                    }
                    .frame(width: sidebarWidth)
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        videoStage(video: video, standbyTab: standbyTab, cornerRadius: PlayerLayout.theaterVideoCornerRadius)
                            .aspectRatio(16.0 / 9.0, contentMode: .fit)
                            .padding(.horizontal, 20)
                            .padding(.top, 14)
                            .shadow(color: .black.opacity(colorScheme == .dark ? 0.42 : 0.14), radius: 16, y: 6)

                        PlayerInformation(
                            video: video,
                            player: player,
                            catalog: catalog,
                            channel: channel,
                            library: library,
                            offline: offline,
                            onOpenChannel: onOpenChannel,
                            sectionMode: .combined,
                            useGridForRelated: size.width >= 600,
                            inlineExpandDescription: true,
                            sharedLoader: detailsLoader,
                            sharedCommentsLoader: commentsLoader
                        )
                    }
                }
            }
        }
    }

    private func videoStage(video: VideoSummary, standbyTab: VideoTab?, cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let standbyPosition = standbyTab.map { library?.position(videoID: $0.id) ?? 0 }
        return ZStack {
            Color.black
            MacVideoSurface(
                playerLayer: playerLayer,
                webView: webView,
                useWeb: player.usingFallback,
                fillsScreen: viewport.fillsScreen
            )
            VideoHUDOverlay(
                player: player,
                video: video,
                standbyTab: standbyTab,
                standbyPosition: standbyPosition,
                pip: pip,
                hud: hudState,
                showsPiP: standbyTab == nil && playerLayer != nil && !player.usingFallback,
                isFullscreen: viewport.isFullscreen,
                safeInsets: EdgeInsets(),
                seekInterval: settings?.seekInterval ?? .ten,
                onToggleFullscreen: { setFullscreen(!viewport.isFullscreen) },
                onToggleZoom: { fill in viewport.fillsScreen = fill },
                onRetry: { player.play(video) }
            )
        }
        .clipShape(shape)
        .overlay {
            if cornerRadius > 0 {
                shape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.75)
            }
        }
    }

    private func minimizedFloatingCard(video: VideoSummary, size miniSize: CGSize) -> some View {
        let shape = RoundedRectangle(cornerRadius: PlayerLayout.miniCornerRadius, style: .continuous)
        return ZStack {
            Color.black
            MacVideoSurface(
                playerLayer: playerLayer,
                webView: webView,
                useWeb: player.usingFallback,
                fillsScreen: false
            )
            MiniControls(
                transport: player,
                video: video,
                showsTitleStrip: true,
                autoHideControlsUntilHover: true,
                onExpand: { player.expandCurrentPlayback() },
                onTogglePiP: { pip.toggle() },
                canTogglePiP: playerLayer != nil && !player.usingFallback && pip.possible
            )
        }
        .frame(width: miniSize.width, height: miniSize.height)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                colorScheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.14),
                lineWidth: 0.75
            )
        )
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.5 : 0.22), radius: 20, y: 10)
    }

    private func miniDragGesture(
        in viewportSize: CGSize,
        bounds: (size: CGSize, minX: CGFloat, maxX: CGFloat, minY: CGFloat, maxY: CGFloat),
        baseOrigin: CGPoint
    ) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named("macPlayerViewport"))
            .onChanged { value in
                guard !dismissingMini else { return }
                isDraggingMini = true
                let startedAtBottom = viewport.miniCorner.isBottom
                let rawX = baseOrigin.x + value.translation.width
                let rawY = baseOrigin.y + value.translation.height

                let clampedX: CGFloat
                if rawX < bounds.minX {
                    clampedX = bounds.minX - PlayerLayout.rubberbandDistance(bounds.minX - rawX)
                } else if rawX > bounds.maxX {
                    clampedX = bounds.maxX + PlayerLayout.rubberbandDistance(rawX - bounds.maxX)
                } else {
                    clampedX = rawX
                }

                let clampedY: CGFloat
                if rawY < bounds.minY {
                    clampedY = bounds.minY - PlayerLayout.rubberbandDistance(bounds.minY - rawY)
                    miniDismissAlpha = 1
                } else if rawY > bounds.maxY {
                    let overshoot = rawY - bounds.maxY
                    if startedAtBottom {
                        clampedY = bounds.maxY + overshoot * 0.85
                        miniDismissAlpha = max(0.28, 1 - overshoot / 140)
                    } else {
                        clampedY = bounds.maxY + PlayerLayout.rubberbandDistance(overshoot)
                        miniDismissAlpha = 1
                    }
                } else {
                    clampedY = rawY
                    miniDismissAlpha = 1
                }

                miniDragOffset = CGSize(width: clampedX - baseOrigin.x, height: clampedY - baseOrigin.y)
            }
            .onEnded { value in
                guard !dismissingMini else { return }
                isDraggingMini = false
                let startedAtBottom = viewport.miniCorner.isBottom
                let downwardOvershoot = max(0, baseOrigin.y + value.translation.height - bounds.maxY)
                let velocityY = (value.predictedEndTranslation.height - value.translation.height) * 4
                let velocityX = (value.predictedEndTranslation.width - value.translation.width) * 4

                if PlayerLayout.closesMiniFromBottom(
                    startedAtBottom: startedAtBottom,
                    downwardOvershoot: downwardOvershoot,
                    verticalVelocity: velocityY,
                    horizontalVelocity: velocityX
                ) {
                    dismissingMini = true
                    let exitY = bounds.size.height + 80
                    if reduceMotion {
                        miniDragOffset = .zero
                        miniDismissAlpha = 1
                        dismissingMini = false
                        player.close()
                    } else {
                        withAnimation(.easeOut(duration: 0.2)) {
                            miniDragOffset.height = exitY
                            miniDismissAlpha = 0
                        }
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(200))
                            miniDragOffset = .zero
                            miniDismissAlpha = 1
                            dismissingMini = false
                            player.close()
                        }
                    }
                    return
                }

                let projectedCenter = CGPoint(
                    x: baseOrigin.x + bounds.size.width / 2 + value.predictedEndTranslation.width,
                    y: baseOrigin.y + bounds.size.height / 2 + value.predictedEndTranslation.height
                )
                let targetCorner = PlayerLayout.nearestMiniCorner(
                    forProjectedCenter: projectedCenter,
                    in: viewportSize,
                    topInset: 0,
                    bottomInset: 0,
                    isWide: true
                )
                let currentOrigin = CGPoint(
                    x: baseOrigin.x + miniDragOffset.width,
                    y: baseOrigin.y + miniDragOffset.height
                )
                let newRect = PlayerLayout.miniRect(
                    in: viewportSize,
                    topInset: 0,
                    bottomInset: 0,
                    isWide: true,
                    corner: targetCorner
                )
                viewport.miniCorner = targetCorner
                miniDragOffset = CGSize(
                    width: currentOrigin.x - newRect.minX,
                    height: currentOrigin.y - newRect.minY
                )
                withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84)) {
                    miniDragOffset = .zero
                    miniDismissAlpha = 1
                }
            }
    }

    private func setFullscreen(_ enabled: Bool) {
        guard viewport.isFullscreen != enabled else { return }
        viewport.isFullscreen = enabled
        if !enabled {
            viewport.fillsScreen = false
            hudState.landscapeFill = false
        }
        fullscreenController.sync(isFullscreen: enabled)
    }

    private func syncRuntimeAdapters(startMonitor: Bool) {
        fullscreenController.onDidExitFullscreen = {
            if viewport.isFullscreen {
                viewport.isFullscreen = false
                viewport.fillsScreen = false
                hudState.landscapeFill = false
            }
        }
        bindViewport()
        let handlers = makeKeyboardHandlers()
        if startMonitor {
            keyboardMonitor.start(handlers)
        } else {
            keyboardMonitor.update(handlers)
        }
    }

    private func bindViewport() {
        viewport.bind(
            owner: viewportOwner,
            onToggleFullscreen: {
                if player.presentation == .expanded {
                    setFullscreen(!viewport.isFullscreen)
                }
            },
            onTogglePiP: {
                if playerLayer != nil && !player.usingFallback {
                    pip.toggle()
                }
            },
            onEscape: {
                if viewport.isFullscreen {
                    setFullscreen(false)
                } else if player.presentation == .expanded {
                    player.presentation = .minimized
                }
            }
        )
    }

    private func unbindViewport() {
        viewport.unbind(owner: viewportOwner)
    }

    private func makeKeyboardHandlers() -> MacPlayerKeyboardMonitor.Handlers {
        .init(
            isExpandedAndActive: { player.presentation == .expanded && (player.standbyTab != nil || player.current != nil) },
            seekStep: { settings?.seekInterval ?? .ten },
            togglePlay: {
                hudState.keepAlive(reduceMotion: reduceMotion)
                player.togglePlay()
            },
            seekBy: { delta, direction, stepSeconds in
                guard player.standbyTab == nil else { return }
                player.seek(to: max(0, player.position + delta))
                hudState.triggerSeekBurst(direction: direction, stepSeconds: stepSeconds)
                hudState.keepAlive(reduceMotion: reduceMotion)
            },
            adjustVolume: { delta in
                player.setVolume(min(1, max(0, player.volume + delta)))
                hudState.keepAlive(reduceMotion: reduceMotion)
            },
            toggleMute: {
                player.toggleMute()
                hudState.keepAlive(reduceMotion: reduceMotion)
            },
            toggleSubtitles: {
                player.setSubtitlesEnabled(!player.subtitlesEnabled)
                hudState.keepAlive(reduceMotion: reduceMotion)
            },
            toggleFullscreen: { setFullscreen(!viewport.isFullscreen) },
            togglePiP: {
                if playerLayer != nil && !player.usingFallback {
                    pip.toggle()
                }
            },
            stepSpeed: { delta in
                let all = PlaybackSpeed.allCases
                if let index = all.firstIndex(of: player.speed) {
                    let next = min(all.count - 1, max(0, index + delta))
                    player.setSpeed(all[next])
                    hudState.keepAlive(reduceMotion: reduceMotion)
                }
            },
            handleEscape: { viewport.handleEscape() }
        )
    }

    private func syncHUD() {
        let isStandby = player.presentation == .expanded && player.standbyTab != nil
        hudState.sync(
            presentation: player.presentation,
            isPlaying: isStandby ? false : player.isPlaying,
            isLoading: isStandby ? false : player.isLoading,
            isBuffering: isStandby ? false : player.isBuffering,
            hasError: isStandby ? false : (player.playbackError != nil),
            reduceMotion: reduceMotion
        )
    }

    private func syncPiP() {
        pip.onChange = onPictureInPictureChange
        pip.restore = {
            guard player.current != nil else { return false }
            player.expandCurrentPlayback()
            return true
        }
        let visible = player.presentation != .hidden && player.current != nil
        pip.attach(visible && !player.usingFallback ? playerLayer : nil)
    }
}
#endif
