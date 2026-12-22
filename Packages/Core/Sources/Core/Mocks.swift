import Foundation
import Observation

public struct MockCatalog: VideoCatalog {
    private struct Fixture: Decodable {
        let channels: [ChannelSummary]
        let videos: [VideoSummary]
    }

    private let videos: [VideoSummary]
    private let channels: [ChannelSummary]
    private let pageSize: Int

    public init(pageSize: Int = 6) {
        let fixture = Bundle.module.url(forResource: "mock-catalog", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { data in
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                return try? decoder.decode(Fixture.self, from: data)
            }
        self.init(videos: fixture?.videos ?? [], channels: fixture?.channels ?? [], pageSize: pageSize)
    }

    public init(videos: [VideoSummary], channels: [ChannelSummary], pageSize: Int = 6) {
        self.videos = videos
        self.channels = channels
        self.pageSize = max(1, pageSize)
    }

    public func search(_ query: String, token: String?) async throws -> Page<SearchResult> {
        let terms = query.split(whereSeparator: \.isWhitespace)
        func matches(_ value: String) -> Bool {
            terms.allSatisfy { value.localizedStandardContains(String($0)) }
        }
        let videoResults = videos.filter { matches($0.title + " " + $0.channelName) }.map(SearchResult.video)
        let channelResults = channels.filter { matches($0.name) }.map(SearchResult.channel)
        return page(videoResults + channelResults, token: token)
    }

    public func details(videoID: String) async throws -> VideoDetails {
        guard let video = videos.first(where: { $0.id == videoID }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let comments = VideoCommentsMetadata(
            countText: "2",
            initialToken: "mock-comments-top:\(videoID)",
            sortOptions: [
                CommentSortOption(title: String(localized: "Top"), token: "mock-comments-top:\(videoID)", isSelected: true),
                CommentSortOption(title: String(localized: "Newest"), token: "mock-comments-newest:\(videoID)", isSelected: false)
            ]
        )
        return VideoDetails(
            summary: video,
            related: videos.filter { $0.id != videoID },
            comments: comments
        )
    }

    public func comments(token: String) async throws -> VideoCommentsPage {
        if token.hasPrefix("mock-replies:") {
            return VideoCommentsPage(items: [
                VideoComment(
                    id: "\(token)-r1",
                    authorName: "@StudioLofi",
                    isAuthorCreator: true,
                    publishedTimeText: "1 day ago",
                    text: "Thanks for listening! Glad the mix helped you focus.",
                    likeCountText: "18"
                )
            ])
        }
        let first = VideoComment(
            id: "mock-c1",
            authorName: "@AlexRivera",
            isPinned: true,
            isHeartedByCreator: true,
            publishedTimeText: "2 days ago",
            text: "The transition at 0:15 is so smooth. Instant save to Watch Later!",
            likeCountText: "142",
            replyCount: 1,
            replyCountText: "1 reply",
            repliesToken: "mock-replies:mock-c1"
        )
        let second = VideoComment(
            id: "mock-c2",
            authorName: "@CamilleD",
            publishedTimeText: "5 hours ago",
            text: "Playing this in the background while coding all evening.",
            likeCountText: "24"
        )
        let items = token.hasPrefix("mock-comments-newest:") ? [second, first] : [first, second]
        return VideoCommentsPage(items: items)
    }

    public func channelVideos(channelID: String, token: String?) async throws -> Page<VideoSummary> {
        page(videos.filter { $0.channelID == channelID }, token: token)
    }

    public func latestUploads(channelIDs: [String]) async throws -> [VideoSummary] {
        let ids = Set(channelIDs)
        return videos.filter { ids.contains($0.channelID) }.sorted {
            ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast)
        }
    }

    private func page<T: Sendable>(_ items: [T], token: String?) -> Page<T> {
        let start = min(items.count, max(0, token.flatMap(Int.init) ?? 0))
        let end = start + min(pageSize, items.count - start)
        return Page(items: Array(items[start..<end]), nextToken: end < items.count ? String(end) : nil)
    }
}

@MainActor
@Observable
public final class MockPlayerController: PlayerControlling {
    public private(set) var current: VideoSummary?
    public var presentation: PlayerPresentation = .hidden
    public private(set) var isPlaying = false
    public private(set) var position: TimeInterval = 0
    public private(set) var duration: TimeInterval = 0
    public var isLoading = false
    public var playbackError: String?
    public var usingFallback = false
    public private(set) var speed: PlaybackSpeed = .normal
    public private(set) var subtitlesEnabled = true
    public private(set) var audioTracks: [AudioTrackOption] = []
    public private(set) var selectedAudioTrackID: String?
    public var canLookForOtherAudioTracks: Bool { false }
    public var bufferedPosition: TimeInterval = 0
    public var sponsorSegments: [SponsorBlockSegment] = []
    public var lastSponsorSkip: SponsorSkipEvent?
    public private(set) var isTemporaryBoostActive = false
    public private(set) var volume: Float = 1
    public private(set) var isMuted = false
    public private(set) var mode: PlaybackMode = .video
    public private(set) var musicVisualMode: MusicVisualMode = .song
    public private(set) var queue: [MusicTrack] = []
    public private(set) var currentQueueIndex: Int?
    public private(set) var isShuffled = false
    public private(set) var repeatMode: RepeatMode = .off
    public var autoRadioEnabled = true
    public private(set) var sleepTimerRemaining: TimeInterval?
    public private(set) var activeSleepTimer: SleepTimerOption = .off

