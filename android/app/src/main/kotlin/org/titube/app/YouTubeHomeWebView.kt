package org.titube.app

import android.annotation.SuppressLint
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.WifiOff
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.webkit.WebSettingsCompat
import androidx.webkit.WebViewFeature
import org.titube.core.SharedVideoLink
import org.titube.core.VideoSummary
import org.titube.core.YouTubeID
import org.titube.designsystem.EmptyStateView
import org.titube.designsystem.LocalTiTubeColors
import org.titube.designsystem.R
import java.io.ByteArrayInputStream

class YouTubeBrowserHolder {
    var webView: WebView? = null
    var progress by mutableFloatStateOf(0f)
    var hasLoadError by mutableStateOf(false)
    var canGoBack by mutableStateOf(false)

    fun goBack(): Boolean {
        val wv = webView ?: return false
        if (wv.canGoBack()) {
            wv.goBack()
            return true
        }
        return false
    }

    fun reload() {
        hasLoadError = false
        webView?.reload()
    }

    fun goHomeOrScrollTop() {
        val wv = webView ?: return
        val cur = wv.url.orEmpty()
        if (cur == HOME_URL || cur == "$HOME_URL/") {
            wv.evaluateJavascript("window.scrollTo({top:0,behavior:'smooth'});", null)
        } else {
            hasLoadError = false
            wv.loadUrl(HOME_URL)
        }
    }

    companion object {
        const val HOME_URL = "https://m.youtube.com/"
    }
}

@SuppressLint("SetJavaScriptEnabled")
@Composable
fun YouTubeHomeWebView(
    holder: YouTubeBrowserHolder,
    isDarkMode: Boolean,
    onSelectVideo: (SharedVideoLink) -> Unit,
    onActionVideo: (VideoSummary) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = LocalTiTubeColors.current
    val mainHandler = Handler(Looper.getMainLooper())

    Box(modifier = modifier.fillMaxSize()) {
        AndroidView(
            modifier = Modifier.fillMaxSize(),
            factory = { ctx ->
                WebView(ctx).apply {
                    layoutParams = ViewGroup.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT,
                    )
                    setBackgroundColor(if (isDarkMode) Color.parseColor("#0F1114") else Color.parseColor("#F2F2F7"))
                    settings.javaScriptEnabled = true
                    settings.domStorageEnabled = true
                    settings.mediaPlaybackRequiresUserGesture = true
                    settings.mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
                    if (WebViewFeature.isFeatureSupported(WebViewFeature.ALGORITHMIC_DARKENING)) {
                        WebSettingsCompat.setAlgorithmicDarkeningAllowed(settings, isDarkMode)
                    }
                    CookieManager.getInstance().setAcceptCookie(true)
                    CookieManager.getInstance().setAcceptThirdPartyCookies(this, true)

                    addJavascriptInterface(
                        object {
                            @JavascriptInterface
                            fun onVideoClick(rawUrl: String) {
                                val link = SharedVideoLink.fromYouTubeBrowser(rawUrl) ?: return
                                mainHandler.post { onSelectVideo(link) }
                            }

                            @JavascriptInterface
                            fun onVideoLongPress(videoId: String, title: String, channelName: String) {
                                if (!YouTubeID.isValidVideo(videoId)) return
                                val summary = VideoSummary(
                                    id = videoId,
                                    title = title.trim().ifEmpty { "YouTube Video · $videoId" },
                                    channelName = channelName.trim(),
                                    thumbnailUrl = YouTubeID.defaultThumbnailUrl(videoId),
                                )
                                mainHandler.post { onActionVideo(summary) }
                            }
                        },
                        "TiTubeBridge",
                    )

                    webChromeClient = object : WebChromeClient() {
                        override fun onProgressChanged(view: WebView?, newProgress: Int) {
                            holder.progress = newProgress / 100f
                        }
                    }

                    webViewClient = object : WebViewClient() {
                        override fun shouldInterceptRequest(view: WebView?, request: WebResourceRequest?): WebResourceResponse? {
                            val url = request?.url?.toString().orEmpty()
                            if (isBlockedTelemetryRequest(url)) {
                                return WebResourceResponse("text/plain", "utf-8", ByteArrayInputStream(ByteArray(0)))
                            }
                            return super.shouldInterceptRequest(view, request)
                        }

                        override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
                            val rawUrl = request?.url?.toString() ?: return false
                            SharedVideoLink.fromYouTubeBrowser(rawUrl)?.let { link ->
                                onSelectVideo(link)
                                return true
                            }
                            return !SharedVideoLink.allowsBrowsing(rawUrl)
                        }

                        override fun onPageFinished(view: WebView?, url: String?) {
                            holder.hasLoadError = false
                            holder.canGoBack = view?.canGoBack() == true
                            view?.evaluateJavascript(CLEANUP_AND_LINK_SCRIPT, null)
                        }

                        override fun onReceivedError(
                            view: WebView?,
                            request: WebResourceRequest?,
                            error: WebResourceError?,
                        ) {
                            if (request?.isForMainFrame == true) {
                                holder.hasLoadError = true
                            }
                        }
                    }

                    holder.webView = this
                    loadUrl(YouTubeBrowserHolder.HOME_URL)
                }
            },
            update = { view ->
                if (WebViewFeature.isFeatureSupported(WebViewFeature.ALGORITHMIC_DARKENING)) {
                    WebSettingsCompat.setAlgorithmicDarkeningAllowed(view.settings, isDarkMode)
                }
            },
        )

        if (holder.progress in 0.01f..0.99f) {
            LinearProgressIndicator(
                progress = { holder.progress },
                color = colors.accent,
                modifier = Modifier.align(Alignment.TopCenter).fillMaxWidth().height(2.5.dp),
            )
        }

        if (holder.hasLoadError) {
            Column(modifier = Modifier.fillMaxSize()) {
                EmptyStateView(
                    icon = Icons.Filled.WifiOff,
                    title = stringResource(R.string.home_load_error_title),
                    description = stringResource(R.string.home_load_error_desc),
                    action = {
                        Button(onClick = { holder.reload() }) {
                            Text(stringResource(R.string.action_retry))
                        }
                    },
                )
            }
        }
    }
}

