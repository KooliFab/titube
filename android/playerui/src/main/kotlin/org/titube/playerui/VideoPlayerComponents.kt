package org.titube.playerui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ClosedCaption
import androidx.compose.material.icons.filled.ClosedCaptionOff
import androidx.compose.material.icons.filled.FastForward
import androidx.compose.material.icons.filled.FastRewind
import androidx.compose.material.icons.filled.FitScreen
import androidx.compose.material.icons.filled.Fullscreen
import androidx.compose.material.icons.filled.FullscreenExit
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PictureInPictureAlt
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Replay
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material.icons.filled.Tv
import androidx.compose.material.icons.filled.ZoomOutMap
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import kotlinx.coroutines.delay
import org.titube.core.PlaybackDurationFormat
import org.titube.core.PlaybackSpeed
import org.titube.core.PlaybackState
import org.titube.core.PlayerControlling
import org.titube.core.PlayerPresentation
import org.titube.core.QuickAudioTracks
import org.titube.core.SeekInterval
import org.titube.core.SponsorBlockCategory
import org.titube.core.VideoTab
import org.titube.designsystem.LocalTiTubeColors
import org.titube.designsystem.R
import org.titube.designsystem.TiTubePalette
import kotlin.math.abs
import kotlin.math.roundToInt

@Composable
fun VideoHUDOverlay(
    player: PlayerControlling,
    state: PlaybackState,
    seekInterval: SeekInterval,
    isFullscreen: Boolean,
    zoomToFill: Boolean,
    showPiPButton: Boolean,
    hasTvReceiver: Boolean,
    onToggleFullscreen: () -> Unit,
    onToggleZoom: () -> Unit,
    onEnterPiP: () -> Unit,
    onOpenTvSheet: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = LocalTiTubeColors.current
    var controlsVisible by remember { mutableStateOf(true) }
    var interactionNonce by remember { mutableLongStateOf(0L) }
    var viewportWidthPx by remember { mutableFloatStateOf(1f) }

    var seekBurstLabel by remember { mutableStateOf<String?>(null) }
    var dragScrubTarget by remember { mutableStateOf<Double?>(null) }
    var dragScrubDelta by remember { mutableStateOf(0.0) }
    var showSettingsMenu by remember { mutableStateOf(false) }

    val standbyTab: VideoTab? = state.standbyTab
    val isStandby = standbyTab != null
    val video = state.expandedVideo

    // Auto-hide controls after 4 seconds while playing.
    LaunchedEffect(controlsVisible, state.isPlaying, interactionNonce, showSettingsMenu, isStandby) {
        if (controlsVisible && state.isPlaying && !showSettingsMenu && !isStandby) {
            delay(4000L)
            controlsVisible = false
        }
    }

    LaunchedEffect(seekBurstLabel) {
        if (seekBurstLabel != null) {
            delay(750L)
            seekBurstLabel = null
        }
    }

    Box(
        modifier = modifier
            .onSizeChanged { viewportWidthPx = it.width.coerceAtLeast(1).toFloat() }
            .pointerInput(isStandby, state.durationSeconds, seekInterval) {
                detectTapGestures(
                    onTap = {
                        controlsVisible = !controlsVisible
                        interactionNonce++
                    },
                    onDoubleTap = { offset ->
                        if (isStandby || state.durationSeconds <= 0.0) return@detectTapGestures
                        val isForward = offset.x >= viewportWidthPx / 2f
                        val delta = if (isForward) seekInterval.seconds.toDouble() else -seekInterval.seconds.toDouble()
                        val target = (state.positionSeconds + delta).coerceIn(0.0, state.durationSeconds)
                        player.seekTo(target)
                        seekBurstLabel = if (isForward) "+${seekInterval.seconds}s" else "-${seekInterval.seconds}s"
                        interactionNonce++
                    },
                    onLongPress = {
                        if (!isStandby) player.setTemporaryBoost(true)
                    },
                    onPress = {
                        tryAwaitRelease()
                        if (state.isTemporaryBoostActive) player.setTemporaryBoost(false)
                    },
                )
            }
            .pointerInput(isStandby, state.durationSeconds) {
                var originSec = 0.0
                var accumulatedPx = 0f
                detectHorizontalDragGestures(
                    onDragStart = {
                        if (isStandby || state.durationSeconds <= 0.0) return@detectHorizontalDragGestures
                        originSec = state.positionSeconds.coerceIn(0.0, state.durationSeconds)
                        accumulatedPx = 0f
                        player.beginScrubPreview()
                    },
                    onHorizontalDrag = { _, dragAmount ->
                        if (isStandby || state.durationSeconds <= 0.0) return@detectHorizontalDragGestures
                        accumulatedPx += dragAmount
                        val span = minOf(state.durationSeconds, 180.0)
                        val deltaSec = (accumulatedPx / viewportWidthPx) * span
                        val target = (originSec + deltaSec).coerceIn(0.0, state.durationSeconds)
                        dragScrubTarget = target
                        dragScrubDelta = target - originSec
                        player.updateScrubPreview(target)
                    },
                    onDragEnd = {
                        val target = dragScrubTarget
                        dragScrubTarget = null
                        if (target != null && abs(target - originSec) >= 1.0) {
                            player.endScrubPreview(target)
                        } else {
                            player.endScrubPreview(null)
                        }
                    },
                    onDragCancel = {
                        dragScrubTarget = null
                        player.endScrubPreview(null)
                    },
                )
            },
    ) {
        // Standby tab backdrop (previous video continues playing in background).
        if (standbyTab != null) {
            Box(modifier = Modifier.fillMaxSize().background(Color.Black)) {
                standbyTab.video.effectiveThumbnailUrl?.let { url ->
                    AsyncImage(
                        model = url,
                        contentDescription = null,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                }
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(Color.Black.copy(alpha = 0.55f)),
                    contentAlignment = Alignment.Center,
                ) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Surface(
                            shape = RoundedCornerShape(20.dp),
                            color = Color.Black.copy(alpha = 0.7f),
                        ) {
                            Text(
                                text = stringResource(R.string.player_standby_playing),
                                style = MaterialTheme.typography.labelMedium,
                                color = colors.accent,
                                modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
                            )
                        }
                        Spacer(Modifier.height(12.dp))
                        Button(
                            onClick = { player.playSelectedTab() },
                            colors = ButtonDefaults.buttonColors(containerColor = colors.accent),
                        ) {
                            Icon(Icons.Filled.PlayArrow, contentDescription = null)
                            Spacer(Modifier.width(6.dp))
                            Text(stringResource(R.string.player_tap_to_play))
                        }
                    }
                }
            }
        }

        // Loading / Buffering spinner
        if (!isStandby && (state.isLoading || state.isBuffering) && state.playbackError == null) {
            CircularProgressIndicator(
                color = colors.accent,
                modifier = Modifier.align(Alignment.Center).size(42.dp),
            )
        }

        // Playback Error overlay
        if (state.playbackError != null && !isStandby) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color.Black.copy(alpha = 0.72f))
                    .padding(24.dp),
                contentAlignment = Alignment.Center,
            ) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(
                        text = state.playbackError ?: "",
                        color = Color.White,
                        style = MaterialTheme.typography.bodyMedium,
                    )
                    Spacer(Modifier.height(12.dp))
                    Button(onClick = { player.retryPlayback() }) {
                        Icon(Icons.Filled.Replay, contentDescription = null)
                        Spacer(Modifier.width(6.dp))
                        Text(stringResource(R.string.action_retry))
                    }
                }
            }
        }

        // Temporary 2x speed boost pill
        if (state.isTemporaryBoostActive) {
            Surface(
                shape = RoundedCornerShape(18.dp),
                color = Color.Black.copy(alpha = 0.75f),
                modifier = Modifier.align(Alignment.TopCenter).padding(top = 14.dp),
            ) {
                Text(
                    text = stringResource(R.string.player_boost_2x),
                    color = colors.accent,
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
                )
            }
        }

        // Double-tap seek burst badge or horizontal scrub preview
        val gestureText = dragScrubTarget?.let { target ->
            val sign = if (dragScrubDelta >= 0) "+" else "-"
            "${PlaybackDurationFormat.clock(target)}  ($sign${abs(dragScrubDelta).roundToInt()}s)"
        } ?: seekBurstLabel
        if (gestureText != null) {
            Surface(
                shape = RoundedCornerShape(20.dp),
                color = Color.Black.copy(alpha = 0.78f),
                modifier = Modifier.align(Alignment.Center),
            ) {
                Text(
                    text = gestureText,
                    color = Color.White,
                    style = MaterialTheme.typography.titleMedium,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                )
            }
        }

        // SponsorBlock Undo Toast
        state.lastSponsorSkip?.let { skip ->
            Surface(
                shape = RoundedCornerShape(22.dp),
                color = Color.Black.copy(alpha = 0.85f),
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = if (controlsVisible) 66.dp else 16.dp, start = 16.dp, end = 16.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.padding(start = 14.dp, end = 6.dp, top = 4.dp, bottom = 4.dp),
                ) {
                    Text(
                        text = sponsorSkipLabel(skip.category),
                        color = Color.White,
                        style = MaterialTheme.typography.labelMedium,
                    )
                    Spacer(Modifier.width(8.dp))
                    TextButton(onClick = { player.undoLastSponsorSkip() }) {
                        Text(stringResource(R.string.action_undo), color = colors.accent)
                    }
                }
            }
        }

        // Main interactive HUD controls
        AnimatedVisibility(
            visible = controlsVisible && !isStandby && dragScrubTarget == null,
            enter = fadeIn(),
            exit = fadeOut(),
            modifier = Modifier.fillMaxSize(),
        ) {
            Box(modifier = Modifier.fillMaxSize()) {
                // Top scrim & bar
                Row(
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .fillMaxWidth()
                        .background(TiTubePalette.VideoTopScrim)
                        .padding(horizontal = 8.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    IconButton(onClick = {
                        if (isFullscreen) onToggleFullscreen()
                        else player.setPresentation(PlayerPresentation.MINIMIZED)
                    }) {
                        Icon(
                            imageVector = Icons.Filled.KeyboardArrowDown,
                            contentDescription = stringResource(R.string.action_close),
                            tint = Color.White,
                        )
                    }
                    Text(
                        text = video?.title.orEmpty(),
                        color = Color.White,
                        style = MaterialTheme.typography.titleSmall,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )

                    // Quick OG / FR audio track pill
                    val quickAudio = remember(state.audioTracks, state.selectedAudioTrackId) {
                        QuickAudioTracks.resolve(state.audioTracks, state.selectedAudioTrackId)
                    }
                    if (quickAudio != null) {
                        val isFrenchSelected = state.selectedAudioTrackId == quickAudio.french.id
                        Surface(
                            shape = RoundedCornerShape(14.dp),
                            color = Color.Black.copy(alpha = 0.6f),
                            modifier = Modifier
                                .clip(RoundedCornerShape(14.dp))
                                .clickable {
                                    interactionNonce++
                                    val next = if (isFrenchSelected) quickAudio.original else quickAudio.french
                                    player.selectAudioTrack(next.id)
                                },
                        ) {
                            Text(
                                text = stringResource(
                                    if (isFrenchSelected) R.string.player_french_short else R.string.player_original_short
                                ),
                                color = colors.accent,
                                style = MaterialTheme.typography.labelMedium,
                                fontWeight = FontWeight.Bold,
                                modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
                            )
                        }
                    }

                    if (hasTvReceiver) {
                        IconButton(onClick = {
                            interactionNonce++
                            onOpenTvSheet()
                        }) {
                            Icon(Icons.Filled.Tv, contentDescription = stringResource(R.string.tv_title), tint = Color.White)
                        }
                    }

                    if (showPiPButton) {
                        IconButton(onClick = {
                            interactionNonce++
                            onEnterPiP()
                        }) {
                            Icon(
                                Icons.Filled.PictureInPictureAlt,
                                contentDescription = stringResource(R.string.player_pip),
                                tint = Color.White,
                            )
                        }
                    }

                    // Playback Settings overflow
                    Box {
                        IconButton(onClick = { showSettingsMenu = true }) {
                            Icon(
                                Icons.Filled.Settings,
                                contentDescription = stringResource(R.string.nav_settings),
                                tint = Color.White,
                            )
                        }
                        PlaybackSettingsDropdown(
                            expanded = showSettingsMenu,
                            onDismiss = { showSettingsMenu = false },
                            state = state,
                            player = player,
                        )
                    }
                }

                // Center Transport Buttons
                Row(
                    modifier = Modifier.align(Alignment.Center),
                    horizontalArrangement = Arrangement.spacedBy(20.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    val hasPrevTab = player.videoTabs?.currentState?.previousId != null
                    val hasNextTab = player.videoTabs?.currentState?.nextId != null

                    if (hasPrevTab) {
                        IconButton(
                            onClick = { interactionNonce++; player.previousTab() },
                            modifier = Modifier.size(44.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.45f)),
                        ) {
                            Icon(Icons.Filled.SkipPrevious, contentDescription = null, tint = Color.White)
                        }
                    }

                    IconButton(
                        onClick = {
                            interactionNonce++
                            player.seekTo((state.positionSeconds - seekInterval.seconds).coerceAtLeast(0.0))
                        },
                        modifier = Modifier.size(46.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.45f)),
                    ) {
                        Icon(Icons.Filled.FastRewind, contentDescription = null, tint = Color.White)
                    }

                    IconButton(
                        onClick = { interactionNonce++; player.togglePlay() },
                        modifier = Modifier.size(58.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.62f)),
                    ) {
                        Icon(
                            imageVector = if (state.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                            contentDescription = stringResource(if (state.isPlaying) R.string.action_pause else R.string.action_play),
                            tint = Color.White,
                            modifier = Modifier.size(34.dp),
                        )
                    }

                    IconButton(
                        onClick = {
                            interactionNonce++
                            val target = state.positionSeconds + seekInterval.seconds
                            player.seekTo(if (state.durationSeconds > 0) target.coerceAtMost(state.durationSeconds) else target)
                        },
                        modifier = Modifier.size(46.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.45f)),
                    ) {
                        Icon(Icons.Filled.FastForward, contentDescription = null, tint = Color.White)
                    }

                    if (hasNextTab) {
                        IconButton(
                            onClick = { interactionNonce++; player.nextTab() },
                            modifier = Modifier.size(44.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.45f)),
                        ) {
                            Icon(Icons.Filled.SkipNext, contentDescription = null, tint = Color.White)
                        }
                    }
                }

                // Bottom scrim & Scrubber
                Column(
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .fillMaxWidth()
                        .background(TiTubePalette.VideoBottomScrim)
                        .padding(horizontal = 12.dp, vertical = 6.dp),
                ) {
                    val dur = state.durationSeconds.coerceAtLeast(0.0)
                    var sliderOverride by remember { mutableStateOf<Float?>(null) }
                    val sliderValue = sliderOverride ?: if (dur > 0.0) (state.positionSeconds / dur).toFloat().coerceIn(0f, 1f) else 0f

                    Slider(
                        value = sliderValue,
                        onValueChange = { fraction ->
                            interactionNonce++
                            if (sliderOverride == null) player.beginScrubPreview()
                            sliderOverride = fraction
                            if (dur > 0.0) player.updateScrubPreview(fraction * dur)
                        },
                        onValueChangeFinished = {
                            val target = sliderOverride?.let { it * dur }
                            sliderOverride = null
                            player.endScrubPreview(target)
                        },
                        colors = SliderDefaults.colors(
                            thumbColor = colors.accent,
                            activeTrackColor = colors.accent,
                            inactiveTrackColor = Color.White.copy(alpha = 0.30f),
                        ),
                        modifier = Modifier.fillMaxWidth().height(26.dp),
                    )

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        val displayPos = sliderOverride?.let { it * dur } ?: state.positionSeconds
                        Text(
                            text = "${PlaybackDurationFormat.clock(displayPos)} / ${PlaybackDurationFormat.clock(dur)}",
                            color = Color.White,
                            style = MaterialTheme.typography.labelMedium,
                        )
                        Spacer(Modifier.weight(1f))
                        IconButton(onClick = {
                            interactionNonce++
                            player.setSubtitlesEnabled(!state.subtitlesEnabled)
                        }) {
                            Icon(
                                imageVector = if (state.subtitlesEnabled) Icons.Filled.ClosedCaption else Icons.Filled.ClosedCaptionOff,
                                contentDescription = stringResource(R.string.player_subtitles),
                                tint = if (state.subtitlesEnabled) colors.accent else Color.White,
                            )
                        }
                        IconButton(onClick = { interactionNonce++; onToggleZoom() }) {
                            Icon(
                                imageVector = if (zoomToFill) Icons.Filled.FitScreen else Icons.Filled.ZoomOutMap,
                                contentDescription = null,
                                tint = Color.White,
                            )
                        }
                        IconButton(onClick = { interactionNonce++; onToggleFullscreen() }) {
                            Icon(
                                imageVector = if (isFullscreen) Icons.Filled.FullscreenExit else Icons.Filled.Fullscreen,
                                contentDescription = stringResource(R.string.player_fullscreen),
                                tint = Color.White,
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun PlaybackSettingsDropdown(
    expanded: Boolean,
    onDismiss: () -> Unit,
    state: PlaybackState,
    player: PlayerControlling,
) {
    val colors = LocalTiTubeColors.current
    DropdownMenu(expanded = expanded, onDismissRequest = onDismiss) {
        // Speed section
        Text(
            text = stringResource(R.string.player_speed),
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
        )
        for (speed in PlaybackSpeed.entries) {
            val selected = state.speed == speed
            DropdownMenuItem(
                text = {
                    Text(
                        text = speed.label,
                        color = if (selected) colors.accent else MaterialTheme.colorScheme.onSurface,
                        fontWeight = if (selected) FontWeight.Bold else FontWeight.Normal,
                    )
                },
                onClick = {
                    player.setSpeed(speed)
                    onDismiss()
                },
            )
        }

        if (state.audioTracks.size > 1) {
            HorizontalDivider()
            Text(
                text = stringResource(R.string.player_audio_track),
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
            )
            for (track in state.audioTracks) {
                val selected = state.selectedAudioTrackId == track.id
                DropdownMenuItem(
                    text = {
                        Text(
                            text = track.title,
                            color = if (selected) colors.accent else MaterialTheme.colorScheme.onSurface,
                            fontWeight = if (selected) FontWeight.Bold else FontWeight.Normal,
                        )
                    },
                    onClick = {
                        player.selectAudioTrack(track.id)
                        onDismiss()
                    },
                )
            }
        }
    }
}

@Composable
private fun sponsorSkipLabel(category: SponsorBlockCategory): String = when (category) {
    SponsorBlockCategory.SPONSOR -> stringResource(R.string.sb_skipped_sponsor)
    SponsorBlockCategory.SELF_PROMO -> stringResource(R.string.sb_skipped_selfpromo)
    SponsorBlockCategory.INTRO -> stringResource(R.string.sb_skipped_intro)
    SponsorBlockCategory.OUTRO -> stringResource(R.string.sb_skipped_outro)
    SponsorBlockCategory.MUSIC_OFFTOPIC -> stringResource(R.string.sb_skipped_music_offtopic)
}
