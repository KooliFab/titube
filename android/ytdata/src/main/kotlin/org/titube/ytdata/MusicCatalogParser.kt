package org.titube.ytdata

import org.titube.core.MusicAlbum
import org.titube.core.MusicArtist
import org.titube.core.MusicHomeFeed
import org.titube.core.MusicLyrics
import org.titube.core.MusicMood
import org.titube.core.MusicPlaylist
import org.titube.core.MusicSearchFilter
import org.titube.core.MusicSearchResult
import org.titube.core.MusicTrack
import org.titube.core.Page
import org.titube.core.PlaybackDurationFormat
import org.titube.core.YouTubeID
import java.net.URI

object MusicCatalogParser {

    fun parseHomeFeed(root: JsonNode): MusicHomeFeed {
        val moods = mutableListOf(MusicMood.ALL)
        val seenMoodIds = hashSetOf(MusicMood.ALL.id)
        val quickPicks = mutableListOf<MusicTrack>()
        val seenTrackIds = HashSet<String>()
        val playlists = mutableListOf<MusicPlaylist>()
        val seenPlaylistIds = HashSet<String>()
        val artists = mutableListOf<MusicArtist>()
        val seenArtistIds = HashSet<String>()

        val excludedMoods = setOf("podcasts", "podcast", "balados")
        root.collectNamed("chipCloudChipRenderer").forEachIndexed { index, chip ->
            val title = chip["text"].text?.trim().orEmpty()
            if (title.isEmpty() || title.lowercase() in excludedMoods) return@forEachIndexed
            val params = chip["navigationEndpoint"]["browseEndpoint"]["params"].string
            val id = params ?: title.lowercase()
            if (!seenMoodIds.add(id)) return@forEachIndexed
            val hue = ((index * 19 + 46) % 100) / 100.0
            moods.add(MusicMood(id = id, title = title, params = params, queryHint = "$title music", accentHue = hue))
        }
        val albums = mutableListOf<MusicAlbum>()
        val finalMoods = if (moods.size <= 1) MusicMood.DEFAULTS else moods

        for (item in root.collectNamed("musicResponsiveListItemRenderer")) {
            val track = parseResponsiveTrack(item) ?: continue
            if (seenTrackIds.add(track.id)) quickPicks.add(track)
        }

        for (item in root.collectNamed("musicTwoRowItemRenderer")) {
            when (val parsed = parseTwoRowItem(item)) {
                is MusicSearchResult.Track -> if (seenTrackIds.add(parsed.track.id)) quickPicks.add(parsed.track)
                is MusicSearchResult.Playlist -> if (seenPlaylistIds.add(parsed.playlist.id)) playlists.add(parsed.playlist)
                is MusicSearchResult.Album -> albums.add(parsed.album)
                is MusicSearchResult.Artist -> if (seenArtistIds.add(parsed.artist.id)) artists.add(parsed.artist)
                null -> Unit
            }
        }

        return MusicHomeFeed(
            moods = finalMoods,
            quickPicks = quickPicks.take(32),
            featuredPlaylists = playlists.take(16),
            featuredAlbums = albums.distinctBy { it.id }.take(16),
            featuredArtists = artists.take(12),
        )
    }

    fun parseSearch(root: JsonNode, filter: MusicSearchFilter): Page<MusicSearchResult> {
        val results = mutableListOf<MusicSearchResult>()
        val seen = HashSet<String>()

        for (card in root.collectNamed("musicCardShelfRenderer")) {
            val cardResult = parseCardShelfResult(card)
            if (cardResult != null && seen.add(cardResult.id)) {
                results.add(cardResult)
            }
            val fallbackArtist = (cardResult as? MusicSearchResult.Artist)?.artist
            for (nested in card["contents"].collectNamed("musicResponsiveListItemRenderer")) {
                val parsed = parseResponsiveSearchResult(
                    nested,
                    filterHint = filter,
                    fallbackArtistName = fallbackArtist?.name,
                    fallbackArtistId = fallbackArtist?.id,
                )
                if (parsed != null && seen.add(parsed.id)) results.add(parsed)
            }
        }

        for (item in root.collectNamed("musicResponsiveListItemRenderer")) {
            val parsed = parseResponsiveSearchResult(item, filterHint = filter)
            if (parsed != null && seen.add(parsed.id)) results.add(parsed)
        }

        val continuation = root.collectNamed("nextContinuationData")
            .firstNotNullOfOrNull { it["continuation"].string }
            ?: root.collectNamed("continuationCommand").firstNotNullOfOrNull { it["token"].string }

        return Page(items = results, nextToken = continuation)
    }

