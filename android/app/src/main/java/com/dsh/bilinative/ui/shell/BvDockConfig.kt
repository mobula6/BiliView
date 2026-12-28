package com.dsh.bilinative.ui.shell

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.CopyOnWriteArraySet

enum class DockStatusMode(val code: String, val label: String) {
    AUTO("auto", "自动"),
    TIME_AND_BATTERY("both", "时间+电量"),
    TIME_ONLY("time", "仅时间"),
    BATTERY_ONLY("battery", "仅电量"),
    OFF("off", "关闭");

    companion object {
        fun fromCode(code: String?): DockStatusMode =
            entries.firstOrNull { it.code == code } ?: AUTO
    }
}

enum class DockTrailingMode(val code: String, val label: String) {
    THEME("theme", "深浅主题"),
    BATTERY("battery", "电池"),
    TIME("time", "时间"),
    TIME_AND_BATTERY("time_battery", "时间+电池"),
    NONE("none", "隐藏");

    companion object {
        fun fromCode(code: String?): DockTrailingMode =
            entries.firstOrNull { it.code == code } ?: THEME
    }
}

data class DockCustomConfig(
    val orderedIds: List<String>,
    val hiddenIds: Set<String>,
    val statusMode: DockStatusMode,
    val trailingMode: DockTrailingMode,
)

/**
 * Persistent customization store for floating Dock navigation item order/visibility,
 * leading status display mode, and trailing widget slot.
 */
object BvDockConfig {
    private const val PREF_NAME = "biliview_prefs"
    internal const val PREF_KEY = "BiliViewDockCustomConfigV1"
    private const val LOCKED_NAV_ID = "me"
    private const val MIN_VISIBLE_ITEMS = 2

    val CANONICAL_IDS: List<String> = listOf("home", "popular", "dynamic", "search", "me")
    private val CANONICAL_SET: Set<String> = CANONICAL_IDS.toSet()

    fun interface Listener {
        fun onDockConfigChanged(config: DockCustomConfig)
    }

    private val listeners = CopyOnWriteArraySet<Listener>()
    private var prefs: SharedPreferences? = null

    @Volatile
    private var config: DockCustomConfig = defaultConfig()

    fun init(context: Context) {
        val p = context.applicationContext.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
        prefs = p
        val raw = p.getString(PREF_KEY, null)
        config = if (raw.isNullOrBlank()) {
            defaultConfig()
        } else {
            parseJson(raw)
        }
    }

    fun current(): DockCustomConfig = config

    fun visibleNavIds(): List<String> {
        val cfg = config
        return cfg.orderedIds.filter { it !in cfg.hiddenIds }
    }

    fun isVisible(id: String): Boolean {
        val cfg = config
        return id in CANONICAL_SET && id !in cfg.hiddenIds
    }

    fun update(next: DockCustomConfig) {
        val normalized = normalize(next)
        if (normalized == config) return
        config = normalized
        persist(normalized)
        for (listener in listeners) {
            listener.onDockConfigChanged(normalized)
        }
    }

    fun setOrder(orderedIds: List<String>) {
        val cur = config
        update(cur.copy(orderedIds = orderedIds))
    }

    fun setItemVisible(id: String, visible: Boolean): Boolean {
        if (id !in CANONICAL_SET) return false
        val cur = config
        if (!visible) {
            if (id == LOCKED_NAV_ID) return false
            val currentlyVisible = cur.orderedIds.count { it !in cur.hiddenIds }
            if (id !in cur.hiddenIds && currentlyVisible <= MIN_VISIBLE_ITEMS) {
                return false
            }
            update(cur.copy(hiddenIds = cur.hiddenIds + id))
        } else {
            update(cur.copy(hiddenIds = cur.hiddenIds - id))
        }
        return true
    }

    fun setStatusMode(mode: DockStatusMode) {
        update(config.copy(statusMode = mode))
    }

    fun setTrailingMode(mode: DockTrailingMode) {
        update(config.copy(trailingMode = mode))
    }

    fun resetDefaults() {
        update(defaultConfig())
    }

    fun summaryLabel(): String = "${visibleNavIds().size} 项 · ${config.trailingMode.label}"

    fun addListener(listener: Listener) {
        listeners.add(listener)
    }

    fun removeListener(listener: Listener) {
        listeners.remove(listener)
    }

    private fun defaultConfig(): DockCustomConfig = DockCustomConfig(
        orderedIds = CANONICAL_IDS,
        hiddenIds = emptySet(),
        statusMode = DockStatusMode.AUTO,
        trailingMode = DockTrailingMode.THEME,
    )

    private fun normalize(raw: DockCustomConfig): DockCustomConfig {
        val normalizedOrder = ArrayList<String>(CANONICAL_IDS.size)
        val seen = HashSet<String>(CANONICAL_IDS.size)
        for (id in raw.orderedIds) {
            if (id in CANONICAL_SET && seen.add(id)) {
                normalizedOrder.add(id)
            }
        }
        for (id in CANONICAL_IDS) {
            if (seen.add(id)) {
                normalizedOrder.add(id)
            }
        }

        val normalizedHidden = LinkedHashSet<String>()
        for (id in raw.hiddenIds) {
            if (id in CANONICAL_SET && id != LOCKED_NAV_ID) {
                normalizedHidden.add(id)
            }
        }

        var visibleCount = normalizedOrder.count { it !in normalizedHidden }
        if (visibleCount < MIN_VISIBLE_ITEMS) {
            for (id in normalizedOrder.asReversed()) {
                if (normalizedHidden.remove(id)) {
                    visibleCount++
                    if (visibleCount >= MIN_VISIBLE_ITEMS) break
                }
            }
        }

        return DockCustomConfig(
            orderedIds = normalizedOrder.toList(),
            hiddenIds = normalizedHidden.toSet(),
            statusMode = raw.statusMode,
            trailingMode = raw.trailingMode,
        )
    }

    private fun persist(cfg: DockCustomConfig) {
        val obj = JSONObject().apply {
            put("orderedIds", JSONArray(cfg.orderedIds))
            put("hiddenIds", JSONArray(cfg.hiddenIds.toList()))
            put("statusMode", cfg.statusMode.code)
            put("trailingMode", cfg.trailingMode.code)
        }
        prefs?.edit()?.putString(PREF_KEY, obj.toString())?.apply()
    }

    private fun parseJson(raw: String): DockCustomConfig {
        return try {
            val obj = JSONObject(raw)
            val ordered = ArrayList<String>()
            val ordArr = obj.optJSONArray("orderedIds")
            if (ordArr != null) {
                for (i in 0 until ordArr.length()) {
                    val s = ordArr.optString(i, "")
                    if (s.isNotEmpty()) ordered.add(s)
                }
            }
            val hidden = LinkedHashSet<String>()
            val hidArr = obj.optJSONArray("hiddenIds")
            if (hidArr != null) {
                for (i in 0 until hidArr.length()) {
                    val s = hidArr.optString(i, "")
                    if (s.isNotEmpty()) hidden.add(s)
                }
            }
            val statusMode = DockStatusMode.fromCode(obj.optString("statusMode", DockStatusMode.AUTO.code))
            val trailingMode = DockTrailingMode.fromCode(obj.optString("trailingMode", DockTrailingMode.THEME.code))
            normalize(
                DockCustomConfig(
                    orderedIds = ordered,
                    hiddenIds = hidden,
                    statusMode = statusMode,
                    trailingMode = trailingMode,
                ),
            )
        } catch (_: Throwable) {
            defaultConfig()
        }
    }
}
