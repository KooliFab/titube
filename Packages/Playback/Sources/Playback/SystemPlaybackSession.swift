#if os(iOS) || os(macOS)
import AVFoundation
import Core
import MediaPlayer
#if os(iOS)
import UIKit
private typealias MediaImage = UIImage
#elseif os(macOS)
import AppKit
private typealias MediaImage = NSImage
#endif

@MainActor
final class SystemPlaybackSession {
    private weak var controller: PlayerController?
    private var artworkTask: Task<Void, Never>?
    private var info: [String: Any] = [:]
    private var resumeAfterInterruption = false
    private var currentMode: PlaybackMode = .video
    private let tokens = MediaTokens()

    init(controller: PlayerController) {
        self.controller = controller
        let center = MPRemoteCommandCenter.shared()
        add(center.playCommand) { [weak controller] _ in controller?.setPlaying(true) }
        add(center.pauseCommand) { [weak controller] _ in controller?.setPlaying(false) }
        add(center.togglePlayPauseCommand) { [weak controller] _ in controller?.toggleCurrentPlayback() }
        for (command, offset) in [(center.skipForwardCommand, 10.0), (center.skipBackwardCommand, -10.0)] {
            command.preferredIntervals = [10]
            add(command) { [weak controller] _ in
                if let controller { controller.seek(to: controller.position + offset) }
            }
        }
        add(center.nextTrackCommand) { [weak controller] _ in
            controller?.nextTrack()
        }
        add(center.previousTrackCommand) { [weak controller] _ in
            controller?.previousTrack()
        }
        center.nextTrackCommand.isEnabled = false
        center.previousTrackCommand.isEnabled = false
        add(center.changePlaybackPositionCommand) { [weak controller] seconds in
            if let seconds { controller?.seek(to: seconds) }
        }
        addReading(center.changeShuffleModeCommand) { [weak controller] event in
            guard let type = (event as? MPChangeShuffleModeCommandEvent)?.shuffleType else { return nil }
            return {
                guard let controller else { return }
                let shuffled = Self.isShuffled(requesting: type, whileShuffled: controller.isShuffled)
                if controller.isShuffled != shuffled { controller.toggleShuffle() }
            }
        }
        addReading(center.changeRepeatModeCommand) { [weak controller] event in
            guard let type = (event as? MPChangeRepeatModeCommandEvent)?.repeatType else { return nil }
            let mode: RepeatMode = switch type {
            case .one: .one
            case .all: .all
            default: .off
            }
            return { controller?.setRepeatMode(mode) }
        }
        #if os(iOS)
        observe(UIApplication.didEnterBackgroundNotification) { [weak controller] in
            controller?.setBackgrounded(true)
        }
        observe(UIApplication.willEnterForegroundNotification) { [weak controller] in
            controller?.setBackgrounded(false)
        }
        tokens.notices.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] notice in
            let rawType = notice.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = notice.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            MainActor.assumeIsolated { self?.interruption(rawType, options: options) }
        })
        tokens.notices.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak controller] notice in
            // The car or the headphones went away: stay paused, rather than resume on the device's own speaker.
            guard let raw = notice.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            MainActor.assumeIsolated { controller?.setPlaying(false) }
        })
        #endif
    }

    func activate(mode: PlaybackMode = .video) {
        currentMode = mode
        #if os(iOS)
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, mode: mode == .music ? .default : .moviePlayback)
        try? audio.setActive(true)
        #endif
    }

    func updateTransportCommands(
        mode: PlaybackMode, canPrevious: Bool, canNext: Bool, isShuffled: Bool, repeatMode: RepeatMode
    ) {
        currentMode = mode
        let center = MPRemoteCommandCenter.shared()
        let isMusic = mode == .music
        center.skipForwardCommand.isEnabled = !isMusic
        center.skipBackwardCommand.isEnabled = !isMusic
        // In video mode the controller only reports next/previous when there is a neighbouring tab.
        center.nextTrackCommand.isEnabled = canNext
        center.previousTrackCommand.isEnabled = canPrevious
        center.changeShuffleModeCommand.isEnabled = isMusic
        center.changeShuffleModeCommand.currentShuffleType = isShuffled ? .items : .off
        center.changeRepeatModeCommand.isEnabled = isMusic
        center.changeRepeatModeCommand.currentRepeatType = switch repeatMode {
        case .off: .off
        case .one: .one
        case .all: .all
        }
    }

    func updateTitle(_ title: String) {
        info[MPMediaItemPropertyTitle] = title
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func setVideo(_ video: VideoSummary, album: String? = nil, mode: PlaybackMode = .video) {
        currentMode = mode
        artworkTask?.cancel()
        var metadata: [String: Any] = [
            MPMediaItemPropertyTitle: video.title,
            MPMediaItemPropertyArtist: video.channelName,
            MPNowPlayingInfoPropertyExternalContentIdentifier: video.id,
            MPNowPlayingInfoPropertyMediaType: (mode == .music ? MPNowPlayingInfoMediaType.audio : MPNowPlayingInfoMediaType.video).rawValue
        ]
        if let album, !album.isEmpty {
            metadata[MPMediaItemPropertyAlbumTitle] = album
        }
        info = metadata
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        guard let url = video.thumbnailURL else { return }
        artworkTask = Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  !Task.isCancelled, let image = MediaImage(data: data), let self else { return }
            self.info[MPMediaItemPropertyArtwork] = Self.makeArtwork(image)
            MPNowPlayingInfoCenter.default().nowPlayingInfo = self.info
        }
    }

    #if os(iOS)
    nonisolated static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        // MediaPlayer can ask for the already decoded image on its own queue.
        let requestImage: @Sendable (CGSize) -> UIImage = { _ in image }
        return MPMediaItemArtwork(boundsSize: image.size, requestHandler: requestImage)
    }
    #elseif os(macOS)
    nonisolated static func makeArtwork(_ image: NSImage) -> MPMediaItemArtwork {
        let size = image.size
        // NSImage is safe to hand across to MediaPlayer when immutable.
        nonisolated(unsafe) let boxed = image
        let requestImage: @Sendable (CGSize) -> NSImage = { _ in boxed }
        return MPMediaItemArtwork(boundsSize: size, requestHandler: requestImage)
    }
    #endif

    func update(position: TimeInterval, duration: TimeInterval, rate: Double) {
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position
        info[MPMediaItemPropertyPlaybackDuration] = duration > 0 ? duration : nil
        info[MPNowPlayingInfoPropertyPlaybackRate] = rate
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        #if os(macOS)
        center.playbackState = rate > 0 ? .playing : .paused
        #endif
    }

    func end() {
        artworkTask?.cancel()
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        #if os(macOS)
        center.playbackState = .stopped
        #elseif os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    #if os(iOS)
    private func interruption(_ rawType: UInt?, options: UInt) {
        guard let raw = rawType,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            resumeAfterInterruption = controller?.isPlaying == true
            controller?.setPlaying(false)
        case .ended:
            if resumeAfterInterruption, AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) {
                activate(mode: currentMode)
                controller?.setPlaying(true)
            }
            resumeAfterInterruption = false
        @unknown default: break
        }
    }

    private func observe(_ name: Notification.Name, _ action: @escaping @MainActor @Sendable () -> Void) {
        tokens.notices.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { action() }
        })
    }
    #endif

    private func add(_ command: MPRemoteCommand, action: @escaping @MainActor @Sendable (TimeInterval?) -> Void) {
        addReading(command) { event in
            let seconds = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime
            return { action(seconds) }
        }
    }

    /// The system's shuffle button steps through off, items and collections. A queue has no collections to shuffle,
    /// so that step only changes the current state: shuffle would otherwise never turn off.
    static func isShuffled(requesting type: MPShuffleType, whileShuffled current: Bool) -> Bool {
        switch type {
        case .off: false
        case .collections: !current
        default: true
        }
    }

    /// `read` turns the event into the change to make, or `nil` when the event does not carry one.
    private func addReading(
        _ command: MPRemoteCommand,
        read: @escaping @Sendable (MPRemoteCommandEvent) -> (@MainActor @Sendable () -> Void)?
    ) {
        command.isEnabled = true
        // MediaPlayer can deliver commands on its own queue.
        let handler: @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus = { event in
            guard let change = read(event) else { return .commandFailed }
            Task { @MainActor in change() }
            return .success
        }
        tokens.commands.append((command, command.addTarget(handler: handler)))
    }
}

private final class MediaTokens {
    var commands: [(MPRemoteCommand, Any)] = []
    var notices: [NSObjectProtocol] = []

    deinit {
        for (command, token) in commands { command.removeTarget(token) }
        for notice in notices { NotificationCenter.default.removeObserver(notice) }
    }
}
#endif
