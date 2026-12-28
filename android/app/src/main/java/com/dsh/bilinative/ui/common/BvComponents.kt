package com.dsh.bilinative.ui.common

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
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
import android.view.ViewTreeObserver
import android.view.animation.DecelerateInterpolator
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.annotation.DrawableRes
import androidx.core.graphics.ColorUtils
import androidx.recyclerview.widget.RecyclerView
import androidx.swiperefreshlayout.widget.SwipeRefreshLayout
import com.dsh.bilinative.R
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import java.lang.ref.WeakReference
import java.util.Calendar
import java.util.Locale
import java.util.concurrent.CopyOnWriteArraySet
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Decoupled bridge allowing modal overlays (e.g. ImageViewerOverlay) attached above
 * NavigationHostView to intercept system back before underlying pages pop.
 */
object BvOverlayBackBridge {
    var dismissHandler: (() -> Boolean)? = null
}

/**
 * Global IME visibility bridge notified by Activity root inset observer and consumed by
 * Dock/player views without coupling to Activity directly.
 */
object BvImeVisibilityBridge {
    fun interface Listener {
        fun onImeVisibilityChanged(visible: Boolean)
    }

    fun interface HeightListener {
        fun onImeHeightChanged(imeBottomPx: Int)
    }

    private val listeners = CopyOnWriteArraySet<Listener>()
    private val heightListeners = CopyOnWriteArraySet<HeightListener>()
    private val focusedComposers = CopyOnWriteArraySet<Int>()
    private var lastVisible: Boolean? = null

    var currentImeHeightPx: Int = 0
        private set

    var onFocusedComposerChanged: ((Boolean) -> Unit)? = null

    fun addListener(listener: Listener) {
        listeners.add(listener)
    }

    fun removeListener(listener: Listener) {
        listeners.remove(listener)
    }

    fun addHeightListener(listener: HeightListener) {
        heightListeners.add(listener)
    }

    fun removeHeightListener(listener: HeightListener) {
        heightListeners.remove(listener)
    }

    fun setComposerFocused(ownerId: Int, focused: Boolean) {
        val hadFocused = focusedComposers.isNotEmpty()
        val changed = if (focused) focusedComposers.add(ownerId) else focusedComposers.remove(ownerId)
        val hasNow = focusedComposers.isNotEmpty()
        if (changed && hadFocused != hasNow) {
            onFocusedComposerChanged?.invoke(hasNow)
        }
    }

    fun hasFocusedComposer(): Boolean = focusedComposers.isNotEmpty()

    fun notifyChanged(visible: Boolean) {
        if (lastVisible == visible) return
        lastVisible = visible
        for (listener in listeners) {
            listener.onImeVisibilityChanged(visible)
        }
    }

