package com.dsh.bilinative.theme

import android.content.Context
import com.dsh.bilinative.ui.player.BvPlaybackSettings
import com.dsh.bilinative.ui.shell.BvDockConfig
import com.dsh.bilinative.ui.shell.DockView

/**
 * One-time UI & playback defaults synchronization (Profile v1) for both fresh installs
 * and existing upgrades. Never touches Keystore credentials, account slots, cookies,
 * search history, or feed filters.
 */
object BvDefaultsMigration {
    internal const val KEY_DEFAULTS_PROFILE_VERSION = "BiliViewDefaultsProfileVersion"
    internal const val CURRENT_PROFILE_VERSION = 1

    fun applyIfNeeded(context: Context) {
        val app = context.applicationContext
        val prefs = app.getSharedPreferences(BvTheme.PREF_NAME, Context.MODE_PRIVATE)
        if (prefs.getInt(KEY_DEFAULTS_PROFILE_VERSION, 0) >= CURRENT_PROFILE_VERSION) {
            return
        }
        val defaultEdge = DockView.defaultEdgeForContext(app)
        prefs.edit()
            .putBoolean(BvTheme.KEY_DARK, true)
            .putBoolean(BvTheme.KEY_REDUCE_TRANSPARENCY, false)
            .putInt(BvBackgroundManager.KEY_MODE, BvBackgroundManager.MODE_MIST)
            .putFloat(BvBackgroundManager.KEY_DIM, BvBackgroundManager.DEFAULT_DIM)
            .putBoolean(BvBackgroundManager.KEY_BLUR, BvBackgroundManager.DEFAULT_BLUR_ENABLED)
            .putInt(BvThemeScheduler.KEY_MODE, BvThemeScheduler.MODE_MANUAL)
            .putLong(BvThemeScheduler.KEY_OVERRIDE_UNTIL_MS, 0L)
            .putBoolean(BvPlaybackSettings.KEY_AUTO_REFRESH, false)
            .putBoolean(BvPlaybackSettings.KEY_BG_PLAY, false)
            .putBoolean(BvPlaybackSettings.KEY_POWER_SAVER, false)
            .putBoolean(BvPlaybackSettings.KEY_DOCK_EXPANDED, false)
            .putBoolean(BvPlaybackSettings.KEY_VIDEO_CARD_STYLE, false)
            .remove(BvDockConfig.PREF_KEY)
            .putInt(DockView.KEY_EDGE, defaultEdge.code)
            .putInt(DockView.KEY_ALIGN, DockView.DockAlign.CENTER.code)
            .putBoolean(DockView.KEY_CAPSULE, false)
            .putBoolean(DockView.KEY_EDGE_HIDDEN, false)
            .putInt(KEY_DEFAULTS_PROFILE_VERSION, CURRENT_PROFILE_VERSION)
            .commit()
    }
}
