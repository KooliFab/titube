import Core
import Foundation
import Network
import Observation

@MainActor
@Observable
public final class RemoteTVClient: RemoteTVCasting {
    public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    public static let bonjourServiceType = "_titube._tcp"
    public static let defaultPort = 8765
    private static let manualAddressKey = "remoteTV.manualAddress"
    private static let selectedDeviceIDKey = "remoteTV.selectedDeviceID"

    public private(set) var devices: [RemoteTVDevice] = []
    public private(set) var selectedDevice: RemoteTVDevice?
    public private(set) var manualAddress: String
    public private(set) var status: RemoteTVStatus?
    public private(set) var isDiscovering = false
    public private(set) var isReachable = false
    public var isConnecting: Bool { validatingAddress || (!isReachable && refreshingStatus != nil) }
    private var validatingAddress = false
    private var refreshingStatus: Int?
    public private(set) var isSending = false
    public private(set) var lastError: String?
    public private(set) var manualAddressError: String?
    public private(set) var accessToken: String

    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let fetch: Fetch
    @ObservationIgnored private let tokenStore: (any RemoteTVTokenStore)?
    @ObservationIgnored private var discoveredDevices: [String: RemoteTVDevice] = [:]
    @ObservationIgnored private var discoveredEndpoints: [String: (name: String, endpoint: NWEndpoint)] = [:]
    @ObservationIgnored private var manualDevice: RemoteTVDevice?
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var resolvers: [String: BonjourHostResolver] = [:]
    @ObservationIgnored private var lastResolveAttempt: [String: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var savedSelectedID: String?

    public init(
        defaults: UserDefaults? = .standard,
        tokenStore: (any RemoteTVTokenStore)? = RemoteTVKeychainTokenStore(),
        fetch: @escaping Fetch = RemoteTVClient.defaultFetch
    ) {
        self.defaults = defaults
        self.fetch = fetch
        self.tokenStore = tokenStore
        self.accessToken = tokenStore?.load() ?? ""
        let storedAddress = defaults?.string(forKey: Self.manualAddressKey) ?? ""
        self.manualAddress = storedAddress
        self.savedSelectedID = defaults?.string(forKey: Self.selectedDeviceIDKey)
        if let parsed = RemoteTVDevice.parseManualAddress(storedAddress, defaultPort: Self.defaultPort) {
            self.manualDevice = parsed
        }
        rebuildDevices()
    }

    deinit {
        browser?.cancel()
        pollTask?.cancel()

    }

    public static func defaultFetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 6
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        return try await session.data(for: request)
    }

    public func startDiscovery() {
        guard browser == nil else { return }
        let params = NWParameters()
        params.includePeerToPeer = true
        let descriptor = NWBrowser.Descriptor.bonjour(type: Self.bonjourServiceType, domain: nil)
        let browser = NWBrowser(for: descriptor, using: params)
        self.browser = browser
        isDiscovering = true

        browser.stateUpdateHandler = { [weak self, weak browser] state in
            Task { @MainActor [weak self] in
                guard let self, let browser, self.browser === browser else { return }
                switch state {
                case .ready:
                    self.isDiscovering = true
                case .waiting, .failed, .cancelled:
                    self.isDiscovering = false
                    if self.selectedDevice == nil { self.lastError = String(localized: "Bonjour discovery unavailable.") }
                default:
                    break
                }
            }
        }

        browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
            Task { @MainActor [weak self] in
                guard let self, let browser, self.browser === browser else { return }
                self.handleBrowseResults(results)
            }
        }

