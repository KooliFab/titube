import Core
import Foundation
import SwiftUI
import Testing
@testable import PlayerUI

@MainActor
@Test func commentsLoaderLoadsPaginatesSortsAndExpandsReplies() async throws {
    let stub = StubCommentsCatalog(pages: [
        "tok-top": VideoCommentsPage(
            items: [
                VideoComment(
                    id: "c1",
                    authorName: "@Alice",
                    text: "Check 1:15",
                    likeCountText: "40",
                    replyCount: 2,
                    replyCountText: "2 replies",
                    repliesToken: "tok-r1"
                )
            ],
            nextToken: "tok-top-2"
        ),
        "tok-top-2": VideoCommentsPage(
            items: [
                VideoComment(id: "c1", authorName: "@Alice", text: "Duplicate"),
                VideoComment(id: "c2", authorName: "@Bob", text: "Second page")
            ],
            nextToken: nil
        ),
        "tok-newest": VideoCommentsPage(
            items: [
                VideoComment(id: "c9", authorName: "@Charlie", text: "Brand new")
            ],
            nextToken: nil
        ),
        "tok-r1": VideoCommentsPage(
            items: [
                VideoComment(id: "r1", authorName: "@Creator", isAuthorCreator: true, text: "First reply")
            ],
            nextToken: "tok-r1-more"
        ),
        "tok-r1-more": VideoCommentsPage(
            items: [
                VideoComment(id: "r2", authorName: "@Viewer", text: "Second reply")
            ],
            nextToken: nil
        )
    ])

    let loader = VideoCommentsLoader()
    let metadata = VideoCommentsMetadata(
        countText: "1.5K",
        initialToken: "tok-top",
        sortOptions: [
            CommentSortOption(title: "Top", token: "tok-top", isSelected: true),
            CommentSortOption(title: "Newest", token: "tok-newest", isSelected: false)
        ]
    )

    loader.configure(videoID: "vid1", metadata: metadata, catalog: stub)
    try await waitUntil { !loader.isLoadingInitial }

    #expect(loader.countText == "1.5K")
    #expect(loader.comments.map(\.id) == ["c1"])
    #expect(loader.nextToken == "tok-top-2")

    // Load next page and verify deduplication
    loader.loadMore(catalog: stub)
    try await waitUntil { !loader.isLoadingMore }
    #expect(loader.comments.map(\.id) == ["c1", "c2"])
    #expect(loader.nextToken == nil)

    // Expand replies and load more replies
    let first = try #require(loader.comments.first)
    loader.toggleReplies(for: first, catalog: stub)
    try await waitUntil { loader.repliesByCommentID["c1"]?.isLoading == false }
    #expect(loader.repliesByCommentID["c1"]?.isExpanded == true)
    #expect(loader.repliesByCommentID["c1"]?.items.map(\.id) == ["r1"])
    #expect(loader.repliesByCommentID["c1"]?.nextToken == "tok-r1-more")

    loader.loadMoreReplies(for: first, catalog: stub)
    try await waitUntil { loader.repliesByCommentID["c1"]?.isLoading == false && loader.repliesByCommentID["c1"]?.items.count == 2 }
    #expect(loader.repliesByCommentID["c1"]?.items.map(\.id) == ["r1", "r2"])
    #expect(loader.repliesByCommentID["c1"]?.nextToken == nil)

    // Collapsing and re-expanding reuses cached replies without refetching
    let callsBeforeCollapse = await stub.callCount(for: "tok-r1")
    loader.toggleReplies(for: first, catalog: stub)
    #expect(loader.repliesByCommentID["c1"]?.isExpanded == false)
    loader.toggleReplies(for: first, catalog: stub)
    #expect(loader.repliesByCommentID["c1"]?.isExpanded == true)
    #expect(await stub.callCount(for: "tok-r1") == callsBeforeCollapse)

    // Switch sort order clears old replies and fetches newest comments
    loader.selectSort(metadata.sortOptions[1], catalog: stub)
    try await waitUntil { !loader.isLoadingInitial }
    #expect(loader.comments.map(\.id) == ["c9"])
    #expect(loader.repliesByCommentID.isEmpty)
}

