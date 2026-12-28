package com.dsh.bilinative

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.Looper
import android.os.MessageQueue
import android.os.SystemClock
import android.provider.MediaStore
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.ViewTreeObserver
import android.view.WindowManager
import android.view.animation.DecelerateInterpolator
import android.view.animation.PathInterpolator
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.TextView
import androidx.core.graphics.ColorUtils
import androidx.core.view.OneShotPreDrawListener
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsAnimationCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.recyclerview.widget.RecyclerView
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.AccountsSnapshot
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BvContentPreloader
import com.dsh.bilinative.core.DynamicItem
import com.dsh.bilinative.core.VideoCardItem
import com.dsh.bilinative.net.BvNetworkMonitor
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvGlassBackdropCoordinator
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.theme.BvThemeScheduler
import com.dsh.bilinative.ui.account.AccountManagerPage
import com.dsh.bilinative.ui.audio.AudioDetailPage
import com.dsh.bilinative.ui.comment.CommentDetailPanel
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.BvImeVisibilityBridge
import com.dsh.bilinative.ui.common.BvLinkRouter
import com.dsh.bilinative.ui.common.BvOverlayBackBridge
import com.dsh.bilinative.ui.common.NavigationHostView
import com.dsh.bilinative.ui.common.PopInterceptable
import com.dsh.bilinative.ui.detail.VideoDetailPage
import com.dsh.bilinative.ui.feed.HomeFeedPage
import com.dsh.bilinative.ui.personal.DockCustomizePage
import com.dsh.bilinative.ui.personal.DynamicDetailPanel
import com.dsh.bilinative.ui.personal.DynamicPage
import com.dsh.bilinative.ui.personal.FavoritesPage
import com.dsh.bilinative.ui.personal.HistoryPage
import com.dsh.bilinative.ui.personal.MePage
import com.dsh.bilinative.ui.personal.SettingsPage
import com.dsh.bilinative.ui.personal.WatchLaterPage
import com.dsh.bilinative.ui.player.BvPlaybackService
import com.dsh.bilinative.ui.player.BvPlaybackSettings
import com.dsh.bilinative.ui.player.HardwareCodecProbe
import com.dsh.bilinative.ui.search.SearchPage
import com.dsh.bilinative.ui.settings.BackgroundSettingsPage
import com.dsh.bilinative.ui.settings.DiagnosticsPage
import com.dsh.bilinative.ui.settings.StatusBarSettingsPage
import com.dsh.bilinative.ui.settings.ThemeSchedulePage
import com.dsh.bilinative.ui.shell.BvDockConfig
import com.dsh.bilinative.ui.shell.DockCustomConfig
import com.dsh.bilinative.ui.shell.DockView
import com.dsh.bilinative.ui.shell.DockView.DockAlign
import com.dsh.bilinative.ui.shell.DockView.DockEdge
import com.dsh.bilinative.ui.space.UserSpacePage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

