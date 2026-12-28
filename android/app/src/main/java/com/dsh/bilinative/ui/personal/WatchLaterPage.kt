package com.dsh.bilinative.ui.personal

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.text.Editable
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.animation.PathInterpolator
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.recyclerview.widget.DefaultItemAnimator
import androidx.recyclerview.widget.GridLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.dsh.bilinative.R
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.AccountsSnapshot
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.BvContentPreloader
import com.dsh.bilinative.core.LaterItem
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
import com.dsh.bilinative.ui.common.BvFilterPillBar
import com.dsh.bilinative.ui.common.BvSwipeRefreshLayout
import com.dsh.bilinative.ui.common.PopInterceptable
import com.dsh.bilinative.ui.common.ProgressiveTopBlurLayout
import com.dsh.bilinative.ui.common.StateOverlayView
import com.dsh.bilinative.ui.feed.VideoCardView
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import java.util.Locale
import kotlin.math.abs

/**
 * 1:1 port of iOS `BNWatchLaterViewController`:
 * - Subpage header ("稍后再看" + "{N} 个视频" + "多选"/"完成" pill + ic_list_20/ic_layout_grid_20)
 * - 3-tier responsive collapsible toolbar with `BvFilterPillBar(["全部", "未看完"])` + `"搜索稍后再看"`
 * - `progress == -1L` treated as 100% completed (`1f`), `progress == 0L` hides progress track
 * - 0.45s long-press & button multi-select + floating 56dp bulk remove bar + confirm alert
 * - List mode with "▶ 播放" pill and "保存于 yyyy-MM-dd"
 */
