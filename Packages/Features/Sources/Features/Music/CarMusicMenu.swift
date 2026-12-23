import Core
import Foundation
import Observation

/// A list the car can show.
public enum CarMusicPage: Hashable, Sendable {
    case library, offline, discover
    case liked, recent
    case playlist(id: String, title: String, isLocal: Bool)
    case album(id: String, title: String)
    /// The tracks still to come, starting with the current one.
    case queue

    /// Whether the page's tracks come from the catalog and have to be loaded.
    var isOnline: Bool {
        switch self {
        case .album, .playlist(_, _, isLocal: false): true
        default: false
        }
    }
}

public enum CarMusicAction: Hashable, Sendable {
    case open(CarMusicPage)
    case play(trackID: String)
    case playQueued(index: Int, trackID: String)
    case shuffle
    case radio(MusicTrack)
    case retry
}

public struct CarMusicRow: Equatable, Sendable {
    public let title: String
    public var detail: String?
    public var artworkURL: URL?
    /// Shown while there is no artwork.
    public let symbol: String
    public var isCurrent = false
    public var isExplicit = false
    public let action: CarMusicAction

    /// Whether the row leads to another list.
    public var opensPage: Bool {
        if case .open = action { return true }
        return false
    }
}

public struct CarMusicSection: Equatable, Sendable {
    public var title: String?
    public var rows: [CarMusicRow]
}

public struct CarMusicScreen: Equatable, Sendable {
    public let title: String
    public var sections: [CarMusicSection] = []
    public var isLoading = false
    public var emptyTitle = ""
    public var emptyMessage = ""
}

/// The music menus shown in the car, kept apart from the car framework so they can be tested.
/// Reading `screen(for:)` inside observation tracking tells when the page has to be drawn again.
@MainActor
@Observable
public final class CarMusicMenu {
    public enum Outcome: Equatable {
        case open(CarMusicPage)
        case showPlayer
        case stay
    }

    /// The most rows and sections the car accepts in one list; it can be much lower while driving.
    public struct Limits: Equatable, Sendable {
        public var rows: Int
        public var sections: Int

        public init(rows: Int, sections: Int) {
            self.rows = rows
            self.sections = sections
        }
    }

    /// How long the Discover suggestions stay as they are before a new visit refreshes them.
    static let feedLifetime: TimeInterval = 60 * 60

    @ObservationIgnored private let player: any PlayerControlling
    @ObservationIgnored private let library: any MusicLibraryStore
    @ObservationIgnored private let offline: (any OfflineLibrary)?
    @ObservationIgnored private let catalog: any MusicCatalog
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var feedDate: Date?

    private var feed: MusicHomeFeed?
    private var onlineTracks: [CarMusicPage: [MusicTrack]] = [:]
    private var loading: Set<CarMusicPage> = []
    private var failed: Set<CarMusicPage> = []

    public init(
        player: any PlayerControlling,
        library: any MusicLibraryStore,
        offline: (any OfflineLibrary)?,
        catalog: any MusicCatalog,
        now: @escaping () -> Date = { Date() }
    ) {
        self.player = player
        self.library = library
        self.offline = offline
        self.catalog = catalog
        self.now = now
    }

    /// The pages at the top level. Downloads are left out when this device keeps none.
    public var tabs: [CarMusicPage] {
        offline == nil ? [.library, .discover] : [.library, .offline, .discover]
    }

    // MARK: Content

    public func screen(for page: CarMusicPage, limits: Limits) -> CarMusicScreen {
        var screen = CarMusicScreen(title: Self.title(of: page))
        switch page {
        case .library:
            screen.sections = librarySections()
        case .discover:
            screen.sections = discoverSections()
            screen.isLoading = feed == nil && !failed.contains(page)
            screen.emptyTitle = String(localized: "No results")
        case .queue:
            screen.sections = [CarMusicSection(rows: queueRows())]
            screen.emptyTitle = String(localized: "Nothing is playing")
        case .liked, .recent, .offline, .playlist, .album:
            let tracks = tracks(on: page)
            screen.sections = trackSections(tracks)
            screen.isLoading = page.isOnline && onlineTracks[page] == nil && !failed.contains(page)
            describeEmpty(page, in: &screen)
        }
        if failed.contains(page), !loading.contains(page) {
            screen.sections = [CarMusicSection(rows: [CarMusicRow(
                title: String(localized: "Try Again"),
                detail: String(localized: "Check your internet connection."),
                symbol: "arrow.clockwise",
                action: .retry
            )])] + screen.sections
        }
        screen.sections = Self.fit(screen.sections.filter { !$0.rows.isEmpty }, limits: limits)
        return screen
    }

