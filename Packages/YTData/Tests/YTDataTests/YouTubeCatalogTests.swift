import Core
import Foundation
import Testing
import os
@testable import YTData

private let channelID = "UCSJ4gkVC6NrvII8umztf0Ow"
private let videoID = "nx32Ue0AAA0"
private let fixtureDate = Date(timeIntervalSince1970: 1_795_363_200)

@Test
func searchAndContinuationFromCapturedResponses() async throws {
    let catalog = YouTubeCatalog { request in
        #expect(request.url?.path == "/youtubei/v1/search")
        let body = try postBody(request)
        if let continuation = body["continuation"] as? String {
            #expect(continuation == "captured-search-page-2")
            #expect(body["query"] == nil)
            return try response(request, fixture("search-continuation"))
        }
        #expect(body["query"] as? String == "lofi")
        return try response(request, fixture("search"))
    }

    let first = try await catalog.search("  lofi\n", token: nil)
    let videos = searchVideos(first)
    #expect(videos.count >= 10)
    let selected = try #require(videos.first { $0.id == "WWjDHX-s-vc" })
    #expect(selected.title.hasPrefix("Warm Lofi Coffee"))
    #expect(selected.channelID == "UCPb7HS_gEFJYV-1IOrKIUKw")
    #expect(selected.channelName == "W I N D")
    #expect(selected.duration == 42_899)
    #expect(selected.viewCount == 22_957)
    #expect(selected.thumbnailURL?.host == "i.ytimg.com")
    let channel = try #require(first.items.compactMap { result -> ChannelSummary? in
        if case let .channel(channel) = result { return channel }
        return nil
    }.first)
    #expect(channel.id == channelID)
    #expect(channel.name == "Lofi Girl")
    #expect(channel.avatarURL?.scheme == "https")

    let token: String = try #require(first.nextToken)
    let next = try await catalog.search("lofi", token: token)
    #expect(searchVideos(next).first?.id == "tn80RiPe0s8")
    #expect(next.nextToken == "captured-search-page-3")
}

@Test
func capturedDetailsUseModernRecommendationsAndDescription() async throws {
    let catalog = YouTubeCatalog { request in
        #expect(request.url?.path == "/youtubei/v1/next")
        #expect(try postBody(request)["videoId"] as? String == videoID)
        return try response(request, fixture("next"))
    }

    let details = try await catalog.details(videoID: videoID)
    #expect(details.summary.id == videoID)
    #expect(details.summary.title == "a rainy night 🌧️ lofi rain for deep focus")
    #expect(details.summary.channelName == "Lofi Girl")
    #expect(details.summary.channelID == channelID)
    #expect(details.summary.viewCount == 324_235)
    #expect(details.summary.publishedAt == isoDate("2026-11-18T00:00:00Z"))
    #expect(details.summary.thumbnailURL?.lastPathComponent == "hqdefault.jpg")
    #expect(details.description.hasPrefix("Settle in and get cozy"))
    let related = try #require(details.related.first)
    #expect(related.id == "noRrKdr59eg")
    #expect(related.channelName == "Quarto3AM")
    #expect(related.channelID == "UCDrBDUFPiEYHSmQ5lOa7U8A")
    #expect(related.thumbnailURL?.host == "i.ytimg.com")
    #expect(related.duration == 14_444)
    #expect(related.viewCount == 90)
}

@Test
func legacyDetailsAndMissingFields() async throws {
    let catalog = YouTubeCatalog { request in
        try response(request, fixture("next-legacy"))
    }
    let details = try await catalog.details(videoID: "legacyVideo")
    #expect(details.summary.title == "Ancien format")
    #expect(details.description == "Description historique")
    #expect(details.summary.channelID.isEmpty)
    #expect(details.summary.viewCount == nil)
    #expect(details.summary.thumbnailURL?.absoluteString == "https://i.ytimg.com/legacy-large.jpg")
    #expect(details.related.map(\.id) == ["oldRelated1", "oldRelated2"])
    #expect(details.related[0].thumbnailURL == nil)
    #expect(details.related[0].duration == nil)
    #expect(details.related[1].duration == 201)
}

