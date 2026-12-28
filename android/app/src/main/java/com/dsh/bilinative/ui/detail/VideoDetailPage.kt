package com.dsh.bilinative.ui.detail

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Outline
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PorterDuff
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.text.TextUtils
import android.view.Gravity
import android.view.MotionEvent
import android.view.OrientationEventListener
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.ViewOutlineProvider
import android.view.ViewTreeObserver
import android.view.animation.DecelerateInterpolator
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.graphics.ColorUtils
import androidx.core.view.NestedScrollingParent3
import androidx.core.view.NestedScrollingParentHelper
import androidx.core.view.OneShotPreDrawListener
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.core.widget.NestedScrollView
import androidx.media3.common.Player
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.roundToInt
import com.dsh.bilinative.R
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.BvContentPreloader
import com.dsh.bilinative.core.BvLogManager
import com.dsh.bilinative.core.DynamicItem
import com.dsh.bilinative.core.SocialSnapshot
import com.dsh.bilinative.core.VideoCardItem
import com.dsh.bilinative.core.VideoDetail
import com.dsh.bilinative.core.VideoPart
import com.dsh.bilinative.net.BvEndpoints
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvGlassView
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.account.QrLoginDialog
import com.dsh.bilinative.ui.comment.CommentDetailPanel
import com.dsh.bilinative.ui.comment.CommentsPanel
import com.dsh.bilinative.ui.common.BvAnchoredMenu
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.BvLinkRouter
import com.dsh.bilinative.ui.common.BvMenuItem
import com.dsh.bilinative.ui.common.BvOverlayBackBridge
import com.dsh.bilinative.ui.common.ImageViewerOverlay
import com.dsh.bilinative.ui.common.PanelContentView
import com.dsh.bilinative.ui.common.PanelNavigationHost
import com.dsh.bilinative.ui.common.PopInterceptable
import com.dsh.bilinative.ui.common.ProgressiveTopBlurLayout
import com.dsh.bilinative.ui.personal.DynamicDetailPanel
import com.dsh.bilinative.ui.player.BvPlaybackSettings
import com.dsh.bilinative.ui.player.BvPlayerController
import com.dsh.bilinative.ui.player.PlayerView
import com.dsh.bilinative.ui.search.SearchPage
import com.dsh.bilinative.ui.space.UserSpacePage
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * Single active VideoDetailPage owning the single global BvPlayerController.
 * Supports:
 * - Landscape split-column (>= 840dp: 62% video+info, 38% comments)
 * - Portrait stacked layout (< 840dp: sticky 16:9 player + switchable 简介 | 评论 tabs)
 * - Seamless zero-recreation Fullscreen expansion
 */
