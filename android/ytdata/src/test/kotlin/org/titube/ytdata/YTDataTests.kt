package org.titube.ytdata

import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.titube.core.MusicSearchFilter
import org.titube.core.MusicSearchResult
import org.titube.core.SearchResult

class YTDataTests {

    @Test
    fun catalogParserExtractsSearchVideosChannelsAndContinuation() {
        val raw = """
        {
          "contents": {
            "twoColumnSearchResultsRenderer": {
              "primaryContents": {
                "sectionListRenderer": {
                  "contents": [
                    {
                      "itemSectionRenderer": {
                        "contents": [
                          {
                            "videoRenderer": {
                              "videoId": "dQw4w9WgXcQ",
                              "title": {"runs": [{"text": "Sample Title"}]},
                              "ownerText": {"runs": [{"text": "Sample Channel", "navigationEndpoint": {"browseEndpoint": {"browseId": "UC0000000000000000000001"}}}]},
                              "lengthText": {"simpleText": "3:33"},
                              "viewCountText": {"simpleText": "1.5M views"},
                              "publishedTimeText": {"simpleText": "2 days ago"},
                              "thumbnail": {"thumbnails": [{"url": "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg", "width": 480}]}
                            }
                          },
                          {
                            "channelRenderer": {
                              "channelId": "UC0000000000000000000002",
                              "title": {"simpleText": "Another Channel"},
                              "thumbnail": {"thumbnails": [{"url": "//yt3.ggpht.com/avatar.jpg", "width": 176}]}
                            }
                          }
                        ]
                      }
                    },
                    {
                      "continuationItemRenderer": {
                        "continuationEndpoint": {"continuationCommand": {"token": "NEXT_PAGE_TOKEN"}}
                      }
                    }
                  ]
                }
              }
            }
          }
        }
        """.trimIndent()
        val page = CatalogParser(nowEpochMs = 1_700_000_000_000L).search(JsonNode.parse(raw)!!, null)
        assertEquals(2, page.items.size)
        val v = (page.items[0] as SearchResult.Video).video
        assertEquals("dQw4w9WgXcQ", v.id)
        assertEquals("Sample Title", v.title)
        assertEquals("UC0000000000000000000001", v.channelId)
        assertEquals(213.0, v.durationSeconds!!, 0.01)
        assertEquals(1_500_000L, v.viewCount)
        assertNotNull(v.publishedAtEpochMs)

        val ch = (page.items[1] as SearchResult.Channel).channel
        assertEquals("UC0000000000000000000002", ch.id)
        assertEquals("https://yt3.ggpht.com/avatar.jpg", ch.avatarUrl)
        assertEquals("NEXT_PAGE_TOKEN", page.nextToken)
    }

    @Test
    fun commentsParserParsesModernEntityCommentsAndReplies() {
        val raw = """
        {
          "onResponseReceivedEndpoints": [
            {
              "reloadContinuationItemsCommand": {
                "continuationItems": [
                  {
                    "commentsHeaderRenderer": {
                      "countText": {"runs": [{"text": "42 Comments"}]},
                      "sortMenu": {
                        "sortFilterSubMenuRenderer": {
                          "subMenuItems": [
                            {"title": "Top", "selected": true, "serviceEndpoint": {"continuationCommand": {"token": "SORT_TOP"}}},
                            {"title": "Newest", "selected": false, "serviceEndpoint": {"continuationCommand": {"token": "SORT_NEW"}}}
                          ]
                        }
                      }
                    }
                  },
                  {
                    "commentThreadRenderer": {
                      "commentViewModel": {
                        "commentViewModel": {
                          "commentKey": "KEY_1",
                          "commentId": "C_1",
                          "toolbarStateKey": "TB_1",
                          "pinnedText": {"simpleText": "Pinned"}
                        }
                      },
                      "replies": {
                        "commentRepliesRenderer": {
                          "contents": [
                            {"continuationItemRenderer": {"continuationEndpoint": {"continuationCommand": {"token": "REPLIES_1"}}}}
                          ],
                          "viewReplies": {"buttonRenderer": {"text": {"simpleText": "3 replies"}}}
                        }
                      }
                    }
                  }
                ]
              }
            }
          ],
          "frameworkUpdates": {
            "entityBatchUpdate": {
              "mutations": [
                {
                  "entityKey": "KEY_1",
                  "payload": {
                    "commentEntityPayload": {
                      "properties": {"commentId": "C_1", "content": {"content": "Great video at 1:20!"}, "publishedTime": "1 day ago"},
                      "author": {"displayName": "@creator", "channelId": "UC0000000000000000000001", "isCreator": true, "isVerified": true},
                      "toolbar": {"likeCountNotliked": "120", "replyCount": "3"}
                    }
                  }
                },
                {
                  "entityKey": "TB_1",
                  "payload": {
                    "engagementToolbarStateEntityPayload": {"heartState": "TOOLBAR_HEART_STATE_HEARTED"}
                  }
                }
              ]
            }
          }
        }
        """.trimIndent()
        val page = CommentsParser().parse(JsonNode.parse(raw)!!)
        assertEquals("42 Comments", page.countText)
        assertEquals(2, page.sortOptions.size)
        assertEquals(1, page.items.size)
        val c = page.items.first()
        assertEquals("C_1", c.id)
        assertEquals("@creator", c.authorName)
        assertTrue(c.isAuthorCreator)
        assertTrue(c.isAuthorVerified)
        assertTrue(c.isPinned)
        assertTrue(c.isHeartedByCreator)
        assertEquals("120", c.likeCountText)
        assertEquals(3, c.replyCount)
        assertEquals("REPLIES_1", c.repliesToken)
    }

