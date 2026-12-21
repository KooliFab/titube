package org.titube.storage

import android.content.Context
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase

@Database(
    entities = [
        SubscriptionEntity::class,
        PlaybackPositionEntity::class,
        YouTubeSubscriptionsEntity::class,
        LibraryVideoEntity::class,
        MusicTrackEntity::class,
        MusicPlaylistEntity::class,
        OpenTabEntity::class,
    ],
    version = 1,
    exportSchema = false,
)
abstract class TiTubeDatabase : RoomDatabase() {
    abstract fun dao(): TiTubeDao

    companion object {
        fun create(context: Context, inMemory: Boolean = false): TiTubeDatabase {
            val builder = if (inMemory) {
                Room.inMemoryDatabaseBuilder(context, TiTubeDatabase::class.java)
            } else {
                Room.databaseBuilder(context, TiTubeDatabase::class.java, "titube.db")
            }
            return builder
                .allowMainThreadQueries() // Used only for fast synchronous tab restore on cold launch.
                .fallbackToDestructiveMigration(dropAllTables = true)
                .build()
        }
    }
}
