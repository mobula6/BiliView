package com.dsh.bilinative.ui.comment

import android.content.Context
import android.graphics.Color
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.text.Editable
import android.text.InputType
import android.text.TextUtils
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.PopupWindow
import android.widget.TextView
import com.dsh.bilinative.R
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.AccountsSnapshot
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.net.BvEndpoints
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.account.QrLoginDialog
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.BvImeVisibilityBridge
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * Permanent bottom comment composer bar matching iOS 0.9.44+ dual-card switcher:
 * - Left circular avatar switches active comment slot without interrupting playback or draft.
 * - Strictly preserves draft & never auto-switches slot on HTTP 412 or -101 auth expiry.
 * - Includes expandable official EmojiPickerView.
 */
class CommentComposerBar(
    context: Context,
    private val hostRootForToast: ViewGroup,
    private val onCommentSent: () -> Unit,
) : LinearLayout(context), AccountSession.SlotsListener {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private val topDivider = View(context)
    private val replyBanner = LinearLayout(context)
    private val replyBannerLabel = TextView(context)
    private val replyClearBtn = ImageView(context)
    private val inputRow = LinearLayout(context)
    private val avatarSlotBtn = FrameLayout(context)
    private val avatarImage = ImageView(context)
    private val avatarRing = View(context)
    private val editText = EditText(context)
    private val emojiBtn = ImageView(context)
    private val sendBtn = TextView(context)
    private var emojiPicker: EmojiPickerView? = null

    private var oid: Long = 0L
    private var replyType: Int = 1
    private var targetRootRpid: Long = 0L
    private var targetParentRpid: Long = 0L
    private var defaultRootRpid: Long = 0L
    private var defaultParentRpid: Long = 0L
    private var activeCommentSlot: Int = AccountSession.snapshot().defaultCommentSlot
    private var sending = false
    private var emojiOpen = false
    private var darkGlassOverride = false
    private var multilineMode = false
    private var compactWidthMode = false
    private val imeVisibilityListener = BvImeVisibilityBridge.Listener { visible ->
        if (!visible && !emojiOpen && editText.text?.toString().isNullOrBlank()) {
            clearReplyTarget()
            editText.clearFocus()
        }
    }

    init {
        orientation = VERTICAL
        descendantFocusability = ViewGroup.FOCUS_AFTER_DESCENDANTS

        addView(topDivider, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 1))

        replyBanner.apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            visibility = GONE
            setPadding(BvTheme.dp(14), BvTheme.dp(6), BvTheme.dp(12), BvTheme.dp(2))
        }
        replyBanner.addView(replyBannerLabel, LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        replyClearBtn.apply {
            setImageResource(R.drawable.ic_close_16)
            scaleType = ImageView.ScaleType.FIT_CENTER
            setPadding(BvTheme.dp(4), BvTheme.dp(4), BvTheme.dp(4), BvTheme.dp(4))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { clearReplyTarget() }
        }
        replyBanner.addView(replyClearBtn, LayoutParams(BvTheme.dp(24), BvTheme.dp(24)))
        addView(replyBanner, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        inputRow.apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(12), BvTheme.dp(6), BvTheme.dp(12), BvTheme.dp(8))
        }

        avatarSlotBtn.apply {
            visibility = GONE
            BvComponents.applyPressFeedback(this)
            setOnClickListener { showAccountSwitcherPopover() }
        }
        avatarImage.scaleType = ImageView.ScaleType.CENTER_CROP
        avatarSlotBtn.addView(avatarImage, FrameLayout.LayoutParams(BvTheme.dp(26), BvTheme.dp(26), Gravity.CENTER))
        avatarSlotBtn.addView(avatarRing, FrameLayout.LayoutParams(BvTheme.dp(26), BvTheme.dp(26), Gravity.CENTER))
        inputRow.addView(avatarSlotBtn, LayoutParams(BvTheme.dp(28), BvTheme.dp(28)).apply {
            marginEnd = BvTheme.dp(6)
        })

        editText.apply {
            hint = "发一条友善的评论"
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
            setHorizontallyScrolling(false)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            minHeight = BvTheme.dp(34)
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(12), BvTheme.dp(6), BvTheme.dp(12), BvTheme.dp(6))
            BvTheme.applyText(this, TextRole.CommentInput, ColorRole.TextPrimary)
            setOnClickListener {
                if (emojiOpen) toggleEmojiPicker(false)
            }
            setOnFocusChangeListener { _, hasFocus ->
                if (hasFocus) {
                    post {
                        requestRectangleOnScreen(Rect(0, 0, width, height), false)
                    }
                }
            }
            addTextChangedListener(object : TextWatcher {
                override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
                override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
                override fun afterTextChanged(s: Editable?) {
                    val hasAny = !s.isNullOrEmpty()
                    if (hasAny != multilineMode) {
                        multilineMode = hasAny
                        maxLines = if (hasAny) 4 else 1
                        ellipsize = if (hasAny) null else TextUtils.TruncateAt.END
                    }
                    updateSendButtonStyle()
                }
            })
        }
        inputRow.addView(editText, LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))

        emojiBtn.apply {
            setImageResource(R.drawable.ic_mood_smile_24)
            scaleType = ImageView.ScaleType.FIT_CENTER
            setPadding(BvTheme.dp(3), BvTheme.dp(3), BvTheme.dp(3), BvTheme.dp(3))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { toggleEmojiPicker(!emojiOpen) }
        }
        inputRow.addView(emojiBtn, LayoutParams(BvTheme.dp(28), BvTheme.dp(28)).apply {
            marginStart = BvTheme.dp(6)
        })

        sendBtn.apply {
            text = "发送"
            gravity = Gravity.CENTER
            BvComponents.applyPressFeedback(this)
            setOnClickListener { submitComment() }
        }
        inputRow.addView(sendBtn, LayoutParams(BvTheme.dp(50), BvTheme.dp(34)).apply {
            marginStart = BvTheme.dp(6)
        })

        addView(inputRow, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        AccountSession.addSlotsListener(this)
        applyTheme()
        syncSlotUi(AccountSession.snapshot())
    }

    private fun ensureEmojiPicker(): EmojiPickerView {
        return emojiPicker ?: EmojiPickerView(
            context = context,
            onPickEmote = { emoteToken ->
                val pos = editText.selectionStart.coerceAtLeast(0)
                editText.text.insert(pos, emoteToken)
            },
            onBackspace = { performSmartBackspace() },
        ).also { picker ->
            picker.visibility = GONE
            addView(picker, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            emojiPicker = picker
        }
    }

    fun bindTarget(oid: Long, replyType: Int, defaultRoot: Long = 0L, defaultParent: Long = 0L) {
        this.oid = oid
        this.replyType = replyType
        this.defaultRootRpid = defaultRoot
        this.defaultParentRpid = defaultParent
        if (targetRootRpid == 0L) {
            this.targetRootRpid = defaultRoot
            this.targetParentRpid = defaultParent
        }
    }

    fun setReplyTarget(root: Long, parent: Long, replyToName: String) {
        targetRootRpid = root
        targetParentRpid = parent
        replyBanner.visibility = VISIBLE
        replyBannerLabel.text = "回复 @$replyToName"
        editText.requestFocus()
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
        imm?.showSoftInput(editText, InputMethodManager.SHOW_IMPLICIT)
    }

    fun clearReplyTarget() {
        targetRootRpid = defaultRootRpid
        targetParentRpid = defaultParentRpid
        replyBanner.visibility = GONE
    }

    private fun toggleEmojiPicker(show: Boolean) {
        emojiOpen = show
        val picker = if (show) ensureEmojiPicker() else emojiPicker
        picker?.visibility = if (show) VISIBLE else GONE
        emojiBtn.setImageResource(if (show) R.drawable.ic_keyboard_24 else R.drawable.ic_mood_smile_24)
        BvComponents.tintIcon(emojiBtn, if (show) ColorRole.Accent else ColorRole.TextSecondary)
        if (show) {
            picker?.ensureLoaded()
            val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
            imm?.hideSoftInputFromWindow(editText.windowToken, 0)
        } else {
            editText.requestFocus()
            val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
            imm?.showSoftInput(editText, InputMethodManager.SHOW_IMPLICIT)
        }
    }

    private fun performSmartBackspace() {
        val editable = editText.text ?: return
        val end = editText.selectionEnd.coerceIn(0, editable.length)
        val start = editText.selectionStart.coerceIn(0, end)
        if (start != end) {
            editable.delete(start, end)
            return
        }
        if (end <= 0) return
        if (editable[end - 1] == ']') {
            val openIdx = editable.lastIndexOf('[', end - 1)
            if (openIdx >= 0 && end - openIdx <= 18 && !editable.substring(openIdx + 1, end - 1).contains(']')) {
                editable.delete(openIdx, end)
                return
            }
        }
        val cpCount = Character.charCount(Character.codePointBefore(editable, end))
        editable.delete((end - cpCount).coerceAtLeast(0), end)
    }

    private fun showAccountSwitcherPopover() {
        val snap = AccountSession.snapshot()
        if (snap.slots.none { it.loggedIn }) {
            QrLoginDialog(context, 0).show()
            return
        }
        CommentAccountPopoverView.present(
            context = context,
            anchor = avatarSlotBtn,
            selectedSlot = activeCommentSlot,
            onSelectSlot = { slotIdx ->
                activeCommentSlot = slotIdx
                syncSlotUi(AccountSession.snapshot())
            },
            onAddAccountSlot = { slotIdx ->
                QrLoginDialog(context, slotIdx).show()
            },
        )
    }

    fun dismissOverlays(clearEmptyReplyTarget: Boolean = true) {
        if (emojiOpen) {
            emojiOpen = false
            emojiPicker?.visibility = GONE
            emojiBtn.setImageResource(R.drawable.ic_mood_smile_24)
            BvComponents.tintIcon(emojiBtn, ColorRole.TextSecondary, darkOverride = darkGlassOverride)
        }
        editText.clearFocus()
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
        imm?.hideSoftInputFromWindow(editText.windowToken, 0)
        if (clearEmptyReplyTarget && editText.text?.toString().isNullOrBlank()) {
            clearReplyTarget()
        }
    }

    private fun submitComment() {
        if (sending || oid <= 0L) return
        val message = editText.text?.toString()?.trim().orEmpty()
        if (message.isBlank()) {
            BvComponents.showToast(hostRootForToast, "请输入评论内容")
            return
        }

        val snap = AccountSession.snapshot()
        val chosen = snap.slot(activeCommentSlot)?.takeIf { it.loggedIn } ?: snap.slots.firstOrNull { it.loggedIn }
        if (chosen == null) {
            QrLoginDialog(context, 0).show()
            return
        }
        val slot = chosen.slot
        if (chosen.expired) {
            BvComponents.showToast(hostRootForToast, "当前发评账号已过期，请重新登录")
            return
        }

        val root = if (targetRootRpid > 0L) targetRootRpid else defaultRootRpid
        val parent = if (targetParentRpid > 0L) targetParentRpid else defaultParentRpid
        val formBody = BiliCore.apiCommentReplyBodyForSlot(slot, oid, replyType, root, parent, message)
        if (formBody.isNullOrBlank()) {
            BvComponents.showToast(hostRootForToast, BiliCore.lastError().ifBlank { "发送失败" })
            return
        }

        sending = true
        sendBtn.alpha = 0.5f
        scope.launch {
            val resp = BvHttpClient.rawPostResponse(BvEndpoints.COMMENT_ADD, formBody, accountSlot = slot).getOrElse {
                sending = false
                sendBtn.alpha = 1f
                BvComponents.showToast(hostRootForToast, "发送失败：${it.message ?: "网络异常"}")
                return@launch
            }
            sending = false
            sendBtn.alpha = 1f

            if (resp.code == 412) {
                // Keep draft intact and NEVER auto-switch account slots on risk control
                BvComponents.showToast(hostRootForToast, "触发风控限制 (HTTP 412)，草稿已保留")
                return@launch
            }

            val result = BiliModels.parseCommentWriteResult(BiliCore.parseCommentWriteResult(resp.body, 1))
            if (result.riskControl) {
                BvComponents.showToast(hostRootForToast, result.message.ifBlank { "触发风控，请稍后重试" })
                return@launch
            }
            if (result.authExpired) {
                AccountSession.markSlotExpired(slot)
                BvComponents.showToast(hostRootForToast, "账号登录态已过期，请重登后重试")
                return@launch
            }
            if (!result.ok) {
                BvComponents.showToast(hostRootForToast, result.message.ifBlank { "发送失败" })
                return@launch
            }

            editText.setText("")
            clearReplyTarget()
            toggleEmojiPicker(false)
            // Restore default comment slot after single temporary override (AGENTS.md dual-account parity)
            val snapAfter = AccountSession.snapshot()
            activeCommentSlot = snapAfter.defaultCommentSlot
            syncSlotUi(snapAfter)
            val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
            imm?.hideSoftInputFromWindow(editText.windowToken, 0)
            BvComponents.showToast(hostRootForToast, "评论已发送")
            onCommentSent()
        }
    }

    override fun onAccountSlotsChanged(snapshot: AccountsSnapshot) {
        syncSlotUi(snapshot)
    }

    private fun syncSlotUi(snap: AccountsSnapshot) {
        val current = snap.slot(activeCommentSlot)
        val chosen = if (current != null && current.loggedIn) current else snap.slot(snap.defaultCommentSlot)?.takeIf { it.loggedIn } ?: snap.slots.firstOrNull { it.loggedIn }
        if (chosen != null) {
            activeCommentSlot = chosen.slot
            avatarSlotBtn.visibility = VISIBLE
            if (chosen.face.isNotBlank()) {
                BvImageLoader.loadAvatar(avatarImage, chosen.face)
            } else {
                avatarImage.setImageDrawable(null)
            }
            val ringStrokePx = if (chosen.slot == 1 || chosen.expired) BvTheme.dp(2) else 1
            val ringRole = when {
                chosen.expired -> ColorRole.Danger
                chosen.slot == 1 -> ColorRole.Accent
                else -> ColorRole.CardBorder
            }
            avatarRing.background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.TRANSPARENT)
                setStroke(ringStrokePx, BvTheme.color(ringRole))
            }
        } else {
            avatarImage.setImageDrawable(null)
            avatarSlotBtn.visibility = GONE
        }
    }

    fun setDarkGlassOverride(enabled: Boolean) {
        if (darkGlassOverride == enabled) return
        darkGlassOverride = enabled
        applyTheme()
    }

    private fun themedColor(role: ColorRole): Int =
        if (darkGlassOverride) BvTheme.color(role, dark = true) else BvTheme.color(role)

    private fun updateSendButtonStyle() {
        val hasText = !editText.text?.toString()?.trim().isNullOrEmpty()
        BvTheme.applyText(sendBtn, TextRole.Button, if (hasText) ColorRole.OnAccent else ColorRole.TextSecondary)
        sendBtn.setTextColor(themedColor(if (hasText) ColorRole.OnAccent else ColorRole.TextSecondary))
        if (compactWidthMode) sendBtn.textSize = 13f
        sendBtn.background = GradientDrawable().apply {
            setColor(themedColor(if (hasText) ColorRole.Accent else ColorRole.ControlFill))
            cornerRadius = BvTheme.dpF(17f)
        }
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w > 0 && w != oldw) {
            val wantCompact = w < BvTheme.dp(360)
            if (wantCompact != compactWidthMode) {
                compactWidthMode = wantCompact
                post {
                    if (isAttachedToWindow) {
                        BvTheme.applyText(editText, TextRole.CommentInput, ColorRole.TextPrimary)
                        editText.setTextColor(themedColor(ColorRole.TextPrimary))
                        if (compactWidthMode) editText.textSize = 13f
                        updateSendButtonStyle()
                    }
                }
            }
        }
    }

    fun applyTheme() {
        setBackgroundColor(
            if (darkGlassOverride) Color.TRANSPARENT else BvTheme.color(ColorRole.BackgroundElevated),
        )
        topDivider.setBackgroundColor(themedColor(ColorRole.Separator))
        BvTheme.applyText(replyBannerLabel, TextRole.Meta, ColorRole.AccentText)
        replyBannerLabel.setTextColor(themedColor(ColorRole.AccentText))
        replyClearBtn.colorFilter = android.graphics.PorterDuffColorFilter(themedColor(ColorRole.TextSecondary), android.graphics.PorterDuff.Mode.SRC_IN)
        BvTheme.applyText(editText, TextRole.CommentInput, ColorRole.TextPrimary)
        editText.setTextColor(themedColor(ColorRole.TextPrimary))
        if (compactWidthMode) editText.textSize = 13f
        editText.setHintTextColor(themedColor(ColorRole.TextTertiary))
        editText.background = GradientDrawable().apply {
            cornerRadius = BvTheme.dpF(17f)
            setColor(themedColor(ColorRole.ControlFill))
            setStroke(1, themedColor(ColorRole.CardBorder))
        }
        updateSendButtonStyle()
        emojiBtn.setImageResource(if (emojiOpen) R.drawable.ic_keyboard_24 else R.drawable.ic_mood_smile_24)
        emojiBtn.colorFilter = android.graphics.PorterDuffColorFilter(
            themedColor(if (emojiOpen) ColorRole.Accent else ColorRole.TextSecondary),
            android.graphics.PorterDuff.Mode.SRC_IN,
        )
        emojiPicker?.applyTheme()
        syncSlotUi(AccountSession.snapshot())
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        BvImeVisibilityBridge.addListener(imeVisibilityListener)
    }

    override fun onDetachedFromWindow() {
        BvImeVisibilityBridge.removeListener(imeVisibilityListener)
        super.onDetachedFromWindow()
        AccountSession.removeSlotsListener(this)
        scope.cancel()
    }
}
