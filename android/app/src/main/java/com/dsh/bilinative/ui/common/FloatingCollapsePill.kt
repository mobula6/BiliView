package com.dsh.bilinative.ui.common

import android.content.Context
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.graphics.ColorUtils
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.dsh.bilinative.R
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole

/**
 * Implemented by expandable long-text items (long image/text dynamics, long comments).
 * Articles/columns MUST return `isExcludedFromFloatingCollapse() == true`.
 */
interface ExpandableLongItem {
    fun isLongItemExpanded(): Boolean
    fun isExcludedFromFloatingCollapse(): Boolean = false
    fun getInlineCollapseToggleView(): View?
    fun collapseFromFloatingPill()
}

/**
 * X-style floating "显示更少" frosted pill that appears bottom-center when the user
 * is scrolling in the middle of an expanded long dynamic or long comment (top scrolled
 * off-screen, native inline collapse toggle not yet visible at bottom).
 */
class FloatingCollapsePill(context: Context) : LinearLayout(context) {

    private companion object {
        val SPRING = PathInterpolator(0.22f, 1.0f, 0.36f, 1.0f)
    }

    private val chevronIcon = BvComponents.createIconView(context, R.drawable.ic_chevron_down_16, 14, ColorRole.TextPrimary)
    private val labelView = TextView(context)
    private var darkGlassOverride = false
    private var showing = false
    private var activeTarget: ExpandableLongItem? = null
    private var activeRecycler: RecyclerView? = null
    private var activeAdapterPos: Int = RecyclerView.NO_POSITION
    private val tmpRect = Rect()

    init {
        orientation = HORIZONTAL
        gravity = Gravity.CENTER
        minimumHeight = BvTheme.dp(36)
        setPadding(BvTheme.dp(16), 0, BvTheme.dp(18), 0)
        elevation = BvTheme.dpF(8f)
        isClickable = true
        isFocusable = true
        visibility = GONE
        alpha = 0f
        translationY = BvTheme.dpF(12f)
        scaleX = 0.95f
        scaleY = 0.95f

        chevronIcon.rotation = 180f
        addView(
            chevronIcon,
            LayoutParams(BvTheme.dp(14), BvTheme.dp(14)).apply {
                marginEnd = BvTheme.dp(6)
            },
        )
        labelView.apply {
            text = "显示更少"
            maxLines = 1
            includeFontPadding = false
        }
        addView(labelView, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        BvComponents.applyPressFeedback(this)
        setOnClickListener {
            val target = activeTarget
            val rv = activeRecycler
            val pos = activeAdapterPos
            setPillVisible(false)
            activeTarget = null
            if (target != null) {
                target.collapseFromFloatingPill()
                if (rv != null && pos != RecyclerView.NO_POSITION) {
                    val lm = rv.layoutManager as? LinearLayoutManager
                    rv.post {
                        lm?.scrollToPositionWithOffset(pos, BvTheme.dp(8))
                    }
                }
            }
        }
        applyTheme()
    }

    fun setDarkGlassOverride(dark: Boolean) {
        if (darkGlassOverride == dark) return
        darkGlassOverride = dark
        applyTheme()
    }

    fun applyTheme() {
        val effectiveDark = BvTheme.isDark || darkGlassOverride
        val solidSurface = BvTheme.color(ColorRole.Surface, dark = effectiveDark)
        val fillColor = if (BvTheme.reduceTransparency) {
            solidSurface
        } else {
            ColorUtils.setAlphaComponent(solidSurface, if (effectiveDark) 224 else 236)
        }
        val borderColor = if (effectiveDark) {
            ColorUtils.setAlphaComponent(BvTheme.color(ColorRole.TextPrimary, dark = true), 42)
        } else {
            ColorUtils.setAlphaComponent(BvTheme.color(ColorRole.CardBorder, dark = false), 220)
        }
        background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(18f)
            setColor(fillColor)
            setStroke(BvTheme.dp(1), borderColor)
        }
        BvTheme.applyText(labelView, TextRole.Button, ColorRole.TextPrimary, darkOverride = darkGlassOverride)
        BvComponents.tintIcon(chevronIcon, ColorRole.TextPrimary, darkOverride = darkGlassOverride)
    }

