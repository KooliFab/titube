import Dispatch
import Foundation
#if os(iOS)
import UIKit
#endif

/// Calls `handler` on the main actor when the system reports memory pressure or, on iOS, a memory warning.
@MainActor
final class MemoryPressureMonitor {
    private let source: any DispatchSourceMemoryPressure
    #if os(iOS)
    // Only read again in deinit, to remove it.
    nonisolated(unsafe) private let warningObserver: any NSObjectProtocol
    #endif

    init(handler: @escaping @MainActor @Sendable () -> Void) {
        source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated { handler() }
        }
        source.resume()
        #if os(iOS)
        warningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { handler() }
        }
        #endif
    }

    deinit {
        source.cancel()
        #if os(iOS)
        NotificationCenter.default.removeObserver(warningObserver)
        #endif
    }
}
