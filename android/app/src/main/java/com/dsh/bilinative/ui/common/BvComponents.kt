package com.dsh.bilinative.ui.common

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.graphics.ColorFilter
import android.graphics.PorterDuff
import android.graphics.PorterDuffColorFilter
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.text.TextUtils
import android.view.Gravity
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.ViewOutlineProvider
import android.view.animation.DecelerateInterpolator
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.annotation.DrawableRes
import androidx.core.graphics.ColorUtils
import com.dsh.bilinative.R
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import java.lang.ref.WeakReference
import java.util.Calendar
import java.util.Locale
import kotlin.math.abs
import kotlin.math.min

/**
 * Decoupled bridge allowing modal overlays (e.g. ImageViewerOverlay) attached above
 * NavigationHostView to intercept system back before underlying pages pop.
 */
object BvOverlayBackBridge {
    var dismissHandler: (() -> Boolean)? = null
}

data class SubpageHeaderHolder(
    val root: ViewGroup,
    val backBtn: ImageView,
    val titleView: TextView,
    val detailView: TextView,
)

object BvComponents {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var activeToastRef: WeakReference<View>? = null
    private var toastDismissRunnable: Runnable? = null

    fun roundedBg(
        fillRole: ColorRole,
        radiusDp: Float,
        strokeRole: ColorRole? = null,
        strokeDp: Int = 1,
        darkOverride: Boolean = false,
    ): GradientDrawable {
        val useDark = BvTheme.isDark || darkOverride
        return GradientDrawable().apply {
            setColor(BvTheme.color(fillRole, dark = useDark))
            cornerRadius = BvTheme.dpF(radiusDp)
            if (strokeRole != null) {
                setStroke(BvTheme.dp(strokeDp), BvTheme.color(strokeRole, dark = useDark))
            }
        }
    }

    fun roundedBgColor(
        fillColor: Int,
        radiusDp: Float,
        strokeColor: Int? = null,
        strokeDp: Int = 1,
    ): GradientDrawable {
        return GradientDrawable().apply {
            setColor(fillColor)
            cornerRadius = BvTheme.dpF(radiusDp)
            if (strokeColor != null) {
                setStroke(BvTheme.dp(strokeDp), strokeColor)
            }
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    fun applyPressFeedback(view: View) {
        view.setOnTouchListener { v, event ->
            if (BvTheme.reduceMotion) return@setOnTouchListener false
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    v.animate().cancel()
                    v.animate()
                        .scaleX(0.95f)
                        .scaleY(0.95f)
                        .alpha(0.84f)
                        .setDuration(BvTheme.Motion.PRESS_MS)
                        .start()
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    v.animate().cancel()
                    v.animate()
                        .scaleX(1f)
                        .scaleY(1f)
                        .alpha(1f)
                        .setDuration(BvTheme.Motion.RELEASE_MS)
                        .start()
                }
            }
            false
        }
    }

    fun stylePrimaryPill(tv: TextView, radiusDp: Float = 17f) {
        tv.gravity = Gravity.CENTER
        tv.minimumHeight = BvTheme.dp(34)
        tv.setPadding(BvTheme.dp(16), BvTheme.dp(7), BvTheme.dp(16), BvTheme.dp(7))
        BvTheme.applyText(tv, TextRole.Button, ColorRole.OnAccent)
        tv.background = roundedBg(ColorRole.Accent, radiusDp)
        applyPressFeedback(tv)
    }

    fun styleSecondaryPill(tv: TextView, radiusDp: Float = 17f) {
        tv.gravity = Gravity.CENTER
        tv.minimumHeight = BvTheme.dp(34)
        tv.setPadding(BvTheme.dp(14), BvTheme.dp(7), BvTheme.dp(14), BvTheme.dp(7))
        BvTheme.applyText(tv, TextRole.Button, ColorRole.TextPrimary)
        tv.background = roundedBg(ColorRole.ControlFill, radiusDp, ColorRole.CardBorder)
        applyPressFeedback(tv)
    }

