import Core
import DesignSystem
import Foundation
import Observation
import Playback
import Storage
import WebKit
#if os(iOS)
import UIKit
#endif
import YTData

#if os(iOS)
@MainActor
final class OfflineDownloadAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        OfflineDownloads.handleBackgroundEvents(identifier: identifier, completion: completionHandler)
    }
}
#endif

/// Application composition root (DIP): wires concrete storage, catalog, playback, and auth implementations.
@MainActor
final class AppServices {
    /// The services of this run, created on first use. The phone's window and the car's screen share them: a second
    /// set would mean a second player.
    static let shared = Result { try AppServices() }

    let catalog: any VideoCatalog
    let musicCatalog: any MusicCatalog
    let library: any LibraryStore & YouTubeSubscriptionStore
    let musicLibrary: any MusicLibraryStore
    let player: any PlayerControlling
    let nativePlayer: PlayerController?
    /// Open video tabs, shared by every scene and restored from the library at launch.
    let videoTabs: VideoTabs?
    /// Opens videos in tabs from lists and menus; `nil` when the player has no tabs.
    let tabOpener: (any VideoTabOpening)?
    /// Disk cache of streamed tab videos, shown in Settings; `nil` in UI tests.
    let videoCache: (any VideoCacheManaging)?
    let webPlayer: WebPlayerView?
    let settings: PlaybackSettings
    let googleSubscriptions: YouTubeSubscriptionSync
    /// Copies the connected channel's playlists and liked music into the music library.
    let youTubeMusicImport: YouTubeMusicImport
    let offlineDownloads: (any OfflineLibrary)?
    /// Saves liked songs for offline listening over Wi-Fi when Settings allows it; `nil` in UI tests.
    let likedMusicSync: LikedMusicOfflineSync?
    /// Fills the music history. It follows the player directly, so it also works when only the car shows the app.
    let musicPlays: MusicPlayRecorder
    let remoteTV: (any RemoteTVCasting)?
    let requests: SharedVideoRequests
    let useTestYouTubeBrowser: Bool
    let isUITesting: Bool

    func setOfflineForeground(_ foreground: Bool) {
        offlineDownloads?.setForeground(foreground)
    }

    func setRemoteTVForeground(_ foreground: Bool) {
        if foreground {
            remoteTV?.startDiscovery()
        } else {
            remoteTV?.stopDiscovery()
        }
    }

    func openSharedVideo(_ request: SharedVideoRequests.Request) async {
        let link = request.link
        let previousID = player.current?.id
        var video: VideoSummary
        if let current = player.current, current.id == link.videoID {
            video = current
        } else {
            let details = try? await catalog.details(videoID: link.videoID)
            guard !Task.isCancelled, player.current?.id == previousID else { return }
            video = details?.summary ?? VideoSummary(id: link.videoID)
            if video.title.isEmpty { video.title = String(localized: "YouTube Video · \(link.videoID)") }
            if video.thumbnailURL == nil {
                video.thumbnailURL = YouTubeID.defaultThumbnailURL(videoID: link.videoID)
            }
        }
        guard !Task.isCancelled, requests.pending?.id == request.id else { return }
        player.openInTab(video)
        if let start = link.startSeconds { player.seek(to: start) }
    }

    func playDownload(_ saved: OfflineVideo) {
        if saved.quality.isAudioOnly {
            player.playDownloadedMusic([MusicTrack(video: saved.video)], shuffled: false)
            player.presentation = .expanded
        } else {
            player.play(saved.video)
        }
    }

