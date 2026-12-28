package com.dsh.bilinative.ui.personal

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.animation.DecelerateInterpolator
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.annotation.DrawableRes
import androidx.core.graphics.ColorUtils
import com.dsh.bilinative.R
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvGlassView
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvBatteryView
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.MaxWidthFrameLayout
import com.dsh.bilinative.ui.common.PanelContentView
import com.dsh.bilinative.ui.common.PopInterceptable
import com.dsh.bilinative.ui.common.SubpageHeaderHolder
import com.dsh.bilinative.ui.shell.BvDockConfig
import com.dsh.bilinative.ui.shell.DockCustomConfig
import com.dsh.bilinative.ui.shell.DockStatusMode
import com.dsh.bilinative.ui.shell.DockTrailingMode
import java.text.SimpleDateFormat
import java.util.Collections
import java.util.Date
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * Floating Dock customization page:
 * - Pinned live interactive preview card (`标准` <-> `胶囊` spring morph + direct horizontal drag-to-reorder)
 * - Compact single-row visibility chips directly beneath preview (`首页` / `热门` / `动态` / `搜索` / `我的`)
 * - 「左侧组件」 (`DockStatusMode`) & 「右侧快捷位」 (`DockTrailingMode`) concentric segmented controls
 * - One-tap reset to defaults, designed to fit cleanly on a single portrait phone screen
 */
