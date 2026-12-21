import Core
import DesignSystem
import SwiftUI

struct VideoHUDOverlay: View {
    let player: any PlayerControlling
    let video: VideoSummary
    var standbyTab: VideoTab? = nil
    var standbyPosition: TimeInterval? = nil
    let pip: PictureInPicture
    let hud: PlayerHUDState
    let showsPiP: Bool
    let isFullscreen: Bool
    let safeInsets: EdgeInsets
    let seekInterval: SeekInterval
    let onToggleFullscreen: () -> Void
    let onToggleZoom: (Bool) -> Void
    let onRetry: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.platformPolicy) private var policy
    @Environment(\.remoteTVCaster) private var remoteTV
    @Environment(\.presentTVReceiver) private var presentTVReceiver
    @State private var horizontalSeekOrigin: TimeInterval?
    @State private var horizontalSeekPreviewActive = false
    @State private var hitSeekBoundary = false

    private var isStandby: Bool {
        standbyTab != nil
    }

    private var isDisplayingPlaying: Bool {
        !isStandby && player.isPlaying
    }

    private var elapsed: TimeInterval {
        if isStandby {
            let value = standbyPosition ?? 0
            return value.isFinite ? max(0, value) : 0
        }
        if let preview = hud.gestureSeek { return preview.target }
        return player.position.isFinite ? max(0, player.position) : 0
    }

    private var duration: TimeInterval {
        if let standbyTab {
            let value = standbyTab.video.duration ?? 0
            return value.isFinite ? max(0, value) : 0
        }
        return player.duration.isFinite ? max(0, player.duration) : 0
    }

    private var progressFraction: Double {
        duration > 0 ? min(1, max(0, elapsed / duration)) : 0
    }

    private var showsLoader: Bool {
        !isStandby && (player.isLoading || player.isBuffering)
    }

    private func handleHorizontalSeek(_ phase: HorizontalSeekPhase) {
        guard !isStandby, duration > 0, player.playbackError == nil else {
            if horizontalSeekPreviewActive {
                player.endScrubPreview(commitTo: nil)
                horizontalSeekPreviewActive = false
            }
            horizontalSeekOrigin = nil
            hud.updateGestureSeek(nil, reduceMotion: reduceMotion)
            return
        }
        switch phase {
        case .began:
            let origin = player.position.isFinite ? max(0, min(duration, player.position)) : 0
            horizontalSeekOrigin = origin
            horizontalSeekPreviewActive = false
            hitSeekBoundary = false
            hud.updateGestureSeek(
                PlayerHUDState.GestureSeekPreview(target: origin, delta: 0, duration: duration),
                reduceMotion: reduceMotion
            )
            TiTubeHaptics.selection()
        case let .changed(translationX, width):
            let origin = horizontalSeekOrigin ?? (player.position.isFinite ? max(0, min(duration, player.position)) : 0)
            if horizontalSeekOrigin == nil { horizontalSeekOrigin = origin }
            let target = PlayerLayout.horizontalSeekTarget(
                start: origin,
                duration: duration,
                translationX: translationX,
                viewportWidth: width
            )
            let atBoundary = target <= 0.001 || target >= duration - 0.001
            if atBoundary && !hitSeekBoundary {
                hitSeekBoundary = true
                TiTubeHaptics.light()
            } else if !atBoundary {
                hitSeekBoundary = false
            }
            if !horizontalSeekPreviewActive && abs(target - origin) >= 0.75 {
                horizontalSeekPreviewActive = true
                player.beginScrubPreview()
            }
            if horizontalSeekPreviewActive {
                player.updateScrubPreview(to: target)
            }
            hud.updateGestureSeek(
                PlayerHUDState.GestureSeekPreview(
                    target: target,
                    delta: target - origin,
                    duration: duration
                ),
                reduceMotion: reduceMotion
            )
        case let .ended(translationX, width):
            if let origin = horizontalSeekOrigin {
                let target = PlayerLayout.horizontalSeekTarget(
                    start: origin,
                    duration: duration,
                    translationX: translationX,
                    viewportWidth: width
                )
                let shouldCommit = abs(target - origin) >= 1
                if horizontalSeekPreviewActive {
                    player.endScrubPreview(commitTo: shouldCommit ? target : nil)
                    if shouldCommit { TiTubeHaptics.light() }
                } else if shouldCommit {
                    player.seek(to: target)
                    TiTubeHaptics.light()
                }
            } else if horizontalSeekPreviewActive {
                player.endScrubPreview(commitTo: nil)
            }
            horizontalSeekOrigin = nil
            horizontalSeekPreviewActive = false
            hitSeekBoundary = false
            hud.updateGestureSeek(nil, reduceMotion: reduceMotion)
        case .cancelled:
            if horizontalSeekPreviewActive {
                player.endScrubPreview(commitTo: nil)
            }
            horizontalSeekOrigin = nil
            horizontalSeekPreviewActive = false
            hitSeekBoundary = false
            hud.updateGestureSeek(nil, reduceMotion: reduceMotion)
        }
    }

    private func formattedDelta(_ delta: TimeInterval) -> String {
        let rounded = Int(delta.rounded())
        let sign = rounded >= 0 ? "+" : "-"
        let absSeconds = abs(rounded)
        if absSeconds >= 60 {
            return String(format: "%@%d:%02d", sign, absSeconds / 60, absSeconds % 60)
        }
        return "\(sign)\(absSeconds) s"
    }

    var body: some View {
        ZStack {
            if let standbyTab {
                StandbyTabBackdrop(tab: standbyTab, snapshot: player.videoTabs?.snapshots[standbyTab.id])
            }

            VideoInteractionSurface(
                isFullscreen: isFullscreen,
                onSingleTap: { hud.toggleControls(reduceMotion: reduceMotion) },
                onDesktopPlayToggle: {
                    hud.keepAlive(reduceMotion: reduceMotion)
                    player.togglePlay()
                },
                onDesktopDoubleTapFullscreen: {
                    hud.keepAlive(reduceMotion: reduceMotion)
                    onToggleFullscreen()
                },
                onDoubleTapSeek: { direction in
                    guard !isStandby else { return }
                    let delta = direction == .forward ? seekInterval.seconds : -seekInterval.seconds
                    player.seek(to: max(0, player.position + delta))
                    hud.triggerSeekBurst(direction: direction, stepSeconds: seekInterval.rawValue)
                    TiTubeHaptics.light()
                },
                onLongPressChanged: { active in
                    guard !isStandby else { return }
                    player.setTemporaryBoost(active)
                    if active { TiTubeHaptics.medium() }
                },
                onPinchZoom: { fill in
                    onToggleZoom(fill)
                    hud.showZoomNotice(fill)
                    TiTubeHaptics.light()
                },
                onHorizontalSeek: handleHorizontalSeek,
                onPointerActivity: { hud.keepAlive(reduceMotion: reduceMotion) }
            )

            if hud.showsChrome {
                ZStack {
                    VStack(spacing: 0) {
                        TiTubeColors.videoTopScrim
                            .frame(height: isFullscreen ? 92 : 68)
                        Spacer(minLength: 0)
                        TiTubeColors.videoBottomScrim
                            .frame(height: isFullscreen ? 112 : 88)
                    }
                    .allowsHitTesting(false)

                    VStack(spacing: 0) {
                        topBarLeading
                        Spacer(minLength: 0)
                        centerTransport
                        Spacer(minLength: 0)
                        bottomBar
                    }
                    .padding(.top, isFullscreen ? max(12, safeInsets.top) : 8)
                    .padding(.bottom, isFullscreen ? max(12, safeInsets.bottom) : 4)
                    .padding(.leading, isFullscreen ? max(18, safeInsets.leading) : 10)
                    .padding(.trailing, isFullscreen ? max(18, safeInsets.trailing) : 10)
                }
                .transition(.opacity)
            } else {
                Text(verbatim: PlaybackDurationFormat.clock(elapsed))
                    .font(.caption2.monospacedDigit())
                    .opacity(0.01)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("player.elapsed")
            }

            if !hud.showsChrome, hud.gestureSeek == nil, !isFullscreen, duration > 0 {
                VStack {
                    Spacer(minLength: 0)
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.24))
                            Rectangle()
                                .fill(Color.accentColor)
                                .frame(width: geometry.size.width * progressFraction)
                        }
                    }
                    .frame(height: 2.5)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            // Declared after the chrome layer instead of using zIndex: a zIndex let the UIKit
            // touch surface sit above these buttons, so taps on them never arrived.
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    if let remoteTV {
                        RemoteTVCastButton(
                            isActive: remoteTV.hasActiveSession,
                            isLoading: remoteTV.isSending || remoteTV.status?.state == "loading",
                            isReachable: remoteTV.isReachable
                        ) {
                            hud.keepAlive(reduceMotion: reduceMotion, delay: .seconds(15))
                            TiTubeHaptics.light()
                            presentTVReceiver?([video], true)
                        }
                        .opacity(hud.showsChrome ? 1 : 0)
                        .allowsHitTesting(hud.showsChrome)
                    }

                    AirPlayRouteButton()
                        .frame(width: 36, height: 36)
                        .clipShape(Circle())
                        .titubeGlass(cornerRadius: 999, darkOverlay: true)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                        .help("Stream via AirPlay")
                        .accessibilityLabel("Stream via AirPlay")
                        .opacity(hud.showsChrome ? 1 : 0)
                        .allowsHitTesting(hud.showsChrome)

                    if showsPiP, hud.showsChrome {
                        HUDIconButton(
                            label: pip.active ? "Return to app" : "Picture in Picture",
                            symbol: pip.active ? "pip.exit" : "pip.enter",
                            id: "player.pip",
                            size: 36,
                            iconSize: 15
                        ) {
                            hud.keepAlive(reduceMotion: reduceMotion)
                            TiTubeHaptics.light()
                            pip.toggle()
                        }
                        .disabled(!pip.possible && !pip.active)
                        .opacity(pip.possible || pip.active ? 1 : 0.45)
                    }

                    PlaybackSettingsMenu(
                        options: player,
                        showsAudioTracks: !isStandby,
                        isFullscreen: isFullscreen,
                        fillsScreen: hud.landscapeFill,
                        onToggleFill: {
                            let next = !hud.landscapeFill
                            onToggleZoom(next)
                            hud.showZoomNotice(next)
                        },
                        onOpenMenu: { hud.keepAlive(reduceMotion: reduceMotion, delay: .seconds(15)) },
                        onInteract: { hud.keepAlive(reduceMotion: reduceMotion) }
                    )
                    .opacity(hud.showsChrome ? 1 : 0)
                    .allowsHitTesting(hud.showsChrome)
                }
                .padding(.top, isFullscreen ? max(12, safeInsets.top) : 8)
                .padding(.leading, isFullscreen ? max(18, safeInsets.leading) : 10)
                .padding(.trailing, isFullscreen ? max(18, safeInsets.trailing) : 10)
                Spacer(minLength: 0)
            }

            transientIndicators
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: player.lastSponsorSkip?.id)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: player.isTemporaryBoostActive)
        .onDisappear {
            if horizontalSeekPreviewActive {
                player.endScrubPreview(commitTo: nil)
                horizontalSeekPreviewActive = false
                horizontalSeekOrigin = nil
                hud.updateGestureSeek(nil, reduceMotion: true)
            }
        }
    }

    @ViewBuilder
    private var transientIndicators: some View {
        if let preview = hud.gestureSeek {
            let ratio = preview.duration > 0 ? min(1, max(0, preview.target / preview.duration)) : 0
            let originRatio = preview.duration > 0 ? min(1, max(0, preview.origin / preview.duration)) : 0
            VStack {
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Image(systemName: preview.delta >= 0 ? "forward.fill" : "backward.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                        Text(verbatim: formattedDelta(preview.delta))
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                    }

                    Text("·")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.45))

                    Text(verbatim: "\(PlaybackDurationFormat.clock(preview.target)) / \(PlaybackDurationFormat.clock(preview.duration))")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.9))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .titubeGlass(cornerRadius: 999, darkOverlay: true)
                .padding(.top, isFullscreen ? max(16, safeInsets.top) : 10)
                .accessibilityIdentifier("player.gestureSeek")

                Spacer(minLength: 0)

                GeometryReader { geometry in
                    let width = max(1, geometry.size.width)
                    let thumbX = width * ratio
                    let originX = width * originRatio
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.28))
                            .frame(height: 5)
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: max(5, thumbX), height: 5)
                        Circle()
                            .fill(Color.white.opacity(0.75))
                            .frame(width: 5, height: 5)
                            .offset(x: min(max(0, originX - 2.5), max(0, width - 5)))
                        Circle()
                            .fill(Color.white)
                            .frame(width: 13, height: 13)
                            .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                            .offset(x: min(max(0, thumbX - 6.5), max(0, width - 13)))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                }
                .frame(height: 16)
                .padding(.horizontal, isFullscreen ? max(24, safeInsets.leading) : 14)
                .padding(.bottom, isFullscreen ? max(18, safeInsets.bottom) : 10)
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }

        if hud.gestureSeek == nil, let burst = hud.seekBurst {
            HStack {
                if burst.direction == .forward { Spacer() }
                VStack(spacing: 4) {
                    Image(systemName: burst.direction == .backward ? "gobackward" : "goforward")
                        .font(.title2.weight(.semibold))
                    Text(verbatim: "\(burst.direction == .backward ? "-" : "+")\(burst.totalSeconds) s")
                        .font(.caption.weight(.bold).monospacedDigit())
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .titubeGlass(cornerRadius: 20, darkOverlay: true)
                .padding(.horizontal, isFullscreen ? 64 : 24)
                if burst.direction == .backward { Spacer() }
            }
            .allowsHitTesting(false)
            .transition(.scale(scale: 0.92).combined(with: .opacity))
        }

        if !isStandby, hud.gestureSeek == nil, player.isTemporaryBoostActive {
            VStack {
                Label("2× · Fast playback", systemImage: "forward.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .titubeGlass(cornerRadius: 999, darkOverlay: true)
                    .padding(.top, isFullscreen ? max(16, safeInsets.top) : 10)
                Spacer()
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }

        if hud.gestureSeek == nil, let zoomNotice = hud.zoomNotice {
            VStack {
                Text(verbatim: zoomNotice)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .titubeGlass(cornerRadius: 999, darkOverlay: true)
                    .padding(.top, isFullscreen ? max(16, safeInsets.top) : 10)
                Spacer()
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }

        if !isStandby, hud.gestureSeek == nil, let skip = player.lastSponsorSkip {
            VStack {
                Spacer()
                HStack {
                    HStack(spacing: 10) {
                        Image(systemName: "forward.end.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                        Text(verbatim: skip.category.skippedMessage)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                        Button("Undo") {
                            TiTubeHaptics.light()
                            player.undoLastSponsorSkip()
                        }
                        .buttonStyle(.plain)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .titubeGlass(cornerRadius: 999, darkOverlay: true)
                    Spacer()
                }
                .padding(.leading, isFullscreen ? max(18, safeInsets.leading) : 12)
                .padding(.bottom, hud.controlsVisible ? (isFullscreen ? 82 : 68) : 14)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }

        if !isStandby, let error = player.playbackError {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title3)
                    .foregroundStyle(.yellow)
                Text(verbatim: error)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .accessibilityIdentifier("player.error")
                Button("Retry") {
                    TiTubeHaptics.light()
                    onRetry()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityIdentifier("player.retry")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .titubeGlass(cornerRadius: 16, darkOverlay: true)
            .padding(.horizontal, 24)
        } else if showsLoader, hud.gestureSeek == nil {
            ProgressView()
                .tint(.white)
                .controlSize(.regular)
                .padding(14)
                .titubeGlass(cornerRadius: 999, darkOverlay: true)
                .allowsHitTesting(false)
                .accessibilityLabel("Loading video")
                .accessibilityIdentifier("player.loading")
        }
    }

    private var topBarLeading: some View {
        HStack(spacing: 8) {
            HUDIconButton(
                label: "Minimize player",
                symbol: "chevron.down",
                id: "player.minimize",
                size: 36,
                iconSize: 16
            ) {
                TiTubeHaptics.light()
                player.presentation = .minimized
            }

            if isFullscreen {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: video.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if !video.channelName.isEmpty {
                        Text(verbatim: video.channelName)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1)
                    }
                }
                .padding(.leading, 4)
            }

            Spacer(minLength: 8)

            if player.speed != .normal && player.speed != .double {
                Text(verbatim: player.speed.label)
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .titubeGlass(cornerRadius: 999, darkOverlay: true)
                    .accessibilityHidden(true)
                    .padding(.trailing, showsPiP ? 148 : 100)
            }
        }
    }

    private var centerTransport: some View {
        let hideCenter = !isStandby && (showsLoader || (player.isLoading && duration <= 0) || player.playbackError != nil)
        return Button {
            hud.keepAlive(reduceMotion: reduceMotion)
            TiTubeHaptics.medium()
            if isStandby {
                player.playSelectedTab(at: nil)
            } else {
                player.togglePlay()
            }
        } label: {
            Image(systemName: isDisplayingPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 58, height: 58)
                .titubeGlass(cornerRadius: 999, darkOverlay: true)
        }
        .buttonStyle(TiTubePressStyle(scale: 0.92))
        .opacity(hideCenter ? 0 : 1)
        .allowsHitTesting(!hideCenter)
        .help(isDisplayingPlaying ? "Pause (Space)" : "Play (Space)")
        .accessibilityLabel(isDisplayingPlaying ? "Pause" : "Play")
        .accessibilityIdentifier("player.playPause")
    }

    private var quickAudio: QuickAudioTracks? {
        guard !isStandby else { return nil }
        return QuickAudioTracks.resolve(from: player.audioTracks, selectedID: player.selectedAudioTrackID)
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Text(verbatim: PlaybackDurationFormat.clock(elapsed))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .accessibilityIdentifier("player.elapsed")

                    if duration > 0 {
                        Text("/")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.55))
                            .accessibilityHidden(true)

                        Button {
                            hud.keepAlive(reduceMotion: reduceMotion)
                            hud.showRemainingTime.toggle()
                            TiTubeHaptics.selection()
                        } label: {
                            Text(verbatim: hud.showRemainingTime
                                 ? PlaybackDurationFormat.remaining(position: elapsed, duration: duration)
                                 : PlaybackDurationFormat.clock(duration))
                                .font(.caption.weight(.medium).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(
                            hud.showRemainingTime
                                ? "Time remaining, \(PlaybackDurationFormat.remaining(position: elapsed, duration: duration))"
                                : "Total duration, \(PlaybackDurationFormat.clock(duration))"
                        )
                    }
                }
                .minimumScaleFactor(0.85)

                Spacer(minLength: 4)

                if let quickAudio {
                    HUDQuickSegment(
                        options: [
                            .init(
                                id: quickAudio.original.id,
                                title: "OG",
                                accessibilityLabel: String(localized: "Original language, \(quickAudio.original.title)"),
                                accessibilityIdentifier: "player.audio.og",
                                help: String(localized: "Original language (\(quickAudio.original.title))")
                            ) {
                                player.selectAudioTrack(id: quickAudio.original.id)
                            },
                            .init(
                                id: quickAudio.french.id,
                                title: "FR",
                                accessibilityLabel: String(localized: "French audio"),
                                accessibilityIdentifier: "player.audio.fr",
                                help: quickAudio.french.title
                            ) {
                                player.selectAudioTrack(id: quickAudio.french.id)
                            }
                        ],
                        selectedID: player.selectedAudioTrackID,
                        onInteract: { hud.keepAlive(reduceMotion: reduceMotion) }
                    )
                }

                HUDQuickSegment(
                    options: [
                        .init(
                            id: PlaybackSpeed.normal,
                            title: PlaybackSpeed.normal.label,
                            accessibilityLabel: String(localized: "Speed 1×"),
                            accessibilityIdentifier: "player.speed.1x",
                            help: String(localized: "Normal speed (1×)")
                        ) {
                            player.setSpeed(.normal)
                        },
                        .init(
                            id: PlaybackSpeed.double,
                            title: PlaybackSpeed.double.label,
                            accessibilityLabel: String(localized: "Speed 2×"),
                            accessibilityIdentifier: "player.speed.2x",
                            help: String(localized: "Fast speed (2×)")
                        ) {
                            player.setSpeed(.double)
                        }
                    ],
                    selectedID: player.speed,
                    onInteract: { hud.keepAlive(reduceMotion: reduceMotion) }
                )

                if policy.showsInlineVolume {
                    VolumeControlPill(audio: player) {
                        hud.keepAlive(reduceMotion: reduceMotion)
                    }
                }

                Button {
                    hud.keepAlive(reduceMotion: reduceMotion)
                    TiTubeHaptics.light()
                    onToggleFullscreen()
                } label: {
                    Image(systemName: isFullscreen
                          ? "arrow.down.right.and.arrow.up.left"
                          : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .titubeGlass(cornerRadius: 999, darkOverlay: true)
                }
                .buttonStyle(TiTubePressStyle(scale: 0.92))
                .help(isFullscreen ? "Exit fullscreen (F)" : "Fullscreen (F)")
                .accessibilityLabel(isFullscreen ? "Exit fullscreen" : "Enter fullscreen")
                .accessibilityIdentifier("player.fullscreen")
            }

            if duration > 0 {
                PlayerScrubber(
                    player: player,
                    hud: hud,
                    standbyElapsed: isStandby ? elapsed : nil,
                    standbyDuration: isStandby ? duration : nil,
                    onStandbySeek: isStandby ? { seconds in player.playSelectedTab(at: seconds) } : nil
                )
            }
        }
    }
}

