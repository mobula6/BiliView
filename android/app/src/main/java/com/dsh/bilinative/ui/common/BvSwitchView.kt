package com.dsh.bilinative.ui.common

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.animation.DecelerateInterpolator
import androidx.core.graphics.ColorUtils
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import kotlin.math.abs

/**
 * 1:1 iOS `UISwitch` custom Canvas toggle (51x31dp capsule track, 27dp pure-white knob,
 * ColorRole.ControlFill off-track, BNColorRoleAccent active pink track, horizontal drag-to-toggle,
 * disabled dimming, and smooth 180ms glide).
 */
class BvSwitchView(context: Context) : View(context) {

    var forceDarkSurface: Boolean = false
        set(value) {
            if (field == value) return
            field = value
            invalidate()
        }

    var isChecked: Boolean = false
        set(value) {
            if (field == value) return
            field = value
            animateToTarget(if (value) 1f else 0f)
            contentDescription = if (value) "已开启" else "已关闭"
        }

    var onCheckedChangeListener: ((Boolean) -> Unit)? = null

    private val trackRect = RectF()
    private val knobRect = RectF()
    private val shadowRect = RectF()
    private val trackPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val knobPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val shadowPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }

    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
    private var thumbProgress = 0f
    private var pressed = false
    private var dragging = false
    private var downX = 0f
    private var downY = 0f
    private var dragStartProgress = 0f
    private var animator: ValueAnimator? = null
    private val interpolator = DecelerateInterpolator(1.6f)

    init {
        isClickable = true
        isFocusable = true
        contentDescription = "已关闭"
        alpha = if (isEnabled) 1f else 0.45f
    }

    override fun setEnabled(enabled: Boolean) {
        super.setEnabled(enabled)
        alpha = if (enabled) 1f else 0.45f
        if (!enabled) {
            pressed = false
            dragging = false
        }
        invalidate()
    }

    fun setChecked(checked: Boolean, animated: Boolean = false) {
        if (!animated) {
            if (checked == isChecked && (animator?.isRunning == true || animator?.isStarted == true)) return
            animator?.cancel()
            animator = null
            setCheckedInternal(checked, animate = false)
            thumbProgress = if (checked) 1f else 0f
            invalidate()
        } else {
            isChecked = checked
        }
    }

    private fun setCheckedInternal(checked: Boolean, animate: Boolean) {
        if (isChecked == checked) return
        // Temporarily assign via reflection-free path: use a flag or invoke setter only when animating
        if (animate) {
            isChecked = checked
        } else {
            animator?.cancel()
            // Directly set backing state without launching ValueAnimator
            skipNextAnimation = true
            isChecked = checked
            skipNextAnimation = false
        }
    }

    private var skipNextAnimation = false

    fun setOnCheckedChangeListener(listener: (Any, Boolean) -> Unit) {
        onCheckedChangeListener = { checked -> listener(this, checked) }
    }

    fun applyTheme() {
        invalidate()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = BvTheme.dp(51)
        val h = BvTheme.dp(31)
        setMeasuredDimension(resolveSize(w, widthMeasureSpec), resolveSize(h, heightMeasureSpec))
    }

    private fun animateToTarget(target: Float) {
        if (skipNextAnimation) {
            thumbProgress = target
            invalidate()
            return
        }
        animator?.cancel()
        if (BvTheme.reduceMotion || !isAttachedToWindow) {
            thumbProgress = target
            invalidate()
            return
        }
        val start = thumbProgress
        if (start == target) return
        animator = ValueAnimator.ofFloat(start, target).apply {
            duration = 180L
            interpolator = this@BvSwitchView.interpolator
            addUpdateListener {
                thumbProgress = it.animatedValue as Float
                invalidate()
            }
            start()
        }
    }

    override fun performClick(): Boolean {
        return super.performClick()
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (!isEnabled) return false
        val pad = BvTheme.dpF(2f)
        val knobD = (height - pad * 2f).coerceAtLeast(BvTheme.dpF(18f))
        val travel = (width - pad * 2f - knobD).coerceAtLeast(1f)

        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                pressed = true
                dragging = false
                downX = event.x
                downY = event.y
                dragStartProgress = thumbProgress
                animator?.cancel()
                parent?.requestDisallowInterceptTouchEvent(true)
                invalidate()
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                val dx = event.x - downX
                val dy = event.y - downY
                if (!dragging && abs(dx) > touchSlop * 0.5f && abs(dx) >= abs(dy)) {
                    dragging = true
                }
                if (dragging) {
                    thumbProgress = (dragStartProgress + dx / travel).coerceIn(0f, 1f)
                    invalidate()
                }
                return true
            }
            MotionEvent.ACTION_UP -> {
                val wasDragging = dragging
                pressed = false
                dragging = false
                val inside = event.x in -BvTheme.dpF(8f)..(width + BvTheme.dpF(8f)) &&
                    event.y in -BvTheme.dpF(8f)..(height + BvTheme.dpF(8f))
                val next = if (wasDragging) {
                    thumbProgress >= 0.5f
                } else if (inside) {
                    !isChecked
                } else {
                    isChecked
                }
                if (next != isChecked) {
                    isChecked = next
                    performClick()
                    onCheckedChangeListener?.invoke(next)
                } else {
                    animateToTarget(if (isChecked) 1f else 0f)
                }
                return true
            }
            MotionEvent.ACTION_CANCEL -> {
                pressed = false
                dragging = false
                animateToTarget(if (isChecked) 1f else 0f)
                return true
            }
        }
        return super.onTouchEvent(event)
    }

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        if (w <= 0f || h <= 0f) return

        val trackR = h * 0.5f
        trackRect.set(0f, 0f, w, h)
        trackPaint.color = ColorUtils.blendARGB(
            if (forceDarkSurface) {
                BvTheme.color(ColorRole.SwitchOffTrack, dark = true)
            } else {
                BvTheme.color(ColorRole.SwitchOffTrack)
            },
            BvTheme.color(ColorRole.Accent),
            thumbProgress,
        )
        canvas.drawRoundRect(trackRect, trackR, trackR, trackPaint)

        val pad = BvTheme.dpF(2f)
        val knobD = (h - pad * 2f).coerceAtLeast(BvTheme.dpF(18f))
        val stretch = if (pressed) BvTheme.dpF(4f) else 0f
        val knobW = knobD + stretch
        val travel = (w - pad * 2f - knobW).coerceAtLeast(0f)
        val knobLeft = pad + travel * thumbProgress
        val knobTop = pad
        val knobR = knobD * 0.5f

        shadowRect.set(knobLeft, knobTop + BvTheme.dpF(1.5f), knobLeft + knobW, knobTop + knobD + BvTheme.dpF(2.2f))
        shadowPaint.color = if (forceDarkSurface) {
            BvTheme.color(ColorRole.SwitchKnobShadow, dark = true)
        } else {
            BvTheme.color(ColorRole.SwitchKnobShadow)
        }
        canvas.drawRoundRect(shadowRect, knobR, knobR, shadowPaint)

        knobRect.set(knobLeft, knobTop, knobLeft + knobW, knobTop + knobD)
        knobPaint.color = BvTheme.color(ColorRole.OnAccent)
        canvas.drawRoundRect(knobRect, knobR, knobR, knobPaint)
    }

    override fun onDetachedFromWindow() {
        animator?.cancel()
        animator = null
        super.onDetachedFromWindow()
    }
}
