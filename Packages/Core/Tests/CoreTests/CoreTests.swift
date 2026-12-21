import Foundation
import Testing
import Core

@Test func catalogFixturePaginatesWithoutRepeatingResults() async throws {
    let catalog = MockCatalog(pageSize: 2)
    let first = try await catalog.search("lofi", token: nil)
    let second = try await catalog.search("lofi", token: first.nextToken)
    #expect(first.items.count == 2)
    #expect(second.items.count == 2)
    #expect(Set(first.items).isDisjoint(with: second.items))
    let detail = try await catalog.details(videoID: "M7lc1UVf-VE")
    #expect(detail.summary.title == "Lofi — Morning Coffee")
    #expect(detail.related.count == 7)
    let token = try #require(detail.comments.effectiveInitialToken)
    let comments = try await catalog.comments(token: token)
    #expect(comments.items.count == 2)
    let repliesToken = try #require(comments.items.first?.repliesToken)
    let replies = try await catalog.comments(token: repliesToken)
    #expect(replies.items.count == 1)
    #expect(replies.items.first?.isAuthorCreator == true)
}

@MainActor
@Test func minimizingDoesNotInterruptMockPlayback() {
    let player = MockPlayerController()
    player.play(VideoSummary(id: "M7lc1UVf-VE", duration: 120))
    player.seek(to: 40)
    player.presentation = .minimized
    #expect(player.isPlaying)
    #expect(player.position == 40)
    player.close()
    #expect(player.presentation == .hidden)
    #expect(player.current == nil)
}

@Test func youTubeIdentifiersValidateVideosChannelsAndDefaultThumbnails() {
    #expect(YouTubeID.isValidVideo("M7lc1UVf-VE"))
    #expect(!YouTubeID.isValidVideo("short"))
    #expect(!YouTubeID.isValidVideo("M7lc1UVf-V!"))
    #expect(YouTubeID.isValidChannel("UCSJ4gkVC6NrvII8umztf0Ow"))
    #expect(!YouTubeID.isValidChannel("AB0000000000000000000001"))
    #expect(!YouTubeID.isValidChannel("UC123"))
    #expect(YouTubeID.defaultThumbnailURL(videoID: "M7lc1UVf-VE")?.absoluteString == "https://i.ytimg.com/vi/M7lc1UVf-VE/hqdefault.jpg")
    #expect(YouTubeID.defaultThumbnailURL(videoID: "invalid") == nil)
}

@Test func durationFormattingHandlesShortAndMultiHourVideos() {
    #expect(PlaybackDurationFormat.compact(5) == "0:05")
    #expect(PlaybackDurationFormat.compact(62) == "1:02")
    #expect(PlaybackDurationFormat.compact(3671) == "1:01:11")
    #expect(PlaybackDurationFormat.compact(-1) == nil)
    #expect(PlaybackDurationFormat.compact(.infinity) == nil)
    #expect(PlaybackDurationFormat.compact(nil) == nil)

    #expect(PlaybackDurationFormat.clock(0) == "00:00")
    #expect(PlaybackDurationFormat.clock(-5) == "00:00")
    #expect(PlaybackDurationFormat.clock(.nan) == "00:00")
    #expect(PlaybackDurationFormat.clock(62) == "01:02")
    #expect(PlaybackDurationFormat.clock(3671) == "1:01:11")
    #expect(PlaybackDurationFormat.remaining(position: 30, duration: 120) == "-01:30")
    #expect(PlaybackDurationFormat.parseTimestamp("2:15") == 135)
    #expect(PlaybackDurationFormat.parseTimestamp("1:02:05") == 3725)
    #expect(PlaybackDurationFormat.parseTimestamp("99:99") == nil)
}

@MainActor
@Test func playbackSettingsUsesDefaultsWhenNotPersisted() {
    let settings = PlaybackSettings(defaults: nil)
    #expect(settings.maxHeight == 720)
    #expect(!settings.allowRemote)
    #expect(!settings.forceWeb)
    #expect(settings.sponsorBlockEnabled)
    #expect(settings.sponsorBlockCategories == Set(SponsorBlockCategory.allCases))
    #expect(settings.showSponsorSkipToast)
    #expect(settings.subtitlesEnabled)
    #expect(settings.appearanceMode == .system)
    #expect(!settings.pureBlackDarkMode)
    #expect(settings.homeLayout == .cards)
    #expect(settings.seekInterval == .ten)
    #expect(settings.autoPiP)
    #expect(settings.syncYouTubeWatchHistory)

    settings.recordSearch("lofi")
    settings.recordSearch("jazz")
    settings.recordSearch("Lofi")
    #expect(settings.recentSearches == ["Lofi", "jazz"])
    settings.removeSearch("jazz")
    #expect(settings.recentSearches == ["Lofi"])
    for index in 1...30 {
        settings.recordSearch("query-\(index)")
    }
    #expect(settings.recentSearches.count == 25)
    #expect(settings.recentSearches.first == "query-30")
    settings.clearRecentSearches()
    #expect(settings.recentSearches.isEmpty)
}

