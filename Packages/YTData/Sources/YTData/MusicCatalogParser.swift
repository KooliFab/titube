import Core
import Foundation

enum MusicCatalogParser {
    // MARK: - Home Feed

    static func parseHomeFeed(_ root: JSONNode) -> MusicHomeFeed {
        var moods: [MusicMood] = [.all]
        var seenMoodIDs = Set([MusicMood.all.id])
        var quickPicks: [MusicTrack] = []
        var seenTrackIDs = Set<String>()
        var playlists: [MusicPlaylist] = []
        var seenPlaylistIDs = Set<String>()
        var albums: [MusicAlbum] = []
        var seenAlbumIDs = Set<String>()
        var artists: [MusicArtist] = []
        var seenArtistIDs = Set<String>()

        // Parse chip cloud moods if present (skip non-music categories like Podcasts)
        let excludedMoods: Set<String> = ["podcasts", "podcast", "balados"]
        let chipNodes = collectNodes(named: "chipCloudChipRenderer", in: root)
        for (index, chip) in chipNodes.enumerated() {
            guard let title = chip["text"].text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty,
                  !excludedMoods.contains(title.lowercased()) else { continue }
            let params = chip["navigationEndpoint"]["browseEndpoint"]["params"].string
            let id = params ?? title.lowercased()
            guard seenMoodIDs.insert(id).inserted else { continue }
            let hue = Double((index * 19 + 46) % 100) / 100.0
            moods.append(MusicMood(id: id, title: title, params: params, queryHint: "\(title) music", accentHue: hue))
        }
        if moods.count <= 1 {
            moods = MusicMood.defaults
        }

        // Parse list items (Quick Picks / songs)
        for item in collectNodes(named: "musicResponsiveListItemRenderer", in: root) {
            if let track = parseResponsiveTrack(item), seenTrackIDs.insert(track.id).inserted {
                quickPicks.append(track)
            }
        }

        // Parse two-row cards (Songs, Playlists, Albums, Artists)
        for item in collectNodes(named: "musicTwoRowItemRenderer", in: root) {
            guard let parsed = parseTwoRowItem(item) else { continue }
            switch parsed {
            case let .track(track):
                if seenTrackIDs.insert(track.id).inserted {
                    quickPicks.append(track)
                }
            case let .playlist(playlist):
                if seenPlaylistIDs.insert(playlist.id).inserted {
                    playlists.append(playlist)
                }
            case let .album(album):
                if seenAlbumIDs.insert(album.id).inserted { albums.append(album) }
            case let .artist(artist):
                if seenArtistIDs.insert(artist.id).inserted {
                    artists.append(artist)
                }
            }
        }

        return MusicHomeFeed(
            moods: moods,
            quickPicks: Array(quickPicks.prefix(32)),
            featuredPlaylists: Array(playlists.prefix(16)),
            featuredAlbums: Array(albums.prefix(16)),
            featuredArtists: Array(artists.prefix(12))
        )
    }

    // MARK: - Search

    static func parseSearch(_ root: JSONNode, filter: MusicSearchFilter) -> Page<MusicSearchResult> {
        var results: [MusicSearchResult] = []
        var seen = Set<String>()

        // Top card shelf (musicCardShelfRenderer) + any nested top songs under an artist card
        for card in collectNodes(named: "musicCardShelfRenderer", in: root) {
            let cardResult = parseCardShelfResult(card)
            if let item = cardResult, seen.insert(item.id).inserted {
                results.append(item)
            }
            let fallbackArtist: (name: String, id: String)? = {
                if case let .artist(artist) = cardResult {
                    return (artist.name, artist.id)
                }
                return nil
            }()
            for nestedItem in collectNodes(named: "musicResponsiveListItemRenderer", in: card["contents"]) {
                if let parsed = parseResponsiveSearchResult(
                    nestedItem,
                    filterHint: filter,
                    fallbackArtistName: fallbackArtist?.name,
                    fallbackArtistID: fallbackArtist?.id
                ), seen.insert(parsed.id).inserted {
                    results.append(parsed)
                }
            }
        }

        for item in collectNodes(named: "musicResponsiveListItemRenderer", in: root) {
            if let parsed = parseResponsiveSearchResult(item, filterHint: filter),
               seen.insert(parsed.id).inserted {
                results.append(parsed)
            }
        }

        let continuation = collectNodes(named: "nextContinuationData", in: root)
            .compactMap { $0["continuation"].string }
            .first
            ?? collectNodes(named: "continuationCommand", in: root)
            .compactMap { $0["token"].string }
            .first

        return Page(items: results, nextToken: continuation)
    }

