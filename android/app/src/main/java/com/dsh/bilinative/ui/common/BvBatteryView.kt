package com.dsh.bilinative.ui.common

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.os.BatteryManager
import android.view.View
import androidx.core.graphics.ColorUtils
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import kotlin.math.max
import kotlin.math.roundToInt

data class BatterySnapshot(
    val level: Int,
    val isCharging: Boolean,
)

fun readBatteryState(context: Context): BatterySnapshot {
    val intent = try {
        context.applicationContext.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
    } catch (_: Throwable) {
        null
    }
    return parseBatteryIntent(intent)
}

internal fun parseBatteryIntent(intent: Intent?): BatterySnapshot {
    if (intent == null) return BatterySnapshot(level = -1, isCharging = false)
    val rawLevel = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
    val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
    val pct = if (rawLevel >= 0 && scale > 0) {
        ((rawLevel * 100f) / scale.toFloat()).roundToInt().coerceIn(0, 100)
    } else {
        -1
    }
    val status = intent.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
    val charging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
        status == BatteryManager.BATTERY_STATUS_FULL
    return BatterySnapshot(level = pct, isCharging = charging)
}

/**
 * 1:1 Canvas battery glyph matching iOS `BNDockView` (36x16dp + 2x6dp nub) and
 * `BNPlayerView` (32x14dp + 2x5dp nub, `onMedia = true`).
 * Draws proportional 1.5dp-inset fill bar, 3 state colors (Charging/Full Success,
 * Low <=20% Danger, Normal TextPrimary/OnMedia), and dual-layer inverse-clipped
 * 9.5sp Semibold monospaced digits with zero allocations in `onDraw`.
 */
