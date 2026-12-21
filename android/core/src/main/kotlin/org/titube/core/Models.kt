package org.titube.core

import kotlinx.serialization.Serializable
import java.text.Normalizer
import java.util.UUID

@Serializable
data class VideoSummary(
    val id: String,
    val title: String = "",
    val channelId: String = "",
    val channelName: String = "",
    val thumbnailUrl: String? = null,
    val durationSeconds: Double? = null,
    val publishedAtEpochMs: Long? = null,
    val viewCount: Long? = null,
) {
    val effectiveThumbnailUrl: String?
        get() = thumbnailUrl ?: YouTubeID.defaultThumbnailUrl(id)
}

data class VideoDetails(
    val summary: VideoSummary,
    val description: String = "",
    val related: List<VideoSummary> = emptyList(),
    val comments: VideoCommentsMetadata = VideoCommentsMetadata(),
)

@Serializable
data class ChannelSummary(
    val id: String,
    val name: String = "",
    val avatarUrl: String? = null,
)

data class Page<T>(
    val items: List<T>,
    val nextToken: String? = null,
)

sealed interface SearchResult {
    val id: String

    data class Video(val video: VideoSummary) : SearchResult {
        override val id: String get() = "video.${video.id}"
    }

    data class Channel(val channel: ChannelSummary) : SearchResult {
        override val id: String get() = "channel.${channel.id}"
    }
}

data class CommentSortOption(
    val title: String,
    val token: String,
    val isSelected: Boolean = false,
) {
    val id: String get() = token
}

data class VideoCommentsMetadata(
    val countText: String? = null,
    val initialToken: String? = null,
    val sortOptions: List<CommentSortOption> = emptyList(),
    val isDisabled: Boolean = false,
) {
    val effectiveInitialToken: String?
        get() = sortOptions.firstOrNull { it.isSelected }?.token
            ?: initialToken
            ?: sortOptions.firstOrNull()?.token
}

data class VideoComment(
    val id: String,
    val authorName: String,
    val authorChannelId: String? = null,
    val authorAvatarUrl: String? = null,
    val isAuthorCreator: Boolean = false,
    val isAuthorVerified: Boolean = false,
    val isPinned: Boolean = false,
    val isHeartedByCreator: Boolean = false,
    val publishedTimeText: String? = null,
    val text: String,
    val likeCountText: String? = null,
    val replyCount: Int = 0,
    val replyCountText: String? = null,
    val repliesToken: String? = null,
    val imageAttachmentUrl: String? = null,
)

data class VideoCommentsPage(
    val items: List<VideoComment>,
    val nextToken: String? = null,
    val countText: String? = null,
    val sortOptions: List<CommentSortOption> = emptyList(),
)

enum class PlayerPresentation {
    HIDDEN,
    EXPANDED,
    MINIMIZED,
}

enum class MiniPlayerCorner {
    TOP_LEADING,
    TOP_TRAILING,
    BOTTOM_LEADING,
    BOTTOM_TRAILING;

    val isLeading: Boolean get() = this == TOP_LEADING || this == BOTTOM_LEADING
    val isBottom: Boolean get() = this == BOTTOM_LEADING || this == BOTTOM_TRAILING
}

enum class PlaybackSpeed(val value: Float, val label: String) {
    HALF(0.5f, "0.5×"),
    THREE_QUARTERS(0.75f, "0.75×"),
    NORMAL(1.0f, "1×"),
    ONE_AND_QUARTER(1.25f, "1.25×"),
    ONE_AND_HALF(1.5f, "1.5×"),
    ONE_AND_THREE_QUARTERS(1.75f, "1.75×"),
    DOUBLE(2.0f, "2×");

    companion object {
        fun fromValue(raw: Float): PlaybackSpeed =
            entries.minByOrNull { kotlin.math.abs(it.value - raw) } ?: NORMAL
    }
}

enum class AppearanceMode(val rawValue: String) {
    SYSTEM("system"),
    LIGHT("light"),
    DARK("dark");

    companion object {
        fun fromRaw(raw: String?): AppearanceMode =
            entries.firstOrNull { it.rawValue == raw } ?: SYSTEM
    }
}

enum class HomeLayoutStyle(val rawValue: String) {
    CARDS("cards"),
    COMPACT("compact");

    companion object {
        fun fromRaw(raw: String?): HomeLayoutStyle =
            entries.firstOrNull { it.rawValue == raw } ?: CARDS
    }
}

enum class SeekInterval(val seconds: Int) {
    FIVE(5),
    TEN(10),
    FIFTEEN(15),
    THIRTY(30);

    val label: String get() = "${seconds}s"

    companion object {
        fun fromSeconds(raw: Int?): SeekInterval =
            entries.firstOrNull { it.seconds == raw } ?: TEN
    }
}