    fun styleDangerPill(tv: TextView, radiusDp: Float = 17f) {
        tv.gravity = Gravity.CENTER
        tv.minimumHeight = BvTheme.dp(34)
        tv.setPadding(BvTheme.dp(14), BvTheme.dp(7), BvTheme.dp(14), BvTheme.dp(7))
        BvTheme.applyText(tv, TextRole.Button, ColorRole.Danger)
        tv.background = roundedBg(ColorRole.ControlFill, radiusDp, ColorRole.CardBorder)
        applyPressFeedback(tv)
    }

    fun createIconView(
        context: Context,
        @DrawableRes resId: Int,
        sizeDp: Int = 20,
        tintRole: ColorRole? = ColorRole.TextPrimary,
    ): ImageView {
        return ImageView(context).apply {
            setImageResource(resId)
            scaleType = ImageView.ScaleType.FIT_CENTER
            if (tintRole != null) {
                colorFilter = PorterDuffColorFilter(BvTheme.color(tintRole), PorterDuff.Mode.SRC_IN)
            }
            val px = BvTheme.dp(sizeDp)
            layoutParams = ViewGroup.LayoutParams(px, px)
        }
    }

    fun tintIcon(view: ImageView, tintRole: ColorRole, darkOverride: Boolean = false) {
        val cf: ColorFilter = PorterDuffColorFilter(BvTheme.color(tintRole, dark = BvTheme.isDark || darkOverride), PorterDuff.Mode.SRC_IN)
        view.colorFilter = cf
    }

    fun styleSurfaceCard(
        view: View,
        radiusDp: Float = BvTheme.Radius.PANEL,
        useTranslucentWhenWallpaper: Boolean = true,
        darkOverride: Boolean = false,
    ) {
        val useDark = BvTheme.isDark || darkOverride
        val hasBg = useTranslucentWhenWallpaper && BvBackgroundManager.hasWallpaper()
        val fillRole = if (hasBg) ColorRole.SurfaceTranslucent else ColorRole.Surface
        view.background = GradientDrawable().apply {
            setColor(BvTheme.color(fillRole, dark = useDark))
            cornerRadius = BvTheme.dpF(radiusDp)
            setStroke(1, BvTheme.color(ColorRole.CardBorder, dark = useDark))
        }
        view.outlineProvider = ViewOutlineProvider.BACKGROUND
        view.clipToOutline = true
        view.elevation = 0f
    }

    fun createIconBadge(
        context: Context,
        @DrawableRes iconRes: Int,
        iconDp: Int = 18,
        boxDp: Int = 32,
    ): Pair<FrameLayout, ImageView> {
        val badge = FrameLayout(context)
        val icon = ImageView(context).apply {
            setImageResource(iconRes)
            scaleType = ImageView.ScaleType.FIT_CENTER
        }
        badge.addView(icon, FrameLayout.LayoutParams(BvTheme.dp(iconDp), BvTheme.dp(iconDp), Gravity.CENTER))
        badge.layoutParams = LinearLayout.LayoutParams(BvTheme.dp(boxDp), BvTheme.dp(boxDp))
        return badge to icon
    }

    fun applyIconBadgeTheme(
        badge: FrameLayout,
        icon: ImageView,
        tintRole: ColorRole = ColorRole.AccentText,
        bgColorOverride: Int? = null,
        radiusDp: Float = BvTheme.Radius.CONTROL,
    ) {
        val bgColor = bgColorOverride ?: BvTheme.color(ColorRole.AccentSoft)
        badge.background = GradientDrawable().apply {
            setColor(bgColor)
            cornerRadius = BvTheme.dpF(radiusDp)
        }
        tintIcon(icon, tintRole)
    }

    fun createSubpageHeader(
        context: Context,
        title: String,
        detail: String = "",
        maxWidthDp: Int = 0,
        onBack: () -> Unit,
    ): SubpageHeaderHolder {
        val row = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = BvTheme.dp(52)
        }

        val backBtn = ImageView(context).apply {
            setImageResource(R.drawable.ic_chevron_left_20)
            scaleType = ImageView.ScaleType.FIT_CENTER
            setPadding(BvTheme.dp(2), BvTheme.dp(12), BvTheme.dp(22), BvTheme.dp(12))
            contentDescription = "返回"
            isClickable = true
            isFocusable = true
            applyPressFeedback(this)
            setOnClickListener { onBack() }
        }
        val targetPx = BvTheme.dp(BvTheme.Layout.TOUCH_TARGET_MIN)
        row.addView(backBtn, LinearLayout.LayoutParams(targetPx, targetPx))

