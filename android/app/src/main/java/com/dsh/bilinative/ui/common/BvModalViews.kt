package com.dsh.bilinative.ui.common

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.annotation.SuppressLint
import android.app.Dialog
import android.content.Context
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.view.WindowManager
import android.view.animation.DecelerateInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.core.graphics.ColorUtils
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.dsh.bilinative.R
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole

data class BvMenuItem(
    val title: String,
    val selected: Boolean = false,
    val destructive: Boolean = false,
    val onClick: () -> Unit,
)

/**
 * Unified modern modal dialogs and anchored popovers
 * replacing all legacy Android system popups.
 */
object BvDialog {
    fun confirm(
        context: Context,
        title: String,
        message: String,
        confirmText: String = "确定",
        cancelText: String = "取消",
        destructive: Boolean = false,
        darkOverride: Boolean = false,
        onCancel: (() -> Unit)? = null,
        onConfirm: () -> Unit,
    ) {
        presentCardDialog(
            context = context,
            darkOverride = darkOverride,
            backdropAlpha = 108,
            onDismissedByOutsideOrBack = { onCancel?.invoke() },
        ) { card, dismissWith ->
            val col = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(BvTheme.dp(20), BvTheme.dp(20), BvTheme.dp(20), BvTheme.dp(18))
            }
            val titleView = TextView(context).apply {
                text = title
                BvTheme.applyText(this, TextRole.SectionTitle, ColorRole.TextPrimary, darkOverride = darkOverride)
                typeface = BvTheme.semiboldTypeface()
            }
            col.addView(titleView, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ))

