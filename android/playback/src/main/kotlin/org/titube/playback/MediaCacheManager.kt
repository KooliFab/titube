package org.titube.playback

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.datasource.okhttp.OkHttpDataSource
import okhttp3.OkHttpClient
import org.titube.core.VideoCacheManaging
import java.io.File

@OptIn(UnstableApi::class)
class MediaCacheManager(
    context: Context,
    httpClient: OkHttpClient = NewPipeStreamResolver.defaultHttpClient(),
    private val maxCacheBytes: Long = DEFAULT_LIMIT_BYTES,
) : VideoCacheManaging {
    private val appContext = context.applicationContext
    private val cacheDir = File(appContext.cacheDir, "titube_video_cache")
    private val lock = Any()

    @Volatile
    private var simpleCache: SimpleCache? = null
    private val dbProvider = StandaloneDatabaseProvider(appContext)
    private val okHttpFactory = OkHttpDataSource.Factory(httpClient)
        .setUserAgent("Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Mobile Safari/537.36")

    private fun getOrCreateCache(): SimpleCache = synchronized(lock) {
        simpleCache ?: SimpleCache(
            cacheDir.apply { mkdirs() },
            LeastRecentlyUsedCacheEvictor(maxCacheBytes),
            dbProvider,
        ).also { simpleCache = it }
    }

    fun dataSourceFactory(): DataSource.Factory {
        val upstream = DefaultDataSource.Factory(appContext, okHttpFactory)
        return CacheDataSource.Factory()
            .setCache(getOrCreateCache())
            .setUpstreamDataSourceFactory(upstream)
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
    }

    fun directDataSourceFactory(): DataSource.Factory =
        DefaultDataSource.Factory(appContext, okHttpFactory)

    override fun diskUsageBytes(): Long {
        if (!cacheDir.exists()) return 0L
        return cacheDir.walkTopDown().filter { it.isFile }.sumOf { it.length() }
    }

    override fun clearAll() {
        synchronized(lock) {
            runCatching { simpleCache?.release() }
            simpleCache = null
            cacheDir.deleteRecursively()
        }
    }

    fun release() {
        synchronized(lock) {
            runCatching { simpleCache?.release() }
            simpleCache = null
        }
    }

    companion object {
        const val DEFAULT_LIMIT_BYTES: Long = 512L * 1024L * 1024L
    }
}
