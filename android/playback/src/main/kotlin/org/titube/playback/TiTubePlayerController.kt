package org.titube.playback

import android.content.ComponentName
import android.content.Context
import android.net.Uri
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.exoplayer.source.SingleSampleMediaSource
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.ListenableFuture
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import org.titube.core.AudioTrackOption
import org.titube.core.MusicTrack
import org.titube.core.MusicVisualMode
import org.titube.core.PlaybackMode
import org.titube.core.PlaybackSettingsData
import org.titube.core.PlaybackSpeed
import org.titube.core.PlaybackState
import org.titube.core.PlayerControlling
import org.titube.core.PlayerPresentation
import org.titube.core.RepeatMode
import org.titube.core.ResolvedMediaStream
import org.titube.core.SleepTimerOption
import org.titube.core.SponsorBlockCategory
import org.titube.core.SponsorBlockSegment
import org.titube.core.SponsorSkipEvent
import org.titube.core.StreamResolver
import org.titube.core.VideoSummary
import org.titube.core.VideoTabs
import java.io.File
import java.util.UUID

@OptIn(UnstableApi::class)
class TiTubePlayerController(
    context: Context,
    private val resolver: StreamResolver,
    private val mediaCache: MediaCacheManager,
    private val sponsorBlock: SponsorBlockClient,
    private val settingsProvider: () -> PlaybackSettingsData,
    private val saveSubtitlesPreference: (Boolean) -> Unit,
    private val offlineFilePath: (String) -> String?,
    private val loadPosition: suspend (String) -> Double?,
    private val savePosition: suspend (Double, String) -> Unit,
    private val recordWatch: suspend (VideoSummary) -> Unit,
    private val recordMusicPlay: suspend (MusicTrack) -> Unit,
    private val fetchRadioQueue: suspend (String) -> List<MusicTrack>,
    override val videoTabs: VideoTabs? = null,
    private val journal: TabSessionJournal? = null,
) : PlayerControlling {

    private val appContext = context.applicationContext
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    val exoPlayer: ExoPlayer = SharedExoPlayerHolder.getOrCreate(appContext)
    private var controllerFuture: ListenableFuture<MediaController>? = null

    private val _state = MutableStateFlow(
        PlaybackState(
            speed = settingsProvider().defaultSpeed,
            subtitlesEnabled = settingsProvider().subtitlesEnabled,
        )
    )
    override val state: StateFlow<PlaybackState> = _state.asStateFlow()

    private val prefetcher = videoTabs?.let { StreamPrefetcher(resolver, scope) }

    private var generation = UUID.randomUUID()
    private var resolveJob: Job? = null
    private var sponsorJob: Job? = null
    private var tickerJob: Job? = null
    private var sleepTimerJob: Job? = null
    private var radioFetchJob: Job? = null
    private var toastDismissJob: Job? = null

    private var activeResolvedStream: ResolvedMediaStream? = null
    private var originalQueue: List<MusicTrack> = emptyList()
    private var downloadedQueue = false
    private var prior: PlaybackState? = null
    private var undo: Job? = null
    @Volatile var occupiedFileId: String? = null
        private set
    var onFileReleased: () -> Unit = {}

    private fun releaseLocal() {
        if (occupiedFileId == null) return
        occupiedFileId = null
        onFileReleased()
    }

    private fun beforeReplacement(queue: List<MusicTrack>) {
        radioFetchJob?.cancel()
        val previous = state.value
        if (previous.mode != PlaybackMode.MUSIC || previous.queue.isEmpty() || previous.queue == queue) return
        prior = previous
        undo?.cancel()
        updateState { it.copy(canRestoreQueue = true) }
        undo = scope.launch {
            delay(5000)
            prior = null
            updateState { it.copy(canRestoreQueue = false) }
        }
    }

    override fun restoreQueue() {
        val saved = prior ?: return
        val track = saved.currentTrack ?: return
        if (saved.downloadedQueue && offlineFilePath(track.id) == null) return
        radioFetchJob?.cancel()
        undo?.cancel()
        prior = null
        originalQueue = saved.queue
        downloadedQueue = saved.downloadedQueue
        updateState { saved.copy(canRestoreQueue = false, presentation = it.presentation) }
        loadMusicTrackInternal(track, state.value.presentation, saved.positionSeconds, autoplay = saved.isPlaying)
    }
    private var playingLocalFile = false
    private var suppressedSponsorRanges = mutableListOf<Pair<Double, Double>>()
    private var lastSavedPosMs = 0L
    private var isScrubbing = false
    private var scrubWasPlaying = false

    private val playerListener = object : Player.Listener {
        override fun onIsPlayingChanged(isPlaying: Boolean) {
            updateState { it.copy(isPlaying = isPlaying) }
            if (!isPlaying) persistCurrentPosition()
        }

        override fun onPlaybackStateChanged(playbackState: Int) {
            when (playbackState) {
                Player.STATE_BUFFERING -> updateState { it.copy(isBuffering = true) }
                Player.STATE_READY -> {
                    val durSec = exoPlayer.duration.takeIf { it > 0 && it != C.TIME_UNSET }?.div(1000.0)
                    updateState {
                        it.copy(
                            isLoading = false,
                            isBuffering = false,
                            playbackError = null,
                            durationSeconds = durSec ?: it.durationSeconds,
                        )
                    }
                }
                Player.STATE_ENDED -> {
                    updateState { it.copy(isPlaying = false, isBuffering = false) }
                    handlePlaybackEnded()
                }
                Player.STATE_IDLE -> updateState { it.copy(isBuffering = false) }
            }
        }

        override fun onPlayerError(error: PlaybackException) {
            Log.w(TAG, "ExoPlayer error for ${_state.value.current?.id}: ${error.errorCodeName}", error)
            val current = _state.value.current
            if (current != null && !playingLocalFile && !_state.value.usingFallback) {
                // Seamless fallback to web player when native playback fails.
                updateState {
                    it.copy(
                        isLoading = false,
                        isBuffering = false,
                        usingFallback = true,
                        playbackError = null,
                    )
                }
            } else {
                updateState {
                    it.copy(
                        isLoading = false,
                        isBuffering = false,
                        playbackError = error.localizedMessage ?: "Playback failed",
                    )
                }
            }
        }
    }

    init {
        exoPlayer.addListener(playerListener)
        applySubtitleTrackParameters(_state.value.subtitlesEnabled)
        connectMediaSessionService()
        startPositionTicker()
    }

    private fun connectMediaSessionService() {
        runCatching {
            val token = SessionToken(appContext, ComponentName(appContext, TiTubeMediaSessionService::class.java))
            controllerFuture = MediaController.Builder(appContext, token).buildAsync()
        }
    }

    fun restoreLastTabIfNeeded() {
        val tabs = videoTabs ?: return
        val restoredId = journal?.beginRun() ?: return
        val tab = tabs.currentState.tab(restoredId) ?: return
        tabs.select(tab.id)
        loadVideoInternal(tab.video, targetPresentation = PlayerPresentation.MINIMIZED, autoplay = false)
    }

    // MARK: - Video Playback & Tabs

    override fun play(video: VideoSummary) {
        val tabs = videoTabs
        if (tabs != null) {
            val s = _state.value
            when {
                tabs.currentState.contains(video.id) -> {
                    tabs.select(video.id)
                    tabs.updateMetadata(video)
                }
                s.presentation == PlayerPresentation.EXPANDED && s.mode == PlaybackMode.VIDEO && tabs.currentState.activeId != null -> {
                    tabs.replaceActive(video)
                }
                else -> tabs.open(video)
            }
        }
        loadVideoInternal(video, targetPresentation = PlayerPresentation.EXPANDED, autoplay = true)
    }

    override fun openInTab(video: VideoSummary) {
        videoTabs?.open(video)
        loadVideoInternal(video, targetPresentation = PlayerPresentation.EXPANDED, autoplay = true)
    }

    override fun openInBackgroundTab(video: VideoSummary) {
        val tabs = videoTabs
        if (tabs == null) {
            play(video)
            return
        }
        tabs.openInBackground(video)
        warmAdjacentTabs()
    }

    override fun selectTab(id: String) {
        val tabs = videoTabs ?: return
        val selected = tabs.select(id) ?: return
        val currentId = _state.value.current?.id
        if (_state.value.mode == PlaybackMode.VIDEO && currentId != null && currentId != selected.id) {
            // Keep previous video playing in the background while viewing this tab in standby.
            updateState { it.copy(standbyTab = selected) }
        } else {
            updateState { it.copy(standbyTab = null) }
            if (currentId == null) {
                loadVideoInternal(selected.video, targetPresentation = PlayerPresentation.EXPANDED, autoplay = true)
            }
        }
        journal?.recordActiveTab(selected.id)
        warmAdjacentTabs()
    }

    override fun playSelectedTab(atSeconds: Double?) {
        val tabs = videoTabs ?: return
        val active = tabs.currentState.activeTab ?: return
        updateState { it.copy(standbyTab = null) }
        if (_state.value.current?.id == active.id && _state.value.mode == PlaybackMode.VIDEO) {
            if (atSeconds != null) seekTo(atSeconds)
            if (!exoPlayer.isPlaying) exoPlayer.play()
            return
        }
        loadVideoInternal(
            active.video,
            targetPresentation = PlayerPresentation.EXPANDED,
            resumeOverrideSeconds = atSeconds,
            autoplay = true,
        )
    }

    override fun closeTab(id: String) {
        val tabs = videoTabs ?: return
        val wasPlayingThis = _state.value.mode == PlaybackMode.VIDEO && _state.value.current?.id == id
        val successor = tabs.close(id)
        if (successor == null) {
            close()
            return
        }
        if (wasPlayingThis) {
            loadVideoInternal(successor.video, targetPresentation = _state.value.presentation, autoplay = _state.value.isPlaying)
        } else {
            val standby = if (_state.value.mode == PlaybackMode.VIDEO && successor.id != _state.value.current?.id) successor else null
            updateState { it.copy(standbyTab = standby) }
        }
        journal?.recordActiveTab(successor.id)
        warmAdjacentTabs()
    }

    override fun closeAllTabs() {
        videoTabs?.closeAll()
        close()
    }

    override fun moveTab(fromIndex: Int, toIndex: Int) {
        videoTabs?.move(fromIndex, toIndex)
        warmAdjacentTabs()
    }

    override fun nextTab() {
        val next = videoTabs?.selectNext() ?: return
        loadVideoInternal(next.video, targetPresentation = _state.value.presentation, autoplay = true)
    }

    override fun previousTab() {
        val prev = videoTabs?.selectPrevious() ?: return
        loadVideoInternal(prev.video, targetPresentation = _state.value.presentation, autoplay = true)
    }

    override fun setPresentation(presentation: PlayerPresentation) {
        updateState { it.copy(presentation = presentation) }
    }

    override fun expandCurrentPlayback() {
        val s = _state.value
        val playingId = s.current?.id
        if (s.mode == PlaybackMode.VIDEO && playingId != null && videoTabs?.currentState?.contains(playingId) == true) {
            videoTabs.select(playingId)
        }
        updateState { it.copy(standbyTab = null, presentation = PlayerPresentation.EXPANDED) }
    }

    override fun togglePlay() {
        if (_state.value.standbyTab != null) {
            playSelectedTab()
            return
        }
        if (_state.value.usingFallback) {
            updateState { it.copy(isPlaying = !it.isPlaying) }
            return
        }
        if (exoPlayer.playbackState == Player.STATE_ENDED) {
            exoPlayer.seekTo(0)
            exoPlayer.play()
        } else if (exoPlayer.isPlaying) {
            exoPlayer.pause()
        } else {
            exoPlayer.play()
        }
    }

    override fun pause() {
        if (exoPlayer.isPlaying) exoPlayer.pause()
        updateState { it.copy(isPlaying = false) }
    }

    override fun seekTo(seconds: Double) {
        val clamped = seconds.coerceAtLeast(0.0)
        exoPlayer.seekTo((clamped * 1000.0).toLong())
        updateState { it.copy(positionSeconds = clamped) }
    }

    override fun beginScrubPreview() {
        isScrubbing = true
        scrubWasPlaying = exoPlayer.isPlaying
        if (scrubWasPlaying) exoPlayer.pause()
    }

    override fun updateScrubPreview(seconds: Double) {
        val clamped = seconds.coerceAtLeast(0.0)
        updateState { it.copy(positionSeconds = clamped) }
        exoPlayer.seekTo((clamped * 1000.0).toLong())
    }

    override fun endScrubPreview(commitSeconds: Double?) {
        isScrubbing = false
        if (commitSeconds != null) {
            seekTo(commitSeconds)
        }
        if (scrubWasPlaying) exoPlayer.play()
        scrubWasPlaying = false
    }

    override fun close() {
        persistCurrentPosition()
        generation = UUID.randomUUID()
        resolveJob?.cancel()
        sponsorJob?.cancel()
        radioFetchJob?.cancel()
        toastDismissJob?.cancel()
        exoPlayer.stop()
        exoPlayer.clearMediaItems()
        activeResolvedStream = null
        playingLocalFile = false
        releaseLocal()
        journal?.clear()
        downloadedQueue = false
        prior = null
        undo?.cancel()
        originalQueue = emptyList()
        updateState {
            it.copy(
                current = null,
                queue = emptyList(),
                currentQueueIndex = null,
                downloadedQueue = false,
                canRestoreQueue = false,
                radioStartIndex = null,
                presentation = PlayerPresentation.HIDDEN,
                isPlaying = false,
                positionSeconds = 0.0,
                durationSeconds = 0.0,
                bufferedPositionSeconds = 0.0,
                isLoading = false,
                isBuffering = false,
                playbackError = null,
                usingFallback = false,
                audioTracks = emptyList(),
                selectedAudioTrackId = null,
                sponsorSegments = emptyList(),
                lastSponsorSkip = null,
                standbyTab = null,
            )
        }
    }

    override fun setSpeed(speed: PlaybackSpeed) {
        updateState { it.copy(speed = speed) }
        applyEffectiveSpeed()
    }

    override fun setTemporaryBoost(active: Boolean) {
        if (_state.value.isTemporaryBoostActive == active) return
        updateState { it.copy(isTemporaryBoostActive = active) }
        applyEffectiveSpeed()
    }

    private fun applyEffectiveSpeed() {
        val s = _state.value
        val rate = if (s.isTemporaryBoostActive) 2.0f else s.speed.value
        exoPlayer.playbackParameters = PlaybackParameters(rate)
    }

    override fun setSubtitlesEnabled(enabled: Boolean) {
        updateState { it.copy(subtitlesEnabled = enabled) }
        saveSubtitlesPreference(enabled)
        applySubtitleTrackParameters(enabled)
    }

    private fun applySubtitleTrackParameters(enabled: Boolean) {
        exoPlayer.trackSelectionParameters = exoPlayer.trackSelectionParameters
            .buildUpon()
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, !enabled)
            .build()
    }

    override fun selectAudioTrack(id: String) {
        val stream = activeResolvedStream ?: return
        val target = stream.audioStreams.firstOrNull { it.id == id } ?: return
        if (_state.value.selectedAudioTrackId == target.id) return
        val resumeMs = exoPlayer.currentPosition.coerceAtLeast(0L)
        val wasPlaying = exoPlayer.isPlaying
        val current = _state.value.current ?: return
        updateState { it.copy(selectedAudioTrackId = target.id) }
        prepareResolvedMediaSource(current, stream, selectedAudioId = target.id, audioOnly = _state.value.mode == PlaybackMode.MUSIC && _state.value.musicVisualMode == MusicVisualMode.SONG, startPositionMs = resumeMs, autoplay = wasPlaying)
    }

    override fun setVolume(volume: Float) {
        val clamped = volume.coerceIn(0f, 1f)
        exoPlayer.volume = if (_state.value.isMuted) 0f else clamped
        updateState { it.copy(volume = clamped) }
    }

    override fun toggleMute() {
        val nextMuted = !_state.value.isMuted
        exoPlayer.volume = if (nextMuted) 0f else _state.value.volume
        updateState { it.copy(isMuted = nextMuted) }
    }

    override fun undoLastSponsorSkip() {
        val skip = _state.value.lastSponsorSkip ?: return
        suppressedSponsorRanges.add(skip.fromSeconds to skip.toSeconds)
        seekTo(skip.fromSeconds)
        updateState { it.copy(lastSponsorSkip = null) }
    }

    override fun dismissSponsorSkip() {
        toastDismissJob?.cancel()
        updateState { it.copy(lastSponsorSkip = null) }
    }

    override fun retryPlayback() {
        val s = _state.value
        val cur = s.current ?: return
        if (s.mode == PlaybackMode.MUSIC) {
            val track = s.currentTrack ?: MusicTrack.fromVideo(cur)
            loadMusicTrackInternal(track, s.presentation, resumeSeconds = s.positionSeconds)
        } else {
            loadVideoInternal(cur, s.presentation, resumeOverrideSeconds = s.positionSeconds, autoplay = true)
        }
    }

    // MARK: - Music Mode & Queue

    override fun playMusic(track: MusicTrack, queue: List<MusicTrack>, startExpanded: Boolean) {
        val resolvedQueue = queue.ifEmpty { listOf(track) }
        val index = resolvedQueue.indexOfFirst { it.id == track.id }.takeIf { it >= 0 } ?: 0
        beforeReplacement(resolvedQueue)
        originalQueue = resolvedQueue
        downloadedQueue = false
        val targetPres = if (startExpanded) PlayerPresentation.EXPANDED else {
            if (_state.value.presentation == PlayerPresentation.EXPANDED) PlayerPresentation.EXPANDED else PlayerPresentation.MINIMIZED
        }
        updateState {
            it.copy(
                mode = PlaybackMode.MUSIC,
                queue = resolvedQueue,
                downloadedQueue = false,
                radioStartIndex = null,
                currentQueueIndex = index,
                isShuffled = false,
                standbyTab = null,
            )
        }
        loadMusicTrackInternal(resolvedQueue[index], targetPres, resumeSeconds = 0.0)
        maybeFetchAutoRadio(resolvedQueue[index].id)
    }

    override fun playDownloadedMusic(tracks: List<MusicTrack>, shuffled: Boolean) {
        val available = tracks.filter { offlineFilePath(it.id) != null }
        if (available.isEmpty()) return
        val ordered = if (shuffled) available.shuffled() else available
        beforeReplacement(ordered)
        originalQueue = available
        downloadedQueue = true
        updateState {
            it.copy(
                mode = PlaybackMode.MUSIC,
                musicVisualMode = MusicVisualMode.SONG,
                queue = ordered,
                downloadedQueue = true,
                radioStartIndex = null,
                currentQueueIndex = 0,
                isShuffled = shuffled,
                standbyTab = null,
            )
        }
        loadMusicTrackInternal(ordered.first(), PlayerPresentation.MINIMIZED, resumeSeconds = 0.0)
    }

    override fun enqueueNext(track: MusicTrack) {
        val s = _state.value
        if (s.mode != PlaybackMode.MUSIC || s.queue.isEmpty()) {
            playMusic(track, listOf(track), startExpanded = false)
            return
        }
        val insertAt = ((s.currentQueueIndex ?: -1) + 1).coerceIn(0, s.queue.size)
        val updated = s.queue.toMutableList().apply { add(insertAt, track) }
        originalQueue = updated
        updateState { it.copy(queue = updated) }
    }

    override fun appendToQueue(track: MusicTrack) {
        val s = _state.value
        if (s.mode != PlaybackMode.MUSIC || s.queue.isEmpty()) {
            playMusic(track, listOf(track), startExpanded = false)
            return
        }
        val updated = s.queue + track
        originalQueue = updated
        updateState { it.copy(queue = updated) }
    }

    override fun playQueueIndex(index: Int) {
        val s = _state.value
        val track = s.queue.getOrNull(index) ?: return
        if (downloadedQueue && offlineFilePath(track.id) == null) return
        updateState { it.copy(currentQueueIndex = index) }
        loadMusicTrackInternal(track, s.presentation, resumeSeconds = 0.0)
        maybeFetchAutoRadio(track.id)
    }

    override fun moveQueueItem(fromIndex: Int, toIndex: Int) {
        val s = _state.value
        if (fromIndex !in s.queue.indices || toIndex !in s.queue.indices || fromIndex == toIndex) return
        val updated = s.queue.toMutableList()
        val moved = updated.removeAt(fromIndex)
        updated.add(toIndex, moved)
        val curIdx = s.currentQueueIndex
        val newCurIdx = when {
            curIdx == null -> null
            curIdx == fromIndex -> toIndex
            fromIndex < curIdx && toIndex >= curIdx -> curIdx - 1
            fromIndex > curIdx && toIndex <= curIdx -> curIdx + 1
            else -> curIdx
        }
        updateState { it.copy(queue = updated, currentQueueIndex = newCurIdx) }
    }

    override fun removeQueueItem(index: Int) {
        val s = _state.value
        if (index !in s.queue.indices) return
        val updated = s.queue.toMutableList().apply { removeAt(index) }
        if (updated.isEmpty()) {
            close()
            return
        }
        val curIdx = s.currentQueueIndex ?: 0
        when {
            index < curIdx -> updateState { it.copy(queue = updated, currentQueueIndex = curIdx - 1) }
            index == curIdx -> {
                val nextIdx = curIdx.coerceAtMost(updated.lastIndex)
                updateState { it.copy(queue = updated, currentQueueIndex = nextIdx) }
                loadMusicTrackInternal(updated[nextIdx], s.presentation, resumeSeconds = 0.0)
            }
            else -> updateState { it.copy(queue = updated) }
        }
    }

    override fun nextTrack() {
        val s = _state.value
        if (s.mode == PlaybackMode.VIDEO) {
            nextTab()
            return
        }
        if (s.queue.isEmpty()) return
        val cur = s.currentQueueIndex ?: 0
        if (downloadedQueue) {
            val next = s.nextLocalIndex { offlineFilePath(it) != null }
            if (next != null) playQueueIndex(next)
            else if (s.currentTrack?.let { offlineFilePath(it.id) } == null) close()
            else pause()
            return
        }
        val nextIndex = when {
            cur + 1 < s.queue.size -> cur + 1
            s.repeatMode == RepeatMode.ALL -> 0
            else -> return
        }
        playQueueIndex(nextIndex)
    }

    override fun previousTrack() {
        val s = _state.value
        if (s.mode == PlaybackMode.VIDEO) {
            previousTab()
            return
        }
        if (s.positionSeconds > 3.0) {
            seekTo(0.0)
            return
        }
        if (s.queue.isEmpty()) return
        val cur = s.currentQueueIndex ?: 0
        if (downloadedQueue) {
            s.nextLocalIndex(backward = true) { offlineFilePath(it) != null }?.let(::playQueueIndex)
            return
        }
        val prevIndex = when {
            cur > 0 -> cur - 1
            s.repeatMode == RepeatMode.ALL -> s.queue.lastIndex
            else -> return
        }
        playQueueIndex(prevIndex)
    }

    override fun toggleShuffle() {
        val s = _state.value
        if (s.queue.size <= 1) return
        val currentTrack = s.currentTrack
        if (!s.isShuffled) {
            originalQueue = s.queue
            val rest = s.queue.filterNot { it.id == currentTrack?.id }.shuffled()
            val shuffled = if (currentTrack != null) listOf(currentTrack) + rest else rest
            updateState { it.copy(queue = shuffled, currentQueueIndex = 0, isShuffled = true) }
        } else {
            val restored = originalQueue.ifEmpty { s.queue }
            val idx = currentTrack?.let { cur -> restored.indexOfFirst { it.id == cur.id }.takeIf { it >= 0 } } ?: 0
            updateState { it.copy(queue = restored, currentQueueIndex = idx, isShuffled = false) }
        }
    }

    override fun cycleRepeatMode() {
        updateState { it.copy(repeatMode = it.repeatMode.next) }
    }

    override fun setAutoRadioEnabled(enabled: Boolean) {
        updateState { it.copy(autoRadioEnabled = enabled) }
    }

    override fun setMusicVisualMode(mode: MusicVisualMode) {
        val s = _state.value
        if (downloadedQueue || s.musicVisualMode == mode) return
        updateState { it.copy(musicVisualMode = mode) }
        if (s.mode == PlaybackMode.MUSIC && s.currentTrack != null) {
            loadMusicTrackInternal(s.currentTrack!!, s.presentation, resumeSeconds = s.positionSeconds)
        }
    }

    override fun setSleepTimer(option: SleepTimerOption) {
        sleepTimerJob?.cancel()
        val durationMs = option.durationMillis
        if (durationMs == null) {
            updateState { it.copy(activeSleepTimer = SleepTimerOption.OFF, sleepTimerRemainingSeconds = null) }
            return
        }
        updateState { it.copy(activeSleepTimer = option, sleepTimerRemainingSeconds = durationMs / 1000.0) }
        sleepTimerJob = scope.launch {
            var remainingSec = durationMs / 1000.0
            while (remainingSec > 0 && isActive) {
                delay(1000L)
                remainingSec = (remainingSec - 1.0).coerceAtLeast(0.0)
                updateState { it.copy(sleepTimerRemainingSeconds = remainingSec) }
            }
            if (isActive) {
                pause()
                updateState { it.copy(activeSleepTimer = SleepTimerOption.OFF, sleepTimerRemainingSeconds = null) }
            }
        }
    }

    // MARK: - Internal Resolution & Media3 Wiring

    private fun loadVideoInternal(
        video: VideoSummary,
        targetPresentation: PlayerPresentation,
        resumeOverrideSeconds: Double? = null,
        autoplay: Boolean = true,
    ) {
        persistCurrentPosition()
        val token = UUID.randomUUID()
        generation = token
        resolveJob?.cancel()
        sponsorJob?.cancel()
        suppressedSponsorRanges.clear()
        activeResolvedStream = null
        playingLocalFile = false
        releaseLocal()

        downloadedQueue = false
        prior = null
        val settings = settingsProvider()
        updateState {
            it.copy(
                downloadedQueue = false, canRestoreQueue = false, radioStartIndex = null,
                current = video,
                mode = PlaybackMode.VIDEO,
                presentation = targetPresentation,
                isLoading = true,
                isBuffering = false,
                playbackError = null,
                usingFallback = false,
                positionSeconds = resumeOverrideSeconds ?: 0.0,
                durationSeconds = video.durationSeconds ?: 0.0,
                bufferedPositionSeconds = 0.0,
                audioTracks = emptyList(),
                selectedAudioTrackId = null,
                sponsorSegments = emptyList(),
                lastSponsorSkip = null,
                standbyTab = null,
            )
        }
        journal?.recordActiveTab(video.id)
        warmAdjacentTabs()

        scope.launch { recordWatch(video) }
        fetchSponsorSegmentsAsync(video.id, isMusic = false, token = token)

        resolveJob = scope.launch {
            val savedPos = resumeOverrideSeconds ?: loadPosition(video.id) ?: 0.0
            val startPosMs = if (savedPos > 3.0) (savedPos * 1000.0).toLong() else 0L

            val localPath = offlineFilePath(video.id)
            if (localPath != null && File(localPath).exists()) {
                if (generation != token) return@launch
                playingLocalFile = true
                occupiedFileId = video.id
                prepareLocalFile(video, localPath, startPosMs, autoplay)
                return@launch
            }

            if (settings.forceWeb) {
                if (generation != token) return@launch
                updateState { it.copy(isLoading = false, usingFallback = true, positionSeconds = startPosMs / 1000.0) }
                return@launch
            }

            try {
                val maxHeight = settings.maxHeight
                val resolved = prefetcher?.take(video.id, maxHeight) ?: resolver.resolve(video.id, maxHeight)
                if (generation != token) return@launch
                activeResolvedStream = resolved
                val options = resolved.audioStreams.map { it.toOption() }
                val defaultAudio = AudioTrackOption.original(options) ?: options.firstOrNull()
                updateState {
                    it.copy(
                        audioTracks = options,
                        selectedAudioTrackId = defaultAudio?.id,
                        durationSeconds = resolved.durationSeconds ?: it.durationSeconds,
                    )
                }
                prepareResolvedMediaSource(
                    video = video,
                    stream = resolved,
                    selectedAudioId = defaultAudio?.id,
                    audioOnly = false,
                    startPositionMs = startPosMs,
                    autoplay = autoplay,
                )
            } catch (e: Exception) {
                if (generation != token) return@launch
                Log.w(TAG, "Stream resolution failed for ${video.id}, activating WebView fallback", e)
                updateState {
                    it.copy(
                        isLoading = false,
                        usingFallback = true,
                        playbackError = null,
                    )
                }
            }
        }
    }

    private fun loadMusicTrackInternal(
        track: MusicTrack,
        targetPresentation: PlayerPresentation,
        resumeSeconds: Double,
        autoplay: Boolean = true,
    ) {
        val token = UUID.randomUUID()
        generation = token
        resolveJob?.cancel()
        sponsorJob?.cancel()
        suppressedSponsorRanges.clear()
        activeResolvedStream = null
        playingLocalFile = false
        releaseLocal()

        val video = track.toVideoSummary()
        val wantAudioOnly = _state.value.musicVisualMode == MusicVisualMode.SONG
        updateState {
            it.copy(
                current = video,
                mode = PlaybackMode.MUSIC,
                presentation = targetPresentation,
                isLoading = true,
                isBuffering = false,
                playbackError = null,
                usingFallback = false,
                positionSeconds = resumeSeconds,
                durationSeconds = track.durationSeconds ?: 0.0,
                bufferedPositionSeconds = 0.0,
                audioTracks = emptyList(),
                selectedAudioTrackId = null,
                sponsorSegments = emptyList(),
                lastSponsorSkip = null,
                standbyTab = null,
            )
        }

        scope.launch { recordMusicPlay(track) }
        if (!downloadedQueue) fetchSponsorSegmentsAsync(track.id, isMusic = true, token = token)

        resolveJob = scope.launch {
            val startPosMs = (resumeSeconds * 1000.0).toLong().coerceAtLeast(0L)
            val localPath = offlineFilePath(track.id)
            if (localPath != null && File(localPath).exists()) {
                if (generation != token) return@launch
                playingLocalFile = true
                occupiedFileId = video.id
                prepareLocalFile(video, localPath, startPosMs, autoplay = autoplay)
                return@launch
            }

            if (downloadedQueue) {
                if (generation == token) close()
                return@launch
            }
            try {
                if (wantAudioOnly) {
                    val audio = resolver.resolveAudioOnly(track.id)
                    if (generation != token) return@launch
                    val mediaItem = buildMediaItem(video, audio.url, audio.mimeType)
                    val source = ProgressiveMediaSource.Factory(mediaCache.dataSourceFactory()).createMediaSource(mediaItem)
                    exoPlayer.setMediaSource(source, startPosMs)
                    applyEffectiveSpeed()
                    exoPlayer.prepare()
                    exoPlayer.playWhenReady = autoplay
                } else {
                    val resolved = resolver.resolve(track.id, settingsProvider().maxHeight)
                    if (generation != token) return@launch
                    activeResolvedStream = resolved
                    val options = resolved.audioStreams.map { it.toOption() }
                    val defaultAudio = AudioTrackOption.original(options) ?: options.firstOrNull()
                    updateState { it.copy(audioTracks = options, selectedAudioTrackId = defaultAudio?.id) }
                    prepareResolvedMediaSource(
                        video = video,
                        stream = resolved,
                        selectedAudioId = defaultAudio?.id,
                        audioOnly = false,
                        startPositionMs = startPosMs,
                        autoplay = autoplay,
                    )
                }
            } catch (e: Exception) {
                if (generation != token) return@launch
                Log.w(TAG, "Music resolution failed for ${track.id}", e)
                updateState {
                    it.copy(
                        isLoading = false,
                        playbackError = e.localizedMessage ?: "Unable to load track",
                    )
                }
            }
        }
    }

    private fun prepareLocalFile(video: VideoSummary, path: String, startPositionMs: Long, autoplay: Boolean) {
        val uri = Uri.fromFile(File(path))
        val item = buildMediaItem(video, uri.toString(), null)
        exoPlayer.setMediaItem(item, startPositionMs)
        applyEffectiveSpeed()
        exoPlayer.prepare()
        exoPlayer.playWhenReady = autoplay
    }

    private fun prepareResolvedMediaSource(
        video: VideoSummary,
        stream: ResolvedMediaStream,
        selectedAudioId: String?,
        audioOnly: Boolean,
        startPositionMs: Long,
        autoplay: Boolean,
    ) {
        val dataSourceFactory = if (stream.isLiveHls) mediaCache.directDataSourceFactory() else mediaCache.dataSourceFactory()

        if (audioOnly) {
            val chosenAudio = stream.audioStreams.firstOrNull { it.id == selectedAudioId }
                ?: stream.audioStreams.firstOrNull()
            val url = chosenAudio?.url ?: stream.videoUrl
            val item = buildMediaItem(video, url, chosenAudio?.mimeType)
            val source = ProgressiveMediaSource.Factory(dataSourceFactory).createMediaSource(item)
            exoPlayer.setMediaSource(source, startPositionMs)
            applyEffectiveSpeed()
            exoPlayer.prepare()
            exoPlayer.playWhenReady = autoplay
            return
        }

        val videoItem = buildMediaItem(video, stream.videoUrl, stream.videoMimeType)
        val baseVideoSource = if (stream.isLiveHls) {
            HlsMediaSource.Factory(dataSourceFactory).createMediaSource(videoItem)
        } else {
            ProgressiveMediaSource.Factory(dataSourceFactory).createMediaSource(videoItem)
        }

        val sources = mutableListOf(baseVideoSource)
        if (!stream.includesAudio || (selectedAudioId != null && stream.audioStreams.isNotEmpty())) {
            val audio = stream.audioStreams.firstOrNull { it.id == selectedAudioId }
                ?: stream.audioStreams.firstOrNull()
            if (audio != null) {
                val audioItem = MediaItem.Builder()
                    .setUri(audio.url)
                    .apply { audio.mimeType?.let { setMimeType(it) } }
                    .build()
                sources.add(ProgressiveMediaSource.Factory(dataSourceFactory).createMediaSource(audioItem))
            }
        }

        // Attach up to 2 primary subtitle tracks (user locale + English) if available.
        val preferredSubtitles = stream.subtitles.filter { !it.isAutoGenerated }.take(2)
            .ifEmpty { stream.subtitles.take(1) }
        for (sub in preferredSubtitles) {
            val subConfig = MediaItem.SubtitleConfiguration.Builder(Uri.parse(sub.url))
                .setMimeType(sub.mimeType)
                .setLanguage(sub.languageCode)
                .setLabel(sub.label)
                .build()
            sources.add(
                SingleSampleMediaSource.Factory(mediaCache.directDataSourceFactory())
                    .createMediaSource(subConfig, C.TIME_UNSET)
            )
        }

        val finalSource = if (sources.size == 1) sources.first() else MergingMediaSource(*sources.toTypedArray())
        exoPlayer.setMediaSource(finalSource, startPositionMs)
        applySubtitleTrackParameters(_state.value.subtitlesEnabled)
        applyEffectiveSpeed()
        exoPlayer.prepare()
        exoPlayer.playWhenReady = autoplay
    }

    private fun buildMediaItem(video: VideoSummary, uri: String, mimeType: String?): MediaItem =
        MediaItem.Builder()
            .setMediaId(video.id)
            .setUri(uri)
            .apply { mimeType?.let { setMimeType(it) } }
            .setMediaMetadata(
                MediaMetadata.Builder()
                    .setTitle(video.title.ifEmpty { video.id })
                    .setArtist(video.channelName)
                    .apply { video.effectiveThumbnailUrl?.let { setArtworkUri(Uri.parse(it)) } }
                    .build()
            )
            .build()

    // MARK: - SponsorBlock & Ticker

    private fun fetchSponsorSegmentsAsync(videoId: String, isMusic: Boolean, token: UUID) {
        val settings = settingsProvider()
        if (!settings.sponsorBlockEnabled) return
        val categories = if (isMusic) {
            if (!settings.musicSponsorBlockEnabled) return
            setOf(SponsorBlockCategory.MUSIC_OFFTOPIC, SponsorBlockCategory.INTRO, SponsorBlockCategory.OUTRO)
        } else {
            settings.sponsorBlockCategories
        }
        sponsorJob = scope.launch {
            val segments = runCatching { sponsorBlock.detailedSegments(videoId, categories) }.getOrDefault(emptyList())
            if (generation == token) {
                updateState { it.copy(sponsorSegments = segments) }
            }
        }
    }

    private fun startPositionTicker() {
        tickerJob?.cancel()
        tickerJob = scope.launch {
            while (isActive) {
                delay(500L)
                val s = _state.value
                val currentVideo = s.current
                if (currentVideo == null || s.usingFallback || isScrubbing) continue
                val posSec = (exoPlayer.currentPosition.coerceAtLeast(0L)) / 1000.0
                val durSec = exoPlayer.duration.takeIf { it > 0 && it != C.TIME_UNSET }?.div(1000.0) ?: s.durationSeconds
                val bufSec = (exoPlayer.bufferedPosition.coerceAtLeast(0L)) / 1000.0

                updateState {
                    it.copy(
                        positionSeconds = posSec,
                        durationSeconds = durSec,
                        bufferedPositionSeconds = bufSec,
                    )
                }

                // Mark tab as watched once >= 90%.
                if (s.mode == PlaybackMode.VIDEO && durSec > 10.0 && posSec / durSec >= VideoTabs.ALMOST_FINISHED_FRACTION) {
                    videoTabs?.setWatched(true, currentVideo.id)
                }

                // Save resume position every 5 seconds.
                val nowMs = System.currentTimeMillis()
                if (s.mode == PlaybackMode.VIDEO && exoPlayer.isPlaying && nowMs - lastSavedPosMs >= 5_000L) {
                    lastSavedPosMs = nowMs
                    persistCurrentPosition()
                }

                // SponsorBlock auto-skip check.
                if (exoPlayer.isPlaying && s.sponsorSegments.isNotEmpty()) {
                    checkSponsorSkip(posSec, s.sponsorSegments)
                }
            }
        }
    }

    private fun checkSponsorSkip(posSec: Double, segments: List<SponsorBlockSegment>) {
        val hit = segments.firstOrNull { seg ->
            seg.contains(posSec) && suppressedSponsorRanges.none { posSec >= it.first && posSec <= it.second }
        } ?: return
        seekTo(hit.endSeconds)
        if (settingsProvider().showSponsorSkipToast) {
            val event = SponsorSkipEvent(category = hit.category, fromSeconds = posSec, toSeconds = hit.endSeconds)
            updateState { it.copy(lastSponsorSkip = event) }
            toastDismissJob?.cancel()
            toastDismissJob = scope.launch {
                delay(6_000L)
                updateState { cur -> if (cur.lastSponsorSkip?.id == event.id) cur.copy(lastSponsorSkip = null) else cur }
            }
        }
    }

    private fun handlePlaybackEnded() {
        val s = _state.value
        val cur = s.current ?: return
        if (s.mode == PlaybackMode.MUSIC) {
            if (downloadedQueue) {
                if (s.repeatMode == RepeatMode.ONE && offlineFilePath(cur.id) != null) {
                    seekTo(0.0)
                    exoPlayer.play()
                } else {
                    releaseLocal()
                    nextTrack()
                }
                return
            }
            if (playingLocalFile && offlineFilePath(cur.id) == null) {
                val next = (s.currentQueueIndex ?: 0) + 1
                if (next in s.queue.indices) playQueueIndex(next) else close()
                return
            }
            when (s.repeatMode) {
                RepeatMode.ONE -> {
                    seekTo(0.0)
                    exoPlayer.play()
                }
                RepeatMode.ALL -> nextTrack()
                RepeatMode.OFF -> {
                    val idx = s.currentQueueIndex ?: 0
                    if (idx + 1 < s.queue.size) {
                        playQueueIndex(idx + 1)
                    } else if (s.autoRadioEnabled && !downloadedQueue) {
                        maybeFetchAutoRadio(cur.id, playFirstOnArrival = true)
                    }
                }
            }
        } else {
            val tabs = videoTabs ?: return
            tabs.setWatched(true, cur.id)
            if (tabs.currentState.autoAdvance) {
                val nextId = tabs.currentState.nextUnwatchedIdAfter(cur.id)
                if (nextId != null) {
                    val nextTab = tabs.select(nextId)
                    if (nextTab != null) {
                        loadVideoInternal(nextTab.video, s.presentation, autoplay = true)
                    }
                }
            }
        }
    }

    private fun maybeFetchAutoRadio(videoId: String, playFirstOnArrival: Boolean = false) {
        val s = _state.value
        if (!s.autoRadioEnabled || downloadedQueue) return
        val curIdx = s.currentQueueIndex ?: 0
        if (!playFirstOnArrival && s.queue.size - curIdx > 3) return
        radioFetchJob?.cancel()
        val request = generation
        radioFetchJob = scope.launch {
            val incoming = runCatching { fetchRadioQueue(videoId) }.getOrDefault(emptyList())
            if (generation != request || downloadedQueue || !state.value.autoRadioEnabled || incoming.isEmpty()) return@launch
            val curState = _state.value
            val existingIds = curState.queue.map { it.id }.toSet()
            val toAppend = incoming.filter { it.id !in existingIds }
            if (toAppend.isEmpty()) return@launch
            val startIndex = curState.queue.size
            val updated = curState.queue + toAppend
            originalQueue = updated
            updateState { it.copy(queue = updated, radioStartIndex = it.radioStartIndex ?: startIndex) }
            if (playFirstOnArrival) {
                playQueueIndex(startIndex)
            }
        }
    }

    private fun warmAdjacentTabs() {
        val tabs = videoTabs ?: return
        val warm = tabs.currentState.warmIds(limit = 2)
        prefetcher?.warm(warm, settingsProvider().maxHeight)
    }

    private fun persistCurrentPosition() {
        val s = _state.value
        val cur = s.current ?: return
        if (s.mode != PlaybackMode.VIDEO) return
        val pos = if (s.usingFallback) s.positionSeconds else (exoPlayer.currentPosition.coerceAtLeast(0L) / 1000.0)
        scope.launch { savePosition(pos, cur.id) }
    }

    fun release() {
        persistCurrentPosition()
        tickerJob?.cancel()
        sleepTimerJob?.cancel()
        resolveJob?.cancel()
        sponsorJob?.cancel()
        radioFetchJob?.cancel()
        prefetcher?.clear()
        exoPlayer.removeListener(playerListener)
        controllerFuture?.let { MediaController.releaseFuture(it) }
    }

    private inline fun updateState(transform: (PlaybackState) -> PlaybackState) {
        _state.value = transform(_state.value)
    }

    companion object {
        private const val TAG = "TiTubePlayer"
    }
}

internal fun PlaybackState.nextLocalIndex(backward: Boolean = false, available: (String) -> Boolean): Int? {
    val index = currentQueueIndex ?: return null
    val order = if (backward) queue.indices.reversed() else queue.indices
    return order.firstOrNull { (if (backward) it < index else it > index) && available(queue[it].id) }
        ?: if (repeatMode == RepeatMode.ALL) order.firstOrNull { available(queue[it].id) } else null
}