    // MARK: - Radio / Queue / Next

    static func parsePlaylistPanel(_ root: JSONNode, excludingVideoID: String?) -> [MusicTrack] {
        var tracks: [MusicTrack] = []
        var seen = Set<String>()
        if let excludingVideoID { seen.insert(excludingVideoID) }

        for panelItem in collectNodes(named: "playlistPanelVideoRenderer", in: root) {
            guard let videoID = panelItem["videoId"].string,
                  YouTubeID.isValidVideo(videoID),
                  seen.insert(videoID).inserted else { continue }
            let title = panelItem["title"].text ?? String(localized: "Untitled Track")
            let runs = panelItem["longBylineText"]["runs"].array
            let fallbackRuns = panelItem["shortBylineText"]["runs"].array
            let bylineRuns = runs.isEmpty ? fallbackRuns : runs
            let artistRun = bylineRuns.first
            let artist = artistRun?["text"].string ?? panelItem["shortBylineText"].text ?? ""
            let artistID = artistRun?["navigationEndpoint"]["browseEndpoint"]["browseId"].string
            let albumRun = bylineRuns.first {
                $0["navigationEndpoint"]["browseEndpoint"]["browseId"].string?.hasPrefix("MPREb_") == true
            }
            let duration = panelItem["lengthText"].text.flatMap(PlaybackDurationFormat.parseTimestamp)
            let artwork = bestThumbnail(from: panelItem["thumbnail"]["thumbnails"])
                ?? YouTubeID.defaultThumbnailURL(videoID: videoID)
            let isExplicit = hasExplicitBadge(in: panelItem)
            tracks.append(MusicTrack(
                id: videoID,
                title: title,
                artist: artist,
                artistID: artistID,
                album: albumRun?["text"].string,
                albumID: albumRun?["navigationEndpoint"]["browseEndpoint"]["browseId"].string,
                artworkURL: artwork,
                duration: duration,
                isExplicit: isExplicit
            ))
        }
        return tracks
    }

    // MARK: - Lyrics & Related Tabs

    static func parseLyricsBrowseID(_ root: JSONNode) -> String? {
        findTabBrowseID(in: root, prefix: "MPLYt")
    }

    static func parseRelatedBrowseID(_ root: JSONNode) -> String? {
        findTabBrowseID(in: root, prefix: "MPTRt")
    }

