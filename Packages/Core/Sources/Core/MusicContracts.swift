import Foundation
import Observation

// MARK: - Playback Mode & Music Transport Enums

public enum PlaybackMode: String, Equatable, Codable, Sendable {
    case video
    case music
}

public enum MusicVisualMode: String, CaseIterable, Identifiable, Equatable, Codable, Sendable {
    case song
    case video

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .song: String(localized: "Song")
        case .video: String(localized: "Video")
        }
    }
}

public enum RepeatMode: String, CaseIterable, Equatable, Codable, Sendable {
    case off
    case all
    case one

    public var next: RepeatMode {
        switch self {
        case .off: .all
        case .all: .one
        case .one: .off
        }
    }

    public var symbol: String {
        switch self {
        case .off, .all: "repeat"
        case .one: "repeat.1"
        }
    }

    public var title: String {
        switch self {
        case .off: String(localized: "Repeat off")
        case .all: String(localized: "Repeat queue")
        case .one: String(localized: "Repeat song")
        }
    }
}

public enum SleepTimerOption: Int, CaseIterable, Identifiable, Equatable, Sendable {
    case off = 0
    case fifteen = 15
    case thirty = 30
    case fortyFive = 45
    case sixty = 60

    public var id: Int { rawValue }

    public var duration: TimeInterval? {
        rawValue > 0 ? TimeInterval(rawValue * 60) : nil
    }

    public var title: String {
        switch self {
        case .off: String(localized: "Off")
        case .fifteen: String(localized: "15 min")
        case .thirty: String(localized: "30 min")
        case .fortyFive: String(localized: "45 min")
        case .sixty: String(localized: "1 hr")
        }
    }

    public var shortLabel: String {
        rawValue > 0 ? String(localized: "\(rawValue) min") : String(localized: "Sleep")
    }
}

// MARK: - Music Domain Models

public struct MusicMood: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let params: String?
    public let queryHint: String
    public let accentHue: Double

    public init(
        id: String,
        title: String,
        params: String? = nil,
        queryHint: String = "",
        accentHue: Double = 0.46
    ) {
        self.id = id
        self.title = title
        self.params = params
        self.queryHint = queryHint
        self.accentHue = accentHue
    }

    public static let all = MusicMood(id: "all", title: String(localized: "All"), params: nil, queryHint: "top music hits", accentHue: 0.46)

    public static let defaults: [MusicMood] = [
        .all,
        MusicMood(id: "focus", title: String(localized: "Focus"), params: "ggMPOg1uX044Z2o5WERLckpU", queryHint: "lofi beats study focus music", accentHue: 0.55),
        MusicMood(id: "relax", title: String(localized: "Relax"), params: "ggMPOg1uX1JOQWZFeDByc2Jm", queryHint: "chill acoustic relax music", accentHue: 0.72),
        MusicMood(id: "energize", title: String(localized: "Energize"), params: "ggMPOg1uXzVuc0dnZlhpV3Ba", queryHint: "energetic pop electronic workout music", accentHue: 0.08),
        MusicMood(id: "commute", title: String(localized: "Commute"), params: "ggMPOg1uX0ozQ2Z3a1Z0R2E4", queryHint: "road trip driving synthwave indie music", accentHue: 0.90),
        MusicMood(id: "workout", title: String(localized: "Workout"), params: "ggMPOg1uX09LWkhnR051NUpV", queryHint: "workout cardio motivation music", accentHue: 0.03),
        MusicMood(id: "sleep", title: String(localized: "Sleep"), params: "ggMPOg1uX1MxaFQ3Z050b3E0", queryHint: "ambient piano sleep calm music", accentHue: 0.63)
    ]
}

public struct MusicTrack: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var title: String
    public var artist: String
    public var artistID: String?
    public var album: String?
    public var albumID: String?
    public var artworkURL: URL?
    public var duration: TimeInterval?
    public var isExplicit: Bool

    public init(
        id: String,
        title: String,
        artist: String = "",
        artistID: String? = nil,
        album: String? = nil,
        albumID: String? = nil,
        artworkURL: URL? = nil,
        duration: TimeInterval? = nil,
        isExplicit: Bool = false
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.artistID = artistID
        self.album = album
        self.albumID = albumID
        self.artworkURL = artworkURL ?? YouTubeID.defaultThumbnailURL(videoID: id)
        self.duration = duration
        self.isExplicit = isExplicit
    }

    public init(video: VideoSummary, album: String? = nil) {
        self.init(
            id: video.id,
            title: video.title,
            artist: video.channelName,
            artistID: video.channelID.isEmpty ? nil : video.channelID,
            album: album,
            albumID: nil,
            artworkURL: video.thumbnailURL ?? YouTubeID.defaultThumbnailURL(videoID: video.id),
            duration: video.duration,
            isExplicit: false
        )
    }

    public var videoSummary: VideoSummary {
        VideoSummary(
            id: id,
            title: title,
            channelID: artistID ?? "",
            channelName: artist,
            thumbnailURL: artworkURL ?? YouTubeID.defaultThumbnailURL(videoID: id),
            duration: duration
        )
    }
}

