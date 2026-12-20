import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// Receives one network fetch's events. Called on the fetch session's queue.
protocol MediaFetchHandler: AnyObject, Sendable {
    func fetch(_ taskID: Int, didReceive response: URLResponse)
    func fetch(_ taskID: Int, didReceive data: Data)
    func fetch(_ taskID: Int, didFinishWith error: (any Error)?)
}

/// One URL session for every caching loader, routing each task's events to the loader that started it.
final class MediaFetchSession: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = MediaFetchSession()

    private let lock = NSLock()
    private let configuration: URLSessionConfiguration
    private var handlers: [Int: any MediaFetchHandler] = [:]
    private lazy var session: URLSession = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "org.titube.video-cache.fetch"
        return URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
    }()

    init(configuration: URLSessionConfiguration = .default) {
        self.configuration = configuration
    }

    func start(_ request: URLRequest, handler: any MediaFetchHandler) -> URLSessionDataTask {
        let task = session.dataTask(with: request)
        lock.withLock { handlers[task.taskIdentifier] = handler }
        task.resume()
        return task
    }

    private func handler(for task: URLSessionTask) -> (any MediaFetchHandler)? {
        lock.withLock { handlers[task.taskIdentifier] }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        handler(for: dataTask)?.fetch(dataTask.taskIdentifier, didReceive: response)
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        handler(for: dataTask)?.fetch(dataTask.taskIdentifier, didReceive: data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let handler = lock.withLock { handlers.removeValue(forKey: task.taskIdentifier) }
        handler?.fetch(task.taskIdentifier, didFinishWith: error)
    }
}

/// Serves an `AVURLAsset`'s bytes for AVFoundation: from the disk cache where it has them, from the network
/// otherwise, storing what it downloads. The asset gets `assetURL`, a custom-scheme copy of the stream URL, so
/// AVFoundation asks this loader for every byte range.
///
/// All state is confined to `queue`, which is also the queue AVFoundation calls the delegate on.
final class CachingResourceLoader: NSObject, AVAssetResourceLoaderDelegate, MediaFetchHandler, @unchecked Sendable {
    static let scheme = "titube-cache"
    /// The most bytes handed to AVFoundation from disk in one go.
    static let chunkSize: Int64 = 512 << 10

    let originalURL: URL
    let assetURL: URL
    let queue = DispatchQueue(label: "org.titube.video-cache.loader")
    private let entry: MediaCacheEntry
    private let fetchSession: MediaFetchSession

    private final class Pending {
        let request: AVAssetResourceLoadingRequest
        /// The next byte to hand to the request.
        var offset: Int64
        /// Where the request ends; `nil` until the resource's length is known, for requests to the end.
        let requestedEnd: Int64?
        var infoFilled = false
        var task: URLSessionDataTask?
        var fetchStart: Int64 = 0
        var fetchOffset: Int64 = 0

        init(request: AVAssetResourceLoadingRequest) {
            self.request = request
            if let data = request.dataRequest {
                offset = data.requestedOffset
                requestedEnd = data.requestsAllDataToEndOfResource ? nil : data.requestedOffset + Int64(data.requestedLength)
            } else {
                offset = 0
                requestedEnd = 0
            }
        }
    }

    private var pending: [ObjectIdentifier: Pending] = [:]
    private var tasks: [Int: ObjectIdentifier] = [:]

    init?(url: URL, entry: MediaCacheEntry, fetchSession: MediaFetchSession = .shared) {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == "https" || components.scheme == "http" else { return nil }
        components.scheme = Self.scheme
        guard let assetURL = components.url else { return nil }
        originalURL = url
        self.assetURL = assetURL
        self.entry = entry
        self.fetchSession = fetchSession
    }

    deinit {
        entry.save()
    }

