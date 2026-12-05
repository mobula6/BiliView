package com.dsh.bilinative.ui.personal

import android.content.Context
import android.graphics.Color
import android.graphics.Outline
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.text.TextUtils
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.ViewOutlineProvider
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import com.dsh.bilinative.R
import com.dsh.bilinative.core.VideoCardItem
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvComponents
import kotlin.math.abs

class PersonalVideoRow(context: Context) : FrameLayout(context) {

    private val cardWrapper = FrameLayout(context)
    private val cardView = LinearLayout(context)
    private val selectionRingOverlay = View(context)

    private val coverFrame = FrameLayout(context)
    private val coverView = ImageView(context)
    private val durationBadge = TextView(context)

    private val textCol = LinearLayout(context)
    private val titleView = TextView(context)
    private val metaView = TextView(context)
    private val progressRow = LinearLayout(context)
    private val progressTrack = FrameLayout(context)
    private val progressFill = View(context)
    private val progressLabel = TextView(context)
    private val completedBadge = TextView(context)

    private val trailingGroup = LinearLayout(context)
    private val trailingView = TextView(context)
    private val primaryBtn = TextView(context)
    private val removeHit = FrameLayout(context)
    private val removeCircle = FrameLayout(context)
    private val removeIcon = ImageView(context)
    private val checkCircle = FrameLayout(context)
    private val checkIcon = ImageView(context)

    private var lastFraction: Float = 0f
    private var isEditing = false
    private var isItemSelected = false
    private var lastCoverUrl = ""
    private var longPressAction: (() -> Unit)? = null
    private val longPressHandler = Handler(Looper.getMainLooper())
    private var longPressTriggered = false
    private var downX = 0f
    private var downY = 0f
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
    private val longPressRunnable = Runnable {
        val action = longPressAction ?: return@Runnable
        longPressTriggered = true
        performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
        playLongPressPulse()
        action()
    }

    init {
        setBackgroundColor(Color.TRANSPARENT)
        layoutParams = ViewGroup.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
        )

        cardView.orientation = LinearLayout.HORIZONTAL
        cardView.gravity = Gravity.CENTER_VERTICAL
        cardView.minimumHeight = BvTheme.dp(106)
        cardView.setPadding(BvTheme.dp(12), BvTheme.dp(12), BvTheme.dp(14), BvTheme.dp(12))

        // 145x82dp 16:9 cover with r=10dp + bottom-right 17dp MediaScrim duration pill
        coverFrame.layoutParams = LinearLayout.LayoutParams(BvTheme.dp(145), BvTheme.dp(82)).apply {
            marginEnd = BvTheme.dp(14)
        }
        coverView.scaleType = ImageView.ScaleType.CENTER_CROP
        clipRounded(coverView, BvTheme.Radius.COVER)
        coverFrame.addView(coverView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        durationBadge.apply {
            gravity = Gravity.CENTER
            minHeight = BvTheme.dp(17)
            setPadding(BvTheme.dp(5), BvTheme.dp(1), BvTheme.dp(5), BvTheme.dp(1))
        }
        coverFrame.addView(durationBadge, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            gravity = Gravity.BOTTOM or Gravity.END
            marginEnd = BvTheme.dp(5)
            bottomMargin = BvTheme.dp(5)
        })
        cardView.addView(coverFrame)