    private func librarySections() -> [CarMusicSection] {
        let liked = library.likedTracks()
        let recent = library.musicHistory()
        let playlists = library.playlists()
        return [
            CarMusicSection(rows: [
                CarMusicRow(title: Self.title(of: .liked), detail: Self.count(liked.count),
                            symbol: "heart.fill", action: .open(.liked)),
                CarMusicRow(title: Self.title(of: .recent), detail: Self.count(recent.count),
                            symbol: "clock.arrow.circlepath", action: .open(.recent)),
            ]),
            CarMusicSection(title: String(localized: "Your playlists"), rows: playlists.map { playlist in
                CarMusicRow(
                    title: playlist.title,
                    detail: Self.count(playlist.tracks.count),
                    artworkURL: playlist.artworkURL ?? playlist.tracks.first?.artworkURL,
                    symbol: "music.note.list",
                    action: .open(.playlist(id: playlist.id, title: playlist.title, isLocal: true))
                )
            }),
        ]
    }

    private func discoverSections() -> [CarMusicSection] {
        // Held back until the suggestions are there or known to be missing, so the list appears in one go.
        guard feed != nil || failed.contains(.discover) else { return [] }
        var sections: [CarMusicSection] = []
        if let seed = (player.mode == .music ? player.currentTrack : nil) ?? library.musicHistory().first {
            sections.append(CarMusicSection(rows: [CarMusicRow(
                title: String(localized: "Start radio"),
                detail: String(localized: "Based on \(seed.title)"),
                symbol: "dot.radiowaves.left.and.right",
                action: .radio(seed)
            )]))
        }
        guard let feed else { return sections }
        sections.append(CarMusicSection(title: String(localized: "Quick Picks"), rows: feed.quickPicks.map(row)))
        sections.append(CarMusicSection(title: String(localized: "Mixes & Playlists"), rows: feed.featuredPlaylists.map {
            CarMusicRow(title: $0.title, detail: $0.subtitle, artworkURL: $0.artworkURL, symbol: "music.note.list",
                        action: .open(.playlist(id: $0.id, title: $0.title, isLocal: $0.isLocal)))
        }))
        sections.append(CarMusicSection(title: String(localized: "Albums"), rows: feed.featuredAlbums.map {
            CarMusicRow(title: $0.title, detail: $0.artist, artworkURL: $0.artworkURL, symbol: "square.stack",
                        action: .open(.album(id: $0.id, title: $0.title)))
        }))
        return sections
    }

    private func trackSections(_ tracks: [MusicTrack]) -> [CarMusicSection] {
        let shuffle = CarMusicRow(title: String(localized: "Shuffle"), symbol: "shuffle", action: .shuffle)
        return [
            CarMusicSection(rows: tracks.count > 1 ? [shuffle] : []),
            CarMusicSection(rows: tracks.map(row)),
        ]
    }

    private func queueRows() -> [CarMusicRow] {
        guard player.mode == .music else { return [] }
        let queue = player.queue
        let first = player.currentQueueIndex ?? 0
        guard queue.indices.contains(first) else { return [] }
        return queue.indices[first...].map { index in
            var row = trackRow(queue[index], action: .playQueued(index: index, trackID: queue[index].id))
            row.isCurrent = index == first
            return row
        }
    }

    private func row(_ track: MusicTrack) -> CarMusicRow {
        trackRow(track, action: .play(trackID: track.id))
    }

    private func trackRow(_ track: MusicTrack, action: CarMusicAction) -> CarMusicRow {
        CarMusicRow(
            title: track.title,
            detail: track.artist.isEmpty ? nil : track.artist,
            artworkURL: track.artworkURL,
            symbol: "music.note",
            isCurrent: player.mode == .music && player.currentTrack?.id == track.id,
            isExplicit: track.isExplicit,
            action: action
        )
    }

    private func tracks(on page: CarMusicPage) -> [MusicTrack] {
        switch page {
        case .liked: library.likedTracks()
        case .recent: library.musicHistory()
        case .offline: offline?.downloadedTracks ?? []
        case .discover: feed?.quickPicks ?? []
        case .playlist(let id, _, isLocal: true): library.playlists().first { $0.id == id }?.tracks ?? []
        case .playlist, .album: onlineTracks[page] ?? []
        case .library, .queue: []
        }
    }

    private func describeEmpty(_ page: CarMusicPage, in screen: inout CarMusicScreen) {
        switch page {
        case .liked:
            screen.emptyTitle = String(localized: "No liked tracks")
        case .recent:
            screen.emptyTitle = String(localized: "Nothing played yet")
            screen.emptyMessage = String(localized: "Tracks played from the Music tab will appear here.")
        case .offline:
            screen.emptyTitle = String(localized: "No offline audio tracks")
            screen.emptyMessage = String(localized: "Download music to listen offline.")
        default:
            screen.emptyTitle = String(localized: "Empty playlist")
        }
    }

