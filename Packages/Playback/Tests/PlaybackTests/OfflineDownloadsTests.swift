import AVFoundation
import Core
import Foundation
import Testing
@testable import Playback

@Test func transferProgressIsWeightedAcrossAudioAndVideo() {
    #expect(OfflineTransferProgress.percent([(30, 100), (20, 20)], trackCount: 2) == 41)
    #expect(OfflineTransferProgress.percent([(30, 100)], trackCount: 2) == nil)
    #expect(OfflineTransferProgress.percent([(30, -1)], trackCount: 1) == nil)
    #expect(OfflineTransferProgress.percent([(120, 100)], trackCount: 1) == 99)
    #expect(OfflineTransferProgress.percent([(-1, 100)], trackCount: 1) == 0)
}

@MainActor
@Test func restoresCompletedBackgroundTransferAndFinishesItOnForeground() async throws {
    let source = try #require(Bundle.module.url(forResource: "subtitles", withExtension: "mp4", subdirectory: "Fixtures"))
    let directory = FileManager.default.temporaryDirectory.appending(path: "offline-restore-\(UUID())")
    defer { try? FileManager.default.removeItem(at: directory) }
    let video = VideoSummary(id: "M7lc1UVf-VE", title: "Resume Me")
    let record = PendingOfflineVideo(video: video, quality: .compact, needsAudio: false, videoTaskID: 42)
    let key = OfflineTransferKey(attempt: record.attempt, track: .video)
    let draft = OfflineTransferKey.folder(in: directory, attempt: record.attempt)
    try FileManager.default.createDirectory(at: draft, withIntermediateDirectories: true)
    try JSONEncoder().encode([record]).write(to: directory.appending(path: "jobs.json"))

    let transport = OfflineTransferSession(directory: directory, background: false)
    let library = OfflineDownloads(directory: directory, transfer: transport, foreground: false) { _, _ in
        Issue.record("A restored download must reuse its existing files.")
        throw URLError(.notConnectedToInternet)
    }
    #expect(transport.recoverKey?(42) == key)
    transport.receive?(.progress(key, received: 20, expected: 100))
    #expect(library.jobs.first?.state == .downloading(percent: 20))
    try FileManager.default.copyItem(at: source, to: key.location(in: directory))
    transport.receive?(.finished(key))
    #expect(library.jobs.first?.state == .awaitingPreparation)
    #expect(library.localURL(videoID: video.id) == nil)

    let relaunched = OfflineDownloads(directory: directory, foreground: false) { _, _ in
        Issue.record("Local preparation must resume without resolving a new stream.")
        throw URLError(.notConnectedToInternet)
    }
    #expect(relaunched.jobs.first?.state == .awaitingPreparation)
    relaunched.setForeground(true)
    try await waitForOffline { relaunched.jobs.isEmpty || relaunched.jobs.contains { $0.state.canRetry } }
    #expect(relaunched.jobs.isEmpty)
    #expect(relaunched.localURL(videoID: video.id) != nil)
}

@MainActor
@Test func storesPlayableOfflineFilesAndRestoresThemAfterRelaunch() async throws {
    let source = try #require(Bundle.module.url(forResource: "subtitles", withExtension: "mp4", subdirectory: "Fixtures"))
    let directory = FileManager.default.temporaryDirectory.appending(path: "offline-tests-\(UUID())")
    defer { try? FileManager.default.removeItem(at: directory) }
    let library = OfflineDownloads(directory: directory) { _, _ in OfflineSource(video: source, audio: nil) }
    let original = VideoSummary(id: "M7lc1UVf-VE", title: "Original")
    let compact = VideoSummary(id: "QdBZY2fkU-0", title: "Compressed")
    library.enqueue(original, quality: .original)
    library.enqueue(original, quality: .original)
    library.enqueue(compact, quality: .compact)

    try await waitForOffline { library.jobs.isEmpty || library.jobs.contains { $0.state.canRetry } }
    #expect(library.jobs.isEmpty)
    #expect(library.savedVideos.map(\.id) == [compact.id, original.id])
    let originalFile = try #require(library.localURL(videoID: original.id))
    #expect(try Data(contentsOf: originalFile) == Data(contentsOf: source))
    let compactFile = try #require(library.localURL(videoID: compact.id))
    let asset = AVURLAsset(url: compactFile)
    let videos = try await asset.loadTracks(withMediaType: .video)
    let audio = try await asset.loadTracks(withMediaType: .audio)
    #expect(videos.count == 1 && audio.count == 1)
    #expect(library.savedVideos[0].byteCount <= library.savedVideos[1].byteCount)

    let reopened = OfflineDownloads(directory: directory) { _, _ in throw OfflineError.noCompatibleStream }
    #expect(reopened.localURL(videoID: compact.id) == compactFile)
    reopened.remove(videoID: compact.id)
    #expect(reopened.localURL(videoID: compact.id) == nil)
    #expect(!FileManager.default.fileExists(atPath: compactFile.path))
    #expect(reopened.savedVideos.map(\.id) == [original.id])
}

