package com.dsh.bilinative.ui.player

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Typeface
import android.view.Choreographer
import android.view.View
import androidx.media3.exoplayer.ExoPlayer
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.DanmakuRenderItem
import com.dsh.bilinative.net.BvHttpClient
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * 60fps Choreographer-driven double-stroke Canvas Danmaku overlay.
 * Passes dp dimensions into Rust `bili_danmaku_tick` so lane density and margins
 * match iOS 1:1, with zero per-frame object allocations inside `onDraw`.
 */
class DanmakuView(
    context: Context,
    private val danmakuHandle: Long,
) : View(context) {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val density = resources.displayMetrics.density

    var isDanmakuEnabled: Boolean = true
        private set
    var opacityPercent: Int = 88
        private set
    var fontScalePercent: Int = 100
        private set
    var displayAreaPercent: Int = 50
        private set
    var densityPercent: Int = 1
        private set

    private var player: ExoPlayer? = null
    private var currentCid: Long = 0L
    private var currentAid: Long = 0L
    private var sessionGen = 0
    private val loadedSegments = HashSet<Int>()
    private val inflightSegments = HashSet<Int>()
    private var visibleItems: List<DanmakuRenderItem> = emptyList()
    private var running = false
    private var lastFrameNs = 0L
    private var lastHadItems = false
    private var externalZoomScale: Float = 1f

    private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Typeface.create("sans-serif-medium", Typeface.BOLD)
    }
    private val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Typeface.create("sans-serif-medium", Typeface.BOLD)
        style = Paint.Style.STROKE
        strokeJoin = Paint.Join.ROUND
        color = 0xCC000000.toInt()
    }

    private val frameCallback = object : Choreographer.FrameCallback {
        override fun doFrame(frameTimeNanos: Long) {
            if (!running) return
            val intervalNs = when {
                !lastHadItems -> 200_000_000L // 5Hz check while screen has 0 visible danmaku
                BvPlaybackSettings.powerSaverMode -> 32_500_000L // 30fps in power saver
                else -> 15_500_000L // 60fps when danmaku active
            }
            if (frameTimeNanos - lastFrameNs >= intervalNs) {
                lastFrameNs = frameTimeNanos
                stepFrame()
            }
            if (running) {
                Choreographer.getInstance().postFrameCallback(this)
            }
        }
    }

    init {
        BvPlaybackSettings.init(context)
        syncFromPrefs()
    }

    fun syncFromPrefs() {
        isDanmakuEnabled = BvPlaybackSettings.danmakuEnabled
        opacityPercent = BvPlaybackSettings.danmakuOpacity
        fontScalePercent = BvPlaybackSettings.danmakuFontScale
        displayAreaPercent = BvPlaybackSettings.danmakuArea
        densityPercent = BvPlaybackSettings.danmakuDensity
        pushConfigToRust()
        if (!isDanmakuEnabled) {
            stopLoop()
            visibleItems = emptyList()
            invalidate()
        }
    }

    fun attachPlayer(exo: ExoPlayer) {
        player = exo
    }

    fun resetSession(cid: Long, aid: Long) {
        currentCid = cid
        currentAid = aid
        sessionGen++
        loadedSegments.clear()
        inflightSegments.clear()
        visibleItems = emptyList()
        invalidate()
        if (isDanmakuEnabled && cid > 0L) {
            ensureSegmentLoaded(1)
        }
    }

    fun setDanmakuEnabled(enabled: Boolean) {
        BvPlaybackSettings.danmakuEnabled = enabled
        if (isDanmakuEnabled == enabled) return
        isDanmakuEnabled = enabled
        pushConfigToRust()
        if (!enabled) {
            stopLoop()
            visibleItems = emptyList()
            invalidate()
        } else if (currentCid > 0L) {
            val seg = ((player?.currentPosition ?: 0L) / 360_000L).toInt() + 1
            ensureSegmentLoaded(seg)
            if (player?.isPlaying == true) startLoop()
        }
    }

    fun updateSettings(
        opacity: Int = opacityPercent,
        fontScale: Int = fontScalePercent,
        area: Int = displayAreaPercent,
        densityLevel: Int = densityPercent,
    ) {
        opacityPercent = opacity.coerceIn(20, 100)
        fontScalePercent = fontScale.coerceIn(80, 140)
        displayAreaPercent = area.coerceIn(25, 100)
        densityPercent = densityLevel.coerceIn(0, 2)
        BvPlaybackSettings.danmakuOpacity = opacityPercent
        BvPlaybackSettings.danmakuFontScale = fontScalePercent
        BvPlaybackSettings.danmakuArea = displayAreaPercent
        BvPlaybackSettings.danmakuDensity = densityPercent
        pushConfigToRust()
    }

    fun setPlaying(playing: Boolean) {
        if (playing && isDanmakuEnabled && isAttachedToWindow && visibility == VISIBLE) {
            startLoop()
        } else {
            stopLoop()
        }
    }

    private fun pushConfigToRust() {
        BiliCore.danmakuConfigure(danmakuHandle, BvPlaybackSettings.buildDanmakuConfigJson())
    }

    private fun startLoop() {
        if (running || !isDanmakuEnabled) return
        running = true
        lastFrameNs = 0L
        Choreographer.getInstance().postFrameCallback(frameCallback)
    }

    private fun stopLoop() {
        if (!running) return
        running = false
        Choreographer.getInstance().removeFrameCallback(frameCallback)
    }

    fun setExternalZoomScale(scale: Float) {
        val clamped = scale.coerceIn(0.5f, 4f)
        if (kotlin.math.abs(externalZoomScale - clamped) < 0.002f) return
        externalZoomScale = clamped
        if (isDanmakuEnabled && width > 0 && height > 0) {
            lastFrameNs = System.nanoTime()
            stepFrame(forceInvalidate = true)
        }
    }

    fun stepFrameImmediate() {
        stepFrame(forceInvalidate = true)
    }

    private fun stepFrame(forceInvalidate: Boolean = false) {
        val p = player ?: return
        if (!isDanmakuEnabled || width <= 0 || height <= 0) return
        val timeMs = p.currentPosition.coerceAtLeast(0L)
        val seg = (timeMs / 360_000L).toInt() + 1
        if (seg >= 1 && !loadedSegments.contains(seg) && !inflightSegments.contains(seg)) {
            ensureSegmentLoaded(seg)
        }
        val zoom = externalZoomScale
        val widthDp = (width * zoom) / density.toDouble()
        val heightDp = (height * zoom) / density.toDouble()
        val json = BiliCore.danmakuTick(danmakuHandle, timeMs, widthDp, heightDp, 18.0)
        visibleItems = BiliModels.parseDanmakuTick(json)
        val hasNow = visibleItems.isNotEmpty()
        if (forceInvalidate || hasNow || lastHadItems) {
            invalidate()
        }
        lastHadItems = hasNow
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w > 0 && h > 0 && (w != oldw || h != oldh) && isDanmakuEnabled) {
            BiliCore.danmakuSeek(danmakuHandle, (player?.currentPosition ?: 0L).coerceAtLeast(0L))
            lastFrameNs = System.nanoTime()
            stepFrameImmediate()
        }
    }

    override fun onVisibilityChanged(changedView: View, visibility: Int) {
        super.onVisibilityChanged(changedView, visibility)
        if (visibility != VISIBLE) stopLoop()
    }

    private fun ensureSegmentLoaded(segment: Int) {
        val cid = currentCid
        val aid = currentAid
        if (cid <= 0L || loadedSegments.contains(segment) || inflightSegments.contains(segment)) return
        inflightSegments.add(segment)
        val gen = sessionGen
        scope.launch {
            val url = BiliCore.apiDanmakuSegmentUrl(cid, aid, segment)
            if (url == null) {
                inflightSegments.remove(segment)
                return@launch
            }
            val bytes = BvHttpClient.rawGetBytes(url, accountSlot = -2).getOrNull()
            inflightSegments.remove(segment)
            if (gen != sessionGen || bytes == null || bytes.isEmpty()) return@launch
            BiliCore.danmakuIngest(danmakuHandle, segment, bytes)
            loadedSegments.add(segment)
        }
    }

    override fun onDraw(canvas: Canvas) {
        if (!isDanmakuEnabled || visibleItems.isEmpty()) return
        val zoom = externalZoomScale
        val scaled = kotlin.math.abs(zoom - 1f) > 0.002f
        if (scaled) {
            canvas.save()
            val inv = 1f / zoom
            canvas.scale(inv, inv)
        }
        val alphaInt = (opacityPercent * 255 / 100).coerceIn(25, 255)
        strokePaint.alpha = (alphaInt * 0.85f).toInt()

        for (i in visibleItems.indices) {
            val item = visibleItems[i]
            val textSizePx = item.fontSize * density
            fillPaint.textSize = textSizePx
            strokePaint.textSize = textSizePx
            strokePaint.strokeWidth = (textSizePx * 0.13f).coerceAtLeast(2f)
            fillPaint.color = item.colorInt
            fillPaint.alpha = alphaInt

            val drawX = item.x * density
            // Baseline offset inside slot height
            val baselineY = item.y * density + textSizePx * 1.05f
            canvas.drawText(item.text, drawX, baselineY, strokePaint)
            canvas.drawText(item.text, drawX, baselineY, fillPaint)
        }
        if (scaled) {
            canvas.restore()
        }
    }

    override fun onDetachedFromWindow() {
        stopLoop()
        scope.cancel()
        super.onDetachedFromWindow()
    }
}
