import AppIntents
import Core
import Observation
import Playback

@MainActor
@Observable
final class SharedVideoRequests {
    struct Request: Identifiable {
        let id = UUID()
        let link: SharedVideoLink
    }

    static let shared = SharedVideoRequests()
    var pending: Request?

    func open(_ link: SharedVideoLink) {
        pending = Request(link: link)
    }
}

struct OpenYouTubeLinkIntent: AppIntent {
    static let title: LocalizedStringResource = "Open YouTube Link in TiTube"
    static let description = IntentDescription("Plays the YouTube video from the shared link or text.")

    @available(iOS 26.0, macOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @available(iOS, deprecated: 26.0)
    @available(macOS, deprecated: 26.0)
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "Shared Link or Text", inputConnectionBehavior: .connectToPreviousIntentResult)
    var sharedText: String

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$sharedText) in TiTube")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let link = SharedVideoLink(sharedText: sharedText) else { throw InvalidSharedLink() }
        SharedVideoRequests.shared.open(link)
        return .result()
    }

    private struct InvalidSharedLink: LocalizedError {
        var errorDescription: String? { String(localized: "Choose a link to a YouTube video.") }
    }
}

struct CastYouTubeLinkToTVIntent: AppIntent {
    static let title: LocalizedStringResource = "Stream YouTube Link to TV"
    static let description = IntentDescription("Streams a shared YouTube video directly to your TiTube TV receiver.")

    @Parameter(title: "Shared Link or Text", inputConnectionBehavior: .connectToPreviousIntentResult)
    var sharedText: String

    @Parameter(title: "TV Address (optional)")
    var tvAddress: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Stream \(\.$sharedText) to TV")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let link = SharedVideoLink(sharedText: sharedText) else {
            throw CastIntentError.invalidLink
        }
        let address = tvAddress?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // A one-off address must not replace the receiver saved in Settings, so it gets a client with no storage.
        let client = RemoteTVClient(defaults: address.isEmpty ? .standard : nil)
        if !address.isEmpty {
            guard await client.setManualAddress(address) else {
                throw CastIntentError.unreachable(client.manualAddressError ?? String(localized: "TV address unavailable."))
            }
        } else if client.selectedDevice == nil {
            throw CastIntentError.unreachable(String(localized: "No TiTube TV receiver configured. Open Settings or provide a TV address."))
        }
        if !client.isReachable { await client.refreshStatus() }
        let ok = await client.play(
            videoID: link.videoID,
            title: "",
            startSeconds: link.startSeconds ?? 0,
            maxHeight: 1080,
            sponsorBlock: true
        )
        guard ok else {
            throw CastIntentError.unreachable(client.lastError ?? String(localized: "Unable to reach your TiTube TV receiver."))
        }
        return .result()
    }

    private enum CastIntentError: LocalizedError {
        case invalidLink
        case unreachable(String)

        var errorDescription: String? {
            switch self {
            case .invalidLink:
                return String(localized: "Choose a link to a YouTube video.")
            case let .unreachable(message):
                return message
            }
        }
    }
}
