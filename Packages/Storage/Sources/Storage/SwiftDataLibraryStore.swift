import Core
import Foundation
import OSLog
import Observation
import SwiftData

@Model
final class Subscription {
    @Attribute(.unique) var channelID: String
    var name: String
    var avatarURL: URL?
    var addedAt: Date

    init(channel: ChannelSummary, addedAt: Date = .now) {
        channelID = channel.id
        name = channel.name
        avatarURL = channel.avatarURL
        self.addedAt = addedAt
    }

    var summary: ChannelSummary {
        ChannelSummary(id: channelID, name: name, avatarURL: avatarURL)
    }
}

@Model
final class PlaybackPosition {
    @Attribute(.unique) var videoID: String
    var seconds: TimeInterval
    var updatedAt: Date

    init(videoID: String, seconds: TimeInterval) {
        self.videoID = videoID
        self.seconds = seconds
        updatedAt = .now
    }
}

@Model
final class YouTubeSubscriptions {
    // Existing stores used a Google account ID. New snapshots store the authorized YouTube channel ID.
    var accountID: String
    var channelName: String?
    var channels: Data
    var updatedAt: Date

    init(channel: ChannelSummary, channels: Data, updatedAt: Date) {
        accountID = channel.id
        channelName = channel.name
        self.channels = channels
        self.updatedAt = updatedAt
    }
}

@Model
final class LibraryVideo {
    @Attribute(.unique) var videoID: String
    var metadata: Data
    var watchedAt: Date?
    var savedAt: Date?

    init(videoID: String, metadata: Data) {
        self.videoID = videoID
        self.metadata = metadata
    }
}

@Model
final class OpenTab {
    @Attribute(.unique) var videoID: String
    var metadata: Data
    var order: Int
    var addedAt: Date
    var lastActiveAt: Date?
    var watched: Bool
    var isActive: Bool

    init(videoID: String, metadata: Data, order: Int, addedAt: Date, lastActiveAt: Date?, watched: Bool, isActive: Bool) {
        self.videoID = videoID
        self.metadata = metadata
        self.order = order
        self.addedAt = addedAt
        self.lastActiveAt = lastActiveAt
        self.watched = watched
        self.isActive = isActive
    }
}

@MainActor
@Observable
public final class SwiftDataLibraryStore: LibraryStore, YouTubeSubscriptionStore, MusicLibraryStore, VideoTabStore {
    private struct CachedVideo {
        var video: VideoSummary
        var watchedAt: Date?
        var savedAt: Date?
    }

    private struct CachedMusicTrack {
        var track: MusicTrack
        var likedAt: Date?
        var playedAt: Date?
        var playCount: Int
    }

    private let container: ModelContainer
    private let context: ModelContext
    private let logger = Logger(subsystem: "org.titube.app", category: "storage")
    private var channels: [ChannelSummary] = []
    @ObservationIgnored private var localChannelIDs: Set<String> = []
    private var youtubeChannels: [ChannelSummary] = []
    private var youtubeChannelIDs: Set<String> = []
    public private(set) var youTubeChannel: ChannelSummary?
    public private(set) var youTubeSubscriptionsUpdatedAt: Date?
    @ObservationIgnored private var cachedVideos: [String: CachedVideo] = [:]
    private var history: [VideoSummary] = []
    private var later: [VideoSummary] = []
    private var laterIDs: Set<String> = []

    @ObservationIgnored private var cachedMusicTracks: [String: CachedMusicTrack] = [:]
    private var likedMusic: [MusicTrack] = []
    private var likedMusicIDs: Set<String> = []
    private var recentMusic: [MusicTrack] = []
    private var localPlaylists: [MusicPlaylist] = []

    public convenience init(inMemory: Bool = false) throws {
        try self.init(configuration: ModelConfiguration(isStoredInMemoryOnly: inMemory))
    }

    public convenience init(url: URL) throws {
        try self.init(configuration: ModelConfiguration(url: url))
    }

