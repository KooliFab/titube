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
/// After one of its downloads fails it waits before queueing more, longer after each failure in a row: when the
/// stream server turns requests away, every next song would fail the same way, and asking again keeps it refusing.
@MainActor
public final class LikedMusicOfflineSync {
    static let batchSize = 4
    /// The wait after a first failure; it doubles with each failure in a row.
    static let initialPause: TimeInterval = 10 * 60
    /// The longest wait between two attempts.
    static let maximumPause: TimeInterval = 6 * 60 * 60

    private let music: any MusicLibraryStore
    private let offline: any OfflineLibrary
    private let network: any UnmeteredNetworkObserving
    private let isEnabled: @MainActor () -> Bool
    private let now: @MainActor () -> Date
    /// Songs this sync queued whose outcome it has not seen yet.
    private var queued: Set<String> = []
    private var failuresInARow = 0
    private var pausedUntil: Date?
    private var resumeTask: Task<Void, Never>?

    /// Whether the sync is waiting after a failed download.
    var isPaused: Bool { pausedUntil.map { now() < $0 } ?? false }

    public init(
        music: any MusicLibraryStore,
        offline: any OfflineLibrary,
        network: any UnmeteredNetworkObserving,
        isEnabled: @escaping @MainActor () -> Bool,
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.music = music
        self.offline = offline
        self.network = network
        self.isEnabled = isEnabled
        self.now = now
        network.onChange = { [weak self] in self?.reconcile() }
        observe()
        reconcile()
    }

    /// Queues the next liked songs that are missing offline, when allowed and on Wi-Fi.
    public func reconcile() {
        noteOutcomes()
        guard isEnabled(), network.isUnmetered, !isPaused else { return }
        let active = offline.jobs.filter { !$0.state.canRetry }.count
        let room = Self.batchSize - active
        guard room > 0 else { return }
        var known = Set(offline.savedVideos.map(\.id))
        known.formUnion(offline.excludedMusicIDs)
        known.formUnion(offline.jobs.map(\.id))
        let missing = music.likedTracks().filter { YouTubeID.isValidVideo($0.id) && known.insert($0.id).inserted }
        for track in missing.prefix(room) {
            queued.insert(track.id)
            offline.enqueueMusic(track, automatic: true)
        }
    }

    /// Resets the wait after a saved song, and starts or lengthens it after a failed one.
    private func noteOutcomes() {
        guard !queued.isEmpty else { return }
        let saved = Set(offline.savedVideos.map(\.id)).intersection(queued)
        let failed = Set(offline.jobs.filter { $0.state.canRetry }.map(\.id)).intersection(queued)
        queued.subtract(saved.union(failed))
        if !saved.isEmpty { failuresInARow = 0 }
        // Songs of the batch that fail during a wait belong to the failure that started it.
        guard !failed.isEmpty, !isPaused else { return }
        failuresInARow += 1
        let pause = min(Self.maximumPause, Self.initialPause * pow(2, Double(failuresInARow - 1)))
        pausedUntil = now().addingTimeInterval(pause)
        resumeTask?.cancel()
        resumeTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(pause)) } catch { return }
            self?.reconcile()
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
