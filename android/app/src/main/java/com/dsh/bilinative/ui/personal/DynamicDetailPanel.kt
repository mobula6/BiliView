package com.dsh.bilinative.ui.personal

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.graphics.Outline
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.TextPaint
import android.text.TextUtils
import android.text.method.LinkMovementMethod
import android.text.style.ClickableSpan
import android.text.style.ImageSpan
import android.view.Gravity
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.ViewOutlineProvider
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.OverScroller
import com.dsh.bilinative.ui.common.BvLoadingSpinnerView
import android.widget.TextView
import androidx.core.view.NestedScrollingParent2
import androidx.core.view.NestedScrollingParentHelper
import androidx.core.view.ViewCompat
import com.dsh.bilinative.R
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.CommentEmote
import com.dsh.bilinative.core.DynamicBlock
import com.dsh.bilinative.core.DynamicImage
import com.dsh.bilinative.core.DynamicItem
import com.dsh.bilinative.core.VideoCardItem
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.comment.CommentDetailPanel
import com.dsh.bilinative.ui.comment.CommentsPanel
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.ImageViewerOverlay
import com.dsh.bilinative.ui.common.PanelContentView
import com.dsh.bilinative.ui.common.PopInterceptable
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.math.abs
import kotlin.math.min

/**
 * 1:1 port of iOS `BNDynamicDetailViewController`:
 * - 48dp centered "专栏" / "动态" header + back button + right comment-jump capsule (`ic_comment_16`)
 * - Single continuous scroll hosting centered maxW=680dp body column + embedded CommentsPanel
 * - Long-body >260dp fold with bottom gradient fade + "展开全文" (`ic_chevron_down_14`)
 * - Full opus rich-block rendering (heading/quote/list/divider/video/image/links)
 * - Two-step field-merge hydration (`apiDynamicDetailUrl` -> `apiArticleDetailUrl`)
 */