    fun parsePlaylistPanel(root: JsonNode, excludingVideoId: String?): List<MusicTrack> {
        val tracks = mutableListOf<MusicTrack>()
        val seen = HashSet<String>()
        if (excludingVideoId != null) seen.add(excludingVideoId)

        for (panelItem in root.collectNamed("playlistPanelVideoRenderer")) {
            val videoId = panelItem["videoId"].string ?: continue
            if (!YouTubeID.isValidVideo(videoId) || !seen.add(videoId)) continue
            val title = panelItem["title"].text ?: "Untitled Track"
            val runs = panelItem["longBylineText"]["runs"].array
                .ifEmpty { panelItem["shortBylineText"]["runs"].array }
            val artistRun = runs.firstOrNull()
            val artist = artistRun?.get("text")?.string ?: panelItem["shortBylineText"].text.orEmpty()
            val artistId = artistRun?.get("navigationEndpoint")?.get("browseEndpoint")?.get("browseId")?.string
            val albumRun = runs.firstOrNull {
                it["navigationEndpoint"]["browseEndpoint"]["browseId"].string?.startsWith("MPREb_") == true
            }
            val duration = panelItem["lengthText"].text?.let(PlaybackDurationFormat::parseTimestamp)
            val artwork = bestThumbnail(panelItem["thumbnail"]["thumbnails"])
                ?: YouTubeID.defaultThumbnailUrl(videoId)
            tracks.add(
                MusicTrack(
                    id = videoId,
                    title = title,
                    artist = artist,
                    artistId = artistId,
                    album = albumRun?.get("text")?.string,
                    albumId = albumRun?.get("navigationEndpoint")?.get("browseEndpoint")?.get("browseId")?.string,
                    artworkUrl = artwork,
                    durationSeconds = duration,
                    isExplicit = hasExplicitBadge(panelItem),
                )
            )
        }
        return tracks
    }

    fun parseLyricsBrowseId(root: JsonNode): String? = findTabBrowseId(root, "MPLYt")
    fun parseRelatedBrowseId(root: JsonNode): String? = findTabBrowseId(root, "MPTRt")

    fun parseLyrics(root: JsonNode): MusicLyrics? {
        for (shelf in root.collectNamed("musicDescriptionShelfRenderer")) {
            val text = shelf["description"].text?.trim()
            if (!text.isNullOrEmpty()) {
                val source = shelf["footer"].text?.trim()?.takeIf { it.isNotEmpty() }
                return MusicLyrics(text = text, source = source)
            }
        }
        return null
    }

    fun parseTracks(root: JsonNode): List<MusicTrack> {
        val tracks = mutableListOf<MusicTrack>()
        val seen = HashSet<String>()
        for (item in root.collectNamed("musicResponsiveListItemRenderer")) {
            val track = parseResponsiveTrack(item) ?: continue
            if (seen.add(track.id)) tracks.add(track)
        }
        return tracks
    }

    fun parsePlaylist(root: JsonNode, id: String): MusicPlaylist {
        val header = extractHeader(root)
        val tracks = parseTracks(root)
        return MusicPlaylist(
            id = id,
            title = header.title ?: "Playlist",
            subtitle = header.subtitle,
            artworkUrl = header.artworkUrl ?: tracks.firstOrNull()?.effectiveArtworkUrl,
            tracks = tracks,
            isLocal = false,
        )
    }

    private fun linkedItems(root: JsonNode, headings: Set<String>): List<MusicSearchResult> =
        root.collectNamed("musicCarouselShelfRenderer")
            .filter { shelf ->
                shelf["header"]["musicCarouselShelfBasicHeaderRenderer"]["title"].text?.trim()?.lowercase() in headings
            }
            .flatMap { it["contents"].collectNamed("musicTwoRowItemRenderer") }
            .mapNotNull(::parseTwoRowItem)
            .distinctBy { it.id }

