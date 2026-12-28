package com.dsh.bilinative.ui.common

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BlendMode
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.PaintFlagsDrawFilter
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.RenderEffect
import android.graphics.RenderNode
import android.graphics.RuntimeShader
import android.graphics.Shader
import android.os.Build
import android.os.SystemClock
import android.view.View
import android.view.ViewGroup
import android.view.ViewTreeObserver
import android.widget.FrameLayout
import android.widget.ScrollView
import androidx.annotation.RequiresApi
import androidx.core.graphics.ColorUtils
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.widget.NestedScrollView
import androidx.recyclerview.widget.GridLayoutManager
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvGlassBackdropCoordinator
import com.dsh.bilinative.theme.BvGlassView
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.ui.feed.VideoCardView
import com.dsh.bilinative.ui.player.BvPlaybackSettings
import java.lang.ref.WeakReference
import kotlin.math.roundToInt

/**
 * Real-time Haze-style untinted progressive optical backdrop blur over the top and bottom edges of
 * scrollable BiliView feeds, settings, search results/landing, and comments:
 * - Zero white veil, zero tint, zero noise/highlight/glow overlays — preserves original feed colors
 *   and luminance in both Light and Dark themes.
 * - API 33+ uses GPU RenderNode + 2-pass separable AGSL RuntimeShader (0.55x downscale, clamped).
 * - API 31-32 uses GPU RenderNode + multi-band RenderEffect.createBlurEffect (0.55x downscale).
 * - API 26-30 uses phase-locked Rust multi-scale Gaussian binomial ladder (BiliCore.progressiveTopBlur)
 *   with 2-step anti-aliased cover mipmaps, isotropic 1.0dp texels, 60fps 1-texel phase locking,
 *   and zero-mosaic Nyquist whisper tail fading smoothly to 0dp.
 */
class ProgressiveTopBlurLayout(context: Context) : FrameLayout(context) {

    private companion object {
        const val PROGRESSIVE_BLUR_STRENGTH = 0.88f
        const val HARDWARE_SCALE = 0.60f
        const val MAX_BLUR_DP = 4.5f
        const val IDLE_DECODED_COVER_REFRESH_MS = 260L
        const val MIP_MAX_ENTRIES = 16
        const val MIP_MID_W = 360
        const val MIP_MID_H = 204
        const val MIP_SMALL_W = 180
        const val MIP_SMALL_H = 102

        val DARK_VIGNETTE_STOPS = floatArrayOf(0.0f, 0.28f, 0.62f, 1.0f)
        val DARK_VIGNETTE_ALPHAS = intArrayOf(28, 12, 3, 0)

        const val AGSL_PROG_BLUR_SHADER = """
            uniform shader content;
            uniform float2 uDir;
            uniform float2 uBounds;
            uniform float uZoneH;
            uniform float uMaxSigma;
            uniform float uAlpha;
            uniform float uBottom;

            half4 main(float2 fragCoord) {
                float t = (uBottom > 0.5)
                    ? clamp(max(uBounds.y - fragCoord.y, 0.0) / max(uZoneH, 1.0), 0.0, 1.0)
                    : clamp(fragCoord.y / max(uZoneH, 1.0), 0.0, 1.0);
                float inv = 1.0 - t;
                if (inv <= 0.001) {
                    if (uDir.y > 0.5) {
                        return half4(0.0);
                    }
                    float2 p0 = clamp(fragCoord, float2(0.5), max(uBounds - float2(0.5), float2(0.5)));
                    return content.eval(p0);
                }
                float b = pow(inv, 1.85);
                if (b <= 0.001) {
                    if (uDir.y > 0.5) {
                        return half4(0.0);
                    }
                    float2 p0 = clamp(fragCoord, float2(0.5), max(uBounds - float2(0.5), float2(0.5)));
                    return content.eval(p0);
                }
                float sigma = max(uMaxSigma * b, 0.25);
                float stepPx = max(sigma / 2.2, 0.5);
                float2 maxCoord = max(uBounds - float2(0.5), float2(0.5));
                half4 acc = half4(0.0);
                float wsum = 0.0;
                for (int i = -6; i <= 6; i++) {
                    float offset = float(i) * stepPx;
                    float w = exp(-0.5 * (offset * offset) / (sigma * sigma));
                    float2 p = clamp(fragCoord + uDir * offset, float2(0.5), maxCoord);
                    acc += content.eval(p) * half(w);
                    wsum += w;
                }
                half4 blurred = acc / half(max(wsum, 0.0001));
                if (uDir.y > 0.5) {
                    float edgeA = smoothstep(0.0, 0.22, b) * uAlpha;
                    return half4(blurred.rgb * half(edgeA), half(edgeA));
                }
                return blurred;
            }
        """
    }

    private class MipEntry(
        val srcRef: WeakReference<Bitmap>,
        val mip: Bitmap,
    )

    private var attachedRecycler: RecyclerView? = null
    private var attachedScrollView: ScrollView? = null
    private var attachedNestedScrollView: NestedScrollView? = null
    private var attachedCustomHost: View? = null
    private var customScrollYProvider: (() -> Int)? = null
    private var lastScrollViewY = 0
    private var scrollViewListenerAttached = false
    private var isCapturingStrip = false
    private var externalVisibilityAlpha = 1f
    private var bottomExternalVisibilityAlpha = 1f

    var enableTopBlur: Boolean = true
        set(value) {
            if (field != value) {
                field = value
                stripDirty = true
                invalidate()
            }
        }

    var enableBottomBlur: Boolean = true
        set(value) {
            if (field != value) {
                field = value
                botStripDirty = true
                invalidate()
            }
        }

    var minZoneHeightPx: Int = 0
        set(value) {
            val clamped = value.coerceAtLeast(0)
            if (field != clamped) {
                field = clamped
                bgStripValid = false
                stripDirty = true
                invalidate()
            }
        }

    var minBottomZoneHeightPx: Int = 0
        set(value) {
            val clamped = value.coerceAtLeast(0)
            if (field != clamped) {
                field = clamped
                botBgStripValid = false
                botStripDirty = true
                invalidate()
            }
        }

    var useSolidThemeBackdrop: Boolean = false
        set(value) {
            if (field != value) {
                field = value
                bgStripValid = false
                botBgStripValid = false
                stripDirty = true
                botStripDirty = true
                invalidate()
            }
        }

    var topEdgeOcclusionPx: Int = 0
        set(value) {
            val clamped = value.coerceAtLeast(0)
            if (field != clamped) {
                field = clamped
                bgStripValid = false
                stripDirty = true
                invalidate()
            }
        }

    var bottomEdgeOcclusionPx: Int = 0
        set(value) {
            val clamped = value.coerceAtLeast(0)
            if (field != clamped) {
                field = clamped
                botBgStripValid = false
                botStripDirty = true
                invalidate()
            }
        }

    var solidBackdropColorRole: BvTheme.ColorRole = BvTheme.ColorRole.Background
        set(value) {
            if (field != value) {
                field = value
                bgStripValid = false
                botBgStripValid = false
                stripDirty = true
                botStripDirty = true
                darkVignettePaint.shader = null
                darkVignetteCachedZoneH = 0
                darkVignetteCachedRole = null
                botDarkVignettePaint.shader = null
                botDarkVignetteCachedZoneH = 0
                botDarkVignetteCachedH = 0
                botDarkVignetteCachedRole = null
                invalidate()
            }
        }

    var useHostGlassBackdrop: Boolean = false
        set(value) {
            if (field != value) {
                field = value
                bgStripValid = false
                botBgStripValid = false
                stripDirty = true
                botStripDirty = true
                botBgCachedHostGlassGen = -1
                botDarkVignettePaint.shader = null
                botDarkVignetteCachedZoneH = 0
                botDarkVignetteCachedH = 0
                botDarkVignetteCachedRole = null
                invalidate()
            }
        }

    private var bufW = 0
    private var bufCapH = 0
    private var bufZoneH = 0
    private var bufTexelY = 0
    private var scrolledAccumY = 0
    private var lastCapturedBaseScrollY = Int.MIN_VALUE
    private var isActivelyScrolling = false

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
    private var bgCachedSolidOnly = false
    private var bgCachedSolidRole: BvTheme.ColorRole? = null
    private var bgCachedBaseBmp: Bitmap? = null

    private var stripDirty = true

    private var botBufW = 0
    private var botBufCapH = 0
    private var botBufZoneH = 0
    private var botBufTexelY = 0
    private var botLastCapturedBaseScrollY = Int.MIN_VALUE

    private var botBgStripBmp: Bitmap? = null
    private var botBgStripCanvas: Canvas? = null
    private var botCapBmp: Bitmap? = null
    private var botCapCanvas: Canvas? = null
    private var botProgBlurBmpA: Bitmap? = null
    private var botProgBlurBmpB: Bitmap? = null
    private var botUseProgA = true
    private var botActiveProgBmp: Bitmap? = null

    private var botBgStripValid = false
    private var botBgCachedW = 0
    private var botBgCachedH = 0
    private var botBgCachedCapH = 0
    private var botBgCachedRootW = 0
    private var botBgCachedRootH = 0
    private var botBgCachedOffsetX = 0
    private var botBgCachedOffsetY = 0
    private var botBgCachedDark = false
    private var botBgCachedMode = -1
    private var botBgCachedDimBits = 0
    private var botBgCachedBlur = false
    private var botBgCachedSolidOnly = false
    private var botBgCachedSolidRole: BvTheme.ColorRole? = null
    private var botBgCachedHostGlass = false
    private var botBgCachedHostGlassGen = -1
    private var botLastHostGlassSyncMs = 0L
    private var botBgCachedBaseBmp: Bitmap? = null
    private val hostGlassOffsetTemp = IntArray(2)

    private var botStripDirty = true
    private var pendingDescendantRefresh = false

    private val mipCache = ArrayList<MipEntry>(MIP_MAX_ENTRIES)
    private var mipMidBmp: Bitmap? = null
    private var mipMidCanvas: Canvas? = null
    private val mipSmallCanvas = Canvas()
    private val mipSrcRect = Rect()
    private val mipMidDstRect = Rect(0, 0, MIP_MID_W, MIP_MID_H)
    private val mipSmallDstRect = Rect(0, 0, MIP_SMALL_W, MIP_SMALL_H)