    public var currentTrack: MusicTrack? {
        guard let index = currentQueueIndex, queue.indices.contains(index) else {
            return mode == .music ? current.map { MusicTrack(video: $0) } : nil
        }
        return queue[index]
    }

    public var canPlayPrevious: Bool {
        guard mode == .music, !queue.isEmpty else { return false }
        if position > 3 { return true }
        if repeatMode == .all { return queue.count > 1 }
        return (currentQueueIndex ?? 0) > 0
    }

    public var canPlayNext: Bool {
        guard mode == .music, !queue.isEmpty else { return false }
        if repeatMode == .all { return queue.count > 1 }
        return (currentQueueIndex ?? 0) + 1 < queue.count
    }

    public let videoTabs: VideoTabs?

    public var standbyTab: VideoTab? {
        guard mode == .video, let active = videoTabs?.activeTab, active.id != current?.id else { return nil }
        return active
    }

    public init(videoTabs: VideoTabs? = nil) {
        self.videoTabs = videoTabs
    }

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
        show(video, autoplay: true)
    }

    public func openInTab(_ video: VideoSummary) {
        guard let videoTabs else { return play(video) }
        videoTabs.open(video)
        show(video, autoplay: true)
    }

    public func openInBackgroundTab(_ video: VideoSummary) {
        videoTabs?.openInBackground(video)
    }

    public func selectTab(id: String) {
        guard let videoTabs, let tab = videoTabs.select(id: id) else { return }
        if mode == .video, current != nil {
            if presentation == .hidden { presentation = .expanded }
            return
        }
        show(tab.video, autoplay: false)
    }

    public func playSelectedTab(at seconds: TimeInterval? = nil) {
        guard let tab = standbyTab else {
            if let seconds { seek(to: seconds) }
            if current != nil { isPlaying = true }
            return
        }
        show(tab.video, autoplay: true)
        if let seconds { seek(to: seconds) }
    }

    public func closeTab(id: String) {
        guard let videoTabs, videoTabs.contains(videoID: id) else { return }
        let closingPlaying = mode == .video && current?.id == id
        let wasViewingClosed = videoTabs.activeID == id
        let wasPlaying = isPlaying
        let successor = videoTabs.close(id: id)
        guard closingPlaying else { return }
        if let successor {
            show(successor.video, autoplay: wasViewingClosed ? wasPlaying : false)
        } else {
            close()
        }
    }

    public func moveTabs(fromOffsets: IndexSet, toOffset: Int) {
        videoTabs?.move(fromOffsets: fromOffsets, toOffset: toOffset)
    }

    public func nextTab() {
        if let id = videoTabs?.nextID { selectTab(id: id) }
    }

    public func previousTab() {
        if let id = videoTabs?.previousID { selectTab(id: id) }
    }

    private func show(_ video: VideoSummary, autoplay: Bool) {
        mode = .video
        if current?.id != video.id {
            current = video
            duration = video.duration ?? 0
            position = 0
            bufferedPosition = min(duration, 45)
            audioTracks = [
                AudioTrackOption(id: "en", title: "English", languageCode: "en", isOriginal: true),
                AudioTrackOption(id: "fr", title: "French", languageCode: "fr")
            ]
            selectedAudioTrackID = audioTracks.first?.id
        }
        presentation = .expanded
        playbackError = nil
        isPlaying = autoplay
    }