    fun parseAlbum(root: JsonNode, id: String): MusicAlbum {
        val header = extractHeader(root)
        val tracks = parseTracks(root).map { track ->
            track.copy(
                album = track.album ?: header.title,
                albumId = track.albumId ?: id,
                artworkUrl = track.artworkUrl ?: header.artworkUrl,
                artist = track.artist.ifEmpty { header.artist.orEmpty() },
                artistId = track.artistId ?: header.artistId?.takeIf { track.artist.isEmpty() },
            )
        }
        return MusicAlbum(
            id = id,
            title = header.title ?: "Album",
            artist = header.artist ?: tracks.firstOrNull()?.artist.orEmpty(),
            artistId = header.artistId ?: tracks.firstOrNull()?.artistId?.takeIf { header.artist == null },
            year = header.year,
            artworkUrl = header.artworkUrl ?: tracks.firstOrNull()?.effectiveArtworkUrl,
            tracks = tracks,
            otherVersions = linkedItems(root, setOf("other versions", "autres versions"))
                .mapNotNull { (it as? MusicSearchResult.Album)?.album }.filterNot { it.id == id },
        )
    }

    fun parseArtist(root: JsonNode, id: String): MusicArtist {
        val header = extractHeader(root)
        val topTracks = parseTracks(root)
        val albums = mutableListOf<MusicAlbum>()
        val seenAlbums = HashSet<String>()
        for (item in root.collectNamed("musicTwoRowItemRenderer")) {
            val parsed = parseTwoRowItem(item) as? MusicSearchResult.Album ?: continue
            if (seenAlbums.add(parsed.album.id)) albums.add(parsed.album)
        }
        return MusicArtist(
            id = id,
            name = header.title ?: "Artist",
            avatarUrl = header.artworkUrl,
            subtitle = header.subtitle,
            topTracks = topTracks,
            albums = albums,
            similarArtists = linkedItems(root, setOf(
                "fans might also like", "similar artists", "artistes similaires", "les fans aiment aussi",
            )).mapNotNull { (it as? MusicSearchResult.Artist)?.artist }.filterNot { it.id == id },
        )
    }

    private fun parseResponsiveTrack(
        node: JsonNode,
        fallbackArtistName: String? = null,
        fallbackArtistId: String? = null,
    ): MusicTrack? {
        val videoId = extractVideoId(node) ?: return null
        if (!YouTubeID.isValidVideo(videoId)) return null

        val columns = node["flexColumns"].array
        val title = columns.firstOrNull()
            ?.get("musicResponsiveListItemFlexColumnRenderer")?.get("text")?.text
            ?: "Untitled Track"
        val secondaryRuns = columns.drop(1).flatMap {
            it["musicResponsiveListItemFlexColumnRenderer"]["text"]["runs"].array
        }
        val parsed = parseMetadataRuns(secondaryRuns)
        val fixedDuration = node["fixedColumns"].array
            .mapNotNull { it["musicResponsiveListItemFixedColumnRenderer"]["text"].text }
            .firstNotNullOfOrNull(PlaybackDurationFormat::parseTimestamp)

        val artwork = bestThumbnail(node["thumbnail"]["musicThumbnailRenderer"]["thumbnail"]["thumbnails"])
            ?: YouTubeID.defaultThumbnailUrl(videoId)

        val artist = parsed.artist.ifEmpty { fallbackArtistName.orEmpty() }
        val artistId = parsed.artistId ?: if (parsed.artist.isEmpty()) fallbackArtistId else null

        return MusicTrack(
            id = videoId,
            title = title,
            artist = artist,
            artistId = artistId,
            album = parsed.album,
            albumId = parsed.albumId,
            artworkUrl = artwork,
            durationSeconds = parsed.duration ?: fixedDuration,
            isExplicit = hasExplicitBadge(node),
        )
    }

