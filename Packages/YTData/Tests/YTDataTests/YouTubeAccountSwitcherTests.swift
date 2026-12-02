import Foundation
import Testing
@testable import YTData

struct YouTubeAccountSwitcherTests {
    @Test func parsesFourChannelsUnderSingleGoogleAccountOnMobileOrigin() throws {
        let json = """
        {
          "actions": [
            {
              "getMultiPageMenuAction": {
                "menu": {
                  "multiPageMenuRenderer": {
                    "sections": [
                      {
                        "accountSectionListRenderer": {
                          "contents": [
                            {
                              "accountItemSectionRenderer": {
                                "header": {
                                  "googleAccountHeaderRenderer": {
                                    "name": { "simpleText": "Alex" },
                                    "email": { "simpleText": "alex@example.com" }
                                  }
                                },
                                "contents": [
                                  {
                                    "accountItem": {
                                      "accountName": { "simpleText": "Primary Channel" },
                                      "channelHandle": { "simpleText": "@primary" },
                                      "accountByline": { "simpleText": "12 subscribers" },
                                      "accountPhoto": {
                                        "thumbnails": [
                                          { "url": "https://yt3.ggpht.com/p48.jpg", "width": 48, "height": 48 },
                                          { "url": "https://yt3.ggpht.com/p176.jpg", "width": 176, "height": 176 }
                                        ]
                                      },
                                      "isSelected": true,
                                      "isDisabled": false,
                                      "serviceEndpoint": {
                                        "selectActiveIdentityEndpoint": {
                                          "supportedTokens": [
                                            { "accountStateToken": { "obfuscatedGaiaId": "100000000000000000001" } },
                                            { "datasyncIdToken": { "datasyncIdToken": "100000000000000000001||" } },
                                            {
                                              "accountSigninToken": {
                                                "signinUrl": "/signin?action_handle_signin=true&app=desktop&authuser=0&next=%2Fwatch%3Fv%3Dabc&pageid=none"
                                              }
                                            }
                                          ]
                                        }
                                      }
                                    }
                                  },
                                  {
                                    "accountItem": {
                                      "accountName": { "simpleText": "Tech Channel" },
                                      "channelHandle": { "simpleText": "@tech" },
                                      "accountByline": { "simpleText": "240 subscribers" },
                                      "accountPhoto": {
                                        "thumbnails": [
                                          { "url": "//yt3.ggpht.com/tech.jpg", "width": 88, "height": 88 }
                                        ]
                                      },
                                      "isSelected": false,
                                      "isDisabled": false,
                                      "serviceEndpoint": {
                                        "selectActiveIdentityEndpoint": {
                                          "supportedTokens": [
                                            { "pageIdToken": { "pageId": "111111111111111111112" } },
                                            { "datasyncIdToken": { "datasyncIdToken": "111111111111111111112||100000000000000000001" } },
                                            {
                                              "accountSigninToken": {
                                                "signinUrl": "https://www.youtube.com/signin?action_handle_signin=true&app=desktop&authuser=0&pageid=111111111111111111112&next=%2Fresults"
                                              }
                                            }
                                          ]
                                        }
                                      }
                                    }
                                  },
                                  {
                                    "accountItem": {
                                      "accountName": { "simpleText": "Music Channel" },
                                      "channelHandle": { "simpleText": "@music" },
                                      "isSelected": false,
                                      "isDisabled": false,
                                      "serviceEndpoint": {
                                        "selectActiveIdentityEndpoint": {
                                          "supportedTokens": [
                                            { "datasyncIdToken": { "datasyncIdToken": "111111111111111111113||100000000000000000001" } }
                                          ]
                                        }
                                      }
                                    }
                                  },
                                  {
                                    "accountItem": {
                                      "accountName": { "runs": [{ "text": "Cooking Channel" }] },
                                      "isSelected": false,
                                      "isDisabled": false,
                                      "serviceEndpoint": {
                                        "selectActiveIdentityEndpoint": {
                                          "supportedTokens": [
                                            { "pageIdToken": { "pageId": "111111111111111111114" } }
                                          ]
                                        }
                                      }
                                    }
                                  },
                                  {
                                    "accountItem": {
                                      "accountName": { "simpleText": "Disabled Channel" },
                                      "isSelected": false,
                                      "isDisabled": true,
                                      "serviceEndpoint": {
                                        "selectActiveIdentityEndpoint": {
                                          "supportedTokens": [
                                            { "pageIdToken": { "pageId": "111111111111111111115" } }
                                          ]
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
                    ]
                  }
                }
              }
            }
          ]
        }
        """

        let mobileOrigin = try #require(URL(string: "https://m.youtube.com/"))
        let channels = YouTubeAccountSwitcherParser.parse(
            accountsListData: Data(json.utf8),
            origin: mobileOrigin,
            currentSessionIndex: 0
        )

        #expect(channels.count == 4)
        #expect(channels.map(\.name) == ["Primary Channel", "Tech Channel", "Music Channel", "Cooking Channel"])
        #expect(Set(channels.map(\.id)).count == 4)
        #expect(channels.allSatisfy { $0.accountEmail == "alex@example.com" })

        let primary = channels[0]
        #expect(primary.isSelected == true)
        #expect(primary.pageID == nil)
        #expect(primary.handle == "@primary")
        #expect(primary.avatarURL?.absoluteString == "https://yt3.ggpht.com/p176.jpg")
        let primaryQuery = queryMap(primary.switchURL)
        #expect(primary.switchURL.host == "m.youtube.com")
        #expect(primaryQuery["pageid"] == "none")
        #expect(primaryQuery["app"] == "m")
        #expect(primaryQuery["next"] == "https://m.youtube.com/")

        let tech = channels[1]
        #expect(tech.isSelected == false)
        #expect(tech.pageID == "111111111111111111112")
        #expect(tech.avatarURL?.absoluteString == "https://yt3.ggpht.com/tech.jpg")
        let techQuery = queryMap(tech.switchURL)
        #expect(tech.switchURL.host == "m.youtube.com")
        #expect(techQuery["pageid"] == "111111111111111111112")
        #expect(techQuery["app"] == "m")
        #expect(techQuery["next"] == "https://m.youtube.com/")

        // Channel 3 extracts pageID from datasyncIdToken ("<pageId>||<gaiaId>") and synthesizes fallback switchURL
        let music = channels[2]
        #expect(music.pageID == "111111111111111111113")
        let musicQuery = queryMap(music.switchURL)
        #expect(musicQuery["action_handle_signin"] == "true")
        #expect(musicQuery["pageid"] == "111111111111111111113")
        #expect(musicQuery["authuser"] == "0")
        #expect(musicQuery["app"] == "m")
        #expect(musicQuery["next"] == "https://m.youtube.com/")

        let cooking = channels[3]
        #expect(cooking.pageID == "111111111111111111114")
        #expect(queryMap(cooking.switchURL)["pageid"] == "111111111111111111114")
    }

