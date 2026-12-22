import Core
import Foundation
import Testing
@testable import YTData

@Test func musicCatalogParsesHomeFeedMoodsQuickPicksPlaylistsAndArtists() async throws {
    let fixture = """
    {
      "contents": {
        "singleColumnBrowseResultsRenderer": {
          "tabs": [{
            "tabRenderer": {
              "content": {
                "sectionListRenderer": {
                  "header": {
                    "chipCloudRenderer": {
                      "chips": [
                        {
                          "chipCloudChipRenderer": {
                            "text": { "runs": [{ "text": "Focus" }] },
                            "navigationEndpoint": { "browseEndpoint": { "params": "mood_focus" } }
                          }
                        }
                      ]
                    }
                  },
                  "contents": [
                    {
                      "musicCarouselShelfRenderer": {
                        "contents": [
                          {
                            "musicResponsiveListItemRenderer": {
                              "playlistItemData": { "videoId": "M7lc1UVf-VE" },
                              "thumbnail": {
                                "musicThumbnailRenderer": {
                                  "thumbnail": { "thumbnails": [{ "url": "https://lh3.googleusercontent.com/art=w120-h120", "width": 120 }] }
                                }
                              },
                              "flexColumns": [
                                { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Midnight City" }] } } },
                                {
                                  "musicResponsiveListItemFlexColumnRenderer": {
                                    "text": {
                                      "runs": [
                                        { "text": "M83", "navigationEndpoint": { "browseEndpoint": { "browseId": "UC0000000000000000000001", "browseEndpointContextSupportedConfigs": { "browseEndpointContextMusicConfig": { "pageType": "MUSIC_PAGE_TYPE_ARTIST" } } } } },
                                        { "text": " • " },
                                        { "text": "Hurry Up", "navigationEndpoint": { "browseEndpoint": { "browseId": "MPREb_12345" } } },
                                        { "text": " • " },
                                        { "text": "4:03" }
                                      ]
                                    }
                                  }
                                }
                              ]
                            }
                          },
                          {
                            "musicTwoRowItemRenderer": {
                              "title": { "runs": [{ "text": "Studio Album" }] },
                              "navigationEndpoint": { "browseEndpoint": { "browseId": "MPREb_test",
                                "browseEndpointContextSupportedConfigs": { "browseEndpointContextMusicConfig": { "pageType": "MUSIC_PAGE_TYPE_ALBUM" } }
                              } }
                            }
                          },
                          {
                            "musicTwoRowItemRenderer": {
                              "title": { "runs": [{ "text": "Deep Focus Mix" }] },
                              "subtitle": { "runs": [{ "text": "Playlist • TiTube" }] },
                              "navigationEndpoint": {
                                "browseEndpoint": {
                                  "browseId": "VLPL12345",
                                  "browseEndpointContextSupportedConfigs": { "browseEndpointContextMusicConfig": { "pageType": "MUSIC_PAGE_TYPE_PLAYLIST" } }
                                }
                              }
                            }
                          },
                          {
                            "musicTwoRowItemRenderer": {
                              "title": { "runs": [{ "text": "Daft Punk" }] },
                              "subtitle": { "runs": [{ "text": "Artist" }] },
                              "navigationEndpoint": {
                                "browseEndpoint": {
                                  "browseId": "UC0000000000000000000099",
                                  "browseEndpointContextSupportedConfigs": { "browseEndpointContextMusicConfig": { "pageType": "MUSIC_PAGE_TYPE_ARTIST" } }
                                }
                              }
                            }
                          }
                        ]
                      }
                    }
                  ]
                }
              }
            }
          }]
        }
      }
    }
    """

    let catalog = YouTubeMusicCatalog { request in
        #expect(request.url?.host == "music.youtube.com")
        #expect(request.value(forHTTPHeaderField: "X-YouTube-Client-Name") == "67")
        let response = try #require(HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil))
        return (Data(fixture.utf8), response)
    }

    let feed = try await catalog.homeFeed(mood: nil)
    #expect(feed.moods.contains { $0.title == "Focus" && $0.params == "mood_focus" })
    #expect(feed.quickPicks.count == 1)
    let track = try #require(feed.quickPicks.first)
    #expect(track.id == "M7lc1UVf-VE")
    #expect(track.title == "Midnight City")
    #expect(track.artist == "M83")
    #expect(track.album == "Hurry Up")
    #expect(track.duration == 243)
    #expect(track.artworkURL?.absoluteString.contains("w544-h544") == true)
    #expect(feed.featuredAlbums.first?.id == "MPREb_test")
    #expect(feed.featuredPlaylists.count == 1)
    #expect(feed.featuredPlaylists.first?.id == "VLPL12345")
    #expect(feed.featuredArtists.first?.name == "Daft Punk")
}