    private fun parseResponsiveSearchResult(
        node: JsonNode,
        filterHint: MusicSearchFilter,
        fallbackArtistName: String? = null,
        fallbackArtistId: String? = null,
    ): MusicSearchResult? {
        if (filterHint == MusicSearchFilter.ALL || filterHint == MusicSearchFilter.SONGS) {
            parseResponsiveTrack(node, fallbackArtistName, fallbackArtistId)?.let {
                return MusicSearchResult.Track(it)
            }
        }

        val browseEndpoint = node["navigationEndpoint"]["browseEndpoint"]
        val browseId = browseEndpoint["browseId"].string
        val pageType = browseEndpoint["browseEndpointContextSupportedConfigs"]["browseEndpointContextMusicConfig"]["pageType"].string
        val columns = node["flexColumns"].array
        val title = columns.firstOrNull()?.get("musicResponsiveListItemFlexColumnRenderer")?.get("text")?.text
        val subtitleRuns = columns.drop(1).flatMap {
            it["musicResponsiveListItemFlexColumnRenderer"]["text"]["runs"].array
        }
        val subtitle = subtitleRuns.mapNotNull { it["text"].string }.joinToString("")
        val artwork = bestThumbnail(node["thumbnail"]["musicThumbnailRenderer"]["thumbnail"]["thumbnails"])

        if (browseId == null || title == null) {
            return parseResponsiveTrack(node, fallbackArtistName, fallbackArtistId)?.let { MusicSearchResult.Track(it) }
        }

        return when {
            pageType == "MUSIC_PAGE_TYPE_ARTIST" || (browseId.startsWith("UC") && filterHint == MusicSearchFilter.ARTISTS) ->
                MusicSearchResult.Artist(MusicArtist(id = browseId, name = title, avatarUrl = artwork, subtitle = subtitle))
            pageType == "MUSIC_PAGE_TYPE_ALBUM" || browseId.startsWith("MPREb_") -> {
                val meta = parseMetadataRuns(subtitleRuns)
                MusicSearchResult.Album(
                    MusicAlbum(
                        id = browseId,
                        title = title,
                        artist = meta.artist,
                        artistId = meta.artistId,
                        year = meta.year,
                        artworkUrl = artwork,
                    )
                )
            }
            pageType == "MUSIC_PAGE_TYPE_PLAYLIST" || browseId.startsWith("VL") || browseId.startsWith("PL") ->
                MusicSearchResult.Playlist(MusicPlaylist(id = browseId, title = title, subtitle = subtitle, artworkUrl = artwork))
            else -> parseResponsiveTrack(node, fallbackArtistName, fallbackArtistId)?.let { MusicSearchResult.Track(it) }
        }
    }

    private fun parseCardShelfResult(node: JsonNode): MusicSearchResult? {
        val title = node["title"].text ?: return null
        val subtitleRuns = node["subtitle"]["runs"].array
        val subtitle = subtitleRuns.mapNotNull { it["text"].string }.joinToString("")
        val artwork = bestThumbnail(node["thumbnail"]["musicThumbnailRenderer"]["thumbnail"]["thumbnails"])

        val videoId = node["onTap"]["watchEndpoint"]["videoId"].string
        if (videoId != null && YouTubeID.isValidVideo(videoId)) {
            val meta = parseMetadataRuns(subtitleRuns)
            return MusicSearchResult.Track(
                MusicTrack(
                    id = videoId,
                    title = title,
                    artist = meta.artist,
                    artistId = meta.artistId,
                    album = meta.album,
                    albumId = meta.albumId,
                    artworkUrl = artwork,
                    durationSeconds = meta.duration,
                )
            )
        }
        val browse = node["onTap"]["browseEndpoint"]
        val browseId = browse["browseId"].string ?: return null
        val pageType = browse["browseEndpointContextSupportedConfigs"]["browseEndpointContextMusicConfig"]["pageType"].string
        return when {
            pageType == "MUSIC_PAGE_TYPE_ARTIST" || browseId.startsWith("UC") ->
                MusicSearchResult.Artist(MusicArtist(id = browseId, name = title, avatarUrl = artwork, subtitle = subtitle))
            pageType == "MUSIC_PAGE_TYPE_ALBUM" || browseId.startsWith("MPREb_") -> {
                val meta = parseMetadataRuns(subtitleRuns)
                MusicSearchResult.Album(
                    MusicAlbum(
                        id = browseId,
                        title = title,
                        artist = meta.artist,
                        artistId = meta.artistId,
                        year = meta.year,
                        artworkUrl = artwork,
                    )
                )
            }
            else -> MusicSearchResult.Playlist(MusicPlaylist(id = browseId, title = title, subtitle = subtitle, artworkUrl = artwork))
        }
    }