        browser.start(queue: DispatchQueue(label: "org.titube.app.remotetv.bonjour"))
        startPollingIfNeeded()
        if selectedDevice != nil {
            Task { await self.refreshStatus() }
        }
    }

    public func stopDiscovery() {
        browser?.cancel()
        browser = nil
        isDiscovering = false
        for resolver in resolvers.values { resolver.cancel() }
        resolvers.removeAll()
        discoveredEndpoints.removeAll()
        discoveredDevices.removeAll()
        lastResolveAttempt.removeAll()
        pollTask?.cancel()
        pollTask = nil
        isReachable = false
        refreshingStatus = nil
        statusEpoch += 1
    }

    public func selectDevice(_ device: RemoteTVDevice?) {
        if selectedDevice?.id != device?.id {
            statusEpoch += 1
            refreshingStatus = nil
            status = nil
            isReachable = false
        }
        selectedDevice = device
        savedSelectedID = device?.id
        defaults?.set(device?.id, forKey: Self.selectedDeviceIDKey)
        lastError = nil
        if device == nil {
            status = nil
            isReachable = false
        } else {
            startPollingIfNeeded()
            Task { await self.refreshStatus() }
        }
    }

    @discardableResult
    public func setManualAddress(_ address: String) async -> Bool {
        guard !validatingAddress, !isSending else { return false }
        manualAddressError = nil
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            manualAddress = ""
            manualDevice = nil
            defaults?.removeObject(forKey: Self.manualAddressKey)
            if selectedDevice?.isManual == true { selectDevice(nil) }
            rebuildDevices()
            await retryConnection()
            return true
        }
        guard var device = RemoteTVDevice.parseManualAddress(trimmed, defaultPort: Self.defaultPort) else {
            manualAddressError = String(localized: "Invalid address (example: 192.168.1.50 or titube-tv.local).")
            return false
        }

        statusEpoch += 1
        refreshingStatus = nil
        validatingAddress = true
        defer { validatingAddress = false }
        do {
            let decoded = try await readStatus(from: device)
            try Task.checkCancellation()
            if !decoded.deviceName.isEmpty { device.name = decoded.deviceName }
            statusEpoch += 1
            refreshingStatus = nil
            manualDevice = device
            manualAddress = trimmed
            defaults?.set(trimmed, forKey: Self.manualAddressKey)
            selectedDevice = device
            savedSelectedID = device.id
            defaults?.set(device.id, forKey: Self.selectedDeviceIDKey)
            applyStatus(decoded, for: device)
            startPollingIfNeeded()
            return true
        } catch RemoteTVClientError.needsAccessToken {
            manualAddressError = Self.needsTokenMessage
            return false
        } catch {
            manualAddressError = String(localized: "Unable to validate address \"\(trimmed)\".")
            return false
        }
    }

    /// Saves the receiver's access token and checks the connection again with it.
    public func setAccessToken(_ token: String) async {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        accessToken = trimmed
        tokenStore?.save(trimmed)
        statusEpoch += 1
        refreshingStatus = nil
        await refreshStatus()
    }

    public func retryConnection() async {
        if selectedDevice == nil {
            lastError = nil
            if resolvers.isEmpty {
                browser?.cancel()
                browser = nil
            }
        }
        startDiscovery()
        if let device = selectedDevice, !device.isManual { reResolveBonjourDevice(id: device.id) }
        await refreshStatus()
    }

    @ObservationIgnored private var statusEpoch = 0

    public func refreshStatus() async {
        guard !isSending, !validatingAddress, refreshingStatus == nil, let device = selectedDevice else { return }
        statusEpoch += 1
        let epoch = statusEpoch
        refreshingStatus = epoch
        defer { if refreshingStatus == epoch { refreshingStatus = nil } }
        do {
            let decoded = try await readStatus(from: device)
            guard epoch == statusEpoch, device.id == selectedDevice?.id else { return }
            applyStatus(decoded, for: device)
        } catch {
            guard epoch == statusEpoch, device.id == selectedDevice?.id else { return }
            isReachable = false
            if case RemoteTVClientError.needsAccessToken = error {
                lastError = Self.needsTokenMessage
                return
            }
            lastError = String(localized: "Unable to read status from \(device.name).")
            if !device.isManual { reResolveBonjourDevice(id: device.id) }
        }
    }

    private func readStatus(from device: RemoteTVDevice) async throws -> RemoteTVStatus {
        guard let url = device.baseURL else { throw URLError(.badURL) }
        let (data, response) = try await fetch(authorized(URLRequest(url: url.appendingPathComponent("status"))))
        if (response as? HTTPURLResponse)?.statusCode == 401 { throw RemoteTVClientError.needsAccessToken }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(RemoteTVStatus.self, from: data)
    }

    private func applyStatus(_ decoded: RemoteTVStatus, for device: RemoteTVDevice) {
        status = decoded
        isReachable = true
        lastError = decoded.error
        updateDeviceName(id: device.id, name: decoded.deviceName)
    }

    @discardableResult
    public func play(
        video: VideoSummary,
        startSeconds: TimeInterval = 0,
        maxHeight: Int = 1080,
        sponsorBlock: Bool = true
    ) async -> Bool {
        await play(
            videoID: video.id,
            title: video.title,
            startSeconds: startSeconds,
            maxHeight: maxHeight,
            sponsorBlock: sponsorBlock
        )
    }

    @discardableResult
    public func play(
        videoID: String,
        title: String,
        startSeconds: TimeInterval = 0,
        maxHeight: Int = 1080,
        sponsorBlock: Bool = true
    ) async -> Bool {
        let payload = PlayPayload(
            videoID: videoID,
            title: title,
            startSeconds: max(0, startSeconds),
            maxHeight: maxHeight,
            sponsorBlock: sponsorBlock
        )
        return await postCommand(path: "play", body: payload)
    }

    @discardableResult
    public func enqueue(
        video: VideoSummary,
        maxHeight: Int = 1080,
        sponsorBlock: Bool = true
    ) async -> Bool {
        let payload = PlayPayload(
            videoID: video.id,
            title: video.title,
            startSeconds: 0,
            maxHeight: maxHeight,
            sponsorBlock: sponsorBlock
        )
        return await postCommand(path: "queue", body: payload)
    }

    public func next() async {
        guard isReachable, status?.queue?.isEmpty == false else { return }
        _ = await postCommand(path: "next", body: EmptyPayload())
    }

    public func togglePlayPause() async {
        _ = await postCommand(path: "toggle", body: EmptyPayload())
    }

    public func seek(to seconds: TimeInterval) async {
        _ = await postCommand(path: "seek", body: SeekPayload(seconds: max(0, seconds), delta: nil))
    }

    public func seek(delta: TimeInterval) async {
        _ = await postCommand(path: "seek", body: SeekPayload(seconds: nil, delta: delta))
    }

    public func setVolume(_ volume: Double) async {
        let clamped = min(1, max(0, volume))
        _ = await postCommand(path: "volume", body: VolumePayload(volume: clamped, muted: nil))
    }

    public func setMuted(_ muted: Bool) async {
        _ = await postCommand(path: "volume", body: VolumePayload(volume: nil, muted: muted))
    }

    public func stop() async {
        _ = await postCommand(path: "stop", body: EmptyPayload())
    }

    // MARK: - Private Networking

    private static var needsTokenMessage: String {
        String(localized: "The TV receiver needs its access token. Enter it in Settings.")
    }

    private func authorized(_ request: URLRequest) -> URLRequest {
        guard !accessToken.isEmpty else { return request }
        var request = request
        request.setValue(accessToken, forHTTPHeaderField: "X-TiTube-Token")
        return request
    }

    private func postCommand<Body: Encodable>(path: String, body: Body) async -> Bool {
        guard let device = selectedDevice ?? devices.first, let base = device.baseURL else {
            lastError = String(localized: "No TV receiver selected.")
            return false
        }
        guard isReachable, !isSending, !validatingAddress else { return false }
        statusEpoch += 1
        let epoch = statusEpoch
        refreshingStatus = nil
        isSending = true
        defer { isSending = false }

        var req = URLRequest(url: base.appendingPathComponent(path))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            req.httpBody = try JSONEncoder().encode(body)
            let (data, response) = try await fetch(authorized(req))
            guard selectedDevice?.id == device.id, epoch == statusEpoch else { return false }
            guard let http = response as? HTTPURLResponse else {
                lastError = String(localized: "Invalid response from the TV receiver.")
                isReachable = false
                return false
            }
            guard http.statusCode != 401 else {
                lastError = Self.needsTokenMessage
                return false
            }
            guard (200..<300).contains(http.statusCode) else {
                let errPayload = try? JSONDecoder().decode(ErrorPayload.self, from: data)
                lastError = errPayload?.error ?? String(localized: "TV receiver error (HTTP \(http.statusCode)).")
                return false
            }
            if let decoded = try? JSONDecoder().decode(RemoteTVStatus.self, from: data) {
                status = decoded
                lastError = decoded.error
                updateDeviceName(id: device.id, name: decoded.deviceName)
            } else {
                lastError = String(localized: "Unreadable playback status.")
                return false
            }
            isReachable = true
            startPollingIfNeeded()
            return status?.error == nil
        } catch {
            guard selectedDevice?.id == device.id, epoch == statusEpoch else { return false }
            isReachable = false
            lastError = String(localized: "Unable to reach \(device.name) (\(device.addressDisplay)).")
            if !device.isManual {
                reResolveBonjourDevice(id: device.id)
            }
            return false
        }
    }

    private func handleBrowseResults(_ results: Set<NWBrowser.Result>) {
        var activeKeys = Set<String>()
        for result in results {
            guard case let .service(name, type, domain, _) = result.endpoint else { continue }
            let key = "\(name).\(type).\(domain)"
            activeKeys.insert(key)
            discoveredEndpoints[key] = (name: name, endpoint: result.endpoint)
            if discoveredDevices[key] == nil && resolvers[key] == nil {
                resolveBonjourEndpoint(key: key, name: name, endpoint: result.endpoint)
            }
        }
        let stale = Set(discoveredDevices.keys).union(discoveredEndpoints.keys).subtracting(activeKeys)
        for key in stale {
            discoveredDevices.removeValue(forKey: key)
            discoveredEndpoints.removeValue(forKey: key)
            lastResolveAttempt.removeValue(forKey: key)
            resolvers.removeValue(forKey: key)?.cancel()
        }
        if !stale.isEmpty {
            rebuildDevices()
        }
    }

    private func reResolveBonjourDevice(id: String) {
        guard resolvers[id] == nil else { return }
        let now = ContinuousClock.now
        if let previous = lastResolveAttempt[id], now - previous < .seconds(5) {
            return
        }
        lastResolveAttempt[id] = now

        if let entry = discoveredEndpoints[id] {
            resolveBonjourEndpoint(key: id, name: entry.name, endpoint: entry.endpoint)
        } else if browser != nil {
            // Restart Bonjour browser to force a fresh mDNS query if the endpoint vanished.
            browser?.cancel()
            browser = nil
            discoveredDevices.removeValue(forKey: id)
            startDiscovery()
        }
    }

    private func resolveBonjourEndpoint(key: String, name: String, endpoint: NWEndpoint) {
        guard case let .service(_, type, domain, _) = endpoint else { return }
        let resolver = BonjourHostResolver(name: name, type: type, domain: domain) { [weak self] host, port in
            guard let self, self.resolvers.removeValue(forKey: key) != nil,
                  self.discoveredEndpoints[key] != nil else { return }
            guard let host else {
                if self.selectedDevice == nil { self.lastError = String(localized: "Could not resolve the TV receiver's Bonjour address.") }
                return
            }
            let device = RemoteTVDevice(id: key, name: name, host: host, port: port)
            self.discoveredDevices[key] = device
            self.rebuildDevices()
            if self.selectedDevice?.id == key {
                Task { await self.refreshStatus() }
            }
        }
        resolvers[key] = resolver
        resolver.start()
    }

    private func updateDeviceName(id: String, name: String) {
        guard !name.isEmpty else { return }
        if manualDevice?.id == id {
            manualDevice?.name = name
        }
        for (key, var dev) in discoveredDevices where dev.id == id {
            dev.name = name
            discoveredDevices[key] = dev
        }
        if selectedDevice?.id == id {
            selectedDevice?.name = name
        }
        rebuildDevices()
    }

    private func rebuildDevices() {
        var list = discoveredDevices.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        if let manual = manualDevice {
            let matching: (RemoteTVDevice) -> Bool = {
                $0.host.caseInsensitiveCompare(manual.host) == .orderedSame && $0.port == manual.port
            }
            if selectedDevice?.id == manual.id {
                list.removeAll(where: matching)
                list.append(manual)
            } else if !list.contains(where: matching) {
                list.append(manual)
            }
        }
        devices = list

        if let current = selectedDevice, let updated = list.first(where: { $0.id == current.id }) {
            selectedDevice = updated
        } else if let savedID = savedSelectedID, let restored = list.first(where: { $0.id == savedID }) {
            selectedDevice = restored
        } else if selectedDevice == nil, let first = list.first {
            selectedDevice = first
        }
    }

    private func startPollingIfNeeded() {
        guard pollTask == nil else { return }
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled, let self else { break }
                if self.selectedDevice != nil {
                    await self.refreshStatus()
                }
            }
        }
    }
}

