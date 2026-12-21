package org.titube.playerui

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
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AddToQueue
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.FastForward
import androidx.compose.material.icons.filled.FastRewind
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.PowerSettingsNew
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.filled.Tv
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import org.titube.core.PlaybackDurationFormat
import org.titube.core.PlaybackSettingsData
import org.titube.core.RemoteTVCasting
import org.titube.core.VideoSummary
import org.titube.designsystem.LocalTiTubeColors
import org.titube.designsystem.R
import org.titube.designsystem.TiTubeRadius

@Composable
fun TVSessionView(
    caster: RemoteTVCasting,
    settings: PlaybackSettingsData,
    videosToSend: List<VideoSummary> = emptyList(),
    startSeconds: Double = 0.0,
    onSentAndDismiss: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val colors = LocalTiTubeColors.current
    val tvState by caster.state.collectAsState()
    val scope = rememberCoroutineScope()

    var manualInput by remember(tvState.manualAddress) { mutableStateOf(tvState.manualAddress) }
    var tokenInput by remember(tvState.authToken) { mutableStateOf(tvState.authToken) }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        // Send-to-TV Action Card when opened for specific video(s)
        if (videosToSend.isNotEmpty()) {
            item(key = "send_videos") {
                Surface(shape = RoundedCornerShape(TiTubeRadius.card), color = colors.surface) {
                    Column(modifier = Modifier.fillMaxWidth().padding(14.dp)) {
                        val first = videosToSend.first()
                        Text(
                            text = if (videosToSend.size == 1) first.title.ifEmpty { first.id } else "${first.title} (+${videosToSend.size - 1})",
                            style = MaterialTheme.typography.titleSmall,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Spacer(Modifier.height(10.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                            Button(
                                enabled = tvState.isReachable && !tvState.isSending,
                                onClick = {
                                    scope.launch {
                                        val ok = caster.play(
                                            video = first,
                                            startSeconds = startSeconds,
                                            maxHeight = settings.maxHeight,
                                            sponsorBlock = settings.sponsorBlockEnabled,
                                        )
                                        if (ok) {
                                            for (extra in videosToSend.drop(1)) {
                                                caster.enqueue(extra, settings.maxHeight, settings.sponsorBlockEnabled)
                                            }
                                            onSentAndDismiss?.invoke()
                                        }
                                    }
                                },
                                modifier = Modifier.weight(1f),
                            ) {
                                Icon(Icons.Filled.PlayArrow, contentDescription = null)
                                Spacer(Modifier.width(6.dp))
                                Text(stringResource(R.string.tv_play_on_tv))
                            }
                            OutlinedButton(
                                enabled = tvState.isReachable && !tvState.isSending,
                                onClick = {
                                    scope.launch {
                                        for (v in videosToSend) {
                                            caster.enqueue(v, settings.maxHeight, settings.sponsorBlockEnabled)
                                        }
                                        onSentAndDismiss?.invoke()
                                    }
                                },
                                modifier = Modifier.weight(1f),
                            ) {
                                Icon(Icons.Filled.AddToQueue, contentDescription = null)
                                Spacer(Modifier.width(6.dp))
                                Text(stringResource(R.string.tv_queue_on_tv))
                            }
                        }
                    }
                }
            }
        }

        // Live Remote Control Card
        val status = tvState.status
        if (tvState.isReachable && status != null) {
            item(key = "live_remote") {
                Surface(shape = RoundedCornerShape(TiTubeRadius.card), color = colors.surface) {
                    Column(modifier = Modifier.fillMaxWidth().padding(16.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Filled.Tv, contentDescription = null, tint = colors.accent)
                            Spacer(Modifier.width(8.dp))
                            Column(modifier = Modifier.weight(1f)) {
                                Text(status.deviceName, style = MaterialTheme.typography.titleMedium)
                                Text(
                                    text = if (status.isActive) status.title.ifEmpty { status.videoID.orEmpty() } else stringResource(R.string.tv_connected),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            IconButton(onClick = { scope.launch { caster.powerOn() } }) {
                                Icon(Icons.Filled.PowerSettingsNew, contentDescription = stringResource(R.string.tv_power_on), tint = colors.accent)
                            }
                        }

                        if (status.isActive) {
                            Spacer(Modifier.height(10.dp))
                            val dur = status.duration.coerceAtLeast(0.0)
                            val frac = if (dur > 0.0) (status.position / dur).toFloat().coerceIn(0f, 1f) else 0f
                            var seekOverride by remember { mutableStateOf<Float?>(null) }

                            Slider(
                                value = seekOverride ?: frac,
                                onValueChange = { seekOverride = it },
                                onValueChangeFinished = {
                                    val target = seekOverride?.let { it * dur }
                                    seekOverride = null
                                    if (target != null) scope.launch { caster.seekTo(target) }
                                },
                                colors = SliderDefaults.colors(thumbColor = colors.accent, activeTrackColor = colors.accent),
                            )
                            Row(modifier = Modifier.fillMaxWidth()) {
                                Text(PlaybackDurationFormat.clock(status.position), style = MaterialTheme.typography.labelSmall)
                                Spacer(Modifier.weight(1f))
                                Text(PlaybackDurationFormat.clock(dur), style = MaterialTheme.typography.labelSmall)
                            }

                            Spacer(Modifier.height(8.dp))
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceEvenly,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                IconButton(onClick = { scope.launch { caster.seekDelta(-15.0) } }) {
                                    Icon(Icons.Filled.FastRewind, contentDescription = null)
                                }
                                Button(onClick = { scope.launch { caster.togglePlayPause() } }) {
                                    Icon(
                                        imageVector = if (status.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                                        contentDescription = null,
                                    )
                                }
                                IconButton(onClick = { scope.launch { caster.seekDelta(15.0) } }) {
                                    Icon(Icons.Filled.FastForward, contentDescription = null)
                                }
                                IconButton(
                                    onClick = { scope.launch { caster.next() } },
                                    enabled = !status.queue.isNullOrEmpty(),
                                ) {
                                    Icon(Icons.Filled.SkipNext, contentDescription = null)
                                }
                                IconButton(onClick = { scope.launch { caster.stop() } }) {
                                    Icon(Icons.Filled.Stop, contentDescription = stringResource(R.string.tv_stop_playback))
                                }
                            }
                        }

                        // Volume Row
                        Spacer(Modifier.height(8.dp))
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            IconButton(onClick = { scope.launch { caster.setMuted(!status.muted) } }) {
                                Icon(
                                    imageVector = if (status.muted) Icons.AutoMirrored.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeUp,
                                    contentDescription = stringResource(R.string.tv_volume),
                                )
                            }
                            var volOverride by remember { mutableStateOf<Float?>(null) }
                            Slider(
                                value = volOverride ?: status.volume.toFloat().coerceIn(0f, 1f),
                                onValueChange = { volOverride = it },
                                onValueChangeFinished = {
                                    val target = volOverride?.toDouble()
                                    volOverride = null
                                    if (target != null) scope.launch { caster.setVolume(target) }
                                },
                                modifier = Modifier.weight(1f),
                                colors = SliderDefaults.colors(thumbColor = colors.accent, activeTrackColor = colors.accent),
                            )
                        }

                        // TV Power Buttons
                        Spacer(Modifier.height(6.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            OutlinedButton(onClick = { scope.launch { caster.powerOn() } }, modifier = Modifier.weight(1f)) {
                                Text(stringResource(R.string.tv_power_on))
                            }
                            OutlinedButton(onClick = { scope.launch { caster.powerOff() } }, modifier = Modifier.weight(1f)) {
                                Text(stringResource(R.string.tv_power_off))
                            }
                        }
                    }
                }
            }

            // TV Queue
            val tvQueue = status.queue.orEmpty()
            if (tvQueue.isNotEmpty()) {
                item(key = "queue_header") {
                    Text(stringResource(R.string.tv_up_next), style = MaterialTheme.typography.titleSmall)
                }
                itemsIndexed(tvQueue, key = { idx, item -> "tvq_${idx}_${item.videoID}" }) { idx, item ->
                    Surface(shape = RoundedCornerShape(TiTubeRadius.control), color = colors.surface) {
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text("${idx + 1}.", style = MaterialTheme.typography.labelMedium, color = colors.accent)
                            Spacer(Modifier.width(10.dp))
                            Text(
                                text = item.title.ifEmpty { item.videoID },
                                style = MaterialTheme.typography.bodyMedium,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
            }
        }

        // Discovered Receivers Section
        item(key = "devices_header") {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text(stringResource(R.string.tv_devices), style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
                if (tvState.isDiscovering) {
                    CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = colors.accent)
                    Spacer(Modifier.width(8.dp))
                }
                IconButton(onClick = { scope.launch { caster.retryConnection() } }) {
                    Icon(Icons.Filled.Refresh, contentDescription = stringResource(R.string.action_reload))
                }
            }
        }

        if (tvState.devices.isEmpty()) {
            item(key = "no_devices") {
                Text(
                    text = stringResource(R.string.tv_no_devices),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        } else {
            itemsIndexed(tvState.devices, key = { _, d -> d.id }) { _, device ->
                val selected = tvState.selectedDevice?.id == device.id
                Surface(
                    shape = RoundedCornerShape(TiTubeRadius.control),
                    color = if (selected) colors.accentTint else colors.surface,
                    modifier = Modifier.fillMaxWidth().clickable { caster.selectDevice(device) },
                ) {
                    Row(
                        modifier = Modifier.padding(14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(Icons.Filled.Tv, contentDescription = null, tint = if (selected) colors.accent else MaterialTheme.colorScheme.onSurface)
                        Spacer(Modifier.width(12.dp))
                        Column(modifier = Modifier.weight(1f)) {
                            Text(device.name, style = MaterialTheme.typography.titleSmall, fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium)
                            Text(device.addressDisplay, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        if (selected && tvState.isReachable) {
                            Icon(Icons.Filled.CheckCircle, contentDescription = null, tint = colors.accent)
                        }
                    }
                }
            }
        }

        // Manual Address & Optional Token Card
        item(key = "manual_config") {
            Surface(shape = RoundedCornerShape(TiTubeRadius.card), color = colors.surface) {
                Column(modifier = Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(stringResource(R.string.tv_manual_address), style = MaterialTheme.typography.titleSmall)
                    OutlinedTextField(
                        value = manualInput,
                        onValueChange = { manualInput = it },
                        placeholder = { Text(stringResource(R.string.tv_manual_hint)) },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    OutlinedTextField(
                        value = tokenInput,
                        onValueChange = {
                            tokenInput = it
                            caster.setAuthToken(it)
                        },
                        placeholder = { Text(stringResource(R.string.tv_auth_token)) },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    tvState.manualAddressError?.let { err ->
                        Text(err, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                    }
                    tvState.lastError?.takeIf { !tvState.isReachable }?.let { err ->
                        Text(err, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                    }
                    Button(
                        enabled = !tvState.isConnecting,
                        onClick = { scope.launch { caster.setManualAddress(manualInput) } },
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Text(stringResource(R.string.tv_connect))
                    }
                }
            }
        }
    }
}
