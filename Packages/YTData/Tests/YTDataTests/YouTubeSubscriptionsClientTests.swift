import Foundation
import Testing
@testable import YTData

@Test func subscriptionsFollowPagesAndDeduplicateChannels() async throws {
    let client = YouTubeSubscriptionsClient { request in
        let url = try #require(request.url)
        #expect(url.host == "www.googleapis.com")
        #expect(url.path == "/youtube/v3/subscriptions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        let fields = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(fields.contains(URLQueryItem(name: "mine", value: "true")))
        #expect(fields.contains(URLQueryItem(name: "maxResults", value: "50")))
        let token = fields.first(where: { $0.name == "pageToken" })?.value
        let body = if token == nil {
            #"{"nextPageToken":"next+page","items":[{"snippet":{"channelId":"UC0000000000000000000011","title":"First Channel","resourceId":{"channelId":"UC0000000000000000000001"},"thumbnails":{"medium":{"url":"https://yt3.example/avatar.jpg"}}}}]}"#
        } else {
            #"{"items":[{"snippet":{"channelId":"UC0000000000000000000011","title":"Duplicate","resourceId":{"channelId":"UC0000000000000000000001"}}},{"snippet":{"channelId":"UC0000000000000000000011","title":"Second Channel","resourceId":{"channelId":"UC0000000000000000000002"}}}]}"#
        }
        if let token {
            #expect(token == "next+page")
            #expect(url.absoluteString.contains("pageToken=next%2Bpage"))
        }
        return (Data(body.utf8), try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
    }
    let channels = try await client.subscriptions(accessToken: "test-token", channelID: "UC0000000000000000000011")
    #expect(channels.map(\.name) == ["First Channel", "Second Channel"])
    #expect(channels.first?.avatarURL?.path == "/avatar.jpg")
}

@Test func subscriptionsDoNotTreatAnIncompleteDownloadAsASnapshot() async throws {
    let client = YouTubeSubscriptionsClient { request in
        let url = try #require(request.url)
        let status = url.query?.contains("pageToken") == true ? 503 : 200
        let data = Data(#"{"items":[],"nextPageToken":"page2"}"#.utf8)
        return (data, try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)))
    }
    await #expect(throws: CatalogError.httpStatus(503)) { try await client.subscriptions(accessToken: "test-token", channelID: "UC0000000000000000000011") }
}

@Test func channelIdentityComesFromTheAuthorizedYouTubeChannel() async throws {
    let client = YouTubeSubscriptionsClient { request in
        let url = try #require(request.url)
        #expect(url.path == "/youtube/v3/channels")
        #expect(url.query?.contains("mine=true") == true)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer brand-token")
        let body = #"{"items":[{"id":"UC0000000000000000000012","snippet":{"title":"Brand Channel"}}]}"#
        return (Data(body.utf8), try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
    }
    let channel = try await client.authorizedChannel(accessToken: "brand-token")
    #expect(channel?.id == "UC0000000000000000000012")
    #expect(channel?.name == "Brand Channel")
}

@Test func subscriptionsRejectAPageFromADifferentChannel() async throws {
    let client = YouTubeSubscriptionsClient { request in
        let url = try #require(request.url)
        let body = #"{"items":[{"snippet":{"channelId":"UC0000000000000000000012","title":"Private Subscription","resourceId":{"channelId":"UC0000000000000000000001"}}}]}"#
        return (Data(body.utf8), try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
    }
    await #expect(throws: CatalogError.invalidResponse) {
        try await client.subscriptions(accessToken: "test-token", channelID: "UC0000000000000000000011")
    }
}

@Test(arguments: [
    #"{"error":{"details":[{"reason":"SERVICE_DISABLED","domain":"googleapis.com"}]}}"#,
    #"{"error":{"errors":[{"reason":"accessNotConfigured","domain":"usageLimits"}]}}"#,
])
func authorizationReportsADisabledYouTubeAPI(body: String) async throws {
    let client = YouTubeSubscriptionsClient { request in
        let url = try #require(request.url)
        return (Data(body.utf8), try #require(HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil)))
    }
    await #expect(throws: CatalogError.serviceDisabled) {
        try await client.authorizedChannel(accessToken: "test-token")
    }
}

@Test func subscriptionsKeepOtherPermissionFailuresDistinct() async throws {
    let client = YouTubeSubscriptionsClient { request in
        let url = try #require(request.url)
        let body = #"{"error":{"errors":[{"reason":"subscriptionForbidden"}]}}"#
        return (Data(body.utf8), try #require(HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil)))
    }
    await #expect(throws: CatalogError.httpStatus(403)) {
        try await client.subscriptions(accessToken: "test-token", channelID: "UC0000000000000000000011")
    }
}
