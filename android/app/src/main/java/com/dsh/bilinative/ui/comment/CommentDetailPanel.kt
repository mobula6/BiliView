package com.dsh.bilinative.ui.comment

import android.content.Context
import android.graphics.PorterDuff
import android.graphics.PorterDuffColorFilter
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.dsh.bilinative.R
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.CommentItem
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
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
    private val onTimestampSeek: ((Long) -> Unit)? = null,
    private val videoDurationSecProvider: (() -> Long)? = null,
) : LinearLayout(context), PanelContentView {

    private var scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val header = LinearLayout(context)
    private val backBtn = BvComponents.createIconView(context, R.drawable.ic_chevron_left_20, 20, ColorRole.TextSecondary)
    private val titleView = TextView(context)
    private val divider = View(context)

    private val listContainer = FrameLayout(context)
    private val recycler = RecyclerView(context)
    private val stateOverlay = StateOverlayView(context)
    private lateinit var composerBar: CommentComposerBar

    private var rootComment: CommentItem = initialRoot
    private var sortMode: Int = 0 // 0 = hot (nohot=0), 1 = time (nohot=1)
    private var totalReplyCount: Int = initialRoot.replyCount
    private var hasMore = false
    private var loading = false
    private var gen = 0
    private var didScrollToHighlight = false
    private var insideSurfaceCard = initialInsideSurfaceCard
    private var darkGlassOverride = initialDarkGlassOverride
    private val replies = ArrayList<CommentItem>()
    private val adapter = RepliesAdapter()
    private val layoutManager = LinearLayoutManager(context)
    private var lastPrefetchRange: IntRange = IntRange.EMPTY

    init {
        orientation = VERTICAL
        isClickable = true

        header.apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(6), 0, BvTheme.dp(14), 0)
        }
        backBtn.apply {
            setPadding(BvTheme.dp(7), BvTheme.dp(7), BvTheme.dp(7), BvTheme.dp(7))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { onClose() }
        }
        header.addView(backBtn, LayoutParams(BvTheme.dp(34), BvTheme.dp(34)))

        titleView.text = "评论详情"
        header.addView(titleView, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))

        addView(header, LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(38)))
        addView(divider, LayoutParams(LayoutParams.MATCH_PARENT, 1))

        recycler.apply {
            layoutManager = this@CommentDetailPanel.layoutManager
            adapter = this@CommentDetailPanel.adapter
            itemAnimator = null
            isVerticalScrollBarEnabled = false
            addOnScrollListener(object : RecyclerView.OnScrollListener() {
                override fun onScrolled(rv: RecyclerView, dx: Int, dy: Int) {
                    if (dy == 0) return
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
            })
        }
        listContainer.addView(recycler, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        listContainer.addView(stateOverlay, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        addView(listContainer, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))

        composerBar = CommentComposerBar(
            context = context,
            hostRootForToast = hostRootForToast ?: this,
            onCommentSent = { loadReplies(reset = true) },
        ).apply {
            bindTarget(oid, replyType, defaultRoot = rootComment.rpid, defaultParent = rootComment.rpid)
        }
        addView(composerBar, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        applyTheme()
        post { if (isAttachedToWindow) loadReplies(reset = true) }
    }

    private fun loadReplies(reset: Boolean) {
        if (!reset && (loading || !hasMore)) return
        loading = true
        val currentGen = ++gen
        if (reset) {
            lastPrefetchRange = IntRange.EMPTY
            replies.clear()
            hasMore = false
            adapter.notifyDataSetChanged()
            BiliCore.commentRepliesResetWithType(oid, replyType, rootComment.rpid, upperMid, sortMode)
            stateOverlay.showLoading("正在加载回复…")
        }

        scope.launch {
            val url = BiliCore.commentRepliesUrlFor(oid, replyType, rootComment.rpid, sortMode)
            if (url.isNullOrBlank()) {
                loading = false
                stateOverlay.hideAll()
                return@launch
            }
            val readSlot = if (AccountSession.isMainLoggedIn()) -1 else -2
            val body = BvHttpClient.rawGet(url, accountSlot = readSlot).getOrElse {
                if (currentGen == gen) {
                    loading = false
                    if (replies.isEmpty()) stateOverlay.showMessage("回复加载失败", "重试") { loadReplies(true) }
                }
                return@launch
            }
            if (currentGen != gen) return@launch
            val snapJson = BiliCore.commentRepliesIngestFor(oid, replyType, rootComment.rpid, sortMode, body)
            if (snapJson == null) {
                loading = false
                if (replies.isEmpty()) stateOverlay.showMessage("回复解析失败", "重试") { loadReplies(true) }
                return@launch
            }
            val snap = BiliModels.parseCommentReplies(snapJson)
            loading = false
            snap.root?.let { rootComment = it }
            hasMore = snap.hasMore
            replies.clear()
            replies.addAll(snap.items)
            totalReplyCount = if (snap.totalCount > 0) snap.totalCount else maxOf(rootComment.replyCount, replies.size)
            stateOverlay.hideAll()
            adapter.notifyDataSetChanged()

            if (!didScrollToHighlight && highlightRpid > 0L) {
                val idx = replies.indexOfFirst { it.rpid == highlightRpid }
                if (idx >= 0) {
                    didScrollToHighlight = true
                    layoutManager.scrollToPositionWithOffset(idx + 2, BvTheme.dp(24))
                }
            }
        }
    }

    fun setInsideSurfaceCard(inside: Boolean) {
        if (insideSurfaceCard == inside) return
        insideSurfaceCard = inside
        applyTheme()
    }

    fun setDarkGlassOverride(enabled: Boolean) {
        if (darkGlassOverride == enabled) return
        darkGlassOverride = enabled
        applyTheme()
        adapter.notifyDataSetChanged()
    }

    private fun panelOpaqueBgColor(): Int = when {
        darkGlassOverride -> BvTheme.color(ColorRole.PlayerMenuScrimOpaque)
        insideSurfaceCard -> BvTheme.color(ColorRole.Surface)
        else -> BvTheme.color(ColorRole.Background)
    }

    private fun themedColor(role: ColorRole): Int =
        if (darkGlassOverride) BvTheme.color(role, dark = true) else BvTheme.color(role)

    fun applyTheme() {
        // Always opaque panel fill so parent comments never bleed through during push slide.
        setBackgroundColor(panelOpaqueBgColor())
        backBtn.colorFilter = PorterDuffColorFilter(themedColor(ColorRole.TextSecondary), PorterDuff.Mode.SRC_IN)
        BvTheme.applyText(titleView, TextRole.DetailAuthor, ColorRole.TextPrimary)
        titleView.setTextColor(themedColor(ColorRole.TextPrimary))
        divider.setBackgroundColor(themedColor(ColorRole.Separator))
        stateOverlay.setDarkGlassOverride(darkGlassOverride)
        stateOverlay.applyTheme()
        if (::composerBar.isInitialized) {
            composerBar.setDarkGlassOverride(darkGlassOverride)
            composerBar.applyTheme()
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

    override fun panelUniqueKey(): String = "comment_detail:${rootComment.rpid}"
    override fun onPanelThemeChanged() = applyTheme()
    override fun onPanelDismissInputs() = composerBar.dismissOverlays(clearEmptyReplyTarget = true)
    override fun onPanelTeardown() = scope.cancel()

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (!scope.isActive) {
            scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        }
    }

    private inner class SubHeaderRowView(context: Context) : LinearLayout(context) {
        private val band = View(context)
        private val bar = LinearLayout(context)
        private val countLabel = TextView(context)
        private val sortTap = LinearLayout(context)
        private val sortIcon = BvComponents.createIconView(context, R.drawable.ic_sort_bars_14, 14, ColorRole.TextSecondary)
        private val sortLabel = TextView(context)
        private val bottomLine = View(context)

        init {
            orientation = VERTICAL
            layoutParams = RecyclerView.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)
            addView(band, LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(6)))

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
                    loadReplies(reset = true)
                }
            }
            sortTap.addView(sortIcon, LayoutParams(BvTheme.dp(14), BvTheme.dp(14)).apply {
                marginEnd = BvTheme.dp(4)
            })
            sortTap.addView(sortLabel)
            bar.addView(sortTap)

            addView(bar, LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(34)))
            addView(bottomLine, LayoutParams(LayoutParams.MATCH_PARENT, 1))
            applyTheme()
        }

        fun bind() {
            countLabel.text = "共 $totalReplyCount 条回复"
            sortLabel.text = if (sortMode == 0) "按热度" else "按时间"
            applyTheme()
        }

        fun applyTheme() {
            setBackgroundColor(panelOpaqueBgColor())
            band.setBackgroundColor(themedColor(ColorRole.CommentDetailBand))
            BvTheme.applyText(countLabel, TextRole.CommentMeta, ColorRole.TextSecondary, monospacedDigits = true)
            countLabel.setTextColor(themedColor(ColorRole.TextSecondary))
            BvTheme.applyText(sortLabel, TextRole.CommentMeta, ColorRole.TextSecondary)
            sortLabel.setTextColor(themedColor(ColorRole.TextSecondary))
            sortIcon.colorFilter = PorterDuffColorFilter(themedColor(ColorRole.TextSecondary), PorterDuff.Mode.SRC_IN)
            bottomLine.setBackgroundColor(themedColor(ColorRole.Separator))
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
            if (position == 1) {
                (holder.itemView as SubHeaderRowView).bind()
                return
            }
            val item = if (position == 0) rootComment else replies[position - 2]
            val isHit = highlightRpid > 0L && item.rpid == highlightRpid
            val toastHost = hostRootForToast ?: this@CommentDetailPanel
            val itemView = holder.itemView as CommentItemView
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
