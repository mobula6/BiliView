package com.dsh.bilinative.ui.player

import android.content.Context
import android.view.Gravity
import android.widget.FrameLayout
import android.widget.TextView
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.SubtitleCue
import com.dsh.bilinative.core.SubtitleTrackInfo
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvComponents
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

class SubtitleView(context: Context) : FrameLayout(context) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val cueView = TextView(context)

    private var tracks: List<SubtitleTrackInfo> = emptyList()
    private var selectedIndex: Int = -1
    private var cues: List<SubtitleCue> = emptyList()
    private var gen = 0

    var hasTracks: Boolean = false
        private set

    init {
        cueView.apply {
            gravity = Gravity.CENTER
            setPadding(BvTheme.dp(12), BvTheme.dp(6), BvTheme.dp(12), BvTheme.dp(6))
            BvTheme.applyText(this, TextRole.PlayerControl, ColorRole.PlayerMenuText)
            background = BvComponents.roundedBg(ColorRole.PlayerMenuScrim, BvTheme.Radius.CONTROL)
            visibility = GONE
        }
        addView(
            cueView,
            LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply {
                bottomMargin = BvTheme.dp(18)
                leftMargin = BvTheme.dp(24)
                rightMargin = BvTheme.dp(24)
            }
        )
    }

    fun clearForSwitch() {
        ++gen
        tracks = emptyList()
        cues = emptyList()
        selectedIndex = -1
        hasTracks = false
        cueView.visibility = GONE
    }

    fun loadForVideo(aid: Long, cid: Long, bvid: String, onTracksReady: (List<SubtitleTrackInfo>) -> Unit) {
        val currentGen = ++gen
        tracks = emptyList()
        cues = emptyList()
        selectedIndex = -1
        hasTracks = false
        cueView.visibility = GONE

        scope.launch {
            val url = BiliCore.apiPlayerV2Url(aid, cid, bvid) ?: return@launch
            val body = BvHttpClient.rawGet(url, accountSlot = -1).getOrNull() ?: return@launch
            if (currentGen != gen) return@launch
            val parsed = BiliModels.parseSubtitleTracks(BiliCore.parseSubtitleTracks(body))
            tracks = parsed
            hasTracks = parsed.isNotEmpty()
            if (parsed.isNotEmpty() && BvPlaybackSettings.subtitleEnabled) {
                val prefLan = BvPlaybackSettings.subtitlePreferredLan
                val idx = if (prefLan.isNotBlank()) {
                    parsed.indexOfFirst { it.lang == prefLan }.let { if (it >= 0) it else 0 }
                } else {
                    0
                }
                selectTrack(idx, userInitiated = false)
            }
            onTracksReady(parsed)
        }
    }

    fun availableTracks(): List<SubtitleTrackInfo> = tracks
    fun activeTrackIndex(): Int = selectedIndex

    fun selectTrack(index: Int, userInitiated: Boolean = false) {
        if (index < 0 || index >= tracks.size) {
            selectedIndex = -1
            cues = emptyList()
            cueView.visibility = GONE
            if (userInitiated) {
                BvPlaybackSettings.subtitleEnabled = false
            }
            return
        }
        selectedIndex = index
        val track = tracks[index]
        if (userInitiated) {
            BvPlaybackSettings.subtitleEnabled = true
            if (track.lang.isNotBlank()) {
                BvPlaybackSettings.subtitlePreferredLan = track.lang
            }
        }
        val currentGen = ++gen
        scope.launch {
            val raw = BvHttpClient.rawGet(track.url, accountSlot = -2).getOrNull() ?: return@launch
            if (currentGen != gen) return@launch
            val parsed = BiliCore.parseSubtitleBcc(raw) ?: return@launch
            cues = BiliModels.parseSubtitleCues(parsed)
        }
    }

    fun updateTime(positionMs: Long) {
        if (selectedIndex < 0 || cues.isEmpty()) {
            if (cueView.visibility != GONE) cueView.visibility = GONE
            return
        }
        val active = findCue(positionMs)
        if (active == null) {
            if (cueView.visibility != GONE) cueView.visibility = GONE
        } else {
            if (cueView.text != active.content) cueView.text = active.content
            if (cueView.visibility != VISIBLE) cueView.visibility = VISIBLE
        }
    }

    private fun findCue(ms: Long): SubtitleCue? {
        var lo = 0
        var hi = cues.lastIndex
        while (lo <= hi) {
            val mid = (lo + hi) ushr 1
            val c = cues[mid]
            when {
                ms < c.fromMs -> hi = mid - 1
                ms > c.toMs -> lo = mid + 1
                else -> return c
            }
        }
        return null
    }

    override fun onDetachedFromWindow() {
        scope.cancel()
        super.onDetachedFromWindow()
    }
}
