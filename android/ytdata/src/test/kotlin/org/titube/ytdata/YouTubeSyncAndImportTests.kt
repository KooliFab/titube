package org.titube.ytdata

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.titube.core.ChannelSummary
import org.titube.core.ImportedMusicPlaylist
import org.titube.core.MusicLibraryImportResult
import org.titube.core.MusicLibraryStore
import org.titube.core.MusicPlaylist
import org.titube.core.MusicTrack
import org.titube.core.YouTubeAccountPlaylist
import org.titube.core.YouTubeMusicLibraryFetching
import org.titube.core.YouTubeOAuthBackend
import org.titube.core.YouTubeOAuthSession
import org.titube.core.YouTubeSubscriptionStore
import org.titube.core.YouTubeSubscriptionsFetching

class YouTubeSyncAndImportTests {

    @Test
    fun subscriptionSyncAndMusicImportEndToEnd() = runTest {
        val fakeSubStore = object : YouTubeSubscriptionStore {
            override val youTubeChannel = MutableStateFlow<ChannelSummary?>(null)
            override val youTubeSubscriptionsUpdatedAtEpochMs = MutableStateFlow<Long?>(null)
            var savedSubs: List<ChannelSummary> = emptyList()
            override suspend fun replaceYouTubeSubscriptions(incoming: List<ChannelSummary>, channel: ChannelSummary) {
                savedSubs = incoming
                youTubeChannel.value = channel
                youTubeSubscriptionsUpdatedAtEpochMs.value = 1234L
            }
            override suspend fun clearYouTubeSubscriptions() {
                savedSubs = emptyList()
                youTubeChannel.value = null
            }
            override fun hideYouTubeSubscriptions() {
                youTubeChannel.value = null
            }
        }

        val fakeAuth = object : YouTubeOAuthBackend {
            override val isConfigured = true
            var persistedChannelId: String? = null
            override fun loadSaved() = null
            override suspend fun authorize() = object : YouTubeOAuthSession {
                override val isAuthorized = true
                override suspend fun freshAccessToken() = "token-1"
            }
            override fun save(session: YouTubeOAuthSession, channelId: String) {
                persistedChannelId = channelId
            }
            override fun removeSaved() {
                persistedChannelId = null
            }
        }

        val fakeSubsClient = object : YouTubeSubscriptionsFetching {
            override suspend fun authorizedChannel(accessToken: String) =
                ChannelSummary("UC0000000000000000000099", "Main Channel")
            override suspend fun subscriptions(accessToken: String, channelId: String) = listOf(
                ChannelSummary("UC0000000000000000000001", "Lofi Studio"),
            )
        }

        val sync = YouTubeSubscriptionSync(fakeSubStore, fakeAuth, fakeSubsClient)
        val connected = sync.connect()
        assertEquals("UC0000000000000000000099", connected?.id)
        assertTrue(sync.state.value.isSignedIn)
        assertEquals(1, fakeSubStore.savedSubs.size)

        var importedLikesCount = 0
        var importedPlaylistsCount = 0
        val fakeMusicStore = object : MusicLibraryStore {
            override val followedArtists = MutableStateFlow(emptyList<org.titube.core.MusicArtist>())
            override suspend fun setFollowed(artist: org.titube.core.MusicArtist, followed: Boolean) = Unit
            override val likedTracks: StateFlow<List<MusicTrack>> = MutableStateFlow(emptyList())
            override val musicHistory: StateFlow<List<MusicTrack>> = MutableStateFlow(emptyList())
            override val playlists: StateFlow<List<MusicPlaylist>> = MutableStateFlow(emptyList())
            override fun isTrackLiked(videoId: String) = false
            override suspend fun setLiked(liked: Boolean, track: MusicTrack) = Unit
            override suspend fun recordMusicPlay(track: MusicTrack) = Unit
            override suspend fun removeFromMusicHistory(videoIds: Set<String>) = Unit
            override suspend fun createPlaylist(title: String, initialTracks: List<MusicTrack>) =
                MusicPlaylist("1", title, tracks = initialTracks, isLocal = true)
            override suspend fun renamePlaylist(id: String, title: String) = Unit
            override suspend fun deletePlaylist(id: String) = Unit
            override suspend fun addTrack(track: MusicTrack, playlistId: String) = Unit
            override suspend fun removeTrack(videoId: String, playlistId: String) = Unit
            override suspend fun moveTrack(playlistId: String, fromIndex: Int, toIndex: Int) = Unit
            override suspend fun importMusicLibrary(
                likedTracks: List<MusicTrack>,
                playlists: List<ImportedMusicPlaylist>,
            ): MusicLibraryImportResult {
                importedLikesCount = likedTracks.size
                importedPlaylistsCount = playlists.size
                return MusicLibraryImportResult(likedAdded = likedTracks.size, playlistsCreated = playlists.size, tracksAdded = 2)
            }
        }

        val fakeMusicClient = object : YouTubeMusicLibraryFetching {
            override suspend fun playlists(accessToken: String) = listOf(YouTubeAccountPlaylist("PL1", "Road Trip", 2))
            override suspend fun tracks(accessToken: String, playlistId: String) = listOf(
                MusicTrack("M7lc1UVf-VE", "Track 1", "Artist"),
                MusicTrack("9bZkp7q19f0", "Track 2", "Artist"),
            )
            override suspend fun likedMusic(accessToken: String) = listOf(MusicTrack("dQw4w9WgXcQ", "Liked", "Artist"))
        }

        val importer = YouTubeMusicImport(sync, fakeMusicStore, fakeMusicClient)
        val importResult = importer.importAll()
        assertEquals(1, importedLikesCount)
        assertEquals(1, importedPlaylistsCount)
        assertEquals(2, importResult.tracksAdded)

        sync.disconnect()
        assertFalse(sync.state.value.isSignedIn)
        assertEquals(null, fakeAuth.persistedChannelId)
    }
}