public struct MusicAlbum: Identifiable, Hashable, Codable, Sendable {
    public var otherVersions: [MusicAlbum]?
    public let id: String
    public var title: String
    public var artist: String
    public var artistID: String?
    public var year: String?
    public var artworkURL: URL?
    public var tracks: [MusicTrack]

    public init(
        id: String,
        title: String,
        artist: String = "",
        artistID: String? = nil,
        year: String? = nil,
        artworkURL: URL? = nil,
        tracks: [MusicTrack] = []
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.artistID = artistID
        self.year = year
        self.artworkURL = artworkURL
        self.tracks = tracks
    }
}

public struct MusicArtist: Identifiable, Hashable, Codable, Sendable {
    public var similarArtists: [MusicArtist]?
    public let id: String
    public var name: String
    public var avatarURL: URL?
    public var subtitle: String?
    public var topTracks: [MusicTrack]
    public var albums: [MusicAlbum]

    public init(
        id: String,
        name: String,
        avatarURL: URL? = nil,
        subtitle: String? = nil,
        topTracks: [MusicTrack] = [],
        albums: [MusicAlbum] = []
    ) {
        self.id = id
        self.name = name
        self.avatarURL = avatarURL
        self.subtitle = subtitle
        self.topTracks = topTracks
        self.albums = albums
    }
}

public struct MusicPlaylist: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var title: String
    public var subtitle: String?
    public var artworkURL: URL?
    public var tracks: [MusicTrack]
    public var isLocal: Bool
    public var updatedAt: Date

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        artworkURL: URL? = nil,
        tracks: [MusicTrack] = [],
        isLocal: Bool = false,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.artworkURL = artworkURL ?? tracks.first?.artworkURL
        self.tracks = tracks
        self.isLocal = isLocal
        self.updatedAt = updatedAt
    }
}

public struct MusicHomeFeed: Equatable, Sendable {
    public var moods: [MusicMood]
    public var quickPicks: [MusicTrack]
    public var featuredPlaylists: [MusicPlaylist]
    public var featuredAlbums: [MusicAlbum]
    public var featuredArtists: [MusicArtist]

    public init(
        moods: [MusicMood] = MusicMood.defaults,
        quickPicks: [MusicTrack] = [],
        featuredPlaylists: [MusicPlaylist] = [],
        featuredAlbums: [MusicAlbum] = [],
        featuredArtists: [MusicArtist] = []
    ) {
        self.moods = moods
        self.quickPicks = quickPicks
        self.featuredPlaylists = featuredPlaylists
        self.featuredAlbums = featuredAlbums
        self.featuredArtists = featuredArtists
    }
}

public enum MusicSearchFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case songs = "Songs"
    case albums = "Albums"
    case artists = "Artists"
    case playlists = "Playlists"

    public var id: String { rawValue }
}

public enum MusicSearchResult: Identifiable, Hashable, Sendable {
    case track(MusicTrack)
    case album(MusicAlbum)
    case artist(MusicArtist)
    case playlist(MusicPlaylist)

    public var id: String {
        switch self {
        case let .track(item): "track.\(item.id)"
        case let .album(item): "album.\(item.id)"
        case let .artist(item): "artist.\(item.id)"
        case let .playlist(item): "playlist.\(item.id)"
        }
    }
}

public struct MusicLyrics: Equatable, Sendable {
    public let text: String
    public let source: String?

    public init(text: String, source: String? = nil) {
        self.text = text
        self.source = source
    }
}

// MARK: - Segregated Music Protocols (ISP)

public protocol MusicCatalog: Sendable {
    func homeFeed(mood: MusicMood?) async throws -> MusicHomeFeed
    func search(_ query: String, filter: MusicSearchFilter, token: String?) async throws -> Page<MusicSearchResult>
    func radioQueue(for videoID: String) async throws -> [MusicTrack]
    func lyrics(for videoID: String) async throws -> MusicLyrics?
    func related(for videoID: String) async throws -> [MusicTrack]
    func playlist(id: String) async throws -> MusicPlaylist
    func artist(id: String) async throws -> MusicArtist
    func album(id: String) async throws -> MusicAlbum
}

@MainActor
public protocol PlaybackQueueControlling: AnyObject, Observable {
    var mode: PlaybackMode { get }
    var musicVisualMode: MusicVisualMode { get }
    var queue: [MusicTrack] { get }
    var currentQueueIndex: Int? { get }
    var currentTrack: MusicTrack? { get }
    var isShuffled: Bool { get }
    var repeatMode: RepeatMode { get }
    var downloadedQueue: Bool { get }
    var radioStartIndex: Int? { get }
    var canRestoreQueue: Bool { get }
    func restoreQueue()
    var autoRadioEnabled: Bool { get set }
    var sleepTimerRemaining: TimeInterval? { get }
    var activeSleepTimer: SleepTimerOption { get }
    var canPlayPrevious: Bool { get }
    var canPlayNext: Bool { get }

