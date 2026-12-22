import AVFoundation
import Core
import Foundation
import Testing
@testable import Playback

private actor SpyStreamResolver: StreamResolver {
    let audioURL: URL
    let videoURL: URL
    private(set) var audioCalls: [String] = []
    private(set) var videoCalls: [String] = []

    init(audioURL: URL, videoURL: URL) {
        self.audioURL = audioURL
        self.videoURL = videoURL
    }

    func resolve(videoID: String, maxHeight: Int) async throws -> URL {
        videoCalls.append(videoID)
        return videoURL
    }

    func resolveAudioOnly(videoID: String) async throws -> URL {
        audioCalls.append(videoID)
        return audioURL
    }
}

@MainActor
@Suite(.serialized)
struct MusicPlaybackTests {
    @Test func musicModeUsesAudioOnlyStreamAndSwitchesToVideoAtSamePosition() async throws {
        let audio = try #require(Bundle.module.url(forResource: "silence", withExtension: "m4a", subdirectory: "Fixtures"))
        let video = try #require(Bundle.module.url(forResource: "subtitles", withExtension: "mp4", subdirectory: "Fixtures"))
        let resolver = SpyStreamResolver(audioURL: audio, videoURL: video)
        let player = PlayerController(resolver: resolver)
        defer { player.close() }

        let tracks = [
            Core.MusicTrack(id: "M7lc1UVf-VE", title: "Track 1", artist: "Artist 1", duration: 14),
            Core.MusicTrack(id: "dQw4w9WgXcQ", title: "Track 2", artist: "Artist 2", duration: 14)
        ]

        player.playMusic(tracks[0], queue: tracks, startExpanded: false)
        #expect(player.mode == .music)
        #expect(player.presentation == .minimized)
        #expect(player.musicVisualMode == .song)

        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while !player.isPlaying && .now < deadline {
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(player.isPlaying)
        #expect(await resolver.audioCalls == ["M7lc1UVf-VE"])
        #expect(await resolver.videoCalls.isEmpty)

        // Switch from Song (audio-only) to Video mode
        player.setMusicVisualMode(.video)
        let switchDeadline = ContinuousClock.now.advanced(by: .seconds(4))
        while (await resolver.videoCalls).isEmpty && .now < switchDeadline {
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(await resolver.videoCalls == ["M7lc1UVf-VE"])

        // Next & previous queue navigation
        player.nextTrack()
        #expect(player.currentTrack?.id == "dQw4w9WgXcQ")
        player.previousTrack()
        #expect(player.currentTrack?.id == "M7lc1UVf-VE")
    }

    @Test func downloadedSelectionAdvancesWithLocalFilesAndSkipsMissingTracks() async throws {
        let audio = try #require(Bundle.module.url(forResource: "silence", withExtension: "m4a", subdirectory: "Fixtures"))
        let resolver = SpyStreamResolver(audioURL: audio, videoURL: audio)
        let tracks = ["M7lc1UVf-VE", "9bZkp7q19f0", "dQw4w9WgXcQ"].map {
            Core.MusicTrack(id: $0, title: $0, artist: "Test", duration: 28)
        }
        let player = PlayerController(resolver: resolver, offlineURL: { $0 == tracks[1].id ? nil : audio },
            loadPosition: { _ in 0.75 }, fetchRadioQueue: { _ in
                Issue.record("A downloaded selection must end without online radio.")
                return []
            })
        defer { player.close() }
        player.playDownloadedMusic([tracks[0]], shuffled: false)
        #expect(player.mode == .music)
        #expect(player.position == 0.75)
        player.playDownloadedMusic(tracks, shuffled: false)
        #expect(player.queue.map(\.id) == [tracks[0].id, tracks[2].id])
        let ready = ContinuousClock.now.advanced(by: .seconds(4))
        while !player.isPlaying && .now < ready {
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(abs(player.duration - 14) < 0.2)
        player.seek(to: 13)
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        while player.currentTrack?.id != tracks[2].id && .now < deadline {
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(player.currentTrack?.id == tracks[2].id)
        player.nextTrack()
        #expect(await resolver.audioCalls.isEmpty)
        #expect(await resolver.videoCalls.isEmpty)

        player.play(tracks[0].videoSummary)
        #expect(player.mode == .video)
        let videoDeadline = ContinuousClock.now.advanced(by: .seconds(2))
        while await resolver.videoCalls.isEmpty, .now < videoDeadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(await resolver.videoCalls == [tracks[0].id])
    }

    @Test func offlineDownloadsSavesPlayableAudioOnlyM4AFile() async throws {
        let audio = try #require(Bundle.module.url(forResource: "silence", withExtension: "m4a", subdirectory: "Fixtures"))
        let directory = FileManager.default.temporaryDirectory.appending(path: "offline-audio-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }

        let library = OfflineDownloads(directory: directory) { _, quality in
            #expect(quality == .audioOnly)
            return OfflineSource(audioOnly: OfflineTrackSource(url: audio))
        }
        let track = VideoSummary(id: "M7lc1UVf-VE", title: "Audio Track")
        library.enqueue(track, quality: .audioOnly)

        let deadline = ContinuousClock.now.advanced(by: .seconds(6))
        while !(library.jobs.isEmpty || library.jobs.contains { $0.state.canRetry }) && .now < deadline {
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(library.jobs.isEmpty)
        let savedURL = try #require(library.localURL(videoID: track.id))
        #expect(savedURL.pathExtension == "m4a")
        let asset = AVURLAsset(url: savedURL)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        #expect(audioTracks.count == 1)
    }

    @Test func offlineProvenanceUndoAndDeferredRemoval() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let track = Core.MusicTrack(id: "M7lc1UVf-VE", title: "Local", albumID: "album")
        let folder = dir.appending(path: track.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let legacy = OfflineVideo(video: track.videoSummary, quality: .audioOnly, byteCount: 3)
        try JSONEncoder().encode(legacy).write(to: folder.appending(path: "video.json"))
        let file = folder.appending(path: "video.m4a")
        try Data([1, 2, 3]).write(to: file)
        func open() -> OfflineDownloads {
            OfflineDownloads(directory: dir, foreground: false) { _, _ in throw URLError(.notConnectedToInternet) }
        }
        let library = open()
        #expect(library.downloadedTracks.isEmpty)
        library.includeInMusic(videoID: track.id)
        #expect(open().downloadedTracks.first?.id == track.id)
        library.remove(videoID: track.id)
        #expect(library.savedVideos.isEmpty)
        #expect(library.canUndoMusicRemoval)
        library.undoMusicRemoval()
        #expect(library.excludedMusicIDs.isEmpty)
        library.playingID = { track.id }
        library.remove(videoID: track.id)
        try await Task.sleep(for: .milliseconds(5200))
        #expect(!library.canUndoMusicRemoval)
        #expect(FileManager.default.fileExists(atPath: file.path))
        library.playingID = { nil }
        library.finishRemovals()
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let reopened = open()
        reopened.enqueueMusic(track, automatic: true)
        #expect(reopened.jobs.isEmpty)
        reopened.enqueueMusic(track, automatic: false)
        #expect(open().jobs.first?.musicTrack?.albumID == "album")
    }

    @Test func innerTubeExtractorSupportsAudioOnlyQuality() throws {
        let json = """
        {
          "playabilityStatus": { "status": "OK" },
          "videoDetails": { "videoId": "mXFx10RFOjk" },
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 140,
                "url": "https://cdn.example/audio-original?itag=140",
                "mimeType": "audio/mp4; codecs=\\"mp4a.40.2\\"",
                "bitrate": 128000,
                "contentLength": "4200000",
                "audioTrack": { "displayName": "Original", "id": "en.4", "audioIsDefault": true }
              }
            ]
          }
        }
        """
        let response = try JSONDecoder().decode(InnerTubeOfflineExtractor.PlayerResponse.self, from: Data(json.utf8))
        let source = try InnerTubeOfflineExtractor.selectOfflineSource(
            from: response, videoID: "mXFx10RFOjk", quality: .audioOnly, av1Supported: true
        )
        #expect(source.isAudioOnly)
        #expect(source.audio == nil)
        #expect(source.video.url.absoluteString == "https://cdn.example/audio-original?itag=140")
        #expect(source.video.expectedBytes == 4_200_000)
    }

    @Test func innerTubeExtractorPrefersAACLCAndPlayerKeepsCatalogDurationWhenAudioOverReports() async throws {
        let json = """
        {
          "playabilityStatus": { "status": "OK" },
          "videoDetails": { "videoId": "mXFx10RFOjk" },
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 139,
                "url": "https://cdn.example/audio-heaac?itag=139",
                "mimeType": "audio/mp4; codecs=\\"mp4a.40.5\\"",
                "bitrate": 256000
              },
              {
                "itag": 140,
                "url": "https://cdn.example/audio-aaclc?itag=140",
                "mimeType": "audio/mp4; codecs=\\"mp4a.40.2\\"",
                "bitrate": 128000
              }
            ]
          }
        }
        """
        let response = try JSONDecoder().decode(InnerTubeOfflineExtractor.PlayerResponse.self, from: Data(json.utf8))
        let source = try InnerTubeOfflineExtractor.selectOfflineSource(
            from: response, videoID: "mXFx10RFOjk", quality: .audioOnly, av1Supported: true
        )
        #expect(source.video.url.absoluteString == "https://cdn.example/audio-aaclc?itag=140")

        // Verify audio-only playback keeps trusted catalog duration when asset duration is >1.35× catalog duration
        let audio = try #require(Bundle.module.url(forResource: "silence", withExtension: "m4a", subdirectory: "Fixtures"))
        let resolver = SpyStreamResolver(audioURL: audio, videoURL: audio)
        let player = PlayerController(resolver: resolver)
        defer { player.close() }

        let track = Core.MusicTrack(id: "M7lc1UVf-VE", title: "Short Song", artist: "Artist", duration: 1.0)
        player.playMusic(track, queue: [track], startExpanded: false)
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while !player.isPlaying && .now < deadline {
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(player.isPlaying)
        // silence.m4a is ~2.0s (> 1.35× 1.0s), so PlayerController should preserve trusted 1.0s duration.
        #expect(player.duration == 1.0)
    }
}
