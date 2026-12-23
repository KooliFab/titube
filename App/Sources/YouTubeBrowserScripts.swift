import Foundation
import WebKit
import YTData

/// Only the isolated feed script can request a title. Never accept a URL from the page.
@MainActor
private final class VideoTitleHandler: NSObject, WKScriptMessageHandlerWithReply {
    func userContentController(
        _ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
        replyHandler: @escaping @MainActor (Any?, String?) -> Void
    ) {
        guard message.frameInfo.isMainFrame, SharedVideoLink.isYouTubeBrowserHost(message.frameInfo.securityOrigin.host),
              let id = message.body as? String else { return replyHandler(nil, nil) }
        Task { replyHandler(await YouTubeVideoTitles.shared.title(for: id), nil) }
    }
}

/// Content filtering rules, CSS cleanup, and JS link-interception scripts for YouTube feed browsing.
@MainActor
enum YouTubeBrowserScripts {
    static let profile = UUID(uuidString: "073F26C6-BC04-44AB-BDFD-E293FF46FB24")!
    static let world = WKContentWorld.world(name: "TiTubeVideoLinks")
    static let handler = "selectedVideo"
    static let actionsHandler = "titubeVideoActions"
    static let watchLaterHandler = "watchLaterVideo"

    static let networkAdRules = #"""
    [
      {"trigger":{"url-filter":"^https?://([^/]+\\.)?doubleclick\\.net/"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https?://([^/]+\\.)?googlesyndication\\.com/"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^https?://([^/]+\\.)?googleadservices\\.com/"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"/pagead/","if-domain":["*youtube.com"]},"action":{"type":"block"}},
      {"trigger":{"url-filter":"/api/stats/ads","if-domain":["*youtube.com"]},"action":{"type":"block"}},
      {"trigger":{"url-filter":"/ptracking","if-domain":["*youtube.com"]},"action":{"type":"block"}}
    ]
    """#

    static let homeCleanupScript = #"""
    (() => {
      if (!["youtube.com", "www.youtube.com", "m.youtube.com"].includes(location.hostname)) return;
      const css = `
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
        ytd-ad-slot-renderer,
        ytd-in-feed-ad-layout-renderer,
        ytd-banner-promo-renderer,
        ytd-mealbar-promo-renderer,
        ytd-statement-banner-renderer,
        ytd-promoted-sparkles-web-renderer,
        ytd-promoted-sparkles-text-search-renderer,
        ytd-display-ad-renderer,
        ytd-companion-slot-renderer,
        ytd-merch-shelf-renderer,
        #masthead-ad,
        #player-ads,
        #inline-preview-player,
        ytd-rich-item-renderer:has(ytd-ad-slot-renderer),
        .open-app-button,
        a[href^="intent://"],
        a[href^="vnd.youtube"] {
          display: none !important;
          height: 0 !important;
          min-height: 0 !important;
          visibility: hidden !important;
        }
        body, ytm-app {
          padding-bottom: 0 !important;
          margin-bottom: 0 !important;
        }
      `;
      const inject = () => {
        if (document.getElementById("titube-home-cleanup")) return;
        const style = document.createElement("style");
        style.id = "titube-home-cleanup";
        style.textContent = css;
        (document.head || document.documentElement).appendChild(style);
      };
      inject();
      document.addEventListener("DOMContentLoaded", inject, { once: true });
    })();
    """#

    static let linkListener = #"""
    (() => {
      const allowedHosts = new Set(["youtube.com", "www.youtube.com", "m.youtube.com"]);
      if (!allowedHosts.has(location.hostname)) return;
      const cardTags = new Set([
        "ytd-rich-item-renderer",
        "ytd-rich-grid-media",
        "ytd-video-renderer",
        "ytd-grid-video-renderer",
        "ytd-compact-video-renderer",
        "ytd-playlist-video-renderer",
        "yt-lockup-view-model",
        "ytm-rich-item-renderer",
        "ytm-video-with-context-renderer",
        "ytm-compact-video-renderer",
        "ytm-media-item",
        "ytm-playlist-video-renderer",
        "ytm-shorts-lockup-view-model",
        "ytm-shorts-lockup-view-model-v2",
        "ytm-reel-item-renderer"
      ]);
      const popupTags = new Set([
        "tp-yt-iron-dropdown",
        "ytd-popup-container",
        "ytd-menu-popup-renderer",
        "yt-sheet-view-model",
        "yt-list-view-model",
        "bottom-sheet-container",
        "ytm-bottom-sheet-renderer",
        "tp-yt-paper-dialog"
      ]);
      const interactiveTags = new Set([
        "ytd-thumbnail-overlay-toggle-button-renderer",
        "yt-thumbnail-hover-overlay-toggle-actions-view-model",
        "ytd-menu-service-item-renderer",
        "ytd-menu-navigation-item-renderer",
        "yt-list-item-view-model",
        "ytm-menu-item",
        "tp-yt-paper-item",
        "toggle-button-view-model",
        "button-view-model",
        "button"
      ]);
      const watchLaterPhrases = [
        "regarder plus tard",
        "watch later",
        "ver mas tarde",
        "spater ansehen",
        "guarda piu tardi",
        "assistir mais tarde"
      ];
      const removeKeywords = ["retirer", "supprimer", "enlever", "remove", "delete"];
      const addedKeywords = ["enregistre", "ajoute", "added", "saved"];

      let lastCardVideo = null;
      let lastPostedKey = "";
      let lastPostedAt = 0;

      function normalizeText(value) {
        if (!value) return "";
        return String(value)
          .normalize("NFD")
          .replace(/[\u0300-\u036f]/g, "")
          .replace(/[’‘`]/g, "'")
          .replace(/\s+/g, " ")
          .trim()
          .toLowerCase();
      }

      function extractVideoIDFromURL(raw) {
        if (!raw) return null;
        let url;
        try { url = new URL(raw, location.origin); } catch { return null; }
        if (url.protocol !== "https:" || url.username || url.password || url.port) return null;
        let id = null;
        if (url.hostname === "youtu.be") {
          id = url.pathname.slice(1).replace(/\/$/, "");
        } else if (allowedHosts.has(url.hostname)) {
          if (url.pathname === "/watch") {
            id = url.searchParams.get("v");
          } else {
            const parts = url.pathname.split("/").filter(Boolean);
            if (parts.length === 2 && (parts[0] === "shorts" || parts[0] === "live")) {
              id = parts[1];
            }
          }
        }
        return (id && /^[a-zA-Z0-9_-]{11}$/.test(id)) ? id : null;
      }

      function extractVideoIDFromImage(src) {
        if (!src) return null;
        const match = String(src).match(/\/vi(?:_webp)?\/([a-zA-Z0-9_-]{11})\//);
        return match ? match[1] : null;
      }

      function isInsidePopup(path) {
        for (const node of path) {
          if (!(node instanceof Element)) continue;
          const tag = node.tagName.toLowerCase();
          if (popupTags.has(tag)) return true;
          const role = node.getAttribute("role");
          if (role === "menu" || role === "dialog" || role === "listbox") return true;
        }
        return false;
      }

      function findCardElement(path) {
        for (const node of path) {
          if (!(node instanceof Element)) continue;
          const tag = node.tagName.toLowerCase();
          if (cardTags.has(tag) || node.hasAttribute("data-video-id")) {
            return node;
          }
        }
        for (let i = 0; i < path.length && i < 12; i++) {
          const node = path[i];
          if (!(node instanceof Element)) continue;
          const tag = node.tagName.toLowerCase();
          if (tag === "body" || tag === "html" || tag === "ytd-app" || tag === "ytm-app" || popupTags.has(tag)) {
            break;
          }
          const anchors = node.querySelectorAll('a[href*="/watch"], a[href*="/shorts/"], a[href*="/live/"], a[href*="youtu.be/"]');
          if (!anchors.length) continue;
          const ids = new Set();
          for (const a of anchors) {
            const id = extractVideoIDFromURL(a.href);
            if (id) ids.add(id);
            if (ids.size > 1) break;
          }
          if (ids.size === 1) return node;
        }
        return null;
      }

      function firstText(root, selectors) {
        for (const selector of selectors) {
          const el = root.querySelector(selector);
          const text = el?.textContent?.replace(/\s+/g, " ").trim();
          if (text) return text;
        }
        return "";
      }

      function extractCardVideo(card) {
        if (!card) return null;
        let videoID = card.getAttribute("data-video-id");
        if (!videoID || !/^[a-zA-Z0-9_-]{11}$/.test(videoID)) {
          videoID = null;
          const anchors = card.querySelectorAll('a[href*="/watch"], a[href*="/shorts/"], a[href*="/live/"], a[href*="youtu.be/"]');
          for (const a of anchors) {
            const candidate = extractVideoIDFromURL(a.href);
            if (candidate) { videoID = candidate; break; }
          }
        }
        let thumbnailURL = "";
        const images = card.querySelectorAll("img");
        for (const img of images) {
          const src = img.currentSrc || img.src || "";
          if (!videoID) {
            const fromImg = extractVideoIDFromImage(src);
            if (fromImg) videoID = fromImg;
          }
          if (!thumbnailURL && src.startsWith("https://") && src.includes("ytimg.com")) {
            thumbnailURL = src;
          }
        }
        if (!videoID) return null;

        let title = firstText(card, [
          "#video-title",
          "a#video-title-link",
          ".yt-lockup-metadata-view-model__title",
          ".yt-lockup-metadata-view-model-wiz__title",
          ".media-item-headline",
          "h3 a",
          "h3",
          "h4"
        ]);
        if (!title) {
          const titleLink = card.querySelector('a[title][href*="/watch"], a[title][href*="/shorts/"], a[title][href*="/live/"]');
          title = titleLink?.getAttribute("title")?.replace(/\s+/g, " ").trim() || "";
        }

        const channelName = firstText(card, [
          "ytd-channel-name a",
          "ytd-channel-name",
          "#channel-name a",
          "#channel-name",
          ".ytm-badge-and-byline-item-byline",
          ".yt-content-metadata-view-model__metadata-text",
          ".yt-content-metadata-view-model-wiz__metadata-text",
          'a[href^="/@"]',
          'a[href^="/channel/"]'
        ]);

        let channelID = "";
        const channelLink = card.querySelector('a[href*="/channel/UC"]');
        if (channelLink) {
          const match = channelLink.href.match(/\/channel\/(UC[a-zA-Z0-9_-]{22})/);
          if (match) channelID = match[1];
        }

        let durationText = "";
        const durationCandidates = card.querySelectorAll(
          "ytd-thumbnail-overlay-time-status-renderer, ytm-thumbnail-overlay-time-status-renderer, badge-shape, .badge-shape-wiz__text, .yt-badge-shape__text"
        );
        for (const el of durationCandidates) {
          const text = (el.textContent || "").trim();
          if (/^\d{1,2}:\d{2}(?::\d{2})?$/.test(text)) {
            durationText = text;
            break;
          }
        }

        return {
          videoID,
          title,
          channelID,
          channelName,
          thumbnailURL,
          durationText,
          capturedAt: Date.now()
        };
      }

      function detectWatchLaterControl(path) {
        for (const node of path) {
          if (node instanceof HTMLAnchorElement && node.href) {
            if (node.href.includes("/playlist") || node.href.includes("list=WL")) {
              return null;
            }
          }
        }

        for (const node of path) {
          if (!(node instanceof Element)) continue;
          const tag = node.tagName.toLowerCase();
          const role = node.getAttribute("role");
          const isCandidate = interactiveTags.has(tag)
            || role === "menuitem"
            || role === "button"
            || node.hasAttribute("data-titube-watch-later");
          if (!isCandidate) continue;

          const innerButton = node.querySelector?.("button[aria-label], [aria-pressed]");
          const labels = [
            node.getAttribute("data-titube-watch-later"),
            node.getAttribute("aria-label"),
            node.getAttribute("title"),
            innerButton?.getAttribute("aria-label"),
            innerButton?.getAttribute("title")
          ];
          const rawText = (node.textContent || "").replace(/\s+/g, " ").trim();
          if (rawText.length > 0 && rawText.length <= 120) {
            labels.push(rawText);
          }

          const normalizedLabels = labels.map(normalizeText).filter(Boolean);
          const isHoverToggle = tag === "ytd-thumbnail-overlay-toggle-button-renderer"
            || tag === "yt-thumbnail-hover-overlay-toggle-actions-view-model"
            || tag === "toggle-button-view-model";

          const matchesWatchLater = normalizedLabels.some(text =>
            watchLaterPhrases.some(phrase => text.includes(phrase))
          );
          const isToggledState = node.hasAttribute("toggled")
            || node.getAttribute("aria-pressed") === "true"
            || innerButton?.getAttribute("aria-pressed") === "true";
          const matchesHoverAdded = isHoverToggle && isToggledState && normalizedLabels.some(text =>
            addedKeywords.some(word => text.includes(word))
          );

          if (!matchesWatchLater && !matchesHoverAdded) continue;

          const isRemoveAction = normalizedLabels.some(text =>
            removeKeywords.some(word => text.includes(word))
          );
          const saved = !(isRemoveAction || (isHoverToggle && isToggledState));
          return { element: node, saved, isHoverToggle };
        }
        return null;
      }

      function rememberCardFromEvent(event) {
        if (!event.isTrusted || !allowedHosts.has(location.hostname)) return;
        const path = event.composedPath();
        if (isInsidePopup(path)) return;
        const card = findCardElement(path);
        const video = extractCardVideo(card);
        if (video) {
          lastCardVideo = video;
        }
      }

      const cardSelector = [...cardTags, "[data-video-id]"].join(",");
      const titleHandler = window.webkit?.messageHandlers?.titubeOriginalTitle;
      const titleRequests = new WeakMap();
      const visible = new WeakSet();
      function titleNode(card) {
        const heading = card.querySelector('#video-title, #video-title-link, .media-item-headline, ' +
          '.yt-lockup-metadata-view-model__title, .yt-lockup-metadata-view-model-wiz__title, ' +
          '.shortsLockupViewModelHostMetadataTitle, h3, h4');
        if (!heading) return null;
        return heading.querySelector('a .yt-core-attributed-string, .yt-core-attributed-string, a') || heading;
      }
      async function refreshTitle(card) {
        if (!visible.has(card) || !card.isConnected) return;
        const node = titleNode(card);
        const id = node && extractCardVideo(card)?.videoID;
        if (!id || !node.textContent.trim()) return;
        const previous = titleRequests.get(card);
        if (previous?.id === id && previous.node === node && previous.text === node.textContent) return;
        const request = { id, node, text: node.textContent };
        titleRequests.set(card, request);
        let title;
        try { title = await titleHandler.postMessage(id); } catch { return; }
        if (!title || !card.isConnected || titleRequests.get(card) !== request ||
            extractCardVideo(card)?.videoID !== id || titleNode(card) !== node) return;
        const old = node.textContent.trim();
        if (!old || old === title) return;
        // Preserve the link, menu controls and their event listeners on recycled feed cards.
        for (const el of [node, node.closest("a"), node.closest("h3,h4"), card]) {
          for (const name of ["title", "aria-label"]) {
            const value = el?.getAttribute(name);
            if (value?.includes(old)) el.setAttribute(name, value.replace(old, () => title));
          }
        }
        if (node.querySelector("a,button,img,svg")) return;
        request.text = title;
        node.textContent = title;
      }
      const observer = titleHandler && new IntersectionObserver(entries => {
        for (const { target, isIntersecting } of entries) {
          if (isIntersecting) { visible.add(target); refreshTitle(target); }
          else visible.delete(target);
        }
      });
      function installMenu(card) {
        if (!card.isConnected || card.parentElement?.closest(cardSelector)) return;
        if (observer) { observer.observe(card); refreshTitle(card); }
        if (card.querySelector(".titube-video-actions") || !extractCardVideo(card)) return;
        const button = document.createElement("button");
        button.type = "button";
        button.className = "titube-video-actions";
        button.setAttribute("aria-label", "TiTube Actions");
        button.title = "TiTube Actions";
        button.textContent = "•••";
        button.style.cssText = "position:absolute;top:5px;left:5px;z-index:4;color:white;background:#171719e8;border:0;border-radius:12px;min-width:44px;min-height:44px;font:bold 16px system-ui;cursor:pointer";
        if (getComputedStyle(card).position === "static") card.style.position = "relative";
        card.appendChild(button);
      }
      function outerCard(root) {
        let parent = root.closest(cardSelector);
        while (parent?.parentElement?.closest(cardSelector)) parent = parent.parentElement.closest(cardSelector);
        return parent;
      }
      function inspect(root) {
        if (!(root instanceof Element) || root.matches(".titube-video-actions")) return;
        const parent = outerCard(root);
        if (parent) installMenu(parent);
        root.querySelectorAll(cardSelector).forEach(installMenu);
      }
      function observeCards() {
        inspect(document.documentElement);
        new MutationObserver(changes => {
          for (const change of changes) {
            for (const node of change.addedNodes) inspect(node);
            const el = change.target instanceof Element ? change.target : change.target.parentElement;
            const card = el && outerCard(el);
            if (observer && card) refreshTitle(card);
          }
        }).observe(document.documentElement, { childList: true, subtree: true, characterData: true,
          attributeFilter: ["href", "data-video-id"] });
      }
      if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", observeCards, { once: true });
      else observeCards();

      document.addEventListener("pointerdown", rememberCardFromEvent, true);

      document.addEventListener("click", event => {
        if (!event.isTrusted || event.button !== 0 || event.ctrlKey || event.metaKey ||
            !allowedHosts.has(location.hostname)) return;
        const path = event.composedPath();
        const menu = path.find(node => node instanceof Element && node.matches(".titube-video-actions"));
        if (menu) {
          event.preventDefault();
          event.stopImmediatePropagation();
          const video = extractCardVideo(menu.closest(cardSelector));
          if (video) window.webkit.messageHandlers.titubeVideoActions.postMessage(video);
          return;
        }
        const inPopup = isInsidePopup(path);
        const directCard = inPopup ? null : findCardElement(path);
        const directVideo = extractCardVideo(directCard);
        if (directVideo) {
          lastCardVideo = directVideo;
        }

        const watchLater = detectWatchLaterControl(path);
        if (watchLater) {
          const targetVideo = directVideo
            || (lastCardVideo && (Date.now() - lastCardVideo.capturedAt < 30000) ? lastCardVideo : null);
          if (targetVideo) {
            const key = `${targetVideo.videoID}:${watchLater.saved}`;
            const now = Date.now();
            if (key !== lastPostedKey || now - lastPostedAt > 500) {
              lastPostedKey = key;
              lastPostedAt = now;
              window.webkit.messageHandlers.watchLaterVideo.postMessage({
                videoID: targetVideo.videoID,
                title: targetVideo.title,
                channelID: targetVideo.channelID,
                channelName: targetVideo.channelName,
                thumbnailURL: targetVideo.thumbnailURL,
                durationText: targetVideo.durationText,
                saved: watchLater.saved
              });
            }
          }
          const insideVideoAnchor = path.some(node =>
            node instanceof HTMLAnchorElement && extractVideoIDFromURL(node.href) !== null
          );
          if (insideVideoAnchor) {
            event.preventDefault();
          }
          return;
        }

        const anchor = path.find(node => node instanceof HTMLAnchorElement && node.href);
        if (!anchor) return;
        if (!extractVideoIDFromURL(anchor.href)) return;
        event.preventDefault();
        event.stopImmediatePropagation();
        window.webkit.messageHandlers.selectedVideo.postMessage(anchor.href);
      }, true);
    })();
    """#

    /// Fetches all channels & Brand Accounts available on the currently signed-in YouTube web session.
    static let fetchAccountsScript = #"""
    if (!["youtube.com", "www.youtube.com", "m.youtube.com"].includes(location.hostname)) {
      return { status: "wrong_host" };
    }
    const ytcfg = window.ytcfg;
    if (!ytcfg || typeof ytcfg.get !== "function") {
      return { status: "no_config" };
    }

    function readCookie(name) {
      const prefix = name + "=";
      for (const part of document.cookie.split(";")) {
        const trimmed = part.trim();
        if (trimmed.startsWith(prefix)) return trimmed.slice(prefix.length);
      }
      return null;
    }

    const loggedInRaw = ytcfg.get("LOGGED_IN");
    const hasSapisid = Boolean(
      readCookie("SAPISID") || readCookie("__Secure-3PAPISID") || readCookie("__Secure-1PAPISID")
    );
    const hasDelegated = Boolean(ytcfg.get("DELEGATED_SESSION_ID"));
    if (loggedInRaw !== true && !hasSapisid && !hasDelegated) {
      return {
        status: "signed_out",
        origin: location.origin,
        loggedInType: typeof loggedInRaw,
        hasSapisid,
        hasDelegated
      };
    }

    const apiKey = ytcfg.get("INNERTUBE_API_KEY");
    const context = ytcfg.get("INNERTUBE_CONTEXT");
    if (!apiKey || !context) {
      return { status: "missing_config", origin: location.origin };
    }

    async function sha1Hex(input) {
      const bytes = new TextEncoder().encode(input);
      const digest = await crypto.subtle.digest("SHA-1", bytes);
      return Array.from(new Uint8Array(digest))
        .map(b => b.toString(16).padStart(2, "0"))
        .join("");
    }

    async function makeAuthHeader() {
      if (!crypto?.subtle) return null;
      const ts = Math.floor(Date.now() / 1000);
      const parts = [];
      const sapisid = readCookie("SAPISID") || readCookie("__Secure-3PAPISID") || readCookie("__Secure-1PAPISID");
      if (sapisid) {
        parts.push(`SAPISIDHASH ${ts}_${await sha1Hex(`${ts} ${sapisid} ${location.origin}`)}`);
      }
      const p1 = readCookie("__Secure-1PAPISID");
      if (p1) {
        parts.push(`SAPISID1PHASH ${ts}_${await sha1Hex(`${ts} ${p1} ${location.origin}`)}`);
      }
      const p3 = readCookie("__Secure-3PAPISID");
      if (p3) {
        parts.push(`SAPISID3PHASH ${ts}_${await sha1Hex(`${ts} ${p3} ${location.origin}`)}`);
      }
      return parts.length ? parts.join(" ") : null;
    }

    const rawSessionIndex = Number(ytcfg.get("SESSION_INDEX") ?? 0);
    const sessionIndex = Number.isFinite(rawSessionIndex) && rawSessionIndex >= 0 ? rawSessionIndex : 0;

    const headers = {
      "Content-Type": "application/json",
      "X-Origin": location.origin,
      "X-Goog-AuthUser": String(sessionIndex)
    };
    const auth = await makeAuthHeader();
    if (auth) headers["Authorization"] = auth;
    const pageId = ytcfg.get("DELEGATED_SESSION_ID");
    if (pageId) headers["X-Goog-PageId"] = String(pageId);
    const visitorData = ytcfg.get("VISITOR_DATA") || context?.client?.visitorData;
    if (visitorData) headers["X-Goog-Visitor-Id"] = String(visitorData);

    const endpoint = `${location.origin}/youtubei/v1/account/accounts_list?key=${encodeURIComponent(apiKey)}&prettyPrint=false`;

    async function requestAccounts(requestContext, clientNameHeader) {
      const reqHeaders = { ...headers };
      if (clientNameHeader) {
        reqHeaders["X-YouTube-Client-Name"] = String(clientNameHeader);
      }
      if (requestContext?.client?.clientVersion) {
        reqHeaders["X-YouTube-Client-Version"] = String(requestContext.client.clientVersion);
      }
      const response = await fetch(endpoint, {
        method: "POST",
        credentials: "include",
        headers: reqHeaders,
        body: JSON.stringify({ context: requestContext })
      });
      if (!response.ok) return { ok: false, code: response.status, text: "" };
      return { ok: true, code: response.status, text: await response.text() };
    }

    const nativeClientId = ytcfg.get("INNERTUBE_CONTEXT_CLIENT_NAME");
    let result = await requestAccounts(context, nativeClientId);
    if (!result.ok || !result.text.includes("accountItem")) {
      const webContext = {
        ...context,
        client: {
          ...(context.client || {}),
          clientName: "WEB",
          clientVersion: "2.20260101.01.00"
        }
      };
      const fallback = await requestAccounts(webContext, "1");
      if (fallback.ok && fallback.text.includes("accountItem")) {
        result = fallback;
      }
    }

    if (!result.ok) {
      return { status: "http_error", code: result.code, origin: location.origin, hasAuth: Boolean(auth) };
    }
    return {
      status: "ok",
      origin: location.origin,
      sessionIndex,
      hasAuth: Boolean(auth),
      payload: result.text
    };
    """#

    #if DEBUG
    static let testPage = """
    <!doctype html><html lang="en"><meta name="viewport" content="width=device-width,initial-scale=1">
    <body style="font: 22px system-ui; line-height: 2.2">
      <a href="#signin">Sign In</a><br>
      <a href="#search">Search</a><br>
      <a href="#channel">Channel</a><br>
      <a href="/watch?v=M7lc1UVf-VE">Classic Video</a><br>
      <a href="/watch?v=M7lc1UVf-VE&t=62" onclick="event.preventDefault();history.pushState({}, '', this.href)">
          Timestamped Video
      </a>
      <ytd-rich-item-renderer style="display:block; margin-top:12px">
        <a id="thumbnail" href="/watch?v=dQw4w9WgXcQ">
          <h3 id="video-title">Home Hover Video</h3>
          <button type="button" aria-label="Watch Later">Save hover</button>
        </a>
        <ytd-channel-name>Hover Channel</ytd-channel-name>
        <badge-shape>3:32</badge-shape>
      </ytd-rich-item-renderer>
      <ytm-rich-item-renderer style="display:block; margin-top:12px">
        <a href="/watch?v=9bZkp7q19f0"><h3 class="media-item-headline">Home Menu Video</h3></a>
        <span class="ytm-badge-and-byline-item-byline">Menu Channel</span>
        <button type="button" onclick="document.getElementById('sheet').style.display='block'">Video Menu</button>
      </ytm-rich-item-renderer>
      <bottom-sheet-container id="sheet" style="display:none; margin-top:12px">
        <ytm-menu-item role="menuitem" onclick="document.getElementById('sheet').style.display='none'">
          <button type="button">Save to Watch Later</button>
        </ytm-menu-item>
      </bottom-sheet-container>
    </body></html>
    """
    #endif

    static func makeConfiguration(
        useTestPage: Bool,
        preferDesktop: Bool,
        coordinator: YouTubeBrowserCoordinator
    ) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        #if DEBUG
        coordinator.useTestPage = useTestPage
        configuration.websiteDataStore = useTestPage ? .nonPersistent() : WKWebsiteDataStore(forIdentifier: profile)
        #else
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: profile)
        #endif
        #if os(iOS)
        configuration.allowsInlineMediaPlayback = true
        configuration.defaultWebpagePreferences.preferredContentMode = preferDesktop ? .desktop : .mobile
        configuration.applicationNameForUserAgent = preferDesktop
            ? "Version/18.0 Safari/605.1.15"
            : "Version/18.0 Mobile/15E148 Safari/604.1"
        #elseif os(macOS)
        configuration.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        #endif
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.userContentController.add(coordinator, contentWorld: world, name: handler)
        configuration.userContentController.add(coordinator, contentWorld: world, name: actionsHandler)
        configuration.userContentController.add(coordinator, contentWorld: world, name: watchLaterHandler)
        if !useTestPage {
            configuration.userContentController.addScriptMessageHandler(
                VideoTitleHandler(), contentWorld: world, name: "titubeOriginalTitle"
            )
        }
        configuration.userContentController.addUserScript(WKUserScript(
            source: linkListener,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: world
        ))
        configuration.userContentController.addUserScript(WKUserScript(
            source: homeCleanupScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        return configuration
    }

    static func loadInitialPage(in view: WKWebView, useTestPage: Bool, homeURL: URL) {
        #if DEBUG
        if useTestPage {
            view.loadHTMLString(testPage, baseURL: homeURL)
            return
        }
        #endif
        Task { @MainActor in
            if let rules = try? await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "TiTubeYouTubeBrowseAdsV4",
                encodedContentRuleList: networkAdRules
            ) {
                view.configuration.userContentController.add(rules)
            }
            if view.url == nil {
                view.load(URLRequest(url: homeURL))
            }
        }
    }
}
