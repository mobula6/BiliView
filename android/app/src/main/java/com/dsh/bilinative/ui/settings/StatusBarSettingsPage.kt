package com.dsh.bilinative.ui.settings

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Outline
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.ViewOutlineProvider
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.core.graphics.ColorUtils
import com.dsh.bilinative.R
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.CollapsibleHeaderHelper
import com.dsh.bilinative.ui.common.MaxWidthFrameLayout
import com.dsh.bilinative.ui.common.PanelContentView
import com.dsh.bilinative.ui.common.SubpageHeaderHolder
import com.dsh.bilinative.ui.player.BvPlaybackSettings
import kotlin.math.roundToInt

/**
 * Dedicated System Status Bar settings page (strictly 2 blocks, pixel-aligned):
 * 1. Live dual-phone preview card (left: Browse page, right: Video Detail page) + bottom summary pill
 * 2. Three strictly equal-width schematic tiles: 关闭 / 仅浏览 / 全局 (no extra explanatory text card)
 */
class StatusBarSettingsPage(
    context: Context,
    private val onBack: () -> Unit,
) : FrameLayout(context),
    PanelContentView,
    BvTheme.ThemeListener,
    BvBackgroundManager.Listener,
    BvPlaybackSettings.StatusBarListener {

    private companion object {
        const val MAX_CONTENT_WIDTH_DP = 960
        const val PREVIEW_HEIGHT_DP = 228
        const val MINI_SB_HEIGHT_DP = 15
        val SPRING_INTERPOLATOR = PathInterpolator(0.22f, 1.0f, 0.36f, 1.0f)
    }

    private data class ModeSpec(
        val mode: Int,
        val title: String,
        val browseOn: Boolean,
        val videoOn: Boolean,
        val caption: String,
    )

    private val modeSpecs = listOf(
        ModeSpec(
            mode = BvPlaybackSettings.STATUS_BAR_HIDE,
            title = "关闭",
            browseOn = false,
            videoOn = false,
            caption = "关闭 · 全应用隐藏系统状态栏",
        ),
        ModeSpec(
            mode = BvPlaybackSettings.STATUS_BAR_BROWSE_ONLY,
            title = "仅浏览",
            browseOn = true,
            videoOn = false,
            caption = "仅浏览 · 浏览页显示 · 视频页隐藏",
        ),
        ModeSpec(
            mode = BvPlaybackSettings.STATUS_BAR_SHOW,
            title = "全局",
            browseOn = true,
            videoOn = true,
            caption = "全局 · 浏览页与竖屏视频页显示",
        ),
    )

    private inner class ModeTileView(
        context: Context,
        val spec: ModeSpec,
    ) : LinearLayout(context) {
        val thumbFrame = FrameLayout(context)
        val screensRow = LinearLayout(context)
        val leftScreen = LinearLayout(context)
        val leftSb = View(context)
        val leftGridCells = ArrayList<View>(4)
        val rightScreen = LinearLayout(context)
        val rightSb = View(context)
        val rightVid = View(context)
        val rightLines = ArrayList<View>(3)
        val checkBadge = FrameLayout(context)
        val checkIcon = ImageView(context)
        val titleLabel = TextView(context)

        init {
            orientation = VERTICAL
            isClickable = true
            isFocusable = true
            clipToPadding = false
            BvComponents.applyPressFeedback(this)

            thumbFrame.apply {
                clipToOutline = true
                layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, dp(80))
            }

            screensRow.apply {
                orientation = HORIZONTAL
                setPadding(dp(8), dp(10), dp(8), dp(8))
                layoutParams = FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.MATCH_PARENT,
                )
            }

            // Left schematic mini screen (Browse)
            leftScreen.apply {
                orientation = VERTICAL
                clipToOutline = true
            }
            leftSb.layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, if (spec.browseOn) dp(7) else 0)
            leftScreen.addView(leftSb)
            val leftBody = LinearLayout(context).apply {
                orientation = VERTICAL
                setPadding(dp(3), dp(3), dp(3), dp(3))
            }
            for (r in 0 until 2) {
                val row = LinearLayout(context).apply { orientation = HORIZONTAL }
                for (c in 0 until 2) {
                    val box = View(context)
                    leftGridCells.add(box)
                    row.addView(
                        box,
                        LayoutParams(0, LayoutParams.MATCH_PARENT, 1f).apply {
                            if (c > 0) marginStart = dp(2)
                        },
                    )
                }
                leftBody.addView(
                    row,
                    LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f).apply {
                        if (r > 0) topMargin = dp(2)
                    },
                )
            }
            leftScreen.addView(leftBody, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
            screensRow.addView(
                leftScreen,
                LayoutParams(0, LayoutParams.MATCH_PARENT, 1f).apply {
                    marginEnd = dp(6)
                },
            )

            // Right schematic mini screen (Video detail)
            rightScreen.apply {
                orientation = VERTICAL
                clipToOutline = true
            }
            rightSb.layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, if (spec.videoOn) dp(7) else 0)
            rightScreen.addView(rightSb)
            val rightBody = LinearLayout(context).apply {
                orientation = VERTICAL
                setPadding(dp(3), dp(3), dp(3), dp(3))
            }
            rightBody.addView(rightVid, LayoutParams(LayoutParams.MATCH_PARENT, dp(17)))
            val lineCount = if (spec.videoOn) 2 else 3
            for (i in 0 until lineCount) {
                val line = View(context)
                rightLines.add(line)
                rightBody.addView(
                    line,
                    LayoutParams(LayoutParams.MATCH_PARENT, dp(3)).apply {
                        topMargin = dp(3)
                    },
                )
            }
            rightScreen.addView(rightBody, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
            screensRow.addView(rightScreen, LayoutParams(0, LayoutParams.MATCH_PARENT, 1f))

            checkBadge.apply {
                layoutParams = FrameLayout.LayoutParams(dp(18), dp(18), Gravity.TOP or Gravity.END).apply {
                    topMargin = dp(5)
                    marginEnd = dp(5)
                }
            }
            checkIcon.apply {
                setImageResource(R.drawable.ic_check_16)
                layoutParams = FrameLayout.LayoutParams(dp(12), dp(12), Gravity.CENTER)
            }
            checkBadge.addView(checkIcon)

            thumbFrame.addView(screensRow)
            thumbFrame.addView(checkBadge)

            titleLabel.apply {
                text = spec.title
                maxLines = 1
                gravity = Gravity.CENTER
            }

            addView(thumbFrame)
            addView(
                titleLabel,
                LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                    topMargin = dp(7)
                },
            )
        }

        fun applyState(selected: Boolean) {
            val radiusPx = BvTheme.dpF(BvTheme.Radius.COVER)
            val borderPx = if (selected) dp(2) else dp(1)
            val borderColor = if (selected) BvTheme.color(ColorRole.Accent) else BvTheme.color(ColorRole.CardBorder)
            thumbFrame.background = GradientDrawable().apply {
                cornerRadius = radiusPx
                setColor(BvTheme.color(ColorRole.ControlFill))
                setStroke(borderPx, borderColor)
            }
            thumbFrame.outlineProvider = object : ViewOutlineProvider() {
                override fun getOutline(view: View, outline: Outline) {
                    outline.setRoundRect(0, 0, view.width, view.height, radiusPx)
                }
            }

            val scrRadius = BvTheme.dpF(5f)
            fun styleMiniScreen(v: View) {
                v.background = GradientDrawable().apply {
                    cornerRadius = scrRadius
                    setColor(BvTheme.color(ColorRole.Background))
                    setStroke(1, BvTheme.color(ColorRole.CardBorder))
                }
                v.outlineProvider = object : ViewOutlineProvider() {
                    override fun getOutline(view: View, outline: Outline) {
                        outline.setRoundRect(0, 0, view.width, view.height, scrRadius)
                    }
                }
            }
            styleMiniScreen(leftScreen)
            styleMiniScreen(rightScreen)

            val sbColor = ColorUtils.setAlphaComponent(BvTheme.color(ColorRole.Accent), 217)
            leftSb.setBackgroundColor(sbColor)
            rightSb.setBackgroundColor(sbColor)

            val boxBgColor = BvTheme.color(ColorRole.Surface)
            val boxStroke = BvTheme.color(ColorRole.CardBorder)
            for (cell in leftGridCells) {
                cell.background = GradientDrawable().apply {
                    cornerRadius = BvTheme.dpF(2f)
                    setColor(boxBgColor)
                    setStroke(1, boxStroke)
                }
            }

            rightVid.background = GradientDrawable().apply {
                cornerRadius = BvTheme.dpF(2f)
                setColor(BvTheme.color(ColorRole.MediaScrim))
            }
            val lineColor = BvTheme.color(ColorRole.Separator)
            for (line in rightLines) {
                line.background = GradientDrawable().apply {
                    cornerRadius = BvTheme.dpF(1.5f)
                    setColor(lineColor)
                }
            }

            checkBadge.visibility = if (selected) VISIBLE else GONE
            checkBadge.background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(BvTheme.color(ColorRole.Accent))
            }
            checkIcon.setColorFilter(BvTheme.color(ColorRole.OnAccent))

            BvTheme.applyText(
                titleLabel,
                TextRole.Button,
                if (selected) ColorRole.AccentText else ColorRole.TextPrimary,
            )
        }
    }

    private val headerHolder: SubpageHeaderHolder
    private val headerHelper: CollapsibleHeaderHelper
    private val scrollView = ScrollView(context)
    private val contentCol = LinearLayout(context)

    // Block 1: Live Dual-Phone Preview Card
    private val previewCard = FrameLayout(context)
    private val browsePhone = FrameLayout(context)
    private val browseSb = LinearLayout(context)
    private val browseSbLeft = TextView(context)
    private val browseSbRight = TextView(context)
    private val browseCards = ArrayList<LinearLayout>(4)
    private val browseThumbs = ArrayList<View>(4)
    private val browseLines = ArrayList<View>(8)
    private val browseDock = LinearLayout(context)
    private val browseDockDots = ArrayList<View>(4)
    private val browseLabel = TextView(context)

    private val videoPhone = FrameLayout(context)
    private val videoSb = LinearLayout(context)
    private val videoSbLeft = TextView(context)
    private val videoSbRight = TextView(context)
    private val videoPlayerBox = FrameLayout(context)
    private val videoPlayerLabel = TextView(context)
    private val videoPlayerProgress = View(context)
    private val videoCommentDots = ArrayList<View>(4)
    private val videoCommentL1s = ArrayList<View>(4)
    private val videoCommentL2s = ArrayList<View>(4)
    private val videoLabel = TextView(context)
    private val previewCaption = TextView(context)

    // Block 2: 3 Equal Tiles
    private val modesLabel = TextView(context)
    private val tilesRow = LinearLayout(context)
    private val modeTiles = ArrayList<ModeTileView>(3)

    private var browseSbAnim: ValueAnimator? = null
    private var videoSbAnim: ValueAnimator? = null
    private var lastBrowseOn: Boolean? = null
    private var lastVideoOn: Boolean? = null
    private var topInsetPx = 0
    private var bottomInsetPx = 0
    private var attachedOnce = false

    init {
        isClickable = true
        headerHolder = BvComponents.createSubpageHeader(
            context = context,
            title = "系统状态栏",
            detail = "",
            maxWidthDp = MAX_CONTENT_WIDTH_DP,
            onBack = onBack,
        )
        headerHelper = CollapsibleHeaderHelper(headerHolder.root, extraGapDp = 4)

        scrollView.apply {
            isVerticalScrollBarEnabled = false
            isFillViewport = true
            clipToPadding = false
            layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
        }
        val scrollWrapper = MaxWidthFrameLayout(context, MAX_CONTENT_WIDTH_DP)
        contentCol.apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER_HORIZONTAL,
            )
        }

        buildDualPreviewCard()
        buildModeTilesSection()

        scrollWrapper.addView(contentCol)
        scrollView.addView(
            scrollWrapper,
            ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT),
        )
        addView(scrollView)
        addView(headerHolder.root, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.TOP))
        headerHelper.attachScrollView(scrollView)

        applyTheme()
        syncFromSettings(animated = false)
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        BvTheme.addListener(this)
        BvBackgroundManager.addListener(this)
        BvPlaybackSettings.addStatusBarListener(this)
        if (attachedOnce) {
            applyTheme()
            syncFromSettings(animated = false)
        }
        attachedOnce = true
    }

    override fun onDetachedFromWindow() {
        browseSbAnim?.cancel()
        videoSbAnim?.cancel()
        BvTheme.removeListener(this)
        BvBackgroundManager.removeListener(this)
        BvPlaybackSettings.removeStatusBarListener(this)
        super.onDetachedFromWindow()
    }

    override fun onThemeChanged(dark: Boolean) {
        applyTheme()
        syncFromSettings(animated = false)
    }

    override fun onBackgroundChanged() {
        applyTheme()
    }

    override fun onStatusBarPreferenceChanged(showStatusBar: Boolean) {
        syncFromSettings(animated = true)
    }

    override fun onPanelThemeChanged() {
        applyTheme()
        syncFromSettings(animated = false)
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w > 0 && w != oldw) {
            headerHelper.reset()
            post {
                if (isAttachedToWindow) {
                    applyResponsiveSpacing(w)
                    requestLayout()
                }
            }
        }
    }

    fun applyInsets(topPx: Int, bottomPx: Int) {
        topInsetPx = topPx
        bottomInsetPx = bottomPx
        applyResponsiveSpacing(width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels)
    }

    private fun applyResponsiveSpacing(w: Int) {
        val edge = if (w >= dp(760)) dp(BvTheme.Layout.EDGE_WIDE) else dp(BvTheme.Layout.EDGE_COMPACT)
        headerHolder.root.setPadding(
            edge,
            topInsetPx + dp(BvTheme.Space.S12),
            edge,
            dp(BvTheme.Space.S8),
        )
        scrollView.setPadding(edge, headerHelper.desiredTopPaddingPx(), edge, bottomInsetPx + dp(BvTheme.Space.S24))
    }

    private fun buildDualPreviewCard() {
        previewCard.apply {
            clipToOutline = true
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                dp(PREVIEW_HEIGHT_DP),
            ).apply {
                topMargin = dp(BvTheme.Space.S8)
            }
        }

        val pairRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(dp(18), dp(16), dp(18), dp(38))
            layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
        }

        // Left column: Browse Page
        val leftCol = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
        }
        browsePhone.clipToOutline = true
        val browseContent = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
        }
        setupMiniStatusBar(browseSb, browseSbLeft, browseSbRight)
        browseContent.addView(browseSb, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, dp(MINI_SB_HEIGHT_DP)))

        val gridWrap = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(7), dp(7), dp(7), dp(7))
        }
        for (r in 0 until 2) {
            val row = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL }
            for (c in 0 until 2) {
                val card = LinearLayout(context).apply {
                    orientation = LinearLayout.VERTICAL
                    setPadding(dp(4), dp(4), dp(4), dp(4))
                }
                val thumb = View(context)
                val l1 = View(context)
                val l2 = View(context)
                card.addView(thumb, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, dp(24)))
                card.addView(l1, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, dp(3)).apply { topMargin = dp(4) })
                card.addView(l2, LinearLayout.LayoutParams(dp(26), dp(3)).apply { topMargin = dp(3) })
                browseCards.add(card)
                browseThumbs.add(thumb)
                browseLines.add(l1)
                browseLines.add(l2)
                row.addView(
                    card,
                    LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f).apply {
                        if (c > 0) marginStart = dp(6)
                    },
                )
            }
            gridWrap.addView(
                row,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                    if (r > 0) topMargin = dp(6)
                },
            )
        }
        browseContent.addView(gridWrap, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        browsePhone.addView(browseContent)

        browseDock.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            for (i in 0 until 4) {
                val dot = View(context)
                browseDockDots.add(dot)
                addView(
                    dot,
                    LinearLayout.LayoutParams(dp(4), dp(4)).apply {
                        if (i > 0) marginStart = dp(5)
                    },
                )
            }
        }
        browsePhone.addView(
            browseDock,
            LayoutParams(dp(60), dp(11), Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply {
                bottomMargin = dp(6)
            },
        )
        leftCol.addView(browsePhone, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        browseLabel.apply {
            text = "浏览页"
            gravity = Gravity.CENTER
        }
        leftCol.addView(
            browseLabel,
            LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = dp(7)
            },
        )
        pairRow.addView(
            leftCol,
            LinearLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, 1f).apply {
                marginEnd = dp(18)
            },
        )

        // Right column: Video Detail Page
        val rightCol = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
        }
        videoPhone.clipToOutline = true
        val videoContent = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
        }
        setupMiniStatusBar(videoSb, videoSbLeft, videoSbRight)
        videoContent.addView(videoSb, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, dp(MINI_SB_HEIGHT_DP)))

        videoPlayerLabel.apply {
            text = "16:9 播放器"
            gravity = Gravity.CENTER
        }
        videoPlayerBox.addView(
            videoPlayerLabel,
            LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER),
        )
        videoPlayerBox.addView(
            videoPlayerProgress,
            LayoutParams(dp(56), dp(2), Gravity.BOTTOM or Gravity.START),
        )
        videoContent.addView(videoPlayerBox, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, dp(48)))

        val commentsWrap = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(7), dp(6), dp(7), dp(4))
        }
        for (i in 0 until 4) {
            val cRow = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
            }
            val dot = View(context)
            val linesCol = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }
            val l1 = View(context)
            val l2 = View(context)
            linesCol.addView(l1, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, dp(3)))
            linesCol.addView(l2, LinearLayout.LayoutParams(dp(54), dp(3)).apply { topMargin = dp(3) })
            cRow.addView(dot, LinearLayout.LayoutParams(dp(11), dp(11)).apply { marginEnd = dp(5) })
            cRow.addView(linesCol, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            videoCommentDots.add(dot)
            videoCommentL1s.add(l1)
            videoCommentL2s.add(l2)
            commentsWrap.addView(
                cRow,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                    if (i > 0) topMargin = dp(6)
                },
            )
        }
        videoContent.addView(commentsWrap, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        videoPhone.addView(videoContent)
        rightCol.addView(videoPhone, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))

        videoLabel.apply {
            text = "视频详情页"
            gravity = Gravity.CENTER
        }
        rightCol.addView(
            videoLabel,
            LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = dp(7)
            },
        )
        pairRow.addView(rightCol, LinearLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, 1f))

        previewCard.addView(pairRow)

        previewCaption.apply {
            setPadding(dp(12), dp(3), dp(12), dp(3))
            maxLines = 1
        }
        previewCard.addView(
            previewCaption,
            LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply {
                bottomMargin = dp(9)
            },
        )

        contentCol.addView(previewCard)
    }

    private fun setupMiniStatusBar(bar: LinearLayout, left: TextView, right: TextView) {
        bar.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(7), 0, dp(7), 0)
        }
        left.apply {
            text = "00:29"
            includeFontPadding = false
            maxLines = 1
        }
        right.apply {
            text = "86%"
            includeFontPadding = false
            maxLines = 1
        }
        bar.addView(left, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        bar.addView(right, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
    }

    private fun buildModeTilesSection() {
        modesLabel.apply {
            text = "显示模式"
            setPadding(dp(BvTheme.Space.S4), dp(BvTheme.Space.S20), 0, dp(BvTheme.Space.S8))
        }
        contentCol.addView(modesLabel)

        tilesRow.apply {
            orientation = LinearLayout.HORIZONTAL
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            )
        }
        modeSpecs.forEachIndexed { idx, spec ->
            val tile = ModeTileView(context, spec).apply {
                setOnClickListener {
                    BvPlaybackSettings.statusBarPreference = spec.mode
                    syncFromSettings(animated = true)
                }
            }
            modeTiles.add(tile)
            tilesRow.addView(
                tile,
                LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f).apply {
                    if (idx > 0) marginStart = dp(12)
                },
            )
        }
        contentCol.addView(tilesRow)
    }

    private fun animateMiniStatusBar(bar: LinearLayout, show: Boolean, animated: Boolean, isBrowse: Boolean) {
        val targetH = if (show) dp(MINI_SB_HEIGHT_DP) else 0
        val targetAlpha = if (show) 1f else 0f
        val prevAnim = if (isBrowse) browseSbAnim else videoSbAnim
        prevAnim?.cancel()
        val lp = bar.layoutParams ?: return
        if (!animated || BvTheme.reduceMotion || !isAttachedToWindow) {
            lp.height = targetH
            bar.layoutParams = lp
            bar.alpha = targetAlpha
            return
        }
        val startH = lp.height
        val startA = bar.alpha
        val anim = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 240L
            interpolator = SPRING_INTERPOLATOR
            addUpdateListener { a ->
                val f = a.animatedFraction
                lp.height = (startH + (targetH - startH) * f).roundToInt().coerceAtLeast(0)
                bar.layoutParams = lp
                bar.alpha = startA + (targetAlpha - startA) * f
            }
            start()
        }
        if (isBrowse) browseSbAnim = anim else videoSbAnim = anim
    }

    private fun syncFromSettings(animated: Boolean) {
        val activeMode = BvPlaybackSettings.effectiveStatusBarMode
        val spec = modeSpecs.firstOrNull { it.mode == activeMode } ?: modeSpecs.first()
        previewCaption.text = spec.caption

        if (lastBrowseOn != spec.browseOn || !animated) {
            lastBrowseOn = spec.browseOn
            animateMiniStatusBar(browseSb, spec.browseOn, animated = animated, isBrowse = true)
        }
        if (lastVideoOn != spec.videoOn || !animated) {
            lastVideoOn = spec.videoOn
            animateMiniStatusBar(videoSb, spec.videoOn, animated = animated, isBrowse = false)
        }
        modeTiles.forEach { it.applyState(it.spec.mode == activeMode) }
    }

    private fun applyTheme() {
        BvBackgroundManager.applyOpaquePageBackdrop(this)
        BvComponents.applySubpageHeaderTheme(headerHolder)

        val cardRadius = BvTheme.dpF(BvTheme.Radius.PANEL)
        previewCard.background = BvComponents.roundedBg(ColorRole.Surface, BvTheme.Radius.PANEL, ColorRole.CardBorder)
        previewCard.outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(view: View, outline: Outline) {
                outline.setRoundRect(0, 0, view.width, view.height, cardRadius)
            }
        }

        val phoneRadius = BvTheme.dpF(BvTheme.Radius.SURFACE)
        fun stylePhoneShell(phone: View) {
            phone.background = GradientDrawable().apply {
                cornerRadius = phoneRadius
                setColor(BvTheme.color(ColorRole.Background))
                setStroke(dp(1), BvTheme.color(ColorRole.CardBorder))
            }
            phone.outlineProvider = object : ViewOutlineProvider() {
                override fun getOutline(view: View, outline: Outline) {
                    outline.setRoundRect(0, 0, view.width, view.height, phoneRadius)
                }
            }
        }
        stylePhoneShell(browsePhone)
        stylePhoneShell(videoPhone)

        val accent = BvTheme.color(ColorRole.Accent)
        val sbFill = ColorUtils.setAlphaComponent(accent, 56)
        browseSb.setBackgroundColor(sbFill)
        videoSb.setBackgroundColor(sbFill)
        for (tv in listOf(browseSbLeft, browseSbRight, videoSbLeft, videoSbRight)) {
            BvTheme.applyText(tv, TextRole.Micro, ColorRole.AccentText, monospacedDigits = true)
            tv.textSize = 8f
        }

        val miniCardBg = BvTheme.color(ColorRole.Surface)
        val miniBorder = BvTheme.color(ColorRole.CardBorder)
        for (card in browseCards) {
            card.background = GradientDrawable().apply {
                cornerRadius = BvTheme.dpF(5f)
                setColor(miniCardBg)
                setStroke(1, miniBorder)
            }
        }
        for (thumb in browseThumbs) {
            thumb.background = BvComponents.roundedBg(ColorRole.ControlFill, 3f)
        }
        for (line in browseLines) {
            line.background = BvComponents.roundedBg(ColorRole.Separator, 2f)
        }
        browseDock.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(6f)
            setColor(BvTheme.color(ColorRole.Surface))
            setStroke(1, miniBorder)
        }
        browseDockDots.forEachIndexed { idx, dot ->
            dot.background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(if (idx == 0) accent else BvTheme.color(ColorRole.TextTertiary))
            }
        }

        videoPlayerBox.background = GradientDrawable(
            GradientDrawable.Orientation.TL_BR,
            intArrayOf(BvTheme.color(ColorRole.MediaScrim), BvTheme.color(ColorRole.ControlFill)),
        )
        BvTheme.applyText(videoPlayerLabel, TextRole.Micro, ColorRole.OnMedia)
        videoPlayerLabel.textSize = 9f
        videoPlayerProgress.setBackgroundColor(accent)

        val mutedText = ColorUtils.setAlphaComponent(BvTheme.color(ColorRole.TextTertiary), 120)
        val accentTextSoft = ColorUtils.setAlphaComponent(BvTheme.color(ColorRole.AccentText), 185)
        for (i in 0 until 4) {
            val isExtra = i == 3
            videoCommentDots[i].background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(if (isExtra) BvTheme.color(ColorRole.AccentSoft) else BvTheme.color(ColorRole.ControlFill))
                if (isExtra) setStroke(1, accent)
            }
            videoCommentL1s[i].background = GradientDrawable().apply {
                cornerRadius = BvTheme.dpF(2f)
                setColor(if (isExtra) accentTextSoft else mutedText)
            }
            videoCommentL2s[i].background = GradientDrawable().apply {
                cornerRadius = BvTheme.dpF(2f)
                setColor(BvTheme.color(ColorRole.Separator))
            }
        }

        BvTheme.applyText(browseLabel, TextRole.Micro, ColorRole.TextSecondary)
        BvTheme.applyText(videoLabel, TextRole.Micro, ColorRole.TextSecondary)
        BvTheme.applyText(previewCaption, TextRole.Micro, ColorRole.TextSecondary)
        previewCaption.background = BvComponents.roundedBg(ColorRole.ControlFill, 99f, ColorRole.CardBorder)

        BvTheme.applyText(modesLabel, TextRole.CommentMeta, ColorRole.TextSecondary)
        val activeMode = BvPlaybackSettings.effectiveStatusBarMode
        modeTiles.forEach { it.applyState(it.spec.mode == activeMode) }
    }

    private fun dp(v: Int): Int = BvTheme.dp(v)
}
