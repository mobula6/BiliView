package com.dsh.bilinative.ui.space

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.text.TextUtils
import android.view.Gravity
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.animation.PathInterpolator
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.graphics.ColorUtils
import androidx.recyclerview.widget.GridLayoutManager
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.dsh.bilinative.R
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.AccountsSnapshot
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.DynamicItem
import com.dsh.bilinative.core.SpaceProfile
import com.dsh.bilinative.core.VideoCardItem
import com.dsh.bilinative.net.BvEndpoints
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.account.QrLoginDialog
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.BvFilterPillBar
import com.dsh.bilinative.ui.common.BvSwipeRefreshLayout
import com.dsh.bilinative.ui.common.InlineExpandHandleBar
import com.dsh.bilinative.ui.common.PanelContentView
import com.dsh.bilinative.ui.common.PanelNavigationHost
import com.dsh.bilinative.ui.common.PopInterceptable
import com.dsh.bilinative.ui.common.StateOverlayView
import com.dsh.bilinative.ui.feed.VideoCardView
import com.dsh.bilinative.ui.personal.DynamicCardView
import com.dsh.bilinative.ui.personal.DynamicDetailPanel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * 1:1 port of iOS `BNUserSpaceViewController`:
 * - Single merged collapsible `profileCard` (86dp -> 48dp sticky bar on scroll, avatar 56->28dp,
 *   34/32dp circular `ControlFill` back & `ic_fullscreen_18` expand buttons, 1px hairline)
 * - Pink VIP name (`AccentText`), `BvTheme.loadSoftenedLevelBadge`, `获赞` stat, rotating `ic_chevron_down_14`,
 *   UID copy chip + MCN/verify/sign disclosure; hidden `followBtn` on own space; optimistic follower +/-1 + rollback
 * - Dual-column when `(!inlineMode || inlineExpandedFullscreen) && W >= 760dp && W >= H`,
 *   auto-adapting to `VideosOnly` / `DynamicsOnly` when one side is empty; 30dp `3x14dp` pink-bar headers;
 *   tapping a dynamic in dual-column pushes `DynamicDetailPanel` inline in right `PanelNavigationHost`
 * - Single-column `36dp` tabs (`"投稿"` / `"动态"`) with `24x2.5dp` pink indicator + horizontal swipe-pan gesture
 * - `"搜索投稿"` box + `BvFilterPillBar` (`最新发布`/`最多播放`/`最多收藏`) + responsive video grid +
 *   `SwipeRefreshLayout` + non-video dynamic filter with backfill
 */
