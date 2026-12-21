import Core
import Foundation
import Testing
@testable import YTData

@Test
func detailsExtractCommentsMetadataAndSortOptions() async throws {
    let payload: [String: Any] = [
        "engagementPanels": [
            [
                "engagementPanelSectionListRenderer": [
                    "panelIdentifier": "engagement-panel-comments-section",
                    "header": [
                        "engagementPanelTitleHeaderRenderer": [
                            "title": ["runs": [["text": "Comments"]]],
                            "contextualInfo": ["runs": [["text": "2.4M"]]],
                            "menu": [
                                "sortFilterSubMenuRenderer": [
                                    "subMenuItems": [
                                        [
                                            "title": "Top",
                                            "selected": true,
                                            "serviceEndpoint": [
                                                "continuationCommand": ["token": "tok-top"]
                                            ]
                                        ],
                                        [
                                            "title": "Newest",
                                            "selected": false,
                                            "serviceEndpoint": [
                                                "continuationCommand": ["token": "tok-newest"]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ],
                    "content": [
                        "sectionListRenderer": [
                            "contents": [
                                [
                                    "itemSectionRenderer": [
                                        "contents": [
                                            [
                                                "continuationItemRenderer": [
                                                    "continuationEndpoint": [
                                                        "continuationCommand": ["token": "tok-panel-initial"]
                                                    ]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ],
        "contents": [
            "twoColumnWatchNextResults": [
                "results": [
                    "results": [
                        "contents": [
                            [
                                "itemSectionRenderer": [
                                    "sectionIdentifier": "comment-item-section",
                                    "contents": [
                                        [
                                            "continuationItemRenderer": [
                                                "continuationEndpoint": [
                                                    "continuationCommand": ["token": "tok-section-fallback"]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]

    let data = try JSONSerialization.data(withJSONObject: payload)
    let catalog = YouTubeCatalog { request in
        (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    let details = try await catalog.details(videoID: "dQw4w9WgXcQ")
    #expect(details.comments.countText == "2.4M")
    #expect(details.comments.initialToken == "tok-panel-initial")
    #expect(details.comments.isDisabled == false)
    #expect(details.comments.sortOptions.count == 2)
    #expect(details.comments.sortOptions[0] == CommentSortOption(title: "Top", token: "tok-top", isSelected: true))
    #expect(details.comments.sortOptions[1] == CommentSortOption(title: "Newest", token: "tok-newest", isSelected: false))
    #expect(details.comments.effectiveInitialToken == "tok-top")
}

@Test
func detailsDetectDisabledComments() async throws {
    let payload: [String: Any] = [
        "contents": [
            "twoColumnWatchNextResults": [
                "results": [
                    "results": [
                        "contents": [
                            [
                                "itemSectionRenderer": [
                                    "sectionIdentifier": "comment-item-section",
                                    "contents": [
                                        [
                                            "messageRenderer": [
                                                "text": ["runs": [["text": "Comments are turned off. "]]]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]

    let data = try JSONSerialization.data(withJSONObject: payload)
    let catalog = YouTubeCatalog { request in
        (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    let details = try await catalog.details(videoID: "XqZsoesa55w")
    #expect(details.comments.isDisabled == true)
    #expect(details.comments.effectiveInitialToken == nil)
}

@Test
func commentsParseModernEntityPayloadsBadgesAttachmentsAndPagination() async throws {
    let payload: [String: Any] = [
        "onResponseReceivedEndpoints": [
            [
                "reloadContinuationItemsCommand": [
                    "continuationItems": [
                        [
                            "commentThreadRenderer": [
                                "commentViewModel": [
                                    "commentViewModel": [
                                        "commentId": "c1",
                                        "commentKey": "k-c1",
                                        "commentSurfaceKey": "s-c1",
                                        "toolbarStateKey": "t-c1",
                                        "pinnedText": "Pinned by Creator"
                                    ]
                                ],
                                "replies": [
                                    "commentRepliesRenderer": [
                                        "viewReplies": [
                                            "buttonRenderer": [
                                                "text": ["runs": [["text": "12 replies"]]]
                                            ]
                                        ],
                                        "contents": [
                                            [
                                                "continuationItemRenderer": [
                                                    "continuationEndpoint": [
                                                        "continuationCommand": ["token": "tok-replies-c1"]
                                                    ]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ],
                        [
                            "commentThreadRenderer": [
                                "commentViewModel": [
                                    "commentViewModel": [
                                        "commentId": "c2",
                                        "commentKey": "k-c2",
                                        "commentSurfaceKey": "s-c2",
                                        "toolbarStateKey": "t-c2"
                                    ]
                                ]
                            ]
                        ],
                        [
                            "continuationItemRenderer": [
                                "continuationEndpoint": [
                                    "continuationCommand": ["token": "tok-page-2"]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ],
        "frameworkUpdates": [
            "entityBatchUpdate": [
                "mutations": [
                    [
                        "entityKey": "k-c1",
                        "payload": [
                            "commentEntityPayload": [
                                "properties": [
                                    "commentId": "c1",
                                    "content": ["content": "Great solo at 1:23!"],
                                    "publishedTime": "3 days ago"
                                ],
                                "author": [
                                    "channelId": "UC0000000000000000000001",
                                    "displayName": "@CreatorChannel",
                                    "avatarThumbnailUrl": "https://yt3.ggpht.com/avatar1.jpg",
                                    "isCreator": true,
                                    "isVerified": true
                                ],
                                "toolbar": [
                                    "likeCountNotliked": "1.2K",
                                    "replyCount": "12"
                                ]
                            ]
                        ]
                    ],
                    [
                        "entityKey": "t-c1",
                        "payload": [
                            "engagementToolbarStateEntityPayload": [
                                "heartState": "TOOLBAR_HEART_STATE_HEARTED"
                            ]
                        ]
                    ],
                    [
                        "entityKey": "k-c2",
                        "payload": [
                            "commentEntityPayload": [
                                "properties": [
                                    "commentId": "c2",
                                    "content": ["content": ""],
                                    "publishedTime": "1 hour ago"
                                ],
                                "author": [
                                    "channelId": "UC0000000000000000000002",
                                    "displayName": "@GifFan",
                                    "avatarThumbnailUrl": "https://yt3.ggpht.com/avatar2.jpg",
                                    "isCreator": false,
                                    "isVerified": false
                                ],
                                "toolbar": [
                                    "likeCountNotliked": " ",
                                    "replyCount": ""
                                ]
                            ]
                        ]
                    ],
                    [
                        "entityKey": "s-c2",
                        "payload": [
                            "commentSurfaceEntityPayload": [
                                "imageAttachmentViewModel": [
                                    "commentImageAttachmentViewModel": [
                                        "image": [
                                            "sources": [
                                                ["url": "https://i.ytimg.com/c_exp/sample.webp", "width": 498]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ],
                    [
                        "entityKey": "t-c2",
                        "payload": [
                            "engagementToolbarStateEntityPayload": [
                                "heartState": "TOOLBAR_HEART_STATE_UNHEARTED"
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]

    let data = try JSONSerialization.data(withJSONObject: payload)
    let catalog = YouTubeCatalog { request in
        #expect(request.url?.path == "/youtubei/v1/next")
        let httpBody = try #require(request.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: httpBody) as? [String: Any])
        #expect(body["continuation"] as? String == "tok-page-1")
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    let page = try await catalog.comments(token: "tok-page-1")
    #expect(page.nextToken == "tok-page-2")
    #expect(page.items.count == 2)

    let first = page.items[0]
    #expect(first.id == "c1")
    #expect(first.authorName == "@CreatorChannel")
    #expect(first.authorChannelID == "UC0000000000000000000001")
    #expect(first.authorAvatarURL?.absoluteString == "https://yt3.ggpht.com/avatar1.jpg")
    #expect(first.isAuthorCreator == true)
    #expect(first.isAuthorVerified == true)
    #expect(first.isPinned == true)
    #expect(first.isHeartedByCreator == true)
    #expect(first.publishedTimeText == "3 days ago")
    #expect(first.text == "Great solo at 1:23!")
    #expect(first.likeCountText == "1.2K")
    #expect(first.replyCount == 12)
    #expect(first.replyCountText == "12 replies")
    #expect(first.repliesToken == "tok-replies-c1")
    #expect(first.imageAttachmentURL == nil)

    let second = page.items[1]
    #expect(second.id == "c2")
    #expect(second.text.isEmpty)
    #expect(second.likeCountText == nil)
    #expect(second.isHeartedByCreator == false)
    #expect(second.imageAttachmentURL?.absoluteString == "https://i.ytimg.com/c_exp/sample.webp")
}

@Test
func repliesParseDirectCommentViewModelAndShowMoreRepliesButton() async throws {
    let payload: [String: Any] = [
        "onResponseReceivedEndpoints": [
            [
                "appendContinuationItemsAction": [
                    "continuationItems": [
                        [
                            "commentViewModel": [
                                "commentId": "c1.r1",
                                "commentKey": "k-r1",
                                "toolbarStateKey": "t-r1"
                            ]
                        ],
                        [
                            "continuationItemRenderer": [
                                "button": [
                                    "buttonRenderer": [
                                        "text": ["runs": [["text": "Show more replies"]]],
                                        "command": [
                                            "continuationCommand": ["token": "tok-more-replies"]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ],
        "frameworkUpdates": [
            "entityBatchUpdate": [
                "mutations": [
                    [
                        "entityKey": "k-r1",
                        "payload": [
                            "commentEntityPayload": [
                                "properties": [
                                    "commentId": "c1.r1",
                                    "content": ["content": "Totally agree!"],
                                    "publishedTime": "2 days ago"
                                ],
                                "author": [
                                    "channelId": "UC0000000000000000000009",
                                    "displayName": "@Responder"
                                ],
                                "toolbar": [
                                    "likeCountNotliked": "7"
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]

    let data = try JSONSerialization.data(withJSONObject: payload)
    let catalog = YouTubeCatalog { request in
        (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    let page = try await catalog.comments(token: "tok-replies-c1")
    #expect(page.items.count == 1)
    #expect(page.items[0].id == "c1.r1")
    #expect(page.items[0].authorName == "@Responder")
    #expect(page.items[0].text == "Totally agree!")
    #expect(page.items[0].likeCountText == "7")
    #expect(page.nextToken == "tok-more-replies")
}

@Test
func legacyCommentRendererAndHeaderFallbackStillParse() throws {
    let payload: [String: Any] = [
        "onResponseReceivedEndpoints": [
            [
                "reloadContinuationItemsCommand": [
                    "continuationItems": [
                        [
                            "commentsHeaderRenderer": [
                                "countText": ["runs": [["text": "42 Comments"]]],
                                "sortMenu": [
                                    "sortFilterSubMenuRenderer": [
                                        "subMenuItems": [
                                            [
                                                "title": "Top comments",
                                                "selected": true,
                                                "serviceEndpoint": ["continuationCommand": ["token": "legacy-top"]]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ],
                        [
                            "commentThreadRenderer": [
                                "comment": [
                                    "commentRenderer": [
                                        "commentId": "legacy-1",
                                        "authorText": ["simpleText": "LegacyUser"],
                                        "authorEndpoint": ["browseEndpoint": ["browseId": "UC1111111111111111111111"]],
                                        "authorThumbnail": [
                                            "thumbnails": [
                                                ["url": "https://yt3.ggpht.com/s48.jpg", "width": 48],
                                                ["url": "https://yt3.ggpht.com/s176.jpg", "width": 176]
                                            ]
                                        ],
                                        "authorIsChannelOwner": true,
                                        "pinnedCommentBadge": ["pinnedCommentBadgeRenderer": ["label": ["runs": [["text": "Pinned"]]]]],
                                        "contentText": ["runs": [["text": "Hello "], ["text": "world"]]],
                                        "publishedTimeText": ["runs": [["text": "1 year ago"]]],
                                        "voteCount": ["simpleText": "99"],
                                        "replyCount": 3,
                                        "actionButtons": [
                                            "commentActionButtonsRenderer": [
                                                "creatorHeart": [
                                                    "creatorHeartRenderer": ["isHearted": true]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]

    let page = CommentsParser().parse(JSONNode(payload), currentToken: "initial")
    #expect(page.countText == "42 Comments")
    #expect(page.sortOptions.map(\.token) == ["legacy-top"])
    #expect(page.items.count == 1)
    let comment = page.items[0]
    #expect(comment.id == "legacy-1")
    #expect(comment.authorName == "LegacyUser")
    #expect(comment.authorChannelID == "UC1111111111111111111111")
    #expect(comment.authorAvatarURL?.absoluteString == "https://yt3.ggpht.com/s176.jpg")
    #expect(comment.isAuthorCreator == true)
    #expect(comment.isPinned == true)
    #expect(comment.isHeartedByCreator == true)
    #expect(comment.text == "Hello world")
    #expect(comment.likeCountText == "99")
    #expect(comment.replyCount == 3)
}
