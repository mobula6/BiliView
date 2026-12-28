package com.dsh.bilinative.ui.personal

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.net.Uri
import android.view.Gravity
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.animation.DecelerateInterpolator
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.core.graphics.ColorUtils
import com.dsh.bilinative.BuildConfig
import com.dsh.bilinative.R
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.AccountsSnapshot
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BvLogManager
import com.dsh.bilinative.core.UpdateChecker
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.theme.BvThemeScheduler
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.BvDialog
import com.dsh.bilinative.ui.common.BvSwitchView
import com.dsh.bilinative.ui.common.CollapsibleHeaderHelper
import com.dsh.bilinative.ui.common.MaxWidthFrameLayout
import com.dsh.bilinative.ui.common.NavigationHostView
import com.dsh.bilinative.ui.common.PanelContentView
import com.dsh.bilinative.ui.common.PopInterceptable
import com.dsh.bilinative.ui.common.ProgressiveTopBlurLayout
import com.dsh.bilinative.ui.common.SubpageHeaderHolder
import com.dsh.bilinative.ui.player.BvPlaybackSettings
import com.dsh.bilinative.ui.player.HardwareCodecProbe
import com.dsh.bilinative.ui.settings.BackgroundSettingsPage
import com.dsh.bilinative.ui.settings.LoudnessInlineView
import com.dsh.bilinative.ui.settings.StatusBarSettingsPage
import com.dsh.bilinative.ui.settings.ThemeSchedulePage
import com.dsh.bilinative.ui.shell.BvDockConfig
import com.dsh.bilinative.ui.shell.DockCustomConfig
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * 1:1 port of iOS `BNSettingsViewController`:
 * - Subpage header ("设置", maxW = 1040dp)
 * - Responsive 2-column grid (`W >= 680dp`, 28dp gap) -> 1-column on narrow widths
 * - Single-column order: `账号` -> `外观` -> `浏览与播放` -> `关于` -> `存储`（诊断日志与导出、清除图片缓存）
 * - Two-column order: Left `账号`, `外观`; Right `浏览与播放`, `关于`, `存储`
 * - Every 54dp single-line row renders a 20dp leading icon, trailing live Body detail or BvSwitchView,
 *   and 48dp-indented 1px separators. Tapping anywhere on a switch row toggles the switch.
 */
