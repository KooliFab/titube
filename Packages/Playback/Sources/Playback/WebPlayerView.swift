import Core
import Foundation

enum WebPlayerConfiguration {
    static func watchURL(videoID: String, startAt seconds: TimeInterval, autoplay: Bool) -> URL? {
        guard YouTubeID.isValidVideo(videoID) else { return nil }
        let start = seconds.isFinite ? Int(min(max(0, seconds), Double(Int32.max))) : 0
        var url = URLComponents()
        url.scheme = "https"
        url.host = "m.youtube.com"
        url.path = "/watch"
        url.queryItems = [
            URLQueryItem(name: "v", value: videoID),
            URLQueryItem(name: "t", value: String(start)),
            URLQueryItem(name: "autoplay", value: autoplay ? "1" : "0")
        ]
        return url.url
    }

    /// Google's "unusual traffic" page, where YouTube sends a network it is turning away. No video plays from that
    /// network until the block lifts, so the player reports it rather than retrying.
    static func isTrafficBlockPage(_ url: URL) -> Bool {
        guard var host = url.host?.lowercased(), url.path.hasPrefix("/sorry") else { return false }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        guard host.hasPrefix("google.") else { return false }
        // A Google country domain: google.com, google.fr, google.co.uk…
        let suffix = host.dropFirst("google.".count).split(separator: ".")
        return (1...2).contains(suffix.count) && suffix.allSatisfy { (2...3).contains($0.count) }
    }

