package com.dsh.bilinative.ui.feed

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PorterDuff
import android.graphics.PorterDuffColorFilter
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.GradientDrawable
import android.text.TextUtils
import android.util.LruCache
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import com.dsh.bilinative.R
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.BvPopularIndexCache
import com.dsh.bilinative.core.VideoCardItem
import com.dsh.bilinative.net.BvImageDisposable
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvGlassView
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.player.BvPlaybackSettings
import kotlin.math.abs

/**
 * High-FPS flat-hierarchy VideoCardView aligned 1:1 with iOS `BNVideoCardCell`:
 * - Exact 16:9 cover with fixed card height (`coverH + 70dp`), zero dynamic relayout jitter
 * - Zero hardware `clipToOutline` paths (rounded corners pre-baked into Bitmap & skeleton)
 * - Global cached 30dp `CoverStatScrim` gradient drawable (`0.0 -> 0.44` black)
 * - Exact iOS badge & meta rules: Popular Top-100 annotation, Recommend `[热门]` in meta row,
 *   cover `热门` badge never shown on Popular page, Dynamic 18dp ringed avatar + initial fallback,
 *   History/WatchLater `"看到 MM:SS"` + `CoverStatScrim` pill duration, 26dp edit check + 2dp Accent ring,
 *   34dp circular remove button, 3 staggered skeleton bars, and single-active frosted "不感兴趣" overlay.
 */
class VideoCardView(context: Context) : ViewGroup(context) {

    enum class DisplayMode {
        RECOMMEND,
        POPULAR,
        DYNAMIC_VIDEO,
        HISTORY,
        PERSONAL,
        SEARCH,
    }

    companion object {
        const val PAYLOAD_SELECTION = "payload_selection"
        private val SPRING_OUT = PathInterpolator(0.22f, 1f, 0.36f, 1f)
        private val widthCache = LruCache<String, Int>(600)

        private var cachedDarkSkeletonTheme: Boolean? = null
        private var cachedSkeletonDrawable: GradientDrawable? = null

        private var cachedCardSurfaceKey: Int = -1
        private var cachedCardSurfaceDrawable: GradientDrawable? = null

        private fun getCardSurfaceDrawable(dark: Boolean, darkGlassOverride: Boolean): GradientDrawable {
            val key = (if (dark) 1 else 0) or (if (darkGlassOverride) 2 else 0)
            val existing = cachedCardSurfaceDrawable
            if (existing != null && cachedCardSurfaceKey == key) return existing
            val fillRole = if (darkGlassOverride) ColorRole.ControlFill else ColorRole.Surface
            val borderRole = if (darkGlassOverride) ColorRole.PlayerMenuBorder else ColorRole.CardBorder
            val d = GradientDrawable().apply {
                cornerRadius = BvTheme.dpF(BvTheme.Radius.COVER)
                setColor(BvTheme.color(fillRole, dark = dark))
                setStroke(1, BvTheme.color(borderRole, dark = dark))
            }
            cachedCardSurfaceKey = key
            cachedCardSurfaceDrawable = d
            return d
        }

        private var cachedScrimW = 0
        private var cachedScrimH = 0
        private var cachedScrimR = 0f
        private var cachedScrimColor = 0
        private var cachedScrimDrawable: BitmapDrawable? = null

        private fun getSkeletonDrawable(): GradientDrawable {
            val dark = BvTheme.isDark
            val existing = cachedSkeletonDrawable
            if (existing != null && cachedDarkSkeletonTheme == dark) return existing
            val d = GradientDrawable().apply {
                setColor(BvTheme.color(ColorRole.Skeleton))
                cornerRadius = 0f
            }
            cachedSkeletonDrawable = d
            cachedDarkSkeletonTheme = dark
            return d
        }

        private fun getSoftCoverScrimDrawable(
            res: android.content.res.Resources,
            widthPx: Int,
            heightPx: Int,
            bottomRadiusPx: Float,
            scrimColor: Int,
        ): BitmapDrawable {
            val w = widthPx.coerceAtLeast(16)
            val h = heightPx.coerceAtLeast(16)
            val existing = cachedScrimDrawable
            if (existing != null &&
                cachedScrimW == w &&
                cachedScrimH == h &&
                cachedScrimR == bottomRadiusPx &&
                cachedScrimColor == scrimColor
            ) {
                return existing
            }
            val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bmp)
            val path = Path()
            val rect = RectF(0f, 0f, w.toFloat(), h.toFloat())
            val radii = floatArrayOf(0f, 0f, 0f, 0f, bottomRadiusPx, bottomRadiusPx, bottomRadiusPx, bottomRadiusPx)
            path.addRoundRect(rect, radii, Path.Direction.CW)
            canvas.clipPath(path)

            val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            val midScrimColor = androidx.core.graphics.ColorUtils.setAlphaComponent(
                scrimColor,
                kotlin.math.round(android.graphics.Color.alpha(scrimColor) * 0.58f).toInt(),
            )
            paint.shader = LinearGradient(
                0f,
                0f,
                0f,
                h.toFloat(),
                intArrayOf(0x00000000, midScrimColor, scrimColor),
                floatArrayOf(0f, 0.45f, 1f),
                Shader.TileMode.CLAMP,
            )
            canvas.drawRect(rect, paint)
            cachedScrimW = w
            cachedScrimH = h
            cachedScrimR = bottomRadiusPx
            cachedScrimColor = scrimColor
            val drawable = BitmapDrawable(res, bmp)
            cachedScrimDrawable = drawable
            return drawable
        }

