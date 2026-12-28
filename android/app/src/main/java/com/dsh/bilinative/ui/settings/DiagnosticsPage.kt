package com.dsh.bilinative.ui.settings

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.text.Layout
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.core.content.FileProvider
import com.dsh.bilinative.R
import com.dsh.bilinative.core.BvLogManager
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.BvDialog
import com.dsh.bilinative.ui.common.BvSwitchView
import com.dsh.bilinative.ui.common.MaxWidthFrameLayout
import com.dsh.bilinative.ui.common.PanelContentView
import com.dsh.bilinative.ui.common.PopInterceptable
import com.dsh.bilinative.ui.common.SubpageHeaderHolder
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * 1:1 port of iOS `BNDiagnosticsLogViewController`:
 * - Subpage header `"诊断日志"` (`maxWidth = 820dp`) with live entry count (`"N 条记录"` / `"已关闭"`)
 * - `"记录诊断日志"` toggle card (`ic_inbox_20` 32dp badge + subtitle + `BvSwitchView`)
 * - `44dp` action bar (`导出日志文件` / `复制日志` / `清空` with AlertDialog + toast)
 * - Monospaced log surface container with selectable text, auto-scroll to bottom, and live listener
 */
class DiagnosticsPage(
    context: Context,
    private val onBack: () -> Unit,
) : FrameLayout(context),
    PanelContentView,
    PopInterceptable,
    BvTheme.ThemeListener,
    BvBackgroundManager.Listener,
    BvLogManager.Listener {

    private companion object {
        const val MAX_WIDTH_DP = 820
        const val SHARE_TEXT_LIMIT_CHARS = 90_000
        const val MAX_DISPLAY_CHARS = 28_000
    }

    private var scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var reportLoadJob: Job? = null
    private var logsChangedDebounceJob: Job? = null
    private var enterTransitionFinished = false
    private val fallbackLoadRunnable = Runnable {
        if (isAttachedToWindow && !enterTransitionFinished) {
            enterTransitionFinished = true
            refreshReportAsync(scrollToBottom = !didInitialScroll)
        }
    }

    private val headerHolder: SubpageHeaderHolder
    private val contentCol = LinearLayout(context)

    private val switchCard = LinearLayout(context)
    private val switchBadge = FrameLayout(context)
    private val switchBadgeIcon = ImageView(context)
    private val switchTitle = TextView(context)
    private val enableSwitch = BvSwitchView(context)

    private val actionBar = LinearLayout(context)
    private val exportBtn = LinearLayout(context)
    private val exportIcon = ImageView(context)
    private val exportText = TextView(context)
    private val copyBtn = TextView(context)
    private val clearBtn = LinearLayout(context)
    private val clearIcon = ImageView(context)
    private val clearText = TextView(context)

    private val logCard = FrameLayout(context)
    private val logScroll = ScrollView(context)
    private val logText = TextView(context)

    private var currentReport = ""
    private var topInsetPx = 0
    private var bottomInsetPx = 0
    private var didInitialScroll = false
    private var userInteractingScroll = false
    private var updatingSwitch = false

    init {
        isClickable = true
        val rootCol = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
        }

        headerHolder = BvComponents.createSubpageHeader(
            context = context,
            title = "诊断日志",
            detail = "",
            maxWidthDp = MAX_WIDTH_DP,
            onBack = onBack,
        )
        rootCol.addView(headerHolder.root)

        val bodyWrap = MaxWidthFrameLayout(context, MAX_WIDTH_DP).apply {
            layoutParams = LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f)
        }
        contentCol.apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
                Gravity.CENTER_HORIZONTAL
            )
        }

        buildSwitchCard()
        buildActionBar()
        buildLogCard()

        bodyWrap.addView(contentCol)
        rootCol.addView(bodyWrap)
        addView(rootCol)

        applyTheme()
        updatingSwitch = true
        enableSwitch.setChecked(BvLogManager.isEnabled, animated = false)
        updatingSwitch = false
        headerHolder.detailView.text = if (BvLogManager.isEnabled) "加载中…" else "已关闭"
        logText.text = "正在加载诊断日志…"
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        BvTheme.addListener(this)
        BvBackgroundManager.addListener(this)
        BvLogManager.addListener(this)
        applyTheme()
        updateResponsiveWidth(width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels)
        if (!enterTransitionFinished) {
            removeCallbacks(fallbackLoadRunnable)
            postDelayed(fallbackLoadRunnable, BvTheme.Motion.PAGE_MS + 40L)
        }
    }

    override fun onHostEnterTransitionFinished() {
        removeCallbacks(fallbackLoadRunnable)
        enterTransitionFinished = true
        refreshReportAsync(scrollToBottom = !didInitialScroll)
    }

    override fun onDetachedFromWindow() {
        removeCallbacks(fallbackLoadRunnable)
        reportLoadJob?.cancel()
        reportLoadJob = null
        logsChangedDebounceJob?.cancel()
        logsChangedDebounceJob = null
        BvTheme.removeListener(this)
        BvBackgroundManager.removeListener(this)
        BvLogManager.removeListener(this)
        scope.cancel()
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        super.onDetachedFromWindow()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w > 0 && w != oldw) {
            post { if (isAttachedToWindow) updateResponsiveWidth(w) }
        }
    }

    override fun onPanelThemeChanged() {
        applyTheme()
    }

    override fun onThemeChanged(isDark: Boolean) {
        applyTheme()
    }

    override fun onBackgroundChanged() {
        applyTheme()
    }

    override fun onLogsChanged() {
        logsChangedDebounceJob?.cancel()
        logsChangedDebounceJob = scope.launch {
            delay(250L)
            if (isAttachedToWindow) {
                refreshReportAsync(scrollToBottom = !userInteractingScroll)
            }
        }
    }

    fun applyInsets(topPx: Int, bottomPx: Int) {
        topInsetPx = topPx
        bottomInsetPx = bottomPx
        updateResponsiveWidth(width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels)
    }

    private fun buildSwitchCard() {
        switchCard.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(BvTheme.Space.S16), dp(BvTheme.Space.S12), dp(BvTheme.Space.S16), dp(BvTheme.Space.S12))
            isClickable = true
            isFocusable = true
            setOnClickListener {
                val next = !enableSwitch.isChecked
                enableSwitch.setChecked(next, animated = true)
                BvLogManager.isEnabled = next
                refreshReportAsync(scrollToBottom = false)
            }
        }

        switchBadgeIcon.setImageResource(R.drawable.ic_inbox_20)
        switchBadge.addView(switchBadgeIcon, FrameLayout.LayoutParams(dp(18), dp(18), Gravity.CENTER))
        switchCard.addView(switchBadge, LinearLayout.LayoutParams(dp(32), dp(32)))

        switchTitle.apply {
            text = "记录诊断日志"
            maxLines = 1
        }
        switchCard.addView(switchTitle, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
            marginStart = dp(BvTheme.Space.S12)
            marginEnd = dp(BvTheme.Space.S12)
        })

        enableSwitch.apply {
            setChecked(BvLogManager.isEnabled, animated = false)
            onCheckedChangeListener = { on ->
                if (!updatingSwitch) {
                    BvLogManager.isEnabled = on
                    refreshReportAsync(scrollToBottom = false)
                }
            }
        }
        switchCard.addView(enableSwitch)
        contentCol.addView(switchCard, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ))
    }

    private fun buildActionBar() {
        actionBar.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }

        exportBtn.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(dp(BvTheme.Space.S16), 0, dp(BvTheme.Space.S16), 0)
            isClickable = true
            isFocusable = true
            setOnClickListener { exportDiagnostics() }
        }
        exportIcon.setImageResource(R.drawable.ic_share_20)
        exportText.text = "导出日志文件"
        exportBtn.addView(exportIcon, LinearLayout.LayoutParams(dp(16), dp(16)).apply { marginEnd = dp(6) })
        exportBtn.addView(exportText)

        copyBtn.apply {
            text = "复制日志"
            gravity = Gravity.CENTER
            setPadding(dp(BvTheme.Space.S16), 0, dp(BvTheme.Space.S16), 0)
            isClickable = true
            isFocusable = true
            setOnClickListener { copyDiagnostics() }
        }

        clearBtn.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(dp(BvTheme.Space.S16), 0, dp(BvTheme.Space.S16), 0)
            isClickable = true
            isFocusable = true
            setOnClickListener { confirmClearLogs() }
        }
        clearIcon.setImageResource(R.drawable.ic_trash_20)
        clearText.text = "清空"
        clearBtn.addView(clearIcon, LinearLayout.LayoutParams(dp(16), dp(16)).apply { marginEnd = dp(6) })
        clearBtn.addView(clearText)

        actionBar.addView(exportBtn, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, dp(44)).apply {
            marginEnd = dp(BvTheme.Space.S12)
        })
        actionBar.addView(copyBtn, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, dp(44)).apply {
            marginEnd = dp(BvTheme.Space.S12)
        })
        actionBar.addView(clearBtn, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, dp(44)))

        contentCol.addView(actionBar, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(BvTheme.Space.S12)
        })
    }

    private fun buildLogCard() {
        logText.apply {
            setTextIsSelectable(true)
            breakStrategy = Layout.BREAK_STRATEGY_SIMPLE
            hyphenationFrequency = Layout.HYPHENATION_FREQUENCY_NONE
            setPadding(dp(BvTheme.Space.S16), dp(BvTheme.Space.S16), dp(BvTheme.Space.S16), dp(BvTheme.Space.S16))
        }
        logScroll.apply {
            isVerticalScrollBarEnabled = false
            setOnTouchListener { _, event ->
                when (event.actionMasked) {
                    MotionEvent.ACTION_DOWN, MotionEvent.ACTION_MOVE -> userInteractingScroll = true
                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> userInteractingScroll = false
                }
                false
            }
            addView(logText, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        }
        logCard.addView(logScroll, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        contentCol.addView(logCard, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            0,
            1f
        ).apply {
            topMargin = dp(BvTheme.Space.S12)
        })
    }

    private fun exportDiagnostics() {
        val file = BvLogManager.writeExportFile()
        if (file == null) {
            BvComponents.showToast(this, "导出诊断日志失败", isError = true)
            return
        }
        val authority = "${context.packageName}.fileprovider"
        val hasProvider = context.packageManager.resolveContentProvider(authority, 0) != null
        try {
            if (hasProvider) {
                val uri = FileProvider.getUriForFile(context, authority, file)
                val sendIntent = Intent(Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    putExtra(Intent.EXTRA_STREAM, uri)
                    putExtra(Intent.EXTRA_SUBJECT, file.name)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                context.startActivity(Intent.createChooser(sendIntent, "导出诊断日志"))
            } else {
                // Safe fallback when FileProvider authority is not registered in AndroidManifest.xml:
                // still write the .txt artifact to cacheDir/exports/ and share text safely under Binder limits.
                val full = currentReport.ifBlank { BvLogManager.formattedDiagnosticReport() }
                val payload = if (full.length > SHARE_TEXT_LIMIT_CHARS) {
                    "...\n" + full.takeLast(SHARE_TEXT_LIMIT_CHARS)
                } else {
                    full
                }
                val sendIntent = Intent(Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    putExtra(Intent.EXTRA_SUBJECT, file.name)
                    putExtra(Intent.EXTRA_TEXT, payload)
                }
                context.startActivity(Intent.createChooser(sendIntent, "分享诊断日志"))
                BvComponents.showToast(this, "已写入 ${file.name} 并打开系统分享")
            }
        } catch (_: Throwable) {
            BvComponents.showToast(this, "无法调起系统分享，文件已写入 ${file.name}", isError = true)
        }
    }

    private fun copyDiagnostics() {
        val report = currentReport.ifBlank { BvLogManager.formattedDiagnosticReport() }
        val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
        cm?.setPrimaryClip(ClipData.newPlainText("BiliView Diagnostics", report))
        BvComponents.showToast(this, "诊断日志已复制")
    }

    private fun confirmClearLogs() {
        BvDialog.confirm(
            context = context,
            title = "清空诊断日志",
            message = "将清除本地缓存的诊断日志与历史崩溃记录，确定继续吗？",
            confirmText = "清空",
            cancelText = "取消",
            destructive = true,
        ) {
            BvLogManager.clearLogs()
            refreshReportAsync(scrollToBottom = false)
            BvComponents.showToast(this@DiagnosticsPage, "诊断日志已清空")
        }
    }

    private fun refreshReportAsync(scrollToBottom: Boolean) {
        val enabled = BvLogManager.isEnabled
        updatingSwitch = true
        enableSwitch.setChecked(enabled, animated = false)
        updatingSwitch = false

        reportLoadJob?.cancel()
        reportLoadJob = scope.launch {
            val (count, report) = withContext(Dispatchers.IO) {
                BvLogManager.entryCount() to BvLogManager.formattedDiagnosticReport()
            }
            if (!isAttachedToWindow) return@launch
            headerHolder.detailView.text = if (BvLogManager.isEnabled) "$count 条记录" else "已关闭"
            currentReport = report
            val displayText = if (report.length > MAX_DISPLAY_CHARS) {
                "…（仅展示最近内容，完整日志共 ${report.length} 字符，可点击导出或复制）\n" +
                    report.takeLast(MAX_DISPLAY_CHARS)
            } else {
                report
            }
            logText.text = displayText
            didInitialScroll = true
            if (scrollToBottom) {
                logScroll.post {
                    if (isAttachedToWindow) {
                        logScroll.fullScroll(View.FOCUS_DOWN)
                    }
                }
            }
        }
    }

    private fun updateResponsiveWidth(widthPx: Int) {
        if (widthPx <= 0) return
        val side = if (widthPx < dp(420)) dp(BvTheme.Layout.EDGE_COMPACT) else dp(BvTheme.Layout.EDGE_WIDE)
        headerHolder.root.setPadding(side, topInsetPx + dp(BvTheme.Space.S12), side, dp(BvTheme.Space.S8))
        contentCol.setPadding(side, dp(BvTheme.Space.S8), side, bottomInsetPx + dp(BvTheme.Space.S20))
    }

    private fun applyTheme() {
        BvBackgroundManager.applyOpaquePageBackdrop(this)
        BvComponents.applySubpageHeaderTheme(headerHolder)

        BvComponents.styleSurfaceCard(switchCard, BvTheme.Radius.SURFACE)
        switchBadge.background = GradientDrawable().apply {
            cornerRadius = dp(BvTheme.Radius.CONTROL.toInt()).toFloat()
            setColor(BvTheme.color(ColorRole.ControlFill))
        }
        switchBadgeIcon.setColorFilter(BvTheme.color(ColorRole.AccentText))
        BvTheme.applyText(switchTitle, TextRole.Body, ColorRole.TextPrimary)
        enableSwitch.applyTheme()

        val radiusPx = dp(BvTheme.Radius.CONTROL.toInt()).toFloat()
        val borderColor = BvTheme.color(ColorRole.CardBorder)

        exportBtn.background = GradientDrawable().apply {
            cornerRadius = radiusPx
            setColor(BvTheme.color(ColorRole.Accent))
        }
        exportIcon.setColorFilter(BvTheme.color(ColorRole.OnAccent))
        BvTheme.applyText(exportText, TextRole.Button, ColorRole.OnAccent)

        copyBtn.background = GradientDrawable().apply {
            cornerRadius = radiusPx
            setColor(BvTheme.color(ColorRole.Surface))
            setStroke(1, borderColor)
        }
        BvTheme.applyText(copyBtn, TextRole.Button, ColorRole.TextPrimary)

        clearBtn.background = GradientDrawable().apply {
            cornerRadius = radiusPx
            setColor(BvTheme.color(ColorRole.Surface))
            setStroke(1, borderColor)
        }
        clearIcon.setColorFilter(BvTheme.color(ColorRole.Danger))
        BvTheme.applyText(clearText, TextRole.Button, ColorRole.Danger)

        BvComponents.styleSurfaceCard(logCard, BvTheme.Radius.SURFACE)
        BvTheme.applyText(logText, TextRole.Meta, ColorRole.TextSecondary, monospacedDigits = true)
    }

    private fun dp(v: Int): Int = BvTheme.dp(v)
}
