package com.dsh.bilinative.ui.player

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.GradientDrawable
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.text.TextUtils
import android.view.GestureDetector
import android.view.Gravity
import android.view.MotionEvent
import android.view.SurfaceView
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.WindowManager
import android.view.animation.DecelerateInterpolator
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import com.dsh.bilinative.ui.common.BvLoadingSpinnerView
import android.widget.ScrollView
import android.widget.TextView
import androidx.core.graphics.ColorUtils
import androidx.core.view.OneShotPreDrawListener
import androidx.media3.common.Player
import com.dsh.bilinative.R
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.PlayerSnapshot
import com.dsh.bilinative.core.SubtitleTrackInfo
import com.dsh.bilinative.core.VideoPart
import com.dsh.bilinative.core.VideoshotData
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvGlassPopupSurface
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvBatteryView
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.BvSwitchView
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.roundToInt

/**
 * Full-featured BiliView PlayerView:
 * - Single SurfaceView + 60fps DanmakuView + SubtitleView
 * - Double-layer top/bottom controls + 136dp centered quality/speed menus
 * - Complete gesture state machine (tap, double-tap, 2x long-press, horizontal videoshot seek,
 *   left vertical brightness, right vertical volume, two-finger pinch fullscreen)
 */
@SuppressLint("ClickableViewAccessibility")
class PlayerView(
    context: Context,
    private val controller: BvPlayerController,
    private val onBackClick: () -> Unit,
    private val onToggleFullscreen: (Boolean) -> Unit,
    private val onToggleFullscreenComments: () -> Unit = {},
) : FrameLayout(context) {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager

    private val videoContainer = AspectRatioVideoContainer(context)
    private val surfaceView = SurfaceView(context)
    private val posterView = ImageView(context)
    val danmakuView = DanmakuView(context, controller.danmakuHandle)
    val subtitleView = SubtitleView(context)
    private val miniProgressView = BvMiniProgressView(context)

    // Overlays
    private val controlsLayer = FrameLayout(context)
    private val topScrim = View(context)
    private val bottomScrim = View(context)
    private val topBar = LinearLayout(context)
    private val backBtn = BvComponents.createIconView(context, R.drawable.ic_chevron_left_22, 22, ColorRole.OnMedia)
    private val titleView = TextView(context)
    private val statusBox = LinearLayout(context)
    private val statusClockView = TextView(context)
    private val statusBatteryView = BvBatteryView(context, onMedia = true)
    private val moreBtn = BvComponents.createIconView(context, R.drawable.ic_dots_vertical_18, 20, ColorRole.OnMedia)

    private val fullscreenCommentsBtn = BvComponents.createIconView(context, R.drawable.ic_comment_20, 20, ColorRole.OnMedia)

    private val bottomBar = LinearLayout(context)
    private val scrubRow = LinearLayout(context)
    private val curTimeView = TextView(context)
    private val scrubber = BvScrubberView(context)
    private val totalTimeView = TextView(context)
    private val bottomControlsRow = LinearLayout(context)
    private val playPauseBtn = BvComponents.createIconView(context, R.drawable.ic_play_filled_22, 22, ColorRole.OnMedia)
    private val danmakuToggleBtn = LinearLayout(context)
    private val danmakuToggleIcon = BvComponents.createIconView(context, R.drawable.ic_player_danmaku_on_20, 20, ColorRole.OnMedia)
    private val danmakuToggleLabel = TextView(context)
    private val danmakuSliderBtn = BvComponents.createIconView(context, R.drawable.ic_sliders_20, 18, ColorRole.OnMedia)
    private val partBtn = TextView(context)
    private val subtitleBtn = TextView(context)
    private val speedBtn = TextView(context)
    private val qualityBtn = TextView(context)
    private val fullscreenBtn = BvComponents.createIconView(context, R.drawable.ic_fullscreen_20, 20, ColorRole.OnMedia)

    private val statsHudCard = object : LinearLayout(context) {
        private var dragDownRawX = 0f
        private var dragDownRawY = 0f
        private var startTx = 0f
        private var startTy = 0f
        private var dragging = false
        private val slop = ViewConfiguration.get(context).scaledTouchSlop

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val availW = (this@PlayerView.width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels) - BvTheme.dp(24)
            val maxW = minOf(BvTheme.dp(396), availW.coerceAtLeast(BvTheme.dp(260)))
            val cappedWSpec = if (MeasureSpec.getMode(widthMeasureSpec) != MeasureSpec.UNSPECIFIED) {
                MeasureSpec.makeMeasureSpec(minOf(MeasureSpec.getSize(widthMeasureSpec), maxW), MeasureSpec.AT_MOST)
            } else {
                MeasureSpec.makeMeasureSpec(maxW, MeasureSpec.AT_MOST)
            }
            minimumWidth = minOf(BvTheme.dp(296), maxW)
            super.onMeasure(cappedWSpec, heightMeasureSpec)
        }

        override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    dragDownRawX = ev.rawX
                    dragDownRawY = ev.rawY
                    startTx = translationX
                    startTy = translationY
                    dragging = false
                }
                MotionEvent.ACTION_MOVE -> {
                    if (abs(ev.rawX - dragDownRawX) > slop || abs(ev.rawY - dragDownRawY) > slop) {
                        dragging = true
                        parent?.requestDisallowInterceptTouchEvent(true)
                        return true
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> dragging = false
            }
            return false
        }

        @SuppressLint("ClickableViewAccessibility")
        override fun onTouchEvent(event: MotionEvent): Boolean {
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    dragDownRawX = event.rawX
                    dragDownRawY = event.rawY
                    startTx = translationX
                    startTy = translationY
                    return true
                }
                MotionEvent.ACTION_MOVE -> {
                    val pw = this@PlayerView.width.toFloat()
                    val ph = this@PlayerView.height.toFloat()
                    val cw = width.toFloat()
                    val ch = height.toFloat()
                    val maxX = ((pw - cw) * 0.5f - BvTheme.dpF(8f)).coerceAtLeast(0f)
                    val maxY = ((ph - ch) * 0.5f - BvTheme.dpF(8f)).coerceAtLeast(0f)
                    translationX = (startTx + (event.rawX - dragDownRawX)).coerceIn(-maxX, maxX)
                    translationY = (startTy + (event.rawY - dragDownRawY)).coerceIn(-maxY, maxY)
                    return true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    dragging = false
                    return true
                }
            }
            return super.onTouchEvent(event)
        }
    }
    private val statsHudTitle = TextView(context)
    private val statsHudDivider = View(context)
    private val statsHudText = TextView(context)
    private val statsHudClose = BvComponents.createIconView(context, R.drawable.ic_close_16, 16, ColorRole.PlayerMenuText)
    private var lastStatsRefreshMs = 0L
    private val settingsDrawerBackdrop = FrameLayout(context)
    private var settingsDrawerDismissAnimating = false
    private val settingsDrawerCard = object : BvGlassPopupSurface(context, darkMenuStyle = true, radiusDp = BvTheme.Radius.SURFACE) {
        private var downRawX = 0f
        private var downRawY = 0f
        private var prevRawX = 0f
        private var prevEventMs = 0L
        private var smoothedVx = 0f
        private var dragging = false
        private var lockedOut = false
        private val slop = android.view.ViewConfiguration.get(context).scaledTouchSlop

        override fun onInterceptTouchEvent(ev: android.view.MotionEvent): Boolean {
            if (settingsDrawerDismissAnimating || settingsDrawerBackdrop.visibility != VISIBLE) {
                dragging = false
                return false
            }
            when (ev.actionMasked) {
                android.view.MotionEvent.ACTION_DOWN -> {
                    downRawX = ev.rawX
                    downRawY = ev.rawY
                    prevRawX = ev.rawX
                    prevEventMs = ev.eventTime
                    smoothedVx = 0f
                    dragging = false
                    lockedOut = false
                }
                android.view.MotionEvent.ACTION_MOVE -> {
                    if (lockedOut) return false
                    val dx = ev.rawX - downRawX
                    val dy = ev.rawY - downRawY
                    if (kotlin.math.abs(dy) > slop && kotlin.math.abs(dy) >= kotlin.math.abs(dx)) {
                        lockedOut = true
                        return false
                    }
                    if (dx > slop && dx > kotlin.math.abs(dy) * 1.15f) {
                        dragging = true
                        prevRawX = ev.rawX
                        prevEventMs = ev.eventTime
                        parent?.requestDisallowInterceptTouchEvent(true)
                        return true
                    }
                }
                android.view.MotionEvent.ACTION_UP, android.view.MotionEvent.ACTION_CANCEL -> {
                    dragging = false
                    lockedOut = false
                }
            }
            return false
        }

        override fun onTouchEvent(ev: android.view.MotionEvent): Boolean {
            if (!dragging) return super.onTouchEvent(ev)
            val nowMs = ev.eventTime
            val dtMs = (nowMs - prevEventMs).coerceAtLeast(1L)
            if (ev.actionMasked == android.view.MotionEvent.ACTION_MOVE) {
                val instVx = (ev.rawX - prevRawX) * 1000f / dtMs.toFloat()
                smoothedVx = smoothedVx * 0.5f + instVx * 0.5f
                prevRawX = ev.rawX
                prevEventMs = nowMs

                val tx = (ev.rawX - downRawX).coerceAtLeast(0f)
                translationX = tx
                val w = width.coerceAtLeast(1).toFloat()
                settingsDrawerBackdrop.alpha = (1f - (tx / w) * 0.85f).coerceIn(0.15f, 1f)
            } else if (ev.actionMasked == android.view.MotionEvent.ACTION_UP || ev.actionMasked == android.view.MotionEvent.ACTION_CANCEL) {
                dragging = false
                lockedOut = false
                val w = width.coerceAtLeast(1).toFloat()
                val shouldClose = ev.actionMasked == android.view.MotionEvent.ACTION_UP &&
                    (translationX > w * 0.25f || (smoothedVx > 600f && translationX > slop))
                if (shouldClose) {
                    if (BvTheme.reduceMotion) {
                        dismissSettingsDrawer()
                    } else {
                        settingsDrawerDismissAnimating = true
                        mainHandler.removeCallbacks(settingsGlassRefreshRunnable)
                        settingsDrawerBackdrop.animate().alpha(0f).setDuration(150L).start()
                        animate()
                            .translationX(w + BvTheme.dpF(24f))
                            .alpha(0f)
                            .setDuration(150L)
                            .setInterpolator(PathInterpolator(0.22f, 1f, 0.36f, 1f))
                            .withEndAction {
                                settingsDrawerDismissAnimating = false
                                settingsDrawerBackdrop.visibility = GONE
                                settingsDrawerBackdrop.alpha = 1f
                                alpha = 1f
                                translationX = 0f
                                resetSurfaceCopyFlag()
                                scheduleAutoHide()
                            }
                            .start()
                    }
                } else {
                    settingsDrawerBackdrop.animate().alpha(1f).setDuration(160L).start()
                    animate()
                        .translationX(0f)
                        .setDuration(180L)
                        .setInterpolator(PathInterpolator(0.22f, 1f, 0.36f, 1f))
                        .start()
                }
            }
            return true
        }
    }
    private val settingsDrawerScroll = ScrollView(context)
    private val settingsDrawerContent = LinearLayout(context)

    private val loadingWrap = LinearLayout(context)
    private val loadingSpinner = BvLoadingSpinnerView(context, ColorRole.Accent)
    private val loadingLabel = TextView(context)
    private val errorWrap = LinearLayout(context)
    private val errorLabel = TextView(context)
    private val errorRetryBtn = TextView(context)

    private val speedHudPill = BvSpeedHudView(context)
    private val resumeCapsule = TextView(context)
    private val sideBarTrack = View(context)
    private val sideBarFill = View(context)
    private val sideBarContainer = FrameLayout(context)
    private val seekScrimView = View(context)
    private val seekPreviewWrap = LinearLayout(context)
    private val seekPreviewCard = FrameLayout(context)
    private val seekPreviewImage = ImageView(context)
    private val seekPreviewTime = TextView(context)
    private val popupBackdrop = FrameLayout(context)
    private val popupMenuCard = BvGlassPopupSurface(context, darkMenuStyle = true, radiusDp = BvTheme.Radius.SURFACE).apply {
        enableLiveBlur = true
        setGlassStyle(
            radiusDp = BvTheme.Radius.SURFACE,
            tintRole = ColorRole.PlayerMenuScrim,
            opaqueFallbackRole = ColorRole.PlayerMenuScrimOpaque,
            borderRole = ColorRole.PlayerMenuBorder,
        )
    }
    private val popupMenuScroll = ScrollView(context)
    private val popupMenuList = LinearLayout(context)

    private var videoWidth = 16
    private var videoHeight = 9
    private var videoPixelRatio = 1f
    private var isFullscreen = false
    private var fsCommentsOpen = false
    private var controlsVisible = true
    private var pinchOverlayHidden = false
    private var awaitingInitialVideo = false
    private var hasRenderedFirstFrame = false
    private var pendingLoadingShow = false
    private var collapseProgress = 0f
    var controlsVisibilityListener: ((Boolean) -> Unit)? = null
    private var isScrubbing = false
    private var latestSnapshot: PlayerSnapshot? = null
    private var videoshotData: VideoshotData? = null
    private val spriteCache = HashMap<Int, Bitmap>()
    private var pendingResumeSec = 0L
    private var partsList: List<VideoPart> = emptyList()
    private var currentPartCid: Long = 0L
    private var lastClockBatteryMs = 0L
    private var lastClockMinute = -1L
    private var lastPlayingIconState: Boolean? = null
    private var boundCoverKey: String = ""

    private enum class GestureState { IDLE, PANNING_H, PANNING_L, PANNING_R, HOLDING_2X, PINCHING }
    private companion object {
        const val INITIAL_AUTO_HIDE_MS = 750L
        const val NORMAL_AUTO_HIDE_MS = 2400L
    }

    private var initialAutoHidePending = true
    private var gestureState = GestureState.IDLE
    private var downX = 0f
    private var downY = 0f
    private var panStartPosMs = 0L
    private var panTargetPosMs = 0L
    private var panStartBrightness = 0.5f
    private var panStartVolumeNorm = 0.5f
    private var currentVolumeNorm = -1f
    private var lastHwVolumeStep = -1
    private var holdingWasPlaying = false
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop

    private val autoHideRunnable = Runnable {
        if (controller.exoPlayer.isPlaying && !isScrubbing && popupBackdrop.visibility != VISIBLE && settingsDrawerBackdrop.visibility != VISIBLE) {
            initialAutoHidePending = false
            setControlsVisible(false)
        }
    }
    private val hideResumeRunnable = Runnable { resumeCapsule.visibility = GONE }
    private val hideSideBarRunnable = Runnable { sideBarContainer.visibility = GONE }
    private val glassOverlayLoc = IntArray(2)
    private val popupGlassRefreshRunnable: Runnable = object : Runnable {
        override fun run() {
            if (popupBackdrop.visibility != VISIBLE || !isAttachedToWindow) return
            if (controller.exoPlayer.isPlaying || !popupMenuCard.hasCapturedSurfaceFrame()) {
                captureGlassCardFromVideo(popupMenuCard)
                mainHandler.postDelayed(this, 110L)
            }
        }
    }
    private val settingsGlassRefreshRunnable: Runnable = object : Runnable {
        override fun run() {
            if (settingsDrawerBackdrop.visibility != VISIBLE || !isAttachedToWindow) return
            if (controller.exoPlayer.isPlaying || !settingsDrawerCard.hasCapturedSurfaceFrame()) {
                captureGlassCardFromVideo(settingsDrawerCard)
                mainHandler.postDelayed(this, 110L)
            }
        }
    }
    private val showLoadingRunnable = Runnable {
        pendingLoadingShow = false
        if (shouldShowLoadingNow()) {
            loadingWrap.visibility = VISIBLE
        }
    }
    private val clockFormat = SimpleDateFormat("HH:mm", Locale.getDefault())

    private val tickRunnable: Runnable = object : Runnable {
        override fun run() {
            updateProgressUi()
            controller.maybeReportPeriodicHeartbeat()
            val exo = controller.exoPlayer
            val intervalMs = when {
                exo.isPlaying -> if (controlsVisible) 500L else 1000L
                exo.playbackState == Player.STATE_BUFFERING -> 400L
                exo.playbackState == Player.STATE_READY && controlsVisible && exo.duration > 0L && exo.bufferedPosition < exo.duration -> 1000L
                else -> 0L
            }
            if (intervalMs > 0L) {
                mainHandler.postDelayed(this, intervalMs)
            }
        }
    }

    private val tapDetector = GestureDetector(context, object : GestureDetector.SimpleOnGestureListener() {
        override fun onSingleTapConfirmed(e: MotionEvent): Boolean {
            if (gestureState == GestureState.IDLE) {
                initialAutoHidePending = false
                setControlsVisible(!controlsVisible)
                return true
            }
            return false
        }

        override fun onDoubleTap(e: MotionEvent): Boolean {
            if (gestureState == GestureState.IDLE) {
                initialAutoHidePending = false
                controller.togglePlayPause()
                updatePlayPauseIcons()
                if (controlsVisible) {
                    scheduleAutoHide()
                }
                return true
            }
            return false
        }

        override fun onLongPress(e: MotionEvent) {
            if (gestureState == GestureState.IDLE && controller.exoPlayer.playbackState == Player.STATE_READY) {
                gestureState = GestureState.HOLDING_2X
                holdingWasPlaying = controller.beginTemporary2x()
                speedHudPill.startAnimating()
                speedHudPill.visibility = VISIBLE
            }
        }
    })

    init {
        setBackgroundColor(BvTheme.PURE_BLACK)
        videoContainer.setBackgroundColor(BvTheme.PURE_BLACK)

        // SurfaceView centered with synchronous aspect fit in onMeasure()
        videoContainer.addView(surfaceView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT, Gravity.CENTER))
        addView(videoContainer, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        posterView.scaleType = ImageView.ScaleType.CENTER_CROP
        posterView.setBackgroundColor(BvTheme.PURE_BLACK)
        addView(posterView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        danmakuView.attachPlayer(controller.exoPlayer)
        addView(danmakuView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        addView(subtitleView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        miniProgressView.visibility = GONE
        addView(miniProgressView, LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(2), Gravity.BOTTOM))

        // Scrims inside controls layer
        topScrim.background = GradientDrawable(
            GradientDrawable.Orientation.TOP_BOTTOM,
            intArrayOf(BvTheme.color(ColorRole.MediaScrim), Color.TRANSPARENT)
        )
        controlsLayer.addView(topScrim, LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(72), Gravity.TOP))

        bottomScrim.background = GradientDrawable(
            GradientDrawable.Orientation.BOTTOM_TOP,
            intArrayOf(BvTheme.color(ColorRole.MediaScrim), Color.TRANSPARENT)
        )
        controlsLayer.addView(bottomScrim, LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(116), Gravity.BOTTOM))

        // Top Bar
        topBar.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(8), BvTheme.dp(6), BvTheme.dp(10), BvTheme.dp(6))
        }
        backBtn.apply {
            setPadding(BvTheme.dp(11), BvTheme.dp(11), BvTheme.dp(11), BvTheme.dp(11))
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                if (isFullscreen) onToggleFullscreen(false) else onBackClick()
            }
        }
        topBar.addView(backBtn, LayoutParams(BvTheme.dp(44), BvTheme.dp(44)))

        titleView.apply {
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
            BvTheme.applyText(this, TextRole.PlayerTitle, ColorRole.OnMedia)
        }
        topBar.addView(titleView, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f).apply {
            marginEnd = BvTheme.dp(8)
        })

        val mediaPillColor = ColorUtils.setAlphaComponent(BvTheme.PURE_BLACK, 87)
        statusBox.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(10), 0, BvTheme.dp(10), 0)
            background = BvComponents.roundedBgColor(mediaPillColor, 14f)
        }
        BvTheme.applyText(statusClockView, TextRole.Micro, ColorRole.OnMedia, monospacedDigits = true)
        statusClockView.typeface = BvTheme.semiboldTypeface()
        statusClockView.setTextColor(BvTheme.PURE_WHITE)
        statusBox.addView(statusClockView, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            marginEnd = BvTheme.dp(7)
        })
        statusBox.addView(statusBatteryView, LinearLayout.LayoutParams(BvTheme.dp(32), BvTheme.dp(14)))
        topBar.addView(statusBox, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(28)).apply {
            marginEnd = BvTheme.dp(8)
        })

        moreBtn.apply {
            setPadding(BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8))
            background = BvComponents.roundedBgColor(mediaPillColor, 18f)
            BvComponents.applyPressFeedback(this)
            setOnClickListener { showMoreMenu() }
        }
        topBar.addView(moreBtn, LayoutParams(BvTheme.dp(36), BvTheme.dp(36)))
        controlsLayer.addView(topBar, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.TOP))

        // Fullscreen floating right-center comments button (44dp Overlay circle, NO border)
        fullscreenCommentsBtn.apply {
            visibility = GONE
            setPadding(BvTheme.dp(12), BvTheme.dp(12), BvTheme.dp(12), BvTheme.dp(12))
            background = BvComponents.roundedBg(ColorRole.Overlay, 22f)
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                setControlsVisible(false)
                onToggleFullscreenComments()
            }
        }
        controlsLayer.addView(fullscreenCommentsBtn, LayoutParams(BvTheme.dp(44), BvTheme.dp(44), Gravity.END or Gravity.CENTER_VERTICAL).apply {
            marginEnd = BvTheme.dp(18)
        })

        // 2-row Bottom Bar matching player_detail.jpg & player_fullscreen.jpg
        bottomBar.apply {
            orientation = LinearLayout.VERTICAL
            setPadding(BvTheme.dp(12), 0, BvTheme.dp(12), BvTheme.dp(8))
        }
        scrubRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        curTimeView.apply {
            text = "00:00"
            BvTheme.applyText(this, TextRole.PlayerControlCompact, ColorRole.OnMedia, monospacedDigits = true)
        }
        scrubRow.addView(curTimeView, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            marginStart = BvTheme.dp(4)
            marginEnd = BvTheme.dp(6)
        })
        scrubber.setOnSeekListener { scrubActive, targetMs ->
            initialAutoHidePending = false
            isScrubbing = scrubActive
            if (scrubActive) {
                cancelAutoHide()
                val dur = controller.exoPlayer.duration.coerceAtLeast(0L)
                curTimeView.text = BiliModels.formatDuration(targetMs / 1000L)
                totalTimeView.text = BiliModels.formatDuration(dur / 1000L)
            } else {
                controller.seekTo(targetMs)
                syncLoadingOverlay(250L)
                scheduleAutoHide()
            }
        }
        scrubRow.addView(scrubber, LinearLayout.LayoutParams(0, BvTheme.dp(28), 1f))
        totalTimeView.apply {
            text = "00:00"
            BvTheme.applyText(this, TextRole.PlayerControlCompact, ColorRole.OnMedia, monospacedDigits = true)
        }
        scrubRow.addView(totalTimeView, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            marginStart = BvTheme.dp(6)
            marginEnd = BvTheme.dp(4)
        })
        bottomBar.addView(scrubRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        bottomControlsRow.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        playPauseBtn.apply {
            setPadding(BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8))
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                initialAutoHidePending = false
                controller.togglePlayPause()
                scheduleAutoHide()
            }
        }
        bottomControlsRow.addView(playPauseBtn, LayoutParams(BvTheme.dp(38), BvTheme.dp(38)))

        danmakuToggleBtn.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            minimumHeight = BvTheme.dp(36)
            setPadding(BvTheme.dp(8), BvTheme.dp(4), BvTheme.dp(8), BvTheme.dp(4))
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                initialAutoHidePending = false
                val next = !danmakuView.isDanmakuEnabled
                BvPlaybackSettings.danmakuEnabled = next
                danmakuView.setDanmakuEnabled(next)
                updateDanmakuToggleUi()
                scheduleAutoHide()
            }
            addView(danmakuToggleIcon, LayoutParams(BvTheme.dp(18), BvTheme.dp(18)).apply { marginEnd = BvTheme.dp(4) })
            BvTheme.applyText(danmakuToggleLabel, TextRole.PlayerControlCompact, ColorRole.OnMedia)
            addView(danmakuToggleLabel)
        }
        bottomControlsRow.addView(danmakuToggleBtn)

        danmakuSliderBtn.apply {
            setPadding(BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { showMoreMenu() }
        }
        bottomControlsRow.addView(danmakuSliderBtn, LayoutParams(BvTheme.dp(36), BvTheme.dp(36)))

        // Spacer
        bottomControlsRow.addView(View(context), LinearLayout.LayoutParams(0, 1, 1f))

        subtitleBtn.apply {
            visibility = GONE
            text = "字幕"
            setPadding(BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8))
            BvTheme.applyText(this, TextRole.PlayerControl, ColorRole.OnMedia)
            BvComponents.applyPressFeedback(this)
            setOnClickListener { showSubtitleMenu() }
        }
        bottomControlsRow.addView(subtitleBtn)

        partBtn.apply {
            visibility = GONE
            setPadding(BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8))
            BvTheme.applyText(this, TextRole.PlayerControl, ColorRole.OnMedia)
            BvComponents.applyPressFeedback(this)
            setOnClickListener { showPartsMenu() }
        }
        bottomControlsRow.addView(partBtn)

        speedBtn.apply {
            text = "倍速"
            setPadding(BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8))
            BvTheme.applyText(this, TextRole.PlayerControl, ColorRole.OnMedia, monospacedDigits = true)
            BvComponents.applyPressFeedback(this)
            setOnClickListener { showSpeedMenu() }
        }
        bottomControlsRow.addView(speedBtn)

        qualityBtn.apply {
            text = "画质"
            setPadding(BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8))
            BvTheme.applyText(this, TextRole.PlayerControl, ColorRole.OnMedia)
            BvComponents.applyPressFeedback(this)
            setOnClickListener { showQualityMenu() }
        }
        bottomControlsRow.addView(qualityBtn)

        fullscreenBtn.apply {
            setPadding(BvTheme.dp(10), BvTheme.dp(10), BvTheme.dp(10), BvTheme.dp(10))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { onToggleFullscreen(!isFullscreen) }
        }
        bottomControlsRow.addView(fullscreenBtn, LayoutParams(BvTheme.dp(42), BvTheme.dp(42)))

        bottomBar.addView(bottomControlsRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        controlsLayer.addView(bottomBar, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.BOTTOM))

        addView(controlsLayer, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        // Centered Bilibili-style buffering indicator ("加载中...")
        loadingWrap.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            isClickable = false
            isFocusable = false
            setPadding(BvTheme.dp(14), BvTheme.dp(8), BvTheme.dp(14), BvTheme.dp(8))
            background = BvComponents.roundedBg(ColorRole.PlayerMenuScrim, 18f)
            addView(loadingSpinner, LayoutParams(BvTheme.dp(18), BvTheme.dp(18)).apply { marginEnd = BvTheme.dp(7) })
            loadingLabel.text = "加载中..."
            loadingLabel.maxLines = 1
            loadingLabel.includeFontPadding = false
            BvTheme.applyText(loadingLabel, TextRole.PlayerControlCompact, ColorRole.OnMedia)
            loadingLabel.typeface = BvTheme.semiboldTypeface()
            addView(loadingLabel)
            visibility = GONE
        }
        addView(loadingWrap, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER))

        // Error overlay
        errorWrap.apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(BvTheme.dp(20), BvTheme.dp(16), BvTheme.dp(20), BvTheme.dp(16))
            background = BvComponents.roundedBg(ColorRole.PlayerMenuScrimOpaque, BvTheme.Radius.SURFACE)
            errorLabel.gravity = Gravity.CENTER
            BvTheme.applyText(errorLabel, TextRole.PlayerControl, ColorRole.PlayerMenuText)
            addView(errorLabel, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
                bottomMargin = BvTheme.dp(12)
            })
            errorRetryBtn.apply {
                text = "重试"
                gravity = Gravity.CENTER
                minHeight = BvTheme.dp(38)
                setPadding(BvTheme.dp(18), BvTheme.dp(6), BvTheme.dp(18), BvTheme.dp(6))
                BvTheme.applyText(this, TextRole.Button, ColorRole.OnAccent)
                background = BvComponents.roundedBg(ColorRole.Accent, BvTheme.Radius.CONTROL)
                setOnClickListener {
                    visibility = GONE
                    errorWrap.visibility = GONE
                    controller.retry()
                }
            }
            addView(errorRetryBtn)
            visibility = GONE
        }
        addView(errorWrap, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER))

        // 92x30dp progressive 3-chevron 2x Speed HUD pill
        speedHudPill.visibility = GONE
        addView(speedHudPill, LayoutParams(BvTheme.dp(92), BvTheme.dp(30), Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply {
            topMargin = BvTheme.dp(14)
        })

        // Resume capsule
        resumeCapsule.apply {
            visibility = GONE
            setPadding(BvTheme.dp(12), BvTheme.dp(6), BvTheme.dp(12), BvTheme.dp(6))
            BvTheme.applyText(this, TextRole.PlayerControlCompact, ColorRole.PlayerMenuText, monospacedDigits = true)
            background = BvComponents.roundedBg(ColorRole.PlayerMenuScrimOpaque, BvTheme.Radius.PANEL, ColorRole.PlayerMenuBorder)
            setOnClickListener {
                if (pendingResumeSec > 0L) {
                    controller.seekTo(pendingResumeSec * 1000L)
                    pendingResumeSec = 0L
                }
                visibility = GONE
            }
        }
        addView(resumeCapsule, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.START).apply {
            bottomMargin = BvTheme.dp(72)
            marginStart = BvTheme.dp(16)
        })

        // Minimal slim brightness/volume side bar (no text/percent/heavy box)
        sideBarContainer.apply {
            visibility = GONE
            sideBarTrack.background = BvComponents.roundedBg(ColorRole.PlayerMenuScrim, 4f)
            sideBarFill.background = BvComponents.roundedBg(ColorRole.Accent, 4f)
            addView(sideBarTrack, LayoutParams(BvTheme.dp(5), BvTheme.dp(110), Gravity.CENTER))
            addView(sideBarFill, LayoutParams(BvTheme.dp(5), BvTheme.dp(55), Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL))
        }
        addView(sideBarContainer, LayoutParams(BvTheme.dp(12), BvTheme.dp(110), Gravity.CENTER_VERTICAL or Gravity.START).apply {
            marginStart = BvTheme.dp(24)
        })

        // Videoshot seek preview card + subtle dim scrim + below-thumb dual-color time
        seekScrimView.apply {
            visibility = GONE
            setBackgroundColor(BvTheme.color(ColorRole.PlayerSeekScrim))
        }
        addView(seekScrimView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        seekPreviewWrap.apply {
            visibility = GONE
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
        }
        seekPreviewCard.apply {
            background = BvComponents.roundedBg(ColorRole.PlayerMenuScrimOpaque, BvTheme.Radius.CONTROL, ColorRole.OnMedia, 2)
            setPadding(BvTheme.dp(2), BvTheme.dp(2), BvTheme.dp(2), BvTheme.dp(2))
            seekPreviewImage.scaleType = ImageView.ScaleType.CENTER_CROP
            addView(seekPreviewImage, LayoutParams(BvTheme.dp(160), BvTheme.dp(90)))
        }
        seekPreviewTime.apply {
            gravity = Gravity.CENTER
            setPadding(BvTheme.dp(10), BvTheme.dp(4), BvTheme.dp(10), BvTheme.dp(4))
            BvTheme.applyText(this, TextRole.PlayerControl, ColorRole.OnMedia, monospacedDigits = true)
        }
        seekPreviewWrap.addView(seekPreviewCard, LinearLayout.LayoutParams(BvTheme.dp(164), BvTheme.dp(94)))
        seekPreviewWrap.addView(seekPreviewTime, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(6)
        })
        addView(seekPreviewWrap, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER))

        // Anchored frosted-glass popup menu backdrop (Quality / Speed / Parts / Subtitle)
        popupBackdrop.apply {
            visibility = GONE
            setOnClickListener { dismissPopupMenu() }
            popupMenuList.orientation = LinearLayout.VERTICAL
            popupMenuList.setPadding(BvTheme.dp(6), BvTheme.dp(6), BvTheme.dp(6), BvTheme.dp(6))
            popupMenuScroll.addView(popupMenuList)
            popupMenuCard.addView(popupMenuScroll, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
            addView(popupMenuCard, LayoutParams(BvTheme.dp(144), LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.END).apply {
                bottomMargin = BvTheme.dp(56)
                marginEnd = BvTheme.dp(14)
            })
        }
        addView(popupBackdrop, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        // Centered iPad-matched Floating Video Stats HUD with working close & drag support
        statsHudCard.apply {
            orientation = LinearLayout.VERTICAL
            visibility = GONE
            isClickable = true
            background = BvComponents.roundedBg(ColorRole.PlayerPopupDarkScrim, BvTheme.Radius.SURFACE, ColorRole.PlayerMenuBorder)
            val hdr = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(BvTheme.dp(14), BvTheme.dp(2), BvTheme.dp(4), BvTheme.dp(2))
            }
            statsHudTitle.apply {
                text = "视频统计信息"
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
                BvTheme.applyText(this, TextRole.Button, ColorRole.OnMedia)
            }
            hdr.addView(statsHudTitle, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f).apply {
                marginEnd = BvTheme.dp(6)
            })
            statsHudClose.apply {
                setPadding(BvTheme.dp(10), BvTheme.dp(10), BvTheme.dp(10), BvTheme.dp(10))
                BvComponents.applyPressFeedback(this)
                setOnClickListener { hideStatsHud() }
            }
            hdr.addView(statsHudClose, LinearLayout.LayoutParams(BvTheme.dp(36), BvTheme.dp(36)))
            addView(hdr, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

            statsHudDivider.setBackgroundColor(BvTheme.color(ColorRole.PlayerMenuBorder))
            addView(statsHudDivider, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 1).apply {
                marginStart = BvTheme.dp(14)
                marginEnd = BvTheme.dp(14)
            })

            statsHudText.apply {
                BvTheme.applyText(this, TextRole.Micro, ColorRole.OnMedia, monospacedDigits = true)
                setLineSpacing(BvTheme.dpF(4f), 1f)
                setPadding(BvTheme.dp(14), BvTheme.dp(8), BvTheme.dp(14), BvTheme.dp(12))
            }
            addView(statsHudText, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        }
        addView(statsHudCard, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER))

        // Right-side translucent frosted Player ••• Settings Drawer
        settingsDrawerBackdrop.apply {
            visibility = GONE
            setOnClickListener { dismissSettingsDrawer() }
            settingsDrawerCard.apply {
                enableLiveBlur = true
                isClickable = true
                settingsDrawerScroll.apply {
                    isVerticalScrollBarEnabled = false
                    settingsDrawerContent.orientation = LinearLayout.VERTICAL
                    settingsDrawerContent.setPadding(BvTheme.dp(12), BvTheme.dp(10), BvTheme.dp(12), BvTheme.dp(12))
                    addView(settingsDrawerContent, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
                }
                addView(settingsDrawerScroll, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
            }
            addView(settingsDrawerCard, LayoutParams(BvTheme.dp(304), LayoutParams.WRAP_CONTENT, Gravity.END or Gravity.CENTER_VERTICAL).apply {
                marginEnd = BvTheme.dp(14)
                topMargin = BvTheme.dp(14)
                bottomMargin = BvTheme.dp(14)
            })
        }
        addView(settingsDrawerBackdrop, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        setupControllerCallbacks()
        updateDanmakuToggleUi()
        updateSpeedLabel()
        updateClockBattery()
    }

    private fun canonicalCoverKey(rawUrl: String): String {
        val norm = BiliModels.normalizeHttps(rawUrl).trim()
        if (norm.isBlank()) return ""
        val atIdx = norm.indexOf('@')
        val base = if (atIdx > 0) norm.substring(0, atIdx) else norm
        val bfsIdx = base.indexOf("/bfs/")
        return if (bfsIdx >= 0) base.substring(bfsIdx) else base
    }

    fun bindMetadata(
        title: String,
        coverUrl: String,
        previewDrawable: android.graphics.drawable.Drawable? = null,
        isMetadataRefresh: Boolean = false,
    ) {
        titleView.text = title
        val normCover = BiliModels.normalizeHttps(coverUrl)
        val nextKey = canonicalCoverKey(normCover)
        val targetW = width.takeIf { it > 0 } ?: 1280
        val targetH = height.takeIf { it > 0 } ?: 720
        if (isMetadataRefresh) {
            if (hasRenderedFirstFrame) return
            if (nextKey.isNotBlank() && nextKey == boundCoverKey && posterView.drawable != null) return
            if (normCover.isNotBlank()) {
                boundCoverKey = nextKey
                BvImageLoader.loadCover(
                    imageView = posterView,
                    rawUrl = normCover,
                    widthPx = targetW,
                    heightPx = targetH,
                    cornerRadiusPx = 0f,
                    placeholder = posterView.drawable ?: BvImageLoader.findCachedCoverDrawable(normCover),
                    fadeInMs = 0L,
                )
            }
            return
        }

        initialAutoHidePending = true
        awaitingInitialVideo = true
        hasRenderedFirstFrame = false
        posterView.animate().cancel()
        posterView.alpha = 1f
        posterView.scaleX = 1f
        posterView.scaleY = 1f
        posterView.visibility = VISIBLE
        boundCoverKey = nextKey
        val instantPreview = previewDrawable ?: BvImageLoader.findCachedCoverDrawable(normCover)
        if (normCover.isNotBlank()) {
            BvImageLoader.loadCover(
                imageView = posterView,
                rawUrl = normCover,
                widthPx = targetW,
                heightPx = targetH,
                cornerRadiusPx = 0f,
                placeholder = instantPreview,
                fadeInMs = 0L,
            )
        } else {
            posterView.setImageDrawable(instantPreview)
        }
        syncLoadingOverlay(if (previewDrawable != null) 120L else 180L)
    }

    fun resetForVideoSwitch(
        title: String,
        coverUrl: String,
        previewDrawable: android.graphics.drawable.Drawable? = null,
    ) {
        cancelGesturesForPinch()
        mainHandler.removeCallbacks(autoHideRunnable)
        mainHandler.removeCallbacks(hideResumeRunnable)
        mainHandler.removeCallbacks(hideSideBarRunnable)
        mainHandler.removeCallbacks(showLoadingRunnable)
        mainHandler.removeCallbacks(popupGlassRefreshRunnable)
        mainHandler.removeCallbacks(settingsGlassRefreshRunnable)
        pendingLoadingShow = false

        resumeCapsule.visibility = GONE
        errorWrap.visibility = GONE
        popupBackdrop.visibility = GONE
        settingsDrawerBackdrop.visibility = GONE
        seekScrimView.visibility = GONE
        seekPreviewWrap.visibility = GONE
        sideBarContainer.visibility = GONE
        speedHudPill.stopAnimating()
        speedHudPill.visibility = GONE
        miniProgressView.visibility = GONE
        partBtn.visibility = GONE
        subtitleBtn.visibility = GONE

        videoshotData = null
        spriteCache.clear()
        partsList = emptyList()
        currentPartCid = 0L
        latestSnapshot = null
        pendingResumeSec = 0L

        danmakuView.setPlaying(false)
        danmakuView.resetSession(0L, 0L)
        subtitleView.clearForSwitch()

        scrubber.updateProgress(0L, 0L, 0L)
        curTimeView.text = "00:00"
        totalTimeView.text = "00:00"
        lastPlayingIconState = null
        updatePlayPauseIcons()

        boundCoverKey = ""
        bindMetadata(title, coverUrl, previewDrawable = previewDrawable, isMetadataRefresh = false)
    }

    fun playVideoSwitchPosterTransition() {
        if (BvTheme.reduceMotion || !isAttachedToWindow) return
        posterView.animate().cancel()
        posterView.visibility = VISIBLE
        posterView.alpha = 1f
        posterView.scaleX = 1.035f
        posterView.scaleY = 1.035f
        posterView.animate()
            .scaleX(1f)
            .scaleY(1f)
            .setDuration(200L)
            .setInterpolator(PathInterpolator(0.22f, 1f, 0.36f, 1f))
            .start()
    }

    fun restoreSystemBrightness() {
        val win = (context as? Activity)?.window ?: return
        val attrs = win.attributes
        if (attrs.screenBrightness != WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE) {
            attrs.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
            win.attributes = attrs
        }
    }

    fun loadVideoshot(aid: Long, cid: Long, bvid: String) {
        videoshotData = null
        spriteCache.clear()
        scope.launch {
            val url = BiliCore.apiVideoshotUrl(aid, cid, bvid) ?: return@launch
            val body = BvHttpClient.rawGet(url, accountSlot = -1).getOrNull() ?: return@launch
            videoshotData = BiliModels.parseVideoshot(BiliCore.parseVideoshot(body))
        }
    }

    fun pausePlayback() {
        controller.pause()
        updatePlayPauseIcons()
        refreshStatsHud(force = true)
    }

    private fun refreshStatsHud(force: Boolean = false) {
        if (statsHudCard.visibility != VISIBLE) return
        val now = SystemClock.uptimeMillis()
        if (!force && now - lastStatsRefreshMs < 950L) return
        lastStatsRefreshMs = now
        statsHudTitle.text = controller.currentStatsTitle()
        statsHudText.text = controller.currentStatsText(
            renderFps = danmakuView.currentMeasuredFps(),
            displayHz = danmakuView.displayRefreshRateHz(),
        )
    }

    fun resetFineVolumeGain() {
        currentVolumeNorm = -1f
        controller.exoPlayer.volume = 1f
    }

    fun toggleDanmakuEnabled() {
        val next = !danmakuView.isDanmakuEnabled
        BvPlaybackSettings.danmakuEnabled = next
        danmakuView.setDanmakuEnabled(next)
        updateDanmakuToggleUi()
    }

    private fun updateFullscreenButtonsUi() {
        fullscreenBtn.visibility = VISIBLE
        fullscreenBtn.setImageResource(if (isFullscreen) R.drawable.ic_exit_fullscreen_20 else R.drawable.ic_fullscreen_20)
        BvComponents.tintIcon(fullscreenBtn, ColorRole.OnMedia)
        fullscreenCommentsBtn.visibility = if (isFullscreen && controlsVisible && !pinchOverlayHidden && !fsCommentsOpen) VISIBLE else GONE
        BvComponents.tintIcon(fullscreenCommentsBtn, ColorRole.OnMedia)
    }

    fun setFullscreenState(fullscreen: Boolean) {
        if (isFullscreen == fullscreen && (fullscreen || !fsCommentsOpen)) {
            return
        }
        isFullscreen = fullscreen
        if (!fullscreen) fsCommentsOpen = false
        updateFullscreenButtonsUi()
        updateMiniProgressVisibility()
        applyRightInsetLayout()
    }

    fun setCollapseOverlayProgress(progress: Float) {
        val p = progress.coerceIn(0f, 1f)
        collapseProgress = p
        if (p <= 0.05f) {
            if (!pinchOverlayHidden) {
                if (controlsVisible) {
                    controlsLayer.visibility = VISIBLE
                    controlsLayer.alpha = 1f
                }
                updateMiniProgressVisibility()
            }
            danmakuView.alpha = 1f
            syncLoadingOverlay(0L)
            return
        }
        val fadeAlpha = (1f - ((p - 0.05f) / 0.28f)).coerceIn(0f, 1f)
        if (controlsVisible && !pinchOverlayHidden) {
            controlsLayer.alpha = fadeAlpha
            controlsLayer.visibility = if (fadeAlpha > 0.02f) VISIBLE else INVISIBLE
        }
        miniProgressView.visibility = GONE
        danmakuView.alpha = fadeAlpha
        syncLoadingOverlay(0L)
    }

    fun setFullscreenCommentsOpen(open: Boolean) {
        fsCommentsOpen = open
        updateFullscreenButtonsUi()
        applyRightInsetLayout()
    }

    private fun rightDrawerInsetPx(): Int {
        if (!isFullscreen || !fsCommentsOpen) return 0
        val w = width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels
        return minOf(BvTheme.dp(356), (w * 0.42f).toInt())
    }

    private fun applyRightInsetLayout() {
        val inset = rightDrawerInsetPx()
        topBar.setPadding(BvTheme.dp(8), BvTheme.dp(6), BvTheme.dp(10) + inset, BvTheme.dp(6))
        bottomBar.setPadding(BvTheme.dp(12), 0, BvTheme.dp(12) + inset, BvTheme.dp(8))
        (fullscreenCommentsBtn.layoutParams as? LayoutParams)?.let { lp ->
            lp.marginEnd = BvTheme.dp(18) + inset
            fullscreenCommentsBtn.layoutParams = lp
        }
        (settingsDrawerCard.layoutParams as? LayoutParams)?.let { lp ->
            val avail = (width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels) - inset - BvTheme.dp(28)
            lp.width = minOf(BvTheme.dp(304), avail.coerceAtLeast(BvTheme.dp(240)))
            lp.marginEnd = BvTheme.dp(14) + inset
            settingsDrawerCard.layoutParams = lp
        }
        (popupMenuCard.layoutParams as? LayoutParams)?.let { lp ->
            if ((lp.gravity and Gravity.HORIZONTAL_GRAVITY_MASK) == Gravity.END) {
                lp.marginEnd = BvTheme.dp(14) + inset
                popupMenuCard.layoutParams = lp
            }
        }
    }

    fun isControlsVisibleNow(): Boolean = controlsVisible

    fun isBlockingPinch(): Boolean =
        popupBackdrop.visibility == VISIBLE ||
            settingsDrawerBackdrop.visibility == VISIBLE ||
            gestureState == GestureState.HOLDING_2X

    fun cancelGesturesForPinch() {
        if (gestureState == GestureState.HOLDING_2X) {
            controller.endTemporary2x(holdingWasPlaying)
            speedHudPill.stopAnimating()
            speedHudPill.visibility = GONE
        }
        if (gestureState == GestureState.PANNING_H) {
            seekScrimView.visibility = GONE
            seekPreviewWrap.visibility = GONE
        }
        if (gestureState == GestureState.PANNING_L || gestureState == GestureState.PANNING_R) {
            sideBarContainer.visibility = GONE
        }
        gestureState = GestureState.IDLE
    }

    fun getVideoSurfaceView(): SurfaceView = surfaceView

    fun currentPosterBitmap(): Bitmap? = (posterView.drawable as? BitmapDrawable)?.bitmap

    private fun captureGlassCardFromVideo(card: BvGlassPopupSurface) {
        val cw = card.width
        val ch = card.height
        if (cw <= 0 || ch <= 0) return
        getLocationOnScreen(glassOverlayLoc)
        val rect = Rect(
            glassOverlayLoc[0] + card.left,
            glassOverlayLoc[1] + card.top,
            glassOverlayLoc[0] + card.right,
            glassOverlayLoc[1] + card.bottom,
        )
        card.captureFromSurfaceViewAsync(surfaceView, rect, currentPosterBitmap())
    }

    fun getVideoAspectRatio(): Float {
        if (videoWidth <= 0 || videoHeight <= 0) return 16f / 9f
        val ratio = (videoWidth.toFloat() * videoPixelRatio.coerceAtLeast(0.5f)) / videoHeight.toFloat()
        return ratio.coerceIn(0.4f, 4.0f)
    }

    fun setPinchingOverlayHidden(hidden: Boolean) {
        if (pinchOverlayHidden == hidden) return
        pinchOverlayHidden = hidden
        controlsLayer.animate().setListener(null).cancel()
        fullscreenCommentsBtn.animate().setListener(null).cancel()
        danmakuView.animate().setListener(null).cancel()
        subtitleView.animate().setListener(null).cancel()
        statsHudCard.animate().setListener(null).cancel()
        if (hidden) {
            miniProgressView.visibility = GONE
            resumeCapsule.visibility = GONE
            fullscreenCommentsBtn.visibility = GONE
            danmakuView.setPlaying(false)
            if (BvTheme.reduceMotion) {
                controlsLayer.alpha = 0f
                controlsLayer.visibility = INVISIBLE
                danmakuView.alpha = 0f
                subtitleView.alpha = 0f
                if (statsHudCard.visibility == VISIBLE) statsHudCard.alpha = 0f
            } else {
                if (controlsLayer.visibility == VISIBLE) {
                    controlsLayer.animate()
                        .alpha(0f)
                        .setDuration(45L)
                        .setInterpolator(DecelerateInterpolator())
                        .withEndAction {
                            if (pinchOverlayHidden) {
                                controlsLayer.visibility = INVISIBLE
                            }
                        }
                        .start()
                }
                danmakuView.animate().alpha(0f).setDuration(45L).setInterpolator(DecelerateInterpolator()).start()
                subtitleView.animate().alpha(0f).setDuration(45L).setInterpolator(DecelerateInterpolator()).start()
                if (statsHudCard.visibility == VISIBLE) {
                    statsHudCard.animate().alpha(0f).setDuration(45L).setInterpolator(DecelerateInterpolator()).start()
                }
            }
        } else {
            if (controlsVisible) {
                controlsLayer.visibility = VISIBLE
                if (BvTheme.reduceMotion) {
                    controlsLayer.alpha = 1f
                } else {
                    controlsLayer.animate()
                        .alpha(1f)
                        .setDuration(110L)
                        .setInterpolator(DecelerateInterpolator())
                        .start()
                }
            } else {
                controlsLayer.alpha = 0f
                controlsLayer.visibility = INVISIBLE
            }
            updateFullscreenButtonsUi()
            updateMiniProgressVisibility()
            if (danmakuView.isDanmakuEnabled) {
                danmakuView.stepFrameImmediate()
            }
            if (BvTheme.reduceMotion) {
                danmakuView.alpha = 1f
                subtitleView.alpha = 1f
                if (statsHudCard.visibility == VISIBLE) statsHudCard.alpha = 1f
            } else {
                danmakuView.animate().alpha(1f).setDuration(75L).setInterpolator(DecelerateInterpolator()).start()
                subtitleView.animate().alpha(1f).setDuration(75L).setInterpolator(DecelerateInterpolator()).start()
                if (statsHudCard.visibility == VISIBLE) {
                    statsHudCard.animate().alpha(1f).setDuration(75L).setInterpolator(DecelerateInterpolator()).start()
                }
            }
            danmakuView.setPlaying(controller.exoPlayer.isPlaying)
        }
        syncLoadingOverlay(if (hidden) 0L else 250L)
    }

    private fun shouldShowLoadingNow(): Boolean {
        if (errorWrap.visibility == VISIBLE || pinchOverlayHidden || collapseProgress > 0.15f || gestureState == GestureState.PANNING_H) {
            return false
        }
        val exo = controller.exoPlayer
        return awaitingInitialVideo ||
            controller.isInitialLoading() ||
            (exo.playbackState == Player.STATE_BUFFERING && (exo.playWhenReady || !hasRenderedFirstFrame)) ||
            latestSnapshot?.phase == BiliCore.PHASE_LOADING ||
            latestSnapshot?.phase == BiliCore.PHASE_BUFFERING
    }

    private fun syncLoadingOverlay(delayMs: Long = 250L) {
        if (shouldShowLoadingNow()) {
            if (loadingWrap.visibility == VISIBLE) return
            if (delayMs <= 0L) {
                mainHandler.removeCallbacks(showLoadingRunnable)
                pendingLoadingShow = false
                loadingWrap.visibility = VISIBLE
            } else if (!pendingLoadingShow) {
                pendingLoadingShow = true
                mainHandler.postDelayed(showLoadingRunnable, delayMs)
            }
        } else {
            mainHandler.removeCallbacks(showLoadingRunnable)
            pendingLoadingShow = false
            loadingWrap.visibility = GONE
        }
    }

    fun startTicking() {
        mainHandler.removeCallbacks(tickRunnable)
        mainHandler.post(tickRunnable)
        scheduleAutoHide()
    }

    fun stopTicking() {
        mainHandler.removeCallbacks(tickRunnable)
        mainHandler.removeCallbacks(autoHideRunnable)
        mainHandler.removeCallbacks(showLoadingRunnable)
        pendingLoadingShow = false
        danmakuView.setPlaying(false)
    }

    private fun setupControllerCallbacks() {
        controller.attachSurfaceView(surfaceView)
        controller.exoPlayer.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                when (playbackState) {
                    Player.STATE_BUFFERING -> {
                        syncLoadingOverlay(if (!hasRenderedFirstFrame) 180L else 250L)
                        mainHandler.removeCallbacks(tickRunnable)
                        mainHandler.post(tickRunnable)
                    }
                    else -> {
                        syncLoadingOverlay(0L)
                        updateProgressUi()
                    }
                }
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                updatePlayPauseIcons()
                danmakuView.setPlaying(isPlaying)
                syncLoadingOverlay(if (isPlaying) 0L else 250L)
                mainHandler.removeCallbacks(tickRunnable)
                if (isPlaying || controller.exoPlayer.playbackState == Player.STATE_BUFFERING) {
                    mainHandler.post(tickRunnable)
                    if (isPlaying) {
                        scheduleAutoHide()
                        if (popupBackdrop.visibility == VISIBLE) {
                            mainHandler.removeCallbacks(popupGlassRefreshRunnable)
                            mainHandler.post(popupGlassRefreshRunnable)
                        }
                        if (settingsDrawerBackdrop.visibility == VISIBLE) {
                            mainHandler.removeCallbacks(settingsGlassRefreshRunnable)
                            mainHandler.post(settingsGlassRefreshRunnable)
                        }
                    }
                } else {
                    updateProgressUi()
                }
            }
        })
        controller.setListener(object : BvPlayerController.Listener {
            override fun onSnapshotChanged(snapshot: PlayerSnapshot) {
                latestSnapshot = snapshot
                when (snapshot.phase) {
                    BiliCore.PHASE_LOADING -> {
                        errorWrap.visibility = GONE
                        syncLoadingOverlay(180L)
                    }
                    BiliCore.PHASE_BUFFERING -> {
                        syncLoadingOverlay(250L)
                    }
                    else -> {
                        syncLoadingOverlay(0L)
                    }
                }
                if (snapshot.qualityLabel.isNotBlank()) {
                    qualityBtn.text = snapshot.qualityLabel
                }
                updateSpeedLabel()
                updatePlayPauseIcons()
                refreshStatsHud(force = true)
            }

            override fun onVideoSizeChanged(width: Int, height: Int, pixelWidthHeightRatio: Float) {
                videoWidth = width
                videoHeight = height
                videoPixelRatio = pixelWidthHeightRatio.takeIf { it > 0f } ?: 1f
                videoContainer.setVideoAspect(videoWidth, videoHeight, videoPixelRatio)
            }

            override fun onRenderedFirstFrame() {
                awaitingInitialVideo = false
                hasRenderedFirstFrame = true
                posterView.visibility = GONE
                errorWrap.visibility = GONE
                syncLoadingOverlay(0L)
                updatePlayPauseIcons()
                danmakuView.setPlaying(controller.exoPlayer.isPlaying)
                scheduleAutoHide()
            }

            override fun onPlaybackError(message: String) {
                awaitingInitialVideo = false
                syncLoadingOverlay(0L)
                errorWrap.visibility = VISIBLE
                errorLabel.text = message
                danmakuView.setPlaying(false)
            }

            override fun onDanmakuReset(cid: Long, aid: Long) {
                danmakuView.resetSession(cid, aid)
            }

            override fun onDanmakuSeek(targetMs: Long) {
                danmakuView.onSeekTo(targetMs)
            }

            override fun onResumeAvailable(resumeSec: Long) {
                pendingResumeSec = resumeSec
                resumeCapsule.text = "继续 ${BiliModels.formatDuration(resumeSec)}"
                resumeCapsule.visibility = VISIBLE
                mainHandler.removeCallbacks(hideResumeRunnable)
                mainHandler.postDelayed(hideResumeRunnable, 8000L)
            }
        })
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (fsCommentsOpen) applyRightInsetLayout()
    }

    fun updatePartsVisibility(parts: List<VideoPart>, currentCid: Long) {
        partsList = parts
        currentPartCid = currentCid
        if (parts.size > 1) {
            partBtn.visibility = VISIBLE
            val idx = parts.indexOfFirst { it.cid == currentCid }.coerceAtLeast(0)
            partBtn.text = "P${idx + 1}"
        } else {
            partBtn.visibility = GONE
        }
    }

    fun updateSubtitleButtonVisibility(tracks: List<SubtitleTrackInfo>) {
        subtitleBtn.visibility = if (tracks.isNotEmpty()) VISIBLE else GONE
        updateSubtitleButtonHighlight()
    }

    private fun updateSubtitleButtonHighlight() {
        val active = subtitleView.activeTrackIndex() >= 0
        BvTheme.applyText(subtitleBtn, TextRole.PlayerControl, if (active) ColorRole.AccentText else ColorRole.OnMedia)
    }

    private fun updateMiniProgressVisibility() {
        miniProgressView.visibility = if (!isFullscreen && !controlsVisible && !pinchOverlayHidden && controller.exoPlayer.duration > 0L) VISIBLE else GONE
    }

    private fun updateProgressUi() {
        val exo = controller.exoPlayer
        val posMs = exo.currentPosition.coerceAtLeast(0L)
        val durMs = exo.duration.coerceAtLeast(0L)
        val bufMs = exo.bufferedPosition.coerceAtLeast(posMs)
        miniProgressView.updateProgress(posMs, bufMs, durMs)
        updateMiniProgressVisibility()
        if (controlsVisible) {
            if (!isScrubbing) {
                scrubber.updateProgress(posMs, bufMs, durMs)
                curTimeView.text = BiliModels.formatDuration(posMs / 1000L)
                totalTimeView.text = BiliModels.formatDuration(durMs / 1000L)
            }
            updatePlayPauseIcons()
            val now = System.currentTimeMillis()
            val minuteBucket = now / 60_000L
            if (minuteBucket != lastClockMinute || now - lastClockBatteryMs >= 60_000L) {
                lastClockBatteryMs = now
                lastClockMinute = minuteBucket
                updateClockBattery()
            }
        }
        subtitleView.updateTime(posMs)
        danmakuView.setPlaying(exo.isPlaying)
        refreshStatsHud(force = false)
    }

    private fun updatePlayPauseIcons() {
        val playing = controller.exoPlayer.isPlaying || controller.exoPlayer.playWhenReady
        if (lastPlayingIconState != playing) {
            lastPlayingIconState = playing
            playPauseBtn.setImageResource(if (playing) R.drawable.ic_pause_filled_22 else R.drawable.ic_play_filled_22)
            BvComponents.tintIcon(playPauseBtn, ColorRole.OnMedia)
        }
    }

    private fun updateDanmakuToggleUi() {
        val on = danmakuView.isDanmakuEnabled
        danmakuToggleIcon.setImageResource(if (on) R.drawable.ic_player_danmaku_on_20 else R.drawable.ic_player_danmaku_off_20)
        danmakuToggleLabel.text = "弹幕"
        if (on) {
            BvComponents.tintIcon(danmakuToggleIcon, ColorRole.Accent)
            danmakuToggleLabel.setTextColor(BvTheme.PURE_WHITE)
        } else {
            val dimWhite = ColorUtils.setAlphaComponent(BvTheme.PURE_WHITE, 158)
            danmakuToggleIcon.setColorFilter(dimWhite)
            danmakuToggleLabel.setTextColor(dimWhite)
        }
    }

    private fun updateSpeedLabel() {
        val s = controller.currentPersistedSpeed()
        speedBtn.text = if (abs(s - 1.0f) < 0.01f) {
            "倍速"
        } else {
            "${s}×"
        }
    }

    private fun updateClockBattery() {
        statusClockView.text = clockFormat.format(Date())
        statusBatteryView.refresh(context)
    }

    fun setControlsVisible(visible: Boolean) {
        controlsVisible = visible
        controlsLayer.animate().setListener(null).cancel()
        val showControls = visible && !pinchOverlayHidden
        if (BvTheme.reduceMotion || !isAttachedToWindow) {
            controlsLayer.visibility = if (showControls) VISIBLE else INVISIBLE
            controlsLayer.alpha = if (showControls) 1f else 0f
        } else if (showControls) {
            if (controlsLayer.visibility != VISIBLE) {
                controlsLayer.alpha = 0f
                controlsLayer.visibility = VISIBLE
            }
            controlsLayer.animate()
                .alpha(1f)
                .setDuration(BvTheme.Motion.RELEASE_MS)
                .setInterpolator(DecelerateInterpolator())
                .start()
        } else {
            if (controlsLayer.visibility == VISIBLE) {
                controlsLayer.animate()
                    .alpha(0f)
                    .setDuration(BvTheme.Motion.RELEASE_MS)
                    .setInterpolator(DecelerateInterpolator())
                    .withEndAction {
                        if (!controlsVisible || pinchOverlayHidden) {
                            controlsLayer.visibility = INVISIBLE
                        }
                    }
                    .start()
            } else {
                controlsLayer.alpha = 0f
            }
        }
        updateFullscreenButtonsUi()
        updateMiniProgressVisibility()
        updatePlayPauseIcons()
        controlsVisibilityListener?.invoke(visible)
        if (visible) {
            updateProgressUi()
            val exo = controller.exoPlayer
            if (exo.isPlaying || exo.playbackState == Player.STATE_BUFFERING || (exo.playbackState == Player.STATE_READY && exo.duration > 0L && exo.bufferedPosition < exo.duration)) {
                mainHandler.removeCallbacks(tickRunnable)
                mainHandler.post(tickRunnable)
            }
            scheduleAutoHide()
        } else {
            cancelAutoHide()
        }
    }

    private fun scheduleAutoHide(
        delayMs: Long = if (initialAutoHidePending) INITIAL_AUTO_HIDE_MS else NORMAL_AUTO_HIDE_MS,
    ) {
        mainHandler.removeCallbacks(autoHideRunnable)
        if (controller.exoPlayer.isPlaying && !isScrubbing) {
            mainHandler.postDelayed(autoHideRunnable, delayMs)
        }
    }

    private fun cancelAutoHide() {
        mainHandler.removeCallbacks(autoHideRunnable)
    }

    override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
        if (popupBackdrop.visibility == VISIBLE) return false
        return false
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (popupBackdrop.visibility == VISIBLE) return true
        if (event.pointerCount > 1) return false
        tapDetector.onTouchEvent(event)

        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                gestureState = GestureState.IDLE
                downX = event.x
                downY = event.y
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                if (gestureState == GestureState.PINCHING || event.pointerCount > 1) {
                    return true
                }
                if (gestureState == GestureState.HOLDING_2X) {
                    return true
                }
                val dx = event.x - downX
                val dy = event.y - downY
                if (gestureState == GestureState.IDLE) {
                    if (abs(dx) > touchSlop && abs(dx) > abs(dy) * 1.2f) {
                        gestureState = GestureState.PANNING_H
                        panStartPosMs = controller.exoPlayer.currentPosition.coerceAtLeast(0L)
                        panTargetPosMs = panStartPosMs
                        cancelAutoHide()
                    } else if (abs(dy) > touchSlop && abs(dy) > abs(dx) * 1.2f) {
                        if (downX < width * 0.5f) {
                            gestureState = GestureState.PANNING_L
                            val lp = (context as? Activity)?.window?.attributes
                            panStartBrightness = lp?.screenBrightness?.takeIf { it >= 0f } ?: run {
                                try {
                                    (Settings.System.getInt(context.contentResolver, Settings.System.SCREEN_BRIGHTNESS, 128) / 255f)
                                        .coerceIn(0.05f, 1.0f)
                                } catch (_: Throwable) {
                                    0.5f
                                }
                            }
                        } else {
                            gestureState = GestureState.PANNING_R
                            val curHw = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
                            val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                            if (currentVolumeNorm < 0f || curHw != lastHwVolumeStep) {
                                currentVolumeNorm = (curHw.toFloat() / maxVol.toFloat()).coerceIn(0f, 1f)
                                lastHwVolumeStep = curHw
                            }
                            panStartVolumeNorm = currentVolumeNorm
                        }
                    }
                }

                when (gestureState) {
                    GestureState.PANNING_H -> {
                        val durMs = controller.exoPlayer.duration.coerceAtLeast(1000L)
                        val maxSpanMs = minOf(durMs, 180_000L)
                        val deltaMs = ((dx / width.coerceAtLeast(1).toFloat()) * maxSpanMs).toLong()
                        panTargetPosMs = (panStartPosMs + deltaMs).coerceIn(0L, durMs)
                        scrubber.updateProgress(panTargetPosMs, controller.exoPlayer.bufferedPosition, durMs)
                        curTimeView.text = BiliModels.formatDuration(panTargetPosMs / 1000L)
                        totalTimeView.text = BiliModels.formatDuration(durMs / 1000L)
                        showSeekPreview(panTargetPosMs, durMs)
                    }
                    GestureState.PANNING_L -> {
                        val frac = (-dy / (height * 0.65f).coerceAtLeast(1f))
                        val next = (panStartBrightness + frac).coerceIn(0.05f, 1.0f)
                        (context as? Activity)?.window?.let { win ->
                            val attrs = win.attributes
                            attrs.screenBrightness = next
                            win.attributes = attrs
                        }
                        val visualProgress = ((next - 0.05f) / 0.95f).coerceIn(0f, 1f)
                        showSideIndicator(leftSide = true, progress = visualProgress)
                    }
                    GestureState.PANNING_R -> {
                        val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                        val frac = (-dy / (height * 0.65f).coerceAtLeast(1f))
                        val nextNorm = (panStartVolumeNorm + frac).coerceIn(0f, 1f)
                        currentVolumeNorm = nextNorm
                        val hwStep = (nextNorm * maxVol.toFloat()).roundToInt().coerceIn(0, maxVol)
                        if (hwStep != audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)) {
                            audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, hwStep, 0)
                        }
                        lastHwVolumeStep = hwStep
                        controller.exoPlayer.volume = if (hwStep == 0) 0f else 1f
                        showSideIndicator(leftSide = false, progress = nextNorm)
                    }
                    else -> Unit
                }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                when (gestureState) {
                    GestureState.HOLDING_2X -> {
                        controller.endTemporary2x(holdingWasPlaying)
                        speedHudPill.stopAnimating()
                        speedHudPill.visibility = GONE
                    }
                    GestureState.PANNING_H -> {
                        seekScrimView.visibility = GONE
                        seekPreviewWrap.visibility = GONE
                        initialAutoHidePending = false
                        controller.seekTo(panTargetPosMs)
                        syncLoadingOverlay(250L)
                        scheduleAutoHide()
                    }
                    GestureState.PANNING_L, GestureState.PANNING_R -> {
                        mainHandler.removeCallbacks(hideSideBarRunnable)
                        mainHandler.postDelayed(hideSideBarRunnable, 550L)
                    }
                    else -> Unit
                }
                gestureState = GestureState.IDLE
            }
        }
        return true
    }

    private fun showSideIndicator(leftSide: Boolean, progress: Float) {
        mainHandler.removeCallbacks(hideSideBarRunnable)
        val lp = sideBarContainer.layoutParams as LayoutParams
        lp.gravity = Gravity.CENTER_VERTICAL or if (leftSide) Gravity.START else Gravity.END
        val hMargin = BvTheme.dp(if (isFullscreen) 84 else 24)
        lp.marginStart = if (leftSide) hMargin else 0
        lp.marginEnd = if (leftSide) 0 else hMargin
        sideBarContainer.layoutParams = lp

        val p = progress.coerceIn(0f, 1f)
        if (p <= 0.005f) {
            sideBarFill.visibility = GONE
        } else {
            sideBarFill.visibility = VISIBLE
            val fillLp = sideBarFill.layoutParams as LayoutParams
            fillLp.height = (BvTheme.dp(110) * p).roundToInt().coerceAtLeast(1)
            sideBarFill.layoutParams = fillLp
        }
        sideBarContainer.visibility = VISIBLE
    }

    private var lastSeekSpriteKey: Long = Long.MIN_VALUE
    private val inFlightSpriteSheets = HashSet<Int>()
    private var seekCropBmp: Bitmap? = null
    private var seekCropCanvas: android.graphics.Canvas? = null
    private val seekCropSrcRect = Rect()
    private val seekCropDstRect = Rect()

    private fun showSeekPreview(targetMs: Long, durMs: Long) {
        val cur = BiliModels.formatDuration(targetMs / 1000L)
        val tot = BiliModels.formatDuration(durMs / 1000L)
        val sb = android.text.SpannableString("$cur / $tot")
        sb.setSpan(android.text.style.ForegroundColorSpan(BvTheme.color(ColorRole.PlayerMenuMutedText)), cur.length, sb.length, android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        seekPreviewTime.text = sb
        seekScrimView.visibility = VISIBLE
        seekPreviewWrap.visibility = VISIBLE
        val vs = videoshotData ?: return
        val targetSec = (targetMs / 1000L).toInt()
        var frameIdx = vs.indexSec.indexOfLast { it <= targetSec }
        if (frameIdx < 0) frameIdx = 0
        val perSheet = (vs.imgXLen * vs.imgYLen).coerceAtLeast(1)
        val sheetIdx = frameIdx / perSheet
        if (sheetIdx !in vs.images.indices) return
        val inSheet = frameIdx % perSheet
        val row = inSheet / vs.imgXLen
        val col = inSheet % vs.imgXLen
        val spriteKey = (sheetIdx.toLong() shl 32) or ((row and 0xFFFF).toLong() shl 16) or (col and 0xFFFF).toLong()

        val cached = spriteCache[sheetIdx]
        if (cached != null) {
            if (lastSeekSpriteKey != spriteKey) {
                lastSeekSpriteKey = spriteKey
                applySpriteCrop(cached, vs, row, col)
            }
        } else if (inFlightSpriteSheets.add(sheetIdx)) {
            BvImageLoader.fetchDrawable(context, vs.images[sheetIdx], vs.imgXLen * vs.imgXSize, vs.imgYLen * vs.imgYSize) { dr ->
                inFlightSpriteSheets.remove(sheetIdx)
                val bmp = (dr as? BitmapDrawable)?.bitmap ?: return@fetchDrawable
                spriteCache[sheetIdx] = bmp
                if (seekPreviewWrap.visibility == VISIBLE) {
                    lastSeekSpriteKey = spriteKey
                    applySpriteCrop(bmp, vs, row, col)
                }
            }
        }
    }

    private fun applySpriteCrop(sheet: Bitmap, vs: VideoshotData, row: Int, col: Int) {
        val cellW = sheet.width / vs.imgXLen
        val cellH = sheet.height / vs.imgYLen
        val x = (col * cellW).coerceIn(0, (sheet.width - cellW).coerceAtLeast(0))
        val y = (row * cellH).coerceIn(0, (sheet.height - cellH).coerceAtLeast(0))
        val w = cellW.coerceAtMost(sheet.width - x)
        val h = cellH.coerceAtMost(sheet.height - y)
        if (w > 0 && h > 0) {
            var dst = seekCropBmp
            var c = seekCropCanvas
            if (dst == null || dst.isRecycled || dst.width != w || dst.height != h || c == null) {
                dst = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                c = android.graphics.Canvas(dst)
                seekCropBmp = dst
                seekCropCanvas = c
            }
            seekCropSrcRect.set(x, y, x + w, y + h)
            seekCropDstRect.set(0, 0, w, h)
            c.drawBitmap(sheet, seekCropSrcRect, seekCropDstRect, null)
            seekPreviewImage.setImageBitmap(dst)
            seekPreviewImage.invalidate()
        }
    }

    private fun showQualityMenu() {
        val snap = latestSnapshot ?: return
        val list = snap.acceptQuality
        if (list.isEmpty()) return
        val items = list.map { qn ->
            val label = when (qn) {
                127 -> "8K"
                126 -> "杜比视界"
                125 -> "HDR"
                120 -> "4K"
                116 -> "1080P60"
                112 -> "1080P+"
                80 -> "1080P"
                74 -> "720P60"
                64 -> "720P"
                32 -> "480P"
                16 -> "360P"
                else -> "${qn}P"
            }
            Triple(label, qn == snap.quality) {
                controller.switchQuality(qn)
                dismissPopupMenu()
            }
        }
        showCenteredMenu(items, anchorView = qualityBtn)
    }

    private fun showSpeedMenu() {
        val speeds = listOf(0.5f, 0.75f, 1.0f, 1.25f, 1.5f, 2.0f)
        val cur = controller.currentPersistedSpeed()
        val items = speeds.map { s ->
            Triple("${s}×", abs(cur - s) < 0.01f) {
                controller.setSpeed(s)
                updateSpeedLabel()
                dismissPopupMenu()
            }
        }
        showCenteredMenu(items, anchorView = speedBtn)
    }

    private fun showPartsMenu() {
        if (partsList.size <= 1) return
        val items = partsList.map { part ->
            Triple("P${part.page} ${part.title}", part.cid == currentPartCid) {
                if (part.cid != currentPartCid) {
                    currentPartCid = part.cid
                    partBtn.text = "P${part.page}"
                    controller.switchPart(part.cid)
                }
                dismissPopupMenu()
            }
        }
        showCenteredMenu(items, anchorView = partBtn, widthDp = 220)
    }

    private fun showSubtitleMenu() {
        val tracks = subtitleView.availableTracks()
        val active = subtitleView.activeTrackIndex()
        val items = ArrayList<Triple<String, Boolean, () -> Unit>>()
        items.add(Triple("关闭字幕", active < 0) {
            subtitleView.selectTrack(-1, userInitiated = true)
            updateSubtitleButtonHighlight()
            dismissPopupMenu()
        })
        tracks.forEachIndexed { idx, t ->
            items.add(Triple(t.langDoc, idx == active) {
                subtitleView.selectTrack(idx, userInitiated = true)
                updateSubtitleButtonHighlight()
                dismissPopupMenu()
            })
        }
        showCenteredMenu(items, anchorView = subtitleBtn)
    }

    private fun showStatsHud() {
        statsHudCard.animate().setListener(null).cancel()
        statsHudCard.translationX = 0f
        statsHudCard.translationY = 0f
        statsHudCard.visibility = VISIBLE
        statsHudCard.bringToFront()
        refreshStatsHud(force = true)
        if (BvTheme.reduceMotion || !isAttachedToWindow) {
            statsHudCard.alpha = 1f
            statsHudCard.scaleX = 1f
            statsHudCard.scaleY = 1f
            return
        }
        statsHudCard.alpha = 0f
        statsHudCard.scaleX = 0.94f
        statsHudCard.scaleY = 0.94f
        statsHudCard.animate()
            .alpha(1f)
            .scaleX(1f)
            .scaleY(1f)
            .setDuration(BvTheme.Motion.RELEASE_MS)
            .setInterpolator(DecelerateInterpolator())
            .start()
    }

    private fun hideStatsHud() {
        statsHudCard.animate().setListener(null).cancel()
        if (statsHudCard.visibility != VISIBLE) return
        if (BvTheme.reduceMotion || !isAttachedToWindow) {
            statsHudCard.visibility = GONE
            statsHudCard.alpha = 1f
            statsHudCard.scaleX = 1f
            statsHudCard.scaleY = 1f
            return
        }
        statsHudCard.animate()
            .alpha(0f)
            .scaleX(0.94f)
            .scaleY(0.94f)
            .setDuration(BvTheme.Motion.RELEASE_MS)
            .setInterpolator(DecelerateInterpolator())
            .withEndAction {
                statsHudCard.visibility = GONE
                statsHudCard.alpha = 1f
                statsHudCard.scaleX = 1f
                statsHudCard.scaleY = 1f
            }
            .start()
    }

    private fun showMoreMenu() {
        cancelAutoHide()
        applyRightInsetLayout()
        rebuildSettingsDrawer()
        settingsDrawerDismissAnimating = false
        settingsDrawerScroll.scrollTo(0, 0)
        settingsDrawerCard.applyTheme()
        settingsDrawerBackdrop.animate().setListener(null).cancel()
        settingsDrawerCard.animate().setListener(null).cancel()
        mainHandler.removeCallbacks(settingsGlassRefreshRunnable)
        settingsDrawerCard.resetSurfaceCopyFlag()
        settingsDrawerBackdrop.visibility = VISIBLE
        OneShotPreDrawListener.add(settingsDrawerCard) {
            if (settingsDrawerBackdrop.visibility == VISIBLE) {
                captureGlassCardFromVideo(settingsDrawerCard)
                mainHandler.postDelayed(settingsGlassRefreshRunnable, 50L)
            }
        }
        if (BvTheme.reduceMotion || !isAttachedToWindow) {
            settingsDrawerBackdrop.alpha = 1f
            settingsDrawerCard.alpha = 1f
            settingsDrawerCard.translationX = 0f
            return
        }
        settingsDrawerBackdrop.alpha = 0f
        settingsDrawerCard.alpha = 0f
        settingsDrawerCard.translationX = BvTheme.dpF(28f)
        settingsDrawerBackdrop.animate()
            .alpha(1f)
            .setDuration(BvTheme.Motion.RELEASE_MS)
            .start()
        settingsDrawerCard.animate()
            .translationX(0f)
            .alpha(1f)
            .setDuration(BvTheme.Motion.PANEL_MS)
            .setInterpolator(PathInterpolator(0.22f, 1f, 0.36f, 1f))
            .start()
    }

    private fun dismissSettingsDrawer() {
        settingsDrawerDismissAnimating = false
        initialAutoHidePending = false
        mainHandler.removeCallbacks(settingsGlassRefreshRunnable)
        settingsDrawerBackdrop.animate().setListener(null).cancel()
        settingsDrawerCard.animate().setListener(null).cancel()
        if (settingsDrawerBackdrop.visibility != VISIBLE) {
            settingsDrawerCard.resetSurfaceCopyFlag()
            scheduleAutoHide()
            return
        }
        if (BvTheme.reduceMotion || !isAttachedToWindow) {
            settingsDrawerBackdrop.visibility = GONE
            settingsDrawerBackdrop.alpha = 1f
            settingsDrawerCard.alpha = 1f
            settingsDrawerCard.translationX = 0f
            settingsDrawerCard.resetSurfaceCopyFlag()
            scheduleAutoHide()
            return
        }
        settingsDrawerBackdrop.animate()
            .alpha(0f)
            .setDuration(BvTheme.Motion.RELEASE_MS)
            .start()
        settingsDrawerCard.animate()
            .translationX(BvTheme.dpF(28f))
            .alpha(0f)
            .setDuration(BvTheme.Motion.RELEASE_MS)
            .setInterpolator(PathInterpolator(0.22f, 1f, 0.36f, 1f))
            .withEndAction {
                settingsDrawerBackdrop.visibility = GONE
                settingsDrawerBackdrop.alpha = 1f
                settingsDrawerCard.alpha = 1f
                settingsDrawerCard.translationX = 0f
                settingsDrawerCard.resetSurfaceCopyFlag()
            }
            .start()
        scheduleAutoHide()
    }

    private fun rebuildSettingsDrawer() {
        settingsDrawerContent.removeAllViews()

        fun createMoreCard(): LinearLayout {
            return LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                background = BvComponents.roundedBg(ColorRole.PlayerMenuScrim, BvTheme.Radius.CONTROL, ColorRole.PlayerMenuBorder)
            }
        }

        fun <T> createSegmentedStrip(
            options: List<Pair<String, T>>,
            current: T,
            onPick: (T) -> Unit,
        ): FrameLayout {
            val host = FrameLayout(context).apply {
                val pad = BvTheme.dp(2)
                setPadding(pad, pad, pad, pad)
                background = BvComponents.roundedBg(ColorRole.PlayerMenuScrim, 7f, ColorRole.PlayerMenuBorder)
            }
            val selectionPill = View(context).apply {
                isClickable = false
                isFocusable = false
                background = BvComponents.roundedBg(ColorRole.Accent, 5f)
            }
            val row = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
            }
            val segments = ArrayList<TextView>(options.size)
            var activeIdx = options.indexOfFirst { it.second == current }.coerceAtLeast(0)
            var pillAnim: ValueAnimator? = null
            var curPillX = 0f
            var curPillW = 0f
            var placed = false

            fun styleSegments() {
                segments.forEachIndexed { idx, seg ->
                    val selected = idx == activeIdx
                    seg.setBackgroundColor(Color.TRANSPARENT)
                    BvTheme.applyText(
                        seg,
                        TextRole.Micro,
                        if (selected) ColorRole.OnAccent else ColorRole.PlayerMenuText,
                    )
                    seg.typeface = if (selected) BvTheme.semiboldTypeface() else android.graphics.Typeface.DEFAULT
                }
            }

            fun applyPill(x: Float, wPx: Float, hPx: Int) {
                curPillX = x
                curPillW = wPx
                val wi = wPx.toInt().coerceAtLeast(1)
                val lp = (selectionPill.layoutParams as? FrameLayout.LayoutParams)
                    ?: FrameLayout.LayoutParams(wi, hPx, Gravity.TOP or Gravity.START)
                if (lp.width != wi || lp.height != hPx) {
                    lp.width = wi
                    lp.height = hPx
                    selectionPill.layoutParams = lp
                }
                selectionPill.translationX = x
            }

            fun movePill(animated: Boolean) {
                val target = segments.getOrNull(activeIdx) ?: return
                if (target.width <= 0 || target.height <= 0) return
                val tx = target.left.toFloat()
                val tw = target.width.toFloat().coerceAtLeast(1f)
                val th = target.height.coerceAtLeast(1)
                if (!animated || !placed || BvTheme.reduceMotion || !host.isAttachedToWindow) {
                    pillAnim?.cancel()
                    applyPill(tx, tw, th)
                    placed = true
                    return
                }
                val sx = curPillX
                val sw = curPillW
                pillAnim?.cancel()
                pillAnim = ValueAnimator.ofFloat(0f, 1f).apply {
                    duration = 240L
                    interpolator = PathInterpolator(0.22f, 1f, 0.36f, 1f)
                    addUpdateListener { a ->
                        val f = a.animatedFraction
                        applyPill(sx + (tx - sx) * f, sw + (tw - sw) * f, th)
                    }
                    start()
                }
            }

            options.forEachIndexed { idx, (label, value) ->
                val seg = TextView(context).apply {
                    text = label
                    gravity = Gravity.CENTER
                    maxLines = 1
                    setBackgroundColor(Color.TRANSPARENT)
                    setOnClickListener {
                        if (activeIdx != idx) {
                            activeIdx = idx
                            styleSegments()
                            movePill(animated = true)
                            onPick(value)
                        }
                    }
                }
                segments.add(seg)
                row.addView(seg, LinearLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, 1f).apply {
                    if (idx < options.size - 1) marginEnd = BvTheme.dp(2)
                })
            }

            host.addView(selectionPill, FrameLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, Gravity.TOP or Gravity.START))
            host.addView(row, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            row.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
                if (pillAnim == null) movePill(animated = false)
            }
            styleSegments()
            host.post { movePill(animated = false) }
            return host
        }

        fun createDanmakuRow(label: String, control: View): LinearLayout {
            return LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                minimumHeight = BvTheme.dp(34)
                setPadding(BvTheme.dp(10), 0, BvTheme.dp(10), 0)
                val titleTv = TextView(context).apply {
                    text = label
                    BvTheme.applyText(this, TextRole.Meta, ColorRole.PlayerMenuMutedText)
                }
                addView(titleTv, LinearLayout.LayoutParams(BvTheme.dp(58), LayoutParams.WRAP_CONTENT))
                addView(control, LinearLayout.LayoutParams(0, BvTheme.dp(26), 1f).apply {
                    marginStart = BvTheme.dp(6)
                })
            }
        }

        fun addSectionHeader(title: String, trailingBtn: View? = null) {
            val row = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(BvTheme.dp(4), BvTheme.dp(10), BvTheme.dp(4), BvTheme.dp(6))
            }
            val tv = TextView(context).apply {
                text = title
                BvTheme.applyText(this, TextRole.Micro, ColorRole.PlayerMenuMutedText)
            }
            row.addView(tv, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            if (trailingBtn != null) row.addView(trailingBtn)
            settingsDrawerContent.addView(row, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        }

        // Top Header: "更多设置" + Close + Hairline Divider
        val headerRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val title = TextView(context).apply {
            text = "更多设置"
            BvTheme.applyText(this, TextRole.Button, ColorRole.PlayerMenuText)
        }
        headerRow.addView(title, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f).apply {
            marginStart = BvTheme.dp(2)
        })
        val close = BvComponents.createIconView(context, R.drawable.ic_close_16, 16, ColorRole.PlayerMenuText).apply {
            setPadding(BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { dismissSettingsDrawer() }
        }
        headerRow.addView(close, LinearLayout.LayoutParams(BvTheme.dp(34), BvTheme.dp(34)))
        settingsDrawerContent.addView(headerRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        val headerDivider = View(context).apply {
            setBackgroundColor(BvTheme.color(ColorRole.PlayerMenuBorder))
        }
        settingsDrawerContent.addView(headerDivider, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 1).apply {
            topMargin = BvTheme.dp(4)
            bottomMargin = BvTheme.dp(10)
        })

        // Section 1: Background playback + Video Statistics row (aligned with iPad bgCard)
        val topCard = createMoreCard()
        val bgRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(12), BvTheme.dp(9), BvTheme.dp(10), BvTheme.dp(9))
        }
        val bgIcon = BvComponents.createIconView(context, R.drawable.ic_headphones_18, 18, ColorRole.PlayerMenuMutedText)
        bgRow.addView(bgIcon, LinearLayout.LayoutParams(BvTheme.dp(18), BvTheme.dp(18)).apply {
            marginEnd = BvTheme.dp(10)
        })
        val bgTextCol = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }
        val bgTitle = TextView(context).apply {
            text = "后台播放（听视频）"
            BvTheme.applyText(this, TextRole.Meta, ColorRole.PlayerMenuText)
            setTypeface(typeface, android.graphics.Typeface.BOLD)
        }
        val bgSub = TextView(context).apply {
            val over = BvPlaybackService.perVideoBackgroundOverride
            text = if (over != null) "仅对本视频生效" else "切出后台继续播放音频"
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            BvTheme.applyText(this, TextRole.Micro, ColorRole.PlayerMenuMutedText)
        }
        bgTextCol.addView(bgTitle)
        bgTextCol.addView(bgSub, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(2)
        })
        bgRow.addView(bgTextCol, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f).apply {
            marginEnd = BvTheme.dp(8)
        })
        val bgSwitch = BvSwitchView(context).apply {
            forceDarkSurface = true
            setChecked(BvPlaybackService.effectiveBackgroundPlayEnabled(), animated = false)
            onCheckedChangeListener = { enabled ->
                BvPlaybackService.perVideoBackgroundOverride = enabled
                rebuildSettingsDrawer()
            }
        }
        bgRow.addView(bgSwitch)
        topCard.addView(bgRow)

        val bgDivider = View(context).apply { setBackgroundColor(BvTheme.color(ColorRole.PlayerMenuBorder)) }
        topCard.addView(bgDivider, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 1).apply {
            marginStart = BvTheme.dp(12)
            marginEnd = BvTheme.dp(12)
        })

        val statsRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = BvTheme.dp(40)
            setPadding(BvTheme.dp(12), BvTheme.dp(8), BvTheme.dp(10), BvTheme.dp(8))
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                val showNext = statsHudCard.visibility != VISIBLE
                dismissSettingsDrawer()
                if (showNext) showStatsHud() else hideStatsHud()
            }
        }
        val statsRowTitle = TextView(context).apply {
            text = "视频统计信息"
            BvTheme.applyText(this, TextRole.Meta, ColorRole.PlayerMenuText)
        }
        statsRow.addView(statsRowTitle, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        if (statsHudCard.visibility == VISIBLE) {
            val activeBadge = TextView(context).apply {
                text = "已开启"
                BvTheme.applyText(this, TextRole.Micro, ColorRole.PlayerMenuSelectedText)
            }
            statsRow.addView(activeBadge, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
                marginEnd = BvTheme.dp(4)
            })
        }
        val statsChevron = BvComponents.createIconView(context, R.drawable.ic_chevron_right_16, 14, ColorRole.PlayerMenuMutedText)
        statsRow.addView(statsChevron, LinearLayout.LayoutParams(BvTheme.dp(14), BvTheme.dp(14)))
        topCard.addView(statsRow)
        settingsDrawerContent.addView(topCard, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        // Section 2: Audio loudness normalization ("音效 · 音量均衡")
        addSectionHeader("音效 · 音量均衡")
        val audioCard = createMoreCard().apply {
            setPadding(BvTheme.dp(10), BvTheme.dp(10), BvTheme.dp(10), BvTheme.dp(10))
        }
        fun loudnessSummary(mode: String): String = controller.loudnessStatusSummary(mode)
        val audioDesc = TextView(context).apply {
            text = loudnessSummary(BvPlaybackSettings.loudnessMode)
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
            BvTheme.applyText(this, TextRole.Micro, ColorRole.PlayerMenuMutedText)
        }
        val loudnessStrip = createSegmentedStrip(
            listOf(
                "标准" to BvPlaybackSettings.LOUDNESS_STANDARD,
                "高动态" to BvPlaybackSettings.LOUDNESS_HIGH,
                "关闭" to BvPlaybackSettings.LOUDNESS_OFF,
            ),
            BvPlaybackSettings.loudnessMode,
        ) { mode ->
            controller.setLoudnessMode(mode)
            audioDesc.text = loudnessSummary(mode)
        }
        audioCard.addView(loudnessStrip, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(28)))
        audioCard.addView(audioDesc, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(8)
        })
        settingsDrawerContent.addView(audioCard, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        // Section 3: Danmaku settings + "恢复默认"
        val resetDmBtn = TextView(context).apply {
            text = "恢复默认"
            setPadding(BvTheme.dp(6), BvTheme.dp(2), 0, BvTheme.dp(2))
            BvTheme.applyText(this, TextRole.Micro, ColorRole.AccentText)
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                BvPlaybackSettings.resetDanmakuDefaults()
                danmakuView.syncFromPrefs()
                controller.applyDanmakuSettingsFromPrefs()
                updateDanmakuToggleUi()
                rebuildSettingsDrawer()
            }
        }
        addSectionHeader("弹幕设置", trailingBtn = resetDmBtn)

        val danmakuCard = createMoreCard().apply {
            setPadding(0, BvTheme.dp(6), 0, BvTheme.dp(6))
        }
        val toggleRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = BvTheme.dp(36)
            setPadding(BvTheme.dp(10), 0, BvTheme.dp(10), 0)
        }
        val toggleLabel = TextView(context).apply {
            text = "弹幕开关"
            BvTheme.applyText(this, TextRole.Meta, ColorRole.PlayerMenuMutedText)
        }
        val toggleSwitch = BvSwitchView(context).apply {
            forceDarkSurface = true
            setChecked(danmakuView.isDanmakuEnabled, animated = false)
            onCheckedChangeListener = { enabled ->
                BvPlaybackSettings.danmakuEnabled = enabled
                danmakuView.setDanmakuEnabled(enabled)
                updateDanmakuToggleUi()
            }
        }
        toggleRow.addView(toggleLabel, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        toggleRow.addView(toggleSwitch)
        danmakuCard.addView(toggleRow)

        val areaBucket = when {
            danmakuView.displayAreaPercent <= 25 -> 25
            danmakuView.displayAreaPercent <= 50 -> 50
            danmakuView.displayAreaPercent <= 75 -> 75
            else -> 100
        }
        danmakuCard.addView(
            createDanmakuRow(
                "显示区域",
                createSegmentedStrip(
                    listOf("1/4" to 25, "1/2" to 50, "3/4" to 75, "全屏" to 100),
                    areaBucket,
                ) { area ->
                    danmakuView.updateSettings(area = area)
                },
            ),
        )

        val opacityRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = BvTheme.dp(34)
            setPadding(BvTheme.dp(10), 0, BvTheme.dp(10), 0)
        }
        val opacityLabel = TextView(context).apply {
            text = "透明度"
            BvTheme.applyText(this, TextRole.Meta, ColorRole.PlayerMenuMutedText)
        }
        val opacityVal = TextView(context).apply {
            text = "${danmakuView.opacityPercent}%"
            gravity = Gravity.END
            BvTheme.applyText(this, TextRole.Micro, ColorRole.PlayerMenuMutedText, monospacedDigits = true)
        }
        val opacitySlider = BvPlayerSliderView(context, 20, 100, danmakuView.opacityPercent) { pct ->
            opacityVal.text = "${pct}%"
            danmakuView.updateSettings(opacity = pct)
        }
        opacityRow.addView(opacityLabel, LinearLayout.LayoutParams(BvTheme.dp(58), LayoutParams.WRAP_CONTENT))
        opacityRow.addView(opacitySlider, LinearLayout.LayoutParams(0, BvTheme.dp(28), 1f).apply {
            marginStart = BvTheme.dp(6)
            marginEnd = BvTheme.dp(6)
        })
        opacityRow.addView(opacityVal, LinearLayout.LayoutParams(BvTheme.dp(38), LayoutParams.WRAP_CONTENT))
        danmakuCard.addView(opacityRow)

        val fontBucket = when {
            danmakuView.fontScalePercent <= 92 -> 85
            danmakuView.fontScalePercent >= 112 -> 120
            else -> 100
        }
        danmakuCard.addView(
            createDanmakuRow(
                "字号",
                createSegmentedStrip(
                    listOf("小" to 85, "标准" to 100, "大" to 120),
                    fontBucket,
                ) { scale ->
                    danmakuView.updateSettings(fontScale = scale)
                },
            ),
        )

        val speedBucket = when {
            BvPlaybackSettings.danmakuSpeed <= 85 -> 75
            BvPlaybackSettings.danmakuSpeed <= 112 -> 100
            BvPlaybackSettings.danmakuSpeed <= 135 -> 125
            else -> 150
        }
        danmakuCard.addView(
            createDanmakuRow(
                "速度",
                createSegmentedStrip(
                    listOf("慢" to 75, "1.0×" to 100, "1.25×" to 125, "快" to 150),
                    speedBucket,
                ) { spd ->
                    BvPlaybackSettings.danmakuSpeed = spd
                    controller.applyDanmakuSettingsFromPrefs()
                },
            ),
        )

        danmakuCard.addView(
            createDanmakuRow(
                "密度",
                createSegmentedStrip(
                    listOf("少" to 0, "标准" to 1, "多" to 2),
                    danmakuView.densityPercent.coerceIn(0, 2),
                ) { densityLevel ->
                    danmakuView.updateSettings(densityLevel = densityLevel)
                },
            ),
        )

        settingsDrawerContent.addView(danmakuCard, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
    }

    private fun showCenteredMenu(
        items: List<Triple<String, Boolean, () -> Unit>>,
        anchorView: View? = null,
        widthDp: Int = 144,
    ) {
        cancelAutoHide()
        popupMenuList.removeAllViews()
        val lp = popupMenuCard.layoutParams as LayoutParams
        val menuW = BvTheme.dp(widthDp)
        lp.width = menuW
        lp.height = LayoutParams.WRAP_CONTENT
        if (anchorView != null && width > 0) {
            val rect = Rect(0, 0, anchorView.width, anchorView.height)
            try {
                offsetDescendantRectToMyCoords(anchorView, rect)
                lp.gravity = Gravity.BOTTOM or Gravity.START
                val minMargin = BvTheme.dp(12)
                val maxMargin = (width - menuW - minMargin).coerceAtLeast(minMargin)
                val targetLeft = (rect.exactCenterX() - menuW * 0.5f).roundToInt().coerceIn(minMargin, maxMargin)
                lp.leftMargin = targetLeft
                lp.marginStart = targetLeft
                lp.rightMargin = 0
                lp.marginEnd = 0
                lp.bottomMargin = (height - rect.top + BvTheme.dp(8)).coerceAtLeast(BvTheme.dp(52))
            } catch (_: Throwable) {
                lp.gravity = Gravity.BOTTOM or Gravity.END
                lp.leftMargin = 0
                lp.marginStart = 0
                lp.rightMargin = 0
                lp.bottomMargin = BvTheme.dp(56)
                lp.marginEnd = BvTheme.dp(14) + rightDrawerInsetPx()
            }
        } else {
            lp.gravity = Gravity.BOTTOM or Gravity.END
            lp.leftMargin = 0
            lp.marginStart = 0
            lp.rightMargin = 0
            lp.bottomMargin = BvTheme.dp(56)
            lp.marginEnd = BvTheme.dp(14) + rightDrawerInsetPx()
        }
        popupMenuCard.layoutParams = lp
        popupMenuCard.applyTheme()

        for ((label, selected, action) in items) {
            val row = TextView(context).apply {
                text = label
                gravity = Gravity.CENTER
                minHeight = BvTheme.dp(40)
                setPadding(BvTheme.dp(12), BvTheme.dp(7), BvTheme.dp(12), BvTheme.dp(7))
                BvTheme.applyText(
                    this,
                    TextRole.PlayerMenu,
                    if (selected) ColorRole.PlayerMenuSelectedText else ColorRole.PlayerMenuText,
                )
                background = if (selected) {
                    BvComponents.roundedBg(ColorRole.PlayerMenuSelectedBg, BvTheme.Radius.CONTROL)
                } else null
                setOnClickListener { action() }
            }
            popupMenuList.addView(row, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        }
        popupBackdrop.animate().setListener(null).cancel()
        popupMenuCard.animate().setListener(null).cancel()
        mainHandler.removeCallbacks(popupGlassRefreshRunnable)
        popupMenuCard.resetSurfaceCopyFlag()
        popupBackdrop.visibility = VISIBLE
        OneShotPreDrawListener.add(popupMenuCard) {
            if (popupBackdrop.visibility == VISIBLE) {
                captureGlassCardFromVideo(popupMenuCard)
                mainHandler.postDelayed(popupGlassRefreshRunnable, 50L)
            }
        }
        if (BvTheme.reduceMotion || !isAttachedToWindow) {
            popupBackdrop.alpha = 1f
            popupMenuCard.alpha = 1f
            popupMenuCard.scaleX = 1f
            popupMenuCard.scaleY = 1f
            return
        }
        popupBackdrop.alpha = 0f
        popupMenuCard.alpha = 0f
        popupMenuCard.scaleX = 0.92f
        popupMenuCard.scaleY = 0.92f
        popupBackdrop.animate().alpha(1f).setDuration(BvTheme.Motion.RELEASE_MS).start()
        popupMenuCard.animate()
            .alpha(1f)
            .scaleX(1f)
            .scaleY(1f)
            .setDuration(BvTheme.Motion.RELEASE_MS)
            .setInterpolator(DecelerateInterpolator())
            .start()
    }

    private fun dismissPopupMenu() {
        initialAutoHidePending = false
        mainHandler.removeCallbacks(popupGlassRefreshRunnable)
        popupBackdrop.animate().setListener(null).cancel()
        popupMenuCard.animate().setListener(null).cancel()
        if (popupBackdrop.visibility != VISIBLE) {
            popupMenuCard.resetSurfaceCopyFlag()
            scheduleAutoHide()
            return
        }
        if (BvTheme.reduceMotion || !isAttachedToWindow) {
            popupBackdrop.visibility = GONE
            popupBackdrop.alpha = 1f
            popupMenuCard.alpha = 1f
            popupMenuCard.scaleX = 1f
            popupMenuCard.scaleY = 1f
            popupMenuCard.resetSurfaceCopyFlag()
            scheduleAutoHide()
            return
        }
        popupBackdrop.animate().alpha(0f).setDuration(BvTheme.Motion.RELEASE_MS).start()
        popupMenuCard.animate()
            .alpha(0f)
            .scaleX(0.92f)
            .scaleY(0.92f)
            .setDuration(BvTheme.Motion.RELEASE_MS)
            .setInterpolator(DecelerateInterpolator())
            .withEndAction {
                popupBackdrop.visibility = GONE
                popupBackdrop.alpha = 1f
                popupMenuCard.alpha = 1f
                popupMenuCard.scaleX = 1f
                popupMenuCard.scaleY = 1f
                popupMenuCard.resetSurfaceCopyFlag()
            }
            .start()
        scheduleAutoHide()
    }

    override fun onDetachedFromWindow() {
        restoreSystemBrightness()
        mainHandler.removeCallbacks(popupGlassRefreshRunnable)
        mainHandler.removeCallbacks(settingsGlassRefreshRunnable)
        popupMenuCard.resetSurfaceCopyFlag()
        settingsDrawerCard.resetSurfaceCopyFlag()
        speedHudPill.stopAnimating()
        stopTicking()
        scope.cancel()
        super.onDetachedFromWindow()
    }
}