        private fun measureSingleLineWidth(view: TextView, text: String, maxW: Int): Int {
            if (text.isEmpty() || maxW <= 0) return 0
            val key = "${view.textSize.toInt()}|${view.typeface?.style ?: 0}|$text"
            widthCache.get(key)?.let { return it.coerceAtMost(maxW) }
            val w = kotlin.math.ceil(view.paint.measureText(text)).toInt()
            widthCache.put(key, w)
            return w.coerceAtMost(maxW)
        }
    }

    private val coverView = ImageView(context)
    private val coverSelectionRing = View(context)
    private val scrimView = ImageView(context)
    private val hotBadgeBg = LinearLayout(context)
    private val hotBadgeIcon = BvComponents.createIconView(context, R.drawable.ic_bili_hot_12, 11, ColorRole.OnMedia)
    private val hotBadgeText = TextView(context)
    private val topLeftPill = TextView(context)

    private val playIcon = BvComponents.createIconView(context, R.drawable.ic_bili_play_14, 14, ColorRole.CoverStatForeground)
    private val playLabel = TextView(context)
    private val danmakuIcon = BvComponents.createIconView(context, R.drawable.ic_bili_danmaku_14, 14, ColorRole.CoverStatForeground)
    private val danmakuLabel = TextView(context)
    private val watchedLabel = TextView(context)
    private val durationLabel = TextView(context)

    private val progressTrack = View(context)
    private val progressFill = View(context)

    private val removeButton = ImageView(context)
    private val selectionBadge = FrameLayout(context)
    private val selectionCheckIcon = BvComponents.createIconView(context, R.drawable.ic_check_16, 16, ColorRole.OnAccent)

    private val titleView = TextView(context)
    private val avatarInitialView = TextView(context)
    private val avatarView = ImageView(context)
    private val avatarRingView = View(context)
    private val badgeWrap = LinearLayout(context)
    private val badgeHotIcon = BvComponents.createIconView(context, R.drawable.ic_bili_hot_12, 12, ColorRole.RcmdBadgeText)
    private val badgeText = TextView(context)
    private val authorView = TextView(context)
    private val rightMetaView = TextView(context)

    private val skeletonTitleOne = View(context)
    private val skeletonTitleTwo = View(context)
    private val skeletonMeta = View(context)

    // Lazy long-press "不感兴趣" frosted overlay (inflated on demand)
    private var dislikeOverlay: BvGlassView? = null
    private var dislikeButton: LinearLayout? = null
    private var dislikeBtnIcon: ImageView? = null
    private var dislikeBtnText: TextView? = null
    private var dislikeAnimGen = 0
    var isNotInterestedOverlayVisible: Boolean = false
        private set

    var onNotInterestedOverlayWillShow: ((VideoCardView) -> Unit)? = null

    private var imageDisposable: BvImageDisposable? = null
    private var avatarDisposable: BvImageDisposable? = null
    private var boundKey: String = ""
    private var boundAvatarUrl: String = ""
    private var isSkeletonMode = false
    private var currentMode = DisplayMode.RECOMMEND
    private var currentItem: VideoCardItem? = null

    private var onClickItem: ((VideoCardItem) -> Unit)? = null
    private var onDislikeItem: ((VideoCardItem) -> Unit)? = null
    private var onRemoveItem: ((VideoCardItem) -> Unit)? = null
    private var onLongPressItem: ((VideoCardItem) -> Unit)? = null

    private var appliedThemeDark: Boolean? = null
    private var appliedCardStyle: Boolean? = null
    private var appliedDarkGlass: Boolean? = null
    private var darkGlassOverride = false
    private var appliedHasBadge = false
    private var appliedHasHotBadge = false
    private var appliedShowProgress = false
    private var targetCoverW = 0
    private var targetCoverH = 0
    private var watchProgress = -1f
    private var editMode = false
    private var itemSelected = false
    private var downYInCard = 0f
    private var lastTouchX = 0f
    private var lastTouchY = 0f
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
    private var pressedVisual = false

    private val blurSrcRect = Rect()
    private val blurDstRect = Rect()
    private val blurClipPath = android.graphics.Path()
    private val blurClipRect = RectF()
    private val coverPlaceholderRect = RectF()
        private val fastCoverPaint = Paint(Paint.FILTER_BITMAP_FLAG)
        private val fastSkeletonPaint = Paint().apply { style = Paint.Style.FILL }
        private val fastCardBgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }

        init {
            val initCard = BvPlaybackSettings.videoCardStyleEnabled
            setWillNotDraw(false)
            isClickable = true
            isFocusable = true
            clipToOutline = initCard
            outlineProvider = object : android.view.ViewOutlineProvider() {
                override fun getOutline(v: View, outline: android.graphics.Outline) {
                    outline.setRoundRect(0, 0, v.width, v.height, BvTheme.dpF(BvTheme.Radius.COVER))
                }
            }
            setupTouchHandling()

            coverView.scaleType = ImageView.ScaleType.CENTER_CROP
            coverView.clipToOutline = !initCard
            coverView.outlineProvider = object : android.view.ViewOutlineProvider() {
                override fun getOutline(v: View, outline: android.graphics.Outline) {
                    outline.setRoundRect(0, 0, v.width, v.height, BvTheme.dpF(BvTheme.Radius.COVER))
                }
            }
            addView(coverView)

        coverSelectionRing.visibility = GONE
        coverSelectionRing.isClickable = false
        coverSelectionRing.isFocusable = false
        addView(coverSelectionRing)

        scrimView.scaleType = ImageView.ScaleType.FIT_XY
        addView(scrimView)

        hotBadgeBg.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(5), 0, BvTheme.dp(5), 0)
            visibility = GONE
        }
        hotBadgeBg.addView(hotBadgeIcon, LinearLayout.LayoutParams(BvTheme.dp(11), BvTheme.dp(11)).apply {
            marginEnd = BvTheme.dp(2)
        })
        hotBadgeText.apply {
            text = "热门"
            maxLines = 1
            includeFontPadding = false
            gravity = Gravity.CENTER_VERTICAL
        }
        hotBadgeBg.addView(hotBadgeText)
        addView(hotBadgeBg)

        topLeftPill.apply {
            maxLines = 1
            gravity = Gravity.CENTER
            setPadding(BvTheme.dp(6), 0, BvTheme.dp(6), 0)
            includeFontPadding = false
            visibility = GONE
        }
        addView(topLeftPill)

        addView(playIcon)
        playLabel.apply {
            maxLines = 1
            includeFontPadding = false
        }
        addView(playLabel)

        addView(danmakuIcon)
        danmakuLabel.apply {
            maxLines = 1
            includeFontPadding = false
        }
        addView(danmakuLabel)

        watchedLabel.apply {
            maxLines = 1
            gravity = Gravity.START or Gravity.CENTER_VERTICAL
            includeFontPadding = false
            visibility = GONE
        }
        addView(watchedLabel)

        durationLabel.apply {
            maxLines = 1
            gravity = Gravity.CENTER
            includeFontPadding = false
        }
        addView(durationLabel)

        progressTrack.visibility = GONE
        progressFill.visibility = GONE
        addView(progressTrack)
        addView(progressFill)

        removeButton.apply {
            setImageResource(R.drawable.ic_close_16)
            scaleType = ImageView.ScaleType.CENTER_INSIDE
            setPadding(BvTheme.dp(9), BvTheme.dp(9), BvTheme.dp(9), BvTheme.dp(9))
            contentDescription = "从列表移除"
            visibility = GONE
            BvComponents.applyPressFeedback(this)
            setOnClickListener { currentItem?.let { onRemoveItem?.invoke(it) } }
        }
        addView(removeButton)

        selectionBadge.apply {
            visibility = GONE
            isClickable = false
            isFocusable = false
            addView(
                selectionCheckIcon,
                FrameLayout.LayoutParams(BvTheme.dp(16), BvTheme.dp(16), Gravity.CENTER),
            )
        }
        addView(selectionBadge)

        titleView.apply {
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
            includeFontPadding = false
        }
        addView(titleView)

        avatarInitialView.apply {
            gravity = Gravity.CENTER
            maxLines = 1
            includeFontPadding = false
            visibility = GONE
        }
        addView(avatarInitialView)

        avatarView.apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            visibility = GONE
        }
        addView(avatarView)

        avatarRingView.visibility = GONE
        addView(avatarRingView)

        badgeWrap.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(5), 0, BvTheme.dp(5), 0)
            visibility = GONE
        }
        badgeWrap.addView(badgeHotIcon, LinearLayout.LayoutParams(BvTheme.dp(12), BvTheme.dp(12)).apply {
            marginEnd = BvTheme.dp(2)
        })
        badgeText.apply {
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            includeFontPadding = false
            gravity = Gravity.CENTER_VERTICAL
        }
        badgeWrap.addView(badgeText)
        addView(badgeWrap)

        authorView.apply {
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            includeFontPadding = false
        }
        addView(authorView)

        rightMetaView.apply {
            maxLines = 1
            gravity = Gravity.END or Gravity.CENTER_VERTICAL
            includeFontPadding = false
            visibility = GONE
        }
        addView(rightMetaView)

        for (bar in arrayOf(skeletonTitleOne, skeletonTitleTwo, skeletonMeta)) {
            bar.visibility = GONE
            addView(bar)
        }

        applyThemeIfNeeded(force = true)
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun setupTouchHandling() {
        setOnTouchListener { _, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    lastTouchX = event.x
                    lastTouchY = event.y
                    downYInCard = event.y
                    if (!isNotInterestedOverlayVisible) {
                        setPressedVisual(true)
                    }
                }
                MotionEvent.ACTION_MOVE -> {
                    lastTouchX = event.x
                    lastTouchY = event.y
                    if (abs(event.y - downYInCard) > touchSlop) {
                        setPressedVisual(false)
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    setPressedVisual(false)
                }
            }
            false
        }
        setOnClickListener {
            if (isNotInterestedOverlayVisible) {
                dismissNotInterestedOverlay(animated = true)
                return@setOnClickListener
            }
            if (!isSkeletonMode) {
                currentItem?.let { onClickItem?.invoke(it) }
            }
        }
        setOnLongClickListener {
            val item = currentItem ?: return@setOnLongClickListener false
            if (isSkeletonMode || editMode || isNotInterestedOverlayVisible) {
                return@setOnLongClickListener false
            }
            val coverH = (width * 9f / 16f).toInt().coerceAtLeast(1)
            val inCover = lastTouchY <= coverH.toFloat()
            if (currentMode == DisplayMode.RECOMMEND && onDislikeItem != null && inCover) {
                setPressedVisual(false)
                performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
                onNotInterestedOverlayWillShow?.invoke(this)
                showDislikeOverlay(animated = true)
                true
            } else if (onLongPressItem != null) {
                setPressedVisual(false)
                performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
                playLongPressPulse()
                onLongPressItem?.invoke(item)
                true
            } else {
                false
            }
        }
    }

    private fun playLongPressPulse() {
        if (BvTheme.reduceMotion || !isAttachedToWindow) return
        animate().cancel()
        scaleX = 0.96f
        scaleY = 0.96f
        alpha = 0.92f
        animate()
            .scaleX(1f)
            .scaleY(1f)
            .alpha(1f)
            .setDuration(BvTheme.Motion.RELEASE_MS)
            .setInterpolator(SPRING_OUT)
            .start()
    }

    private fun setPressedVisual(pressed: Boolean) {
        if (pressedVisual == pressed) return
        pressedVisual = pressed
        if (BvTheme.reduceMotion) {
            scaleX = 1f
            scaleY = 1f
            alpha = if (pressed) 0.88f else 1f
            return
        }
        animate().cancel()
        if (pressed) {
            animate()
                .scaleX(0.982f)
                .scaleY(0.982f)
                .alpha(0.88f)
                .setDuration(BvTheme.Motion.PRESS_MS)
                .start()
        } else {
            animate()
                .scaleX(1f)
                .scaleY(1f)
                .alpha(1f)
                .setDuration(BvTheme.Motion.RELEASE_MS)
                .start()
        }
    }

    fun setExpectedCoverSize(coverWidthPx: Int, coverHeightPx: Int) {
        if (targetCoverW != coverWidthPx || targetCoverH != coverHeightPx) {
            targetCoverW = coverWidthPx
            targetCoverH = coverHeightPx
        }
    }

    fun bind(item: VideoCardItem, onClick: (VideoCardItem) -> Unit) {
        bind(item = item, mode = DisplayMode.RECOMMEND, onClick = onClick)
    }

    fun bind(
        item: VideoCardItem,
        mode: DisplayMode = DisplayMode.RECOMMEND,
        datePillText: String = "",
        progressFraction: Float = -1f,
        pubTimeText: String = "",
        editing: Boolean = false,
        selected: Boolean = false,
        onClick: (VideoCardItem) -> Unit,
        onDislike: ((VideoCardItem) -> Unit)? = null,
        onRemove: ((VideoCardItem) -> Unit)? = null,
        onLongPress: ((VideoCardItem) -> Unit)? = null,
    ) {
        val wasSkeleton = isSkeletonMode
        val prevBvid = currentItem?.bvid
        isSkeletonMode = false
        currentMode = mode
        currentItem = item
        onClickItem = onClick
        onDislikeItem = onDislike
        onRemoveItem = onRemove
        onLongPressItem = onLongPress
        watchProgress = progressFraction
        editMode = editing
        itemSelected = selected
        if (prevBvid.isNullOrEmpty() || prevBvid != item.bvid || editing) {
            dismissNotInterestedOverlay(animated = false)
        }

        skeletonTitleOne.visibility = GONE
        skeletonTitleTwo.visibility = GONE
        skeletonMeta.visibility = GONE

        val wDecode = if (targetCoverW > 0) targetCoverW else BvTheme.dp(240)
        val hDecode = if (targetCoverH > 0) targetCoverH else (wDecode * 9f / 16f).toInt()
        val key = "${item.bvid}|${item.coverUrl}|$wDecode"
        if (boundKey != key || wasSkeleton) {
            imageDisposable?.dispose()
            coverView.animate().cancel()
            coverView.alpha = 1f
            boundKey = key
            imageDisposable = BvImageLoader.loadCover(
                imageView = coverView,
                rawUrl = item.coverUrl,
                widthPx = wDecode,
                heightPx = hDecode,
                cornerRadiusPx = 0f,
                placeholder = null,
            )
        }

        titleView.visibility = VISIBLE
        titleView.text = item.title

        val showProgress = progressFraction > 0f
        if (showProgress) {
            progressTrack.visibility = VISIBLE
            progressFill.visibility = VISIBLE
            if (item.durationSeconds > 0L) {
                val watchedSec = (item.durationSeconds * progressFraction.coerceIn(0f, 1f)).toLong()
                watchedLabel.text = "看到 ${BiliModels.formatDuration(watchedSec)}"
                watchedLabel.visibility = VISIBLE
            } else {
                watchedLabel.visibility = GONE
            }
            playIcon.visibility = GONE
            playLabel.visibility = GONE
            danmakuIcon.visibility = GONE
            danmakuLabel.visibility = GONE
        } else {
            progressTrack.visibility = GONE
            progressFill.visibility = GONE
            watchedLabel.visibility = GONE
            val hasPlay = item.viewCount > 0L
            val hasDm = item.danmakuCount > 0L || (hasPlay && item.danmakuCount >= 0L)
            playIcon.visibility = if (hasPlay) VISIBLE else GONE
            playLabel.visibility = if (hasPlay) VISIBLE else GONE
            playLabel.text = if (hasPlay) BvComponents.formatCount(item.viewCount) else ""
            danmakuLabel.text = if (hasDm) BvComponents.formatCount(item.danmakuCount) else ""
        }

        durationLabel.text = item.durationText
        durationLabel.visibility = if (item.durationSeconds > 0L && item.durationText.isNotBlank()) VISIBLE else GONE

        val isPopular = item.isPopular || BvPopularIndexCache.contains(item.bvid)
        val isLikeRcmd = item.rcmdReason.isNotBlank() &&
            (item.rcmdReasonType == 3 || item.rcmdReason.contains("点赞"))
        val hasStatus = datePillText.isNotBlank()
        val dynamicMode = mode == DisplayMode.DYNAMIC_VIDEO
        val isRec = mode == DisplayMode.RECOMMEND

        val wantHotCover = !hasStatus && isPopular &&
            (dynamicMode || (isRec && (item.isFollowed || isLikeRcmd)))
        hotBadgeBg.visibility = if (wantHotCover) VISIBLE else GONE

        if (hasStatus) {
            topLeftPill.visibility = VISIBLE
            topLeftPill.text = datePillText
        } else {
            topLeftPill.visibility = GONE
        }

        var showRcmdBadge = false
        var showRcmdHotIcon = false
        if (dynamicMode) {
            showRcmdBadge = false
            authorView.visibility = VISIBLE
            authorView.text = item.authorName.ifBlank { "未知作者" }
            val resolvedPub = pubTimeText.ifBlank {
                if (item.pubDateSec > 0L) BvComponents.formatPublishTime(item.pubDateSec, item.publishedAtText)
                else item.publishedAtText
            }
            if (resolvedPub.isNotBlank()) {
                rightMetaView.visibility = VISIBLE
                rightMetaView.text = resolvedPub
            } else {
                rightMetaView.visibility = GONE
            }
        } else if (isRec) {
            rightMetaView.visibility = GONE
            when {
                isLikeRcmd -> {
                    showRcmdBadge = true
                    badgeText.text = item.rcmdReason
                    authorView.visibility = GONE
                }
                item.isFollowed -> {
                    showRcmdBadge = true
                    badgeText.text = "已关注"
                    authorView.visibility = VISIBLE
                    authorView.text = item.authorName.ifBlank { "未知作者" }
                }
                isPopular -> {
                    showRcmdBadge = true
                    showRcmdHotIcon = true
                    badgeText.text = "热门"
                    authorView.visibility = VISIBLE
                    authorView.text = item.authorName.ifBlank { "未知作者" }
                }
                item.rcmdReason.isNotBlank() -> {
                    showRcmdBadge = true
                    badgeText.text = item.rcmdReason
                    authorView.visibility = VISIBLE
                    authorView.text = item.authorName.ifBlank { "未知作者" }
                }
                else -> {
                    showRcmdBadge = false
                    authorView.visibility = VISIBLE
                    authorView.text = item.authorName.ifBlank { "未知作者" }
                }
            }
        } else {
            rightMetaView.visibility = GONE
            authorView.visibility = VISIBLE
            authorView.text = item.authorName.ifBlank { "未知作者" }
            if (item.rcmdReason.isNotBlank() && item.rcmdReason != "热门") {
                showRcmdBadge = true
                badgeText.text = item.rcmdReason
            }
        }

        badgeWrap.visibility = if (showRcmdBadge) VISIBLE else GONE
        badgeHotIcon.visibility = if (showRcmdBadge && showRcmdHotIcon) VISIBLE else GONE

        if (dynamicMode) {
            val initial = item.authorName.trim().firstOrNull()?.toString() ?: "UP"
            avatarInitialView.text = initial
            avatarInitialView.visibility = VISIBLE
            avatarView.visibility = VISIBLE
            avatarRingView.visibility = VISIBLE
            val nextAvatar = item.authorFace
            if (nextAvatar != boundAvatarUrl || wasSkeleton) {
                avatarDisposable?.dispose()
                boundAvatarUrl = nextAvatar
                if (nextAvatar.isNotBlank()) {
                    avatarDisposable = BvImageLoader.loadAvatar(avatarView, nextAvatar)
                } else {
                    avatarView.setImageDrawable(null)
                }
            }
        } else {
            avatarDisposable?.dispose()
            boundAvatarUrl = ""
            avatarInitialView.visibility = GONE
            avatarView.visibility = GONE
            avatarRingView.visibility = GONE
        }

        val showScrim = showProgress || playIcon.visibility == VISIBLE || durationLabel.visibility == VISIBLE
        scrimView.visibility = if (showScrim) VISIBLE else GONE

        removeButton.visibility = if (onRemove != null && !editing) VISIBLE else GONE
        applySelectionStateVisual(editing = editing, selected = selected, animated = false)

        applyThemeIfNeeded(
            force = wasSkeleton,
            hasBadge = showRcmdBadge,
            hasHotBadge = wantHotCover,
            showProgress = showProgress,
        )
        updateSelectionAppearance()
        if (width > 0 && height > 0 && !isLayoutRequested) {
            layoutChildrenForSize(width, height)
        }
    }

    fun updateSelectionState(editing: Boolean, selected: Boolean, animated: Boolean) {
        val wasEditing = editMode
        val wasSelected = itemSelected
        editMode = editing
        itemSelected = selected
        removeButton.visibility = if (onRemoveItem != null && !editing) VISIBLE else GONE
        updateSelectionAppearance()
        if (width > 0 && height > 0) {
            layoutChildrenForSize(width, height)
        }
        applySelectionStateVisual(
            editing = editing,
            selected = selected,
            animated = animated && (wasEditing != editing || wasSelected != selected),
        )
    }

    private fun applySelectionStateVisual(editing: Boolean, selected: Boolean, animated: Boolean) {
        selectionBadge.animate().cancel()
        selectionCheckIcon.animate().cancel()
        coverSelectionRing.animate().cancel()
        if (!animated || BvTheme.reduceMotion || !isAttachedToWindow) {
            selectionBadge.visibility = if (editing) VISIBLE else GONE
            selectionBadge.alpha = if (editing) 1f else 0f
            selectionBadge.scaleX = 1f
            selectionBadge.scaleY = 1f
            selectionCheckIcon.visibility = if (editing && selected) VISIBLE else GONE
            selectionCheckIcon.scaleX = 1f
            selectionCheckIcon.scaleY = 1f
            coverSelectionRing.visibility = if (editing && selected) VISIBLE else GONE
            coverSelectionRing.alpha = if (editing && selected) 1f else 0f
            return
        }
        if (editing) {
            if (selectionBadge.visibility != VISIBLE) {
                selectionBadge.visibility = VISIBLE
                selectionBadge.alpha = 0f
                selectionBadge.scaleX = 0.72f
                selectionBadge.scaleY = 0.72f
            }
            selectionBadge.animate()
                .alpha(1f)
                .scaleX(1f)
                .scaleY(1f)
                .setDuration(BvTheme.Motion.RELEASE_MS)
                .setInterpolator(SPRING_OUT)
                .start()
            if (selected) {
                if (selectionCheckIcon.visibility != VISIBLE) {
                    selectionCheckIcon.visibility = VISIBLE
                    selectionCheckIcon.scaleX = 0.6f
                    selectionCheckIcon.scaleY = 0.6f
                }
                selectionCheckIcon.animate().scaleX(1f).scaleY(1f).setDuration(BvTheme.Motion.RELEASE_MS).setInterpolator(SPRING_OUT).start()
                if (coverSelectionRing.visibility != VISIBLE) {
                    coverSelectionRing.visibility = VISIBLE
                    coverSelectionRing.alpha = 0f
                }
                coverSelectionRing.animate().alpha(1f).setDuration(BvTheme.Motion.RELEASE_MS).start()
            } else {
                selectionCheckIcon.visibility = GONE
                if (coverSelectionRing.visibility == VISIBLE) {
                    coverSelectionRing.animate().alpha(0f).setDuration(BvTheme.Motion.PRESS_MS).withEndAction {
                        if (!itemSelected || !editMode) coverSelectionRing.visibility = GONE
                    }.start()
                }
            }
        } else {
            if (selectionBadge.visibility == VISIBLE) {
                selectionBadge.animate().alpha(0f).scaleX(0.78f).scaleY(0.78f).setDuration(BvTheme.Motion.PRESS_MS).withEndAction {
                    if (!editMode) selectionBadge.visibility = GONE
                }.start()
            }
            selectionCheckIcon.visibility = GONE
            if (coverSelectionRing.visibility == VISIBLE) {
                coverSelectionRing.animate().alpha(0f).setDuration(BvTheme.Motion.PRESS_MS).withEndAction {
                    if (!editMode || !itemSelected) coverSelectionRing.visibility = GONE
                }.start()
            }
        }
    }

    fun bindSkeleton() {
        val changed = !isSkeletonMode
        isSkeletonMode = true
        currentItem = null
        boundKey = ""
        boundAvatarUrl = ""
        imageDisposable?.dispose()
        avatarDisposable?.dispose()
        dismissNotInterestedOverlay(animated = false)

        coverView.animate().cancel()
        coverView.alpha = 1f
        coverView.setImageDrawable(getSkeletonDrawable())
        coverSelectionRing.visibility = GONE
        scrimView.visibility = GONE
        hotBadgeBg.visibility = GONE
        topLeftPill.visibility = GONE
        playIcon.visibility = GONE
        playLabel.visibility = GONE
        danmakuIcon.visibility = GONE
        danmakuLabel.visibility = GONE
        watchedLabel.visibility = GONE
        durationLabel.visibility = GONE
        progressTrack.visibility = GONE
        progressFill.visibility = GONE
        removeButton.visibility = GONE
        selectionBadge.visibility = GONE
        avatarInitialView.visibility = GONE
        avatarView.visibility = GONE
        avatarRingView.visibility = GONE
        badgeWrap.visibility = GONE
        rightMetaView.visibility = GONE
        titleView.visibility = GONE
        authorView.visibility = GONE

        skeletonTitleOne.visibility = VISIBLE
        skeletonTitleTwo.visibility = VISIBLE
        skeletonMeta.visibility = VISIBLE

        if (changed) {
            applyThemeIfNeeded(force = true, hasBadge = false, hasHotBadge = false, showProgress = false)
            if (width > 0 && height > 0) layoutChildrenForSize(width, height)
        }
    }

    fun setDarkGlassOverride(enabled: Boolean) {
        if (darkGlassOverride == enabled) return
        darkGlassOverride = enabled
        applyTheme()
    }

    fun applyTheme() {
        applyThemeIfNeeded(
            force = true,
            hasBadge = appliedHasBadge,
            hasHotBadge = appliedHasHotBadge,
            showProgress = appliedShowProgress,
        )
    }

    fun syncThemeIfNeeded() {
        applyThemeIfNeeded(
            force = false,
            hasBadge = appliedHasBadge,
            hasHotBadge = appliedHasHotBadge,
            showProgress = appliedShowProgress,
        )
    }

    private fun applyThemeIfNeeded(
        force: Boolean = false,
        hasBadge: Boolean = appliedHasBadge,
        hasHotBadge: Boolean = appliedHasHotBadge,
        showProgress: Boolean = appliedShowProgress,
    ) {
        val dark = BvTheme.isDark || darkGlassOverride
        val cardStyle = BvPlaybackSettings.videoCardStyleEnabled
        val globalChanged = force ||
            appliedThemeDark != dark ||
            appliedCardStyle != cardStyle ||
            appliedDarkGlass != darkGlassOverride ||
            isSkeletonMode
        val progressChanged = globalChanged || appliedShowProgress != showProgress
        val hotChanged = (globalChanged && hasHotBadge) || (hasHotBadge && !appliedHasHotBadge)
        val badgeChanged = (globalChanged && hasBadge) || (hasBadge && !appliedHasBadge)
        if (!globalChanged && !progressChanged && !hotChanged && !badgeChanged) {
            appliedHasBadge = hasBadge
            appliedHasHotBadge = hasHotBadge
            return
        }
        val cardStyleChanged = appliedCardStyle != cardStyle
        appliedThemeDark = dark
        appliedCardStyle = cardStyle
        appliedDarkGlass = darkGlassOverride
        appliedHasBadge = hasBadge
        appliedHasHotBadge = hasHotBadge
        appliedShowProgress = showProgress

        if (globalChanged) {
            background = if (cardStyle) getCardSurfaceDrawable(dark, darkGlassOverride) else null
            if (clipToOutline != cardStyle) {
                clipToOutline = cardStyle
                invalidateOutline()
            }
            if (coverView.clipToOutline == cardStyle) {
                coverView.clipToOutline = !cardStyle
                coverView.invalidateOutline()
            }
            if (cardStyleChanged) {
                requestLayout()
                invalidate()
            }

            if (isSkeletonMode) {
                coverView.setImageDrawable(
                    if (dark && !BvTheme.isDark) BvComponents.roundedBg(ColorRole.Skeleton, 0f, darkOverride = true)
                    else getSkeletonDrawable(),
                )
                val skelBg = BvComponents.roundedBg(ColorRole.Skeleton, BvTheme.Radius.MICRO, darkOverride = darkGlassOverride)
                skeletonTitleOne.background = skelBg
                skeletonTitleTwo.background = BvComponents.roundedBg(ColorRole.Skeleton, BvTheme.Radius.MICRO, darkOverride = darkGlassOverride)
                skeletonMeta.background = BvComponents.roundedBg(ColorRole.Skeleton, BvTheme.Radius.MICRO, darkOverride = darkGlassOverride)
                return
            }

            BvTheme.applyText(titleView, TextRole.CardTitle, ColorRole.TextPrimary, darkOverride = darkGlassOverride)
            BvTheme.applyText(playLabel, TextRole.Micro, ColorRole.CoverStatForeground, monospacedDigits = true, darkOverride = darkGlassOverride)
            BvTheme.applyText(danmakuLabel, TextRole.Micro, ColorRole.CoverStatForeground, monospacedDigits = true, darkOverride = darkGlassOverride)
            BvTheme.applyText(watchedLabel, TextRole.Badge, ColorRole.OnMedia, darkOverride = darkGlassOverride)
            BvTheme.applyText(authorView, TextRole.Meta, ColorRole.TextTertiary, darkOverride = darkGlassOverride)
            BvTheme.applyText(rightMetaView, TextRole.Meta, ColorRole.TextTertiary, monospacedDigits = true, darkOverride = darkGlassOverride)
            BvTheme.applyText(topLeftPill, TextRole.Micro, ColorRole.OnMedia, monospacedDigits = true, darkOverride = darkGlassOverride)
            topLeftPill.background = BvComponents.roundedBg(ColorRole.MediaScrim, BvTheme.Radius.BADGE, darkOverride = darkGlassOverride)

            BvTheme.applyText(avatarInitialView, TextRole.Micro, ColorRole.TextSecondary, darkOverride = darkGlassOverride)
            avatarInitialView.background = BvComponents.roundedBg(ColorRole.ControlFill, 9f, darkOverride = darkGlassOverride)
            avatarRingView.background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(0)
                setStroke(1, BvTheme.color(ColorRole.CardBorder, dark = dark))
            }

            BvComponents.tintIcon(playIcon, ColorRole.CoverStatForeground, darkOverride = darkGlassOverride)
            BvComponents.tintIcon(danmakuIcon, ColorRole.CoverStatForeground, darkOverride = darkGlassOverride)

            removeButton.background = BvComponents.roundedBg(ColorRole.MediaScrim, 17f, darkOverride = darkGlassOverride)
            removeButton.colorFilter = PorterDuffColorFilter(BvTheme.color(ColorRole.OnMedia, dark = dark), PorterDuff.Mode.SRC_IN)

            progressTrack.background = BvComponents.roundedBg(ColorRole.MediaScrim, BvTheme.Radius.MICRO * 0.5f, darkOverride = darkGlassOverride)
            progressFill.background = BvComponents.roundedBg(ColorRole.Accent, BvTheme.Radius.MICRO * 0.5f, darkOverride = darkGlassOverride)

            updateSelectionAppearance()
            updateDislikeOverlayTheme()
        }

        if (progressChanged) {
            if (showProgress) {
                BvTheme.applyText(durationLabel, TextRole.Micro, ColorRole.OnMedia, monospacedDigits = true, darkOverride = darkGlassOverride)
                durationLabel.background = BvComponents.roundedBg(ColorRole.CoverStatScrim, BvTheme.Radius.BADGE, darkOverride = darkGlassOverride)
                durationLabel.setPadding(BvTheme.dp(6), 0, BvTheme.dp(6), 0)
            } else {
                BvTheme.applyText(durationLabel, TextRole.Micro, ColorRole.CoverStatForeground, monospacedDigits = true, darkOverride = darkGlassOverride)
                durationLabel.background = null
                durationLabel.setPadding(0, 0, 0, 0)
            }
        }

        if (hotChanged) {
            BvTheme.applyText(hotBadgeText, TextRole.Badge, ColorRole.OnMedia, darkOverride = darkGlassOverride)
            hotBadgeBg.background = BvComponents.roundedBg(ColorRole.PopularBadgeFill, BvTheme.Radius.MICRO, darkOverride = darkGlassOverride)
        }

        if (badgeChanged) {
            BvTheme.applyText(badgeText, TextRole.Badge, ColorRole.RcmdBadgeText, darkOverride = darkGlassOverride)
            badgeWrap.background = BvComponents.roundedBg(ColorRole.RcmdBadgeBg, BvTheme.Radius.MICRO, darkOverride = darkGlassOverride)
            BvComponents.tintIcon(badgeHotIcon, ColorRole.RcmdBadgeText, darkOverride = darkGlassOverride)
        }
    }

    private fun updateSelectionAppearance() {
        if (!editMode || isSkeletonMode) {
            coverSelectionRing.visibility = GONE
            return
        }
        if (itemSelected) {
            selectionBadge.background = BvComponents.roundedBgColor(
                BvTheme.color(ColorRole.Accent),
                13f,
                BvTheme.color(ColorRole.OnAccent),
                strokeDp = 1,
            ).apply {
                setStroke((BvTheme.dpF(1.5f)).toInt().coerceAtLeast(1), BvTheme.color(ColorRole.OnAccent))
            }
            BvComponents.tintIcon(selectionCheckIcon, ColorRole.OnAccent)
            selectionCheckIcon.visibility = VISIBLE
            coverSelectionRing.background = GradientDrawable().apply {
                setColor(0)
                cornerRadius = BvTheme.dpF(BvTheme.Radius.COVER)
                setStroke(BvTheme.dp(2), BvTheme.color(ColorRole.Accent))
            }
            coverSelectionRing.visibility = VISIBLE
        } else {
            val border = androidx.core.graphics.ColorUtils.setAlphaComponent(BvTheme.color(ColorRole.OnMedia), 217)
            selectionBadge.background = GradientDrawable().apply {
                setColor(BvTheme.color(ColorRole.MediaScrim))
                cornerRadius = BvTheme.dpF(13f)
                setStroke((BvTheme.dpF(1.5f)).toInt().coerceAtLeast(1), border)
            }
            selectionCheckIcon.visibility = GONE
            coverSelectionRing.visibility = GONE
        }
    }

    private fun ensureDislikeOverlayCreated(): BvGlassView {
        dislikeOverlay?.let { return it }
        val glass = BvGlassView(
            context = context,
            radiusDp = BvTheme.Radius.COVER,
            tintRole = ColorRole.MediaScrim,
            opaqueFallbackRole = ColorRole.MediaScrim,
            borderRole = ColorRole.MediaScrim,
            blurRadiusPx = 10,
        )
        val btn = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            minimumWidth = BvTheme.dp(104)
            setPadding(BvTheme.dp(14), 0, BvTheme.dp(14), 0)
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                val target = currentItem
                dismissNotInterestedOverlay(animated = false)
                if (target != null) onDislikeItem?.invoke(target)
            }
        }
        val icon = BvComponents.createIconView(context, R.drawable.ic_close_16, 16, ColorRole.OnMedia)
        val label = TextView(context).apply {
            text = "不感兴趣"
            maxLines = 1
        }
        btn.addView(icon, LinearLayout.LayoutParams(BvTheme.dp(16), BvTheme.dp(16)).apply {
            marginEnd = BvTheme.dp(6)
        })
        btn.addView(label)
        glass.addView(btn, FrameLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(34), Gravity.CENTER))
        glass.setOnClickListener { dismissNotInterestedOverlay(animated = true) }
        addView(glass)
        dislikeOverlay = glass
        dislikeButton = btn
        dislikeBtnIcon = icon
        dislikeBtnText = label
        updateDislikeOverlayTheme()
        return glass
    }

    private fun updateDislikeOverlayTheme() {
        val btn = dislikeButton ?: return
        val icon = dislikeBtnIcon ?: return
        val label = dislikeBtnText ?: return
        val onMedia = BvTheme.color(ColorRole.OnMedia)
        BvTheme.applyText(label, TextRole.Button, ColorRole.OnMedia)
        BvComponents.tintIcon(icon, ColorRole.OnMedia)
        btn.background = BvComponents.roundedBgColor(
            fillColor = androidx.core.graphics.ColorUtils.setAlphaComponent(onMedia, 51),
            radiusDp = 17f,
            strokeColor = androidx.core.graphics.ColorUtils.setAlphaComponent(onMedia, 92),
            strokeDp = 1,
        )
    }

    private fun showDislikeOverlay(animated: Boolean) {
        val overlay = ensureDislikeOverlayCreated()
        updateDislikeOverlayTheme()
        dislikeAnimGen++
        isNotInterestedOverlayVisible = true
        val coverH = (width * 9f / 16f).toInt().coerceAtLeast(1)
        overlay.measure(
            MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(coverH, MeasureSpec.EXACTLY),
        )
        overlay.layout(0, 0, width, coverH)
        overlay.visibility = VISIBLE
        val btn = dislikeButton
        if (animated && !BvTheme.reduceMotion) {
            overlay.alpha = 0f
            btn?.scaleX = 0.90f
            btn?.scaleY = 0.90f
            overlay.animate().alpha(1f).setDuration(BvTheme.Motion.FADE_MS).start()
            btn?.animate()?.scaleX(1f)?.scaleY(1f)?.setDuration(BvTheme.Motion.FADE_MS)?.start()
        } else {
            overlay.alpha = 1f
            btn?.scaleX = 1f
            btn?.scaleY = 1f
        }
    }

    fun dismissNotInterestedOverlay(animated: Boolean = true) {
        val overlay = dislikeOverlay
        isNotInterestedOverlayVisible = false
        val gen = ++dislikeAnimGen
        if (overlay == null || overlay.visibility != VISIBLE) {
            overlay?.visibility = GONE
            return
        }
        val btn = dislikeButton
        if (animated && !BvTheme.reduceMotion && isAttachedToWindow) {
            overlay.animate()
                .alpha(0f)
                .setDuration(BvTheme.Motion.PRESS_MS)
                .withEndAction {
                    if (dislikeAnimGen == gen && !isNotInterestedOverlayVisible) {
                        overlay.visibility = GONE
                        btn?.scaleX = 1f
                        btn?.scaleY = 1f
                    }
                }
                .start()
            btn?.animate()?.scaleX(0.94f)?.scaleY(0.94f)?.setDuration(BvTheme.Motion.PRESS_MS)?.start()
        } else {
            overlay.animate().cancel()
            btn?.animate()?.cancel()
            overlay.alpha = 0f
            overlay.visibility = GONE
            btn?.scaleX = 1f
            btn?.scaleY = 1f
        }
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = MeasureSpec.getSize(widthMeasureSpec).coerceAtLeast(1)
        val coverH = (w * 9f / 16f).toInt().coerceAtLeast(1)
        val footerDp = if (BvPlaybackSettings.videoCardStyleEnabled) 74 else 70
        val totalH = coverH + BvTheme.dp(footerDp)
        setMeasuredDimension(w, totalH)
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        val w = r - l
        val h = b - t
        if (w <= 0 || h <= 0) return
        layoutChildrenForSize(w, h)
    }

    private fun layoutChildrenForSize(w: Int, totalH: Int) {
        val cardStyle = BvPlaybackSettings.videoCardStyleEnabled
        val coverH = (w * 9f / 16f).toInt().coerceAtLeast(1)
        val scrimH = BvTheme.dp(34).coerceAtMost(coverH)
        coverView.layout(0, 0, w, coverH)
        if (coverSelectionRing.visibility == VISIBLE) {
            coverSelectionRing.layout(0, 0, w, if (cardStyle) totalH else coverH)
        }

        if (scrimView.visibility == VISIBLE) {
            val scrimDrawable = getSoftCoverScrimDrawable(
                res = resources,
                widthPx = w,
                heightPx = scrimH,
                bottomRadiusPx = if (cardStyle) 0f else BvTheme.dpF(BvTheme.Radius.COVER),
                scrimColor = BvTheme.color(ColorRole.CoverStatScrim),
            )
            if (scrimView.drawable !== scrimDrawable) {
                scrimView.setImageDrawable(scrimDrawable)
            }
            scrimView.layout(0, coverH - scrimH, w, coverH)
        }

        if (hotBadgeBg.visibility == VISIBLE) {
            hotBadgeBg.measure(
                MeasureSpec.makeMeasureSpec(w, MeasureSpec.AT_MOST),
                MeasureSpec.makeMeasureSpec(BvTheme.dp(18), MeasureSpec.EXACTLY),
            )
            hotBadgeBg.layout(
                BvTheme.dp(6),
                BvTheme.dp(6),
                BvTheme.dp(6) + hotBadgeBg.measuredWidth,
                BvTheme.dp(6) + BvTheme.dp(18),
            )
        }
        if (topLeftPill.visibility == VISIBLE) {
            val pillH = BvTheme.dp(19)
            topLeftPill.measure(
                MeasureSpec.makeMeasureSpec(w - BvTheme.dp(12), MeasureSpec.AT_MOST),
                MeasureSpec.makeMeasureSpec(pillH, MeasureSpec.EXACTLY),
            )
            val pw = topLeftPill.measuredWidth.coerceAtLeast(BvTheme.dp(40))
            topLeftPill.layout(BvTheme.dp(6), BvTheme.dp(6), BvTheme.dp(6) + pw, BvTheme.dp(6) + pillH)
        }
        if (removeButton.visibility == VISIBLE) {
            val btnPx = BvTheme.dp(34)
            removeButton.layout(w - BvTheme.dp(6) - btnPx, BvTheme.dp(6), w - BvTheme.dp(6), BvTheme.dp(6) + btnPx)
        }
        if (selectionBadge.visibility == VISIBLE) {
            val selPx = BvTheme.dp(26)
            selectionBadge.measure(
                MeasureSpec.makeMeasureSpec(selPx, MeasureSpec.EXACTLY),
                MeasureSpec.makeMeasureSpec(selPx, MeasureSpec.EXACTLY),
            )
            selectionBadge.layout(w - BvTheme.dp(8) - selPx, BvTheme.dp(8), w - BvTheme.dp(8), BvTheme.dp(8) + selPx)
        }

        var durLeft = w - BvTheme.dp(7)
        if (durationLabel.visibility == VISIBLE) {
            val durH = BvTheme.dp(19)
            val textW = measureSingleLineWidth(durationLabel, durationLabel.text?.toString() ?: "", w / 2)
            val durW = if (appliedShowProgress) {
                (textW + BvTheme.dp(12)).coerceAtLeast(BvTheme.dp(40))
            } else {
                textW.coerceAtLeast(BvTheme.dp(30))
            }
            val right = w - BvTheme.dp(6)
            val top = coverH - BvTheme.dp(6) - durH
            durationLabel.layout(right - durW, top, right, top + durH)
            durLeft = right - durW
        }

        if (watchedLabel.visibility == VISIBLE) {
            val wH = BvTheme.dp(14)
            val wTop = coverH - BvTheme.dp(6) - wH
            val maxX = if (durationLabel.visibility == VISIBLE) durLeft - BvTheme.dp(8) else w - BvTheme.dp(8)
            if (maxX > BvTheme.dp(8)) {
                watchedLabel.layout(BvTheme.dp(8), wTop, maxX, wTop + wH)
            }
        }

        if (playIcon.visibility == VISIBLE || (danmakuLabel.text?.isNotEmpty() == true && !appliedShowProgress && !isSkeletonMode)) {
            val compactCover = w < BvTheme.dp(190)
            val durGap = BvTheme.dp(if (compactCover) 5 else 6)
            val rightEdge = if (durationLabel.visibility == VISIBLE) durLeft - durGap else w - BvTheme.dp(7)
            var x = BvTheme.dp(if (compactCover) 6 else 7)
            val iconPx = BvTheme.dp(14)
            val iconStep = BvTheme.dp(if (compactCover) 16 else 17)
            val statGap = BvTheme.dp(if (compactCover) 6 else 9)
            val centerY = (coverH - BvTheme.dp(14)).coerceAtLeast(BvTheme.dp(10))
            val lblH = BvTheme.dp(15)

            if (playIcon.visibility == VISIBLE && x + iconStep + BvTheme.dp(16) <= rightEdge) {
                val playW = measureSingleLineWidth(playLabel, playLabel.text?.toString() ?: "", rightEdge - (x + iconStep))
                playIcon.layout(x, centerY - iconPx / 2, x + iconPx, centerY + iconPx / 2)
                playLabel.layout(x + iconStep, centerY - lblH / 2, x + iconStep + playW, centerY + lblH / 2)
                x += iconStep + playW + statGap
            } else {
                playIcon.visibility = GONE
                playLabel.visibility = GONE
            }

            val dmStr = danmakuLabel.text?.toString() ?: ""
            if (!appliedShowProgress && !isSkeletonMode && dmStr.isNotEmpty()) {
                val dmW = measureSingleLineWidth(danmakuLabel, dmStr, w / 2)
                val remDmW = rightEdge - (x + iconStep)
                if (dmW > 0 && remDmW >= dmW - 1) {
                    danmakuIcon.visibility = VISIBLE
                    danmakuLabel.visibility = VISIBLE
                    danmakuIcon.layout(x, centerY - iconPx / 2, x + iconPx, centerY + iconPx / 2)
                    danmakuLabel.layout(x + iconStep, centerY - lblH / 2, x + iconStep + dmW, centerY + lblH / 2)
                } else {
                    danmakuIcon.visibility = GONE
                    danmakuLabel.visibility = GONE
                }
            } else {
                danmakuIcon.visibility = GONE
                danmakuLabel.visibility = GONE
            }
        }

        if (progressTrack.visibility == VISIBLE) {
            val barH = BvTheme.dp(3)
            val trackW = (w - BvTheme.dp(8)).coerceAtLeast(0)
            val trackTop = coverH - BvTheme.dp(5)
            progressTrack.layout(BvTheme.dp(4), trackTop, BvTheme.dp(4) + trackW, trackTop + barH)
            val fillW = (trackW * watchProgress.coerceIn(0f, 1f)).toInt()
            progressFill.layout(BvTheme.dp(4), trackTop, BvTheme.dp(4) + fillW, trackTop + barH)
        }

        val padH = BvTheme.dp(if (cardStyle) 8 else 2)
        val contentW = (w - padH * 2).coerceAtLeast(1)
        if (isSkeletonMode) {
            val s1Top = coverH + BvTheme.dp(if (cardStyle) 9 else 8)
            skeletonTitleOne.layout(padH, s1Top, padH + (contentW * 0.84f).toInt(), s1Top + BvTheme.dp(14))
            val s2Top = coverH + BvTheme.dp(if (cardStyle) 28 else 26)
            skeletonTitleTwo.layout(padH, s2Top, padH + (contentW * 0.58f).toInt(), s2Top + BvTheme.dp(14))
            val sMetaTop = coverH + BvTheme.dp(if (cardStyle) 50 else 48)
            skeletonMeta.layout(padH, sMetaTop, padH + (contentW * 0.36f).toInt(), sMetaTop + BvTheme.dp(10))
            return
        }

        val titleTop = coverH + BvTheme.dp(if (cardStyle) 7 else 6)
        val titleMaxH = BvTheme.dp(38)
        titleView.measure(
            MeasureSpec.makeMeasureSpec(contentW, MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(titleMaxH, MeasureSpec.AT_MOST),
        )
        titleView.layout(padH, titleTop, padH + contentW, titleTop + titleView.measuredHeight.coerceAtMost(titleMaxH))

        val metaTop = coverH + BvTheme.dp(if (cardStyle) 48 else 46)
        val metaH = BvTheme.dp(18)
        var metaX = padH
        var rightLimit = w - padH

        if (rightMetaView.visibility == VISIBLE) {
            val rW = measureSingleLineWidth(rightMetaView, rightMetaView.text?.toString() ?: "", (contentW * 0.44f).toInt())
            rightMetaView.layout(rightLimit - rW, metaTop + BvTheme.dp(1), rightLimit, metaTop + BvTheme.dp(17))
            rightLimit = (rightLimit - rW - BvTheme.dp(6)).coerceAtLeast(padH)
        }

        if (avatarView.visibility == VISIBLE) {
            val avPx = BvTheme.dp(18)
            avatarInitialView.layout(metaX, metaTop, metaX + avPx, metaTop + avPx)
            avatarView.layout(metaX, metaTop, metaX + avPx, metaTop + avPx)
            avatarRingView.layout(metaX, metaTop, metaX + avPx, metaTop + avPx)
            metaX += avPx + BvTheme.dp(6)
        }

        if (badgeWrap.visibility == VISIBLE) {
            val maxAvail = (rightLimit - metaX).coerceAtLeast(0)
            badgeWrap.measure(
                MeasureSpec.makeMeasureSpec(maxAvail, MeasureSpec.AT_MOST),
                MeasureSpec.makeMeasureSpec(BvTheme.dp(16), MeasureSpec.EXACTLY),
            )
            val bW = badgeWrap.measuredWidth.coerceAtMost(maxAvail)
            val bTop = metaTop + BvTheme.dp(1)
            badgeWrap.layout(metaX, bTop, metaX + bW, bTop + BvTheme.dp(16))
            metaX += bW + BvTheme.dp(5)
        }

        if (authorView.visibility == VISIBLE && rightLimit > metaX) {
            authorView.measure(
                MeasureSpec.makeMeasureSpec(rightLimit - metaX, MeasureSpec.EXACTLY),
                MeasureSpec.makeMeasureSpec(BvTheme.dp(16), MeasureSpec.EXACTLY),
            )
            authorView.layout(metaX, metaTop + BvTheme.dp(1), rightLimit, metaTop + BvTheme.dp(17))
        }

        if (isNotInterestedOverlayVisible) {
            dislikeOverlay?.let { overlay ->
                overlay.measure(
                    MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY),
                    MeasureSpec.makeMeasureSpec(coverH, MeasureSpec.EXACTLY),
                )
                overlay.layout(0, 0, w, coverH)
            }
        }
    }

    fun onRecycled() {
        imageDisposable?.dispose()
        imageDisposable = null
        avatarDisposable?.dispose()
        avatarDisposable = null
        boundKey = ""
        boundAvatarUrl = ""
        coverView.animate().cancel()
        coverView.alpha = 1f
        coverView.setImageDrawable(null)
        avatarView.setImageDrawable(null)
        dismissNotInterestedOverlay(animated = false)
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        if (!isSkeletonMode && coverView.bottom > 0 && (coverView.drawable == null || coverView.alpha < 0.99f)) {
            fastSkeletonPaint.color = BvTheme.color(ColorRole.Skeleton, dark = BvTheme.isDark || darkGlassOverride)
            if (BvPlaybackSettings.videoCardStyleEnabled) {
                canvas.drawRect(0f, 0f, width.toFloat(), coverView.bottom.toFloat(), fastSkeletonPaint)
            } else {
                val r = BvTheme.dpF(BvTheme.Radius.COVER)
                coverPlaceholderRect.set(0f, 0f, width.toFloat(), coverView.bottom.toFloat())
                canvas.drawRoundRect(coverPlaceholderRect, r, r, fastSkeletonPaint)
            }
        }
    }

    /**
     * Ultra-fast software strip capture for [ProgressiveTopBlurLayout] / FastGlassBackdropProvider:
     * draws visible 16:9 cover/scrim bitmaps directly and skips offscreen or tiny sub-elements.
     */
    fun drawIntoBlurStrip(
        canvas: Canvas,
        visTop: Float,
        visBottom: Float,
        coverSampler: ((Bitmap) -> Bitmap)? = null,
        simplifiedForHeavyGlass: Boolean = false,
    ) {
        val cardStyle = BvPlaybackSettings.videoCardStyleEnabled
        val r = BvTheme.dpF(BvTheme.Radius.COVER)
        val clipCardCorners = !simplifiedForHeavyGlass && cardStyle && width > 0 && height > 0 &&
            ((visTop < r && visBottom > 0f) || (visBottom > height - r && visTop < height))
        val cardSave = if (clipCardCorners) {
            val s = canvas.save()
            blurClipPath.reset()
            blurClipRect.set(0f, 0f, width.toFloat(), height.toFloat())
            blurClipPath.addRoundRect(blurClipRect, r, r, android.graphics.Path.Direction.CW)
            canvas.clipPath(blurClipPath)
            s
        } else {
            -1
        }
        try {
            if (cardStyle) {
                val cardFillRole = if (darkGlassOverride) ColorRole.ControlFill else ColorRole.Surface
                fastCardBgPaint.color = BvTheme.color(cardFillRole, dark = BvTheme.isDark || darkGlassOverride)
                val bgTop = visTop.toInt().coerceIn(0, height)
                val bgBot = kotlin.math.ceil(visBottom.toDouble()).toInt().coerceIn(bgTop, height)
                if (bgBot > bgTop && width > 0) {
                    blurDstRect.set(0, bgTop, width, bgBot)
                    canvas.drawRect(blurDstRect, fastCardBgPaint)
                }
            }
            if (isSkeletonMode) {
                fastSkeletonPaint.color = BvTheme.color(ColorRole.Skeleton, dark = BvTheme.isDark || darkGlassOverride)
                drawSolidViewRectIfVisible(canvas, coverView, visTop, visBottom, fastSkeletonPaint)
                drawSolidViewRectIfVisible(canvas, skeletonTitleOne, visTop, visBottom, fastSkeletonPaint)
                drawSolidViewRectIfVisible(canvas, skeletonTitleTwo, visTop, visBottom, fastSkeletonPaint)
                drawSolidViewRectIfVisible(canvas, skeletonMeta, visTop, visBottom, fastSkeletonPaint)
                return
            }

            val coverVisible = coverView.visibility == VISIBLE && coverView.width > 0 && coverView.height > 0 &&
                coverView.bottom > visTop && coverView.top < visBottom
            if (coverVisible) {
                val clipCoverCorners = !simplifiedForHeavyGlass && !cardStyle &&
                    ((visTop < coverView.top + r && visBottom > coverView.top) ||
                        (visBottom > coverView.bottom - r && visTop < coverView.bottom))
                val coverSave = if (clipCoverCorners) {
                    val s = canvas.save()
                    blurClipPath.reset()
                    blurClipRect.set(
                        coverView.left.toFloat(),
                        coverView.top.toFloat(),
                        coverView.right.toFloat(),
                        coverView.bottom.toFloat(),
                    )
                    blurClipPath.addRoundRect(blurClipRect, r, r, android.graphics.Path.Direction.CW)
                    canvas.clipPath(blurClipPath)
                    s
                } else {
                    -1
                }
                try {
                    blurDstRect.set(coverView.left, coverView.top, coverView.right, coverView.bottom)
                    val bmp = (coverView.drawable as? BitmapDrawable)?.bitmap
                        ?.takeIf { !it.isRecycled && it.width > 0 && it.height > 0 }
                    if (bmp != null) {
                        val sampled = coverSampler?.invoke(bmp) ?: bmp
                        if (sampled !== bmp && !sampled.isRecycled && sampled.width > 0 && sampled.height > 0) {
                            canvas.drawBitmap(sampled, null, blurDstRect, fastCoverPaint)
                        } else {
                            computeCenterCropSrcRect(bmp.width, bmp.height, coverView.width, coverView.height, blurSrcRect)
                            canvas.drawBitmap(bmp, blurSrcRect, blurDstRect, fastCoverPaint)
                        }
                    } else {
                        fastSkeletonPaint.color = BvTheme.color(ColorRole.Skeleton, dark = BvTheme.isDark || darkGlassOverride)
                        canvas.drawRect(blurDstRect, fastSkeletonPaint)
                    }

                    if (scrimView.visibility == VISIBLE && scrimView.width > 0 && scrimView.height > 0 &&
                        scrimView.bottom > visTop && scrimView.top < visBottom
                    ) {
                        val scrimBmp = (scrimView.drawable as? BitmapDrawable)?.bitmap?.takeIf { !it.isRecycled }
                        if (scrimBmp != null) {
                            blurDstRect.set(scrimView.left, scrimView.top, scrimView.right, scrimView.bottom)
                            canvas.drawBitmap(scrimBmp, null, blurDstRect, fastCoverPaint)
                        }
                    }
                } finally {
                    if (coverSave >= 0) canvas.restoreToCount(coverSave)
                }
            }

            if (!simplifiedForHeavyGlass) {
                drawChildIfVisible(canvas, hotBadgeBg, visTop, visBottom)
                drawChildIfVisible(canvas, topLeftPill, visTop, visBottom)
                drawChildIfVisible(canvas, durationLabel, visTop, visBottom)
                drawChildIfVisible(canvas, playLabel, visTop, visBottom)
                drawChildIfVisible(canvas, danmakuLabel, visTop, visBottom)
                drawChildIfVisible(canvas, watchedLabel, visTop, visBottom)
            }
            drawChildIfVisible(canvas, titleView, visTop, visBottom)
            if (!simplifiedForHeavyGlass) {
                drawChildIfVisible(canvas, badgeWrap, visTop, visBottom)
            }
            drawChildIfVisible(canvas, authorView, visTop, visBottom)
            if (!simplifiedForHeavyGlass) {
                drawChildIfVisible(canvas, rightMetaView, visTop, visBottom)
            }
        } finally {
            if (cardSave >= 0) canvas.restoreToCount(cardSave)
        }
    }

    private fun drawSolidViewRectIfVisible(
        canvas: Canvas,
        child: View,
        visTop: Float,
        visBottom: Float,
        paint: Paint,
    ) {
        if (child.visibility == VISIBLE && child.width > 0 && child.height > 0 &&
            child.bottom > visTop && child.top < visBottom
        ) {
            blurDstRect.set(child.left, child.top, child.right, child.bottom)
            canvas.drawRect(blurDstRect, paint)
        }
    }

    private fun drawChildIfVisible(canvas: Canvas, child: View, visTop: Float, visBottom: Float) {
        if (child.visibility != VISIBLE || child.width <= 0 || child.height <= 0) return
        if (child.bottom <= visTop || child.top >= visBottom) return
        val save = canvas.save()
        canvas.translate(child.left.toFloat(), child.top.toFloat())
        child.draw(canvas)
        canvas.restoreToCount(save)
    }

    private fun computeCenterCropSrcRect(
        bmpW: Int,
        bmpH: Int,
        dstW: Int,
        dstH: Int,
        outRect: Rect,
    ) {
        if (bmpW * dstH > dstW * bmpH) {
            val cropW = ((bmpH.toFloat() * dstW.toFloat()) / dstH.toFloat()).toInt().coerceIn(1, bmpW)
            val left = (bmpW - cropW) / 2
            outRect.set(left, 0, left + cropW, bmpH)
        } else {
            val cropH = ((bmpW.toFloat() * dstH.toFloat()) / dstW.toFloat()).toInt().coerceIn(1, bmpH)
            val top = (bmpH - cropH) / 2
            outRect.set(0, top, bmpW, top + cropH)
        }
    }
}
