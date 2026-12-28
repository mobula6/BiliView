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
import android.view.animation.DecelerateInterpolator
import android.view.animation.PathInterpolator
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.recyclerview.widget.DefaultItemAnimator
import androidx.recyclerview.widget.GridLayoutManager
import androidx.recyclerview.widget.ItemTouchHelper
import androidx.recyclerview.widget.RecyclerView
import com.dsh.bilinative.R
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.AccountsSnapshot
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.BvContentPreloader
import com.dsh.bilinative.core.HistoryItem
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
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * 1:1 port of iOS `BNHistoryViewController`:
 * - Centered maxW=920dp layout + transparent wallpaper backdrop
 * - Subpage header ("观看历史" + "{N} 条" + "清空历史" Danger pill + ic_list_20/ic_layout_grid_20)
 * - 3-tier responsive toolbar with `BvFilterPillBar(["全部", "继续观看", "已看完"])` + `"搜索历史记录"` + scroll-collapse
 * - Strict `yyyy-MM-dd` monospaced date group headers (NEVER "今天"/"昨天")
 * - `progress == -1L` treated as 100% completed (`"已看完"`), `progress == 0L` hides progress track
 * - Delete confirmation dialog + swipe-to-delete + list `playCount` & `yyyy-MM-dd HH:mm`
 */
