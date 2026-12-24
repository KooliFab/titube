package org.titube.playback

import android.content.Context
import android.util.AtomicFile
import android.util.Log
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.titube.core.MusicTrack
import org.titube.core.RepeatMode
import java.io.File

/** The music queue as it was last played, kept so it can be brought back at the next launch. */
@Serializable
data class SavedMusicQueue(
    val tracks: List<MusicTrack>,
    val originalTracks: List<MusicTrack>,
    val index: Int,
    val isShuffled: Boolean = false,
    val repeatMode: RepeatMode = RepeatMode.OFF,
    val isDownloaded: Boolean = false,
)

/**
 * Remembers the music queue, and the position within its current track, across launches.
 * Writes happen one after the other on [scope], away from the main thread: a queue can hold thousands of tracks.
 */
class MusicQueueStore(
    context: Context,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO.limitedParallelism(1)),
) {
    private val file = AtomicFile(File(context.applicationContext.filesDir, "music_queue.json"))
    private val position = context.applicationContext.getSharedPreferences("titube_music_position", Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true }
    private var saved: SavedMusicQueue? = null

    fun load(): SavedMusicQueue? = runCatching {
        json.decodeFromString<SavedMusicQueue>(file.readFully().decodeToString())
    }.getOrNull()?.takeIf { it.index in it.tracks.indices }?.also { saved = it }

    fun save(queue: SavedMusicQueue) {
        if (queue == saved) return
        saved = queue
        scope.launch {
            // Losing the queue only costs the resume; playback goes on.
            runCatching {
                val bytes = json.encodeToString(queue).encodeToByteArray()
                val output = file.startWrite()
                try {
                    output.write(bytes)
                    file.finishWrite(output)
                } catch (e: Exception) {
                    file.failWrite(output)
                    throw e
                }
            }.onFailure { Log.w("TiTubePlayer", "Could not save the music queue", it) }
        }
    }

    /** The position is only good for the track it was saved with. */
    fun position(trackId: String): Double =
        if (position.getString(KEY_TRACK, null) == trackId) position.getFloat(KEY_SECONDS, 0f).toDouble() else 0.0

    fun savePosition(seconds: Double, trackId: String) {
        position.edit().putString(KEY_TRACK, trackId).putFloat(KEY_SECONDS, seconds.toFloat()).apply()
    }

    fun clear() {
        saved = null
        scope.launch { file.delete() }
    }

    private companion object {
        const val KEY_TRACK = "track_id"
        const val KEY_SECONDS = "seconds"
    }
}
