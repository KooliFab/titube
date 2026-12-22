package org.titube.playback

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.ServiceInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.Data
import androidx.work.ExistingWorkPolicy
import androidx.work.ForegroundInfo
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.launch
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.Request
import org.titube.core.MusicLibraryStore
import org.titube.core.MusicTrack
import kotlinx.coroutines.delay
import kotlinx.serialization.Serializable
import org.titube.core.OfflineJob
import org.titube.core.OfflineJobState
import org.titube.core.OfflineLibrary
import org.titube.core.OfflineQuality
import org.titube.core.OfflineState
import org.titube.core.OfflineVideo
import org.titube.core.PlaybackSettingsStore
import org.titube.core.VideoSummary
import org.titube.core.YouTubeID
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.nio.ByteBuffer
import java.util.concurrent.ConcurrentHashMap

class WorkManagerOfflineLibrary internal constructor(
    context: Context,
    private val workManager: WorkManager,
    private val nowMillis: () -> Long = System::currentTimeMillis,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
) : OfflineLibrary {

    constructor(context: Context) : this(context, WorkManager.getInstance(context.applicationContext))

    private val appContext = context.applicationContext
    private val rootDir = offlineRootDir(appContext).apply { mkdirs() }
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    @Serializable
    private data class Removal(val savedAt: Long, val deadline: Long, val excluded: Boolean)

    private val prefs = appContext.getSharedPreferences("music_offline", Context.MODE_PRIVATE)
    private val excluded = prefs.getStringSet("excluded", emptySet()).orEmpty().toMutableSet()
    private val removals = json.decodeFromString<Map<String, Removal>>(prefs.getString("pending", null) ?: "{}").toMutableMap()
    @Volatile var playingId: () -> String? = { null }
    private var failedRemoval = false
    private var wake: kotlinx.coroutines.Job? = null
    @Serializable
    private data class StoredRequest(val workId: String, val track: MusicTrack)

    // WorkInfo omits the original input. Keep the identity to ignore replaced work
    // and reconstruct the music transfer list after a process restart.
    private val requests = runCatching {
        json.decodeFromString<Map<String, StoredRequest>>(prefs.getString("requests", null) ?: "{}")
    }.getOrDefault(emptyMap()).toMutableMap()
    private val pendingJobs = ConcurrentHashMap<String, OfflineJob>().apply {
        for ((id, request) in requests) {
            put(id, OfflineJob(request.track.toVideoSummary(), OfflineQuality.AUDIO_ONLY,
                OfflineJobState.Queued, musicTrack = request.track))
        }
    }

    private fun persistRequests() {
        prefs.edit().putString("requests", json.encodeToString(requests.toMap())).apply()
    }

    private val _state = MutableStateFlow(OfflineState(
        savedVideos = scanSavedVideos().filterNot { it.id in removals },
        jobs = pendingJobs.values.toList(),
    ))
    override val state: StateFlow<OfflineState> = _state.asStateFlow()

    init {
        observeWorkManager()
        scope.launch { finishRemovals() }
    }

    override fun localFilePath(videoId: String): String? {
        val saved = _state.value.savedVideos.firstOrNull { it.id == videoId } ?: return null
        val folder = File(rootDir, videoId)
        val preferred = File(folder, if (saved.quality.isAudioOnly) "video.m4a" else "video.mp4")
        if (preferred.isFile) return preferred.absolutePath
        val fallback = File(folder, "video.mp4")
        return fallback.takeIf { it.isFile }?.absolutePath
    }

    @Synchronized override fun enqueue(video: VideoSummary, quality: OfflineQuality, wifiOnly: Boolean) {
        if (!YouTubeID.isValidVideo(video.id)) return
        if (video.id in removals || _state.value.savedVideos.any { it.id == video.id }) return
        enqueueInternal(video, quality, replacesExisting = false, wifiOnly = wifiOnly)
    }

    @Synchronized override fun enqueueMusic(track: MusicTrack, automatic: Boolean) {
        if (!YouTubeID.isValidVideo(track.id) || (automatic && track.id in excluded)) return
        val existing = if (track.id in removals) scanSavedVideos().firstOrNull { it.id == track.id }
            else state.value.savedVideos.firstOrNull { it.id == track.id }
        if (existing != null) {
            if (automatic || !existing.quality.isAudioOnly || (existing.musicTrack != null && track.id !in removals)) return
            val metadata = File(File(rootDir, track.id), "video.json")
            val pending = File(metadata.parentFile, "video.json.tmp")
            runCatching {
                pending.writeText(json.encodeToString(existing.copy(musicTrack = track)))
                check(pending.renameTo(metadata))
                removals.remove(track.id)
                excluded.remove(track.id)
                persist()
            }.onFailure { failedRemoval = true }
            emitState()
            return
        }
        if (pendingJobs[track.id]?.state?.canRetry == false) return
        enqueueInternal(track.toVideoSummary(), OfflineQuality.AUDIO_ONLY, false, automatic, track)
    }

    @Synchronized override fun replace(video: VideoSummary, quality: OfflineQuality) {
        if (video.id in removals) return
        if (!YouTubeID.isValidVideo(video.id)) return
        enqueueInternal(video, quality, replacesExisting = true, wifiOnly = false)
    }

    @Synchronized override fun cancel(videoId: String) {
        if (requests.remove(videoId) != null) persistRequests()
        workManager.cancelUniqueWork(workName(videoId))
        pendingJobs.remove(videoId)
        emitState()
    }

    @Synchronized override fun remove(videoId: String) {
        val saved = state.value.savedVideos.firstOrNull { it.id == videoId } ?: return
        if (saved.musicTrack != null) return removeMusic(setOf(videoId))
        cancel(videoId)
        failedRemoval = !File(rootDir, videoId).deleteRecursively()
        emitState()
    }

    private fun persist() {
        prefs.edit().putStringSet("excluded", excluded.toSet())
            .putString("pending", json.encodeToString(removals.toMap())).apply()
    }

    @Synchronized override fun removeMusic(ids: Set<String>) {
        val now = nowMillis()
        val deadline = now + 5000
        failedRemoval = false
        removals.replaceAll { _, value -> if (value.deadline > now) value.copy(deadline = deadline) else value }
        for (file in state.value.savedVideos) {
            if (file.id !in ids || file.musicTrack == null) continue
            workManager.cancelUniqueWork(workName(file.id))
            pendingJobs.remove(file.id)
            if (requests.remove(file.id) != null) persistRequests()
            removals[file.id] = Removal(file.savedAtEpochMs, deadline, file.id in excluded)
            excluded.add(file.id)
        }
        finishRemovals()
    }

    @Synchronized override fun undoMusicRemoval() {
        val now = nowMillis()
        removals.entries.removeAll { (id, item) ->
            if (item.deadline <= now) return@removeAll false
            if (!item.excluded) excluded.remove(id)
            true
        }
        finishRemovals()
    }

    @Synchronized fun finishRemovals() {
        val now = nowMillis()
        val saved = scanSavedVideos().associateBy { it.id }
        removals.entries.removeAll { (id, item) ->
            if (saved[id]?.savedAtEpochMs != item.savedAt) return@removeAll true
            if (item.deadline > now || playingId() == id) return@removeAll false
            if (!File(rootDir, id).deleteRecursively()) {
                failedRemoval = true
                if (!item.excluded) excluded.remove(id)
            }
            true
        }
        persist()
        emitState()
        wake?.cancel()
        val deadline = removals.values.map { it.deadline }.filter { it > now }.minOrNull() ?: return
        wake = scope.launch { delay(deadline - now); finishRemovals() }
    }

    private fun enqueueInternal(
        video: VideoSummary,
        quality: OfflineQuality,
        replacesExisting: Boolean,
        wifiOnly: Boolean,
        track: MusicTrack? = null,
    ) {
        val job = OfflineJob(
            video = video,
            quality = quality,
            state = OfflineJobState.Queued,
            musicTrack = track,
            replacesExisting = replacesExisting,
        )

        val input = Data.Builder()
            .putString(OfflineDownloadWorker.KEY_MUSIC, track?.let { json.encodeToString(it) })
            .putString(OfflineDownloadWorker.KEY_VIDEO_JSON, json.encodeToString(video))
            .putString(OfflineDownloadWorker.KEY_QUALITY, quality.rawValue)
            .putBoolean(OfflineDownloadWorker.KEY_REPLACES, replacesExisting)
            .build()

        val constraints = Constraints.Builder()
            .setRequiredNetworkType(if (wifiOnly) NetworkType.UNMETERED else NetworkType.CONNECTED)
            .build()

        val request = OneTimeWorkRequestBuilder<OfflineDownloadWorker>()
            .setInputData(input)
            .setConstraints(constraints)
            .addTag(WORK_TAG)
            .addTag(workName(video.id))
            .build()

        pendingJobs[video.id] = job
        if (track != null) {
            requests[video.id] = StoredRequest(request.id.toString(), track)
            persistRequests()
        } else if (requests.remove(video.id) != null) persistRequests()
        // Queueing a whole album should not rescan every media folder for each track.
        _state.value = _state.value.copy(jobs = pendingJobs.values.toList())
        workManager.enqueueUniqueWork(workName(video.id), ExistingWorkPolicy.REPLACE, request)
    }

    private fun observeWorkManager() {
        scope.launch {
            workManager.getWorkInfosByTagFlow(WORK_TAG).collect(::updateJobs)
        }
    }

    @Synchronized private fun updateJobs(infos: List<WorkInfo>) {
        var changed = false
        var completed = false
        for (info in infos) {
            val videoId = info.tags.firstOrNull { it.startsWith(WORK_PREFIX) }?.removePrefix(WORK_PREFIX)
                ?: continue
            val request = requests[videoId]
            if (request != null && request.workId != info.id.toString()) continue
            val existing = pendingJobs[videoId]
            if (request != null && info.state in setOf(WorkInfo.State.SUCCEEDED, WorkInfo.State.CANCELLED)) {
                requests.remove(videoId)
                persistRequests()
            }
            when (info.state) {
                WorkInfo.State.ENQUEUED, WorkInfo.State.BLOCKED -> {
                    if (existing != null) {
                        pendingJobs[videoId] = existing.copy(state = OfflineJobState.Queued)
                        changed = true
                    }
                }
                WorkInfo.State.RUNNING -> {
                    if (existing != null) {
                        val phase = info.progress.getString(OfflineDownloadWorker.KEY_PHASE)
                        val pct = info.progress.getInt(OfflineDownloadWorker.KEY_PERCENT, -1).takeIf { it >= 0 }
                        val nextState = if (phase == "muxing") {
                            OfflineJobState.Compressing
                        } else {
                            OfflineJobState.Downloading(pct)
                        }
                        pendingJobs[videoId] = existing.copy(state = nextState)
                        changed = true
                    }
                }
                WorkInfo.State.SUCCEEDED -> {
                    val newResult = pendingJobs.remove(videoId) != null
                    if (newResult || state.value.savedVideos.none { it.id == videoId } && videoId !in removals) {
                        completed = true
                    }
                }
                WorkInfo.State.FAILED -> {
                    val err = info.outputData.getString(OfflineDownloadWorker.KEY_ERROR) ?: "Download failed"
                    if (existing != null) {
                        pendingJobs[videoId] = existing.copy(state = OfflineJobState.Failed(err))
                        changed = true
                    }
                }
                WorkInfo.State.CANCELLED -> {
                    if (pendingJobs.remove(videoId) != null) changed = true
                }
            }
        }
        if (completed) emitState()
        else if (changed) _state.value = _state.value.copy(jobs = pendingJobs.values.toList())
    }

    @Synchronized private fun emitState() {
        val saved = scanSavedVideos().filterNot { it.id in removals }
        if (excluded.removeAll(saved.filter { it.musicTrack != null }.map { it.id }.toSet())) persist()
        _state.value = OfflineState(
            savedVideos = saved,
            canUndoRemoval = removals.values.any { it.deadline > nowMillis() },
            removalFailed = failedRemoval,
            jobs = pendingJobs.values.toList(),
        )
    }

    private fun scanSavedVideos(): List<OfflineVideo> {
        val dirs = rootDir.listFiles()?.filter { it.isDirectory && YouTubeID.isValidVideo(it.name) }.orEmpty()
        return dirs.mapNotNull { folder ->
            val metaFile = File(folder, "video.json")
            if (!metaFile.isFile) return@mapNotNull null
            val saved = runCatching {
                val raw = metaFile.readText()
                val decoded = json.decodeFromString<OfflineVideo>(raw)
                // A timestamp defaulted at decode time would change at every scan.
                if ("\"savedAtEpochMs\"" in raw) decoded else decoded.copy(savedAtEpochMs = metaFile.lastModified())
            }.getOrNull() ?: return@mapNotNull null
            if (saved.id != folder.name) return@mapNotNull null
            val mediaFile = File(folder, if (saved.quality.isAudioOnly) "video.m4a" else "video.mp4")
            val fallback = File(folder, "video.mp4")
            if (!mediaFile.isFile && !fallback.isFile) return@mapNotNull null
            saved
        }.sortedByDescending { it.savedAtEpochMs }
    }

    companion object {
        const val WORK_TAG = "titube_offline_download"
        private const val WORK_PREFIX = "titube_dl_"
        fun workName(videoId: String): String = "$WORK_PREFIX$videoId"
        fun offlineRootDir(context: Context): File = File(context.applicationContext.filesDir, "offline_media")
    }
}

