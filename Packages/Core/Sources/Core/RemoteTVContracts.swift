import Foundation
import Observation

public struct RemoteTVDevice: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var name: String
    public var host: String
    public var port: Int
    public var isManual: Bool

    public init(
        id: String? = nil,
        name: String,
        host: String,
        port: Int = 8765,
        isManual: Bool = false
    ) {
        self.id = id ?? "\(host.lowercased()):\(port)"
        self.name = name
        self.host = host
        self.port = port
        self.isManual = isManual
    }

    public var addressDisplay: String {
        "\(host):\(port)"
    }

    public var baseURL: URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = port
        return components.url
    }

    public static func parseManualAddress(_ raw: String, defaultPort: Int = 8765) -> RemoteTVDevice? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        guard let parts = URLComponents(string: candidate), parts.scheme?.lowercased() == "http",
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/",
              let host = parts.host, !host.isEmpty else {
            return nil
        }
        let port = parts.port ?? defaultPort
        guard (1...65535).contains(port) else { return nil }
        return RemoteTVDevice(
            id: "manual:\(host.lowercased()):\(port)",
            name: "TiTube TV (\(host))",
            host: host,
            port: port,
            isManual: true
        )
    }
}

public struct RemoteQueueItem: Codable, Equatable, Sendable {
    public let videoID: String
    public let title: String

    public init(videoID: String, title: String) {
        self.videoID = videoID
        self.title = title
    }
}

public struct RemoteTVStatus: Equatable, Codable, Sendable {
    public var deviceName: String
    public var state: String
    public var videoID: String?
    public var title: String
    public var position: TimeInterval
    public var duration: TimeInterval
    public var volume: Double
    public var muted: Bool
    public var speed: Double
    public var isPlaying: Bool
    public var isPaused: Bool
    public var isBuffering: Bool
    public var sponsorBlockEnabled: Bool
    public var sponsorSegmentsCount: Int
    public var error: String?

    public var queue: [RemoteQueueItem]?
    public var playbackID: Int?
    public var enqueued: Bool?

    public var isActive: Bool {
        state == "playing" || state == "paused" || state == "loading"
    }

    public init(
        deviceName: String = "TiTube TV",
        state: String = "idle",
        videoID: String? = nil,
        title: String = "",
        position: TimeInterval = 0,
        duration: TimeInterval = 0,
        volume: Double = 1,
        muted: Bool = false,
        speed: Double = 1,
        isPlaying: Bool = false,
        isPaused: Bool = false,
        isBuffering: Bool = false,
        sponsorBlockEnabled: Bool = true,
        sponsorSegmentsCount: Int = 0,
        error: String? = nil
    ) {
        self.deviceName = deviceName
        self.state = state
        self.videoID = videoID
        self.title = title
        self.position = position
        self.duration = duration
        self.volume = volume
        self.muted = muted
        self.speed = speed
        self.isPlaying = isPlaying
        self.isPaused = isPaused
        self.isBuffering = isBuffering
        self.sponsorBlockEnabled = sponsorBlockEnabled
        self.sponsorSegmentsCount = sponsorSegmentsCount
        self.error = error
    }
}

@MainActor
public protocol RemoteTVCasting: AnyObject, Observable, Sendable {
    var devices: [RemoteTVDevice] { get }
    var selectedDevice: RemoteTVDevice? { get }
    var manualAddress: String { get }
    var status: RemoteTVStatus? { get }
    var isDiscovering: Bool { get }
    var isReachable: Bool { get }
    var isConnecting: Bool { get }
    var isSending: Bool { get }
    var lastError: String? { get }
    var manualAddressError: String? { get }
    /// The receiver's access token (`TITUBE_TV_TOKEN`); empty when it needs none.
    var accessToken: String { get }

    func startDiscovery()
    func stopDiscovery()
    func selectDevice(_ device: RemoteTVDevice?)
    @discardableResult func setManualAddress(_ address: String) async -> Bool
    func setAccessToken(_ token: String) async
    func retryConnection() async
    func refreshStatus() async
    @discardableResult
    func play(video: VideoSummary, startSeconds: TimeInterval, maxHeight: Int, sponsorBlock: Bool) async -> Bool
    @discardableResult
    func play(videoID: String, title: String, startSeconds: TimeInterval, maxHeight: Int, sponsorBlock: Bool) async -> Bool
    @discardableResult
    func enqueue(video: VideoSummary, maxHeight: Int, sponsorBlock: Bool) async -> Bool
    func next() async
    func togglePlayPause() async
    func seek(to seconds: TimeInterval) async
    func seek(delta: TimeInterval) async
    func setVolume(_ volume: Double) async
    func setMuted(_ muted: Bool) async
    func stop() async
}

public extension RemoteTVCasting {
    @discardableResult
    func play(video: VideoSummary, startSeconds: TimeInterval = 0, maxHeight: Int = 1080, sponsorBlock: Bool = true) async -> Bool {
        await play(
            videoID: video.id,
            title: video.title,
            startSeconds: startSeconds,
            maxHeight: maxHeight,
            sponsorBlock: sponsorBlock
        )
    }

    @discardableResult
    func enqueue(video: VideoSummary, maxHeight: Int = 1080) async -> Bool {
        await enqueue(video: video, maxHeight: maxHeight, sponsorBlock: true)
    }

    @discardableResult
    func enqueue(video: VideoSummary, sponsorBlock: Bool) async -> Bool {
        await enqueue(video: video, maxHeight: 1080, sponsorBlock: sponsorBlock)
    }

    var hasActiveSession: Bool { isReachable && status?.isActive == true }

    var hasReceiverActivity: Bool {
        status?.isActive == true || status?.queue?.isEmpty == false
    }
}