@MainActor
@Test func keepsTheSavedFormatUntilAReplacementSucceedsAcrossRelaunch() async throws {
    let audio = try #require(Bundle.module.url(forResource: "silence", withExtension: "m4a", subdirectory: "Fixtures"))
    let movie = try #require(Bundle.module.url(forResource: "subtitles", withExtension: "mp4", subdirectory: "Fixtures"))
    let directory = FileManager.default.temporaryDirectory.appending(path: "offline-replace-\(UUID())")
    defer { try? FileManager.default.removeItem(at: directory) }
    let video = VideoSummary(id: "M7lc1UVf-VE", title: "Episode")
    let original = OfflineDownloads(directory: directory) { _, quality in
        guard quality.isAudioOnly else { throw OfflineError.noCompatibleStream }
        return OfflineSource(audioOnly: OfflineTrackSource(url: audio))
    }
    original.enqueue(video, quality: .audioOnly)
    try await waitForOffline { original.jobs.isEmpty || original.jobs.first?.state.canRetry == true }
    let originalURL = try #require(original.localURL(videoID: video.id))

    original.replace(video, quality: .standard)
    try await waitForOffline { original.jobs.first?.state.canRetry == true }
    #expect(original.localURL(videoID: video.id) == originalURL)

    let reopened = OfflineDownloads(directory: directory, foreground: false) { _, _ in
        OfflineSource(video: movie, audio: nil)
    }
    let retry = try #require(reopened.jobs.first)
    #expect(retry.replacesExisting)
    reopened.retry(retry)
    reopened.cancel(videoID: video.id)
    #expect(reopened.localURL(videoID: video.id) == originalURL)
    reopened.replace(video, quality: .original)
    let resumed = OfflineDownloads(directory: directory) { _, _ in OfflineSource(video: movie, audio: nil) }
    #expect(resumed.localURL(videoID: video.id) == originalURL)
    try await waitForOffline { resumed.jobs.isEmpty || resumed.jobs.first?.state.canRetry == true }
    #expect(resumed.jobs.isEmpty)
    #expect(resumed.savedVideos.map(\.quality) == [.original])
    #expect(resumed.localURL(videoID: video.id)?.pathExtension == "mp4")
    #expect(!FileManager.default.fileExists(atPath: originalURL.path))
}

@MainActor
@Test(arguments: [false, true])
func savesAnActual144pVideoWithAudioAndPreservesOrientation(portrait: Bool) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "offline-144p-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = directory.appending(path: "source.mp4")
    try await writeVideoFixture(to: source, portrait: portrait)
    let audio = try #require(Bundle.module.url(forResource: "silence", withExtension: "m4a", subdirectory: "Fixtures"))
    let library = OfflineDownloads(directory: directory.appending(path: "downloads")) { _, _ in
        OfflineSource(video: source, audio: audio)
    }
    let id = "M7lc1UVf-VE"
    library.enqueue(VideoSummary(id: id), quality: .veryLow)

    try await waitForOffline { library.jobs.isEmpty || library.jobs.contains { $0.state.canRetry } }
    let file = try #require(library.localURL(videoID: id), "\(library.jobs.map { $0.state.message })")
    let asset = AVURLAsset(url: file)
    let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let audioTracks = try await asset.loadTracks(withMediaType: .audio)
    let (size, orientation) = try await video.load(.naturalSize, .preferredTransform)
    let display = CGRect(origin: .zero, size: size).applying(orientation).standardized.size
    let expected = portrait ? CGSize(width: 144, height: 256) : CGSize(width: 256, height: 144)
    #expect(display == expected)
    #expect(audioTracks.count == 1)
}

