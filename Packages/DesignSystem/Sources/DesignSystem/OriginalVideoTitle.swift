import Core
import SwiftUI

public extension EnvironmentValues {
    @Entry var videoTitleCatalog: (any VideoCatalog)? = nil
}

/// Resolve only visible videos and pass the same metadata to the label, accessibility and actions.
public struct WithOriginalVideoTitle<Content: View>: View {
    private let video: VideoSummary
    private let content: (VideoSummary) -> Content
    @Environment(\.videoTitleCatalog) private var catalog
    @State private var resolved: (id: String, title: String)?

    public init(_ video: VideoSummary, @ViewBuilder content: @escaping (VideoSummary) -> Content) {
        self.video = video
        self.content = content
    }

    private var displayed: VideoSummary {
        guard let resolved, resolved.id == video.id else { return video }
        var result = video
        result.title = resolved.title
        return result
    }

    public var body: some View {
        content(displayed)
            .task(id: video.id) {
                guard let title = await catalog?.originalTitle(videoID: video.id), !Task.isCancelled else { return }
                resolved = (video.id, title)
            }
    }
}
