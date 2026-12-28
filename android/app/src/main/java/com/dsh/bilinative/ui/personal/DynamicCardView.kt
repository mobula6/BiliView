package com.dsh.bilinative.ui.personal

import android.content.Context
import android.graphics.Color
import android.graphics.Outline
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.TextUtils
import android.text.style.ImageSpan
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.ViewOutlineProvider
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import com.dsh.bilinative.R
import com.dsh.bilinative.core.CommentEmote
import com.dsh.bilinative.core.DynamicImage
import com.dsh.bilinative.core.DynamicItem
import com.dsh.bilinative.core.VideoCardItem
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.ExpandableLongItem
import com.dsh.bilinative.ui.common.ImageViewerOverlay
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.math.min
import kotlin.math.roundToInt

class DynamicCardView @JvmOverloads constructor(
    context: Context,
    private var constrainedMaxWidthDp: Int = 0,
) : FrameLayout(context), ExpandableLongItem {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var emojiJob: Job? = null

    private val cardRoot = LinearLayout(context)
    private val headerRow = LinearLayout(context)
    private val avatarFrame = FrameLayout(context)
    private val avatarRing = View(context)
    private val avatarInitial = TextView(context)
    private val avatarView = ImageView(context)
    private val authorCol = LinearLayout(context)
    private val authorView = TextView(context)
    private val timeView = TextView(context)
    private val kindBadge = TextView(context)

    private val titleView = TextView(context)
    private val bodyView = TextView(context)
    private val expandToggle = TextView(context)
    private var bodyExpanded = false
    private var boundKind: String = ""
    var onExpandStateChanged: (() -> Unit)? = null

    override fun isLongItemExpanded(): Boolean = bodyExpanded && boundKind != "article"
    override fun isExcludedFromFloatingCollapse(): Boolean = boundKind == "article"
    override fun getInlineCollapseToggleView(): View? = if (expandToggle.visibility == View.VISIBLE) expandToggle else null
    override fun collapseFromFloatingPill() {
        if (!bodyExpanded) return
        bodyExpanded = false
        bodyView.maxLines = 6
        expandToggle.text = "展开"
        onExpandStateChanged?.invoke()
    }
    private val imagesContainer = LinearLayout(context)

    private val videoCard = LinearLayout(context)
    private val videoCoverFrame = FrameLayout(context)
    private val videoCover = ImageView(context)
    private val videoDuration = TextView(context)
    private val videoInfoCol = LinearLayout(context)
    private val videoTitle = TextView(context)
    private val videoMeta = TextView(context)

    private val quoteContainer = LinearLayout(context)
    private val quoteRule = View(context)
    private val quoteContent = LinearLayout(context)
    private val quoteAuthor = TextView(context)
    private val quoteTitle = TextView(context)
    private val quoteBody = TextView(context)
    private val quoteVideoRow = LinearLayout(context)
    private val quoteVideoCover = ImageView(context)
    private val quoteVideoCol = LinearLayout(context)
    private val quoteVideoTitle = TextView(context)
    private val quoteVideoMeta = TextView(context)
    private val quoteThumbsRow = LinearLayout(context)

    private val footerDivider = View(context)
    private val footerRow = LinearLayout(context)
    private lateinit var likeSlot: FooterActionSlot
    private lateinit var commentSlot: FooterActionSlot
    private lateinit var forwardSlot: FooterActionSlot

    private var boundId = ""
    private var lastAvatarUrl = ""
    private var lastVideoCoverUrl = ""
    private var lastQuoteVideoCoverUrl = ""
    private var lastThemeDark: Boolean? = null
    private var lastHasWallpaper: Boolean? = null
    private var imageViewerHostProvider: (() -> ViewGroup?)? = null
    private var inlineImageViewerProvider: (() -> Boolean)? = null

    private class FooterActionSlot(context: Context, iconRes: Int) : LinearLayout(context) {
        val iconView = ImageView(context)
        val labelView = TextView(context)

        init {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER
            minimumHeight = BvTheme.dp(34)
            iconView.setImageResource(iconRes)
            addView(
                iconView,
                LayoutParams(BvTheme.dp(16), BvTheme.dp(16)).apply {
                    marginEnd = BvTheme.dp(5)
                },
            )
            labelView.maxLines = 1
            addView(labelView, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
            BvComponents.applyPressFeedback(this)
        }
    }

    init {
        setBackgroundColor(Color.TRANSPARENT)
        layoutParams = ViewGroup.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
        )

        cardRoot.orientation = LinearLayout.VERTICAL
        val pad = BvTheme.dp(BvTheme.Layout.PANEL_INSET)
        cardRoot.setPadding(pad, pad, pad, BvTheme.dp(12))
        BvComponents.applyPressFeedback(cardRoot, subtle = true)

        // Header: 36dp ringed avatar + author/time + top-right 64x22dp kindBadge
        headerRow.orientation = LinearLayout.HORIZONTAL
        headerRow.gravity = Gravity.CENTER_VERTICAL

        avatarView.scaleType = ImageView.ScaleType.CENTER_CROP
        avatarInitial.gravity = Gravity.CENTER
        clipCircle(avatarInitial)
        clipCircle(avatarView)
        avatarFrame.addView(avatarInitial, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        avatarFrame.addView(avatarView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        avatarFrame.addView(avatarRing, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        BvComponents.applyPressFeedback(avatarFrame)
        headerRow.addView(
            avatarFrame,
            LinearLayout.LayoutParams(BvTheme.dp(36), BvTheme.dp(36)).apply {
                marginEnd = BvTheme.dp(10)
            },
        )

        authorCol.orientation = LinearLayout.VERTICAL
        authorView.maxLines = 1
        authorView.ellipsize = TextUtils.TruncateAt.END
        authorCol.addView(authorView)
        timeView.maxLines = 1
        timeView.ellipsize = TextUtils.TruncateAt.END
        authorCol.addView(timeView, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(2)
        })
        headerRow.addView(authorCol, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))

        kindBadge.apply {
            gravity = Gravity.CENTER
            minWidth = BvTheme.dp(64)
            minHeight = BvTheme.dp(22)
            setPadding(BvTheme.dp(10), 0, BvTheme.dp(10), 0)
        }
        headerRow.addView(
            kindBadge,
            LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(22)).apply {
                marginStart = BvTheme.dp(8)
            },
        )
        cardRoot.addView(headerRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        titleView.apply {
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
        }
        cardRoot.addView(titleView, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(10)
        })

        bodyView.apply {
            maxLines = 6
            ellipsize = TextUtils.TruncateAt.END
        }
        cardRoot.addView(bodyView, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(8)
        })

        expandToggle.apply {
            text = "展开"
            visibility = View.GONE
            setPadding(0, BvTheme.dp(6), 0, BvTheme.dp(2))
            setOnClickListener {
                bodyExpanded = !bodyExpanded
                bodyView.maxLines = if (bodyExpanded) Int.MAX_VALUE else 6
                text = if (bodyExpanded) "收起" else "展开"
                onExpandStateChanged?.invoke()
            }
        }
        cardRoot.addView(expandToggle, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        imagesContainer.orientation = LinearLayout.VERTICAL
        cardRoot.addView(imagesContainer, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(10)
        })

        // Embedded video card (ReplyBox r=12dp, 124x74dp cover + duration)
        videoCard.orientation = LinearLayout.HORIZONTAL
        videoCard.gravity = Gravity.CENTER_VERTICAL
        videoCard.setPadding(BvTheme.dp(10), BvTheme.dp(10), BvTheme.dp(12), BvTheme.dp(10))
        BvComponents.applyPressFeedback(videoCard)

        videoCoverFrame.layoutParams = LinearLayout.LayoutParams(BvTheme.dp(124), BvTheme.dp(74)).apply {
            marginEnd = BvTheme.dp(12)
        }
        videoCover.scaleType = ImageView.ScaleType.CENTER_CROP
        clipRounded(videoCover, BvTheme.Radius.CONTROL)
        videoCoverFrame.addView(videoCover, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        videoDuration.apply {
            gravity = Gravity.CENTER
            minHeight = BvTheme.dp(16)
            setPadding(BvTheme.dp(5), BvTheme.dp(1), BvTheme.dp(5), BvTheme.dp(1))
        }
        videoCoverFrame.addView(videoDuration, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            gravity = Gravity.BOTTOM or Gravity.END
            marginEnd = BvTheme.dp(4)
            bottomMargin = BvTheme.dp(4)
        })
        videoCard.addView(videoCoverFrame)

        videoInfoCol.orientation = LinearLayout.VERTICAL
        videoTitle.maxLines = 2
        videoTitle.ellipsize = TextUtils.TruncateAt.END
        videoInfoCol.addView(videoTitle)
        videoMeta.maxLines = 1
        videoMeta.ellipsize = TextUtils.TruncateAt.END
        videoInfoCol.addView(videoMeta, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(6)
        })
        videoCard.addView(videoInfoCol, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        cardRoot.addView(videoCard, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(10)
        })

        // Forwarded quote card with 3dp left Accent rule
        quoteContainer.orientation = LinearLayout.HORIZONTAL
        quoteContainer.setPadding(0, BvTheme.dp(10), BvTheme.dp(12), BvTheme.dp(10))
        BvComponents.applyPressFeedback(quoteContainer)
        quoteContainer.addView(quoteRule, LinearLayout.LayoutParams(BvTheme.dp(3), LayoutParams.MATCH_PARENT).apply {
            marginStart = BvTheme.dp(10)
            marginEnd = BvTheme.dp(10)
        })
        quoteContent.orientation = LinearLayout.VERTICAL
        quoteAuthor.maxLines = 1
        quoteAuthor.ellipsize = TextUtils.TruncateAt.END
        quoteContent.addView(quoteAuthor)
        quoteTitle.maxLines = 2
        quoteTitle.ellipsize = TextUtils.TruncateAt.END
        quoteContent.addView(quoteTitle, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(4)
        })
        quoteBody.maxLines = 4
        quoteBody.ellipsize = TextUtils.TruncateAt.END
        quoteContent.addView(quoteBody, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(4)
        })

        quoteVideoRow.orientation = LinearLayout.HORIZONTAL
        quoteVideoRow.gravity = Gravity.CENTER_VERTICAL
        quoteVideoRow.setPadding(BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8))
        quoteVideoCover.scaleType = ImageView.ScaleType.CENTER_CROP
        clipRounded(quoteVideoCover, BvTheme.Radius.BADGE)
        quoteVideoRow.addView(quoteVideoCover, LinearLayout.LayoutParams(BvTheme.dp(92), BvTheme.dp(54)).apply {
            marginEnd = BvTheme.dp(10)
        })
        quoteVideoCol.orientation = LinearLayout.VERTICAL
        quoteVideoTitle.maxLines = 2
        quoteVideoTitle.ellipsize = TextUtils.TruncateAt.END
        quoteVideoCol.addView(quoteVideoTitle)
        quoteVideoMeta.maxLines = 1
        quoteVideoMeta.ellipsize = TextUtils.TruncateAt.END
        quoteVideoCol.addView(quoteVideoMeta, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(4)
        })
        quoteVideoRow.addView(quoteVideoCol, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        quoteContent.addView(quoteVideoRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(8)
        })

        quoteThumbsRow.orientation = LinearLayout.HORIZONTAL
        quoteContent.addView(quoteThumbsRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(8)
        })

        quoteContainer.addView(quoteContent, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        cardRoot.addView(quoteContainer, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(10)
        })

        // Footer: iOS exact order Like -> Comment -> Forward
        cardRoot.addView(footerDivider, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 1).apply {
            topMargin = BvTheme.dp(12)
        })
        footerRow.orientation = LinearLayout.HORIZONTAL
        footerRow.gravity = Gravity.CENTER_VERTICAL
        likeSlot = FooterActionSlot(context, R.drawable.ic_thumb_up_16)
        commentSlot = FooterActionSlot(context, R.drawable.ic_comment_16)
        forwardSlot = FooterActionSlot(context, R.drawable.ic_share_16)
        footerRow.addView(likeSlot, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        footerRow.addView(commentSlot, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        footerRow.addView(forwardSlot, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        cardRoot.addView(footerRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(6)
        })

        val cardLp = if (constrainedMaxWidthDp > 0) {
            LayoutParams(BvTheme.dp(constrainedMaxWidthDp), LayoutParams.WRAP_CONTENT, Gravity.CENTER_HORIZONTAL)
        } else {
            LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)
        }
        addView(cardRoot, cardLp)

        applyTheme()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        if (constrainedMaxWidthDp > 0) {
            val avail = MeasureSpec.getSize(widthMeasureSpec)
            val maxPx = BvTheme.dp(constrainedMaxWidthDp)
            val target = if (avail > maxPx) maxPx else avail
            val lp = cardRoot.layoutParams
            if (lp.width != target) {
                lp.width = target
                cardRoot.layoutParams = lp
            }
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    fun setConstrainedMaxWidthDp(maxDp: Int) {
        if (constrainedMaxWidthDp == maxDp) return
        constrainedMaxWidthDp = maxDp
        val lp = cardRoot.layoutParams as LayoutParams
        lp.gravity = if (maxDp > 0) Gravity.CENTER_HORIZONTAL else Gravity.START
        lp.width = if (maxDp > 0) LayoutParams.WRAP_CONTENT else LayoutParams.MATCH_PARENT
        cardRoot.layoutParams = lp
        requestLayout()
    }

    fun bind(
        item: DynamicItem,
        onAuthorTap: (Long) -> Unit,
        onVideoTap: (VideoCardItem) -> Unit,
        onOpenDetail: (DynamicItem) -> Unit,
        onCommentTap: ((DynamicItem) -> Unit)? = null,
        onQuoteTap: ((DynamicItem) -> Unit)? = null,
        imageViewerHostProvider: (() -> ViewGroup?)? = null,
        isInlineImageViewer: (() -> Boolean)? = null,
    ) {
        this.imageViewerHostProvider = imageViewerHostProvider
        this.inlineImageViewerProvider = isInlineImageViewer
        boundId = item.id
        boundKind = item.kind
        bodyExpanded = false
        bodyView.maxLines = 6

        val authorText = item.author.ifEmpty { "UP主" }
        authorView.text = authorText
        avatarInitial.text = authorText.trim().firstOrNull()?.toString() ?: "U"
        timeView.text = item.time
        timeView.visibility = if (item.time.isNotEmpty()) View.VISIBLE else View.GONE

        kindBadge.text = when (item.kind) {
            "video" -> "投稿视频"
            "article" -> "专栏"
            "forward" -> "转发动态"
            "draw" -> "图文"
            else -> "动态"
        }

        if (item.avatar.isNotEmpty() && item.avatar != lastAvatarUrl) {
            lastAvatarUrl = item.avatar
            avatarView.visibility = View.VISIBLE
            BvImageLoader.loadAvatar(avatarView, item.avatar)
        } else if (item.avatar.isEmpty()) {
            lastAvatarUrl = ""
            avatarView.setImageDrawable(null)
            avatarView.visibility = View.GONE
        }
        val authorTapListener = OnClickListener {
            if (item.authorMid > 0) onAuthorTap(item.authorMid) else onOpenDetail(item)
        }
        avatarFrame.setOnClickListener(authorTapListener)
        authorView.setOnClickListener(authorTapListener)

        if (item.title.isNotEmpty()) {
            titleView.visibility = View.VISIBLE
            titleView.text = item.title
        } else {
            titleView.visibility = View.GONE
        }

        if (item.text.isNotEmpty()) {
            bodyView.visibility = View.VISIBLE
            bindEmojiText(bodyView, item.text, item.emojis, item.id)
            // Exclude article/column items strictly from inline expand/floating collapse
            val canExpandLong = item.kind != "article" && (item.text.length > 180 || item.text.count { it == '\n' } >= 6)
            expandToggle.visibility = if (canExpandLong) View.VISIBLE else View.GONE
            expandToggle.text = "展开"
        } else {
            emojiJob?.cancel()
            bodyView.visibility = View.GONE
            expandToggle.visibility = View.GONE
        }

        renderImagesGrid(item.imageItems)

        val video = item.video
        if (video != null) {
            videoCard.visibility = View.VISIBLE
            if (video.coverUrl != lastVideoCoverUrl) {
                lastVideoCoverUrl = video.coverUrl
                BvImageLoader.loadCover(videoCover, video.coverUrl, BvTheme.dp(124), BvTheme.dp(74), 0f)
            }
            videoDuration.text = video.durationText
            videoDuration.visibility = if (video.durationText.isNotEmpty()) View.VISIBLE else View.GONE
            videoTitle.text = video.title
            val metaParts = buildList {
                if (video.authorName.isNotEmpty()) add(video.authorName)
                if (video.viewCount > 0) add("${BvComponents.formatCount(video.viewCount)} 播放")
                if (video.danmakuCount > 0) add("${BvComponents.formatCount(video.danmakuCount)} 弹幕")
            }
            videoMeta.text = metaParts.joinToString(" · ").ifEmpty { "点击播放视频" }
            videoCard.setOnClickListener { onVideoTap(video) }
        } else {
            lastVideoCoverUrl = ""
            videoCard.visibility = View.GONE
            videoCard.setOnClickListener(null)
        }

        val origin = item.origin
        if (origin != null) {
            quoteContainer.visibility = View.VISIBLE
            quoteAuthor.text = if (origin.author.isNotEmpty()) "@${origin.author}" else "原动态"
            quoteAuthor.setOnClickListener {
                if (origin.authorMid > 0) onAuthorTap(origin.authorMid) else (onQuoteTap ?: onOpenDetail)(origin)
            }
            if (origin.title.isNotEmpty()) {
                quoteTitle.visibility = View.VISIBLE
                quoteTitle.text = origin.title
            } else {
                quoteTitle.visibility = View.GONE
            }
            if (origin.text.isNotEmpty()) {
                quoteBody.visibility = View.VISIBLE
                quoteBody.text = origin.text
            } else {
                quoteBody.visibility = View.GONE
            }

            val qVid = origin.video
            if (qVid != null) {
                quoteVideoRow.visibility = View.VISIBLE
                if (qVid.coverUrl != lastQuoteVideoCoverUrl) {
                    lastQuoteVideoCoverUrl = qVid.coverUrl
                    BvImageLoader.loadCover(quoteVideoCover, qVid.coverUrl, BvTheme.dp(92), BvTheme.dp(54), 0f)
                }
                quoteVideoTitle.text = qVid.title
                quoteVideoMeta.text = buildList {
                    if (qVid.authorName.isNotEmpty()) add(qVid.authorName)
                    if (qVid.viewCount > 0) add("${BvComponents.formatCount(qVid.viewCount)} 播放")
                }.joinToString(" · ")
                quoteVideoRow.setOnClickListener { onVideoTap(qVid) }
            } else {
                lastQuoteVideoCoverUrl = ""
                quoteVideoRow.visibility = View.GONE
            }

            renderQuoteThumbnails(origin.imageItems)
            quoteContainer.setOnClickListener { (onQuoteTap ?: onOpenDetail)(origin) }
        } else {
            lastQuoteVideoCoverUrl = ""
            quoteContainer.visibility = View.GONE
            quoteContainer.setOnClickListener(null)
        }

        // Strict iOS footer order: Like -> Comment -> Forward
        likeSlot.labelView.text = if (item.like > 0) BvComponents.formatCount(item.like) else "赞"
        commentSlot.labelView.text = if (item.comment > 0) BvComponents.formatCount(item.comment) else "评论"
        forwardSlot.labelView.text = if (item.forward > 0) BvComponents.formatCount(item.forward) else "转发"

        likeSlot.setOnClickListener { onOpenDetail(item) }
        commentSlot.setOnClickListener { (onCommentTap ?: onOpenDetail)(item) }
        forwardSlot.setOnClickListener { onOpenDetail(item) }
        cardRoot.setOnClickListener { onOpenDetail(item) }
    }

    private fun renderImagesGrid(images: List<DynamicImage>) {
        imagesContainer.removeAllViews()
        if (images.isEmpty()) {
            imagesContainer.visibility = View.GONE
            return
        }
        imagesContainer.visibility = View.VISIBLE
        val allUrls = images.map { it.url }
        val displayCount = min(images.size, 4)
        val overflow = (images.size - 4).coerceAtLeast(0)
        val gap = BvTheme.dp(6)

        if (displayCount == 1) {
            val img = images[0]
            val ratio = if (img.width > 0 && img.height > 0) {
                (img.width.toFloat() / img.height.toFloat()).coerceIn(0.62f, 1.85f)
            } else {
                1.45f
            }
            val singleTile = createAspectImageTile(
                img = img,
                aspectRatio = ratio,
                maxWidthDp = 230,
                minHeightDp = 96,
                maxHeightDp = 160,
                overflowCount = 0,
                onClick = { presentImageViewer(allUrls, 0) },
            )
            imagesContainer.addView(
                singleTile,
                LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT),
            )
            return
        }

        val cols = if (displayCount == 3) 3 else 2
        val tileAspect = if (displayCount == 2) 1.15f else 1f
        val maxGridWidthDp = when (displayCount) {
            2 -> 270
            3 -> 312
            else -> 228 // Compact 2x2 4-grid (~111dp per tile -> ~228dp total height)
        }
        val tileMaxHeightDp = when (displayCount) {
            2 -> 124
            3 -> 100
            else -> 111
        }
        val gridWrap = object : LinearLayout(context) {
            override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
                val avail = MeasureSpec.getSize(widthMeasureSpec)
                val cap = BvTheme.dp(maxGridWidthDp)
                val finalW = if (MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.UNSPECIFIED) {
                    cap
                } else {
                    min(avail, cap)
                }
                super.onMeasure(MeasureSpec.makeMeasureSpec(finalW, MeasureSpec.EXACTLY), heightMeasureSpec)
            }
        }.apply {
            orientation = LinearLayout.VERTICAL
        }

        var index = 0
        while (index < displayCount) {
            val row = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL }
            for (c in 0 until cols) {
                if (index < displayCount) {
                    val imgIdx = index
                    val img = images[imgIdx]
                    val extra = if (imgIdx == 3 && overflow > 0) overflow else 0
                    val tile = createAspectImageTile(
                        img = img,
                        aspectRatio = tileAspect,
                        maxWidthDp = 0,
                        minHeightDp = 76,
                        maxHeightDp = tileMaxHeightDp,
                        overflowCount = extra,
                        onClick = { presentImageViewer(allUrls, imgIdx) },
                    )
                    row.addView(
                        tile,
                        LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f).apply {
                            if (c < cols - 1) marginEnd = gap
                        },
                    )
                    index++
                } else {
                    row.addView(View(context), LinearLayout.LayoutParams(0, 1, 1f))
                }
            }
            gridWrap.addView(
                row,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                    if (index < displayCount) bottomMargin = gap
                },
            )
        }
        imagesContainer.addView(
            gridWrap,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT),
        )
    }

    private fun createAspectImageTile(
        img: DynamicImage,
        aspectRatio: Float,
        maxWidthDp: Int,
        minHeightDp: Int,
        maxHeightDp: Int,
        overflowCount: Int,
        onClick: () -> Unit,
    ): FrameLayout {
        val minHPx = BvTheme.dp(minHeightDp)
        val maxHPx = BvTheme.dp(maxHeightDp)
        val maxWPx = if (maxWidthDp > 0) BvTheme.dp(maxWidthDp) else Int.MAX_VALUE
        val tile = object : FrameLayout(context) {
            override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
                val availW = MeasureSpec.getSize(widthMeasureSpec)
                val targetW = if (availW > 0) min(availW, maxWPx) else BvTheme.dp(200)
                val rawH = (targetW / aspectRatio).roundToInt()
                val targetH = rawH.coerceIn(minHPx, maxHPx)
                val finalW = if (maxWidthDp > 0 && rawH > maxHPx) {
                    (targetH * aspectRatio).roundToInt().coerceIn(BvTheme.dp(96), targetW)
                } else {
                    targetW
                }
                super.onMeasure(
                    MeasureSpec.makeMeasureSpec(finalW, MeasureSpec.EXACTLY),
                    MeasureSpec.makeMeasureSpec(targetH, MeasureSpec.EXACTLY),
                )
            }
        }
        clipRounded(tile, BvTheme.Radius.COVER)
        val iv = ImageView(context).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            setBackgroundColor(BvTheme.color(ColorRole.Skeleton))
        }
        tile.addView(iv, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        val reqH: Int
        val reqW: Int
        if (maxWidthDp > 0) {
            val rawH = (maxWPx / aspectRatio).roundToInt()
            reqH = rawH.coerceIn(minHPx, maxHPx)
            reqW = if (rawH > maxHPx) {
                (reqH * aspectRatio).roundToInt().coerceIn(BvTheme.dp(96), maxWPx)
            } else {
                maxWPx
            }
        } else {
            reqH = maxHPx
            reqW = (maxHPx * aspectRatio).roundToInt().coerceAtLeast(BvTheme.dp(80))
        }
        BvImageLoader.loadCover(iv, img.url, reqW, reqH, 0f)

        val isLongImage = img.width > 0 && img.height > img.width * 2
        if (overflowCount > 0) {
            val scrim = View(context).apply {
                setBackgroundColor(BvTheme.color(ColorRole.MediaScrim))
            }
            tile.addView(scrim, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            val plusLabel = TextView(context).apply {
                text = "+$overflowCount"
                gravity = Gravity.CENTER
            }
            BvTheme.applyText(plusLabel, TextRole.PageTitle, ColorRole.OnMedia, monospacedDigits = true)
            tile.addView(plusLabel, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER))
        } else if (isLongImage) {
            val longBadge = TextView(context).apply {
                text = "长图"
                gravity = Gravity.CENTER
                setPadding(BvTheme.dp(6), BvTheme.dp(2), BvTheme.dp(6), BvTheme.dp(2))
                background = GradientDrawable().apply {
                    cornerRadius = BvTheme.dpF(BvTheme.Radius.MICRO)
                    setColor(BvTheme.color(ColorRole.MediaScrim))
                }
            }
            BvTheme.applyText(longBadge, TextRole.Micro, ColorRole.OnMedia)
            tile.addView(
                longBadge,
                LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.END).apply {
                    marginEnd = BvTheme.dp(6)
                    bottomMargin = BvTheme.dp(6)
                },
            )
        }

        BvComponents.applyPressFeedback(tile)
        tile.setOnClickListener { onClick() }
        return tile
    }

    private fun renderQuoteThumbnails(images: List<DynamicImage>) {
        quoteThumbsRow.removeAllViews()
        if (images.isEmpty()) {
            quoteThumbsRow.visibility = View.GONE
            return
        }
        quoteThumbsRow.visibility = View.VISIBLE
        val allUrls = images.map { it.url }
        val limit = min(images.size, 3)
        for (i in 0 until limit) {
            val thumb = ImageView(context).apply {
                scaleType = ImageView.ScaleType.CENTER_CROP
                setBackgroundColor(BvTheme.color(ColorRole.Skeleton))
                clipRounded(this, BvTheme.Radius.CONTROL)
                BvComponents.applyPressFeedback(this)
                setOnClickListener { presentImageViewer(allUrls, i) }
            }
            quoteThumbsRow.addView(
                thumb,
                LinearLayout.LayoutParams(BvTheme.dp(68), BvTheme.dp(68)).apply {
                    if (i < limit - 1) marginEnd = BvTheme.dp(6)
                },
            )
            BvImageLoader.loadCover(thumb, images[i].url, BvTheme.dp(68), BvTheme.dp(68), 0f)
        }
    }

    private suspend fun fetchDrawableAwait(url: String, widthPx: Int, heightPx: Int): Drawable? =
        suspendCancellableCoroutine { cont ->
            val disp = BvImageLoader.fetchDrawable(context, url, widthPx, heightPx) { d ->
                if (cont.isActive) cont.resumeWith(Result.success(d))
            }
            cont.invokeOnCancellation { disp.dispose() }
        }

    private fun bindEmojiText(target: TextView, text: String, emojis: List<CommentEmote>, id: String) {
        emojiJob?.cancel()
        target.text = text
        if (emojis.isEmpty()) return
        val emojiMap = HashMap<String, String>(emojis.size)
        for (e in emojis) {
            if (e.text.isNotEmpty() && e.url.isNotEmpty()) {
                emojiMap[e.text] = e.url
            }
        }
        val regex = Regex("\\[[^\\[\\]]+\\]")
        val matches = regex.findAll(text).filter { emojiMap.containsKey(it.value) }.toList()
        if (matches.isEmpty()) return

        emojiJob = scope.launch {
            val loaded = LinkedHashMap<String, Drawable>()
            val sizePx = BvTheme.dp(17)
            for (m in matches) {
                val key = m.value
                if (loaded.containsKey(key)) continue
                val url = emojiMap[key] ?: continue
                val d = fetchDrawableAwait(url, sizePx, sizePx) ?: continue
                d.setBounds(0, 0, sizePx, sizePx)
                loaded[key] = d
            }
            if (loaded.isEmpty() || boundId != id) return@launch
            val sb = SpannableStringBuilder(text)
            for (m in matches) {
                val d = loaded[m.value] ?: continue
                sb.setSpan(ImageSpan(d, ImageSpan.ALIGN_BOTTOM), m.range.first, m.range.last + 1, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
            target.text = sb
        }
    }

    fun syncThemeIfNeeded() {
        if (lastThemeDark != BvTheme.isDark || lastHasWallpaper != BvBackgroundManager.hasWallpaper()) {
            applyTheme()
        }
    }

    fun applyTheme() {
        BvComponents.styleSurfaceCard(cardRoot, radiusDp = BvTheme.Radius.PANEL, useTranslucentWhenWallpaper = true)
        avatarInitial.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(BvTheme.color(ColorRole.ControlFill))
        }
        BvTheme.applyText(avatarInitial, TextRole.CommentName, ColorRole.TextSecondary)
        avatarRing.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(Color.TRANSPARENT)
            setStroke(BvTheme.dpF(1.5f).toInt().coerceAtLeast(1), BvTheme.color(ColorRole.Separator))
        }

        BvTheme.applyText(authorView, TextRole.CardTitle, ColorRole.TextPrimary)
        BvTheme.applyText(timeView, TextRole.Micro, ColorRole.TextTertiary)

        kindBadge.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(BvTheme.Radius.BADGE)
            setColor(BvTheme.color(ColorRole.ControlFill))
        }
        BvTheme.applyText(kindBadge, TextRole.Micro, ColorRole.TextSecondary)

        BvTheme.applyText(titleView, TextRole.CardTitle, ColorRole.TextPrimary)
        BvTheme.applyText(bodyView, TextRole.Body, ColorRole.TextPrimary)
        BvTheme.applyText(expandToggle, TextRole.CommentMeta, ColorRole.ReplyLink)

        videoCard.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(BvTheme.Radius.SURFACE)
            setColor(BvTheme.color(ColorRole.ReplyBox))
        }
        videoCover.setBackgroundColor(BvTheme.color(ColorRole.Skeleton))
        videoDuration.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(BvTheme.Radius.MICRO)
            setColor(BvTheme.color(ColorRole.MediaScrim))
        }
        BvTheme.applyText(videoDuration, TextRole.Micro, ColorRole.OnMedia, monospacedDigits = true)
        BvTheme.applyText(videoTitle, TextRole.CardTitle, ColorRole.TextPrimary)
        BvTheme.applyText(videoMeta, TextRole.Micro, ColorRole.TextSecondary)

        quoteContainer.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(BvTheme.Radius.SURFACE)
            setColor(BvTheme.color(ColorRole.ReplyBox))
        }
        quoteRule.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(2f)
            setColor(BvTheme.color(ColorRole.Accent))
        }
        BvTheme.applyText(quoteAuthor, TextRole.CommentName, ColorRole.AccentText)
        BvTheme.applyText(quoteTitle, TextRole.CardTitle, ColorRole.TextPrimary)
        BvTheme.applyText(quoteBody, TextRole.Body, ColorRole.TextSecondary)
        quoteVideoRow.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(BvTheme.Radius.CONTROL)
            setColor(BvTheme.color(ColorRole.ControlFill))
        }
        quoteVideoCover.setBackgroundColor(BvTheme.color(ColorRole.Skeleton))
        BvTheme.applyText(quoteVideoTitle, TextRole.Meta, ColorRole.TextPrimary)
        BvTheme.applyText(quoteVideoMeta, TextRole.Micro, ColorRole.TextSecondary)

        footerDivider.setBackgroundColor(BvTheme.color(ColorRole.CommentDivider))
        val slots = listOf(likeSlot, commentSlot, forwardSlot)
        slots.forEach { slot ->
            slot.iconView.setColorFilter(BvTheme.color(ColorRole.TextTertiary))
            BvTheme.applyText(slot.labelView, TextRole.Meta, ColorRole.TextTertiary, monospacedDigits = true)
        }
        lastThemeDark = BvTheme.isDark
        lastHasWallpaper = BvBackgroundManager.hasWallpaper()
    }

    private fun clipCircle(view: View) {
        view.clipToOutline = true
        view.outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(v: View, outline: Outline) {
                outline.setOval(0, 0, v.width, v.height)
            }
        }
    }

    private fun clipRounded(view: View, radiusDp: Float) {
        view.clipToOutline = true
        view.outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(v: View, outline: Outline) {
                outline.setRoundRect(0, 0, v.width, v.height, BvTheme.dpF(radiusDp))
            }
        }
    }

    private fun presentImageViewer(urls: List<String>, initialIndex: Int) {
        if (urls.isEmpty()) return
        val activityContent = ((context as? android.app.Activity)?.findViewById<ViewGroup>(android.R.id.content))
            ?: (rootView as? ViewGroup)
        val host = imageViewerHostProvider?.invoke() ?: activityContent ?: return
        val embedded = inlineImageViewerProvider?.invoke() == true
        var overlayRef: ImageViewerOverlay? = null
        val overlay = ImageViewerOverlay(context, urls, initialIndex, embeddedInPanel = embedded) {
            overlayRef?.let { v -> (v.parent as? ViewGroup)?.removeView(v) }
        }
        overlayRef = overlay
        host.addView(overlay, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
    }

    override fun onDetachedFromWindow() {
        emojiJob?.cancel()
        scope.cancel()
        super.onDetachedFromWindow()
    }
}
