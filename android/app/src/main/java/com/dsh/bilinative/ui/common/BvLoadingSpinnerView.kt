package com.dsh.bilinative.ui.common

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.view.View
import android.view.animation.LinearInterpolator
import androidx.core.graphics.ColorUtils
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * 1:1 port of iOS UIActivityIndicatorView (12-spoke Apple spinner).
 * Animation ticks ONLY while attached, visible, and shown — zero idle CPU/frame wakeups.
 */
class BvLoadingSpinnerView @JvmOverloads constructor(
    context: Context,
    private var colorRole: ColorRole = ColorRole.TextTertiary,
) : View(context) {

    private companion object {
        const val SPOKE_COUNT = 12
        const val CYCLE_MS = 900L
    }

    private val spokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
    }

    private var animator: ValueAnimator? = null
    private var activeStep = 0
    private var baseColor = BvTheme.color(colorRole)

    fun setColorRole(role: ColorRole) {
        if (colorRole != role) {
            colorRole = role
            applyTheme()
        }
    }

    fun applyTheme() {
        baseColor = BvTheme.color(colorRole)
        invalidate()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        baseColor = BvTheme.color(colorRole)
        syncAnimationState()
    }

    override fun onDetachedFromWindow() {
        stopAnimator()
        super.onDetachedFromWindow()
    }

    override fun onVisibilityChanged(changedView: View, visibility: Int) {
        super.onVisibilityChanged(changedView, visibility)
        syncAnimationState()
    }

    override fun onWindowVisibilityChanged(visibility: Int) {
        super.onWindowVisibilityChanged(visibility)
        syncAnimationState()
    }

    private fun syncAnimationState() {
        val shouldRun = isAttachedToWindow &&
            visibility == VISIBLE &&
            windowVisibility == VISIBLE &&
            isShown &&
            !BvTheme.reduceMotion
        if (shouldRun) {
            startAnimator()
        } else {
            stopAnimator()
        }
    }

    private fun startAnimator() {
        if (animator?.isRunning == true) return
        animator = ValueAnimator.ofInt(0, SPOKE_COUNT - 1).apply {
            duration = CYCLE_MS
            repeatCount = ValueAnimator.INFINITE
            interpolator = LinearInterpolator()
            addUpdateListener { anim ->
                val v = anim.animatedValue as Int
                if (v != activeStep) {
                    activeStep = v
                    invalidate()
                }
            }
            start()
        }
    }

    private fun stopAnimator() {
        animator?.cancel()
        animator = null
    }

    override fun onDraw(canvas: Canvas) {
        val w = width - paddingLeft - paddingRight
        val h = height - paddingTop - paddingBottom
        val size = min(w, h).toFloat()
        if (size <= 2f) return

        val cx = paddingLeft + w * 0.5f
        val cy = paddingTop + h * 0.5f
        val outerR = size * 0.44f
        val innerR = outerR * 0.48f
        spokePaint.strokeWidth = max(BvTheme.dpF(1.3f), size * 0.088f)

        for (i in 0 until SPOKE_COUNT) {
            val age = (activeStep - i + SPOKE_COUNT) % SPOKE_COUNT
            val alphaFrac = 1f - (age.toFloat() / (SPOKE_COUNT - 1)) * 0.82f
            spokePaint.color = ColorUtils.setAlphaComponent(baseColor, (255f * alphaFrac).roundToInt().coerceIn(28, 255))
            val angleRad = Math.toRadians(i * 30.0 - 90.0)
            val cosA = cos(angleRad).toFloat()
            val sinA = sin(angleRad).toFloat()
            canvas.drawLine(
                cx + innerR * cosA,
                cy + innerR * sinA,
                cx + outerR * cosA,
                cy + outerR * sinA,
                spokePaint,
            )
        }
    }
}
