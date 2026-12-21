package org.titube.core

import java.net.URI
import java.net.URLDecoder
import java.util.Locale
import kotlin.math.max

object YouTubeID {
    fun isValidVideo(value: String): Boolean =
        value.length == 11 && value.all(::isTokenChar)

    fun isValidChannel(value: String): Boolean =
        value.length == 24 && value.startsWith("UC") && value.all(::isTokenChar)

    fun defaultThumbnailUrl(videoId: String): String? =
        if (isValidVideo(videoId)) "https://i.ytimg.com/vi/$videoId/hqdefault.jpg" else null

    private fun isTokenChar(ch: Char): Boolean =
        ch in 'A'..'Z' || ch in 'a'..'z' || ch in '0'..'9' || ch == '-' || ch == '_'
}

data class SharedVideoLink(
    val videoId: String,
    val startSeconds: Double? = null,
) {
    companion object {
        private val YOUTUBE_HOSTS = setOf("youtube.com", "www.youtube.com", "m.youtube.com")
        private val GOOGLE_AUTH_REGEX = Regex(
            "^(?:(?:accounts|consent|myaccount|gds|ogs|www|id|families|challenges|policies|support|apis)\\.)?google\\.(?:com|[a-z]{2,3}(?:\\.[a-z]{2})?)$"
        )
        private val URL_EXTRACT_REGEX = Regex("(?:https?|titube)://\\S+", RegexOption.IGNORE_CASE)
        private val PURE_DIGITS_REGEX = Regex("^([0-9]{1,9})$")
        private val HMS_REGEX = Regex("^(?:([0-9]{1,6})h)?(?:([0-9]{1,6})m)?(?:([0-9]{1,6})s)?$")

        fun isYouTubeBrowserHost(host: String): Boolean = host.lowercase() in YOUTUBE_HOSTS

        fun allowsBrowsing(url: String): Boolean {
            val uri = runCatching { URI(url) }.getOrNull() ?: return false
            if (!uri.scheme.equals("https", ignoreCase = true)) return false
            if (uri.userInfo != null) return false
            if (uri.port != -1 && uri.port != 443) return false
            val host = uri.host?.lowercase() ?: return false
            return isYouTubeBrowserHost(host) ||
                isGoogleAuthHost(host) ||
                host in setOf("youtu.be", "accounts.youtube.com", "consent.youtube.com")
        }

        private fun isGoogleAuthHost(host: String): Boolean =
            host == "accounts.googleusercontent.com" || GOOGLE_AUTH_REGEX.matches(host)

        fun fromYouTubeBrowser(url: String): SharedVideoLink? {
            val uri = runCatching { URI(url) }.getOrNull() ?: return null
            if (!uri.scheme.equals("https", ignoreCase = true)) return null
            if (uri.userInfo != null || uri.port != -1) return null
            val host = uri.host?.lowercase() ?: return null
            if (host == "youtu.be") return parseUrl(url)
            if (!isYouTubeBrowserHost(host)) return null
            val segments = uri.path.orEmpty().split('/').filter { it.isNotEmpty() }
            val isVideoPath = segments == listOf("watch") ||
                (segments.size == 2 && (segments[0] == "shorts" || segments[0] == "live"))
            return if (isVideoPath) parseUrl(url) else null
        }

        fun parseUrl(rawUrl: String): SharedVideoLink? {
            val uri = runCatching { URI(rawUrl.trim()) }.getOrNull() ?: return null
            val scheme = uri.scheme?.lowercase() ?: return null
            val host = uri.host?.lowercase() ?: return null
            if (uri.userInfo != null || uri.port != -1) return null

            val segments = uri.path.orEmpty().split('/').filter { it.isNotEmpty() }
            val query = parseQuery(uri.rawQuery)

            val id: String? = when (scheme) {
                "titube" -> if (host == "watch" && segments.isEmpty()) query["v"] else null
                "http", "https" -> when (host) {
                    "youtu.be" -> if (segments.size == 1) segments[0] else null
                    "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com" -> when {
                        segments == listOf("watch") -> query["v"]
                        segments.size == 2 && segments[0] in setOf("shorts", "live", "embed") -> segments[1]
                        else -> null
                    }
                    "www.youtube-nocookie.com", "youtube-nocookie.com" ->
                        if (segments.size == 2 && segments[0] == "embed") segments[1] else null
                    else -> null
                }
                else -> null
            }

            if (id == null || !YouTubeID.isValidVideo(id)) return null

            val fragment = uri.rawFragment
            val fragmentTime = if (fragment != null && fragment.startsWith("t=")) {
                fragment.removePrefix("t=")
            } else {
                null
            }
            val rawTime = query["t"] ?: query["start"] ?: fragmentTime
            return SharedVideoLink(videoId = id, startSeconds = rawTime?.let(::parseSeconds))
        }

        fun parseSharedText(sharedText: String): SharedVideoLink? {
            val trimmed = sharedText.trim()
            if (trimmed.isEmpty()) return null
            parseUrl(trimmed)?.let { return it }
            for (match in URL_EXTRACT_REGEX.findAll(trimmed)) {
                val candidate = match.value.trimEnd('.', ',', ')', ']', ';', '!', '?')
                parseUrl(candidate)?.let { return it }
            }
            return null
        }

        fun parseSeconds(input: String): Double? {
            val trimmed = input.trim().lowercase()
            if (trimmed.isEmpty()) return null
            PURE_DIGITS_REGEX.matchEntire(trimmed)?.let {
                return it.groupValues[1].toDoubleOrNull()
            }
            val match = HMS_REGEX.matchEntire(trimmed) ?: return null
            if (match.groupValues[1].isEmpty() && match.groupValues[2].isEmpty() && match.groupValues[3].isEmpty()) {
                return null
            }
            val hours = match.groupValues[1].toDoubleOrNull() ?: 0.0
            val minutes = match.groupValues[2].toDoubleOrNull() ?: 0.0
            val seconds = match.groupValues[3].toDoubleOrNull() ?: 0.0
            return hours * 3600.0 + minutes * 60.0 + seconds
        }

        private fun parseQuery(rawQuery: String?): Map<String, String> {
            if (rawQuery.isNullOrEmpty()) return emptyMap()
            val result = LinkedHashMap<String, String>()
            for (pair in rawQuery.split('&')) {
                val eq = pair.indexOf('=')
                if (eq > 0) {
                    val key = URLDecoder.decode(pair.substring(0, eq), "UTF-8")
                    val value = URLDecoder.decode(pair.substring(eq + 1), "UTF-8")
                    result.putIfAbsent(key, value)
                }
            }
            return result
        }
    }
}