/**
 * Continuous pill-thumb slider for player danmaku settings matching iOS UISlider feel.
 */
@SuppressLint("ClickableViewAccessibility")
private class BvPlayerSliderView(
    context: Context,
    private val minValue: Int,
    private val maxValue: Int,
    initialValue: Int,
    private val onValueChanged: (Int) -> Unit,
) : View(context) {
    private var currentValue = initialValue.coerceIn(minValue, maxValue)
    private val trackPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = ColorUtils.setAlphaComponent(BvTheme.PURE_WHITE, 56)
        strokeCap = Paint.Cap.ROUND
    }
    private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = BvTheme.color(ColorRole.Accent)
        strokeCap = Paint.Cap.ROUND
    }
    private val thumbPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = BvTheme.PURE_WHITE
    }

    override fun onDraw(canvas: Canvas) {
        val pad = BvTheme.dpF(8f)
        val cy = height * 0.5f
        val barH = BvTheme.dpF(3.5f)
        val left = pad
        val right = (width - pad).coerceAtLeast(left + 1f)
        val span = (maxValue - minValue).coerceAtLeast(1)
        val frac = ((currentValue - minValue).toFloat() / span.toFloat()).coerceIn(0f, 1f)
        val tx = left + (right - left) * frac
        trackPaint.strokeWidth = barH
        fillPaint.strokeWidth = barH
        canvas.drawLine(left, cy, right, cy, trackPaint)
        canvas.drawLine(left, cy, tx, cy, fillPaint)
        canvas.drawCircle(tx, cy, BvTheme.dpF(6.5f), thumbPaint)
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        parent?.requestDisallowInterceptTouchEvent(true)
        val pad = BvTheme.dpF(8f)
        val spanPx = (width - pad * 2f).coerceAtLeast(1f)
        val frac = ((event.x - pad) / spanPx).coerceIn(0f, 1f)
        val next = minValue + ((maxValue - minValue) * frac + 0.5f).toInt()
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_MOVE, MotionEvent.ACTION_UP -> {
                if (next != currentValue) {
                    currentValue = next
                    invalidate()
                    onValueChanged(next)
                }
                return true
            }
        }
        return super.onTouchEvent(event)
    }
}

