package com.dsh.bilinative.theme

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Process
import android.os.SystemClock
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.View
import android.view.ViewOutlineProvider
import android.view.Window
import android.widget.FrameLayout
import androidx.core.graphics.ColorUtils
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.ui.player.BvPlaybackSettings
import java.lang.ref.WeakReference
import java.util.concurrent.CopyOnWriteArraySet
import kotlin.math.abs
import kotlin.math.roundToInt

enum class BlurBackend {
    SYNC_RUST_DP_ISOTROPIC,
    ASYNC_RUST_HANDLER,
}

interface FastGlassBackdropProvider {
    fun drawFastGlassBackdrop(canvas: Canvas, srcLeft: Int, srcTop: Int, srcRight: Int, srcBottom: Int): Boolean
}

/**
 * Event-driven low-power coordinator for frosted backdrop capture across active BvGlassView surfaces.
 * Uses zero ViewTreeObserver.OnPreDrawListener wakeups when idle.
 */
object BvGlassBackdropCoordinator {
    private var sourceRef: WeakReference<View>? = null
    private val listeners = CopyOnWriteArraySet<WeakReference<BvGlassView>>()
    private var lastInvalidateUptime = 0L
    private var accumulatedScrollPx = 0

    @Volatile
    var isCapturing: Boolean = false
        internal set

    @JvmField
    internal var activeCapturingView: View? = null

    @JvmField
    var benchmarkBackend: BlurBackend = BlurBackend.SYNC_RUST_DP_ISOTROPIC

    private val blurThread: HandlerThread by lazy {
        HandlerThread("bv-glass-blur", Process.THREAD_PRIORITY_BACKGROUND).apply { start() }
    }

    internal val blurHandler: Handler by lazy {
        Handler(blurThread.looper)
    }

    fun setBackdropSource(source: View) {
        val old = sourceRef?.get()
        if (old === source) return
        sourceRef = WeakReference(source)
        invalidateAll()
    }

    internal fun getSource(): View? = sourceRef?.get()

    internal fun register(view: BvGlassView) {
        listeners.removeIf { it.get() == null || it.get() === view }
        listeners.add(WeakReference(view))
    }

    internal fun unregister(view: BvGlassView) {
        listeners.removeIf { it.get() == null || it.get() === view }
    }

    fun notifyContentScrolled(deltaY: Int) {
        if (isCapturing || BvPlaybackSettings.powerSaverMode || BvTheme.reduceTransparency || BvTheme.isLowRamDevice) {
            return
        }
        accumulatedScrollPx += abs(deltaY)
        val thresholdPx = BvTheme.dp(1).coerceAtLeast(1)
        if (accumulatedScrollPx < thresholdPx) return
        val now = SystemClock.uptimeMillis()
        if (now - lastInvalidateUptime < 12L) return
        accumulatedScrollPx = 0
        lastInvalidateUptime = now
        postVisibleUpdates(forceCapture = true, immediateInvalidate = true)
    }

    fun notifyScrollIdle() {
        if (isCapturing || BvPlaybackSettings.powerSaverMode || BvTheme.reduceTransparency || BvTheme.isLowRamDevice) {
            return
        }
        accumulatedScrollPx = 0
        lastInvalidateUptime = SystemClock.uptimeMillis()
        postVisibleUpdates(forceCapture = true)
    }

    fun notifyTransitionFrame() {
        if (isCapturing || BvPlaybackSettings.powerSaverMode || BvTheme.reduceTransparency || BvTheme.isLowRamDevice) {
            return
        }
        val now = SystemClock.uptimeMillis()
        if (now - lastInvalidateUptime < 16L) return
        lastInvalidateUptime = now
        postVisibleUpdates(forceCapture = true)
    }

    private fun postVisibleUpdates(forceCapture: Boolean, immediateInvalidate: Boolean = false) {
        for (ref in listeners) {
            val v = ref.get()
            if (v != null && v.isShown && v.enableLiveBlur && v.alpha > 0.01f && !v.isAnimationFrozen()) {
                if (forceCapture) v.resetCaptureThrottle()
                if (immediateInvalidate) v.invalidate() else v.postInvalidateOnAnimation()
            }
        }
    }

    fun invalidateAll() {
        accumulatedScrollPx = 0
        for (ref in listeners) {
            val v = ref.get() ?: continue
            if (!v.enableLiveBlur) continue
            v.resetCaptureThrottle()
            v.invalidate()
        }
    }

    fun notifyPowerSaverChanged() {
        accumulatedScrollPx = 0
        for (ref in listeners) {
            val v = ref.get() ?: continue
            v.applyTheme()
        }
    }
}

/**
 * Real translucent frosted glass container matching iOS UIVisualEffectView:
 * - Anti-aliased outline clipping (`clipToOutline = true`) + `BitmapShader` rounded rect (zero `clipPath` jaggies)
 * - Unified DPI-independent dp-isotropic `3.2dp/texel` 3-pass fixed-point Rust blur across Android 8–16
 * - Animation freeze-and-crop (`setAnimationFreeze(true)`) so Dock collapse/expand/drag NEVER flashes or stretches
 * - Async full-frame `PixelCopy` backdrop capture over hardware `SurfaceView` video for fullscreen drawers & player popups
 */