    // MARK: - AVAssetResourceLoaderDelegate

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard loadingRequest.request.url?.scheme == Self.scheme else { return false }
        let id = ObjectIdentifier(loadingRequest)
        pending[id] = Pending(request: loadingRequest)
        serve(id)
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        let id = ObjectIdentifier(loadingRequest)
        guard let request = pending.removeValue(forKey: id) else { return }
        if let task = request.task {
            tasks[task.taskIdentifier] = nil
            task.cancel()
        }
    }

    // MARK: - Serving

    /// Moves a request forward: content information first, then bytes from disk, then a fetch for the next gap.
    private func serve(_ id: ObjectIdentifier) {
        guard let request = pending[id], request.task == nil else { return }
        let loading = request.request
        if loading.isCancelled {
            pending[id] = nil
            return
        }
        let info = entry.contentInfo
        if let informationRequest = loading.contentInformationRequest, !request.infoFilled {
            guard let info else {
                fetch(id, from: request.offset, to: request.requestedEnd.map { max($0, request.offset + 1) })
                return
            }
            Self.fill(informationRequest, with: info)
            request.infoFilled = true
        }
        guard let dataRequest = loading.dataRequest else {
            finish(id)
            return
        }
        guard let end = request.requestedEnd ?? info?.length else {
            fetch(id, from: request.offset, to: nil)
            return
        }
        guard request.offset < end else {
            finish(id)
            return
        }
        let stored = entry.contiguousLength(from: request.offset)
        if stored > 0 {
            let length = min(stored, end - request.offset, Self.chunkSize)
            if let data = entry.read(offset: request.offset, length: length) {
                dataRequest.respond(with: data)
                request.offset += length
                // Hand the rest over in later turns so one big request never holds the queue.
                queue.async { [weak self] in self?.serve(id) }
                return
            }
        }
        let gapEnd = min(end, entry.nextStoredStart(after: request.offset) ?? end)
        fetch(id, from: request.offset, to: gapEnd)
    }

    private func fetch(_ id: ObjectIdentifier, from start: Int64, to end: Int64?) {
        guard let request = pending[id] else { return }
        var urlRequest = URLRequest(url: originalURL)
        urlRequest.setValue(end.map { "bytes=\(start)-\($0 - 1)" } ?? "bytes=\(start)-", forHTTPHeaderField: "Range")
        let task = fetchSession.start(urlRequest, handler: self)
        request.task = task
        request.fetchStart = start
        request.fetchOffset = start
        tasks[task.taskIdentifier] = id
    }

    private func finish(_ id: ObjectIdentifier) {
        guard let request = pending.removeValue(forKey: id) else { return }
        if !request.request.isFinished { request.request.finishLoading() }
    }

    private func fail(_ id: ObjectIdentifier, _ error: any Error) {
        guard let request = pending.removeValue(forKey: id) else { return }
        if let task = request.task {
            tasks[task.taskIdentifier] = nil
            task.cancel()
        }
        if !request.request.isFinished { request.request.finishLoading(with: error) }
    }

    // MARK: - MediaFetchHandler

    func fetch(_ taskID: Int, didReceive response: URLResponse) {
        queue.async { [self] in
            guard let id = tasks[taskID], let request = pending[id] else { return }
            guard let http = response as? HTTPURLResponse,
                  http.statusCode == 206 || (http.statusCode == 200 && request.fetchStart == 0) else {
                fail(id, URLError(.badServerResponse))
                return
            }
            if let length = Self.totalLength(of: http) {
                entry.prepare(length: length, type: http.mimeType)
            }
            if let informationRequest = request.request.contentInformationRequest, !request.infoFilled,
               let info = entry.contentInfo {
                Self.fill(informationRequest, with: info)
                request.infoFilled = true
            }
        }
    }

    func fetch(_ taskID: Int, didReceive data: Data) {
        queue.async { [self] in
            guard let id = tasks[taskID], let request = pending[id] else { return }
            let start = request.fetchOffset
            entry.write(data, at: start)
            request.fetchOffset += Int64(data.count)
            let end = request.requestedEnd ?? entry.contentInfo?.length
            if let dataRequest = request.request.dataRequest, request.offset >= start,
               request.offset < start + Int64(data.count) {
                let skip = Int(request.offset - start)
                let usable = min(Int64(data.count - skip), (end ?? .max) - request.offset)
                if usable > 0 {
                    dataRequest.respond(with: data.subdata(in: skip..<(skip + Int(usable))))
                    request.offset += usable
                }
            }
            if let end, request.offset >= end, let task = request.task {
                tasks[taskID] = nil
                request.task = nil
                task.cancel()
                serve(id)
            }
        }
    }

    func fetch(_ taskID: Int, didFinishWith error: (any Error)?) {
        queue.async { [self] in
            guard let id = tasks.removeValue(forKey: taskID), let request = pending[id] else { return }
            request.task = nil
            entry.save()
            if let error {
                fail(id, error)
            } else if request.fetchOffset == request.fetchStart {
                // The server sent nothing for the range: asking again would loop.
                fail(id, URLError(.zeroByteResource))
            } else {
                serve(id)
            }
        }
    }

    // MARK: - Helpers

    private static func fill(_ request: AVAssetResourceLoadingContentInformationRequest, with info: MediaContentInfo) {
        request.contentType = info.type.flatMap { UTType(mimeType: $0)?.identifier } ?? UTType.mpeg4Movie.identifier
        request.contentLength = info.length
        request.isByteRangeAccessSupported = true
    }

    /// The resource's full length: the total of `Content-Range`, or `Content-Length` for a whole-file response.
    static func totalLength(of response: HTTPURLResponse) -> Int64? {
        if let range = response.value(forHTTPHeaderField: "Content-Range"),
           let total = range.split(separator: "/").last, let length = Int64(total.trimmingCharacters(in: .whitespaces)) {
            return length
        }
        guard response.statusCode == 200, response.expectedContentLength > 0 else { return nil }
        return response.expectedContentLength
    }
}
