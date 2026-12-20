@preconcurrency import AppAuth
import Core
import Foundation
import Security
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif
import YTData

@MainActor
final class AppAuthYouTubeBackend: YouTubeOAuthBackend {
    let isConfigured: Bool
    private let clientID: String
    private var browserSession: (any OIDExternalUserAgentSession)?

    init(clientID: String = Bundle.main.object(forInfoDictionaryKey: "TiTubeGoogleOAuthClientID") as? String ?? "") {
        self.clientID = clientID
        isConfigured = clientID.range(
            of: #"^[0-9]+-[a-zA-Z0-9_-]+\.apps\.googleusercontent\.com$"#,
            options: .regularExpression
        ) != nil
    }

    func loadSaved() -> (channelID: String, session: any YouTubeOAuthSession)? {
        guard isConfigured, let saved = OAuthKeychain.load(),
              saved.state.lastAuthorizationResponse.request.clientID == clientID else { return nil }
        return (saved.channelID, AppAuthSession(state: saved.state))
    }

    func handle(_ url: URL) {
        _ = try? browserSession?.resumeExternalUserAgentFlow(url)
    }

    func authorize() async throws -> any YouTubeOAuthSession {
        guard let prefix = clientID.split(separator: ".").first,
              let redirectURL = URL(string: "com.googleusercontent.apps.\(prefix):/oauth2callback") else {
            throw CatalogError.invalidResponse
        }
        #if os(iOS)
        guard let presenter = Self.presenter else {
            throw CatalogError.invalidResponse
        }
        #elseif os(macOS)
        guard let window = Self.presentingWindow else {
            throw CatalogError.invalidResponse
        }
        #endif
        let configuration = OIDServiceConfiguration(
            authorizationEndpoint: URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!,
            tokenEndpoint: URL(string: "https://oauth2.googleapis.com/token")!
        )
        let request = OIDAuthorizationRequest(
            configuration: configuration, clientId: clientID,
            scopes: [YouTubeSubscriptionsClient.scope], redirectURL: redirectURL,
            responseType: OIDResponseTypeCode,
            additionalParameters: ["prompt": "select_account consent", "access_type": "offline"]
        )
        defer { browserSession = nil }
        let state: OIDAuthState = try await withCheckedThrowingContinuation { continuation in
            let callback: OIDAuthStateAuthorizationCallback = { state, error in
                if let state {
                    continuation.resume(returning: state)
                } else {
                    let failure = (error ?? CatalogError.invalidResponse) as NSError
                    if failure.domain == OIDGeneralErrorDomain,
                       failure.code == OIDErrorCode.userCanceledAuthorizationFlow.rawValue {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        continuation.resume(throwing: failure)
                    }
                }
            }
            #if os(iOS)
            browserSession = OIDAuthState.authState(byPresenting: request, presenting: presenter, callback: callback)
            #elseif os(macOS)
            browserSession = OIDAuthState.authState(byPresenting: request, presenting: window, callback: callback)
            #endif
        }
        return AppAuthSession(state: state)
    }

    func save(_ session: any YouTubeOAuthSession, channelID: String) throws {
        guard let session = session as? AppAuthSession else { throw CatalogError.invalidResponse }
        try OAuthKeychain.save(session.state, channelID: channelID)
    }

    func removeSaved() throws {
        try OAuthKeychain.remove()
    }

    #if os(iOS)
    private static var presenter: UIViewController? {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?.keyWindow
        var presenter = window?.rootViewController
        while let presented = presenter?.presentedViewController, !presented.isBeingDismissed {
            presenter = presented
        }
        return presenter
    }
    #elseif os(macOS)
    private static var presentingWindow: NSWindow? {
        NSApplication.shared.keyWindow
            ?? NSApplication.shared.mainWindow
            ?? NSApplication.shared.windows.first(where: { $0.isVisible })
            ?? NSApplication.shared.windows.first
    }
    #endif
}

@MainActor
private final class AppAuthSession: YouTubeOAuthSession {
    let state: OIDAuthState

    init(state: OIDAuthState) { self.state = state }

    var isAuthorized: Bool { state.isAuthorized }