    func handleHomeWatchLater(_ action: HomeWatchLaterAction) {
        if !action.saved {
            library.removeFromWatchLater(videoIDs: [action.videoID])
            return
        }
        let initial = VideoSummary(
            id: action.videoID,
            title: action.title.isEmpty ? "YouTube Video · \(action.videoID)" : action.title,
            channelID: action.channelID,
            channelName: action.channelName,
            thumbnailURL: action.thumbnailURL ?? YouTubeID.defaultThumbnailURL(videoID: action.videoID),
            duration: action.duration
        )
        library.setWatchLater(true, video: initial)

        let videoID = action.videoID
        let catalog = self.catalog
        let library = self.library
        Task { @MainActor in
            guard let details = try? await catalog.details(videoID: videoID) else { return }
            guard library.isInWatchLater(videoID: videoID) else { return }
            let fetched = details.summary
            let enriched = VideoSummary(
                id: videoID,
                title: fetched.title.isEmpty ? initial.title : fetched.title,
                channelID: fetched.channelID.isEmpty ? initial.channelID : fetched.channelID,
                channelName: fetched.channelName.isEmpty ? initial.channelName : fetched.channelName,
                thumbnailURL: fetched.thumbnailURL ?? initial.thumbnailURL,
                duration: fetched.duration ?? initial.duration,
                publishedAt: fetched.publishedAt ?? initial.publishedAt,
                viewCount: fetched.viewCount ?? initial.viewCount
            )
            library.setWatchLater(true, video: enriched)
        }
    }

