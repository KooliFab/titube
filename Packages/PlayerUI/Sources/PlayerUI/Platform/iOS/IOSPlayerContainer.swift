#if os(iOS)
import AVKit
import Core
import DesignSystem
import SwiftUI
import UIKit

/// UIKit handles hit testing and arbitration between the sheet and the recommendations scroll.
private final class OverlayViewport: UIView {
    let backdrop = UIView()
    let shadowContainer = UIView()
    let tray = UIView()

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        !shadowContainer.isHidden && shadowContainer.frame.contains(point) && super.point(inside: point, with: event)
    }
}

final class PlayerContainer: UIViewController, UIGestureRecognizerDelegate {
    private let viewport = OverlayViewport()
    private var backdrop: UIView { viewport.backdrop }
    private var shadowContainer: UIView { viewport.shadowContainer }
    private var tray: UIView { viewport.tray }
    private let miniMaterial = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    let surface = VideoSurface()
    let scroll = UIScrollView()
    private let sidebarScroll = UIScrollView()
    private let mini = UIHostingController(rootView: AnyView(EmptyView()))
    private let hudHost = UIHostingController(rootView: AnyView(EmptyView()))
    private let information = UIHostingController(rootView: AnyView(EmptyView()))
    private let sidebarInformation = UIHostingController(rootView: AnyView(EmptyView()))
    private let tabStripHost = UIHostingController(rootView: AnyView(EmptyView()))
    /// Height of the band above the video that holds the tab strip on iPad.
    private static let tabStripHeight: CGFloat = 52
    private weak var observedTabs: VideoTabs?
    private let detailsLoader = VideoDetailsLoader()
    private let commentsLoader = VideoCommentsLoader()
    private let pip = PictureInPicture()
    private let hudState = PlayerHUDState()
    private let viewportOwner = UUID()
    private var model: OverlayBridge?

