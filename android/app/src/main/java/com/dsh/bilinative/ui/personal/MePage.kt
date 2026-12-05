package com.dsh.bilinative.ui.personal

import android.content.Context
import android.graphics.Color
import android.graphics.Outline
import android.graphics.drawable.GradientDrawable
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.ViewOutlineProvider
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.core.graphics.ColorUtils
import com.dsh.bilinative.R
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.AccountsSnapshot
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.BvDialog

class MePage(
    context: Context,
    private val toastRoot: ViewGroup,
    private val onOpenAccountManager: () -> Unit,
    private val onOpenHistory: () -> Unit,
    private val onOpenWatchLater: () -> Unit,
    private val onOpenFavorites: () -> Unit,
    private val onOpenUserSpace: (Long) -> Unit,
    @Suppress("UNUSED_PARAMETER") private val onOpenThemeSchedule: () -> Unit = {},
    @Suppress("UNUSED_PARAMETER") private val onOpenDiagnostics: () -> Unit = {},
    @Suppress("UNUSED_PARAMETER") private val onPickCustomWallpaper: () -> Unit = {},
    @Suppress("UNUSED_PARAMETER") private val onOpenSettings: () -> Unit,
    @Suppress("UNUSED_PARAMETER") private val onOpenDynamic: (() -> Unit)? = null,
) : FrameLayout(context), AccountSession.MainAccountListener, AccountSession.SlotsListener {

    private data class QuickItemSpec(
        val title: String,
        val subtitle: String,
        val iconRes: Int,
        val onClick: () -> Unit,
    )

    private data class QuickTileHolder(
        val card: LinearLayout,
        val iconView: ImageView,
        val titleView: TextView,
        val subtitleView: TextView,
        val spec: QuickItemSpec,
    )

    private val scrollView = ScrollView(context)
    private val contentWrapper = FrameLayout(context)
    private val container = LinearLayout(context)

    // Profile card
    private val profileCard = LinearLayout(context)
    private val profileTopRow = LinearLayout(context)
    private val avatarFrame = FrameLayout(context)
    private val avatarRing = View(context)
    private val avatarView = ImageView(context)
    private val avatarInitial = TextView(context)
    private val profileTextCol = LinearLayout(context)
    private val profileNameRow = LinearLayout(context)
    private val profileName = TextView(context)
    private val vipBadge = TextView(context)
    private val profileSub = TextView(context)
    private val wideActionsRow = LinearLayout(context)
    private val compactActionsRow = LinearLayout(context)

    private val profileHomeBtn = TextView(context)
    private val profileLogoutBtn = TextView(context)
    private val profileLoginBtn = TextView(context)

    // Quick grid (2x2 or 1x4 when W < 460dp)
    private val contentHeading = TextView(context)
    private val quickGridContainer = LinearLayout(context)
    private val quickHolders = ArrayList<QuickTileHolder>()
    private var settingsTileSubtitle: TextView? = null

    private val footerLabel = TextView(context)

    private var topInsetPx = 0
    private var bottomInsetPx = 0
    private var leftInsetPx = 0
    private var rightInsetPx = 0
    private var lastWidthPx = 0
    private var lastCompactProfile = false
    private var lastSingleColGrid = false
    private var lastAvatarUrl = ""
    private var codecSummary = ""

    init {
        scrollView.isVerticalScrollBarEnabled = true
        scrollView.clipToPadding = false
        scrollView.isFillViewport = true

        container.orientation = LinearLayout.VERTICAL
        contentWrapper.addView(
            container,
            LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER_HORIZONTAL),
        )
        scrollView.addView(contentWrapper, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        addView(scrollView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        buildProfileCard()
        buildQuickSection()

        footerLabel.apply {
            text = "BiliView 是第三方客户端，与哔哩哔哩官方无关。"
            gravity = Gravity.CENTER
            setPadding(0, BvTheme.dp(20), 0, BvTheme.dp(24))
        }
        container.addView(footerLabel, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        applyTheme()
        refreshAccountUi(AccountSession.snapshot())
    }

    private fun buildProfileCard() {
        profileCard.orientation = LinearLayout.VERTICAL
        profileCard.gravity = Gravity.CENTER_VERTICAL
        profileCard.setPadding(BvTheme.dp(20), BvTheme.dp(20), BvTheme.dp(20), BvTheme.dp(20))
        BvComponents.applyPressFeedback(profileCard)
        profileCard.setOnClickListener { onOpenAccountManager() }

        profileTopRow.orientation = LinearLayout.HORIZONTAL
        profileTopRow.gravity = Gravity.CENTER_VERTICAL

        avatarView.scaleType = ImageView.ScaleType.CENTER_CROP
        avatarInitial.gravity = Gravity.CENTER
        avatarFrame.addView(avatarInitial, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        avatarFrame.addView(avatarView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        avatarFrame.addView(avatarRing, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        profileTopRow.addView(
            avatarFrame,
            LinearLayout.LayoutParams(BvTheme.dp(76), BvTheme.dp(76)).apply {
                marginEnd = BvTheme.dp(16)
            },
        )

        profileTextCol.orientation = LinearLayout.VERTICAL
        profileTextCol.gravity = Gravity.CENTER_VERTICAL

        profileNameRow.orientation = LinearLayout.HORIZONTAL
        profileNameRow.gravity = Gravity.CENTER_VERTICAL
        profileName.maxLines = 1
        profileName.ellipsize = TextUtils.TruncateAt.END
        profileNameRow.addView(
            profileName,
            LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
                marginEnd = BvTheme.dp(8)
            },
        )
        vipBadge.apply {
            text = "大会员"
            gravity = Gravity.CENTER
            setPadding(BvTheme.dp(6), BvTheme.dp(2), BvTheme.dp(6), BvTheme.dp(2))
            visibility = View.GONE
        }
        profileNameRow.addView(vipBadge, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        profileTextCol.addView(profileNameRow, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))

        profileSub.maxLines = 2
        profileSub.ellipsize = TextUtils.TruncateAt.END
        profileTextCol.addView(
            profileSub,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = BvTheme.dp(5)
            },
        )
        profileTopRow.addView(profileTextCol, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))

        wideActionsRow.orientation = LinearLayout.HORIZONTAL
        wideActionsRow.gravity = Gravity.CENTER_VERTICAL
        profileTopRow.addView(
            wideActionsRow,
            LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
                marginStart = BvTheme.dp(12)
            },
        )

        profileCard.addView(profileTopRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        compactActionsRow.orientation = LinearLayout.HORIZONTAL
        compactActionsRow.gravity = Gravity.CENTER_VERTICAL
        compactActionsRow.visibility = View.GONE
        profileCard.addView(
            compactActionsRow,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = BvTheme.dp(12)
            },
        )

        profileHomeBtn.apply {
            text = "个人主页"
            gravity = Gravity.CENTER
            minHeight = BvTheme.dp(32)
            setPadding(BvTheme.dp(14), 0, BvTheme.dp(14), 0)
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                val mid = AccountSession.mainMid()
                if (mid > 0) onOpenUserSpace(mid) else onOpenAccountManager()
            }
        }
        profileLogoutBtn.apply {
            text = "退出登录"
            gravity = Gravity.CENTER
            minHeight = BvTheme.dp(32)
            setPadding(BvTheme.dp(14), 0, BvTheme.dp(14), 0)
            BvComponents.applyPressFeedback(this)
            setOnClickListener { confirmLogout() }
        }
        profileLoginBtn.apply {
            text = "扫码登录"
            gravity = Gravity.CENTER
            minHeight = BvTheme.dp(34)
            setPadding(BvTheme.dp(16), 0, BvTheme.dp(16), 0)
            BvComponents.applyPressFeedback(this)
            setOnClickListener { onOpenAccountManager() }
        }

        mountActionButtons(compact = false)
        container.addView(
            profileCard,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                bottomMargin = BvTheme.dp(24)
            },
        )
    }

    private fun mountActionButtons(compact: Boolean) {
        wideActionsRow.removeAllViews()
        compactActionsRow.removeAllViews()
        val host = if (compact) compactActionsRow else wideActionsRow
        host.addView(
            profileHomeBtn,
            LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(32)).apply {
                marginEnd = BvTheme.dp(8)
            },
        )
        host.addView(
            profileLogoutBtn,
            LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(32)),
        )
        host.addView(
            profileLoginBtn,
            LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(34)),
        )
        compactActionsRow.visibility = if (compact) View.VISIBLE else View.GONE
        wideActionsRow.visibility = if (compact) View.GONE else View.VISIBLE
        profileCard.minimumHeight = BvTheme.dp(if (compact) 148 else 124)

        val avatarSize = BvTheme.dp(if (compact) 64 else 76)
        avatarFrame.layoutParams = (avatarFrame.layoutParams as LinearLayout.LayoutParams).apply {
            width = avatarSize
            height = avatarSize
        }
        clipCircle(avatarView)
        clipCircle(avatarInitial)
    }

    private fun clipCircle(view: View) {
        view.clipToOutline = true
        view.outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(v: View, outline: Outline) {
                outline.setOval(0, 0, v.width, v.height)
            }
        }
    }

    private fun buildQuickSection() {
        contentHeading.text = "我的内容"
        container.addView(
            contentHeading,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                bottomMargin = BvTheme.dp(12)
            },
        )

        val specs = listOf(
            QuickItemSpec("观看历史", "继续看没看完的", R.drawable.ic_history_24, onOpenHistory),
            QuickItemSpec("稍后再看", "待看清单", R.drawable.ic_clock_24, onOpenWatchLater),
            QuickItemSpec("我的收藏", "收藏夹与内容", R.drawable.ic_star_24, onOpenFavorites),
            QuickItemSpec("设置", "外观与偏好", R.drawable.ic_settings_24, onOpenSettings),
        )

        specs.forEach { spec ->
            val card = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                minimumHeight = BvTheme.dp(106)
                setPadding(BvTheme.dp(20), BvTheme.dp(18), BvTheme.dp(20), BvTheme.dp(18))
                BvComponents.applyPressFeedback(this)
                setOnClickListener { spec.onClick() }
            }
            val iconView = ImageView(context).apply {
                setImageResource(spec.iconRes)
                scaleType = ImageView.ScaleType.FIT_CENTER
            }
            card.addView(
                iconView,
                LinearLayout.LayoutParams(BvTheme.dp(24), BvTheme.dp(24)).apply {
                    marginEnd = BvTheme.dp(14)
                },
            )
            val textCol = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }
            val titleView = TextView(context).apply {
                text = spec.title
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
            }
            val subView = TextView(context).apply {
                text = spec.subtitle
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
            }
            textCol.addView(titleView)
            textCol.addView(
                subView,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                    topMargin = BvTheme.dp(4)
                },
            )
            card.addView(textCol, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            quickHolders += QuickTileHolder(card, iconView, titleView, subView, spec)
        }

        quickGridContainer.orientation = LinearLayout.VERTICAL
        container.addView(
            quickGridContainer,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT),
        )
        rebuildQuickGrid(singleColumn = false)
        settingsTileSubtitle = quickHolders.getOrNull(3)?.subtitleView
    }

    private fun rebuildQuickGrid(singleColumn: Boolean) {
        lastSingleColGrid = singleColumn
        quickGridContainer.removeAllViews()
        quickHolders.forEach { (it.card.parent as? ViewGroup)?.removeView(it.card) }
        val gap = BvTheme.dp(BvTheme.Layout.GRID_GAP)
        if (singleColumn) {
            quickHolders.forEachIndexed { index, holder ->
                quickGridContainer.addView(
                    holder.card,
                    LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(106)).apply {
                        if (index > 0) topMargin = gap
                    },
                )
            }
        } else {
            val row1 = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL }
            val row2 = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL }
            row1.addView(
                quickHolders[0].card,
                LinearLayout.LayoutParams(0, BvTheme.dp(106), 1f).apply { marginEnd = gap },
            )
            row1.addView(
                quickHolders[1].card,
                LinearLayout.LayoutParams(0, BvTheme.dp(106), 1f),
            )
            row2.addView(
                quickHolders[2].card,
                LinearLayout.LayoutParams(0, BvTheme.dp(106), 1f).apply { marginEnd = gap },
            )
            row2.addView(
                quickHolders[3].card,
                LinearLayout.LayoutParams(0, BvTheme.dp(106), 1f),
            )
            quickGridContainer.addView(
                row1,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                    bottomMargin = gap
                },
            )
            quickGridContainer.addView(row2, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        }
    }

    private fun confirmLogout() {
        val snap = AccountSession.snapshot()
        val main = snap.mainAccount() ?: return
        if (!main.loggedIn) return
        val secondaryLoggedIn = snap.slots.any { it.slot != snap.mainSlot && it.loggedIn && !it.expired }
        val message = if (secondaryLoggedIn) {
            "退出后将自动切换为另一账号作为主账号。"
        } else {
            "退出后将需要重新扫码登录。"
        }
        BvDialog.confirm(
            context = context,
            title = "确定退出当前账号吗？",
            message = message,
            confirmText = "退出",
            cancelText = "取消",
            destructive = true,
        ) {
            AccountSession.logoutSlot(snap.mainSlot)
            BvComponents.showToast(toastRoot, "已退出登录")
        }
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = MeasureSpec.getSize(widthMeasureSpec)
        if (w > 0 && w != lastWidthPx) {
            lastWidthPx = w
            updateResponsiveMetrics(w)
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    private fun updateResponsiveMetrics(widthPx: Int) {
        val availPx = (widthPx - leftInsetPx - rightInsetPx).coerceAtLeast(BvTheme.dp(240))
        val widthDp = availPx / resources.displayMetrics.density
        val edgeDp = if (widthDp < 460f) BvTheme.Layout.EDGE_COMPACT else BvTheme.Layout.EDGE_WIDE
        val edgePx = BvTheme.dp(edgeDp)
        val maxW = BvTheme.dp(1000)
        val extraCenterPad = ((availPx - maxW) / 2).coerceAtLeast(0)
        val sidePad = edgePx + extraCenterPad
        if (container.paddingLeft != sidePad || container.paddingRight != sidePad) {
            container.setPadding(sidePad, 0, sidePad, 0)
        }

        val effectiveContentDp = availPx.coerceAtMost(maxW) / resources.displayMetrics.density
        val compactProfile = effectiveContentDp < 560f
        if (compactProfile != lastCompactProfile) {
            lastCompactProfile = compactProfile
            mountActionButtons(compactProfile)
            refreshAccountUi(AccountSession.snapshot())
            applyTheme()
        }

        val singleCol = effectiveContentDp < 460f
        if (singleCol != lastSingleColGrid) {
            rebuildQuickGrid(singleCol)
            applyTheme()
        }
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        AccountSession.addMainListener(this)
        AccountSession.addSlotsListener(this)
        refreshAccountUi(AccountSession.snapshot())
    }

    override fun onDetachedFromWindow() {
        AccountSession.removeMainListener(this)
        AccountSession.removeSlotsListener(this)
        super.onDetachedFromWindow()
    }

    override fun onMainAccountChanged(snapshot: AccountsSnapshot) {
        post { refreshAccountUi(snapshot) }
    }

    override fun onAccountSlotsChanged(snapshot: AccountsSnapshot) {
        post { refreshAccountUi(snapshot) }
    }

    fun updateInsets(
        topReservePx: Int,
        bottomReservePx: Int,
        leftReservePx: Int = 0,
        rightReservePx: Int = 0,
    ) {
        topInsetPx = topReservePx
        bottomInsetPx = bottomReservePx
        leftInsetPx = leftReservePx
        rightInsetPx = rightReservePx
        scrollView.setPadding(leftReservePx, topInsetPx + BvTheme.dp(16), rightReservePx, bottomInsetPx + BvTheme.dp(24))
        lastWidthPx = 0
        requestLayout()
    }

    fun updateCodecSummary(summary: String) {
        codecSummary = summary
        updateSettingsDetails(AccountSession.snapshot())
    }

    private fun refreshAccountUi(snap: AccountsSnapshot) {
        val main = snap.mainAccount()
        val loggedIn = main != null && main.loggedIn && !main.expired
        if (loggedIn && main != null) {
            val displayName = main.uname.ifEmpty { "UID ${main.mid}" }
            profileName.text = displayName
            vipBadge.visibility = View.GONE
            val loggedSlots = snap.slots.count { it.loggedIn && !it.expired }
            profileSub.text = if (loggedSlots > 1) {
                "UID ${main.mid} · 双账号已绑定"
            } else {
                "UID ${main.mid}"
            }
            profileHomeBtn.visibility = View.VISIBLE
            profileLogoutBtn.visibility = View.VISIBLE
            profileLoginBtn.visibility = View.GONE
            avatarInitial.text = displayName.trim().firstOrNull()?.toString() ?: "U"
            if (main.face.isNotEmpty() && main.face != lastAvatarUrl) {
                lastAvatarUrl = main.face
                avatarView.visibility = View.VISIBLE
                BvImageLoader.loadAvatar(avatarView, main.face)
            } else if (main.face.isEmpty()) {
                lastAvatarUrl = ""
                avatarView.setImageDrawable(null)
                avatarView.visibility = View.GONE
            }
        } else {
            lastAvatarUrl = ""
            avatarView.setImageDrawable(null)
            avatarView.visibility = View.GONE
            avatarInitial.text = "B"
            profileName.text = if (main != null && main.expired) "登录已过期，请重新登录" else "点击登录哔哩哔哩"
            vipBadge.visibility = View.GONE
            profileSub.text = "扫码登录同步收藏、历史、稍后再看"
            profileHomeBtn.visibility = View.GONE
            profileLogoutBtn.visibility = View.GONE
            profileLoginBtn.visibility = View.VISIBLE
        }

        BvTheme.applyText(profileName, TextRole.DetailTitle, ColorRole.TextPrimary)
        updateAvatarRing(snap)
        updateSettingsDetails(snap)
    }

    private fun updateSettingsDetails(@Suppress("UNUSED_PARAMETER") snap: AccountsSnapshot) {
        val modeDesc = if (BvTheme.isDark) "深色外观" else "浅色外观"
        settingsTileSubtitle?.text = if (codecSummary.isNotEmpty()) {
            "$modeDesc · $codecSummary"
        } else {
            "$modeDesc · 外观与偏好"
        }
    }

    private fun updateAvatarRing(snap: AccountsSnapshot) {
        val main = snap.mainAccount()
        val ringColor = if (main != null && main.loggedIn && !main.expired) {
            BvTheme.color(ColorRole.Accent)
        } else {
            BvTheme.color(ColorRole.Separator)
        }
        avatarRing.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(Color.TRANSPARENT)
            setStroke(BvTheme.dp(2), ringColor)
        }
    }

    fun applyTheme() {
        setBackgroundColor(
            if (BvBackgroundManager.hasWallpaper()) Color.TRANSPARENT else BvTheme.color(ColorRole.Background),
        )
        BvComponents.styleSurfaceCard(profileCard, radiusDp = BvTheme.Radius.PANEL, useTranslucentWhenWallpaper = true)

        avatarInitial.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(BvTheme.color(ColorRole.ControlFill))
        }
        BvTheme.applyText(avatarInitial, TextRole.PageTitle, ColorRole.TextSecondary)

        val snap = AccountSession.snapshot()
        BvTheme.applyText(profileName, TextRole.DetailTitle, ColorRole.TextPrimary)
        BvTheme.applyText(profileSub, TextRole.Meta, ColorRole.TextSecondary, monospacedDigits = true)
        vipBadge.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(BvTheme.Radius.MICRO)
            setColor(BvTheme.color(ColorRole.AccentSoft))
        }
        BvTheme.applyText(vipBadge, TextRole.Badge, ColorRole.AccentText)
        updateAvatarRing(snap)

        profileHomeBtn.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(16f)
            setColor(BvTheme.color(ColorRole.AccentSoft))
        }
        BvTheme.applyText(profileHomeBtn, TextRole.Button, ColorRole.AccentText)

        profileLogoutBtn.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(16f)
            setColor(BvTheme.color(ColorRole.ControlFill))
            setStroke(BvTheme.dp(1), ColorUtils.setAlphaComponent(BvTheme.color(ColorRole.Danger), (255 * 0.45f).toInt()))
        }
        BvTheme.applyText(profileLogoutBtn, TextRole.Button, ColorRole.Danger)

        profileLoginBtn.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(17f)
            setColor(BvTheme.color(ColorRole.Accent))
        }
        BvTheme.applyText(profileLoginBtn, TextRole.Button, ColorRole.OnAccent)

        BvTheme.applyText(contentHeading, TextRole.SectionTitle, ColorRole.TextPrimary)
        quickHolders.forEach { holder ->
            BvComponents.styleSurfaceCard(holder.card, radiusDp = BvTheme.Radius.PANEL, useTranslucentWhenWallpaper = true)
            holder.iconView.setColorFilter(BvTheme.color(ColorRole.Accent))
            BvTheme.applyText(holder.titleView, TextRole.CardTitle, ColorRole.TextPrimary)
            BvTheme.applyText(holder.subtitleView, TextRole.Micro, ColorRole.TextSecondary)
        }

        updateSettingsDetails(snap)

        BvTheme.applyText(footerLabel, TextRole.Micro, ColorRole.TextTertiary)
    }
}