class UserSpacePage(
    context: Context,
    private val mid: Long,
    private val initialName: String = "",
    private val initialAvatar: String = "",
    private val onBack: () -> Unit,
    private val onOpenVideo: (VideoCardItem) -> Unit,
    private val onOpenUserSpace: (Long) -> Unit,
    private val onOpenDynamicDetail: (DynamicItem) -> Unit,
    private val inlineMode: Boolean = false,
    private val onExpandFullscreen: ((UserSpacePage) -> Unit)? = null,
    private val imageViewerHostProvider: (() -> ViewGroup?)? = null,
    private val isInlineImageViewer: (() -> Boolean)? = null,
) : FrameLayout(context),
    PopInterceptable,
    PanelContentView,
    BvTheme.ThemeListener,
    BvBackgroundManager.Listener,
    AccountSession.MainAccountListener {

    private enum class DualAdaptation { SPLIT, VIDEOS_ONLY, DYNAMICS_ONLY }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val onePx = maxOf(1, (resources.displayMetrics.density / 2f).roundToInt()).coerceAtLeast(1)
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop

    // Merged collapsible profile card
    private val profileCard = LinearLayout(context)
    private val inlineHandleBar = InlineExpandHandleBar(context)
    private val profileMainArea = FrameLayout(context)
    private val backBtnFrame = FrameLayout(context)
    private val backBtnIcon = ImageView(context)
    private val expandBtnFrame = FrameLayout(context)
    private val expandBtnIcon = ImageView(context)
    private val avatarBox = FrameLayout(context)
    private val avatarInitial = TextView(context)
    private val avatarView = ImageView(context)
    private val nameView = TextView(context)
    private val levelBadge = ImageView(context)
    private val statsLabel = TextView(context)
    private val detailToggle = LinearLayout(context)
    private val detailToggleLabel = TextView(context)
    private val detailToggleChevron = ImageView(context)
    private val followBtn = TextView(context)
    private val disclosureBox = LinearLayout(context)
    private val verifyLabel = TextView(context)
    private val signLabel = TextView(context)
    private val uidMcnRow = LinearLayout(context)
    private val uidChip = TextView(context)
    private val mcnLabel = TextView(context)
    private val profileHairline = View(context)

    // Single-column 36dp tab bar
    private val tabBar = FrameLayout(context)
    private val tabRow = LinearLayout(context)
    private val tabVideos = TextView(context)
    private val tabDynamics = TextView(context)
    private val tabIndicator = View(context)
    private val tabHairline = View(context)

    // Content area & columns
    private val bodyHost = FrameLayout(context)
    private val videoColumnView = LinearLayout(context)
    private val videoHeaderContainer = LinearLayout(context)
    private val videoColHeader = LinearLayout(context)
    private val videoHeaderBar = View(context)
    private val videoHeaderTitle = TextView(context)
    private val videoHeaderCount = TextView(context)
    private val videoToolbar = LinearLayout(context)
    private val searchBox = LinearLayout(context)
    private val searchIcon = ImageView(context)
    private val searchInput = EditText(context)
    private val sortBar = BvFilterPillBar(context)
    private val videoSwipe = BvSwipeRefreshLayout(context)
    private val videosBox = FrameLayout(context)
    private val videosRecycler = RecyclerView(context)
    private val videosOverlay = StateOverlayView(context)

    private val columnDivider = View(context)

    private val rightPanelNav = PanelNavigationHost(context)
    private val dynamicRootView = LinearLayout(context)
    private val dynamicColHeader = LinearLayout(context)
    private val dynamicHeaderBar = View(context)
    private val dynamicHeaderTitle = TextView(context)
    private val dynamicSwipe = BvSwipeRefreshLayout(context)
    private val dynamicsBox = FrameLayout(context)
    private val dynamicsRecycler = RecyclerView(context)
    private val dynamicsOverlay = StateOverlayView(context)

    private var profile: SpaceProfile? = null
    private var detailsExpanded = false
    private var followPending = false
    private var selectedTabIndex = 0
    private var dualColumnMode = false
    private var dualAdaptation = DualAdaptation.SPLIT
    private var inlineExpandedFullscreen = false

    private var collapseProgress = 0f
    private var videoScrollY = 0
    private var dynamicScrollY = 0

    private var topInsetPx = 0
    private var bottomInsetPx = 0

    private var videoPage = 1
    private var videoOrder = "pubdate"
    private var videoKeyword = ""
    private var videosHasMore = true
    private var videosLoading = false
    private var videosLoadedOnce = false
    private var videoTotalCount = 0
    private var videoGen = 0
    private var videoJob: Job? = null

    private var dynOffset = ""
    private var dynHasMore = true
    private var dynLoading = false
    private var dynamicLoadedOnce = false
    private var dynGen = 0
    private var dynAutoBackfillLeft = 3
    private var dynJob: Job? = null

    private val videos = ArrayList<VideoCardItem>()
    private val dynamics = ArrayList<DynamicItem>()
    private val videosAdapter = VideosAdapter()
    private val dynamicsAdapter = DynamicsAdapter()
    private val videosGrid = GridLayoutManager(context, 2)

    // Single-column horizontal swipe-pan state
    private var swipingTabs = false
    private var downX = 0f
    private var downY = 0f
    private var swipeOriginTab = 0
    private var velocityTracker: VelocityTracker? = null
    private var tabSwipeAnimator: ValueAnimator? = null
    private var darkGlassOverride = false

    fun setDarkGlassOverride(enabled: Boolean) {
        if (darkGlassOverride == enabled) return
        darkGlassOverride = enabled
        applyTheme()
    }

    init {
        isClickable = true
        val rootCol = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
        }

        buildProfileCard()
        buildTabBar()
        buildBodyColumns()

        rootCol.addView(profileCard, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ))
        rootCol.addView(tabBar, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            dp(32)
        ))
        rootCol.addView(bodyHost, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            0,
            1f
        ))
        addView(rootCol)

        applyInitialPlaceholder()
        applyTheme()
        loadAll()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        BvTheme.addListener(this)
        BvBackgroundManager.addListener(this)
        AccountSession.addMainListener(this)
        applyTheme()
        layoutAllRegions()
    }

    override fun onDetachedFromWindow() {
        BvTheme.removeListener(this)
        BvBackgroundManager.removeListener(this)
        AccountSession.removeMainListener(this)
        super.onDetachedFromWindow()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w > 0 && (w != oldw || h != oldh)) {
            post {
                if (isAttachedToWindow) {
                    layoutAllRegions()
                    requestLayout()
                }
            }
        }
    }

    override fun onThemeChanged(isDark: Boolean) {
        applyTheme()
    }

    override fun onBackgroundChanged() {
        applyTheme()
    }

    override fun onMainAccountChanged(snapshot: AccountsSnapshot) {
        profile?.let { renderProfile(it) }
    }

    override fun onHostThemeChanged() = applyTheme()
    override fun onPanelThemeChanged() = applyTheme()
    override fun panelUniqueKey(): String = "space:$mid"
    override fun onPanelDismissInputs() = hideKeyboard()
    override fun onPanelTeardown() = onHostDestroyed()
    override fun onHostDestroyed() {
        tabSwipeAnimator?.cancel()
        tabSwipeAnimator = null
        velocityTracker?.recycle()
        velocityTracker = null
        videoJob?.cancel()
        dynJob?.cancel()
        rightPanelNav.clearAll()
        scope.cancel()
    }

    override fun canInteractivePopAt(x: Float, y: Float): Boolean {
        if (!dualColumnMode && !inlineExpandedFullscreen && selectedTabIndex == 1) return false
        if (rightPanelNav.topView() !== dynamicRootView && x > width * 0.45f) return false
        return true
    }

    fun isScrolledToTop(): Boolean {
        if (dualColumnMode) {
            val topRight = rightPanelNav.topView()
            val rightTop = if (topRight is DynamicDetailPanel) topRight.isScrolledToTop() else !dynamicsRecycler.canScrollVertically(-1)
            return !videosRecycler.canScrollVertically(-1) && rightTop
        }
        return if (selectedTabIndex == 0) {
            !videosRecycler.canScrollVertically(-1)
        } else {
            val topRight = rightPanelNav.topView()
            if (topRight is DynamicDetailPanel) topRight.isScrolledToTop()
            else !dynamicsRecycler.canScrollVertically(-1)
        }
    }

    override fun canPanelInteractivePopAt(x: Float, y: Float): Boolean = canInteractivePopAt(x, y)

    override fun onHostBackPressed(): Boolean {
        if (rightPanelNav.pop(animated = true)) return true
        return false
    }

    fun applyInsets(top: Int, bottom: Int) {
        topInsetPx = top
        bottomInsetPx = bottom
        layoutAllRegions()
    }

    fun setInlineExpandedState(expanded: Boolean) {
        if (inlineExpandedFullscreen == expanded) return
        inlineExpandedFullscreen = expanded
        translationY = 0f
        inlineHandleBar.setExpandedState(expanded)
        updateExpandButtonIcon()
        profile?.let { updateStatsLabel(it) }
        applyTheme()
        layoutAllRegions()
    }

    override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
        if (dualColumnMode || inlineExpandedFullscreen || rightPanelNav.topView() !== dynamicRootView) {
            return super.onInterceptTouchEvent(ev)
        }
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                tabSwipeAnimator?.cancel()
                tabSwipeAnimator = null
                downX = ev.x
                downY = ev.y
                swipingTabs = false
                swipeOriginTab = selectedTabIndex
                velocityTracker?.recycle()
                velocityTracker = VelocityTracker.obtain()?.apply { addMovement(ev) }
            }
            MotionEvent.ACTION_MOVE -> {
                velocityTracker?.addMovement(ev)
                if (ev.y < profileCard.bottom) return false
                val dx = ev.x - downX
                val dy = ev.y - downY
                val validDir = (swipeOriginTab == 0 && dx < -touchSlop) || (swipeOriginTab == 1 && dx > touchSlop)
                if (validDir && abs(dx) > abs(dy) * 1.25f) {
                    swipingTabs = true
                    if (!dynamicLoadedOnce && !dynLoading && mid > 0L) {
                        loadDynamics(reset = true)
                    }
                    val w = width.coerceAtLeast(1).toFloat()
                    videoColumnView.visibility = VISIBLE
                    rightPanelNav.visibility = VISIBLE
                    if (swipeOriginTab == 0) {
                        videoColumnView.translationX = 0f
                        rightPanelNav.translationX = w
                    } else {
                        videoColumnView.translationX = -w
                        rightPanelNav.translationX = 0f
                    }
                    return true
                }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                if (!swipingTabs) {
                    velocityTracker?.recycle()
                    velocityTracker = null
                }
            }
        }
        return super.onInterceptTouchEvent(ev)
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (!swipingTabs) return super.onTouchEvent(event)
        val w = width.coerceAtLeast(1).toFloat()
        val dx = event.x - downX
        val progress = if (swipeOriginTab == 0) {
            (-dx / w).coerceIn(0f, 1f)
        } else {
            (dx / w).coerceIn(0f, 1f)
        }
        when (event.actionMasked) {
            MotionEvent.ACTION_MOVE -> {
                velocityTracker?.addMovement(event)
                if (swipeOriginTab == 0) {
                    videoColumnView.translationX = -progress * w
                    rightPanelNav.translationX = (1f - progress) * w
                } else {
                    videoColumnView.translationX = -(1f - progress) * w
                    rightPanelNav.translationX = progress * w
                }
                val startX = tabIndicatorCenterForIndex(swipeOriginTab)
                val endX = tabIndicatorCenterForIndex(if (swipeOriginTab == 0) 1 else 0)
                val cx = startX + (endX - startX) * progress
                tabIndicator.translationX = cx - tabIndicator.width * 0.5f
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                swipingTabs = false
                velocityTracker?.computeCurrentVelocity(1000)
                val vx = velocityTracker?.xVelocity ?: 0f
                velocityTracker?.recycle()
                velocityTracker = null

                val flungToTarget = (swipeOriginTab == 0 && vx < -dp(360)) ||
                    (swipeOriginTab == 1 && vx > dp(360))
                val commit = event.actionMasked != MotionEvent.ACTION_CANCEL &&
                    (progress > 0.25f || flungToTarget)
                val nextTab = if (commit) {
                    if (swipeOriginTab == 0) 1 else 0
                } else {
                    swipeOriginTab
                }
                completeSwipeTabTransition(nextTab, w)
            }
        }
        return true
    }

    private fun completeSwipeTabTransition(targetTab: Int, w: Float) {
        selectedTabIndex = targetTab
        if (targetTab == 1) {
            hideKeyboard()
            if (!dynamicLoadedOnce && !dynLoading && mid > 0L) {
                loadDynamics(reset = true)
            }
        }
        applyTabBarTheme()
        updateCollapseProgressFromScroll(if (targetTab == 0) videoScrollY else dynamicScrollY)

        val startVidTx = videoColumnView.translationX
        val startDynTx = rightPanelNav.translationX
        val endVidTx = if (targetTab == 0) 0f else -w
        val endDynTx = if (targetTab == 1) 0f else w
        val startIndTx = tabIndicator.translationX
        val endIndTx = tabIndicatorCenterForIndex(targetTab) - dp(12).toFloat()

        tabSwipeAnimator?.cancel()
        if (BvTheme.reduceMotion) {
            videoColumnView.translationX = 0f
            rightPanelNav.translationX = 0f
            videoColumnView.visibility = if (targetTab == 0) VISIBLE else GONE
            rightPanelNav.visibility = if (targetTab == 1) VISIBLE else GONE
            tabIndicator.translationX = endIndTx
            return
        }

        val anim = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 260L
            interpolator = PathInterpolator(0.22f, 1f, 0.36f, 1f)
            var cancelled = false
            addUpdateListener { a ->
                val f = a.animatedFraction
                videoColumnView.translationX = startVidTx + (endVidTx - startVidTx) * f
                rightPanelNav.translationX = startDynTx + (endDynTx - startDynTx) * f
                tabIndicator.translationX = startIndTx + (endIndTx - startIndTx) * f
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationCancel(animation: Animator) {
                    cancelled = true
                }
                override fun onAnimationEnd(animation: Animator) {
                    if (tabSwipeAnimator === animation) {
                        tabSwipeAnimator = null
                    }
                    if (!cancelled && !dualColumnMode) {
                        videoColumnView.visibility = if (targetTab == 0) VISIBLE else GONE
                        rightPanelNav.visibility = if (targetTab == 1) VISIBLE else GONE
                        videoColumnView.translationX = 0f
                        rightPanelNav.translationX = 0f
                        tabIndicator.translationX = endIndTx
                    }
                }
            })
        }
        tabSwipeAnimator = anim
        anim.start()
    }

    private fun buildProfileCard() {
        profileCard.orientation = LinearLayout.VERTICAL

        inlineHandleBar.apply {
            visibility = if (inlineMode && onExpandFullscreen != null) VISIBLE else GONE
            onRequestExpand = {
                this@UserSpacePage.translationY = 0f
                if (!inlineExpandedFullscreen) onExpandFullscreen?.invoke(this@UserSpacePage)
            }
            onRequestCollapse = {
                this@UserSpacePage.translationY = 0f
                if (inlineExpandedFullscreen) onExpandFullscreen?.invoke(this@UserSpacePage)
            }
            onRequestDismiss = {
                this@UserSpacePage.translationY = 0f
                onBack()
            }
            onDragDelta = { dy, expanded ->
                this@UserSpacePage.translationY = if (!expanded) {
                    if (dy >= 0f) {
                        dy.coerceAtMost(BvTheme.dpF(140f))
                    } else {
                        val up = (-dy).coerceAtLeast(0f)
                        -(up / (1f + up / BvTheme.dpF(48f))).coerceAtMost(BvTheme.dpF(24f))
                    }
                } else {
                    dy.coerceAtLeast(0f).coerceAtMost(BvTheme.dpF(140f))
                }
            }
            onDragCancel = {
                this@UserSpacePage.animate()
                    .translationY(0f)
                    .setDuration(140L)
                    .setInterpolator(android.view.animation.DecelerateInterpolator())
                    .start()
            }
        }
        profileCard.addView(inlineHandleBar, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(18)))

        backBtnFrame.apply {
            clipToOutline = true
            isClickable = true
            isFocusable = true
            setOnClickListener {
                if (!rightPanelNav.pop(animated = true)) {
                    onBack()
                }
            }
        }
        backBtnIcon.setImageResource(R.drawable.ic_chevron_left_20)
        backBtnFrame.addView(backBtnIcon, LayoutParams(dp(18), dp(18), Gravity.CENTER))

        expandBtnFrame.apply {
            clipToOutline = true
            isClickable = true
            isFocusable = true
            visibility = if (inlineMode) VISIBLE else GONE
            setOnClickListener { onExpandFullscreen?.invoke(this@UserSpacePage) }
        }
        updateExpandButtonIcon()
        expandBtnFrame.addView(expandBtnIcon, LayoutParams(dp(18), dp(18), Gravity.CENTER))

        avatarBox.apply {
            clipToOutline = true
            outlineProvider = object : android.view.ViewOutlineProvider() {
                override fun getOutline(view: View, outline: android.graphics.Outline) {
                    outline.setOval(0, 0, view.width, view.height)
                }
            }
        }
        avatarInitial.gravity = Gravity.CENTER
        avatarView.scaleType = ImageView.ScaleType.CENTER_CROP
        avatarBox.addView(avatarInitial, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        avatarBox.addView(avatarView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        nameView.apply {
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        levelBadge.apply {
            scaleType = ImageView.ScaleType.FIT_CENTER
            visibility = GONE
        }
        statsLabel.apply {
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }

        detailToggle.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            isClickable = true
            isFocusable = true
            setOnClickListener {
                detailsExpanded = !detailsExpanded
                updateDetailToggleUi()
                layoutProfileHeader()
            }
        }
        detailToggleLabel.text = "详情"
        detailToggleChevron.setImageResource(R.drawable.ic_chevron_down_14)
        detailToggle.addView(detailToggleLabel)
        detailToggle.addView(detailToggleChevron, LinearLayout.LayoutParams(dp(12), dp(12)).apply {
            marginStart = dp(2)
        })

        followBtn.apply {
            gravity = Gravity.CENTER
            isClickable = true
            isFocusable = true
            setOnClickListener { toggleFollow() }
        }

        profileMainArea.addView(backBtnFrame)
        profileMainArea.addView(expandBtnFrame)
        profileMainArea.addView(avatarBox)
        profileMainArea.addView(nameView)
        profileMainArea.addView(levelBadge)
        profileMainArea.addView(statsLabel)
        profileMainArea.addView(detailToggle)
        profileMainArea.addView(followBtn)
        profileCard.addView(profileMainArea)

        disclosureBox.apply {
            orientation = LinearLayout.VERTICAL
            visibility = GONE
        }
        verifyLabel.apply {
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
            visibility = GONE
        }
        signLabel.apply {
            maxLines = 5
            ellipsize = TextUtils.TruncateAt.END
            visibility = GONE
        }
        uidMcnRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        uidChip.apply {
            text = if (mid > 0L) "UID: $mid" else ""
            gravity = Gravity.CENTER
            setPadding(dp(8), dp(2), dp(8), dp(2))
            isClickable = true
            isFocusable = true
            setOnClickListener {
                if (mid > 0L) {
                    val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                    cm?.setPrimaryClip(ClipData.newPlainText("uid", mid.toString()))
                    BvComponents.showToast(this@UserSpacePage, "已复制 UID: $mid")
                }
            }
        }
        mcnLabel.apply {
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            visibility = GONE
        }
        uidMcnRow.addView(uidChip, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, dp(24)))
        uidMcnRow.addView(mcnLabel, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
            marginStart = dp(8)
        })

        disclosureBox.addView(verifyLabel, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply { bottomMargin = dp(4) })
        disclosureBox.addView(signLabel, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply { bottomMargin = dp(6) })
        disclosureBox.addView(uidMcnRow)

        profileCard.addView(disclosureBox)
        profileCard.addView(profileHairline, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, onePx))
    }

    private fun buildTabBar() {
        tabVideos.apply {
            text = "投稿"
            gravity = Gravity.CENTER
            isSingleLine = true
            minWidth = dp(48)
            setPadding(dp(6), 0, dp(6), 0)
            isClickable = true
            isFocusable = true
            setOnClickListener { selectTab(0, animated = true) }
        }
        tabDynamics.apply {
            text = "动态"
            gravity = Gravity.CENTER
            isSingleLine = true
            minWidth = dp(48)
            setPadding(dp(6), 0, dp(6), 0)
            isClickable = true
            isFocusable = true
            setOnClickListener { selectTab(1, animated = true) }
        }
        tabRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(tabVideos, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, dp(29)).apply {
                marginEnd = dp(16)
            })
            addView(tabDynamics, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, dp(29)))
        }
        tabBar.addView(tabRow, FrameLayout.LayoutParams(LayoutParams.WRAP_CONTENT, dp(29), Gravity.START or Gravity.TOP).apply {
            marginStart = dp(16)
        })
        tabBar.addView(tabIndicator, FrameLayout.LayoutParams(dp(24), dp(3), Gravity.BOTTOM or Gravity.START).apply {
            bottomMargin = dp(1)
        })
        tabBar.addView(tabHairline, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, onePx, Gravity.BOTTOM))
    }

    private fun buildBodyColumns() {
        // Left: Videos column (colHeader + toolbar scroll away inside RecyclerView header)
        videoColumnView.orientation = LinearLayout.VERTICAL
        videoHeaderContainer.apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = RecyclerView.LayoutParams(
                RecyclerView.LayoutParams.MATCH_PARENT,
                RecyclerView.LayoutParams.WRAP_CONTENT
            )
            addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
                updateVideosOverlayTopOffset()
            }
        }

        videoColHeader.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            visibility = GONE
        }
        videoHeaderTitle.text = "投稿视频"
        videoColHeader.addView(videoHeaderBar, LinearLayout.LayoutParams(dp(3), dp(14)).apply { marginEnd = dp(8) })
        videoColHeader.addView(videoHeaderTitle)
        videoColHeader.addView(videoHeaderCount, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply { marginStart = dp(8) })
        videoHeaderContainer.addView(videoColHeader, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            dp(30)
        ).apply {
            marginStart = dp(6)
            marginEnd = dp(6)
            topMargin = dp(4)
        })

        // Toolbar: "搜索投稿" + BvFilterPillBar
        videoToolbar.orientation = LinearLayout.HORIZONTAL
        videoToolbar.gravity = Gravity.CENTER_VERTICAL

        searchBox.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(10), 0, dp(10), 0)
        }
        searchIcon.setImageResource(R.drawable.ic_search_16)
        searchInput.apply {
            hint = "搜索投稿"
            background = null
            setSingleLine(true)
            imeOptions = EditorInfo.IME_ACTION_SEARCH
            setOnEditorActionListener { _, actionId, _ ->
                if (actionId == EditorInfo.IME_ACTION_SEARCH || actionId == EditorInfo.IME_ACTION_DONE) {
                    val q = text?.toString()?.trim().orEmpty()
                    hideKeyboard()
                    if (q != videoKeyword) {
                        videoKeyword = q
                        loadVideos(reset = true)
                    }
                    true
                } else {
                    false
                }
            }
        }
        searchBox.addView(searchIcon, LinearLayout.LayoutParams(dp(15), dp(15)).apply { marginEnd = dp(6) })
        searchBox.addView(searchInput, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f))

        sortBar.apply {
            setTitles(listOf("最新发布", "最多播放", "最多收藏"))
            onSelectionChanged = { idx ->
                val nextOrder = when (idx) {
                    1 -> "click"
                    2 -> "stow"
                    else -> "pubdate"
                }
                if (nextOrder != videoOrder) {
                    videoOrder = nextOrder
                    loadVideos(reset = true)
                }
            }
        }

        videoToolbar.addView(searchBox, LinearLayout.LayoutParams(dp(200), dp(36)).apply {
            marginEnd = dp(10)
        })
        videoToolbar.addView(sortBar, LinearLayout.LayoutParams(0, dp(36), 1f))
        videoHeaderContainer.addView(videoToolbar, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            marginStart = dp(6)
            marginEnd = dp(6)
            topMargin = dp(4)
            bottomMargin = dp(6)
        })

        videosGrid.spanSizeLookup = object : GridLayoutManager.SpanSizeLookup() {
            override fun getSpanSize(position: Int): Int {
                return if (position == 0) videosGrid.spanCount else 1
            }
        }
        videosRecycler.apply {
            layoutManager = videosGrid
            adapter = videosAdapter
            clipToPadding = false
            isVerticalScrollBarEnabled = false
            descendantFocusability = ViewGroup.FOCUS_AFTER_DESCENDANTS
            setPadding(dp(10), dp(4), dp(10), dp(24))
            addOnScrollListener(object : RecyclerView.OnScrollListener() {
                override fun onScrolled(rv: RecyclerView, dx: Int, dy: Int) {
                    videoScrollY = (videoScrollY + dy).coerceAtLeast(0)
                    updateCollapseProgressFromScroll(videoScrollY)
                    val last = videosGrid.findLastVisibleItemPosition()
                    if (videosHasMore && !videosLoading && last >= videos.size - 5) {
                        loadVideos(reset = false)
                    }
                }
            })
        }
        videoSwipe.isEnabled = !inlineMode
        videoSwipe.setOnRefreshListener { loadVideos(reset = true) }
        videosBox.addView(videosRecycler, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        videosBox.addView(videosOverlay, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        videoSwipe.addView(videosBox, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        videoColumnView.addView(videoSwipe, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f))

        // Right: Dynamics column inside PanelNavigationHost
        dynamicRootView.orientation = LinearLayout.VERTICAL
        dynamicColHeader.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            visibility = GONE
        }
        dynamicHeaderTitle.text = "动态"
        dynamicColHeader.addView(dynamicHeaderBar, LinearLayout.LayoutParams(dp(3), dp(14)).apply { marginEnd = dp(8) })
        dynamicColHeader.addView(dynamicHeaderTitle)
        dynamicRootView.addView(dynamicColHeader, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            dp(30)
        ).apply {
            marginStart = dp(BvTheme.Space.S16)
            marginEnd = dp(BvTheme.Space.S16)
            topMargin = dp(4)
            bottomMargin = dp(4)
        })

        val dynLm = LinearLayoutManager(context)
        dynamicsRecycler.apply {
            layoutManager = dynLm
            adapter = dynamicsAdapter
            clipToPadding = false
            isVerticalScrollBarEnabled = false
            setPadding(dp(12), dp(4), dp(12), dp(24))
            addOnScrollListener(object : RecyclerView.OnScrollListener() {
                override fun onScrolled(rv: RecyclerView, dx: Int, dy: Int) {
                    dynamicScrollY = (dynamicScrollY + dy).coerceAtLeast(0)
                    updateCollapseProgressFromScroll(dynamicScrollY)
                    val last = dynLm.findLastVisibleItemPosition()
                    if (dynHasMore && !dynLoading && last >= dynamics.size - 4) {
                        loadDynamics(reset = false)
                    }
                }
            })
        }
        dynamicSwipe.isEnabled = !inlineMode
        dynamicSwipe.setOnRefreshListener { loadDynamics(reset = true) }
        dynamicsBox.addView(dynamicsRecycler, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        dynamicsBox.addView(dynamicsOverlay, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        dynamicSwipe.addView(dynamicsBox, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        dynamicRootView.addView(dynamicSwipe, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f))

        rightPanelNav.setRoot(dynamicRootView, uniqueKey = "space_dyn_root:$mid")
        rightPanelNav.setSurfaceCardStyle(false)

        bodyHost.addView(videoColumnView)
        bodyHost.addView(columnDivider)
        bodyHost.addView(rightPanelNav)
    }

    private fun applyInitialPlaceholder() {
        val display = initialName.ifBlank { if (mid > 0) "UID $mid" else "用户空间" }
        nameView.text = display
        avatarInitial.text = display.take(1)
        if (initialAvatar.isNotBlank()) {
            BvImageLoader.loadAvatar(avatarView, initialAvatar)
            avatarInitial.visibility = GONE
        }
        followBtn.visibility = if (mid > 0L && AccountSession.mainMid() == mid) GONE else VISIBLE
    }

    private fun updateCollapseProgressFromScroll(scrollY: Int) {
        val travel = dp(52).toFloat()
        val p = (scrollY / travel).coerceIn(0f, 1f)
        if (abs(p - collapseProgress) > 0.02f) {
            collapseProgress = p
            layoutProfileHeader()
        }
    }

    private fun layoutAllRegions() {
        val w = width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels
        val h = height.takeIf { it > 0 } ?: resources.displayMetrics.heightPixels

        val wDp = (w / resources.displayMetrics.density).roundToInt()
        val nextDual = (!inlineMode || inlineExpandedFullscreen) && (
            (w >= dp(760) && w >= h) ||
                (com.dsh.bilinative.ui.player.BvPlaybackSettings.isFoldableTabletModeActive(wDp) && wDp >= 640)
            )
        dualColumnMode = nextDual
        dualAdaptation = if (!nextDual) {
            DualAdaptation.SPLIT
        } else {
            val noVideos = videosLoadedOnce && !videosLoading && videos.isEmpty() && videoKeyword.isBlank() && videoOrder == "pubdate"
            val noDyn = dynamicLoadedOnce && !dynLoading && dynamics.isEmpty()
            when {
                noVideos && dynamics.isNotEmpty() -> DualAdaptation.DYNAMICS_ONLY
                noDyn && videos.isNotEmpty() -> DualAdaptation.VIDEOS_ONLY
                else -> DualAdaptation.SPLIT
            }
        }

        if (nextDual && !dynamicLoadedOnce && !dynLoading && mid > 0L) {
            loadDynamics(reset = true)
        }

        tabBar.visibility = if (nextDual) GONE else VISIBLE
        videoColHeader.visibility = if (nextDual && dualAdaptation != DualAdaptation.DYNAMICS_ONLY) VISIBLE else GONE
        dynamicColHeader.visibility = if (nextDual && dualAdaptation != DualAdaptation.VIDEOS_ONLY) VISIBLE else GONE

        val bodyW = w.coerceAtLeast(1)
        val showVideo = if (nextDual) dualAdaptation != DualAdaptation.DYNAMICS_ONLY else selectedTabIndex == 0
        val showDyn = if (nextDual) dualAdaptation != DualAdaptation.VIDEOS_ONLY else selectedTabIndex == 1
        val showDiv = nextDual && showVideo && showDyn

        videoColumnView.visibility = if (showVideo) VISIBLE else GONE
        rightPanelNav.visibility = if (showDyn) VISIBLE else GONE
        columnDivider.visibility = if (showDiv) VISIBLE else GONE

        if (nextDual) {
            when (dualAdaptation) {
                DualAdaptation.SPLIT -> {
                    val leftW = (bodyW * 0.54f).roundToInt()
                    val rightW = (bodyW - leftW - onePx).coerceAtLeast(1)
                    videoColumnView.layoutParams = LayoutParams(leftW, LayoutParams.MATCH_PARENT, Gravity.START)
                    columnDivider.layoutParams = LayoutParams(onePx, LayoutParams.MATCH_PARENT, Gravity.START).apply {
                        marginStart = leftW
                    }
                    rightPanelNav.layoutParams = LayoutParams(rightW, LayoutParams.MATCH_PARENT, Gravity.START).apply {
                        marginStart = leftW + onePx
                    }
                    updateVideoSpanCount(leftW)
                }
                DualAdaptation.VIDEOS_ONLY -> {
                    videoColumnView.layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
                    updateVideoSpanCount(bodyW)
                }
                DualAdaptation.DYNAMICS_ONLY -> {
                    rightPanelNav.layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
                }
            }
        } else {
            videoColumnView.layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
            rightPanelNav.layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
            updateVideoSpanCount(bodyW)
            updateTabIndicatorPosition()
        }

        // Toolbar responsive (compact below 480dp stacks search & pills)
        val videoColW = if (nextDual && dualAdaptation == DualAdaptation.SPLIT) (bodyW * 0.54f).roundToInt() else bodyW
        val compactToolbar = videoColW < dp(480)
        if (compactToolbar && videoToolbar.orientation == LinearLayout.HORIZONTAL) {
            videoToolbar.orientation = LinearLayout.VERTICAL
            searchBox.layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(36)).apply {
                bottomMargin = dp(8)
            }
            sortBar.layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(36))
        } else if (!compactToolbar && videoToolbar.orientation == LinearLayout.VERTICAL) {
            videoToolbar.orientation = LinearLayout.HORIZONTAL
            searchBox.layoutParams = LinearLayout.LayoutParams(dp(200), dp(36)).apply {
                marginEnd = dp(10)
            }
            sortBar.layoutParams = LinearLayout.LayoutParams(0, dp(36), 1f)
        }

        videosRecycler.setPadding(dp(10), dp(4), dp(10), bottomInsetPx + dp(24))
        dynamicsRecycler.setPadding(dp(12), dp(4), dp(12), bottomInsetPx + dp(24))

        layoutProfileHeader()
    }

    private fun updateVideosOverlayTopOffset() {
        val h = videoHeaderContainer.height.takeIf { it > 0 } ?: dp(56)
        val lp = videosOverlay.layoutParams as? FrameLayout.LayoutParams ?: return
        if (lp.topMargin != h) {
            lp.topMargin = h
            videosOverlay.layoutParams = lp
        }
    }

    private fun layoutProfileHeader() {
        val w = (width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels).coerceAtLeast(dp(240))
        val p = collapseProgress
        val splitCompact = inlineMode && !inlineExpandedFullscreen
        val expandedPadTop = when {
            splitCompact -> dp(4)
            inlineMode -> topInsetPx
            else -> topInsetPx + dp(4)
        }
        val collapsedPadTop = when {
            splitCompact -> dp(2)
            inlineMode -> topInsetPx
            else -> topInsetPx + dp(2)
        }
        val padTop = (expandedPadTop + (collapsedPadTop - expandedPadTop) * p).roundToInt()
        profileCard.setPadding(0, padTop, 0, 0)

        profileHairline.visibility = if (dualColumnMode) VISIBLE else GONE
        profileHairline.alpha = if (dualColumnMode) (p * 0.55f).coerceIn(0f, 0.55f) else 0f
        tabHairline.alpha = (p * 0.45f).coerceIn(0f, 0.45f)

        val padX = if (splitCompact) dp(12) else dp(16)
        val backSide = if (splitCompact) dp((30f - 2f * p).roundToInt()) else dp((32f - 4f * p).roundToInt())
        val expandSide = if (splitCompact) dp((30f - 2f * p).roundToInt()) else dp((30f - 2f * p).roundToInt())
        val followH = if (splitCompact) dp((28f - 2f * p).roundToInt()) else dp((30f - 4f * p).roundToInt())
        val avatarStart = if (splitCompact) dp(38) else dp(46)
        val avatarSide = (avatarStart + (dp(26) - avatarStart) * p).roundToInt()

        val collapsedH = dp(40)
        val expandedBaseH = if (splitCompact) dp(72) else dp(68)
        val mainH = (expandedBaseH + (collapsedH - expandedBaseH) * p).roundToInt()
        profileMainArea.layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, mainH)

        val collapsedCenterY = collapsedH / 2
        val rowStartCenterY = dp(22)
        val rowCenterY = (rowStartCenterY + (collapsedCenterY - rowStartCenterY) * p).roundToInt()
        var rightCursor = w - padX

        if (inlineMode) {
            expandBtnFrame.visibility = VISIBLE
            val exX = rightCursor - expandSide
            expandBtnFrame.layoutParams = FrameLayout.LayoutParams(expandSide, expandSide).apply {
                leftMargin = exX
                topMargin = rowCenterY - expandSide / 2
            }
            expandBtnFrame.background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(BvTheme.color(ColorRole.ControlFill))
            }
            rightCursor = exX - dp(6)
        } else {
            expandBtnFrame.visibility = GONE
        }

        if (followBtn.visibility == VISIBLE) {
            val followW = if (splitCompact) dp(68) else dp(82)
            val fX = rightCursor - followW
            followBtn.layoutParams = FrameLayout.LayoutParams(followW, followH).apply {
                leftMargin = fX
                topMargin = rowCenterY - followH / 2
            }
            rightCursor = fX - dp(8)
        }

        backBtnFrame.layoutParams = FrameLayout.LayoutParams(backSide, backSide).apply {
            leftMargin = padX
            topMargin = rowCenterY - backSide / 2
        }
        backBtnFrame.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(BvTheme.color(ColorRole.ControlFill))
        }

        val avatarX = padX + backSide + (if (splitCompact) dp(8) else dp((12f - 4f * p).roundToInt()))
        val avatarStartCenterY = dp(32)
        val avatarCenterY = if (splitCompact) rowCenterY else (avatarStartCenterY + (collapsedCenterY - avatarStartCenterY) * p).roundToInt()
        avatarBox.alpha = 1f
        avatarBox.visibility = VISIBLE
        avatarBox.layoutParams = FrameLayout.LayoutParams(avatarSide, avatarSide).apply {
            leftMargin = avatarX
            topMargin = avatarCenterY - avatarSide / 2
        }

        val textX = avatarX + avatarSide + (if (splitCompact) dp(8) else dp((12f - 4f * p).roundToInt()))
        val badgeW = if (levelBadge.visibility == VISIBLE) dp(28) else 0
        val badgeGap = if (badgeW > 0) dp(6) else 0
        val availNameW = (rightCursor - textX - badgeW - badgeGap).coerceAtLeast(dp(40))
        val nameH = dp(24)
        val nameY = if (splitCompact) {
            rowCenterY - nameH / 2
        } else {
            val startNameY = dp(8)
            val endNameY = rowCenterY - nameH / 2
            (startNameY + (endNameY - startNameY) * p).roundToInt()
        }
        nameView.measure(
            MeasureSpec.makeMeasureSpec(availNameW, MeasureSpec.AT_MOST),
            MeasureSpec.makeMeasureSpec(nameH, MeasureSpec.EXACTLY),
        )
        val measuredNameW = minOf(availNameW, nameView.measuredWidth.coerceAtLeast(dp(40)))
        nameView.layoutParams = FrameLayout.LayoutParams(availNameW, nameH).apply {
            leftMargin = textX
            topMargin = nameY
        }

        val detailAlpha = (1f - p * 1.8f).coerceIn(0f, 1f)
        if (levelBadge.visibility == VISIBLE) {
            levelBadge.alpha = detailAlpha
            levelBadge.layoutParams = FrameLayout.LayoutParams(dp(26), dp(14)).apply {
                leftMargin = textX + measuredNameW + badgeGap
                topMargin = nameY + (nameH - dp(14)) / 2
            }
        }

        val statsX = if (splitCompact) padX else textX
        val statsY = dp((38f - 8f * p).roundToInt())
        val toggleW = dp(52)
        val statsW = (w - padX - statsX - toggleW - dp(8)).coerceAtLeast(dp(40))
        statsLabel.alpha = detailAlpha
        statsLabel.visibility = if (detailAlpha > 0.05f) VISIBLE else GONE
        statsLabel.layoutParams = FrameLayout.LayoutParams(statsW, dp(20)).apply {
            leftMargin = statsX
            topMargin = statsY
        }
        detailToggle.alpha = detailAlpha
        detailToggle.visibility = if (detailAlpha > 0.05f) VISIBLE else GONE
        detailToggle.layoutParams = FrameLayout.LayoutParams(toggleW, dp(24)).apply {
            leftMargin = w - padX - toggleW
            topMargin = statsY - dp(2)
        }

        val showDisclosure = detailsExpanded && detailAlpha > 0.1f
        disclosureBox.visibility = if (showDisclosure) VISIBLE else GONE
        disclosureBox.alpha = detailAlpha
        disclosureBox.setPadding(statsX, dp(4), padX, dp(10))
    }

    private var expectedCoverW = 0
    private var expectedCoverH = 0

    private fun updateVideoSpanCount(colWidthPx: Int) {
        val wDp = (colWidthPx / resources.displayMetrics.density).roundToInt()
        val spans = when {
            wDp < 360 -> 1
            wDp < 560 -> 2
            wDp < 840 -> 3
            else -> 4
        }
        val padPx = dp(10) * 2
        val marginPerCard = dp(12) * spans
        val usableW = (colWidthPx - padPx - marginPerCard).coerceAtLeast(160)
        expectedCoverW = usableW / spans
        expectedCoverH = (expectedCoverW * 9f / 16f).toInt().coerceAtLeast(90)
        if (videosGrid.spanCount != spans) {
            videosGrid.spanCount = spans
        }
    }

    private fun selectTab(idx: Int, animated: Boolean) {
        tabSwipeAnimator?.cancel()
        tabSwipeAnimator = null
        selectedTabIndex = if (idx == 1) 1 else 0
        if (selectedTabIndex == 1) hideKeyboard()
        if (!dualColumnMode) {
            videoColumnView.translationX = 0f
            rightPanelNav.translationX = 0f
            videoColumnView.visibility = if (selectedTabIndex == 0) VISIBLE else GONE
            rightPanelNav.visibility = if (selectedTabIndex == 1) VISIBLE else GONE
        }
        applyTabBarTheme()
        updateTabIndicatorPosition(animated)
        updateCollapseProgressFromScroll(if (selectedTabIndex == 0) videoScrollY else dynamicScrollY)
        if (selectedTabIndex == 1 && !dynamicLoadedOnce && !dynLoading && mid > 0L) {
            loadDynamics(reset = true)
        }
    }

    private fun tabIndicatorCenterForIndex(idx: Int): Float {
        val target = if (idx == 1) tabDynamics else tabVideos
        return if (target.width > 0) tabRow.left + target.left + target.width * 0.5f else {
            if (idx == 1) dp(124).toFloat() else dp(48).toFloat()
        }
    }

    private fun updateTabIndicatorPosition(animated: Boolean = false) {
        tabBar.post {
            val cx = tabIndicatorCenterForIndex(selectedTabIndex)
            val tx = cx - dp(12)
            if (animated) {
                tabIndicator.animate().translationX(tx).setDuration(BvTheme.Motion.FADE_MS).start()
            } else {
                tabIndicator.translationX = tx
            }
        }
    }

    private fun updateDetailToggleUi() {
        detailToggleLabel.text = if (detailsExpanded) "收起" else "详情"
        detailToggleChevron.animate()
            .rotation(if (detailsExpanded) 180f else 0f)
            .setDuration(BvTheme.Motion.PRESS_MS)
            .start()
    }

    private fun updateExpandButtonIcon() {
        expandBtnIcon.setImageResource(
            if (inlineExpandedFullscreen) R.drawable.ic_exit_fullscreen_20 else R.drawable.ic_fullscreen_18
        )
    }

    private fun loadAll() {
        loadProfile()
        loadVideos(reset = true)
        if (dualColumnMode || selectedTabIndex == 1 || !dynamicLoadedOnce) {
            loadDynamics(reset = true)
        }
    }

    private fun loadProfile() {
        if (mid <= 0L) return
        scope.launch {
            BiliCore.apiSpaceCardUrl(mid)?.let { url ->
                BvHttpClient.rawGet(url).getOrNull()?.let { body ->
                    val parsed = BiliCore.parseSpaceCard(body)
                    BiliModels.parseSpaceProfile(parsed)?.let { p ->
                        profile = p
                        renderProfile(p)
                    }
                }
            }
            BiliCore.apiSpaceAccInfoUrl(mid)?.let { url ->
                BvHttpClient.rawGet(url).getOrNull()?.let { body ->
                    val parsed = BiliCore.parseSpaceAccInfo(body)
                    BiliModels.parseSpaceProfile(parsed)?.let { p ->
                        val prev = profile
                        val merged = if (prev != null) {
                            p.copy(
                                followers = if (p.followers > 0) p.followers else prev.followers,
                                followingCount = if (p.followingCount > 0) p.followingCount else prev.followingCount,
                                followed = p.followed || prev.followed,
                                videos = if (p.videos > 0) p.videos else prev.videos,
                                likes = if (p.likes > 0) p.likes else prev.likes,
                            )
                        } else p
                        profile = merged
                        renderProfile(merged)
                    }
                }
            }
            BiliCore.apiRelationStatUrl(mid)?.let { statUrl ->
                BvHttpClient.rawGet(statUrl).getOrNull()?.let { statBody ->
                    runCatching {
                        val follower = org.json.JSONObject(statBody).optJSONObject("data")?.optLong("follower", -1L) ?: -1L
                        val p = profile
                        if (follower >= 0L && p != null) {
                            profile = p.copy(followers = follower).also { renderProfile(it) }
                        }
                    }
                }
            }
        }
    }

    private fun updateStatsLabel(p: SpaceProfile) {
        val parts = ArrayList<String>(3)
        parts += "${BvComponents.formatCount(p.followers)} 粉丝"
        if (p.videos > 0) parts += "${p.videos} 投稿"
        if (p.likes > 0L) parts += "${BvComponents.formatCount(p.likes)} 获赞"
        val joiner = if (inlineMode && !inlineExpandedFullscreen) " · " else "  ·  "
        statsLabel.text = parts.joinToString(joiner)
    }

    private fun renderProfile(p: SpaceProfile) {
        val display = p.name.ifBlank { initialName.ifBlank { "UID ${p.mid}" } }
        nameView.text = display
        BvTheme.applyText(
            nameView,
            TextRole.SectionTitle,
            if (p.vipStatus > 0) ColorRole.AccentText else ColorRole.TextPrimary
        )
        avatarInitial.text = display.take(1)
        val avatarUrl = p.avatar.ifBlank { initialAvatar }
        if (avatarUrl.isNotBlank()) {
            BvImageLoader.loadAvatar(avatarView, avatarUrl)
            avatarInitial.visibility = GONE
        }

        if (p.level > 0) {
            val badgeDrawable = BvTheme.loadSoftenedLevelBadge(context, p.level, isSenior = false)
            if (badgeDrawable != null) {
                levelBadge.setImageDrawable(badgeDrawable)
                levelBadge.visibility = VISIBLE
            } else {
                levelBadge.visibility = GONE
            }
        } else {
            levelBadge.visibility = GONE
        }

        updateStatsLabel(p)

        verifyLabel.text = p.verify
        verifyLabel.visibility = if (p.verify.isNotBlank()) VISIBLE else GONE
        signLabel.text = p.sign
        signLabel.visibility = if (p.sign.isNotBlank()) VISIBLE else GONE
        uidChip.text = "UID: ${p.mid}"
        mcnLabel.text = if (p.mcnName.isNotBlank()) "所属机构: ${p.mcnName}" else ""
        mcnLabel.visibility = if (p.mcnName.isNotBlank()) VISIBLE else GONE

        val isOwnSpace = p.mid > 0L && AccountSession.mainMid() == p.mid
        followBtn.visibility = if (isOwnSpace) GONE else VISIBLE
        updateFollowButtonStyle(p.followed)
        layoutProfileHeader()
    }

    private fun updateFollowButtonStyle(followed: Boolean) {
        followBtn.text = if (followed) "已关注" else "+ 关注"
        followBtn.alpha = if (followPending) 0.55f else 1f
        followBtn.background = GradientDrawable().apply {
            cornerRadius = dp(16).toFloat()
            setColor(BvTheme.color(if (followed) ColorRole.ControlFill else ColorRole.Accent))
        }
        BvTheme.applyText(
            followBtn,
            TextRole.Button,
            if (followed) ColorRole.TextSecondary else ColorRole.OnAccent
        )
    }

    private fun toggleFollow() {
        val p = profile ?: return
        if (followPending || p.mid <= 0L || AccountSession.mainMid() == p.mid) return
        if (!AccountSession.isMainLoggedIn()) {
            QrLoginDialog(context, 0).show()
            return
        }
        val prevFollowed = p.followed
        val prevFollowers = p.followers
        val desired = !prevFollowed
        val optimisticFollowers = if (desired) prevFollowers + 1 else (prevFollowers - 1).coerceAtLeast(0L)

        followPending = true
        profile = p.copy(followed = desired, followers = optimisticFollowers)
        renderProfile(profile!!)

        val form = BiliCore.apiFollowBody(p.mid, if (desired) 1 else 2) ?: run {
            followPending = false
            profile = p.copy(followed = prevFollowed, followers = prevFollowers)
            renderProfile(profile!!)
            return
        }

        scope.launch {
            val resp = BvHttpClient.rawPostResponse(BvEndpoints.FOLLOW, form).getOrNull()
            val actionRes = resp?.let { BiliModels.parseActionResult(BiliCore.parseActionResult(it.body)) }
            followPending = false
            if (actionRes?.ok == true) {
                updateFollowButtonStyle(profile?.followed == true)
            } else {
                profile = profile?.copy(followed = prevFollowed, followers = prevFollowers)
                profile?.let { renderProfile(it) }
                val msg = actionRes?.message?.ifBlank { null } ?: "操作失败，请稍后重试"
                BvComponents.showToast(this@UserSpacePage, msg, isError = true)
            }
        }
    }

    private fun loadVideos(reset: Boolean) {
        if (videosLoading && !reset) return
        if (!videosHasMore && !reset) return
        videoJob?.cancel()
        val gen = ++videoGen
        if (reset) {
            videoPage = 1
            videosHasMore = true
            videoScrollY = 0
            updateCollapseProgressFromScroll(0)
            val prevCount = videos.size
            videos.clear()
            if (prevCount > 0) {
                videosAdapter.notifyItemRangeRemoved(1, prevCount)
            }
            if (!videoSwipe.isRefreshing) videosOverlay.showLoading("加载投稿中…")
        }
        videosLoading = true

        videoJob = scope.launch {
            val url = BiliCore.apiSpaceVideosUrl(mid, videoPage, videoOrder, videoKeyword)
            val body = url?.let { BvHttpClient.rawGet(it).getOrNull() }
            if (gen != videoGen) return@launch
            videoSwipe.isRefreshing = false
            videosLoading = false

            val parsedJson = body?.let { BiliCore.parseSpaceVideos(it) }
            val errMsg = if (parsedJson == null) BiliCore.lastError() else ""
            val snap = parsedJson?.let { BiliModels.parseSpaceVideos(it) }
            if (snap == null) {
                if (videos.isEmpty()) {
                    if (!AccountSession.isMainLoggedIn() || errMsg.contains("-352") || errMsg.contains("-412")) {
                        videosOverlay.showState(
                            isError = false,
                            title = "访客风控受限",
                            message = "登录账号后即可查看完整投稿",
                            buttonText = "扫码登录",
                            onAction = { QrLoginDialog(context, 0, onSuccess = { loadAll() }).show() },
                        )
                    } else {
                        videosOverlay.showState(
                            isError = true,
                            title = "投稿加载失败",
                            message = errMsg.ifBlank { "请稍后重试" },
                            buttonText = "重试",
                            onAction = { loadVideos(reset = true) },
                        )
                    }
                }
                return@launch
            }

            videosLoadedOnce = true
            videoPage += 1
            videosHasMore = snap.hasMore
            videoTotalCount = snap.total
            val start = videos.size
            videos.addAll(snap.items)
            videosAdapter.notifyItemRangeInserted(start + 1, snap.items.size)

            tabVideos.text = if (snap.total > 0) "投稿 ${snap.total}" else "投稿"
            updateTabIndicatorPosition(animated = false)
            videoHeaderCount.text = if (snap.total > 0) "${snap.total}" else ""

            if (videos.isEmpty()) {
                videosOverlay.showState(
                    isError = false,
                    title = if (videoKeyword.isNotBlank()) "没有匹配的投稿" else "暂无投稿视频",
                    message = "",
                )
            } else {
                videosOverlay.hideAll()
            }
            layoutAllRegions()
        }
    }

    private fun loadDynamics(reset: Boolean) {
        if (dynLoading && !reset) return
        if (!dynHasMore && !reset) return
        dynJob?.cancel()
        val gen = ++dynGen
        if (reset) {
            dynOffset = ""
            dynHasMore = true
            dynAutoBackfillLeft = 3
            if (selectedTabIndex == 1 || dualColumnMode) {
                dynamicScrollY = 0
                updateCollapseProgressFromScroll(videoScrollY)
            }
            dynamics.clear()
            dynamicsAdapter.notifyDataSetChanged()
            if (!dynamicSwipe.isRefreshing) dynamicsOverlay.showLoading("加载动态中…")
        }
        dynLoading = true

        dynJob = scope.launch {
            val url = BiliCore.apiSpaceDynamicUrl(mid, dynOffset)
            val body = url?.let { BvHttpClient.rawGet(it).getOrNull() }
            if (gen != dynGen) return@launch
            dynamicSwipe.isRefreshing = false
            dynLoading = false

            val parsedJson = body?.let { BiliCore.parseSpaceDynamic(it) }
            val errMsg = if (parsedJson == null) BiliCore.lastError() else ""
            val snap = parsedJson?.let { BiliModels.parseDynamicFeed(it) }
            if (snap == null) {
                if (dynamics.isEmpty()) {
                    if (!AccountSession.isMainLoggedIn() || errMsg.contains("-352") || errMsg.contains("-412")) {
                        dynamicsOverlay.showState(
                            isError = false,
                            title = "访客风控受限",
                            message = "登录账号后即可查看完整动态",
                            buttonText = "扫码登录",
                            onAction = { QrLoginDialog(context, 0, onSuccess = { loadAll() }).show() },
                        )
                    } else {
                        dynamicsOverlay.showState(
                            isError = true,
                            title = "动态加载失败",
                            message = errMsg.ifBlank { "请稍后重试" },
                            buttonText = "重试",
                            onAction = { loadDynamics(reset = true) },
                        )
                    }
                }
                return@launch
            }

            dynamicLoadedOnce = true
            dynOffset = snap.offset
            dynHasMore = snap.hasMore && snap.offset.isNotBlank() && snap.items.isNotEmpty()
            // Non-video dynamics only (video posts live in left/videos column)
            val filtered = snap.items.filter { !(it.kind == "video" && it.video != null) }
            val start = dynamics.size
            dynamics.addAll(filtered)
            if (filtered.isNotEmpty()) {
                dynamicsAdapter.notifyItemRangeInserted(start, filtered.size)
            }

            if (dynamics.isEmpty()) {
                dynamicsOverlay.showState(isError = false, title = "暂无非视频动态", message = "")
            } else {
                dynamicsOverlay.hideAll()
            }

            if (dynamics.size < 4 && dynHasMore && dynAutoBackfillLeft > 0) {
                dynAutoBackfillLeft -= 1
                loadDynamics(reset = false)
            } else {
                layoutAllRegions()
            }
        }
    }

    private fun openDynamicItem(item: DynamicItem) {
        if (dualColumnMode || inlineMode) {
            val detailHostProvider: (() -> ViewGroup?)? = if (inlineMode) {
                imageViewerHostProvider ?: { rightPanelNav }
            } else {
                imageViewerHostProvider
            }
            val detailInlineCheck: (() -> Boolean)? = if (inlineMode) {
                isInlineImageViewer ?: { true }
            } else {
                isInlineImageViewer
            }
            val detail = DynamicDetailPanel(
                context = context,
                initialItem = item,
                onBack = { rightPanelNav.pop(animated = true) },
                onOpenVideo = onOpenVideo,
                onOpenUserSpace = { nextMid -> if (nextMid > 0L && nextMid != mid) onOpenUserSpace(nextMid) },
                onSearchWord = {},
                inlineMode = true,
                onPushReplyPanel = { replyPanel -> rightPanelNav.push(replyPanel) },
                onPopReplyPanel = { rightPanelNav.pop(animated = true) },
                scrollToComments = false,
                imageViewerHostProvider = detailHostProvider,
                isInlineImageViewer = detailInlineCheck,
            )
            detail.applyInsets(0)
            rightPanelNav.push(detail)
        } else {
            onOpenDynamicDetail(item)
        }
    }

    private fun hideKeyboard() {
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
        imm?.hideSoftInputFromWindow(searchInput.windowToken, 0)
        searchInput.clearFocus()
    }

    private fun applyTheme() {
        val dark = darkGlassOverride && inlineMode && !inlineExpandedFullscreen
        val effectiveDark = BvTheme.isDark || dark
        val fullHasWall = !inlineMode && BvBackgroundManager.hasWallpaper()
        when {
            dark -> setBackgroundColor(Color.TRANSPARENT)
            inlineMode -> setBackgroundColor(BvTheme.color(ColorRole.Background))
            else -> BvBackgroundManager.applyOpaquePageBackdrop(this)
        }

        if (dark) {
            profileCard.setBackgroundColor(Color.TRANSPARENT)
        } else if (inlineMode) {
            profileCard.setBackgroundColor(BvTheme.color(ColorRole.Background))
        } else if (fullHasWall) {
            profileCard.setBackgroundColor(Color.TRANSPARENT)
        } else {
            profileCard.setBackgroundColor(BvTheme.color(ColorRole.Background))
        }
        profileCard.elevation = 0f
        inlineHandleBar.setDarkGlassOverride(dark)
        inlineHandleBar.applyTheme()
        profileHairline.setBackgroundColor(Color.TRANSPARENT)

        backBtnIcon.setColorFilter(BvTheme.color(ColorRole.TextPrimary, dark = effectiveDark))
        expandBtnIcon.setColorFilter(BvTheme.color(ColorRole.TextPrimary, dark = effectiveDark))
        avatarBox.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(BvTheme.color(ColorRole.ControlFill, dark = effectiveDark))
            setStroke(onePx, BvTheme.color(ColorRole.CardBorder, dark = effectiveDark))
        }
        BvTheme.applyText(avatarInitial, TextRole.SectionTitle, ColorRole.TextSecondary, darkOverride = dark)

        val vip = (profile?.vipStatus ?: 0) > 0
        BvTheme.applyText(nameView, TextRole.SectionTitle, if (vip) ColorRole.AccentText else ColorRole.TextPrimary, darkOverride = dark)
        BvTheme.applyText(statsLabel, TextRole.Meta, ColorRole.TextTertiary, monospacedDigits = true, darkOverride = dark)
        BvTheme.applyText(detailToggleLabel, TextRole.Meta, ColorRole.TextSecondary, darkOverride = dark)
        detailToggleChevron.setColorFilter(BvTheme.color(ColorRole.TextSecondary, dark = effectiveDark))
        BvTheme.applyText(verifyLabel, TextRole.Micro, ColorRole.AccentText, darkOverride = dark)
        BvTheme.applyText(signLabel, TextRole.Meta, ColorRole.TextSecondary, darkOverride = dark)
        BvTheme.applyText(uidChip, TextRole.Micro, ColorRole.TextSecondary, monospacedDigits = true, darkOverride = dark)
        uidChip.background = GradientDrawable().apply {
            cornerRadius = dp(BvTheme.Radius.CONTROL.toInt()).toFloat()
            setColor(BvTheme.color(ColorRole.ControlFill, dark = effectiveDark))
        }
        BvTheme.applyText(mcnLabel, TextRole.Micro, ColorRole.TextTertiary, darkOverride = dark)
        updateFollowButtonStyle(profile?.followed == true)

        applyTabBarTheme()
        columnDivider.setBackgroundColor(Color.TRANSPARENT)

        videoHeaderBar.background = GradientDrawable().apply {
            cornerRadius = dp(2).toFloat()
            setColor(BvTheme.color(ColorRole.Accent, dark = effectiveDark))
        }
        dynamicHeaderBar.background = GradientDrawable().apply {
            cornerRadius = dp(2).toFloat()
            setColor(BvTheme.color(ColorRole.Accent, dark = effectiveDark))
        }
        BvTheme.applyText(videoHeaderTitle, TextRole.SectionTitle, ColorRole.TextPrimary, darkOverride = dark)
        BvTheme.applyText(videoHeaderCount, TextRole.Meta, ColorRole.TextTertiary, monospacedDigits = true, darkOverride = dark)
        BvTheme.applyText(dynamicHeaderTitle, TextRole.SectionTitle, ColorRole.TextPrimary, darkOverride = dark)

        searchBox.background = GradientDrawable().apply {
            cornerRadius = dp(BvTheme.Radius.CONTROL.toInt()).toFloat()
            setColor(BvTheme.color(ColorRole.ControlFill, dark = effectiveDark))
        }
        searchIcon.setColorFilter(BvTheme.color(ColorRole.TextTertiary, dark = effectiveDark))
        BvTheme.applyText(searchInput, TextRole.Meta, ColorRole.TextPrimary, darkOverride = dark)
        searchInput.setHintTextColor(BvTheme.color(ColorRole.TextTertiary, dark = effectiveDark))
        sortBar.setDarkGlassOverride(dark)
        sortBar.applyTheme()

        videosOverlay.setDarkGlassOverride(dark)
        videosOverlay.applyTheme()
        dynamicsOverlay.setDarkGlassOverride(dark)
        dynamicsOverlay.applyTheme()
        rightPanelNav.applyTheme()
        videosRecycler.recycledViewPool.clear()
        dynamicsRecycler.recycledViewPool.clear()
        videosAdapter.notifyDataSetChanged()
        dynamicsAdapter.notifyDataSetChanged()
        for (i in 0 until dynamicsRecycler.childCount) {
            (dynamicsRecycler.getChildAt(i) as? DynamicCardView)?.syncThemeIfNeeded()
        }
    }

    private fun applyTabBarTheme() {
        val dark = darkGlassOverride && inlineMode && !inlineExpandedFullscreen
        val effectiveDark = BvTheme.isDark || dark
        tabBar.setBackgroundColor(
            when {
                dark -> Color.TRANSPARENT
                inlineMode -> BvTheme.color(ColorRole.Background)
                !inlineMode && BvBackgroundManager.hasWallpaper() -> Color.TRANSPARENT
                else -> BvTheme.color(ColorRole.Background)
            }
        )
        val onVid = selectedTabIndex == 0
        BvTheme.applyText(tabVideos, if (onVid) TextRole.SectionTitle else TextRole.Body, if (onVid) ColorRole.TextPrimary else ColorRole.TextTertiary, darkOverride = dark)
        BvTheme.applyText(tabDynamics, if (!onVid) TextRole.SectionTitle else TextRole.Body, if (!onVid) ColorRole.TextPrimary else ColorRole.TextTertiary, darkOverride = dark)
        tabIndicator.background = GradientDrawable().apply {
            cornerRadius = dp(2).toFloat()
            setColor(BvTheme.color(ColorRole.Accent, dark = effectiveDark))
        }
        tabHairline.setBackgroundColor(Color.TRANSPARENT)
    }

    private fun dp(v: Int): Int = BvTheme.dp(v)

    private inner class VideosAdapter : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        private val typeHeader = 0
        private val typeCard = 1

        override fun getItemCount(): Int = 1 + videos.size

        override fun getItemViewType(position: Int): Int = if (position == 0) typeHeader else typeCard

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            if (viewType == typeHeader) {
                (videoHeaderContainer.parent as? ViewGroup)?.removeView(videoHeaderContainer)
                return object : RecyclerView.ViewHolder(videoHeaderContainer) {}
            }
            val card = VideoCardView(parent.context).apply {
                layoutParams = RecyclerView.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                    val m = dp(6)
                    setMargins(m, m, m, m)
                }
            }
            return object : RecyclerView.ViewHolder(card) {}
        }

        override fun onViewAttachedToWindow(holder: RecyclerView.ViewHolder) {
            super.onViewAttachedToWindow(holder)
            (holder.itemView as? VideoCardView)?.apply {
                setDarkGlassOverride(darkGlassOverride && inlineMode && !inlineExpandedFullscreen)
                syncThemeIfNeeded()
            }
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
            if (position == 0) return
            val card = holder.itemView as VideoCardView
            if (expectedCoverW > 0 && expectedCoverH > 0) {
                card.setExpectedCoverSize(expectedCoverW, expectedCoverH)
            }
            card.setDarkGlassOverride(darkGlassOverride && inlineMode && !inlineExpandedFullscreen)
            card.bind(videos[position - 1], onOpenVideo)
            card.applyTheme()
        }
    }

    private inner class DynamicsAdapter : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        override fun getItemCount(): Int = dynamics.size

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            val view = DynamicCardView(parent.context).apply {
                layoutParams = RecyclerView.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                    bottomMargin = dp(10)
                }
            }
            return object : RecyclerView.ViewHolder(view) {}
        }

        override fun onViewAttachedToWindow(holder: RecyclerView.ViewHolder) {
            super.onViewAttachedToWindow(holder)
            (holder.itemView as? DynamicCardView)?.syncThemeIfNeeded()
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
            val item = dynamics[position]
            val card = holder.itemView as DynamicCardView
            card.bind(
                item = item,
                onAuthorTap = { authorMid -> if (authorMid > 0L && authorMid != mid) onOpenUserSpace(authorMid) },
                onVideoTap = onOpenVideo,
                onOpenDetail = { openDynamicItem(it) },
                onCommentTap = { openDynamicItem(it) },
                imageViewerHostProvider = imageViewerHostProvider,
                isInlineImageViewer = isInlineImageViewer,
            )
            card.applyTheme()
        }
    }
}
