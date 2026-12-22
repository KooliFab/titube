package org.titube.feature

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Tv
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import org.titube.core.AppearanceMode
import org.titube.core.HomeLayoutStyle
import org.titube.core.LibraryStore
import org.titube.core.OfflineLibrary
import org.titube.core.OfflineQuality
import org.titube.core.PlaybackDurationFormat
import org.titube.core.PlaybackSettingsStore
import org.titube.core.PlaybackSpeed
import org.titube.core.RemoteTVCasting
import org.titube.core.SeekInterval
import org.titube.core.SponsorBlockCategory
import org.titube.core.VideoCacheManaging
import org.titube.designsystem.ArtworkCacheManager
import org.titube.designsystem.LocalTiTubeColors
import org.titube.designsystem.R
import org.titube.designsystem.TiTubeRadius

data class AccountUiCallbacks(
    val isConfigured: Boolean,
    val isSignedIn: Boolean,
    val isBusy: Boolean,
    val channelName: String?,
    val errorMessage: String?,
    val onConnect: () -> Unit,
    val onSyncNow: () -> Unit,
    val onImportMusic: () -> Unit,
    val onDisconnect: () -> Unit,
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(
    settingsStore: PlaybackSettingsStore,
    library: LibraryStore,
    offline: OfflineLibrary?,
    remoteTV: RemoteTVCasting?,
    videoCache: VideoCacheManaging?,
    accountCallbacks: AccountUiCallbacks?,
    versionLabel: String,
    onBack: () -> Unit,
    onOpenMusicManager: () -> Unit,
    onOpenTvSettings: () -> Unit,
    onOpenSubscribedChannels: () -> Unit,
    onOpenSubscriptionsFeed: () -> Unit,
) {
    val context = LocalContext.current
    val colors = LocalTiTubeColors.current
    val scope = rememberCoroutineScope()

    val settings by settingsStore.settings.collectAsState()
    val subscriptions by library.subscriptions.collectAsState()
    val history by library.watchHistory.collectAsState()
    val offlineState = offline?.state?.collectAsState()?.value
    val tvState = remoteTV?.state?.collectAsState()?.value

    var thumbCacheBytes by remember { mutableLongStateOf(ArtworkCacheManager.diskUsageBytes(context)) }
    var videoCacheBytes by remember { mutableLongStateOf(videoCache?.diskUsageBytes() ?: 0L) }
    var importStatus by remember { mutableStateOf<String?>(null) }
    var showClearHistoryConfirm by remember { mutableStateOf(false) }

    val csvLauncher = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri: Uri? ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            runCatching {
                val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
                    ?: error("Unable to read selected file")
                library.importTakeoutCsv(bytes)
            }.onSuccess { count ->
                importStatus = context.getString(R.string.settings_import_success, count)
            }.onFailure { err ->
                importStatus = err.localizedMessage ?: "Import failed"
            }
        }
    }

    Column(modifier = Modifier.fillMaxSize()) {
        TopAppBar(
            colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.canvas),
            navigationIcon = {
                IconButton(onClick = onBack) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.action_back))
                }
            },
            title = { Text(stringResource(R.string.nav_settings)) },
        )

        LazyColumn(
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            // Appearance
            item(key = "appearance") {
                SettingsCard(title = stringResource(R.string.settings_appearance)) {
                    SettingsPickerRow(
                        label = stringResource(R.string.settings_theme),
                        currentValue = when (settings.appearanceMode) {
                            AppearanceMode.SYSTEM -> stringResource(R.string.settings_theme_system)
                            AppearanceMode.LIGHT -> stringResource(R.string.settings_theme_light)
                            AppearanceMode.DARK -> stringResource(R.string.settings_theme_dark)
                        },
                        options = AppearanceMode.entries.map { mode ->
                            mode to when (mode) {
                                AppearanceMode.SYSTEM -> stringResource(R.string.settings_theme_system)
                                AppearanceMode.LIGHT -> stringResource(R.string.settings_theme_light)
                                AppearanceMode.DARK -> stringResource(R.string.settings_theme_dark)
                            }
                        },
                        onSelect = { mode -> scope.launch { settingsStore.update { it.copy(appearanceMode = mode) } } },
                    )
                    HorizontalDivider(color = colors.hairline)
                    SettingsToggleRow(
                        title = stringResource(R.string.settings_pure_black),
                        subtitle = stringResource(R.string.settings_pure_black_desc),
                        checked = settings.pureBlackDarkMode,
                        onCheckedChange = { v -> scope.launch { settingsStore.update { it.copy(pureBlackDarkMode = v) } } },
                    )
                    HorizontalDivider(color = colors.hairline)
                    SettingsPickerRow(
                        label = stringResource(R.string.settings_home_layout),
                        currentValue = when (settings.homeLayout) {
                            HomeLayoutStyle.CARDS -> stringResource(R.string.settings_layout_cards)
                            HomeLayoutStyle.COMPACT -> stringResource(R.string.settings_layout_compact)
                        },
                        options = HomeLayoutStyle.entries.map { layout ->
                            layout to when (layout) {
                                HomeLayoutStyle.CARDS -> stringResource(R.string.settings_layout_cards)
                                HomeLayoutStyle.COMPACT -> stringResource(R.string.settings_layout_compact)
                            }
                        },
                        onSelect = { layout -> scope.launch { settingsStore.update { it.copy(homeLayout = layout) } } },
                    )
                }
            }

            // Playback
            item(key = "playback") {
                SettingsCard(title = stringResource(R.string.settings_playback)) {
                    val heights = listOf(360, 480, 720, 1080, 1440, 2160)
                    SettingsPickerRow(
                        label = stringResource(R.string.settings_max_resolution),
                        currentValue = "${settings.maxHeight}p",
                        options = heights.map { it to "${it}p" },
                        onSelect = { h -> scope.launch { settingsStore.update { it.copy(maxHeight = h) } } },
                    )
                    HorizontalDivider(color = colors.hairline)
                    SettingsPickerRow(
                        label = stringResource(R.string.settings_default_speed),
                        currentValue = settings.defaultSpeed.label,
                        options = PlaybackSpeed.entries.map { it to it.label },
                        onSelect = { spd -> scope.launch { settingsStore.update { it.copy(defaultSpeed = spd) } } },
                    )
                    HorizontalDivider(color = colors.hairline)
                    SettingsPickerRow(
                        label = stringResource(R.string.settings_seek_interval),
                        currentValue = settings.seekInterval.label,
                        options = SeekInterval.entries.map { it to it.label },
                        onSelect = { interval -> scope.launch { settingsStore.update { it.copy(seekInterval = interval) } } },
                    )
                    HorizontalDivider(color = colors.hairline)
                    SettingsToggleRow(
                        title = stringResource(R.string.settings_auto_pip),
                        checked = settings.autoPiP,
                        onCheckedChange = { v -> scope.launch { settingsStore.update { it.copy(autoPiP = v) } } },
                    )
                    HorizontalDivider(color = colors.hairline)
                    SettingsToggleRow(
                        title = stringResource(R.string.settings_subtitles),
                        checked = settings.subtitlesEnabled,
                        onCheckedChange = { v -> scope.launch { settingsStore.update { it.copy(subtitlesEnabled = v) } } },
                    )
                }
            }

            // TiTube TV
            if (remoteTV != null) {
                item(key = "titube_tv") {
                    SettingsCard(title = stringResource(R.string.tv_title)) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(onClick = onOpenTvSettings)
                                .padding(horizontal = 14.dp, vertical = 14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Icon(Icons.Filled.Tv, contentDescription = null, tint = colors.accent)
                            Spacer(Modifier.width(12.dp))
                            Column(modifier = Modifier.weight(1f)) {
                                Text(tvState?.selectedDevice?.name ?: stringResource(R.string.tv_title), style = MaterialTheme.typography.titleSmall)
                                Text(
                                    text = if (tvState?.isReachable == true) {
                                        stringResource(R.string.tv_connected)
                                    } else {
                                        stringResource(R.string.tv_disconnected)
                                    },
                                    style = MaterialTheme.typography.bodySmall,
                                    color = if (tvState?.isReachable == true) colors.accent else MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                            Icon(Icons.Filled.ChevronRight, contentDescription = null)
                        }
                    }
                }
            }

            // SponsorBlock
            item(key = "sponsorblock") {
                SettingsCard(title = stringResource(R.string.settings_sponsorblock)) {
                    SettingsToggleRow(
                        title = stringResource(R.string.settings_sb_skip),
                        checked = settings.sponsorBlockEnabled,
                        onCheckedChange = { v -> scope.launch { settingsStore.update { it.copy(sponsorBlockEnabled = v) } } },
                    )
                    if (settings.sponsorBlockEnabled) {
                        HorizontalDivider(color = colors.hairline)
                        for (cat in SponsorBlockCategory.entries) {
                            val enabled = cat in settings.sponsorBlockCategories
                            SettingsToggleRow(
                                title = sponsorCategoryTitle(cat),
                                checked = enabled,
                                onCheckedChange = { checked ->
                                    scope.launch {
                                        settingsStore.update { cur ->
                                            val next = if (checked) cur.sponsorBlockCategories + cat else cur.sponsorBlockCategories - cat
                                            cur.copy(sponsorBlockCategories = next)
                                        }
                                    }
                                },
                            )
                            HorizontalDivider(color = colors.hairline)
                        }
                        SettingsToggleRow(
                            title = stringResource(R.string.settings_sb_toast),
                            checked = settings.showSponsorSkipToast,
                            onCheckedChange = { v -> scope.launch { settingsStore.update { it.copy(showSponsorSkipToast = v) } } },
                        )
                        HorizontalDivider(color = colors.hairline)
                        SettingsToggleRow(
                            title = stringResource(R.string.settings_sb_music),
                            checked = settings.musicSponsorBlockEnabled,
                            onCheckedChange = { v -> scope.launch { settingsStore.update { it.copy(musicSponsorBlockEnabled = v) } } },
                        )
                    }
                }
            }

            // Account & Sync
            item(key = "account") {
                SettingsCard(title = stringResource(R.string.settings_account)) {
                    if (accountCallbacks != null) {
                        Column(modifier = Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            if (!accountCallbacks.isConfigured) {
                                Text(
                                    text = stringResource(R.string.settings_oauth_unconfigured),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            } else if (accountCallbacks.isSignedIn) {
                                accountCallbacks.channelName?.let {
                                    Text(it, style = MaterialTheme.typography.titleSmall, color = colors.accent)
                                }
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Button(onClick = accountCallbacks.onSyncNow, enabled = !accountCallbacks.isBusy) {
                                        Text(stringResource(R.string.settings_sync_now))
                                    }
                                    OutlinedButton(onClick = accountCallbacks.onDisconnect, enabled = !accountCallbacks.isBusy) {
                                        Text(stringResource(R.string.settings_disconnect_google))
                                    }
                                }
                                OutlinedButton(onClick = accountCallbacks.onImportMusic, enabled = !accountCallbacks.isBusy, modifier = Modifier.fillMaxWidth()) {
                                    Text(stringResource(R.string.settings_import_music))
                                }
                            } else {
                                Button(onClick = accountCallbacks.onConnect, enabled = !accountCallbacks.isBusy, modifier = Modifier.fillMaxWidth()) {
                                    Text(stringResource(R.string.settings_connect_google))
                                }
                            }
                            accountCallbacks.errorMessage?.let { err ->
                                Text(err, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                            }
                        }
                        HorizontalDivider(color = colors.hairline)
                    }
                    SettingsToggleRow(
                        title = stringResource(R.string.settings_sync_history),
                        subtitle = stringResource(R.string.settings_sync_history_desc),
                        checked = settings.syncYouTubeWatchHistory,
                        onCheckedChange = { v -> scope.launch { settingsStore.update { it.copy(syncYouTubeWatchHistory = v) } } },
                    )
                }
            }

            // Subscriptions & CSV
            item(key = "subscriptions") {
                SettingsCard(title = stringResource(R.string.settings_subscriptions)) {
                    SettingsNavRow(
                        title = stringResource(R.string.settings_subscribed_channels),
                        trailing = "${subscriptions.size}",
                        onClick = onOpenSubscribedChannels,
                    )
                    if (subscriptions.isNotEmpty()) {
                        HorizontalDivider(color = colors.hairline)
                        SettingsNavRow(
                            title = stringResource(R.string.settings_subscriptions_feed),
                            onClick = onOpenSubscriptionsFeed,
                        )
                    }
                    HorizontalDivider(color = colors.hairline)
                    SettingsNavRow(
                        title = stringResource(R.string.settings_import_csv),
                        subtitle = importStatus ?: stringResource(R.string.settings_import_csv_desc),
                        onClick = { csvLauncher.launch(arrayOf("text/csv", "text/comma-separated-values", "text/plain", "*/*")) },
                    )
                }
            }

            // Offline & Storage
            item(key = "storage") {
                SettingsCard(title = stringResource(R.string.settings_offline_storage)) {
                    SettingsPickerRow(
                        label = stringResource(R.string.settings_offline_quality),
                        currentValue = settings.defaultOfflineQuality.shortLabel,
                        options = OfflineQuality.entries.map { it to it.shortLabel },
                        onSelect = { q -> scope.launch { settingsStore.update { it.copy(defaultOfflineQuality = q) } } },
                    )
                    if (offline != null) {
                        HorizontalDivider(color = colors.hairline)
                        SettingsToggleRow(
                            title = stringResource(R.string.settings_download_liked_wifi),
                            subtitle = stringResource(R.string.settings_download_liked_wifi_desc),
                            checked = settings.downloadLikedMusicOnWiFi,
                            onCheckedChange = { v -> scope.launch { settingsStore.update { it.copy(downloadLikedMusicOnWiFi = v) } } },
                        )
                        HorizontalDivider(color = colors.hairline)
                        SettingsNavRow(
                            title = stringResource(R.string.music_manage_downloads),
                            trailing = trackCount(offlineState?.musicDownloads.orEmpty().size),
                            onClick = onOpenMusicManager,
                        )
                        SettingsInfoRow(
                            title = stringResource(R.string.settings_offline_videos),
                            value = PlaybackDurationFormat.formatBytes(offlineState?.totalBytes ?: 0L),
                        )
                    }
                    HorizontalDivider(color = colors.hairline)
                    SettingsNavRow(
                        title = stringResource(R.string.settings_clear_thumbnail_cache),
                        trailing = PlaybackDurationFormat.formatBytes(thumbCacheBytes),
                        onClick = {
                            ArtworkCacheManager.clearAll(context)
                            thumbCacheBytes = ArtworkCacheManager.diskUsageBytes(context)
                        },
                    )
                    if (videoCache != null) {
                        HorizontalDivider(color = colors.hairline)
                        SettingsNavRow(
                            title = stringResource(R.string.settings_clear_tab_video_cache),
                            trailing = PlaybackDurationFormat.formatBytes(videoCacheBytes),
                            onClick = {
                                videoCache.clearAll()
                                videoCacheBytes = videoCache.diskUsageBytes()
                            },
                        )
                    }
                    if (history.isNotEmpty()) {
                        HorizontalDivider(color = colors.hairline)
                        TextButton(
                            onClick = { showClearHistoryConfirm = true },
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 6.dp),
                        ) {
                            Text(
                                text = stringResource(R.string.settings_clear_watch_history),
                                color = MaterialTheme.colorScheme.error,
                            )
                        }
                    }
                }
            }

            // Advanced & About
            item(key = "advanced") {
                SettingsCard(title = stringResource(R.string.settings_advanced)) {
                    SettingsToggleRow(
                        title = stringResource(R.string.settings_force_web),
                        subtitle = stringResource(R.string.settings_force_web_desc),
                        checked = settings.forceWeb,
                        onCheckedChange = { v -> scope.launch { settingsStore.update { it.copy(forceWeb = v) } } },
                    )
                    HorizontalDivider(color = colors.hairline)
                    SettingsInfoRow(title = stringResource(R.string.settings_version), value = versionLabel)
                    HorizontalDivider(color = colors.hairline)
                    SettingsInfoRow(title = stringResource(R.string.settings_about), value = stringResource(R.string.settings_storage_local))
                }
            }
        }
    }

    if (showClearHistoryConfirm) {
        AlertDialog(
            onDismissRequest = { showClearHistoryConfirm = false },
            title = { Text(stringResource(R.string.library_clear_history_confirm)) },
            text = { Text(stringResource(R.string.library_clear_history_desc)) },
            confirmButton = {
                TextButton(onClick = {
                    scope.launch { library.clearHistory() }
                    showClearHistoryConfirm = false
                }) {
                    Text(stringResource(R.string.action_clear), color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { showClearHistoryConfirm = false }) {
                    Text(stringResource(R.string.action_cancel))
                }
            },
        )
    }
}

