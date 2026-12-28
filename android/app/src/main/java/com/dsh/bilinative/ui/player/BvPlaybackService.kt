package com.dsh.bilinative.ui.player

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import com.dsh.bilinative.MainActivity
import com.dsh.bilinative.R
import com.dsh.bilinative.core.BvLogManager
import java.lang.ref.WeakReference

/**
 * Lightweight foreground Service kept active ONLY when background audio playback is allowed and active.
 */
class BvPlaybackService : Service() {

    companion object {
        private const val CHANNEL_ID = "biliview_playback"
        private const val NOTIF_ID = 10042
        private const val ACTION_TOGGLE_PLAY = "com.dsh.bilinative.ACTION_TOGGLE_PLAY"
        private const val ACTION_STOP_BG = "com.dsh.bilinative.ACTION_STOP_BG"

        @Volatile
        private var controllerRef: WeakReference<BvPlayerController>? = null

        @Volatile
        var perVideoBackgroundOverride: Boolean? = null

        fun attachController(controller: BvPlayerController?) {
            controllerRef = controller?.let { WeakReference(it) }
            perVideoBackgroundOverride = null
        }

        fun effectiveBackgroundPlayEnabled(): Boolean {
            return perVideoBackgroundOverride ?: BvPlaybackSettings.backgroundPlayEnabled
        }

        fun start(context: Context) {
            val intent = Intent(context, BvPlaybackService::class.java)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (t: Throwable) {
                BvLogManager.w("BvPlaybackService.start failed: ${t.message}")
            }
        }

        fun stop(context: Context) {
            try {
                context.stopService(Intent(context, BvPlaybackService::class.java))
            } catch (_: Throwable) {
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_TOGGLE_PLAY -> {
                controllerRef?.get()?.togglePlayPause()
                updateNotification()
                return START_NOT_STICKY
            }
            ACTION_STOP_BG -> {
                controllerRef?.get()?.pause()
                stopSelf()
                return START_NOT_STICKY
            }
        }
        ensureChannel()
        val notif = buildNotification()
        try {
            val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
            } else {
                0
            }
            ServiceCompat.startForeground(this, NOTIF_ID, notif, type)
        } catch (t: Throwable) {
            BvLogManager.e("startForeground failed: ${t.javaClass.simpleName} ${t.message}")
            stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun updateNotification() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        nm.notify(NOTIF_ID, buildNotification())
    }

    private fun buildNotification(): Notification {
        val ctrl = controllerRef?.get()
        val title = ctrl?.currentTitleText()?.ifBlank { "BiliView 后台听视频" } ?: "BiliView 后台听视频"
        val playing = ctrl?.isPlaying() == true

        val openIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val toggleIntent = PendingIntent.getService(
            this,
            1,
            Intent(this, BvPlaybackService::class.java).apply { action = ACTION_TOGGLE_PLAY },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_play_filled_20)
            .setContentTitle(title)
            .setContentText(if (playing) "正在后台播放音频" else "已暂停")
            .setContentIntent(openIntent)
            .setOngoing(playing)
            .setOnlyAlertOnce(true)
            .addAction(
                if (playing) R.drawable.ic_pause_20 else R.drawable.ic_play_20,
                if (playing) "暂停" else "播放",
                toggleIntent,
            )
            .build()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val ch = NotificationChannel(
            CHANNEL_ID,
            "后台音视频播放",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            setShowBadge(false)
        }
        nm.createNotificationChannel(ch)
    }

    override fun onDestroy() {
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}