            if (message.isNotBlank()) {
                val msgScroll = ScrollView(context).apply {
                    isVerticalScrollBarEnabled = false
                }
                val msgView = TextView(context).apply {
                    text = message
                    setLineSpacing(BvTheme.dpF(3f), 1f)
                    BvTheme.applyText(this, TextRole.Body, ColorRole.TextSecondary, darkOverride = darkOverride)
                }
                msgScroll.addView(msgView, FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.WRAP_CONTENT,
                ))
                val maxMsgH = (context.resources.displayMetrics.heightPixels * 0.45f).toInt().coerceAtLeast(BvTheme.dp(120))
                col.addView(msgScroll, LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply {
                    topMargin = BvTheme.dp(10)
                    height = if (message.length > 260) maxMsgH else LinearLayout.LayoutParams.WRAP_CONTENT
                })
            }

            val btnRow = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
            }
            val cancelBtn = buildPillButton(
                context = context,
                label = cancelText,
                bgRole = ColorRole.ControlFill,
                textRole = ColorRole.TextPrimary,
                darkOverride = darkOverride,
            ) {
                dismissWith(false)
                onCancel?.invoke()
            }
            val confirmBtn = buildPillButton(
                context = context,
                label = confirmText,
                bgRole = if (destructive) ColorRole.Danger else ColorRole.Accent,
                textRole = ColorRole.OnAccent,
                darkOverride = darkOverride,
            ) {
                dismissWith(false)
                onConfirm()
            }
            btnRow.addView(cancelBtn, LinearLayout.LayoutParams(0, BvTheme.dp(42), 1f).apply {
                marginEnd = BvTheme.dp(10)
            })
            btnRow.addView(confirmBtn, LinearLayout.LayoutParams(0, BvTheme.dp(42), 1f))
            col.addView(btnRow, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = BvTheme.dp(18)
            })
            card.addView(col, FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
            ))
        }
    }

    fun info(
        context: Context,
        title: String,
        message: String,
        buttonText: String = "好",
        darkOverride: Boolean = false,
        onDismiss: (() -> Unit)? = null,
    ) {
        presentCardDialog(
            context = context,
            darkOverride = darkOverride,
            backdropAlpha = 108,
            maxCardWidthDp = 380,
            onDismissedByOutsideOrBack = { onDismiss?.invoke() },
        ) { card, dismissWith ->
            val col = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(BvTheme.dp(20), BvTheme.dp(20), BvTheme.dp(20), BvTheme.dp(18))
            }
            val titleView = TextView(context).apply {
                text = title
                BvTheme.applyText(this, TextRole.SectionTitle, ColorRole.TextPrimary, darkOverride = darkOverride)
                typeface = BvTheme.semiboldTypeface()
            }
            col.addView(titleView, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ))

            if (message.isNotBlank()) {
                val msgScroll = ScrollView(context).apply {
                    isVerticalScrollBarEnabled = false
                }
                val msgView = TextView(context).apply {
                    text = message
                    setLineSpacing(BvTheme.dpF(3f), 1f)
                    BvTheme.applyText(this, TextRole.Body, ColorRole.TextSecondary, darkOverride = darkOverride)
                }
                msgScroll.addView(msgView, FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.WRAP_CONTENT,
                ))
                val maxH = (context.resources.displayMetrics.heightPixels * 0.52f).toInt().coerceAtLeast(BvTheme.dp(160))
                val needsScroll = message.length > 220 || message.count { it == '\n' } >= 7
                col.addView(msgScroll, LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    if (needsScroll) maxH else LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply {
                    topMargin = BvTheme.dp(10)
                })
            }

            val okBtn = buildPillButton(
                context = context,
                label = buttonText,
                bgRole = ColorRole.Accent,
                textRole = ColorRole.OnAccent,
                darkOverride = darkOverride,
            ) {
                dismissWith(false)
                onDismiss?.invoke()
            }
            col.addView(okBtn, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                BvTheme.dp(42),
            ).apply {
                topMargin = BvTheme.dp(18)
            })
            card.addView(col, FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
            ))
        }
    }

    fun singleChoice(
        context: Context,
        title: String,
        items: List<String>,
        selectedIndex: Int,
        cancelText: String = "取消",
        darkOverride: Boolean = false,
        onSelect: (Int) -> Unit,
    ) {
        presentCardDialog(
            context = context,
            darkOverride = darkOverride,
            backdropAlpha = 108,
            maxCardWidthDp = 320,
            onDismissedByOutsideOrBack = {},
        ) { card, dismissWith ->
            val col = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(0, BvTheme.dp(16), 0, BvTheme.dp(14))
            }
            val titleView = TextView(context).apply {
                text = title
                setPadding(BvTheme.dp(20), 0, BvTheme.dp(20), BvTheme.dp(12))
                BvTheme.applyText(this, TextRole.SectionTitle, ColorRole.TextPrimary, darkOverride = darkOverride)
                typeface = BvTheme.semiboldTypeface()
            }
            col.addView(titleView, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ))
            col.addView(
                View(context).apply { setBackgroundColor(BvTheme.color(ColorRole.Separator, dark = BvTheme.isDark || darkOverride)) },
                LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 1),
            )

            items.forEachIndexed { idx, label ->
                val selected = idx == selectedIndex
                val row = LinearLayout(context).apply {
                    orientation = LinearLayout.HORIZONTAL
                    gravity = Gravity.CENTER_VERTICAL
                    minimumHeight = BvTheme.dp(48)
                    setPadding(BvTheme.dp(18), 0, BvTheme.dp(18), 0)
                    background = if (selected) {
                        BvComponents.roundedBg(ColorRole.AccentSoft, 0f, darkOverride = darkOverride)
                    } else null
                    BvComponents.applyPressFeedback(this)
                    setOnClickListener {
                        dismissWith(false)
                        onSelect(idx)
                    }
                }
                val tv = TextView(context).apply {
                    text = label
                    maxLines = 1
                    BvTheme.applyText(
                        this,
                        TextRole.SettingTitle,
                        if (selected) ColorRole.AccentText else ColorRole.TextPrimary,
                        darkOverride = darkOverride,
                    )
                    if (selected) typeface = BvTheme.semiboldTypeface()
                }
                row.addView(tv, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
                val check = ImageView(context).apply {
                    setImageResource(R.drawable.ic_check_20)
                    visibility = if (selected) View.VISIBLE else View.GONE
                    BvComponents.tintIcon(this, ColorRole.Accent, darkOverride = darkOverride)
                }
                row.addView(check, LinearLayout.LayoutParams(BvTheme.dp(18), BvTheme.dp(18)))
                col.addView(row, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, BvTheme.dp(48)))
                if (idx < items.lastIndex) {
                    col.addView(
                        View(context).apply { setBackgroundColor(BvTheme.color(ColorRole.Separator, dark = BvTheme.isDark || darkOverride)) },
                        LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 1).apply {
                            marginStart = BvTheme.dp(18)
                            marginEnd = BvTheme.dp(18)
                        },
                    )
                }
            }

            val cancelBtn = buildPillButton(
                context = context,
                label = cancelText,
                bgRole = ColorRole.ControlFill,
                textRole = ColorRole.TextPrimary,
                darkOverride = darkOverride,
            ) {
                dismissWith(false)
            }
            col.addView(cancelBtn, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                BvTheme.dp(40),
            ).apply {
                topMargin = BvTheme.dp(12)
                marginStart = BvTheme.dp(16)
                marginEnd = BvTheme.dp(16)
            })
            card.addView(col, FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
            ))
        }
    }

    fun actionList(
        context: Context,
        title: String? = null,
        items: List<BvMenuItem>,
        cancelText: String = "取消",
        darkOverride: Boolean = false,
    ) {
        if (items.isEmpty()) return
        presentCardDialog(
            context = context,
            darkOverride = darkOverride,
            backdropAlpha = 115,
            maxCardWidthDp = 300,
            onDismissedByOutsideOrBack = {},
        ) { card, dismissWith ->
            val col = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(0, if (title.isNullOrBlank()) BvTheme.dp(6) else BvTheme.dp(16), 0, BvTheme.dp(14))
            }
            if (!title.isNullOrBlank()) {
                val titleView = TextView(context).apply {
                    text = title
                    gravity = Gravity.CENTER
                    setPadding(BvTheme.dp(18), 0, BvTheme.dp(18), BvTheme.dp(12))
                    BvTheme.applyText(this, TextRole.Meta, ColorRole.TextSecondary, darkOverride = darkOverride)
                }
                col.addView(titleView, LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ))
                col.addView(
                    View(context).apply { setBackgroundColor(BvTheme.color(ColorRole.Separator, dark = BvTheme.isDark || darkOverride)) },
                    LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 1),
                )
            }

            items.forEachIndexed { idx, item ->
                val row = TextView(context).apply {
                    text = item.title
                    gravity = Gravity.CENTER
                    maxLines = 1
                    minimumHeight = BvTheme.dp(48)
                    val role = when {
                        item.destructive -> ColorRole.Danger
                        item.selected -> ColorRole.AccentText
                        else -> ColorRole.TextPrimary
                    }
                    BvTheme.applyText(this, TextRole.SettingTitle, role, darkOverride = darkOverride)
                    if (item.selected) typeface = BvTheme.semiboldTypeface()
                    BvComponents.applyPressFeedback(this)
                    setOnClickListener {
                        dismissWith(false)
                        item.onClick()
                    }
                }
                col.addView(row, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, BvTheme.dp(48)))
                if (idx < items.lastIndex) {
                    col.addView(
                        View(context).apply { setBackgroundColor(BvTheme.color(ColorRole.Separator, dark = BvTheme.isDark || darkOverride)) },
                        LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 1).apply {
                            marginStart = BvTheme.dp(18)
                            marginEnd = BvTheme.dp(18)
                        },
                    )
                }
            }

            val cancelBtn = buildPillButton(
                context = context,
                label = cancelText,
                bgRole = ColorRole.ControlFill,
                textRole = ColorRole.TextPrimary,
                darkOverride = darkOverride,
            ) {
                dismissWith(false)
            }
            col.addView(cancelBtn, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                BvTheme.dp(40),
            ).apply {
                topMargin = BvTheme.dp(10)
                marginStart = BvTheme.dp(16)
                marginEnd = BvTheme.dp(16)
            })
            card.addView(col, FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
            ))
        }
    }

    private fun buildPillButton(
        context: Context,
        label: String,
        bgRole: ColorRole,
        textRole: ColorRole,
        darkOverride: Boolean,
        onClick: () -> Unit,
    ): TextView {
        return TextView(context).apply {
            text = label
            gravity = Gravity.CENTER
            maxLines = 1
            BvTheme.applyText(this, TextRole.Button, textRole, darkOverride = darkOverride)
            background = BvComponents.roundedBg(bgRole, BvTheme.Radius.CONTROL, darkOverride = darkOverride)
            BvComponents.applyPressFeedback(this)
            setOnClickListener { onClick() }
        }
    }

    private fun presentCardDialog(
        context: Context,
        darkOverride: Boolean,
        backdropAlpha: Int,
        maxCardWidthDp: Int = 340,
        onDismissedByOutsideOrBack: () -> Unit,
        populateCard: (card: FrameLayout, dismissWith: (notifyOutside: Boolean) -> Unit) -> Unit,
    ) {
        val dialog = createFullScreenModalDialog(context)
        var closing = false
        val root = FrameLayout(context).apply {
            setBackgroundColor(ColorUtils.setAlphaComponent(BvTheme.PURE_BLACK, backdropAlpha))
        }
        val card = FrameLayout(context).apply {
            background = GradientDrawable().apply {
                cornerRadius = BvTheme.dpF(BvTheme.Radius.PANEL)
                setColor(BvTheme.color(ColorRole.BackgroundElevated, dark = BvTheme.isDark || darkOverride))
                setStroke(1, BvTheme.color(ColorRole.CardBorder, dark = BvTheme.isDark || darkOverride))
            }
            elevation = BvTheme.dpF(16f)
            clipToOutline = true
            isClickable = true
        }
        val screenW = context.resources.displayMetrics.widthPixels
        val cardW = minOf(BvTheme.dp(maxCardWidthDp), (screenW - BvTheme.dp(48)).coerceAtLeast(BvTheme.dp(250)))
        root.addView(card, FrameLayout.LayoutParams(cardW, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))

        val dismissWith: (Boolean) -> Unit = { notifyOutside ->
            if (!closing) {
                closing = true
                if (notifyOutside) onDismissedByOutsideOrBack()
                animateModalOut(root, card) { dialog.dismiss() }
            }
        }
        root.setOnClickListener { dismissWith(true) }
        dialog.setOnCancelListener {
            if (!closing) {
                closing = true
                onDismissedByOutsideOrBack()
            }
        }
        populateCard(card, dismissWith)
        showFullscreenModalDialog(dialog, root)
        animateModalIn(root, card)
    }
}