    private init(configuration: ModelConfiguration) throws {
        let schema = Schema([
            Subscription.self,
            PlaybackPosition.self,
            YouTubeSubscriptions.self,
            LibraryVideo.self,
            FollowedMusicArtist.self,
            MusicTrackRecord.self,
            MusicPlaylistRecord.self,
            OpenTab.self
        ])
        container = try ModelContainer(for: schema, configurations: [configuration])
        context = container.mainContext
        context.autosaveEnabled = false
        try refreshSubscriptions()
        loadInitialVideoCache(try context.fetch(FetchDescriptor<LibraryVideo>()))
        artistRecords = try context.fetch(FetchDescriptor<FollowedMusicArtist>(
            sortBy: [SortDescriptor(\.followedAt, order: .reverse)]))
        loadInitialMusicCache(
            tracks: try context.fetch(FetchDescriptor<MusicTrackRecord>()),
            playlists: try context.fetch(FetchDescriptor<MusicPlaylistRecord>())
        )
        if let snapshot = try context.fetch(FetchDescriptor<YouTubeSubscriptions>()).first,
           let name = snapshot.channelName,
           let saved = try? JSONDecoder().decode([ChannelSummary].self, from: snapshot.channels) {
            let channel = ChannelSummary(id: snapshot.accountID, name: name)
            setYouTubeCache(saved, channel: channel, updatedAt: snapshot.updatedAt)
        }
    }

    public func subscriptions() -> [ChannelSummary] {
        youtubeChannels + channels.filter { !youtubeChannelIDs.contains($0.id) }
    }

    public func isSubscribed(channelID: String) -> Bool {
        youtubeChannelIDs.contains(channelID) || localChannelIDs.contains(channelID)
    }

    public func isYouTubeSubscription(channelID: String) -> Bool {
        youtubeChannelIDs.contains(channelID)
    }

    public func replaceYouTubeSubscriptions(_ incoming: [ChannelSummary], for channel: ChannelSummary) throws {
        var ids = Set<String>()
        let valid = incoming.filter { YouTubeID.isValidChannel($0.id) && ids.insert($0.id).inserted }
        let now = Date()
        let data = try JSONEncoder().encode(valid)
        try saveYouTubeSnapshot(YouTubeSubscriptions(channel: channel, channels: data, updatedAt: now))
        setYouTubeCache(valid, channel: channel, updatedAt: now)
    }

    public func clearYouTubeSubscriptions() throws {
        try saveYouTubeSnapshot(nil)
        hideYouTubeSubscriptions()
    }

    public func hideYouTubeSubscriptions() {
        setYouTubeCache([], channel: nil, updatedAt: nil)
    }

    private func setYouTubeCache(_ channels: [ChannelSummary], channel: ChannelSummary?, updatedAt: Date?) {
        youtubeChannels = channels
        youtubeChannelIDs = Set(channels.map(\.id))
        youTubeChannel = channel
        youTubeSubscriptionsUpdatedAt = updatedAt
    }

