package org.titube.playback

import kotlinx.coroutines.test.runTest
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import org.titube.core.SponsorBlockCategory

class SponsorBlockClientTests {
    private lateinit var server: MockWebServer

    @Before
    fun setup() {
        server = MockWebServer()
        server.start()
    }

    @After
    fun tearDown() {
        server.shutdown()
    }

    @Test
    fun parsesAndMergesOverlappingSkipSegments() = runTest {
        server.enqueue(
            MockResponse().setResponseCode(200).setBody(
                """
                [
                  {
                    "videoID": "dQw4w9WgXcQ",
                    "segments": [
                      {"category": "sponsor", "actionType": "skip", "segment": [10.0, 25.0]},
                      {"category": "selfpromo", "actionType": "skip", "segment": [20.0, 35.0]},
                      {"category": "intro", "actionType": "mute", "segment": [0.0, 5.0]},
                      {"category": "outro", "actionType": "skip", "segment": [120.0, 140.0]}
                    ]
                  }
                ]
                """.trimIndent()
            )
        )
        val client = SponsorBlockClient(
            baseUrl = server.url("").toString().trimEnd('/'),
            client = OkHttpClient(),
        )
        val segments = client.detailedSegments("dQw4w9WgXcQ")
        assertEquals(2, segments.size)
        assertEquals(10.0, segments[0].startSeconds, 0.01)
        assertEquals(35.0, segments[0].endSeconds, 0.01)
        assertEquals(SponsorBlockCategory.SPONSOR, segments[0].category)
        assertEquals(120.0, segments[1].startSeconds, 0.01)
        assertEquals(140.0, segments[1].endSeconds, 0.01)
    }

    @Test
    fun returnsEmptyListOn404() = runTest {
        server.enqueue(MockResponse().setResponseCode(404))
        val client = SponsorBlockClient(
            baseUrl = server.url("").toString().trimEnd('/'),
            client = OkHttpClient(),
        )
        val segments = client.detailedSegments("dQw4w9WgXcQ")
        assertEquals(0, segments.size)
    }
}
