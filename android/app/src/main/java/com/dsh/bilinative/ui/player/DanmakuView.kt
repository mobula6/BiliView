package com.dsh.bilinative.ui.player

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Typeface
import android.util.LruCache
import android.view.Choreographer
import android.view.View
import androidx.media3.exoplayer.ExoPlayer
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.DanmakuRenderItem
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.theme.BvTheme
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.ceil

/**
 * Native-VSYNC Choreographer-driven Danmaku overlay:
 * - Zero-cap frame interval (`0L`) when active so 60/80/90/120/144Hz panels render at full VSYNC
 * - Phase-locked Choreographer smooth clock eliminating ExoPlayer position step jitter
 * - Zero-JSON `danmakuAdvance` fast path (parses JSON only when active set revision changes)
 * - 6 MB offscreen LRU sprite cache turning stroke+fill text into single GPU `drawBitmap` blits
 */
class DanmakuView(
    context: Context,
    private val danmakuHandle: Long,
) : View(context) {

    private data class DanmakuSprite(
        val bitmap: Bitmap,
        val padPx: Float,
        val topPadPx: Float,
    )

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

    // Revision & VSYNC smooth-clock state
    private var lastSyncedRevision = -1L
    private var cachedWidthDp = 0.0
    private var clockAnchored = false
    private var lastClockFrameNs = 0L
    private var lastTargetSpeed = 1.0
    private var filteredSpeed = 1.0
    private var lastActualPosMs = 0.0
    private var speedSamplePosMs = 0.0
    private var speedSampleNs = 0L
    private var speedTransitionUntilNs = 0L
    private var smoothTimeMs = 0.0

    // Rolling FPS telemetry for Video Stats HUD
    private var fpsWindowStartNs = 0L
    private var fpsFrameCount = 0
    private var measuredFps = 0f

    private val useSpriteCache = !BvTheme.isLowRamDevice
    private val spriteCache = object : LruCache<String, DanmakuSprite>(6 * 1024) {
        override fun sizeOf(key: String, value: DanmakuSprite): Int =
            (value.bitmap.allocationByteCount / 1024).coerceAtLeast(1)
    }

    private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Typeface.create("sans-serif-medium", Typeface.BOLD)
    }
    private val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Typeface.create("sans-serif-medium", Typeface.BOLD)
        style = Paint.Style.STROKE
        strokeJoin = Paint.Join.ROUND
        color = 0xCC000000.toInt()
    }
    private val spritePaint = Paint(Paint.FILTER_BITMAP_FLAG)

    private val frameCallback = object : Choreographer.FrameCallback {
        override fun doFrame(frameTimeNanos: Long) {
            if (!running) return
            val intervalNs = when {
                !lastHadItems -> 160_000_000L // idle check while 0 visible danmaku
                BvPlaybackSettings.powerSaverMode -> 32_500_000L // 30fps in power saver
                else -> 0L // follow native display VSYNC (60/80/90/120Hz)
            }
            if (intervalNs == 0L || frameTimeNanos - lastFrameNs >= intervalNs) {
                lastFrameNs = frameTimeNanos
                stepFrame(frameTimeNanos = frameTimeNanos)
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

    fun currentMeasuredFps(): Float = measuredFps

    fun displayRefreshRateHz(): Float {
        return try {
            display?.refreshRate?.takeIf { it > 1f } ?: 60f
        } catch (_: Throwable) {
            60f
        }
    }

    fun syncFromPrefs() {
        val prevScale = fontScalePercent
        isDanmakuEnabled = BvPlaybackSettings.danmakuEnabled
        opacityPercent = BvPlaybackSettings.danmakuOpacity
        fontScalePercent = BvPlaybackSettings.danmakuFontScale
        displayAreaPercent = BvPlaybackSettings.danmakuArea
        densityPercent = BvPlaybackSettings.danmakuDensity
        if (prevScale != fontScalePercent) {
            spriteCache.evictAll()
        }
        lastSyncedRevision = -1L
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
        spriteCache.evictAll()
        lastSyncedRevision = -1L
        clockAnchored = false
        lastClockFrameNs = 0L
        speedSampleNs = 0L
        speedTransitionUntilNs = 0L
        lastActualPosMs = 0.0
        smoothTimeMs = 0.0
        measuredFps = 0f
        fpsWindowStartNs = 0L
        fpsFrameCount = 0
        invalidate()
        if (isDanmakuEnabled && cid > 0L) {
            ensureSegmentLoaded(1)
        }
    }

    fun setDanmakuEnabled(enabled: Boolean) {
        BvPlaybackSettings.danmakuEnabled = enabled
        if (isDanmakuEnabled == enabled) return
        isDanmakuEnabled = enabled
        lastSyncedRevision = -1L
        pushConfigToRust()
        if (!enabled) {
            stopLoop()
            visibleItems = emptyList()
            spriteCache.evictAll()
            measuredFps = 0f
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
        val clampedScale = fontScale.coerceIn(80, 140)
        if (clampedScale != fontScalePercent) {
            spriteCache.evictAll()
        }
        opacityPercent = opacity.coerceIn(20, 100)
        fontScalePercent = clampedScale
        displayAreaPercent = area.coerceIn(25, 100)
        densityPercent = densityLevel.coerceIn(0, 2)
        BvPlaybackSettings.danmakuOpacity = opacityPercent
        BvPlaybackSettings.danmakuFontScale = fontScalePercent
        BvPlaybackSettings.danmakuArea = displayAreaPercent
        BvPlaybackSettings.danmakuDensity = densityPercent
        lastSyncedRevision = -1L
        pushConfigToRust()
    }

    fun setPlaying(playing: Boolean) {
        if (playing && isDanmakuEnabled && isAttachedToWindow && visibility == VISIBLE) {
            startLoop()
        } else {
            clockAnchored = false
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
        clockAnchored = false
        lastClockFrameNs = 0L
        speedSampleNs = 0L
        speedTransitionUntilNs = 0L
        fpsWindowStartNs = 0L
        fpsFrameCount = 0
        Choreographer.getInstance().postFrameCallback(frameCallback)
    }

    private fun stopLoop() {
        if (!running) return
        running = false
        clockAnchored = false
        lastClockFrameNs = 0L
        speedSampleNs = 0L
        speedTransitionUntilNs = 0L
        Choreographer.getInstance().removeFrameCallback(frameCallback)
    }

    fun setExternalZoomScale(scale: Float) {
        val clamped = scale.coerceIn(0.5f, 4f)
        if (abs(externalZoomScale - clamped) < 0.002f) return
        externalZoomScale = clamped
        lastSyncedRevision = -1L
        if (isDanmakuEnabled && width > 0 && height > 0) {
            val nowNs = System.nanoTime()
            lastFrameNs = nowNs
            stepFrame(frameTimeNanos = nowNs, forceInvalidate = true)
        }
    }

    fun stepFrameImmediate() {
        lastSyncedRevision = -1L
        stepFrame(frameTimeNanos = System.nanoTime(), forceInvalidate = true)
    }

    fun onSeekTo(targetMs: Long) {
        val target = targetMs.coerceAtLeast(0L).toDouble()
        clockAnchored = false
        smoothTimeMs = target
        lastActualPosMs = target
        speedSampleNs = 0L
        speedTransitionUntilNs = 0L
        lastSyncedRevision = -1L
        if (isDanmakuEnabled && width > 0 && height > 0) {
            val nowNs = System.nanoTime()
            lastFrameNs = nowNs
            stepFrame(frameTimeNanos = nowNs, forceInvalidate = true)
        }
    }

    private fun advanceSmoothClock(p: ExoPlayer, frameTimeNanos: Long): Double {
        val actualMs = p.currentPosition.coerceAtLeast(0L).toDouble()
        val targetSpeed = p.playbackParameters.speed.coerceIn(0.25f, 4.0f).toDouble()
        if (!p.isPlaying) {
            clockAnchored = false
            smoothTimeMs = actualMs
            filteredSpeed = targetSpeed
            lastTargetSpeed = targetSpeed
            lastActualPosMs = actualMs
            speedSampleNs = 0L
            speedTransitionUntilNs = 0L
            return actualMs
        }
        if (!clockAnchored) {
            clockAnchored = true
            smoothTimeMs = actualMs
            lastClockFrameNs = frameTimeNanos
            filteredSpeed = targetSpeed
            lastTargetSpeed = targetSpeed
            lastActualPosMs = actualMs
            speedSamplePosMs = actualMs
            speedSampleNs = frameTimeNanos
            speedTransitionUntilNs = 0L
            return smoothTimeMs
        }

        val dtMs = ((frameTimeNanos - lastClockFrameNs) / 1_000_000.0).coerceIn(0.0, 120.0)
        lastClockFrameNs = frameTimeNanos

        if (abs(targetSpeed - lastTargetSpeed) > 0.01) {
            // Keep smoothTimeMs & filteredSpeed continuous when entering/exiting 2x
            // while AudioTrack drains the buffered PCM queue at the previous rate.
            lastTargetSpeed = targetSpeed
            speedTransitionUntilNs = frameTimeNanos + 700_000_000L
            speedSamplePosMs = actualMs
            speedSampleNs = frameTimeNanos
        }

        val isLargeJump = abs(actualMs - smoothTimeMs) > 650.0 || actualMs < lastActualPosMs - 250.0
        lastActualPosMs = actualMs
        if (isLargeJump) {
            smoothTimeMs = actualMs
            filteredSpeed = targetSpeed
            speedSamplePosMs = actualMs
            speedSampleNs = frameTimeNanos
            speedTransitionUntilNs = 0L
            return smoothTimeMs
        }

        if (speedSampleNs == 0L) {
            speedSamplePosMs = actualMs
            speedSampleNs = frameTimeNanos
        } else if (frameTimeNanos - speedSampleNs >= 45_000_000L) {
            val winWallMs = (frameTimeNanos - speedSampleNs) / 1_000_000.0
            val winMediaMs = actualMs - speedSamplePosMs
            val obsRate = (winMediaMs / winWallMs).coerceIn(0.25, 4.0)
            speedSamplePosMs = actualMs
            speedSampleNs = frameTimeNanos
            if (frameTimeNanos < speedTransitionUntilNs) {
                val lo = (minOf(filteredSpeed, targetSpeed) * 0.90).coerceAtLeast(0.25)
                val hi = (maxOf(filteredSpeed, targetSpeed) * 1.10).coerceAtMost(4.0)
                filteredSpeed = (filteredSpeed + (obsRate - filteredSpeed) * 0.45).coerceIn(lo, hi)
            } else {
                filteredSpeed += (targetSpeed - filteredSpeed) * 0.35
            }
        }

        val err = actualMs - smoothTimeMs
        val phaseGain = if (frameTimeNanos < speedTransitionUntilNs) 0.0025 else 0.0040
        val phaseAdjust = (err * phaseGain).coerceIn(-filteredSpeed * 0.35, filteredSpeed * 0.45)
        val effectiveRate = (filteredSpeed + phaseAdjust).coerceAtLeast(0.25)
        smoothTimeMs += dtMs * effectiveRate
        return smoothTimeMs
    }

    private fun recordFrameTelemetry(frameTimeNanos: Long, activeRendering: Boolean) {
        if (!activeRendering) {
            fpsWindowStartNs = 0L
            fpsFrameCount = 0
            return
        }
        if (fpsWindowStartNs == 0L) {
            fpsWindowStartNs = frameTimeNanos
            fpsFrameCount = 1
            return
        }
        fpsFrameCount++
        val elapsedNs = frameTimeNanos - fpsWindowStartNs
        if (elapsedNs >= 500_000_000L) {
            measuredFps = (fpsFrameCount * 1_000_000_000.0 / elapsedNs.toDouble()).toFloat()
            fpsWindowStartNs = frameTimeNanos
            fpsFrameCount = 0
        }
    }

    private fun stepFrame(frameTimeNanos: Long = System.nanoTime(), forceInvalidate: Boolean = false) {
        val p = player ?: return
        if (!isDanmakuEnabled || width <= 0 || height <= 0) return

        val clockMs = advanceSmoothClock(p, frameTimeNanos)
        val timeMs = clockMs.toLong().coerceAtLeast(0L)
        val seg = (timeMs / 360_000L).toInt() + 1
        if (seg >= 1 && !loadedSegments.contains(seg) && !inflightSegments.contains(seg)) {
            ensureSegmentLoaded(seg)
        }

        val zoom = externalZoomScale
        val widthDp = (width * zoom) / density.toDouble()
        val heightDp = (height * zoom) / density.toDouble()
        cachedWidthDp = widthDp

        val token = BiliCore.danmakuAdvance(danmakuHandle, timeMs, widthDp, heightDp, 18.0)
        val rev = token ushr 1
        val hasNow = (token and 1L) != 0L

        if (!hasNow) {
            if (forceInvalidate || visibleItems.isNotEmpty() || lastHadItems) {
                visibleItems = emptyList()
                activeSpriteById.clear()
                lastSyncedRevision = rev
                invalidate()
            } else {
                lastSyncedRevision = rev
            }
            lastHadItems = false
            recordFrameTelemetry(frameTimeNanos, activeRendering = false)
            return
        }

        val revChanged = rev != lastSyncedRevision
        if (forceInvalidate || revChanged || visibleItems.isEmpty()) {
            val json = BiliCore.danmakuTick(danmakuHandle, timeMs, widthDp, heightDp, 18.0)
            visibleItems = BiliModels.parseDanmakuTick(json)
            if (activeSpriteById.size > 160) {
                activeSpriteById.clear()
            }
            lastSyncedRevision = rev
        }

        val hasScrolling = visibleItems.any { it.mode == 1 }
        if (forceInvalidate || hasScrolling || revChanged || !lastHadItems) {
            invalidate()
        }
        lastHadItems = visibleItems.isNotEmpty()
        recordFrameTelemetry(frameTimeNanos, activeRendering = lastHadItems && p.isPlaying && !BvPlaybackSettings.powerSaverMode)
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w > 0 && h > 0 && (w != oldw || h != oldh) && isDanmakuEnabled) {
            BiliCore.danmakuSeek(danmakuHandle, (player?.currentPosition ?: 0L).coerceAtLeast(0L))
            lastSyncedRevision = -1L
            clockAnchored = false
            val nowNs = System.nanoTime()
            lastFrameNs = nowNs
            stepFrame(frameTimeNanos = nowNs, forceInvalidate = true)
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
            val bytes = BvHttpClient.rawGetBytes(url).getOrNull()
            inflightSegments.remove(segment)
            if (gen != sessionGen || bytes == null || bytes.isEmpty()) return@launch
            BiliCore.danmakuIngest(danmakuHandle, segment, bytes)
            loadedSegments.add(segment)
            lastSyncedRevision = -1L
        }
    }

    private val activeSpriteById = HashMap<Long, DanmakuSprite>(96)
    private var lastSpriteTextSizeInt = -1

    private fun obtainSprite(item: DanmakuRenderItem, textSizePx: Float): DanmakuSprite? {
        if (!useSpriteCache || item.text.isEmpty()) return null
        val sizeInt = textSizePx.toInt()
        if (lastSpriteTextSizeInt != sizeInt) {
            activeSpriteById.clear()
            lastSpriteTextSizeInt = sizeInt
        }
        val fastKey = item.id
        if (fastKey != 0L) {
            activeSpriteById[fastKey]?.let { cached ->
                if (!cached.bitmap.isRecycled) return cached
                activeSpriteById.remove(fastKey)
            }
        }
        val key = "${sizeInt}_${item.colorInt}_${item.text}"
        spriteCache.get(key)?.let { hit ->
            if (!hit.bitmap.isRecycled) {
                if (fastKey != 0L) activeSpriteById[fastKey] = hit
                return hit
            }
        }

        fillPaint.textSize = textSizePx
        strokePaint.textSize = textSizePx
        val strokeW = (textSizePx * 0.13f).coerceAtLeast(2f)
        strokePaint.strokeWidth = strokeW

        val textW = fillPaint.measureText(item.text)
        val padPx = ceil((strokeW * 0.7f).toDouble()).toFloat() + 2f
        val topPadPx = ceil((textSizePx * 1.12f).toDouble()).toFloat() + padPx
        val bottomPadPx = ceil((textSizePx * 0.35f).toDouble()).toFloat() + padPx
        val bmpW = ceil((textW + padPx * 2f).toDouble()).toInt()
        val bmpH = ceil((topPadPx + bottomPadPx).toDouble()).toInt()
        if (bmpW <= 0 || bmpH <= 0 || bmpW > 2048 || bmpH > 256) return null

        val bmp = try {
            Bitmap.createBitmap(bmpW, bmpH, Bitmap.Config.ARGB_8888)
        } catch (_: Throwable) {
            return null
        }
        val c = Canvas(bmp)
        strokePaint.alpha = 217
        fillPaint.color = item.colorInt
        fillPaint.alpha = 255
        c.drawText(item.text, padPx, topPadPx, strokePaint)
        c.drawText(item.text, padPx, topPadPx, fillPaint)

        val sprite = DanmakuSprite(bmp, padPx, topPadPx)
        spriteCache.put(key, sprite)
        if (fastKey != 0L) activeSpriteById[fastKey] = sprite
        return sprite
    }

    override fun onDraw(canvas: Canvas) {
        if (!isDanmakuEnabled || visibleItems.isEmpty()) return
        val zoom = externalZoomScale
        val scaled = abs(zoom - 1f) > 0.002f
        if (scaled) {
            canvas.save()
            val inv = 1f / zoom
            canvas.scale(inv, inv)
        }
        val alphaInt = (opacityPercent * 255 / 100).coerceIn(25, 255)
        val widthDp = cachedWidthDp.takeIf { it > 1.0 } ?: ((width * zoom) / density.toDouble())
        val clockMs = smoothTimeMs
        spritePaint.alpha = alphaInt

        for (i in visibleItems.indices) {
            val item = visibleItems[i]
            val textSizePx = item.fontSize * density
            val drawX = if (item.mode == 1 && item.lifeMs > 0L) {
                val age = clockMs - item.spawnMs
                val xDp = widthDp - (age / item.lifeMs.toDouble()) * (widthDp + item.width.toDouble())
                (xDp * density).toFloat()
            } else {
                item.x * density
            }
            val baselineY = item.y * density + textSizePx * 1.05f
            val sprite = obtainSprite(item, textSizePx)
            if (sprite != null) {
                canvas.drawBitmap(sprite.bitmap, drawX - sprite.padPx, baselineY - sprite.topPadPx, spritePaint)
            } else {
                fillPaint.textSize = textSizePx
                strokePaint.textSize = textSizePx
                strokePaint.strokeWidth = (textSizePx * 0.13f).coerceAtLeast(2f)
                strokePaint.alpha = (alphaInt * 0.85f).toInt()
                fillPaint.color = item.colorInt
                fillPaint.alpha = alphaInt
                canvas.drawText(item.text, drawX, baselineY, strokePaint)
                canvas.drawText(item.text, drawX, baselineY, fillPaint)
            }
        }
        if (scaled) {
            canvas.restore()
        }
    }

    override fun onDetachedFromWindow() {
        stopLoop()
        spriteCache.evictAll()
        scope.cancel()
        super.onDetachedFromWindow()
    }
}
