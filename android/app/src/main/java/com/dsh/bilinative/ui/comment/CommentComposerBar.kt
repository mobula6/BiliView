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
import android.view.animation.PathInterpolator
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.PopupWindow
import android.widget.TextView
import androidx.core.graphics.ColorUtils
import com.dsh.bilinative.R
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.AccountsSnapshot
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.net.BvEndpoints
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvGlassView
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

    private val pillGlass = BvGlassView(
        context = context,
        radiusDp = BvTheme.Radius.DOCK,
        tintRole = ColorRole.ComposerGlassTint,
        opaqueFallbackRole = ColorRole.ControlFill,
        borderRole = ColorRole.ComposerGlassBorder,
        blurRadiusPx = 7,
    ).apply {
        setShadowEnabled(false)
        setShadowElevationDp(0f)
    }
    private val pillContent = LinearLayout(context)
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

    private val defaultHint = "发一条友善的评论"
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
    private var isReparenting = false
    private val composerId = System.identityHashCode(this)
    private val winLocTemp = IntArray(2)
    private val smoothEase = PathInterpolator(0.22f, 1f, 0.36f, 1f)
    var onInputActiveChanged: ((Boolean) -> Unit)? = null
    var onDraftChanged: ((Boolean) -> Unit)? = null
    var onSwipeCollapseRequested: (() -> Unit)? = null
    private var swipeDownRawX = 0f
    private var swipeDownRawY = 0f
    private var swipeTriggered = false
    private val swipeSlop = android.view.ViewConfiguration.get(context).scaledTouchSlop
    private val imeVisibilityListener = BvImeVisibilityBridge.Listener { visible ->
        if (!visible && !emojiOpen) {
            editText.clearFocus()
            if (editText.text?.toString().isNullOrBlank()) {
                clearReplyTarget()
            }
        }
        notifyInputActiveChanged()
    }
    private val imeHeightListener = BvImeVisibilityBridge.HeightListener { imeBottomPx ->
        updateImeTranslation(imeBottomPx)
    }

    init {
        orientation = VERTICAL
        clipChildren = false
        clipToPadding = false
        setBackgroundColor(Color.TRANSPARENT)
        descendantFocusability = ViewGroup.FOCUS_AFTER_DESCENDANTS

        pillContent.orientation = VERTICAL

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
        pillContent.addView(replyBanner, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        inputRow.apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = BvTheme.dp(48)
            setPadding(BvTheme.dp(10), BvTheme.dp(6), BvTheme.dp(8), BvTheme.dp(6))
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
            hint = defaultHint
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
            setHorizontallyScrolling(false)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            minHeight = BvTheme.dp(36)
            background = null
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(8), BvTheme.dp(6), BvTheme.dp(6), BvTheme.dp(6))
            BvTheme.applyText(this, TextRole.CommentInput, ColorRole.TextPrimary)
            setOnTouchListener { _, ev ->
                if (ev.actionMasked == android.view.MotionEvent.ACTION_DOWN) {
                    BvImeVisibilityBridge.setComposerFocused(composerId, true)
                }
                false
            }
            setOnClickListener {
                BvImeVisibilityBridge.setComposerFocused(composerId, true)
                if (emojiOpen) toggleEmojiPicker(false)
            }
            setOnFocusChangeListener { _, hasFocus ->
                if (isReparenting) return@setOnFocusChangeListener
                BvImeVisibilityBridge.setComposerFocused(composerId, hasFocus)
                if (hasFocus) {
                    updateImeTranslation(BvImeVisibilityBridge.currentImeHeightPx)
                    post {
                        requestRectangleOnScreen(Rect(0, 0, width, height), false)
                    }
                } else if (!emojiOpen && BvImeVisibilityBridge.currentImeHeightPx <= 0) {
                    updateImeTranslation(0)
                }
                notifyInputActiveChanged()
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
                    onDraftChanged?.invoke(!s.isNullOrBlank())
                }
            })
        }
        inputRow.addView(editText, LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))

        emojiBtn.apply {
            setImageResource(R.drawable.ic_mood_smile_24)
            scaleType = ImageView.ScaleType.FIT_CENTER
            setPadding(BvTheme.dp(4), BvTheme.dp(4), BvTheme.dp(4), BvTheme.dp(4))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { toggleEmojiPicker(!emojiOpen) }
        }
        inputRow.addView(emojiBtn, LayoutParams(BvTheme.dp(30), BvTheme.dp(30)).apply {
            marginStart = BvTheme.dp(4)
        })

        sendBtn.apply {
            text = "发送"
            gravity = Gravity.CENTER
            BvComponents.applyPressFeedback(this)
            setOnClickListener { submitComment() }
        }
        inputRow.addView(sendBtn, LayoutParams(BvTheme.dp(52), BvTheme.dp(34)).apply {
            marginStart = BvTheme.dp(6)
        })

        pillContent.addView(inputRow, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        pillGlass.addView(pillContent, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        addView(
            pillGlass,
            LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                marginStart = BvTheme.dp(14)
                marginEnd = BvTheme.dp(14)
                topMargin = BvTheme.dp(4)
                bottomMargin = BvTheme.dp(10)
            },
        )

        AccountSession.addSlotsListener(this)
        applyTheme()
        syncSlotUi(AccountSession.snapshot())
    }

    override fun onInterceptTouchEvent(ev: android.view.MotionEvent): Boolean {
        if (!isComposerActive() && onSwipeCollapseRequested != null) {
            when (ev.actionMasked) {
                android.view.MotionEvent.ACTION_DOWN -> {
                    swipeDownRawX = ev.rawX
                    swipeDownRawY = ev.rawY
                    swipeTriggered = false
                }
                android.view.MotionEvent.ACTION_MOVE -> {
                    val dx = ev.rawX - swipeDownRawX
                    val dy = ev.rawY - swipeDownRawY
                    if (!swipeTriggered && dx > swipeSlop && dx > kotlin.math.abs(dy) * 1.15f) {
                        swipeTriggered = true
                        onSwipeCollapseRequested?.invoke()
                        return true
                    }
                }
                android.view.MotionEvent.ACTION_UP, android.view.MotionEvent.ACTION_CANCEL -> {
                    swipeTriggered = false
                }
            }
        }
        return super.onInterceptTouchEvent(ev)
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
            addView(
                picker,
                LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                    topMargin = BvTheme.dp(4)
                },
            )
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

    fun isComposerActive(): Boolean = editText.hasFocus() || emojiOpen

    fun hasDraftText(): Boolean = !editText.text.isNullOrBlank()

    fun reparentPreservingFocus(newParent: ViewGroup, lp: ViewGroup.LayoutParams) {
        if (parent === newParent) {
            layoutParams = lp
            return
        }
        val hadFocus = editText.hasFocus()
        val selStart = editText.selectionStart
        val selEnd = editText.selectionEnd
        isReparenting = true
        try {
            (parent as? ViewGroup)?.removeView(this)
            newParent.addView(this, lp)
            if (hadFocus) {
                BvImeVisibilityBridge.setComposerFocused(composerId, true)
                editText.requestFocus()
                if (selStart >= 0 && selEnd >= selStart && selEnd <= editText.length()) {
                    editText.setSelection(selStart, selEnd)
                }
                val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
                imm?.showSoftInput(editText, InputMethodManager.SHOW_IMPLICIT)
            }
        } finally {
            isReparenting = false
        }
    }

    fun focusInputAndShowKeyboard() {
        BvImeVisibilityBridge.setComposerFocused(composerId, true)
        editText.requestFocus()
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
        imm?.showSoftInput(editText, InputMethodManager.SHOW_IMPLICIT)
        notifyInputActiveChanged()
    }

    private fun notifyInputActiveChanged() {
        onInputActiveChanged?.invoke(isComposerActive())
    }

    fun setReplyTarget(root: Long, parent: Long, replyToName: String) {
        targetRootRpid = root
        targetParentRpid = parent
        replyBanner.visibility = GONE
        editText.hint = if (replyToName.isNotBlank()) "回复 @$replyToName" else defaultHint
        BvImeVisibilityBridge.setComposerFocused(composerId, true)
        editText.requestFocus()
        if (!BvTheme.reduceMotion) {
            editText.animate().cancel()
            editText.alpha = 0.45f
            editText.animate().alpha(1f).setDuration(160L).setInterpolator(smoothEase).start()
            pillGlass.animate().cancel()
            pillGlass.scaleX = 0.985f
            pillGlass.scaleY = 0.985f
            pillGlass.animate().scaleX(1f).scaleY(1f).setDuration(180L).setInterpolator(smoothEase).start()
        }
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
        imm?.showSoftInput(editText, InputMethodManager.SHOW_IMPLICIT)
        notifyInputActiveChanged()
    }

    fun clearReplyTarget() {
        targetRootRpid = defaultRootRpid
        targetParentRpid = defaultParentRpid
        replyBanner.visibility = GONE
        editText.hint = defaultHint
        if (!editText.hasFocus()) {
            BvImeVisibilityBridge.setComposerFocused(composerId, false)
        }
        notifyInputActiveChanged()
    }

    private fun toggleEmojiPicker(show: Boolean) {
        emojiOpen = show
        val picker = if (show) ensureEmojiPicker() else emojiPicker
        if (picker != null) {
            picker.animate().cancel()
            if (show) {
                picker.visibility = VISIBLE
                if (!BvTheme.reduceMotion) {
                    picker.alpha = 0f
                    picker.translationY = BvTheme.dpF(36f)
                    picker.animate()
                        .alpha(1f)
                        .translationY(0f)
                        .setDuration(220L)
                        .setInterpolator(smoothEase)
                        .start()
                } else {
                    picker.alpha = 1f
                    picker.translationY = 0f
                }
            } else if (picker.visibility == VISIBLE) {
                if (!BvTheme.reduceMotion) {
                    picker.animate()
                        .alpha(0f)
                        .translationY(BvTheme.dpF(28f))
                        .setDuration(160L)
                        .setInterpolator(smoothEase)
                        .withEndAction {
                            if (!emojiOpen) {
                                picker.visibility = GONE
                                picker.alpha = 1f
                                picker.translationY = 0f
                            }
                        }
                        .start()
                } else {
                    picker.visibility = GONE
                    picker.alpha = 1f
                    picker.translationY = 0f
                }
            }
        }
        emojiBtn.setImageResource(if (show) R.drawable.ic_keyboard_24 else R.drawable.ic_mood_smile_24)
        BvComponents.tintIcon(emojiBtn, if (show) ColorRole.Accent else ColorRole.TextSecondary)
        if (show) {
            picker?.ensureLoaded()
            BvImeVisibilityBridge.setComposerFocused(composerId, editText.hasFocus())
            val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
            imm?.hideSoftInputFromWindow(editText.windowToken, 0)
        } else {
            BvImeVisibilityBridge.setComposerFocused(composerId, true)
            editText.requestFocus()
            val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
            imm?.showSoftInput(editText, InputMethodManager.SHOW_IMPLICIT)
        }
        notifyInputActiveChanged()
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

    fun dismissOverlays(clearEmptyReplyTarget: Boolean = true, forceClearReplyTarget: Boolean = false) {
        if (emojiOpen) {
            emojiOpen = false
            emojiPicker?.let { picker ->
                picker.animate().cancel()
                picker.visibility = GONE
                picker.alpha = 1f
                picker.translationY = 0f
            }
            emojiBtn.setImageResource(R.drawable.ic_mood_smile_24)
            BvComponents.tintIcon(emojiBtn, ColorRole.TextSecondary, darkOverride = darkGlassOverride)
        }
        editText.clearFocus()
        BvImeVisibilityBridge.setComposerFocused(composerId, false)
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
        imm?.hideSoftInputFromWindow(editText.windowToken, 0)
        if (forceClearReplyTarget || (clearEmptyReplyTarget && editText.text?.toString().isNullOrBlank())) {
            clearReplyTarget()
        }
        notifyInputActiveChanged()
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
            BvComponents.showToast(hostRootForToast, "当前发评账号已过期，请重新登录", isError = true)
            return
        }

        val root = if (targetRootRpid > 0L) targetRootRpid else defaultRootRpid
        val parent = if (targetParentRpid > 0L) targetParentRpid else defaultParentRpid
        val formBody = BiliCore.apiCommentReplyBodyForSlot(slot, oid, replyType, root, parent, message)
        if (formBody.isNullOrBlank()) {
            BvComponents.showToast(hostRootForToast, BiliCore.lastError().ifBlank { "发送失败" }, isError = true)
            return
        }

        sending = true
        sendBtn.alpha = 0.5f
        scope.launch {
            val resp = BvHttpClient.rawPostResponse(BvEndpoints.COMMENT_ADD, formBody, accountSlot = slot).getOrElse {
                sending = false
                sendBtn.alpha = 1f
                BvComponents.showToast(hostRootForToast, "发送失败：${it.message ?: "网络异常"}", isError = true)
                return@launch
            }
            sending = false
            sendBtn.alpha = 1f

            if (resp.code == 412) {
                // Keep draft intact and NEVER auto-switch account slots on risk control
                BvComponents.showToast(hostRootForToast, "触发风控限制 (HTTP 412)，草稿已保留", isError = true)
                return@launch
            }

            val result = BiliModels.parseCommentWriteResult(BiliCore.parseCommentWriteResult(resp.body, 1))
            if (result.riskControl) {
                BvComponents.showToast(hostRootForToast, result.message.ifBlank { "触发风控，请稍后重试" }, isError = true)
                return@launch
            }
            if (result.authExpired) {
                AccountSession.markSlotExpired(slot)
                BvComponents.showToast(hostRootForToast, "账号登录态已过期，请重登后重试", isError = true)
                return@launch
            }
            if (!result.ok) {
                BvComponents.showToast(hostRootForToast, result.message.ifBlank { "发送失败" }, isError = true)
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

    fun setBackdropSource(source: View?, useSolidBackdrop: Boolean) {
        pillGlass.customBackdropSource = source
        pillGlass.useSolidThemeBackdrop = useSolidBackdrop
        pillGlass.resetCaptureThrottle()
        pillGlass.invalidate()
    }

    fun setUseSolidBackdrop(useSolidBackdrop: Boolean) {
        pillGlass.useSolidThemeBackdrop = useSolidBackdrop
        pillGlass.resetCaptureThrottle()
        pillGlass.invalidate()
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
        val inactiveBg = ColorUtils.setAlphaComponent(themedColor(ColorRole.TextPrimary), 18)
        sendBtn.background = GradientDrawable().apply {
            setColor(if (hasText) themedColor(ColorRole.Accent) else inactiveBg)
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
        setBackgroundColor(Color.TRANSPARENT)
        if (darkGlassOverride) {
            pillGlass.enableLiveBlur = false
            pillGlass.drawGlassBackground = false
            pillGlass.setShadowEnabled(false)
            pillGlass.background = GradientDrawable().apply {
                cornerRadius = BvTheme.dpF(BvTheme.Radius.DOCK)
                setColor(themedColor(ColorRole.ControlFill))
                setStroke(1, themedColor(ColorRole.PlayerMenuBorder))
            }
        } else {
            pillGlass.background = null
            pillGlass.drawGlassBackground = true
            pillGlass.enableLiveBlur = true
            pillGlass.setShadowEnabled(false)
            pillGlass.setShadowElevationDp(0f)
            pillGlass.applyTheme()
        }
        BvTheme.applyText(replyBannerLabel, TextRole.Meta, ColorRole.AccentText)
        replyBannerLabel.setTextColor(themedColor(ColorRole.AccentText))
        replyClearBtn.colorFilter = android.graphics.PorterDuffColorFilter(themedColor(ColorRole.TextSecondary), android.graphics.PorterDuff.Mode.SRC_IN)
        BvTheme.applyText(editText, TextRole.CommentInput, ColorRole.TextPrimary)
        editText.setTextColor(themedColor(ColorRole.TextPrimary))
        if (compactWidthMode) editText.textSize = 13f
        editText.setHintTextColor(ColorUtils.setAlphaComponent(themedColor(ColorRole.TextPrimary), 140))
        editText.background = null
        updateSendButtonStyle()
        emojiBtn.setImageResource(if (emojiOpen) R.drawable.ic_keyboard_24 else R.drawable.ic_mood_smile_24)
        emojiBtn.colorFilter = android.graphics.PorterDuffColorFilter(
            themedColor(if (emojiOpen) ColorRole.Accent else ColorRole.TextSecondary),
            android.graphics.PorterDuff.Mode.SRC_IN,
        )
        emojiPicker?.applyTheme()
        syncSlotUi(AccountSession.snapshot())
    }

    private fun updateImeTranslation(imeBottomPx: Int) {
        if (!isAttachedToWindow || !isShown || height <= 0) {
            if (translationY != 0f) translationY = 0f
            return
        }
        if (!editText.hasFocus() && translationY >= -0.5f) {
            if (translationY != 0f) translationY = 0f
            return
        }
        val safeIme = imeBottomPx.coerceAtLeast(0)
        if (safeIme <= 0) {
            if (translationY != 0f) {
                translationY = 0f
                pillGlass.invalidate()
            }
            return
        }
        val rootH = rootView.height
        if (rootH <= 0) return
        getLocationInWindow(winLocTemp)
        val baseBottomY = (winLocTemp[1] - translationY) + height
        val imeTopY = (rootH - safeIme).toFloat()
        val desiredTy = if (baseBottomY > imeTopY) -(baseBottomY - imeTopY) else 0f
        if (kotlin.math.abs(translationY - desiredTy) > 0.5f) {
            translationY = desiredTy
            pillGlass.invalidate()
        }
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        BvImeVisibilityBridge.addListener(imeVisibilityListener)
        BvImeVisibilityBridge.addHeightListener(imeHeightListener)
        BvImeVisibilityBridge.setComposerFocused(composerId, editText.hasFocus())
        updateImeTranslation(BvImeVisibilityBridge.currentImeHeightPx)
    }

    override fun onDetachedFromWindow() {
        BvImeVisibilityBridge.removeListener(imeVisibilityListener)
        BvImeVisibilityBridge.removeHeightListener(imeHeightListener)
        BvImeVisibilityBridge.setComposerFocused(composerId, false)
        translationY = 0f
        super.onDetachedFromWindow()
        AccountSession.removeSlotsListener(this)
        scope.cancel()
    }
}
