package com.dsh.bilinative.ui.player

import android.content.Context
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.os.Build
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

    fun interface GridColumnsListener {
        fun onGridColumnsChanged()
    }

    fun interface CardStyleListener {
        fun onCardStyleChanged()
    }

    fun interface LoudnessModeListener {
        fun onLoudnessModeChanged(mode: String)
    }

    fun interface StatusBarListener {
        fun onStatusBarPreferenceChanged(showStatusBar: Boolean)
    }

    fun interface TabletModeListener {
        fun onTabletModeChanged(enabled: Boolean)
    }

    const val STATUS_BAR_AUTO = -1
    const val STATUS_BAR_HIDE = 0
    const val STATUS_BAR_SHOW = 1
    const val STATUS_BAR_BROWSE_ONLY = 2

    private const val PREF_NAME = "biliview_prefs"
    internal const val KEY_BG_PLAY = "BiliViewBackgroundPlayEnabled"
    private const val KEY_DM_ENABLED = "BiliViewDanmakuEnabled"
    private const val KEY_DM_OPACITY = "BiliViewDanmakuOpacity"
    private const val KEY_DM_FONT_SCALE = "BiliViewDanmakuFontScale"
    private const val KEY_DM_AREA = "BiliViewDanmakuArea"
    private const val KEY_DM_DENSITY = "BiliViewDanmakuDensity"
    private const val KEY_DM_SPEED = "BiliViewDanmakuSpeed"
    private const val KEY_SUBTITLE_ENABLED = "BNSubtitleEnabled"
    private const val KEY_SUBTITLE_PREFERRED_LAN = "BNSubtitlePreferredLan"
    internal const val KEY_AUTO_REFRESH = "BiliViewAutoRefreshHome"
    private const val KEY_AUDIO_BALANCE = "BiliViewAudioBalanceEnabled"
    private const val KEY_LOUDNESS_MODE = "BiliViewLoudnessMode"
    internal const val KEY_POWER_SAVER = "BiliViewPowerSaverMode"
    internal const val KEY_DOCK_EXPANDED = "BNDockExpanded"
    private const val KEY_HOME_GRID_COLS = "BNHomeGridColumns"
    private const val KEY_DYNAMIC_GRID_COLS = "BNDynamicGridColumns"
    internal const val KEY_VIDEO_CARD_STYLE = "BNVideoCardStyleEnabled"
    private const val KEY_STATUS_BAR_PREF = "BiliViewStatusBarPref"
    private const val KEY_FOLDABLE_DETECTED = "BiliViewFoldableDeviceDetected"
    private const val KEY_FOLDABLE_TABLET_MODE = "BiliViewFoldableTabletMode"

    private var prefs: SharedPreferences? = null
    @Volatile private var detectedDisplayCutout: Boolean = false
    @Volatile private var seenPhoneSmallestWidth: Boolean = false
    @Volatile private var seenLargeSmallestWidth: Boolean = false
    private val dockExpandedListeners = CopyOnWriteArraySet<DockExpandedListener>()
    private val gridColumnsListeners = CopyOnWriteArraySet<GridColumnsListener>()
    private val cardStyleListeners = CopyOnWriteArraySet<CardStyleListener>()
    private val loudnessListeners = CopyOnWriteArraySet<LoudnessModeListener>()
    private val statusBarListeners = CopyOnWriteArraySet<StatusBarListener>()
    private val tabletModeListeners = CopyOnWriteArraySet<TabletModeListener>()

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
            val changed = loudnessMode != normalized
            prefs?.edit()
                ?.putString(KEY_LOUDNESS_MODE, normalized)
                ?.putBoolean(KEY_AUDIO_BALANCE, normalized != LOUDNESS_OFF)
                ?.apply()
            if (changed) {
                for (listener in loudnessListeners) {
                    listener.onLoudnessModeChanged(normalized)
                }
            }
        }

    fun addLoudnessModeListener(listener: LoudnessModeListener) {
        loudnessListeners.add(listener)
    }

    fun removeLoudnessModeListener(listener: LoudnessModeListener) {
        loudnessListeners.remove(listener)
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

    /** 0 = 默认自适应, 1 = 单列 (全局), 2 = 双列 (全局) */
    var homeGridColumns: Int
        get() = (prefs?.getInt(KEY_HOME_GRID_COLS, 0) ?: 0).coerceIn(0, 2)
        set(value) {
            val next = value.coerceIn(0, 2)
            if (homeGridColumns == next) return
            prefs?.edit()?.putInt(KEY_HOME_GRID_COLS, next)?.apply()
            for (listener in gridColumnsListeners) {
                listener.onGridColumnsChanged()
            }
        }

    /** 0 = 默认自适应, 1 = 单列 (全局), 2 = 双列 (全局) */
    var dynamicGridColumns: Int
        get() = (prefs?.getInt(KEY_DYNAMIC_GRID_COLS, 0) ?: 0).coerceIn(0, 2)
        set(value) {
            val next = value.coerceIn(0, 2)
            if (dynamicGridColumns == next) return
            prefs?.edit()?.putInt(KEY_DYNAMIC_GRID_COLS, next)?.apply()
            for (listener in gridColumnsListeners) {
                listener.onGridColumnsChanged()
            }
        }

    fun addGridColumnsListener(listener: GridColumnsListener) {
        gridColumnsListeners.add(listener)
    }

    fun removeGridColumnsListener(listener: GridColumnsListener) {
        gridColumnsListeners.remove(listener)
    }

    /** true = 卡片样式, false = 非卡片经典封面+文字样式 (默认) */
    var videoCardStyleEnabled: Boolean
        get() = prefs?.getBoolean(KEY_VIDEO_CARD_STYLE, false) ?: false
        set(value) {
            if (videoCardStyleEnabled == value) return
            prefs?.edit()?.putBoolean(KEY_VIDEO_CARD_STYLE, value)?.apply()
            for (listener in cardStyleListeners) {
                listener.onCardStyleChanged()
            }
        }

    fun addCardStyleListener(listener: CardStyleListener) {
        cardStyleListeners.add(listener)
    }

    fun removeCardStyleListener(listener: CardStyleListener) {
        cardStyleListeners.remove(listener)
    }

    /** -1 = 自动（无挖孔等效关闭，挖孔等效全局），0 = 关闭，1 = 全局，2 = 仅浏览 */
    var statusBarPreference: Int
        get() = prefs?.getInt(KEY_STATUS_BAR_PREF, STATUS_BAR_AUTO) ?: STATUS_BAR_AUTO
        set(value) {
            val normalized = when (value) {
                STATUS_BAR_HIDE, STATUS_BAR_SHOW, STATUS_BAR_BROWSE_ONLY -> value
                else -> STATUS_BAR_AUTO
            }
            val prevMode = effectiveStatusBarMode
            prefs?.edit()?.putInt(KEY_STATUS_BAR_PREF, normalized)?.apply()
            val nextMode = effectiveStatusBarMode
            if (prevMode != nextMode) {
                val showBrowse = shouldShowStatusBar(inVideoDetail = false)
                for (listener in statusBarListeners) {
                    listener.onStatusBarPreferenceChanged(showBrowse)
                }
            }
        }

    val effectiveStatusBarMode: Int
        get() = when (statusBarPreference) {
            STATUS_BAR_HIDE -> STATUS_BAR_HIDE
            STATUS_BAR_SHOW -> STATUS_BAR_SHOW
            STATUS_BAR_BROWSE_ONLY -> STATUS_BAR_BROWSE_ONLY
            else -> if (detectedDisplayCutout) STATUS_BAR_SHOW else STATUS_BAR_HIDE
        }

    fun statusBarModeTitle(mode: Int = effectiveStatusBarMode): String = when (mode) {
        STATUS_BAR_BROWSE_ONLY -> "仅浏览"
        STATUS_BAR_SHOW -> "全局"
        else -> "关闭"
    }

    fun shouldShowStatusBar(inVideoDetail: Boolean): Boolean = when (effectiveStatusBarMode) {
        STATUS_BAR_SHOW -> true
        STATUS_BAR_BROWSE_ONLY -> !inVideoDetail
        else -> false
    }

    var showStatusBarEffective: Boolean
        get() = shouldShowStatusBar(inVideoDetail = false)
        set(value) {
            statusBarPreference = if (value) STATUS_BAR_SHOW else STATUS_BAR_HIDE
        }

    fun hasDetectedDisplayCutout(): Boolean = detectedDisplayCutout

    fun updateDetectedDisplayCutout(hasCutout: Boolean): Boolean {
        val prevMode = effectiveStatusBarMode
        detectedDisplayCutout = hasCutout
        val nextMode = effectiveStatusBarMode
        if (prevMode != nextMode) {
            val showBrowse = shouldShowStatusBar(inVideoDetail = false)
            for (listener in statusBarListeners) {
                listener.onStatusBarPreferenceChanged(showBrowse)
            }
            return true
        }
        return false
    }

    fun addStatusBarListener(listener: StatusBarListener) {
        statusBarListeners.add(listener)
    }

    fun removeStatusBarListener(listener: StatusBarListener) {
        statusBarListeners.remove(listener)
    }

    fun detectAndRecordFoldableDevice(context: Context): Boolean {
        val p = prefs ?: context.applicationContext.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE).also { prefs = it }
        if (p.getBoolean(KEY_FOLDABLE_DETECTED, false)) return true
        val hasHingeSensor = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
            runCatching { context.packageManager.hasSystemFeature(PackageManager.FEATURE_SENSOR_HINGE_ANGLE) }.getOrDefault(false)
        val cfg = context.resources.configuration
        val swDp = cfg.smallestScreenWidthDp
        if (swDp in 1 until 600) seenPhoneSmallestWidth = true
        if (swDp >= 600) seenLargeSmallestWidth = true
        val observedFoldTransition = seenPhoneSmallestWidth && seenLargeSmallestWidth
        val wDp = cfg.screenWidthDp
        val hDp = cfg.screenHeightDp
        val maxD = maxOf(wDp, hDp)
        val minD = minOf(wDp, hDp).coerceAtLeast(1)
        val isSquareUnfolded = swDp >= 580 && (maxD.toFloat() / minD.toFloat()) <= 1.28f
        val detected = hasHingeSensor || observedFoldTransition || isSquareUnfolded
        if (detected) {
            p.edit().putBoolean(KEY_FOLDABLE_DETECTED, true).apply()
        }
        return detected
    }

    fun isFoldableDevice(context: Context): Boolean = detectAndRecordFoldableDevice(context)

    var foldableTabletModeEnabled: Boolean
        get() = prefs?.getBoolean(KEY_FOLDABLE_TABLET_MODE, false) ?: false
        set(value) {
            if (foldableTabletModeEnabled == value) return
            prefs?.edit()?.putBoolean(KEY_FOLDABLE_TABLET_MODE, value)?.apply()
            for (listener in tabletModeListeners) {
                listener.onTabletModeChanged(value)
            }
        }

    fun isFoldableTabletModeActive(widthDp: Int): Boolean =
        foldableTabletModeEnabled && widthDp >= 580

    fun addTabletModeListener(listener: TabletModeListener) {
        tabletModeListeners.add(listener)
    }

    fun removeTabletModeListener(listener: TabletModeListener) {
        tabletModeListeners.remove(listener)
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