@Composable
private fun SettingsCard(title: String, content: @Composable () -> Unit) {
    val colors = LocalTiTubeColors.current
    Column {
        Text(
            text = title,
            style = MaterialTheme.typography.labelMedium,
            color = colors.accent,
            modifier = Modifier.padding(start = 6.dp, bottom = 6.dp),
        )
        Surface(shape = RoundedCornerShape(TiTubeRadius.card), color = colors.surface) {
            Column(modifier = Modifier.fillMaxWidth()) {
                content()
            }
        }
    }
}

@Composable
private fun SettingsToggleRow(
    title: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    subtitle: String? = null,
) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.bodyLarge)
            if (subtitle != null) {
                Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        Spacer(Modifier.width(10.dp))
        Switch(checked = checked, onCheckedChange = onCheckedChange)
    }
}

@Composable
private fun <T> SettingsPickerRow(
    label: String,
    currentValue: String,
    options: List<Pair<T, String>>,
    onSelect: (T) -> Unit,
) {
    var expanded by remember { mutableStateOf(false) }
    val colors = LocalTiTubeColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable { expanded = true }
            .padding(horizontal = 14.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
        Text(currentValue, style = MaterialTheme.typography.bodyMedium, color = colors.accent)
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            for ((value, text) in options) {
                DropdownMenuItem(
                    text = { Text(text) },
                    onClick = {
                        expanded = false
                        onSelect(value)
                    },
                )
            }
        }
    }
}

@Composable
private fun SettingsNavRow(
    title: String,
    onClick: () -> Unit,
    subtitle: String? = null,
    trailing: String? = null,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.bodyLarge)
            if (subtitle != null) {
                Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        if (trailing != null) {
            Text(trailing, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.width(4.dp))
        }
        Icon(Icons.Filled.ChevronRight, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun SettingsInfoRow(title: String, value: String) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
        Text(value, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun sponsorCategoryTitle(category: SponsorBlockCategory): String = when (category) {
    SponsorBlockCategory.SPONSOR -> stringResource(R.string.sb_sponsor)
    SponsorBlockCategory.SELF_PROMO -> stringResource(R.string.sb_selfpromo)
    SponsorBlockCategory.INTRO -> stringResource(R.string.sb_intro)
    SponsorBlockCategory.OUTRO -> stringResource(R.string.sb_outro)
    SponsorBlockCategory.MUSIC_OFFTOPIC -> stringResource(R.string.sb_music_offtopic)
}
