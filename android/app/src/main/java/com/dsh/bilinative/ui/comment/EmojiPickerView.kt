package com.dsh.bilinative.ui.comment

import android.content.Context
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import com.dsh.bilinative.ui.common.BvLoadingSpinnerView
import android.widget.TextView
import androidx.recyclerview.widget.GridLayoutManager
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.dsh.bilinative.R
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.EmoteItem
import com.dsh.bilinative.core.EmotePackage
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvComponents
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * Official Bilibili emote package drawer with image + kaomoji grid.
 */
class EmojiPickerView(
    context: Context,
    private val onPickEmote: (String) -> Unit,
    private val onBackspace: (() -> Unit)? = null,
) : LinearLayout(context) {

    companion object {
        private var cachedPackages: List<EmotePackage> = emptyList()
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val divider = View(context)
    private val gridBox = FrameLayout(context)
    private val gridRecycler = RecyclerView(context)
    private val spinner = BvLoadingSpinnerView(context)
    private val bottomBar = LinearLayout(context)
    private val tabRecycler = RecyclerView(context)
    private val backspaceBtn = FrameLayout(context)
    private val backspaceIcon = BvComponents.createIconView(context, R.drawable.ic_backspace_20, 20, ColorRole.TextPrimary)

    private var packages: List<EmotePackage> = emptyList()
    private var selectedPkgIndex = 0
    private val gridAdapter = EmoteGridAdapter()
    private val tabAdapter = PackageTabAdapter()

    init {
        orientation = VERTICAL
        divider.visibility = GONE
        addView(divider, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 1))

        gridRecycler.apply {
            layoutManager = GridLayoutManager(context, 5)
            adapter = gridAdapter
            setPadding(BvTheme.dp(10), BvTheme.dp(8), BvTheme.dp(10), BvTheme.dp(8))
            clipToPadding = false
        }
        gridBox.addView(gridRecycler, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        gridBox.addView(spinner, FrameLayout.LayoutParams(BvTheme.dp(24), BvTheme.dp(24), Gravity.CENTER))
        addView(gridBox, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, BvTheme.dp(186)))

        bottomBar.apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(BvTheme.dp(8), BvTheme.dp(4), BvTheme.dp(10), BvTheme.dp(6))
        }
        tabRecycler.apply {
            layoutManager = LinearLayoutManager(context, LinearLayoutManager.HORIZONTAL, false)
            adapter = tabAdapter
            clipToPadding = false
        }
        bottomBar.addView(tabRecycler, LayoutParams(0, LayoutParams.MATCH_PARENT, 1f))

        backspaceBtn.apply {
            visibility = if (onBackspace != null) VISIBLE else GONE
            BvComponents.applyPressFeedback(this)
            setOnClickListener { onBackspace?.invoke() }
        }
        backspaceBtn.addView(backspaceIcon, FrameLayout.LayoutParams(BvTheme.dp(20), BvTheme.dp(20), Gravity.CENTER))
        bottomBar.addView(backspaceBtn, LayoutParams(BvTheme.dp(44), BvTheme.dp(32)).apply {
            marginStart = BvTheme.dp(8)
        })
        addView(bottomBar, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, BvTheme.dp(42)))

        applyTheme()
        loadIfNeeded()
    }

    fun ensureLoaded() {
        loadIfNeeded()
    }

    fun applyTheme() {
        val r = BvTheme.dpF(18f)
        background = GradientDrawable().apply {
            cornerRadii = floatArrayOf(r, r, r, r, 0f, 0f, 0f, 0f)
            setColor(BvTheme.color(ColorRole.BackgroundElevated))
        }
        divider.visibility = GONE
        backspaceBtn.background = BvComponents.roundedBg(ColorRole.ControlFill, BvTheme.Radius.CONTROL)
        BvComponents.tintIcon(backspaceIcon, ColorRole.TextPrimary)
        tabAdapter.notifyDataSetChanged()
        gridAdapter.notifyDataSetChanged()
    }

    private fun loadIfNeeded() {
        if (packages.isNotEmpty()) return
        if (cachedPackages.isNotEmpty()) {
            packages = cachedPackages
            spinner.visibility = GONE
            tabAdapter.notifyDataSetChanged()
            gridAdapter.notifyDataSetChanged()
            return
        }
        scope.launch {
            spinner.visibility = GONE
            val loggedIn = AccountSession.isMainLoggedIn()
            val primaryUrl = if (loggedIn) BiliCore.apiEmotePanelUrl() else BiliCore.apiEmoteDefaultPackagesUrl()
            var body = primaryUrl?.let { BvHttpClient.rawGet(it).getOrNull() }
            var parsed = BiliModels.parseEmotePanel(body?.let { BiliCore.parseEmotePanel(it) })
            if (parsed.isEmpty()) {
                val fallbackUrl = BiliCore.apiEmoteDefaultPackagesUrl()
                body = fallbackUrl?.let { BvHttpClient.rawGet(it, accountSlot = -2).getOrNull() }
                parsed = BiliModels.parseEmotePanel(body?.let { BiliCore.parseEmotePanel(it) })
            }
            spinner.visibility = GONE
            if (parsed.isNotEmpty()) {
                cachedPackages = parsed
                packages = parsed
                selectedPkgIndex = 0
                tabAdapter.notifyDataSetChanged()
                gridAdapter.notifyDataSetChanged()
            }
        }
    }

    override fun onDetachedFromWindow() {
        super.onDetachedFromWindow()
        scope.cancel()
    }

    private inner class EmoteGridAdapter : RecyclerView.Adapter<EmoteCellHolder>() {
        private fun currentEmotes(): List<EmoteItem> = packages.getOrNull(selectedPkgIndex)?.emotes ?: emptyList()

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): EmoteCellHolder {
            val box = FrameLayout(parent.context).apply {
                val pad = BvTheme.dp(6)
                setPadding(pad, pad, pad, pad)
                layoutParams = RecyclerView.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, BvTheme.dp(44))
                BvComponents.applyPressFeedback(this)
            }
            val img = ImageView(parent.context).apply {
                scaleType = ImageView.ScaleType.FIT_CENTER
            }
            val text = TextView(parent.context).apply {
                gravity = Gravity.CENTER
                maxLines = 1
            }
            box.addView(img, FrameLayout.LayoutParams(BvTheme.dp(32), BvTheme.dp(32), Gravity.CENTER))
            box.addView(text, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER))
            return EmoteCellHolder(box, img, text)
        }

        override fun getItemCount(): Int = currentEmotes().size

        override fun onBindViewHolder(holder: EmoteCellHolder, position: Int) {
            val item = currentEmotes()[position]
            if (item.isText || item.url.isBlank()) {
                holder.img.visibility = GONE
                holder.text.visibility = VISIBLE
                holder.text.text = item.text
                BvTheme.applyText(holder.text, TextRole.Meta, ColorRole.TextPrimary)
            } else {
                holder.text.visibility = GONE
                holder.img.visibility = VISIBLE
                BvImageLoader.loadCover(holder.img, item.url)
            }
            holder.itemView.setOnClickListener { onPickEmote(item.text) }
        }
    }

    private inner class PackageTabAdapter : RecyclerView.Adapter<PackageTabHolder>() {
        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): PackageTabHolder {
            val tv = TextView(parent.context).apply {
                setPadding(BvTheme.dp(12), BvTheme.dp(5), BvTheme.dp(12), BvTheme.dp(5))
                gravity = Gravity.CENTER
                layoutParams = RecyclerView.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, BvTheme.dp(30)).apply {
                    marginEnd = BvTheme.dp(6)
                }
                BvComponents.applyPressFeedback(this)
            }
            return PackageTabHolder(tv)
        }

        override fun getItemCount(): Int = packages.size

        override fun onBindViewHolder(holder: PackageTabHolder, position: Int) {
            val pkg = packages[position]
            val selected = position == selectedPkgIndex
            holder.label.text = pkg.text.ifBlank { "表情 ${position + 1}" }
            BvTheme.applyText(
                holder.label,
                TextRole.Meta,
                if (selected) ColorRole.AccentText else ColorRole.TextSecondary,
            )
            holder.label.background = BvComponents.roundedBg(
                if (selected) ColorRole.AccentSoft else ColorRole.ControlFill,
                14f,
            )
            holder.label.setOnClickListener {
                val idx = holder.bindingAdapterPosition
                if (idx >= 0 && idx != selectedPkgIndex) {
                    selectedPkgIndex = idx
                    notifyDataSetChanged()
                    gridAdapter.notifyDataSetChanged()
                }
            }
        }
    }

    private class EmoteCellHolder(root: View, val img: ImageView, val text: TextView) : RecyclerView.ViewHolder(root)
    private class PackageTabHolder(val label: TextView) : RecyclerView.ViewHolder(label)
}
