package org.titube.ytdata

import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.serialization.Serializable
import okhttp3.Call
import okhttp3.Callback
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import java.io.IOException
import java.net.URI
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resumeWithException

sealed class CatalogError(message: String) : Exception(message) {
    class HttpStatus(val code: Int) : CatalogError("YouTube returned an HTTP error ($code).")
    data object ServiceDisabled : CatalogError("YouTube Data API v3 is disabled for this Google Cloud project.")
    data object InvalidResponse : CatalogError("YouTube returned an unreadable response.")
    data object InvalidFeed : CatalogError("The YouTube subscription feed could not be read.")
}

data class TransportResponse(
    val statusCode: Int,
    val body: ByteArray,
)

fun interface CatalogTransport {
    suspend fun execute(request: Request): TransportResponse
}

/**
 * Enforces HTTPS on all public internet catalog requests.
 */
class HttpsOnlyInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val req = chain.request()
        if (!req.url.isHttps) {
            throw IOException("Refused non-HTTPS request to ${req.url.host}")
        }
        return chain.proceed(req)
    }
}

object DefaultCatalogHttp {
    fun createClient(enforceHttps: Boolean = true): OkHttpClient =
        OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .writeTimeout(15, TimeUnit.SECONDS)
            .apply {
                if (enforceHttps) addInterceptor(HttpsOnlyInterceptor())
            }
            .build()

    /** Requests end as soon as they are canceled, rather than once a lost connection is given up. */
    fun createTransport(client: OkHttpClient = createClient()): CatalogTransport = CatalogTransport { request ->
        suspendCancellableCoroutine { continuation ->
            val call = client.newCall(request)
            continuation.invokeOnCancellation { call.cancel() }
            call.enqueue(object : Callback {
                override fun onFailure(call: Call, e: IOException) = continuation.resumeWithException(e)

                override fun onResponse(call: Call, response: Response) = continuation.resumeWith(
                    runCatching {
                        response.use {
                            TransportResponse(statusCode = it.code, body = it.body?.bytes() ?: ByteArray(0))
                        }
                    }
                )
            })
        }
    }
}

suspend fun catalogResponse(request: Request, transport: CatalogTransport): ByteArray {
    val response = transport.execute(request)
    if (response.statusCode == 403) {
        val raw = response.body.decodeToString()
        val parsed = runCatching { JsonNode.json.decodeFromString<GoogleApiErrorEnvelope>(raw) }.getOrNull()
        if (parsed?.isServiceDisabled == true) {
            throw CatalogError.ServiceDisabled
        }
    }
    if (response.statusCode !in 200..299) {
        throw CatalogError.HttpStatus(response.statusCode)
    }
    return response.body
}

@Serializable
private data class GoogleApiErrorEnvelope(
    val error: Failure? = null,
) {
    val isServiceDisabled: Boolean
        get() {
            val details = error?.details?.mapNotNull { it.reason }.orEmpty()
            if (details.isNotEmpty()) {
                return "SERVICE_DISABLED" in details || "API_DISABLED" in details
            }
            return error?.errors?.any { it.reason == "accessNotConfigured" } == true
        }

    @Serializable
    data class Failure(
        val details: List<Reason>? = null,
        val errors: List<Reason>? = null,
    )

    @Serializable
    data class Reason(val reason: String? = null)
}

internal fun catalogImageUrl(raw: String?): String? {
    if (raw.isNullOrBlank()) return null
    val absolute = if (raw.startsWith("//")) "https:$raw" else raw
    val uri = runCatching { URI(absolute) }.getOrNull() ?: return null
    val scheme = uri.scheme?.lowercase() ?: return null
    if (scheme != "http" && scheme != "https") return null
    if (uri.host.isNullOrEmpty()) return null
    return absolute
}
