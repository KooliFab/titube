import Core
import Foundation
import OSLog
import WebKit

/// Silently reports watched videos and watchtime progress to YouTube using the authenticated
/// `WKWebView` session from `YouTubeHomeView` (no secondary `<video>` element, zero audio/PiP conflict).
@MainActor
final class YouTubeWatchReporter {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "org.titube.app", category: "YouTubeWatchReporter")
    private static let minimumWatchSecondsBeforeReport: TimeInterval = 5
    private static let watchtimeInterval: TimeInterval = 30

    private struct Session {
        let videoID: String
        var segmentStartPosition: TimeInterval
        var lastPosition: TimeInterval
        var duration: TimeInterval
        var accumulatedPlayTime: TimeInterval = 0
        var playbackReported = false
        var lastWatchtimeReportAt: ContinuousClock.Instant?
    }

    private var session: Session?
    private var lastTickAt: ContinuousClock.Instant?

    func handleStateChange(
        video: VideoSummary?,
        position: TimeInterval,
        duration: TimeInterval,
        isPlaying: Bool,
        enabled: Bool,
        webView: WKWebView?
    ) {
        let safePos = position.isFinite ? max(0, position) : 0
        let safeDur = duration.isFinite ? max(0, duration) : 0

        if let current = session, current.videoID != video?.id {
            flushFinalIfNeeded(session: current, enabled: enabled, webView: webView)
            session = nil
            lastTickAt = nil
        }

        guard let video, YouTubeID.isValidVideo(video.id) else {
            lastTickAt = nil
            return
        }

        if session == nil {
            session = Session(
                videoID: video.id,
                segmentStartPosition: safePos,
                lastPosition: safePos,
                duration: safeDur
            )
        }

        if isPlaying {
            lastTickAt = .now
            session?.lastPosition = safePos
            if safeDur > 0 { session?.duration = safeDur }
        } else {
            accumulateElapsedIfNeeded(currentPosition: safePos, duration: safeDur)
            lastTickAt = nil
            if let active = session, active.playbackReported {
                flushFinalIfNeeded(session: active, enabled: enabled, webView: webView)
                session?.segmentStartPosition = safePos
                session?.lastWatchtimeReportAt = .now
            }
        }
    }

    func tick(
        video: VideoSummary?,
        position: TimeInterval,
        duration: TimeInterval,
        isPlaying: Bool,
        enabled: Bool,
        webView: WKWebView?
    ) {
        guard enabled, isPlaying, let video, YouTubeID.isValidVideo(video.id), let webView else { return }
        let safePos = position.isFinite ? max(0, position) : 0
        let safeDur = duration.isFinite ? max(0, duration) : 0

        if session?.videoID != video.id {
            handleStateChange(
                video: video,
                position: safePos,
                duration: safeDur,
                isPlaying: true,
                enabled: enabled,
                webView: webView
            )
        }

        accumulateElapsedIfNeeded(currentPosition: safePos, duration: safeDur)
        guard var active = session else { return }

        if !active.playbackReported, active.accumulatedPlayTime >= Self.minimumWatchSecondsBeforeReport {
            active.playbackReported = true
            active.lastWatchtimeReportAt = .now
            session = active
            sendPing(
                kind: "playback",
                videoID: active.videoID,
                startPosition: active.segmentStartPosition,
                endPosition: active.lastPosition,
                duration: active.duration,
                state: "playing",
                isFinal: false,
                webView: webView
            )
            return
        }

        if active.playbackReported {
            let elapsedSinceLast = active.lastWatchtimeReportAt?.duration(to: .now) ?? .seconds(Int(Self.watchtimeInterval))
            if elapsedSinceLast >= .seconds(Int(Self.watchtimeInterval)) {
                let startPos = active.segmentStartPosition
                let endPos = active.lastPosition
                active.segmentStartPosition = endPos
                active.lastWatchtimeReportAt = .now
                session = active
                sendPing(
                    kind: "watchtime",
                    videoID: active.videoID,
                    startPosition: startPos,
                    endPosition: endPos,
                    duration: active.duration,
                    state: "playing",
                    isFinal: false,
                    webView: webView
                )
            }
        }
    }

    private func accumulateElapsedIfNeeded(currentPosition: TimeInterval, duration: TimeInterval) {
        guard var active = session else { return }
        if let lastTickAt {
            let delta = lastTickAt.duration(to: .now)
            let seconds = Double(delta.components.seconds) + Double(delta.components.attoseconds) / 1e18
            if seconds > 0, seconds < 30 {
                active.accumulatedPlayTime += seconds
            }
        }
        lastTickAt = .now
        active.lastPosition = currentPosition
        if duration > 0 { active.duration = duration }
        session = active
    }

    private func flushFinalIfNeeded(session: Session, enabled: Bool, webView: WKWebView?) {
        guard enabled, let webView, session.playbackReported || session.accumulatedPlayTime >= Self.minimumWatchSecondsBeforeReport else {
            return
        }
        sendPing(
            kind: "watchtime",
            videoID: session.videoID,
            startPosition: session.segmentStartPosition,
            endPosition: session.lastPosition,
            duration: session.duration,
            state: "paused",
            isFinal: true,
            webView: webView
        )
    }

    private func sendPing(
        kind: String,
        videoID: String,
        startPosition: TimeInterval,
        endPosition: TimeInterval,
        duration: TimeInterval,
        state: String,
        isFinal: Bool,
        webView: WKWebView
    ) {
        let arguments: [String: Any] = [
            "kind": kind,
            "videoID": videoID,
            "startPos": max(0, startPosition),
            "endPos": max(0, endPosition),
            "duration": max(0, duration),
            "state": state,
            "isFinal": isFinal
        ]

        Task { @MainActor in
            do {
                _ = try await webView.callAsyncJavaScript(
                    Self.reportScript,
                    arguments: arguments,
                    in: nil,
                    contentWorld: .page
                )
            } catch {
                Self.logger.debug("Watch reporter skipped for \(videoID, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static let reportScript = #"""
    if (!["youtube.com", "www.youtube.com", "m.youtube.com"].includes(location.hostname)) {
      return { status: "wrong_host" };
    }
    const ytcfg = window.ytcfg;
    if (!ytcfg || typeof ytcfg.get !== "function" || ytcfg.get("LOGGED_IN") !== true) {
      return { status: "logged_out" };
    }

    function readCookie(name) {
      const prefix = name + "=";
      for (const part of document.cookie.split(";")) {
        const trimmed = part.trim();
        if (trimmed.startsWith(prefix)) return trimmed.slice(prefix.length);
      }
      return null;
    }

    async function makeAuthHeader() {
      const sapisid = readCookie("SAPISID") || readCookie("__Secure-3PAPISID") || readCookie("__Secure-1PAPISID");
      if (!sapisid || !crypto?.subtle) return null;
      const ts = Math.floor(Date.now() / 1000);
      const raw = `${ts} ${sapisid} ${location.origin}`;
      const bytes = new TextEncoder().encode(raw);
      const digest = await crypto.subtle.digest("SHA-1", bytes);
      const hex = Array.from(new Uint8Array(digest)).map(b => b.toString(16).padStart(2, "0")).join("");
      return `SAPISIDHASH ${ts}_${hex}`;
    }

    function makeCPN() {
      const chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
      const random = new Uint8Array(16);
      crypto.getRandomValues(random);
      let out = "";
      for (let i = 0; i < random.length; i++) out += chars[random[i] % chars.length];
      return out;
    }

    const cache = (window.__titubeWatchTracking = window.__titubeWatchTracking || Object.create(null));
    let entry = cache[videoID];

    if (!entry) {
      const apiKey = ytcfg.get("INNERTUBE_API_KEY");
      const context = ytcfg.get("INNERTUBE_CONTEXT");
      if (!apiKey || !context) return { status: "missing_config" };

      const headers = {
        "Content-Type": "application/json",
        "X-Origin": location.origin,
        "X-Goog-AuthUser": String(ytcfg.get("SESSION_INDEX") ?? 0)
      };
      const auth = await makeAuthHeader();
      if (auth) headers["Authorization"] = auth;
      const pageId = ytcfg.get("DELEGATED_SESSION_ID");
      if (pageId) headers["X-Goog-PageId"] = String(pageId);
      const visitorData = ytcfg.get("VISITOR_DATA") || context?.client?.visitorData;
      if (visitorData) headers["X-Goog-Visitor-Id"] = String(visitorData);

      const response = await fetch(`${location.origin}/youtubei/v1/player?key=${encodeURIComponent(apiKey)}&prettyPrint=false`, {
        method: "POST",
        credentials: "include",
        headers,
        body: JSON.stringify({
          context,
          videoId: videoID,
          contentCheckOk: true,
          racyCheckOk: true
        })
      });
      if (!response.ok) return { status: "player_error", code: response.status };
      const data = await response.json();
      const tracking = data?.playbackTracking;
      const playbackBase = tracking?.videostatsPlaybackUrl?.baseUrl;
      const watchtimeBase = tracking?.videostatsWatchtimeUrl?.baseUrl;
      if (!playbackBase && !watchtimeBase) return { status: "no_tracking" };

      entry = {
        playbackBase,
        watchtimeBase,
        cpn: makeCPN(),
        createdAt: Date.now(),
        lengthSeconds: Number(data?.videoDetails?.lengthSeconds) || duration || 0,
        clientName: context?.client?.clientName || "WEB",
        clientVersion: context?.client?.clientVersion || ""
      };
      cache[videoID] = entry;
    }

    const rawBase = kind === "playback" ? (entry.playbackBase || entry.watchtimeBase) : (entry.watchtimeBase || entry.playbackBase);
    if (!rawBase) return { status: "missing_url" };

    const target = new URL(rawBase, location.origin);
    target.protocol = "https:";
    target.hostname = location.hostname;

    const rt = Math.max(1, ((Date.now() - entry.createdAt) / 1000)).toFixed(3);
    const len = (duration > 0 ? duration : entry.lengthSeconds).toFixed(3);
    const st = Math.max(0, Number(startPos) || 0).toFixed(3);
    const et = Math.max(Number(st), Number(endPos) || 0).toFixed(3);

    target.searchParams.set("cpn", entry.cpn);
    target.searchParams.set("ver", "2");
    target.searchParams.set("ns", "yt");
    target.searchParams.set("c", entry.clientName);
    if (entry.clientVersion) target.searchParams.set("cver", entry.clientVersion);
    target.searchParams.set("cmt", et);
    target.searchParams.set("len", len);
    target.searchParams.set("rt", rt);
    target.searchParams.set("rtn", rt);
    target.searchParams.set("state", state);
    target.searchParams.set("volume", "100");
    target.searchParams.set("muted", "0");
    target.searchParams.set("final", isFinal ? "1" : "0");

    if (kind === "watchtime") {
      target.searchParams.set("st", st);
      target.searchParams.set("et", et);
    }

    await fetch(target.toString(), {
      method: "GET",
      credentials: "include",
      keepalive: true
    });
    return { status: "ok", kind };
    """#
}