    fun updateBottomMargin(bottomMarginPx: Int) {
        val lp = layoutParams as? FrameLayout.LayoutParams ?: return
        if (lp.bottomMargin != bottomMarginPx) {
            lp.bottomMargin = bottomMarginPx
            layoutParams = lp
        }
    }

    fun hideImmediate() {
        activeTarget = null
        activeRecycler = null
        activeAdapterPos = RecyclerView.NO_POSITION
        setPillVisible(false, immediate = true)
    }

    fun syncForRecyclerView(recycler: RecyclerView, bottomClearancePx: Int = BvTheme.dp(72)) {
        val rvH = recycler.height
        if (rvH <= 0) {
            setPillVisible(false)
            return
        }
        val topThreshold = -BvTheme.dp(24)
        val bottomVisibleLimit = (rvH - bottomClearancePx).coerceAtLeast(rvH / 2)

        var matchedView: View? = null
        var matchedItem: ExpandableLongItem? = null
        for (i in 0 until recycler.childCount) {
            val child = recycler.getChildAt(i)
            val item = child as? ExpandableLongItem ?: continue
            if (item.isExcludedFromFloatingCollapse() || !item.isLongItemExpanded()) continue
            if (child.height < (rvH * 0.55f).toInt()) continue
            if (child.top >= topThreshold) continue
            if (child.bottom <= bottomVisibleLimit) continue

            val toggle = item.getInlineCollapseToggleView()
            if (toggle != null && toggle.visibility == VISIBLE) {
                tmpRect.set(0, 0, toggle.width, toggle.height)
                try {
                    recycler.offsetDescendantRectToMyCoords(toggle, tmpRect)
                    // Native inline collapse toggle is already visible above bottom clearance -> hide floating pill
                    if (tmpRect.top <= bottomVisibleLimit) continue
                } catch (_: Throwable) {
                }
            }
            matchedView = child
            matchedItem = item
            break
        }

        if (matchedView != null && matchedItem != null) {
            activeTarget = matchedItem
            activeRecycler = recycler
            activeAdapterPos = recycler.getChildAdapterPosition(matchedView)
            setPillVisible(true)
        } else {
            activeTarget = null
            activeRecycler = null
            activeAdapterPos = RecyclerView.NO_POSITION
            setPillVisible(false)
        }
    }

    private fun setPillVisible(show: Boolean, immediate: Boolean = false) {
        if (showing == show && (!immediate || (show && visibility == VISIBLE) || (!show && visibility == GONE))) {
            return
        }
        showing = show
        animate().setListener(null).cancel()
        if (immediate || BvTheme.reduceMotion) {
            if (show) {
                visibility = VISIBLE
                alpha = 1f
                translationY = 0f
                scaleX = 1f
                scaleY = 1f
            } else {
                visibility = GONE
                alpha = 0f
                translationY = BvTheme.dpF(12f)
                scaleX = 0.95f
                scaleY = 0.95f
            }
            return
        }
        if (show) {
            if (visibility != VISIBLE) {
                visibility = VISIBLE
                alpha = 0f
                translationY = BvTheme.dpF(12f)
                scaleX = 0.95f
                scaleY = 0.95f
            }
            animate()
                .alpha(1f)
                .translationY(0f)
                .scaleX(1f)
                .scaleY(1f)
                .setDuration(220L)
                .setInterpolator(SPRING)
                .start()
        } else {
            animate()
                .alpha(0f)
                .translationY(BvTheme.dpF(10f))
                .scaleX(0.96f)
                .scaleY(0.96f)
                .setDuration(180L)
                .setInterpolator(SPRING)
                .withEndAction {
                    if (!showing) visibility = GONE
                }
                .start()
        }
    }
}
