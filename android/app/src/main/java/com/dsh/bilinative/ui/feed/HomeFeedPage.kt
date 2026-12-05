package com.dsh.bilinative.ui.feed

import android.content.Context
import android.content.SharedPreferences
import android.graphics.Color
import android.graphics.Rect
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import com.dsh.bilinative.ui.common.BvLoadingSpinnerView
import android.widget.TextView
import androidx.recyclerview.widget.GridLayoutManager
import androidx.recyclerview.widget.RecyclerView
import androidx.swiperefreshlayout.widget.SwipeRefreshLayout
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.BvPopularIndexCache
import com.dsh.bilinative.core.VideoCardItem
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.net.BvNetworkMonitor
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvGlassBackdropCoordinator
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.ProgressiveTopBlurLayout
import com.dsh.bilinative.ui.common.StateOverlayView
import com.dsh.bilinative.ui.player.BvPlaybackSettings
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONArray
import java.lang.ref.WeakReference

/**
 * Shared Recommend (`FEED_RECOMMEND`) and Popular (`FEED_POPULAR`) feed page.
 * Matches iOS `BNHomeViewController` + `BNVideoGridLayout` 1:1:
 * - Breakpoints: <340dp -> 1 col, <620dp -> 2 cols, <880dp -> 3 cols, >=880dp -> 4 cols
 * - Insets: 24dp wide (>=420dp), 16dp compact; 16dp col gap, 24dp row gap
 * - 8 skeleton cards on cold load, <24 items auto-preload page 2, 56dp load-more footer
 * - Local 300-item FIFO "不感兴趣" persistence (no unsigned POST) + single-active overlay
 * - Popular Top-100 BvPopularIndexCache update, auto-refresh, and network-recovery auto-retry
 */
