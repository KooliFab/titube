import AVFoundation
import Core
import Foundation
import Observation
#if os(iOS)
import UIKit
#endif

@MainActor
@Observable
public final class PlayerController: PlayerControlling {
    public private(set) var current: VideoSummary?
    public var presentation: PlayerPresentation = .hidden
    public private(set) var isPlaying = false
    public private(set) var position: TimeInterval = 0
    public private(set) var duration: TimeInterval = 0
    public private(set) var bufferedPosition: TimeInterval = 0
    public private(set) var usingFallback = false
    public private(set) var speed: PlaybackSpeed = .normal
    public private(set) var subtitlesEnabled: Bool
    public private(set) var audioTracks: [AudioTrackOption] = []
    public private(set) var selectedAudioTrackID: String?
    public var canLookForOtherAudioTracks: Bool { web != nil && !usingFallback && !playingLocalFile && audioTracks.count < 2 }
    public private(set) var playbackError: String?
    public private(set) var isLoading = false
    public private(set) var isBuffering = false
    public private(set) var sponsorSegments: [SponsorBlockSegment] = []
    public private(set) var lastSponsorSkip: SponsorSkipEvent?
    public private(set) var isTemporaryBoostActive = false
    public private(set) var volume: Float = 1
    public private(set) var isMuted = false
    public private(set) var mode: PlaybackMode = .video
    public private(set) var musicVisualMode: MusicVisualMode = .song
    public private(set) var queue: [Core.MusicTrack] = []
    public private(set) var currentQueueIndex: Int?
    public private(set) var isShuffled = false
    public private(set) var repeatMode: RepeatMode = .off
    public var autoRadioEnabled = true {
        didSet { updateSystemCommands() }
    }
    public private(set) var sleepTimerRemaining: TimeInterval?
    public private(set) var activeSleepTimer: SleepTimerOption = .off
    public let playerLayer: AVPlayerLayer
    public var isPictureInPictureActive = false {
        didSet { updateLayer() }
    }

    public var currentTrack: Core.MusicTrack? {
        guard let index = currentQueueIndex, queue.indices.contains(index) else {
            return mode == .music ? current.map { Core.MusicTrack(video: $0) } : nil
        }
        return queue[index]
    }

    public var canPlayPrevious: Bool {
        if mode == .video {
            guard let id = current?.id else { return false }
            return videoTabs?.previousID(before: id) != nil
        }
        guard mode == .music, !queue.isEmpty else { return false }
        if position > 3 { return true }
        if repeatMode == .all { return queue.count > 1 }
        return (currentQueueIndex ?? 0) > 0
    }

    public var canPlayNext: Bool {
        if mode == .video {
            guard let id = current?.id else { return false }
            return videoTabs?.nextID(after: id) != nil
        }
        guard mode == .music, !queue.isEmpty else { return false }
        if repeatMode == .all { return queue.count > 1 }
        if (currentQueueIndex ?? 0) + 1 < queue.count { return true }
        // Past the last track, the radio carries on.
        return autoRadioEnabled && !downloadedQueue && fetchRadioQueue != nil
    }

    /// Open video tabs; `nil` keeps the player to a single video, as before tabs existed.
    public let videoTabs: VideoTabs?

    /// The selected tab when it differs from the currently loaded video (`current`), meaning the previous video
    /// continues playing in the background until playback starts on this tab.
    public var standbyTab: VideoTab? {
        guard mode == .video, let active = videoTabs?.activeTab, active.id != current?.id else { return nil }
        return active
    }

    /// Whether the loaded video belongs to an open tab (on screen or playing in the background of another tab).
    private var isPlayingOpenTab: Bool {
        guard mode == .video, let id = current?.id else { return false }
        return videoTabs?.contains(videoID: id) == true
    }

    private let player: AVPlayer
    private let resolver: any StreamResolver
    private let web: (any WebPlaybackEngine)?
    private let maxHeight: @MainActor () -> Int
    private let forceWeb: @MainActor () -> Bool
    private let offlineURL: @MainActor (String) -> URL?
    private let sponsorBlock: SponsorBlockClient?
    private let isSponsorBlockEnabled: @MainActor () -> Bool
    private let sponsorBlockCategories: @MainActor () -> Set<SponsorBlockCategory>
    private let isMusicSponsorBlockEnabled: @MainActor () -> Bool
    private let showSponsorSkipToast: @MainActor () -> Bool
    private let saveSubtitlesPreference: @MainActor (Bool) -> Void
    private let loadPosition: @MainActor (String) -> TimeInterval?
    private let savePosition: @MainActor (TimeInterval, String) -> Void
    private let recordWatch: @MainActor (VideoSummary) -> Void
    private let fetchRadioQueue: (@Sendable (String) async throws -> [Core.MusicTrack])?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var originalQueue: [Core.MusicTrack] = []
    @ObservationIgnored private var radioFetchTask: Task<Void, Never>?
    @ObservationIgnored private var sleepTimerTask: Task<Void, Never>?
    @ObservationIgnored private var wantsPlayback = false
    @ObservationIgnored private var didEnd = false
    /// The current track is only shown, as after a relaunch: nothing is loaded until playback is asked for.
    @ObservationIgnored private var awaitsLoad = false
    @ObservationIgnored private var failedRun: FailedRun?
    @ObservationIgnored private let queueStore: MusicQueueStore?
    @ObservationIgnored private var lastSave = ContinuousClock.now
    @ObservationIgnored private var resolution: Task<Void, Never>?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var autoResumeTask: Task<Void, Never>?
    @ObservationIgnored private var autoResumeAttempts = 0
    @ObservationIgnored private var autoResumeWindowStart: ContinuousClock.Instant?
    @ObservationIgnored private var sponsorLookup: Task<Void, Never>?
    private let autoResumeDelay: Duration
    /// How long the native player may take to get going before the web player takes over.
    private let startupTimeout: Duration
    /// How long the web player may then take to start a music track, which nobody may be watching, before it is skipped.
    private let webStartupTimeout: Duration
    @ObservationIgnored private var suppressedSponsorRanges: [Range<TimeInterval>] = []
    @ObservationIgnored private var pendingSkip: (range: Range<TimeInterval>, sent: ContinuousClock.Instant)?
    @ObservationIgnored private var sponsorToastDismiss: Task<Void, Never>?
    @ObservationIgnored private var nativePrepared = false
    @ObservationIgnored private var nativeSeek: UUID?
    @ObservationIgnored private var nativeObservers: NativeObservers?
    @ObservationIgnored private var nativeAudioGroup: AVMediaSelectionGroup?
    @ObservationIgnored private var didChooseWebAudio = false
    @ObservationIgnored private var nativeSubtitlesGroup: AVMediaSelectionGroup?
    @ObservationIgnored private var nativeMediaLoading: Task<Void, Never>?
    /// The real length of the audio being played, when it is known from something other than the player.
    @ObservationIgnored private var mediaDuration: TimeInterval?
    @ObservationIgnored private var isBackgrounded = false
    @ObservationIgnored private var isScrubbingPreview = false
    @ObservationIgnored private var scrubOrigin: TimeInterval = 0
    @ObservationIgnored private var scrubMovedFrame = false
    @ObservationIgnored private var scrubPendingTarget: TimeInterval?
    @ObservationIgnored private var scrubLastDispatchedTarget: TimeInterval?
    @ObservationIgnored private var scrubLastDispatchedAt: ContinuousClock.Instant?
    @ObservationIgnored private var scrubSeekInFlight = false
    @ObservationIgnored private var scrubThrottleTask: Task<Void, Never>?
    public private(set) var downloadedQueue = false
    public private(set) var radioStartIndex: Int?
    public var occupiedFileID: String? { playingLocalFile && !didEnd ? current?.id : nil }
    @ObservationIgnored public var onFileReleased: (() -> Void)?
    /// Tracks that failed one after the other, starting with the one to come back to if none plays.
    private struct FailedRun {
        let trackID: String
        let position: TimeInterval
        var count = 0
    }
    private struct PriorQueue {
        let items: [Core.MusicTrack]
        let index: Int
        let local: Bool
        let time: TimeInterval
        let playing: Bool
    }
    private var priorQueue: PriorQueue?
    @ObservationIgnored private var undoTask: Task<Void, Never>?
    public var canRestoreQueue: Bool { priorQueue != nil }

