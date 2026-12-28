package com.dsh.bilinative.ui.personal

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.recyclerview.widget.DefaultItemAnimator
import androidx.recyclerview.widget.GridLayoutManager
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.dsh.bilinative.R
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.AccountsSnapshot
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.BvContentPreloader
import com.dsh.bilinative.core.FavContentItem
import com.dsh.bilinative.core.FavFolder
import com.dsh.bilinative.core.VideoCardItem
import com.dsh.bilinative.net.BvEndpoints
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.account.QrLoginDialog
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.BvDialog
import com.dsh.bilinative.ui.common.BvSwipeRefreshLayout
import com.dsh.bilinative.ui.common.PopInterceptable
import com.dsh.bilinative.ui.common.StateOverlayView
import com.dsh.bilinative.ui.feed.VideoCardView
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlin.math.abs

/**
 * 1:1 port of iOS `BNFavoritesViewController`:
 * - Floating subpage header ("收藏夹" + "{N} 个" + "多选"/"完成" pill + ic_list_20/ic_layout_grid_20)
 * - Dual floating 16dp cards on wide landscape (`!(H > W) && W >= 760dp`): 268dp left folder list + right collapsible header & grid/list
 * - Compact portrait horizontal chip strip + floating 16dp content card
 * - 0.45s long-press & button multi-select + floating 56dp BNFavBulkBar + batch remove via FAV_BATCH_DEL
 */
