import Core
import Foundation
import Observation
import SwiftUI

/// Shared single-flight comments loader scoped to the player container so sheets and layout transitions preserve state.
@MainActor
@Observable
final class VideoCommentsLoader {
    struct RepliesState: Equatable {
        var items: [VideoComment] = []
        var nextToken: String?
        var isExpanded = false
        var isLoading = false
        var failed = false
    }

    private(set) var videoID: String?
    private(set) var countText: String?
    private(set) var sortOptions: [CommentSortOption] = []
    private(set) var selectedSortToken: String?
    private(set) var isDisabled = false
    private(set) var comments: [VideoComment] = []
    private(set) var nextToken: String?
    private(set) var isLoadingInitial = false
    private(set) var isLoadingMore = false
    private(set) var failed = false
    private(set) var loadMoreFailed = false
    private(set) var repliesByCommentID: [String: RepliesState] = [:]

    @ObservationIgnored private var initialTask: Task<Void, Never>?
    @ObservationIgnored private var moreTask: Task<Void, Never>?
    @ObservationIgnored private var replyTasks: [String: Task<Void, Never>] = [:]

    var selectedSortOption: CommentSortOption? {
        guard let selectedSortToken else { return sortOptions.first(where: \.isSelected) ?? sortOptions.first }
        return sortOptions.first { $0.token == selectedSortToken } ?? sortOptions.first
    }

    var hasSortOptions: Bool {
        sortOptions.count > 1
    }

    var shouldDisplaySection: Bool {
        isDisabled || !comments.isEmpty || isLoadingInitial || failed || countText != nil || selectedSortToken != nil
    }

    func configure(videoID: String, metadata: VideoCommentsMetadata, catalog: any VideoCatalog) {
        if self.videoID == videoID {
            let incomingToken = metadata.effectiveInitialToken
            if selectedSortToken == nil && !isDisabled && (metadata.isDisabled || incomingToken != nil) {
                applyMetadata(metadata, videoID: videoID, catalog: catalog)
            } else {
                if countText == nil { countText = metadata.countText }
                if sortOptions.isEmpty && !metadata.sortOptions.isEmpty { sortOptions = metadata.sortOptions }
            }
            return
        }
        applyMetadata(metadata, videoID: videoID, catalog: catalog)
    }

    func retry(catalog: any VideoCatalog) {
        guard let videoID, let token = selectedSortToken, !isDisabled else { return }
        fetchInitial(videoID: videoID, token: token, catalog: catalog)
    }

    func selectSort(_ option: CommentSortOption, catalog: any VideoCatalog) {
        guard let videoID, !isDisabled else { return }
        if selectedSortToken == option.token && !failed && (!comments.isEmpty || isLoadingInitial) {
            return
        }
        selectedSortToken = option.token
        fetchInitial(videoID: videoID, token: option.token, catalog: catalog)
    }

    func loadMore(catalog: any VideoCatalog) {
        guard let videoID, let sortToken = selectedSortToken, let token = nextToken,
              !isLoadingInitial, !isLoadingMore else { return }
        moreTask?.cancel()
        isLoadingMore = true
        loadMoreFailed = false
        moreTask = Task { [weak self] in
            do {
                let page = try await catalog.comments(token: token)
                guard !Task.isCancelled, let self,
                      self.videoID == videoID, self.selectedSortToken == sortToken else { return }
                let existing = Set(self.comments.map(\.id))
                let appended = page.items.filter { !existing.contains($0.id) }
                self.comments.append(contentsOf: appended)
                self.nextToken = page.nextToken
                self.isLoadingMore = false
                self.moreTask = nil
            } catch {
                guard !Task.isCancelled, let self,
                      self.videoID == videoID, self.selectedSortToken == sortToken else { return }
                self.isLoadingMore = false
                self.loadMoreFailed = true
                self.moreTask = nil
            }
        }
    }

    func toggleReplies(for comment: VideoComment, catalog: any VideoCatalog) {
        var state = repliesByCommentID[comment.id] ?? RepliesState()
        state.isExpanded.toggle()
        repliesByCommentID[comment.id] = state

        guard state.isExpanded, state.items.isEmpty, !state.isLoading,
              let token = comment.repliesToken else { return }
        fetchReplies(commentID: comment.id, token: token, append: false, catalog: catalog)
    }

    func retryReplies(for comment: VideoComment, catalog: any VideoCatalog) {
        let existing = repliesByCommentID[comment.id]
        let token = existing?.items.isEmpty == false ? existing?.nextToken : comment.repliesToken
        guard let token else { return }
        let append = existing?.items.isEmpty == false
        fetchReplies(commentID: comment.id, token: token, append: append, catalog: catalog)
    }

    func loadMoreReplies(for comment: VideoComment, catalog: any VideoCatalog) {
        guard let state = repliesByCommentID[comment.id],
              !state.isLoading,
              let token = state.nextToken else { return }
        fetchReplies(commentID: comment.id, token: token, append: true, catalog: catalog)
    }

    func reset() {
        cancelAllTasks()
        videoID = nil
        countText = nil
        sortOptions = []
        selectedSortToken = nil
        isDisabled = false
        comments = []
        nextToken = nil
        isLoadingInitial = false
        isLoadingMore = false
        failed = false
        loadMoreFailed = false
        repliesByCommentID = [:]
    }