    static let networkRules = #"""
    [
      {"trigger":{"url-filter":"^https?://([^/]+\\.)?doubleclick\\.net/"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https?://([^/]+\\.)?googlesyndication\\.com/"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"/pagead/"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"/api/stats/ads"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"/ptracking"},"action":{"type":"block"}}
    ]
    """#

    static let filterScript = #"""
    (() => {
      const adKeys = new Set(["adPlacements", "playerAds", "adSlots"]);
      function filter(root) {
        if (!root || typeof root !== "object") return root;
        const pending = [root];
        while (pending.length) {
          const value = pending.pop();
          for (const key of Object.keys(value)) {
            if (adKeys.has(key)) delete value[key];
            else if (value[key] && typeof value[key] === "object") pending.push(value[key]);
          }
        }
        return root;
      }
      const parse = JSON.parse;
      JSON.parse = function (text, reviver) {
        const value = parse.call(this, text, reviver);
        return typeof text === "string" && /"(adPlacements|playerAds|adSlots)"/.test(text)
          ? filter(value) : value;
      };
      const fetchPage = window.fetch;
      window.fetch = async function (...args) {
        const response = await fetchPage.apply(this, args);
        const input = args[0];
        const url = typeof input === "string" ? input : (input?.url || String(input));
        if (!/\/youtubei\/v1\/(player|next)(?:[/?]|$)/.test(url)) return response;
        const json = response.json.bind(response);
        const text = response.text.bind(response);
        Object.defineProperties(response, {
          json: { value: async () => filter(await json()) },
          text: { value: async () => {
            const body = await text();
            try { return JSON.stringify(filter(parse(body))); } catch { return body; }
          } }
        });
        return response;
      };
      let initialResponse;
      let playability;
      Object.defineProperty(window, "ytInitialPlayerResponse", {
        configurable: true,
        get: () => initialResponse,
        set: value => {
          initialResponse = filter(value);
          if (value && value.playabilityStatus) playability = value.playabilityStatus;
        }
      });
      // Whether the page may play its video, kept apart since the page can drop its initial response.
      Object.defineProperty(window, "titubePlayability", { get: () => playability });
    })();
    """#

    static let bridgeScript = #"""
    (() => {
      const videoID = new URLSearchParams(location.search).get("v");
      if (!videoID) return;
      const send = (kind, payload = {}) => window.webkit.messageHandlers.titubePlayer.postMessage({
        kind, videoID, ...payload
      });
      const style = document.createElement("style");
      style.textContent = `
        html, body { background: #000 !important; margin: 0 !important; overflow: hidden !important; }
        [data-titube-branch]:not([data-titube-video-player]) > :not([data-titube-branch]):not(style):not(script) {
          display: none !important;
        }
        [data-titube-video-player] {
          position: fixed !important; inset: 0 !important; width: 100vw !important;
          height: 100vh !important; max-width: none !important; max-height: none !important;
          margin: 0 !important; padding: 0 !important; transform: none !important;
          z-index: 2147483646 !important; background: black !important;
        }
        [data-titube-video-player] .html5-video-container,
        [data-titube-video-player] video, video[data-titube-video-player] {
          position: absolute !important; inset: 0 !important; margin: 0 !important;
          width: 100% !important; height: 100% !important;
          max-width: none !important; max-height: none !important;
          object-fit: contain !important; transform: none !important;
        }
        [data-titube-video-player] .ytp-chrome-top,
        [data-titube-video-player] .ytp-chrome-bottom,
        [data-titube-video-player] .ytp-large-play-button,
        [data-titube-video-player] .ytp-youtube-button { display: none !important; }
        [data-titube-video-player].ad-showing video,
        [data-titube-video-player].ad-interrupting video,
        [data-titube-video-player] .ytp-ad-module,
        [data-titube-video-player] .ytp-ad-overlay-container { visibility: hidden !important; }
        [data-titube-subtitles-off] .ytp-caption-window-container,
        [data-titube-subtitles-off] .caption-window { display: none !important; }
      `;
      document.documentElement.append(style);

      let video;
      let playing = new URLSearchParams(location.search).get("autoplay") === "1";
      let speed = 1;
      let volume = 1;
      let userMuted = false;
      let subtitlesEnabled = true;
      let previousTextModes = new WeakMap();
      let captionsPlayer;
      let restoreYouTubeCaptions = false;
      let requestedSeek = Number(new URLSearchParams(location.search).get("t")) || 0;
      let reportedAudio;
      let adVideo;
      let lastSkip = 0;
      let lastAutoResume = 0;
      let isWaitingForMedia = false;
      let lastKnownPosition = requestedSeek;
      let lastKnownDuration = 0;
      let isScrubbingPreview = false;
      let scrubOrigin = 0;
      let scrubMoved = false;
      let scrubInFlight = false;
      let scrubPending = null;
      let scrubLastTarget = null;
      let scrubLastTime = 0;
      let scrubThrottleTimer = null;
      let scrubSafetyTimer = null;
      const realVideo = () => document.querySelector("video.html5-main-video") || document.querySelector("video");
      const moviePlayer = () => document.querySelector("#movie_player");
      const inAd = () => moviePlayer()?.matches(".ad-showing, .ad-interrupting");
      function suppressSubtitles() {
        if (subtitlesEnabled) return;
        const host = moviePlayer();
        if (host) {
          try {
            const showing = host.isSubtitlesOn?.() === true;
            if (captionsPlayer !== host) {
              captionsPlayer = host;
              restoreYouTubeCaptions = false;
              host.unloadModule?.("captions");
            } else if (showing) {
              host.unloadModule?.("captions");
            }
            if (showing) restoreYouTubeCaptions = true;
          } catch {}
        }
        for (const track of Array.from(video?.textTracks || [])) {
          if (track.kind !== "subtitles" && track.kind !== "captions") continue;
          if (track.mode !== "disabled") {
            if (!previousTextModes.has(track)) previousTextModes.set(track, track.mode);
            track.mode = "disabled";
          }
        }
      }
      function setSubtitlesEnabled(enabled) {
        if (enabled === subtitlesEnabled) return;
        subtitlesEnabled = enabled;
        document.documentElement.toggleAttribute("data-titube-subtitles-off", !enabled);
        if (!enabled) {
          suppressSubtitles();
          return;
        }
        const host = moviePlayer();
        try {
          host?.loadModule?.("captions");
          if (host === captionsPlayer && restoreYouTubeCaptions) host?.toggleSubtitlesOn?.();
        } catch {}
        captionsPlayer = undefined;
        restoreYouTubeCaptions = false;
        for (const track of Array.from(video?.textTracks || [])) {
          if (previousTextModes.has(track)) track.mode = previousTextModes.get(track);
        }
        previousTextModes = new WeakMap();
      }
      function youtubeTracks() {
        try {
          const player = moviePlayer();
          if (typeof player?.setAudioTrack !== "function") return [];
          return Array.from(player.getAvailableAudioTracks() || []);
        } catch { return []; }
      }
      const youtubeID = track => track?.id ?? track?.getLanguageInfo?.()?.getId?.() ?? track?.ub?.id;
      const youtubeTitle = track => track.getLanguageInfo?.()?.getName?.() || track.ub?.getName?.() || track.displayName;
      const youtubeLang = (track, id) => {
        if (typeof id === "string") {
          const code = id.split(".")[0];
          if (/^[a-z]{2,3}(?:-[A-Za-z0-9]{2,8})*$/i.test(code)) return code;
        }
        return track?.languageCode || track?.getLanguageInfo?.()?.getLanguageCode?.() || "";
      };
      const youtubeIsOriginal = (track, id, title) => {
        if (track?.isOriginal === true || track?.audioIsDefault === true) return true;
        if (typeof id === "string" && /\.4(?:$|[^0-9])/.test(id)) return true;
        if (typeof title === "string" && /\b(original|originale|version originale)\b/i.test(title)) return true;
        return false;
      };
      const htmlTracks = () => Array.from(video?.audioTracks || []);
      const htmlID = (track, index) => `html:${track.id || index}`;
      function publishAudio() {
        let tracks, selectedID;
        const youtube = youtubeTracks();
        const html = htmlTracks();
        try {
          if (youtube.length > 1 || (youtube.length && html.length < 2)) {
            tracks = youtube.flatMap(track => {
              const id = youtubeID(track), title = youtubeTitle(track);
              if (id == null || typeof title !== "string" || !title.trim()) return [];
              return [{
                id: `yt:${id}`,
                title,
                language: youtubeLang(track, String(id)),
                isOriginal: youtubeIsOriginal(track, String(id), title)
              }];
            });
            const active = youtubeID(moviePlayer()?.getAudioTrack?.());
            if (active != null) selectedID = `yt:${active}`;
          } else {
            tracks = html.map((track, index) => ({
              id: htmlID(track, index),
              title: track.label || track.language || `Track ${index + 1}`,
              language: track.language || "",
              isOriginal: track.kind === "main"
            }));
            const index = html.findIndex(track => track.enabled);
            if (index >= 0) selectedID = htmlID(html[index], index);
          }
        } catch { return; }
        const options = {tracks, selectedID};
        const signature = JSON.stringify(options);
        if (signature !== reportedAudio) {
          reportedAudio = signature;
          send("audioTracks", options);
        }
      }
      function applySpeed() {
        if (!video || inAd() || video.playbackRate === speed) return;
        try { moviePlayer()?.setPlaybackRate?.(speed); } catch {}
        if (video.playbackRate !== speed) video.playbackRate = speed;
      }
      function applyAudioLevel() {
        if (!video || inAd()) return;
        if (video.volume !== volume) video.volume = volume;
        if (video.muted !== userMuted) video.muted = userMuted;
      }
      function isTimeBuffered(t) {
        if (!video || !video.buffered) return false;
        for (let i = 0; i < video.buffered.length; i++) {
          if (t >= video.buffered.start(i) && t <= video.buffered.end(i)) return true;
        }
        return false;
      }
      function dispatchScrubSeek() {
        if (!isScrubbingPreview || !video || inAd() || scrubInFlight || scrubPending == null) return;
        if (video.readyState < 1 || !Number.isFinite(video.duration) || video.duration <= 0) return;
        const target = Math.min(Math.max(0, scrubPending), video.duration);
        const buffered = isTimeBuffered(target);
        const minDelta = buffered ? 0.25 : 1.0;
        const minInterval = buffered ? 60 : 200;
        if (scrubLastTarget != null && Math.abs(target - scrubLastTarget) < minDelta) return;
        const elapsed = performance.now() - scrubLastTime;
        if (elapsed < minInterval) {
          if (!scrubThrottleTimer) {
            scrubThrottleTimer = setTimeout(() => {
              scrubThrottleTimer = null;
              dispatchScrubSeek();
            }, Math.ceil(minInterval - elapsed));
          }
          return;
        }
        clearTimeout(scrubThrottleTimer);
        scrubThrottleTimer = null;
        scrubInFlight = true;
        scrubMoved = true;
        scrubLastTarget = target;
        scrubLastTime = performance.now();
        clearTimeout(scrubSafetyTimer);
        scrubSafetyTimer = setTimeout(() => {
          scrubInFlight = false;
          dispatchScrubSeek();
        }, 650);
        try {
          if (typeof video.fastSeek === "function") video.fastSeek(target);
          else video.currentTime = target;
        } catch {
          scrubInFlight = false;
        }
      }
      const update = () => {
        if (!video || isScrubbingPreview) return;
        if (inAd()) {
          if (lastKnownDuration > 0) {
            send("status", {
              position: lastKnownPosition,
              duration: lastKnownDuration,
              isPlaying: false,
              isBuffering: true
            });
          }
          return;
        }
        if (video.readyState < 1 || !Number.isFinite(video.duration) || video.duration <= 0 || requestedSeek != null) return;
        applySpeed();
        applyAudioLevel();
        publishAudio();
        const currentPos = Number.isFinite(video.currentTime) ? video.currentTime : 0;
        const currentDur = Number.isFinite(video.duration) ? video.duration : 0;
        lastKnownPosition = currentPos;
        lastKnownDuration = currentDur;
        const activelyPlaying = !video.paused && !video.ended;
        if (activelyPlaying && video.readyState >= 3) isWaitingForMedia = false;
        const buffering = playing && !video.ended && (!activelyPlaying || isWaitingForMedia || video.readyState < 3);
        send("status", {
          position: currentPos,
          duration: currentDur,
          isPlaying: activelyPlaying,
          isBuffering: buffering
        });
      };
      const applyIntent = () => {
        if (!video || inAd()) return;
        applySpeed();
        applyAudioLevel();
        if (requestedSeek != null && video.readyState >= 1) {
          video.currentTime = Math.min(requestedSeek, Number.isFinite(video.duration) ? video.duration : requestedSeek);
          requestedSeek = null;
        }
        if (playing) video.play().catch(() => {});
        else video.pause();
      };
      const onError = () => { if (!inAd()) send("failed"); };
      const onEnd = () => { if (!inAd() && !isScrubbingPreview) { playing = false; isWaitingForMedia = false; send("ended"); } };
      const onMetadata = () => { applyIntent(); update(); };
      const onWaiting = () => { if (!inAd() && !isScrubbingPreview) { isWaitingForMedia = true; update(); } };
      const onReady = () => { if (!inAd() && !isScrubbingPreview) { isWaitingForMedia = false; update(); } };
      const onSeeked = () => {
        if (!isScrubbingPreview) return;
        clearTimeout(scrubSafetyTimer);
        scrubInFlight = false;
        dispatchScrubSeek();
      };
      function attach(candidate) {
        if (!candidate || video === candidate) return;
        if (video) {
          for (const event of ["playing", "pause", "durationchange"]) video.removeEventListener(event, update);
          for (const event of ["waiting", "stalled"]) video.removeEventListener(event, onWaiting);
          for (const event of ["canplay", "canplaythrough"]) video.removeEventListener(event, onReady);
          video.removeEventListener("loadedmetadata", onMetadata);
          video.removeEventListener("seeked", onSeeked);
          video.removeEventListener("ended", onEnd);
          video.removeEventListener("error", onError);
        }
        video = candidate;
        const container = moviePlayer() || video;
        container.setAttribute("data-titube-video-player", "");
        for (let node = container; node && node !== document.documentElement; node = node.parentElement) {
          node.setAttribute("data-titube-branch", "");
        }
        video.playsInline = true;
        for (const event of ["playing", "pause", "durationchange"]) video.addEventListener(event, update);
        for (const event of ["waiting", "stalled"]) video.addEventListener(event, onWaiting);
        for (const event of ["canplay", "canplaythrough"]) video.addEventListener(event, onReady);
        video.addEventListener("loadedmetadata", onMetadata);
        video.addEventListener("seeked", onSeeked);
        video.addEventListener("ended", onEnd);
        video.addEventListener("error", onError);
        applyIntent();
        update();
      }
      function skipAds() {
        if (!video || !inAd()) {
          if (adVideo) {
            adVideo.muted = userMuted;
            adVideo.volume = volume;
            adVideo = undefined;
            applyIntent();
          }
          return;
        }
        adVideo = video;
        video.muted = true;
        if (performance.now() - lastSkip < 250) return;
        lastSkip = performance.now();
        const skip = document.querySelector(
          ".ytp-skip-ad-button, .ytp-ad-skip-button-modern, .ytp-ad-skip-button, .ytp-ad-skip-button-container button"
        );
        if (skip) skip.click();
        if (Number.isFinite(video.duration) && video.duration > 0 && video.currentTime < video.duration - 0.15) {
          video.currentTime = video.duration;
        }
      }
      function enforcePlaybackIntent() {
        if (!video || inAd() || isScrubbingPreview || !playing || video.ended || !video.paused || requestedSeek != null) return;
        if (performance.now() - lastAutoResume < 600) return;
        lastAutoResume = performance.now();
        applyIntent();
      }
      const reconcile = () => { attach(realVideo()); skipAds(); enforcePlaybackIntent(); suppressSubtitles(); };
      window.titubeControl = {
        setPlaying(value) {
          isScrubbingPreview = false;
          clearTimeout(scrubThrottleTimer);
          scrubThrottleTimer = null;
          clearTimeout(scrubSafetyTimer);
          playing = Boolean(value);
          if (!playing) isWaitingForMedia = false;
          applyIntent();
          update();
        },
        seek(value) {
          isScrubbingPreview = false;
          clearTimeout(scrubThrottleTimer);
          scrubThrottleTimer = null;
          clearTimeout(scrubSafetyTimer);
          requestedSeek = Math.max(0, Number(value) || 0);
          lastKnownPosition = requestedSeek;
          applyIntent();
          update();
        },
        beginScrubPreview() {
          if (!video || inAd() || video.readyState < 1) return;
          clearTimeout(scrubThrottleTimer);
          scrubThrottleTimer = null;
          clearTimeout(scrubSafetyTimer);
          isScrubbingPreview = true;
          scrubOrigin = Number.isFinite(video.currentTime) ? video.currentTime : lastKnownPosition;
          scrubMoved = false;
          scrubInFlight = false;
          scrubPending = null;
          scrubLastTarget = null;
          scrubLastTime = 0;
          video.pause();
        },
        scrubPreview(value) {
          if (!isScrubbingPreview || !video || inAd()) return;
          scrubPending = Math.max(0, Number(value) || 0);
          dispatchScrubSeek();
        },
        endScrubPreview(value) {
          clearTimeout(scrubThrottleTimer);
          scrubThrottleTimer = null;
          clearTimeout(scrubSafetyTimer);
          const wasScrubbing = isScrubbingPreview;
          const moved = scrubMoved;
          const origin = scrubOrigin;
          isScrubbingPreview = false;
          scrubInFlight = false;
          scrubPending = null;
          scrubLastTarget = null;
          if (!wasScrubbing) {
            if (value != null) this.seek(value);
            return;
          }
          if (value != null) {
            requestedSeek = Math.max(0, Number(value) || 0);
            lastKnownPosition = requestedSeek;
          } else if (moved) {
            requestedSeek = Math.max(0, origin);
            lastKnownPosition = requestedSeek;
          }
          applyIntent();
          update();
        },
        setSpeed(value) { speed = value; applySpeed(); },
        setVolume(value) { volume = Math.min(1, Math.max(0, Number(value) || 0)); applyAudioLevel(); },
        setMuted(value) { userMuted = Boolean(value); applyAudioLevel(); },
        setSubtitlesEnabled,
        refreshAudio() { reportedAudio = undefined; if (!inAd()) publishAudio(); },
        selectAudioTrack(id) {
          if (!video || inAd()) return;
          try {
            if (id.startsWith("yt:")) {
              const track = youtubeTracks().find(track => `yt:${youtubeID(track)}` === id);
              if (track) moviePlayer().setAudioTrack(track, true);
            } else {
              const tracks = htmlTracks();
              if (tracks.some((track, index) => htmlID(track, index) === id)) {
                tracks.forEach((track, index) => { track.enabled = htmlID(track, index) === id; });
              }
            }
          } catch { return; }
          publishAudio();
        }
      };
      let scheduled = false;
      new MutationObserver(() => {
        if (scheduled) return;
        scheduled = true;
        requestAnimationFrame(() => { scheduled = false; reconcile(); });
      }).observe(document.documentElement, {subtree:true, childList:true, attributes:true, attributeFilter:["class"]});
      // A page that may not play its video (a sign-in or bot check, an unavailable video) never starts it:
      // say so at once instead of letting the startup timeout run out.
      const reportUnplayable = () => {
        const status = window.titubePlayability;
        if (!status || !status.status || status.status === "OK" || (video && !video.paused)) return;
        send("unplayable", { reason: typeof status.reason === "string" ? status.reason : "" });
      };
      reconcile();
      setInterval(() => { reconcile(); update(); reportUnplayable(); }, 500);
    })();
    """#
}

#if os(iOS) || os(macOS)
import WebKit
#if os(macOS)
import AppKit
#endif

@MainActor
public final class WebPlayerView: NSObject, WebPlaybackEngine {
    public let view: WKWebView
    public var onEvent: (@MainActor (WebPlaybackEvent) -> Void)?

    private var currentVideoID: String?
    private var navigation: WKNavigation?
    private var pendingLoad: Task<Void, Never>?
    private var startupTimeout: Task<Void, Never>?
    private var ruleListInstalled = false
    private var pageReady = false
    private var didRetryStartup = false
    private var desiredPlaying = false
    private var desiredSpeed: PlaybackSpeed = .normal
    private var desiredSubtitlesEnabled = true
    private var desiredVolume: Float = 1
    private var desiredMuted = false
    private var desiredPosition: TimeInterval = 0

    /// - Parameter dataStore: Where the player keeps cookies. Sharing the YouTube browser's store plays videos
    ///   signed in, which YouTube can require of a network it suspects of automated traffic.
    public init(dataStore: WKWebsiteDataStore = .nonPersistent()) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        #if os(iOS)
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = false
        #endif
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let content = configuration.userContentController
        content.addUserScript(WKUserScript(
            source: WebPlayerConfiguration.filterScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        content.addUserScript(WKUserScript(
            source: WebPlayerConfiguration.bridgeScript,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        #if os(iOS)
        view.isOpaque = false
        view.alpha = 0
        view.backgroundColor = .black
        view.scrollView.isScrollEnabled = false
        #elseif os(macOS)
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        view.alphaValue = 0
        #endif
        view.allowsBackForwardNavigationGestures = false
        view.navigationDelegate = self
        content.add(ScriptMessageProxy(owner: self), name: "titubePlayer")
    }

    private func setViewVisible(_ visible: Bool) {
        #if os(iOS)
        view.alpha = visible ? 1 : 0
        #elseif os(macOS)
        view.alphaValue = visible ? 1 : 0
        #endif
    }

    public func load(videoID: String, startAt seconds: TimeInterval, autoplay: Bool) {
        stop()
        guard WebPlayerConfiguration.watchURL(videoID: videoID, startAt: seconds, autoplay: autoplay) != nil else {
            onEvent?(.failed(String(localized: "This video address is invalid.")))
            return
        }
        currentVideoID = videoID
        didRetryStartup = false
        desiredPosition = seconds
        desiredPlaying = autoplay
        pendingLoad = Task { [weak self] in
            guard let self else { return }
            if !ruleListInstalled {
                if let rules = try? await WKContentRuleListStore.default().compileContentRuleList(
                    forIdentifier: "TiTubeContentFilterV1",
                    encodedContentRuleList: WebPlayerConfiguration.networkRules
                ), !ruleListInstalled {
                    view.configuration.userContentController.add(rules)
                    ruleListInstalled = true
                }
            }
            guard !Task.isCancelled, currentVideoID == videoID else { return }
            self.openWatchPage()
        }
    }

    private func openWatchPage() {
        guard let currentVideoID, let url = WebPlayerConfiguration.watchURL(
            videoID: currentVideoID, startAt: desiredPosition, autoplay: desiredPlaying
        ) else { return }
        pageReady = false
        setViewVisible(false)
        navigation = view.load(URLRequest(url: url))
        cancelStartupTimeout()
        startupTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            self?.retryStartupOrReportFailure()
        }
    }

    private func cancelStartupTimeout() {
        startupTimeout?.cancel()
        startupTimeout = nil
    }

    private func retryStartupOrReportFailure() {
        if startupTimeout != nil, !didRetryStartup {
            didRetryStartup = true
            openWatchPage()
            return
        }
        stop()
        onEvent?(.failed(String(localized: "YouTube cannot play this video in the fallback player.")))
    }

    public func setPlaying(_ isPlaying: Bool) {
        desiredPlaying = isPlaying
        guard currentVideoID != nil else { return }
        view.evaluateJavaScript("window.titubeControl?.setPlaying(\(isPlaying ? "true" : "false"))")
    }

    public func seek(to seconds: TimeInterval) {
        guard currentVideoID != nil, seconds.isFinite else { return }
        desiredPosition = max(0, seconds)
        view.evaluateJavaScript("window.titubeControl?.seek(\(desiredPosition))")
    }

    public func beginScrubPreview() {
        guard pageReady, currentVideoID != nil else { return }
        view.evaluateJavaScript("window.titubeControl?.beginScrubPreview()")
    }

    public func updateScrubPreview(to seconds: TimeInterval) {
        guard pageReady, currentVideoID != nil, seconds.isFinite else { return }
        let target = max(0, seconds)
        view.evaluateJavaScript("window.titubeControl?.scrubPreview(\(target))")
    }

    public func endScrubPreview(commitTo seconds: TimeInterval?) {
        guard pageReady, currentVideoID != nil else { return }
        if let seconds, seconds.isFinite {
            desiredPosition = max(0, seconds)
            view.evaluateJavaScript("window.titubeControl?.endScrubPreview(\(desiredPosition))")
        } else {
            view.evaluateJavaScript("window.titubeControl?.endScrubPreview(null)")
        }
    }

    public func setSpeed(_ speed: PlaybackSpeed) {
        desiredSpeed = speed
        guard currentVideoID != nil else { return }
        view.evaluateJavaScript("window.titubeControl?.setSpeed(\(speed.rawValue))")
    }

    public func setSubtitlesEnabled(_ enabled: Bool) {
        desiredSubtitlesEnabled = enabled
        guard pageReady else { return }
        view.evaluateJavaScript("window.titubeControl?.setSubtitlesEnabled(\(enabled))")
    }

    public func selectAudioTrack(id: String) {
        guard pageReady, let data = try? JSONEncoder().encode(id), let argument = String(data: data, encoding: .utf8)
        else { return }
        view.evaluateJavaScript("window.titubeControl?.selectAudioTrack(\(argument))")
    }

    public func setVolume(_ volume: Float) {
        desiredVolume = min(1, max(0, volume))
        guard pageReady else { return }
        view.evaluateJavaScript("window.titubeControl?.setVolume(\(desiredVolume))")
    }

    public func setMuted(_ muted: Bool) {
        desiredMuted = muted
        guard pageReady else { return }
        view.evaluateJavaScript("window.titubeControl?.setMuted(\(muted ? "true" : "false"))")
    }

    public func stop() {
        pendingLoad?.cancel()
        pendingLoad = nil
        cancelStartupTimeout()
        currentVideoID = nil
        navigation = nil
        pageReady = false
        setViewVisible(false)
        view.stopLoading()
        view.evaluateJavaScript("document.querySelectorAll('video').forEach(video => video.pause())")
        view.loadHTMLString("<html><body style='background:black'></body></html>", baseURL: nil)
    }

    fileprivate func receive(_ message: WKScriptMessage) {
        guard pageReady, message.frameInfo.isMainFrame,
              let currentVideoID, let body = message.body as? [String: Any],
              body["videoID"] as? String == currentVideoID,
              let kind = body["kind"] as? String
        else { return }
        switch kind {
        case "status":
            let position = body["position"] as? TimeInterval ?? 0
            let duration = body["duration"] as? TimeInterval ?? 0
            let playing = body["isPlaying"] as? Bool ?? false
            let buffering = body["isBuffering"] as? Bool ?? false
            setViewVisible(true)
            if duration > 0, !desiredPlaying || position >= desiredPosition + 0.25 {
                cancelStartupTimeout()
            }
            onEvent?(.status(position: position, duration: duration, isPlaying: playing, isBuffering: buffering))
        case "ended":
            cancelStartupTimeout()
            onEvent?(.ended)
        case "audioTracks":
            let values = body["tracks"] as? [[String: Any]] ?? []
            var ids = Set<String>()
            let tracks = values.compactMap { track -> AudioTrackOption? in
                guard let id = track["id"] as? String,
                      let title = track["title"] as? String,
                      ids.insert(id).inserted else { return nil }
                let rawLanguage = (track["language"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let languageCode = rawLanguage?.isEmpty == false ? rawLanguage : nil
                let isOriginal = track["isOriginal"] as? Bool ?? false
                return AudioTrackOption(
                    id: id,
                    title: title,
                    languageCode: languageCode,
                    isOriginal: isOriginal
                )
            }
            onEvent?(.audioTracks(tracks, selectedID: body["selectedID"] as? String))
        case "failed":
            retryStartupOrReportFailure()
        case "unplayable":
            let reason = (body["reason"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            stop()
            onEvent?(.failed(reason.isEmpty
                ? String(localized: "YouTube refused to play this video.")
                : String(localized: "YouTube refused to play this video: \(reason)")))
        default:
            break
        }
    }
}

extension WebPlayerView: WKNavigationDelegate {
    public func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard action.targetFrame?.isMainFrame != false, let url = action.request.url else { return .allow }
        if url.absoluteString == "about:blank" { return .allow }
        if WebPlayerConfiguration.isTrafficBlockPage(url) {
            if currentVideoID != nil {
                stop()
                onEvent?(.failed(String(
                    localized: "YouTube is blocking this network for now. Try again later or on another network."
                )))
            }
            return .cancel
        }
        guard url.scheme == "https", let host = url.host,
              host == "youtube.com" || host.hasSuffix(".youtube.com")
        else { return .cancel }
        if action.navigationType == .linkActivated, url.path != "/watch" { return .cancel }
        return .allow
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard navigation === self.navigation, currentVideoID != nil else { return }
        pageReady = true
        setSubtitlesEnabled(desiredSubtitlesEnabled)
        setVolume(desiredVolume)
        setMuted(desiredMuted)
        setPlaying(desiredPlaying)
        setSpeed(desiredSpeed)
        view.evaluateJavaScript("window.titubeControl?.refreshAudio()")
        if desiredPosition > 0 { seek(to: desiredPosition) }
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        reportNavigationError(navigation, error)
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        reportNavigationError(navigation, error)
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard currentVideoID != nil else { return }
        retryStartupOrReportFailure()
    }

    private func reportNavigationError(_ navigation: WKNavigation?, _ error: Error) {
        guard let navigation, navigation === self.navigation, currentVideoID != nil,
              (error as NSError).code != NSURLErrorCancelled else { return }
        retryStartupOrReportFailure()
    }
}

@MainActor
private final class ScriptMessageProxy: NSObject, WKScriptMessageHandler {
    private weak var owner: WebPlayerView?

    init(owner: WebPlayerView) {
        self.owner = owner
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        owner?.receive(message)
    }
}
#endif
