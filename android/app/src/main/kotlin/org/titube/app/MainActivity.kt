package org.titube.app

import android.app.PictureInPictureParams
import android.app.SearchManager
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.util.Rational
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.windowsizeclass.ExperimentalMaterial3WindowSizeClassApi
import androidx.compose.material3.windowsizeclass.WindowWidthSizeClass
import androidx.compose.material3.windowsizeclass.calculateWindowSizeClass
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import kotlinx.coroutines.launch
import org.titube.core.AppearanceMode
import org.titube.core.PlaybackMode
import org.titube.core.PlayerPresentation
import org.titube.core.SharedVideoLink
import org.titube.designsystem.TiTubeLayoutMode
import org.titube.designsystem.TiTubeTheme
import org.titube.playback.MusicSession

class MainActivity : ComponentActivity() {
    private val container: AppContainer
        get() = (application as TiTubeApplication).container

    private var isFullscreen by mutableStateOf(false)
    private var isInPiPModeState by mutableStateOf(false)

    private val oauthActivityLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult()
    ) { result ->
        container.oauthBackend.handleActivityResult(result.resultCode, result.data)
    }

    @OptIn(ExperimentalMaterial3WindowSizeClassApi::class)
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()

        container.oauthBackend.activityLauncher = { intent -> oauthActivityLauncher.launch(intent) }
        handleIncomingIntent(intent)

        setContent {
            val settings by container.settingsStore.settings.collectAsState()
            val playerState by container.playerController.state.collectAsState()
            val windowSize = calculateWindowSizeClass(this)
            val layoutMode = if (windowSize.widthSizeClass == WindowWidthSizeClass.Compact) {
                TiTubeLayoutMode.COMPACT
            } else {
                TiTubeLayoutMode.WIDE
            }

            val darkTheme = when (settings.appearanceMode) {
                AppearanceMode.SYSTEM -> isSystemInDarkTheme()
                AppearanceMode.LIGHT -> false
                AppearanceMode.DARK -> true
            }

            LaunchedEffect(darkTheme) {
                enableEdgeToEdge(
                    statusBarStyle = if (darkTheme) {
                        SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
                    } else {
                        SystemBarStyle.light(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT)
                    },
                    navigationBarStyle = if (darkTheme) {
                        SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
                    } else {
                        SystemBarStyle.light(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT)
                    },
                )
            }

            // Keep Android 12+ auto-PiP params synchronized with playback state.
            val canAutoPiP = settings.autoPiP &&
                playerState.mode == PlaybackMode.VIDEO &&
                playerState.isPlaying &&
                !playerState.usingFallback &&
                playerState.presentation == PlayerPresentation.EXPANDED
            LaunchedEffect(canAutoPiP) {
                updateAutoPiPParams(canAutoPiP)
            }

            TiTubeTheme(
                appearanceMode = settings.appearanceMode,
                pureBlackDarkMode = settings.pureBlackDarkMode,
                layoutMode = layoutMode,
            ) {
                TiTubeRootScreen(
                    container = container,
                    isFullscreen = isFullscreen,
                    isInPiPMode = isInPiPModeState,
                    onToggleFullscreen = ::toggleFullscreen,
                    onEnterPiP = ::enterTiTubePiP,
                )
            }
        }
    }

    override fun onStart() {
        super.onStart()
        container.remoteTV.startDiscovery()
    }

    override fun onStop() {
        super.onStop()
        container.remoteTV.stopDiscovery()
    }

    override fun onDestroy() {
        container.oauthBackend.activityLauncher = null
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            val settings = container.settingsStore.settings.value
            val st = container.playerController.state.value
            if (settings.autoPiP && st.mode == PlaybackMode.VIDEO && st.isPlaying && !st.usingFallback && st.presentation == PlayerPresentation.EXPANDED) {
                enterTiTubePiP()
            }
        }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        isInPiPModeState = isInPictureInPictureMode
    }

    private fun toggleFullscreen() {
        val next = !isFullscreen
        isFullscreen = next
        val insetsController = WindowCompat.getInsetsController(window, window.decorView)
        if (next) {
            insetsController.systemBarsBehavior =
                WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            insetsController.hide(WindowInsetsCompat.Type.systemBars())
            requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        } else {
            insetsController.show(WindowInsetsCompat.Type.systemBars())
            requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }
    }

    private fun enterTiTubePiP() {
        if (!packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)) return
        val params = PictureInPictureParams.Builder()
            .setAspectRatio(Rational(16, 9))
            .build()
        runCatching { enterPictureInPictureMode(params) }
    }

    private fun updateAutoPiPParams(enabled: Boolean) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        if (!packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)) return
        val params = PictureInPictureParams.Builder()
            .setAspectRatio(Rational(16, 9))
            .setAutoEnterEnabled(enabled)
            .build()
        runCatching { setPictureInPictureParams(params) }
    }

    private fun handleIncomingIntent(intent: Intent?) {
        if (intent == null) return
        when (intent.action) {
            Intent.ACTION_VIEW -> {
                val uri = intent.data?.toString() ?: return
                SharedVideoLink.parseUrl(uri)?.let { container.openSharedVideoLink(it) }
            }
            Intent.ACTION_SEND -> {
                val shared = intent.getStringExtra(Intent.EXTRA_TEXT) ?: return
                SharedVideoLink.parseSharedText(shared)?.let { container.openSharedVideoLink(it) }
            }
            MediaStore.INTENT_ACTION_MEDIA_PLAY_FROM_SEARCH -> {
                // Coming back to the app later is not asking again.
                if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
                val request = MusicSession.request(intent.getStringExtra(SearchManager.QUERY).orEmpty(), intent.extras)
                container.appScope.launch { container.musicSession.play(request) }
            }
        }
    }
}
