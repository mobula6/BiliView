package com.dsh.bilinative.ui.detail

import android.content.Context
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import com.dsh.bilinative.ui.common.BvLoadingSpinnerView
import android.widget.TextView
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.dsh.bilinative.R
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.FavFolder
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.BvOverlayBackBridge
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * Multi-select favourite folder drawer matching iOS BNInteractionSheet fav flow.
 */
class FavFolderSheet(
    context: Context,
    private val aid: Long,
    private val embeddedInColumn: Boolean = false,
    private val onConfirmDelta: (addIdsCsv: String, delIdsCsv: String, anySelected: Boolean) -> Unit,
    private val onDismiss: () -> Unit,
) : FrameLayout(context) {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val backdrop = View(context)
    private val sheetCard = LinearLayout(context)
    private val recycler = RecyclerView(context)
    private val spinner = BvLoadingSpinnerView(context)
    private val emptyHint = TextView(context)
    private val confirmBtn = TextView(context)

    private val folders = ArrayList<FavFolder>()
    private val initialSelected = HashSet<Long>()
    private val currentSelected = HashSet<Long>()
    private val adapter = FolderAdapter()
    private var prevBackHandler: (() -> Boolean)? = null
    private var dismissing = false

    init {
        isClickable = true
        backdrop.apply {
            setBackgroundColor(BvTheme.color(ColorRole.Overlay))
            visibility = if (embeddedInColumn) GONE else VISIBLE
            if (!embeddedInColumn && !BvTheme.reduceMotion) {
                alpha = 0f
                animate().alpha(1f).setDuration(BvTheme.Motion.RELEASE_MS).start()
            }
            setOnClickListener { dismiss() }
        }
        addView(backdrop, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        sheetCard.apply {
            orientation = LinearLayout.VERTICAL
            if (embeddedInColumn) {
                setPadding(0, 0, 0, BvTheme.dp(18))
                setBackgroundColor(BvTheme.color(ColorRole.Surface))
            } else {
                setPadding(BvTheme.dp(18), BvTheme.dp(16), BvTheme.dp(18), BvTheme.dp(18))
                background = BvComponents.roundedBg(ColorRole.Surface, BvTheme.Radius.PANEL, ColorRole.CardBorder)
            }
            isClickable = true
        }

        val headerRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            if (embeddedInColumn) {
                setPadding(BvTheme.dp(18), 0, BvTheme.dp(8), 0)
            }
        }
        val title = TextView(context).apply {
            text = "添加到收藏夹"
            BvTheme.applyText(this, TextRole.SectionTitle, ColorRole.TextPrimary)
        }
        headerRow.addView(title, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        val closeBtn = BvComponents.createIconView(context, R.drawable.ic_close_16, 20, ColorRole.TextSecondary).apply {
            setPadding(BvTheme.dp(10), BvTheme.dp(10), BvTheme.dp(10), BvTheme.dp(10))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { dismiss() }
        }
        headerRow.addView(closeBtn, LinearLayout.LayoutParams(BvTheme.dp(44), BvTheme.dp(44)))
        sheetCard.addView(
            headerRow,
            LinearLayout.LayoutParams(
                LayoutParams.MATCH_PARENT,
                if (embeddedInColumn) BvTheme.dp(52) else ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply {
                if (!embeddedInColumn) bottomMargin = BvTheme.dp(10)
            },
        )
        if (embeddedInColumn) {
            val topSep = View(context).apply { setBackgroundColor(BvTheme.color(ColorRole.Separator)) }
            sheetCard.addView(topSep, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 1))
        }

        val listBox = FrameLayout(context)
        recycler.apply {
            layoutManager = LinearLayoutManager(context)
            adapter = this@FavFolderSheet.adapter
            isVerticalScrollBarEnabled = false
            if (embeddedInColumn) {
                setPadding(BvTheme.dp(14), BvTheme.dp(8), BvTheme.dp(14), BvTheme.dp(8))
                clipToPadding = false
            }
        }
        listBox.addView(recycler, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        listBox.addView(spinner, LayoutParams(BvTheme.dp(28), BvTheme.dp(28), Gravity.CENTER))
        emptyHint.apply {
            gravity = Gravity.CENTER
            visibility = GONE
            BvTheme.applyText(this, TextRole.Body, ColorRole.TextSecondary)
        }
        listBox.addView(emptyHint, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        if (embeddedInColumn) {
            sheetCard.addView(listBox, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        } else {
            sheetCard.addView(listBox, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(260)))
        }

        confirmBtn.apply {
            text = "确定"
            gravity = Gravity.CENTER
            setPadding(0, BvTheme.dp(11), 0, BvTheme.dp(11))
            BvTheme.applyText(this, TextRole.Button, ColorRole.OnAccent)
            background = BvComponents.roundedBg(ColorRole.Accent, BvTheme.Radius.CONTROL)
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                val addIds = currentSelected.filter { !initialSelected.contains(it) }.joinToString(",")
                val delIds = initialSelected.filter { !currentSelected.contains(it) }.joinToString(",")
                if (addIds.isNotEmpty() || delIds.isNotEmpty()) {
                    onConfirmDelta(addIds, delIds, currentSelected.isNotEmpty())
                }
                dismiss()
            }
        }
        sheetCard.addView(confirmBtn, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
            topMargin = BvTheme.dp(12)
            if (embeddedInColumn) {
                marginStart = BvTheme.dp(18)
                marginEnd = BvTheme.dp(18)
            }
        })

        if (embeddedInColumn) {
            addView(sheetCard, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            sheetCard.translationX = BvTheme.dpF(180f)
            sheetCard.animate().translationX(0f).setDuration(BvTheme.Motion.PANEL_MS).start()
        } else {
            addView(sheetCard, LayoutParams(LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply {
                marginStart = BvTheme.dp(12)
                marginEnd = BvTheme.dp(12)
                bottomMargin = BvTheme.dp(14)
            })
            addOnLayoutChangeListener { _, left, _, right, _, _, _, _, _ ->
                val avail = (right - left) - BvTheme.dp(24)
                if (avail > 0) {
                    val capW = BvTheme.dp(380).coerceAtMost(avail)
                    val lp = sheetCard.layoutParams as? LayoutParams
                    if (lp != null && lp.width != capW) {
                        lp.width = capW
                        sheetCard.layoutParams = lp
                    }
                }
            }
            sheetCard.translationY = BvTheme.dpF(180f)
            sheetCard.animate().translationY(0f).setDuration(BvTheme.Motion.PANEL_MS).start()
        }
        loadFolders()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        val old = BvOverlayBackBridge.dismissHandler
        if (old != null && prevBackHandler == null) {
            prevBackHandler = old
        }
        BvOverlayBackBridge.dismissHandler = {
            dismiss()
            true
        }
    }

    override fun onDetachedFromWindow() {
        BvOverlayBackBridge.dismissHandler = prevBackHandler
        prevBackHandler = null
        super.onDetachedFromWindow()
    }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        if (ev.actionMasked == MotionEvent.ACTION_DOWN) {
            parent?.requestDisallowInterceptTouchEvent(true)
        }
        return super.dispatchTouchEvent(ev)
    }

    private fun loadFolders() {
        scope.launch {
            spinner.visibility = GONE
            emptyHint.visibility = GONE
            val mid = AccountSession.mainMid()
            if (mid <= 0L) {
                spinner.visibility = GONE
                emptyHint.text = "请先登录后使用收藏夹"
                emptyHint.visibility = VISIBLE
                return@launch
            }
            val url = BiliCore.apiFavFoldersForUrl(mid, aid) ?: run {
                spinner.visibility = GONE
                emptyHint.text = "收藏夹地址构建失败"
                emptyHint.visibility = VISIBLE
                return@launch
            }
            val body = BvHttpClient.rawGet(url).getOrElse {
                spinner.visibility = GONE
                emptyHint.text = "加载失败：${it.message}"
                emptyHint.visibility = VISIBLE
                return@launch
            }
            spinner.visibility = GONE
            val parsed = BiliModels.parseFavFolders(BiliCore.contentFavFoldersJson(body))
            folders.clear()
            folders.addAll(parsed)
            initialSelected.clear()
            currentSelected.clear()
            for (f in parsed) {
                if (f.selected) {
                    initialSelected.add(f.id)
                    currentSelected.add(f.id)
                }
            }
            if (folders.isEmpty()) {
                emptyHint.text = "暂无收藏夹"
                emptyHint.visibility = VISIBLE
            }
            adapter.notifyDataSetChanged()
        }
    }

    fun dismiss() {
        if (dismissing) return
        dismissing = true
        scope.cancel()
        backdrop.animate().setListener(null).cancel()
        sheetCard.animate().setListener(null).cancel()
        if (BvTheme.reduceMotion || !isAttachedToWindow) {
            onDismiss()
            return
        }
        if (!embeddedInColumn) {
            backdrop.animate().alpha(0f).setDuration(BvTheme.Motion.RELEASE_MS).start()
        }
        val anim = sheetCard.animate()
            .alpha(0f)
            .setDuration(BvTheme.Motion.RELEASE_MS)
        if (embeddedInColumn) {
            anim.translationX(BvTheme.dpF(200f))
        } else {
            anim.translationY(BvTheme.dpF(180f))
        }
        anim.withEndAction { onDismiss() }.start()
    }

    private inner class FolderAdapter : RecyclerView.Adapter<FolderHolder>() {
        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): FolderHolder {
            val row = LinearLayout(parent.context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                minimumHeight = BvTheme.dp(48)
                setPadding(BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8))
                layoutParams = RecyclerView.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                BvComponents.applyPressFeedback(this)
            }
            val check = ImageView(parent.context).apply {
                scaleType = ImageView.ScaleType.FIT_CENTER
            }
            row.addView(check, LinearLayout.LayoutParams(BvTheme.dp(20), BvTheme.dp(20)).apply {
                marginEnd = BvTheme.dp(12)
            })
            val name = TextView(parent.context)
            row.addView(name, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            val count = TextView(parent.context)
            row.addView(count)
            return FolderHolder(row, check, name, count)
        }

        override fun getItemCount(): Int = folders.size

        override fun onBindViewHolder(holder: FolderHolder, position: Int) {
            val f = folders[position]
            val checked = currentSelected.contains(f.id)
            holder.check.setImageResource(if (checked) R.drawable.ic_check_filled_20 else R.drawable.ic_check_20)
            BvComponents.tintIcon(holder.check, if (checked) ColorRole.Accent else ColorRole.TextTertiary)
            holder.name.text = f.title
            BvTheme.applyText(holder.name, TextRole.Body, ColorRole.TextPrimary)
            holder.count.text = "${f.mediaCount}个内容"
            BvTheme.applyText(holder.count, TextRole.Meta, ColorRole.TextSecondary)
            holder.itemView.setOnClickListener {
                if (currentSelected.contains(f.id)) currentSelected.remove(f.id) else currentSelected.add(f.id)
                notifyItemChanged(holder.bindingAdapterPosition)
            }
        }
    }

    private class FolderHolder(
        root: View,
        val check: ImageView,
        val name: TextView,
        val count: TextView,
    ) : RecyclerView.ViewHolder(root)
}
