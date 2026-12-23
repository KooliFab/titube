package org.titube.playback

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService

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
    }
}

class TiTubeMediaSessionService : MediaSessionService() {
    private var mediaSession: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        val player = SharedExoPlayerHolder.getOrCreate(this)
        val builder = MediaSession.Builder(this, player)
        SharedExoPlayerHolder.sessionActivityIntent?.invoke()?.let { builder.setSessionActivity(it) }
        mediaSession = builder.build()
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = mediaSession

    override fun onTaskRemoved(rootIntent: Intent?) {
        val player = mediaSession?.player
        if (player == null || !player.playWhenReady || player.mediaItemCount == 0) {
            stopSelf()
        }
    }

    override fun onDestroy() {
        mediaSession?.release()
        mediaSession = null
        super.onDestroy()
    }
}