    private func saveYouTubeSnapshot(_ updated: YouTubeSubscriptions?) throws {
        do {
            for previous in try context.fetch(FetchDescriptor<YouTubeSubscriptions>()) {
                context.delete(previous)
            }
            if let updated { context.insert(updated) }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    public func subscribe(_ channel: ChannelSummary) {
        guard YouTubeID.isValidChannel(channel.id), !localChannelIDs.contains(channel.id) else { return }
        context.insert(Subscription(channel: channel))
        saveSubscriptionChanges()
    }

    public func unsubscribe(channelID: String) {
        do {
            var query = FetchDescriptor<Subscription>(predicate: #Predicate { $0.channelID == channelID })
            query.fetchLimit = 1
            guard let subscription = try context.fetch(query).first else { return }
            context.delete(subscription)
            saveSubscriptionChanges()
        } catch {
            logger.error("Failed to fetch subscription: \(error.localizedDescription)")
        }
    }

    public func importTakeoutCSV(_ data: Data) throws -> Int {
        let incoming = try TakeoutCSV.channels(in: data)
        var seen = localChannelIDs
        let now = Date()
        var count = 0
        for channel in incoming where seen.insert(channel.id).inserted {
            context.insert(Subscription(channel: channel, addedAt: now))
            count += 1
        }
        guard count > 0 else { return 0 }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        try refreshSubscriptions()
        return count
    }

    public func savePosition(_ seconds: TimeInterval, videoID: String) {
        guard seconds.isFinite, seconds >= 0, !videoID.isEmpty else { return }
        do {
            if let stored = try fetchPosition(videoID) {
                guard stored.seconds != seconds else { return }
                stored.seconds = seconds
                stored.updatedAt = .now
            } else {
                context.insert(PlaybackPosition(videoID: videoID, seconds: seconds))
            }
            try context.save()
        } catch {
            context.rollback()
            logger.error("Failed to save playback position: \(error.localizedDescription)")
        }
    }

    public func position(videoID: String) -> TimeInterval? {
        do {
            return try fetchPosition(videoID)?.seconds
        } catch {
            logger.error("Failed to fetch playback position: \(error.localizedDescription)")
            return nil
        }
    }

    public func watchHistory() -> [VideoSummary] { history }

    public func recordWatch(_ video: VideoSummary) {
        let resolved = Self.mergedMetadata(incoming: video, existing: cachedVideos[video.id]?.video)
        guard history.first != resolved else { return }
        updateVideo(resolved, timestamp: \.watchedAt, cacheTimestamp: \.watchedAt)
    }

    public func removeFromHistory(videoIDs: Set<String>) {
        removeVideos(videoIDs, timestamp: \.watchedAt, cacheTimestamp: \.watchedAt)
    }

    public func watchLater() -> [VideoSummary] { later }

    public func isInWatchLater(videoID: String) -> Bool { laterIDs.contains(videoID) }

    public func setWatchLater(_ saved: Bool, video: VideoSummary) {
        if saved {
            if isInWatchLater(videoID: video.id) {
                let existing = cachedVideos[video.id]?.video
                let resolved = Self.mergedMetadata(incoming: video, existing: existing)
                guard resolved != existing else { return }
                updateStoredMetadata(resolved)
            } else {
                let resolved = Self.mergedMetadata(incoming: video, existing: cachedVideos[video.id]?.video)
                updateVideo(resolved, timestamp: \.savedAt, cacheTimestamp: \.savedAt)
            }
        } else {
            guard isInWatchLater(videoID: video.id) else { return }
            removeFromWatchLater(videoIDs: [video.id])
        }
    }

    public func removeFromWatchLater(videoIDs: Set<String>) {
        removeVideos(videoIDs, timestamp: \.savedAt, cacheTimestamp: \.savedAt)
    }

    private func updateStoredMetadata(_ video: VideoSummary) {
        guard !video.id.isEmpty else { return }
        do {
            guard let existing = try fetchLibraryVideo(video.id) else { return }
            existing.metadata = try JSONEncoder().encode(video)
            try context.save()
            if var cached = cachedVideos[video.id] {
                cached.video = video
                cachedVideos[video.id] = cached
                rebuildVideoLists()
            }
        } catch {
            context.rollback()
            logger.error("Failed to update video metadata: \(error.localizedDescription)")
        }
    }

    private func updateVideo(
        _ video: VideoSummary,
        timestamp: ReferenceWritableKeyPath<LibraryVideo, Date?>,
        cacheTimestamp: WritableKeyPath<CachedVideo, Date?>
    ) {
        guard !video.id.isEmpty else { return }
        do {
            let now = Date.now
            let data = try JSONEncoder().encode(video)
            let record: LibraryVideo
            if let existing = try fetchLibraryVideo(video.id) {
                existing.metadata = data
                existing[keyPath: timestamp] = now
                record = existing
            } else {
                let inserted = LibraryVideo(videoID: video.id, metadata: data)
                inserted[keyPath: timestamp] = now
                context.insert(inserted)
                record = inserted
            }
            try context.save()
            var cached = cachedVideos[video.id] ?? CachedVideo(video: video, watchedAt: record.watchedAt, savedAt: record.savedAt)
            cached.video = video
            cached[keyPath: cacheTimestamp] = now
            cachedVideos[video.id] = cached
            rebuildVideoLists()
        } catch {
            context.rollback()
            logger.error("Failed to update library videos: \(error.localizedDescription)")
        }
    }

    private func removeVideos(
        _ ids: Set<String>,
        timestamp: ReferenceWritableKeyPath<LibraryVideo, Date?>,
        cacheTimestamp: WritableKeyPath<CachedVideo, Date?>
    ) {
        guard !ids.isEmpty else { return }
        do {
            let targetIDs = Array(ids)
            let records = try context.fetch(FetchDescriptor<LibraryVideo>(
                predicate: #Predicate { targetIDs.contains($0.videoID) }
            ))
            for record in records {
                record[keyPath: timestamp] = nil
                if record.watchedAt == nil && record.savedAt == nil { context.delete(record) }
            }
            try context.save()
            for id in ids {
                guard var cached = cachedVideos[id] else { continue }
                cached[keyPath: cacheTimestamp] = nil
                if cached.watchedAt == nil && cached.savedAt == nil {
                    cachedVideos.removeValue(forKey: id)
                } else {
                    cachedVideos[id] = cached
                }
            }
            rebuildVideoLists()
        } catch {
            context.rollback()
            logger.error("Failed to update library videos: \(error.localizedDescription)")
        }
    }

    private func loadInitialVideoCache(_ records: [LibraryVideo]) {
        let decoder = JSONDecoder()
        cachedVideos = [:]
        cachedVideos.reserveCapacity(records.count)
        for record in records {
            guard let video = try? decoder.decode(VideoSummary.self, from: record.metadata) else { continue }
            cachedVideos[record.videoID] = CachedVideo(video: video, watchedAt: record.watchedAt, savedAt: record.savedAt)
        }
        rebuildVideoLists()
    }

    private func rebuildVideoLists() {
        history = cachedVideos.values
            .compactMap { entry in entry.watchedAt.map { (entry.video, $0) } }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
        later = cachedVideos.values
            .compactMap { entry in entry.savedAt.map { (entry.video, $0) } }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
        laterIDs = Set(later.map(\.id))
    }

    private static func mergedMetadata(incoming: VideoSummary, existing: VideoSummary?) -> VideoSummary {
        guard let existing else { return incoming }
        let isFallbackTitle = incoming.title.isEmpty
            || incoming.title == "YouTube Video · \(incoming.id)"
            || incoming.title == String(localized: "YouTube Video · \(incoming.id)")
            || incoming.title == "Vidéo YouTube · \(incoming.id)"
        return VideoSummary(
            id: incoming.id,
            title: isFallbackTitle && !existing.title.isEmpty ? existing.title : incoming.title,
            channelID: incoming.channelID.isEmpty ? existing.channelID : incoming.channelID,
            channelName: incoming.channelName.isEmpty ? existing.channelName : incoming.channelName,
            thumbnailURL: incoming.thumbnailURL ?? existing.thumbnailURL,
            duration: incoming.duration ?? existing.duration,
            publishedAt: incoming.publishedAt ?? existing.publishedAt,
            viewCount: incoming.viewCount ?? existing.viewCount
        )
    }

    private func fetchLibraryVideo(_ videoID: String) throws -> LibraryVideo? {
        var query = FetchDescriptor<LibraryVideo>(predicate: #Predicate { $0.videoID == videoID })
        query.fetchLimit = 1
        return try context.fetch(query).first
    }

    private func fetchPosition(_ videoID: String) throws -> PlaybackPosition? {
        var query = FetchDescriptor<PlaybackPosition>(predicate: #Predicate { $0.videoID == videoID })
        query.fetchLimit = 1
        return try context.fetch(query).first
    }

    private func refreshSubscriptions() throws {
        let query = FetchDescriptor<Subscription>(sortBy: [
            SortDescriptor(\.addedAt, order: .reverse),
            SortDescriptor(\.channelID)
        ])
        channels = try context.fetch(query).map(\.summary)
        localChannelIDs = Set(channels.map(\.id))
    }

    private func saveSubscriptionChanges() {
        do {
            try context.save()
            try refreshSubscriptions()
        } catch {
            context.rollback()
            logger.error("Failed to save subscriptions: \(error.localizedDescription)")
        }
    }

    // MARK: - MusicLibraryStore

    private var artistRecords: [FollowedMusicArtist] = []

    public func followedArtists() -> [MusicArtist] {
        artistRecords.map { MusicArtist(id: $0.catalogID, name: $0.name, avatarURL: $0.image) }
    }

    public func setFollowed(_ followed: Bool, artist: MusicArtist) {
        guard !artist.id.isEmpty else { return }
        do {
            if let index = artistRecords.firstIndex(where: { $0.catalogID == artist.id }) {
                guard !followed else { return }
                context.delete(artistRecords[index])
                try context.save()
                artistRecords.remove(at: index)
            } else if followed {
                let record = FollowedMusicArtist(artist)
                context.insert(record)
                try context.save()
                artistRecords.insert(record, at: 0)
            }
        } catch {
            context.rollback()
            logger.error("Failed to save followed artists: \(error.localizedDescription)")
        }
    }

    public func likedTracks() -> [MusicTrack] { likedMusic }

    public func isTrackLiked(videoID: String) -> Bool {
        likedMusicIDs.contains(videoID)
    }

    public func setLiked(_ liked: Bool, track: MusicTrack) {
        guard !track.id.isEmpty, liked != isTrackLiked(videoID: track.id) else { return }
        do {
            let now = Date.now
            let resolved = Self.mergedTrackMetadata(incoming: track, existing: cachedMusicTracks[track.id]?.track)
            let data = try JSONEncoder().encode(resolved)
            if let existing = try fetchMusicTrack(track.id) {
                existing.metadata = data
                existing.likedAt = liked ? now : nil
                if existing.likedAt == nil && existing.playedAt == nil {
                    context.delete(existing)
                }
            } else if liked {
                context.insert(MusicTrackRecord(videoID: track.id, metadata: data, likedAt: now))
            }
            try context.save()
            var cached = cachedMusicTracks[track.id] ?? CachedMusicTrack(track: resolved, likedAt: nil, playedAt: nil, playCount: 0)
            cached.track = resolved
            cached.likedAt = liked ? now : nil
            if cached.likedAt == nil && cached.playedAt == nil {
                cachedMusicTracks.removeValue(forKey: track.id)
            } else {
                cachedMusicTracks[track.id] = cached
            }
            rebuildMusicLists()
        } catch {
            context.rollback()
            logger.error("Failed to update liked tracks: \(error.localizedDescription)")
        }
    }

    public func musicHistory() -> [MusicTrack] { recentMusic }

    public func recordMusicPlay(_ track: MusicTrack) {
        guard !track.id.isEmpty else { return }
        do {
            let now = Date.now
            let resolved = Self.mergedTrackMetadata(incoming: track, existing: cachedMusicTracks[track.id]?.track)
            let data = try JSONEncoder().encode(resolved)
            let newCount: Int
            if let existing = try fetchMusicTrack(track.id) {
                existing.metadata = data
                existing.playedAt = now
                existing.playCount += 1
                newCount = existing.playCount
            } else {
                newCount = 1
                context.insert(MusicTrackRecord(videoID: track.id, metadata: data, playedAt: now, playCount: 1))
            }
            try context.save()
            var cached = cachedMusicTracks[track.id] ?? CachedMusicTrack(track: resolved, likedAt: nil, playedAt: nil, playCount: 0)
            cached.track = resolved
            cached.playedAt = now
            cached.playCount = newCount
            cachedMusicTracks[track.id] = cached
            rebuildMusicLists()
        } catch {
            context.rollback()
            logger.error("Failed to record music play: \(error.localizedDescription)")
        }
    }

    public func removeFromMusicHistory(videoIDs: Set<String>) {
        guard !videoIDs.isEmpty else { return }
        do {
            let targetIDs = Array(videoIDs)
            let records = try context.fetch(FetchDescriptor<MusicTrackRecord>(
                predicate: #Predicate { targetIDs.contains($0.videoID) }
            ))
            for record in records {
                record.playedAt = nil
                if record.likedAt == nil { context.delete(record) }
            }
            try context.save()
            for id in videoIDs {
                guard var cached = cachedMusicTracks[id] else { continue }
                cached.playedAt = nil
                if cached.likedAt == nil {
                    cachedMusicTracks.removeValue(forKey: id)
                } else {
                    cachedMusicTracks[id] = cached
                }
            }
            rebuildMusicLists()
        } catch {
            context.rollback()
            logger.error("Failed to clear music history: \(error.localizedDescription)")
        }
    }

    public func playlists() -> [MusicPlaylist] { localPlaylists }

    @discardableResult
    public func createPlaylist(title: String, initialTracks: [MusicTrack] = []) -> MusicPlaylist {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmed.isEmpty ? String(localized: "New playlist") : trimmed
        let now = Date.now
        let id = UUID().uuidString
        let playlist = MusicPlaylist(
            id: id,
            title: resolvedTitle,
            subtitle: String(localized: "Local playlist"),
            artworkURL: initialTracks.first?.artworkURL,
            tracks: initialTracks,
            isLocal: true,
            updatedAt: now
        )
        do {
            let data = try JSONEncoder().encode(initialTracks)
            context.insert(MusicPlaylistRecord(playlistID: id, title: resolvedTitle, tracksData: data, createdAt: now, updatedAt: now))
            try context.save()
            localPlaylists.insert(playlist, at: 0)
        } catch {
            context.rollback()
            logger.error("Failed to create playlist: \(error.localizedDescription)")
        }
        return playlist
    }

    public func renamePlaylist(id: String, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        mutatePlaylist(id: id) { record, tracks in
            record.title = trimmed
            _ = tracks
        }
    }

    public func deletePlaylist(id: String) {
        do {
            guard let record = try fetchMusicPlaylist(id) else { return }
            context.delete(record)
            try context.save()
            localPlaylists.removeAll { $0.id == id }
        } catch {
            context.rollback()
            logger.error("Failed to delete playlist: \(error.localizedDescription)")
        }
    }

    public func addTrack(_ track: MusicTrack, toPlaylistID: String) {
        mutatePlaylist(id: toPlaylistID) { _, tracks in
            guard !tracks.contains(where: { $0.id == track.id }) else { return }
            tracks.append(track)
        }
    }

    public func removeTrack(videoID: String, fromPlaylistID: String) {
        mutatePlaylist(id: fromPlaylistID) { _, tracks in
            tracks.removeAll { $0.id == videoID }
        }
    }

    public func moveTrack(inPlaylistID: String, fromOffsets: IndexSet, toOffset: Int) {
        mutatePlaylist(id: inPlaylistID) { _, tracks in
            let moving = fromOffsets.sorted().compactMap { tracks.indices.contains($0) ? tracks[$0] : nil }
            for offset in fromOffsets.sorted(by: >) where tracks.indices.contains(offset) {
                tracks.remove(at: offset)
            }
            let adjusted = toOffset - fromOffsets.filter { $0 < toOffset }.count
            let clamped = max(0, min(tracks.count, adjusted))
            tracks.insert(contentsOf: moving, at: clamped)
        }
    }

    @discardableResult
    public func importMusicLibrary(likedTracks: [MusicTrack], playlists: [ImportedMusicPlaylist]) -> MusicLibraryImportResult {
        var result = MusicLibraryImportResult()
        let now = Date.now
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        var likedUpdates: [String: (track: MusicTrack, likedAt: Date)] = [:]
        var playlistUpdates: [MusicPlaylist] = []
        do {
            // The first track is the most recent like: give it the latest date so the list keeps that order.
            var newLikes: [MusicTrack] = []
            var seen = Set<String>()
            for track in likedTracks where !track.id.isEmpty && !isTrackLiked(videoID: track.id) && seen.insert(track.id).inserted {
                newLikes.append(track)
            }
            for (offset, track) in newLikes.enumerated() {
                let likedAt = now.addingTimeInterval(-Double(offset) / 1000)
                let resolved = Self.mergedTrackMetadata(incoming: track, existing: cachedMusicTracks[track.id]?.track)
                let data = try encoder.encode(resolved)
                if let existing = try fetchMusicTrack(track.id) {
                    existing.metadata = data
                    existing.likedAt = likedAt
                } else {
                    context.insert(MusicTrackRecord(videoID: track.id, metadata: data, likedAt: likedAt))
                }
                likedUpdates[track.id] = (resolved, likedAt)
            }
            result.likedAdded = newLikes.count

            for imported in playlists {
                let sourceID = imported.sourceID
                var query = FetchDescriptor<MusicPlaylistRecord>(predicate: #Predicate { $0.sourceID == sourceID })
                query.fetchLimit = 1
                let record: MusicPlaylistRecord
                var tracks: [MusicTrack]
                let isNew: Bool
                if let existing = try context.fetch(query).first {
                    // Never rewrite a playlist whose stored tracks cannot be read: that would replace them with an
                    // empty list for good.
                    guard let stored = try? Self.decodePlaylistTracks(existing.tracksData, decoder: decoder) else {
                        logger.error("Skipped importing into playlist \(existing.playlistID, privacy: .public): unreadable tracks")
                        continue
                    }
                    record = existing
                    tracks = stored
                    isNew = false
                } else {
                    let title = imported.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    record = MusicPlaylistRecord(
                        title: title.isEmpty ? String(localized: "New playlist") : title,
                        tracksData: Data(), createdAt: now, updatedAt: now, sourceID: sourceID
                    )
                    context.insert(record)
                    tracks = []
                    isNew = true
                    result.playlistsCreated += 1
                }
                var known = Set(tracks.map(\.id))
                let missing = imported.tracks.filter { !$0.id.isEmpty && known.insert($0.id).inserted }
                if missing.isEmpty && !isNew { continue }
                if !isNew { result.playlistsUpdated += 1 }
                tracks.append(contentsOf: missing)
                result.tracksAdded += missing.count
                record.tracksData = try encoder.encode(tracks)
                record.updatedAt = now
                playlistUpdates.append(MusicPlaylist(
                    id: record.playlistID, title: record.title, subtitle: String(localized: "Local playlist"),
                    artworkURL: tracks.first?.artworkURL, tracks: tracks, isLocal: true, updatedAt: now
                ))
            }
            try context.save()
        } catch {
            context.rollback()
            logger.error("Failed to import music library: \(error.localizedDescription)")
            return MusicLibraryImportResult()
        }
        for (id, update) in likedUpdates {
            var cached = cachedMusicTracks[id] ?? CachedMusicTrack(track: update.track, likedAt: nil, playedAt: nil, playCount: 0)
            cached.track = update.track
            cached.likedAt = update.likedAt
            cachedMusicTracks[id] = cached
        }
        if !likedUpdates.isEmpty { rebuildMusicLists() }
        for playlist in playlistUpdates {
            localPlaylists.removeAll { $0.id == playlist.id }
            localPlaylists.append(playlist)
        }
        if !playlistUpdates.isEmpty { localPlaylists.sort { $0.updatedAt > $1.updatedAt } }
        return result
    }

    private func mutatePlaylist(id: String, transform: (MusicPlaylistRecord, inout [MusicTrack]) -> Void) {
        do {
            guard let record = try fetchMusicPlaylist(id) else { return }
            // A decoding failure aborts the change instead of saving an empty list over the stored tracks.
            var tracks = try Self.decodePlaylistTracks(record.tracksData, decoder: JSONDecoder())
            transform(record, &tracks)
            record.tracksData = try JSONEncoder().encode(tracks)
            record.updatedAt = .now
            try context.save()
            let updated = MusicPlaylist(
                id: record.playlistID,
                title: record.title,
                subtitle: String(localized: "Local playlist"),
                artworkURL: tracks.first?.artworkURL,
                tracks: tracks,
                isLocal: true,
                updatedAt: record.updatedAt
            )
            if let index = localPlaylists.firstIndex(where: { $0.id == id }) {
                localPlaylists[index] = updated
            } else {
                localPlaylists.insert(updated, at: 0)
            }
            localPlaylists.sort { $0.updatedAt > $1.updatedAt }
        } catch {
            context.rollback()
            logger.error("Failed to update playlist: \(error.localizedDescription)")
        }
    }

    /// Decodes a playlist's stored tracks. An empty blob is an empty playlist; anything unreadable throws.
    static func decodePlaylistTracks(_ data: Data, decoder: JSONDecoder) throws -> [MusicTrack] {
        if data.isEmpty { return [] }
        return try decoder.decode([MusicTrack].self, from: data)
    }

    private func loadInitialMusicCache(tracks: [MusicTrackRecord], playlists: [MusicPlaylistRecord]) {
        let decoder = JSONDecoder()
        cachedMusicTracks = [:]
        cachedMusicTracks.reserveCapacity(tracks.count)
        for record in tracks {
            guard let track = try? decoder.decode(MusicTrack.self, from: record.metadata) else { continue }
            cachedMusicTracks[record.videoID] = CachedMusicTrack(
                track: track,
                likedAt: record.likedAt,
                playedAt: record.playedAt,
                playCount: record.playCount
            )
        }
        rebuildMusicLists()
        localPlaylists = playlists.compactMap { record in
            let decoded = (try? decoder.decode([MusicTrack].self, from: record.tracksData)) ?? []
            return MusicPlaylist(
                id: record.playlistID,
                title: record.title,
                subtitle: String(localized: "Local playlist"),
                artworkURL: decoded.first?.artworkURL,
                tracks: decoded,
                isLocal: true,
                updatedAt: record.updatedAt
            )
        }.sorted { $0.updatedAt > $1.updatedAt }
    }

    private func rebuildMusicLists() {
        likedMusic = cachedMusicTracks.values
            .compactMap { entry in entry.likedAt.map { (entry.track, $0) } }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
        likedMusicIDs = Set(likedMusic.map(\.id))
        recentMusic = cachedMusicTracks.values
            .compactMap { entry in entry.playedAt.map { (entry.track, $0) } }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
    }

    private func fetchMusicTrack(_ videoID: String) throws -> MusicTrackRecord? {
        var query = FetchDescriptor<MusicTrackRecord>(predicate: #Predicate { $0.videoID == videoID })
        query.fetchLimit = 1
        return try context.fetch(query).first
    }

    private func fetchMusicPlaylist(_ playlistID: String) throws -> MusicPlaylistRecord? {
        var query = FetchDescriptor<MusicPlaylistRecord>(predicate: #Predicate { $0.playlistID == playlistID })
        query.fetchLimit = 1
        return try context.fetch(query).first
    }

    private static func mergedTrackMetadata(incoming: MusicTrack, existing: MusicTrack?) -> MusicTrack {
        guard let existing else { return incoming }
        return MusicTrack(
            id: incoming.id,
            title: incoming.title.isEmpty ? existing.title : incoming.title,
            artist: incoming.artist.isEmpty ? existing.artist : incoming.artist,
            artistID: incoming.artistID ?? existing.artistID,
            album: incoming.album ?? existing.album,
            albumID: incoming.albumID ?? existing.albumID,
            artworkURL: incoming.artworkURL ?? existing.artworkURL,
            duration: incoming.duration ?? existing.duration,
            isExplicit: incoming.isExplicit || existing.isExplicit
        )
    }
}

// MARK: - VideoTabStore

extension SwiftDataLibraryStore {
    public func loadVideoTabs() -> VideoTabsSnapshot {
        do {
            let records = try context.fetch(FetchDescriptor<OpenTab>(sortBy: [
                SortDescriptor(\.order),
                SortDescriptor(\.addedAt)
            ]))
            let decoder = JSONDecoder()
            var snapshot = VideoTabsSnapshot()
            for record in records {
                guard let video = try? decoder.decode(VideoSummary.self, from: record.metadata),
                      video.id == record.videoID else { continue }
                snapshot.tabs.append(VideoTab(
                    video: video,
                    addedAt: record.addedAt,
                    lastActiveAt: record.lastActiveAt,
                    isWatched: record.watched
                ))
                if record.isActive, snapshot.activeID == nil { snapshot.activeID = record.videoID }
            }
            return snapshot
        } catch {
            logger.error("Failed to fetch open tabs: \(error.localizedDescription)")
            return VideoTabsSnapshot()
        }
    }

    public func saveVideoTabs(_ snapshot: VideoTabsSnapshot) {
        do {
            let encoder = JSONEncoder()
            var existing: [String: OpenTab] = [:]
            for record in try context.fetch(FetchDescriptor<OpenTab>()) {
                if existing[record.videoID] == nil {
                    existing[record.videoID] = record
                } else {
                    context.delete(record)
                }
            }
            var kept = Set<String>()
            for (order, tab) in snapshot.tabs.enumerated() where kept.insert(tab.id).inserted {
                let metadata = try encoder.encode(tab.video)
                let isActive = tab.id == snapshot.activeID
                if let record = existing[tab.id] {
                    if record.metadata != metadata { record.metadata = metadata }
                    if record.order != order { record.order = order }
                    if record.addedAt != tab.addedAt { record.addedAt = tab.addedAt }
                    if record.lastActiveAt != tab.lastActiveAt { record.lastActiveAt = tab.lastActiveAt }
                    if record.watched != tab.isWatched { record.watched = tab.isWatched }
                    if record.isActive != isActive { record.isActive = isActive }
                } else {
                    context.insert(OpenTab(
                        videoID: tab.id,
                        metadata: metadata,
                        order: order,
                        addedAt: tab.addedAt,
                        lastActiveAt: tab.lastActiveAt,
                        watched: tab.isWatched,
                        isActive: isActive
                    ))
                }
            }
            for (videoID, record) in existing where !kept.contains(videoID) {
                context.delete(record)
            }
            guard context.hasChanges else { return }
            try context.save()
        } catch {
            context.rollback()
            logger.error("Failed to save open tabs: \(error.localizedDescription)")
        }
    }
}
