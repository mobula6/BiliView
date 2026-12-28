package com.dsh.bilinative.ui.detail

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.animation.LinearInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.graphics.ColorUtils
import com.dsh.bilinative.R
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.SocialSnapshot
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvComponents
import kotlin.math.cos
import kotlin.math.sin

/**
 * 5-column evenly-spaced video interaction bar matching iOS BNVideoActionBar:
 * 点赞 (tap) / 一键三连 (long-press 0.22s hold -> 1.10s charge -> burst), 不喜欢, 投币, 收藏, 分享.
 * All 5 icons are 28dp with Micro (11sp) labels in a 60dp bar.
 */
class VideoActionBar(
    context: Context,
    private val onLikeTap: () -> Unit,
    private val onTripleLongPress: () -> Unit,
    private val onDislikeTap: () -> Unit = {},
    private val onCoinTap: () -> Unit,
    private val onFavoriteTap: () -> Unit,
    private val onShareTap: () -> Unit,
) : LinearLayout(context) {

    private class ActionColView(
        context: Context,
        val iconRes: Int,
        initialLabel: String,
        iconInsetDp: Float = 0f,
    ) : FrameLayout(context) {

        val content = LinearLayout(context)
        val icon: ImageView = BvComponents.createIconView(context, iconRes, 28, ColorRole.TextSecondary)
        val label: TextView = TextView(context)

        var active = false
        var chargeProgress = 0f
            set(value) {
                field = value.coerceIn(0f, 1f)
                val scale = if (field > 0f) 1f + 0.14f * field else 1f
                icon.scaleX = scale
                icon.scaleY = scale
                if (field > 0f) {
                    val baseTint = BvTheme.color(if (active) ColorRole.Accent else ColorRole.TextSecondary)
                    val accent = BvTheme.color(ColorRole.Accent)
                    icon.setColorFilter(ColorUtils.blendARGB(baseTint, accent, field))
                } else {
                    BvComponents.tintIcon(icon, if (active) ColorRole.Accent else ColorRole.TextSecondary)
                }
                invalidate()
            }

        private var burstProgress = -1f
        private var burstAnimator: ValueAnimator? = null
        private val ringRect = RectF()
        private val trackPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = BvTheme.dpF(2.6f)
        }
        private val arcPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
            strokeWidth = BvTheme.dpF(2.6f)
        }
        private val burstRingPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = BvTheme.dpF(2.5f)
        }
        private val particlePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
        }

        init {
            setWillNotDraw(false)
            clipChildren = false
            clipToPadding = false
            minimumHeight = BvTheme.dp(60)

            content.apply {
                orientation = VERTICAL
                gravity = Gravity.CENTER
                setPadding(BvTheme.dp(4), BvTheme.dp(6), BvTheme.dp(4), BvTheme.dp(6))
            }
            label.apply {
                text = initialLabel
                gravity = Gravity.CENTER
                maxLines = 1
                setPadding(0, BvTheme.dp(4), 0, 0)
            }
            if (iconInsetDp > 0f) {
                val p = kotlin.math.round(BvTheme.dpF(iconInsetDp)).toInt()
                icon.setPadding(p, p, p, p)
            }
            content.addView(icon, LinearLayout.LayoutParams(BvTheme.dp(28), BvTheme.dp(28)))
            content.addView(label, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
            addView(content, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            BvComponents.applyPressFeedback(this)
        }

        fun playBurst() {
            chargeProgress = 0f
            if (BvTheme.reduceMotion) {
                alpha = 0.72f
                animate().alpha(1f).setDuration(BvTheme.Motion.PRESS_MS).start()
                return
            }
            burstAnimator?.cancel()
            burstAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
                duration = 460L
                addUpdateListener {
                    burstProgress = it.animatedValue as Float
                    invalidate()
                }
                start()
            }
            icon.animate().cancel()
            icon.scaleX = 0.85f
            icon.scaleY = 0.85f
            icon.animate()
                .scaleX(1.24f)
                .scaleY(1.24f)
                .setDuration(150L)
                .withEndAction {
                    icon.animate()
                        .scaleX(0.94f)
                        .scaleY(0.94f)
                        .setDuration(110L)
                        .withEndAction {
                            icon.animate().scaleX(1f).scaleY(1f).setDuration(100L).start()
                        }
                        .start()
                }
                .start()
        }

        override fun dispatchDraw(canvas: Canvas) {
            super.dispatchDraw(canvas)
            val cx = width / 2f
            val cy = BvTheme.dpF(6f) + BvTheme.dpF(14f)
            val radius = BvTheme.dpF(17f)

            if (chargeProgress > 0f) {
                val accent = BvTheme.color(ColorRole.Accent)
                trackPaint.color = ColorUtils.setAlphaComponent(accent, 46)
                arcPaint.color = accent
                ringRect.set(cx - radius, cy - radius, cx + radius, cy + radius)
                canvas.drawOval(ringRect, trackPaint)
                canvas.drawArc(ringRect, -90f, 360f * chargeProgress, false, arcPaint)
            }

            if (burstProgress in 0f..0.999f) {
                val t = burstProgress
                val accent = BvTheme.color(ColorRole.Accent)
                val gold = BvTheme.color(ColorRole.CoinGold)
                val ringScale = 0.95f + 0.70f * t
                val ringAlpha = ((1f - t) * 235f).toInt().coerceIn(0, 255)
                burstRingPaint.color = ColorUtils.setAlphaComponent(accent, ringAlpha)
                canvas.drawCircle(cx, cy, radius * ringScale, burstRingPaint)

                val pAlpha = ((1f - t) * 255f).toInt().coerceIn(0, 255)
                val dist = BvTheme.dpF(12f + 16f * t)
                val dotRadius = BvTheme.dpF(2.5f * (1f - 0.5f * t))
                for (i in 0 until 8) {
                    val angle = i * (Math.PI / 4.0)
                    val px = cx + (cos(angle) * dist).toFloat()
                    val py = cy + (sin(angle) * dist).toFloat()
                    particlePaint.color = ColorUtils.setAlphaComponent(if (i % 2 == 0) accent else gold, pAlpha)
                    canvas.drawCircle(px, py, dotRadius, particlePaint)
                }
            }
        }
    }

    private val likeCol: ActionColView
    private val dislikeCol: ActionColView
    private val coinCol: ActionColView
    private val favCol: ActionColView
    private val shareCol: ActionColView
    private var lastSnapshot: SocialSnapshot? = null
    private var darkGlassOverride = false

    fun setDarkGlassOverride(enabled: Boolean) {
        if (darkGlassOverride == enabled) return
        darkGlassOverride = enabled
        applyTheme()
    }
    private var disliked = false

    private var chargeAnimator: ValueAnimator? = null
    private var retractAnimator: ValueAnimator? = null
    private var holdPendingRunnable: Runnable? = null
    private var tripleCharging = false
    private var tripleCompletedThisPress = false
    private var downX = 0f
    private var downY = 0f

    init {
        orientation = HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        clipChildren = false
        clipToPadding = false
        setPadding(0, BvTheme.dp(4), 0, BvTheme.dp(4))

        likeCol = ActionColView(context, R.drawable.ic_thumb_up_filled_28, "点赞")
        setupLikeLongPress()

        dislikeCol = ActionColView(context, R.drawable.ic_thumb_down_filled_28, "不喜欢")
        dislikeCol.setOnClickListener {
            disliked = !disliked
            pulseIcon(dislikeCol.icon)
            applyTheme()
            onDislikeTap()
        }

        coinCol = ActionColView(context, R.drawable.ic_coin_filled_28, "投币")
        coinCol.setOnClickListener {
            pulseIcon(coinCol.icon)
            onCoinTap()
        }

        favCol = ActionColView(context, R.drawable.ic_star_filled_28, "收藏", iconInsetDp = 1.5f)
        favCol.setOnClickListener {
            pulseIcon(favCol.icon)
            onFavoriteTap()
        }

        shareCol = ActionColView(context, R.drawable.ic_share_filled_28, "转发")
        shareCol.setOnClickListener {
            pulseIcon(shareCol.icon)
            onShareTap()
        }

        addView(likeCol, LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        addView(dislikeCol, LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        addView(coinCol, LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        addView(favCol, LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        addView(shareCol, LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))

        applyTheme()
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun setupLikeLongPress() {
        val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
        likeCol.setOnTouchListener { v, ev ->
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = ev.x
                    downY = ev.y
                    tripleCompletedThisPress = false
                    cancelCharge(retract = false)
                    val runnable = Runnable { startTripleCharge() }
                    holdPendingRunnable = runnable
                    v.postDelayed(runnable, 220L)
                }
                MotionEvent.ACTION_MOVE -> {
                    if (!tripleCharging) {
                        val dx = ev.x - downX
                        val dy = ev.y - downY
                        if (dx * dx + dy * dy > touchSlop * touchSlop) {
                            holdPendingRunnable?.let { v.removeCallbacks(it) }
                            holdPendingRunnable = null
                        }
                    } else if (ev.x < -BvTheme.dpF(18f) || ev.x > v.width + BvTheme.dpF(18f) ||
                        ev.y < -BvTheme.dpF(18f) || ev.y > v.height + BvTheme.dpF(18f)
                    ) {
                        cancelCharge(retract = true)
                    }
                }
                MotionEvent.ACTION_UP -> {
                    holdPendingRunnable?.let { v.removeCallbacks(it) }
                    holdPendingRunnable = null
                    v.parent?.requestDisallowInterceptTouchEvent(false)
                    if (tripleCompletedThisPress) {
                        tripleCompletedThisPress = false
                    } else if (tripleCharging) {
                        cancelCharge(retract = true)
                    } else {
                        if (disliked) disliked = false
                        pulseIcon(likeCol.icon)
                        onLikeTap()
                    }
                }
                MotionEvent.ACTION_CANCEL -> {
                    holdPendingRunnable?.let { v.removeCallbacks(it) }
                    holdPendingRunnable = null
                    v.parent?.requestDisallowInterceptTouchEvent(false)
                    cancelCharge(retract = true)
                }
            }
            true
        }
    }

    private fun startTripleCharge() {
        holdPendingRunnable = null
        tripleCharging = true
        retractAnimator?.cancel()
        likeCol.parent?.requestDisallowInterceptTouchEvent(true)
        performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
        chargeAnimator?.cancel()
        chargeAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 1100L
            interpolator = LinearInterpolator()
            addUpdateListener { anim ->
                val p = anim.animatedValue as Float
                likeCol.chargeProgress = p
                coinCol.chargeProgress = p
                favCol.chargeProgress = p
                if (p >= 1f && tripleCharging) {
                    completeTripleCharge()
                }
            }
            start()
        }
    }

    private fun completeTripleCharge() {
        tripleCharging = false
        tripleCompletedThisPress = true
        chargeAnimator?.cancel()
        performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
        likeCol.playBurst()
        coinCol.playBurst()
        favCol.playBurst()
        onTripleLongPress()
    }

    private fun cancelCharge(retract: Boolean) {
        holdPendingRunnable?.let { likeCol.removeCallbacks(it) }
        holdPendingRunnable = null
        chargeAnimator?.cancel()
        if (!tripleCharging && !retract) {
            likeCol.chargeProgress = 0f
            coinCol.chargeProgress = 0f
            favCol.chargeProgress = 0f
            return
        }
        val wasCharging = tripleCharging
        tripleCharging = false
        val start = likeCol.chargeProgress
        if (retract && wasCharging && start > 0f && !BvTheme.reduceMotion) {
            retractAnimator?.cancel()
            retractAnimator = ValueAnimator.ofFloat(start, 0f).apply {
                duration = BvTheme.Motion.RELEASE_MS
                addUpdateListener { anim ->
                    val p = anim.animatedValue as Float
                    likeCol.chargeProgress = p
                    coinCol.chargeProgress = p
                    favCol.chargeProgress = p
                }
                start()
            }
        } else {
            likeCol.chargeProgress = 0f
            coinCol.chargeProgress = 0f
            favCol.chargeProgress = 0f
        }
    }

    override fun onDetachedFromWindow() {
        cancelCharge(retract = false)
        super.onDetachedFromWindow()
    }

    fun isDisliked(): Boolean = disliked

    private fun pulseIcon(icon: ImageView) {
        if (BvTheme.reduceMotion) return
        icon.animate().cancel()
        icon.scaleX = 0.86f
        icon.scaleY = 0.86f
        icon.animate()
            .scaleX(1f)
            .scaleY(1f)
            .setDuration(BvTheme.Motion.RELEASE_MS)
            .start()
    }

    fun bind(snap: SocialSnapshot?) {
        lastSnapshot = snap
        if (snap == null) {
            disliked = false
            likeCol.icon.setImageResource(R.drawable.ic_thumb_up_filled_28)
            likeCol.label.text = "点赞"
            dislikeCol.icon.setImageResource(R.drawable.ic_thumb_down_filled_28)
            dislikeCol.label.text = "不喜欢"
            coinCol.icon.setImageResource(R.drawable.ic_coin_filled_28)
            coinCol.label.text = "投币"
            favCol.icon.setImageResource(R.drawable.ic_star_filled_28)
            favCol.label.text = "收藏"
            shareCol.icon.setImageResource(R.drawable.ic_share_filled_28)
            shareCol.label.text = "转发"
            applyTheme()
            return
        }

        if (snap.liked && disliked) disliked = false
        likeCol.icon.setImageResource(R.drawable.ic_thumb_up_filled_28)
        likeCol.label.text = if (snap.likeCount > 0L) BiliModels.formatCount(snap.likeCount) else "点赞"

        dislikeCol.icon.setImageResource(R.drawable.ic_thumb_down_filled_28)
        dislikeCol.label.text = "不喜欢"

        coinCol.icon.setImageResource(R.drawable.ic_coin_filled_28)
        coinCol.label.text = when {
            snap.coinCount > 0L -> BiliModels.formatCount(snap.coinCount)
            snap.coinGiven > 0 -> "已投 ${snap.coinGiven}"
            else -> "投币"
        }

        favCol.icon.setImageResource(R.drawable.ic_star_filled_28)
        favCol.label.text = when {
            snap.favCount > 0L -> BiliModels.formatCount(snap.favCount)
            snap.favorited -> "已收藏"
            else -> "收藏"
        }

        shareCol.icon.setImageResource(R.drawable.ic_share_filled_28)
        shareCol.label.text = if (snap.shareCount > 0L) BiliModels.formatCount(snap.shareCount) else "转发"

        applyTheme()
    }

    fun applyTheme() {
        val snap = lastSnapshot
        val dark = darkGlassOverride
        val likeActive = snap?.liked == true
        val coinActive = (snap?.coinGiven ?: 0) > 0
        val favActive = snap?.favorited == true

        likeCol.active = likeActive
        BvComponents.tintIcon(likeCol.icon, if (likeActive) ColorRole.Accent else ColorRole.TextSecondary, darkOverride = dark)
        BvTheme.applyText(likeCol.label, TextRole.Micro, if (likeActive) ColorRole.AccentText else ColorRole.TextTertiary, darkOverride = dark)

        dislikeCol.active = disliked
        BvComponents.tintIcon(dislikeCol.icon, if (disliked) ColorRole.Accent else ColorRole.TextSecondary, darkOverride = dark)
        BvTheme.applyText(dislikeCol.label, TextRole.Micro, if (disliked) ColorRole.AccentText else ColorRole.TextTertiary, darkOverride = dark)

        coinCol.active = coinActive
        BvComponents.tintIcon(coinCol.icon, if (coinActive) ColorRole.Accent else ColorRole.TextSecondary, darkOverride = dark)
        BvTheme.applyText(coinCol.label, TextRole.Micro, if (coinActive) ColorRole.AccentText else ColorRole.TextTertiary, darkOverride = dark)

        favCol.active = favActive
        BvComponents.tintIcon(favCol.icon, if (favActive) ColorRole.Accent else ColorRole.TextSecondary, darkOverride = dark)
        BvTheme.applyText(favCol.label, TextRole.Micro, if (favActive) ColorRole.AccentText else ColorRole.TextTertiary, darkOverride = dark)

        shareCol.active = false
        BvComponents.tintIcon(shareCol.icon, ColorRole.TextSecondary, darkOverride = dark)
        BvTheme.applyText(shareCol.label, TextRole.Micro, ColorRole.TextTertiary, darkOverride = dark)
    }
}
