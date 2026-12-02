import Core
import Foundation

public enum WebPlaybackEvent: Sendable {
    case status(position: TimeInterval, duration: TimeInterval, isPlaying: Bool, isBuffering: Bool = false)
    case audioTracks([AudioTrackOption], selectedID: String?)
    case ended
    case failed(String)
}

@MainActor
public protocol WebPlaybackEngine: AnyObject {
    var onEvent: (@MainActor (WebPlaybackEvent) -> Void)? { get set }
    func load(videoID: String, startAt: TimeInterval, autoplay: Bool)
    func setPlaying(_ isPlaying: Bool)
    func seek(to seconds: TimeInterval)
    func beginScrubPreview()
    func updateScrubPreview(to seconds: TimeInterval)
    func endScrubPreview(commitTo seconds: TimeInterval?)
    func setSpeed(_ speed: PlaybackSpeed)
    func setSubtitlesEnabled(_ enabled: Bool)
    func selectAudioTrack(id: String)
    func setVolume(_ volume: Float)
    func setMuted(_ muted: Bool)
    func stop()
}

public extension WebPlaybackEngine {
    func beginScrubPreview() {}
    func updateScrubPreview(to seconds: TimeInterval) { _ = seconds }
    func endScrubPreview(commitTo seconds: TimeInterval?) {
        if let seconds { seek(to: seconds) }
    }
    func setVolume(_ volume: Float) {}
    func setMuted(_ muted: Bool) {}
}
