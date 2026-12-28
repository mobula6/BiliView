package com.dsh.bilinative

import android.app.Application
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.BvLogManager
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.net.BvNetworkMonitor
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvDefaultsMigration
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvThemeScheduler
import com.dsh.bilinative.ui.player.BvPlaybackSettings

class BiliViewApp : Application() {
    override fun onCreate() {
        super.onCreate()
        BvLogManager.init(this)
        BvDefaultsMigration.applyIfNeeded(this)
        BvTheme.init(this)
        BvBackgroundManager.init(this)
        BvPlaybackSettings.init(this)
        BvThemeScheduler.init(this)
        BvThemeScheduler.evaluateAndApply()
        BvHttpClient.init(this)
        BvNetworkMonitor.init(this)
        BvImageLoader.init(this)
        AccountSession.initAndRestore(this)
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        BvImageLoader.onTrimMemory(level)
    }

    override fun onLowMemory() {
        super.onLowMemory()
        BvImageLoader.clearMemoryCache()
    }
}
