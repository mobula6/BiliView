package com.dsh.bilinative.ui.common

import android.content.Context
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.graphics.ColorUtils
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.LinearSnapHelper
import androidx.recyclerview.widget.RecyclerView
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import kotlin.math.abs

/**
 * Inline dual-column (hour 00-23, minute 00-59) snap wheel picker for tablet settings cards:
 * - Centered highlight pill (`ControlFill`) + monospaced `:` separator
 * - Smooth `LinearSnapHelper` snapping with tap-to-center support
 * - Top & bottom fade scrims blending into card `Surface`
 * - Disallows parent `ScrollView` intercept while dragging a wheel column
 */
class BvInlineTimeWheelView(context: Context) : FrameLayout(context) {

    companion object {
        const val WHEEL_HEIGHT_DP = 156
        private const val ITEM_HEIGHT_DP = 36
        private const val PAD_VERTICAL_DP = 60 // (156 - 36) / 2
    }

    var onTimeChanged: ((hour: Int, minute: Int) -> Unit)? = null

    val isUserScrolling: Boolean
        get() = hourColumn.isInteracting || minuteColumn.isInteracting

    private val highlightBand = View(context)
    private val colonLabel = TextView(context)
    private val topFade = View(context)
    private val bottomFade = View(context)

    private val hourColumn: WheelColumn
    private val minuteColumn: WheelColumn

    private var selectedHour = 22
    private var selectedMinute = 0
    private var suppressCallback = false