    public func playMusic(_ track: MusicTrack, queue: [MusicTrack] = [], startExpanded: Bool = false) {
        mode = .music
        musicVisualMode = .song
        let resolvedQueue = queue.isEmpty ? [track] : (queue.contains(where: { $0.id == track.id }) ? queue : [track] + queue)
        self.queue = resolvedQueue
        let idx = resolvedQueue.firstIndex(where: { $0.id == track.id }) ?? 0
        currentQueueIndex = idx
        current = resolvedQueue[idx].videoSummary
        duration = resolvedQueue[idx].duration ?? 210
        position = 0
        bufferedPosition = min(duration, 60)
        presentation = startExpanded ? .expanded : (presentation == .expanded ? .expanded : .minimized)
        playbackError = nil
        isPlaying = true
    }

    public func enqueueNext(_ track: MusicTrack) {
        if let index = currentQueueIndex, queue.indices.contains(index) {
            queue.insert(track, at: index + 1)
        } else {
            queue.append(track)
        }
    }

    public func appendToQueue(_ track: MusicTrack) {
        queue.append(track)
    }

    public func playQueueIndex(_ index: Int) {
        guard queue.indices.contains(index) else { return }
        mode = .music
        currentQueueIndex = index
        let track = queue[index]
        current = track.videoSummary
        duration = track.duration ?? 210
        position = 0
        isPlaying = true
    }

    public func moveQueueItem(fromOffsets: IndexSet, toOffset: Int) {
        let currentID = currentTrack?.id
        let moving = fromOffsets.sorted().compactMap { queue.indices.contains($0) ? queue[$0] : nil }
        for index in fromOffsets.sorted(by: >) where queue.indices.contains(index) {
            queue.remove(at: index)
        }
        let adjusted = toOffset - fromOffsets.filter { $0 < toOffset }.count
        let clamped = max(0, min(queue.count, adjusted))
        queue.insert(contentsOf: moving, at: clamped)
        if let currentID {
            currentQueueIndex = queue.firstIndex(where: { $0.id == currentID })
        }
    }

    public func removeQueueItem(at index: Int) {
        guard queue.indices.contains(index) else { return }
        let wasCurrent = index == currentQueueIndex
        queue.remove(at: index)
        if queue.isEmpty {
            close()
        } else if wasCurrent {
            playQueueIndex(min(index, queue.count - 1))
        } else if let currentIndex = currentQueueIndex, index < currentIndex {
            currentQueueIndex = currentIndex - 1
        }
    }

    public func nextTrack() {
        guard mode == .music, !queue.isEmpty, let index = currentQueueIndex else { return }
        if repeatMode == .one {
            seek(to: 0)
            isPlaying = true
            return
        }
        let nextIndex = index + 1
        if nextIndex < queue.count {
            playQueueIndex(nextIndex)
        } else if repeatMode == .all {
            playQueueIndex(0)
        }
    }

    public func previousTrack() {
        guard mode == .music, !queue.isEmpty, let index = currentQueueIndex else { return }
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
        isShuffled.toggle()
    }

    public func cycleRepeatMode() {
        repeatMode = repeatMode.next
    }

    public func setMusicVisualMode(_ mode: MusicVisualMode) {
        musicVisualMode = mode
    }

    public func setSleepTimer(_ option: SleepTimerOption) {
        activeSleepTimer = option
        sleepTimerRemaining = option.duration
    }

    public func togglePlay() {
        if presentation == .expanded, standbyTab != nil {
            playSelectedTab(at: nil)
            return
        }
        guard current != nil else { return }
        isPlaying.toggle()
    }

    public func seek(to seconds: TimeInterval) {
        guard current != nil, seconds.isFinite else { return }
        position = max(0, min(duration, seconds))
    }

    public func close() {
        isPlaying = false
        isLoading = false
        playbackError = nil
        presentation = .hidden
        current = nil
        position = 0
        duration = 0
        bufferedPosition = 0
        sponsorSegments = []
        lastSponsorSkip = nil
        isTemporaryBoostActive = false
        audioTracks = []
        selectedAudioTrackID = nil
        mode = .video
        musicVisualMode = .song
        queue = []
        currentQueueIndex = nil
        sleepTimerRemaining = nil
        activeSleepTimer = .off
    }

    public func setSpeed(_ speed: PlaybackSpeed) { self.speed = speed }

    public func setTemporaryBoost(_ active: Bool) { isTemporaryBoostActive = active }

