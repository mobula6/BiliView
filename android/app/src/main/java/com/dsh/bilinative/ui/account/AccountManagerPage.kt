package com.dsh.bilinative.ui.account

import android.content.Context
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.core.graphics.ColorUtils
import com.dsh.bilinative.R
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.AccountSlotInfo
import com.dsh.bilinative.core.AccountsSnapshot
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.BvDialog
import com.dsh.bilinative.ui.common.PanelContentView
import com.dsh.bilinative.ui.common.PopInterceptable
import com.dsh.bilinative.ui.common.SubpageHeaderHolder

/**
 * 1:1 port of iOS `BNAccountManagerViewController`:
 * - Centered single-column (`maxWidth = 720dp`) with `createSubpageHeader` + right live detail
 * - Section 1 `"账号槽位"`: two `r = 16dp` surface cards (empty full-card `plus` + `chevron`,
 *   occupied with avatar ring, `主账号`/`副账号`/`已过期` & `1px Accent` `"默认评论"` pills, `1px` divider,
 *   and equal-width `40dp` `r = 8dp` buttons — including `"移除账号"` on expired slots)
 * - Section 2 `"默认评论账号"`: grouped `12dp` card (`ic_user_20` badge + `ic_check_18`)
 */
class AccountManagerPage(
    context: Context,
    private val onBack: () -> Unit,
    private val onOpenUserSpace: (Long) -> Unit,
) : FrameLayout(context),
    PanelContentView,
    PopInterceptable,
    AccountSession.SlotsListener,
    BvTheme.ThemeListener,
    BvBackgroundManager.Listener {

    private companion object {
        const val MAX_WIDTH_DP = 720
    }

    private val headerHolder: SubpageHeaderHolder
    private val scrollView = ScrollView(context)
    private val contentCol = LinearLayout(context)
    private val onePx = maxOf(1, (resources.displayMetrics.density).toInt().coerceAtLeast(1) / 2).coerceAtLeast(1)

    private var topInsetPx = 0
    private var bottomInsetPx = 0

    init {
        isClickable = true
        val rootCol = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
        }

        headerHolder = BvComponents.createSubpageHeader(
            context = context,
            title = "双账号管理",
            detail = "",
            maxWidthDp = MAX_WIDTH_DP,
            onBack = onBack,
        )
        rootCol.addView(headerHolder.root)

        scrollView.apply {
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
        scrollWrap.addView(contentCol)
        scrollView.addView(scrollWrap)
        rootCol.addView(scrollView)
        addView(rootCol)

        applyTheme()
        rebuildContent(AccountSession.snapshot())
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        AccountSession.addSlotsListener(this)
        BvTheme.addListener(this)
        BvBackgroundManager.addListener(this)
        applyTheme()
        rebuildContent(AccountSession.snapshot())
        updateResponsiveWidth(width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels)
    }

    override fun onDetachedFromWindow() {
        AccountSession.removeSlotsListener(this)
        BvTheme.removeListener(this)
        BvBackgroundManager.removeListener(this)
        super.onDetachedFromWindow()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w > 0) updateResponsiveWidth(w)
    }

    override fun onPanelThemeChanged() {
        applyTheme()
        rebuildContent(AccountSession.snapshot())
    }

    override fun onThemeChanged(isDark: Boolean) {
        applyTheme()
        rebuildContent(AccountSession.snapshot())
    }

    override fun onBackgroundChanged() {
        applyTheme()
        rebuildContent(AccountSession.snapshot())
    }

    override fun onAccountSlotsChanged(snapshot: AccountsSnapshot) {
        rebuildContent(snapshot)
    }

    fun applyInsets(topPx: Int, bottomPx: Int) {
        topInsetPx = topPx
        bottomInsetPx = bottomPx
        updateResponsiveWidth(width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels)
    }

    private fun rebuildContent(snap: AccountsSnapshot) {
        contentCol.removeAllViews()

        val liveSlots = snap.slots.filter { it.loggedIn && !it.expired }
        headerHolder.detailView.text = when {
            liveSlots.size >= 2 -> "已启用双账号（浏览与评论身份分离）"
            liveSlots.size == 1 -> "已登录 1 个账号"
            snap.slots.any { it.expired } -> "账号凭据已过期"
            else -> "未登录"
        }

        val intro = TextView(context).apply {
            text = "主账号负责浏览推荐、播放视频、赞币藏和点赞评论；在评论区输入框旁点击头像可逐条切换发言身份。"
        }
        BvTheme.applyText(intro, TextRole.Meta, ColorRole.TextSecondary)
        contentCol.addView(intro, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ))

        contentCol.addView(buildSectionTitle("账号槽位"))
        contentCol.addView(buildSlotCard(snap, slotIndex = 0, liveCount = liveSlots.size), cardParams())
        contentCol.addView(buildSlotCard(snap, slotIndex = 1, liveCount = liveSlots.size), cardParams())

        contentCol.addView(buildSectionTitle("默认评论账号"))
        contentCol.addView(buildDefaultCommentGroup(snap, liveSlots), cardParams())

        val defaultHint = TextView(context).apply {
            text = "默认评论账号绑定到具体账号槽位，切换主账号时不会被动改写；临时切换仅对当前评论生效，发送成功后恢复默认。\n两个账号的 Cookie 与 CSRF 凭据完全隔离；触发风控或登录过期时绝不自动换号重试。"
        }
        BvTheme.applyText(defaultHint, TextRole.Micro, ColorRole.TextTertiary)
        contentCol.addView(defaultHint, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(BvTheme.Space.S12)
            bottomMargin = dp(BvTheme.Space.S16)
        })
    }

    private fun buildSectionTitle(text: String): TextView {
        return TextView(context).apply {
            this.text = text
            BvTheme.applyText(this, TextRole.CommentMeta, ColorRole.TextSecondary)
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = dp(BvTheme.Space.S16)
                bottomMargin = dp(4)
            }
        }
    }

    private fun cardParams(): LinearLayout.LayoutParams {
        return LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(BvTheme.Space.S8)
        }
    }

    private fun buildSlotCard(snap: AccountsSnapshot, slotIndex: Int, liveCount: Int): View {
        val info = snap.slot(slotIndex) ?: AccountSlotInfo(
            slot = slotIndex,
            loggedIn = false,
            hasCsrf = false,
            expired = false,
            uname = "",
            mid = 0L,
            face = "",
        )
        val card = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
        }
        BvComponents.styleSurfaceCard(card, BvTheme.Radius.PANEL)

        if (!info.loggedIn && !info.expired) {
            val row = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                minimumHeight = dp(72)
                setPadding(dp(BvTheme.Space.S16), dp(BvTheme.Space.S16), dp(BvTheme.Space.S16), dp(BvTheme.Space.S16))
                isClickable = true
                isFocusable = true
                setOnClickListener { openLoginForSlot(slotIndex, isRelogin = false, hasOtherAccount = liveCount > 0) }
            }

            val plusBadge = FrameLayout(context).apply {
                background = GradientDrawable().apply {
                    cornerRadius = dp(BvTheme.Radius.CONTROL.toInt()).toFloat()
                    setColor(BvTheme.color(if (liveCount > 0) ColorRole.AccentSoft else ColorRole.ControlFill))
                }
            }
            val plusIcon = ImageView(context).apply {
                setImageResource(R.drawable.ic_plus_14)
                setColorFilter(BvTheme.color(if (liveCount > 0) ColorRole.AccentText else ColorRole.TextSecondary))
            }
            plusBadge.addView(plusIcon, FrameLayout.LayoutParams(dp(18), dp(18), Gravity.CENTER))
            row.addView(plusBadge, LinearLayout.LayoutParams(dp(40), dp(40)))

            val textCol = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
            }
            val title = TextView(context).apply {
                text = if (liveCount == 0 && slotIndex == 0) {
                    "扫码登录主账号"
                } else {
                    "添加账号 ${slotIndex + 1}${if (liveCount > 0) "（副账号）" else ""}"
                }
            }
            BvTheme.applyText(title, TextRole.SectionTitle, ColorRole.TextPrimary)
            val sub = TextView(context).apply {
                text = "点击扫码绑定独立账号，评论时可随时选号"
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
            }
            BvTheme.applyText(sub, TextRole.Meta, ColorRole.TextSecondary)
            textCol.addView(title)
            textCol.addView(sub, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = dp(4)
            })
            row.addView(textCol, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginStart = dp(BvTheme.Space.S12)
                marginEnd = dp(BvTheme.Space.S8)
            })

            val chevron = ImageView(context).apply {
                setImageResource(R.drawable.ic_chevron_right_16)
                setColorFilter(BvTheme.color(ColorRole.TextTertiary))
            }
            row.addView(chevron, LinearLayout.LayoutParams(dp(16), dp(16)))
            card.addView(row)
            return card
        }

        // Occupied or expired slot
        val isMain = snap.mainSlot == slotIndex && !info.expired
        val isDefaultComment = snap.defaultCommentSlot == slotIndex && !info.expired
        val displayName = info.uname.ifBlank { "账号 ${slotIndex + 1}" }

        val topRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(BvTheme.Space.S16), dp(BvTheme.Space.S16), dp(BvTheme.Space.S16), dp(BvTheme.Space.S16))
            if (info.mid > 0) {
                setOnClickListener { onOpenUserSpace(info.mid) }
            }
        }

        val avatarBox = FrameLayout(context).apply {
            alpha = if (info.expired) 0.55f else 1f
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(BvTheme.color(ColorRole.ControlFill))
                setStroke(onePx, BvTheme.color(ColorRole.CardBorder))
            }
            clipToOutline = true
            outlineProvider = object : android.view.ViewOutlineProvider() {
                override fun getOutline(view: View, outline: android.graphics.Outline) {
                    outline.setOval(0, 0, view.width, view.height)
                }
            }
        }
        val initialView = TextView(context).apply {
            text = displayName.take(1)
            gravity = Gravity.CENTER
            BvTheme.applyText(this, TextRole.SectionTitle, ColorRole.TextSecondary)
        }
        val avatarView = ImageView(context).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
        }
        avatarBox.addView(initialView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        avatarBox.addView(avatarView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        if (info.face.isNotBlank()) {
            BvImageLoader.loadAvatar(avatarView, info.face)
            initialView.visibility = GONE
        }
        topRow.addView(avatarBox, LinearLayout.LayoutParams(dp(48), dp(48)))

        val infoCol = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
        }
        val nameBadgeRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val nameLabel = TextView(context).apply {
            text = displayName
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            BvTheme.applyText(this, TextRole.SectionTitle, if (info.expired) ColorRole.TextSecondary else ColorRole.TextPrimary)
        }
        nameBadgeRow.addView(nameLabel, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
            marginEnd = dp(BvTheme.Space.S8)
        })

        when {
            info.expired -> {
                val danger = BvTheme.color(ColorRole.Danger)
                nameBadgeRow.addView(createPill("已过期", ColorUtils.setAlphaComponent(danger, 36), danger, null))
            }
            isMain -> {
                nameBadgeRow.addView(createPill("主账号", BvTheme.color(ColorRole.AccentSoft), BvTheme.color(ColorRole.Accent), null))
            }
            else -> {
                nameBadgeRow.addView(createPill("副账号", BvTheme.color(ColorRole.ControlFill), BvTheme.color(ColorRole.TextSecondary), null))
            }
        }
        if (isDefaultComment) {
            nameBadgeRow.addView(
                createPill("默认评论", Color.TRANSPARENT, BvTheme.color(ColorRole.Accent), BvTheme.color(ColorRole.Accent)),
                LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, dp(20)).apply {
                    marginStart = dp(4)
                }
            )
        }

        val uidLabel = TextView(context).apply {
            text = if (info.mid > 0L) "槽位 ${slotIndex + 1} · UID ${info.mid}" else "槽位 ${slotIndex + 1}"
            BvTheme.applyText(this, TextRole.Meta, ColorRole.TextSecondary, monospacedDigits = true)
        }
        infoCol.addView(nameBadgeRow)
        infoCol.addView(uidLabel, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.WRAP_CONTENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            topMargin = dp(4)
        })
        topRow.addView(infoCol, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
            marginStart = dp(BvTheme.Space.S12)
        })
        card.addView(topRow)

        val divider = View(context).apply {
            setBackgroundColor(BvTheme.color(ColorRole.Separator))
        }
        card.addView(divider, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, onePx).apply {
            marginStart = dp(BvTheme.Space.S16)
            marginEnd = dp(BvTheme.Space.S16)
        })

        val actionsRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(dp(BvTheme.Space.S16), dp(BvTheme.Space.S12), dp(BvTheme.Space.S16), dp(BvTheme.Space.S16))
        }

        if (info.expired) {
            actionsRow.addView(
                createActionButton(
                    text = "重新扫码",
                    bgColor = BvTheme.color(ColorRole.Accent),
                    textColor = BvTheme.color(ColorRole.OnAccent),
                    borderColor = null,
                ) {
                    openLoginForSlot(slotIndex, isRelogin = true, hasOtherAccount = liveCount > 0)
                },
                LinearLayout.LayoutParams(0, dp(40), 1f).apply { marginEnd = dp(BvTheme.Space.S8) }
            )
        } else if (!isMain) {
            actionsRow.addView(
                createActionButton(
                    text = "设为主账号",
                    bgColor = BvTheme.color(ColorRole.AccentSoft),
                    textColor = BvTheme.color(ColorRole.AccentText),
                    borderColor = null,
                ) {
                    if (AccountSession.setMainSlot(slotIndex)) {
                        BvComponents.showToast(this, "已将「$displayName」设为主账号")
                    }
                },
                LinearLayout.LayoutParams(0, dp(40), 1f).apply { marginEnd = dp(BvTheme.Space.S8) }
            )
        }

        val danger = BvTheme.color(ColorRole.Danger)
        actionsRow.addView(
            createActionButton(
                text = if (info.expired) "移除账号" else "退出登录",
                bgColor = BvTheme.color(ColorRole.ControlFill),
                textColor = danger,
                borderColor = ColorUtils.setAlphaComponent(danger, 90),
            ) {
                confirmLogoutSlot(snap, info)
            },
            LinearLayout.LayoutParams(0, dp(40), 1f)
        )

        card.addView(actionsRow)
        return card
    }

    private fun buildDefaultCommentGroup(snap: AccountsSnapshot, liveSlots: List<AccountSlotInfo>): View {
        val group = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
        }
        BvComponents.styleSurfaceCard(group, BvTheme.Radius.SURFACE)

        if (liveSlots.isEmpty()) {
            val empty = TextView(context).apply {
                text = "登录后可配置默认评论发送身份"
                setPadding(dp(BvTheme.Space.S16), dp(BvTheme.Space.S16), dp(BvTheme.Space.S16), dp(BvTheme.Space.S16))
                BvTheme.applyText(this, TextRole.Body, ColorRole.TextSecondary)
            }
            group.addView(empty)
            return group
        }

        liveSlots.forEachIndexed { idx, info ->
            val selected = info.slot == snap.defaultCommentSlot
            val isMain = info.slot == snap.mainSlot
            val name = info.uname.ifBlank { "账号 ${info.slot + 1}" }
            val role = if (isMain) "主账号（当前浏览）" else "副账号"
            val subText = if (info.mid > 0L) "$role · UID ${info.mid}" else role

            val rowWrap = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                isClickable = true
                isFocusable = true
                setOnClickListener {
                    if (info.slot != AccountSession.snapshot().defaultCommentSlot) {
                        if (AccountSession.setDefaultCommentSlot(info.slot)) {
                            BvComponents.showToast(this@AccountManagerPage, "默认评论账号已设为「$name」")
                        }
                    }
                }
            }

            val row = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                minimumHeight = dp(56)
                setPadding(dp(BvTheme.Space.S16), dp(BvTheme.Space.S12), dp(BvTheme.Space.S16), dp(BvTheme.Space.S12))
            }

            val badge = FrameLayout(context).apply {
                background = GradientDrawable().apply {
                    cornerRadius = dp(BvTheme.Radius.CONTROL.toInt()).toFloat()
                    setColor(BvTheme.color(if (selected) ColorRole.AccentSoft else ColorRole.ControlFill))
                }
            }
            val userIcon = ImageView(context).apply {
                setImageResource(R.drawable.ic_user_20)
                setColorFilter(BvTheme.color(if (selected) ColorRole.AccentText else ColorRole.TextSecondary))
            }
            badge.addView(userIcon, FrameLayout.LayoutParams(dp(16), dp(16), Gravity.CENTER))
            row.addView(badge, LinearLayout.LayoutParams(dp(32), dp(32)))

            val col = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
            }
            val titleLabel = TextView(context).apply {
                text = name
                BvTheme.applyText(this, TextRole.Body, if (selected) ColorRole.AccentText else ColorRole.TextPrimary)
            }
            val subLabel = TextView(context).apply {
                text = subText
                BvTheme.applyText(this, TextRole.Micro, ColorRole.TextSecondary)
            }
            col.addView(titleLabel)
            col.addView(subLabel, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = dp(2)
            })
            row.addView(col, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginStart = dp(BvTheme.Space.S12)
                marginEnd = dp(BvTheme.Space.S8)
            })

            val check = ImageView(context).apply {
                setImageResource(R.drawable.ic_check_18)
                setColorFilter(BvTheme.color(ColorRole.Accent))
                visibility = if (selected) VISIBLE else GONE
            }
            row.addView(check, LinearLayout.LayoutParams(dp(18), dp(18)))

            rowWrap.addView(row)
            if (idx + 1 < liveSlots.size) {
                val sep = View(context).apply {
                    setBackgroundColor(BvTheme.color(ColorRole.Separator))
                }
                rowWrap.addView(sep, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, onePx).apply {
                    marginStart = dp(60)
                    marginEnd = dp(BvTheme.Space.S16)
                })
            }
            group.addView(rowWrap)
        }
        return group
    }

    private fun openLoginForSlot(slot: Int, isRelogin: Boolean, hasOtherAccount: Boolean) {
        val hintTitle = when {
            isRelogin -> "重新验证账号"
            hasOtherAccount -> "添加副账号"
            else -> "登录哔哩哔哩"
        }
        val hintSub = when {
            isRelogin -> "使用手机哔哩哔哩扫码恢复此账号"
            hasOtherAccount -> "扫码登录第二个独立 Bilibili 账号"
            else -> "使用手机哔哩哔哩扫码"
        }
        QrLoginDialog(
            context = context,
            targetSlot = slot,
            onSuccess = { BvComponents.showToast(this, "账号已登录") },
            titleOverride = hintTitle,
            subtitleOverride = hintSub,
        ).show()
    }

    private fun confirmLogoutSlot(snap: AccountsSnapshot, target: AccountSlotInfo) {
        val otherIdx = if (target.slot == 0) 1 else 0
        val other = snap.slot(otherIdx)
        val targetName = target.uname.ifBlank { "账号 ${target.slot + 1}" }
        val willPromoteOther = (target.slot == snap.mainSlot && other != null && other.loggedIn && !other.expired)
        val otherName = other?.uname?.ifBlank { "账号 ${otherIdx + 1}" } ?: "账号 ${otherIdx + 1}"

        val title = if (target.expired) "移除失效账号" else "退出登录"
        val message = if (willPromoteOther) {
            "确定退出主账号「$targetName」吗？退出后将自动切换「$otherName」为主账号。"
        } else {
            "确定要${if (target.expired) "移除" else "退出"}「$targetName」吗？"
        }

        BvDialog.confirm(
            context = context,
            title = title,
            message = message,
            confirmText = if (target.expired) "移除" else "退出登录",
            cancelText = "取消",
            destructive = true,
        ) {
            AccountSession.logoutSlot(target.slot)
            if (willPromoteOther) {
                BvComponents.showToast(this, "已退出「$targetName」，已自动切换「$otherName」为主账号")
            } else {
                BvComponents.showToast(this, "已${if (target.expired) "移除" else "退出"}「$targetName」")
            }
        }
    }

    private fun createPill(text: String, bgColor: Int, textColor: Int, borderColor: Int?): TextView {
        return TextView(context).apply {
            this.text = text
            gravity = Gravity.CENTER
            setPadding(dp(6), 0, dp(6), 0)
            BvTheme.applyText(this, TextRole.Badge, ColorRole.TextPrimary)
            setTextColor(textColor)
            background = GradientDrawable().apply {
                cornerRadius = dp(BvTheme.Radius.BADGE.toInt()).toFloat()
                setColor(bgColor)
                if (borderColor != null) setStroke(onePx, borderColor)
            }
            layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, dp(20))
        }
    }

    private fun createActionButton(text: String, bgColor: Int, textColor: Int, borderColor: Int?, onClick: () -> Unit): TextView {
        return TextView(context).apply {
            this.text = text
            gravity = Gravity.CENTER
            isClickable = true
            isFocusable = true
            BvTheme.applyText(this, TextRole.Button, ColorRole.TextPrimary)
            setTextColor(textColor)
            background = GradientDrawable().apply {
                cornerRadius = dp(BvTheme.Radius.CONTROL.toInt()).toFloat()
                setColor(bgColor)
                if (borderColor != null) setStroke(onePx, borderColor)
            }
            setOnClickListener { onClick() }
        }
    }

    private fun updateResponsiveWidth(widthPx: Int) {
        if (widthPx <= 0) return
        val side = if (widthPx < dp(420)) dp(BvTheme.Layout.EDGE_COMPACT) else dp(BvTheme.Layout.EDGE_WIDE)
        headerHolder.root.setPadding(side, topInsetPx + dp(BvTheme.Space.S12), side, dp(BvTheme.Space.S8))
        scrollView.setPadding(side, dp(BvTheme.Space.S4), side, bottomInsetPx + dp(BvTheme.Space.S24))
        val targetW = minOf(dp(MAX_WIDTH_DP), (widthPx - side * 2).coerceAtLeast(dp(260)))
        (contentCol.layoutParams as? FrameLayout.LayoutParams)?.let { lp ->
            if (lp.width != targetW) {
                lp.width = targetW
                contentCol.layoutParams = lp
            }
        }
    }

    private fun applyTheme() {
        setBackgroundColor(
            if (BvBackgroundManager.hasWallpaper()) Color.TRANSPARENT
            else BvTheme.color(ColorRole.Background)
        )
        BvComponents.applySubpageHeaderTheme(headerHolder)
    }

    private fun dp(v: Int): Int = BvTheme.dp(v)
}
