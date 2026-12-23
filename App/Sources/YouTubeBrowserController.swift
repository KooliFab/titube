import Core
import Foundation
import Observation
import OSLog
import WebKit
import YTData

@MainActor
@Observable
final class YouTubeBrowserController {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "org.titube.app", category: "YouTubeBrowserController")
    static let mobileHome = URL(string: "https://m.youtube.com/")!
    static let desktopHome = URL(string: "https://www.youtube.com/")!

    var actionVideo: VideoSummary?
    var estimatedProgress: Double = 0
    var canGoBack = false
    var canGoForward = false
    var isAtHome = true
    var preferDesktop: Bool

    var isSignedIn = false
    var hasCheckedAccount = false
    var isOnAccountFlowPage = false
    var channels: [YouTubeWebChannel] = []
    var isLoadingChannels = false
    var switchingChannelID: String?
    var channelLoadFailed = false

    @ObservationIgnored weak var webView: WKWebView?
    @ObservationIgnored private var channelsTask: Task<Void, Never>?
    @ObservationIgnored private var switchTimeoutTask: Task<Void, Never>?
    @ObservationIgnored private var lastChannelsRefreshAt: ContinuousClock.Instant?

    init(preferDesktop: Bool) {
        self.preferDesktop = preferDesktop
    }

    var homeURL: URL {
        preferDesktop ? Self.desktopHome : Self.mobileHome
    }

    var activeChannel: YouTubeWebChannel? {
        channels.first(where: \.isSelected) ?? channels.first
    }

    func goBack() {
        webView?.goBack()
    }

    func goForward() {
        webView?.goForward()
    }

    func goHome() {
        webView?.load(URLRequest(url: homeURL))
    }

    func returnHomeOrScrollTop() {
        guard let webView else { return }
        if isAtHome {
            #if os(iOS)
            let topY = -webView.scrollView.adjustedContentInset.top
            if webView.scrollView.contentOffset.y <= topY + 8 {
                refreshFeed()
            } else {
                webView.scrollView.setContentOffset(CGPoint(x: 0, y: topY), animated: true)
            }
            #elseif os(macOS)
            Task { @MainActor [weak self, weak webView] in
                guard let self, let webView else { return }
                let scrollY = (try? await webView.evaluateJavaScript("window.scrollY || document.documentElement.scrollTop || 0")) as? Double ?? 0
                if scrollY <= 8 {
                    self.refreshFeed()
                } else {
                    _ = try? await webView.evaluateJavaScript("window.scrollTo({top: 0, behavior: 'smooth'})")
                }
            }
            #endif
        } else {
            goHome()
        }
    }

    func refreshFeed() {
        guard let webView else { return }
        if isAtHome {
            #if os(macOS)
            // Revalidate the current feed, falling back to a fresh load before the first page commits.
            if webView.reloadFromOrigin() != nil { return }
            #endif
            let request = URLRequest(
                url: homeURL,
                cachePolicy: .reloadIgnoringLocalCacheData,
                timeoutInterval: 30
            )
            webView.load(request)
        } else {
            webView.reloadFromOrigin()
        }
    }

    func reload() {
        refreshFeed()
    }

    func switchChannel(_ channel: YouTubeWebChannel) {
        guard let webView else { return }
        if channel.isSelected && isAtHome && switchingChannelID == nil {
            returnHomeOrScrollTop()
            return
        }
        guard SharedVideoLink.allowsBrowsing(channel.switchURL) else { return }

        switchingChannelID = channel.id
        channelLoadFailed = false
        switchTimeoutTask?.cancel()
        switchTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self else { return }
            if self.switchingChannelID == channel.id {
                self.switchingChannelID = nil
                self.refreshChannels(force: true)
            }
        }
        let request = URLRequest(
            url: channel.switchURL,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 30
        )
        webView.load(request)
    }

    func openYouTubeChannelSwitcher() {
        guard let webView else { return }
        let switcherURL = URL(string: "https://www.youtube.com/channel_switcher")!
        webView.load(URLRequest(url: switcherURL))
    }

    func openYouTubeSignIn() {
        guard let webView else { return }
        let host = preferDesktop ? "www.youtube.com" : "m.youtube.com"
        let appParam = preferDesktop ? "desktop" : "m"

        var continueComponents = URLComponents()
        continueComponents.scheme = "https"
        continueComponents.host = "www.youtube.com"
        continueComponents.path = "/signin"
        continueComponents.queryItems = [
            URLQueryItem(name: "action_handle_signin", value: "true"),
            URLQueryItem(name: "app", value: appParam),
            URLQueryItem(name: "next", value: "https://\(host)/")
        ]

        var loginComponents = URLComponents()
        loginComponents.scheme = "https"
        loginComponents.host = "accounts.google.com"
        loginComponents.path = "/ServiceLogin"
        loginComponents.queryItems = [
            URLQueryItem(name: "service", value: "youtube"),
            URLQueryItem(name: "uilel", value: "3"),
            URLQueryItem(name: "continue", value: continueComponents.url?.absoluteString ?? "https://\(host)/")
        ]
        guard let url = loginComponents.url else { return }
        webView.load(URLRequest(url: url))
    }

    func updateCurrentURL(_ url: URL?) {
        guard let url, let host = url.host?.lowercased() else {
            isAtHome = true
            isOnAccountFlowPage = false
            return
        }
        let path = url.path.lowercased()
        let isYouTube = SharedVideoLink.isYouTubeBrowserHost(host)
        let hasNonHomeQuery = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: {
            $0.name == "v" || $0.name == "search_query" || $0.name == "list"
        }) ?? false
        isAtHome = isYouTube && (path.isEmpty || path == "/") && !hasNonHomeQuery
        isOnAccountFlowPage = !isYouTube || path == "/signin" || path == "/channel_switcher"
    }

    func handlePageFinishedLoading(url: URL?) {
        guard let url, let host = url.host?.lowercased(),
              SharedVideoLink.isYouTubeBrowserHost(host) else {
            return
        }
        let path = url.path.lowercased()
        if path == "/signin" {
            return
        }

        if switchingChannelID != nil {
            switchingChannelID = nil
            switchTimeoutTask?.cancel()
            switchTimeoutTask = nil
        }

        refreshChannels(force: true)
    }

    func handleNavigationFailed() {
        if switchingChannelID != nil {
            switchingChannelID = nil
            switchTimeoutTask?.cancel()
            switchTimeoutTask = nil
        }
    }

    func refreshChannels(force: Bool = false) {
        guard let webView else { return }
        if !force, isLoadingChannels { return }
        if !force,
           let last = lastChannelsRefreshAt,
           last.duration(to: .now) < .seconds(20),
           !channels.isEmpty {
            return
        }

        channelsTask?.cancel()
        isLoadingChannels = true
        channelsTask = Task { @MainActor [weak self, weak webView] in
            defer { self?.isLoadingChannels = false }
            guard let self, let webView else { return }
            do {
                let raw = try await webView.callAsyncJavaScript(
                    YouTubeBrowserScripts.fetchAccountsScript,
                    arguments: [:],
                    in: nil,
                    contentWorld: .page
                )
                guard !Task.isCancelled else { return }
                self.applyAccountsResult(raw)
            } catch {
                guard !Task.isCancelled else { return }
                Self.logger.warning("Channel list fetch error: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func cancelBackgroundTasks() {
        channelsTask?.cancel()
        channelsTask = nil
        switchTimeoutTask?.cancel()
        switchTimeoutTask = nil
        isLoadingChannels = false
        switchingChannelID = nil
    }

    private func applyAccountsResult(_ raw: Any?) {
        guard let dict = raw as? [String: Any],
              let status = dict["status"] as? String else {
            Self.logger.debug("Unexpected accounts fetch payload")
            return
        }

        let dbgCode = (dict["code"] as? NSNumber)?.intValue ?? -1
        Self.logger.debug("Accounts fetch status=\(status, privacy: .public) code=\(dbgCode)")

        switch status {
        case "signed_out":
            hasCheckedAccount = true
            isSignedIn = false
            channels = []
            channelLoadFailed = false
            lastChannelsRefreshAt = .now

        case "ok":
            hasCheckedAccount = true
            isSignedIn = true
            let originURL = (dict["origin"] as? String).flatMap(URL.init(string:)) ?? homeURL
            let sessionIndex = (dict["sessionIndex"] as? NSNumber)?.intValue ?? 0
            guard let payload = dict["payload"] as? String,
                  let data = payload.data(using: .utf8) else {
                channelLoadFailed = channels.isEmpty
                return
            }
            let parsed = YouTubeAccountSwitcherParser.parse(
                accountsListData: data,
                origin: originURL,
                currentSessionIndex: sessionIndex
            )
            Self.logger.debug("Parsed YouTube channels count=\(parsed.count)")
            if !parsed.isEmpty {
                channels = parsed
                channelLoadFailed = false
                lastChannelsRefreshAt = .now
            } else {
                channelLoadFailed = channels.isEmpty
            }

        case "http_error", "missing_config":
            hasCheckedAccount = true
            isSignedIn = true
            channelLoadFailed = channels.isEmpty

        default:
            break
        }
    }
}
