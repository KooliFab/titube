import Foundation
import Observation

public struct VideoSummary: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var title: String
    public var channelID: String
    public var channelName: String
    public var thumbnailURL: URL?
    public var duration: TimeInterval?
    public var publishedAt: Date?
    public var viewCount: Int?

    public init(
        id: String,
        title: String = "",
        channelID: String = "",
        channelName: String = "",
        thumbnailURL: URL? = nil,
        duration: TimeInterval? = nil,
        publishedAt: Date? = nil,
        viewCount: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.channelID = channelID
        self.channelName = channelName
        self.thumbnailURL = thumbnailURL
        self.duration = duration
        self.publishedAt = publishedAt
        self.viewCount = viewCount
    }
}

public struct VideoDetails: Sendable {
    public let summary: VideoSummary
    public var description: String
    public var related: [VideoSummary]
    public var comments: VideoCommentsMetadata

    public init(
        summary: VideoSummary,
        description: String = "",
        related: [VideoSummary] = [],
        comments: VideoCommentsMetadata = VideoCommentsMetadata()
    ) {
        self.summary = summary
        self.description = description
        self.related = related
        self.comments = comments
    }
}

public struct ChannelSummary: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var name: String
    public var avatarURL: URL?

    public init(id: String, name: String = "", avatarURL: URL? = nil) {
        self.id = id
        self.name = name
        self.avatarURL = avatarURL
    }
}

public struct Page<T: Sendable>: Sendable {
    public var items: [T]
    public var nextToken: String?

    public init(items: [T], nextToken: String? = nil) {
        self.items = items
        self.nextToken = nextToken
    }
}

public enum SearchResult: Hashable, Sendable {
    case video(VideoSummary)
    case channel(ChannelSummary)
}

public protocol VideoCatalog: Sendable {
    func originalTitle(videoID: String) async -> String?
    func search(_ query: String, token: String?) async throws -> Page<SearchResult>
    func details(videoID: String) async throws -> VideoDetails
    func comments(token: String) async throws -> VideoCommentsPage
    func channelVideos(channelID: String, token: String?) async throws -> Page<VideoSummary>
    func latestUploads(channelIDs: [String]) async throws -> [VideoSummary]
}

public extension VideoCatalog {
    func originalTitle(videoID: String) async -> String? { nil }

    func comments(token: String) async throws -> VideoCommentsPage {
        VideoCommentsPage(items: [])
    }
}

public protocol StreamResolver: Sendable {
    func resolve(videoID: String, maxHeight: Int) async throws -> URL
    func resolveAudioOnly(videoID: String) async throws -> URL
}

public extension StreamResolver {
    func resolveAudioOnly(videoID: String) async throws -> URL {
        try await resolve(videoID: videoID, maxHeight: 360)
    }
}

public enum PlayerPresentation: Equatable, Sendable {
    case hidden
    case expanded
    case minimized
}

public enum MiniPlayerCorner: String, CaseIterable, Equatable, Sendable {
    case topLeading
    case topTrailing
    case bottomLeading
    case bottomTrailing

    public var isLeading: Bool { self == .topLeading || self == .bottomLeading }
    public var isBottom: Bool { self == .bottomLeading || self == .bottomTrailing }
}

public enum PlaybackSpeed: Double, CaseIterable, Sendable {
    case half = 0.5
    case threeQuarters = 0.75
    case normal = 1
    case oneAndQuarter = 1.25
    case oneAndHalf = 1.5
    case oneAndThreeQuarters = 1.75
    case double = 2

    public var label: String {
        rawValue.formatted(.number.locale(Locale(identifier: "en_US"))) + "×"
    }
}

