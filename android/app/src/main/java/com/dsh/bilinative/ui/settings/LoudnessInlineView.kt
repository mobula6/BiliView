package com.dsh.bilinative.ui.settings

import android.content.Context
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import com.dsh.bilinative.R
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.player.BvPlaybackSettings

/**
 * Inline card subview for `音量均衡` inside SettingsPage's `浏览与播放` card,
 * visually aligned with `ThemeSchedulePage(inlineCardMode = true)`.
 */
class LoudnessInlineView(
    context: Context,
    private val onBack: () -> Unit,
    private val onModeChanged: (String) -> Unit,
) : FrameLayout(context) {

    private companion object {
        const val ROW_HEIGHT_DP = 56
    }

    private data class ModeSpec(
        val mode: String,
        val title: String,
        val subtitle: String,
        val iconRes: Int,
    )

    private data class OptionHolder(
        val spec: ModeSpec,
        val root: LinearLayout,
        val badge: FrameLayout,
        val icon: ImageView,
        val title: TextView,
        val subtitle: TextView,
        val check: ImageView,
        val divider: View,
    )

    private val contentCol = LinearLayout(context)
    private val headerRow = LinearLayout(context)
    private val backBtn = ImageView(context)
    private val titleView = TextView(context)
    private val headerDivider = View(context)
    private val sectionLabel = TextView(context)
    private val options = ArrayList<OptionHolder>()

    init {
        contentCol.orientation = LinearLayout.VERTICAL

        headerRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(48)
            setPadding(dp(BvTheme.Space.S8), dp(BvTheme.Space.S4), dp(BvTheme.Space.S16), dp(BvTheme.Space.S4))
        }
        backBtn.apply {
            setImageResource(R.drawable.ic_chevron_left_20)
            scaleType = ImageView.ScaleType.FIT_CENTER
            setPadding(dp(10), dp(10), dp(10), dp(10))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { onBack() }
        }
        headerRow.addView(backBtn, LinearLayout.LayoutParams(dp(40), dp(40)))
        titleView.apply {
            text = "音量均衡"
            maxLines = 1
        }
        headerRow.addView(titleView, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
            marginStart = dp(BvTheme.Space.S4)
        })
        contentCol.addView(headerRow, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT,
        ))
        contentCol.addView(headerDivider, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 1))

        sectionLabel.apply {
            text = "响度模式"
            setPadding(dp(BvTheme.Space.S16), dp(BvTheme.Space.S12), dp(BvTheme.Space.S16), dp(BvTheme.Space.S4))
        }
        contentCol.addView(sectionLabel)

        val specs = listOf(
            ModeSpec(
                mode = BvPlaybackSettings.LOUDNESS_HIGH,
                title = "高动态",
                subtitle = "平衡音量的同时保留更多细节",
                iconRes = R.drawable.ic_sliders_20,
            ),
            ModeSpec(
                mode = BvPlaybackSettings.LOUDNESS_STANDARD,
                title = "标准",
                subtitle = "自动平衡不同视频间的音量",
                iconRes = R.drawable.ic_sliders_20,
            ),
            ModeSpec(
                mode = BvPlaybackSettings.LOUDNESS_OFF,
                title = "关闭",
                subtitle = "保留视频原始音量",
                iconRes = R.drawable.ic_eye_off_20,
            ),
        )

        specs.forEachIndexed { idx, spec ->
            val holder = buildOptionRow(spec, isLast = idx == specs.lastIndex)
            options.add(holder)
            contentCol.addView(holder.root)
        }

        addView(contentCol, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        applyTheme()
    }

    private fun buildOptionRow(spec: ModeSpec, isLast: Boolean): OptionHolder {
        val wrapper = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            isClickable = true
            isFocusable = true
        }
        val row = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(ROW_HEIGHT_DP)
            setPadding(dp(BvTheme.Space.S16), dp(BvTheme.Space.S8), dp(BvTheme.Space.S16), dp(BvTheme.Space.S8))
        }
        val badge = FrameLayout(context)
        val icon = ImageView(context).apply { setImageResource(spec.iconRes) }
        badge.addView(icon, FrameLayout.LayoutParams(dp(18), dp(18), Gravity.CENTER))
        row.addView(badge, LinearLayout.LayoutParams(dp(32), dp(32)))

        val textCol = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }
        val title = TextView(context).apply {
            text = spec.title
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        val subtitle = TextView(context).apply {
            text = spec.subtitle
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            visibility = if (spec.subtitle.isBlank()) GONE else VISIBLE
        }
        textCol.addView(title)
        textCol.addView(subtitle, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = dp(2)
        })
        row.addView(textCol, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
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

        wrapper.addView(row, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT))
        wrapper.addView(divider, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 1).apply {
            marginStart = dp(60)
        })
        BvComponents.applyPressFeedback(wrapper)
        wrapper.setOnClickListener {
            BvPlaybackSettings.loudnessMode = spec.mode
            applyTheme()
            onModeChanged(spec.mode)
        }

        return OptionHolder(spec, wrapper, badge, icon, title, subtitle, check, divider)
    }

    fun applyTheme() {
        setBackgroundColor(Color.TRANSPARENT)
        backBtn.setColorFilter(BvTheme.color(ColorRole.AccentText))
        BvTheme.applyText(titleView, TextRole.SettingTitle, ColorRole.TextPrimary)
        titleView.typeface = BvTheme.semiboldTypeface()
        headerDivider.setBackgroundColor(BvTheme.color(ColorRole.Separator))
        BvTheme.applyText(sectionLabel, TextRole.CommentMeta, ColorRole.TextSecondary)

        val currentMode = BvPlaybackSettings.loudnessMode
        options.forEach { holder ->
            val selected = holder.spec.mode == currentMode
            holder.badge.background = GradientDrawable().apply {
                cornerRadius = dp(BvTheme.Radius.CONTROL.toInt()).toFloat()
                setColor(BvTheme.color(if (selected) ColorRole.AccentSoft else ColorRole.ControlFill))
            }
            holder.icon.setColorFilter(BvTheme.color(if (selected) ColorRole.AccentText else ColorRole.TextSecondary))
            BvTheme.applyText(holder.title, TextRole.Body, if (selected) ColorRole.AccentText else ColorRole.TextPrimary)
            BvTheme.applyText(holder.subtitle, TextRole.Micro, ColorRole.TextSecondary)
            holder.check.visibility = if (selected) VISIBLE else GONE
            holder.check.setColorFilter(BvTheme.color(ColorRole.Accent))
            holder.divider.setBackgroundColor(BvTheme.color(ColorRole.Separator))
        }
    }

    private fun dp(v: Int): Int = BvTheme.dp(v)
}