/**
 * Player-matched rounded anchored menu popover replacing legacy Android overflow menus.
 */
object BvAnchoredMenu {
    fun show(
        anchor: View,
        items: List<BvMenuItem>,
        widthDp: Int = 152,
        darkOverride: Boolean = false,
    ) {
        if (items.isEmpty()) return
        val context = anchor.context
        val dialog = createFullScreenModalDialog(context)
        var closing = false

        val root = FrameLayout(context).apply {
            setBackgroundColor(Color.TRANSPARENT)
        }
        val card = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(BvTheme.dp(6), BvTheme.dp(6), BvTheme.dp(6), BvTheme.dp(6))
            background = BvComponents.roundedBg(
                fillRole = if (darkOverride) ColorRole.PlayerPopupDarkScrim else ColorRole.BackgroundElevated,
                radiusDp = BvTheme.Radius.SURFACE,
                strokeRole = if (darkOverride) ColorRole.PlayerMenuBorder else ColorRole.CardBorder,
                darkOverride = darkOverride,
            )
            elevation = BvTheme.dpF(12f)
            clipToOutline = true
            isClickable = true
        }

        val close: () -> Unit = {
            if (!closing) {
                closing = true
                animateModalOut(root, card) { dialog.dismiss() }
            }
        }
        root.setOnClickListener { close() }

