package com.dsh.bilinative.ui.comment

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.PorterDuff
import android.graphics.PorterDuffColorFilter
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.text.Selection
import android.text.Spannable
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.TextPaint
import android.text.TextUtils
import android.text.method.LinkMovementMethod
import android.text.style.ClickableSpan
import android.text.style.ImageSpan
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.annotation.DrawableRes
import androidx.core.content.ContextCompat
import com.dsh.bilinative.R
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.CommentAtTarget
import com.dsh.bilinative.core.CommentEmote
import com.dsh.bilinative.core.CommentItem
import com.dsh.bilinative.core.CommentJumpUrl
import com.dsh.bilinative.net.BvImageDisposable
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvAnchoredMenu
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.ExpandableLongItem
import com.dsh.bilinative.ui.common.BvMenuItem
import kotlinx.coroutines.CoroutineScope
import kotlin.math.hypot
import kotlin.math.roundToInt

/**
 * 1:1 iPad `BNCommentCell` + official Bilibili rich comment components:
 * - Avatar + bottom-right VIP badge + inline author name / LV0-LV6⚡ / fans medal / UP / 置顶
 * - Relative date directly beneath author row
 * - 6-line collapsible body with full-width 展开/收起, jump_urls (`BV`/`av`/`cv`/`au`/web with real title + icon),
 *   video timestamp seek (`01:23`), `#topics#`, search-keyword magnifying glass, and `42dp` `size>=2` emotes
 * - Up to 9 pictures with single-pic aspect clamp, 2x2/3-col grid, and GIF/长图 badges
 * - Left-aligned 4-icon action bar (`👍 count`, `👎`, `💬`, `⋮` copy/delete menu)
 * - Note pill, vote card, status pills (`UP主觉得很赞` / `UP主回复了` / `card_label`), and up to 3 reply previews
 */