class HistoryPage(
    context: Context,
    private val onBack: () -> Unit,
    private val onOpenVideo: (VideoCardItem) -> Unit,
) : FrameLayout(context), PopInterceptable, AccountSession.MainAccountListener {

    private companion object {
        const val PREF_NAME = "biliview_prefs"
        const val PREF_SHARED_GRID = "BiliViewPersonalGridMode"
        const val PREF_LEGACY_HIST_GRID = "BiliViewHistoryGridMode"
    }

    private sealed class Row {
        data class Header(val title: String) : Row()
        data class Entry(val item: HistoryItem) : Row()
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val prefs = context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
    private val dateTimeFormatter = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US)

    private val rootCol = FrameLayout(context)
    private val headerHolder = BvComponents.createSubpageHeader(context, "观看历史", "", maxWidthDp = 920) {
        if (!onHostBackPressed()) onBack()
    }
    private val headerHelper = com.dsh.bilinative.ui.common.CollapsibleHeaderHelper(headerHolder.root, extraGapDp = 0)
    private val multiSelectBtn = TextView(context)
    private val clearAllBtn = TextView(context)
    private val gridToggleBtn = ImageView(context)

    // 3-tier responsive collapsible toolbar (centered maxW=920dp)
    private val toolbarHost = FrameLayout(context)
    private val toolbarInner = LinearLayout(context)
    private val filterBar = BvFilterPillBar(context)
    private val searchBox = LinearLayout(context)
    private val searchIcon = ImageView(context)
    private val searchInput = EditText(context)
    private val searchClearBtn = ImageView(context)
    private val toolbarDivider = View(context)

    // Centered maxW=920dp content area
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
    private val itemTouchHelper = ItemTouchHelper(SwipeDeleteCallback())

    // Floating 56dp bulk remove bar
    private val bulkBar = LinearLayout(context)
    private val bulkSelectAllBtn = TextView(context)
    private val bulkCountLabel = TextView(context)
    private val bulkCancelBtn = TextView(context)
    private val bulkRemoveBtn = TextView(context)

    private val rawItems = ArrayList<HistoryItem>()
    private val rows = ArrayList<Row>()
    private val selectedKeys = LinkedHashSet<String>()
    private val adapter = HistoryAdapter()

    private var hasMore = false
    private var loading = false
    private var batchDeleting = false
    private var editingSelection = false
    private var filterIndex = 0 // 0=全部, 1=继续观看, 2=已看完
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
        prefs.getBoolean(PREF_LEGACY_HIST_GRID, true)
    }

    private var topInsetPx = 0
    private var bottomInsetPx = 0
    private var lastWidthPx = 0
    private val preloadListener: () -> Unit = {
        post {
            if (isAttachedToWindow && rawItems.isEmpty() && !loading) {
                if (!hydrateFromPreloader()) loadHistory(reset = true)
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
            setPadding(BvTheme.dp(12), 0, BvTheme.dp(12), 0)
            visibility = View.GONE
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                if (editingSelection) exitSelectionMode() else enterSelectionMode(null)
            }
        }
        headerRow.addView(
            multiSelectBtn,
            LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(32)).apply {
                marginStart = BvTheme.dp(6)
            },
        )
        clearAllBtn.apply {
            text = "清空历史"
            gravity = Gravity.CENTER
            minHeight = BvTheme.dp(32)
            setPadding(BvTheme.dp(12), 0, BvTheme.dp(12), 0)
            visibility = View.GONE
            BvComponents.applyPressFeedback(this)
            setOnClickListener { confirmClearAll() }
        }
        headerRow.addView(
            clearAllBtn,
            LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(32)).apply {
                marginStart = BvTheme.dp(6)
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
        ) { updateListPadding() }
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
            text = "删除"
            gravity = Gravity.CENTER
            minHeight = BvTheme.dp(36)
            setPadding(BvTheme.dp(16), 0, BvTheme.dp(16), 0)
            BvComponents.applyPressFeedback(this)
            setOnClickListener { confirmBatchDelete() }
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

        // Responsive collapsible toolbar
        filterBar.setTitles(listOf("全部", "继续观看", "已看完"))
        filterBar.onSelectionChanged = { idx ->
            filterIndex = idx
            rebuildGroupedRows()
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
            hint = "搜索历史记录"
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
                        rebuildGroupedRows()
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
                updateListPadding()
                applyToolbarTransform()
            }
        }

        // Content list / grid
        gridLayoutManager.spanSizeLookup = object : GridLayoutManager.SpanSizeLookup() {
            override fun getSpanSize(position: Int): Int {
                return if (rows.getOrNull(position) is Row.Header) gridLayoutManager.spanCount else 1
            }
        }
        swipeRefresh.setOnRefreshListener { loadHistory(reset = true) }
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
                    if (searchQuery.isEmpty() && !searchInput.hasFocus() && rows.isNotEmpty()) {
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
                    if (last >= rows.size - 8) loadHistory(reset = false)
                }
            })
        }
        itemTouchHelper.attachToRecyclerView(recycler)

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
        // Attached into rootCol above headerHolder.root

        BvContentPreloader.onHistoryPageOpened()
        val d = resources.displayMetrics.density
        updateResponsiveLayout(resources.configuration.screenWidthDp.toFloat())
        applyTheme()
        when {
            !AccountSession.isMainLoggedIn() -> loadHistory(reset = true)
            hydrateFromPreloader() -> Unit
            BvContentPreloader.isHistoryInFlight() -> {
                if (rows.isEmpty()) stateOverlay.showLoading("正在加载观看历史…")
                BvContentPreloader.addHistoryListener(preloadListener)
            }
            else -> loadHistory(reset = true)
        }
    }

    private fun hydrateFromPreloader(): Boolean {
        val cached = BvContentPreloader.peekHistory(AccountSession.mainMid()) ?: return false
        BvContentPreloader.removeHistoryListener(preloadListener)
        hasMore = cached.hasMore
        rawItems.clear()
        rawItems.addAll(cached.items)
        rebuildGroupedRows()
        return true
    }

    private fun adapterRef(): HistoryAdapter = adapter

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        AccountSession.addMainListener(this)
    }

    override fun onDetachedFromWindow() {
        AccountSession.removeMainListener(this)
        super.onDetachedFromWindow()
    }

    override fun onMainAccountChanged(snapshot: AccountsSnapshot) {
        post { loadHistory(reset = true) }
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w > 0 && w != lastWidthPx) {
            lastWidthPx = w
            headerHelper.reset()
            headerCollapseOffset = 0f
            applyToolbarTransform()
            val d = resources.displayMetrics.density
            post {
                if (isAttachedToWindow) {
                    updateResponsiveLayout(w / d)
                    updateHeaderState()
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
        updateListPadding()
    }

    private fun effectiveToolbarHeightPx(): Int {
        if (!AccountSession.isMainLoggedIn()) return 0
        if (toolbarHeightPx > 0) return toolbarHeightPx
        return BvTheme.dp(if (twoRowToolbar) 86 else 46)
    }

    private fun updateListPadding() {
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
        updateListPadding()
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
            .putBoolean(PREF_LEGACY_HIST_GRID, gridMode)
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

    private fun isItemCompleted(item: HistoryItem): Boolean {
        return item.progress == -1L ||
            (item.video.durationSeconds > 0L && item.progress >= item.video.durationSeconds - 2L)
    }

    private fun loadHistory(reset: Boolean) {
        if (!AccountSession.isMainLoggedIn()) {
            rawItems.clear()
            rows.clear()
            exitSelectionMode()
            adapter.notifyDataSetChanged()
            swipeRefresh.isRefreshing = false
            updateHeaderState()
            stateOverlay.showState(
                isError = false,
                title = "登录后同步观看历史",
                message = "登录后可查看多端同步的观看历史并继续播放。",
                buttonText = "登录",
                onAction = { QrLoginDialog(context, AccountSession.snapshot().mainSlot).show() },
            )
            return
        }
        if (loading || (!reset && !hasMore)) return
        loading = true
        if (reset) {
            BiliCore.contentResetHistory()
            if (rows.isEmpty()) stateOverlay.showLoading("正在加载观看历史…")
        }
        scope.launch {
            BvHttpClient.ensureSessionReady()
            val url = BiliCore.contentHistoryUrl()
            if (url.isNullOrBlank()) {
                loading = false
                swipeRefresh.isRefreshing = false
                rebuildGroupedRows()
                return@launch
            }
            val body = BvHttpClient.rawGet(url).getOrElse {
                loading = false
                swipeRefresh.isRefreshing = false
                if (rawItems.isEmpty()) {
                    stateOverlay.showState(
                        isError = true,
                        title = "观看历史没能加载出来",
                        message = it.message ?: "请检查网络后重试",
                        buttonText = "重新加载",
                        onAction = { loadHistory(true) },
                    )
                }
                return@launch
            }
            val parsedJson = BiliCore.contentIngestHistory(body)
            loading = false
            swipeRefresh.isRefreshing = false
            if (parsedJson == null) {
                if (rawItems.isEmpty()) {
                    stateOverlay.showState(
                        isError = true,
                        title = "观看历史解析失败",
                        message = BiliCore.lastError().ifBlank { "请稍后重试" },
                        buttonText = "重新加载",
                        onAction = { loadHistory(true) },
                    )
                }
                return@launch
            }
            val snap = BiliModels.parseHistorySnapshot(parsedJson)
            hasMore = snap.hasMore
            rawItems.clear()
            rawItems.addAll(snap.items)
            BvContentPreloader.updateHistoryCache(rawItems, hasMore)
            rebuildGroupedRows()
        }
    }

    private fun rebuildGroupedRows() {
        rows.clear()
        val q = searchQuery.lowercase(Locale.ROOT)
        val filtered = rawItems.filter { item ->
            val completed = isItemCompleted(item)
            val filterMatch = when (filterIndex) {
                1 -> !completed && item.progress > 0L
                2 -> completed
                else -> true
            }
            if (!filterMatch) return@filter false
            if (q.isEmpty()) return@filter true
            item.video.title.lowercase(Locale.ROOT).contains(q) ||
                item.video.authorName.lowercase(Locale.ROOT).contains(q)
        }

        var lastDate = ""
        for (item in filtered) {
            // Strict yyyy-MM-dd date headers (NEVER "今天"/"昨天")
            val label = BvComponents.formatDate(item.viewedAt).ifEmpty { "较早" }
            if (label != lastDate) {
                rows.add(Row.Header(label))
                lastDate = label
            }
            rows.add(Row.Entry(item))
        }

        updateHeaderState()
        if (rows.isEmpty()) {
            val isFiltered = filterIndex != 0 || searchQuery.isNotEmpty()
            stateOverlay.showState(
                isError = false,
                title = if (isFiltered) "没有匹配的观看记录" else "观看历史是空的",
                message = if (isFiltered) "可以切换筛选条件或清除搜索关键词试试。" else "播放视频后会自动记录在这里。",
                buttonText = if (isFiltered) "重置筛选" else "重新加载",
                onAction = {
                    if (isFiltered) {
                        filterIndex = 0
                        filterBar.setSelectedIndex(0, notify = false)
                        searchInput.setText("")
                        rebuildGroupedRows()
                    } else {
                        loadHistory(true)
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
        val total = rawItems.size
        val d = resources.displayMetrics.density
        val widthDp = if (width > 0) width / d else resources.configuration.screenWidthDp.toFloat()
        val compactHeader = widthDp < 440f
        val showPills = loggedIn && total > 0
        headerHolder.detailView.text = if (showPills) "$total 条" else ""
        headerHolder.detailView.visibility = if (showPills && (!compactHeader || editingSelection)) View.VISIBLE else View.GONE

        multiSelectBtn.visibility = if (showPills) View.VISIBLE else View.GONE
        multiSelectBtn.text = if (editingSelection) "完成" else "多选"
        clearAllBtn.visibility = if (showPills && !editingSelection) View.VISIBLE else View.GONE

        val pillPad = BvTheme.dp(if (compactHeader) 10 else 12)
        multiSelectBtn.setPadding(pillPad, 0, pillPad, 0)
        clearAllBtn.setPadding(pillPad, 0, pillPad, 0)

        toolbarHost.visibility = when {
            !loggedIn -> View.GONE
            toolbarCollapsed -> View.INVISIBLE
            else -> View.VISIBLE
        }
        updateListPadding()
        applyActionPillsTheme()
    }

    private fun historyKeyOf(item: HistoryItem): String {
        return item.kid.ifBlank {
            if (item.video.aid > 0L) "${item.business}_${item.video.aid}"
            else "${item.business}_${item.video.bvid}_${item.viewedAt}"
        }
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

    private fun enterSelectionMode(initialKey: String?) {
        if (rawItems.isEmpty()) return
        editingSelection = true
        selectedKeys.clear()
        if (!initialKey.isNullOrBlank()) selectedKeys.add(initialKey)
        updateHeaderState()
        updateSelectionBarState()
        updateListPadding()
        animateBulkBar(true)
        if (rows.isNotEmpty()) {
            adapter.notifyItemRangeChanged(0, rows.size, VideoCardView.PAYLOAD_SELECTION)
        }
    }

    private fun exitSelectionMode() {
        if (!editingSelection && selectedKeys.isEmpty()) return
        editingSelection = false
        selectedKeys.clear()
        updateHeaderState()
        updateListPadding()
        animateBulkBar(false)
        if (rows.isNotEmpty()) {
            adapter.notifyItemRangeChanged(0, rows.size, VideoCardView.PAYLOAD_SELECTION)
        }
    }

    private fun toggleKeySelected(key: String) {
        if (key.isBlank()) return
        if (!selectedKeys.add(key)) {
            selectedKeys.remove(key)
        }
        updateSelectionBarState()
        val idx = rows.indexOfFirst { it is Row.Entry && historyKeyOf(it.item) == key }
        if (idx >= 0) {
            adapter.notifyItemChanged(idx, VideoCardView.PAYLOAD_SELECTION)
        } else if (rows.isNotEmpty()) {
            adapter.notifyItemRangeChanged(0, rows.size, VideoCardView.PAYLOAD_SELECTION)
        }
    }

    private fun toggleSelectAll() {
        val visibleKeys = rows.mapNotNull { row ->
            (row as? Row.Entry)?.let { historyKeyOf(it.item) }
        }.filter { it.isNotBlank() }
        if (visibleKeys.isNotEmpty() && selectedKeys.size >= visibleKeys.size && visibleKeys.all { it in selectedKeys }) {
            selectedKeys.clear()
        } else {
            selectedKeys.clear()
            selectedKeys.addAll(visibleKeys)
        }
        updateSelectionBarState()
        if (rows.isNotEmpty()) {
            adapter.notifyItemRangeChanged(0, rows.size, VideoCardView.PAYLOAD_SELECTION)
        }
    }

    private fun updateSelectionBarState() {
        val count = selectedKeys.size
        val visibleKeys = rows.mapNotNull { row ->
            (row as? Row.Entry)?.let { historyKeyOf(it.item) }
        }.filter { it.isNotBlank() }
        bulkSelectAllBtn.text = if (visibleKeys.isNotEmpty() && visibleKeys.all { it in selectedKeys }) "取消全选" else "全选"
        bulkCountLabel.text = "已选 $count 项"
        bulkRemoveBtn.text = if (count > 0) "删除 ($count)" else "删除"
        bulkRemoveBtn.isEnabled = count > 0 && !batchDeleting
        bulkRemoveBtn.alpha = if (count > 0 && !batchDeleting) 1f else 0.45f
        applyBulkBarTheme()
    }

    private fun confirmBatchDelete() {
        if (batchDeleting || selectedKeys.isEmpty()) return
        val count = selectedKeys.size
        BvDialog.confirm(
            context = context,
            title = "批量删除观看记录",
            message = "确定要删除选中的 $count 条观看记录吗？",
            confirmText = "确认删除",
            cancelText = "取消",
            destructive = true,
        ) {
            performBatchDelete()
        }
    }

    private fun performBatchDelete() {
        if (batchDeleting || selectedKeys.isEmpty()) return
        val keys = selectedKeys.toHashSet()
        val targets = rawItems.filter { historyKeyOf(it) in keys }
        if (targets.isEmpty()) {
            exitSelectionMode()
            return
        }
        batchDeleting = true
        updateSelectionBarState()
        scope.launch {
            val removedKeys = HashSet<String>()
            for (item in targets) {
                val kid = item.kid.ifBlank { "${item.business}_${item.video.aid}" }
                val form = BiliCore.apiHistoryDeleteBody(kid) ?: continue
                val resp = BvHttpClient.rawPostResponse(BvEndpoints.HISTORY_DELETE, form).getOrNull()
                val ok = resp?.let { BiliModels.parseActionResult(BiliCore.parseActionResult(it.body)).ok } == true
                if (ok) {
                    removedKeys.add(historyKeyOf(item))
                }
            }
            batchDeleting = false
            if (removedKeys.isNotEmpty()) {
                rawItems.removeAll { historyKeyOf(it) in removedKeys }
                selectedKeys.removeAll(removedKeys)
                BvContentPreloader.updateHistoryCache(rawItems, hasMore)
                rebuildGroupedRows()
            }
            if (removedKeys.size < targets.size) {
                updateSelectionBarState()
                BvComponents.showToast(this@HistoryPage, "部分记录删除失败，请重试", isError = true)
            } else {
                exitSelectionMode()
                BvComponents.showToast(this@HistoryPage, "已删除 ${removedKeys.size} 条记录")
            }
        }
    }

    private fun confirmDeleteSingle(
        item: HistoryItem,
        onCanceled: (() -> Unit)? = null,
        onFailed: (() -> Unit)? = null,
    ) {
        BvDialog.confirm(
            context = context,
            title = "删除观看记录",
            message = "确定删除“${item.video.title}”的观看记录吗？",
            confirmText = "删除",
            cancelText = "取消",
            destructive = true,
            onCancel = onCanceled,
        ) {
            performDeleteSingle(item, onFailed)
        }
    }

    private fun performDeleteSingle(item: HistoryItem, onFailed: (() -> Unit)? = null) {
        val kid = item.kid.ifBlank { "${item.business}_${item.video.aid}" }
        val form = BiliCore.apiHistoryDeleteBody(kid)
        if (form == null) {
            onFailed?.invoke()
            return
        }
        scope.launch {
            val resp = BvHttpClient.rawPostResponse(BvEndpoints.HISTORY_DELETE, form).getOrNull()
            val ok = resp?.let { BiliModels.parseActionResult(BiliCore.parseActionResult(it.body)).ok } == true
            if (ok) {
                val removedIdx = rows.indexOfFirst { it is Row.Entry && it.item.video.bvid == item.video.bvid && it.item.viewedAt == item.viewedAt }
                rawItems.removeAll { it.video.bvid == item.video.bvid && it.viewedAt == item.viewedAt }
                BvContentPreloader.updateHistoryCache(rawItems, hasMore)
                if (removedIdx >= 0) {
                    val prevIsHeader = rows.getOrNull(removedIdx - 1) is Row.Header
                    val nextIsNotEntry = rows.getOrNull(removedIdx + 1) !is Row.Entry
                    rows.removeAt(removedIdx)
                    adapter.notifyItemRemoved(removedIdx)
                    if (prevIsHeader && nextIsNotEntry) {
                        rows.removeAt(removedIdx - 1)
                        adapter.notifyItemRemoved(removedIdx - 1)
                    }
                    updateHeaderState()
                    if (rows.isEmpty()) rebuildGroupedRows()
                } else {
                    rebuildGroupedRows()
                }
                BvComponents.showToast(this@HistoryPage, "已删除记录")
            } else {
                onFailed?.invoke() ?: adapter.notifyDataSetChanged()
                BvComponents.showToast(this@HistoryPage, "删除失败", isError = true)
            }
        }
    }

    private fun recoverSwipedItem(vh: RecyclerView.ViewHolder, pos: Int) {
        val view = vh.itemView
        view.animate().cancel()
        val finishReset = {
            view.translationX = 0f
            view.alpha = 1f
            itemTouchHelper.attachToRecyclerView(null)
            itemTouchHelper.attachToRecyclerView(recycler)
            if (pos in rows.indices) {
                adapter.notifyItemChanged(pos)
            } else {
                adapter.notifyDataSetChanged()
            }
        }
        if (BvTheme.reduceMotion || !view.isAttachedToWindow) {
            finishReset()
            return
        }
        view.animate()
            .translationX(0f)
            .alpha(1f)
            .setDuration(180L)
            .setInterpolator(DecelerateInterpolator())
            .withEndAction { finishReset() }
            .start()
    }

    private fun confirmClearAll() {
        BvDialog.confirm(
            context = context,
            title = "清空观看历史",
            message = "确定要清空全部观看历史记录吗？此操作不可恢复。",
            confirmText = "确认清空",
            cancelText = "取消",
            destructive = true,
        ) {
            val form = BiliCore.apiHistoryClearBody() ?: return@confirm
            scope.launch {
                val resp = BvHttpClient.rawPostResponse(BvEndpoints.HISTORY_CLEAR, form).getOrNull()
                val ok = resp?.let { BiliModels.parseActionResult(BiliCore.parseActionResult(it.body)).ok } == true
                if (ok) {
                    rawItems.clear()
                    BvContentPreloader.updateHistoryCache(rawItems, false)
                    rebuildGroupedRows()
                    BvComponents.showToast(this@HistoryPage, "已清空观看历史")
                } else {
                    BvComponents.showToast(this@HistoryPage, "清空失败", isError = true)
                }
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
        BvContentPreloader.removeHistoryListener(preloadListener)
        BvContentPreloader.onHistoryPageClosed()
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
        clearAllBtn.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(16f)
            setColor(BvTheme.color(ColorRole.ControlFill))
        }
        BvTheme.applyText(clearAllBtn, TextRole.Button, ColorRole.Danger)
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
            setColor(BvTheme.color(if (selectedKeys.isNotEmpty()) ColorRole.Danger else ColorRole.ControlFill))
        }
        BvTheme.applyText(
            bulkRemoveBtn,
            TextRole.Button,
            if (selectedKeys.isNotEmpty()) ColorRole.OnAccent else ColorRole.TextTertiary,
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
                is TextView -> BvTheme.applyText(child, TextRole.Button, ColorRole.TextSecondary, monospacedDigits = true)
            }
        }
        recycler.setItemViewCacheSize(0)
        recycler.recycledViewPool.clear()
        recycler.setItemViewCacheSize(2)
        adapter.notifyDataSetChanged()
    }

    private inner class SwipeDeleteCallback : ItemTouchHelper.SimpleCallback(0, ItemTouchHelper.LEFT) {
        override fun getSwipeDirs(rv: RecyclerView, vh: RecyclerView.ViewHolder): Int {
            if (editingSelection) return 0
            val pos = vh.bindingAdapterPosition
            return if (rows.getOrNull(pos) is Row.Entry) super.getSwipeDirs(rv, vh) else 0
        }

        override fun onMove(rv: RecyclerView, vh: RecyclerView.ViewHolder, target: RecyclerView.ViewHolder): Boolean = false

        override fun clearView(rv: RecyclerView, vh: RecyclerView.ViewHolder) {
            super.clearView(rv, vh)
            vh.itemView.translationX = 0f
            vh.itemView.alpha = 1f
        }

        override fun onSwiped(vh: RecyclerView.ViewHolder, direction: Int) {
            val pos = vh.bindingAdapterPosition
            val row = rows.getOrNull(pos) as? Row.Entry
            if (row == null) {
                recoverSwipedItem(vh, pos)
                return
            }
            confirmDeleteSingle(
                item = row.item,
                onCanceled = { recoverSwipedItem(vh, pos) },
                onFailed = { recoverSwipedItem(vh, pos) },
            )
        }
    }

    private inner class HistoryAdapter : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        override fun getItemCount(): Int = rows.size

        override fun getItemViewType(position: Int): Int = when (rows[position]) {
            is Row.Header -> 0
            is Row.Entry -> if (gridMode) 2 else 1
        }

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            val view: View = when (viewType) {
                0 -> TextView(parent.context).apply {
                    setPadding(BvTheme.dp(2), BvTheme.dp(14), BvTheme.dp(2), BvTheme.dp(8))
                    layoutParams = RecyclerView.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)
                }
                2 -> VideoCardView(parent.context).apply {
                    layoutParams = RecyclerView.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)
                }
                else -> PersonalVideoRow(parent.context).apply {
                    layoutParams = RecyclerView.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)
                }
            }
            return object : RecyclerView.ViewHolder(view) {}
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int, payloads: MutableList<Any>) {
            holder.itemView.translationX = 0f
            holder.itemView.alpha = 1f
            if (payloads.contains(VideoCardView.PAYLOAD_SELECTION)) {
                val entry = rows.getOrNull(position) as? Row.Entry ?: return
                val isSelected = historyKeyOf(entry.item) in selectedKeys
                when (val v = holder.itemView) {
                    is VideoCardView -> v.updateSelectionState(editingSelection, isSelected, animated = true)
                    is PersonalVideoRow -> v.setEditingSelection(editingSelection, isSelected, animated = true)
                }
                return
            }
            super.onBindViewHolder(holder, position, payloads)
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
            holder.itemView.translationX = 0f
            holder.itemView.alpha = 1f
            when (val row = rows[position]) {
                is Row.Header -> {
                    val tv = holder.itemView as TextView
                    tv.text = row.title
                    BvTheme.applyText(tv, TextRole.Button, ColorRole.TextSecondary, monospacedDigits = true)
                }
                is Row.Entry -> {
                    val item = row.item
                    val key = historyKeyOf(item)
                    val isSelected = key in selectedKeys
                    val completed = isItemCompleted(item)
                    val duration = item.video.durationSeconds
                    val frac = when {
                        completed -> 1f
                        duration > 0L && item.progress > 0L -> (item.progress.toFloat() / duration.toFloat()).coerceIn(0.01f, 1f)
                        else -> -1f
                    }
                    if (holder.itemViewType == 2) {
                        val card = holder.itemView as VideoCardView
                        if (expectedCoverW > 0 && expectedCoverH > 0) {
                            card.setExpectedCoverSize(expectedCoverW, expectedCoverH)
                        }
                        card.bind(
                            item = item.video,
                            mode = VideoCardView.DisplayMode.HISTORY,
                            datePillText = if (completed) "已看完" else "",
                            progressFraction = frac,
                            editing = editingSelection,
                            selected = isSelected,
                            onClick = { v ->
                                if (editingSelection) toggleKeySelected(key) else onOpenVideo(v)
                            },
                            onRemove = null,
                            onLongPress = { _ -> enterSelectionMode(key) },
                        )
                    } else {
                        val timeStr = if (item.viewedAt > 0L) dateTimeFormatter.format(Date(item.viewedAt * 1000L)) else ""
                        val meta = buildList {
                            if (item.video.authorName.isNotEmpty()) add(item.video.authorName)
                            if (item.video.viewCount > 0L) add("${BvComponents.formatCount(item.video.viewCount)} 播放")
                            if (timeStr.isNotEmpty()) add(timeStr)
                        }.joinToString(" · ")
                        (holder.itemView as PersonalVideoRow).bind(
                            video = item.video,
                            metaText = meta,
                            progressSeconds = if (completed) duration else item.progress,
                            durationSeconds = duration,
                            showProgress = completed || (item.progress > 0L && duration > 0L),
                            completed = completed,
                            primaryActionTitle = "",
                            editing = editingSelection,
                            selected = isSelected,
                            onRowClick = {
                                if (editingSelection) toggleKeySelected(key) else onOpenVideo(item.video)
                            },
                            onRemove = null,
                            onLongPress = { enterSelectionMode(key) },
                        )
                    }
                }
            }
        }

        override fun onViewAttachedToWindow(holder: RecyclerView.ViewHolder) {
            super.onViewAttachedToWindow(holder)
            when (val v = holder.itemView) {
                is VideoCardView -> v.syncThemeIfNeeded()
                is PersonalVideoRow -> v.applyTheme()
                is TextView -> BvTheme.applyText(v, TextRole.Button, ColorRole.TextSecondary, monospacedDigits = true)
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
            val lp = view.layoutParams as? GridLayoutManager.LayoutParams ?: return
            if (lp.spanSize == cols) return
            val gap = BvTheme.dp(BvTheme.Layout.GRID_GAP)
            outRect.left = lp.spanIndex * gap / cols
            outRect.right = gap - (lp.spanIndex + 1) * gap / cols
            outRect.bottom = BvTheme.dp(BvTheme.Layout.GRID_GAP)
        }
    }
}