@MainActor
private func writeVideoFixture(to url: URL, portrait: Bool) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360,
    ])
    if portrait {
        input.transform = CGAffineTransform(rotationAngle: .pi / 2)
            .concatenating(CGAffineTransform(translationX: 360, y: 0))
    }
    let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
    try #require(writer.canAdd(input))
    writer.add(input)
    try #require(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    var pixels: CVPixelBuffer?
    try #require(CVPixelBufferCreate(kCFAllocatorDefault, 640, 360, kCVPixelFormatType_32BGRA, nil, &pixels)
                 == kCVReturnSuccess)
    let buffer = try #require(pixels)
    try #require(CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess)
    if let address = CVPixelBufferGetBaseAddress(buffer) {
        address.initializeMemory(as: UInt8.self, repeating: 0,
                                 count: CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer))
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    for frame in 0..<6 {
        while !input.isReadyForMoreMediaData && .now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(input.isReadyForMoreMediaData)
        try #require(adapter.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 12)))
    }
    input.markAsFinished()
    await writer.finishWriting()
    try #require(writer.status == .completed)
}

@MainActor
@Test func combinesSeparateStreamsIntoOnePlayableMP4() async throws {
    let video = try #require(Bundle.module.url(forResource: "subtitles", withExtension: "mp4", subdirectory: "Fixtures"))
    let audio = try #require(Bundle.module.url(forResource: "silence", withExtension: "m4a", subdirectory: "Fixtures"))
    let directory = FileManager.default.temporaryDirectory.appending(path: "offline-composition-\(UUID())")
    defer { try? FileManager.default.removeItem(at: directory) }
    let library = OfflineDownloads(directory: directory) { _, _ in OfflineSource(video: video, audio: audio) }
    let id = "M7lc1UVf-VE"
    library.enqueue(VideoSummary(id: id), quality: .original)

    try await waitForOffline { library.jobs.isEmpty || library.jobs.contains { $0.state.canRetry } }
    let file = try #require(library.localURL(videoID: id), "\(library.jobs.map { $0.state.message })")
    let asset = AVURLAsset(url: file)
    let videoTracks = try await asset.loadTracks(withMediaType: .video)
    let audioTracks = try await asset.loadTracks(withMediaType: .audio)
    #expect(videoTracks.count == 1 && audioTracks.count == 1)
    #expect(library.jobs.isEmpty)
}

@MainActor
@Test func playsSavedVideoBeforeTryingTheNetworkOrWebPlayer() async throws {
    let source = try #require(Bundle.module.url(forResource: "subtitles", withExtension: "mp4", subdirectory: "Fixtures"))
    let controller = PlayerController(resolver: UnavailableOfflineResolver(), forceWeb: { true }, offlineURL: { _ in source })
    controller.play(VideoSummary(id: "M7lc1UVf-VE"))
    defer { controller.close() }
    try await waitForOffline { controller.position > 0 || controller.playbackError != nil }
    #expect(controller.playbackError == nil)
    #expect(!controller.usingFallback)
    #expect(controller.position > 0)
}

private struct UnavailableOfflineResolver: StreamResolver {
    func resolve(videoID: String, maxHeight: Int) async throws -> URL { throw URLError(.notConnectedToInternet) }
}

