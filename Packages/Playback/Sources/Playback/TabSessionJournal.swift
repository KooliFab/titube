import Foundation
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Remembers across launches which tab video the player shows, so that a run ending without a proper exit (a crash,
/// a force quit) brings that tab back at the next launch. The tab list itself is saved as it changes; this restores
/// the player on top of it. A tab whose restoring keeps ending the app is given up after a few tries.
@MainActor
public final class TabSessionJournal {
    /// Launches in a row whose restored tab never got ready before the app ended, after which restoring stops.
    public static let maxFailedRecoveries = 2

    private enum Key {
        static let running = "tabSession.running"
        static let videoID = "tabSession.videoID"
        static let recovering = "tabSession.recovering"
        static let failures = "tabSession.failedRecoveries"
    }

    private let defaults: UserDefaults
    private var observers: [NSObjectProtocol] = []

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Starts this run. Returns the tab video to bring back when the previous run ended without a proper exit while
    /// the player showed it.
    public func beginRun() -> String? {
        let endedAbruptly = defaults.bool(forKey: Key.running)
        let videoID = defaults.string(forKey: Key.videoID)
        var failures = defaults.integer(forKey: Key.failures)
        if !endedAbruptly {
            failures = 0
        } else if defaults.bool(forKey: Key.recovering) {
            // The previous launch's restored tab never got ready before that run ended too.
            failures += 1
        }
        let recover = endedAbruptly && videoID != nil && failures < Self.maxFailedRecoveries
        defaults.set(true, forKey: Key.running)
        defaults.set(recover, forKey: Key.recovering)
        defaults.set(failures, forKey: Key.failures)
        if !recover { defaults.removeObject(forKey: Key.videoID) }
        return recover ? videoID : nil
    }

    /// Records the tab video the player shows, `nil` when it shows none.
    public func showing(videoID: String?) {
        guard defaults.string(forKey: Key.videoID) != videoID else { return }
        defaults.set(videoID, forKey: Key.videoID)
    }

    /// The restored tab is ready: restoring it did not end the app.
    public func recovered() {
        guard defaults.bool(forKey: Key.recovering) || defaults.integer(forKey: Key.failures) != 0 else { return }
        defaults.set(false, forKey: Key.recovering)
        defaults.set(0, forKey: Key.failures)
    }

    /// The run is ending properly, or (on iOS) going to the background, where the system may end it at any time.
    public func pause() {
        defaults.set(false, forKey: Key.running)
    }

    /// The run is back in the foreground.
    public func resume() {
        defaults.set(true, forKey: Key.running)
    }

    /// Follows the app's lifecycle: quitting is a proper exit, and so is being ended by iOS in the background.
    public func observeLifecycle(center: NotificationCenter = .default) {
        guard observers.isEmpty else { return }
        let pause: @Sendable (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.pause() } }
        let resume: @Sendable (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.resume() } }
        #if os(iOS)
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main, using: pause))
        observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main, using: resume))
        observers.append(center.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main, using: pause))
        #elseif os(macOS)
        observers.append(center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main, using: pause))
        #endif
        _ = resume
    }
}
