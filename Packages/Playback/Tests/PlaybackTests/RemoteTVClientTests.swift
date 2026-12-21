import Core
import Foundation
@testable import Playback
import Testing

@Suite("RemoteTVClient")
struct RemoteTVClientTests {
    @Test("Manual address parsing supports bare host, host:port, and full URL")
    func manualAddressParsing() {
        let bare = RemoteTVDevice.parseManualAddress("192.168.1.50")
        #expect(bare?.host == "192.168.1.50")
        #expect(bare?.port == 8765)
        #expect(bare?.baseURL?.absoluteString == "http://192.168.1.50:8765")

        let withPort = RemoteTVDevice.parseManualAddress("titube-tv.local:9000")
        #expect(withPort?.host == "titube-tv.local")
        #expect(withPort?.port == 9000)

        let fullURL = RemoteTVDevice.parseManualAddress("http://192.168.1.100:8765/")
        #expect(fullURL?.host == "192.168.1.100")
        #expect(fullURL?.port == 8765)

        #expect(RemoteTVDevice.parseManualAddress("   ") == nil)
    }

    @Test("Play command sends videoID, startSeconds, and updates status")
    @MainActor
    func playCommandUpdatesStatus() async throws {
        let captured = RequestBox()
        let client = RemoteTVClient(defaults: nil) { request in
            await captured.append(request)
            let data: Data
            if request.url?.path == "/info" {
                data = Data(#"{"name":"TiTube TV (Living Room)"}"#.utf8)
            } else {
                let status = RemoteTVStatus(
                    deviceName: "TiTube TV (Living Room)",
                    state: "playing",
                    videoID: "dQw4w9WgXcQ",
                    title: "Test Video",
                    position: 42,
                    duration: 212,
                    volume: 0.8,
                    muted: false,
                    speed: 1,
                    isPlaying: true,
                    isPaused: false,
                    isBuffering: false,
                    sponsorBlockEnabled: true,
                    sponsorSegmentsCount: 2,
                    error: nil
                )
                data = try JSONEncoder().encode(status)
            }
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (data, response)
        }

        await client.setManualAddress("192.168.1.50")
        let ok = await client.play(
            videoID: "dQw4w9WgXcQ",
            title: "Test Video",
            startSeconds: 42,
            maxHeight: 1080,
            sponsorBlock: true
        )

        #expect(ok)
        #expect(client.isReachable)
        #expect(client.status?.videoID == "dQw4w9WgXcQ")
        #expect(client.status?.isPlaying == true)
        #expect(client.selectedDevice?.name == "TiTube TV (Living Room)")

        let playReq = await captured.first(path: "/play")
        #expect(playReq?.httpMethod == "POST")
        let body = try #require(playReq?.httpBody)
        let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        #expect(json?["videoID"] as? String == "dQw4w9WgXcQ")
        #expect(json?["startSeconds"] as? Double == 42)
    }

    @Test("Queue responses preserve duplicate entries, distinguish idle playback and use the next command")
    @MainActor
    func receiverQueue() async throws {
        let requests = RequestBox()
        let client = RemoteTVClient(defaults: nil) { request in
            await requests.append(request)
            var status = RemoteTVStatus(state: "playing", videoID: "M7lc1UVf-VE", isPlaying: true)
            let item = RemoteQueueItem(videoID: "dQw4w9WgXcQ", title: "Living Room")
            status.queue = await requests.count(path: "/next") == 0 ? [item, item] : []
            status.enqueued = false
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (try JSONEncoder().encode(status), response)
        }
        await client.setManualAddress("living-room.test")
        let received = await client.enqueue(video: VideoSummary(id: "M7lc1UVf-VE"), maxHeight: 720, sponsorBlock: false)
        #expect(received)
        #expect(client.status?.enqueued == false)
        #expect(client.status?.queue?.map(\.videoID) == ["dQw4w9WgXcQ", "dQw4w9WgXcQ"])
        #expect(await requests.first(path: "/queue") != nil)
        await client.next()
        await client.next()
        #expect(await requests.count(path: "/next") == 1)
        client.stopDiscovery()
    }

    @Test @MainActor
    func idleQueueStaysVisibleWhileDisconnectedAndCanResume() async {
        let requests = RequestBox()
        let client = RemoteTVClient(defaults: nil) { request in
            await requests.append(request)
            var status = RemoteTVStatus()
            status.queue = [RemoteQueueItem(videoID: "dQw4w9WgXcQ", title: "Up Next")]
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            return (try JSONEncoder().encode(status), response)
        }

        #expect(await client.setManualAddress("living-room.test"))
        client.stopDiscovery()
        #expect(client.hasReceiverActivity)
        #expect(!client.isReachable)
        await client.next()
        #expect(await requests.count(path: "/next") == 0)
        await client.refreshStatus()
        #expect(client.hasReceiverActivity)
        await client.next()
        #expect(await requests.count(path: "/next") == 1)
        client.stopDiscovery()
    }

    @Test @MainActor
    func invalidManualAddressDoesNotReplaceLastValidatedAddress() async {
        let client = RemoteTVClient(defaults: nil) { request in
            let url = try #require(request.url)
            let statusCode = url.host == "living-room.test" ? 200 : 404
            let response = try #require(HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil))
            return (try JSONEncoder().encode(RemoteTVStatus()), response)
        }
        #expect(await client.setManualAddress("living-room.test"))
        #expect(!(await client.setManualAddress("absent.test")))
        #expect(!(await client.setManualAddress("http://living-room.test/unexpected")))
        await client.refreshStatus()
        #expect(client.manualAddressError != nil)
        #expect(client.manualAddress == "living-room.test")
        #expect(client.selectedDevice?.host == "living-room.test")
        #expect(client.isReachable)
        client.stopDiscovery()
    }

    @Test("stopDiscovery preserves manual device while resetting Bonjour state")
    @MainActor
    func stopDiscoveryPreservesManualDevice() async {
        let client = RemoteTVClient(defaults: nil) { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (try JSONEncoder().encode(RemoteTVStatus()), response)
        }
        await client.setManualAddress("titube-tv.local")
        client.stopDiscovery()
        #expect(!client.isDiscovering)
        #expect(client.selectedDevice?.host == "titube-tv.local")
        #expect(client.selectedDevice?.port == 8765)
    }
}

private actor RequestBox {
    var requests: [URLRequest] = []
    func append(_ req: URLRequest) { requests.append(req) }
    func count(path: String) -> Int { requests.filter { $0.url?.path == path }.count }
    func first(path: String) -> URLRequest? { requests.first { $0.url?.path == path } }
}

@Suite("Bonjour address")
struct BonjourAddressTests {
    private func ipv4(_ text: String) -> Data {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        inet_pton(AF_INET, text, &address.sin_addr)
        return withUnsafeBytes(of: &address) { Data($0) }
    }