    static func parseLyrics(_ root: JSONNode) -> MusicLyrics? {
        for shelf in collectNodes(named: "musicDescriptionShelfRenderer", in: root) {
            if let text = shelf["description"].text?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                let source = shelf["footer"].text?.trimmingCharacters(in: .whitespacesAndNewlines)
                return MusicLyrics(text: text, source: source)
            }
        }
        return nil
    }

    static func parseTracks(_ root: JSONNode) -> [MusicTrack] {
        var tracks: [MusicTrack] = []
        var seen = Set<String>()
        for item in collectNodes(named: "musicResponsiveListItemRenderer", in: root) {
            if let track = parseResponsiveTrack(item), seen.insert(track.id).inserted {
                tracks.append(track)
            }
        }
        return tracks
    }

    // MARK: - Detail Views (Playlist / Album / Artist)

    static func parsePlaylist(_ root: JSONNode, id: String) -> MusicPlaylist {
        let header = extractHeader(from: root)
        let tracks = parseTracks(root)
        return MusicPlaylist(
            id: id,
            title: header.title ?? String(localized: "Playlist"),
            subtitle: header.subtitle,
            artworkURL: header.artworkURL ?? tracks.first?.artworkURL,
            tracks: tracks,
            isLocal: false
        )
    }

    // Keep related releases separate from the general recommendations on an album page.
    private static func linkedItems(_ root: JSONNode, headings: Set<String>) -> [MusicSearchResult] {
        var seen = Set<String>()
        var links: [MusicSearchResult] = []
        for shelf in collectNodes(named: "musicCarouselShelfRenderer", in: root) {
            let title = shelf["header"]["musicCarouselShelfBasicHeaderRenderer"]["title"].text
            guard let title, headings.contains(title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) else { continue }
            for node in collectNodes(named: "musicTwoRowItemRenderer", in: shelf["contents"]) {
                if let link = parseTwoRowItem(node), seen.insert(link.id).inserted { links.append(link) }
            }
        }
        return links
    }

    static func parseAlbum(_ root: JSONNode, id: String) -> MusicAlbum {
        let header = extractHeader(from: root)
        let tracks = parseTracks(root).map { track -> MusicTrack in
            var copy = track
            if copy.album == nil { copy.album = header.title }
            if copy.albumID == nil { copy.albumID = id }
            if copy.artworkURL == nil { copy.artworkURL = header.artworkURL }
            if copy.artist.isEmpty {
                copy.artist = header.artist ?? ""
                copy.artistID = header.artistID
            }
            return copy
        }
        var result = MusicAlbum(
            id: id,
            title: header.title ?? String(localized: "Album"),
            artist: header.artist ?? tracks.first?.artist ?? "",
            artistID: header.artistID ?? (header.artist == nil ? tracks.first?.artistID : nil),
            year: header.year,
            artworkURL: header.artworkURL ?? tracks.first?.artworkURL,
            tracks: tracks
        )
        result.otherVersions = linkedItems(root, headings: ["other versions", "autres versions"]).compactMap {
            if case let .album(album) = $0, album.id != id { return album }
            return nil
        }
        return result
    }

    static func parseArtist(_ root: JSONNode, id: String) -> MusicArtist {
        let header = extractHeader(from: root)
        let topTracks = parseTracks(root)
        var albums: [MusicAlbum] = []
        var seenAlbums = Set<String>()
        for item in collectNodes(named: "musicTwoRowItemRenderer", in: root) {
            if case let .album(album) = parseTwoRowItem(item), seenAlbums.insert(album.id).inserted {
                albums.append(album)
            }
        }
        var result = MusicArtist(
            id: id,
            name: header.title ?? String(localized: "Artist"),
            avatarURL: header.artworkURL,
            subtitle: header.subtitle,
            topTracks: topTracks,
            albums: albums
        )
        result.similarArtists = linkedItems(root, headings: [
            "fans might also like", "similar artists", "artistes similaires", "les fans aiment aussi"
        ]).compactMap {
            if case let .artist(artist) = $0, artist.id != id { return artist }
            return nil
        }
        return result
    }

    // MARK: - Internal Renderers

    private static func parseResponsiveTrack(
        _ node: JSONNode,
        fallbackArtistName: String? = nil,
        fallbackArtistID: String? = nil
    ) -> MusicTrack? {
        let videoID = extractVideoID(from: node)
        guard let videoID, YouTubeID.isValidVideo(videoID) else { return nil }

        let columns = node["flexColumns"].array
        let title = columns.first?["musicResponsiveListItemFlexColumnRenderer"]["text"].text ?? String(localized: "Untitled Track")
        let secondaryRuns = columns.dropFirst().flatMap {
            $0["musicResponsiveListItemFlexColumnRenderer"]["text"]["runs"].array
        }
        let parsed = parseMetadataRuns(secondaryRuns)
        let fixedDuration = node["fixedColumns"].array
            .compactMap { $0["musicResponsiveListItemFixedColumnRenderer"]["text"].text }
            .compactMap(PlaybackDurationFormat.parseTimestamp)
            .first

        let artwork = bestThumbnail(from: node["thumbnail"]["musicThumbnailRenderer"]["thumbnail"]["thumbnails"])
            ?? YouTubeID.defaultThumbnailURL(videoID: videoID)

        let artist = parsed.artist.isEmpty ? (fallbackArtistName ?? "") : parsed.artist
        let artistID = parsed.artistID ?? (parsed.artist.isEmpty ? fallbackArtistID : nil)

        return MusicTrack(
            id: videoID,
            title: title,
            artist: artist,
            artistID: artistID,
            album: parsed.album,
            albumID: parsed.albumID,
            artworkURL: artwork,
            duration: parsed.duration ?? fixedDuration,
            isExplicit: hasExplicitBadge(in: node)
        )
    }

    private static func parseResponsiveSearchResult(
        _ node: JSONNode,
        filterHint: MusicSearchFilter,
        fallbackArtistName: String? = nil,
        fallbackArtistID: String? = nil
    ) -> MusicSearchResult? {
        if let track = parseResponsiveTrack(
            node,
            fallbackArtistName: fallbackArtistName,
            fallbackArtistID: fallbackArtistID
        ), filterHint == .all || filterHint == .songs {
            return .track(track)
        }

        let browseEndpoint = node["navigationEndpoint"]["browseEndpoint"]
        let browseID = browseEndpoint["browseId"].string
        let pageType = browseEndpoint["browseEndpointContextSupportedConfigs"]["browseEndpointContextMusicConfig"]["pageType"].string
        let columns = node["flexColumns"].array
        let title = columns.first?["musicResponsiveListItemFlexColumnRenderer"]["text"].text
        let subtitleRuns = columns.dropFirst().flatMap {
            $0["musicResponsiveListItemFlexColumnRenderer"]["text"]["runs"].array
        }
        let subtitle = subtitleRuns.compactMap { $0["text"].string }.joined()
        let artwork = bestThumbnail(from: node["thumbnail"]["musicThumbnailRenderer"]["thumbnail"]["thumbnails"])

        guard let browseID, let title else {
            return parseResponsiveTrack(
                node,
                fallbackArtistName: fallbackArtistName,
                fallbackArtistID: fallbackArtistID
            ).map(MusicSearchResult.track)
        }

        if pageType == "MUSIC_PAGE_TYPE_ARTIST" || (browseID.hasPrefix("UC") && filterHint == .artists) {
            return .artist(MusicArtist(id: browseID, name: title, avatarURL: artwork, subtitle: subtitle))
        }
        if pageType == "MUSIC_PAGE_TYPE_ALBUM" || browseID.hasPrefix("MPREb_") {
            let meta = parseMetadataRuns(subtitleRuns)
            return .album(MusicAlbum(
                id: browseID,
                title: title,
                artist: meta.artist,
                artistID: meta.artistID,
                year: meta.year,
                artworkURL: artwork
            ))
        }
        if pageType == "MUSIC_PAGE_TYPE_PLAYLIST" || browseID.hasPrefix("VL") || browseID.hasPrefix("PL") {
            return .playlist(MusicPlaylist(id: browseID, title: title, subtitle: subtitle, artworkURL: artwork))
        }
        return parseResponsiveTrack(
            node,
            fallbackArtistName: fallbackArtistName,
            fallbackArtistID: fallbackArtistID
        ).map(MusicSearchResult.track)
    }

    private static func parseCardShelfResult(_ node: JSONNode) -> MusicSearchResult? {
        let title = node["title"].text
        let subtitleRuns = node["subtitle"]["runs"].array
        let subtitle = subtitleRuns.compactMap { $0["text"].string }.joined()
        let artwork = bestThumbnail(from: node["thumbnail"]["musicThumbnailRenderer"]["thumbnail"]["thumbnails"])

        if let videoID = node["onTap"]["watchEndpoint"]["videoId"].string, YouTubeID.isValidVideo(videoID), let title {
            let meta = parseMetadataRuns(subtitleRuns)
            return .track(MusicTrack(
                id: videoID,
                title: title,
                artist: meta.artist,
                artistID: meta.artistID,
                album: meta.album,
                albumID: meta.albumID,
                artworkURL: artwork,
                duration: meta.duration
            ))
        }
        let browse = node["onTap"]["browseEndpoint"]
        if let browseID = browse["browseId"].string, let title {
            let pageType = browse["browseEndpointContextSupportedConfigs"]["browseEndpointContextMusicConfig"]["pageType"].string
            if pageType == "MUSIC_PAGE_TYPE_ARTIST" || browseID.hasPrefix("UC") {
                return .artist(MusicArtist(id: browseID, name: title, avatarURL: artwork, subtitle: subtitle))
            }
            if pageType == "MUSIC_PAGE_TYPE_ALBUM" || browseID.hasPrefix("MPREb_") {
                let meta = parseMetadataRuns(subtitleRuns)
                return .album(MusicAlbum(id: browseID, title: title, artist: meta.artist, artistID: meta.artistID, year: meta.year, artworkURL: artwork))
            }
            return .playlist(MusicPlaylist(id: browseID, title: title, subtitle: subtitle, artworkURL: artwork))
        }
        return nil
    }

    private static func parseTwoRowItem(_ node: JSONNode) -> MusicSearchResult? {
        guard let title = node["title"].text else { return nil }
        let subtitleRuns = node["subtitle"]["runs"].array
        let subtitle = subtitleRuns.compactMap { $0["text"].string }.joined()
        let artwork = bestThumbnail(from: node["thumbnailRenderer"]["musicThumbnailRenderer"]["thumbnail"]["thumbnails"])

        let nav = node["navigationEndpoint"]
        if let videoID = nav["watchEndpoint"]["videoId"].string, YouTubeID.isValidVideo(videoID) {
            let meta = parseMetadataRuns(subtitleRuns)
            return .track(MusicTrack(
                id: videoID,
                title: title,
                artist: meta.artist,
                artistID: meta.artistID,
                album: meta.album,
                albumID: meta.albumID,
                artworkURL: artwork,
                duration: meta.duration,
                isExplicit: hasExplicitBadge(in: node)
            ))
        }

        let browse = nav["browseEndpoint"]
        guard let browseID = browse["browseId"].string else { return nil }
        let pageType = browse["browseEndpointContextSupportedConfigs"]["browseEndpointContextMusicConfig"]["pageType"].string

        if pageType == "MUSIC_PAGE_TYPE_ARTIST" || browseID.hasPrefix("UC") {
            return .artist(MusicArtist(id: browseID, name: title, avatarURL: artwork, subtitle: subtitle))
        }
        if pageType == "MUSIC_PAGE_TYPE_ALBUM" || browseID.hasPrefix("MPREb_") {
            let meta = parseMetadataRuns(subtitleRuns)
            return .album(MusicAlbum(
                id: browseID,
                title: title,
                artist: meta.artist,
                artistID: meta.artistID,
                year: meta.year,
                artworkURL: artwork
            ))
        }
        return .playlist(MusicPlaylist(id: browseID, title: title, subtitle: subtitle, artworkURL: artwork))
    }

    private static func extractVideoID(from node: JSONNode) -> String? {
        if let id = node["playlistItemData"]["videoId"].string { return id }
        if let id = node["overlay"]["musicItemThumbnailOverlayRenderer"]["content"]["musicPlayButtonRenderer"]["playNavigationEndpoint"]["watchEndpoint"]["videoId"].string {
            return id
        }
        if let id = node["navigationEndpoint"]["watchEndpoint"]["videoId"].string { return id }
        for column in node["flexColumns"].array {
            for run in column["musicResponsiveListItemFlexColumnRenderer"]["text"]["runs"].array {
                if let id = run["navigationEndpoint"]["watchEndpoint"]["videoId"].string {
                    return id
                }
            }
        }
        return nil
    }

    private struct ParsedMetadata {
        var artist: String = ""
        var artistID: String?
        var album: String?
        var albumID: String?
        var duration: TimeInterval?
        var year: String?
    }

    private static func parseMetadataRuns(_ runs: [JSONNode]) -> ParsedMetadata {
        var result = ParsedMetadata()
        var fallbackParts: [String] = []
        let ignoredPrefixes: Set<String> = [
            "titre", "song", "vidéo", "video", "album", "single", "ep",
            "playlist", "artiste", "artist", "épisode", "episode", "podcast"
        ]
        let ignoredSubstrings = [
            "vues", "views", "écoutes", "écoute", "plays", "play",
            "auditeurs", "listeners", "abonnés", "subscribers", "lecture"
        ]

        for run in runs {
            guard let rawText = run["text"].string else { continue }
            let browse = run["navigationEndpoint"]["browseEndpoint"]
            let browseID = browse["browseId"].string
            let pageType = browse["browseEndpointContextSupportedConfigs"]["browseEndpointContextMusicConfig"]["pageType"].string

            let segments: [String] = browseID == nil
                ? rawText.components(separatedBy: CharacterSet(charactersIn: "•·"))
                : [rawText]

            for segment in segments {
                let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, trimmed != ",", trimmed != "&" else { continue }

                if let seconds = PlaybackDurationFormat.parseTimestamp(trimmed) {
                    result.duration = seconds
                    continue
                }
                if trimmed.count == 4, let yearNum = Int(trimmed), (1900...2100).contains(yearNum) {
                    result.year = trimmed
                    continue
                }
                let lower = trimmed.lowercased()
                if ignoredPrefixes.contains(lower) || ignoredSubstrings.contains(where: { lower.contains($0) }) {
                    continue
                }

                if pageType == "MUSIC_PAGE_TYPE_ARTIST" || browseID?.hasPrefix("UC") == true {
                    if result.artist.isEmpty {
                        result.artist = trimmed
                        result.artistID = browseID
                    } else if !result.artist.contains(trimmed) {
                        result.artist += ", \(trimmed)"
                    }
                } else if pageType == "MUSIC_PAGE_TYPE_ALBUM" || browseID?.hasPrefix("MPREb_") == true {
                    result.album = trimmed
                    result.albumID = browseID
                } else {
                    fallbackParts.append(trimmed)
                }
            }
        }

        if result.artist.isEmpty, let first = fallbackParts.first {
            result.artist = first
        }
        if result.album == nil, fallbackParts.count >= 2 {
            result.album = fallbackParts[1]
        }
        return result
    }

    private struct HeaderMetadata {
        var artist: String?
        var artistID: String?
        var title: String?
        var subtitle: String?
        var year: String?
        var artworkURL: URL?
    }

    private static func extractHeader(from root: JSONNode) -> HeaderMetadata {
        let headerContainers = [
            root["header"]["musicResponsiveHeaderRenderer"],
            root["header"]["musicDetailHeaderRenderer"],
            root["header"]["musicImmersiveHeaderRenderer"],
            root["header"]["musicVisualHeaderRenderer"]
        ] + collectNodes(named: "musicResponsiveHeaderRenderer", in: root)
          + collectNodes(named: "musicDetailHeaderRenderer", in: root)

        for header in headerContainers where header.exists {
            let title = header["title"].text
            let subtitleRuns = header["subtitle"]["runs"].array
            let meta = parseMetadataRuns(subtitleRuns)
            let byline = parseMetadataRuns(header["straplineTextOne"]["runs"].array)
            let subtitleText = meta.artist.isEmpty
                ? subtitleRuns.compactMap { $0["text"].string }.joined()
                : meta.artist
            let artwork = bestThumbnail(from: header["thumbnail"]["musicThumbnailRenderer"]["thumbnail"]["thumbnails"])
                ?? bestThumbnail(from: header["thumbnail"]["croppedSquareThumbnailRenderer"]["thumbnail"]["thumbnails"])
            if title != nil || artwork != nil {
                return HeaderMetadata(
                    artist: byline.artist.isEmpty ? (meta.artist.isEmpty ? nil : meta.artist) : byline.artist,
                    artistID: byline.artistID ?? meta.artistID,
                    title: title,
                    subtitle: subtitleText.isEmpty ? nil : subtitleText,
                    year: meta.year,
                    artworkURL: artwork
                )
            }
        }
        return HeaderMetadata()
    }

    private static func findTabBrowseID(in root: JSONNode, prefix: String) -> String? {
        for tab in collectNodes(named: "tabRenderer", in: root) {
            if let browseID = tab["endpoint"]["browseEndpoint"]["browseId"].string,
               browseID.hasPrefix(prefix) {
                return browseID
            }
        }
        return nil
    }

    private static func hasExplicitBadge(in node: JSONNode) -> Bool {
        collectNodes(named: "musicInlineBadgeRenderer", in: node).contains {
            $0["icon"]["iconType"].string == "MUSIC_EXPLICIT_BADGE"
        }
    }

    private static func bestThumbnail(from thumbnails: JSONNode) -> URL? {
        let best = thumbnails.array
            .compactMap { item -> (URL, Int)? in
                guard let raw = item["url"].string, let url = URL(string: raw) else { return nil }
                return (url, item["width"].integer ?? 0)
            }
            .max { $0.1 < $1.1 }?.0
        guard let best else { return nil }
        let raw = best.absoluteString
        if raw.contains("lh3.googleusercontent.com")
            || raw.contains("yt3.googleusercontent.com")
            || raw.contains("yt3.ggpht.com") {
            let upgraded = raw
                .replacingOccurrences(of: #"=w\d+-h\d+"#, with: "=w544-h544", options: .regularExpression)
                .replacingOccurrences(of: #"=s\d+"#, with: "=s544", options: .regularExpression)
            if let url = URL(string: upgraded) {
                return url
            }
        }
        if best.host?.contains("ytimg.com") == true,
           var components = URLComponents(url: best, resolvingAgainstBaseURL: false),
           components.queryItems != nil {
            // Strip CDN downscaling `?sqp=...` query params so full-resolution cover loads cleanly.
            components.query = nil
            if let cleanURL = components.url {
                return cleanURL
            }
        }
        return best
    }

    private static func collectNodes(named targetKey: String, in node: JSONNode) -> [JSONNode] {
        var found: [JSONNode] = []
        collectRecursive(node, targetKey: targetKey, into: &found)
        return found
    }

    private static func collectRecursive(_ node: JSONNode, targetKey: String, into found: inout [JSONNode]) {
        if let dict = node.rawValue as? [String: Any] {
            if let direct = dict[targetKey] {
                found.append(JSONNode(direct))
            }
            for (key, value) in dict where key != targetKey {
                collectRecursive(JSONNode(value), targetKey: targetKey, into: &found)
            }
        } else if let array = node.rawValue as? [Any] {
            for element in array {
                collectRecursive(JSONNode(element), targetKey: targetKey, into: &found)
            }
        }
    }
}