@MainActor
@Test func commentsLoaderSkipsFetchWhenDisabledAndRecoversFromError() async throws {
    let stub = StubCommentsCatalog(pages: [:], failingTokens: ["tok-fail"])
    let loader = VideoCommentsLoader()

    loader.configure(
        videoID: "kids",
        metadata: VideoCommentsMetadata(isDisabled: true),
        catalog: stub
    )
    #expect(loader.isDisabled == true)
    #expect(loader.shouldDisplaySection == true)
    #expect(await stub.totalCalls == 0)

    loader.configure(
        videoID: "broken",
        metadata: VideoCommentsMetadata(initialToken: "tok-fail"),
        catalog: stub
    )
    try await waitUntil { !loader.isLoadingInitial }
    #expect(loader.failed == true)

    await stub.setPage(
        VideoCommentsPage(items: [VideoComment(id: "ok", authorName: "@User", text: "Recovered")]),
        for: "tok-fail"
    )
    loader.retry(catalog: stub)
    try await waitUntil { !loader.isLoadingInitial }
    #expect(loader.failed == false)
    #expect(loader.comments.map(\.id) == ["ok"])
}

@Test func commentTimestampFormatterLinksValidInRangeTimestamps() {
    let text = "Intro at 0:15, best part 2:05, invalid 1:75, too far 1:05:00."
    let attributed = CommentTimestampFormatter.attributedText(
        text,
        maxDuration: 300,
        accentColor: .teal,
        linkFont: .subheadline.weight(.semibold)
    )

    let links: [(String, TimeInterval)] = attributed.runs.compactMap { run in
        guard let url = run.link, let seconds = CommentTimestampFormatter.seekSeconds(from: url) else {
            return nil
        }
        return (String(attributed[run.range].characters), seconds)
    }

    #expect(links.count == 2)
    #expect(links[0].0 == "0:15" && links[0].1 == 15)
    #expect(links[1].0 == "2:05" && links[1].1 == 125)
    #expect(CommentTimestampFormatter.seekSeconds(from: URL(string: "https://example.com")!) == nil)
}

@MainActor
private func waitUntil(timeout: Duration = .seconds(2), _ predicate: () -> Bool) async throws {
    let deadline = ContinuousClock.now + timeout
    while !predicate() {
        if ContinuousClock.now >= deadline {
            Issue.record("Timed out waiting for condition")
            return
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}

private actor StubCommentsCatalog: VideoCatalog {
    private var pages: [String: VideoCommentsPage]
    private var failingTokens: Set<String>
    private var counts: [String: Int] = [:]

    init(pages: [String: VideoCommentsPage], failingTokens: Set<String> = []) {
        self.pages = pages
        self.failingTokens = failingTokens
    }

    var totalCalls: Int {
        counts.values.reduce(0, +)
    }

    func callCount(for token: String) -> Int {
        counts[token, default: 0]
    }

    func setPage(_ page: VideoCommentsPage, for token: String) {
        failingTokens.remove(token)
        pages[token] = page
    }

    func search(_ query: String, token: String?) async throws -> Page<SearchResult> { Page(items: []) }
    func details(videoID: String) async throws -> VideoDetails { VideoDetails(summary: VideoSummary(id: videoID)) }
    func channelVideos(channelID: String, token: String?) async throws -> Page<VideoSummary> { Page(items: []) }
    func latestUploads(channelIDs: [String]) async throws -> [VideoSummary] { [] }

    func comments(token: String) async throws -> VideoCommentsPage {
        counts[token, default: 0] += 1
        if failingTokens.contains(token) {
            throw URLError(.badServerResponse)
        }
        return pages[token] ?? VideoCommentsPage(items: [])
    }
}
