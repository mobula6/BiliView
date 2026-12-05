package com.dsh.bilinative.ui.player

import android.content.Context
import android.content.SharedPreferences
import com.dsh.bilinative.core.BiliCore
import org.json.JSONObject
import java.util.concurrent.CopyOnWriteArraySet

/**
 * Shared persisted playback, dock, and danmaku settings (global background play default OFF per iOS 0.9.22+).
 */
object BvPlaybackSettings {
    const val LOUDNESS_OFF = "off"
    const val LOUDNESS_STANDARD = "standard"
    const val LOUDNESS_HIGH = "high"

    fun interface DockExpandedListener {
        fun onDockExpandedChanged(expanded: Boolean)
    }

    private const val PREF_NAME = "biliview_prefs"
    private const val KEY_BG_PLAY = "BiliViewBackgroundPlayEnabled"
    private const val KEY_DM_ENABLED = "BiliViewDanmakuEnabled"
    private const val KEY_DM_OPACITY = "BiliViewDanmakuOpacity"
    private const val KEY_DM_FONT_SCALE = "BiliViewDanmakuFontScale"
    private const val KEY_DM_AREA = "BiliViewDanmakuArea"
    private const val KEY_DM_DENSITY = "BiliViewDanmakuDensity"
    private const val KEY_DM_SPEED = "BiliViewDanmakuSpeed"
    private const val KEY_SUBTITLE_ENABLED = "BNSubtitleEnabled"
    private const val KEY_SUBTITLE_PREFERRED_LAN = "BNSubtitlePreferredLan"
    private const val KEY_AUTO_REFRESH = "BiliViewAutoRefreshHome"
    private const val KEY_AUDIO_BALANCE = "BiliViewAudioBalanceEnabled"
    private const val KEY_LOUDNESS_MODE = "BiliViewLoudnessMode"
    private const val KEY_POWER_SAVER = "BiliViewPowerSaverMode"
    private const val KEY_DOCK_EXPANDED = "BNDockExpanded"

    private var prefs: SharedPreferences? = null
    private val dockExpandedListeners = CopyOnWriteArraySet<DockExpandedListener>()

    fun init(context: Context) {
        if (prefs == null) {
            val p = context.applicationContext.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
            prefs = p
            try {
                BiliCore.stateSetDockExpanded(if (p.getBoolean(KEY_DOCK_EXPANDED, false)) 1 else 0)
            } catch (_: Throwable) {
            }
        }
    }

    var dockExpanded: Boolean
        get() = prefs?.getBoolean(KEY_DOCK_EXPANDED, false) ?: false
        set(value) {
            if (dockExpanded == value) return
            prefs?.edit()?.putBoolean(KEY_DOCK_EXPANDED, value)?.apply()
            try {
                BiliCore.stateSetDockExpanded(if (value) 1 else 0)
            } catch (_: Throwable) {
            }
            for (listener in dockExpandedListeners) {
                listener.onDockExpandedChanged(value)
            }
        }

    fun addDockExpandedListener(listener: DockExpandedListener) {
        dockExpandedListeners.add(listener)
    }

    fun removeDockExpandedListener(listener: DockExpandedListener) {
        dockExpandedListeners.remove(listener)
    }

    var backgroundPlayEnabled: Boolean
        get() = prefs?.getBoolean(KEY_BG_PLAY, false) ?: false
        set(value) {
            prefs?.edit()?.putBoolean(KEY_BG_PLAY, value)?.apply()
        }

    var danmakuEnabled: Boolean
        get() = prefs?.getBoolean(KEY_DM_ENABLED, true) ?: true
        set(value) {
            prefs?.edit()?.putBoolean(KEY_DM_ENABLED, value)?.apply()
        }

    var danmakuOpacity: Int
        get() = (prefs?.getInt(KEY_DM_OPACITY, 88) ?: 88).coerceIn(20, 100)
        set(value) {
            prefs?.edit()?.putInt(KEY_DM_OPACITY, value.coerceIn(20, 100))?.apply()
        }

    var danmakuFontScale: Int
        get() = (prefs?.getInt(KEY_DM_FONT_SCALE, 100) ?: 100).coerceIn(80, 140)
        set(value) {
            prefs?.edit()?.putInt(KEY_DM_FONT_SCALE, value.coerceIn(80, 140))?.apply()
        }