@Serializable
enum class SponsorBlockCategory(val rawValue: String) {
    SPONSOR("sponsor"),
    SELF_PROMO("selfpromo"),
    INTRO("intro"),
    OUTRO("outro"),
    MUSIC_OFFTOPIC("music_offtopic");

    companion object {
        val videoDefaults: List<SponsorBlockCategory> = listOf(SPONSOR, SELF_PROMO, INTRO, OUTRO)

        fun fromRaw(raw: String): SponsorBlockCategory? =
            entries.firstOrNull { it.rawValue == raw }
    }
}

data class SponsorBlockSegment(
    val category: SponsorBlockCategory,
    val startSeconds: Double,
    val endSeconds: Double,
) {
    fun contains(positionSeconds: Double): Boolean =
        positionSeconds >= startSeconds && positionSeconds < endSeconds
}

data class SponsorSkipEvent(
    val id: String = UUID.randomUUID().toString(),
    val category: SponsorBlockCategory,
    val fromSeconds: Double,
    val toSeconds: Double,
)

data class AudioTrackOption(
    val id: String,
    val title: String,
    val languageCode: String? = null,
    val isOriginal: Boolean = false,
) {
    val isFrench: Boolean
        get() {
            if (languageCode != null && isFrenchCode(languageCode)) return true
            if (isFrenchCode(strippedTrackIdentifier(id))) return true
            val folded = foldedText(title)
            return containsWord(folded, "francais") || containsWord(folded, "french")
        }

    val isOriginalTrack: Boolean
        get() {
            if (isOriginal) return true
            val rawId = strippedTrackIdentifier(id)
            if (rawId.endsWith(".4") || rawId.contains(".4.")) return true
            val folded = foldedText(title)
            return containsWord(folded, "original") ||
                containsWord(folded, "originale") ||
                folded.contains("version originale") ||
                folded.contains("(vo)")
        }

    val isDescriptiveTrack: Boolean
        get() {
            val rawId = strippedTrackIdentifier(id)
            if (rawId.endsWith(".2") || rawId.contains(".2.")) return true
            val folded = foldedText(title)
            return folded.contains("audiodescription") || folded.contains("descriptive")
        }

    companion object {
        /** A default or selected track can be a dub. Only use evidence about the source itself. */
        fun original(inTracks: List<AudioTrackOption>): AudioTrackOption? {
            val candidates = inTracks.filter { it.isOriginalTrack && !it.isDescriptiveTrack }
            val explicit = candidates.filter { it.isOriginal }
            val matches = explicit.ifEmpty { candidates }
            return matches.singleOrNull()
        }

        private fun strippedTrackIdentifier(value: String): String {
            val trimmed = value.trim().lowercase()
            return when {
                trimmed.startsWith("yt:") -> trimmed.removePrefix("yt:")
                trimmed.startsWith("html:") -> trimmed.removePrefix("html:")
                else -> trimmed
            }
        }

        private fun isFrenchCode(value: String): Boolean {
            val lowered = value.trim().lowercase()
            if (!lowered.startsWith("fr")) return false
            if (lowered.length == 2) return true
            val next = lowered[2]
            return next == '-' || next == '_' || next == '.'
        }

        private fun foldedText(value: String): String {
            val normalized = Normalizer.normalize(value, Normalizer.Form.NFD)
            val withoutMarks = DIACRITICS_REGEX.replace(normalized, "")
            return withoutMarks.lowercase()
        }

        private fun containsWord(text: String, word: String): Boolean =
            text.split(NON_ALNUM_REGEX).any { it == word }

        private val DIACRITICS_REGEX = Regex("\\p{InCombiningDiacriticalMarks}+")
        private val NON_ALNUM_REGEX = Regex("[^a-z0-9]+")
    }
}

data class QuickAudioTracks(
    val original: AudioTrackOption,
    val french: AudioTrackOption,
) {
    companion object {
        /** Resolves a direct OG / FR toggle pair when a video has both an original track and a distinct French track. */
        fun resolve(tracks: List<AudioTrackOption>, selectedId: String? = null): QuickAudioTracks? {
            if (tracks.size < 2) return null
            val original = AudioTrackOption.original(tracks) ?: return null
            if (original.isFrench) return null

            val frenchCandidates = tracks.filter { it.isFrench && it.id != original.id }
            if (frenchCandidates.isEmpty()) return null

            val french = selectedId?.let { id -> frenchCandidates.firstOrNull { it.id == id } }
                ?: frenchCandidates.firstOrNull { !it.isDescriptiveTrack }
                ?: frenchCandidates.first()

            return QuickAudioTracks(original = original, french = french)
        }
    }
}
