package com.dsh.bilinative.ui.settings

import android.Manifest
import android.animation.ValueAnimator
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import com.dsh.bilinative.R
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.theme.BvThemeScheduler
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.BvDialog
import com.dsh.bilinative.ui.common.BvInlineTimeWheelView
import com.dsh.bilinative.ui.common.CollapsibleHeaderHelper
import com.dsh.bilinative.ui.common.MaxWidthFrameLayout
import com.dsh.bilinative.ui.common.PanelContentView
import com.dsh.bilinative.ui.common.PopInterceptable
import com.dsh.bilinative.ui.common.SubpageHeaderHolder

/**
 * 1:1 port of iOS `BNThemeScheduleViewController`:
 * - Header title `"自动切换深浅"` (`maxWidth = 820dp`)
 * - Single grouped `12dp` surface card (`关闭（手动切换）` / `自定义时间` / `日落到日出`)
 *   with `moon`/`clock`/`sun` badges; `ic_check_20` visible ONLY on the active row (`GONE` otherwise)
 * - Conditional `"定时计划"` section (`22:00` / `07:00` defaults) with inline expandable 24h TimePicker rows
 * - Conditional `"日落与日出"` section (`今日日出` / `今日日落` incl. 极昼/极夜, `位置来源`, `更新当前位置`)
 * - Live `nextTransitionSummary` footer
 */