class CommentItemView(
    context: Context,
    private val isReplyDetailRow: Boolean = false,
) : LinearLayout(context), ExpandableLongItem {

    private companion object {
        val TOPIC_REGEX = Regex("#([^#\\n]{1,32})#")
        val TIMESTAMP_REGEX = Regex("(?<![0-9A-Za-z])(\\d{1,2})[:：](\\d{2})(?:[:：](\\d{2}))?(?![0-9A-Za-z])")
    }

    private val avatarBox = FrameLayout(context)
    private val avatarView = ImageView(context)
    private val avatarRing = View(context)
    private val vipBadge = ImageView(context)
    private val rightCol = LinearLayout(context)
    private val authorRow = LinearLayout(context)
    private val nameView = TextView(context)
    private val levelBadge = ImageView(context)
    private val fansMedalBadge = TextView(context)
    private val upBadge = ImageView(context)
    private val topBadge = ImageView(context)
    private val timeView = TextView(context)
    private val bodyView = TextView(context)
    private val expandToggle = TextView(context)
    private val picsGrid = LinearLayout(context)
    private val notePill = LinearLayout(context)
    private val noteIcon = BvComponents.createIconView(context, R.drawable.ic_eplist_16, 14, ColorRole.ReplyLink)
    private val noteLabel = TextView(context)
    private val voteCard = LinearLayout(context)
    private val voteIcon = BvComponents.createIconView(context, R.drawable.ic_list_20, 14, ColorRole.Accent)
    private val voteTitleView = TextView(context)
    private val voteCountView = TextView(context)
    private val actionsRow = LinearLayout(context)
    private val likeBtn = LinearLayout(context)
    private val likeIcon = BvComponents.createIconView(context, R.drawable.ic_thumb_up_20, 20, ColorRole.CommentAux)
    private val likeCountView = TextView(context)
    private val hateIcon = BvComponents.createIconView(context, R.drawable.ic_thumb_down_20, 20, ColorRole.CommentAux)
    private val replyIcon = BvComponents.createIconView(context, R.drawable.ic_comment_20, 20, ColorRole.CommentAux)
    private val moreIcon = BvComponents.createIconView(context, R.drawable.ic_dots_vertical_18, 18, ColorRole.CommentAux)
    private val tagsRow = LinearLayout(context)
    private val upLikedPill = TextView(context)
    private val upRepliedPill = TextView(context)
    private val cardLabelPill = TextView(context)
    private val previewBox = LinearLayout(context)
    private val previewRows = List(3) {
        TextView(context).apply {
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
            highlightColor = Color.TRANSPARENT
            visibility = GONE
        }
    }
    private val previewMoreRow = LinearLayout(context).apply {
        orientation = HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        visibility = GONE
    }
    private val previewMoreText = TextView(context)
    private val previewMoreChevron = BvComponents.createIconView(context, R.drawable.ic_chevron_right_16, 12, ColorRole.ReplyLink)
    private val divider = View(context)

    private val avatarRingBg = GradientDrawable().apply {
        shape = GradientDrawable.OVAL
        setColor(Color.TRANSPARENT)
    }
    private val fansMedalBg = GradientDrawable()
    private val notePillBg = GradientDrawable()
    private val voteCardBg = GradientDrawable()
    private val upLikedPillBg = GradientDrawable()
    private val upRepliedPillBg = GradientDrawable()
    private val cardLabelPillBg = GradientDrawable()
    private val previewBoxBg = GradientDrawable()

    private var boundItem: CommentItem? = null
    private var avatarDisposable: BvImageDisposable? = null
    private var boundAvatarUrl: String = ""
    private val picImages = ArrayList<ImageView>()
    private val picDisposables = ArrayList<BvImageDisposable?>()
    private var boundPicUrls: List<String> = emptyList()
    private val emojiDisposables = ArrayList<BvImageDisposable>()
    private var expanded = false
    var onExpandStateChanged: (() -> Unit)? = null

    override fun isLongItemExpanded(): Boolean = expanded
    override fun isExcludedFromFloatingCollapse(): Boolean = false
    override fun getInlineCollapseToggleView(): View? = if (expandToggle.visibility == VISIBLE) expandToggle else null
    override fun collapseFromFloatingPill() {
        if (!expanded) return
        expanded = false
        bodyView.maxLines = 6
        expandToggle.text = "展开"
        onExpandStateChanged?.invoke()
    }
    private var insideSurfaceCard = false
    private var darkGlassOverride = false
    private var isHighlighted = false
    private var lastDurationSec = 0L
    private var lastMetaScope: CoroutineScope? = null
    private var onOpenReplies: ((CommentItem, Long) -> Unit)? = null
    private var onClickSearchWord: ((String) -> Unit)? = null
    private var onClickJumpUrl: ((String) -> Unit)? = null
    private var onClickImages: ((List<String>, Int) -> Unit)? = null
    private var onAuthorTap: ((Long) -> Unit)? = null
    private var onLikeTap: ((CommentItem) -> Unit)? = null
    private var onHateTap: ((CommentItem) -> Unit)? = null
    private var onReplyTap: ((CommentItem) -> Unit)? = null
    private var onDeleteTap: ((CommentItem) -> Unit)? = null
    private var onTimestampTap: ((Long) -> Unit)? = null

    init {
        orientation = VERTICAL
        setPadding(0, BvTheme.dp(12), 0, 0)

        val mainRow = LinearLayout(context).apply {
            orientation = HORIZONTAL
            setPadding(BvTheme.dp(18), 0, BvTheme.dp(18), 0)
        }

        avatarView.scaleType = ImageView.ScaleType.CENTER_CROP
        avatarBox.addView(avatarView, FrameLayout.LayoutParams(BvTheme.dp(40), BvTheme.dp(40), Gravity.TOP or Gravity.START))
        avatarBox.addView(avatarRing, FrameLayout.LayoutParams(BvTheme.dp(40), BvTheme.dp(40), Gravity.TOP or Gravity.START))
        vipBadge.apply {
            scaleType = ImageView.ScaleType.FIT_CENTER
            visibility = GONE
        }
        avatarBox.addView(vipBadge, FrameLayout.LayoutParams(BvTheme.dp(14), BvTheme.dp(14), Gravity.BOTTOM or Gravity.END))
        mainRow.addView(avatarBox, LayoutParams(BvTheme.dp(42), BvTheme.dp(42)).apply {
            marginEnd = BvTheme.dp(10)
        })

        rightCol.orientation = VERTICAL
        authorRow.apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        nameView.apply {
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        authorRow.addView(nameView, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            marginEnd = BvTheme.dp(6)
        })
        levelBadge.scaleType = ImageView.ScaleType.FIT_CENTER
        authorRow.addView(levelBadge, LayoutParams(BvTheme.dp(22), BvTheme.dp(14)).apply {
            marginEnd = BvTheme.dp(4)
        })
        fansMedalBadge.apply {
            maxLines = 1
            maxWidth = BvTheme.dp(84)
            ellipsize = TextUtils.TruncateAt.END
            includeFontPadding = false
            setPadding(BvTheme.dp(5), BvTheme.dp(1), BvTheme.dp(5), BvTheme.dp(1))
            visibility = GONE
        }
        authorRow.addView(fansMedalBadge, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            marginEnd = BvTheme.dp(4)
        })
        upBadge.setImageResource(R.drawable.ic_badge_comment_up)
        upBadge.scaleType = ImageView.ScaleType.FIT_CENTER
        authorRow.addView(upBadge, LayoutParams(BvTheme.dp(22), BvTheme.dp(14)).apply {
            marginEnd = BvTheme.dp(4)
        })
        topBadge.setImageResource(R.drawable.ic_badge_comment_top)
        topBadge.scaleType = ImageView.ScaleType.FIT_CENTER
        authorRow.addView(topBadge, LayoutParams(BvTheme.dp(28), BvTheme.dp(14)))
        rightCol.addView(authorRow, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        // Timestamp directly below author row
        timeView.apply {
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        rightCol.addView(timeView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(1)
            bottomMargin = BvTheme.dp(5)
        })

        bodyView.apply {
            movementMethod = CommentBodyLinkMovementMethod {
                boundItem?.let { item -> onReplyTap?.invoke(item) }
            }
            highlightColor = BvTheme.color(ColorRole.AccentSoft)
        }
        rightCol.addView(bodyView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        expandToggle.apply {
            text = "展开"
            visibility = GONE
            setPadding(0, BvTheme.dp(4), BvTheme.dp(12), BvTheme.dp(4))
            setOnClickListener {
                expanded = !expanded
                bodyView.maxLines = if (expanded) Int.MAX_VALUE else 6
                text = if (expanded) "收起" else "展开"
                onExpandStateChanged?.invoke()
            }
        }
        rightCol.addView(expandToggle, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        picsGrid.apply {
            orientation = VERTICAL
            visibility = GONE
        }
        rightCol.addView(picsGrid, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(6)
        })

        notePill.apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            visibility = GONE
            setPadding(BvTheme.dp(10), BvTheme.dp(5), BvTheme.dp(10), BvTheme.dp(5))
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                val item = boundItem ?: return@setOnClickListener
                val targetUrl = item.noteUrl.ifBlank {
                    if (item.noteCvid > 0L) "https://www.bilibili.com/read/cv${item.noteCvid}" else ""
                }
                if (targetUrl.isNotBlank()) onClickJumpUrl?.invoke(targetUrl)
            }
            addView(noteIcon, LayoutParams(BvTheme.dp(14), BvTheme.dp(14)).apply { marginEnd = BvTheme.dp(5) })
            noteLabel.text = "查看笔记"
            addView(noteLabel, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        }
        rightCol.addView(notePill, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(6)
        })

        voteCard.apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            visibility = GONE
            setPadding(BvTheme.dp(10), BvTheme.dp(7), BvTheme.dp(10), BvTheme.dp(7))
            addView(voteIcon, LayoutParams(BvTheme.dp(14), BvTheme.dp(14)).apply { marginEnd = BvTheme.dp(6) })
            voteTitleView.apply {
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
            }
            addView(voteTitleView, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f).apply { marginEnd = BvTheme.dp(8) })
            voteCountView.maxLines = 1
            addView(voteCountView, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        }
        rightCol.addView(voteCard, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(6)
        })

        // Left-aligned 4-icon action bar
        actionsRow.apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }

        likeBtn.apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(0, BvTheme.dp(4), BvTheme.dp(4), BvTheme.dp(4))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { boundItem?.let { item -> onLikeTap?.invoke(item) } }
        }
        likeBtn.addView(likeIcon, LayoutParams(BvTheme.dp(20), BvTheme.dp(20)).apply {
            marginEnd = BvTheme.dp(4)
        })
        likeBtn.addView(likeCountView)
        actionsRow.addView(likeBtn, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            marginEnd = BvTheme.dp(16)
        })

        hateIcon.apply {
            setPadding(BvTheme.dp(2), BvTheme.dp(4), BvTheme.dp(2), BvTheme.dp(4))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { boundItem?.let { item -> onHateTap?.invoke(item) } }
        }
        actionsRow.addView(hateIcon, LayoutParams(BvTheme.dp(24), BvTheme.dp(28)).apply {
            marginEnd = BvTheme.dp(18)
        })

        replyIcon.apply {
            setPadding(BvTheme.dp(2), BvTheme.dp(4), BvTheme.dp(2), BvTheme.dp(4))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { boundItem?.let { item -> onReplyTap?.invoke(item) } }
        }
        actionsRow.addView(replyIcon, LayoutParams(BvTheme.dp(24), BvTheme.dp(28)).apply {
            marginEnd = BvTheme.dp(18)
        })

        moreIcon.apply {
            setPadding(BvTheme.dp(2), BvTheme.dp(4), BvTheme.dp(2), BvTheme.dp(4))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { boundItem?.let { showMorePopup(it) } }
        }
        actionsRow.addView(moreIcon, LayoutParams(BvTheme.dp(24), BvTheme.dp(28)))

        rightCol.addView(actionsRow, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(5)
        })
        updateActionsLayoutForOrientation()

        // Restrict author click hitbox strictly to avatar and nickname
        avatarView.setOnClickListener { boundItem?.let { item -> if (item.mid > 0L) onAuthorTap?.invoke(item.mid) } }
        nameView.setOnClickListener { boundItem?.let { item -> if (item.mid > 0L) onAuthorTap?.invoke(item.mid) } }

        tagsRow.apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            visibility = GONE
        }
        upLikedPill.apply {
            text = "UP主觉得很赞"
            visibility = GONE
            setPadding(BvTheme.dp(7), BvTheme.dp(2), BvTheme.dp(7), BvTheme.dp(2))
        }
        upRepliedPill.apply {
            text = "UP主回复了"
            visibility = GONE
            setPadding(BvTheme.dp(7), BvTheme.dp(2), BvTheme.dp(7), BvTheme.dp(2))
        }
        cardLabelPill.apply {
            visibility = GONE
            setPadding(BvTheme.dp(7), BvTheme.dp(2), BvTheme.dp(7), BvTheme.dp(2))
        }
        tagsRow.addView(upLikedPill, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply { marginEnd = BvTheme.dp(6) })
        tagsRow.addView(upRepliedPill, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply { marginEnd = BvTheme.dp(6) })
        tagsRow.addView(cardLabelPill, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        rightCol.addView(tagsRow, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(4)
        })

        previewBox.apply {
            orientation = VERTICAL
            visibility = GONE
            setPadding(BvTheme.dp(12), BvTheme.dp(10), BvTheme.dp(12), BvTheme.dp(8))
            for (tv in previewRows) {
                addView(tv, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
            }
            previewMoreRow.apply {
                minimumHeight = BvTheme.dp(22)
                setPadding(0, BvTheme.dp(2), 0, 0)
            }
            previewMoreRow.addView(previewMoreText)
            previewMoreRow.addView(previewMoreChevron, LayoutParams(BvTheme.dp(12), BvTheme.dp(12)).apply {
                marginStart = BvTheme.dp(2)
            })
            addView(previewMoreRow, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = BvTheme.dp(4)
            })
        }
        rightCol.addView(previewBox, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(8)
        })

        mainRow.addView(rightCol, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        addView(mainRow, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        val divHeight = BvTheme.dpF(0.6f).roundToInt().coerceAtLeast(1)
        addView(divider, LayoutParams(LayoutParams.MATCH_PARENT, divHeight).apply {
            marginStart = BvTheme.dp(70)
            marginEnd = 0
            topMargin = BvTheme.dp(12)
        })

        setOnClickListener {
            boundItem?.let { item -> onReplyTap?.invoke(item) }
        }
        applyTheme()
    }

    private fun showMorePopup(item: CommentItem) {
        val items = ArrayList<BvMenuItem>(2)
        items.add(
            BvMenuItem("复制评论") {
                val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                cm?.setPrimaryClip(ClipData.newPlainText("Bilibili Comment", item.message))
                BvComponents.showToast(this, "已复制评论")
            },
        )
        if (AccountSession.slotForMid(item.mid) >= 0) {
            items.add(
                BvMenuItem("删除评论", destructive = true) {
                    onDeleteTap?.invoke(item)
                },
            )
        }
        BvAnchoredMenu.show(moreIcon, items, widthDp = 136, darkOverride = darkGlassOverride)
    }

    private fun disposeEmojiRequests() {
        for (d in emojiDisposables) {
            d.dispose()
        }
        emojiDisposables.clear()
    }

    private fun effectiveDark(): Boolean = BvTheme.isDark || darkGlassOverride

    private fun picSkeletonDrawable(): GradientDrawable =
        BvComponents.roundedBg(ColorRole.Skeleton, BvTheme.Radius.CONTROL, darkOverride = darkGlassOverride)

    private fun isMissingPicAt(idx: Int): Boolean {
        val iv = picImages.getOrNull(idx) ?: return true
        val dr = iv.drawable ?: return true
        return dr is GradientDrawable
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        updateActionsLayoutForOrientation()
        val item = boundItem ?: return
        if (avatarView.drawable == null && item.avatar.isNotBlank() && avatarDisposable == null) {
            boundAvatarUrl = item.avatar
            avatarDisposable = BvImageLoader.loadAvatar(avatarView, item.avatar)
        }
        val expectedPics = item.pictures.take(9)
        if (expectedPics.isNotEmpty()) {
            val needRebuild = picImages.size != expectedPics.size || boundPicUrls != expectedPics.map { it.url }
            if (needRebuild) {
                bindPictures(item, reloadMissingOnly = false)
            } else {
                val hasMissing = expectedPics.indices.any { idx ->
                    isMissingPicAt(idx) && picDisposables.getOrNull(idx) == null
                }
                if (hasMissing) {
                    bindPictures(item, reloadMissingOnly = true)
                }
            }
        }
    }

    override fun onDetachedFromWindow() {
        if (avatarView.drawable == null) {
            avatarDisposable?.dispose()
            avatarDisposable = null
            boundAvatarUrl = ""
        }
        for (idx in 0 until picDisposables.size) {
            if (isMissingPicAt(idx)) {
                picDisposables[idx]?.dispose()
                picDisposables[idx] = null
            }
        }
        disposeEmojiRequests()
        super.onDetachedFromWindow()
    }

    private fun singlePicThumbSizePx(picWidth: Int, picHeight: Int): Pair<Int, Int> {
        if (picWidth <= 0 || picHeight <= 0) {
            return BvTheme.dp(132) to BvTheme.dp(99)
        }
        val ratio = picWidth.toFloat() / picHeight.toFloat()
        return if (ratio >= 1f) {
            val w = BvTheme.dp(180)
            val h = (w / ratio).roundToInt().coerceIn(BvTheme.dp(66), BvTheme.dp(180))
            w to h
        } else {
            val h = BvTheme.dp(176)
            val w = (h * ratio).roundToInt().coerceIn(BvTheme.dp(88), BvTheme.dp(176))
            w to h
        }
    }

    private fun bindPictures(item: CommentItem, reloadMissingOnly: Boolean) {
        val nextPics = item.pictures.take(9)
        val nextPicUrls = nextPics.map { it.url }
        val allUrls = item.pictures.map { it.url }
        val radPx = BvTheme.dpF(BvTheme.Radius.CONTROL)

        if (reloadMissingOnly && picImages.size == nextPics.size && boundPicUrls == nextPicUrls) {
            for (idx in nextPics.indices) {
                val iv = picImages[idx]
                val thumbPx = iv.layoutParams?.width?.takeIf { it > 0 } ?: BvTheme.dp(82)
                iv.setOnClickListener { onClickImages?.invoke(allUrls, idx) }
                if (isMissingPicAt(idx) && picDisposables.getOrNull(idx) == null) {
                    val disp = BvImageLoader.loadCommentThumb(
                        imageView = iv,
                        rawUrl = nextPics[idx].url,
                        thumbPx = thumbPx,
                        cornerRadiusPx = 0f,
                        placeholder = picSkeletonDrawable(),
                    )
                    while (picDisposables.size <= idx) picDisposables.add(null)
                    picDisposables[idx] = disp
                }
            }
            return
        }

        for (d in picDisposables) d?.dispose()
        picDisposables.clear()
        picImages.clear()
        boundPicUrls = nextPicUrls
        picsGrid.removeAllViews()
        if (nextPics.isEmpty()) {
            picsGrid.visibility = GONE
            return
        }
        picsGrid.visibility = VISIBLE

        val count = nextPics.size
        val cols = when {
            count == 1 -> 1
            count <= 3 -> count
            count == 4 -> 2
            else -> 3
        }
        val gapPx = BvTheme.dp(if (count <= 3) 6 else 5)
        val squareSize = BvTheme.dp(if (count <= 4) 82 else 78)
        val rowCount = (count + cols - 1) / cols

        for (r in 0 until rowCount) {
            val row = LinearLayout(context).apply {
                orientation = HORIZONTAL
            }
            for (c in 0 until cols) {
                val idx = r * cols + c
                if (idx >= count) break
                val pic = nextPics[idx]
                val (cellW, cellH) = if (count == 1) {
                    singlePicThumbSizePx(pic.width, pic.height)
                } else {
                    squareSize to squareSize
                }
                val cellFrame = FrameLayout(context).apply {
                    clipToOutline = true
                    outlineProvider = object : android.view.ViewOutlineProvider() {
                        override fun getOutline(view: View, outline: android.graphics.Outline) {
                            outline.setRoundRect(0, 0, view.width, view.height, radPx)
                        }
                    }
                }
                val iv = ImageView(context).apply {
                    scaleType = ImageView.ScaleType.CENTER_CROP
                    setOnClickListener { onClickImages?.invoke(allUrls, idx) }
                }
                val disp = BvImageLoader.loadCommentThumb(
                    imageView = iv,
                    rawUrl = pic.url,
                    thumbPx = maxOf(cellW, cellH),
                    cornerRadiusPx = 0f,
                    placeholder = picSkeletonDrawable(),
                )
                picImages.add(iv)
                picDisposables.add(disp)
                cellFrame.addView(iv, FrameLayout.LayoutParams(cellW, cellH))

                val cleanPath = pic.url.substringBefore('?').lowercase()
                val badgeText = when {
                    cleanPath.endsWith(".gif") -> "GIF"
                    pic.width > 0 && pic.height > pic.width * 2.2f -> "长图"
                    else -> null
                }
                if (badgeText != null) {
                    val badge = TextView(context).apply {
                        text = badgeText
                        includeFontPadding = false
                        setPadding(BvTheme.dp(4), BvTheme.dp(1), BvTheme.dp(4), BvTheme.dp(1))
                        BvTheme.applyText(this, TextRole.Micro, ColorRole.OnMedia)
                        setTextColor(themedColor(ColorRole.OnMedia))
                        background = GradientDrawable().apply {
                            setColor(themedColor(ColorRole.MediaScrim))
                            cornerRadius = BvTheme.dpF(BvTheme.Radius.MICRO)
                        }
                    }
                    cellFrame.addView(
                        badge,
                        FrameLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.END).apply {
                            rightMargin = BvTheme.dp(4)
                            bottomMargin = BvTheme.dp(4)
                        },
                    )
                }
                row.addView(
                    cellFrame,
                    LayoutParams(cellW, cellH).apply {
                        if (c + 1 < cols) marginEnd = gapPx
                    },
                )
            }
            picsGrid.addView(
                row,
                LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
                    if (r + 1 < rowCount) bottomMargin = gapPx
                },
            )
        }
    }

    fun bind(
        item: CommentItem,
        highlighted: Boolean = false,
        onOpenReplies: (CommentItem, Long) -> Unit,
        onClickSearchWord: (String) -> Unit,
        onClickJumpUrl: ((String) -> Unit)? = null,
        onClickImages: ((List<String>, Int) -> Unit)? = null,
        onAuthorTap: ((Long) -> Unit)? = null,
        onLikeTap: ((CommentItem) -> Unit)? = null,
        onHateTap: ((CommentItem) -> Unit)? = null,
        onReplyTap: ((CommentItem) -> Unit)? = null,
        onDeleteTap: ((CommentItem) -> Unit)? = null,
        videoDurationSec: Long = 0L,
        onTimestampTap: ((Long) -> Unit)? = null,
        metaScope: CoroutineScope? = null,
    ) {
        disposeEmojiRequests()
        boundItem = item
        expanded = false
        isHighlighted = highlighted
        lastDurationSec = videoDurationSec
        lastMetaScope = metaScope
        this.onOpenReplies = onOpenReplies
        this.onClickSearchWord = onClickSearchWord
        this.onClickJumpUrl = onClickJumpUrl
        this.onClickImages = onClickImages
        this.onAuthorTap = onAuthorTap
        this.onLikeTap = onLikeTap
        this.onHateTap = onHateTap
        this.onReplyTap = onReplyTap
        this.onDeleteTap = onDeleteTap
        this.onTimestampTap = onTimestampTap

        val nextAvatar = item.avatar
        val keepAvatar = nextAvatar.isNotBlank() && nextAvatar == boundAvatarUrl && (avatarView.drawable != null || avatarDisposable != null)
        if (!keepAvatar) {
            avatarDisposable?.dispose()
            avatarDisposable = null
            boundAvatarUrl = nextAvatar
            if (nextAvatar.isNotBlank()) {
                avatarView.setImageDrawable(null)
                avatarDisposable = BvImageLoader.loadAvatar(avatarView, nextAvatar)
            } else {
                avatarView.setImageDrawable(null)
            }
        }
        if (item.isVip) {
            vipBadge.visibility = VISIBLE
            vipBadge.setImageResource(if (effectiveDark()) R.drawable.ic_badge_big_vip_dark else R.drawable.ic_badge_big_vip)
        } else {
            vipBadge.visibility = GONE
        }

        nameView.text = item.uname
        BvTheme.applyText(
            nameView,
            TextRole.CommentName,
            if (item.vipPinkName) ColorRole.VipPink else ColorRole.TextSecondary,
            darkOverride = darkGlassOverride,
        )

        val levelDrawable = BvTheme.loadSoftenedLevelBadge(context, item.level, item.isSenior)
        if (levelDrawable != null) {
            levelBadge.visibility = VISIBLE
            levelBadge.setImageDrawable(levelDrawable)
        } else {
            levelBadge.visibility = GONE
        }
        if (item.fansMedalName.isNotBlank() && item.fansMedalLevel > 0) {
            fansMedalBadge.text = "${item.fansMedalName} ${item.fansMedalLevel}"
            fansMedalBadge.visibility = VISIBLE
        } else {
            fansMedalBadge.visibility = GONE
        }
        upBadge.visibility = if (item.isUp) VISIBLE else GONE
        topBadge.visibility = if (item.isTop) VISIBLE else GONE

        timeView.text = formatTimeLocation(
            item = item,
            portrait = resources.configuration.orientation == Configuration.ORIENTATION_PORTRAIT,
        )

        val rawText = if (isReplyDetailRow && item.replyToName.isNotBlank() && !item.message.startsWith("回复 @")) {
            "回复 @${item.replyToName} : ${item.message}"
        } else {
            item.message
        }
        renderRichText(
            target = bodyView,
            text = rawText,
            emojis = item.emojis,
            jumpUrls = item.jumpUrls,
            atTargets = item.atTargets,
            rpid = item.rpid,
            replyToName = item.replyToName,
            replyToMid = item.replyToMid,
            isMainBody = true,
            replyType = item.type,
            durationSec = videoDurationSec,
        )

        bodyView.maxLines = 6
        bodyView.ellipsize = TextUtils.TruncateAt.END
        expandToggle.visibility = if (rawText.length > 150 || rawText.count { it == '\n' } >= 5) VISIBLE else GONE
        expandToggle.text = "展开"

        // Up to 9 pictures clickable into ImageViewerOverlay
        val nextPicUrls = item.pictures.take(9).map { it.url }
        val keepPics = nextPicUrls.isNotEmpty() &&
            nextPicUrls == boundPicUrls &&
            picImages.size == nextPicUrls.size &&
            nextPicUrls.indices.all { idx -> !isMissingPicAt(idx) || picDisposables.getOrNull(idx) != null }
        if (!keepPics) {
            bindPictures(item, reloadMissingOnly = false)
        } else {
            val urls = item.pictures.map { it.url }
            for (idx in picImages.indices) {
                picImages[idx].setOnClickListener { onClickImages?.invoke(urls, idx) }
            }
        }

        // Note pill & Vote card
        if (item.noteUrl.isNotBlank() || item.noteCvid > 0L) {
            notePill.visibility = VISIBLE
        } else {
            notePill.visibility = GONE
        }
        if (item.voteTitle.isNotBlank()) {
            voteTitleView.text = "投票 · ${item.voteTitle}"
            voteCountView.text = if (item.voteCount > 0L) "${BvComponents.formatCount(item.voteCount)}人" else ""
            voteCountView.visibility = if (item.voteCount > 0L) VISIBLE else GONE
            voteCard.visibility = VISIBLE
        } else {
            voteCard.visibility = GONE
        }

        likeCountView.text = if (item.likeCount > 0L) BvComponents.formatCount(item.likeCount) else ""
        likeIcon.setImageResource(if (item.liked) R.drawable.ic_thumb_up_filled_20 else R.drawable.ic_thumb_up_20)
        BvComponents.tintIcon(likeIcon, if (item.liked) ColorRole.Accent else ColorRole.CommentAux)
        hateIcon.setImageResource(if (item.hated) R.drawable.ic_thumb_down_filled_20 else R.drawable.ic_thumb_down_20)
        BvComponents.tintIcon(hateIcon, if (item.hated) ColorRole.Accent else ColorRole.CommentAux)
        BvTheme.applyText(
            likeCountView,
            TextRole.CommentTime,
            if (item.liked) ColorRole.AccentText else ColorRole.CommentAux,
            monospacedDigits = true,
            darkOverride = darkGlassOverride,
        )
        BvComponents.tintIcon(replyIcon, ColorRole.CommentAux)
        BvComponents.tintIcon(moreIcon, ColorRole.CommentAux)

        val cleanLabel = item.cardLabel.trim()
        val showCardLabel = cleanLabel.isNotEmpty() && cleanLabel != "UP主觉得很赞" && cleanLabel != "UP主回复了"
        upLikedPill.visibility = if (item.upLiked) VISIBLE else GONE
        upRepliedPill.visibility = if (item.upReplied) VISIBLE else GONE
        if (showCardLabel) {
            cardLabelPill.text = cleanLabel
            cardLabelPill.visibility = VISIBLE
        } else {
            cardLabelPill.visibility = GONE
        }
        tagsRow.visibility = if (item.upLiked || item.upReplied || showCardLabel) VISIBLE else GONE

        if (!isReplyDetailRow && item.previews.isNotEmpty()) {
            previewBox.visibility = VISIBLE
            val shown = item.previews.take(3)
            for (i in previewRows.indices) {
                val tv = previewRows[i]
                if (i < shown.size) {
                    val prev = shown[i]
                    tv.visibility = VISIBLE
                    val replyTag = if (prev.replyToName.isNotBlank() && prev.replyToMid != item.mid) {
                        " 回复 @${prev.replyToName}："
                    } else {
                        "："
                    }
                    val upMarker = if (prev.isUp) " [UP]" else ""
                    val prefix = "${prev.uname}$upMarker$replyTag"
                    val prevBody = prev.replyBody.ifBlank { prev.message }
                    val full = "$prefix$prevBody"
                    BvTheme.applyText(tv, TextRole.CommentPreview, ColorRole.TextSecondary, darkOverride = darkGlassOverride)
                    renderRichText(
                        target = tv,
                        text = full,
                        emojis = prev.emojis,
                        jumpUrls = prev.jumpUrls,
                        atTargets = prev.atTargets,
                        rpid = item.rpid,
                        replyToName = prev.replyToName,
                        replyToMid = prev.replyToMid,
                        previewAuthorEnd = prev.uname.length,
                        previewHasUpBadge = prev.isUp,
                        previewBodyStart = prefix.length,
                        isMainBody = false,
                        replyType = item.type,
                        durationSec = videoDurationSec,
                    )
                    tv.setOnClickListener { onOpenReplies(item, prev.rpid) }
                    (tv.layoutParams as? LayoutParams)?.let { lp ->
                        val wantBottom = if (i < shown.lastIndex) BvTheme.dp(4) else 0
                        if (lp.bottomMargin != wantBottom) {
                            lp.bottomMargin = wantBottom
                            tv.layoutParams = lp
                        }
                    }
                } else {
                    tv.visibility = GONE
                    tv.text = ""
                }
            }
            val totalReplies = maxOf(item.replyCount, shown.size)
            if (totalReplies > 1 && (totalReplies > shown.size || item.subReplyEntryText.isNotBlank())) {
                val rawMore = item.subReplyEntryText.ifBlank { "共${totalReplies}条回复" }
                val cleanMore = rawMore.trimEnd(' ', '>', '›')
                previewMoreText.text = cleanMore
                BvTheme.applyText(previewMoreText, TextRole.CommentMeta, ColorRole.ReplyLink)
                BvComponents.tintIcon(previewMoreChevron, ColorRole.ReplyLink)
                previewMoreRow.visibility = VISIBLE
                (previewMoreRow.layoutParams as? LayoutParams)?.let { lp ->
                    val wantTop = if (shown.isNotEmpty()) BvTheme.dp(4) else 0
                    if (lp.topMargin != wantTop) {
                        lp.topMargin = wantTop
                        previewMoreRow.layoutParams = lp
                    }
                }
                previewMoreRow.setOnClickListener { onOpenReplies(item, 0L) }
            } else {
                previewMoreRow.visibility = GONE
            }
            previewBox.setOnClickListener { onOpenReplies(item, 0L) }
        } else {
            previewBox.visibility = GONE
        }

        applyTheme()
    }

    @DrawableRes
    private fun semanticJumpIconRes(jump: CommentJumpUrl): Int {
        val kLower = jump.key.lowercase()
        val uLower = jump.url.lowercase()
        return when {
            jump.key.startsWith("BV") ||
                kLower.startsWith("av") ||
                uLower.contains("/video/") ||
                uLower.startsWith("bilibili://video") -> R.drawable.ic_bili_play_14
            kLower.startsWith("cv") ||
                uLower.contains("/read/cv") ||
                uLower.contains("opus") -> R.drawable.ic_eplist_16
            kLower.startsWith("au") ||
                uLower.contains("/audio/au") -> R.drawable.ic_headphones_18
            else -> R.drawable.ic_external_link_16
        }
    }

    private fun renderRichText(
        target: TextView,
        text: String,
        emojis: List<CommentEmote>,
        jumpUrls: List<CommentJumpUrl>,
        atTargets: List<CommentAtTarget> = emptyList(),
        rpid: Long,
        replyToName: String = "",
        replyToMid: Long = 0L,
        previewAuthorEnd: Int = 0,
        previewHasUpBadge: Boolean = false,
        previewBodyStart: Int = 0,
        isMainBody: Boolean = true,
        replyType: Int = 1,
        durationSec: Long = 0L,
    ) {
        val ssb = SpannableStringBuilder(text)
        if (previewAuthorEnd > 0 && previewAuthorEnd <= ssb.length) {
            ssb.setSpan(
                android.text.style.ForegroundColorSpan(themedColor(ColorRole.ReplyAuthor)),
                0,
                previewAuthorEnd,
                Spanned.SPAN_EXCLUSIVE_EXCLUSIVE,
            )
            if (previewHasUpBadge) {
                val upToken = " [UP]"
                val upIdx = previewAuthorEnd
                if (upIdx + upToken.length <= ssb.length) {
                    val upDrawable = ContextCompat.getDrawable(context, R.drawable.ic_badge_comment_up)?.mutate()
                    if (upDrawable != null) {
                        val h = BvTheme.dp(12)
                        val w = if (upDrawable.intrinsicHeight > 0) {
                            (upDrawable.intrinsicWidth.toFloat() * h / upDrawable.intrinsicHeight).toInt().coerceAtLeast(BvTheme.dp(20))
                        } else {
                            BvTheme.dp(20)
                        }
                        upDrawable.setBounds(0, 0, w, h)
                        ssb.setSpan(
                            ImageSpan(upDrawable, ImageSpan.ALIGN_CENTER),
                            upIdx + 1,
                            upIdx + upToken.length,
                            Spanned.SPAN_EXCLUSIVE_EXCLUSIVE,
                        )
                    }
                }
            }
            if (previewBodyStart in 1 until ssb.length) {
                ssb.setSpan(
                    android.text.style.ForegroundColorSpan(themedColor(ColorRole.TextPrimary)),
                    previewBodyStart,
                    ssb.length,
                    Spanned.SPAN_EXCLUSIVE_EXCLUSIVE,
                )
            }
        }
        if (replyToName.isNotBlank()) {
            val token = "@$replyToName"
            val idx = ssb.indexOf(token)
            if (idx >= 0) {
                if (replyToMid > 0L) {
                    val span = object : ClickableSpan() {
                        override fun onClick(widget: View) {
                            onAuthorTap?.invoke(replyToMid)
                        }

                        override fun updateDrawState(ds: TextPaint) {
                            ds.color = themedColor(ColorRole.ReplyLink)
                            ds.isUnderlineText = false
                        }
                    }
                    ssb.setSpan(span, idx, idx + token.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                } else {
                    ssb.setSpan(
                        android.text.style.ForegroundColorSpan(themedColor(ColorRole.ReplyLink)),
                        idx,
                        idx + token.length,
                        Spanned.SPAN_EXCLUSIVE_EXCLUSIVE,
                    )
                }
            }
        }
        if (atTargets.isNotEmpty()) {
            val searchFrom = if (previewBodyStart in 1 until ssb.length) previewBodyStart else 0
            val sortedTargets = if (atTargets.size > 1) atTargets.sortedByDescending { it.name.length } else atTargets
            for (at in sortedTargets) {
                if (at.name.isBlank()) continue
                val token = "@${at.name}"
                var idx = ssb.indexOf(token, startIndex = searchFrom)
                while (idx >= 0) {
                    val end = idx + token.length
                    if (ssb.getSpans(idx, end, ClickableSpan::class.java).isEmpty()) {
                        if (at.mid > 0L) {
                            val span = object : ClickableSpan() {
                                override fun onClick(widget: View) {
                                    onAuthorTap?.invoke(at.mid)
                                }

                                override fun updateDrawState(ds: TextPaint) {
                                    ds.color = themedColor(ColorRole.ReplyLink)
                                    ds.isUnderlineText = false
                                }
                            }
                            ssb.setSpan(span, idx, end, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                        } else {
                            ssb.setSpan(
                                android.text.style.ForegroundColorSpan(themedColor(ColorRole.ReplyLink)),
                                idx,
                                end,
                                Spanned.SPAN_EXCLUSIVE_EXCLUSIVE,
                            )
                        }
                    }
                    idx = ssb.indexOf(token, startIndex = end)
                }
            }
        }

        // Insert/replace jump_urls (sorted longest-key first to avoid partial collisions)
        val bodySearchStart = if (previewBodyStart in 1 until ssb.length) previewBodyStart else 0
        val sortedJumps = if (jumpUrls.size > 1) jumpUrls.sortedByDescending { it.key.length } else jumpUrls
        for (jump in sortedJumps) {
            if (jump.key.isBlank()) continue
            var idx = ssb.indexOf(jump.key, startIndex = bodySearchStart)
            while (idx >= 0) {
                val keyEnd = idx + jump.key.length
                if (ssb.getSpans(idx, keyEnd, ClickableSpan::class.java).isNotEmpty()) {
                    idx = ssb.indexOf(jump.key, startIndex = keyEnd)
                    continue
                }
                if (jump.isSearch) {
                    ssb.insert(keyEnd, "\uFFFC")
                    val endWithMarker = keyEnd + 1
                    val span = object : ClickableSpan() {
                        override fun onClick(widget: View) {
                            onClickSearchWord?.invoke(jump.key)
                        }

                        override fun updateDrawState(ds: TextPaint) {
                            ds.color = themedColor(ColorRole.ReplyLink)
                            ds.isUnderlineText = false
                        }
                    }
                    ssb.setSpan(span, idx, endWithMarker, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                    val icon = ContextCompat.getDrawable(context, R.drawable.ic_search_16)?.mutate()
                    if (icon != null) {
                        val sz = BvTheme.dp(13)
                        icon.setBounds(0, 0, sz, sz)
                        icon.colorFilter = PorterDuffColorFilter(themedColor(ColorRole.ReplyLink), PorterDuff.Mode.SRC_IN)
                        ssb.setSpan(ImageSpan(icon, ImageSpan.ALIGN_BASELINE), keyEnd, endWithMarker, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                    }
                    idx = ssb.indexOf(jump.key, startIndex = endWithMarker)
                } else {
                    val scopeRef = lastMetaScope
                    if (jump.title.isBlank() && BvCommentMetaCache.peekTitle(jump.key) == null &&
                        BvCommentMetaCache.isResolvableBareId(jump.key) && scopeRef != null
                    ) {
                        BvCommentMetaCache.resolveTitle(jump.key, scopeRef) { resolvedTitle ->
                            if (!resolvedTitle.isNullOrBlank() && boundItem?.rpid == rpid) {
                                boundItem?.let { rebindDynamicThemedContent(it) }
                            }
                        }
                    }
                    val displayTitle = jump.title.ifBlank { BvCommentMetaCache.peekTitle(jump.key).orEmpty() }.ifBlank { jump.key }
                    val replacement = "\uFFFC $displayTitle"
                    ssb.replace(idx, keyEnd, replacement)
                    val replacedEnd = idx + replacement.length
                    val targetTarget = jump.url.ifBlank { jump.key }
                    val span = object : ClickableSpan() {
                        override fun onClick(widget: View) {
                            onClickJumpUrl?.invoke(targetTarget)
                        }

                        override fun updateDrawState(ds: TextPaint) {
                            ds.color = themedColor(ColorRole.ReplyLink)
                            ds.isUnderlineText = false
                        }
                    }
                    ssb.setSpan(span, idx, replacedEnd, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                    val icon = ContextCompat.getDrawable(context, semanticJumpIconRes(jump))?.mutate()
                    if (icon != null) {
                        val sz = BvTheme.dp(13)
                        icon.setBounds(0, 0, sz, sz)
                        icon.colorFilter = PorterDuffColorFilter(themedColor(ColorRole.ReplyLink), PorterDuff.Mode.SRC_IN)
                        ssb.setSpan(ImageSpan(icon, ImageSpan.ALIGN_CENTER), idx, idx + 1, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                    }
                    idx = ssb.indexOf(jump.key, startIndex = replacedEnd)
                }
            }
        }

        // #话题# spans
        if (bodySearchStart < ssb.length) {
            for (match in TOPIC_REGEX.findAll(ssb.subSequence(bodySearchStart, ssb.length))) {
                val topic = match.groupValues[1].trim()
                if (topic.isEmpty()) continue
                val start = bodySearchStart + match.range.first
                val end = bodySearchStart + match.range.last + 1
                if (ssb.getSpans(start, end, ClickableSpan::class.java).isNotEmpty()) continue
                val span = object : ClickableSpan() {
                    override fun onClick(widget: View) {
                        onClickSearchWord?.invoke(topic)
                    }

                    override fun updateDrawState(ds: TextPaint) {
                        ds.color = themedColor(ColorRole.ReplyLink)
                        ds.isUnderlineText = false
                    }
                }
                ssb.setSpan(span, start, end, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
        }

        // Video timestamp seek spans (`MM:SS` / `H:MM:SS`)
        val timestampCb = onTimestampTap
        if (isMainBody && replyType == 1 && timestampCb != null && bodySearchStart < ssb.length) {
            for (match in TIMESTAMP_REGEX.findAll(ssb.subSequence(bodySearchStart, ssb.length))) {
                val start = bodySearchStart + match.range.first
                val end = bodySearchStart + match.range.last + 1
                if (ssb.getSpans(start, end, ClickableSpan::class.java).isNotEmpty()) continue
                val g1 = match.groupValues[1].toLongOrNull() ?: continue
                val g2 = match.groupValues[2].toLongOrNull() ?: continue
                val g3Str = match.groupValues[3]
                val totalSec = if (g3Str.isNotEmpty()) {
                    val g3 = g3Str.toLongOrNull() ?: continue
                    if (g2 !in 0L..59L || g3 !in 0L..59L) continue
                    g1 * 3600L + g2 * 60L + g3
                } else {
                    if (g2 !in 0L..59L) continue
                    g1 * 60L + g2
                }
                if (durationSec > 0L && totalSec >= durationSec) continue
                val span = object : ClickableSpan() {
                    override fun onClick(widget: View) {
                        timestampCb(totalSec)
                    }

                    override fun updateDrawState(ds: TextPaint) {
                        ds.color = themedColor(ColorRole.ReplyLink)
                        ds.isUnderlineText = false
                    }
                }
                ssb.setSpan(span, start, end, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
        }

        target.text = ssb

        if (emojis.isNotEmpty()) {
            val isPreview = !isMainBody
            for (em in emojis) {
                if (em.text.isBlank() || em.url.isBlank()) continue
                val boxPx = BvTheme.dp(
                    when {
                        isPreview -> 18
                        em.size >= 2 -> 42
                        else -> 20
                    },
                )
                BvImageLoader.fetchEmojiDrawable(context, em.url, boxPx) { dr: Drawable? ->
                    if (dr == null || boundItem?.rpid != rpid) return@fetchEmojiDrawable
                    dr.setBounds(0, 0, boxPx, boxPx)
                    val cur = target.text as? SpannableStringBuilder ?: SpannableStringBuilder(target.text)
                    var start = cur.indexOf(em.text)
                    var changed = false
                    while (start >= 0) {
                        val end = start + em.text.length
                        cur.setSpan(ImageSpan(dr, ImageSpan.ALIGN_BOTTOM), start, end, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                        changed = true
                        start = cur.indexOf(em.text, end)
                    }
                    if (changed) target.text = cur
                }.let { emojiDisposables.add(it) }
            }
        }
    }

    private fun themedColor(role: ColorRole): Int =
        if (darkGlassOverride) BvTheme.color(role, dark = true) else BvTheme.color(role)

    fun setInsideSurfaceCard(inside: Boolean) {
        if (insideSurfaceCard == inside) return
        insideSurfaceCard = inside
        applyTheme()
    }

    fun setDarkGlassOverride(enabled: Boolean) {
        if (darkGlassOverride == enabled) return
        darkGlassOverride = enabled
        val item = boundItem
        if (item != null) {
            rebindDynamicThemedContent(item)
        }
        applyTheme()
    }

    private fun rebindDynamicThemedContent(item: CommentItem) {
        disposeEmojiRequests()
        if (item.isVip) {
            vipBadge.setImageResource(if (effectiveDark()) R.drawable.ic_badge_big_vip_dark else R.drawable.ic_badge_big_vip)
        }
        val rawText = if (isReplyDetailRow && item.replyToName.isNotBlank() && !item.message.startsWith("回复 @")) {
            "回复 @${item.replyToName} : ${item.message}"
        } else {
            item.message
        }
        renderRichText(
            target = bodyView,
            text = rawText,
            emojis = item.emojis,
            jumpUrls = item.jumpUrls,
            atTargets = item.atTargets,
            rpid = item.rpid,
            replyToName = item.replyToName,
            replyToMid = item.replyToMid,
            isMainBody = true,
            replyType = item.type,
            durationSec = lastDurationSec,
        )
        if (!isReplyDetailRow && item.previews.isNotEmpty()) {
            val shown = item.previews.take(3)
            for (i in shown.indices) {
                val tv = previewRows.getOrNull(i) ?: continue
                if (tv.visibility != VISIBLE) continue
                val prev = shown[i]
                val replyTag = if (prev.replyToName.isNotBlank() && prev.replyToMid != item.mid) {
                    " 回复 @${prev.replyToName}："
                } else {
                    "："
                }
                val upMarker = if (prev.isUp) " [UP]" else ""
                val prefix = "${prev.uname}$upMarker$replyTag"
                val prevBody = prev.replyBody.ifBlank { prev.message }
                val full = "$prefix$prevBody"
                BvTheme.applyText(tv, TextRole.CommentPreview, ColorRole.TextSecondary, darkOverride = darkGlassOverride)
                renderRichText(
                    target = tv,
                    text = full,
                    emojis = prev.emojis,
                    jumpUrls = prev.jumpUrls,
                    atTargets = prev.atTargets,
                    rpid = item.rpid,
                    replyToName = prev.replyToName,
                    replyToMid = prev.replyToMid,
                    previewAuthorEnd = prev.uname.length,
                    previewHasUpBadge = prev.isUp,
                    previewBodyStart = prefix.length,
                    isMainBody = false,
                    replyType = item.type,
                    durationSec = lastDurationSec,
                )
            }
        }
        for (idx in picImages.indices) {
            if (isMissingPicAt(idx)) {
                picImages[idx].setImageDrawable(picSkeletonDrawable())
            }
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration?) {
        super.onConfigurationChanged(newConfig)
        updateActionsLayoutForOrientation()
    }

    private fun formatTimeLocation(item: CommentItem, portrait: Boolean): String {
        val relTime = BvComponents.formatRelativeCommentTime(item.ctime, item.timeText)
        val shortLoc = item.location
            .trim()
            .removePrefix("IP属地：")
            .removePrefix("IP属地:")
            .trim()
        if (shortLoc.isBlank()) return relTime
        return if (portrait) "$relTime $shortLoc" else "$relTime · $shortLoc"
    }

    private fun updateActionsLayoutForOrientation() {
        val portrait = resources.configuration.orientation == Configuration.ORIENTATION_PORTRAIT
        boundItem?.let { timeView.text = formatTimeLocation(it, portrait) }
        if (portrait) {
            if (timeView.parent !== actionsRow) {
                (timeView.parent as? android.view.ViewGroup)?.removeView(timeView)
                actionsRow.addView(
                    timeView,
                    0,
                    LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f).apply {
                        gravity = Gravity.CENTER_VERTICAL
                        marginEnd = BvTheme.dp(8)
                    },
                )
            }
            timeView.gravity = Gravity.START or Gravity.CENTER_VERTICAL
            (authorRow.layoutParams as? LayoutParams)?.let { lp ->
                val target = BvTheme.dp(4)
                if (lp.bottomMargin != target) {
                    lp.bottomMargin = target
                    authorRow.layoutParams = lp
                }
            }
        } else {
            if (timeView.parent !== rightCol) {
                (timeView.parent as? android.view.ViewGroup)?.removeView(timeView)
                val insertIdx = (rightCol.indexOfChild(authorRow) + 1).coerceIn(0, rightCol.childCount)
                rightCol.addView(
                    timeView,
                    insertIdx,
                    LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                        topMargin = BvTheme.dp(1)
                        bottomMargin = BvTheme.dp(5)
                    },
                )
            }
            timeView.gravity = Gravity.START or Gravity.CENTER_VERTICAL
            (authorRow.layoutParams as? LayoutParams)?.let { lp ->
                if (lp.bottomMargin != 0) {
                    lp.bottomMargin = 0
                    authorRow.layoutParams = lp
                }
            }
        }
        actionsRow.gravity = if (portrait) {
            Gravity.END or Gravity.CENTER_VERTICAL
        } else {
            Gravity.START or Gravity.CENTER_VERTICAL
        }
        replyIcon.visibility = if (portrait) GONE else VISIBLE
        (likeBtn.layoutParams as? LayoutParams)?.let { lp ->
            val target = BvTheme.dp(if (portrait) 14 else 16)
            if (lp.marginEnd != target) {
                lp.marginEnd = target
                likeBtn.layoutParams = lp
            }
        }
        (hateIcon.layoutParams as? LayoutParams)?.let { lp ->
            val target = BvTheme.dp(if (portrait) 12 else 18)
            if (lp.marginEnd != target) {
                lp.marginEnd = target
                hateIcon.layoutParams = lp
            }
        }
        (moreIcon.layoutParams as? LayoutParams)?.let { lp ->
            if (lp.marginEnd != 0) {
                lp.marginEnd = 0
                moreIcon.layoutParams = lp
            }
        }
    }

    private var lastAppliedThemeKey: Long = Long.MIN_VALUE

    fun applyThemeIfNeeded() {
        val item = boundItem
        val key = (if (BvTheme.isDark) 1L else 0L) or
            ((if (darkGlassOverride) 1L else 0L) shl 1) or
            ((if (insideSurfaceCard) 1L else 0L) shl 2) or
            ((if (isHighlighted) 1L else 0L) shl 3) or
            ((if (item?.vipPinkName == true) 1L else 0L) shl 4) or
            ((if (item?.liked == true) 1L else 0L) shl 5) or
            ((if (item?.hated == true) 1L else 0L) shl 6) or
            ((if (BvTheme.reduceTransparency) 1L else 0L) shl 7)
        if (lastAppliedThemeKey == key) return
        applyTheme()
    }

    fun applyTheme() {
        val item = boundItem
        lastAppliedThemeKey = (if (BvTheme.isDark) 1L else 0L) or
            ((if (darkGlassOverride) 1L else 0L) shl 1) or
            ((if (insideSurfaceCard) 1L else 0L) shl 2) or
            ((if (isHighlighted) 1L else 0L) shl 3) or
            ((if (item?.vipPinkName == true) 1L else 0L) shl 4) or
            ((if (item?.liked == true) 1L else 0L) shl 5) or
            ((if (item?.hated == true) 1L else 0L) shl 6) or
            ((if (BvTheme.reduceTransparency) 1L else 0L) shl 7)
        updateActionsLayoutForOrientation()
        setBackgroundColor(
            when {
                isHighlighted -> themedColor(ColorRole.AccentSoft)
                darkGlassOverride || insideSurfaceCard -> Color.TRANSPARENT
                else -> themedColor(ColorRole.Background)
            },
        )
        avatarRingBg.setStroke(1, themedColor(ColorRole.CardBorder))
        avatarRing.background = avatarRingBg
        BvTheme.applyText(nameView, TextRole.CommentName, if (item?.vipPinkName == true) ColorRole.VipPink else ColorRole.TextSecondary)
        nameView.setTextColor(themedColor(if (item?.vipPinkName == true) ColorRole.VipPink else ColorRole.TextSecondary))
        BvTheme.applyText(fansMedalBadge, TextRole.Micro, ColorRole.TextSecondary)
        fansMedalBadge.setTextColor(themedColor(ColorRole.TextSecondary))
        fansMedalBg.setColor(themedColor(ColorRole.ControlFill))
        fansMedalBg.cornerRadius = BvTheme.dpF(BvTheme.Radius.MICRO)
        fansMedalBadge.background = fansMedalBg
        BvTheme.applyText(bodyView, TextRole.CommentBody, ColorRole.TextPrimary)
        bodyView.setTextColor(themedColor(ColorRole.TextPrimary))
        BvTheme.applyText(expandToggle, TextRole.CommentMeta, ColorRole.ReplyLink)
        expandToggle.setTextColor(themedColor(ColorRole.ReplyLink))
        BvTheme.applyText(timeView, TextRole.CommentTime, ColorRole.CommentTimeText, darkOverride = darkGlassOverride)
        timeView.setTextColor(themedColor(ColorRole.CommentTimeText))

        BvComponents.tintIcon(noteIcon, ColorRole.ReplyLink, darkOverride = darkGlassOverride)
        BvTheme.applyText(noteLabel, TextRole.CommentMeta, ColorRole.ReplyLink)
        noteLabel.setTextColor(themedColor(ColorRole.ReplyLink))
        notePillBg.setColor(themedColor(ColorRole.ControlFill))
        notePillBg.cornerRadius = BvTheme.dpF(BvTheme.Radius.CONTROL)
        notePill.background = notePillBg

        BvComponents.tintIcon(voteIcon, ColorRole.Accent, darkOverride = darkGlassOverride)
        BvTheme.applyText(voteTitleView, TextRole.CommentMeta, ColorRole.TextPrimary)
        voteTitleView.setTextColor(themedColor(ColorRole.TextPrimary))
        BvTheme.applyText(voteCountView, TextRole.Meta, ColorRole.TextSecondary, monospacedDigits = true)
        voteCountView.setTextColor(themedColor(ColorRole.TextSecondary))
        voteCardBg.setColor(themedColor(ColorRole.ReplyBox))
        voteCardBg.cornerRadius = BvTheme.dpF(BvTheme.Radius.CONTROL)
        voteCard.background = voteCardBg

        BvTheme.applyText(upLikedPill, TextRole.Badge, ColorRole.CommentAux)
        upLikedPill.setTextColor(themedColor(ColorRole.CommentAux))
        upLikedPillBg.setColor(themedColor(ColorRole.ReplyBox))
        upLikedPillBg.cornerRadius = BvTheme.dpF(BvTheme.Radius.MICRO)
        upLikedPill.background = upLikedPillBg

        BvTheme.applyText(upRepliedPill, TextRole.Badge, ColorRole.CommentAux)
        upRepliedPill.setTextColor(themedColor(ColorRole.CommentAux))
        upRepliedPillBg.setColor(themedColor(ColorRole.ReplyBox))
        upRepliedPillBg.cornerRadius = BvTheme.dpF(BvTheme.Radius.MICRO)
        upRepliedPill.background = upRepliedPillBg

        BvTheme.applyText(cardLabelPill, TextRole.Badge, ColorRole.CommentAux)
        cardLabelPill.setTextColor(themedColor(ColorRole.CommentAux))
        cardLabelPillBg.setColor(themedColor(ColorRole.ReplyBox))
        cardLabelPillBg.cornerRadius = BvTheme.dpF(BvTheme.Radius.MICRO)
        cardLabelPill.background = cardLabelPillBg

        previewBoxBg.setColor(themedColor(ColorRole.ReplyBox))
        previewBoxBg.cornerRadius = BvTheme.dpF(BvTheme.Radius.COVER)
        previewBox.background = previewBoxBg
        previewMoreText.setTextColor(themedColor(ColorRole.ReplyLink))
        previewMoreChevron.colorFilter = PorterDuffColorFilter(themedColor(ColorRole.ReplyLink), PorterDuff.Mode.SRC_IN)
        val likeTint = themedColor(if (item?.liked == true) ColorRole.Accent else ColorRole.CommentAux)
        val hateTint = themedColor(if (item?.hated == true) ColorRole.Accent else ColorRole.CommentAux)
        val auxTint = themedColor(ColorRole.CommentAux)
        likeIcon.colorFilter = PorterDuffColorFilter(likeTint, PorterDuff.Mode.SRC_IN)
        likeCountView.setTextColor(themedColor(if (item?.liked == true) ColorRole.AccentText else ColorRole.CommentAux))
        hateIcon.colorFilter = PorterDuffColorFilter(hateTint, PorterDuff.Mode.SRC_IN)
        replyIcon.colorFilter = PorterDuffColorFilter(auxTint, PorterDuff.Mode.SRC_IN)
        moreIcon.colorFilter = PorterDuffColorFilter(auxTint, PorterDuff.Mode.SRC_IN)
        divider.setBackgroundColor(themedColor(ColorRole.CommentDivider))
        topBadge.colorFilter = PorterDuffColorFilter(themedColor(ColorRole.Accent), PorterDuff.Mode.SRC_IN)
    }

    private class CommentBodyLinkMovementMethod(
        private val onPlainTap: () -> Unit,
    ) : LinkMovementMethod() {
        private var downX = 0f
        private var downY = 0f
        private var movedBeyondSlop = false

        override fun onTouchEvent(widget: TextView, buffer: Spannable, event: MotionEvent): Boolean {
            val slop = ViewConfiguration.get(widget.context).scaledTouchSlop
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = event.x
                    downY = event.y
                    movedBeyondSlop = false
                    super.onTouchEvent(widget, buffer, event)
                    return true
                }
                MotionEvent.ACTION_MOVE -> {
                    if (!movedBeyondSlop &&
                        hypot((event.x - downX).toDouble(), (event.y - downY).toDouble()) > slop
                    ) {
                        movedBeyondSlop = true
                    }
                    return super.onTouchEvent(widget, buffer, event)
                }
                MotionEvent.ACTION_UP -> {
                    val x = event.x - widget.totalPaddingLeft + widget.scrollX
                    val y = (event.y - widget.totalPaddingTop + widget.scrollY).toInt()
                    val layout = widget.layout
                    var hitLink = false
                    if (layout != null && y >= 0 && y < layout.height) {
                        val line = layout.getLineForVertical(y)
                        if (x >= layout.getLineLeft(line) && x <= layout.getLineRight(line)) {
                            val off = layout.getOffsetForHorizontal(line, x)
                            val links = buffer.getSpans(off, off, ClickableSpan::class.java)
                            hitLink = links.isNotEmpty()
                        }
                    }
                    if (hitLink) {
                        return if (!movedBeyondSlop) {
                            super.onTouchEvent(widget, buffer, event)
                        } else {
                            Selection.removeSelection(buffer)
                            true
                        }
                    }
                    Selection.removeSelection(buffer)
                    if (!movedBeyondSlop) {
                        onPlainTap()
                    }
                    return true
                }
                MotionEvent.ACTION_CANCEL -> {
                    movedBeyondSlop = false
                    Selection.removeSelection(buffer)
                    return super.onTouchEvent(widget, buffer, event)
                }
            }
            return super.onTouchEvent(widget, buffer, event)
        }
    }
}