        val titleView = TextView(context).apply {
            text = title
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        row.addView(
            titleView,
            LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginEnd = BvTheme.dp(BvTheme.Space.S12)
            },
        )

        val detailView = TextView(context).apply {
            text = detail
            maxLines = 1
            gravity = Gravity.END
            visibility = if (detail.isBlank()) View.GONE else View.VISIBLE
        }
        row.addView(detailView, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        val root: ViewGroup = if (maxWidthDp > 0) {
            val maxPx = BvTheme.dp(maxWidthDp)
            object : FrameLayout(context) {
                override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
                    val availW = MeasureSpec.getSize(widthMeasureSpec)
                    val mode = MeasureSpec.getMode(widthMeasureSpec)
                    val cappedSpec = if (mode != MeasureSpec.UNSPECIFIED && availW > maxPx) {
                        MeasureSpec.makeMeasureSpec(maxPx, MeasureSpec.EXACTLY)
                    } else {
                        widthMeasureSpec
                    }
                    super.onMeasure(cappedSpec, heightMeasureSpec)
                    if (mode != MeasureSpec.UNSPECIFIED) {
                        setMeasuredDimension(resolveSize(availW, widthMeasureSpec), measuredHeight)
                    }
                }
            }.apply {
                addView(
                    row,
                    FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.WRAP_CONTENT,
                        Gravity.CENTER_HORIZONTAL,
                    ),
                )
            }
        } else {
            row
        }

        val holder = SubpageHeaderHolder(root, backBtn, titleView, detailView)
        applySubpageHeaderTheme(holder)
        return holder
    }

    fun applySubpageHeaderTheme(holder: SubpageHeaderHolder) {
        tintIcon(holder.backBtn, ColorRole.TextSecondary)
        BvTheme.applyText(holder.titleView, TextRole.PageTitle, ColorRole.TextPrimary)
        BvTheme.applyText(holder.detailView, TextRole.Meta, ColorRole.TextTertiary)
    }

    fun formatCount(count: Long): String {
        val n = count.coerceAtLeast(0L)
        return when {
            n >= 100_000_000L -> {
                val v = n / 100_000_000.0
                String.format(Locale.US, if (v >= 10.0) "%.0f亿" else "%.1f亿", v)
            }
            n >= 10_000L -> {
                val v = n / 10_000.0
                String.format(Locale.US, if (v >= 10.0) "%.0f万" else "%.1f万", v)
            }
            else -> n.toString()
        }
    }

    fun formatRelativeCommentTime(ctimeSec: Long, fallbackText: String = ""): String {
        if (ctimeSec <= 0L) return fallbackText
        val nowSec = System.currentTimeMillis() / 1000L
        val diff = (nowSec - ctimeSec).coerceAtLeast(0L)
        if (diff < 60L) return "刚刚"
        if (diff < 3600L) return "${diff / 60L}分钟前"
        if (diff < 86400L) {
            val calNow = Calendar.getInstance()
            val calThen = Calendar.getInstance().apply { timeInMillis = ctimeSec * 1000L }
            val sameDay = calNow.get(Calendar.YEAR) == calThen.get(Calendar.YEAR) &&
                calNow.get(Calendar.DAY_OF_YEAR) == calThen.get(Calendar.DAY_OF_YEAR)
            if (sameDay) return "${diff / 3600L}小时前"
            return "昨天"
        }
        val days = diff / 86400L
        if (days == 1L) return "昨天"
        if (days in 2L..3L) return "${days}天前"

        val calNow = Calendar.getInstance()
        val calThen = Calendar.getInstance().apply { timeInMillis = ctimeSec * 1000L }
        val sameYear = calNow.get(Calendar.YEAR) == calThen.get(Calendar.YEAR)
        val month = calThen.get(Calendar.MONTH) + 1
        val day = calThen.get(Calendar.DAY_OF_MONTH)
        return if (sameYear) {
            "${month}月${day}日"
        } else {
            "${calThen.get(Calendar.YEAR)}年${month}月${day}日"
        }
    }

    fun formatPublishTime(unixSec: Long, fallbackText: String = ""): String {
        if (unixSec <= 0L) return fallbackText
        val nowSec = System.currentTimeMillis() / 1000L
        val diff = (nowSec - unixSec).coerceAtLeast(0L)
        if (diff < 60L) return "刚刚"
        if (diff < 3600L) return "${diff / 60L}分钟前"
        if (diff < 86400L) return "${diff / 3600L}小时前"
        val days = diff / 86400L
        if (days == 1L) return "昨天"
        if (days in 2L..3L) return "${days}天前"
        val calNow = Calendar.getInstance()
        val calThen = Calendar.getInstance().apply { timeInMillis = unixSec * 1000L }
        val month = calThen.get(Calendar.MONTH) + 1
        val day = calThen.get(Calendar.DAY_OF_MONTH)
        return if (calNow.get(Calendar.YEAR) == calThen.get(Calendar.YEAR)) {
            "${month}月${day}日"
        } else {
            "${calThen.get(Calendar.YEAR)}-${String.format(Locale.US, "%02d-%02d", month, day)}"
        }
    }

    fun formatDate(unixSec: Long): String {
        if (unixSec <= 0L) return ""
        val cal = Calendar.getInstance().apply { timeInMillis = unixSec * 1000L }
        return String.format(
            Locale.US,
            "%04d-%02d-%02d",
            cal.get(Calendar.YEAR),
            cal.get(Calendar.MONTH) + 1,
            cal.get(Calendar.DAY_OF_MONTH),
        )
    }

    fun formatVideoDateTime(unixSec: Long): String {
        if (unixSec <= 0L) return ""
        val cal = Calendar.getInstance().apply { timeInMillis = unixSec * 1000L }
        return String.format(
            Locale.US,
            "%04d年%d月%d日 %02d:%02d",
            cal.get(Calendar.YEAR),
            cal.get(Calendar.MONTH) + 1,
            cal.get(Calendar.DAY_OF_MONTH),
            cal.get(Calendar.HOUR_OF_DAY),
            cal.get(Calendar.MINUTE),
        )
    }

    fun showToast(host: View, message: String, isError: Boolean = false) {
        if (message.isBlank()) return
        val targetParent = (host as? ViewGroup)
            ?: (host.rootView as? ViewGroup)
            ?: return
        toastDismissRunnable?.let { mainHandler.removeCallbacks(it) }
        activeToastRef?.get()?.let { old ->
            (old.parent as? ViewGroup)?.removeView(old)
        }

        val ctx = host.context
        val pill = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            background = roundedBg(ColorRole.TextPrimary, BvTheme.Radius.COVER)
            setPadding(BvTheme.dp(16), BvTheme.dp(12), BvTheme.dp(16), BvTheme.dp(12))
            elevation = BvTheme.dpF(6f)
            alpha = 0f
            isClickable = false
            isFocusable = false
        }
        val icon = createIconView(
            context = ctx,
            resId = if (isError) R.drawable.ic_alert_circle_16 else R.drawable.ic_check_16,
            sizeDp = 16,
            tintRole = if (isError) ColorRole.Danger else ColorRole.Success,
        )
        pill.addView(
            icon,
            LinearLayout.LayoutParams(BvTheme.dp(16), BvTheme.dp(16)).apply {
                marginEnd = BvTheme.dp(8)
            },
        )
        val label = TextView(ctx).apply {
            text = message
            maxLines = 2
            BvTheme.applyText(this, TextRole.Meta, ColorRole.Background)
        }
        pill.addView(label, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        val lp = FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
            Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL,
        ).apply {
            bottomMargin = BvTheme.dp(24)
            marginStart = BvTheme.dp(16)
            marginEnd = BvTheme.dp(16)
        }
        targetParent.addView(pill, lp)
        activeToastRef = WeakReference(pill)

        if (BvTheme.reduceMotion) {
            pill.alpha = 1f
        } else {
            pill.translationY = BvTheme.dpF(6f)
            pill.animate().alpha(1f).translationY(0f).setDuration(BvTheme.Motion.FADE_MS).start()
        }

        val hideTask = Runnable {
            if (BvTheme.reduceMotion) {
                (pill.parent as? ViewGroup)?.removeView(pill)
            } else {
                pill.animate().alpha(0f).setDuration(160L).setListener(object : AnimatorListenerAdapter() {
                    override fun onAnimationEnd(animation: Animator) {
                        (pill.parent as? ViewGroup)?.removeView(pill)
                    }
                }).start()
            }
        }
        toastDismissRunnable = hideTask
        mainHandler.postDelayed(hideTask, 1800L)
    }
}

