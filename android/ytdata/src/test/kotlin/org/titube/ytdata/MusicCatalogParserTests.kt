package org.titube.ytdata

import org.junit.Assert.assertEquals
import org.junit.Test

class MusicCatalogParserTests {
    @Test
    fun relatedLinksRequireMatchingShelfAndType() {
        val root = requireNotNull(JsonNode.parse("""
    [{"musicCarouselShelfRenderer":{
      "header":{"musicCarouselShelfBasicHeaderRenderer":{"title":{"runs":[{"text":"Other versions"}]}}},
      "contents":[{"musicTwoRowItemRenderer":{"title":{"runs":[{"text":"Deluxe"}]},
                   "navigationEndpoint":{"browseEndpoint":{"browseId":"MPREb_deluxe"}}}}]}},
     {"musicCarouselShelfRenderer":{
      "header":{"musicCarouselShelfBasicHeaderRenderer":{"title":{"runs":[{"text":"Similar artists"}]}}},
      "contents":[{"musicTwoRowItemRenderer":{"title":{"runs":[{"text":"Second artist"}]},
                   "navigationEndpoint":{"browseEndpoint":{"browseId":"UCsecond"}}}}]}}]
    """))
        assertEquals("MPREb_deluxe", MusicCatalogParser.parseAlbum(root, "MPREb_base").otherVersions.single().id)
        assertEquals("UCsecond", MusicCatalogParser.parseArtist(root, "UCfirst").similarArtists.single().id)
        assertEquals(0, MusicCatalogParser.parseArtist(root, "UCsecond").similarArtists.size)
    }

    @Test
    fun albumUsesLinkedBylineInsteadOfReleaseTypeAndYear() {
        val root = requireNotNull(JsonNode.parse("""{
          "header": {"musicResponsiveHeaderRenderer": {
            "title": {"runs": [{"text":"Studio record"}]},
            "subtitle": {"runs": [{"text":"Album"},{"text":" • "},{"text":"2013"}]},
            "straplineTextOne": {"runs": [{"text":"Studio artist","navigationEndpoint":{"browseEndpoint":{"browseId":"UCtestArtist"}}}]}
          }}
        }"""))
        val album = MusicCatalogParser.parseAlbum(root, "MPREb_test")
        assertEquals("Studio artist", album.artist)
        assertEquals("UCtestArtist", album.artistId)
        assertEquals("2013", album.year)
    }

    @Test
    fun albumsDoNotBecomePlaylists() {
        val root = requireNotNull(JsonNode.parse("""
            [{"musicTwoRowItemRenderer":{"title":{"runs":[{"text":"Record"}]},
              "navigationEndpoint":{"browseEndpoint":{"browseId":"MPREb_test"}}}},
             {"musicTwoRowItemRenderer":{"title":{"runs":[{"text":"Mix"}]},
              "navigationEndpoint":{"browseEndpoint":{"browseId":"VLPL12345"}}}}]
        """))
        val feed = MusicCatalogParser.parseHomeFeed(root)
        assertEquals("MPREb_test", feed.featuredAlbums.single().id)
        assertEquals("VLPL12345", feed.featuredPlaylists.single().id)
    }
}
