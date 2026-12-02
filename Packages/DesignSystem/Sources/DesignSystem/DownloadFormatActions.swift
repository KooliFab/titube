import Core
import SwiftUI

public struct DownloadFormatActions: View {
    let video: VideoSummary
    let offline: any OfflineLibrary

    public init(video: VideoSummary, offline: any OfflineLibrary) {
        self.video = video
        self.offline = offline
    }

    public var body: some View {
        Button("Audio only", systemImage: "headphones") {
            offline.enqueue(video, quality: .audioOnly)
        }
        Section("Video") {
            ForEach(OfflineQuality.allCases.filter { !$0.isAudioOnly }, id: \.self) { quality in
                Button(quality.title) { offline.enqueue(video, quality: quality) }
            }
        }
    }
}

public struct DownloadReplacementAction: View {
    let saved: OfflineVideo
    let offline: any OfflineLibrary
    let onRequest: () -> Void

    public init(saved: OfflineVideo, offline: any OfflineLibrary, onRequest: @escaping () -> Void = {}) {
        self.saved = saved
        self.offline = offline
        self.onRequest = onRequest
    }

    public var body: some View {
        let toVideo = saved.quality.isAudioOnly
        Button(toVideo ? "Replace with video" : "Replace with audio",
               systemImage: toVideo ? "play.rectangle" : "headphones") {
            offline.replace(saved.video, quality: toVideo ? .standard : .audioOnly)
            onRequest()
        }
        .disabled(offline.jobs.contains { $0.id == saved.id && !$0.state.canRetry })
    }
}