    public func restoreQueue() {
        guard let prior = priorQueue else { return }
        priorQueue = nil
        if prior.local {
            let items = prior.items.filter { offlineURL($0.id) != nil }
            guard !items.isEmpty else { return }
            playDownloadedMusic(items, shuffled: false)
            if let index = items.firstIndex(where: { $0.id == prior.items[prior.index].id }), index != 0 {
                playQueueIndex(index)
            }
        } else {
            playMusic(prior.items[prior.index], queue: prior.items, startExpanded: false)
        }
        priorQueue = nil
        if current?.id == prior.items[prior.index].id { seek(to: prior.time) }
        if !prior.playing { pause() }
    }
    private var playingLocalFile = false
    /// Resolves warm tabs' streams ahead of time; `nil` without tabs.
    @ObservationIgnored private let prefetcher: StreamPrefetcher?
    @ObservationIgnored private var memoryMonitor: MemoryPressureMonitor?
    @ObservationIgnored private var memoryConstrainedUntil: ContinuousClock.Instant?
    @ObservationIgnored private var usedPrefetchedURL = false
    /// Keeps tab videos' streamed bytes on disk; `nil` disables the cache.
    @ObservationIgnored private let mediaCache: MediaDiskCache?
    /// How the current item reads through the disk cache, `nil` when it streams directly. Holding it keeps the
    /// route alive: the asset only holds a progressive loader weakly, and an HLS session's routes end with it.
    @ObservationIgnored private var cachedStream: CachedStream?
    /// Serves HLS streams of tab videos through the disk cache.
    @ObservationIgnored private let hlsProxy: HLSCacheProxy?
    /// Records which tab the player shows, to bring it back after the app ends without a proper exit.
    @ObservationIgnored private let journal: TabSessionJournal?
    /// Set when the current video must stream directly: its cached item failed, or AirPlay took over.
    @ObservationIgnored private var cacheBypassed = false
    @ObservationIgnored private var nativeHeight = 0

    /// How many tabs besides the active one have their stream resolved ahead of time.
    static let warmTabLimit = 2
    /// How many tabs keep the frame they stopped on.
    static let tabSnapshotLimit = 8
    /// How long tabs stay cold after the system reports memory pressure.
    static let memoryPressureCooldown: Duration = .seconds(180)
    /// How many tracks in a row may fail before the queue stops skipping ahead.
    static let maxFailedTracks = 3
    #if os(iOS) || os(macOS)
    @ObservationIgnored private var systemSession: SystemPlaybackSession?
    #endif

    public init(
        resolver: any StreamResolver,
        web: (any WebPlaybackEngine)? = nil,
        maxHeight: @escaping @MainActor () -> Int = { 720 },
        forceWeb: @escaping @MainActor () -> Bool = { false },
        offlineURL: @escaping @MainActor (String) -> URL? = { _ in nil },
        sponsorBlock: SponsorBlockClient? = nil,
        isSponsorBlockEnabled: @escaping @MainActor () -> Bool = { true },
        sponsorBlockCategories: @escaping @MainActor () -> Set<SponsorBlockCategory> = { Set(SponsorBlockCategory.allCases) },
        isMusicSponsorBlockEnabled: @escaping @MainActor () -> Bool = { true },
        showSponsorSkipToast: @escaping @MainActor () -> Bool = { true },
        initialSpeed: PlaybackSpeed = .normal,
        subtitlesEnabled: Bool = true,
        saveSubtitlesPreference: @escaping @MainActor (Bool) -> Void = { _ in },
        loadPosition: @escaping @MainActor (String) -> TimeInterval? = { _ in nil },
        savePosition: @escaping @MainActor (TimeInterval, String) -> Void = { _, _ in },
        recordWatch: @escaping @MainActor (VideoSummary) -> Void = { _ in },
        fetchRadioQueue: (@Sendable (String) async throws -> [Core.MusicTrack])? = nil,
        videoTabs: VideoTabs? = nil,
        mediaCache: MediaDiskCache? = nil,
        journal: TabSessionJournal? = nil,
        queueStore: MusicQueueStore? = nil,
        autoResumeDelay: Duration = .milliseconds(700),
        startupTimeout: Duration = .seconds(8),
        webStartupTimeout: Duration = .seconds(20)
    ) {
        let player = AVPlayer()
        player.defaultRate = Float(initialSpeed.rawValue)
        self.player = player
        playerLayer = AVPlayerLayer(player: player)
        self.resolver = resolver
        self.web = web
        self.maxHeight = maxHeight
        self.forceWeb = forceWeb
        self.offlineURL = offlineURL
        self.sponsorBlock = sponsorBlock
        self.isSponsorBlockEnabled = isSponsorBlockEnabled
        self.sponsorBlockCategories = sponsorBlockCategories
        self.isMusicSponsorBlockEnabled = isMusicSponsorBlockEnabled
        self.showSponsorSkipToast = showSponsorSkipToast
        self.speed = initialSpeed
        self.subtitlesEnabled = subtitlesEnabled
        self.saveSubtitlesPreference = saveSubtitlesPreference
        self.loadPosition = loadPosition
        self.savePosition = savePosition
        self.recordWatch = recordWatch
        self.fetchRadioQueue = fetchRadioQueue
        self.videoTabs = videoTabs
        self.mediaCache = videoTabs == nil ? nil : mediaCache
        hlsProxy = self.mediaCache.map { HLSCacheProxy(cache: $0) }
        self.journal = videoTabs == nil ? nil : journal
        hlsProxy?.start()
        self.autoResumeDelay = autoResumeDelay
        self.startupTimeout = startupTimeout
        self.webStartupTimeout = webStartupTimeout
        self.queueStore = queueStore
        prefetcher = videoTabs == nil ? nil : StreamPrefetcher(resolver: resolver)
        if videoTabs != nil {
            memoryMonitor = MemoryPressureMonitor { [weak self] in self?.handleMemoryPressure() }
        }
    }

    /// Plays `video`. With tabs, the video replaces the active tab when the player is expanded, selects its tab
    /// when it is already open, and opens in a new tab after the active one when hidden or minimized.
    public func play(_ video: VideoSummary) {
        if let videoTabs {
            if videoTabs.contains(videoID: video.id) {
                videoTabs.select(id: video.id)
                videoTabs.updateMetadata(video)
            } else if presentation == .expanded, mode == .video, videoTabs.activeID != nil {
                videoTabs.replaceActive(with: video)
            } else {
                videoTabs.open(video)
            }
        }
        playVideo(video, targetPresentation: .expanded)
    }

    private func playVideo(
        _ video: VideoSummary,
        targetPresentation: PlayerPresentation,
        resumeAt: TimeInterval? = nil,
        autoplay: Bool = true
    ) {
        let local = localMedia(for: video.id, audioOnly: false)
        downloadedQueue = false
        if mode == .video, current?.id == video.id, playbackError == nil, playingLocalFile == (local != nil) {
            presentation = targetPresentation
            if let resumeAt { seek(to: resumeAt) }
            if autoplay { setPlaying(true) }
            updateSystemCommands()
            return
        }
        captureTabSnapshot()
        mode = .video
        musicVisualMode = .song
        priorQueue = nil
        downloadedQueue = false
        radioStartIndex = nil
        queue = []
        originalQueue = []
        currentQueueIndex = nil
        isShuffled = false
        queueStore?.clear()
        radioFetchTask?.cancel()
        radioFetchTask = nil
        startItem(
            video: video,
            album: nil,
            targetPresentation: targetPresentation,
            resumeAt: resumeAt,
            preferAudioOnly: false,
            autoplay: autoplay
        )
    }

    // MARK: - Video tabs

    /// A late lookup can still name a background tab, but must never rename a different video.
    public func applyOriginalTitle(_ title: String, videoID: String) {
        guard !title.isEmpty else { return }
        videoTabs?.setOriginalTitle(title, videoID: videoID)
        guard mode == .video, current?.id == videoID, current?.title != title else { return }
        current?.title = title
        #if os(iOS) || os(macOS)
        systemSession?.updateTitle(title)
        #endif
    }

    public func openInTab(_ video: VideoSummary) {
        guard let videoTabs else {
            play(video)
            return
        }
        videoTabs.open(video)
        playVideo(video, targetPresentation: .expanded)
    }

    public func openInBackgroundTab(_ video: VideoSummary) {
        guard let videoTabs else { return }
        videoTabs.openInBackground(video)
        updateSystemCommands()
        refreshTabTiers()
    }

    public func selectTab(id: String) {
        guard let videoTabs, let tab = videoTabs.select(id: id) else { return }
        if mode == .video, current != nil {
            // Keep the currently loaded video playing in the background until playback starts on this tab.
            if presentation == .hidden { presentation = .expanded }
            updateSystemCommands()
            refreshTabTiers()
            return
        }
        playTab(tab, autoplay: false)
    }

    public func playSelectedTab(at seconds: TimeInterval? = nil) {
        guard let tab = standbyTab else {
            if let seconds { seek(to: seconds) }
            setPlaying(true)
            return
        }
        let target: PlayerPresentation = presentation == .hidden ? .expanded : presentation
        playVideo(tab.video, targetPresentation: target, resumeAt: seconds, autoplay: true)
    }

    /// Brings back the tab the player showed when the app last ended without a proper exit: selected, in the
    /// minimized player, paused at its saved position.
    public func restoreTab(id: String) {
        guard current == nil, let tab = videoTabs?.select(id: id) else {
            journal?.recovered()
            return
        }
        playVideo(tab.video, targetPresentation: .minimized, autoplay: false)
    }

    public func closeTab(id: String) {
        guard let videoTabs, videoTabs.contains(videoID: id) else { return }
        let closingPlayingTab = mode == .video && current?.id == id
        let wasViewingClosedTab = videoTabs.activeID == id
        let shouldPlay = wantsPlayback || didEnd
        let successor = videoTabs.close(id: id)
        guard closingPlayingTab else {
            updateSystemCommands()
            refreshTabTiers()
            return
        }
        if let successor {
            playTab(successor, autoplay: wasViewingClosedTab ? shouldPlay : false)
        } else {
            close()
        }
    }