public struct AudioTrackOption: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let languageCode: String?
    public let isOriginal: Bool

    public init(
        id: String,
        title: String,
        languageCode: String? = nil,
        isOriginal: Bool = false
    ) {
        self.id = id
        self.title = title
        self.languageCode = languageCode
        self.isOriginal = isOriginal
    }

    public var isFrench: Bool {
        if let languageCode, Self.isFrenchCode(languageCode) {
            return true
        }
        if Self.isFrenchCode(Self.strippedTrackIdentifier(id)) {
            return true
        }
        let folded = Self.foldedText(title)
        return Self.containsWord(folded, word: "francais")
            || Self.containsWord(folded, word: "french")
    }

    public var isOriginalTrack: Bool {
        if isOriginal { return true }
        let rawID = Self.strippedTrackIdentifier(id)
        if rawID.hasSuffix(".4") || rawID.contains(".4.") {
            return true
        }
        let folded = Self.foldedText(title)
        return Self.containsWord(folded, word: "original")
            || Self.containsWord(folded, word: "originale")
            || folded.contains("version originale")
            || folded.contains("(vo)")
    }

    /// A default or selected track can be a dub. Only use evidence about the source itself.
    public static func original(in tracks: [Self]) -> Self? {
        let candidates = tracks.filter { $0.isOriginalTrack && !$0.isDescriptiveTrack }
        let explicit = candidates.filter(\.isOriginal)
        let matches = explicit.isEmpty ? candidates : explicit
        return matches.count == 1 ? matches.first : nil
    }

    var isDescriptiveTrack: Bool {
        let rawID = Self.strippedTrackIdentifier(id)
        if rawID.hasSuffix(".2") || rawID.contains(".2.") {
            return true
        }
        let folded = Self.foldedText(title)
        return folded.contains("audiodescription") || folded.contains("descriptive")
    }

    private static func strippedTrackIdentifier(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.hasPrefix("yt:") { return String(trimmed.dropFirst(3)) }
        if trimmed.hasPrefix("html:") { return String(trimmed.dropFirst(5)) }
        return trimmed
    }

    private static func isFrenchCode(_ value: String) -> Bool {
        let lowered = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard lowered.hasPrefix("fr") else { return false }
        if lowered.count == 2 { return true }
        let next = lowered[lowered.index(lowered.startIndex, offsetBy: 2)]
        return next == "-" || next == "_" || next == "."
    }

    private static func foldedText(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func containsWord(_ text: String, word: String) -> Bool {
        text.split { !$0.isLetter && !$0.isNumber }.contains { $0 == word }
    }
}

public struct QuickAudioTracks: Equatable, Sendable {
    public let original: AudioTrackOption
    public let french: AudioTrackOption

    public init(original: AudioTrackOption, french: AudioTrackOption) {
        self.original = original
        self.french = french
    }

    /// Resolves a direct `OG` / `FR` toggle pair when a video has both an original track and a distinct French track.
    public static func resolve(from tracks: [AudioTrackOption], selectedID: String? = nil) -> QuickAudioTracks? {
        guard tracks.count >= 2, let original = AudioTrackOption.original(in: tracks),
              !original.isFrench else { return nil }

        let frenchCandidates = tracks.filter { track in
            track.isFrench && track.id != original.id
        }
        guard !frenchCandidates.isEmpty else { return nil }

        let french: AudioTrackOption
        if let selectedID, let activeFrench = frenchCandidates.first(where: { $0.id == selectedID }) {
            french = activeFrench
        } else {
            french = frenchCandidates.first(where: { !$0.isDescriptiveTrack }) ?? frenchCandidates[0]
        }

        return QuickAudioTracks(original: original, french: french)
    }
}

// MARK: - Segregated Playback Protocols (ISP)

@MainActor
public protocol PlaybackTransportControlling: AnyObject, Observable {
    var current: VideoSummary? { get }
    var presentation: PlayerPresentation { get set }
    var isPlaying: Bool { get }
    var position: TimeInterval { get }
    var duration: TimeInterval { get }
    var bufferedPosition: TimeInterval { get }
    var isLoading: Bool { get }
    var isBuffering: Bool { get }
    var playbackError: String? { get }
    var usingFallback: Bool { get }

    func play(_ video: VideoSummary)
    func togglePlay()
    func pause()
    func seek(to: TimeInterval)
    func beginScrubPreview()
    func updateScrubPreview(to seconds: TimeInterval)
    func endScrubPreview(commitTo seconds: TimeInterval?)
    func close()
}

@MainActor
public protocol PlaybackOptionsControlling: AnyObject, Observable {
    var speed: PlaybackSpeed { get }
    var subtitlesEnabled: Bool { get }
    var audioTracks: [AudioTrackOption] { get }
    var selectedAudioTrackID: String? { get }
    var canLookForOtherAudioTracks: Bool { get }
    var isTemporaryBoostActive: Bool { get }