class HomeFeedPage(
    context: Context,
    private val feedSource: Int,
    private val sharedPool: RecyclerView.RecycledViewPool,
    private val onOpenVideo: (VideoCardItem) -> Unit,
) : FrameLayout(context), BvNetworkMonitor.Listener {

    companion object {
        private const val PREF_NAME = "biliview_prefs"
        private const val KEY_NOT_INTERESTED = "BNNotInterestedBvidsV1"
        private const val MAX_NOT_INTERESTED = 300
    }

    private var scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val prefs: SharedPreferences = context.applicationContext.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
    private val swipeRefresh = SwipeRefreshLayout(context)
    private val topBlurLayout = ProgressiveTopBlurLayout(context)
    private val recycler = RecyclerView(context)
    private val stateOverlay = StateOverlayView(context)

    private val items = ArrayList<VideoCardItem>()
    private val seenBvids = HashSet<String>()
    private val notInterestedOrder = ArrayList<String>()
    private val notInterestedSet = HashSet<String>()

    private var showSkeleton = false
    private var loading = false
    private var loadingMore = false
    private var hasMore = true
    private var pageIndex = 1
    private var requestGen = 0
    private var footerState = FooterState.HIDDEN
    private var hasLoadedOnce = false
    private var currentCols = 2
    private var expectedCoverW = 0
    private var expectedCoverH = 0
    private var lastPrefetchPos = -1
    private var lastWidthDp = 0
    private var lastBottomDockInsetPx = 0
    private var lastTopInsetPx = 0
    private var lastHorizontalExtraPx = 0
    private var activeDislikeCard: WeakReference<VideoCardView>? = null
    private var networkListenerRegistered = false
    private val gridColumnsListener = BvPlaybackSettings.GridColumnsListener {
        if (lastWidthDp > 0) {
            post {
                if (isAttachedToWindow) {
                    updateGridWidth(lastWidthDp, lastBottomDockInsetPx, lastTopInsetPx, lastHorizontalExtraPx)
                }
            }
        }
    }

    private enum class FooterState { HIDDEN, LOADING, ERROR, END }

    private val adapter = FeedAdapter()
    private val layoutManager = GridLayoutManager(context, currentCols)
    private val spacingDecoration = GridSpacingDecoration()

    init {
        loadNotInterestedFromPrefs()

        recycler.apply {
            setHasFixedSize(true)
            setItemViewCacheSize(12)
            setRecycledViewPool(sharedPool)
            layoutManager = this@HomeFeedPage.layoutManager
            adapter = this@HomeFeedPage.adapter
            addItemDecoration(spacingDecoration)
            itemAnimator = null
            clipToPadding = false
            isVerticalScrollBarEnabled = false
            addOnScrollListener(object : RecyclerView.OnScrollListener() {
                override fun onScrolled(rv: RecyclerView, dx: Int, dy: Int) {
                    BvGlassBackdropCoordinator.notifyContentScrolled(dy)
                    if (showSkeleton || items.isEmpty()) return
                    val lastPos = this@HomeFeedPage.layoutManager.findLastVisibleItemPosition()
                    if (dy >= 0 && lastPos > lastPrefetchPos) {
                        lastPrefetchPos = lastPos
                        prefetchAhead(lastPos + 1)
                    }
                    if (dy > 0 && !loading && !loadingMore && hasMore && footerState != FooterState.ERROR && lastPos >= items.size - 10) {
                        if (rv.isComputingLayout) rv.post { loadMore() } else loadMore()
                    }
                }

                override fun onScrollStateChanged(rv: RecyclerView, newState: Int) {
                    if (newState == RecyclerView.SCROLL_STATE_DRAGGING) {
                        dismissActiveDislikeOverlay(animated = true)
                    } else if (newState == RecyclerView.SCROLL_STATE_IDLE) {
                        BvGlassBackdropCoordinator.notifyScrollIdle()
                    }
                }
            })
        }

        layoutManager.spanSizeLookup = object : GridLayoutManager.SpanSizeLookup() {
            override fun getSpanSize(position: Int): Int {
                return if (!showSkeleton && position >= items.size) currentCols else 1
            }
        }

        swipeRefresh.setOnRefreshListener { refresh() }
        swipeRefresh.setOnChildScrollUpCallback { _, _ -> recycler.canScrollVertically(-1) }
        topBlurLayout.attachRecyclerView(recycler)
        topBlurLayout.addView(recycler, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        swipeRefresh.addView(topBlurLayout, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        addView(swipeRefresh, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        addView(stateOverlay, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        applyTheme()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (!networkListenerRegistered) {
            BvNetworkMonitor.addListener(this)
            networkListenerRegistered = true
        }
        BvPlaybackSettings.addGridColumnsListener(gridColumnsListener)
        if (lastWidthDp > 0) {
            updateGridWidth(lastWidthDp, lastBottomDockInsetPx, lastTopInsetPx, lastHorizontalExtraPx)
        }
    }

    override fun onDetachedFromWindow() {
        super.onDetachedFromWindow()
        if (networkListenerRegistered) {
            BvNetworkMonitor.removeListener(this)
            networkListenerRegistered = false
        }
        BvPlaybackSettings.removeGridColumnsListener(gridColumnsListener)
        dismissActiveDislikeOverlay(animated = false)
        scope.cancel()
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    }

    override fun onVisibilityChanged(changedView: View, visibility: Int) {
        super.onVisibilityChanged(changedView, visibility)
        if (changedView === this && visibility != VISIBLE) {
            dismissActiveDislikeOverlay(animated = false)
        }
    }

    fun refreshIfStaleFromBackground(backgroundElapsedMs: Long) {
        if (feedSource != BiliCore.FEED_RECOMMEND || !hasLoadedOnce || loading) return
        if (!BvPlaybackSettings.autoRefreshHome) return
        if (backgroundElapsedMs >= 10L * 60_000L) {
            refresh()
        }
    }

    override fun onNetworkStateChanged(online: Boolean) {
        if (!online) return
        if (stateOverlay.visibility == VISIBLE && !loading) {
            refresh()
        } else if (footerState == FooterState.ERROR && !loading && !loadingMore && items.isNotEmpty()) {
            loadMore()
        }
    }

    private fun loadNotInterestedFromPrefs() {
        notInterestedOrder.clear()
        notInterestedSet.clear()
        val raw = prefs.getString(KEY_NOT_INTERESTED, null) ?: return
        val arr = runCatching { JSONArray(raw) }.getOrNull() ?: return
        for (i in 0 until arr.length()) {
            val bvid = arr.optString(i).trim()
            if (bvid.isNotEmpty() && notInterestedSet.add(bvid)) {
                notInterestedOrder.add(bvid)
            }
        }
    }

    private fun recordNotInterested(bvid: String) {
        if (bvid.isBlank()) return
        if (notInterestedSet.contains(bvid)) {
            notInterestedOrder.remove(bvid)
        } else {
            notInterestedSet.add(bvid)
        }
        notInterestedOrder.add(bvid)
        while (notInterestedOrder.size > MAX_NOT_INTERESTED) {
            val removed = notInterestedOrder.removeAt(0)
            notInterestedSet.remove(removed)
        }
        val arr = JSONArray()
        for (id in notInterestedOrder) arr.put(id)
        prefs.edit().putString(KEY_NOT_INTERESTED, arr.toString()).apply()
    }

    private fun dismissActiveDislikeOverlay(animated: Boolean) {
        val card = activeDislikeCard?.get()
        activeDislikeCard = null
        if (card != null && card.isNotInterestedOverlayVisible) {
            card.dismissNotInterestedOverlay(animated)
        }
    }

    private fun prefetchAhead(startIdx: Int) {
        if (expectedCoverW <= 0 || expectedCoverH <= 0 || startIdx >= items.size) return
        val end = (startIdx + currentCols * 2).coerceAtMost(items.size)
        for (i in startIdx until end) {
            BvImageLoader.prefetchCover(context, items[i].coverUrl, expectedCoverW, expectedCoverH, 0f)
        }
    }

    fun updateGridWidth(widthDp: Int, bottomDockInsetPx: Int, topInsetPx: Int, horizontalExtraPx: Int = 0) {
        lastWidthDp = widthDp
        lastBottomDockInsetPx = bottomDockInsetPx
        lastTopInsetPx = topInsetPx
        lastHorizontalExtraPx = horizontalExtraPx

        val customCols = BvPlaybackSettings.homeGridColumns
        val cols = if (customCols in 1..2) {
            customCols
        } else {
            when {
                widthDp < 340 -> 1
                widthDp < 620 -> 2
                widthDp < 880 -> 3
                else -> 4
            }
        }
        val edgeDp = if (widthDp < 420) BvTheme.Layout.EDGE_COMPACT else BvTheme.Layout.EDGE_WIDE
        val edgePx = BvTheme.dp(edgeDp) + horizontalExtraPx
        val topPad = if (topInsetPx > 0) topInsetPx + BvTheme.dp(8) else BvTheme.dp(16)
        recycler.setPadding(edgePx, topPad, edgePx, bottomDockInsetPx + BvTheme.dp(32))

        val totalWidthPx = BvTheme.dp(widthDp).coerceAtLeast(1)
        val usablePx = (totalWidthPx - edgePx * 2 - BvTheme.dp(BvTheme.Layout.GRID_GAP) * (cols - 1)).coerceAtLeast(160)
        val cardW = usablePx / cols
        val cardH = (cardW * 9f / 16f).toInt().coerceAtLeast(90)
        val sizeChanged = expectedCoverW != cardW || expectedCoverH != cardH
        if (sizeChanged) {
            expectedCoverW = cardW
            expectedCoverH = cardH
        }

        if (cols != currentCols || sizeChanged) {
            currentCols = cols
            layoutManager.spanCount = cols
            spacingDecoration.cols = cols
            for (i in 0 until recycler.childCount) {
                (recycler.getChildAt(i) as? VideoCardView)?.setExpectedCoverSize(cardW, cardH)
            }
            recycler.invalidateItemDecorations()
            if (items.isNotEmpty()) adapter.notifyDataSetChanged()
        }
    }

    fun ensureLoaded() {
        if (!hasLoadedOnce) {
            hasLoadedOnce = true
            refresh()
        }
    }

    fun scrollToTopAndRefresh() {
        dismissActiveDislikeOverlay(animated = true)
        recycler.smoothScrollToPosition(0)
        if (!loading) {
            swipeRefresh.isRefreshing = true
            refresh()
        }
    }

    fun refresh() {
        if (loading) return
        dismissActiveDislikeOverlay(animated = false)
        loading = true
        loadingMore = false
        lastPrefetchPos = -1
        val gen = ++requestGen
        if (items.isEmpty()) {
            showSkeleton = false
            footerState = FooterState.HIDDEN
            stateOverlay.hideAll()
            adapter.notifyDataSetChanged()
        }

        scope.launch {
            val sessionRes = BvHttpClient.ensureSessionReady()
            if (gen != requestGen) return@launch
            if (sessionRes.isFailure) {
                finishInitialError(sessionRes.exceptionOrNull()?.message ?: "会话初始化失败")
                return@launch
            }

            val url = if (feedSource == BiliCore.FEED_RECOMMEND) {
                BiliCore.apiFeedUrl(1)
            } else {
                BiliCore.apiPopularUrl(1)
            }
            if (url == null) {
                finishInitialError(BiliCore.lastError())
                return@launch
            }

            val raw = BvHttpClient.rawGet(url, accountSlot = -1)
            if (gen != requestGen) return@launch
            val body = raw.getOrElse {
                finishInitialError("内容加载失败，请稍后重试")
                return@launch
            }
            val parsedJson = BiliCore.parseFeed(body, feedSource)
            if (parsedJson == null) {
                finishInitialError(BiliCore.lastError().ifBlank { "数据解析失败" })
                return@launch
            }

            val page = BiliModels.parseFeedPage(parsedJson)
            loading = false
            hasLoadedOnce = true
            swipeRefresh.isRefreshing = false
            showSkeleton = false
            items.clear()
            seenBvids.clear()
            for (video in page.items) {
                if (feedSource == BiliCore.FEED_RECOMMEND && notInterestedSet.contains(video.bvid)) {
                    continue
                }
                if (seenBvids.add(video.bvid)) items.add(video)
            }
            if (feedSource == BiliCore.FEED_POPULAR && items.isNotEmpty()) {
                BvPopularIndexCache.update(items.mapNotNull { it.bvid.takeIf(String::isNotBlank) })
            }
            pageIndex = 2
            hasMore = page.hasMore && items.isNotEmpty()
            footerState = if (items.isEmpty()) FooterState.HIDDEN else if (hasMore) FooterState.LOADING else FooterState.END
            if (items.isEmpty()) {
                stateOverlay.showState(
                    isError = false,
                    title = "这里还没有内容",
                    message = "稍后再来看看，或者回到推荐页。",
                    buttonText = "重新加载",
                    onAction = { refresh() },
                )
            } else {
                stateOverlay.hideAll()
                prefetchAhead(0)
            }
            adapter.notifyDataSetChanged()

            if (hasMore && items.size in 1 until 24) {
                delay(350L)
                if (gen == requestGen && isAttachedToWindow && hasMore && !loading && !loadingMore && footerState != FooterState.ERROR && items.size < 24) {
                    loadMore()
                }
            }
        }
    }

    private fun handleDislike(item: VideoCardItem) {
        if (item.bvid.isBlank()) return
        recordNotInterested(item.bvid)
        activeDislikeCard = null
        val idx = items.indexOfFirst { it.bvid == item.bvid }
        if (idx >= 0) {
            items.removeAt(idx)
            seenBvids.remove(item.bvid)
            adapter.notifyItemRemoved(idx)
        }
        BvComponents.showToast(this, "已减少此类推荐")
        if (items.isEmpty() && !hasMore) {
            footerState = FooterState.HIDDEN
            adapter.notifyDataSetChanged()
            stateOverlay.showState(
                isError = false,
                title = "这里还没有内容",
                message = "稍后再来看看，或者回到推荐页。",
                buttonText = "重新加载",
                onAction = { refresh() },
            )
        } else if (items.size < 8 && hasMore && !loading && !loadingMore && footerState != FooterState.ERROR) {
            loadMore()
        }
    }

    private fun finishInitialError(msg: String) {
        loading = false
        swipeRefresh.isRefreshing = false
        if (items.isEmpty()) {
            showSkeleton = false
            adapter.notifyDataSetChanged()
            stateOverlay.showState(
                isError = true,
                title = "内容没能加载出来",
                message = msg,
                buttonText = "重试",
                onAction = { refresh() },
            )
        } else {
            BvComponents.showToast(this, msg, isError = true)
        }
    }

    private fun loadMore() {
        if (loading || loadingMore || !hasMore) return
        loadingMore = true
        footerState = FooterState.LOADING
        adapter.notifyItemChanged(items.size)
        val gen = requestGen
        val nextPage = pageIndex

        scope.launch {
            val url = if (feedSource == BiliCore.FEED_RECOMMEND) {
                BiliCore.apiFeedUrl(nextPage)
            } else {
                BiliCore.apiPopularUrl(nextPage)
            }
            if (url == null) {
                loadingMore = false
                footerState = FooterState.ERROR
                adapter.notifyItemChanged(items.size)
                return@launch
            }
            val body = BvHttpClient.rawGet(url, accountSlot = -1).getOrElse {
                if (gen == requestGen) {
                    loadingMore = false
                    footerState = FooterState.ERROR
                    adapter.notifyItemChanged(items.size)
                    BvComponents.showToast(this@HomeFeedPage, "加载更多失败", isError = true)
                }
                return@launch
            }
            if (gen != requestGen) return@launch
            val parsedJson = BiliCore.parseFeed(body, feedSource)
            if (parsedJson == null) {
                loadingMore = false
                footerState = FooterState.ERROR
                adapter.notifyItemChanged(items.size)
                BvComponents.showToast(this@HomeFeedPage, "加载更多失败", isError = true)
                return@launch
            }
            val page = BiliModels.parseFeedPage(parsedJson)
            val startIdx = items.size
            var added = 0
            for (video in page.items) {
                if (feedSource == BiliCore.FEED_RECOMMEND && notInterestedSet.contains(video.bvid)) {
                    continue
                }
                if (seenBvids.add(video.bvid)) {
                    items.add(video)
                    added++
                }
            }
            if (feedSource == BiliCore.FEED_POPULAR && added > 0) {
                BvPopularIndexCache.update(items.mapNotNull { it.bvid.takeIf(String::isNotBlank) })
            }
            pageIndex = nextPage + 1
            hasMore = page.hasMore && added > 0
            loadingMore = false
            footerState = if (hasMore) FooterState.LOADING else FooterState.END
            if (added > 0) {
                adapter.notifyItemRangeInserted(startIdx, added)
                prefetchAhead(startIdx)
            }
            adapter.notifyItemChanged(items.size)
        }
    }

    fun applyTheme() {
        setBackgroundColor(
            if (BvBackgroundManager.hasWallpaper()) Color.TRANSPARENT
            else BvTheme.color(ColorRole.Background),
        )
        topBlurLayout.invalidateBackdropAndBlur()
        swipeRefresh.setColorSchemeColors(BvTheme.color(ColorRole.Accent))
        swipeRefresh.setProgressBackgroundColorSchemeColor(BvTheme.color(ColorRole.BackgroundElevated))
        stateOverlay.applyTheme()
        for (i in 0 until recycler.childCount) {
            val child = recycler.getChildAt(i)
            (child as? VideoCardView)?.applyTheme()
            (child as? FooterView)?.applyTheme()
        }
        recycler.setItemViewCacheSize(0)
        recycler.recycledViewPool.clear()
        recycler.setItemViewCacheSize(12)
        adapter.notifyDataSetChanged()
    }

    private inner class FeedAdapter : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        override fun getItemCount(): Int = if (showSkeleton) 8 else items.size + if (items.isNotEmpty()) 1 else 0

        override fun getItemViewType(position: Int): Int {
            return if (!showSkeleton && position >= items.size) 1 else 0
        }

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            return if (viewType == 1) {
                val footer = FooterView(parent.context) { loadMore() }
                footer.layoutParams = RecyclerView.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    BvTheme.dp(56),
                )
                object : RecyclerView.ViewHolder(footer) {}
            } else {
                val card = VideoCardView(parent.context)
                card.layoutParams = RecyclerView.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                )
                object : RecyclerView.ViewHolder(card) {}
            }
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
            if (getItemViewType(position) == 1) {
                (holder.itemView as FooterView).bind(footerState)
            } else {
                val card = holder.itemView as VideoCardView
                card.setExpectedCoverSize(expectedCoverW, expectedCoverH)
                if (showSkeleton) {
                    card.onNotInterestedOverlayWillShow = null
                    card.bindSkeleton()
                } else {
                    val mode = if (feedSource == BiliCore.FEED_POPULAR) {
                        VideoCardView.DisplayMode.POPULAR
                    } else {
                        VideoCardView.DisplayMode.RECOMMEND
                    }
                    card.onNotInterestedOverlayWillShow = if (mode == VideoCardView.DisplayMode.RECOMMEND) {
                        { target ->
                            val prev = activeDislikeCard?.get()
                            if (prev != null && prev !== target && prev.isNotInterestedOverlayVisible) {
                                prev.dismissNotInterestedOverlay(animated = true)
                            }
                            activeDislikeCard = WeakReference(target)
                        }
                    } else {
                        null
                    }
                    card.bind(
                        item = items[position],
                        mode = mode,
                        onClick = { item ->
                            val active = activeDislikeCard?.get()
                            if (active != null && active.isNotInterestedOverlayVisible) {
                                dismissActiveDislikeOverlay(animated = true)
                            } else {
                                onOpenVideo(item)
                            }
                        },
                        onDislike = if (mode == VideoCardView.DisplayMode.RECOMMEND) ::handleDislike else null,
                    )
                }
            }
        }

        override fun onViewAttachedToWindow(holder: RecyclerView.ViewHolder) {
            super.onViewAttachedToWindow(holder)
            when (val v = holder.itemView) {
                is VideoCardView -> v.applyTheme()
                is FooterView -> v.applyTheme()
            }
        }
    }

    private class FooterView(context: Context, onRetry: () -> Unit) : FrameLayout(context) {
        private val label = TextView(context)
        private val spinner = BvLoadingSpinnerView(context)

        init {
            minimumHeight = BvTheme.dp(56)
            val inner = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER
            }
            inner.addView(spinner, LinearLayout.LayoutParams(BvTheme.dp(18), BvTheme.dp(18)).apply {
                marginEnd = BvTheme.dp(8)
            })
            inner.addView(label)
            addView(inner, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER))
            setOnClickListener {
                if (label.text.contains("重试")) onRetry()
            }
            applyTheme()
        }

        fun bind(state: FooterState) {
            when (state) {
                FooterState.HIDDEN -> visibility = GONE
                FooterState.LOADING -> {
                    visibility = GONE
                    spinner.visibility = GONE
                }
                FooterState.ERROR -> {
                    visibility = VISIBLE
                    spinner.visibility = GONE
                    label.text = "加载失败，点按重试"
                }
                FooterState.END -> {
                    visibility = VISIBLE
                    spinner.visibility = GONE
                    label.text = "已经到底了"
                }
            }
            applyTheme()
        }

        fun applyTheme() {
            spinner.applyTheme()
            BvTheme.applyText(label, TextRole.Meta, ColorRole.TextTertiary)
        }
    }

    private inner class GridSpacingDecoration : RecyclerView.ItemDecoration() {
        var cols: Int = 2
        override fun getItemOffsets(outRect: Rect, view: View, parent: RecyclerView, state: RecyclerView.State) {
            val pos = parent.getChildAdapterPosition(view)
            if (pos < 0) return
            if (!showSkeleton && pos >= items.size) {
                outRect.set(0, 0, 0, 0)
                return
            }
            val lp = view.layoutParams as? GridLayoutManager.LayoutParams
            val spanIndex = lp?.spanIndex ?: (pos % cols)
            val gap = BvTheme.dp(BvTheme.Layout.GRID_GAP)
            outRect.left = spanIndex * gap / cols
            outRect.right = gap - (spanIndex + 1) * gap / cols
            outRect.bottom = BvTheme.dp(BvTheme.Layout.GRID_LINE_GAP)
        }
    }
}
