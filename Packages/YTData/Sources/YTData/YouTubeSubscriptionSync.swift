import Core
import Foundation
import Observation

public protocol YouTubeSubscriptionsFetching: Sendable {
    func authorizedChannel(accessToken: String) async throws -> ChannelSummary?
    func subscriptions(accessToken: String, channelID: String) async throws -> [ChannelSummary]
}

extension YouTubeSubscriptionsClient: YouTubeSubscriptionsFetching {}

@MainActor
public protocol YouTubeOAuthSession: AnyObject {
    var isAuthorized: Bool { get }
    func freshAccessToken() async throws -> String
}

@MainActor
public protocol YouTubeOAuthBackend: AnyObject {
    var isConfigured: Bool { get }
    func loadSaved() -> (channelID: String, session: any YouTubeOAuthSession)?
    func authorize() async throws -> any YouTubeOAuthSession
    func save(_ session: any YouTubeOAuthSession, channelID: String) throws
    func removeSaved() throws
    func handle(_ url: URL)
}

@MainActor
@Observable
public final class YouTubeSubscriptionSync {
    public private(set) var isWorking = false
    public private(set) var message: String?
    public private(set) var failure: String?
    public private(set) var requiresSignIn = false

    private let library: any YouTubeSubscriptionStore
    private let auth: any YouTubeOAuthBackend
    private let client: any YouTubeSubscriptionsFetching
    private let now: @MainActor () -> Date
    private var authorization: (any YouTubeOAuthSession)?
    private var activeChannelID: String?
    private var hasCheckedSession = false

    public init(
        library: any YouTubeSubscriptionStore,
        auth: any YouTubeOAuthBackend,
        client: any YouTubeSubscriptionsFetching = YouTubeSubscriptionsClient(),
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.library = library
        self.auth = auth
        self.client = client
        self.now = now
        if auth.isConfigured, let saved = auth.loadSaved() {
            authorization = saved.session
            activeChannelID = saved.channelID
        }
        if let savedChannel = library.youTubeChannel, savedChannel.id != activeChannelID {
            library.hideYouTubeSubscriptions()
        }
    }

    public var isConfigured: Bool { auth.isConfigured }
    public var channel: ChannelSummary? { library.youTubeChannel }
    public var updatedAt: Date? { library.youTubeSubscriptionsUpdatedAt }
    public var isConnected: Bool { activeChannelID != nil }
    public var needsSignIn: Bool { isConfigured && (!isConnected || requiresSignIn) }

    public func handle(_ url: URL) {
        auth.handle(url)
    }

    @discardableResult
    public func signIn() async -> ChannelSummary? {
        guard isConfigured, !isWorking else { return nil }
        isWorking = true
        message = nil
        failure = nil
        defer { isWorking = false }
        let switching = isConnected && !requiresSignIn
        do {
            let session = try await auth.authorize()
            let previousChannelID = activeChannelID
            try await synchronize(session, expectedChannelID: nil)
            if switching, previousChannelID == activeChannelID {
                message = String(localized: "YouTube authorized the same channel. If Google does not offer your channel, check your default YouTube channel.")
            }
            return channel
        } catch {
            report(error)
            return nil
        }
    }

    public func refresh(force: Bool = false) async {
        guard isConfigured, !isWorking, !requiresSignIn,
              let channelID = activeChannelID, let authorization else { return }
        if !force, hasCheckedSession, let updatedAt, now().timeIntervalSince(updatedAt) < 15 * 60 { return }

        isWorking = true
        message = nil
        failure = nil
        defer { isWorking = false }
        do {
            try await synchronize(authorization, expectedChannelID: channelID)
        } catch {
            if !authorization.isAuthorized || (error as? CatalogError) == .httpStatus(401) || error is MissingYouTubeChannel {
                requiresSignIn = true
            }
            report(error)
        }
    }

    /// A current token for the connected channel, for other read-only YouTube requests.
    public func accessToken() async throws -> String {
        guard isConnected, !requiresSignIn, let authorization else { throw CatalogError.httpStatus(401) }
        do {
            return try await authorization.freshAccessToken()
        } catch {
            if !authorization.isAuthorized { requiresSignIn = true }
            throw error
        }
    }

    public func signOut() {
        guard !isWorking else { return }
        do {
            try auth.removeSaved()
            authorization = nil
            activeChannelID = nil
            hasCheckedSession = false
            requiresSignIn = false
            message = nil
            failure = nil
            library.hideYouTubeSubscriptions()
            try library.clearYouTubeSubscriptions()
        } catch {
            report(error)
        }
    }

    private func synchronize(_ session: any YouTubeOAuthSession, expectedChannelID: String?) async throws {
        let token = try await session.freshAccessToken()
        guard let channel = try await client.authorizedChannel(accessToken: token),
              expectedChannelID == nil || channel.id == expectedChannelID else {
            throw MissingYouTubeChannel()
        }
        if expectedChannelID != nil {
            try auth.save(session, channelID: channel.id)
        }
        let channels = try await client.subscriptions(accessToken: token, channelID: channel.id)
        try Task.checkCancellation()
        if expectedChannelID == nil {
            try auth.save(session, channelID: channel.id)
        }
        do {
            try library.replaceYouTubeSubscriptions(channels, for: channel)
        } catch {
            if expectedChannelID == nil {
                if let authorization, let activeChannelID {
                    try? auth.save(authorization, channelID: activeChannelID)
                } else {
                    try? auth.removeSaved()
                }
            }
            throw error
        }
        authorization = session
        activeChannelID = channel.id
        hasCheckedSession = true
        requiresSignIn = false
    }

    private func report(_ error: any Error) {
        guard !Task.isCancelled, !(error is CancellationError) else { return }
        if error is MissingYouTubeChannel {
            failure = String(localized: "No YouTube channel was confirmed. Choose your channel in the Google sign-in window.")
        } else if (error as? CatalogError) == .serviceDisabled {
            failure = String(localized: "YouTube Data API v3 is disabled in TiTube's Google Cloud project. Enable it, then sync again.")
        } else {
            failure = String(localized: "Unable to sync YouTube subscriptions. Please try again.")
        }
    }
}

private struct MissingYouTubeChannel: Error {}
