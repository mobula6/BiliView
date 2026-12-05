package com.dsh.bilinative.ui.settings

import android.content.Context
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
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
import com.dsh.bilinative.ui.common.BvSliderView
import com.dsh.bilinative.ui.common.BvSwitchView
import com.dsh.bilinative.ui.common.CollapsibleHeaderHelper
import com.dsh.bilinative.ui.common.MaxWidthFrameLayout
import com.dsh.bilinative.ui.common.PanelContentView
import com.dsh.bilinative.ui.common.SubpageHeaderHolder
import kotlin.math.roundToInt

/**
 * 1:1 port of iOS `BNBackgroundSettingsViewController`:
 * - Subpage header ("自定义背景" / "仅作用于浏览页面，不影响播放")
 * - Centered `maxWidth = 960dp` scroll content
 * - 176dp live preview card showing current background, veil, blur, mini dock pill, and 3 mini cards
 * - 4 visual preset tiles (`云雾远山` / `静谧光影` / `纯色默认` / `相册自选`) with checkmark badge
 * - Details & actions card (`护眼遮罩浓度` 45%-92% SeekBar, `背景柔和虚化` switch, pick photo, reset)
 */
class BackgroundSettingsPage(
    context: Context,
    private val onBack: () -> Unit,
    private val onPickCustomWallpaper: () -> Unit,
) : FrameLayout(context), PanelContentView, BvTheme.ThemeListener, BvBackgroundManager.Listener {

    private companion object {
        const val MAX_CONTENT_WIDTH_DP = 960
        const val PREVIEW_HEIGHT_DP = 176
    }

    private data class PresetSpec(val mode: Int, val title: String, val subtitle: String)

    private inner class PresetTileView(
        context: Context,
        val spec: PresetSpec,
    ) : LinearLayout(context) {
        val thumbFrame = FrameLayout(context)
        val thumbImage = ImageView(context)
        val solidHint = View(context)
        val placeholderIcon = ImageView(context)
        val checkBadge = FrameLayout(context)
        val checkIcon = ImageView(context)
        val titleLabel = TextView(context)
        val subLabel = TextView(context)

        init {
            orientation = VERTICAL
            isClickable = true
            isFocusable = true
            clipToPadding = false

            thumbFrame.apply {
                clipToOutline = true
                layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, dp(72))
            }
            thumbImage.apply {
                scaleType = ImageView.ScaleType.CENTER_CROP
                layoutParams = FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.MATCH_PARENT
                )
            }
            solidHint.layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT
            )
            placeholderIcon.apply {
                setImageResource(
                    if (spec.mode == BvBackgroundManager.MODE_CUSTOM) R.drawable.ic_photo_20
                    else R.drawable.ic_eye_off_18
                )
                layoutParams = FrameLayout.LayoutParams(dp(22), dp(22), Gravity.CENTER)
            }
            checkBadge.apply {
                layoutParams = FrameLayout.LayoutParams(dp(22), dp(22), Gravity.TOP or Gravity.END).apply {
                    topMargin = dp(6)
                    marginEnd = dp(6)
                }
            }
            checkIcon.apply {
                setImageResource(R.drawable.ic_check_16)
                layoutParams = FrameLayout.LayoutParams(dp(14), dp(14), Gravity.CENTER)
            }
            checkBadge.addView(checkIcon)

            thumbFrame.addView(solidHint)
            thumbFrame.addView(thumbImage)
            thumbFrame.addView(placeholderIcon)
            thumbFrame.addView(checkBadge)

            titleLabel.apply {
                text = spec.title
                maxLines = 1
                gravity = Gravity.CENTER
            }
            subLabel.apply {
                text = spec.subtitle
                maxLines = 1
                gravity = Gravity.CENTER
            }

            addView(thumbFrame)
            addView(titleLabel, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = dp(6)
            })
            addView(subLabel, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = dp(2)
            })
        }

        fun applyState(selected: Boolean) {
            val radiusPx = dp(BvTheme.Radius.COVER.toInt()).toFloat()
            val borderPx = if (selected) dp(2) else 1
            val borderColor = if (selected) BvTheme.color(ColorRole.Accent) else BvTheme.color(ColorRole.CardBorder)
            thumbFrame.background = GradientDrawable().apply {
                cornerRadius = radiusPx
                setColor(BvTheme.color(ColorRole.ControlFill))
                setStroke(borderPx, borderColor)
            }
            thumbFrame.outlineProvider = object : android.view.ViewOutlineProvider() {
                override fun getOutline(view: View, outline: android.graphics.Outline) {
                    outline.setRoundRect(0, 0, view.width, view.height, radiusPx)
                }
            }

            if (spec.mode == BvBackgroundManager.MODE_SOLID) {
                thumbImage.setImageDrawable(null)
                thumbImage.visibility = GONE
                solidHint.visibility = VISIBLE
                solidHint.setBackgroundColor(BvTheme.color(ColorRole.Background))
                placeholderIcon.visibility = VISIBLE
                placeholderIcon.setColorFilter(BvTheme.color(ColorRole.TextSecondary))
            } else {
                val bmp = BvBackgroundManager.cachedThumbnailForMode(spec.mode)
                if (bmp != null) {
                    thumbImage.setImageBitmap(bmp)
                    thumbImage.visibility = VISIBLE
                    solidHint.visibility = GONE
                    placeholderIcon.visibility = GONE
                } else {
                    thumbImage.setImageDrawable(null)
                    thumbImage.visibility = GONE
                    solidHint.visibility = VISIBLE
                    solidHint.setBackgroundColor(BvTheme.color(ColorRole.ControlFill))
                    placeholderIcon.visibility = VISIBLE
                    placeholderIcon.setColorFilter(BvTheme.color(ColorRole.TextSecondary))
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
                if (selected) ColorRole.AccentText else ColorRole.TextPrimary
            )
            BvTheme.applyText(subLabel, TextRole.Micro, ColorRole.TextTertiary)
        }
    }

    private val headerHolder: SubpageHeaderHolder
    private val headerHelper: CollapsibleHeaderHelper
    private val scrollView = ScrollView(context)
    private val contentCol = LinearLayout(context)

    private val previewCard = FrameLayout(context)
    private val previewImage = ImageView(context)
    private val previewVeilOverlay = View(context)
    private val previewDockPill = FrameLayout(context)
    private val previewDockDot = View(context)
    private val previewMiniCards = ArrayList<LinearLayout>()
    private val previewMiniThumbs = ArrayList<View>()
    private val previewCaption = TextView(context)

    private val presetsLabel = TextView(context)
    private val presetsRow = LinearLayout(context)
    private val presetTiles = ArrayList<PresetTileView>()

    private val adjustLabel = TextView(context)
    private val adjustCard = LinearLayout(context)
    private val dimBadge = FrameLayout(context)
    private val dimBadgeIcon = ImageView(context)
    private val dimTitle = TextView(context)
    private val dimValue = TextView(context)
    private val dimSlider = BvSliderView(context)
    private val blurBadge = FrameLayout(context)
    private val blurBadgeIcon = ImageView(context)
    private val blurTitle = TextView(context)
    private val blurSwitch = BvSwitchView(context)
    private val pickBadge = FrameLayout(context)
    private val pickBadgeIcon = ImageView(context)
    private val pickTitle = TextView(context)
    private val pickChevron = ImageView(context)
    private val dividers = ArrayList<View>()

    private var topInsetPx = 0
    private var bottomInsetPx = 0
    private var isUpdatingControls = false
    private var hasDimCommitPending = false
    private var selfCommittingDim = false
    private var attachedOnce = false
    private val commitDimRunnable = Runnable {
        if (!hasDimCommitPending) return@Runnable
        hasDimCommitPending = false
        selfCommittingDim = true
        try {
            BvBackgroundManager.commitDimLevel(BvBackgroundManager.dimLevel)
        } finally {
            selfCommittingDim = false
        }
    }

    init {
        isClickable = true
        headerHolder = BvComponents.createSubpageHeader(
            context = context,
            title = "自定义背景",
            detail = "仅作用于浏览页面，不影响播放",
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
                Gravity.CENTER_HORIZONTAL
            )
        }

        buildPreviewCard()
        buildPresetsSection()
        buildAdjustSection()

        scrollWrapper.addView(contentCol)
        scrollView.addView(scrollWrapper, ViewGroup.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.WRAP_CONTENT
        ))
        addView(scrollView)
        addView(headerHolder.root, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.TOP))
        headerHelper.attachScrollView(scrollView)

        BvBackgroundManager.prewarmAsync(context)
        prewarmThumbnailsIntoTiles()
        applyTheme()
        syncFromManager()
    }

    private fun prewarmThumbnailsIntoTiles() {
        BvBackgroundManager.prewarmThumbnailsAsync(context) {
            if (!isAttachedToWindow) return@prewarmThumbnailsAsync
            val mode = BvBackgroundManager.mode
            presetTiles.forEach { it.applyState(it.spec.mode == mode) }
        }
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        BvTheme.addListener(this)
        BvBackgroundManager.addListener(this)
        prewarmThumbnailsIntoTiles()
        if (attachedOnce) {
            applyTheme()
            syncFromManager()
        }
        attachedOnce = true
    }

    override fun onDetachedFromWindow() {
        removeCallbacks(commitDimRunnable)
        if (hasDimCommitPending) {
            hasDimCommitPending = false
            BvBackgroundManager.commitDimLevel(BvBackgroundManager.dimLevel)
        }
        BvTheme.removeListener(this)
        BvBackgroundManager.removeListener(this)
        super.onDetachedFromWindow()
    }

    override fun onThemeChanged(isDark: Boolean) {
        applyTheme()
        syncFromManager()
    }

    override fun onBackgroundChanged() {
        if (selfCommittingDim) return
        applyTheme()
        syncFromManager()
    }

    override fun onPanelThemeChanged() {
        applyTheme()
        syncFromManager()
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
            dp(BvTheme.Space.S8)
        )
        scrollView.setPadding(edge, headerHelper.desiredTopPaddingPx(), edge, bottomInsetPx + dp(BvTheme.Space.S24))
    }

    private fun buildPreviewCard() {
        previewCard.apply {
            clipToOutline = true
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                dp(PREVIEW_HEIGHT_DP)
            ).apply {
                topMargin = dp(BvTheme.Space.S8)
            }
        }
        previewImage.apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
        }
        previewCard.addView(previewImage)
        previewVeilOverlay.apply {
            visibility = GONE
            layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
        }
        previewCard.addView(previewVeilOverlay)

        val previewRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(16), dp(14), dp(16), dp(14))
            layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
        }

        previewDockPill.apply {
            layoutParams = LinearLayout.LayoutParams(dp(22), dp(82)).apply {
                marginEnd = dp(14)
            }
        }
        previewDockDot.layoutParams = LayoutParams(dp(8), dp(8), Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply {
            topMargin = dp(10)
        }
        previewDockPill.addView(previewDockDot)
        previewRow.addView(previewDockPill)

        val grid = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f)
        }
        for (i in 0 until 3) {
            val miniCard = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(6), dp(6), dp(6), dp(8))
                layoutParams = LinearLayout.LayoutParams(0, dp(96), 1f).apply {
                    if (i > 0) marginStart = dp(10)
                }
            }
            val thumb = View(context).apply {
                layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(52))
            }
            val line1 = View(context).apply {
                layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(6)).apply {
                    topMargin = dp(8)
                    marginEnd = dp(10)
                }
            }
            val line2 = View(context).apply {
                layoutParams = LinearLayout.LayoutParams(dp(44), dp(5)).apply {
                    topMargin = dp(5)
                }
            }
            miniCard.addView(thumb)
            miniCard.addView(line1)
            miniCard.addView(line2)
            previewMiniCards.add(miniCard)
            previewMiniThumbs.add(thumb)
            previewMiniThumbs.add(line1)
            previewMiniThumbs.add(line2)
            grid.addView(miniCard)
        }
        previewRow.addView(grid)
        previewCard.addView(previewRow)

        previewCaption.apply {
            setPadding(dp(10), dp(4), dp(10), dp(4))
            layoutParams = LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.END).apply {
                marginEnd = dp(12)
                bottomMargin = dp(10)
            }
        }
        previewCard.addView(previewCaption)
        contentCol.addView(previewCard)
    }

    private fun buildPresetsSection() {
        presetsLabel.text = "背景预设"
        contentCol.addView(presetsLabel, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(BvTheme.Space.S20)
            marginStart = dp(2)
        })

        presetsRow.apply {
            orientation = LinearLayout.HORIZONTAL
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = dp(BvTheme.Space.S12)
            }
        }

        val specs = listOf(
            PresetSpec(BvBackgroundManager.MODE_MIST, "云雾远山", "极简水墨 · 推荐"),
            PresetSpec(BvBackgroundManager.MODE_ARCH, "静谧光影", "建筑素影 · 高级灰"),
            PresetSpec(BvBackgroundManager.MODE_SOLID, "纯色默认", "纯净无背景图"),
            PresetSpec(BvBackgroundManager.MODE_CUSTOM, "相册自选", "导入设备照片"),
        )
        specs.forEachIndexed { idx, spec ->
            val tile = PresetTileView(context, spec)
            tile.setOnClickListener {
                if (spec.mode == BvBackgroundManager.MODE_CUSTOM && !BvBackgroundManager.hasCustomImage()) {
                    onPickCustomWallpaper()
                } else {
                    BvBackgroundManager.mode = spec.mode
                    BvComponents.showToast(this, "已切换为${spec.title}")
                }
            }
            presetTiles.add(tile)
            presetsRow.addView(tile, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                if (idx > 0) marginStart = dp(12)
            })
        }
        contentCol.addView(presetsRow)
    }

    private fun buildAdjustSection() {
        adjustLabel.text = "细节与操作"
        contentCol.addView(adjustLabel, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(BvTheme.Space.S20)
            marginStart = dp(2)
        })

        adjustCard.orientation = LinearLayout.VERTICAL
        contentCol.addView(adjustCard, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(BvTheme.Space.S12)
        })

        // Row 1: Dim slider (45%..92%)
        val dimRow = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(12), dp(16), dp(12))
        }
        val dimTop = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        setupBadge(dimBadge, dimBadgeIcon, R.drawable.ic_sun_20)
        dimTop.addView(dimBadge, LinearLayout.LayoutParams(dp(32), dp(32)))
        dimTitle.text = "遮罩浓度"
        dimTop.addView(dimTitle, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
            marginStart = dp(12)
        })
        dimTop.addView(dimValue)
        dimRow.addView(dimTop)

        dimSlider.apply {
            minValue = BvBackgroundManager.MIN_DIM
            maxValue = BvBackgroundManager.MAX_DIM
            onValueChanged = { value ->
                dimValue.text = "${(value * 100f).roundToInt()}%"
                if (!isUpdatingControls) {
                    BvBackgroundManager.setDimLevelTransient(value)
                    updatePreviewVeilAndCaption()
                    BvBackgroundManager.applyOpaquePageBackdrop(this@BackgroundSettingsPage)
                    removeCallbacks(commitDimRunnable)
                    hasDimCommitPending = true
                    postDelayed(commitDimRunnable, 120L)
                }
            }
        }
        dimRow.addView(dimSlider, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(8)
        })
        adjustCard.addView(dimRow)
        addRowDivider()

        // Row 2: Soft blur switch
        val blurRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(54)
            setPadding(dp(16), dp(10), dp(16), dp(10))
            setOnClickListener {
                if (!BvBackgroundManager.hasWallpaper()) return@setOnClickListener
                blurSwitch.setChecked(!blurSwitch.isChecked, animated = true)
                BvBackgroundManager.blurEnabled = blurSwitch.isChecked
            }
        }
        setupBadge(blurBadge, blurBadgeIcon, R.drawable.ic_eye_20)
        blurRow.addView(blurBadge, LinearLayout.LayoutParams(dp(32), dp(32)))
        blurTitle.text = "背景柔和虚化"
        blurRow.addView(blurTitle, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
            marginStart = dp(12)
        })
        blurSwitch.onCheckedChangeListener = { on ->
            if (!isUpdatingControls && BvBackgroundManager.hasWallpaper()) {
                BvBackgroundManager.blurEnabled = on
            }
        }
        blurRow.addView(blurSwitch)
        adjustCard.addView(blurRow)
        addRowDivider()

        // Row 3: Pick photo from album
        val pickRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(54)
            setPadding(dp(16), dp(10), dp(16), dp(10))
            setOnClickListener { onPickCustomWallpaper() }
        }
        setupBadge(pickBadge, pickBadgeIcon, R.drawable.ic_photo_20)
        pickRow.addView(pickBadge, LinearLayout.LayoutParams(dp(32), dp(32)))
        pickTitle.text = "从相册选择自定义背景图片"
        pickRow.addView(pickTitle, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
            marginStart = dp(12)
        })
        pickChevron.setImageResource(R.drawable.ic_chevron_right_16)
        pickRow.addView(pickChevron, LinearLayout.LayoutParams(dp(16), dp(16)))
        adjustCard.addView(pickRow)
    }

    private fun setupBadge(container: FrameLayout, icon: ImageView, resId: Int) {
        icon.setImageResource(resId)
        container.addView(icon, FrameLayout.LayoutParams(dp(18), dp(18), Gravity.CENTER))
    }

    private fun addRowDivider() {
        val div = View(context)
        dividers.add(div)
        adjustCard.addView(div, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 1).apply {
            marginStart = dp(60)
            marginEnd = dp(16)
        })
    }

    private fun syncFromManager() {
        isUpdatingControls = true
        val mode = BvBackgroundManager.mode
        val dim = BvBackgroundManager.dimLevel
        val blur = BvBackgroundManager.blurEnabled

        presetTiles.forEach { it.applyState(it.spec.mode == mode) }
        dimSlider.setValue(dim, notify = false)
        dimValue.text = "${(dim * 100f).roundToInt()}%"
        blurSwitch.setChecked(blur, animated = false)

        val hasWall = BvBackgroundManager.hasWallpaper()
        dimSlider.isEnabled = hasWall
        dimSlider.alpha = 1f
        blurSwitch.isEnabled = hasWall
        applyAdjustControlTint(hasWall)
        refreshPreviewVisuals()
        isUpdatingControls = false
    }

    private fun updatePreviewVeilAndCaption() {
        val hasWall = BvBackgroundManager.hasWallpaper()
        val dim = BvBackgroundManager.dimLevel
        val blur = BvBackgroundManager.blurEnabled
        val modeTitle = BvBackgroundManager.currentModeTitle()
        previewCaption.text = if (hasWall) {
            "$modeTitle · 遮罩 ${(dim * 100f).roundToInt()}%${if (blur) " · 虚化" else ""}"
        } else {
            modeTitle
        }
        if (hasWall) {
            val veilAlpha = (BvBackgroundManager.effectiveVeilAlpha(BvTheme.isDark) * 255f).roundToInt().coerceIn(0, 255)
            previewVeilOverlay.setBackgroundColor(ColorUtils.setAlphaComponent(BvTheme.color(ColorRole.BackgroundVeil), veilAlpha))
            previewVeilOverlay.visibility = VISIBLE
        } else {
            previewVeilOverlay.visibility = GONE
        }
    }

    private fun refreshPreviewVisuals() {
        updatePreviewVeilAndCaption()
        if (!BvBackgroundManager.hasWallpaper()) {
            previewImage.setImageDrawable(null)
            return
        }
        val bmp = BvBackgroundManager.getCachedBaseBitmap(context)
        if (bmp != null && !bmp.isRecycled) {
            previewImage.setImageBitmap(bmp)
        } else {
            previewImage.setImageDrawable(null)
        }
    }

    private fun applyTheme() {
        BvBackgroundManager.applyOpaquePageBackdrop(this)
        BvComponents.applySubpageHeaderTheme(headerHolder)

        previewCard.background = GradientDrawable().apply {
            cornerRadius = dp(BvTheme.Radius.PANEL.toInt()).toFloat()
            setColor(BvTheme.color(ColorRole.Background))
            setStroke(1, BvTheme.color(ColorRole.CardBorder))
        }
        val radiusPx = dp(BvTheme.Radius.PANEL.toInt()).toFloat()
        previewCard.outlineProvider = object : android.view.ViewOutlineProvider() {
            override fun getOutline(view: View, outline: android.graphics.Outline) {
                outline.setRoundRect(0, 0, view.width, view.height, radiusPx)
            }
        }
        previewDockPill.background = GradientDrawable().apply {
            cornerRadius = dp(BvTheme.Radius.CONTROL.toInt()).toFloat()
            setColor(BvTheme.color(ColorRole.SurfaceTranslucent))
            setStroke(1, BvTheme.color(ColorRole.CardBorder))
        }
        previewDockDot.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(BvTheme.color(ColorRole.Accent))
        }
        previewMiniCards.forEach { card ->
            card.background = GradientDrawable().apply {
                cornerRadius = dp(BvTheme.Radius.CONTROL.toInt()).toFloat()
                setColor(
                    if (BvBackgroundManager.hasWallpaper()) BvTheme.color(ColorRole.SurfaceTranslucent)
                    else BvTheme.color(ColorRole.Surface)
                )
                setStroke(1, BvTheme.color(ColorRole.CardBorder))
            }
        }
        previewMiniThumbs.forEachIndexed { idx, v ->
            val role = if (idx % 3 == 0) ColorRole.ControlFill else ColorRole.Separator
            v.background = GradientDrawable().apply {
                cornerRadius = dp(BvTheme.Radius.MICRO.toInt()).toFloat()
                setColor(BvTheme.color(role))
            }
        }
        previewCaption.background = GradientDrawable().apply {
            cornerRadius = dp(BvTheme.Radius.CONTROL.toInt()).toFloat()
            setColor(BvTheme.color(ColorRole.SurfaceTranslucent))
            setStroke(1, BvTheme.color(ColorRole.CardBorder))
        }
        BvTheme.applyText(previewCaption, TextRole.Micro, ColorRole.TextSecondary)

        BvTheme.applyText(presetsLabel, TextRole.CommentMeta, ColorRole.TextSecondary)
        presetTiles.forEach { it.applyState(it.spec.mode == BvBackgroundManager.mode) }

        BvTheme.applyText(adjustLabel, TextRole.CommentMeta, ColorRole.TextSecondary)
        BvComponents.styleSurfaceCard(adjustCard, BvTheme.Radius.SURFACE)

        val badgeBg = GradientDrawable().apply {
            cornerRadius = dp(BvTheme.Radius.CONTROL.toInt()).toFloat()
            setColor(BvTheme.color(ColorRole.ControlFill))
        }
        listOf(dimBadge, blurBadge, pickBadge).forEach {
            it.background = badgeBg.constantState?.newDrawable()?.mutate()
        }
        pickBadgeIcon.setColorFilter(BvTheme.color(ColorRole.AccentText))
        applyAdjustControlTint(BvBackgroundManager.hasWallpaper())
        blurSwitch.applyTheme()
        BvTheme.applyText(pickTitle, TextRole.Body, ColorRole.TextPrimary)
        pickChevron.setColorFilter(BvTheme.color(ColorRole.TextTertiary))

        val sepColor = BvTheme.color(ColorRole.Separator)
        dividers.forEach { it.setBackgroundColor(sepColor) }
    }

    private fun applyAdjustControlTint(hasWall: Boolean) {
        val labelRole = if (hasWall) ColorRole.TextPrimary else ColorRole.TextTertiary
        val valRole = if (hasWall) ColorRole.TextSecondary else ColorRole.TextTertiary
        val iconColor = BvTheme.color(if (hasWall) ColorRole.AccentText else ColorRole.TextTertiary)
        dimBadgeIcon.setColorFilter(iconColor)
        blurBadgeIcon.setColorFilter(iconColor)
        BvTheme.applyText(dimTitle, TextRole.Body, labelRole)
        BvTheme.applyText(dimValue, TextRole.Body, valRole, monospacedDigits = true)
        BvTheme.applyText(blurTitle, TextRole.Body, labelRole)
        dimSlider.applyTheme()
    }

    private fun dp(v: Int): Int = BvTheme.dp(v)
}