class SettingsPage(
    context: Context,
    private val onBack: () -> Unit,
    private val onOpenAccountManager: () -> Unit,
    @Suppress("UNUSED_PARAMETER") private val onOpenThemeSchedule: () -> Unit,
    private val onPickCustomWallpaper: () -> Unit,
    private val onOpenDiagnostics: () -> Unit,
) : FrameLayout(context),
    PanelContentView,
    PopInterceptable,
    BvTheme.ThemeListener,
    BvBackgroundManager.Listener,
    AccountSession.SlotsListener,
    BvThemeScheduler.Listener,
    BvPlaybackSettings.DockExpandedListener,
    BvPlaybackSettings.StatusBarListener,
    BvPlaybackSettings.TabletModeListener,
    BvDockConfig.Listener,
    BvLogManager.Listener {

    private companion object {
        const val MAX_WIDTH_DP = 1040
        const val TWO_COL_BREAKPOINT_DP = 680
        const val ROW_HEIGHT_DP = 54
    }

    private enum class RowKind { DISCLOSURE, SWITCH, ACTION, INFO }

    private data class SettingRowHolder(
        val root: LinearLayout,
        val iconBadge: FrameLayout,
        val iconView: ImageView,
        val titleView: TextView,
        val detailView: TextView,
        val chevronView: ImageView?,
        val switchView: BvSwitchView?,
        val dividerView: View,
        val kind: RowKind,
    )

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val headerHolder: SubpageHeaderHolder
    private val headerHelper: CollapsibleHeaderHelper
    private val topBlur = ProgressiveTopBlurLayout(context)
    private val scroll = ScrollView(context)
    private val contentCol = LinearLayout(context)
    private val columnsWrap = LinearLayout(context)
    private val leftCol = LinearLayout(context)
    private val rightCol = LinearLayout(context)

    private lateinit var accountSection: LinearLayout
    private lateinit var lookSection: LinearLayout
    private lateinit var playbackSection: LinearLayout
    private lateinit var aboutSection: LinearLayout
    private lateinit var storageSection: LinearLayout

    private val sectionHeaders = ArrayList<TextView>()
    private val groupCards = ArrayList<LinearLayout>()
    private val surfaceCardHosts = ArrayList<FrameLayout>()
    private val rows = ArrayList<SettingRowHolder>()

    private lateinit var lookCardHost: FrameLayout
    private lateinit var lookMainList: LinearLayout
    private var lookScheduleView: ThemeSchedulePage? = null
    private var lookTransitioning = false
    private var lookHeightAnimator: ValueAnimator? = null

    private lateinit var playbackCardHost: FrameLayout
    private lateinit var playbackMainList: LinearLayout
    private var playbackLoudnessView: LoudnessInlineView? = null
    private var playbackTransitioning = false
    private var playbackHeightAnimator: ValueAnimator? = null

    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
    private var inlineSwipeTargetKind = 0 // 0=none, 1=look, 2=playback
    private var inlineSwipeTracking = false
    private var inlineSwipeLockedOut = false
    private var inlineSwipeDownX = 0f
    private var inlineSwipeDownY = 0f
    private var inlineSwipeTracker: VelocityTracker? = null

    private lateinit var accountRow: SettingRowHolder
    private lateinit var diagnosticsRow: SettingRowHolder
    private lateinit var themeScheduleRow: SettingRowHolder
    private lateinit var dockCustomizeRow: SettingRowHolder
    private lateinit var statusBarRow: SettingRowHolder
    private lateinit var backgroundRow: SettingRowHolder
    private lateinit var volumeBalanceRow: SettingRowHolder

    private lateinit var videoCardStyleSwitch: BvSwitchView
    private lateinit var dockExpandedSwitch: BvSwitchView
    private lateinit var reduceTransparencySwitch: BvSwitchView
    private lateinit var darkSwitch: BvSwitchView
    private var foldableTabletSwitch: BvSwitchView? = null
    private lateinit var autoRefreshSwitch: BvSwitchView
    private lateinit var backgroundPlaybackSwitch: BvSwitchView
    private lateinit var powerSaverSwitch: BvSwitchView
    private lateinit var homeGridSeg: CompactSegmentControl
    private lateinit var dynamicGridSeg: CompactSegmentControl

    private var isTwoCol: Boolean? = null
    private var topInsetPx = 0
    private var bottomInsetPx = 0
    private var updatingSwitch = false

    init {
        headerHolder = BvComponents.createSubpageHeader(
            context = context,
            title = "设置",
            detail = "",
            maxWidthDp = MAX_WIDTH_DP,
            onBack = onBack,
        )
        headerHelper = CollapsibleHeaderHelper(headerHolder.root, extraGapDp = 4)

        scroll.apply {
            isVerticalScrollBarEnabled = false
            isFillViewport = true
            clipToPadding = false
            layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
        }
        val scrollWrap = MaxWidthFrameLayout(context, MAX_WIDTH_DP)
        contentCol.apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER_HORIZONTAL
            )
        }

        columnsWrap.orientation = LinearLayout.HORIZONTAL
        leftCol.orientation = LinearLayout.VERTICAL
        rightCol.orientation = LinearLayout.VERTICAL

        buildLeftColumn()
        buildRightColumn()

        contentCol.addView(columnsWrap, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ))

        scrollWrap.addView(contentCol)
        scroll.addView(scrollWrap)
        topBlur.attachScrollView(scroll)
        topBlur.enableBottomBlur = false
        topBlur.setExternalVisibilityAlpha(0f)
        topBlur.addView(scroll, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        addView(topBlur, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        addView(headerHolder.root, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.TOP))
        headerHelper.attachScrollView(
            scrollView = scroll,
            onCollapseChanged = { syncTopBlurAlpha() },
        )

        applyTheme()
        refreshDynamicDetails()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        BvTheme.addListener(this)
        BvBackgroundManager.addListener(this)
        AccountSession.addSlotsListener(this)
        BvThemeScheduler.addListener(this)
        BvPlaybackSettings.addDockExpandedListener(this)
        BvPlaybackSettings.addStatusBarListener(this)
        BvPlaybackSettings.addTabletModeListener(this)
        BvDockConfig.addListener(this)
        BvLogManager.addListener(this)
        applyTheme()
        refreshDynamicDetails()
        val initW = width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels
        applyResponsiveSpacing(initW)
        applyColumnArrangement(initW)
    }

    override fun onDetachedFromWindow() {
        BvTheme.removeListener(this)
        BvBackgroundManager.removeListener(this)
        AccountSession.removeSlotsListener(this)
        BvThemeScheduler.removeListener(this)
        BvPlaybackSettings.removeDockExpandedListener(this)
        BvPlaybackSettings.removeStatusBarListener(this)
        BvPlaybackSettings.removeTabletModeListener(this)
        BvDockConfig.removeListener(this)
        BvLogManager.removeListener(this)
        scope.cancel()
        super.onDetachedFromWindow()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val availW = MeasureSpec.getSize(widthMeasureSpec)
        if (availW > 0) {
            applyResponsiveSpacing(availW)
            applyColumnArrangement(availW)
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w > 0 && w != oldw) {
            headerHelper.reset()
            post {
                if (isAttachedToWindow) {
                    applyResponsiveSpacing(w)
                    applyColumnArrangement(w)
                    requestLayout()
                }
            }
        }
    }

    fun applyInsets(topPx: Int, bottomPx: Int) {
        topInsetPx = topPx
        bottomInsetPx = bottomPx
        applyResponsiveSpacing(width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels)
    }

    override fun onPanelThemeChanged() {
        applyTheme()
    }

    override fun onHostBackPressed(): Boolean {
        if (playbackLoudnessView != null) {
            closeInlineLoudness()
            return true
        }
        if (lookScheduleView != null) {
            closeInlineThemeSchedule()
            return true
        }
        return false
    }

    override fun canInteractivePopAt(x: Float, y: Float): Boolean {
        if (playbackLoudnessView != null || lookScheduleView != null) {
            return false
        }
        return true
    }

    private fun resolveActiveInlineSwipeTarget(x: Float, y: Float): Int {
        val loud = playbackLoudnessView
        if (loud != null && !playbackTransitioning && isWindowPointInView(playbackCardHost, x, y)) {
            return 2
        }
        val sched = lookScheduleView
        if (sched != null && !lookTransitioning && isWindowPointInView(lookCardHost, x, y)) {
            val loc = IntArray(2)
            sched.getLocationInWindow(loc)
            val myLoc = IntArray(2)
            getLocationInWindow(myLoc)
            val sx = x + myLoc[0] - loc[0]
            val sy = y + myLoc[1] - loc[1]
            return if (sched.canInteractivePopAt(sx, sy)) 1 else 0
        }
        return if (playbackLoudnessView != null && !playbackTransitioning) 2
        else if (lookScheduleView != null && !lookTransitioning) 1
        else 0
    }

    private fun isWindowPointInView(target: View, localX: Float, localY: Float): Boolean {
        if (!target.isShown) return false
        val tLoc = IntArray(2)
        val selfLoc = IntArray(2)
        target.getLocationInWindow(tLoc)
        getLocationInWindow(selfLoc)
        val wx = localX + selfLoc[0]
        val wy = localY + selfLoc[1]
        return wx >= tLoc[0] && wx <= tLoc[0] + target.width && wy >= tLoc[1] && wy <= tLoc[1] + target.height
    }

    override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
        val hasInline = playbackLoudnessView != null || lookScheduleView != null
        if (!hasInline) {
            inlineSwipeTracking = false
            inlineSwipeTargetKind = 0
            return super.onInterceptTouchEvent(ev)
        }
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                inlineSwipeDownX = ev.x
                inlineSwipeDownY = ev.y
                inlineSwipeTracking = false
                inlineSwipeLockedOut = false
                inlineSwipeTargetKind = resolveActiveInlineSwipeTarget(ev.x, ev.y)
                inlineSwipeTracker?.recycle()
                inlineSwipeTracker = VelocityTracker.obtain().also { it.addMovement(ev) }
            }
            MotionEvent.ACTION_MOVE -> {
                if (inlineSwipeTargetKind == 0 || inlineSwipeLockedOut) return false
                inlineSwipeTracker?.addMovement(ev)
                val dx = ev.x - inlineSwipeDownX
                val dy = ev.y - inlineSwipeDownY
                val edgeZone = inlineSwipeDownX <= dp(36)
                if (!edgeZone && kotlin.math.abs(dy) > touchSlop && kotlin.math.abs(dy) >= kotlin.math.abs(dx)) {
                    inlineSwipeLockedOut = true
                    return false
                }
                if (dx > touchSlop && (edgeZone || dx > kotlin.math.abs(dy) * 1.4f)) {
                    inlineSwipeTracking = true
                    val isLoud = inlineSwipeTargetKind == 2
                    val mainList = if (isLoud) playbackMainList else lookMainList
                    val inline = if (isLoud) playbackLoudnessView else lookScheduleView
                    mainList.animate().cancel()
                    inline?.animate()?.cancel()
                    mainList.setLayerType(LAYER_TYPE_HARDWARE, null)
                    inline?.setLayerType(LAYER_TYPE_HARDWARE, null)
                    mainList.visibility = VISIBLE
                    parent?.requestDisallowInterceptTouchEvent(true)
                    return true
                }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                inlineSwipeTracker?.recycle()
                inlineSwipeTracker = null
                inlineSwipeTracking = false
                inlineSwipeTargetKind = 0
            }
        }
        return super.onInterceptTouchEvent(ev)
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (!inlineSwipeTracking) return super.onTouchEvent(event)
        val isLoud = inlineSwipeTargetKind == 2
        val host = if (isLoud) playbackCardHost else lookCardHost
        val mainList = if (isLoud) playbackMainList else lookMainList
        val inline: View = (if (isLoud) playbackLoudnessView else lookScheduleView) ?: run {
            inlineSwipeTracking = false
            inlineSwipeTargetKind = 0
            return super.onTouchEvent(event)
        }
        val w = host.width.toFloat().coerceAtLeast(1f)
        inlineSwipeTracker?.addMovement(event)
        when (event.actionMasked) {
            MotionEvent.ACTION_MOVE -> {
                val dx = (event.x - inlineSwipeDownX).coerceAtLeast(0f)
                val frac = (dx / w).coerceIn(0f, 1f)
                inline.translationX = dx
                inline.alpha = (1f - frac * 0.25f).coerceIn(0f, 1f)
                mainList.translationX = -w * 0.25f * (1f - frac)
                mainList.alpha = frac
                return true
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                val tracker = inlineSwipeTracker
                tracker?.computeCurrentVelocity(1000)
                val vx = tracker?.xVelocity ?: 0f
                tracker?.recycle()
                inlineSwipeTracker = null
                inlineSwipeTracking = false
                val targetKind = inlineSwipeTargetKind
                inlineSwipeTargetKind = 0
                val dx = inline.translationX
                val shouldPop = event.actionMasked == MotionEvent.ACTION_UP && (dx > w * 0.24f || vx > 600f)
                if (shouldPop) {
                    if (targetKind == 2) closeInlineLoudness() else closeInlineThemeSchedule()
                } else {
                    mainList.animate()
                        .translationX(-w * 0.25f)
                        .alpha(0f)
                        .setDuration(180L)
                        .withEndAction {
                            mainList.visibility = GONE
                            mainList.translationX = 0f
                            mainList.alpha = 1f
                            mainList.setLayerType(LAYER_TYPE_NONE, null)
                        }
                        .start()
                    inline.animate()
                        .translationX(0f)
                        .alpha(1f)
                        .setDuration(180L)
                        .withEndAction {
                            inline.setLayerType(LAYER_TYPE_NONE, null)
                        }
                        .start()
                }
                return true
            }
        }
        return true
    }

    override fun onThemeChanged(isDark: Boolean) {
        updatingSwitch = true
        if (darkSwitch.isChecked != isDark) {
            darkSwitch.setChecked(isDark, animated = true)
        }
        if (reduceTransparencySwitch.isChecked != BvTheme.reduceTransparency) {
            reduceTransparencySwitch.setChecked(BvTheme.reduceTransparency, animated = true)
        }
        updatingSwitch = false
        applyTheme()
    }

    override fun onBackgroundChanged() {
        backgroundRow.detailView.text = BvBackgroundManager.currentModeTitle()
        applyTheme()
    }

    override fun onAccountSlotsChanged(snapshot: AccountsSnapshot) {
        accountRow.detailView.text = formatAccountDetail(snapshot)
    }

    override fun onThemeScheduleChanged() {
        themeScheduleRow.detailView.text = BvThemeScheduler.currentSummaryTitle()
    }

    override fun onDockExpandedChanged(expanded: Boolean) {
        updatingSwitch = true
        dockExpandedSwitch.setChecked(expanded, animated = true)
        updatingSwitch = false
    }

    override fun onStatusBarPreferenceChanged(showStatusBar: Boolean) {
        if (!::statusBarRow.isInitialized) return
        statusBarRow.detailView.text = BvPlaybackSettings.statusBarModeTitle()
    }

    override fun onTabletModeChanged(enabled: Boolean) {
        val sw = foldableTabletSwitch ?: return
        updatingSwitch = true
        sw.setChecked(enabled, animated = true)
        updatingSwitch = false
    }

    override fun onDockConfigChanged(config: DockCustomConfig) {
        dockCustomizeRow.detailView.text = BvDockConfig.summaryLabel()
    }

    override fun onLogsChanged() {
        diagnosticsRow.detailView.text = formatDiagnosticsDetail()
    }

    private fun buildLeftColumn() {
        // 1. 账号
        val (accSec, accountCard) = createSectionBlock("账号")
        accountSection = accSec
        accountRow = addRow(
            card = accountCard,
            iconRes = R.drawable.ic_user_20,
            title = "双账号管理",
            detail = formatAccountDetail(AccountSession.snapshot()),
            kind = RowKind.DISCLOSURE,
            isLast = true,
            onClick = onOpenAccountManager,
        )

        // 2. 存储（置于最底部最后一栏，含诊断日志与导出、清除图片缓存）
        val (storSec, storageCard) = createSectionBlock("存储")
        storageSection = storSec
        diagnosticsRow = addRow(
            card = storageCard,
            iconRes = R.drawable.ic_inbox_20,
            title = "诊断日志与导出",
            detail = formatDiagnosticsDetail(),
            kind = RowKind.DISCLOSURE,
            isLast = false,
            onClick = onOpenDiagnostics,
        )
        addRow(
            card = storageCard,
            iconRes = R.drawable.ic_trash_20,
            title = "清除图片缓存",
            detail = "",
            kind = RowKind.ACTION,
            isLast = true,
            onClick = { confirmClearImageCache() },
        )

        // 4. 关于 (可点操作项置顶，只读信息置底)
        val (abSec, aboutCard) = createSectionBlock("关于")
        aboutSection = abSec
        val versionDetail = try {
            val pInfo = context.packageManager.getPackageInfo(context.packageName, 0)
            @Suppress("DEPRECATION")
            "${BuildConfig.VERSION_NAME} (${pInfo.longVersionCode})"
        } catch (_: Throwable) {
            BuildConfig.VERSION_NAME
        }
        val repoSlug = BuildConfig.BILI_GITHUB_REPO.trim()
        addRow(
            card = aboutCard,
            iconRes = R.drawable.ic_refresh_20,
            title = "检查更新",
            detail = if (repoSlug.isNotEmpty()) "GitHub" else "未配置",
            kind = RowKind.DISCLOSURE,
            isLast = false,
            onClick = {
                scope.launch { UpdateChecker.checkAndPresent(context, this@SettingsPage) }
            },
        )
        addRow(
            card = aboutCard,
            iconRes = R.drawable.ic_external_link_20,
            title = "项目主页",
            detail = if (repoSlug.isNotEmpty()) repoSlug else "未配置",
            kind = RowKind.DISCLOSURE,
            isLast = false,
            onClick = {
                if (repoSlug.isNotEmpty()) {
                    try {
                        val intent = Intent(Intent.ACTION_VIEW, Uri.parse("https://github.com/$repoSlug"))
                        context.startActivity(intent)
                    } catch (_: Throwable) {
                        BvComponents.showToast(this, "无法打开浏览器", isError = true)
                    }
                } else {
                    scope.launch { UpdateChecker.checkAndPresent(context, this@SettingsPage) }
                }
            },
        )
        addRow(
            card = aboutCard,
            iconRes = R.drawable.ic_alert_circle_20,
            title = "开源许可",
            detail = "",
            kind = RowKind.DISCLOSURE,
            isLast = false,
            onClick = { showLicensesDialog() },
        )
        addRow(
            card = aboutCard,
            iconRes = R.drawable.ic_play_20,
            title = "BiliView",
            detail = versionDetail,
            kind = RowKind.INFO,
            isLast = false,
        )
        addRow(
            card = aboutCard,
            iconRes = R.drawable.ic_settings_20,
            title = "Rust 核心",
            detail = BiliCore.coreVersion(),
            kind = RowKind.INFO,
            isLast = true,
        )
    }

    private fun buildRightColumn() {
        // 1. 外观 (选项置顶，开关紧挨；自动切换深浅卡片内联)
        lookSection = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
        }
        val lookTitle = TextView(context).apply {
            text = "外观"
            setPadding(dp(BvTheme.Space.S4), 0, 0, dp(BvTheme.Space.S8))
        }
        sectionHeaders.add(lookTitle)
        lookSection.addView(lookTitle)

        lookCardHost = FrameLayout(context).apply {
            clipChildren = true
            clipToPadding = true
        }
        surfaceCardHosts.add(lookCardHost)
        lookMainList = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
        }
        lookCardHost.addView(lookMainList, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        lookSection.addView(lookCardHost, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ))

        // 上方选项块：清一色 › 跳转/内联行，严格按标题字数递减 (6 → 6 → 5 → 5) 且零重复图标
        themeScheduleRow = addRow(
            card = lookMainList,
            iconRes = R.drawable.ic_clock_20,
            title = "自动切换深浅",
            detail = BvThemeScheduler.currentSummaryTitle(),
            kind = RowKind.DISCLOSURE,
            isLast = false,
            onClick = { openInlineThemeSchedule() },
        )

        dockCustomizeRow = addRow(
            card = lookMainList,
            iconRes = R.drawable.ic_sliders_20,
            title = "导航栏自定义",
            detail = BvDockConfig.summaryLabel(),
            kind = RowKind.DISCLOSURE,
            isLast = false,
            onClick = { openDockCustomize() },
        )

        statusBarRow = addRow(
            card = lookMainList,
            iconRes = R.drawable.ic_eye_20,
            title = "系统状态栏",
            detail = BvPlaybackSettings.statusBarModeTitle(),
            kind = RowKind.DISCLOSURE,
            isLast = false,
            onClick = { openStatusBarSettings() },
        )

        backgroundRow = addRow(
            card = lookMainList,
            iconRes = R.drawable.ic_photo_20,
            title = "自定义背景",
            detail = BvBackgroundManager.currentModeTitle(),
            kind = RowKind.DISCLOSURE,
            isLast = false,
            onClick = { openBackgroundSettings() },
        )

        // 下方开关块：清一色 Switch 行，严格按标题字数递减 (6 → 5 → 5 → 4 → 4) 且零重复图标
        val isFoldable = BvPlaybackSettings.isFoldableDevice(context)

        val cardStyleRow = addRow(
            card = lookMainList,
            iconRes = R.drawable.ic_layout_grid_20,
            title = "视频卡片样式",
            detail = "",
            kind = RowKind.SWITCH,
            initialSwitch = BvPlaybackSettings.videoCardStyleEnabled,
            isLast = false,
            onSwitchChanged = { on ->
                BvPlaybackSettings.videoCardStyleEnabled = on
            },
        )
        videoCardStyleSwitch = cardStyleRow.switchView!!

        val dockRow = addRow(
            card = lookMainList,
            iconRes = R.drawable.ic_list_20,
            title = "展开导航栏",
            detail = "",
            kind = RowKind.SWITCH,
            initialSwitch = BvPlaybackSettings.dockExpanded,
            isLast = false,
            onSwitchChanged = { on ->
                BvPlaybackSettings.dockExpanded = on
            },
        )
        dockExpandedSwitch = dockRow.switchView!!

        val reduceRow = addRow(
            card = lookMainList,
            iconRes = R.drawable.ic_eye_off_20,
            title = "降低透明度",
            detail = "",
            kind = RowKind.SWITCH,
            initialSwitch = BvTheme.reduceTransparency,
            isLast = false,
            onSwitchChanged = { on ->
                BvTheme.setReduceTransparency(on)
            },
        )
        reduceTransparencySwitch = reduceRow.switchView!!

        val darkRow = addRow(
            card = lookMainList,
            iconRes = R.drawable.ic_moon_20,
            title = "深色模式",
            detail = "",
            kind = RowKind.SWITCH,
            initialSwitch = BvTheme.isDark,
            isLast = !isFoldable,
            onSwitchChanged = { on ->
                BiliCore.stateSetThemeDark(if (on) 1 else 0)
                BvTheme.setDark(on, notify = true)
            },
        )
        darkSwitch = darkRow.switchView!!

        if (isFoldable) {
            val tabletRow = addRow(
                card = lookMainList,
                iconRes = R.drawable.ic_fullscreen_20,
                title = "平板模式",
                detail = "",
                kind = RowKind.SWITCH,
                initialSwitch = BvPlaybackSettings.foldableTabletModeEnabled,
                isLast = true,
                onSwitchChanged = { on ->
                    BvPlaybackSettings.foldableTabletModeEnabled = on
                },
            )
            foldableTabletSwitch = tabletRow.switchView
        }

        // 2. 浏览与播放 (可选项置顶，开关紧挨，只读信息沉底；音量均衡卡片内联)
        playbackSection = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
        }
        val playTitle = TextView(context).apply {
            text = "浏览与播放"
            setPadding(dp(BvTheme.Space.S4), 0, 0, dp(BvTheme.Space.S8))
        }
        sectionHeaders.add(playTitle)
        playbackSection.addView(playTitle, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT,
        ))

        playbackCardHost = FrameLayout(context).apply {
            clipChildren = true
            clipToPadding = true
        }
        surfaceCardHosts.add(playbackCardHost)
        playbackMainList = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
        }
        playbackCardHost.addView(playbackMainList, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        playbackSection.addView(playbackCardHost, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT,
        ))

        volumeBalanceRow = addRow(
            card = playbackMainList,
            iconRes = R.drawable.ic_sliders_20,
            title = "音量均衡",
            detail = labelForLoudness(BvPlaybackSettings.loudnessMode),
            kind = RowKind.DISCLOSURE,
            isLast = false,
            onClick = { openInlineLoudness() },
        )

        homeGridSeg = addSegmentRow(
            card = playbackMainList,
            iconRes = R.drawable.ic_layout_grid_20,
            title = "首页视频列数",
            options = listOf(0 to "默认", 1 to "单列", 2 to "双列"),
            initialValue = BvPlaybackSettings.homeGridColumns,
            isLast = false,
            onSelect = { BvPlaybackSettings.homeGridColumns = it },
        )

        dynamicGridSeg = addSegmentRow(
            card = playbackMainList,
            iconRes = R.drawable.ic_list_20,
            title = "动态视频列数",
            options = listOf(0 to "默认", 1 to "单列", 2 to "双列"),
            initialValue = BvPlaybackSettings.dynamicGridColumns,
            isLast = false,
            onSelect = { BvPlaybackSettings.dynamicGridColumns = it },
        )

        val refreshRow = addRow(
            card = playbackMainList,
            iconRes = R.drawable.ic_refresh_20,
            title = "首页自动刷新",
            detail = "",
            kind = RowKind.SWITCH,
            initialSwitch = BvPlaybackSettings.autoRefreshHome,
            isLast = false,
            onSwitchChanged = { on ->
                BvPlaybackSettings.autoRefreshHome = on
            },
        )
        autoRefreshSwitch = refreshRow.switchView!!

        val bgPlayRow = addRow(
            card = playbackMainList,
            iconRes = R.drawable.ic_headphones_20,
            title = "后台播放",
            detail = "",
            kind = RowKind.SWITCH,
            initialSwitch = BvPlaybackSettings.backgroundPlayEnabled,
            isLast = false,
            onSwitchChanged = { on ->
                BvPlaybackSettings.backgroundPlayEnabled = on
            },
        )
        backgroundPlaybackSwitch = bgPlayRow.switchView!!

        val powerRow = addRow(
            card = playbackMainList,
            iconRes = R.drawable.ic_eye_20,
            title = "流畅模式",
            detail = "",
            kind = RowKind.SWITCH,
            initialSwitch = BvPlaybackSettings.powerSaverMode,
            isLast = false,
            onSwitchChanged = { on ->
                BvPlaybackSettings.powerSaverMode = on
                com.dsh.bilinative.theme.BvGlassBackdropCoordinator.notifyPowerSaverChanged()
            },
        )
        powerSaverSwitch = powerRow.switchView!!

        addRow(
            card = playbackMainList,
            iconRes = R.drawable.ic_play_20,
            title = "硬件能力",
            detail = HardwareCodecProbe.peek().summary,
            kind = RowKind.INFO,
            isLast = true,
        )
    }

    private fun createSectionBlock(title: String): Pair<LinearLayout, LinearLayout> {
        val section = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
        }
        val label = TextView(context).apply {
            text = title
            setPadding(dp(BvTheme.Space.S4), 0, 0, dp(BvTheme.Space.S8))
        }
        sectionHeaders.add(label)
        section.addView(label, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT,
        ))

        val card = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
        }
        groupCards.add(card)
        section.addView(card, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT,
        ))
        return section to card
    }

    private fun addRow(
        card: LinearLayout,
        iconRes: Int,
        title: String,
        detail: String,
        kind: RowKind,
        isLast: Boolean,
        initialSwitch: Boolean = false,
        onClick: (() -> Unit)? = null,
        onSwitchChanged: ((Boolean) -> Unit)? = null,
    ): SettingRowHolder {
        val wrapper = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            isClickable = kind != RowKind.INFO
            isFocusable = kind != RowKind.INFO
        }
        val row = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(ROW_HEIGHT_DP)
            setPadding(dp(BvTheme.Space.S16), 0, dp(BvTheme.Space.S16), 0)
        }
        val (iconBadge, iconView) = BvComponents.createIconBadge(context, iconRes, iconDp = 18, boxDp = 32)
        row.addView(iconBadge, LinearLayout.LayoutParams(dp(32), dp(32)))

        val titleView = TextView(context).apply {
            text = title
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
        }
        row.addView(titleView, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
            marginStart = dp(BvTheme.Space.S12)
            marginEnd = dp(BvTheme.Space.S8)
        })

        val detailView = TextView(context).apply {
            text = detail
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.MIDDLE
            gravity = Gravity.END
            visibility = if (detail.isNotEmpty() && kind != RowKind.SWITCH && kind != RowKind.ACTION) {
                VISIBLE
            } else {
                GONE
            }
        }
        row.addView(detailView, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ))

        var chevronView: ImageView? = null
        var switchView: BvSwitchView? = null

        if (kind == RowKind.DISCLOSURE) {
            chevronView = ImageView(context).apply {
                setImageResource(R.drawable.ic_chevron_right_16)
            }
            row.addView(chevronView, LinearLayout.LayoutParams(dp(16), dp(16)).apply {
                marginStart = dp(BvTheme.Space.S8)
            })
        } else if (kind == RowKind.SWITCH) {
            val sw = BvSwitchView(context).apply {
                setChecked(initialSwitch, animated = false)
                onCheckedChangeListener = { on ->
                    if (!updatingSwitch) onSwitchChanged?.invoke(on)
                }
            }
            switchView = sw
            row.addView(sw, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                marginStart = dp(BvTheme.Space.S12)
            })
        }

        val divider = View(context).apply {
            visibility = if (isLast) GONE else VISIBLE
        }

        wrapper.addView(row, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            dp(ROW_HEIGHT_DP)
        ))
        wrapper.addView(divider, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            1
        ).apply {
            marginStart = dp(60)
            marginEnd = dp(BvTheme.Space.S16)
        })

        if (kind == RowKind.SWITCH && switchView != null) {
            wrapper.setOnClickListener {
                val next = !switchView.isChecked
                switchView.setChecked(next, animated = true)
                onSwitchChanged?.invoke(next)
            }
        } else if (kind == RowKind.DISCLOSURE || kind == RowKind.ACTION) {
            wrapper.setOnClickListener { onClick?.invoke() }
        }

        card.addView(wrapper)
        val holder = SettingRowHolder(
            root = wrapper,
            iconBadge = iconBadge,
            iconView = iconView,
            titleView = titleView,
            detailView = detailView,
            chevronView = chevronView,
            switchView = switchView,
            dividerView = divider,
            kind = kind,
        )
        rows.add(holder)
        return holder
    }

    private fun addSegmentRow(
        card: LinearLayout,
        iconRes: Int,
        title: String,
        options: List<Pair<Int, String>>,
        initialValue: Int,
        isLast: Boolean,
        onSelect: (Int) -> Unit,
    ): CompactSegmentControl {
        val wrapper = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
        }
        val row = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(ROW_HEIGHT_DP)
            setPadding(dp(BvTheme.Space.S16), 0, dp(BvTheme.Space.S16), 0)
        }
        val (iconBadge, iconView) = BvComponents.createIconBadge(context, iconRes, iconDp = 18, boxDp = 32)
        row.addView(iconBadge, LinearLayout.LayoutParams(dp(32), dp(32)))

        val titleView = TextView(context).apply {
            text = title
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
        }
        row.addView(titleView, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
            marginStart = dp(BvTheme.Space.S12)
            marginEnd = dp(BvTheme.Space.S8)
        })

        val detailView = TextView(context).apply {
            visibility = GONE
        }
        val seg = CompactSegmentControl(context, options, initialValue, onSelect)
        row.addView(seg, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT))

        val divider = View(context).apply {
            visibility = if (isLast) GONE else VISIBLE
        }
        wrapper.addView(row, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(ROW_HEIGHT_DP)))
        wrapper.addView(divider, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 1).apply {
            marginStart = dp(60)
            marginEnd = dp(BvTheme.Space.S16)
        })
        card.addView(wrapper)
        rows.add(
            SettingRowHolder(
                root = wrapper,
                iconBadge = iconBadge,
                iconView = iconView,
                titleView = titleView,
                detailView = detailView,
                chevronView = null,
                switchView = null,
                dividerView = divider,
                kind = RowKind.DISCLOSURE,
            ),
        )
        return seg
    }

    private class CompactSegmentControl(
        context: Context,
        private val options: List<Pair<Int, String>>,
        private var selected: Int,
        private val onSelect: (Int) -> Unit,
    ) : FrameLayout(context) {
        private val trackHost = FrameLayout(context)
        private val selectionPill = View(context).apply {
            isClickable = false
            isFocusable = false
            visibility = GONE
        }
        private val track = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        private val buttons = ArrayList<TextView>(options.size)
        private var pillAnimator: ValueAnimator? = null
        private var pillHasPlaced = false
        private var curLeft = 0f
        private var curWidth = 0f
        private val spring = PathInterpolator(0.22f, 1f, 0.36f, 1f)

        init {
            val pad = BvTheme.dp(3)
            trackHost.setPadding(pad, pad, pad, pad)
            trackHost.addView(selectionPill, LayoutParams(0, LayoutParams.MATCH_PARENT, Gravity.TOP or Gravity.START))
            trackHost.addView(track, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
            addView(trackHost, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))

            val pillH = BvTheme.dp(26)
            val padH = BvTheme.dp(10)
            val gap = BvTheme.dp(2)
            options.forEachIndexed { idx, (value, label) ->
                val tv = TextView(context).apply {
                    text = label
                    gravity = Gravity.CENTER
                    maxLines = 1
                    includeFontPadding = false
                    setPadding(padH, 0, padH, 0)
                    minHeight = pillH
                    setBackgroundColor(Color.TRANSPARENT)
                    BvComponents.applyPressFeedback(this)
                    setOnClickListener {
                        if (selected != value) {
                            selected = value
                            applyTheme()
                            placePill(animated = true)
                            onSelect(value)
                        }
                    }
                }
                track.addView(
                    tv,
                    LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, pillH).apply {
                        if (idx < options.lastIndex) marginEnd = gap
                    },
                )
                buttons.add(tv)
            }
            track.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
                if (pillAnimator == null) placePill(animated = false)
            }
            applyTheme()
            post { placePill(animated = false) }
        }

        fun setSelected(value: Int, animated: Boolean = false) {
            if (selected == value) return
            selected = value
            applyTheme()
            placePill(animated = animated && pillHasPlaced)
        }

        fun applyTheme() {
            trackHost.background = BvComponents.roundedBg(
                ColorRole.ControlFill,
                BvTheme.Radius.SEGMENT_TRACK,
                ColorRole.CardBorder,
            )
            selectionPill.background = BvComponents.roundedBg(ColorRole.AccentSoft, BvTheme.Radius.INNER_CONTROL)
            options.forEachIndexed { idx, (value, _) ->
                val btn = buttons[idx]
                val active = value == selected
                btn.setBackgroundColor(Color.TRANSPARENT)
                if (active) {
                    BvTheme.applyText(btn, TextRole.Micro, ColorRole.AccentText)
                    btn.typeface = BvTheme.semiboldTypeface()
                } else {
                    BvTheme.applyText(btn, TextRole.Micro, ColorRole.TextSecondary)
                    btn.typeface = Typeface.DEFAULT
                }
            }
        }

        private fun placePill(animated: Boolean) {
            val idx = options.indexOfFirst { it.first == selected }
            val target = buttons.getOrNull(idx)
            if (target == null || target.width <= 0 || target.height <= 0) {
                selectionPill.visibility = GONE
                return
            }
            val tLeft = target.left.toFloat()
            val tWidth = target.width.toFloat().coerceAtLeast(1f)
            val tTop = target.top
            val tHeight = target.height.coerceAtLeast(1)
            selectionPill.visibility = VISIBLE

            if (!animated || !pillHasPlaced || BvTheme.reduceMotion || !isAttachedToWindow) {
                pillAnimator?.cancel()
                applyPillRect(tLeft, tTop, tWidth, tHeight)
                pillHasPlaced = true
                return
            }

            val sLeft = curLeft
            val sWidth = curWidth
            pillAnimator?.cancel()
            pillAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
                duration = 220L
                interpolator = spring
                addUpdateListener { a ->
                    val f = a.animatedFraction
                    applyPillRect(sLeft + (tLeft - sLeft) * f, tTop, sWidth + (tWidth - sWidth) * f, tHeight)
                }
                addListener(object : android.animation.AnimatorListenerAdapter() {
                    override fun onAnimationEnd(animation: android.animation.Animator) {
                        if (pillAnimator === animation) pillAnimator = null
                    }
                })
                start()
            }
        }

        private fun applyPillRect(left: Float, top: Int, widthPx: Float, heightPx: Int) {
            curLeft = left
            curWidth = widthPx
            val wInt = widthPx.toInt().coerceAtLeast(1)
            val lp = selectionPill.layoutParams as? LayoutParams
                ?: LayoutParams(wInt, heightPx, Gravity.TOP or Gravity.START)
            if (lp.width != wInt || lp.height != heightPx || lp.topMargin != top) {
                lp.width = wInt
                lp.height = heightPx
                lp.topMargin = top
                lp.leftMargin = 0
                selectionPill.layoutParams = lp
            }
            selectionPill.translationX = left
        }
    }

    private fun animateCardHostHeight(host: FrameLayout, targetView: View, durationMs: Long = 240L) {
        val hostLp = host.layoutParams ?: return
        val w = host.width.takeIf { it > 0 } ?: return
        val startH = host.height.coerceAtLeast(1)
        targetView.measure(
            MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED),
        )
        val targetH = targetView.measuredHeight.coerceAtLeast(1)
        val prevAnim = if (host === lookCardHost) lookHeightAnimator else playbackHeightAnimator
        prevAnim?.cancel()
        hostLp.height = startH
        host.layoutParams = hostLp
        if (startH == targetH) {
            hostLp.height = LayoutParams.WRAP_CONTENT
            host.layoutParams = hostLp
            return
        }
        val anim = ValueAnimator.ofInt(startH, targetH).apply {
            duration = durationMs
            interpolator = DecelerateInterpolator(2f)
            var cancelled = false
            addUpdateListener { a ->
                hostLp.height = a.animatedValue as Int
                host.layoutParams = hostLp
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationCancel(animation: android.animation.Animator) { cancelled = true }
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    if (!cancelled) {
                        hostLp.height = LayoutParams.WRAP_CONTENT
                        host.layoutParams = hostLp
                    }
                }
            })
            start()
        }
        if (host === lookCardHost) lookHeightAnimator = anim else playbackHeightAnimator = anim
    }

    private fun pushInlineSubview(
        host: FrameLayout,
        mainList: View,
        inline: View,
        setTransitioning: (Boolean) -> Unit,
        isStillActive: () -> Boolean,
    ) {
        host.addView(inline, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        val w = host.width.takeIf { it > 0 }?.toFloat() ?: dp(420).toFloat()
        if (BvTheme.reduceMotion || w <= 0f) {
            mainList.visibility = GONE
            mainList.translationX = 0f
            mainList.alpha = 1f
            inline.translationX = 0f
            inline.alpha = 1f
            return
        }

        setTransitioning(true)
        mainList.setLayerType(LAYER_TYPE_HARDWARE, null)
        inline.setLayerType(LAYER_TYPE_HARDWARE, null)
        animateCardHostHeight(host, inline, 240L)
        mainList.animate().setListener(null).cancel()
        inline.animate().setListener(null).cancel()
        inline.translationX = w
        inline.alpha = 0f
        mainList.animate()
            .translationX(-w * 0.25f)
            .alpha(0f)
            .setDuration(240L)
            .setInterpolator(DecelerateInterpolator(2f))
            .withEndAction {
                mainList.setLayerType(LAYER_TYPE_NONE, null)
            }
            .start()
        inline.animate()
            .translationX(0f)
            .alpha(1f)
            .setDuration(240L)
            .setInterpolator(DecelerateInterpolator(2f))
            .withEndAction {
                inline.setLayerType(LAYER_TYPE_NONE, null)
                setTransitioning(false)
                if (isStillActive()) {
                    mainList.visibility = GONE
                    mainList.translationX = 0f
                    mainList.alpha = 1f
                }
            }
            .start()
    }

    private fun popInlineSubview(
        host: FrameLayout,
        mainList: View,
        inline: View,
        setTransitioning: (Boolean) -> Unit,
        onRemoved: () -> Unit,
    ) {
        val w = host.width.takeIf { it > 0 }?.toFloat() ?: dp(420).toFloat()
        if (BvTheme.reduceMotion || w <= 0f) {
            mainList.setLayerType(LAYER_TYPE_NONE, null)
            inline.setLayerType(LAYER_TYPE_NONE, null)
            host.removeView(inline)
            onRemoved()
            mainList.visibility = VISIBLE
            mainList.translationX = 0f
            mainList.alpha = 1f
            host.layoutParams?.let { lp ->
                lp.height = LayoutParams.WRAP_CONTENT
                host.layoutParams = lp
            }
            return
        }

        setTransitioning(true)
        mainList.setLayerType(LAYER_TYPE_HARDWARE, null)
        inline.setLayerType(LAYER_TYPE_HARDWARE, null)
        animateCardHostHeight(host, mainList, 240L)
        mainList.animate().setListener(null).cancel()
        inline.animate().setListener(null).cancel()
        mainList.visibility = VISIBLE
        val curX = inline.translationX.coerceIn(0f, w)
        val curFrac = (curX / w).coerceIn(0f, 1f)
        if (curFrac <= 0.01f) {
            mainList.translationX = -w * 0.25f
            mainList.alpha = 0f
        }
        val remMs = ((1f - curFrac) * 240f).toLong().coerceIn(110L, 240L)
        mainList.animate()
            .translationX(0f)
            .alpha(1f)
            .setDuration(remMs)
            .setInterpolator(DecelerateInterpolator(2f))
            .withEndAction {
                mainList.setLayerType(LAYER_TYPE_NONE, null)
            }
            .start()
        inline.animate()
            .translationX(w)
            .alpha(0f)
            .setDuration(remMs)
            .setInterpolator(DecelerateInterpolator(2f))
            .withEndAction {
                inline.setLayerType(LAYER_TYPE_NONE, null)
                setTransitioning(false)
                host.removeView(inline)
                onRemoved()
            }
            .start()
    }

    private fun openInlineThemeSchedule() {
        if (lookTransitioning || lookScheduleView != null) return
        val inline = ThemeSchedulePage(
            context = context,
            onBack = { closeInlineThemeSchedule() },
            inlineCardMode = true,
            onContentHeightChanged = {
                lookHeightAnimator?.cancel()
                lookHeightAnimator = null
                if (!lookTransitioning) {
                    lookCardHost.layoutParams?.let { lp ->
                        if (lp.height != LayoutParams.WRAP_CONTENT) {
                            lp.height = LayoutParams.WRAP_CONTENT
                            lookCardHost.layoutParams = lp
                        }
                    }
                }
            },
        )
        lookScheduleView = inline
        pushInlineSubview(
            host = lookCardHost,
            mainList = lookMainList,
            inline = inline,
            setTransitioning = { lookTransitioning = it },
            isStillActive = { lookScheduleView === inline },
        )
    }

    private fun closeInlineThemeSchedule() {
        val inline = lookScheduleView ?: return
        if (lookTransitioning) return
        refreshDynamicDetails()
        popInlineSubview(
            host = lookCardHost,
            mainList = lookMainList,
            inline = inline,
            setTransitioning = { lookTransitioning = it },
            onRemoved = { if (lookScheduleView === inline) lookScheduleView = null },
        )
    }

    private fun openInlineLoudness() {
        if (playbackTransitioning || playbackLoudnessView != null) return
        val inline = LoudnessInlineView(
            context = context,
            onBack = { closeInlineLoudness() },
            onModeChanged = { mode ->
                volumeBalanceRow.detailView.text = labelForLoudness(mode)
            },
        )
        playbackLoudnessView = inline
        pushInlineSubview(
            host = playbackCardHost,
            mainList = playbackMainList,
            inline = inline,
            setTransitioning = { playbackTransitioning = it },
            isStillActive = { playbackLoudnessView === inline },
        )
    }

    private fun closeInlineLoudness() {
        val inline = playbackLoudnessView ?: return
        if (playbackTransitioning) return
        refreshDynamicDetails()
        popInlineSubview(
            host = playbackCardHost,
            mainList = playbackMainList,
            inline = inline,
            setTransitioning = { playbackTransitioning = it },
            onRemoved = { if (playbackLoudnessView === inline) playbackLoudnessView = null },
        )
    }

    private fun openBackgroundSettings() {
        val nav = parent as? NavigationHostView
        if (nav != null) {
            val page = BackgroundSettingsPage(
                context = context,
                onBack = { nav.pop(animated = true) },
                onPickCustomWallpaper = onPickCustomWallpaper,
            ).apply {
                applyInsets(topInsetPx, bottomInsetPx)
            }
            nav.push(page, animated = true)
        } else {
            onPickCustomWallpaper()
        }
    }

    private fun openStatusBarSettings() {
        val nav = parent as? NavigationHostView ?: return
        val page = StatusBarSettingsPage(
            context = context,
            onBack = { nav.pop(animated = true) },
        ).apply {
            applyInsets(topInsetPx, bottomInsetPx)
        }
        nav.push(page, animated = true)
    }

    private fun openDockCustomize() {
        val nav = parent as? NavigationHostView ?: return
        val page = DockCustomizePage(
            context = context,
            onBack = { nav.pop(animated = true) },
        ).apply {
            applyInsets(topInsetPx, bottomInsetPx)
        }
        nav.push(page, animated = true)
    }

    private fun confirmClearImageCache() {
        BvDialog.confirm(
            context = context,
            title = "清除图片缓存",
            message = "确认清理本地封面、头像与预览图缓存？不会影响已登录账号或设置。",
            confirmText = "清除",
            cancelText = "取消",
            destructive = true,
        ) {
            scope.launch {
                withContext(Dispatchers.IO) { BvImageLoader.clearAllCaches() }
                BvComponents.showToast(this@SettingsPage, "图片缓存已清理")
            }
        }
    }

    private fun showLicensesDialog() {
        val text = try {
            context.assets.open("THIRD_PARTY_NOTICES.txt").bufferedReader().use { it.readText() }
        } catch (_: Throwable) {
            """
            BiliView 第三方开源组件声明

            • AndroidX Core / RecyclerView / SwipeRefreshLayout — Apache-2.0
            • Media3 ExoPlayer — Apache-2.0
            • OkHttp — Apache-2.0
            • Kotlin Coroutines — Apache-2.0
            • Rust Core (bili_core) — 零第三方运行时依赖自研核心
            """.trimIndent()
        }
        BvDialog.info(
            context = context,
            title = "开源许可",
            message = text,
            buttonText = "完成",
        )
    }

    private fun refreshDynamicDetails() {
        accountRow.detailView.text = formatAccountDetail(AccountSession.snapshot())
        diagnosticsRow.detailView.text = formatDiagnosticsDetail()
        themeScheduleRow.detailView.text = BvThemeScheduler.currentSummaryTitle()
        dockCustomizeRow.detailView.text = BvDockConfig.summaryLabel()
        statusBarRow.detailView.text = BvPlaybackSettings.statusBarModeTitle()
        backgroundRow.detailView.text = BvBackgroundManager.currentModeTitle()
        volumeBalanceRow.detailView.text = labelForLoudness(BvPlaybackSettings.loudnessMode)

        updatingSwitch = true
        videoCardStyleSwitch.setChecked(BvPlaybackSettings.videoCardStyleEnabled, animated = false)
        dockExpandedSwitch.setChecked(BvPlaybackSettings.dockExpanded, animated = false)
        reduceTransparencySwitch.setChecked(BvTheme.reduceTransparency, animated = false)
        darkSwitch.setChecked(BvTheme.isDark, animated = false)
        foldableTabletSwitch?.setChecked(BvPlaybackSettings.foldableTabletModeEnabled, animated = false)
        autoRefreshSwitch.setChecked(BvPlaybackSettings.autoRefreshHome, animated = false)
        backgroundPlaybackSwitch.setChecked(BvPlaybackSettings.backgroundPlayEnabled, animated = false)
        powerSaverSwitch.setChecked(BvPlaybackSettings.powerSaverMode, animated = false)
        homeGridSeg.setSelected(BvPlaybackSettings.homeGridColumns, animated = false)
        dynamicGridSeg.setSelected(BvPlaybackSettings.dynamicGridColumns, animated = false)
        updatingSwitch = false
        topBlur.invalidateBackdropAndBlur()
    }

    private fun syncTopBlurAlpha() {
        val mult = ((0.65f - headerHolder.root.alpha) / 0.65f).coerceIn(0f, 1f)
        topBlur.setExternalVisibilityAlpha(mult)
    }

    private fun formatAccountDetail(snap: AccountsSnapshot): String {
        val main = snap.mainAccount()
        val otherSlot = if (snap.mainSlot == 0) 1 else 0
        val sec = snap.slot(otherSlot)
        val liveCount = snap.slots.count { it.loggedIn && !it.expired }
        return when {
            liveCount >= 2 && main != null && sec != null ->
                "主：${main.uname.ifBlank { "主号" }} · 副：${sec.uname.ifBlank { "副号" }}"
            main != null && main.loggedIn && !main.expired ->
                "${main.uname.ifBlank { "已登录" }}（单账号）"
            snap.slots.any { it.expired } -> "登录已过期"
            else -> "未登录"
        }
    }

    private fun formatDiagnosticsDetail(): String {
        return if (BvLogManager.isEnabled) "${BvLogManager.entryCount()} 条记录" else "已关闭"
    }

    private fun labelForLoudness(mode: String): String = when (mode) {
        BvPlaybackSettings.LOUDNESS_OFF -> "关闭"
        BvPlaybackSettings.LOUDNESS_STANDARD -> "标准"
        BvPlaybackSettings.LOUDNESS_HIGH -> "高动态"
        else -> "关闭"
    }

    private fun computeHorizontalPaddingPx(widthPx: Int): Int {
        return when {
            widthPx >= dp(1024) -> dp(BvTheme.Space.S32)
            widthPx >= dp(TWO_COL_BREAKPOINT_DP) -> dp(BvTheme.Layout.EDGE_WIDE)
            else -> dp(BvTheme.Layout.EDGE_COMPACT)
        }
    }

    private fun applyResponsiveSpacing(widthPx: Int) {
        if (widthPx <= 0) return
        val side = computeHorizontalPaddingPx(widthPx)
        val wantHeaderTop = topInsetPx + dp(BvTheme.Space.S12)
        val wantHeaderBottom = dp(BvTheme.Space.S8)
        if (headerHolder.root.paddingLeft != side || headerHolder.root.paddingTop != wantHeaderTop || headerHolder.root.paddingBottom != wantHeaderBottom) {
            headerHolder.root.setPadding(side, wantHeaderTop, side, wantHeaderBottom)
        }
        val wantScrollTop = headerHelper.desiredTopPaddingPx()
        val wantScrollBottom = bottomInsetPx + dp(BvTheme.Space.S24)
        if (scroll.paddingLeft != side || scroll.paddingTop != wantScrollTop || scroll.paddingBottom != wantScrollBottom) {
            scroll.setPadding(side, wantScrollTop, side, wantScrollBottom)
        }
    }

    private fun addSectionsToColumn(col: LinearLayout, sections: List<LinearLayout>) {
        sections.forEachIndexed { idx, sec ->
            (sec.parent as? ViewGroup)?.removeView(sec)
            col.addView(
                sec,
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply {
                    topMargin = if (idx == 0) 0 else dp(BvTheme.Space.S20)
                },
            )
        }
    }

    private fun applyColumnArrangement(widthPx: Int) {
        if (widthPx <= 0) return
        val twoCol = widthPx >= dp(TWO_COL_BREAKPOINT_DP)
        if (isTwoCol == twoCol) return
        isTwoCol = twoCol

        leftCol.removeAllViews()
        rightCol.removeAllViews()
        columnsWrap.removeAllViews()
        if (twoCol) {
            addSectionsToColumn(leftCol, listOf(accountSection, lookSection))
            addSectionsToColumn(rightCol, listOf(playbackSection, aboutSection, storageSection))
            columnsWrap.orientation = LinearLayout.HORIZONTAL
            columnsWrap.addView(leftCol, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginEnd = dp(28)
            })
            columnsWrap.addView(rightCol, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        } else {
            addSectionsToColumn(
                leftCol,
                listOf(accountSection, lookSection, playbackSection, aboutSection, storageSection),
            )
            columnsWrap.orientation = LinearLayout.VERTICAL
            columnsWrap.addView(leftCol, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ))
        }
    }

    private fun applyTheme() {
        BvBackgroundManager.applyOpaquePageBackdrop(this)
        BvComponents.applySubpageHeaderTheme(headerHolder)

        sectionHeaders.forEach { BvTheme.applyText(it, TextRole.CommentMeta, ColorRole.TextSecondary) }
        groupCards.forEach { BvComponents.styleSurfaceCard(it, BvTheme.Radius.SURFACE) }
        surfaceCardHosts.forEach { BvComponents.styleSurfaceCard(it, BvTheme.Radius.SURFACE) }
        lookScheduleView?.applyTheme()
        playbackLoudnessView?.applyTheme()
        homeGridSeg.applyTheme()
        dynamicGridSeg.applyTheme()

        val sepColor = BvTheme.color(ColorRole.Separator)
        rows.forEach { r ->
            when (r.kind) {
                RowKind.ACTION -> {
                    val danger = BvTheme.color(ColorRole.Danger)
                    val dangerSoft = ColorUtils.setAlphaComponent(danger, 36)
                    BvComponents.applyIconBadgeTheme(
                        r.iconBadge,
                        r.iconView,
                        tintRole = ColorRole.Danger,
                        bgColorOverride = dangerSoft,
                    )
                    BvTheme.applyText(r.titleView, TextRole.SettingTitle, ColorRole.Danger)
                }
                RowKind.INFO -> {
                    BvComponents.applyIconBadgeTheme(r.iconBadge, r.iconView, tintRole = ColorRole.AccentText)
                    BvTheme.applyText(r.titleView, TextRole.SettingTitle, ColorRole.TextPrimary)
                    BvTheme.applyText(r.detailView, TextRole.Body, ColorRole.TextTertiary, monospacedDigits = true)
                }
                else -> {
                    BvComponents.applyIconBadgeTheme(r.iconBadge, r.iconView, tintRole = ColorRole.AccentText)
                    BvTheme.applyText(r.titleView, TextRole.SettingTitle, ColorRole.TextPrimary)
                    BvTheme.applyText(r.detailView, TextRole.Body, ColorRole.TextSecondary)
                }
            }
            r.chevronView?.setColorFilter(BvTheme.color(ColorRole.TextTertiary))
            r.switchView?.applyTheme()
            r.dividerView.setBackgroundColor(sepColor)
        }
        topBlur.invalidateBackdropAndBlur()
    }

    private fun dp(v: Int): Int = BvTheme.dp(v)
}