class MainActivity :
    Activity(),
    BvTheme.ThemeListener,
    AccountSession.MainAccountListener,
    BvBackgroundManager.Listener,
    BvNetworkMonitor.Listener,
    BvDockConfig.Listener,
    DockView.DragHostDelegate {

    companion object {
        private const val REQ_PICK_WALLPAPER = 4097
        private val SPRING_CRITICALLY_DAMPED = PathInterpolator(0.22f, 1.0f, 0.36f, 1.0f)
    }

    /**
     * Dock overlay container that clips tucked edge-hidden Dock cleanly at screen bezel
     * while expanding the hit-test target 24dp inward + 8dp vertically in edge-hidden mode.
     */
    private inner class DockOverlayFrameLayout(context: Context) : FrameLayout(context) {
        private var forwardingHiddenTouch = false
        private val hitRect = Rect()

        init {
            clipChildren = true
            clipToPadding = false
        }

        override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
            val dock = this@MainActivity.dockView
            if (ev.actionMasked == MotionEvent.ACTION_DOWN) {
                forwardingHiddenTouch = false
                if (dock.visibility == View.VISIBLE && dock.isEdgeHidden && !dock.isScrubbing) {
                    val inwardPad = BvTheme.dp(28)
                    val edgePad = BvTheme.dp(8)
                    when (dock.resolvedEdge) {
                        DockEdge.RIGHT -> hitRect.set(dock.left - inwardPad, dock.top - edgePad, dock.right, dock.bottom + edgePad)
                        DockEdge.LEFT -> hitRect.set(dock.left, dock.top - edgePad, dock.right + inwardPad, dock.bottom + edgePad)
                        DockEdge.TOP -> hitRect.set(dock.left - edgePad, dock.top, dock.right + edgePad, dock.bottom + inwardPad)
                        DockEdge.BOTTOM -> hitRect.set(dock.left - edgePad, dock.top - inwardPad, dock.right + edgePad, dock.bottom)
                    }
                    if (hitRect.contains(ev.x.roundToInt(), ev.y.roundToInt())) {
                        forwardingHiddenTouch = true
                        val forwarded = MotionEvent.obtain(ev)
                        forwarded.offsetLocation(-dock.left.toFloat(), -dock.top.toFloat())
                        val handled = dock.dispatchTouchEvent(forwarded)
                        forwarded.recycle()
                        return handled
                    }
                }
            } else if (forwardingHiddenTouch) {
                val handled = if (dock.visibility == View.VISIBLE) {
                    val forwarded = MotionEvent.obtain(ev)
                    forwarded.offsetLocation(-dock.left.toFloat(), -dock.top.toFloat())
                    val res = dock.dispatchTouchEvent(forwarded)
                    forwarded.recycle()
                    res
                } else {
                    false
                }
                if (ev.actionMasked == MotionEvent.ACTION_UP || ev.actionMasked == MotionEvent.ACTION_CANCEL) {
                    forwardingHiddenTouch = false
                }
                return handled
            }
            return super.dispatchTouchEvent(ev)
        }
    }

    private inner class RootSectionFrameLayout(context: Context) : FrameLayout(context) {
        private val slop = ViewConfiguration.get(context).scaledTouchSlop
        private var tracking = false
        private var lockedOutMultiTouch = false
        private var swipeDir = 0 // 1 = right (back/home), -1 = left (forward section)
        private var downLocalX = 0f
        private var downLocalY = 0f
        private var downRawX = 0f
        private var downRawY = 0f
        private var dragStartRawX = 0f
        private var tracker: VelocityTracker? = null
        private val leftDockRect = Rect()
        private val rightDockRect = Rect()

        private fun addRawMovement(vt: VelocityTracker?, ev: MotionEvent) {
            if (vt == null) return
            val copy = MotionEvent.obtain(ev)
            copy.setLocation(ev.rawX, ev.rawY)
            vt.addMovement(copy)
            copy.recycle()
        }

        private fun isInsideLeftDockHitZone(x: Float, y: Float): Boolean {
            if (dockView.visibility != View.VISIBLE || dockView.resolvedEdge != DockEdge.LEFT) return false
            val pad = if (dockView.isEdgeHidden) BvTheme.dp(28) else BvTheme.dp(8)
            val vPad = BvTheme.dp(8)
            leftDockRect.set(
                dockView.left - vPad,
                dockView.top - vPad,
                dockView.right + pad,
                dockView.bottom + vPad,
            )
            return leftDockRect.contains(x.roundToInt(), y.roundToInt())
        }

        private fun isInsideRightDockHitZone(x: Float, y: Float): Boolean {
            if (dockView.visibility != View.VISIBLE || dockView.resolvedEdge != DockEdge.RIGHT) return false
            val pad = if (dockView.isEdgeHidden) BvTheme.dp(28) else BvTheme.dp(8)
            val vPad = BvTheme.dp(8)
            rightDockRect.set(
                dockView.left - pad,
                dockView.top - vPad,
                dockView.right + vPad,
                dockView.bottom + vPad,
            )
            return rightDockRect.contains(x.roundToInt(), y.roundToInt())
        }

        private fun prevBackwardSection(): String? {
            val order = BvDockConfig.current().orderedIds
            val idx = order.indexOf(activeSection)
            return if (idx > 0) order[idx - 1] else null
        }

        private fun nextForwardSection(): String? {
            val order = BvDockConfig.current().orderedIds
            val idx = order.indexOf(activeSection)
            return if (idx in 0 until order.lastIndex) order[idx + 1] else null
        }

        private fun canSwipeBackwardSection(x: Float, y: Float): Boolean {
            if (navHost.depth > 0 || draggingDock || quickScrubbingDock) return false
            if (BvOverlayBackBridge.dismissHandler != null) return false
            if (isInsideLeftDockHitZone(x, y)) return false
            if (activeSection == "search" && (searchPage?.canHandleEdgeSwipeBack() == true)) return false
            if (activeSection == "dynamic" &&
                (dynamicPage?.hasPushedDetail() == true || dynamicPage?.canSwipeBackToVideoTab() == true)
            ) {
                return false
            }
            if (prevBackwardSection() == null) {
                return activeSection == homeDesktopSection() && x <= BvTheme.dpF(28f)
            }
            return true
        }

        private fun canSwipeForwardSection(x: Float, y: Float): Boolean {
            if (navHost.depth > 0 || draggingDock || quickScrubbingDock) return false
            if (BvOverlayBackBridge.dismissHandler != null) return false
            if (isInsideRightDockHitZone(x, y)) return false
            if (nextForwardSection() == null) return false
            if (activeSection == "search" && (searchPage?.canHandleEdgeSwipeBack() == true)) return false
            if (activeSection == "dynamic" &&
                (dynamicPage?.hasPushedDetail() == true || dynamicPage?.canSwipeForwardToDynTab() == true)
            ) {
                return false
            }
            return true
        }

        override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downLocalX = ev.x
                    downLocalY = ev.y
                    downRawX = ev.rawX
                    downRawY = ev.rawY
                    dragStartRawX = ev.rawX
                    swipeDir = 0
                    tracking = false
                    lockedOutMultiTouch = false
                    tracker?.recycle()
                    tracker = if (canSwipeBackwardSection(ev.x, ev.y) || canSwipeForwardSection(ev.x, ev.y)) {
                        VelocityTracker.obtain().also { addRawMovement(it, ev) }
                    } else {
                        null
                    }
                }
                MotionEvent.ACTION_POINTER_DOWN -> {
                    lockedOutMultiTouch = true
                    tracking = false
                    tracker?.recycle()
                    tracker = null
                    return false
                }
                MotionEvent.ACTION_MOVE -> {
                    if (ev.pointerCount > 1) {
                        lockedOutMultiTouch = true
                        return false
                    }
                    if (lockedOutMultiTouch) return false
                    val vt = tracker ?: return false
                    addRawMovement(vt, ev)
                    val dx = ev.rawX - downRawX
                    val dy = ev.rawY - downRawY
                    if (abs(dy) > slop && abs(dy) >= abs(dx)) {
                        vt.recycle()
                        tracker = null
                        return false
                    }
                    if (dx > slop && canSwipeBackwardSection(downLocalX, downLocalY)) {
                        val edgeZone = downLocalX <= BvTheme.dpF(36f)
                        val minDx = if (edgeZone) slop else maxOf(slop * 2, BvTheme.dp(18))
                        val ratio = if (edgeZone) 1.15f else 1.55f
                        if (dx > minDx && dx > abs(dy) * ratio) {
                            swipeDir = 1
                            dragStartRawX = ev.rawX
                            tracking = true
                            parent?.requestDisallowInterceptTouchEvent(true)
                            return true
                        }
                    } else if (dx < -slop && canSwipeForwardSection(downLocalX, downLocalY)) {
                        val edgeZone = downLocalX >= width - BvTheme.dpF(36f)
                        val minDx = if (edgeZone) slop else maxOf(slop * 2, BvTheme.dp(18))
                        val ratio = if (edgeZone) 1.15f else 1.55f
                        if (-dx > minDx && -dx > abs(dy) * ratio) {
                            swipeDir = -1
                            dragStartRawX = ev.rawX
                            tracking = true
                            parent?.requestDisallowInterceptTouchEvent(true)
                            return true
                        }
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    tracker?.recycle()
                    tracker = null
                    swipeDir = 0
                    tracking = false
                    lockedOutMultiTouch = false
                }
            }
            return false
        }

        @SuppressLint("ClickableViewAccessibility")
        override fun onTouchEvent(event: MotionEvent): Boolean {
            if (!tracking) return super.onTouchEvent(event)
            addRawMovement(tracker, event)
            when (event.actionMasked) {
                MotionEvent.ACTION_MOVE -> {
                    val rawDx = event.rawX - dragStartRawX
                    translationX = if (swipeDir > 0) {
                        (rawDx.coerceAtLeast(0f) * 0.22f).coerceAtMost(BvTheme.dpF(42f))
                    } else {
                        (rawDx.coerceAtMost(0f) * 0.22f).coerceAtLeast(-BvTheme.dpF(42f))
                    }
                    BvGlassBackdropCoordinator.notifyTransitionFrame()
                    return true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    val vt = tracker
                    vt?.computeCurrentVelocity(1000)
                    val vx = vt?.xVelocity ?: 0f
                    vt?.recycle()
                    tracker = null
                    val dir = swipeDir
                    swipeDir = 0
                    tracking = false
                    val rawDx = event.rawX - dragStartRawX
                    animate().setUpdateListener(null).cancel()
                    if (BvTheme.reduceMotion) {
                        translationX = 0f
                        BvGlassBackdropCoordinator.invalidateAll()
                    } else {
                        animate()
                            .translationX(0f)
                            .setDuration(180L)
                            .setInterpolator(DecelerateInterpolator())
                            .setUpdateListener { BvGlassBackdropCoordinator.notifyTransitionFrame() }
                            .withEndAction { BvGlassBackdropCoordinator.invalidateAll() }
                            .start()
                    }
                    if (event.actionMasked == MotionEvent.ACTION_UP) {
                        if (dir > 0 && (rawDx > BvTheme.dpF(64f) || vx > 600f)) {
                            val prevSec = prevBackwardSection()
                            if (prevSec != null) {
                                dockView.setSelectedSection(prevSec)
                                selectSection(prevSec, animated = true)
                            } else {
                                onBackPressed()
                            }
                        } else if (dir < 0 && (-rawDx > BvTheme.dpF(64f) || vx < -600f)) {
                            nextForwardSection()?.let { nextSec ->
                                dockView.setSelectedSection(nextSec)
                                selectSection(nextSec, animated = true)
                            }
                        }
                    }
                    return true
                }
            }
            return true
        }
    }

    private lateinit var rootLayout: FrameLayout
    private lateinit var contentBackdropRoot: FrameLayout
    private lateinit var backgroundImage: ImageView
    private lateinit var sectionHost: RootSectionFrameLayout
    private lateinit var dockOverlayLayer: DockOverlayFrameLayout
    private lateinit var offlineBanner: TextView
    private lateinit var dockView: DockView
    private lateinit var navHost: NavigationHostView

    private var dockSnapPreview: TextView? = null
    private var dockSnapPreviewAnim: ValueAnimator? = null
    private var dockLayoutAnimator: ValueAnimator? = null
    private var dockMorphAnimator: ValueAnimator? = null

    private var draggingDock = false
    private var quickScrubbingDock = false
    private var pendingSnapEdge = DockEdge.LEFT
    private var pendingSnapAlign = DockAlign.CENTER
    private var dragOriginEdge = DockEdge.LEFT
    private var dragOriginAlign = DockAlign.CENTER
    private var dragInSnapZone = true
    private var lastMorphMs = 0L
    private var dockDragStartX = 0f
    private var dockDragStartY = 0f
    private var dockDragAnchorCenterX = 0f
    private var dockDragAnchorCenterY = 0f
    private var dockDragFingerOffsetX = 0f
    private var dockDragFingerOffsetY = 0f
    private var dockDragLiveCenterX = 0f
    private var dockDragLiveCenterY = 0f
    private var lastSnapQueryX = Float.NaN
    private var lastSnapQueryY = Float.NaN
    private var cachedDragVertSize: Pair<Int, Int>? = null
    private var cachedDragHorizSize: Pair<Int, Int>? = null
    private val cachedDragSlotRects = HashMap<Int, Rect>()
    private var dockSnapPreviewBg: GradientDrawable? = null
    private val rootWindowLoc = IntArray(2)

    private val sharedCardPool = RecyclerView.RecycledViewPool().apply {
        setMaxRecycledViews(0, 24)
        setMaxRecycledViews(101, 2)
        setMaxRecycledViews(102, 2)
    }
    private val cardStyleListener = BvPlaybackSettings.CardStyleListener {
        sharedCardPool.clear()
        applyTheme()
    }
    private val statusBarListener = BvPlaybackSettings.StatusBarListener {
        applyStatusBarPolicy()
    }
    private val tabletModeListener = BvPlaybackSettings.TabletModeListener {
        applyResponsiveMetrics(animated = false)
    }
    private val sectionViews = HashMap<String, View>()

    private var homePage: HomeFeedPage? = null
    private var popularPage: HomeFeedPage? = null
    private var dynamicPage: DynamicPage? = null
    private var searchPage: SearchPage? = null
    private var mePage: MePage? = null
    private var cachedCodecSummary: String? = null

    private var activeSection = "home"
    private var lastBackExitPromptMs = 0L
    private var hasShownInitialSection = false
    private var pageTransitionToken = 0
    private var topInsetPx = 0
    private var rawTopSystemInsetPx = 0
    private var rawCutoutTopPx = 0
    private var videoDetailTopInsetPx = 0
    private var bottomInsetPx = 0
    private var leftInsetPx = 0
    private var rightInsetPx = 0
    private var insetsImeBottomPx = 0
    private var currentImeBottomPx = 0
    private var currentNotifiedImePx = 0
    private var imeAnimRunning = false
    private var suppressRootImePaddingUntilClosed = false
    private var imeFallbackAnimator: ValueAnimator? = null
    private var pendingImeFallbackCheck: Runnable? = null
    private var imeGlobalLayoutListener: ViewTreeObserver.OnGlobalLayoutListener? = null
    private var hasAppliedSectionMetrics = false
    private var lastAppliedWidthDp = -1
    private var lastAppliedTopReserve = -1
    private var lastAppliedBottomReserve = -1
    private var lastAppliedTopDockOcclusionPx = 0
    private var lastAppliedBottomDockOcclusionPx = 0
    private val dockAnimLayoutParams = FrameLayout.LayoutParams(0, 0).apply {
        gravity = Gravity.TOP or Gravity.START
    }
    private var openingVideo = false
    private var openingDynamic = false
    private var dockBackdropDirtyWhileCovered = false
    private var wasOffline = false
    private var lastBackgroundedAtMs = 0L

    private val mainScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private fun launchWallpaperPicker() {
        val candidates = ArrayList<Intent>(3)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            candidates.add(
                Intent(MediaStore.ACTION_PICK_IMAGES).apply {
                    type = "image/*"
                },
            )
        }
        candidates.add(
            Intent(Intent.ACTION_PICK, MediaStore.Images.Media.EXTERNAL_CONTENT_URI).apply {
                type = "image/*"
            },
        )
        candidates.add(
            Intent(Intent.ACTION_GET_CONTENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "image/*"
            },
        )
        for (intent in candidates) {
            try {
                if (intent.resolveActivity(packageManager) != null) {
                    @Suppress("DEPRECATION")
                    startActivityForResult(intent, REQ_PICK_WALLPAPER)
                    return
                }
            } catch (_: Throwable) {
            }
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(candidates.last(), REQ_PICK_WALLPAPER)
        } catch (_: Throwable) {
            BvComponents.showToast(rootLayout, "无法打开系统相册", isError = true)
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_PICK_WALLPAPER && resultCode == RESULT_OK) {
            val uri = data?.data ?: return
            BvBackgroundManager.importCustomImage(this, uri) { ok ->
                BvComponents.showToast(
                    rootLayout,
                    if (ok) "自定义浏览背景已应用" else "图片导入失败，请换一张尝试",
                    isError = !ok,
                )
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
        requestMaxRefreshRateMode()

        rootLayout = FrameLayout(this)
        BvPlaybackSettings.detectAndRecordFoldableDevice(this)
        applyStatusBarPolicy()

        // Separate contentBackdropRoot BELOW dockOverlayLayer so Dock frosted glass
        // snapshots backdropSource without recursion and custom wallpaper persists behind pushed pages.
        contentBackdropRoot = FrameLayout(this)
        rootLayout.addView(contentBackdropRoot, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))

        backgroundImage = ImageView(this).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            visibility = View.GONE
        }
        contentBackdropRoot.addView(backgroundImage, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))

        sectionHost = RootSectionFrameLayout(this)
        contentBackdropRoot.addView(sectionHost, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))

        BvDockConfig.init(this)
        val initialVisible = BvDockConfig.visibleNavIds()
        if (activeSection !in initialVisible) {
            activeSection = initialVisible.firstOrNull() ?: "me"
        }
        getOrCreateSection(activeSection)

        BvGlassBackdropCoordinator.setBackdropSource(contentBackdropRoot)

        dockOverlayLayer = DockOverlayFrameLayout(this)
        rootLayout.addView(dockOverlayLayer, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))

        dockView = DockView(
            context = this,
            onSelectSection = { selectSection(it, animated = true) },
            onReselectSection = { reselectSection(it) },
            onToggleTheme = { BvTheme.toggleDark() },
            onDockGeometryChanged = {
                if (draggingDock) onDockDragEnded(cancelled = true)
                applyResponsiveMetrics(animated = true, durationMs = 260L)
            },
        ).apply {
            dragDelegate = this@MainActivity
            setSelectedSection(activeSection)
        }
        dockOverlayLayer.addView(dockView)

        navHost = NavigationHostView(this).apply {
            rootUnderlayView = sectionHost
            onWillRevealRootUnderlay = { refreshDockBackdropBeforeRootReveal() }
            onRootTransition = { visibleFraction, underlayTx ->
                dockOverlayLayer.animate().cancel()
                val clamped = visibleFraction.coerceIn(0f, 1f)
                if (clamped < 0.999f || navHost.isTransitioning) {
                    dockView.setTransitionLockedFreeze(true)
                } else {
                    dockView.setTransitionLockedFreeze(false)
                }
                if (clamped <= 0.005f) {
                    dockOverlayLayer.visibility = View.GONE
                    dockOverlayLayer.alpha = 0f
                    dockOverlayLayer.translationX = 0f
                } else {
                    dockOverlayLayer.visibility = View.VISIBLE
                    dockOverlayLayer.alpha = clamped
                    dockOverlayLayer.translationX = underlayTx
                }
            }
            onRootPopProgress = { progress ->
                if (!navHost.isTransitioning) {
                    dockView.setTransitionLockedFreeze(progress < 0.999f)
                    dockOverlayLayer.animate().cancel()
                    dockOverlayLayer.visibility = View.VISIBLE
                    dockOverlayLayer.alpha = progress.coerceIn(0f, 1f)
                }
            }
            onDepthChanged = { depth ->
                dockOverlayLayer.animate().cancel()
                if (depth > 0) {
                    dockView.setTransitionLockedFreeze(true)
                    if (!navHost.isTransitioning) {
                        dockOverlayLayer.visibility = View.GONE
                        dockOverlayLayer.alpha = 0f
                        dockOverlayLayer.translationX = 0f
                    }
                } else {
                    sectionHost.animate().cancel()
                    sectionHost.visibility = View.VISIBLE
                    sectionHost.alpha = 1f
                    sectionHost.translationX = 0f
                    dockOverlayLayer.visibility = View.VISIBLE
                    dockOverlayLayer.alpha = 1f
                    dockOverlayLayer.translationX = 0f
                    dockView.setTransitionLockedFreeze(false)
                    if (dockBackdropDirtyWhileCovered || dockView.needsBackdropRefresh()) {
                        dockBackdropDirtyWhileCovered = false
                        dockView.resetCaptureThrottle()
                        dockView.invalidate()
                        BvGlassBackdropCoordinator.invalidateAll()
                    }
                }
                updateSystemGestureExclusion()
                applyStatusBarPolicy()
            }
        }
        rootLayout.addView(navHost, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))

        offlineBanner = TextView(this).apply {
            text = "当前网络不可用，请检查网络连接"
            gravity = Gravity.CENTER
            visibility = if (BvNetworkMonitor.isOnline) View.GONE else View.VISIBLE
            setPadding(BvTheme.dp(14), BvTheme.dp(6), BvTheme.dp(14), BvTheme.dp(6))
        }
        rootLayout.addView(
            offlineBanner,
            FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply {
                topMargin = BvTheme.dp(36)
            },
        )

        setContentView(rootLayout)

        ViewCompat.setWindowInsetsAnimationCallback(
            rootLayout,
            object : WindowInsetsAnimationCompat.Callback(DISPATCH_MODE_CONTINUE_ON_SUBTREE) {
                override fun onPrepare(animation: WindowInsetsAnimationCompat) {
                    if ((animation.typeMask and WindowInsetsCompat.Type.ime()) != 0) {
                        imeAnimRunning = true
                        pendingImeFallbackCheck?.let { rootLayout.removeCallbacks(it) }
                        pendingImeFallbackCheck = null
                        imeFallbackAnimator?.cancel()
                    }
                }

                override fun onProgress(
                    insets: WindowInsetsCompat,
                    runningAnimations: MutableList<WindowInsetsAnimationCompat>,
                ): WindowInsetsCompat {
                    val h = insets.getInsets(WindowInsetsCompat.Type.ime()).bottom
                    dispatchSmoothImeHeight(h)
                    return insets
                }

                override fun onEnd(animation: WindowInsetsAnimationCompat) {
                    if ((animation.typeMask and WindowInsetsCompat.Type.ime()) != 0) {
                        imeAnimRunning = false
                        val finalIme = maxOf(insetsImeBottomPx, measureVisibleImeBottomPx())
                        dispatchSmoothImeHeight(finalIme)
                        BvImeVisibilityBridge.notifyChanged(finalIme > BvTheme.dp(80))
                    }
                }
            },
        )
        ViewCompat.setOnApplyWindowInsetsListener(rootLayout) { _, insets ->
            val navBars = insets.getInsets(WindowInsetsCompat.Type.navigationBars())
            val statusBars = insets.getInsets(WindowInsetsCompat.Type.statusBars())
            val statusBarsIgnoringVis = insets.getInsetsIgnoringVisibility(WindowInsetsCompat.Type.statusBars())
            val cutout = insets.displayCutout
            val hasCutout = cutout != null && (cutout.safeInsetTop > 0 || cutout.boundingRects.isNotEmpty())
            val cutoutTop = cutout?.safeInsetTop ?: 0
            rawCutoutTopPx = cutoutTop
            rawTopSystemInsetPx = maxOf(statusBars.top, statusBarsIgnoringVis.top, cutoutTop)
            val autoPolicyChanged = BvPlaybackSettings.updateDetectedDisplayCutout(hasCutout)
            if (autoPolicyChanged) {
                applyStatusBarPolicy()
            }
            insetsImeBottomPx = insets.getInsets(WindowInsetsCompat.Type.ime()).bottom
            val showBrowseBar = BvPlaybackSettings.shouldShowStatusBar(inVideoDetail = false)
            val showVideoBar = BvPlaybackSettings.shouldShowStatusBar(inVideoDetail = true)
            topInsetPx = if (showBrowseBar) rawTopSystemInsetPx else 0
            videoDetailTopInsetPx = when {
                showVideoBar -> rawTopSystemInsetPx
                BvPlaybackSettings.effectiveStatusBarMode == BvPlaybackSettings.STATUS_BAR_BROWSE_ONLY -> rawCutoutTopPx
                else -> 0
            }
            bottomInsetPx = navBars.bottom
            leftInsetPx = navBars.left
            rightInsetPx = navBars.right
            applyImeBottomPadding(maxOf(insetsImeBottomPx, measureVisibleImeBottomPx()))
            applyResponsiveMetrics(animated = false)
            insets
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            imeGlobalLayoutListener = ViewTreeObserver.OnGlobalLayoutListener {
                val imeBottom = maxOf(insetsImeBottomPx, measureVisibleImeBottomPx())
                applyImeBottomPadding(imeBottom)
            }.also { rootLayout.viewTreeObserver.addOnGlobalLayoutListener(it) }
        }
        BvImeVisibilityBridge.onFocusedComposerChanged = { hasFocused ->
            if (hasFocused) {
                suppressRootImePaddingUntilClosed = true
            }
            dispatchSmoothImeHeight(currentNotifiedImePx)
        }

        BvTheme.addListener(this)
        AccountSession.addMainListener(this)
        BvBackgroundManager.addListener(this)
        BvPlaybackSettings.addCardStyleListener(cardStyleListener)
        BvPlaybackSettings.addStatusBarListener(statusBarListener)
        BvPlaybackSettings.addTabletModeListener(tabletModeListener)
        BvNetworkMonitor.addListener(this)
        BvDockConfig.addListener(this)
        applyTheme()
        applyResponsiveMetrics(animated = false)

        mainScope.launch {
            val caps = HardwareCodecProbe.probe()
            cachedCodecSummary = caps.summary
            mePage?.updateCodecSummary(caps.summary)
        }

        handleDeepLink(intent)
        selectSection(activeSection, animated = false)
        scheduleIdleSectionPrewarm()
        if (!BvTheme.reduceMotion && !dockView.isEdgeHidden) {
            dockView.alpha = 0f
            dockView.translationY = BvTheme.dpF(10f)
            OneShotPreDrawListener.add(dockView) {
                if (!dockView.isEdgeHidden) {
                    dockView.animate()
                        .alpha(1f)
                        .translationY(0f)
                        .setDuration(240L)
                        .setInterpolator(SPRING_CRITICALLY_DAMPED)
                        .start()
                } else {
                    dockView.alpha = 1f
                    dockView.translationY = 0f
                }
            }
        }
    }

    private enum class PrewarmAction { CREATE, LOAD }
    private data class PrewarmTask(val section: String, val action: PrewarmAction)

    private var prewarmIdleHandler: MessageQueue.IdleHandler? = null
    private var prewarmScheduled = false
    private val prewarmQueue = ArrayDeque<PrewarmTask>()
    private var prewarmWaitingForIdle = false
    private val prewarmStepRunnable = Runnable {
        if (!isFinishing && !isDestroyed) {
            pumpIdleSectionPrewarm()
        }
    }

    private fun cancelIdleSectionPrewarm() {
        rootLayout.removeCallbacks(prewarmStepRunnable)
        prewarmIdleHandler?.let { handler ->
            Looper.myQueue().removeIdleHandler(handler)
            prewarmIdleHandler = null
        }
        prewarmWaitingForIdle = false
    }

    private fun enqueueSectionPrewarmTasks() {
        if (prewarmQueue.isNotEmpty()) return
        for (sec in listOf("popular", "dynamic", "search", "me")) {
            if (sec == activeSection) continue
            if (sectionViews[sec] == null) {
                prewarmQueue.addLast(PrewarmTask(sec, PrewarmAction.CREATE))
            }
            if (sec == "popular" || sec == "search" || (sec == "dynamic" && AccountSession.isMainLoggedIn())) {
                prewarmQueue.addLast(PrewarmTask(sec, PrewarmAction.LOAD))
            }
        }
    }

    private fun pumpIdleSectionPrewarm() {
        if (isFinishing || isDestroyed || prewarmQueue.isEmpty() || prewarmIdleHandler != null) return
        val handler = MessageQueue.IdleHandler {
            prewarmIdleHandler = null
            if (isFinishing || isDestroyed || prewarmQueue.isEmpty()) {
                prewarmWaitingForIdle = false
                return@IdleHandler false
            }
            if (homePage?.isScrolling() == true || navHost.topView() != null) {
                prewarmWaitingForIdle = true
                return@IdleHandler false
            }
            val task = prewarmQueue.removeFirst()
            when (task.action) {
                PrewarmAction.CREATE -> {
                    if (sectionViews[task.section] == null) {
                        getOrCreateSection(task.section)
                    }
                }
                PrewarmAction.LOAD -> {
                    when (task.section) {
                        "popular" -> popularPage?.ensureLoaded()
                        "dynamic" -> if (AccountSession.isMainLoggedIn()) dynamicPage?.ensureLoaded()
                        "search" -> searchPage?.ensureLoaded()
                    }
                }
            }
            if (prewarmQueue.isNotEmpty()) {
                rootLayout.removeCallbacks(prewarmStepRunnable)
                rootLayout.postDelayed(prewarmStepRunnable, 120L)
            } else {
                prewarmWaitingForIdle = false
            }
            false
        }
        prewarmIdleHandler = handler
        Looper.myQueue().addIdleHandler(handler)
    }

    private fun triggerIdleSectionPrewarmNow() {
        if (prewarmScheduled || isFinishing || isDestroyed) return
        prewarmScheduled = true
        BvContentPreloader.startBackgroundPreload(applicationContext)
        rootLayout.removeCallbacks(prewarmStepRunnable)
        enqueueSectionPrewarmTasks()
        if (prewarmQueue.isNotEmpty()) {
            rootLayout.postDelayed(prewarmStepRunnable, 120L)
        }
    }

    private fun scheduleIdleSectionPrewarm() {
        if (prewarmScheduled) return
        enqueueSectionPrewarmTasks()
        if (prewarmQueue.isEmpty()) return
        // Fallback if network is slow/offline; normal path triggers after home first-screen binds.
        rootLayout.postDelayed({
            triggerIdleSectionPrewarmNow()
        }, 900L)
    }

    private fun getOrCreateSection(section: String): View? {
        sectionViews[section]?.let { return it }
        val view: View = when (section) {
            "home" -> HomeFeedPage(this, BiliCore.FEED_RECOMMEND, sharedCardPool) { openVideo(it) }.also {
                homePage = it
                it.onFirstContentReady = {
                    triggerIdleSectionPrewarmNow()
                }
                it.onScrollIdleCallback = {
                    if (prewarmWaitingForIdle && prewarmQueue.isNotEmpty()) {
                        prewarmWaitingForIdle = false
                        pumpIdleSectionPrewarm()
                    }
                }
            }
            "popular" -> HomeFeedPage(this, BiliCore.FEED_POPULAR, sharedCardPool) { openVideo(it) }.also {
                popularPage = it
            }
            "dynamic" -> DynamicPage(
                context = this,
                onOpenVideo = { openVideo(it) },
                onOpenUserSpace = { openUserSpace(it) },
                onOpenDynamicDetail = { item, scrollToComments -> openDynamicDetail(item, scrollToComments) },
                sharedPool = sharedCardPool,
                onSearchWord = { openSearchPushed(it) },
                onOpenUrl = { openRawLink(it) },
            ).also { dynamicPage = it }
            "search" -> SearchPage(
                context = this,
                sharedPool = sharedCardPool,
                onOpenVideo = { openVideo(it) },
                onOpenUserSpace = { mid, name, avatar -> openUserSpace(mid, name, avatar) },
            ).also { searchPage = it }
            "me" -> MePage(
                context = this,
                toastRoot = rootLayout,
                onOpenAccountManager = { openAccountManager() },
                onOpenHistory = { openHistory() },
                onOpenWatchLater = { openWatchLater() },
                onOpenFavorites = { openFavorites() },
                onOpenUserSpace = { openUserSpace(it) },
                onOpenThemeSchedule = { openThemeSchedule() },
                onOpenDiagnostics = { openDiagnostics() },
                onPickCustomWallpaper = { launchWallpaperPicker() },
                onOpenSettings = { openSettings() },
            ).also {
                mePage = it
                cachedCodecSummary?.let { summary -> it.updateCodecSummary(summary) }
            }
            else -> return null
        }
        view.visibility = View.GONE
        sectionViews[section] = view
        sectionHost.addView(view, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        if (hasAppliedSectionMetrics) {
            val widthDp = resources.configuration.screenWidthDp
            when (view) {
                is HomeFeedPage -> view.updateGridWidth(
                    widthDp,
                    lastAppliedBottomReserve,
                    lastAppliedTopReserve,
                    topDockOcclusionPx = lastAppliedTopDockOcclusionPx,
                    bottomDockOcclusionPx = lastAppliedBottomDockOcclusionPx,
                )
                is SearchPage -> view.updateGridWidth(
                    widthDp,
                    lastAppliedBottomReserve,
                    lastAppliedTopReserve,
                    topDockOcclusionPx = lastAppliedTopDockOcclusionPx,
                    bottomDockOcclusionPx = lastAppliedBottomDockOcclusionPx,
                )
                is DynamicPage -> view.updateInsets(
                    lastAppliedTopReserve,
                    lastAppliedBottomReserve,
                    topDockOcclusionPx = lastAppliedTopDockOcclusionPx,
                    bottomDockOcclusionPx = lastAppliedBottomDockOcclusionPx,
                )
                is MePage -> view.updateInsets(lastAppliedTopReserve, lastAppliedBottomReserve, 0, 0)
            }
        }
        return view
    }

    private fun homeDesktopSection(): String =
        if (BvDockConfig.isVisible("home")) "home" else (BvDockConfig.visibleNavIds().firstOrNull() ?: "me")

    @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
    override fun onBackPressed() {
        if (BvOverlayBackBridge.dismissHandler?.invoke() == true) return
        val top = navHost.topView()
        if (top != null) {
            if ((top as? PopInterceptable)?.onHostBackPressed() == true) return
            if (navHost.pop(animated = true)) return
        } else if (activeSection == "dynamic" && (dynamicPage?.onBackPressed() == true)) {
            return
        } else if (activeSection == "search" && (searchPage?.onHostBackPressed() == true)) {
            return
        }
        val homeSec = homeDesktopSection()
        if (activeSection != homeSec) {
            dockView.setSelectedSection(homeSec)
            selectSection(homeSec, animated = true)
            return
        }
        val now = SystemClock.uptimeMillis()
        if (now - lastBackExitPromptMs <= 2000L) {
            finish()
        } else {
            lastBackExitPromptMs = now
            BvComponents.showToast(rootLayout, "再滑一次退出应用", centered = true, showIcon = false)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleDeepLink(intent)
    }

    private fun handleDeepLink(intent: Intent?) {
        val data = intent?.data ?: return
        if (data.scheme != "bilinative") return
        when (data.host) {
            "section" -> {
                val sec = data.pathSegments.firstOrNull().orEmpty()
                if (sec in listOf("home", "popular", "dynamic", "search", "me")) {
                    dockView.setSelectedSection(sec)
                    selectSection(sec, animated = true)
                }
            }
            "video" -> {
                val bvid = data.pathSegments.firstOrNull().orEmpty()
                if (bvid.startsWith("BV")) {
                    openVideo(
                        VideoCardItem(
                            bvid = bvid, aid = 0L, cid = 0L,
                            title = "", coverUrl = "",
                            durationText = "", durationSeconds = 0L,
                            authorName = "", authorMid = 0L,
                            viewCount = 0L, danmakuCount = 0L, likeCount = 0L,
                            rcmdReason = "", rcmdReasonType = 0,
                            isFollowed = false, isPopular = false, rank = 0,
                        ),
                    )
                }
            }
        }
    }

    private fun selectSection(section: String, animated: Boolean = true) {
        val nextView = getOrCreateSection(section) ?: return
        val oldSection = activeSection
        val oldView = sectionViews[oldSection]

        activeSection = section
        BiliCore.stateSelectSection(section)

        val shouldAnimate = animated &&
            hasShownInitialSection &&
            oldView !== nextView &&
            !BvTheme.reduceMotion &&
            sectionHost.width > 0

        hasShownInitialSection = true

        if (!shouldAnimate || oldView == null) {
            pageTransitionToken++
            for ((id, v) in sectionViews) {
                v.animate().setUpdateListener(null).setListener(null).cancel()
                v.alpha = 1f
                v.scaleX = 1f
                v.scaleY = 1f
                v.translationX = 0f
                v.translationY = 0f
                v.visibility = if (id == section) View.VISIBLE else View.GONE
            }
            sectionHost.post { BvGlassBackdropCoordinator.invalidateAll() }
        } else {
            val token = ++pageTransitionToken
            val order = BvDockConfig.current().orderedIds
            val oldIdx = order.indexOf(oldSection).let { if (it < 0) 0 else it }
            val newIdx = order.indexOf(section).let { if (it < 0) 0 else it }
            val dir = if (newIdx >= oldIdx) 1f else -1f
            val horiz = dockView.effectiveResolvedHorizontal()

            for ((id, v) in sectionViews) {
                if (id != oldSection && id != section) {
                    v.animate().setUpdateListener(null).setListener(null).cancel()
                    v.visibility = View.GONE
                    v.alpha = 1f
                    v.scaleX = 1f
                    v.scaleY = 1f
                    v.translationX = 0f
                    v.translationY = 0f
                }
            }

            nextView.animate().setUpdateListener(null).setListener(null).cancel()
            nextView.visibility = View.VISIBLE
            nextView.alpha = 0f
            nextView.scaleX = 0.975f
            nextView.scaleY = 0.975f
            nextView.translationX = if (horiz) BvTheme.dpF(40f) * dir else 0f
            nextView.translationY = if (horiz) 0f else BvTheme.dpF(36f) * dir

            oldView.animate().setUpdateListener(null).setListener(null).cancel()
            val startSectionTransition = {
                if (token == pageTransitionToken && activeSection == section) {
                    nextView.animate()
                        .alpha(1f)
                        .scaleX(1f)
                        .scaleY(1f)
                        .translationX(0f)
                        .translationY(0f)
                        .setDuration(380L)
                        .setInterpolator(SPRING_CRITICALLY_DAMPED)
                        .setUpdateListener { BvGlassBackdropCoordinator.notifyTransitionFrame() }
                        .withEndAction {
                            if (token == pageTransitionToken) {
                                BvGlassBackdropCoordinator.invalidateAll()
                            }
                        }
                        .start()

                    oldView.animate()
                        .alpha(0f)
                        .scaleX(0.985f)
                        .scaleY(0.985f)
                        .translationX(if (horiz) -BvTheme.dpF(26f) * dir else 0f)
                        .translationY(if (horiz) 0f else -BvTheme.dpF(24f) * dir)
                        .setDuration(380L)
                        .setInterpolator(SPRING_CRITICALLY_DAMPED)
                        .withEndAction {
                            if (token == pageTransitionToken && activeSection != oldSection) {
                                oldView.visibility = View.GONE
                                oldView.alpha = 1f
                                oldView.scaleX = 1f
                                oldView.scaleY = 1f
                                oldView.translationX = 0f
                                oldView.translationY = 0f
                                BvGlassBackdropCoordinator.invalidateAll()
                            }
                        }
                        .start()
                }
            }
            if (nextView.width <= 0) {
                OneShotPreDrawListener.add(nextView) { startSectionTransition() }
            } else {
                startSectionTransition()
            }
        }

        when (section) {
            "home" -> homePage?.ensureLoaded()
            "popular" -> popularPage?.ensureLoaded()
            "dynamic" -> dynamicPage?.ensureLoaded()
            "search" -> searchPage?.onSectionActivated()
        }
        BvGlassBackdropCoordinator.invalidateAll()
    }

    private fun reselectSection(section: String) {
        when (section) {
            "home" -> homePage?.scrollToTopAndRefresh()
            "popular" -> popularPage?.scrollToTopAndRefresh()
            "dynamic" -> dynamicPage?.onAccountChanged()
            "search" -> searchPage?.refreshHotIfNeeded(force = true)
        }
    }

    private fun openSearchPushed(keyword: String) {
        val page = SearchPage(
            context = this,
            sharedPool = sharedCardPool,
            onOpenVideo = { openVideo(it) },
            inlineMode = true,
            initialKeyword = keyword,
            onCloseInline = { navHost.pop(animated = true) },
            onOpenUserSpace = { mid, name, avatar -> openUserSpace(mid, name, avatar) },
        )
        page.updateGridWidth(resources.configuration.screenWidthDp, bottomInsetPx, topInsetPx)
        navHost.push(page, animated = true)
    }

    private fun openRawLink(raw: String) {
        BvLinkRouter.openRawTarget(
            context = this,
            toastHost = rootLayout,
            rawTarget = raw,
            scope = mainScope,
            handler = object : BvLinkRouter.TargetHandler {
                override fun openVideo(card: VideoCardItem) = this@MainActivity.openVideo(card)
                override fun openUserSpace(mid: Long, name: String) = this@MainActivity.openUserSpace(mid, name)
                override fun openSearch(keyword: String) = openSearchPushed(keyword)
                override fun openDynamic(item: DynamicItem) = openDynamicDetail(item)
                override fun openAudio(sid: Long) = this@MainActivity.openAudio(sid)
            },
        )
    }

    private fun openVideo(card: VideoCardItem, preserveUnderlyingVideo: Boolean = false) {
        if (openingVideo) return
        openingVideo = true
        window?.let { win ->
            val attrs = win.attributes
            if (attrs.screenBrightness != android.view.WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE) {
                attrs.screenBrightness = android.view.WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                win.attributes = attrs
            }
        }
        if (preserveUnderlyingVideo) {
            (navHost.topView() as? VideoDetailPage)?.pauseForBackground()
        } else {
            navHost.removeAllMatching { it is VideoDetailPage }
        }
        val page = VideoDetailPage(
            context = this,
            initialCard = card,
            topInsetPx = videoDetailTopInsetPx,
            bottomInsetPx = bottomInsetPx,
            onBack = { navHost.pop(animated = true) },
            onOpenVideo = { next -> openVideo(next, preserveUnderlyingVideo = true) },
            onSearchWord = { kw -> openSearchPushed(kw) },
            onOpenUserSpace = { mid, name, avatar -> openUserSpace(mid, name, avatar) },
            sharedPool = sharedCardPool,
            onOpenDynamicDetail = { dyn -> openDynamicDetail(dyn) },
            onOpenAudio = { sid -> openAudio(sid) },
        )
        navHost.push(page, animated = true)
        rootLayout.postDelayed({ openingVideo = false }, 220L)
    }

    private fun openUserSpace(mid: Long, initialName: String = "", initialAvatar: String = "") {
        if (mid <= 0L) return
        val page = UserSpacePage(
            context = this,
            mid = mid,
            initialName = initialName,
            initialAvatar = initialAvatar,
            onBack = { navHost.pop(animated = true) },
            onOpenVideo = { card -> openVideo(card) },
            onOpenUserSpace = { nextMid -> openUserSpace(nextMid) },
            onOpenDynamicDetail = { dyn -> openDynamicDetail(dyn) },
        )
        page.applyInsets(topInsetPx, bottomInsetPx)
        navHost.push(page, animated = true)
    }

    private fun openAccountManager() {
        val page = AccountManagerPage(
            context = this,
            onBack = { navHost.pop(animated = true) },
            onOpenUserSpace = { mid -> openUserSpace(mid) },
        )
        page.applyInsets(topInsetPx, bottomInsetPx)
        navHost.push(page, animated = true)
    }

    private fun openHistory() {
        val page = HistoryPage(
            context = this,
            onBack = { navHost.pop(animated = true) },
            onOpenVideo = { card -> openVideo(card) },
        )
        page.applyInsets(topInsetPx, bottomInsetPx)
        navHost.push(page, animated = true)
    }

    private fun openWatchLater() {
        val page = WatchLaterPage(
            context = this,
            onBack = { navHost.pop(animated = true) },
            onOpenVideo = { card -> openVideo(card) },
        )
        page.applyInsets(topInsetPx, bottomInsetPx)
        navHost.push(page, animated = true)
    }

    private fun openFavorites() {
        val page = FavoritesPage(
            context = this,
            onBack = { navHost.pop(animated = true) },
            onOpenVideo = { card -> openVideo(card) },
        )
        page.applyInsets(topInsetPx, bottomInsetPx)
        navHost.push(page, animated = true)
    }

    private fun openDynamicDetail(item: DynamicItem, scrollToComments: Boolean = false) {
        if (openingDynamic) return
        openingDynamic = true
        val page = DynamicDetailPanel(
            context = this,
            initialItem = item,
            onBack = { navHost.pop(animated = true) },
            onOpenVideo = { card -> openVideo(card) },
            onOpenUserSpace = { mid -> openUserSpace(mid) },
            onSearchWord = { kw -> openSearchPushed(kw) },
            onOpenUrl = { openRawLink(it) },
            onPushReplyPanel = { replyPanel ->
                replyPanel.applyInsets(topInsetPx, bottomInsetPx)
                replyPanel.setUseWallpaperBackdrop(BvBackgroundManager.hasWallpaper())
                navHost.push(replyPanel, animated = true)
            },
            onPopReplyPanel = { navHost.pop(animated = true) },
            scrollToComments = scrollToComments,
        )
        page.applyInsets(topInsetPx, bottomInsetPx)
        navHost.push(page, animated = true)
        rootLayout.postDelayed({ openingDynamic = false }, 220L)
    }

    private fun openSettings() {
        val page = SettingsPage(
            context = this,
            onBack = { navHost.pop(animated = true) },
            onOpenAccountManager = { openAccountManager() },
            onOpenThemeSchedule = { openThemeSchedule() },
            onPickCustomWallpaper = { launchWallpaperPicker() },
            onOpenDiagnostics = { openDiagnostics() },
        )
        page.applyInsets(topInsetPx, bottomInsetPx)
        navHost.push(page, animated = true)
    }

    private fun openAudio(sid: Long) {
        if (sid <= 0L) return
        val page = AudioDetailPage(
            context = this,
            sid = sid,
            onBack = { navHost.pop(animated = true) },
        )
        page.applyInsets(topInsetPx, bottomInsetPx)
        navHost.push(page, animated = true)
    }

    private fun openThemeSchedule() {
        val page = ThemeSchedulePage(
            context = this,
            onBack = { navHost.pop(animated = true) },
        )
        page.applyInsets(topInsetPx, bottomInsetPx)
        navHost.push(page, animated = true)
    }

    private fun openDiagnostics() {
        val page = DiagnosticsPage(
            context = this,
            onBack = { navHost.pop(animated = true) },
        )
        page.applyInsets(topInsetPx, bottomInsetPx)
        navHost.push(page, animated = true)
    }

    override fun onStart() {
        super.onStart()
        BvPlaybackService.stop(this)
        if (lastBackgroundedAtMs > 0L) {
            val elapsedMs = SystemClock.elapsedRealtime() - lastBackgroundedAtMs
            lastBackgroundedAtMs = 0L
            if (activeSection == "home" && navHost.depth == 0) {
                homePage?.refreshIfStaleFromBackground(elapsedMs)
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 9102) {
            val granted = grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
            if (granted) {
                BvThemeScheduler.requestLocationRefresh()
                BvComponents.showToast(rootLayout, "已授予粗略位置，正在更新日出日落时间")
            } else {
                BvComponents.showToast(rootLayout, "未授予位置权限，将继续按时区估算")
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun requestMaxRefreshRateMode() {
        try {
            val disp = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                display ?: windowManager.defaultDisplay
            } else {
                windowManager.defaultDisplay
            } ?: return
            val curMode = disp.mode ?: return
            val best = disp.supportedModes
                .filter { it.physicalWidth == curMode.physicalWidth && it.physicalHeight == curMode.physicalHeight }
                .maxByOrNull { it.refreshRate }
                ?: return
            window.attributes = window.attributes.apply {
                preferredDisplayModeId = best.modeId
                preferredRefreshRate = best.refreshRate
            }
        } catch (_: Throwable) {
        }
    }

    fun syncSystemBarsForCurrentState() {
        applyStatusBarPolicy()
    }

    @Suppress("DEPRECATION")
    private fun applyStatusBarPolicy() {
        val topView = if (::navHost.isInitialized) navHost.topView() else null
        val topDetail = topView as? VideoDetailPage
        if (topDetail?.isInFullscreen() == true) {
            return
        }
        val inVideoDetail = topDetail != null
        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.statusBarColor = Color.TRANSPARENT
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        controller.isAppearanceLightStatusBars = !BvTheme.isDark
        controller.isAppearanceLightNavigationBars = !BvTheme.isDark
        val showStatus = BvPlaybackSettings.shouldShowStatusBar(inVideoDetail)
        if (showStatus) {
            window.clearFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN)
            controller.show(WindowInsetsCompat.Type.statusBars())
            window.decorView.systemUiVisibility = (
                View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                    or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                )
        } else {
            window.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN)
            controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            controller.hide(WindowInsetsCompat.Type.statusBars())
            window.decorView.systemUiVisibility = (
                View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                    or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                    or View.SYSTEM_UI_FLAG_FULLSCREEN
                    or View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
                )
        }
        val nextBrowseTop = if (BvPlaybackSettings.shouldShowStatusBar(inVideoDetail = false)) rawTopSystemInsetPx else 0
        val nextVideoTop = when {
            BvPlaybackSettings.shouldShowStatusBar(inVideoDetail = true) -> rawTopSystemInsetPx
            BvPlaybackSettings.effectiveStatusBarMode == BvPlaybackSettings.STATUS_BAR_BROWSE_ONLY -> rawCutoutTopPx
            else -> 0
        }
        if (::rootLayout.isInitialized) {
            val changed = topInsetPx != nextBrowseTop || videoDetailTopInsetPx != nextVideoTop
            topInsetPx = nextBrowseTop
            videoDetailTopInsetPx = nextVideoTop
            if (changed) {
                applyResponsiveMetrics(animated = false)
            }
            ViewCompat.requestApplyInsets(rootLayout)
        }
    }

    override fun onResume() {
        super.onResume()
        applyStatusBarPolicy()
        BvThemeScheduler.evaluateAndApply()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            applyStatusBarPolicy()
        } else if (draggingDock) {
            onDockDragEnded(cancelled = true)
        }
    }

    override fun onStop() {
        super.onStop()
        lastBackgroundedAtMs = SystemClock.elapsedRealtime()
        val topDetail = navHost.topView() as? VideoDetailPage
        if (topDetail != null && topDetail.isPlayingForBackground()) {
            if (BvPlaybackService.effectiveBackgroundPlayEnabled()) {
                BvPlaybackService.start(this)
            } else {
                topDetail.pauseForBackground()
            }
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        BvPlaybackSettings.detectAndRecordFoldableDevice(this)
        applyResponsiveMetrics(animated = false)
    }

    private fun computeSlotLayoutParams(
        edge: DockEdge,
        align: DockAlign,
        wDp: Int,
        hDp: Int,
        expanded: Boolean,
        capsule: Boolean,
        edgeHidden: Boolean,
    ): FrameLayout.LayoutParams {
        val json = BiliCore.dockResolveMetrics(
            widthDp = wDp.toDouble(),
            heightDp = hDp.toDouble(),
            pos = edge.code,
            align = align.code,
            expanded = if (expanded) 1 else 0,
            capsule = if (capsule) 1 else 0,
            edgeHidden = if (edgeHidden) 1 else 0,
        )
        val obj = runCatching { JSONObject(json ?: "{}") }.getOrNull() ?: JSONObject()
        val resolvedEdge = DockEdge.fromCode(obj.optInt("position", edge.code))
        val resolvedAlign = DockAlign.fromCode(obj.optInt("alignment", align.code))
        val dockW = BvTheme.dpF(obj.optDouble("width_dp", 60.0).toFloat()).roundToInt()
        val dockH = BvTheme.dpF(obj.optDouble("height_dp", 400.0).toFloat()).roundToInt()
        val marginDp = obj.optDouble("edge_margin_dp", 12.0).toFloat()
        val marginPx = BvTheme.dpF(marginDp).roundToInt()

        val lp = FrameLayout.LayoutParams(dockW, dockH)
        when (resolvedEdge) {
            DockEdge.LEFT -> {
                val vGrav = when (resolvedAlign) {
                    DockAlign.START -> Gravity.TOP
                    DockAlign.END -> Gravity.BOTTOM
                    DockAlign.CENTER -> Gravity.CENTER_VERTICAL
                }
                lp.gravity = Gravity.START or vGrav
                lp.marginStart = if (edgeHidden) marginPx else leftInsetPx + marginPx
                if (resolvedAlign == DockAlign.START) lp.topMargin = max(BvTheme.dp(20), topInsetPx + BvTheme.dp(14))
                if (resolvedAlign == DockAlign.END) lp.bottomMargin = max(BvTheme.dp(20), bottomInsetPx + BvTheme.dp(14))
            }
            DockEdge.RIGHT -> {
                val vGrav = when (resolvedAlign) {
                    DockAlign.START -> Gravity.TOP
                    DockAlign.END -> Gravity.BOTTOM
                    DockAlign.CENTER -> Gravity.CENTER_VERTICAL
                }
                lp.gravity = Gravity.END or vGrav
                lp.marginEnd = if (edgeHidden) marginPx else rightInsetPx + marginPx
                if (resolvedAlign == DockAlign.START) lp.topMargin = max(BvTheme.dp(20), topInsetPx + BvTheme.dp(14))
                if (resolvedAlign == DockAlign.END) lp.bottomMargin = max(BvTheme.dp(20), bottomInsetPx + BvTheme.dp(14))
            }
            DockEdge.TOP -> {
                val hGrav = when (resolvedAlign) {
                    DockAlign.START -> Gravity.START
                    DockAlign.END -> Gravity.END
                    DockAlign.CENTER -> Gravity.CENTER_HORIZONTAL
                }
                lp.gravity = Gravity.TOP or hGrav
                lp.topMargin = if (edgeHidden) marginPx else max(BvTheme.dp(12), topInsetPx + BvTheme.dp(8))
                if (resolvedAlign == DockAlign.START) lp.marginStart = leftInsetPx + BvTheme.dp(16)
                if (resolvedAlign == DockAlign.END) lp.marginEnd = rightInsetPx + BvTheme.dp(16)
            }
            DockEdge.BOTTOM -> {
                val hGrav = when (resolvedAlign) {
                    DockAlign.START -> Gravity.START
                    DockAlign.END -> Gravity.END
                    DockAlign.CENTER -> Gravity.CENTER_HORIZONTAL
                }
                lp.gravity = Gravity.BOTTOM or hGrav
                lp.bottomMargin = if (edgeHidden) marginPx else max(BvTheme.dp(12), bottomInsetPx + BvTheme.dp(10))
                if (resolvedAlign == DockAlign.START) lp.marginStart = leftInsetPx + BvTheme.dp(16)
                if (resolvedAlign == DockAlign.END) lp.marginEnd = rightInsetPx + BvTheme.dp(16)
            }
        }
        return lp
    }

    @SuppressLint("RtlHardcoded")
    private fun resolveRectForLayoutParams(
        lp: FrameLayout.LayoutParams,
        containerW: Int,
        containerH: Int,
    ): Rect {
        val w = lp.width.coerceAtLeast(1)
        val h = lp.height.coerceAtLeast(1)
        val absG = Gravity.getAbsoluteGravity(lp.gravity, View.LAYOUT_DIRECTION_LTR)
        val hGrav = absG and Gravity.HORIZONTAL_GRAVITY_MASK
        val vGrav = lp.gravity and Gravity.VERTICAL_GRAVITY_MASK

        val startM = if (lp.isMarginRelative) lp.marginStart else lp.leftMargin
        val endM = if (lp.isMarginRelative) lp.marginEnd else lp.rightMargin

        val left = when (hGrav) {
            Gravity.RIGHT -> containerW - endM - w
            Gravity.CENTER_HORIZONTAL -> ((containerW - w) * 0.5f).roundToInt() + startM - endM
            else -> startM
        }
        val top = when (vGrav) {
            Gravity.BOTTOM -> containerH - lp.bottomMargin - h
            Gravity.CENTER_VERTICAL -> ((containerH - h) * 0.5f).roundToInt() + lp.topMargin - lp.bottomMargin
            else -> lp.topMargin
        }
        return Rect(left, top, left + w, top + h)
    }

    private fun animateDockToSlotLayoutParams(
        targetLp: FrameLayout.LayoutParams,
        animated: Boolean,
        durationMs: Long = 260L,
    ) {
        dockLayoutAnimator?.cancel()
        val containerW = dockOverlayLayer.width
        val containerH = dockOverlayLayer.height

        if (!animated || BvTheme.reduceMotion || containerW <= 0 || containerH <= 0 || dockView.width <= 0) {
            dockView.translationX = 0f
            dockView.translationY = 0f
            dockView.layoutParams = targetLp
            dockView.syncLiveBlurForState()
            dockView.post { updateSystemGestureExclusion() }
            return
        }

        val startLeft = (dockView.left + dockView.translationX).roundToInt()
        val startTop = (dockView.top + dockView.translationY).roundToInt()
        val startW = dockView.width
        val startH = dockView.height
        val targetRect = resolveRectForLayoutParams(targetLp, containerW, containerH)

        if (startLeft == targetRect.left &&
            startTop == targetRect.top &&
            startW == targetRect.width() &&
            startH == targetRect.height()
        ) {
            dockView.translationX = 0f
            dockView.translationY = 0f
            dockView.layoutParams = targetLp
            dockView.syncLiveBlurForState()
            dockView.post { updateSystemGestureExclusion() }
            return
        }

        val unionRect = Rect(
            min(startLeft, targetRect.left),
            min(startTop, targetRect.top),
            max(startLeft + startW, targetRect.right),
            max(startTop + startH, targetRect.bottom),
        )
        val overlayWinLoc = IntArray(2)
        dockOverlayLayer.getLocationInWindow(overlayWinLoc)
        unionRect.offset(overlayWinLoc[0], overlayWinLoc[1])
        if (dockView.enableLiveBlur) {
            dockView.captureOverscanEnvelopeSync(unionRect)
        }

        dockView.translationX = 0f
        dockView.translationY = 0f
        dockAnimLayoutParams.width = startW
        dockAnimLayoutParams.height = startH
        dockAnimLayoutParams.leftMargin = startLeft
        dockAnimLayoutParams.topMargin = startTop
        dockLayoutAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = durationMs
            interpolator = SPRING_CRITICALLY_DAMPED
            var completed = false
            addUpdateListener { anim ->
                val f = anim.animatedFraction
                val curL = (startLeft + (targetRect.left - startLeft) * f).roundToInt()
                val curT = (startTop + (targetRect.top - startTop) * f).roundToInt()
                val curW = (startW + (targetRect.width() - startW) * f).roundToInt().coerceAtLeast(1)
                val curH = (startH + (targetRect.height() - startH) * f).roundToInt().coerceAtLeast(1)
                dockAnimLayoutParams.width = curW
                dockAnimLayoutParams.height = curH
                dockAnimLayoutParams.leftMargin = curL
                dockAnimLayoutParams.topMargin = curT
                dockView.layoutParams = dockAnimLayoutParams
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationCancel(animation: Animator) {
                    completed = false
                    if (!draggingDock && !quickScrubbingDock) {
                        dockView.setAnimationFreeze(false)
                        dockView.syncLiveBlurForState()
                    }
                }

                override fun onAnimationEnd(animation: Animator) {
                    if (!draggingDock && !quickScrubbingDock) {
                        dockView.setAnimationFreeze(false)
                        dockView.syncLiveBlurForState()
                        if (completed) {
                            dockView.layoutParams = targetLp
                            dockView.post { updateSystemGestureExclusion() }
                        }
                    }
                    dockLayoutAnimator = null
                }

                override fun onAnimationStart(animation: Animator) {
                    completed = true
                    dockView.setAnimationFreeze(true)
                }
            })
            start()
        }
    }

    private fun applyResponsiveMetrics(animated: Boolean = false, durationMs: Long = 260L) {
        val widthDp = resources.configuration.screenWidthDp
        val heightDp = resources.configuration.screenHeightDp

        if (!draggingDock && !quickScrubbingDock) {
            val metricsJson = BiliCore.dockResolveMetrics(
                widthDp = widthDp.toDouble(),
                heightDp = heightDp.toDouble(),
                pos = dockView.dockEdge.code,
                align = dockView.dockAlign.code,
                expanded = if (dockView.isExpanded) 1 else 0,
                capsule = if (dockView.isCapsuleMode) 1 else 0,
                edgeHidden = if (dockView.isEdgeHidden) 1 else 0,
            )
            val m = runCatching { JSONObject(metricsJson ?: "{}") }.getOrNull() ?: JSONObject()
            val resolvedEdge = DockEdge.fromCode(m.optInt("position", dockView.dockEdge.code))
            val resolvedAlign = DockAlign.fromCode(m.optInt("alignment", dockView.dockAlign.code))
            val resolvedHoriz = m.optBoolean("horizontal", resolvedEdge.isHorizontal)
            val resolvedCornerDp = m.optDouble("corner_radius_dp", BvTheme.Radius.DOCK.toDouble()).toFloat()
            dockView.applyResolvedPlacement(resolvedEdge, resolvedAlign, resolvedHoriz, widthDp, heightDp, resolvedCornerDp)
            val targetLp = computeSlotLayoutParams(
                edge = dockView.dockEdge,
                align = resolvedAlign,
                wDp = widthDp,
                hDp = heightDp,
                expanded = dockView.isExpanded,
                capsule = dockView.isCapsuleMode,
                edgeHidden = dockView.isEdgeHidden,
            )
            animateDockToSlotLayoutParams(targetLp, animated = animated, durationMs = durationMs)
        }

        // Full-bleed floating overlay matching iOS 0.9.20+: cards fill full width behind frosted glass Dock
        val activeEdge = dockView.resolvedEdge
        val topDockOcclusionPx = if (activeEdge == DockEdge.TOP && !dockView.isEdgeHidden) BvTheme.dp(66) else 0
        val bottomDockOcclusionPx = if (activeEdge == DockEdge.BOTTOM && !dockView.isEdgeHidden) BvTheme.dp(68) else 0
        val topReserve = topInsetPx + if (activeEdge == DockEdge.TOP) {
            if (dockView.isEdgeHidden) BvTheme.dp(20) else BvTheme.dp(68)
        } else {
            BvTheme.dp(14)
        }
        val bottomReserve = bottomInsetPx + if (activeEdge == DockEdge.BOTTOM) {
            if (dockView.isEdgeHidden) BvTheme.dp(20) else BvTheme.dp(74)
        } else {
            BvTheme.dp(16)
        }
        if (sectionHost.paddingLeft != leftInsetPx || sectionHost.paddingRight != rightInsetPx) {
            sectionHost.setPadding(leftInsetPx, 0, rightInsetPx, 0)
        }
        val occlusionChanged = topDockOcclusionPx != lastAppliedTopDockOcclusionPx ||
            bottomDockOcclusionPx != lastAppliedBottomDockOcclusionPx
        val gridMetricsChanged = !hasAppliedSectionMetrics ||
            widthDp != lastAppliedWidthDp ||
            topReserve != lastAppliedTopReserve ||
            bottomReserve != lastAppliedBottomReserve ||
            occlusionChanged
        val insetMetricsChanged = !hasAppliedSectionMetrics ||
            topReserve != lastAppliedTopReserve ||
            bottomReserve != lastAppliedBottomReserve ||
            occlusionChanged

        if (gridMetricsChanged) {
            homePage?.updateGridWidth(
                widthDp,
                bottomReserve,
                topReserve,
                topDockOcclusionPx = topDockOcclusionPx,
                bottomDockOcclusionPx = bottomDockOcclusionPx,
            )
            popularPage?.updateGridWidth(
                widthDp,
                bottomReserve,
                topReserve,
                topDockOcclusionPx = topDockOcclusionPx,
                bottomDockOcclusionPx = bottomDockOcclusionPx,
            )
            searchPage?.updateGridWidth(
                widthDp,
                bottomReserve,
                topReserve,
                topDockOcclusionPx = topDockOcclusionPx,
                bottomDockOcclusionPx = bottomDockOcclusionPx,
            )
        }
        if (insetMetricsChanged) {
            dynamicPage?.updateInsets(
                topReserve,
                bottomReserve,
                topDockOcclusionPx = topDockOcclusionPx,
                bottomDockOcclusionPx = bottomDockOcclusionPx,
            )
            mePage?.updateInsets(topReserve, bottomReserve, 0, 0)
        }
        hasAppliedSectionMetrics = true
        lastAppliedWidthDp = widthDp
        lastAppliedTopReserve = topReserve
        lastAppliedBottomReserve = bottomReserve
        lastAppliedTopDockOcclusionPx = topDockOcclusionPx
        lastAppliedBottomDockOcclusionPx = bottomDockOcclusionPx

        val topPage = navHost.topView()
        when (topPage) {
            is VideoDetailPage -> topPage.updateLayoutMetrics(widthDp, videoDetailTopInsetPx, bottomInsetPx)
            is UserSpacePage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is HistoryPage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is WatchLaterPage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is FavoritesPage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is AccountManagerPage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is DynamicDetailPanel -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is CommentDetailPanel -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is ThemeSchedulePage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is DiagnosticsPage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is SettingsPage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is BackgroundSettingsPage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is StatusBarSettingsPage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is DockCustomizePage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is AudioDetailPage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is SearchPage -> topPage.updateGridWidth(widthDp, bottomInsetPx, topInsetPx)
        }
    }

    private fun updateSystemGestureExclusion() {
        if (Build.VERSION.SDK_INT < 29) return
        val keepEdgeGrabExclusion = navHost.depth == 0 &&
            dockOverlayLayer.visibility == View.VISIBLE &&
            dockView.visibility == View.VISIBLE &&
            dockView.isEdgeHidden &&
            dockView.width > 0
        if (!keepEdgeGrabExclusion) {
            ViewCompat.setSystemGestureExclusionRects(rootLayout, emptyList())
            return
        }
        val l = dockView.left.coerceAtLeast(0)
        val r = dockView.right.coerceAtMost(rootLayout.width)
        val t = dockView.top.coerceAtLeast(0)
        val b = dockView.bottom.coerceAtMost(rootLayout.height)
        val inwardPad = BvTheme.dp(28)
        val edgePad = BvTheme.dp(8)
        val rect = when (dockView.resolvedEdge) {
            DockEdge.RIGHT -> Rect((l - inwardPad).coerceAtLeast(0), (t - edgePad).coerceAtLeast(0), r, (b + edgePad).coerceAtMost(rootLayout.height))
            DockEdge.LEFT -> Rect(l, (t - edgePad).coerceAtLeast(0), (r + inwardPad).coerceAtMost(rootLayout.width), (b + edgePad).coerceAtMost(rootLayout.height))
            DockEdge.TOP -> Rect((l - edgePad).coerceAtLeast(0), t, (r + edgePad).coerceAtMost(rootLayout.width), (b + inwardPad).coerceAtMost(rootLayout.height))
            DockEdge.BOTTOM -> Rect((l - edgePad).coerceAtLeast(0), (t - inwardPad).coerceAtLeast(0), (r + edgePad).coerceAtMost(rootLayout.width), b)
        }
        ViewCompat.setSystemGestureExclusionRects(rootLayout, listOf(rect))
    }

    // -------------------------------------------------------------------------
    // Dock 4-edge 12-slot GPU Drag & Edge Quick-Scrub Coordination
    // -------------------------------------------------------------------------

    private fun computeDragSizePx(edge: DockEdge): Pair<Int, Int> {
        val wDp = resources.configuration.screenWidthDp
        val hDp = resources.configuration.screenHeightDp
        val json = BiliCore.dockResolveMetrics(
            widthDp = wDp.toDouble(),
            heightDp = hDp.toDouble(),
            pos = edge.code,
            align = DockAlign.CENTER.code,
            expanded = if (dockView.isExpanded) 1 else 0,
            capsule = if (dockView.isCapsuleMode) 1 else 0,
            edgeHidden = 0,
        )
        val obj = runCatching { JSONObject(json ?: "{}") }.getOrNull() ?: JSONObject()
        val dw = BvTheme.dpF(obj.optDouble("width_dp", 60.0).toFloat()).roundToInt().coerceAtLeast(1)
        val dh = BvTheme.dpF(obj.optDouble("height_dp", 400.0).toFloat()).roundToInt().coerceAtLeast(1)
        return dw to dh
    }

    private fun clampDragCenter(cx: Float, cy: Float, dockW: Int, dockH: Int, rootW: Float, rootH: Float): Pair<Float, Float> {
        val halfW = minOf(rootW * 0.5f, dockW * 0.5f)
        val halfH = minOf(rootH * 0.5f, dockH * 0.5f)
        val minX = halfW
        val maxX = (rootW - halfW).coerceAtLeast(minX)
        val minY = halfH
        val maxY = (rootH - halfH).coerceAtLeast(minY)
        return cx.coerceIn(minX, maxX) to cy.coerceIn(minY, maxY)
    }

    override fun onDockDragStarted(edge: DockEdge, align: DockAlign, rawX: Float, rawY: Float) {
        dockLayoutAnimator?.cancel()
        dockMorphAnimator?.cancel()
        draggingDock = true
        val startEdge = dockView.resolvedEdge
        dragOriginEdge = dockView.dockEdge
        dragOriginAlign = align
        dragInSnapZone = true
        pendingSnapEdge = startEdge
        pendingSnapAlign = align
        lastMorphMs = System.currentTimeMillis()

        // Capture full backdrop ONCE at 1/10 scale so dragging runs at pure 60fps GPU speed
        dockView.captureFullBackdropForDrag()

        // Precompute drag sizes & all 12 snap-slot rects once per drag session (zero per-move JNI/JSON)
        cachedDragVertSize = computeDragSizePx(DockEdge.LEFT)
        cachedDragHorizSize = computeDragSizePx(DockEdge.BOTTOM)
        cachedDragSlotRects.clear()
        val wDp = resources.configuration.screenWidthDp
        val hDp = resources.configuration.screenHeightDp
        val containerW = dockOverlayLayer.width.coerceAtLeast(rootLayout.width)
        val containerH = dockOverlayLayer.height.coerceAtLeast(rootLayout.height)
        for (e in DockEdge.entries) {
            for (a in DockAlign.entries) {
                val lp = computeSlotLayoutParams(
                    edge = e,
                    align = a,
                    wDp = wDp,
                    hDp = hDp,
                    expanded = dockView.isExpanded,
                    capsule = dockView.isCapsuleMode,
                    edgeHidden = false,
                )
                cachedDragSlotRects[e.code * 8 + a.code] = resolveRectForLayoutParams(lp, containerW, containerH)
            }
        }
        lastSnapQueryX = Float.NaN
        lastSnapQueryY = Float.NaN

        rootLayout.getLocationOnScreen(rootWindowLoc)
        val localX = rawX - rootWindowLoc[0]
        val localY = rawY - rootWindowLoc[1]
        dockDragStartX = localX
        dockDragStartY = localY

        val rootW = rootLayout.width.toFloat().coerceAtLeast(1f)
        val rootH = rootLayout.height.toFloat().coerceAtLeast(1f)
        val (dragW, dragH) = if (startEdge.isHorizontal) cachedDragHorizSize!! else cachedDragVertSize!!
        val initCenterX = dockView.left + dockView.width * 0.5f + dockView.translationX
        val initCenterY = dockView.top + dockView.height * 0.5f + dockView.translationY
        val (clampedX, clampedY) = clampDragCenter(initCenterX, initCenterY, dragW, dragH, rootW, rootH)

        dockDragAnchorCenterX = clampedX
        dockDragAnchorCenterY = clampedY
        dockDragLiveCenterX = clampedX
        dockDragLiveCenterY = clampedY
        dockDragFingerOffsetX = clampedX - localX
        dockDragFingerOffsetY = clampedY - localY

        // Fresh FrameLayout.LayoutParams without touching marginStart/marginEnd so leftMargin is never clobbered!
        dockView.translationX = 0f
        dockView.translationY = 0f
        dockView.layoutParams = FrameLayout.LayoutParams(dragW, dragH).apply {
            gravity = Gravity.TOP or Gravity.START
            leftMargin = (clampedX - dragW * 0.5f).roundToInt()
            topMargin = (clampedY - dragH * 0.5f).roundToInt()
        }

        dockView.setDraggingBorder(true)
        dockView.elevation = BvTheme.dpF(8f)
        dockView.animate().cancel()
        if (!BvTheme.reduceMotion) {
            dockView.animate()
                .scaleX(1.03f)
                .scaleY(1.03f)
                .alpha(1.0f)
                .setDuration(160L)
                .setInterpolator(DecelerateInterpolator())
                .start()
        } else {
            dockView.scaleX = 1.03f
            dockView.scaleY = 1.03f
            dockView.alpha = 1.0f
        }

        showOrUpdateSnapPreview(startEdge, align, animateReveal = true)
    }

    override fun onDockDragMoved(rawX: Float, rawY: Float) {
        if (!draggingDock) return
        rootLayout.getLocationOnScreen(rootWindowLoc)
        val rootW = rootLayout.width.toFloat().coerceAtLeast(1f)
        val rootH = rootLayout.height.toFloat().coerceAtLeast(1f)
        val localX = rawX - rootWindowLoc[0]
        val localY = rawY - rootWindowLoc[1]
        val fingerX = localX.coerceIn(0f, rootW)
        val fingerY = localY.coerceIn(0f, rootH)

        var inSnapZone = dragInSnapZone
        var nextEdge = pendingSnapEdge
        var nextAlign = pendingSnapAlign
        val queryThresh = BvTheme.dpF(3f)
        if (lastSnapQueryX.isNaN() || abs(fingerX - lastSnapQueryX) >= queryThresh || abs(fingerY - lastSnapQueryY) >= queryThresh) {
            lastSnapQueryX = fingerX
            lastSnapQueryY = fingerY
            val density = resources.displayMetrics.density.coerceAtLeast(1f)
            val jsonStr = BiliCore.dockSnapDrag(
                x = (fingerX / density).toDouble(),
                y = (fingerY / density).toDouble(),
                width = (rootW / density).toDouble(),
                height = (rootH / density).toDouble(),
                curPos = pendingSnapEdge.code,
                curAlign = pendingSnapAlign.code,
            )
            val obj = runCatching { JSONObject(jsonStr ?: "{}") }.getOrNull()
            if (obj != null) {
                inSnapZone = obj.optBoolean("in_snap_zone", true)
                if (inSnapZone) {
                    nextEdge = DockEdge.fromCode(obj.optInt("position", pendingSnapEdge.code))
                    nextAlign = DockAlign.fromCode(obj.optInt("alignment", pendingSnapAlign.code))
                }
            }
        }
        val wasInSnapZone = dragInSnapZone
        dragInSnapZone = inSnapZone

        val prevHoriz = pendingSnapEdge.isHorizontal
        var nextHoriz = nextEdge.isHorizontal
        val now = System.currentTimeMillis()
        if (prevHoriz != nextHoriz) {
            if (!inSnapZone || now - lastMorphMs < 180L) {
                nextEdge = pendingSnapEdge
                nextAlign = pendingSnapAlign
                nextHoriz = prevHoriz
            } else {
                lastMorphMs = now
            }
        }

        val (curDragW, curDragH) = if (nextHoriz) {
            cachedDragHorizSize ?: computeDragSizePx(nextEdge).also { cachedDragHorizSize = it }
        } else {
            cachedDragVertSize ?: computeDragSizePx(nextEdge).also { cachedDragVertSize = it }
        }
        val dist = hypot((localX - dockDragStartX).toDouble(), (localY - dockDragStartY).toDouble()).toFloat()
        val blend = if (prevHoriz != nextHoriz) 0f else (1f - dist / BvTheme.dpF(40f)).coerceIn(0f, 1f)
        val desiredX = fingerX + dockDragFingerOffsetX * blend
        val desiredY = fingerY + dockDragFingerOffsetY * blend
        val (clampedX, clampedY) = clampDragCenter(desiredX, desiredY, curDragW, curDragH, rootW, rootH)
        dockDragLiveCenterX = clampedX
        dockDragLiveCenterY = clampedY

        if (prevHoriz != nextHoriz) {
            dockDragFingerOffsetX = 0f
            dockDragFingerOffsetY = 0f

            val visualCenterX = dockDragAnchorCenterX + dockView.translationX
            val visualCenterY = dockDragAnchorCenterY + dockView.translationY
            val startW = dockView.width.coerceAtLeast(1)
            val startH = dockView.height.coerceAtLeast(1)

            dockView.morphForDragOrientation(
                nextEdge,
                resources.configuration.screenWidthDp,
                resources.configuration.screenHeightDp,
            )
            dockMorphAnimator?.cancel()
            if (BvTheme.reduceMotion) {
                dockDragAnchorCenterX = clampedX
                dockDragAnchorCenterY = clampedY
                dockView.translationX = 0f
                dockView.translationY = 0f
                dockView.layoutParams = FrameLayout.LayoutParams(curDragW, curDragH).apply {
                    gravity = Gravity.TOP or Gravity.START
                    leftMargin = (clampedX - curDragW * 0.5f).roundToInt()
                    topMargin = (clampedY - curDragH * 0.5f).roundToInt()
                }
            } else {
                val startCX = visualCenterX
                val startCY = visualCenterY
                dockDragAnchorCenterX = clampedX
                dockDragAnchorCenterY = clampedY
                val morphLp = FrameLayout.LayoutParams(startW, startH).apply {
                    gravity = Gravity.TOP or Gravity.START
                    leftMargin = (clampedX - startW * 0.5f).roundToInt()
                    topMargin = (clampedY - startH * 0.5f).roundToInt()
                }
                dockMorphAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
                    duration = 200L
                    interpolator = SPRING_CRITICALLY_DAMPED
                    addUpdateListener { anim ->
                        if (!draggingDock) return@addUpdateListener
                        val f = anim.animatedFraction
                        val curW = (startW + (curDragW - startW) * f).roundToInt().coerceAtLeast(1)
                        val curH = (startH + (curDragH - startH) * f).roundToInt().coerceAtLeast(1)
                        dockDragAnchorCenterX = startCX + (dockDragLiveCenterX - startCX) * f
                        dockDragAnchorCenterY = startCY + (dockDragLiveCenterY - startCY) * f
                        morphLp.width = curW
                        morphLp.height = curH
                        morphLp.leftMargin = (dockDragAnchorCenterX - curW * 0.5f).roundToInt()
                        morphLp.topMargin = (dockDragAnchorCenterY - curH * 0.5f).roundToInt()
                        dockView.layoutParams = morphLp
                        dockView.translationX = 0f
                        dockView.translationY = 0f
                    }
                    start()
                }
            }
        } else if (dockMorphAnimator?.isRunning != true) {
            dockView.translationX = clampedX - dockDragAnchorCenterX
            dockView.translationY = clampedY - dockDragAnchorCenterY
            dockView.invalidate()
        }

        if (!inSnapZone) {
            dockSnapPreview?.let { pv ->
                if (pv.alpha > 0.01f) {
                    pv.animate().cancel()
                    if (BvTheme.reduceMotion) {
                        pv.alpha = 0f
                    } else {
                        pv.animate().alpha(0f).setDuration(120L).start()
                    }
                }
            }
        } else if (!wasInSnapZone || nextEdge != pendingSnapEdge || nextAlign != pendingSnapAlign) {
            pendingSnapEdge = nextEdge
            pendingSnapAlign = nextAlign
            showOrUpdateSnapPreview(nextEdge, nextAlign, animateReveal = !wasInSnapZone)
        }
    }

    override fun onDockDragEnded(cancelled: Boolean) {
        if (!draggingDock) return
        draggingDock = false
        dockMorphAnimator?.cancel()
        dockMorphAnimator = null
        dockSnapPreviewAnim?.cancel()
        dockSnapPreviewAnim = null

        val preview = dockSnapPreview
        dockSnapPreview = null
        if (preview != null) {
            if (BvTheme.reduceMotion) {
                (preview.parent as? ViewGroup)?.removeView(preview)
            } else {
                preview.animate().cancel()
                preview.animate()
                    .alpha(0f)
                    .setDuration(160L)
                    .setInterpolator(DecelerateInterpolator())
                    .withEndAction { (preview.parent as? ViewGroup)?.removeView(preview) }
                    .start()
            }
        }

        dockView.setDraggingBorder(false)
        dockView.elevation = BvTheme.dpF(6f)
        dockView.animate().cancel()
        if (!BvTheme.reduceMotion) {
            dockView.animate().scaleX(1f).scaleY(1f).alpha(1f).setDuration(180L).start()
        } else {
            dockView.scaleX = 1f
            dockView.scaleY = 1f
            dockView.alpha = 1f
        }

        // Keep full backdrop frozen seamlessly through the 260ms settle animation;
        // animateDockToSlotLayoutParams.onAnimationEnd releases freeze when settled.
        if (!cancelled && dragInSnapZone) {
            dockView.persistDockState(pendingSnapEdge, pendingSnapAlign, dockView.isCapsuleMode, edgeHidden = false)
        } else {
            dockView.applyResolvedPlacement(
                dragOriginEdge,
                dragOriginAlign,
                dragOriginEdge.isHorizontal,
                resources.configuration.screenWidthDp,
                resources.configuration.screenHeightDp,
            )
        }
        applyResponsiveMetrics(animated = true, durationMs = 260L)
    }

    private fun showOrUpdateSnapPreview(edge: DockEdge, align: DockAlign, animateReveal: Boolean) {
        val targetRect = cachedDragSlotRects[edge.code * 8 + align.code] ?: run {
            val wDp = resources.configuration.screenWidthDp
            val hDp = resources.configuration.screenHeightDp
            val targetLp = computeSlotLayoutParams(
                edge = edge,
                align = align,
                wDp = wDp,
                hDp = hDp,
                expanded = dockView.isExpanded,
                capsule = dockView.isCapsuleMode,
                edgeHidden = false,
            )
            val containerW = dockOverlayLayer.width.coerceAtLeast(rootLayout.width)
            val containerH = dockOverlayLayer.height.coerceAtLeast(rootLayout.height)
            resolveRectForLayoutParams(targetLp, containerW, containerH)
        }

        val snapNarrowPhoneBar = edge.isHorizontal && !dockView.isCapsuleMode && resources.configuration.screenWidthDp < 500
        val borderColor = ColorUtils.setAlphaComponent(BvTheme.color(ColorRole.Accent), (255f * 0.65f).roundToInt())
        val previewBg = (dockSnapPreviewBg ?: GradientDrawable().also { dockSnapPreviewBg = it }).apply {
            setColor(BvTheme.color(ColorRole.AccentSoft))
            cornerRadius = BvTheme.dpF(if (snapNarrowPhoneBar) 24f else BvTheme.Radius.DOCK)
            setStroke(BvTheme.dpF(1.5f).roundToInt().coerceAtLeast(1), borderColor)
        }

        val existing = dockSnapPreview
        val preview = existing ?: TextView(this).apply {
            gravity = Gravity.CENTER
            maxLines = 2
            BvTheme.applyText(this, TextRole.Badge, ColorRole.AccentText)
            background = previewBg
            alpha = 0f
            dockOverlayLayer.addView(this, 0)
            dockSnapPreview = this
        }
        if (existing != null) {
            preview.background = previewBg
            BvTheme.applyText(preview, TextRole.Badge, ColorRole.AccentText)
        }

        val posName = when (edge) {
            DockEdge.LEFT -> "左侧"
            DockEdge.RIGHT -> "右侧"
            DockEdge.TOP -> "顶部"
            DockEdge.BOTTOM -> "底部"
        }
        val alignName = when (align) {
            DockAlign.START -> if (edge.isHorizontal) "偏左" else "偏上"
            DockAlign.CENTER -> if (edge.isHorizontal) "中间" else "偏中"
            DockAlign.END -> if (edge.isHorizontal) "偏右" else "偏下"
        }
        preview.text = "$posName · $alignName"

        if (animateReveal || existing == null || BvTheme.reduceMotion || preview.width <= 0) {
            preview.layoutParams = FrameLayout.LayoutParams(targetRect.width(), targetRect.height()).apply {
                gravity = Gravity.TOP or Gravity.START
                leftMargin = targetRect.left
                topMargin = targetRect.top
            }
            if (animateReveal && !BvTheme.reduceMotion) {
                preview.animate().cancel()
                preview.animate().alpha(1f).setDuration(160L).setInterpolator(DecelerateInterpolator()).start()
            } else {
                preview.alpha = 1f
            }
        } else {
            dockSnapPreviewAnim?.cancel()
            val sL = preview.left
            val sT = preview.top
            val sW = preview.width
            val sH = preview.height
            dockSnapPreviewAnim = ValueAnimator.ofFloat(0f, 1f).apply {
                duration = 150L
                interpolator = DecelerateInterpolator()
                addUpdateListener { anim ->
                    val f = anim.animatedFraction
                    val curW = (sW + (targetRect.width() - sW) * f).roundToInt().coerceAtLeast(1)
                    val curH = (sH + (targetRect.height() - sH) * f).roundToInt().coerceAtLeast(1)
                    preview.layoutParams = FrameLayout.LayoutParams(curW, curH).apply {
                        gravity = Gravity.TOP or Gravity.START
                        leftMargin = (sL + (targetRect.left - sL) * f).roundToInt()
                        topMargin = (sT + (targetRect.top - sT) * f).roundToInt()
                    }
                }
                start()
            }
        }
    }

    override fun onDockQuickScrubStarted(dock: DockView) {
        quickScrubbingDock = true
        dockLayoutAnimator?.cancel()
        dockLayoutAnimator = null
        dockView.animate().setListener(null).setUpdateListener(null).cancel()
        updateSystemGestureExclusion()
        val wDp = resources.configuration.screenWidthDp
        val hDp = resources.configuration.screenHeightDp
        val scrubEdge = dock.resolvedEdge
        val targetLp = computeSlotLayoutParams(
            edge = scrubEdge,
            align = dock.dockAlign,
            wDp = wDp,
            hDp = hDp,
            expanded = false,
            capsule = false,
            edgeHidden = false,
        )
        val containerW = dockOverlayLayer.width.coerceAtLeast(rootLayout.width)
        val containerH = dockOverlayLayer.height.coerceAtLeast(rootLayout.height)
        val targetRect = resolveRectForLayoutParams(targetLp, containerW, containerH)
        val overlayLoc = IntArray(2)
        dockOverlayLayer.getLocationInWindow(overlayLoc)
        targetRect.offset(overlayLoc[0], overlayLoc[1])
        dock.captureOverscanEnvelopeSync(targetRect)
        dock.setAnimationFreeze(true)

        // Lock perpendicular axis geometry from frame 0 so icon positions never drift during scrub,
        // and slide smoothly via pure GPU translationX/translationY.
        dockView.layoutParams = targetLp
        if (scrubEdge.isHorizontal) {
            dockView.translationX = 0f
            if (BvTheme.reduceMotion) {
                dockView.translationY = 0f
            } else {
                val slidePx = (targetRect.height() + BvTheme.dp(12)).toFloat() *
                    if (scrubEdge == DockEdge.BOTTOM) 1f else -1f
                dockView.translationY = slidePx
                dockView.animate()
                    .translationY(0f)
                    .setDuration(200L)
                    .setInterpolator(SPRING_CRITICALLY_DAMPED)
                    .setUpdateListener { dockView.invalidate() }
                    .start()
            }
        } else {
            dockView.translationY = 0f
            if (BvTheme.reduceMotion) {
                dockView.translationX = 0f
            } else {
                val slidePx = (targetRect.width() + BvTheme.dp(12)).toFloat() *
                    if (scrubEdge == DockEdge.RIGHT) 1f else -1f
                dockView.translationX = slidePx
                dockView.animate()
                    .translationX(0f)
                    .setDuration(200L)
                    .setInterpolator(SPRING_CRITICALLY_DAMPED)
                    .setUpdateListener { dockView.invalidate() }
                    .start()
            }
        }
    }

    override fun onDockQuickScrubEnded(dock: DockView) {
        quickScrubbingDock = false
        dockView.animate().setListener(null).setUpdateListener(null).cancel()
        applyResponsiveMetrics(animated = true, durationMs = 300L)
        updateSystemGestureExclusion()
    }

    override fun onDockConfigChanged(config: DockCustomConfig) {
        val visible = BvDockConfig.visibleNavIds()
        if (activeSection !in visible) {
            val fallback = visible.firstOrNull() ?: "me"
            selectSection(fallback, animated = false)
            dockView.setSelectedSection(fallback)
        }
        applyResponsiveMetrics(animated = true)
    }

    override fun onMainAccountChanged(snapshot: AccountsSnapshot) {
        homePage?.scrollToTopAndRefresh()
        popularPage?.scrollToTopAndRefresh()
        dynamicPage?.onAccountChanged()
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (currentFocus is EditText) return super.onKeyDown(keyCode, event)
        val topDetail = navHost.topView() as? VideoDetailPage
        if (topDetail != null && topDetail.handleKeyDown(keyCode)) {
            return true
        }
        if (keyCode == KeyEvent.KEYCODE_ESCAPE) {
            if (BvOverlayBackBridge.dismissHandler?.invoke() == true) return true
            if (navHost.depth > 0) {
                val top = navHost.topView()
                if ((top as? PopInterceptable)?.onHostBackPressed() == true) return true
                if (navHost.pop(animated = true)) return true
            }
        }
        if (navHost.depth == 0) {
            val visible = BvDockConfig.visibleNavIds()
            val targetSection = when (keyCode) {
                KeyEvent.KEYCODE_1 -> visible.getOrNull(0)
                KeyEvent.KEYCODE_2 -> visible.getOrNull(1)
                KeyEvent.KEYCODE_3 -> visible.getOrNull(2)
                KeyEvent.KEYCODE_4 -> visible.getOrNull(3)
                KeyEvent.KEYCODE_5 -> visible.getOrNull(4)
                else -> null
            }
            if (targetSection != null) {
                dockView.setSelectedSection(targetSection)
                selectSection(targetSection, animated = true)
                return true
            }
        }
        return super.onKeyDown(keyCode, event)
    }

    private fun refreshDockBackdropBeforeRootReveal() {
        if (!dockBackdropDirtyWhileCovered && !dockView.needsBackdropRefresh()) return
        dockBackdropDirtyWhileCovered = false
        if (contentBackdropRoot.width <= 0 || contentBackdropRoot.height <= 0) return
        if (dockOverlayLayer.visibility == View.GONE &&
            (dockOverlayLayer.isLayoutRequested || dockView.isLayoutRequested || dockView.width <= 0 || dockView.height <= 0)
        ) {
            dockOverlayLayer.measure(
                View.MeasureSpec.makeMeasureSpec(contentBackdropRoot.width, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(contentBackdropRoot.height, View.MeasureSpec.EXACTLY),
            )
            dockOverlayLayer.layout(0, 0, contentBackdropRoot.width, contentBackdropRoot.height)
        }
        if (dockView.width <= 0 || dockView.height <= 0) return
        val savedTx = sectionHost.translationX
        if (savedTx != 0f) sectionHost.translationX = 0f
        try {
            dockView.refreshBackdropForTransitionLock(
                srcX = dockView.left.toFloat(),
                srcY = dockView.top.toFloat(),
            )
        } finally {
            if (savedTx != 0f) sectionHost.translationX = savedTx
        }
    }

    private var lastAppliedWallpaperPresence: Boolean? = null

    override fun onBackgroundChanged() {
        if (navHost.depth > 0) dockBackdropDirtyWhileCovered = true
        val hasWall = BvBackgroundManager.hasWallpaper()
        if (lastAppliedWallpaperPresence == hasWall) {
            // Wallpaper bitmap/veil bake finished without changing wallpaper presence:
            // refresh backdrop & glass in place without wiping RecyclerView pools or re-binding feed cards.
            BvBackgroundManager.applyToView(backgroundImage)
            dockView.applyTheme()
            homePage?.invalidateBackdropOnly()
            popularPage?.invalidateBackdropOnly()
            BvGlassBackdropCoordinator.invalidateAll()
            return
        }
        applyTheme()
    }

    override fun onNetworkStateChanged(online: Boolean) {
        offlineBanner.visibility = if (online) View.GONE else View.VISIBLE
        if (!online) {
            wasOffline = true
        } else if (wasOffline) {
            wasOffline = false
            BvComponents.showToast(rootLayout, "网络已恢复")
        }
    }

    override fun onThemeChanged(dark: Boolean) {
        applyTheme()
    }

    private fun applyTheme() {
        if (navHost.depth > 0) dockBackdropDirtyWhileCovered = true
        lastAppliedWallpaperPresence = BvBackgroundManager.hasWallpaper()
        rootLayout.setBackgroundColor(BvTheme.color(ColorRole.Background))
        BvBackgroundManager.applyToView(backgroundImage)
        WindowCompat.getInsetsController(window, rootLayout).apply {
            isAppearanceLightStatusBars = !BvTheme.isDark
            isAppearanceLightNavigationBars = !BvTheme.isDark
        }
        BvTheme.applyText(offlineBanner, TextRole.Meta, ColorRole.OnAccent)
        offlineBanner.background = BvComponents.roundedBg(ColorRole.Danger, 16f)
        dockView.applyTheme()
        homePage?.applyTheme()
        popularPage?.applyTheme()
        dynamicPage?.applyTheme()
        searchPage?.applyTheme()
        mePage?.applyTheme()
        navHost.notifyThemeChanged()
        BvGlassBackdropCoordinator.invalidateAll()
    }

    private fun measureVisibleImeBottomPx(): Int {
        val rootH = rootLayout.rootView.height
        if (rootH <= 0) return 0
        val vis = Rect()
        rootLayout.getWindowVisibleDisplayFrame(vis)
        val hiddenBottom = rootH - vis.bottom
        return if (hiddenBottom > BvTheme.dp(120)) hiddenBottom else 0
    }

    private fun dispatchSmoothImeHeight(imePx: Int) {
        currentNotifiedImePx = imePx.coerceAtLeast(0)
        BvImeVisibilityBridge.notifyHeightChanged(currentNotifiedImePx)
        if (BvImeVisibilityBridge.hasFocusedComposer()) {
            suppressRootImePaddingUntilClosed = true
        } else if (currentNotifiedImePx == 0) {
            suppressRootImePaddingUntilClosed = false
        }
        val targetPad = if (suppressRootImePaddingUntilClosed) 0 else currentNotifiedImePx
        if (targetPad != currentImeBottomPx) {
            currentImeBottomPx = targetPad
            rootLayout.setPadding(0, 0, 0, targetPad)
        }
    }

    private fun applyImeBottomPadding(imeBottom: Int) {
        val clamped = imeBottom.coerceAtLeast(0)
        BvImeVisibilityBridge.notifyChanged(clamped > BvTheme.dp(80))
        if (imeAnimRunning) return
        if (clamped == currentNotifiedImePx) {
            dispatchSmoothImeHeight(clamped)
            return
        }
        pendingImeFallbackCheck?.let { rootLayout.removeCallbacks(it) }
        val check = Runnable {
            pendingImeFallbackCheck = null
            if (imeAnimRunning || isFinishing || isDestroyed) return@Runnable
            val target = maxOf(insetsImeBottomPx, measureVisibleImeBottomPx()).coerceAtLeast(0)
            if (target == currentNotifiedImePx) return@Runnable
            if (BvTheme.reduceMotion) {
                dispatchSmoothImeHeight(target)
                return@Runnable
            }
            imeFallbackAnimator?.cancel()
            val start = currentNotifiedImePx
            imeFallbackAnimator = ValueAnimator.ofInt(start, target).apply {
                duration = 240L
                interpolator = SPRING_CRITICALLY_DAMPED
                addUpdateListener { anim ->
                    if (!imeAnimRunning) {
                        dispatchSmoothImeHeight(anim.animatedValue as Int)
                    }
                }
                addListener(object : AnimatorListenerAdapter() {
                    override fun onAnimationEnd(animation: Animator) {
                        imeFallbackAnimator = null
                    }

                    override fun onAnimationCancel(animation: Animator) {
                        imeFallbackAnimator = null
                    }
                })
                start()
            }
        }
        pendingImeFallbackCheck = check
        rootLayout.postOnAnimation(check)
    }

    override fun onDestroy() {
        cancelIdleSectionPrewarm()
        prewarmQueue.clear()
        dockLayoutAnimator?.cancel()
        dockMorphAnimator?.cancel()
        dockSnapPreviewAnim?.cancel()
        imeFallbackAnimator?.cancel()
        pendingImeFallbackCheck?.let { rootLayout.removeCallbacks(it) }
        pendingImeFallbackCheck = null
        BvImeVisibilityBridge.onFocusedComposerChanged = null
        imeGlobalLayoutListener?.let { listener ->
            if (rootLayout.viewTreeObserver.isAlive) {
                rootLayout.viewTreeObserver.removeOnGlobalLayoutListener(listener)
            }
        }
        imeGlobalLayoutListener = null
        BvTheme.removeListener(this)
        AccountSession.removeMainListener(this)
        BvBackgroundManager.removeListener(this)
        BvPlaybackSettings.removeCardStyleListener(cardStyleListener)
        BvPlaybackSettings.removeStatusBarListener(statusBarListener)
        BvPlaybackSettings.removeTabletModeListener(tabletModeListener)
        BvNetworkMonitor.removeListener(this)
        BvDockConfig.removeListener(this)
        mainScope.cancel()
        navHost.popAllImmediate()
        super.onDestroy()
    }
}
