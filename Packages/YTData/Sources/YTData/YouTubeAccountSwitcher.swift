import Foundation

/// A YouTube channel / Brand Account exposed by the authenticated WebView session (`accounts_list`).
public struct YouTubeWebChannel: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let handle: String?
    public let byline: String?
    public let accountEmail: String?
    public let avatarURL: URL?
    public let isSelected: Bool
    public let pageID: String?
    public let switchURL: URL

    public init(
        id: String,
        name: String,
        handle: String? = nil,
        byline: String? = nil,
        accountEmail: String? = nil,
        avatarURL: URL? = nil,
        isSelected: Bool,
        pageID: String? = nil,
        switchURL: URL
    ) {
        self.id = id
        self.name = name
        self.handle = handle
        self.byline = byline
        self.accountEmail = accountEmail
        self.avatarURL = avatarURL
        self.isSelected = isSelected
        self.pageID = pageID
        self.switchURL = switchURL
    }
}

/// Parses InnerTube `/youtubei/v1/account/accounts_list` responses into switchable channels.
public enum YouTubeAccountSwitcherParser {
    private static let youtubeHosts: Set<String> = ["youtube.com", "www.youtube.com", "m.youtube.com"]
    private static let signatureParamNames: Set<String> = ["sig", "signature", "hl_sig"]