    init(requests: SharedVideoRequests = .shared) throws {
        self.requests = requests
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        isUITesting = arguments.contains("--ui-testing")
        useTestYouTubeBrowser = arguments.contains("--ui-testing-youtube-browser") || isUITesting
        if isUITesting {
            catalog = MockCatalog(pageSize: 5)
            musicCatalog = MockMusicCatalog()
            let library = try SwiftDataLibraryStore(inMemory: true)
            self.library = library
            self.musicLibrary = library
            googleSubscriptions = YouTubeSubscriptionSync(
                library: library,
                auth: FixtureYouTubeOAuthBackend(configured: arguments.contains("--ui-testing-google")),
                client: FixtureYouTubeSubscriptions()
            )
            youTubeMusicImport = YouTubeMusicImport(
                sync: googleSubscriptions, library: library, client: FixtureYouTubeMusicLibrary()
            )
            likedMusicSync = nil
            offlineDownloads = arguments.contains("--ui-testing-offline")
                ? OfflineLibraryFixture(showProgress: arguments.contains("--ui-testing-offline-progress")) : nil
            if arguments.contains("--ui-testing-tv") {
                let testPlaylist = arguments.contains("--ui-testing-playlist")
                let receiver = TVReceiverFixture(interruptPlaylist: testPlaylist)
                if testPlaylist {
                    let tracks = ["M7lc1UVf-VE", "dQw4w9WgXcQ", "9bZkp7q19f0"].enumerated().map {
                        MusicTrack(id: $0.element, title: "Track \($0.offset + 1)", artist: "Artist")
                    }
                    library.createPlaylist(title: "Walk", initialTracks: tracks)
                    for track in tracks.prefix(2) { offlineDownloads?.enqueueMusic(track, automatic: false) }
                }
                let client = RemoteTVClient(defaults: nil, tokenStore: nil) { try await receiver.respond($0) }
                client.selectDevice(RemoteTVDevice.parseManualAddress("livingroom.test"))
                remoteTV = client
            } else {
                remoteTV = nil
            }
            if arguments.contains("--ui-testing-home-tabs") {
                let saved = (1...7).map { index in
                    VideoTab(video: VideoSummary(id: "home-\(index)", title: "Video \(index)"), addedAt: .now)
                }
                library.saveVideoTabs(VideoTabsSnapshot(tabs: saved, activeID: saved.last?.id))
            }
            let tabs = VideoTabs(store: library)
            let mockPlayer = MockPlayerController(videoTabs: tabs)
            player = mockPlayer
            musicPlays = MusicPlayRecorder(player: mockPlayer, library: library)
            nativePlayer = nil
            videoTabs = tabs
            tabOpener = PlayerTabOpener(player: mockPlayer)
            videoCache = nil
            webPlayer = nil
            settings = PlaybackSettings(defaults: nil)
            return
        }
        let liveVideoID = arguments.drop(while: { $0 != "--ui-testing-live-video" }).dropFirst().first
        #else
        isUITesting = false
        useTestYouTubeBrowser = false
        let liveVideoID: String? = nil
        #endif

        let settings = PlaybackSettings(defaults: liveVideoID == nil ? .standard : nil)
        let library = try SwiftDataLibraryStore(inMemory: liveVideoID != nil)
        let musicCatalog = YouTubeMusicCatalog()
        // The fallback player shares the YouTube browser's session, so it plays signed in like the browser.
        let webPlayer = WebPlayerView(dataStore: useTestYouTubeBrowser || liveVideoID != nil
            ? .nonPersistent()
            : WKWebsiteDataStore(forIdentifier: YouTubeBrowserScripts.profile))
        let resolver = YouTubeKitResolver()
        let downloads = OfflineDownloads(resolver: resolver)
        let videoTabs = VideoTabs(store: library)
        // Smaller on iOS, where storage is tighter; the system can also purge it, as it lives in Caches.
        #if os(macOS)
        let videoCacheLimit: Int64 = 2 << 30
        #else
        let videoCacheLimit: Int64 = 512 << 20
        #endif
        // A verification run must leave nothing for the real app to restore.
        let journal = liveVideoID == nil ? TabSessionJournal() : nil
        let videoCache = liveVideoID == nil
            ? MediaDiskCache(directory: MediaDiskCache.defaultDirectory(), limit: videoCacheLimit)
            : nil
        let playback = PlayerController(
            resolver: resolver,
            web: webPlayer,
            maxHeight: { settings.maxHeight },
            forceWeb: { settings.forceWeb },
            offlineURL: { downloads.localURL(videoID: $0) },
            sponsorBlock: SponsorBlockClient(),
            isSponsorBlockEnabled: { settings.sponsorBlockEnabled },
            sponsorBlockCategories: { settings.sponsorBlockCategories },
            isMusicSponsorBlockEnabled: { settings.musicSponsorBlockEnabled },
            showSponsorSkipToast: { settings.showSponsorSkipToast },
            initialSpeed: settings.defaultSpeed,
            subtitlesEnabled: settings.subtitlesEnabled,
            saveSubtitlesPreference: { settings.subtitlesEnabled = $0 },
            loadPosition: { library.position(videoID: $0) },
            savePosition: { library.savePosition($0, videoID: $1) },
            recordWatch: { library.recordWatch($0) },
            fetchRadioQueue: { videoID in try await musicCatalog.radioQueue(for: videoID) },
            videoTabs: videoTabs,
            mediaCache: videoCache,
            journal: journal,
            queueStore: liveVideoID == nil ? MusicQueueStore() : nil
        )
        downloads.playingID = { [weak playback] in playback?.occupiedFileID }
        playback.onFileReleased = { [weak downloads] in downloads?.finishRemovals() }
        catalog = YouTubeCatalog()
        self.musicCatalog = musicCatalog
        self.library = library
        self.musicLibrary = library
        googleSubscriptions = YouTubeSubscriptionSync(library: library, auth: AppAuthYouTubeBackend())
        youTubeMusicImport = YouTubeMusicImport(sync: googleSubscriptions, library: library)
        offlineDownloads = downloads
        likedMusicSync = LikedMusicOfflineSync(
            music: library, offline: downloads, network: UnmeteredNetworkMonitor(),
            isEnabled: { settings.downloadLikedMusicOnWiFi }
        )
        remoteTV = RemoteTVClient(defaults: liveVideoID == nil ? .standard : nil)
        player = playback
        musicPlays = MusicPlayRecorder(player: playback, library: library)
        nativePlayer = playback
        self.videoTabs = videoTabs
        tabOpener = PlayerTabOpener(player: playback)
        self.videoCache = videoCache
        self.webPlayer = webPlayer
        self.settings = settings

        if let journal {
            journal.observeLifecycle()
            if let restoredID = journal.beginRun() { playback.restoreTab(id: restoredID) }
        }
        playback.restoreSavedQueue()

        #if DEBUG
        if let liveVideoID {
            settings.forceWeb = arguments.contains("--ui-testing-live-web")
            let thumbnail = YouTubeID.defaultThumbnailURL(videoID: liveVideoID)
            playback.play(VideoSummary(id: liveVideoID, title: "Verification Playback", thumbnailURL: thumbnail))
            if let backgroundID = arguments.drop(while: { $0 != "--ui-testing-background-video" }).dropFirst().first,
               YouTubeID.isValidVideo(backgroundID) {
                playback.openInBackgroundTab(VideoSummary(id: backgroundID))
            }
        }
        #endif
    }
}

