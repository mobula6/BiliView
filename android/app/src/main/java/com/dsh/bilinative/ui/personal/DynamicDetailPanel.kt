package com.dsh.bilinative.ui.personal

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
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
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.OverScroller
import com.dsh.bilinative.ui.common.BvLoadingSpinnerView
import android.widget.TextView
import androidx.core.view.NestedScrollingParent2
import androidx.core.view.NestedScrollingParentHelper
import androidx.core.view.OneShotPreDrawListener
import androidx.core.view.ViewCompat
import com.dsh.bilinative.R
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.BvLogManager
import com.dsh.bilinative.core.CommentEmote
import com.dsh.bilinative.core.DynamicBlock
import com.dsh.bilinative.core.DynamicImage
import com.dsh.bilinative.core.DynamicItem
import com.dsh.bilinative.core.VideoCardItem
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvGlassBackdropCoordinator
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.comment.CommentDetailPanel
import com.dsh.bilinative.ui.comment.CommentsPanel
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.ImageViewerOverlay
import com.dsh.bilinative.ui.common.InlineExpandHandleBar
import com.dsh.bilinative.ui.common.PanelContentView
import com.dsh.bilinative.ui.common.PopInterceptable
import kotlinx.coroutines.CompletableDeferred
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
    private val onToggleInlineFullscreen: ((DynamicDetailPanel, Boolean) -> Unit)? = null,
) : FrameLayout(context), PopInterceptable, PanelContentView {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private val mainColumn = LinearLayout(context)
    private val inlineHandleBar = InlineExpandHandleBar(context)
    private val contentOverlayHost = FrameLayout(context)
    private val headerBar = FrameLayout(context)
    private val backBtn = BvComponents.createIconView(context, R.drawable.ic_chevron_left_20, 20, ColorRole.TextSecondary)
    private val headerTitle = TextView(context)
    private val topActionsRow = LinearLayout(context)
    private val likePillBtn = LinearLayout(context)
    private val likePillIcon = ImageView(context)
    private val likePillText = TextView(context)
    private val commentJumpBtn = LinearLayout(context)
    private val commentJumpIcon = ImageView(context)
    private val commentJumpText = TextView(context)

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

    // Foldable content wrapper (> 320dp threshold -> folded to 260dp line-snapped with alpha fade + 展开全文)
    private val foldableFrame = FoldableContentFrame(context)
    private val blocksContainer = LinearLayout(context)
    private val expandRow = LinearLayout(context)
    private val expandLabel = TextView(context)
    private val expandChevron = ImageView(context)
    private var foldExpandAnim: ValueAnimator? = null
    private val panelSpring = PathInterpolator(0.22f, 1f, 0.36f, 1f)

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

    private val locationLabel = TextView(context)

    private val overlaySlot = FrameLayout(context)

    private val commentsPanel: CommentsPanel

    private var currentItem: DynamicItem = initialItem
    private var topInsetPx = 0
    private var bottomInsetPx = 0
    private var inlineExpandedFullscreen = false
    private var bodyExpanded = false
    private var hydratingArticle = false
    private var commentsTotal = initialItem.comment.toInt().coerceAtLeast(0)
    private var configuredOid = 0L
    private var configuredType = 0
    private var lastAvatarUrl = ""
    private var lastVideoCoverUrl = ""
    private var lastQuoteVideoCoverUrl = ""
    private var lastThemeDark: Boolean? = null
    private var lastBodySignature: Int = 0
    private var hasBuiltBodyOnce = false
    private var didAutoScrollToComments = false
    private var overlayAnimating = false
    private val enterTransitionDone = CompletableDeferred<Unit>()
    private val galleryUrls = ArrayList<String>()

    init {
        isClickable = true
        mainColumn.orientation = LinearLayout.VERTICAL

        inlineHandleBar.apply {
            visibility = if (inlineMode && onToggleInlineFullscreen != null) VISIBLE else GONE
            onRequestExpand = {
                this@DynamicDetailPanel.translationY = 0f
                onToggleInlineFullscreen?.invoke(this@DynamicDetailPanel, true)
            }
            onRequestCollapse = {
                this@DynamicDetailPanel.translationY = 0f
                onToggleInlineFullscreen?.invoke(this@DynamicDetailPanel, false)
            }
            onRequestDismiss = {
                this@DynamicDetailPanel.translationY = 0f
                onBack()
            }
            onDragDelta = { dy, expanded ->
                this@DynamicDetailPanel.translationY = if (!expanded) {
                    if (dy >= 0f) {
                        dy.coerceAtMost(BvTheme.dpF(140f))
                    } else {
                        val up = (-dy).coerceAtLeast(0f)
                        -(up / (1f + up / BvTheme.dpF(48f))).coerceAtMost(BvTheme.dpF(24f))
                    }
                } else {
                    dy.coerceAtLeast(0f).coerceAtMost(BvTheme.dpF(140f))
                }
            }
            onDragCancel = {
                this@DynamicDetailPanel.animate()
                    .translationY(0f)
                    .setDuration(140L)
                    .setInterpolator(android.view.animation.DecelerateInterpolator())
                    .start()
            }
        }
        mainColumn.addView(inlineHandleBar, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(22)))

        // Clean 48dp centered header bar + back + comment jump capsule above scrollable content
        headerBar.isClickable = true
        headerBar.setBackgroundColor(Color.TRANSPARENT)
        headerBar.setPadding(BvTheme.dp(8), 0, BvTheme.dp(12), 0)
        backBtn.setPadding(BvTheme.dp(12), BvTheme.dp(12), BvTheme.dp(12), BvTheme.dp(12))
        backBtn.setOnClickListener {
            if (inlineExpandedFullscreen) {
                onToggleInlineFullscreen?.invoke(this, false)
            } else if (!onHostBackPressed()) {
                onBack()
            }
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

        topActionsRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        likePillBtn.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            minimumHeight = BvTheme.dp(32)
            setPadding(BvTheme.dp(11), 0, BvTheme.dp(11), 0)
        }
        likePillIcon.setImageResource(R.drawable.ic_thumb_up_16)
        likePillBtn.addView(
            likePillIcon,
            LinearLayout.LayoutParams(BvTheme.dp(15), BvTheme.dp(15)).apply {
                marginEnd = BvTheme.dp(5)
            },
        )
        likePillText.maxLines = 1
        likePillBtn.addView(likePillText)
        topActionsRow.addView(
            likePillBtn,
            LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(32)).apply {
                marginEnd = BvTheme.dp(8)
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
        topActionsRow.addView(commentJumpBtn, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(32)))
        headerBar.addView(topActionsRow, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.END or Gravity.CENTER_VERTICAL))
        mainColumn.addView(headerBar, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(48)))

        // Body column centered at maxW=680dp
        bodyColumn.orientation = LinearLayout.VERTICAL
        bodyColumn.setPadding(BvTheme.dp(18), BvTheme.dp(10), BvTheme.dp(18), BvTheme.dp(10))

        buildAuthorAndTitleSection()
        buildFoldableBlocksSection()
        buildMediaVideoQuoteStats()

        bodyWrap.addView(
            bodyColumn,
            LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER_HORIZONTAL),
        )
        scrollHost.addView(bodyWrap, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        contentOverlayHost.clipChildren = true
        contentOverlayHost.clipToPadding = true
        contentOverlayHost.addView(scrollHost, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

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
            externalComposerContainer = contentOverlayHost,
            externalComposerBackdropSource = scrollHost,
        ).apply {
            setInsideSurfaceCard(inlineMode)
            setScrollableHeaderMode(true)
            setDeferBindGate(enterTransitionDone)
        }
        scrollHost.addView(commentsPanel, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        mainColumn.addView(contentOverlayHost, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        addView(mainColumn, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        overlaySlot.visibility = GONE
        addView(overlaySlot, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        // Safety completion for inline/non-animated hosts so deferred binds never wait indefinitely
        postDelayed({ enterTransitionDone.complete(Unit) }, 420L)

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
            setOnClickListener { toggleFoldableBodyAnimated() }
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

        locationLabel.apply {
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            visibility = GONE
        }
        bodyColumn.addView(
            locationLabel,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = BvTheme.dp(10)
                bottomMargin = BvTheme.dp(4)
            },
        )
    }

    private fun headerOverlayHeightPx(): Int {
        val extraTop = if (inlineMode && !inlineExpandedFullscreen) 0 else topInsetPx
        return extraTop + BvTheme.dp(48)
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

    fun setInlineExpandedState(expanded: Boolean) {
        if (inlineExpandedFullscreen == expanded) return
        inlineExpandedFullscreen = expanded
        translationY = 0f
        inlineHandleBar.setExpandedState(expanded)
        applyInsets(topInsetPx)
        applyTheme()
    }

    fun applyInsets(topPx: Int, bottomPx: Int = bottomInsetPx) {
        topInsetPx = topPx
        bottomInsetPx = bottomPx
        val extraTop = if (inlineMode && !inlineExpandedFullscreen) 0 else topInsetPx
        val extraBottom = if (inlineMode && !inlineExpandedFullscreen) 0 else bottomInsetPx
        mainColumn.setPadding(0, 0, 0, extraBottom)
        headerBar.setPadding(BvTheme.dp(8), extraTop, BvTheme.dp(12), 0)
        (headerBar.layoutParams as? LinearLayout.LayoutParams)?.let { lp ->
            val targetH = extraTop + BvTheme.dp(48)
            if (lp.height != targetH) {
                lp.height = targetH
                headerBar.layoutParams = lp
            }
        }
        bodyColumn.setPadding(
            BvTheme.dp(18),
            BvTheme.dp(10),
            BvTheme.dp(18),
            BvTheme.dp(10),
        )
    }

    private fun bodyContentSignature(item: DynamicItem): Int {
        var h = item.text.hashCode()
        h = 31 * h + item.blocks.hashCode()
        h = 31 * h + item.imageItems.hashCode()
        h = 31 * h + (item.video?.bvid?.hashCode() ?: 0)
        h = 31 * h + (item.origin?.id?.hashCode() ?: 0)
        h = 31 * h + item.emojis.size
        return h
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

        val nextBodySig = bodyContentSignature(item)
        if (!hasBuiltBodyOnce || nextBodySig != lastBodySignature) {
            hasBuiltBodyOnce = true
            lastBodySignature = nextBodySig
            rebuildBodyContent()
        }
        val rawLoc = item.location.trim()
        if (rawLoc.isNotEmpty()) {
            locationLabel.text = when {
                rawLoc.startsWith("IP属地") -> rawLoc
                rawLoc.startsWith("发布于") -> "IP属地：${rawLoc.removePrefix("发布于").trim()}"
                else -> "IP属地：$rawLoc"
            }
            locationLabel.visibility = View.VISIBLE
        } else {
            locationLabel.text = ""
            locationLabel.visibility = View.GONE
        }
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
            }.joinToString(" · ").ifEmpty { "点击播放视频" }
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

    private fun syncExpandRowAppearance(expanded: Boolean, animated: Boolean) {
        expandLabel.text = if (expanded) "收起" else "展开全文"
        val targetRot = if (expanded) 180f else 0f
        expandChevron.animate().cancel()
        if (animated && !BvTheme.reduceMotion) {
            expandChevron.animate()
                .rotation(targetRot)
                .setDuration(200L)
                .setInterpolator(panelSpring)
                .start()
        } else {
            expandChevron.rotation = targetRot
        }
    }

    private fun evaluateBodyFold() {
        foldExpandAnim?.cancel()
        foldExpandAnim = null
        foldableFrame.animatedHeightPx = -1
        foldableFrame.fadeStrength = if (bodyExpanded) 0f else 1f
        syncExpandRowAppearance(bodyExpanded, animated = false)
        foldableFrame.requestLayout()
    }

    private fun toggleFoldableBodyAnimated() {
        if (!foldableFrame.isFoldable && foldableFrame.width > 0) {
            foldableFrame.measure(
                MeasureSpec.makeMeasureSpec(foldableFrame.width, MeasureSpec.EXACTLY),
                MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED),
            )
        }
        val nextExpanded = !bodyExpanded
        bodyExpanded = nextExpanded
        foldExpandAnim?.cancel()
        foldExpandAnim = null

        val natH = foldableFrame.naturalHeightPx
        val snapH = foldableFrame.collapsedSnapHeightPx
        val startH = foldableFrame.height.takeIf { it > 0 } ?: if (nextExpanded) snapH else natH
        val endH = if (nextExpanded) natH else snapH
        val startFade = foldableFrame.fadeStrength
        val endFade = if (nextExpanded) 0f else 1f

        syncExpandRowAppearance(expanded = nextExpanded, animated = true)
        if (BvTheme.reduceMotion || startH <= 0 || endH <= 0 || startH == endH) {
            foldableFrame.animatedHeightPx = -1
            foldableFrame.fadeStrength = endFade
            foldableFrame.requestLayout()
            foldableFrame.invalidate()
            return
        }

        val animator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 240L
            interpolator = panelSpring
            addUpdateListener { anim ->
                val t = anim.animatedValue as Float
                foldableFrame.animatedHeightPx = (startH + (endH - startH) * t).toInt()
                foldableFrame.fadeStrength = startFade + (endFade - startFade) * t
                foldableFrame.requestLayout()
                foldableFrame.invalidate()
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    if (foldExpandAnim !== this@apply) return
                    foldableFrame.animatedHeightPx = -1
                    foldableFrame.fadeStrength = if (bodyExpanded) 0f else 1f
                    foldableFrame.requestLayout()
                    foldableFrame.invalidate()
                    foldExpandAnim = null
                }

                override fun onAnimationCancel(animation: Animator) {
                    if (foldExpandAnim === this@apply) {
                        foldExpandAnim = null
                    }
                }
            })
        }
        foldExpandAnim = animator
        animator.start()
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
            BvHttpClient.ensureSessionReady()
            var working = currentItem
            var changed = false
            if (initialItem.id.isNotBlank()) {
                val url = BiliCore.apiDynamicDetailUrl(initialItem.id)
                if (!url.isNullOrBlank()) {
                    val body = BvHttpClient.rawGet(url).getOrNull()
                    val fresh = BiliModels.parseDynamicDetail(body?.let { BiliCore.contentParseDynamicDetail(it) })
                    if (fresh != null) {
                        working = mergeDynamicItem(working, fresh)
                        changed = true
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
                        changed = true
                    }
                }
            }
            BvLogManager.i(
                "DynamicDetail hydrated id=${working.id} hasVideo=${working.video != null} loc=${working.location.ifBlank { "(empty)" }}",
            )
            hydratingArticle = false
            if (!changed) return@launch
            if (!enterTransitionDone.isCompleted) {
                enterTransitionDone.await()
            }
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
            location = fresh.location.ifBlank { base.location },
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
        likePillText.text = if (currentItem.like > 0L) BvComponents.formatCount(currentItem.like) else "赞"
        commentJumpText.text = if (commentsTotal > 0) BvComponents.formatCount(commentsTotal.toLong()) else "评论"
        commentsPanel.setDynamicCommentCount(maxOf(commentsTotal.toLong(), currentItem.comment))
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
        if (overlayAnimating) return
        if (view is com.dsh.bilinative.ui.comment.CommentDetailPanel) {
            val inlineCompact = inlineMode && !inlineExpandedFullscreen
            val effTop = if (inlineCompact) 0 else topInsetPx
            val effBottom = if (inlineCompact) 0 else bottomInsetPx
            view.applyInsets(effTop, effBottom)
            val wallBackdrop = !inlineCompact && !darkGlassOverride && BvBackgroundManager.hasWallpaper()
            view.setUseWallpaperBackdrop(wallBackdrop)
        }
        overlaySlot.visibility = View.VISIBLE
        overlaySlot.addView(view, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        val w = width.toFloat()
        if (BvTheme.reduceMotion || w <= 0f) {
            view.translationX = 0f
            (view as? PopInterceptable)?.onHostEnterTransitionFinished()
            return
        }
        overlayAnimating = true
        view.translationX = w
        mainColumn.animate().cancel()
        OneShotPreDrawListener.add(view) {
            if (!view.isAttachedToWindow) {
                overlayAnimating = false
                return@add
            }
            view.animate()
                .translationX(0f)
                .setDuration(BvTheme.Motion.PANEL_MS)
                .setInterpolator(panelSpring)
                .withEndAction {
                    overlayAnimating = false
                    view.translationX = 0f
                    mainColumn.translationX = 0f
                    (view as? PopInterceptable)?.onHostEnterTransitionFinished()
                }
                .start()
            if (overlaySlot.childCount == 1) {
                mainColumn.animate()
                    .translationX(-w * BvTheme.Motion.PARALLAX_RATIO)
                    .setDuration(BvTheme.Motion.PANEL_MS)
                    .setInterpolator(panelSpring)
                    .start()
            }
        }
    }

    private fun popOverlayImmediate(): Boolean {
        val count = overlaySlot.childCount
        if (count <= 0) return false
        val top = overlaySlot.getChildAt(count - 1)
        top.animate().cancel()
        overlaySlot.removeView(top)
        (top as? PopInterceptable)?.onHostDestroyed()
        if (overlaySlot.childCount == 0) {
            overlaySlot.visibility = View.GONE
            mainColumn.animate().cancel()
            mainColumn.translationX = 0f
        }
        overlayAnimating = false
        return true
    }

    private fun popOverlay(): Boolean {
        val count = overlaySlot.childCount
        if (count <= 0 || overlayAnimating) return false
        val top = overlaySlot.getChildAt(count - 1)
        val w = width.toFloat()
        if (BvTheme.reduceMotion || w <= 0f) {
            return popOverlayImmediate()
        }
        overlayAnimating = true
        (top as? PopInterceptable)?.onHostWillPop()
        if (count == 1) {
            mainColumn.animate().cancel()
            mainColumn.translationX = -w * BvTheme.Motion.PARALLAX_RATIO
            mainColumn.animate()
                .translationX(0f)
                .setDuration(BvTheme.Motion.PANEL_MS)
                .setInterpolator(panelSpring)
                .start()
        }
        top.animate().cancel()
        top.animate()
            .translationX(w)
            .setDuration(BvTheme.Motion.PANEL_MS)
            .setInterpolator(panelSpring)
            .withEndAction {
                overlayAnimating = false
                overlaySlot.removeView(top)
                (top as? PopInterceptable)?.onHostDestroyed()
                if (overlaySlot.childCount == 0) {
                    overlaySlot.visibility = View.GONE
                    mainColumn.translationX = 0f
                }
            }
            .start()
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
        enterTransitionDone.complete(Unit)
        foldExpandAnim?.cancel()
        foldExpandAnim = null
        while (overlaySlot.childCount > 0) {
            popOverlayImmediate()
        }
        commentsPanel.onPanelTeardown()
        scope.cancel()
    }

    override fun onHostEnterTransitionFinished() {
        enterTransitionDone.complete(Unit)
    }

    override fun panelUniqueKey(): String = "dynamic:${currentItem.id}:${currentItem.articleId}"
    override fun onPanelDismissInputs() = commentsPanel.onPanelDismissInputs()
    override fun onPanelThemeChanged() = applyTheme()
    override fun onPanelTeardown() = onHostDestroyed()

    private inner class FoldableContentFrame(context: Context) : FrameLayout(context) {
        var animatedHeightPx: Int = -1
        var fadeStrength: Float = 0f
        var naturalHeightPx: Int = 0
            private set
        var collapsedSnapHeightPx: Int = 0
            private set
        var isFoldable: Boolean = false
            private set

        init {
            clipChildren = true
            isVerticalFadingEdgeEnabled = true
            setFadingEdgeLength(BvTheme.dp(28))
            setWillNotDraw(false)
        }

        override fun getSolidColor(): Int = 0
        override fun getTopFadingEdgeStrength(): Float = 0f
        override fun getBottomFadingEdgeStrength(): Float = fadeStrength

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val w = MeasureSpec.getSize(widthMeasureSpec)
            val childWSpec = if (w > 0) MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY) else widthMeasureSpec
            blocksContainer.measure(childWSpec, MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED))
            val natH = blocksContainer.measuredHeight
            naturalHeightPx = natH
            val foldTriggerH = BvTheme.dp(320)
            val maxCollapsedH = BvTheme.dp(260)
            isFoldable = natH > foldTriggerH
            if (isFoldable) {
                var snappedH = maxCollapsedH
                var yCursor = blocksContainer.paddingTop
                for (i in 0 until blocksContainer.childCount) {
                    val child = blocksContainer.getChildAt(i)
                    if (child.visibility != VISIBLE) continue
                    val clp = child.layoutParams as? LinearLayout.LayoutParams
                    val childTop = yCursor + (clp?.topMargin ?: 0)
                    val childBottom = childTop + child.measuredHeight
                    yCursor = childBottom + (clp?.bottomMargin ?: 0)
                    if (child is TextView && childTop < maxCollapsedH && childBottom > maxCollapsedH) {
                        val layout = child.layout
                        if (layout != null) {
                            val localY = (maxCollapsedH - childTop - child.compoundPaddingTop).coerceAtLeast(0)
                            val line = layout.getLineForVertical(localY)
                            val candidate = childTop + child.compoundPaddingTop + layout.getLineTop(line)
                            if (candidate >= BvTheme.dp(140)) {
                                snappedH = candidate.coerceAtMost(maxCollapsedH)
                            }
                        }
                        break
                    }
                }
                collapsedSnapHeightPx = snappedH.coerceAtMost(natH)
                if (animatedHeightPx < 0) {
                    fadeStrength = if (bodyExpanded) 0f else 1f
                }
                if (expandRow.visibility != View.VISIBLE) {
                    expandRow.visibility = View.VISIBLE
                }
                val targetH = when {
                    animatedHeightPx >= 0 -> animatedHeightPx.coerceIn(collapsedSnapHeightPx, natH)
                    bodyExpanded -> natH
                    else -> collapsedSnapHeightPx
                }
                setMeasuredDimension(
                    if (w > 0) w else blocksContainer.measuredWidth,
                    targetH,
                )
            } else {
                collapsedSnapHeightPx = natH
                fadeStrength = 0f
                animatedHeightPx = -1
                if (expandRow.visibility != View.GONE) {
                    expandRow.visibility = View.GONE
                }
                setMeasuredDimension(
                    if (w > 0) w else blocksContainer.measuredWidth,
                    natH,
                )
            }
        }
    }

    private var darkGlassOverride = false

    fun setDarkGlassOverride(enabled: Boolean) {
        if (darkGlassOverride == enabled) return
        darkGlassOverride = enabled
        applyTheme()
    }

    private fun applyTheme() {
        val inlineCompact = inlineMode && !inlineExpandedFullscreen
        val dark = darkGlassOverride && inlineCompact
        val effectiveDark = BvTheme.isDark || dark
        val hasWall = BvBackgroundManager.hasWallpaper()
        val useOpaqueBackdrop = !inlineCompact && !dark
        if (useOpaqueBackdrop) {
            BvBackgroundManager.applyOpaquePageBackdrop(this)
        } else {
            val bg = when {
                dark -> Color.TRANSPARENT
                inlineCompact -> BvTheme.color(ColorRole.Surface)
                else -> BvTheme.color(ColorRole.Background)
            }
            setBackgroundColor(bg)
        }
        val innerBg = when {
            useOpaqueBackdrop -> Color.TRANSPARENT
            dark -> Color.TRANSPARENT
            inlineCompact -> BvTheme.color(ColorRole.Surface)
            else -> BvTheme.color(ColorRole.Background)
        }
        mainColumn.setBackgroundColor(innerBg)
        bodyWrap.setBackgroundColor(innerBg)
        blocksContainer.setBackgroundColor(Color.TRANSPARENT)
        inlineHandleBar.setDarkGlassOverride(dark)
        inlineHandleBar.applyTheme()
        val themeChanged = lastThemeDark != null && lastThemeDark != effectiveDark
        if (themeChanged) {
            rebuildBodyContent()
        }

        BvComponents.tintIcon(backBtn, ColorRole.TextSecondary, darkOverride = dark)
        BvTheme.applyText(headerTitle, TextRole.SectionTitle, ColorRole.TextPrimary, darkOverride = dark)
        likePillBtn.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(16f)
            setColor(BvTheme.color(ColorRole.ControlFill, dark = effectiveDark))
        }
        likePillIcon.setColorFilter(BvTheme.color(ColorRole.TextSecondary, dark = effectiveDark))
        BvTheme.applyText(likePillText, TextRole.Meta, ColorRole.TextSecondary, monospacedDigits = true, darkOverride = dark)
        commentJumpBtn.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(16f)
            setColor(BvTheme.color(ColorRole.ControlFill, dark = effectiveDark))
        }
        commentJumpIcon.setColorFilter(BvTheme.color(ColorRole.TextSecondary, dark = effectiveDark))
        BvTheme.applyText(commentJumpText, TextRole.Meta, ColorRole.TextSecondary, monospacedDigits = true, darkOverride = dark)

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

        BvTheme.applyText(locationLabel, TextRole.CommentTime, ColorRole.CommentTimeText, darkOverride = dark)

        val wallBackdrop = useOpaqueBackdrop && hasWall
        headerBar.setBackgroundColor(
            when {
                wallBackdrop || dark -> Color.TRANSPARENT
                inlineCompact -> BvTheme.color(ColorRole.Surface)
                else -> BvTheme.color(ColorRole.Background)
            },
        )
        commentsPanel.setInsideSurfaceCard(inlineCompact || wallBackdrop)
        commentsPanel.setUseWallpaperBackdrop(wallBackdrop)
        commentsPanel.setDarkGlassOverride(dark)
        commentsPanel.applyTheme()
        for (i in 0 until overlaySlot.childCount) {
            val child = overlaySlot.getChildAt(i)
            (child as? com.dsh.bilinative.ui.comment.CommentDetailPanel)?.apply {
                setUseWallpaperBackdrop(wallBackdrop)
                setDarkGlassOverride(dark)
            }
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
                } else {
                    BvGlassBackdropCoordinator.notifyScrollIdle()
                }
            }
        }

        private fun maxBodyScroll(): Int = bodyWrap.measuredHeight.coerceAtLeast(0)

        fun scrollToCommentsSmooth() {
            scroller.abortAnimation()
            removeCallbacks(flingRunnable)
            commentsPanel.scrollToTop()
            val target = bodyWrap.measuredHeight.coerceAtLeast(0)
            scroller.startScroll(0, scrollOffset, 0, target - scrollOffset, 280)
            postOnAnimation(flingRunnable)
        }

        private fun setScrollOffset(target: Int) {
            val maxScroll = maxBodyScroll()
            val clamped = target.coerceIn(0, maxScroll)
            val delta = clamped - scrollOffset
            if (delta != 0) {
                scrollOffset = clamped
                bodyWrap.offsetTopAndBottom(-delta)
                commentsPanel.offsetTopAndBottom(-delta)
                BvGlassBackdropCoordinator.notifyContentScrolled(delta)
            }
        }

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val w = MeasureSpec.getSize(widthMeasureSpec)
            val h = MeasureSpec.getSize(heightMeasureSpec)
            val wSpec = MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY)
            val commentsH = h.coerceAtLeast(0)
            bodyWrap.measure(wSpec, MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED))
            commentsPanel.measure(wSpec, MeasureSpec.makeMeasureSpec(commentsH, MeasureSpec.EXACTLY))
            setMeasuredDimension(w, h)
        }

        override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
            val w = right - left
            val h = bottom - top
            val bodyH = bodyWrap.measuredHeight
            val commentsH = h.coerceAtLeast(0)
            scrollOffset = scrollOffset.coerceIn(0, maxBodyScroll())
            bodyWrap.layout(0, -scrollOffset, w, bodyH - scrollOffset)
            commentsPanel.layout(0, bodyH - scrollOffset, w, bodyH - scrollOffset + commentsH)
        }

        override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
            val bodyBottom = bodyWrap.bottom
            val overBody = bodyBottom > 0 && ev.y < bodyBottom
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
                        scroller.fling(0, scrollOffset, 0, (-vy).toInt(), 0, 0, 0, maxBodyScroll())
                        postOnAnimation(flingRunnable)
                    } else {
                        BvGlassBackdropCoordinator.notifyScrollIdle()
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
            BvGlassBackdropCoordinator.notifyScrollIdle()
        }

        override fun onNestedPreScroll(target: View, dx: Int, dy: Int, consumed: IntArray, type: Int) {
            val maxScroll = maxBodyScroll()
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

        fun isAtTop(): Boolean = scrollOffset <= 0 && commentsPanel.isScrolledToTop()
    }

    fun isScrolledToTop(): Boolean = overlaySlot.childCount == 0 && scrollHost.isAtTop()
}