    // MARK: Loading

    /// Loads what the page needs from the catalog. Pages from the library are always ready.
    public func load(_ page: CarMusicPage) async {
        let isFresh: Bool
        if page == .discover {
            isFresh = feed != nil && feedDate.map { now().timeIntervalSince($0) < Self.feedLifetime } == true
        } else {
            isFresh = !page.isOnline || onlineTracks[page] != nil
        }
        guard !isFresh, loading.insert(page).inserted else { return }
        defer { loading.remove(page) }
        do {
            switch page {
            case .discover:
                feed = try await catalog.homeFeed(mood: nil)
                feedDate = now()
            case .playlist(let id, _, _):
                onlineTracks[page] = try await catalog.playlist(id: id).tracks
            case .album(let id, _):
                onlineTracks[page] = try await catalog.album(id: id).tracks
            default:
                break
            }
            failed.remove(page)
        } catch {
            // Older suggestions are still worth showing.
            if page != .discover || feed == nil { failed.insert(page) }
        }
    }

    // MARK: Selection

    public func select(_ action: CarMusicAction, on page: CarMusicPage) async -> Outcome {
        switch action {
        case .open(let destination):
            return .open(destination)
        case .retry:
            await load(page)
            return .stay
        case .play(let trackID):
            return play(trackID: trackID, on: page)
        case .playQueued(let index, let trackID):
            // The queue may have moved since the list was drawn.
            let queue = player.queue
            let target = queue.indices.contains(index) && queue[index].id == trackID
                ? index : queue.firstIndex { $0.id == trackID }
            guard let target else { return .stay }
            if target == player.currentQueueIndex {
                if !player.isPlaying { player.togglePlay() }
            } else {
                player.playQueueIndex(target)
            }
            return .showPlayer
        case .shuffle:
            return shuffle(page)
        case .radio(let seed):
            let similar = (try? await catalog.radioQueue(for: seed.id)) ?? []
            player.playMusic(seed, queue: [seed] + similar.filter { $0.id != seed.id }, startExpanded: false)
            return .showPlayer
        }
    }

    private func play(trackID: String, on page: CarMusicPage) -> Outcome {
        let tracks = tracks(on: page)
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else { return .stay }
        if page == .offline {
            player.playDownloadedMusic(Array(tracks[index...] + tracks[..<index]), shuffled: false)
        } else {
            player.playMusic(tracks[index], queue: tracks, startExpanded: false)
        }
        return .showPlayer
    }

    private func shuffle(_ page: CarMusicPage) -> Outcome {
        let tracks = tracks(on: page)
        guard let first = tracks.randomElement() else { return .stay }
        if page == .offline {
            player.playDownloadedMusic(tracks, shuffled: true)
        } else {
            player.playMusic(first, queue: tracks, startExpanded: false)
            // Turned on in the player rather than here, so the car's shuffle button shows it and can undo it.
            if !player.isShuffled { player.toggleShuffle() }
        }
        return .showPlayer
    }

    // MARK: Helpers

    static func title(of page: CarMusicPage) -> String {
        switch page {
        case .library: String(localized: "Library")
        case .offline: String(localized: "Offline")
        case .discover: String(localized: "Discover")
        case .liked: String(localized: "Liked tracks")
        case .recent: String(localized: "Recently played")
        case .playlist(_, let title, _), .album(_, let title): title
        case .queue: String(localized: "Up Next")
        }
    }

    private static func count(_ tracks: Int) -> String? {
        guard tracks > 0 else { return nil }
        return tracks == 1 ? String(localized: "1 track") : String(localized: "\(tracks) tracks")
    }

    /// Shares the rows the car accepts between the sections, so a long first section does not hide the next ones.
    static func fit(_ sections: [CarMusicSection], limits: Limits) -> [CarMusicSection] {
        var sections = Array(sections.prefix(max(0, limits.sections)))
        var room = max(0, limits.rows)
        var allowed = Array(repeating: 0, count: sections.count)
        var open = Array(sections.indices)
        while room > 0, !open.isEmpty {
            let share = max(1, room / open.count)
            for index in open where room > 0 {
                let added = min(share, sections[index].rows.count - allowed[index], room)
                allowed[index] += added
                room -= added
            }
            open.removeAll { allowed[$0] == sections[$0].rows.count }
        }
        for index in sections.indices { sections[index].rows = Array(sections[index].rows.prefix(allowed[index])) }
        return sections.filter { !$0.rows.isEmpty }
    }
}
