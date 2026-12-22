import Core
import Foundation
import SwiftData

@Model
final class MusicTrackRecord {
    @Attribute(.unique) var videoID: String
    var metadata: Data
    var likedAt: Date?
    var playedAt: Date?
    var playCount: Int

    init(videoID: String, metadata: Data, likedAt: Date? = nil, playedAt: Date? = nil, playCount: Int = 0) {
        self.videoID = videoID
        self.metadata = metadata
        self.likedAt = likedAt
        self.playedAt = playedAt
        self.playCount = playCount
    }
}

@Model
final class MusicPlaylistRecord {
    @Attribute(.unique) var playlistID: String
    var title: String
    var tracksData: Data
    var createdAt: Date
    var updatedAt: Date
    /// The playlist this one was imported from, so a later import fills it instead of duplicating it.
    var sourceID: String?

    init(
        playlistID: String = UUID().uuidString, title: String, tracksData: Data,
        createdAt: Date = .now, updatedAt: Date = .now, sourceID: String? = nil
    ) {
        self.playlistID = playlistID
        self.title = title
        self.tracksData = tracksData
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.sourceID = sourceID
    }
}

@Model
final class FollowedMusicArtist {
    @Attribute(.unique) var catalogID: String
    var name: String
    var image: URL?
    var followedAt: Date

    init(_ artist: MusicArtist) {
        catalogID = artist.id
        name = artist.name
        image = artist.avatarURL
        followedAt = .now
    }
}
