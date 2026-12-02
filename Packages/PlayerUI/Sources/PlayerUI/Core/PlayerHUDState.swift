import Core
import Observation
import SwiftUI
#if os(iOS)
import UIKit
#endif

@MainActor
@Observable
final class PlayerHUDState {
    enum SeekDirection: Equatable {
        case backward, forward
    }

    struct SeekBurst: Equatable, Identifiable {
        let id = UUID()
        let direction: SeekDirection
        let totalSeconds: Int
    }

    struct GestureSeekPreview: Equatable {
        let target: TimeInterval
        let delta: TimeInterval
        let duration: TimeInterval

        var origin: TimeInterval {
            min(duration, max(0, target - delta))
        }
    }

    var controlsVisible = true
    var isScrubbing = false
    var showRemainingTime = false
    var landscapeFill = false
    var seekBurst: SeekBurst?
    var gestureSeek: GestureSeekPreview?
    var zoomNotice: String?

    var showsChrome: Bool {
        controlsVisible && gestureSeek == nil
    }

    @ObservationIgnored private var autoHideTask: Task<Void, Never>?
    @ObservationIgnored private var seekBurstTask: Task<Void, Never>?
    @ObservationIgnored private var zoomNoticeTask: Task<Void, Never>?
    @ObservationIgnored private var canAutoHide = false
    @ObservationIgnored var onVisibilityChange: (() -> Void)?

    private static var isVoiceOverRunning: Bool {
        #if os(iOS)
        UIAccessibility.isVoiceOverRunning
        #else
        false
        #endif
    }

    func sync(
        presentation: PlayerPresentation,
        isPlaying: Bool,
        isLoading: Bool,
        isBuffering: Bool = false,
        hasError: Bool,
        reduceMotion: Bool
    ) {
        let eligible = presentation == .expanded
            && isPlaying
            && !isLoading
            && !isBuffering
            && !hasError
            && !isScrubbing
            && gestureSeek == nil
            && !Self.isVoiceOverRunning
        canAutoHide = eligible

        if presentation != .expanded {
            autoHideTask?.cancel()
            autoHideTask = nil
            controlsVisible = true
            return
        }

        if isLoading || hasError || (!isPlaying && !isBuffering) {
            autoHideTask?.cancel()
            autoHideTask = nil
            if !controlsVisible {
                setControlsVisible(true, reduceMotion: reduceMotion)
            }
        } else if isBuffering {
            autoHideTask?.cancel()
            autoHideTask = nil
        } else if controlsVisible, autoHideTask == nil {
            scheduleAutoHide(reduceMotion: reduceMotion)
        }
    }

    func revealAndScheduleHide(reduceMotion: Bool) {
        setControlsVisible(true, reduceMotion: reduceMotion)
        if canAutoHide {
            scheduleAutoHide(reduceMotion: reduceMotion)
        }
    }

    func keepAlive(reduceMotion: Bool, delay: Duration = .milliseconds(3500)) {
        if !controlsVisible {
            setControlsVisible(true, reduceMotion: reduceMotion)
        }
        if canAutoHide {
            scheduleAutoHide(reduceMotion: reduceMotion, delay: delay)
        }
    }

    func toggleControls(reduceMotion: Bool) {
        if controlsVisible {
            guard canAutoHide else { return }
            autoHideTask?.cancel()
            autoHideTask = nil
            setControlsVisible(false, reduceMotion: reduceMotion)
        } else {
            revealAndScheduleHide(reduceMotion: reduceMotion)
        }
    }

    func beginScrubbing() {
        isScrubbing = true
        autoHideTask?.cancel()
        autoHideTask = nil
        controlsVisible = true
    }

    func endScrubbing(reduceMotion: Bool) {
        isScrubbing = false
        if canAutoHide {
            scheduleAutoHide(reduceMotion: reduceMotion)
        }
    }

    func updateGestureSeek(_ preview: GestureSeekPreview?, reduceMotion: Bool) {
        let wasActive = gestureSeek != nil
        let isActive = preview != nil
        if isActive && !wasActive {
            autoHideTask?.cancel()
            autoHideTask = nil
            seekBurst = nil
        }
        if wasActive != isActive, !reduceMotion {
            withAnimation(.easeOut(duration: isActive ? 0.14 : 0.2)) {
                gestureSeek = preview
            }
        } else {
            gestureSeek = preview
        }
        if wasActive != isActive {
            onVisibilityChange?()
        }
        if !isActive && wasActive && controlsVisible && canAutoHide {
            scheduleAutoHide(reduceMotion: reduceMotion)
        }
    }

    func triggerSeekBurst(direction: SeekDirection, stepSeconds: Int) {
        let total: Int
        if let existing = seekBurst, existing.direction == direction {
            total = existing.totalSeconds + stepSeconds
        } else {
            total = stepSeconds
        }
        let burst = SeekBurst(direction: direction, totalSeconds: total)
        seekBurst = burst
        seekBurstTask?.cancel()
        seekBurstTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(750))
            guard !Task.isCancelled, let self, self.seekBurst?.id == burst.id else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                self.seekBurst = nil
            }
        }
    }

    func showZoomNotice(_ fillsScreen: Bool) {
        landscapeFill = fillsScreen
        let message = fillsScreen ? String(localized: "Fill screen") : String(localized: "Original size")
        zoomNotice = message
        zoomNoticeTask?.cancel()
        zoomNoticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled, let self, self.zoomNotice == message else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                self.zoomNotice = nil
            }
        }
    }

    func reset() {
        autoHideTask?.cancel()
        autoHideTask = nil
        seekBurstTask?.cancel()
        seekBurstTask = nil
        zoomNoticeTask?.cancel()
        zoomNoticeTask = nil
        controlsVisible = true
        isScrubbing = false
        seekBurst = nil
        gestureSeek = nil
        zoomNotice = nil
    }

    private func scheduleAutoHide(reduceMotion: Bool, delay: Duration = .milliseconds(3500)) {
        autoHideTask?.cancel()
        autoHideTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.canAutoHide else { return }
            self.setControlsVisible(false, reduceMotion: reduceMotion)
            self.autoHideTask = nil
        }
    }

    private func setControlsVisible(_ visible: Bool, reduceMotion: Bool) {
        if reduceMotion {
            controlsVisible = visible
        } else {
            withAnimation(.easeOut(duration: visible ? 0.2 : 0.28)) {
                controlsVisible = visible
            }
        }
        onVisibilityChange?()
    }
}
