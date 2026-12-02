import Core
import Foundation
import YouTubeKit

public struct YouTubeKitResolver: StreamResolver {
    private let allowRemote: @MainActor @Sendable () -> Bool

    public init(allowRemote: @escaping @MainActor @Sendable () -> Bool = { false }) {
        self.allowRemote = allowRemote
    }

    public func resolve(videoID: String, maxHeight: Int) async throws -> URL {
        let video = await sourceVideo(id: videoID)
        if let hls = try? await video.livestreams.first(where: { $0.streamType == .hls }) {
            try Task.checkCancellation()
            return hls.url
        }
        try Task.checkCancellation()
        let streams = try await video.streams
        let stream = streams.filter {
            guard let height = $0.videoResolution else { return false }
            return $0.includesVideoAndAudioTrack && $0.isNativelyPlayable && height <= maxHeight
        }.max { ($0.videoResolution ?? 0) < ($1.videoResolution ?? 0) }
        guard let stream else { throw URLError(.resourceUnavailable) }
        return stream.url
    }

    public func resolveAudioOnly(videoID: String) async throws -> URL {
        if let direct = try? await InnerTubeOfflineExtractor().resolveAudioOnlyURL(videoID: videoID) {
            try Task.checkCancellation()
            return direct
        }
        try Task.checkCancellation()
        let video = await sourceVideo(id: videoID)
        let streams = try await video.streams
        if let bestAudio = streams.filter({
            !$0.includesVideoTrack && $0.includesAudioTrack && $0.isNativelyPlayable && $0.fileExtension == .m4a
        }).max(by: { ($0.averageBitrate ?? $0.bitrate ?? 0) < ($1.averageBitrate ?? $1.bitrate ?? 0) }) {
            return bestAudio.url
        }
        return try await resolve(videoID: videoID, maxHeight: 360)
    }

    func offlineSource(videoID: String, quality: OfflineQuality) async throws -> OfflineSource {
        do {
            return try await InnerTubeOfflineExtractor().resolve(videoID: videoID, quality: quality)
        } catch {
            try Task.checkCancellation()
        }

        let video = await sourceVideo(id: videoID)
        let streams = try await video.streams.filter { $0.isNativelyPlayable && $0.url.scheme == "https" }
        let audio = streams.filter { !$0.includesVideoTrack && $0.includesAudioTrack && $0.fileExtension == .m4a }
            .max { ($0.averageBitrate ?? $0.bitrate ?? 0) < ($1.averageBitrate ?? $1.bitrate ?? 0) }
        if quality.isAudioOnly {
            guard let audio else { throw OfflineError.noCompatibleStream }
            return OfflineSource(audioOnly: OfflineTrackSource(url: audio.url))
        }
        let candidates = streams.filter {
            $0.fileExtension == .mp4 && $0.videoResolution != nil && ($0.includesAudioTrack || audio != nil)
        }
        let limit = quality.maximumHeight ?? Int.max
        let eligible = candidates.filter { ($0.videoResolution ?? 0) <= limit }
        let choice = eligible.max {
            ($0.videoResolution ?? 0, $0.videoCodec == .avc1 ? 1 : 0, $0.includesAudioTrack ? 1 : 0) <
            ($1.videoResolution ?? 0, $1.videoCodec == .avc1 ? 1 : 0, $1.includesAudioTrack ? 1 : 0)
        } ?? candidates.min {
            ($0.videoResolution ?? 0, $0.videoCodec == .avc1 ? 0 : 1, $0.includesAudioTrack ? 0 : 1) <
            ($1.videoResolution ?? 0, $1.videoCodec == .avc1 ? 0 : 1, $1.includesAudioTrack ? 0 : 1)
        }
        guard let choice else { throw OfflineError.noCompatibleStream }
        return OfflineSource(video: choice.url, audio: choice.includesAudioTrack ? nil : audio?.url)
    }

    private func sourceVideo(id: String) async -> YouTube {
        let methods: [YouTube.ExtractionMethod] = await allowRemote() ? [.local, .remote] : [.local]
        return YouTube(videoID: id, methods: methods)
    }
}
