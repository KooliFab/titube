package org.titube.playerui

import android.annotation.SuppressLint
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.annotation.OptIn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView

@OptIn(UnstableApi::class)
@Composable
fun ExoPlayerVideoSurface(
    player: Player?,
    zoomToFill: Boolean,
    keepScreenOn: Boolean,
    modifier: Modifier = Modifier,
) {
    AndroidView(
        modifier = modifier,
        factory = { ctx ->
            PlayerView(ctx).apply {
                layoutParams = ViewGroup.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT,
                )
                useController = false
                setShowBuffering(PlayerView.SHOW_BUFFERING_NEVER)
                resizeMode = if (zoomToFill) {
                    AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                } else {
                    AspectRatioFrameLayout.RESIZE_MODE_FIT
                }
                this.player = player
                this.keepScreenOn = keepScreenOn
            }
        },
        update = { view ->
            if (view.player !== player) view.player = player
            val desiredMode = if (zoomToFill) {
                AspectRatioFrameLayout.RESIZE_MODE_ZOOM
            } else {
                AspectRatioFrameLayout.RESIZE_MODE_FIT
            }
            if (view.resizeMode != desiredMode) view.resizeMode = desiredMode
            view.keepScreenOn = keepScreenOn
        },
    )
}

@SuppressLint("SetJavaScriptEnabled")
@Composable
fun WebFallbackPlayerSurface(
    videoId: String,
    startSeconds: Int,
    modifier: Modifier = Modifier,
) {
    val embedUrl = "https://www.youtube.com/embed/$videoId?autoplay=1&playsinline=1&rel=0&start=$startSeconds"
    var holderWebView: WebView? = null

    DisposableEffect(videoId) {
        onDispose {
            holderWebView?.apply {
                stopLoading()
                loadUrl("about:blank")
                destroy()
            }
            holderWebView = null
        }
    }

    AndroidView(
        modifier = modifier,
        factory = { ctx ->
            WebView(ctx).apply {
                layoutParams = ViewGroup.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT,
                )
                setBackgroundColor(android.graphics.Color.BLACK)
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = true
                settings.mediaPlaybackRequiresUserGesture = false
                settings.mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
                CookieManager.getInstance().setAcceptCookie(true)
                CookieManager.getInstance().setAcceptThirdPartyCookies(this, true)
                webChromeClient = WebChromeClient()
                webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
                        val host = request?.url?.host?.lowercase().orEmpty()
                        return !host.endsWith("youtube.com") && !host.endsWith("youtube-nocookie.com") && !host.endsWith("google.com")
                    }
                }
                loadUrl(embedUrl)
                holderWebView = this
            }
        },
        update = { view ->
            if (view.tag != videoId) {
                view.tag = videoId
                view.loadUrl(embedUrl)
            }
        },
    )
}
