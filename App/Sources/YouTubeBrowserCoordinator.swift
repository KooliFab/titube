import Core
import DesignSystem
import OSLog
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif
import WebKit

struct HomeWatchLaterAction: Equatable, Sendable {
    let videoID: String
    let title: String
    let channelID: String
    let channelName: String
    let thumbnailURL: URL?
    let duration: TimeInterval?
    let saved: Bool

    init?(messageBody: Any) {
        guard let dict = messageBody as? [String: Any],
              let rawID = dict["videoID"] as? String,
              YouTubeID.isValidVideo(rawID) else { return nil }
        self.videoID = rawID
        self.title = (dict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawChannelID = (dict["channelID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.channelID = YouTubeID.isValidChannel(rawChannelID) ? rawChannelID : ""
        self.channelName = (dict["channelName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let rawThumb = dict["thumbnailURL"] as? String,
           let url = URL(string: rawThumb),
           url.scheme?.lowercased() == "https" {
            self.thumbnailURL = url
        } else {
            self.thumbnailURL = nil
        }
        self.duration = (dict["durationText"] as? String).flatMap(Self.parseDuration)
        self.saved = (dict["saved"] as? Bool) ?? true
    }

    private static func parseDuration(_ text: String) -> TimeInterval? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":")
            .compactMap { Int($0) }
        guard parts.count == 2 || parts.count == 3 else { return nil }
        let total = parts.reduce(0) { $0 * 60 + $1 }
        return total > 0 ? TimeInterval(total) : nil
    }
}

/// Navigation delegate, script message handler, and platform `WKWebView` bridge (`UIViewRepresentable` / `NSViewRepresentable`).
@MainActor
final class YouTubeBrowserCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "org.titube.app", category: "YouTubeBrowser")
    let controller: YouTubeBrowserController
    #if DEBUG
    var useTestPage = false
    #endif
    var onVideo: (SharedVideoLink) -> Void
    var onWatchLater: ((HomeWatchLaterAction) -> Void)?
    var onLoaded: () -> Void
    var onFailure: () -> Void
    private var lastSelectionTime: ContinuousClock.Instant?
    private var lastWatchLaterKey: (String, Bool)?
    private var lastWatchLaterTime: ContinuousClock.Instant?
    private var observations: [NSKeyValueObservation] = []
    private var didCommitPage = false
    private var automaticRetryCount = 0
    private var retryTask: Task<Void, Never>?

    init(
        controller: YouTubeBrowserController,
        onVideo: @escaping (SharedVideoLink) -> Void,
        onWatchLater: ((HomeWatchLaterAction) -> Void)? = nil,
        onLoaded: @escaping () -> Void,
        onFailure: @escaping () -> Void
    ) {
        self.controller = controller
        self.onVideo = onVideo
        self.onWatchLater = onWatchLater
        self.onLoaded = onLoaded
        self.onFailure = onFailure
    }

    func observe(_ webView: WKWebView) {
        controller.webView = webView
        observations = [
            webView.observe(\.estimatedProgress, options: [.initial, .new]) { [weak controller] view, _ in
                Task { @MainActor in controller?.estimatedProgress = view.estimatedProgress }
            },
            webView.observe(\.canGoBack, options: [.initial, .new]) { [weak controller] view, _ in
                Task { @MainActor in controller?.canGoBack = view.canGoBack }
            },
            webView.observe(\.canGoForward, options: [.initial, .new]) { [weak controller] view, _ in
                Task { @MainActor in controller?.canGoForward = view.canGoForward }
            },
            webView.observe(\.url, options: [.initial, .new]) { [weak controller] view, _ in
                Task { @MainActor in
                    controller?.updateCurrentURL(view.url)
                }
            }
        ]
    }

    func stopObserving(_ webView: WKWebView) {
        retryTask?.cancel()
        retryTask = nil
        observations.removeAll()
        // SwiftUI can attach a replacement before dismantling the previous web view.
        guard controller.webView === webView else { return }
        controller.cancelBackgroundTasks()
        controller.webView = nil
        controller.estimatedProgress = 0
        controller.canGoBack = false
        controller.canGoForward = false
        controller.isAtHome = true
    }

    #if os(iOS)
    @objc func handlePullToRefresh(_ sender: UIRefreshControl) {
        TiTubeHaptics.light()
        controller.refreshFeed()
        Task { @MainActor [weak sender] in
            try? await Task.sleep(for: .seconds(6))
            sender?.endRefreshing()
        }
    }
    #endif

    private func select(_ link: SharedVideoLink) {
        let now = ContinuousClock.now
        if let last = lastSelectionTime, last.duration(to: now) < .milliseconds(600) {
            return
        }
        lastSelectionTime = now
        TiTubeHaptics.light()
        onVideo(link)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame,
              SharedVideoLink.isYouTubeBrowserHost(message.frameInfo.securityOrigin.host) else { return }

        switch message.name {
        case YouTubeBrowserScripts.handler:
            guard let value = message.body as? String, let url = URL(string: value),
                  let link = SharedVideoLink.fromYouTubeBrowser(url) else { return }
            select(link)
        case YouTubeBrowserScripts.actionsHandler:
            guard let action = HomeWatchLaterAction(messageBody: message.body) else { return }
            controller.actionVideo = VideoSummary(id: action.videoID, title: action.title.isEmpty ? "YouTube Video" : action.title,
                channelID: action.channelID, channelName: action.channelName,
                thumbnailURL: action.thumbnailURL ?? YouTubeID.defaultThumbnailURL(videoID: action.videoID), duration: action.duration)
        case YouTubeBrowserScripts.watchLaterHandler:
            guard let action = HomeWatchLaterAction(messageBody: message.body) else { return }
            let now = ContinuousClock.now
            if let lastKey = lastWatchLaterKey,
               lastKey == (action.videoID, action.saved),
               let lastTime = lastWatchLaterTime,
               lastTime.duration(to: now) < .milliseconds(500) {
                return
            }
            lastWatchLaterKey = (action.videoID, action.saved)
            lastWatchLaterTime = now
            TiTubeHaptics.light()
            onWatchLater?(action)
        default:
            break
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if action.targetFrame?.isMainFrame == false { return .allow }
        guard let url = action.request.url else { return .cancel }
        #if DEBUG
        // A reload of loadHTMLString would otherwise fetch the live site at its base URL.
        if useTestPage, action.navigationType == .reload, url == controller.homeURL {
            webView.loadHTMLString(YouTubeBrowserScripts.testPage, baseURL: url)
            return .cancel
        }
        #endif
        if action.navigationType == .linkActivated,
           let origin = action.sourceFrame.request.url?.host,
           SharedVideoLink.isYouTubeBrowserHost(origin),
           let link = SharedVideoLink.fromYouTubeBrowser(url) {
            select(link)
            return .cancel
        }
        if SharedVideoLink.allowsBrowsing(url) {
            return .allow
        }
        Self.logger.warning("Blocked main-frame navigation to \(url.scheme ?? "nil", privacy: .public)://\(url.host ?? "nil", privacy: .public)")
        return .cancel
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.targetFrame == nil, let url = action.request.url, SharedVideoLink.allowsBrowsing(url) {
            webView.load(action.request)
        }
        return nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        retryTask?.cancel()
        retryTask = nil
        didCommitPage = true
        automaticRetryCount = 0
        onLoaded()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        #if os(iOS)
        webView.scrollView.refreshControl?.endRefreshing()
        #endif
        didCommitPage = true
        automaticRetryCount = 0
        onLoaded()
        controller.handlePageFinishedLoading(url: webView.url)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        #if os(iOS)
        webView.scrollView.refreshControl?.endRefreshing()
        #endif
        if !webView.isLoading {
            controller.estimatedProgress = 0
        }
        controller.handleNavigationFailed()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        #if os(iOS)
        webView.scrollView.refreshControl?.endRefreshing()
        #endif
        if !webView.isLoading {
            controller.estimatedProgress = 0
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 { return }
        controller.handleNavigationFailed()
        Self.logger.warning("Provisional navigation failed (\(nsError.domain, privacy: .public) \(nsError.code)): \(nsError.localizedDescription, privacy: .public)")

        if !didCommitPage, automaticRetryCount < 1 {
            automaticRetryCount += 1
            let targetURL = webView.url ?? controller.homeURL
            retryTask?.cancel()
            retryTask = Task { [weak webView] in
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled, let webView else { return }
                webView.load(URLRequest(url: targetURL))
            }
            return
        }
        onFailure()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        #if os(iOS)
        webView.scrollView.refreshControl?.endRefreshing()
        #endif
        if automaticRetryCount < 1 {
            automaticRetryCount += 1
            webView.reload()
            return
        }
        onFailure()
    }
}

#if os(iOS)
struct EmbeddedYouTubePage: UIViewRepresentable {
    let useTestPage: Bool
    let preferDesktop: Bool
    let bottomInset: CGFloat
    let isDarkMode: Bool
    let pureBlackDarkMode: Bool
    let controller: YouTubeBrowserController
    let onVideo: (SharedVideoLink) -> Void
    var onWatchLater: ((HomeWatchLaterAction) -> Void)? = nil
    let onLoaded: () -> Void
    let onFailure: () -> Void

    func makeCoordinator() -> YouTubeBrowserCoordinator {
        YouTubeBrowserCoordinator(
            controller: controller,
            onVideo: onVideo,
            onWatchLater: onWatchLater,
            onLoaded: onLoaded,
            onFailure: onFailure
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = YouTubeBrowserScripts.makeConfiguration(
            useTestPage: useTestPage,
            preferDesktop: preferDesktop,
            coordinator: context.coordinator
        )
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 600), configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        view.isOpaque = false
        let bg = TiTubeColors.uiCanvas(traits: view.traitCollection, pureBlack: pureBlackDarkMode)
        view.backgroundColor = bg
        view.scrollView.backgroundColor = bg
        view.scrollView.contentInset.bottom = bottomInset
        view.scrollView.verticalScrollIndicatorInsets.bottom = bottomInset

        let refreshControl = UIRefreshControl()
        refreshControl.addTarget(
            context.coordinator,
            action: #selector(YouTubeBrowserCoordinator.handlePullToRefresh(_:)),
            for: .valueChanged
        )
        view.scrollView.refreshControl = refreshControl

        context.coordinator.observe(view)
        YouTubeBrowserScripts.loadInitialPage(
            in: view,
            useTestPage: useTestPage,
            homeURL: preferDesktop ? YouTubeBrowserController.desktopHome : YouTubeBrowserController.mobileHome
        )
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onVideo = onVideo
        context.coordinator.onWatchLater = onWatchLater
        context.coordinator.onLoaded = onLoaded
        context.coordinator.onFailure = onFailure
        let bg = TiTubeColors.uiCanvas(traits: view.traitCollection, pureBlack: pureBlackDarkMode)
        if view.backgroundColor != bg {
            view.backgroundColor = bg
            view.scrollView.backgroundColor = bg
        }
        if abs(view.scrollView.contentInset.bottom - bottomInset) > 0.5 {
            view.scrollView.contentInset.bottom = bottomInset
            view.scrollView.verticalScrollIndicatorInsets.bottom = bottomInset
        }
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: YouTubeBrowserCoordinator) {
        coordinator.stopObserving(view)
        view.configuration.userContentController.removeScriptMessageHandler(
            forName: YouTubeBrowserScripts.handler,
            contentWorld: YouTubeBrowserScripts.world
        )
        view.configuration.userContentController.removeScriptMessageHandler(
            forName: YouTubeBrowserScripts.actionsHandler,
            contentWorld: YouTubeBrowserScripts.world
        )
        view.configuration.userContentController.removeScriptMessageHandler(
            forName: YouTubeBrowserScripts.watchLaterHandler,
            contentWorld: YouTubeBrowserScripts.world
        )
        view.stopLoading()
    }
}
#elseif os(macOS)
struct EmbeddedYouTubePage: NSViewRepresentable {
    let useTestPage: Bool
    let preferDesktop: Bool
    let bottomInset: CGFloat
    let isDarkMode: Bool
    let pureBlackDarkMode: Bool
    let controller: YouTubeBrowserController
    let onVideo: (SharedVideoLink) -> Void
    var onWatchLater: ((HomeWatchLaterAction) -> Void)? = nil
    let onLoaded: () -> Void
    let onFailure: () -> Void

    func makeCoordinator() -> YouTubeBrowserCoordinator {
        YouTubeBrowserCoordinator(
            controller: controller,
            onVideo: onVideo,
            onWatchLater: onWatchLater,
            onLoaded: onLoaded,
            onFailure: onFailure
        )
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = YouTubeBrowserScripts.makeConfiguration(
            useTestPage: useTestPage,
            preferDesktop: true,
            coordinator: context.coordinator
        )
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 600), configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        view.wantsLayer = true
        view.layer?.backgroundColor = TiTubeColors.nsCanvas(isDark: isDarkMode, pureBlack: pureBlackDarkMode).cgColor
        context.coordinator.observe(view)
        YouTubeBrowserScripts.loadInitialPage(
            in: view,
            useTestPage: useTestPage,
            homeURL: YouTubeBrowserController.desktopHome
        )
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.onVideo = onVideo
        context.coordinator.onWatchLater = onWatchLater
        context.coordinator.onLoaded = onLoaded
        context.coordinator.onFailure = onFailure
        view.layer?.backgroundColor = TiTubeColors.nsCanvas(isDark: isDarkMode, pureBlack: pureBlackDarkMode).cgColor
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: YouTubeBrowserCoordinator) {
        coordinator.stopObserving(view)
        view.configuration.userContentController.removeScriptMessageHandler(
            forName: YouTubeBrowserScripts.handler,
            contentWorld: YouTubeBrowserScripts.world
        )
        view.configuration.userContentController.removeScriptMessageHandler(
            forName: YouTubeBrowserScripts.actionsHandler,
            contentWorld: YouTubeBrowserScripts.world
        )
        view.configuration.userContentController.removeScriptMessageHandler(
            forName: YouTubeBrowserScripts.watchLaterHandler,
            contentWorld: YouTubeBrowserScripts.world
        )
        view.stopLoading()
    }
}
#endif
