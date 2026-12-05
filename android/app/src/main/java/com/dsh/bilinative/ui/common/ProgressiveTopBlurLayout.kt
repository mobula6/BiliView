package com.dsh.bilinative.ui.common

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.graphics.RectF
import android.view.View
import android.widget.FrameLayout
import androidx.recyclerview.widget.GridLayoutManager
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvGlassBackdropCoordinator
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.ui.feed.VideoCardView
import com.dsh.bilinative.ui.player.BvPlaybackSettings
import kotlin.math.roundToInt

/**
 * Low-overhead Pure Progressive Gaussian Blur over the top ~7.5% of scrollable Home/Popular feeds:
 * - Zero `saveLayer` FBOs and single `super.dispatchDraw(canvas)` pass (hardware `SRC_OVER` strip)
 * - Static pre-baked opaque `bgStripBmp` makes capture 100% opaque (zero sharp-edge gutter leaks)
 * - Single-call fused Rust `bili_progressive_top_blur` at `~2.2dp/texel` replaces 3 blurs + 3 Skia mask passes
 * - Double-buffered output bitmaps (`progBlurBmpA` / `progBlurBmpB`) prevent HWUI texture contention
 * - Direct `VideoCardView.drawIntoBlurStrip` fast-path captures only elements inside `[0, capH]`
 */
class ProgressiveTopBlurLayout(context: Context) : FrameLayout(context) {

    private companion object {
        const val TOP_EDGE_FRACTION = 0.075f
        const val IDLE_DECODED_COVER_REFRESH_MS = 280L
    }

    private var attachedRecycler: RecyclerView? = null
    private var isCapturingStrip = false

    private var bufW = 0
    private var bufCapH = 0
    private var bufZoneH = 0

    private var bgStripBmp: Bitmap? = null
    private var bgStripCanvas: Canvas? = null
    private var capBmp: Bitmap? = null
    private var capCanvas: Canvas? = null
    private var progBlurBmpA: Bitmap? = null
    private var progBlurBmpB: Bitmap? = null
    private var useProgA = true
    private var activeProgBmp: Bitmap? = null

    private var bgStripValid = false
    private var bgCachedW = 0
    private var bgCachedCapH = 0
    private var bgCachedRootW = 0
    private var bgCachedRootH = 0
    private var bgCachedOffsetX = 0
    private var bgCachedOffsetY = 0
    private var bgCachedDark = false
    private var bgCachedMode = -1
    private var bgCachedDimBits = 0
    private var bgCachedBlur = false
    private var bgCachedBaseBmp: Bitmap? = null

    private var stripDirty = true
    private var lastStrengthBucket = -1