/**
 * 1:1 port of iOS `BNFilterPillBar`: 32dp height horizontal scrollable capsule pills (r=16dp).
 */
class BvFilterPillBar(context: Context) : HorizontalScrollView(context) {
    private val row = LinearLayout(context).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
    }
    private val buttons = ArrayList<TextView>()
    private var darkGlassOverride = false

    var selectedIndex: Int = 0
        set(value) {
            if (value < 0 || value >= buttons.size) return
            field = value
            applyTheme()
        }

    var onSelectionChanged: ((Int) -> Unit)? = null

    fun setDarkGlassOverride(enabled: Boolean) {
        if (darkGlassOverride == enabled) return
        darkGlassOverride = enabled
        applyTheme()
    }

    init {
        isHorizontalScrollBarEnabled = false
        clipToPadding = false
        addView(row, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
    }

    fun setTitles(titles: List<String>) {
        row.removeAllViews()
        buttons.clear()
        val pillH = BvTheme.dp(32)
        val padH = BvTheme.dp(12)
        val gap = BvTheme.dp(8)
        for ((index, title) in titles.withIndex()) {
            val btn = TextView(context).apply {
                text = title
                gravity = Gravity.CENTER
                maxLines = 1
                setPadding(padH, 0, padH, 0)
                minHeight = pillH
                BvComponents.applyPressFeedback(this)
                setOnClickListener {
                    if (selectedIndex != index) {
                        selectedIndex = index
                        onSelectionChanged?.invoke(index)
                    }
                }
            }
            val lp = LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, pillH).apply {
                if (index < titles.lastIndex) marginEnd = gap
            }
            row.addView(btn, lp)
            buttons.add(btn)
        }
        if (selectedIndex >= buttons.size) selectedIndex = 0
        applyTheme()
    }

    fun setSelectedIndex(index: Int, notify: Boolean = false) {
        if (index < 0 || index >= buttons.size) return
        val changed = selectedIndex != index
        selectedIndex = index
        if (notify && changed) {
            onSelectionChanged?.invoke(index)
        }
    }

    fun applyTheme() {
        val dark = darkGlassOverride
        for ((index, btn) in buttons.withIndex()) {
            val active = index == selectedIndex
            if (active) {
                btn.background = BvComponents.roundedBg(ColorRole.AccentSoft, 16f, darkOverride = dark)
                BvTheme.applyText(btn, TextRole.CommentMeta, ColorRole.AccentText, darkOverride = dark)
            } else {
                btn.setBackgroundColor(Color.TRANSPARENT)
                BvTheme.applyText(btn, TextRole.Meta, ColorRole.TextSecondary, darkOverride = dark)
            }
        }
    }
}