    func setSpeed(_ speed: PlaybackSpeed)
    func setTemporaryBoost(_ active: Bool)
    func setSubtitlesEnabled(_ enabled: Bool)
    func selectAudioTrack(id: String)
    func lookForOtherAudioTracks()
}

@MainActor
public protocol AudioVolumeControlling: AnyObject, Observable {
    var volume: Float { get }
    var isMuted: Bool { get }

    func setVolume(_ value: Float)
    func toggleMute()
}

@MainActor
public protocol SponsorSkipControlling: AnyObject, Observable {
    var sponsorSegments: [SponsorBlockSegment] { get }
    var lastSponsorSkip: SponsorSkipEvent? { get }

    func undoLastSponsorSkip()
    func dismissSponsorSkip()
}

@MainActor
public protocol PlayerControlling:
    PlaybackTransportControlling,
    PlaybackOptionsControlling,
    AudioVolumeControlling,
    SponsorSkipControlling,
    PlaybackQueueControlling,
    VideoTabControlling {}

/// Video tabs driven by the player: switching tabs keeps the previous video playing until playback starts on the new tab.
@MainActor
public protocol VideoTabControlling: AnyObject {
    /// The open video tabs, or `nil` when this player has none.
    var videoTabs: VideoTabs? { get }

    /// The selected tab when it differs from the currently loaded video (`current`), meaning the previous video
    /// continues playing in the background until playback starts on this tab.
    var standbyTab: VideoTab? { get }

    /// Opens `video` in a new tab after the active one and plays it (selects its tab when already open).
    func openInTab(_ video: VideoSummary)
    /// Adds `video` as the last tab without interrupting playback.
    func openInBackgroundTab(_ video: VideoSummary)
    /// Selects a tab without interrupting the currently playing video until playback starts on this tab.
    func selectTab(id: String)
    /// Starts playing the currently selected tab, optionally jumping to `seconds`.
    func playSelectedTab(at seconds: TimeInterval?)
    /// Closes a tab; closing the playing tab moves playback to the tab that becomes active, or closes the player.
    func closeTab(id: String)
    func moveTabs(fromOffsets: IndexSet, toOffset: Int)
    func nextTab()
    func previousTab()
}

public extension VideoTabControlling {
    var videoTabs: VideoTabs? { nil }
    var standbyTab: VideoTab? { nil }
    func openInTab(_ video: VideoSummary) {}
    func openInBackgroundTab(_ video: VideoSummary) {}
    func selectTab(id: String) {}
    func playSelectedTab(at seconds: TimeInterval? = nil) {}
    func closeTab(id: String) {}
    func moveTabs(fromOffsets: IndexSet, toOffset: Int) {}
    func nextTab() {}
    func previousTab() {}
}

public extension PlayerControlling {
    /// The video shown by the expanded player: the standby tab's video while browsing another tab, otherwise `current`.
    var expandedVideo: VideoSummary? {
        mode == .video ? (standbyTab?.video ?? current) : current
    }

    /// Expands the player from minimized state, returning to the currently playing tab if another tab was in standby.
    func expandCurrentPlayback() {
        if mode == .video, let playingID = current?.id,
           videoTabs?.activeID != playingID,
           videoTabs?.contains(videoID: playingID) == true {
            selectTab(id: playingID)
        }
        presentation = .expanded
    }
}

public extension PlaybackTransportControlling {
    var bufferedPosition: TimeInterval { 0 }
    var isBuffering: Bool { false }
    func pause() {
        if isPlaying { togglePlay() }
    }
    func beginScrubPreview() {}
    func updateScrubPreview(to seconds: TimeInterval) { _ = seconds }
    func endScrubPreview(commitTo seconds: TimeInterval?) {
        if let seconds { seek(to: seconds) }
    }
}

public extension PlaybackOptionsControlling {
    var isTemporaryBoostActive: Bool { false }
    func setTemporaryBoost(_ active: Bool) {}
}

public extension AudioVolumeControlling {
    var volume: Float { 1 }
    var isMuted: Bool { false }
    func setVolume(_ value: Float) {}
    func toggleMute() {}
}

public extension SponsorSkipControlling {
    var sponsorSegments: [SponsorBlockSegment] { [] }
    var lastSponsorSkip: SponsorSkipEvent? { nil }
    func undoLastSponsorSkip() {}
    func dismissSponsorSkip() {}
}