class BvBatteryView @JvmOverloads constructor(
    context: Context,
    private var onMedia: Boolean = false,
) : View(context) {

    companion object {
        fun readBatteryState(context: Context): BatterySnapshot =
            com.dsh.bilinative.ui.common.readBatteryState(context)
    }

    private var level: Int = -1
    private var isCharging: Boolean = false
    private var compact: Boolean = false
    private var labelText: String = "--"

    private val outlineRect = RectF()
    private val borderRect = RectF()
    private val fillRect = RectF()
    private val nubRect = RectF()
    private val fillClipPath = Path()

    private val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val nubPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textAlign = Paint.Align.CENTER
        fontFeatureSettings = "tnum"
    }
    private val fontMetrics = Paint.FontMetrics()

    init {
        isClickable = false
        isFocusable = false
        configurePaint()
        refresh(context)
    }

    private fun configurePaint() {
        val textSp = if (compact && !onMedia) 8.5f else BvTheme.TextRole.Badge.sp
        textPaint.textSize = BvTheme.spF(textSp)
        textPaint.typeface = BvTheme.semiboldTypeface()
        borderPaint.strokeWidth = BvTheme.dpF(1f)
    }

    fun setOnMediaStyle(onMedia: Boolean) {
        if (this.onMedia == onMedia) return
        this.onMedia = onMedia
        configurePaint()
        requestLayout()
        invalidate()
    }

    fun setCompactStyle(compact: Boolean) {
        if (this.compact == compact) return
        this.compact = compact
        configurePaint()
        requestLayout()
        invalidate()
    }

    fun refresh(ctx: Context = context) {
        val snap = com.dsh.bilinative.ui.common.readBatteryState(ctx)
        setState(snap.level, snap.isCharging)
    }

    fun updateFromIntent(intent: Intent?) {
        val snap = parseBatteryIntent(intent)
        setState(snap.level, snap.isCharging)
    }

    fun setState(level: Int, isCharging: Boolean) {
        val normalized = if (level < 0) -1 else level.coerceIn(0, 100)
        if (this.level == normalized && this.isCharging == isCharging) return
        this.level = normalized
        this.isCharging = isCharging
        this.labelText = if (normalized < 0) "--" else normalized.toString()
        contentDescription = if (normalized < 0) {
            "电量未知"
        } else {
            if (isCharging) "电量 $normalized%，充电中" else "电量 $normalized%"
        }
        invalidate()
    }

    fun applyTheme() {
        configurePaint()
        invalidate()
    }

    private fun bodyWidthDp(): Float = when {
        onMedia -> 32f
        compact -> 30f
        else -> 36f
    }

    private fun bodyHeightDp(): Float = when {
        onMedia -> 14f
        compact -> 13.5f
        else -> 16f
    }

    private fun nubWidthDp(): Float = 2f

    private fun nubHeightDp(): Float = when {
        onMedia -> 5f
        compact -> 5f
        else -> 6f
    }

    private fun leftBalancePadDp(): Float = if (onMedia || compact) 0f else (1f + nubWidthDp())

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val totalW = BvTheme.dpF(leftBalancePadDp() + bodyWidthDp() + 1f + nubWidthDp()).roundToInt()
        val totalH = BvTheme.dpF(bodyHeightDp()).roundToInt()
        setMeasuredDimension(
            resolveSize(totalW, widthMeasureSpec),
            resolveSize(totalH, heightMeasureSpec),
        )
    }

    override fun onDraw(canvas: Canvas) {
        val x0 = BvTheme.dpF(leftBalancePadDp())
        val bodyW = BvTheme.dpF(bodyWidthDp())
        val bodyH = BvTheme.dpF(bodyHeightDp())
        val nubGap = BvTheme.dpF(1f)
        val nubW = BvTheme.dpF(nubWidthDp())
        val nubH = BvTheme.dpF(nubHeightDp())
        val cornerR = BvTheme.dpF(BvTheme.Radius.MICRO)
        val nubR = BvTheme.dpF(1f)
        val inset = borderPaint.strokeWidth
        val fillR = (cornerR - inset).coerceAtLeast(BvTheme.dpF(2.8f))
        val halfStroke = borderPaint.strokeWidth * 0.5f

        val dark = BvTheme.isDark
        val pct = level
        val unknown = pct < 0
        val low = !unknown && pct <= 20
        val charging = !unknown && isCharging

        // Colors matching BNDockView.m:962-990 and BNPlayerView.m:3048-3091
        val outlineBgColor = if (onMedia) {
            ColorUtils.setAlphaComponent(BvTheme.PURE_WHITE, (255f * (if (unknown) 0.12f else 0.14f)).roundToInt())
        } else {
            ColorUtils.setAlphaComponent(BvTheme.color(ColorRole.TextTertiary), (255f * (if (dark) 0.22f else 0.16f)).roundToInt())
        }

        val borderColor = when {
            unknown && onMedia -> ColorUtils.setAlphaComponent(BvTheme.PURE_WHITE, (255f * 0.55f).roundToInt())
            unknown -> ColorUtils.setAlphaComponent(BvTheme.color(ColorRole.TextTertiary), (255f * 0.60f).roundToInt())
            charging -> ColorUtils.setAlphaComponent(
                BvTheme.color(ColorRole.Success),
                (255f * (if (onMedia) 0.90f else 0.85f)).roundToInt(),
            )
            low -> ColorUtils.setAlphaComponent(
                BvTheme.color(ColorRole.Danger),
                (255f * (if (onMedia) 0.90f else 0.85f)).roundToInt(),
            )
            onMedia -> ColorUtils.setAlphaComponent(BvTheme.PURE_WHITE, (255f * 0.68f).roundToInt())
            else -> ColorUtils.setAlphaComponent(
                BvTheme.color(ColorRole.TextSecondary),
                (255f * (if (dark) 0.55f else 0.45f)).roundToInt(),
            )
        }

        val fillColor = when {
            unknown -> 0
            charging -> BvTheme.color(ColorRole.Success)
            low -> BvTheme.color(ColorRole.Danger)
            onMedia -> BvTheme.PURE_WHITE
            else -> BvTheme.color(ColorRole.TextPrimary)
        }

        val baseTextColor = when {
            unknown && onMedia -> ColorUtils.setAlphaComponent(BvTheme.PURE_WHITE, (255f * 0.62f).roundToInt())
            unknown -> BvTheme.color(ColorRole.TextTertiary)
            onMedia -> BvTheme.PURE_WHITE
            else -> BvTheme.color(ColorRole.TextPrimary)
        }

        val inverseTextColor = if (onMedia && !charging && !low) {
            BvTheme.PURE_BLACK
        } else if (dark) {
            BvTheme.color(ColorRole.Background)
        } else {
            BvTheme.color(ColorRole.OnAccent)
        }

        // 1. Outline background
        outlineRect.set(x0, 0f, x0 + bodyW, bodyH)
        bgPaint.color = outlineBgColor
        canvas.drawRoundRect(outlineRect, cornerR, cornerR, bgPaint)

        // 2. Positive nub
        val nubTop = (bodyH - nubH) * 0.5f
        nubRect.set(x0 + bodyW + nubGap, nubTop, x0 + bodyW + nubGap + nubW, nubTop + nubH)
        nubPaint.color = borderColor
        canvas.drawRoundRect(nubRect, nubR, nubR, nubPaint)

        // 3. Proportional fill width (flush against inner stroke edge so 100% fill has zero dark gap)
        val maxFillW = (bodyW - inset * 2f).coerceAtLeast(0f)
        val fillW = if (unknown || pct <= 0) {
            0f
        } else {
            max(BvTheme.dpF(2f), (maxFillW * (pct / 100f)).roundToInt().toFloat()).coerceAtMost(maxFillW)
        }

        if (fillW > 0f && fillColor != 0) {
            fillRect.set(x0 + inset, inset, x0 + inset + fillW, bodyH - inset)
            fillPaint.color = fillColor
            canvas.drawRoundRect(fillRect, fillR, fillR, fillPaint)
        }

        // 4. Dual-layer inverse-clipped percentage text centered inside battery body
        textPaint.getFontMetrics(fontMetrics)
        val textX = x0 + bodyW * 0.5f
        val textY = bodyH * 0.5f - (fontMetrics.ascent + fontMetrics.descent) * 0.5f

        textPaint.color = baseTextColor
        canvas.drawText(labelText, textX, textY, textPaint)

        if (fillW > 0f && fillColor != 0) {
            fillClipPath.rewind()
            fillClipPath.addRoundRect(fillRect, fillR, fillR, Path.Direction.CW)
            val save = canvas.save()
            canvas.clipPath(fillClipPath)
            textPaint.color = inverseTextColor
            canvas.drawText(labelText, textX, textY, textPaint)
            canvas.restoreToCount(save)
        }

        // 5. Outline 1dp border drawn on top so inner fill edge sits cleanly inside stroke
        borderRect.set(x0 + halfStroke, halfStroke, x0 + bodyW - halfStroke, bodyH - halfStroke)
        borderPaint.color = borderColor
        canvas.drawRoundRect(borderRect, cornerR, cornerR, borderPaint)
    }
}
