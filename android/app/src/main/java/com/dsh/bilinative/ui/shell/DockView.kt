package com.dsh.bilinative.ui.shell

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ArgbEvaluator
import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.text.TextUtils
import android.view.Choreographer
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.animation.DecelerateInterpolator
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.annotation.DrawableRes
import androidx.core.graphics.ColorUtils
import com.dsh.bilinative.R
import com.dsh.bilinative.theme.BvGlassView
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvBatteryView
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.player.BvPlaybackSettings
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * 1:1 iPad BNDockView implementation:
 * - Real frosted glass via BvGlassView (1/8-scale Rust 3-pass blur + 1px hairline border)
 * - 4 edges (Left/Right/Top/Bottom) × 3 alignments (Start/Center/End) = 12 slots
 * - 4 vertical states:
 *   1. Expanded (`88dp`): Clock + Battery + dividers + 5 labeled nav items + bare Theme toggle
 *   2. Collapsed (`60dp`, default): Clock + Battery + dividers + 5 icon-only items + bare Theme toggle
 *   3. Compact Capsule (`52×216dp`): top 20×3dp grip + 4 core icon-only items (r=22dp indicator)
 *   4. Edge Semi-Hidden: full Dock width/height tucked off-screen leaving 16dp peek + 4×36dp handle
 * - 3 horizontal states: Wide (`>=500dp`), Narrow (`<500dp`, no status/dividers), Capsule (`224×52dp`)
 * - Long-press (0.28s) blank area / capsule -> 4-edge 12-slot GPU drag
 * - Long-press (0.22s) edge-hidden handle -> vertical 60dp slide-out + Liquid Glass Floating Lens scrubber
 */