@Test func innerTubeExtractorSelectsH264OriginalAudioAndFiltersInvalidStreams() throws {
    let html = #"<html><script>ytcfg.set({"VISITOR_DATA":"CgtTestVisitorToken123"});</script></html>"#
    #expect(InnerTubeOfflineExtractor.extractVisitorData(from: html) == "CgtTestVisitorToken123")

    let json = """
    {
      "playabilityStatus": { "status": "OK" },
      "videoDetails": { "videoId": "mXFx10RFOjk" },
      "streamingData": {
        "adaptiveFormats": [
          {
            "itag": 399,
            "url": "https://cdn.example/video-1080-av1?itag=399",
            "mimeType": "video/mp4; codecs=\\"av01.0.08M.08\\"",
            "bitrate": 2400000,
            "height": 1080,
            "contentLength": "90000000"
          },
          {
            "itag": 137,
            "url": "https://cdn.example/video-1080-h264?itag=137",
            "mimeType": "video/mp4; codecs=\\"avc1.640028\\"",
            "bitrate": 2200000,
            "height": 1080,
            "contentLength": "95000000"
          },
          {
            "itag": 136,
            "url": "https://cdn.example/video-720-h264?itag=136",
            "mimeType": "video/mp4; codecs=\\"avc1.4D401F\\"",
            "bitrate": 1200000,
            "height": 720,
            "contentLength": "45000000"
          },
          {
            "itag": 135,
            "url": "https://cdn.example/video-480-throttled?itag=135&n=unsolved",
            "mimeType": "video/mp4; codecs=\\"avc1.4D401F\\"",
            "bitrate": 700000,
            "height": 480,
            "contentLength": "25000000"
          },
          {
            "itag": 160,
            "url": "https://cdn.example/video-144-h264?itag=160",
            "mimeType": "video/mp4; codecs=\\"avc1.4D400C\\"",
            "bitrate": 120000,
            "height": 144,
            "contentLength": "5000000"
          },
          {
            "itag": 999,
            "url": "https://cdn.example/video-drm?itag=999",
            "mimeType": "video/mp4; codecs=\\"avc1.640028\\"",
            "bitrate": 9000000,
            "height": 2160,
            "contentLength": "200000000",
            "drmFamilies": ["WIDEVINE"]
          },
          {
            "itag": 140,
            "url": "https://cdn.example/audio-dubbed?itag=140",
            "mimeType": "audio/mp4; codecs=\\"mp4a.40.2\\"",
            "bitrate": 256000,
            "contentLength": "12000000",
            "audioTrack": { "displayName": "Spanish", "id": "es.4", "audioIsDefault": false }
          },
          {
            "itag": 140,
            "url": "https://cdn.example/audio-original?itag=140",
            "mimeType": "audio/mp4; codecs=\\"mp4a.40.2\\"",
            "bitrate": 128000,
            "contentLength": "8000000",
            "audioTrack": { "displayName": "French original", "id": "fr.4", "audioIsDefault": true }
          }
        ]
      }
    }
    """
    let response = try JSONDecoder().decode(InnerTubeOfflineExtractor.PlayerResponse.self, from: Data(json.utf8))

    let original = try InnerTubeOfflineExtractor.selectOfflineSource(
        from: response, videoID: "mXFx10RFOjk", quality: .original, av1Supported: true
    )
    #expect(original.video.url.absoluteString == "https://cdn.example/video-1080-h264?itag=137")
    #expect(original.video.expectedBytes == 95_000_000)
    #expect(original.video.supportsRangeQuery)
    #expect(original.audio?.url.absoluteString == "https://cdn.example/audio-original?itag=140")
    #expect(original.audio?.expectedBytes == 8_000_000)

    let standard = try InnerTubeOfflineExtractor.selectOfflineSource(
        from: response, videoID: "mXFx10RFOjk", quality: .standard, av1Supported: true
    )
    #expect(standard.video.url.absoluteString == "https://cdn.example/video-720-h264?itag=136")

    // 480p stream has an unsolved n= param so .compact falls back to 144p
    let compact = try InnerTubeOfflineExtractor.selectOfflineSource(
        from: response, videoID: "mXFx10RFOjk", quality: .compact, av1Supported: true
    )
    #expect(compact.video.url.absoluteString == "https://cdn.example/video-144-h264?itag=160")
}

@Test func transferKeysAndRangeURLsHandleChunkedParts() {
    let attempt = UUID()
    let single = OfflineTransferKey(attempt: attempt, track: .video)
    #expect(OfflineTransferKey(single.description) == single)
    #expect(single.part == nil)

    let chunk = OfflineTransferKey(attempt: attempt, track: .audio, part: 3)
    #expect(OfflineTransferKey(chunk.description) == chunk)
    #expect(chunk.part == 3)
    #expect(chunk.location(in: URL(fileURLWithPath: "/tmp")).lastPathComponent == "input.m4a.part-3")

    let base = URL(string: "https://example.com/videoplayback?itag=136&clen=100")!
    let ranged = OfflineDownloads.rangeURL(from: base, start: 0, end: 49)
    let replaced = OfflineDownloads.rangeURL(from: ranged, start: 50, end: 99)
    #expect(URLComponents(url: ranged, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "range" })?.value == "0-49")
    #expect(URLComponents(url: replaced, resolvingAgainstBaseURL: false)?.queryItems?.filter({ $0.name == "range" }).map(\.value) == ["50-99"])
}