class WatchLaterPage(
    context: Context,
    private val onBack: () -> Unit,
    private val onOpenVideo: (VideoCardItem) -> Unit,
) : FrameLayout(context), PopInterceptable, AccountSession.MainAccountListener {

    private companion object {
        const val PREF_NAME = "biliview_prefs"
        const val PREF_SHARED_GRID = "BiliViewPersonalGridMode"
        const val PREF_LEGACY_LATER_GRID = "BiliViewLaterGridMode"
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val prefs = context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)

    private val rootCol = FrameLayout(context)
    private val headerHolder = BvComponents.createSubpageHeader(context, "稍后再看", "", maxWidthDp = 920) {
        if (!onHostBackPressed()) onBack()
    }
    private val headerHelper = com.dsh.bilinative.ui.common.CollapsibleHeaderHelper(headerHolder.root, extraGapDp = 0)
    private val multiSelectBtn = TextView(context)
    private val gridToggleBtn = ImageView(context)

    // 3-tier responsive toolbar (maxW=920dp)
    private val toolbarHost = FrameLayout(context)
    private val toolbarInner = LinearLayout(context)
    private val filterBar = BvFilterPillBar(context)
    private val searchBox = LinearLayout(context)
    private val searchIcon = ImageView(context)
    private val searchInput = EditText(context)
    private val searchClearBtn = ImageView(context)
    private val toolbarDivider = View(context)

    // Content area (maxW=920dp)
    private val bodyHost = object : FrameLayout(context) {
        override fun drawChild(canvas: Canvas, child: View, drawingTime: Long): Boolean {
            if (child === listWrap && toolbarHost.visibility == View.VISIBLE) {
                val clipTop = (toolbarHost.bottom + toolbarHost.translationY).coerceIn(0f, height.toFloat())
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
    private val listWrap = FrameLayout(context)
    private val swipeRefresh = BvSwipeRefreshLayout(context)
    private val blurLayout = ProgressiveTopBlurLayout(context)
    private val recycler = RecyclerView(context)
    private val gridLayoutManager = GridLayoutManager(context, 3)
    private val spacingDecoration = GridSpacingDecoration()
    private val stateOverlay = StateOverlayView(context)

    // Floating 56dp bulk remove bar
    private val bulkBar = LinearLayout(context)
    private val bulkSelectAllBtn = TextView(context)
    private val bulkCountLabel = TextView(context)
    private val bulkCancelBtn = TextView(context)
    private val bulkRemoveBtn = TextView(context)

    private val items = ArrayList<LaterItem>()
    private val filteredItems = ArrayList<LaterItem>()
    private val selectedAids = LinkedHashSet<Long>()
    private val adapter = LaterAdapter()

    private var hasMore = false
    private var loading = false
    private var batchDeleting = false
    private var editingSelection = false
    private var filterIndex = 0 // 0=全部, 1=未看完
    private var searchQuery = ""
    private var toolbarCollapsed = false
    private var headerCollapseOffset = 0f
    private var toolbarCollapseProgress = 0f
    private var toolbarCollapseAnim: ValueAnimator? = null
    private var scrollDeltaAcc = 0
    private var toolbarHeightPx = 0
    private var twoRowToolbar = false
    private var gridMode = if (prefs.contains(PREF_SHARED_GRID)) {
        prefs.getBoolean(PREF_SHARED_GRID, true)
    } else {
        prefs.getBoolean(PREF_LEGACY_LATER_GRID, true)
    }

    private var topInsetPx = 0
    private var bottomInsetPx = 0
    private var lastWidthPx = 0
    private val preloadListener: () -> Unit = {
        post {
            if (isAttachedToWindow && items.isEmpty() && !loading) {
                if (!hydrateFromPreloader()) loadLater(reset = true)
            }
        }
    }

    init {
        isClickable = true

        val headerRow = (headerHolder.root as ViewGroup).getChildAt(0) as LinearLayout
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
        // Attached into rootCol below after toolbar setup

        // Responsive collapsible toolbar
        filterBar.setTitles(listOf("全部", "未看完"))
        filterBar.onSelectionChanged = { idx ->
            filterIndex = idx
            rebuildFilteredItems()
        }

        searchBox.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(10), 0, BvTheme.dp(8), 0)
        }
        searchIcon.setImageResource(R.drawable.ic_search_16)
        searchBox.addView(searchIcon, LinearLayout.LayoutParams(BvTheme.dp(16), BvTheme.dp(16)).apply {
            marginEnd = BvTheme.dp(6)
        })
        searchInput.apply {
            hint = "搜索稍后再看"
            background = null
            maxLines = 1
            isSingleLine = true
            imeOptions = EditorInfo.IME_ACTION_SEARCH
            setPadding(0, 0, 0, 0)
            addTextChangedListener(object : TextWatcher {
                override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
                override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
                override fun afterTextChanged(s: Editable?) {
                    val q = s?.toString()?.trim().orEmpty()
                    searchClearBtn.visibility = if (q.isNotEmpty()) View.VISIBLE else View.GONE
                    if (q != searchQuery) {
                        searchQuery = q
                        rebuildFilteredItems()
                    }
                }
            })
        }
        searchBox.addView(searchInput, LinearLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, 1f))
        searchClearBtn.apply {
            setImageResource(R.drawable.ic_close_16)
            setPadding(BvTheme.dp(6), BvTheme.dp(6), BvTheme.dp(6), BvTheme.dp(6))
            visibility = View.GONE
            BvComponents.applyPressFeedback(this)
            setOnClickListener { searchInput.setText("") }
        }
        searchBox.addView(searchClearBtn, LinearLayout.LayoutParams(BvTheme.dp(28), BvTheme.dp(28)))

        toolbarInner.orientation = LinearLayout.VERTICAL
        toolbarHost.addView(
            toolbarInner,
            LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER_HORIZONTAL),
        )
        toolbarHost.addView(toolbarDivider, LayoutParams(LayoutParams.MATCH_PARENT, 1, Gravity.BOTTOM))
        toolbarHost.addOnLayoutChangeListener { _, _, top, _, bottom, _, _, _, _ ->
            val h = (bottom - top).coerceAtLeast(0)
            if (h > 0 && h != toolbarHeightPx) {
                toolbarHeightPx = h
                updateBottomPadding()
                applyToolbarTransform()
            }
        }

        // List / grid
        swipeRefresh.setOnRefreshListener { loadLater(reset = true) }
        swipeRefresh.setOnChildScrollUpCallback { _, _ -> recycler.canScrollVertically(-1) }
        recycler.apply {
            layoutManager = gridLayoutManager
            adapter = adapterRef()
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
                    if (searchQuery.isEmpty() && !searchInput.hasFocus() && filteredItems.isNotEmpty()) {
                        val offset = rv.computeVerticalScrollOffset()
                        if (offset <= BvTheme.dp(16)) {
                            scrollDeltaAcc = 0
                            setToolbarCollapsed(false)
                        } else {
                            if ((dy > 0 && scrollDeltaAcc < 0) || (dy < 0 && scrollDeltaAcc > 0)) {
                                scrollDeltaAcc = 0
                            }
                            scrollDeltaAcc += dy
                            if (!toolbarCollapsed && scrollDeltaAcc > BvTheme.dp(24) && offset > BvTheme.dp(48)) {
                                scrollDeltaAcc = 0
                                setToolbarCollapsed(true)
                            } else if (toolbarCollapsed && scrollDeltaAcc < -BvTheme.dp(32) && rv.scrollState == RecyclerView.SCROLL_STATE_DRAGGING) {
                                scrollDeltaAcc = 0
                                setToolbarCollapsed(false)
                            }
                        }
                    }
                    if (dy <= 0 || loading || !hasMore) return
                    val last = gridLayoutManager.findLastVisibleItemPosition()
                    if (last >= filteredItems.size - 8) loadLater(reset = false)
                }
            })
        }
        val contentInner = FrameLayout(context)
        blurLayout.attachRecyclerView(recycler)
        blurLayout.addView(recycler, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        contentInner.addView(blurLayout, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        contentInner.addView(stateOverlay, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        swipeRefresh.addView(contentInner, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        listWrap.addView(
            swipeRefresh,
            LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT, Gravity.CENTER_HORIZONTAL),
        )
        bodyHost.addView(listWrap, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        bodyHost.addView(toolbarHost, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.TOP))
        rootCol.addView(bodyHost, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        rootCol.addView(headerHolder.root, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.TOP))
        headerHelper.attachRecyclerView(
            recyclerView = recycler,
            applyAutoTopPadding = false,
            onCollapseChanged = { offset ->
                headerCollapseOffset = offset
                applyToolbarTransform()
            },
        ) { updateBottomPadding() }
        addView(rootCol, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        // Floating 56dp bulk remove bar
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

        BvContentPreloader.onLaterPageOpened()
        updateResponsiveLayout(resources.configuration.screenWidthDp.toFloat())
        applyTheme()
        when {
            !AccountSession.isMainLoggedIn() -> loadLater(reset = true)
            hydrateFromPreloader() -> Unit
            BvContentPreloader.isLaterInFlight() -> {
                if (items.isEmpty()) stateOverlay.showLoading("正在加载稍后再看…")
                BvContentPreloader.addLaterListener(preloadListener)
            }
            else -> loadLater(reset = true)
        }
    }

    private fun hydrateFromPreloader(): Boolean {
        val cached = BvContentPreloader.peekLater(AccountSession.mainMid()) ?: return false
        BvContentPreloader.removeLaterListener(preloadListener)
        hasMore = cached.hasMore
        items.clear()
        items.addAll(cached.items)
        rebuildFilteredItems()
        return true
    }

    private fun adapterRef(): LaterAdapter = adapter

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        AccountSession.addMainListener(this)
    }

    override fun onDetachedFromWindow() {
        AccountSession.removeMainListener(this)
        super.onDetachedFromWindow()
    }

    override fun onMainAccountChanged(snapshot: AccountsSnapshot) {
        post { loadLater(reset = true) }
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w > 0 && w != lastWidthPx) {
            lastWidthPx = w
            headerHelper.reset()
            val d = resources.displayMetrics.density
            post {
                if (isAttachedToWindow) {
                    updateResponsiveLayout(w / d)
                    requestLayout()
                }
            }
        }
    }

    fun applyInsets(topPx: Int, bottomPx: Int) {
        topInsetPx = topPx
        bottomInsetPx = bottomPx
        val side = if (width >= BvTheme.dp(760)) BvTheme.dp(BvTheme.Layout.EDGE_WIDE) else BvTheme.dp(BvTheme.Layout.EDGE_COMPACT)
        headerHolder.root.setPadding(side, topPx + BvTheme.dp(8), side, BvTheme.dp(4))
        updateBottomPadding()
    }

    private fun effectiveToolbarHeightPx(): Int {
        if (!AccountSession.isMainLoggedIn()) return 0
        if (toolbarHeightPx > 0) return toolbarHeightPx
        return BvTheme.dp(if (twoRowToolbar) 86 else 46)
    }

    private fun updateBottomPadding() {
        val d = resources.displayMetrics.density
        val wDp = if (width > 0) width / d else resources.configuration.screenWidthDp.toFloat()
        val edge = BvTheme.dp(if (wDp < 460f) BvTheme.Layout.EDGE_COMPACT else BvTheme.Layout.EDGE_WIDE)
        val headerH = headerHelper.desiredTopPaddingPx().coerceAtLeast(topInsetPx + BvTheme.dp(56))
        (toolbarHost.layoutParams as? LayoutParams)?.let { lp ->
            if (lp.topMargin != headerH) {
                lp.topMargin = headerH
                toolbarHost.layoutParams = lp
            }
        }
        val topPad = headerH + effectiveToolbarHeightPx() + BvTheme.dp(10)
        val barExtra = if (editingSelection) BvTheme.dp(76) else 0
        recycler.setPadding(edge, topPad, edge, bottomInsetPx + BvTheme.dp(24) + barExtra)
        blurLayout.bottomEdgeOcclusionPx = if (editingSelection) BvTheme.dp(68) else 0
        swipeRefresh.setProgressViewOffset(false, topPad, topPad + BvTheme.dp(48))
        val lp = bulkBar.layoutParams as LayoutParams
        val maxBulk = BvTheme.dp(620)
        lp.width = if (width > maxBulk + BvTheme.dp(40)) maxBulk else LayoutParams.MATCH_PARENT
        lp.bottomMargin = bottomInsetPx + BvTheme.dp(14)
        bulkBar.layoutParams = lp
    }

    private fun updateResponsiveLayout(widthDp: Float) {
        val edge = BvTheme.dp(if (widthDp < 460f) BvTheme.Layout.EDGE_COMPACT else BvTheme.Layout.EDGE_WIDE)
        val maxW = BvTheme.dp(920)
        val availPx = if (width > 0) width else BvTheme.dp(widthDp.toInt())
        val cappedW = availPx.coerceAtMost(maxW)

        toolbarInner.layoutParams = (toolbarInner.layoutParams as LayoutParams).apply {
            width = cappedW
            gravity = Gravity.CENTER_HORIZONTAL
        }
        toolbarInner.setPadding(edge, BvTheme.dp(6), edge, BvTheme.dp(8))

        swipeRefresh.layoutParams = (swipeRefresh.layoutParams as LayoutParams).apply {
            width = cappedW
            gravity = Gravity.CENTER_HORIZONTAL
        }

        val wantTwoRow = widthDp < 520f
        if (toolbarInner.childCount == 0 || wantTwoRow != twoRowToolbar) {
            twoRowToolbar = wantTwoRow
            rebuildToolbarRows()
        }

        gridLayoutManager.spanCount = spanCountForMode(widthDp)
        spacingDecoration.cols = gridLayoutManager.spanCount
        spacingDecoration.gridMode = gridMode
        val cols = gridLayoutManager.spanCount.coerceAtLeast(1)
        val usableW = (cappedW - edge * 2 - BvTheme.dp(BvTheme.Layout.GRID_GAP) * (cols - 1)).coerceAtLeast(160)
        expectedCoverW = usableW / cols
        expectedCoverH = (expectedCoverW * 9f / 16f).toInt().coerceAtLeast(90)
        updateBottomPadding()
        recycler.invalidateItemDecorations()
    }

    private var expectedCoverW = 0
    private var expectedCoverH = 0

    private fun rebuildToolbarRows() {
        toolbarInner.removeAllViews()
        (filterBar.parent as? ViewGroup)?.removeView(filterBar)
        (searchBox.parent as? ViewGroup)?.removeView(searchBox)

        if (twoRowToolbar) {
            toolbarInner.orientation = LinearLayout.VERTICAL
            toolbarInner.addView(
                filterBar,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(32)).apply {
                    bottomMargin = BvTheme.dp(8)
                },
            )
            toolbarInner.addView(
                searchBox,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(32)),
            )
        } else {
            toolbarInner.orientation = LinearLayout.HORIZONTAL
            toolbarInner.gravity = Gravity.CENTER_VERTICAL
            toolbarInner.addView(
                filterBar,
                LinearLayout.LayoutParams(0, BvTheme.dp(32), 1f).apply {
                    marginEnd = BvTheme.dp(12)
                },
            )
            toolbarInner.addView(
                searchBox,
                LinearLayout.LayoutParams(BvTheme.dp(240), BvTheme.dp(32)),
            )
        }
    }

    private fun applyToolbarTransform() {
        val headerBase = headerHelper.desiredTopPaddingPx().toFloat()
        val h = effectiveToolbarHeightPx().coerceAtLeast(1).toFloat()
        val expandedTy = -headerCollapseOffset
        val collapsedTy = -(h + headerBase)
        toolbarHost.translationY = expandedTy + (collapsedTy - expandedTy) * toolbarCollapseProgress
        toolbarHost.alpha = (1f - toolbarCollapseProgress).coerceIn(0f, 1f)
        bodyHost.invalidate()
    }

    private fun setToolbarCollapsed(collapsed: Boolean) {
        if (toolbarCollapsed == collapsed) return
        toolbarCollapsed = collapsed
        val loggedIn = AccountSession.isMainLoggedIn()
        if (!loggedIn) {
            toolbarCollapseAnim?.cancel()
            toolbarCollapseProgress = 0f
            toolbarHost.visibility = View.GONE
            return
        }
        val target = if (collapsed) 1f else 0f
        toolbarCollapseAnim?.cancel()
        if (!collapsed) {
            toolbarHost.visibility = View.VISIBLE
        }
        toolbarHost.isEnabled = !collapsed
        if (BvTheme.reduceMotion || !isAttachedToWindow) {
            toolbarCollapseProgress = target
            applyToolbarTransform()
            toolbarHost.visibility = if (collapsed) View.INVISIBLE else View.VISIBLE
            return
        }
        val start = toolbarCollapseProgress
        toolbarCollapseAnim = ValueAnimator.ofFloat(start, target).apply {
            duration = BvTheme.Motion.FADE_MS
            addUpdateListener { anim ->
                toolbarCollapseProgress = anim.animatedValue as Float
                applyToolbarTransform()
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    if (toolbarCollapsed) {
                        toolbarHost.visibility = View.INVISIBLE
                    }
                    applyToolbarTransform()
                }
            })
            start()
        }
    }

    private fun spanCountForMode(widthDp: Float = resources.configuration.screenWidthDp.toFloat()): Int {
        if (!gridMode) return 1
        return when {
            widthDp >= 760f -> 3
            widthDp >= 520f -> 2
            else -> 1
        }
    }

    private fun toggleGridMode() {
        gridMode = !gridMode
        prefs.edit()
            .putBoolean(PREF_SHARED_GRID, gridMode)
            .putBoolean(PREF_LEGACY_LATER_GRID, gridMode)
            .apply()
        val d = resources.displayMetrics.density
        val wDp = if (width > 0) width / d else resources.configuration.screenWidthDp.toFloat()
        gridLayoutManager.spanCount = spanCountForMode(wDp)
        spacingDecoration.cols = gridLayoutManager.spanCount
        spacingDecoration.gridMode = gridMode
        updateGridToggleIcon()
        recycler.invalidateItemDecorations()
        adapter.notifyDataSetChanged()
        blurLayout.invalidate()
        if (!BvTheme.reduceMotion && recycler.isAttachedToWindow) {
            recycler.animate().cancel()
            recycler.alpha = 0.35f
            recycler.animate().alpha(1f).setDuration(BvTheme.Motion.RELEASE_MS).start()
        }
    }

    private fun updateGridToggleIcon() {
        gridToggleBtn.setImageResource(if (gridMode) R.drawable.ic_list_20 else R.drawable.ic_layout_grid_20)
        BvComponents.tintIcon(gridToggleBtn, ColorRole.TextSecondary)
    }

    private fun isItemCompleted(item: LaterItem): Boolean {
        return item.progress == -1L ||
            (item.video.durationSeconds > 0L && item.progress >= item.video.durationSeconds - 2L)
    }

    private fun loadLater(reset: Boolean) {
        if (!AccountSession.isMainLoggedIn()) {
            items.clear()
            filteredItems.clear()
            exitSelectionMode()
            adapter.notifyDataSetChanged()
            swipeRefresh.isRefreshing = false
            updateHeaderState()
            stateOverlay.showState(
                isError = false,
                title = "登录后使用稍后再看",
                message = "在视频详情页点按“稍后再看”，内容会同步到账号。",
                buttonText = "登录",
                onAction = { QrLoginDialog(context, AccountSession.snapshot().mainSlot).show() },
            )
            return
        }
        if (loading || (!reset && !hasMore)) return
        loading = true
        if (reset) {
            BiliCore.contentResetLaterList()
            if (items.isEmpty()) stateOverlay.showLoading("正在加载稍后再看…")
        }
        scope.launch {
            val url = BiliCore.contentLaterUrl()
            if (url.isNullOrBlank()) {
                loading = false
                swipeRefresh.isRefreshing = false
                rebuildFilteredItems()
                return@launch
            }
            val body = BvHttpClient.rawGet(url).getOrElse {
                loading = false
                swipeRefresh.isRefreshing = false
                if (items.isEmpty()) {
                    stateOverlay.showState(
                        isError = true,
                        title = "稍后再看没能加载出来",
                        message = it.message ?: "请检查网络后重试",
                        buttonText = "重新加载",
                        onAction = { loadLater(true) },
                    )
                }
                return@launch
            }
            val parsedJson = BiliCore.contentIngestLater(body)
            loading = false
            swipeRefresh.isRefreshing = false
            if (parsedJson == null) {
                if (items.isEmpty()) {
                    stateOverlay.showState(
                        isError = true,
                        title = "稍后再看解析失败",
                        message = BiliCore.lastError().ifBlank { "请稍后重试" },
                        buttonText = "重新加载",
                        onAction = { loadLater(true) },
                    )
                }
                return@launch
            }
            val snap = BiliModels.parseLaterSnapshot(parsedJson)
            hasMore = snap.hasMore
            items.clear()
            items.addAll(snap.items)
            BvContentPreloader.updateLaterCache(items, hasMore)
            rebuildFilteredItems()
        }
    }

    private fun rebuildFilteredItems() {
        filteredItems.clear()
        val q = searchQuery.lowercase(Locale.ROOT)
        for (item in items) {
            if (filterIndex == 1 && isItemCompleted(item)) continue
            if (q.isNotEmpty()) {
                val hitTitle = item.video.title.lowercase(Locale.ROOT).contains(q)
                val hitAuthor = item.video.authorName.lowercase(Locale.ROOT).contains(q)
                if (!hitTitle && !hitAuthor) continue
            }
            filteredItems.add(item)
        }

        updateHeaderState()
        if (filteredItems.isEmpty()) {
            val isFiltered = filterIndex != 0 || searchQuery.isNotEmpty()
            stateOverlay.showState(
                isError = false,
                title = if (isFiltered) "没有符合条件的视频" else "稍后再看是空的",
                message = if (isFiltered) "可以切换筛选或清除搜索词试试。" else "在视频详情页点按“稍后再看”即可添加。",
                buttonText = if (isFiltered) "重置筛选" else "重新加载",
                onAction = {
                    if (isFiltered) {
                        filterIndex = 0
                        filterBar.setSelectedIndex(0, notify = false)
                        searchInput.setText("")
                        rebuildFilteredItems()
                    } else {
                        loadLater(true)
                    }
                },
            )
        } else {
            stateOverlay.hideAll()
        }
        adapter.notifyDataSetChanged()
        blurLayout.invalidate()
    }

    private fun updateHeaderState() {
        val loggedIn = AccountSession.isMainLoggedIn()
        val count = items.size
        headerHolder.detailView.text = if (loggedIn && count > 0) "$count 个视频" else ""
        headerHolder.detailView.visibility = if (loggedIn && count > 0) View.VISIBLE else View.GONE
        multiSelectBtn.visibility = if (loggedIn && items.isNotEmpty()) View.VISIBLE else View.GONE
        multiSelectBtn.text = if (editingSelection) "完成" else "多选"
        toolbarHost.visibility = when {
            !loggedIn -> View.GONE
            toolbarCollapsed -> View.INVISIBLE
            else -> View.VISIBLE
        }
        updateBottomPadding()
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
        updateHeaderState()
        updateSelectionBarState()
        updateBottomPadding()
        animateBulkBar(true)
        adapter.notifyItemRangeChanged(0, filteredItems.size, VideoCardView.PAYLOAD_SELECTION)
    }

    private fun exitSelectionMode() {
        if (!editingSelection && selectedAids.isEmpty()) return
        editingSelection = false
        selectedAids.clear()
        updateHeaderState()
        updateBottomPadding()
        animateBulkBar(false)
        adapter.notifyItemRangeChanged(0, filteredItems.size, VideoCardView.PAYLOAD_SELECTION)
    }

    private fun toggleAidSelected(aid: Long) {
        if (aid <= 0L) return
        if (!selectedAids.add(aid)) {
            selectedAids.remove(aid)
        }
        updateSelectionBarState()
        val idx = filteredItems.indexOfFirst { it.video.aid == aid }
        if (idx >= 0) {
            adapter.notifyItemChanged(idx, VideoCardView.PAYLOAD_SELECTION)
        } else {
            adapter.notifyItemRangeChanged(0, filteredItems.size, VideoCardView.PAYLOAD_SELECTION)
        }
    }

    private fun toggleSelectAll() {
        val all = filteredItems.mapNotNull { it.video.aid.takeIf { id -> id > 0L } }
        if (all.isNotEmpty() && selectedAids.size >= all.size) {
            selectedAids.clear()
        } else {
            selectedAids.clear()
            selectedAids.addAll(all)
        }
        updateSelectionBarState()
        adapter.notifyItemRangeChanged(0, filteredItems.size, VideoCardView.PAYLOAD_SELECTION)
    }

    private fun updateSelectionBarState() {
        val count = selectedAids.size
        val totalSelectable = filteredItems.count { it.video.aid > 0L }
        bulkSelectAllBtn.text = if (totalSelectable > 0 && count >= totalSelectable) "取消全选" else "全选"
        bulkCountLabel.text = "已选 $count 项"
        bulkRemoveBtn.text = if (count > 0) "移出 ($count)" else "移出"
        bulkRemoveBtn.isEnabled = count > 0 && !batchDeleting
        bulkRemoveBtn.alpha = if (count > 0 && !batchDeleting) 1f else 0.45f
        applyBulkBarTheme()
    }

    private fun confirmSingleRemove(item: LaterItem) {
        BvDialog.confirm(
            context = context,
            title = "移出稍后再看",
            message = "确定将“${item.video.title}”移出稍后再看吗？",
            confirmText = "确认移出",
            cancelText = "取消",
            destructive = true,
        ) {
            performSingleRemove(item)
        }
    }

    private fun performSingleRemove(item: LaterItem) {
        val aid = item.video.aid
        if (aid <= 0L) return
        val form = BiliCore.apiLaterBody(aid, 0) ?: return
        scope.launch {
            val resp = BvHttpClient.rawPostResponse(BvEndpoints.LATER_DEL, form).getOrNull()
            val ok = resp?.let { BiliModels.parseActionResult(BiliCore.parseActionResult(it.body)).ok } == true
            if (ok) {
                BiliCore.contentRemoveLaterItem(aid)
                items.removeAll { it.video.aid == aid }
                BvContentPreloader.updateLaterCache(items, hasMore)
                rebuildFilteredItems()
                BvComponents.showToast(this@WatchLaterPage, "已移出稍后再看")
            } else {
                BvComponents.showToast(this@WatchLaterPage, "移出失败", isError = true)
            }
        }
    }

    private fun confirmBatchRemove() {
        if (batchDeleting || selectedAids.isEmpty()) return
        val count = selectedAids.size
        BvDialog.confirm(
            context = context,
            title = "批量移出稍后再看",
            message = "确定将选中的 $count 个视频移出稍后再看吗？",
            confirmText = "确认移出",
            cancelText = "取消",
            destructive = true,
        ) {
            performBatchRemove()
        }
    }

    private fun performBatchRemove() {
        if (batchDeleting || selectedAids.isEmpty()) return
        val aids = selectedAids.toList()
        batchDeleting = true
        updateSelectionBarState()
        scope.launch {
            val removed = HashSet<Long>()
            for (aid in aids) {
                val form = BiliCore.apiLaterBody(aid, 0) ?: continue
                val resp = BvHttpClient.rawPostResponse(BvEndpoints.LATER_DEL, form).getOrNull()
                val ok = resp?.let { BiliModels.parseActionResult(BiliCore.parseActionResult(it.body)).ok } == true
                if (ok) {
                    BiliCore.contentRemoveLaterItem(aid)
                    removed.add(aid)
                }
            }
            batchDeleting = false
            if (removed.isNotEmpty()) {
                items.removeAll { it.video.aid in removed }
                selectedAids.removeAll(removed)
                BvContentPreloader.updateLaterCache(items, hasMore)
                rebuildFilteredItems()
            }
            if (removed.size < aids.size) {
                updateSelectionBarState()
                BvComponents.showToast(this@WatchLaterPage, "部分视频移出失败，请重试", isError = true)
            } else {
                exitSelectionMode()
                BvComponents.showToast(this@WatchLaterPage, "已移出 ${removed.size} 个视频")
            }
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
        toolbarCollapseAnim?.cancel()
        BvContentPreloader.removeLaterListener(preloadListener)
        BvContentPreloader.onLaterPageClosed()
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

        filterBar.applyTheme()
        searchBox.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(16f)
            setColor(BvTheme.color(ColorRole.ControlFill))
        }
        searchIcon.setColorFilter(BvTheme.color(ColorRole.TextTertiary))
        BvTheme.applyText(searchInput, TextRole.Body, ColorRole.TextPrimary)
        searchInput.setHintTextColor(BvTheme.color(ColorRole.TextTertiary))
        searchClearBtn.setColorFilter(BvTheme.color(ColorRole.TextSecondary))
        toolbarDivider.setBackgroundColor(BvTheme.color(ColorRole.Separator))

        applyBulkBarTheme()
        stateOverlay.applyTheme()
        blurLayout.invalidateBackdropAndBlur()
        for (i in 0 until recycler.childCount) {
            when (val child = recycler.getChildAt(i)) {
                is VideoCardView -> child.applyTheme()
                is PersonalVideoRow -> child.applyTheme()
            }
        }
        recycler.setItemViewCacheSize(0)
        recycler.recycledViewPool.clear()
        recycler.setItemViewCacheSize(2)
        adapter.notifyDataSetChanged()
        blurLayout.invalidate()
    }

    private inner class LaterAdapter : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        override fun getItemCount(): Int = filteredItems.size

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
                val item = filteredItems.getOrNull(position) ?: return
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
            val item = filteredItems[position]
            val aid = item.video.aid
            val completed = isItemCompleted(item)
            val duration = item.video.durationSeconds
            val isSelected = aid > 0L && aid in selectedAids

            if (holder.itemViewType == 1) {
                val frac = when {
                    completed -> 1f
                    duration > 0L && item.progress > 0L -> (item.progress.toFloat() / duration.toFloat()).coerceIn(0.01f, 1f)
                    else -> -1f
                }
                val card = holder.itemView as VideoCardView
                if (expectedCoverW > 0 && expectedCoverH > 0) {
                    card.setExpectedCoverSize(expectedCoverW, expectedCoverH)
                }
                card.bind(
                    item = item.video,
                    mode = VideoCardView.DisplayMode.PERSONAL,
                    datePillText = if (completed) "已看完" else "",
                    progressFraction = frac,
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
                    if (item.addedAt > 0L) {
                        val date = BvComponents.formatDate(item.addedAt)
                        if (date.isNotEmpty()) add("保存于 $date")
                    }
                }
                (holder.itemView as PersonalVideoRow).bind(
                    video = item.video,
                    metaText = metaParts.joinToString(" · "),
                    progressSeconds = if (completed) duration else item.progress,
                    durationSeconds = duration,
                    showProgress = completed || (item.progress > 0L && duration > 0L),
                    completed = completed,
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
