package org.titube.core

import kotlinx.serialization.Serializable
import java.net.URI

@Serializable
data class RemoteTVDevice(
    val id: String,
    val name: String,
    val host: String,
    val port: Int = DEFAULT_PORT,
    val isManual: Boolean = false,
) {
    val addressDisplay: String get() = "$host:$port"

    val baseUrl: String get() = "http://$host:$port"

    companion object {
        const val DEFAULT_PORT: Int = 8765
        const val SERVICE_TYPE: String = "_titube._tcp."

        fun parseManualAddress(raw: String, defaultPort: Int = DEFAULT_PORT): RemoteTVDevice? {
            val trimmed = raw.trim()
            if (trimmed.isEmpty()) return null
            val candidate = if (trimmed.contains("://")) trimmed else "http://$trimmed"
            val uri = runCatching { URI(candidate) }.getOrNull() ?: return null
            if (!uri.scheme.equals("http", ignoreCase = true)) return null
            if (uri.userInfo != null || uri.query != null || uri.fragment != null) return null
            val path = uri.path.orEmpty()
            if (path.isNotEmpty() && path != "/") return null
            val host = uri.host?.takeIf { it.isNotEmpty() } ?: return null
            val port = if (uri.port == -1) defaultPort else uri.port
            if (port !in 1..65535) return null
            return RemoteTVDevice(
                id = "manual:${host.lowercase()}:$port",
                name = "TiTube TV ($host)",
                host = host,
                port = port,
                isManual = true,
            )
        }

        /**
         * Returns true when [host] targets a local/LAN host (RFC 1918 IPv4, link-local,
         * loopback, mDNS `.local`, or single-label hostname), preventing accidental cleartext
         * HTTP traffic toward public internet hosts.
         */
        fun isAllowedLanHost(host: String): Boolean {
            val h = host.trim().lowercase().removePrefix("[").removeSuffix("]")
            if (h.isEmpty()) return false
            if (h == "localhost" || h == "127.0.0.1" || h == "::1") return true
            if (h.endsWith(".local") || h.endsWith(".lan") || h.endsWith(".home") || h.endsWith(".test")) return true
            if (!h.contains('.')) return true // single-label LAN hostname
            val parts = h.split('.').mapNotNull { it.toIntOrNull() }
            if (parts.size == 4 && parts.all { it in 0..255 }) {
                val a = parts[0]
                val b = parts[1]
                return a == 10 ||
                    (a == 172 && b in 16..31) ||
                    (a == 192 && b == 168) ||
                    (a == 169 && b == 254) ||
                    a == 127
            }
            return h.startsWith("fe80:") || h.startsWith("fc") || h.startsWith("fd")
        }
    }
}

@Serializable
data class RemoteQueueItem(
    val videoID: String,
    val title: String = "",
)

@Serializable
data class RemoteTVStatus(
    val deviceName: String = "TiTube TV",
    val state: String = "idle",
    val videoID: String? = null,
    val title: String = "",
    val position: Double = 0.0,
    val duration: Double = 0.0,
    val volume: Double = 1.0,
    val muted: Boolean = false,
    val speed: Double = 1.0,
    val isPlaying: Boolean = false,
    val isPaused: Boolean = false,
    val isBuffering: Boolean = false,
    val sponsorBlockEnabled: Boolean = true,
    val sponsorSegmentsCount: Int = 0,
    val error: String? = null,
    val queue: List<RemoteQueueItem>? = null,
    val playbackID: Int? = null,
    val enqueued: Boolean? = null,
) {
    val isActive: Boolean
        get() = state == "playing" || state == "paused" || state == "loading"
}