private struct StandbyTabBackdrop: View {
    let tab: VideoTab
    let snapshot: CGImage?

    var body: some View {
        Color.black
            .overlay {
                if let snapshot {
                    Image(decorative: snapshot, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    CachedArtwork(url: tab.video.thumbnailURL, symbol: "play.rectangle")
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct HUDQuickSegment<ID: Equatable>: View {
    struct Option {
        let id: ID
        let title: String
        let accessibilityLabel: String
        let accessibilityIdentifier: String
        let help: String
        let action: () -> Void
    }

    let options: [Option]
    let selectedID: ID?
    let onInteract: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let isSelected = selectedID == option.id
                Button {
                    onInteract()
                    TiTubeHaptics.selection()
                    option.action()
                } label: {
                    Text(verbatim: option.title)
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(isSelected ? .black : .white.opacity(0.86))
                        .padding(.horizontal, 7)
                        .frame(minWidth: 28, minHeight: 28)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(Color.white)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(TiTubePressStyle(scale: 0.94))
                .help(option.help)
                .accessibilityLabel(Text(verbatim: option.accessibilityLabel))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier(option.accessibilityIdentifier)
            }
        }
        .padding(3)
        .titubeGlass(cornerRadius: 999, darkOverlay: true)
        .fixedSize(horizontal: true, vertical: false)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selectedID)
    }
}

private struct HUDIconButton: View {
    let label: LocalizedStringKey
    let symbol: String
    let id: String
    let size: CGFloat
    let iconSize: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .titubeGlass(cornerRadius: 999, darkOverlay: true)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(TiTubePressStyle(scale: 0.92))
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}
