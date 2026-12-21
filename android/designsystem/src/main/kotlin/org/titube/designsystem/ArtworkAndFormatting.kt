package org.titube.designsystem

import android.content.Context
import android.text.format.DateUtils
import coil3.ImageLoader
import coil3.SingletonImageLoader
import coil3.disk.DiskCache
import coil3.memory.MemoryCache
import coil3.request.crossfade
import okio.Path.Companion.toOkioPath
import org.titube.core.PlaybackDurationFormat
import org.titube.core.VideoSummary
import java.io.File
import java.text.NumberFormat
import java.util.Locale

object ArtworkCacheManager {
    private const val CACHE_DIR_NAME = "titube_artwork_cache"
    private const val MAX_DISK_BYTES = 128L * 1024L * 1024L

    fun install(context: Context) {
        val appContext = context.applicationContext
        SingletonImageLoader.setSafe {
            ImageLoader.Builder(appContext)
                .crossfade(true)
                .memoryCache {
                    MemoryCache.Builder()
                        .maxSizePercent(appContext, 0.20)
                        .build()
                }
                .diskCache {
                    DiskCache.Builder()
                        .directory(cacheDir(appContext).toOkioPath())
                        .maxSizeBytes(MAX_DISK_BYTES)
                        .build()
                }
                .build()
        }
    }

    fun diskUsageBytes(context: Context): Long {
        val dir = cacheDir(context.applicationContext)
        if (!dir.exists()) return 0L
        return dir.walkTopDown().filter { it.isFile }.sumOf { it.length() }
    }

    fun clearAll(context: Context) {
        val appContext = context.applicationContext
        val loader = SingletonImageLoader.get(appContext)
        loader.memoryCache?.clear()
        loader.diskCache?.clear()
        cacheDir(appContext).deleteRecursively()
    }

    private fun cacheDir(context: Context): File = File(context.cacheDir, CACHE_DIR_NAME)
}

object VideoMetadataFormatter {
    fun durationText(seconds: Double?): String? = PlaybackDurationFormat.compact(seconds)

    fun viewCountText(count: Long?, locale: Locale = Locale.getDefault()): String? {
        if (count == null || count <= 0L) return null
        val isFrench = locale.language.equals("fr", ignoreCase = true)
        val formatted = when {
            count >= 1_000_000_000L -> String.format(locale, "%.1f%s", count / 1_000_000_000.0, if (isFrench) " Md" else "B")
            count >= 1_000_000L -> String.format(locale, "%.1f%s", count / 1_000_000.0, if (isFrench) " M" else "M")
            count >= 1_000L -> String.format(locale, "%.1f%s", count / 1_000.0, if (isFrench) " k" else "K")
            else -> NumberFormat.getIntegerInstance(locale).format(count)
        }
        return if (isFrench) {
            if (count < 2) "$formatted vue" else "$formatted vues"
        } else {
            if (count < 2) "$formatted view" else "$formatted views"
        }
    }

    fun relativeDateText(epochMs: Long?, nowMs: Long = System.currentTimeMillis()): String? {
        if (epochMs == null || epochMs <= 0L) return null
        return runCatching {
            DateUtils.getRelativeTimeSpanString(
                epochMs,
                nowMs,
                DateUtils.MINUTE_IN_MILLIS,
                DateUtils.FORMAT_ABBREV_RELATIVE,
            ).toString()
        }.getOrNull()
    }

    fun metadataLine(
        video: VideoSummary,
        includeChannel: Boolean = false,
        nowMs: Long = System.currentTimeMillis(),
    ): String {
        val parts = ArrayList<String>(3)
        if (includeChannel && video.channelName.isNotEmpty()) parts.add(video.channelName)
        viewCountText(video.viewCount)?.let(parts::add)
        relativeDateText(video.publishedAtEpochMs, nowMs)?.let(parts::add)
        return parts.joinToString(" · ")
    }

    fun watchFraction(positionSeconds: Double?, durationSeconds: Double?): Float? {
        if (positionSeconds == null || durationSeconds == null) return null
        if (!positionSeconds.isFinite() || !durationSeconds.isFinite()) return null
        if (durationSeconds <= 10.0 || positionSeconds <= 5.0) return null
        val ratio = (positionSeconds / durationSeconds).toFloat()
        return if (ratio >= 0.96f) 1f else ratio.coerceIn(0.02f, 1f)
    }
}