@MainActor
@Test func viewportStateAndSegregatedVolumeControlsRemainIsolatedPerScene() {
    let sceneA = PlayerViewportState()
    let sceneB = PlayerViewportState()
    let ownerA = UUID()
    let ownerB = UUID()
    var toggledA = 0
    var toggledB = 0
    sceneA.bind(owner: ownerA, onToggleFullscreen: { toggledA += 1 }, onTogglePiP: {}, onEscape: {})
    sceneB.bind(owner: ownerB, onToggleFullscreen: { toggledB += 1 }, onTogglePiP: {}, onEscape: {})
    sceneA.toggleFullscreen()
    #expect(toggledA == 1 && toggledB == 0)

    // Unbinding a non-owning token must not clear the active owner's handlers.
    let staleOwner = UUID()
    sceneA.unbind(owner: staleOwner)
    sceneA.toggleFullscreen()
    #expect(toggledA == 2)

    sceneA.unbind(owner: ownerA)
    sceneA.toggleFullscreen()
    #expect(toggledA == 2)

    let volume: any AudioVolumeControlling = MockPlayerController()
    volume.toggleMute()
    #expect(volume.isMuted)
    volume.setVolume(0.4)
    #expect(!volume.isMuted && abs(volume.volume - 0.4) < 0.001)

    #expect(PlaybackSpeed.normal.label == "1×")
    #expect(PlaybackSpeed.oneAndHalf.label == "1.5×")
    #expect(PlaybackSpeed.double.label == "2×")
}

@Test func quickAudioTracksResolvesOriginalAndFrenchAndHidesWhenUnavailable() {
    // Empty or single track -> nothing displayed
    #expect(QuickAudioTracks.resolve(from: []) == nil)
    #expect(QuickAudioTracks.resolve(from: [AudioTrackOption(id: "en", title: "English", languageCode: "en", isOriginal: true)]) == nil)

    // Standard original + French pair (even if French is listed first)
    let fr = AudioTrackOption(id: "yt:fr.3", title: "Français", languageCode: "fr")
    let enOriginal = AudioTrackOption(id: "yt:en.4", title: "Anglais (version originale)", languageCode: "en", isOriginal: true)
    let es = AudioTrackOption(id: "yt:es.3", title: "Espagnol", languageCode: "es")
    let pair = QuickAudioTracks.resolve(from: [fr, enOriginal, es], selectedID: fr.id)
    #expect(pair?.original == enOriginal)
    #expect(pair?.french == fr)

    // Language alone cannot distinguish the original from a dub.
    let plainEn = AudioTrackOption(id: "en", title: "Anglais")
    let plainFr = AudioTrackOption(id: "fr", title: "Français")
    #expect(QuickAudioTracks.resolve(from: [plainEn, plainFr], selectedID: plainEn.id) == nil)
    let english = AudioTrackOption(id: "yt:en-US.4", title: "English")
    #expect(QuickAudioTracks.resolve(from: [fr, english])?.original == english)

    // Native French video with English dub -> OG is already French, hide toggle
    let frOriginal = AudioTrackOption(id: "yt:fr.4", title: "Français (original)", languageCode: "fr", isOriginal: true)
    let enDub = AudioTrackOption(id: "yt:en.3", title: "English", languageCode: "en")
    #expect(QuickAudioTracks.resolve(from: [frOriginal, enDub]) == nil)
    let automaticDub = AudioTrackOption(id: "yt:en-US.10", title: "English (US)")
    let frenchSource = AudioTrackOption(id: "yt:fr-FR.4", title: "Français (France)")
    #expect(QuickAudioTracks.resolve(from: [automaticDub, frenchSource], selectedID: automaticDub.id) == nil)
    #expect(QuickAudioTracks.resolve(from: [automaticDub, frenchSource, fr]) == nil)

    // Multiple languages without French (and non-French codes starting with "f") -> hide toggle
    let friulian = AudioTrackOption(id: "yt:fur.3", title: "Frioulan", languageCode: "fur")
    #expect(QuickAudioTracks.resolve(from: [enOriginal, es, friulian]) == nil)

    // Multiple French tracks: prefers non-descriptive and respects active selection
    let frDesc = AudioTrackOption(id: "yt:fr.2", title: "Français (audiodescription)", languageCode: "fr")
    let frCA = AudioTrackOption(id: "yt:fr-CA.3", title: "Français (Canada)", languageCode: "fr-CA")
    let preferred = QuickAudioTracks.resolve(from: [enOriginal, frDesc, frCA], selectedID: nil)
    #expect(preferred?.french == frCA)
    let selected = QuickAudioTracks.resolve(from: [enOriginal, fr, frCA], selectedID: frCA.id)
    #expect(selected?.french == frCA)
}

@MainActor
@Test func musicQueuePlaybackAndLibraryContractsWorkTogether() async throws {
    let player = MockPlayerController()
    let tracks = MockMusicCatalog.sampleTracks
    player.playMusic(tracks[0], queue: Array(tracks.prefix(3)), startExpanded: false)
    #expect(player.mode == .music)
    #expect(player.presentation == .minimized)
    #expect(player.currentTrack?.id == tracks[0].id)
    #expect(player.canPlayNext)

    player.nextTrack()
    #expect(player.currentTrack?.id == tracks[1].id)
    player.previousTrack()
    #expect(player.currentTrack?.id == tracks[0].id)

    player.enqueueNext(tracks[4])
    #expect(player.queue[1].id == tracks[4].id)

    player.setMusicVisualMode(.video)
    #expect(player.musicVisualMode == .video)
    player.setSleepTimer(.thirty)
    #expect(player.activeSleepTimer == .thirty)
    #expect(player.sleepTimerRemaining == 1800)

    let store = InMemoryMusicLibraryStore()
    let playlist = store.createPlaylist(title: "Focus", initialTracks: [tracks[0]])
    store.addTrack(tracks[1], toPlaylistID: playlist.id)
    #expect(store.playlists().first?.tracks.count == 2)
    store.toggleLike(tracks[0])
    #expect(store.isTrackLiked(videoID: tracks[0].id))
    #expect(OfflineQuality.audioOnly.isAudioOnly)
    #expect(SponsorBlockCategory.musicOfftopic.rawValue == "music_offtopic")
}
