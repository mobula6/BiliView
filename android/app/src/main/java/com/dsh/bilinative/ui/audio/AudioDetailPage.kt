package com.dsh.bilinative.ui.audio

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import com.dsh.bilinative.ui.common.BvLoadingSpinnerView
import android.widget.ScrollView
import android.widget.TextView
import androidx.core.content.ContextCompat
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import com.dsh.bilinative.R
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.PanelContentView
import com.dsh.bilinative.ui.common.PopInterceptable
import com.dsh.bilinative.ui.common.StateOverlayView
import com.dsh.bilinative.ui.common.SubpageHeaderHolder
import com.dsh.bilinative.ui.player.BvScrubberView
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import org.json.JSONObject

/**
 * 1:1 port of iOS `BNAudioDetailViewController`:
 * - Subpage header `"音频播放"` + `"au$sid"` (`maxWidth = 920dp`)
 * - Centered `maxWidth = 460dp` (`r = 16dp`) `ScrollView` player card
 * - Bordered `ControlFill` cover box with `32dp` `ic_play_20` placeholder hidden on cover load
 * - Title (`CardTitle`, 2L), Artist (`Meta`, 1L), Intro (`Meta`, 2L, `au$sid` fallback) above scrubber
 * - `BvScrubberView` with interactive pop guard, live elapsed time update while scrubbing
 * - `56dp` circular `Accent` play/pause button with unified `24dp` `ic_play_filled_24`/`ic_pause_filled_24`
 *   and centered loading spinner while preparing
 * - Replay fix (`seekTo(0)` + `play()` on `STATE_ENDED`), `StateOverlayView` error + retry,
 *   audio focus loss & `ACTION_AUDIO_BECOMING_NOISY` pause
 */