@MainActor
@Test func restoresAndAssemblesChunkedPartsIntoPlayableMP4() async throws {
    let videoSource = try #require(Bundle.module.url(forResource: "subtitles", withExtension: "mp4", subdirectory: "Fixtures"))
    let audioSource = try #require(Bundle.module.url(forResource: "silence", withExtension: "m4a", subdirectory: "Fixtures"))
    let videoData = try Data(contentsOf: videoSource)
    let audioData = try Data(contentsOf: audioSource)

    let directory = FileManager.default.temporaryDirectory.appending(path: "offline-chunks-\(UUID())")
    defer { try? FileManager.default.removeItem(at: directory) }

    let video = VideoSummary(id: "M7lc1UVf-VE", title: "Chunked Video")
    let chunkSize: Int64 = Int64(max(1, videoData.count / 3))
    let videoParts = Int((Int64(videoData.count) + chunkSize - 1) / chunkSize)
    let audioParts = Int((Int64(audioData.count) + chunkSize - 1) / chunkSize)
    #expect(videoParts >= 3)

    let record = PendingOfflineVideo(
        video: video,
        quality: .original,
        needsAudio: true,
        videoPartCount: videoParts,
        audioPartCount: audioParts,
        videoBytes: Int64(videoData.count),
        audioBytes: Int64(audioData.count),
        chunkSize: chunkSize
    )
    let draft = OfflineTransferKey.folder(in: directory, attempt: record.attempt)
    try FileManager.default.createDirectory(at: draft, withIntermediateDirectories: true)
    try JSONEncoder().encode([record]).write(to: directory.appending(path: "jobs.json"))

    func writePart(_ data: Data, track: OfflineTrack, index: Int) throws {
        let start = index * Int(chunkSize)
        let end = min(start + Int(chunkSize), data.count)
        let key = OfflineTransferKey(attempt: record.attempt, track: track, part: index)
        try data[start..<end].write(to: key.location(in: directory))
    }

    // Stage part 0 of video only first to verify partial progress
    try writePart(videoData, track: .video, index: 0)

    let transport = OfflineTransferSession(directory: directory, background: false)
    let library = OfflineDownloads(directory: directory, transfer: transport, foreground: false, chunkSize: chunkSize) { _, _ in
        Issue.record("Restored chunks must be assembled without network access.")
        throw URLError(.notConnectedToInternet)
    }
    if case let .downloading(percent?) = library.jobs.first?.state {
        #expect(percent > 0 && percent < 99)
    } else {
        Issue.record("Expected .downloading state with percentage, got \(String(describing: library.jobs.first?.state))")
    }

    // Stage all remaining video & audio parts and deliver final finished event
    for i in 1..<videoParts { try writePart(videoData, track: .video, index: i) }
    for i in 0..<audioParts { try writePart(audioData, track: .audio, index: i) }
    transport.receive?(.finished(OfflineTransferKey(attempt: record.attempt, track: .audio, part: audioParts - 1)))
    #expect(library.jobs.first?.state == .awaitingPreparation)

    library.setForeground(true)
    try await waitForOffline { library.jobs.isEmpty || library.jobs.contains { $0.state.canRetry } }
    #expect(library.jobs.isEmpty, "\(library.jobs.map { $0.state.message })")
    let file = try #require(library.localURL(videoID: video.id))
    let asset = AVURLAsset(url: file)
    let videoTracks = try await asset.loadTracks(withMediaType: .video)
    let audioTracks = try await asset.loadTracks(withMediaType: .audio)
    #expect(videoTracks.count == 1 && audioTracks.count == 1)
}

@MainActor
@Test(.enabled(if: ProcessInfo.processInfo.environment["TITUBE_LIVE_OFFLINE_VIDEO_ID"] != nil))
func liveOfflineDownloadResolvesAndSavesPlayableVideo() async throws {
    let id = try #require(ProcessInfo.processInfo.environment["TITUBE_LIVE_OFFLINE_VIDEO_ID"])
    let resolver = YouTubeKitResolver()
    let source = try await resolver.offlineSource(videoID: id, quality: .veryLow)
    #expect(source.video.url.scheme == "https")
    #expect(source.video.supportsRangeQuery)

    guard ProcessInfo.processInfo.environment["TITUBE_LIVE_OFFLINE_DOWNLOAD"] == "1" else { return }
    let directory = FileManager.default.temporaryDirectory.appending(path: "offline-live-\(UUID())")
    defer { try? FileManager.default.removeItem(at: directory) }
    let library = OfflineDownloads(directory: directory) { videoID, quality in
        try await resolver.offlineSource(videoID: videoID, quality: quality)
    }
    library.enqueue(VideoSummary(id: id, title: "Live offline test"), quality: .veryLow)
    let deadline = ContinuousClock.now.advanced(by: .seconds(60))
    while !(library.jobs.isEmpty || library.jobs.contains { $0.state.canRetry }) && .now < deadline {
        try await Task.sleep(for: .milliseconds(100))
    }
    let file = try #require(library.localURL(videoID: id), "\(library.jobs.map { $0.state.message })")
    let asset = AVURLAsset(url: file)
    #expect(try await !asset.loadTracks(withMediaType: .video).isEmpty)
    #expect(try await !asset.loadTracks(withMediaType: .audio).isEmpty)
}

@MainActor
private func waitForOffline(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(8))
    while !condition() && .now < deadline {
        try await Task.sleep(for: .milliseconds(40))
    }
}
