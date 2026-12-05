package com.dsh.bilinative.theme

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.RenderEffect
import android.graphics.RenderNode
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
import android.widget.FrameLayout
import androidx.annotation.RequiresApi
import androidx.core.graphics.ColorUtils
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.ui.player.BvPlaybackSettings
import java.lang.ref.WeakReference
import java.util.concurrent.CopyOnWriteArraySet
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToInt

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
        val thresholdPx = BvTheme.dp(2)
        if (accumulatedScrollPx < thresholdPx) return
        val intervalMs = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) 16L else 33L
        val now = SystemClock.uptimeMillis()
        if (now - lastInvalidateUptime < intervalMs) return
        accumulatedScrollPx = 0
        lastInvalidateUptime = now
        postVisibleUpdates(forceCapture = false)
    }

    fun notifyScrollIdle() {
        if (isCapturing || BvPlaybackSettings.powerSaverMode || BvTheme.reduceTransparency || BvTheme.isLowRamDevice) {
            return
        }
        accumulatedScrollPx = 0
        lastInvalidateUptime = SystemClock.uptimeMillis()
        postVisibleUpdates(forceCapture = true)
    }

    private fun postVisibleUpdates(forceCapture: Boolean) {
        for (ref in listeners) {
            val v = ref.get()
            if (v != null && v.isShown && v.enableLiveBlur) {
                if (forceCapture) v.resetCaptureThrottle()
                v.postInvalidateOnAnimation()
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
 * - API 31+: GPU `RenderEffect` blur inside a hardware `RenderNode`
 * - API 26-30: grow-only pre-allocated double-buffered `1/12`-scale single-thread Rust blur
 * - Animation freeze-and-crop (`setAnimationFreeze(true)`) so Dock collapse/expand/drag NEVER flashes or stretches
 * - Async `PixelCopy` backdrop capture over hardware `SurfaceView` video for fullscreen drawers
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
        const val CAPTURE_DOWNSCALE_CPU = 10
        const val CAPTURE_DOWNSCALE_GPU = 4
        const val MIN_BUF_PX = 8
        const val MAX_BUF_CPU_PX = 240
        const val MAX_BUF_GPU_PX = 520
        const val OVERSCAN_PAD_DP = 12
    }

    private val boundsF = RectF()
    private val windowLocSelf = IntArray(2)
    private val windowLocSource = IntArray(2)
    private val surfaceLoc = IntArray(2)
    private val shaderMatrix = Matrix()

    private val shaderPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val tintPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }

    private val bufferLock = Any()
    private var stagingBitmap: Bitmap? = null
    private var stagingCanvas: Canvas? = null
    private var workBitmap: Bitmap? = null
    private var workCanvas: Canvas? = null
    private var workShader: BitmapShader? = null
    private var displayBitmap: Bitmap? = null
    private var displayCanvas: Canvas? = null
    private var displayShader: BitmapShader? = null
    private val copyRectTemp = Rect()

    private var surfaceCopyStageBmp: Bitmap? = null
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
    private val surfaceBlendSrcPaint = Paint().apply {
        xfermode = android.graphics.PorterDuffXfermode(android.graphics.PorterDuff.Mode.SRC)
    }
    private val surfaceBlendEmaPaint = Paint().apply {
        alpha = 180
    }

    // Captured source-space rectangle corresponding to displayBitmap (used for freeze-and-crop world mapping)
    private var dispSrcOriginX = 0f
    private var dispSrcOriginY = 0f
    private var dispSrcWidth = 0f
    private var dispSrcHeight = 0f
    private var dispValidW = 0
    private var dispValidH = 0
    private var isSurfaceCopyDisplay = false

    private var gpuRenderNode: Any? = null

    private var lastCaptureMs = 0L
    private var draggingBorder: Boolean = false
    private var shadowEnabled: Boolean = true
    private var animationFrozen: Boolean = false
    @Volatile
    private var blurInFlight: Boolean = false
    @Volatile
    private var attachedToWin: Boolean = false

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
        surfaceCopyAccumCanvas = null
        surfaceCopyBufACanvas = null
        surfaceCopyBufBCanvas = null
        surfaceCopyShaderA = null
        surfaceCopyShaderB = null
        surfaceCopyStageBmp?.recycle(); surfaceCopyStageBmp = null
        surfaceCopyAccumBmp?.recycle(); surfaceCopyAccumBmp = null
        surfaceCopyBufA?.recycle(); surfaceCopyBufA = null
        surfaceCopyBufB?.recycle(); surfaceCopyBufB = null
        surfaceCopyW = 0
        surfaceCopyH = 0
        surfaceCopyInFlight = false
        hasSurfaceCopyFrame = false
    }

    private fun releaseBackdropBuffers() {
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
        gpuRenderNode = null
    }

    fun setShadowEnabled(enabled: Boolean) {
        if (shadowEnabled != enabled) {
            shadowEnabled = enabled
            applyShadowElevation()
        }
    }

    fun setAnimationFreeze(frozen: Boolean) {
        if (animationFrozen == frozen) return
        if (frozen) {
            animationFrozen = true
            return
        }
        var covered = false
        if (!isSurfaceCopyDisplay && width > 0 && height > 0) {
            val source = BvGlassBackdropCoordinator.getSource()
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
        elevation = if (!shadowEnabled || BvTheme.isDark) 0f else BvTheme.dpF(6f)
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

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        invalidateOutline()
        if (w <= 0 || h <= 0) return

        val gpuPath = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
        val downscale = if (gpuPath) CAPTURE_DOWNSCALE_GPU else CAPTURE_DOWNSCALE_CPU
        val maxDim = if (gpuPath) MAX_BUF_GPU_PX else MAX_BUF_CPU_PX
        val bw = (w / downscale).coerceIn(MIN_BUF_PX, maxDim)
        val bh = (h / downscale).coerceIn(MIN_BUF_PX, maxDim)

        synchronized(bufferLock) {
            val st = stagingBitmap
            if (!animationFrozen && (st == null || st.width != bw || st.height != bh)) {
                // Resize staging & work to exact (bw, bh) when settled while keeping displayBitmap alive!
                st?.recycle()
                val newSt = Bitmap.createBitmap(bw, bh, Bitmap.Config.ARGB_8888)
                stagingBitmap = newSt
                stagingCanvas = Canvas(newSt)
                if (!gpuPath) {
                    workCanvas = null
                    workShader = null
                    workBitmap?.recycle()
                    val newWork = Bitmap.createBitmap(bw, bh, Bitmap.Config.ARGB_8888)
                    workBitmap = newWork
                    workCanvas = Canvas(newWork)
                    workShader = BitmapShader(newWork, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
                }
            }
        }
        if (!animationFrozen) {
            lastCaptureMs = 0L
        }
    }

    /**
     * Async `PixelCopy` backdrop capture from hardware-accelerated `SurfaceView` video
     * (used by fullscreen comments drawer so video blur never turns solid black).
     */
    fun captureFromSurfaceViewAsync(surfaceView: SurfaceView, targetScreenRect: Rect) {
        if (!shouldUseLiveBlur() || surfaceCopyInFlight || !attachedToWin) return
        if (!surfaceView.holder.surface.isValid || surfaceView.width <= 0 || surfaceView.height <= 0) return

        surfaceView.getLocationOnScreen(surfaceLoc)
        val relLeft = (targetScreenRect.left - surfaceLoc[0]).coerceIn(0, surfaceView.width)
        val relTop = (targetScreenRect.top - surfaceLoc[1]).coerceIn(0, surfaceView.height)
        val relRight = (targetScreenRect.right - surfaceLoc[0]).coerceIn(0, surfaceView.width)
        val relBottom = (targetScreenRect.bottom - surfaceLoc[1]).coerceIn(0, surfaceView.height)
        if (relRight - relLeft < 8 || relBottom - relTop < 8) return

        val tw = ((relRight - relLeft) / 12).coerceIn(24, 96)
        val th = ((relBottom - relTop) / 12).coerceIn(32, 160)
        val stageBmp: Bitmap = synchronized(bufferLock) {
            if (surfaceCopyW != tw || surfaceCopyH != th ||
                surfaceCopyStageBmp == null || surfaceCopyStageBmp!!.isRecycled
            ) {
                releaseSurfaceCopyBuffersLocked()
                try {
                    surfaceCopyStageBmp = Bitmap.createBitmap(tw, th, Bitmap.Config.ARGB_8888)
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
            surfaceCopyStageBmp ?: return
        }

        val srcInSurface = Rect(relLeft, relTop, relRight, relBottom)
        surfaceCopyInFlight = true
        isSurfaceCopyDisplay = true
        try {
            PixelCopy.request(
                surfaceView,
                srcInSurface,
                stageBmp,
                { copyResult ->
                    try {
                        if (!attachedToWin || !isSurfaceCopyDisplay || copyResult != PixelCopy.SUCCESS) {
                            return@request
                        }
                        val radius = (blurRadiusPx * 1.1f).roundToInt().coerceIn(5, 12)
                        BiliCore.blurBitmapInPlace(stageBmp, radius)
                        synchronized(bufferLock) {
                            val accCanvas = surfaceCopyAccumCanvas ?: return@synchronized
                            val accBmp = surfaceCopyAccumBmp ?: return@synchronized
                            if (surfaceCopyW != tw || surfaceCopyH != th || stageBmp.isRecycled || accBmp.isRecycled) {
                                return@synchronized
                            }
                            accCanvas.drawBitmap(stageBmp, 0f, 0f, if (!hasSurfaceCopyFrame) surfaceBlendSrcPaint else surfaceBlendEmaPaint)
                            hasSurfaceCopyFrame = true

                            val targetBmp = if (surfaceCopyUseA) surfaceCopyBufA else surfaceCopyBufB
                            val targetCanvas = if (surfaceCopyUseA) surfaceCopyBufACanvas else surfaceCopyBufBCanvas
                            val targetShader = if (surfaceCopyUseA) surfaceCopyShaderA else surfaceCopyShaderB
                            if (targetBmp == null || targetCanvas == null || targetShader == null || targetBmp.isRecycled) {
                                return@synchronized
                            }
                            targetCanvas.drawBitmap(accBmp, 0f, 0f, surfaceBlendSrcPaint)
                            surfaceCopyUseA = !surfaceCopyUseA

                            displayBitmap = targetBmp
                            displayShader = targetShader
                            dispValidW = tw
                            dispValidH = th
                            dispSrcOriginX = 0f
                            dispSrcOriginY = 0f
                            dispSrcWidth = targetScreenRect.width().toFloat().coerceAtLeast(1f)
                            dispSrcHeight = targetScreenRect.height().toFloat().coerceAtLeast(1f)
                            isSurfaceCopyDisplay = true
                        }
                        postInvalidateOnAnimation()
                    } catch (_: Throwable) {
                    } finally {
                        surfaceCopyInFlight = false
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
    }

    fun captureFullBackdropForDrag() {
        val source = BvGlassBackdropCoordinator.getSource() ?: return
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

    fun captureOverscanEnvelopeSync(unionRectInWindow: Rect) {
        if (!shouldUseLiveBlur()) return
        if (BvGlassBackdropCoordinator.isCapturing) return
        val source = BvGlassBackdropCoordinator.getSource() ?: return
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

        val gpuPath = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
        val downscale = if (gpuPath) CAPTURE_DOWNSCALE_GPU else CAPTURE_DOWNSCALE_CPU
        val maxDim = if (gpuPath) MAX_BUF_GPU_PX else MAX_BUF_CPU_PX
        val validW = (capW / downscale).roundToInt().coerceIn(MIN_BUF_PX, maxDim)
        val validH = (capH / downscale).roundToInt().coerceIn(MIN_BUF_PX, maxDim)
        val sx = validW.toFloat() / capW
        val sy = validH.toFloat() / capH

        val stBmp = Bitmap.createBitmap(validW, validH, Bitmap.Config.ARGB_8888)
        val safeCanvas = Canvas(stBmp)
        BvGlassBackdropCoordinator.isCapturing = true
        try {
            val save = safeCanvas.save()
            safeCanvas.clipRect(0, 0, validW, validH)
            safeCanvas.drawColor(BvTheme.color(ColorRole.Background))
            safeCanvas.scale(sx, sy)
            safeCanvas.translate(-srcLeft.toFloat(), -srcTop.toFloat())
            safeCanvas.clipRect(srcLeft.toFloat(), srcTop.toFloat(), srcRight.toFloat(), srcBottom.toFloat())
            source.draw(safeCanvas)
            safeCanvas.restoreToCount(save)
        } catch (_: Throwable) {
            BvGlassBackdropCoordinator.isCapturing = false
            stBmp.recycle()
            return
        } finally {
            BvGlassBackdropCoordinator.isCapturing = false
        }

        if (!gpuPath) {
            BiliCore.blurBitmapInPlace(stBmp, blurRadiusPx)
        }
        synchronized(bufferLock) {
            displayBitmap?.recycle()
            displayBitmap = stBmp
            displayCanvas = null
            displayShader = if (gpuPath) null else BitmapShader(stBmp, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
            dispValidW = validW
            dispValidH = validH
            dispSrcOriginX = srcLeft.toFloat()
            dispSrcOriginY = srcTop.toFloat()
            dispSrcWidth = capW
            dispSrcHeight = capH
            isSurfaceCopyDisplay = false
        }
        animationFrozen = true
        invalidate()
    }

    private fun refreshBackdropIfNeeded(curSrcX: Float, curSrcY: Float) {
        if (animationFrozen || blurInFlight) return
        if (!shouldUseLiveBlur()) return
        if (BvGlassBackdropCoordinator.isCapturing) return
        val source = BvGlassBackdropCoordinator.getSource() ?: return
        if (!source.isShown || source.width <= 0 || source.height <= 0) return
        if (width <= 0 || height <= 0) return

        val now = SystemClock.uptimeMillis()
        val intervalMs = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) 16L else 33L
        if (now - lastCaptureMs < intervalMs) return
        lastCaptureMs = now

        val pad = BvTheme.dp(OVERSCAN_PAD_DP)
        val srcLeft = (curSrcX - pad).toInt().coerceIn(0, (source.width - 1).coerceAtLeast(0))
        val srcTop = (curSrcY - pad).toInt().coerceIn(0, (source.height - 1).coerceAtLeast(0))
        val srcRight = (curSrcX + width + pad).toInt().coerceIn(srcLeft + 1, source.width)
        val srcBottom = (curSrcY + height + pad).toInt().coerceIn(srcTop + 1, source.height)
        val capW = (srcRight - srcLeft).toFloat().coerceAtLeast(1f)
        val capH = (srcBottom - srcTop).toFloat().coerceAtLeast(1f)

        val gpuPath = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
        val downscale = if (gpuPath) CAPTURE_DOWNSCALE_GPU else CAPTURE_DOWNSCALE_CPU
        val maxDim = if (gpuPath) MAX_BUF_GPU_PX else MAX_BUF_CPU_PX
        val validW = (capW / downscale).roundToInt().coerceIn(MIN_BUF_PX, maxDim)
        val validH = (capH / downscale).roundToInt().coerceIn(MIN_BUF_PX, maxDim)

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

        val sx = validW.toFloat() / capW
        val sy = validH.toFloat() / capH

        BvGlassBackdropCoordinator.isCapturing = true
        try {
            val save = safeCanvas.save()
            safeCanvas.clipRect(0, 0, validW, validH)
            safeCanvas.drawColor(BvTheme.color(ColorRole.Background))
            safeCanvas.scale(sx, sy)
            safeCanvas.translate(-srcLeft.toFloat(), -srcTop.toFloat())
            safeCanvas.clipRect(srcLeft.toFloat(), srcTop.toFloat(), srcRight.toFloat(), srcBottom.toFloat())
            source.draw(safeCanvas)
            safeCanvas.restoreToCount(save)
        } catch (_: Throwable) {
            BvGlassBackdropCoordinator.isCapturing = false
            return
        } finally {
            BvGlassBackdropCoordinator.isCapturing = false
        }

        if (gpuPath) {
            synchronized(bufferLock) {
                val srcBmp = st ?: return
                val dst = ensureCpuSizedBitmap(displayBitmap, validW, validH)
                displayBitmap = dst
                copyTopLeftPixels(srcBmp, dst, validW, validH)
                displayShader = null
                dispValidW = validW
                dispValidH = validH
                dispSrcOriginX = srcLeft.toFloat()
                dispSrcOriginY = srcTop.toFloat()
                dispSrcWidth = capW
                dispSrcHeight = capH
                isSurfaceCopyDisplay = false
            }
            return
        }

        // Synchronous stack blur on tiny downsampled staging region eliminates 2-frame scroll strobing.
        synchronized(bufferLock) {
            val srcBmp = st ?: return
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
        }
    }

    private fun ensureCpuSizedBitmap(existing: Bitmap?, minW: Int, minH: Int): Bitmap {
        if (existing != null && !existing.isRecycled && existing.width == minW && existing.height == minH) {
            return existing
        }
        existing?.recycle()
        return Bitmap.createBitmap(minW, minH, Bitmap.Config.ARGB_8888)
    }

    private fun copyTopLeftPixels(src: Bitmap, dst: Bitmap, copyW: Int, copyH: Int) {
        val c = Canvas(dst)
        copyRectTemp.set(0, 0, copyW, copyH)
        c.drawBitmap(src, copyRectTemp, copyRectTemp, surfaceBlendSrcPaint)
    }

    private fun copyTopLeftPixels(src: Bitmap, dstCanvas: Canvas, copyW: Int, copyH: Int) {
        copyRectTemp.set(0, 0, copyW, copyH)
        dstCanvas.drawBitmap(src, copyRectTemp, copyRectTemp, surfaceBlendSrcPaint)
    }

    override fun dispatchDraw(canvas: Canvas) {
        if (width <= 0 || height <= 0) {
            super.dispatchDraw(canvas)
            return
        }

        val cornerR = BvTheme.dpF(radiusDp).coerceAtMost(minOf(width, height) * 0.5f)
        boundsF.set(0f, 0f, width.toFloat(), height.toFloat())

        var curSrcX = 0f
        var curSrcY = 0f
        val source = BvGlassBackdropCoordinator.getSource()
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
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !isSurfaceCopyDisplay && canvas.isHardwareAccelerated) {
                drawGpuBlurredBackdrop(canvas, curSrcX, curSrcY, cornerR)
            } else {
                drawCpuBlurredBackdrop(canvas, curSrcX, curSrcY, cornerR)
            }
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

    @RequiresApi(Build.VERSION_CODES.S)
    private fun drawGpuBlurredBackdrop(canvas: Canvas, curSrcX: Float, curSrcY: Float, cornerR: Float) {
        synchronized(bufferLock) {
            val bmp = displayBitmap ?: return
            val validW = dispValidW
            val validH = dispValidH
            if (bmp.isRecycled || validW <= 0 || validH <= 0 || dispSrcWidth <= 0f || dispSrcHeight <= 0f) return

            val node = (gpuRenderNode as? RenderNode) ?: RenderNode("bv-glass").also {
                gpuRenderNode = it
            }
            val blurPx = BvTheme.dpF((blurRadiusPx * 2.4f).coerceIn(10f, 24f))
            node.setPosition(0, 0, width, height)
            node.setRenderEffect(RenderEffect.createBlurEffect(blurPx, blurPx, Shader.TileMode.CLAMP))
            val rec = node.beginRecording(width, height)
            val sx = dispSrcWidth / validW.toFloat()
            val sy = dispSrcHeight / validH.toFloat()
            shaderMatrix.setScale(sx, sy)
            shaderMatrix.postTranslate(dispSrcOriginX - curSrcX, dispSrcOriginY - curSrcY)
            val shader = displayShader ?: BitmapShader(bmp, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).also {
                displayShader = it
            }
            shader.setLocalMatrix(shaderMatrix)
            shaderPaint.shader = shader
            rec.drawRect(0f, 0f, width.toFloat(), height.toFloat(), shaderPaint)
            node.endRecording()
            if (cornerR > 0.5f) {
                // RenderNode clips to GlassView's AA Outline automatically when clipToOutline == true
                canvas.drawRenderNode(node)
            } else {
                canvas.drawRenderNode(node)
            }
        }
    }
}

/**
 * Anchored dark/light frosted floating surface for Player quality/speed/subtitle
 * popup menus and Comment dual-account switcher popovers.
 */
class BvGlassPopupSurface @JvmOverloads constructor(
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
