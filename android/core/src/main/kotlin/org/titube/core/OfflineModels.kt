package org.titube.core

import kotlinx.serialization.Serializable

@Serializable
enum class OfflineQuality(
    val rawValue: String,
    val shortLabel: String,
    val maximumHeight: Int?,
) {
    ORIGINAL("original", "Source", null),
    STANDARD("standard", "720p", 720),
    COMPACT("compact", "480p", 480),
    VERY_LOW("veryLow", "144p", 144),
    AUDIO_ONLY("audioOnly", "M4A", null);

    val isAudioOnly: Boolean get() = this == AUDIO_ONLY

    companion object {
        fun fromRaw(raw: String?): OfflineQuality =
            entries.firstOrNull { it.rawValue == raw } ?: STANDARD
    }
}

@Serializable
data class OfflineVideo(
    val video: VideoSummary,
    val quality: OfflineQuality,
    val byteCount: Long,
    val savedAtEpochMs: Long = System.currentTimeMillis(),
    val musicTrack: MusicTrack? = null,
) {
    val id: String get() = video.id
}

sealed interface OfflineJobState {
    data object Queued : OfflineJobState
    data class Downloading(val percent: Int?) : OfflineJobState
    data object AwaitingPreparation : OfflineJobState
    data object Compressing : OfflineJobState
    data class Failed(val message: String) : OfflineJobState

    val canRetry: Boolean get() = this is Failed
    val isDownloading: Boolean get() = this is Downloading
    val fractionCompleted: Float?
        get() = (this as? Downloading)?.percent?.let { (it / 100f).coerceIn(0f, 1f) }
}

data class OfflineJob(
    val video: VideoSummary,
    val quality: OfflineQuality,
    val state: OfflineJobState,
    val replacesExisting: Boolean = false,
    val musicTrack: MusicTrack? = null,
) {
    val id: String get() = video.id
}