private fun isBlockedTelemetryRequest(url: String): Boolean {
    val lower = url.lowercase()
    return lower.contains("doubleclick.net/") ||
        lower.contains("googlesyndication.com/") ||
        lower.contains("googleadservices.com/") ||
        lower.contains("/pagead/") ||
        lower.contains("/api/stats/ads") ||
        lower.contains("/ptracking")
}

private val CLEANUP_AND_LINK_SCRIPT = """
(() => {
  if (!["youtube.com", "www.youtube.com", "m.youtube.com"].includes(location.hostname)) return;
  if (!document.getElementById("titube-android-cleanup")) {
    const style = document.createElement("style");
    style.id = "titube-android-cleanup";
    style.textContent = `
      ytm-pivot-bar-renderer,
      .pivot-bar-renderer,
      ytm-mealbar-promo-renderer,
      ytm-upsell-dialog-renderer,
      ytm-banner-promo-renderer,
      ytm-promoted-sparkles-web-renderer,
      ytm-promoted-sparkles-text-search-renderer,
      ytm-ad-slot-renderer,
      ad-slot-renderer,
      ytm-in-feed-ad-layout-renderer,
      ytm-companion-ad-renderer,
      ytm-display-ad-renderer,
      .open-app-button,
      a[href^="intent://"],
      a[href^="vnd.youtube"] {
        display: none !important;
        height: 0 !important;
        visibility: hidden !important;
      }
      body, ytm-app { padding-bottom: 0 !important; margin-bottom: 0 !important; }
    `;
    (document.head || document.documentElement).appendChild(style);
  }
  if (window.__titubeAndroidBridgeInstalled) return;
  window.__titubeAndroidBridgeInstalled = true;

  function findVideoHref(target) {
    let el = target;
    while (el && el !== document.body) {
      if (el.tagName === "A" && el.href) {
        if (/\/(watch\?v=|shorts\/|live\/)/.test(el.href)) return el.href;
      }
      el = el.parentElement;
    }
    return null;
  }

  function extractId(href) {
    try {
      const u = new URL(href, location.origin);
      if (u.pathname === "/watch") return u.searchParams.get("v");
      const parts = u.pathname.split("/").filter(Boolean);
      if (parts.length >= 2 && (parts[0] === "shorts" || parts[0] === "live")) return parts[1];
    } catch (_) {}
    return null;
  }

  document.addEventListener("click", (e) => {
    const href = findVideoHref(e.target);
    if (!href) return;
    e.preventDefault();
    e.stopImmediatePropagation();
    if (window.TiTubeBridge) window.TiTubeBridge.onVideoClick(href);
  }, true);

  document.addEventListener("contextmenu", (e) => {
    const href = findVideoHref(e.target);
    if (!href) return;
    const id = extractId(href);
    if (!id) return;
    e.preventDefault();
    const card = e.target.closest("ytm-rich-item-renderer, ytm-video-with-context-renderer, ytm-compact-video-renderer, ytm-media-item");
    const title = card?.querySelector("h3, h4, .media-item-headline")?.textContent?.trim() || "";
    const channel = card?.querySelector(".ytm-badge-and-byline-item-byline")?.textContent?.trim() || "";
    if (window.TiTubeBridge) window.TiTubeBridge.onVideoLongPress(id, title, channel);
  }, true);
})();
""".trimIndent()

