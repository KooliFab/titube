import Core
import Foundation
import Observation
import Testing
@testable import YTData

@MainActor
struct YouTubeSubscriptionSyncTests {
    private let personal = ChannelSummary(id: "UC0000000000000000000011", name: "Personal Channel")
    private let brand = ChannelSummary(id: "UC0000000000000000000012", name: "Brand Channel")
    private let lofi = ChannelSummary(id: "UC0000000000000000000001", name: "Lofi Studio")
    private let nature = ChannelSummary(id: "UC0000000000000000000002", name: "Nature Journal")

    @Test func signInSavesCredentialsAndNotifiesWhenSwitchingToSameChannel() async {
        let store = InMemoryYouTubeStore()
        let auth = FakeOAuthBackend()
        let client = FakeSubscriptionsClient(
            channelsByToken: ["tok-1": personal, "tok-2": personal],
            subscriptionsByToken: ["tok-1": [lofi], "tok-2": [lofi]]
        )
        auth.queuedSessions = [FakeOAuthSession(token: "tok-1"), FakeOAuthSession(token: "tok-2")]
        let sync = YouTubeSubscriptionSync(library: store, auth: auth, client: client)

        let signed = await sync.signIn()
        #expect(signed == personal)
        #expect(sync.isConnected)
        #expect(!sync.needsSignIn)
        #expect(auth.saved?.channelID == personal.id)
        #expect(store.subscriptions == [lofi])
        #expect(sync.message == nil)

        let reswitched = await sync.signIn()
        #expect(reswitched == personal)
        #expect(sync.message?.contains("same channel") == true)
    }

    @Test func signInRollsBackCredentialsWhenStorePersistenceFails() async {
        let store = InMemoryYouTubeStore()
        let auth = FakeOAuthBackend()
        let first = FakeOAuthSession(token: "tok-1")
        let second = FakeOAuthSession(token: "tok-2")
        let client = FakeSubscriptionsClient(
            channelsByToken: ["tok-1": personal, "tok-2": brand],
            subscriptionsByToken: ["tok-1": [lofi], "tok-2": [nature]]
        )
        let sync = YouTubeSubscriptionSync(library: store, auth: auth, client: client)

        // First sign-in fails during persistence -> keychain must be cleared.
        store.shouldFailReplace = true
        auth.queuedSessions = [first]
        #expect(await sync.signIn() == nil)
        #expect(auth.saved == nil)
        #expect(!sync.isConnected)
        #expect(sync.failure != nil)

        // Successful first sign-in, then failing channel switch -> previous credentials restored.
        store.shouldFailReplace = false
        auth.queuedSessions = [first, second]
        #expect(await sync.signIn() == personal)
        #expect(auth.saved?.channelID == personal.id)

        store.shouldFailReplace = true
        #expect(await sync.signIn() == nil)
        #expect(auth.saved?.channelID == personal.id)
        #expect(auth.saved?.session === first)
        #expect(store.youTubeChannel == personal)
    }

    @Test func refreshThrottlesForFifteenMinutesUnlessForced() async {
        var currentTime = Date(timeIntervalSince1970: 1_000_000)
        let store = InMemoryYouTubeStore(now: { currentTime })
        let auth = FakeOAuthBackend()
        let session = FakeOAuthSession(tokens: ["tok-1", "tok-2", "tok-3"])
        auth.queuedSessions = [session]
        let client = FakeSubscriptionsClient(
            channelsByToken: ["tok-1": personal, "tok-2": personal, "tok-3": personal],
            subscriptionsByToken: ["tok-1": [lofi], "tok-2": [nature], "tok-3": [lofi, nature]]
        )
        let sync = YouTubeSubscriptionSync(library: store, auth: auth, client: client, now: { currentTime })

        _ = await sync.signIn()
        #expect(store.subscriptions == [lofi])

        currentTime.addTimeInterval(14 * 60)
        await sync.refresh()
        #expect(store.subscriptions == [lofi])

        await sync.refresh(force: true)
        #expect(store.subscriptions == [nature])

        currentTime.addTimeInterval(15 * 60)
        await sync.refresh()
        #expect(store.subscriptions == [lofi, nature])
    }

    @Test func refreshRequiresSignInOnUnauthorizedOrChannelMismatch() async {
        let store = InMemoryYouTubeStore()
        let auth = FakeOAuthBackend()
        let session = FakeOAuthSession(tokens: ["tok-1", "tok-401"])
        auth.queuedSessions = [session]
        let client = FakeSubscriptionsClient(
            channelsByToken: ["tok-1": personal],
            subscriptionsByToken: ["tok-1": [lofi]],
            errorsByToken: ["tok-401": CatalogError.httpStatus(401)]
        )
        let sync = YouTubeSubscriptionSync(library: store, auth: auth, client: client)

        _ = await sync.signIn()
        await sync.refresh(force: true)
        #expect(sync.requiresSignIn)
        #expect(sync.needsSignIn)
        #expect(sync.failure != nil)
    }

