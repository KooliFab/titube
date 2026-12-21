import Foundation

public struct CommentSortOption: Identifiable, Hashable, Sendable {
    public var id: String { token }
    public let title: String
    public let token: String
    public let isSelected: Bool

    public init(title: String, token: String, isSelected: Bool = false) {
        self.title = title
        self.token = token
        self.isSelected = isSelected
    }
}

public struct VideoCommentsMetadata: Equatable, Sendable {
    public var countText: String?
    public var initialToken: String?
    public var sortOptions: [CommentSortOption]
    public var isDisabled: Bool

    public init(
        countText: String? = nil,
        initialToken: String? = nil,
        sortOptions: [CommentSortOption] = [],
        isDisabled: Bool = false
    ) {
        self.countText = countText
        self.initialToken = initialToken
        self.sortOptions = sortOptions
        self.isDisabled = isDisabled
    }

    public var effectiveInitialToken: String? {
        sortOptions.first(where: \.isSelected)?.token ?? initialToken ?? sortOptions.first?.token
    }
}

public struct VideoComment: Identifiable, Hashable, Sendable {
    public let id: String
    public let authorName: String
    public let authorChannelID: String?
    public let authorAvatarURL: URL?
    public let isAuthorCreator: Bool
    public let isAuthorVerified: Bool
    public let isPinned: Bool
    public let isHeartedByCreator: Bool
    public let publishedTimeText: String?
    public let text: String
    public let likeCountText: String?
    public let replyCount: Int
    public let replyCountText: String?
    public let repliesToken: String?
    public let imageAttachmentURL: URL?

    public init(
        id: String,
        authorName: String,
        authorChannelID: String? = nil,
        authorAvatarURL: URL? = nil,
        isAuthorCreator: Bool = false,
        isAuthorVerified: Bool = false,
        isPinned: Bool = false,
        isHeartedByCreator: Bool = false,
        publishedTimeText: String? = nil,
        text: String,
        likeCountText: String? = nil,
        replyCount: Int = 0,
        replyCountText: String? = nil,
        repliesToken: String? = nil,
        imageAttachmentURL: URL? = nil
    ) {
        self.id = id
        self.authorName = authorName
        self.authorChannelID = authorChannelID
        self.authorAvatarURL = authorAvatarURL
        self.isAuthorCreator = isAuthorCreator
        self.isAuthorVerified = isAuthorVerified
        self.isPinned = isPinned
        self.isHeartedByCreator = isHeartedByCreator
        self.publishedTimeText = publishedTimeText
        self.text = text
        self.likeCountText = likeCountText
        self.replyCount = replyCount
        self.replyCountText = replyCountText
        self.repliesToken = repliesToken
        self.imageAttachmentURL = imageAttachmentURL
    }
}

public struct VideoCommentsPage: Equatable, Sendable {
    public var items: [VideoComment]
    public var nextToken: String?
    public var countText: String?
    public var sortOptions: [CommentSortOption]

    public init(
        items: [VideoComment],
        nextToken: String? = nil,
        countText: String? = nil,
        sortOptions: [CommentSortOption] = []
    ) {
        self.items = items
        self.nextToken = nextToken
        self.countText = countText
        self.sortOptions = sortOptions
    }
}
