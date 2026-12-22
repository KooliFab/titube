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
        FollowedArtistEntity::class,
        MusicPlaylistEntity::class,
        OpenTabEntity::class,
    ],
    version = 2,
    exportSchema = false,
)
abstract class TiTubeDatabase : RoomDatabase() {
    abstract fun dao(): TiTubeDao

    companion object {
        val migration1To2 = object : androidx.room.migration.Migration(1, 2) {
            override fun migrate(db: androidx.sqlite.db.SupportSQLiteDatabase) {
                db.execSQL("CREATE TABLE IF NOT EXISTS followed_artists (catalogId TEXT NOT NULL PRIMARY KEY, name TEXT NOT NULL, image TEXT, followedAt INTEGER NOT NULL)")
            }
        }

        fun create(context: Context, inMemory: Boolean = false): TiTubeDatabase {
            val builder = if (inMemory) {
                Room.inMemoryDatabaseBuilder(context, TiTubeDatabase::class.java)
            } else {
                Room.databaseBuilder(context, TiTubeDatabase::class.java, "titube.db")
            }
            return builder
                .allowMainThreadQueries() // Used only for fast synchronous tab restore on cold launch.
                .addMigrations(migration1To2)
                .build()
        }
    }
}