/**
 * 92x30dp custom-drawn progressive 3-chevron 2x speed capsule (`▸▸▸ 倍速中`) matching iOS 0.9.28.
 */
private class BvSpeedHudView(context: Context) : View(context) {
    private val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = BvTheme.color(ColorRole.PlayerSpeedHudBg) }
    private val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = BvTheme.dpF(1f)
        color = BvTheme.color(ColorRole.PlayerMenuBorder)
    }
    private val chevronPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = BvTheme.color(ColorRole.PlayerMenuText)
        style = Paint.Style.FILL
    }
    private val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = BvTheme.color(ColorRole.PlayerMenuText)
        textSize = BvTheme.spF(12f)
    }
    private val path = Path()
    private var stepBucket = 0
    private var running = false
    private val frameTick = object : Runnable {
        override fun run() {
            if (!running || !isAttachedToWindow) return
            stepBucket = (stepBucket + 1) % 10
            invalidate()
            postDelayed(this, 85L)
        }
    }

    fun startAnimating() {
        removeCallbacks(frameTick)
        running = true
        stepBucket = 0
        invalidate()
        postDelayed(frameTick, 85L)
    }

    fun stopAnimating() {
        running = false
        removeCallbacks(frameTick)
    }

    override fun onDetachedFromWindow() {
        stopAnimating()
        super.onDetachedFromWindow()
    }

    override fun onDraw(canvas: Canvas) {
        val r = height * 0.5f
        canvas.drawRoundRect(0f, 0f, width.toFloat(), height.toFloat(), r, r, bgPaint)
        canvas.drawRoundRect(0.5f, 0.5f, width - 0.5f, height - 0.5f, r, r, borderPaint)

        val startX = BvTheme.dpF(12f)
        val cy = height * 0.5f
        val chevW = BvTheme.dpF(5f)
        val chevH = BvTheme.dpF(7f)
        val step = BvTheme.dpF(7f)
        val phase = stepBucket * 0.3f
        for (i in 0 until 3) {
            val activeDist = kotlin.math.abs((phase % 3f) - i)
            val alpha = (255 * (1f - (activeDist / 1.8f).coerceIn(0f, 0.7f))).toInt()
            chevronPaint.alpha = alpha
            val x = startX + i * step
            path.reset()
            path.moveTo(x, cy - chevH * 0.5f)
            path.lineTo(x + chevW, cy)
            path.lineTo(x, cy + chevH * 0.5f)
            path.close()
            canvas.drawPath(path, chevronPaint)
        }
        val label = "倍速中"
        val fm = textPaint.fontMetrics
        val ty = cy - (fm.ascent + fm.descent) * 0.5f
        canvas.drawText(label, startX + step * 3f + BvTheme.dpF(4f), ty, textPaint)
    }
}

