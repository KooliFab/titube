package org.titube.designsystem

import android.content.ContentProvider
import android.content.ContentResolver
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import coil3.SingletonImageLoader
import coil3.request.CachePolicy
import coil3.request.ImageRequest
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import java.io.FileNotFoundException
import java.net.URI

/**
 * Serves artwork to other devices' screens, such as a car's, which only show pictures coming from this device.
 *
 * It is open to any app, so it only hands over pictures from the hosts artwork comes from.
 */
class ArtworkProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    override fun getType(uri: Uri): String = "image/*"

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        val url = uri.lastPathSegment?.takeIf { mode == "r" && isArtwork(it) } ?: throw FileNotFoundException()
        val context = context ?: throw FileNotFoundException()
        return cached(context, url) ?: run {
            download(context, url)
            cached(context, url) ?: throw FileNotFoundException()
        }
    }

    private fun cached(context: Context, url: String): ParcelFileDescriptor? =
        SingletonImageLoader.get(context).diskCache?.openSnapshot(url)?.use {
            ParcelFileDescriptor.open(it.data.toFile(), ParcelFileDescriptor.MODE_READ_ONLY)
        }

    /** The picture is wanted as a file, so it is decoded as small as can be and not kept in memory. */
    private fun download(context: Context, url: String) = runBlocking {
        val request = ImageRequest.Builder(context)
            .data(url)
            .diskCacheKey(url)
            .memoryCachePolicy(CachePolicy.DISABLED)
            .size(1)
            .build()
        withTimeoutOrNull(TIMEOUT_MS) { SingletonImageLoader.get(context).execute(request) }
    }

    override fun query(uri: Uri, columns: Array<String>?, where: String?, args: Array<String>?, order: String?): Cursor? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun update(uri: Uri, values: ContentValues?, where: String?, args: Array<String>?): Int = 0
    override fun delete(uri: Uri, where: String?, args: Array<String>?): Int = 0

    companion object {
        private const val TIMEOUT_MS = 10_000L
        private val HOSTS = listOf("ytimg.com", "googleusercontent.com", "ggpht.com")

        /** The address of the picture on this device, or `null` when it does not come from an artwork host. */
        fun contentUri(context: Context, url: String): Uri? {
            if (!isArtwork(url)) return null
            return Uri.Builder()
                .scheme(ContentResolver.SCHEME_CONTENT)
                .authority("${context.packageName}.artwork")
                .appendPath(url)
                .build()
        }

        internal fun isArtwork(url: String): Boolean {
            val uri = runCatching { URI(url) }.getOrNull() ?: return false
            val host = uri.host?.lowercase() ?: return false
            return uri.scheme == "https" && uri.userInfo == null && uri.port == -1 &&
                HOSTS.any { host == it || host.endsWith(".$it") }
        }
    }
}
