package org.titube.playback

import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import android.os.Bundle
import android.os.Process
import android.provider.MediaStore
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.CommandButton
import androidx.media3.session.LibraryResult
import androidx.media3.session.MediaConstants
import androidx.media3.session.MediaLibraryService.LibraryParams
import androidx.media3.session.MediaLibraryService.MediaLibrarySession
import androidx.media3.session.MediaSession
import androidx.media3.session.SessionCommand
import androidx.media3.session.SessionError
import androidx.media3.session.SessionResult
import com.google.common.collect.ImmutableList
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.guava.future
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeout
import org.titube.core.BrowseEntry
import org.titube.core.BrowseIcon
import org.titube.core.MusicBrowsing
import org.titube.core.MusicLibraryStore
import org.titube.core.MusicRequest
import org.titube.core.MusicTrack
import org.titube.core.PlaybackMode
import org.titube.core.RepeatMode

data class MusicSessionText(
    val like: String,
    val unlike: String,
    val shuffle: String,
    val repeat: String,
    val playbackError: String,
    val loadingError: String,
    val noResults: String,
)

/** The music menus, and the buttons next to the usual ones, for whoever drives playback from outside the app. */
@OptIn(UnstableApi::class)
class MusicSession(
    private val menus: MusicBrowsing,
    private val controller: TiTubePlayerController,
    private val library: MusicLibraryStore,
    private val artworkUri: (String) -> Uri?,
    private val text: () -> MusicSessionText,
) {
    /** The pages someone is looking at, or may come back to. */
    private val openPages = mutableSetOf<String>()

    internal fun callback(context: Context, scope: CoroutineScope): MediaLibrarySession.Callback =
        Callback(context.applicationContext, scope)

    /** Refreshes the buttons and the open pages until [scope] ends. */
    internal fun keepUpToDate(session: MediaLibrarySession, scope: CoroutineScope) {
        scope.launch {
            combine(controller.state, library.likedTracks) { state, liked ->
                val track = state.currentTrack?.takeIf { state.mode == PlaybackMode.MUSIC }
                Buttons(track, liked.any { it.id == track?.id }, state.isShuffled, state.repeatMode)
            }.distinctUntilChanged().collect { session.setMediaButtonPreferences(it.toCommandButtons()) }
        }
        scope.launch {
            menus.changedPages.collect { changed ->
                val pages = openPages.filter { page -> changed.any { if (it.endsWith("/")) page.startsWith(it) else page == it } }
                pages.forEach { session.notifyChildrenChanged(it, Int.MAX_VALUE, null) }
            }
        }
    }

    /** Plays the best answer to [request], or whatever was playing when any music will do. */
    suspend fun play(request: MusicRequest) {
        if (request.isOpen && hasQueue) {
            controller.setPlaying(true)
        } else {
            runCatching { withTimeout(TIMEOUT_MS) { menus.selection(request) } }.getOrNull()?.let(controller::play)
        }
    }

    private val hasQueue: Boolean
        get() = controller.state.value.let { it.mode == PlaybackMode.MUSIC && it.currentTrack != null }

    // MARK: - Buttons

    private data class Buttons(
        val track: MusicTrack?,
        val isLiked: Boolean,
        val isShuffled: Boolean,
        val repeatMode: RepeatMode,
    )

    private fun Buttons.toCommandButtons(): List<CommandButton> {
        if (track == null) return emptyList()
        val text = text()
        fun button(icon: Int, name: String, command: SessionCommand) = CommandButton.Builder(icon)
            .setDisplayName(name)
            .setSessionCommand(command)
            .setSlots(CommandButton.SLOT_OVERFLOW)
            .build()
        return listOf(
            button(
                if (isLiked) CommandButton.ICON_HEART_FILLED else CommandButton.ICON_HEART_UNFILLED,
                if (isLiked) text.unlike else text.like,
                LIKE,
            ),
            button(
                if (isShuffled) CommandButton.ICON_SHUFFLE_ON else CommandButton.ICON_SHUFFLE_OFF,
                text.shuffle,
                SHUFFLE,
            ),
            button(
                when (repeatMode) {
                    RepeatMode.OFF -> CommandButton.ICON_REPEAT_OFF
                    RepeatMode.ALL -> CommandButton.ICON_REPEAT_ALL
                    RepeatMode.ONE -> CommandButton.ICON_REPEAT_ONE
                },
                text.repeat,
                REPEAT,
            ),
        )
    }

    // MARK: - Requests

    private inner class Callback(
        private val context: Context,
        private val scope: CoroutineScope,
    ) : MediaLibrarySession.Callback {
        private var lastSearch: Pair<String, List<BrowseEntry>>? = null

        /** The menus show what has been listened to, so they are not for every app on the device. */
        private fun canBrowse(session: MediaSession, controller: MediaSession.ControllerInfo) =
            controller.isTrusted || controller.uid == Process.myUid() ||
                session.isAutoCompanionController(controller) || session.isAutomotiveController(controller)

        override fun onConnect(
            session: MediaSession,
            controller: MediaSession.ControllerInfo,
        ): MediaSession.ConnectionResult {
            val commands = if (canBrowse(session, controller)) {
                MediaSession.ConnectionResult.DEFAULT_SESSION_AND_LIBRARY_COMMANDS
            } else {
                MediaSession.ConnectionResult.DEFAULT_SESSION_COMMANDS
            }
            return MediaSession.ConnectionResult.AcceptedResultBuilder(session)
                .setAvailableSessionCommands(commands.buildUpon().add(LIKE).add(SHUFFLE).add(REPEAT).build())
                .build()
        }

        override fun onCustomCommand(
            session: MediaSession,
            controller: MediaSession.ControllerInfo,
            customCommand: SessionCommand,
            args: Bundle,
        ): ListenableFuture<SessionResult> {
            val player = this@MusicSession.controller
            when (customCommand.customAction) {
                LIKE.customAction -> player.state.value.currentTrack?.let { track ->
                    scope.launch { library.setLiked(!library.isTrackLiked(track.id), track) }
                }
                SHUFFLE.customAction -> player.toggleShuffle()
                REPEAT.customAction -> player.cycleRepeatMode()
                else -> return Futures.immediateFuture(SessionResult(SessionError.ERROR_NOT_SUPPORTED))
            }
            return Futures.immediateFuture(SessionResult(SessionResult.RESULT_SUCCESS))
        }

        /** Finds what the chosen row, or the words said, play, for the player to take from the item's tag. */
        override fun onSetMediaItems(
            session: MediaSession,
            controller: MediaSession.ControllerInfo,
            mediaItems: List<MediaItem>,
            startIndex: Int,
            startPositionMs: Long,
        ): ListenableFuture<MediaSession.MediaItemsWithStartPosition> = scope.future {
            val asked = mediaItems.getOrNull(startIndex) ?: mediaItems.firstOrNull() ?: MediaItem.EMPTY
            val request = asked.requestMetadata.searchQuery?.let { request(it, asked.requestMetadata.extras) }
            val item = MediaItem.Builder().setMediaId(asked.mediaId).setUri(Uri.EMPTY)
            if (request?.isOpen == true && hasQueue) {
                // The queue stays, and the play command that follows carries on with it.
                keepQueue(session, controller)
                return@future MediaSession.MediaItemsWithStartPosition(listOf(item.build()), 0, 0L)
            }
            val text = text()
            var error = if (request == null) text.playbackError else text.noResults
            val selection = try {
                withTimeout(TIMEOUT_MS) { if (request == null) menus.selection(asked.mediaId) else menus.selection(request) }
            } catch (e: Exception) {
                if (e is CancellationException && e !is TimeoutCancellationException) throw e
                Log.w(TAG, "Unable to load what to play", e)
                if (request != null) error = text.loadingError
                null
            }
            if (selection == null) {
                keepQueue(session, controller)
                session.sendError(controller, SessionError(SessionError.ERROR_IO, error))
                throw UnsupportedOperationException("Nothing to play")
            }
            MediaSession.MediaItemsWithStartPosition(listOf(item.setTag(selection).build()), 0, 0L)
        }

        /**
         * Shows the queue again to whoever asked for something else that will not replace it. Older controllers, cars
         * included, still show it, and another update would hide the error they are sent.
         */
        private fun keepQueue(session: MediaSession, controller: MediaSession.ControllerInfo) {
            if (controller.controllerVersion != MediaSession.ControllerInfo.LEGACY_CONTROLLER_VERSION) {
                (session.player as? QueueSessionPlayer)?.resendQueue()
            }
        }

        override fun onGetLibraryRoot(
            session: MediaLibrarySession,
            browser: MediaSession.ControllerInfo,
            params: LibraryParams?,
        ): ListenableFuture<LibraryResult<MediaItem>> {
            val extras = Bundle().apply {
                putInt(BROWSABLE_STYLE, MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_LIST_ITEM)
                putInt(PLAYABLE_STYLE, MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_LIST_ITEM)
            }
            val root = MediaItem.Builder()
                .setMediaId(ROOT)
                .setMediaMetadata(MediaMetadata.Builder().setIsBrowsable(true).setIsPlayable(false).build())
                .build()
            return Futures.immediateFuture(LibraryResult.ofItem(root, LibraryParams.Builder().setExtras(extras).build()))
        }

        override fun onGetItem(
            session: MediaLibrarySession,
            browser: MediaSession.ControllerInfo,
            mediaId: String,
        ): ListenableFuture<LibraryResult<MediaItem>> = Futures.immediateFuture(
            menus.tabs.firstOrNull { it.id == mediaId }?.let { LibraryResult.ofItem(item(it), null) }
                ?: LibraryResult.ofError(SessionError.ERROR_NOT_SUPPORTED)
        )

        override fun onGetChildren(
            session: MediaLibrarySession,
            browser: MediaSession.ControllerInfo,
            parentId: String,
            page: Int,
            pageSize: Int,
            params: LibraryParams?,
        ): ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> = scope.future {
            try {
                val rows = if (parentId == ROOT) menus.tabs else withTimeout(TIMEOUT_MS) { menus.page(parentId) }
                if (rows == null) return@future LibraryResult.ofError(SessionError.ERROR_BAD_VALUE)
                LibraryResult.ofItemList(part(rows, page, pageSize), params)
            } catch (e: Exception) {
                if (e is CancellationException && e !is TimeoutCancellationException) throw e
                Log.w(TAG, "Unable to load the page $parentId", e)
                val error = SessionError(SessionError.ERROR_IO, text().loadingError)
                session.sendError(browser, error)
                LibraryResult.ofError(error)
            }
        }

        /** The page itself is asked for separately, so there is no need to load it to know that it exists. */
        override fun onSubscribe(
            session: MediaLibrarySession,
            browser: MediaSession.ControllerInfo,
            parentId: String,
            params: LibraryParams?,
        ): ListenableFuture<LibraryResult<Void>> {
            openPages += parentId
            return Futures.immediateFuture(LibraryResult.ofVoid(params))
        }

        /** Answers at once: the browser is told when the results are there. */
        override fun onSearch(
            session: MediaLibrarySession,
            browser: MediaSession.ControllerInfo,
            query: String,
            params: LibraryParams?,
        ): ListenableFuture<LibraryResult<Void>> {
            scope.launch {
                val rows = search(session, browser, query)
                session.notifySearchResultChanged(browser, query, rows.size, params)
            }
            return Futures.immediateFuture(LibraryResult.ofVoid(params))
        }

        override fun onGetSearchResult(
            session: MediaLibrarySession,
            browser: MediaSession.ControllerInfo,
            query: String,
            page: Int,
            pageSize: Int,
            params: LibraryParams?,
        ): ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> = scope.future {
            val rows = lastSearch?.takeIf { it.first == query }?.second ?: search(session, browser, query)
            LibraryResult.ofItemList(part(rows, page, pageSize), params)
        }

        /** The rows found, which are none when the search fails, as a car would otherwise wait for ever. */
        private suspend fun search(
            session: MediaLibrarySession,
            browser: MediaSession.ControllerInfo,
            query: String,
        ): List<BrowseEntry> = try {
            withTimeout(TIMEOUT_MS) { menus.search(query) }.also { lastSearch = query to it }
        } catch (e: Exception) {
            if (e is CancellationException && e !is TimeoutCancellationException) throw e
            Log.w(TAG, "Unable to search", e)
            session.sendError(browser, SessionError(SessionError.ERROR_IO, text().loadingError))
            lastSearch = query to emptyList()
            emptyList()
        }

        private fun part(rows: List<BrowseEntry>, page: Int, pageSize: Int): List<MediaItem> {
            val start = (page.toLong() * pageSize).coerceIn(0L, rows.size.toLong()).toInt()
            return rows.drop(start).take(pageSize).map(::item)
        }

        private fun item(row: BrowseEntry): MediaItem {
            val picture = row.artworkUrl?.let(artworkUri)
            val extras = Bundle().apply {
                row.group?.let { putString(MediaConstants.EXTRAS_KEY_CONTENT_STYLE_GROUP_TITLE, it) }
                // An icon needs margins and the car's own color, unlike a picture.
                if (picture == null) {
                    putInt(
                        MediaConstants.EXTRAS_KEY_CONTENT_STYLE_SINGLE_ITEM,
                        MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_CATEGORY_LIST_ITEM,
                    )
                }
                if (row.prefersPictures) {
                    putInt(BROWSABLE_STYLE, MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_GRID_ITEM)
                    putInt(PLAYABLE_STYLE, MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_GRID_ITEM)
                }
                if (row.isExplicit) {
                    putLong(MediaConstants.EXTRAS_KEY_IS_EXPLICIT, MediaConstants.EXTRAS_VALUE_ATTRIBUTE_PRESENT)
                }
                if (row.isDownloaded) {
                    putLong(MediaConstants.EXTRAS_KEY_DOWNLOAD_STATUS, MediaConstants.EXTRAS_VALUE_STATUS_DOWNLOADED)
                }
            }
            return MediaItem.Builder()
                .setMediaId(row.id)
                .setMediaMetadata(
                    MediaMetadata.Builder()
                        .setTitle(row.title)
                        .setSubtitle(row.subtitle)
                        .setArtworkUri(picture ?: iconUri(row.icon))
                        .setIsBrowsable(row.opensPage)
                        .setIsPlayable(!row.opensPage)
                        .setMediaType(mediaType(row))
                        .setExtras(extras)
                        .build()
                )
                .build()
        }

        private fun mediaType(row: BrowseEntry): Int = when {
            !row.opensPage -> MediaMetadata.MEDIA_TYPE_MUSIC
            row.icon == BrowseIcon.PLAYLIST -> MediaMetadata.MEDIA_TYPE_PLAYLIST
            row.icon == BrowseIcon.ALBUM -> MediaMetadata.MEDIA_TYPE_ALBUM
            row.icon == BrowseIcon.ARTIST -> MediaMetadata.MEDIA_TYPE_ARTIST
            else -> MediaMetadata.MEDIA_TYPE_FOLDER_MIXED
        }

        private fun iconUri(icon: BrowseIcon): Uri {
            val id = when (icon) {
                BrowseIcon.LIBRARY -> R.drawable.ic_browse_library
                BrowseIcon.OFFLINE -> R.drawable.ic_browse_offline
                BrowseIcon.DISCOVER -> R.drawable.ic_browse_discover
                BrowseIcon.LIKED -> R.drawable.ic_browse_liked
                BrowseIcon.RECENT -> R.drawable.ic_browse_recent
                BrowseIcon.PLAYLIST -> R.drawable.ic_browse_playlist
                BrowseIcon.ALBUM -> R.drawable.ic_browse_album
                BrowseIcon.ARTIST -> R.drawable.ic_browse_artist
                BrowseIcon.SHUFFLE -> R.drawable.ic_browse_shuffle
                BrowseIcon.RADIO -> R.drawable.ic_browse_radio
                BrowseIcon.TRACK -> R.drawable.ic_browse_track
            }
            return Uri.Builder()
                .scheme(ContentResolver.SCHEME_ANDROID_RESOURCE)
                .authority(context.packageName)
                .appendPath(context.resources.getResourceTypeName(id))
                .appendPath(context.resources.getResourceEntryName(id))
                .build()
        }
    }

    companion object {
        /** Reads the words of a search, along with what the assistant made of them. */
        @Suppress("DEPRECATION")
        fun request(text: String, details: Bundle?) = MusicRequest(
            text = text,
            title = details?.getString(MediaStore.EXTRA_MEDIA_TITLE),
            artist = details?.getString(MediaStore.EXTRA_MEDIA_ARTIST),
            album = details?.getString(MediaStore.EXTRA_MEDIA_ALBUM),
            playlist = details?.getString(MediaStore.EXTRA_MEDIA_PLAYLIST),
        )

        private const val TAG = "TiTubeMusicSession"
        private const val ROOT = "root"

        /** Cars give up on a page after ten seconds. */
        private const val TIMEOUT_MS = 9_000L
        private const val BROWSABLE_STYLE = MediaConstants.EXTRAS_KEY_CONTENT_STYLE_BROWSABLE
        private const val PLAYABLE_STYLE = MediaConstants.EXTRAS_KEY_CONTENT_STYLE_PLAYABLE
        private val LIKE = SessionCommand("org.titube.LIKE", Bundle.EMPTY)
        private val SHUFFLE = SessionCommand("org.titube.SHUFFLE", Bundle.EMPTY)
        private val REPEAT = SessionCommand("org.titube.REPEAT", Bundle.EMPTY)
    }
}
