package com.dsh.bilinative.ui.account

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.app.Dialog
import android.content.Context
import android.graphics.Bitmap
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.view.WindowManager
import android.view.animation.DecelerateInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.dsh.bilinative.ui.common.BvLoadingSpinnerView
import android.widget.TextView
import com.dsh.bilinative.R
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal object QrMatrixParser {
    data class QrMatrix(val size: Int, val flatBits: String)

    fun parse(rawJson: String?): QrMatrix? {
        if (rawJson.isNullOrBlank()) return null
        return try {
            val json = org.json.JSONObject(rawJson)
            val size = json.optInt("size", 0)
            if (size <= 0) return null
            val expectedLen = size * size
            val flat = json.optString("modules", "")
            if (flat.length >= expectedLen) {
                return QrMatrix(size, flat.substring(0, expectedLen))
            }
            val rows = json.optJSONArray("rows") ?: return null
            if (rows.length() != size) return null
            val sb = StringBuilder(expectedLen)
            for (y in 0 until size) {
                val row = rows.optString(y)
                if (row.length < size) return null
                sb.append(row, 0, size)
            }
            QrMatrix(size, sb.toString())
        } catch (_: Throwable) {
            null
        }
    }
}

/**
 * 1:1 port of iOS `BNLoginViewController`:
 * - `420 x 450dp` `BackgroundElevated` modal card (`r = 16dp`, shadow elevation `16dp`)
 * - `44dp` top-right close button (`ic_close_18`)
 * - White `224dp` (`r = 12dp`) QR plate with `200dp` sharp Rust-encoded QR code
 * - QR alpha dims to `0.16f` on login success (holding `ic_check_filled_18` + `0.85s` before dismiss),
 *   and `0.28f` when expired
 * - `44dp` `ControlFill` (`r = 8dp`) `"刷新二维码"` button & footer `"扫码登录后观看高画质视频"`
 */