class FavoritesPage(
    context: Context,
    private val onBack: () -> Unit,
    private val onOpenVideo: (VideoCardItem) -> Unit,
) : FrameLayout(context), PopInterceptable, AccountSession.MainAccountListener {

    private companion object {
        const val PREF_NAME = "biliview_prefs"
        const val PREF_SHARED_GRID = "BiliViewPersonalGridMode"
        const val PREF_LEGACY_FAV_GRID = "BiliViewFavGridMode"
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val prefs = context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)

    private val rootCol = FrameLayout(context)
    private val headerHolder = BvComponents.createSubpageHeader(context, "收藏夹", "") {
        if (!onHostBackPressed()) onBack()
    }
    private val headerHelper = com.dsh.bilinative.ui.common.CollapsibleHeaderHelper(headerHolder.root, extraGapDp = 0)
    private val multiSelectBtn = TextView(context)
    private val gridToggleBtn = ImageView(context)

    private val contentHost = LinearLayout(context)

    // Wide left floating folder card (268dp)
    private val leftCard = LinearLayout(context)
    private val leftCardTitle = TextView(context)
    private val leftCardDivider = View(context)
    private val leftFolderRecycler = RecyclerView(context)

    // Narrow compact strip
    private val compactStrip = RecyclerView(context)

    // Right / main floating content card
    private val rightCard = LinearLayout(context)
    private val rightBodyHost = object : FrameLayout(context) {
        override fun drawChild(canvas: Canvas, child: View, drawingTime: Long): Boolean {
            if (child === swipeRefresh && rightHeaderWrap.visibility == View.VISIBLE) {
                val clipTop = (rightHeaderWrap.height + rightHeaderWrap.translationY).coerceIn(0f, height.toFloat())
                if (clipTop > 0.5f) {
                    val save = canvas.save()
                    canvas.clipRect(0f, clipTop, width.toFloat(), height.toFloat())
                    val drew = super.drawChild(canvas, child, drawingTime)
                    canvas.restoreToCount(save)
                    return drew
                }
            }
            return super.drawChild(canvas, child, drawingTime)
        }
    }
    private val rightHeaderWrap = LinearLayout(context)
    private val rightHeader = LinearLayout(context)
    private val rightTitle = TextView(context)
    private val rightDetail = TextView(context)
    private val rightHeaderDivider = View(context)
    private val swipeRefresh = BvSwipeRefreshLayout(context)
    private val videoBox = FrameLayout(context)
    private val videoRecycler = RecyclerView(context)
    private val gridLayoutManager = GridLayoutManager(context, 3)
    private val spacingDecoration = GridSpacingDecoration()
    private val stateOverlay = StateOverlayView(context)

    // Floating 56dp BNFavBulkBar
    private val bulkBar = LinearLayout(context)
    private val bulkSelectAllBtn = TextView(context)
    private val bulkCountLabel = TextView(context)
    private val bulkCancelBtn = TextView(context)
    private val bulkRemoveBtn = TextView(context)

    private val folders = ArrayList<FavFolder>()
    private val items = ArrayList<FavContentItem>()
    private val selectedAids = LinkedHashSet<Long>()

    private var selectedFolderId = 0L
    private var hasMore = false
    private var loading = false
    private var contentLoadGen = 0
    private var batchDeleting = false
    private var editingSelection = false
    private var rightHeaderCollapsed = false
    private var rightScrollDeltaAcc = 0
    private var dualMode = false
    private var gridMode = if (prefs.contains(PREF_SHARED_GRID)) {
        prefs.getBoolean(PREF_SHARED_GRID, true)
    } else {
        prefs.getBoolean(PREF_LEGACY_FAV_GRID, true)
    }

    private var topInsetPx = 0
    private var bottomInsetPx = 0
    private var lastWidthPx = 0
    private var lastHeightPx = 0
    private val preloadListener: () -> Unit = {
        post {
            if (isAttachedToWindow && folders.isEmpty() && !loading) {
                if (!hydrateFromPreloader()) loadFolders()
            }
        }
    }

    private val leftFolderAdapter = FolderListAdapter()
    private val stripFolderAdapter = FolderStripAdapter()
    private val videoAdapter = FavVideoAdapter()

    init {
        isClickable = true

        // Append trailing controls to subpage header row
        val headerRow = headerHolder.root as LinearLayout
        multiSelectBtn.apply {
            text = "多选"
            gravity = Gravity.CENTER
            minHeight = BvTheme.dp(32)
            setPadding(BvTheme.dp(14), 0, BvTheme.dp(14), 0)
            visibility = View.GONE
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                if (editingSelection) exitSelectionMode() else enterSelectionMode(null)
            }
        }
        headerRow.addView(
            multiSelectBtn,
            LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(32)).apply {
                marginStart = BvTheme.dp(8)
            },
        )
        gridToggleBtn.apply {
            scaleType = ImageView.ScaleType.CENTER_INSIDE
            setPadding(BvTheme.dp(12), BvTheme.dp(12), BvTheme.dp(12), BvTheme.dp(12))
            contentDescription = "切换视图"
            BvComponents.applyPressFeedback(this)
            setOnClickListener { toggleGridMode() }
        }
        val touchMin = BvTheme.dp(BvTheme.Layout.TOUCH_TARGET_MIN)
        headerRow.addView(
            gridToggleBtn,
            LinearLayout.LayoutParams(touchMin, touchMin).apply {
                marginStart = BvTheme.dp(4)
            },
        )
        // Header added overlaid at top of rootCol below

        // Left floating folder card (268dp)
        leftCard.orientation = LinearLayout.VERTICAL
        leftCardTitle.apply {
            text = "我的收藏夹"
            setPadding(BvTheme.dp(16), BvTheme.dp(14), BvTheme.dp(16), BvTheme.dp(12))
        }
        leftCard.addView(leftCardTitle, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        leftCard.addView(leftCardDivider, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 1))
        leftFolderRecycler.apply {
            layoutManager = LinearLayoutManager(context, LinearLayoutManager.VERTICAL, false)
            adapter = leftFolderAdapter
            itemAnimator = null
            isVerticalScrollBarEnabled = false
        }
        leftCard.addView(leftFolderRecycler, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))

        // Compact horizontal strip (portrait / narrow)
        compactStrip.apply {
            layoutManager = LinearLayoutManager(context, LinearLayoutManager.HORIZONTAL, false)
            adapter = stripFolderAdapter
            itemAnimator = null
            clipToPadding = false
            setPadding(BvTheme.dp(4), 0, BvTheme.dp(4), 0)
        }

        // Right floating content card
        rightCard.orientation = LinearLayout.VERTICAL
        rightHeaderWrap.orientation = LinearLayout.VERTICAL
        rightHeader.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(18), 0, BvTheme.dp(18), 0)
        }
        rightTitle.maxLines = 1
        rightTitle.ellipsize = TextUtils.TruncateAt.END
        rightHeader.addView(rightTitle, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        rightDetail.maxLines = 1
        rightHeader.addView(rightDetail, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            marginStart = BvTheme.dp(12)
        })
        rightHeaderWrap.addView(rightHeader, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(48)))
        rightHeaderWrap.addView(rightHeaderDivider, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 1))

        swipeRefresh.setOnRefreshListener {
            if (selectedFolderId > 0L) loadFolderContents(reset = true) else loadFolders()
        }
        videoRecycler.apply {
            layoutManager = gridLayoutManager
            adapter = videoAdapter
            itemAnimator = DefaultItemAnimator().apply {
                supportsChangeAnimations = false
                removeDuration = 220L
                moveDuration = 240L
            }
            clipToPadding = false
            isVerticalScrollBarEnabled = false
            addItemDecoration(spacingDecoration)
            addOnScrollListener(object : RecyclerView.OnScrollListener() {
                override fun onScrolled(rv: RecyclerView, dx: Int, dy: Int) {
                    if (dualMode && items.isNotEmpty()) {
                        val offset = rv.computeVerticalScrollOffset()
                        if (offset <= BvTheme.dp(16)) {
                            rightScrollDeltaAcc = 0
                            setRightHeaderCollapsed(false)
                        } else {
                            if ((dy > 0 && rightScrollDeltaAcc < 0) || (dy < 0 && rightScrollDeltaAcc > 0)) {
                                rightScrollDeltaAcc = 0
                            }
                            rightScrollDeltaAcc += dy
                            if (!rightHeaderCollapsed && rightScrollDeltaAcc > BvTheme.dp(24) && offset > BvTheme.dp(48)) {
                                rightScrollDeltaAcc = 0
                                setRightHeaderCollapsed(true)
                            } else if (rightHeaderCollapsed && rightScrollDeltaAcc < -BvTheme.dp(32) && rv.scrollState == RecyclerView.SCROLL_STATE_DRAGGING) {
                                rightScrollDeltaAcc = 0
                                setRightHeaderCollapsed(false)
                            }
                        }
                    }
                    if (dy <= 0 || loading || !hasMore) return
                    val last = gridLayoutManager.findLastVisibleItemPosition()
                    if (last >= items.size - 6) loadFolderContents(reset = false)
                }
            })
        }
        videoBox.addView(videoRecycler, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        videoBox.addView(stateOverlay, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        swipeRefresh.addView(videoBox, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        rightBodyHost.addView(swipeRefresh, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        rightBodyHost.addView(rightHeaderWrap, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.TOP))
        rightCard.addView(rightBodyHost, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))

        rootCol.addView(contentHost, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        rootCol.addView(headerHolder.root, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.TOP))
        headerHelper.attachRecyclerView(videoRecycler, applyAutoTopPadding = false) { updateBottomPadding() }
        addView(rootCol, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        // Floating 56dp BNFavBulkBar
        bulkBar.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            elevation = BvTheme.dpF(8f)
            setPadding(BvTheme.dp(14), 0, BvTheme.dp(14), 0)
            visibility = View.GONE
            isClickable = true
        }
        bulkSelectAllBtn.apply {
            text = "全选"
            gravity = Gravity.CENTER
            minHeight = BvTheme.dp(34)
            setPadding(BvTheme.dp(12), 0, BvTheme.dp(12), 0)
            BvComponents.applyPressFeedback(this)
            setOnClickListener { toggleSelectAll() }
        }
        bulkBar.addView(bulkSelectAllBtn, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(34)))
        bulkCountLabel.apply {
            maxLines = 1
            gravity = Gravity.CENTER_VERTICAL
        }
        bulkBar.addView(bulkCountLabel, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f).apply {
            marginStart = BvTheme.dp(12)
        })
        bulkCancelBtn.apply {
            text = "取消"
            gravity = Gravity.CENTER
            minHeight = BvTheme.dp(34)
            setPadding(BvTheme.dp(14), 0, BvTheme.dp(14), 0)
            BvComponents.applyPressFeedback(this)
            setOnClickListener { exitSelectionMode() }
        }
        bulkBar.addView(bulkCancelBtn, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(34)).apply {
            marginEnd = BvTheme.dp(8)
        })
        bulkRemoveBtn.apply {
            text = "移出"
            gravity = Gravity.CENTER
            minHeight = BvTheme.dp(36)
            setPadding(BvTheme.dp(16), 0, BvTheme.dp(16), 0)
            BvComponents.applyPressFeedback(this)
            setOnClickListener { confirmBatchRemove() }
        }
        bulkBar.addView(bulkRemoveBtn, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(36)))

        addView(
            bulkBar,
            LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(56), Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply {
                marginStart = BvTheme.dp(20)
                marginEnd = BvTheme.dp(20)
                bottomMargin = BvTheme.dp(16)
            },
        )

        BvContentPreloader.onFavoritesPageOpened()
        val d = resources.displayMetrics.density
        rebuildLayout(resources.configuration.screenWidthDp.toFloat(), resources.configuration.screenHeightDp.toFloat())
        applyTheme()
        when {
            !AccountSession.isMainLoggedIn() -> loadFolders()
            hydrateFromPreloader() -> Unit
            BvContentPreloader.isFavoritesInFlight() -> {
                if (items.isEmpty()) stateOverlay.showLoading("正在加载收藏夹…")
                BvContentPreloader.addFavoritesListener(preloadListener)
            }
            else -> loadFolders()
        }
    }

    private fun hydrateFromPreloader(): Boolean {
        val cached = BvContentPreloader.peekFavorites(AccountSession.mainMid()) ?: return false
        BvContentPreloader.removeFavoritesListener(preloadListener)
        folders.clear()
        folders.addAll(cached.folders)
        leftCardTitle.text = "我的收藏夹 (${folders.size})"
        headerHolder.detailView.text = if (folders.isNotEmpty()) "${folders.size} 个" else ""
        headerHolder.detailView.visibility = if (folders.isNotEmpty()) View.VISIBLE else View.GONE
        leftFolderAdapter.notifyDataSetChanged()
        stripFolderAdapter.notifyDataSetChanged()

        val first = folders.firstOrNull { it.id == cached.firstFolderId } ?: folders.firstOrNull()
        if (first != null) {
            selectedFolderId = first.id
            BiliCore.contentSelectFavFolder(first.id, first.title)
            rightTitle.text = first.title.ifEmpty { "收藏夹" }
            rightDetail.text = "${BvComponents.formatCount(first.mediaCount.toLong())} 个内容"
            leftFolderAdapter.notifyDataSetChanged()
            stripFolderAdapter.notifyDataSetChanged()
            items.clear()
            items.addAll(cached.firstItems)
            hasMore = cached.firstHasMore
            updateHeaderActions()
            if (items.isEmpty()) showEmptyFolderState() else stateOverlay.hideAll()
            videoAdapter.notifyDataSetChanged()
        } else {
            multiSelectBtn.visibility = View.GONE
            stateOverlay.showState(
                isError = false,
                title = "暂无收藏夹",
                message = "在哔哩哔哩创建收藏夹后会显示在这里。",
                buttonText = "重新加载",
                onAction = { loadFolders() },
            )
        }
        return true
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        AccountSession.addMainListener(this)
    }

    override fun onDetachedFromWindow() {
        AccountSession.removeMainListener(this)
        super.onDetachedFromWindow()
    }

    override fun onMainAccountChanged(snapshot: AccountsSnapshot) {
        post { loadFolders() }
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w > 0 && h > 0 && (w != lastWidthPx || h != lastHeightPx)) {
            lastWidthPx = w
            lastHeightPx = h
            headerHelper.reset()
            val d = resources.displayMetrics.density
            post {
                if (isAttachedToWindow) {
                    rebuildLayout(w / d, h / d)
                    requestLayout()
                }
            }
        }
    }

    fun applyInsets(topPx: Int, bottomPx: Int) {
        topInsetPx = topPx
        bottomInsetPx = bottomPx
        val side = BvTheme.dp(if ((width / resources.displayMetrics.density) < 460f) BvTheme.Layout.EDGE_COMPACT else BvTheme.Layout.EDGE_WIDE)
        headerHolder.root.setPadding(side, topPx + BvTheme.dp(8), side, BvTheme.dp(4))
        updateBottomPadding()
    }

    private fun updateBottomPadding() {
        val barExtra = if (editingSelection) BvTheme.dp(76) else 0
        val pad = BvTheme.dp(16)
        val headerH = headerHelper.desiredTopPaddingPx().coerceAtLeast(topInsetPx + BvTheme.dp(56))
        val d = resources.displayMetrics.density
        val widthDp = if (width > 0) width / d else resources.configuration.screenWidthDp.toFloat()
        val edge = BvTheme.dp(if (widthDp < 460f) BvTheme.Layout.EDGE_COMPACT else BvTheme.Layout.EDGE_WIDE)
        contentHost.setPadding(edge, headerH + BvTheme.dp(4), edge, BvTheme.dp(14) + bottomInsetPx)
        val topPad = (if (dualMode) BvTheme.dp(49) else 0) + BvTheme.dp(14)
        videoRecycler.setPadding(pad, topPad, pad, bottomInsetPx + BvTheme.dp(16) + barExtra)
        swipeRefresh.setProgressViewOffset(false, topPad, topPad + BvTheme.dp(48))
        val lp = bulkBar.layoutParams as LayoutParams
        val maxBulk = BvTheme.dp(620)
        lp.width = if (width > maxBulk + BvTheme.dp(40)) maxBulk else LayoutParams.MATCH_PARENT
        lp.bottomMargin = bottomInsetPx + BvTheme.dp(14)
        bulkBar.layoutParams = lp
    }

    private fun rebuildLayout(widthDp: Float, heightDp: Float) {
        val wantDual = (!(heightDp > widthDp) && widthDp >= 760f) ||
            (com.dsh.bilinative.ui.player.BvPlaybackSettings.isFoldableTabletModeActive(widthDp.toInt()) && widthDp >= 640f)
        dualMode = wantDual
        gridLayoutManager.spanCount = spanCountForMode(widthDp)
        spacingDecoration.cols = gridLayoutManager.spanCount
        spacingDecoration.gridMode = gridMode

        contentHost.removeAllViews()
        (leftCard.parent as? ViewGroup)?.removeView(leftCard)
        (compactStrip.parent as? ViewGroup)?.removeView(compactStrip)
        (rightCard.parent as? ViewGroup)?.removeView(rightCard)

        val edge = BvTheme.dp(if (widthDp < 460f) BvTheme.Layout.EDGE_COMPACT else BvTheme.Layout.EDGE_WIDE)
        val gap = BvTheme.dp(BvTheme.Layout.GRID_GAP)
        contentHost.setPadding(edge, BvTheme.dp(4), edge, BvTheme.dp(14) + bottomInsetPx)

        if (wantDual) {
            contentHost.orientation = LinearLayout.HORIZONTAL
            rightHeaderWrap.visibility = if (rightHeaderCollapsed) View.INVISIBLE else View.VISIBLE
            rightHeaderWrap.translationY = if (rightHeaderCollapsed) -BvTheme.dpF(49f) else 0f
            rightHeaderWrap.alpha = if (rightHeaderCollapsed) 0f else 1f
            contentHost.addView(
                leftCard,
                LinearLayout.LayoutParams(BvTheme.dp(268), LayoutParams.MATCH_PARENT).apply {
                    marginEnd = gap
                },
            )
            contentHost.addView(rightCard, LinearLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, 1f))
        } else {
            contentHost.orientation = LinearLayout.VERTICAL
            rightHeaderWrap.visibility = View.GONE
            contentHost.addView(
                compactStrip,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(44)).apply {
                    bottomMargin = BvTheme.dp(10)
                },
            )
            contentHost.addView(rightCard, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        }
        updateBottomPadding()
        val cardW = if (wantDual) {
            ((width.takeIf { it > 0 } ?: BvTheme.dp(widthDp.toInt())) - edge * 2 - gap - BvTheme.dp(268))
        } else {
            ((width.takeIf { it > 0 } ?: BvTheme.dp(widthDp.toInt())) - edge * 2)
        }
        val cols = gridLayoutManager.spanCount.coerceAtLeast(1)
        val innerPad = BvTheme.dp(16)
        val usableW = (cardW - innerPad * 2 - gap * (cols - 1)).coerceAtLeast(160)
        expectedCoverW = usableW / cols
        expectedCoverH = (expectedCoverW * 9f / 16f).toInt().coerceAtLeast(90)
        videoRecycler.invalidateItemDecorations()
    }

    private var expectedCoverW = 0
    private var expectedCoverH = 0

    private fun spanCountForMode(widthDp: Float = resources.configuration.screenWidthDp.toFloat()): Int {
        if (!gridMode) return 1
        return if (dualMode) {
            if (widthDp >= 1060f) 3 else 2
        } else {
            if (widthDp >= 600f) 2 else 1
        }
    }

    private fun toggleGridMode() {
        gridMode = !gridMode
        prefs.edit()
            .putBoolean(PREF_SHARED_GRID, gridMode)
            .putBoolean(PREF_LEGACY_FAV_GRID, gridMode)
            .apply()
        val d = resources.displayMetrics.density
        val wDp = if (width > 0) width / d else resources.configuration.screenWidthDp.toFloat()
        gridLayoutManager.spanCount = spanCountForMode(wDp)
        spacingDecoration.cols = gridLayoutManager.spanCount
        spacingDecoration.gridMode = gridMode
        updateGridToggleIcon()
        videoRecycler.invalidateItemDecorations()
        videoAdapter.notifyDataSetChanged()
        if (!BvTheme.reduceMotion && videoRecycler.isAttachedToWindow) {
            videoRecycler.animate().cancel()
            videoRecycler.alpha = 0.35f
            videoRecycler.animate().alpha(1f).setDuration(BvTheme.Motion.RELEASE_MS).start()
        }
    }

    private fun updateGridToggleIcon() {
        gridToggleBtn.setImageResource(if (gridMode) R.drawable.ic_list_20 else R.drawable.ic_layout_grid_20)
        BvComponents.tintIcon(gridToggleBtn, ColorRole.TextSecondary)
    }

    private fun setRightHeaderCollapsed(collapsed: Boolean) {
        if (!dualMode || rightHeaderCollapsed == collapsed) return
        rightHeaderCollapsed = collapsed
        val h = rightHeaderWrap.height.takeIf { it > 0 } ?: BvTheme.dp(49)
        val ty = if (collapsed) -h.toFloat() else 0f
        val alpha = if (collapsed) 0f else 1f
        rightHeaderWrap.animate().setListener(null).setUpdateListener(null).cancel()
        if (!collapsed) {
            rightHeaderWrap.visibility = View.VISIBLE
        }
        rightHeaderWrap.isEnabled = !collapsed
        if (BvTheme.reduceMotion || !isAttachedToWindow) {
            rightHeaderWrap.translationY = ty
            rightHeaderWrap.alpha = alpha
            rightHeaderWrap.visibility = if (collapsed) View.INVISIBLE else View.VISIBLE
            rightBodyHost.invalidate()
            return
        }
        rightHeaderWrap.animate()
            .translationY(ty)
            .alpha(alpha)
            .setDuration(BvTheme.Motion.FADE_MS)
            .setUpdateListener { rightBodyHost.invalidate() }
            .withEndAction {
                rightHeaderWrap.animate().setUpdateListener(null)
                if (rightHeaderCollapsed) {
                    rightHeaderWrap.visibility = View.INVISIBLE
                }
                rightBodyHost.invalidate()
            }
            .start()
    }

    private fun loadFolders() {
        if (!AccountSession.isMainLoggedIn()) {
            folders.clear()
            items.clear()
            exitSelectionMode()
            leftFolderAdapter.notifyDataSetChanged()
            stripFolderAdapter.notifyDataSetChanged()
            videoAdapter.notifyDataSetChanged()
            headerHolder.detailView.text = ""
            headerHolder.detailView.visibility = View.GONE
            multiSelectBtn.visibility = View.GONE
            stateOverlay.showState(
                isError = false,
                title = "登录后查看收藏夹",
                message = "在视频详情页收藏的内容会同步到账号。",
                buttonText = "登录",
                onAction = { QrLoginDialog(context, AccountSession.snapshot().mainSlot).show() },
            )
            return
        }
        val mid = AccountSession.mainMid()
        if (items.isEmpty()) stateOverlay.showLoading("正在加载收藏夹…")
        scope.launch {
            val url = BiliCore.apiFavFoldersForUrl(mid, 0L) ?: return@launch
            val body = BvHttpClient.rawGet(url).getOrElse {
                swipeRefresh.isRefreshing = false
                stateOverlay.showState(
                    isError = true,
                    title = "收藏夹没能加载出来",
                    message = it.message ?: "请检查网络后重试",
                    buttonText = "重新加载",
                    onAction = { loadFolders() },
                )
                return@launch
            }
            val parsed = BiliModels.parseFavFolders(BiliCore.contentFavFoldersJson(body))
            folders.clear()
            folders.addAll(parsed)
            leftCardTitle.text = "我的收藏夹 (${folders.size})"
            headerHolder.detailView.text = if (folders.isNotEmpty()) "${folders.size} 个" else ""
            headerHolder.detailView.visibility = if (folders.isNotEmpty()) View.VISIBLE else View.GONE
            leftFolderAdapter.notifyDataSetChanged()
            stripFolderAdapter.notifyDataSetChanged()

            if (folders.isNotEmpty()) {
                val target = folders.firstOrNull { it.id == selectedFolderId } ?: folders.first()
                selectFolder(target, animateReveal = false)
            } else {
                swipeRefresh.isRefreshing = false
                multiSelectBtn.visibility = View.GONE
                stateOverlay.showState(
                    isError = false,
                    title = "暂无收藏夹",
                    message = "在哔哩哔哩创建收藏夹后会显示在这里。",
                    buttonText = "重新加载",
                    onAction = { loadFolders() },
                )
            }
        }
    }

    private fun selectFolder(folder: FavFolder, animateReveal: Boolean = true) {
        if (editingSelection) exitSelectionMode()
        ++contentLoadGen
        loading = false
        selectedFolderId = folder.id
        setRightHeaderCollapsed(false)
        rightTitle.text = folder.title.ifEmpty { "收藏夹" }
        rightDetail.text = "${BvComponents.formatCount(folder.mediaCount.toLong())} 个内容"
        leftFolderAdapter.notifyDataSetChanged()
        stripFolderAdapter.notifyDataSetChanged()

        val cachedJson = BiliCore.contentSelectFavFolder(folder.id, folder.title)
        val cached = BiliModels.parseFavContentSnapshot(cachedJson)
        items.clear()
        items.addAll(cached.items)
        hasMore = cached.hasMore
        updateHeaderActions()
        videoAdapter.notifyDataSetChanged()
        if (animateReveal && !BvTheme.reduceMotion && videoRecycler.isAttachedToWindow) {
            videoRecycler.animate().cancel()
            videoRecycler.alpha = 0.35f
            videoRecycler.animate().alpha(1f).setDuration(BvTheme.Motion.RELEASE_MS).start()
        }
        if (!cached.cached || cached.items.isEmpty()) {
            loadFolderContents(reset = true)
        } else {
            stateOverlay.hideAll()
        }
    }

    private fun loadFolderContents(reset: Boolean) {
        if (selectedFolderId <= 0L || loading || (!reset && !hasMore)) return
        val reqFolderId = selectedFolderId
        val reqGen = ++contentLoadGen
        val folderTitle = folders.firstOrNull { it.id == reqFolderId }?.title
            ?: rightTitle.text?.toString().orEmpty()
        loading = true
        if (reset && items.isEmpty()) stateOverlay.showLoading("正在加载内容…")
        scope.launch {
            BvHttpClient.ensureSessionReady()
            if (reqGen != contentLoadGen || reqFolderId != selectedFolderId) return@launch
            if (reset) {
                BiliCore.contentResetFavContent(reqFolderId, folderTitle)
            }
            val url = BiliCore.contentFavUrl()
            if (url.isNullOrBlank()) {
                loading = false
                swipeRefresh.isRefreshing = false
                if (items.isEmpty()) showEmptyFolderState() else stateOverlay.hideAll()
                return@launch
            }
            val body = BvHttpClient.rawGet(url).getOrElse {
                if (reqGen != contentLoadGen || reqFolderId != selectedFolderId) return@launch
                loading = false
                swipeRefresh.isRefreshing = false
                if (items.isEmpty()) {
                    stateOverlay.showState(
                        isError = true,
                        title = "内容加载失败",
                        message = it.message ?: "请检查网络后重试",
                        buttonText = "重新加载",
                        onAction = { loadFolderContents(true) },
                    )
                } else {
                    stateOverlay.hideAll()
                    BvComponents.showToast(this@FavoritesPage, it.message ?: "刷新失败，请检查网络", isError = true)
                }
                return@launch
            }
            if (reqGen != contentLoadGen || reqFolderId != selectedFolderId) return@launch
            val parsedJson = BiliCore.contentIngestFav(body)
            loading = false
            swipeRefresh.isRefreshing = false
            if (parsedJson == null) {
                if (items.isEmpty()) {
                    stateOverlay.showState(
                        isError = true,
                        title = "收藏内容解析失败",
                        message = BiliCore.lastError().ifBlank { "请稍后重试" },
                        buttonText = "重新加载",
                        onAction = { loadFolderContents(true) },
                    )
                } else {
                    stateOverlay.hideAll()
                    BvComponents.showToast(this@FavoritesPage, BiliCore.lastError().ifBlank { "刷新失败，请稍后重试" }, isError = true)
                }
                return@launch
            }
            val snap = BiliModels.parseFavContentSnapshot(parsedJson)
            hasMore = snap.hasMore
            items.clear()
            items.addAll(snap.items)
            if (snap.total >= 0) {
                rightDetail.text = "${BvComponents.formatCount(snap.total.toLong())} 个内容"
            }
            if (folders.firstOrNull()?.id == reqFolderId) {
                BvContentPreloader.updateFavoritesCache(folders, reqFolderId, items, hasMore)
            }
            updateHeaderActions()
            if (items.isEmpty()) showEmptyFolderState() else stateOverlay.hideAll()
            videoAdapter.notifyDataSetChanged()
        }
    }

    private fun showEmptyFolderState() {
        stateOverlay.showState(
            isError = false,
            title = "收藏夹还是空的",
            message = "在视频详情页点按“收藏”即可添加到这里。",
            buttonText = "重新加载",
            onAction = { loadFolderContents(true) },
        )
    }

    private fun updateHeaderActions() {
        multiSelectBtn.visibility = if (items.isNotEmpty() && AccountSession.isMainLoggedIn()) View.VISIBLE else View.GONE
        multiSelectBtn.text = if (editingSelection) "完成" else "多选"
        applyActionPillsTheme()
    }

    private fun animateBulkBar(show: Boolean) {
        bulkBar.animate().cancel()
        if (BvTheme.reduceMotion || !isAttachedToWindow) {
            bulkBar.visibility = if (show) View.VISIBLE else View.GONE
            bulkBar.alpha = if (show) 1f else 0f
            bulkBar.translationY = 0f
            return
        }
        val shift = BvTheme.dpF(24f)
        if (show) {
            if (bulkBar.visibility != View.VISIBLE) {
                bulkBar.visibility = View.VISIBLE
                bulkBar.alpha = 0f
                bulkBar.translationY = shift
            }
            bulkBar.animate()
                .alpha(1f)
                .translationY(0f)
                .setDuration(220L)
                .setInterpolator(PathInterpolator(0.22f, 1f, 0.36f, 1f))
                .start()
        } else if (bulkBar.visibility == View.VISIBLE) {
            bulkBar.animate()
                .alpha(0f)
                .translationY(shift)
                .setDuration(180L)
                .setInterpolator(PathInterpolator(0.4f, 0f, 1f, 1f))
                .withEndAction {
                    if (!editingSelection) {
                        bulkBar.visibility = View.GONE
                        bulkBar.translationY = 0f
                    }
                }
                .start()
        }
    }

    private fun enterSelectionMode(initialAid: Long?) {
        if (items.isEmpty()) return
        editingSelection = true
        selectedAids.clear()
        if (initialAid != null && initialAid > 0L) selectedAids.add(initialAid)
        updateHeaderActions()
        updateSelectionBarState()
        updateBottomPadding()
        animateBulkBar(true)
        videoAdapter.notifyItemRangeChanged(0, items.size, VideoCardView.PAYLOAD_SELECTION)
    }

    private fun exitSelectionMode() {
        if (!editingSelection && selectedAids.isEmpty()) return
        editingSelection = false
        selectedAids.clear()
        updateHeaderActions()
        updateBottomPadding()
        animateBulkBar(false)
        videoAdapter.notifyItemRangeChanged(0, items.size, VideoCardView.PAYLOAD_SELECTION)
    }

    private fun toggleAidSelected(aid: Long) {
        if (aid <= 0L) return
        if (!selectedAids.add(aid)) {
            selectedAids.remove(aid)
        }
        updateSelectionBarState()
        val idx = items.indexOfFirst { it.video.aid == aid }
        if (idx >= 0) {
            videoAdapter.notifyItemChanged(idx, VideoCardView.PAYLOAD_SELECTION)
        } else {
            videoAdapter.notifyItemRangeChanged(0, items.size, VideoCardView.PAYLOAD_SELECTION)
        }
    }

    private fun toggleSelectAll() {
        val all = items.mapNotNull { it.video.aid.takeIf { id -> id > 0L } }
        if (all.isNotEmpty() && selectedAids.size >= all.size) {
            selectedAids.clear()
        } else {
            selectedAids.clear()
            selectedAids.addAll(all)
        }
        updateSelectionBarState()
        videoAdapter.notifyItemRangeChanged(0, items.size, VideoCardView.PAYLOAD_SELECTION)
    }

    private fun updateSelectionBarState() {
        val count = selectedAids.size
        val totalSelectable = items.count { it.video.aid > 0L }
        bulkSelectAllBtn.text = if (totalSelectable > 0 && count >= totalSelectable) "取消全选" else "全选"
        bulkCountLabel.text = "已选 $count 项"
        bulkRemoveBtn.text = if (count > 0) "移出 ($count)" else "移出"
        bulkRemoveBtn.isEnabled = count > 0 && !batchDeleting
        bulkRemoveBtn.alpha = if (count > 0 && !batchDeleting) 1f else 0.45f
        applyBulkBarTheme()
    }

    private fun confirmSingleRemove(item: FavContentItem) {
        BvDialog.confirm(
            context = context,
            title = "移出收藏夹",
            message = "确定将“${item.video.title}”移出当前收藏夹吗？",
            confirmText = "确认移出",
            cancelText = "取消",
            destructive = true,
        ) {
            removeSingleItem(item)
        }
    }

    private fun removeSingleItem(item: FavContentItem) {
        val aid = item.video.aid
        if (aid <= 0L || selectedFolderId <= 0L) return
        val form = BiliCore.apiFavBatchDelBody(aid.toString(), selectedFolderId) ?: return
        scope.launch {
            val resp = BvHttpClient.rawPostResponse(BvEndpoints.FAV_BATCH_DEL, form).getOrNull()
            val ok = resp?.let { BiliModels.parseActionResult(BiliCore.parseActionResult(it.body)).ok } == true
            if (ok) {
                BiliCore.contentRemoveFavItem(aid)
                val removedIdx = items.indexOfFirst { it.video.aid == aid }
                items.removeAll { it.video.aid == aid }
                decrementSelectedFolderCount(1)
                if (folders.firstOrNull()?.id == selectedFolderId) {
                    BvContentPreloader.updateFavoritesCache(folders, selectedFolderId, items, hasMore)
                }
                updateHeaderActions()
                if (items.isEmpty()) showEmptyFolderState()
                if (removedIdx >= 0) {
                    videoAdapter.notifyItemRemoved(removedIdx)
                } else {
                    videoAdapter.notifyDataSetChanged()
                }
                BvComponents.showToast(this@FavoritesPage, "已移出收藏夹")
            } else {
                BvComponents.showToast(this@FavoritesPage, "移出失败", isError = true)
            }
        }
    }

    private fun confirmBatchRemove() {
        if (batchDeleting || selectedAids.isEmpty() || selectedFolderId <= 0L) return
        val count = selectedAids.size
        BvDialog.confirm(
            context = context,
            title = "批量移出收藏夹",
            message = "确定将选中的 $count 个视频从当前收藏夹移出吗？",
            confirmText = "确认移出",
            cancelText = "取消",
            destructive = true,
        ) {
            performBatchRemove()
        }
    }

    private fun performBatchRemove() {
        if (batchDeleting || selectedAids.isEmpty() || selectedFolderId <= 0L) return
        val aids = selectedAids.toList()
        val csv = aids.joinToString(",")
        val form = BiliCore.apiFavBatchDelBody(csv, selectedFolderId) ?: return
        batchDeleting = true
        updateSelectionBarState()
        scope.launch {
            val resp = BvHttpClient.rawPostResponse(BvEndpoints.FAV_BATCH_DEL, form).getOrNull()
            val result = resp?.let { BiliModels.parseActionResult(BiliCore.parseActionResult(it.body)) }
            batchDeleting = false
            if (result?.ok == true) {
                BiliCore.contentRemoveFavItems(csv)
                val removedSet = aids.toHashSet()
                val removedCount = items.count { it.video.aid in removedSet }
                items.removeAll { it.video.aid in removedSet }
                decrementSelectedFolderCount(removedCount)
                if (folders.firstOrNull()?.id == selectedFolderId) {
                    BvContentPreloader.updateFavoritesCache(folders, selectedFolderId, items, hasMore)
                }
                exitSelectionMode()
                if (items.isEmpty()) showEmptyFolderState()
                BvComponents.showToast(this@FavoritesPage, "已移出 $removedCount 个内容")
            } else {
                updateSelectionBarState()
                BvComponents.showToast(this@FavoritesPage, result?.message?.ifBlank { "批量移出失败" } ?: "批量移出失败", isError = true)
            }
        }
    }

    private fun decrementSelectedFolderCount(delta: Int) {
        if (delta <= 0) return
        val idx = folders.indexOfFirst { it.id == selectedFolderId }
        if (idx >= 0) {
            val cur = folders[idx]
            val nextCount = (cur.mediaCount - delta).coerceAtLeast(0)
            folders[idx] = cur.copy(mediaCount = nextCount)
            rightDetail.text = "${BvComponents.formatCount(nextCount.toLong())} 个内容"
            leftFolderAdapter.notifyDataSetChanged()
            stripFolderAdapter.notifyDataSetChanged()
        }
    }

    override fun onHostBackPressed(): Boolean {
        if (editingSelection) {
            exitSelectionMode()
            return true
        }
        return false
    }

    override fun onHostThemeChanged() {
        applyTheme()
    }

    override fun onHostDestroyed() {
        BvContentPreloader.removeFavoritesListener(preloadListener)
        BvContentPreloader.onFavoritesPageClosed()
        scope.cancel()
    }

    private fun applyActionPillsTheme() {
        multiSelectBtn.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(16f)
            setColor(BvTheme.color(if (editingSelection) ColorRole.Accent else ColorRole.ControlFill))
        }
        BvTheme.applyText(
            multiSelectBtn,
            TextRole.Button,
            if (editingSelection) ColorRole.OnAccent else ColorRole.TextPrimary,
        )
    }

    private fun applyBulkBarTheme() {
        BvComponents.styleSurfaceCard(bulkBar, radiusDp = BvTheme.Radius.PANEL, useTranslucentWhenWallpaper = false)
        bulkSelectAllBtn.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(16f)
            setColor(BvTheme.color(ColorRole.ControlFill))
        }
        BvTheme.applyText(bulkSelectAllBtn, TextRole.Button, ColorRole.TextPrimary)
        BvTheme.applyText(bulkCountLabel, TextRole.Meta, ColorRole.TextSecondary, monospacedDigits = true)
        bulkCancelBtn.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(16f)
            setColor(BvTheme.color(ColorRole.ControlFill))
        }
        BvTheme.applyText(bulkCancelBtn, TextRole.Button, ColorRole.TextSecondary)
        bulkRemoveBtn.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(18f)
            setColor(BvTheme.color(if (selectedAids.isNotEmpty()) ColorRole.Danger else ColorRole.ControlFill))
        }
        BvTheme.applyText(
            bulkRemoveBtn,
            TextRole.Button,
            if (selectedAids.isNotEmpty()) ColorRole.OnAccent else ColorRole.TextTertiary,
        )
    }

    private fun applyTheme() {
        BvBackgroundManager.applyOpaquePageBackdrop(this)
        BvComponents.applySubpageHeaderTheme(headerHolder)
        updateGridToggleIcon()
        applyActionPillsTheme()

        BvComponents.styleSurfaceCard(leftCard, radiusDp = BvTheme.Radius.PANEL, useTranslucentWhenWallpaper = true)
        BvTheme.applyText(leftCardTitle, TextRole.SectionTitle, ColorRole.TextPrimary)
        leftCardDivider.setBackgroundColor(BvTheme.color(ColorRole.Separator))

        BvComponents.styleSurfaceCard(rightCard, radiusDp = BvTheme.Radius.PANEL, useTranslucentWhenWallpaper = true)
        BvTheme.applyText(rightTitle, TextRole.SectionTitle, ColorRole.TextPrimary)
        BvTheme.applyText(rightDetail, TextRole.Meta, ColorRole.TextSecondary, monospacedDigits = true)
        rightHeaderDivider.setBackgroundColor(BvTheme.color(ColorRole.Separator))

        applyBulkBarTheme()
        stateOverlay.applyTheme()
        leftFolderRecycler.setItemViewCacheSize(0)
        leftFolderRecycler.recycledViewPool.clear()
        leftFolderRecycler.setItemViewCacheSize(2)
        leftFolderAdapter.notifyDataSetChanged()

        compactStrip.setItemViewCacheSize(0)
        compactStrip.recycledViewPool.clear()
        compactStrip.setItemViewCacheSize(2)
        stripFolderAdapter.notifyDataSetChanged()

        for (i in 0 until videoRecycler.childCount) {
            when (val child = videoRecycler.getChildAt(i)) {
                is VideoCardView -> child.applyTheme()
                is PersonalVideoRow -> child.applyTheme()
            }
        }
        videoRecycler.setItemViewCacheSize(0)
        videoRecycler.recycledViewPool.clear()
        videoRecycler.setItemViewCacheSize(2)
        videoAdapter.notifyDataSetChanged()
    }

    private inner class FolderListAdapter : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        override fun getItemCount(): Int = folders.size

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            val rowWrap = LinearLayout(parent.context).apply {
                orientation = LinearLayout.VERTICAL
                layoutParams = RecyclerView.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)
            }
            val row = LinearLayout(parent.context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                minimumHeight = BvTheme.dp(58)
                setPadding(BvTheme.dp(14), BvTheme.dp(10), BvTheme.dp(12), BvTheme.dp(10))
                BvComponents.applyPressFeedback(this)
            }
            val badge = FrameLayout(parent.context)
            val icon = ImageView(parent.context).apply {
                setImageResource(R.drawable.ic_folder_18)
            }
            badge.addView(icon, LayoutParams(BvTheme.dp(18), BvTheme.dp(18), Gravity.CENTER))
            row.addView(badge, LinearLayout.LayoutParams(BvTheme.dp(32), BvTheme.dp(32)).apply {
                marginEnd = BvTheme.dp(10)
            })

            val title = TextView(parent.context).apply {
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
            }
            row.addView(title, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))

            val count = TextView(parent.context).apply {
                maxLines = 1
            }
            row.addView(count, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
                marginStart = BvTheme.dp(8)
                marginEnd = BvTheme.dp(4)
            })

            val chevron = ImageView(parent.context).apply {
                setImageResource(R.drawable.ic_chevron_right_16)
            }
            row.addView(chevron, LinearLayout.LayoutParams(BvTheme.dp(16), BvTheme.dp(16)))
            val divider = View(parent.context)
            rowWrap.addView(row, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(58)))
            rowWrap.addView(divider, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 1).apply {
                marginStart = BvTheme.dp(56)
            })
            return object : RecyclerView.ViewHolder(rowWrap) {}
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
            val wrap = holder.itemView as LinearLayout
            val row = wrap.getChildAt(0) as LinearLayout
            val title = row.getChildAt(1) as TextView
            val count = row.getChildAt(2) as TextView
            val folder = folders[position]
            title.text = folder.title.ifEmpty { "收藏夹" }
            count.text = BvComponents.formatCount(folder.mediaCount.toLong())
            applyRowTheme(wrap, folder, position < folders.lastIndex)
            row.setOnClickListener { selectFolder(folder) }
        }

        override fun onViewAttachedToWindow(holder: RecyclerView.ViewHolder) {
            super.onViewAttachedToWindow(holder)
            val pos = holder.bindingAdapterPosition
            if (pos in folders.indices) {
                applyRowTheme(holder.itemView as LinearLayout, folders[pos], pos < folders.lastIndex)
            }
        }

        private fun applyRowTheme(wrap: LinearLayout, folder: FavFolder, showDivider: Boolean) {
            val row = wrap.getChildAt(0) as LinearLayout
            val badge = row.getChildAt(0) as FrameLayout
            val icon = badge.getChildAt(0) as ImageView
            val title = row.getChildAt(1) as TextView
            val count = row.getChildAt(2) as TextView
            val chevron = row.getChildAt(3) as ImageView
            val divider = wrap.getChildAt(1)

            val selected = folder.id == selectedFolderId
            row.setBackgroundColor(if (selected) BvTheme.color(ColorRole.AccentSoft) else Color.TRANSPARENT)
            badge.background = GradientDrawable().apply {
                cornerRadius = BvTheme.dpF(BvTheme.Radius.CONTROL)
                setColor(BvTheme.color(if (selected) ColorRole.Accent else ColorRole.ControlFill))
            }
            icon.setColorFilter(BvTheme.color(if (selected) ColorRole.OnAccent else ColorRole.Accent))
            BvTheme.applyText(title, TextRole.Body, if (selected) ColorRole.AccentText else ColorRole.TextPrimary)
            BvTheme.applyText(count, TextRole.Micro, if (selected) ColorRole.AccentText else ColorRole.TextTertiary, monospacedDigits = true)
            chevron.setColorFilter(BvTheme.color(if (selected) ColorRole.AccentText else ColorRole.TextTertiary))

            divider.visibility = if (showDivider) View.VISIBLE else View.GONE
            divider.setBackgroundColor(BvTheme.color(ColorRole.Separator))
        }
    }

    private inner class FolderStripAdapter : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        override fun getItemCount(): Int = folders.size

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            val chip = TextView(parent.context).apply {
                gravity = Gravity.CENTER
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
                setPadding(BvTheme.dp(14), 0, BvTheme.dp(14), 0)
                BvComponents.applyPressFeedback(this)
                layoutParams = RecyclerView.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(32)).apply {
                    marginEnd = BvTheme.dp(8)
                    topMargin = BvTheme.dp(6)
                }
            }
            return object : RecyclerView.ViewHolder(chip) {}
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
            val chip = holder.itemView as TextView
            val folder = folders[position]
            chip.text = "${folder.title.ifEmpty { "收藏夹" }} ${folder.mediaCount}"
            applyChipTheme(chip, folder)
            chip.setOnClickListener { selectFolder(folder) }
        }

        override fun onViewAttachedToWindow(holder: RecyclerView.ViewHolder) {
            super.onViewAttachedToWindow(holder)
            val pos = holder.bindingAdapterPosition
            if (pos in folders.indices) {
                applyChipTheme(holder.itemView as TextView, folders[pos])
            }
        }

        private fun applyChipTheme(chip: TextView, folder: FavFolder) {
            val selected = folder.id == selectedFolderId
            chip.background = GradientDrawable().apply {
                cornerRadius = BvTheme.dpF(16f)
                setColor(BvTheme.color(if (selected) ColorRole.AccentSoft else ColorRole.ControlFill))
            }
            BvTheme.applyText(chip, TextRole.Button, if (selected) ColorRole.AccentText else ColorRole.TextPrimary)
        }
    }

    private inner class FavVideoAdapter : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        override fun getItemCount(): Int = items.size

        override fun getItemViewType(position: Int): Int = if (gridMode) 1 else 0

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            val view: View = if (viewType == 1) {
                VideoCardView(parent.context).apply {
                    layoutParams = RecyclerView.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)
                }
            } else {
                PersonalVideoRow(parent.context).apply {
                    layoutParams = RecyclerView.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)
                }
            }
            return object : RecyclerView.ViewHolder(view) {}
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int, payloads: MutableList<Any>) {
            if (payloads.contains(VideoCardView.PAYLOAD_SELECTION)) {
                val item = items.getOrNull(position) ?: return
                val isSelected = item.video.aid > 0L && item.video.aid in selectedAids
                when (val v = holder.itemView) {
                    is VideoCardView -> v.updateSelectionState(editingSelection, isSelected, animated = true)
                    is PersonalVideoRow -> v.setEditingSelection(editingSelection, isSelected, animated = true)
                }
                return
            }
            super.onBindViewHolder(holder, position, payloads)
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
            val item = items[position]
            val aid = item.video.aid
            val isSelected = aid > 0L && aid in selectedAids
            if (holder.itemViewType == 1) {
                val card = holder.itemView as VideoCardView
                if (expectedCoverW > 0 && expectedCoverH > 0) {
                    card.setExpectedCoverSize(expectedCoverW, expectedCoverH)
                }
                card.bind(
                    item = item.video,
                    mode = VideoCardView.DisplayMode.PERSONAL,
                    editing = editingSelection,
                    selected = isSelected,
                    onClick = { v ->
                        if (editingSelection) toggleAidSelected(v.aid) else onOpenVideo(v)
                    },
                    onRemove = null,
                    onLongPress = { v -> enterSelectionMode(v.aid) },
                )
            } else {
                val metaParts = buildList {
                    if (item.video.authorName.isNotEmpty()) add(item.video.authorName)
                    if (item.video.viewCount > 0) add("${BvComponents.formatCount(item.video.viewCount)} 播放")
                    if (item.favTime > 0) {
                        val d = BvComponents.formatDate(item.favTime)
                        if (d.isNotEmpty()) add("收藏于 $d")
                    }
                }
                (holder.itemView as PersonalVideoRow).bind(
                    video = item.video,
                    metaText = metaParts.joinToString(" · "),
                    progressSeconds = 0L,
                    durationSeconds = item.video.durationSeconds,
                    showProgress = false,
                    primaryActionTitle = "",
                    editing = editingSelection,
                    selected = isSelected,
                    onRowClick = {
                        if (editingSelection) toggleAidSelected(aid) else onOpenVideo(item.video)
                    },
                    onRemove = null,
                    onLongPress = { enterSelectionMode(aid) },
                )
            }
        }

        override fun onViewAttachedToWindow(holder: RecyclerView.ViewHolder) {
            super.onViewAttachedToWindow(holder)
            when (val v = holder.itemView) {
                is VideoCardView -> v.syncThemeIfNeeded()
                is PersonalVideoRow -> v.applyTheme()
            }
        }
    }

    private class GridSpacingDecoration : RecyclerView.ItemDecoration() {
        var cols: Int = 3
        var gridMode: Boolean = true
        override fun getItemOffsets(outRect: Rect, view: View, parent: RecyclerView, state: RecyclerView.State) {
            if (!gridMode) return
            val pos = parent.getChildAdapterPosition(view)
            if (pos < 0) return
            val lp = view.layoutParams as? GridLayoutManager.LayoutParams
            val spanIndex = lp?.spanIndex ?: (pos % cols)
            val gap = BvTheme.dp(BvTheme.Layout.GRID_GAP)
            outRect.left = spanIndex * gap / cols
            outRect.right = gap - (spanIndex + 1) * gap / cols
            outRect.bottom = BvTheme.dp(BvTheme.Layout.GRID_GAP)
        }
    }
}
