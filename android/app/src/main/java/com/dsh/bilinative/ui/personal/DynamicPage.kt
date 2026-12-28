package com.dsh.bilinative.ui.personal

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.animation.DecelerateInterpolator
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.view.OneShotPreDrawListener
import androidx.recyclerview.widget.GridLayoutManager
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.BvPopularIndexCache
import com.dsh.bilinative.core.DynamicItem
import com.dsh.bilinative.core.VideoCardItem
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvGlassBackdropCoordinator
import com.dsh.bilinative.theme.BvGlassView
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.FastGlassBackdropProvider
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.account.QrLoginDialog
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.FloatingCollapsePill
import com.dsh.bilinative.ui.common.BvSwipeRefreshLayout
import com.dsh.bilinative.ui.common.PanelNavigationHost
import com.dsh.bilinative.ui.common.ProgressiveTopBlurLayout
import com.dsh.bilinative.ui.common.StateOverlayView
import com.dsh.bilinative.ui.feed.VideoCardView
import com.dsh.bilinative.ui.player.BvPlaybackSettings
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * 1:1 port of iOS `BNDynamicViewController`:
 * - Wide (`!(H > W) && W >= 760dp`): 52% left video grid / 48% right feed + 1px divider inset 16dp T/B
 *   with 32dp headers featuring 3x14dp Accent pill bar and no header divider
 * - Compact (`!wideSplit`): 42dp 50/50 "视频" / "动态" segment bar with 28x2.5dp pink underline
 *   and interactive horizontal swipe-pan gesture between the two panes
 */
