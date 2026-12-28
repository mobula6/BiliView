package com.dsh.bilinative.ui.comment

import android.content.Context
import android.graphics.Color
import android.graphics.PorterDuff
import android.graphics.PorterDuffColorFilter
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.view.OneShotPreDrawListener
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.dsh.bilinative.R
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.BvLogManager
import com.dsh.bilinative.core.CommentItem
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvGlassBackdropCoordinator
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.FloatingCollapsePill
import com.dsh.bilinative.ui.common.ImageViewerOverlay
import com.dsh.bilinative.ui.common.PanelContentView
import com.dsh.bilinative.ui.common.PopInterceptable
import com.dsh.bilinative.ui.common.ProgressiveTopBlurLayout
import com.dsh.bilinative.ui.common.StateOverlayView
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class CommentDetailPanel(
    context: Context,
    private val oid: Long,
    private val replyType: Int,
    private val upperMid: Long,
    initialRoot: CommentItem,
    private val highlightRpid: Long,
    private val onClose: () -> Unit,
    private val onSearchWord: (String) -> Unit,
    private val onAuthorTap: (Long) -> Unit = {},
    private val hostRootForToast: ViewGroup? = null,
    private val onRootDeleted: (Long) -> Unit = {},
    private val onClickJumpUrl: (String) -> Unit = {},
    private val onClickImages: ((List<String>, Int) -> Unit)? = null,
    initialInsideSurfaceCard: Boolean = false,
    initialDarkGlassOverride: Boolean = false,
    initialUseWallpaperBackdrop: Boolean = false,
    private val onTimestampSeek: ((Long) -> Unit)? = null,
    private val videoDurationSecProvider: (() -> Long)? = null,
) : LinearLayout(context), PanelContentView, PopInterceptable {

    private var scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val rootStack = FrameLayout(context)
    private val header = LinearLayout(context)
    private val backBtn = BvComponents.createIconView(context, R.drawable.ic_chevron_left_20, 20, ColorRole.TextSecondary)
    private val titleView = TextView(context)

    private val listContainer = FrameLayout(context)
    private val floatingCollapsePill = FloatingCollapsePill(context)
    private val bottomBlurLayout = ProgressiveTopBlurLayout(context).apply {
        enableTopBlur = false
        minBottomZoneHeightPx = BvTheme.dp(96)
    }
    private val recycler = RecyclerView(context)
    private val stateOverlay = StateOverlayView(context)
    private lateinit var composerBar: CommentComposerBar
    private lateinit var composerScrimHost: ComposerScrimHost
    private val fullscreenComposerFab = FullscreenComposerFab(
        context = context,
        onTapExpandAndFocus = { expandComposer(focusKeyboard = true) },
        onSwipeExpandPreview = { expandComposer(focusKeyboard = false) },
    )
    private var composerExpanded = false
    private val smoothEase = PathInterpolator(0.22f, 1f, 0.36f, 1f)

    private var rootComment: CommentItem = initialRoot
    private var sortMode: Int = 0 // 0 = hot (nohot=0), 1 = time (nohot=1)
    private var totalReplyCount: Int = initialRoot.replyCount
    private var hasMore = false
    private var loading = false
    private var gen = 0
    private var didScrollToHighlight = false
    private var insideSurfaceCard = initialInsideSurfaceCard
    private var darkGlassOverride = initialDarkGlassOverride
    private var useWallpaperBackdrop = initialUseWallpaperBackdrop
    private var topInsetPx = 0
    private var bottomInsetPx = 0
    private val replies = ArrayList<CommentItem>()
    private val adapter = RepliesAdapter()
    private val layoutManager = LinearLayoutManager(context)
    private var lastPrefetchRange: IntRange = IntRange.EMPTY

    init {
        orientation = VERTICAL
        isClickable = true
        clipChildren = false
        clipToPadding = false
        rootStack.clipChildren = false
        rootStack.clipToPadding = false

        header.apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(6), topInsetPx, BvTheme.dp(14), 0)
            setBackgroundColor(Color.TRANSPARENT)
        }
        backBtn.apply {
            setPadding(BvTheme.dp(7), BvTheme.dp(7), BvTheme.dp(7), BvTheme.dp(7))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { onClose() }
        }
        header.addView(backBtn, LayoutParams(BvTheme.dp(34), BvTheme.dp(34)))

        titleView.text = "评论详情"
        header.addView(titleView, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        addView(header, LayoutParams(LayoutParams.MATCH_PARENT, topInsetPx + BvTheme.dp(40)))

        recycler.apply {
            layoutManager = this@CommentDetailPanel.layoutManager
            adapter = this@CommentDetailPanel.adapter
            itemAnimator = null
            clipToPadding = false
            setPadding(0, 0, 0, bottomInsetPx + BvTheme.dp(76))
            isVerticalScrollBarEnabled = false
            addOnScrollListener(object : RecyclerView.OnScrollListener() {
                override fun onScrolled(rv: RecyclerView, dx: Int, dy: Int) {
                    if (dy == 0) return
                    if (darkGlassOverride && composerExpanded && !composerBar.isComposerActive() && kotlin.math.abs(dy) > 4) {
                        collapseComposer(animated = true)
                    }
                    floatingCollapsePill.syncForRecyclerView(
                        rv,
                        bottomClearancePx = bottomInsetPx + if (darkGlassOverride) BvTheme.dp(26) else BvTheme.dp(82),
                    )
                    BvGlassBackdropCoordinator.notifyContentScrolled(dy)
                    if (dy > 0) {
                        val last = this@CommentDetailPanel.layoutManager.findLastVisibleItemPosition()
                        if (last != RecyclerView.NO_POSITION) {
                            if (!loading && hasMore && last >= replies.size - 3) loadReplies(reset = false)
                            prefetchReplyAvatars((last + 1)..(last + 6))
                        }
                    } else {
                        val first = this@CommentDetailPanel.layoutManager.findFirstVisibleItemPosition()
                        if (first != RecyclerView.NO_POSITION) {
                            prefetchReplyAvatars((first - 4)..(first - 1))
                        }
                    }
                }

                override fun onScrollStateChanged(rv: RecyclerView, newState: Int) {
                    if (newState == RecyclerView.SCROLL_STATE_IDLE) {
                        floatingCollapsePill.syncForRecyclerView(
                            rv,
                            bottomClearancePx = bottomInsetPx + if (darkGlassOverride) BvTheme.dp(26) else BvTheme.dp(82),
                        )
                        BvGlassBackdropCoordinator.notifyScrollIdle()
                    }
                }
            })
        }
        listContainer.clipChildren = true
        listContainer.clipToPadding = true
        bottomBlurLayout.attachRecyclerView(recycler)
        bottomBlurLayout.addView(recycler, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        listContainer.addView(bottomBlurLayout, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        listContainer.addView(stateOverlay, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        listContainer.addView(
            floatingCollapsePill,
            FrameLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply {
                bottomMargin = bottomInsetPx + BvTheme.dp(74)
            },
        )
        rootStack.addView(listContainer, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        composerBar = CommentComposerBar(
            context = context,
            hostRootForToast = hostRootForToast ?: this,
            onCommentSent = {
                if (darkGlassOverride) collapseComposer(animated = true)
                loadReplies(reset = true)
            },
        ).apply {
            bindTarget(oid, replyType, defaultRoot = rootComment.rpid, defaultParent = rootComment.rpid)
            onInputActiveChanged = { active ->
                updateComposerScrimVisibility(active)
                if (darkGlassOverride && !active && composerExpanded) {
                    collapseComposer(animated = true)
                }
            }
            onDraftChanged = { hasDraft ->
                fullscreenComposerFab.setHasDraft(hasDraft)
            }
            onSwipeCollapseRequested = {
                if (darkGlassOverride) collapseComposer(animated = true)
            }
            setBackdropSource(listContainer, useSolidBackdrop = !useWallpaperBackdrop)
        }
        fullscreenComposerFab.setBackdropSource(listContainer, useSolidBackdrop = !useWallpaperBackdrop)
        fullscreenComposerFab.visibility = GONE
        rootStack.addView(
            composerBar,
            FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.BOTTOM).apply {
                bottomMargin = bottomInsetPx
            },
        )
        rootStack.addView(
            fullscreenComposerFab,
            FrameLayout.LayoutParams(BvTheme.dp(44), BvTheme.dp(44), Gravity.BOTTOM or Gravity.END).apply {
                marginEnd = BvTheme.dp(14)
                bottomMargin = bottomInsetPx + BvTheme.dp(14)
            },
        )
        composerScrimHost = ComposerScrimHost(
            context = context,
            hostRootProvider = { hostRootForToast ?: this },
            originalParent = rootStack,
            composerBar = composerBar,
            originalBottomMarginProvider = { bottomInsetPx },
            onDismissRequested = {
                composerBar.dismissOverlays(clearEmptyReplyTarget = true, forceClearReplyTarget = true)
                if (darkGlassOverride) collapseComposer(animated = true)
            },
        )
        addView(rootStack, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))

        if (initialRoot.previews.isNotEmpty()) {
            replies.addAll(initialRoot.previews)
            prefetchReplyAvatars(2 until (2 + replies.size.coerceAtMost(4)))
        }
        applyTheme()
        loadReplies(reset = true)
    }

    fun applyInsets(topPx: Int, bottomPx: Int = 0) {
        topInsetPx = topPx
        bottomInsetPx = bottomPx
        header.setPadding(BvTheme.dp(6), topPx, BvTheme.dp(14), 0)
        (header.layoutParams as? LayoutParams)?.let { lp ->
            val targetH = topPx + BvTheme.dp(40)
            if (lp.height != targetH) {
                lp.height = targetH
                header.layoutParams = lp
            }
        }
        (composerBar.layoutParams as? FrameLayout.LayoutParams)?.let { lp ->
            if (lp.bottomMargin != bottomPx) {
                lp.bottomMargin = bottomPx
                composerBar.layoutParams = lp
            }
        }
        (fullscreenComposerFab.layoutParams as? FrameLayout.LayoutParams)?.let { lp ->
            val targetFabBottom = bottomPx + BvTheme.dp(14)
            if (lp.bottomMargin != targetFabBottom) {
                lp.bottomMargin = targetFabBottom
                fullscreenComposerFab.layoutParams = lp
            }
        }
        recycler.setPadding(0, 0, 0, bottomPx + if (darkGlassOverride) BvTheme.dp(24) else BvTheme.dp(76))
    }

    private fun updateComposerScrimVisibility(active: Boolean) {
        if (::composerScrimHost.isInitialized) {
            composerScrimHost.setActive(active)
        }
    }

    private fun animateReplyRowsReveal() {
        if (BvTheme.reduceMotion) {
            for (i in 0 until recycler.childCount) {
                val child = recycler.getChildAt(i) ?: continue
                child.animate().cancel()
                child.alpha = 1f
            }
            return
        }
        OneShotPreDrawListener.add(recycler) {
            for (i in 0 until recycler.childCount) {
                val child = recycler.getChildAt(i) ?: continue
                if (recycler.getChildAdapterPosition(child) >= 2) {
                    child.animate().cancel()
                    child.alpha = 0f
                    child.animate().alpha(1f).setDuration(160L).setInterpolator(smoothEase).start()
                } else {
                    child.alpha = 1f
                }
            }
        }
    }

    private fun loadReplies(reset: Boolean, fromSortSwitch: Boolean = false) {
        if (!reset && (loading || !hasMore)) return
        loading = true
        val currentGen = ++gen
        val hadExistingReplies = replies.isNotEmpty()
        if (reset) {
            lastPrefetchRange = IntRange.EMPTY
            hasMore = false
            BiliCore.commentRepliesResetWithType(oid, replyType, rootComment.rpid, upperMid, sortMode)
            if (hadExistingReplies) {
                stateOverlay.hideAll()
            } else {
                stateOverlay.showLoading("正在加载回复…")
            }
        }

        scope.launch {
            val t0 = android.os.SystemClock.elapsedRealtime()
            BvHttpClient.ensureSessionReady()
            val tSession = android.os.SystemClock.elapsedRealtime()
            val url = BiliCore.commentRepliesUrlFor(oid, replyType, rootComment.rpid, sortMode)
            if (url.isNullOrBlank()) {
                loading = false
                stateOverlay.hideAll()
                return@launch
            }
            val body = BvHttpClient.rawGet(url, accountSlot = -1).getOrElse {
                if (currentGen == gen) {
                    loading = false
                    for (i in 0 until recycler.childCount) {
                        recycler.getChildAt(i)?.alpha = 1f
                    }
                    if (replies.isEmpty()) stateOverlay.showMessage("回复加载失败", "重试") { loadReplies(true) }
                }
                return@launch
            }
            val tHttp = android.os.SystemClock.elapsedRealtime()
            if (currentGen != gen) return@launch
            val snap = withContext(Dispatchers.Default) {
                val snapJson = BiliCore.commentRepliesIngestFor(oid, replyType, rootComment.rpid, sortMode, body)
                    ?: return@withContext null
                BiliModels.parseCommentReplies(snapJson)
            }
            val tParse = android.os.SystemClock.elapsedRealtime()
            if (currentGen != gen) return@launch
            if (snap == null) {
                loading = false
                for (i in 0 until recycler.childCount) {
                    recycler.getChildAt(i)?.alpha = 1f
                }
                if (replies.isEmpty()) stateOverlay.showMessage("回复解析失败", "重试") { loadReplies(true) }
                return@launch
            }
            loading = false
            snap.root?.let { rootComment = it }
            hasMore = snap.hasMore
            val oldTail = replies.size
            replies.clear()
            replies.addAll(snap.items)
            totalReplyCount = if (snap.totalCount > 0) snap.totalCount else maxOf(rootComment.replyCount, replies.size)
            if (reset && (fromSortSwitch || hadExistingReplies)) {
                adapter.notifyItemChanged(0)
                adapter.notifyItemChanged(1)
                val common = minOf(oldTail, replies.size)
                if (common > 0) adapter.notifyItemRangeChanged(2, common)
                if (replies.size > oldTail) {
                    adapter.notifyItemRangeInserted(2 + oldTail, replies.size - oldTail)
                } else if (oldTail > replies.size) {
                    adapter.notifyItemRangeRemoved(2 + replies.size, oldTail - replies.size)
                }
            } else {
                adapter.notifyDataSetChanged()
            }
            stateOverlay.hideAll()
            if (reset && !hadExistingReplies) {
                animateReplyRowsReveal()
            }
            BvLogManager.i(
                "[CommentDetail] loadReplies reset=$reset preview=${if (hadExistingReplies) 1 else 0} " +
                    "session=${tSession - t0}ms http=${tHttp - tSession}ms parse=${tParse - tHttp}ms " +
                    "total=${tParse - t0}ms count=${replies.size}"
            )

            if (!didScrollToHighlight && highlightRpid > 0L) {
                val idx = replies.indexOfFirst { it.rpid == highlightRpid }
                if (idx >= 0) {
                    didScrollToHighlight = true
                    layoutManager.scrollToPositionWithOffset(idx + 2, BvTheme.dp(24))
                }
            }
            post { BvGlassBackdropCoordinator.notifyScrollIdle() }
        }
    }

    fun setUseWallpaperBackdrop(enabled: Boolean) {
        if (useWallpaperBackdrop == enabled) return
        useWallpaperBackdrop = enabled
        applyTheme()
    }

    fun setInsideSurfaceCard(inside: Boolean) {
        if (insideSurfaceCard == inside) return
        insideSurfaceCard = inside
        applyTheme()
    }

    fun setDarkGlassOverride(enabled: Boolean) {
        if (darkGlassOverride == enabled) return
        darkGlassOverride = enabled
        composerExpanded = false
        applyTheme()
        adapter.notifyDataSetChanged()
    }

    private fun expandComposer(focusKeyboard: Boolean) {
        if (!darkGlassOverride) return
        composerExpanded = true
        syncComposerOrbMode(animated = true)
        if (focusKeyboard) {
            composerBar.focusInputAndShowKeyboard()
        }
    }

    private fun collapseComposer(animated: Boolean = true) {
        if (!darkGlassOverride || !composerExpanded) return
        composerExpanded = false
        syncComposerOrbMode(animated = animated)
    }

    private fun syncComposerOrbMode(animated: Boolean) {
        if (!::composerBar.isInitialized) return
        val orbMode = darkGlassOverride
        val targetBottomPad = bottomInsetPx + if (orbMode) BvTheme.dp(24) else BvTheme.dp(76)
        if (recycler.paddingBottom != targetBottomPad) {
            recycler.setPadding(0, 0, 0, targetBottomPad)
        }
        bottomBlurLayout.minBottomZoneHeightPx = if (orbMode) BvTheme.dp(44) else BvTheme.dp(96)
        (floatingCollapsePill.layoutParams as? FrameLayout.LayoutParams)?.let { lp ->
            val targetPillMargin = bottomInsetPx + if (orbMode) BvTheme.dp(18) else BvTheme.dp(74)
            if (lp.bottomMargin != targetPillMargin) {
                lp.bottomMargin = targetPillMargin
                floatingCollapsePill.layoutParams = lp
            }
        }
        fullscreenComposerFab.setHasDraft(composerBar.hasDraftText())

        if (!orbMode) {
            fullscreenComposerFab.animate().setListener(null).cancel()
            fullscreenComposerFab.visibility = GONE
            fullscreenComposerFab.alpha = 1f
            fullscreenComposerFab.scaleX = 1f
            fullscreenComposerFab.scaleY = 1f
            composerBar.animate().setListener(null).cancel()
            composerBar.visibility = VISIBLE
            composerBar.alpha = 1f
            composerBar.translationX = 0f
            return
        }

        val animateTransition = animated && !BvTheme.reduceMotion && isAttachedToWindow
        fullscreenComposerFab.animate().setListener(null).cancel()
        composerBar.animate().setListener(null).cancel()
        if (composerExpanded) {
            if (animateTransition) {
                if (fullscreenComposerFab.visibility == VISIBLE) {
                    fullscreenComposerFab.animate()
                        .alpha(0f)
                        .scaleX(0.72f)
                        .scaleY(0.72f)
                        .setDuration(180L)
                        .setInterpolator(smoothEase)
                        .withEndAction {
                            if (composerExpanded) fullscreenComposerFab.visibility = GONE
                        }
                        .start()
                }
                if (composerBar.visibility != VISIBLE) {
                    composerBar.visibility = VISIBLE
                    composerBar.alpha = 0f
                    composerBar.translationX = BvTheme.dpF(36f)
                }
                composerBar.animate()
                    .alpha(1f)
                    .translationX(0f)
                    .setDuration(220L)
                    .setInterpolator(smoothEase)
                    .start()
            } else {
                fullscreenComposerFab.visibility = GONE
                composerBar.visibility = VISIBLE
                composerBar.alpha = 1f
                composerBar.translationX = 0f
            }
        } else {
            if (animateTransition) {
                if (composerBar.visibility == VISIBLE) {
                    composerBar.animate()
                        .alpha(0f)
                        .translationX(BvTheme.dpF(36f))
                        .setDuration(220L)
                        .setInterpolator(smoothEase)
                        .withEndAction {
                            if (!composerExpanded) {
                                composerBar.visibility = GONE
                                composerBar.translationX = 0f
                            }
                        }
                        .start()
                }
                if (fullscreenComposerFab.visibility != VISIBLE) {
                    fullscreenComposerFab.visibility = VISIBLE
                    fullscreenComposerFab.alpha = 0f
                    fullscreenComposerFab.scaleX = 0.72f
                    fullscreenComposerFab.scaleY = 0.72f
                }
                fullscreenComposerFab.animate()
                    .alpha(1f)
                    .scaleX(1f)
                    .scaleY(1f)
                    .setDuration(220L)
                    .setInterpolator(smoothEase)
                    .start()
            } else {
                composerBar.visibility = GONE
                composerBar.alpha = 1f
                composerBar.translationX = 0f
                fullscreenComposerFab.visibility = VISIBLE
                fullscreenComposerFab.alpha = 1f
                fullscreenComposerFab.scaleX = 1f
                fullscreenComposerFab.scaleY = 1f
            }
        }
    }

    private fun panelOpaqueBgColor(): Int = when {
        darkGlassOverride -> BvTheme.color(ColorRole.PlayerMenuScrimOpaque)
        insideSurfaceCard -> BvTheme.color(ColorRole.Surface)
        else -> BvTheme.color(ColorRole.Background)
    }

    private fun themedColor(role: ColorRole): Int =
        if (darkGlassOverride) BvTheme.color(role, dark = true) else BvTheme.color(role)

    fun applyTheme() {
        floatingCollapsePill.setDarkGlassOverride(darkGlassOverride)
        floatingCollapsePill.applyTheme()
        val wallBackdrop = useWallpaperBackdrop && !darkGlassOverride && BvBackgroundManager.hasWallpaper()
        if (wallBackdrop) {
            BvBackgroundManager.applyOpaquePageBackdrop(this)
            header.setBackgroundColor(Color.TRANSPARENT)
        } else {
            val bg = panelOpaqueBgColor()
            setBackgroundColor(bg)
            header.setBackgroundColor(bg)
        }
        if (::composerScrimHost.isInitialized) {
            composerScrimHost.applyTheme(darkGlassOverride)
        }
        backBtn.colorFilter = PorterDuffColorFilter(themedColor(ColorRole.TextSecondary), PorterDuff.Mode.SRC_IN)
        BvTheme.applyText(titleView, TextRole.DetailAuthor, ColorRole.TextPrimary)
        titleView.setTextColor(themedColor(ColorRole.TextPrimary))
        stateOverlay.setDarkGlassOverride(darkGlassOverride)
        stateOverlay.applyTheme()
        bottomBlurLayout.apply {
            useHostGlassBackdrop = false
            useSolidThemeBackdrop = !wallBackdrop
            solidBackdropColorRole = when {
                darkGlassOverride -> ColorRole.PlayerMenuScrimOpaque
                insideSurfaceCard && !wallBackdrop -> ColorRole.Surface
                else -> ColorRole.Background
            }
            setBottomExternalVisibilityAlpha(1f)
            invalidateBackdropAndBlur()
        }
        if (::composerBar.isInitialized) {
            composerBar.setDarkGlassOverride(darkGlassOverride)
            composerBar.setUseSolidBackdrop(!wallBackdrop)
            composerBar.applyTheme()
            fullscreenComposerFab.setDarkGlassOverride(darkGlassOverride)
            fullscreenComposerFab.setUseSolidBackdrop(!wallBackdrop)
            fullscreenComposerFab.applyTheme()
            syncComposerOrbMode(animated = false)
        }
        for (i in 0 until recycler.childCount) {
            when (val child = recycler.getChildAt(i)) {
                is CommentItemView -> {
                    child.setInsideSurfaceCard(insideSurfaceCard)
                    child.setDarkGlassOverride(darkGlassOverride)
                    child.applyTheme()
                }
                is SubHeaderRowView -> child.applyTheme()
            }
        }
    }

    private fun prefetchReplyAvatars(range: IntRange) {
        if (range.isEmpty() || range == lastPrefetchRange) return
        lastPrefetchRange = range
        for (pos in range) {
            val idx = pos - 2
            if (idx in replies.indices) {
                val avatar = replies[idx].avatar
                if (avatar.isNotBlank()) {
                    BvImageLoader.prefetchAvatar(context, avatar)
                }
            }
        }
    }

    fun isComposerActive(): Boolean = composerBar.isComposerActive() || (darkGlassOverride && composerExpanded)

    fun dismissComposerIfActive(forceClearReplyTarget: Boolean = true): Boolean {
        if (!composerBar.isComposerActive() && !(darkGlassOverride && composerExpanded)) return false
        composerBar.dismissOverlays(clearEmptyReplyTarget = true, forceClearReplyTarget = forceClearReplyTarget)
        if (darkGlassOverride) collapseComposer(animated = true)
        return true
    }

    fun isScrolledToTop(): Boolean = !recycler.canScrollVertically(-1)

    override fun panelUniqueKey(): String = "comment_detail:${rootComment.rpid}"
    override fun onPanelThemeChanged() = applyTheme()
    override fun onPanelDismissInputs() = composerBar.dismissOverlays(clearEmptyReplyTarget = true)
    override fun onPanelTeardown() {
        if (::composerScrimHost.isInitialized) {
            composerScrimHost.detachImmediately()
        }
        scope.cancel()
    }

    override fun onHostBackPressed(): Boolean = dismissComposerIfActive(forceClearReplyTarget = true)
    override fun onHostThemeChanged() = applyTheme()
    override fun onHostDestroyed() {
        onPanelDismissInputs()
        onPanelTeardown()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (!scope.isActive) {
            scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        }
    }

    private inner class SubHeaderRowView(context: Context) : LinearLayout(context) {
        private val bar = LinearLayout(context)
        private val countLabel = TextView(context)
        private val sortTap = LinearLayout(context)
        private val sortIcon = BvComponents.createIconView(context, R.drawable.ic_sort_bars_14, 14, ColorRole.TextSecondary)
        private val sortLabel = TextView(context)

        init {
            orientation = VERTICAL
            setPadding(0, BvTheme.dp(8), 0, 0)
            layoutParams = RecyclerView.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)

            bar.apply {
                orientation = HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(BvTheme.dp(18), 0, BvTheme.dp(18), 0)
            }
            bar.addView(countLabel, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))

            sortTap.apply {
                orientation = HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(BvTheme.dp(6), BvTheme.dp(6), 0, BvTheme.dp(6))
                BvComponents.applyPressFeedback(this)
                setOnClickListener {
                    sortMode = if (sortMode == 0) 1 else 0
                    bind()
                    loadReplies(reset = true, fromSortSwitch = true)
                }
            }
            sortTap.addView(sortIcon, LayoutParams(BvTheme.dp(14), BvTheme.dp(14)).apply {
                marginEnd = BvTheme.dp(4)
            })
            sortTap.addView(sortLabel)
            bar.addView(sortTap)

            addView(bar, LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(34)))
            applyTheme()
        }

        fun bind() {
            countLabel.text = "共 $totalReplyCount 条回复"
            sortLabel.text = if (sortMode == 0) "按最热" else "按最新"
            applyTheme()
        }

        fun applyTheme() {
        floatingCollapsePill.setDarkGlassOverride(darkGlassOverride)
        floatingCollapsePill.applyTheme()
            val wallBackdrop = useWallpaperBackdrop && !darkGlassOverride && BvBackgroundManager.hasWallpaper()
            setBackgroundColor(if (wallBackdrop) Color.TRANSPARENT else panelOpaqueBgColor())
            BvTheme.applyText(countLabel, TextRole.CommentMeta, ColorRole.TextSecondary, monospacedDigits = true)
            countLabel.setTextColor(themedColor(ColorRole.TextSecondary))
            BvTheme.applyText(sortLabel, TextRole.CommentMeta, ColorRole.TextSecondary)
            sortLabel.setTextColor(themedColor(ColorRole.TextSecondary))
            sortIcon.colorFilter = PorterDuffColorFilter(themedColor(ColorRole.TextSecondary), PorterDuff.Mode.SRC_IN)
        }
    }

    private inner class RepliesAdapter : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        override fun getItemCount(): Int = 2 + replies.size

        override fun getItemViewType(position: Int): Int = if (position == 1) 1 else 0

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            if (viewType == 1) {
                return object : RecyclerView.ViewHolder(SubHeaderRowView(parent.context)) {}
            }
            val row = CommentItemView(parent.context, isReplyDetailRow = true)
            row.layoutParams = RecyclerView.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)
            return object : RecyclerView.ViewHolder(row) {}
        }

        override fun onViewAttachedToWindow(holder: RecyclerView.ViewHolder) {
            super.onViewAttachedToWindow(holder)
            holder.itemView.animate().cancel()
            holder.itemView.alpha = 1f
            holder.itemView.translationY = 0f
            when (val v = holder.itemView) {
                is CommentItemView -> {
                    v.setInsideSurfaceCard(insideSurfaceCard)
                    v.setDarkGlassOverride(darkGlassOverride)
                    v.applyTheme()
                }
                is SubHeaderRowView -> v.applyTheme()
            }
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
            holder.itemView.animate().cancel()
            holder.itemView.alpha = 1f
            holder.itemView.translationY = 0f
            if (position == 1) {
                (holder.itemView as SubHeaderRowView).bind()
                return
            }
            val item = if (position == 0) rootComment else replies[position - 2]
            val isHit = highlightRpid > 0L && item.rpid == highlightRpid
            val toastHost = hostRootForToast ?: this@CommentDetailPanel
            val itemView = holder.itemView as CommentItemView
            itemView.onExpandStateChanged = {
                recycler.post { floatingCollapsePill.syncForRecyclerView(recycler, bottomClearancePx = bottomInsetPx + BvTheme.dp(82)) }
            }
            itemView.setInsideSurfaceCard(insideSurfaceCard)
            itemView.setDarkGlassOverride(darkGlassOverride)
            itemView.bind(
                item = item,
                highlighted = isHit,
                onOpenReplies = { _, _ -> },
                onClickSearchWord = onSearchWord,
                onAuthorTap = onAuthorTap,
                onClickJumpUrl = onClickJumpUrl,
                onClickImages = { urls, index ->
                    if (onClickImages != null) {
                        onClickImages.invoke(urls, index)
                    } else {
                        ImageViewerOverlay.show(toastHost, urls, index)
                    }
                },
                onLikeTap = { target ->
                    scope.launch {
                        val updated = CommentMutations.toggleLike(context, toastHost, oid, replyType, target) ?: return@launch
                        if (position == 0) rootComment = updated else {
                            val idx = replies.indexOfFirst { it.rpid == target.rpid }
                            if (idx >= 0) replies[idx] = updated
                        }
                        notifyItemChanged(position)
                    }
                },
                onHateTap = { target ->
                    scope.launch {
                        val updated = CommentMutations.toggleHate(context, toastHost, oid, replyType, target) ?: return@launch
                        if (position == 0) rootComment = updated else {
                            val idx = replies.indexOfFirst { it.rpid == target.rpid }
                            if (idx >= 0) replies[idx] = updated
                        }
                        notifyItemChanged(position)
                    }
                },
                onReplyTap = { target ->
                    if (darkGlassOverride) expandComposer(focusKeyboard = false)
                    composerBar.setReplyTarget(rootComment.rpid, target.rpid, target.uname)
                },
                onDeleteTap = { target ->
                    CommentMutations.confirmDeleteOwnComment(context, target) { ownerSlot ->
                        scope.launch {
                            if (CommentMutations.executeDelete(toastHost, ownerSlot, oid, replyType, target.rpid)) {
                                if (target.rpid == rootComment.rpid) {
                                    onRootDeleted(rootComment.rpid)
                                    onClose()
                                } else {
                                    val idx = replies.indexOfFirst { it.rpid == target.rpid }
                                    if (idx >= 0) {
                                        replies.removeAt(idx)
                                        notifyDataSetChanged()
                                    }
                                }
                            }
                        }
                    }
                },
                videoDurationSec = videoDurationSecProvider?.invoke() ?: 0L,
                onTimestampTap = onTimestampSeek,
                metaScope = scope,
            )
        }
    }
}