@MainActor
private final class PlayerTabOpener: VideoTabOpening {
    private let player: any PlayerControlling

    init(player: any PlayerControlling) { self.player = player }

    func callAsFunction(_ video: VideoSummary, inBackground: Bool) {
        if inBackground {
            player.openInBackgroundTab(video)
        } else {
            player.openInTab(video)
        }
    }
}

#if DEBUG
@MainActor
@Observable
private final class OfflineLibraryFixture: OfflineLibrary {
    private(set) var savedVideos: [OfflineVideo] = []
    private(set) var jobs: [OfflineJob] = []
    let errorMessage: String? = nil
    let showProgress: Bool

    init(showProgress: Bool) { self.showProgress = showProgress }

    func enqueue(_ video: VideoSummary, quality: OfflineQuality) {
        guard !savedVideos.contains(where: { $0.id == video.id }) else { return }
        if showProgress {
            jobs = [OfflineJob(video: video, quality: quality, state: .downloading(percent: 45))]
        } else {
            savedVideos.append(OfflineVideo(video: video, quality: quality, byteCount: 1_024))
        }
    }

    func enqueueMusic(_ track: MusicTrack, automatic: Bool) {
        enqueue(track.videoSummary, quality: .audioOnly)
        if let i = savedVideos.firstIndex(where: { $0.id == track.id }) { savedVideos[i].musicTrack = track }
        if let i = jobs.firstIndex(where: { $0.id == track.id }) { jobs[i].musicTrack = track }
    }

    func replace(_ video: VideoSummary, quality: OfflineQuality) {
        guard let index = savedVideos.firstIndex(where: { $0.id == video.id }),
              savedVideos[index].quality.isAudioOnly != quality.isAudioOnly else { return }
        savedVideos[index] = OfflineVideo(video: video, quality: quality, byteCount: 1_024)
    }

    func cancel(videoID: String) { jobs.removeAll { $0.id == videoID } }

    func remove(videoID: String) { savedVideos.removeAll { $0.id == videoID } }
}
#endif

#if DEBUG
private actor TVReceiverFixture {
    private var status = RemoteTVStatus(deviceName: "Test TiTube TV")
    private var interruptPlaylist: Bool

    init(interruptPlaylist: Bool) { self.interruptPlaylist = interruptPlaylist }

    func respond(_ request: URLRequest) throws -> (Data, URLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        let data: Data
        if url.path == "/info" {
            data = Data(#"{"name":"Test TiTube TV"}"#.utf8)
        } else {
            status.queue = status.queue ?? []
            if url.path == "/queue" || url.path == "/play" {
                let item = try JSONDecoder().decode(RemoteQueueItem.self, from: request.httpBody ?? Data())
                if url.path == "/queue" && status.isActive {
                    status.queue?.append(item)
                    status.enqueued = true
                    if interruptPlaylist && item.title == "Track 2" {
                        interruptPlaylist = false
                        throw URLError(.networkConnectionLost)
                    }
                } else {
                    status.title = item.title
                    status.videoID = item.videoID
                    status.position = 42
                    status.duration = 180
                    status.isPlaying = true
                    status.state = "playing"
                    status.enqueued = false
                }
            }
            if url.path == "/stop" {
                status.state = "idle"
                status.isPlaying = false
                status.videoID = nil
                status.title = ""
            } else if url.path == "/next", let item = status.queue?.first {
                status.queue?.removeFirst()
                status.state = "playing"
                status.isPlaying = true
                status.videoID = item.videoID
                status.title = item.title
            }
            data = try JSONEncoder().encode(status)
        }
        return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
#endif
