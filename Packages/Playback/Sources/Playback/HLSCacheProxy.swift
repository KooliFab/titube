import CryptoKit
import Foundation
import Network

/// Rewrites HLS playlists so that what they list is fetched through `HLSCacheProxy`.
enum HLSPlaylistRewriter {
    /// A media playlist lists segments; a master playlist lists other playlists.
    static func isMediaPlaylist(_ text: String) -> Bool {
        text.contains("#EXTINF")
    }

    /// Sends each variant and rendition playlist of a master playlist through `playlist`, which gets the playlist's
    /// absolute URL and a key naming its stream, and returns the URI to list instead.
    static func rewriteMaster(_ text: String, base: URL, playlist: @escaping (URL, String) -> String) -> String {
        var index = 0
        func route(_ uri: String, rendition: String? = nil) -> String {
            guard let url = URL(string: uri, relativeTo: base)?.absoluteURL else { return uri }
            defer { index += 1 }
            let key = variantKey(of: url, index: index)
            return playlist(url, rendition.map { "\(key)-\($0)" } ?? key)
        }
        return mapLines(text) { line in
            if line.hasPrefix("#EXT-X-MEDIA:") {
                // Dubs share an itag and sequence numbers. Keep the rendition attributes but omit the signed URL.
                let attributes = replacingURI(in: line) { _ in "" }
                let rendition = SHA256.hash(data: Data(attributes.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
                return replacingURI(in: line) { route($0, rendition: rendition) }
            }
            if line.hasPrefix("#EXT-X-I-FRAME-STREAM-INF:") {
                return replacingURI(in: line) { route($0) }
            }
            if line.hasPrefix("#") { return replacingURI(in: line) { absolute($0, base: base) } }
            return route(line)
        }
    }

    /// Sends each segment and initialization section of a VOD media playlist through `segment`, which gets the
    /// segment's absolute URL and a key that names the same media in a later copy of the playlist. `nil` when the
    /// playlist cannot be cached by segment: a live playlist, or one whose segments are byte ranges of one file.
    static func rewriteMedia(_ text: String, base: URL, variantKey: String, segment: (URL, String) -> String) -> String? {
        guard text.contains("#EXT-X-ENDLIST"), !text.contains("#EXT-X-BYTERANGE") else { return nil }
        var index = 0
        return mapLines(text) { line in
            if line.hasPrefix("#EXT-X-MAP:") {
                return replacingURI(in: line) { uri in
                    guard let url = URL(string: uri, relativeTo: base)?.absoluteURL else { return uri }
                    return segment(url, "hls-\(segmentFormat(of: url, variantKey: variantKey))-init")
                }
            }
            if line.hasPrefix("#") { return replacingURI(in: line) { absolute($0, base: base) } }
            guard let url = URL(string: line, relativeTo: base)?.absoluteURL else { return line }
            defer { index += 1 }
            return segment(url, segmentKey(of: url, variantKey: variantKey, index: index))
        }
    }

    /// The playlist with every URI made absolute, for playlists served as they are.
    static func absolutize(_ text: String, base: URL) -> String {
        mapLines(text) { line in
            line.hasPrefix("#") ? replacingURI(in: line) { absolute($0, base: base) } : absolute(line, base: base)
        }
    }

    /// The stream format of a variant playlist: its `itag` when the URL names one, else its place in the master.
    static func variantKey(of url: URL, index: Int) -> String {
        pathValue("itag", in: url) ?? "v\(index)"
    }

    private static func segmentFormat(of url: URL, variantKey: String) -> String {
        guard let itag = pathValue("itag", in: url), itag != variantKey,
              !variantKey.hasPrefix("\(itag)-") else { return variantKey }
        return "\(variantKey)-\(itag)"
    }

    /// A segment's format and sequence number, which stay the same in a freshly resolved playlist.
    static func segmentKey(of url: URL, variantKey: String, index: Int) -> String {
        let format = segmentFormat(of: url, variantKey: variantKey)
        let sequence = pathValue("gosq", in: url) ?? pathValue("sq", in: url) ?? "i\(index)"
        return "hls-\(format)-\(sequence)"
    }

    /// The value after `/name/` in the URL's path, or of its `name` query item.
    static func pathValue(_ name: String, in url: URL) -> String? {
        let components = url.path.split(separator: "/")
        if let position = components.firstIndex(of: Substring(name)), position + 1 < components.endIndex {
            return String(components[position + 1])
        }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    private static func absolute(_ uri: String, base: URL) -> String {
        URL(string: uri, relativeTo: base)?.absoluteString ?? uri
    }

    private static func mapLines(_ text: String, _ transform: (String) -> String) -> String {
        text.components(separatedBy: "\n").map { raw in
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            return line.trimmingCharacters(in: .whitespaces).isEmpty ? line : transform(line)
        }.joined(separator: "\n")
    }

    private static func replacingURI(in line: String, with transform: (String) -> String) -> String {
        guard let start = line.range(of: "URI=\""),
              let end = line.range(of: "\"", range: start.upperBound..<line.endIndex) else { return line }
        let uri = String(line[start.upperBound..<end.lowerBound])
        return line.replacingCharacters(in: start.upperBound..<end.lowerBound, with: transform(uri))
    }
}

/// Plays the HLS streams of tab videos through a server on the loopback interface, which keeps each media segment
/// in the disk cache: going back to a tab, or replaying a part, reads the segments already fetched from disk.
/// AVFoundation fetches HLS segments itself and cannot be handed them through a resource loader, hence the server.
/// Playlists are always fetched fresh, since their segment URLs are signed and expire.
public final class HLSCacheProxy: @unchecked Sendable {
    /// One stream played through the proxy. Its routes go away with it.
    public final class Session: @unchecked Sendable {
        public let originalURL: URL
        public let playlistURL: URL
        fileprivate let id: String
        private weak var proxy: HLSCacheProxy?

        fileprivate init(id: String, originalURL: URL, playlistURL: URL, proxy: HLSCacheProxy) {
            self.id = id
            self.originalURL = originalURL
            self.playlistURL = playlistURL
            self.proxy = proxy
        }

        deinit { proxy?.end(sessionID: id) }
    }

    private enum Route {
        case playlist(upstream: URL, variantKey: String?)
        case segment(upstream: URL, streamKey: String)
    }

    private struct SessionRoutes {
        let videoID: String
        var routes: [Int: Route] = [:]
    }

    /// Bytes stored between two trims of the cache.
    static let trimInterval = 64 << 20

    private let cache: MediaDiskCache
    private let urlSession: URLSession
    private let queue = DispatchQueue(label: "titube.hls-cache-proxy", qos: .userInitiated)
    private let lock = NSLock()
    private var listener: NWListener?
    private var port: UInt16?
    private var sessions: [String: SessionRoutes] = [:]
    private var nextRoute = 0
    private var openVideoIDs: Set<String> = []
    private var bytesSinceTrim = 0

    public init(cache: MediaDiskCache, configuration: URLSessionConfiguration? = nil) {
        self.cache = cache
        let configuration = configuration ?? .ephemeral
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.httpMaximumConnectionsPerHost = 6
        urlSession = URLSession(configuration: configuration)
    }

    deinit {
        listener?.cancel()
        urlSession.invalidateAndCancel()
    }

    /// Starts listening; sessions are available once the server is ready, a moment later.
    public func start() {
        queue.async { self.startListener() }
    }

    public var isReady: Bool { lock.withLock { port != nil } }

    /// Videos of open tabs, whose segments the cache keeps longest.
    public func setOpenVideoIDs(_ ids: Set<String>) {
        lock.withLock { openVideoIDs = ids }
    }

    /// A session that plays the HLS playlist at `url` through the cache, or `nil` while the server is not ready.
    public func session(videoID: String, url: URL) -> Session? {
        lock.withLock {
            guard let port else { return nil }
            let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            sessions[id] = SessionRoutes(videoID: videoID)
            guard let path = registerLocked(.playlist(upstream: url, variantKey: nil), in: id, port: port) else { return nil }
            return Session(id: id, originalURL: url, playlistURL: path, proxy: self)
        }
    }

    fileprivate func end(sessionID: String) {
        lock.withLock { _ = sessions.removeValue(forKey: sessionID) }
    }

    // MARK: - Routes

    private func register(_ route: Route, in sessionID: String) -> URL? {
        lock.withLock {
            guard let port else { return nil }
            return registerLocked(route, in: sessionID, port: port)
        }
    }

    private func registerLocked(_ route: Route, in sessionID: String, port: UInt16) -> URL? {
        guard sessions[sessionID] != nil else { return nil }
        nextRoute += 1
        sessions[sessionID]?.routes[nextRoute] = route
        let ext: String
        if case .playlist = route { ext = "m3u8" } else { ext = "ts" }
        return URL(string: "http://127.0.0.1:\(port)/\(sessionID)/\(nextRoute).\(ext)")
    }

    private func lookup(path: String) -> (videoID: String, sessionID: String, route: Route)? {
        let parts = path.split(separator: "/")
        guard parts.count == 2, let number = Int(parts[1].split(separator: ".").first ?? "") else { return nil }
        let sessionID = String(parts[0])
        return lock.withLock {
            guard let session = sessions[sessionID], let route = session.routes[number] else { return nil }
            return (session.videoID, sessionID, route)
        }
    }

    // MARK: - Server

    private func startListener() {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        guard let listener = try? NWListener(using: parameters) else { return }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.lock.withLock { self.port = listener?.port?.rawValue }
            case .failed:
                // The system can take the socket back, on iOS while suspended: listen again on a new port.
                self.lock.withLock { self.port = nil }
                listener?.cancel()
                self.queue.asyncAfter(deadline: .now() + 1) { self.startListener() }
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        self.listener = listener
        listener.start(queue: queue)
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 << 10) { [weak self] data, _, isComplete, error in
            guard let self else { return connection.cancel() }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                self.handle(head: String(decoding: buffer[..<end.lowerBound], as: UTF8.self), on: connection)
            } else if isComplete || error != nil || buffer.count > 64 << 10 {
                connection.cancel()
            } else {
                self.receive(on: connection, buffer: buffer)
            }
        }
    }

    private func handle(head: String, on connection: NWConnection) {
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        guard parts.count >= 2, parts[0] == "GET" || parts[0] == "HEAD" else {
            return send(status: 405, on: connection)
        }
        let headOnly = parts[0] == "HEAD"
        let path = String(parts[1].split(separator: "?").first ?? "")
        let range = lines.dropFirst()
            .first { $0.lowercased().hasPrefix("range:") }
            .flatMap { Self.byteRange(header: String($0.dropFirst("range:".count))) }
        guard let (videoID, sessionID, route) = lookup(path: path) else { return send(status: 404, on: connection) }
        switch route {
        case let .playlist(upstream, variantKey):
            servePlaylist(upstream: upstream, variantKey: variantKey, sessionID: sessionID, headOnly: headOnly, on: connection)
        case let .segment(upstream, streamKey):
            serveSegment(
                upstream: upstream,
                entry: cache.entry(videoID: videoID, streamKey: streamKey),
                range: range,
                headOnly: headOnly,
                on: connection
            )
        }
    }

    private func servePlaylist(upstream: URL, variantKey: String?, sessionID: String, headOnly: Bool, on connection: NWConnection) {
        fetch(upstream) { [weak self] data, _ in
            guard let self, let data, let text = String(data: data, encoding: .utf8) else {
                return self?.send(status: 502, on: connection) ?? connection.cancel()
            }
            let body: String
            if HLSPlaylistRewriter.isMediaPlaylist(text) {
                let key = variantKey ?? HLSPlaylistRewriter.variantKey(of: upstream, index: 0)
                body = HLSPlaylistRewriter.rewriteMedia(text, base: upstream, variantKey: key) { url, streamKey in
                    self.register(.segment(upstream: url, streamKey: streamKey), in: sessionID)?.absoluteString ?? url.absoluteString
                } ?? HLSPlaylistRewriter.absolutize(text, base: upstream)
            } else {
                body = HLSPlaylistRewriter.rewriteMaster(text, base: upstream) { url, key in
                    self.register(.playlist(upstream: url, variantKey: key), in: sessionID)?.absoluteString ?? url.absoluteString
                }
            }
            self.send(body: Data(body.utf8), type: "application/vnd.apple.mpegurl", range: nil, headOnly: headOnly, on: connection)
        }
    }

    private func serveSegment(upstream: URL, entry: MediaCacheEntry, range: ClosedRange<Int>?, headOnly: Bool, on connection: NWConnection) {
        if let info = entry.contentInfo, info.length > 0, let data = entry.read(offset: 0, length: info.length) {
            return send(body: data, type: info.type ?? "video/mp2t", range: range, headOnly: headOnly, on: connection)
        }
        fetch(upstream) { [weak self] data, type in
            guard let self, let data, !data.isEmpty else { return self?.send(status: 502, on: connection) ?? connection.cancel() }
            entry.prepare(length: Int64(data.count), type: type)
            entry.write(data, at: 0)
            entry.save()
            self.send(body: data, type: type ?? "video/mp2t", range: range, headOnly: headOnly, on: connection)
            self.noteStored(data.count)
        }
    }

    private func noteStored(_ count: Int) {
        let open: Set<String>? = lock.withLock {
            bytesSinceTrim += count
            guard bytesSinceTrim >= Self.trimInterval else { return nil }
            bytesSinceTrim = 0
            return openVideoIDs
        }
        guard let open else { return }
        let cache = cache
        DispatchQueue.global(qos: .utility).async { cache.trim(keepingOpen: open) }
    }

    /// Fetches `url`, calling back on the server's queue with the body of a successful response and its type.
    private func fetch(_ url: URL, completion: @escaping @Sendable (Data?, String?) -> Void) {
        let queue = queue
        urlSession.dataTask(with: url) { data, response, error in
            let http = response as? HTTPURLResponse
            let ok = error == nil && http.map { (200..<300).contains($0.statusCode) } == true
            queue.async { completion(ok ? data : nil, http?.mimeType) }
        }.resume()
    }

    // MARK: - Responses

    /// The first range of a `bytes=` header, as the inclusive offsets it asks for.
    static func byteRange(header: String) -> ClosedRange<Int>? {
        let value = header.trimmingCharacters(in: .whitespaces)
        guard value.hasPrefix("bytes=") else { return nil }
        let first = value.dropFirst("bytes=".count).split(separator: ",").first ?? ""
        let bounds = first.split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2, let start = Int(bounds[0].trimmingCharacters(in: .whitespaces)) else { return nil }
        let end = Int(bounds[1].trimmingCharacters(in: .whitespaces)) ?? Int.max
        return end >= start ? start...end : nil
    }

    private func send(body: Data, type: String, range: ClosedRange<Int>?, headOnly: Bool, on connection: NWConnection) {
        var status = 200
        var slice = body
        var extra = ""
        if let range {
            guard range.lowerBound < body.count else {
                return send(status: 416, extraHeaders: "Content-Range: bytes */\(body.count)\r\n", on: connection)
            }
            let upper = min(range.upperBound, body.count - 1)
            slice = body.subdata(in: range.lowerBound..<(upper + 1))
            status = 206
            extra = "Content-Range: bytes \(range.lowerBound)-\(upper)/\(body.count)\r\n"
        }
        let head = "HTTP/1.1 \(status) \(Self.reason(status))\r\nContent-Type: \(type)\r\nContent-Length: \(slice.count)\r\n"
            + "Accept-Ranges: bytes\r\n\(extra)Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        var packet = Data(head.utf8)
        if !headOnly { packet.append(slice) }
        connection.send(content: packet, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func send(status: Int, extraHeaders: String = "", on connection: NWConnection) {
        let head = "HTTP/1.1 \(status) \(Self.reason(status))\r\nContent-Length: 0\r\n\(extraHeaders)Connection: close\r\n\r\n"
        connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }

    private static func reason(_ status: Int) -> String {
        switch status {
        case 200: "OK"
        case 206: "Partial Content"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 416: "Range Not Satisfiable"
        default: "Bad Gateway"
        }
    }
}