@Test
func channelVideosAndContinuationFromCapturedResponses() async throws {
    let catalog = YouTubeCatalog(transport: { request in
        #expect(request.url?.path == "/youtubei/v1/browse")
        let body = try postBody(request)
        if let continuation = body["continuation"] as? String {
            #expect(continuation == "captured-browse-page-2")
            #expect(body["browseId"] == nil)
            return try response(request, fixture("browse-continuation"))
        }
        #expect(body["browseId"] as? String == channelID)
        #expect(body["params"] as? String == "EgZ2aWRlb3PyBgQKAjoA")
        return try response(request, fixture("browse"))
    }, now: { fixtureDate })

    let page = try await catalog.channelVideos(channelID: channelID, token: nil)
    let video = try #require(page.items.first)
    #expect(video.id == videoID)
    #expect(video.channelName == "Lofi Girl")
    #expect(video.channelID == channelID)
    #expect(video.duration == 28_800)
    #expect(video.publishedAt == fixtureDate.addingTimeInterval(-4 * 86_400))
    #expect(video.thumbnailURL?.host == "i.ytimg.com")

    let token: String = try #require(page.nextToken)
    let second = try await catalog.channelVideos(channelID: channelID, token: token)
    #expect(second.items.first?.id == "S-4hwfyK-XQ")
    #expect(second.items.allSatisfy { $0.channelID == channelID })
    #expect(second.nextToken == "captured-browse-page-3")
}

@Test
func malformedAndRateLimitedResponsesProduceErrors() async throws {
    let badJSON = YouTubeCatalog { request in response(request, Data("not json".utf8)) }
    await #expect(throws: CatalogError.invalidResponse) {
        try await badJSON.search("lofi", token: nil)
    }

    let rateLimited = YouTubeCatalog { request in response(request, Data(), status: 429) }
    await #expect(throws: CatalogError.httpStatus(429)) {
        try await rateLimited.channelVideos(channelID: channelID, token: nil)
    }

    let missingFields = YouTubeCatalog { request in response(request, Data("{}".utf8)) }
    let empty = try await missingFields.details(videoID: videoID)
    #expect(empty.summary.title.isEmpty)
    #expect(empty.description.isEmpty)
    #expect(empty.related.isEmpty)
}

@Test
func capturedFeedParsesAndCachesForFifteenMinutes() async throws {
    let probe = FeedProbe(data: try fixture("uploads", extension: "xml"))
    let clock = OSAllocatedUnfairLock(initialState: fixtureDate)
    let catalog = YouTubeCatalog(transport: { try await probe.respond(to: $0) }, now: { clock.withLock { $0 } })
    let first = try await catalog.latestUploads(channelIDs: [channelID, channelID])
    let mostRecent = try #require(first.first)
    #expect(mostRecent.id == videoID)
    #expect(mostRecent.channelName == "Lofi Girl")
    #expect(mostRecent.channelID == channelID)
    #expect(mostRecent.thumbnailURL?.host == "i3.ytimg.com")
    #expect(mostRecent.publishedAt == isoDate("2026-11-18T19:00:10Z"))
    #expect(mostRecent.viewCount != nil)
    let dates = first.compactMap(\.publishedAt)
    #expect(dates.count == first.count && dates == dates.sorted(by: >))

    clock.withLock { $0.addTimeInterval(899) }
    #expect(try await catalog.latestUploads(channelIDs: [channelID]) == first)
    #expect(await probe.calls[channelID] == 1)
    clock.withLock { $0.addTimeInterval(1) }
    #expect(try await catalog.latestUploads(channelIDs: [channelID]) == first)
    #expect(await probe.calls[channelID] == 2)
}

@Test
func feedsShareConcurrencyLimitAndInFlightRequestsAcrossCalls() async throws {
    let probe = FeedProbe(data: try fixture("uploads", extension: "xml"))
    let catalog = YouTubeCatalog { try await probe.respond(to: $0) }
    let ids = (0..<16).map { "UC\($0)" }
    async let first = catalog.latestUploads(channelIDs: Array(ids[0..<12]))
    async let second = catalog.latestUploads(channelIDs: Array(ids[4..<16]))
    let results = try await (first, second)
    #expect(results.0.count == 15)
    #expect(results.1.count == 15)
    #expect(await probe.calls.count == ids.count)
    #expect(await probe.calls.values.allSatisfy { $0 == 1 })
    #expect(await probe.peak > 1)
    #expect(await probe.peak <= 8)
}

@Test
func feedFailuresPreserveSuccessfulChannelsAndRemainRetryable() async throws {
    let probe = FeedProbe(data: try fixture("uploads", extension: "xml"), failingChannel: "UCunavailable")
    let catalog = YouTubeCatalog { try await probe.respond(to: $0) }
    #expect(try await catalog.latestUploads(channelIDs: [channelID, "UCunavailable"]).first?.id == videoID)
    await #expect(throws: CatalogError.httpStatus(404)) {
        try await catalog.latestUploads(channelIDs: ["UCunavailable"])
    }
    #expect(await probe.calls["UCunavailable"] == 2)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["YTData_LIVE_TESTS"] == "1"))