    private fun parseTwoRowItem(node: JsonNode): MusicSearchResult? {
        val title = node["title"].text ?: return null
        val subtitleRuns = node["subtitle"]["runs"].array
        val subtitle = subtitleRuns.mapNotNull { it["text"].string }.joinToString("")
        val artwork = bestThumbnail(node["thumbnailRenderer"]["musicThumbnailRenderer"]["thumbnail"]["thumbnails"])

        val nav = node["navigationEndpoint"]
        val videoId = nav["watchEndpoint"]["videoId"].string
        if (videoId != null && YouTubeID.isValidVideo(videoId)) {
            val meta = parseMetadataRuns(subtitleRuns)
            return MusicSearchResult.Track(
                MusicTrack(
                    id = videoId,
                    title = title,
                    artist = meta.artist,
                    artistId = meta.artistId,
                    album = meta.album,
                    albumId = meta.albumId,
                    artworkUrl = artwork,
                    durationSeconds = meta.duration,
                    isExplicit = hasExplicitBadge(node),
                )
            )
        }
        val browse = nav["browseEndpoint"]
        val browseId = browse["browseId"].string ?: return null
        val pageType = browse["browseEndpointContextSupportedConfigs"]["browseEndpointContextMusicConfig"]["pageType"].string
        return when {
            pageType == "MUSIC_PAGE_TYPE_ARTIST" || browseId.startsWith("UC") ->
                MusicSearchResult.Artist(MusicArtist(id = browseId, name = title, avatarUrl = artwork, subtitle = subtitle))
            pageType == "MUSIC_PAGE_TYPE_ALBUM" || browseId.startsWith("MPREb_") -> {
                val meta = parseMetadataRuns(subtitleRuns)
                MusicSearchResult.Album(
                    MusicAlbum(
                        id = browseId,
                        title = title,
                        artist = meta.artist,
                        artistId = meta.artistId,
                        year = meta.year,
                        artworkUrl = artwork,
                    )
                )
            }
            else -> MusicSearchResult.Playlist(MusicPlaylist(id = browseId, title = title, subtitle = subtitle, artworkUrl = artwork))
        }
    }

    private fun extractVideoId(node: JsonNode): String? {
        node["playlistItemData"]["videoId"].string?.let { return it }
        node["overlay"]["musicItemThumbnailOverlayRenderer"]["content"]["musicPlayButtonRenderer"]["playNavigationEndpoint"]["watchEndpoint"]["videoId"].string?.let { return it }
        node["navigationEndpoint"]["watchEndpoint"]["videoId"].string?.let { return it }
        for (column in node["flexColumns"].array) {
            for (run in column["musicResponsiveListItemFlexColumnRenderer"]["text"]["runs"].array) {
                run["navigationEndpoint"]["watchEndpoint"]["videoId"].string?.let { return it }
            }
        }
        return null
    }

    private data class ParsedMetadata(
        var artist: String = "",
        var artistId: String? = null,
        var album: String? = null,
        var albumId: String? = null,
        var duration: Double? = null,
        var year: String? = null,
    )

    private fun parseMetadataRuns(runs: List<JsonNode>): ParsedMetadata {
        val result = ParsedMetadata()
        val fallbackParts = mutableListOf<String>()
        val ignoredPrefixes = setOf(
            "titre", "song", "vidéo", "video", "album", "single", "ep",
            "playlist", "artiste", "artist", "épisode", "episode", "podcast",
        )
        val ignoredSubstrings = listOf(
            "vues", "views", "écoutes", "écoute", "plays", "play",
            "auditeurs", "listeners", "abonnés", "subscribers", "lecture",
        )

        for (run in runs) {
            val rawText = run["text"].string ?: continue
            val browse = run["navigationEndpoint"]["browseEndpoint"]
            val browseId = browse["browseId"].string
            val pageType = browse["browseEndpointContextSupportedConfigs"]["browseEndpointContextMusicConfig"]["pageType"].string

            val segments = if (browseId == null) rawText.split('•', '·') else listOf(rawText)
            for (segment in segments) {
                val trimmed = segment.trim()
                if (trimmed.isEmpty() || trimmed == "," || trimmed == "&") continue
                val parsedDuration = PlaybackDurationFormat.parseTimestamp(trimmed)
                if (parsedDuration != null) {
                    result.duration = parsedDuration
                    continue
                }
                if (trimmed.length == 4 && trimmed.toIntOrNull() in 1900..2100) {
                    result.year = trimmed
                    continue
                }
                val lower = trimmed.lowercase()
                if (lower in ignoredPrefixes || ignoredSubstrings.any { it in lower }) continue

                when {
                    pageType == "MUSIC_PAGE_TYPE_ARTIST" || browseId?.startsWith("UC") == true -> {
                        if (result.artist.isEmpty()) {
                            result.artist = trimmed
                            result.artistId = browseId
                        } else if (!result.artist.contains(trimmed)) {
                            result.artist += ", $trimmed"
                        }
                    }
                    pageType == "MUSIC_PAGE_TYPE_ALBUM" || browseId?.startsWith("MPREb_") == true -> {
                        result.album = trimmed
                        result.albumId = browseId
                    }
                    else -> fallbackParts.add(trimmed)
                }
            }
        }
        if (result.artist.isEmpty() && fallbackParts.isNotEmpty()) result.artist = fallbackParts[0]
        if (result.album == null && fallbackParts.size >= 2) result.album = fallbackParts[1]
        return result
    }

