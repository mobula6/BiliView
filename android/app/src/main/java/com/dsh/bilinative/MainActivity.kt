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
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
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
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.recyclerview.widget.RecyclerView
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.AccountsSnapshot
import com.dsh.bilinative.core.BiliCore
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
import com.dsh.bilinative.ui.player.HardwareCodecProbe
import com.dsh.bilinative.ui.search.SearchPage
import com.dsh.bilinative.ui.settings.DiagnosticsPage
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
        private var downX = 0f
        private var downY = 0f
        private var tracker: VelocityTracker? = null
        private val leftDockRect = Rect()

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

        private fun canTriggerRootSwipe(x: Float, y: Float): Boolean {
            if (navHost.depth > 0 || draggingDock || quickScrubbingDock) return false
            if (BvOverlayBackBridge.dismissHandler != null) return false
            if (x > BvTheme.dpF(28f)) return false
            if (isInsideLeftDockHitZone(x, y)) return false
            if (activeSection == "search" && searchPage.canHandleEdgeSwipeBack()) return false
            if (activeSection == "dynamic" && dynamicPage.hasPushedDetail()) return false
            return true
        }

        override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = ev.x
                    downY = ev.y
                    tracking = false
                    tracker?.recycle()
                    tracker = if (canTriggerRootSwipe(ev.x, ev.y)) {
                        VelocityTracker.obtain().also { it.addMovement(ev) }
                    } else {
                        null
                    }
                }
                MotionEvent.ACTION_MOVE -> {
                    val vt = tracker ?: return false
                    vt.addMovement(ev)
                    val dx = ev.x - downX
                    val dy = ev.y - downY
                    if (abs(dy) > slop && abs(dy) >= abs(dx)) {
                        vt.recycle()
                        tracker = null
                        return false
                    }
                    if (dx > slop && dx > abs(dy) * 1.15f) {
                        tracking = true
                        parent?.requestDisallowInterceptTouchEvent(true)
                        return true
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    tracker?.recycle()
                    tracker = null
                    tracking = false
                }
            }
            return false
        }

        @SuppressLint("ClickableViewAccessibility")
        override fun onTouchEvent(event: MotionEvent): Boolean {
            if (!tracking) return super.onTouchEvent(event)
            tracker?.addMovement(event)
            when (event.actionMasked) {
                MotionEvent.ACTION_MOVE -> {
                    val dx = (event.x - downX).coerceAtLeast(0f)
                    translationX = (dx * 0.22f).coerceAtMost(BvTheme.dpF(42f))
                    return true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    val vt = tracker
                    vt?.computeCurrentVelocity(1000)
                    val vx = vt?.xVelocity ?: 0f
                    vt?.recycle()
                    tracker = null
                    tracking = false
                    val dx = (event.x - downX).coerceAtLeast(0f)
                    animate().cancel()
                    if (BvTheme.reduceMotion) {
                        translationX = 0f
                    } else {
                        animate()
                            .translationX(0f)
                            .setDuration(180L)
                            .setInterpolator(DecelerateInterpolator())
                            .start()
                    }
                    if (event.actionMasked == MotionEvent.ACTION_UP &&
                        (dx > BvTheme.dpF(56f) || vx > 600f)
                    ) {
                        onBackPressed()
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
        setMaxRecycledViews(0, 36)
        setMaxRecycledViews(1, 6)
    }
    private val sectionViews = HashMap<String, View>()

    private lateinit var homePage: HomeFeedPage
    private lateinit var popularPage: HomeFeedPage
    private lateinit var dynamicPage: DynamicPage
    private lateinit var searchPage: SearchPage
    private lateinit var mePage: MePage

    private var activeSection = "home"
    private var lastBackExitPromptMs = 0L
    private var hasShownInitialSection = false
    private var pageTransitionToken = 0
    private var topInsetPx = 0
    private var bottomInsetPx = 0
    private var leftInsetPx = 0
    private var rightInsetPx = 0
    private var insetsImeBottomPx = 0
    private var currentImeBottomPx = 0
    private var imeGlobalLayoutListener: ViewTreeObserver.OnGlobalLayoutListener? = null
    private var hasAppliedSectionMetrics = false
    private var lastAppliedWidthDp = -1
    private var lastAppliedTopReserve = -1
    private var lastAppliedBottomReserve = -1
    private var lastAppliedLeftDockReserve = -1
    private var lastAppliedRightDockReserve = -1
    private val dockAnimLayoutParams = FrameLayout.LayoutParams(0, 0).apply {
        gravity = Gravity.TOP or Gravity.START
    }
    private var openingVideo = false
    private var wasOffline = false
    private var lastBackgroundedAtMs = 0L

    private val mainScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private fun launchWallpaperPicker() {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "image/*"
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQ_PICK_WALLPAPER)
        } catch (_: Throwable) {
            BvComponents.showToast(rootLayout, "无法打开图片选择器")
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
        applyImmersiveStatusBar()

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

        homePage = HomeFeedPage(this, BiliCore.FEED_RECOMMEND, sharedCardPool) { openVideo(it) }
        popularPage = HomeFeedPage(this, BiliCore.FEED_POPULAR, sharedCardPool) { openVideo(it) }
        dynamicPage = DynamicPage(
            context = this,
            onOpenVideo = { openVideo(it) },
            onOpenUserSpace = { openUserSpace(it) },
            onOpenDynamicDetail = { openDynamicDetail(it) },
            sharedPool = sharedCardPool,
            onSearchWord = { openSearchPushed(it) },
            onOpenUrl = { openRawLink(it) },
        )
        searchPage = SearchPage(
            context = this,
            sharedPool = sharedCardPool,
            onOpenVideo = { openVideo(it) },
            onOpenUserSpace = { mid, name, avatar -> openUserSpace(mid, name, avatar) },
        )
        mePage = MePage(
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
        )

        sectionViews["home"] = homePage
        sectionViews["popular"] = popularPage
        sectionViews["dynamic"] = dynamicPage
        sectionViews["search"] = searchPage
        sectionViews["me"] = mePage

        BvDockConfig.init(this)
        val initialVisible = BvDockConfig.visibleNavIds()
        if (activeSection !in initialVisible) {
            activeSection = initialVisible.firstOrNull() ?: "me"
        }

        for ((id, view) in sectionViews) {
            view.visibility = if (id == activeSection) View.VISIBLE else View.GONE
            sectionHost.addView(view, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        }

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
            onRootPopProgress = { progress ->
                dockOverlayLayer.animate().cancel()
                dockOverlayLayer.visibility = View.VISIBLE
                dockOverlayLayer.alpha = progress.coerceIn(0f, 1f)
            }
            onDepthChanged = { depth ->
                dockOverlayLayer.animate().cancel()
                if (depth > 0) {
                    dockOverlayLayer.visibility = View.GONE
                    dockOverlayLayer.alpha = 0f
                } else {
                    sectionHost.animate().cancel()
                    sectionHost.visibility = View.VISIBLE
                    sectionHost.alpha = 1f
                    sectionHost.translationX = 0f
                    dockOverlayLayer.visibility = View.VISIBLE
                    dockOverlayLayer.alpha = 1f
                }
                updateSystemGestureExclusion()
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

        ViewCompat.setOnApplyWindowInsetsListener(rootLayout) { _, insets ->
            val navBars = insets.getInsets(WindowInsetsCompat.Type.navigationBars())
            insetsImeBottomPx = insets.getInsets(WindowInsetsCompat.Type.ime()).bottom
            topInsetPx = 0
            bottomInsetPx = navBars.bottom
            leftInsetPx = navBars.left
            rightInsetPx = navBars.right
            applyImeBottomPadding(maxOf(insetsImeBottomPx, measureVisibleImeBottomPx()))
            applyResponsiveMetrics(animated = false)
            insets
        }
        imeGlobalLayoutListener = ViewTreeObserver.OnGlobalLayoutListener {
            val imeBottom = maxOf(insetsImeBottomPx, measureVisibleImeBottomPx())
            applyImeBottomPadding(imeBottom)
        }.also { rootLayout.viewTreeObserver.addOnGlobalLayoutListener(it) }

        BvTheme.addListener(this)
        AccountSession.addMainListener(this)
        BvBackgroundManager.addListener(this)
        BvNetworkMonitor.addListener(this)
        BvDockConfig.addListener(this)
        applyTheme()
        applyResponsiveMetrics(animated = false)

        mainScope.launch {
            val caps = HardwareCodecProbe.probe()
            mePage.updateCodecSummary(caps.summary)
        }

        handleDeepLink(intent)
        selectSection(activeSection, animated = false)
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
        } else if (activeSection == "dynamic" && dynamicPage.onBackPressed()) {
            return
        } else if (activeSection == "search" && searchPage.onHostBackPressed()) {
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
                if (sectionViews.containsKey(sec)) {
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
        if (!sectionViews.containsKey(section)) return
        val oldSection = activeSection
        val oldView = sectionViews[oldSection]
        val nextView = sectionViews[section] ?: return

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
                v.animate().cancel()
                v.alpha = 1f
                v.scaleX = 1f
                v.scaleY = 1f
                v.translationX = 0f
                v.translationY = 0f
                v.visibility = if (id == section) View.VISIBLE else View.GONE
            }
        } else {
            val token = ++pageTransitionToken
            val order = BvDockConfig.current().orderedIds
            val oldIdx = order.indexOf(oldSection).let { if (it < 0) 0 else it }
            val newIdx = order.indexOf(section).let { if (it < 0) 0 else it }
            val dir = if (newIdx >= oldIdx) 1f else -1f
            val horiz = dockView.effectiveResolvedHorizontal()

            for ((id, v) in sectionViews) {
                if (id != oldSection && id != section) {
                    v.animate().cancel()
                    v.visibility = View.GONE
                    v.alpha = 1f
                    v.scaleX = 1f
                    v.scaleY = 1f
                    v.translationX = 0f
                    v.translationY = 0f
                }
            }

            nextView.animate().cancel()
            nextView.visibility = View.VISIBLE
            nextView.alpha = 0f
            nextView.scaleX = 0.975f
            nextView.scaleY = 0.975f
            nextView.translationX = if (horiz) BvTheme.dpF(40f) * dir else 0f
            nextView.translationY = if (horiz) 0f else BvTheme.dpF(36f) * dir

            nextView.animate()
                .alpha(1f)
                .scaleX(1f)
                .scaleY(1f)
                .translationX(0f)
                .translationY(0f)
                .setDuration(380L)
                .setInterpolator(SPRING_CRITICALLY_DAMPED)
                .start()

            oldView.animate().cancel()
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
                    }
                }
                .start()
        }

        when (section) {
            "home" -> homePage.ensureLoaded()
            "popular" -> popularPage.ensureLoaded()
            "dynamic" -> dynamicPage.ensureLoaded()
            "search" -> searchPage.ensureLoaded()
        }
        BvGlassBackdropCoordinator.invalidateAll()
    }

    private fun reselectSection(section: String) {
        when (section) {
            "home" -> homePage.scrollToTopAndRefresh()
            "popular" -> popularPage.scrollToTopAndRefresh()
            "dynamic" -> dynamicPage.onAccountChanged()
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

    private fun openVideo(card: VideoCardItem) {
        if (openingVideo) return
        openingVideo = true
        navHost.removeAllMatching { it is VideoDetailPage }
        val page = VideoDetailPage(
            context = this,
            initialCard = card,
            topInsetPx = topInsetPx,
            bottomInsetPx = bottomInsetPx,
            onBack = { navHost.pop(animated = true) },
            onOpenVideo = { next -> openVideo(next) },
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

    private fun openDynamicDetail(item: DynamicItem) {
        val page = DynamicDetailPanel(
            context = this,
            initialItem = item,
            onBack = { navHost.pop(animated = true) },
            onOpenVideo = { card -> openVideo(card) },
            onOpenUserSpace = { mid -> openUserSpace(mid) },
            onSearchWord = { kw -> openSearchPushed(kw) },
            onOpenUrl = { openRawLink(it) },
        )
        page.applyInsets(topInsetPx)
        navHost.push(page, animated = true)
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
                homePage.refreshIfStaleFromBackground(elapsedMs)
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

    @Suppress("DEPRECATION")
    private fun applyImmersiveStatusBar() {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN)
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        controller.hide(WindowInsetsCompat.Type.statusBars())
        window.decorView.systemUiVisibility = (
            View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                or View.SYSTEM_UI_FLAG_FULLSCREEN
                or View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
            )
    }

    override fun onResume() {
        super.onResume()
        applyImmersiveStatusBar()
        BvThemeScheduler.evaluateAndApply()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            applyImmersiveStatusBar()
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
        val railVisibleWidth = if (dockView.isEdgeHidden) BvTheme.dp(18) else BvTheme.dp(if (dockView.isExpanded) 136 else 78)
        val leftDockReserve = if (activeEdge == DockEdge.LEFT) railVisibleWidth else 0
        val rightDockReserve = if (activeEdge == DockEdge.RIGHT) railVisibleWidth else 0

        if (sectionHost.paddingLeft != leftInsetPx || sectionHost.paddingRight != rightInsetPx) {
            sectionHost.setPadding(leftInsetPx, 0, rightInsetPx, 0)
        }
        val gridMetricsChanged = !hasAppliedSectionMetrics ||
            widthDp != lastAppliedWidthDp ||
            topReserve != lastAppliedTopReserve ||
            bottomReserve != lastAppliedBottomReserve
        val insetMetricsChanged = !hasAppliedSectionMetrics ||
            topReserve != lastAppliedTopReserve ||
            bottomReserve != lastAppliedBottomReserve
        val meMetricsChanged = insetMetricsChanged ||
            leftDockReserve != lastAppliedLeftDockReserve ||
            rightDockReserve != lastAppliedRightDockReserve

        if (gridMetricsChanged) {
            homePage.updateGridWidth(widthDp, bottomReserve, topReserve)
            popularPage.updateGridWidth(widthDp, bottomReserve, topReserve)
            searchPage.updateGridWidth(widthDp, bottomReserve, topReserve)
        }
        if (insetMetricsChanged) {
            dynamicPage.updateInsets(topReserve, bottomReserve)
        }
        if (meMetricsChanged) {
            mePage.updateInsets(topReserve, bottomReserve, leftDockReserve, rightDockReserve)
        }
        hasAppliedSectionMetrics = true
        lastAppliedWidthDp = widthDp
        lastAppliedTopReserve = topReserve
        lastAppliedBottomReserve = bottomReserve
        lastAppliedLeftDockReserve = leftDockReserve
        lastAppliedRightDockReserve = rightDockReserve

        val topPage = navHost.topView()
        when (topPage) {
            is VideoDetailPage -> topPage.updateLayoutMetrics(widthDp, topInsetPx, bottomInsetPx)
            is UserSpacePage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is HistoryPage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is WatchLaterPage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is FavoritesPage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is AccountManagerPage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is DynamicDetailPanel -> topPage.applyInsets(topInsetPx)
            is ThemeSchedulePage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is DiagnosticsPage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
            is SettingsPage -> topPage.applyInsets(topInsetPx, bottomInsetPx)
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
        homePage.scrollToTopAndRefresh()
        popularPage.scrollToTopAndRefresh()
        dynamicPage.onAccountChanged()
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

    override fun onBackgroundChanged() {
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
        rootLayout.setBackgroundColor(BvTheme.color(ColorRole.Background))
        BvBackgroundManager.applyToView(backgroundImage)
        WindowCompat.getInsetsController(window, rootLayout).apply {
            isAppearanceLightStatusBars = !BvTheme.isDark
            isAppearanceLightNavigationBars = !BvTheme.isDark
        }
        BvTheme.applyText(offlineBanner, TextRole.Meta, ColorRole.OnAccent)
        offlineBanner.background = BvComponents.roundedBg(ColorRole.Danger, 16f)
        dockView.applyTheme()
        homePage.applyTheme()
        popularPage.applyTheme()
        dynamicPage.applyTheme()
        searchPage.applyTheme()
        mePage.applyTheme()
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

    private fun applyImeBottomPadding(imeBottom: Int) {
        val clamped = imeBottom.coerceAtLeast(0)
        BvImeVisibilityBridge.notifyChanged(clamped > BvTheme.dp(80))
        if (clamped == currentImeBottomPx) return
        currentImeBottomPx = clamped
        rootLayout.setPadding(0, 0, 0, clamped)
    }

    override fun onDestroy() {
        dockLayoutAnimator?.cancel()
        dockMorphAnimator?.cancel()
        dockSnapPreviewAnim?.cancel()
        imeGlobalLayoutListener?.let { listener ->
            if (rootLayout.viewTreeObserver.isAlive) {
                rootLayout.viewTreeObserver.removeOnGlobalLayoutListener(listener)
            }
        }
        imeGlobalLayoutListener = null
        BvTheme.removeListener(this)
        AccountSession.removeMainListener(this)
        BvBackgroundManager.removeListener(this)
        BvNetworkMonitor.removeListener(this)
        BvDockConfig.removeListener(this)
        mainScope.cancel()
        navHost.popAllImmediate()
        super.onDestroy()
    }
}