private struct PlayPayload: Encodable {
    let videoID: String
    let title: String
    let startSeconds: TimeInterval
    let maxHeight: Int
    let sponsorBlock: Bool
}

private struct SeekPayload: Encodable {
    let seconds: TimeInterval?
    let delta: TimeInterval?
}

private struct VolumePayload: Encodable {
    let volume: Double?
    let muted: Bool?
}

private struct EmptyPayload: Encodable {}

private struct ErrorPayload: Decodable {
    let error: String?
}

/// Pick the address used for HTTP requests to a resolved Bonjour service.
enum BonjourAddress {
    /// Prefer a numeric IPv4 address: resolving a `.local` hostname again for every request can
    /// stall past the request timeout, and IPv6 link-local addresses need a scope that URLs drop.
    /// Falls back to the SRV hostname when the service has no IPv4 address.
    static func preferred(addresses: [Data], hostName: String?) -> String? {
        if let ipv4 = ipv4(in: addresses) { return ipv4 }
        guard let hostName, !hostName.isEmpty else { return nil }
        return hostName.hasSuffix(".") ? String(hostName.dropLast()) : hostName
    }

    /// The first routable (non link-local) IPv4 address, if any.
    static func ipv4(in addresses: [Data]) -> String? {
        for data in addresses {
            let ipv4: String? = data.withUnsafeBytes { raw in
                guard raw.count >= MemoryLayout<sockaddr_in>.size,
                      raw.load(fromByteOffset: 1, as: UInt8.self) == UInt8(AF_INET) else { return nil }
                var address = raw.loadUnaligned(as: sockaddr_in.self).sin_addr
                var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                guard inet_ntop(AF_INET, &address, &buffer, socklen_t(buffer.count)) != nil else { return nil }
                return String(cString: buffer)
            }
            if let ipv4, !ipv4.hasPrefix("169.254.") { return ipv4 }
        }
        return nil
    }
}

