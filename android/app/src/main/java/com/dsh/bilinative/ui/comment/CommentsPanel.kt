package com.dsh.bilinative.ui.comment

import android.content.Context
import android.graphics.Color
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import com.dsh.bilinative.ui.common.BvLoadingSpinnerView
import android.widget.TextView
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.AccountsSnapshot
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.CommentItem
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.account.QrLoginDialog
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.ImageViewerOverlay
import com.dsh.bilinative.ui.common.PanelContentView
import com.dsh.bilinative.ui.common.StateOverlayView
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
) : FrameLayout(context), PanelContentView, AccountSession.MainAccountListener {

    private var scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val mainWrap = LinearLayout(context)
    private val headerWrap = FrameLayout(context)
    private val headerRow = LinearLayout(context)
    private val headingView = TextView(context)
    private val countView = TextView(context)
    private val hotTab = TextView(context)
    private val latestTab = TextView(context)
    private val tabIndicator = View(context)
    private var headerDivider = View(context)
    private var insideSurfaceCard = false
    private var darkGlassOverride = false
    private var compactMode = false
    private val activeHeaderCount: Int
        get() = if (compactMode && items.isNotEmpty()) 1 else 0

    private val listContainer = FrameLayout(context)
    private val recycler = RecyclerView(context)
    private val stateOverlay = StateOverlayView(context)
    private val detailSlot = FrameLayout(context)
    private lateinit var composerBar: CommentComposerBar

    private var oid: Long = 0L
    private var replyType: Int = 1
    private var upperMid: Long = 0L
    private var mode: Int = 3 // 3 = hot, 2 = latest
    private var totalCount = 0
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
        headerRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(18), 0, BvTheme.dp(18), 0)
        }
        headingView.text = "评论"
        headerRow.addView(headingView, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            marginEnd = BvTheme.dp(6)
        })
        headerRow.addView(countView, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))

        hotTab.apply {
            text = "最热"
            gravity = Gravity.CENTER
            BvComponents.applyPressFeedback(this)
            setOnClickListener { switchMode(3) }
        }
        latestTab.apply {
            text = "最新"
            gravity = Gravity.CENTER
            BvComponents.applyPressFeedback(this)
            setOnClickListener { switchMode(2) }
        }
        headerRow.addView(hotTab, LinearLayout.LayoutParams(BvTheme.dp(44), BvTheme.dp(38)))
        headerRow.addView(latestTab, LinearLayout.LayoutParams(BvTheme.dp(44), BvTheme.dp(38)).apply {
            marginStart = BvTheme.dp(2)
        })

        headerWrap.addView(headerRow, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        headerWrap.addView(tabIndicator, LayoutParams(BvTheme.dp(18), BvTheme.dp(3)).apply {
            gravity = Gravity.BOTTOM or Gravity.START
            bottomMargin = BvTheme.dp(1)
        })
        headerWrap.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
            syncTabIndicator(animated = false)
        }
        mainWrap.addView(headerWrap, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(44)))
        mainWrap.addView(headerDivider, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 1))

        recycler.apply {
            layoutManager = this@CommentsPanel.layoutManager
            adapter = this@CommentsPanel.adapter
            itemAnimator = null
            isVerticalScrollBarEnabled = false
            addOnScrollListener(object : RecyclerView.OnScrollListener() {
                override fun onScrolled(rv: RecyclerView, dx: Int, dy: Int) {
                    if (dy == 0) return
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
            })
        }
        listContainer.addView(recycler, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        listContainer.addView(stateOverlay, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        mainWrap.addView(listContainer, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))

        composerBar = CommentComposerBar(
            context = context,
            hostRootForToast = hostRootForToast ?: this,
            onCommentSent = { loadPage(reset = true) },
        )
        mainWrap.addView(composerBar, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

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

    fun onBackPressed(): Boolean {
        if (activeDetail != null) {
            closeReplyDetail()
            return true
        }
        return false
    }

    private fun switchMode(targetMode: Int) {
        if (mode == targetMode) return
        mode = targetMode
        updateModeTabs()
        loadPage(reset = true)
    }

    private fun loadPage(reset: Boolean) {
        if (oid <= 0L || (!reset && (loading || !hasMore || limited))) return
        loading = true
        loadFailed = false
        failureMessage = ""
        val currentGen = ++gen

        if (reset) {
            lastPrefetchRange = IntRange.EMPTY
            items.clear()
            hasMore = false
            limited = false
            consecutiveShortPages = 0
            adapter.notifyDataSetChanged()
            BiliCore.commentListResetWithType(oid, replyType, mode, upperMid)
            stateOverlay.showLoading("正在加载评论…")
        } else if (items.isNotEmpty()) {
            adapter.notifyItemChanged(activeHeaderCount + items.size)
        }

        scope.launch {
            val url = BiliCore.commentListUrlFor(oid, replyType, mode)
            if (url.isNullOrBlank()) {
                loading = false
                if (items.isEmpty()) stateOverlay.hideAll()
                else adapter.notifyItemChanged(activeHeaderCount + items.size)
                return@launch
            }
            val readSlot = if (AccountSession.isMainLoggedIn()) -1 else -2
            val body = BvHttpClient.rawGet(url, accountSlot = readSlot).getOrElse {
                if (currentGen == gen) {
                    loading = false
                    loadFailed = true
                    failureMessage = "评论加载失败：${it.message ?: "网络异常"}"
                    if (items.isEmpty()) {
                        stateOverlay.showMessage("评论加载失败", "重试") { loadPage(true) }
                    } else {
                        adapter.notifyDataSetChanged()
                    }
                }
                return@launch
            }
            if (currentGen != gen) return@launch

            val snapJson = BiliCore.commentListIngestFor(oid, replyType, mode, body)
            if (snapJson == null) {
                loading = false
                loadFailed = true
                failureMessage = BiliCore.lastError().ifBlank { "评论解析失败" }
                if (items.isEmpty()) {
                    stateOverlay.showMessage(failureMessage, "重试") { loadPage(true) }
                } else {
                    adapter.notifyDataSetChanged()
                }
                return@launch
            }

            val snap = BiliModels.parseCommentList(snapJson)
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
            } else {
                items.clear()
                items.addAll(snap.items)
                adapter.notifyDataSetChanged()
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

    fun setInsideSurfaceCard(inside: Boolean) {
        if (insideSurfaceCard == inside) return
        insideSurfaceCard = inside
        applyTheme()
    }

    fun setCompactMode(compact: Boolean) {
        if (compactMode == compact) return
        compactMode = compact
        headerWrap.visibility = if (compact) GONE else VISIBLE
        headerDivider.visibility = if (compact) GONE else VISIBLE
        adapter.notifyDataSetChanged()
    }

    fun setDarkGlassOverride(enabled: Boolean) {
        if (darkGlassOverride == enabled) return
        darkGlassOverride = enabled
        applyTheme()
        adapter.notifyDataSetChanged()
    }

    private fun themedColor(role: ColorRole): Int =
        if (darkGlassOverride) BvTheme.color(role, dark = true) else BvTheme.color(role)

    private fun syncTabIndicator(animated: Boolean) {
        val activeBtn = if (mode == 3) hotTab else latestTab
        if (activeBtn.width <= 0) return
        val targetX = activeBtn.left + (activeBtn.width - tabIndicator.width) / 2f
        if (animated && !BvTheme.reduceMotion && tabIndicator.width > 0) {
            tabIndicator.animate().cancel()
            tabIndicator.animate().translationX(targetX).setDuration(180L).start()
        } else {
            tabIndicator.animate().cancel()
            tabIndicator.translationX = targetX
        }
    }

    private fun updateModeTabs() {
        val isHot = mode == 3
        BvTheme.applyText(hotTab, if (isHot) TextRole.CommentTabActive else TextRole.CommentTab, if (isHot) ColorRole.TextPrimary else ColorRole.TextTertiary)
        BvTheme.applyText(latestTab, if (!isHot) TextRole.CommentTabActive else TextRole.CommentTab, if (!isHot) ColorRole.TextPrimary else ColorRole.TextTertiary)
        hotTab.setTextColor(themedColor(if (isHot) ColorRole.TextPrimary else ColorRole.TextTertiary))
        latestTab.setTextColor(themedColor(if (!isHot) ColorRole.TextPrimary else ColorRole.TextTertiary))
        tabIndicator.background = android.graphics.drawable.GradientDrawable().apply {
            setColor(themedColor(ColorRole.Accent))
            cornerRadius = BvTheme.dpF(1.5f)
        }
        syncTabIndicator(animated = true)
    }

    fun applyTheme() {
        val containerBg = when {
            darkGlassOverride || insideSurfaceCard -> Color.TRANSPARENT
            else -> themedColor(ColorRole.Background)
        }
        setBackgroundColor(containerBg)
        detailSlot.setBackgroundColor(if (darkGlassOverride) Color.TRANSPARENT else if (insideSurfaceCard) themedColor(ColorRole.Surface) else themedColor(ColorRole.Background))
        BvTheme.applyText(headingView, TextRole.CommentHeading, ColorRole.TextPrimary)
        headingView.setTextColor(themedColor(ColorRole.TextPrimary))
        BvTheme.applyText(countView, TextRole.DetailMeta, ColorRole.TextTertiary, monospacedDigits = true)
        countView.setTextColor(themedColor(ColorRole.TextTertiary))
        headerDivider.setBackgroundColor(themedColor(ColorRole.Separator))
        stateOverlay.setDarkGlassOverride(darkGlassOverride)
        stateOverlay.applyTheme()
        updateModeTabs()
        if (::composerBar.isInitialized) {
            composerBar.setDarkGlassOverride(darkGlassOverride)
            composerBar.applyTheme()
        }
        activeDetail?.apply {
            setDarkGlassOverride(darkGlassOverride)
            applyTheme()
        }
        for (i in 0 until recycler.childCount) {
            val child = recycler.getChildAt(i)
            (recycler.getChildViewHolder(child) as? CompactHeaderHolder)?.bindHeader()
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
        composerBar.dismissOverlays(clearEmptyReplyTarget = true)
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

    private inner class CompactHeaderHolder(val box: LinearLayout) : RecyclerView.ViewHolder(box) {
        private val row = LinearLayout(box.context)
        private val sortLabel = TextView(box.context)
        private val hotBtn = TextView(box.context)
        private val pipeSep = View(box.context)
        private val latestBtn = TextView(box.context)
        private val divider = View(box.context)

        init {
            box.apply {
                orientation = LinearLayout.VERTICAL
                layoutParams = RecyclerView.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)
            }
            row.apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(BvTheme.dp(16), 0, BvTheme.dp(10), 0)
            }
            hotBtn.apply {
                text = "最热"
                gravity = Gravity.CENTER
                setPadding(BvTheme.dp(8), BvTheme.dp(4), BvTheme.dp(8), BvTheme.dp(4))
                BvComponents.applyPressFeedback(this)
                setOnClickListener { switchMode(3) }
            }
            latestBtn.apply {
                text = "最新"
                gravity = Gravity.CENTER
                setPadding(BvTheme.dp(8), BvTheme.dp(4), BvTheme.dp(8), BvTheme.dp(4))
                BvComponents.applyPressFeedback(this)
                setOnClickListener { switchMode(2) }
            }
            row.addView(sortLabel, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            row.addView(hotBtn, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(32)))
            row.addView(pipeSep, LinearLayout.LayoutParams(BvTheme.dp(1), BvTheme.dp(10)).apply {
                marginStart = BvTheme.dp(2)
                marginEnd = BvTheme.dp(2)
            })
            row.addView(latestBtn, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(32)))
            box.addView(row, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(34)))
            box.addView(divider, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 1))
        }

        fun bindHeader() {
            val isHot = mode == 3
            sortLabel.text = if (isHot) "热门评论" else "最新评论"
            BvTheme.applyText(sortLabel, TextRole.Meta, ColorRole.TextSecondary, darkOverride = darkGlassOverride)
            BvTheme.applyText(
                hotBtn,
                if (isHot) TextRole.CommentTabActive else TextRole.CommentTab,
                if (isHot) ColorRole.TextPrimary else ColorRole.TextTertiary,
                darkOverride = darkGlassOverride,
            )
            BvTheme.applyText(
                latestBtn,
                if (!isHot) TextRole.CommentTabActive else TextRole.CommentTab,
                if (!isHot) ColorRole.TextPrimary else ColorRole.TextTertiary,
                darkOverride = darkGlassOverride,
            )
            pipeSep.setBackgroundColor(themedColor(ColorRole.Separator))
            divider.setBackgroundColor(themedColor(ColorRole.Separator))
        }
    }

    private inner class CommentsAdapter : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        override fun getItemCount(): Int =
            if (items.isEmpty()) 0 else activeHeaderCount + items.size + 1

        override fun getItemViewType(position: Int): Int = when {
            activeHeaderCount > 0 && position == 0 -> 2
            position >= activeHeaderCount + items.size -> 1
            else -> 0
        }

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            if (viewType == 2) {
                return CompactHeaderHolder(LinearLayout(parent.context))
            }
            if (viewType == 1) {
                return FooterHolder(LinearLayout(parent.context))
            }
            val row = CommentItemView(parent.context, isReplyDetailRow = false)
            row.layoutParams = RecyclerView.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)
            return object : RecyclerView.ViewHolder(row) {}
        }

        override fun onViewAttachedToWindow(holder: RecyclerView.ViewHolder) {
            super.onViewAttachedToWindow(holder)
            (holder as? CompactHeaderHolder)?.bindHeader()
            (holder.itemView as? CommentItemView)?.apply {
                setInsideSurfaceCard(insideSurfaceCard)
                setDarkGlassOverride(darkGlassOverride)
                applyTheme()
            }
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
            val viewType = getItemViewType(position)
            if (viewType == 2) {
                (holder as CompactHeaderHolder).bindHeader()
                return
            }
            if (viewType == 1) {
                (holder as FooterHolder).bindFooter()
                return
            }
            val dataPos = position - activeHeaderCount
            if (dataPos !in items.indices) return
            val view = holder.itemView as CommentItemView
            view.setInsideSurfaceCard(insideSurfaceCard)
            view.setDarkGlassOverride(darkGlassOverride)
            val toastHost = hostRootForToast ?: this@CommentsPanel
            view.bind(
                item = items[dataPos],
                highlighted = false,
                onOpenReplies = { root, rpid -> openReplyDetail(root, rpid) },
                onClickSearchWord = onSearchWord,
                onAuthorTap = onAuthorTap,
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
                onLikeTap = { target ->
                    scope.launch {
                        val updated = CommentMutations.toggleLike(context, toastHost, oid, replyType, target) ?: return@launch
                        val idx = items.indexOfFirst { it.rpid == target.rpid }
                        if (idx >= 0) {
                            items[idx] = updated
                            notifyItemChanged(activeHeaderCount + idx)
                        }
                    }
                },
                onHateTap = { target ->
                    scope.launch {
                        val updated = CommentMutations.toggleHate(context, toastHost, oid, replyType, target) ?: return@launch
                        val idx = items.indexOfFirst { it.rpid == target.rpid }
                        if (idx >= 0) {
                            items[idx] = updated
                            notifyItemChanged(activeHeaderCount + idx)
                        }
                    }
                },
                onReplyTap = { target ->
                    composerBar.setReplyTarget(target.rpid, target.rpid, target.uname)
                },
                onDeleteTap = { target ->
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
                },
                videoDurationSec = videoDurationSecProvider?.invoke() ?: 0L,
                onTimestampTap = onTimestampSeek,
                metaScope = scope,
            )
        }
    }
}