    init {
        minimumHeight = BvTheme.dp(WHEEL_HEIGHT_DP)

        val itemH = BvTheme.dp(ITEM_HEIGHT_DP)
        addView(
            highlightBand,
            LayoutParams(LayoutParams.MATCH_PARENT, itemH, Gravity.CENTER).apply {
                marginStart = BvTheme.dp(20)
                marginEnd = BvTheme.dp(20)
            },
        )

        val colsRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(24), 0, BvTheme.dp(24), 0)
        }

        hourColumn = WheelColumn(
            count = 24,
            suffix = " 时",
            onValueSnapped = { h ->
                if (selectedHour != h) {
                    selectedHour = h
                    if (!suppressCallback) onTimeChanged?.invoke(selectedHour, selectedMinute)
                }
            },
        )
        minuteColumn = WheelColumn(
            count = 60,
            suffix = " 分",
            onValueSnapped = { m ->
                if (selectedMinute != m) {
                    selectedMinute = m
                    if (!suppressCallback) onTimeChanged?.invoke(selectedHour, selectedMinute)
                }
            },
        )

        colsRow.addView(hourColumn.recycler, LinearLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, 1f))
        colonLabel.apply {
            text = ":"
            gravity = Gravity.CENTER
        }
        colsRow.addView(colonLabel, LinearLayout.LayoutParams(BvTheme.dp(20), LayoutParams.WRAP_CONTENT))
        colsRow.addView(minuteColumn.recycler, LinearLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, 1f))

        addView(colsRow, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        val fadeH = BvTheme.dp(44)
        topFade.isClickable = false
        bottomFade.isClickable = false
        addView(topFade, LayoutParams(LayoutParams.MATCH_PARENT, fadeH, Gravity.TOP))
        addView(bottomFade, LayoutParams(LayoutParams.MATCH_PARENT, fadeH, Gravity.BOTTOM))

        applyTheme()
        setTime(selectedHour, selectedMinute)
    }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> parent?.requestDisallowInterceptTouchEvent(true)
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> parent?.requestDisallowInterceptTouchEvent(false)
        }
        return super.dispatchTouchEvent(ev)
    }

    fun setTime(hour: Int, minute: Int) {
        val h = hour.coerceIn(0, 23)
        val m = minute.coerceIn(0, 59)
        selectedHour = h
        selectedMinute = m
        suppressCallback = true
        hourColumn.scrollToIndex(h)
        minuteColumn.scrollToIndex(m)
        suppressCallback = false
    }

    fun applyTheme() {
        highlightBand.background = BvComponents.roundedBg(ColorRole.ControlFill, 10f)
        BvTheme.applyText(colonLabel, TextRole.SectionTitle, ColorRole.TextSecondary, monospacedDigits = true)

        val surface = BvTheme.color(ColorRole.Surface)
        val transparentSurface = ColorUtils.setAlphaComponent(surface, 0)
        topFade.background = GradientDrawable(
            GradientDrawable.Orientation.TOP_BOTTOM,
            intArrayOf(surface, transparentSurface),
        )
        bottomFade.background = GradientDrawable(
            GradientDrawable.Orientation.BOTTOM_TOP,
            intArrayOf(surface, transparentSurface),
        )
        hourColumn.applyTheme()
        minuteColumn.applyTheme()
    }

    private inner class WheelColumn(
        private val count: Int,
        private val suffix: String,
        private val onValueSnapped: (Int) -> Unit,
    ) {
        private val itemH = BvTheme.dp(ITEM_HEIGHT_DP)
        private val padV = BvTheme.dp(PAD_VERTICAL_DP)
        private val lm = LinearLayoutManager(context, LinearLayoutManager.VERTICAL, false)
        private val snapHelper = LinearSnapHelper()
        private var currentIndex = 0
        private var draggingOrSettling = false
        val isInteracting: Boolean get() = draggingOrSettling

        private val adapter = object : RecyclerView.Adapter<WheelHolder>() {
            override fun getItemCount(): Int = count

            override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): WheelHolder {
                val tv = TextView(parent.context).apply {
                    gravity = Gravity.CENTER
                    maxLines = 1
                    layoutParams = RecyclerView.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, itemH)
                }
                return WheelHolder(tv)
            }

            override fun onBindViewHolder(holder: WheelHolder, position: Int) {
                holder.label.text = String.format("%02d%s", position, suffix)
                styleCell(holder.label, position == currentIndex)
                holder.label.setOnClickListener {
                    val pos = holder.bindingAdapterPosition
                    if (pos in 0 until count) {
                        smoothCenterTo(pos, notify = true)
                    }
                }
            }
        }

        val recycler: RecyclerView = RecyclerView(context).apply {
            layoutManager = this@WheelColumn.lm
            adapter = this@WheelColumn.adapter
            clipToPadding = false
            setPadding(0, padV, 0, padV)
            overScrollMode = View.OVER_SCROLL_NEVER
            isVerticalScrollBarEnabled = false
            itemAnimator = null
            snapHelper.attachToRecyclerView(this)
            addOnScrollListener(object : RecyclerView.OnScrollListener() {
                override fun onScrolled(rv: RecyclerView, dx: Int, dy: Int) {
                    updateCenteredIndex(notify = draggingOrSettling)
                }

                override fun onScrollStateChanged(rv: RecyclerView, newState: Int) {
                    when (newState) {
                        RecyclerView.SCROLL_STATE_DRAGGING,
                        RecyclerView.SCROLL_STATE_SETTLING -> draggingOrSettling = true
                        RecyclerView.SCROLL_STATE_IDLE -> {
                            draggingOrSettling = false
                            updateCenteredIndex(notify = true)
                        }
                    }
                }
            })
        }

        fun scrollToIndex(index: Int) {
            currentIndex = index.coerceIn(0, count - 1)
            lm.scrollToPositionWithOffset(currentIndex, 0)
            refreshVisibleCells()
        }

        fun smoothCenterTo(index: Int, notify: Boolean) {
            val clamped = index.coerceIn(0, count - 1)
            if (clamped != currentIndex) {
                currentIndex = clamped
                refreshVisibleCells()
                if (notify) onValueSnapped(clamped)
            }
            val view = lm.findViewByPosition(clamped)
            if (view != null) {
                val dist = snapHelper.calculateDistanceToFinalSnap(lm, view)
                if (dist != null && (dist[0] != 0 || dist[1] != 0)) {
                    recycler.smoothScrollBy(dist[0], dist[1])
                }
            } else {
                recycler.smoothScrollToPosition(clamped)
            }
        }

        fun applyTheme() {
            refreshVisibleCells()
        }

        private fun updateCenteredIndex(notify: Boolean) {
            val snapView = snapHelper.findSnapView(lm) ?: return
            val pos = lm.getPosition(snapView)
            if (pos in 0 until count && pos != currentIndex) {
                currentIndex = pos
                refreshVisibleCells()
                if (notify) onValueSnapped(pos)
            }
        }

        private fun refreshVisibleCells() {
            for (i in 0 until recycler.childCount) {
                val child = recycler.getChildAt(i) as? TextView ?: continue
                val pos = recycler.getChildAdapterPosition(child)
                styleCell(child, pos == currentIndex)
            }
        }

        private fun styleCell(tv: TextView, selected: Boolean) {
            BvTheme.applyText(
                tv,
                if (selected) TextRole.SectionTitle else TextRole.SettingTitle,
                if (selected) ColorRole.TextPrimary else ColorRole.TextTertiary,
                monospacedDigits = true,
            )
            tv.typeface = if (selected) BvTheme.semiboldTypeface() else Typeface.DEFAULT
            tv.alpha = if (selected) 1f else 0.56f
        }
    }

    private class WheelHolder(val label: TextView) : RecyclerView.ViewHolder(label)
}