    @Test
    fun uploadFeedCacheParsesAtomXmlAndCaches() = runTest {
        var calls = 0
        val xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns:yt="http://www.youtube.com/xml/schemas/2015"
              xmlns:media="http://search.yahoo.com/mrss/"
              xmlns="http://www.w3.org/2005/Atom">
          <author><name>Lofi Studio</name></author>
          <entry>
            <yt:videoId>M7lc1UVf-VE</yt:videoId>
            <yt:channelId>UC0000000000000000000001</yt:channelId>
            <title>Chill Beats</title>
            <published>2026-01-10T12:00:00+00:00</published>
            <media:group>
              <media:thumbnail url="https://i.ytimg.com/vi/M7lc1UVf-VE/hqdefault.jpg" />
              <media:community><media:statistics views="4200" /></media:community>
            </media:group>
          </entry>
        </feed>
        """.trimIndent()
        val transport = CatalogTransport {
            calls++
            TransportResponse(200, xml.toByteArray())
        }
        val cache = UploadFeedCache(transport, nowEpochMs = { 1_000_000L })
        val first = cache.latest(listOf("UC0000000000000000000001"))
        val second = cache.latest(listOf("UC0000000000000000000001"))
        assertEquals(1, calls)
        assertEquals(1, first.size)
        assertEquals(first, second)
        assertEquals("Chill Beats", first[0].title)
        assertEquals("Lofi Studio", first[0].channelName)
        assertEquals(4200L, first[0].viewCount)
    }

    @Test
    fun musicCatalogParserHandlesSearchAndIsoDuration() {
        val raw = """
        {
          "contents": {
            "musicResponsiveListItemRenderer": {
              "playlistItemData": {"videoId": "dQw4w9WgXcQ"},
              "flexColumns": [
                {"musicResponsiveListItemFlexColumnRenderer": {"text": {"runs": [{"text": "Synthwave Drive"}]}}},
                {"musicResponsiveListItemFlexColumnRenderer": {"text": {"runs": [
                  {"text": "Song"},
                  {"text": " • "},
                  {"text": "Neon Artist", "navigationEndpoint": {"browseEndpoint": {"browseId": "UC0000000000000000000009"}}},
                  {"text": " • 3:45"}
                ]}}}
              ]
            }
          }
        }
        """.trimIndent()
        val page = MusicCatalogParser.parseSearch(JsonNode.parse(raw)!!, MusicSearchFilter.SONGS)
        assertEquals(1, page.items.size)
        val track = (page.items[0] as MusicSearchResult.Track).track
        assertEquals("dQw4w9WgXcQ", track.id)
        assertEquals("Synthwave Drive", track.title)
        assertEquals("Neon Artist", track.artist)
        assertEquals(225.0, track.durationSeconds!!, 0.01)

        assertEquals(3723.0, YouTubeMusicLibraryClient.parseIso8601Seconds("PT1H2M3S")!!, 0.01)
        assertFalse(YouTubeMusicLibraryClient.parseIso8601Seconds("INVALID") != null)
    }
}