    @Test func startupHidesMismatchedCacheAndSignOutClearsState() async {
        let store = InMemoryYouTubeStore()
        try? store.replaceYouTubeSubscriptions([lofi], for: personal)
        let auth = FakeOAuthBackend()
        // Keychain has no saved session, so cached YouTube subscriptions must be hidden on launch.
        let sync = YouTubeSubscriptionSync(library: store, auth: auth, client: FakeSubscriptionsClient())
        #expect(store.youTubeChannel == nil)
        #expect(!sync.isConnected)

        auth.queuedSessions = [FakeOAuthSession(token: "tok-1")]
        let connected = YouTubeSubscriptionSync(
            library: store,
            auth: auth,
            client: FakeSubscriptionsClient(channelsByToken: ["tok-1": personal], subscriptionsByToken: ["tok-1": [lofi]])
        )
        _ = await connected.signIn()
        #expect(connected.isConnected)

        connected.signOut()
        #expect(!connected.isConnected)
        #expect(auth.saved == nil)
        #expect(store.youTubeChannel == nil)
        #expect(store.subscriptions.isEmpty)
    }

    @Test func cancelledAuthorizationLeavesFailureEmpty() async {
        let store = InMemoryYouTubeStore()
        let auth = FakeOAuthBackend()
        auth.authorizeError = CancellationError()
        let sync = YouTubeSubscriptionSync(library: store, auth: auth, client: FakeSubscriptionsClient())

        #expect(await sync.signIn() == nil)
        #expect(sync.failure == nil)
        #expect(!sync.isWorking)
    }
}

@MainActor
@Observable
private final class InMemoryYouTubeStore: YouTubeSubscriptionStore {
    var youTubeChannel: ChannelSummary?
    var youTubeSubscriptionsUpdatedAt: Date?
    var subscriptions: [ChannelSummary] = []
    var shouldFailReplace = false
    private let now: () -> Date

    init(now: @escaping () -> Date = { Date() }) {
        self.now = now
    }

    func replaceYouTubeSubscriptions(_ incoming: [ChannelSummary], for channel: ChannelSummary) throws {
        if shouldFailReplace { throw URLError(.cannotWriteToFile) }
        subscriptions = incoming
        youTubeChannel = channel
        youTubeSubscriptionsUpdatedAt = now()
    }

    func clearYouTubeSubscriptions() throws {
        hideYouTubeSubscriptions()
    }

    func hideYouTubeSubscriptions() {
        subscriptions = []
        youTubeChannel = nil
        youTubeSubscriptionsUpdatedAt = nil
    }
}

@MainActor
private final class FakeOAuthSession: YouTubeOAuthSession {
    var isAuthorized = true
    private var tokens: [String]

    init(token: String) { self.tokens = [token] }
    init(tokens: [String]) { self.tokens = tokens }

    func freshAccessToken() async throws -> String {
        guard !tokens.isEmpty else { throw CatalogError.invalidResponse }
        return tokens.count > 1 ? tokens.removeFirst() : tokens[0]
    }
}

@MainActor
private final class FakeOAuthBackend: YouTubeOAuthBackend {
    var isConfigured = true
    var saved: (channelID: String, session: any YouTubeOAuthSession)?
    var queuedSessions: [any YouTubeOAuthSession] = []
    var authorizeError: (any Error)?

    func loadSaved() -> (channelID: String, session: any YouTubeOAuthSession)? { saved }

    func authorize() async throws -> any YouTubeOAuthSession {
        if let authorizeError { throw authorizeError }
        guard !queuedSessions.isEmpty else { throw CatalogError.invalidResponse }
        return queuedSessions.removeFirst()
    }

    func save(_ session: any YouTubeOAuthSession, channelID: String) throws {
        saved = (channelID, session)
    }

    func removeSaved() throws {
        saved = nil
    }

    func handle(_ url: URL) {}
}

private struct FakeSubscriptionsClient: YouTubeSubscriptionsFetching {
    var channelsByToken: [String: ChannelSummary] = [:]
    var subscriptionsByToken: [String: [ChannelSummary]] = [:]
    var errorsByToken: [String: any Error] = [:]

    func authorizedChannel(accessToken: String) async throws -> ChannelSummary? {
        if let error = errorsByToken[accessToken] { throw error }
        return channelsByToken[accessToken]
    }

    func subscriptions(accessToken: String, channelID: String) async throws -> [ChannelSummary] {
        if let error = errorsByToken[accessToken] { throw error }
        return subscriptionsByToken[accessToken] ?? []
    }
}