class StateOverlayView(context: Context) : LinearLayout(context) {
    private val progress = BvLoadingSpinnerView(context)
    private val iconView = ImageView(context).apply {
        scaleType = ImageView.ScaleType.FIT_CENTER
        setImageResource(R.drawable.ic_inbox_40)
    }
    private val titleView = TextView(context)
    private val subtitleView = TextView(context)
    private val actionButton = TextView(context)
    private var onRetry: (() -> Unit)? = null
    private var currentIsError = false
    private var darkGlassOverride = false

    fun setDarkGlassOverride(enabled: Boolean) {
        if (darkGlassOverride == enabled) return
        darkGlassOverride = enabled
        applyTheme()
    }

    init {
        orientation = VERTICAL
        gravity = Gravity.CENTER
        setPadding(BvTheme.dp(24), BvTheme.dp(24), BvTheme.dp(24), BvTheme.dp(24))

        val lpProg = LayoutParams(BvTheme.dp(32), BvTheme.dp(32)).apply {
            bottomMargin = BvTheme.dp(12)
        }
        addView(progress, lpProg)

        val lpIcon = LayoutParams(BvTheme.dp(40), BvTheme.dp(40)).apply {
            bottomMargin = BvTheme.dp(16)
        }
        addView(iconView, lpIcon)

        titleView.gravity = Gravity.CENTER
        titleView.maxLines = 2
        addView(titleView, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            bottomMargin = BvTheme.dp(8)
        })

