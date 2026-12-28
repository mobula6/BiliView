package com.dsh.bilinative.ui.player

import android.content.Context
import android.content.SharedPreferences
import android.media.MediaFormat
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.SystemClock
import android.view.SurfaceView
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.audio.AudioRendererEventListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.audio.MediaCodecAudioRenderer
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.exoplayer.video.MediaCodecVideoRenderer
import androidx.media3.exoplayer.video.VideoRendererEventListener
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.BvLogManager
import com.dsh.bilinative.core.DashTrackInfo
import com.dsh.bilinative.core.PlayerSnapshot
import com.dsh.bilinative.core.VideoPart
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.theme.BvTheme
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale
import kotlin.math.abs

/**
 * Single global ExoPlayer + Rust BiliPlayerHandle + Rust BiliDanmakuHandle controller.
 * Directly plays Bilibili DASH video+audio fMP4 streams via OkHttpDataSource + MergingMediaSource
 * (no local HLS proxy needed on Android 5.0+).
 */
@OptIn(UnstableApi::class)
class BvPlayerController(
    context: Context,
) {
    interface Listener {
        fun onSnapshotChanged(snapshot: PlayerSnapshot)
        fun onVideoSizeChanged(width: Int, height: Int, pixelWidthHeightRatio: Float = 1f)
        fun onRenderedFirstFrame()
        fun onPlaybackError(message: String)
        fun onDanmakuReset(cid: Long, aid: Long)
        fun onDanmakuSeek(targetMs: Long) {}
        fun onResumeAvailable(resumeSec: Long)
    }

    private val appContext = context.applicationContext
    private val prefs: SharedPreferences = appContext.getSharedPreferences("biliview_player", Context.MODE_PRIVATE)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val heartbeatScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    val playerHandle: Long = BiliCore.playerCreate()
    val danmakuHandle: Long = BiliCore.danmakuCreate()

    private val dataSourceFactory: OkHttpDataSource.Factory
    val exoPlayer: ExoPlayer
    private var mediaSession: MediaSession? = null

    private var listener: Listener? = null
    private var currentBvid: String = ""
    private var currentAid: Long = 0L
    private var currentCid: Long = 0L
    private var currentTitle: String = ""
    private var currentSnapshot: PlayerSnapshot? = null
    private var activeVideoUrl: String = ""
    private var activeAudioUrl: String = ""
    private var failoverIndex: Int = 0
    private var startRequestedAtMs: Long = 0L
    private var pendingSeekMs: Long = -1L
    private var pendingPlayWhenReady: Boolean = true
    private var temporaryFastRateActive: Boolean = false
    private var persistedSpeed: Float = prefs.getFloat("BNPlaybackSpeed", 1.0f).coerceIn(0.5f, 2.0f)
    private var preferredQn: Int = resolvePreferredQn()
    private var activeVideoDecoderName: String = ""
    private var firstFrameRenderedForLoad: Boolean = false
    private var firstFrameMsForLoad: Int = -1
    private var rebufferCountForLoad: Int = 0
    private var rebufferTotalMsForLoad: Long = 0L
    private var rebufferStartUptimeMs: Long = 0L
    private var droppedTotalForLoad: Int = 0
    private val loudnessProcessor = BvAudioLoudnessProcessor()
    private val loudnessModeListener = BvPlaybackSettings.LoudnessModeListener { mode ->
        loudnessProcessor.setMode(mode)
    }
    private var initialLoading = false
    private var released = false
    private var loadGen = 0
    private var lastHeartbeatUptimeMs = 0L
    @Volatile
    private var heartbeatInFlight = false

    init {
        dataSourceFactory = OkHttpDataSource.Factory(BvHttpClient.cdnClient)
            .setDefaultRequestProperties(
                mapOf(
                    "Referer" to BvHttpClient.REFERER,
                    "User-Agent" to BvHttpClient.USER_AGENT,
                )
            )

        val loadControl = DefaultLoadControl.Builder()
            .setBufferDurationsMs(
                if (BvTheme.isLowRamDevice) 8_000 else 20_000,
                if (BvTheme.isLowRamDevice) 25_000 else 60_000,
                1_200,
                2_000,
            )
            .build()

        val renderersFactory = object : DefaultRenderersFactory(appContext) {
            override fun buildAudioRenderers(
                context: Context,
                extensionRendererMode: Int,
                mediaCodecSelector: MediaCodecSelector,
                enableDecoderFallback: Boolean,
                audioSink: AudioSink,
                eventHandler: Handler,
                eventListener: AudioRendererEventListener,
                out: ArrayList<Renderer>,
            ) {
                val audioRenderer = object : MediaCodecAudioRenderer(
                    context,
                    getCodecAdapterFactory(),
                    mediaCodecSelector,
                    enableDecoderFallback,
                    eventHandler,
                    eventListener,
                    audioSink,
                ) {
                    override fun getMediaFormat(
                        format: Format,
                        codecMimeType: String,
                        codecMaxInputSize: Int,
                        codecOperatingRate: Float,
                    ): MediaFormat {
                        val mf = super.getMediaFormat(format, codecMimeType, codecMaxInputSize, codecOperatingRate)
                        if (codecMimeType.equals("audio/mp4a-latm", ignoreCase = true)) {
                            mf.setInteger(MediaFormat.KEY_AAC_DRC_BOOST_FACTOR, 0)
                            mf.setInteger(MediaFormat.KEY_AAC_DRC_ATTENUATION_FACTOR, 0)
                            mf.setInteger(MediaFormat.KEY_AAC_DRC_HEAVY_COMPRESSION, 0)
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                mf.setInteger(MediaFormat.KEY_AAC_DRC_EFFECT_TYPE, 0)
                            }
                        }
                        return mf
                    }
                }
                out.add(audioRenderer)
            }

            override fun buildAudioSink(
                context: Context,
                enableFloatOutput: Boolean,
                enableAudioTrackPlaybackParams: Boolean,
            ): AudioSink {
                return DefaultAudioSink.Builder(context)
                    .setEnableFloatOutput(enableFloatOutput)
                    .setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
                    .setAudioProcessors(arrayOf(loudnessProcessor))
                    .build()
            }

            override fun buildVideoRenderers(
                context: Context,
                extensionRendererMode: Int,
                mediaCodecSelector: MediaCodecSelector,
                enableDecoderFallback: Boolean,
                eventHandler: Handler,
                eventListener: VideoRendererEventListener,
                allowedVideoJoiningTimeMs: Long,
                out: ArrayList<Renderer>,
            ) {
                val builder = MediaCodecVideoRenderer.Builder(context)
                    .setCodecAdapterFactory(getCodecAdapterFactory())
                    .setMediaCodecSelector(mediaCodecSelector)
                    .setAllowedJoiningTimeMs(allowedVideoJoiningTimeMs)
                    .setEnableDecoderFallback(enableDecoderFallback)
                    .setEventHandler(eventHandler)
                    .setEventListener(eventListener)
                    .setMaxDroppedFramesToNotify(50)
                val videoRenderer = object : MediaCodecVideoRenderer(builder) {
                    override fun getCodecOperatingRateV23(
                        targetPlaybackSpeed: Float,
                        format: Format,
                        streamFormats: Array<Format>,
                    ): Float {
                        val base = super.getCodecOperatingRateV23(targetPlaybackSpeed, format, streamFormats)
                        val floor = if (format.width >= 1280 || format.height >= 720) 120f else 60f
                        return if (base <= 0f) floor else maxOf(base, floor).coerceAtMost(240f)
                    }
                }
                out.add(videoRenderer)
            }
        }
            .setEnableAudioFloatOutput(true)
            .forceEnableMediaCodecAsynchronousQueueing()
            .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_OFF)
            .setEnableDecoderFallback(true)

        exoPlayer = ExoPlayer.Builder(appContext, renderersFactory)
            .setLoadControl(loadControl)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                    .setUsage(C.USAGE_MEDIA)
                    .build(),
                true,
            )
            .setHandleAudioBecomingNoisy(true)
            .build()
        exoPlayer.videoChangeFrameRateStrategy = C.VIDEO_CHANGE_FRAME_RATE_STRATEGY_OFF
        exoPlayer.addAnalyticsListener(object : AnalyticsListener {
            override fun onVideoDecoderInitialized(
                eventTime: AnalyticsListener.EventTime,
                decoderName: String,
                initializedTimestampMs: Long,
                initializationDurationMs: Long,
            ) {
                if (released) return
                activeVideoDecoderName = decoderName
                BvLogManager.i("video_decoder name=$decoderName bvid=$currentBvid qn=${currentSnapshot?.quality ?: preferredQn}")
            }

            override fun onDroppedVideoFrames(
                eventTime: AnalyticsListener.EventTime,
                droppedFrames: Int,
                elapsedMs: Long,
            ) {
                if (released || droppedFrames <= 0) return
                droppedTotalForLoad += droppedFrames
                val speed = if (temporaryFastRateActive) 2.0f else persistedSpeed
                BvLogManager.i("video_drop decoder=${activeVideoDecoderName.ifBlank { "unknown" }} speed=${String.format(Locale.US, "%.2g", speed)} count=$droppedFrames elapsed_ms=$elapsedMs")
            }
        })

        mediaSession = try {
            MediaSession(appContext, "biliview_${System.nanoTime()}").apply {
                setCallback(object : MediaSession.Callback() {
                    override fun onPlay() { play() }
                    override fun onPause() { pause() }
                    override fun onSeekTo(pos: Long) { seekTo(pos) }
                })
                isActive = true
            }
        } catch (t: Throwable) {
            BvLogManager.w("MediaSession init failed: ${t.message}")
            null
        }
        BvPlaybackSettings.init(appContext)
        loudnessProcessor.setMode(BvPlaybackSettings.loudnessMode)
        BvPlaybackSettings.addLoudnessModeListener(loudnessModeListener)
        BiliCore.danmakuConfigure(danmakuHandle, BvPlaybackSettings.buildDanmakuConfigJson())
        BvPlaybackService.attachController(this)

        exoPlayer.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                if (released) return
                when (playbackState) {
                    Player.STATE_BUFFERING -> {
                        if (firstFrameRenderedForLoad && rebufferStartUptimeMs == 0L) {
                            rebufferStartUptimeMs = SystemClock.uptimeMillis()
                            rebufferCountForLoad++
                        }
                        val phase = BiliCore.playerPhase(playerHandle)
                        if (phase == BiliCore.PHASE_PLAYING || phase == BiliCore.PHASE_READY) {
                            BiliCore.playerEvent(playerHandle, BiliCore.EVENT_BUFFER_START, 0)
                            emitSnapshot()
                        }
                    }
                    Player.STATE_READY -> {
                        initialLoading = false
                        if (rebufferStartUptimeMs > 0L) {
                            rebufferTotalMsForLoad += (SystemClock.uptimeMillis() - rebufferStartUptimeMs).coerceAtLeast(0L)
                            rebufferStartUptimeMs = 0L
                        }
                        val phase = BiliCore.playerPhase(playerHandle)
                        if (phase == BiliCore.PHASE_BUFFERING) {
                            BiliCore.playerEvent(playerHandle, BiliCore.EVENT_BUFFER_END, 0)
                            emitSnapshot()
                        } else if (phase == BiliCore.PHASE_READY && exoPlayer.playWhenReady) {
                            BiliCore.playerEvent(playerHandle, BiliCore.EVENT_PLAY, 0)
                            emitSnapshot()
                        }
                    }
                    Player.STATE_ENDED -> {
                        if (rebufferStartUptimeMs > 0L) {
                            rebufferTotalMsForLoad += (SystemClock.uptimeMillis() - rebufferStartUptimeMs).coerceAtLeast(0L)
                            rebufferStartUptimeMs = 0L
                        }
                        logPlaybackSummary("ended")
                        saveProgress(completed = true)
                        reportHeartbeat(completed = true)
                        BiliCore.playerEvent(playerHandle, BiliCore.EVENT_ENDED, 0)
                        emitSnapshot()
                    }
                    Player.STATE_IDLE -> Unit
                }
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (released) return
                val phase = BiliCore.playerPhase(playerHandle)
                if (isPlaying && (phase == BiliCore.PHASE_READY || phase == BiliCore.PHASE_PAUSED || phase == BiliCore.PHASE_ENDED)) {
                    BiliCore.playerEvent(playerHandle, BiliCore.EVENT_PLAY, 0)
                    emitSnapshot()
                } else if (!isPlaying && !exoPlayer.playWhenReady && (phase == BiliCore.PHASE_PLAYING || phase == BiliCore.PHASE_BUFFERING)) {
                    BiliCore.playerEvent(playerHandle, BiliCore.EVENT_PAUSE, 0)
                    emitSnapshot()
                }
                updatePlatformMediaSessionState(isPlaying)
            }

            override fun onVideoSizeChanged(videoSize: VideoSize) {
                if (released || videoSize.width <= 0 || videoSize.height <= 0) return
                val sar = videoSize.pixelWidthHeightRatio.takeIf { it > 0f } ?: 1f
                listener?.onVideoSizeChanged(videoSize.width, videoSize.height, sar)
            }

            override fun onRenderedFirstFrame() {
                if (released) return
                initialLoading = false
                val ttfb = (System.currentTimeMillis() - startRequestedAtMs).toInt().coerceAtLeast(1)
                if (!firstFrameRenderedForLoad) {
                    firstFrameRenderedForLoad = true
                    firstFrameMsForLoad = ttfb
                }
                if (activeVideoUrl.isNotBlank()) {
                    BiliCore.cdnNote(activeVideoUrl, 1, ttfb)
                }
                BvLogManager.i("first_frame bvid=$currentBvid cid=$currentCid elapsed_ms=$ttfb qn=${currentSnapshot?.quality ?: 0}")
                listener?.onRenderedFirstFrame()
            }

            override fun onPlayerError(error: PlaybackException) {
                if (released) return
                BvLogManager.w("ExoPlayer error: ${error.errorCodeName} | ${error.message}")
                if (activeVideoUrl.isNotBlank()) {
                    BiliCore.cdnNote(activeVideoUrl, 0, 0)
                }
                if (tryFailover()) return

                initialLoading = false
                BiliCore.playerEvent(playerHandle, BiliCore.EVENT_FAILED, 7)
                emitSnapshot()
                listener?.onPlaybackError("视频播放失败，请点击重试")
            }
        })

        BiliCore.playerSetSpeed(playerHandle, persistedSpeed.toDouble())
        exoPlayer.playbackParameters = PlaybackParameters(persistedSpeed)
    }

    fun setListener(l: Listener?) {
        listener = l
    }

    fun attachSurfaceView(surfaceView: SurfaceView) {
        exoPlayer.setVideoSurfaceView(surfaceView)
    }

    fun stopForSwitch() {
        if (released) return
        if (currentBvid.isNotBlank()) {
            logPlaybackSummary("switch")
            saveProgress(completed = false)
            reportHeartbeat(completed = false)
        }
        ++loadGen
        currentBvid = ""
        currentAid = 0L
        currentCid = 0L
        currentTitle = ""
        failoverIndex = 0
        pendingSeekMs = -1L
        pendingPlayWhenReady = false
        firstFrameRenderedForLoad = false
        initialLoading = true
        if (temporaryFastRateActive) {
            temporaryFastRateActive = false
            exoPlayer.playbackParameters = PlaybackParameters(persistedSpeed)
        }
        exoPlayer.playWhenReady = false
        exoPlayer.stop()
        exoPlayer.clearMediaItems()
        BiliCore.playerEvent(playerHandle, BiliCore.EVENT_RESET, 0)
        BiliCore.danmakuReset(danmakuHandle, 0L)
        updatePlatformMediaSessionState(false)
    }

    fun loadVideo(
        bvid: String,
        aid: Long,
        cid: Long,
        title: String,
        partsJson: String? = null,
    ) {
        if (released || bvid.isBlank() || cid <= 0L) return
        if (currentBvid.isNotBlank()) {
            logPlaybackSummary("switch")
        }
        val gen = ++loadGen
        currentBvid = bvid
        currentAid = aid
        currentCid = cid
        currentTitle = title
        failoverIndex = 0
        pendingSeekMs = -1L
        pendingPlayWhenReady = true
        lastHeartbeatUptimeMs = 0L
        activeVideoDecoderName = ""
        firstFrameRenderedForLoad = false
        firstFrameMsForLoad = -1
        rebufferCountForLoad = 0
        rebufferTotalMsForLoad = 0L
        rebufferStartUptimeMs = 0L
        droppedTotalForLoad = 0
        preferredQn = resolvePreferredQn()
        initialLoading = true

        exoPlayer.stop()
        BiliCore.playerEvent(playerHandle, BiliCore.EVENT_RESET, 0)
        if (!partsJson.isNullOrBlank()) {
            BiliCore.playerSetParts(playerHandle, cid, partsJson)
        }
        BiliCore.danmakuReset(danmakuHandle, cid)
        listener?.onDanmakuReset(cid, aid)

        val savedSec = getSavedResumeSec(bvid, cid)
        if (savedSec > 20L) {
            listener?.onResumeAvailable(savedSec)
        }

        scope.launch {
            val caps = HardwareCodecProbe.probe()
            if (released || gen != loadGen) return@launch
            BiliCore.playerSetCapabilities(
                playerHandle,
                if (caps.allowHevc) 1 else 0,
                if (caps.allowAv1) 1 else 0,
                caps.maxHeight,
                caps.maxFps,
                1,
            )

            BiliCore.playerBeginLoad(playerHandle, preferredQn)
            emitSnapshot()

            val body = fetchPlayurl(bvid, cid, preferredQn)
            if (released || gen != loadGen) return@launch
            if (body == null) {
                initialLoading = false
                BiliCore.playerEvent(playerHandle, BiliCore.EVENT_FAILED, 1)
                emitSnapshot()
                listener?.onPlaybackError("播放地址获取失败，请重试")
                return@launch
            }
            val loadRc = kotlinx.coroutines.withContext(Dispatchers.Default) {
                logPlayurlDiagnostic(bvid, cid, preferredQn, body)
                BiliCore.playerLoadPlayurl(playerHandle, body)
            }
            if (released || gen != loadGen) return@launch
            if (loadRc != 0) {
                initialLoading = false
                val msg = BiliCore.lastError().ifBlank { "当前视频暂不支持播放" }
                emitSnapshot()
                listener?.onPlaybackError(msg)
                return@launch
            }

            val snap = emitSnapshot()
            if (snap != null) {
                preparePlayback(snap, seekMs = 0L, play = true)
            }
        }
    }

    fun updateParts(cid: Long, parts: List<VideoPart>, partsRawJson: String) {
        if (released || parts.isEmpty()) return
        BiliCore.playerSetParts(playerHandle, cid, partsRawJson)
        emitSnapshot()
    }

    fun switchQuality(targetQn: Int) {
        if (released) return
        if (BiliCore.playerBeginSwitch(playerHandle, targetQn) != 0) {
            return
        }
        val gen = ++loadGen
        val posMs = exoPlayer.currentPosition.coerceAtLeast(0L)
        val wasPlaying = exoPlayer.playWhenReady
        initialLoading = true

        scope.launch {
            val body = fetchPlayurl(currentBvid, currentCid, targetQn)
            if (released || gen != loadGen || body == null) {
                initialLoading = false
                BiliCore.playerCancelSwitch(playerHandle)
                return@launch
            }
            if (BiliCore.playerLoadSwitchPlayurl(playerHandle, body) != 0 ||
                BiliCore.playerApplySwitch(playerHandle) != 0
            ) {
                initialLoading = false
                BiliCore.playerCancelSwitch(playerHandle)
                return@launch
            }
            preferredQn = targetQn
            prefs.edit().putInt("BNPreferredQuality", targetQn).apply()
            failoverIndex = 0
            val snap = emitSnapshot() ?: return@launch
            preparePlayback(snap, seekMs = posMs, play = wasPlaying)
        }
    }

    fun switchPart(targetCid: Long) {
        if (released || targetCid <= 0L || targetCid == currentCid) return
        saveProgress(completed = false)
        if (BiliCore.playerBeginPartSwitch(playerHandle, targetCid) != 0) return
        val gen = ++loadGen
        currentCid = targetCid
        failoverIndex = 0
        lastHeartbeatUptimeMs = 0L
        initialLoading = true
        reportHeartbeat(completed = false)

        BiliCore.danmakuReset(danmakuHandle, targetCid)
        listener?.onDanmakuReset(targetCid, currentAid)

        scope.launch {
            val body = fetchPlayurl(currentBvid, targetCid, preferredQn)
            if (released || gen != loadGen || body == null) {
                initialLoading = false
                BiliCore.playerCancelSwitch(playerHandle)
                return@launch
            }
            if (BiliCore.playerLoadSwitchPlayurl(playerHandle, body) != 0 ||
                BiliCore.playerApplySwitch(playerHandle) != 0
            ) {
                initialLoading = false
                BiliCore.playerCancelSwitch(playerHandle)
                return@launch
            }
            val resumeMs = (getSavedResumeSec(currentBvid, targetCid).takeIf { it > 20L } ?: 0L) * 1000L
            val snap = emitSnapshot() ?: return@launch
            preparePlayback(snap, seekMs = resumeMs, play = true)
        }
    }

    fun setSpeed(speed: Float) {
        val clamped = speed.coerceIn(0.5f, 2.0f)
        persistedSpeed = clamped
        prefs.edit().putFloat("BNPlaybackSpeed", clamped).apply()
        BiliCore.playerSetSpeed(playerHandle, clamped.toDouble())
        if (!temporaryFastRateActive) {
            exoPlayer.playbackParameters = PlaybackParameters(clamped)
        }
        emitSnapshot()
    }

    fun currentPersistedSpeed(): Float = persistedSpeed

    fun beginTemporary2x(): Boolean {
        if (released || temporaryFastRateActive) return false
        temporaryFastRateActive = true
        val wasPlaying = exoPlayer.isPlaying || exoPlayer.playWhenReady
        exoPlayer.playbackParameters = PlaybackParameters(2.0f)
        if (!wasPlaying) exoPlayer.playWhenReady = true
        return wasPlaying
    }

    fun endTemporary2x(restorePlaying: Boolean) {
        if (released || !temporaryFastRateActive) return
        temporaryFastRateActive = false
        exoPlayer.playbackParameters = PlaybackParameters(persistedSpeed)
        if (!restorePlaying) exoPlayer.playWhenReady = false
    }

    fun togglePlayPause() {
        if (released) return
        if (exoPlayer.playbackState == Player.STATE_ENDED) {
            exoPlayer.seekTo(0L)
            exoPlayer.playWhenReady = true
        } else {
            exoPlayer.playWhenReady = !exoPlayer.playWhenReady
        }
    }

    fun pause() {
        if (!released) {
            saveProgress(completed = false)
            reportHeartbeat(completed = false)
            exoPlayer.playWhenReady = false
        }
    }

    fun maybeReportPeriodicHeartbeat() {
        if (released || !exoPlayer.isPlaying) return
        val now = SystemClock.uptimeMillis()
        if (lastHeartbeatUptimeMs == 0L || now - lastHeartbeatUptimeMs >= 15_000L) {
            reportHeartbeat(completed = false)
        }
    }

    fun reportHeartbeat(completed: Boolean) {
        if (!AccountSession.isMainLoggedIn()) return
        val bvid = currentBvid
        val aid = currentAid
        val cid = currentCid
        if (bvid.isBlank() || aid <= 0L || cid <= 0L || heartbeatInFlight) return

        val durSec = (exoPlayer.duration / 1000L).coerceAtLeast(0L)
        val posSec = if (completed && durSec > 0L) {
            durSec
        } else {
            (exoPlayer.currentPosition / 1000L).coerceAtLeast(0L)
        }
        val url = BiliCore.apiPlaybackHeartbeatUrl() ?: return
        val body = BiliCore.apiPlaybackHeartbeatBody(
            aid = aid,
            cid = cid,
            bvid = bvid,
            playedTime = posSec,
            duration = durSec,
            completed = if (completed) 1 else 0,
        ) ?: return

        heartbeatInFlight = true
        lastHeartbeatUptimeMs = SystemClock.uptimeMillis()
        heartbeatScope.launch {
            try {
                val res = BvHttpClient.rawPost(url, body, accountSlot = -1)
                if (res.isSuccess) {
                    BvLogManager.i("heartbeat bvid=$bvid cid=$cid played=$posSec dur=$durSec completed=$completed")
                } else {
                    BvLogManager.w("heartbeat_err bvid=$bvid msg=${res.exceptionOrNull()?.message}")
                }
            } finally {
                heartbeatInFlight = false
            }
        }
    }

    fun play() {
        if (!released) exoPlayer.playWhenReady = true
    }

    fun isInitialLoading(): Boolean = initialLoading

    fun seekTo(ms: Long) {
        if (released) return
        val clamped = ms.coerceIn(0L, exoPlayer.duration.coerceAtLeast(0L))
        exoPlayer.seekTo(clamped)
        BiliCore.danmakuSeek(danmakuHandle, clamped)
        listener?.onDanmakuSeek(clamped)
    }

    fun retry() {
        if (currentBvid.isNotBlank() && currentCid > 0L) {
            loadVideo(currentBvid, currentAid, currentCid, currentTitle)
        }
    }

    private fun resolvePreferredQn(): Int {
        val saved = prefs.getInt("BNPreferredQuality", 0)
        if (saved == 112) return 116
        if (saved >= 64) return saved
        return if (AccountSession.isMainLoggedIn()) 116 else 64
    }

    private fun logPlayurlDiagnostic(bvid: String, cid: Long, reqQn: Int, body: String) {
        try {
            val data = JSONObject(body).optJSONObject("data") ?: return
            val acceptArr = data.optJSONArray("accept_quality")
            val acceptList = buildList {
                if (acceptArr != null) {
                    for (i in 0 until acceptArr.length()) {
                        add(acceptArr.optInt(i))
                    }
                }
            }
            val dashObj = data.optJSONObject("dash")
            val videosArr = dashObj?.optJSONArray("video")
            val trackPairs = LinkedHashSet<String>()
            if (videosArr != null) {
                for (i in 0 until videosArr.length()) {
                    val v = videosArr.optJSONObject(i) ?: continue
                    trackPairs.add("${v.optInt("id")}:${v.optInt("codecid")}")
                }
            }
            BvLogManager.i("playurl_diag bvid=$bvid cid=$cid req_qn=$reqQn accept=$acceptList tracks=$trackPairs")
        } catch (_: Throwable) {
        }
    }

    private suspend fun fetchPlayurl(bvid: String, cid: Long, qn: Int): String? {
        BvHttpClient.ensureSessionReady()
        val dashUrl = BiliCore.apiDashPlayurlUrl(bvid, cid, qn)
        if (dashUrl != null) {
            val res = BvHttpClient.rawGet(dashUrl, accountSlot = -1)
            if (res.isSuccess) return res.getOrNull()
        }
        val durlUrl = BiliCore.apiPlayurlUrl(bvid, cid, qn) ?: return null
        return BvHttpClient.rawGet(durlUrl, accountSlot = -1).getOrNull()
    }

    private fun preparePlayback(snap: PlayerSnapshot, seekMs: Long, play: Boolean) {
        val source = buildMediaSource(snap, failoverIndex) ?: run {
            initialLoading = false
            listener?.onPlaybackError("无法构建媒体播放源")
            return
        }
        startRequestedAtMs = System.currentTimeMillis()
        pendingSeekMs = seekMs
        pendingPlayWhenReady = play
        loudnessProcessor.setLoudness(snap.loudness)
        loudnessProcessor.setMode(BvPlaybackSettings.loudnessMode)
        exoPlayer.setMediaSource(source)
        if (seekMs > 0L) exoPlayer.seekTo(seekMs)
        exoPlayer.volume = 1f
        exoPlayer.playbackParameters = PlaybackParameters(if (temporaryFastRateActive) 2.0f else persistedSpeed)
        exoPlayer.playWhenReady = play
        exoPlayer.prepare()
    }

    private fun tryFailover(): Boolean {
        val snap = currentSnapshot ?: return false
        val maxCandidate = maxFailoverCandidates(snap)
        if (failoverIndex + 1 >= maxCandidate) return false
        failoverIndex++
        val pos = exoPlayer.currentPosition.coerceAtLeast(0L)
        val play = exoPlayer.playWhenReady
        BvLogManager.i("CDN failover #$failoverIndex for $currentBvid")
        preparePlayback(snap, seekMs = pos, play = play)
        return true
    }

    private fun maxFailoverCandidates(snap: PlayerSnapshot): Int {
        return if (snap.mediaType == "dash" && snap.dashVideo != null) {
            (1 + snap.dashVideo.backupUrls.size).coerceAtMost(3)
        } else {
            snap.progressiveUrls.size.coerceAtMost(3)
        }
    }

    private fun buildMediaSource(snap: PlayerSnapshot, candidateIdx: Int): MediaSource? {
        if (snap.mediaType == "dash" && snap.dashVideo != null) {
            val vUrl = orderedCandidate(snap.dashVideo, candidateIdx) ?: return null
            activeVideoUrl = vUrl
            val videoSource = ProgressiveMediaSource.Factory(dataSourceFactory)
                .createMediaSource(MediaItem.fromUri(Uri.parse(vUrl)))

            val audio = snap.dashAudio
            if (audio != null) {
                val aUrl = orderedCandidate(audio, candidateIdx) ?: audio.url
                activeAudioUrl = aUrl
                val audioSource = ProgressiveMediaSource.Factory(dataSourceFactory)
                    .createMediaSource(MediaItem.fromUri(Uri.parse(aUrl)))
                return MergingMediaSource(true, videoSource, audioSource)
            }
            activeAudioUrl = ""
            return videoSource
        }

        if (snap.progressiveUrls.isNotEmpty()) {
            val idx = candidateIdx.coerceIn(0, snap.progressiveUrls.lastIndex)
            val url = snap.progressiveUrls[idx]
            activeVideoUrl = url
            activeAudioUrl = ""
            return ProgressiveMediaSource.Factory(dataSourceFactory)
                .createMediaSource(MediaItem.fromUri(Uri.parse(url)))
        }
        return null
    }

    private fun orderedCandidate(track: DashTrackInfo, index: Int): String? {
        val all = ArrayList<String>(1 + track.backupUrls.size)
        all.add(track.url)
        all.addAll(track.backupUrls)
        val arrJson = JSONArray(all).toString()
        val orderedJson = BiliCore.cdnOrder(arrJson)
        val list = if (!orderedJson.isNullOrBlank()) {
            try {
                val a = JSONArray(orderedJson)
                List(a.length()) { i -> a.optString(i) }.filter { it.isNotBlank() }
            } catch (_: Throwable) {
                all
            }
        } else {
            all
        }
        return list.getOrNull(index.coerceIn(0, (list.size - 1).coerceAtLeast(0)))
    }

    private fun emitSnapshot(): PlayerSnapshot? {
        val snap = BiliModels.parsePlayerSnapshot(BiliCore.playerSnapshot(playerHandle))
        currentSnapshot = snap
        if (snap != null) listener?.onSnapshotChanged(snap)
        return snap
    }

    fun saveProgress(completed: Boolean) {
        if (released || currentBvid.isBlank() || currentCid <= 0L) return
        val key = "resume_${currentBvid}_$currentCid"
        if (completed) {
            prefs.edit().remove(key).apply()
            return
        }
        val posSec = exoPlayer.currentPosition / 1000L
        val durSec = exoPlayer.duration / 1000L
        if (posSec > 5L && (durSec <= 0L || posSec < durSec - 8L)) {
            prefs.edit().putLong(key, posSec).apply()
        }
    }

    private fun getSavedResumeSec(bvid: String, cid: Long): Long {
        return prefs.getLong("resume_${bvid}_$cid", 0L)
    }

    fun currentTitleText(): String = currentTitle

    fun isPlaying(): Boolean = exoPlayer.isPlaying || exoPlayer.playWhenReady

    private fun formatBitrate(bps: Long): String {
        if (bps <= 0L) return "--"
        return if (bps >= 1_000_000L) {
            String.format(Locale.US, "%.2f Mbps", bps / 1_000_000.0)
        } else {
            String.format(Locale.US, "%.0f kbps", bps / 1_000.0)
        }
    }

    fun currentStatsTitle(): String {
        val qLabel = currentSnapshot?.qualityLabel?.ifBlank { null } ?: "媒体信息"
        return "视频统计信息 · $qLabel"
    }

    fun hasAudioTrack(): Boolean {
        return exoPlayer.audioFormat != null ||
            currentSnapshot?.dashAudio != null ||
            currentSnapshot?.mediaType != "dash"
    }

    fun currentVideoDecoderName(): String = activeVideoDecoderName

    fun currentStatsText(renderFps: Float = 0f, displayHz: Float = 0f): String {
        val snap = currentSnapshot
        val vFmt = exoPlayer.videoFormat
        val aFmt = exoPlayer.audioFormat

        val rate = if (temporaryFastRateActive) 2.0f else persistedSpeed
        val rateStr = if (abs(rate - rate.toInt()) < 0.01f) {
            "${rate.toInt()}×"
        } else {
            String.format(Locale.US, "%.2g×", rate)
        }
        val playState = when {
            exoPlayer.playbackState == Player.STATE_BUFFERING -> "缓冲中"
            exoPlayer.isPlaying -> "播放中 ($rateStr)"
            else -> "已暂停"
        }
        val bvidStr = currentBvid.ifBlank { "--" }

        val w = vFmt?.width?.takeIf { it > 0 } ?: snap?.dashVideo?.width ?: 0
        val h = vFmt?.height?.takeIf { it > 0 } ?: snap?.dashVideo?.height ?: 0
        val fpsStr = when {
            vFmt != null && vFmt.frameRate > 0f -> String.format(Locale.US, "%.1f", vFmt.frameRate)
            !snap?.dashVideo?.frameRate.isNullOrBlank() -> snap!!.dashVideo!!.frameRate
            else -> "--"
        }
        val qLabel = snap?.qualityLabel?.ifBlank { "${snap.quality}" } ?: "$preferredQn"
        val resText = if (w > 0 && h > 0) {
            "${w}×${h} @ $fpsStr fps ($qLabel)"
        } else {
            "$qLabel (${snap?.quality ?: preferredQn})"
        }

        val rawVCodec = snap?.dashVideo?.codec?.ifBlank { null }
            ?: vFmt?.codecs?.ifBlank { null }
            ?: vFmt?.sampleMimeType?.substringAfter('/')
            ?: ""
        val vCodecId = snap?.dashVideo?.codecid ?: 0
        val vFamily = when {
            vCodecId == 12 || rawVCodec.startsWith("hev", true) || rawVCodec.startsWith("hvc", true) || vFmt?.sampleMimeType?.contains("hevc", true) == true -> "HEVC"
            vCodecId == 13 || rawVCodec.startsWith("av01", true) || vFmt?.sampleMimeType?.contains("av01", true) == true -> "AV1"
            vCodecId == 7 || rawVCodec.startsWith("avc", true) || vFmt?.sampleMimeType?.contains("avc", true) == true -> "AVC/H.264"
            else -> "Video"
        }
        val vBitrate = formatBitrate((snap?.dashVideo?.bandwidth ?: 0L).takeIf { it > 0L } ?: (vFmt?.bitrate?.toLong()?.takeIf { it > 0L } ?: 0L))
        val decSuffix = activeVideoDecoderName.takeIf { it.isNotBlank() }?.let { " · $it" } ?: ""
        val videoText = if (rawVCodec.isNotBlank()) "$rawVCodec ($vFamily) · $vBitrate$decSuffix" else "$vFamily · $vBitrate$decSuffix"

        val hasAudio = snap?.mediaType != "dash" || snap.dashAudio != null || aFmt != null
        val audioText = if (!hasAudio) {
            "无音轨 (纯视频流)"
        } else {
            val rawACodec = snap?.dashAudio?.codec?.ifBlank { null }
                ?: aFmt?.codecs?.ifBlank { null }
                ?: aFmt?.sampleMimeType?.substringAfter('/')
                ?: ""
            val aFamily = when {
                rawACodec.contains("flac", true) -> "FLAC"
                rawACodec.contains("ec-3", true) || rawACodec.contains("ac-3", true) -> "Dolby"
                else -> "AAC"
            }
            val aBitrate = formatBitrate((snap?.dashAudio?.bandwidth ?: 0L).takeIf { it > 0L } ?: (aFmt?.bitrate?.toLong()?.takeIf { it > 0L } ?: 0L))
            if (rawACodec.isNotBlank()) "$rawACodec ($aFamily) · $aBitrate" else "随流内嵌 AAC"
        }

        val proto = if (snap?.mediaType == "dash") "DASH 双轨直流" else "Progressive MP4"
        val bufSec = (exoPlayer.bufferedPosition - exoPlayer.currentPosition).coerceAtLeast(0L) / 1000.0
        val cdnHost = try {
            Uri.parse(activeVideoUrl).host?.ifBlank { "--" } ?: "--"
        } catch (_: Throwable) {
            "--"
        }
        val failoverSuffix = if (failoverIndex > 0) " (备用 #$failoverIndex)" else ""
        val loudText = when (BvPlaybackSettings.loudnessMode) {
            BvPlaybackSettings.LOUDNESS_STANDARD -> if (loudnessProcessor.isMetadataValid()) {
                val gdb = loudnessProcessor.currentTargetGainDb(BvPlaybackSettings.LOUDNESS_STANDARD)
                String.format(
                    Locale.US,
                    "标准 · 原始 %.1f LUFS · 补偿 %+.1f dB (实时DSP)",
                    loudnessProcessor.currentMeasuredI(),
                    gdb,
                )
            } else {
                "标准 · 自动平衡不同视频间音量 (实时DSP)"
            }
            BvPlaybackSettings.LOUDNESS_HIGH -> if (loudnessProcessor.isMetadataValid()) {
                val gdb = loudnessProcessor.currentTargetGainDb(BvPlaybackSettings.LOUDNESS_HIGH)
                String.format(
                    Locale.US,
                    "高动态 · 原始 %.1f LUFS · 补偿 %+.1f dB (实时DSP+削峰)",
                    loudnessProcessor.currentMeasuredI(),
                    gdb,
                )
            } else {
                "高动态 · 保留细节与削峰保护 (实时DSP)"
            }
            else -> "关闭 · 保留视频原始音量"
        }

        val fpsLine = when {
            renderFps >= 5f && displayHz > 1f ->
                String.format(Locale.US, "\n渲染帧率: %.1f fps · 屏幕 %.0f Hz", renderFps, displayHz)
            displayHz > 1f ->
                String.format(Locale.US, "\n屏幕刷新率: %.0f Hz (弹幕待机)", displayHz)
            else -> ""
        }

        return buildString {
            append("视频编号: ").append(bvidStr).append(" · CID ").append(currentCid).append(" · ").append(playState).append('\n')
            append("画质分辨率: ").append(resText).append('\n')
            append("视频编码: ").append(videoText).append('\n')
            append("音频编码: ").append(audioText).append('\n')
            append("传输缓冲: ").append(proto).append(" · 缓冲 ").append(String.format(Locale.US, "%.1fs", bufSec)).append('\n')
            append("CDN: ").append(cdnHost).append(failoverSuffix).append('\n')
            append("音量均衡: ").append(loudText)
            append(fpsLine)
        }
    }

    fun loudnessStatusSummary(mode: String = BvPlaybackSettings.loudnessMode): String {
        if (!hasAudioTrack()) return "当前视频无音轨"
        return when (mode) {
            BvPlaybackSettings.LOUDNESS_OFF -> "已关闭，保留视频原始音量"
            BvPlaybackSettings.LOUDNESS_STANDARD -> if (loudnessProcessor.isMetadataValid()) {
                String.format(
                    Locale.US,
                    "自动平衡不同视频间的音量 · 原始 %.1f LUFS · 补偿 %+.1f dB",
                    loudnessProcessor.currentMeasuredI(),
                    loudnessProcessor.currentTargetGainDb(mode),
                )
            } else {
                "自动平衡不同视频间的音量 · 实时自适应"
            }
            else -> if (loudnessProcessor.isMetadataValid()) {
                String.format(
                    Locale.US,
                    "平衡音量的同时保留更多细节 · 原始 %.1f LUFS · 补偿 %+.1f dB",
                    loudnessProcessor.currentMeasuredI(),
                    loudnessProcessor.currentTargetGainDb(mode),
                )
            } else {
                "平衡音量的同时保留更多细节 · 削峰保护"
            }
        }
    }

    fun setLoudnessMode(mode: String) {
        BvPlaybackSettings.loudnessMode = mode
        loudnessProcessor.setMode(mode)
    }

    fun applyDanmakuSettingsFromPrefs() {
        BiliCore.danmakuConfigure(danmakuHandle, BvPlaybackSettings.buildDanmakuConfigJson())
    }

    private fun updatePlatformMediaSessionState(isPlaying: Boolean) {
        val ms = mediaSession ?: return
        try {
            val state = if (isPlaying) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED
            val actions = PlaybackState.ACTION_PLAY or
                PlaybackState.ACTION_PAUSE or
                PlaybackState.ACTION_PLAY_PAUSE or
                PlaybackState.ACTION_SEEK_TO
            val ps = PlaybackState.Builder()
                .setActions(actions)
                .setState(state, exoPlayer.currentPosition.coerceAtLeast(0L), if (temporaryFastRateActive) 2.0f else persistedSpeed)
                .build()
            ms.setPlaybackState(ps)
        } catch (_: Throwable) {
        }
    }

    private fun logPlaybackSummary(reason: String) {
        if (currentBvid.isBlank() && !firstFrameRenderedForLoad) return
        if (rebufferStartUptimeMs > 0L) {
            rebufferTotalMsForLoad += (SystemClock.uptimeMillis() - rebufferStartUptimeMs).coerceAtLeast(0L)
            rebufferStartUptimeMs = 0L
        }
        BvLogManager.i(
            "playback_summary reason=$reason bvid=$currentBvid qn=${currentSnapshot?.quality ?: preferredQn} " +
                "first_frame_ms=$firstFrameMsForLoad rebuffer_count=$rebufferCountForLoad " +
                "rebuffer_ms=$rebufferTotalMsForLoad dropped=$droppedTotalForLoad " +
                "decoder=${activeVideoDecoderName.ifBlank { "none" }}",
        )
    }

    fun release() {
        if (released) return
        logPlaybackSummary("release")
        saveProgress(completed = false)
        reportHeartbeat(completed = false)
        initialLoading = false
        released = true
        listener = null
        BvPlaybackSettings.removeLoudnessModeListener(loudnessModeListener)
        BvPlaybackService.attachController(null)
        BvPlaybackService.stop(appContext)
        scope.cancel()
        mediaSession?.isActive = false
        mediaSession?.release()
        mediaSession = null
        exoPlayer.stop()
        exoPlayer.clearVideoSurface()
        exoPlayer.release()
        BiliCore.playerDestroy(playerHandle)
        BiliCore.danmakuDestroy(danmakuHandle)
    }
}