    public func setSubtitlesEnabled(_ enabled: Bool) { subtitlesEnabled = enabled }

    public func selectAudioTrack(id: String) {
        guard audioTracks.contains(where: { $0.id == id }) else { return }
        selectedAudioTrackID = id
    }

    public func lookForOtherAudioTracks() {}

    public func undoLastSponsorSkip() {
        guard let skip = lastSponsorSkip else { return }
        lastSponsorSkip = nil
        seek(to: skip.from)
    }

    public func dismissSponsorSkip() {
        lastSponsorSkip = nil
    }

    public func setVolume(_ value: Float) {
        volume = min(1, max(0, value))
        if volume > 0 { isMuted = false }
    }

    public func toggleMute() {
        isMuted.toggle()
    }
}

public struct MockMusicCatalog: MusicCatalog {
    public static let sampleTracks: [MusicTrack] = [
        MusicTrack(id: "M7lc1UVf-VE", title: "Lofi — Morning Coffee", artist: "Studio Lofi", artistID: "UC0000000000000000000001", album: "Late Night Tape", duration: 198),
        MusicTrack(id: "dQw4w9WgXcQ", title: "Midnight Synth Drive", artist: "Neon Pulse", artistID: "UC0000000000000000000002", album: "Nightcall Sessions", duration: 243),
        MusicTrack(id: "9bZkp7q19f0", title: "Rainy Evening", artist: "Acoustic Studio", artistID: "UC0000000000000000000003", album: "Seasons", duration: 215),
        MusicTrack(id: "kJQP7kiw5Fk", title: "Electro Horizons", artist: "Solaris", artistID: "UC0000000000000000000004", album: "Equinox", duration: 268),
        MusicTrack(id: "JGwWNGJdvx8", title: "Nocturne Piano", artist: "Claire Moreau", artistID: "UC0000000000000000000005", album: "Calm Studies", duration: 312),
        MusicTrack(id: "OPf0YbXqDm0", title: "Cardio Tempo 128", artist: "Pulse Lab", artistID: "UC0000000000000000000006", album: "Endurance", duration: 184),
        MusicTrack(id: "fJ9rUzIMcZQ", title: "Velvet Jazz", artist: "North Quartet", artistID: "UC0000000000000000000007", album: "Soft Midnight", duration: 289),
        MusicTrack(id: "YQHsXMglC9A", title: "Northern Dawn", artist: "Studio Lofi", artistID: "UC0000000000000000000001", album: "Late Night Tape", duration: 226)
    ]

    public static let samplePlaylists: [MusicPlaylist] = [
        MusicPlaylist(
            id: "PL_TITUBE_FOCUS",
            title: "Deep Focus Code",
            subtitle: "Lofi, piano & chill electronic",
            tracks: Array(sampleTracks.prefix(4))
        ),
        MusicPlaylist(
            id: "PL_TITUBE_NIGHT",
            title: "Night Drive",
            subtitle: "Synthwave & late-night vibes",
            tracks: Array(sampleTracks.suffix(4))
        )
    ]

    public static let sampleArtists: [MusicArtist] = [
        MusicArtist(
            id: "UC0000000000000000000001",
            name: "Studio Lofi",
            subtitle: "Beats & Focus",
            topTracks: [sampleTracks[0], sampleTracks[7]]
        ),
        MusicArtist(
            id: "UC0000000000000000000002",
            name: "Neon Pulse",
            subtitle: "Synthwave",
            topTracks: [sampleTracks[1], sampleTracks[3]],
            albums: [MusicAlbum(id: "MPREb_mock", title: "Nightcall Sessions", artist: "Neon Pulse", year: "2023")]
        ),
        MusicArtist(
            id: "UC0000000000000000000005",
            name: "Claire Moreau",
            subtitle: "Neoclassical piano",
            topTracks: [sampleTracks[4], sampleTracks[2]]
        )
    ]

    public init() {}

    public func homeFeed(mood: MusicMood?) async throws -> MusicHomeFeed {
        let tracks: [MusicTrack]
        switch mood?.id {
        case "focus": tracks = [Self.sampleTracks[0], Self.sampleTracks[4], Self.sampleTracks[7], Self.sampleTracks[2]]
        case "energize", "workout": tracks = [Self.sampleTracks[1], Self.sampleTracks[3], Self.sampleTracks[5], Self.sampleTracks[6]]
        case "relax", "sleep": tracks = [Self.sampleTracks[2], Self.sampleTracks[4], Self.sampleTracks[6], Self.sampleTracks[0]]
        default: tracks = Self.sampleTracks
        }
        return MusicHomeFeed(
            moods: MusicMood.defaults,
            quickPicks: tracks,
            featuredPlaylists: Self.samplePlaylists,
            featuredArtists: Self.sampleArtists
        )
    }