@Test func musicCatalogParsesRadioQueueAndLyricsAcrossNextAndBrowse() async throws {
    let nextFixture = """
    {
      "contents": {
        "singleColumnMusicWatchNextResultsRenderer": {
          "tabbedRenderer": {
            "watchNextTabbedResultsRenderer": {
              "tabs": [
                {
                  "tabRenderer": {
                    "content": {
                      "musicQueueRenderer": {
                        "content": {
                          "playlistPanelRenderer": {
                            "contents": [
                              {
                                "playlistPanelVideoRenderer": {
                                  "videoId": "M7lc1UVf-VE",
                                  "title": { "runs": [{ "text": "Current Track" }] },
                                  "shortBylineText": { "runs": [{ "text": "Artist A" }] },
                                  "lengthText": { "runs": [{ "text": "3:15" }] }
                                }
                              },
                              {
                                "playlistPanelVideoRenderer": {
                                  "videoId": "dQw4w9WgXcQ",
                                  "title": { "runs": [{ "text": "Up Next Track" }] },
                                  "shortBylineText": { "runs": [{ "text": "Artist B" }] },
                                  "lengthText": { "runs": [{ "text": "3:32" }] }
                                }
                              }
                            ]
                          }
                        }
                      }
                    }
                  }
                },
                {
                  "tabRenderer": {
                    "endpoint": { "browseEndpoint": { "browseId": "MPLYt_12345" } }
                  }
                }
              ]
            }
          }
        }
      }
    }
    """

    let lyricsFixture = """
    {
      "contents": {
        "sectionListRenderer": {
          "contents": [{
            "musicDescriptionShelfRenderer": {
              "description": { "runs": [{ "text": "Line 1\\nLine 2" }] },
              "footer": { "runs": [{ "text": "Source: LyricFind" }] }
            }
          }]
        }
      }
    }
    """

    let catalog = YouTubeMusicCatalog { request in
        let isBrowse = request.url?.path.contains("/browse") == true
        let json = isBrowse ? lyricsFixture : nextFixture
        let response = try #require(HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil))
        return (Data(json.utf8), response)
    }

    let radio = try await catalog.radioQueue(for: "M7lc1UVf-VE")
    #expect(radio.count == 1)
    #expect(radio.first?.id == "dQw4w9WgXcQ")
    #expect(radio.first?.duration == 212)

    let lyrics = try await catalog.lyrics(for: "M7lc1UVf-VE")
    #expect(lyrics?.text == "Line 1\nLine 2")
    #expect(lyrics?.source == "Source: LyricFind")
}