open class BvGlassView @JvmOverloads constructor(
    context: Context,
    private var radiusDp: Float = BvTheme.Radius.DOCK,
    private var tintRole: ColorRole = ColorRole.DockGlassTint,
    private var opaqueFallbackRole: ColorRole = ColorRole.BackgroundElevated,
    private var borderRole: ColorRole = ColorRole.DockGlassBorder,
    private var blurRadiusPx: Int = 6,
) : FrameLayout(context) {

    private companion object {
        const val TEXEL_DP = 3.2f
        const val MIN_BUF_PX = 8
        const val MAX_BUF_PX = 200
        const val OVERSCAN_PAD_DP = 12
        const val SURFACE_COPY_SRC_W = 96
        const val SURFACE_COPY_SRC_H = 54
        const val SURFACE_COPY_BLUR_RADIUS = 7
    }

    private val boundsF = RectF()
    private val windowLocSelf = IntArray(2)
    private val windowLocSource = IntArray(2)
    private val windowLocRoot = IntArray(2)
    private val surfaceLoc = IntArray(2)
    private val decorLoc = IntArray(2)
    private val shaderMatrix = Matrix()

    private val shaderPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val tintPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }

    private val bufferLock = Any()
    private val asyncBlurLock = Any()
    private var stagingBitmap: Bitmap? = null
    private var stagingCanvas: Canvas? = null
    private var workBitmap: Bitmap? = null
    private var workCanvas: Canvas? = null
    private var workShader: BitmapShader? = null
    private var asyncInBitmap: Bitmap? = null
    private var asyncInCanvas: Canvas? = null
    private var displayBitmap: Bitmap? = null
    private var displayCanvas: Canvas? = null
    private var displayShader: BitmapShader? = null
    private val copyRectTemp = Rect()

    private var surfaceFullFrameBmp: Bitmap? = null
    private var surfaceCopyStageBmp: Bitmap? = null
    private var surfaceCopyStageCanvas: Canvas? = null
    private var surfaceCopyAccumBmp: Bitmap? = null
    private var surfaceCopyAccumCanvas: Canvas? = null
    private var surfaceCopyBufA: Bitmap? = null
    private var surfaceCopyBufACanvas: Canvas? = null
    private var surfaceCopyShaderA: BitmapShader? = null
    private var surfaceCopyBufB: Bitmap? = null
    private var surfaceCopyBufBCanvas: Canvas? = null
    private var surfaceCopyShaderB: BitmapShader? = null
    private var surfaceCopyUseA = true
    private var surfaceCopyW = 0
    private var surfaceCopyH = 0
    @Volatile
    private var surfaceCopyInFlight = false
    @Volatile
    private var hasSurfaceCopyFrame = false
    private val surfaceCopyDrawPaint = Paint(Paint.FILTER_BITMAP_FLAG).apply {
        xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC)
    }
    private val surfaceBlendSrcPaint = Paint().apply {
        xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC)
    }
    private val surfaceBlendEmaPaint = Paint().apply {
        alpha = 180
    }
    private val stageSrcRect = Rect()
    private val stageDstRect = Rect()
    private val glassRegionMatrix = Matrix()
    private val glassRegionSrcF = RectF()
    private val glassRegionDstF = RectF()
    private val glassRegionPaint = Paint(Paint.FILTER_BITMAP_FLAG)

    @Volatile
    var displayFrameGen: Int = 0
        private set

    // Captured source-space rectangle corresponding to displayBitmap (used for freeze-and-crop world mapping)
    private var dispSrcOriginX = 0f
    private var dispSrcOriginY = 0f
    private var dispSrcWidth = 0f
    private var dispSrcHeight = 0f
    private var dispValidW = 0
    private var dispValidH = 0
    private var isSurfaceCopyDisplay = false
    private var capturedForDarkTheme: Boolean = BvTheme.isDark

    private var lastCaptureMs = 0L
    private var draggingBorder: Boolean = false
    private var shadowEnabled: Boolean = true
    private var shadowElevationDp: Float = 6f
    private var animationFrozen: Boolean = false
    private var transitionLockedFreeze: Boolean = false
    private var lockedSelfSrcX: Float = 0f
    private var lockedSelfSrcY: Float = 0f
    @Volatile
    private var blurInFlight: Boolean = false
    @Volatile
    private var attachedToWin: Boolean = false

    var useSolidThemeBackdrop: Boolean = false
        set(value) {
            if (field != value) {
                field = value
                lastCaptureMs = 0L
                invalidate()
            }
        }

    var customBackdropSource: View? = null
        set(value) {
            if (field !== value) {
                field = value
                lastCaptureMs = 0L
                invalidate()
            }
        }

    var drawGlassBackground: Boolean = true
        set(value) {
            if (field != value) {
                field = value
                applyShadowElevation()
                invalidate()
            }
        }

    var enableLiveBlur: Boolean = true
        set(value) {
            if (field != value) {
                field = value
                if (!value) {
                    releaseBackdropBuffers()
                }
                applyGlassSurface()
            }
        }

    init {
        setWillNotDraw(false)
        clipToPadding = false
        clipToOutline = true
        outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(view: View, outline: android.graphics.Outline) {
                if (view.width <= 0 || view.height <= 0) return
                val r = BvTheme.dpF(radiusDp).coerceAtMost(minOf(view.width, view.height) * 0.5f)
                if (r <= 0.5f) {
                    outline.setRect(0, 0, view.width, view.height)
                } else {
                    outline.setRoundRect(0, 0, view.width, view.height, r)
                }
                outline.alpha = if (shouldUseLiveBlur()) 0.30f else 0.65f
            }
        }
        applyGlassSurface()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        attachedToWin = true
        BvGlassBackdropCoordinator.register(this)
    }

    override fun onDetachedFromWindow() {
        attachedToWin = false
        super.onDetachedFromWindow()
        BvGlassBackdropCoordinator.unregister(this)
        releaseBackdropBuffers()
    }

    private fun releaseSurfaceCopyBuffersLocked() {
        val disp = displayBitmap
        if (disp != null && (disp === surfaceCopyBufA || disp === surfaceCopyBufB)) {
            displayBitmap = null
            displayShader = null
        }
        surfaceCopyStageCanvas = null
        surfaceCopyAccumCanvas = null
        surfaceCopyBufACanvas = null
        surfaceCopyBufBCanvas = null
        surfaceCopyShaderA = null
        surfaceCopyShaderB = null
        if (!surfaceCopyInFlight) {
            surfaceFullFrameBmp?.recycle()
            surfaceCopyStageBmp?.recycle()
        }
        surfaceFullFrameBmp = null
        surfaceCopyStageBmp = null
        surfaceCopyAccumBmp?.recycle(); surfaceCopyAccumBmp = null
        surfaceCopyBufA?.recycle(); surfaceCopyBufA = null
        surfaceCopyBufB?.recycle(); surfaceCopyBufB = null
        surfaceCopyW = 0
        surfaceCopyH = 0
        surfaceCopyInFlight = false
        hasSurfaceCopyFrame = false
    }

    private fun releaseBackdropBuffers() {
        synchronized(asyncBlurLock) {
            asyncInCanvas = null
            asyncInBitmap?.recycle()
            asyncInBitmap = null
        }
        synchronized(bufferLock) {
            blurInFlight = false
            stagingCanvas = null
            workCanvas = null
            workShader = null
            displayCanvas = null
            displayShader = null
            stagingBitmap?.recycle()
            stagingBitmap = null
            workBitmap?.recycle()
            workBitmap = null
            releaseSurfaceCopyBuffersLocked()
            displayBitmap?.recycle()
            displayBitmap = null
            dispValidW = 0
            dispValidH = 0
        }
    }

    fun setShadowEnabled(enabled: Boolean) {
        if (shadowEnabled != enabled) {
            shadowEnabled = enabled
            applyShadowElevation()
        }
    }

    fun setShadowElevationDp(dp: Float) {
        val next = dp.coerceAtLeast(0f)
        if (shadowElevationDp != next) {
            shadowElevationDp = next
            applyShadowElevation()
        }
    }

    fun isAnimationFrozen(): Boolean = animationFrozen || transitionLockedFreeze

    fun setTransitionLockedFreeze(locked: Boolean) {
        if (transitionLockedFreeze == locked) return
        if (locked) {
            val source = customBackdropSource ?: BvGlassBackdropCoordinator.getSource()
            var curSrcX = 0f
            var curSrcY = 0f
            if (source != null) {
                getLocationInWindow(windowLocSelf)
                source.getLocationInWindow(windowLocSource)
                curSrcX = (windowLocSelf[0] - windowLocSource[0]).toFloat()
                curSrcY = (windowLocSelf[1] - windowLocSource[1]).toFloat()
                val needsInitial = synchronized(bufferLock) {
                    val bmp = displayBitmap
                    bmp == null || bmp.isRecycled || capturedForDarkTheme != BvTheme.isDark
                }
                if (needsInitial && isShown && width > 0 && height > 0 && shouldUseLiveBlur() && !isSurfaceCopyDisplay) {
                    lastCaptureMs = 0L
                    refreshBackdropIfNeeded(curSrcX, curSrcY)
                }
            }
            lockedSelfSrcX = curSrcX
            lockedSelfSrcY = curSrcY
            transitionLockedFreeze = true
            return
        }
        transitionLockedFreeze = false
    }

    fun needsBackdropRefresh(): Boolean {
        if (!shouldUseLiveBlur() || isSurfaceCopyDisplay) return false
        synchronized(bufferLock) {
            val bmp = displayBitmap
            if (bmp == null || bmp.isRecycled) return true
            return capturedForDarkTheme != BvTheme.isDark
        }
    }

    fun refreshBackdropForTransitionLock(srcX: Float, srcY: Float) {
        lockedSelfSrcX = srcX
        lockedSelfSrcY = srcY
        transitionLockedFreeze = true
        if (!shouldUseLiveBlur() || isSurfaceCopyDisplay || width <= 0 || height <= 0) return
        val source = customBackdropSource ?: BvGlassBackdropCoordinator.getSource() ?: return
        if (!source.isShown || source.width <= 0 || source.height <= 0) return
        val wasAnimFrozen = animationFrozen
        animationFrozen = false
        transitionLockedFreeze = false
        lastCaptureMs = 0L
        try {
            refreshBackdropIfNeeded(srcX, srcY)
        } finally {
            animationFrozen = wasAnimFrozen
            transitionLockedFreeze = true
        }
        invalidate()
    }

    fun setAnimationFreeze(frozen: Boolean) {
        if (animationFrozen == frozen) return
        if (frozen) {
            animationFrozen = true
            return
        }
        var covered = false
        if (!isSurfaceCopyDisplay && width > 0 && height > 0) {
            val source = customBackdropSource ?: BvGlassBackdropCoordinator.getSource()
            if (source != null) {
                getLocationInWindow(windowLocSelf)
                source.getLocationInWindow(windowLocSource)
                val curSrcX = (windowLocSelf[0] - windowLocSource[0]).toFloat()
                val curSrcY = (windowLocSelf[1] - windowLocSource[1]).toFloat()
                synchronized(bufferLock) {
                    val bmp = displayBitmap
                    if (bmp != null && !bmp.isRecycled && dispSrcWidth > 0f && dispSrcHeight > 0f) {
                        covered = curSrcX >= dispSrcOriginX - 1f &&
                            curSrcY >= dispSrcOriginY - 1f &&
                            curSrcX + width <= dispSrcOriginX + dispSrcWidth + 1f &&
                            curSrcY + height <= dispSrcOriginY + dispSrcHeight + 1f
                    }
                }
            }
        }
        animationFrozen = false
        if (covered) {
            lastCaptureMs = SystemClock.uptimeMillis()
        } else {
            lastCaptureMs = 0L
            if (isAttachedToWindow && isShown) {
                postInvalidateOnAnimation()
            }
        }
    }

    fun setGlassRadiusDp(dp: Float) {
        if (radiusDp != dp) {
            radiusDp = dp
            invalidateOutline()
            invalidate()
        }
    }

    fun setGlassStyle(
        radiusDp: Float = this.radiusDp,
        tintRole: ColorRole = this.tintRole,
        opaqueFallbackRole: ColorRole = this.opaqueFallbackRole,
        borderRole: ColorRole = this.borderRole,
    ) {
        this.radiusDp = radiusDp
        this.tintRole = tintRole
        this.opaqueFallbackRole = opaqueFallbackRole
        this.borderRole = borderRole
        invalidateOutline()
        applyTheme()
    }

    open fun applyTheme() {
        applyGlassSurface()
    }

    fun setDraggingBorder(dragging: Boolean) {
        if (draggingBorder == dragging) return
        draggingBorder = dragging
        applyBorderStyle()
        invalidate()
    }

    private fun applyShadowElevation() {
        // Dark cards/docks use luminous hairlines; light surfaces use subtle rounded elevation (zero square bleed).
        elevation = if (!drawGlassBackground || !shadowEnabled || BvTheme.isDark) 0f else BvTheme.dpF(shadowElevationDp)
    }

    private fun applyBorderStyle() {
        if (draggingBorder) {
            borderPaint.color = ColorUtils.setAlphaComponent(
                BvTheme.color(ColorRole.Accent),
                (255f * 0.75f).roundToInt(),
            )
            borderPaint.strokeWidth = BvTheme.dpF(1.5f)
        } else {
            borderPaint.color = BvTheme.color(borderRole)
            borderPaint.strokeWidth = 1f
        }
    }

    private fun shouldUseLiveBlur(): Boolean =
        enableLiveBlur && !BvTheme.isLowRamDevice && !BvTheme.reduceTransparency && !BvPlaybackSettings.powerSaverMode

    private fun applyGlassSurface() {
        val useLive = shouldUseLiveBlur()
        if (!useLive) {
            releaseBackdropBuffers()
        }
        tintPaint.color = BvTheme.color(if (useLive) tintRole else opaqueFallbackRole)
        applyShadowElevation()
        applyBorderStyle()
        lastCaptureMs = 0L
        invalidate()
    }

    internal fun resetCaptureThrottle() {
        lastCaptureMs = 0L
    }

    private fun calcBufferDim(px: Float): Int {
        val texelPx = BvTheme.dpF(TEXEL_DP).coerceAtLeast(2f)
        return (px / texelPx).roundToInt().coerceIn(MIN_BUF_PX, MAX_BUF_PX)
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        invalidateOutline()
        if (w <= 0 || h <= 0) return

        val bw = calcBufferDim(w.toFloat())
        val bh = calcBufferDim(h.toFloat())

        synchronized(bufferLock) {
            val st = stagingBitmap
            if (!animationFrozen &&
                BvGlassBackdropCoordinator.benchmarkBackend != BlurBackend.SYNC_RUST_DP_ISOTROPIC &&
                (st == null || st.width != bw || st.height != bh)
            ) {
                st?.recycle()
                val newSt = Bitmap.createBitmap(bw, bh, Bitmap.Config.ARGB_8888)
                stagingBitmap = newSt
                stagingCanvas = Canvas(newSt)
            }
            val wk = workBitmap
            if (!animationFrozen && (wk == null || wk.width != bw || wk.height != bh)) {
                // Resize work to exact (bw, bh) when settled while keeping displayBitmap alive!
                workCanvas = null
                workShader = null
                wk?.recycle()
                val newWork = Bitmap.createBitmap(bw, bh, Bitmap.Config.ARGB_8888)
                workBitmap = newWork
                workCanvas = Canvas(newWork)
                workShader = BitmapShader(newWork, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
            }
        }
        if (!animationFrozen) {
            lastCaptureMs = 0L
        }
    }

    fun hasCapturedSurfaceFrame(): Boolean = hasSurfaceCopyFrame

    private fun findActivityWindow(ctx: Context): Window? {
        var c: Context? = ctx
        while (c is android.content.ContextWrapper) {
            if (c is android.app.Activity) return c.window
            c = c.baseContext
        }
        return null
    }

    private fun drawOverlapToStage(
        srcBmp: Bitmap,
        stageCanvas: Canvas,
        tw: Int,
        th: Int,
        targetRect: Rect,
        svLeft: Int,
        svTop: Int,
        svW: Int,
        svH: Int,
    ) {
        stageCanvas.drawColor(BvTheme.PURE_BLACK)
        val srcW = srcBmp.width
        val srcH = srcBmp.height
        val tW = targetRect.width()
        val tH = targetRect.height()
        if (srcW <= 0 || srcH <= 0 || tW <= 0 || tH <= 0) return

        if (svW > 0 && svH > 0) {
            val svRight = svLeft + svW
            val svBottom = svTop + svH
            val ovLeft = maxOf(targetRect.left, svLeft)
            val ovTop = maxOf(targetRect.top, svTop)
            val ovRight = minOf(targetRect.right, svRight)
            val ovBottom = minOf(targetRect.bottom, svBottom)
            if (ovRight <= ovLeft || ovBottom <= ovTop) return

            val u0 = (ovLeft - svLeft).toFloat() / svW.toFloat()
            val v0 = (ovTop - svTop).toFloat() / svH.toFloat()
            val u1 = (ovRight - svLeft).toFloat() / svW.toFloat()
            val v1 = (ovBottom - svTop).toFloat() / svH.toFloat()

            val sL = (u0 * srcW).roundToInt().coerceIn(0, (srcW - 1).coerceAtLeast(0))
            val sT = (v0 * srcH).roundToInt().coerceIn(0, (srcH - 1).coerceAtLeast(0))
            val sR = (u1 * srcW).roundToInt().coerceIn(sL + 1, srcW)
            val sB = (v1 * srcH).roundToInt().coerceIn(sT + 1, srcH)
            stageSrcRect.set(sL, sT, sR, sB)

            val d0 = (ovLeft - targetRect.left).toFloat() / tW.toFloat()
            val e0 = (ovTop - targetRect.top).toFloat() / tH.toFloat()
            val d1 = (ovRight - targetRect.left).toFloat() / tW.toFloat()
            val e1 = (ovBottom - targetRect.top).toFloat() / tH.toFloat()

            val dL = (d0 * tw).roundToInt().coerceIn(0, (tw - 1).coerceAtLeast(0))
            val dT = (e0 * th).roundToInt().coerceIn(0, (th - 1).coerceAtLeast(0))
            val dR = (d1 * tw).roundToInt().coerceIn(dL + 1, tw)
            val dB = (e1 * th).roundToInt().coerceIn(dT + 1, th)
            stageDstRect.set(dL, dT, dR, dB)

            stageCanvas.drawBitmap(srcBmp, stageSrcRect, stageDstRect, surfaceCopyDrawPaint)
        } else {
            stageSrcRect.set(0, 0, srcW, srcH)
            stageDstRect.set(0, 0, tw, th)
            stageCanvas.drawBitmap(srcBmp, stageSrcRect, stageDstRect, surfaceCopyDrawPaint)
        }
    }

    private fun publishStageToSurfaceCopy(stageBmp: Bitmap, tw: Int, th: Int, targetRect: Rect) {
        BiliCore.blurBitmapInPlace(stageBmp, SURFACE_COPY_BLUR_RADIUS)
        synchronized(bufferLock) {
            val accCanvas = surfaceCopyAccumCanvas ?: return
            val accBmp = surfaceCopyAccumBmp ?: return
            if (!attachedToWin || !isSurfaceCopyDisplay ||
                surfaceCopyW != tw || surfaceCopyH != th ||
                stageBmp.isRecycled || accBmp.isRecycled
            ) {
                return
            }
            accCanvas.drawBitmap(
                stageBmp,
                0f,
                0f,
                if (!hasSurfaceCopyFrame) surfaceBlendSrcPaint else surfaceBlendEmaPaint,
            )
            hasSurfaceCopyFrame = true

            val targetBmp = if (surfaceCopyUseA) surfaceCopyBufA else surfaceCopyBufB
            val targetCanvas = if (surfaceCopyUseA) surfaceCopyBufACanvas else surfaceCopyBufBCanvas
            val targetShader = if (surfaceCopyUseA) surfaceCopyShaderA else surfaceCopyShaderB
            if (targetBmp == null || targetCanvas == null || targetShader == null || targetBmp.isRecycled) {
                return
            }
            targetCanvas.drawBitmap(accBmp, 0f, 0f, surfaceBlendSrcPaint)
            surfaceCopyUseA = !surfaceCopyUseA

            displayBitmap = targetBmp
            displayShader = targetShader
            dispValidW = tw
            dispValidH = th
            dispSrcOriginX = 0f
            dispSrcOriginY = 0f
            dispSrcWidth = targetRect.width().toFloat().coerceAtLeast(1f)
            dispSrcHeight = targetRect.height().toFloat().coerceAtLeast(1f)
            isSurfaceCopyDisplay = true
            displayFrameGen++
        }
        postInvalidateOnAnimation()
    }

    /**
     * Async full-frame `PixelCopy` backdrop capture from hardware-accelerated `SurfaceView` video
     * (compatible with Android 14–16 `BLASTBufferQueue`, with poster/window fallbacks).
     */
    fun captureFromSurfaceViewAsync(
        surfaceView: SurfaceView,
        targetScreenRect: Rect,
        fallbackPoster: Bitmap? = null,
    ) {
        if (!shouldUseLiveBlur() || surfaceCopyInFlight || !attachedToWin) return
        if (targetScreenRect.width() < 8 || targetScreenRect.height() < 8) return

        val texelPx = BvTheme.dpF(TEXEL_DP).coerceAtLeast(2f)
        val tw = (targetScreenRect.width().toFloat() / texelPx).roundToInt().coerceIn(24, 112)
        val th = (targetScreenRect.height().toFloat() / texelPx).roundToInt().coerceIn(24, 144)

        var fullFrameBmp: Bitmap? = null
        var stageBmp: Bitmap? = null
        var stageCanvas: Canvas? = null
        synchronized(bufferLock) {
            if (surfaceFullFrameBmp == null || surfaceFullFrameBmp!!.isRecycled) {
                try {
                    surfaceFullFrameBmp = Bitmap.createBitmap(
                        SURFACE_COPY_SRC_W,
                        SURFACE_COPY_SRC_H,
                        Bitmap.Config.ARGB_8888,
                    )
                } catch (_: Throwable) {
                    surfaceFullFrameBmp = null
                    return
                }
            }
            if (surfaceCopyW != tw || surfaceCopyH != th ||
                surfaceCopyStageBmp == null || surfaceCopyStageBmp!!.isRecycled
            ) {
                val keptFull = surfaceFullFrameBmp
                surfaceFullFrameBmp = null
                releaseSurfaceCopyBuffersLocked()
                surfaceFullFrameBmp = keptFull
                try {
                    surfaceCopyStageBmp = Bitmap.createBitmap(tw, th, Bitmap.Config.ARGB_8888).also {
                        surfaceCopyStageCanvas = Canvas(it)
                    }
                    surfaceCopyAccumBmp = Bitmap.createBitmap(tw, th, Bitmap.Config.ARGB_8888).also {
                        surfaceCopyAccumCanvas = Canvas(it)
                    }
                    surfaceCopyBufA = Bitmap.createBitmap(tw, th, Bitmap.Config.ARGB_8888).also {
                        surfaceCopyBufACanvas = Canvas(it)
                        surfaceCopyShaderA = BitmapShader(it, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
                    }
                    surfaceCopyBufB = Bitmap.createBitmap(tw, th, Bitmap.Config.ARGB_8888).also {
                        surfaceCopyBufBCanvas = Canvas(it)
                        surfaceCopyShaderB = BitmapShader(it, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
                    }
                    surfaceCopyW = tw
                    surfaceCopyH = th
                    hasSurfaceCopyFrame = false
                } catch (_: Throwable) {
                    releaseSurfaceCopyBuffersLocked()
                    return
                }
            }
            fullFrameBmp = surfaceFullFrameBmp
            stageBmp = surfaceCopyStageBmp
            stageCanvas = surfaceCopyStageCanvas
        }
        val safeFullBmp = fullFrameBmp ?: return
        val safeStageBmp = stageBmp ?: return
        val safeStageCanvas = stageCanvas ?: return

        surfaceView.getLocationOnScreen(surfaceLoc)
        val svLeft = surfaceLoc[0]
        val svTop = surfaceLoc[1]
        val svW = surfaceView.width
        val svH = surfaceView.height
        val targetRectCopy = Rect(targetScreenRect)
        val posterCopy = fallbackPoster?.takeIf { !it.isRecycled }

        surfaceCopyInFlight = true
        isSurfaceCopyDisplay = true

        fun runWindowFallback(stage: Bitmap, target: Rect): Boolean {
            val win = findActivityWindow(context) ?: return false
            val decor = win.decorView
            if (decor.width <= 0 || decor.height <= 0 || stage.isRecycled) return false
            decor.getLocationOnScreen(decorLoc)
            val winRect = Rect(
                (target.left - decorLoc[0]).coerceIn(0, (decor.width - 1).coerceAtLeast(0)),
                (target.top - decorLoc[1]).coerceIn(0, (decor.height - 1).coerceAtLeast(0)),
                (target.right - decorLoc[0]).coerceIn(1, decor.width),
                (target.bottom - decorLoc[1]).coerceIn(1, decor.height),
            )
            if (winRect.width() < 2 || winRect.height() < 2) return false
            return try {
                PixelCopy.request(
                    win,
                    winRect,
                    stage,
                    { winResult ->
                        try {
                            if (attachedToWin && isSurfaceCopyDisplay && winResult == PixelCopy.SUCCESS && !stage.isRecycled) {
                                publishStageToSurfaceCopy(stage, tw, th, target)
                            }
                        } catch (_: Throwable) {
                        } finally {
                            surfaceCopyInFlight = false
                        }
                    },
                    BvGlassBackdropCoordinator.blurHandler,
                )
                true
            } catch (_: Throwable) {
                false
            }
        }

        if (!surfaceView.holder.surface.isValid || svW <= 0 || svH <= 0) {
            if (posterCopy != null && !posterCopy.isRecycled) {
                val posted = BvGlassBackdropCoordinator.blurHandler.post {
                    try {
                        if (attachedToWin && isSurfaceCopyDisplay && !posterCopy.isRecycled && !safeStageBmp.isRecycled) {
                            drawOverlapToStage(posterCopy, safeStageCanvas, tw, th, targetRectCopy, svLeft, svTop, svW, svH)
                            publishStageToSurfaceCopy(safeStageBmp, tw, th, targetRectCopy)
                        }
                    } catch (_: Throwable) {
                    } finally {
                        surfaceCopyInFlight = false
                    }
                }
                if (!posted) surfaceCopyInFlight = false
            } else if (!runWindowFallback(safeStageBmp, targetRectCopy)) {
                surfaceCopyInFlight = false
            }
            return
        }

        try {
            PixelCopy.request(
                surfaceView,
                safeFullBmp,
                { copyResult ->
                    var handedOffToWindow = false
                    try {
                        if (!attachedToWin || !isSurfaceCopyDisplay) {
                            return@request
                        }
                        if (copyResult == PixelCopy.SUCCESS && !safeFullBmp.isRecycled && !safeStageBmp.isRecycled) {
                            drawOverlapToStage(safeFullBmp, safeStageCanvas, tw, th, targetRectCopy, svLeft, svTop, svW, svH)
                            publishStageToSurfaceCopy(safeStageBmp, tw, th, targetRectCopy)
                        } else if (posterCopy != null && !posterCopy.isRecycled && !safeStageBmp.isRecycled) {
                            drawOverlapToStage(posterCopy, safeStageCanvas, tw, th, targetRectCopy, svLeft, svTop, svW, svH)
                            publishStageToSurfaceCopy(safeStageBmp, tw, th, targetRectCopy)
                        } else {
                            handedOffToWindow = runWindowFallback(safeStageBmp, targetRectCopy)
                        }
                    } catch (_: Throwable) {
                    } finally {
                        if (!handedOffToWindow) {
                            surfaceCopyInFlight = false
                        }
                    }
                },
                BvGlassBackdropCoordinator.blurHandler,
            )
        } catch (_: Throwable) {
            surfaceCopyInFlight = false
        }
    }

    fun resetSurfaceCopyFlag() {
        isSurfaceCopyDisplay = false
        hasSurfaceCopyFrame = false
        surfaceCopyInFlight = false
        synchronized(bufferLock) {
            val disp = displayBitmap
            if (disp != null && (disp === surfaceCopyBufA || disp === surfaceCopyBufB)) {
                displayBitmap = null
                displayShader = null
                dispValidW = 0
                dispValidH = 0
            }
        }
    }

    fun captureFullBackdropForDrag() {
        val source = customBackdropSource ?: BvGlassBackdropCoordinator.getSource() ?: return
        if (!source.isShown || source.width <= 0 || source.height <= 0) return
        source.getLocationInWindow(windowLocSource)
        captureOverscanEnvelopeSync(
            Rect(
                windowLocSource[0],
                windowLocSource[1],
                windowLocSource[0] + source.width,
                windowLocSource[1] + source.height,
            ),
        )
    }

    private fun findFastGlassProvider(source: View): FastGlassBackdropProvider? {
        if (source is FastGlassBackdropProvider) {
            return if (source.alpha < 0.99f || source.scaleX != 1f || source.scaleY != 1f) null else source
        }
        var cur: View? = source
        for (depth in 0 until 3) {
            val group = cur as? android.view.ViewGroup ?: break
            var nextVisible: View? = null
            var visibleGroupCount = 0
            var found: FastGlassBackdropProvider? = null
            for (i in group.childCount - 1 downTo 0) {
                val child = group.getChildAt(i)
                if (child.visibility == View.VISIBLE && child.width > 0 && child.height > 0 && child.alpha > 0.01f) {
                    if (child is android.view.ViewGroup) {
                        visibleGroupCount++
                        if (visibleGroupCount > 1) return null
                        if (nextVisible == null) {
                            nextVisible = child
                        }
                    }
                    if (child is FastGlassBackdropProvider && found == null) {
                        found = child
                    }
                }
            }
            if (found != null) {
                val foundView = found as? View
                if (foundView != null && (foundView.alpha < 0.99f || foundView.scaleX != 1f || foundView.scaleY != 1f)) {
                    return null
                }
                return found
            }
            cur = nextVisible ?: break
        }
        return null
    }

    private fun drawSourceBackdrop(
        safeCanvas: Canvas,
        source: View,
        validW: Int,
        validH: Int,
        srcLeft: Int,
        srcTop: Int,
        srcRight: Int,
        srcBottom: Int,
        sx: Float,
        sy: Float,
    ) {
        val save = safeCanvas.save()
        safeCanvas.clipRect(0, 0, validW, validH)
        val fastProvider = findFastGlassProvider(source)
        if (useSolidThemeBackdrop) {
            safeCanvas.drawColor(BvTheme.color(ColorRole.Background))
        } else if (customBackdropSource != null || fastProvider != null) {
            val rootSource = BvGlassBackdropCoordinator.getSource()
            if (rootSource != null && rootSource.width > 0 && rootSource.height > 0) {
                source.getLocationInWindow(windowLocSource)
                rootSource.getLocationInWindow(windowLocRoot)
                val sliceOffX = (windowLocSource[0] - windowLocRoot[0]) + srcLeft
                val sliceOffY = (windowLocSource[1] - windowLocRoot[1]) + srcTop
                BvBackgroundManager.drawBackdropSlice(
                    context = context,
                    canvas = safeCanvas,
                    dstW = validW,
                    dstH = validH,
                    rootW = rootSource.width,
                    rootH = rootSource.height,
                    offsetX = sliceOffX,
                    offsetY = sliceOffY,
                    scaleX = sx,
                    scaleY = sy,
                )
            } else {
                safeCanvas.drawColor(BvTheme.color(ColorRole.Background))
            }
        } else {
            safeCanvas.drawColor(BvTheme.color(ColorRole.Background))
        }
        safeCanvas.scale(sx, sy)
        safeCanvas.translate(-srcLeft.toFloat(), -srcTop.toFloat())
        safeCanvas.clipRect(srcLeft.toFloat(), srcTop.toFloat(), srcRight.toFloat(), srcBottom.toFloat())
        var handledFast = false
        if (fastProvider != null) {
            var offX = 0
            var offY = 0
            if (fastProvider !== source) {
                var cur: View? = fastProvider as? View
                while (cur != null && cur !== source) {
                    offX += cur.left + cur.translationX.roundToInt()
                    offY += cur.top + cur.translationY.roundToInt()
                    cur = cur.parent as? View
                }
            }
            val fastSave = safeCanvas.save()
            safeCanvas.translate(offX.toFloat(), offY.toFloat())
            handledFast = fastProvider.drawFastGlassBackdrop(
                safeCanvas,
                srcLeft - offX,
                srcTop - offY,
                srcRight - offX,
                srcBottom - offY,
            )
            safeCanvas.restoreToCount(fastSave)
        }
        if (!handledFast) {
            source.draw(safeCanvas)
        }
        safeCanvas.restoreToCount(save)
    }

    fun captureOverscanEnvelopeSync(unionRectInWindow: Rect) {
        if (!shouldUseLiveBlur()) return
        if (BvGlassBackdropCoordinator.isCapturing) return
        val source = customBackdropSource ?: BvGlassBackdropCoordinator.getSource() ?: return
        if (!source.isShown || source.width <= 0 || source.height <= 0) return

        source.getLocationInWindow(windowLocSource)
        val pad = BvTheme.dp(OVERSCAN_PAD_DP)
        val rawLeft = unionRectInWindow.left - pad - windowLocSource[0]
        val rawTop = unionRectInWindow.top - pad - windowLocSource[1]
        val rawRight = unionRectInWindow.right + pad - windowLocSource[0]
        val rawBottom = unionRectInWindow.bottom + pad - windowLocSource[1]
        val srcLeft = rawLeft.coerceIn(0, (source.width - 1).coerceAtLeast(0))
        val srcTop = rawTop.coerceIn(0, (source.height - 1).coerceAtLeast(0))
        val srcRight = rawRight.coerceIn(srcLeft + 1, source.width)
        val srcBottom = rawBottom.coerceIn(srcTop + 1, source.height)
        val capW = (srcRight - srcLeft).toFloat().coerceAtLeast(1f)
        val capH = (srcBottom - srcTop).toFloat().coerceAtLeast(1f)

        val validW = calcBufferDim(capW)
        val validH = calcBufferDim(capH)
        val sx = validW.toFloat() / capW
        val sy = validH.toFloat() / capH

        val stBmp = Bitmap.createBitmap(validW, validH, Bitmap.Config.ARGB_8888)
        val safeCanvas = Canvas(stBmp)
        BvGlassBackdropCoordinator.isCapturing = true
        BvGlassBackdropCoordinator.activeCapturingView = this
        try {
            drawSourceBackdrop(safeCanvas, source, validW, validH, srcLeft, srcTop, srcRight, srcBottom, sx, sy)
        } catch (_: Throwable) {
            stBmp.recycle()
            return
        } finally {
            BvGlassBackdropCoordinator.isCapturing = false
            BvGlassBackdropCoordinator.activeCapturingView = null
        }

        BiliCore.blurBitmapInPlace(stBmp, blurRadiusPx)
        synchronized(bufferLock) {
            displayBitmap?.recycle()
            displayBitmap = stBmp
            displayCanvas = null
            displayShader = BitmapShader(stBmp, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
            dispValidW = validW
            dispValidH = validH
            dispSrcOriginX = srcLeft.toFloat()
            dispSrcOriginY = srcTop.toFloat()
            dispSrcWidth = capW
            dispSrcHeight = capH
            isSurfaceCopyDisplay = false
            capturedForDarkTheme = BvTheme.isDark
        }
        animationFrozen = true
        invalidate()
    }

    private fun refreshBackdropIfNeeded(curSrcX: Float, curSrcY: Float) {
        if (animationFrozen || transitionLockedFreeze || blurInFlight) return
        if (!shouldUseLiveBlur()) return
        if (BvGlassBackdropCoordinator.isCapturing) return
        val source = customBackdropSource ?: BvGlassBackdropCoordinator.getSource() ?: return
        if (!source.isShown || source.width <= 0 || source.height <= 0) return
        if (width <= 0 || height <= 0) return

        val now = SystemClock.uptimeMillis()
        if (now - lastCaptureMs < 12L) return
        lastCaptureMs = now

        val pad = BvTheme.dp(OVERSCAN_PAD_DP)
        val srcLeft = (curSrcX - pad).toInt().coerceIn(0, (source.width - 1).coerceAtLeast(0))
        val srcTop = (curSrcY - pad).toInt().coerceIn(0, (source.height - 1).coerceAtLeast(0))
        val srcRight = (curSrcX + width + pad).toInt().coerceIn(srcLeft + 1, source.width)
        val srcBottom = (curSrcY + height + pad).toInt().coerceIn(srcTop + 1, source.height)
        val capW = (srcRight - srcLeft).toFloat().coerceAtLeast(1f)
        val capH = (srcBottom - srcTop).toFloat().coerceAtLeast(1f)

        val validW = calcBufferDim(capW)
        val validH = calcBufferDim(capH)
        val sx = validW.toFloat() / capW
        val sy = validH.toFloat() / capH

        if (BvGlassBackdropCoordinator.benchmarkBackend == BlurBackend.SYNC_RUST_DP_ISOTROPIC) {
            // Fast path: capture directly into workCanvas and swap double buffers without redundant staging copy.
            synchronized(bufferLock) {
                val dst = ensureCpuSizedBitmap(workBitmap, validW, validH)
                if (dst !== workBitmap) {
                    workBitmap = dst
                    workCanvas = Canvas(dst)
                    workShader = BitmapShader(dst, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
                }
                val dstCanvas = workCanvas ?: Canvas(dst).also { workCanvas = it }
                val dstShader = workShader ?: BitmapShader(dst, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).also {
                    workShader = it
                }
                BvGlassBackdropCoordinator.isCapturing = true
                BvGlassBackdropCoordinator.activeCapturingView = this
                try {
                    drawSourceBackdrop(dstCanvas, source, validW, validH, srcLeft, srcTop, srcRight, srcBottom, sx, sy)
                } catch (_: Throwable) {
                    return
                } finally {
                    BvGlassBackdropCoordinator.isCapturing = false
                    BvGlassBackdropCoordinator.activeCapturingView = null
                }
                BiliCore.blurBitmapInPlace(dst, blurRadiusPx)
                val prevDisp = displayBitmap
                val prevCanvas = displayCanvas
                val prevShader = displayShader
                displayBitmap = dst
                displayCanvas = dstCanvas
                displayShader = dstShader
                workBitmap = prevDisp
                workCanvas = if (prevDisp != null && !prevDisp.isRecycled) prevCanvas ?: Canvas(prevDisp) else null
                workShader = if (prevDisp != null && !prevDisp.isRecycled) prevShader ?: BitmapShader(prevDisp, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP) else null
                dispValidW = validW
                dispValidH = validH
                dispSrcOriginX = srcLeft.toFloat()
                dispSrcOriginY = srcTop.toFloat()
                dispSrcWidth = capW
                dispSrcHeight = capH
                isSurfaceCopyDisplay = false
                capturedForDarkTheme = BvTheme.isDark
            }
            return
        }

        var st = stagingBitmap
        var stCanvas = stagingCanvas
        if (st == null || stCanvas == null || st.width != validW || st.height != validH) {
            synchronized(bufferLock) {
                st?.recycle()
                st = Bitmap.createBitmap(validW, validH, Bitmap.Config.ARGB_8888)
                stCanvas = Canvas(st!!)
                stagingBitmap = st
                stagingCanvas = stCanvas
            }
        }
        val safeCanvas = stCanvas ?: return

        BvGlassBackdropCoordinator.isCapturing = true
        BvGlassBackdropCoordinator.activeCapturingView = this
        try {
            drawSourceBackdrop(safeCanvas, source, validW, validH, srcLeft, srcTop, srcRight, srcBottom, sx, sy)
        } catch (_: Throwable) {
            return
        } finally {
            BvGlassBackdropCoordinator.isCapturing = false
            BvGlassBackdropCoordinator.activeCapturingView = null
        }

        val srcBmp = st ?: return
        if (BvGlassBackdropCoordinator.benchmarkBackend == BlurBackend.ASYNC_RUST_HANDLER) {
            val asyncBmp: Bitmap
            synchronized(asyncBlurLock) {
                val ensured = ensureCpuSizedBitmap(asyncInBitmap, validW, validH)
                if (ensured !== asyncInBitmap) {
                    asyncInBitmap = ensured
                    asyncInCanvas = Canvas(ensured)
                }
                val aCanvas = asyncInCanvas ?: Canvas(ensured).also { asyncInCanvas = it }
                copyTopLeftPixels(srcBmp, aCanvas, validW, validH)
                asyncBmp = ensured
            }
            val capOriginX = srcLeft.toFloat()
            val capOriginY = srcTop.toFloat()
            val rad = blurRadiusPx
            blurInFlight = true
            val posted = BvGlassBackdropCoordinator.blurHandler.post {
                try {
                    synchronized(asyncBlurLock) {
                        if (!attachedToWin || !shouldUseLiveBlur() || asyncInBitmap !== asyncBmp || asyncBmp.isRecycled) {
                            return@synchronized
                        }
                        BiliCore.blurBitmapInPlace(asyncBmp, rad)
                        synchronized(bufferLock) {
                            if (!attachedToWin || !shouldUseLiveBlur() || isSurfaceCopyDisplay || animationFrozen) {
                                return@synchronized
                            }
                            val dst = ensureCpuSizedBitmap(displayBitmap, validW, validH)
                            if (dst !== displayBitmap) {
                                displayBitmap = dst
                                displayCanvas = Canvas(dst)
                                displayShader = BitmapShader(dst, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
                            } else if (displayShader == null) {
                                displayShader = BitmapShader(dst, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
                            }
                            val dstCanvas = displayCanvas ?: Canvas(dst).also { displayCanvas = it }
                            copyTopLeftPixels(asyncBmp, dstCanvas, validW, validH)
                            dispValidW = validW
                            dispValidH = validH
                            dispSrcOriginX = capOriginX
                            dispSrcOriginY = capOriginY
                            dispSrcWidth = capW
                            dispSrcHeight = capH
                            isSurfaceCopyDisplay = false
                            capturedForDarkTheme = BvTheme.isDark
                        }
                        postInvalidateOnAnimation()
                    }
                } catch (_: Throwable) {
                } finally {
                    blurInFlight = false
                }
            }
            if (!posted) {
                blurInFlight = false
            }
            return
        }

        // Synchronous dp-isotropic Rust blur on tiny downsampled staging region eliminates 2-frame scroll strobing.
        synchronized(bufferLock) {
            val dst = ensureCpuSizedBitmap(workBitmap, validW, validH)
            if (dst !== workBitmap) {
                workBitmap = dst
                workCanvas = Canvas(dst)
                workShader = BitmapShader(dst, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
            }
            val dstCanvas = workCanvas ?: Canvas(dst).also { workCanvas = it }
            val dstShader = workShader ?: BitmapShader(dst, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).also {
                workShader = it
            }
            copyTopLeftPixels(srcBmp, dstCanvas, validW, validH)
            BiliCore.blurBitmapInPlace(dst, blurRadiusPx)
            val prevDisp = displayBitmap
            val prevCanvas = displayCanvas
            val prevShader = displayShader
            displayBitmap = dst
            displayCanvas = dstCanvas
            displayShader = dstShader
            workBitmap = prevDisp
            workCanvas = if (prevDisp != null && !prevDisp.isRecycled) prevCanvas ?: Canvas(prevDisp) else null
            workShader = if (prevDisp != null && !prevDisp.isRecycled) prevShader ?: BitmapShader(prevDisp, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP) else null
            dispValidW = validW
            dispValidH = validH
            dispSrcOriginX = srcLeft.toFloat()
            dispSrcOriginY = srcTop.toFloat()
            dispSrcWidth = capW
            dispSrcHeight = capH
            isSurfaceCopyDisplay = false
            capturedForDarkTheme = BvTheme.isDark
        }
    }

    private fun ensureCpuSizedBitmap(existing: Bitmap?, minW: Int, minH: Int): Bitmap {
        if (existing != null && !existing.isRecycled && existing.width == minW && existing.height == minH) {
            return existing
        }
        existing?.recycle()
        return Bitmap.createBitmap(minW, minH, Bitmap.Config.ARGB_8888)
    }

    private fun copyTopLeftPixels(src: Bitmap, dstCanvas: Canvas, copyW: Int, copyH: Int) {
        copyRectTemp.set(0, 0, copyW, copyH)
        dstCanvas.drawBitmap(src, copyRectTemp, copyRectTemp, surfaceBlendSrcPaint)
    }

    override fun dispatchDraw(canvas: Canvas) {
        if (BvGlassBackdropCoordinator.activeCapturingView === this) {
            return
        }
        if (width <= 0 || height <= 0) {
            super.dispatchDraw(canvas)
            return
        }
        if (!drawGlassBackground) {
            super.dispatchDraw(canvas)
            return
        }

        val cornerR = BvTheme.dpF(radiusDp).coerceAtMost(minOf(width, height) * 0.5f)
        boundsF.set(0f, 0f, width.toFloat(), height.toFloat())

        var curSrcX = 0f
        var curSrcY = 0f
        val source = customBackdropSource ?: BvGlassBackdropCoordinator.getSource()
        if (source != null) {
            getLocationInWindow(windowLocSelf)
            source.getLocationInWindow(windowLocSource)
            curSrcX = (windowLocSelf[0] - windowLocSource[0]).toFloat()
            curSrcY = (windowLocSelf[1] - windowLocSource[1]).toFloat()
        }

        val useLive = shouldUseLiveBlur()
        if (useLive) {
            if (!isSurfaceCopyDisplay) {
                refreshBackdropIfNeeded(curSrcX, curSrcY)
            }
            val drawSrcX = if (transitionLockedFreeze) lockedSelfSrcX else curSrcX
            val drawSrcY = if (transitionLockedFreeze) lockedSelfSrcY else curSrcY
            drawCpuBlurredBackdrop(canvas, drawSrcX, drawSrcY, cornerR)
        }

        if (cornerR > 0.5f) {
            canvas.drawRoundRect(boundsF, cornerR, cornerR, tintPaint)
        } else {
            canvas.drawRect(boundsF, tintPaint)
        }

        super.dispatchDraw(canvas)

        val halfStroke = borderPaint.strokeWidth * 0.5f
        boundsF.set(halfStroke, halfStroke, width - halfStroke, height - halfStroke)
        val innerR = (cornerR - halfStroke).coerceAtLeast(0f)
        if (innerR > 0.5f) {
            canvas.drawRoundRect(boundsF, innerR, innerR, borderPaint)
        } else {
            canvas.drawRect(boundsF, borderPaint)
        }
        boundsF.set(0f, 0f, width.toFloat(), height.toFloat())
    }

    private fun drawCpuBlurredBackdrop(canvas: Canvas, curSrcX: Float, curSrcY: Float, cornerR: Float) {
        synchronized(bufferLock) {
            val bmp = displayBitmap ?: return
            if (!isSurfaceCopyDisplay && capturedForDarkTheme != BvTheme.isDark) return
            val validW = dispValidW
            val validH = dispValidH
            if (bmp.isRecycled || validW <= 0 || validH <= 0 || dispSrcWidth <= 0f || dispSrcHeight <= 0f) return
            val shader = displayShader ?: BitmapShader(bmp, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).also {
                displayShader = it
            }

            if (isSurfaceCopyDisplay) {
                shaderMatrix.setScale(
                    width.toFloat() / validW.toFloat(),
                    height.toFloat() / validH.toFloat(),
                )
            } else {
                // World-locked freeze-and-crop mapping: never stretches when animating capsule/Dock bounds
                val sx = dispSrcWidth / validW.toFloat()
                val sy = dispSrcHeight / validH.toFloat()
                shaderMatrix.setScale(sx, sy)
                shaderMatrix.postTranslate(dispSrcOriginX - curSrcX, dispSrcOriginY - curSrcY)
            }
            shader.setLocalMatrix(shaderMatrix)
            shaderPaint.shader = shader
            if (cornerR > 0.5f) {
                canvas.drawRoundRect(boundsF, cornerR, cornerR, shaderPaint)
            } else {
                canvas.drawRect(boundsF, shaderPaint)
            }
        }
    }

    fun drawGlassBackdropRegion(
        canvas: Canvas,
        dstW: Int,
        dstH: Int,
        localLeft: Float,
        localTop: Float,
        localRight: Float,
        localBottom: Float,
    ): Boolean {
        if (dstW <= 0 || dstH <= 0) return false
        synchronized(bufferLock) {
            val bmp = displayBitmap
            if (shouldUseLiveBlur() &&
                isSurfaceCopyDisplay &&
                bmp != null &&
                !bmp.isRecycled &&
                dispValidW > 0 &&
                dispValidH > 0 &&
                width > 0 &&
                height > 0
            ) {
                val u0 = (localLeft / width.toFloat()).coerceIn(0f, 1f)
                val v0 = (localTop / height.toFloat()).coerceIn(0f, 1f)
                val u1 = (localRight / width.toFloat()).coerceIn(u0, 1f)
                val v1 = (localBottom / height.toFloat()).coerceIn(v0, 1f)
                val sL = u0 * dispValidW
                val sT = v0 * dispValidH
                val sR = (u1 * dispValidW).coerceAtLeast(sL + 0.5f)
                val sB = (v1 * dispValidH).coerceAtLeast(sT + 0.5f)
                glassRegionSrcF.set(sL, sT, sR, sB)
                glassRegionDstF.set(0f, 0f, dstW.toFloat(), dstH.toFloat())
                glassRegionMatrix.setRectToRect(glassRegionSrcF, glassRegionDstF, Matrix.ScaleToFit.FILL)
                canvas.drawColor(BvTheme.PURE_BLACK)
                canvas.drawBitmap(bmp, glassRegionMatrix, glassRegionPaint)
                canvas.drawRect(0f, 0f, dstW.toFloat(), dstH.toFloat(), tintPaint)
                return true
            }
        }
        canvas.drawColor(ColorUtils.setAlphaComponent(BvTheme.color(opaqueFallbackRole, dark = true), 255))
        return false
    }

}

/**
 * Anchored dark/light frosted floating surface for Player quality/speed/subtitle
 * popup menus and Comment dual-account switcher popovers.
 */
open class BvGlassPopupSurface @JvmOverloads constructor(
    context: Context,
    darkMenuStyle: Boolean = true,
    radiusDp: Float = BvTheme.Radius.SURFACE,
) : BvGlassView(
    context = context,
    radiusDp = radiusDp,
    tintRole = if (darkMenuStyle) ColorRole.PlayerMenuScrim else ColorRole.DockGlassTint,
    opaqueFallbackRole = if (darkMenuStyle) ColorRole.PlayerMenuScrimOpaque else ColorRole.SurfaceTranslucent,
    borderRole = if (darkMenuStyle) ColorRole.PlayerMenuBorder else ColorRole.DockGlassBorder,
    blurRadiusPx = 10,
)