    fun notifyHeightChanged(imeBottomPx: Int) {
        val clamped = imeBottomPx.coerceAtLeast(0)
        if (currentImeHeightPx == clamped) return
        currentImeHeightPx = clamped
        for (listener in heightListeners) {
            listener.onImeHeightChanged(clamped)
        }
    }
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
    fun applyPressFeedback(view: View, subtle: Boolean = false) {
        val targetScale = if (subtle) 0.985f else 0.95f
        val targetAlpha = if (subtle) 0.90f else 0.84f
        view.setOnTouchListener { v, event ->
            if (BvTheme.reduceMotion) return@setOnTouchListener false
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    v.animate().cancel()
                    v.animate()
                        .scaleX(targetScale)
                        .scaleY(targetScale)
                        .alpha(targetAlpha)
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

    fun formatRelativeCommentTime(
        ctimeSec: Long,
        fallbackText: String = "",
        nowSecOverride: Long? = null,
        calNowOverride: Calendar? = null,
    ): String {
        if (ctimeSec <= 0L) return fallbackText
        val nowSec = nowSecOverride ?: (System.currentTimeMillis() / 1000L)
        val diff = (nowSec - ctimeSec).coerceAtLeast(0L)
        if (diff < 60L) return "刚刚"
        if (diff < 3600L) return "${diff / 60L}分钟前"

        val calNow = (calNowOverride?.clone() as? Calendar) ?: Calendar.getInstance()
        val calThen = (calNow.clone() as Calendar).apply { timeInMillis = ctimeSec * 1000L }
        val nowMidnight = (calNow.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        val thenMidnight = (calThen.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        val dayDiff = (nowMidnight - thenMidnight) / 86_400_000L

        if (dayDiff <= 0L) return "${(diff / 3600L).coerceAtLeast(1L)}小时前"
        if (dayDiff == 1L) {
            return String.format(
                Locale.US,
                "昨天 %02d:%02d",
                calThen.get(Calendar.HOUR_OF_DAY),
                calThen.get(Calendar.MINUTE),
            )
        }
        if (dayDiff in 2L..3L) return "${dayDiff}天前"

        val month = calThen.get(Calendar.MONTH) + 1
        val day = calThen.get(Calendar.DAY_OF_MONTH)
        return if (calNow.get(Calendar.YEAR) == calThen.get(Calendar.YEAR)) {
            String.format(Locale.US, "%02d-%02d", month, day)
        } else {
            String.format(Locale.US, "%04d-%02d-%02d", calThen.get(Calendar.YEAR), month, day)
        }
    }

    fun formatPublishTime(
        unixSec: Long,
        fallbackText: String = "",
        nowSecOverride: Long? = null,
        calNowOverride: Calendar? = null,
    ): String {
        if (unixSec <= 0L) return fallbackText
        val nowSec = nowSecOverride ?: (System.currentTimeMillis() / 1000L)
        val diff = (nowSec - unixSec).coerceAtLeast(0L)
        if (diff < 60L) return "刚刚"
        if (diff < 3600L) return "${diff / 60L}分钟前"

        val calNow = (calNowOverride?.clone() as? Calendar) ?: Calendar.getInstance()
        val calThen = (calNow.clone() as Calendar).apply { timeInMillis = unixSec * 1000L }
        val nowMidnight = (calNow.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        val thenMidnight = (calThen.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        val dayDiff = (nowMidnight - thenMidnight) / 86_400_000L

        if (dayDiff <= 0L) return "${(diff / 3600L).coerceAtLeast(1L)}小时前"
        if (dayDiff == 1L) {
            return String.format(
                Locale.US,
                "昨天 %02d:%02d",
                calThen.get(Calendar.HOUR_OF_DAY),
                calThen.get(Calendar.MINUTE),
            )
        }
        if (dayDiff in 2L..3L) return "${dayDiff}天前"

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

    fun showToast(
        host: View,
        message: String,
        isError: Boolean = false,
        centered: Boolean = false,
        showIcon: Boolean = false,
    ) {
        if (message.isBlank()) return
        val targetParent = (host as? ViewGroup)
            ?: (host.rootView as? ViewGroup)
            ?: return
        toastDismissRunnable?.let { mainHandler.removeCallbacks(it) }
        activeToastRef?.get()?.let { old ->
            (old.parent as? ViewGroup)?.removeView(old)
        }

        val ctx = host.context
        val bgRole = if (isError) ColorRole.Danger else ColorRole.BackgroundElevated
        val borderRole = if (isError) null else ColorRole.CardBorder
        val textRole = if (isError) ColorRole.OnAccent else ColorRole.TextPrimary
        val pill = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            background = roundedBg(bgRole, BvTheme.Radius.COVER, borderRole)
            setPadding(BvTheme.dp(16), BvTheme.dp(11), BvTheme.dp(16), BvTheme.dp(11))
            elevation = BvTheme.dpF(8f)
            alpha = 0f
            isClickable = false
            isFocusable = false
        }
        val effectiveIcon = showIcon && isError
        if (effectiveIcon) {
            val icon = createIconView(
                context = ctx,
                resId = R.drawable.ic_alert_circle_16,
                sizeDp = 16,
                tintRole = ColorRole.OnAccent,
            )
            pill.addView(
                icon,
                LinearLayout.LayoutParams(BvTheme.dp(16), BvTheme.dp(16)).apply {
                    marginEnd = BvTheme.dp(8)
                },
            )
        }
        val label = TextView(ctx).apply {
            text = message
            maxLines = 2
            gravity = if (effectiveIcon) Gravity.START else Gravity.CENTER
            BvTheme.applyText(this, if (centered) TextRole.Button else TextRole.Meta, textRole)
        }
        pill.addView(label, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        val lp = FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
            if (centered) Gravity.CENTER else (Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL),
        ).apply {
            if (!centered) {
                bottomMargin = BvTheme.dp(24)
            }
            marginStart = BvTheme.dp(16)
            marginEnd = BvTheme.dp(16)
        }
        targetParent.addView(pill, lp)
        activeToastRef = WeakReference(pill)

        if (BvTheme.reduceMotion) {
            pill.alpha = 1f
        } else if (centered) {
            pill.scaleX = 0.92f
            pill.scaleY = 0.92f
            pill.animate()
                .alpha(1f)
                .scaleX(1f)
                .scaleY(1f)
                .setDuration(BvTheme.Motion.RELEASE_MS)
                .setInterpolator(PathInterpolator(0.22f, 1f, 0.36f, 1f))
                .start()
        } else {
            pill.translationY = BvTheme.dpF(6f)
            pill.animate().alpha(1f).translationY(0f).setDuration(BvTheme.Motion.FADE_MS).start()
        }

        val hideTask = Runnable {
            if (BvTheme.reduceMotion) {
                (pill.parent as? ViewGroup)?.removeView(pill)
            } else {
                val exitAnim = pill.animate().alpha(0f).setDuration(160L)
                if (centered) {
                    exitAnim.scaleX(0.95f).scaleY(0.95f)
                }
                exitAnim.setListener(object : AnimatorListenerAdapter() {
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
 * Anti-accidental SwipeRefreshLayout requiring deliberate vertical pull (>26dp and >1.6x horizontal)
 * plus longer trigger distance (`116dp`) so minor thumb wobble on taps never triggers refresh.
 */
class BvSwipeRefreshLayout(context: Context) : SwipeRefreshLayout(context) {
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
    private val pullStartSlopPx = BvTheme.dpF(26f)
    private var downX = 0f
    private var downY = 0f
    private var declinedForGesture = false

    init {
        setDistanceToTriggerSync(BvTheme.dp(116))
        setSlingshotDistance(BvTheme.dp(140))
    }

    override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downX = ev.x
                downY = ev.y
                declinedForGesture = false
            }
            MotionEvent.ACTION_MOVE -> {
                if (declinedForGesture) return false
                val dx = ev.x - downX
                val dy = ev.y - downY
                if (abs(dx) > touchSlop && abs(dx) >= abs(dy) * 0.85f) {
                    declinedForGesture = true
                    return false
                }
                if (dy < -touchSlop) {
                    declinedForGesture = true
                    return false
                }
                if (dy < pullStartSlopPx || dy <= abs(dx) * 1.6f) {
                    return false
                }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                declinedForGesture = false
            }
        }
        return super.onInterceptTouchEvent(ev)
    }
}

/**
 * 1:1 port of iOS `BNFilterPillBar`: 32dp height horizontal scrollable capsule pills (r=16dp).
 */
class BvFilterPillBar(context: Context) : HorizontalScrollView(context) {
    private val trackHost = FrameLayout(context)
    private val selectionPill = View(context).apply {
        isClickable = false
        isFocusable = false
        visibility = GONE
    }
    private val row = LinearLayout(context).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
    }
    private val buttons = ArrayList<TextView>()
    private var darkGlassOverride = false
    private var pillAnimator: ValueAnimator? = null
    private var pillHasPlaced = false
    private var curPillLeft = 0f
    private var curPillWidth = 0f

    var selectedIndex: Int = 0
        set(value) {
            if (value < 0 || value >= buttons.size) return
            val changed = field != value
            field = value
            applyTheme()
            placeSelectionPill(animated = changed && pillHasPlaced)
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
        trackHost.addView(selectionPill, FrameLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, Gravity.TOP or Gravity.START))
        trackHost.addView(row, FrameLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        addView(trackHost, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        row.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
            if (pillAnimator == null) {
                placeSelectionPill(animated = false)
            }
        }
    }

    fun setTitles(titles: List<String>) {
        pillAnimator?.cancel()
        pillAnimator = null
        pillHasPlaced = false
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
                setBackgroundColor(Color.TRANSPARENT)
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
        post { placeSelectionPill(animated = false) }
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
        selectionPill.background = BvComponents.roundedBg(ColorRole.AccentSoft, 16f, darkOverride = dark)
        for ((index, btn) in buttons.withIndex()) {
            val active = index == selectedIndex
            btn.setBackgroundColor(Color.TRANSPARENT)
            if (active) {
                BvTheme.applyText(btn, TextRole.CommentMeta, ColorRole.AccentText, darkOverride = dark)
            } else {
                BvTheme.applyText(btn, TextRole.Meta, ColorRole.TextSecondary, darkOverride = dark)
            }
        }
    }

    private fun placeSelectionPill(animated: Boolean) {
        val target = buttons.getOrNull(selectedIndex)
        if (target == null || target.width <= 0 || target.height <= 0) {
            selectionPill.visibility = GONE
            return
        }
        val tLeft = target.left.toFloat()
        val tWidth = target.width.toFloat().coerceAtLeast(1f)
        val tTop = target.top
        val tHeight = target.height.coerceAtLeast(1)
        selectionPill.visibility = VISIBLE

        if (width > 0 && row.width > width) {
            val scrollXTarget = (target.left + target.width / 2 - width / 2).coerceIn(0, (row.width - width).coerceAtLeast(0))
            if (animated && !BvTheme.reduceMotion) smoothScrollTo(scrollXTarget, 0) else scrollTo(scrollXTarget, 0)
        }

        if (!animated || !pillHasPlaced || BvTheme.reduceMotion || !isAttachedToWindow) {
            pillAnimator?.cancel()
            applyPillRect(tLeft, tTop, tWidth, tHeight)
            pillHasPlaced = true
            return
        }

        val sLeft = curPillLeft
        val sWidth = curPillWidth
        pillAnimator?.cancel()
        pillAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 260L
            interpolator = PathInterpolator(0.22f, 1f, 0.36f, 1f)
            addUpdateListener { a ->
                val f = a.animatedFraction
                applyPillRect(sLeft + (tLeft - sLeft) * f, tTop, sWidth + (tWidth - sWidth) * f, tHeight)
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    if (pillAnimator === animation) pillAnimator = null
                }
            })
            start()
        }
    }

    private fun applyPillRect(left: Float, top: Int, widthPx: Float, heightPx: Int) {
        curPillLeft = left
        curPillWidth = widthPx
        val wInt = widthPx.toInt().coerceAtLeast(1)
        val lp = selectionPill.layoutParams as? FrameLayout.LayoutParams
            ?: FrameLayout.LayoutParams(wInt, heightPx, Gravity.TOP or Gravity.START)
        if (lp.width != wInt || lp.height != heightPx || lp.topMargin != top) {
            lp.width = wInt
            lp.height = heightPx
            lp.topMargin = top
            lp.leftMargin = 0
            selectionPill.layoutParams = lp
        }
        selectionPill.translationX = left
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
    fun onHostEnterTransitionFinished() {}
    fun onHostWillPop() {}
}

/**
 * Lightweight view-based push/pop stack with horizontal parallax slide animation
 * and left-edge / full-width swipe-back gesture.
 */
class NavigationHostView(context: Context) : FrameLayout(context) {
    private val stack = ArrayList<View>()
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
    private var trackingSwipe = false
    private var lockedOutVertical = false
    private var lockedOutMultiTouch = false
    private var downX = 0f
    private var downY = 0f
    private var lastX = 0f
    private var velocityTracker: VelocityTracker? = null
    private var animating = false
    private val edgeShadowWidthPx = BvTheme.dpF(10f)
    private val edgeShadowView = View(context).apply {
        background = GradientDrawable(
            GradientDrawable.Orientation.LEFT_RIGHT,
            intArrayOf(
                ColorUtils.setAlphaComponent(BvTheme.PURE_BLACK, 0),
                ColorUtils.setAlphaComponent(BvTheme.PURE_BLACK, 0x28),
            ),
        )
        isClickable = false
        isFocusable = false
        visibility = GONE
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    var onDepthChanged: ((Int) -> Unit)? = null
    var rootUnderlayView: View? = null
    var onRootPopProgress: ((Float) -> Unit)? = null
    var onRootTransition: ((visibleFraction: Float, underlayTx: Float) -> Unit)? = null
    var onWillRevealRootUnderlay: (() -> Unit)? = null
    val isTransitioning: Boolean get() = animating

    init {
        elevation = BvTheme.dpF(12f)
        addView(
            edgeShadowView,
            LayoutParams(edgeShadowWidthPx.roundToInt().coerceAtLeast(1), LayoutParams.MATCH_PARENT, Gravity.START),
        )
    }

    private fun hideEdgeShadow() {
        edgeShadowView.animate().cancel()
        if (edgeShadowView.visibility != GONE) {
            edgeShadowView.visibility = GONE
        }
        edgeShadowView.translationX = -edgeShadowWidthPx
    }

    private fun syncEdgeShadowFor(activeTop: View?) {
        if (activeTop == null || activeTop.visibility != VISIBLE || activeTop.translationX <= 1f) {
            hideEdgeShadow()
            return
        }
        val topIdx = indexOfChild(activeTop)
        val shadowIdx = indexOfChild(edgeShadowView)
        if (topIdx >= 0 && shadowIdx != topIdx - 1) {
            if (shadowIdx >= 0) removeViewAt(shadowIdx)
            val targetIdx = indexOfChild(activeTop).coerceAtLeast(0)
            val lp = edgeShadowView.layoutParams
                ?: LayoutParams(edgeShadowWidthPx.roundToInt().coerceAtLeast(1), LayoutParams.MATCH_PARENT, Gravity.START)
            addView(edgeShadowView, targetIdx, lp)
        }
        if (edgeShadowView.visibility != VISIBLE) {
            edgeShadowView.visibility = VISIBLE
        }
        edgeShadowView.translationX = activeTop.left + activeTop.translationX - edgeShadowWidthPx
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
        val willAnimate = animated && !BvTheme.reduceMotion && width > 0
        if (willAnimate) {
            animating = true
        }
        stack.add(view)
        addView(view, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        onDepthChanged?.invoke(stack.size)

        if (!willAnimate) {
            if (isRootUnderlay) {
                underlay?.visibility = INVISIBLE
                underlay?.alpha = 0f
                onRootTransition?.invoke(0f, 0f)
            } else {
                prev?.visibility = GONE
            }
            underlay?.translationX = 0f
            view.translationX = 0f
            hideEdgeShadow()
            if (stack.contains(view)) {
                (view as? PopInterceptable)?.onHostEnterTransitionFinished()
            }
            return
        }

        revealUnderlay(underlay, isRootUnderlay)
        if (isRootUnderlay) {
            onRootTransition?.invoke(1f, 0f)
        }
        val w = width.toFloat()
        view.translationX = w
        syncEdgeShadowFor(view)
        val startSlide = {
            if (!view.isAttachedToWindow || stack.lastOrNull() !== view) {
                if (isRootUnderlay && stack.isNotEmpty()) {
                    underlay?.visibility = INVISIBLE
                    underlay?.alpha = 0f
                    onRootTransition?.invoke(0f, 0f)
                } else if (!isRootUnderlay) {
                    prev?.visibility = GONE
                }
                underlay?.animate()?.setListener(null)?.cancel()
                underlay?.translationX = 0f
                view.translationX = 0f
                animating = false
                hideEdgeShadow()
                if (stack.contains(view) && view.isAttachedToWindow) {
                    (view as? PopInterceptable)?.onHostEnterTransitionFinished()
                }
            } else {
                var enterFinished = false
                fun finishEnter() {
                    if (enterFinished) return
                    enterFinished = true
                    view.animate().setListener(null).setUpdateListener(null)
                    underlay?.animate()?.setListener(null)?.cancel()
                    if (stack.contains(view)) {
                        if (isRootUnderlay && stack.isNotEmpty()) {
                            underlay?.visibility = INVISIBLE
                            underlay?.alpha = 0f
                            onRootTransition?.invoke(0f, 0f)
                        } else if (!isRootUnderlay) {
                            prev?.visibility = GONE
                        }
                    }
                    underlay?.translationX = 0f
                    view.translationX = 0f
                    animating = false
                    hideEdgeShadow()
                    if (stack.contains(view) && view.isAttachedToWindow) {
                        (view as? PopInterceptable)?.onHostEnterTransitionFinished()
                    }
                }
                view.animate()
                    .translationX(0f)
                    .setDuration(BvTheme.Motion.PAGE_MS)
                    .setInterpolator(DecelerateInterpolator(1.6f))
                    .setUpdateListener {
                        syncEdgeShadowFor(view)
                        if (isRootUnderlay && w > 0f) {
                            val visFrac = (view.translationX / w).coerceIn(0f, 1f)
                            val underTx = -w * BvTheme.Motion.PARALLAX_RATIO * (1f - visFrac)
                            onRootTransition?.invoke(visFrac, underTx)
                        }
                    }
                    .setListener(object : AnimatorListenerAdapter() {
                        override fun onAnimationEnd(animation: Animator) {
                            finishEnter()
                        }

                        override fun onAnimationCancel(animation: Animator) {
                            finishEnter()
                        }
                    })
                    .start()
                underlay?.animate()
                    ?.translationX(-w * BvTheme.Motion.PARALLAX_RATIO)
                    ?.setDuration(BvTheme.Motion.PAGE_MS)
                    ?.setInterpolator(DecelerateInterpolator(1.6f))
                    ?.start()
            }
        }
        val vto = view.viewTreeObserver
        vto.addOnPreDrawListener(object : ViewTreeObserver.OnPreDrawListener {
            override fun onPreDraw(): Boolean {
                val observer = if (view.viewTreeObserver.isAlive) view.viewTreeObserver else vto
                if (observer.isAlive) observer.removeOnPreDrawListener(this)
                startSlide()
                return true
            }
        })
    }

    fun pop(animated: Boolean = true): Boolean {
        if (stack.isEmpty() || animating) return false
        val top = stack.removeAt(stack.lastIndex)
        (top as? PopInterceptable)?.onHostWillPop()
        val under = resolveUnderlay(alreadyRemovedTop = true)
        val isRootUnderlay = stack.isEmpty()
        revealUnderlay(under, isRootUnderlay)
        if (isRootUnderlay) {
            onWillRevealRootUnderlay?.invoke()
        }

        if (!animated || BvTheme.reduceMotion || width <= 0) {
            removeView(top)
            (top as? PopInterceptable)?.onHostDestroyed()
            under?.translationX = 0f
            hideEdgeShadow()
            if (isRootUnderlay) {
                onRootTransition?.invoke(1f, 0f)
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

        var popFinished = false
        fun finishPop() {
            if (popFinished) return
            popFinished = true
            top.animate().setListener(null).setUpdateListener(null)
            under?.animate()?.setListener(null)?.cancel()
            removeView(top)
            (top as? PopInterceptable)?.onHostDestroyed()
            under?.translationX = 0f
            animating = false
            hideEdgeShadow()
            if (isRootUnderlay) {
                onRootTransition?.invoke(1f, 0f)
                onRootPopProgress?.invoke(1f)
            }
            onDepthChanged?.invoke(stack.size)
        }

        syncEdgeShadowFor(top)
        top.animate().cancel()
        top.animate()
            .translationX(w)
            .setDuration(BvTheme.Motion.PAGE_MS)
            .setInterpolator(DecelerateInterpolator(1.5f))
            .setUpdateListener {
                syncEdgeShadowFor(top)
                if (isRootUnderlay && w > 0f) {
                    val p = (top.translationX / w).coerceIn(startFrac, 1f)
                    val underTx = -w * BvTheme.Motion.PARALLAX_RATIO * (1f - p)
                    onRootTransition?.invoke(p, underTx)
                    onRootPopProgress?.invoke(p)
                }
            }
            .setListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    finishPop()
                }

                override fun onAnimationCancel(animation: Animator) {
                    finishPop()
                }
            })
            .start()
        return true
    }

    fun removeAllMatching(predicate: (View) -> Boolean) {
        var removed = false
        for (i in stack.indices.reversed()) {
            val v = stack[i]
            if (predicate(v)) {
                stack.removeAt(i)
                v.animate().cancel()
                removeView(v)
                (v as? PopInterceptable)?.onHostDestroyed()
                removed = true
            }
        }
        if (!removed) return
        if (stack.isEmpty()) {
            rootUnderlayView?.let {
                it.animate().cancel()
                it.visibility = VISIBLE
                it.alpha = 1f
                it.translationX = 0f
            }
            onRootTransition?.invoke(1f, 0f)
            onRootPopProgress?.invoke(1f)
        } else {
            val top = stack.last()
            top.animate().cancel()
            top.visibility = VISIBLE
            top.alpha = 1f
            top.translationX = 0f
        }
        hideEdgeShadow()
        onDepthChanged?.invoke(stack.size)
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
        hideEdgeShadow()
        onRootTransition?.invoke(1f, 0f)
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
                lockedOutVertical = false
                lockedOutMultiTouch = false
                velocityTracker?.recycle()
                velocityTracker = VelocityTracker.obtain().also { it.addMovement(ev) }
            }
            MotionEvent.ACTION_POINTER_DOWN -> {
                if (!lockedOutMultiTouch) {
                    lockedOutMultiTouch = true
                    com.dsh.bilinative.core.BvLogManager.i(
                        "[Interaction] NavHost multi-touch lock ptr=${ev.pointerCount} top=${top.javaClass.simpleName}",
                    )
                }
                trackingSwipe = false
                velocityTracker?.recycle()
                velocityTracker = null
                return false
            }
            MotionEvent.ACTION_MOVE -> {
                if (ev.pointerCount > 1) {
                    lockedOutMultiTouch = true
                    return false
                }
                if (lockedOutVertical || lockedOutMultiTouch) return false
                velocityTracker?.addMovement(ev)
                val dx = ev.x - downX
                val dy = ev.y - downY
                val edgeZone = downX <= BvTheme.dpF(36f)
                if (!edgeZone && abs(dy) > touchSlop && abs(dy) > abs(dx) * 1.15f) {
                    lockedOutVertical = true
                    return false
                }
                val minDx = if (edgeZone) touchSlop else maxOf(touchSlop * 2, BvTheme.dp(20))
                val allowed = (top as? PopInterceptable)?.canInteractivePopAt(downX, downY) ?: true
                if (allowed && dx > minDx && (edgeZone || dx > abs(dy) * 1.6f)) {
                    trackingSwipe = true
                    com.dsh.bilinative.core.BvLogManager.i(
                        "[Interaction] NavHost swipe-back start edge=$edgeZone dx=${dx.roundToInt()} downX=${downX.roundToInt()} top=${top.javaClass.simpleName}",
                    )
                    (top as? PopInterceptable)?.onHostWillPop()
                    val under = resolveUnderlay(alreadyRemovedTop = false)
                    val isRootUnderlay = stack.size == 1
                    revealUnderlay(under, isRootUnderlay)
                    if (isRootUnderlay) {
                        onWillRevealRootUnderlay?.invoke()
                    }
                    if (under != null && width > 0) {
                        under.translationX = -width * BvTheme.Motion.PARALLAX_RATIO
                    }
                    if (isRootUnderlay) {
                        val underTx = if (width > 0) -width * BvTheme.Motion.PARALLAX_RATIO else 0f
                        onRootTransition?.invoke(0f, underTx)
                        onRootPopProgress?.invoke(0f)
                    }
                    syncEdgeShadowFor(top)
                    return true
                }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                velocityTracker?.recycle()
                velocityTracker = null
                trackingSwipe = false
                lockedOutVertical = false
                lockedOutMultiTouch = false
            }
        }
        return false
    }

    private fun cancelActiveSwipeBack(top: View, under: View?, isRootUnderlay: Boolean) {
        velocityTracker?.recycle()
        velocityTracker = null
        trackingSwipe = false
        lockedOutMultiTouch = true
        val w = width.toFloat()
        top.animate().translationX(0f).setDuration(BvTheme.Motion.PANEL_MS)
            .setUpdateListener {
                syncEdgeShadowFor(top)
                if (isRootUnderlay && w > 0f) {
                    val p = (top.translationX / w).coerceIn(0f, 1f)
                    val underTx = -w * BvTheme.Motion.PARALLAX_RATIO * (1f - p)
                    onRootTransition?.invoke(p, underTx)
                    onRootPopProgress?.invoke(p)
                }
            }
            .withEndAction {
                top.animate().setUpdateListener(null)
                hideEdgeShadow()
                if (isRootUnderlay && stack.lastOrNull() === top) {
                    onRootTransition?.invoke(0f, 0f)
                }
            }
            .start()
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
                        onRootTransition?.invoke(0f, 0f)
                    } else {
                        under.visibility = GONE
                    }
                    under.translationX = 0f
                }
            }?.start()
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (!trackingSwipe || stack.isEmpty()) return super.onTouchEvent(event)
        val top = stack.last()
        val under = resolveUnderlay(alreadyRemovedTop = false)
        val isRootUnderlay = stack.size == 1
        velocityTracker?.addMovement(event)

        when (event.actionMasked) {
            MotionEvent.ACTION_POINTER_DOWN -> {
                com.dsh.bilinative.core.BvLogManager.i(
                    "[Interaction] NavHost swipe-back aborted by multi-touch ptr=${event.pointerCount} tx=${top.translationX.roundToInt()} top=${top.javaClass.simpleName}",
                )
                cancelActiveSwipeBack(top, under, isRootUnderlay)
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                if (event.pointerCount > 1) {
                    com.dsh.bilinative.core.BvLogManager.i(
                        "[Interaction] NavHost swipe-back aborted during move ptr=${event.pointerCount} tx=${top.translationX.roundToInt()}",
                    )
                    cancelActiveSwipeBack(top, under, isRootUnderlay)
                    return true
                }
                val dx = (event.x - downX).coerceAtLeast(0f)
                top.translationX = dx
                syncEdgeShadowFor(top)
                if (width > 0) {
                    val progress = (dx / width.toFloat()).coerceIn(0f, 1f)
                    val underTx = -width * BvTheme.Motion.PARALLAX_RATIO * (1f - progress)
                    under?.translationX = underTx
                    if (isRootUnderlay) {
                        onRootTransition?.invoke(progress, underTx)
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
                lockedOutMultiTouch = false

                val dx = top.translationX
                val shouldPop = event.actionMasked == MotionEvent.ACTION_UP &&
                    (dx > width * 0.35f || vx > 900f)
                com.dsh.bilinative.core.BvLogManager.i(
                    "[Interaction] NavHost swipe-back end action=${event.actionMasked} dx=${dx.roundToInt()} vx=${vx.roundToInt()} pop=$shouldPop top=${top.javaClass.simpleName}",
                )
                if (shouldPop) {
                    pop(animated = true)
                } else {
                    cancelActiveSwipeBack(top, under, isRootUnderlay)
                    lockedOutMultiTouch = false
                }
                return true
            }
        }
        return true
    }
}

/**
 * Centers a single child horizontally and caps its measured width to `maxWidthDp` inside [onMeasure]
 * so orientation/configuration changes never get stuck at stale `onSizeChanged` widths.
 */
class MaxWidthFrameLayout(
    context: Context,
    private var maxWidthDp: Int = 820,
) : FrameLayout(context) {
    fun setMaxWidthDp(dpValue: Int) {
        if (maxWidthDp != dpValue) {
            maxWidthDp = dpValue
            requestLayout()
        }
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val availW = MeasureSpec.getSize(widthMeasureSpec)
        val mode = MeasureSpec.getMode(widthMeasureSpec)
        val maxPx = BvTheme.dp(maxWidthDp)
        val cappedSpec = if (mode != MeasureSpec.UNSPECIFIED && maxPx > 0 && availW > maxPx) {
            MeasureSpec.makeMeasureSpec(maxPx, MeasureSpec.EXACTLY)
        } else {
            widthMeasureSpec
        }
        super.onMeasure(cappedSpec, heightMeasureSpec)
        if (mode != MeasureSpec.UNSPECIFIED) {
            setMeasuredDimension(resolveSize(availW, widthMeasureSpec), measuredHeight)
        }
    }
}

/**
 * Pure GPU collapsible subpage header controller:
 * Overlays `headerView` above the scrolling container and translates/fades it smoothly 1:1 with scroll.
 */
class CollapsibleHeaderHelper(
    private val headerView: View,
    private val extraGapDp: Int = 4,
) {
    private var collapseOffset = 0f
    private var snapAnimator: ValueAnimator? = null
    private var attachedScroll: View? = null
    private var lastAppliedTopPad = -1
    private var extraGapPx = BvTheme.dp(extraGapDp)
    private var autoApplyTopPadding = true
    private var onTopPaddingChanged: ((Int) -> Unit)? = null
    private var onCollapseOffsetChanged: ((Float) -> Unit)? = null

    fun desiredTopPaddingPx(): Int = headerView.height.coerceAtLeast(0) + extraGapPx

    fun currentCollapseOffset(): Float = collapseOffset

    private fun applyProgress() {
        val maxCollapse = headerView.height.toFloat().coerceAtLeast(1f)
        collapseOffset = collapseOffset.coerceIn(0f, maxCollapse)
        headerView.translationY = -collapseOffset
        val fadeDist = (maxCollapse * 0.78f).coerceAtLeast(1f)
        val a = (1f - collapseOffset / fadeDist).coerceIn(0f, 1f)
        headerView.alpha = a
        headerView.isEnabled = collapseOffset < maxCollapse * 0.55f
        onCollapseOffsetChanged?.invoke(collapseOffset)
    }

    private fun snapToNearestEdge(nearTop: Boolean) {
        val maxCollapse = headerView.height.toFloat().coerceAtLeast(1f)
        if (collapseOffset <= 0.5f || collapseOffset >= maxCollapse - 0.5f) return
        val target = if (nearTop || collapseOffset < maxCollapse * 0.45f) 0f else maxCollapse
        snapAnimator?.cancel()
        if (BvTheme.reduceMotion || !headerView.isAttachedToWindow) {
            collapseOffset = target
            applyProgress()
            return
        }
        val start = collapseOffset
        snapAnimator = ValueAnimator.ofFloat(start, target).apply {
            duration = 180L
            interpolator = DecelerateInterpolator()
            addUpdateListener { anim ->
                collapseOffset = anim.animatedValue as Float
                applyProgress()
            }
            start()
        }
    }

    fun reset() {
        snapAnimator?.cancel()
        collapseOffset = 0f
        headerView.translationY = 0f
        headerView.alpha = 1f
        headerView.isEnabled = true
        onCollapseOffsetChanged?.invoke(0f)
    }

    fun syncTopPadding() {
        val v = attachedScroll ?: return
        val wantTop = desiredTopPaddingPx()
        if (wantTop > extraGapPx && wantTop != lastAppliedTopPad) {
            lastAppliedTopPad = wantTop
            if (autoApplyTopPadding && v.paddingTop != wantTop) {
                v.setPadding(v.paddingLeft, wantTop, v.paddingRight, v.paddingBottom)
            }
            onTopPaddingChanged?.invoke(wantTop)
        }
    }

    fun attachScrollView(
        scrollView: ScrollView,
        applyAutoTopPadding: Boolean = true,
        onCollapseChanged: ((Float) -> Unit)? = null,
        onTopChanged: ((Int) -> Unit)? = null,
    ) {
        attachedScroll = scrollView
        autoApplyTopPadding = applyAutoTopPadding
        onCollapseOffsetChanged = onCollapseChanged
        onTopPaddingChanged = onTopChanged
        scrollView.clipToPadding = false
        val settleRunnable = Runnable {
            val topThreshold = (headerView.height * 0.6f).toInt()
            snapToNearestEdge(nearTop = scrollView.scrollY <= topThreshold)
        }
        headerView.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
            syncTopPadding()
        }
        scrollView.setOnScrollChangeListener { _, _, scrollY, _, _ ->
            val maxCollapse = headerView.height.toFloat().coerceAtLeast(1f)
            snapAnimator?.cancel()
            collapseOffset = scrollY.toFloat().coerceIn(0f, maxCollapse)
            applyProgress()
            scrollView.removeCallbacks(settleRunnable)
            scrollView.postDelayed(settleRunnable, 130L)
        }
    }

    fun attachRecyclerView(
        recyclerView: RecyclerView,
        applyAutoTopPadding: Boolean = true,
        onCollapseChanged: ((Float) -> Unit)? = null,
        onTopChanged: ((Int) -> Unit)? = null,
    ) {
        attachedScroll = recyclerView
        autoApplyTopPadding = applyAutoTopPadding
        onCollapseOffsetChanged = onCollapseChanged
        onTopPaddingChanged = onTopChanged
        recyclerView.clipToPadding = false
        headerView.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
            syncTopPadding()
        }
        recyclerView.addOnScrollListener(object : RecyclerView.OnScrollListener() {
            override fun onScrolled(rv: RecyclerView, dx: Int, dy: Int) {
                val maxCollapse = headerView.height.toFloat().coerceAtLeast(1f)
                snapAnimator?.cancel()
                collapseOffset = if (!rv.canScrollVertically(-1)) {
                    0f
                } else {
                    rv.computeVerticalScrollOffset().toFloat().coerceIn(0f, maxCollapse)
                }
                applyProgress()
            }

            override fun onScrollStateChanged(rv: RecyclerView, newState: Int) {
                if (newState == RecyclerView.SCROLL_STATE_IDLE) {
                    snapToNearestEdge(nearTop = !rv.canScrollVertically(-1))
                }
            }
        })
    }
}