class QrLoginDialog @JvmOverloads constructor(
    context: Context,
    private val targetSlot: Int,
    private val onSuccess: () -> Unit = {},
    private val titleOverride: String? = null,
    private val subtitleOverride: String? = null,
) : Dialog(context, android.R.style.Theme_Translucent_NoTitleBar_Fullscreen) {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var pollJob: Job? = null
    private var dismissing = false

    private lateinit var modalRoot: FrameLayout
    private lateinit var modalCard: FrameLayout
    private lateinit var qrImage: ImageView
    private lateinit var loadingSpinner: BvLoadingSpinnerView
    private lateinit var successIcon: ImageView
    private lateinit var statusLabel: TextView
    private lateinit var refreshButton: TextView

    @Suppress("DEPRECATION")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        requestWindowFeature(Window.FEATURE_NO_TITLE)
        window?.let { win ->
            win.setBackgroundDrawable(ColorDrawable(0))
            win.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
            win.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN)
            win.addFlags(WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN)
            WindowCompat.setDecorFitsSystemWindows(win, false)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                win.attributes = win.attributes.apply {
                    layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
                }
            }
        }

        val card = FrameLayout(context).apply {
            background = GradientDrawable().apply {
                cornerRadius = BvTheme.dp(BvTheme.Radius.PANEL.toInt()).toFloat()
                setColor(BvTheme.color(ColorRole.BackgroundElevated))
            }
            elevation = BvTheme.dp(16).toFloat()
            minimumHeight = BvTheme.dp(450)
            isClickable = true
        }
        modalCard = card

        val closeBtn = FrameLayout(context).apply {
            isClickable = true
            isFocusable = true
            setOnClickListener { dismiss() }
        }
        val closeIcon = ImageView(context).apply {
            setImageResource(R.drawable.ic_close_18)
            setColorFilter(BvTheme.color(ColorRole.TextSecondary))
        }
        closeBtn.addView(closeIcon, FrameLayout.LayoutParams(BvTheme.dp(18), BvTheme.dp(18), Gravity.CENTER))
        card.addView(closeBtn, FrameLayout.LayoutParams(BvTheme.dp(44), BvTheme.dp(44), Gravity.TOP or Gravity.END).apply {
            topMargin = BvTheme.dp(BvTheme.Space.S8)
            marginEnd = BvTheme.dp(BvTheme.Space.S8)
        })

        val col = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(BvTheme.dp(24), BvTheme.dp(28), BvTheme.dp(24), BvTheme.dp(24))
        }

        val defaultTitle = if (targetSlot == 1) "添加副账号" else "登录哔哩哔哩"
        val defaultSubtitle = if (targetSlot == 1) "扫码登录第二个独立 Bilibili 账号" else "使用手机哔哩哔哩扫码"

        val titleView = TextView(context).apply {
            text = titleOverride ?: defaultTitle
            BvTheme.applyText(this, TextRole.SectionTitle, ColorRole.TextPrimary)
        }
        val subView = TextView(context).apply {
            text = subtitleOverride ?: defaultSubtitle
            BvTheme.applyText(this, TextRole.Meta, ColorRole.TextSecondary)
        }
        col.addView(titleView, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ))
        col.addView(subView, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = BvTheme.dp(6)
            bottomMargin = BvTheme.dp(16)
        })

        val qrPlate = FrameLayout(context).apply {
            background = GradientDrawable().apply {
                cornerRadius = BvTheme.dp(BvTheme.Radius.SURFACE.toInt()).toFloat()
                setColor(BvTheme.QR_BACKGROUND)
            }
        }
        qrImage = ImageView(context).apply {
            scaleType = ImageView.ScaleType.FIT_CENTER
        }
        loadingSpinner = BvLoadingSpinnerView(context, ColorRole.TextSecondary)
        qrPlate.addView(qrImage, FrameLayout.LayoutParams(BvTheme.dp(200), BvTheme.dp(200), Gravity.CENTER))
        qrPlate.addView(loadingSpinner, FrameLayout.LayoutParams(BvTheme.dp(32), BvTheme.dp(32), Gravity.CENTER))
        col.addView(qrPlate, LinearLayout.LayoutParams(BvTheme.dp(224), BvTheme.dp(224)))

        val statusRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            minimumHeight = BvTheme.dp(24)
        }
        successIcon = ImageView(context).apply {
            setImageResource(R.drawable.ic_check_filled_18)
            setColorFilter(BvTheme.color(ColorRole.Success))
            visibility = View.GONE
        }
        statusLabel = TextView(context).apply {
            gravity = Gravity.CENTER
            maxLines = 2
            BvTheme.applyText(this, TextRole.Body, ColorRole.TextSecondary)
        }
        statusRow.addView(successIcon, LinearLayout.LayoutParams(BvTheme.dp(18), BvTheme.dp(18)).apply {
            marginEnd = BvTheme.dp(BvTheme.Space.S8)
        })
        statusRow.addView(statusLabel)
        col.addView(statusRow, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = BvTheme.dp(14)
        })

        refreshButton = TextView(context).apply {
            text = "刷新二维码"
            gravity = Gravity.CENTER
            minWidth = BvTheme.dp(132)
            setPadding(BvTheme.dp(20), 0, BvTheme.dp(20), 0)
            visibility = View.GONE
            isClickable = true
            isFocusable = true
            BvTheme.applyText(this, TextRole.Button, ColorRole.TextPrimary)
            background = GradientDrawable().apply {
                cornerRadius = BvTheme.dp(BvTheme.Radius.CONTROL.toInt()).toFloat()
                setColor(BvTheme.color(ColorRole.ControlFill))
            }
            setOnClickListener {
                qrImage.alpha = 1f
                successIcon.visibility = View.GONE
                statusLabel.text = ""
                startQrFlow()
            }
        }
        col.addView(refreshButton, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            BvTheme.dp(44)
        ).apply {
            topMargin = BvTheme.dp(10)
        })

        val footer = TextView(context).apply {
            text = "扫码登录后观看高画质视频"
            gravity = Gravity.CENTER
            maxLines = 2
            BvTheme.applyText(this, TextRole.Micro, ColorRole.TextTertiary)
        }
        col.addView(footer, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = BvTheme.dp(14)
        })

        card.addView(col, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.WRAP_CONTENT
        ))

        val cardWidthPx = minOf(
            BvTheme.dp(420),
            (context.resources.displayMetrics.widthPixels - BvTheme.dp(32)).coerceAtLeast(BvTheme.dp(280))
        )
        val root = FrameLayout(context).apply {
            setBackgroundColor(BvTheme.color(ColorRole.Overlay))
            setPadding(BvTheme.dp(16), BvTheme.dp(16), BvTheme.dp(16), BvTheme.dp(16))
            addView(card, FrameLayout.LayoutParams(cardWidthPx, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
            setOnClickListener { dismiss() }
        }
        modalRoot = root
        setContentView(root)
        window?.let { win ->
            win.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
            WindowCompat.getInsetsController(win, win.decorView).apply {
                systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                hide(WindowInsetsCompat.Type.statusBars())
            }
        }
        setCanceledOnTouchOutside(true)

        if (!BvTheme.reduceMotion) {
            root.alpha = 0f
            card.scaleX = 0.94f
            card.scaleY = 0.94f
            root.animate().alpha(1f).setDuration(BvTheme.Motion.FADE_MS).setInterpolator(DecelerateInterpolator()).start()
            card.animate().scaleX(1f).scaleY(1f).setDuration(BvTheme.Motion.FADE_MS).setInterpolator(DecelerateInterpolator(1.6f)).start()
        }

        startQrFlow()
    }

    private fun startQrFlow() {
        pollJob?.cancel()
        pollJob = scope.launch {
            loadingSpinner.visibility = View.GONE
            qrImage.setImageBitmap(null)
            qrImage.alpha = 1f
            successIcon.visibility = View.GONE
            refreshButton.visibility = View.GONE
            statusLabel.text = ""
            statusLabel.setTextColor(BvTheme.color(ColorRole.TextSecondary))

            BiliCore.loginResetForSlot(targetSlot)
            val genUrl = BiliCore.apiQrGenerateUrl()
            if (genUrl.isNullOrBlank()) {
                showError("二维码地址生成失败", dimQr = false)
                return@launch
            }
            val genBody = BvHttpClient.rawGet(genUrl, accountSlot = -2).getOrElse {
                showError("网络请求失败：${it.message ?: "请检查网络"}", dimQr = false)
                return@launch
            }
            val genJson = BiliCore.loginParseGenerate(genBody)
            val snap = BiliModels.parseLoginSnapshot(genJson)
            if (snap == null || snap.qrUrl.isBlank()) {
                showError(BiliCore.lastError().ifBlank { "二维码解析失败" }, dimQr = false)
                return@launch
            }

            val bmp = withContext(Dispatchers.Default) {
                encodeQrBitmap(snap.qrUrl, BvTheme.dp(200))
            }
            loadingSpinner.visibility = View.GONE
            if (bmp == null) {
                showError("二维码绘制失败", dimQr = false)
                return@launch
            }
            qrImage.setImageDrawable(
                BitmapDrawable(context.resources, bmp).apply {
                    isFilterBitmap = false
                    setAntiAlias(false)
                },
            )
            qrImage.alpha = 1f
            statusLabel.text = snap.message.ifBlank { "等待手机扫码" }
            statusLabel.setTextColor(BvTheme.color(ColorRole.TextPrimary))

            while (isActive && !dismissing) {
                delay(2000L)
                val pollUrl = BiliCore.loginPollUrl()
                if (pollUrl.isNullOrBlank()) break
                val resp = BvHttpClient.rawGetResponse(pollUrl, accountSlot = -2).getOrNull() ?: continue
                val pollJson = BiliCore.loginParsePoll(resp.body, resp.setCookieHeader)
                val pollSnap = BiliModels.parseLoginSnapshot(pollJson)
                if (pollSnap == null) {
                    val err = BiliCore.lastError()
                    if (err.isNotBlank()) showError(err, dimQr = false)
                    break
                }
                when (pollSnap.state) {
                    2 -> {
                        statusLabel.text = "等待手机扫码"
                        statusLabel.setTextColor(BvTheme.color(ColorRole.TextPrimary))
                    }
                    3 -> {
                        statusLabel.text = "已扫码，请在手机确认登录"
                        statusLabel.setTextColor(BvTheme.color(ColorRole.AccentText))
                    }
                    4 -> {
                        showSuccessState()
                        AccountSession.onQrLoginConfirmed(
                            slot = pollSnap.targetSlot,
                            credentialJson = pollSnap.credentialJson,
                            redirectUrl = pollSnap.redirectUrl,
                        )
                        delay(850L)
                        if (!dismissing) {
                            onSuccess()
                            dismiss()
                        }
                        return@launch
                    }
                    5 -> {
                        showError("二维码已失效，请刷新", dimQr = true)
                        return@launch
                    }
                    6 -> {
                        showError(pollSnap.message.ifBlank { "登录没有完成，请重试" }, dimQr = false)
                        return@launch
                    }
                }
            }
        }
    }

    private fun showSuccessState() {
        loadingSpinner.visibility = View.GONE
        qrImage.alpha = 0.16f
        successIcon.visibility = View.VISIBLE
        statusLabel.text = "登录成功"
        statusLabel.setTextColor(BvTheme.color(ColorRole.Success))
        refreshButton.visibility = View.GONE
    }

    private fun showError(msg: String, dimQr: Boolean) {
        loadingSpinner.visibility = View.GONE
        qrImage.alpha = if (dimQr) 0.28f else 1f
        successIcon.visibility = View.GONE
        statusLabel.text = msg
        statusLabel.setTextColor(
            BvTheme.color(if (dimQr) ColorRole.TextSecondary else ColorRole.Danger)
        )
        refreshButton.visibility = View.VISIBLE
    }

    override fun dismiss() {
        if (dismissing) return
        dismissing = true
        pollJob?.cancel()
        scope.cancel()
        if (BvTheme.reduceMotion || !::modalRoot.isInitialized || !::modalCard.isInitialized) {
            super.dismiss()
            return
        }
        var completed = false
        modalCard.animate().cancel()
        modalRoot.animate().cancel()
        modalCard.animate().scaleX(0.95f).scaleY(0.95f).setDuration(110L).start()
        modalRoot.animate()
            .alpha(0f)
            .setDuration(110L)
            .setListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    if (!completed) {
                        completed = true
                        super@QrLoginDialog.dismiss()
                    }
                }

                override fun onAnimationCancel(animation: Animator) {
                    if (!completed) {
                        completed = true
                        super@QrLoginDialog.dismiss()
                    }
                }
            })
            .start()
    }

    private fun encodeQrBitmap(content: String, sizePx: Int): Bitmap? {
        return try {
            val raw = BiliCore.qrEncodeJson(content) ?: return null
            val matrix = QrMatrixParser.parse(raw) ?: return null
            val modules = matrix.size
            val bits = matrix.flatBits
            val quiet = 2
            val totalModules = modules + quiet * 2
            val modulePx = (sizePx / totalModules).coerceAtLeast(2)
            val bmpSize = totalModules * modulePx
            val bmp = Bitmap.createBitmap(bmpSize, bmpSize, Bitmap.Config.ARGB_8888)
            val canvas = android.graphics.Canvas(bmp)
            canvas.drawColor(BvTheme.QR_BACKGROUND)
            val paint = android.graphics.Paint().apply {
                color = BvTheme.QR_FOREGROUND
                isAntiAlias = false
                style = android.graphics.Paint.Style.FILL
            }
            for (y in 0 until modules) {
                val top = (y + quiet) * modulePx.toFloat()
                val bottom = top + modulePx
                val rowOffset = y * modules
                for (x in 0 until modules) {
                    if (bits[rowOffset + x] == '1') {
                        val left = (x + quiet) * modulePx.toFloat()
                        canvas.drawRect(left, top, left + modulePx, bottom, paint)
                    }
                }
            }
            bmp
        } catch (_: Throwable) {
            null
        }
    }
}