func liveLofiCatalog() async throws {
    let catalog = YouTubeCatalog()
    let results = try await catalog.search("lofi", token: nil)
    #expect(searchVideos(results).count >= 10)
    let searchToken: String = try #require(results.nextToken)
    let more = try await catalog.search("lofi", token: searchToken)
    #expect(!searchVideos(more).isEmpty)
    let details = try await catalog.details(videoID: videoID)
    #expect(!details.summary.title.isEmpty)
    #expect(!details.related.isEmpty)
    if !details.comments.isDisabled, let commentsToken = details.comments.effectiveInitialToken {
        let commentsPage = try await catalog.comments(token: commentsToken)
        #expect(!commentsPage.items.isEmpty)
        if let repliesToken = commentsPage.items.compactMap(\.repliesToken).first {
            let repliesPage = try await catalog.comments(token: repliesToken)
            #expect(!repliesPage.items.isEmpty)
        }
    }
    let channel = try await catalog.channelVideos(channelID: channelID, token: nil)
    #expect(!channel.items.isEmpty)
    let channelToken: String = try #require(channel.nextToken)
    let next = try await catalog.channelVideos(channelID: channelID, token: channelToken)
    #expect(!next.items.isEmpty)
    #expect(try await !catalog.latestUploads(channelIDs: [channelID]).isEmpty)
}

private func searchVideos(_ page: Page<SearchResult>) -> [VideoSummary] {
    page.items.compactMap {
        if case let .video(video) = $0 { return video }
        return nil
    }
}

private func fixture(_ name: String, extension type: String = "json") throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: type, subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

private func postBody(_ request: URLRequest) throws -> [String: Any] {
    #expect(request.httpMethod == "POST")
    #expect(request.url?.host == "www.youtube.com")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    let data = try #require(request.httpBody)
    let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let context = try #require(body["context"] as? [String: [String: String]])
    #expect(context["client"]?["hl"] == YouTubeCatalog.defaultLanguageCode)
    #expect(context["client"]?["gl"] == YouTubeCatalog.defaultRegionCode)
    #expect(context["client"]?["clientName"] == "WEB")
    return body
}

private func response(_ request: URLRequest, _ data: Data, status: Int = 200) -> (Data, HTTPURLResponse) {
    let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
    return (data, response)
}

private actor FeedProbe {
    let data: Data
    let failingChannel: String?
    private(set) var active = 0
    private(set) var peak = 0
    private(set) var calls: [String: Int] = [:]

    init(data: Data, failingChannel: String? = nil) {
        self.data = data
        self.failingChannel = failingChannel
    }

    func respond(to request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        #expect(request.url?.path == "/feeds/videos.xml")
        let url = try #require(request.url)
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let id = try #require(components?.queryItems?.first { $0.name == "channel_id" }?.value)
        calls[id, default: 0] += 1
        active += 1
        peak = max(active, peak)
        defer { active -= 1 }
        try await Task.sleep(for: .milliseconds(25))
        return response(request, data, status: id == failingChannel ? 404 : 200)
    }
}

@Test func originalTitlesOverrideOnlyTheVideoTitleAndShareRequests() async throws {
    let calls = OSAllocatedUnfairLock(initialState: 0)
    let titles = YouTubeVideoTitles(transport: { request in
        calls.withLock { $0 += 1 }
        #expect(request.url?.host == "www.youtube.com")
        #expect(request.url?.path == "/oembed")
        #expect(!request.httpShouldHandleCookies)
        let items = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)?.queryItems
        #expect(items?.first(where: { $0.name == "url" })?.value == "https://www.youtube.com/watch?v=\(videoID)")
        try await Task.sleep(for: .milliseconds(30))
        return response(request, Data(#"{"title":"  Un été au Japon 日本 🌧️  "}"#.utf8))
    })
    let catalog = YouTubeCatalog(transport: { request in
        try response(request, fixture("next"))
    }, titles: titles)
    async let title = titles.title(for: videoID)
    async let same = titles.title(for: videoID)
    let details = try await catalog.details(videoID: videoID)
    let results = await [title, same, titles.title(for: videoID)]
    #expect(results == Array(repeating: "Un été au Japon 日本 🌧️", count: 3))
    #expect(details.summary.title == "Un été au Japon 日本 🌧️")
    #expect(details.summary.channelName == "Lofi Girl")
    #expect(!details.related.isEmpty)
    #expect(await titles.title(for: "invalid") == nil)
    #expect(calls.withLock { $0 } == 1)
}

@Test func missingOriginalTitlePreservesCatalogTitle() async throws {
    for status in [200, 404] {
        let titles = YouTubeVideoTitles(transport: { request in
            response(request, Data(#"{"title":" "}"#.utf8), status: status)
        })
        let catalog = YouTubeCatalog(transport: { request in
            try response(request, fixture("next-legacy"))
        }, titles: titles)
        let details = try await catalog.details(videoID: videoID)
        #expect(details.summary.title == "Ancien format")
    }
}
