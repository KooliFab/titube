import Foundation
import Testing
import WebKit
@testable import Playback

@Test func fallbackWatchURLUsesYouTubeWithoutPassingInvalidIDs() throws {
    let url = try #require(WebPlayerConfiguration.watchURL(videoID: "M7lc1UVf-VE", startAt: 42.9, autoplay: true))
    let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
    #expect(components.host == "m.youtube.com")
    #expect(components.path == "/watch")
    #expect(components.queryItems == [
        URLQueryItem(name: "v", value: "M7lc1UVf-VE"),
        URLQueryItem(name: "t", value: "42"),
        URLQueryItem(name: "autoplay", value: "1")
    ])
    #expect(WebPlayerConfiguration.watchURL(videoID: "&unsafe=yes", startAt: 0, autoplay: false) == nil)
}

@Test func fallbackRecognizesGooglesUnusualTrafficPage() throws {
    let blocked = try #require(URL(string: "https://www.google.com/sorry/index?continue=https://m.youtube.com/watch%3Fv%3Dx"))
    #expect(WebPlayerConfiguration.isTrafficBlockPage(blocked))
    #expect(WebPlayerConfiguration.isTrafficBlockPage(try #require(URL(string: "https://www.google.fr/sorry/index"))))
    #expect(!WebPlayerConfiguration.isTrafficBlockPage(try #require(URL(string: "https://m.youtube.com/watch?v=x"))))
    #expect(!WebPlayerConfiguration.isTrafficBlockPage(try #require(URL(string: "https://www.google.com/search?q=sorry"))))
    #expect(!WebPlayerConfiguration.isTrafficBlockPage(try #require(URL(string: "https://google.evil.example/sorry"))))
}

@Test func fallbackNetworkRulesAreValidJSON() throws {
    let data = Data(WebPlayerConfiguration.networkRules.utf8)
    let rules = try #require(JSONSerialization.jsonObject(with: data) as? [[String: [String: String]]])
    #expect(rules.count == 5)
    #expect(rules.allSatisfy { $0["action"]?["type"] == "block" })
}

@MainActor
@Test func webKitCompilesFallbackNetworkRules() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = WKContentRuleListStore(url: directory)
    let ruleList = try await store?.compileContentRuleList(
        forIdentifier: "TiTubeTestRules",
        encodedContentRuleList: WebPlayerConfiguration.networkRules
    )
    #expect(ruleList?.identifier == "TiTubeTestRules")
}