        // Middle column: CardTitle + Meta + 4dp progress/completed row
        textCol.orientation = LinearLayout.VERTICAL
        textCol.gravity = Gravity.CENTER_VERTICAL
        titleView.apply {
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
        }
        textCol.addView(titleView, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        metaView.apply {
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        textCol.addView(metaView, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(5)
        })

        progressRow.orientation = LinearLayout.HORIZONTAL
        progressRow.gravity = Gravity.CENTER_VERTICAL
        progressRow.visibility = View.GONE
        progressTrack.addView(progressFill, LayoutParams(0, BvTheme.dp(4)))
        progressRow.addView(progressTrack, LinearLayout.LayoutParams(0, BvTheme.dp(4), 1f))
        progressLabel.apply {
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        progressRow.addView(progressLabel, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            marginStart = BvTheme.dp(8)
        })
        completedBadge.apply {
            text = "✓ 已看完"
            gravity = Gravity.CENTER
            minWidth = BvTheme.dp(62)
            minHeight = BvTheme.dp(18)
            setPadding(BvTheme.dp(7), 0, BvTheme.dp(7), 0)
            visibility = View.GONE
        }
        progressRow.addView(completedBadge, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(18)).apply {
            marginStart = BvTheme.dp(8)
        })
        textCol.addView(progressRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(7)
        })
        cardView.addView(textCol, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))

        // Trailing: optional label + ▶ 播放 pill + 36dp ControlFill trash + 24dp check badge
        trailingGroup.orientation = LinearLayout.HORIZONTAL
        trailingGroup.gravity = Gravity.CENTER_VERTICAL
        trailingView.maxLines = 1
        trailingView.visibility = View.GONE
        trailingGroup.addView(trailingView, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            marginEnd = BvTheme.dp(8)
        })

        primaryBtn.apply {
            gravity = Gravity.CENTER
            minWidth = BvTheme.dp(80)
            minHeight = BvTheme.dp(32)
            setPadding(BvTheme.dp(12), 0, BvTheme.dp(12), 0)
            visibility = View.GONE
            BvComponents.applyPressFeedback(this)
        }
        trailingGroup.addView(primaryBtn, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(32)).apply {
            marginEnd = BvTheme.dp(6)
        })

        removeIcon.setImageResource(R.drawable.ic_trash_16)
        removeCircle.addView(removeIcon, LayoutParams(BvTheme.dp(16), BvTheme.dp(16), Gravity.CENTER))
        removeHit.addView(removeCircle, LayoutParams(BvTheme.dp(36), BvTheme.dp(36), Gravity.CENTER))
        removeHit.contentDescription = "删除"
        removeHit.visibility = View.GONE
        BvComponents.applyPressFeedback(removeHit)
        trailingGroup.addView(removeHit, LinearLayout.LayoutParams(BvTheme.dp(44), BvTheme.dp(44)))

        checkIcon.setImageResource(R.drawable.ic_check_16)
        checkCircle.addView(checkIcon, LayoutParams(BvTheme.dp(14), BvTheme.dp(14), Gravity.CENTER))
        checkCircle.visibility = View.GONE
        trailingGroup.addView(checkCircle, LinearLayout.LayoutParams(BvTheme.dp(24), BvTheme.dp(24)).apply {
            marginStart = BvTheme.dp(8)
        })

        cardView.addView(trailingGroup, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            marginStart = BvTheme.dp(10)
        })

        cardWrapper.addView(cardView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        selectionRingOverlay.isClickable = false
        selectionRingOverlay.isFocusable = false
        selectionRingOverlay.visibility = View.GONE
        cardWrapper.addView(selectionRingOverlay, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        addView(cardWrapper, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(4)
            bottomMargin = BvTheme.dp(4)
        })

        progressTrack.addOnLayoutChangeListener { _, left, _, right, _, _, _, _, _ ->
            val width = (right - left).coerceAtLeast(0)
            val target = (width * lastFraction).toInt().coerceIn(0, width)
            val lp = progressFill.layoutParams
            if (lp.width != target) {
                lp.width = target
                progressFill.layoutParams = lp
            }
        }

        BvComponents.applyPressFeedback(cardWrapper)
        applyTheme()
    }

    private fun playLongPressPulse() {
        if (BvTheme.reduceMotion || !isAttachedToWindow) return
        cardWrapper.animate().cancel()
        cardWrapper.scaleX = 0.965f
        cardWrapper.scaleY = 0.965f
        cardWrapper.animate()
            .scaleX(1f)
            .scaleY(1f)
            .setDuration(BvTheme.Motion.RELEASE_MS)
            .setInterpolator(PathInterpolator(0.22f, 1f, 0.36f, 1f))
            .start()
    }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                longPressTriggered = false
                downX = ev.x
                downY = ev.y
                if (longPressAction != null && !isEditing) {
                    longPressHandler.postDelayed(longPressRunnable, 450L)
                }
            }
            MotionEvent.ACTION_MOVE -> {
                if (abs(ev.x - downX) > touchSlop || abs(ev.y - downY) > touchSlop) {
                    longPressHandler.removeCallbacks(longPressRunnable)
                }
            }
            MotionEvent.ACTION_UP -> {
                longPressHandler.removeCallbacks(longPressRunnable)
                if (longPressTriggered) {
                    longPressTriggered = false
                    val cancel = MotionEvent.obtain(ev).apply { action = MotionEvent.ACTION_CANCEL }
                    super.dispatchTouchEvent(cancel)
                    cancel.recycle()
                    return true
                }
            }
            MotionEvent.ACTION_CANCEL -> {
                longPressHandler.removeCallbacks(longPressRunnable)
                longPressTriggered = false
            }
        }
        return super.dispatchTouchEvent(ev)
    }

    fun bind(
        video: VideoCardItem,
        metaText: String,
        progressSeconds: Long,
        durationSeconds: Long,
        showProgress: Boolean,
        completed: Boolean = false,
        trailingText: String = "",
        primaryActionTitle: String = "",
        editing: Boolean = false,
        selected: Boolean = false,
        onRowClick: () -> Unit,
        onPrimaryAction: (() -> Unit)? = null,
        onRemove: (() -> Unit)? = null,
        onLongPress: (() -> Unit)? = null,
    ) {
        isEditing = editing
        isItemSelected = selected
        longPressAction = onLongPress

        if (video.coverUrl != lastCoverUrl) {
            lastCoverUrl = video.coverUrl
            BvImageLoader.loadCover(coverView, video.coverUrl, BvTheme.dp(145), BvTheme.dp(82), 0f)
        }
        durationBadge.text = video.durationText
        durationBadge.visibility = if (video.durationText.isNotEmpty()) View.VISIBLE else View.GONE
        titleView.text = video.title
        metaView.text = metaText

        val effectiveCompleted = completed || (progressSeconds == -1L && showProgress)
        if (effectiveCompleted) {
            progressRow.visibility = View.VISIBLE
            lastFraction = 1f
            progressLabel.visibility = View.GONE
            completedBadge.visibility = View.VISIBLE
            val w = progressTrack.width
            if (w > 0) {
                progressFill.layoutParams = progressFill.layoutParams.apply { width = w }
            }
        } else if (showProgress && durationSeconds > 0 && progressSeconds > 0) {
            progressRow.visibility = View.VISIBLE
            lastFraction = (progressSeconds.toFloat() / durationSeconds.toFloat()).coerceIn(0f, 1f)
            progressLabel.visibility = View.VISIBLE
            progressLabel.text = "${formatSeconds(progressSeconds)} / ${formatSeconds(durationSeconds)}"
            completedBadge.visibility = View.GONE
            val w = progressTrack.width
            if (w > 0) {
                progressFill.layoutParams = progressFill.layoutParams.apply {
                    width = (w * lastFraction).toInt().coerceIn(0, w)
                }
            }
        } else {
            progressRow.visibility = View.GONE
            lastFraction = 0f
            completedBadge.visibility = View.GONE
        }

        trailingView.text = trailingText
        trailingView.visibility = if (trailingText.isNotEmpty() && !editing) View.VISIBLE else View.GONE

        if (primaryActionTitle.isNotEmpty() && onPrimaryAction != null && !editing) {
            primaryBtn.visibility = View.VISIBLE
            primaryBtn.text = primaryActionTitle
            primaryBtn.setOnClickListener { onPrimaryAction() }
        } else {
            primaryBtn.visibility = View.GONE
            primaryBtn.setOnClickListener(null)
        }

        if (onRemove != null && !editing) {
            removeHit.visibility = View.VISIBLE
            removeHit.setOnClickListener { onRemove() }
        } else {
            removeHit.visibility = View.GONE
            removeHit.setOnClickListener(null)
        }

        setEditingSelection(editing = editing, selected = selected, animated = false)
        cardWrapper.setOnClickListener { onRowClick() }
    }

    fun setEditingSelection(editing: Boolean, selected: Boolean, animated: Boolean = true) {
        val editingChanged = isEditing != editing
        val selectedChanged = isItemSelected != selected
        isEditing = editing
        isItemSelected = selected
        if (editing) {
            primaryBtn.visibility = View.GONE
            removeHit.visibility = View.GONE
            trailingView.visibility = View.GONE
        }
        updateSelectionVisuals()
        val spring = PathInterpolator(0.22f, 1f, 0.36f, 1f)
        if (!animated || BvTheme.reduceMotion || !isAttachedToWindow || (!editingChanged && !selectedChanged)) {
            checkCircle.animate().cancel()
            selectionRingOverlay.animate().cancel()
            checkCircle.visibility = if (editing) View.VISIBLE else View.GONE
            checkCircle.alpha = if (editing) 1f else 0f
            checkCircle.scaleX = 1f
            checkCircle.scaleY = 1f
            checkIcon.scaleX = 1f
            checkIcon.scaleY = 1f
            selectionRingOverlay.visibility = if (editing && selected) View.VISIBLE else View.GONE
            selectionRingOverlay.alpha = if (editing && selected) 1f else 0f
            return
        }
        if (editing) {
            if (checkCircle.visibility != View.VISIBLE) {
                checkCircle.visibility = View.VISIBLE
                checkCircle.alpha = 0f
                checkCircle.scaleX = 0.72f
                checkCircle.scaleY = 0.72f
            }
            checkCircle.animate().alpha(1f).scaleX(1f).scaleY(1f).setDuration(BvTheme.Motion.RELEASE_MS).setInterpolator(spring).start()
            if (selected) {
                if (selectedChanged) {
                    checkIcon.scaleX = 0.6f
                    checkIcon.scaleY = 0.6f
                    checkIcon.animate().scaleX(1f).scaleY(1f).setDuration(BvTheme.Motion.RELEASE_MS).setInterpolator(spring).start()
                }
                if (selectionRingOverlay.visibility != View.VISIBLE) {
                    selectionRingOverlay.visibility = View.VISIBLE
                    selectionRingOverlay.alpha = 0f
                }
                selectionRingOverlay.animate().alpha(1f).setDuration(BvTheme.Motion.RELEASE_MS).start()
            } else if (selectionRingOverlay.visibility == View.VISIBLE) {
                selectionRingOverlay.animate().alpha(0f).setDuration(BvTheme.Motion.PRESS_MS).withEndAction {
                    if (!isEditing || !isItemSelected) selectionRingOverlay.visibility = View.GONE
                }.start()
            }
        } else {
            if (checkCircle.visibility == View.VISIBLE) {
                checkCircle.animate().alpha(0f).scaleX(0.75f).scaleY(0.75f).setDuration(BvTheme.Motion.PRESS_MS).withEndAction {
                    if (!isEditing) checkCircle.visibility = View.GONE
                }.start()
            }
            if (selectionRingOverlay.visibility == View.VISIBLE) {
                selectionRingOverlay.animate().alpha(0f).setDuration(BvTheme.Motion.PRESS_MS).withEndAction {
                    if (!isEditing || !isItemSelected) selectionRingOverlay.visibility = View.GONE
                }.start()
            }
        }
    }

    fun applyTheme() {
        BvComponents.styleSurfaceCard(cardView, radiusDp = BvTheme.Radius.PANEL, useTranslucentWhenWallpaper = true)
        coverView.setBackgroundColor(BvTheme.color(ColorRole.Skeleton))
        durationBadge.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(BvTheme.Radius.MICRO)
            setColor(BvTheme.color(ColorRole.MediaScrim))
        }
        BvTheme.applyText(durationBadge, TextRole.Micro, ColorRole.OnMedia, monospacedDigits = true)
        BvTheme.applyText(titleView, TextRole.CardTitle, ColorRole.TextPrimary)
        BvTheme.applyText(metaView, TextRole.Meta, ColorRole.TextSecondary)
        progressTrack.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(2f)
            setColor(BvTheme.color(ColorRole.ControlFill))
        }
        progressFill.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(2f)
            setColor(BvTheme.color(ColorRole.Accent))
        }
        BvTheme.applyText(progressLabel, TextRole.Micro, ColorRole.AccentText, monospacedDigits = true)
        completedBadge.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(BvTheme.Radius.BADGE)
            setColor(BvTheme.color(ColorRole.AccentSoft))
        }
        BvTheme.applyText(completedBadge, TextRole.Badge, ColorRole.AccentText)
        BvTheme.applyText(trailingView, TextRole.Micro, ColorRole.TextSecondary, monospacedDigits = true)

        primaryBtn.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(16f)
            setColor(BvTheme.color(ColorRole.AccentSoft))
        }
        BvTheme.applyText(primaryBtn, TextRole.Button, ColorRole.AccentText)

        removeCircle.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(BvTheme.color(ColorRole.ControlFill))
        }
        removeIcon.setColorFilter(BvTheme.color(ColorRole.TextSecondary))
        updateSelectionVisuals()
    }

    private fun updateSelectionVisuals() {
        if (isEditing && isItemSelected) {
            selectionRingOverlay.visibility = View.VISIBLE
            selectionRingOverlay.background = GradientDrawable().apply {
                cornerRadius = BvTheme.dpF(BvTheme.Radius.PANEL)
                setColor(Color.TRANSPARENT)
                setStroke(BvTheme.dp(2), BvTheme.color(ColorRole.Accent))
            }
        } else {
            selectionRingOverlay.visibility = View.GONE
        }

        if (isEditing) {
            checkCircle.background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                if (isItemSelected) {
                    setColor(BvTheme.color(ColorRole.Accent))
                } else {
                    setColor(Color.TRANSPARENT)
                    setStroke(BvTheme.dpF(1.5f).toInt().coerceAtLeast(1), BvTheme.color(ColorRole.TextTertiary))
                }
            }
            checkIcon.visibility = if (isItemSelected) View.VISIBLE else View.GONE
            checkIcon.setColorFilter(BvTheme.color(ColorRole.OnAccent))
        }
    }

    private fun clipRounded(view: View, radiusDp: Float) {
        view.clipToOutline = true
        view.outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(v: View, outline: Outline) {
                outline.setRoundRect(0, 0, v.width, v.height, BvTheme.dpF(radiusDp))
            }
        }
    }

    private fun formatSeconds(seconds: Long): String {
        val total = seconds.coerceAtLeast(0L)
        val hours = total / 3600L
        val mins = (total % 3600L) / 60L
        val secs = total % 60L
        return if (hours > 0) {
            String.format("%d:%02d:%02d", hours, mins, secs)
        } else {
            String.format("%02d:%02d", mins, secs)
        }
    }
}