    private func ipv6(_ text: String) -> Data {
        var address = sockaddr_in6()
        address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        address.sin6_family = sa_family_t(AF_INET6)
        inet_pton(AF_INET6, text, &address.sin6_addr)
        return withUnsafeBytes(of: &address) { Data($0) }
    }

    @Test("A routable IPv4 address wins over IPv6, link-local IPv4 and the hostname")
    func prefersRoutableIPv4() {
        let addresses = [ipv6("fe80::1"), ipv4("169.254.3.4"), ipv4("192.168.1.50")]
        #expect(BonjourAddress.preferred(addresses: addresses, hostName: "tv.local.") == "192.168.1.50")
    }

    @Test("Without an IPv4 address the hostname is used, without its trailing dot")
    func fallsBackToHostname() {
        #expect(BonjourAddress.preferred(addresses: [ipv6("fe80::1")], hostName: "tv.local.") == "tv.local")
        #expect(BonjourAddress.preferred(addresses: [], hostName: nil) == nil)
    }
}

@Suite("RemoteTVClient access token")
struct RemoteTVClientAccessTokenTests {
    @Test("Requests carry the saved token, and a 401 asks for it")
    @MainActor
    func tokenIsSentAndMissingTokenIsReported() async throws {
        let captured = RequestBox()
        let store = RemoteTVMemoryTokenStore()
        let client = RemoteTVClient(defaults: nil, tokenStore: store) { request in
            await captured.append(request)
            let authorized = request.value(forHTTPHeaderField: "X-TiTube-Token") == "s3cret"
            let status = RemoteTVStatus(deviceName: "TV", state: "idle", videoID: nil, title: "")
            let response = HTTPURLResponse(
                url: request.url!, statusCode: authorized ? 200 : 401, httpVersion: nil, headerFields: nil
            )!
            return (authorized ? try JSONEncoder().encode(status) : Data(#"{"error":"Unauthorized."}"#.utf8), response)
        }
        client.selectDevice(RemoteTVDevice.parseManualAddress("livingroom.test"))

        await client.refreshStatus()
        #expect(!client.isReachable)
        #expect(client.lastError == String(localized: "The TV receiver needs its access token. Enter it in Settings."))

        await client.setAccessToken("  s3cret ")
        #expect(client.isReachable)
        #expect(store.load() == "s3cret")
        let last = try #require(await captured.requests.last)
        #expect(last.value(forHTTPHeaderField: "X-TiTube-Token") == "s3cret")

        let reopened = RemoteTVClient(defaults: nil, tokenStore: store) { _ in throw URLError(.cancelled) }
        #expect(reopened.accessToken == "s3cret")
    }
}