    public func moveTabs(fromOffsets: IndexSet, toOffset: Int) {
        videoTabs?.move(fromOffsets: fromOffsets, toOffset: toOffset)
        updateSystemCommands()
        refreshTabTiers()
    }

    public func nextTab() {
        guard let id = videoTabs?.nextID else { return }
        selectTab(id: id)
    }

    public func previousTab() {
        guard let id = videoTabs?.previousID else { return }
        selectTab(id: id)
    }

    /// Plays a tab's video from its saved position, keeping the player's current size.
    private func playTab(_ tab: VideoTab, autoplay: Bool) {
        let target: PlayerPresentation = presentation == .hidden ? .expanded : presentation
        playVideo(tab.video, targetPresentation: target, autoplay: autoplay)
    }

    /// Records the finished video in watch history, marks its tab watched, and when auto-advance moves to the next
    /// unwatched tab, removes the finished tab from the tab bar.
    private func advanceTabsAfterEnd() {
        guard mode == .video, let finished = current else { return }
        let finishedVideo = videoTabs?.tab(videoID: finished.id)?.video ?? finished
        recordWatch(finishedVideo)
        guard let videoTabs, videoTabs.contains(videoID: finished.id) else { return }
        videoTabs.setWatched(true, id: finished.id)
        guard videoTabs.autoAdvance, let nextID = videoTabs.nextUnwatchedID(after: finished.id) else {
            updateSystemCommands()
            refreshTabTiers()
            return
        }
        let wasViewingFinished = videoTabs.activeID == finished.id
        guard let nextTab = wasViewingFinished
            ? videoTabs.select(id: nextID)
            : videoTabs.tab(videoID: nextID) else {
            updateSystemCommands()
            refreshTabTiers()
            return
        }
        videoTabs.close(id: finished.id)
        playTab(nextTab, autoplay: true)
    }

    // MARK: - Tab tiers

    /// Whether memory pressure was reported recently, which keeps every tab but the active one cold.
    private var isMemoryConstrained: Bool {
        guard let memoryConstrainedUntil else { return false }
        return ContinuousClock.now < memoryConstrainedUntil
    }

    /// Resolves the warm tabs' streams once the playing tab is ready natively, and forgets the others'.
    private func refreshTabTiers() {
        guard let prefetcher, let videoTabs else { return }
        let height = max(1, maxHeight())
        guard isPlayingOpenTab, !isMemoryConstrained, !forceWeb(),
              !ProcessInfo.processInfo.isLowPowerModeEnabled else {
            prefetcher.prefetch([], maxHeight: height)
            return
        }
        // Wait for the playing video so warming never competes with it.
        guard nativePrepared, !usingFallback else { return }
        var warm: [String] = []
        if let standbyID = standbyTab?.id { warm.append(standbyID) }
        for id in videoTabs.warmIDs(limit: Self.warmTabLimit) where id != current?.id && !warm.contains(id) {
            warm.append(id)
            if warm.count >= Self.warmTabLimit { break }
        }
        prefetcher.prefetch(warm.filter { offlineURL($0) == nil }, maxHeight: height)
        videoTabs.trimSnapshots(limit: Self.tabSnapshotLimit)
    }

    /// Makes every tab but the active one cold: drops resolved streams and snapshots, and stops warming tabs for a while.
    func handleMemoryPressure() {
        memoryConstrainedUntil = .now + Self.memoryPressureCooldown
        prefetcher?.purge()
        videoTabs?.dropSnapshots()
    }

    /// Keeps the frame the active tab's video is leaving, for its tab thumbnail.
    private func captureTabSnapshot() {
        guard let videoTabs, mode == .video, let id = current?.id, videoTabs.contains(videoID: id),
              nativePrepared, !usingFallback, !isMemoryConstrained, let item = player.currentItem else { return }
        // AVAsset is immutable once loaded; the generator only reads it.
        nonisolated(unsafe) let asset = item.asset
        let time = item.currentTime()
        // A cached asset reads through its loader or proxy session, which the asset does not retain.
        let stream = cachedStream
        Task { [weak self] in
            let image = await TabSnapshotter.image(of: asset, at: time)
            withExtendedLifetime(stream) {}
            guard let image,
                  let self, !self.isMemoryConstrained, let videoTabs = self.videoTabs else { return }
            videoTabs.setSnapshot(image, for: id)
            videoTabs.trimSnapshots(limit: Self.tabSnapshotLimit)
        }
    }

    // MARK: - Disk cache

    /// A loader that plays `url` through the disk cache, for progressive streams of tab videos.
    private func makeCachedStream(for url: URL, height: Int) -> CachedStream? {
        guard let mediaCache, mode == .video, !cacheBypassed, !playingLocalFile, !player.isExternalPlaybackActive,
              let id = current?.id, videoTabs?.contains(videoID: id) == true else { return nil }
        if Self.isHLSPlaylist(url) {
            return hlsProxy?.session(videoID: id, url: url).map(CachedStream.hls)
        }
        guard !Self.isStreamingPlaylist(url) else { return nil }
        let entry = mediaCache.entry(videoID: id, streamKey: Self.streamKey(of: url, height: height))
        return CachingResourceLoader(url: url, entry: entry).map(CachedStream.progressive)
    }