    private val copySrcPaint = Paint().apply {
        xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC)
    }
    private val filterDrawPaint = Paint(Paint.FILTER_BITMAP_FLAG)

    private val srcRectTemp = Rect()
    private val dstRectTemp = RectF()
    private val srcOffsetTemp = IntArray(4)

    private val idleRefreshRunnable = Runnable {
        if (isAttachedToWindow && width > 0 && height > 0) {
            stripDirty = true
            invalidate()
        }
    }

    private val scrollListener = object : RecyclerView.OnScrollListener() {
        override fun onScrolled(recyclerView: RecyclerView, dx: Int, dy: Int) {
            if (dy != 0 && width > 0) {
                removeCallbacks(idleRefreshRunnable)
                stripDirty = true
                invalidate()
            }
        }

        override fun onScrollStateChanged(recyclerView: RecyclerView, newState: Int) {
            when (newState) {
                RecyclerView.SCROLL_STATE_IDLE -> {
                    if (width > 0) {
                        stripDirty = true
                        invalidate()
                        removeCallbacks(idleRefreshRunnable)
                        postDelayed(idleRefreshRunnable, IDLE_DECODED_COVER_REFRESH_MS)
                    }
                }
                else -> removeCallbacks(idleRefreshRunnable)
            }
        }
    }

    init {
        setWillNotDraw(false)
        clipChildren = true
        clipToPadding = false
        background = null
    }

    fun attachRecyclerView(rv: RecyclerView) {
        if (attachedRecycler === rv) return
        attachedRecycler?.removeOnScrollListener(scrollListener)
        attachedRecycler = rv
        rv.addOnScrollListener(scrollListener)
        stripDirty = true
    }

    fun invalidateBackdropAndBlur() {
        bgStripValid = false
        stripDirty = true
        invalidate()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        attachedRecycler?.let { rv ->
            rv.removeOnScrollListener(scrollListener)
            rv.addOnScrollListener(scrollListener)
        }
        bgStripValid = false
        stripDirty = true
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        bgStripValid = false
        stripDirty = true
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        super.onLayout(changed, left, top, right, bottom)
        stripDirty = true
    }

    override fun canScrollVertically(direction: Int): Boolean {
        return attachedRecycler?.canScrollVertically(direction) ?: super.canScrollVertically(direction)
    }

    private fun computeZoneHeightPx(): Int {
        if (height <= 0) return BvTheme.dp(48)
        return (height * TOP_EDGE_FRACTION).roundToInt().coerceIn(BvTheme.dp(32), BvTheme.dp(88))
    }

    private fun computeActivationStrength(): Float {
        val rv = attachedRecycler ?: return 0f
        if (rv.childCount == 0) return 0f
        val lm = rv.layoutManager
        val firstPos = when (lm) {
            is GridLayoutManager -> lm.findFirstVisibleItemPosition()
            is LinearLayoutManager -> lm.findFirstVisibleItemPosition()
            else -> RecyclerView.NO_POSITION
        }
        if (firstPos == RecyclerView.NO_POSITION) return 0f
        if (firstPos > 0) return 1f
        val firstView = lm?.findViewByPosition(0) ?: rv.getChildAt(0) ?: return 0f
        val scrolledPx = (rv.paddingTop - firstView.top).toFloat().coerceAtLeast(0f)
        val rampPx = BvTheme.dpF(18f).coerceAtLeast(1f)
        return (scrolledPx / rampPx).coerceIn(0f, 1f)
    }

    private fun ensureStripBuffers(w: Int, zoneH: Int, capH: Int): Boolean {
        val texelPx = BvTheme.dpF(2.2f).coerceAtLeast(2f)
        val bw = ((w / texelPx).roundToInt().coerceIn(64, 240)) and 1.inv()
        val capBh = ((capH / texelPx).roundToInt().coerceIn(20, 52)) and 1.inv()
        val zoneBh = (capBh * (zoneH.toFloat() / capH.toFloat())).roundToInt().coerceIn(8, capBh)

        if (bufW == bw && bufCapH == capBh && bufZoneH == zoneBh &&
            bgStripBmp != null && capBmp != null &&
            progBlurBmpA != null && progBlurBmpB != null
        ) {
            return true
        }

        releaseBuffers()
        return try {
            bgStripBmp = Bitmap.createBitmap(bw, capBh, Bitmap.Config.ARGB_8888).also { bgStripCanvas = Canvas(it) }
            capBmp = Bitmap.createBitmap(bw, capBh, Bitmap.Config.ARGB_8888).also { capCanvas = Canvas(it) }
            progBlurBmpA = Bitmap.createBitmap(bw, zoneBh, Bitmap.Config.ARGB_8888)
            progBlurBmpB = Bitmap.createBitmap(bw, zoneBh, Bitmap.Config.ARGB_8888)
            bufW = bw
            bufCapH = capBh
            bufZoneH = zoneBh
            bgStripValid = false
            stripDirty = true
            useProgA = true
            activeProgBmp = null
            true
        } catch (_: Throwable) {
            releaseBuffers()
            false
        }
    }

    private fun resolveSourceOffset(w: Int, h: Int, out: IntArray) {
        val source = BvGlassBackdropCoordinator.getSource()
        if (source == null || source.width <= 0 || source.height <= 0) {
            out[0] = 0
            out[1] = 0
            out[2] = w
            out[3] = h
            return
        }
        var ox = 0
        var oy = 0
        var cur: View? = this
        var found = false
        while (cur != null) {
            if (cur === source) {
                found = true
                break
            }
            ox += cur.left
            oy += cur.top
            cur = cur.parent as? View
        }
        if (found) {
            out[0] = ox
            out[1] = oy
            out[2] = source.width
            out[3] = source.height
        } else {
            out[0] = 0
            out[1] = 0
            out[2] = w
            out[3] = h
        }
    }

    private fun ensureStaticBackgroundStrip(w: Int, capH: Int) {
        val bgCanvas = bgStripCanvas ?: return
        resolveSourceOffset(w, height, srcOffsetTemp)
        val ox = srcOffsetTemp[0]
        val oy = srcOffsetTemp[1]
        val rootW = srcOffsetTemp[2]
        val rootH = srcOffsetTemp[3]
        val dark = BvTheme.isDark
        val mode = BvBackgroundManager.mode
        val dimBits = BvBackgroundManager.dimLevel.toBits()
        val effBlur = BvBackgroundManager.isEffectiveBlur()
        val baseBmp = BvBackgroundManager.getCachedBaseBitmap(context)

        if (bgStripValid &&
            bgCachedW == w &&
            bgCachedCapH == capH &&
            bgCachedRootW == rootW &&
            bgCachedRootH == rootH &&
            bgCachedOffsetX == ox &&
            bgCachedOffsetY == oy &&
            bgCachedDark == dark &&
            bgCachedMode == mode &&
            bgCachedDimBits == dimBits &&
            bgCachedBlur == effBlur &&
            bgCachedBaseBmp === baseBmp
        ) {
            return
        }

        BvBackgroundManager.drawBackdropSlice(
            context = context,
            canvas = bgCanvas,
            dstW = bufW,
            dstH = bufCapH,
            rootW = rootW,
            rootH = rootH,
            offsetX = ox,
            offsetY = oy,
            scaleX = bufW.toFloat() / w.toFloat(),
            scaleY = bufCapH.toFloat() / capH.toFloat(),
        )

        bgStripValid = true
        bgCachedW = w
        bgCachedCapH = capH
        bgCachedRootW = rootW
        bgCachedRootH = rootH
        bgCachedOffsetX = ox
        bgCachedOffsetY = oy
        bgCachedDark = dark
        bgCachedMode = mode
        bgCachedDimBits = dimBits
        bgCachedBlur = effBlur
        bgCachedBaseBmp = baseBmp
        stripDirty = true
    }

    private fun captureTopBand(rv: RecyclerView, w: Int, capH: Int): Boolean {
        val bgBmp = bgStripBmp ?: return false
        val cCanvas = capCanvas ?: return false

        cCanvas.drawBitmap(bgBmp, 0f, 0f, copySrcPaint)
        val save = cCanvas.save()
        cCanvas.scale(bufW.toFloat() / w.toFloat(), bufCapH.toFloat() / capH.toFloat())
        cCanvas.clipRect(0, 0, w, capH)
        isCapturingStrip = true
        try {
            val rvX = rv.left.toFloat()
            val rvY = rv.top.toFloat()
            val count = rv.childCount
            for (i in 0 until count) {
                val child = rv.getChildAt(i) ?: continue
                if (child.visibility != View.VISIBLE || child.alpha <= 0.01f) continue
                val childTop = rvY + child.top + child.translationY
                val childBottom = childTop + child.height * child.scaleY
                if (childBottom <= 0f || childTop >= capH) continue

                val childLeft = rvX + child.left + child.translationX
                val childSave = cCanvas.save()
                cCanvas.translate(childLeft, childTop)
                if (child is VideoCardView &&
                    !child.isNotInterestedOverlayVisible &&
                    child.scaleX == 1f &&
                    child.scaleY == 1f &&
                    child.alpha >= 0.99f
                ) {
                    child.drawIntoBlurStrip(cCanvas, -childTop, capH.toFloat() - childTop)
                } else {
                    if (child.scaleX != 1f || child.scaleY != 1f) {
                        cCanvas.scale(child.scaleX, child.scaleY, child.pivotX, child.pivotY)
                    }
                    child.draw(cCanvas)
                }
                cCanvas.restoreToCount(childSave)
            }
        } finally {
            isCapturingStrip = false
            cCanvas.restoreToCount(save)
        }
        return true
    }

    private fun updateProgressiveStrip(rv: RecyclerView, w: Int, capH: Int, strength: Float) {
        val cBmp = capBmp ?: return
        val dst = if (useProgA) progBlurBmpA else progBlurBmpB
        if (dst == null) return
        if (!captureTopBand(rv, w, capH)) return
        if (BiliCore.progressiveTopBlur(cBmp, dst, strength)) {
            useProgA = !useProgA
            activeProgBmp = dst
            stripDirty = false
        }
    }

    override fun dispatchDraw(canvas: Canvas) {
        super.dispatchDraw(canvas)

        val rv = attachedRecycler
        if (isCapturingStrip ||
            BvGlassBackdropCoordinator.isCapturing ||
            rv == null ||
            width <= 0 ||
            height <= 0 ||
            BvPlaybackSettings.powerSaverMode ||
            BvTheme.isLowRamDevice ||
            BvTheme.reduceTransparency
        ) {
            return
        }

        val strength = computeActivationStrength()
        if (strength <= 0.005f) {
            lastStrengthBucket = 0
            return
        }

        val zoneH = computeZoneHeightPx()
        val capH = (zoneH + BvTheme.dp(28)).coerceAtMost(height)
        if (!ensureStripBuffers(width, zoneH, capH)) return

        ensureStaticBackgroundStrip(width, capH)
        val bucket = (strength * 32f).roundToInt().coerceIn(0, 32)
        if (stripDirty || activeProgBmp == null || bucket != lastStrengthBucket) {
            lastStrengthBucket = bucket
            updateProgressiveStrip(rv, width, capH, strength)
        }

        val strip = activeProgBmp ?: return
        if (strip.isRecycled) return
        srcRectTemp.set(0, 0, bufW, bufZoneH)
        dstRectTemp.set(0f, 0f, width.toFloat(), zoneH.toFloat())
        canvas.drawBitmap(strip, srcRectTemp, dstRectTemp, filterDrawPaint)
    }

    private fun releaseBuffers() {
        bgStripCanvas = null
        capCanvas = null
        activeProgBmp = null
        bgStripBmp?.recycle(); bgStripBmp = null
        capBmp?.recycle(); capBmp = null
        progBlurBmpA?.recycle(); progBlurBmpA = null
        progBlurBmpB?.recycle(); progBlurBmpB = null
        bufW = 0
        bufCapH = 0
        bufZoneH = 0
        bgStripValid = false
        bgCachedBaseBmp = null
    }

    override fun onDetachedFromWindow() {
        removeCallbacks(idleRefreshRunnable)
        attachedRecycler?.removeOnScrollListener(scrollListener)
        releaseBuffers()
        super.onDetachedFromWindow()
    }
}
