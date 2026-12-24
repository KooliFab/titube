package org.titube.playback

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.ForwardingSimpleBasePlayer
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import org.titube.core.MusicSelection
import org.titube.core.MusicTrack
import org.titube.core.PlaybackMode
import org.titube.core.PlaybackState
import org.titube.core.RepeatMode

/**
 * What the system sees of the player: the notification, the lock screen, headsets and cars.
 *
 * [exoPlayer] only ever holds the current item, since each track is resolved when its turn comes. In music mode this
 * player presents the controller's whole queue instead, and sends every command to [controller] so that it stays the
 * one place where playback is decided.
 */
@OptIn(UnstableApi::class)
internal class QueueSessionPlayer(
    exoPlayer: ExoPlayer,
    private val controller: TiTubePlayerController,
    scope: CoroutineScope,
    private val artworkUri: (String) -> Uri?,
) : ForwardingSimpleBasePlayer(exoPlayer) {
    private var shownQueue: List<MusicTrack> = emptyList()
    private var shownItems: List<MediaItemData> = emptyList()
    private var shownError: PlaybackException? = null
    private var queueVersion = 0

    private val isMusic: Boolean
        get() = controller.state.value.let { it.mode == PlaybackMode.MUSIC && currentIndex(it) != null }

    init {
        // The position is left out while the player keeps it: it moves on its own between two changes.
        scope.launch {
            controller.state
                .map { if (controller.awaitsLoad) it else it.copy(positionSeconds = 0.0, bufferedPositionSeconds = 0.0) }
                .distinctUntilChanged()
                .collect { invalidateState() }
        }
    }

    private fun currentIndex(state: PlaybackState): Int? = state.currentQueueIndex?.takeIf { it in state.queue.indices }

    override fun getState(): State {
        val player = super.getState()
        val state = controller.state.value
        val index = currentIndex(state)
        // The queue is changed through the controller only, and replaced by what a menu row plays.
        val commands = player.availableCommands.buildUpon()
            .add(COMMAND_SET_MEDIA_ITEM)
            .remove(COMMAND_CHANGE_MEDIA_ITEMS)
        if (state.mode != PlaybackMode.MUSIC || index == null) {
            return player.buildUpon().setAvailableCommands(commands.build()).build()
        }

        val error = state.playbackError?.let(::playbackError)
        val isWaiting = state.isLoading || controller.awaitsLoad
        val playbackState = when {
            error != null -> STATE_IDLE
            state.isLoading -> STATE_BUFFERING
            // Ready to play as far as anyone else is concerned: an idle player would be shown as having nothing to play.
            controller.awaitsLoad || player.playbackState == STATE_IDLE -> STATE_READY
            else -> player.playbackState
        }
        val builder = player.buildUpon()
            .setAvailableCommands(commands.addAll(*QUEUE_COMMANDS).build())
            .setPlaylist(items(state, index))
            .setCurrentMediaItemIndex(index)
            .setPlaybackState(playbackState)
            .setPlayerError(error)
            .setIsLoading(playbackState == STATE_BUFFERING || (playbackState == STATE_READY && player.isLoading))
            .setPlayWhenReady(controller.wantsPlayback, player.playWhenReadyChangeReason)
            .setRepeatMode(
                when (state.repeatMode) {
                    RepeatMode.OFF -> REPEAT_MODE_OFF
                    RepeatMode.ALL -> REPEAT_MODE_ALL
                    RepeatMode.ONE -> REPEAT_MODE_ONE
                }
            )
            .setShuffleModeEnabled(state.isShuffled)
        if (isWaiting) {
            val position = (state.positionSeconds * 1000.0).toLong().coerceAtLeast(0L)
            builder.setContentPositionMs(position)
                .setContentBufferedPositionMs(PositionSupplier.getConstant(position))
                .setTotalBufferedDurationMs(PositionSupplier.ZERO)
        }
        return builder.build()
    }

    /** The queue is long and rarely changes, so its items are kept; only the current one learns its real length. */
    private fun items(state: PlaybackState, index: Int): List<MediaItemData> {
        if (state.queue !== shownQueue) {
            val occurrences = HashMap<String, Int>()
            shownItems = state.queue.map { track ->
                // The same track may be queued twice, and each entry needs its own identity.
                val occurrence = occurrences.merge(track.id, 1, Int::plus)
                MediaItemData.Builder("${track.id}#$occurrence#$queueVersion")
                    .setMediaItem(track.toMediaItem(artworkUri))
                    .setDurationUs(durationUs(track.durationSeconds))
                    .setIsSeekable(true)
                    .build()
            }
            shownQueue = state.queue
        }
        val duration = durationUs(state.durationSeconds)
        if (duration == C.TIME_UNSET || shownItems[index].durationUs == duration) return shownItems
        return shownItems.toMutableList().also { it[index] = it[index].buildUpon().setDurationUs(duration).build() }
    }

    private fun durationUs(seconds: Double?): Long =
        if (seconds != null && seconds > 0.0) (seconds * C.MICROS_PER_SECOND).toLong() else C.TIME_UNSET

    private fun playbackError(message: String): PlaybackException =
        shownError?.takeIf { it.message == message }
            ?: PlaybackException(message, null, PlaybackException.ERROR_CODE_IO_UNSPECIFIED).also { shownError = it }

    override fun handleSetPlayWhenReady(playWhenReady: Boolean) = handled { controller.setPlaying(playWhenReady) }

    /**
     * Sends the queue again to whoever asked for something that cannot be played. They already show it in place of the
     * queue, and would keep on doing so as nothing has changed here.
     */
    fun resendQueue() {
        queueVersion += 1
        shownQueue = emptyList()
        invalidateState()
    }

    /** Only what [MusicSession] found behind a menu row can be played: other items say nothing of their queue. */
    override fun handleSetMediaItems(mediaItems: List<MediaItem>, startIndex: Int, startPositionMs: Long) = handled {
        (mediaItems.firstOrNull()?.localConfiguration?.tag as? MusicSelection)?.let(controller::play)
    }

    /** Tracks are prepared when they are played, so there is nothing to do ahead of that. */
    override fun handlePrepare(): ListenableFuture<*> = if (isMusic) handled {} else super.handlePrepare()

    /** Stopping the player for good would leave the controller with an item it can no longer play. */
    override fun handleStop() = handled { controller.pause() }

    override fun handleSeek(mediaItemIndex: Int, positionMs: Long, seekCommand: Int): ListenableFuture<*> {
        if (!isMusic) return super.handleSeek(mediaItemIndex, positionMs, seekCommand)
        return handled {
            when (seekCommand) {
                COMMAND_SEEK_TO_NEXT, COMMAND_SEEK_TO_NEXT_MEDIA_ITEM -> controller.nextTrack()
                COMMAND_SEEK_TO_PREVIOUS, COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM -> controller.previousTrack()
                else -> {
                    if (mediaItemIndex != C.INDEX_UNSET && mediaItemIndex != currentMediaItemIndex) {
                        controller.playQueueIndex(mediaItemIndex)
                    }
                    val isStart = positionMs == C.TIME_UNSET || positionMs == 0L
                    if (!isStart || mediaItemIndex == currentMediaItemIndex) {
                        controller.seekTo(if (isStart) 0.0 else positionMs / 1000.0)
                    }
                }
            }
        }
    }

    override fun handleSetRepeatMode(repeatMode: Int) = handled {
        controller.setRepeatMode(
            when (repeatMode) {
                REPEAT_MODE_ALL -> RepeatMode.ALL
                REPEAT_MODE_ONE -> RepeatMode.ONE
                else -> RepeatMode.OFF
            }
        )
    }

    override fun handleSetShuffleModeEnabled(shuffleModeEnabled: Boolean) = handled {
        if (shuffleModeEnabled != controller.state.value.isShuffled) controller.toggleShuffle()
    }

    private inline fun handled(action: () -> Unit): ListenableFuture<*> {
        action()
        return Futures.immediateVoidFuture()
    }

    private companion object {
        val QUEUE_COMMANDS = intArrayOf(
            Player.COMMAND_PLAY_PAUSE,
            Player.COMMAND_PREPARE,
            Player.COMMAND_STOP,
            Player.COMMAND_SEEK_TO_DEFAULT_POSITION,
            Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM,
            Player.COMMAND_SEEK_TO_MEDIA_ITEM,
            Player.COMMAND_SEEK_TO_NEXT,
            Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
            Player.COMMAND_SEEK_TO_PREVIOUS,
            Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
            Player.COMMAND_SET_REPEAT_MODE,
            Player.COMMAND_SET_SHUFFLE_MODE,
            Player.COMMAND_GET_CURRENT_MEDIA_ITEM,
            Player.COMMAND_GET_TIMELINE,
            Player.COMMAND_GET_METADATA,
        )
    }
}

private fun MusicTrack.toMediaItem(artworkUri: (String) -> Uri?): MediaItem = MediaItem.Builder()
    .setMediaId(id)
    .setMediaMetadata(
        MediaMetadata.Builder()
            .setTitle(title.ifEmpty { id })
            .setArtist(artist.ifEmpty { null })
            .setAlbumTitle(album?.ifEmpty { null })
            .setArtworkUri(effectiveArtworkUrl?.let(artworkUri))
            .setIsPlayable(true)
            .setIsBrowsable(false)
            .setMediaType(MediaMetadata.MEDIA_TYPE_MUSIC)
            .build()
    )
    .build()
