package com.dsh.bilinative.ui.comment

import android.content.Context
import android.graphics.Color
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import com.dsh.bilinative.R
import com.dsh.bilinative.ui.common.BvLoadingSpinnerView
import android.widget.TextView
import androidx.core.view.OneShotPreDrawListener
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.AccountsSnapshot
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
import com.dsh.bilinative.ui.account.QrLoginDialog
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.FloatingCollapsePill
import com.dsh.bilinative.ui.common.ImageViewerOverlay
import com.dsh.bilinative.ui.common.PanelContentView
import com.dsh.bilinative.ui.common.ProgressiveTopBlurLayout
import com.dsh.bilinative.ui.common.StateOverlayView
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

class CommentsPanel(
    context: Context,
    private val onSearchWord: (String) -> Unit,
    private val onCountUpdated: (Int) -> Unit = {},
    private val onAuthorTap: (Long) -> Unit = {},
    private val hostRootForToast: ViewGroup? = null,
    private val onOpenUrl: ((String) -> Unit)? = null,
    private val onPushReplyPanel: ((CommentDetailPanel) -> Unit)? = null,
    private val onPopReplyPanel: (() -> Unit)? = null,
    private val imageViewerHostProvider: (() -> ViewGroup?)? = null,
    private val isInlineImageViewer: (() -> Boolean)? = null,
    private val onTimestampSeek: ((Long) -> Unit)? = null,
    private val videoDurationSecProvider: (() -> Long)? = null,
    private val externalComposerContainer: FrameLayout? = null,
    private val externalComposerBackdropSource: View? = null,
) : FrameLayout(context), PanelContentView, AccountSession.MainAccountListener {

    private companion object {
        const val VIEW_TYPE_COMMENT = 0
        const val VIEW_TYPE_COMPACT_HEADER = 1
        const val VIEW_TYPE_SCROLLABLE_HEADER = 2
        const val VIEW_TYPE_FOOTER = 3
    }

    private var scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val mainWrap = LinearLayout(context)
    private val headerWrap = FrameLayout(context)
    private val headerRow = LinearLayout(context)
    private val headingView = TextView(context)
    private val countView = TextView(context)
    private val fixedSortBtn: LinearLayout
    private val fixedSortIcon: ImageView
    private val fixedSortLabel: TextView
    private var insideSurfaceCard = false
    private var darkGlassOverride = false
    private var useWallpaperBackdrop = false
    private var compactMode = false
    private var scrollableHeaderMode = false
    private var deferBindGate: CompletableDeferred<Unit>? = null
    private val modeEase = PathInterpolator(0.22f, 1f, 0.36f, 1f)
    var onVerticalScroll: ((Int) -> Unit)? = null
    var onVerticalScrollIdle: (() -> Unit)? = null
    var onVerticalScrollReset: (() -> Unit)? = null
    private val activeHeaderCount: Int
        get() = if (scrollableHeaderMode || (compactMode && items.isNotEmpty())) 1 else 0

    private val contentOverlay = FrameLayout(context)
    private val listContainer = FrameLayout(context)
    private val floatingCollapsePill = FloatingCollapsePill(context)
    private val bottomBlurLayout = ProgressiveTopBlurLayout(context).apply {
        enableTopBlur = false
        minBottomZoneHeightPx = BvTheme.dp(96)
    }
    private val recycler = RecyclerView(context)
    private val stateOverlay = StateOverlayView(context)
    private val detailSlot = FrameLayout(context)
    private lateinit var composerBar: CommentComposerBar
    private lateinit var composerScrimHost: ComposerScrimHost
    private val fullscreenComposerFab = FullscreenComposerFab(
        context = context,
        onTapExpandAndFocus = { expandComposer(focusKeyboard = true) },
        onSwipeExpandPreview = { expandComposer(focusKeyboard = false) },
    )
    private var composerExpanded = false

    private var oid: Long = 0L
    private var replyType: Int = 1
    private var upperMid: Long = 0L
    private var mode: Int = 3 // 3 = hot, 2 = latest
    private var totalCount = 0
    private var dynamicCommentCount = 0L
    private var hasMore = false
    private var limited = false
    private var loadFailed = false
    private var failureMessage = ""
    private var consecutiveShortPages = 0
    private var loading = false
    private var gen = 0
    private val items = ArrayList<CommentItem>()
    private val adapter = CommentsAdapter()
    private val layoutManager = LinearLayoutManager(context)
    private var activeDetail: CommentDetailPanel? = null
    private var lastPrefetchRange: IntRange = IntRange.EMPTY

    init {
        mainWrap.orientation = LinearLayout.VERTICAL
        mainWrap.clipChildren = false
        mainWrap.clipToPadding = false
        headerRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(18), 0, BvTheme.dp(14), 0)
        }
        headingView.text = "评论"
        headerRow.addView(headingView, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            marginEnd = BvTheme.dp(6)
        })
        headerRow.addView(countView, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))

        val fixedSort = createSortToggleButton(context)
        fixedSortBtn = fixedSort.first
        fixedSortIcon = fixedSort.second
        fixedSortLabel = fixedSort.third
        headerRow.addView(fixedSortBtn, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(32)))

        headerWrap.addView(headerRow, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        mainWrap.addView(headerWrap, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(42)))

        recycler.apply {
            layoutManager = this@CommentsPanel.layoutManager
            adapter = this@CommentsPanel.adapter
            itemAnimator = null
            clipToPadding = false
            setPadding(0, 0, 0, BvTheme.dp(76))
            isVerticalScrollBarEnabled = false
            addOnScrollListener(object : RecyclerView.OnScrollListener() {
                override fun onScrolled(rv: RecyclerView, dx: Int, dy: Int) {
                    if (dy == 0) return
                    if (darkGlassOverride && composerExpanded && !composerBar.isComposerActive() && kotlin.math.abs(dy) > 4) {
                        collapseComposer(animated = true)
                    }
                    floatingCollapsePill.syncForRecyclerView(
                        rv,
                        bottomClearancePx = if (darkGlassOverride) BvTheme.dp(26) else BvTheme.dp(82),
                    )
                    onVerticalScroll?.invoke(dy)
                    BvGlassBackdropCoordinator.notifyContentScrolled(dy)
                    if (dy > 0) {
                        val last = this@CommentsPanel.layoutManager.findLastVisibleItemPosition()
                        if (last != RecyclerView.NO_POSITION) {
                            if (!loading && hasMore && last >= activeHeaderCount + items.size - 3) loadPage(reset = false)
                            prefetchCommentAvatars((last + 1)..(last + 6))
                        }
                    } else {
                        val first = this@CommentsPanel.layoutManager.findFirstVisibleItemPosition()
                        if (first != RecyclerView.NO_POSITION) {
                            prefetchCommentAvatars((first - 4)..(first - 1))
                        }
                    }
                }

                override fun onScrollStateChanged(rv: RecyclerView, newState: Int) {
                    if (newState == RecyclerView.SCROLL_STATE_IDLE) {
                        floatingCollapsePill.syncForRecyclerView(
                            rv,
                            bottomClearancePx = if (darkGlassOverride) BvTheme.dp(26) else BvTheme.dp(82),
                        )
                        onVerticalScrollIdle?.invoke()
                        BvGlassBackdropCoordinator.notifyScrollIdle()
                    }
                }
            })
        }
        bottomBlurLayout.attachRecyclerView(recycler)
        bottomBlurLayout.addView(recycler, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        listContainer.addView(bottomBlurLayout, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        listContainer.addView(stateOverlay, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        listContainer.addView(
            floatingCollapsePill,
            LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply {
                bottomMargin = BvTheme.dp(74)
            },
        )
        contentOverlay.clipChildren = false
        contentOverlay.clipToPadding = false
        contentOverlay.addView(listContainer, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        composerBar = CommentComposerBar(
            context = context,
            hostRootForToast = hostRootForToast ?: this,
            onCommentSent = {
                if (darkGlassOverride) collapseComposer(animated = true)
                loadPage(reset = true)
            },
        ).apply {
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
            setBackdropSource(externalComposerBackdropSource ?: listContainer, useSolidBackdrop = !useWallpaperBackdrop)
        }
        fullscreenComposerFab.setBackdropSource(externalComposerBackdropSource ?: listContainer, useSolidBackdrop = !useWallpaperBackdrop)
        fullscreenComposerFab.visibility = GONE
        val composerHomeParent: FrameLayout = externalComposerContainer ?: contentOverlay
        composerHomeParent.addView(composerBar, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.BOTTOM))
        composerHomeParent.addView(
            fullscreenComposerFab,
            LayoutParams(BvTheme.dp(44), BvTheme.dp(44), Gravity.BOTTOM or Gravity.END).apply {
                marginEnd = BvTheme.dp(14)
                bottomMargin = BvTheme.dp(14)
            },
        )
        composerScrimHost = ComposerScrimHost(
            context = context,
            hostRootProvider = { hostRootForToast ?: this },
            originalParent = composerHomeParent,
            composerBar = composerBar,
            originalBottomMarginProvider = { 0 },
            onDismissRequested = {
                composerBar.dismissOverlays(clearEmptyReplyTarget = true, forceClearReplyTarget = true)
                if (darkGlassOverride) collapseComposer(animated = true)
            },
        )
        mainWrap.addView(contentOverlay, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))

        addView(mainWrap, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        detailSlot.visibility = GONE
        addView(detailSlot, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        AccountSession.addMainListener(this)
        applyTheme()
    }

    override fun onMainAccountChanged(snapshot: AccountsSnapshot) {
        if (limited && AccountSession.isMainLoggedIn() && oid > 0L) {
            loadPage(reset = true)
        } else {
            adapter.notifyDataSetChanged()
        }
    }

    fun clearForSwitch() {
        ++gen
        oid = 0L
        upperMid = 0L
        loading = false
        loadFailed = false
        failureMessage = ""
        hasMore = false
        limited = false
        consecutiveShortPages = 0
        lastPrefetchRange = IntRange.EMPTY
        items.clear()
        closeReplyDetail()
        adapter.notifyDataSetChanged()
        onVerticalScrollReset?.invoke()
        stateOverlay.showLoading("正在加载评论…")
    }

    fun load(oid: Long, upperMid: Long, replyType: Int = 1) {
        if (oid <= 0L) return
        this.oid = oid
        this.upperMid = upperMid
        this.replyType = replyType
        composerBar.bindTarget(oid, replyType, 0L, 0L)
        closeReplyDetail()
        loadPage(reset = true)
    }

    fun updateUpperMid(mid: Long) {
        if (mid <= 0L || this.upperMid == mid) return
        this.upperMid = mid
        for (i in items.indices) {
            val cur = items[i]
            val curUp = cur.mid == mid
            var previewChanged = false
            val nextPreviews = if (cur.previews.isEmpty()) {
                cur.previews
            } else {
                cur.previews.map { prev ->
                    val prevUp = prev.mid == mid
                    if (prev.isUp != prevUp) {
                        previewChanged = true
                        prev.copy(isUp = prevUp)
                    } else {
                        prev
                    }
                }
            }
            if (cur.isUp != curUp || previewChanged) {
                items[i] = cur.copy(isUp = curUp, previews = nextPreviews)
                adapter.notifyItemChanged(activeHeaderCount + i)
            }
        }
    }

    fun isComposerActive(): Boolean =
        activeDetail?.isComposerActive() == true || composerBar.isComposerActive() || (darkGlassOverride && composerExpanded)

    fun dismissComposerIfActive(forceClearReplyTarget: Boolean = true): Boolean {
        val detail = activeDetail
        if (detail != null && detail.isComposerActive()) {
            return detail.dismissComposerIfActive(forceClearReplyTarget)
        }
        if (composerBar.isComposerActive() || (darkGlassOverride && composerExpanded)) {
            composerBar.dismissOverlays(clearEmptyReplyTarget = true, forceClearReplyTarget = forceClearReplyTarget)
            if (darkGlassOverride) collapseComposer(animated = true)
            return true
        }
        return false
    }

    fun isScrolledToTop(): Boolean = activeDetail?.isScrolledToTop() ?: !recycler.canScrollVertically(-1)

    fun canScrollUp(): Boolean = recycler.canScrollVertically(-1)

    fun scrollToTop() {
        layoutManager.scrollToPositionWithOffset(0, 0)
        onVerticalScrollReset?.invoke()
    }

    fun onBackPressed(): Boolean {
        if (activeDetail != null) {
            if (activeDetail?.dismissComposerIfActive(forceClearReplyTarget = true) == true) {
                return true
            }
            closeReplyDetail()
            return true
        }
        if (composerBar.isComposerActive()) {
            composerBar.dismissOverlays(clearEmptyReplyTarget = true, forceClearReplyTarget = true)
            return true
        }
        return false
    }

    fun setDeferBindGate(gate: CompletableDeferred<Unit>?) {
        deferBindGate = gate
    }

    private fun updateComposerScrimVisibility(active: Boolean) {
        if (::composerScrimHost.isInitialized) {
            composerScrimHost.setActive(active)
        }
    }

    private fun toggleMode() {
        switchMode(if (mode == 3) 2 else 3)
    }

    private fun switchMode(targetMode: Int) {
        if (mode == targetMode) return
        val previousMode = mode
        mode = targetMode
        updateModeTabs(animated = true)
        loadPage(reset = true, fromModeSwitch = true, previousMode = previousMode)
    }

    private fun restoreVisibleCommentsAlpha() {
        for (i in 0 until recycler.childCount) {
            val child = recycler.getChildAt(i) ?: continue
            child.animate().cancel()
            child.alpha = 1f
            child.translationY = 0f
        }
    }

    private fun animateBatchCommentReveal() {
        if (BvTheme.reduceMotion) {
            restoreVisibleCommentsAlpha()
            return
        }
        val slidePx = BvTheme.dpF(6f)
        OneShotPreDrawListener.add(recycler) {
            for (i in 0 until recycler.childCount) {
                val child = recycler.getChildAt(i) ?: continue
                val pos = recycler.getChildAdapterPosition(child)
                if (pos >= activeHeaderCount && pos < activeHeaderCount + items.size) {
                    child.animate().cancel()
                    child.alpha = 0f
                    child.translationY = slidePx
                    child.animate()
                        .alpha(1f)
                        .translationY(0f)
                        .setDuration(160L)
                        .setInterpolator(modeEase)
                        .withEndAction {
                            child.alpha = 1f
                            child.translationY = 0f
                        }
                        .start()
                } else {
                    child.animate().cancel()
                    child.alpha = 1f
                    child.translationY = 0f
                }
            }
        }
    }

    private fun isRetryableCommentError(err: String): Boolean {
        val low = err.lowercase()
        return low.contains("412") ||
            low.contains("403") ||
            low.contains("-352") ||
            low.contains("-412") ||
            low.contains("-403") ||
            low.contains("风控") ||
            low.contains("校验")
    }

    private sealed interface CommentFetchOutcome {
        data object NoMoreUrl : CommentFetchOutcome
        data class Success(val snapJson: String) : CommentFetchOutcome
        data class Failure(val message: String, val fromNetwork: Boolean) : CommentFetchOutcome
    }

    private suspend fun fetchAndIngestPage(
        reqOid: Long,
        reqType: Int,
        reqMode: Int,
        isReset: Boolean,
    ): CommentFetchOutcome {
        if (BvHttpClient.ensureSessionReady().isFailure) {
            BvLogManager.w("CommentsPanel ensureSessionReady failed before load oid=$reqOid type=$reqType mode=$reqMode")
        }
        val url = BiliCore.commentListUrlFor(reqOid, reqType, reqMode)
        if (url.isNullOrBlank()) return CommentFetchOutcome.NoMoreUrl

        suspend fun attempt(targetUrl: String): CommentFetchOutcome {
            val body = BvHttpClient.rawGet(targetUrl, accountSlot = -1).getOrElse { ex ->
                val rawErr = ex.message ?: "网络异常"
                return CommentFetchOutcome.Failure("评论加载失败：$rawErr", fromNetwork = true)
            }
            val snapJson = BiliCore.commentListIngestFor(reqOid, reqType, reqMode, body)
            if (snapJson == null) {
                val parseErr = BiliCore.lastError().ifBlank { "评论解析失败" }
                return CommentFetchOutcome.Failure(parseErr, fromNetwork = false)
            }
            return CommentFetchOutcome.Success(snapJson)
        }

        val first = attempt(url)
        if (first is CommentFetchOutcome.Success) return first
        val firstErr = (first as CommentFetchOutcome.Failure).message
        if (!isRetryableCommentError(firstErr)) return first

        BvLogManager.w("CommentsPanel refreshing session after retryable error oid=$reqOid type=$reqType mode=$reqMode err=$firstErr")
        BvHttpClient.refreshSession()
        val retryUrl = BiliCore.commentListUrlFor(reqOid, reqType, reqMode)
        val second = if (!retryUrl.isNullOrBlank()) attempt(retryUrl) else first
        if (second is CommentFetchOutcome.Success) return second

        val secondErr = (second as CommentFetchOutcome.Failure).message
        val usedWbi = (retryUrl ?: url).contains("/x/v2/reply/wbi/main")
        if (isReset && usedWbi && isRetryableCommentError(secondErr)) {
            val legacyUrl =
                "https://api.bilibili.com/x/v2/reply/main?type=$reqType&oid=$reqOid&mode=$reqMode&next=0&plat=1&web_location=1315875&pagination_str=%7B%22offset%22%3A%22%22%7D"
            BvLogManager.w("CommentsPanel trying legacy reply/main fallback oid=$reqOid type=$reqType mode=$reqMode")
            val fallback = attempt(legacyUrl)
            if (fallback is CommentFetchOutcome.Success) return fallback
        }
        return second
    }

    private fun loadPage(
        reset: Boolean,
        fromModeSwitch: Boolean = false,
        previousMode: Int = mode,
    ) {
        if (oid <= 0L || (!reset && (loading || !hasMore || limited))) return
        val reqOid = oid
        val reqType = replyType
        val reqMode = mode
        loading = true
        loadFailed = false
        failureMessage = ""
        val currentGen = ++gen

        if (reset) {
            lastPrefetchRange = IntRange.EMPTY
            hasMore = false
            limited = false
            consecutiveShortPages = 0
            BiliCore.commentListResetWithType(reqOid, reqType, reqMode, upperMid)
            if (fromModeSwitch && items.isNotEmpty()) {
                stateOverlay.hideAll()
            } else {
                items.clear()
                adapter.notifyDataSetChanged()
                onVerticalScrollReset?.invoke()
                stateOverlay.showLoading("正在加载评论…")
            }
        } else if (items.isNotEmpty()) {
            adapter.notifyItemChanged(activeHeaderCount + items.size)
        }

        scope.launch {
            val outcome = fetchAndIngestPage(reqOid, reqType, reqMode, reset)
            if (currentGen != gen) return@launch

            when (outcome) {
                is CommentFetchOutcome.NoMoreUrl -> {
                    loading = false
                    restoreVisibleCommentsAlpha()
                    if (items.isEmpty()) stateOverlay.hideAll()
                    else adapter.notifyItemChanged(activeHeaderCount + items.size)
                    return@launch
                }
                is CommentFetchOutcome.Failure -> {
                    loading = false
                    restoreVisibleCommentsAlpha()
                    loadFailed = true
                    failureMessage = outcome.message
                    BvLogManager.w("CommentsPanel load failed: oid=$reqOid type=$reqType mode=$reqMode err=$failureMessage")
                    if (fromModeSwitch && items.isNotEmpty()) {
                        mode = previousMode
                        updateModeTabs(animated = true)
                        BvComponents.showToast(hostRootForToast ?: this@CommentsPanel, "切换排序失败，请稍后重试")
                    } else if (items.isEmpty()) {
                        val uiMsg = if (outcome.fromNetwork) "评论加载失败" else failureMessage.ifBlank { "评论加载失败" }
                        stateOverlay.showMessage(uiMsg, "重试") { loadPage(true) }
                    } else {
                        adapter.notifyItemChanged(activeHeaderCount + items.size)
                    }
                    return@launch
                }
                is CommentFetchOutcome.Success -> {
                    val snap = BiliModels.parseCommentList(outcome.snapJson)
                    val gate = deferBindGate
                    if (gate != null && !gate.isCompleted) {
                        gate.await()
                    }
                    if (currentGen != gen) return@launch

                    loading = false
                    totalCount = snap.totalCount
                    hasMore = snap.hasMore
                    limited = snap.limited
                    val oldSize = items.size
                    val prefixMatch = !reset &&
                        oldSize > 0 &&
                        snap.items.size >= oldSize &&
                        (0 until oldSize).all { items[it].rpid == snap.items[it].rpid }
                    if (prefixMatch) {
                        val added = snap.items.subList(oldSize, snap.items.size)
                        if (added.isNotEmpty()) {
                            items.addAll(added)
                            adapter.notifyItemRangeInserted(activeHeaderCount + oldSize, added.size)
                            adapter.notifyItemChanged(activeHeaderCount + items.size)
                        } else {
                            adapter.notifyItemChanged(activeHeaderCount + items.size)
                        }
                    } else if (reset && fromModeSwitch && activeHeaderCount > 0) {
                        val oldTail = (adapter.itemCount - activeHeaderCount).coerceAtLeast(0)
                        items.clear()
                        items.addAll(snap.items)
                        val newTail = (adapter.itemCount - activeHeaderCount).coerceAtLeast(0)
                        if (oldTail > 0) adapter.notifyItemRangeRemoved(activeHeaderCount, oldTail)
                        if (newTail > 0) adapter.notifyItemRangeInserted(activeHeaderCount, newTail)
                        animateBatchCommentReveal()
                    } else {
                        items.clear()
                        items.addAll(snap.items)
                        adapter.notifyDataSetChanged()
                        if (reset) {
                            animateBatchCommentReveal()
                        }
                    }
                    post {
                        BvGlassBackdropCoordinator.notifyScrollIdle()
                        onVerticalScrollIdle?.invoke()
                    }

                    if (reset) {
                        items.take(6).forEach { item ->
                            if (item.avatar.isNotBlank()) {
                                BvImageLoader.prefetchAvatar(context, item.avatar)
                            }
                        }
                        val thumbPx = BvTheme.dp(82)
                        val radPx = BvTheme.dpF(BvTheme.Radius.CONTROL)
                        items.asSequence()
                            .flatMap { it.pictures.asSequence() }
                            .take(4)
                            .forEach { pic ->
                                BvImageLoader.prefetchCommentThumb(context, pic.url, thumbPx, radPx)
                            }
                    }

                    countView.text = if (totalCount > 0) BvComponents.formatCount(totalCount.toLong()) else ""
                    syncScrollableHeaders()
                    onCountUpdated(totalCount)

                    if (items.isEmpty()) {
                        stateOverlay.showMessage("还没有评论", null)
                    } else {
                        stateOverlay.hideAll()
                    }

                    if (items.size < 20 && hasMore && !limited && consecutiveShortPages < 3) {
                        consecutiveShortPages++
                        loadPage(reset = false)
                    }
                }
            }
        }
    }

    private fun openReplyDetail(root: CommentItem, highlightRpid: Long) {
        val toastHost = hostRootForToast ?: this
        val detail = CommentDetailPanel(
            context = context,
            oid = oid,
            replyType = replyType,
            upperMid = upperMid,
            initialRoot = root,
            highlightRpid = highlightRpid,
            onClose = {
                if (onPushReplyPanel != null) {
                    onPopReplyPanel?.invoke()
                } else {
                    closeReplyDetail()
                }
            },
            onSearchWord = onSearchWord,
            onAuthorTap = onAuthorTap,
            hostRootForToast = toastHost,
            onRootDeleted = { deletedRpid ->
                val idx = items.indexOfFirst { it.rpid == deletedRpid }
                if (idx >= 0) {
                    items.removeAt(idx)
                    adapter.notifyDataSetChanged()
                }
            },
            onClickJumpUrl = { url -> onOpenUrl?.invoke(url) },
            onClickImages = { urls, idx ->
                val imgHost = imageViewerHostProvider?.invoke() ?: toastHost
                ImageViewerOverlay.show(
                    host = imgHost,
                    urls = urls,
                    startIndex = idx,
                    embeddedInPanel = isInlineImageViewer?.invoke() ?: false,
                )
            },
            initialInsideSurfaceCard = insideSurfaceCard,
            initialDarkGlassOverride = darkGlassOverride,
            initialUseWallpaperBackdrop = useWallpaperBackdrop,
            onTimestampSeek = onTimestampSeek,
            videoDurationSecProvider = videoDurationSecProvider,
        )
        if (onPushReplyPanel != null) {
            onPushReplyPanel.invoke(detail)
            return
        }
        detailSlot.removeAllViews()
        activeDetail = detail
        detailSlot.addView(detail, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        detailSlot.visibility = VISIBLE
        if (!BvTheme.reduceMotion && detailSlot.width > 0) {
            detailSlot.translationX = detailSlot.width.toFloat()
            detailSlot.animate().translationX(0f).setDuration(BvTheme.Motion.PANEL_MS).start()
        } else {
            detailSlot.translationX = 0f
        }
    }

    private fun closeReplyDetail() {
        val cur = activeDetail ?: return
        activeDetail = null
        cur.onPanelDismissInputs()
        if (!BvTheme.reduceMotion && detailSlot.width > 0) {
            detailSlot.animate()
                .translationX(detailSlot.width.toFloat())
                .setDuration(BvTheme.Motion.PANEL_MS)
                .withEndAction {
                    detailSlot.visibility = GONE
                    detailSlot.removeAllViews()
                    detailSlot.translationX = 0f
                }
                .start()
        } else {
            detailSlot.visibility = GONE
            detailSlot.removeAllViews()
        }
        cur.let {}
    }

    fun setUseWallpaperBackdrop(enabled: Boolean) {
        if (useWallpaperBackdrop == enabled) return
        useWallpaperBackdrop = enabled
        val wallBackdrop = enabled && !darkGlassOverride && BvBackgroundManager.hasWallpaper()
        bottomBlurLayout.apply {
            useHostGlassBackdrop = darkGlassOverride
            useSolidThemeBackdrop = !wallBackdrop && !darkGlassOverride
            solidBackdropColorRole = when {
                darkGlassOverride -> ColorRole.PlayerMenuScrimOpaque
                insideSurfaceCard && !wallBackdrop -> ColorRole.Surface
                else -> ColorRole.Background
            }
            setBottomExternalVisibilityAlpha(1f)
            invalidateBackdropAndBlur()
        }
        composerBar.setUseSolidBackdrop(!enabled)
        fullscreenComposerFab.setUseSolidBackdrop(!enabled)
        activeDetail?.setUseWallpaperBackdrop(enabled)
    }

    fun invalidateBottomBlur() {
        bottomBlurLayout.invalidateBackdropAndBlur()
    }

    fun setInsideSurfaceCard(inside: Boolean) {
        if (insideSurfaceCard == inside) return
        insideSurfaceCard = inside
        applyTheme()
    }

    fun setCompactMode(compact: Boolean) {
        if (compactMode == compact) return
        compactMode = compact
        headerWrap.visibility = if (compact || scrollableHeaderMode) GONE else VISIBLE
        adapter.notifyDataSetChanged()
    }

    fun setDynamicCommentCount(commentCount: Long) {
        val c = commentCount.coerceAtLeast(0L)
        if (dynamicCommentCount == c) return
        dynamicCommentCount = c
        syncScrollableHeaders(animatedIndicator = false)
    }

    fun setScrollableHeaderMode(enabled: Boolean) {
        if (scrollableHeaderMode == enabled) return
        scrollableHeaderMode = enabled
        headerWrap.visibility = if (enabled || compactMode) GONE else VISIBLE
        if (enabled) {
            stateOverlay.setPadding(BvTheme.dp(24), BvTheme.dp(64), BvTheme.dp(24), BvTheme.dp(24))
        } else {
            stateOverlay.setPadding(BvTheme.dp(24), BvTheme.dp(24), BvTheme.dp(24), BvTheme.dp(24))
        }
        adapter.notifyDataSetChanged()
    }

    private fun syncScrollableHeaders(animatedIndicator: Boolean = false) {
        for (i in 0 until recycler.childCount) {
            val child = recycler.getChildAt(i)
            val holder = recycler.getChildViewHolder(child)
            (holder as? ScrollableHeaderHolder)?.bindHeader(animatedIndicator)
            (holder as? CompactHeaderHolder)?.bindHeader(animatedIndicator)
        }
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
        val orbMode = darkGlassOverride && externalComposerContainer == null
        val targetBottomPad = if (orbMode) BvTheme.dp(24) else BvTheme.dp(76)
        if (recycler.paddingBottom != targetBottomPad) {
            recycler.setPadding(0, 0, 0, targetBottomPad)
        }
        bottomBlurLayout.minBottomZoneHeightPx = if (orbMode) BvTheme.dp(44) else BvTheme.dp(96)
        (floatingCollapsePill.layoutParams as? LayoutParams)?.let { lp ->
            val targetPillMargin = if (orbMode) BvTheme.dp(18) else BvTheme.dp(74)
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
                        .setInterpolator(modeEase)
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
                    .setInterpolator(modeEase)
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
                        .setInterpolator(modeEase)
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
                    .setInterpolator(modeEase)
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

    private fun themedColor(role: ColorRole): Int =
        if (darkGlassOverride) BvTheme.color(role, dark = true) else BvTheme.color(role)

    private fun createSortToggleButton(ctx: Context): Triple<LinearLayout, ImageView, TextView> {
        val icon = BvComponents.createIconView(ctx, R.drawable.ic_sort_bars_14, 13, ColorRole.TextSecondary)
        val label = TextView(ctx).apply {
            maxLines = 1
        }
        val btn = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = BvTheme.dp(32)
            setPadding(BvTheme.dp(8), BvTheme.dp(4), BvTheme.dp(4), BvTheme.dp(4))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { toggleMode() }
            addView(icon, LinearLayout.LayoutParams(BvTheme.dp(13), BvTheme.dp(13)).apply {
                marginEnd = BvTheme.dp(4)
            })
            addView(label, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        }
        return Triple(btn, icon, label)
    }

    private fun bindSortToggleButton(icon: ImageView, label: TextView, animated: Boolean) {
        val targetText = if (mode == 3) "按最热" else "按最新"
        BvTheme.applyText(label, TextRole.Meta, ColorRole.TextSecondary, darkOverride = darkGlassOverride)
        BvComponents.tintIcon(icon, ColorRole.TextSecondary, darkOverride = darkGlassOverride)
        if (animated && !BvTheme.reduceMotion && label.text.isNotEmpty() && label.text.toString() != targetText) {
            label.animate().cancel()
            label.animate()
                .alpha(0.35f)
                .setDuration(80L)
                .withEndAction {
                    label.text = targetText
                    label.animate()
                        .alpha(1f)
                        .setDuration(120L)
                        .setInterpolator(modeEase)
                        .withEndAction { label.alpha = 1f }
                        .start()
                }
                .start()
        } else {
            label.animate().cancel()
            label.alpha = 1f
            label.text = targetText
        }
    }

    private fun updateModeTabs(animated: Boolean = false) {
        bindSortToggleButton(fixedSortIcon, fixedSortLabel, animated = animated)
        syncScrollableHeaders(animatedIndicator = animated)
    }

    fun applyTheme() {
        floatingCollapsePill.setDarkGlassOverride(darkGlassOverride)
        floatingCollapsePill.applyTheme()
        val containerBg = when {
            darkGlassOverride || insideSurfaceCard -> Color.TRANSPARENT
            else -> themedColor(ColorRole.Background)
        }
        setBackgroundColor(containerBg)
        detailSlot.setBackgroundColor(if (darkGlassOverride) Color.TRANSPARENT else if (insideSurfaceCard) themedColor(ColorRole.Surface) else themedColor(ColorRole.Background))
        if (::composerScrimHost.isInitialized) {
            composerScrimHost.applyTheme(darkGlassOverride)
        }
        BvTheme.applyText(headingView, TextRole.CommentHeading, ColorRole.TextPrimary)
        headingView.setTextColor(themedColor(ColorRole.TextPrimary))
        BvTheme.applyText(countView, TextRole.DetailMeta, ColorRole.TextTertiary, monospacedDigits = true)
        countView.setTextColor(themedColor(ColorRole.TextTertiary))
        stateOverlay.setDarkGlassOverride(darkGlassOverride)
        stateOverlay.applyTheme()
        val wallBackdrop = useWallpaperBackdrop && !darkGlassOverride && BvBackgroundManager.hasWallpaper()
        bottomBlurLayout.apply {
            useHostGlassBackdrop = darkGlassOverride
            useSolidThemeBackdrop = !wallBackdrop && !darkGlassOverride
            solidBackdropColorRole = when {
                darkGlassOverride -> ColorRole.PlayerMenuScrimOpaque
                insideSurfaceCard && !wallBackdrop -> ColorRole.Surface
                else -> ColorRole.Background
            }
            setBottomExternalVisibilityAlpha(1f)
            invalidateBackdropAndBlur()
        }
        updateModeTabs(animated = false)
        if (::composerBar.isInitialized) {
            composerBar.setDarkGlassOverride(darkGlassOverride)
            composerBar.setUseSolidBackdrop(!useWallpaperBackdrop)
            composerBar.applyTheme()
            fullscreenComposerFab.setDarkGlassOverride(darkGlassOverride)
            fullscreenComposerFab.setUseSolidBackdrop(!useWallpaperBackdrop)
            fullscreenComposerFab.applyTheme()
            syncComposerOrbMode(animated = false)
        }
        activeDetail?.apply {
            setDarkGlassOverride(darkGlassOverride)
            applyTheme()
        }
        for (i in 0 until recycler.childCount) {
            val child = recycler.getChildAt(i)
            val holder = recycler.getChildViewHolder(child)
            (holder as? CompactHeaderHolder)?.bindHeader(animated = false)
            (holder as? ScrollableHeaderHolder)?.bindHeader(animated = false)
            (child as? CommentItemView)?.apply {
                setInsideSurfaceCard(insideSurfaceCard)
                setDarkGlassOverride(darkGlassOverride)
                applyTheme()
            }
        }
        recycler.recycledViewPool.clear()
    }

    private fun prefetchCommentAvatars(range: IntRange) {
        if (range.isEmpty() || range == lastPrefetchRange) return
        lastPrefetchRange = range
        for (pos in range) {
            val dataPos = pos - activeHeaderCount
            if (dataPos in items.indices) {
                val avatar = items[dataPos].avatar
                if (avatar.isNotBlank()) {
                    BvImageLoader.prefetchAvatar(context, avatar)
                }
            }
        }
    }

    override fun panelUniqueKey(): String = "comments:$oid:$replyType"
    override fun onPanelThemeChanged() = applyTheme()
    override fun onPanelDismissInputs() {
        composerBar.dismissOverlays(clearEmptyReplyTarget = true)
        activeDetail?.onPanelDismissInputs()
    }
    override fun onPanelTeardown() {
        AccountSession.removeMainListener(this)
        fixedSortLabel.animate().cancel()
        composerBar.dismissOverlays(clearEmptyReplyTarget = true)
        if (::composerScrimHost.isInitialized) {
            composerScrimHost.detachImmediately()
        }
        if (externalComposerContainer != null) {
            externalComposerContainer.removeView(composerBar)
            externalComposerContainer.removeView(fullscreenComposerFab)
        }
        activeDetail?.onPanelDismissInputs()
        activeDetail?.onPanelTeardown()
        scope.cancel()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (!scope.isActive) {
            scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        }
        AccountSession.addMainListener(this)
    }

    override fun onDetachedFromWindow() {
        // Keep `scope` alive across temporary reparenting into VideoDetailPage's fullscreen drawer;
        // true destruction runs in `onPanelTeardown()`.
        AccountSession.removeMainListener(this)
        super.onDetachedFromWindow()
    }

    private inner class FooterHolder(val box: LinearLayout) : RecyclerView.ViewHolder(box) {
        val spinner = BvLoadingSpinnerView(box.context)
        val label = TextView(box.context)
        val actionBtn = TextView(box.context)

        init {
            box.apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER
                setPadding(BvTheme.dp(16), BvTheme.dp(16), BvTheme.dp(16), BvTheme.dp(24))
                layoutParams = RecyclerView.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)
            }
            box.addView(spinner, LinearLayout.LayoutParams(BvTheme.dp(20), BvTheme.dp(20)).apply {
                bottomMargin = BvTheme.dp(6)
            })
            label.gravity = Gravity.CENTER
            box.addView(label, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
            actionBtn.apply {
                gravity = Gravity.CENTER
                minimumHeight = BvTheme.dp(32)
                setPadding(BvTheme.dp(18), BvTheme.dp(6), BvTheme.dp(18), BvTheme.dp(6))
                BvComponents.applyPressFeedback(this)
            }
            box.addView(actionBtn, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = BvTheme.dp(10)
            })
        }

        fun bindFooter() {
            BvTheme.applyText(label, TextRole.Meta, ColorRole.TextSecondary, darkOverride = darkGlassOverride)
            when {
                limited && !AccountSession.isMainLoggedIn() -> {
                    spinner.visibility = GONE
                    label.visibility = VISIBLE
                    label.text = if (totalCount > items.size) {
                        "登录后查看全部 ${BvComponents.formatCount(totalCount.toLong())} 条评论"
                    } else {
                        "登录后查看更多评论"
                    }
                    actionBtn.visibility = VISIBLE
                    actionBtn.text = "扫码登录"
                    BvTheme.applyText(actionBtn, TextRole.Button, ColorRole.OnAccent)
                    actionBtn.background = BvComponents.roundedBg(ColorRole.Accent, 16f, darkOverride = darkGlassOverride)
                    actionBtn.setOnClickListener {
                        QrLoginDialog(context, AccountSession.snapshot().mainSlot).show()
                    }
                }
                limited -> {
                    spinner.visibility = GONE
                    label.visibility = VISIBLE
                    label.text = "暂时没有更多评论"
                    actionBtn.visibility = GONE
                }
                loadFailed -> {
                    spinner.visibility = GONE
                    label.visibility = VISIBLE
                    label.text = failureMessage.ifBlank { "评论加载失败" }
                    actionBtn.visibility = VISIBLE
                    actionBtn.text = "重试"
                    BvTheme.applyText(actionBtn, TextRole.Button, ColorRole.TextPrimary, darkOverride = darkGlassOverride)
                    actionBtn.background = BvComponents.roundedBg(ColorRole.ControlFill, 16f, ColorRole.CardBorder, darkOverride = darkGlassOverride)
                    actionBtn.setOnClickListener { loadPage(reset = false) }
                }
                loading -> {
                    spinner.visibility = GONE
                    label.visibility = GONE
                    actionBtn.visibility = GONE
                }
                !hasMore -> {
                    spinner.visibility = GONE
                    label.visibility = VISIBLE
                    label.text = "没有更多评论了"
                    actionBtn.visibility = GONE
                }
                else -> {
                    spinner.visibility = GONE
                    label.visibility = GONE
                    actionBtn.visibility = GONE
                }
            }
        }
    }

    private inner class CompactHeaderHolder(val row: LinearLayout) : RecyclerView.ViewHolder(row) {
        private val sortLabel = TextView(row.context)
        private val sortBtn: LinearLayout
        private val sortIcon: ImageView
        private val sortModeLabel: TextView

        init {
            row.apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(BvTheme.dp(16), 0, BvTheme.dp(12), 0)
                layoutParams = RecyclerView.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(34))
            }
            val toggle = createSortToggleButton(row.context)
            sortBtn = toggle.first
            sortIcon = toggle.second
            sortModeLabel = toggle.third
            row.addView(sortLabel, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            row.addView(sortBtn, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(32)))
        }

        fun bindHeader(animated: Boolean = false) {
            sortLabel.text = if (mode == 3) "热门评论" else "最新评论"
            BvTheme.applyText(sortLabel, TextRole.Meta, ColorRole.TextSecondary, darkOverride = darkGlassOverride)
            bindSortToggleButton(sortIcon, sortModeLabel, animated = animated)
        }
    }

    private inner class ScrollableHeaderHolder(val row: LinearLayout) : RecyclerView.ViewHolder(row) {
        private val commentSummaryLabel = TextView(row.context)
        private val sortBtn: LinearLayout
        private val sortIcon: ImageView
        private val sortModeLabel: TextView

        init {
            row.apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(BvTheme.dp(18), BvTheme.dp(4), BvTheme.dp(14), 0)
                layoutParams = RecyclerView.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(42))
            }
            commentSummaryLabel.maxLines = 1
            val toggle = createSortToggleButton(row.context)
            sortBtn = toggle.first
            sortIcon = toggle.second
            sortModeLabel = toggle.third
            row.addView(commentSummaryLabel, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            row.addView(sortBtn, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(32)))
        }

        fun bindHeader(animated: Boolean = false) {
            val effCommentCount = maxOf(totalCount.toLong(), dynamicCommentCount)
            commentSummaryLabel.text = if (effCommentCount > 0L) {
                "评论 ${BvComponents.formatCount(effCommentCount)}"
            } else {
                "评论"
            }
            BvTheme.applyText(
                commentSummaryLabel,
                TextRole.CommentTabActive,
                ColorRole.TextPrimary,
                monospacedDigits = true,
                darkOverride = darkGlassOverride,
            )
            bindSortToggleButton(sortIcon, sortModeLabel, animated = animated)
        }
    }

    private inner class CommentsAdapter : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        override fun getItemCount(): Int =
            if (items.isEmpty()) (if (scrollableHeaderMode) 1 else 0) else activeHeaderCount + items.size + 1

        override fun getItemViewType(position: Int): Int = when {
            activeHeaderCount > 0 && position == 0 ->
                if (scrollableHeaderMode) VIEW_TYPE_SCROLLABLE_HEADER else VIEW_TYPE_COMPACT_HEADER
            position >= activeHeaderCount + items.size -> VIEW_TYPE_FOOTER
            else -> VIEW_TYPE_COMMENT
        }

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            if (viewType == VIEW_TYPE_SCROLLABLE_HEADER) {
                return ScrollableHeaderHolder(LinearLayout(parent.context))
            }
            if (viewType == VIEW_TYPE_COMPACT_HEADER) {
                return CompactHeaderHolder(LinearLayout(parent.context))
            }
            if (viewType == VIEW_TYPE_FOOTER) {
                return FooterHolder(LinearLayout(parent.context))
            }
            val row = CommentItemView(parent.context, isReplyDetailRow = false)
            row.layoutParams = RecyclerView.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)
            return object : RecyclerView.ViewHolder(row) {}
        }

        override fun onViewAttachedToWindow(holder: RecyclerView.ViewHolder) {
            super.onViewAttachedToWindow(holder)
            holder.itemView.animate().cancel()
            holder.itemView.alpha = 1f
            holder.itemView.translationY = 0f
            (holder as? ScrollableHeaderHolder)?.bindHeader(animated = false)
            (holder as? CompactHeaderHolder)?.bindHeader(animated = false)
            (holder.itemView as? CommentItemView)?.apply {
                setInsideSurfaceCard(insideSurfaceCard)
                setDarkGlassOverride(darkGlassOverride)
                applyThemeIfNeeded()
            }
        }

        private val sharedOpenReplies: (CommentItem, Long) -> Unit = { root, rpid -> openReplyDetail(root, rpid) }
        private val sharedClickJumpUrl: (String) -> Unit = { url -> onOpenUrl?.invoke(url) }
        private val sharedClickImages: (List<String>, Int) -> Unit = { urls, idx ->
            val toastHost = hostRootForToast ?: this@CommentsPanel
            val imgHost = imageViewerHostProvider?.invoke() ?: toastHost
            ImageViewerOverlay.show(
                host = imgHost,
                urls = urls,
                startIndex = idx,
                embeddedInPanel = isInlineImageViewer?.invoke() ?: false,
            )
        }
        private val sharedLikeTap: (CommentItem) -> Unit = { target ->
            val toastHost = hostRootForToast ?: this@CommentsPanel
            scope.launch {
                val updated = CommentMutations.toggleLike(context, toastHost, oid, replyType, target) ?: return@launch
                val idx = items.indexOfFirst { it.rpid == target.rpid }
                if (idx >= 0) {
                    items[idx] = updated
                    notifyItemChanged(activeHeaderCount + idx)
                }
            }
        }
        private val sharedHateTap: (CommentItem) -> Unit = { target ->
            val toastHost = hostRootForToast ?: this@CommentsPanel
            scope.launch {
                val updated = CommentMutations.toggleHate(context, toastHost, oid, replyType, target) ?: return@launch
                val idx = items.indexOfFirst { it.rpid == target.rpid }
                if (idx >= 0) {
                    items[idx] = updated
                    notifyItemChanged(activeHeaderCount + idx)
                }
            }
        }
        private val sharedReplyTap: (CommentItem) -> Unit = { target ->
            if (darkGlassOverride) expandComposer(focusKeyboard = false)
            composerBar.setReplyTarget(target.rpid, target.rpid, target.uname)
        }
        private val sharedDeleteTap: (CommentItem) -> Unit = { target ->
            val toastHost = hostRootForToast ?: this@CommentsPanel
            CommentMutations.confirmDeleteOwnComment(context, target) { ownerSlot ->
                scope.launch {
                    if (CommentMutations.executeDelete(toastHost, ownerSlot, oid, replyType, target.rpid)) {
                        val idx = items.indexOfFirst { it.rpid == target.rpid }
                        if (idx >= 0) {
                            items.removeAt(idx)
                            notifyDataSetChanged()
                        }
                    }
                }
            }
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
            holder.itemView.animate().cancel()
            holder.itemView.alpha = 1f
            holder.itemView.translationY = 0f
            val viewType = getItemViewType(position)
            if (viewType == VIEW_TYPE_SCROLLABLE_HEADER) {
                (holder as ScrollableHeaderHolder).bindHeader(animated = false)
                return
            }
            if (viewType == VIEW_TYPE_COMPACT_HEADER) {
                (holder as CompactHeaderHolder).bindHeader(animated = false)
                return
            }
            if (viewType == VIEW_TYPE_FOOTER) {
                (holder as FooterHolder).bindFooter()
                return
            }
            val dataPos = position - activeHeaderCount
            if (dataPos !in items.indices) return
            val view = holder.itemView as CommentItemView
            view.onExpandStateChanged = {
                recycler.post { floatingCollapsePill.syncForRecyclerView(recycler, bottomClearancePx = BvTheme.dp(82)) }
            }
            view.setInsideSurfaceCard(insideSurfaceCard)
            view.setDarkGlassOverride(darkGlassOverride)
            view.bind(
                item = items[dataPos],
                highlighted = false,
                onOpenReplies = sharedOpenReplies,
                onClickSearchWord = onSearchWord,
                onAuthorTap = onAuthorTap,
                onClickJumpUrl = sharedClickJumpUrl,
                onClickImages = sharedClickImages,
                onLikeTap = sharedLikeTap,
                onHateTap = sharedHateTap,
                onReplyTap = sharedReplyTap,
                onDeleteTap = sharedDeleteTap,
                videoDurationSec = videoDurationSecProvider?.invoke() ?: 0L,
                onTimestampTap = onTimestampSeek,
                metaScope = scope,
            )
        }
    }
}