    private val copySrcPaint = Paint().apply {
        xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC)
    }
    private val mipFilterPaint = Paint(Paint.FILTER_BITMAP_FLAG)
    private val filterDrawPaint = Paint(Paint.FILTER_BITMAP_FLAG)
    private val captureDrawFilter = PaintFlagsDrawFilter(
        0,
        Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG or Paint.SUBPIXEL_TEXT_FLAG,
    )
    private val darkVignettePaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private var darkVignetteCachedZoneH = 0
    private var darkVignetteCachedRole: BvTheme.ColorRole? = null
    private val botDarkVignettePaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private var botDarkVignetteCachedZoneH = 0
    private var botDarkVignetteCachedH = 0
    private var botDarkVignetteCachedRole: BvTheme.ColorRole? = null

    private val srcRectTemp = Rect()
    private val dstRectTemp = RectF()
    private val srcOffsetTemp = IntArray(4)

    private var agslRenderer: AgslProgressiveRenderer? = null
    private var bandRenderer: RenderEffectBandRenderer? = null

    private val descendantRefreshRunnable = Runnable {
        pendingDescendantRefresh = false
        if (isAttachedToWindow && width > 0 && height > 0) {
            stripDirty = true
            botStripDirty = true
            invalidate()
        }
    }

    private val idleRefreshRunnable = Runnable {
        if (isAttachedToWindow && width > 0 && height > 0) {
            stripDirty = true
            botStripDirty = true
            invalidate()
        }
    }

    private val scrollViewIdleRunnable = Runnable {
        isActivelyScrolling = false
        if (isAttachedToWindow && width > 0 && height > 0) {
            stripDirty = true
            botStripDirty = true
            invalidate()
        }
    }

    private val scrollViewObserver = ViewTreeObserver.OnScrollChangedListener {
        val sv: View = attachedScrollView ?: attachedNestedScrollView ?: return@OnScrollChangedListener
        val curY = sv.scrollY
        val dy = curY - lastScrollViewY
        lastScrollViewY = curY
        if (dy != 0 && width > 0) {
            isActivelyScrolling = true
            removeCallbacks(idleRefreshRunnable)
            removeCallbacks(scrollViewIdleRunnable)
            scrolledAccumY = curY
            invalidate()
            postDelayed(scrollViewIdleRunnable, 90L)
        }
    }

    private val scrollListener = object : RecyclerView.OnScrollListener() {
        override fun onScrolled(recyclerView: RecyclerView, dx: Int, dy: Int) {
            if (dy != 0 && width > 0) {
                removeCallbacks(idleRefreshRunnable)
                scrolledAccumY += dy
                invalidate()
            }
        }

        override fun onScrollStateChanged(recyclerView: RecyclerView, newState: Int) {
            when (newState) {
                RecyclerView.SCROLL_STATE_IDLE -> {
                    isActivelyScrolling = false
                    if (width > 0) {
                        stripDirty = true
                        botStripDirty = true
                        invalidate()
                        removeCallbacks(idleRefreshRunnable)
                        postDelayed(idleRefreshRunnable, IDLE_DECODED_COVER_REFRESH_MS)
                    }
                }
                else -> {
                    isActivelyScrolling = true
                    removeCallbacks(idleRefreshRunnable)
                }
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
        detachScrollViewObserver()
        attachedScrollView = null
        attachedNestedScrollView = null
        attachedCustomHost = null
        customScrollYProvider = null
        removeCallbacks(scrollViewIdleRunnable)
        attachedRecycler?.removeOnScrollListener(scrollListener)
        attachedRecycler = rv
        rv.addOnScrollListener(scrollListener)
        scrolledAccumY = 0
        lastCapturedBaseScrollY = Int.MIN_VALUE
        botLastCapturedBaseScrollY = Int.MIN_VALUE
        isActivelyScrolling = false
        stripDirty = true
        botStripDirty = true
        invalidate()
    }

    fun attachScrollView(sv: ScrollView) {
        if (attachedScrollView === sv) return
        attachedRecycler?.removeOnScrollListener(scrollListener)
        attachedRecycler = null
        attachedNestedScrollView = null
        attachedCustomHost = null
        customScrollYProvider = null
        detachScrollViewObserver()
        removeCallbacks(scrollViewIdleRunnable)
        attachedScrollView = sv
        lastScrollViewY = sv.scrollY
        scrolledAccumY = sv.scrollY
        lastCapturedBaseScrollY = Int.MIN_VALUE
        botLastCapturedBaseScrollY = Int.MIN_VALUE
        isActivelyScrolling = false
        stripDirty = true
        botStripDirty = true
        attachScrollViewObserver()
        invalidate()
    }

    fun attachNestedScrollView(nsv: NestedScrollView) {
        if (attachedNestedScrollView === nsv) return
        attachedRecycler?.removeOnScrollListener(scrollListener)
        attachedRecycler = null
        attachedScrollView = null
        attachedCustomHost = null
        customScrollYProvider = null
        detachScrollViewObserver()
        removeCallbacks(scrollViewIdleRunnable)
        attachedNestedScrollView = nsv
        lastScrollViewY = nsv.scrollY
        scrolledAccumY = nsv.scrollY
        lastCapturedBaseScrollY = Int.MIN_VALUE
        botLastCapturedBaseScrollY = Int.MIN_VALUE
        isActivelyScrolling = false
        stripDirty = true
        botStripDirty = true
        attachScrollViewObserver()
        invalidate()
    }

    fun attachCustomScrollHost(host: View, scrollYProvider: () -> Int) {
        if (attachedCustomHost === host) {
            customScrollYProvider = scrollYProvider
            return
        }
        attachedRecycler?.removeOnScrollListener(scrollListener)
        attachedRecycler = null
        detachScrollViewObserver()
        attachedScrollView = null
        attachedNestedScrollView = null
        removeCallbacks(scrollViewIdleRunnable)
        attachedCustomHost = host
        customScrollYProvider = scrollYProvider
        scrolledAccumY = scrollYProvider().coerceAtLeast(0)
        lastCapturedBaseScrollY = Int.MIN_VALUE
        isActivelyScrolling = false
        stripDirty = true
        invalidate()
    }

    fun notifyCustomScrollChanged(scrollY: Int) {
        val clamped = scrollY.coerceAtLeast(0)
        if (clamped != scrolledAccumY && width > 0) {
            isActivelyScrolling = true
            removeCallbacks(idleRefreshRunnable)
            removeCallbacks(scrollViewIdleRunnable)
            scrolledAccumY = clamped
            invalidate()
            postDelayed(scrollViewIdleRunnable, 90L)
        }
    }

    fun notifyCustomScrollIdle() {
        isActivelyScrolling = false
        removeCallbacks(scrollViewIdleRunnable)
        if (isAttachedToWindow && width > 0 && height > 0) {
            stripDirty = true
            invalidate()
        }
    }

    private fun attachScrollViewObserver() {
        val sv: View = attachedScrollView ?: attachedNestedScrollView ?: return
        val vto = sv.viewTreeObserver
        if (vto.isAlive && !scrollViewListenerAttached) {
            vto.addOnScrollChangedListener(scrollViewObserver)
            scrollViewListenerAttached = true
        }
    }

    private fun detachScrollViewObserver() {
        val sv: View? = attachedScrollView ?: attachedNestedScrollView
        if (scrollViewListenerAttached && sv != null) {
            val vto = sv.viewTreeObserver
            if (vto.isAlive) {
                vto.removeOnScrollChangedListener(scrollViewObserver)
            }
        }
        scrollViewListenerAttached = false
    }

    fun setExternalVisibilityAlpha(mult: Float) {
        val clamped = mult.coerceIn(0f, 1f)
        if (kotlin.math.abs(externalVisibilityAlpha - clamped) > 0.004f) {
            externalVisibilityAlpha = clamped
            invalidate()
        }
    }

    fun setBottomExternalVisibilityAlpha(mult: Float) {
        val clamped = mult.coerceIn(0f, 1f)
        if (kotlin.math.abs(bottomExternalVisibilityAlpha - clamped) > 0.004f) {
            bottomExternalVisibilityAlpha = clamped
            invalidate()
        }
    }

    fun invalidateBackdropAndBlur() {
        bgStripValid = false
        botBgStripValid = false
        stripDirty = true
        botStripDirty = true
        darkVignettePaint.shader = null
        darkVignetteCachedZoneH = 0
        darkVignetteCachedRole = null
        botDarkVignettePaint.shader = null
        botDarkVignetteCachedZoneH = 0
        botDarkVignetteCachedH = 0
        botDarkVignetteCachedRole = null
        invalidate()
    }

    @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
    override fun onDescendantInvalidated(child: View, target: View) {
        super.onDescendantInvalidated(child, target)
        if (!isCapturingStrip &&
            !isActivelyScrolling &&
            isAttachedToWindow &&
            width > 0 &&
            height > 0 &&
            ((enableTopBlur && externalVisibilityAlpha > 0.005f) || (enableBottomBlur && bottomExternalVisibilityAlpha > 0.005f)) &&
            !BvPlaybackSettings.powerSaverMode &&
            !BvTheme.isLowRamDevice &&
            !BvTheme.reduceTransparency &&
            !pendingDescendantRefresh
        ) {
            pendingDescendantRefresh = true
            postDelayed(descendantRefreshRunnable, 120L)
        }
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        attachedRecycler?.let { rv ->
            rv.removeOnScrollListener(scrollListener)
            rv.addOnScrollListener(scrollListener)
        }
        if (attachedScrollView != null || attachedNestedScrollView != null) {
            attachScrollViewObserver()
        }
        bgStripValid = false
        botBgStripValid = false
        stripDirty = true
        botStripDirty = true
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        bgStripValid = false
        botBgStripValid = false
        stripDirty = true
        botStripDirty = true
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        super.onLayout(changed, left, top, right, bottom)
        if (changed) {
            stripDirty = true
            botStripDirty = true
        }
    }

    override fun canScrollVertically(direction: Int): Boolean {
        return attachedRecycler?.canScrollVertically(direction)
            ?: attachedScrollView?.canScrollVertically(direction)
            ?: attachedNestedScrollView?.canScrollVertically(direction)
            ?: super.canScrollVertically(direction)
    }

    private fun resolveVisibleStatusBarHeightPx(): Int {
        return ViewCompat.getRootWindowInsets(this)
            ?.getInsets(WindowInsetsCompat.Type.statusBars())
            ?.top
            ?.coerceAtLeast(0)
            ?: 0
    }

    private fun computeZoneHeightPx(): Int {
        val visibleSbH = resolveVisibleStatusBarHeightPx()
        val occlusionPx = visibleSbH + topEdgeOcclusionPx
        val h = height
        val bareDesired = if (h > 0) (h * 0.055f).roundToInt().coerceIn(BvTheme.dp(26), BvTheme.dp(52)) else BvTheme.dp(36)
        val occludedDesired = if (occlusionPx > 0) (occlusionPx + BvTheme.dp(24)).coerceAtMost(BvTheme.dp(88)) else 0
        val desired = maxOf(maxOf(bareDesired, occludedDesired), minZoneHeightPx)
        val maxCap = maxOf(if (occlusionPx > 0) BvTheme.dp(88) else BvTheme.dp(56), minZoneHeightPx)
        val capByHeight = if (h > 0) (h * 0.16f).roundToInt() else desired
        val floorPx = BvTheme.dp(24)
        return minOf(desired, maxOf(capByHeight, minZoneHeightPx)).coerceIn(floorPx, maxOf(floorPx, maxCap))
    }

    private fun computeActivationStrength(): Float {
        val rv = attachedRecycler
        if (rv != null) {
            if (rv.childCount == 0) return 0f
            val lm = rv.layoutManager ?: return 0f
            val firstPos = when (lm) {
                is GridLayoutManager -> lm.findFirstVisibleItemPosition()
                is LinearLayoutManager -> lm.findFirstVisibleItemPosition()
                else -> RecyclerView.NO_POSITION
            }
            if (firstPos == RecyclerView.NO_POSITION) return 0f
            if (firstPos > 0) return 1f
            val firstView = lm.findViewByPosition(0) ?: rv.getChildAt(0) ?: return 0f
            val scrolledPx = (rv.paddingTop - lm.getDecoratedTop(firstView)).toFloat().coerceAtLeast(0f)
            val startPx = BvTheme.dpF(2f)
            val rampPx = BvTheme.dpF(18f).coerceAtLeast(1f)
            return ((scrolledPx - startPx) / rampPx).coerceIn(0f, 1f)
        }
        val sv: View? = attachedScrollView ?: attachedNestedScrollView
        if (sv != null) {
            val scrolledPx = sv.scrollY.toFloat().coerceAtLeast(0f)
            val startPx = BvTheme.dpF(2f)
            val rampPx = BvTheme.dpF(18f).coerceAtLeast(1f)
            return ((scrolledPx - startPx) / rampPx).coerceIn(0f, 1f)
        }
        if (attachedCustomHost != null) {
            val scrolledPx = (customScrollYProvider?.invoke()?.toFloat()?.coerceAtLeast(0f) ?: 0f)
            val startPx = BvTheme.dpF(2f)
            val rampPx = BvTheme.dpF(18f).coerceAtLeast(1f)
            return ((scrolledPx - startPx) / rampPx).coerceIn(0f, 1f)
        }
        return 0f
    }

    private fun resolveVisibleNavBarHeightPx(): Int {
        return ViewCompat.getRootWindowInsets(this)
            ?.getInsets(WindowInsetsCompat.Type.navigationBars())
            ?.bottom
            ?.coerceAtLeast(0)
            ?: 0
    }

    private fun computeBottomZoneHeightPx(): Int {
        val visibleNavH = resolveVisibleNavBarHeightPx()
        val occlusionPx = visibleNavH + bottomEdgeOcclusionPx
        val h = height
        val bareDesired = if (h > 0) (h * 0.062f).roundToInt().coerceIn(BvTheme.dp(30), BvTheme.dp(58)) else BvTheme.dp(40)
        val occludedDesired = if (occlusionPx > 0) (occlusionPx + BvTheme.dp(24)).coerceAtMost(BvTheme.dp(96)) else 0
        val desired = maxOf(maxOf(bareDesired, occludedDesired), minBottomZoneHeightPx)
        val maxCap = maxOf(if (occlusionPx > 0) BvTheme.dp(96) else BvTheme.dp(60), minBottomZoneHeightPx)
        val heightRatio = if (minBottomZoneHeightPx > 0) 0.24f else 0.18f
        val capByHeight = if (h > 0) (h * heightRatio).roundToInt() else desired
        val floorPx = BvTheme.dp(28)
        return minOf(desired, maxOf(capByHeight, minBottomZoneHeightPx)).coerceIn(floorPx, maxOf(floorPx, maxCap))
    }

    private fun computeBottomActivationStrength(): Float {
        val startPx = BvTheme.dpF(2f)
        val rampPx = BvTheme.dpF(18f).coerceAtLeast(1f)
        val rv = attachedRecycler
        if (rv != null) {
            val adapter = rv.adapter ?: return 0f
            val total = adapter.itemCount
            if (total == 0 || rv.childCount == 0) return 0f
            val lm = rv.layoutManager ?: return 0f
            val lastPos = when (lm) {
                is GridLayoutManager -> lm.findLastVisibleItemPosition()
                is LinearLayoutManager -> lm.findLastVisibleItemPosition()
                else -> RecyclerView.NO_POSITION
            }
            if (lastPos == RecyclerView.NO_POSITION) return 0f
            if (lastPos < total - 1) return 1f
            var maxDecoratedBottom = Int.MIN_VALUE
            for (i in 0 until rv.childCount) {
                val child = rv.getChildAt(i) ?: continue
                if (child.visibility != View.VISIBLE) continue
                val bot = lm.getDecoratedBottom(child)
                if (bot > maxDecoratedBottom) maxDecoratedBottom = bot
            }
            if (maxDecoratedBottom == Int.MIN_VALUE) return 0f
            val remainingPx = (maxDecoratedBottom + rv.paddingBottom - rv.height).toFloat().coerceAtLeast(0f)
            return ((remainingPx - startPx) / rampPx).coerceIn(0f, 1f)
        }
        val sv: ViewGroup? = attachedScrollView ?: attachedNestedScrollView
        if (sv != null) {
            val content = sv.getChildAt(0) ?: return 0f
            val maxScrollY = (content.height + sv.paddingTop + sv.paddingBottom - sv.height).coerceAtLeast(0)
            val remainingPx = (maxScrollY - sv.scrollY).toFloat().coerceAtLeast(0f)
            return ((remainingPx - startPx) / rampPx).coerceIn(0f, 1f)
        }
        return 0f
    }

    private fun ensureStripBuffers(w: Int, zoneH: Int): Boolean {
        val texelY = BvTheme.dpF(1.0f).roundToInt().coerceIn(2, 4)
        val bw = ((w / texelY.toFloat()).roundToInt().coerceIn(192, 640)) and 1.inv()
        val zoneBh = (((zoneH + texelY - 1) / texelY) + 2).coerceIn(24, 128)
        val padRows = (BvTheme.dpF(4f) / texelY.toFloat()).roundToInt().coerceAtLeast(4)
        val capBh = ((zoneBh + padRows + 1) and 1.inv()).coerceIn(zoneBh + 4, 144)

        if (bufW == bw &&
            bufCapH == capBh &&
            bufZoneH == zoneBh &&
            bufTexelY == texelY &&
            bgStripBmp?.isRecycled == false &&
            capBmp?.isRecycled == false &&
            progBlurBmpA?.isRecycled == false &&
            progBlurBmpB?.isRecycled == false
        ) {
            return true
        }

        releaseStripOnlyBuffers()
        return try {
            bgStripBmp = Bitmap.createBitmap(bw, capBh, Bitmap.Config.ARGB_8888).also { bgStripCanvas = Canvas(it) }
            capBmp = Bitmap.createBitmap(bw, capBh, Bitmap.Config.ARGB_8888).also { capCanvas = Canvas(it) }
            progBlurBmpA = Bitmap.createBitmap(bw, zoneBh, Bitmap.Config.ARGB_8888)
            progBlurBmpB = Bitmap.createBitmap(bw, zoneBh, Bitmap.Config.ARGB_8888)
            bufW = bw
            bufCapH = capBh
            bufZoneH = zoneBh
            bufTexelY = texelY
            lastCapturedBaseScrollY = Int.MIN_VALUE
            bgStripValid = false
            stripDirty = true
            useProgA = true
            activeProgBmp = null
            true
        } catch (_: Throwable) {
            releaseStripOnlyBuffers()
            false
        }
    }

    private fun sampleCoverMip(src: Bitmap): Bitmap {
        var i = mipCache.size - 1
        var matchIndex = -1
        var reusableMip: Bitmap? = null
        while (i >= 0) {
            val entry = mipCache[i]
            val ref = entry.srcRef.get()
            if (ref == null || ref.isRecycled || entry.mip.isRecycled) {
                mipCache.removeAt(i)
                if (matchIndex > i) matchIndex--
                if (!entry.mip.isRecycled &&
                    reusableMip == null &&
                    entry.mip.width == MIP_SMALL_W &&
                    entry.mip.height == MIP_SMALL_H
                ) {
                    reusableMip = entry.mip
                } else if (!entry.mip.isRecycled) {
                    entry.mip.recycle()
                }
            } else if (ref === src) {
                matchIndex = i
            }
            i--
        }
        if (matchIndex >= 0) {
            reusableMip?.let { if (!it.isRecycled) it.recycle() }
            val hit = mipCache.removeAt(matchIndex)
            mipCache.add(hit)
            return hit.mip
        }

        return try {
            val sw = src.width
            val sh = src.height
            if (sw <= MIP_SMALL_W + 24 && sh <= MIP_SMALL_H + 16) {
                reusableMip?.let { if (!it.isRecycled) it.recycle() }
                return src
            }

            if (sw * 9 > sh * 16) {
                val cropW = ((sh * 16f) / 9f).roundToInt().coerceIn(1, sw)
                val cropX = ((sw - cropW) / 2).coerceAtLeast(0)
                mipSrcRect.set(cropX, 0, cropX + cropW, sh)
            } else {
                val cropH = ((sw * 9f) / 16f).roundToInt().coerceIn(1, sh)
                val cropY = ((sh - cropH) / 2).coerceAtLeast(0)
                mipSrcRect.set(0, cropY, sw, cropY + cropH)
            }

            if (reusableMip == null && mipCache.size >= MIP_MAX_ENTRIES) {
                val evicted = mipCache.removeAt(0)
                if (!evicted.mip.isRecycled &&
                    evicted.mip.width == MIP_SMALL_W &&
                    evicted.mip.height == MIP_SMALL_H
                ) {
                    reusableMip = evicted.mip
                } else if (!evicted.mip.isRecycled) {
                    evicted.mip.recycle()
                }
            }
            val mip = reusableMip ?: Bitmap.createBitmap(MIP_SMALL_W, MIP_SMALL_H, Bitmap.Config.ARGB_8888)
            mipSmallCanvas.setBitmap(mip)
            if (sw <= MIP_MID_W + 100 && sh <= MIP_MID_H + 60) {
                mipSmallCanvas.drawBitmap(src, mipSrcRect, mipSmallDstRect, mipFilterPaint)
            } else {
                var mid = mipMidBmp
                var midCanvas = mipMidCanvas
                if (mid == null || mid.isRecycled || midCanvas == null) {
                    mid = Bitmap.createBitmap(MIP_MID_W, MIP_MID_H, Bitmap.Config.ARGB_8888)
                    midCanvas = Canvas(mid)
                    mipMidBmp = mid
                    mipMidCanvas = midCanvas
                }
                midCanvas.drawBitmap(src, mipSrcRect, mipMidDstRect, mipFilterPaint)
                mipSmallCanvas.drawBitmap(mid, mipMidDstRect, mipSmallDstRect, mipFilterPaint)
            }
            mipSmallCanvas.setBitmap(null)

            while (mipCache.size >= MIP_MAX_ENTRIES) {
                val evicted = mipCache.removeAt(0)
                if (!evicted.mip.isRecycled) evicted.mip.recycle()
            }
            mipCache.add(MipEntry(WeakReference(src), mip))
            mip
        } catch (_: Throwable) {
            reusableMip?.let { if (!it.isRecycled) it.recycle() }
            src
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
            var pOx = 0
            var pOy = 0
            var pCur: View? = this
            var fullAncestor: View? = null
            while (pCur != null) {
                if (source.width > 0 && source.height > 0 &&
                    pCur.width >= source.width && pCur.height >= source.height
                ) {
                    fullAncestor = pCur
                    break
                }
                pOx += pCur.left
                pOy += pCur.top
                pCur = pCur.parent as? View
            }
            if (fullAncestor != null) {
                out[0] = pOx
                out[1] = pOy
                out[2] = fullAncestor.width
                out[3] = fullAncestor.height
            } else {
                out[0] = 0
                out[1] = 0
                out[2] = w
                out[3] = h
            }
        }
    }

    private fun findAncestorGlassView(): BvGlassView? {
        var cur: View? = parent as? View
        while (cur != null) {
            if (cur is BvGlassView) return cur
            cur = cur.parent as? View
        }
        return null
    }

    private fun resolveOffsetToAncestor(ancestor: View, out: IntArray): Boolean {
        var ox = 0
        var oy = 0
        var cur: View? = this
        while (cur != null) {
            if (cur === ancestor) {
                out[0] = ox
                out[1] = oy
                return true
            }
            ox += cur.left + cur.translationX.roundToInt()
            oy += cur.top + cur.translationY.roundToInt()
            cur = cur.parent as? View
        }
        return false
    }

    private fun ensureStaticBackgroundStrip(w: Int, capScreenH: Int) {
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
        val solidOnly = useSolidThemeBackdrop || !BvBackgroundManager.hasWallpaper()
        val solidRole = solidBackdropColorRole
        val baseBmp = BvBackgroundManager.getCachedBaseBitmap(context)

        if (bgStripValid &&
            bgCachedW == w &&
            bgCachedCapH == capScreenH &&
            bgCachedRootW == rootW &&
            bgCachedRootH == rootH &&
            bgCachedOffsetX == ox &&
            bgCachedOffsetY == oy &&
            bgCachedDark == dark &&
            bgCachedMode == mode &&
            bgCachedDimBits == dimBits &&
            bgCachedBlur == effBlur &&
            bgCachedSolidOnly == solidOnly &&
            bgCachedSolidRole == solidRole &&
            bgCachedBaseBmp === baseBmp
        ) {
            return
        }

        if (solidOnly) {
            bgCanvas.drawColor(BvTheme.color(solidRole, dark = dark))
        } else {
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
                scaleY = bufCapH.toFloat() / capScreenH.toFloat(),
            )
        }

        bgStripValid = true
        bgCachedW = w
        bgCachedCapH = capScreenH
        bgCachedRootW = rootW
        bgCachedRootH = rootH
        bgCachedOffsetX = ox
        bgCachedOffsetY = oy
        bgCachedDark = dark
        bgCachedMode = mode
        bgCachedDimBits = dimBits
        bgCachedBlur = effBlur
        bgCachedSolidOnly = solidOnly
        bgCachedSolidRole = solidRole
        bgCachedBaseBmp = baseBmp
        stripDirty = true
    }

    private fun captureTopBand(w: Int, capScreenH: Int, remY: Int): Boolean {
        val bgBmp = bgStripBmp ?: return false
        val cCanvas = capCanvas ?: return false

        cCanvas.drawBitmap(bgBmp, 0f, 0f, copySrcPaint)
        val save = cCanvas.save()
        cCanvas.drawFilter = captureDrawFilter
        cCanvas.scale(bufW.toFloat() / w.toFloat(), 1f / bufTexelY.toFloat())
        cCanvas.clipRect(0, 0, w, capScreenH)
        isCapturingStrip = true
        try {
            val rv = attachedRecycler
            if (rv != null) {
                val rvX = rv.left.toFloat()
                val rvY = rv.top.toFloat()
                val count = rv.childCount
                for (i in 0 until count) {
                    val child = rv.getChildAt(i) ?: continue
                    if (child.visibility != View.VISIBLE || child.alpha <= 0.01f) continue
                    val childTop = rvY + child.top + child.translationY + remY
                    val childBottom = childTop + child.height * child.scaleY
                    if (childBottom <= 0f || childTop >= capScreenH) continue

                    val childLeft = rvX + child.left + child.translationX
                    val childSave = cCanvas.save()
                    cCanvas.translate(childLeft, childTop)
                    if (child is VideoCardView &&
                        !child.isNotInterestedOverlayVisible &&
                        child.scaleX == 1f &&
                        child.scaleY == 1f &&
                        child.alpha >= 0.99f
                    ) {
                        child.drawIntoBlurStrip(cCanvas, -childTop, capScreenH.toFloat() - childTop, ::sampleCoverMip)
                    } else {
                        if (child.scaleX != 1f || child.scaleY != 1f) {
                            cCanvas.scale(child.scaleX, child.scaleY, child.pivotX, child.pivotY)
                        }
                        child.draw(cCanvas)
                    }
                    cCanvas.restoreToCount(childSave)
                }
            } else {
                val sv: ViewGroup? = attachedScrollView ?: attachedNestedScrollView
                val content = sv?.getChildAt(0)
                if (sv != null && content != null && content.visibility == View.VISIBLE) {
                    val childSave = cCanvas.save()
                    cCanvas.translate(
                        (sv.left + content.left - sv.scrollX).toFloat(),
                        (sv.top + content.top - sv.scrollY + remY).toFloat(),
                    )
                    content.draw(cCanvas)
                    cCanvas.restoreToCount(childSave)
                } else {
                    val custom = attachedCustomHost
                    if (custom != null && custom.visibility == View.VISIBLE) {
                        val childSave = cCanvas.save()
                        cCanvas.translate(custom.left.toFloat(), custom.top.toFloat() + remY)
                        custom.draw(cCanvas)
                        cCanvas.restoreToCount(childSave)
                    }
                }
            }
        } finally {
            cCanvas.drawFilter = null
            isCapturingStrip = false
            cCanvas.restoreToCount(save)
        }
        return true
    }

    private fun updateProgressiveStrip(
        w: Int,
        capScreenH: Int,
        remY: Int,
    ) {
        val cBmp = capBmp ?: return
        val dst = (if (useProgA) progBlurBmpA else progBlurBmpB) ?: return
        if (!captureTopBand(w, capScreenH, remY)) return

        if (BiliCore.progressiveTopBlur(cBmp, dst, PROGRESSIVE_BLUR_STRENGTH)) {
            useProgA = !useProgA
            activeProgBmp = dst
            lastCapturedBaseScrollY = scrolledAccumY - remY
            stripDirty = false
        }
    }

    private fun recordHardwareSource(
        rec: Canvas,
        w: Int,
        capScreenH: Int,
        scale: Float,
    ) {
        rec.scale(scale, scale)
        if (useSolidThemeBackdrop || !BvBackgroundManager.hasWallpaper()) {
            rec.drawColor(BvTheme.color(solidBackdropColorRole))
        } else {
            resolveSourceOffset(w, height, srcOffsetTemp)
            BvBackgroundManager.drawBackdropSlice(
                context = context,
                canvas = rec,
                dstW = w,
                dstH = capScreenH,
                rootW = srcOffsetTemp[2],
                rootH = srcOffsetTemp[3],
                offsetX = srcOffsetTemp[0],
                offsetY = srcOffsetTemp[1],
                scaleX = 1f,
                scaleY = 1f,
            )
        }
        isCapturingStrip = true
        try {
            val rv = attachedRecycler
            if (rv != null) {
                val rvX = rv.left.toFloat()
                val rvY = rv.top.toFloat()
                val count = rv.childCount
                for (i in 0 until count) {
                    val child = rv.getChildAt(i) ?: continue
                    if (child.visibility != View.VISIBLE || child.alpha <= 0.01f) continue
                    val childTop = rvY + child.top + child.translationY
                    val childBottom = childTop + child.height * child.scaleY
                    if (childBottom <= 0f || childTop >= capScreenH) continue

                    val childLeft = rvX + child.left + child.translationX
                    val childSave = rec.save()
                    rec.translate(childLeft, childTop)
                    if (child.scaleX != 1f || child.scaleY != 1f) {
                        rec.scale(child.scaleX, child.scaleY, child.pivotX, child.pivotY)
                    }
                    child.draw(rec)
                    rec.restoreToCount(childSave)
                }
            } else {
                val sv: ViewGroup? = attachedScrollView ?: attachedNestedScrollView
                val content = sv?.getChildAt(0)
                if (sv != null && content != null && content.visibility == View.VISIBLE) {
                    val childSave = rec.save()
                    rec.translate(
                        (sv.left + content.left - sv.scrollX).toFloat(),
                        (sv.top + content.top - sv.scrollY).toFloat(),
                    )
                    content.draw(rec)
                    rec.restoreToCount(childSave)
                } else {
                    val custom = attachedCustomHost
                    if (custom != null && custom.visibility == View.VISIBLE) {
                        val childSave = rec.save()
                        rec.translate(custom.left.toFloat(), custom.top.toFloat())
                        custom.draw(rec)
                        rec.restoreToCount(childSave)
                    }
                }
            }
        } finally {
            isCapturingStrip = false
        }
    }

    @RequiresApi(33)
    private inner class AgslProgressiveRenderer {
        private val srcNode = RenderNode("bv-haze-src")
        private val blurNode = RenderNode("bv-haze-agsl")
        private val botSrcNode = RenderNode("bv-haze-bot-src")
        private val botBlurNode = RenderNode("bv-haze-bot-agsl")
        private var vertShader: RuntimeShader? = null
        private var horizShader: RuntimeShader? = null
        private var failed = false

        fun draw(canvas: Canvas, w: Int, zoneH: Int, alpha: Float): Boolean {
            if (failed) return false
            val vs: RuntimeShader
            val hs: RuntimeShader
            try {
                vs = vertShader ?: RuntimeShader(AGSL_PROG_BLUR_SHADER).also { vertShader = it }
                hs = horizShader ?: RuntimeShader(AGSL_PROG_BLUR_SHADER).also { horizShader = it }
            } catch (_: Throwable) {
                failed = true
                return false
            }

            val scale = HARDWARE_SCALE
            val sw = (w * scale).roundToInt().coerceAtLeast(16)
            val capScreenH = zoneH + BvTheme.dp(12)
            val sh = (capScreenH * scale).roundToInt().coerceAtLeast(16)
            val scaledZoneH = zoneH * scale
            val maxSigma = BvTheme.dpF(MAX_BLUR_DP) * scale

            srcNode.setPosition(0, 0, sw, sh)
            val sRec = srcNode.beginRecording(sw, sh)
            try {
                recordHardwareSource(sRec, w, capScreenH, scale)
            } finally {
                srcNode.endRecording()
            }

            hs.setFloatUniform("uDir", 1f, 0f)
            hs.setFloatUniform("uBounds", sw.toFloat(), sh.toFloat())
            hs.setFloatUniform("uZoneH", scaledZoneH)
            hs.setFloatUniform("uMaxSigma", maxSigma)
            hs.setFloatUniform("uAlpha", alpha)
            hs.setFloatUniform("uBottom", 0f)

            vs.setFloatUniform("uDir", 0f, 1f)
            vs.setFloatUniform("uBounds", sw.toFloat(), sh.toFloat())
            vs.setFloatUniform("uZoneH", scaledZoneH)
            vs.setFloatUniform("uMaxSigma", maxSigma)
            vs.setFloatUniform("uAlpha", alpha)
            vs.setFloatUniform("uBottom", 0f)

            val horizFx = RenderEffect.createRuntimeShaderEffect(hs, "content")
            val vertFx = RenderEffect.createRuntimeShaderEffect(vs, "content")
            blurNode.setPosition(0, 0, sw, sh)
            blurNode.setRenderEffect(RenderEffect.createChainEffect(vertFx, horizFx))
            val bRec = blurNode.beginRecording(sw, sh)
            try {
                bRec.drawRenderNode(srcNode)
            } finally {
                blurNode.endRecording()
            }

            val save = canvas.save()
            canvas.clipRect(0, 0, w, zoneH)
            canvas.scale(1f / scale, 1f / scale)
            canvas.drawRenderNode(blurNode)
            canvas.restoreToCount(save)
            return true
        }

        fun drawBottom(canvas: Canvas, w: Int, h: Int, zoneH: Int, alpha: Float): Boolean {
            if (failed) return false
            val vs: RuntimeShader
            val hs: RuntimeShader
            try {
                vs = vertShader ?: RuntimeShader(AGSL_PROG_BLUR_SHADER).also { vertShader = it }
                hs = horizShader ?: RuntimeShader(AGSL_PROG_BLUR_SHADER).also { horizShader = it }
            } catch (_: Throwable) {
                failed = true
                return false
            }

            val scale = HARDWARE_SCALE
            val sw = (w * scale).roundToInt().coerceAtLeast(16)
            val capScreenH = (zoneH + BvTheme.dp(12)).coerceAtMost(h)
            val sh = (capScreenH * scale).roundToInt().coerceAtLeast(16)
            val scaledZoneH = zoneH * scale
            val maxSigma = BvTheme.dpF(MAX_BLUR_DP) * scale

            botSrcNode.setPosition(0, 0, sw, sh)
            val sRec = botSrcNode.beginRecording(sw, sh)
            try {
                recordHardwareBottomSource(sRec, w, h, capScreenH, scale)
            } finally {
                botSrcNode.endRecording()
            }

            hs.setFloatUniform("uDir", 1f, 0f)
            hs.setFloatUniform("uBounds", sw.toFloat(), sh.toFloat())
            hs.setFloatUniform("uZoneH", scaledZoneH)
            hs.setFloatUniform("uMaxSigma", maxSigma)
            hs.setFloatUniform("uAlpha", alpha)
            hs.setFloatUniform("uBottom", 1f)

            vs.setFloatUniform("uDir", 0f, 1f)
            vs.setFloatUniform("uBounds", sw.toFloat(), sh.toFloat())
            vs.setFloatUniform("uZoneH", scaledZoneH)
            vs.setFloatUniform("uMaxSigma", maxSigma)
            vs.setFloatUniform("uAlpha", alpha)
            vs.setFloatUniform("uBottom", 1f)

            val horizFx = RenderEffect.createRuntimeShaderEffect(hs, "content")
            val vertFx = RenderEffect.createRuntimeShaderEffect(vs, "content")
            botBlurNode.setPosition(0, 0, sw, sh)
            botBlurNode.setRenderEffect(RenderEffect.createChainEffect(vertFx, horizFx))
            val bRec = botBlurNode.beginRecording(sw, sh)
            try {
                bRec.drawRenderNode(botSrcNode)
            } finally {
                botBlurNode.endRecording()
            }

            val save = canvas.save()
            canvas.clipRect(0, h - zoneH, w, h)
            canvas.translate(0f, (h - capScreenH).toFloat())
            canvas.scale(1f / scale, 1f / scale)
            canvas.drawRenderNode(botBlurNode)
            canvas.restoreToCount(save)
            return true
        }

        fun release() {
            srcNode.discardDisplayList()
            blurNode.discardDisplayList()
            botSrcNode.discardDisplayList()
            botBlurNode.discardDisplayList()
        }
    }

    @RequiresApi(31)
    private inner class RenderEffectBandRenderer {
        private val srcNode = RenderNode("bv-haze-src31")
        private val lightNode = RenderNode("bv-haze-light31")
        private val medNode = RenderNode("bv-haze-med31")
        private val heavyNode = RenderNode("bv-haze-heavy31")
        private val botSrcNode = RenderNode("bv-haze-bot-src31")
        private val botLightNode = RenderNode("bv-haze-bot-light31")
        private val botMedNode = RenderNode("bv-haze-bot-med31")
        private val botHeavyNode = RenderNode("bv-haze-bot-heavy31")
        private val layerPaint = Paint(Paint.FILTER_BITMAP_FLAG)
        private val maskPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            blendMode = BlendMode.DST_IN
        }
        private var cachedLightR = -1f
        private var cachedMedR = -1f
        private var cachedHeavyR = -1f
        private var cachedScaledZoneH = -1f
        private var botCachedSh = -1f
        private var botCachedScaledZoneH = -1f

        private val lightStops = floatArrayOf(0.0f, 0.42f, 0.72f, 0.90f, 1.0f)
        private val lightColors = intArrayOf(255, 255, 128, 28, 0).map { ColorUtils.setAlphaComponent(Color.BLACK, it) }.toIntArray()
        private val medStops = floatArrayOf(0.0f, 0.18f, 0.45f, 0.70f, 1.0f)
        private val medColors = intArrayOf(255, 220, 96, 0, 0).map { ColorUtils.setAlphaComponent(Color.BLACK, it) }.toIntArray()
        private val heavyStops = floatArrayOf(0.0f, 0.12f, 0.34f, 0.55f, 1.0f)
        private val heavyColors = intArrayOf(255, 168, 42, 0, 0).map { ColorUtils.setAlphaComponent(Color.BLACK, it) }.toIntArray()
        private var lightMaskShader: LinearGradient? = null
        private var medMaskShader: LinearGradient? = null
        private var heavyMaskShader: LinearGradient? = null
        private var botLightMaskShader: LinearGradient? = null
        private var botMedMaskShader: LinearGradient? = null
        private var botHeavyMaskShader: LinearGradient? = null

        private fun syncRadii(scale: Float) {
            val rLight = BvTheme.dpF(1.2f) * scale
            val rMed = BvTheme.dpF(2.6f) * scale
            val rHeavy = BvTheme.dpF(MAX_BLUR_DP) * scale

            if (rLight != cachedLightR) {
                val fx = RenderEffect.createBlurEffect(rLight, rLight, Shader.TileMode.CLAMP)
                lightNode.setRenderEffect(fx)
                botLightNode.setRenderEffect(fx)
                cachedLightR = rLight
            }
            if (rMed != cachedMedR) {
                val fx = RenderEffect.createBlurEffect(rMed, rMed, Shader.TileMode.CLAMP)
                medNode.setRenderEffect(fx)
                botMedNode.setRenderEffect(fx)
                cachedMedR = rMed
            }
            if (rHeavy != cachedHeavyR) {
                val fx = RenderEffect.createBlurEffect(rHeavy, rHeavy, Shader.TileMode.CLAMP)
                heavyNode.setRenderEffect(fx)
                botHeavyNode.setRenderEffect(fx)
                cachedHeavyR = rHeavy
            }
        }

        fun draw(canvas: Canvas, w: Int, zoneH: Int, alpha: Float): Boolean {
            val scale = HARDWARE_SCALE
            val sw = (w * scale).roundToInt().coerceAtLeast(16)
            val capScreenH = zoneH + BvTheme.dp(12)
            val sh = (capScreenH * scale).roundToInt().coerceAtLeast(16)
            val scaledZoneH = zoneH * scale

            syncRadii(scale)
            if (kotlin.math.abs(cachedScaledZoneH - scaledZoneH) > 0.25f) {
                lightMaskShader = LinearGradient(0f, 0f, 0f, scaledZoneH, lightColors, lightStops, Shader.TileMode.CLAMP)
                medMaskShader = LinearGradient(0f, 0f, 0f, scaledZoneH, medColors, medStops, Shader.TileMode.CLAMP)
                heavyMaskShader = LinearGradient(0f, 0f, 0f, scaledZoneH, heavyColors, heavyStops, Shader.TileMode.CLAMP)
                cachedScaledZoneH = scaledZoneH
            }

            srcNode.setPosition(0, 0, sw, sh)
            val sRec = srcNode.beginRecording(sw, sh)
            try {
                recordHardwareSource(sRec, w, capScreenH, scale)
            } finally {
                srcNode.endRecording()
            }

            recordBand(srcNode, lightNode, sw, sh)
            recordBand(srcNode, medNode, sw, sh)
            recordBand(srcNode, heavyNode, sw, sh)

            val save = canvas.save()
            canvas.clipRect(0, 0, w, zoneH)
            val alphaInt = (alpha * 255f).roundToInt().coerceIn(0, 255)
            val outerSave = if (alphaInt < 255) {
                canvas.saveLayerAlpha(0f, 0f, w.toFloat(), zoneH.toFloat(), alphaInt)
            } else {
                -1
            }
            canvas.scale(1f / scale, 1f / scale)
            drawMaskedBand(canvas, lightNode, lightMaskShader, 0f, sw.toFloat(), scaledZoneH)
            drawMaskedBand(canvas, medNode, medMaskShader, 0f, sw.toFloat(), scaledZoneH)
            drawMaskedBand(canvas, heavyNode, heavyMaskShader, 0f, sw.toFloat(), scaledZoneH)
            if (outerSave >= 0) {
                canvas.restoreToCount(outerSave)
            }
            canvas.restoreToCount(save)
            return true
        }

        fun drawBottom(canvas: Canvas, w: Int, h: Int, zoneH: Int, alpha: Float): Boolean {
            val scale = HARDWARE_SCALE
            val sw = (w * scale).roundToInt().coerceAtLeast(16)
            val capScreenH = (zoneH + BvTheme.dp(12)).coerceAtMost(h)
            val sh = (capScreenH * scale).roundToInt().coerceAtLeast(16)
            val scaledZoneH = zoneH * scale

            syncRadii(scale)
            val shF = sh.toFloat()
            val bandTopF = (shF - scaledZoneH).coerceAtLeast(0f)
            if (kotlin.math.abs(botCachedScaledZoneH - scaledZoneH) > 0.25f ||
                kotlin.math.abs(botCachedSh - shF) > 0.25f
            ) {
                botLightMaskShader = LinearGradient(0f, shF, 0f, bandTopF, lightColors, lightStops, Shader.TileMode.CLAMP)
                botMedMaskShader = LinearGradient(0f, shF, 0f, bandTopF, medColors, medStops, Shader.TileMode.CLAMP)
                botHeavyMaskShader = LinearGradient(0f, shF, 0f, bandTopF, heavyColors, heavyStops, Shader.TileMode.CLAMP)
                botCachedScaledZoneH = scaledZoneH
                botCachedSh = shF
            }

            botSrcNode.setPosition(0, 0, sw, sh)
            val sRec = botSrcNode.beginRecording(sw, sh)
            try {
                recordHardwareBottomSource(sRec, w, h, capScreenH, scale)
            } finally {
                botSrcNode.endRecording()
            }

            recordBand(botSrcNode, botLightNode, sw, sh)
            recordBand(botSrcNode, botMedNode, sw, sh)
            recordBand(botSrcNode, botHeavyNode, sw, sh)

            val save = canvas.save()
            canvas.clipRect(0, h - zoneH, w, h)
            val alphaInt = (alpha * 255f).roundToInt().coerceIn(0, 255)
            val outerSave = if (alphaInt < 255) {
                canvas.saveLayerAlpha(0f, (h - zoneH).toFloat(), w.toFloat(), h.toFloat(), alphaInt)
            } else {
                -1
            }
            canvas.translate(0f, (h - capScreenH).toFloat())
            canvas.scale(1f / scale, 1f / scale)
            drawMaskedBand(canvas, botLightNode, botLightMaskShader, bandTopF, sw.toFloat(), shF)
            drawMaskedBand(canvas, botMedNode, botMedMaskShader, bandTopF, sw.toFloat(), shF)
            drawMaskedBand(canvas, botHeavyNode, botHeavyMaskShader, bandTopF, sw.toFloat(), shF)
            if (outerSave >= 0) {
                canvas.restoreToCount(outerSave)
            }
            canvas.restoreToCount(save)
            return true
        }

        private fun recordBand(src: RenderNode, node: RenderNode, sw: Int, sh: Int) {
            node.setPosition(0, 0, sw, sh)
            val bRec = node.beginRecording(sw, sh)
            try {
                bRec.drawRenderNode(src)
            } finally {
                node.endRecording()
            }
        }

        private fun drawMaskedBand(
            canvas: Canvas,
            node: RenderNode,
            shader: LinearGradient?,
            topY: Float,
            sw: Float,
            botY: Float,
        ) {
            if (shader == null) return
            val layer = canvas.saveLayer(0f, topY, sw, botY, layerPaint)
            canvas.drawRenderNode(node)
            maskPaint.shader = shader
            canvas.drawRect(0f, topY, sw, botY, maskPaint)
            canvas.restoreToCount(layer)
        }

        fun release() {
            srcNode.discardDisplayList()
            lightNode.discardDisplayList()
            medNode.discardDisplayList()
            heavyNode.discardDisplayList()
            botSrcNode.discardDisplayList()
            botLightNode.discardDisplayList()
            botMedNode.discardDisplayList()
            botHeavyNode.discardDisplayList()
            lightMaskShader = null
            medMaskShader = null
            heavyMaskShader = null
            botLightMaskShader = null
            botMedMaskShader = null
            botHeavyMaskShader = null
            cachedScaledZoneH = -1f
            botCachedSh = -1f
            botCachedScaledZoneH = -1f
        }
    }

    private fun recordHardwareBottomSource(
        rec: Canvas,
        w: Int,
        h: Int,
        capScreenH: Int,
        scale: Float,
    ) {
        val bandTop = h - capScreenH
        rec.scale(scale, scale)
        if (useHostGlassBackdrop) {
            val hostGlass = findAncestorGlassView()
            if (hostGlass != null && resolveOffsetToAncestor(hostGlass, hostGlassOffsetTemp)) {
                val ox = hostGlassOffsetTemp[0].toFloat()
                val oy = hostGlassOffsetTemp[1].toFloat()
                hostGlass.drawGlassBackdropRegion(
                    canvas = rec,
                    dstW = w,
                    dstH = capScreenH,
                    localLeft = ox,
                    localTop = oy + bandTop,
                    localRight = ox + w,
                    localBottom = oy + h,
                )
            } else {
                rec.drawColor(ColorUtils.setAlphaComponent(BvTheme.color(solidBackdropColorRole, dark = true), 255))
            }
        } else if (useSolidThemeBackdrop || !BvBackgroundManager.hasWallpaper()) {
            rec.drawColor(BvTheme.color(solidBackdropColorRole))
        } else {
            resolveSourceOffset(w, h, srcOffsetTemp)
            BvBackgroundManager.drawBackdropSlice(
                context = context,
                canvas = rec,
                dstW = w,
                dstH = capScreenH,
                rootW = srcOffsetTemp[2],
                rootH = srcOffsetTemp[3],
                offsetX = srcOffsetTemp[0],
                offsetY = srcOffsetTemp[1] + bandTop,
                scaleX = 1f,
                scaleY = 1f,
            )
        }
        rec.translate(0f, -bandTop.toFloat())
        isCapturingStrip = true
        try {
            val rv = attachedRecycler
            if (rv != null) {
                val rvX = rv.left.toFloat()
                val rvY = rv.top.toFloat()
                val count = rv.childCount
                for (i in 0 until count) {
                    val child = rv.getChildAt(i) ?: continue
                    if (child.visibility != View.VISIBLE || child.alpha <= 0.01f) continue
                    val childTop = rvY + child.top + child.translationY
                    val childBottom = childTop + child.height * child.scaleY
                    if (childBottom <= bandTop || childTop >= h) continue

                    val childLeft = rvX + child.left + child.translationX
                    val childSave = rec.save()
                    rec.translate(childLeft, childTop)
                    if (child.scaleX != 1f || child.scaleY != 1f) {
                        rec.scale(child.scaleX, child.scaleY, child.pivotX, child.pivotY)
                    }
                    child.draw(rec)
                    rec.restoreToCount(childSave)
                }
            } else {
                val sv: ViewGroup? = attachedScrollView ?: attachedNestedScrollView
                val content = sv?.getChildAt(0)
                if (sv != null && content != null && content.visibility == View.VISIBLE) {
                    val childSave = rec.save()
                    rec.translate(
                        (sv.left + content.left - sv.scrollX).toFloat(),
                        (sv.top + content.top - sv.scrollY).toFloat(),
                    )
                    content.draw(rec)
                    rec.restoreToCount(childSave)
                }
            }
        } finally {
            isCapturingStrip = false
        }
    }

    private fun ensureBottomStripBuffers(w: Int, zoneH: Int): Boolean {
        val texelY = BvTheme.dpF(1.0f).roundToInt().coerceIn(2, 4)
        val bw = ((w / texelY.toFloat()).roundToInt().coerceIn(192, 640)) and 1.inv()
        val zoneBh = (((zoneH + texelY - 1) / texelY) + 2).coerceIn(24, 128)
        val padRows = (BvTheme.dpF(4f) / texelY.toFloat()).roundToInt().coerceAtLeast(4)
        val capBh = ((zoneBh + padRows + 1) and 1.inv()).coerceIn(zoneBh + 4, 144)

        if (botBufW == bw &&
            botBufCapH == capBh &&
            botBufZoneH == zoneBh &&
            botBufTexelY == texelY &&
            botBgStripBmp?.isRecycled == false &&
            botCapBmp?.isRecycled == false &&
            botProgBlurBmpA?.isRecycled == false &&
            botProgBlurBmpB?.isRecycled == false
        ) {
            return true
        }

        releaseBottomStripOnlyBuffers()
        return try {
            botBgStripBmp = Bitmap.createBitmap(bw, capBh, Bitmap.Config.ARGB_8888).also { botBgStripCanvas = Canvas(it) }
            botCapBmp = Bitmap.createBitmap(bw, capBh, Bitmap.Config.ARGB_8888).also { botCapCanvas = Canvas(it) }
            botProgBlurBmpA = Bitmap.createBitmap(bw, zoneBh, Bitmap.Config.ARGB_8888)
            botProgBlurBmpB = Bitmap.createBitmap(bw, zoneBh, Bitmap.Config.ARGB_8888)
            botBufW = bw
            botBufCapH = capBh
            botBufZoneH = zoneBh
            botBufTexelY = texelY
            botLastCapturedBaseScrollY = Int.MIN_VALUE
            botBgStripValid = false
            botStripDirty = true
            botUseProgA = true
            botActiveProgBmp = null
            true
        } catch (_: Throwable) {
            releaseBottomStripOnlyBuffers()
            false
        }
    }

    private fun ensureStaticBottomBackgroundStrip(w: Int, h: Int, capScreenH: Int) {
        val bgCanvas = botBgStripCanvas ?: return
        val dark = BvTheme.isDark
        val solidRole = solidBackdropColorRole
        if (useHostGlassBackdrop) {
            val hostGlass = findAncestorGlassView()
            val glassGen = hostGlass?.displayFrameGen ?: -1
            val resolvedOffsets = hostGlass != null && resolveOffsetToAncestor(hostGlass, hostGlassOffsetTemp)
            val ox = if (resolvedOffsets) hostGlassOffsetTemp[0] else 0
            val oy = if (resolvedOffsets) hostGlassOffsetTemp[1] else 0
            val nowMs = SystemClock.uptimeMillis()
            if (botBgStripValid &&
                botBgCachedHostGlass &&
                botBgCachedW == w &&
                botBgCachedH == h &&
                botBgCachedCapH == capScreenH &&
                botBgCachedOffsetX == ox &&
                botBgCachedOffsetY == oy &&
                botBgCachedDark == dark &&
                botBgCachedSolidRole == solidRole &&
                (glassGen == botBgCachedHostGlassGen || (!isActivelyScrolling && nowMs - botLastHostGlassSyncMs < 180L))
            ) {
                return
            }
            if (hostGlass != null && resolvedOffsets) {
                val save = bgCanvas.save()
                bgCanvas.translate(0f, botBufCapH.toFloat())
                bgCanvas.scale(1f, -1f)
                hostGlass.drawGlassBackdropRegion(
                    canvas = bgCanvas,
                    dstW = botBufW,
                    dstH = botBufCapH,
                    localLeft = ox.toFloat(),
                    localTop = (oy + (h - capScreenH)).toFloat(),
                    localRight = (ox + w).toFloat(),
                    localBottom = (oy + h).toFloat(),
                )
                bgCanvas.restoreToCount(save)
            } else {
                bgCanvas.drawColor(ColorUtils.setAlphaComponent(BvTheme.color(solidRole, dark = true), 255))
            }
            botBgStripValid = true
            botBgCachedHostGlass = true
            botBgCachedHostGlassGen = glassGen
            botLastHostGlassSyncMs = nowMs
            botBgCachedW = w
            botBgCachedH = h
            botBgCachedCapH = capScreenH
            botBgCachedRootW = hostGlass?.width ?: w
            botBgCachedRootH = hostGlass?.height ?: h
            botBgCachedOffsetX = ox
            botBgCachedOffsetY = oy
            botBgCachedDark = dark
            botBgCachedMode = -1
            botBgCachedDimBits = 0
            botBgCachedBlur = false
            botBgCachedSolidOnly = false
            botBgCachedSolidRole = solidRole
            botBgCachedBaseBmp = null
            botStripDirty = true
            return
        }

        resolveSourceOffset(w, h, srcOffsetTemp)
        val ox = srcOffsetTemp[0]
        val oy = srcOffsetTemp[1]
        val rootW = srcOffsetTemp[2]
        val rootH = srcOffsetTemp[3]
        val mode = BvBackgroundManager.mode
        val dimBits = BvBackgroundManager.dimLevel.toBits()
        val effBlur = BvBackgroundManager.isEffectiveBlur()
        val solidOnly = useSolidThemeBackdrop || !BvBackgroundManager.hasWallpaper()
        val baseBmp = BvBackgroundManager.getCachedBaseBitmap(context)

        if (botBgStripValid &&
            !botBgCachedHostGlass &&
            botBgCachedW == w &&
            botBgCachedH == h &&
            botBgCachedCapH == capScreenH &&
            botBgCachedRootW == rootW &&
            botBgCachedRootH == rootH &&
            botBgCachedOffsetX == ox &&
            botBgCachedOffsetY == oy &&
            botBgCachedDark == dark &&
            botBgCachedMode == mode &&
            botBgCachedDimBits == dimBits &&
            botBgCachedBlur == effBlur &&
            botBgCachedSolidOnly == solidOnly &&
            botBgCachedSolidRole == solidRole &&
            botBgCachedBaseBmp === baseBmp
        ) {
            return
        }

        if (solidOnly) {
            bgCanvas.drawColor(BvTheme.color(solidRole, dark = dark))
        } else {
            val save = bgCanvas.save()
            bgCanvas.translate(0f, botBufCapH.toFloat())
            bgCanvas.scale(1f, -1f)
            BvBackgroundManager.drawBackdropSlice(
                context = context,
                canvas = bgCanvas,
                dstW = botBufW,
                dstH = botBufCapH,
                rootW = rootW,
                rootH = rootH,
                offsetX = ox,
                offsetY = oy + (h - capScreenH),
                scaleX = botBufW.toFloat() / w.toFloat(),
                scaleY = botBufCapH.toFloat() / capScreenH.toFloat(),
            )
            bgCanvas.restoreToCount(save)
        }

        botBgStripValid = true
        botBgCachedHostGlass = false
        botBgCachedHostGlassGen = -1
        botBgCachedW = w
        botBgCachedH = h
        botBgCachedCapH = capScreenH
        botBgCachedRootW = rootW
        botBgCachedRootH = rootH
        botBgCachedOffsetX = ox
        botBgCachedOffsetY = oy
        botBgCachedDark = dark
        botBgCachedMode = mode
        botBgCachedDimBits = dimBits
        botBgCachedBlur = effBlur
        botBgCachedSolidOnly = solidOnly
        botBgCachedSolidRole = solidRole
        botBgCachedBaseBmp = baseBmp
        botStripDirty = true
    }

    private fun captureBottomBand(w: Int, h: Int, capScreenH: Int, remUp: Int): Boolean {
        val bgBmp = botBgStripBmp ?: return false
        val cCanvas = botCapCanvas ?: return false
        val bandTop = h - capScreenH

        cCanvas.drawBitmap(bgBmp, 0f, 0f, copySrcPaint)
        val save = cCanvas.save()
        cCanvas.drawFilter = captureDrawFilter
        cCanvas.scale(botBufW.toFloat() / w.toFloat(), -1f / botBufTexelY.toFloat())
        cCanvas.translate(0f, -h.toFloat())
        cCanvas.clipRect(0, bandTop, w, h)
        isCapturingStrip = true
        try {
            val rv = attachedRecycler
            if (rv != null) {
                val rvX = rv.left.toFloat()
                val rvY = rv.top.toFloat()
                val count = rv.childCount
                for (i in 0 until count) {
                    val child = rv.getChildAt(i) ?: continue
                    if (child.visibility != View.VISIBLE || child.alpha <= 0.01f) continue
                    val childTop = rvY + child.top + child.translationY - remUp
                    val childBottom = childTop + child.height * child.scaleY
                    if (childBottom <= bandTop || childTop >= h) continue

                    val childLeft = rvX + child.left + child.translationX
                    val childSave = cCanvas.save()
                    cCanvas.translate(childLeft, childTop)
                    if (child is VideoCardView &&
                        !child.isNotInterestedOverlayVisible &&
                        child.scaleX == 1f &&
                        child.scaleY == 1f &&
                        child.alpha >= 0.99f
                    ) {
                        child.drawIntoBlurStrip(cCanvas, bandTop - childTop, h.toFloat() - childTop, ::sampleCoverMip)
                    } else {
                        if (child.scaleX != 1f || child.scaleY != 1f) {
                            cCanvas.scale(child.scaleX, child.scaleY, child.pivotX, child.pivotY)
                        }
                        child.draw(cCanvas)
                    }
                    cCanvas.restoreToCount(childSave)
                }
            } else {
                val sv: ViewGroup? = attachedScrollView ?: attachedNestedScrollView
                val content = sv?.getChildAt(0)
                if (sv != null && content != null && content.visibility == View.VISIBLE) {
                    val childSave = cCanvas.save()
                    cCanvas.translate(
                        (sv.left + content.left - sv.scrollX).toFloat(),
                        (sv.top + content.top - sv.scrollY - remUp).toFloat(),
                    )
                    content.draw(cCanvas)
                    cCanvas.restoreToCount(childSave)
                }
            }
        } finally {
            cCanvas.drawFilter = null
            isCapturingStrip = false
            cCanvas.restoreToCount(save)
        }
        return true
    }

    private fun updateBottomProgressiveStrip(
        w: Int,
        h: Int,
        capScreenH: Int,
        remUp: Int,
    ) {
        val cBmp = botCapBmp ?: return
        val dst = (if (botUseProgA) botProgBlurBmpA else botProgBlurBmpB) ?: return
        if (!captureBottomBand(w, h, capScreenH, remUp)) return

        if (BiliCore.progressiveTopBlur(cBmp, dst, PROGRESSIVE_BLUR_STRENGTH)) {
            botUseProgA = !botUseProgA
            botActiveProgBmp = dst
            botLastCapturedBaseScrollY = scrolledAccumY + remUp
            botStripDirty = false
        }
    }

    override fun dispatchDraw(canvas: Canvas) {
        super.dispatchDraw(canvas)

        if (isCapturingStrip ||
            BvGlassBackdropCoordinator.isCapturing ||
            (attachedRecycler == null && attachedScrollView == null && attachedNestedScrollView == null && attachedCustomHost == null) ||
            width <= 0 ||
            height <= 0 ||
            BvPlaybackSettings.powerSaverMode ||
            BvTheme.isLowRamDevice ||
            BvTheme.reduceTransparency
        ) {
            return
        }

        if (enableTopBlur && externalVisibilityAlpha > 0.005f) {
            val strength = computeActivationStrength()
            val effectiveAlpha = strength * externalVisibilityAlpha
            if (effectiveAlpha > 0.005f) {
                drawTopProgressiveBlur(canvas, effectiveAlpha)
            }
        }

        if (enableBottomBlur && bottomExternalVisibilityAlpha > 0.005f && height >= BvTheme.dp(140)) {
            val botStrength = computeBottomActivationStrength()
            val botEffectiveAlpha = botStrength * bottomExternalVisibilityAlpha
            if (botEffectiveAlpha > 0.005f) {
                drawBottomProgressiveBlur(canvas, botEffectiveAlpha)
            }
        }
    }

    private fun drawTopProgressiveBlur(canvas: Canvas, effectiveAlpha: Float) {
        val zoneH = computeZoneHeightPx()
        val drawAlpha = (effectiveAlpha * 255f).roundToInt().coerceIn(0, 255)
        if (canvas.isHardwareAccelerated) {
            if (Build.VERSION.SDK_INT >= 33) {
                val renderer = agslRenderer ?: AgslProgressiveRenderer().also { agslRenderer = it }
                if (renderer.draw(canvas, width, zoneH, effectiveAlpha)) {
                    drawDarkAntiWhiteVignette(canvas, zoneH, drawAlpha)
                    return
                }
            }
            if (Build.VERSION.SDK_INT >= 31) {
                val renderer = bandRenderer ?: RenderEffectBandRenderer().also { bandRenderer = it }
                if (renderer.draw(canvas, width, zoneH, effectiveAlpha)) {
                    drawDarkAntiWhiteVignette(canvas, zoneH, drawAlpha)
                    return
                }
            }
        }

        if (!ensureStripBuffers(width, zoneH)) return

        val capScreenH = bufCapH * bufTexelY
        ensureStaticBackgroundStrip(width, capScreenH)
        val curShift = if (lastCapturedBaseScrollY == Int.MIN_VALUE) Int.MAX_VALUE else scrolledAccumY - lastCapturedBaseScrollY
        val needCapture = stripDirty ||
            activeProgBmp == null ||
            curShift < 0 ||
            curShift >= bufTexelY
        if (needCapture) {
            val remY = Math.floorMod(scrolledAccumY, bufTexelY)
            updateProgressiveStrip(width, capScreenH, remY)
        }

        val strip = activeProgBmp ?: return
        if (strip.isRecycled) return
        val drawShiftY = if (lastCapturedBaseScrollY == Int.MIN_VALUE) {
            Math.floorMod(scrolledAccumY, bufTexelY)
        } else {
            (scrolledAccumY - lastCapturedBaseScrollY).coerceIn(0, bufTexelY - 1)
        }
        filterDrawPaint.alpha = drawAlpha
        srcRectTemp.set(0, 0, bufW, bufZoneH)
        dstRectTemp.set(0f, -drawShiftY.toFloat(), width.toFloat(), (bufZoneH * bufTexelY - drawShiftY).toFloat())
        val drawSave = canvas.save()
        canvas.clipRect(0, 0, width, zoneH)
        canvas.drawBitmap(strip, srcRectTemp, dstRectTemp, filterDrawPaint)
        canvas.restoreToCount(drawSave)
        drawDarkAntiWhiteVignette(canvas, zoneH, drawAlpha)
    }

    private fun drawBottomProgressiveBlur(canvas: Canvas, effectiveAlpha: Float) {
        val zoneH = computeBottomZoneHeightPx()
        val drawAlpha = (effectiveAlpha * 255f).roundToInt().coerceIn(0, 255)
        if (canvas.isHardwareAccelerated) {
            if (Build.VERSION.SDK_INT >= 33) {
                val renderer = agslRenderer ?: AgslProgressiveRenderer().also { agslRenderer = it }
                if (renderer.drawBottom(canvas, width, height, zoneH, effectiveAlpha)) {
                    drawDarkAntiWhiteBottomVignette(canvas, zoneH, drawAlpha)
                    return
                }
            }
            if (Build.VERSION.SDK_INT >= 31) {
                val renderer = bandRenderer ?: RenderEffectBandRenderer().also { bandRenderer = it }
                if (renderer.drawBottom(canvas, width, height, zoneH, effectiveAlpha)) {
                    drawDarkAntiWhiteBottomVignette(canvas, zoneH, drawAlpha)
                    return
                }
            }
        }

        if (!ensureBottomStripBuffers(width, zoneH)) return

        val capScreenH = (botBufCapH * botBufTexelY).coerceAtMost(height)
        ensureStaticBottomBackgroundStrip(width, height, capScreenH)
        val curShiftDown = if (botLastCapturedBaseScrollY == Int.MIN_VALUE) Int.MAX_VALUE else botLastCapturedBaseScrollY - scrolledAccumY
        val needCapture = botStripDirty ||
            botActiveProgBmp == null ||
            curShiftDown < 0 ||
            curShiftDown >= botBufTexelY
        if (needCapture) {
            val remUp = Math.floorMod(-scrolledAccumY, botBufTexelY)
            updateBottomProgressiveStrip(width, height, capScreenH, remUp)
        }

        val strip = botActiveProgBmp ?: return
        if (strip.isRecycled) return
        val drawShiftDown = if (botLastCapturedBaseScrollY == Int.MIN_VALUE) {
            Math.floorMod(-scrolledAccumY, botBufTexelY)
        } else {
            (botLastCapturedBaseScrollY - scrolledAccumY).coerceIn(0, botBufTexelY - 1)
        }
        filterDrawPaint.alpha = drawAlpha
        srcRectTemp.set(0, 0, botBufW, botBufZoneH)
        dstRectTemp.set(0f, 0f, width.toFloat(), (botBufZoneH * botBufTexelY).toFloat())
        val drawSave = canvas.save()
        canvas.clipRect(0, height - zoneH, width, height)
        canvas.translate(0f, (height + drawShiftDown).toFloat())
        canvas.scale(1f, -1f)
        canvas.drawBitmap(strip, srcRectTemp, dstRectTemp, filterDrawPaint)
        canvas.restoreToCount(drawSave)
        drawDarkAntiWhiteBottomVignette(canvas, zoneH, drawAlpha)
    }

    private fun drawDarkAntiWhiteVignette(canvas: Canvas, zoneH: Int, drawAlpha: Int) {
        if (!BvTheme.isDark || zoneH <= 0 || width <= 0 || drawAlpha <= 0) return
        val role = solidBackdropColorRole
        if (darkVignettePaint.shader == null || darkVignetteCachedZoneH != zoneH || darkVignetteCachedRole != role) {
            val darkBg = BvTheme.color(role, dark = true)
            val colors = IntArray(DARK_VIGNETTE_ALPHAS.size) { i ->
                ColorUtils.setAlphaComponent(darkBg, DARK_VIGNETTE_ALPHAS[i])
            }
            darkVignettePaint.shader = LinearGradient(
                0f,
                0f,
                0f,
                zoneH.toFloat(),
                colors,
                DARK_VIGNETTE_STOPS,
                Shader.TileMode.CLAMP,
            )
            darkVignetteCachedZoneH = zoneH
            darkVignetteCachedRole = role
        }
        darkVignettePaint.alpha = drawAlpha
        canvas.drawRect(0f, 0f, width.toFloat(), zoneH.toFloat(), darkVignettePaint)
    }

    private fun drawDarkAntiWhiteBottomVignette(canvas: Canvas, zoneH: Int, drawAlpha: Int) {
        if ((!BvTheme.isDark && !useHostGlassBackdrop) || zoneH <= 0 || width <= 0 || height <= 0 || drawAlpha <= 0) return
        val role = solidBackdropColorRole
        if (botDarkVignettePaint.shader == null ||
            botDarkVignetteCachedZoneH != zoneH ||
            botDarkVignetteCachedH != height ||
            botDarkVignetteCachedRole != role
        ) {
            val darkBg = BvTheme.color(role, dark = true)
            val colors = IntArray(DARK_VIGNETTE_ALPHAS.size) { i ->
                ColorUtils.setAlphaComponent(darkBg, DARK_VIGNETTE_ALPHAS[i])
            }
            botDarkVignettePaint.shader = LinearGradient(
                0f,
                height.toFloat(),
                0f,
                (height - zoneH).toFloat(),
                colors,
                DARK_VIGNETTE_STOPS,
                Shader.TileMode.CLAMP,
            )
            botDarkVignetteCachedZoneH = zoneH
            botDarkVignetteCachedH = height
            botDarkVignetteCachedRole = role
        }
        botDarkVignettePaint.alpha = drawAlpha
        canvas.drawRect(0f, (height - zoneH).toFloat(), width.toFloat(), height.toFloat(), botDarkVignettePaint)
    }

    private fun releaseStripOnlyBuffers() {
        bgStripCanvas = null
        capCanvas = null
        activeProgBmp = null
        bgStripBmp?.recycle(); bgStripBmp = null
        capBmp?.recycle(); capBmp = null
        progBlurBmpA?.recycle(); progBlurBmpA = null
        progBlurBmpB?.recycle(); progBlurBmpB = null
        darkVignettePaint.shader = null
        darkVignetteCachedZoneH = 0
        darkVignetteCachedRole = null
        bufW = 0
        bufCapH = 0
        bufZoneH = 0
        bufTexelY = 0
        lastCapturedBaseScrollY = Int.MIN_VALUE
        bgStripValid = false
        bgCachedSolidRole = null
        bgCachedBaseBmp = null
        releaseBottomStripOnlyBuffers()
    }

    private fun releaseBottomStripOnlyBuffers() {
        botBgStripCanvas = null
        botCapCanvas = null
        botActiveProgBmp = null
        botBgStripBmp?.recycle(); botBgStripBmp = null
        botCapBmp?.recycle(); botCapBmp = null
        botProgBlurBmpA?.recycle(); botProgBlurBmpA = null
        botProgBlurBmpB?.recycle(); botProgBlurBmpB = null
        botDarkVignettePaint.shader = null
        botDarkVignetteCachedZoneH = 0
        botDarkVignetteCachedH = 0
        botDarkVignetteCachedRole = null
        botBufW = 0
        botBufCapH = 0
        botBufZoneH = 0
        botBufTexelY = 0
        botLastCapturedBaseScrollY = Int.MIN_VALUE
        botBgStripValid = false
        botBgCachedHostGlass = false
        botBgCachedHostGlassGen = -1
        botBgCachedSolidRole = null
        botBgCachedBaseBmp = null
    }

    private fun releaseBuffers() {
        releaseStripOnlyBuffers()
        if (Build.VERSION.SDK_INT >= 33) {
            agslRenderer?.release()
            agslRenderer = null
        }
        if (Build.VERSION.SDK_INT >= 31) {
            bandRenderer?.release()
            bandRenderer = null
        }
        mipSmallCanvas.setBitmap(null)
        mipMidCanvas = null
        mipMidBmp?.recycle(); mipMidBmp = null
        for (entry in mipCache) {
            if (!entry.mip.isRecycled) entry.mip.recycle()
        }
        mipCache.clear()
    }

    override fun onDetachedFromWindow() {
        pendingDescendantRefresh = false
        removeCallbacks(descendantRefreshRunnable)
        removeCallbacks(idleRefreshRunnable)
        removeCallbacks(scrollViewIdleRunnable)
        detachScrollViewObserver()
        attachedRecycler?.removeOnScrollListener(scrollListener)
        releaseBuffers()
        super.onDetachedFromWindow()
    }
}