    public func search(_ query: String, filter: MusicSearchFilter, token: String?) async throws -> Page<MusicSearchResult> {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Page(items: []) }
        var items: [MusicSearchResult] = []
        if filter == .all || filter == .songs {
            items += Self.sampleTracks.filter {
                $0.title.localizedStandardContains(trimmed) || $0.artist.localizedStandardContains(trimmed)
            }.map(MusicSearchResult.track)
        }
        if filter == .all || filter == .playlists {
            items += Self.samplePlaylists.filter {
                $0.title.localizedStandardContains(trimmed)
            }.map(MusicSearchResult.playlist)
        }
        if filter == .all || filter == .artists {
            items += Self.sampleArtists.filter {
                $0.name.localizedStandardContains(trimmed)
            }.map(MusicSearchResult.artist)
        }
        return Page(items: items)
    }

    public func radioQueue(for videoID: String) async throws -> [MusicTrack] {
        Self.sampleTracks.filter { $0.id != videoID }
    }

    public func lyrics(for videoID: String) async throws -> MusicLyrics? {
        let track = Self.sampleTracks.first { $0.id == videoID }
        return MusicLyrics(
            text: """
            \(track?.title ?? String(localized: "Music track"))
            (\(track?.artist ?? String(localized: "Artist")))

            Under the quiet neon lights at night
            Soft chords drift without a sound
            The rhythm carries on through the dark
            All the way down the avenue
            """,
            source: String(localized: "TiTube Lyrics (preview)")
        )
    }

    public func related(for videoID: String) async throws -> [MusicTrack] {
        Self.sampleTracks.filter { $0.id != videoID }
    }

    public func playlist(id: String) async throws -> MusicPlaylist {
        Self.samplePlaylists.first { $0.id == id }
            ?? MusicPlaylist(id: id, title: String(localized: "Playlist"), tracks: Self.sampleTracks)
    }

    public func artist(id: String) async throws -> MusicArtist {
        Self.sampleArtists.first { $0.id == id }
            ?? MusicArtist(id: id, name: String(localized: "Artist"), topTracks: Self.sampleTracks)
    }

    public func album(id: String) async throws -> MusicAlbum {
        if id == "MPREb_mock" {
            return MusicAlbum(id: id, title: "Nightcall Sessions", artist: "Neon Pulse", year: "2023", tracks: [Self.sampleTracks[1]])
        }
        return MusicAlbum(id: id, title: String(localized: "Album"), artist: String(localized: "Artist"), tracks: Array(Self.sampleTracks.prefix(4)))
    }
}

@MainActor
@Observable
public final class InMemoryMusicLibraryStore: MusicLibraryStore {
    private var artists: [MusicArtist] = []
    public func followedArtists() -> [MusicArtist] { artists }
    public func setFollowed(_ followed: Bool, artist: MusicArtist) {
        artists.removeAll { $0.id == artist.id }
        if followed { artists.insert(artist, at: 0) }
    }
    private var liked: [MusicTrack] = []
    private var history: [MusicTrack] = []
    private var userPlaylists: [MusicPlaylist] = []
    private var importedPlaylistIDs: [String: String] = [:]

    public init(seedSampleData: Bool = false) {
        if seedSampleData {
            liked = Array(MockMusicCatalog.sampleTracks.prefix(2))
            history = Array(MockMusicCatalog.sampleTracks.prefix(4))
            userPlaylists = [
                MusicPlaylist(
                    id: "local-focus",
                    title: String(localized: "My focus favorites"),
                    subtitle: String(localized: "Local playlist"),
                    tracks: Array(MockMusicCatalog.sampleTracks.prefix(3)),
                    isLocal: true
                )
            ]
        }
    }

    public func likedTracks() -> [MusicTrack] { liked }

    public func isTrackLiked(videoID: String) -> Bool {
        liked.contains { $0.id == videoID }
    }

    public func setLiked(_ isLiked: Bool, track: MusicTrack) {
        liked.removeAll { $0.id == track.id }
        if isLiked { liked.insert(track, at: 0) }
    }