        items.forEachIndexed { idx, item ->
            val row = TextView(context).apply {
                text = item.title
                gravity = Gravity.CENTER_VERTICAL or Gravity.START
                maxLines = 1
                minimumHeight = BvTheme.dp(40)
                setPadding(BvTheme.dp(12), BvTheme.dp(6), BvTheme.dp(12), BvTheme.dp(6))
                val role = when {
                    item.destructive -> ColorRole.Danger
                    item.selected -> ColorRole.AccentText
                    darkOverride -> ColorRole.PlayerMenuText
                    else -> ColorRole.TextPrimary
                }
                BvTheme.applyText(this, TextRole.Body, role, darkOverride = darkOverride)
                background = if (item.selected) {
                    BvComponents.roundedBg(ColorRole.AccentSoft, BvTheme.Radius.CONTROL, darkOverride = darkOverride)
                } else null
                BvComponents.applyPressFeedback(this)
                setOnClickListener {
                    close()
                    item.onClick()
                }
            }
            card.addView(row, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, BvTheme.dp(40)).apply {
                if (idx < items.lastIndex) bottomMargin = BvTheme.dp(2)
            })
        }

        val dm = context.resources.displayMetrics
        val cardW = BvTheme.dp(widthDp).coerceAtMost((dm.widthPixels - BvTheme.dp(24)).coerceAtLeast(BvTheme.dp(120)))
        card.measure(
            View.MeasureSpec.makeMeasureSpec(cardW, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(dm.heightPixels, View.MeasureSpec.AT_MOST),
        )
        val estH = card.measuredHeight.coerceAtLeast(BvTheme.dp(48))
        val loc = IntArray(2)
        anchor.getLocationInWindow(loc)
        val margin = BvTheme.dp(12)
        val left = (loc[0] + anchor.width - cardW).coerceIn(margin, (dm.widthPixels - cardW - margin).coerceAtLeast(margin))
        val belowTop = loc[1] + anchor.height + BvTheme.dp(6)
        val top = if (belowTop + estH <= dm.heightPixels - margin) {
            belowTop
        } else {
            (loc[1] - estH - BvTheme.dp(6)).coerceIn(margin, (dm.heightPixels - estH - margin).coerceAtLeast(margin))
        }

        root.addView(card, FrameLayout.LayoutParams(cardW, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP or Gravity.START).apply {
            leftMargin = left
            topMargin = top
        })
        showFullscreenModalDialog(dialog, root)
        animateModalIn(root, card)
    }
}