class DynamicPage(
    context: Context,
    private val onOpenVideo: (VideoCardItem) -> Unit,
    private val onOpenUserSpace: (Long) -> Unit,
    private val onOpenDynamicDetail: (DynamicItem, Boolean) -> Unit = { _, _ -> },
    private val sharedPool: RecyclerView.RecycledViewPool? = null,
    private val onSearchWord: (String) -> Unit = {},
    private val onOpenUrl: ((String) -> Unit)? = null,
) : FrameLayout(context), FastGlassBackdropProvider {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private val mainWrap = FrameLayout(context)

    // Narrow 42dp 50/50 segment bar with rubbery jelly pill indicator
    private val compactTabBar = FrameLayout(context)
    private val compactTabRow = LinearLayout(context)
    private val compactVideoTab = TextView(context)
    private val compactDynTab = TextView(context)
    private val compactIndicator = JellyTabIndicatorView(context)

    private val splitHost = SwipeSplitContainer(context)

    // Left 52%: Video grid column
    private val videoCol = FrameLayout(context)
    private val videoHeaderPillView = BvGlassView(context, radiusDp = 15f)
    private val videoHeaderPillRow = LinearLayout(context)
    private val videoHeaderPill = View(context)
    private val videoHeaderLabel = TextView(context)
    private val videoSwipe = BvSwipeRefreshLayout(context)
    private val videoFrame = FrameLayout(context)
    private val videoTopBlur = ProgressiveTopBlurLayout(context)
    private val videoRecycler = RecyclerView(context)
    private val videoLayoutManager = GridLayoutManager(context, 2)
    private val videoSpacing = GridSpacingDecoration()
    private val videoOverlay = StateOverlayView(context)

    // Right 48%: Dynamic feed + inline detail stack
    private val dynamicNav = PanelNavigationHost(context)
    private val dynRootCol = FrameLayout(context)
    private val dynHeaderPillView = BvGlassView(context, radiusDp = 15f)
    private val dynHeaderPillRow = LinearLayout(context)
    private val dynHeaderPill = View(context)
    private val dynHeaderLabel = TextView(context)
    private val dynSwipe = BvSwipeRefreshLayout(context)
    private val dynFrame = FrameLayout(context)
    private val dynTopBlur = ProgressiveTopBlurLayout(context)
    private val dynRecycler = RecyclerView(context)
    private val dynLayoutManager = LinearLayoutManager(context)
    private val dynOverlay = StateOverlayView(context)
    private val floatingCollapsePill = FloatingCollapsePill(context)

    // Guest CTA
    private val guestCard = LinearLayout(context)
    private val guestTitle = TextView(context)
    private val guestSub = TextView(context)
    private val guestBtn = TextView(context)

    private val allItems = ArrayList<DynamicItem>()
    private val videoEntries = ArrayList<Pair<VideoCardItem, String>>()
    private val feedItems = ArrayList<DynamicItem>()

    private val videoAdapter = VideoGridAdapter()
    private val dynAdapter = DynamicAdapter()

    private var hasMore = false
    private var loading = false
    private var loadedOnce = false
    private var autoBackfillCount = 0
    private var topInsetPx = 0
    private var bottomReservePx = 0
    private var lastTopDockOcclusionPx = 0
    private var lastBottomDockOcclusionPx = 0
    private var lastWidthDp = resources.configuration.screenWidthDp.toFloat()
    private var lastHeightDp = resources.configuration.screenHeightDp.toFloat()
    private var expectedCoverW = 0
    private var expectedCoverH = 0
    private var wideSplit = true
    private var compactTab = 0 // 0=视频, 1=动态
    private var pageOffset = 0f // 0f..1f in compact mode
    private var tabAnimator: ValueAnimator? = null
    private val headerSpring = PathInterpolator(0.22f, 1f, 0.36f, 1f)
    private val gridColumnsListener = BvPlaybackSettings.GridColumnsListener {
        post {
            if (isAttachedToWindow) {
                updateLayoutMetrics(lastWidthDp, lastHeightDp, topInsetPx, bottomReservePx)
            }
        }
    }

    init {
        mainWrap.clipChildren = true
        mainWrap.clipToPadding = true

        // Compact 42dp segment bar
        compactTabBar.clipChildren = false
        compactTabBar.clipToPadding = false
        compactTabRow.orientation = LinearLayout.HORIZONTAL
        compactVideoTab.apply {
            text = "视频"
            gravity = Gravity.CENTER
            BvComponents.applyPressFeedback(this)
            setOnClickListener { selectCompactTab(0, animated = true) }
        }
        compactDynTab.apply {
            text = "动态"
            gravity = Gravity.CENTER
            BvComponents.applyPressFeedback(this)
            setOnClickListener { selectCompactTab(1, animated = true) }
        }
        compactTabRow.addView(compactVideoTab, LinearLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, 1f))
        compactTabRow.addView(compactDynTab, LinearLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, 1f))
        compactTabBar.addView(compactTabRow, LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(42)))

        compactTabBar.addView(
            compactIndicator,
            LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(10), Gravity.BOTTOM),
        )
        compactTabBar.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
            if (!wideSplit) {
                compactIndicator.setTabOffset(pageOffset)
                syncCompactBarForScroll()
            }
        }

        // Left: Videos (full-bleed list + compact floating frosted pill)
        videoSwipe.clipToPadding = false
        videoFrame.clipToPadding = false
        videoSwipe.setOnRefreshListener {
            syncCompactBarForScroll()
            loadFeed(reset = true)
        }
        videoSwipe.setOnChildScrollUpCallback { _, _ -> videoRecycler.canScrollVertically(-1) }
        videoRecycler.apply {
            layoutManager = videoLayoutManager
            adapter = videoAdapter
            if (sharedPool != null) setRecycledViewPool(sharedPool)
            setItemViewCacheSize(6)
            setHasFixedSize(true)
            itemAnimator = null
            clipToPadding = false
            isVerticalScrollBarEnabled = false
            addItemDecoration(videoSpacing)
            addOnScrollListener(object : RecyclerView.OnScrollListener() {
                override fun onScrolled(rv: RecyclerView, dx: Int, dy: Int) {
                    BvGlassBackdropCoordinator.notifyContentScrolled(dy)
                    val offset = exactTopScrollPx(rv)
                    updateHeaderPillForOffset(videoHeaderPillView, offset)
                    syncCompactBarForScroll()
                    if (dy <= 0 || loading || !hasMore) return
                    val last = videoLayoutManager.findLastVisibleItemPosition()
                    if (last >= videoEntries.size - 4) loadFeed(reset = false)
                }

                override fun onScrollStateChanged(rv: RecyclerView, newState: Int) {
                    if (newState == RecyclerView.SCROLL_STATE_IDLE) {
                        syncCompactBarForScroll()
                        BvGlassBackdropCoordinator.notifyScrollIdle()
                    }
                }
            })
        }
        videoTopBlur.attachRecyclerView(videoRecycler)
        videoTopBlur.addView(videoRecycler, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        videoFrame.addView(videoTopBlur, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        videoFrame.addView(videoOverlay, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        videoSwipe.addView(videoFrame, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        videoCol.addView(videoSwipe, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        videoHeaderPillRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        videoHeaderPillRow.addView(
            videoHeaderPill,
            LinearLayout.LayoutParams(BvTheme.dp(3), BvTheme.dp(12)).apply {
                marginEnd = BvTheme.dp(7)
            },
        )
        videoHeaderLabel.apply {
            text = "视频"
            maxLines = 1
        }
        videoHeaderPillRow.addView(videoHeaderLabel, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        videoHeaderPillView.apply {
            setShadowEnabled(false)
            setPadding(BvTheme.dp(12), 0, BvTheme.dp(12), 0)
            addView(videoHeaderPillRow, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.MATCH_PARENT))
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                videoRecycler.smoothScrollToPosition(0)
                updateHeaderPillForOffset(this, 0)
            }
        }
        videoCol.addView(
            videoHeaderPillView,
            LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(30), Gravity.TOP or Gravity.START).apply {
                topMargin = topInsetPx + BvTheme.dp(6)
                marginStart = BvTheme.dp(14)
            },
        )

        // Right: Dynamics (full-bleed list + compact floating frosted pill)
        dynSwipe.clipToPadding = false
        dynFrame.clipToPadding = false
        dynSwipe.setOnRefreshListener {
            syncCompactBarForScroll()
            loadFeed(reset = true)
        }
        dynSwipe.setOnChildScrollUpCallback { _, _ -> dynRecycler.canScrollVertically(-1) }
        dynRecycler.apply {
            layoutManager = dynLayoutManager
            adapter = dynAdapter
            setItemViewCacheSize(6)
            itemAnimator = null
            clipToPadding = false
            isVerticalScrollBarEnabled = false
            addItemDecoration(object : RecyclerView.ItemDecoration() {
                override fun getItemOffsets(outRect: Rect, view: View, parent: RecyclerView, state: RecyclerView.State) {
                    val side = BvTheme.dp(14)
                    outRect.left = side
                    outRect.right = side
                    outRect.top = BvTheme.dp(4)
                    outRect.bottom = BvTheme.dp(8)
                }
            })
            addOnScrollListener(object : RecyclerView.OnScrollListener() {
                override fun onScrolled(rv: RecyclerView, dx: Int, dy: Int) {
                    BvGlassBackdropCoordinator.notifyContentScrolled(dy)
                    floatingCollapsePill.syncForRecyclerView(rv, bottomClearancePx = BvTheme.dp(82))
                    val offset = exactTopScrollPx(rv)
                    updateHeaderPillForOffset(dynHeaderPillView, offset)
                    syncCompactBarForScroll()
                    if (dy <= 0 || loading || !hasMore) return
                    val last = dynLayoutManager.findLastVisibleItemPosition()
                    if (last >= feedItems.size - 3) loadFeed(reset = false)
                }

                override fun onScrollStateChanged(rv: RecyclerView, newState: Int) {
                    if (newState == RecyclerView.SCROLL_STATE_IDLE) {
                        floatingCollapsePill.syncForRecyclerView(rv, bottomClearancePx = BvTheme.dp(82))
                        syncCompactBarForScroll()
                        BvGlassBackdropCoordinator.notifyScrollIdle()
                    }
                }
            })
        }
        dynTopBlur.attachRecyclerView(dynRecycler)
        dynTopBlur.addView(dynRecycler, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        dynFrame.addView(dynTopBlur, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        dynFrame.addView(dynOverlay, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        dynFrame.addView(
            floatingCollapsePill,
            LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply {
                bottomMargin = BvTheme.dp(78)
            },
        )
        dynSwipe.addView(dynFrame, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        dynRootCol.addView(dynSwipe, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        dynHeaderPillRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        dynHeaderPillRow.addView(
            dynHeaderPill,
            LinearLayout.LayoutParams(BvTheme.dp(3), BvTheme.dp(12)).apply {
                marginEnd = BvTheme.dp(7)
            },
        )
        dynHeaderLabel.apply {
            text = "动态"
            maxLines = 1
        }
        dynHeaderPillRow.addView(dynHeaderLabel, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        dynHeaderPillView.apply {
            setShadowEnabled(false)
            setPadding(BvTheme.dp(12), 0, BvTheme.dp(12), 0)
            addView(dynHeaderPillRow, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.MATCH_PARENT))
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                dynRecycler.smoothScrollToPosition(0)
                updateHeaderPillForOffset(this, 0)
            }
        }
        dynRootCol.addView(
            dynHeaderPillView,
            LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(30), Gravity.TOP or Gravity.START).apply {
                topMargin = topInsetPx + BvTheme.dp(6)
                marginStart = BvTheme.dp(14)
            },
        )
        dynamicNav.setRoot(dynRootCol, uniqueKey = "dynamic_root")
        dynamicNav.onStackChanged = { syncCompactBarForScroll() }

        mainWrap.addView(splitHost, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        mainWrap.addView(compactTabBar, LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(42), Gravity.TOP))
        addView(mainWrap, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        // Guest CTA
        guestCard.apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(BvTheme.dp(28), BvTheme.dp(28), BvTheme.dp(28), BvTheme.dp(28))
            visibility = GONE
        }
        guestTitle.text = "关注动态"
        guestCard.addView(guestTitle, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            bottomMargin = BvTheme.dp(8)
        })
        guestSub.apply {
            text = "登录后即可查看关注 UP 主的最新投稿与动态"
            gravity = Gravity.CENTER
        }
        guestCard.addView(guestSub, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            bottomMargin = BvTheme.dp(18)
        })
        guestBtn.apply {
            text = "登录"
            BvComponents.stylePrimaryPill(this)
            setPadding(BvTheme.dp(28), BvTheme.dp(10), BvTheme.dp(28), BvTheme.dp(10))
            setOnClickListener { QrLoginDialog(context, AccountSession.snapshot().mainSlot).show() }
        }
        guestCard.addView(guestBtn, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        addView(guestCard, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER))

        val initW = resources.configuration.screenWidthDp
        val initH = resources.configuration.screenHeightDp
        rebuildLayout(initW.toFloat(), initH.toFloat())
        applyTheme()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w > 0 && h > 0 && (w != oldw || h != oldh)) {
            val d = resources.displayMetrics.density
            post {
                if (isAttachedToWindow) {
                    updateLayoutMetrics(w / d, h / d, topInsetPx, bottomReservePx)
                    requestLayout()
                }
            }
        }
    }

    fun updateInsets(
        topPx: Int,
        bottomPx: Int,
        topDockOcclusionPx: Int = 0,
        bottomDockOcclusionPx: Int = 0,
    ) {
        val d = resources.displayMetrics.density
        val wDp = if (width > 0) width / d else resources.configuration.screenWidthDp.toFloat()
        val hDp = if (height > 0) height / d else resources.configuration.screenHeightDp.toFloat()
        updateLayoutMetrics(wDp, hDp, topPx, bottomPx, topDockOcclusionPx, bottomDockOcclusionPx)
    }

    fun updateLayoutMetrics(
        widthDp: Float,
        heightDp: Float,
        topPx: Int,
        bottomPx: Int,
        topDockOcclusionPx: Int = lastTopDockOcclusionPx,
        bottomDockOcclusionPx: Int = lastBottomDockOcclusionPx,
    ) {
        lastWidthDp = widthDp
        lastHeightDp = heightDp
        topInsetPx = topPx
        bottomReservePx = bottomPx
        lastTopDockOcclusionPx = topDockOcclusionPx
        lastBottomDockOcclusionPx = bottomDockOcclusionPx
        val effectiveTopOcclusion = topDockOcclusionPx + BvTheme.dp(34)
        videoTopBlur.topEdgeOcclusionPx = effectiveTopOcclusion
        videoTopBlur.bottomEdgeOcclusionPx = bottomDockOcclusionPx
        dynTopBlur.topEdgeOcclusionPx = effectiveTopOcclusion
        dynTopBlur.bottomEdgeOcclusionPx = bottomDockOcclusionPx
        rebuildLayout(widthDp, heightDp)
        if (wideSplit) {
            mainWrap.setPadding(0, 0, 0, 0)
            val sidePad = BvTheme.dp(14)
            val headerExtra = BvTheme.dp(42)
            videoRecycler.setPadding(sidePad, topPx + headerExtra, sidePad, bottomPx + BvTheme.dp(16))
            dynRecycler.setPadding(0, topPx + headerExtra, 0, bottomPx + BvTheme.dp(16))
            videoSwipe.setProgressViewOffset(false, topPx + BvTheme.dp(8), topPx + BvTheme.dp(56))
            dynSwipe.setProgressViewOffset(false, topPx + BvTheme.dp(8), topPx + BvTheme.dp(56))
            val pillTop = topPx + BvTheme.dp(6)
            (videoHeaderPillView.layoutParams as? LayoutParams)?.let { lp ->
                if (lp.topMargin != pillTop) {
                    lp.topMargin = pillTop
                    videoHeaderPillView.layoutParams = lp
                }
            }
            (dynHeaderPillView.layoutParams as? LayoutParams)?.let { lp ->
                if (lp.topMargin != pillTop) {
                    lp.topMargin = pillTop
                    dynHeaderPillView.layoutParams = lp
                }
            }
        } else {
            mainWrap.setPadding(0, 0, 0, 0)
            (compactTabBar.layoutParams as? LayoutParams)?.let { lp ->
                if (lp.topMargin != topPx) {
                    lp.topMargin = topPx
                    compactTabBar.layoutParams = lp
                }
            }
            val sidePad = BvTheme.dp(12)
            val barPad = topPx + BvTheme.dp(42)
            videoRecycler.setPadding(sidePad, barPad + BvTheme.dp(6), sidePad, bottomPx + BvTheme.dp(16))
            dynRecycler.setPadding(0, barPad + BvTheme.dp(6), 0, bottomPx + BvTheme.dp(16))
            videoSwipe.setProgressViewOffset(false, barPad + BvTheme.dp(8), barPad + BvTheme.dp(56))
            dynSwipe.setProgressViewOffset(false, barPad + BvTheme.dp(8), barPad + BvTheme.dp(56))
        }
        for (i in 0 until dynamicNav.childCount) {
            val child = dynamicNav.getChildAt(i)
            if (child !== dynRootCol) {
                child.setPadding(0, topPx, 0, 0)
            }
        }
        val customCols = BvPlaybackSettings.dynamicGridColumns
        val cols = if (customCols in 1..2) {
            customCols
        } else {
            when {
                wideSplit -> 2
                widthDp < 520f -> 1
                else -> 2
            }
        }
        val totalW = if (width > 0) width else BvTheme.dp(widthDp.toInt())
        val paneW = if (wideSplit) (totalW * 0.52f).toInt() else totalW
        val sidePad = BvTheme.dp(if (wideSplit) 14 else 12)
        val usableW = (paneW - sidePad * 2 - BvTheme.dp(12) * (cols - 1)).coerceAtLeast(160)
        val cardW = usableW / cols
        val cardH = (cardW * 9f / 16f).toInt().coerceAtLeast(90)
        val coverChanged = expectedCoverW != cardW || expectedCoverH != cardH
        expectedCoverW = cardW
        expectedCoverH = cardH

        val colsChanged = videoLayoutManager.spanCount != cols
        if (colsChanged || coverChanged) {
            videoLayoutManager.spanCount = cols
            videoSpacing.cols = cols
            for (i in 0 until videoRecycler.childCount) {
                (videoRecycler.getChildAt(i) as? VideoCardView)?.setExpectedCoverSize(cardW, cardH)
            }
            videoRecycler.invalidateItemDecorations()
            if (colsChanged && videoEntries.isNotEmpty()) {
                videoAdapter.notifyDataSetChanged()
            }
        }
        for (i in 0 until dynRecycler.childCount) {
            (dynRecycler.getChildAt(i) as? DynamicCardView)?.setConstrainedMaxWidthDp(if (wideSplit) 0 else 820)
        }
        syncCompactBarForScroll()
    }

    private fun exactTopScrollPx(rv: RecyclerView): Int {
        val lm = rv.layoutManager as? LinearLayoutManager
            ?: return rv.computeVerticalScrollOffset().coerceAtLeast(0)
        val firstPos = lm.findFirstVisibleItemPosition()
        if (firstPos == RecyclerView.NO_POSITION) return 0
        if (firstPos > 0) return Int.MAX_VALUE / 2
        val firstView = lm.findViewByPosition(0) ?: return 0
        return (rv.paddingTop - lm.getDecoratedTop(firstView)).coerceAtLeast(0)
    }

    private fun syncCompactBarForScroll() {
        if (wideSplit || guestCard.visibility == VISIBLE || dynamicNav.depth > 1) {
            compactTabBar.visibility = if (wideSplit) GONE else INVISIBLE
            compactTabBar.translationY = 0f
            compactTabRow.alpha = 1f
            compactVideoTab.isClickable = false
            compactDynTab.isClickable = false
            compactIndicator.setScrollProgress(0f, animated = false)
            videoTopBlur.setExternalVisibilityAlpha(1f)
            dynTopBlur.setExternalVisibilityAlpha(1f)
            return
        }
        val barH = compactTabBar.height.takeIf { it > 0 } ?: BvTheme.dp(42)
        val maxHideDist = (topInsetPx + barH).coerceAtLeast(1)
        val vidScroll = exactTopScrollPx(videoRecycler).coerceIn(0, maxHideDist).toFloat()
        val dynScroll = exactTopScrollPx(dynRecycler).coerceIn(0, maxHideDist).toFloat()
        val t = pageOffset.coerceIn(0f, 1f)
        val effectiveScroll = vidScroll + (dynScroll - vidScroll) * t

        compactTabBar.translationY = -effectiveScroll
        compactTabRow.alpha = 1f - ((effectiveScroll - BvTheme.dpF(14f)) / BvTheme.dpF(28f)).coerceIn(0f, 1f)

        val morphP = (effectiveScroll / BvTheme.dpF(50f)).coerceIn(0f, 1f)
        compactIndicator.setScrollProgress(morphP, animated = isAttachedToWindow && !BvTheme.reduceMotion)

        val completelyOffTop = effectiveScroll >= maxHideDist - 0.5f
        compactTabBar.visibility = if (completelyOffTop) INVISIBLE else VISIBLE
        val interactive = effectiveScroll < barH * 0.65f
        compactVideoTab.isClickable = interactive
        compactDynTab.isClickable = interactive

        val blurMult = ((effectiveScroll - BvTheme.dpF(24f)) / BvTheme.dpF(30f)).coerceIn(0f, 1f)
        videoTopBlur.setExternalVisibilityAlpha(blurMult)
        dynTopBlur.setExternalVisibilityAlpha(blurMult)
    }

    private fun updateHeaderPillForOffset(pill: BvGlassView, offsetPx: Int) {
        if (!wideSplit || guestCard.visibility == VISIBLE) {
            pill.enableLiveBlur = false
            pill.visibility = GONE
            return
        }
        val fadeDist = BvTheme.dpF(36f)
        val clamped = offsetPx.coerceAtLeast(0).toFloat()
        val alpha = (1f - clamped / fadeDist).coerceIn(0f, 1f)
        pill.animate().cancel()
        pill.translationY = -clamped.coerceAtMost(fadeDist * 1.25f)
        pill.alpha = alpha
        val interactive = alpha > 0.25f
        pill.isEnabled = interactive
        pill.isClickable = interactive
        val vis = alpha > 0.01f
        pill.enableLiveBlur = vis
        pill.visibility = if (vis) VISIBLE else INVISIBLE
    }

    private fun updateFloatingHeaderPillsVisibility() {
        updateHeaderPillForOffset(videoHeaderPillView, exactTopScrollPx(videoRecycler))
        updateHeaderPillForOffset(dynHeaderPillView, exactTopScrollPx(dynRecycler))
    }

    private fun rebuildLayout(widthDp: Float, heightDp: Float) {
        val wantWide = (!(heightDp > widthDp) && widthDp >= 640f) ||
            com.dsh.bilinative.ui.player.BvPlaybackSettings.isFoldableTabletModeActive(widthDp.toInt())
        if (splitHost.childCount > 0 && wantWide == wideSplit) {
            updateFloatingHeaderPillsVisibility()
            syncCompactBarForScroll()
            return
        }
        wideSplit = wantWide
        tabAnimator?.cancel()

        splitHost.removeAllViews()
        (videoCol.parent as? ViewGroup)?.removeView(videoCol)
        (dynamicNav.parent as? ViewGroup)?.removeView(dynamicNav)

        videoCol.translationX = 0f
        dynamicNav.translationX = 0f

        if (wantWide) {
            compactTabBar.visibility = GONE
            videoCol.visibility = VISIBLE
            dynamicNav.visibility = VISIBLE
            updateFloatingHeaderPillsVisibility()

            splitHost.addView(videoCol, LinearLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, 0.52f))
            splitHost.addView(dynamicNav, LinearLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, 0.48f))
        } else {
            compactTabBar.visibility = VISIBLE
            updateFloatingHeaderPillsVisibility()
            videoCol.visibility = VISIBLE
            dynamicNav.visibility = VISIBLE

            splitHost.addView(videoCol, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            splitHost.addView(dynamicNav, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            pageOffset = compactTab.toFloat()
            applyCompactScrollPositions(pageOffset)
            updateCompactTabColors()
        }
        syncCompactBarForScroll()
    }

    private fun selectCompactTab(idx: Int, animated: Boolean) {
        compactTab = idx.coerceIn(0, 1)
        updateCompactTabColors()
        if (wideSplit) return
        animateCompactOffsetTo(compactTab.toFloat(), animated)
    }

    private fun animateCompactOffsetTo(target: Float, animated: Boolean) {
        tabAnimator?.cancel()
        if (!animated || BvTheme.reduceMotion || splitHost.width <= 0) {
            pageOffset = target
            applyCompactScrollPositions(pageOffset)
            return
        }
        val start = pageOffset
        tabAnimator = ValueAnimator.ofFloat(start, target).apply {
            duration = 280L
            interpolator = headerSpring
            addUpdateListener { anim ->
                pageOffset = anim.animatedValue as Float
                applyCompactScrollPositions(pageOffset)
            }
            start()
        }
    }

    private fun applyCompactScrollPositions(offset: Float) {
        if (wideSplit) return
        val w = splitHost.width.toFloat()
        val clamped = offset.coerceIn(0f, 1f)
        if (w > 0f) {
            videoCol.visibility = if (clamped >= 0.999f) INVISIBLE else VISIBLE
            dynamicNav.visibility = if (clamped <= 0.001f) INVISIBLE else VISIBLE
            videoCol.translationX = -clamped * w
            dynamicNav.translationX = (1f - clamped) * w
        } else {
            videoCol.visibility = if (clamped < 0.5f) VISIBLE else GONE
            dynamicNav.visibility = if (clamped >= 0.5f) VISIBLE else GONE
        }
        compactIndicator.setTabOffset(clamped)
        syncCompactBarForScroll()
    }

    private fun updateCompactTabColors() {
        BvTheme.applyText(
            compactVideoTab,
            if (compactTab == 0) TextRole.CommentTabActive else TextRole.CommentTab,
            if (compactTab == 0) ColorRole.AccentText else ColorRole.TextSecondary,
        )
        BvTheme.applyText(
            compactDynTab,
            if (compactTab == 1) TextRole.CommentTabActive else TextRole.CommentTab,
            if (compactTab == 1) ColorRole.AccentText else ColorRole.TextSecondary,
        )
    }

    private fun settleCompactTabPosition() {
        if (wideSplit) return
        tabAnimator?.cancel()
        tabAnimator = null
        val target = compactTab.toFloat()
        if (abs(pageOffset - target) > 0.001f ||
            (splitHost.width > 0 && (videoCol.translationX != -target * splitHost.width || dynamicNav.translationX != (1f - target) * splitHost.width))
        ) {
            pageOffset = target
            applyCompactScrollPositions(pageOffset)
        }
    }

    fun ensureLoaded() {
        settleCompactTabPosition()
        if (!AccountSession.isMainLoggedIn()) {
            showGuestMode()
            return
        }
        guestCard.visibility = GONE
        mainWrap.visibility = VISIBLE
        updateFloatingHeaderPillsVisibility()
        syncCompactBarForScroll()
        if (!loadedOnce) {
            loadFeed(reset = true)
        }
    }

    override fun onVisibilityChanged(changedView: View, visibility: Int) {
        super.onVisibilityChanged(changedView, visibility)
        if (changedView === this && !wideSplit) {
            if (visibility != VISIBLE) {
                settleCompactTabPosition()
            } else if (tabAnimator?.isRunning != true) {
                val target = compactTab.toFloat()
                if (abs(pageOffset - target) > 0.001f) {
                    pageOffset = target
                    applyCompactScrollPositions(pageOffset)
                }
            }
        }
    }

    fun onAccountChanged() {
        loadedOnce = false
        autoBackfillCount = 0
        allItems.clear()
        videoEntries.clear()
        feedItems.clear()
        videoAdapter.notifyDataSetChanged()
        dynAdapter.notifyDataSetChanged()
        dynamicNav.popToRoot(animated = false)
        if (visibility == VISIBLE) {
            ensureLoaded()
        } else if (!AccountSession.isMainLoggedIn()) {
            showGuestMode()
        }
        syncCompactBarForScroll()
    }

    fun hasPushedDetail(): Boolean = dynamicNav.depth > 1

    fun canSwipeBackToVideoTab(): Boolean = !wideSplit && compactTab == 1

    fun canSwipeForwardToDynTab(): Boolean = !wideSplit && compactTab == 0

    fun onBackPressed(): Boolean {
        val top = dynamicNav.topView()
        if (top is DynamicDetailPanel && top.onHostBackPressed()) return true
        return dynamicNav.pop(animated = true)
    }

    private fun showGuestMode() {
        loadedOnce = false
        videoSwipe.isRefreshing = false
        dynSwipe.isRefreshing = false
        mainWrap.visibility = GONE
        videoOverlay.hideAll()
        dynOverlay.hideAll()
        guestCard.visibility = VISIBLE
        updateFloatingHeaderPillsVisibility()
    }

    private fun loadFeed(reset: Boolean) {
        if (!AccountSession.isMainLoggedIn()) {
            showGuestMode()
            return
        }
        if (loading || (!reset && !hasMore)) return
        loading = true

        if (reset) {
            autoBackfillCount = 0
            updateHeaderPillForOffset(videoHeaderPillView, 0)
            updateHeaderPillForOffset(dynHeaderPillView, 0)
            BiliCore.contentResetDynamic()
            if (allItems.isEmpty()) {
                videoOverlay.showLoading("正在加载视频动态…")
                dynOverlay.showLoading("正在加载动态…")
            }
        } else {
            autoBackfillCount += 1
        }

        scope.launch {
            val url = BiliCore.contentDynamicUrl()
            if (url.isNullOrBlank()) {
                loading = false
                videoSwipe.isRefreshing = false
                dynSwipe.isRefreshing = false
                videoOverlay.hideAll()
                dynOverlay.hideAll()
                return@launch
            }
            val body = BvHttpClient.rawGet(url).getOrElse {
                loading = false
                videoSwipe.isRefreshing = false
                dynSwipe.isRefreshing = false
                if (allItems.isEmpty()) {
                    videoOverlay.showState(true, "视频动态加载失败", it.message ?: "请检查网络后重试", "重试") { loadFeed(true) }
                    dynOverlay.showState(true, "动态加载失败", it.message ?: "请检查网络后重试", "重试") { loadFeed(true) }
                }
                return@launch
            }
            val parsedJson = BiliCore.contentIngestDynamic(body)
            loading = false
            videoSwipe.isRefreshing = false
            dynSwipe.isRefreshing = false
            if (parsedJson == null) {
                if (allItems.isEmpty()) {
                    val err = BiliCore.lastError().ifBlank { "动态解析失败" }
                    videoOverlay.showState(true, "动态加载失败", err, "重试") { loadFeed(true) }
                    dynOverlay.showState(true, "动态加载失败", err, "重试") { loadFeed(true) }
                }
                return@launch
            }
            val prevVideoCount = videoEntries.size
            val prevFeedCount = feedItems.size
            val wasEmpty = prevVideoCount == 0 && prevFeedCount == 0
            loadedOnce = true
            val snap = BiliModels.parseDynamicFeed(parsedJson)
            hasMore = snap.hasMore
            allItems.clear()
            allItems.addAll(snap.items)

            val nextVideos = ArrayList<Pair<VideoCardItem, String>>()
            val nextFeeds = ArrayList<DynamicItem>()
            for (dyn in allItems) {
                val vid = dyn.video
                if (dyn.kind == "video" && vid != null) {
                    val enriched = vid.copy(
                        authorName = vid.authorName.ifBlank { dyn.author },
                        authorMid = if (vid.authorMid > 0L) vid.authorMid else dyn.authorMid,
                        authorFace = vid.authorFace.ifBlank { dyn.avatar },
                        isPopular = vid.isPopular || BvPopularIndexCache.contains(vid.bvid),
                    )
                    val relTime = BvComponents.formatPublishTime(enriched.pubDateSec, dyn.time)
                    nextVideos.add(enriched to relTime)
                } else {
                    nextFeeds.add(dyn)
                }
            }

            val canAppendOnly = !reset &&
                nextVideos.size >= prevVideoCount &&
                nextFeeds.size >= prevFeedCount &&
                (0 until prevVideoCount).all { nextVideos[it].first.bvid == videoEntries[it].first.bvid } &&
                (0 until prevFeedCount).all { nextFeeds[it].id == feedItems[it].id }

            if (canAppendOnly) {
                val addedVideos = nextVideos.size - prevVideoCount
                val addedFeeds = nextFeeds.size - prevFeedCount
                if (addedVideos > 0) {
                    videoEntries.addAll(nextVideos.subList(prevVideoCount, nextVideos.size))
                    videoAdapter.notifyItemRangeInserted(prevVideoCount, addedVideos)
                }
                if (addedFeeds > 0) {
                    feedItems.addAll(nextFeeds.subList(prevFeedCount, nextFeeds.size))
                    dynAdapter.notifyItemRangeInserted(prevFeedCount, addedFeeds)
                }
            } else {
                videoEntries.clear()
                videoEntries.addAll(nextVideos)
                feedItems.clear()
                feedItems.addAll(nextFeeds)
                videoAdapter.notifyDataSetChanged()
                dynAdapter.notifyDataSetChanged()
                if (wasEmpty && videoEntries.isNotEmpty()) {
                    runInitialVideoRevealAnimation()
                }
            }
            post { syncCompactBarForScroll() }

            // Auto-backfill up to 3 pages if either pane starts sparse
            if (hasMore && autoBackfillCount < 3 && (videoEntries.size < 6 || feedItems.size < 4)) {
                loadFeed(reset = false)
                return@launch
            }

            if (videoEntries.isEmpty()) {
                videoOverlay.showState(false, "暂无视频更新", "关注 UP 主投稿新视频后会显示在这里", "刷新") { loadFeed(true) }
            } else {
                videoOverlay.hideAll()
            }
            if (feedItems.isEmpty()) {
                dynOverlay.showState(false, "暂无关注动态", "关注 UP 主发布图文、专栏或转发后会显示在这里", "刷新") { loadFeed(true) }
            } else {
                dynOverlay.hideAll()
            }
        }
    }

    private fun runInitialVideoRevealAnimation() {
        if (BvTheme.reduceMotion || !isAttachedToWindow || visibility != VISIBLE) return
        val cols = videoLayoutManager.spanCount.coerceAtLeast(1)
        val slidePx = BvTheme.dpF(16f)
        OneShotPreDrawListener.add(videoRecycler) {
            for (i in 0 until videoRecycler.childCount) {
                val child = videoRecycler.getChildAt(i) ?: continue
                if (child !is VideoCardView) continue
                val pos = videoRecycler.getChildAdapterPosition(child).coerceAtLeast(0)
                val rowIdx = (pos / cols).coerceIn(0, 4)
                child.animate().cancel()
                child.alpha = 0f
                child.translationY = slidePx
                child.scaleX = 0.97f
                child.scaleY = 0.97f
                child.animate()
                    .alpha(1f)
                    .translationY(0f)
                    .scaleX(1f)
                    .scaleY(1f)
                    .setStartDelay(rowIdx * 28L)
                    .setDuration(220L)
                    .setInterpolator(headerSpring)
                    .start()
            }
        }
    }

    private fun openInlineDynamicDetail(item: DynamicItem, scrollToComments: Boolean = false) {
        onOpenDynamicDetail(item, scrollToComments)
    }

    fun applyTheme() {
        floatingCollapsePill.applyTheme()
        val hasWall = BvBackgroundManager.hasWallpaper()
        val bgColor = if (hasWall) Color.TRANSPARENT else BvTheme.color(ColorRole.Background)
        setBackgroundColor(bgColor)
        mainWrap.setBackgroundColor(Color.TRANSPARENT)
        compactTabBar.setBackgroundColor(Color.TRANSPARENT)
        splitHost.setBackgroundColor(Color.TRANSPARENT)
        videoCol.setBackgroundColor(Color.TRANSPARENT)
        dynRootCol.setBackgroundColor(bgColor)

        val accent = BvTheme.color(ColorRole.Accent)
        val pillRadius = BvTheme.dpF(1.5f)
        videoHeaderPill.background = GradientDrawable().apply {
            cornerRadius = pillRadius
            setColor(accent)
        }
        dynHeaderPill.background = GradientDrawable().apply {
            cornerRadius = pillRadius
            setColor(accent)
        }
        BvTheme.applyText(videoHeaderLabel, TextRole.SectionTitle, ColorRole.TextPrimary)
        videoHeaderLabel.typeface = BvTheme.semiboldTypeface()
        BvTheme.applyText(dynHeaderLabel, TextRole.SectionTitle, ColorRole.TextPrimary)
        dynHeaderLabel.typeface = BvTheme.semiboldTypeface()
        videoHeaderPillView.applyTheme()
        dynHeaderPillView.applyTheme()

        compactIndicator.applyTheme()
        updateCompactTabColors()

        BvTheme.applyText(guestTitle, TextRole.PageTitle, ColorRole.TextPrimary)
        BvTheme.applyText(guestSub, TextRole.Body, ColorRole.TextSecondary)
        BvTheme.applyText(guestBtn, TextRole.Button, ColorRole.OnAccent)
        guestBtn.background = BvComponents.roundedBg(ColorRole.Accent, 18f)
        videoOverlay.applyTheme()
        dynOverlay.applyTheme()
        videoTopBlur.invalidateBackdropAndBlur()
        dynTopBlur.invalidateBackdropAndBlur()
        dynamicNav.applyTheme()
        for (i in 0 until videoRecycler.childCount) {
            (videoRecycler.getChildAt(i) as? VideoCardView)?.applyTheme()
        }
        for (i in 0 until dynRecycler.childCount) {
            (dynRecycler.getChildAt(i) as? DynamicCardView)?.applyTheme()
        }
        dynRecycler.recycledViewPool.clear()
        dynRecycler.setItemViewCacheSize(0)
        dynRecycler.setItemViewCacheSize(6)
        videoRecycler.recycledViewPool.clear()
        videoRecycler.setItemViewCacheSize(0)
        videoRecycler.setItemViewCacheSize(6)
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        BvPlaybackSettings.addGridColumnsListener(gridColumnsListener)
        updateLayoutMetrics(lastWidthDp, lastHeightDp, topInsetPx, bottomReservePx)
    }

    override fun onDetachedFromWindow() {
        BvPlaybackSettings.removeGridColumnsListener(gridColumnsListener)
        tabAnimator?.cancel()
        scope.cancel()
        super.onDetachedFromWindow()
    }

    private inner class SwipeSplitContainer(context: Context) : FrameLayout(context) {
        private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
        private var tracking = false
        private var downX = 0f
        private var downY = 0f
        private var startOffset = 0f
        private var velocityTracker: VelocityTracker? = null

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            if (wideSplit) {
                val w = MeasureSpec.getSize(widthMeasureSpec)
                val h = MeasureSpec.getSize(heightMeasureSpec)
                val leftW = (w * 0.52f).toInt().coerceAtLeast(0)
                val rightW = (w - leftW).coerceAtLeast(0)
                val hSpec = MeasureSpec.makeMeasureSpec(h, MeasureSpec.EXACTLY)
                videoCol.measure(MeasureSpec.makeMeasureSpec(leftW, MeasureSpec.EXACTLY), hSpec)
                dynamicNav.measure(MeasureSpec.makeMeasureSpec(rightW, MeasureSpec.EXACTLY), hSpec)
                setMeasuredDimension(w, h)
            } else {
                super.onMeasure(widthMeasureSpec, heightMeasureSpec)
            }
        }

        override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
            if (wideSplit) {
                val w = right - left
                val h = bottom - top
                val leftW = (w * 0.52f).toInt().coerceAtLeast(0)
                val rightW = (w - leftW).coerceAtLeast(0)
                videoCol.layout(0, 0, leftW, h)
                dynamicNav.layout(leftW, 0, leftW + rightW, h)
            } else {
                super.onLayout(changed, left, top, right, bottom)
                applyCompactScrollPositions(pageOffset)
            }
        }

        override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
            if (wideSplit || dynamicNav.depth > 1) return false
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = ev.x
                    downY = ev.y
                    startOffset = pageOffset
                    tracking = false
                    velocityTracker?.recycle()
                    velocityTracker = VelocityTracker.obtain().also { it.addMovement(ev) }
                }
                MotionEvent.ACTION_MOVE -> {
                    velocityTracker?.addMovement(ev)
                    val dx = ev.x - downX
                    val dy = ev.y - downY
                    val horizSlop = maxOf(touchSlop * 2, BvTheme.dp(18))
                    if (abs(dx) > horizSlop && abs(dx) > abs(dy) * 1.6f) {
                        val wantsLeftSwipeToDyn = dx < 0f && compactTab == 0
                        val wantsRightSwipeToVid = dx > 0f && compactTab == 1
                        if (wantsLeftSwipeToDyn || wantsRightSwipeToVid) {
                            tabAnimator?.cancel()
                            tabAnimator = null
                            startOffset = pageOffset
                            downX = ev.x
                            tracking = true
                            parent?.requestDisallowInterceptTouchEvent(true)
                            return true
                        }
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    velocityTracker?.recycle()
                    velocityTracker = null
                    tracking = false
                    if (tabAnimator?.isRunning != true && abs(pageOffset - compactTab.toFloat()) > 0.001f) {
                        animateCompactOffsetTo(compactTab.toFloat(), animated = true)
                    }
                }
            }
            return false
        }

        @SuppressLint("ClickableViewAccessibility")
        override fun onTouchEvent(event: MotionEvent): Boolean {
            if (!tracking || wideSplit) return super.onTouchEvent(event)
            velocityTracker?.addMovement(event)
            val w = width.toFloat().coerceAtLeast(1f)
            when (event.actionMasked) {
                MotionEvent.ACTION_MOVE -> {
                    val dx = event.x - downX
                    pageOffset = (startOffset - dx / w).coerceIn(0f, 1f)
                    applyCompactScrollPositions(pageOffset)
                    return true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    val tracker = velocityTracker
                    tracker?.computeCurrentVelocity(1000)
                    val vx = tracker?.xVelocity ?: 0f
                    tracker?.recycle()
                    velocityTracker = null
                    tracking = false
                    val nextTab = if (event.actionMasked == MotionEvent.ACTION_CANCEL) {
                        compactTab
                    } else {
                        when {
                            vx < -650f -> 1
                            vx > 650f -> 0
                            pageOffset >= 0.35f -> 1
                            else -> 0
                        }
                    }
                    selectCompactTab(nextTab, animated = true)
                    return true
                }
            }
            return true
        }
    }

    private inner class VideoGridAdapter : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        override fun getItemCount(): Int = videoEntries.size

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            val view = VideoCardView(parent.context).apply {
                layoutParams = RecyclerView.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)
            }
            return object : RecyclerView.ViewHolder(view) {}
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
            val (card, pubTime) = videoEntries[position]
            val view = holder.itemView as VideoCardView
            if (expectedCoverW > 0 && expectedCoverH > 0) {
                view.setExpectedCoverSize(expectedCoverW, expectedCoverH)
            }
            view.bind(
                item = card,
                mode = VideoCardView.DisplayMode.DYNAMIC_VIDEO,
                pubTimeText = pubTime,
                onClick = onOpenVideo,
            )
            view.applyTheme()
        }

        override fun onViewRecycled(holder: RecyclerView.ViewHolder) {
            (holder.itemView as? VideoCardView)?.onRecycled()
            super.onViewRecycled(holder)
        }

        override fun onViewAttachedToWindow(holder: RecyclerView.ViewHolder) {
            super.onViewAttachedToWindow(holder)
            (holder.itemView as? VideoCardView)?.syncThemeIfNeeded()
        }
    }

    private inner class DynamicAdapter : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        override fun getItemCount(): Int = feedItems.size

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            val view = DynamicCardView(parent.context, if (wideSplit) 0 else 820).apply {
                layoutParams = RecyclerView.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)
            }
            return object : RecyclerView.ViewHolder(view) {}
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
            val view = holder.itemView as DynamicCardView
            view.onExpandStateChanged = {
                dynRecycler.post { floatingCollapsePill.syncForRecyclerView(dynRecycler, bottomClearancePx = BvTheme.dp(82)) }
            }
            view.setConstrainedMaxWidthDp(if (wideSplit) 0 else 820)
            view.bind(
                item = feedItems[position],
                onAuthorTap = onOpenUserSpace,
                onVideoTap = onOpenVideo,
                onOpenDetail = { item -> openInlineDynamicDetail(item, scrollToComments = false) },
                onCommentTap = { item -> openInlineDynamicDetail(item, scrollToComments = true) },
                onQuoteTap = { origin -> openInlineDynamicDetail(origin, scrollToComments = false) },
            )
            view.syncThemeIfNeeded()
        }

        override fun onViewRecycled(holder: RecyclerView.ViewHolder) {
            (holder.itemView as? VideoCardView)?.onRecycled()
            super.onViewRecycled(holder)
        }

        override fun onViewAttachedToWindow(holder: RecyclerView.ViewHolder) {
            super.onViewAttachedToWindow(holder)
            (holder.itemView as? DynamicCardView)?.syncThemeIfNeeded()
        }
    }

    private val fastBackdropLoc = IntArray(2)

    private fun resolveOffsetToSelf(view: View, out: IntArray): Boolean {
        var ox = 0
        var oy = 0
        var cur: View? = view
        while (cur != null && cur !== this) {
            ox += cur.left + cur.translationX.toInt()
            oy += cur.top + cur.translationY.toInt()
            cur = cur.parent as? View
        }
        out[0] = ox
        out[1] = oy
        return cur === this
    }

    override fun drawFastGlassBackdrop(
        canvas: Canvas,
        srcLeft: Int,
        srcTop: Int,
        srcRight: Int,
        srcBottom: Int,
    ): Boolean {
        if (!isShown || guestCard.visibility == VISIBLE || dynamicNav.depth > 1) return false
        if (srcTop < topInsetPx + BvTheme.dp(48)) return false
        var drewAny = false
        if ((wideSplit || pageOffset < 0.99f) && videoOverlay.visibility != VISIBLE && videoRecycler.isShown) {
            if (resolveOffsetToSelf(videoRecycler, fastBackdropLoc)) {
                val rx = fastBackdropLoc[0].toFloat()
                val ry = fastBackdropLoc[1].toFloat()
                val localTop = srcTop - ry
                val localBottom = srcBottom - ry
                for (i in 0 until videoRecycler.childCount) {
                    val child = videoRecycler.getChildAt(i) ?: continue
                    if (child.visibility != VISIBLE || child.alpha <= 0.01f) continue
                    val cTop = child.top + child.translationY
                    val cBottom = cTop + child.height * child.scaleY
                    if (cBottom <= localTop || cTop >= localBottom) continue
                    val cLeft = rx + child.left + child.translationX
                    val cRight = cLeft + child.width * child.scaleX
                    if (cRight <= srcLeft || cLeft >= srcRight) continue
                    val cSave = canvas.save()
                    canvas.translate(cLeft, ry + cTop)
                    if (child is VideoCardView &&
                        !child.isNotInterestedOverlayVisible &&
                        child.scaleX == 1f &&
                        child.scaleY == 1f &&
                        child.alpha >= 0.99f
                    ) {
                        child.drawIntoBlurStrip(canvas, localTop - cTop, localBottom - cTop, simplifiedForHeavyGlass = true)
                    } else {
                        child.draw(canvas)
                    }
                    canvas.restoreToCount(cSave)
                }
                drewAny = true
            }
        }
        if ((wideSplit || pageOffset > 0.01f) && dynOverlay.visibility != VISIBLE && dynRecycler.isShown) {
            if (resolveOffsetToSelf(dynRecycler, fastBackdropLoc)) {
                val rx = fastBackdropLoc[0].toFloat()
                val ry = fastBackdropLoc[1].toFloat()
                val localTop = srcTop - ry
                val localBottom = srcBottom - ry
                for (i in 0 until dynRecycler.childCount) {
                    val child = dynRecycler.getChildAt(i) ?: continue
                    if (child.visibility != VISIBLE || child.alpha <= 0.01f) continue
                    val cTop = child.top + child.translationY
                    val cBottom = cTop + child.height * child.scaleY
                    if (cBottom <= localTop || cTop >= localBottom) continue
                    val cLeft = rx + child.left + child.translationX
                    val cRight = cLeft + child.width * child.scaleX
                    if (cRight <= srcLeft || cLeft >= srcRight) continue
                    val cSave = canvas.save()
                    canvas.translate(cLeft, ry + cTop)
                    child.draw(canvas)
                    canvas.restoreToCount(cSave)
                }
                drewAny = true
            }
        }
        return drewAny
    }

    private class JellyTabIndicatorView(context: Context) : View(context) {
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
        }
        private var accentColor = BvTheme.color(ColorRole.Accent)
        private var tabOffset = 0f
        private var targetScrollP = 0f
        private var visualScrollP = 0f
        private var scrollVel = 0f
        private var lastFrameNs = 0L
        private var springRunning = false

        private val springTick = object : Runnable {
            override fun run() {
                if (!isAttachedToWindow) {
                    springRunning = false
                    return
                }
                val now = System.nanoTime()
                val dt = if (lastFrameNs > 0L) {
                    ((now - lastFrameNs) / 1_000_000_000f).coerceIn(0.001f, 0.032f)
                } else {
                    0.016f
                }
                lastFrameNs = now

                val force = (targetScrollP - visualScrollP) * 280f
                scrollVel = (scrollVel + force * dt) * kotlin.math.exp((-21f * dt).toDouble()).toFloat()
                visualScrollP += scrollVel * dt

                if (abs(targetScrollP - visualScrollP) < 0.001f && abs(scrollVel) < 0.002f) {
                    visualScrollP = targetScrollP
                    scrollVel = 0f
                    springRunning = false
                    invalidate()
                } else {
                    invalidate()
                    postOnAnimation(this)
                }
            }
        }

        fun applyTheme() {
            accentColor = BvTheme.color(ColorRole.Accent)
            invalidate()
        }

        fun setTabOffset(offset: Float) {
            val clamped = offset.coerceIn(0f, 1f)
            if (abs(tabOffset - clamped) > 0.0005f) {
                tabOffset = clamped
                invalidate()
            }
        }

        fun setScrollProgress(progress: Float, animated: Boolean) {
            val clamped = progress.coerceIn(0f, 1f)
            targetScrollP = clamped
            if (!animated || BvTheme.reduceMotion || !isAttachedToWindow) {
                removeCallbacks(springTick)
                springRunning = false
                visualScrollP = clamped
                scrollVel = 0f
                lastFrameNs = 0L
                invalidate()
                return
            }
            if (abs(targetScrollP - visualScrollP) < 0.001f && abs(scrollVel) < 0.002f) {
                return
            }
            if (!springRunning) {
                springRunning = true
                lastFrameNs = System.nanoTime()
                postOnAnimation(springTick)
            }
        }

        override fun onDetachedFromWindow() {
            removeCallbacks(springTick)
            springRunning = false
            super.onDetachedFromWindow()
        }

        override fun onDraw(canvas: Canvas) {
            if (width <= 0 || height <= 0) return
            val p = visualScrollP.coerceIn(-0.08f, 1.08f)

            val scaleW: Float
            val scaleH: Float
            val dragDy: Float
            val alpha: Float
            if (p <= 0.34f) {
                val u = p / 0.34f
                val grow = if (u >= 0f) kotlin.math.sin(u * Math.PI * 0.5).toFloat() else u * 0.32f
                scaleW = (1f + 0.62f * grow).coerceAtLeast(0.78f)
                scaleH = (1f + 0.45f * grow).coerceAtLeast(0.82f)
                dragDy = BvTheme.dpF(1.2f) * grow
                alpha = 1f
            } else {
                val v = ((p - 0.34f) / 0.66f).coerceIn(0f, 1f)
                val s = v * v * (3f - 2f * v)
                scaleW = 1.62f * (1f - s) + 0.16f * s
                scaleH = 1.45f * (1f - s) + 0.45f * s
                dragDy = BvTheme.dpF(1.2f) * (1f - s) - BvTheme.dpF(1.2f) * s
                alpha = 1f - ((v - 0.55f) / 0.45f).coerceIn(0f, 1f)
            }
            if (alpha <= 0.005f) return

            val t = tabOffset.coerceIn(0f, 1f)
            val worm = kotlin.math.sin(t * Math.PI).toFloat()
            val tabW = width * 0.5f
            val cx = tabW * 0.5f + t * tabW
            val baseW = BvTheme.dpF(28f)
            val baseH = BvTheme.dpF(3f)
            val extraWormW = worm * minOf(tabW * 0.38f, BvTheme.dpF(54f))
            val w = (baseW * scaleW + extraWormW * (1f - p.coerceIn(0f, 1f) * 0.6f)).coerceAtLeast(BvTheme.dpF(3f))
            val h = (baseH * scaleH * (1f - 0.18f * worm)).coerceAtLeast(BvTheme.dpF(1.2f))
            val cy = height - BvTheme.dpF(4f) + dragDy
            val r = h * 0.5f

            paint.color = accentColor
            paint.alpha = (alpha * 255f).roundToInt().coerceIn(0, 255)
            canvas.drawRoundRect(cx - w * 0.5f, cy - h * 0.5f, cx + w * 0.5f, cy + h * 0.5f, r, r, paint)
        }
    }

    private class GridSpacingDecoration : RecyclerView.ItemDecoration() {
        var cols: Int = 2
        override fun getItemOffsets(outRect: Rect, view: View, parent: RecyclerView, state: RecyclerView.State) {
            val pos = parent.getChildAdapterPosition(view)
            if (pos < 0) return
            val lp = view.layoutParams as? GridLayoutManager.LayoutParams
            val spanIndex = lp?.spanIndex ?: (pos % cols)
            val gap = BvTheme.dp(12)
            outRect.left = spanIndex * gap / cols
            outRect.right = gap - (spanIndex + 1) * gap / cols
            outRect.bottom = BvTheme.dp(12)
        }
    }
}