@Test func musicCatalogFiltersPodcastsHydratesDefaultQuickPicksAndInheritsArtistFromCardShelf() async throws {
    let homeOnlyPlaylistsFixture = """
    {
      "contents": {
        "singleColumnBrowseResultsRenderer": {
          "tabs": [{
            "tabRenderer": {
              "content": {
                "sectionListRenderer": {
                  "header": {
                    "chipCloudRenderer": {
                      "chips": [
                        { "chipCloudChipRenderer": { "text": { "runs": [{ "text": "Podcasts" }] }, "navigationEndpoint": { "browseEndpoint": { "params": "mood_pod" } } } },
                        { "chipCloudChipRenderer": { "text": { "runs": [{ "text": "Energize" }] }, "navigationEndpoint": { "browseEndpoint": { "params": "mood_energy" } } } }
                      ]
                    }
                  },
                  "contents": [{
                    "musicCarouselShelfRenderer": {
                      "contents": [{
                        "musicTwoRowItemRenderer": {
                          "title": { "runs": [{ "text": "Cozy Mix" }] },
                          "subtitle": { "runs": [{ "text": "Playlist • YouTube Music" }] },
                          "navigationEndpoint": { "browseEndpoint": { "browseId": "VLPL999" } }
                        }
                      }]
                    }
                  }]
                }
              }
            }
          }]
        }
      }
    }
    """

    let exploreFixture = """
    {
      "contents": {
        "singleColumnBrowseResultsRenderer": {
          "tabs": [{
            "tabRenderer": {
              "content": {
                "sectionListRenderer": {
                  "contents": [{
                    "musicCarouselShelfRenderer": {
                      "contents": [{
                        "musicResponsiveListItemRenderer": {
                          "playlistItemData": { "videoId": "M7lc1UVf-VE" },
                          "thumbnail": { "musicThumbnailRenderer": { "thumbnail": { "thumbnails": [{ "url": "https://i.ytimg.com/vi/M7lc1UVf-VE/sddefault.jpg?sqp=-oaymwEW", "width": 120 }] } } },
                          "flexColumns": [
                            { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Instant Crush" }] } } },
                            { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Daft Punk • 5:37" }] } } }
                          ]
                        }
                      }]
                    }
                  }]
                }
              }
            }
          }]
        }
      }
    }
    """

    let searchFixture = """
    {
      "contents": {
        "tabbedSearchResultsRenderer": {
          "tabs": [{
            "tabRenderer": {
              "content": {
                "sectionListRenderer": {
                  "contents": [{
                    "musicCardShelfRenderer": {
                      "title": { "runs": [{ "text": "Daft Punk" }] },
                      "subtitle": { "runs": [{ "text": "Artist • 66M monthly listeners" }] },
                      "onTap": {
                        "browseEndpoint": {
                          "browseId": "UC_kRDKYrUlrbtrSiyu5Tflg",
                          "browseEndpointContextSupportedConfigs": {
                            "browseEndpointContextMusicConfig": { "pageType": "MUSIC_PAGE_TYPE_ARTIST" }
                          }
                        }
                      },
                      "contents": [{
                        "musicResponsiveListItemRenderer": {
                          "playlistItemData": { "videoId": "mqgEYRtWMJU" },
                          "flexColumns": [
                            { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "The Son of Flynn" }] } } },
                            { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Song • 1:36" }] } } }
                          ]
                        }
                      }]
                    }
                  }]
                }
              }
            }
          }]
        }
      }
    }
    """

    let catalog = YouTubeMusicCatalog { request in
        let body = request.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let json: String
        if request.url?.path.contains("/search") == true {
            json = searchFixture
        } else if body.contains("FEmusic_explore") {
            json = exploreFixture
        } else {
            json = homeOnlyPlaylistsFixture
        }
        let response = try #require(HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil))
        return (Data(json.utf8), response)
    }

    let feed = try await catalog.homeFeed(mood: nil)
    #expect(!feed.moods.contains { $0.title.lowercased() == "podcasts" })
    #expect(feed.moods.contains { $0.title == "Energize" })
    #expect(feed.quickPicks.count == 1)
    #expect(feed.quickPicks.first?.artist == "Daft Punk")
    #expect(feed.quickPicks.first?.artworkURL?.absoluteString == "https://i.ytimg.com/vi/M7lc1UVf-VE/sddefault.jpg")

    let page = try await catalog.search("Daft Punk", filter: .all)
    let songs = page.items.compactMap { item -> MusicTrack? in
        if case let .track(track) = item { return track }
        return nil
    }
    #expect(songs.first?.title == "The Son of Flynn")
    #expect(songs.first?.artist == "Daft Punk")
    #expect(songs.first?.artistID == "UC_kRDKYrUlrbtrSiyu5Tflg")
}

@Test func albumUsesLinkedBylineInsteadOfReleaseTypeAndYear() throws {
    let fixture = """
        {
          "header": {"musicResponsiveHeaderRenderer": {
            "title": {"runs": [{"text":"Studio record"}]},
            "subtitle": {"runs": [{"text":"Album"},{"text":" • "},{"text":"2013"}]},
            "straplineTextOne": {"runs": [{"text":"Studio artist","navigationEndpoint":{"browseEndpoint":{"browseId":"UCtestArtist"}}}]}
          }}
        }
        """
    let album = MusicCatalogParser.parseAlbum(JSONNode(try JSONSerialization.jsonObject(with: Data(fixture.utf8))), id: "MPREb_test")
    #expect(album.artist == "Studio artist")
    #expect(album.artistID == "UCtestArtist")
    #expect(album.year == "2013")
}

@Test func relatedLinksRequireMatchingShelfAndType() throws {
    let fixture = """
    [{"musicCarouselShelfRenderer":{
      "header":{"musicCarouselShelfBasicHeaderRenderer":{"title":{"runs":[{"text":"Other versions"}]}}},
      "contents":[{"musicTwoRowItemRenderer":{"title":{"runs":[{"text":"Deluxe"}]},
                   "navigationEndpoint":{"browseEndpoint":{"browseId":"MPREb_deluxe"}}}}]}},
     {"musicCarouselShelfRenderer":{
      "header":{"musicCarouselShelfBasicHeaderRenderer":{"title":{"runs":[{"text":"Similar artists"}]}}},
      "contents":[{"musicTwoRowItemRenderer":{"title":{"runs":[{"text":"Second artist"}]},
                   "navigationEndpoint":{"browseEndpoint":{"browseId":"UCsecond"}}}}]}}]
    """
    let root = JSONNode(try JSONSerialization.jsonObject(with: Data(fixture.utf8)))
    #expect(MusicCatalogParser.parseAlbum(root, id: "MPREb_base").otherVersions?.first?.id == "MPREb_deluxe")
    #expect(MusicCatalogParser.parseArtist(root, id: "UCfirst").similarArtists?.first?.id == "UCsecond")
    #expect(MusicCatalogParser.parseArtist(root, id: "UCsecond").similarArtists?.isEmpty == true)
}