class DockView(
    context: Context,
    private val onSelectSection: (String) -> Unit,
    private val onReselectSection: (String) -> Unit,
    private val onToggleTheme: () -> Unit,
    private val onDockGeometryChanged: () -> Unit,
) : BvGlassView(context, radiusDp = BvTheme.Radius.DOCK) {

    enum class DockEdge(val code: Int) {
        LEFT(0), RIGHT(1), TOP(2), BOTTOM(3);
        val isHorizontal: Boolean get() = this == TOP || this == BOTTOM
        companion object {
            fun fromCode(c: Int) = entries.firstOrNull { it.code == c } ?: LEFT
        }
    }

    enum class DockAlign(val code: Int) {
        START(0), CENTER(1), END(2);
        companion object {
            fun fromCode(c: Int) = entries.firstOrNull { it.code == c } ?: CENTER
        }
    }

    data class NavItem(
        val id: String,
        val title: String,
        @DrawableRes val iconNormal: Int,
        @DrawableRes val iconSelected: Int,
    )

    interface DragHostDelegate {
        fun onDockDragStarted(edge: DockEdge, align: DockAlign, rawX: Float, rawY: Float)
        fun onDockDragMoved(rawX: Float, rawY: Float)
        fun onDockDragEnded(cancelled: Boolean)
        fun onDockQuickScrubStarted(dock: DockView)
        fun onDockQuickScrubEnded(dock: DockView)
    }

    companion object {
        private const val PREF_NAME = "biliview_prefs"
        private const val KEY_EDGE = "BNDockPositionCode"
        private const val KEY_ALIGN = "BNDockAlignmentCode"
        private const val KEY_CAPSULE = "BNDockCapsuleMode"
        private const val KEY_EDGE_HIDDEN = "BNDockEdgeHidden"

        private val INDICATOR_EASE = PathInterpolator(0.25f, 0.1f, 0.25f, 1.0f)
    }

    private val items = listOf(
        NavItem("home", "首页", R.drawable.ic_home_22, R.drawable.ic_home_filled_22),
        NavItem("popular", "热门", R.drawable.ic_flame_22, R.drawable.ic_flame_filled_22),
        NavItem("dynamic", "动态", R.drawable.ic_layout_grid_22, R.drawable.ic_layout_grid_22),
        NavItem("search", "搜索", R.drawable.ic_search_22, R.drawable.ic_search_22),
        NavItem("me", "我的", R.drawable.ic_user_22, R.drawable.ic_user_filled_22),
    )

    private val mainHandler = Handler(Looper.getMainLooper())
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
    private val timeFormat = SimpleDateFormat("HH:mm", Locale.getDefault())

    private val liquidLensView = FrameLayout(context)
    private val liquidLensSheen = View(context)
    private val liquidLensBg = GradientDrawable()
    private val liquidLensSheenBg = GradientDrawable()

    private val selectionIndicator = View(context)
    private val selectionIndicatorBg = GradientDrawable()
    private var indicatorAnimator: ValueAnimator? = null
    private var indicatorThemeAnimator: ValueAnimator? = null
    private var indicatorHasPlaced = false
    private var indicatorCurLeft = 0f
    private var indicatorCurTop = 0f
    private var indicatorCurRight = 0f
    private var indicatorCurBottom = 0f
    private var indicatorCurRadius = 0f
    private var indicatorAppliedRadius = -1f
    private var indicatorColorValue = 0

    private val container = LinearLayout(context)
    private val capsuleGripSlot = FrameLayout(context)
    private val capsuleGripBar = View(context)
    private val statusSlot = FrameLayout(context)
    private val statusContent = LinearLayout(context)
    private val clockLabel = TextView(context)
    private val batteryView = BvBatteryView(context, onMedia = false)
    private val topDividerSlot = FrameLayout(context)
    private val topDivider = View(context)
    private val itemHolders = ArrayList<ItemHolder>(items.size)
    private val dividerSlot = FrameLayout(context)
    private val divider = View(context)
    private val themeWrapper = FrameLayout(context)
    private val themeBtn = FrameLayout(context)
    private val themeIcon = BvComponents.createIconView(context, R.drawable.ic_sun_20, 20, ColorRole.TextSecondary)
    private val edgePeekBar = View(context)

    private var receiverRegistered = false
    private val statusReceiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context?, intent: Intent?) {
            when (intent?.action) {
                Intent.ACTION_TIME_TICK,
                Intent.ACTION_TIME_CHANGED,
                Intent.ACTION_TIMEZONE_CHANGED -> updateClockText()
                Intent.ACTION_BATTERY_CHANGED -> batteryView.updateFromIntent(intent)
            }
        }
    }

    private val expandedListener = BvPlaybackSettings.DockExpandedListener { expanded ->
        if (isExpanded != expanded) {
            isExpanded = expanded
            if (!isCapsuleMode && !isEdgeHidden && !appliedHorizontal && !isScrubbing) {
                rebuildDockContentLayout(horizontal = appliedHorizontal, wideHorizontal = appliedWideHorizontal, animatedFastFade = true)
                onDockGeometryChanged()
            }
        }
    }

    var dragDelegate: DragHostDelegate? = null
    var selectedSection: String = "home"
        private set
    var dockEdge: DockEdge = DockEdge.LEFT
        private set
    var resolvedEdge: DockEdge = DockEdge.LEFT
        private set
    var dockAlign: DockAlign = DockAlign.CENTER
        private set
    var isExpanded: Boolean = false
        private set
    var isCapsuleMode: Boolean = false
        private set
    var isEdgeHidden: Boolean = false
        private set
    var isScrubbing: Boolean = false
        private set

    private var appliedHorizontal: Boolean = false
    private var appliedWideHorizontal: Boolean = true
    private var containerWidthDp: Int = 1024

    private var pendingModeGesture = 0 // 0=none, 1=swipe, 2=drag, 3=quickScrub
    private var downRawX = 0f
    private var downRawY = 0f
    private var longPressRunnable: Runnable? = null
    private val tmpHitRect = Rect()
    private val dockWindowLoc = IntArray(2)

    private var lastTappedSection: String? = null
    private var lastTapTimestampMs: Long = 0L
    private var lastTapWasSelected: Boolean = false

    // Quick-scrub state matching iOS BNDockView.m:2054-2398
    private var scrubRestoresCapsule = false
    private var scrubRestoresExpanded = false
    private var scrubVisualActive = false
    private var hoveredScrubTarget: View? = null
    private var lastScrubFingerY = 0f
    private var lastScrubLensCenterY = 0f
    private var scrubSessionToken = 0
    private var currentLensAlpha = 0f
    private var lastScrubHoveredTarget: View? = null
    private var lastScrubActiveState: Boolean? = null
    private var lastLensHoveredColorState: Boolean? = null
    private val liquidLensBaseSizePx = BvTheme.dp(52)
    private var liquidLensScaleX = 1f
    private var liquidLensScaleY = 1f
    private var liquidLensAlphaAnim: ValueAnimator? = null
    private var lensTargetY = 0f
    private var lensDisplayY = 0f
    private var lensTargetW = 0f
    private var lensTargetH = 0f
    private var lensSmoothVelDp = 0f
    private var lensDisplayScaleX = 1f
    private var lensDisplayScaleY = 1f
    private var lensTicking = false
    private var lensRevealAnimatorActive = false
    private val scrubLensFrameCallback = object : Choreographer.FrameCallback {
        override fun doFrame(frameTimeNanos: Long) {
            if (!isScrubbing || !lensTicking) {
                lensTicking = false
                return
            }
            lensDisplayY += (lensTargetY - lensDisplayY) * 0.45f
            lensSmoothVelDp *= 0.80f
            val base = liquidLensBaseSizePx.toFloat().coerceAtLeast(1f)
            val clampedW = min(lensTargetW, BvTheme.dpF(54f)).coerceAtLeast(BvTheme.dpF(40f))
            val clampedH = lensTargetH.coerceAtLeast(BvTheme.dpF(40f))
            val v = if (BvTheme.reduceMotion || !scrubVisualActive) 0f else lensSmoothVelDp.coerceIn(0f, 16f)
            val dynSY = 1f + (v * 0.0065f).coerceAtMost(0.10f)
            val dynSX = 1f - (v * 0.0025f).coerceAtMost(0.04f)
            val wantSX = (clampedW / base) * dynSX
            val wantSY = (clampedH / base) * dynSY
            lensDisplayScaleX += (wantSX - lensDisplayScaleX) * 0.35f
            lensDisplayScaleY += (wantSY - lensDisplayScaleY) * 0.35f

            val cx = (width - paddingLeft - paddingRight) * 0.5f
            liquidLensView.translationX = cx - base * 0.5f
            liquidLensView.translationY = lensDisplayY - paddingTop - base * 0.5f
            if (!lensRevealAnimatorActive) {
                liquidLensScaleX = lensDisplayScaleX
                liquidLensScaleY = lensDisplayScaleY
                liquidLensView.scaleX = lensDisplayScaleX
                liquidLensView.scaleY = lensDisplayScaleY
            }
            lastScrubLensCenterY = lensDisplayY
            applyScrubVisuals(lensDisplayY, hoveredScrubTarget, active = scrubVisualActive)
            if (isScrubbing && lensTicking) {
                Choreographer.getInstance().postFrameCallback(this)
            }
        }
    }

    private class ItemHolder(
        val spec: NavItem,
        val root: LinearLayout,
        val icon: ImageView,
        val label: TextView,
        var compact: Boolean = false,
    )

    init {
        val prefs = context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
        dockEdge = DockEdge.fromCode(prefs.getInt(KEY_EDGE, DockEdge.LEFT.code))
        resolvedEdge = dockEdge
        dockAlign = DockAlign.fromCode(prefs.getInt(KEY_ALIGN, DockAlign.CENTER.code))
        isExpanded = BvPlaybackSettings.dockExpanded
        isCapsuleMode = prefs.getBoolean(KEY_CAPSULE, false)
        isEdgeHidden = prefs.getBoolean(KEY_EDGE_HIDDEN, false) && !dockEdge.isHorizontal
        appliedHorizontal = dockEdge.isHorizontal

        clipChildren = true
        clipToPadding = false
        elevation = BvTheme.dpF(6f)

        // 1. Liquid glass floating lens (rendered BEHIND crisp icons during edge-hidden quick scrub)
        liquidLensView.apply {
            visibility = GONE
            alpha = 0f
            elevation = 0f
            background = liquidLensBg
            clipToPadding = false
            isClickable = false
            isFocusable = false
        }
        liquidLensSheen.apply {
            background = liquidLensSheenBg
            isClickable = false
            isFocusable = false
        }
        liquidLensView.addView(
            liquidLensSheen,
            LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT),
        )
        addView(liquidLensView, LayoutParams(liquidLensBaseSizePx, liquidLensBaseSizePx, Gravity.TOP or Gravity.START))

        // 2. Single sliding selection pill behind stack
        selectionIndicator.apply {
            isClickable = false
            isFocusable = false
            background = selectionIndicatorBg
            visibility = GONE
        }
        addView(selectionIndicator, LayoutParams(0, 0))

        // 3. Arranged stack container
        container.gravity = Gravity.CENTER
        container.clipChildren = false
        addView(container, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        // Capsule top grip bar (20×3dp inside 16dp slot, r=1.5dp)
        capsuleGripBar.isClickable = false
        capsuleGripSlot.addView(
            capsuleGripBar,
            LayoutParams(BvTheme.dp(20), BvTheme.dp(3), Gravity.CENTER),
        )
        container.addView(capsuleGripSlot)

        // Clock + Battery status slot (40dp tall vertical / 62dp wide horizontal)
        statusContent.apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
        }
        clockLabel.apply {
            maxLines = 1
            gravity = Gravity.CENTER
            includeFontPadding = false
        }
        statusContent.addView(
            clockLabel,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(17)).apply {
                topMargin = BvTheme.dp(1)
            },
        )
        statusContent.addView(
            batteryView,
            LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(16)).apply {
                topMargin = BvTheme.dp(3)
                gravity = Gravity.CENTER_HORIZONTAL
            },
        )
        statusSlot.addView(
            statusContent,
            LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(38), Gravity.CENTER),
        )
        container.addView(statusSlot)

        // Top separator divider
        topDividerSlot.addView(topDivider, LayoutParams(BvTheme.dp(24), 1, Gravity.CENTER))
        container.addView(topDividerSlot)

        // 5 Nav items
        for (spec in items) {
            val row = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER_HORIZONTAL
                isClickable = true
                isFocusable = true
                contentDescription = spec.title
            }
            val iv = BvComponents.createIconView(context, spec.iconNormal, 24, ColorRole.TextSecondary)
            val tv = TextView(context).apply {
                text = spec.title
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
                gravity = Gravity.CENTER
                includeFontPadding = false
            }
            row.addView(iv, LinearLayout.LayoutParams(BvTheme.dp(24), BvTheme.dp(24)))
            row.addView(
                tv,
                LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(14)).apply {
                    topMargin = BvTheme.dp(2)
                },
            )
            val holder = ItemHolder(spec, row, iv, tv)
            installItemTouchAndClick(holder)
            itemHolders.add(holder)
            container.addView(row)
        }

        // Bottom separator divider
        dividerSlot.addView(divider, LayoutParams(BvTheme.dp(24), 1, Gravity.CENTER))
        container.addView(dividerSlot)

        // Bare Theme toggle (NO circle bg, 44×44dp touch target, 20dp sun/moon icon)
        themeBtn.apply {
            isClickable = true
            isFocusable = true
            contentDescription = "切换深浅主题"
            addView(themeIcon, LayoutParams(BvTheme.dp(20), BvTheme.dp(20), Gravity.CENTER))
            setOnTouchListener { _, ev ->
                if (!BvTheme.reduceMotion) {
                    when (ev.actionMasked) {
                        MotionEvent.ACTION_DOWN -> {
                            animate().cancel()
                            animate().scaleX(0.92f).scaleY(0.92f).alpha(0.75f).setDuration(BvTheme.Motion.PRESS_MS).start()
                        }
                        MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                            animate().cancel()
                            animate().scaleX(1f).scaleY(1f).alpha(1f).setDuration(BvTheme.Motion.RELEASE_MS).start()
                        }
                    }
                }
                false
            }
            setOnClickListener {
                if (pendingModeGesture == 0 && !isScrubbing) onToggleTheme()
            }
        }
        themeWrapper.addView(themeBtn, LayoutParams(BvTheme.dp(44), BvTheme.dp(44), Gravity.CENTER))
        container.addView(themeWrapper)

        // Edge semi-hidden peek grabber bar (4×36dp, r=4dp, 6dp from inner edge)
        edgePeekBar.apply {
            visibility = GONE
            alpha = 0f
            isClickable = false
            isFocusable = false
        }
        addView(edgePeekBar, LayoutParams(BvTheme.dp(4), BvTheme.dp(36), Gravity.CENTER_VERTICAL or Gravity.END))

        updateClockText()
        batteryView.refresh(context)
        rebuildDockContentLayout(horizontal = dockEdge.isHorizontal, wideHorizontal = true, animatedFastFade = false)
        syncLiveBlurForState()
        applyTheme()
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun installItemTouchAndClick(holder: ItemHolder) {
        holder.root.setOnTouchListener { _, ev ->
            if (!BvTheme.reduceMotion) {
                when (ev.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        holder.icon.animate().cancel()
                        holder.root.animate().cancel()
                        holder.icon.animate().scaleX(0.90f).scaleY(0.90f).setDuration(BvTheme.Motion.PRESS_MS).start()
                        holder.root.animate().alpha(0.78f).setDuration(BvTheme.Motion.PRESS_MS).start()
                    }
                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                        holder.icon.animate().cancel()
                        holder.root.animate().cancel()
                        holder.icon.animate().scaleX(1f).scaleY(1f).setDuration(BvTheme.Motion.RELEASE_MS).start()
                        holder.root.animate().alpha(1f).setDuration(BvTheme.Motion.RELEASE_MS).start()
                    }
                }
            }
            false
        }
        holder.root.setOnClickListener {
            if (pendingModeGesture != 0 || isScrubbing) return@setOnClickListener
            if (isEdgeHidden) {
                setEdgeHidden(false)
                return@setOnClickListener
            }
            val now = SystemClock.uptimeMillis()
            val alreadySelected = selectedSection == holder.spec.id
            val isDoubleTap = alreadySelected &&
                lastTapWasSelected &&
                lastTappedSection == holder.spec.id &&
                (now - lastTapTimestampMs) <= 350L

            if (isDoubleTap) {
                lastTappedSection = null
                lastTapTimestampMs = 0L
                lastTapWasSelected = false
                if (holder.spec.id == "home") {
                    onReselectSection("home")
                }
                return@setOnClickListener
            }
            lastTappedSection = holder.spec.id
            lastTapTimestampMs = now
            lastTapWasSelected = alreadySelected

            if (alreadySelected) {
                onReselectSection(holder.spec.id)
            } else {
                setSelectedSection(holder.spec.id)
                onSelectSection(holder.spec.id)
            }
        }
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (!receiverRegistered) {
            val filter = IntentFilter().apply {
                addAction(Intent.ACTION_TIME_TICK)
                addAction(Intent.ACTION_TIME_CHANGED)
                addAction(Intent.ACTION_TIMEZONE_CHANGED)
                addAction(Intent.ACTION_BATTERY_CHANGED)
            }
            context.registerReceiver(statusReceiver, filter)
            receiverRegistered = true
        }
        BvPlaybackSettings.addDockExpandedListener(expandedListener)
        updateClockText()
        batteryView.refresh(context)
    }

    override fun onDetachedFromWindow() {
        super.onDetachedFromWindow()
        cancelPendingLongPress()
        stopScrubLensLoop()
        indicatorAnimator?.cancel()
        indicatorThemeAnimator?.cancel()
        BvPlaybackSettings.removeDockExpandedListener(expandedListener)
        if (receiverRegistered) {
            try {
                context.unregisterReceiver(statusReceiver)
            } catch (_: Throwable) {
            }
            receiverRegistered = false
        }
    }

    fun getSectionTitles(): List<NavItem> = items

    fun effectiveExpanded(): Boolean = isExpanded

    fun effectiveResolvedHorizontal(): Boolean = appliedHorizontal

    fun persistDockState(edge: DockEdge, align: DockAlign, capsule: Boolean, edgeHidden: Boolean) {
        dockEdge = edge
        dockAlign = align
        isCapsuleMode = capsule
        isEdgeHidden = edgeHidden && !edge.isHorizontal
        context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE).edit()
            .putInt(KEY_EDGE, edge.code)
            .putInt(KEY_ALIGN, align.code)
            .putBoolean(KEY_CAPSULE, capsule)
            .putBoolean(KEY_EDGE_HIDDEN, isEdgeHidden)
            .apply()
    }

    fun setExpanded(expanded: Boolean) {
        if (isExpanded == expanded) return
        isExpanded = expanded
        BvPlaybackSettings.dockExpanded = expanded
        if (!appliedHorizontal && !isCapsuleMode && !isEdgeHidden && !isScrubbing) {
            rebuildDockContentLayout(horizontal = appliedHorizontal, wideHorizontal = appliedWideHorizontal, animatedFastFade = true)
            onDockGeometryChanged()
        }
    }

    fun syncLiveBlurForState() {
        val wantLive = !(isEdgeHidden && !appliedHorizontal && !isScrubbing)
        enableLiveBlur = wantLive
    }

    fun setCapsuleMode(capsule: Boolean) {
        cancelPendingLongPress()
        pendingModeGesture = 0
        if (isCapsuleMode == capsule && !isEdgeHidden) return
        isCapsuleMode = capsule
        isEdgeHidden = false
        persistDockState(dockEdge, dockAlign, isCapsuleMode, isEdgeHidden)
        rebuildDockContentLayout(horizontal = appliedHorizontal, wideHorizontal = appliedWideHorizontal, animatedFastFade = true)
        syncLiveBlurForState()
        onDockGeometryChanged()
    }

    fun setEdgeHidden(hidden: Boolean) {
        val next = hidden && !resolvedEdge.isHorizontal
        if (isEdgeHidden == next) return
        isEdgeHidden = next
        persistDockState(dockEdge, dockAlign, isCapsuleMode, isEdgeHidden)
        if (!next) {
            syncLiveBlurForState()
        }
        updateEdgeHiddenVisuals(animated = !BvTheme.reduceMotion)
        onDockGeometryChanged()
    }

    fun applyResolvedPlacement(edge: DockEdge, align: DockAlign, horizontal: Boolean, widthDp: Int) {
        // Keep user's saved `dockEdge` intact across portrait<->landscape rotations!
        resolvedEdge = edge
        dockAlign = align
        containerWidthDp = widthDp
        val wideHoriz = !horizontal || widthDp >= 500
        if (horizontal && isEdgeHidden) {
            isEdgeHidden = false
        }
        rebuildDockContentLayout(horizontal = horizontal, wideHorizontal = wideHoriz, animatedFastFade = false)
        syncLiveBlurForState()
    }

    fun morphForDragOrientation(previewEdge: DockEdge, widthDp: Int) {
        val horizontal = previewEdge.isHorizontal
        resolvedEdge = previewEdge
        containerWidthDp = widthDp
        val wideHoriz = !horizontal || widthDp >= 500
        rebuildDockContentLayout(horizontal = horizontal, wideHorizontal = wideHoriz, animatedFastFade = false)
    }

    private fun updateEdgeHiddenVisuals(animated: Boolean) {
        val effectiveHidden = isEdgeHidden && !appliedHorizontal && !isScrubbing
        val stackTargetAlpha = if (effectiveHidden) 0f else 1f
        val peekTargetAlpha = if (effectiveHidden) 1f else 0f

        val peekGravity = if (resolvedEdge == DockEdge.RIGHT) {
            Gravity.CENTER_VERTICAL or Gravity.START
        } else {
            Gravity.CENTER_VERTICAL or Gravity.END
        }
        val peekLp = (edgePeekBar.layoutParams as? LayoutParams)
            ?: LayoutParams(BvTheme.dp(4), BvTheme.dp(36))
        peekLp.gravity = peekGravity
        if (resolvedEdge == DockEdge.RIGHT) {
            peekLp.marginStart = BvTheme.dp(6)
            peekLp.marginEnd = 0
        } else {
            peekLp.marginStart = 0
            peekLp.marginEnd = BvTheme.dp(6)
        }
        edgePeekBar.layoutParams = peekLp

        if (effectiveHidden) {
            edgePeekBar.visibility = VISIBLE
        }

        if (animated && width > 0) {
            container.animate().cancel()
            edgePeekBar.animate().cancel()
            container.animate().alpha(stackTargetAlpha).setDuration(200L).start()
            edgePeekBar.animate().alpha(peekTargetAlpha).setDuration(200L).withEndAction {
                if (!effectiveHidden && !isEdgeHidden) {
                    edgePeekBar.visibility = GONE
                }
            }.start()
        } else {
            container.alpha = stackTargetAlpha
            edgePeekBar.alpha = peekTargetAlpha
            edgePeekBar.visibility = if (effectiveHidden) VISIBLE else GONE
        }
        updateSelectionIndicatorVisibility()
    }

    private fun rebuildDockContentLayout(horizontal: Boolean, wideHorizontal: Boolean, animatedFastFade: Boolean) {
        appliedHorizontal = horizontal
        appliedWideHorizontal = wideHorizontal
        setGlassRadiusDp(BvTheme.Radius.DOCK)

        val effectiveCapsule = isCapsuleMode && !isScrubbing
        val effectiveExpanded = if (isScrubbing) false else isExpanded
        val compactItems = effectiveCapsule || (!horizontal && !effectiveExpanded)
        val hideStatusAndDividers = effectiveCapsule || (horizontal && !wideHorizontal)

        container.visibility = VISIBLE
        container.orientation = if (horizontal) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
        when {
            horizontal && effectiveCapsule -> {
                val p = BvTheme.dp(5)
                setPadding(p, p, p, p)
            }
            horizontal && wideHorizontal -> {
                setPadding(BvTheme.dp(10), BvTheme.dp(4), BvTheme.dp(10), BvTheme.dp(4))
            }
            horizontal -> {
                setPadding(BvTheme.dp(12), BvTheme.dp(4), BvTheme.dp(12), BvTheme.dp(4))
            }
            effectiveCapsule -> {
                setPadding(BvTheme.dp(4), BvTheme.dp(8), BvTheme.dp(4), BvTheme.dp(8))
            }
            else -> {
                setPadding(BvTheme.dp(4), BvTheme.dp(10), BvTheme.dp(4), BvTheme.dp(10))
            }
        }

        // Top grip bar: visible ONLY in vertical capsule (not scrubbing, not horizontal)
        val showGrip = effectiveCapsule && !horizontal
        setViewVisibilityWithFade(capsuleGripSlot, showGrip, animatedFastFade)
        capsuleGripSlot.layoutParams = LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(16)).apply {
            bottomMargin = BvTheme.dp(2)
        }

        // Status clock + battery
        setViewVisibilityWithFade(statusSlot, !hideStatusAndDividers, animatedFastFade)
        statusSlot.layoutParams = if (horizontal) {
            LinearLayout.LayoutParams(BvTheme.dp(62), LayoutParams.MATCH_PARENT).apply {
                marginEnd = BvTheme.dp(2)
            }
        } else {
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(40)).apply {
                bottomMargin = BvTheme.dp(2)
            }
        }

        // Top divider (22dp × 1px hairline)
        setViewVisibilityWithFade(topDividerSlot, !hideStatusAndDividers, animatedFastFade)
        topDivider.layoutParams = if (horizontal) {
            LayoutParams(1, BvTheme.dp(22), Gravity.CENTER)
        } else {
            LayoutParams(BvTheme.dp(22), 1, Gravity.CENTER)
        }
        topDividerSlot.layoutParams = if (horizontal) {
            LinearLayout.LayoutParams(BvTheme.dp(9), LayoutParams.MATCH_PARENT).apply {
                marginEnd = BvTheme.dp(2)
            }
        } else {
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(9)).apply {
                bottomMargin = BvTheme.dp(2)
            }
        }

        // Nav items
        itemHolders.forEachIndexed { idx, holder ->
            val isMe = holder.spec.id == "me"
            val visible = !(effectiveCapsule && isMe)
            setViewVisibilityWithFade(holder.root, visible, animatedFastFade)
            holder.compact = compactItems
            holder.label.visibility = if (compactItems) GONE else VISIBLE

            holder.root.gravity = if (compactItems) Gravity.CENTER else Gravity.CENTER_HORIZONTAL
            val iconLp = (holder.icon.layoutParams as? LinearLayout.LayoutParams)
                ?: LinearLayout.LayoutParams(BvTheme.dp(24), BvTheme.dp(24))
            iconLp.width = BvTheme.dp(24)
            iconLp.height = BvTheme.dp(24)
            iconLp.topMargin = if (compactItems) 0 else BvTheme.dp(6)
            iconLp.gravity = Gravity.CENTER_HORIZONTAL
            holder.icon.layoutParams = iconLp

            val hasNextVisibleItem = if (effectiveCapsule) {
                idx < itemHolders.lastIndex - 1
            } else {
                true
            }
            holder.root.layoutParams = if (horizontal) {
                LinearLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, 1f).apply {
                    marginEnd = if (hasNextVisibleItem) BvTheme.dp(2) else 0
                }
            } else {
                val itemH = if (effectiveCapsule) BvTheme.dp(44) else BvTheme.dp(52)
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, itemH).apply {
                    bottomMargin = if (hasNextVisibleItem) BvTheme.dp(2) else 0
                }
            }
        }

        // Bottom divider (22dp × 1px hairline)
        setViewVisibilityWithFade(dividerSlot, !hideStatusAndDividers, animatedFastFade)
        divider.layoutParams = if (horizontal) {
            LayoutParams(1, BvTheme.dp(22), Gravity.CENTER)
        } else {
            LayoutParams(BvTheme.dp(22), 1, Gravity.CENTER)
        }
        dividerSlot.layoutParams = if (horizontal) {
            LinearLayout.LayoutParams(BvTheme.dp(9), LayoutParams.MATCH_PARENT).apply {
                marginEnd = BvTheme.dp(2)
            }
        } else {
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(13)).apply {
                bottomMargin = BvTheme.dp(2)
            }
        }

        // Theme button wrapper (44dp vertical / 46dp horiz wide / 42dp horiz narrow; GONE in capsule)
        setViewVisibilityWithFade(themeWrapper, !effectiveCapsule, animatedFastFade)
        themeWrapper.layoutParams = if (horizontal) {
            val tw = if (wideHorizontal) BvTheme.dp(46) else BvTheme.dp(42)
            LinearLayout.LayoutParams(tw, LayoutParams.MATCH_PARENT)
        } else {
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(44))
        }

        updateEdgeHiddenVisuals(animated = false)
        applyTheme()
        post { placeSelectionIndicator(animated = false) }
    }

    private fun setViewVisibilityWithFade(view: View, visible: Boolean, animatedFastFade: Boolean) {
        view.animate().cancel()
        if (visible) {
            if (view.visibility != VISIBLE) {
                view.visibility = VISIBLE
                if (animatedFastFade && !BvTheme.reduceMotion) {
                    view.alpha = 0f
                    view.animate().alpha(1f).setDuration(200L).start()
                } else {
                    view.alpha = 1f
                }
            } else {
                view.alpha = 1f
            }
        } else {
            if (view.visibility != GONE) {
                if (animatedFastFade && !BvTheme.reduceMotion && isAttachedToWindow) {
                    view.visibility = GONE
                    view.alpha = 0f
                } else {
                    view.visibility = GONE
                    view.alpha = 0f
                }
            }
        }
    }

    private fun updateClockText() {
        clockLabel.text = timeFormat.format(Date())
    }

    fun setSelectedSection(section: String) {
        if (items.none { it.id == section }) return
        val changed = selectedSection != section
        selectedSection = section
        applyTheme()
        placeSelectionIndicator(animated = changed)
    }

    override fun applyTheme() {
        super.applyTheme()
        BvTheme.applyText(clockLabel, TextRole.CommentName, ColorRole.TextPrimary, monospacedDigits = true)
        batteryView.applyTheme()

        val dockDividerColor = BvTheme.color(ColorRole.DockDivider)
        topDivider.setBackgroundColor(dockDividerColor)
        divider.setBackgroundColor(dockDividerColor)
        capsuleGripBar.background = BvComponents.roundedBg(ColorRole.Separator, 1.5f)
        edgePeekBar.background = BvComponents.roundedBgColor(
            ColorUtils.setAlphaComponent(BvTheme.color(ColorRole.TextSecondary), (255f * 0.65f).roundToInt()),
            BvTheme.Radius.MICRO,
        )

        val targetIndicatorColor = BvTheme.color(ColorRole.AccentSoft)
        if (indicatorColorValue != 0 && indicatorColorValue != targetIndicatorColor && !BvTheme.reduceMotion && isAttachedToWindow) {
            indicatorThemeAnimator?.cancel()
            val startColor = indicatorColorValue
            indicatorThemeAnimator = ValueAnimator.ofObject(ArgbEvaluator(), startColor, targetIndicatorColor).apply {
                duration = BvTheme.Motion.PRESS_MS
                addUpdateListener { anim ->
                    val c = anim.animatedValue as Int
                    indicatorColorValue = c
                    selectionIndicatorBg.setColor(c)
                    selectionIndicator.invalidate()
                }
                start()
            }
        } else {
            indicatorColorValue = targetIndicatorColor
            selectionIndicatorBg.setColor(targetIndicatorColor)
        }

        applyLiquidLensTheme()

        if (isScrubbing) {
            applyScrubVisuals(lastScrubLensCenterY, hoveredScrubTarget, scrubVisualActive)
        } else {
            for (holder in itemHolders) {
                val selected = holder.spec.id == selectedSection
                holder.icon.setImageResource(if (selected) holder.spec.iconSelected else holder.spec.iconNormal)
                BvComponents.tintIcon(holder.icon, if (selected) ColorRole.Accent else ColorRole.TextSecondary)
                BvTheme.applyText(holder.label, TextRole.DockLabel, if (selected) ColorRole.AccentText else ColorRole.TextSecondary)
                holder.root.background = null
                holder.root.isSelected = selected
            }
            themeIcon.setImageResource(if (BvTheme.isDark) R.drawable.ic_sun_20 else R.drawable.ic_moon_20)
            BvComponents.tintIcon(themeIcon, ColorRole.TextSecondary)
            themeBtn.background = null
        }
    }

    private fun applyLiquidLensTheme(hovered: Boolean = hoveredScrubTarget != null) {
        val lensRadius = BvTheme.dpF(BvTheme.Radius.SURFACE)
        liquidLensBg.apply {
            setColor(
                BvTheme.color(
                    if (hovered) ColorRole.DockLiquidLensHoverFill else ColorRole.DockLiquidLensFill,
                ),
            )
            cornerRadius = lensRadius
            val strokePx = if (hovered) BvTheme.dpF(1.25f).roundToInt().coerceAtLeast(1) else BvTheme.dp(1)
            setStroke(
                strokePx,
                BvTheme.color(
                    if (hovered) ColorRole.DockLiquidLensHoverBorder else ColorRole.DockLiquidLensBorder,
                ),
            )
        }
        val topAlpha = if (BvTheme.isDark) (255f * 0.22f).roundToInt() else (255f * 0.48f).roundToInt()
        val botAlpha = (255f * 0.02f).roundToInt()
        liquidLensSheenBg.apply {
            orientation = GradientDrawable.Orientation.TOP_BOTTOM
            colors = intArrayOf(
                ColorUtils.setAlphaComponent(BvTheme.PURE_WHITE, topAlpha),
                ColorUtils.setAlphaComponent(BvTheme.PURE_WHITE, botAlpha),
            )
            cornerRadius = lensRadius
        }
        liquidLensView.invalidate()
    }

    private fun updateSelectionIndicatorVisibility() {
        val target = itemHolders.firstOrNull { it.spec.id == selectedSection }
        val hidden = isScrubbing || isEdgeHidden || target == null || target.root.visibility != VISIBLE
        val nextVis = if (hidden) GONE else VISIBLE
        if (selectionIndicator.visibility != nextVis) {
            selectionIndicator.visibility = nextVis
        }
    }

    private fun placeSelectionIndicator(animated: Boolean) {
        val target = itemHolders.firstOrNull { it.spec.id == selectedSection }
        if (isScrubbing || isEdgeHidden || target == null || target.root.visibility != VISIBLE || target.root.width <= 0 || target.root.height <= 0) {
            updateSelectionIndicatorVisibility()
            return
        }
        val capsulePill = isCapsuleMode && !isEdgeHidden
        val hInset = if (capsulePill) 0f else BvTheme.dpF(3f)
        val vInset = if (capsulePill) 0f else BvTheme.dpF(1f)

        tmpHitRect.set(0, 0, target.root.width, target.root.height)
        offsetDescendantRectToMyCoords(target.root, tmpHitRect)
        // FrameLayout positions children relative to (paddingLeft, paddingTop);
        // offsetDescendantRectToMyCoords includes Dock padding, so subtract it here.
        val tLeft = tmpHitRect.left - paddingLeft + hInset
        val tTop = tmpHitRect.top - paddingTop + vInset
        val tRight = tmpHitRect.right - paddingLeft - hInset
        val tBottom = tmpHitRect.bottom - paddingTop - vInset
        val tw = (tRight - tLeft).coerceAtLeast(1f)
        val th = (tBottom - tTop).coerceAtLeast(1f)
        val tRadius = if (capsulePill) {
            floor(min(tw, th) * 0.5f)
        } else {
            BvTheme.dpF(BvTheme.Radius.SURFACE)
        }

        if (selectionIndicator.visibility != VISIBLE) {
            selectionIndicator.visibility = VISIBLE
        }

        if (!animated || !indicatorHasPlaced || BvTheme.reduceMotion) {
            indicatorAnimator?.cancel()
            applyIndicatorGeometry(tLeft, tTop, tRight, tBottom, tRadius)
            indicatorHasPlaced = true
            return
        }

        val sLeft = indicatorCurLeft
        val sTop = indicatorCurTop
        val sRight = indicatorCurRight
        val sBottom = indicatorCurBottom
        val sRadius = indicatorCurRadius
        indicatorAnimator?.cancel()
        indicatorAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 300L
            interpolator = INDICATOR_EASE
            addUpdateListener { anim ->
                val f = anim.animatedFraction
                applyIndicatorGeometry(
                    sLeft + (tLeft - sLeft) * f,
                    sTop + (tTop - sTop) * f,
                    sRight + (tRight - sRight) * f,
                    sBottom + (tBottom - sBottom) * f,
                    sRadius + (tRadius - sRadius) * f,
                )
            }
            start()
        }
    }

    private fun applyIndicatorGeometry(left: Float, top: Float, right: Float, bottom: Float, radiusPx: Float) {
        indicatorCurLeft = left
        indicatorCurTop = top
        indicatorCurRight = right
        indicatorCurBottom = bottom
        indicatorCurRadius = radiusPx
        val l = left.roundToInt()
        val t = top.roundToInt()
        val w = (right - left).roundToInt().coerceAtLeast(1)
        val h = (bottom - top).roundToInt().coerceAtLeast(1)
        val wantGravity = Gravity.TOP or Gravity.START
        val existing = selectionIndicator.layoutParams as? LayoutParams
        if (existing == null ||
            existing.gravity != wantGravity ||
            existing.leftMargin != l ||
            existing.topMargin != t ||
            existing.width != w ||
            existing.height != h
        ) {
            val lp = existing ?: LayoutParams(w, h)
            lp.gravity = wantGravity
            lp.leftMargin = l
            lp.topMargin = t
            lp.width = w
            lp.height = h
            selectionIndicator.layoutParams = lp
        }
        if (abs(indicatorAppliedRadius - radiusPx) > 0.25f) {
            indicatorAppliedRadius = radiusPx
            selectionIndicatorBg.cornerRadius = radiusPx
            selectionIndicator.invalidate()
        }
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        super.onLayout(changed, left, top, right, bottom)
        if (indicatorAnimator?.isRunning != true) {
            placeSelectionIndicator(animated = false)
        }
        if (isScrubbing && liquidLensView.visibility == VISIBLE && width > 0) {
            val base = liquidLensBaseSizePx.toFloat().coerceAtLeast(1f)
            val cx = (width - paddingLeft - paddingRight) * 0.5f
            liquidLensView.translationX = cx - base * 0.5f
            if (!lensTicking) {
                liquidLensView.translationY = lastScrubLensCenterY - paddingTop - base * 0.5f
            }
        }
    }

    // -------------------------------------------------------------------------
    // Edge-Hidden 0.22s Quick-Scrub & Liquid Glass Floating Lens
    // -------------------------------------------------------------------------

    private fun quickScrubTargets(): List<View> {
        val list = ArrayList<View>(itemHolders.size + 1)
        for (h in itemHolders) list.add(h.root)
        list.add(themeWrapper)
        return list
    }

    private data class ScrubHitResult(
        val target: View?,
        val targetRect: Rect,
        val firstMidY: Float,
        val lastMidY: Float,
        val defaultSizeW: Float,
        val defaultSizeH: Float,
    )

    private fun resolveScrubTarget(fingerY: Float, currentTarget: View?, allowAnyFrame: Boolean): ScrubHitResult {
        val targets = quickScrubTargets()
        val rect = Rect()
        if (targets.isEmpty()) {
            return ScrubHitResult(null, rect, 0f, 0f, 0f, 0f)
        }
        val firstR = Rect(0, 0, targets.first().width, targets.first().height)
        offsetDescendantRectToMyCoords(targets.first(), firstR)
        val lastR = Rect(0, 0, targets.last().width, targets.last().height)
        offsetDescendantRectToMyCoords(targets.last(), lastR)

        val firstMidY = firstR.exactCenterY()
        val lastMidY = lastR.exactCenterY()
        val pad2 = BvTheme.dpF(2f)
        val defW = firstR.width() + pad2
        val defH = firstR.height() + pad2

        // Rule A: Direct inner icon zone hit
        for (t in targets) {
            val r = Rect(0, 0, t.width, t.height)
            offsetDescendantRectToMyCoords(t, r)
            val innerHalf = min(BvTheme.dpF(18f), r.height() * 0.36f)
            if (abs(fingerY - r.exactCenterY()) <= innerHalf) {
                return ScrubHitResult(t, r, firstMidY, lastMidY, defW, defH)
            }
        }

        // Rule B: Initial press inside any target frame
        if (allowAnyFrame) {
            val eps = BvTheme.dpF(1f)
            for (t in targets) {
                val r = Rect(0, 0, t.width, t.height)
                offsetDescendantRectToMyCoords(t, r)
                if (fingerY >= r.top + eps && fingerY <= r.bottom - eps) {
                    return ScrubHitResult(t, r, firstMidY, lastMidY, defW, defH)
                }
            }
            return ScrubHitResult(null, rect, firstMidY, lastMidY, defW, defH)
        }

        // Rule C: Hysteresis retention while still inside current target frame
        if (currentTarget != null && targets.contains(currentTarget)) {
            val r = Rect(0, 0, currentTarget.width, currentTarget.height)
            offsetDescendantRectToMyCoords(currentTarget, r)
            val eps = BvTheme.dpF(2f)
            if (fingerY >= r.top + eps && fingerY <= r.bottom - eps) {
                return ScrubHitResult(currentTarget, r, firstMidY, lastMidY, defW, defH)
            }
        }

        // Rule D: Inter-icon gap
        return ScrubHitResult(null, rect, firstMidY, lastMidY, defW, defH)
    }

    private fun applyScrubVisuals(lensCenterY: Float, hoveredTarget: View?, active: Boolean) {
        val wantLensHovered = active
        if (lastLensHoveredColorState != wantLensHovered) {
            lastLensHoveredColorState = wantLensHovered
            applyLiquidLensTheme(hovered = wantLensHovered)
        }
        val radiusPx = BvTheme.dpF(30f)
        val targetChanged = hoveredTarget !== lastScrubHoveredTarget || active != lastScrubActiveState
        if (targetChanged && active && hoveredTarget != null && lastScrubHoveredTarget != null && hoveredTarget !== lastScrubHoveredTarget) {
            performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
        }
        lastScrubHoveredTarget = hoveredTarget
        lastScrubActiveState = active

        for (h in itemHolders) {
            val r = Rect(0, 0, h.root.width, h.root.height)
            offsetDescendantRectToMyCoords(h.root, r)
            val p = if (active) (1f - abs(lensCenterY - r.exactCenterY()) / radiusPx).coerceIn(0f, 1f) else 0f
            val scale = 1f + 0.14f * p
            h.icon.scaleX = scale
            h.icon.scaleY = scale
            if (targetChanged) {
                val isHovered = hoveredTarget === h.root
                h.icon.setImageResource(if (isHovered) h.spec.iconSelected else h.spec.iconNormal)
                BvComponents.tintIcon(h.icon, if (isHovered) ColorRole.Accent else ColorRole.TextSecondary)
            }
        }
        val tr = Rect(0, 0, themeWrapper.width, themeWrapper.height)
        offsetDescendantRectToMyCoords(themeWrapper, tr)
        val tp = if (active) (1f - abs(lensCenterY - tr.exactCenterY()) / radiusPx).coerceIn(0f, 1f) else 0f
        val tScale = 1f + 0.14f * tp
        themeIcon.scaleX = tScale
        themeIcon.scaleY = tScale
        if (targetChanged) {
            val themeHovered = hoveredTarget === themeWrapper
            themeIcon.setImageResource(
                if (BvTheme.isDark) {
                    if (themeHovered) R.drawable.ic_sun_filled_20 else R.drawable.ic_sun_20
                } else {
                    if (themeHovered) R.drawable.ic_moon_filled_20 else R.drawable.ic_moon_20
                },
            )
            BvComponents.tintIcon(themeIcon, if (themeHovered) ColorRole.Accent else ColorRole.TextSecondary)
        }
    }

    private fun animateLensAlpha(targetAlpha: Float, durationMs: Long, onEnd: (() -> Unit)? = null) {
        liquidLensAlphaAnim?.cancel()
        val startAlpha = liquidLensView.alpha
        if (BvTheme.reduceMotion || durationMs <= 0L) {
            liquidLensView.alpha = targetAlpha
            onEnd?.invoke()
            return
        }
        liquidLensAlphaAnim = ValueAnimator.ofFloat(startAlpha, targetAlpha).apply {
            duration = durationMs
            interpolator = DecelerateInterpolator()
            var cancelled = false
            addUpdateListener { anim ->
                liquidLensView.alpha = anim.animatedValue as Float
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationCancel(animation: Animator) { cancelled = true }
                override fun onAnimationEnd(animation: Animator) {
                    if (liquidLensAlphaAnim === animation) liquidLensAlphaAnim = null
                    if (!cancelled) onEnd?.invoke()
                }
            })
            start()
        }
    }

    private fun positionLiquidLens(centerY: Float, w: Float, h: Float, dynScaleX: Float = 1f, dynScaleY: Float = 1f) {
        val base = liquidLensBaseSizePx.toFloat().coerceAtLeast(1f)
        val clampedW = min(w, BvTheme.dpF(54f)).coerceAtLeast(BvTheme.dpF(40f))
        val clampedH = h.coerceAtLeast(BvTheme.dpF(40f))
        liquidLensScaleX = (clampedW / base) * dynScaleX
        liquidLensScaleY = (clampedH / base) * dynScaleY
        val cx = (width - paddingLeft - paddingRight) * 0.5f
        liquidLensView.translationX = cx - base * 0.5f
        liquidLensView.translationY = centerY - paddingTop - base * 0.5f
        liquidLensView.scaleX = liquidLensScaleX
        liquidLensView.scaleY = liquidLensScaleY
    }

    private fun startScrubLensLoop() {
        if (lensTicking || BvTheme.reduceMotion) return
        lensTicking = true
        Choreographer.getInstance().postFrameCallback(scrubLensFrameCallback)
    }

    private fun stopScrubLensLoop() {
        lensTicking = false
        lensRevealAnimatorActive = false
        Choreographer.getInstance().removeFrameCallback(scrubLensFrameCallback)
    }

    private fun beginQuickScrubSession(rawY: Float) {
        scrubSessionToken++
        scrubRestoresCapsule = isCapsuleMode
        scrubRestoresExpanded = isExpanded
        isScrubbing = true
        scrubVisualActive = true
        lastScrubHoveredTarget = null
        lastScrubActiveState = null
        lastLensHoveredColorState = null
        lensSmoothVelDp = 0f

        // Pop Dock out vertically at 60dp collapsed icon-only rail & trigger frozen capture in host
        syncLiveBlurForState()
        rebuildDockContentLayout(horizontal = false, wideHorizontal = true, animatedFastFade = false)
        dragDelegate?.onDockQuickScrubStarted(this)

        post {
            if (!isScrubbing) return@post
            getLocationInWindow(dockWindowLoc)
            val localY = rawY - dockWindowLoc[1]
            lastScrubFingerY = localY
            val hit = resolveScrubTarget(localY, null, allowAnyFrame = true)
            if (hit.defaultSizeW <= 0f || hit.defaultSizeH <= 0f) return@post

            val pad8 = BvTheme.dpF(8f)
            val lensCenterY = localY.coerceIn(hit.firstMidY - pad8, hit.lastMidY + pad8)
            val pad2 = BvTheme.dpF(2f)
            val lw = if (hit.target != null) hit.targetRect.width() + pad2 else hit.defaultSizeW
            val lh = if (hit.target != null) hit.targetRect.height() + pad2 else hit.defaultSizeH

            val base = liquidLensBaseSizePx.toFloat().coerceAtLeast(1f)
            lensTargetY = lensCenterY
            lensDisplayY = lensCenterY
            lensTargetW = lw
            lensTargetH = lh
            lensDisplayScaleX = min(lw, BvTheme.dpF(54f)).coerceAtLeast(BvTheme.dpF(40f)) / base
            lensDisplayScaleY = lh.coerceAtLeast(BvTheme.dpF(40f)) / base
            lastScrubLensCenterY = lensCenterY
            hoveredScrubTarget = hit.target
            val targetAlpha = 1.0f
            currentLensAlpha = targetAlpha

            liquidLensView.animate().setListener(null).cancel()
            liquidLensView.visibility = VISIBLE
            liquidLensView.alpha = 0f
            positionLiquidLens(lensCenterY, lw, lh, dynScaleX = 0.88f, dynScaleY = 0.88f)

            if (BvTheme.reduceMotion) {
                lensRevealAnimatorActive = false
                liquidLensView.alpha = targetAlpha
                positionLiquidLens(lensCenterY, lw, lh)
                applyScrubVisuals(lensCenterY, hit.target, active = true)
            } else {
                lensRevealAnimatorActive = true
                animateLensAlpha(targetAlpha, BvTheme.Motion.RELEASE_MS)
                liquidLensView.animate()
                    .scaleX(lensDisplayScaleX)
                    .scaleY(lensDisplayScaleY)
                    .setDuration(BvTheme.Motion.RELEASE_MS)
                    .setInterpolator(PathInterpolator(0.22f, 1.0f, 0.36f, 1.0f))
                    .withEndAction { lensRevealAnimatorActive = false }
                    .start()
                applyScrubVisuals(lensCenterY, hit.target, active = true)
                startScrubLensLoop()
            }
        }
    }

    private fun updateQuickScrubSession(rawX: Float, rawY: Float) {
        if (!isScrubbing) return
        if (lensRevealAnimatorActive) {
            liquidLensView.animate().setListener(null).cancel()
            lensRevealAnimatorActive = false
        }
        getLocationInWindow(dockWindowLoc)
        val localY = rawY - dockWindowLoc[1]
        val dyPx = localY - lastScrubFingerY
        lastScrubFingerY = localY

        val dockLeftWin = dockWindowLoc[0].toFloat()
        val dockRightWin = dockLeftWin + width
        val dxOutside = when {
            rawX < dockLeftWin -> dockLeftWin - rawX
            rawX > dockRightWin -> rawX - dockRightWin
            else -> 0f
        }

        if (dxOutside > BvTheme.dpF(180f)) {
            val wasHovering = hoveredScrubTarget != null || scrubVisualActive
            hoveredScrubTarget = null
            scrubVisualActive = false
            lensSmoothVelDp = 0f
            val base = liquidLensBaseSizePx.toFloat()
            lensTargetW = base
            lensTargetH = base
            if (wasHovering || currentLensAlpha > 0.30f) {
                currentLensAlpha = 0.25f
                animateLensAlpha(0.25f, 160L)
                if (BvTheme.reduceMotion || !lensTicking) {
                    positionLiquidLens(lastScrubLensCenterY, base, base)
                    applyScrubVisuals(lastScrubLensCenterY, null, active = false)
                }
            }
            return
        }

        val hit = resolveScrubTarget(localY, hoveredScrubTarget, allowAnyFrame = false)
        if (hit.defaultSizeW <= 0f || hit.defaultSizeH <= 0f) return

        val pad8 = BvTheme.dpF(8f)
        val lensCenterY = localY.coerceIn(hit.firstMidY - pad8, hit.lastMidY + pad8)
        lastScrubLensCenterY = lensCenterY
        val wasCancelled = !scrubVisualActive
        scrubVisualActive = true
        hoveredScrubTarget = hit.target

        val pad2 = BvTheme.dpF(2f)
        val lw = if (hit.target != null) hit.targetRect.width() + pad2 else hit.defaultSizeW
        val lh = if (hit.target != null) hit.targetRect.height() + pad2 else hit.defaultSizeH

        lensTargetY = lensCenterY
        lensTargetW = lw
        lensTargetH = lh
        val dpPx = BvTheme.dpF(1f).coerceAtLeast(1f)
        val instantVelDp = (abs(dyPx) / dpPx).coerceAtMost(24f)
        lensSmoothVelDp = lensSmoothVelDp * 0.72f + instantVelDp * 0.28f

        if (BvTheme.reduceMotion || !lensTicking) {
            lensDisplayY = lensCenterY
            positionLiquidLens(lensCenterY, lw, lh)
            applyScrubVisuals(lensCenterY, hit.target, active = true)
        }

        val targetAlpha = 1.0f
        if (wasCancelled || abs(currentLensAlpha - targetAlpha) > 0.02f) {
            currentLensAlpha = targetAlpha
            animateLensAlpha(targetAlpha, BvTheme.Motion.PRESS_MS)
        }
    }

    private fun endQuickScrubSession(cancelled: Boolean) {
        if (!isScrubbing) return
        stopScrubLensLoop()
        val token = scrubSessionToken
        val picked = if (!cancelled) hoveredScrubTarget else null
        hoveredScrubTarget = null
        scrubVisualActive = false
        isScrubbing = false
        currentLensAlpha = 0f
        lastScrubHoveredTarget = null
        lastScrubActiveState = null
        lastLensHoveredColorState = null

        lastTappedSection = null
        lastTapTimestampMs = 0L
        lastTapWasSelected = false

        val matchedItem = itemHolders.firstOrNull { it.root === picked }
        if (matchedItem != null) {
            if (selectedSection != matchedItem.spec.id) {
                selectedSection = matchedItem.spec.id
                onSelectSection(matchedItem.spec.id)
            }
        } else if (picked === themeWrapper) {
            onToggleTheme()
        }

        isCapsuleMode = scrubRestoresCapsule
        isExpanded = scrubRestoresExpanded
        applyTheme()
        updateSelectionIndicatorVisibility()

        liquidLensView.animate().cancel()
        if (BvTheme.reduceMotion) {
            liquidLensAlphaAnim?.cancel()
            for (h in itemHolders) {
                h.icon.scaleX = 1f
                h.icon.scaleY = 1f
            }
            themeIcon.scaleX = 1f
            themeIcon.scaleY = 1f
            liquidLensView.alpha = 0f
            liquidLensView.scaleX = 1f
            liquidLensView.scaleY = 1f
            liquidLensView.visibility = GONE
        } else {
            for (h in itemHolders) {
                h.icon.animate().scaleX(1f).scaleY(1f).setDuration(BvTheme.Motion.PANEL_MS).start()
            }
            themeIcon.animate().scaleX(1f).scaleY(1f).setDuration(BvTheme.Motion.PANEL_MS).start()
            animateLensAlpha(0f, BvTheme.Motion.PANEL_MS) {
                if (token == scrubSessionToken) {
                    liquidLensView.visibility = GONE
                    liquidLensView.scaleX = 1f
                    liquidLensView.scaleY = 1f
                }
            }
            liquidLensView.animate()
                .scaleX(0.84f)
                .scaleY(0.84f)
                .setDuration(BvTheme.Motion.PANEL_MS)
                .start()
        }

        rebuildDockContentLayout(horizontal = false, wideHorizontal = true, animatedFastFade = false)
        if (!BvTheme.reduceMotion && isEdgeHidden) {
            container.alpha = 1f
            edgePeekBar.alpha = 0f
            updateEdgeHiddenVisuals(animated = true)
        }
        dragDelegate?.onDockQuickScrubEnded(this)
    }

    // -------------------------------------------------------------------------
    // Touch Dispatch (Drag, Edge-Hidden Quick-Scrub, Swipes, Edge Tap)
    // -------------------------------------------------------------------------

    private fun cancelPendingLongPress() {
        longPressRunnable?.let { mainHandler.removeCallbacks(it) }
        longPressRunnable = null
    }

    private fun isTouchInsideNavButton(ev: MotionEvent): Boolean {
        val tx = ev.x.toInt()
        val ty = ev.y.toInt()
        for (holder in itemHolders) {
            if (holder.root.visibility != VISIBLE) continue
            tmpHitRect.set(0, 0, holder.root.width, holder.root.height)
            offsetDescendantRectToMyCoords(holder.root, tmpHitRect)
            if (tmpHitRect.contains(tx, ty)) return true
        }
        if (themeWrapper.visibility == VISIBLE) {
            tmpHitRect.set(0, 0, themeWrapper.width, themeWrapper.height)
            offsetDescendantRectToMyCoords(themeWrapper, tmpHitRect)
            if (tmpHitRect.contains(tx, ty)) return true
        }
        return false
    }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                if (isScrubbing) {
                    endQuickScrubSession(cancelled = true)
                }
                pendingModeGesture = 0
                downRawX = ev.rawX
                downRawY = ev.rawY
                cancelPendingLongPress()
                val canDragExpanded = !isEdgeHidden && !isScrubbing && (isCapsuleMode || !isTouchInsideNavButton(ev))
                if ((isEdgeHidden && !appliedHorizontal) || canDragExpanded) {
                    // iOS exact timings: 0.22s edge quick-scrub, 0.28s drag (both capsule & blank area)
                    val delayMs = if (isEdgeHidden) 220L else 280L
                    val capturedRawX = downRawX
                    val capturedRawY = downRawY
                    val task = Runnable {
                        performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
                        if (isEdgeHidden) {
                            pendingModeGesture = 3
                            beginQuickScrubSession(capturedRawY)
                        } else {
                            pendingModeGesture = 2
                            dragDelegate?.onDockDragStarted(dockEdge, dockAlign, capturedRawX, capturedRawY)
                        }
                        parent?.requestDisallowInterceptTouchEvent(true)
                        val cancelChild = MotionEvent.obtain(
                            ev.downTime,
                            SystemClock.uptimeMillis(),
                            MotionEvent.ACTION_CANCEL,
                            ev.x,
                            ev.y,
                            0,
                        )
                        super.dispatchTouchEvent(cancelChild)
                        cancelChild.recycle()
                    }
                    longPressRunnable = task
                    mainHandler.postDelayed(task, delayMs)
                }
                super.dispatchTouchEvent(ev)
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                if (pendingModeGesture == 2) {
                    dragDelegate?.onDockDragMoved(ev.rawX, ev.rawY)
                    return true
                }
                if (pendingModeGesture == 3) {
                    updateQuickScrubSession(ev.rawX, ev.rawY)
                    return true
                }
                val dx = ev.rawX - downRawX
                val dy = ev.rawY - downRawY
                // iOS allowableMovement = 14pt
                val moveAllowance = BvTheme.dpF(14f)
                if (abs(dx) > moveAllowance || abs(dy) > moveAllowance) {
                    cancelPendingLongPress()
                }
                if (pendingModeGesture == 0 && (abs(dx) > touchSlop * 1.4f || abs(dy) > touchSlop * 1.4f)) {
                    pendingModeGesture = 1
                    parent?.requestDisallowInterceptTouchEvent(true)
                    val cancelChild = MotionEvent.obtain(
                        ev.downTime,
                        SystemClock.uptimeMillis(),
                        MotionEvent.ACTION_CANCEL,
                        ev.x,
                        ev.y,
                        0,
                    )
                    super.dispatchTouchEvent(cancelChild)
                    cancelChild.recycle()
                    return true
                }
                if (pendingModeGesture == 1) return true
                return super.dispatchTouchEvent(ev)
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                cancelPendingLongPress()
                val dx = ev.rawX - downRawX
                val dy = ev.rawY - downRawY
                val cancelled = ev.actionMasked == MotionEvent.ACTION_CANCEL
                when (pendingModeGesture) {
                    2 -> {
                        dragDelegate?.onDockDragEnded(cancelled)
                        pendingModeGesture = 0
                        return true
                    }
                    3 -> {
                        endQuickScrubSession(cancelled)
                        pendingModeGesture = 0
                        return true
                    }
                    1 -> {
                        pendingModeGesture = 0
                        if (!cancelled) handleDockSwipe(dx, dy)
                        return true
                    }
                    else -> {
                        pendingModeGesture = 0
                        if (isEdgeHidden && !cancelled) {
                            setEdgeHidden(false)
                            return true
                        }
                        return super.dispatchTouchEvent(ev)
                    }
                }
            }
        }
        return super.dispatchTouchEvent(ev)
    }

    override fun onInterceptTouchEvent(ev: MotionEvent): Boolean = pendingModeGesture != 0

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean = true

    /**
     * Exact 1:1 iOS `BNDockView.handleCapsuleSwipe:`:
     * - Horizontal Dock: Right = Capsule, Left = Expanded (vertical swipe disabled)
     * - Vertical Rail:
     *   - Down = Capsule, Up = exit Capsule
     *   - Outward = Expanded(88dp) -> Collapsed(60dp) -> Edge-Hidden (or Capsule -> Edge-Hidden)
     *   - Inward = Edge-Hidden -> Restore, or Collapsed(60dp) -> Expanded(88dp)
     */
    private fun handleDockSwipe(dx: Float, dy: Float) {
        val thresholdX = BvTheme.dpF(26f)
        val thresholdY = BvTheme.dpF(22f)

        if (appliedHorizontal) {
            if (abs(dx) >= thresholdX && abs(dx) > abs(dy) * 1.1f) {
                val wantCapsule = dx > 0f
                if (wantCapsule != isCapsuleMode) {
                    setCapsuleMode(wantCapsule)
                }
            }
            return
        }

        if (abs(dy) >= thresholdY && abs(dy) > abs(dx) * 1.1f) {
            if (isEdgeHidden) return
            val wantCapsule = dy > 0f
            if (wantCapsule != isCapsuleMode) {
                setCapsuleMode(wantCapsule)
            }
            return
        }

        if (abs(dx) >= thresholdX && abs(dx) > abs(dy)) {
            val rightRail = resolvedEdge == DockEdge.RIGHT
            val isInward = (rightRail && dx < 0f) || (!rightRail && dx > 0f)
            if (isInward) {
                if (isEdgeHidden) {
                    setEdgeHidden(false)
                } else if (!isCapsuleMode && !isExpanded) {
                    setExpanded(true)
                }
            } else {
                if (!isEdgeHidden && !isCapsuleMode && isExpanded) {
                    setExpanded(false)
                } else if (!isEdgeHidden) {
                    setEdgeHidden(true)
                }
            }
        }
    }
}