class OfflineDownloadWorker(
    appContext: Context,
    params: WorkerParameters,
) : CoroutineWorker(appContext, params) {

    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    override suspend fun doWork(): Result {
        val rawVideo = inputData.getString(KEY_VIDEO_JSON) ?: return failure("Missing video metadata")
        val video = runCatching { json.decodeFromString<VideoSummary>(rawVideo) }.getOrNull()
            ?: return failure("Invalid video metadata")
        val quality = OfflineQuality.fromRaw(inputData.getString(KEY_QUALITY))

        runCatching { setForeground(createForegroundInfo(video.title.ifEmpty { video.id }, 0)) }

        val httpClient = NewPipeStreamResolver.defaultHttpClient()
        val resolver = NewPipeStreamResolver(httpClient)
        val rootDir = WorkManagerOfflineLibrary.offlineRootDir(applicationContext).apply { mkdirs() }
        val tempDir = File(rootDir, ".partial-${video.id}-${System.currentTimeMillis()}").apply { mkdirs() }

        return try {
            val resolved = resolver.resolveOfflinePair(video.id, quality)
            val finalDir = File(rootDir, video.id)

            val outputFile: File = if (resolved.isAudioOnly) {
                val m4a = File(tempDir, "video.m4a")
                downloadFile(httpClient, resolved.videoUrl, m4a) { pct ->
                    setProgressAsync(progressData("downloading", pct))
                    runCatching { setForegroundAsync(createForegroundInfo(video.title, pct)) }
                }
                m4a
            } else if (resolved.audioUrl == null) {
                val mp4 = File(tempDir, "video.mp4")
                downloadFile(httpClient, resolved.videoUrl, mp4) { pct ->
                    setProgressAsync(progressData("downloading", pct))
                    runCatching { setForegroundAsync(createForegroundInfo(video.title, pct)) }
                }
                mp4
            } else {
                val rawVideoFile = File(tempDir, "raw_video.mp4")
                val rawAudioFile = File(tempDir, "raw_audio.m4a")
                downloadFile(httpClient, resolved.videoUrl, rawVideoFile) { pct ->
                    val scaled = (pct * 0.75f).toInt()
                    setProgressAsync(progressData("downloading", scaled))
                }
                downloadFile(httpClient, resolved.audioUrl, rawAudioFile) { pct ->
                    val scaled = 75 + (pct * 0.20f).toInt()
                    setProgressAsync(progressData("downloading", scaled))
                }
                setProgress(progressData("muxing", 96))
                val muxed = File(tempDir, "video.mp4")
                muxVideoAndAudio(rawVideoFile, rawAudioFile, muxed)
                rawVideoFile.delete()
                rawAudioFile.delete()
                muxed
            }

            val meta = OfflineVideo(
                video = video,
                quality = quality,
                byteCount = outputFile.length(),
                savedAtEpochMs = System.currentTimeMillis(),
                musicTrack = inputData.getString(KEY_MUSIC)?.let { json.decodeFromString<MusicTrack>(it) },
            )
            File(tempDir, "video.json").writeText(json.encodeToString(meta))

            finalDir.deleteRecursively()
            if (!tempDir.renameTo(finalDir)) {
                tempDir.copyRecursively(finalDir, overwrite = true)
                tempDir.deleteRecursively()
            }
            Result.success()
        } catch (e: Exception) {
            Log.w(TAG, "Offline download failed for ${video.id}", e)
            tempDir.deleteRecursively()
            failure(e.localizedMessage ?: "Download failed")
        }
    }

    private fun downloadFile(client: OkHttpClient, url: String, destination: File, onPercent: (Int) -> Unit) {
        val req = Request.Builder().url(url).get().build()
        client.newCall(req).execute().use { resp ->
            if (!resp.isSuccessful) throw IOException("HTTP ${resp.code}")
            val body = resp.body ?: throw IOException("Empty response body")
            val total = body.contentLength()
            var readTotal = 0L
            var lastReported = -1
            body.byteStream().use { input ->
                FileOutputStream(destination).use { out ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        val n = input.read(buf)
                        if (n <= 0) break
                        out.write(buf, 0, n)
                        readTotal += n
                        if (total > 0) {
                            val pct = ((readTotal * 100L) / total).toInt().coerceIn(0, 100)
                            if (pct != lastReported && (pct - lastReported >= 3 || pct == 100)) {
                                lastReported = pct
                                onPercent(pct)
                            }
                        }
                    }
                }
            }
        }
    }

    private fun muxVideoAndAudio(videoFile: File, audioFile: File, outputFile: File) {
        val videoExtractor = MediaExtractor()
        val audioExtractor = MediaExtractor()
        val muxer = MediaMuxer(outputFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        try {
            videoExtractor.setDataSource(videoFile.absolutePath)
            audioExtractor.setDataSource(audioFile.absolutePath)

            val videoTrackIdx = findTrackIndex(videoExtractor, "video/")
            val audioTrackIdx = findTrackIndex(audioExtractor, "audio/")
            if (videoTrackIdx < 0 || audioTrackIdx < 0) {
                throw IOException("Missing video or audio track for muxing")
            }

            videoExtractor.selectTrack(videoTrackIdx)
            audioExtractor.selectTrack(audioTrackIdx)

            val outVideoTrack = muxer.addTrack(videoExtractor.getTrackFormat(videoTrackIdx))
            val outAudioTrack = muxer.addTrack(audioExtractor.getTrackFormat(audioTrackIdx))
            muxer.start()

            copySamples(videoExtractor, muxer, outVideoTrack)
            copySamples(audioExtractor, muxer, outAudioTrack)
            muxer.stop()
        } finally {
            runCatching { muxer.release() }
            runCatching { videoExtractor.release() }
            runCatching { audioExtractor.release() }
        }
    }

    private fun findTrackIndex(extractor: MediaExtractor, prefix: String): Int {
        for (i in 0 until extractor.trackCount) {
            val mime = extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME).orEmpty()
            if (mime.startsWith(prefix)) return i
        }
        return -1
    }

    private fun copySamples(extractor: MediaExtractor, muxer: MediaMuxer, trackIndex: Int) {
        val buffer = ByteBuffer.allocate(512 * 1024)
        val info = android.media.MediaCodec.BufferInfo()
        while (true) {
            val size = extractor.readSampleData(buffer, 0)
            if (size < 0) break
            info.offset = 0
            info.size = size
            info.presentationTimeUs = extractor.sampleTime
            info.flags = extractor.sampleFlags
            muxer.writeSampleData(trackIndex, buffer, info)
            extractor.advance()
        }
    }

    private fun createForegroundInfo(title: String, percent: Int): ForegroundInfo {
        val nm = applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Offline Downloads",
            NotificationManager.IMPORTANCE_LOW,
        )
        nm.createNotificationChannel(channel)

        val notification = NotificationCompat.Builder(applicationContext, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(title.ifEmpty { "TiTube" })
            .setContentText(if (percent > 0) "$percent%" else "Downloading…")
            .setProgress(100, percent, percent == 0)
            .setOngoing(true)
            .build()

        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ForegroundInfo(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            ForegroundInfo(NOTIFICATION_ID, notification)
        }
    }

    private fun progressData(phase: String, percent: Int): Data = Data.Builder()
        .putString(KEY_PHASE, phase)
        .putInt(KEY_PERCENT, percent)
        .build()

    private fun failure(message: String): Result = Result.failure(
        Data.Builder().putString(KEY_ERROR, message).build()
    )

    companion object {
        private const val TAG = "OfflineDownloadWorker"
        private const val CHANNEL_ID = "titube_downloads"
        private const val NOTIFICATION_ID = 4102
        const val KEY_MUSIC = "music_track"
        const val KEY_VIDEO_JSON = "video_json"
        const val KEY_QUALITY = "quality"
        const val KEY_REPLACES = "replaces"
        const val KEY_PHASE = "phase"
        const val KEY_PERCENT = "percent"
        const val KEY_ERROR = "error"
    }
}

/**
 * Automatically queues liked music tracks for Wi-Fi-only M4A offline downloads when enabled in Settings.
 */
class LikedMusicOfflineSync(
    private val musicLibrary: MusicLibraryStore,
    private val offlineLibrary: OfflineLibrary,
    private val settingsStore: PlaybackSettingsStore,
    scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
) {
    init {
        scope.launch {
            combine(
                musicLibrary.likedTracks,
                settingsStore.settings,
            ) { liked, settings ->
                liked to settings.downloadLikedMusicOnWiFi
            }.collect { (liked, enabled) ->
                if (!enabled) return@collect
                val savedIds = offlineLibrary.state.value.savedVideos.map { it.id }.toSet()
                val activeIds = offlineLibrary.state.value.jobs.map { it.id }.toSet()
                for (track in liked) {
                    if (track.id !in savedIds && track.id !in activeIds) {
                        offlineLibrary.enqueueMusic(track, automatic = true)
                    }
                }
            }
        }
    }
}