class DockCustomizePage(
    context: Context,
    private val onBack: () -> Unit,
) : FrameLayout(context),
    PanelContentView,
    PopInterceptable,
    BvTheme.ThemeListener,
    BvBackgroundManager.Listener,
    BvDockConfig.Listener {

    private companion object {
        const val MAX_WIDTH_DP = 820
        val SPRING_INTERPOLATOR = PathInterpolator(0.22f, 1.0f, 0.36f, 1.0f)
    }

    private data class NavMeta(
        val id: String,
        val title: String,
        @DrawableRes val iconNormal: Int,
        @DrawableRes val iconSelected: Int,
    )

    private val navMetaById: Map<String, NavMeta> = mapOf(
        "home" to NavMeta("home", "首页", R.drawable.ic_home_22, R.drawable.ic_home_filled_22),
        "popular" to NavMeta("popular", "热门", R.drawable.ic_flame_22, R.drawable.ic_flame_filled_22),
        "dynamic" to NavMeta("dynamic", "动态", R.drawable.ic_layout_grid_22, R.drawable.ic_layout_grid_22),
        "search" to NavMeta("search", "搜索", R.drawable.ic_search_22, R.drawable.ic_search_22),
        "me" to NavMeta("me", "我的", R.drawable.ic_user_22, R.drawable.ic_user_filled_22),
    )

    private class SegmentedPillStrip<T>(
        context: Context,
        private val items: List<Pair<T, String>>,
        private var selected: T,
        private val compact: Boolean = false,
        private val onSelect: (T) -> Unit,
    ) : FrameLayout(context) {
        private val outerShell = FrameLayout(context)
        private val scrollView = HorizontalScrollView(context)
        private val trackHost = FrameLayout(context)
        private val selectionPill = View(context).apply {
            isClickable = false
            isFocusable = false
            visibility = GONE
        }
        private val track = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        private val pillButtons = ArrayList<TextView>(items.size)
        private var pillAnimator: ValueAnimator? = null
        private var pillHasPlaced = false
        private var curPillLeft = 0f
        private var curPillWidth = 0f

        init {
            val pad = BvTheme.dp(3)
            outerShell.apply {
                clipToOutline = true
                outlineProvider = object : android.view.ViewOutlineProvider() {
                    override fun getOutline(view: View, outline: android.graphics.Outline) {
                        outline.setRoundRect(0, 0, view.width, view.height, BvTheme.dpF(BvTheme.Radius.SEGMENT_TRACK))
                    }
                }
            }
            scrollView.apply {
                isHorizontalScrollBarEnabled = false
                isHorizontalFadingEdgeEnabled = true
                setFadingEdgeLength(BvTheme.dp(26))
                overScrollMode = OVER_SCROLL_NEVER
                clipToPadding = false
                setPadding(pad, pad, pad, pad)
            }
            trackHost.addView(selectionPill, FrameLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, Gravity.TOP or Gravity.START))
            trackHost.addView(track, FrameLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
            scrollView.addView(trackHost, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
            outerShell.addView(scrollView, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
            addView(outerShell, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))

            val pillH = BvTheme.dp(if (compact) 26 else 30)
            val padH = BvTheme.dp(if (compact) 11 else 12)
            val gap = BvTheme.dp(2)
            items.forEachIndexed { idx, (value, label) ->
                val tv = TextView(context).apply {
                    text = label
                    gravity = Gravity.CENTER
                    maxLines = 1
                    includeFontPadding = false
                    setPadding(padH, 0, padH, 0)
                    minHeight = pillH
                    setBackgroundColor(Color.TRANSPARENT)
                    BvComponents.applyPressFeedback(this)
                    setOnClickListener {
                        if (selected != value) {
                            selected = value
                            applyTheme()
                            placeSelectionPill(animated = true)
                            onSelect(value)
                        }
                    }
                }
                track.addView(
                    tv,
                    LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, pillH).apply {
                        if (idx < items.lastIndex) marginEnd = gap
                    },
                )
                pillButtons.add(tv)
            }
            track.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
                if (pillAnimator == null) {
                    placeSelectionPill(animated = false)
                }
            }
            applyTheme()
            post { placeSelectionPill(animated = false) }
        }

        fun setSelected(value: T, animated: Boolean = true) {
            if (selected == value) return
            selected = value
            applyTheme()
            placeSelectionPill(animated = animated && pillHasPlaced)
        }

        fun applyTheme() {
            outerShell.background = BvComponents.roundedBg(
                ColorRole.ControlFill,
                BvTheme.Radius.SEGMENT_TRACK,
                ColorRole.CardBorder,
            )
            selectionPill.background = BvComponents.roundedBg(ColorRole.AccentSoft, BvTheme.Radius.INNER_CONTROL)
            items.forEachIndexed { idx, (value, _) ->
                val btn = pillButtons[idx]
                val active = value == selected
                btn.setBackgroundColor(Color.TRANSPARENT)
                if (active) {
                    BvTheme.applyText(
                        btn,
                        if (compact) TextRole.Meta else TextRole.CommentMeta,
                        ColorRole.AccentText,
                    )
                    btn.typeface = BvTheme.semiboldTypeface()
                } else {
                    BvTheme.applyText(
                        btn,
                        if (compact) TextRole.Meta else TextRole.CommentMeta,
                        ColorRole.TextSecondary,
                    )
                    btn.typeface = Typeface.DEFAULT
                }
            }
        }

        private fun placeSelectionPill(animated: Boolean) {
            val idx = items.indexOfFirst { it.first == selected }
            val target = pillButtons.getOrNull(idx)
            if (target == null || target.width <= 0 || target.height <= 0) {
                selectionPill.visibility = GONE
                return
            }
            val tLeft = target.left.toFloat()
            val tWidth = target.width.toFloat().coerceAtLeast(1f)
            val tTop = target.top
            val tHeight = target.height.coerceAtLeast(1)
            selectionPill.visibility = VISIBLE

            val svW = scrollView.width
            val totalScrollW = trackHost.width + scrollView.paddingLeft + scrollView.paddingRight
            if (svW > 0 && totalScrollW > svW) {
                val targetCenter = scrollView.paddingLeft + target.left + target.width / 2
                val scrollXTarget = (targetCenter - svW / 2).coerceIn(0, (totalScrollW - svW).coerceAtLeast(0))
                if (animated && !BvTheme.reduceMotion) scrollView.smoothScrollTo(scrollXTarget, 0) else scrollView.scrollTo(scrollXTarget, 0)
            }

            if (!animated || !pillHasPlaced || BvTheme.reduceMotion || !isAttachedToWindow) {
                pillAnimator?.cancel()
                applyPillRect(tLeft, tTop, tWidth, tHeight)
                pillHasPlaced = true
                return
            }

            val sLeft = curPillLeft
            val sWidth = curPillWidth
            pillAnimator?.cancel()
            pillAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
                duration = 260L
                interpolator = SPRING_INTERPOLATOR
                addUpdateListener { a ->
                    val f = a.animatedFraction
                    applyPillRect(sLeft + (tLeft - sLeft) * f, tTop, sWidth + (tWidth - sWidth) * f, tHeight)
                }
                addListener(object : AnimatorListenerAdapter() {
                    override fun onAnimationEnd(animation: Animator) {
                        if (pillAnimator === animation) pillAnimator = null
                    }
                })
                start()
            }
        }

        private fun applyPillRect(left: Float, top: Int, widthPx: Float, heightPx: Int) {
            curPillLeft = left
            curPillWidth = widthPx
            val wInt = widthPx.toInt().coerceAtLeast(1)
            val lp = selectionPill.layoutParams as? FrameLayout.LayoutParams
                ?: FrameLayout.LayoutParams(wInt, heightPx, Gravity.TOP or Gravity.START)
            if (lp.width != wInt || lp.height != heightPx || lp.topMargin != top) {
                lp.width = wInt
                lp.height = heightPx
                lp.topMargin = top
                lp.leftMargin = 0
                selectionPill.layoutParams = lp
            }
            selectionPill.translationX = left
        }
    }

    private class DragGripDotsView(context: Context) : View(context) {
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }

        fun setDotColor(color: Int) {
            if (paint.color != color) {
                paint.color = color
                invalidate()
            }
        }

        override fun onDraw(canvas: Canvas) {
            val w = width.toFloat()
            val h = height.toFloat()
            if (w <= 0f || h <= 0f) return
            val r = BvTheme.dpF(0.95f)
            val xs = floatArrayOf(w * 0.30f, w * 0.70f)
            val ys = floatArrayOf(h * 0.22f, h * 0.50f, h * 0.78f)
            for (y in ys) {
                for (x in xs) {
                    canvas.drawCircle(x, y, r, paint)
                }
            }
        }
    }

    private inner class NavPreviewCell(val id: String) : LinearLayout(context) {
        val iconView = ImageView(context).apply {
            scaleType = ImageView.ScaleType.FIT_CENTER
        }
        val labelView = TextView(context).apply {
            maxLines = 1
            gravity = Gravity.CENTER
            includeFontPadding = false
        }
        val gripHintView = View(context)

        init {
            orientation = VERTICAL
            gravity = Gravity.CENTER
            addView(iconView, LayoutParams(dp(20), dp(20)))
            addView(
                labelView,
                LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
                    topMargin = dp(2)
                },
            )
            addView(
                gripHintView,
                LayoutParams(dp(10), BvTheme.dpF(1.5f).roundToInt().coerceAtLeast(1)).apply {
                    topMargin = dp(2)
                },
            )
        }

        fun bindAppearance(meta: NavMeta, active: Boolean, capsule: Boolean, narrowBar: Boolean, animateLabel: Boolean) {
            iconView.setImageResource(if (active) meta.iconSelected else meta.iconNormal)
            BvComponents.tintIcon(iconView, if (active) ColorRole.Accent else ColorRole.TextSecondary)
            val iconPx = dp(if (capsule) 22 else if (narrowBar) 19 else 20)
            (iconView.layoutParams as? LayoutParams)?.let { lp ->
                if (lp.width != iconPx || lp.height != iconPx) {
                    lp.width = iconPx
                    lp.height = iconPx
                    iconView.layoutParams = lp
                }
            }
            labelView.text = meta.title
            BvTheme.applyText(
                labelView,
                TextRole.Badge,
                if (active) ColorRole.AccentText else ColorRole.TextSecondary,
            )
            val hintColor = ColorUtils.setAlphaComponent(
                BvTheme.color(if (active) ColorRole.AccentText else ColorRole.TextTertiary),
                (255f * (if (active) 0.45f else 0.30f)).roundToInt(),
            )
            gripHintView.background = BvComponents.roundedBgColor(hintColor, 1f)
            gripHintView.visibility = if (capsule) GONE else VISIBLE

            if (capsule) {
                if (animateLabel && labelView.visibility == VISIBLE && !BvTheme.reduceMotion) {
                    labelView.animate().cancel()
                    labelView.animate()
                        .alpha(0f)
                        .setDuration(120L)
                        .withEndAction { labelView.visibility = GONE }
                        .start()
                } else {
                    labelView.animate().cancel()
                    labelView.alpha = 0f
                    labelView.visibility = GONE
                }
            } else {
                labelView.animate().cancel()
                labelView.visibility = VISIBLE
                if (animateLabel && labelView.alpha < 0.99f && !BvTheme.reduceMotion) {
                    labelView.alpha = 0f
                    labelView.animate().alpha(1f).setDuration(180L).start()
                } else {
                    labelView.alpha = 1f
                }
            }
            background = if (active) {
                BvComponents.roundedBg(
                    ColorRole.AccentSoft,
                    BvTheme.Radius.DOCK_INNER,
                )
            } else {
                null
            }
        }
    }

    private inner class VisibilityChip(val id: String) : LinearLayout(context) {
        val gripDots = DragGripDotsView(context)
        val labelView = TextView(context).apply {
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            gravity = Gravity.CENTER
            includeFontPadding = false
        }

        init {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER
            minimumHeight = dp(34)
            setPadding(dp(4), 0, dp(4), 0)
            addView(
                gripDots,
                LayoutParams(dp(7), dp(11)).apply {
                    marginEnd = dp(3)
                },
            )
            addView(labelView, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        }

        fun bind(title: String, itemVisible: Boolean, locked: Boolean) {
            labelView.text = if (locked) "$title·常" else title
            alpha = if (itemVisible) 1f else 0.72f
            background = BvComponents.roundedBg(
                if (itemVisible) ColorRole.AccentSoft else ColorRole.ControlFill,
                BvTheme.Radius.CONTROL,
                if (itemVisible) ColorRole.Accent else ColorRole.CardBorder,
            )
            val fgColor = BvTheme.color(if (itemVisible) ColorRole.AccentText else ColorRole.TextTertiary)
            gripDots.setDotColor(ColorUtils.setAlphaComponent(fgColor, (255f * 0.62f).roundToInt()))
            BvTheme.applyText(
                labelView,
                TextRole.Badge,
                if (itemVisible) ColorRole.AccentText else ColorRole.TextTertiary,
            )
            labelView.typeface = if (itemVisible) BvTheme.semiboldTypeface() else Typeface.DEFAULT
        }
    }

    private val headerHolder: SubpageHeaderHolder
    private val pinnedContainer: MaxWidthFrameLayout
    private val pinnedCol = LinearLayout(context)
    private val scrollWrap: MaxWidthFrameLayout
    private val scrollView = ScrollView(context)
    private val contentCol = LinearLayout(context)

    private val previewHeaderRow = LinearLayout(context)
    private val previewSectionLabel = TextView(context)
    private val previewModeStrip: SegmentedPillStrip<Boolean>
    private val previewCardHost = LinearLayout(context)
    private val previewStage = FrameLayout(context).apply {
        clipChildren = false
        clipToPadding = false
    }
    private val previewGlass = BvGlassView(context, radiusDp = BvTheme.Radius.DOCK).apply {
        enableLiveBlur = true
        customBackdropSource = previewStage
        setShadowEnabled(true)
    }
    private val previewDockRow = LinearLayout(context).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        clipChildren = false
        clipToPadding = false
    }
    private val statusSlotWrap = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.CENTER
    }
    private val statusTimeView = TextView(context).apply {
        maxLines = 1
        gravity = Gravity.CENTER
        includeFontPadding = false
    }
    private val statusBatteryView = BvBatteryView(context, onMedia = false)
    private val leftDividerWrap = FrameLayout(context)
    private val leftDividerLine = View(context)
    private val rightDividerWrap = FrameLayout(context)
    private val rightDividerLine = View(context)
    private val trailingSlotWrap = FrameLayout(context)
    private val navPreviewCells = LinkedHashMap<String, NavPreviewCell>()

    private val chipsHeaderRow = LinearLayout(context)
    private val chipsHeaderTitle = TextView(context)
    private val chipsHeaderHint = TextView(context)
    private val chipsRow = LinearLayout(context).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        clipChildren = false
        clipToPadding = false
    }
    private val chipViews = LinkedHashMap<String, VisibilityChip>()

    private val previewTimeFormat = SimpleDateFormat("HH:mm", Locale.getDefault())

    private val widgetsSectionLabel = TextView(context)
    private val widgetsCard = LinearLayout(context)
    private val statusTitleView = TextView(context)
    private val statusValueView = TextView(context)
    private val statusStrip: SegmentedPillStrip<DockStatusMode>
    private val statusHintView = TextView(context)
    private val widgetsDivider = View(context)
    private val trailingTitleView = TextView(context)
    private val trailingValueView = TextView(context)
    private val trailingStrip: SegmentedPillStrip<DockTrailingMode>

    private val resetCard = LinearLayout(context)
    private val resetBadge = FrameLayout(context)
    private val resetIcon = ImageView(context)
    private val resetTitle = TextView(context)

    private val localOrder = ArrayList<String>(BvDockConfig.CANONICAL_IDS)
    private var shownOrderIds: List<String> = emptyList()
    private var previewCapsule = false
    private var previewStageWidthPx = 0
    private var isDraggingOrder = false
    private var morphAnimator: ValueAnimator? = null
    private var morphSwapRunnable: Runnable? = null
    private var currentPreviewGlassRadiusDp = BvTheme.Radius.DOCK
    private var topInsetPx = 0
    private var bottomInsetPx = 0
    private var lastResponsiveW = 0

    // Shared horizontal drag-to-reorder state for BOTH live preview Dock and bottom chips bar
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
    private var activeDragZone: View? = null
    private var dragItemView: View? = null
    private var dragItemId: String = ""
    private var dragDownRawX = 0f
    private var dragDownRawY = 0f
    private var dragMaxAbsDelta = 0f
    private var dragStarted = false
    private var dragIdsProvider: () -> List<String> = { shownOrderIds }
    private var dragViewForId: (String) -> View? = { navPreviewCells[it] }
    private var dragLayoutRebuild: () -> Unit = {}
    private var dragTapHandler: ((String) -> Unit)? = null
    private val dragHoldRunnable = Runnable {
        if (!dragStarted && dragItemView != null) {
            beginHorizontalReorderDrag()
        }
    }

    init {
        isClickable = true
        BvDockConfig.init(context)
        localOrder.clear()
        localOrder.addAll(BvDockConfig.current().orderedIds)

        for (id in BvDockConfig.CANONICAL_IDS) {
            navPreviewCells[id] = NavPreviewCell(id)
        }
        leftDividerWrap.addView(leftDividerLine, LayoutParams(1, dp(20), Gravity.CENTER))
        rightDividerWrap.addView(rightDividerLine, LayoutParams(1, dp(20), Gravity.CENTER))

        val rootCol = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
        }

        headerHolder = BvComponents.createSubpageHeader(
            context = context,
            title = "导航栏自定义",
            detail = "",
            maxWidthDp = MAX_WIDTH_DP,
            onBack = onBack,
        )
        rootCol.addView(headerHolder.root)

        // Pinned preview + 5 visibility chips directly below header
        pinnedCol.orientation = LinearLayout.VERTICAL
        previewHeaderRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(BvTheme.Space.S4), 0, 0, dp(BvTheme.Space.S8))
        }
        previewSectionLabel.apply {
            text = "实时预览"
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        previewHeaderRow.addView(
            previewSectionLabel,
            LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f).apply {
                marginEnd = dp(8)
            },
        )
        previewModeStrip = SegmentedPillStrip(
            context = context,
            items = listOf(false to "标准", true to "胶囊"),
            selected = previewCapsule,
            compact = true,
            onSelect = { capsule ->
                if (previewCapsule != capsule) {
                    previewCapsule = capsule
                    rebuildPreviewDock(animateMorph = true)
                }
            },
        )
        previewHeaderRow.addView(
            previewModeStrip,
            LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT),
        )
        pinnedCol.addView(previewHeaderRow)

        previewCardHost.apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(10), dp(10), dp(10), dp(10))
            clipChildren = false
            clipToPadding = false
        }
        previewGlass.apply {
            clipChildren = false
            addView(
                previewDockRow,
                LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.MATCH_PARENT, Gravity.CENTER),
            )
        }
        previewStage.addView(
            previewGlass,
            LayoutParams(LayoutParams.WRAP_CONTENT, dp(54), Gravity.CENTER),
        )
        previewCardHost.addView(
            previewStage,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, dp(72)),
        )
        setupPreviewDragTouch()
        pinnedCol.addView(
            previewCardHost,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT),
        )

        chipsHeaderRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(BvTheme.Space.S4), 0, dp(BvTheme.Space.S4), 0)
        }
        chipsHeaderTitle.apply {
            text = "入口排序与显隐"
            maxLines = 1
        }
        chipsHeaderHint.apply {
            text = "拖动排序 · 点按显隐"
            maxLines = 1
        }
        chipsHeaderRow.addView(chipsHeaderTitle, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        chipsHeaderRow.addView(chipsHeaderHint)
        pinnedCol.addView(
            chipsHeaderRow,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = dp(12)
                bottomMargin = dp(6)
            },
        )

        // Single-row ordered drag+visibility chips directly beneath preview
        for (id in BvDockConfig.CANONICAL_IDS) {
            chipViews[id] = VisibilityChip(id)
        }
        rebuildChipsOrder()
        setupChipsDragAndTapTouch()
        pinnedCol.addView(
            chipsRow,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT),
        )

        pinnedContainer = MaxWidthFrameLayout(context, MAX_WIDTH_DP).apply {
            clipChildren = false
            clipToPadding = false
            addView(pinnedCol, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        }
        rootCol.addView(
            pinnedContainer,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT),
        )

        // Remaining controls inside ScrollView with scrollbar disabled
        scrollView.apply {
            isVerticalScrollBarEnabled = false
            clipToPadding = false
            layoutParams = LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f)
        }
        contentCol.orientation = LinearLayout.VERTICAL

        widgetsSectionLabel.apply {
            text = "附加组件"
            setPadding(dp(BvTheme.Space.S4), 0, 0, dp(BvTheme.Space.S8))
        }
        contentCol.addView(
            widgetsSectionLabel,
            LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = dp(14)
            },
        )

        val cfg = BvDockConfig.current()
        widgetsCard.orientation = LinearLayout.VERTICAL

        // 1. 左侧组件 (Status bar info)
        val statusBlock = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(BvTheme.Space.S16), dp(12), dp(BvTheme.Space.S16), dp(12))
        }
        val statusHeader = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        statusTitleView.text = "左侧组件"
        statusValueView.text = cfg.statusMode.label
        statusHeader.addView(statusTitleView, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        statusHeader.addView(statusValueView)
        statusBlock.addView(statusHeader)

        statusStrip = SegmentedPillStrip(
            context = context,
            items = DockStatusMode.entries.map { it to it.label },
            selected = cfg.statusMode,
            onSelect = { mode ->
                BvDockConfig.setStatusMode(mode)
            },
        )
        statusBlock.addView(
            statusStrip,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = dp(8)
            },
        )
        statusHintView.apply {
            text = hintForStatusMode(cfg.statusMode)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        statusBlock.addView(
            statusHintView,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = dp(6)
            },
        )
        widgetsCard.addView(statusBlock)

        widgetsCard.addView(
            widgetsDivider,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 1).apply {
                marginStart = dp(BvTheme.Space.S16)
                marginEnd = dp(BvTheme.Space.S16)
            },
        )

        // 2. 右侧快捷位 (Trailing tool slot)
        val trailingBlock = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(BvTheme.Space.S16), dp(12), dp(BvTheme.Space.S16), dp(12))
        }
        val trailingHeader = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        trailingTitleView.text = "右侧快捷位"
        trailingValueView.text = cfg.trailingMode.label
        trailingHeader.addView(trailingTitleView, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        trailingHeader.addView(trailingValueView)
        trailingBlock.addView(trailingHeader)

        trailingStrip = SegmentedPillStrip(
            context = context,
            items = DockTrailingMode.entries.map { it to it.label },
            selected = cfg.trailingMode,
            onSelect = { mode ->
                BvDockConfig.setTrailingMode(mode)
            },
        )
        trailingBlock.addView(
            trailingStrip,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = dp(8)
            },
        )
        widgetsCard.addView(trailingBlock)

        contentCol.addView(
            widgetsCard,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT),
        )

        // Reset defaults card (compact 48dp)
        resetCard.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(48)
            setPadding(dp(BvTheme.Space.S16), 0, dp(BvTheme.Space.S16), 0)
            isClickable = true
            isFocusable = true
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                BvDockConfig.resetDefaults()
                BvComponents.showToast(this@DockCustomizePage, "已恢复默认导航栏配置")
            }
        }
        resetIcon.apply {
            setImageResource(R.drawable.ic_refresh_20)
            scaleType = ImageView.ScaleType.FIT_CENTER
        }
        resetBadge.addView(resetIcon, LayoutParams(dp(18), dp(18), Gravity.CENTER))
        resetCard.addView(resetBadge, LinearLayout.LayoutParams(dp(30), dp(30)))
        resetTitle.text = "恢复默认配置"
        resetCard.addView(
            resetTitle,
            LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f).apply {
                marginStart = dp(BvTheme.Space.S12)
            },
        )
        contentCol.addView(
            resetCard,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = dp(12)
            },
        )

        scrollWrap = MaxWidthFrameLayout(context, MAX_WIDTH_DP).apply {
            addView(contentCol, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        }
        scrollView.addView(scrollWrap, ViewGroup.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        rootCol.addView(scrollView)
        addView(rootCol)

        applyTheme()
        syncFromConfig(BvDockConfig.current())
    }

    private fun setupPreviewDragTouch() {
        installHorizontalReorderTouch(
            zoneView = previewGlass,
            idsProvider = { shownOrderIds },
            viewForId = { navPreviewCells[it] },
            onRebuildAfterSwap = {
                rebuildChipsOrder()
                rebuildPreviewDock(orderedIds = localOrder, animateMorph = false)
            },
            onTapItem = null,
        )
    }

    private fun setupChipsDragAndTapTouch() {
        installHorizontalReorderTouch(
            zoneView = chipsRow,
            idsProvider = { localOrder },
            viewForId = { chipViews[it] },
            onRebuildAfterSwap = {
                rebuildChipsOrder()
                rebuildPreviewDock(orderedIds = localOrder, animateMorph = false)
            },
            onTapItem = { id ->
                val curVisible = BvDockConfig.isVisible(id)
                handleItemVisibilityToggle(id, !curVisible)
            },
        )
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun installHorizontalReorderTouch(
        zoneView: View,
        idsProvider: () -> List<String>,
        viewForId: (String) -> View?,
        onRebuildAfterSwap: () -> Unit,
        onTapItem: ((String) -> Unit)?,
    ) {
        zoneView.setOnTouchListener { _, ev ->
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    activeDragZone?.removeCallbacks(dragHoldRunnable)
                    dragStarted = false
                    dragMaxAbsDelta = 0f
                    val hit = findItemAt(ev.rawX, ev.rawY, idsProvider(), viewForId)
                    if (hit != null) {
                        activeDragZone = zoneView
                        dragItemId = hit.first
                        dragItemView = hit.second
                        dragDownRawX = ev.rawX
                        dragDownRawY = ev.rawY
                        dragIdsProvider = idsProvider
                        dragViewForId = viewForId
                        dragLayoutRebuild = onRebuildAfterSwap
                        dragTapHandler = onTapItem
                        zoneView.parent?.requestDisallowInterceptTouchEvent(true)
                        zoneView.postDelayed(dragHoldRunnable, 150L)
                        true
                    } else {
                        false
                    }
                }
                MotionEvent.ACTION_MOVE -> {
                    val item = dragItemView ?: return@setOnTouchListener false
                    val dx = ev.rawX - dragDownRawX
                    val dy = ev.rawY - dragDownRawY
                    dragMaxAbsDelta = maxOf(dragMaxAbsDelta, abs(dx), abs(dy))
                    if (!dragStarted) {
                        if (abs(dy) > touchSlop && abs(dy) > abs(dx) * 1.25f) {
                            cancelHorizontalReorderTracking()
                            return@setOnTouchListener false
                        }
                        if (abs(dx) >= touchSlop) {
                            activeDragZone?.removeCallbacks(dragHoldRunnable)
                            beginHorizontalReorderDrag()
                        }
                    }
                    if (dragStarted) {
                        item.translationX = ev.rawX - dragDownRawX
                        checkHorizontalReorderSwap(dragItemId, item, ev.rawX)
                        true
                    } else {
                        true
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    finishHorizontalReorderDrag(cancelled = ev.actionMasked == MotionEvent.ACTION_CANCEL)
                    true
                }
                else -> false
            }
        }
    }

    private fun cancelHorizontalReorderTracking() {
        activeDragZone?.removeCallbacks(dragHoldRunnable)
        activeDragZone?.parent?.requestDisallowInterceptTouchEvent(false)
        activeDragZone = null
        dragItemView = null
        dragItemId = ""
        dragStarted = false
    }

    private fun findItemAt(
        rawX: Float,
        rawY: Float,
        ids: List<String>,
        viewForId: (String) -> View?,
    ): Pair<String, View>? {
        val loc = IntArray(2)
        for (id in ids) {
            val v = viewForId(id) ?: continue
            if (v.visibility != VISIBLE || !v.isAttachedToWindow) continue
            v.getLocationOnScreen(loc)
            if (rawX >= loc[0] && rawX <= loc[0] + v.width && rawY >= loc[1] && rawY <= loc[1] + v.height) {
                return id to v
            }
        }
        return null
    }

    private fun beginHorizontalReorderDrag() {
        val item = dragItemView ?: return
        if (dragIdsProvider().size < 2) return
        dragStarted = true
        isDraggingOrder = true
        activeDragZone?.removeCallbacks(dragHoldRunnable)
        activeDragZone?.parent?.requestDisallowInterceptTouchEvent(true)
        item.elevation = BvTheme.dpF(6f)
        item.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
        if (!BvTheme.reduceMotion) {
            item.animate().cancel()
            item.animate().scaleX(1.07f).scaleY(1.07f).setDuration(120L).start()
        } else {
            item.scaleX = 1.07f
            item.scaleY = 1.07f
        }
    }

    private fun checkHorizontalReorderSwap(itemId: String, itemView: View, currentRawX: Float) {
        val visible = dragIdsProvider()
        val visIdx = visible.indexOf(itemId)
        if (visIdx < 0) return

        val loc = IntArray(2)
        itemView.getLocationOnScreen(loc)
        val dragCenterX = loc[0] + itemView.width * 0.5f

        val targetVisIdx = when {
            visIdx + 1 < visible.size -> {
                val nextView = dragViewForId(visible[visIdx + 1])
                if (nextView != null) {
                    nextView.getLocationOnScreen(loc)
                    val nextCenter = loc[0] + nextView.width * 0.5f
                    if (dragCenterX > nextCenter) visIdx + 1 else -1
                } else -1
            }
            else -> -1
        }.let { rightTarget ->
            if (rightTarget >= 0) rightTarget
            else if (visIdx - 1 >= 0) {
                val prevView = dragViewForId(visible[visIdx - 1])
                if (prevView != null) {
                    prevView.getLocationOnScreen(loc)
                    val prevCenter = loc[0] + prevView.width * 0.5f
                    if (dragCenterX < prevCenter) visIdx - 1 else -1
                } else -1
            } else -1
        }

        if (targetVisIdx < 0 || targetVisIdx == visIdx) return
        val neighborId = visible[targetVisIdx]
        val neighborView = dragViewForId(neighborId) ?: return

        val slotDeltaPx = (neighborView.left - itemView.left).toFloat()
        val fromFullIdx = localOrder.indexOf(itemId)
        val toFullIdx = localOrder.indexOf(neighborId)
        if (fromFullIdx < 0 || toFullIdx < 0) return
        Collections.swap(localOrder, fromFullIdx, toFullIdx)

        dragDownRawX += slotDeltaPx
        itemView.translationX = currentRawX - dragDownRawX
        neighborView.animate().cancel()
        neighborView.translationX += slotDeltaPx
        dragLayoutRebuild()
        if (!BvTheme.reduceMotion) {
            neighborView.animate()
                .translationX(0f)
                .setDuration(160L)
                .setInterpolator(DecelerateInterpolator())
                .start()
        } else {
            neighborView.translationX = 0f
        }
        itemView.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
    }

    private fun finishHorizontalReorderDrag(cancelled: Boolean) {
        activeDragZone?.removeCallbacks(dragHoldRunnable)
        activeDragZone?.parent?.requestDisallowInterceptTouchEvent(false)
        val item = dragItemView
        val itemId = dragItemId
        val wasDragging = dragStarted
        val tapHandler = dragTapHandler
        val isTap = !cancelled && !wasDragging && dragMaxAbsDelta < touchSlop && itemId.isNotEmpty()
        activeDragZone = null
        dragItemView = null
        dragItemId = ""
        dragStarted = false
        isDraggingOrder = false

        if (item != null) {
            if (wasDragging && !BvTheme.reduceMotion) {
                item.animate().cancel()
                item.animate()
                    .translationX(0f)
                    .scaleX(1f)
                    .scaleY(1f)
                    .setDuration(180L)
                    .setInterpolator(SPRING_INTERPOLATOR)
                    .withEndAction { item.elevation = 0f }
                    .start()
            } else {
                item.animate().cancel()
                item.translationX = 0f
                item.scaleX = 1f
                item.scaleY = 1f
                item.elevation = 0f
            }
        }
        if (wasDragging) {
            BvDockConfig.setOrder(localOrder.toList())
        } else if (isTap) {
            tapHandler?.invoke(itemId)
        }
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        BvTheme.addListener(this)
        BvBackgroundManager.addListener(this)
        BvDockConfig.addListener(this)
        applyTheme()
        syncFromConfig(BvDockConfig.current())
        updateResponsiveWidth(width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels)
    }

    override fun onDetachedFromWindow() {
        morphAnimator?.cancel()
        morphAnimator = null
        morphSwapRunnable?.let { previewGlass.removeCallbacks(it) }
        morphSwapRunnable = null
        activeDragZone?.removeCallbacks(dragHoldRunnable)
        BvTheme.removeListener(this)
        BvBackgroundManager.removeListener(this)
        BvDockConfig.removeListener(this)
        super.onDetachedFromWindow()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w > 0 && w != lastResponsiveW) {
            lastResponsiveW = w
            post {
                if (isAttachedToWindow) {
                    updateResponsiveWidth(w)
                    requestLayout()
                }
            }
        }
    }

    fun applyInsets(topPx: Int, bottomPx: Int) {
        topInsetPx = topPx
        bottomInsetPx = bottomPx
        updateResponsiveWidth(width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels)
    }

    override fun onPanelThemeChanged() {
        applyTheme()
    }

    override fun onThemeChanged(dark: Boolean) {
        applyTheme()
    }

    override fun onBackgroundChanged() {
        applyTheme()
    }

    override fun onDockConfigChanged(config: DockCustomConfig) {
        if (!isDraggingOrder) {
            syncFromConfig(config)
        }
    }

    override fun canInteractivePopAt(x: Float, y: Float): Boolean {
        if (isDraggingOrder) return false
        if (x <= BvTheme.dpF(28f)) return true
        if (isHitOnView(previewCardHost, x, y) ||
            isHitOnView(chipsRow, x, y) ||
            isHitOnView(statusStrip, x, y) ||
            isHitOnView(trailingStrip, x, y)
        ) {
            return false
        }
        return true
    }

    private fun isHitOnView(target: View, localX: Float, localY: Float): Boolean {
        if (!target.isShown) return false
        val targetLoc = IntArray(2)
        val selfLoc = IntArray(2)
        target.getLocationInWindow(targetLoc)
        getLocationInWindow(selfLoc)
        val wx = localX + selfLoc[0]
        val wy = localY + selfLoc[1]
        return wx >= targetLoc[0] &&
            wx <= targetLoc[0] + target.width &&
            wy >= targetLoc[1] &&
            wy <= targetLoc[1] + target.height
    }

    private fun handleItemVisibilityToggle(id: String, visible: Boolean) {
        val ok = BvDockConfig.setItemVisible(id, visible)
        if (!ok) {
            val msg = if (id == "me") {
                "「我的」为常驻入口，不可隐藏"
            } else {
                "导航栏至少保留 2 个入口"
            }
            BvComponents.showToast(this, msg, isError = true)
        }
    }

    private fun hintForStatusMode(mode: DockStatusMode): String = when (mode) {
        DockStatusMode.AUTO -> "宽屏与竖栏自动显示，手机窄屏自动隐藏"
        DockStatusMode.TIME_AND_BATTERY -> "左侧始终显示时间与电量"
        DockStatusMode.TIME_ONLY -> "左侧仅显示当前时间"
        DockStatusMode.BATTERY_ONLY -> "左侧仅显示实时电量"
        DockStatusMode.OFF -> "关闭左侧状态展示"
    }

    private fun syncFromConfig(config: DockCustomConfig) {
        localOrder.clear()
        localOrder.addAll(config.orderedIds)
        statusValueView.text = config.statusMode.label
        statusStrip.setSelected(config.statusMode)
        statusHintView.text = hintForStatusMode(config.statusMode)
        trailingValueView.text = config.trailingMode.label
        trailingStrip.setSelected(config.trailingMode)
        rebuildChipsOrder()
        updateChipsState(config.hiddenIds)
        rebuildPreviewDock(config.orderedIds, config.hiddenIds, config.statusMode, config.trailingMode, animateMorph = false)
    }

    private fun rebuildChipsOrder() {
        val ordered = localOrder.filter { chipViews.containsKey(it) }
        for (i in chipsRow.childCount - 1 downTo 0) {
            val c = chipsRow.getChildAt(i)
            if (c !is VisibilityChip || c.id !in ordered) {
                chipsRow.removeViewAt(i)
            }
        }
        ordered.forEachIndexed { idx, id ->
            val chip = chipViews[id] ?: return@forEachIndexed
            val lp = (chip.layoutParams as? LinearLayout.LayoutParams)
                ?: LinearLayout.LayoutParams(0, dp(34), 1f)
            lp.width = 0
            lp.height = dp(34)
            lp.weight = 1f
            lp.marginEnd = if (idx < ordered.lastIndex) dp(6) else 0
            val curIdx = chipsRow.indexOfChild(chip)
            if (curIdx < 0) {
                chipsRow.addView(chip, idx.coerceAtMost(chipsRow.childCount), lp)
            } else if (curIdx != idx) {
                chipsRow.removeViewAt(curIdx)
                chipsRow.addView(chip, idx.coerceAtMost(chipsRow.childCount), lp)
            } else {
                chip.layoutParams = lp
            }
        }
    }

    private fun updateChipsState(hiddenIds: Set<String>) {
        for (id in localOrder) {
            val meta = navMetaById[id] ?: continue
            val chip = chipViews[id] ?: continue
            chip.bind(title = meta.title, itemVisible = id !in hiddenIds, locked = (id == "me"))
        }
    }

    private fun rebuildPreviewDock(
        orderedIds: List<String> = localOrder,
        hiddenIds: Set<String> = BvDockConfig.current().hiddenIds,
        statusMode: DockStatusMode = BvDockConfig.current().statusMode,
        trailingMode: DockTrailingMode = BvDockConfig.current().trailingMode,
        animateMorph: Boolean = false,
    ) {
        val capsule = previewCapsule

        val userVisible = orderedIds.filter { it !in hiddenIds }
        val shownIds = if (capsule) {
            if (userVisible.size > 4) userVisible.filter { it != "me" }.take(4) else userVisible
        } else {
            userVisible
        }
        shownOrderIds = shownIds

        val nowText = previewTimeFormat.format(Date())
        val availStageW = (previewCardHost.width - previewCardHost.paddingLeft - previewCardHost.paddingRight).takeIf { it > 0 }
            ?: previewStageWidthPx.takeIf { it > 0 }
            ?: (resources.displayMetrics.widthPixels - dp(2 * BvTheme.Layout.EDGE_COMPACT + 24)).coerceAtLeast(dp(220))
        val availStageDp = availStageW / resources.displayMetrics.density.coerceAtLeast(1f)
        val widePreview = resources.configuration.screenWidthDp >= 500 || availStageDp >= 460f
        val narrowPhoneBar = !widePreview && !capsule

        val targetRadiusDp = if (narrowPhoneBar) 24f else BvTheme.Radius.DOCK
        statusBatteryView.setCompactStyle(narrowPhoneBar)
        val targetGlassH = dp(if (capsule) 48 else if (narrowPhoneBar) 54 else 56)

        val showStatus = !capsule && when (statusMode) {
            DockStatusMode.AUTO -> widePreview
            DockStatusMode.OFF -> false
            else -> true
        }
        val compactStage = availStageDp < 380f
        val effectivePadH = dp(if (capsule) 6 else if (narrowPhoneBar) 11 else if (compactStage) 8 else 10)
        val padV = dp(4)

        val statusW = if (showStatus) {
            when (statusMode) {
                DockStatusMode.TIME_ONLY -> dp(if (narrowPhoneBar) 38 else 40)
                DockStatusMode.BATTERY_ONLY -> dp(if (narrowPhoneBar) 36 else 38)
                else -> dp(if (narrowPhoneBar) 42 else if (compactStage) 46 else 52)
            }
        } else {
            0
        }
        val hasTrailing = !capsule && trailingMode != DockTrailingMode.NONE
        val trailingW = if (hasTrailing) {
            when (trailingMode) {
                DockTrailingMode.THEME -> dp(34)
                DockTrailingMode.BATTERY -> dp(if (narrowPhoneBar) 36 else 42)
                DockTrailingMode.TIME -> dp(if (narrowPhoneBar) 38 else 42)
                else -> dp(42)
            }
        } else {
            0
        }
        val dividerW = dp(if (narrowPhoneBar) 7 else 5)
        val dividerGap = if (narrowPhoneBar) 0 else dp(2)
        val navGap = dp(if (narrowPhoneBar) 1 else 2)
        val fixedW = effectivePadH * 2 +
            (if (showStatus) statusW + (if (narrowPhoneBar) 0 else dp(2)) + dividerW + dividerGap else 0) +
            (if (hasTrailing) dividerW + dividerGap + trailingW else 0) +
            maxOf(0, shownIds.size - 1) * navGap
        val itemW = if (capsule) {
            dp(40)
        } else {
            ((availStageW - dp(4) - fixedW) / shownIds.size.coerceAtLeast(1)).coerceIn(dp(34), dp(52))
        }
        val itemH = dp(if (capsule) 40 else if (narrowPhoneBar) 44 else 46)

        val desiredChildren = ArrayList<Pair<View, LinearLayout.LayoutParams>>(shownIds.size + 4)
        if (showStatus) {
            desiredChildren.add(
                statusSlotWrap to LinearLayout.LayoutParams(statusW, LinearLayout.LayoutParams.MATCH_PARENT).apply {
                    marginEnd = if (narrowPhoneBar) 0 else dp(2)
                },
            )
            desiredChildren.add(
                leftDividerWrap to LinearLayout.LayoutParams(dividerW, LinearLayout.LayoutParams.MATCH_PARENT).apply {
                    marginEnd = dividerGap
                },
            )
        }
        shownIds.forEachIndexed { idx, id ->
            val cell = navPreviewCells[id] ?: return@forEachIndexed
            val hasNextNav = idx < shownIds.lastIndex
            val hasMargin = if (narrowPhoneBar) hasNextNav else (hasNextNav || hasTrailing)
            desiredChildren.add(
                cell to LinearLayout.LayoutParams(itemW, itemH).apply {
                    if (hasMargin) marginEnd = navGap
                },
            )
        }
        if (hasTrailing) {
            desiredChildren.add(
                rightDividerWrap to LinearLayout.LayoutParams(dividerW, LinearLayout.LayoutParams.MATCH_PARENT).apply {
                    marginEnd = dividerGap
                },
            )
            desiredChildren.add(
                trailingSlotWrap to LinearLayout.LayoutParams(trailingW, LinearLayout.LayoutParams.MATCH_PARENT),
            )
        }

        fun commitRowContents(fadeLabels: Boolean) {
            previewGlass.setPadding(effectivePadH, padV, effectivePadH, padV)
            updateStatusSlotContent(statusMode, nowText, narrowPhoneBar)
            updateTrailingSlotContent(trailingMode, nowText, narrowPhoneBar)
            leftDividerLine.setBackgroundColor(BvTheme.color(ColorRole.DockDivider))
            rightDividerLine.setBackgroundColor(BvTheme.color(ColorRole.DockDivider))

            shownIds.forEachIndexed { idx, id ->
                val cell = navPreviewCells[id] ?: return@forEachIndexed
                val meta = navMetaById[id] ?: return@forEachIndexed
                cell.bindAppearance(meta, active = (idx == 0), capsule = capsule, narrowBar = narrowPhoneBar, animateLabel = fadeLabels)
            }

            val desiredViews = desiredChildren.map { it.first }
            for (i in previewDockRow.childCount - 1 downTo 0) {
                val child = previewDockRow.getChildAt(i)
                if (child !in desiredViews) {
                    previewDockRow.removeViewAt(i)
                }
            }
            desiredChildren.forEachIndexed { targetIdx, (child, lp) ->
                val curIdx = previewDockRow.indexOfChild(child)
                if (curIdx < 0) {
                    previewDockRow.addView(child, targetIdx.coerceAtMost(previewDockRow.childCount), lp)
                } else if (curIdx != targetIdx) {
                    previewDockRow.removeViewAt(curIdx)
                    previewDockRow.addView(child, targetIdx.coerceAtMost(previewDockRow.childCount), lp)
                } else {
                    child.layoutParams = lp
                }
            }
        }

        val targetRowContentW = desiredChildren.sumOf { (_, lp) -> lp.width + lp.marginEnd }
        val targetGlassW = (targetRowContentW + effectivePadH * 2).coerceAtLeast(dp(80))

        val curGlassLp = previewGlass.layoutParams as? FrameLayout.LayoutParams ?: FrameLayout.LayoutParams(
            targetGlassW,
            targetGlassH,
            Gravity.CENTER,
        )
        val startW = previewGlass.width.takeIf { it > 0 } ?: targetGlassW
        val startH = previewGlass.height.takeIf { it > 0 } ?: targetGlassH
        val startRadiusDp = currentPreviewGlassRadiusDp

        morphAnimator?.cancel()
        morphAnimator = null
        morphSwapRunnable?.let { previewGlass.removeCallbacks(it) }
        morphSwapRunnable = null
        previewDockRow.animate().cancel()

        if (animateMorph && !BvTheme.reduceMotion && isAttachedToWindow && previewGlass.width > 0 &&
            (startW != targetGlassW || startH != targetGlassH)
        ) {
            previewDockRow.animate()
                .alpha(0f)
                .scaleX(0.95f)
                .scaleY(0.95f)
                .setDuration(85L)
                .start()

            val swapTask = Runnable {
                morphSwapRunnable = null
                commitRowContents(fadeLabels = false)
                previewDockRow.animate().cancel()
                previewDockRow.alpha = 0f
                previewDockRow.scaleX = 0.95f
                previewDockRow.scaleY = 0.95f
                previewDockRow.animate()
                    .alpha(1f)
                    .scaleX(1f)
                    .scaleY(1f)
                    .setDuration(175L)
                    .setInterpolator(SPRING_INTERPOLATOR)
                    .start()
            }
            morphSwapRunnable = swapTask
            previewGlass.postDelayed(swapTask, 85L)

            var cancelled = false
            morphAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
                duration = 280L
                interpolator = SPRING_INTERPOLATOR
                addUpdateListener { anim ->
                    val f = anim.animatedFraction
                    curGlassLp.width = (startW + (targetGlassW - startW) * f).roundToInt().coerceAtLeast(1)
                    curGlassLp.height = (startH + (targetGlassH - startH) * f).roundToInt().coerceAtLeast(1)
                    curGlassLp.gravity = Gravity.CENTER
                    previewGlass.layoutParams = curGlassLp
                    val r = startRadiusDp + (targetRadiusDp - startRadiusDp) * f
                    currentPreviewGlassRadiusDp = r
                    previewGlass.setGlassRadiusDp(r)
                }
                addListener(object : AnimatorListenerAdapter() {
                    override fun onAnimationCancel(animation: Animator) { cancelled = true }
                    override fun onAnimationEnd(animation: Animator) {
                        if (morphAnimator === animation) morphAnimator = null
                        if (!cancelled) {
                            currentPreviewGlassRadiusDp = targetRadiusDp
                            previewGlass.setGlassRadiusDp(targetRadiusDp)
                            curGlassLp.width = LayoutParams.WRAP_CONTENT
                            curGlassLp.height = targetGlassH
                            curGlassLp.gravity = Gravity.CENTER
                            previewGlass.layoutParams = curGlassLp
                        }
                    }
                })
                start()
            }
        } else {
            previewDockRow.alpha = 1f
            previewDockRow.scaleX = 1f
            previewDockRow.scaleY = 1f
            currentPreviewGlassRadiusDp = targetRadiusDp
            previewGlass.setGlassRadiusDp(targetRadiusDp)
            commitRowContents(fadeLabels = animateMorph)
            curGlassLp.width = LayoutParams.WRAP_CONTENT
            curGlassLp.height = targetGlassH
            curGlassLp.gravity = Gravity.CENTER
            previewGlass.layoutParams = curGlassLp
        }
    }

    private fun updateStatusSlotContent(statusMode: DockStatusMode, nowText: String, compact: Boolean) {
        statusSlotWrap.removeAllViews()
        if (statusMode != DockStatusMode.BATTERY_ONLY) {
            statusTimeView.text = nowText
            if (compact) {
                BvTheme.applyText(statusTimeView, TextRole.DockLabel, ColorRole.TextPrimary, monospacedDigits = true)
                statusTimeView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
                statusTimeView.typeface = BvTheme.semiboldTypeface()
            } else {
                BvTheme.applyText(statusTimeView, TextRole.Meta, ColorRole.TextPrimary, monospacedDigits = true)
            }
            statusSlotWrap.addView(statusTimeView)
        }
        if (statusMode != DockStatusMode.TIME_ONLY) {
            statusBatteryView.setCompactStyle(compact)
            statusBatteryView.applyTheme()
            statusSlotWrap.addView(
                statusBatteryView,
                LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, dp(if (compact) 14 else 16)).apply {
                    if (statusMode != DockStatusMode.BATTERY_ONLY) topMargin = dp(2)
                },
            )
        }
    }

    private fun updateTrailingSlotContent(trailingMode: DockTrailingMode, nowText: String, compact: Boolean) {
        trailingSlotWrap.removeAllViews()
        when (trailingMode) {
            DockTrailingMode.THEME -> {
                val icon = BvComponents.createIconView(
                    context,
                    if (BvTheme.isDark) R.drawable.ic_sun_20 else R.drawable.ic_moon_20,
                    if (compact) 19 else 18,
                    ColorRole.TextSecondary,
                )
                trailingSlotWrap.addView(icon, LayoutParams(dp(if (compact) 19 else 18), dp(if (compact) 19 else 18), Gravity.CENTER))
            }
            DockTrailingMode.BATTERY -> {
                val bat = BvBatteryView(context, onMedia = false).apply {
                    setCompactStyle(compact)
                    applyTheme()
                }
                trailingSlotWrap.addView(bat, LayoutParams(LayoutParams.WRAP_CONTENT, dp(if (compact) 14 else 16), Gravity.CENTER))
            }
            DockTrailingMode.TIME -> {
                val tv = TextView(context).apply {
                    text = nowText
                    maxLines = 1
                    gravity = Gravity.CENTER
                    includeFontPadding = false
                    if (compact) {
                        BvTheme.applyText(this, TextRole.DockLabel, ColorRole.TextPrimary, monospacedDigits = true)
                        setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
                        typeface = BvTheme.semiboldTypeface()
                    } else {
                        BvTheme.applyText(this, TextRole.Meta, ColorRole.TextPrimary, monospacedDigits = true)
                    }
                }
                trailingSlotWrap.addView(tv, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER))
            }
            DockTrailingMode.TIME_AND_BATTERY -> {
                val stack = LinearLayout(context).apply {
                    orientation = LinearLayout.VERTICAL
                    gravity = Gravity.CENTER
                }
                val tv = TextView(context).apply {
                    text = nowText
                    maxLines = 1
                    gravity = Gravity.CENTER
                    includeFontPadding = false
                    BvTheme.applyText(this, TextRole.DockLabel, ColorRole.TextPrimary, monospacedDigits = true)
                    setTextSize(TypedValue.COMPLEX_UNIT_SP, 10f)
                }
                val bat = BvBatteryView(context, onMedia = false).apply {
                    setCompactStyle(compact)
                    applyTheme()
                }
                stack.addView(tv)
                stack.addView(
                    bat,
                    LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, dp(if (compact) 14 else 16)).apply {
                        topMargin = dp(2)
                    },
                )
                trailingSlotWrap.addView(stack, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER))
            }
            DockTrailingMode.NONE -> {}
        }
    }

    private fun updateResponsiveWidth(widthPx: Int) {
        if (widthPx <= 0) return
        val side = if (widthPx >= dp(760)) dp(BvTheme.Layout.EDGE_WIDE) else dp(BvTheme.Layout.EDGE_COMPACT)
        headerHolder.root.setPadding(side, topInsetPx + dp(BvTheme.Space.S12), side, dp(BvTheme.Space.S8))
        pinnedContainer.setPadding(side, dp(BvTheme.Space.S4), side, 0)
        scrollView.setPadding(side, 0, side, bottomInsetPx + dp(BvTheme.Space.S24))
        val targetW = minOf(dp(MAX_WIDTH_DP), (widthPx - side * 2).coerceAtLeast(dp(260)))
        val nextStageW = (targetW - dp(24)).coerceAtLeast(dp(220))
        if (previewStageWidthPx != nextStageW) {
            previewStageWidthPx = nextStageW
            rebuildPreviewDock(animateMorph = false)
        }
    }

    private fun applyPreviewStageBackdrop() {
        val r = BvTheme.dpF(BvTheme.Radius.COVER)
        previewStage.outlineProvider = object : android.view.ViewOutlineProvider() {
            override fun getOutline(view: View, outline: android.graphics.Outline) {
                if (view.width > 0 && view.height > 0) {
                    outline.setRoundRect(0, 0, view.width, view.height, r)
                }
            }
        }
        previewStage.clipToOutline = true
        BvBackgroundManager.applyOpaquePageBackdrop(previewStage)
    }

    private fun applyTheme() {
        BvBackgroundManager.applyOpaquePageBackdrop(this)
        BvComponents.applySubpageHeaderTheme(headerHolder)

        BvTheme.applyText(previewSectionLabel, TextRole.CommentMeta, ColorRole.TextSecondary)
        previewModeStrip.applyTheme()
        BvComponents.styleSurfaceCard(previewCardHost, BvTheme.Radius.SURFACE)
        applyPreviewStageBackdrop()
        previewGlass.applyTheme()
        BvTheme.applyText(chipsHeaderTitle, TextRole.CommentMeta, ColorRole.TextSecondary)
        BvTheme.applyText(chipsHeaderHint, TextRole.Micro, ColorRole.TextTertiary)
        rebuildChipsOrder()
        updateChipsState(BvDockConfig.current().hiddenIds)
        rebuildPreviewDock(animateMorph = false)

        BvTheme.applyText(widgetsSectionLabel, TextRole.CommentMeta, ColorRole.TextSecondary)
        BvComponents.styleSurfaceCard(widgetsCard, BvTheme.Radius.SURFACE)
        BvTheme.applyText(statusTitleView, TextRole.SettingTitle, ColorRole.TextPrimary)
        BvTheme.applyText(statusValueView, TextRole.Meta, ColorRole.TextSecondary)
        statusStrip.applyTheme()
        BvTheme.applyText(statusHintView, TextRole.Micro, ColorRole.TextTertiary)
        widgetsDivider.setBackgroundColor(BvTheme.color(ColorRole.Separator))
        BvTheme.applyText(trailingTitleView, TextRole.SettingTitle, ColorRole.TextPrimary)
        BvTheme.applyText(trailingValueView, TextRole.Meta, ColorRole.TextSecondary)
        trailingStrip.applyTheme()

        BvComponents.styleSurfaceCard(resetCard, BvTheme.Radius.SURFACE)
        BvComponents.applyIconBadgeTheme(resetBadge, resetIcon, tintRole = ColorRole.AccentText)
        BvTheme.applyText(resetTitle, TextRole.SettingTitle, ColorRole.AccentText)
    }

    private fun dp(v: Int): Int = BvTheme.dp(v)
}