/**
 * Silently reports watch progress to the user's signed-in YouTube WebView session when enabled in Settings.
 */
class YouTubeWatchReporter {
    private var activeVideoId: String? = null
    private var segmentStartPos: Double = 0.0
    private var lastPos: Double = 0.0
    private var accumulatedPlaySec: Double = 0.0
    private var playbackReported = false
    private var lastReportAtMs: Long = 0L

    fun onTick(
        videoId: String?,
        positionSeconds: Double,
        durationSeconds: Double,
        isPlaying: Boolean,
        enabled: Boolean,
        webView: WebView?,
    ) {
        if (!enabled || webView == null || videoId == null || !YouTubeID.isValidVideo(videoId)) return

        if (activeVideoId != videoId) {
            activeVideoId = videoId
            segmentStartPos = positionSeconds
            lastPos = positionSeconds
            accumulatedPlaySec = 0.0
            playbackReported = false
            lastReportAtMs = System.currentTimeMillis()
            return
        }

        if (!isPlaying) return
        accumulatedPlaySec += 5.0
        lastPos = positionSeconds
        val now = System.currentTimeMillis()

        if (!playbackReported && accumulatedPlaySec >= 5.0) {
            playbackReported = true
            lastReportAtMs = now
            dispatchPing(webView, "playback", videoId, segmentStartPos, lastPos, durationSeconds)
        } else if (playbackReported && now - lastReportAtMs >= 30_000L) {
            val st = segmentStartPos
            val et = lastPos
            segmentStartPos = et
            lastReportAtMs = now
            dispatchPing(webView, "watchtime", videoId, st, et, durationSeconds)
        }
    }