    func freshAccessToken() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            state.performAction { token, _, error in
                if let token {
                    continuation.resume(returning: token)
                } else {
                    continuation.resume(throwing: error ?? CatalogError.invalidResponse)
                }
            }
        }
    }
}

private enum OAuthKeychain {
    private struct Record: Codable {
        let channelID: String
        let state: Data
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Bundle.main.bundleIdentifier.map { "\($0).youtube" } ?? "org.titube.app.youtube",
         kSecAttrAccount as String: "oauth"]
    }

    static func load() -> (channelID: String, state: OIDAuthState)? {
        var item: CFTypeRef?
        var lookup = query
        lookup[kSecReturnData as String] = true
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let record = try? JSONDecoder().decode(Record.self, from: data),
              let state = try? NSKeyedUnarchiver.unarchivedObject(ofClass: OIDAuthState.self, from: record.state) else {
            return nil
        }
        return (record.channelID, state)
    }

    static func save(_ state: OIDAuthState, channelID: String) throws {
        let archived = try NSKeyedArchiver.archivedData(withRootObject: state, requiringSecureCoding: true)
        let data = try JSONEncoder().encode(Record(channelID: channelID, state: archived))
        let values = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            try check(SecItemAdd(item as CFDictionary, nil))
        } else {
            try check(status)
        }
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private static func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}

#if DEBUG
@MainActor
final class FixtureYouTubeOAuthBackend: YouTubeOAuthBackend {
    let isConfigured: Bool
    private var savedChannelID: String?

    init(configured: Bool) {
        self.isConfigured = configured
    }

    func loadSaved() -> (channelID: String, session: any YouTubeOAuthSession)? { nil }

    func authorize() async throws -> any YouTubeOAuthSession {
        let selectBrand = savedChannelID == FixtureYouTubeSubscriptions.personal.id
        return FixtureSession(initialToken: selectBrand ? "brand" : "personal-initial",
                              refreshedToken: selectBrand ? "brand" : "personal-refreshed")
    }

    func save(_ session: any YouTubeOAuthSession, channelID: String) throws {
        savedChannelID = channelID
    }

    func removeSaved() throws {
        savedChannelID = nil
    }

    func handle(_ url: URL) {}

    @MainActor
    private final class FixtureSession: YouTubeOAuthSession {
        let isAuthorized = true
        private let initialToken: String
        private let refreshedToken: String
        private var issuedInitial = false

        init(initialToken: String, refreshedToken: String) {
            self.initialToken = initialToken
            self.refreshedToken = refreshedToken
        }

        func freshAccessToken() async throws -> String {
            if !issuedInitial {
                issuedInitial = true
                return initialToken
            }
            return refreshedToken
        }
    }
}

struct FixtureYouTubeSubscriptions: YouTubeSubscriptionsFetching {
    static let personal = ChannelSummary(id: "UC0000000000000000000011", name: "Personal Channel")
    static let brand = ChannelSummary(id: "UC0000000000000000000012", name: "Brand Channel")
    private static let lofi = ChannelSummary(id: "UC0000000000000000000001", name: "Lofi Studio")
    private static let nature = ChannelSummary(id: "UC0000000000000000000002", name: "Nature Notes")

    func authorizedChannel(accessToken: String) async throws -> ChannelSummary? {
        accessToken == "brand" ? Self.brand : Self.personal
    }

    func subscriptions(accessToken: String, channelID: String) async throws -> [ChannelSummary] {
        accessToken == "personal-initial" ? [Self.lofi] : [Self.nature]
    }
}

struct FixtureYouTubeMusicLibrary: YouTubeMusicLibraryFetching {
    func playlists(accessToken: String) async throws -> [YouTubeAccountPlaylist] {
        [YouTubeAccountPlaylist(id: "PL0000000000000000000000000000001", title: "Road Trip", itemCount: 2)]
    }

    func tracks(accessToken: String, playlistID: String) async throws -> [MusicTrack] {
        [MusicTrack(id: "M7lc1UVf-VE", title: "Track 1", artist: "Artist"),
         MusicTrack(id: "9bZkp7q19f0", title: "Track 2", artist: "Artist")]
    }

    func likedMusic(accessToken: String) async throws -> [MusicTrack] {
        [MusicTrack(id: "dQw4w9WgXcQ", title: "Liked Track", artist: "Artist")]
    }
}
#endif
