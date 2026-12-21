package org.titube.storage

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.floatPreferencesKey
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.core.stringSetPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.titube.core.AppearanceMode
import org.titube.core.HomeLayoutStyle
import org.titube.core.OfflineQuality
import org.titube.core.PlaybackSettingsData
import org.titube.core.PlaybackSettingsStore
import org.titube.core.PlaybackSpeed
import org.titube.core.SeekInterval
import org.titube.core.SponsorBlockCategory

private val Context.titubeSettingsDataStore: DataStore<Preferences> by preferencesDataStore(name = "titube_settings")

class DataStorePlaybackSettings(
    private val dataStore: DataStore<Preferences>,
    scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
) : PlaybackSettingsStore {

    constructor(context: Context, scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)) :
        this(context.titubeSettingsDataStore, scope)

    private val json = Json { ignoreUnknownKeys = true }
    private val _settings = MutableStateFlow(PlaybackSettingsData())
    override val settings: StateFlow<PlaybackSettingsData> = _settings.asStateFlow()

    init {
        scope.launch {
            dataStore.data.map(::decode).collect { decoded ->
                _settings.value = decoded
            }
        }
    }

    override suspend fun update(transform: (PlaybackSettingsData) -> PlaybackSettingsData) {
        dataStore.edit { prefs ->
            val current = decode(prefs)
            val updated = transform(current)
            write(prefs, updated)
            _settings.value = updated
        }
    }

    override suspend fun recordSearch(query: String) {
        val trimmed = query.trim()
        if (trimmed.length < 2) return
        update { cur ->
            val updated = (listOf(trimmed) + cur.recentSearches.filterNot { it.equals(trimmed, ignoreCase = true) }).take(25)
            cur.copy(recentSearches = updated)
        }
    }

    override suspend fun removeSearch(query: String) {
        update { cur -> cur.copy(recentSearches = cur.recentSearches.filterNot { it == query }) }
    }

    override suspend fun clearRecentSearches() {
        update { cur -> cur.copy(recentSearches = emptyList()) }
    }

    override suspend fun recordMusicSearch(query: String) {
        val trimmed = query.trim()
        if (trimmed.length < 2) return
        update { cur ->
            val updated = (listOf(trimmed) + cur.recentMusicSearches.filterNot { it.equals(trimmed, ignoreCase = true) }).take(20)
            cur.copy(recentMusicSearches = updated)
        }
    }

    override suspend fun removeMusicSearch(query: String) {
        update { cur -> cur.copy(recentMusicSearches = cur.recentMusicSearches.filterNot { it == query }) }
    }

    override suspend fun clearRecentMusicSearches() {
        update { cur -> cur.copy(recentMusicSearches = emptyList()) }
    }

    private fun decode(prefs: Preferences): PlaybackSettingsData {
        val rawCategories = prefs[KEY_SB_CATEGORIES]
        val categories = if (rawCategories != null) {
            rawCategories.mapNotNull(SponsorBlockCategory::fromRaw).toSet()
                .ifEmpty { SponsorBlockCategory.entries.toSet() }
        } else {
            SponsorBlockCategory.entries.toSet()
        }
        return PlaybackSettingsData(
            maxHeight = prefs[KEY_MAX_HEIGHT] ?: 1080,
            forceWeb = prefs[KEY_FORCE_WEB] ?: false,
            sponsorBlockEnabled = prefs[KEY_SB_ENABLED] ?: true,
            sponsorBlockCategories = categories,
            showSponsorSkipToast = prefs[KEY_SB_TOAST] ?: true,
            subtitlesEnabled = prefs[KEY_SUBTITLES] ?: true,
            appearanceMode = AppearanceMode.fromRaw(prefs[KEY_APPEARANCE]),
            pureBlackDarkMode = prefs[KEY_PURE_BLACK] ?: false,
            homeLayout = HomeLayoutStyle.fromRaw(prefs[KEY_HOME_LAYOUT]),
            defaultSpeed = prefs[KEY_DEFAULT_SPEED]?.let(PlaybackSpeed::fromValue) ?: PlaybackSpeed.NORMAL,
            seekInterval = SeekInterval.fromSeconds(prefs[KEY_SEEK_INTERVAL]),
            autoPiP = prefs[KEY_AUTO_PIP] ?: true,
            defaultOfflineQuality = OfflineQuality.fromRaw(prefs[KEY_OFFLINE_QUALITY]),
            recentSearches = decodeStringList(prefs[KEY_RECENT_SEARCHES]),
            recentMusicSearches = decodeStringList(prefs[KEY_RECENT_MUSIC_SEARCHES]),
            musicSponsorBlockEnabled = prefs[KEY_MUSIC_SB] ?: true,
            syncYouTubeWatchHistory = prefs[KEY_SYNC_WATCH_HISTORY] ?: true,
            downloadLikedMusicOnWiFi = prefs[KEY_DOWNLOAD_LIKED_WIFI] ?: false,
        )
    }

    private fun write(prefs: androidx.datastore.preferences.core.MutablePreferences, data: PlaybackSettingsData) {
        prefs[KEY_MAX_HEIGHT] = data.maxHeight
        prefs[KEY_FORCE_WEB] = data.forceWeb
        prefs[KEY_SB_ENABLED] = data.sponsorBlockEnabled
        prefs[KEY_SB_CATEGORIES] = data.sponsorBlockCategories.map { it.rawValue }.toSet()
        prefs[KEY_SB_TOAST] = data.showSponsorSkipToast
        prefs[KEY_SUBTITLES] = data.subtitlesEnabled
        prefs[KEY_APPEARANCE] = data.appearanceMode.rawValue
        prefs[KEY_PURE_BLACK] = data.pureBlackDarkMode
        prefs[KEY_HOME_LAYOUT] = data.homeLayout.rawValue
        prefs[KEY_DEFAULT_SPEED] = data.defaultSpeed.value
        prefs[KEY_SEEK_INTERVAL] = data.seekInterval.seconds
        prefs[KEY_AUTO_PIP] = data.autoPiP
        prefs[KEY_OFFLINE_QUALITY] = data.defaultOfflineQuality.rawValue
        prefs[KEY_RECENT_SEARCHES] = json.encodeToString(data.recentSearches)
        prefs[KEY_RECENT_MUSIC_SEARCHES] = json.encodeToString(data.recentMusicSearches)
        prefs[KEY_MUSIC_SB] = data.musicSponsorBlockEnabled
        prefs[KEY_SYNC_WATCH_HISTORY] = data.syncYouTubeWatchHistory
        prefs[KEY_DOWNLOAD_LIKED_WIFI] = data.downloadLikedMusicOnWiFi
    }

    private fun decodeStringList(raw: String?): List<String> =
        if (raw.isNullOrEmpty()) emptyList() else runCatching { json.decodeFromString<List<String>>(raw) }.getOrDefault(emptyList())

    companion object {
        private val KEY_MAX_HEIGHT = intPreferencesKey("playback.maxHeight")
        private val KEY_FORCE_WEB = booleanPreferencesKey("playback.forceWeb")
        private val KEY_SB_ENABLED = booleanPreferencesKey("playback.sponsorBlockEnabled")
        private val KEY_SB_CATEGORIES = stringSetPreferencesKey("playback.sponsorBlockCategories")
        private val KEY_SB_TOAST = booleanPreferencesKey("playback.showSponsorSkipToast")
        private val KEY_SUBTITLES = booleanPreferencesKey("playback.subtitlesEnabled")
        private val KEY_APPEARANCE = stringPreferencesKey("ui.appearanceMode")
        private val KEY_PURE_BLACK = booleanPreferencesKey("ui.pureBlackDarkMode")
        private val KEY_HOME_LAYOUT = stringPreferencesKey("ui.homeLayout")
        private val KEY_DEFAULT_SPEED = floatPreferencesKey("playback.defaultSpeed")
        private val KEY_SEEK_INTERVAL = intPreferencesKey("playback.seekInterval")
        private val KEY_AUTO_PIP = booleanPreferencesKey("playback.autoPiP")
        private val KEY_OFFLINE_QUALITY = stringPreferencesKey("offline.defaultQuality")
        private val KEY_RECENT_SEARCHES = stringPreferencesKey("search.recentQueries")
        private val KEY_RECENT_MUSIC_SEARCHES = stringPreferencesKey("music.recentQueries")
        private val KEY_MUSIC_SB = booleanPreferencesKey("music.sponsorBlockEnabled")
        private val KEY_SYNC_WATCH_HISTORY = booleanPreferencesKey("youtube.syncWatchHistory")
        private val KEY_DOWNLOAD_LIKED_WIFI = booleanPreferencesKey("music.downloadLikedOnWiFi")
    }
}