class AudioDetailPage(
    context: Context,
    private val sid: Long,
    private val onBack: () -> Unit,
) : FrameLayout(context),
    PanelContentView,
    PopInterceptable,
    BvTheme.ThemeListener,
    BvBackgroundManager.Listener {

    private companion object {
        const val HEADER_MAX_WIDTH_DP = 920
        const val CARD_MAX_WIDTH_DP = 460
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var loadJob: Job? = null
    private var progressJob: Job? = null

    private var player: ExoPlayer? = null
    private var playerReady = false
    private var playerEnded = false
    private var totalDurationMs = 0L
    private var isScrubbing = false
    private var tornDown = false

    private val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
    private var audioFocusRequest: AudioFocusRequest? = null
    private var noisyReceiverRegistered = false
    private val audioFocusListener = AudioManager.OnAudioFocusChangeListener { focusChange ->
        when (focusChange) {
            AudioManager.AUDIOFOCUS_LOSS,
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT,
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> {
                player?.pause()
                if (playerReady) statusLabel.text = "已暂停"
                updatePlayButtonState()
            }
        }
    }
    private val noisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context?, intent: Intent?) {
            if (intent?.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) {
                player?.pause()
                if (playerReady) statusLabel.text = "音频输出断开，已暂停"
                updatePlayButtonState()
            }
        }
    }

    private val headerHolder: SubpageHeaderHolder
    private val headerHelper: com.dsh.bilinative.ui.common.CollapsibleHeaderHelper
    private val scrollView = ScrollView(context)
    private val scrollContent = FrameLayout(context)
    private val cardView = LinearLayout(context)
    private val coverFrame = FrameLayout(context)
    private val coverImage = ImageView(context)
    private val placeholderIcon = ImageView(context)
    private val titleLabel = TextView(context)
    private val artistLabel = TextView(context)
    private val introLabel = TextView(context)
    private val scrubber = BvScrubberView(context)
    private val elapsedLabel = TextView(context)
    private val durationLabel = TextView(context)
    private val playButton = FrameLayout(context)
    private val playIcon = ImageView(context)
    private val loadingSpinner = BvLoadingSpinnerView(context, ColorRole.OnAccent)
    private val statusLabel = TextView(context)
    private val stateView = StateOverlayView(context)
    private var isFetchingAudio = false

    private var topInsetPx = 0
    private var bottomInsetPx = 0

    init {
        isClickable = true
        headerHolder = BvComponents.createSubpageHeader(
            context = context,
            title = "音频播放",
            detail = "au$sid",
            maxWidthDp = HEADER_MAX_WIDTH_DP,
            onBack = {
                teardownPlayer()
                onBack()
            },
        )
        headerHelper = com.dsh.bilinative.ui.common.CollapsibleHeaderHelper(headerHolder.root, extraGapDp = 4)

        val stageWrap = FrameLayout(context).apply {
            layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
        }

        scrollView.apply {
            isFillViewport = true
            isVerticalScrollBarEnabled = false
            clipToPadding = false
            layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
        }

        cardView.apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(24), dp(24), dp(24), dp(24))
        }

        coverFrame.apply {
            clipToOutline = true
        }
        coverImage.apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT
            )
        }
        placeholderIcon.apply {
            setImageResource(R.drawable.ic_play_20)
            scaleType = ImageView.ScaleType.FIT_CENTER
            layoutParams = FrameLayout.LayoutParams(dp(32), dp(32), Gravity.CENTER)
        }
        coverFrame.addView(coverImage)
        coverFrame.addView(placeholderIcon)
        cardView.addView(coverFrame, LinearLayout.LayoutParams(dp(196), dp(196)))

        titleLabel.apply {
            text = ""
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
            gravity = Gravity.CENTER
        }
        cardView.addView(titleLabel, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(16)
        })

        artistLabel.apply {
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            gravity = Gravity.CENTER
        }
        cardView.addView(artistLabel, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(4)
        })

        introLabel.apply {
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
            gravity = Gravity.CENTER
        }
        cardView.addView(introLabel, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(4)
        })

        scrubber.apply {
            isEnabled = false
            setOnSeekListener { scrubbing, targetMs ->
                isScrubbing = scrubbing
                if (scrubbing) {
                    elapsedLabel.text = BiliModels.formatDuration(targetMs / 1000L)
                } else {
                    val exo = player ?: return@setOnSeekListener
                    val clamped = targetMs.coerceIn(0L, totalDurationMs.coerceAtLeast(exo.duration.coerceAtLeast(0L)))
                    playerEnded = false
                    exo.seekTo(clamped)
                    elapsedLabel.text = BiliModels.formatDuration(clamped / 1000L)
                    scrubber.updateProgress(clamped, exo.bufferedPosition.coerceAtLeast(clamped), totalDurationMs)
                }
            }
        }
        cardView.addView(scrubber, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            dp(36)
        ).apply {
            topMargin = dp(16)
        })

        val timeRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        elapsedLabel.text = "00:00"
        durationLabel.apply {
            text = "00:00"
            gravity = Gravity.END
        }
        timeRow.addView(elapsedLabel, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        timeRow.addView(durationLabel, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        cardView.addView(timeRow, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(4)
        })

        playButton.apply {
            isEnabled = false
            isClickable = true
            isFocusable = true
            setOnClickListener { togglePlayPause() }
        }
        playIcon.apply {
            setImageResource(R.drawable.ic_play_filled_24)
            layoutParams = FrameLayout.LayoutParams(dp(24), dp(24), Gravity.CENTER)
        }
        loadingSpinner.apply {
            visibility = GONE
            layoutParams = FrameLayout.LayoutParams(dp(22), dp(22), Gravity.CENTER)
        }
        playButton.addView(playIcon)
        playButton.addView(loadingSpinner)
        cardView.addView(playButton, LinearLayout.LayoutParams(dp(56), dp(56)).apply {
            topMargin = dp(16)
        })

        statusLabel.apply {
            text = ""
            gravity = Gravity.CENTER
            maxLines = 2
        }
        cardView.addView(statusLabel, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(10)
        })

        scrollContent.addView(cardView, FrameLayout.LayoutParams(
            dp(440),
            FrameLayout.LayoutParams.WRAP_CONTENT,
            Gravity.CENTER
        ).apply {
            topMargin = dp(12)
            bottomMargin = dp(24)
        })
        scrollView.addView(scrollContent, ViewGroup.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.WRAP_CONTENT
        ))
        stageWrap.addView(scrollView)
        stageWrap.addView(stateView, LayoutParams(
            LayoutParams.MATCH_PARENT,
            LayoutParams.MATCH_PARENT
        ))

        addView(stageWrap)
        addView(headerHolder.root, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.TOP))
        headerHelper.attachScrollView(scrollView)

        applyTheme()
        updatePlayButtonState()
        loadAudio()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        BvTheme.addListener(this)
        BvBackgroundManager.addListener(this)
        applyTheme()
        updateResponsiveGeometry(width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels, height)
    }

    override fun onDetachedFromWindow() {
        BvTheme.removeListener(this)
        BvBackgroundManager.removeListener(this)
        super.onDetachedFromWindow()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w > 0 && (w != oldw || h != oldh)) {
            headerHelper.reset()
            post { if (isAttachedToWindow) updateResponsiveGeometry(w, h) }
        }
    }

    override fun onThemeChanged(isDark: Boolean) {
        applyTheme()
    }

    override fun onBackgroundChanged() {
        applyTheme()
    }

    override fun canInteractivePopAt(x: Float, y: Float): Boolean {
        if (x < dp(44)) return true
        val loc = IntArray(2)
        scrubber.getLocationInWindow(loc)
        val rx = x - loc[0]
        val ry = y - loc[1]
        if (rx >= -dp(12) && rx <= scrubber.width + dp(12) &&
            ry >= -dp(12) && ry <= scrubber.height + dp(12)
        ) {
            return false
        }
        return true
    }

    override fun canPanelInteractivePopAt(x: Float, y: Float): Boolean = canInteractivePopAt(x, y)
    override fun panelUniqueKey(): String = "audio:$sid"
    override fun onPanelThemeChanged() = applyTheme()
    override fun onHostThemeChanged() = applyTheme()
    override fun onPanelTeardown() = onHostDestroyed()

    override fun onHostDestroyed() {
        teardownPlayer()
        scope.cancel()
    }

    fun applyInsets(topPx: Int, bottomPx: Int) {
        topInsetPx = topPx
        bottomInsetPx = bottomPx
        updateResponsiveGeometry(width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels, height)
    }

    private fun updateResponsiveGeometry(w: Int, h: Int) {
        if (w <= 0) return
        val side = if (w < dp(420)) dp(BvTheme.Layout.EDGE_COMPACT) else dp(BvTheme.Layout.EDGE_WIDE)
        headerHolder.root.setPadding(side, topInsetPx + dp(BvTheme.Space.S12), side, dp(BvTheme.Space.S8))
        scrollView.setPadding(side, headerHelper.desiredTopPaddingPx(), side, bottomInsetPx)

        val cardW = if (w < dp(500)) (w - dp(40)).coerceAtLeast(dp(260)) else minOf(dp(CARD_MAX_WIDTH_DP), w - side * 2)
        (cardView.layoutParams as? FrameLayout.LayoutParams)?.let { lp ->
            if (lp.width != cardW) {
                lp.width = cardW
                cardView.layoutParams = lp
            }
        }
        val compactH = h > 0 && h < dp(520)
        val coverSide = if (compactH) dp(156) else dp(196)
        (coverFrame.layoutParams as? LinearLayout.LayoutParams)?.let { lp ->
            if (lp.width != coverSide) {
                lp.width = coverSide
                lp.height = coverSide
                coverFrame.layoutParams = lp
            }
        }
    }

    private fun loadAudio() {
        loadJob?.cancel()
        teardownPlayer()
        tornDown = false
        stateView.hideAll()
        scrollView.visibility = VISIBLE
        playerReady = false
        playerEnded = false
        playButton.isEnabled = false
        scrubber.isEnabled = false
        isFetchingAudio = true
        loadingSpinner.visibility = GONE
        playIcon.visibility = VISIBLE
        statusLabel.text = ""

        loadJob = scope.launch {
            val infoUrl = "https://www.bilibili.com/audio/music-service-c/web/song/info?sid=$sid"
            val infoResult = BvHttpClient.rawGet(infoUrl)
            var hasInfo = false
            var infoErrorMsg: String? = null

            infoResult.onSuccess { body ->
                val data = runCatching { JSONObject(body).optJSONObject("data") }.getOrNull()
                if (data != null) {
                    hasInfo = true
                    val title = data.optString("title").ifBlank { "au$sid" }
                    val author = data.optString("author").ifBlank { data.optString("uname") }.ifBlank { "UP主音频" }
                    val intro = data.optString("intro").ifBlank { "音频编号 au$sid" }
                    val cover = data.optString("cover")
                    val durSec = data.optLong("duration", 0L)

                    titleLabel.text = title
                    artistLabel.text = author
                    introLabel.text = intro
                    if (durSec > 0L) {
                        totalDurationMs = durSec * 1000L
                        durationLabel.text = BiliModels.formatDuration(durSec)
                        scrubber.updateProgress(0L, 0L, totalDurationMs)
                    }
                    if (cover.isNotBlank()) {
                        BvImageLoader.loadCover(coverImage, cover)
                        placeholderIcon.visibility = GONE
                    }
                }
            }.onFailure { err ->
                infoErrorMsg = err.message
            }

            if (tornDown) return@launch

            val streamUrlApi = "https://www.bilibili.com/audio/music-service-c/web/url?sid=$sid&privilege=2&quality=2"
            val streamBody = BvHttpClient.rawGet(streamUrlApi).getOrElse { err ->
                isFetchingAudio = false
                loadingSpinner.visibility = GONE
                updatePlayButtonState()
                if (!hasInfo) {
                    scrollView.visibility = GONE
                    stateView.showState(
                        isError = true,
                        title = "音频加载失败",
                        message = err.message ?: infoErrorMsg ?: "请稍后重试",
                        buttonText = "重试",
                        onAction = { loadAudio() },
                    )
                } else {
                    statusLabel.text = err.message ?: "音频流地址请求失败"
                }
                return@launch
            }

            if (tornDown) return@launch

            val streamUrl = runCatching {
                JSONObject(streamBody).optJSONObject("data")?.optJSONArray("cdns")?.optString(0).orEmpty()
            }.getOrDefault("")

            if (streamUrl.isBlank()) {
                isFetchingAudio = false
                loadingSpinner.visibility = GONE
                updatePlayButtonState()
                if (!hasInfo) {
                    scrollView.visibility = GONE
                    stateView.showState(
                        isError = true,
                        title = "音频加载失败",
                        message = "暂无可播放的音频源",
                        buttonText = "重试",
                        onAction = { loadAudio() },
                    )
                } else {
                    statusLabel.text = "暂无可播放的音频源"
                }
                return@launch
            }

            startAudioPlayback(streamUrl)
        }
    }

    private fun startAudioPlayback(streamUrl: String) {
        if (tornDown) return
        requestAudioFocus()
        registerNoisyReceiver()

        val dsFactory = OkHttpDataSource.Factory(BvHttpClient.cdnClient)
            .setDefaultRequestProperties(
                mapOf(
                    "Referer" to "https://www.bilibili.com/",
                    "User-Agent" to "Mozilla/5.0",
                )
            )
        val exo = ExoPlayer.Builder(context)
            .setMediaSourceFactory(DefaultMediaSourceFactory(dsFactory))
            .build()
        player = exo
        exo.setMediaItem(MediaItem.fromUri(streamUrl))
        exo.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                if (tornDown) return
                when (playbackState) {
                    Player.STATE_BUFFERING -> {
                        if (!playerReady) {
                            isFetchingAudio = true
                        }
                        loadingSpinner.visibility = GONE
                        statusLabel.text = ""
                    }
                    Player.STATE_READY -> {
                        isFetchingAudio = false
                        playerReady = true
                        playerEnded = false
                        playButton.isEnabled = true
                        loadingSpinner.visibility = GONE
                        if (exo.duration > 0L) {
                            totalDurationMs = exo.duration
                            durationLabel.text = BiliModels.formatDuration(exo.duration / 1000L)
                        }
                        scrubber.isEnabled = totalDurationMs > 0L
                        statusLabel.text = if (exo.isPlaying) "正在播放" else "已暂停"
                        updatePlayButtonState()
                    }
                    Player.STATE_ENDED -> {
                        playerEnded = true
                        exo.pause()
                        exo.seekTo(0L)
                        elapsedLabel.text = "00:00"
                        scrubber.updateProgress(0L, 0L, totalDurationMs)
                        statusLabel.text = "播放完成，点击重新播放"
                        updatePlayButtonState()
                    }
                    else -> Unit
                }
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (tornDown) return
                if (playerReady && !playerEnded) {
                    statusLabel.text = if (isPlaying) "正在播放" else "已暂停"
                }
                updatePlayButtonState()
            }

            override fun onPlayerError(error: PlaybackException) {
                if (tornDown) return
                isFetchingAudio = false
                playerReady = false
                loadingSpinner.visibility = GONE
                statusLabel.text = error.localizedMessage ?: "音频流播放失败"
                updatePlayButtonState()
            }
        })

        statusLabel.text = ""
        exo.prepare()
        exo.playWhenReady = true

        progressJob?.cancel()
        progressJob = scope.launch {
            while (isActive && !tornDown) {
                val dur = exo.duration.coerceAtLeast(totalDurationMs)
                if (dur > 0L) {
                    totalDurationMs = dur
                    durationLabel.text = BiliModels.formatDuration(dur / 1000L)
                    scrubber.isEnabled = playerReady
                }
                if (!isScrubbing && !playerEnded) {
                    val pos = exo.currentPosition.coerceAtLeast(0L)
                    val buf = exo.bufferedPosition.coerceAtLeast(pos)
                    elapsedLabel.text = BiliModels.formatDuration(pos / 1000L)
                    scrubber.updateProgress(pos, buf, totalDurationMs)
                }
                delay(250L)
            }
        }
    }

    private fun togglePlayPause() {
        val exo = player ?: return
        if (!playerReady) return
        if (exo.isPlaying) {
            exo.pause()
            statusLabel.text = "已暂停"
        } else {
            requestAudioFocus()
            if (playerEnded || exo.playbackState == Player.STATE_ENDED) {
                playerEnded = false
                exo.seekTo(0L)
            }
            exo.play()
            statusLabel.text = "正在播放"
        }
        updatePlayButtonState()
    }

    private fun updatePlayButtonState() {
        val isLoading = isFetchingAudio && !playerReady
        val canTap = playerReady && !isLoading
        playButton.isEnabled = canTap
        playButton.alpha = if (canTap) 1f else 0.45f
        playIcon.visibility = VISIBLE
        val playing = player?.isPlaying == true && !playerEnded
        playIcon.setImageResource(
            if (playing) R.drawable.ic_pause_filled_24 else R.drawable.ic_play_filled_24
        )
    }

    private fun requestAudioFocus() {
        val am = audioManager ?: return
        val req = audioFocusRequest ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
            )
            .setOnAudioFocusChangeListener(audioFocusListener)
            .build().also { audioFocusRequest = it }
        am.requestAudioFocus(req)
    }

    private fun abandonAudioFocus() {
        val am = audioManager ?: return
        val req = audioFocusRequest ?: return
        am.abandonAudioFocusRequest(req)
    }

    private fun registerNoisyReceiver() {
        if (noisyReceiverRegistered) return
        noisyReceiverRegistered = true
        ContextCompat.registerReceiver(
            context,
            noisyReceiver,
            IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY),
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
    }

    private fun unregisterNoisyReceiver() {
        if (!noisyReceiverRegistered) return
        noisyReceiverRegistered = false
        try {
            context.unregisterReceiver(noisyReceiver)
        } catch (_: Throwable) {
        }
    }

    private fun teardownPlayer() {
        tornDown = true
        loadJob?.cancel()
        progressJob?.cancel()
        unregisterNoisyReceiver()
        abandonAudioFocus()
        player?.release()
        player = null
        playerReady = false
        playerEnded = false
    }

    private fun applyTheme() {
        setBackgroundColor(
            if (BvBackgroundManager.hasWallpaper()) Color.TRANSPARENT
            else BvTheme.color(ColorRole.Background)
        )
        BvComponents.applySubpageHeaderTheme(headerHolder)
        BvComponents.styleSurfaceCard(cardView, BvTheme.Radius.PANEL)

        val coverRadiusPx = dp(BvTheme.Radius.SURFACE.toInt()).toFloat()
        coverFrame.background = GradientDrawable().apply {
            cornerRadius = coverRadiusPx
            setColor(BvTheme.color(ColorRole.ControlFill))
            setStroke(1, BvTheme.color(ColorRole.CardBorder))
        }
        coverFrame.outlineProvider = object : android.view.ViewOutlineProvider() {
            override fun getOutline(view: View, outline: android.graphics.Outline) {
                outline.setRoundRect(0, 0, view.width, view.height, coverRadiusPx)
            }
        }
        placeholderIcon.setColorFilter(BvTheme.color(ColorRole.TextTertiary))

        BvTheme.applyText(titleLabel, TextRole.CardTitle, ColorRole.TextPrimary)
        BvTheme.applyText(artistLabel, TextRole.Meta, ColorRole.TextSecondary)
        BvTheme.applyText(introLabel, TextRole.Meta, ColorRole.TextTertiary)
        BvTheme.applyText(elapsedLabel, TextRole.Micro, ColorRole.TextTertiary, monospacedDigits = true)
        BvTheme.applyText(durationLabel, TextRole.Micro, ColorRole.TextTertiary, monospacedDigits = true)
        BvTheme.applyText(statusLabel, TextRole.Meta, ColorRole.TextSecondary)

        playButton.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(BvTheme.color(ColorRole.Accent))
        }
        playIcon.setColorFilter(BvTheme.color(ColorRole.OnAccent))
        stateView.applyTheme()
    }

    private fun dp(v: Int): Int = BvTheme.dp(v)
}
