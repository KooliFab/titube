package org.titube.ytdata

import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.Request
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.SocketPolicy
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

class CatalogTransportTests {
    private val server = MockWebServer().apply { start() }
    private val transport = DefaultCatalogHttp.createTransport(DefaultCatalogHttp.createClient(enforceHttps = false))
    private val request = Request.Builder().url(server.url("/")).build()

    @After
    fun tearDown() = server.shutdown()

    @Test
    fun answersCarryTheirStatusAndBody() = runBlocking {
        server.enqueue(MockResponse().setResponseCode(404).setBody("gone"))
        val response = transport.execute(request)
        assertEquals(404, response.statusCode)
        assertEquals("gone", response.body.decodeToString())
    }

    @Test
    fun aLostConnectionIsAnError() = runBlocking {
        server.enqueue(MockResponse().setSocketPolicy(SocketPolicy.DISCONNECT_AFTER_REQUEST))
        assertTrue(runCatching { transport.execute(request) }.exceptionOrNull() is IOException)
    }

    @Test
    fun aRequestEndsWhenCanceled() = runBlocking {
        server.enqueue(MockResponse().setSocketPolicy(SocketPolicy.NO_RESPONSE))
        val start = System.nanoTime()
        assertNull(withTimeoutOrNull(200) { transport.execute(request) })
        assertTrue((System.nanoTime() - start) / 1_000_000 < 5_000)
    }
}