    @Test func preservesDesktopOriginAndSignedURLsAndRejectsUntrustedHosts() throws {
        let json = """
        {
          "items": [
            {
              "accountItemRenderer": {
                "accountName": { "simpleText": "Signed Channel" },
                "isSelected": false,
                "serviceEndpoint": {
                  "selectActiveIdentityEndpoint": {
                    "supportedTokens": [
                      { "pageIdToken": { "pageId": "222222222222222222221" } },
                      {
                        "accountSigninToken": {
                          "signinUrl": "https://www.youtube.com/signin?action_handle_signin=true&pageid=222222222222222222221&sig=keepme&next=%2Ffeed"
                        }
                      }
                    ]
                  }
                }
              }
            },
            {
              "accountItem": {
                "accountName": { "simpleText": "Malicious Link" },
                "isSelected": false,
                "serviceEndpoint": {
                  "selectActiveIdentityEndpoint": {
                    "supportedTokens": [
                      { "pageIdToken": { "pageId": "222222222222222222222" } },
                      {
                        "accountSigninToken": {
                          "signinUrl": "https://evil.example.com/signin?pageid=123"
                        }
                      }
                    ]
                  }
                }
              }
            },
            {
              "accountItem": {
                "accountName": { "simpleText": "Insecure HTTP Link" },
                "isSelected": false,
                "serviceEndpoint": {
                  "selectActiveIdentityEndpoint": {
                    "supportedTokens": [
                      { "pageIdToken": { "pageId": "222222222222222222223" } },
                      {
                        "accountSigninToken": {
                          "signinUrl": "http://www.youtube.com/signin?pageid=123"
                        }
                      }
                    ]
                  }
                }
              }
            }
          ]
        }
        """

        let desktopOrigin = try #require(URL(string: "https://www.youtube.com/"))
        let channels = YouTubeAccountSwitcherParser.parse(
            accountsListData: Data(json.utf8),
            origin: desktopOrigin
        )

        #expect(channels.count == 1)
        #expect(channels[0].name == "Signed Channel")
        #expect(channels[0].switchURL.absoluteString == "https://www.youtube.com/signin?action_handle_signin=true&pageid=222222222222222222221&sig=keepme&next=%2Ffeed")
    }

    private func queryMap(_ url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.compactMap { item in
            item.value.map { (item.name, $0) }
        }, uniquingKeysWith: { _, latest in latest })
    }
}
