package org.titube.playerui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDownward
import androidx.compose.material.icons.filled.ArrowUpward
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.DeleteSweep
import androidx.compose.material.icons.filled.Layers
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import org.titube.core.VideoTabsState
import org.titube.designsystem.LocalTiTubeColors
import org.titube.designsystem.R
import org.titube.designsystem.TiTubeRadius
import org.titube.designsystem.VideoThumbnail

@Composable
fun VideoTabStrip(
    tabsState: VideoTabsState,
    playingVideoId: String?,
    onSelectTab: (String) -> Unit,
    onCloseTab: (String) -> Unit,
    onOpenAllTabs: () -> Unit,
    modifier: Modifier = Modifier,
) {
    if (tabsState.tabs.size <= 1) return
    val colors = LocalTiTubeColors.current

    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        LazyRow(
            modifier = Modifier.weight(1f),
            contentPadding = PaddingValues(horizontal = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            itemsIndexed(tabsState.tabs, key = { _, tab -> tab.id }) { _, tab ->
                val isSelected = tab.id == tabsState.activeId
                val isPlaying = tab.id == playingVideoId
                Surface(
                    shape = RoundedCornerShape(TiTubeRadius.control),
                    color = if (isSelected) colors.accentTint else colors.secondarySurface,
                    border = if (isSelected) BorderStroke(1.dp, colors.accent) else null,
                    modifier = Modifier.clickable { onSelectTab(tab.id) },
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.padding(start = 10.dp, end = 4.dp, top = 6.dp, bottom = 6.dp),
                    ) {
                        if (isPlaying) {
                            Icon(
                                imageVector = Icons.Filled.PlayArrow,
                                contentDescription = null,
                                tint = colors.accent,
                                modifier = Modifier.size(14.dp),
                            )
                            Spacer(Modifier.width(4.dp))
                        } else if (tab.isWatched) {
                            Icon(
                                imageVector = Icons.Filled.CheckCircle,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.size(14.dp),
                            )
                            Spacer(Modifier.width(4.dp))
                        }
                        Text(
                            text = tab.video.title.ifEmpty { tab.id },
                            style = MaterialTheme.typography.labelMedium,
                            fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                            color = if (isSelected) colors.accent else MaterialTheme.colorScheme.onSurface,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.width(128.dp),
                        )
                        IconButton(
                            onClick = { onCloseTab(tab.id) },
                            modifier = Modifier.size(22.dp),
                        ) {
                            Icon(
                                imageVector = Icons.Filled.Close,
                                contentDescription = stringResource(R.string.action_close),
                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.size(14.dp),
                            )
                        }
                    }
                }
            }
        }

        Surface(
            shape = RoundedCornerShape(TiTubeRadius.control),
            color = colors.secondarySurface,
            modifier = Modifier
                .padding(end = 12.dp)
                .clickable(onClick = onOpenAllTabs),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
            ) {
                Icon(Icons.Filled.Layers, contentDescription = null, modifier = Modifier.size(15.dp))
                Spacer(Modifier.width(4.dp))
                Text("${tabsState.tabs.size}", style = MaterialTheme.typography.labelMedium)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun VideoTabsSheet(
    tabsState: VideoTabsState,
    playingVideoId: String?,
    onSelectTab: (String) -> Unit,
    onCloseTab: (String) -> Unit,
    onMoveTab: (Int, Int) -> Unit,
    onCloseAllTabs: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = LocalTiTubeColors.current
    val finishedIds = tabsState.almostFinishedIds { null }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = colors.surface,
    ) {
        Column(modifier = Modifier.fillMaxWidth().padding(bottom = 24.dp)) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = "${stringResource(R.string.player_tabs)} (${tabsState.tabs.size})",
                    style = MaterialTheme.typography.titleMedium,
                    modifier = Modifier.weight(1f),
                )
                TextButton(onClick = {
                    onCloseAllTabs()
                    onDismiss()
                }) {
                    Text(
                        text = stringResource(R.string.player_close_all_tabs),
                        color = MaterialTheme.colorScheme.error,
                    )
                }
            }

            if (tabsState.suggestsCleanup && finishedIds.isNotEmpty()) {
                Surface(
                    shape = RoundedCornerShape(TiTubeRadius.control),
                    color = colors.accentTint,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 6.dp)
                        .clickable {
                            finishedIds.forEach(onCloseTab)
                        },
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.padding(12.dp),
                    ) {
                        Icon(Icons.Filled.DeleteSweep, contentDescription = null, tint = colors.accent)
                        Spacer(Modifier.width(10.dp))
                        Text(
                            text = stringResource(R.string.player_cleanup_tabs, finishedIds.size),
                            style = MaterialTheme.typography.labelLarge,
                            color = colors.accent,
                        )
                    }
                }
            }

            HorizontalDivider(color = colors.hairline)

            LazyColumn(
                contentPadding = PaddingValues(vertical = 8.dp),
                modifier = Modifier.fillMaxWidth().height(380.dp),
            ) {
                itemsIndexed(tabsState.tabs, key = { _, tab -> tab.id }) { index, tab ->
                    val isSelected = tab.id == tabsState.activeId
                    val isPlaying = tab.id == playingVideoId
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable {
                                onSelectTab(tab.id)
                                onDismiss()
                            }
                            .padding(horizontal = 16.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        VideoThumbnail(
                            thumbnailUrl = tab.video.effectiveThumbnailUrl,
                            durationSeconds = tab.video.durationSeconds,
                            cornerRadius = TiTubeRadius.miniThumbnail,
                            modifier = Modifier.width(88.dp).aspectRatio(16f / 9f),
                        )
                        Spacer(Modifier.width(12.dp))
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = tab.video.title.ifEmpty { tab.id },
                                style = MaterialTheme.typography.titleSmall,
                                color = if (isSelected) colors.accent else MaterialTheme.colorScheme.onSurface,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                            if (tab.video.channelName.isNotEmpty() || isPlaying) {
                                Text(
                                    text = if (isPlaying) "▶ ${tab.video.channelName}" else tab.video.channelName,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = if (isPlaying) colors.accent else MaterialTheme.colorScheme.onSurfaceVariant,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                        if (index > 0) {
                            IconButton(onClick = { onMoveTab(index, index - 1) }, modifier = Modifier.size(32.dp)) {
                                Icon(Icons.Filled.ArrowUpward, contentDescription = null, modifier = Modifier.size(18.dp))
                            }
                        }
                        if (index < tabsState.tabs.lastIndex) {
                            IconButton(onClick = { onMoveTab(index, index + 1) }, modifier = Modifier.size(32.dp)) {
                                Icon(Icons.Filled.ArrowDownward, contentDescription = null, modifier = Modifier.size(18.dp))
                            }
                        }
                        IconButton(onClick = { onCloseTab(tab.id) }, modifier = Modifier.size(32.dp)) {
                            Icon(Icons.Filled.Close, contentDescription = stringResource(R.string.action_close), modifier = Modifier.size(18.dp))
                        }
                    }
                }
            }
        }
    }
}