class VideoDetailPage(
    context: Context,
    private var initialCard: VideoCardItem,
    private val topInsetPx: Int,
    private val bottomInsetPx: Int,
    private val onBack: () -> Unit,
    private val onOpenVideo: (VideoCardItem) -> Unit,
    private val onSearchWord: (String) -> Unit,
    private val onOpenUserSpace: (Long, String, String) -> Unit = { _, _, _ -> },
    private val sharedPool: RecyclerView.RecycledViewPool? = null,
    private val onOpenDynamicDetail: (DynamicItem) -> Unit = {},
    private val onOpenAudio: (Long) -> Unit = {},
    private val inlineMode: Boolean = false,
    private val onInlineFullscreenChanged: ((VideoDetailPage, Boolean) -> Unit)? = null,
    private val inlineImageViewerHostProvider: (() -> ViewGroup?)? = null,
) : FrameLayout(context), PopInterceptable, PanelContentView {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val controller = BvPlayerController(context)
    private val playerView = PlayerView(
        context = context,
        controller = controller,
        onBackClick = { onBack() },
        onToggleFullscreen = { fs -> animateFullscreenTransition(fs) },
        onToggleFullscreenComments = { toggleFullscreenCommentsDrawer(true) },
    )

    private val rootColumns = LinearLayout(context)
    private val leftColumn = LinearLayout(context)
    private val portraitCollapsibleLayout by lazy { PortraitCollapsibleLayout(context) }
    private val playerSlot = FrameLayout(context)
    private val portraitTabWrap = FrameLayout(context)
    private val portraitTabBar = LinearLayout(context)
    private val introTabBtn = TextView(context)
    private val commentTabBtn = TextView(context)
    private val portraitTabIndicator = View(context)
    private val portraitCollapseBackBtn = BvComponents.createIconView(context, R.drawable.ic_chevron_left_18, 18, ColorRole.TextPrimary)
    private val portraitResumePill = LinearLayout(context)
    private val portraitResumeIcon = BvComponents.createIconView(context, R.drawable.ic_play_filled_16, 11, ColorRole.OnAccent)
    private val portraitResumeLabel = TextView(context)
    private var portraitDetailProgress = 0f
    private val portraitTabIndicatorBg = GradientDrawable().apply { cornerRadius = BvTheme.dpF(1.5f) }
    private val tabDivider = View(context)
    private var portraitTabAnim: ValueAnimator? = null
    private var portraitCollapsePx = 0
    private var portraitBasePlayerH = 0
    private var portraitCollapseAnimator: ValueAnimator? = null
    private val enterTransitionGate = CompletableDeferred<Unit>()
    private var hostDestroyed = false
    private val portraitPager = object : FrameLayout(context) {
        private var downX = 0f
        private var downY = 0f
        private var dragStartX = 0f
        private var tracking = false
        private var lockedOutVertical = false
        private var lockedOutMultiTouch = false
        private var velocityTracker: VelocityTracker? = null
        private val slop = android.view.ViewConfiguration.get(context).scaledTouchSlop

        private fun indicatorCenterXFor(btn: View): Float {
            if (btn.width <= 0) return portraitTabIndicator.translationX
            return btn.left + (btn.width - portraitTabIndicator.width) / 2f
        }

        override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
            if (isLandscapeSplit || isFullscreen || pinchActive || pinchAnimating || panelNav.depth > 1 || hasActiveImageViewer()) return false
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = ev.x
                    downY = ev.y
                    dragStartX = ev.x
                    tracking = false
                    lockedOutVertical = false
                    lockedOutMultiTouch = false
                    velocityTracker?.recycle()
                    velocityTracker = VelocityTracker.obtain().also { it.addMovement(ev) }
                }
                MotionEvent.ACTION_POINTER_DOWN -> {
                    lockedOutMultiTouch = true
                    tracking = false
                    velocityTracker?.recycle()
                    velocityTracker = null
                    return false
                }
                MotionEvent.ACTION_MOVE -> {
                    if (ev.pointerCount > 1) {
                        lockedOutMultiTouch = true
                        return false
                    }
                    if (lockedOutVertical || lockedOutMultiTouch) return false
                    velocityTracker?.addMovement(ev)
                    val dx = ev.x - downX
                    val dy = ev.y - downY
                    if (abs(dy) > slop && abs(dy) > abs(dx) * 1.25f) {
                        lockedOutVertical = true
                        return false
                    }
                    if (abs(dx) > slop && abs(dx) > abs(dy) * 1.15f) {
                        val yieldToEdgeBack = portraitTabIndex == 1 && dx > 0f && downX <= BvTheme.dpF(36f)
                        val canTurn = !yieldToEdgeBack && ((portraitTabIndex == 0 && dx < 0f) || (portraitTabIndex == 1 && dx > 0f))
                        if (canTurn && width > 0) {
                            portraitTabAnim?.cancel()
                            tracking = true
                            dragStartX = ev.x
                            val wPx = width.toFloat()
                            if (portraitTabIndex == 0) {
                                infoBottomBlur.translationX = 0f
                                panelNav.translationX = wPx
                            } else {
                                panelNav.translationX = 0f
                                infoBottomBlur.translationX = -wPx
                            }
                            infoBottomBlur.visibility = VISIBLE
                            panelNav.visibility = VISIBLE
                            parent?.requestDisallowInterceptTouchEvent(true)
                            return true
                        }
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    velocityTracker?.recycle()
                    velocityTracker = null
                    tracking = false
                    lockedOutVertical = false
                }
            }
            return false
        }

        override fun onTouchEvent(ev: MotionEvent): Boolean {
            if (!tracking) return super.onTouchEvent(ev)
            velocityTracker?.addMovement(ev)
            val w = width.coerceAtLeast(1).toFloat()
            val introIndX = indicatorCenterXFor(introTabBtn)
            val commentIndX = indicatorCenterXFor(commentTabBtn)
            when (ev.actionMasked) {
                MotionEvent.ACTION_MOVE -> {
                    val rawDx = ev.x - dragStartX
                    if (portraitTabIndex == 0) {
                        val clamped = rawDx.coerceIn(-w, 0f)
                        infoBottomBlur.translationX = clamped
                        panelNav.translationX = w + clamped
                        val frac = (-clamped / w).coerceIn(0f, 1f)
                        portraitTabIndicator.translationX = introIndX + (commentIndX - introIndX) * frac
                    } else {
                        val clamped = rawDx.coerceIn(0f, w)
                        panelNav.translationX = clamped
                        infoBottomBlur.translationX = -w + clamped
                        val frac = (clamped / w).coerceIn(0f, 1f)
                        portraitTabIndicator.translationX = commentIndX + (introIndX - commentIndX) * frac
                    }
                    return true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    tracking = false
                    val tracker = velocityTracker
                    tracker?.computeCurrentVelocity(1000)
                    val vx = tracker?.xVelocity ?: 0f
                    tracker?.recycle()
                    velocityTracker = null

                    val rawDx = ev.x - dragStartX
                    val commitToTarget: Int? = if (ev.actionMasked == MotionEvent.ACTION_UP) {
                        when {
                            portraitTabIndex == 0 && (rawDx < -w * 0.25f || vx < -550f) -> 1
                            portraitTabIndex == 1 && (rawDx > w * 0.25f || vx > 550f) -> 0
                            else -> null
                        }
                    } else {
                        null
                    }
                    animatePortraitDragSettle(commitToTarget ?: portraitTabIndex)
                    return true
                }
            }
            return true
        }
    }

    private val infoRecycler = RecyclerView(context)
    private val infoLayoutManager = LinearLayoutManager(context)
    private val infoAdapter = InfoFeedAdapter()
    private val infoBottomBlur = ProgressiveTopBlurLayout(context).apply {
        enableTopBlur = false
        useSolidThemeBackdrop = true
    }
    private val infoContent = LinearLayout(context)
    private val authorRow = LinearLayout(context)
    private val authorAvatarBox = FrameLayout(context)
    private val authorAvatar = ImageView(context)
    private val authorAvatarRing = View(context)
    private val authorMetaCol = LinearLayout(context)
    private val authorName = TextView(context)
    private val authorFansView = TextView(context)
    private val watchLaterBtn = LinearLayout(context)
    private val watchLaterIcon = BvComponents.createIconView(context, R.drawable.ic_clock_16, 16, ColorRole.TextSecondary)
    private val watchLaterText = TextView(context)
    private var inWatchLater = false
    private val followBtn = LinearLayout(context)
    private val followIcon = BvComponents.createIconView(context, R.drawable.ic_plus_14, 14, ColorRole.OnAccent)
    private val followLabel = TextView(context)
    private val titleRow = LinearLayout(context)
    private val titleView = TextView(context)
    private val descChevronBtn = BvComponents.createIconView(context, R.drawable.ic_chevron_down_20, 20, ColorRole.TextTertiary)
    private inner class SingleLineAdaptiveStatsRow(context: Context) : LinearLayout(context) {
        private var appliedTextSp = 13.0f

        init {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }

        private fun applyMetrics(textSp: Float, iconDp: Float, iconGapDp: Float, groupGapDp: Float) {
            appliedTextSp = textSp
            val iconPx = BvTheme.dpF(iconDp).roundToInt().coerceAtLeast(1)
            val iconGapPx = BvTheme.dpF(iconGapDp).roundToInt().coerceAtLeast(1)
            val groupGapPx = BvTheme.dpF(groupGapDp).roundToInt().coerceAtLeast(1)
            val scaledDensity = resources.displayMetrics.scaledDensity.takeIf { it > 0f } ?: resources.displayMetrics.density
            val targetTextPx = textSp * scaledDensity

            fun updateIconText(icon: ImageView, tv: TextView, gapPx: Int) {
                (icon.layoutParams as? LayoutParams)?.let { ilp ->
                    ilp.width = iconPx
                    ilp.height = iconPx
                    ilp.marginEnd = gapPx
                    if (layoutDirection == LAYOUT_DIRECTION_RTL) {
                        ilp.leftMargin = gapPx
                        ilp.rightMargin = 0
                    } else {
                        ilp.rightMargin = gapPx
                        ilp.leftMargin = 0
                    }
                }
                if (abs(tv.textSize - targetTextPx) > 0.25f) {
                    tv.setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, textSp)
                }
                tv.includeFontPadding = false
                tv.maxLines = 1
            }

            updateIconText(statsPlayIcon, statsPlayText, iconGapPx)
            updateIconText(statsDmIcon, statsDmText, iconGapPx)
            if (abs(statsDateText.textSize - targetTextPx) > 0.25f) {
                statsDateText.setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, textSp)
            }
            statsDateText.includeFontPadding = false
            statsDateText.maxLines = 1
            updateIconText(statsOnlineIcon, statsOnlineText, iconGapPx)

            val visibleChildren = ArrayList<View>(4)
            for (i in 0 until childCount) {
                val c = getChildAt(i)
                if (c.visibility != GONE) visibleChildren.add(c)
            }
            visibleChildren.forEachIndexed { idx, child ->
                (child.layoutParams as? LayoutParams)?.let { lp ->
                    val wantEnd = if (idx < visibleChildren.lastIndex) groupGapPx else 0
                    lp.marginEnd = wantEnd
                    if (layoutDirection == LAYOUT_DIRECTION_RTL) {
                        lp.leftMargin = wantEnd
                        lp.rightMargin = 0
                    } else {
                        lp.rightMargin = wantEnd
                        lp.leftMargin = 0
                    }
                }
            }
        }

        private fun measureTotalWidth(): Int {
            val unspecW = MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
            val unspecH = MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
            var total = 0
            for (i in 0 until childCount) {
                val child = getChildAt(i)
                if (child.visibility == GONE) continue
                measureChildWithMargins(child, unspecW, 0, unspecH, 0)
                val lp = child.layoutParams as? MarginLayoutParams
                total += child.measuredWidth + (lp?.leftMargin ?: 0) + (lp?.rightMargin ?: 0)
            }
            return total
        }

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val availW = MeasureSpec.getSize(widthMeasureSpec) - paddingLeft - paddingRight
            val widthMode = MeasureSpec.getMode(widthMeasureSpec)
            applyMetrics(textSp = 13.0f, iconDp = 15.0f, iconGapDp = 3.5f, groupGapDp = 10.0f)

            if (widthMode != MeasureSpec.UNSPECIFIED && availW > 0) {
                val naturalW = measureTotalWidth()
                if (naturalW > availW) {
                    applyMetrics(textSp = 13.0f, iconDp = 14.0f, iconGapDp = 2.5f, groupGapDp = 6.5f)
                    val compactW = measureTotalWidth()
                    if (compactW > availW) {
                        val ratio = (availW.toFloat() / compactW.coerceAtLeast(1).toFloat()).coerceIn(0.75f, 1f)
                        val textSp = (13.0f * ratio).coerceIn(10.5f, 13.0f)
                        val iconDp = (textSp + 1.5f).coerceIn(12.0f, 14.5f)
                        applyMetrics(textSp = textSp, iconDp = iconDp, iconGapDp = 2.0f, groupGapDp = 5.5f)
                        val fittedW = measureTotalWidth()
                        if (fittedW > availW) {
                            val ratio2 = (availW.toFloat() / fittedW.coerceAtLeast(1).toFloat()).coerceIn(0.80f, 1f)
                            val textSp2 = (textSp * ratio2 - 0.1f).coerceIn(9.8f, 13.0f)
                            val iconDp2 = (textSp2 + 1.2f).coerceIn(11.5f, 14.5f)
                            applyMetrics(textSp = textSp2, iconDp = iconDp2, iconGapDp = 1.5f, groupGapDp = 4.5f)
                        }
                    }
                }
            }
            super.onMeasure(widthMeasureSpec, heightMeasureSpec)
        }
    }

    private val statsRow = SingleLineAdaptiveStatsRow(context)
    private val playStatGroup = LinearLayout(context)
    private val statsPlayIcon = BvComponents.createIconView(context, R.drawable.ic_bili_play_16, 15, ColorRole.TextSecondary)
    private val statsPlayText = TextView(context)
    private val dmStatGroup = LinearLayout(context)
    private val statsDmIcon = BvComponents.createIconView(context, R.drawable.ic_bili_danmaku_16, 15, ColorRole.TextSecondary)
    private val statsDmText = TextView(context)
    private val statsDateText = TextView(context)
    private val onlineStatGroup = LinearLayout(context)
    private val statsOnlineIcon = BvComponents.createIconView(context, R.drawable.ic_people_16, 15, ColorRole.TextSecondary)
    private val statsOnlineText = TextView(context)
    private val actionBar = VideoActionBar(
        context = context,
        onLikeTap = { handleLikeTap() },
        onTripleLongPress = { handleTripleTap() },
        onDislikeTap = { handleDislikeTap() },
        onCoinTap = { handleCoinTap() },
        onFavoriteTap = { handleFavoriteTap() },
        onShareTap = { handleShareTap() },
    )
    private val descWrap = LinearLayout(context)
    private val descView = TextView(context)
    private val descMetaRow = LinearLayout(context)
    private val bvCopyChip = TextView(context)
    private val copyrightChip = TextView(context)
    private val tagsWrap = TagFlowLayout(context)
    private val partsHeaderRow = LinearLayout(context)
    private val partsHeaderIcon = BvComponents.createIconView(context, R.drawable.ic_eplist_16, 16, ColorRole.TextSecondary)
    private val partsHeader = TextView(context)
    private val partsHeaderChevron = BvComponents.createIconView(context, R.drawable.ic_chevron_down_16, 16, ColorRole.TextTertiary)
    private var partsExpanded = true
    private val partsScroll = HorizontalScrollView(context)
    private val partsStrip = LinearLayout(context)
    private val relatedDivider = View(context)

    private val commentsSlot = FrameLayout(context)
    private val commentsCardShadowView = CommentsCardShadowView(context)
    private val commentsBorderOverlay = View(context)
    private val commentsSheetSlot = FrameLayout(context)
    private val panelNav = PanelNavigationHost(context)
    private lateinit var commentsPanel: CommentsPanel
    private val portraitImageHost = FrameLayout(context).apply {
        clipChildren = true
        clipToPadding = true
        isClickable = false
        isFocusable = false
    }
    private val expandedInlineOverlay by lazy { InlineFullscreenOverlayContainer(context) }
    private var expandedInlineView: View? = null
    private var inlineSheetIsPortraitDetached = false
    private var inlineSheetHalfScreen = false
    private var inlineExpandAnimToken = 0
    private var inlineExpandAnimator: ValueAnimator? = null
    private var inlinePendingPreDraw: ViewTreeObserver.OnPreDrawListener? = null
    private val fullscreenBackdrop = View(context)
    private val playerCornerMask = VideoCornerMaskView(context)
    private val floatingBackBtn = BvComponents.createIconView(context, R.drawable.ic_chevron_left_20, 20, ColorRole.OnMedia)
    private val fsCommentsBackdrop = FrameLayout(context)
    private val fsCommentsDrawer = object : BvGlassView(
        context = context,
        radiusDp = 0f,
        tintRole = ColorRole.FullscreenCommentsScrim,
        opaqueFallbackRole = ColorRole.PlayerMenuScrimOpaque,
        borderRole = ColorRole.PlayerMenuBorder,
        blurRadiusPx = 10,
    ) {
        private var downRawX = 0f
        private var downRawY = 0f
        private var prevRawX = 0f
        private var prevEventMs = 0L
        private var smoothedVx = 0f
        private var dragging = false
        private var lockedOut = false
        private var dismissAnimating = false
        private val slop = android.view.ViewConfiguration.get(context).scaledTouchSlop

        override fun onInterceptTouchEvent(ev: android.view.MotionEvent): Boolean {
            if (dismissAnimating || panelNav.depth > 1 || BvOverlayBackBridge.dismissHandler != null) {
                dragging = false
                return false
            }
            when (ev.actionMasked) {
                android.view.MotionEvent.ACTION_DOWN -> {
                    downRawX = ev.rawX
                    downRawY = ev.rawY
                    prevRawX = ev.rawX
                    prevEventMs = ev.eventTime
                    smoothedVx = 0f
                    dragging = false
                    lockedOut = false
                }
                android.view.MotionEvent.ACTION_MOVE -> {
                    if (lockedOut) return false
                    val dx = ev.rawX - downRawX
                    val dy = ev.rawY - downRawY
                    if (kotlin.math.abs(dy) > slop && kotlin.math.abs(dy) >= kotlin.math.abs(dx)) {
                        lockedOut = true
                        return false
                    }
                    if (dx > slop && dx > kotlin.math.abs(dy) * 1.15f) {
                        dragging = true
                        prevRawX = ev.rawX
                        prevEventMs = ev.eventTime
                        parent?.requestDisallowInterceptTouchEvent(true)
                        return true
                    }
                }
                android.view.MotionEvent.ACTION_UP, android.view.MotionEvent.ACTION_CANCEL -> {
                    dragging = false
                    lockedOut = false
                }
            }
            return false
        }

        override fun onTouchEvent(ev: android.view.MotionEvent): Boolean {
            if (!dragging) return super.onTouchEvent(ev)
            val nowMs = ev.eventTime
            val dtMs = (nowMs - prevEventMs).coerceAtLeast(1L)
            if (ev.actionMasked == android.view.MotionEvent.ACTION_MOVE) {
                val instVx = (ev.rawX - prevRawX) * 1000f / dtMs.toFloat()
                smoothedVx = smoothedVx * 0.5f + instVx * 0.5f
                prevRawX = ev.rawX
                prevEventMs = nowMs

                val tx = (ev.rawX - downRawX).coerceAtLeast(0f)
                translationX = tx
                val w = width.coerceAtLeast(1).toFloat()
                fsCommentsBackdrop.alpha = (1f - (tx / w) * 0.85f).coerceIn(0.15f, 1f)
            } else if (ev.actionMasked == android.view.MotionEvent.ACTION_UP || ev.actionMasked == android.view.MotionEvent.ACTION_CANCEL) {
                dragging = false
                lockedOut = false
                val w = width.coerceAtLeast(1).toFloat()
                val shouldClose = ev.actionMasked == android.view.MotionEvent.ACTION_UP &&
                    (translationX > w * 0.25f || (smoothedVx > 600f && translationX > slop))
                if (shouldClose) {
                    if (BvTheme.reduceMotion) {
                        toggleFullscreenCommentsDrawer(false)
                    } else {
                        dismissAnimating = true
                        fsCommentsBackdrop.animate().alpha(0f).setDuration(150L).start()
                        animate().translationX(w)
                            .setDuration(150L)
                            .setInterpolator(android.view.animation.DecelerateInterpolator())
                            .withEndAction {
                                dismissAnimating = false
                                toggleFullscreenCommentsDrawer(false)
                            }
                            .start()
                    }
                } else {
                    fsCommentsBackdrop.animate().alpha(1f).setDuration(BvTheme.Motion.PANEL_MS).start()
                    animate().translationX(0f)
                        .setDuration(BvTheme.Motion.PANEL_MS)
                        .setInterpolator(android.view.animation.DecelerateInterpolator())
                        .start()
                }
            }
            return true
        }
    }
    private var fsCommentsOpen = false
    private var fsCommentsSyncedFirstGlass = false
    private val fsGlassHandler = Handler(Looper.getMainLooper())
    private val fsGlassRefreshRunnable = object : Runnable {
        override fun run() {
            if (!fsCommentsOpen || !isFullscreen) return
            val hasFrame = fsCommentsDrawer.hasCapturedSurfaceFrame()
            if (hasFrame && !fsCommentsSyncedFirstGlass) {
                fsCommentsSyncedFirstGlass = true
                commentsPanel.invalidateBottomBlur()
            }
            if (controller.exoPlayer.isPlaying || !hasFrame) {
                captureFullscreenCommentsGlass()
                fsGlassHandler.postDelayed(this, 33L)
            }
        }
    }
    private val sheetOverlay = FrameLayout(context)
    private var relatedRenderGen = 0
    private var socialSnapshot: SocialSnapshot? = null

    private var isLandscapeSplit = false
    private var isFullscreen = false
    private var enteredFullscreenFromPortrait = false
    private var pendingRotateFullscreenLayout = false
    private val pendingRotateFullscreenFallback = Runnable {
        if (isFullscreen && pendingRotateFullscreenLayout) {
            applyFullscreenVisualState()
        }
    }
    private val releaseTabletPortraitLockRunnable = Runnable {
        if (!isFullscreen && !hostDestroyed) {
            manualPortraitLock = false
            (context as? Activity)?.let { act ->
                if (act.requestedOrientation == ActivityInfo.SCREEN_ORIENTATION_PORTRAIT) {
                    act.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                }
            }
        }
    }
    private var darkGlassOverride = false
    private var portraitTabIndex = 0 // 0=intro, 1=comments
    private var descExpanded = false
    private var detail: VideoDetail? = null
    private var currentParts: List<VideoPart> = emptyList()
    private var activeCid: Long = initialCard.cid
    private val relatedItems = ArrayList<VideoCardItem>()
    private var currentTopInset = topInsetPx
    private var currentBottomInset = bottomInsetPx
    private var currentCopyright = 0
    private val currentTags = ArrayList<String>()
    private var enteredInLandscape = false
    private var fullscreenLockedLandscape = false
    private var hasSeenPhysicalLandscapeInFullscreen = false
    private var manualPortraitLock = false
    private var ignoreAutoFullscreenUntilMs = 0L
    private var orientationListener: OrientationEventListener? = null
    private var sensorLandscapeSinceMs = 0L
    private var sensorPortraitSinceMs = 0L
    private var loadJob: kotlinx.coroutines.Job? = null
    private var detailLoadGen = 0

    // Interactive pinch-to-fullscreen state across entire page
    private var pinchActive = false
    private var pinchInlineMode = false
    private var pinchDirectRotate = false
    private var pinchDirectRotateTriggered = false
    private var pinchAnimating = false
    private var pinchTargetFs = true
    private var pinchStartSpan = 1f
    private var pinchScale = 1f
    private var pinchProgress = 0f
    private var pinchDispatchedCancel = false
    private var pinchEmbeddedRect = Rect()
    private var playerCornerRadiusPx = 0f
    private val playerClipRect = Rect()
    private var pinchAnimator: ValueAnimator? = null
    private val pinchSpringInterpolator = PathInterpolator(0.22f, 1f, 0.36f, 1f)
    private val playerOutlineProvider = object : ViewOutlineProvider() {
        override fun getOutline(view: View, outline: Outline) {
            val l = if (!playerClipRect.isEmpty) playerClipRect.left else 0
            val t = if (!playerClipRect.isEmpty) playerClipRect.top else 0
            val r = if (!playerClipRect.isEmpty) playerClipRect.right else view.width
            val b = if (!playerClipRect.isEmpty) playerClipRect.bottom else view.height
            if (playerCornerRadiusPx > 0.5f) {
                outline.setRoundRect(l, t, r, b, playerCornerRadiusPx)
            } else {
                outline.setRect(l, t, r, b)
            }
        }
    }
    private var switchSnapshotOverlay: ImageView? = null
    private var switchSnapshotBmp: Bitmap? = null
    private fun clearSwitchTransitionOverlay() {
        val ov = switchSnapshotOverlay
        switchSnapshotOverlay = null
        if (ov != null) {
            ov.animate().setListener(null).cancel()
            ov.setImageDrawable(null)
            (ov.parent as? ViewGroup)?.removeView(ov)
        }
        val bmp = switchSnapshotBmp
        switchSnapshotBmp = null
        if (bmp != null && !bmp.isRecycled) {
            bmp.recycle()
        }
    }

    init {
        isClickable = true
        clipChildren = false

        rootColumns.clipChildren = true
        rootColumns.clipToPadding = true
        leftColumn.clipChildren = true
        leftColumn.clipToPadding = true
        infoRecycler.clipChildren = true
        infoRecycler.clipToPadding = false
        infoRecycler.isVerticalScrollBarEnabled = false
        infoRecycler.itemAnimator = null
        infoRecycler.layoutManager = infoLayoutManager
        infoRecycler.adapter = infoAdapter
        infoRecycler.setItemViewCacheSize(6)
        rootColumns.setPadding(0, effectiveTopInset(), 0, 0)
        commentsCardShadowView.visibility = GONE
        addView(commentsCardShadowView, LayoutParams(0, 0))
        addView(rootColumns, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        playerSlot.setBackgroundColor(Color.TRANSPARENT)
        playerSlot.outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(view: View, outline: Outline) {
                val r = if (isLandscapeSplit) BvTheme.dpF(BvTheme.Radius.SURFACE) else 0f
                if (r > 0f) outline.setRoundRect(0, 0, view.width, view.height, r)
                else outline.setRect(0, 0, view.width, view.height)
            }
        }
        playerSlot.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
            if (!isFullscreen && !pinchActive && !pinchAnimating) {
                post { if (!isFullscreen && !pinchActive && !pinchAnimating) syncPlayerBounds() }
            }
        }

        // Build info content header inside recycled infoRecycler
        infoContent.apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = RecyclerView.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
            setPadding(0, 0, 0, 0)
        }
        authorRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        authorAvatar.scaleType = ImageView.ScaleType.CENTER_CROP
        authorAvatarBox.addView(authorAvatar, FrameLayout.LayoutParams(BvTheme.dp(38), BvTheme.dp(38)))
        authorAvatarBox.addView(authorAvatarRing, FrameLayout.LayoutParams(BvTheme.dp(38), BvTheme.dp(38)))
        authorAvatarBox.setOnClickListener { openAuthorSpace(preferInline = true) }
        authorRow.addView(authorAvatarBox, LinearLayout.LayoutParams(BvTheme.dp(38), BvTheme.dp(38)).apply {
            marginEnd = BvTheme.dp(10)
        })
        authorMetaCol.apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = BvTheme.dp(38)
            setOnClickListener { openAuthorSpace(preferInline = true) }
        }
        authorName.apply {
            text = initialCard.authorName
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        if (initialCard.authorFace.isNotBlank()) {
            BvImageLoader.loadAvatar(authorAvatar, initialCard.authorFace)
        }
        authorFansView.apply {
            text = " "
            alpha = 0f
            maxLines = 1
            visibility = INVISIBLE
        }
        authorMetaCol.addView(authorName, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        authorMetaCol.addView(authorFansView, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(1)
        })
        authorRow.addView(authorMetaCol, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))

        watchLaterBtn.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = BvTheme.dp(30)
            setPadding(BvTheme.dp(11), BvTheme.dp(5), BvTheme.dp(11), BvTheme.dp(5))
            watchLaterText.text = "稍后再看"
            addView(watchLaterIcon, LinearLayout.LayoutParams(BvTheme.dp(16), BvTheme.dp(16)).apply {
                marginEnd = BvTheme.dp(4)
            })
            addView(watchLaterText, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { handleWatchLaterTap() }
        }
        authorRow.addView(watchLaterBtn, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            marginEnd = BvTheme.dp(8)
        })

        followBtn.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            minimumHeight = BvTheme.dp(30)
            setPadding(BvTheme.dp(13), BvTheme.dp(5), BvTheme.dp(13), BvTheme.dp(5))
            followLabel.text = "关注"
            addView(followIcon, LinearLayout.LayoutParams(BvTheme.dp(14), BvTheme.dp(14)).apply {
                marginEnd = BvTheme.dp(3)
            })
            addView(followLabel, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { handleFollowTap() }
        }
        authorRow.addView(followBtn, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        infoContent.addView(authorRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            bottomMargin = BvTheme.dp(10)
        })

        titleRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.TOP
            setOnClickListener { toggleDescExpanded() }
        }
        titleView.text = initialCard.title
        titleRow.addView(titleView, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f).apply {
            marginEnd = BvTheme.dp(8)
        })
        descChevronBtn.apply {
            visibility = VISIBLE
            setPadding(BvTheme.dp(2), BvTheme.dp(3), BvTheme.dp(2), BvTheme.dp(3))
        }
        titleRow.addView(descChevronBtn, LinearLayout.LayoutParams(BvTheme.dp(24), BvTheme.dp(26)))
        infoContent.addView(titleRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            bottomMargin = BvTheme.dp(6)
        })

        statsPlayText.text = BvComponents.formatCount(initialCard.viewCount)
        statsDmText.text = BvComponents.formatCount(initialCard.danmakuCount)
        playStatGroup.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(statsPlayIcon, LinearLayout.LayoutParams(BvTheme.dp(15), BvTheme.dp(15)).apply {
                marginEnd = BvTheme.dpF(3.5f).roundToInt()
            })
            addView(statsPlayText, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        }
        dmStatGroup.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(statsDmIcon, LinearLayout.LayoutParams(BvTheme.dp(15), BvTheme.dp(15)).apply {
                marginEnd = BvTheme.dpF(3.5f).roundToInt()
            })
            addView(statsDmText, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        }
        onlineStatGroup.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            visibility = GONE
            addView(statsOnlineIcon, LinearLayout.LayoutParams(BvTheme.dp(15), BvTheme.dp(15)).apply {
                marginEnd = BvTheme.dpF(3.5f).roundToInt()
            })
            addView(statsOnlineText, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        }
        statsPlayText.maxLines = 1
        statsDmText.maxLines = 1
        statsDateText.maxLines = 1
        statsOnlineText.maxLines = 1
        statsRow.addView(playStatGroup, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        statsRow.addView(dmStatGroup, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        statsRow.addView(statsDateText, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        statsRow.addView(onlineStatGroup, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        infoContent.addView(statsRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            bottomMargin = BvTheme.dp(8)
        })

        descWrap.apply {
            orientation = LinearLayout.VERTICAL
            visibility = GONE
            setPadding(0, BvTheme.dp(4), 0, BvTheme.dp(10))
        }
        descMetaRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        bvCopyChip.apply {
            text = initialCard.bvid
            setPadding(BvTheme.dp(9), BvTheme.dp(3), BvTheme.dp(9), BvTheme.dp(3))
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                val bvid = detail?.bvid?.ifBlank { initialCard.bvid } ?: initialCard.bvid
                if (bvid.isNotBlank()) {
                    val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                    cm?.setPrimaryClip(ClipData.newPlainText("BV", bvid))
                    BvComponents.showToast(this@VideoDetailPage, "已复制 $bvid")
                }
            }
        }
        copyrightChip.apply {
            visibility = GONE
            setPadding(BvTheme.dp(9), BvTheme.dp(3), BvTheme.dp(9), BvTheme.dp(3))
        }
        descMetaRow.addView(bvCopyChip, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            marginEnd = BvTheme.dp(8)
        })
        descMetaRow.addView(copyrightChip)
        descWrap.addView(descMetaRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            bottomMargin = BvTheme.dp(8)
        })
        descView.setPadding(0, 0, 0, BvTheme.dp(8))
        descWrap.addView(descView, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        tagsWrap.visibility = GONE
        descWrap.addView(tagsWrap, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        infoContent.addView(descWrap, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        infoContent.addView(actionBar, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(2)
            bottomMargin = BvTheme.dp(6)
        })

        partsHeaderRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            visibility = GONE
            setPadding(0, BvTheme.dp(6), 0, BvTheme.dp(8))
            setOnClickListener {
                partsExpanded = !partsExpanded
                partsScroll.visibility = if (partsExpanded) VISIBLE else GONE
                if (BvTheme.reduceMotion) {
                    partsHeaderChevron.rotation = if (partsExpanded) 180f else 0f
                } else {
                    partsHeaderChevron.animate().rotation(if (partsExpanded) 180f else 0f).setDuration(180L).start()
                }
            }
        }
        partsHeaderRow.addView(partsHeaderIcon, LinearLayout.LayoutParams(BvTheme.dp(16), BvTheme.dp(16)).apply {
            marginEnd = BvTheme.dp(6)
        })
        partsHeader.text = "选集"
        partsHeaderRow.addView(partsHeader, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        partsHeaderChevron.rotation = 180f
        partsHeaderRow.addView(partsHeaderChevron, LinearLayout.LayoutParams(BvTheme.dp(16), BvTheme.dp(16)))
        infoContent.addView(partsHeaderRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        partsStrip.orientation = LinearLayout.HORIZONTAL
        partsScroll.apply {
            visibility = GONE
            isHorizontalScrollBarEnabled = false
            addView(partsStrip)
        }
        infoContent.addView(partsScroll, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            bottomMargin = BvTheme.dp(14)
        })

        relatedDivider.visibility = GONE
        infoContent.addView(relatedDivider, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 1).apply {
            topMargin = BvTheme.dp(4)
            bottomMargin = BvTheme.dp(4)
        })
        infoRecycler.setPadding(0, BvTheme.dp(12), 0, BvTheme.dp(24) + currentBottomInset)
        infoBottomBlur.attachRecyclerView(infoRecycler)
        infoBottomBlur.addView(infoRecycler, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        // Option A Portrait Tab Bar: back (<) + [简介 | 评论] + [▶ 立即播放] aligned cleanly in one 42dp row
        portraitTabWrap.clipChildren = true
        portraitTabBar.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            clipChildren = true
            setPadding(BvTheme.dp(8), 0, BvTheme.dp(8), 0)
        }
        introTabBtn.apply {
            text = "简介"
            gravity = Gravity.CENTER
            setPadding(BvTheme.dp(14), 0, BvTheme.dp(14), 0)
            setOnClickListener { selectPortraitTab(0, animated = true) }
        }
        commentTabBtn.apply {
            text = "评论"
            gravity = Gravity.CENTER
            setPadding(BvTheme.dp(14), 0, BvTheme.dp(14), 0)
            setOnClickListener {
                if (portraitTabIndex == 1 && panelNav.depth > 1) {
                    panelNav.popToRoot(animated = true)
                } else {
                    selectPortraitTab(1, animated = true)
                }
            }
        }
        portraitTabBar.addView(introTabBtn, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.MATCH_PARENT))
        portraitTabBar.addView(commentTabBtn, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.MATCH_PARENT))

        portraitTabWrap.addView(portraitTabBar, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        portraitTabWrap.addView(portraitTabIndicator, LayoutParams(BvTheme.dp(28), BvTheme.dpF(2.5f).toInt().coerceAtLeast(3)).apply {
            gravity = Gravity.BOTTOM or Gravity.START
            bottomMargin = BvTheme.dp(1)
        })
        portraitTabBar.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
            if (portraitTabAnim == null) {
                syncPortraitTabIndicator(animated = false)
            }
        }
        portraitTabWrap.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
            if (portraitTabAnim == null) {
                syncPortraitTabIndicator(animated = false)
            }
        }

        portraitCollapseBackBtn.apply {
            visibility = GONE
            alpha = 0f
            setPadding(BvTheme.dp(6), BvTheme.dp(6), BvTheme.dp(6), BvTheme.dp(6))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { onBack() }
        }
        portraitTabWrap.addView(
            portraitCollapseBackBtn,
            LayoutParams(BvTheme.dp(30), BvTheme.dp(30), Gravity.START or Gravity.CENTER_VERTICAL).apply {
                marginStart = BvTheme.dp(6)
            },
        )
        portraitResumePill.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(BvTheme.dp(12), 0, BvTheme.dp(12), 0)
            visibility = GONE
            alpha = 0f
            isClickable = false
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                if (!isLandscapeSplit && !isFullscreen && portraitCollapsePx > BvTheme.dp(12)) {
                    resumeAndExpandFromCollapsed()
                }
            }
        }
        portraitResumePill.addView(portraitResumeIcon, LinearLayout.LayoutParams(BvTheme.dp(10), BvTheme.dp(10)).apply {
            marginEnd = BvTheme.dp(5)
        })
        portraitResumeLabel.apply {
            text = "立即播放"
            maxLines = 1
            includeFontPadding = false
            ellipsize = TextUtils.TruncateAt.END
        }
        portraitResumePill.addView(portraitResumeLabel, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        portraitTabWrap.addView(
            portraitResumePill,
            LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(28), Gravity.END or Gravity.CENTER_VERTICAL).apply {
                marginEnd = BvTheme.dp(12)
            },
        )

        fsCommentsBackdrop.apply {
            visibility = GONE
            setBackgroundColor(BvTheme.color(ColorRole.Overlay))
            setOnClickListener { toggleFullscreenCommentsDrawer(false) }
        }
        fsCommentsDrawer.apply {
            isClickable = true
            setShadowEnabled(false)
        }
        commentsSheetSlot.visibility = GONE
        commentsBorderOverlay.apply {
            isClickable = false
            isFocusable = false
        }
        commentsSlot.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
            syncCommentsCardShadowBounds()
        }
        commentsPanel = CommentsPanel(
            context = context,
            onSearchWord = { kw -> openInlineOrExternalSearch(kw) },
            onCountUpdated = { count ->
                commentTabBtn.text = if (count > 0) "评论 ${BvComponents.formatCount(count.toLong())}" else "评论"
            },
            onAuthorTap = { mid -> openInlineOrExternalUserSpace(mid, "", "") },
            hostRootForToast = this,
            onOpenUrl = { raw -> openLinkTarget(raw) },
            onPushReplyPanel = { detailPanel -> panelNav.push(detailPanel) },
            onPopReplyPanel = { panelNav.pop(animated = true) },
            imageViewerHostProvider = {
                when {
                    fsCommentsOpen -> fsCommentsDrawer
                    inlineMode && !isFullscreen -> inlineImageViewerHostProvider?.invoke() ?: rightColumnImageHost()
                    else -> rightColumnImageHost()
                }
            },
            isInlineImageViewer = {
                (inlineMode && !isFullscreen && inlineImageViewerHostProvider != null) ||
                    isRightColumnInlineImage()
            },
            onTimestampSeek = { sec -> seekFromCommentTimestamp(sec) },
            videoDurationSecProvider = {
                (currentParts.firstOrNull { it.cid == activeCid }?.durationSec?.takeIf { it > 0L }
                    ?: detail?.durationSec?.takeIf { it > 0L }
                    ?: initialCard.durationSeconds).coerceAtLeast(0L)
            },
        )
        panelNav.onStackChanged = {
            if (!inlineMode) {
                pauseNonTopInlineVideosInPanelNav()
            }
            syncPortraitPlayerCollapse()
        }
        panelNav.onTransitionProgress = { progress ->
            portraitDetailProgress = progress.coerceIn(0f, 1f)
            syncPortraitPlayerCollapse()
        }
        panelNav.setRoot(commentsPanel)

        fsCommentsBackdrop.addView(
            fsCommentsDrawer,
            LayoutParams(fullscreenCommentsDrawerWidthPx(), LayoutParams.MATCH_PARENT, Gravity.END),
        )
        expandedInlineOverlay.apply {
            visibility = GONE
            isClickable = true
        }
        addView(expandedInlineOverlay, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        // Fullscreen black backdrop + PERMANENT top-level PlayerView + floating circular back button
        fullscreenBackdrop.apply {
            setBackgroundColor(BvTheme.PURE_BLACK)
            alpha = 0f
            visibility = GONE
            isClickable = true
        }
        addView(fullscreenBackdrop, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        playerView.outlineProvider = playerOutlineProvider
        playerView.controlsVisibilityListener = { visible ->
            val collapseP = if (!isLandscapeSplit && portraitBasePlayerH > 0) {
                portraitCollapsePx.toFloat() / portraitBasePlayerH.toFloat()
            } else {
                0f
            }
            floatingBackBtn.visibility = if (!isFullscreen && !pinchActive && !visible && collapseP <= 0.12f) VISIBLE else GONE
        }
        controller.exoPlayer.addListener(object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (isPlaying && !isLandscapeSplit && !isFullscreen && portraitCollapsePx > 0) {
                    animatePortraitCollapseTo(0)
                }
                if (isPlaying && fsCommentsOpen && isFullscreen) {
                    fsGlassHandler.removeCallbacks(fsGlassRefreshRunnable)
        removeCallbacks(pendingRotateFullscreenFallback)
        removeCallbacks(releaseTabletPortraitLockRunnable)
                    fsGlassHandler.post(fsGlassRefreshRunnable)
                }
            }
        })
        addView(playerView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        playerCornerMask.visibility = GONE
        addView(playerCornerMask, LayoutParams(0, 0))

        floatingBackBtn.apply {
            visibility = GONE
            setPadding(BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { onBack() }
        }
        addView(floatingBackBtn, LayoutParams(BvTheme.dp(36), BvTheme.dp(36), Gravity.TOP or Gravity.START))

        addView(fsCommentsBackdrop, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        sheetOverlay.visibility = GONE
        addView(sheetOverlay, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        playerView.bindMetadata(initialCard.title, initialCard.coverUrl)

        if (inlineMode) {
            enterTransitionGate.complete(Unit)
        } else {
            postDelayed({ enterTransitionGate.complete(Unit) }, 420L)
        }

        enteredInLandscape = isPhoneFormFactor() && (
            isConfigLandscape() || resources.displayMetrics.widthPixels > resources.displayMetrics.heightPixels
            )
        applyLayoutMode(resources.configuration.screenWidthDp)
        applyTheme()
        post {
            if (hostDestroyed) return@post
            playerView.startTicking()
            loadAllData()
        }
    }

    private fun isPhoneFormFactor(): Boolean = !inlineMode && resources.configuration.smallestScreenWidthDp < 600

    private fun isVerticalVideo(): Boolean =
        playerView.getVideoAspectRatio() in 0.05f..0.85f

    private fun isVerticalPhoneVideo(): Boolean =
        isPhoneFormFactor() && isVerticalVideo()

    private fun applyFullscreenVisualState() {
        removeCallbacks(pendingRotateFullscreenFallback)
        pendingRotateFullscreenLayout = false
        commentsCardShadowView.visibility = GONE
        rootColumns.alpha = 0f
        rootColumns.visibility = INVISIBLE
        if (inlineMode) {
            onInlineFullscreenChanged?.invoke(this, true)
        }
        syncPlayerBounds()
        post { if (isFullscreen) syncPlayerBounds() }
    }

    private fun isConfigLandscape(): Boolean =
        resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE

    private fun ensureOrientationListener() {
        if (orientationListener != null || !isPhoneFormFactor() || hostDestroyed) return
        val listener = object : OrientationEventListener(context) {
            override fun onOrientationChanged(deg: Int) {
                if (deg == ORIENTATION_UNKNOWN || hostDestroyed || !isAttachedToWindow) return
                val isPhysLandscape = (deg in 60..120) || (deg in 240..300)
                val isPhysPortrait = (deg <= 30) || (deg >= 330)
                if (!isPhysLandscape && !isPhysPortrait) return
                val now = SystemClock.uptimeMillis()
                if (isPhysLandscape) {
                    sensorPortraitSinceMs = 0L
                    if (sensorLandscapeSinceMs == 0L) sensorLandscapeSinceMs = now
                } else {
                    sensorLandscapeSinceMs = 0L
                    if (sensorPortraitSinceMs == 0L) sensorPortraitSinceMs = now
                }
                if (isFullscreen && fullscreenLockedLandscape && !isVerticalPhoneVideo() && !pinchActive && !pinchAnimating) {
                    if (isPhysLandscape && now - sensorLandscapeSinceMs >= 200L) {
                        hasSeenPhysicalLandscapeInFullscreen = true
                    } else if (isPhysPortrait && hasSeenPhysicalLandscapeInFullscreen && now - sensorPortraitSinceMs >= 300L) {
                        setFullscreen(false, fromSensorRotation = true)
                    }
                } else if (!isFullscreen && manualPortraitLock && isPhysPortrait && now - sensorPortraitSinceMs >= 300L) {
                    manualPortraitLock = false
                    (context as? Activity)?.let { act ->
                        if (act.requestedOrientation != ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED) {
                            act.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                        }
                    }
                }
            }
        }
        orientationListener = listener
        if (listener.canDetectOrientation()) {
            listener.enable()
        }
    }

    private fun disableOrientationListener() {
        orientationListener?.disable()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (!hostDestroyed) ensureOrientationListener()
    }

    override fun onDetachedFromWindow() {
        removeCallbacks(pendingRotateFullscreenFallback)
        removeCallbacks(releaseTabletPortraitLockRunnable)
        pendingRotateFullscreenLayout = false
        cancelInlineExpandMotion()
        clearSwitchTransitionOverlay()
        playerView.restoreSystemBrightness()
        disableOrientationListener()
        super.onDetachedFromWindow()
    }

    override fun onVisibilityChanged(changedView: View, visibility: Int) {
        super.onVisibilityChanged(changedView, visibility)
        if (changedView === this) {
            if (visibility != VISIBLE) {
                playerView.restoreSystemBrightness()
                disableOrientationListener()
            } else if (!hostDestroyed) {
                ensureOrientationListener()
            }
        }
    }

    override fun onWindowVisibilityChanged(visibility: Int) {
        super.onWindowVisibilityChanged(visibility)
        if (visibility == VISIBLE && !hostDestroyed) {
            ensureOrientationListener()
        } else {
            disableOrientationListener()
        }
    }

    private fun handlePhoneOrientationMetrics(isLandscapeNow: Boolean): Boolean {
        if (!isPhoneFormFactor() || pinchActive || pinchAnimating) return false
        if (!isLandscapeNow) {
            enteredInLandscape = false
            ignoreAutoFullscreenUntilMs = 0L
            if (isFullscreen && !fullscreenLockedLandscape && !isVerticalPhoneVideo()) {
                setFullscreen(false, fromSensorRotation = true)
                return true
            }
        } else {
            if (!isFullscreen && !enteredInLandscape && !manualPortraitLock &&
                SystemClock.uptimeMillis() >= ignoreAutoFullscreenUntilMs &&
                !hasActiveImageViewer() && expandedInlineOverlay.visibility != VISIBLE
            ) {
                setFullscreen(true, fromSensorRotation = true)
                return true
            }
        }
        return false
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w > 0 && (w != oldw || h != oldh)) {
            if (fsCommentsOpen) {
                (fsCommentsDrawer.layoutParams as? LayoutParams)?.let { lp ->
                    val targetW = fullscreenCommentsDrawerWidthPx()
                    if (lp.width != targetW) {
                        lp.width = targetW
                        fsCommentsDrawer.layoutParams = lp
                    }
                }
            }
            val wDp = (w / resources.displayMetrics.density).roundToInt()
            val isFullscreenNow = isFullscreen
            BvLogManager.i(
                "[Interaction] VideoDetail sizeChanged ${oldw}x${oldh} -> ${w}x${h} (wDp=$wDp) fs=$isFullscreenNow split=$isLandscapeSplit",
            )
            if (handlePhoneOrientationMetrics(w > h)) {
                return
            }
            if (isFullscreen) {
                if (pendingRotateFullscreenLayout) {
                    applyFullscreenVisualState()
                } else {
                    syncPlayerBounds()
                    post { if (isFullscreen) syncPlayerBounds() }
                }
            } else {
                applyLayoutMode(wDp)
                post { if (!isFullscreen && !pinchActive && !pinchAnimating) syncPlayerBounds() }
            }
        }
    }

    fun updateLayoutMetrics(widthDp: Int, topInsetPx: Int, bottomInsetPx: Int) {
        currentTopInset = topInsetPx
        currentBottomInset = bottomInsetPx
        if (handlePhoneOrientationMetrics(isConfigLandscape())) {
            return
        }
        if (!isFullscreen) {
            applyLayoutMode(widthDp)
            post { if (!isFullscreen && !pinchActive && !pinchAnimating) syncPlayerBounds() }
        }
    }

    private fun effectiveTopInset(): Int = if (inlineMode && !isFullscreen) 0 else currentTopInset

    private fun dismissInlineImageViewersIn(container: ViewGroup) {
        for (i in container.childCount - 1 downTo 0) {
            val child = container.getChildAt(i)
            if (child is ImageViewerOverlay) {
                container.removeViewAt(i)
            }
        }
    }

    private fun rightColumnImageHost(): ViewGroup = when {
        fsCommentsOpen -> fsCommentsDrawer
        isLandscapeSplit -> commentsSlot
        else -> portraitImageHost
    }

    private fun isRightColumnInlineImage(): Boolean = true

    private fun computePortraitBasePlayerH(wPx: Int, hPx: Int): Int {
        val effW = if (!inlineMode && isPhoneFormFactor() && hPx > 0 && wPx > hPx) {
            minOf(wPx, hPx)
        } else {
            wPx.coerceAtLeast(1)
        }
        return (effW * 9f / 16f).roundToInt().coerceAtLeast(BvTheme.dp(180))
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        if (!isFullscreen && !pinchActive && !pinchAnimating && !isLandscapeSplit && rootColumns.childCount > 0) {
            val w = MeasureSpec.getSize(widthMeasureSpec)
            val h = MeasureSpec.getSize(heightMeasureSpec)
            if (w > 0 && h > 0) {
                val safeBaseH = computePortraitBasePlayerH(w, h)
                portraitBasePlayerH = safeBaseH
                val maxCollapse = (safeBaseH - collapsedBarHeightPx().coerceAtMost(safeBaseH)).coerceAtLeast(0)
                portraitCollapsePx = portraitCollapsePx.coerceIn(0, maxCollapse)
                val targetH = (safeBaseH - portraitCollapsePx).coerceAtLeast(
                    collapsedBarHeightPx().coerceAtMost(safeBaseH),
                )
                val collapseP = if (maxCollapse > 0) {
                    (portraitCollapsePx.toFloat() / maxCollapse.toFloat()).coerceIn(0f, 1f)
                } else {
                    0f
                }
                val collapsedHidden = !inlineMode && collapseP >= 0.96f
                val layoutH = if (collapsedHidden) 0 else targetH
                val lp = playerView.layoutParams as? LayoutParams
                val topPx = effectiveTopInset()
                if (lp != null && (lp.width != w || lp.height != layoutH || lp.leftMargin != 0 || lp.topMargin != topPx)) {
                    lp.width = w
                    lp.height = layoutH
                    lp.leftMargin = 0
                    lp.topMargin = topPx
                }
            }
        } else if (isFullscreen && !pinchActive && !pinchAnimating) {
            val w = MeasureSpec.getSize(widthMeasureSpec)
            val h = MeasureSpec.getSize(heightMeasureSpec)
            if (!pendingRotateFullscreenLayout || (w > 0 && h > 0 && w >= h)) {
                val lp = playerView.layoutParams as? LayoutParams
                if (lp != null && (lp.width != LayoutParams.MATCH_PARENT || lp.height != LayoutParams.MATCH_PARENT || lp.leftMargin != 0 || lp.topMargin != 0)) {
                    lp.width = LayoutParams.MATCH_PARENT
                    lp.height = LayoutParams.MATCH_PARENT
                    lp.leftMargin = 0
                    lp.topMargin = 0
                }
            }
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    private fun applyLayoutMode(widthDp: Int) {
        val dm = resources.displayMetrics
        val preResizeStale = width > 0 && height > 0 && isConfigLandscape() != (width > height)
        val wPx = if (preResizeStale || width <= 0) dm.widthPixels else width
        val hPx = if (preResizeStale || height <= 0) dm.heightPixels else height
        val isLandscapeNow = isConfigLandscape() || wPx > hPx
        val foldableTabletSplit = !inlineMode && BvPlaybackSettings.isFoldableTabletModeActive(widthDp)
        val wantSplit = if (foldableTabletSplit) {
            true
        } else if (isPhoneFormFactor()) {
            if (!isLandscapeNow) {
                enteredInLandscape = false
            }
            enteredInLandscape && ((wPx > hPx && widthDp >= 560) || widthDp >= 820)
        } else {
            !inlineMode && ((wPx > hPx && widthDp >= 560) || widthDp >= 820)
        }
        if (rootColumns.childCount > 0 && wantSplit == isLandscapeSplit) {
            updateColumnPaddings(wantSplit, wPx, hPx)
            post { if (!isFullscreen && !pinchActive && !pinchAnimating) syncPlayerBounds() }
            return
        }
        BvLogManager.i(
            "[Interaction] VideoDetail layoutMode split=$wantSplit wDp=$widthDp size=${wPx}x${hPx} tabletMode=$foldableTabletSplit",
        )
        isLandscapeSplit = wantSplit
        if (wantSplit && inlineSheetIsPortraitDetached) {
            dismissPortraitInlineSheet(immediate = true)
        }

        dismissInlineImageViewersIn(portraitImageHost)
        dismissInlineImageViewersIn(portraitPager)
        dismissInlineImageViewersIn(commentsSlot)

        (infoBottomBlur.parent as? ViewGroup)?.removeView(infoBottomBlur)
        (panelNav.parent as? ViewGroup)?.removeView(panelNav)
        (portraitTabWrap.parent as? ViewGroup)?.removeView(portraitTabWrap)
        (tabDivider.parent as? ViewGroup)?.removeView(tabDivider)
        (portraitPager.parent as? ViewGroup)?.removeView(portraitPager)
        (portraitImageHost.parent as? ViewGroup)?.removeView(portraitImageHost)
        (playerSlot.parent as? ViewGroup)?.removeView(playerSlot)
        (leftColumn.parent as? ViewGroup)?.removeView(leftColumn)
        (commentsSlot.parent as? ViewGroup)?.removeView(commentsSlot)
        (portraitCollapsibleLayout.parent as? ViewGroup)?.removeView(portraitCollapsibleLayout)
        portraitCollapsibleLayout.removeAllViews()
        rootColumns.removeAllViews()

        if (wantSplit) {
            portraitCollapseAnimator?.cancel()
            portraitCollapsePx = 0
            portraitBasePlayerH = 0
            playerView.visibility = VISIBLE
            playerView.setCollapseOverlayProgress(0f)
            portraitCollapseBackBtn.visibility = GONE
            portraitCollapseBackBtn.alpha = 0f
            portraitResumePill.visibility = GONE
            portraitResumePill.alpha = 0f
            portraitResumePill.isClickable = false
            introTabBtn.translationX = 0f
            commentTabBtn.translationX = 0f

            val compactTablet = wPx < BvTheme.dp(780)
            val leadPx = BvTheme.dp(if (compactTablet) 14 else 24)
            val trailPx = BvTheme.dp(if (compactTablet) 12 else 16)
            val topPx = maxOf(BvTheme.dp(16), currentTopInset)
            val gutterPx = BvTheme.dp(if (compactTablet) 12 else 20)
            val rightW = if (compactTablet) {
                (wPx * 0.41f).toInt().coerceIn(BvTheme.dp(248), BvTheme.dp(340))
            } else {
                minOf(BvTheme.dp(416), (wPx * 0.42f).toInt())
            }
            val leftW = (wPx - leadPx - trailPx - gutterPx - rightW).coerceAtLeast(BvTheme.dp(240))
            val playerH = (leftW * 9f / 16f).roundToInt().coerceAtLeast(BvTheme.dp(150))

            rootColumns.orientation = LinearLayout.HORIZONTAL
            rootColumns.setPadding(leadPx, topPx, trailPx, 0)

            infoBottomBlur.visibility = VISIBLE
            infoBottomBlur.translationX = 0f
            infoRecycler.setPadding(0, BvTheme.dp(12), 0, BvTheme.dp(24) + currentBottomInset)
            panelNav.visibility = VISIBLE
            panelNav.translationX = 0f
            leftColumn.orientation = LinearLayout.VERTICAL
            leftColumn.removeAllViews()
            playerSlot.clipToOutline = true
            leftColumn.addView(playerSlot, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, playerH))
            leftColumn.addView(infoBottomBlur, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
            rootColumns.addView(leftColumn, LinearLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, 1f))

            (commentsSheetSlot.parent as? ViewGroup)?.removeView(commentsSheetSlot)
            (commentsBorderOverlay.parent as? ViewGroup)?.removeView(commentsBorderOverlay)
            commentsSlot.addView(panelNav, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            commentsSlot.addView(commentsSheetSlot, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            commentsSlot.addView(commentsBorderOverlay, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            commentsBorderOverlay.visibility = VISIBLE
            commentsSlot.clipToOutline = true
            BvComponents.styleSurfaceCard(commentsSlot, BvTheme.Radius.PANEL, useTranslucentWhenWallpaper = false)
            panelNav.setSurfaceCardStyle(false)
            commentsPanel.setInsideSurfaceCard(true)
            commentsPanel.setCompactMode(false)
            rootColumns.addView(
                commentsSlot,
                LinearLayout.LayoutParams(rightW, LayoutParams.MATCH_PARENT).apply {
                    marginStart = gutterPx
                    bottomMargin = maxOf(BvTheme.dp(16), currentBottomInset)
                },
            )
            post { syncCommentsCardShadowBounds() }
        } else {
            val topPad = effectiveTopInset()
            val playerH = computePortraitBasePlayerH(wPx, hPx)
            portraitBasePlayerH = playerH
            portraitCollapsePx = portraitCollapsePx.coerceIn(0, playerH)
            rootColumns.orientation = LinearLayout.VERTICAL
            rootColumns.setPadding(0, topPad, 0, 0)
            infoRecycler.setPadding(BvTheme.dp(16), BvTheme.dp(12), BvTheme.dp(16), BvTheme.dp(24) + currentBottomInset)

            commentsSlot.background = null
            commentsSlot.elevation = 0f
            commentsSlot.clipToOutline = false
            commentsBorderOverlay.visibility = GONE
            commentsCardShadowView.visibility = GONE
            (commentsSheetSlot.parent as? ViewGroup)?.removeView(commentsSheetSlot)
            (commentsBorderOverlay.parent as? ViewGroup)?.removeView(commentsBorderOverlay)
            panelNav.setSurfaceCardStyle(false)
            panelNav.setTransparentBackground(inlineMode)
            commentsPanel.setInsideSurfaceCard(inlineMode)
            commentsPanel.setCompactMode(!fsCommentsOpen)

            portraitPager.removeAllViews()
            portraitPager.addView(infoBottomBlur, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            portraitPager.addView(panelNav, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

            playerSlot.clipToOutline = false
            portraitCollapsibleLayout.addView(playerSlot, LayoutParams(LayoutParams.MATCH_PARENT, playerH))
            portraitCollapsibleLayout.addView(portraitTabWrap, LayoutParams(LayoutParams.MATCH_PARENT, if (inlineMode) BvTheme.dp(38) else BvTheme.dp(42)))
            tabDivider.visibility = GONE
            portraitCollapsibleLayout.addView(tabDivider, LayoutParams(LayoutParams.MATCH_PARENT, 1))
            portraitCollapsibleLayout.addView(portraitPager, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            portraitCollapsibleLayout.addView(portraitImageHost, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            rootColumns.addView(portraitCollapsibleLayout, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
            selectPortraitTab(portraitTabIndex, animated = false)
            syncPortraitPlayerCollapse()
        }
        post { if (!isFullscreen && !pinchActive && !pinchAnimating) syncPlayerBounds() }
    }

    private fun updateColumnPaddings(split: Boolean, wPx: Int, hPx: Int = height.takeIf { it > 0 } ?: resources.displayMetrics.heightPixels) {
        if (split) {
            val compactTablet = wPx < BvTheme.dp(780)
            val leadPx = BvTheme.dp(if (compactTablet) 14 else 24)
            val trailPx = BvTheme.dp(if (compactTablet) 12 else 16)
            val topPx = maxOf(BvTheme.dp(16), currentTopInset)
            val gutterPx = BvTheme.dp(if (compactTablet) 12 else 20)
            val rightW = if (compactTablet) {
                (wPx * 0.41f).toInt().coerceIn(BvTheme.dp(248), BvTheme.dp(340))
            } else {
                minOf(BvTheme.dp(416), (wPx * 0.42f).toInt())
            }
            val leftW = (wPx - leadPx - trailPx - gutterPx - rightW).coerceAtLeast(BvTheme.dp(240))
            val playerH = (leftW * 9f / 16f).roundToInt().coerceAtLeast(BvTheme.dp(150))
            rootColumns.setPadding(leadPx, topPx, trailPx, 0)
            infoRecycler.setPadding(0, BvTheme.dp(12), 0, BvTheme.dp(24) + currentBottomInset)
            (playerSlot.layoutParams as? LinearLayout.LayoutParams)?.let {
                if (it.height != playerH) { it.height = playerH; playerSlot.layoutParams = it }
            }
            (commentsSlot.layoutParams as? LinearLayout.LayoutParams)?.let {
                it.width = rightW
                it.marginStart = gutterPx
                it.bottomMargin = maxOf(BvTheme.dp(16), currentBottomInset)
                commentsSlot.layoutParams = it
            }
        } else {
            val playerH = computePortraitBasePlayerH(wPx, hPx)
            portraitBasePlayerH = playerH
            val minCollapsedPlayerH = collapsedBarHeightPx().coerceAtMost(playerH)
            portraitCollapsePx = portraitCollapsePx.coerceIn(0, (playerH - minCollapsedPlayerH).coerceAtLeast(0))
            rootColumns.setPadding(0, effectiveTopInset(), 0, 0)
            infoRecycler.setPadding(BvTheme.dp(16), BvTheme.dp(12), BvTheme.dp(16), BvTheme.dp(24) + currentBottomInset)
            portraitCollapsibleLayout.requestLayout()
            syncPortraitPlayerCollapse()
        }
    }

    private fun computePlayerSlotRect(): Rect {
        val r = Rect()
        if (!isLandscapeSplit) {
            val dm = resources.displayMetrics
            val preResizeStale = width > 0 && height > 0 && isConfigLandscape() != (width > height)
            val wPx = if (preResizeStale || width <= 0) dm.widthPixels else width
            val hPx = if (preResizeStale || height <= 0) dm.heightPixels else height
            val safeBaseH = computePortraitBasePlayerH(wPx, hPx)
            portraitBasePlayerH = safeBaseH
            portraitCollapsePx = portraitCollapsePx.coerceIn(0, maxPortraitCollapsePx())
            val topPx = effectiveTopInset()
            r.set(0, topPx, wPx, topPx + safeBaseH)
            return r
        }
        if (playerSlot.width > 0 && playerSlot.height > 0 && playerSlot.isAttachedToWindow) {
            playerSlot.getDrawingRect(r)
            try {
                offsetDescendantRectToMyCoords(playerSlot, r)
            } catch (_: Throwable) {
                val locSlot = IntArray(2)
                val locRoot = IntArray(2)
                playerSlot.getLocationInWindow(locSlot)
                getLocationInWindow(locRoot)
                r.set(
                    locSlot[0] - locRoot[0],
                    locSlot[1] - locRoot[1],
                    locSlot[0] - locRoot[0] + playerSlot.width,
                    locSlot[1] - locRoot[1] + playerSlot.height,
                )
            }
        } else {
            val dm = resources.displayMetrics
            val wPx = width.takeIf { it > 0 } ?: dm.widthPixels
            if (isLandscapeSplit) {
                val leadPx = BvTheme.dp(24)
                val trailPx = BvTheme.dp(16)
                val topPx = maxOf(BvTheme.dp(16), currentTopInset)
                val gutterPx = BvTheme.dp(20)
                val rightW = minOf(BvTheme.dp(416), (wPx * 0.42f).toInt())
                val leftW = (wPx - leadPx - trailPx - gutterPx - rightW).coerceAtLeast(BvTheme.dp(240))
                val playerH = (leftW * 9f / 16f).roundToInt().coerceAtLeast(BvTheme.dp(150))
                r.set(leadPx, topPx, leadPx + leftW, topPx + playerH)
            } else {
                val topPx = effectiveTopInset()
                val playerH = (wPx * 9f / 16f).roundToInt().coerceAtLeast(BvTheme.dp(180))
                r.set(0, topPx, wPx, topPx + playerH)
            }
        }
        return r
    }

    private fun syncPlayerBounds() {
        val lp = playerView.layoutParams as? LayoutParams ?: return
        playerClipRect.setEmpty()
        if (isFullscreen) {
            fullscreenBackdrop.visibility = VISIBLE
            fullscreenBackdrop.alpha = 1f
            playerView.visibility = VISIBLE
            playerView.setCollapseOverlayProgress(0f)
            portraitCollapseBackBtn.visibility = GONE
            portraitCollapseBackBtn.alpha = 0f
            portraitResumePill.visibility = GONE
            portraitResumePill.alpha = 0f
            portraitResumePill.isClickable = false
            playerCornerRadiusPx = 0f
            playerView.clipToOutline = false
            playerView.invalidateOutline()
            playerView.pivotX = 0f
            playerView.pivotY = 0f
            playerView.scaleX = 1f
            playerView.scaleY = 1f
            playerView.translationX = 0f
            playerView.translationY = 0f
            playerView.danmakuView.setExternalZoomScale(1f)
            val sizeMismatch = width > 0 && height > 0 && (playerView.width != width || playerView.height != height)
            if (lp.width != LayoutParams.MATCH_PARENT || lp.height != LayoutParams.MATCH_PARENT || lp.leftMargin != 0 || lp.topMargin != 0) {
                lp.width = LayoutParams.MATCH_PARENT
                lp.height = LayoutParams.MATCH_PARENT
                lp.leftMargin = 0
                lp.topMargin = 0
                playerView.layoutParams = lp
            } else if (sizeMismatch) {
                playerView.requestLayout()
            }
            floatingBackBtn.visibility = GONE
            playerCornerMask.visibility = GONE
        } else {
            val rect = computePlayerSlotRect()
            if (rect.width() <= 0 || rect.height() <= 0) return
            val targetH = if (!isLandscapeSplit && portraitBasePlayerH > 0) {
                (portraitBasePlayerH - portraitCollapsePx).coerceAtLeast(
                    collapsedBarHeightPx().coerceAtMost(portraitBasePlayerH),
                )
            } else {
                rect.height()
            }
            fullscreenBackdrop.alpha = 0f
            fullscreenBackdrop.visibility = GONE
            playerCornerRadiusPx = if (isLandscapeSplit) BvTheme.dpF(BvTheme.Radius.SURFACE) else 0f
            playerView.clipToOutline = playerCornerRadiusPx > 0.5f
            playerView.invalidateOutline()
            playerView.pivotX = 0f
            playerView.pivotY = 0f
            playerView.scaleX = 1f
            playerView.scaleY = 1f
            playerView.translationX = 0f
            playerView.translationY = 0f
            playerView.danmakuView.setExternalZoomScale(1f)
            val maxCollapse = maxPortraitCollapsePx()
            val collapseP = if (!isLandscapeSplit && maxCollapse > 0) {
                (portraitCollapsePx.toFloat() / maxCollapse.toFloat()).coerceIn(0f, 1f)
            } else {
                0f
            }
            val collapsedHidden = !isLandscapeSplit && !inlineMode && portraitBasePlayerH > 0 && collapseP >= 0.96f
            playerView.visibility = if (collapsedHidden) INVISIBLE else VISIBLE
            val layoutH = if (collapsedHidden) 0 else targetH
            if (lp.width != rect.width() || lp.height != layoutH || lp.leftMargin != rect.left || lp.topMargin != rect.top) {
                lp.width = rect.width()
                lp.height = layoutH
                lp.leftMargin = rect.left
                lp.topMargin = rect.top
                playerView.layoutParams = lp
            }
            (floatingBackBtn.layoutParams as? LayoutParams)?.let { backLp ->
                val bl = rect.left + BvTheme.dp(12)
                val bt = rect.top + BvTheme.dp(10)
                if (backLp.leftMargin != bl || backLp.topMargin != bt) {
                    backLp.leftMargin = bl
                    backLp.topMargin = bt
                    floatingBackBtn.layoutParams = backLp
                }
            }
            playerView.setCollapseOverlayProgress(collapseP)
            floatingBackBtn.visibility = if (!pinchActive && !playerView.isControlsVisibleNow() && collapseP <= 0.12f) VISIBLE else GONE
            val showMask = isLandscapeSplit && !pinchActive && !pinchAnimating && !collapsedHidden && playerCornerRadiusPx > 0.5f
            if (showMask) {
                (playerCornerMask.layoutParams as? LayoutParams)?.let { maskLp ->
                    if (maskLp.width != rect.width() || maskLp.height != layoutH || maskLp.leftMargin != rect.left || maskLp.topMargin != rect.top) {
                        maskLp.width = rect.width()
                        maskLp.height = layoutH
                        maskLp.leftMargin = rect.left
                        maskLp.topMargin = rect.top
                        playerCornerMask.layoutParams = maskLp
                    }
                }
                playerCornerMask.setCornerRadius(playerCornerRadiusPx)
                playerCornerMask.visibility = VISIBLE
            } else {
                playerCornerMask.visibility = GONE
            }
        }
    }

    private fun isVideoActivelyPlaying(): Boolean {
        val exo = controller.exoPlayer
        return exo.isPlaying || (
            exo.playWhenReady &&
                exo.playbackState != Player.STATE_ENDED &&
                exo.playbackState != Player.STATE_IDLE
            )
    }

    private fun collapsedBarHeightPx(): Int = 0

    private fun maxPortraitCollapsePx(): Int =
        (portraitBasePlayerH - collapsedBarHeightPx().coerceAtMost(portraitBasePlayerH)).coerceAtLeast(0)

    private fun setPortraitCollapsePx(px: Int) {
        val maxCollapse = maxPortraitCollapsePx()
        val clamped = px.coerceIn(0, maxCollapse)
        if (portraitCollapsePx == clamped) return
        portraitCollapsePx = clamped
        val w = portraitCollapsibleLayout.width
        val h = portraitCollapsibleLayout.height
        if (portraitCollapsibleLayout.isLaidOut && w > 0 && h > 0) {
            portraitCollapsibleLayout.layoutChildrenForCollapse(w, h, syncMeasure = true)
        } else {
            portraitCollapsibleLayout.requestLayout()
        }
        syncPortraitPlayerCollapse()
    }

    private fun animatePortraitCollapseTo(targetPx: Int) {
        val maxCollapse = maxPortraitCollapsePx()
        val clamped = targetPx.coerceIn(0, maxCollapse)
        portraitCollapseAnimator?.cancel()
        if (portraitCollapsePx == clamped) return
        if (BvTheme.reduceMotion || !isAttachedToWindow) {
            setPortraitCollapsePx(clamped)
            return
        }
        val start = portraitCollapsePx
        portraitCollapseAnimator = ValueAnimator.ofInt(start, clamped).apply {
            duration = BvTheme.Motion.PANEL_MS
            interpolator = pinchSpringInterpolator
            addUpdateListener { anim ->
                setPortraitCollapsePx(anim.animatedValue as Int)
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    if (portraitCollapseAnimator === animation) portraitCollapseAnimator = null
                }
            })
            start()
        }
    }

    private fun resumeAndExpandFromCollapsed() {
        if (controller.exoPlayer.playbackState == Player.STATE_ENDED) {
            controller.seekTo(0L)
        }
        animatePortraitCollapseTo(0)
        controller.play()
    }

    private fun currentCollapseBarAlpha(): Float {
        if (isLandscapeSplit || isFullscreen || pinchActive || pinchAnimating || inlineMode) return 0f
        val maxCollapse = maxPortraitCollapsePx()
        if (maxCollapse <= 0) return 0f
        val p = (portraitCollapsePx.toFloat() / maxCollapse.toFloat()).coerceIn(0f, 1f)
        return ((p - 0.38f) / 0.48f).coerceIn(0f, 1f)
    }

    private fun applyPortraitCollapseBarColors(barAlpha: Float) {
        val darkGlass = darkGlassOverride && inlineMode && !isFullscreen
        val effectiveDark = BvTheme.isDark || darkGlass

        val baseWrapBg = when {
            darkGlass -> Color.TRANSPARENT
            inlineMode -> BvTheme.color(ColorRole.Surface)
            else -> BvTheme.color(ColorRole.Background, dark = effectiveDark)
        }
        portraitTabWrap.setBackgroundColor(baseWrapBg)

        val accentColor = BvTheme.color(ColorRole.Accent, dark = effectiveDark)
        portraitTabIndicatorBg.setColor(accentColor)
        portraitTabIndicator.background = portraitTabIndicatorBg

        portraitCollapseBackBtn.setColorFilter(BvTheme.color(ColorRole.TextPrimary, dark = effectiveDark), PorterDuff.Mode.SRC_IN)
        if (effectiveDark) {
            val fg = BvTheme.color(ColorRole.TextPrimary, dark = true)
            portraitResumePill.background = BvComponents.roundedBg(
                ColorRole.ControlFill,
                14f,
                ColorRole.CardBorder,
                darkOverride = true,
            )
            portraitResumeIcon.setColorFilter(fg, PorterDuff.Mode.SRC_IN)
            portraitResumeLabel.setTextColor(fg)
        } else {
            val onAccent = BvTheme.color(ColorRole.OnAccent, dark = false)
            portraitResumePill.background = BvComponents.roundedBg(
                ColorRole.Accent,
                14f,
                darkOverride = false,
            )
            portraitResumeIcon.setColorFilter(onAccent, PorterDuff.Mode.SRC_IN)
            portraitResumeLabel.setTextColor(onAccent)
        }
    }

    private fun syncPortraitPlayerCollapse() {
        if (isLandscapeSplit || isFullscreen || pinchActive || pinchAnimating || portraitBasePlayerH <= 0) {
            portraitCollapseBackBtn.visibility = GONE
            portraitCollapseBackBtn.alpha = 0f
            portraitResumePill.visibility = GONE
            portraitResumePill.alpha = 0f
            portraitResumePill.isClickable = false
            introTabBtn.translationX = 0f
            commentTabBtn.translationX = 0f
            applyPortraitCollapseBarColors(0f)
            return
        }
        val baseH = portraitBasePlayerH.coerceAtLeast(1)
        val minPlayerH = collapsedBarHeightPx().coerceAtMost(baseH)
        val maxCollapse = maxPortraitCollapsePx().coerceAtLeast(1)
        val visH = (baseH - portraitCollapsePx).coerceAtLeast(minPlayerH)
        val p = (portraitCollapsePx.toFloat() / maxCollapse.toFloat()).coerceIn(0f, 1f)
        val wPx = width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels
        val topPx = effectiveTopInset()

        playerView.setCollapseOverlayProgress(p)
        val lp = playerView.layoutParams as? LayoutParams
        val hidePlayerUnderBar = !inlineMode && p >= 0.96f
        val targetH = if (hidePlayerUnderBar) 0 else visH
        if (hidePlayerUnderBar) {
            playerView.visibility = INVISIBLE
            floatingBackBtn.visibility = GONE
        } else {
            playerView.visibility = VISIBLE
            floatingBackBtn.visibility = if (!playerView.isControlsVisibleNow() && p <= 0.12f) VISIBLE else GONE
        }
        if (lp != null && (lp.width != wPx || lp.height != targetH || lp.leftMargin != 0 || lp.topMargin != topPx)) {
            lp.width = wPx
            lp.height = targetH
            lp.leftMargin = 0
            lp.topMargin = topPx
            if (playerView.isLaidOut && wPx > 0) {
                playerView.measure(
                    MeasureSpec.makeMeasureSpec(wPx, MeasureSpec.EXACTLY),
                    MeasureSpec.makeMeasureSpec(targetH, MeasureSpec.EXACTLY),
                )
                playerView.layout(0, topPx, wPx, topPx + targetH)
            } else {
                playerView.layoutParams = lp
            }
        }

        val barAlpha = if (inlineMode) 0f else ((p - 0.38f) / 0.48f).coerceIn(0f, 1f)
        val subFade = if (panelNav.depth <= 1 && portraitDetailProgress <= 0.001f) {
            1f
        } else {
            (1f - portraitDetailProgress).coerceIn(0f, 1f)
        }
        val backAlpha = barAlpha * subFade
        portraitCollapseBackBtn.visibility = if (backAlpha > 0.01f) VISIBLE else GONE
        portraitCollapseBackBtn.alpha = backAlpha
        portraitCollapseBackBtn.translationX = -BvTheme.dpF(10f) * portraitDetailProgress

        val shiftPx = BvTheme.dpF(30f) * backAlpha
        introTabBtn.translationX = shiftPx
        commentTabBtn.translationX = shiftPx

        portraitResumePill.visibility = if (barAlpha > 0.01f) VISIBLE else GONE
        portraitResumePill.alpha = barAlpha
        portraitResumePill.translationX = BvTheme.dpF(8f) * (1f - barAlpha)
        portraitResumePill.isClickable = barAlpha > 0.25f

        applyPortraitCollapseBarColors(barAlpha)
        if (portraitTabAnim == null) {
            syncPortraitTabIndicator(animated = false)
        }
    }

    private fun allowPortraitCollapseForNav(): Boolean =
        panelNav.depth <= 1 || panelNav.topView() is CommentDetailPanel

    private inner class PortraitCollapsibleLayout(context: Context) : FrameLayout(context), NestedScrollingParent3 {
        private val nestedHelper = NestedScrollingParentHelper(this)

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val w = MeasureSpec.getSize(widthMeasureSpec)
            val h = MeasureSpec.getSize(heightMeasureSpec)
            val computedBaseH = (w * 9f / 16f).toInt().coerceAtLeast(BvTheme.dp(180))
            if (portraitBasePlayerH <= 0 || portraitBasePlayerH != computedBaseH) {
                portraitBasePlayerH = computedBaseH
            }
            val baseH = portraitBasePlayerH.coerceAtLeast(0)
            val minPlayerH = collapsedBarHeightPx().coerceAtMost(baseH)
            val maxCollapse = (baseH - minPlayerH).coerceAtLeast(0)
            portraitCollapsePx = portraitCollapsePx.coerceIn(0, maxCollapse)
            val visPlayerH = (baseH - portraitCollapsePx).coerceAtLeast(minPlayerH)
            val tabH = if (inlineMode) BvTheme.dp(38) else BvTheme.dp(42)
            val pagerH = (h - visPlayerH - tabH - 1).coerceAtLeast(0)
            val imgH = (h - visPlayerH).coerceAtLeast(0)

            val wExact = MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY)
            playerSlot.measure(wExact, MeasureSpec.makeMeasureSpec(visPlayerH, MeasureSpec.EXACTLY))
            portraitTabWrap.measure(wExact, MeasureSpec.makeMeasureSpec(tabH, MeasureSpec.EXACTLY))
            tabDivider.measure(wExact, MeasureSpec.makeMeasureSpec(1, MeasureSpec.EXACTLY))
            portraitPager.measure(wExact, MeasureSpec.makeMeasureSpec(pagerH, MeasureSpec.EXACTLY))
            portraitImageHost.measure(wExact, MeasureSpec.makeMeasureSpec(imgH, MeasureSpec.EXACTLY))
            setMeasuredDimension(w, h)
        }

        fun layoutChildrenForCollapse(w: Int, h: Int, syncMeasure: Boolean) {
            val baseH = portraitBasePlayerH.coerceAtLeast(0)
            val minPlayerH = collapsedBarHeightPx().coerceAtMost(baseH)
            val visPlayerH = (baseH - portraitCollapsePx).coerceAtLeast(minPlayerH)
            val tabH = portraitTabWrap.measuredHeight.takeIf { it > 0 }
                ?: if (inlineMode) BvTheme.dp(38) else BvTheme.dp(42)
            val pagerTop = visPlayerH + tabH + 1
            val pagerH = (h - pagerTop).coerceAtLeast(0)
            val imgH = (h - visPlayerH).coerceAtLeast(0)
            if (syncMeasure) {
                val wExact = MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY)
                if (playerSlot.measuredWidth != w || playerSlot.measuredHeight != visPlayerH) {
                    playerSlot.measure(wExact, MeasureSpec.makeMeasureSpec(visPlayerH, MeasureSpec.EXACTLY))
                }
                if (portraitPager.measuredWidth != w || portraitPager.measuredHeight != pagerH) {
                    portraitPager.measure(wExact, MeasureSpec.makeMeasureSpec(pagerH, MeasureSpec.EXACTLY))
                }
                if (portraitImageHost.measuredWidth != w || portraitImageHost.measuredHeight != imgH) {
                    portraitImageHost.measure(wExact, MeasureSpec.makeMeasureSpec(imgH, MeasureSpec.EXACTLY))
                }
            }
            playerSlot.layout(0, 0, w, visPlayerH)
            portraitTabWrap.layout(0, visPlayerH, w, visPlayerH + tabH)
            tabDivider.layout(0, visPlayerH + tabH, w, pagerTop)
            portraitPager.layout(0, pagerTop, w, h)
            portraitImageHost.layout(0, visPlayerH, w, h)
            portraitTabWrap.translationY = 0f
            tabDivider.translationY = 0f
            portraitPager.translationY = 0f
            portraitImageHost.translationY = 0f
            syncPortraitInlineSheetTopMargin()
        }

        override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
            val w = right - left
            val h = bottom - top
            layoutChildrenForCollapse(w, h, syncMeasure = false)
            val baseH = portraitBasePlayerH.coerceAtLeast(0)
            val minPlayerH = collapsedBarHeightPx().coerceAtMost(baseH)
            val visPlayerH = (baseH - portraitCollapsePx).coerceAtLeast(minPlayerH)
            if (!isFullscreen && !pinchActive && !pinchAnimating && !isLandscapeSplit) {
                val pLp = playerView.layoutParams as? LayoutParams
                val expectedH = if (!inlineMode && portraitBasePlayerH > 0 &&
                    maxPortraitCollapsePx() > 0 &&
                    portraitCollapsePx.toFloat() / maxPortraitCollapsePx().toFloat() >= 0.96f
                ) 0 else visPlayerH
                if (pLp != null && (pLp.width != w || pLp.height != expectedH)) {
                    post { if (!isFullscreen && !pinchActive && !pinchAnimating) syncPlayerBounds() }
                }
            }
        }

        override fun onStartNestedScroll(child: View, target: View, axes: Int, type: Int): Boolean {
            return (axes and ViewCompat.SCROLL_AXIS_VERTICAL) != 0 &&
                !isLandscapeSplit &&
                !isFullscreen &&
                !pinchActive &&
                !pinchAnimating &&
                !hasActiveImageViewer() &&
                allowPortraitCollapseForNav()
        }

        override fun onNestedScrollAccepted(child: View, target: View, axes: Int, type: Int) {
            nestedHelper.onNestedScrollAccepted(child, target, axes, type)
            portraitCollapseAnimator?.cancel()
        }

        override fun onStopNestedScroll(target: View, type: Int) {
            nestedHelper.onStopNestedScroll(target, type)
            val maxCollapse = maxPortraitCollapsePx()
            if (type == ViewCompat.TYPE_TOUCH && !isLandscapeSplit && !isFullscreen && maxCollapse > 0) {
                val frac = portraitCollapsePx.toFloat() / maxCollapse.toFloat()
                if (frac > 0f && frac < 0.16f) {
                    animatePortraitCollapseTo(0)
                } else if (frac > 0.84f && frac < 1f) {
                    animatePortraitCollapseTo(maxCollapse)
                }
            }
        }

        override fun onNestedPreScroll(target: View, dx: Int, dy: Int, consumed: IntArray, type: Int) {
            if (isLandscapeSplit || isFullscreen || pinchActive || pinchAnimating || !allowPortraitCollapseForNav()) return
            if (isVideoActivelyPlaying()) return
            val maxCollapse = maxPortraitCollapsePx()
            if (dy > 0 && portraitCollapsePx < maxCollapse) {
                val take = minOf(dy, maxCollapse - portraitCollapsePx)
                setPortraitCollapsePx(portraitCollapsePx + take)
                consumed[1] += take
            }
        }

        override fun onNestedScroll(
            target: View,
            dxConsumed: Int,
            dyConsumed: Int,
            dxUnconsumed: Int,
            dyUnconsumed: Int,
            type: Int,
            consumed: IntArray,
        ) {
            if (isLandscapeSplit || isFullscreen || pinchActive || pinchAnimating || !allowPortraitCollapseForNav()) return
            if (dyUnconsumed < 0 && portraitCollapsePx > 0) {
                val take = minOf(-dyUnconsumed, portraitCollapsePx)
                setPortraitCollapsePx(portraitCollapsePx - take)
                consumed[1] -= take
            }
        }

        override fun onNestedScroll(
            target: View,
            dxConsumed: Int,
            dyConsumed: Int,
            dxUnconsumed: Int,
            dyUnconsumed: Int,
            type: Int,
        ) {
            if (isLandscapeSplit || isFullscreen || pinchActive || pinchAnimating || !allowPortraitCollapseForNav()) return
            if (dyUnconsumed < 0 && portraitCollapsePx > 0) {
                val take = minOf(-dyUnconsumed, portraitCollapsePx)
                setPortraitCollapsePx(portraitCollapsePx - take)
            }
        }
    }

    private fun animatePortraitDragSettle(targetIndex: Int) {
        val w = portraitPager.width.coerceAtLeast(1).toFloat()
        val prevIndex = portraitTabIndex
        val changed = targetIndex != prevIndex
        portraitTabIndex = targetIndex
        applyPortraitTabTextStyles(targetIndex)

        val targetInfoX = if (targetIndex == 0) 0f else -w
        val targetPanelX = if (targetIndex == 1) 0f else w
        val targetBtn = if (targetIndex == 0) introTabBtn else commentTabBtn
        val targetIndX = if (targetBtn.width > 0) {
            targetBtn.left + targetBtn.translationX + (targetBtn.width - portraitTabIndicator.width) / 2f
        } else {
            portraitTabIndicator.translationX
        }

        if (BvTheme.reduceMotion || portraitPager.width <= 0) {
            portraitTabAnim?.cancel()
            infoBottomBlur.translationX = 0f
            panelNav.translationX = 0f
            infoBottomBlur.visibility = if (targetIndex == 0) VISIBLE else GONE
            panelNav.visibility = if (targetIndex == 1) VISIBLE else GONE
            syncPortraitTabIndicator(animated = false)
            return
        }

        val startInfoX = infoBottomBlur.translationX
        val startPanelX = panelNav.translationX
        val startIndX = portraitTabIndicator.translationX
        infoBottomBlur.visibility = VISIBLE
        panelNav.visibility = VISIBLE
        portraitTabAnim?.cancel()
        var cancelled = false
        portraitTabAnim = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = if (changed) 220L else 200L
            interpolator = pinchSpringInterpolator
            addUpdateListener { anim ->
                val f = anim.animatedValue as Float
                infoBottomBlur.translationX = startInfoX + (targetInfoX - startInfoX) * f
                panelNav.translationX = startPanelX + (targetPanelX - startPanelX) * f
                if (targetBtn.width > 0) {
                    portraitTabIndicator.translationX = startIndX + (targetIndX - startIndX) * f
                }
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationCancel(animation: android.animation.Animator) { cancelled = true }
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    if (portraitTabAnim === animation) portraitTabAnim = null
                    if (!cancelled) {
                        infoBottomBlur.translationX = 0f
                        panelNav.translationX = 0f
                        infoBottomBlur.visibility = if (targetIndex == 0) VISIBLE else GONE
                        panelNav.visibility = if (targetIndex == 1) VISIBLE else GONE
                        if (targetBtn.width > 0) {
                            portraitTabIndicator.translationX = targetIndX
                        }
                    }
                }
            })
            start()
        }
    }

    private fun applyPortraitTabTextStyles(index: Int) {
        val darkGlass = darkGlassOverride && inlineMode && !isFullscreen
        BvTheme.applyText(introTabBtn, if (index == 0) TextRole.CommentTabActive else TextRole.CommentTab, if (index == 0) ColorRole.TextPrimary else ColorRole.TextTertiary, darkOverride = darkGlass)
        BvTheme.applyText(commentTabBtn, if (index == 1) TextRole.CommentTabActive else TextRole.CommentTab, if (index == 1) ColorRole.TextPrimary else ColorRole.TextTertiary, darkOverride = darkGlass)
        applyPortraitCollapseBarColors(currentCollapseBarAlpha())
    }

    private fun selectPortraitTab(index: Int, animated: Boolean = false) {
        val prevIndex = portraitTabIndex
        if (index != prevIndex) {
            dismissInlineImageViewersIn(portraitImageHost)
            dismissInlineImageViewersIn(portraitPager)
        }
        portraitTabIndex = index
        applyPortraitTabTextStyles(index)
        if (!animated || index == prevIndex || portraitPager.width <= 0 || BvTheme.reduceMotion || isLandscapeSplit) {
            portraitTabAnim?.cancel()
            infoBottomBlur.translationX = 0f
            panelNav.translationX = 0f
            infoBottomBlur.visibility = if (index == 0) VISIBLE else GONE
            panelNav.visibility = if (index == 1) VISIBLE else GONE
            syncPortraitTabIndicator(animated = false)
            return
        }
        val w = portraitPager.width.toFloat()
        val fromView = if (prevIndex == 0) infoBottomBlur else panelNav
        val toView = if (index == 0) infoBottomBlur else panelNav
        val dir = if (index > prevIndex) 1f else -1f
        val startFromX = fromView.translationX
        val startToX = if (toView.visibility == VISIBLE && toView.translationX != 0f) toView.translationX else dir * w
        toView.translationX = startToX
        fromView.visibility = VISIBLE
        toView.visibility = VISIBLE
        val startIndX = portraitTabIndicator.translationX
        val targetBtn = if (index == 0) introTabBtn else commentTabBtn
        val targetIndX = if (targetBtn.width > 0) {
            targetBtn.left + targetBtn.translationX + (targetBtn.width - portraitTabIndicator.width) / 2f
        } else {
            startIndX
        }
        portraitTabAnim?.cancel()
        var cancelled = false
        portraitTabAnim = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 240L
            interpolator = pinchSpringInterpolator
            addUpdateListener { anim ->
                val f = anim.animatedValue as Float
                fromView.translationX = startFromX + (-dir * w - startFromX) * f
                toView.translationX = startToX + (0f - startToX) * f
                if (targetBtn.width > 0) {
                    portraitTabIndicator.translationX = startIndX + (targetIndX - startIndX) * f
                }
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationCancel(animation: android.animation.Animator) { cancelled = true }
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    if (portraitTabAnim === animation) portraitTabAnim = null
                    if (!cancelled) {
                        fromView.visibility = GONE
                        fromView.translationX = 0f
                        toView.visibility = VISIBLE
                        toView.translationX = 0f
                        if (targetBtn.width > 0) {
                            portraitTabIndicator.translationX = targetIndX
                        }
                    }
                }
            })
            start()
        }
    }

    private fun syncPortraitTabIndicator(animated: Boolean) {
        val targetBtn = if (portraitTabIndex == 0) introTabBtn else commentTabBtn
        if (targetBtn.width <= 0) return
        val x = targetBtn.left + targetBtn.translationX + (targetBtn.width - portraitTabIndicator.width) / 2f
        if (animated && !BvTheme.reduceMotion && portraitTabIndicator.width > 0) {
            portraitTabIndicator.animate().cancel()
            portraitTabIndicator.animate().translationX(x).setDuration(180L).start()
        } else {
            portraitTabIndicator.animate().cancel()
            portraitTabIndicator.translationX = x
        }
    }

    private fun fullscreenCommentsDrawerWidthPx(): Int {
        val w = width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels
        return minOf(BvTheme.dp(356), (w * 0.42f).toInt()).coerceAtLeast(BvTheme.dp(280))
    }

    fun isInFullscreen(): Boolean = isFullscreen

    private fun setFullscreen(fullscreen: Boolean, fromSensorRotation: Boolean = false) {
        if (isFullscreen == fullscreen) return
        BvLogManager.i(
            "[Interaction] VideoDetail setFullscreen=$fullscreen fromSensor=$fromSensorRotation size=${width}x${height} split=$isLandscapeSplit",
        )
        isFullscreen = fullscreen
        playerView.setFullscreenState(fullscreen)
        if (fullscreen) {
            playerView.setControlsVisible(false)
        }
        val darkGlass = darkGlassOverride && inlineMode && !fullscreen
        setBackgroundColor(
            when {
                darkGlass -> Color.TRANSPARENT
                inlineMode && !fullscreen -> BvTheme.color(ColorRole.Surface)
                else -> BvTheme.color(ColorRole.Background)
            },
        )

        val act = context as? Activity
        if (fullscreen) {
            removeCallbacks(releaseTabletPortraitLockRunnable)
            portraitCollapseAnimator?.cancel()
            portraitCollapsePx = 0
            manualPortraitLock = false
            ignoreAutoFullscreenUntilMs = 0L
            sensorLandscapeSinceMs = 0L
            sensorPortraitSinceMs = 0L
            hasSeenPhysicalLandscapeInFullscreen = fromSensorRotation || isConfigLandscape()
            if (!inlineMode) {
                if (inlineSheetIsPortraitDetached) {
                    dismissPortraitInlineSheet(immediate = true)
                } else {
                    collapseExpandedInlineView(immediate = true)
                    if (expandedInlineOverlay.visibility == VISIBLE) {
                        expandedInlineOverlay.removeAllViews()
                        expandedInlineOverlay.visibility = GONE
                    }
                }
            }
            dismissActionSheets()
            val verticalVideo = isVerticalVideo()
            val willRotateToLandscape = act != null && !inlineMode && !fromSensorRotation && !verticalVideo && width > 0 && height > 0 && width < height
            enteredFullscreenFromPortrait = willRotateToLandscape
            act?.let {
                val targetOrientation = if (fromSensorRotation || verticalVideo) {
                    ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                } else {
                    ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                }
                fullscreenLockedLandscape = !fromSensorRotation && !verticalVideo && isPhoneFormFactor() && !enteredInLandscape
                if (it.requestedOrientation != targetOrientation) {
                    it.requestedOrientation = targetOrientation
                }
                WindowCompat.getInsetsController(it.window, this).apply {
                    systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                    hide(WindowInsetsCompat.Type.systemBars())
                }
            }
            if (willRotateToLandscape) {
                pendingRotateFullscreenLayout = true
                removeCallbacks(pendingRotateFullscreenFallback)
                postDelayed(pendingRotateFullscreenFallback, 220L)
            } else {
                applyFullscreenVisualState()
            }
        } else {
            removeCallbacks(pendingRotateFullscreenFallback)
            pendingRotateFullscreenLayout = false
            val wasEnteredFromPortrait = enteredFullscreenFromPortrait
            enteredFullscreenFromPortrait = false
            if (fsCommentsOpen) toggleFullscreenCommentsDrawer(false)
            fullscreenLockedLandscape = false
            hasSeenPhysicalLandscapeInFullscreen = false
            sensorLandscapeSinceMs = 0L
            sensorPortraitSinceMs = 0L
            act?.let {
                val currentlyLandscape = isConfigLandscape() || width > height
                if (!fromSensorRotation && (isPhoneFormFactor() || wasEnteredFromPortrait) && !enteredInLandscape && !isVerticalVideo() && currentlyLandscape) {
                    manualPortraitLock = true
                    if (it.requestedOrientation != ActivityInfo.SCREEN_ORIENTATION_PORTRAIT) {
                        it.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                    }
                    if (!isPhoneFormFactor()) {
                        removeCallbacks(releaseTabletPortraitLockRunnable)
                        postDelayed(releaseTabletPortraitLockRunnable, 900L)
                    }
                } else {
                    manualPortraitLock = false
                    removeCallbacks(releaseTabletPortraitLockRunnable)
                    if (fromSensorRotation && isPhoneFormFactor() && currentlyLandscape) {
                        ignoreAutoFullscreenUntilMs = SystemClock.uptimeMillis() + 900L
                    }
                    if (it.requestedOrientation != ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED) {
                        it.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                    }
                }
                val ctrl = WindowCompat.getInsetsController(it.window, this)
                ctrl.show(WindowInsetsCompat.Type.navigationBars())
                if (BvPlaybackSettings.shouldShowStatusBar(inVideoDetail = true)) {
                    @Suppress("DEPRECATION")
                    it.window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_FULLSCREEN)
                    ctrl.show(WindowInsetsCompat.Type.statusBars())
                    ctrl.isAppearanceLightStatusBars = !BvTheme.isDark
                } else {
                    ctrl.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                    ctrl.hide(WindowInsetsCompat.Type.statusBars())
                }
                (it as? com.dsh.bilinative.MainActivity)?.syncSystemBarsForCurrentState()
            }
            if (width > 0) {
                val wDp = (width / resources.displayMetrics.density).roundToInt()
                applyLayoutMode(wDp)
            }
            rootColumns.alpha = 1f
            rootColumns.visibility = VISIBLE
            restoreCommentsPanelToSlot()
            if (inlineMode) {
                onInlineFullscreenChanged?.invoke(this, false)
            }
            syncPlayerBounds()
            syncCommentsCardShadowBounds()
            post {
                if (!isFullscreen && !pinchActive && !pinchAnimating) {
                    syncPlayerBounds()
                    syncCommentsCardShadowBounds()
                }
            }
        }
    }

    private fun shouldDirectRotateForFullscreen(targetFs: Boolean): Boolean {
        if (inlineMode || width <= 0 || height <= 0) return false
        val verticalVideo = isVerticalVideo()
        val rotateOnEnter = !verticalVideo && targetFs && width < height
        val rotateOnExit = !verticalVideo && !targetFs && width > height && (isPhoneFormFactor() || enteredFullscreenFromPortrait)
        return rotateOnEnter || rotateOnExit
    }

    private fun animateFullscreenTransition(targetFs: Boolean, source: String = "button") {
        if (pinchAnimating || isFullscreen == targetFs) return
        BvLogManager.i(
            "[Interaction] VideoDetail fullscreen request targetFs=$targetFs source=$source size=${width}x${height} split=$isLandscapeSplit inline=$inlineMode",
        )
        if (BvTheme.reduceMotion || inlineMode || width <= 0 || height <= 0) {
            setFullscreen(targetFs)
            return
        }
        val verticalVideo = isVerticalVideo()
        val rotateOnEnter = !verticalVideo && targetFs && width < height
        val rotateOnExit = !verticalVideo && !targetFs && width > height && (isPhoneFormFactor() || enteredFullscreenFromPortrait)
        if (rotateOnEnter || rotateOnExit) {
            if (!targetFs && fsCommentsOpen) toggleFullscreenCommentsDrawer(false)
            if (targetFs) dismissActionSheets()
            playerView.animate().setListener(null).cancel()
            setFullscreen(targetFs)
            if (rotateOnExit) {
                playerView.alpha = 0.85f
                playerView.animate()
                    .alpha(1f)
                    .setDuration(BvTheme.Motion.FADE_MS)
                    .setInterpolator(DecelerateInterpolator())
                    .start()
            }
            return
        }
        if (!targetFs && fsCommentsOpen) toggleFullscreenCommentsDrawer(false)
        if (targetFs) dismissActionSheets()
        pinchInlineMode = false
        pinchTargetFs = targetFs
        pinchEmbeddedRect = computePlayerSlotRect()
        pinchProgress = 0f
        playerView.cancelGesturesForPinch()
        playerView.setPinchingOverlayHidden(true)
        floatingBackBtn.visibility = GONE
        playerCornerMask.visibility = GONE
        completeInteractivePinch(commit = true)
    }

    private fun containsVisibleImageViewer(view: View): Boolean {
        if (view.visibility != VISIBLE) return false
        if (view is ImageViewerOverlay) return true
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                if (containsVisibleImageViewer(view.getChildAt(i))) return true
            }
        }
        return false
    }

    private fun hasActiveImageViewer(): Boolean {
        if (BvOverlayBackBridge.dismissHandler != null) return true
        return containsVisibleImageViewer(commentsSlot) ||
            containsVisibleImageViewer(portraitImageHost) ||
            containsVisibleImageViewer(portraitPager) ||
            containsVisibleImageViewer(fsCommentsDrawer) ||
            containsVisibleImageViewer(expandedInlineOverlay) ||
            containsVisibleImageViewer(this)
    }

    private fun isTouchInsideView(target: View, ev: MotionEvent): Boolean {
        if (!target.isShown || target.width <= 0 || target.height <= 0) return false
        val rect = Rect()
        target.getDrawingRect(rect)
        return try {
            offsetDescendantRectToMyCoords(target, rect)
            rect.contains(ev.x.toInt(), ev.y.toInt())
        } catch (_: Throwable) {
            false
        }
    }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        if (ev.actionMasked == MotionEvent.ACTION_DOWN &&
            commentsPanel.isComposerActive() &&
            !isTouchInsideView(commentsPanel, ev)
        ) {
            commentsPanel.dismissComposerIfActive(forceClearReplyTarget = true)
        }
        if (hasActiveImageViewer()) {
            return super.dispatchTouchEvent(ev)
        }
        if (!inlineMode && expandedInlineView is VideoDetailPage) {
            return super.dispatchTouchEvent(ev)
        }
        if (!inlineMode) {
            val topInlineVideo = panelNav.topView() as? VideoDetailPage
            if (topInlineVideo != null &&
                (topInlineVideo.pinchActive ||
                    isTouchInsideView(commentsSlot, ev) ||
                    (!isLandscapeSplit && isTouchInsideView(panelNav, ev)))
            ) {
                return super.dispatchTouchEvent(ev)
            }
        }
        if (commentsSheetSlot.visibility == VISIBLE || sheetOverlay.visibility == VISIBLE || fsCommentsOpen || pinchAnimating) {
            return super.dispatchTouchEvent(ev)
        }

        if (ev.pointerCount >= 2) {
            // Immediately block parent NavigationHostView / PanelNavigationHost swipe-back on any multi-touch
            parent?.requestDisallowInterceptTouchEvent(true)
        }
        if (!pinchActive && ev.pointerCount >= 2 && !playerView.isBlockingPinch() &&
            (isLandscapeSplit || isFullscreen || portraitCollapsePx == 0)
        ) {
            val span = hypot((ev.getX(1) - ev.getX(0)).toDouble(), (ev.getY(1) - ev.getY(0)).toDouble()).toFloat()
            pinchStartSpan = span.coerceAtLeast(BvTheme.dpF(24f))
            pinchScale = 1f
            pinchProgress = 0f
            pinchDispatchedCancel = false
            pinchDirectRotateTriggered = false
            pinchInlineMode = expandedInlineOverlay.visibility == VISIBLE
            if (!pinchInlineMode) {
                pinchTargetFs = !isFullscreen
                pinchDirectRotate = shouldDirectRotateForFullscreen(pinchTargetFs)
                if (!pinchDirectRotate) {
                    pinchEmbeddedRect = computePlayerSlotRect()
                }
            } else {
                pinchTargetFs = false
                pinchDirectRotate = false
            }
            pinchActive = true
            parent?.requestDisallowInterceptTouchEvent(true)
            BvLogManager.i(
                "[Interaction] VideoDetail pinch start ptr=${ev.pointerCount} targetFs=$pinchTargetFs directRotate=$pinchDirectRotate inlineOverlay=$pinchInlineMode span=${pinchStartSpan.roundToInt()} size=${width}x${height}",
            )
        }

        if (pinchActive) {
            when (ev.actionMasked) {
                MotionEvent.ACTION_MOVE -> {
                    if (ev.pointerCount >= 2) {
                        val span = hypot((ev.getX(1) - ev.getX(0)).toDouble(), (ev.getY(1) - ev.getY(0)).toDouble()).toFloat()
                        pinchScale = span / pinchStartSpan
                        val raw = if (pinchTargetFs) (pinchScale - 1f) / 0.42f else (1f - pinchScale) / 0.42f
                        pinchProgress = raw.coerceIn(0f, 1f)
                        if (pinchDirectRotate) {
                            if (pinchProgress > 0.02f && !pinchDispatchedCancel) {
                                pinchDispatchedCancel = true
                                val cancelEv = MotionEvent.obtain(ev.downTime, ev.eventTime, MotionEvent.ACTION_CANCEL, ev.x, ev.y, 0)
                                super.dispatchTouchEvent(cancelEv)
                                cancelEv.recycle()
                                playerView.cancelGesturesForPinch()
                            }
                            // Direct-rotate path matches clicking fullscreen button: no centered mini preview or black backdrop
                            val reachedThreshold = if (pinchTargetFs) pinchScale >= 1.15f else pinchScale <= 0.85f
                            if (reachedThreshold && !pinchDirectRotateTriggered) {
                                pinchDirectRotateTriggered = true
                                BvLogManager.i(
                                    "[Interaction] VideoDetail pinch direct-rotate trigger scale=${String.format(java.util.Locale.US, "%.2f", pinchScale)} targetFs=$pinchTargetFs",
                                )
                                animateFullscreenTransition(pinchTargetFs, source = "pinch")
                            }
                        } else if (pinchProgress > 0.01f) {
                            if (!pinchDispatchedCancel) {
                                pinchDispatchedCancel = true
                                val cancelEv = MotionEvent.obtain(ev.downTime, ev.eventTime, MotionEvent.ACTION_CANCEL, ev.x, ev.y, 0)
                                super.dispatchTouchEvent(cancelEv)
                                cancelEv.recycle()
                                if (!pinchInlineMode) {
                                    playerView.cancelGesturesForPinch()
                                    playerView.setPinchingOverlayHidden(true)
                                    floatingBackBtn.visibility = GONE
                                    playerCornerMask.visibility = GONE
                                }
                            }
                            applyInteractivePinch(pinchProgress)
                        }
                    }
                    return true
                }
                MotionEvent.ACTION_POINTER_UP, MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    val isCancelled = ev.actionMasked == MotionEvent.ACTION_CANCEL
                    val rightDir = if (pinchTargetFs) pinchScale > 1.05f else pinchScale < 0.95f
                    val commit = !isCancelled && (pinchProgress >= 0.35f || (rightDir && pinchProgress > 0.08f))
                    val wasDirectRotate = pinchDirectRotate
                    val wasDirectTriggered = pinchDirectRotateTriggered
                    pinchActive = false
                    pinchDirectRotate = false
                    pinchDirectRotateTriggered = false
                    BvLogManager.i(
                        "[Interaction] VideoDetail pinch end action=${ev.actionMasked} scale=${String.format(java.util.Locale.US, "%.2f", pinchScale)} prog=${String.format(java.util.Locale.US, "%.2f", pinchProgress)} commit=$commit directRotate=$wasDirectRotate triggered=$wasDirectTriggered",
                    )
                    if (wasDirectRotate) {
                        if (commit && !wasDirectTriggered) {
                            animateFullscreenTransition(pinchTargetFs, source = "pinch_up")
                        }
                        return true
                    }
                    if (!pinchDispatchedCancel) {
                        return super.dispatchTouchEvent(ev)
                    }
                    completeInteractivePinch(commit)
                    return true
                }
            }
            return true
        }
        return super.dispatchTouchEvent(ev)
    }

    private fun computeFittedVideoRect(containerW: Float, containerH: Float, videoAspect: Float): RectF {
        val safeAspect = if (videoAspect.isFinite() && videoAspect > 0.05f) videoAspect else (16f / 9f)
        val containerAspect = (containerW / containerH).coerceAtLeast(0.05f)
        val vw: Float
        val vh: Float
        if (safeAspect > containerAspect) {
            vw = containerW
            vh = containerW / safeAspect
        } else {
            vh = containerH
            vw = containerH * safeAspect
        }
        val l = (containerW - vw) * 0.5f
        val t = (containerH - vh) * 0.5f
        return RectF(l, t, l + vw, t + vh)
    }

    private fun applyInteractivePinch(progress: Float) {
        if (pinchInlineMode) {
            val s = 1f - 0.18f * progress
            expandedInlineOverlay.scaleX = s
            expandedInlineOverlay.scaleY = s
            expandedInlineOverlay.alpha = 1f - 0.35f * progress
            return
        }
        val t = if (pinchTargetFs) progress else 1f - progress
        val fullW = width.toFloat().coerceAtLeast(1f)
        val fullH = height.toFloat().coerceAtLeast(1f)
        val eRect = pinchEmbeddedRect
        val ew = eRect.width().toFloat().coerceAtLeast(1f)
        val eh = eRect.height().toFloat().coerceAtLeast(1f)
        val videoAspect = playerView.getVideoAspectRatio()
        val eVidLocal = computeFittedVideoRect(ew, eh, videoAspect)
        val eVidL = eRect.left + eVidLocal.left
        val eVidT = eRect.top + eVidLocal.top
        val fVidScreen = computeFittedVideoRect(fullW, fullH, videoAspect)

        // Reveal/fade rootColumns + shadow live behind zooming video so pinch-out never flashes white
        if (rootColumns.visibility != VISIBLE) {
            rootColumns.visibility = VISIBLE
        }
        rootColumns.alpha = (1f - t).coerceIn(0f, 1f)
        if (isLandscapeSplit && !BvTheme.isDark && !fsCommentsOpen) {
            commentsCardShadowView.visibility = VISIBLE
            commentsCardShadowView.alpha = (1f - t).coerceIn(0f, 1f)
        }

        val baseCorner = if (isLandscapeSplit) BvTheme.dpF(BvTheme.Radius.SURFACE) else 0f
        val baseLp = playerView.layoutParams as? LayoutParams ?: return

        if (pinchTargetFs) {
            // Zoom-IN: keep embedded-slot SurfaceView size constant, GPU scale directly between actual video content rects
            playerClipRect.setEmpty()
            val ewInt = ew.toInt().coerceAtLeast(1)
            val ehInt = eh.toInt().coerceAtLeast(1)
            if (baseLp.width != ewInt || baseLp.height != ehInt || baseLp.leftMargin != eRect.left || baseLp.topMargin != eRect.top) {
                baseLp.width = ewInt
                baseLp.height = ehInt
                baseLp.leftMargin = eRect.left
                baseLp.topMargin = eRect.top
                playerView.layoutParams = baseLp
            }

            val curVidW = eVidLocal.width() + (fVidScreen.width() - eVidLocal.width()) * t
            val s = (curVidW / eVidLocal.width().coerceAtLeast(1f)).coerceAtLeast(0.05f)
            val curVidL = eVidL + (fVidScreen.left - eVidL) * t
            val curVidT = eVidT + (fVidScreen.top - eVidT) * t
            playerView.pivotX = 0f
            playerView.pivotY = 0f
            playerView.scaleX = s
            playerView.scaleY = s
            playerView.translationX = curVidL - eRect.left - eVidLocal.left * s
            playerView.translationY = curVidT - eRect.top - eVidLocal.top * s

            playerCornerRadiusPx = baseCorner * (1f - t)
            playerView.clipToOutline = playerCornerRadiusPx > 0.5f
            playerView.invalidateOutline()
        } else {
            // Shrink-OUT: keep fullscreen SurfaceView bounds intact, crop & GPU-scale directly to embedded video content rect
            if (baseLp.width != LayoutParams.MATCH_PARENT || baseLp.height != LayoutParams.MATCH_PARENT || baseLp.leftMargin != 0 || baseLp.topMargin != 0) {
                baseLp.width = LayoutParams.MATCH_PARENT
                baseLp.height = LayoutParams.MATCH_PARENT
                baseLp.leftMargin = 0
                baseLp.topMargin = 0
                playerView.layoutParams = baseLp
            }

            val curVidW = eVidLocal.width() + (fVidScreen.width() - eVidLocal.width()) * t
            val s = (curVidW / fVidScreen.width().coerceAtLeast(1f)).coerceAtLeast(0.05f)
            val curVidL = eVidL + (fVidScreen.left - eVidL) * t
            val curVidT = eVidT + (fVidScreen.top - eVidT) * t
            playerView.pivotX = 0f
            playerView.pivotY = 0f
            playerView.scaleX = s
            playerView.scaleY = s
            playerView.translationX = curVidL - fVidScreen.left * s
            playerView.translationY = curVidT - fVidScreen.top * s

            val s0 = (eVidLocal.width() / fVidScreen.width().coerceAtLeast(1f)).coerceAtLeast(0.05f)
            val endClipL = (fVidScreen.left - eVidLocal.left / s0).coerceIn(0f, fullW)
            val endClipT = (fVidScreen.top - eVidLocal.top / s0).coerceIn(0f, fullH)
            val endClipR = (fVidScreen.right + (ew - eVidLocal.right) / s0).coerceIn(endClipL, fullW)
            val endClipB = (fVidScreen.bottom + (eh - eVidLocal.bottom) / s0).coerceIn(endClipT, fullH)

            val inv = (1f - t).coerceIn(0f, 1f)
            playerClipRect.set(
                (endClipL * inv).roundToInt(),
                (endClipT * inv).roundToInt(),
                (fullW - (fullW - endClipR) * inv).roundToInt(),
                (fullH - (fullH - endClipB) * inv).roundToInt(),
            )
            playerCornerRadiusPx = (baseCorner * inv) / s
            playerView.clipToOutline = (inv > 0.005f) || (playerCornerRadiusPx > 0.5f)
            playerView.invalidateOutline()
        }

        fullscreenBackdrop.visibility = VISIBLE
        fullscreenBackdrop.alpha = t
    }

    private fun completeInteractivePinch(commit: Boolean) {
        if (pinchInlineMode) {
            pinchInlineMode = false
            if (commit) {
                expandedInlineOverlay.scaleX = 1f
                expandedInlineOverlay.scaleY = 1f
                expandedInlineOverlay.alpha = 1f
                if (inlineSheetIsPortraitDetached) {
                    if (!inlineSheetHalfScreen) {
                        expandedInlineView?.let { collapsePortraitInlineSheetToHalfScreen(it) }
                            ?: dismissPortraitInlineSheet(immediate = true)
                    } else {
                        dismissPortraitInlineSheet()
                    }
                } else {
                    collapseExpandedInlineView()
                }
            } else {
                expandedInlineOverlay.animate()
                    .scaleX(1f)
                    .scaleY(1f)
                    .alpha(1f)
                    .setDuration(BvTheme.Motion.FULLSCREEN_MS)
                    .setInterpolator(pinchSpringInterpolator)
                    .start()
            }
            return
        }

        val startT = if (pinchTargetFs) pinchProgress else 1f - pinchProgress
        val endT = if (commit) { if (pinchTargetFs) 1f else 0f } else { if (pinchTargetFs) 0f else 1f }
        val finalFullscreen = endT > 0.5f
        if (BvTheme.reduceMotion) {
            playerView.setPinchingOverlayHidden(false)
            if (!finalFullscreen) {
                rootColumns.alpha = 1f
                rootColumns.visibility = VISIBLE
            }
            setFullscreen(finalFullscreen)
            syncPlayerBounds()
            return
        }

        pinchAnimator?.cancel()
        pinchAnimating = true
        pinchAnimator = ValueAnimator.ofFloat(startT, endT).apply {
            duration = BvTheme.Motion.FULLSCREEN_MS
            interpolator = pinchSpringInterpolator
            addUpdateListener { anim ->
                val t = anim.animatedValue as Float
                val p = if (pinchTargetFs) t else 1f - t
                applyInteractivePinch(p.coerceIn(0f, 1f))
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    if (pinchAnimator === animation) pinchAnimator = null
                    pinchAnimating = false
                    if (!finalFullscreen) {
                        rootColumns.alpha = 1f
                        rootColumns.visibility = VISIBLE
                    }
                    if (isFullscreen != finalFullscreen) {
                        setFullscreen(finalFullscreen)
                    } else {
                        syncPlayerBounds()
                    }
                    playerView.setPinchingOverlayHidden(false)
                }
            })
            start()
        }
    }

    private fun toggleDescExpanded() {
        descExpanded = !descExpanded
        descChevronBtn.animate().rotation(if (descExpanded) 180f else 0f).setDuration(BvTheme.Motion.RELEASE_MS).start()
        if (descExpanded) {
            descView.maxLines = Int.MAX_VALUE
            descWrap.visibility = VISIBLE
            if (!BvTheme.reduceMotion) {
                descWrap.alpha = 0f
                descWrap.animate().alpha(1f).setDuration(BvTheme.Motion.RELEASE_MS).setInterpolator(DecelerateInterpolator()).start()
            } else {
                descWrap.alpha = 1f
            }
        } else {
            descView.maxLines = 4
            descWrap.animate().setListener(null).cancel()
            descWrap.visibility = GONE
            descWrap.alpha = 1f
        }
    }

    private fun formatFullStatsDate(epochSec: Long): String {
        val cal = java.util.Calendar.getInstance().apply { timeInMillis = epochSec * 1000L }
        val y = cal.get(java.util.Calendar.YEAR)
        val m = cal.get(java.util.Calendar.MONTH) + 1
        val d = cal.get(java.util.Calendar.DAY_OF_MONTH)
        return String.format(java.util.Locale.US, "%04d年%d月%d日", y, m, d)
    }

    private fun loadAllData() {
        loadJob?.cancel()
        val myGen = ++detailLoadGen
        loadJob = scope.launch {
            BvHttpClient.ensureSessionReady()
            if (myGen != detailLoadGen) return@launch

            val earlyCommentsAid = if (initialCard.aid > 0L) initialCard.aid else 0L

            val primaryRelDeferred = async {
                if (initialCard.bvid.isNotBlank()) fetchPrimaryRelated(initialCard.bvid) else emptyList()
            }
            val tagsDeferred = async {
                if (initialCard.bvid.isNotBlank()) fetchVideoTags(initialCard.bvid) else emptyList()
            }
            val onlineDeferred = async {
                if (initialCard.aid > 0L && initialCard.cid > 0L && initialCard.bvid.isNotBlank()) {
                    fetchOnlineTotalText(initialCard.aid, initialCard.cid, initialCard.bvid)
                } else {
                    ""
                }
            }
            val viewDeferred = async {
                val viewUrl = BiliCore.apiViewUrl(initialCard.bvid)
                val viewBody = if (viewUrl != null) BvHttpClient.rawGet(viewUrl, accountSlot = -1).getOrNull() else null
                val viewParsedJson = viewBody?.let { BiliCore.parseView(it) }
                val parsed = viewParsedJson?.let { BiliModels.parseVideoDetail(it) }
                val copyright = try {
                    viewParsedJson?.let { JSONObject(it).optJSONObject("video")?.optInt("copyright", 0) } ?: 0
                } catch (_: Throwable) {
                    0
                }
                parsed to copyright
            }

            enterTransitionGate.await()
            if (myGen != detailLoadGen || hostDestroyed) return@launch

            var loadedCommentsAid = 0L
            if (earlyCommentsAid > 0L && !viewDeferred.isCompleted) {
                loadedCommentsAid = earlyCommentsAid
                commentsPanel.load(earlyCommentsAid, initialCard.authorMid)
            }

            // 1. Await prefetched view detail
            val (parsedDetail, copyright) = viewDeferred.await()
            currentCopyright = copyright
            if (myGen != detailLoadGen || hostDestroyed) return@launch

            if (parsedDetail != null) {
                detail = parsedDetail
                activeCid = if (initialCard.cid > 0L) initialCard.cid else parsedDetail.cid
                currentParts = parsedDetail.parts

                titleView.text = parsedDetail.title
                authorName.text = parsedDetail.authorName
                if (parsedDetail.authorFace.isNotBlank()) {
                    BvImageLoader.loadAvatar(authorAvatar, parsedDetail.authorFace)
                }
                statsPlayText.text = BvComponents.formatCount(parsedDetail.viewCount)
                statsDmText.text = BvComponents.formatCount(parsedDetail.danmakuCount)
                statsDateText.text = if (parsedDetail.pubDateSec > 0L) formatFullStatsDate(parsedDetail.pubDateSec) else ""

                bvCopyChip.text = parsedDetail.bvid.ifBlank { initialCard.bvid }
                copyrightChip.text = when (currentCopyright) {
                    1 -> "未经作者授权，禁止转载"
                    2 -> "转载"
                    else -> ""
                }
                copyrightChip.visibility = if (copyrightChip.text.isNullOrBlank()) GONE else VISIBLE

                // Bind header essentials immediately and start playback; defer secondary panels to next frame.
                val tagTargetBvid = parsedDetail.bvid.ifBlank { initialCard.bvid }
                controller.loadVideo(
                    bvid = parsedDetail.bvid,
                    aid = parsedDetail.aid,
                    cid = activeCid,
                    title = parsedDetail.title,
                    partsJson = parsedDetail.partRawJson,
                )
                playerView.bindMetadata(parsedDetail.title, parsedDetail.coverUrl, isMetadataRefresh = true)

                launch {
                    val tags = if (tagTargetBvid == initialCard.bvid && initialCard.bvid.isNotBlank()) {
                        tagsDeferred.await()
                    } else {
                        fetchVideoTags(tagTargetBvid)
                    }
                    if (myGen != detailLoadGen) return@launch
                    currentTags.clear()
                    currentTags.addAll(tags)
                    renderTags()
                }
                launch {
                    val text = if (
                        parsedDetail.aid == initialCard.aid &&
                        activeCid == initialCard.cid &&
                        tagTargetBvid == initialCard.bvid &&
                        initialCard.aid > 0L && initialCard.cid > 0L
                    ) {
                        onlineDeferred.await()
                    } else {
                        fetchOnlineTotalText(parsedDetail.aid, activeCid, tagTargetBvid)
                    }
                    if (myGen != detailLoadGen) return@launch
                    if (text.isNotBlank()) {
                        onlineStatGroup.visibility = VISIBLE
                        statsOnlineText.text = text.replace("正在看", "在看")
                    } else {
                        onlineStatGroup.visibility = GONE
                    }
                    statsRow.requestLayout()
                }

                post {
                    if (myGen != detailLoadGen || hostDestroyed) return@post
                    if (parsedDetail.desc.isNotBlank()) {
                        descView.text = parsedDetail.desc
                        descView.visibility = VISIBLE
                    } else {
                        descView.text = ""
                        descView.visibility = GONE
                    }
                    descChevronBtn.visibility = VISIBLE
                    descChevronBtn.rotation = if (descExpanded) 180f else 0f
                    descWrap.visibility = if (descExpanded) VISIBLE else GONE

                    renderParts(parsedDetail.parts)
                    playerView.updatePartsVisibility(parsedDetail.parts, activeCid)

                    if (parsedDetail.aid != loadedCommentsAid) {
                        commentsPanel.load(parsedDetail.aid, parsedDetail.authorMid)
                    } else if (parsedDetail.authorMid > 0L) {
                        commentsPanel.updateUpperMid(parsedDetail.authorMid)
                    }
                    playerView.loadVideoshot(parsedDetail.aid, activeCid, parsedDetail.bvid)
                    playerView.subtitleView.loadForVideo(parsedDetail.aid, activeCid, parsedDetail.bvid) { tracks ->
                        playerView.updateSubtitleButtonVisibility(tracks)
                    }
                    loadSocialState(parsedDetail)
                }

                val targetBvid = parsedDetail.bvid.ifBlank { initialCard.bvid }
                launch {
                    var items = if (targetBvid == initialCard.bvid) {
                        primaryRelDeferred.await()
                    } else {
                        fetchPrimaryRelated(targetBvid)
                    }
                    if (items.isEmpty()) {
                        items = fetchFallbackRelated(
                            bvid = targetBvid,
                            authorMid = parsedDetail.authorMid,
                            authorName = parsedDetail.authorName,
                            title = parsedDetail.title,
                        )
                    }
                    if (myGen == detailLoadGen) {
                        relatedItems.clear()
                        relatedItems.addAll(items.take(20))
                        renderRelatedVideos()
                    }
                }
            } else if (initialCard.cid > 0L) {
                controller.loadVideo(initialCard.bvid, initialCard.aid, initialCard.cid, initialCard.title)
                if (initialCard.aid > 0L && initialCard.aid != loadedCommentsAid) {
                    commentsPanel.load(initialCard.aid, initialCard.authorMid)
                }
                launch {
                    var items = primaryRelDeferred.await()
                    if (items.isEmpty()) {
                        items = fetchFallbackRelated(
                            bvid = initialCard.bvid,
                            authorMid = initialCard.authorMid,
                            authorName = initialCard.authorName,
                            title = initialCard.title,
                        )
                    }
                    if (myGen == detailLoadGen) {
                        relatedItems.clear()
                        relatedItems.addAll(items.take(20))
                        renderRelatedVideos()
                    }
                }
            }
        }
    }

    private suspend fun fetchVideoTags(bvid: String): List<String> {
        val tUrl = BiliCore.apiVideoTagsUrl(bvid) ?: return emptyList()
        val tBody = BvHttpClient.rawGet(tUrl, accountSlot = -1).getOrNull() ?: return emptyList()
        val tJson = BiliCore.parseVideoTags(tBody) ?: return emptyList()
        val arr = try { JSONObject(tJson).optJSONArray("tags") } catch (_: Throwable) { null } ?: return emptyList()
        val out = ArrayList<String>(arr.length())
        for (i in 0 until arr.length()) {
            val name = arr.optJSONObject(i)?.optString("name")?.trim().orEmpty()
            if (name.isNotBlank()) out.add(name)
        }
        return out
    }

    private suspend fun fetchOnlineTotalText(aid: Long, cid: Long, bvid: String): String {
        val oUrl = BiliCore.apiOnlineTotalUrl(aid, cid, bvid) ?: return ""
        val oBody = BvHttpClient.rawGet(oUrl, accountSlot = -1).getOrNull() ?: return ""
        val oJson = BiliCore.parseOnlineTotal(oBody) ?: return ""
        return try { JSONObject(oJson).optString("text") } catch (_: Throwable) { "" }
    }

    private suspend fun fetchPrimaryRelated(bvid: String): List<VideoCardItem> {
        val relUrl = BiliCore.apiRelatedUrl(bvid) ?: return emptyList()
        val relBody = BvHttpClient.rawGet(relUrl, accountSlot = -1).getOrNull() ?: return emptyList()
        val relParsed = BiliCore.parseRelated(relBody) ?: return emptyList()
        return BiliModels.parseFeedPage(relParsed).items.filter { it.bvid != bvid }
    }

    private suspend fun fetchFallbackRelated(
        bvid: String,
        authorMid: Long,
        authorName: String,
        title: String,
    ): List<VideoCardItem> {
        if (authorMid > 0L) {
            val spaceUrl = BiliCore.apiSpaceVideosUrl(authorMid, 1, "pubdate", "")
            val spaceBody = spaceUrl?.let { BvHttpClient.rawGet(it, accountSlot = -1).getOrNull() }
            val spaceParsed = spaceBody?.let { BiliCore.parseSpaceVideos(it) }
            val spaceItems = BiliModels.parseSpaceVideos(spaceParsed).items.filter { it.bvid != bvid }
            if (spaceItems.isNotEmpty()) return spaceItems.take(16)
        }
        val kw = authorName.ifBlank { title.take(14) }.trim()
        if (kw.isNotBlank()) {
            val searchUrl = BiliCore.apiSearchVideoUrl(kw, 1, "totalrank")
            val searchBody = searchUrl?.let { BvHttpClient.rawGet(it, accountSlot = -1).getOrNull() }
            val searchParsed = searchBody?.let { BiliCore.parseFeed(it, BiliCore.FEED_SEARCH) }
            val searchItems = BiliModels.parseFeedPage(searchParsed).items.filter { it.bvid != bvid }
            if (searchItems.isNotEmpty()) return searchItems.take(16)
        }
        return emptyList()
    }

    private fun renderTags() {
        tagsWrap.removeAllViews()
        if (currentTags.isEmpty()) {
            tagsWrap.visibility = GONE
            return
        }
        val darkGlass = darkGlassOverride && inlineMode && !isFullscreen
        tagsWrap.visibility = VISIBLE
        for (tag in currentTags) {
            val chip = TextView(context).apply {
                text = "# $tag"
                maxLines = 1
                setPadding(BvTheme.dp(10), BvTheme.dp(4), BvTheme.dp(10), BvTheme.dp(4))
                BvTheme.applyText(this, TextRole.Meta, ColorRole.TextTertiary, darkOverride = darkGlass)
                background = BvComponents.roundedBg(ColorRole.ControlFill, 12f, darkOverride = darkGlass)
                BvComponents.applyPressFeedback(this)
                setOnClickListener { openInlineOrExternalSearch(tag) }
            }
            tagsWrap.addView(chip)
        }
    }

    private inner class RelatedVideoRowView(context: Context) : LinearLayout(context) {
        private val coverW = BvTheme.dp(160)
        private val coverH = BvTheme.dp(90)
        private val thumbWrap = FrameLayout(context)
        private val thumb = ImageView(context)
        private val durPill = TextView(context)
        private val title = TextView(context)
        private val pill = TextView(context)
        private val upIc = BvComponents.createIconView(context, R.drawable.ic_bili_up_14, 14, ColorRole.TextTertiary)
        private val upTv = TextView(context)
        private val playStatIc = BvComponents.createIconView(context, R.drawable.ic_bili_play_14, 14, ColorRole.TextTertiary)
        private val playStatTv = TextView(context)
        private val dmStatIc = BvComponents.createIconView(context, R.drawable.ic_bili_danmaku_14, 14, ColorRole.TextTertiary)
        private val dmStatTv = TextView(context)
        private val overflowBtn = BvComponents.createIconView(context, R.drawable.ic_dots_vertical_18, 18, ColorRole.TextTertiary)
        private var boundItem: VideoCardItem? = null
        private var boundCoverUrl: String = ""
        private var lastDarkKey: Int = -1

        init {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            layoutParams = RecyclerView.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
            setPadding(0, BvTheme.dp(10), 0, BvTheme.dp(10))
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                boundItem?.let { switchToVideo(it, previewDrawable = thumb.drawable) }
            }

            val radius = BvTheme.dpF(BvTheme.Radius.CONTROL)
            thumb.apply {
                scaleType = ImageView.ScaleType.CENTER_CROP
                clipToOutline = true
                outlineProvider = object : ViewOutlineProvider() {
                    override fun getOutline(v: View, outline: Outline) {
                        outline.setRoundRect(0, 0, v.width, v.height, radius)
                    }
                }
            }
            thumbWrap.addView(thumb, FrameLayout.LayoutParams(coverW, coverH))
            durPill.setPadding(BvTheme.dp(5), BvTheme.dp(1), BvTheme.dp(5), BvTheme.dp(1))
            thumbWrap.addView(
                durPill,
                FrameLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.END).apply {
                    setMargins(0, 0, BvTheme.dp(5), BvTheme.dp(5))
                },
            )
            addView(thumbWrap, LayoutParams(coverW, coverH).apply { marginEnd = BvTheme.dp(10) })

            val col = LinearLayout(context).apply { orientation = VERTICAL }
            title.maxLines = 2
            title.ellipsize = TextUtils.TruncateAt.END
            col.addView(title, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                bottomMargin = BvTheme.dp(6)
            })

            val subRow = LinearLayout(context).apply {
                orientation = HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
            }
            pill.maxLines = 1
            pill.setPadding(BvTheme.dp(5), BvTheme.dp(1), BvTheme.dp(5), BvTheme.dp(1))
            subRow.addView(pill, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
                marginEnd = BvTheme.dp(6)
            })
            subRow.addView(upIc, LayoutParams(BvTheme.dp(14), BvTheme.dp(14)).apply { marginEnd = BvTheme.dp(4) })
            upTv.maxLines = 1
            upTv.ellipsize = TextUtils.TruncateAt.END
            subRow.addView(upTv, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            col.addView(subRow, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                bottomMargin = BvTheme.dp(4)
            })

            val statLine = LinearLayout(context).apply {
                orientation = HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
            }
            statLine.addView(playStatIc, LayoutParams(BvTheme.dp(14), BvTheme.dp(14)).apply { marginEnd = BvTheme.dp(3) })
            statLine.addView(playStatTv, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
                marginEnd = BvTheme.dp(10)
            })
            statLine.addView(dmStatIc, LayoutParams(BvTheme.dp(14), BvTheme.dp(14)).apply { marginEnd = BvTheme.dp(3) })
            statLine.addView(dmStatTv, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            overflowBtn.apply {
                setPadding(BvTheme.dp(6), BvTheme.dp(6), BvTheme.dp(2), BvTheme.dp(6))
                BvComponents.applyPressFeedback(this)
                setOnClickListener { boundItem?.let { showRelatedOverflowMenu(this, it) } }
            }
            statLine.addView(overflowBtn, LayoutParams(BvTheme.dp(26), BvTheme.dp(30)))
            col.addView(statLine)
            addView(col, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        }

        fun bind(item: VideoCardItem) {
            boundItem = item
            val darkGlass = darkGlassOverride && inlineMode && !isFullscreen
            val themeKey = (if (BvTheme.isDark) 1 else 0) or (if (darkGlass) 2 else 0)
            if (lastDarkKey != themeKey) {
                lastDarkKey = themeKey
                BvTheme.applyText(durPill, TextRole.Micro, ColorRole.OnMedia, monospacedDigits = true)
                durPill.background = BvComponents.roundedBg(ColorRole.MediaScrim, 4f)
                BvTheme.applyText(title, TextRole.RelatedTitle, ColorRole.TextPrimary, darkOverride = darkGlass)
                BvTheme.applyText(pill, TextRole.Badge, ColorRole.RcmdBadgeText, darkOverride = darkGlass)
                pill.background = BvComponents.roundedBg(ColorRole.RcmdBadgeBg, 4f, darkOverride = darkGlass)
                BvComponents.tintIcon(upIc, ColorRole.TextTertiary, darkOverride = darkGlass)
                BvTheme.applyText(upTv, TextRole.Meta, ColorRole.TextTertiary, darkOverride = darkGlass)
                BvComponents.tintIcon(playStatIc, ColorRole.TextTertiary, darkOverride = darkGlass)
                BvTheme.applyText(playStatTv, TextRole.Meta, ColorRole.TextTertiary, monospacedDigits = true, darkOverride = darkGlass)
                BvComponents.tintIcon(dmStatIc, ColorRole.TextTertiary, darkOverride = darkGlass)
                BvTheme.applyText(dmStatTv, TextRole.Meta, ColorRole.TextTertiary, monospacedDigits = true, darkOverride = darkGlass)
                BvComponents.tintIcon(overflowBtn, ColorRole.TextTertiary, darkOverride = darkGlass)
            }
            if (item.durationText.isNotBlank()) {
                durPill.text = item.durationText
                durPill.visibility = VISIBLE
            } else {
                durPill.visibility = GONE
            }
            if (boundCoverUrl != item.coverUrl) {
                boundCoverUrl = item.coverUrl
                BvImageLoader.loadCover(thumb, item.coverUrl, coverW, coverH, 0f)
            }
            title.text = item.title
            if (item.rcmdReason.isNotBlank()) {
                pill.text = item.rcmdReason
                pill.visibility = VISIBLE
            } else {
                pill.visibility = GONE
            }
            if (item.authorName.isNotBlank()) {
                upIc.visibility = VISIBLE
                upTv.visibility = VISIBLE
                upTv.text = item.authorName
            } else {
                upIc.visibility = GONE
                upTv.visibility = GONE
            }
            playStatTv.text = BvComponents.formatCount(item.viewCount)
            dmStatTv.text = BvComponents.formatCount(item.danmakuCount)
        }
    }

    private inner class InfoFeedAdapter : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        override fun getItemCount(): Int = 1 + relatedItems.size
        override fun getItemViewType(position: Int): Int = if (position == 0) 0 else 1

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            return if (viewType == 0) {
                (infoContent.parent as? ViewGroup)?.removeView(infoContent)
                object : RecyclerView.ViewHolder(infoContent) {}
            } else {
                object : RecyclerView.ViewHolder(RelatedVideoRowView(parent.context)) {}
            }
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
            if (position > 0) {
                val item = relatedItems.getOrNull(position - 1) ?: return
                (holder.itemView as RelatedVideoRowView).bind(item)
            }
        }
    }

    private fun renderRelatedVideos() {
        ++relatedRenderGen
        relatedDivider.visibility = GONE
        infoAdapter.notifyDataSetChanged()
        infoBottomBlur.invalidateBackdropAndBlur()
    }

    private fun showRelatedOverflowMenu(anchor: View, item: VideoCardItem) {
        val items = listOf(
            BvMenuItem("添加至稍后再看") {
                if (!AccountSession.isMainLoggedIn()) {
                    QrLoginDialog(context, AccountSession.snapshot().mainSlot).show()
                } else if (item.aid > 0L) {
                    val form = BiliCore.apiLaterBody(item.aid, 1)
                    if (form != null) {
                        scope.launch {
                            val resp = BvHttpClient.rawPostResponse(BvEndpoints.LATER_ADD, form).getOrNull()
                            val res = resp?.let { BiliModels.parseActionResult(BiliCore.parseActionResult(it.body)) }
                            if (res?.ok == true) {
                                BvContentPreloader.refreshLaterSilently(context)
                            }
                            BvComponents.showToast(
                                this@VideoDetailPage,
                                if (res?.ok == true) "已添加到稍后再看" else (res?.message?.ifBlank { "操作失败" } ?: "网络异常"),
                                isError = res?.ok != true,
                            )
                        }
                    }
                }
            },
            BvMenuItem("复制链接") {
                val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                cm?.setPrimaryClip(ClipData.newPlainText("Bilibili Video", "https://www.bilibili.com/video/${item.bvid}"))
                BvComponents.showToast(this, "已复制视频链接")
            },
        )
        BvAnchoredMenu.show(anchor, items, widthDp = 156, darkOverride = darkGlassOverride)
    }

    private fun renderParts(parts: List<VideoPart>) {
        partsStrip.removeAllViews()
        if (parts.size <= 1) {
            partsHeaderRow.visibility = GONE
            partsScroll.visibility = GONE
            return
        }
        val activeIdx = parts.indexOfFirst { it.cid == activeCid }.coerceAtLeast(0)
        partsHeader.text = "选集 (P${activeIdx + 1}/${parts.size})"
        partsHeaderRow.visibility = VISIBLE
        partsScroll.visibility = if (partsExpanded) VISIBLE else GONE
        partsHeaderChevron.rotation = if (partsExpanded) 180f else 0f
        for (p in parts) {
            val active = p.cid == activeCid
            val card = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(BvTheme.dp(10), BvTheme.dp(7), BvTheme.dp(10), BvTheme.dp(7))
                background = BvComponents.roundedBg(
                    if (active) ColorRole.AccentSoft else ColorRole.ControlFill,
                    BvTheme.Radius.CONTROL,
                    if (active) ColorRole.Accent else null,
                )
                BvComponents.applyPressFeedback(this)
                setOnClickListener {
                    if (p.cid != activeCid) {
                        activeCid = p.cid
                        controller.switchPart(p.cid)
                        playerView.updatePartsVisibility(currentParts, activeCid)
                        renderParts(currentParts)
                    }
                }
            }
            val topLine = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
            }
            val pLabel = TextView(context).apply {
                text = "P${p.page}"
                BvTheme.applyText(this, TextRole.Micro, if (active) ColorRole.AccentText else ColorRole.TextTertiary, monospacedDigits = true)
            }
            topLine.addView(pLabel, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            if (active) {
                topLine.addView(EqualizerBarsView(context), LinearLayout.LayoutParams(BvTheme.dp(12), BvTheme.dp(10)))
            }
            card.addView(topLine, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                bottomMargin = BvTheme.dp(2)
            })
            val pTitle = TextView(context).apply {
                text = p.title.ifBlank { "第${p.page}P" }
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
                BvTheme.applyText(this, TextRole.Meta, if (active) ColorRole.AccentText else ColorRole.TextPrimary)
            }
            card.addView(pTitle, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
            partsStrip.addView(card, LinearLayout.LayoutParams(BvTheme.dp(160), BvTheme.dp(56)).apply {
                marginEnd = BvTheme.dp(8)
            })
        }
    }

    override fun canInteractivePopAt(x: Float, y: Float): Boolean {
        if (isFullscreen || pinchActive || pinchAnimating || expandedInlineOverlay.visibility == VISIBLE || hasActiveImageViewer()) return false
        val splitEdge = if (commentsSlot.left > 0) commentsSlot.left.toFloat() else resources.displayMetrics.widthPixels * 0.56f
        if (isLandscapeSplit && x >= splitEdge && panelNav.depth > 1) {
            return false
        }
        val valPlayerH = if (isLandscapeSplit) {
            playerSlot.height
        } else {
            (portraitBasePlayerH - portraitCollapsePx).coerceAtLeast(0)
        }
        val inPlayerRect = if (isLandscapeSplit) {
            x < splitEdge && y <= effectiveTopInset() + valPlayerH
        } else {
            y <= effectiveTopInset() + valPlayerH
        }
        if (inPlayerRect) return false
        if (!isLandscapeSplit && portraitTabIndex == 1 && (x > BvTheme.dpF(36f) || panelNav.depth > 1)) {
            return false
        }
        return true
    }

    override fun onHostBackPressed(): Boolean {
        if (expandedInlineOverlay.visibility == VISIBLE) {
            if ((expandedInlineView as? PopInterceptable)?.onHostBackPressed() == true) {
                return true
            }
            if (inlineSheetIsPortraitDetached) {
                if (!inlineSheetHalfScreen) {
                    expandedInlineView?.let { collapsePortraitInlineSheetToHalfScreen(it) }
                        ?: dismissPortraitInlineSheet(immediate = true)
                } else {
                    dismissPortraitInlineSheet()
                }
            } else {
                collapseExpandedInlineView()
            }
            return true
        }
        if (commentsSheetSlot.visibility == VISIBLE || sheetOverlay.visibility == VISIBLE) {
            dismissActionSheets()
            return true
        }
        if (fsCommentsOpen) {
            if (panelNav.pop(animated = true) || commentsPanel.onBackPressed()) return true
            toggleFullscreenCommentsDrawer(false)
            return true
        }
        if (isFullscreen) {
            animateFullscreenTransition(false)
            return true
        }
        if (panelNav.pop(animated = true) || commentsPanel.onBackPressed()) {
            return true
        }
        return false
    }

    fun isPlayingForBackground(): Boolean = controller.isPlaying()

    fun pauseForBackground() {
        playerView.pausePlayback()
    }

    fun handleKeyDown(keyCode: Int): Boolean {
        return when (keyCode) {
            android.view.KeyEvent.KEYCODE_SPACE -> {
                controller.togglePlayPause()
                true
            }
            android.view.KeyEvent.KEYCODE_DPAD_LEFT -> {
                val target = (controller.exoPlayer.currentPosition - 10_000L).coerceAtLeast(0L)
                controller.seekTo(target)
                true
            }
            android.view.KeyEvent.KEYCODE_DPAD_RIGHT -> {
                val dur = controller.exoPlayer.duration.coerceAtLeast(0L)
                val target = if (dur > 0L) (controller.exoPlayer.currentPosition + 10_000L).coerceAtMost(dur) else controller.exoPlayer.currentPosition + 10_000L
                controller.seekTo(target)
                true
            }
            android.view.KeyEvent.KEYCODE_DPAD_UP -> {
                val am = context.getSystemService(Context.AUDIO_SERVICE) as? android.media.AudioManager
                am?.adjustStreamVolume(android.media.AudioManager.STREAM_MUSIC, android.media.AudioManager.ADJUST_RAISE, android.media.AudioManager.FLAG_SHOW_UI)
                playerView.resetFineVolumeGain()
                true
            }
            android.view.KeyEvent.KEYCODE_DPAD_DOWN -> {
                val am = context.getSystemService(Context.AUDIO_SERVICE) as? android.media.AudioManager
                am?.adjustStreamVolume(android.media.AudioManager.STREAM_MUSIC, android.media.AudioManager.ADJUST_LOWER, android.media.AudioManager.FLAG_SHOW_UI)
                playerView.resetFineVolumeGain()
                true
            }
            android.view.KeyEvent.KEYCODE_F -> {
                animateFullscreenTransition(!isFullscreen)
                true
            }
            android.view.KeyEvent.KEYCODE_D -> {
                playerView.toggleDanmakuEnabled()
                true
            }
            android.view.KeyEvent.KEYCODE_ESCAPE -> {
                onHostBackPressed()
            }
            else -> false
        }
    }

    private fun captureFullscreenCommentsGlass() {
        if (!fsCommentsOpen) return
        val drawerW = (fsCommentsDrawer.layoutParams?.width ?: fullscreenCommentsDrawerWidthPx()).coerceAtLeast(BvTheme.dp(240))
        val loc = IntArray(2)
        getLocationOnScreen(loc)
        val drawerScreenRect = Rect(
            loc[0] + (width - drawerW).coerceAtLeast(0),
            loc[1],
            loc[0] + width.coerceAtLeast(drawerW),
            loc[1] + height.coerceAtLeast(BvTheme.dp(200)),
        )
        fsCommentsDrawer.captureFromSurfaceViewAsync(
            playerView.getVideoSurfaceView(),
            drawerScreenRect,
            fallbackPoster = playerView.currentPosterBitmap(),
        )
    }

    private fun propagateDarkGlassToPanelNav(enabled: Boolean) {
        commentsPanel.setDarkGlassOverride(enabled)
        for (i in 0 until panelNav.childCount) {
            when (val child = panelNav.getChildAt(i)) {
                is CommentDetailPanel -> child.setDarkGlassOverride(enabled)
                is SearchPage -> child.setDarkGlassOverride(enabled && child !== expandedInlineView)
                is UserSpacePage -> child.setDarkGlassOverride(enabled && child !== expandedInlineView)
                is DynamicDetailPanel -> child.setDarkGlassOverride(enabled && child !== expandedInlineView)
                is VideoDetailPage -> child.setDarkGlassOverride(enabled && child !== expandedInlineView)
            }
        }
    }

    fun setDarkGlassOverride(enabled: Boolean) {
        if (darkGlassOverride == enabled) return
        darkGlassOverride = enabled
        applyTheme()
    }

    private fun toggleFullscreenCommentsDrawer(open: Boolean) {
        if (open == fsCommentsOpen) return
        fsCommentsOpen = open
        fsCommentsSyncedFirstGlass = false
        playerView.setFullscreenCommentsOpen(open)
        fsGlassHandler.removeCallbacks(fsGlassRefreshRunnable)
        removeCallbacks(pendingRotateFullscreenFallback)
        removeCallbacks(releaseTabletPortraitLockRunnable)
        if (open) {
            val drawerW = fullscreenCommentsDrawerWidthPx()
            (fsCommentsDrawer.layoutParams as? LayoutParams)?.let { lp ->
                if (lp.width != drawerW) {
                    lp.width = drawerW
                    fsCommentsDrawer.layoutParams = lp
                }
            }
            fsCommentsDrawer.animate().setListener(null).cancel()
            fsCommentsBackdrop.animate().setListener(null).cancel()
            fsCommentsDrawer.alpha = 1f
            fsCommentsDrawer.applyTheme()
            (panelNav.parent as? ViewGroup)?.removeView(panelNav)
            fsCommentsDrawer.removeAllViews()
            panelNav.setTransparentBackground(true)
            panelNav.visibility = VISIBLE
            commentsPanel.setInsideSurfaceCard(true)
            commentsPanel.setCompactMode(false)
            propagateDarkGlassToPanelNav(true)
            fsCommentsDrawer.addView(panelNav, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            fsCommentsBackdrop.alpha = 1f
            fsCommentsBackdrop.visibility = VISIBLE

            captureFullscreenCommentsGlass()
            OneShotPreDrawListener.add(fsCommentsDrawer) { captureFullscreenCommentsGlass() }
            fsGlassHandler.postDelayed(fsGlassRefreshRunnable, 33L)

            fsCommentsDrawer.translationX = drawerW.toFloat()
            fsCommentsDrawer.animate().translationX(0f).setDuration(BvTheme.Motion.PANEL_MS).start()
        } else {
            fsCommentsDrawer.animate().setListener(null).cancel()
            fsCommentsBackdrop.animate().setListener(null).cancel()
            val drawerW = fsCommentsDrawer.width.takeIf { it > 0 } ?: fullscreenCommentsDrawerWidthPx()
            val cleanup = {
                fsCommentsDrawer.translationX = 0f
                fsCommentsBackdrop.alpha = 1f
                fsCommentsDrawer.resetSurfaceCopyFlag()
                fsCommentsDrawer.removeAllViews()
                fsCommentsBackdrop.visibility = GONE
                panelNav.setTransparentBackground(inlineMode)
                propagateDarkGlassToPanelNav(false)
                restoreCommentsPanelToSlot()
                commentsPanel.setCompactMode(!isLandscapeSplit)
            }
            if (BvTheme.reduceMotion || !fsCommentsBackdrop.isShown) {
                cleanup()
            } else {
                fsCommentsBackdrop.animate().alpha(0f).setDuration(BvTheme.Motion.RELEASE_MS).start()
                fsCommentsDrawer.animate()
                    .translationX(drawerW.toFloat())
                    .setDuration(BvTheme.Motion.RELEASE_MS)
                    .setInterpolator(DecelerateInterpolator())
                    .withEndAction { cleanup() }
                    .start()
            }
        }
        syncCommentsCardShadowBounds()
    }

    private fun restoreCommentsPanelToSlot() {
        if (fsCommentsOpen) return
        val targetParent = if (isLandscapeSplit) commentsSlot else portraitPager
        if (panelNav.parent === targetParent) {
            if (isLandscapeSplit) {
                infoBottomBlur.visibility = VISIBLE
                panelNav.visibility = VISIBLE
                commentsPanel.setInsideSurfaceCard(true)
            }
            return
        }
        (panelNav.parent as? ViewGroup)?.removeView(panelNav)
        if (isLandscapeSplit) {
            infoBottomBlur.visibility = VISIBLE
            panelNav.visibility = VISIBLE
            commentsPanel.setInsideSurfaceCard(true)
            commentsSlot.addView(panelNav, 0, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        } else {
            commentsPanel.setInsideSurfaceCard(inlineMode)
            portraitPager.addView(panelNav, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            selectPortraitTab(portraitTabIndex)
        }
    }

    override fun panelUniqueKey(): String = "video:${initialCard.bvid}"

    override fun canPanelInteractivePopAt(x: Float, y: Float): Boolean = canInteractivePopAt(x, y)

    override fun onPanelThemeChanged() = applyTheme()

    override fun onPanelDismissInputs() {
        dismissActionSheets()
        (panelNav.topView() as? PanelContentView)?.onPanelDismissInputs()
    }

    override fun onPanelTeardown() = onHostDestroyed()

    override fun onHostThemeChanged() {
        applyTheme()
    }

    override fun onHostEnterTransitionFinished() {
        enterTransitionGate.complete(Unit)
    }

    override fun onHostWillPop() {
        commentsPanel.onPanelDismissInputs()
        (panelNav.topView() as? PanelContentView)?.onPanelDismissInputs()
    }

    override fun onHostDestroyed() {
        hostDestroyed = true
        clearSwitchTransitionOverlay()
        playerView.restoreSystemBrightness()
        disableOrientationListener()
        orientationListener = null
        manualPortraitLock = false
        fullscreenLockedLandscape = false
        ignoreAutoFullscreenUntilMs = 0L
        enterTransitionGate.complete(Unit)
        fsGlassHandler.removeCallbacks(fsGlassRefreshRunnable)
        removeCallbacks(pendingRotateFullscreenFallback)
        removeCallbacks(releaseTabletPortraitLockRunnable)
        if (inlineSheetIsPortraitDetached) {
            dismissPortraitInlineSheet(immediate = true)
        } else {
            collapseExpandedInlineView()
        }
        if (!inlineMode && isFullscreen) setFullscreen(false)
        if (!inlineMode) {
            (context as? Activity)?.let { act ->
                if (act.requestedOrientation != ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED) {
                    act.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                }
            }
        }
        panelNav.clearAll()
        playerView.stopTicking()
        controller.release()
        if (detail != null) {
            BvContentPreloader.refreshHistorySilently(context)
        }
        scope.cancel()
    }

    fun switchToVideo(
        nextCard: VideoCardItem,
        previewDrawable: android.graphics.drawable.Drawable? = null,
    ) {
        clearSwitchTransitionOverlay()
        controller.stopForSwitch()
        loadJob?.cancel()
        ++detailLoadGen
        ++relatedRenderGen
        playerView.restoreSystemBrightness()
        if (inlineSheetIsPortraitDetached) {
            dismissPortraitInlineSheet(immediate = true)
        } else {
            collapseExpandedInlineView()
        }
        dismissActionSheets()
        portraitCollapseAnimator?.cancel()
        portraitCollapsePx = 0
        playerView.visibility = VISIBLE
        playerView.setCollapseOverlayProgress(0f)
        syncPortraitPlayerCollapse()

        val animateSwitch = !BvTheme.reduceMotion && isAttachedToWindow && width > 0 && height > 0
        val targetPane: View? = if (isLandscapeSplit) infoBottomBlur else portraitPager
        val outBounds = Rect()
        if (animateSwitch && targetPane != null && targetPane.width > 8 && targetPane.height > 8) {
            try {
                val sw = (targetPane.width / 2).coerceAtLeast(1)
                val sh = (targetPane.height / 2).coerceAtLeast(1)
                val snap = Bitmap.createBitmap(sw, sh, Bitmap.Config.ARGB_8888)
                val sc = Canvas(snap)
                sc.scale(0.5f, 0.5f)
                targetPane.draw(sc)
                val paneLoc = IntArray(2)
                val myLoc = IntArray(2)
                targetPane.getLocationInWindow(paneLoc)
                getLocationInWindow(myLoc)
                outBounds.set(
                    paneLoc[0] - myLoc[0],
                    paneLoc[1] - myLoc[1],
                    paneLoc[0] - myLoc[0] + targetPane.width,
                    paneLoc[1] - myLoc[1] + targetPane.height,
                )
                switchSnapshotBmp = snap
            } catch (_: Throwable) {
                switchSnapshotBmp = null
            }
        }

        initialCard = nextCard
        detail = null
        activeCid = nextCard.cid
        currentParts = emptyList()
        inWatchLater = false
        socialSnapshot = null
        updateSocialUi(null)
        relatedItems.clear()
        infoAdapter.notifyDataSetChanged()
        relatedDivider.visibility = GONE
        partsHeaderRow.visibility = GONE
        partsScroll.visibility = GONE
        descExpanded = false
        descWrap.visibility = GONE
        descView.visibility = GONE
        currentTags.clear()
        tagsWrap.removeAllViews()
        tagsWrap.visibility = GONE
        copyrightChip.visibility = GONE
        descChevronBtn.rotation = 0f
        titleView.text = nextCard.title
        authorName.text = nextCard.authorName
        if (nextCard.authorFace.isNotBlank()) {
            BvImageLoader.loadAvatar(authorAvatar, nextCard.authorFace)
        } else {
            authorAvatar.setImageDrawable(null)
        }
        authorFansView.animate().cancel()
        authorFansView.text = " "
        authorFansView.alpha = 0f
        authorFansView.visibility = INVISIBLE
        statsPlayText.text = BvComponents.formatCount(nextCard.viewCount)
        statsDmText.text = BvComponents.formatCount(nextCard.danmakuCount)
        statsDateText.text = ""
        onlineStatGroup.visibility = GONE
        bvCopyChip.text = nextCard.bvid
        commentTabBtn.text = "评论"
        commentsPanel.clearForSwitch()
        playerView.resetForVideoSwitch(nextCard.title, nextCard.coverUrl, previewDrawable)
        if (!isLandscapeSplit && portraitTabIndex != 0) {
            selectPortraitTab(0, animated = false)
        }
        panelNav.popToRoot(animated = false)
        loadAllData()
        infoRecycler.scrollToPosition(0)
        infoBottomBlur.invalidateBackdropAndBlur()

        if (animateSwitch) {
            playerView.playVideoSwitchPosterTransition()
            val incomingViews: List<View> = if (isLandscapeSplit) {
                listOf(infoBottomBlur, commentsSlot)
            } else {
                listOf(portraitPager)
            }
            val slidePx = BvTheme.dpF(72f)
            val snapBmp = switchSnapshotBmp
            if (snapBmp != null && !outBounds.isEmpty) {
                val snapView = ImageView(context).apply {
                    scaleType = ImageView.ScaleType.FIT_XY
                    setImageBitmap(snapBmp)
                    isClickable = false
                    isFocusable = false
                }
                switchSnapshotOverlay = snapView
                addView(snapView, LayoutParams(outBounds.width(), outBounds.height()).apply {
                    leftMargin = outBounds.left
                    topMargin = outBounds.top
                })
                snapView.animate()
                    .translationX(-BvTheme.dpF(48f))
                    .alpha(0f)
                    .setDuration(200L)
                    .setInterpolator(DecelerateInterpolator())
                    .withEndAction {
                        if (switchSnapshotOverlay === snapView) {
                            clearSwitchTransitionOverlay()
                        }
                    }
                    .start()
            }
            for (v in incomingViews) {
                v.animate().cancel()
                v.translationX = slidePx
                v.alpha = 0f
                v.animate()
                    .translationX(0f)
                    .alpha(1f)
                    .setDuration(280L)
                    .setInterpolator(pinchSpringInterpolator)
                    .start()
            }
        }
    }

    private fun pauseNonTopInlineVideosInPanelNav() {
        val top = panelNav.topView()
        for (i in 0 until panelNav.childCount) {
            val child = panelNav.getChildAt(i)
            if (child is VideoDetailPage && child !== top) {
                child.playerView.pausePlayback()
            }
        }
    }

    private fun pushInlineVideoDetail(card: VideoCardItem) {
        if (card.bvid.isBlank()) return
        if (inlineMode) {
            onOpenVideo(card)
            return
        }
        if (expandedInlineView != null) {
            collapseExpandedInlineView(immediate = true)
        }
        pauseNonTopInlineVideosInPanelNav()
        playerView.pausePlayback()
        (panelNav.topView() as? PanelContentView)?.onPanelDismissInputs()

        val inlineDetail = VideoDetailPage(
            context = context,
            initialCard = card,
            topInsetPx = currentTopInset,
            bottomInsetPx = currentBottomInset,
            onBack = { panelNav.pop(animated = true) },
            onOpenVideo = { next -> pushInlineVideoDetail(next) },
            onSearchWord = { kw -> openInlineOrExternalSearch(kw) },
            onOpenUserSpace = { m, n, a -> openInlineOrExternalUserSpace(m, n, a) },
            sharedPool = sharedPool,
            onOpenDynamicDetail = { dyn -> pushInlineDynamicDetail(dyn) },
            onOpenAudio = onOpenAudio,
            inlineMode = true,
            onInlineFullscreenChanged = { d, wantsFs ->
                if (wantsFs) expandInlineViewFullscreen(d) else collapseExpandedInlineView()
            },
            inlineImageViewerHostProvider = { rightColumnImageHost() },
        )
        inlineDetail.setDarkGlassOverride(fsCommentsOpen)
        panelNav.push(inlineDetail, uniqueKey = "video:${card.bvid}")
    }

    private fun pushInlineDynamicDetail(item: DynamicItem, scrollToComments: Boolean = false) {
        if (inlineMode) {
            onOpenDynamicDetail(item)
            return
        }
        if (expandedInlineView != null) {
            collapseExpandedInlineView(immediate = true)
        }
        (panelNav.topView() as? PanelContentView)?.onPanelDismissInputs()
        val usePortraitSheet = !isLandscapeSplit && !fsCommentsOpen && !inlineMode
        lateinit var detailPanel: DynamicDetailPanel
        detailPanel = DynamicDetailPanel(
            context = context,
            initialItem = item,
            onBack = {
                if (inlineSheetIsPortraitDetached && expandedInlineView === detailPanel) {
                    dismissPortraitInlineSheet()
                } else {
                    panelNav.pop(animated = true)
                }
            },
            onOpenVideo = { card ->
                if (expandedInlineView === detailPanel) {
                    if (inlineSheetIsPortraitDetached) {
                        playerView.pausePlayback()
                        onOpenVideo(card)
                    } else {
                        collapseExpandedInlineView(immediate = true)
                        switchToVideo(card)
                    }
                } else if (!isLandscapeSplit && !fsCommentsOpen && portraitTabIndex == 0) {
                    switchToVideo(card)
                } else {
                    pushInlineVideoDetail(card)
                }
            },
            onOpenUserSpace = { m -> openInlineOrExternalUserSpace(m, "", "") },
            onSearchWord = { kw -> openInlineOrExternalSearch(kw) },
            inlineMode = true,
            onOpenUrl = { raw -> openLinkTarget(raw) },
            onPushReplyPanel = { rp -> panelNav.push(rp) },
            onPopReplyPanel = { panelNav.pop(animated = true) },
            scrollToComments = scrollToComments,
            imageViewerHostProvider = { rightColumnImageHost() },
            isInlineImageViewer = { isRightColumnInlineImage() },
            onToggleInlineFullscreen = { panel, wantsFs ->
                if (inlineSheetIsPortraitDetached && expandedInlineView === panel) {
                    if (wantsFs) expandPortraitInlineSheetToFullscreen(panel)
                    else collapsePortraitInlineSheetToHalfScreen(panel)
                } else {
                    if (wantsFs) expandInlineViewFullscreen(panel) else collapseExpandedInlineView()
                }
            },
        )
        if (usePortraitSheet) {
            presentPortraitInlineSheet(detailPanel)
        } else {
            detailPanel.applyInsets(0)
            detailPanel.setDarkGlassOverride(fsCommentsOpen)
            panelNav.push(detailPanel, uniqueKey = "dynamic:${item.id}")
        }
    }

    private fun openInlineOrExternalSearch(keyword: String) {
        if (inlineMode) {
            if (isFullscreen) setFullscreen(false)
            playerView.pausePlayback()
            onSearchWord(keyword)
            return
        }
        if (!isLandscapeSplit && !fsCommentsOpen && portraitTabIndex == 0) {
            onSearchWord(keyword)
            return
        }
        val usePortraitSheet = !isLandscapeSplit && !fsCommentsOpen && !inlineMode
        val pool = sharedPool ?: RecyclerView.RecycledViewPool()
        lateinit var inlineSearch: SearchPage
        inlineSearch = SearchPage(
            context = context,
            sharedPool = pool,
            onOpenVideo = { card ->
                if (expandedInlineView === inlineSearch) {
                    if (inlineSheetIsPortraitDetached) {
                        playerView.pausePlayback()
                        onOpenVideo(card)
                    } else {
                        collapseExpandedInlineView(immediate = true)
                        switchToVideo(card)
                    }
                } else {
                    pushInlineVideoDetail(card)
                }
            },
            inlineMode = true,
            initialKeyword = keyword,
            onCloseInline = {
                if (inlineSheetIsPortraitDetached && expandedInlineView === inlineSearch) {
                    dismissPortraitInlineSheet()
                } else {
                    panelNav.pop(animated = true)
                }
            },
            onOpenUserSpace = { mid, name, avatar ->
                if (inlineSheetIsPortraitDetached && expandedInlineView === inlineSearch) {
                    dismissPortraitInlineSheet(immediate = true)
                }
                openInlineOrExternalUserSpace(mid, name, avatar)
            },
            onToggleInlineFullscreen = { page, wantsFs ->
                if (inlineSheetIsPortraitDetached && expandedInlineView === page) {
                    if (wantsFs) expandPortraitInlineSheetToFullscreen(page)
                    else collapsePortraitInlineSheetToHalfScreen(page)
                } else {
                    if (wantsFs) expandInlineViewFullscreen(page) else collapseExpandedInlineView()
                }
            },
        )
        if (usePortraitSheet) {
            presentPortraitInlineSheet(inlineSearch)
        } else {
            inlineSearch.applyInsets(0, currentBottomInset)
            inlineSearch.setDarkGlassOverride(fsCommentsOpen)
            panelNav.push(inlineSearch, uniqueKey = "search:$keyword")
        }
    }

    private fun openInlineOrExternalUserSpace(mid: Long, name: String, avatar: String) {
        if (mid <= 0L) return
        if (inlineMode) {
            if (isFullscreen) setFullscreen(false)
            playerView.pausePlayback()
            onOpenUserSpace(mid, name, avatar)
            return
        }
        if (!isLandscapeSplit && !fsCommentsOpen && portraitTabIndex == 0) {
            playerView.pausePlayback()
            onOpenUserSpace(mid, name, avatar)
            return
        }
        val usePortraitSheet = !isLandscapeSplit && !fsCommentsOpen && !inlineMode
        lateinit var inlineSpace: UserSpacePage
        inlineSpace = UserSpacePage(
            context = context,
            mid = mid,
            initialName = name,
            initialAvatar = avatar,
            onBack = {
                if (inlineSheetIsPortraitDetached && expandedInlineView === inlineSpace) {
                    dismissPortraitInlineSheet()
                } else {
                    panelNav.pop(animated = true)
                }
            },
            onOpenVideo = { card ->
                if (expandedInlineView === inlineSpace) {
                    if (inlineSheetIsPortraitDetached) {
                        playerView.pausePlayback()
                        onOpenVideo(card)
                    } else {
                        collapseExpandedInlineView(immediate = true)
                        switchToVideo(card)
                    }
                } else {
                    pushInlineVideoDetail(card)
                }
            },
            onOpenUserSpace = { nextMid -> openInlineOrExternalUserSpace(nextMid, "", "") },
            onOpenDynamicDetail = { dyn -> pushInlineDynamicDetail(dyn) },
            inlineMode = true,
            onExpandFullscreen = {
                if (inlineSheetIsPortraitDetached && expandedInlineView === inlineSpace) {
                    if (inlineSheetHalfScreen) expandPortraitInlineSheetToFullscreen(inlineSpace)
                    else collapsePortraitInlineSheetToHalfScreen(inlineSpace)
                } else {
                    if (expandedInlineView === inlineSpace) collapseExpandedInlineView()
                    else expandInlineViewFullscreen(inlineSpace)
                }
            },
            imageViewerHostProvider = {
                if (expandedInlineView === inlineSpace) null else rightColumnImageHost()
            },
            isInlineImageViewer = {
                expandedInlineView !== inlineSpace && isRightColumnInlineImage()
            },
        )
        if (usePortraitSheet) {
            presentPortraitInlineSheet(inlineSpace)
        } else {
            inlineSpace.applyInsets(0, currentBottomInset)
            inlineSpace.setDarkGlassOverride(fsCommentsOpen)
            panelNav.push(inlineSpace, uniqueKey = "space:$mid")
        }
    }

    private enum class OverlayDragMode { NONE, HORIZONTAL_BACK, VERTICAL_PULL_DOWN }

    private inner class InlineFullscreenOverlayContainer(context: Context) : FrameLayout(context) {
        private val slop = ViewConfiguration.get(context).scaledTouchSlop
        private var downLocalX = 0f
        private var downLocalY = 0f
        private var downRawX = 0f
        private var downRawY = 0f
        private var dragStartRawX = 0f
        private var dragStartRawY = 0f
        private var dragMode = OverlayDragMode.NONE
        private var lockedOut = false
        private var vt: VelocityTracker? = null

        private fun addRawMovement(tracker: VelocityTracker?, ev: MotionEvent) {
            if (tracker == null) return
            val copy = MotionEvent.obtain(ev)
            copy.setLocation(ev.rawX, ev.rawY)
            tracker.addMovement(copy)
            copy.recycle()
        }

        override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
            val activeView = expandedInlineView
            if (activeView == null || hasActiveImageViewer() || sheetOverlay.visibility == VISIBLE || visibility != VISIBLE) {
                return false
            }
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downLocalX = ev.x
                    downLocalY = ev.y
                    downRawX = ev.rawX
                    downRawY = ev.rawY
                    dragStartRawX = ev.rawX
                    dragStartRawY = ev.rawY
                    dragMode = OverlayDragMode.NONE
                    lockedOut = false
                    vt?.recycle()
                    vt = VelocityTracker.obtain()?.also { addRawMovement(it, ev) }
                }
                MotionEvent.ACTION_MOVE -> {
                    if (lockedOut) return false
                    addRawMovement(vt, ev)
                    val dx = ev.rawX - downRawX
                    val dy = ev.rawY - downRawY
                    val edgeZone = downLocalX <= BvTheme.dpF(36f)
                    val allowedH = (activeView as? PopInterceptable)?.canInteractivePopAt(downLocalX, downLocalY) ?: true
                    if (allowedH && dx > slop && (edgeZone || dx > abs(dy) * 1.6f)) {
                        cancelInlineExpandMotion()
                        dragStartRawX = ev.rawX
                        dragStartRawY = ev.rawY
                        dragMode = OverlayDragMode.HORIZONTAL_BACK
                        parent?.requestDisallowInterceptTouchEvent(true)
                        return true
                    }
                    if (!edgeZone && abs(dy) > slop && abs(dy) > abs(dx) * 1.15f) {
                        val canPullDown = inlineSheetIsPortraitDetached &&
                            dy > 0f &&
                            downLocalY > BvTheme.dpF(26f) &&
                            isPortraitInlineSheetAtTop(activeView)
                        if (canPullDown) {
                            cancelInlineExpandMotion()
                            dragStartRawX = ev.rawX
                            dragStartRawY = ev.rawY
                            dragMode = OverlayDragMode.VERTICAL_PULL_DOWN
                            parent?.requestDisallowInterceptTouchEvent(true)
                            return true
                        }
                        lockedOut = true
                        return false
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    vt?.recycle()
                    vt = null
                    dragMode = OverlayDragMode.NONE
                    lockedOut = false
                }
            }
            return false
        }

        override fun onTouchEvent(event: MotionEvent): Boolean {
            if (dragMode == OverlayDragMode.NONE) return super.onTouchEvent(event)
            addRawMovement(vt, event)
            val w = width.coerceAtLeast(1).toFloat()
            val h = height.coerceAtLeast(1).toFloat()
            val activeDrag = dragMode
            when (event.actionMasked) {
                MotionEvent.ACTION_MOVE -> {
                    if (activeDrag == OverlayDragMode.HORIZONTAL_BACK) {
                        val tx = (event.rawX - dragStartRawX).coerceAtLeast(0f)
                        val progress = (tx / w).coerceIn(0f, 1f)
                        translationX = tx
                        alpha = (1f - 0.12f * progress).coerceIn(0.85f, 1f)
                    } else {
                        val ty = (event.rawY - dragStartRawY).coerceAtLeast(0f)
                        if (inlineSheetIsPortraitDetached && !inlineSheetHalfScreen) {
                            val maxDrop = computePortraitPlayerBottomPx().toFloat() + BvTheme.dpF(64f)
                            translationY = ty.coerceAtMost(maxDrop)
                        } else {
                            translationY = ty
                            alpha = (1f - (ty / h) * 0.25f).coerceIn(0.6f, 1f)
                        }
                    }
                    return true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    val tracker = vt
                    tracker?.computeCurrentVelocity(1000)
                    val vx = tracker?.xVelocity ?: 0f
                    val vy = tracker?.yVelocity ?: 0f
                    tracker?.recycle()
                    vt = null
                    dragMode = OverlayDragMode.NONE
                    lockedOut = false

                    if (activeDrag == OverlayDragMode.HORIZONTAL_BACK) {
                        val tx = (event.rawX - dragStartRawX).coerceAtLeast(0f)
                        val commit = event.actionMasked == MotionEvent.ACTION_UP &&
                            (tx >= BvTheme.dpF(90f) || vx >= BvTheme.dpF(320f)) &&
                            vx >= -BvTheme.dpF(120f)
                        if (commit) {
                            val view = expandedInlineView
                            if (view == null) {
                                translationX = 0f
                                alpha = 1f
                                return true
                            }
                            val isDetached = inlineSheetIsPortraitDetached
                            expandedInlineView = null
                            inlineSheetIsPortraitDetached = false
                            inlineSheetHalfScreen = false
                            val token = ++inlineExpandAnimToken
                            cancelInlineExpandMotion()
                            val dur = if (BvTheme.reduceMotion) 10L else BvTheme.Motion.RELEASE_MS
                            animate()
                                .translationX(w)
                                .alpha(0f)
                                .setDuration(dur)
                                .setInterpolator(DecelerateInterpolator())
                                .withEndAction {
                                    if (token == inlineExpandAnimToken) {
                                        if (isDetached) finalizeDismissPortraitInlineSheet(view)
                                        else finalizeCollapseExpandedInlineView(view)
                                    }
                                }
                                .start()
                        } else {
                            val dur = if (BvTheme.reduceMotion) 10L else BvTheme.Motion.FADE_MS
                            animate()
                                .translationX(0f)
                                .alpha(1f)
                                .setDuration(dur)
                                .setInterpolator(DecelerateInterpolator())
                                .start()
                        }
                    } else {
                        val ty = (event.rawY - dragStartRawY).coerceAtLeast(0f)
                        val commit = event.actionMasked == MotionEvent.ACTION_UP &&
                            (ty >= BvTheme.dpF(64f) || vy >= BvTheme.dpF(340f)) &&
                            vy >= -BvTheme.dpF(120f)
                        val view = expandedInlineView
                        if (commit && view != null && inlineSheetIsPortraitDetached) {
                            if (!inlineSheetHalfScreen) {
                                collapsePortraitInlineSheetToHalfScreen(view)
                            } else {
                                dismissPortraitInlineSheet()
                            }
                        } else {
                            val dur = if (BvTheme.reduceMotion) 10L else BvTheme.Motion.FADE_MS
                            animate()
                                .translationY(0f)
                                .alpha(1f)
                                .setDuration(dur)
                                .setInterpolator(DecelerateInterpolator())
                                .start()
                        }
                    }
                    return true
                }
            }
            return true
        }
    }

    private fun computePortraitPlayerBottomPx(): Int {
        val topPad = effectiveTopInset()
        val wPx = width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels
        val hPx = height.takeIf { it > 0 } ?: resources.displayMetrics.heightPixels
        val slotH = if (playerSlot.height > 0) playerSlot.height else computePortraitBasePlayerH(wPx, hPx)
        return (topPad + slotH).coerceAtLeast(topPad)
    }

    private fun applyOverlayTopMargin(topPx: Int) {
        val lp = expandedInlineOverlay.layoutParams as? LayoutParams ?: return
        val next = topPx.coerceAtLeast(0)
        if (lp.topMargin != next) {
            lp.topMargin = next
            expandedInlineOverlay.layoutParams = lp
        }
    }

    private fun syncPortraitInlineSheetTopMargin() {
        if (inlineSheetIsPortraitDetached &&
            inlineSheetHalfScreen &&
            expandedInlineOverlay.visibility == VISIBLE &&
            inlineExpandAnimator == null
        ) {
            applyOverlayTopMargin(computePortraitPlayerBottomPx())
        }
    }

    private fun isPortraitInlineSheetAtTop(view: View): Boolean = when (view) {
        is SearchPage -> view.isScrolledToTop()
        is UserSpacePage -> view.isScrolledToTop()
        is DynamicDetailPanel -> view.isScrolledToTop()
        else -> false
    }

    private fun configurePortraitInlineView(view: View, fullscreen: Boolean) {
        val topPad = if (fullscreen) currentTopInset else 0
        val darkGlass = if (fullscreen) false else fsCommentsOpen
        when (view) {
            is SearchPage -> {
                view.setInlineSheetState(
                    expanded = fullscreen,
                    topInset = topPad,
                    bottomInset = currentBottomInset,
                    darkGlass = darkGlass,
                )
            }
            is UserSpacePage -> {
                view.setInlineExpandedState(fullscreen)
                view.setDarkGlassOverride(darkGlass)
                view.applyInsets(topPad, currentBottomInset)
            }
            is DynamicDetailPanel -> {
                view.setInlineExpandedState(fullscreen)
                view.setDarkGlassOverride(darkGlass)
                view.applyInsets(topPad)
            }
        }
    }

    private fun presentPortraitInlineSheet(view: View) {
        if (expandedInlineView != null) {
            if (inlineSheetIsPortraitDetached) dismissPortraitInlineSheet(immediate = true)
            else collapseExpandedInlineView(immediate = true)
        }
        val token = ++inlineExpandAnimToken
        cancelInlineExpandMotion()
        val targetTop = computePortraitPlayerBottomPx()
        inlineSheetIsPortraitDetached = true
        inlineSheetHalfScreen = true
        expandedInlineView = view
        configurePortraitInlineView(view, fullscreen = false)
        view.translationY = 0f

        expandedInlineOverlay.removeAllViews()
        expandedInlineOverlay.addView(view, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        applyOverlayTopMargin(targetTop)
        expandedInlineOverlay.elevation = BvTheme.dpF(6f)
        expandedInlineOverlay.visibility = VISIBLE
        expandedInlineOverlay.bringToFront()
        sheetOverlay.bringToFront()
        expandedInlineOverlay.translationX = 0f
        expandedInlineOverlay.scaleX = 1f
        expandedInlineOverlay.scaleY = 1f

        val slideDist = (height - targetTop).coerceAtLeast(BvTheme.dp(240)).toFloat() * 0.25f
        if (!BvTheme.reduceMotion && isAttachedToWindow) {
            expandedInlineOverlay.alpha = 0f
            expandedInlineOverlay.translationY = slideDist
            val listener = object : ViewTreeObserver.OnPreDrawListener {
                override fun onPreDraw(): Boolean {
                    if (expandedInlineOverlay.viewTreeObserver.isAlive) {
                        expandedInlineOverlay.viewTreeObserver.removeOnPreDrawListener(this)
                    }
                    if (inlinePendingPreDraw === this) inlinePendingPreDraw = null
                    if (token != inlineExpandAnimToken || expandedInlineView !== view) return true
                    inlineExpandAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
                        duration = 240L
                        interpolator = PathInterpolator(0.22f, 1f, 0.36f, 1f)
                        addUpdateListener { anim ->
                            if (token != inlineExpandAnimToken) return@addUpdateListener
                            val t = anim.animatedValue as Float
                            expandedInlineOverlay.translationY = slideDist * (1f - t)
                            expandedInlineOverlay.alpha = t
                        }
                        addListener(object : AnimatorListenerAdapter() {
                            override fun onAnimationEnd(animation: Animator) {
                                if (token == inlineExpandAnimToken) {
                                    inlineExpandAnimator = null
                                    expandedInlineOverlay.alpha = 1f
                                    expandedInlineOverlay.translationY = 0f
                                }
                            }
                        })
                        start()
                    }
                    return true
                }
            }
            inlinePendingPreDraw = listener
            expandedInlineOverlay.viewTreeObserver.addOnPreDrawListener(listener)
            expandedInlineOverlay.invalidate()
        } else {
            expandedInlineOverlay.alpha = 1f
            expandedInlineOverlay.translationY = 0f
        }
    }

    private fun expandPortraitInlineSheetToFullscreen(view: View) {
        if (!inlineSheetIsPortraitDetached || expandedInlineView !== view) return
        if (controller.isPlaying()) {
            playerView.pausePlayback()
        }
        val token = ++inlineExpandAnimToken
        cancelInlineExpandMotion()
        val curTop = (expandedInlineOverlay.layoutParams as? LayoutParams)?.topMargin ?: computePortraitPlayerBottomPx()
        val startTransY = curTop.toFloat() + expandedInlineOverlay.translationY
        inlineSheetHalfScreen = false
        view.translationY = 0f
        configurePortraitInlineView(view, fullscreen = true)
        applyOverlayTopMargin(0)
        expandedInlineOverlay.alpha = 1f
        if (!BvTheme.reduceMotion && isAttachedToWindow && startTransY > 1f) {
            expandedInlineOverlay.translationY = startTransY
            val listener = object : ViewTreeObserver.OnPreDrawListener {
                override fun onPreDraw(): Boolean {
                    if (expandedInlineOverlay.viewTreeObserver.isAlive) {
                        expandedInlineOverlay.viewTreeObserver.removeOnPreDrawListener(this)
                    }
                    if (inlinePendingPreDraw === this) inlinePendingPreDraw = null
                    if (token != inlineExpandAnimToken || expandedInlineView !== view) return true
                    inlineExpandAnimator = ValueAnimator.ofFloat(startTransY, 0f).apply {
                        duration = 260L
                        interpolator = PathInterpolator(0.22f, 1f, 0.36f, 1f)
                        addUpdateListener { anim ->
                            if (token != inlineExpandAnimToken) return@addUpdateListener
                            expandedInlineOverlay.translationY = anim.animatedValue as Float
                        }
                        addListener(object : AnimatorListenerAdapter() {
                            override fun onAnimationEnd(animation: Animator) {
                                if (token == inlineExpandAnimToken) {
                                    inlineExpandAnimator = null
                                    expandedInlineOverlay.translationY = 0f
                                }
                            }
                        })
                        start()
                    }
                    return true
                }
            }
            inlinePendingPreDraw = listener
            expandedInlineOverlay.viewTreeObserver.addOnPreDrawListener(listener)
            expandedInlineOverlay.invalidate()
        } else {
            expandedInlineOverlay.translationY = 0f
        }
    }

    private fun collapsePortraitInlineSheetToHalfScreen(view: View) {
        if (!inlineSheetIsPortraitDetached || expandedInlineView !== view) return
        val token = ++inlineExpandAnimToken
        cancelInlineExpandMotion()
        val targetTop = computePortraitPlayerBottomPx()
        inlineSheetHalfScreen = true
        view.translationY = 0f
        if (BvTheme.reduceMotion || !isAttachedToWindow || targetTop <= 0) {
            applyOverlayTopMargin(targetTop)
            expandedInlineOverlay.translationY = 0f
            expandedInlineOverlay.alpha = 1f
            configurePortraitInlineView(view, fullscreen = false)
            return
        }
        val startTransY = expandedInlineOverlay.translationY
        val preConfigured = startTransY >= currentTopInset
        if (preConfigured) {
            configurePortraitInlineView(view, fullscreen = false)
        }
        inlineExpandAnimator = ValueAnimator.ofFloat(startTransY, targetTop.toFloat()).apply {
            duration = 220L
            interpolator = DecelerateInterpolator()
            addUpdateListener { anim ->
                if (token != inlineExpandAnimToken) return@addUpdateListener
                expandedInlineOverlay.translationY = anim.animatedValue as Float
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    if (token == inlineExpandAnimToken) {
                        inlineExpandAnimator = null
                        applyOverlayTopMargin(targetTop)
                        expandedInlineOverlay.translationY = 0f
                        expandedInlineOverlay.alpha = 1f
                        if (!preConfigured) {
                            configurePortraitInlineView(view, fullscreen = false)
                        }
                    }
                }
            })
            start()
        }
    }

    private fun finalizeDismissPortraitInlineSheet(view: View) {
        cancelInlineExpandMotion()
        expandedInlineOverlay.removeAllViews()
        expandedInlineOverlay.visibility = GONE
        applyOverlayTopMargin(0)
        expandedInlineOverlay.elevation = 0f
        expandedInlineOverlay.alpha = 1f
        expandedInlineOverlay.translationX = 0f
        expandedInlineOverlay.translationY = 0f
        expandedInlineOverlay.scaleX = 1f
        expandedInlineOverlay.scaleY = 1f
        view.translationY = 0f
        inlineSheetIsPortraitDetached = false
        inlineSheetHalfScreen = false
        configurePortraitInlineView(view, fullscreen = false)
    }

    private fun dismissPortraitInlineSheet(immediate: Boolean = false) {
        val view = expandedInlineView ?: return
        expandedInlineView = null
        val token = ++inlineExpandAnimToken
        cancelInlineExpandMotion()
        if (immediate || BvTheme.reduceMotion || !isAttachedToWindow) {
            finalizeDismissPortraitInlineSheet(view)
            return
        }
        val startY = expandedInlineOverlay.translationY
        val curTop = (expandedInlineOverlay.layoutParams as? LayoutParams)?.topMargin ?: 0
        val dropDist = (height - curTop).coerceAtLeast(BvTheme.dp(240)).toFloat()
        val targetY = maxOf(startY + BvTheme.dpF(120f), dropDist)
        val startAlpha = expandedInlineOverlay.alpha
        inlineExpandAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 200L
            interpolator = DecelerateInterpolator()
            addUpdateListener { anim ->
                if (token != inlineExpandAnimToken) return@addUpdateListener
                val t = anim.animatedValue as Float
                expandedInlineOverlay.translationY = startY + (targetY - startY) * t
                expandedInlineOverlay.alpha = startAlpha * (1f - t)
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    if (token == inlineExpandAnimToken) {
                        inlineExpandAnimator = null
                        finalizeDismissPortraitInlineSheet(view)
                    }
                }
            })
            start()
        }
    }

    private fun cancelInlineExpandMotion() {
        inlinePendingPreDraw?.let { listener ->
            if (expandedInlineOverlay.viewTreeObserver.isAlive) {
                expandedInlineOverlay.viewTreeObserver.removeOnPreDrawListener(listener)
            }
        }
        inlinePendingPreDraw = null
        inlineExpandAnimator?.removeAllListeners()
        inlineExpandAnimator?.cancel()
        inlineExpandAnimator = null
        expandedInlineOverlay.animate().setListener(null).setUpdateListener(null).cancel()
    }

    private fun computeInlineOriginTopPx(): Float {
        val minY = BvTheme.dpF(72f)
        val fallback = (height * 0.38f).coerceAtLeast(minY)
        if (height <= 0 || panelNav.width <= 0 || panelNav.height <= 0) return fallback
        val rect = Rect()
        return try {
            panelNav.getDrawingRect(rect)
            offsetDescendantRectToMyCoords(panelNav, rect)
            val maxY = (height * 0.72f).coerceAtLeast(BvTheme.dpF(120f))
            rect.top.toFloat().coerceIn(minY, maxY)
        } catch (_: Throwable) {
            fallback
        }
    }

    private fun expandInlineViewFullscreen(view: View) {
        if (expandedInlineView === view) return
        if (expandedInlineView != null) {
            collapseExpandedInlineView(immediate = true)
        }
        val originTop = computeInlineOriginTopPx()
        val token = ++inlineExpandAnimToken
        cancelInlineExpandMotion()
        expandedInlineView = view
        view.translationY = 0f
        panelNav.detachForExternalFullscreen(view)
        when (view) {
            is UserSpacePage -> {
                view.setInlineExpandedState(true)
                view.setDarkGlassOverride(false)
                view.applyInsets(currentTopInset, currentBottomInset)
            }
            is SearchPage -> {
                view.setInlineExpandedState(true)
                view.setDarkGlassOverride(false)
                view.applyInsets(currentTopInset, currentBottomInset)
            }
            is DynamicDetailPanel -> {
                view.setInlineExpandedState(true)
                view.setDarkGlassOverride(false)
                view.applyInsets(currentTopInset)
            }
            is VideoDetailPage -> {
                view.setDarkGlassOverride(false)
                view.syncPlayerBounds()
            }
        }
        expandedInlineOverlay.removeAllViews()
        expandedInlineOverlay.addView(view, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        expandedInlineOverlay.visibility = VISIBLE
        expandedInlineOverlay.bringToFront()
        sheetOverlay.bringToFront()
        expandedInlineOverlay.translationX = 0f
        expandedInlineOverlay.scaleX = 1f
        expandedInlineOverlay.scaleY = 1f
        if (!BvTheme.reduceMotion && isAttachedToWindow) {
            expandedInlineOverlay.alpha = 0.85f
            expandedInlineOverlay.translationY = originTop
            val listener = object : ViewTreeObserver.OnPreDrawListener {
                override fun onPreDraw(): Boolean {
                    if (expandedInlineOverlay.viewTreeObserver.isAlive) {
                        expandedInlineOverlay.viewTreeObserver.removeOnPreDrawListener(this)
                    }
                    if (inlinePendingPreDraw === this) {
                        inlinePendingPreDraw = null
                    }
                    if (token != inlineExpandAnimToken || expandedInlineView !== view) return true
                    inlineExpandAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
                        duration = 280L
                        interpolator = PathInterpolator(0.22f, 1f, 0.36f, 1f)
                        addUpdateListener { anim ->
                            if (token != inlineExpandAnimToken) return@addUpdateListener
                            val t = anim.animatedValue as Float
                            expandedInlineOverlay.translationY = originTop * (1f - t)
                            expandedInlineOverlay.alpha = 0.85f + 0.15f * t
                        }
                        addListener(object : AnimatorListenerAdapter() {
                            override fun onAnimationEnd(animation: Animator) {
                                if (token == inlineExpandAnimToken) {
                                    inlineExpandAnimator = null
                                    expandedInlineOverlay.alpha = 1f
                                    expandedInlineOverlay.translationY = 0f
                                }
                            }
                        })
                        start()
                    }
                    return true
                }
            }
            inlinePendingPreDraw = listener
            expandedInlineOverlay.viewTreeObserver.addOnPreDrawListener(listener)
            expandedInlineOverlay.invalidate()
        } else {
            expandedInlineOverlay.alpha = 1f
            expandedInlineOverlay.translationY = 0f
        }
        if (view is VideoDetailPage) {
            view.post { view.syncPlayerBounds() }
        }
    }

    private fun finalizeCollapseExpandedInlineView(view: View) {
        cancelInlineExpandMotion()
        expandedInlineOverlay.removeAllViews()
        expandedInlineOverlay.visibility = GONE
        expandedInlineOverlay.alpha = 1f
        expandedInlineOverlay.translationX = 0f
        expandedInlineOverlay.translationY = 0f
        expandedInlineOverlay.scaleX = 1f
        expandedInlineOverlay.scaleY = 1f
        view.translationY = 0f
        when (view) {
            is UserSpacePage -> {
                view.setInlineExpandedState(false)
                view.setDarkGlassOverride(fsCommentsOpen)
                view.applyInsets(0, currentBottomInset)
            }
            is SearchPage -> {
                view.setInlineExpandedState(false)
                view.setDarkGlassOverride(fsCommentsOpen)
                view.applyInsets(0, currentBottomInset)
            }
            is DynamicDetailPanel -> {
                view.setInlineExpandedState(false)
                view.setDarkGlassOverride(fsCommentsOpen)
                view.applyInsets(0)
            }
            is VideoDetailPage -> {
                if (view.isFullscreen) {
                    view.setFullscreen(false)
                }
                view.setDarkGlassOverride(fsCommentsOpen)
            }
        }
        panelNav.reattachFromExternalFullscreen(view)
        if (view is VideoDetailPage) {
            view.post { view.syncPlayerBounds() }
        }
    }

    private fun collapseExpandedInlineView(immediate: Boolean = false) {
        val view = expandedInlineView ?: return
        expandedInlineView = null
        val token = ++inlineExpandAnimToken
        cancelInlineExpandMotion()
        if (immediate || BvTheme.reduceMotion || !isAttachedToWindow) {
            finalizeCollapseExpandedInlineView(view)
            return
        }
        val startY = expandedInlineOverlay.translationY
        val targetY = computeInlineOriginTopPx()
        val startAlpha = expandedInlineOverlay.alpha
        inlineExpandAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 220L
            interpolator = DecelerateInterpolator()
            addUpdateListener { anim ->
                if (token != inlineExpandAnimToken) return@addUpdateListener
                val t = anim.animatedValue as Float
                expandedInlineOverlay.translationY = startY + (targetY - startY) * t
                expandedInlineOverlay.alpha = startAlpha + (0.12f - startAlpha) * t
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    if (token == inlineExpandAnimToken) {
                        inlineExpandAnimator = null
                        finalizeCollapseExpandedInlineView(view)
                    }
                }
            })
            start()
        }
    }

    private fun seekFromCommentTimestamp(seconds: Long) {
        val sec = seconds.coerceAtLeast(0L)
        controller.seekTo(sec * 1000L)
        if (!isLandscapeSplit && !isFullscreen && portraitCollapsePx > 0) {
            animatePortraitCollapseTo(0)
        }
        controller.play()
        val label = if (sec >= 3600L) {
            String.format(java.util.Locale.US, "%d:%02d:%02d", sec / 3600L, (sec % 3600L) / 60L, sec % 60L)
        } else {
            String.format(java.util.Locale.US, "%02d:%02d", sec / 60L, sec % 60L)
        }
        BvComponents.showToast(this, "已跳转至 $label", centered = true)
    }

    private fun openLinkTarget(rawTarget: String) {
        BvLinkRouter.openRawTarget(
            context = context,
            toastHost = this,
            rawTarget = rawTarget,
            scope = scope,
            handler = object : BvLinkRouter.TargetHandler {
                override fun openVideo(card: VideoCardItem) {
                    if (inlineMode) onOpenVideo(card) else switchToVideo(card)
                }
                override fun openUserSpace(mid: Long, name: String) = openInlineOrExternalUserSpace(mid, name, "")
                override fun openSearch(keyword: String) = openInlineOrExternalSearch(keyword)
                override fun openDynamic(item: DynamicItem) {
                    if (isLandscapeSplit || fsCommentsOpen) pushInlineDynamicDetail(item) else onOpenDynamicDetail(item)
                }
                override fun openAudio(sid: Long) = onOpenAudio(sid)
            },
        )
    }

    private fun openAuthorSpace(preferInline: Boolean = false) {
        val mid = detail?.authorMid ?: initialCard.authorMid
        if (mid > 0L) {
            val name = detail?.authorName?.ifBlank { initialCard.authorName } ?: initialCard.authorName
            val avatar = detail?.authorFace ?: ""
            if (inlineMode) {
                if (isFullscreen) setFullscreen(false)
                playerView.pausePlayback()
                onOpenUserSpace(mid, name, avatar)
            } else if (preferInline && isLandscapeSplit) {
                openInlineOrExternalUserSpace(mid, name, avatar)
            } else {
                playerView.pausePlayback()
                onOpenUserSpace(mid, name, avatar)
            }
        }
    }

    private fun loadSocialState(d: VideoDetail) {
        val resetJson = BiliCore.socialResetCounts(
            d.bvid, d.aid, d.authorMid,
            d.likeCount, d.coinCount, d.favoriteCount, d.shareCount,
        )
        updateSocialUi(BiliModels.parseSocialSnapshot(resetJson))

        scope.launch {
            val targetBvid = d.bvid
            val fansDeferred = if (d.authorMid > 0L) {
                BiliCore.apiRelationStatUrl(d.authorMid)?.let { url ->
                    async(Dispatchers.IO) { BvHttpClient.rawGet(url, accountSlot = -2).getOrNull() }
                }
            } else {
                null
            }
            val loggedIn = AccountSession.isMainLoggedIn()
            val arcDeferred = if (loggedIn) {
                BiliCore.apiArchiveRelationUrl(targetBvid)?.let { url ->
                    async(Dispatchers.IO) { BvHttpClient.rawGet(url).getOrNull() }
                }
            } else {
                null
            }
            val coinDeferred = if (loggedIn) {
                BiliCore.apiArchiveCoinsUrl(targetBvid)?.let { url ->
                    async(Dispatchers.IO) { BvHttpClient.rawGet(url).getOrNull() }
                }
            } else {
                null
            }
            val relDeferred = if (loggedIn && d.authorMid > 0L) {
                BiliCore.apiRelationUrl(d.authorMid)?.let { url ->
                    async(Dispatchers.IO) { BvHttpClient.rawGet(url).getOrNull() }
                }
            } else {
                null
            }
            val favDeferred = if (loggedIn) {
                BiliCore.apiFavStateUrl(d.aid)?.let { url ->
                    async(Dispatchers.IO) { BvHttpClient.rawGet(url).getOrNull() }
                }
            } else {
                null
            }

            val fansBody = fansDeferred?.await()
            val arcBody = arcDeferred?.await()
            val coinBody = coinDeferred?.await()
            val relBody = relDeferred?.await()
            val favBody = favDeferred?.await()
            if (hostDestroyed || detail?.bvid != targetBvid) return@launch

            var latestJson: String? = null
            if (fansBody != null) latestJson = BiliCore.socialIngestFollowersFor(targetBvid, fansBody) ?: latestJson
            if (arcBody != null) latestJson = BiliCore.socialIngestArchiveFor(targetBvid, arcBody) ?: latestJson
            if (coinBody != null) latestJson = BiliCore.socialIngestCoinsFor(targetBvid, coinBody) ?: latestJson
            if (relBody != null) latestJson = BiliCore.socialIngestRelationFor(targetBvid, relBody) ?: latestJson
            if (favBody != null) latestJson = BiliCore.socialIngestFavouredFor(targetBvid, favBody) ?: latestJson

            updateSocialUi(
                snap = latestJson?.let { BiliModels.parseSocialSnapshot(it) },
                relationLoaded = d.authorMid > 0L,
            )
        }
    }

    private fun updateSocialUi(snap: SocialSnapshot?, relationLoaded: Boolean = false) {
        if (snap != null) socialSnapshot = snap
        actionBar.bind(socialSnapshot)
        val fans = socialSnapshot?.followers ?: 0L
        if (fans > 0L) {
            val needFade = authorFansView.visibility != VISIBLE || authorFansView.alpha < 0.99f
            authorFansView.text = "${BvComponents.formatCount(fans)}粉丝"
            authorFansView.visibility = VISIBLE
            if (needFade) {
                if (BvTheme.reduceMotion || !isAttachedToWindow) {
                    authorFansView.alpha = 1f
                } else {
                    authorFansView.animate().cancel()
                    authorFansView.animate().alpha(1f).setDuration(160L).setInterpolator(DecelerateInterpolator()).start()
                }
            }
        } else if (relationLoaded) {
            authorFansView.visibility = GONE
        }
        val darkGlass = darkGlassOverride && inlineMode && !isFullscreen
        val followed = socialSnapshot?.followed == true
        followIcon.visibility = if (followed) GONE else VISIBLE
        followLabel.text = if (followed) "已关注" else "关注"
        BvComponents.tintIcon(followIcon, ColorRole.OnAccent, darkOverride = darkGlass)
        BvTheme.applyText(followLabel, TextRole.Button, if (followed) ColorRole.TextSecondary else ColorRole.OnAccent, darkOverride = darkGlass)
        followBtn.background = BvComponents.roundedBg(
            if (followed) ColorRole.ControlFill else ColorRole.Accent,
            15f,
            darkOverride = darkGlass,
        )
        watchLaterIcon.setImageResource(if (inWatchLater) R.drawable.ic_check_16 else R.drawable.ic_clock_16)
        watchLaterText.text = if (inWatchLater) "已加入" else "稍后再看"
        BvComponents.tintIcon(watchLaterIcon, if (inWatchLater) ColorRole.AccentText else ColorRole.TextSecondary, darkOverride = darkGlass)
        BvTheme.applyText(watchLaterText, TextRole.Meta, if (inWatchLater) ColorRole.AccentText else ColorRole.TextSecondary, darkOverride = darkGlass)
        watchLaterBtn.background = BvComponents.roundedBg(
            if (inWatchLater) ColorRole.AccentSoft else ColorRole.ControlFill,
            15f,
            if (inWatchLater) null else ColorRole.CardBorder,
            darkOverride = darkGlass,
        )
    }

    private fun handleDislikeTap() {
    }

    private fun handleWatchLaterTap() = requireLoginOrRun { d ->
        val desired = !inWatchLater
        val form = BiliCore.apiLaterBody(d.aid, if (desired) 1 else 0) ?: return@requireLoginOrRun
        val endpoint = if (desired) BvEndpoints.LATER_ADD else BvEndpoints.LATER_DEL
        scope.launch {
            val resp = BvHttpClient.rawPostResponse(endpoint, form).getOrNull()
            val res = resp?.let { BiliModels.parseActionResult(BiliCore.parseActionResult(it.body)) }
            if (res?.ok == true) {
                inWatchLater = desired
                updateSocialUi(socialSnapshot)
                BvContentPreloader.refreshLaterSilently(context)
                BvComponents.showToast(this@VideoDetailPage, if (inWatchLater) "已添加到稍后再看" else "已从稍后再看移除")
            } else {
                BvComponents.showToast(this@VideoDetailPage, res?.message?.ifBlank { "操作失败" } ?: "网络异常", isError = true)
            }
        }
    }

    private fun requireLoginOrRun(block: (VideoDetail) -> Unit) {
        val d = detail ?: return
        if (!AccountSession.isMainLoggedIn()) {
            QrLoginDialog(context, AccountSession.snapshot().mainSlot).show()
            return
        }
        block(d)
    }

    private fun handleFollowTap() = requireLoginOrRun { d ->
        val cur = socialSnapshot ?: return@requireLoginOrRun
        if (cur.followPending || d.authorMid <= 0L) return@requireLoginOrRun
        val desired = !cur.followed
        val form = BiliCore.apiFollowBody(d.authorMid, if (desired) 1 else 2) ?: return@requireLoginOrRun
        updateSocialUi(BiliModels.parseSocialSnapshot(BiliCore.socialBeginFollowFor(d.bvid, if (desired) 1 else 0)))
        scope.launch {
            val resp = BvHttpClient.rawPostResponse(BvEndpoints.FOLLOW, form).getOrNull()
            val res = resp?.let { BiliModels.parseActionResult(BiliCore.parseActionResult(it.body)) }
            val ok = res?.ok == true
            updateSocialUi(BiliModels.parseSocialSnapshot(BiliCore.socialFinishFollowFor(d.bvid, if (ok) 1 else 0)))
            if (!ok) BvComponents.showToast(this@VideoDetailPage, res?.message?.ifBlank { "关注失败" } ?: "网络异常", isError = true)
        }
    }

    private fun handleLikeTap() = requireLoginOrRun { d ->
        val cur = socialSnapshot ?: return@requireLoginOrRun
        if (cur.likePending) return@requireLoginOrRun
        val desired = !cur.liked
        val form = BiliCore.apiLikeBody(d.bvid, if (desired) 1 else 0) ?: return@requireLoginOrRun
        updateSocialUi(BiliModels.parseSocialSnapshot(BiliCore.socialBeginLikeFor(d.bvid, if (desired) 1 else 0)))
        scope.launch {
            val resp = BvHttpClient.rawPostResponse(BvEndpoints.LIKE, form).getOrNull()
            val res = resp?.let { BiliModels.parseActionResult(BiliCore.parseActionResult(it.body)) }
            val ok = res?.ok == true
            updateSocialUi(BiliModels.parseSocialSnapshot(BiliCore.socialFinishLikeFor(d.bvid, if (ok) 1 else 0)))
            if (!ok) BvComponents.showToast(this@VideoDetailPage, res?.message?.ifBlank { "点赞失败" } ?: "网络异常", isError = true)
        }
    }

    private fun handleTripleTap() = requireLoginOrRun { d ->
        val form = BiliCore.apiTripleBody(d.bvid) ?: return@requireLoginOrRun
        updateSocialUi(BiliModels.parseSocialSnapshot(BiliCore.socialBeginTripleFor(d.bvid)))
        scope.launch {
            val resp = BvHttpClient.rawPostResponse(BvEndpoints.TRIPLE, form).getOrNull()
            if (resp == null) {
                updateSocialUi(BiliModels.parseSocialSnapshot(BiliCore.socialCancelTripleFor(d.bvid)))
                BvComponents.showToast(this@VideoDetailPage, "网络异常，三连失败", isError = true)
                return@launch
            }
            val parsed = BiliCore.socialFinishTripleFor(d.bvid, resp.body)
            if (parsed == null) {
                updateSocialUi(BiliModels.parseSocialSnapshot(BiliCore.socialCancelTripleFor(d.bvid)))
                BvComponents.showToast(this@VideoDetailPage, BiliCore.lastError().ifBlank { "一键三连失败" }, isError = true)
            } else {
                updateSocialUi(BiliModels.parseSocialSnapshot(parsed))
                BvComponents.showToast(this@VideoDetailPage, "一键三连成功！")
            }
        }
    }

    private fun dismissActionSheets() {
        if (commentsSheetSlot.childCount > 0 || commentsSheetSlot.visibility == VISIBLE) {
            commentsSheetSlot.removeAllViews()
            commentsSheetSlot.visibility = GONE
        }
        if (sheetOverlay.childCount > 0 || sheetOverlay.visibility == VISIBLE) {
            sheetOverlay.removeAllViews()
            sheetOverlay.visibility = GONE
        }
    }

    private fun mountActionSheet(sheet: View) {
        dismissActionSheets()
        if (isLandscapeSplit && !isFullscreen) {
            commentsSheetSlot.addView(sheet, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            commentsSheetSlot.visibility = VISIBLE
        } else {
            sheetOverlay.addView(sheet, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            sheetOverlay.visibility = VISIBLE
        }
    }

    private fun handleCoinTap() = requireLoginOrRun { d ->
        val cur = socialSnapshot ?: return@requireLoginOrRun
        val sheet = Coin22Sheet(
            context = context,
            alreadyGiven = cur.coinGiven,
            limit = cur.coinLimit,
            embeddedInColumn = isLandscapeSplit && !isFullscreen,
            onConfirm = { count, alsoLike ->
                val form = BiliCore.apiCoinBody(d.bvid, count) ?: return@Coin22Sheet
                updateSocialUi(BiliModels.parseSocialSnapshot(BiliCore.socialBeginCoinFor(d.bvid, count)))
                scope.launch {
                    val resp = BvHttpClient.rawPostResponse(BvEndpoints.COIN, form).getOrNull()
                    val res = resp?.let { BiliModels.parseActionResult(BiliCore.parseActionResult(it.body)) }
                    val ok = res?.ok == true
                    updateSocialUi(BiliModels.parseSocialSnapshot(BiliCore.socialFinishCoinFor(d.bvid, if (ok) 1 else 0, count)))
                    if (!ok) {
                        BvComponents.showToast(this@VideoDetailPage, res?.message?.ifBlank { "投币失败" } ?: "网络异常", isError = true)
                    } else if (alsoLike && socialSnapshot?.liked == false) {
                        handleLikeTap()
                    }
                }
            },
            onDismiss = { dismissActionSheets() },
        )
        mountActionSheet(sheet)
    }

    private fun handleFavoriteTap() = requireLoginOrRun { d ->
        val sheet = FavFolderSheet(
            context = context,
            aid = d.aid,
            embeddedInColumn = isLandscapeSplit && !isFullscreen,
            onConfirmDelta = { addCsv, delCsv, anySelected ->
                val form = BiliCore.apiFavBody(d.aid, addCsv, delCsv) ?: return@FavFolderSheet
                updateSocialUi(BiliModels.parseSocialSnapshot(BiliCore.socialBeginFavoriteFor(d.bvid, if (anySelected) 1 else 0)))
                scope.launch {
                    val resp = BvHttpClient.rawPostResponse(BvEndpoints.FAV_DEAL, form).getOrNull()
                    val res = resp?.let { BiliModels.parseActionResult(BiliCore.parseActionResult(it.body)) }
                    val ok = res?.ok == true
                    updateSocialUi(BiliModels.parseSocialSnapshot(BiliCore.socialFinishFavoriteFor(d.bvid, if (ok) 1 else 0)))
                    if (ok) BvContentPreloader.refreshFavoritesSilently(context)
                    if (!ok) BvComponents.showToast(this@VideoDetailPage, res?.message?.ifBlank { "收藏失败" } ?: "网络异常", isError = true)
                }
            },
            onDismiss = { dismissActionSheets() },
        )
        mountActionSheet(sheet)
    }

    private fun handleShareTap() {
        val bvid = detail?.bvid ?: initialCard.bvid
        val title = detail?.title ?: initialCard.title
        val url = "https://www.bilibili.com/video/$bvid"
        val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
        cm?.setPrimaryClip(ClipData.newPlainText("Bilibili Video", url))
        BvComponents.showToast(this, "已复制视频链接")
        try {
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_SUBJECT, title)
                putExtra(Intent.EXTRA_TEXT, "$title $url")
            }
            context.startActivity(Intent.createChooser(intent, "分享视频"))
        } catch (_: Throwable) {
        }
    }

    fun applyTheme() {
        val darkGlass = darkGlassOverride && inlineMode && !isFullscreen
        val effectiveDark = BvTheme.isDark || darkGlass
        setBackgroundColor(
            when {
                darkGlass -> Color.TRANSPARENT
                inlineMode && !isFullscreen -> BvTheme.color(ColorRole.Surface)
                else -> BvTheme.color(ColorRole.Background)
            },
        )
        expandedInlineOverlay.setBackgroundColor(BvTheme.color(ColorRole.Background))
        playerCornerMask.setMaskColor(
            if (inlineMode && !isFullscreen) BvTheme.color(ColorRole.Surface)
            else BvTheme.color(ColorRole.Background),
        )
        authorAvatarRing.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(Color.TRANSPARENT)
            setStroke(1, BvTheme.color(ColorRole.CardBorder, dark = effectiveDark))
        }
        floatingBackBtn.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(18f)
            setColor(BvTheme.color(ColorRole.MediaScrim))
            setStroke(1, ColorUtils.setAlphaComponent(BvTheme.color(ColorRole.OnMedia), 61))
        }
        BvComponents.tintIcon(floatingBackBtn, ColorRole.OnMedia)
        BvTheme.applyText(authorName, TextRole.DetailAuthor, ColorRole.TextPrimary, darkOverride = darkGlass)
        BvTheme.applyText(authorFansView, TextRole.Meta, ColorRole.TextTertiary, monospacedDigits = true, darkOverride = darkGlass)
        updateSocialUi(socialSnapshot)
        actionBar.setDarkGlassOverride(darkGlass)
        actionBar.applyTheme()
        BvTheme.applyText(titleView, TextRole.DetailTitle, ColorRole.TextPrimary, darkOverride = darkGlass)
        BvComponents.tintIcon(descChevronBtn, ColorRole.TextTertiary, darkOverride = darkGlass)
        BvComponents.tintIcon(statsPlayIcon, ColorRole.TextTertiary, darkOverride = darkGlass)
        BvComponents.tintIcon(statsDmIcon, ColorRole.TextTertiary, darkOverride = darkGlass)
        BvComponents.tintIcon(statsOnlineIcon, ColorRole.TextTertiary, darkOverride = darkGlass)
        BvTheme.applyText(statsPlayText, TextRole.DetailMeta, ColorRole.TextTertiary, monospacedDigits = true, darkOverride = darkGlass)
        BvTheme.applyText(statsDmText, TextRole.DetailMeta, ColorRole.TextTertiary, monospacedDigits = true, darkOverride = darkGlass)
        BvTheme.applyText(statsDateText, TextRole.DetailMeta, ColorRole.TextTertiary, monospacedDigits = true, darkOverride = darkGlass)
        BvTheme.applyText(statsOnlineText, TextRole.DetailMeta, ColorRole.TextTertiary, monospacedDigits = true, darkOverride = darkGlass)
        statsRow.requestLayout()
        BvTheme.applyText(descView, TextRole.Body, ColorRole.TextSecondary, darkOverride = darkGlass)
        BvTheme.applyText(bvCopyChip, TextRole.Meta, ColorRole.TextTertiary, monospacedDigits = true, darkOverride = darkGlass)
        bvCopyChip.background = BvComponents.roundedBg(ColorRole.ControlFill, 6f, darkOverride = darkGlass)
        BvTheme.applyText(copyrightChip, TextRole.Meta, ColorRole.TextTertiary, darkOverride = darkGlass)
        copyrightChip.background = BvComponents.roundedBg(ColorRole.ControlFill, 6f, darkOverride = darkGlass)
        BvTheme.applyText(partsHeader, TextRole.SectionTitle, ColorRole.TextPrimary, darkOverride = darkGlass)
        BvComponents.tintIcon(partsHeaderIcon, ColorRole.TextSecondary, darkOverride = darkGlass)
        BvComponents.tintIcon(partsHeaderChevron, ColorRole.TextTertiary, darkOverride = darkGlass)
        relatedDivider.setBackgroundColor(Color.TRANSPARENT)
        tabDivider.setBackgroundColor(Color.TRANSPARENT)
        portraitTabIndicator.background = portraitTabIndicatorBg
        BvTheme.applyText(portraitResumeLabel, TextRole.Badge, ColorRole.OnAccent)
        portraitResumeLabel.typeface = BvTheme.semiboldTypeface()
        fsCommentsBackdrop.setBackgroundColor(BvTheme.color(ColorRole.Overlay))
        fsCommentsDrawer.applyTheme()
        commentsBorderOverlay.background = GradientDrawable().apply {
            setColor(Color.TRANSPARENT)
            cornerRadius = BvTheme.dpF(BvTheme.Radius.PANEL)
            setStroke(1, BvTheme.color(ColorRole.CardBorder))
        }
        if (isLandscapeSplit) {
            BvComponents.styleSurfaceCard(commentsSlot, BvTheme.Radius.PANEL, useTranslucentWhenWallpaper = false)
            commentsPanel.setInsideSurfaceCard(true)
        }
        syncCommentsCardShadowBounds()
        if (!isLandscapeSplit && !fsCommentsOpen) {
            commentsPanel.setInsideSurfaceCard(inlineMode)
            commentsPanel.setDarkGlassOverride(darkGlass)
            panelNav.setTransparentBackground(inlineMode)
            selectPortraitTab(portraitTabIndex)
        } else {
            BvTheme.applyText(introTabBtn, if (portraitTabIndex == 0) TextRole.CommentTabActive else TextRole.CommentTab, if (portraitTabIndex == 0) ColorRole.TextPrimary else ColorRole.TextTertiary, darkOverride = darkGlass)
            BvTheme.applyText(commentTabBtn, if (portraitTabIndex == 1) TextRole.CommentTabActive else TextRole.CommentTab, if (portraitTabIndex == 1) ColorRole.TextPrimary else ColorRole.TextTertiary, darkOverride = darkGlass)
            applyPortraitCollapseBarColors(currentCollapseBarAlpha())
        }
        panelNav.applyTheme()
        infoBottomBlur.apply {
            useSolidThemeBackdrop = true
            setBottomExternalVisibilityAlpha(if (darkGlass || (inlineMode && !isFullscreen)) 0f else 1f)
            invalidateBackdropAndBlur()
        }
        renderTags()
        renderParts(currentParts)
        renderRelatedVideos()
    }

    private class TagFlowLayout(
        context: Context,
        private val hGapDp: Int = 8,
        private val vGapDp: Int = 8,
    ) : ViewGroup(context) {
        private val hGap = BvTheme.dp(hGapDp)
        private val vGap = BvTheme.dp(vGapDp)

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val maxW = MeasureSpec.getSize(widthMeasureSpec)
            var x = 0
            var y = 0
            var rowH = 0
            for (i in 0 until childCount) {
                val child = getChildAt(i)
                if (child.visibility == GONE) continue
                measureChild(child, widthMeasureSpec, heightMeasureSpec)
                val cw = child.measuredWidth
                val ch = child.measuredHeight
                if (x > 0 && x + cw > maxW) {
                    x = 0
                    y += rowH + vGap
                    rowH = 0
                }
                x += cw + hGap
                if (ch > rowH) rowH = ch
            }
            setMeasuredDimension(maxW, (y + rowH).coerceAtLeast(0))
        }

        override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
            val maxW = r - l
            var x = 0
            var y = 0
            var rowH = 0
            for (i in 0 until childCount) {
                val child = getChildAt(i)
                if (child.visibility == GONE) continue
                val cw = child.measuredWidth
                val ch = child.measuredHeight
                if (x > 0 && x + cw > maxW) {
                    x = 0
                    y += rowH + vGap
                    rowH = 0
                }
                child.layout(x, y, x + cw, y + ch)
                x += cw + hGap
                if (ch > rowH) rowH = ch
            }
        }
    }

    private class EqualizerBarsView(context: Context) : View(context) {
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        private val rect = RectF()

        override fun onDraw(canvas: Canvas) {
            paint.color = BvTheme.color(ColorRole.Accent)
            val barW = (width / 5f).coerceAtLeast(BvTheme.dpF(2f))
            val gap = barW * 0.8f
            val heights = floatArrayOf(0.55f, 1.0f, 0.72f)
            val totalW = barW * 3 + gap * 2
            var x = (width - totalW) * 0.5f
            for (hFrac in heights) {
                val bh = height * hFrac
                rect.set(x, height - bh, x + barW, height.toFloat())
                canvas.drawRoundRect(rect, barW * 0.5f, barW * 0.5f, paint)
                x += barW + gap
            }
        }
    }

    private fun syncCommentsCardShadowBounds() {
        val visible = isLandscapeSplit && !BvTheme.isDark && !isFullscreen && !fsCommentsOpen && commentsSlot.width > 0 && commentsSlot.height > 0
        if (!visible) {
            commentsCardShadowView.visibility = GONE
            return
        }
        val r = Rect()
        commentsSlot.getDrawingRect(r)
        try {
            offsetDescendantRectToMyCoords(commentsSlot, r)
        } catch (_: Throwable) {
            return
        }
        val pad = BvTheme.dp(24)
        val lp = (commentsCardShadowView.layoutParams as? LayoutParams) ?: LayoutParams(0, 0)
        val targetW = r.width() + pad * 2
        val targetH = r.height() + pad * 2
        val targetL = r.left - pad
        val targetT = r.top - pad
        if (lp.width != targetW || lp.height != targetH || lp.leftMargin != targetL || lp.topMargin != targetT) {
            lp.width = targetW
            lp.height = targetH
            lp.leftMargin = targetL
            lp.topMargin = targetT
            commentsCardShadowView.layoutParams = lp
        }
        commentsCardShadowView.alpha = 1f
        commentsCardShadowView.visibility = VISIBLE
    }

    private class CommentsCardShadowView(context: Context) : View(context) {
        private val padPx = BvTheme.dpF(24f)
        private val dyPx = BvTheme.dpF(4f)
        private val radiusPx = BvTheme.dpF(BvTheme.Radius.PANEL)
        private val rect = RectF()
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = ColorUtils.setAlphaComponent(BvTheme.PURE_BLACK, 16)
            maskFilter = BlurMaskFilter(BvTheme.dpF(14f), BlurMaskFilter.Blur.NORMAL)
        }

        init {
            setLayerType(LAYER_TYPE_SOFTWARE, null)
            isClickable = false
            isFocusable = false
        }

        override fun onDraw(canvas: Canvas) {
            if (width <= padPx * 2 || height <= padPx * 2) return
            rect.set(padPx, padPx + dyPx, width - padPx, height - padPx + dyPx)
            canvas.drawRoundRect(rect, radiusPx, radiusPx, paint)
        }
    }

    /**
     * Anti-aliased corner mask rendered above `SurfaceView` so embedded landscape video cards
     * match page background smoothly without SurfaceView hole-punch corner jaggies.
     */
    private class VideoCornerMaskView(context: Context) : View(context) {
        private var cornerRadiusPx = BvTheme.dpF(BvTheme.Radius.SURFACE)
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
            color = BvTheme.color(ColorRole.Background)
        }
        private val path = Path().apply { fillType = Path.FillType.EVEN_ODD }
        private val rect = RectF()

        init {
            isClickable = false
            isFocusable = false
        }

        fun setMaskColor(color: Int) {
            if (paint.color != color) {
                paint.color = color
                invalidate()
            }
        }

        fun setCornerRadius(radiusPx: Float) {
            if (abs(cornerRadiusPx - radiusPx) > 0.25f) {
                cornerRadiusPx = radiusPx
                rebuildPath()
                invalidate()
            }
        }

        override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
            super.onSizeChanged(w, h, oldw, oldh)
            rebuildPath()
        }

        private fun rebuildPath() {
            path.reset()
            if (width <= 0 || height <= 0 || cornerRadiusPx <= 0.5f) return
            path.addRect(-1f, -1f, width + 1f, height + 1f, Path.Direction.CW)
            rect.set(0.5f, 0.5f, width - 0.5f, height - 0.5f)
            path.addRoundRect(rect, cornerRadiusPx, cornerRadiusPx, Path.Direction.CW)
        }

        override fun onDraw(canvas: Canvas) {
            if (!path.isEmpty) {
                canvas.drawPath(path, paint)
            }
        }
    }
}