    public static func parse(
        accountsListData data: Data,
        origin: URL,
        currentSessionIndex: Int = 0
    ) -> [YouTubeWebChannel] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else {
            return []
        }
        return parse(
            root: root,
            origin: origin,
            currentSessionIndex: max(0, currentSessionIndex)
        )
    }

    static func parse(
        root: Any,
        origin: URL,
        currentSessionIndex: Int = 0
    ) -> [YouTubeWebChannel] {
        var collected: [YouTubeWebChannel] = []
        var seenIDs = Set<String>()
        walk(
            node: root,
            currentEmail: nil,
            origin: origin,
            currentSessionIndex: currentSessionIndex,
            collected: &collected,
            seenIDs: &seenIDs
        )
        return collected
    }

    private static func walk(
        node: Any,
        currentEmail: String?,
        origin: URL,
        currentSessionIndex: Int,
        collected: inout [YouTubeWebChannel],
        seenIDs: inout Set<String>
    ) {
        if let array = node as? [Any] {
            for element in array {
                walk(
                    node: element,
                    currentEmail: currentEmail,
                    origin: origin,
                    currentSessionIndex: currentSessionIndex,
                    collected: &collected,
                    seenIDs: &seenIDs
                )
            }
            return
        }

        guard let dict = node as? [String: Any] else { return }

        var sectionEmail = currentEmail
        if let header = dict["header"] as? [String: Any],
           let accountHeader = header["googleAccountHeaderRenderer"] as? [String: Any] {
            if let email = JSONNode(accountHeader["email"]).text?.trimmingCharacters(in: .whitespacesAndNewlines),
               !email.isEmpty {
                sectionEmail = email
            }
        }

        for key in ["accountItem", "accountItemRenderer"] {
            if let rawItem = dict[key] as? [String: Any],
               let channel = parseAccountItem(
                   rawItem,
                   accountEmail: sectionEmail,
                   origin: origin,
                   currentSessionIndex: currentSessionIndex
               ),
               seenIDs.insert(channel.id).inserted {
                collected.append(channel)
            }
        }

        for key in dict.keys.sorted() where key != "accountItem" && key != "accountItemRenderer" {
            walk(
                node: dict[key] as Any,
                currentEmail: sectionEmail,
                origin: origin,
                currentSessionIndex: currentSessionIndex,
                collected: &collected,
                seenIDs: &seenIDs
            )
        }
    }

    private static func parseAccountItem(
        _ raw: [String: Any],
        accountEmail: String?,
        origin: URL,
        currentSessionIndex: Int
    ) -> YouTubeWebChannel? {
        let item = JSONNode(raw)
        if item["isDisabled"].bool == true {
            return nil
        }

        let name = item["accountName"].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else { return nil }

        let handle = item["channelHandle"].text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let byline = item["accountByline"].text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isSelected = item["isSelected"].bool ?? false
        let avatarURL = bestAvatarURL(from: item["accountPhoto"]["thumbnails"])

        let tokens = extractTokens(from: item)
        let rawSigninURL = tokens.signinURL ?? fallbackEndpointURL(from: item)

        let switchURL: URL
        if let rawSigninURL {
            guard let normalized = normalizeSwitchURL(rawSigninURL, origin: origin) else {
                return nil
            }
            switchURL = normalized
        } else {
            guard tokens.hasIdentityToken,
                  let fallback = buildFallbackSwitchURL(
                      origin: origin,
                      sessionIndex: tokens.sessionIndex ?? currentSessionIndex,
                      pageID: tokens.pageID
                  ) else {
                return nil
            }
            switchURL = fallback
        }

        let stableID = makeStableID(
            pageID: tokens.pageID,
            datasyncID: tokens.datasyncID,
            gaiaID: tokens.gaiaID,
            handle: handle,
            name: name,
            switchURL: switchURL
        )

        return YouTubeWebChannel(
            id: stableID,
            name: name,
            handle: handle?.isEmpty == false ? handle : nil,
            byline: byline?.isEmpty == false ? byline : nil,
            accountEmail: accountEmail,
            avatarURL: avatarURL,
            isSelected: isSelected,
            pageID: tokens.pageID,
            switchURL: switchURL
        )
    }

    private struct ExtractedTokens {
        var signinURL: String?
        var pageID: String?
        var gaiaID: String?
        var datasyncID: String?
        var sessionIndex: Int?

        var hasIdentityToken: Bool {
            pageID != nil || gaiaID != nil || datasyncID != nil
        }
    }

    private static func extractTokens(from item: JSONNode) -> ExtractedTokens {
        var result = ExtractedTokens()
        let endpointCandidates = [
            item["serviceEndpoint"]["selectActiveIdentityEndpoint"],
            item["navigationEndpoint"]["selectActiveIdentityEndpoint"]
        ]

        for endpoint in endpointCandidates where endpoint.exists {
            for token in endpoint["supportedTokens"].array {
                if result.signinURL == nil,
                   let url = token["accountSigninToken"]["signinUrl"].string {
                    result.signinURL = url
                }
                if result.pageID == nil,
                   let pageID = token["pageIdToken"]["pageId"].string {
                    result.pageID = pageID
                }
                if result.gaiaID == nil,
                   let gaiaID = token["accountStateToken"]["obfuscatedGaiaId"].string {
                    result.gaiaID = gaiaID
                }
                if result.datasyncID == nil,
                   let datasync = token["datasyncIdToken"]["datasyncIdToken"].string {
                    result.datasyncID = datasync
                }
            }
        }

        // Brand Accounts encode datasyncIdToken as "<pageId>||<gaiaId>".
        // Primary personal channels encode it as "<gaiaId>||" (empty right side).
        if result.pageID == nil, let datasync = result.datasyncID {
            let parts = datasync.components(separatedBy: "||")
            if parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty, parts[0] != parts[1] {
                result.pageID = parts[0]
            }
        }

        if let rawURL = result.signinURL,
           let parsed = URL(string: rawURL, relativeTo: URL(string: "https://www.youtube.com/")),
           let components = URLComponents(url: parsed, resolvingAgainstBaseURL: true),
           let authUser = components.queryItems?.first(where: { $0.name == "authuser" })?.value,
           let parsedIndex = Int(authUser), parsedIndex >= 0 {
            result.sessionIndex = parsedIndex
        }

        return result
    }

    private static func fallbackEndpointURL(from item: JSONNode) -> String? {
        let candidates: [String?] = [
            item["serviceEndpoint"]["signInEndpoint"]["nextEndpoint"]["commandMetadata"]["webCommandMetadata"]["url"].string,
            item["navigationEndpoint"]["signInEndpoint"]["nextEndpoint"]["commandMetadata"]["webCommandMetadata"]["url"].string,
            item["serviceEndpoint"]["urlEndpoint"]["url"].string,
            item["navigationEndpoint"]["urlEndpoint"]["url"].string,
            item["serviceEndpoint"]["commandMetadata"]["webCommandMetadata"]["url"].string,
            item["navigationEndpoint"]["commandMetadata"]["webCommandMetadata"]["url"].string
        ]
        return candidates.compactMap { $0 }.first
    }

    private static func normalizeSwitchURL(_ raw: String, origin: URL) -> URL? {
        guard let originHost = origin.host?.lowercased(),
              youtubeHosts.contains(originHost),
              let resolved = URL(string: raw, relativeTo: origin)?.absoluteURL,
              isTrustedSwitchURL(resolved) else {
            return nil
        }

        guard var components = URLComponents(url: resolved, resolvingAgainstBaseURL: true),
              let host = components.host?.lowercased() else {
            return nil
        }

        if youtubeHosts.contains(host), components.path == "/signin" {
            let items = components.queryItems ?? []
            let hasSignature = items.contains { signatureParamNames.contains($0.name.lowercased()) }
            if !hasSignature {
                components.scheme = "https"
                components.host = originHost
                let preferredApp = originHost == "m.youtube.com" ? "m" : "desktop"
                var updated = items.filter { $0.name != "next" && $0.name != "app" }
                updated.append(URLQueryItem(name: "app", value: preferredApp))
                updated.append(URLQueryItem(name: "next", value: "https://\(originHost)/"))
                components.queryItems = updated
                return components.url
            }
        }

        return resolved
    }

    private static func buildFallbackSwitchURL(
        origin: URL,
        sessionIndex: Int,
        pageID: String?
    ) -> URL? {
        guard let originHost = origin.host?.lowercased(),
              youtubeHosts.contains(originHost) else {
            return nil
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = originHost
        components.path = "/signin"
        let preferredApp = originHost == "m.youtube.com" ? "m" : "desktop"
        components.queryItems = [
            URLQueryItem(name: "action_handle_signin", value: "true"),
            URLQueryItem(name: "app", value: preferredApp),
            URLQueryItem(name: "authuser", value: String(max(0, sessionIndex))),
            URLQueryItem(name: "pageid", value: pageID ?? "none"),
            URLQueryItem(name: "skip_identity_prompt", value: "true"),
            URLQueryItem(name: "next", value: "https://\(originHost)/"),
            URLQueryItem(name: "feature", value: "masthead_switcher")
        ]
        return components.url
    }

    private static func isTrustedSwitchURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil,
              url.password == nil,
              url.port == nil || url.port == 443,
              let host = url.host?.lowercased() else {
            return false
        }
        if youtubeHosts.contains(host) || host == "accounts.youtube.com" {
            return true
        }
        return host.wholeMatch(
            of: /^(?:accounts\.)?google\.(?:com|[a-z]{2,3}(?:\.[a-z]{2})?)$/
        ) != nil
    }

    private static func bestAvatarURL(from thumbnailsNode: JSONNode) -> URL? {
        let candidates = thumbnailsNode.array.compactMap { entry -> (URL, Int)? in
            guard var raw = entry["url"].string else { return nil }
            if raw.hasPrefix("//") { raw = "https:" + raw }
            guard let url = URL(string: raw),
                  url.scheme?.lowercased() == "https" else { return nil }
            let width = entry["width"].integer ?? 0
            return (url, width)
        }
        return candidates.max(by: { $0.1 < $1.1 })?.0 ?? candidates.last?.0
    }

    private static func makeStableID(
        pageID: String?,
        datasyncID: String?,
        gaiaID: String?,
        handle: String?,
        name: String,
        switchURL: URL
    ) -> String {
        if let pageID, !pageID.isEmpty {
            return "page:\(pageID)"
        }
        if let datasyncID, !datasyncID.isEmpty {
            return "sync:\(datasyncID)"
        }
        if let gaiaID, !gaiaID.isEmpty {
            let suffix = handle ?? name
            return "gaia:\(gaiaID):\(suffix)"
        }
        return "url:\(switchURL.absoluteString)"
    }
}