    private func applyMetadata(_ metadata: VideoCommentsMetadata, videoID: String, catalog: any VideoCatalog) {
        cancelAllTasks()
        self.videoID = videoID
        countText = metadata.countText
        sortOptions = metadata.sortOptions
        isDisabled = metadata.isDisabled
        comments = []
        nextToken = nil
        isLoadingInitial = false
        isLoadingMore = false
        failed = false
        loadMoreFailed = false
        repliesByCommentID = [:]

        guard !metadata.isDisabled, let token = metadata.effectiveInitialToken else {
            selectedSortToken = nil
            return
        }
        selectedSortToken = token
        fetchInitial(videoID: videoID, token: token, catalog: catalog)
    }

    private func fetchInitial(videoID: String, token: String, catalog: any VideoCatalog) {
        cancelAllTasks()
        comments = []
        nextToken = nil
        repliesByCommentID = [:]
        isLoadingInitial = true
        isLoadingMore = false
        failed = false
        loadMoreFailed = false

        initialTask = Task { [weak self] in
            do {
                let page = try await catalog.comments(token: token)
                guard !Task.isCancelled, let self,
                      self.videoID == videoID, self.selectedSortToken == token else { return }
                self.comments = page.items
                self.nextToken = page.nextToken
                if self.countText == nil, let pageCount = page.countText {
                    self.countText = pageCount
                }
                if self.sortOptions.isEmpty, !page.sortOptions.isEmpty {
                    self.sortOptions = page.sortOptions
                }
                self.isLoadingInitial = false
                self.initialTask = nil
            } catch {
                guard !Task.isCancelled, let self,
                      self.videoID == videoID, self.selectedSortToken == token else { return }
                self.isLoadingInitial = false
                self.failed = true
                self.initialTask = nil
            }
        }
    }

    private func fetchReplies(commentID: String, token: String, append: Bool, catalog: any VideoCatalog) {
        guard let videoID, let sortToken = selectedSortToken else { return }
        replyTasks[commentID]?.cancel()
        var state = repliesByCommentID[commentID] ?? RepliesState(isExpanded: true)
        state.isExpanded = true
        state.isLoading = true
        state.failed = false
        repliesByCommentID[commentID] = state

        replyTasks[commentID] = Task { [weak self] in
            do {
                let page = try await catalog.comments(token: token)
                guard !Task.isCancelled, let self,
                      self.videoID == videoID, self.selectedSortToken == sortToken else { return }
                var current = self.repliesByCommentID[commentID] ?? RepliesState(isExpanded: true)
                if append {
                    let existing = Set(current.items.map(\.id))
                    current.items.append(contentsOf: page.items.filter { !existing.contains($0.id) })
                } else {
                    current.items = page.items
                }
                current.nextToken = page.nextToken
                current.isLoading = false
                current.failed = false
                self.repliesByCommentID[commentID] = current
                self.replyTasks[commentID] = nil
            } catch {
                guard !Task.isCancelled, let self,
                      self.videoID == videoID, self.selectedSortToken == sortToken else { return }
                var current = self.repliesByCommentID[commentID] ?? RepliesState(isExpanded: true)
                current.isLoading = false
                current.failed = true
                self.repliesByCommentID[commentID] = current
                self.replyTasks[commentID] = nil
            }
        }
    }

    private func cancelAllTasks() {
        initialTask?.cancel()
        initialTask = nil
        moreTask?.cancel()
        moreTask = nil
        for task in replyTasks.values {
            task.cancel()
        }
        replyTasks.removeAll()
    }
}

enum CommentTimestampFormatter {
    private static let scheme = "titube-seek"
    private static let pattern = #"(?<![0-9:])((?:\d{1,2}:)?\d{1,2}:\d{2})(?![0-9:])"#

    static func attributedText(
        _ text: String,
        maxDuration: TimeInterval?,
        accentColor: Color,
        linkFont: Font
    ) -> AttributedString {
        var attributed = AttributedString(text)
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return attributed
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        for match in matches {
            let matchRange = match.range(at: 1)
            let token = nsText.substring(with: matchRange)
            guard let seconds = PlaybackDurationFormat.parseTimestamp(token) else { continue }
            if let maxDuration, maxDuration.isFinite, maxDuration > 0, seconds > maxDuration {
                continue
            }
            guard let swiftRange = Range(matchRange, in: text),
                  let lower = AttributedString.Index(swiftRange.lowerBound, within: attributed),
                  let upper = AttributedString.Index(swiftRange.upperBound, within: attributed),
                  let url = URL(string: "\(scheme)://\(Int(seconds))") else {
                continue
            }
            attributed[lower..<upper].link = url
            attributed[lower..<upper].foregroundColor = accentColor
            attributed[lower..<upper].font = linkFont
        }
        return attributed
    }

    static func seekSeconds(from url: URL) -> TimeInterval? {
        guard url.scheme == scheme,
              let host = url.host(),
              let seconds = TimeInterval(host),
              seconds.isFinite, seconds >= 0 else {
            return nil
        }
        return seconds
    }
}
