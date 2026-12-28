package com.dsh.bilinative.ui.common

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.animation.DecelerateInterpolator
import android.widget.FrameLayout
import androidx.core.graphics.ColorUtils
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import kotlin.math.abs

/**
 * Tactile top grab handle bar ("提手") for inline pages inside VideoDetailPage comments column:
 * - Dragging up (or tapping) expands the inline page smoothly to fullscreen
 * - While fullscreen, dragging down (or tapping) collapses back to the inline comment pane
 */
class InlineExpandHandleBar(context: Context) : FrameLayout(context) {

    var onRequestExpand: (() -> Unit)? = null
    var onRequestCollapse: (() -> Unit)? = null
    var onRequestDismiss: (() -> Unit)? = null
    var onDragDelta: ((dyPx: Float, expanded: Boolean) -> Unit)? = null
    var onDragCancel: (() -> Unit)? = null

    private val pillView = View(context)
    private val pillDrawable = GradientDrawable()
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
    private var darkGlassOverride = false
    private var isExpanded = false

    private var downRawX = 0f
    private var downRawY = 0f
    private var dragging = false
    private var velocityTracker: VelocityTracker? = null

    init {
        isClickable = true
        isFocusable = true
        clipChildren = false
        clipToPadding = false
        pillView.background = pillDrawable
        addView(
            pillView,
            LayoutParams(BvTheme.dp(36), BvTheme.dp(4), Gravity.CENTER),
        )
        applyTheme()
    }

    fun setExpandedState(expanded: Boolean) {
        if (isExpanded != expanded) {
            isExpanded = expanded
        }
    }

    fun setDarkGlassOverride(enabled: Boolean) {
        if (darkGlassOverride == enabled) return
        darkGlassOverride = enabled
        applyTheme()
    }

    fun applyTheme() {
        updatePillVisual(active = dragging)
    }

    private fun updatePillVisual(active: Boolean) {
        val dark = darkGlassOverride
        val baseColor = BvTheme.color(
            if (active) ColorRole.TextSecondary else ColorRole.TextTertiary,
            dark = BvTheme.isDark || dark,
        )
        pillDrawable.cornerRadius = BvTheme.dpF(2f)
        pillDrawable.setColor(ColorUtils.setAlphaComponent(baseColor, if (active) 230 else 160))
    }

    private fun animatePillScale(targetScaleX: Float) {
        if (BvTheme.reduceMotion) {
            pillView.scaleX = targetScaleX
            return
        }
        pillView.animate()
            .scaleX(targetScaleX)
            .setDuration(120L)
            .setInterpolator(DecelerateInterpolator())
            .start()
    }

    private fun addRawMovement(tracker: VelocityTracker?, ev: MotionEvent) {
        if (tracker == null) return
        val copy = MotionEvent.obtain(ev)
        copy.setLocation(ev.rawX, ev.rawY)
        tracker.addMovement(copy)
        copy.recycle()
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                parent?.requestDisallowInterceptTouchEvent(true)
                downRawX = event.rawX
                downRawY = event.rawY
                dragging = true
                velocityTracker?.recycle()
                velocityTracker = VelocityTracker.obtain()?.also { addRawMovement(it, event) }
                updatePillVisual(active = true)
                animatePillScale(1.12f)
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                addRawMovement(velocityTracker, event)
                val dy = event.rawY - downRawY
                val directional = if (!isExpanded) (-dy).coerceAtLeast(0f) else dy.coerceAtLeast(0f)
                val extraScale = (directional / BvTheme.dpF(120f)).coerceIn(0f, 1f) * 0.12f
                pillView.scaleX = 1.12f + extraScale
                onDragDelta?.invoke(dy, isExpanded)
                return true
            }
            MotionEvent.ACTION_UP -> {
                addRawMovement(velocityTracker, event)
                velocityTracker?.computeCurrentVelocity(1000)
                val vy = velocityTracker?.yVelocity ?: 0f
                velocityTracker?.recycle()
                velocityTracker = null

                val dx = event.rawX - downRawX
                val dy = event.rawY - downRawY
                dragging = false
                updatePillVisual(active = false)
                animatePillScale(1f)

                val isTap = abs(dx) < touchSlop && abs(dy) < touchSlop
                if (!isExpanded) {
                    if (dy <= -BvTheme.dpF(24f) || vy <= -BvTheme.dpF(380f) || isTap) {
                        onRequestExpand?.invoke()
                    } else if (onRequestDismiss != null && (dy >= BvTheme.dpF(32f) || vy >= BvTheme.dpF(380f))) {
                        onRequestDismiss?.invoke()
                    } else {
                        onDragCancel?.invoke()
                    }
                } else {
                    if (dy >= BvTheme.dpF(32f) || vy >= BvTheme.dpF(380f) || isTap) {
                        onRequestCollapse?.invoke()
                    } else {
                        onDragCancel?.invoke()
                    }
                }
                return true
            }
            MotionEvent.ACTION_CANCEL -> {
                velocityTracker?.recycle()
                velocityTracker = null
                dragging = false
                updatePillVisual(active = false)
                animatePillScale(1f)
                onDragCancel?.invoke()
                return true
            }
        }
        return super.onTouchEvent(event)
    }
}