/**
 * 3-layer player scrubber: dark track, light gray buffered interval, pink played progress + thumb.
 */
class BvScrubberView(context: Context) : View(context) {
    private var positionMs = 0L
    private var bufferedMs = 0L
    private var durationMs = 0L
    private var dragging = false
    private var dragTargetMs = 0L
    private var onSeek: ((Boolean, Long) -> Unit)? = null

    private val trackPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = ColorUtils.setAlphaComponent(BvTheme.PURE_WHITE, 64)
        strokeCap = Paint.Cap.ROUND
    }
    private val bufferPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = ColorUtils.setAlphaComponent(BvTheme.PURE_WHITE, 168)
        strokeCap = Paint.Cap.ROUND
    }
    private val playedPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = BvTheme.color(ColorRole.Accent)
        strokeCap = Paint.Cap.ROUND
    }
    private val thumbPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = BvTheme.PURE_WHITE
    }

    fun setOnSeekListener(listener: (Boolean, Long) -> Unit) {
        onSeek = listener
    }

    fun updateProgress(posMs: Long, bufMs: Long, durMs: Long) {
        if (!dragging) {
            positionMs = posMs
        }
        bufferedMs = bufMs
        durationMs = durMs
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        val hPad = BvTheme.dpF(8f)
        val cy = height / 2f
        val barH = BvTheme.dpF(if (dragging) 4f else 3f)
        val left = hPad
        val right = (width - hPad).coerceAtLeast(left + 1f)
        val span = right - left

        trackPaint.strokeWidth = barH
        bufferPaint.strokeWidth = barH
        playedPaint.strokeWidth = barH

        canvas.drawLine(left, cy, right, cy, trackPaint)
        if (durationMs > 0L) {
            val bufFrac = (bufferedMs.toFloat() / durationMs.toFloat()).coerceIn(0f, 1f)
            canvas.drawLine(left, cy, left + span * bufFrac, cy, bufferPaint)

            val activeMs = if (dragging) dragTargetMs else positionMs
            val playFrac = (activeMs.toFloat() / durationMs.toFloat()).coerceIn(0f, 1f)
            val px = left + span * playFrac
            canvas.drawLine(left, cy, px, cy, playedPaint)
            canvas.drawCircle(px, cy, BvTheme.dpF(if (dragging) 7f else 5.5f), thumbPaint)
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (durationMs <= 0L) return false
        parent?.requestDisallowInterceptTouchEvent(true)
        val hPad = BvTheme.dpF(8f)
        val span = (width - hPad * 2f).coerceAtLeast(1f)
        val frac = ((event.x - hPad) / span).coerceIn(0f, 1f)
        val target = (durationMs * frac).toLong()

        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                dragging = true
                dragTargetMs = target
                onSeek?.invoke(true, target)
                invalidate()
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                dragTargetMs = target
                onSeek?.invoke(true, target)
                invalidate()
                return true
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                dragging = false
                positionMs = target
                onSeek?.invoke(false, target)
                invalidate()
                return true
            }
        }
        return false
    }
}