    func playMusic(_ track: MusicTrack, queue: [MusicTrack], startExpanded: Bool)
    func playDownloadedMusic(_ tracks: [MusicTrack], shuffled: Bool)
    func enqueueNext(_ track: MusicTrack)
    func appendToQueue(_ track: MusicTrack)
    func playQueueIndex(_ index: Int)
    func moveQueueItem(fromOffsets: IndexSet, toOffset: Int)
    func removeQueueItem(at index: Int)
    func nextTrack()
    func previousTrack()
    func toggleShuffle()
    func cycleRepeatMode()
    func setMusicVisualMode(_ mode: MusicVisualMode)
    func setSleepTimer(_ option: SleepTimerOption)
}

public extension PlaybackQueueControlling {
    var mode: PlaybackMode { .video }
    var musicVisualMode: MusicVisualMode { .song }
    var queue: [MusicTrack] { [] }
    var currentQueueIndex: Int? { nil }
    var currentTrack: MusicTrack? { nil }
    var isShuffled: Bool { false }
    var repeatMode: RepeatMode { .off }
    var downloadedQueue: Bool { false }
    var radioStartIndex: Int? { nil }
    var canRestoreQueue: Bool { false }
    func restoreQueue() {}
    var autoRadioEnabled: Bool {
        get { true }
        set {}
    }
    var sleepTimerRemaining: TimeInterval? { nil }
    var activeSleepTimer: SleepTimerOption { .off }
    var canPlayPrevious: Bool { false }
    var canPlayNext: Bool { false }

    func playMusic(_ track: MusicTrack, queue: [MusicTrack] = [], startExpanded: Bool = false) {}
    func playDownloadedMusic(_ tracks: [MusicTrack], shuffled: Bool) {
        let ordered = shuffled ? tracks.shuffled() : tracks
        if let first = ordered.first { playMusic(first, queue: ordered, startExpanded: false) }
    }
    func enqueueNext(_ track: MusicTrack) {}
    func appendToQueue(_ track: MusicTrack) {}
    func playQueueIndex(_ index: Int) {}
    func moveQueueItem(fromOffsets: IndexSet, toOffset: Int) {}
    func removeQueueItem(at index: Int) {}
    func nextTrack() {}
    func previousTrack() {}
    func toggleShuffle() {}
    func cycleRepeatMode() {}
    func setMusicVisualMode(_ mode: MusicVisualMode) {}
    func setSleepTimer(_ option: SleepTimerOption) {}
}

@MainActor
public protocol MusicLibraryStore: AnyObject, Observable {
    func followedArtists() -> [MusicArtist]
    func setFollowed(_ followed: Bool, artist: MusicArtist)
    func likedTracks() -> [MusicTrack]
    func isTrackLiked(videoID: String) -> Bool
    func setLiked(_ liked: Bool, track: MusicTrack)
    func musicHistory() -> [MusicTrack]
    func recordMusicPlay(_ track: MusicTrack)
    func removeFromMusicHistory(videoIDs: Set<String>)
    func playlists() -> [MusicPlaylist]
    @discardableResult func createPlaylist(title: String, initialTracks: [MusicTrack]) -> MusicPlaylist
    func renamePlaylist(id: String, title: String)
    func deletePlaylist(id: String)
    func addTrack(_ track: MusicTrack, toPlaylistID: String)
    func removeTrack(videoID: String, fromPlaylistID: String)
    func moveTrack(inPlaylistID: String, fromOffsets: IndexSet, toOffset: Int)
    /// Copies liked tracks and playlists from another library in one pass.
    /// Tracks already liked keep their date; a playlist imported before only gains the tracks it lacks.
    @discardableResult
    func importMusicLibrary(likedTracks: [MusicTrack], playlists: [ImportedMusicPlaylist]) -> MusicLibraryImportResult
}

/// A playlist read from another service. `sourceID` links later imports to the same local playlist.
public extension MusicLibraryStore {
    func followedArtists() -> [MusicArtist] { [] }
    func setFollowed(_ followed: Bool, artist: MusicArtist) {}
}

public struct ImportedMusicPlaylist: Hashable, Sendable {
    public let sourceID: String
    public var title: String
    public var tracks: [MusicTrack]

    public init(sourceID: String, title: String, tracks: [MusicTrack]) {
        self.sourceID = sourceID
        self.title = title
        self.tracks = tracks
    }
}

public struct MusicLibraryImportResult: Equatable, Sendable {
    public var likedAdded = 0
    public var playlistsCreated = 0
    public var playlistsUpdated = 0
    public var tracksAdded = 0

    public init(likedAdded: Int = 0, playlistsCreated: Int = 0, playlistsUpdated: Int = 0, tracksAdded: Int = 0) {
        self.likedAdded = likedAdded
        self.playlistsCreated = playlistsCreated
        self.playlistsUpdated = playlistsUpdated
        self.tracksAdded = tracksAdded
    }
}

public extension MusicLibraryStore {
    func toggleLike(_ track: MusicTrack) {
        setLiked(!isTrackLiked(videoID: track.id), track: track)
    }
}