@Suppress("DEPRECATION")
private fun createFullScreenModalDialog(context: Context): Dialog {
    return Dialog(context, android.R.style.Theme_Translucent_NoTitleBar_Fullscreen).apply {
        requestWindowFeature(Window.FEATURE_NO_TITLE)
        setCanceledOnTouchOutside(true)
        window?.let { win ->
            win.setBackgroundDrawable(ColorDrawable(0))
            win.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
            win.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN)
            win.addFlags(WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN)
            WindowCompat.setDecorFitsSystemWindows(win, false)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                win.attributes = win.attributes.apply {
                    layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
                }
            }
        }
    }
}

@Suppress("DEPRECATION")
private fun showFullscreenModalDialog(dialog: Dialog, content: View) {
    dialog.setContentView(content)
    dialog.window?.let { win ->
        win.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        WindowCompat.getInsetsController(win, win.decorView).apply {
            systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            hide(WindowInsetsCompat.Type.statusBars())
        }
    }
    dialog.show()
}

private fun animateModalIn(backdrop: View, card: View) {
    if (BvTheme.reduceMotion) return
    backdrop.alpha = 0f
    card.scaleX = 0.94f
    card.scaleY = 0.94f
    backdrop.animate()
        .alpha(1f)
        .setDuration(BvTheme.Motion.FADE_MS)
        .setInterpolator(DecelerateInterpolator())
        .start()
    card.animate()
        .scaleX(1f)
        .scaleY(1f)
        .setDuration(BvTheme.Motion.FADE_MS)
        .setInterpolator(DecelerateInterpolator(1.6f))
        .start()
}

@SuppressLint("Recycle")
private fun animateModalOut(backdrop: View, card: View, onEnd: () -> Unit) {
    if (BvTheme.reduceMotion) {
        onEnd()
        return
    }
    var ended = false
    card.animate().cancel()
    backdrop.animate().cancel()
    card.animate()
        .scaleX(0.95f)
        .scaleY(0.95f)
        .setDuration(110L)
        .start()
    backdrop.animate()
        .alpha(0f)
        .setDuration(110L)
        .setListener(object : AnimatorListenerAdapter() {
            override fun onAnimationEnd(animation: Animator) {
                if (!ended) {
                    ended = true
                    onEnd()
                }
            }

            override fun onAnimationCancel(animation: Animator) {
                if (!ended) {
                    ended = true
                    onEnd()
                }
            }
        })
        .start()
}