    private data class HeaderMetadata(
        val artist: String? = null,
        val artistId: String? = null,
        val title: String? = null,
        val subtitle: String? = null,
        val year: String? = null,
        val artworkUrl: String? = null,
    )

    private fun extractHeader(root: JsonNode): HeaderMetadata {
        val candidates = listOf(
            root["header"]["musicResponsiveHeaderRenderer"],
            root["header"]["musicDetailHeaderRenderer"],
            root["header"]["musicImmersiveHeaderRenderer"],
            root["header"]["musicVisualHeaderRenderer"],
        ) + root.collectNamed("musicResponsiveHeaderRenderer") + root.collectNamed("musicDetailHeaderRenderer")

        for (header in candidates) {
            if (!header.exists) continue
            val title = header["title"].text
            val subtitleRuns = header["subtitle"]["runs"].array
            val meta = parseMetadataRuns(subtitleRuns)
            val byline = parseMetadataRuns(header["straplineTextOne"]["runs"].array)
            val subtitleText = meta.artist.ifEmpty { subtitleRuns.mapNotNull { it["text"].string }.joinToString("") }
            val artwork = bestThumbnail(header["thumbnail"]["musicThumbnailRenderer"]["thumbnail"]["thumbnails"])
                ?: bestThumbnail(header["thumbnail"]["croppedSquareThumbnailRenderer"]["thumbnail"]["thumbnails"])
            if (title != null || artwork != null) {
                return HeaderMetadata(
                    artist = byline.artist.ifBlank { meta.artist }.ifBlank { null },
                    artistId = byline.artistId ?: meta.artistId,
                    title = title,
                    subtitle = subtitleText.ifEmpty { null },
                    year = meta.year,
                    artworkUrl = artwork,
                )
            }
        }
        return HeaderMetadata()
    }

    private fun findTabBrowseId(root: JsonNode, prefix: String): String? =
        root.collectNamed("tabRenderer")
            .firstNotNullOfOrNull { it["endpoint"]["browseEndpoint"]["browseId"].string?.takeIf { id -> id.startsWith(prefix) } }

    private fun hasExplicitBadge(node: JsonNode): Boolean =
        node.collectNamed("musicInlineBadgeRenderer").any {
            it["icon"]["iconType"].string == "MUSIC_EXPLICIT_BADGE"
        }

    private fun bestThumbnail(thumbnails: JsonNode): String? {
        val best = thumbnails.array.mapNotNull { item ->
            val raw = catalogImageUrl(item["url"].string) ?: return@mapNotNull null
            (item["width"].int ?: 0) to raw
        }.maxByOrNull { it.first }?.second ?: return null

        if (best.contains("lh3.googleusercontent.com") ||
            best.contains("yt3.googleusercontent.com") ||
            best.contains("yt3.ggpht.com")
        ) {
            return best
                .replace(WH_REGEX, "=w544-h544")
                .replace(S_REGEX, "=s544")
        }
        val uri = runCatching { URI(best) }.getOrNull()
        if (uri?.host?.contains("ytimg.com") == true && uri.rawQuery != null) {
            return best.substringBefore('?')
        }
        return best
    }

    private val WH_REGEX = Regex("=w\\d+-h\\d+")
    private val S_REGEX = Regex("=s\\d+")
}
