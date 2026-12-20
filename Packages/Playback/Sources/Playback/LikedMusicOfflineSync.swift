import Core
import Foundation
import Network
import Observation

/// Tells whether downloads may use the current network freely: Wi-Fi or wired, not cellular or Low Data Mode.
@MainActor
public protocol UnmeteredNetworkObserving: AnyObject {
    var isUnmetered: Bool { get }
    var onChange: (@MainActor () -> Void)? { get set }
}

@MainActor
public final class UnmeteredNetworkMonitor: UnmeteredNetworkObserving {
    public private(set) var isUnmetered = false
    public var onChange: (@MainActor () -> Void)?
    private let monitor = NWPathMonitor()

    public init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let unmetered = path.status == .satisfied && !path.isExpensive && !path.isConstrained
            Task { @MainActor in self?.update(unmetered) }
        }
        monitor.start(queue: DispatchQueue(label: "org.titube.network-path"))
    }

    private func update(_ unmetered: Bool) {
        guard unmetered != isUnmetered else { return }
        isUnmetered = unmetered
        onChange?()
    }
}

/// Keeps liked songs available offline: on Wi-Fi, saves the audio of each liked song that is not on the device yet.
/// It queues a few at a time, never retries a failed download by itself, and keeps files when a song is unliked.
@MainActor
public final class LikedMusicOfflineSync {
    static let batchSize = 4

    private let music: any MusicLibraryStore
    private let offline: any OfflineLibrary
    private let network: any UnmeteredNetworkObserving
    private let isEnabled: @MainActor () -> Bool

    public init(
        music: any MusicLibraryStore,
        offline: any OfflineLibrary,
        network: any UnmeteredNetworkObserving,
        isEnabled: @escaping @MainActor () -> Bool
    ) {
        self.music = music
        self.offline = offline
        self.network = network
        self.isEnabled = isEnabled
        network.onChange = { [weak self] in self?.reconcile() }
        observe()
        reconcile()
    }

    /// Queues the next liked songs that are missing offline, when allowed and on Wi-Fi.
    public func reconcile() {
        guard isEnabled(), network.isUnmetered else { return }
        let active = offline.jobs.filter { !$0.state.canRetry }.count
        let room = Self.batchSize - active
        guard room > 0 else { return }
        var known = Set(offline.savedVideos.map(\.id))
        known.formUnion(offline.jobs.map(\.id))
        let missing = music.likedTracks().filter { YouTubeID.isValidVideo($0.id) && known.insert($0.id).inserted }
        for track in missing.prefix(room) {
            offline.enqueue(track.videoSummary, quality: .audioOnly, wifiOnly: true)
        }
    }

    private func observe() {
        withObservationTracking {
            _ = isEnabled()
            _ = music.likedTracks()
            _ = offline.jobs
            _ = offline.savedVideos
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.observe()
                self?.reconcile()
            }
        }
    }
}
