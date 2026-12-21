package org.titube.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CoreDomainTests {

    @Test
    fun youTubeIdValidation() {
        assertTrue(YouTubeID.isValidVideo("dQw4w9WgXcQ"))
        assertTrue(YouTubeID.isValidVideo("M7lc1UVf-VE"))
        assertFalse(YouTubeID.isValidVideo("short"))
        assertFalse(YouTubeID.isValidVideo("dQw4w9WgXc!"))

        assertTrue(YouTubeID.isValidChannel("UC0000000000000000000011"))
        assertFalse(YouTubeID.isValidChannel("XX0000000000000000000011"))
        assertFalse(YouTubeID.isValidChannel("UCshort"))
    }

    @Test
    fun sharedVideoLinkParsing() {
        assertEquals(
            SharedVideoLink("dQw4w9WgXcQ", 90.0),
            SharedVideoLink.parseUrl("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=1m30s"),
        )
        assertEquals(
            SharedVideoLink("M7lc1UVf-VE", 42.0),
            SharedVideoLink.parseUrl("https://youtu.be/M7lc1UVf-VE?t=42"),
        )
        assertEquals(
            SharedVideoLink("9bZkp7q19f0", 3665.0),
            SharedVideoLink.parseUrl("https://m.youtube.com/shorts/9bZkp7q19f0#t=1h1m5s"),
        )
        assertEquals(
            SharedVideoLink("dQw4w9WgXcQ", null),
            SharedVideoLink.parseUrl("titube://watch?v=dQw4w9WgXcQ"),
        )
        assertEquals(
            SharedVideoLink("dQw4w9WgXcQ", 15.0),
            SharedVideoLink.parseSharedText("Check this video https://youtu.be/dQw4w9WgXcQ?t=15!"),
        )
        assertNull(SharedVideoLink.parseUrl("https://example.com/watch?v=dQw4w9WgXcQ"))
        assertTrue(SharedVideoLink.allowsBrowsing("https://m.youtube.com/feed/subscriptions"))
        assertTrue(SharedVideoLink.allowsBrowsing("https://accounts.google.com/ServiceLogin"))
        assertFalse(SharedVideoLink.allowsBrowsing("http://youtube.com/"))
    }

    @Test
    fun quickAudioTracksResolvesOriginalAndFrench() {
        val tracks = listOf(
            AudioTrackOption("yt:en.4", "English (Original)", languageCode = "en", isOriginal = true),
            AudioTrackOption("yt:fr.2", "Français (audiodescription)", languageCode = "fr"),
            AudioTrackOption("yt:fr", "Français", languageCode = "fr"),
            AudioTrackOption("yt:es", "Español", languageCode = "es"),
        )
        val quick = QuickAudioTracks.resolve(tracks)
        assertNotNull(quick)
        assertEquals("yt:en.4", quick!!.original.id)
        assertEquals("yt:fr", quick.french.id)

        // When the original itself is French, no OG/FR toggle is needed.
        val frenchOrig = listOf(
            AudioTrackOption("yt:fr.4", "Français (Original)", languageCode = "fr", isOriginal = true),
            AudioTrackOption("yt:en", "English", languageCode = "en"),
        )
        assertNull(QuickAudioTracks.resolve(frenchOrig))
    }

    @Test
    fun videoTabsLifecycleAndTiers() {
        var clock = 1000L
        var savedSnapshot: VideoTabsSnapshot? = null
        val store = object : VideoTabStore {
            override fun loadVideoTabs(): VideoTabsSnapshot = VideoTabsSnapshot()
            override fun saveVideoTabs(snapshot: VideoTabsSnapshot) {
                savedSnapshot = snapshot
            }
        }
        val tabs = VideoTabs(store = store, now = { clock++ })
        val v1 = VideoSummary("aaaaaaaaaaa", title = "One")
        val v2 = VideoSummary("bbbbbbbbbbb", title = "Two")
        val v3 = VideoSummary("ccccccccccc", title = "Three")
        val v4 = VideoSummary("ddddddddddd", title = "Four")

        tabs.open(v1)
        tabs.openInBackground(v2)
        tabs.openInBackground(v3)
        tabs.open(v4) // inserts right after active (v1) -> [v1, v4, v2, v3], active = v4

        assertEquals(listOf("aaaaaaaaaaa", "ddddddddddd", "bbbbbbbbbbb", "ccccccccccc"), tabs.currentState.tabs.map { it.id })
        assertEquals("ddddddddddd", tabs.currentState.activeId)
        assertEquals(VideoTabTier.ACTIVE, tabs.currentState.tierOf("ddddddddddd"))
        assertEquals(listOf("bbbbbbbbbbb", "aaaaaaaaaaa"), tabs.currentState.warmIds(limit = 2))
        assertEquals(VideoTabTier.COLD, tabs.currentState.tierOf("ccccccccccc"))

        // Closing active tab selects right neighbor (v2).
        val next = tabs.close("ddddddddddd")
        assertEquals("bbbbbbbbbbb", next?.id)
        assertEquals(3, savedSnapshot?.tabs?.size)
    }

    @Test
    fun remoteTVAddressParsingAndLanValidation() {
        val parsed = RemoteTVDevice.parseManualAddress("192.168.1.50")
        assertNotNull(parsed)
        assertEquals("192.168.1.50", parsed!!.host)
        assertEquals(8765, parsed.port)
        assertTrue(RemoteTVDevice.isAllowedLanHost("192.168.1.50"))
        assertTrue(RemoteTVDevice.isAllowedLanHost("titube-tv.local"))
        assertTrue(RemoteTVDevice.isAllowedLanHost("10.0.0.5"))
        assertFalse(RemoteTVDevice.isAllowedLanHost("8.8.8.8"))
        assertFalse(RemoteTVDevice.isAllowedLanHost("example.com"))
    }

    @Test
    fun durationFormattingAndTimestampParsing() {
        assertEquals("3:05", PlaybackDurationFormat.compact(185.0))
        assertEquals("1:02:03", PlaybackDurationFormat.compact(3723.0))
        assertEquals("03:05", PlaybackDurationFormat.clock(185.0))
        assertEquals("-01:00", PlaybackDurationFormat.remaining(60.0, 120.0))
        assertEquals(125.0, PlaybackDurationFormat.parseTimestamp("2:05"))
        assertEquals(3661.0, PlaybackDurationFormat.parseTimestamp("1:01:01"))
        assertNull(PlaybackDurationFormat.parseTimestamp("2:75"))
    }
}