private class AspectRatioVideoContainer(context: Context) : FrameLayout(context) {
    private var videoWidth = 16
    private var videoHeight = 9
    private var pixelRatio = 1f

    fun setVideoAspect(width: Int, height: Int, ratio: Float) {
        if (width <= 0 || height <= 0) return
        val cleanRatio = if (ratio > 0f) ratio else 1f
        if (videoWidth == width && videoHeight == height && pixelRatio == cleanRatio) return
        videoWidth = width
        videoHeight = height
        pixelRatio = cleanRatio
        requestLayout()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = MeasureSpec.getSize(widthMeasureSpec)
        val h = MeasureSpec.getSize(heightMeasureSpec)
        if (w <= 0 || h <= 0 || videoWidth <= 0 || videoHeight <= 0) {
            super.onMeasure(widthMeasureSpec, heightMeasureSpec)
            return
        }
        val containerAspect = w.toFloat() / h.toFloat()
        val videoAspect = (videoWidth.toFloat() * pixelRatio) / videoHeight.toFloat()
        val aspectDiff = kotlin.math.abs(videoAspect - containerAspect) / containerAspect.coerceAtLeast(0.001f)
        val targetW: Int
        val targetH: Int
        if (aspectDiff < 0.015f) {
            // Avoid 1-2px rounding black seams when video matches the 16:9 container within 1.5%
            targetW = w
            targetH = h
        } else if (videoAspect > containerAspect) {
            targetW = w
            targetH = (w / videoAspect).roundToInt().coerceIn(1, h)
        } else {
            targetH = h
            targetW = (h * videoAspect).roundToInt().coerceIn(1, w)
        }
        setMeasuredDimension(w, h)
        val childWSpec = MeasureSpec.makeMeasureSpec(targetW, MeasureSpec.EXACTLY)
        val childHSpec = MeasureSpec.makeMeasureSpec(targetH, MeasureSpec.EXACTLY)
        for (i in 0 until childCount) {
            val child = getChildAt(i)
            if (child.visibility != GONE) {
                child.measure(childWSpec, childHSpec)
            }
        }
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        val w = right - left
        val h = bottom - top
        for (i in 0 until childCount) {
            val child = getChildAt(i)
            if (child.visibility == GONE) continue
            val cw = child.measuredWidth
            val ch = child.measuredHeight
            val cl = (w - cw) / 2
            val ct = (h - ch) / 2
            child.layout(cl, ct, cl + cw, ct + ch)
        }
    }
}

