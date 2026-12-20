import Core
import Foundation
import Observation
import Testing
@testable import YTData

private func reply(_ request: URLRequest, _ body: String, status: Int = 200) throws -> (Data, URLResponse) {
    let url = try #require(request.url)
    return (Data(body.utf8), try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)))
}

private func query(_ request: URLRequest) -> [String: String] {
    let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
    return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { _, last in last })
}

@Test func playlistsFollowPagesOfTheSignedInChannel() async throws {
    let client = YouTubeMusicLibraryClient { request in
        #expect(request.url?.path == "/youtube/v3/playlists")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        let fields = query(request)
        #expect(fields["mine"] == "true")
        #expect(fields["part"] == "snippet,contentDetails")
        if fields["pageToken"] == nil {
            return try reply(request, #"{"nextPageToken":"p2","items":[{"id":"PLA","snippet":{"title":"Road Trip","thumbnails":{"high":{"url":"https://i.ytimg.com/a.jpg"}}},"contentDetails":{"itemCount":12}}]}"#)
        }
        return try reply(request, #"{"items":[{"id":"PLA","snippet":{"title":"Duplicate"}},{"id":"PLB","snippet":{"title":"Focus"}}]}"#)
    }
    let playlists = try await client.playlists(accessToken: "test-token")
    #expect(playlists.map(\.title) == ["Road Trip", "Focus"])
    #expect(playlists.first?.itemCount == 12)
    #expect(playlists.first?.artworkURL?.path == "/a.jpg")
}

@Test func playlistTracksSkipUnavailableVideosAndNameTopicArtists() async throws {
    let client = YouTubeMusicLibraryClient { request in
        #expect(request.url?.path == "/youtube/v3/playlistItems")
        #expect(query(request)["playlistId"] == "PLA")
        return try reply(request, """
        {"items":[
          {"snippet":{"title":"Midnight City","videoOwnerChannelTitle":"M83 - Topic","videoOwnerChannelId":"UC0000000000000000000083","resourceId":{"videoId":"M7lc1UVf-VE"}}},
          {"snippet":{"title":"Deleted video","resourceId":{"videoId":"dQw4w9WgXcQ"}}},
          {"snippet":{"title":"Bad id","videoOwnerChannelTitle":"Someone","resourceId":{"videoId":"short"}}},
          {"snippet":{"title":"Midnight City again","videoOwnerChannelTitle":"M83 - Topic","resourceId":{"videoId":"M7lc1UVf-VE"}}},
          {"snippet":{"title":"Gangnam Style","videoOwnerChannelTitle":"officialpsy","videoOwnerChannelId":"UC0000000000000000000001","resourceId":{"videoId":"9bZkp7q19f0"}}}
        ]}
        """)
    }
    let tracks = try await client.tracks(accessToken: "t", playlistID: "PLA")
    #expect(tracks.map(\.id) == ["M7lc1UVf-VE", "9bZkp7q19f0"])
    #expect(tracks[0].artist == "M83")
    #expect(tracks[0].artistID == "UC0000000000000000000083")
    #expect(tracks[1].artist == "officialpsy")
    #expect(tracks[1].artistID == nil)
}

@Test func likedMusicKeepsOnlyTheMusicCategory() async throws {
    let client = YouTubeMusicLibraryClient { request in
        #expect(request.url?.path == "/youtube/v3/videos")
        #expect(query(request)["myRating"] == "like")
        return try reply(request, """
        {"items":[
          {"id":"M7lc1UVf-VE","snippet":{"title":"Song","channelTitle":"Band - Topic","channelId":"UC0000000000000000000083","categoryId":"10"},"contentDetails":{"duration":"PT4M3S"}},
          {"id":"dQw4w9WgXcQ","snippet":{"title":"Cooking show","channelTitle":"Chef","categoryId":"26"},"contentDetails":{"duration":"PT12M"}}
        ]}
        """)
    }
    let liked = try await client.likedMusic(accessToken: "t")
    #expect(liked.map(\.id) == ["M7lc1UVf-VE"])
    #expect(liked.first?.artist == "Band")
    #expect(liked.first?.duration == 243)
}

@Test(arguments: [
    ("PT4M3S", 243.0), ("PT1H", 3_600.0), ("P1DT1S", 86_401.0), ("PT3M", 180.0),
])
func isoDurationsBecomeSeconds(text: String, seconds: Double) {
    #expect(YouTubeMusicLibraryClient.seconds(iso8601: text) == seconds)
}

@Test(arguments: ["PT0S", "3M", "PT3X", "PT", ""])
func invalidIsoDurationsAreIgnored(text: String) {
    #expect(YouTubeMusicLibraryClient.seconds(iso8601: text) == nil)
}

@MainActor
struct YouTubeMusicImportTests {
    private let roadTrip = YouTubeAccountPlaylist(id: "PLA", title: "Road Trip", itemCount: 2)
    private let focus = YouTubeAccountPlaylist(id: "PLB", title: "Focus", itemCount: 1)
    private let songA = MusicTrack(id: "M7lc1UVf-VE", title: "A")
    private let songB = MusicTrack(id: "9bZkp7q19f0", title: "B")
    private let liked = MusicTrack(id: "dQw4w9WgXcQ", title: "Liked")

    private func makeImport(
        client: ImportClientStub, library: InMemoryMusicLibraryStore, connected: Bool = true
    ) -> YouTubeMusicImport {
        let auth = ImportAuthStub(connected: connected)
        let sync = YouTubeSubscriptionSync(library: ImportYouTubeStoreStub(), auth: auth, client: ImportSubscriptionsStub())
        return YouTubeMusicImport(sync: sync, library: library, client: client)
    }

    @Test func importsTheChosenPlaylistsAndLikedMusicOnce() async {
        let library = InMemoryMusicLibraryStore()
        var client = ImportClientStub()
        client.playlists = [roadTrip, focus]
        client.tracks = ["PLA": [songA, songB], "PLB": [songB]]
        client.liked = [liked]
        let importer = makeImport(client: client, library: library)

        await importer.loadPlaylists()
        #expect(importer.state == .ready)
        #expect(importer.playlists == [roadTrip, focus])

        await importer.importSelection(playlistIDs: ["PLA"], includeLiked: true)
        #expect(importer.state == .finished(MusicLibraryImportResult(likedAdded: 1, playlistsCreated: 1, tracksAdded: 2)))
        #expect(library.playlists().map(\.title) == ["Road Trip"])
        #expect(library.isTrackLiked(videoID: liked.id))

        importer.reset()
        await importer.importSelection(playlistIDs: ["PLA"], includeLiked: true)
        #expect(importer.state == .finished(MusicLibraryImportResult()))
        #expect(library.playlists().count == 1)
    }

    @Test func importNeedsAConnectedChannel() async {
        let importer = makeImport(client: ImportClientStub(), library: InMemoryMusicLibraryStore(), connected: false)
        #expect(!importer.isAvailable)
        await importer.loadPlaylists()
        #expect(importer.state == .failed(String(localized: "Reconnect your YouTube channel, then try again.")))
    }

    @Test func failedDownloadLeavesTheLibraryUntouched() async {
        let library = InMemoryMusicLibraryStore()
        var client = ImportClientStub()
        client.playlists = [roadTrip, focus]
        client.tracks = ["PLA": [songA]]
        client.failingPlaylistID = "PLB"
        let importer = makeImport(client: client, library: library)

        await importer.loadPlaylists()
        await importer.importSelection(playlistIDs: ["PLA", "PLB"], includeLiked: false)
        #expect(importer.state == .failed(String(localized: "Unable to import from YouTube. Please try again.")))
        #expect(library.playlists().isEmpty)
    }
}

private struct ImportClientStub: YouTubeMusicLibraryFetching {
    var playlists: [YouTubeAccountPlaylist] = []
    var tracks: [String: [MusicTrack]] = [:]
    var liked: [MusicTrack] = []
    var failingPlaylistID: String?

    func playlists(accessToken: String) async throws -> [YouTubeAccountPlaylist] { playlists }

    func tracks(accessToken: String, playlistID: String) async throws -> [MusicTrack] {
        if playlistID == failingPlaylistID { throw CatalogError.httpStatus(500) }
        return tracks[playlistID] ?? []
    }

    func likedMusic(accessToken: String) async throws -> [MusicTrack] { liked }
}

@MainActor
private final class ImportSessionStub: YouTubeOAuthSession {
    let isAuthorized = true
    func freshAccessToken() async throws -> String { "token" }
}

@MainActor
private final class ImportAuthStub: YouTubeOAuthBackend {
    let isConfigured = true
    private let connected: Bool

    init(connected: Bool) { self.connected = connected }

    func loadSaved() -> (channelID: String, session: any YouTubeOAuthSession)? {
        connected ? ("UC0000000000000000000011", ImportSessionStub()) : nil
    }

    func authorize() async throws -> any YouTubeOAuthSession { ImportSessionStub() }
    func save(_ session: any YouTubeOAuthSession, channelID: String) throws {}
    func removeSaved() throws {}
    func handle(_ url: URL) {}
}

private struct ImportSubscriptionsStub: YouTubeSubscriptionsFetching {
    func authorizedChannel(accessToken: String) async throws -> ChannelSummary? { nil }
    func subscriptions(accessToken: String, channelID: String) async throws -> [ChannelSummary] { [] }
}

@MainActor
@Observable
private final class ImportYouTubeStoreStub: YouTubeSubscriptionStore {
    var youTubeChannel: ChannelSummary?
    var youTubeSubscriptionsUpdatedAt: Date?
    func replaceYouTubeSubscriptions(_ incoming: [ChannelSummary], for channel: ChannelSummary) throws {}
    func clearYouTubeSubscriptions() throws {}
    func hideYouTubeSubscriptions() {}
}