        subtitleView.gravity = Gravity.CENTER
        subtitleView.maxLines = 3
        addView(subtitleView, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            bottomMargin = BvTheme.dp(20)
        })

        actionButton.apply {
            gravity = Gravity.CENTER
            minHeight = BvTheme.dp(BvTheme.Layout.TOUCH_TARGET_MIN)
            minWidth = BvTheme.dp(96)
            setPadding(BvTheme.dp(24), BvTheme.dp(10), BvTheme.dp(24), BvTheme.dp(10))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { onRetry?.invoke() }
        }
        addView(actionButton, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))

        applyTheme()
        visibility = GONE
    }

    fun showLoading(@Suppress("UNUSED_PARAMETER") message: String = "") {
        visibility = GONE
        progress.visibility = GONE
        iconView.visibility = GONE
        titleView.visibility = GONE
        subtitleView.visibility = GONE
        actionButton.visibility = GONE
    }

    fun showState(
        isError: Boolean,
        title: String,
        message: String = "",
        buttonText: String? = null,
        onAction: (() -> Unit)? = null,
    ) {
        currentIsError = isError
        visibility = VISIBLE
        progress.visibility = GONE
        iconView.setImageResource(if (isError) R.drawable.ic_alert_circle_40 else R.drawable.ic_inbox_40)
        BvComponents.tintIcon(iconView, ColorRole.TextTertiary)
        iconView.visibility = VISIBLE

        titleView.text = title
        titleView.visibility = if (title.isBlank()) GONE else VISIBLE
        subtitleView.text = message
        subtitleView.visibility = if (message.isBlank()) GONE else VISIBLE

        onRetry = onAction
        if (!buttonText.isNullOrBlank() && onAction != null) {
            actionButton.text = buttonText
            actionButton.visibility = VISIBLE
        } else {
            actionButton.visibility = GONE
        }
    }

    fun showMessage(message: String, buttonText: String? = "重试", onAction: (() -> Unit)? = null) {
        val isError = onAction != null && (buttonText == "重试" || buttonText == "重新加载")
        showState(
            isError = isError,
            title = message,
            message = "",
            buttonText = buttonText,
            onAction = onAction,
        )
    }

    fun hideAll() {
        visibility = GONE
    }

    fun applyTheme() {
        val dark = darkGlassOverride
        progress.applyTheme()
        BvComponents.tintIcon(iconView, ColorRole.TextTertiary, darkOverride = dark)
        BvTheme.applyText(titleView, TextRole.SectionTitle, ColorRole.TextPrimary, darkOverride = dark)
        BvTheme.applyText(subtitleView, TextRole.Meta, ColorRole.TextSecondary, darkOverride = dark)
        BvTheme.applyText(actionButton, TextRole.Button, ColorRole.TextPrimary, darkOverride = dark)
        actionButton.background = BvComponents.roundedBg(ColorRole.ControlFill, BvTheme.Radius.CONTROL, darkOverride = dark)
    }
}

interface PopInterceptable {
    fun canInteractivePopAt(x: Float, y: Float): Boolean = true
    fun onHostBackPressed(): Boolean = false
    fun onHostThemeChanged() {}
    fun onHostDestroyed() {}
}

/**
 * Lightweight view-based push/pop stack with horizontal parallax slide animation
 * and left-edge / full-width swipe-back gesture.
 */
class NavigationHostView(context: Context) : FrameLayout(context) {
    private val stack = ArrayList<View>()
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
    private var trackingSwipe = false
    private var downX = 0f
    private var downY = 0f
    private var lastX = 0f
    private var velocityTracker: VelocityTracker? = null
    private var animating = false

    var onDepthChanged: ((Int) -> Unit)? = null
    var rootUnderlayView: View? = null
    var onRootPopProgress: ((Float) -> Unit)? = null

    init {
        elevation = BvTheme.dpF(12f)
    }

    val depth: Int get() = stack.size

    fun topView(): View? = stack.lastOrNull()