/// Scene-scoped player viewport state (replaces global NotificationCenter broadcasts).
/// Uses owner tokens so tearing down a secondary or replaced overlay never clears the active owner's handlers.
@MainActor
@Observable
public final class PlayerViewportState {
    public var isFullscreen = false
    public var fillsScreen = false
    public var miniCorner: MiniPlayerCorner = .bottomTrailing
    public var miniTopInset: Double = 0
    @ObservationIgnored private var activeOwner: UUID?
    @ObservationIgnored public var onToggleFullscreen: (() -> Void)?
    @ObservationIgnored public var onTogglePiP: (() -> Void)?
    @ObservationIgnored public var onEscape: (() -> Void)?

    public init() {}

    public func bind(
        owner: UUID,
        onToggleFullscreen: @escaping () -> Void,
        onTogglePiP: @escaping () -> Void,
        onEscape: @escaping () -> Void
    ) {
        activeOwner = owner
        self.onToggleFullscreen = onToggleFullscreen
        self.onTogglePiP = onTogglePiP
        self.onEscape = onEscape
    }

    public func unbind(owner: UUID) {
        guard activeOwner == owner else { return }
        activeOwner = nil
        onToggleFullscreen = nil
        onTogglePiP = nil
        onEscape = nil
    }

    public func toggleFullscreen() {
        onToggleFullscreen?()
    }

    public func togglePiP() {
        onTogglePiP?()
    }

    public func handleEscape() {
        onEscape?()
    }
}

// MARK: - Segregated Library Protocols (ISP)

@MainActor
public protocol SubscriptionStore: AnyObject, Observable {
    func subscriptions() -> [ChannelSummary]
    func isSubscribed(channelID: String) -> Bool
    func isYouTubeSubscription(channelID: String) -> Bool
    func subscribe(_ channel: ChannelSummary)
    func unsubscribe(channelID: String)
    func importTakeoutCSV(_ data: Data) throws -> Int
}

public extension SubscriptionStore {
    func toggleSubscription(_ channel: ChannelSummary) {
        guard !isYouTubeSubscription(channelID: channel.id) else { return }
        if isSubscribed(channelID: channel.id) {
            unsubscribe(channelID: channel.id)
        } else {
            subscribe(channel)
        }
    }
}

@MainActor
public protocol WatchLaterStore: AnyObject, Observable {
    func watchLater() -> [VideoSummary]
    func isInWatchLater(videoID: String) -> Bool
    func setWatchLater(_ saved: Bool, video: VideoSummary)
    func removeFromWatchLater(videoIDs: Set<String>)
}

@MainActor
public protocol WatchHistoryStore: AnyObject, Observable {
    func watchHistory() -> [VideoSummary]
    func recordWatch(_ video: VideoSummary)
    func removeFromHistory(videoIDs: Set<String>)
    func clearHistory()
}

public extension WatchHistoryStore {
    func clearHistory() {
        removeFromHistory(videoIDs: Set(watchHistory().map(\.id)))
    }
}

@MainActor
public protocol PlaybackPositionStore: AnyObject {
    func savePosition(_ seconds: TimeInterval, videoID: String)
    func position(videoID: String) -> TimeInterval?
}

/// The disk cache of streamed tab videos, as Settings shows and clears it.
public protocol VideoCacheManaging: AnyObject, Sendable {
    func diskUsageBytes() -> Int64
    func clearAll()
}

/// Persists the open video tabs so they come back after relaunch.
@MainActor
public protocol VideoTabStore: AnyObject {
    func loadVideoTabs() -> VideoTabsSnapshot
    func saveVideoTabs(_ snapshot: VideoTabsSnapshot)
}

@MainActor
public protocol LibraryStore: SubscriptionStore, WatchLaterStore, WatchHistoryStore, PlaybackPositionStore {}

@MainActor
public protocol YouTubeSubscriptionStore: AnyObject, Observable {
    var youTubeChannel: ChannelSummary? { get }
    var youTubeSubscriptionsUpdatedAt: Date? { get }
    func replaceYouTubeSubscriptions(_ incoming: [ChannelSummary], for channel: ChannelSummary) throws
    func clearYouTubeSubscriptions() throws
    func hideYouTubeSubscriptions()
}