class DynamicDetailPanel(
    context: Context,
    private val initialItem: DynamicItem,
    private val onBack: () -> Unit,
    private val onOpenVideo: (VideoCardItem) -> Unit,
    private val onOpenUserSpace: (Long) -> Unit,
    private val onSearchWord: (String) -> Unit,
    private val inlineMode: Boolean = false,
    private val onOpenUrl: ((String) -> Unit)? = null,
    private val onPushReplyPanel: ((CommentDetailPanel) -> Unit)? = null,
    private val onPopReplyPanel: (() -> Unit)? = null,
    private val scrollToComments: Boolean = false,
    private val imageViewerHostProvider: (() -> ViewGroup?)? = null,
    private val isInlineImageViewer: (() -> Boolean)? = null,
) : FrameLayout(context), PopInterceptable, PanelContentView {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private val mainColumn = LinearLayout(context)
    private val headerBar = FrameLayout(context)
    private val backBtn = BvComponents.createIconView(context, R.drawable.ic_chevron_left_20, 20, ColorRole.TextSecondary)
    private val headerTitle = TextView(context)
    private val commentJumpBtn = LinearLayout(context)
    private val commentJumpIcon = ImageView(context)
    private val commentJumpText = TextView(context)
    private val headerDivider = View(context)

    private val scrollHost = ContinuousDetailContainer(context)
    private val bodyWrap = FrameLayout(context)
    private val bodyColumn = LinearLayout(context)

    // Author + title header inside bodyColumn
    private val authorRow = LinearLayout(context)
    private val avatarFrame = FrameLayout(context)
    private val avatarRing = View(context)
    private val avatarInitial = TextView(context)
    private val avatarView = ImageView(context)
    private val authorCol = LinearLayout(context)
    private val authorName = TextView(context)
    private val timeView = TextView(context)
    private val articleTitle = TextView(context)

    // Foldable content wrapper (> 260dp fold + bottom gradient + 展开全文)
    private val foldableFrame = FrameLayout(context)
    private val blocksContainer = LinearLayout(context)
    private val foldFadeOverlay = View(context)
    private val expandRow = LinearLayout(context)
    private val expandLabel = TextView(context)
    private val expandChevron = ImageView(context)

    private val hydratingRow = LinearLayout(context)
    private val hydratingSpinner = BvLoadingSpinnerView(context)
    private val hydratingLabel = TextView(context)

    private val mediaSection = LinearLayout(context)
    private val videoCard = LinearLayout(context)
    private val videoCoverFrame = FrameLayout(context)
    private val videoCover = ImageView(context)
    private val videoDuration = TextView(context)
    private val videoInfoCol = LinearLayout(context)
    private val videoTitle = TextView(context)
    private val videoMeta = TextView(context)

    private val quoteBox = LinearLayout(context)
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

    private val statsDivider = View(context)
    private val statsLabel = TextView(context)
    private val bodyBottomDivider = View(context)

    private val overlaySlot = FrameLayout(context)

    private val commentsPanel: CommentsPanel

    private var currentItem: DynamicItem = initialItem
    private var topInsetPx = 0
    private var bodyExpanded = false
    private var hydratingArticle = false
    private var commentsTotal = initialItem.comment.toInt().coerceAtLeast(0)
    private var configuredOid = 0L
    private var configuredType = 0
    private var lastAvatarUrl = ""
    private var lastVideoCoverUrl = ""
    private var lastQuoteVideoCoverUrl = ""
    private var lastThemeDark: Boolean? = null
    private var didAutoScrollToComments = false
    private val galleryUrls = ArrayList<String>()

    init {
        isClickable = true
        mainColumn.orientation = LinearLayout.VERTICAL

        // 48dp centered header bar + back + comment jump capsule
        headerBar.setPadding(BvTheme.dp(8), 0, BvTheme.dp(12), 0)
        backBtn.setPadding(BvTheme.dp(12), BvTheme.dp(12), BvTheme.dp(12), BvTheme.dp(12))
        backBtn.setOnClickListener {
            if (!onHostBackPressed()) onBack()
        }
        val targetMin = BvTheme.dp(BvTheme.Layout.TOUCH_TARGET_MIN)
        headerBar.addView(backBtn, LayoutParams(targetMin, targetMin, Gravity.START or Gravity.CENTER_VERTICAL))

        headerTitle.apply {
            gravity = Gravity.CENTER
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        headerBar.addView(
            headerTitle,
            LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER).apply {
                marginStart = BvTheme.dp(64)
                marginEnd = BvTheme.dp(88)
            },
        )

        commentJumpBtn.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            minimumHeight = BvTheme.dp(32)
            setPadding(BvTheme.dp(12), 0, BvTheme.dp(12), 0)
            BvComponents.applyPressFeedback(this)
            setOnClickListener { scrollHost.scrollToCommentsSmooth() }
        }
        commentJumpIcon.setImageResource(R.drawable.ic_comment_16)
        commentJumpBtn.addView(
            commentJumpIcon,
            LinearLayout.LayoutParams(BvTheme.dp(15), BvTheme.dp(15)).apply {
                marginEnd = BvTheme.dp(5)
            },
        )
        commentJumpText.maxLines = 1
        commentJumpBtn.addView(commentJumpText)
        headerBar.addView(commentJumpBtn, LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(32), Gravity.END or Gravity.CENTER_VERTICAL))

        mainColumn.addView(headerBar, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(48)))
        mainColumn.addView(headerDivider, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 1))

        // Body column centered at maxW=680dp
        bodyColumn.orientation = LinearLayout.VERTICAL
        bodyColumn.setPadding(BvTheme.dp(18), BvTheme.dp(16), BvTheme.dp(18), BvTheme.dp(8))

        buildAuthorAndTitleSection()
        buildFoldableBlocksSection()
        buildMediaVideoQuoteStats()

        bodyWrap.addView(
            bodyColumn,
            LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER_HORIZONTAL),
        )
        scrollHost.addView(bodyWrap, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        commentsPanel = CommentsPanel(
            context = context,
            onSearchWord = onSearchWord,
            onCountUpdated = { count ->
                if (count > commentsTotal) {
                    commentsTotal = count
                    updateCommentJumpAndStats()
                }
            },
            onAuthorTap = { mid -> if (mid > 0L) onOpenUserSpace(mid) },
            hostRootForToast = this,
            onOpenUrl = onOpenUrl,
            onPushReplyPanel = onPushReplyPanel ?: { panel -> pushOverlay(panel) },
            onPopReplyPanel = onPopReplyPanel ?: { popOverlay(); Unit },
            imageViewerHostProvider = imageViewerHostProvider?.let { provider ->
                { provider() ?: this@DynamicDetailPanel }
            },
            isInlineImageViewer = isInlineImageViewer,
        ).apply {
            setInsideSurfaceCard(inlineMode)
        }
        scrollHost.addView(commentsPanel, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        mainColumn.addView(scrollHost, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        addView(mainColumn, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        overlaySlot.visibility = GONE
        addView(overlaySlot, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        bindItem(initialItem)
        applyTheme()
        loadFreshDetail()

        if (scrollToComments) {
            post {
                if (!didAutoScrollToComments) {
                    didAutoScrollToComments = true
                    scrollHost.scrollToCommentsSmooth()
                }
            }
        }
    }

    private fun buildAuthorAndTitleSection() {
        authorRow.orientation = LinearLayout.HORIZONTAL
        authorRow.gravity = Gravity.CENTER_VERTICAL
        BvComponents.applyPressFeedback(authorRow)

        avatarView.scaleType = ImageView.ScaleType.CENTER_CROP
        avatarInitial.gravity = Gravity.CENTER
        clipCircle(avatarInitial)
        clipCircle(avatarView)
        avatarFrame.addView(avatarInitial, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        avatarFrame.addView(avatarView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        avatarFrame.addView(avatarRing, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        authorRow.addView(
            avatarFrame,
            LinearLayout.LayoutParams(BvTheme.dp(44), BvTheme.dp(44)).apply {
                marginEnd = BvTheme.dp(12)
            },
        )

        authorCol.orientation = LinearLayout.VERTICAL
        authorName.maxLines = 1
        authorName.ellipsize = TextUtils.TruncateAt.END
        authorCol.addView(authorName)
        timeView.maxLines = 1
        authorCol.addView(timeView, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(3)
        })
        authorRow.addView(authorCol, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        bodyColumn.addView(authorRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        articleTitle.maxLines = 4
        bodyColumn.addView(
            articleTitle,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = BvTheme.dp(14)
            },
        )
    }

    private fun buildFoldableBlocksSection() {
        blocksContainer.orientation = LinearLayout.VERTICAL
        foldableFrame.addView(blocksContainer, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        foldFadeOverlay.visibility = GONE
        foldableFrame.addView(
            foldFadeOverlay,
            LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(52), Gravity.BOTTOM),
        )
        bodyColumn.addView(
            foldableFrame,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = BvTheme.dp(12)
            },
        )

        expandRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            minimumHeight = BvTheme.dp(36)
            visibility = GONE
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                bodyExpanded = true
                rebuildBodyContent()
            }
        }
        expandLabel.text = "展开全文"
        expandChevron.setImageResource(R.drawable.ic_chevron_down_14)
        expandRow.addView(expandLabel, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            marginEnd = BvTheme.dp(4)
        })
        expandRow.addView(expandChevron, LinearLayout.LayoutParams(BvTheme.dp(14), BvTheme.dp(14)))
        bodyColumn.addView(expandRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(36)))

        hydratingRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            visibility = GONE
            setPadding(0, BvTheme.dp(10), 0, BvTheme.dp(6))
        }
        hydratingRow.addView(
            hydratingSpinner,
            LinearLayout.LayoutParams(BvTheme.dp(18), BvTheme.dp(18)).apply {
                marginEnd = BvTheme.dp(8)
            },
        )
        hydratingLabel.text = ""
        hydratingRow.addView(hydratingLabel)
        bodyColumn.addView(hydratingRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
    }

    private fun buildMediaVideoQuoteStats() {
        mediaSection.orientation = LinearLayout.VERTICAL
        bodyColumn.addView(
            mediaSection,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = BvTheme.dp(10)
            },
        )

        // Embedded video card
        videoCard.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(10), BvTheme.dp(10), BvTheme.dp(12), BvTheme.dp(10))
            BvComponents.applyPressFeedback(this)
        }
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
        bodyColumn.addView(
            videoCard,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = BvTheme.dp(12)
            },
        )

        // Forwarded quote box with 3dp left Accent rule
        quoteBox.apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, BvTheme.dp(12), BvTheme.dp(12), BvTheme.dp(12))
            BvComponents.applyPressFeedback(this)
        }
        quoteBox.addView(
            quoteRule,
            LinearLayout.LayoutParams(BvTheme.dp(3), LayoutParams.MATCH_PARENT).apply {
                marginStart = BvTheme.dp(10)
                marginEnd = BvTheme.dp(10)
            },
        )
        quoteContent.orientation = LinearLayout.VERTICAL
        quoteAuthor.maxLines = 1
        quoteContent.addView(quoteAuthor)
        quoteTitle.maxLines = 3
        quoteContent.addView(quoteTitle, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(4)
        })
        quoteBody.maxLines = 8
        quoteContent.addView(quoteBody, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(4)
        })

        quoteVideoRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8))
        }
        quoteVideoCover.scaleType = ImageView.ScaleType.CENTER_CROP
        clipRounded(quoteVideoCover, BvTheme.Radius.BADGE)
        quoteVideoRow.addView(
            quoteVideoCover,
            LinearLayout.LayoutParams(BvTheme.dp(92), BvTheme.dp(54)).apply {
                marginEnd = BvTheme.dp(10)
            },
        )
        quoteVideoCol.orientation = LinearLayout.VERTICAL
        quoteVideoTitle.maxLines = 2
        quoteVideoCol.addView(quoteVideoTitle)
        quoteVideoMeta.maxLines = 1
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
        quoteBox.addView(quoteContent, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        bodyColumn.addView(
            quoteBox,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = BvTheme.dp(12)
            },
        )

        // Stats row + divider separating body from comments
        bodyColumn.addView(
            statsDivider,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 1).apply {
                topMargin = BvTheme.dp(16)
            },
        )
        bodyColumn.addView(
            statsLabel,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = BvTheme.dp(10)
                bottomMargin = BvTheme.dp(6)
            },
        )
        bodyWrap.addView(
            bodyBottomDivider,
            LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(6), Gravity.BOTTOM),
        )
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val avail = MeasureSpec.getSize(widthMeasureSpec)
        val maxBodyPx = BvTheme.dp(680)
        val targetW = if (avail > maxBodyPx) maxBodyPx else avail
        val lp = bodyColumn.layoutParams as LayoutParams
        if (lp.width != targetW) {
            lp.width = targetW
            bodyColumn.layoutParams = lp
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    fun applyInsets(topPx: Int) {
        topInsetPx = topPx
        val extra = if (inlineMode) 0 else topInsetPx
        mainColumn.setPadding(0, extra, 0, 0)
    }

    private fun bindItem(item: DynamicItem) {
        currentItem = item
        if (item.comment > commentsTotal) {
            commentsTotal = item.comment.toInt()
        }

        val isArticle = item.kind == "article" || item.articleId > 0L
        headerTitle.text = if (isArticle) "专栏" else "动态"

        val displayAuthor = item.author.ifEmpty { "UP主" }
        authorName.text = displayAuthor
        avatarInitial.text = displayAuthor.trim().firstOrNull()?.toString() ?: "U"
        timeView.text = item.time
        timeView.visibility = if (item.time.isNotEmpty()) View.VISIBLE else View.GONE
        if (item.avatar.isNotEmpty() && item.avatar != lastAvatarUrl) {
            lastAvatarUrl = item.avatar
            avatarView.visibility = View.VISIBLE
            BvImageLoader.loadAvatar(avatarView, item.avatar)
        } else if (item.avatar.isEmpty()) {
            lastAvatarUrl = ""
            avatarView.setImageDrawable(null)
            avatarView.visibility = View.GONE
        }
        authorRow.setOnClickListener {
            if (item.authorMid > 0L) onOpenUserSpace(item.authorMid)
        }

        if (item.title.isNotEmpty()) {
            articleTitle.visibility = View.VISIBLE
            articleTitle.text = item.title
        } else {
            articleTitle.visibility = View.GONE
        }

        rebuildBodyContent()
        updateCommentJumpAndStats()

        if (item.commentOid > 0L && (configuredOid != item.commentOid || configuredType != item.commentType)) {
            configuredOid = item.commentOid
            configuredType = item.commentType.coerceAtLeast(1)
            commentsPanel.load(configuredOid, item.authorMid, replyType = configuredType)
        }
    }

    private fun rebuildBodyContent() {
        val item = currentItem
        blocksContainer.removeAllViews()
        mediaSection.removeAllViews()
        galleryUrls.clear()

        val hasBlocks = item.blocks.isNotEmpty()
        var blockHasImages = false
        val pendingImages = ArrayList<DynamicImage>()

        fun flushPendingImages() {
            if (pendingImages.isEmpty()) return
            blockHasImages = true
            val startIdx = galleryUrls.size
            for (im in pendingImages) {
                galleryUrls.add(im.url)
            }
            val gridWrap = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }
            renderCompactImageGrid(gridWrap, pendingImages.toList(), startIdx)
            blocksContainer.addView(
                gridWrap,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                    topMargin = BvTheme.dp(6)
                    bottomMargin = BvTheme.dp(6)
                },
            )
            pendingImages.clear()
        }

        if (hasBlocks) {
            for (b in item.blocks) {
                if (b.kind == "image") {
                    pendingImages.addAll(b.images)
                    continue
                }
                flushPendingImages()
                when (b.kind) {
                    "divider" -> {
                        val line = View(context).apply {
                            setBackgroundColor(BvTheme.color(ColorRole.Separator))
                        }
                        blocksContainer.addView(
                            line,
                            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 1).apply {
                                topMargin = BvTheme.dp(10)
                                bottomMargin = BvTheme.dp(10)
                            },
                        )
                    }
                    "heading" -> if (b.text.isNotEmpty()) {
                        val tv = TextView(context).apply {
                            text = b.text
                            gravity = mapAlign(b.align)
                            BvTheme.applyText(this, TextRole.SectionTitle, ColorRole.TextPrimary)
                        }
                        blocksContainer.addView(
                            tv,
                            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                                topMargin = BvTheme.dp(8)
                                bottomMargin = BvTheme.dp(4)
                            },
                        )
                    }
                    "quote" -> if (b.text.isNotEmpty()) {
                        val qWrap = LinearLayout(context).apply {
                            orientation = LinearLayout.HORIZONTAL
                            setPadding(0, BvTheme.dp(10), BvTheme.dp(12), BvTheme.dp(10))
                            background = GradientDrawable().apply {
                                cornerRadius = BvTheme.dpF(BvTheme.Radius.CONTROL)
                                setColor(BvTheme.color(ColorRole.ReplyBox))
                            }
                        }
                        val bar = View(context).apply {
                            background = GradientDrawable().apply {
                                cornerRadius = BvTheme.dpF(2f)
                                setColor(BvTheme.color(ColorRole.Accent))
                            }
                        }
                        qWrap.addView(
                            bar,
                            LinearLayout.LayoutParams(BvTheme.dp(3), LayoutParams.MATCH_PARENT).apply {
                                marginStart = BvTheme.dp(10)
                                marginEnd = BvTheme.dp(10)
                            },
                        )
                        val tv = createRichTextView(b.text, item.emojis, ColorRole.TextSecondary, item.id)
                        qWrap.addView(tv, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
                        blocksContainer.addView(
                            qWrap,
                            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                                topMargin = BvTheme.dp(6)
                                bottomMargin = BvTheme.dp(6)
                            },
                        )
                    }
                    "list" -> if (b.text.isNotEmpty()) {
                        val tv = createRichTextView("• ${b.text}", item.emojis, ColorRole.TextPrimary, item.id)
                        tv.setPadding(BvTheme.dp(8), BvTheme.dp(2), 0, BvTheme.dp(2))
                        blocksContainer.addView(
                            tv,
                            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                                topMargin = BvTheme.dp(2)
                                bottomMargin = BvTheme.dp(2)
                            },
                        )
                    }
                    "video" -> if (b.video != null) {
                        val v = b.video
                        val vCard = buildInlineBlockVideoCard(v)
                        blocksContainer.addView(
                            vCard,
                            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                                topMargin = BvTheme.dp(8)
                                bottomMargin = BvTheme.dp(8)
                            },
                        )
                    }
                    else -> if (b.text.isNotEmpty()) {
                        val tv = createRichTextView(b.text, item.emojis, ColorRole.TextPrimary, item.id)
                        tv.gravity = mapAlign(b.align)
                        if (b.bold) {
                            BvTheme.applyText(tv, TextRole.SectionTitle, ColorRole.TextPrimary)
                        }
                        blocksContainer.addView(
                            tv,
                            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                                topMargin = BvTheme.dp(4)
                                bottomMargin = BvTheme.dp(4)
                            },
                        )
                    }
                }
            }
            flushPendingImages()
        } else if (item.text.isNotEmpty()) {
            val tv = createRichTextView(item.text, item.emojis, ColorRole.TextPrimary, item.id)
            blocksContainer.addView(tv, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        }

        hydratingRow.visibility = View.GONE

        if (!blockHasImages && item.imageItems.isNotEmpty()) {
            mediaSection.visibility = View.VISIBLE
            val startIdx = galleryUrls.size
            for (im in item.imageItems) {
                galleryUrls.add(im.url)
            }
            renderCompactImageGrid(mediaSection, item.imageItems, startIdx)
        } else {
            mediaSection.visibility = View.GONE
        }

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
            videoMeta.text = buildList {
                if (video.authorName.isNotEmpty()) add(video.authorName)
                if (video.viewCount > 0) add("${BvComponents.formatCount(video.viewCount)} 播放")
                if (video.danmakuCount > 0) add("${BvComponents.formatCount(video.danmakuCount)} 弹幕")
            }.joinToString(" · ")
            videoCard.setOnClickListener { onOpenVideo(video) }
        } else {
            lastVideoCoverUrl = ""
            videoCard.visibility = View.GONE
        }

        val origin = item.origin
        if (origin != null) {
            quoteBox.visibility = View.VISIBLE
            quoteAuthor.text = if (origin.author.isNotEmpty()) "@${origin.author}" else "原动态"
            quoteAuthor.setOnClickListener {
                if (origin.authorMid > 0L) onOpenUserSpace(origin.authorMid) else pushQuoteDetail(origin)
            }
            quoteTitle.text = origin.title
            quoteTitle.visibility = if (origin.title.isNotEmpty()) View.VISIBLE else View.GONE
            quoteBody.text = origin.text
            quoteBody.visibility = if (origin.text.isNotEmpty()) View.VISIBLE else View.GONE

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
                quoteVideoRow.setOnClickListener { onOpenVideo(qVid) }
            } else {
                lastQuoteVideoCoverUrl = ""
                quoteVideoRow.visibility = View.GONE
            }

            quoteThumbsRow.removeAllViews()
            if (origin.imageItems.isNotEmpty()) {
                quoteThumbsRow.visibility = View.VISIBLE
                val qUrls = origin.imageItems.map { it.url }
                val limit = min(origin.imageItems.size, 3)
                for (i in 0 until limit) {
                    val thumb = ImageView(context).apply {
                        scaleType = ImageView.ScaleType.CENTER_CROP
                        setBackgroundColor(BvTheme.color(ColorRole.Skeleton))
                        clipRounded(this, BvTheme.Radius.CONTROL)
                        BvComponents.applyPressFeedback(this)
                        setOnClickListener { presentImageViewer(qUrls, i) }
                    }
                    quoteThumbsRow.addView(
                        thumb,
                        LinearLayout.LayoutParams(BvTheme.dp(68), BvTheme.dp(68)).apply {
                            if (i < limit - 1) marginEnd = BvTheme.dp(6)
                        },
                    )
                    BvImageLoader.loadCover(thumb, origin.imageItems[i].url, BvTheme.dp(68), BvTheme.dp(68), 0f)
                }
            } else {
                quoteThumbsRow.visibility = View.GONE
            }
            quoteBox.setOnClickListener { pushQuoteDetail(origin) }
        } else {
            lastQuoteVideoCoverUrl = ""
            quoteBox.visibility = View.GONE
        }

        evaluateBodyFold()
    }

    private fun evaluateBodyFold() {
        val foldLp = foldableFrame.layoutParams
        if (bodyExpanded) {
            foldLp.height = LayoutParams.WRAP_CONTENT
            foldableFrame.layoutParams = foldLp
            foldFadeOverlay.visibility = View.GONE
            expandRow.visibility = View.GONE
            return
        }
        foldLp.height = LayoutParams.WRAP_CONTENT
        foldableFrame.layoutParams = foldLp
        foldFadeOverlay.visibility = View.GONE
        expandRow.visibility = View.GONE

        foldableFrame.post {
            if (bodyExpanded) return@post
            val natH = blocksContainer.measuredHeight
            val threshold = BvTheme.dp(260)
            if (natH > threshold) {
                foldableFrame.layoutParams = foldableFrame.layoutParams.apply { height = threshold }
                foldFadeOverlay.visibility = View.VISIBLE
                expandRow.visibility = View.VISIBLE
                updateFoldFadeDrawable()
            }
        }
    }

    private fun renderCompactImageGrid(
        container: LinearLayout,
        images: List<DynamicImage>,
        startGalleryIndex: Int,
    ) {
        if (images.isEmpty()) return
        val gap = BvTheme.dp(6)
        if (images.size == 1) {
            val im = images[0]
            val ratio = if (im.width > 0 && im.height > 0) {
                (im.width.toFloat() / im.height.toFloat()).coerceIn(0.55f, 2.0f)
            } else {
                1.5f
            }
            val tile = createCompactImageTile(
                im = im,
                aspectRatio = ratio,
                maxHeightDp = 260,
                minHeightDp = 100,
                decodeSizeDp = 520,
                viewerIdx = startGalleryIndex,
            )
            container.addView(
                tile,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT),
            )
            return
        }

        val cols = if (images.size == 2 || images.size == 4) 2 else 3
        val maxHeightDp = if (cols == 2) 160 else 128
        val decodeSizeDp = if (cols == 2) 320 else 240
        var index = 0
        while (index < images.size) {
            val row = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL }
            for (c in 0 until cols) {
                if (index < images.size) {
                    val viewerIdx = startGalleryIndex + index
                    val tile = createCompactImageTile(
                        im = images[index],
                        aspectRatio = 1.0f,
                        maxHeightDp = maxHeightDp,
                        minHeightDp = 72,
                        decodeSizeDp = decodeSizeDp,
                        viewerIdx = viewerIdx,
                    )
                    row.addView(
                        tile,
                        LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f).apply {
                            if (c < cols - 1) marginEnd = gap
                        },
                    )
                    index++
                } else {
                    row.addView(
                        View(context),
                        LinearLayout.LayoutParams(0, 1, 1f).apply {
                            if (c < cols - 1) marginEnd = gap
                        },
                    )
                }
            }
            container.addView(
                row,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                    if (index < images.size) bottomMargin = gap
                },
            )
        }
    }

    private fun createCompactImageTile(
        im: DynamicImage,
        aspectRatio: Float,
        maxHeightDp: Int,
        minHeightDp: Int,
        decodeSizeDp: Int,
        viewerIdx: Int,
    ): FrameLayout {
        val maxHPx = BvTheme.dp(maxHeightDp)
        val minHPx = BvTheme.dp(minHeightDp)
        val tile = object : FrameLayout(context) {
            override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
                val w = MeasureSpec.getSize(widthMeasureSpec)
                val h = if (w > 0) (w / aspectRatio).toInt().coerceIn(minHPx, maxHPx) else BvTheme.dp(120)
                super.onMeasure(
                    MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY),
                    MeasureSpec.makeMeasureSpec(h, MeasureSpec.EXACTLY),
                )
            }
        }
        clipRounded(tile, BvTheme.Radius.COVER)
        val iv = ImageView(context).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            setBackgroundColor(BvTheme.color(ColorRole.Skeleton))
        }
        tile.addView(iv, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        val decodePx = BvTheme.dp(decodeSizeDp)
        BvImageLoader.loadCover(iv, im.url, decodePx, decodePx, 0f)

        if (im.width > 0 && im.height > im.width * 2) {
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
        tile.setOnClickListener { presentImageViewer(galleryUrls.toList(), viewerIdx) }
        return tile
    }

    private fun buildInlineBlockVideoCard(v: VideoCardItem): LinearLayout {
        val box = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(10), BvTheme.dp(10), BvTheme.dp(12), BvTheme.dp(10))
            background = GradientDrawable().apply {
                cornerRadius = BvTheme.dpF(BvTheme.Radius.SURFACE)
                setColor(BvTheme.color(ColorRole.ReplyBox))
            }
            BvComponents.applyPressFeedback(this)
            setOnClickListener { onOpenVideo(v) }
        }
        val cov = ImageView(context).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            setBackgroundColor(BvTheme.color(ColorRole.Skeleton))
            clipRounded(this, BvTheme.Radius.CONTROL)
        }
        BvImageLoader.loadCover(cov, v.coverUrl, BvTheme.dp(124), BvTheme.dp(74), 0f)
        box.addView(cov, LinearLayout.LayoutParams(BvTheme.dp(124), BvTheme.dp(74)).apply { marginEnd = BvTheme.dp(12) })
        val col = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }
        val t = TextView(context).apply {
            text = v.title
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
            BvTheme.applyText(this, TextRole.CardTitle, ColorRole.TextPrimary)
        }
        val m = TextView(context).apply {
            text = buildList {
                if (v.authorName.isNotEmpty()) add(v.authorName)
                if (v.viewCount > 0) add("${BvComponents.formatCount(v.viewCount)} 播放")
            }.joinToString(" · ")
            maxLines = 1
            BvTheme.applyText(this, TextRole.Micro, ColorRole.TextSecondary)
        }
        col.addView(t)
        col.addView(m, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply { topMargin = BvTheme.dp(6) })
        box.addView(col, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        return box
    }

    private fun createRichTextView(
        rawText: String,
        emojis: List<CommentEmote>,
        colorRole: ColorRole,
        itemId: String,
    ): TextView {
        val tv = TextView(context).apply {
            BvTheme.applyText(this, TextRole.Body, colorRole)
            setLineSpacing(BvTheme.dpF(4f), 1.0f)
            movementMethod = LinkMovementMethod.getInstance()
            highlightColor = Color.TRANSPARENT
        }
        val spannable = buildLinkifiedSpannable(rawText)
        tv.text = spannable

        if (emojis.isNotEmpty()) {
            val emojiMap = HashMap<String, String>(emojis.size)
            for (e in emojis) {
                if (e.text.isNotEmpty() && e.url.isNotEmpty()) emojiMap[e.text] = e.url
            }
            val matches = Regex("\\[[^\\[\\]]+\\]").findAll(rawText).filter { emojiMap.containsKey(it.value) }.toList()
            if (matches.isNotEmpty()) {
                scope.launch {
                    val sizePx = BvTheme.dp(18)
                    val loaded = HashMap<String, Drawable>()
                    for (m in matches) {
                        val key = m.value
                        if (loaded.containsKey(key)) continue
                        val url = emojiMap[key] ?: continue
                        val d = fetchDrawableAwait(url, sizePx, sizePx) ?: continue
                        d.setBounds(0, 0, sizePx, sizePx)
                        loaded[key] = d
                    }
                    if (loaded.isEmpty() || currentItem.id != itemId) return@launch
                    val updated = buildLinkifiedSpannable(rawText)
                    for (m in matches) {
                        val d = loaded[m.value] ?: continue
                        updated.setSpan(ImageSpan(d, ImageSpan.ALIGN_BOTTOM), m.range.first, m.range.last + 1, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                    }
                    tv.text = updated
                }
            }
        }
        return tv
    }

    private suspend fun fetchDrawableAwait(url: String, widthPx: Int, heightPx: Int): Drawable? =
        suspendCancellableCoroutine { cont ->
            val disp = BvImageLoader.fetchDrawable(context, url, widthPx, heightPx) { d ->
                if (cont.isActive) cont.resumeWith(Result.success(d))
            }
            cont.invokeOnCancellation { disp.dispose() }
        }

    private fun buildLinkifiedSpannable(text: String): SpannableStringBuilder {
        val sb = SpannableStringBuilder(text)
        val linkColor = BvTheme.color(ColorRole.ReplyLink)
        val urlRegex = Regex("https?://[A-Za-z0-9._~:/?#\\[\\]@!$&'()*+,;=%-]+")
        for (m in urlRegex.findAll(text)) {
            val url = m.value
            sb.setSpan(
                object : ClickableSpan() {
                    override fun onClick(widget: View) {
                        onOpenUrl?.invoke(url) ?: onSearchWord(url)
                    }

                    override fun updateDrawState(ds: TextPaint) {
                        ds.color = linkColor
                        ds.isUnderlineText = false
                    }
                },
                m.range.first,
                m.range.last + 1,
                Spanned.SPAN_EXCLUSIVE_EXCLUSIVE,
            )
        }
        return sb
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

    private fun mapAlign(align: String): Int = when (align.lowercase()) {
        "center" -> Gravity.CENTER_HORIZONTAL
        "right" -> Gravity.END
        else -> Gravity.START
    }

    private fun loadFreshDetail() {
        val isArticle = initialItem.kind == "article" || initialItem.articleId > 0L
        if (isArticle && initialItem.blocks.isEmpty()) {
            hydratingArticle = true
            hydratingRow.visibility = View.GONE
        }

        scope.launch {
            var working = currentItem
            if (initialItem.id.isNotBlank()) {
                val url = BiliCore.apiDynamicDetailUrl(initialItem.id)
                if (!url.isNullOrBlank()) {
                    val body = BvHttpClient.rawGet(url).getOrNull()
                    val fresh = BiliModels.parseDynamicDetail(body?.let { BiliCore.contentParseDynamicDetail(it) })
                    if (fresh != null) {
                        working = mergeDynamicItem(working, fresh)
                        bindItem(working)
                    }
                }
            }

            val cvid = working.articleId
            if (cvid > 0L && working.blocks.isEmpty()) {
                val artUrl = BiliCore.apiArticleDetailUrl(cvid)
                if (!artUrl.isNullOrBlank()) {
                    val artBody = BvHttpClient.rawGet(artUrl).getOrNull()
                    val artFresh = BiliModels.parseDynamicDetail(artBody?.let { BiliCore.parseArticleDetail(cvid, it) })
                    if (artFresh != null) {
                        working = mergeDynamicItem(working, artFresh)
                    }
                }
            }
            hydratingArticle = false
            bindItem(working)
        }
    }

    private fun mergeDynamicItem(base: DynamicItem, fresh: DynamicItem): DynamicItem {
        return base.copy(
            kind = fresh.kind.ifBlank { base.kind },
            title = fresh.title.ifBlank { base.title },
            articleId = if (fresh.articleId > 0L) fresh.articleId else base.articleId,
            commentOid = if (fresh.commentOid > 0L) fresh.commentOid else base.commentOid,
            commentType = if (fresh.commentOid > 0L && fresh.commentType > 0) fresh.commentType else base.commentType,
            author = fresh.author.ifBlank { base.author },
            authorMid = if (fresh.authorMid > 0L) fresh.authorMid else base.authorMid,
            avatar = fresh.avatar.ifBlank { base.avatar },
            time = fresh.time.ifBlank { base.time },
            text = fresh.text.ifBlank { base.text },
            emojis = if (fresh.emojis.isNotEmpty()) fresh.emojis else base.emojis,
            imageItems = if (fresh.imageItems.isNotEmpty()) fresh.imageItems else base.imageItems,
            imageTotal = if (fresh.imageTotal > 0) fresh.imageTotal else base.imageTotal,
            blocks = if (fresh.blocks.isNotEmpty()) fresh.blocks else base.blocks,
            video = fresh.video ?: base.video,
            origin = fresh.origin ?: base.origin,
            like = maxOf(base.like, fresh.like),
            comment = maxOf(base.comment, fresh.comment),
            forward = maxOf(base.forward, fresh.forward),
        )
    }

    private fun updateCommentJumpAndStats() {
        commentJumpText.text = if (commentsTotal > 0) BvComponents.formatCount(commentsTotal.toLong()) else "评论"
        statsLabel.text = "赞 ${BvComponents.formatCount(currentItem.like)} · 评论 ${BvComponents.formatCount(commentsTotal.toLong())} · 转发 ${BvComponents.formatCount(currentItem.forward)}"
    }

    private fun pushQuoteDetail(origin: DynamicItem) {
        val nested = DynamicDetailPanel(
            context = context,
            initialItem = origin,
            onBack = { popOverlay() },
            onOpenVideo = onOpenVideo,
            onOpenUserSpace = onOpenUserSpace,
            onSearchWord = onSearchWord,
            inlineMode = inlineMode,
            onOpenUrl = onOpenUrl,
            scrollToComments = false,
            imageViewerHostProvider = imageViewerHostProvider,
            isInlineImageViewer = isInlineImageViewer,
        )
        if (!inlineMode) {
            nested.applyInsets(topInsetPx)
        }
        nested.setDarkGlassOverride(darkGlassOverride)
        pushOverlay(nested)
    }

    private fun pushOverlay(view: View) {
        overlaySlot.visibility = View.VISIBLE
        overlaySlot.addView(view, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
    }

    private fun popOverlay(): Boolean {
        val count = overlaySlot.childCount
        if (count <= 0) return false
        val top = overlaySlot.getChildAt(count - 1)
        overlaySlot.removeView(top)
        (top as? PopInterceptable)?.onHostDestroyed()
        if (overlaySlot.childCount == 0) {
            overlaySlot.visibility = View.GONE
        }
        return true
    }

    private fun presentImageViewer(urls: List<String>, initialIndex: Int) {
        if (urls.isEmpty()) return
        val activityContent = ((context as? android.app.Activity)?.findViewById<ViewGroup>(android.R.id.content))
            ?: (rootView as? ViewGroup)
        val host = imageViewerHostProvider?.invoke() ?: activityContent ?: return
        val embedded = isInlineImageViewer?.invoke() == true
        var overlayRef: ImageViewerOverlay? = null
        val overlay = ImageViewerOverlay(context, urls, initialIndex, embeddedInPanel = embedded) {
            overlayRef?.let { v -> (v.parent as? ViewGroup)?.removeView(v) }
        }
        overlayRef = overlay
        host.addView(overlay, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
    }

    override fun onHostBackPressed(): Boolean {
        if (overlaySlot.childCount > 0) {
            val top = overlaySlot.getChildAt(overlaySlot.childCount - 1)
            if (top is PopInterceptable && top.onHostBackPressed()) return true
            return popOverlay()
        }
        return commentsPanel.onBackPressed()
    }

    override fun onHostThemeChanged() {
        applyTheme()
    }

    override fun onHostDestroyed() {
        while (overlaySlot.childCount > 0) {
            popOverlay()
        }
        scope.cancel()
    }

    override fun panelUniqueKey(): String = "dynamic:${currentItem.id}:${currentItem.articleId}"
    override fun onPanelDismissInputs() = commentsPanel.onPanelDismissInputs()
    override fun onPanelThemeChanged() = applyTheme()
    override fun onPanelTeardown() = onHostDestroyed()

    private fun updateFoldFadeDrawable() {
        val dark = darkGlassOverride && inlineMode
        val effectiveDark = BvTheme.isDark || dark
        val bg = when {
            dark -> Color.TRANSPARENT
            inlineMode && BvBackgroundManager.hasWallpaper() -> BvTheme.color(ColorRole.SurfaceTranslucent)
            inlineMode -> BvTheme.color(ColorRole.Surface)
            else -> BvTheme.color(ColorRole.Background)
        }
        foldFadeOverlay.background = GradientDrawable(
            GradientDrawable.Orientation.TOP_BOTTOM,
            intArrayOf(Color.TRANSPARENT, if (bg == Color.TRANSPARENT) BvTheme.color(ColorRole.PlayerMenuScrimOpaque, dark = effectiveDark) else bg),
        )
    }

    private var darkGlassOverride = false

    fun setDarkGlassOverride(enabled: Boolean) {
        if (darkGlassOverride == enabled) return
        darkGlassOverride = enabled
        applyTheme()
    }

    private fun applyTheme() {
        val dark = darkGlassOverride && inlineMode
        val effectiveDark = BvTheme.isDark || dark
        val hasWall = BvBackgroundManager.hasWallpaper()
        val useOpaqueBackdrop = !inlineMode && !darkGlassOverride
        if (useOpaqueBackdrop) {
            BvBackgroundManager.applyOpaquePageBackdrop(this)
        } else {
            val bg = when {
                dark -> Color.TRANSPARENT
                inlineMode && hasWall -> Color.TRANSPARENT
                inlineMode -> BvTheme.color(ColorRole.Surface)
                else -> BvTheme.color(ColorRole.Background)
            }
            setBackgroundColor(bg)
        }
        val innerBg = when {
            useOpaqueBackdrop -> Color.TRANSPARENT
            dark -> Color.TRANSPARENT
            inlineMode && hasWall -> Color.TRANSPARENT
            inlineMode -> BvTheme.color(ColorRole.Surface)
            else -> BvTheme.color(ColorRole.Background)
        }
        mainColumn.setBackgroundColor(innerBg)
        bodyWrap.setBackgroundColor(innerBg)
        blocksContainer.setBackgroundColor(Color.TRANSPARENT)
        val themeChanged = lastThemeDark != null && lastThemeDark != effectiveDark
        if (themeChanged) {
            rebuildBodyContent()
        }

        BvComponents.tintIcon(backBtn, ColorRole.TextSecondary, darkOverride = dark)
        BvTheme.applyText(headerTitle, TextRole.SectionTitle, ColorRole.TextPrimary, darkOverride = dark)
        commentJumpBtn.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(16f)
            setColor(BvTheme.color(ColorRole.ControlFill, dark = effectiveDark))
        }
        commentJumpIcon.setColorFilter(BvTheme.color(ColorRole.TextSecondary, dark = effectiveDark))
        BvTheme.applyText(commentJumpText, TextRole.Meta, ColorRole.TextSecondary, monospacedDigits = true, darkOverride = dark)
        headerDivider.setBackgroundColor(BvTheme.color(ColorRole.Separator, dark = effectiveDark))

        avatarInitial.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(BvTheme.color(ColorRole.ControlFill, dark = effectiveDark))
        }
        BvTheme.applyText(avatarInitial, TextRole.SectionTitle, ColorRole.TextSecondary, darkOverride = dark)
        avatarRing.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(Color.TRANSPARENT)
            setStroke(BvTheme.dpF(1.5f).toInt().coerceAtLeast(1), BvTheme.color(ColorRole.Separator, dark = effectiveDark))
        }
        BvTheme.applyText(authorName, TextRole.DetailAuthor, ColorRole.TextPrimary, darkOverride = dark)
        BvTheme.applyText(timeView, TextRole.Meta, ColorRole.TextSecondary, darkOverride = dark)
        BvTheme.applyText(articleTitle, TextRole.DetailTitle, ColorRole.TextPrimary, darkOverride = dark)

        BvTheme.applyText(expandLabel, TextRole.Meta, ColorRole.AccentText, darkOverride = dark)
        expandChevron.setColorFilter(BvTheme.color(ColorRole.AccentText, dark = effectiveDark))
        BvTheme.applyText(hydratingLabel, TextRole.Meta, ColorRole.TextSecondary, darkOverride = dark)
        updateFoldFadeDrawable()

        videoCard.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(BvTheme.Radius.SURFACE)
            setColor(BvTheme.color(ColorRole.ReplyBox, dark = effectiveDark))
        }
        videoCover.setBackgroundColor(BvTheme.color(ColorRole.Skeleton, dark = effectiveDark))
        videoDuration.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(BvTheme.Radius.MICRO)
            setColor(BvTheme.color(ColorRole.MediaScrim, dark = effectiveDark))
        }
        BvTheme.applyText(videoDuration, TextRole.Micro, ColorRole.OnMedia, monospacedDigits = true, darkOverride = dark)
        BvTheme.applyText(videoTitle, TextRole.CardTitle, ColorRole.TextPrimary, darkOverride = dark)
        BvTheme.applyText(videoMeta, TextRole.Micro, ColorRole.TextSecondary, darkOverride = dark)

        quoteBox.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(BvTheme.Radius.SURFACE)
            setColor(BvTheme.color(ColorRole.ReplyBox, dark = effectiveDark))
        }
        quoteRule.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(2f)
            setColor(BvTheme.color(ColorRole.Accent, dark = effectiveDark))
        }
        BvTheme.applyText(quoteAuthor, TextRole.CommentName, ColorRole.AccentText, darkOverride = dark)
        BvTheme.applyText(quoteTitle, TextRole.CardTitle, ColorRole.TextPrimary, darkOverride = dark)
        BvTheme.applyText(quoteBody, TextRole.Body, ColorRole.TextSecondary, darkOverride = dark)
        quoteVideoRow.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(BvTheme.Radius.CONTROL)
            setColor(BvTheme.color(ColorRole.ControlFill, dark = effectiveDark))
        }
        BvTheme.applyText(quoteVideoTitle, TextRole.Meta, ColorRole.TextPrimary, darkOverride = dark)
        BvTheme.applyText(quoteVideoMeta, TextRole.Micro, ColorRole.TextSecondary, darkOverride = dark)

        statsDivider.setBackgroundColor(BvTheme.color(ColorRole.Separator, dark = effectiveDark))
        BvTheme.applyText(statsLabel, TextRole.Meta, ColorRole.TextTertiary, monospacedDigits = true, darkOverride = dark)
        bodyBottomDivider.setBackgroundColor(BvTheme.color(ColorRole.ControlFill, dark = effectiveDark))

        commentsPanel.setInsideSurfaceCard(inlineMode || (useOpaqueBackdrop && hasWall))
        commentsPanel.setDarkGlassOverride(dark)
        commentsPanel.applyTheme()
        for (i in 0 until overlaySlot.childCount) {
            val child = overlaySlot.getChildAt(i)
            (child as? com.dsh.bilinative.ui.comment.CommentDetailPanel)?.setDarkGlassOverride(dark)
            (child as? PopInterceptable)?.onHostThemeChanged()
        }
        lastThemeDark = effectiveDark
    }

    /**
     * Continuous scroll parent bridging `bodyWrap` and `commentsPanel` (`NestedScrollingParent2`)
     * while leaving `CommentsPanel`'s internal `RecyclerView` + bottom composer bar intact.
     */
    private inner class ContinuousDetailContainer(context: Context) : FrameLayout(context), NestedScrollingParent2 {
        private val parentHelper = NestedScrollingParentHelper(this)
        private val scroller = OverScroller(context)
        private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
        private var scrollOffset = 0
        private var tracking = false
        private var downY = 0f
        private var lastY = 0f
        private var velocityTracker: VelocityTracker? = null

        private val flingRunnable = object : Runnable {
            override fun run() {
                if (scroller.computeScrollOffset()) {
                    setScrollOffset(scroller.currY)
                    postOnAnimation(this)
                }
            }
        }

        fun scrollToCommentsSmooth() {
            scroller.abortAnimation()
            removeCallbacks(flingRunnable)
            val target = bodyWrap.measuredHeight.coerceAtLeast(0)
            scroller.startScroll(0, scrollOffset, 0, target - scrollOffset, 280)
            postOnAnimation(flingRunnable)
        }

        private fun setScrollOffset(target: Int) {
            val maxScroll = bodyWrap.measuredHeight.coerceAtLeast(0)
            val clamped = target.coerceIn(0, maxScroll)
            val delta = clamped - scrollOffset
            if (delta != 0) {
                scrollOffset = clamped
                bodyWrap.offsetTopAndBottom(-delta)
                commentsPanel.offsetTopAndBottom(-delta)
            }
        }

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val w = MeasureSpec.getSize(widthMeasureSpec)
            val h = MeasureSpec.getSize(heightMeasureSpec)
            val wSpec = MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY)
            bodyWrap.measure(wSpec, MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED))
            commentsPanel.measure(wSpec, MeasureSpec.makeMeasureSpec(h, MeasureSpec.EXACTLY))
            setMeasuredDimension(w, h)
        }

        override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
            val w = right - left
            val h = bottom - top
            val bodyH = bodyWrap.measuredHeight
            scrollOffset = scrollOffset.coerceIn(0, bodyH)
            bodyWrap.layout(0, -scrollOffset, w, bodyH - scrollOffset)
            commentsPanel.layout(0, bodyH - scrollOffset, w, bodyH - scrollOffset + h)
        }

        override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
            val bodyBottom = bodyWrap.bottom
            val overBody = ev.y < bodyBottom + BvTheme.dp(44)
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    scroller.abortAnimation()
                    removeCallbacks(flingRunnable)
                    downY = ev.y
                    lastY = ev.y
                    tracking = false
                    velocityTracker?.recycle()
                    velocityTracker = VelocityTracker.obtain().also { it.addMovement(ev) }
                }
                MotionEvent.ACTION_MOVE -> {
                    velocityTracker?.addMovement(ev)
                    val dy = ev.y - downY
                    if (overBody && abs(dy) > touchSlop) {
                        tracking = true
                        return true
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    velocityTracker?.recycle()
                    velocityTracker = null
                    tracking = false
                }
            }
            return false
        }

        @SuppressLint("ClickableViewAccessibility")
        override fun onTouchEvent(event: MotionEvent): Boolean {
            velocityTracker?.addMovement(event)
            when (event.actionMasked) {
                MotionEvent.ACTION_MOVE -> {
                    val dy = (lastY - event.y).toInt()
                    setScrollOffset(scrollOffset + dy)
                    lastY = event.y
                    return true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    val tracker = velocityTracker
                    tracker?.computeCurrentVelocity(1000)
                    val vy = tracker?.yVelocity ?: 0f
                    tracker?.recycle()
                    velocityTracker = null
                    tracking = false
                    if (event.actionMasked == MotionEvent.ACTION_UP && abs(vy) > 250f) {
                        scroller.fling(0, scrollOffset, 0, (-vy).toInt(), 0, 0, 0, bodyWrap.measuredHeight)
                        postOnAnimation(flingRunnable)
                    }
                    return true
                }
            }
            return true
        }

        override fun onStartNestedScroll(child: View, target: View, axes: Int, type: Int): Boolean =
            (axes and ViewCompat.SCROLL_AXIS_VERTICAL) != 0

        override fun onNestedScrollAccepted(child: View, target: View, axes: Int, type: Int) {
            parentHelper.onNestedScrollAccepted(child, target, axes, type)
        }

        override fun onStopNestedScroll(target: View, type: Int) {
            parentHelper.onStopNestedScroll(target, type)
        }

        override fun onNestedPreScroll(target: View, dx: Int, dy: Int, consumed: IntArray, type: Int) {
            val maxScroll = bodyWrap.measuredHeight.coerceAtLeast(0)
            if (dy > 0 && scrollOffset < maxScroll) {
                val take = min(dy, maxScroll - scrollOffset)
                if (take > 0) {
                    setScrollOffset(scrollOffset + take)
                    consumed[1] += take
                }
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
            if (dyUnconsumed < 0 && scrollOffset > 0) {
                val take = min(-dyUnconsumed, scrollOffset)
                if (take > 0) {
                    setScrollOffset(scrollOffset - take)
                }
            }
        }
    }
}