    public func musicHistory() -> [MusicTrack] { history }

    public func recordMusicPlay(_ track: MusicTrack) {
        history.removeAll { $0.id == track.id }
        history.insert(track, at: 0)
        if history.count > 100 { history = Array(history.prefix(100)) }
    }

    public func removeFromMusicHistory(videoIDs: Set<String>) {
        history.removeAll { videoIDs.contains($0.id) }
    }

    public func playlists() -> [MusicPlaylist] { userPlaylists }

    @discardableResult
    public func createPlaylist(title: String, initialTracks: [MusicTrack] = []) -> MusicPlaylist {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let playlist = MusicPlaylist(
            id: UUID().uuidString,
            title: trimmed.isEmpty ? String(localized: "New playlist") : trimmed,
            subtitle: String(localized: "Local playlist"),
            tracks: initialTracks,
            isLocal: true
        )
        userPlaylists.insert(playlist, at: 0)
        return playlist
    }

    public func renamePlaylist(id: String, title: String) {
        guard let index = userPlaylists.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        userPlaylists[index].title = trimmed
        userPlaylists[index].updatedAt = .now
    }

    public func deletePlaylist(id: String) {
        userPlaylists.removeAll { $0.id == id }
    }

    public func addTrack(_ track: MusicTrack, toPlaylistID: String) {
        guard let index = userPlaylists.firstIndex(where: { $0.id == toPlaylistID }),
              !userPlaylists[index].tracks.contains(where: { $0.id == track.id }) else { return }
        userPlaylists[index].tracks.append(track)
        if userPlaylists[index].artworkURL == nil {
            userPlaylists[index].artworkURL = track.artworkURL
        }
        userPlaylists[index].updatedAt = .now
    }

    public func removeTrack(videoID: String, fromPlaylistID: String) {
        guard let index = userPlaylists.firstIndex(where: { $0.id == fromPlaylistID }) else { return }
        userPlaylists[index].tracks.removeAll { $0.id == videoID }
        userPlaylists[index].artworkURL = userPlaylists[index].tracks.first?.artworkURL
        userPlaylists[index].updatedAt = .now
    }

    public func moveTrack(inPlaylistID: String, fromOffsets: IndexSet, toOffset: Int) {
        guard let index = userPlaylists.firstIndex(where: { $0.id == inPlaylistID }) else { return }
        var tracks = userPlaylists[index].tracks
        let moving = fromOffsets.sorted().compactMap { tracks.indices.contains($0) ? tracks[$0] : nil }
        for offset in fromOffsets.sorted(by: >) where tracks.indices.contains(offset) {
            tracks.remove(at: offset)
        }
        let adjusted = toOffset - fromOffsets.filter { $0 < toOffset }.count
        let clamped = max(0, min(tracks.count, adjusted))
        tracks.insert(contentsOf: moving, at: clamped)
        userPlaylists[index].tracks = tracks
        userPlaylists[index].artworkURL = tracks.first?.artworkURL
        userPlaylists[index].updatedAt = .now
    }

    @discardableResult
    public func importMusicLibrary(likedTracks: [MusicTrack], playlists: [ImportedMusicPlaylist]) -> MusicLibraryImportResult {
        var result = MusicLibraryImportResult()
        let newLikes = likedTracks.filter { !$0.id.isEmpty && !isTrackLiked(videoID: $0.id) }
        var seen = Set<String>()
        let uniqueLikes = newLikes.filter { seen.insert($0.id).inserted }
        liked.insert(contentsOf: uniqueLikes, at: 0)
        result.likedAdded = uniqueLikes.count
        for imported in playlists {
            if let localID = importedPlaylistIDs[imported.sourceID],
               let index = userPlaylists.firstIndex(where: { $0.id == localID }) {
                let before = userPlaylists[index].tracks.count
                for track in imported.tracks { addTrack(track, toPlaylistID: localID) }
                let added = userPlaylists[index].tracks.count - before
                if added > 0 { result.playlistsUpdated += 1 }
                result.tracksAdded += added
            } else {
                let playlist = createPlaylist(title: imported.title, initialTracks: [])
                for track in imported.tracks { addTrack(track, toPlaylistID: playlist.id) }
                importedPlaylistIDs[imported.sourceID] = playlist.id
                result.playlistsCreated += 1
                result.tracksAdded += userPlaylists.first { $0.id == playlist.id }?.tracks.count ?? 0
            }
        }
        return result
    }
}