    private fun dispatchPing(
        webView: WebView,
        kind: String,
        videoId: String,
        startPos: Double,
        endPos: Double,
        duration: Double,
    ) {
        val js = """
        (async () => {
          try {
            if (!["youtube.com","www.youtube.com","m.youtube.com"].includes(location.hostname)) return;
            const ytcfg = window.ytcfg;
            if (!ytcfg || typeof ytcfg.get !== "function" || ytcfg.get("LOGGED_IN") !== true) return;
            const readCookie = (n) => {
              const p = n + "=";
              for (const part of document.cookie.split(";")) {
                const t = part.trim();
                if (t.startsWith(p)) return t.slice(p.length);
              }
              return null;
            };
            const sapisid = readCookie("SAPISID") || readCookie("__Secure-3PAPISID") || readCookie("__Secure-1PAPISID");
            if (!sapisid || !crypto?.subtle) return;
            const ts = Math.floor(Date.now() / 1000);
            const buf = await crypto.subtle.digest("SHA-1", new TextEncoder().encode(ts + " " + sapisid + " " + location.origin));
            const hex = Array.from(new Uint8Array(buf)).map(b => b.toString(16).padStart(2, "0")).join("");
            const cache = (window.__titubeWatchTracking = window.__titubeWatchTracking || Object.create(null));
            let entry = cache["$videoId"];
            if (!entry) {
              const apiKey = ytcfg.get("INNERTUBE_API_KEY");
              const context = ytcfg.get("INNERTUBE_CONTEXT");
              if (!apiKey || !context) return;
              const resp = await fetch(location.origin + "/youtubei/v1/player?key=" + encodeURIComponent(apiKey) + "&prettyPrint=false", {
                method: "POST",
                credentials: "include",
                headers: {
                  "Content-Type": "application/json",
                  "X-Origin": location.origin,
                  "Authorization": "SAPISIDHASH " + ts + "_" + hex
                },
                body: JSON.stringify({ context, videoId: "$videoId", contentCheckOk: true, racyCheckOk: true })
              });
              if (!resp.ok) return;
              const data = await resp.json();
              const tr = data?.playbackTracking;
              if (!tr?.videostatsPlaybackUrl?.baseUrl && !tr?.videostatsWatchtimeUrl?.baseUrl) return;
              const chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
              const rnd = new Uint8Array(16); crypto.getRandomValues(rnd);
              let cpn = ""; for (let i = 0; i < rnd.length; i++) cpn += chars[rnd[i] % chars.length];
              entry = {
                playbackBase: tr.videostatsPlaybackUrl?.baseUrl,
                watchtimeBase: tr.videostatsWatchtimeUrl?.baseUrl,
                cpn,
                createdAt: Date.now(),
                clientName: context?.client?.clientName || "MWEB",
                clientVersion: context?.client?.clientVersion || ""
              };
              cache["$videoId"] = entry;
            }
            const rawBase = "$kind" === "playback" ? (entry.playbackBase || entry.watchtimeBase) : (entry.watchtimeBase || entry.playbackBase);
            if (!rawBase) return;
            const target = new URL(rawBase, location.origin);
            target.protocol = "https:";
            target.hostname = location.hostname;
            const rt = Math.max(1, (Date.now() - entry.createdAt) / 1000).toFixed(3);
            target.searchParams.set("cpn", entry.cpn);
            target.searchParams.set("ver", "2");
            target.searchParams.set("ns", "yt");
            target.searchParams.set("c", entry.clientName);
            if (entry.clientVersion) target.searchParams.set("cver", entry.clientVersion);
            target.searchParams.set("cmt", "${endPos.coerceAtLeast(0.0)}");
            target.searchParams.set("len", "${duration.coerceAtLeast(0.0)}");
            target.searchParams.set("rt", rt);
            target.searchParams.set("rtn", rt);
            target.searchParams.set("state", "playing");
            if ("$kind" === "watchtime") {
              target.searchParams.set("st", "${startPos.coerceAtLeast(0.0)}");
              target.searchParams.set("et", "${endPos.coerceAtLeast(0.0)}");
            }
            await fetch(target.toString(), { method: "GET", credentials: "include", keepalive: true });
          } catch (_) {}
        })();
        """.trimIndent()
        webView.evaluateJavascript(js, null)
    }
}
