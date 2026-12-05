package com.dsh.bilinative.ui.detail

import android.annotation.SuppressLint
import android.content.Context
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import com.dsh.bilinative.R
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.BvOverlayBackBridge

/**
 * 22-niang dual-style coin throwing drawer matching iOS `BNInteractionSheet`:
 * - `embeddedInColumn = true`: full-height flush right-column drawer (zero grey dim scrim, top 52dp bar + close `×`)
 * - `embeddedInColumn = false`: portrait / fullscreen bottom sheet with 1:1 vertical drag-to-dismiss
 */
@SuppressLint("ClickableViewAccessibility")
class Coin22Sheet(
    context: Context,
    private val alreadyGiven: Int,
    private val limit: Int,
    private val embeddedInColumn: Boolean = false,
    private val onConfirm: (count: Int, alsoLike: Boolean) -> Unit,
    private val onDismiss: () -> Unit,
) : FrameLayout(context) {

    private val maxCanGive = (limit - alreadyGiven).coerceIn(0, 2)
    private var selectedCount = if (maxCanGive >= 1) 1 else 0
    private var alsoLike = false

    private val backdrop = View(context)
    private val sheetCard = LinearLayout(context)
    private val mascotImage = ImageView(context)
    private val card1: LinearLayout
    private val card2: LinearLayout
    private val check1 = ImageView(context)
    private val check2 = ImageView(context)
    private val alsoLikeRow = LinearLayout(context)
    private val alsoLikeCheck = ImageView(context)
    private val confirmBtn = TextView(context)
    private var dragStartY = 0f
    private var prevBackHandler: (() -> Boolean)? = null
    private var dismissing = false

    init {
        isClickable = true

        backdrop.apply {
            setBackgroundColor(BvTheme.color(ColorRole.Overlay))
            visibility = if (embeddedInColumn) GONE else VISIBLE
            if (!embeddedInColumn && !BvTheme.reduceMotion) {
                alpha = 0f
                animate().alpha(1f).setDuration(BvTheme.Motion.RELEASE_MS).start()
            }
            setOnClickListener { dismiss() }
        }
        addView(backdrop, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        sheetCard.apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            if (embeddedInColumn) {
                setPadding(0, 0, 0, BvTheme.dp(20))
                setBackgroundColor(BvTheme.color(ColorRole.Surface))
            } else {
                val pad = BvTheme.dp(20)
                setPadding(pad, BvTheme.dp(12), pad, BvTheme.dp(20))
                background = BvComponents.roundedBg(ColorRole.Surface, BvTheme.Radius.PANEL, ColorRole.CardBorder)
            }
            isClickable = true
        }

        if (embeddedInColumn) {
            val header = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(BvTheme.dp(18), 0, BvTheme.dp(8), 0)
            }
            val headerTitle = TextView(context).apply {
                text = "投币"
                BvTheme.applyText(this, TextRole.SectionTitle, ColorRole.TextPrimary)
            }
            header.addView(headerTitle, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            val closeBtn = BvComponents.createIconView(context, R.drawable.ic_close_16, 20, ColorRole.TextSecondary).apply {
                setPadding(BvTheme.dp(10), BvTheme.dp(10), BvTheme.dp(10), BvTheme.dp(10))
                BvComponents.applyPressFeedback(this)
                setOnClickListener { dismiss() }
            }
            header.addView(closeBtn, LinearLayout.LayoutParams(BvTheme.dp(44), BvTheme.dp(44)))
            sheetCard.addView(header, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(52)))
            val sep = View(context).apply { setBackgroundColor(BvTheme.color(ColorRole.Separator)) }
            sheetCard.addView(sep, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 1))
        } else {
            // Top drag handle
            val handle = View(context).apply {
                background = BvComponents.roundedBg(ColorRole.ControlFill, 2f)
            }
            sheetCard.addView(handle, LinearLayout.LayoutParams(BvTheme.dp(36), BvTheme.dp(4)).apply {
                bottomMargin = BvTheme.dp(12)
            })

            // Handle 1:1 vertical drag on bottom sheet
            sheetCard.setOnTouchListener { _, ev ->
                when (ev.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        dragStartY = ev.rawY
                        false
                    }
                    MotionEvent.ACTION_MOVE -> {
                        val dy = (ev.rawY - dragStartY).coerceAtLeast(0f)
                        if (dy > BvTheme.dpF(8f)) {
                            sheetCard.translationY = dy
                            true
                        } else false
                    }
                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                        if (sheetCard.translationY > BvTheme.dpF(90f)) {
                            dismiss()
                        } else {
                            sheetCard.animate().translationY(0f).setDuration(BvTheme.Motion.PANEL_MS).start()
                        }
                        false
                    }
                    else -> false
                }
            }
        }

        val bodyWrap = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL or if (embeddedInColumn) Gravity.CENTER_VERTICAL else Gravity.TOP
            if (embeddedInColumn) {
                setPadding(BvTheme.dp(20), BvTheme.dp(16), BvTheme.dp(20), 0)
            }
        }

        val title = TextView(context).apply {
            text = if (maxCanGive <= 0) "已达到本稿件投币上限 ($alreadyGiven/$limit)" else "给 UP 主投上硬币支持"
            BvTheme.applyText(this, TextRole.SectionTitle, ColorRole.TextPrimary)
            gravity = Gravity.CENTER
        }
        bodyWrap.addView(title, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
            bottomMargin = BvTheme.dp(14)
        })

        mascotImage.apply {
            scaleType = ImageView.ScaleType.FIT_CENTER
            setImageResource(if (selectedCount == 2) R.drawable.ic_coin_mascot_22_2 else R.drawable.ic_coin_mascot_22_1)
        }
        bodyWrap.addView(mascotImage, LinearLayout.LayoutParams(BvTheme.dp(108), BvTheme.dp(116)).apply {
            bottomMargin = BvTheme.dp(14)
        })

        val cardsRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
        }
        card1 = buildCoinOption(1, R.drawable.ic_coin_block_1, check1, enabled = maxCanGive >= 1)
        card2 = buildCoinOption(2, R.drawable.ic_coin_block_2, check2, enabled = maxCanGive >= 2)
        cardsRow.addView(card1, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
            marginEnd = BvTheme.dp(12)
        })
        cardsRow.addView(card2, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        bodyWrap.addView(cardsRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
            bottomMargin = BvTheme.dp(14)
        })

        alsoLikeRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(8), BvTheme.dp(6), BvTheme.dp(8), BvTheme.dp(12))
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                alsoLike = !alsoLike
                refreshSelectionUi()
            }
        }
        alsoLikeCheck.scaleType = ImageView.ScaleType.FIT_CENTER
        alsoLikeRow.addView(alsoLikeCheck, LinearLayout.LayoutParams(BvTheme.dp(18), BvTheme.dp(18)).apply {
            marginEnd = BvTheme.dp(8)
        })
        val alsoLikeLabel = TextView(context).apply {
            text = "同时点赞稿件"
            BvTheme.applyText(this, TextRole.Body, ColorRole.TextSecondary)
        }
        alsoLikeRow.addView(alsoLikeLabel)
        bodyWrap.addView(alsoLikeRow, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        if (embeddedInColumn) {
            sheetCard.addView(bodyWrap, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        } else {
            sheetCard.addView(bodyWrap, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        }

        confirmBtn.apply {
            text = if (maxCanGive <= 0) "关闭" else "确定投币"
            gravity = Gravity.CENTER
            setPadding(0, BvTheme.dp(12), 0, BvTheme.dp(12))
            BvTheme.applyText(this, TextRole.Button, ColorRole.OnAccent)
            background = BvComponents.roundedBg(ColorRole.Accent, BvTheme.Radius.CONTROL)
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                if (maxCanGive > 0 && selectedCount > 0) {
                    onConfirm(selectedCount, alsoLike)
                }
                dismiss()
            }
        }
        sheetCard.addView(
            confirmBtn,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                if (embeddedInColumn) {
                    marginStart = BvTheme.dp(20)
                    marginEnd = BvTheme.dp(20)
                }
            },
        )

        if (embeddedInColumn) {
            addView(sheetCard, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            refreshSelectionUi()
            sheetCard.translationX = BvTheme.dpF(180f)
            sheetCard.animate().translationX(0f).setDuration(BvTheme.Motion.PANEL_MS).start()
        } else {
            addView(sheetCard, LayoutParams(LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply {
                marginStart = BvTheme.dp(12)
                marginEnd = BvTheme.dp(12)
                bottomMargin = BvTheme.dp(14)
            })
            addOnLayoutChangeListener { _, left, _, right, _, _, _, _, _ ->
                val avail = (right - left) - BvTheme.dp(24)
                if (avail > 0) {
                    val capW = BvTheme.dp(360).coerceAtMost(avail)
                    val lp = sheetCard.layoutParams as? LayoutParams
                    if (lp != null && lp.width != capW) {
                        lp.width = capW
                        sheetCard.layoutParams = lp
                    }
                }
            }
            refreshSelectionUi()
            sheetCard.translationY = BvTheme.dpF(180f)
            sheetCard.animate().translationY(0f).setDuration(BvTheme.Motion.PANEL_MS).start()
        }
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        val old = BvOverlayBackBridge.dismissHandler
        if (old != null && prevBackHandler == null) {
            prevBackHandler = old
        }
        BvOverlayBackBridge.dismissHandler = {
            dismiss()
            true
        }
    }

    override fun onDetachedFromWindow() {
        BvOverlayBackBridge.dismissHandler = prevBackHandler
        prevBackHandler = null
        super.onDetachedFromWindow()
    }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        if (ev.actionMasked == MotionEvent.ACTION_DOWN) {
            parent?.requestDisallowInterceptTouchEvent(true)
        }
        return super.dispatchTouchEvent(ev)
    }

    private fun buildCoinOption(
        count: Int,
        blockRes: Int,
        checkIcon: ImageView,
        enabled: Boolean,
    ): LinearLayout {
        val col = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(BvTheme.dp(12), BvTheme.dp(12), BvTheme.dp(12), BvTheme.dp(12))
            alpha = if (enabled) 1f else 0.4f
            isEnabled = enabled
            if (enabled) {
                BvComponents.applyPressFeedback(this)
                setOnClickListener {
                    selectedCount = count
                    refreshSelectionUi()
                }
            }
        }
        val blockImg = ImageView(context).apply {
            setImageResource(blockRes)
            scaleType = ImageView.ScaleType.FIT_CENTER
        }
        col.addView(blockImg, LinearLayout.LayoutParams(BvTheme.dp(64), BvTheme.dp(64)).apply {
            bottomMargin = BvTheme.dp(6)
        })

        val labelRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
        }
        checkIcon.scaleType = ImageView.ScaleType.FIT_CENTER
        labelRow.addView(checkIcon, LinearLayout.LayoutParams(BvTheme.dp(16), BvTheme.dp(16)).apply {
            marginEnd = BvTheme.dp(4)
        })
        val label = TextView(context).apply {
            text = "${count} 个硬币"
            BvTheme.applyText(this, TextRole.Button, ColorRole.TextPrimary)
        }
        labelRow.addView(label)
        col.addView(labelRow)
        return col
    }

    private fun refreshSelectionUi() {
        mascotImage.setImageResource(
            if (selectedCount == 2) R.drawable.ic_coin_mascot_22_2 else R.drawable.ic_coin_mascot_22_1,
        )
        card1.background = BvComponents.roundedBg(
            if (selectedCount == 1) ColorRole.AccentSoft else ColorRole.ControlFill,
            14f,
            if (selectedCount == 1) ColorRole.Accent else ColorRole.CardBorder,
        )
        card2.background = BvComponents.roundedBg(
            if (selectedCount == 2) ColorRole.AccentSoft else ColorRole.ControlFill,
            14f,
            if (selectedCount == 2) ColorRole.Accent else ColorRole.CardBorder,
        )
        check1.setImageResource(if (selectedCount == 1) R.drawable.ic_check_filled_20 else R.drawable.ic_check_20)
        BvComponents.tintIcon(check1, if (selectedCount == 1) ColorRole.Accent else ColorRole.TextTertiary)
        check2.setImageResource(if (selectedCount == 2) R.drawable.ic_check_filled_20 else R.drawable.ic_check_20)
        BvComponents.tintIcon(check2, if (selectedCount == 2) ColorRole.Accent else ColorRole.TextTertiary)

        alsoLikeCheck.setImageResource(if (alsoLike) R.drawable.ic_check_filled_20 else R.drawable.ic_check_20)
        BvComponents.tintIcon(alsoLikeCheck, if (alsoLike) ColorRole.Accent else ColorRole.TextTertiary)
    }

    fun dismiss() {
        if (dismissing) return
        dismissing = true
        backdrop.animate().setListener(null).cancel()
        sheetCard.animate().setListener(null).cancel()
        if (BvTheme.reduceMotion || !isAttachedToWindow) {
            onDismiss()
            return
        }
        if (!embeddedInColumn) {
            backdrop.animate().alpha(0f).setDuration(BvTheme.Motion.RELEASE_MS).start()
        }
        val anim = sheetCard.animate()
            .alpha(0f)
            .setDuration(BvTheme.Motion.RELEASE_MS)
        if (embeddedInColumn) {
            anim.translationX(BvTheme.dpF(200f))
        } else {
            anim.translationY(BvTheme.dpF(180f))
        }
        anim.withEndAction { onDismiss() }.start()
    }
}