private class BvMiniProgressView(context: Context) : View(context) {
    private var positionMs = 0L
    private var bufferedMs = 0L
    private var durationMs = 0L
    private val trackPaint = Paint().apply {
        color = ColorUtils.setAlphaComponent(BvTheme.PURE_WHITE, 51)
    }
    private val bufferPaint = Paint().apply {
        color = ColorUtils.setAlphaComponent(BvTheme.PURE_WHITE, 148)
    }
    private val playedPaint = Paint().apply {
        color = BvTheme.color(ColorRole.Accent)
    }

    fun updateProgress(posMs: Long, bufMs: Long, durMs: Long) {
        if (positionMs == posMs && bufferedMs == bufMs && durationMs == durMs) return
        positionMs = posMs
        bufferedMs = bufMs
        durationMs = durMs
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        canvas.drawRect(0f, 0f, w, h, trackPaint)
        if (durationMs > 0L) {
            val bufFrac = (bufferedMs.toFloat() / durationMs.toFloat()).coerceIn(0f, 1f)
            canvas.drawRect(0f, 0f, w * bufFrac, h, bufferPaint)
            val frac = (positionMs.toFloat() / durationMs.toFloat()).coerceIn(0f, 1f)
            canvas.drawRect(0f, 0f, w * frac, h, playedPaint)
        }
    }
}