class ThemeSchedulePage(
    context: Context,
    private val onBack: () -> Unit,
    private val inlineCardMode: Boolean = false,
    private val onContentHeightChanged: (() -> Unit)? = null,
) : FrameLayout(context),
    PanelContentView,
    PopInterceptable,
    BvTheme.ThemeListener,
    BvThemeScheduler.Listener,
    BvBackgroundManager.Listener {

    private companion object {
        const val MAX_WIDTH_DP = 820
        const val ROW_HEIGHT_DP = 52
        const val PREF_NAME = "biliview_prefs"
        const val KEY_LOC_PERM_ASKED = "BVLocPermAsked"
        val SPRING_INTERPOLATOR = PathInterpolator(0.22f, 1f, 0.36f, 1f)
    }

    private data class ModeRowHolder(
        val mode: Int,
        val root: LinearLayout,
        val badge: FrameLayout,
        val icon: ImageView,
        val title: TextView,
        val checkIcon: ImageView,
        val divider: View,
    )

    private data class DetailRowHolder(
        val root: LinearLayout,
        val badge: FrameLayout,
        val icon: ImageView,
        val title: TextView,
        val value: TextView,
        val chevron: ImageView?,
        val divider: View,
        val monospacedValue: Boolean,
        val accentTitle: Boolean,
        val timePill: Boolean = false,
    )

    private val headerHolder: SubpageHeaderHolder?
    private val headerHelper: CollapsibleHeaderHelper?
    private val inlineHeaderRow = LinearLayout(context)
    private val inlineBackBtn = ImageView(context)
    private val inlineTitleView = TextView(context)
    private val inlineHeaderDivider = View(context)
    private val scrollView = ScrollView(context)
    private val contentCol = LinearLayout(context)

    private val modeLabel = TextView(context)
    private val modeCard = LinearLayout(context)
    private val modeRows = ArrayList<ModeRowHolder>()

    private val customSection = LinearLayout(context)
    private val customTopDivider = View(context)
    private val customLabel = TextView(context)
    private val customCard = LinearLayout(context)
    private lateinit var darkTimeRow: DetailRowHolder
    private lateinit var darkPickerWrap: FrameLayout
    private lateinit var darkWheel: BvInlineTimeWheelView
    private lateinit var darkPickerDivider: View
    private lateinit var lightTimeRow: DetailRowHolder
    private lateinit var lightPickerWrap: FrameLayout
    private lateinit var lightWheel: BvInlineTimeWheelView
    private var expandedPicker = 0 // 0=none, 1=dark, 2=light
    private var pickerAnimator: ValueAnimator? = null
    private var sectionAnimator: ValueAnimator? = null
    private var lastSyncedMode: Int = BvThemeScheduler.mode
    private var suppressSchedulerCallback = false

    private val sunSection = LinearLayout(context)
    private val sunTopDivider = View(context)
    private val sunLabel = TextView(context)
    private val sunCard = LinearLayout(context)
    private lateinit var sunriseRow: DetailRowHolder
    private lateinit var sunsetRow: DetailRowHolder
    private lateinit var locationStatusRow: DetailRowHolder
    private lateinit var refreshLocationRow: DetailRowHolder

    private val footerLabel = TextView(context)

    private var topInsetPx = 0
    private var bottomInsetPx = 0

    init {
        if (inlineCardMode) {
            headerHolder = null
            headerHelper = null
            contentCol.orientation = LinearLayout.VERTICAL

            inlineHeaderRow.apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                minimumHeight = dp(48)
                setPadding(dp(BvTheme.Space.S8), dp(BvTheme.Space.S4), dp(BvTheme.Space.S16), dp(BvTheme.Space.S4))
            }
            inlineBackBtn.apply {
                setImageResource(R.drawable.ic_chevron_left_20)
                scaleType = ImageView.ScaleType.FIT_CENTER
                setPadding(dp(10), dp(10), dp(10), dp(10))
                BvComponents.applyPressFeedback(this)
                setOnClickListener { onBack() }
            }
            inlineHeaderRow.addView(inlineBackBtn, LinearLayout.LayoutParams(dp(40), dp(40)))
            inlineTitleView.apply {
                text = "自动切换深浅"
                maxLines = 1
            }
            inlineHeaderRow.addView(inlineTitleView, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginStart = dp(BvTheme.Space.S4)
            })
            contentCol.addView(inlineHeaderRow, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ))
            contentCol.addView(inlineHeaderDivider, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 1))

            buildModeSection()
            buildCustomSection()
            buildSunSection()

            footerLabel.setPadding(dp(BvTheme.Space.S16), dp(BvTheme.Space.S8), dp(BvTheme.Space.S16), dp(BvTheme.Space.S12))
            contentCol.addView(footerLabel, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ))
            addView(contentCol, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        } else {
            val hdr = BvComponents.createSubpageHeader(
                context = context,
                title = "自动切换深浅",
                detail = "",
                maxWidthDp = MAX_WIDTH_DP,
                onBack = onBack,
            )
            headerHolder = hdr
            val helper = CollapsibleHeaderHelper(hdr.root, extraGapDp = 4)
            headerHelper = helper

            scrollView.apply {
                isVerticalScrollBarEnabled = false
                isFillViewport = true
                clipToPadding = false
                layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
            }
            val scrollWrap = MaxWidthFrameLayout(context, MAX_WIDTH_DP)
            contentCol.apply {
                orientation = LinearLayout.VERTICAL
                layoutParams = FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.WRAP_CONTENT,
                    Gravity.CENTER_HORIZONTAL
                )
            }

            buildModeSection()
            buildCustomSection()
            buildSunSection()

            footerLabel.setPadding(dp(BvTheme.Space.S4), dp(BvTheme.Space.S12), dp(BvTheme.Space.S4), 0)
            contentCol.addView(footerLabel, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ))

            scrollWrap.addView(contentCol)
            scrollView.addView(scrollWrap)
            addView(scrollView)
            addView(hdr.root, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.TOP))
            helper.attachScrollView(scrollView)
        }

        applyTheme()
        syncFromScheduler()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        BvTheme.addListener(this)
        BvThemeScheduler.addListener(this)
        BvBackgroundManager.addListener(this)
        applyTheme()
        syncFromScheduler()
        updateResponsiveWidth(width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels)
    }

    override fun onDetachedFromWindow() {
        pickerAnimator?.cancel()
        pickerAnimator = null
        sectionAnimator?.cancel()
        sectionAnimator = null
        BvTheme.removeListener(this)
        BvThemeScheduler.removeListener(this)
        BvBackgroundManager.removeListener(this)
        super.onDetachedFromWindow()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (!inlineCardMode && w > 0 && w != oldw) {
            headerHelper?.reset()
            post { if (isAttachedToWindow) updateResponsiveWidth(w) }
        }
    }

    override fun onPanelThemeChanged() {
        applyTheme()
    }

    override fun onThemeChanged(isDark: Boolean) {
        applyTheme()
    }

    override fun onThemeScheduleChanged() {
        if (!suppressSchedulerCallback) {
            syncFromScheduler(animateModeTransition = false)
        }
    }

    override fun onBackgroundChanged() {
        applyTheme()
    }

    override fun canInteractivePopAt(x: Float, y: Float): Boolean {
        if (expandedPicker != 0 && BvThemeScheduler.mode == BvThemeScheduler.MODE_CUSTOM) {
            val activeWheel: View = if (expandedPicker == 1) darkWheel else lightWheel
            if (activeWheel.isShown) {
                val loc = IntArray(2)
                val myLoc = IntArray(2)
                activeWheel.getLocationInWindow(loc)
                getLocationInWindow(myLoc)
                val wx = x + myLoc[0]
                val wy = y + myLoc[1]
                if (wx >= loc[0] && wx <= loc[0] + activeWheel.width &&
                    wy >= loc[1] && wy <= loc[1] + activeWheel.height
                ) {
                    return false
                }
            }
        }
        return true
    }

    fun applyInsets(topPx: Int, bottomPx: Int) {
        topInsetPx = topPx
        bottomInsetPx = bottomPx
        updateResponsiveWidth(width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels)
    }

    private fun buildModeSection() {
        modeLabel.apply {
            text = "切换方式"
            if (inlineCardMode) {
                setPadding(dp(BvTheme.Space.S16), dp(BvTheme.Space.S12), dp(BvTheme.Space.S16), dp(BvTheme.Space.S4))
            } else {
                setPadding(dp(BvTheme.Space.S4), 0, 0, dp(BvTheme.Space.S8))
            }
        }
        contentCol.addView(modeLabel)

        modeCard.orientation = LinearLayout.VERTICAL
        contentCol.addView(modeCard, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ))

        val specs = listOf(
            Triple(BvThemeScheduler.MODE_MANUAL, "关闭", R.drawable.ic_moon_20),
            Triple(BvThemeScheduler.MODE_CUSTOM, "自定义时间", R.drawable.ic_clock_20),
            Triple(BvThemeScheduler.MODE_SUN, "日落到日出", R.drawable.ic_sun_20),
        )
        specs.forEachIndexed { idx, (modeValue, title, iconRes) ->
            val holder = createModeRow(modeValue, title, iconRes, isLast = idx == specs.lastIndex)
            modeRows.add(holder)
            modeCard.addView(holder.root)
        }
    }

    private fun createModeRow(mode: Int, title: String, iconRes: Int, isLast: Boolean): ModeRowHolder {
        val wrapper = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            isClickable = true
            isFocusable = true
        }
        val row = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(ROW_HEIGHT_DP)
            setPadding(dp(BvTheme.Space.S16), 0, dp(BvTheme.Space.S16), 0)
        }
        val badge = FrameLayout(context)
        val icon = ImageView(context).apply { setImageResource(iconRes) }
        badge.addView(icon, FrameLayout.LayoutParams(dp(18), dp(18), Gravity.CENTER))
        row.addView(badge, LinearLayout.LayoutParams(dp(32), dp(32)))

        val titleView = TextView(context).apply {
            text = title
            maxLines = 1
        }
        row.addView(titleView, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
            marginStart = dp(BvTheme.Space.S12)
            marginEnd = dp(BvTheme.Space.S8)
        })

        val check = ImageView(context).apply {
            setImageResource(R.drawable.ic_check_20)
            visibility = GONE
        }
        row.addView(check, LinearLayout.LayoutParams(dp(20), dp(20)))

        val divider = View(context).apply {
            visibility = if (isLast) GONE else VISIBLE
        }

        wrapper.addView(row, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(ROW_HEIGHT_DP)))
        wrapper.addView(divider, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 1).apply {
            marginStart = dp(60)
        })
        wrapper.setOnClickListener {
            val prevMode = BvThemeScheduler.mode
            if (prevMode == mode) return@setOnClickListener
            suppressSchedulerCallback = true
            try {
                BvThemeScheduler.mode = mode
            } finally {
                suppressSchedulerCallback = false
            }
            if (mode != BvThemeScheduler.MODE_CUSTOM && expandedPicker != 0) {
                setExpandedPicker(0, animated = false)
            }
            syncFromScheduler(animateModeTransition = true)
        }

        return ModeRowHolder(mode, wrapper, badge, icon, titleView, check, divider)
    }

    private fun buildCustomSection() {
        customSection.orientation = LinearLayout.VERTICAL
        customSection.clipChildren = true
        customSection.clipToPadding = true
        if (inlineCardMode) {
            customSection.addView(customTopDivider, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 1).apply {
                marginStart = dp(BvTheme.Space.S16)
                marginEnd = dp(BvTheme.Space.S16)
            })
        }
        customLabel.apply {
            text = "定时计划"
            if (inlineCardMode) {
                setPadding(dp(BvTheme.Space.S16), dp(BvTheme.Space.S12), dp(BvTheme.Space.S16), dp(BvTheme.Space.S4))
            } else {
                setPadding(dp(BvTheme.Space.S4), dp(BvTheme.Space.S20), 0, dp(BvTheme.Space.S8))
            }
        }
        customSection.addView(customLabel)

        customCard.orientation = LinearLayout.VERTICAL
        customSection.addView(customCard)

        darkTimeRow = createDetailRow(
            title = "开启深色模式",
            iconRes = R.drawable.ic_moon_20,
            interactive = true,
            showChevron = false,
            showSeparator = true,
            monospacedValue = true,
            accentTitle = false,
            timePill = true,
        ) {
            setExpandedPicker(if (expandedPicker == 1) 0 else 1, animated = true)
        }
        customCard.addView(darkTimeRow.root)

        darkWheel = BvInlineTimeWheelView(context).apply {
            val cur = BvThemeScheduler.customDarkStartMin
            setTime(cur / 60, cur % 60)
            onTimeChanged = { hour, min ->
                BvThemeScheduler.customDarkStartMin = hour * 60 + min
                updateTimeLabelsOnly()
            }
        }
        darkPickerWrap = FrameLayout(context).apply {
            clipChildren = true
            clipToPadding = true
            visibility = GONE
            addView(darkWheel, LayoutParams(LayoutParams.MATCH_PARENT, dp(BvInlineTimeWheelView.WHEEL_HEIGHT_DP)))
        }
        darkPickerDivider = View(context).apply {
            visibility = GONE
        }
        customCard.addView(darkPickerWrap, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0))
        customCard.addView(darkPickerDivider, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 1).apply {
            marginStart = dp(60)
        })

        lightTimeRow = createDetailRow(
            title = "恢复浅色模式",
            iconRes = R.drawable.ic_sun_20,
            interactive = true,
            showChevron = false,
            showSeparator = false,
            monospacedValue = true,
            accentTitle = false,
            timePill = true,
        ) {
            setExpandedPicker(if (expandedPicker == 2) 0 else 2, animated = true)
        }
        customCard.addView(lightTimeRow.root)

        lightWheel = BvInlineTimeWheelView(context).apply {
            val cur = BvThemeScheduler.customLightStartMin
            setTime(cur / 60, cur % 60)
            onTimeChanged = { hour, min ->
                BvThemeScheduler.customLightStartMin = hour * 60 + min
                updateTimeLabelsOnly()
            }
        }
        lightPickerWrap = FrameLayout(context).apply {
            clipChildren = true
            clipToPadding = true
            visibility = GONE
            addView(lightWheel, LayoutParams(LayoutParams.MATCH_PARENT, dp(BvInlineTimeWheelView.WHEEL_HEIGHT_DP)))
        }
        customCard.addView(lightPickerWrap, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0))

        contentCol.addView(customSection)
    }

    private fun buildSunSection() {
        sunSection.orientation = LinearLayout.VERTICAL
        sunSection.clipChildren = true
        sunSection.clipToPadding = true
        if (inlineCardMode) {
            sunSection.addView(sunTopDivider, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 1).apply {
                marginStart = dp(BvTheme.Space.S16)
                marginEnd = dp(BvTheme.Space.S16)
            })
        }
        sunLabel.apply {
            text = "日落与日出"
            if (inlineCardMode) {
                setPadding(dp(BvTheme.Space.S16), dp(BvTheme.Space.S12), dp(BvTheme.Space.S16), dp(BvTheme.Space.S4))
            } else {
                setPadding(dp(BvTheme.Space.S4), dp(BvTheme.Space.S20), 0, dp(BvTheme.Space.S8))
            }
        }
        sunSection.addView(sunLabel)

        sunCard.orientation = LinearLayout.VERTICAL
        sunSection.addView(sunCard)

        sunriseRow = createDetailRow("今日日出", R.drawable.ic_sun_20, interactive = false, showChevron = false, showSeparator = true, monospacedValue = true, accentTitle = false) {}
        sunsetRow = createDetailRow("今日日落", R.drawable.ic_moon_20, interactive = false, showChevron = false, showSeparator = true, monospacedValue = true, accentTitle = false) {}
        locationStatusRow = createDetailRow("位置来源", R.drawable.ic_alert_circle_20, interactive = false, showChevron = false, showSeparator = true, monospacedValue = false, accentTitle = false) {}
        refreshLocationRow = createDetailRow("更新当前位置", R.drawable.ic_refresh_20, interactive = true, showChevron = true, showSeparator = false, monospacedValue = false, accentTitle = true) {
            handleRefreshLocationTapped()
        }

        sunCard.addView(sunriseRow.root)
        sunCard.addView(sunsetRow.root)
        sunCard.addView(locationStatusRow.root)
        sunCard.addView(refreshLocationRow.root)

        contentCol.addView(sunSection)
    }

    private fun createDetailRow(
        title: String,
        iconRes: Int,
        interactive: Boolean,
        showChevron: Boolean,
        showSeparator: Boolean,
        monospacedValue: Boolean,
        accentTitle: Boolean,
        timePill: Boolean = false,
        onClick: () -> Unit,
    ): DetailRowHolder {
        val wrapper = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            isClickable = interactive
            isFocusable = interactive
        }
        val row = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(ROW_HEIGHT_DP)
            setPadding(dp(BvTheme.Space.S16), 0, dp(BvTheme.Space.S16), 0)
        }
        val badge = FrameLayout(context)
        val icon = ImageView(context).apply { setImageResource(iconRes) }
        badge.addView(icon, FrameLayout.LayoutParams(dp(18), dp(18), Gravity.CENTER))
        row.addView(badge, LinearLayout.LayoutParams(dp(32), dp(32)))

        val titleView = TextView(context).apply {
            text = title
            maxLines = 1
        }
        row.addView(titleView, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
            marginStart = dp(BvTheme.Space.S12)
            marginEnd = dp(BvTheme.Space.S8)
        })

        val valueView = TextView(context).apply {
            maxLines = 1
            if (timePill) {
                gravity = Gravity.CENTER
                minWidth = dp(64)
                setPadding(dp(12), dp(5), dp(12), dp(5))
            } else {
                gravity = Gravity.END
            }
        }
        row.addView(valueView, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            if (timePill) dp(30) else LinearLayout.LayoutParams.WRAP_CONTENT,
        ))

        var chevronView: ImageView? = null
        if (showChevron) {
            chevronView = ImageView(context).apply {
                setImageResource(R.drawable.ic_chevron_right_16)
            }
            row.addView(chevronView, LinearLayout.LayoutParams(dp(16), dp(16)).apply {
                marginStart = dp(BvTheme.Space.S8)
            })
        }

        val divider = View(context).apply {
            visibility = if (showSeparator) VISIBLE else GONE
        }

        wrapper.addView(row, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(ROW_HEIGHT_DP)))
        wrapper.addView(divider, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 1).apply {
            marginStart = dp(60)
        })
        if (interactive) {
            BvComponents.applyPressFeedback(wrapper)
            wrapper.setOnClickListener { onClick() }
        }

        return DetailRowHolder(
            root = wrapper,
            badge = badge,
            icon = icon,
            title = titleView,
            value = valueView,
            chevron = chevronView,
            divider = divider,
            monospacedValue = monospacedValue,
            accentTitle = accentTitle,
            timePill = timePill,
        )
    }

    private fun setExpandedPicker(target: Int, animated: Boolean) {
        if (expandedPicker == target) return
        expandedPicker = target
        if (target == 1) {
            val cur = BvThemeScheduler.customDarkStartMin
            darkWheel.setTime(cur / 60, cur % 60)
        } else if (target == 2) {
            val cur = BvThemeScheduler.customLightStartMin
            lightWheel.setTime(cur / 60, cur % 60)
        }
        applyDetailRowTheme(darkTimeRow, activeHighlight = target == 1)
        applyDetailRowTheme(lightTimeRow, activeHighlight = target == 2)

        pickerAnimator?.cancel()
        onContentHeightChanged?.invoke()
        val wheelPx = dp(BvInlineTimeWheelView.WHEEL_HEIGHT_DP)
        val darkTargetH = if (target == 1) wheelPx else 0
        val lightTargetH = if (target == 2) wheelPx else 0
        val darkStartH = if (darkPickerWrap.visibility == VISIBLE) darkPickerWrap.height else 0
        val lightStartH = if (lightPickerWrap.visibility == VISIBLE) lightPickerWrap.height else 0

        if (!animated || BvTheme.reduceMotion || !isAttachedToWindow) {
            applyPickerHeight(darkPickerWrap, darkTargetH, wheelPx)
            applyPickerHeight(lightPickerWrap, lightTargetH, wheelPx)
            darkPickerDivider.visibility = if (target == 1) VISIBLE else GONE
            return
        }

        if (darkTargetH > 0) darkPickerWrap.visibility = VISIBLE
        if (lightTargetH > 0) lightPickerWrap.visibility = VISIBLE
        darkPickerDivider.visibility = if (target == 1) VISIBLE else GONE

        var cancelled = false
        pickerAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 240L
            interpolator = SPRING_INTERPOLATOR
            addUpdateListener { anim ->
                val f = anim.animatedFraction
                applyPickerHeight(darkPickerWrap, (darkStartH + (darkTargetH - darkStartH) * f).toInt(), wheelPx)
                applyPickerHeight(lightPickerWrap, (lightStartH + (lightTargetH - lightStartH) * f).toInt(), wheelPx)
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationCancel(animation: android.animation.Animator) { cancelled = true }
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    if (pickerAnimator === animation) pickerAnimator = null
                    if (!cancelled) {
                        applyPickerHeight(darkPickerWrap, darkTargetH, wheelPx)
                        applyPickerHeight(lightPickerWrap, lightTargetH, wheelPx)
                    }
                }
            })
            start()
        }
    }

    private fun applyPickerHeight(wrap: FrameLayout, h: Int, maxH: Int) {
        val clamped = h.coerceAtLeast(0)
        wrap.visibility = if (clamped > 0) VISIBLE else GONE
        wrap.alpha = if (maxH > 0) (clamped.toFloat() / maxH.toFloat()).coerceIn(0f, 1f) else 1f
        val lp = wrap.layoutParams as? LinearLayout.LayoutParams ?: return
        if (lp.height != clamped) {
            lp.height = clamped
            wrap.layoutParams = lp
        }
    }

    private fun handleRefreshLocationTapped() {
        val hasPerm = BvThemeScheduler.hasLocationPermission()
        val servicesOn = BvThemeScheduler.isLocationServicesEnabled()
        if (!hasPerm) {
            val activity = context as? Activity
            if (activity != null && BvThemeScheduler.isLocationPermissionDeclaredInManifest() &&
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.M
            ) {
                val prefs = context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
                val askedBefore = prefs.getBoolean(KEY_LOC_PERM_ASKED, false)
                val canShowPrompt = !askedBefore ||
                    activity.shouldShowRequestPermissionRationale(Manifest.permission.ACCESS_COARSE_LOCATION)
                if (canShowPrompt) {
                    prefs.edit().putBoolean(KEY_LOC_PERM_ASKED, true).apply()
                    activity.requestPermissions(arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION), 9102)
                    return
                }
            }
            BvDialog.confirm(
                context = context,
                title = "未获得定位权限",
                message = "请在系统设置中允许本应用访问粗略位置（支持“仅这一次”），以便按当地日出与日落时间自动切换外观。未授权时将按当前时区估算。",
                confirmText = "前往设置",
                cancelText = "取消",
            ) {
                try {
                    val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                        data = Uri.fromParts("package", context.packageName, null)
                    }
                    context.startActivity(intent)
                } catch (_: Throwable) {
                }
            }
            return
        }
        if (!servicesOn) {
            BvDialog.confirm(
                context = context,
                title = "定位服务未开启",
                message = "请在系统设置中开启位置信息服务，以便获取大致经纬度。未开启时将继续按当前时区估算。",
                confirmText = "去开启",
                cancelText = "取消",
            ) {
                try {
                    context.startActivity(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS))
                } catch (_: Throwable) {
                }
            }
            return
        }
        BvThemeScheduler.requestLocationRefresh()
        syncFromScheduler()
    }

    private fun updateTimeLabelsOnly() {
        darkTimeRow.value.text = BvThemeScheduler.formatMinutes(BvThemeScheduler.customDarkStartMin)
        lightTimeRow.value.text = BvThemeScheduler.formatMinutes(BvThemeScheduler.customLightStartMin)
        footerLabel.text = BvThemeScheduler.nextTransitionSummary()
    }

    private fun syncFromScheduler(animateModeTransition: Boolean = false) {
        val mode = BvThemeScheduler.mode
        val modeChanged = lastSyncedMode != mode
        lastSyncedMode = mode

        modeRows.forEach { holder ->
            val selected = holder.mode == mode
            holder.checkIcon.visibility = if (selected) VISIBLE else GONE
            applyModeRowTheme(holder, selected)
        }

        val darkMin = BvThemeScheduler.customDarkStartMin
        val lightMin = BvThemeScheduler.customLightStartMin
        darkTimeRow.value.text = BvThemeScheduler.formatMinutes(darkMin)
        lightTimeRow.value.text = BvThemeScheduler.formatMinutes(lightMin)
        if (!darkWheel.isUserScrolling) {
            darkWheel.setTime(darkMin / 60, darkMin % 60)
        }
        if (!lightWheel.isUserScrolling) {
            lightWheel.setTime(lightMin / 60, lightMin % 60)
        }

        val sun = BvThemeScheduler.computeTodaySunResult()
        when (sun.status) {
            BvThemeScheduler.SUN_STATUS_POLAR_DAY -> {
                sunriseRow.value.text = "极昼"
                sunsetRow.value.text = "极昼"
            }
            BvThemeScheduler.SUN_STATUS_POLAR_NIGHT -> {
                sunriseRow.value.text = "极夜"
                sunsetRow.value.text = "极夜"
            }
            else -> {
                sunriseRow.value.text = BvThemeScheduler.formatMinutes(sun.sunriseMin)
                sunsetRow.value.text = BvThemeScheduler.formatMinutes(sun.sunsetMin)
            }
        }

        locationStatusRow.value.text = BvThemeScheduler.locationStatusSummary()
        refreshLocationRow.chevron?.visibility = VISIBLE

        if (mode != BvThemeScheduler.MODE_CUSTOM && expandedPicker != 0) {
            setExpandedPicker(0, animated = false)
        }
        val showFooter = mode != BvThemeScheduler.MODE_MANUAL
        if (showFooter) {
            footerLabel.text = BvThemeScheduler.nextTransitionSummary()
        }

        applyConditionalSectionVisibility(
            showCustom = mode == BvThemeScheduler.MODE_CUSTOM,
            showSun = mode == BvThemeScheduler.MODE_SUN,
            showFooter = showFooter,
            animated = animateModeTransition && modeChanged && !BvTheme.reduceMotion && isAttachedToWindow,
        )
    }

    private fun measureNaturalSectionHeight(section: View): Int {
        val w = contentCol.width.takeIf { it > 0 } ?: width.takeIf { it > 0 } ?: dp(380)
        section.measure(
            MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED),
        )
        return section.measuredHeight.coerceAtLeast(0)
    }

    private fun setSectionHeightAndAlpha(section: View, heightPx: Int, alpha: Float, finalWrapIfVisible: Boolean = false) {
        val h = heightPx.coerceAtLeast(0)
        val lp = section.layoutParams as? LinearLayout.LayoutParams ?: return
        if (finalWrapIfVisible) {
            section.visibility = if (h > 0) VISIBLE else GONE
            section.alpha = if (h > 0) 1f else 0f
            lp.height = if (h > 0) LinearLayout.LayoutParams.WRAP_CONTENT else 0
            section.layoutParams = lp
        } else {
            section.visibility = if (h > 0) VISIBLE else GONE
            section.alpha = alpha.coerceIn(0f, 1f)
            if (lp.height != h) {
                lp.height = h
                section.layoutParams = lp
            }
        }
    }

    private fun currentSectionAnimHeight(section: View): Int {
        if (section.visibility != VISIBLE) return 0
        val measured = section.height
        if (measured > 0) return measured
        return (section.layoutParams?.height ?: 0).coerceAtLeast(0)
    }

    private fun applyConditionalSectionVisibility(
        showCustom: Boolean,
        showSun: Boolean,
        showFooter: Boolean,
        animated: Boolean,
    ) {
        sectionAnimator?.cancel()
        sectionAnimator = null

        val targetModePadBottom = if (!showFooter && inlineCardMode) dp(6) else 0
        if (!animated) {
            modeCard.setPadding(0, 0, 0, targetModePadBottom)
            customSection.visibility = if (showCustom) VISIBLE else GONE
            customSection.alpha = 1f
            (customSection.layoutParams as? LinearLayout.LayoutParams)?.let {
                it.height = LinearLayout.LayoutParams.WRAP_CONTENT
                customSection.layoutParams = it
            }
            sunSection.visibility = if (showSun) VISIBLE else GONE
            sunSection.alpha = 1f
            (sunSection.layoutParams as? LinearLayout.LayoutParams)?.let {
                it.height = LinearLayout.LayoutParams.WRAP_CONTENT
                sunSection.layoutParams = it
            }
            footerLabel.visibility = if (showFooter) VISIBLE else GONE
            footerLabel.alpha = 1f
            (footerLabel.layoutParams as? LinearLayout.LayoutParams)?.let {
                it.height = LinearLayout.LayoutParams.WRAP_CONTENT
                footerLabel.layoutParams = it
            }
            return
        }

        onContentHeightChanged?.invoke()
        val startModePadBottom = modeCard.paddingBottom
        val customStartH = currentSectionAnimHeight(customSection)
        val sunStartH = currentSectionAnimHeight(sunSection)
        val footerStartH = currentSectionAnimHeight(footerLabel)
        val customStartA = if (customSection.visibility == VISIBLE) customSection.alpha else 0f
        val sunStartA = if (sunSection.visibility == VISIBLE) sunSection.alpha else 0f
        val footerStartA = if (footerLabel.visibility == VISIBLE) footerLabel.alpha else 0f
        val customTargetH = if (showCustom) measureNaturalSectionHeight(customSection) else 0
        val sunTargetH = if (showSun) measureNaturalSectionHeight(sunSection) else 0
        val footerTargetH = if (showFooter) measureNaturalSectionHeight(footerLabel) else 0
        val customTargetA = if (showCustom) 1f else 0f
        val sunTargetA = if (showSun) 1f else 0f
        val footerTargetA = if (showFooter) 1f else 0f
        if (customStartH == customTargetH &&
            sunStartH == sunTargetH &&
            footerStartH == footerTargetH &&
            startModePadBottom == targetModePadBottom
        ) {
            modeCard.setPadding(0, 0, 0, targetModePadBottom)
            setSectionHeightAndAlpha(customSection, customTargetH, 1f, finalWrapIfVisible = true)
            setSectionHeightAndAlpha(sunSection, sunTargetH, 1f, finalWrapIfVisible = true)
            setSectionHeightAndAlpha(footerLabel, footerTargetH, 1f, finalWrapIfVisible = true)
            return
        }

        if (customTargetH > 0) customSection.visibility = VISIBLE
        if (sunTargetH > 0) sunSection.visibility = VISIBLE
        if (footerTargetH > 0) footerLabel.visibility = VISIBLE

        var cancelled = false
        sectionAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 240L
            interpolator = SPRING_INTERPOLATOR
            addUpdateListener { anim ->
                val f = anim.animatedFraction
                val ch = (customStartH + (customTargetH - customStartH) * f).toInt()
                val sh = (sunStartH + (sunTargetH - sunStartH) * f).toInt()
                val fh = (footerStartH + (footerTargetH - footerStartH) * f).toInt()
                val ca = customStartA + (customTargetA - customStartA) * f
                val sa = sunStartA + (sunTargetA - sunStartA) * f
                val fa = footerStartA + (footerTargetA - footerStartA) * f
                val padB = (startModePadBottom + (targetModePadBottom - startModePadBottom) * f).toInt()
                if (modeCard.paddingBottom != padB) {
                    modeCard.setPadding(0, 0, 0, padB)
                }
                setSectionHeightAndAlpha(customSection, ch, ca)
                setSectionHeightAndAlpha(sunSection, sh, sa)
                setSectionHeightAndAlpha(footerLabel, fh, fa)
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationCancel(animation: android.animation.Animator) { cancelled = true }
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    if (sectionAnimator === animation) sectionAnimator = null
                    if (!cancelled) {
                        modeCard.setPadding(0, 0, 0, targetModePadBottom)
                        setSectionHeightAndAlpha(customSection, customTargetH, 1f, finalWrapIfVisible = true)
                        setSectionHeightAndAlpha(sunSection, sunTargetH, 1f, finalWrapIfVisible = true)
                        setSectionHeightAndAlpha(footerLabel, footerTargetH, 1f, finalWrapIfVisible = true)
                    }
                }
            })
            start()
        }
    }

    private fun updateResponsiveWidth(widthPx: Int) {
        if (inlineCardMode || widthPx <= 0) return
        val side = if (widthPx < dp(420)) dp(BvTheme.Layout.EDGE_COMPACT) else dp(BvTheme.Layout.EDGE_WIDE)
        headerHolder?.root?.setPadding(side, topInsetPx + dp(BvTheme.Space.S12), side, dp(BvTheme.Space.S8))
        val topPad = headerHelper?.desiredTopPaddingPx()?.takeIf { it > 0 } ?: (topInsetPx + dp(BvTheme.Space.S12))
        scrollView.setPadding(side, topPad, side, bottomInsetPx + dp(BvTheme.Space.S24))
    }

    fun applyTheme() {
        if (inlineCardMode) {
            setBackgroundColor(Color.TRANSPARENT)
            inlineBackBtn.setColorFilter(BvTheme.color(ColorRole.AccentText))
            BvTheme.applyText(inlineTitleView, TextRole.SettingTitle, ColorRole.TextPrimary)
            inlineTitleView.typeface = BvTheme.semiboldTypeface()
            val sep = BvTheme.color(ColorRole.Separator)
            inlineHeaderDivider.setBackgroundColor(sep)
            customTopDivider.setBackgroundColor(sep)
            sunTopDivider.setBackgroundColor(sep)
            listOf(modeCard, customCard, sunCard).forEach {
                it.background = null
                it.clipToOutline = false
            }
        } else {
            setBackgroundColor(
                if (BvBackgroundManager.hasWallpaper()) Color.TRANSPARENT
                else BvTheme.color(ColorRole.Background)
            )
            headerHolder?.let { BvComponents.applySubpageHeaderTheme(it) }
            listOf(modeCard, customCard, sunCard).forEach {
                BvComponents.styleSurfaceCard(it, BvTheme.Radius.SURFACE)
            }
        }

        listOf(modeLabel, customLabel, sunLabel).forEach {
            BvTheme.applyText(it, TextRole.CommentMeta, ColorRole.TextSecondary)
        }

        val curMode = BvThemeScheduler.mode
        modeRows.forEach { applyModeRowTheme(it, it.mode == curMode) }
        applyDetailRowTheme(darkTimeRow, activeHighlight = expandedPicker == 1)
        applyDetailRowTheme(lightTimeRow, activeHighlight = expandedPicker == 2)
        darkPickerDivider.setBackgroundColor(BvTheme.color(ColorRole.Separator))
        darkWheel.applyTheme()
        lightWheel.applyTheme()

        applyDetailRowTheme(sunriseRow, activeHighlight = false)
        applyDetailRowTheme(sunsetRow, activeHighlight = false)
        applyDetailRowTheme(locationStatusRow, activeHighlight = false)
        applyDetailRowTheme(refreshLocationRow, activeHighlight = false)

        BvTheme.applyText(footerLabel, TextRole.Meta, ColorRole.TextTertiary)
    }

    private fun applyModeRowTheme(holder: ModeRowHolder, selected: Boolean) {
        holder.badge.background = GradientDrawable().apply {
            cornerRadius = dp(BvTheme.Radius.CONTROL.toInt()).toFloat()
            setColor(BvTheme.color(if (selected) ColorRole.AccentSoft else ColorRole.ControlFill))
        }
        holder.icon.setColorFilter(BvTheme.color(if (selected) ColorRole.AccentText else ColorRole.TextSecondary))
        BvTheme.applyText(holder.title, TextRole.Body, if (selected) ColorRole.AccentText else ColorRole.TextPrimary)
        holder.checkIcon.setColorFilter(BvTheme.color(ColorRole.Accent))
        holder.divider.setBackgroundColor(BvTheme.color(ColorRole.Separator))
    }

    private fun applyDetailRowTheme(holder: DetailRowHolder, activeHighlight: Boolean) {
        holder.badge.background = GradientDrawable().apply {
            cornerRadius = dp(BvTheme.Radius.CONTROL.toInt()).toFloat()
            setColor(BvTheme.color(if (activeHighlight || holder.accentTitle) ColorRole.AccentSoft else ColorRole.ControlFill))
        }
        holder.icon.setColorFilter(BvTheme.color(if (activeHighlight || holder.accentTitle) ColorRole.AccentText else ColorRole.TextSecondary))
        BvTheme.applyText(holder.title, TextRole.Body, if (holder.accentTitle) ColorRole.AccentText else ColorRole.TextPrimary)
        if (holder.timePill) {
            holder.value.background = BvComponents.roundedBg(
                if (activeHighlight) ColorRole.AccentSoft else ColorRole.ControlFill,
                8f,
            )
            BvTheme.applyText(
                holder.value,
                TextRole.Body,
                if (activeHighlight) ColorRole.AccentText else ColorRole.TextPrimary,
                monospacedDigits = true,
            )
            holder.value.typeface = if (activeHighlight) BvTheme.semiboldTypeface() else Typeface.DEFAULT
        } else {
            holder.value.background = null
            BvTheme.applyText(
                holder.value,
                TextRole.Body,
                if (activeHighlight) ColorRole.AccentText else ColorRole.TextSecondary,
                monospacedDigits = holder.monospacedValue,
            )
        }
        holder.chevron?.setColorFilter(BvTheme.color(ColorRole.TextTertiary))
        holder.divider.setBackgroundColor(BvTheme.color(ColorRole.Separator))
    }

    private fun dp(v: Int): Int = BvTheme.dp(v)
}
