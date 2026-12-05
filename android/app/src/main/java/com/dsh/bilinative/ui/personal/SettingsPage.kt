package com.dsh.bilinative.ui.personal

import android.animation.ValueAnimator
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.view.Gravity
import android.view.View
import android.view.animation.DecelerateInterpolator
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
import com.dsh.bilinative.ui.common.NavigationHostView
import com.dsh.bilinative.ui.common.PanelContentView
import com.dsh.bilinative.ui.common.PopInterceptable
import com.dsh.bilinative.ui.common.SubpageHeaderHolder
import com.dsh.bilinative.ui.player.BvPlaybackSettings
import com.dsh.bilinative.ui.player.HardwareCodecProbe
import com.dsh.bilinative.ui.settings.BackgroundSettingsPage
import com.dsh.bilinative.ui.settings.LoudnessInlineView
import com.dsh.bilinative.ui.settings.ThemeSchedulePage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * 1:1 port of iOS `BNSettingsViewController`:
 * - Subpage header ("设置", maxW = 1040dp)
 * - Responsive 2-column grid (`W >= 760dp`, 28dp gap) -> 1-column on narrow widths
 * - Left column: `账号`, `存储`, `诊断与日志`, `关于`
 * - Right column: `外观`, `浏览与播放` (retaining Android `省电模式`, `降低透明度`, `本机硬解能力`)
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
    BvLogManager.Listener {

    private companion object {
        const val MAX_WIDTH_DP = 1040
        const val TWO_COL_BREAKPOINT_DP = 760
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
    private val scroll = ScrollView(context)
    private val contentCol = LinearLayout(context)
    private val columnsWrap = LinearLayout(context)
    private val leftCol = LinearLayout(context)
    private val rightCol = LinearLayout(context)
    private val footerLabel = TextView(context)

    private val sectionHeaders = ArrayList<TextView>()
    private val groupCards = ArrayList<LinearLayout>()
    private val surfaceCardHosts = ArrayList<FrameLayout>()
    private val rows = ArrayList<SettingRowHolder>()

    private lateinit var lookCardHost: FrameLayout
    private lateinit var lookMainList: LinearLayout
    private var lookScheduleView: ThemeSchedulePage? = null
    private var lookTransitioning = false

    private lateinit var playbackCardHost: FrameLayout
    private lateinit var playbackMainList: LinearLayout
    private var playbackLoudnessView: LoudnessInlineView? = null
    private var playbackTransitioning = false

    private lateinit var accountRow: SettingRowHolder
    private lateinit var diagnosticsRow: SettingRowHolder
    private lateinit var themeScheduleRow: SettingRowHolder
    private lateinit var backgroundRow: SettingRowHolder
    private lateinit var volumeBalanceRow: SettingRowHolder

    private lateinit var darkSwitch: BvSwitchView
    private lateinit var dockExpandedSwitch: BvSwitchView
    private lateinit var reduceTransparencySwitch: BvSwitchView
    private lateinit var autoRefreshSwitch: BvSwitchView
    private lateinit var backgroundPlaybackSwitch: BvSwitchView
    private lateinit var powerSaverSwitch: BvSwitchView

    private var isTwoCol: Boolean? = null
    private var topInsetPx = 0
    private var bottomInsetPx = 0
    private var updatingSwitch = false

    init {
        val rootCol = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
        }

        headerHolder = BvComponents.createSubpageHeader(
            context = context,
            title = "设置",
            detail = "",
            maxWidthDp = MAX_WIDTH_DP,
            onBack = onBack,
        )
        rootCol.addView(headerHolder.root)

        scroll.apply {
            isVerticalScrollBarEnabled = true
            clipToPadding = false
            layoutParams = LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f)
        }
        val scrollWrap = FrameLayout(context)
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

        footerLabel.apply {
            text = "BiliView · 第三方客户端"
            gravity = Gravity.CENTER
        }
        contentCol.addView(footerLabel, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(BvTheme.Space.S20)
            bottomMargin = dp(BvTheme.Space.S12)
        })

        scrollWrap.addView(contentCol)
        scroll.addView(scrollWrap)
        rootCol.addView(scroll)
        addView(rootCol)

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
        BvLogManager.addListener(this)
        applyTheme()
        refreshDynamicDetails()
        updateColumnMode(width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels)
    }

    override fun onDetachedFromWindow() {
        BvTheme.removeListener(this)
        BvBackgroundManager.removeListener(this)
        AccountSession.removeSlotsListener(this)
        BvThemeScheduler.removeListener(this)
        BvPlaybackSettings.removeDockExpandedListener(this)
        BvLogManager.removeListener(this)
        scope.cancel()
        super.onDetachedFromWindow()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w > 0) updateColumnMode(w)
    }

    fun applyInsets(topPx: Int, bottomPx: Int) {
        topInsetPx = topPx
        bottomInsetPx = bottomPx
        val side = computeHorizontalPaddingPx(width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels)
        headerHolder.root.setPadding(side, topPx + dp(BvTheme.Space.S12), side, dp(BvTheme.Space.S8))
        scroll.setPadding(side, dp(BvTheme.Space.S4), side, bottomPx + dp(BvTheme.Space.S24))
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
        val schedule = lookScheduleView ?: return true
        return schedule.canInteractivePopAt(x, y)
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

    override fun onLogsChanged() {
        diagnosticsRow.detailView.text = formatDiagnosticsDetail()
    }

    private fun buildLeftColumn() {
        // 1. 账号
        val accountCard = createSection(leftCol, "账号", topMarginDp = 0)
        accountRow = addRow(
            card = accountCard,
            iconRes = R.drawable.ic_user_20,
            title = "双账号管理",
            detail = formatAccountDetail(AccountSession.snapshot()),
            kind = RowKind.DISCLOSURE,
            isLast = true,
            onClick = onOpenAccountManager,
        )

        // 2. 存储
        val storageCard = createSection(leftCol, "存储")
        addRow(
            card = storageCard,
            iconRes = R.drawable.ic_trash_20,
            title = "清除图片缓存",
            detail = "",
            kind = RowKind.ACTION,
            isLast = true,
            onClick = { confirmClearImageCache() },
        )

        // 3. 诊断与日志
        val diagCard = createSection(leftCol, "诊断与日志")
        diagnosticsRow = addRow(
            card = diagCard,
            iconRes = R.drawable.ic_inbox_20,
            title = "诊断日志与导出",
            detail = formatDiagnosticsDetail(),
            kind = RowKind.DISCLOSURE,
            isLast = true,
            onClick = onOpenDiagnostics,
        )

        // 4. 关于 (可点操作项置顶，只读信息置底)
        val aboutCard = createSection(leftCol, "关于")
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
            title = "GitHub 项目主页",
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
        val lookTitle = TextView(context).apply {
            text = "外观"
            setPadding(dp(BvTheme.Space.S4), 0, 0, dp(BvTheme.Space.S8))
        }
        sectionHeaders.add(lookTitle)
        rightCol.addView(lookTitle)

        lookCardHost = FrameLayout(context).apply {
            clipChildren = true
            clipToPadding = true
            minimumHeight = dp(5 * ROW_HEIGHT_DP)
        }
        surfaceCardHosts.add(lookCardHost)
        lookMainList = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
        }
        lookCardHost.addView(lookMainList, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        rightCol.addView(lookCardHost, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ))

        themeScheduleRow = addRow(
            card = lookMainList,
            iconRes = R.drawable.ic_clock_20,
            title = "自动切换深浅",
            detail = BvThemeScheduler.currentSummaryTitle(),
            kind = RowKind.DISCLOSURE,
            isLast = false,
            onClick = { openInlineThemeSchedule() },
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

        val darkRow = addRow(
            card = lookMainList,
            iconRes = R.drawable.ic_moon_20,
            title = "深色模式",
            detail = "",
            kind = RowKind.SWITCH,
            initialSwitch = BvTheme.isDark,
            isLast = false,
            onSwitchChanged = { on ->
                BiliCore.stateSetThemeDark(if (on) 1 else 0)
                BvTheme.setDark(on, notify = true)
            },
        )
        darkSwitch = darkRow.switchView!!

        val dockRow = addRow(
            card = lookMainList,
            iconRes = R.drawable.ic_layout_grid_20,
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
            isLast = true,
            onSwitchChanged = { on ->
                BvTheme.setReduceTransparency(on)
            },
        )
        reduceTransparencySwitch = reduceRow.switchView!!

        // 2. 浏览与播放 (可选项置顶，开关紧挨，只读信息沉底；音量均衡卡片内联)
        val playTitle = TextView(context).apply {
            text = "浏览与播放"
            setPadding(dp(BvTheme.Space.S4), 0, 0, dp(BvTheme.Space.S8))
        }
        sectionHeaders.add(playTitle)
        rightCol.addView(playTitle, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT,
        ).apply {
            topMargin = dp(BvTheme.Space.S20)
        })

        playbackCardHost = FrameLayout(context).apply {
            clipChildren = true
            clipToPadding = true
            minimumHeight = dp(5 * ROW_HEIGHT_DP)
        }
        surfaceCardHosts.add(playbackCardHost)
        playbackMainList = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
        }
        playbackCardHost.addView(playbackMainList, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        rightCol.addView(playbackCardHost, LinearLayout.LayoutParams(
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

        val refreshRow = addRow(
            card = playbackMainList,
            iconRes = R.drawable.ic_refresh_20,
            title = "进入首页自动刷新",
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
            title = "省电模式",
            detail = "",
            kind = RowKind.SWITCH,
            initialSwitch = BvPlaybackSettings.powerSaverMode,
            isLast = false,
            onSwitchChanged = { on ->
                BvPlaybackSettings.powerSaverMode = on
                com.dsh.bilinative.theme.BvGlassBackdropCoordinator.invalidateAll()
            },
        )
        powerSaverSwitch = powerRow.switchView!!

        addRow(
            card = playbackMainList,
            iconRes = R.drawable.ic_play_20,
            title = "本机硬解能力",
            detail = HardwareCodecProbe.peek().summary,
            kind = RowKind.INFO,
            isLast = true,
        )
    }

    private fun createSection(parent: LinearLayout, title: String, topMarginDp: Int = BvTheme.Space.S20): LinearLayout {
        val label = TextView(context).apply {
            text = title
            setPadding(dp(BvTheme.Space.S4), 0, 0, dp(BvTheme.Space.S8))
        }
        sectionHeaders.add(label)
        parent.addView(label, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(topMarginDp)
        })

        val card = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
        }
        groupCards.add(card)
        parent.addView(card, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ))
        return card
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

    private fun animateCardHostHeight(host: FrameLayout, targetView: View, durationMs: Long = 240L) {
        val hostLp = host.layoutParams ?: return
        val w = host.width.takeIf { it > 0 } ?: return
        val startH = host.height.coerceAtLeast(dp(5 * ROW_HEIGHT_DP))
        targetView.measure(
            MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED),
        )
        val targetH = maxOf(dp(5 * ROW_HEIGHT_DP), targetView.measuredHeight)
        hostLp.height = startH
        host.layoutParams = hostLp
        if (startH == targetH) return
        ValueAnimator.ofInt(startH, targetH).apply {
            duration = durationMs
            interpolator = DecelerateInterpolator(2f)
            addUpdateListener { anim ->
                hostLp.height = anim.animatedValue as Int
                host.layoutParams = hostLp
            }
            start()
        }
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
        animateCardHostHeight(host, inline, 240L)
        mainList.animate().cancel()
        inline.animate().cancel()
        inline.translationX = w
        inline.alpha = 0f
        mainList.animate()
            .translationX(-w * 0.25f)
            .alpha(0f)
            .setDuration(240L)
            .setInterpolator(DecelerateInterpolator(2f))
            .start()
        inline.animate()
            .translationX(0f)
            .alpha(1f)
            .setDuration(240L)
            .setInterpolator(DecelerateInterpolator(2f))
            .withEndAction {
                setTransitioning(false)
                if (isStillActive()) {
                    mainList.visibility = GONE
                    mainList.translationX = 0f
                    mainList.alpha = 1f
                    host.layoutParams?.let { lp ->
                        lp.height = LayoutParams.WRAP_CONTENT
                        host.layoutParams = lp
                    }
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
        animateCardHostHeight(host, mainList, 240L)
        mainList.animate().cancel()
        inline.animate().cancel()
        mainList.visibility = VISIBLE
        mainList.translationX = -w * 0.25f
        mainList.alpha = 0f
        mainList.animate()
            .translationX(0f)
            .alpha(1f)
            .setDuration(240L)
            .setInterpolator(DecelerateInterpolator(2f))
            .start()
        inline.animate()
            .translationX(w)
            .alpha(0f)
            .setDuration(240L)
            .setInterpolator(DecelerateInterpolator(2f))
            .withEndAction {
                setTransitioning(false)
                host.removeView(inline)
                onRemoved()
                host.layoutParams?.let { lp ->
                    lp.height = LayoutParams.WRAP_CONTENT
                    host.layoutParams = lp
                }
            }
            .start()
    }

    private fun openInlineThemeSchedule() {
        if (lookTransitioning || lookScheduleView != null) return
        val inline = ThemeSchedulePage(
            context = context,
            onBack = { closeInlineThemeSchedule() },
            inlineCardMode = true,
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
        backgroundRow.detailView.text = BvBackgroundManager.currentModeTitle()
        volumeBalanceRow.detailView.text = labelForLoudness(BvPlaybackSettings.loudnessMode)

        updatingSwitch = true
        darkSwitch.setChecked(BvTheme.isDark, animated = false)
        dockExpandedSwitch.setChecked(BvPlaybackSettings.dockExpanded, animated = false)
        reduceTransparencySwitch.setChecked(BvTheme.reduceTransparency, animated = false)
        autoRefreshSwitch.setChecked(BvPlaybackSettings.autoRefreshHome, animated = false)
        backgroundPlaybackSwitch.setChecked(BvPlaybackSettings.backgroundPlayEnabled, animated = false)
        powerSaverSwitch.setChecked(BvPlaybackSettings.powerSaverMode, animated = false)
        updatingSwitch = false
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

    private fun updateColumnMode(widthPx: Int) {
        if (widthPx <= 0) return
        val side = computeHorizontalPaddingPx(widthPx)
        headerHolder.root.setPadding(side, topInsetPx + dp(BvTheme.Space.S12), side, dp(BvTheme.Space.S8))
        scroll.setPadding(side, dp(BvTheme.Space.S4), side, bottomInsetPx + dp(BvTheme.Space.S24))
        val targetW = minOf(dp(MAX_WIDTH_DP), (widthPx - side * 2).coerceAtLeast(dp(260)))
        (contentCol.layoutParams as? FrameLayout.LayoutParams)?.let { lp ->
            if (lp.width != targetW) {
                lp.width = targetW
                contentCol.layoutParams = lp
            }
        }

        val twoCol = widthPx >= dp(TWO_COL_BREAKPOINT_DP)
        if (isTwoCol == twoCol) return
        isTwoCol = twoCol

        columnsWrap.removeAllViews()
        if (twoCol) {
            columnsWrap.orientation = LinearLayout.HORIZONTAL
            columnsWrap.addView(leftCol, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginEnd = dp(28)
            })
            columnsWrap.addView(rightCol, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        } else {
            columnsWrap.orientation = LinearLayout.VERTICAL
            columnsWrap.addView(leftCol, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ))
            columnsWrap.addView(rightCol, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = dp(BvTheme.Space.S20)
            })
        }
    }

    private fun applyTheme() {
        setBackgroundColor(
            if (BvBackgroundManager.hasWallpaper()) Color.TRANSPARENT
            else BvTheme.color(ColorRole.Background)
        )
        BvComponents.applySubpageHeaderTheme(headerHolder)

        sectionHeaders.forEach { BvTheme.applyText(it, TextRole.CommentMeta, ColorRole.TextSecondary) }
        groupCards.forEach { BvComponents.styleSurfaceCard(it, BvTheme.Radius.SURFACE) }
        surfaceCardHosts.forEach { BvComponents.styleSurfaceCard(it, BvTheme.Radius.SURFACE) }
        lookScheduleView?.applyTheme()
        playbackLoudnessView?.applyTheme()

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

        BvTheme.applyText(footerLabel, TextRole.Micro, ColorRole.TextTertiary)
    }

    private fun dp(v: Int): Int = BvTheme.dp(v)
}
