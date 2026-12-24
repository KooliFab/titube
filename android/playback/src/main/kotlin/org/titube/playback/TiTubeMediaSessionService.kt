package org.titube.playback

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.MediaLibraryService
import androidx.media3.session.MediaSession
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel

/**
 * Shared singleton holder ensuring the Activity UI and [TiTubeMediaSessionService]
 * always drive the exact same [ExoPlayer] instance across background, PiP, and rotation.
 */
@OptIn(UnstableApi::class)
object SharedExoPlayerHolder {
    private val lock = Any()
    @Volatile
    private var instance: ExoPlayer? = null
    @Volatile
    var sessionActivityIntent: (() -> PendingIntent?)? = null
    /** The player as the system should see it, once the app has set up its controller. */
    @Volatile
    var sessionPlayer: Player? = null
    /** The menus and buttons offered outside the app, once it has set them up. */
    @Volatile
    var musicSession: MusicSession? = null

    fun getOrCreate(context: Context): ExoPlayer = synchronized(lock) {
        instance ?: ExoPlayer.Builder(context.applicationContext)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(C.USAGE_MEDIA)
                    .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                    .build(),
                /* handleAudioFocus = */ true,
            )
            .setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .build()
            .also { instance = it }
    }

    fun release() = synchronized(lock) {
        instance?.release()
        instance = null
        sessionPlayer = null
        musicSession = null
    }
}

@OptIn(UnstableApi::class)
class TiTubeMediaSessionService : MediaLibraryService() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var mediaSession: MediaLibrarySession? = null
    private var hasPlayed = false

    override fun onCreate() {
        super.onCreate()
        val player = SharedExoPlayerHolder.sessionPlayer ?: SharedExoPlayerHolder.getOrCreate(this)
        val music = SharedExoPlayerHolder.musicSession
        val callback = music?.callback(this, scope) ?: object : MediaLibrarySession.Callback {}
        val builder = MediaLibrarySession.Builder(this, player, callback)
        SharedExoPlayerHolder.sessionActivityIntent?.invoke()?.let { builder.setSessionActivity(it) }
        mediaSession = builder.build().also { music?.keepUpToDate(it, scope) }
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaLibrarySession? = mediaSession

    /** What a relaunch brings back, paused, is worth no notification until it has been played. */
    override fun onUpdateNotification(session: MediaSession, startInForegroundRequired: Boolean) {
        if (startInForegroundRequired) hasPlayed = true
        if (hasPlayed) super.onUpdateNotification(session, startInForegroundRequired)
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        val player = mediaSession?.player
        if (player == null || !player.playWhenReady || player.mediaItemCount == 0) {
            stopSelf()
        }
    }

    override fun onDestroy() {
        scope.cancel()
        mediaSession?.release()
        mediaSession = null
        super.onDestroy()
    }
}