    /// Identifies the stream format within a video, so a fresh URL for the same format finds its cached bytes.
    nonisolated static func streamKey(of url: URL, height: Int) -> String {
        let itag = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "itag" }?.value
        return itag.map { "itag" + $0 } ?? "h\(height)"
    }

    /// HLS playlists, which play through `HLSCacheProxy`.
    nonisolated static func isHLSPlaylist(_ url: URL) -> Bool {
        let path = url.path.lowercased()
        return url.pathExtension.lowercased() == "m3u8" || path.contains("/hls_variant/") || path.contains("/hls_playlist/")
    }

    /// HLS and DASH manifests, which AVFoundation fetches piece by piece itself: a resource loader cannot cache them.
    nonisolated static func isStreamingPlaylist(_ url: URL) -> Bool {
        let path = url.path.lowercased()
        return ["m3u8", "mpd"].contains(url.pathExtension.lowercased())
            || path.contains("/manifest/") || path.contains("hls_playlist")
            || url.host?.lowercased().hasPrefix("manifest.") == true
    }

    private func trimMediaCache() {
        guard let mediaCache, cachedStream != nil else { return }
        let open = Set(videoTabs?.tabs.map(\.id) ?? [])
        hlsProxy?.setOpenVideoIDs(open)
        Task.detached(priority: .utility) { mediaCache.trim(keepingOpen: open) }
    }

    /// AirPlay receivers fetch the stream themselves and cannot read through the app's cache: hand them the
    /// stream's own URL, resuming where playback is.
    fileprivate func externalPlaybackChanged(_ request: UUID) {
        guard generation == request, player.isExternalPlaybackActive, !usingFallback, let stream = cachedStream else { return }
        cacheBypassed = true
        if let time = player.currentItem?.currentTime().seconds, time.isFinite { position = bounded(time) }
        nativePrepared = false
        isLoading = true
        startNative(url: stream.originalURL, height: nativeHeight, request: request)
    }

    /// The URL prefetched for a warm tab, when one is ready.
    var prefetchedVideoIDs: Set<String> { prefetcher?.resolvedIDs ?? [] }

    public func playMusic(_ track: Core.MusicTrack, queue incomingQueue: [Core.MusicTrack] = [], startExpanded: Bool = false) {
        captureTabSnapshot()
        radioFetchTask?.cancel()
        radioStartIndex = nil
        let wasDownloaded = downloadedQueue
        downloadedQueue = false
        if mode == .music, let index = currentQueueIndex, queue.indices.contains(index),
           !queue.isEmpty, queue.map(\.id) != incomingQueue.map(\.id) {
            priorQueue = PriorQueue(items: queue, index: index, local: wasDownloaded, time: position, playing: wantsPlayback)
            undoTask?.cancel()
            undoTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                self?.priorQueue = nil
            }
        }
        let resolvedQueue: [Core.MusicTrack]
        if incomingQueue.isEmpty {
            resolvedQueue = [track]
        } else if incomingQueue.contains(where: { $0.id == track.id }) {
            resolvedQueue = incomingQueue
        } else {
            resolvedQueue = [track] + incomingQueue
        }

        let sameTrack = mode == .music && current?.id == track.id && playbackError == nil
            && (offlineURL(track.id) == nil || playingLocalFile || musicVisualMode == .video)
        mode = .music
        queue = resolvedQueue
        originalQueue = resolvedQueue
        isShuffled = false
        currentQueueIndex = resolvedQueue.firstIndex(where: { $0.id == track.id }) ?? 0

        if sameTrack {
            if startExpanded { presentation = .expanded }
            setPlaying(true)
            updateSystemCommands()
            return
        }

        let nextPresentation: PlayerPresentation = startExpanded
            ? .expanded
            : (presentation == .expanded ? .expanded : .minimized)
        startItem(
            video: track.videoSummary,
            album: track.album,
            targetPresentation: nextPresentation,
            resumeAt: offlineURL(track.id) == nil ? 0 : nil,
            preferAudioOnly: musicVisualMode == .song
        )
    }

    public func playDownloadedMusic(_ tracks: [Core.MusicTrack], shuffled: Bool) {
        let available = tracks.filter { offlineURL($0.id) != nil }
        let ordered = shuffled ? available.shuffled() : available
        guard let first = ordered.first else { return }
        musicVisualMode = .song
        playMusic(first, queue: ordered, startExpanded: false)
        originalQueue = available
        isShuffled = shuffled
        downloadedQueue = true
        updateSystemCommands()
    }

    /// Brings back the queue of the previous run, paused where it stopped. Nothing loads, and other apps keep the
    /// audio, until playback is asked for.
    public func restoreSavedQueue() {
        guard current == nil, let saved = queueStore?.load() else { return }
        var tracks = saved.tracks
        var original = saved.originalTracks
        if saved.isDownloaded {
            tracks.removeAll { offlineURL($0.id) == nil }
            original.removeAll { offlineURL($0.id) == nil }
        }
        let savedID = saved.tracks[saved.index].id
        guard !tracks.isEmpty else {
            queueStore?.clear()
            return
        }
        let match = tracks.indices.contains(saved.index) && tracks[saved.index].id == savedID
            ? saved.index : tracks.firstIndex { $0.id == savedID }
        queue = tracks
        originalQueue = original
        isShuffled = saved.isShuffled
        repeatMode = saved.repeatMode
        downloadedQueue = saved.isDownloaded
        mode = .music
        presentation = .minimized
        #if os(iOS)
        // The car and the Lock Screen can then resume playback without the app being opened first.
        if systemSession == nil { systemSession = SystemPlaybackSession(controller: self) }
        #endif
        showUnloaded(index: match ?? 0, position: match == nil ? 0 : loadPosition(savedID) ?? 0)
    }

    /// Shows a queued track, paused, without loading it.
    private func showUnloaded(index: Int, position start: TimeInterval) {
        let track = queue[index]
        resetMedia()
        currentQueueIndex = index
        current = track.videoSummary
        duration = Self.validTime(track.duration) ?? 0
        position = bounded(start)
        if duration > 0, position >= duration { position = 0 }
        awaitsLoad = true
        updateLayer()
        #if os(iOS) || os(macOS)
        systemSession?.setVideo(track.videoSummary, album: track.album, mode: .music)
        #endif
        updateSystemCommands()
        updateSystem()
    }

    /// Loads the current track where it stopped: it was only shown so far, or it failed and is worth another try.
    private func reloadCurrentTrack() {
        guard let track = currentTrack, !downloadedQueue || offlineURL(track.id) != nil else { return }
        startItem(
            video: track.videoSummary,
            album: track.album,
            targetPresentation: presentation == .hidden ? .minimized : presentation,
            resumeAt: position,
            preferAudioOnly: musicVisualMode == .song
        )
    }

    /// Moves on from a track that cannot play. When several fail in a row the network is the likely cause, so the
    /// queue goes back to the first of them and waits, paused.
    private func skipFailedTrack() {
        guard mode == .music, repeatMode != .one, let id = current?.id else { return }
        var run = failedRun ?? FailedRun(trackID: id, position: position)
        run.count += 1
        if run.count < Self.maxFailedTracks, canPlayNext {
            nextTrack()
            failedRun = run
        } else if run.count > 1, let index = queue.firstIndex(where: { $0.id == run.trackID }) {
            showUnloaded(index: index, position: run.position)
        }
    }

    public func enqueueNext(_ track: Core.MusicTrack) {
        if mode != .music || queue.isEmpty {
            playMusic(track, queue: [track], startExpanded: false)
            return
        }
        let insertIndex = min(queue.count, (currentQueueIndex ?? -1) + 1)
        queue.insert(track, at: insertIndex)
        originalQueue.append(track)
        updateSystemCommands()
    }

    public func appendToQueue(_ track: Core.MusicTrack) {
        if mode != .music || queue.isEmpty {
            playMusic(track, queue: [track], startExpanded: false)
            return
        }
        queue.append(track)
        originalQueue.append(track)
        updateSystemCommands()
    }

    public func playQueueIndex(_ index: Int) {
        guard queue.indices.contains(index) else { return }
        if downloadedQueue && offlineURL(queue[index].id) == nil { return }
        radioFetchTask?.cancel()
        mode = .music
        currentQueueIndex = index
        let track = queue[index]
        let targetPresentation: PlayerPresentation = presentation == .expanded ? .expanded : .minimized
        startItem(
            video: track.videoSummary,
            album: track.album,
            targetPresentation: targetPresentation,
            resumeAt: 0,
            preferAudioOnly: musicVisualMode == .song
        )
    }

    public func moveQueueItem(fromOffsets: IndexSet, toOffset: Int) {
        let activeID = currentTrack?.id
        let moving = fromOffsets.sorted().compactMap { queue.indices.contains($0) ? queue[$0] : nil }
        for index in fromOffsets.sorted(by: >) where queue.indices.contains(index) {
            queue.remove(at: index)
        }
        let adjusted = toOffset - fromOffsets.filter { $0 < toOffset }.count
        let clamped = max(0, min(queue.count, adjusted))
        queue.insert(contentsOf: moving, at: clamped)
        if let activeID {
            currentQueueIndex = queue.firstIndex(where: { $0.id == activeID })
        }
        if !isShuffled { originalQueue = queue }
        updateSystemCommands()
    }

    public func removeQueueItem(at index: Int) {
        guard queue.indices.contains(index) else { return }
        let removed = queue.remove(at: index)
        originalQueue.removeAll { $0.id == removed.id }
        if queue.isEmpty {
            close()
            return
        }
        if index == currentQueueIndex {
            playQueueIndex(min(index, queue.count - 1))
        } else if let currentIndex = currentQueueIndex, index < currentIndex {
            currentQueueIndex = currentIndex - 1
            updateSystemCommands()
        } else {
            updateSystemCommands()
        }
    }

    public func nextTrack() {
        if mode == .video, let videoTabs, let id = current?.id, let nextID = videoTabs.nextID(after: id) {
            guard let tab = videoTabs.select(id: nextID) else { return }
            playTab(tab, autoplay: true)
            return
        }
        guard mode == .music, !queue.isEmpty, let index = currentQueueIndex else { return }
        if downloadedQueue {
            let remaining = queue.indices.filter { offlineURL(queue[$0].id) != nil }
            if repeatMode == .one && remaining.contains(index) {
                seek(to: 0)
                setPlaying(true)
            } else if let next = remaining.first(where: { $0 > index }) ?? (repeatMode == .all ? remaining.first : nil) {
                playQueueIndex(next)
            } else if offlineURL(queue[index].id) == nil {
                close()
            } else {
                pause()
            }
            return
        }
        if repeatMode == .one {
            seek(to: 0)
            setPlaying(true)
            return
        }
        let nextIndex = index + 1
        if nextIndex < queue.count {
            playQueueIndex(nextIndex)
        } else if repeatMode == .all {
            playQueueIndex(0)
        } else if autoRadioEnabled {
            triggerAutoRadioIfAvailable()
        }
    }

    public func previousTrack() {
        if mode == .video, let videoTabs, let id = current?.id, let prevID = videoTabs.previousID(before: id) {
            guard let tab = videoTabs.select(id: prevID) else { return }
            playTab(tab, autoplay: true)
            return
        }
        guard mode == .music, !queue.isEmpty, let index = currentQueueIndex else { return }
        if downloadedQueue && position <= 3 {
            let options = queue.indices.filter { offlineURL(queue[$0].id) != nil }
            if let previous = options.last(where: { $0 < index }) ?? (repeatMode == .all ? options.last : nil) {
                playQueueIndex(previous)
            } else { seek(to: 0) }
            return
        }
        if position > 3 {
            seek(to: 0)
            return
        }
        if index > 0 {
            playQueueIndex(index - 1)
        } else if repeatMode == .all {
            playQueueIndex(queue.count - 1)
        } else {
            seek(to: 0)
        }
    }

    public func toggleShuffle() {
        guard mode == .music, !queue.isEmpty else {
            isShuffled.toggle()
            return
        }
        let active = currentTrack
        isShuffled.toggle()
        if isShuffled {
            originalQueue = queue
            var remaining = queue.filter { $0.id != active?.id }
            remaining.shuffle()
            if let active {
                queue = [active] + remaining
                currentQueueIndex = 0
            } else {
                queue = remaining
            }
        } else {
            queue = originalQueue.isEmpty ? queue : originalQueue
            if let active {
                currentQueueIndex = queue.firstIndex(where: { $0.id == active.id }) ?? 0
            }
        }
        updateSystemCommands()
    }

    public func cycleRepeatMode() {
        setRepeatMode(repeatMode.next)
    }

    func setRepeatMode(_ next: RepeatMode) {
        repeatMode = next
        updateSystemCommands()
    }

    public func setMusicVisualMode(_ nextMode: MusicVisualMode) {
        guard !downloadedQueue, musicVisualMode != nextMode else { return }
        musicVisualMode = nextMode
        guard mode == .music, let track = currentTrack else { return }
        let resumeAt = position
        let shouldPlay = wantsPlayback
        let targetPresentation = presentation == .hidden ? .expanded : presentation
        startItem(
            video: track.videoSummary,
            album: track.album,
            targetPresentation: targetPresentation,
            resumeAt: resumeAt,
            preferAudioOnly: nextMode == .song,
            autoplay: shouldPlay
        )
    }

    public func setSleepTimer(_ option: SleepTimerOption) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        activeSleepTimer = option
        guard let total = option.duration else {
            sleepTimerRemaining = nil
            applyAudioLevel()
            return
        }
        sleepTimerRemaining = total
        sleepTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, let remaining = self.sleepTimerRemaining else { break }
                let next = max(0, remaining - 1)
                self.sleepTimerRemaining = next
                if next <= 3, next > 0 {
                    let factor = Float(next / 3.0)
                    self.player.volume = self.volume * factor
                }
                if next <= 0 {
                    self.setPlaying(false)
                    self.activeSleepTimer = .off
                    self.sleepTimerRemaining = nil
                    self.applyAudioLevel()
                    break
                }
            }
        }
    }

    private func localMedia(for id: String, audioOnly: Bool) -> URL? {
        guard let file = offlineURL(id), audioOnly || file.pathExtension.lowercased() != "m4a" else { return nil }
        return file
    }

    private func startItem(
        video: VideoSummary,
        album: String?,
        targetPresentation: PlayerPresentation,
        resumeAt explicitStart: TimeInterval?,
        preferAudioOnly: Bool,
        autoplay: Bool = true
    ) {
        let local = localMedia(for: video.id, audioOnly: preferAudioOnly)
        let useLocal = local != nil
        persist()
        resetMedia()
        playingLocalFile = useLocal
        current = video
        presentation = targetPresentation
        journal?.showing(videoID: mode == .video && videoTabs?.contains(videoID: video.id) == true ? video.id : nil)
        duration = Self.validTime(video.duration) ?? 0
        usedPrefetchedURL = false
        cacheBypassed = false
        let initialPosition = explicitStart ?? loadPosition(video.id) ?? 0
        position = bounded(initialPosition)
        if duration > 0, position >= duration { position = 0 }
        isLoading = true
        wantsPlayback = autoplay
        lastSave = .now
        #if os(iOS) || os(macOS)
        if systemSession == nil { systemSession = SystemPlaybackSession(controller: self) }
        systemSession?.activate(mode: mode)
        systemSession?.setVideo(video, album: album, mode: mode)
        updateSystemCommands()
        #endif
        #if os(iOS)
        isBackgrounded = UIApplication.shared.applicationState == .background
        #endif
        updateLayer()
        updateSystem()
        let request = generation
        if useLocal, let local {
            if local.pathExtension.lowercased() == "m4a" {
                resolution = Task { [weak self] in
                    let measured = await LocalAudioDuration.measure(local)
                    guard !Task.isCancelled, let self, self.generation == request else { return }
                    self.mediaDuration = measured
                    self.armWatchdog(request)
                    self.startNative(url: local, height: 100_000, request: request)
                }
            } else {
                armWatchdog(request)
                startNative(url: local, height: 100_000, request: request)
            }
            return
        }
        if let sponsorBlock, isSponsorBlockEnabled() {
            var categories = sponsorBlockCategories()
            if mode == .music {
                if isMusicSponsorBlockEnabled() {
                    categories.insert(.musicOfftopic)
                } else {
                    categories.remove(.musicOfftopic)
                }
            }
            if !categories.isEmpty {
                sponsorLookup = Task { [weak self] in
                    guard let segments = try? await sponsorBlock.detailedSegments(for: video.id, categories: categories),
                          !Task.isCancelled, let self, self.generation == request else { return }
                    self.sponsorSegments = segments
                    self.skipSponsorSegmentIfPlaying()
                }
            }
        }
        guard !forceWeb() else {
            beginFallback(request)
            return
        }

        let height = max(1, maxHeight())
        armWatchdog(request)
        if !preferAudioOnly, mode == .video, let prefetched = prefetcher?.url(videoID: video.id, maxHeight: height) {
            usedPrefetchedURL = true
            startNative(url: prefetched, height: height, request: request)
            return
        }
        resolveStream(videoID: video.id, height: height, audioOnly: preferAudioOnly, request: request)
    }

    private func resolveStream(videoID: String, height: Int, audioOnly: Bool, request: UUID) {
        resolution = Task { [weak self, resolver] in
            do {
                let url = audioOnly
                    ? try await resolver.resolveAudioOnly(videoID: videoID)
                    : try await resolver.resolve(videoID: videoID, maxHeight: height)
                guard !Task.isCancelled, let self, self.generation == request else { return }
                if audioOnly { self.mediaDuration = StreamDuration.stated(in: url) }
                self.startNative(url: url, height: height, request: request)
            } catch {
                guard !Task.isCancelled else { return }
                self?.beginFallback(request)
            }
        }
    }

    private func triggerAutoRadioIfAvailable() {
        guard mode == .music, !downloadedQueue, autoRadioEnabled, let seedID = current?.id, let fetchRadioQueue else { return }
        radioFetchTask?.cancel()
        radioFetchTask = Task { [weak self] in
            guard let tracks = try? await fetchRadioQueue(seedID), !Task.isCancelled, let self, self.current?.id == seedID, !self.downloadedQueue, self.autoRadioEnabled else { return }
            let existingIDs = Set(self.queue.map(\.id))
            let additions = tracks.filter { !existingIDs.contains($0.id) }
            guard !additions.isEmpty else { return }
            let nextIndex = self.queue.count
            if self.radioStartIndex == nil { self.radioStartIndex = nextIndex }
            self.queue.append(contentsOf: additions)
            self.originalQueue.append(contentsOf: additions)
            self.playQueueIndex(nextIndex)
        }
    }

    private func updateSystemCommands() {
        #if os(iOS) || os(macOS)
        systemSession?.updateTransportCommands(
            mode: mode,
            // In a queue, going back from the first track starts it over.
            canPrevious: mode == .music ? !queue.isEmpty : canPlayPrevious,
            canNext: canPlayNext,
            isShuffled: isShuffled,
            repeatMode: repeatMode
        )
        #endif
        saveQueue()
    }

    private func saveQueue() {
        guard let queueStore, mode == .music, let index = currentQueueIndex, queue.indices.contains(index) else { return }
        queueStore.save(SavedMusicQueue(
            tracks: queue,
            originalTracks: originalQueue,
            index: index,
            isShuffled: isShuffled,
            repeatMode: repeatMode,
            isDownloaded: downloadedQueue
        ))
    }

    public func togglePlay() {
        if presentation == .expanded, standbyTab != nil {
            playSelectedTab(at: nil)
            return
        }
        toggleCurrentPlayback()
    }

    func toggleCurrentPlayback() {
        setPlaying(!wantsPlayback)
    }

    public func pause() {
        setPlaying(false)
    }

    func setPlaying(_ playing: Bool) {
        guard current != nil else { return }
        if playing, mode == .music, awaitsLoad || playbackError != nil {
            reloadCurrentTrack()
            return
        }
        guard playbackError == nil else { return }
        if isScrubbingPreview { clearScrubPreviewState() }
        if didEnd && playing { seek(to: 0) }
        wantsPlayback = playing
        if playing {
            resetAutoResumeBudget()
        } else {
            cancelAutoResume()
            isBuffering = false
        }
        if usingFallback {
            web?.setPlaying(playing)
            if playing && !isPlaying && !isLoading { isBuffering = true }
        } else if playing {
            if nativePrepared, nativeSeek == nil {
                player.playImmediately(atRate: Float(effectiveSpeed.rawValue))
            }
            if isLoading, watchdog == nil { armWatchdog(generation) }
        } else {
            player.pause()
        }
        if !playing {
            watchdog?.cancel()
            watchdog = nil
            isPlaying = false
            persist()
        }
        updateSystem()
    }

    public func seek(to seconds: TimeInterval) {
        guard current != nil, seconds.isFinite else { return }
        if isScrubbingPreview { clearScrubPreviewState() }
        pendingSkip = nil
        didEnd = false
        resetAutoResumeBudget()
        position = bounded(seconds)
        if usingFallback {
            web?.seek(to: position)
            if wantsPlayback {
                isBuffering = !isLoading
                web?.setPlaying(true)
            }
        } else if nativePrepared {
            if wantsPlayback { isBuffering = !isLoading }
            seekNative()
        }
        persist()
        updateSystem()
    }

    public func beginScrubPreview() {
        guard current != nil, playbackError == nil, !isScrubbingPreview else { return }
        guard usingFallback || nativePrepared else { return }
        clearScrubPreviewState()
        isScrubbingPreview = true
        scrubOrigin = position
        cancelAutoResume()
        if usingFallback {
            web?.beginScrubPreview()
        } else {
            nativeSeek = nil
            player.pause()
        }
    }

    public func updateScrubPreview(to seconds: TimeInterval) {
        guard isScrubbingPreview, current != nil, seconds.isFinite else { return }
        scrubPendingTarget = bounded(seconds)
        if usingFallback {
            scheduleWebScrubPreviewIfNeeded()
        } else {
            scheduleNativeScrubSeekIfNeeded()
        }
    }

    public func endScrubPreview(commitTo seconds: TimeInterval?) {
        guard isScrubbingPreview else {
            if let seconds { seek(to: seconds) }
            return
        }
        let origin = scrubOrigin
        let moved = scrubMovedFrame
        clearScrubPreviewState()

        if usingFallback {
            if let seconds, seconds.isFinite {
                pendingSkip = nil
                didEnd = false
                resetAutoResumeBudget()
                position = bounded(seconds)
                web?.endScrubPreview(commitTo: position)
                if wantsPlayback { isBuffering = !isLoading }
                persist()
                updateSystem()
            } else {
                web?.endScrubPreview(commitTo: nil)
            }
            return
        }

        if let seconds, seconds.isFinite {
            seek(to: seconds)
        } else if nativePrepared {
            if moved {
                position = origin
                seekNative()
            } else if wantsPlayback {
                player.playImmediately(atRate: Float(effectiveSpeed.rawValue))
            }
        }
    }

    private func clearScrubPreviewState() {
        isScrubbingPreview = false
        scrubMovedFrame = false
        scrubPendingTarget = nil
        scrubLastDispatchedTarget = nil
        scrubLastDispatchedAt = nil
        scrubSeekInFlight = false
        scrubThrottleTask?.cancel()
        scrubThrottleTask = nil
    }

    private func isTimeBuffered(_ seconds: TimeInterval) -> Bool {
        if playingLocalFile { return true }
        guard let item = player.currentItem else { return false }
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        return item.loadedTimeRanges.contains { CMTimeRangeContainsTime($0.timeRangeValue, time: target) }
    }

    private func scheduleNativeScrubSeekIfNeeded() {
        guard isScrubbingPreview, !usingFallback, nativePrepared,
              !scrubSeekInFlight, let target = scrubPendingTarget else { return }

        let localOrBuffered = isTimeBuffered(target)
        let minInterval: Duration = localOrBuffered ? .milliseconds(50) : .milliseconds(180)
        let minDelta: TimeInterval = localOrBuffered ? 0.25 : 1.0

        if let lastTarget = scrubLastDispatchedTarget, abs(target - lastTarget) < minDelta {
            return
        }

        let now = ContinuousClock.now
        if let lastAt = scrubLastDispatchedAt {
            let elapsed = lastAt.duration(to: now)
            if elapsed < minInterval {
                scheduleScrubThrottle(after: minInterval - elapsed)
                return
            }
        }

        scrubThrottleTask?.cancel()
        scrubThrottleTask = nil
        dispatchNativeScrubSeek(to: target, localOrBuffered: localOrBuffered)
    }

    private func dispatchNativeScrubSeek(to target: TimeInterval, localOrBuffered: Bool) {
        let request = generation
        scrubSeekInFlight = true
        scrubMovedFrame = true
        scrubLastDispatchedTarget = target
        scrubLastDispatchedAt = .now

        let time = CMTime(seconds: target, preferredTimescale: 600)
        let tolerance = CMTime(seconds: localOrBuffered ? 0.35 : 1.0, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == request, self.isScrubbingPreview else { return }
                self.scrubSeekInFlight = false
                self.scheduleNativeScrubSeekIfNeeded()
            }
        }
    }

    private func scheduleWebScrubPreviewIfNeeded() {
        guard isScrubbingPreview, usingFallback, let target = scrubPendingTarget else { return }
        let minInterval: Duration = .milliseconds(80)
        if let lastTarget = scrubLastDispatchedTarget, abs(target - lastTarget) < 0.25 {
            return
        }

        let now = ContinuousClock.now
        if let lastAt = scrubLastDispatchedAt {
            let elapsed = lastAt.duration(to: now)
            if elapsed < minInterval {
                scheduleScrubThrottle(after: minInterval - elapsed)
                return
            }
        }

        scrubThrottleTask?.cancel()
        scrubThrottleTask = nil
        scrubMovedFrame = true
        scrubLastDispatchedTarget = target
        scrubLastDispatchedAt = now
        web?.updateScrubPreview(to: target)
    }

    private func scheduleScrubThrottle(after delay: Duration) {
        guard scrubThrottleTask == nil else { return }
        let request = generation
        scrubThrottleTask = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, self.generation == request, self.isScrubbingPreview else { return }
            self.scrubThrottleTask = nil
            if self.usingFallback {
                self.scheduleWebScrubPreviewIfNeeded()
            } else {
                self.scheduleNativeScrubSeekIfNeeded()
            }
        }
    }

    public func setSpeed(_ speed: PlaybackSpeed) {
        self.speed = speed
        applyEffectiveSpeed()
        updateSystem()
    }

    public func setTemporaryBoost(_ active: Bool) {
        guard isTemporaryBoostActive != active else { return }
        isTemporaryBoostActive = active
        applyEffectiveSpeed()
        updateSystem()
    }

    private var effectiveSpeed: PlaybackSpeed {
        isTemporaryBoostActive ? .double : speed
    }

    private func applyEffectiveSpeed() {
        let target = effectiveSpeed
        player.defaultRate = Float(target.rawValue)
        if usingFallback {
            web?.setSpeed(target)
        } else if isPlaying {
            player.rate = Float(target.rawValue)
        }
    }

    public func undoLastSponsorSkip() {
        guard let skip = lastSponsorSkip else { return }
        sponsorToastDismiss?.cancel()
        sponsorToastDismiss = nil
        lastSponsorSkip = nil
        suppressedSponsorRanges.append(skip.from..<skip.to)
        seek(to: skip.from)
    }

    public func dismissSponsorSkip() {
        sponsorToastDismiss?.cancel()
        sponsorToastDismiss = nil
        lastSponsorSkip = nil
    }

    public func setSubtitlesEnabled(_ enabled: Bool) {
        guard subtitlesEnabled != enabled else { return }
        subtitlesEnabled = enabled
        saveSubtitlesPreference(enabled)
        if usingFallback { web?.setSubtitlesEnabled(enabled) }
        if let item = player.currentItem { applySubtitlesPreference(to: item) }
    }

    public func selectAudioTrack(id: String) {
        guard audioTracks.contains(where: { $0.id == id }) else { return }
        if usingFallback {
            didChooseWebAudio = true
            web?.selectAudioTrack(id: id)
        } else if let group = nativeAudioGroup, let item = player.currentItem,
                  let index = Int(id), group.options.indices.contains(index) {
            item.select(group.options[index], in: group)
            refreshSelectedAudio(for: item, in: group)
        }
    }

    public func lookForOtherAudioTracks() {
        guard canLookForOtherAudioTracks else { return }
        beginFallback(generation)
    }

    public func setVolume(_ value: Float) {
        let clamped = min(1, max(0, value))
        volume = clamped
        if clamped > 0, isMuted { isMuted = false }
        applyAudioLevel()
    }

    public func toggleMute() {
        isMuted.toggle()
        applyAudioLevel()
    }

    private func applyAudioLevel() {
        player.volume = volume
        player.isMuted = isMuted
        if usingFallback {
            web?.setVolume(volume)
            web?.setMuted(isMuted)
        }
    }

    public func close() {
        persist()
        journal?.showing(videoID: nil)
        resetMedia()
        prefetcher?.purge()
        radioFetchTask?.cancel()
        radioFetchTask = nil
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        activeSleepTimer = .off
        sleepTimerRemaining = nil
        mode = .video
        musicVisualMode = .song
        priorQueue = nil
        downloadedQueue = false
        radioStartIndex = nil
        queue = []
        originalQueue = []
        currentQueueIndex = nil
        isShuffled = false
        queueStore?.clear()
        current = nil
        presentation = .hidden
        duration = 0
        position = 0
        #if os(iOS) || os(macOS)
        systemSession?.end()
        systemSession = nil
        #endif
        updateLayer()
    }

    private func resetMedia() {
        generation = UUID()
        sponsorLookup?.cancel()
        sponsorLookup = nil
        sponsorToastDismiss?.cancel()
        sponsorToastDismiss = nil
        sponsorSegments = []
        suppressedSponsorRanges = []
        lastSponsorSkip = nil
        pendingSkip = nil
        isTemporaryBoostActive = false
        bufferedPosition = 0
        clearScrubPreviewState()
        stopNative()
        web?.onEvent = nil
        if usingFallback { web?.stop() }
        usingFallback = false
        let released = playingLocalFile
        playingLocalFile = false
        if released { onFileReleased?() }
        wantsPlayback = false
        isPlaying = false
        didEnd = false
        awaitsLoad = false
        failedRun = nil
        isLoading = false
        isBuffering = false
        cancelAutoResume()
        autoResumeAttempts = 0
        autoResumeWindowStart = nil
        playbackError = nil
    }

    private func stopNative() {
        watchdog?.cancel()
        watchdog = nil
        resolution?.cancel()
        resolution = nil
        nativeObservers = nil
        nativeMediaLoading?.cancel()
        nativeMediaLoading = nil
        nativeAudioGroup = nil
        nativeSubtitlesGroup = nil
        audioTracks = []
        selectedAudioTrackID = nil
        nativePrepared = false
        mediaDuration = nil
        nativeSeek = nil
        cachedStream = nil
        clearScrubPreviewState()
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func startNative(url: URL, height: Int, request: UUID) {
        nativeHeight = height
        let item: AVPlayerItem
        let stream = makeCachedStream(for: url, height: height)
        cachedStream = stream
        switch stream {
        case let .progressive(loader):
            let asset = AVURLAsset(url: loader.assetURL)
            asset.resourceLoader.setDelegate(loader, queue: loader.queue)
            item = AVPlayerItem(asset: asset)
        case let .hls(session):
            item = AVPlayerItem(url: session.playlistURL)
        case nil:
            item = AVPlayerItem(url: url)
        }
        item.preferredMaximumResolution = CGSize(width: 100_000, height: height)
        player.replaceCurrentItem(with: item)
        loadMediaOptions(for: item, request: request)
        nativeObservers = NativeObservers(player: player, item: item, controller: self, request: request)
    }

    fileprivate func itemChanged(_ request: UUID) {
        guard generation == request, !usingFallback, let item = player.currentItem else { return }
        switch item.status {
        case .failed:
            if let stream = cachedStream {
                // Try the stream directly before anything else, in case the cache was the problem.
                cacheBypassed = true
                cachedStream = nil
                armWatchdog(request)
                startNative(url: stream.originalURL, height: nativeHeight, request: request)
            } else if usedPrefetchedURL, let id = current?.id {
                // A prefetched URL can go stale before its stated expiry: resolve a fresh one before falling back.
                usedPrefetchedURL = false
                prefetcher?.invalidate(videoID: id)
                armWatchdog(request)
                resolveStream(videoID: id, height: max(1, maxHeight()), audioOnly: false, request: request)
            } else {
                beginFallback(request)
            }
        case .readyToPlay:
            guard !nativePrepared else { return }
            nativePrepared = true
            journal?.recovered()
            refreshTabTiers()
            trimMediaCache()
            acceptNativeDuration(item.duration.seconds)
            position = bounded(position)
            if let mediaDuration, position >= mediaDuration { position = 0 }
            if position > 0 {
                seekNative()
            } else if wantsPlayback {
                player.playImmediately(atRate: Float(effectiveSpeed.rawValue))
            } else {
                // Ready and paused, as a restored tab is: nothing is left for the startup watchdog to wait for.
                started()
            }
            updateSystem()
        default: break
        }
    }

    private func acceptNativeDuration(_ raw: TimeInterval) {
        if let mediaDuration {
            duration = mediaDuration
            return
        }
        guard let length = Self.validTime(raw), length > 0 else { return }
        // Remote DASH audio-only MP4 streams (HE-AAC / fragmented m4a) can report ~2× their real
        // duration via AVPlayerItem.duration; keep the trusted catalog duration when over-reported.
        if mode == .music, musicVisualMode == .song, !playingLocalFile,
           let expected = Self.validTime(current?.duration), expected > 0,
           length > expected * 1.35 {
            duration = expected
            return
        }
        duration = length
    }

    private func loadMediaOptions(for item: AVPlayerItem, request: UUID) {
        nativeMediaLoading = Task { [weak self] in
            let subtitlesGroup = try? await item.asset.loadMediaSelectionGroup(for: .legible)
            if !Task.isCancelled, let self, self.generation == request, self.player.currentItem === item {
                self.nativeSubtitlesGroup = subtitlesGroup
                if !self.subtitlesEnabled { self.applySubtitlesPreference(to: item) }
            } else {
                return
            }

            if let audioGroup = try? await item.asset.loadMediaSelectionGroup(for: .audible),
               !Task.isCancelled, let self, self.generation == request, self.player.currentItem === item {
                var tracks: [AudioTrackOption] = []
                for (index, option) in audioGroup.options.enumerated() where option.isPlayable {
                    let langCode = option.extendedLanguageTag ?? option.locale?.language.languageCode?.identifier
                    let isOriginal = await Self.isOriginalAudio(option)
                    guard !Task.isCancelled, self.generation == request, self.player.currentItem === item else { return }
                    tracks.append(AudioTrackOption(
                        id: String(index),
                        title: option.displayName,
                        languageCode: langCode,
                        isOriginal: isOriginal
                    ))
                }
                self.nativeAudioGroup = audioGroup
                self.audioTracks = tracks
                if tracks.count > 1, let original = AudioTrackOption.original(in: tracks), original.isFrench,
                   let index = Int(original.id) {
                    item.select(audioGroup.options[index], in: audioGroup)
                }
                self.refreshSelectedAudio(for: item, in: audioGroup)
            }
        }
    }

    private static func isOriginalAudio(_ option: AVMediaSelectionOption) async -> Bool {
        if option.hasMediaCharacteristic(.isOriginalContent) { return true }
        // AVFoundation can replace the HLS NAME (e.g. "French - original") with just the localized language.
        for metadata in option.commonMetadata where metadata.identifier?.rawValue == "m3u8/NAME" {
            if let name = try? await metadata.load(.stringValue),
               AudioTrackOption(id: "", title: name).isOriginalTrack { return true }
        }
        return false
    }

    private func applySubtitlesPreference(to item: AVPlayerItem) {
        guard let group = nativeSubtitlesGroup else { return }
        if subtitlesEnabled {
            item.selectMediaOptionAutomatically(in: group)
        } else if group.allowsEmptySelection {
            item.select(nil, in: group)
        }
    }

    private func refreshSelectedAudio(for item: AVPlayerItem, in group: AVMediaSelectionGroup) {
        let selection = item.currentMediaSelection.selectedMediaOption(in: group)
        let id = group.options.firstIndex { $0 == selection }.map { String($0) }
        if selectedAudioTrackID != id { selectedAudioTrackID = id }
    }

    // A periodic observer can deliver time zero while the initial resume seek is in flight.
    private func seekNative() {
        let id = UUID()
        nativeSeek = id
        let time = CMTime(seconds: position, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.nativeSeek == id else { return }
                self.nativeSeek = nil
                if self.wantsPlayback { self.player.play() } else { self.started() }
            }
        }
    }

    fileprivate func timeChanged(_ request: UUID) {
        guard generation == request, !usingFallback, !didEnd, !isScrubbingPreview, nativePrepared, nativeSeek == nil,
              let item = player.currentItem, item.status == .readyToPlay else { return }
        acceptNativeDuration(item.duration.seconds)
        if let loaded = item.loadedTimeRanges.map(\.timeRangeValue).max(by: {
            CMTimeGetSeconds(CMTimeRangeGetEnd($0)) < CMTimeGetSeconds(CMTimeRangeGetEnd($1))
        }) {
            let end = CMTimeGetSeconds(CMTimeRangeGetEnd(loaded))
            if let valid = Self.validTime(end) { bufferedPosition = bounded(valid) }
        }
        if let group = nativeAudioGroup { refreshSelectedAudio(for: item, in: group) }
        let controlStatus = player.timeControlStatus
        isPlaying = controlStatus == .playing
        if isPlaying {
            started()
            failedRun = nil
            isBuffering = false
            resetAutoResumeBudget()
        } else if wantsPlayback {
            switch controlStatus {
            case .waitingToPlayAtSpecifiedRate:
                isBuffering = !isLoading
            case .paused:
                if !isLoading {
                    isBuffering = true
                    scheduleAutoResume(request, isWeb: false)
                }
            default:
                break
            }
        } else {
            isBuffering = false
        }
        let time = player.currentTime().seconds
        // When the player over-reports the length, it carries on in silence past the end of the audio. Setting
        // `forwardPlaybackEndTime` does not help: its clock can freeze just before that time and never get there.
        if let mediaDuration, wantsPlayback, time >= mediaDuration {
            player.pause()
            ended(request)
            return
        }
        acceptPlaybackTime(time)
        persistIfDue()
        updateSystem()
    }

    fileprivate func nativeStalled(_ request: UUID) {
        guard generation == request, !usingFallback, !isScrubbingPreview, wantsPlayback, !didEnd, playbackError == nil else { return }
        isPlaying = false
        if !isLoading { isBuffering = true }
        scheduleAutoResume(request, isWeb: false)
        updateSystem()
    }

    fileprivate func ended(_ request: UUID) {
        guard generation == request, !isScrubbingPreview, !didEnd else { return }
        started()
        didEnd = true
        wantsPlayback = false
        isPlaying = false
        isBuffering = false
        cancelAutoResume()
        if duration > 0 { position = duration }
        persist()
        updateSystem()
        if playingLocalFile { onFileReleased?() }
        if mode == .music {
            if downloadedQueue {
                nextTrack()
            } else if playingLocalFile, let id = current?.id, offlineURL(id) == nil {
                if let index = currentQueueIndex, queue.indices.contains(index + 1) {
                    playQueueIndex(index + 1)
                } else {
                    close()
                }
            } else if repeatMode == .one {
                seek(to: 0)
                setPlaying(true)
            } else if canPlayNext {
                nextTrack()
            } else if autoRadioEnabled {
                triggerAutoRadioIfAvailable()
            }
        } else {
            advanceTabsAfterEnd()
        }
    }

    private func armWatchdog(_ request: UUID) {
        watchdog?.cancel()
        watchdog = nil
        let isWeb = usingFallback
        // A video keeps its loader on screen; a music track may be playing with nobody looking.
        guard !isWeb || mode == .music else { return }
        let timeout = isWeb ? webStartupTimeout : startupTimeout
        watchdog = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            guard let self, self.generation == request else { return }
            if isWeb {
                self.fail(String(localized: "The fallback player is unavailable."))
            } else {
                self.beginFallback(request)
            }
        }
    }

    fileprivate func beginFallback(_ request: UUID) {
        guard generation == request, !usingFallback, let current else { return }
        stopNative()
        pendingSkip = nil
        isPlaying = false
        if playingLocalFile {
            fail(String(localized: "The offline file is unreadable. Delete it and download the video again."))
            return
        }
        usingFallback = true
        didChooseWebAudio = false
        updateLayer()
        guard let web else {
            fail(String(localized: "The fallback player is unavailable."))
            return
        }
        isLoading = true
        web.onEvent = { [weak self] event in
            guard let self, self.generation == request, self.usingFallback else { return }
            switch event {
            case let .status(time, length, playing, buffering):
                guard self.playbackError == nil, !self.isScrubbingPreview else { return }
                if let length = Self.validTime(length), length > 0 { self.duration = length }
                self.isPlaying = playing
                if playing {
                    self.started()
                    self.failedRun = nil
                    self.isBuffering = false
                    self.resetAutoResumeBudget()
                } else if !self.wantsPlayback {
                    self.started()
                    self.isBuffering = false
                    self.cancelAutoResume()
                } else if !self.didEnd {
                    if !self.isLoading {
                        self.isBuffering = buffering || !playing
                        self.scheduleAutoResume(request, isWeb: true)
                    }
                }
                self.acceptPlaybackTime(time)
                self.persistIfDue()
                self.updateSystem()
            case let .audioTracks(tracks, selectedID):
                self.audioTracks = tracks
                self.selectedAudioTrackID = selectedID
                if !self.didChooseWebAudio, tracks.count > 1,
                   let original = AudioTrackOption.original(in: tracks), original.isFrench {
                    self.didChooseWebAudio = true
                    if selectedID != original.id { self.web?.selectAudioTrack(id: original.id) }
                }
            case .ended:
                self.ended(request)
            case let .failed(message):
                self.fail(message)
            }
        }
        web.load(videoID: current.id, startAt: position, autoplay: wantsPlayback)
        if wantsPlayback { armWatchdog(request) }
        web.setSpeed(effectiveSpeed)
        web.setSubtitlesEnabled(subtitlesEnabled)
        web.setVolume(volume)
        web.setMuted(isMuted)
        updateSystem()
    }

    private func fail(_ message: String) {
        let wasWanted = wantsPlayback
        watchdog?.cancel()
        watchdog = nil
        playbackError = message
        wantsPlayback = false
        isPlaying = false
        isLoading = false
        isBuffering = false
        cancelAutoResume()
        updateSystem()
        if wasWanted { skipFailedTrack() }
    }

    private func cancelAutoResume() {
        autoResumeTask?.cancel()
        autoResumeTask = nil
    }

    private func resetAutoResumeBudget() {
        cancelAutoResume()
        autoResumeAttempts = 0
        autoResumeWindowStart = nil
    }

    private func scheduleAutoResume(_ request: UUID, isWeb: Bool) {
        guard autoResumeTask == nil, wantsPlayback, !didEnd, playbackError == nil else { return }
        let now = ContinuousClock.now
        if let start = autoResumeWindowStart, start.duration(to: now) > .seconds(20) {
            autoResumeAttempts = 0
            autoResumeWindowStart = now
        } else if autoResumeWindowStart == nil {
            autoResumeWindowStart = now
        }
        let maxAttempts = isWeb ? 6 : 4
        guard autoResumeAttempts < maxAttempts else { return }
        let delay = autoResumeDelay
        autoResumeTask = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self else { return }
            self.autoResumeTask = nil
            guard self.generation == request, self.wantsPlayback, !self.didEnd,
                  self.playbackError == nil, !self.isPlaying else { return }
            self.autoResumeAttempts += 1
            if isWeb {
                guard self.usingFallback else { return }
                self.web?.setPlaying(true)
            } else {
                guard !self.usingFallback, self.nativePrepared, self.nativeSeek == nil else { return }
                self.player.playImmediately(atRate: Float(self.effectiveSpeed.rawValue))
            }
        }
    }

    private func started() {
        isLoading = false
        watchdog?.cancel()
        watchdog = nil
    }

    private func acceptPlaybackTime(_ seconds: TimeInterval) {
        guard let time = Self.validTime(seconds) else { return }
        // A web status event can already be in flight when the seek is issued.
        if let pendingSkip, pendingSkip.range.contains(time), pendingSkip.sent.duration(to: .now) < .seconds(2) {
            return
        }
        pendingSkip = nil
        position = bounded(time)
        skipSponsorSegmentIfPlaying()
    }

    private func skipSponsorSegmentIfPlaying() {
        guard isPlaying, wantsPlayback, !didEnd, nativeSeek == nil, playbackError == nil,
              isSponsorBlockEnabled() else { return }
        var enabledCategories = sponsorBlockCategories()
        if mode == .music {
            if isMusicSponsorBlockEnabled() {
                enabledCategories.insert(.musicOfftopic)
            } else {
                enabledCategories.remove(.musicOfftopic)
            }
        }
        guard let segment = sponsorSegments.first(where: { seg in
            enabledCategories.contains(seg.category)
                && seg.range.contains(position)
                && !suppressedSponsorRanges.contains(where: { $0.contains(position) })
        }) else { return }
        let start = segment.range.lowerBound
        let end = bounded(segment.range.upperBound)
        guard end > position else { return }
        seek(to: end)
        pendingSkip = (segment.range, .now)
        if showSponsorSkipToast() {
            let event = SponsorSkipEvent(category: segment.category, from: start, to: end)
            lastSponsorSkip = event
            sponsorToastDismiss?.cancel()
            sponsorToastDismiss = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4.5))
                guard !Task.isCancelled, let self, self.lastSponsorSkip?.id == event.id else { return }
                self.lastSponsorSkip = nil
            }
        }
    }

    private func persistIfDue() {
        if lastSave.duration(to: .now) >= .seconds(5) { persist() }
    }

    private func persist() {
        guard let current else { return }
        savePosition(didEnd ? 0 : position, current.id)
        lastSave = .now
    }

    private static func validTime(_ value: TimeInterval?) -> TimeInterval? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        return value
    }

    private func bounded(_ seconds: TimeInterval) -> TimeInterval {
        let time = Self.validTime(seconds) ?? 0
        return duration > 0 ? min(time, duration) : time
    }

    func setBackgrounded(_ backgrounded: Bool) {
        isBackgrounded = backgrounded
        updateLayer()
        if backgrounded { persist() }
    }

    private func updateLayer() {
        let attached = !usingFallback && (!isBackgrounded || isPictureInPictureActive)
        playerLayer.player = attached ? player : nil
    }

    private func updateSystem() {
        #if os(iOS) || os(macOS)
        systemSession?.update(position: position, duration: duration, rate: isPlaying ? effectiveSpeed.rawValue : 0)
        #endif
    }
}