object PlaybackDurationFormat {
    fun compact(seconds: Double?): String? {
        if (seconds == null || !seconds.isFinite() || seconds < 0 || seconds >= Int.MAX_VALUE) return null
        val value = seconds.toInt()
        return if (value >= 3600) {
            String.format(Locale.US, "%d:%02d:%02d", value / 3600, (value / 60) % 60, value % 60)
        } else {
            String.format(Locale.US, "%d:%02d", value / 60, value % 60)
        }
    }

    fun clock(seconds: Double): String {
        if (!seconds.isFinite() || seconds <= 0 || seconds >= Int.MAX_VALUE) return "00:00"
        val value = seconds.toInt()
        return if (value >= 3600) {
            String.format(Locale.US, "%d:%02d:%02d", value / 3600, (value / 60) % 60, value % 60)
        } else {
            String.format(Locale.US, "%02d:%02d", value / 60, value % 60)
        }
    }

    fun remaining(position: Double, duration: Double): String {
        if (!position.isFinite() || !duration.isFinite() || duration <= 0) return "-00:00"
        val left = max(0.0, duration - max(0.0, position))
        return "-" + clock(left)
    }

    fun parseTimestamp(text: String): Double? {
        val parts = text.trim().split(':').map { it.toIntOrNull() ?: return null }
        return when (parts.size) {
            2 -> if (parts[0] >= 0 && parts[1] in 0..59) (parts[0] * 60 + parts[1]).toDouble() else null
            3 -> if (parts[0] >= 0 && parts[1] in 0..59 && parts[2] in 0..59) {
                (parts[0] * 3600 + parts[1] * 60 + parts[2]).toDouble()
            } else {
                null
            }
            else -> null
        }
    }

    fun formatBytes(bytes: Long): String {
        val safe = max(0L, bytes)
        return when {
            safe < 1024L -> "$safe B"
            safe < 1024L * 1024L -> String.format(Locale.getDefault(), "%.1f KB", safe / 1024.0)
            safe < 1024L * 1024L * 1024L -> String.format(Locale.getDefault(), "%.1f MB", safe / (1024.0 * 1024.0))
            else -> String.format(Locale.getDefault(), "%.2f GB", safe / (1024.0 * 1024.0 * 1024.0))
        }
    }
}