    private var isRegularFullscreen = false
    private var lastAppliedMode: PlayerExpandedMode?
    private var progress: CGFloat = 0
    private var progressVelocity: CGFloat = 0
    private var miniDragOffset: CGSize = .zero
    private var dragStart: PlayerPresentation?
    private var dragOrigin: CGFloat = 0
    private var miniDragging = false
    private var miniDragStartedAtBottom = false
    private var dismissingMini = false
    private var animation: CADisplayLink?
    private var lastFrameTimestamp: CFTimeInterval = 0
    private var animationTarget: CGFloat = 0
    private var animateOpening = false
    private var foregroundObserver: NSObjectProtocol?
    private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan))
    private lazy var tapMiniVideo = UITapGestureRecognizer(target: self, action: #selector(expand))

    private var isPad: Bool {
        traitCollection.userInterfaceIdiom == .pad
    }

    private var isRegularWidth: Bool {
        isPad && traitCollection.horizontalSizeClass == .regular
    }

    override var prefersStatusBarHidden: Bool {
        guard let model, model.presentation == .expanded, frames.isFullscreen else { return false }
        return !hudState.showsChrome
    }

    override var prefersHomeIndicatorAutoHidden: Bool {
        guard let model, model.presentation == .expanded else { return false }
        return frames.isFullscreen
    }

    override func loadView() {
        view = viewport
        viewport.backgroundColor = .clear
        viewport.isOpaque = false
        viewport.clipsToBounds = true

        backdrop.backgroundColor = .black
        backdrop.alpha = 0
        backdrop.isUserInteractionEnabled = false
        viewport.addSubview(backdrop)

        shadowContainer.isHidden = true
        shadowContainer.backgroundColor = .clear
        shadowContainer.layer.shadowColor = UIColor.black.cgColor
        shadowContainer.layer.shadowOffset = CGSize(width: 0, height: 6)
        shadowContainer.layer.shadowRadius = 16
        shadowContainer.layer.shadowOpacity = 0
        viewport.addSubview(shadowContainer)

        tray.clipsToBounds = true
        tray.layer.cornerCurve = .continuous
        tray.backgroundColor = .systemGroupedBackground
        shadowContainer.addSubview(tray)

        miniMaterial.alpha = 0
        miniMaterial.isUserInteractionEnabled = false
        tray.addSubview(miniMaterial)

        surface.backgroundColor = .black
        surface.clipsToBounds = true
        surface.layer.cornerCurve = .continuous
        tray.addSubview(surface)
        tapMiniVideo.delegate = self
        surface.addGestureRecognizer(tapMiniVideo)

        configureScroll(scroll, hosting: information)
        configureScroll(sidebarScroll, hosting: sidebarInformation)

        embed(hudHost, in: tray)
        hudHost.view.clipsToBounds = true
        hudHost.view.layer.cornerCurve = .continuous
        embed(mini, in: tray)
        embed(tabStripHost, in: tray)
        for host in [mini, hudHost, information, sidebarInformation, tabStripHost] { host.safeAreaRegions = [] }

        pan.delegate = self
        pan.maximumNumberOfTouches = 1
        shadowContainer.addGestureRecognizer(pan)
        scroll.panGestureRecognizer.require(toFail: pan)
        sidebarScroll.panGestureRecognizer.require(toFail: pan)
        tapMiniVideo.require(toFail: pan)
        hudState.onVisibilityChange = { [weak self] in
            self?.setNeedsStatusBarUpdate()
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitHorizontalSizeClass.self]) { (self: PlayerContainer, _) in
            if !self.isRegularWidth {
                self.isRegularFullscreen = false
                self.model?.viewport.isFullscreen = false
            }
            self.updateTrayColors()
            self.refreshHostedContentIfNeeded()
            self.view.setNeedsLayout()
        }

        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let model = self.model, model.presentation == .expanded else { return }
                self.hudState.revealAndScheduleHide(reduceMotion: model.reduceMotion)
            }
        }
    }

    private func configureScroll(_ scrollView: UIScrollView, hosting host: UIHostingController<AnyView>) {
        tray.addSubview(scrollView)
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.scrollsToTop = false
        scrollView.alwaysBounceVertical = true
        scrollView.backgroundColor = .clear

        embed(host, in: scrollView)
        host.sizingOptions = .intrinsicContentSize
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            host.view.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor)
        ])
    }

    private func embed(_ host: UIHostingController<AnyView>, in container: UIView) {
        addChild(host)
        host.view.backgroundColor = .clear
        container.addSubview(host.view)
        host.didMove(toParent: self)
    }

    private func bindViewport(_ viewportState: PlayerViewportState) {
        viewportState.bind(
            owner: viewportOwner,
            onToggleFullscreen: { [weak self] in
                guard let self, self.model?.presentation == .expanded else { return }
                self.toggleFullscreenMode()
            },
            onTogglePiP: { [weak self] in
                self?.pip.toggle()
            },
            onEscape: { [weak self] in
                guard let self, let model = self.model else { return }
                if self.isRegularWidth && self.isRegularFullscreen {
                    self.toggleFullscreenMode()
                } else if model.presentation == .expanded {
                    model.player.presentation = .minimized
                }
            }
        )
    }

    func apply(_ new: OverlayBridge) {
        loadViewIfNeeded()
        let previous = model
        if let previousViewport = previous?.viewport, previousViewport !== new.viewport {
            previousViewport.unbind(owner: viewportOwner)
        }
        model = new
        bindViewport(new.viewport)
        surface.attach(playerLayer: new.playerLayer, webView: new.webView, useWeb: new.usingFallback)
        pip.setAutoStart(new.autoPiP)
        pip.onChange = new.onPictureInPictureChange
        pip.restore = { [weak self] in
            guard let player = self?.model?.player, player.current != nil else { return false }
            player.expandCurrentPlayback()
            return true
        }
        let visible = new.presentation != .hidden && (new.video != nil || new.miniVideo != nil)
        pip.attach(visible && !new.usingFallback && (new.miniVideo ?? new.video) != nil ? new.playerLayer : nil)

        guard visible, let video = new.video ?? new.miniVideo else {
            stopAnimation()
            hudState.reset()
            detailsLoader.reset()
            commentsLoader.reset()
            isRegularFullscreen = false
            new.viewport.isFullscreen = false
            lastAppliedMode = nil
            animateOpening = false
            dismissingMini = false
            miniDragging = false
            dragStart = nil
            miniDragOffset = .zero
            surface.fillsScreen = false
            shadowContainer.layer.removeAllAnimations()
            shadowContainer.transform = .identity
            shadowContainer.alpha = 1
            shadowContainer.isHidden = true
            backdrop.alpha = 0
            if previous?.video != nil {
                information.rootView = AnyView(EmptyView())
                sidebarInformation.rootView = AnyView(EmptyView())
                hudHost.rootView = AnyView(EmptyView())
                mini.rootView = AnyView(EmptyView())
            }
            return
        }

        let isNewVideo = previous?.video?.id != video.id
        if isNewVideo {
            scroll.setContentOffset(.zero, animated: false)
            sidebarScroll.setContentOffset(.zero, animated: false)
            surface.fillsScreen = false
            hudState.landscapeFill = false
            hudState.revealAndScheduleHide(reduceMotion: new.reduceMotion)
            detailsLoader.load(videoID: video.id, catalog: new.catalog)
        } else if previous?.presentation != new.presentation, new.presentation == .expanded {
            hudState.revealAndScheduleHide(reduceMotion: new.reduceMotion)
        }

        if new.presentation == .minimized, isRegularFullscreen {
            isRegularFullscreen = false
            new.viewport.isFullscreen = false
        }

        hudState.sync(
            presentation: new.presentation,
            isPlaying: new.isPlaying,
            isLoading: new.isLoading,
            isBuffering: new.isBuffering,
            hasError: new.playbackError != nil,
            reduceMotion: new.reduceMotion
        )

        updateHostedViews(for: new, video: video)

        let wasHidden = shadowContainer.isHidden
        shadowContainer.isHidden = false
        shadowContainer.accessibilityViewIsModal = new.presentation == .expanded
        let target: CGFloat = new.presentation == .minimized ? 1 : 0
        if wasHidden {
            progress = target
            progressVelocity = 0
            miniDragOffset = .zero
            dismissingMini = false
            miniDragging = false
            shadowContainer.alpha = 1
            animateOpening = new.presentation == .expanded && !new.reduceMotion
        } else if previous?.presentation != new.presentation {
            dragStart = nil
            miniDragOffset = .zero
            dismissingMini = false
            miniDragging = false
            shadowContainer.alpha = 1
            settle(to: target, initialVelocity: 0)
        } else if new.reduceMotion && animation != nil {
            settle(to: target, initialVelocity: 0)
        }
        updateTrayColors()
        setNeedsStatusBarUpdate()
        view.setNeedsLayout()
    }

    private func refreshHostedContentIfNeeded() {
        guard let model, let video = model.video, model.presentation != .hidden else { return }
        let mode = frames.expandedMode
        guard mode != lastAppliedMode else { return }
        updateHostedViews(for: model, video: video)
    }

    private func updateHostedViews(for new: OverlayBridge, video: VideoSummary) {
        let currentFrames = frames
        lastAppliedMode = currentFrames.expandedMode
        let pureBlack = new.pureBlackDarkMode
        let policy: PlatformPolicy = isRegularWidth ? .iPadRegular : (traitCollection.userInterfaceIdiom == .pad ? .iPadCompact : .iPhone)

        mini.rootView = AnyView(
            MiniControls(
                transport: new.player,
                video: new.miniVideo ?? video,
                showsTitleStrip: isPad,
                autoHideControlsUntilHover: false,
                onExpand: { new.player.expandCurrentPlayback() },
                onTogglePiP: isPad ? { [weak self] in self?.pip.toggle() } : nil,
                canTogglePiP: new.playerLayer != nil && !new.usingFallback && pip.possible
            )
            .environment(\.pureBlackDarkMode, pureBlack)
            .environment(\.titubeLayoutMode, policy.layoutMode)
            .environment(\.platformPolicy, policy)
        )

        let safe = safeInsets
        let edgeInsets = EdgeInsets(top: safe.top, leading: safe.left, bottom: safe.bottom, trailing: safe.right)
        hudHost.rootView = AnyView(
            VideoHUDOverlay(
                player: new.player,
                video: video,
                standbyTab: new.standbyTab,
                standbyPosition: new.standbyPosition,
                pip: pip,
                hud: hudState,
                showsPiP: new.standbyTab == nil && new.playerLayer != nil && !new.usingFallback,
                isFullscreen: currentFrames.isFullscreen,
                safeInsets: edgeInsets,
                seekInterval: new.seekInterval,
                onToggleFullscreen: { [weak self] in self?.toggleFullscreenMode() },
                onToggleZoom: { [weak self] fill in self?.surface.fillsScreen = fill },
                onRetry: { new.player.play(video) }
            )
            .environment(\.remoteTVCaster, new.remoteTV)
            .environment(\.presentTVReceiver, new.presentTVReceiver)
            .environment(\.pureBlackDarkMode, pureBlack)
            .environment(\.titubeLayoutMode, policy.layoutMode)
            .environment(\.platformPolicy, policy)
        )

        let isTwoColumn = currentFrames.expandedMode == .theaterTwoColumn
        let isStackedWide = currentFrames.expandedMode == .theaterStacked
        // iPad only: the tab strip runs the full width above the video, laid out by `PlayerFrames.tabStrip`.
        if isPad, let tabs = new.player.videoTabs {
            tabStripHost.rootView = AnyView(
                PadVideoTabStrip(player: new.player, tabs: tabs, library: new.library)
                    .padding(.horizontal, isRegularWidth ? 20 : 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .environment(\.pureBlackDarkMode, pureBlack)
                    .environment(\.titubeLayoutMode, policy.layoutMode)
                    .environment(\.platformPolicy, policy)
            )
            if observedTabs !== tabs {
                observedTabs = tabs
                observeTabCount(tabs)
            }
        } else {
            tabStripHost.rootView = AnyView(EmptyView())
        }

        information.rootView = AnyView(
            VStack(spacing: 0) {
                PlayerInformation(
                video: video,
                player: new.player,
                catalog: new.catalog,
                channel: new.channel,
                library: new.library,
                offline: new.offline,
                onOpenChannel: new.onOpenChannel,
                sectionMode: isTwoColumn ? .detailsOnly : .combined,
                useGridForRelated: isStackedWide,
                inlineExpandDescription: isRegularWidth,
                sharedLoader: detailsLoader,
                sharedCommentsLoader: commentsLoader
                )
            }
            .environment(\.remoteTVCaster, new.remoteTV)
            .environment(\.presentTVReceiver, new.presentTVReceiver)
            .environment(\.pureBlackDarkMode, pureBlack)
            .environment(\.titubeLayoutMode, policy.layoutMode)
            .environment(\.platformPolicy, policy)
            .id(video.id)
        )

        if isTwoColumn {
            sidebarInformation.rootView = AnyView(
                VStack(spacing: 0) {
                    PlayerInformation(
                    video: video,
                    player: new.player,
                    catalog: new.catalog,
                    channel: new.channel,
                    library: new.library,
                    offline: new.offline,
                    onOpenChannel: new.onOpenChannel,
                    sectionMode: .relatedOnly,
                    useGridForRelated: false,
                    inlineExpandDescription: false,
                    sharedLoader: detailsLoader
                    )
                }
                .environment(\.remoteTVCaster, new.remoteTV)
                .environment(\.presentTVReceiver, new.presentTVReceiver)
                .environment(\.pureBlackDarkMode, pureBlack)
                .environment(\.titubeLayoutMode, policy.layoutMode)
                .environment(\.platformPolicy, policy)
                .id(video.id)
            )
        } else {
            sidebarInformation.rootView = AnyView(EmptyView())
        }
    }

    private func setNeedsStatusBarUpdate() {
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
    }

    private func updateTrayColors() {
        guard let model else { return }
        let canvasColor = TiTubeColors.uiCanvas(traits: traitCollection, pureBlack: model.pureBlackDarkMode)
        let surfaceColor = TiTubeColors.uiSurface(traits: traitCollection, pureBlack: model.pureBlackDarkMode)
        let clamped = PlayerLayout.clamp(progress)
        let reduceTransparency = UIAccessibility.isReduceTransparencyEnabled

        if clamped > 0.5 && !reduceTransparency {
            tray.backgroundColor = canvasColor.withAlphaComponent(max(0, 1 - (clamped - 0.5) * 2))
            miniMaterial.alpha = (clamped - 0.5) * 2
        } else if clamped > 0.5 && reduceTransparency {
            tray.backgroundColor = surfaceColor
            miniMaterial.alpha = 0
        } else {
            tray.backgroundColor = canvasColor
            miniMaterial.alpha = 0
        }

        let isDark = traitCollection.userInterfaceStyle == .dark
        if clamped > 0.1 {
            tray.layer.borderWidth = clamped * 0.75
            tray.layer.borderColor = (isDark
                ? UIColor.white.withAlphaComponent(0.22)
                : UIColor.black.withAlphaComponent(0.14)).cgColor
        } else {
            tray.layer.borderWidth = 0
            tray.layer.borderColor = nil
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if let viewportState = model?.viewport {
            let top = Double(safeInsets.top)
            if abs(viewportState.miniTopInset - top) > 0.5 {
                DispatchQueue.main.async { [weak viewportState] in
                    viewportState?.miniTopInset = top
                }
            }
        }
        refreshHostedContentIfNeeded()
        layoutPlayer()
        if animateOpening && view.bounds.height > 0 {
            animateOpening = false
            shadowContainer.transform = CGAffineTransform(translationX: 0, y: view.bounds.height)
            UIView.animate(
                withDuration: 0.38,
                delay: 0,
                usingSpringWithDamping: 0.92,
                initialSpringVelocity: 0,
                options: [.allowUserInteraction]
            ) {
                self.shadowContainer.transform = .identity
            }
        }
    }

    private var safeInsets: UIEdgeInsets {
        guard let window = view.window else { return view.safeAreaInsets }
        let safe = view.convert(window.safeAreaLayoutGuide.layoutFrame, from: window)
        return UIEdgeInsets(
            top: max(0, safe.minY),
            left: max(0, safe.minX),
            bottom: max(0, view.bounds.maxY - safe.maxY),
            right: max(0, view.bounds.maxX - safe.maxX)
        )
    }

    private var frames: PlayerFrames {
        PlayerFrames(
            size: view.bounds.size,
            topInset: safeInsets.top,
            bottomInset: model?.miniBottomInset ?? 0,
            progress: progress,
            isRegularWidth: isRegularWidth,
            useLargeMini: isPad,
            miniCorner: model?.viewport.miniCorner ?? .bottomTrailing,
            isFullscreen: isRegularWidth ? isRegularFullscreen : nil,
            tabStripHeight: showsTabStrip ? Self.tabStripHeight : 0
        )
    }

    /// The strip shows on iPad once more than one tab is open.
    private var showsTabStrip: Bool {
        isPad && (model?.player.videoTabs?.tabs.count ?? 0) > 1
    }

    /// Lays the player out again when tabs open or close, since the strip's band comes and goes with them.
    private func observeTabCount(_ tabs: VideoTabs) {
        withObservationTracking {
            _ = tabs.tabs.count
        } onChange: { [weak self, weak tabs] in
            Task { @MainActor [weak self, weak tabs] in
                guard let self, let tabs, self.observedTabs === tabs else { return }
                self.view.setNeedsLayout()
                self.observeTabCount(tabs)
            }
        }
    }

    private func layoutPlayer() {
        guard let model, !shadowContainer.isHidden else { return }
        let f = frames
        let safe = safeInsets
        let clamped = PlayerLayout.clamp(progress)

        backdrop.frame = view.bounds
        backdrop.alpha = (dragStart != nil || animation != nil) ? f.backdropOpacity : 0

        shadowContainer.bounds = CGRect(origin: .zero, size: f.tray.size)
        shadowContainer.center = CGPoint(x: f.tray.midX + miniDragOffset.width, y: f.tray.midY + miniDragOffset.height)
        shadowContainer.layer.shadowOpacity = Float(clamped * (traitCollection.userInterfaceStyle == .dark ? 0.42 : 0.16))
        shadowContainer.layer.shadowPath = clamped > 0.05
            ? UIBezierPath(roundedRect: shadowContainer.bounds, cornerRadius: f.trayCornerRadius).cgPath
            : nil

        tray.frame = shadowContainer.bounds
        tray.layer.cornerRadius = f.trayCornerRadius
        miniMaterial.frame = tray.bounds
        updateTrayColors()

        surface.frame = f.video
        surface.layer.cornerRadius = f.videoCornerRadius

        scroll.frame = f.details
        if scroll.contentInset.bottom != safe.bottom { scroll.contentInset.bottom = safe.bottom }
        scroll.alpha = f.isFullscreen ? 0 : f.detailsOpacity
        scroll.isUserInteractionEnabled = progress == 0 && !f.isFullscreen
        scroll.accessibilityElementsHidden = !scroll.isUserInteractionEnabled

        let hasSidebar = f.expandedMode == .theaterTwoColumn && !f.sidebar.isEmpty
        sidebarScroll.frame = f.sidebar
        if sidebarScroll.contentInset.bottom != safe.bottom { sidebarScroll.contentInset.bottom = safe.bottom }
        sidebarScroll.alpha = hasSidebar ? f.detailsOpacity : 0
        sidebarScroll.isUserInteractionEnabled = progress == 0 && hasSidebar
        sidebarScroll.accessibilityElementsHidden = !sidebarScroll.isUserInteractionEnabled

        hudHost.view.frame = f.video
        hudHost.view.layer.cornerRadius = f.videoCornerRadius
        hudHost.view.alpha = f.detailsOpacity
        hudHost.view.isUserInteractionEnabled = progress == 0 && model.presentation == .expanded
        hudHost.view.accessibilityElementsHidden = model.presentation != .expanded

        tabStripHost.view.frame = f.tabStrip
        tabStripHost.view.alpha = f.isFullscreen ? 0 : f.detailsOpacity
        tabStripHost.view.isUserInteractionEnabled = progress == 0 && !f.isFullscreen && !f.tabStrip.isEmpty
        tabStripHost.view.accessibilityElementsHidden = !tabStripHost.view.isUserInteractionEnabled

        mini.view.frame = f.miniControls
        mini.view.alpha = f.miniOpacity
        mini.view.isUserInteractionEnabled = model.presentation == .minimized
        mini.view.accessibilityElementsHidden = model.presentation != .minimized

        surface.webView?.isUserInteractionEnabled = false
        surface.accessibilityElementsHidden = model.presentation != .expanded
    }

    private func toggleFullscreenMode() {
        if isRegularWidth {
            let next = !isRegularFullscreen
            isRegularFullscreen = next
            model?.viewport.isFullscreen = next
            if !next {
                surface.fillsScreen = false
                hudState.landscapeFill = false
            }
            if let model, let video = model.video {
                updateHostedViews(for: model, video: video)
            }
            setNeedsStatusBarUpdate()
            if model?.reduceMotion == true {
                layoutPlayer()
            } else {
                UIView.animate(withDuration: 0.28, delay: 0, usingSpringWithDamping: 0.92, initialSpringVelocity: 0) {
                    self.layoutPlayer()
                }
            }
            return
        }
        guard let windowScene = view.window?.windowScene else { return }
        let target: UIInterfaceOrientationMask = frames.landscape ? .portrait : .landscapeRight
        windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: target)) { _ in }
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let model, !shadowContainer.isHidden, !dismissingMini else { return false }
        if gesture === tapMiniVideo { return model.presentation == .minimized }
        guard gesture === pan else { return true }
        let location = pan.location(in: tray)
        let inDetails = scroll.alpha > 0 && scroll.frame.contains(location)
        let inSidebar = sidebarScroll.alpha > 0 && sidebarScroll.frame.contains(location)
        if inSidebar {
            return PlayerLayout.acceptsPan(
                in: model.presentation,
                velocity: pan.velocity(in: viewport),
                beginsInDetails: true,
                detailsAtTop: sidebarScroll.contentOffset.y <= -sidebarScroll.adjustedContentInset.top
            )
        }
        return PlayerLayout.acceptsPan(
            in: model.presentation,
            velocity: pan.velocity(in: viewport),
            beginsInDetails: inDetails,
            detailsAtTop: scroll.contentOffset.y <= -scroll.adjustedContentInset.top
        )
    }

    func gestureRecognizer(
        _ gesture: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        guard gesture === pan, let webView = surface.webView, let otherView = other.view else { return false }
        return otherView.isDescendant(of: webView)
    }

    override func accessibilityPerformEscape() -> Bool {
        guard let model else { return false }
        if isRegularWidth && isRegularFullscreen {
            toggleFullscreenMode()
            return true
        }
        switch model.presentation {
        case .expanded: model.player.presentation = .minimized
        case .minimized: model.player.close()
        case .hidden: return false
        }
        return true
    }

    @objc private func expand() {
        TiTubeHaptics.light()
        model?.player.expandCurrentPlayback()
    }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        guard let model, !dismissingMini else { return }
        let translation = pan.translation(in: viewport)
        let velocity = pan.velocity(in: viewport)
        switch pan.state {
        case .began:
            stopAnimation()
            dragStart = model.presentation
            dragOrigin = progress
            miniDragging = model.presentation == .minimized
            miniDragStartedAtBottom = model.viewport.miniCorner.isBottom
            if miniDragging {
                shadowContainer.layer.removeAllAnimations()
                miniDragOffset = .zero
            }
            fallthrough
        case .changed:
            guard dragStart != nil else { return }
            if miniDragging {
                let bounds = PlayerLayout.miniBounds(
                    in: view.bounds.size,
                    topInset: safeInsets.top,
                    bottomInset: model.miniBottomInset,
                    isWide: isPad
                )
                let baseOrigin = frames.tray.origin
                let rawX = baseOrigin.x + translation.x
                let rawY = baseOrigin.y + translation.y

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
                    shadowContainer.alpha = 1
                } else if rawY > bounds.maxY {
                    let overshoot = rawY - bounds.maxY
                    if miniDragStartedAtBottom {
                        clampedY = bounds.maxY + overshoot * 0.85
                        shadowContainer.alpha = max(0.28, 1 - overshoot / 140)
                    } else {
                        clampedY = bounds.maxY + PlayerLayout.rubberbandDistance(overshoot)
                        shadowContainer.alpha = 1
                    }
                } else {
                    clampedY = rawY
                    shadowContainer.alpha = 1
                }

                miniDragOffset = CGSize(width: clampedX - baseOrigin.x, height: clampedY - baseOrigin.y)
            } else {
                let raw = dragOrigin + translation.y / max(1, frames.travel)
                progress = PlayerLayout.rubberband(raw)
            }
            layoutPlayer()
        case .ended, .cancelled, .failed:
            guard let start = dragStart else { return }
            dragStart = nil
            if miniDragging {
                miniDragging = false
                let bounds = PlayerLayout.miniBounds(
                    in: view.bounds.size,
                    topInset: safeInsets.top,
                    bottomInset: model.miniBottomInset,
                    isWide: isPad
                )
                let baseOrigin = frames.tray.origin
                let downwardOvershoot = max(0, baseOrigin.y + translation.y - bounds.maxY)

                if pan.state == .ended && PlayerLayout.closesMiniFromBottom(
                    startedAtBottom: miniDragStartedAtBottom,
                    downwardOvershoot: downwardOvershoot,
                    verticalVelocity: velocity.y,
                    horizontalVelocity: velocity.x
                ) {
                    dismissingMini = true
                    TiTubeHaptics.light()
                    let exitOffsetY = bounds.size.height + model.miniBottomInset + 80
                    if model.reduceMotion {
                        miniDragOffset = .zero
                        shadowContainer.alpha = 1
                        dismissingMini = false
                        model.player.close()
                    } else {
                        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut]) {
                            self.miniDragOffset.height = exitOffsetY
                            self.shadowContainer.alpha = 0
                            self.layoutPlayer()
                        } completion: { _ in
                            self.dismissingMini = false
                            self.miniDragOffset = .zero
                            self.shadowContainer.alpha = 1
                            model.player.close()
                        }
                    }
                    return
                }

                let currentOrigin = CGPoint(
                    x: baseOrigin.x + miniDragOffset.width,
                    y: baseOrigin.y + miniDragOffset.height
                )
                let projectedCenter = CGPoint(
                    x: currentOrigin.x + bounds.size.width / 2 + (pan.state == .ended ? PlayerLayout.project(velocity: velocity.x, decelerationRate: 0.992) : 0),
                    y: currentOrigin.y + bounds.size.height / 2 + (pan.state == .ended ? PlayerLayout.project(velocity: velocity.y, decelerationRate: 0.992) : 0)
                )
                let targetCorner = PlayerLayout.nearestMiniCorner(
                    forProjectedCenter: projectedCenter,
                    in: view.bounds.size,
                    topInset: safeInsets.top,
                    bottomInset: model.miniBottomInset,
                    isWide: isPad
                )
                if targetCorner != model.viewport.miniCorner {
                    TiTubeHaptics.selection()
                    model.viewport.miniCorner = targetCorner
                }
                let newBase = frames.tray.origin
                miniDragOffset = CGSize(
                    width: currentOrigin.x - newBase.x,
                    height: currentOrigin.y - newBase.y
                )
                layoutPlayer()

                UIView.animate(
                    withDuration: model.reduceMotion ? 0 : 0.36,
                    delay: 0,
                    usingSpringWithDamping: 0.84,
                    initialSpringVelocity: 0,
                    options: [.allowUserInteraction]
                ) {
                    self.miniDragOffset = .zero
                    self.shadowContainer.alpha = 1
                    self.layoutPlayer()
                }
                return
            }

            let destination = pan.state == .ended
                ? PlayerLayout.destination(
                    start: start,
                    translation: translation.y,
                    travel: frames.travel,
                    velocity: velocity.y
                )
                : start
            if destination != start {
                TiTubeHaptics.light()
            }
            model.player.presentation = destination
            let normalizedVelocity = velocity.y / max(1, frames.travel)
            settle(to: destination == .minimized ? 1 : 0, initialVelocity: normalizedVelocity)
        default:
            break
        }
    }

    private func settle(to target: CGFloat, initialVelocity: CGFloat) {
        if model?.reduceMotion == true || (abs(progress - target) < 0.001 && abs(initialVelocity) < 0.05) || view.window == nil {
            stopAnimation()
            progress = target
            progressVelocity = 0
            layoutPlayer()
            return
        }
        if animation != nil && animationTarget == target { return }
        stopAnimation()
        animationTarget = target
        progressVelocity = initialVelocity
        lastFrameTimestamp = CACurrentMediaTime()
        let clock = CADisplayLink(target: self, selector: #selector(advanceSpring))
        animation = clock
        clock.add(to: .main, forMode: .common)
    }

    @objc private func advanceSpring(_ clock: CADisplayLink) {
        let now = clock.targetTimestamp
        let dt = min(max(1.0 / 240.0, now - lastFrameTimestamp), 1.0 / 30.0)
        lastFrameTimestamp = now

        let response: CGFloat = 0.36
        let omega = (2 * .pi) / response
        let damping = 2 * omega
        let displacement = progress - animationTarget
        let acceleration = -(omega * omega) * displacement - damping * progressVelocity

        progressVelocity += acceleration * dt
        progress += progressVelocity * dt

        if abs(progress - animationTarget) < 0.0008 && abs(progressVelocity) < 0.008 {
            progress = animationTarget
            progressVelocity = 0
            layoutPlayer()
            stopAnimation()
            return
        }
        layoutPlayer()
    }

    private func stopAnimation() {
        animation?.invalidate()
        animation = nil
    }

    func tearDown() {
        stopAnimation()
        hudState.reset()
        detailsLoader.reset()
        model?.viewport.unbind(owner: viewportOwner)
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
            self.foregroundObserver = nil
        }
        pip.attach(nil)
        surface.attach(playerLayer: nil, webView: nil, useWeb: false)
    }
}
/// Shows the tab strip once more than one tab is open, so a single video keeps the plain player.
private struct PadVideoTabStrip: View {
    let player: any PlayerControlling
    let tabs: VideoTabs
    let library: (any LibraryStore)?

    var body: some View {
        if tabs.tabs.count > 1 {
            VideoTabStrip(player: player, tabs: tabs, library: library, tabWidth: 200)
        }
    }
}
#endif
