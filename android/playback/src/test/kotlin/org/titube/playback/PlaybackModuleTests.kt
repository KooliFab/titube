package org.titube.playback

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.runTest
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.titube.core.ResolvedAudioStream
import org.titube.core.ResolvedMediaStream
import org.titube.core.StreamResolver
import org.titube.core.VideoSummary

@OptIn(ExperimentalCoroutinesApi::class)
class PlaybackModuleTests {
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
    fun remoteTVClientConnectsAndSendsPlayAndToken() = runTest(UnconfinedTestDispatcher()) {
        server.enqueue(
            MockResponse().setResponseCode(200).setBody(
                """{"deviceName":"Living Room TV","state":"idle","isPlaying":false}"""
            )
        )
        server.enqueue(
            MockResponse().setResponseCode(200).setBody(
                """{"deviceName":"Living Room TV","state":"playing","videoID":"dQw4w9WgXcQ","title":"Demo","isPlaying":true,"position":12.0,"duration":180.0}"""
            )
        )

        val client = RemoteTVClient(context = null, httpClient = OkHttpClient(), scope = backgroundScope)
        client.setAuthToken("secret-lan-token")
        val connected = client.setManualAddress("127.0.0.1:${server.port}")
        assertTrue(connected)
        assertEquals("Living Room TV", client.state.value.selectedDevice?.name)
        assertTrue(client.state.value.isReachable)

        val played = client.play(VideoSummary("dQw4w9WgXcQ", title = "Demo"), startSeconds = 12.0)
        assertTrue(played)
        assertTrue(client.state.value.hasActiveSession)

        val firstReq = server.takeRequest()
        assertEquals("/status", firstReq.path)
        assertEquals("secret-lan-token", firstReq.getHeader("X-TiTube-Token"))

        val secondReq = server.takeRequest()
        assertEquals("/play", secondReq.path)
        assertEquals("secret-lan-token", secondReq.getHeader("X-TiTube-Token"))
        assertTrue(secondReq.body.readUtf8().contains("dQw4w9WgXcQ"))
    }

    @Test
    fun streamPrefetcherWarmsAndServesCachedStreams() = runTest(UnconfinedTestDispatcher()) {
        var resolveCount = 0
        val resolver = object : StreamResolver {
            override suspend fun resolve(videoId: String, maxHeight: Int): ResolvedMediaStream {
                resolveCount++
                return ResolvedMediaStream(videoId = videoId, videoUrl = "https://example.test/$videoId.mp4")
            }

            override suspend fun resolveAudioOnly(videoId: String): ResolvedAudioStream =
                ResolvedAudioStream(id = "a", url = "https://example.test/$videoId.m4a", title = "Audio")
        }

        val prefetcher = StreamPrefetcher(resolver, backgroundScope)
        prefetcher.warm(listOf("aaaaaaaaaaa", "bbbbbbbbbbb"), maxHeight = 1080)
        val cached = prefetcher.take("aaaaaaaaaaa", maxHeight = 1080)
        assertEquals("https://example.test/aaaaaaaaaaa.mp4", cached?.videoUrl)
        assertEquals(2, resolveCount)
    }
}
