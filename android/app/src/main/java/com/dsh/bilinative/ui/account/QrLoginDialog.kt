package com.dsh.bilinative.ui.account

import android.app.Dialog
import android.content.Context
import android.graphics.Bitmap
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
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

/**
 * 1:1 port of iOS `BNLoginViewController`:
 * - `420 x 450dp` `BackgroundElevated` modal card (`r = 16dp`, shadow elevation `16dp`)
 * - `44dp` top-right close button (`ic_close_18`)
 * - White `224dp` (`r = 12dp`) QR plate with `200dp` ZXing QR code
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
) : Dialog(context) {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var pollJob: Job? = null
    private var dismissing = false

    private lateinit var qrImage: ImageView
    private lateinit var loadingSpinner: BvLoadingSpinnerView
    private lateinit var successIcon: ImageView
    private lateinit var statusLabel: TextView
    private lateinit var refreshButton: TextView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        requestWindowFeature(Window.FEATURE_NO_TITLE)
        window?.setBackgroundDrawable(ColorDrawable(0))

        val card = FrameLayout(context).apply {
            background = GradientDrawable().apply {
                cornerRadius = BvTheme.dp(BvTheme.Radius.PANEL.toInt()).toFloat()
                setColor(BvTheme.color(ColorRole.BackgroundElevated))
            }
            elevation = BvTheme.dp(16).toFloat()
            minimumHeight = BvTheme.dp(450)
        }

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
            setPadding(BvTheme.dp(16), BvTheme.dp(16), BvTheme.dp(16), BvTheme.dp(16))
            addView(card, FrameLayout.LayoutParams(cardWidthPx, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
        }
        setContentView(root)
        setCanceledOnTouchOutside(true)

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
            qrImage.setImageBitmap(bmp)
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
        dismissing = true
        pollJob?.cancel()
        scope.cancel()
        super.dismiss()
    }

    private fun encodeQrBitmap(content: String, sizePx: Int): Bitmap? {
        return try {
            val raw = BiliCore.qrEncodeJson(content) ?: return null
            val json = org.json.JSONObject(raw)
            val modules = json.optInt("size", 0)
            val rows = json.optJSONArray("rows") ?: return null
            if (modules <= 0 || rows.length() != modules) return null

            val quiet = 1
            val totalModules = modules + quiet * 2
            val bmp = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
            val canvas = android.graphics.Canvas(bmp)
            canvas.drawColor(BvTheme.QR_BACKGROUND)
            val paint = android.graphics.Paint().apply {
                color = BvTheme.QR_FOREGROUND
                isAntiAlias = false
                style = android.graphics.Paint.Style.FILL
            }
            val scale = sizePx.toFloat() / totalModules.toFloat()
            for (y in 0 until modules) {
                val row = rows.optString(y)
                val top = kotlin.math.floor((y + quiet) * scale)
                val bottom = kotlin.math.ceil((y + quiet + 1) * scale)
                for (x in 0 until minOf(modules, row.length)) {
                    if (row[x] == '1') {
                        val left = kotlin.math.floor((x + quiet) * scale)
                        val right = kotlin.math.ceil((x + quiet + 1) * scale)
                        canvas.drawRect(left, top, right, bottom, paint)
                    }
                }
            }
            bmp
        } catch (_: Throwable) {
            null
        }
    }
}
