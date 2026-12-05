package com.dsh.bilinative.ui.common

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.view.MotionEvent
import android.view.View
import androidx.core.graphics.ColorUtils
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import kotlin.math.abs

/**
 * Custom token-styled horizontal slider matching `BvSwitchView`:
 * - 5dp rounded track + 10dp bordered circular thumb with subtle shadow
 * - Enabled: `Accent` filled track & thumb ring on `SwitchOffTrack` rail
 * - Disabled (`!isEnabled`): crisp neutral gray rail & thumb with ZERO red/pink bleed
 */
class BvSliderView(context: Context) : View(context) {

    var minValue: Float = 0f
    var maxValue: Float = 1f
    var value: Float = 0.5f
        private set

    var onValueChanged: ((Float) -> Unit)? = null

    private val trackHeightPx = BvTheme.dpF(5f)
    private val thumbRadiusPx = BvTheme.dpF(10f)
    private val sideInsetPx = thumbRadiusPx + BvTheme.dpF(2f)

    private val trackPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val shadowPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val thumbFillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val thumbStrokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = BvTheme.dpF(1.6f)
    }

    init {
        minimumHeight = BvTheme.dp(36)
        isClickable = true
        applyTheme()
    }

    fun setValue(newValue: Float, notify: Boolean = false) {
        val clamped = newValue.coerceIn(minValue, maxValue)
        if (abs(value - clamped) > 0.0005f) {
            value = clamped
            invalidate()
            if (notify) onValueChanged?.invoke(value)
        }
    }

    override fun setEnabled(enabled: Boolean) {
        if (isEnabled == enabled) return
        super.setEnabled(enabled)
        applyTheme()
        invalidate()
    }

    fun applyTheme() {
        val railColor = BvTheme.color(ColorRole.SwitchOffTrack)
        trackPaint.color = railColor
        if (isEnabled) {
            fillPaint.color = BvTheme.color(ColorRole.Accent)
            shadowPaint.color = BvTheme.color(ColorRole.SwitchKnobShadow)
            thumbFillPaint.color = BvTheme.color(ColorRole.OnAccent)
            thumbStrokePaint.color = BvTheme.color(ColorRole.Accent)
        } else {
            val muted = BvTheme.color(ColorRole.TextTertiary)
            fillPaint.color = ColorUtils.setAlphaComponent(muted, 110)
            shadowPaint.color = ColorUtils.setAlphaComponent(BvTheme.color(ColorRole.SwitchKnobShadow), 80)
            thumbFillPaint.color = BvTheme.color(ColorRole.ControlFill)
            thumbStrokePaint.color = ColorUtils.setAlphaComponent(muted, 128)
        }
        invalidate()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val desiredW = suggestedMinimumWidth + paddingLeft + paddingRight
        val desiredH = BvTheme.dp(36) + paddingTop + paddingBottom
        setMeasuredDimension(
            resolveSize(desiredW, widthMeasureSpec),
            resolveSize(desiredH, heightMeasureSpec),
        )
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val availW = (width - paddingLeft - paddingRight - sideInsetPx * 2f).coerceAtLeast(1f)
        val startX = paddingLeft + sideInsetPx
        val endX = startX + availW
        val cy = paddingTop + (height - paddingTop - paddingBottom) * 0.5f
        val halfTrack = trackHeightPx * 0.5f
        val span = (maxValue - minValue).coerceAtLeast(0.0001f)
        val frac = ((value - minValue) / span).coerceIn(0f, 1f)
        val knobX = startX + availW * frac

        canvas.drawRoundRect(
            startX,
            cy - halfTrack,
            endX,
            cy + halfTrack,
            halfTrack,
            halfTrack,
            trackPaint,
        )
        if (knobX > startX + 0.5f) {
            canvas.drawRoundRect(
                startX,
                cy - halfTrack,
                knobX.coerceAtLeast(startX + trackHeightPx),
                cy + halfTrack,
                halfTrack,
                halfTrack,
                fillPaint,
            )
        }

        canvas.drawCircle(knobX, cy + BvTheme.dpF(1.2f), thumbRadiusPx + BvTheme.dpF(0.6f), shadowPaint)
        canvas.drawCircle(knobX, cy, thumbRadiusPx, thumbFillPaint)
        canvas.drawCircle(knobX, cy, thumbRadiusPx - thumbStrokePaint.strokeWidth * 0.5f, thumbStrokePaint)
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (!isEnabled) return false
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                parent?.requestDisallowInterceptTouchEvent(true)
                updateFromTouchX(event.x)
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                updateFromTouchX(event.x)
                return true
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                updateFromTouchX(event.x)
                parent?.requestDisallowInterceptTouchEvent(false)
                return true
            }
        }
        return super.onTouchEvent(event)
    }

    private fun updateFromTouchX(touchX: Float) {
        val availW = (width - paddingLeft - paddingRight - sideInsetPx * 2f).coerceAtLeast(1f)
        val startX = paddingLeft + sideInsetPx
        val frac = ((touchX - startX) / availW).coerceIn(0f, 1f)
        val next = minValue + (maxValue - minValue) * frac
        if (abs(next - value) > 0.0005f) {
            value = next
            invalidate()
            onValueChanged?.invoke(value)
        }
    }
}