    var danmakuArea: Int
        get() = (prefs?.getInt(KEY_DM_AREA, 50) ?: 50).coerceIn(25, 100)
        set(value) {
            prefs?.edit()?.putInt(KEY_DM_AREA, value.coerceIn(25, 100))?.apply()
        }

    var danmakuDensity: Int
        get() = (prefs?.getInt(KEY_DM_DENSITY, 1) ?: 1).coerceIn(0, 2)
        set(value) {
            prefs?.edit()?.putInt(KEY_DM_DENSITY, value.coerceIn(0, 2))?.apply()
        }

    var danmakuSpeed: Int
        get() = (prefs?.getInt(KEY_DM_SPEED, 100) ?: 100).coerceIn(75, 150)
        set(value) {
            prefs?.edit()?.putInt(KEY_DM_SPEED, value.coerceIn(75, 150))?.apply()
        }

    var subtitleEnabled: Boolean
        get() = prefs?.getBoolean(KEY_SUBTITLE_ENABLED, true) ?: true
        set(value) {
            prefs?.edit()?.putBoolean(KEY_SUBTITLE_ENABLED, value)?.apply()
        }

    var subtitlePreferredLan: String
        get() = prefs?.getString(KEY_SUBTITLE_PREFERRED_LAN, "").orEmpty()
        set(value) {
            prefs?.edit()?.putString(KEY_SUBTITLE_PREFERRED_LAN, value)?.apply()
        }

    fun resetDanmakuDefaults() {
        prefs?.edit()
            ?.putInt(KEY_DM_OPACITY, 88)
            ?.putInt(KEY_DM_FONT_SCALE, 100)
            ?.putInt(KEY_DM_AREA, 50)
            ?.putInt(KEY_DM_DENSITY, 1)
            ?.putInt(KEY_DM_SPEED, 100)
            ?.apply()
    }

    var autoRefreshHome: Boolean
        get() = prefs?.getBoolean(KEY_AUTO_REFRESH, false) ?: false
        set(value) {
            prefs?.edit()?.putBoolean(KEY_AUTO_REFRESH, value)?.apply()
        }

    var loudnessMode: String
        get() {
            val p = prefs ?: return LOUDNESS_OFF
            val raw = p.getString(KEY_LOUDNESS_MODE, null)
            if (raw == LOUDNESS_OFF || raw == LOUDNESS_STANDARD || raw == LOUDNESS_HIGH) {
                return raw
            }
            return if (p.getBoolean(KEY_AUDIO_BALANCE, false)) LOUDNESS_STANDARD else LOUDNESS_OFF
        }
        set(value) {
            val normalized = when (value) {
                LOUDNESS_STANDARD, LOUDNESS_HIGH -> value
                else -> LOUDNESS_OFF
            }
            prefs?.edit()
                ?.putString(KEY_LOUDNESS_MODE, normalized)
                ?.putBoolean(KEY_AUDIO_BALANCE, normalized != LOUDNESS_OFF)
                ?.apply()
        }

    var audioBalanceEnabled: Boolean
        get() = loudnessMode != LOUDNESS_OFF
        set(value) {
            if (value) {
                if (loudnessMode == LOUDNESS_OFF) loudnessMode = LOUDNESS_STANDARD
            } else {
                loudnessMode = LOUDNESS_OFF
            }
        }

    var volumeBalanceEnabled: Boolean
        get() = audioBalanceEnabled
        set(value) {
            audioBalanceEnabled = value
        }

    var powerSaverMode: Boolean
        get() = prefs?.getBoolean(KEY_POWER_SAVER, false) ?: false
        set(value) {
            prefs?.edit()?.putBoolean(KEY_POWER_SAVER, value)?.apply()
        }

    fun buildDanmakuConfigJson(): String {
        return JSONObject().apply {
            put("enabled", danmakuEnabled)
            put("opacity", danmakuOpacity)
            put("font_scale", danmakuFontScale)
            put("area", danmakuArea)
            put("density", danmakuDensity)
            put("speed", danmakuSpeed)
        }.toString()
    }
}
