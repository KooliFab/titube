import Foundation
import OSLog

enum OfflineTrack: String, CaseIterable, Sendable {
    case video, audio

    var filename: String { self == .video ? "input.mp4" : "input.m4a" }
}

struct OfflineTransferKey: Hashable, Sendable {
    let attempt: UUID
    let track: OfflineTrack
    let part: Int?

    var description: String {
        if let part {
            return "\(attempt.uuidString)/\(track.rawValue)/\(part)"
        }
        return "\(attempt.uuidString)/\(track.rawValue)"
    }

    init(attempt: UUID, track: OfflineTrack, part: Int? = nil) {
        self.attempt = attempt
        self.track = track
        self.part = part
    }

    init?(_ description: String?) {
        let parts = description?.split(separator: "/", omittingEmptySubsequences: false) ?? []
        guard parts.count == 2 || parts.count == 3,
              let attempt = UUID(uuidString: String(parts[0])),
              let track = OfflineTrack(rawValue: String(parts[1])) else { return nil }
        if parts.count == 3 {
            guard let part = Int(parts[2]), part >= 0 else { return nil }
            self.init(attempt: attempt, track: track, part: part)
        } else {
            self.init(attempt: attempt, track: track, part: nil)
        }
    }

    static func folder(in directory: URL, attempt: UUID) -> URL {
        directory.appending(path: ".partial-\(attempt.uuidString)", directoryHint: .isDirectory)
    }

    func location(in directory: URL) -> URL {
        let name = part.map { "\(track.filename).part-\($0)" } ?? track.filename
        return Self.folder(in: directory, attempt: attempt).appending(path: name)
    }
}

final class OfflineTransferSession: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    enum Event {
        case progress(OfflineTransferKey, received: Int64, expected: Int64)
        case finished(OfflineTransferKey)
        case failed(OfflineTransferKey)
    }

    static let identifier = "org.titube.app.offline-downloads"
    @MainActor static let directory = URL.applicationSupportDirectory
        .appending(path: "OfflineVideos", directoryHint: .isDirectory)
    @MainActor static let background = OfflineTransferSession(directory: directory, background: true)

    private static let logger = Logger(subsystem: "org.titube.app", category: "OfflineTransfer")

    private let directory: URL
    private let isBackground: Bool
    @MainActor var receive: ((Event) -> Void)?
    @MainActor var recoverKey: ((Int) -> OfflineTransferKey?)?
    @MainActor private var completionHandler: (() -> Void)?

    @MainActor private lazy var session: URLSession = {
        let configuration: URLSessionConfiguration
        if isBackground {
            configuration = .background(withIdentifier: Self.identifier)
            #if os(iOS)
            configuration.sessionSendsLaunchEvents = true
            #endif
            configuration.isDiscretionary = false
        } else {
            configuration = .ephemeral
        }
        configuration.httpShouldSetCookies = false
        configuration.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
    }()

    init(directory: URL, background: Bool) {
        self.directory = directory
        isBackground = background
    }

    @MainActor func connect() { _ = session }

    /// A `wifiOnly` task never uses cellular or Low Data Mode networks: it waits for one that is allowed.
    @MainActor func makeTask(_ url: URL, key: OfflineTransferKey, wifiOnly: Bool = false) -> URLSessionDownloadTask {
        var request = URLRequest(url: url)
        request.allowsExpensiveNetworkAccess = !wifiOnly
        request.allowsConstrainedNetworkAccess = !wifiOnly
        let task = session.downloadTask(with: request)
        task.taskDescription = key.description
        return task
    }

    @MainActor func tasks() async -> [URLSessionTask] { await session.allTasks }

    @MainActor func key(for task: URLSessionTask) -> OfflineTransferKey? {
        OfflineTransferKey(task.taskDescription) ?? recoverKey?(task.taskIdentifier)
    }

    @MainActor func handleEvents(completionHandler: @escaping () -> Void) {
        self.completionHandler = completionHandler
        connect()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The delegate queue is the main queue. The temporary file expires when this callback returns.
        MainActor.assumeIsolated {
            guard let key = key(for: downloadTask) else { return }
            let destination = key.location(in: directory)
            let status = (downloadTask.response as? HTTPURLResponse)?.statusCode
            do {
                guard status == 200 || status == 206 else {
                    Self.logger.error("Offline transfer bad status \(status ?? -1) for \(key.description, privacy: .public)")
                    throw URLError(.badServerResponse)
                }
                let files = FileManager.default
                try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                if files.fileExists(atPath: destination.path) {
                    try files.removeItem(at: destination)
                }
                try files.moveItem(at: location, to: destination)
                receive?(.finished(key))
            } catch {
                Self.logger.error("Offline transfer save failed for \(key.description, privacy: .public): \(error.localizedDescription, privacy: .public)")
                receive?(.failed(key))
            }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        MainActor.assumeIsolated {
            guard let key = key(for: downloadTask) else { return }
            receive?(.progress(key, received: totalBytesWritten, expected: totalBytesExpectedToWrite))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let error else { return }
        MainActor.assumeIsolated {
            if let key = key(for: task) {
                Self.logger.error("Offline transfer error for \(key.description, privacy: .public): \(error.localizedDescription, privacy: .public)")
                receive?(.failed(key))
            }
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        MainActor.assumeIsolated {
            let handler = completionHandler
            completionHandler = nil
            handler?()
        }
    }
}