    private fun resolveUnderlay(alreadyRemovedTop: Boolean): View? {
        val needed = if (alreadyRemovedTop) 1 else 2
        return if (stack.size >= needed) {
            stack[stack.size - needed]
        } else {
            rootUnderlayView
        }
    }

    private fun revealUnderlay(under: View?, isRootUnderlay: Boolean) {
        if (under == null) return
        under.animate().cancel()
        under.visibility = VISIBLE
        if (isRootUnderlay) {
            under.alpha = 1f
        }
    }

    fun push(view: View, animated: Boolean = true) {
        if (animating) return
        val prev = stack.lastOrNull()
        val underlay = prev ?: rootUnderlayView
        val isRootUnderlay = prev == null
        stack.add(view)
        addView(view, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        onDepthChanged?.invoke(stack.size)

        if (!animated || BvTheme.reduceMotion || width <= 0) {
            if (isRootUnderlay) {
                underlay?.visibility = INVISIBLE
                underlay?.alpha = 0f
            } else {
                prev?.visibility = GONE
            }
            underlay?.translationX = 0f
            view.translationX = 0f
            return
        }

        revealUnderlay(underlay, isRootUnderlay)
        animating = true
        val w = width.toFloat()
        view.translationX = w
        view.animate()
            .translationX(0f)
            .setDuration(BvTheme.Motion.PAGE_MS)
            .setInterpolator(DecelerateInterpolator(1.6f))
            .setListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    view.animate().setListener(null)
                    if (isRootUnderlay && stack.isNotEmpty()) {
                        underlay?.visibility = INVISIBLE
                        underlay?.alpha = 0f
                    } else if (!isRootUnderlay) {
                        prev?.visibility = GONE
                    }
                    underlay?.translationX = 0f
                    animating = false
                }

                override fun onAnimationCancel(animation: Animator) {
                    view.animate().setListener(null)
                    underlay?.translationX = 0f
                    animating = false
                }
            })
            .start()
        underlay?.animate()
            ?.translationX(-w * BvTheme.Motion.PARALLAX_RATIO)
            ?.setDuration(BvTheme.Motion.PAGE_MS)
            ?.setInterpolator(DecelerateInterpolator(1.6f))
            ?.start()
    }

    fun pop(animated: Boolean = true): Boolean {
        if (stack.isEmpty() || animating) return false
        val top = stack.removeAt(stack.lastIndex)
        val under = resolveUnderlay(alreadyRemovedTop = true)
        val isRootUnderlay = stack.isEmpty()
        revealUnderlay(under, isRootUnderlay)

        if (!animated || BvTheme.reduceMotion || width <= 0) {
            removeView(top)
            (top as? PopInterceptable)?.onHostDestroyed()
            under?.translationX = 0f
            if (isRootUnderlay) {
                onRootPopProgress?.invoke(1f)
            }
            onDepthChanged?.invoke(stack.size)
            return true
        }

        animating = true
        val w = width.toFloat()
        val startTopX = top.translationX.coerceIn(0f, w)
        val startFrac = (startTopX / w).coerceIn(0f, 1f)
        if (under != null && under.translationX == 0f && startFrac <= 0.01f) {
            under.translationX = -w * BvTheme.Motion.PARALLAX_RATIO
        }
        under?.animate()?.cancel()
        under?.animate()
            ?.translationX(0f)
            ?.setDuration(BvTheme.Motion.PAGE_MS)
            ?.setInterpolator(DecelerateInterpolator(1.5f))
            ?.start()

        top.animate().cancel()
        top.animate()
            .translationX(w)
            .setDuration(BvTheme.Motion.PAGE_MS)
            .setInterpolator(DecelerateInterpolator(1.5f))
            .setUpdateListener {
                if (isRootUnderlay && w > 0f) {
                    val p = (top.translationX / w).coerceIn(startFrac, 1f)
                    onRootPopProgress?.invoke(p)
                }
            }
            .setListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    top.animate().setListener(null).setUpdateListener(null)
                    removeView(top)
                    (top as? PopInterceptable)?.onHostDestroyed()
                    under?.translationX = 0f
                    animating = false
                    if (isRootUnderlay) {
                        onRootPopProgress?.invoke(1f)
                    }
                    onDepthChanged?.invoke(stack.size)
                }

                override fun onAnimationCancel(animation: Animator) {
                    top.animate().setListener(null).setUpdateListener(null)
                    animating = false
                }
            })
            .start()
        return true
    }

    fun popAllImmediate() {
        while (stack.isNotEmpty()) {
            val top = stack.removeAt(stack.lastIndex)
            top.animate().cancel()
            removeView(top)
            (top as? PopInterceptable)?.onHostDestroyed()
        }
        rootUnderlayView?.let {
            it.animate().cancel()
            it.visibility = VISIBLE
            it.alpha = 1f
            it.translationX = 0f
        }
        onRootPopProgress?.invoke(1f)
        onDepthChanged?.invoke(0)
    }

    fun notifyThemeChanged() {
        for (v in stack) {
            (v as? PopInterceptable)?.onHostThemeChanged()
        }
    }

    override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
        if (stack.isEmpty() || animating || BvOverlayBackBridge.dismissHandler != null) return false
        val top = stack.last()
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downX = ev.x
                downY = ev.y
                lastX = ev.x
                trackingSwipe = false
                velocityTracker?.recycle()
                velocityTracker = VelocityTracker.obtain().also { it.addMovement(ev) }
            }
            MotionEvent.ACTION_MOVE -> {
                velocityTracker?.addMovement(ev)
                val dx = ev.x - downX
                val dy = ev.y - downY
                val edgeZone = downX <= BvTheme.dpF(36f)
                val allowed = (top as? PopInterceptable)?.canInteractivePopAt(downX, downY) ?: true
                if (allowed && dx > touchSlop && (edgeZone || dx > abs(dy) * 1.6f)) {
                    trackingSwipe = true
                    val under = resolveUnderlay(alreadyRemovedTop = false)
                    val isRootUnderlay = stack.size == 1
                    revealUnderlay(under, isRootUnderlay)
                    if (under != null && width > 0) {
                        under.translationX = -width * BvTheme.Motion.PARALLAX_RATIO
                    }
                    if (isRootUnderlay) {
                        onRootPopProgress?.invoke(0f)
                    }
                    return true
                }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                velocityTracker?.recycle()
                velocityTracker = null
                trackingSwipe = false
            }
        }
        return false
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (!trackingSwipe || stack.isEmpty()) return super.onTouchEvent(event)
        val top = stack.last()
        val under = resolveUnderlay(alreadyRemovedTop = false)
        val isRootUnderlay = stack.size == 1
        velocityTracker?.addMovement(event)

        when (event.actionMasked) {
            MotionEvent.ACTION_MOVE -> {
                val dx = (event.x - downX).coerceAtLeast(0f)
                top.translationX = dx
                if (width > 0) {
                    val progress = (dx / width.toFloat()).coerceIn(0f, 1f)
                    under?.translationX = -width * BvTheme.Motion.PARALLAX_RATIO * (1f - progress)
                    if (isRootUnderlay) {
                        onRootPopProgress?.invoke(progress)
                    }
                }
                lastX = event.x
                return true
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                val tracker = velocityTracker
                tracker?.computeCurrentVelocity(1000)
                val vx = tracker?.xVelocity ?: 0f
                tracker?.recycle()
                velocityTracker = null
                trackingSwipe = false

                val dx = top.translationX
                val shouldPop = event.actionMasked == MotionEvent.ACTION_UP &&
                    (dx > width * 0.35f || vx > 900f)
                if (shouldPop) {
                    pop(animated = true)
                } else {
                    top.animate().translationX(0f).setDuration(BvTheme.Motion.PANEL_MS).start()
                    if (isRootUnderlay) {
                        onRootPopProgress?.invoke(0f)
                    }
                    under?.animate()?.translationX(-width * BvTheme.Motion.PARALLAX_RATIO)
                        ?.setDuration(BvTheme.Motion.PANEL_MS)
                        ?.withEndAction {
                            if (stack.lastOrNull() === top) {
                                if (isRootUnderlay) {
                                    under.visibility = INVISIBLE
                                    under.alpha = 0f
                                } else {
                                    under.visibility = GONE
                                }
                                under.translationX = 0f
                            }
                        }?.start()
                }
                return true
            }
        }
        return true
    }
}
