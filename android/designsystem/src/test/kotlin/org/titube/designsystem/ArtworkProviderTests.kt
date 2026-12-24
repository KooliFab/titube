package org.titube.designsystem

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ArtworkProviderTests {
    @Test
    fun onlyArtworkHostsAreServed() {
        listOf(
            "https://i.ytimg.com/vi/TiMusic0001/hqdefault.jpg",
            "https://lh3.googleusercontent.com/abc=w544-h544-l90-rj",
            "https://yt3.ggpht.com/abc",
        ).forEach { assertTrue(it, ArtworkProvider.isArtwork(it)) }
        listOf(
            "http://i.ytimg.com/vi/a.jpg",
            "https://ytimg.com.example.org/a.jpg",
            "https://notytimg.com/a.jpg",
            "https://i.ytimg.com@example.org/a.jpg",
            "https://user@i.ytimg.com/a.jpg",
            "https://i.ytimg.com:8443/a.jpg",
            "https://192.0.2.1/a.jpg",
            "file:///data/data/a.jpg",
            "not a url",
            "",
        ).forEach { assertFalse(it, ArtworkProvider.isArtwork(it)) }
    }
}
