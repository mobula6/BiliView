package com.dsh.bilinative.ui.comment

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.PorterDuff
import android.graphics.PorterDuffColorFilter
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.widget.ImageView
import com.dsh.bilinative.R
import com.dsh.bilinative.theme.BvGlassView
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import kotlin.math.abs

/**
 * 44×44dp live Gaussian-blurred circular comment trigger shared across ALL comment surfaces
 * (portrait video comments, tablet split comments, dynamic detail comments, fullscreen side
 * comments, and reply detail panels).
 *
 * Uses [BvGlassView] with zero harsh shadow and hairline glass border so it blends naturally
 * with the bottom progressive blur layer across light, dark, wallpaper, and fullscreen modes.
 *
 * Dual interaction:
 * - Tap -> expand full [CommentComposerBar] and immediately focus input + show soft keyboard.
 * - Right-to-left swipe (`dx < -slop`) -> expand full [CommentComposerBar] in preview-only mode
 *   without focusing or opening the soft keyboard.
 */
class FullscreenComposerFab(
    context: Context,
    private val onTapExpandAndFocus: () -> Unit,
    private val onSwipeExpandPreview: () -> Unit,
) : BvGlassView(
    context = context,
    radiusDp = 22f,
    tintRole = ColorRole.ComposerGlassTint,
    opaqueFallbackRole = ColorRole.ControlFill,
    borderRole = ColorRole.ComposerGlassBorder,
    blurRadiusPx = 7,
) {

    private val iconView = ImageView(context).apply {
        setImageResource(R.drawable.ic_comment_20)
        scaleType = ImageView.ScaleType.FIT_CENTER
    }
    private val draftDot = View(context).apply {
        visibility = GONE
    }
    private val draftDotBg = GradientDrawable().apply {
        shape = GradientDrawable.OVAL
    }
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
    private var darkGlassOverride = false
    private var downRawX = 0f
    private var downRawY = 0f
    private var swipedLeft = false
    private var movedBeyondSlop = false

    init {
        isClickable = true
        isFocusable = true
        clipChildren = false
        clipToPadding = false
        contentDescription = "发一条友善的评论"
        setShadowEnabled(false)
        setShadowElevationDp(0f)
        elevation = 0f

        addView(
            iconView,
            LayoutParams(BvTheme.dp(20), BvTheme.dp(20), Gravity.CENTER),
        )
        draftDot.background = draftDotBg
        addView(
            draftDot,
            LayoutParams(BvTheme.dp(8), BvTheme.dp(8), Gravity.TOP or Gravity.END).apply {
                topMargin = BvTheme.dp(3)
                marginEnd = BvTheme.dp(3)
            },
        )
        applyTheme()
    }

    fun setBackdropSource(source: View?, useSolidBackdrop: Boolean) {
        customBackdropSource = source
        useSolidThemeBackdrop = useSolidBackdrop && !darkGlassOverride
        resetCaptureThrottle()
        invalidate()
    }

    fun setUseSolidBackdrop(useSolidBackdrop: Boolean) {
        useSolidThemeBackdrop = useSolidBackdrop && !darkGlassOverride
        resetCaptureThrottle()
        invalidate()
    }

    fun setDarkGlassOverride(enabled: Boolean) {
        if (darkGlassOverride == enabled) return
        darkGlassOverride = enabled
        if (enabled) {
            useSolidThemeBackdrop = false
            setGlassStyle(
                radiusDp = 22f,
                tintRole = ColorRole.PlayerMenuScrim,
                opaqueFallbackRole = ColorRole.PlayerMenuScrimOpaque,
                borderRole = ColorRole.PlayerMenuBorder,
            )
        } else {
            setGlassStyle(
                radiusDp = 22f,
                tintRole = ColorRole.ComposerGlassTint,
                opaqueFallbackRole = ColorRole.ControlFill,
                borderRole = ColorRole.ComposerGlassBorder,
            )
        }
    }

    fun setHasDraft(hasDraft: Boolean) {
        draftDot.visibility = if (hasDraft) VISIBLE else GONE
    }

    override fun applyTheme() {
        setShadowEnabled(false)
        setShadowElevationDp(0f)
        elevation = 0f
        if (darkGlassOverride) {
            iconView.colorFilter = PorterDuffColorFilter(BvTheme.color(ColorRole.OnMedia, dark = true), PorterDuff.Mode.SRC_IN)
            draftDotBg.setColor(BvTheme.color(ColorRole.Accent, dark = true))
            draftDotBg.setStroke(BvTheme.dp(1), BvTheme.color(ColorRole.PlayerMenuScrimOpaque, dark = true))
        } else {
            iconView.colorFilter = PorterDuffColorFilter(BvTheme.color(ColorRole.TextPrimary), PorterDuff.Mode.SRC_IN)
            draftDotBg.setColor(BvTheme.color(ColorRole.Accent))
            draftDotBg.setStroke(BvTheme.dp(1), BvTheme.color(ColorRole.Surface))
        }
        super.applyTheme()
        invalidate()
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(ev: MotionEvent): Boolean {
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downRawX = ev.rawX
                downRawY = ev.rawY
                swipedLeft = false
                movedBeyondSlop = false
                parent?.requestDisallowInterceptTouchEvent(true)
                animate().cancel()
                if (!BvTheme.reduceMotion) {
                    animate().scaleX(0.92f).scaleY(0.92f).setDuration(90L).start()
                }
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                val dx = ev.rawX - downRawX
                val dy = ev.rawY - downRawY
                if (abs(dx) > touchSlop || abs(dy) > touchSlop) {
                    movedBeyondSlop = true
                }
                if (!swipedLeft && dx < -touchSlop && abs(dx) > abs(dy) * 1.1f) {
                    swipedLeft = true
                    animate().cancel()
                    scaleX = 1f
                    scaleY = 1f
                    onSwipeExpandPreview()
                    return true
                }
                return true
            }
            MotionEvent.ACTION_UP -> {
                animate().cancel()
                scaleX = 1f
                scaleY = 1f
                if (!swipedLeft && !movedBeyondSlop) {
                    performClick()
                    onTapExpandAndFocus()
                }
                return true
            }
            MotionEvent.ACTION_CANCEL -> {
                animate().cancel()
                scaleX = 1f
                scaleY = 1f
                return true
            }
        }
        return super.onTouchEvent(ev)
    }

    override fun performClick(): Boolean {
        super.performClick()
        return true
    }
}