@MainActor
private final class BonjourHostResolver: NSObject, @preconcurrency NetServiceDelegate {
    private let service: NetService
    private var completion: ((String?, Int) -> Void)?
    private var fallback: String?
    private var fallbackTask: Task<Void, Never>?

    init(name: String, type: String, domain: String, completion: @escaping (String?, Int) -> Void) {
        service = NetService(domain: domain, type: type.hasSuffix(".") ? type : type + ".", name: name)
        self.completion = completion
    }

    func start() {
        service.delegate = self
        service.resolve(withTimeout: 5)
    }

    func cancel() {
        completion = nil
        fallbackTask?.cancel()
        fallbackTask = nil
        service.stop()
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard sender.port > 0 else { return }
        let addresses = sender.addresses ?? []
        if let ipv4 = BonjourAddress.ipv4(in: addresses) {
            finish(host: ipv4, port: sender.port)
            return
        }
        // Resolution reports addresses as they arrive, often IPv6 first: give IPv4 a moment.
        fallback = BonjourAddress.preferred(addresses: addresses, hostName: sender.hostName)
        guard fallbackTask == nil else { return }
        fallbackTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, !Task.isCancelled else { return }
            self.finish(host: self.fallback, port: self.service.port)
        }
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        finish(host: fallback, port: fallback == nil ? 0 : sender.port)
    }

    private func finish(host: String?, port: Int) {
        let callback = completion
        cancel()
        callback?(host, port)
    }
}

enum RemoteTVClientError: Error {
    /// The receiver answered 401: it has `TITUBE_TV_TOKEN` set and the token is missing or wrong.
    case needsAccessToken
}
