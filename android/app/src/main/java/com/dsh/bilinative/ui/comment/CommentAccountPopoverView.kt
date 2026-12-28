package com.dsh.bilinative.ui.comment

import android.content.Context
import android.graphics.drawable.ColorDrawable
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.PopupWindow
import android.widget.TextView
import com.dsh.bilinative.R
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvGlassPopupSurface
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvComponents

/**
 * 1:1 port of `BNCommentAccountPopoverView` (`dual_account_picker.jpg`):
 * Compact frosted-glass dual-card popover anchored above the composer's
 * account avatar button, allowing per-comment identity switching without
 * disturbing playback, scroll position, or typed draft.
 */
object CommentAccountPopoverView {

    fun present(
        context: Context,
        anchor: View,
        selectedSlot: Int,
        onSelectSlot: (Int) -> Unit,
        onAddAccountSlot: (Int) -> Unit,
    ) {
        val snap = AccountSession.snapshot()
        val surface = BvGlassPopupSurface(
            context = context,
            darkMenuStyle = BvTheme.isDark,
            radiusDp = BvTheme.Radius.PANEL,
        )
        val col = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(BvTheme.dp(10), BvTheme.dp(10), BvTheme.dp(10), BvTheme.dp(10))
        }
        surface.addView(col, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        val popupWidth = BvTheme.dp(236)
        val popup = PopupWindow(
            surface,
            popupWidth,
            ViewGroup.LayoutParams.WRAP_CONTENT,
            true,
        ).apply {
            isOutsideTouchable = true
            setBackgroundDrawable(ColorDrawable(0))
            elevation = BvTheme.dpF(10f)
        }

        for (slotIdx in 0..1) {
            val info = snap.slot(slotIdx)
            val isMain = slotIdx == snap.mainSlot
            val active = slotIdx == selectedSlot && info?.loggedIn == true
            val slotTag = if (isMain) "主" else "副"
            val roleTag = if (isMain) "主号" else "副号"

            val card = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(BvTheme.dp(10), BvTheme.dp(9), BvTheme.dp(10), BvTheme.dp(9))
                background = BvComponents.roundedBg(
                    if (active) ColorRole.AccentSoft else ColorRole.SurfaceTranslucent,
                    BvTheme.Radius.SURFACE,
                    if (active) ColorRole.Accent else ColorRole.CardBorder,
                )
                BvComponents.applyPressFeedback(this)
                setOnClickListener {
                    popup.dismiss()
                    if (info != null && info.loggedIn) {
                        onSelectSlot(slotIdx)
                    } else {
                        onAddAccountSlot(slotIdx)
                    }
                }
            }

            if (info != null && info.loggedIn && info.face.isNotBlank()) {
                val av = ImageView(context).apply { scaleType = ImageView.ScaleType.CENTER_CROP }
                BvImageLoader.loadAvatar(av, info.face)
                card.addView(av, LinearLayout.LayoutParams(BvTheme.dp(28), BvTheme.dp(28)).apply {
                    marginEnd = BvTheme.dp(10)
                })
            } else {
                val badgeCircle = TextView(context).apply {
                    text = slotTag
                    gravity = Gravity.CENTER
                    BvTheme.applyText(this, TextRole.Meta, if (active) ColorRole.OnAccent else ColorRole.TextSecondary)
                    background = BvComponents.roundedBg(
                        if (active) ColorRole.Accent else ColorRole.ControlFill,
                        14f,
                    )
                }
                card.addView(badgeCircle, LinearLayout.LayoutParams(BvTheme.dp(28), BvTheme.dp(28)).apply {
                    marginEnd = BvTheme.dp(10)
                })
            }

            val nameView = TextView(context).apply {
                text = when {
                    info == null || !info.loggedIn -> "添加$roleTag"
                    info.expired -> "${info.uname.ifBlank { roleTag }} (过期)"
                    else -> info.uname.ifBlank { roleTag }
                }
                maxLines = 1
                ellipsize = android.text.TextUtils.TruncateAt.END
                BvTheme.applyText(
                    this,
                    TextRole.Button,
                    when {
                        info?.expired == true -> ColorRole.Danger
                        active -> ColorRole.AccentText
                        info?.loggedIn == true -> ColorRole.TextPrimary
                        else -> ColorRole.ReplyLink
                    },
                )
            }
            card.addView(nameView, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginEnd = BvTheme.dp(6)
            })

            if (info != null && info.loggedIn) {
                val roleView = TextView(context).apply {
                    text = roleTag
                    BvTheme.applyText(this, TextRole.Micro, if (active) ColorRole.AccentText else ColorRole.TextTertiary)
                }
                card.addView(roleView, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                    marginEnd = BvTheme.dp(4)
                })
                if (active) {
                    val check = BvComponents.createIconView(context, R.drawable.ic_check_16, 14, ColorRole.Accent)
                    card.addView(check)
                }
            }

            col.addView(card, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                if (slotIdx == 0) bottomMargin = BvTheme.dp(8)
            })
        }

        surface.measure(
            View.MeasureSpec.makeMeasureSpec(popupWidth, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED),
        )
        val anchorLoc = IntArray(2)
        anchor.getLocationInWindow(anchorLoc)
        val x = (anchorLoc[0] + anchor.width - popupWidth + BvTheme.dp(28)).coerceAtLeast(BvTheme.dp(12))
        val y = (anchorLoc[1] - surface.measuredHeight - BvTheme.dp(10)).coerceAtLeast(BvTheme.dp(24))
        popup.showAtLocation(anchor, Gravity.NO_GRAVITY, x, y)
    }
}
