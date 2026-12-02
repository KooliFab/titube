import Foundation

struct SharedVideoLink: Equatable {
    let videoID: String
    let startSeconds: TimeInterval?

    private static let youtubeHosts: Set<String> = ["youtube.com", "www.youtube.com", "m.youtube.com"]

    static func isYouTubeBrowserHost(_ host: String) -> Bool {
        youtubeHosts.contains(host.lowercased())
    }

    static func allowsBrowsing(_ url: URL) -> Bool {
        guard let host = secureBrowsingHost(url) else { return false }
        return isYouTubeBrowserHost(host)
            || isGoogleAuthHost(host)
            || ["youtu.be", "accounts.youtube.com", "consent.youtube.com"].contains(host)
    }

    private static func isGoogleAuthHost(_ host: String) -> Bool {
        if host == "accounts.googleusercontent.com" {
            return true
        }
        // Google global & regional sign-in, challenge, consent, and cookie-sync domains
        // (e.g. accounts.google.com, www.google.ca, google.fr, myaccount.google.co.uk, challenges.google.com).
        return host.wholeMatch(
            of: /^(?:(?:accounts|consent|myaccount|gds|ogs|www|id|families|challenges|policies|support|apis)\.)?google\.(?:com|[a-z]{2,3}(?:\.[a-z]{2})?)$/
        ) != nil
    }

    static func fromYouTubeBrowser(_ url: URL) -> Self? {
        guard let host = secureHost(url) else { return nil }
        if host == "youtu.be" { return Self(url: url) }
        guard isYouTubeBrowserHost(host) else { return nil }
        let path = url.path.split(separator: "/")
        guard path == ["watch"] || (path.count == 2 && (path[0] == "shorts" || path[0] == "live")) else {
            return nil
        }
        return Self(url: url)
    }

    private static func secureHost(_ url: URL) -> String? {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.port == nil else { return nil }
        return url.host?.lowercased()
    }

    private static func secureBrowsingHost(_ url: URL) -> String? {
        guard url.scheme?.lowercased() == "https",
              url.user == nil,
              url.password == nil,
              url.port == nil || url.port == 443 else { return nil }
        return url.host?.lowercased()
    }

    init?(url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = parts.host?.lowercased(), let scheme = parts.scheme?.lowercased(),
              parts.user == nil, parts.password == nil, parts.port == nil else { return nil }
        let path = parts.path.split(separator: "/")
        let query = parts.queryItems ?? []
        let id: String?
        switch (scheme, host) {
        case ("titube", "watch") where path.isEmpty:
            id = query.first { $0.name == "v" }?.value
        case ("http", _), ("https", _):
            switch host {
            case "youtu.be" where path.count == 1:
                id = String(path[0])
            case "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com":
                if path == ["watch"] {
                    id = query.first { $0.name == "v" }?.value
                } else if path.count == 2 && ["shorts", "live", "embed"].contains(path[0]) {
                    id = String(path[1])
                } else {
                    return nil
                }
            case "www.youtube-nocookie.com", "youtube-nocookie.com":
                guard path.count == 2, path[0] == "embed" else { return nil }
                id = String(path[1])
            default:
                return nil
            }
        default:
            return nil
        }
        guard let id, id.wholeMatch(of: /[a-zA-Z0-9_-]{11}/) != nil else { return nil }
        self.videoID = id
        let fragmentTime = parts.fragment.flatMap { $0.hasPrefix("t=") ? String($0.dropFirst(2)) : nil }
        let time = query.first { $0.name == "t" || $0.name == "start" }?.value ?? fragmentTime
        self.startSeconds = time.flatMap(Self.seconds)
    }

    init?(sharedText: String) {
        let text = sharedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: text), let link = Self(url: url) {
            self = link
            return
        }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let matches = detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
        guard let link = matches.lazy.compactMap({ $0.url.flatMap(Self.init(url:)) }).first else { return nil }
        self = link
    }

    private static func seconds(_ input: String) -> TimeInterval? {
        guard !input.isEmpty else { return nil }
        if let match = input.wholeMatch(of: /([0-9]{1,9})/) { return Double(match.1) }
        guard let match = input.wholeMatch(of: /(?:([0-9]{1,6})h)?(?:([0-9]{1,6})m)?(?:([0-9]{1,6})s)?/) else { return nil }
        let hours = match.1.flatMap { Double($0) } ?? 0
        let minutes = match.2.flatMap { Double($0) } ?? 0
        let seconds = match.3.flatMap { Double($0) } ?? 0
        return hours * 3600 + minutes * 60 + seconds
    }
}
