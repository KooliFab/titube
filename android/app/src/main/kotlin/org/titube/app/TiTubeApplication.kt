package org.titube.app

import android.app.Application
import org.titube.designsystem.ArtworkCacheManager

class TiTubeApplication : Application() {
    lateinit var container: AppContainer
        private set

    override fun onCreate() {
        super.onCreate()
        ArtworkCacheManager.install(this)
        container = AppContainer(this)
    }
}