private final class NativeObservers {
    private let player: AVPlayer
    private var period: Any?
    private var observations: [NSKeyValueObservation] = []
    private var notices: [NSObjectProtocol] = []

    @MainActor
    init(player: AVPlayer, item: AVPlayerItem, controller: PlayerController, request: UUID) {
        self.player = player
        observations.append(item.observe(\.status, options: [.initial, .new]) { [weak controller] _, _ in
            Task { @MainActor in controller?.itemChanged(request) }
        })
        observations.append(player.observe(\.isExternalPlaybackActive, options: [.new]) { [weak controller] _, _ in
            Task { @MainActor in controller?.externalPlaybackChanged(request) }
        })
        observations.append(player.observe(\.timeControlStatus, options: [.new]) { [weak controller] _, _ in
            Task { @MainActor in controller?.timeChanged(request) }
        })
        period = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 2), queue: .main) { [weak controller] _ in
            MainActor.assumeIsolated { controller?.timeChanged(request) }
        }
        let center = NotificationCenter.default
        notices.append(center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak controller] _ in
            MainActor.assumeIsolated { controller?.ended(request) }
        })
        notices.append(center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak controller] _ in
            MainActor.assumeIsolated { controller?.beginFallback(request) }
        })
        notices.append(center.addObserver(forName: .AVPlayerItemPlaybackStalled, object: item, queue: .main) { [weak controller] _ in
            MainActor.assumeIsolated { controller?.nativeStalled(request) }
        })
    }

    deinit {
        if let period { player.removeTimeObserver(period) }
        for notice in notices { NotificationCenter.default.removeObserver(notice) }
    }
}

/// How an item's stream reads through the disk cache.
private enum CachedStream {
    /// A progressive file, read through a resource loader.
    case progressive(CachingResourceLoader)
    /// An HLS stream, played through the loopback proxy.
    case hls(HLSCacheProxy.Session)

    var originalURL: URL {
        switch self {
        case let .progressive(loader): loader.originalURL
        case let .hls(session): session.originalURL
        }
    }
}
