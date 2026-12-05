package com.dsh.bilinative.ui.common

import android.Manifest
import android.animation.ValueAnimator
import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Matrix
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.view.GestureDetector
import android.view.Gravity
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.animation.DecelerateInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.content.FileProvider
import androidx.core.graphics.drawable.toBitmap
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.PagerSnapHelper
import androidx.recyclerview.widget.RecyclerView
import com.dsh.bilinative.R
import com.dsh.bilinative.net.BvImageDisposable
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import java.io.File
import java.io.FileOutputStream
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * 1:1 port of iOS `BNImageViewerViewController`:
 * - Horizontal `RecyclerView` + `PagerSnapHelper` paging across all image URLs
 * - Per-item `ZoomableImageView` with animated 2.2x double-tap zoom (fixing scale reset bug),
 *   pinch zoom (`1x..4x`), bounded pan clamping within image bounds, loading spinner, and error retry
 * - `44dp` `MediaScrim` circular close (`ic_close_20`) & share (`ic_share_20`) buttons + counter pill
 *   inset cleanly below the status bar
 * - Single-tap toggles chrome visibility; pull-down with backdrop fade + velocity fling dismisses
 * - 3-option share menu (`保存图片到相册` / `系统分享` / `复制图片链接`) with API < 29 storage guard
 * - Registers `BvOverlayBackBridge.dismissHandler` on attach and cleans it up on dismiss/detach
 */
class ImageViewerOverlay(
    context: Context,
    rawUrls: List<String>,
    startIndex: Int = 0,
    private val embeddedInPanel: Boolean = false,
    private val onDismiss: () -> Unit,
) : FrameLayout(context) {

    private val urls: List<String> = rawUrls.filter { it.isNotBlank() }
    private var currentIndex: Int = startIndex.coerceIn(0, (urls.size - 1).coerceAtLeast(0))
    private var chromeHidden = false
    private var dismissing = false
    private var prevBackHandler: (() -> Boolean)? = null

    private val backdropView = View(context)
    private val pagerLayoutManager = LinearLayoutManager(context, LinearLayoutManager.HORIZONTAL, false)
    private val pagerView = RecyclerView(context)
    private val snapHelper = PagerSnapHelper()
    private val pagerAdapter = PageAdapter()

    private val closeBtn = FrameLayout(context)
    private val closeIcon = ImageView(context)
    private val shareBtn = FrameLayout(context)
    private val shareIcon = ImageView(context)
    private val counterLabel = TextView(context)

    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
    private var panTracking = false
    private var hDismissTracking = false
    private var panDownX = 0f
    private var panDownY = 0f
    private var velocityTracker: VelocityTracker? = null

    init {
        isClickable = true
        isFocusable = true

        backdropView.setBackgroundColor(BvTheme.PURE_BLACK)
        addView(backdropView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        pagerView.apply {
            layoutManager = pagerLayoutManager
            adapter = pagerAdapter
            overScrollMode = OVER_SCROLL_NEVER
            snapHelper.attachToRecyclerView(this)
            addOnScrollListener(object : RecyclerView.OnScrollListener() {
                override fun onScrollStateChanged(rv: RecyclerView, newState: Int) {
                    syncCurrentPageFromSnap()
                }

                override fun onScrolled(rv: RecyclerView, dx: Int, dy: Int) {
                    syncCurrentPageFromSnap()
                }
            })
        }
        addView(pagerView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))

        val scrimCircle = {
            GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(BvTheme.color(ColorRole.MediaScrim))
            }
        }
        val onMedia = BvTheme.color(ColorRole.OnMedia)

        closeBtn.apply {
            background = scrimCircle()
            isClickable = true
            isFocusable = true
            setOnClickListener { dismissViewer(animated = true) }
        }
        closeIcon.apply {
            setImageResource(R.drawable.ic_close_20)
            setColorFilter(onMedia)
        }
        closeBtn.addView(closeIcon, LayoutParams(dp(20), dp(20), Gravity.CENTER))

        shareBtn.apply {
            background = scrimCircle()
            isClickable = true
            isFocusable = true
            setOnClickListener { showShareMenu() }
        }
        shareIcon.apply {
            setImageResource(R.drawable.ic_share_20)
            setColorFilter(onMedia)
        }
        shareBtn.addView(shareIcon, LayoutParams(dp(20), dp(20), Gravity.CENTER))

        counterLabel.apply {
            gravity = Gravity.CENTER
            minWidth = dp(58)
            setPadding(dp(12), 0, dp(12), 0)
            background = GradientDrawable().apply {
                cornerRadius = dp(14).toFloat()
                setColor(BvTheme.color(ColorRole.MediaScrim))
            }
            BvTheme.applyText(this, TextRole.Micro, ColorRole.OnMedia, monospacedDigits = true)
        }

        val topOffset = if (embeddedInPanel) dp(12) else resolveStatusBarTop() + dp(14)
        val btnSize = if (embeddedInPanel) dp(36) else dp(44)
        val sidePad = if (embeddedInPanel) dp(12) else dp(20)
        addView(closeBtn, LayoutParams(btnSize, btnSize, Gravity.TOP or Gravity.START).apply {
            leftMargin = sidePad
            topMargin = topOffset
        })
        addView(shareBtn, LayoutParams(btnSize, btnSize, Gravity.TOP or Gravity.END).apply {
            rightMargin = sidePad
            topMargin = topOffset
        })
        addView(counterLabel, LayoutParams(LayoutParams.WRAP_CONTENT, dp(28), Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply {
            topMargin = topOffset + if (embeddedInPanel) dp(4) else dp(8)
        })

        updateCounter()
        if (currentIndex > 0) {
            pagerView.scrollToPosition(currentIndex)
        }
        prefetchAdjacentPages(currentIndex)
        animatePresent()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        val old = BvOverlayBackBridge.dismissHandler
        if (old != null && prevBackHandler == null) {
            prevBackHandler = old
        }
        BvOverlayBackBridge.dismissHandler = {
            dismissViewer(animated = true)
            true
        }
        requestApplyInsets()
    }

    override fun onDetachedFromWindow() {
        clearBackHandler()
        velocityTracker?.recycle()
        velocityTracker = null
        super.onDetachedFromWindow()
    }

    override fun onApplyWindowInsets(insets: android.view.WindowInsets): android.view.WindowInsets {
        @Suppress("DEPRECATION")
        val topInset = if (embeddedInPanel) 0 else max(insets.systemWindowInsetTop, resolveStatusBarTop())
        val topOffset = topInset + if (embeddedInPanel) dp(12) else dp(14)
        (closeBtn.layoutParams as? LayoutParams)?.let {
            it.topMargin = topOffset
            closeBtn.layoutParams = it
        }
        (shareBtn.layoutParams as? LayoutParams)?.let {
            it.topMargin = topOffset
            shareBtn.layoutParams = it
        }
        (counterLabel.layoutParams as? LayoutParams)?.let {
            it.topMargin = topOffset + if (embeddedInPanel) dp(4) else dp(8)
            counterLabel.layoutParams = it
        }
        return super.onApplyWindowInsets(insets)
    }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        if (ev.actionMasked == MotionEvent.ACTION_DOWN ||
            ev.actionMasked == MotionEvent.ACTION_POINTER_DOWN ||
            ev.pointerCount >= 2
        ) {
            // Never let parent NavigationHostView or PanelNavigationHost steal swipes/pinch inside ImageViewerOverlay.
            parent?.requestDisallowInterceptTouchEvent(true)
        }
        return super.dispatchTouchEvent(ev)
    }

    override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
        if (ev.actionMasked == MotionEvent.ACTION_POINTER_DOWN || ev.pointerCount >= 2) {
            parent?.requestDisallowInterceptTouchEvent(true)
            panTracking = false
            hDismissTracking = false
            return false
        }
        val curHolder = pagerView.findViewHolderForAdapterPosition(currentIndex) as? PageHolder
        val zoomed = (curHolder?.zoomView?.currentZoomScale() ?: 1f) > 1.02f
        if (zoomed) {
            panTracking = false
            hDismissTracking = false
            return super.onInterceptTouchEvent(ev)
        }
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                panTracking = false
                hDismissTracking = false
                panDownX = ev.x
                panDownY = ev.y
                velocityTracker?.recycle()
                velocityTracker = VelocityTracker.obtain().apply { addMovement(ev) }
            }
            MotionEvent.ACTION_MOVE -> {
                velocityTracker?.addMovement(ev)
                val dx = ev.x - panDownX
                val dy = ev.y - panDownY
                if (dy > touchSlop && dy > abs(dx) * 1.4f) {
                    panTracking = true
                    return true
                }
                if ((urls.size <= 1 || currentIndex == 0) && dx > touchSlop && dx > abs(dy) * 1.4f) {
                    hDismissTracking = true
                    return true
                }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                velocityTracker?.recycle()
                velocityTracker = null
            }
        }
        return super.onInterceptTouchEvent(ev)
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (!panTracking && !hDismissTracking) return super.onTouchEvent(event)
        velocityTracker?.addMovement(event)
        if (hDismissTracking) {
            val dx = (event.x - panDownX).coerceAtLeast(0f)
            when (event.actionMasked) {
                MotionEvent.ACTION_MOVE -> {
                    val progress = (dx / dp(260)).coerceIn(0f, 1f)
                    pagerView.translationX = dx
                    backdropView.alpha = 1f - progress * 0.65f
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    hDismissTracking = false
                    velocityTracker?.computeCurrentVelocity(1000)
                    val vx = velocityTracker?.xVelocity ?: 0f
                    velocityTracker?.recycle()
                    velocityTracker = null
                    if (dx > dp(72) || vx > 900f) {
                        dismissViewer(animated = true)
                    } else {
                        pagerView.animate()
                            .translationX(0f)
                            .setDuration(BvTheme.Motion.RELEASE_MS)
                            .setInterpolator(DecelerateInterpolator())
                            .start()
                        backdropView.animate()
                            .alpha(1f)
                            .setDuration(BvTheme.Motion.RELEASE_MS)
                            .start()
                    }
                }
            }
            return true
        }
        val dy = (event.y - panDownY).coerceAtLeast(0f)
        when (event.actionMasked) {
            MotionEvent.ACTION_MOVE -> {
                val progress = (dy / dp(260)).coerceIn(0f, 1f)
                pagerView.translationY = dy
                backdropView.alpha = 1f - progress * 0.65f
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                panTracking = false
                velocityTracker?.computeCurrentVelocity(1000)
                val vy = velocityTracker?.yVelocity ?: 0f
                velocityTracker?.recycle()
                velocityTracker = null
                if (dy > dp(90) || vy > 1200f) {
                    dismissViewer(animated = true)
                } else {
                    pagerView.animate()
                        .translationY(0f)
                        .setDuration(BvTheme.Motion.RELEASE_MS)
                        .setInterpolator(DecelerateInterpolator())
                        .start()
                    backdropView.animate()
                        .alpha(1f)
                        .setDuration(BvTheme.Motion.RELEASE_MS)
                        .start()
                }
            }
        }
        return true
    }

    private fun clearBackHandler() {
        BvOverlayBackBridge.dismissHandler = prevBackHandler
        prevBackHandler = null
    }

    private fun animatePresent() {
        if (BvTheme.reduceMotion) return
        backdropView.alpha = 0f
        pagerView.alpha = 0.25f
        pagerView.scaleX = 0.94f
        pagerView.scaleY = 0.94f
        backdropView.animate().alpha(1f).setDuration(BvTheme.Motion.FADE_MS).start()
        pagerView.animate()
            .alpha(1f)
            .scaleX(1f)
            .scaleY(1f)
            .setDuration(BvTheme.Motion.PANEL_MS)
            .setInterpolator(DecelerateInterpolator())
            .start()
    }

    private fun dismissViewer(animated: Boolean) {
        if (dismissing) return
        dismissing = true
        clearBackHandler()
        if (!animated || BvTheme.reduceMotion) {
            onDismiss()
            return
        }
        backdropView.animate().alpha(0f).setDuration(BvTheme.Motion.RELEASE_MS).start()
        closeBtn.animate().alpha(0f).setDuration(BvTheme.Motion.RELEASE_MS).start()
        shareBtn.animate().alpha(0f).setDuration(BvTheme.Motion.RELEASE_MS).start()
        counterLabel.animate().alpha(0f).setDuration(BvTheme.Motion.RELEASE_MS).start()
        pagerView.animate()
            .alpha(0f)
            .translationY(pagerView.translationY + dp(40))
            .scaleX(0.92f)
            .scaleY(0.92f)
            .setDuration(BvTheme.Motion.RELEASE_MS)
            .withEndAction { onDismiss() }
            .start()
    }

    private fun toggleChrome() {
        chromeHidden = !chromeHidden
        val target = if (chromeHidden) 0f else 1f
        closeBtn.animate().alpha(target).setDuration(BvTheme.Motion.FADE_MS).start()
        shareBtn.animate().alpha(target).setDuration(BvTheme.Motion.FADE_MS).start()
        if (urls.size > 1) {
            counterLabel.animate().alpha(target).setDuration(BvTheme.Motion.FADE_MS).start()
        }
        closeBtn.isEnabled = !chromeHidden
        shareBtn.isEnabled = !chromeHidden
    }

    private fun syncCurrentPageFromSnap() {
        val snap = snapHelper.findSnapView(pagerLayoutManager) ?: return
        val pos = pagerLayoutManager.getPosition(snap)
        if (pos in urls.indices && pos != currentIndex) {
            currentIndex = pos
            updateCounter()
            prefetchAdjacentPages(pos)
        }
    }

    private fun prefetchAdjacentPages(centerIndex: Int) {
        val targetMax = max(1280, max(resources.displayMetrics.widthPixels, resources.displayMetrics.heightPixels)).coerceAtMost(1440)
        for (adj in intArrayOf(centerIndex - 1, centerIndex + 1)) {
            if (adj in urls.indices) {
                BvImageLoader.prefetchViewerDrawable(context, urls[adj], targetMax)
            }
        }
    }

    private fun updateCounter() {
        if (urls.size <= 1) {
            counterLabel.visibility = GONE
        } else {
            counterLabel.visibility = VISIBLE
            counterLabel.text = "${currentIndex + 1} / ${urls.size}"
        }
    }

    private fun currentBitmap(): Bitmap? {
        val holder = pagerView.findViewHolderForAdapterPosition(currentIndex) as? PageHolder ?: return null
        val d = holder.zoomView.drawable ?: return null
        return (d as? BitmapDrawable)?.bitmap ?: runCatching { d.toBitmap() }.getOrNull()
    }

    private fun showShareMenu() {
        val url = urls.getOrNull(currentIndex).orEmpty()
        val bmp = currentBitmap()
        val menuItems = ArrayList<BvMenuItem>(3)
        if (bmp != null) {
            menuItems += BvMenuItem("保存图片到相册") { saveImageToAlbum(bmp) }
        }
        if (bmp != null || url.isNotBlank()) {
            menuItems += BvMenuItem("系统分享") { shareImageOrUrl(bmp, url) }
        }
        if (url.isNotBlank()) {
            menuItems += BvMenuItem("复制图片链接") {
                val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                cm?.setPrimaryClip(ClipData.newPlainText("image_url", url))
                BvComponents.showToast(this, "图片链接已复制")
            }
        }
        if (menuItems.isEmpty()) return
        BvDialog.actionList(context, items = menuItems, darkOverride = true)
    }

    private fun saveImageToAlbum(bitmap: Bitmap) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            val granted = context.checkCallingOrSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
                PackageManager.PERMISSION_GRANTED
            if (!granted) {
                (context as? Activity)?.requestPermissions(
                    arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                    9103
                )
                BvComponents.showToast(this, "请授予存储权限后重试保存", isError = true)
                return
            }
        }
        try {
            val resolver = context.contentResolver
            val name = "BiliView_${System.currentTimeMillis()}.jpg"
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, name)
                put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/BiliView")
                    put(MediaStore.Images.Media.IS_PENDING, 1)
                }
            }
            val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            if (uri == null) {
                BvComponents.showToast(this, "保存失败，无法创建相册文件", isError = true)
                return
            }
            resolver.openOutputStream(uri)?.use { out ->
                bitmap.compress(Bitmap.CompressFormat.JPEG, 92, out)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                values.clear()
                values.put(MediaStore.Images.Media.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            }
            BvComponents.showToast(this, "已保存到相册")
        } catch (t: Throwable) {
            BvComponents.showToast(this, "保存失败：${t.message ?: "请检查相册权限"}", isError = true)
        }
    }

    private fun shareImageOrUrl(bitmap: Bitmap?, url: String) {
        val authority = "${context.packageName}.fileprovider"
        val hasProvider = context.packageManager.resolveContentProvider(authority, 0) != null
        try {
            if (bitmap != null && hasProvider) {
                val dir = File(context.cacheDir, "exports").apply { mkdirs() }
                val file = File(dir, "share_${System.currentTimeMillis()}.jpg")
                FileOutputStream(file).use { out ->
                    bitmap.compress(Bitmap.CompressFormat.JPEG, 92, out)
                }
                val uri = FileProvider.getUriForFile(context, authority, file)
                val intent = Intent(Intent.ACTION_SEND).apply {
                    type = "image/jpeg"
                    putExtra(Intent.EXTRA_STREAM, uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                context.startActivity(Intent.createChooser(intent, "分享图片"))
            } else if (url.isNotBlank()) {
                val intent = Intent(Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    putExtra(Intent.EXTRA_TEXT, url)
                }
                context.startActivity(Intent.createChooser(intent, "分享图片链接"))
            } else {
                BvComponents.showToast(this, "当前无法调用系统分享", isError = true)
            }
        } catch (_: Throwable) {
            BvComponents.showToast(this, "打开系统分享失败", isError = true)
        }
    }

    private fun resolveStatusBarTop(): Int {
        val resId = resources.getIdentifier("status_bar_height", "dimen", "android")
        return if (resId > 0) resources.getDimensionPixelSize(resId) else dp(24)
    }

    private fun dp(v: Int): Int = BvTheme.dp(v)

    companion object {
        fun show(host: ViewGroup, urls: List<String>, startIndex: Int = 0, embeddedInPanel: Boolean = false) {
            if (urls.isEmpty()) return
            var viewer: ImageViewerOverlay? = null
            viewer = ImageViewerOverlay(host.context, urls, startIndex, embeddedInPanel) {
                viewer?.let { v -> (v.parent as? ViewGroup)?.removeView(v) }
            }
            host.addView(viewer, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        }
    }

    private inner class PageHolder(
        val root: FrameLayout,
        val zoomView: ZoomableImageView,
        val spinner: BvLoadingSpinnerView,
        val retryBox: LinearLayout,
    ) : RecyclerView.ViewHolder(root) {
        var disposable: BvImageDisposable? = null
    }

    private inner class PageAdapter : RecyclerView.Adapter<PageHolder>() {
        override fun getItemCount(): Int = urls.size

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): PageHolder {
            val container = FrameLayout(parent.context).apply {
                layoutParams = RecyclerView.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT
                )
            }
            val zoomView = ZoomableImageView(parent.context).apply {
                onSingleTap = { toggleChrome() }
            }
            val spinner = BvLoadingSpinnerView(parent.context, ColorRole.OnMedia)

            val retryBox = LinearLayout(parent.context).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER
                visibility = GONE
            }
            val errTitle = TextView(parent.context).apply {
                text = "图片加载失败"
                BvTheme.applyText(this, TextRole.Meta, ColorRole.OnMedia)
            }
            val retryBtn = TextView(parent.context).apply {
                text = "点击重试"
                gravity = Gravity.CENTER
                setPadding(dp(18), dp(8), dp(18), dp(8))
                background = GradientDrawable().apply {
                    cornerRadius = dp(BvTheme.Radius.CONTROL.toInt()).toFloat()
                    setColor(BvTheme.color(ColorRole.MediaScrim))
                }
                BvTheme.applyText(this, TextRole.Button, ColorRole.OnMedia)
            }
            retryBox.addView(errTitle)
            retryBox.addView(retryBtn, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = dp(10)
            })

            container.addView(zoomView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            container.addView(spinner, LayoutParams(dp(32), dp(32), Gravity.CENTER))
            container.addView(retryBox, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER))

            val holder = PageHolder(container, zoomView, spinner, retryBox)
            retryBtn.setOnClickListener {
                val pos = holder.bindingAdapterPosition
                if (pos in urls.indices) bindImage(holder, urls[pos])
            }
            return holder
        }

        override fun onBindViewHolder(holder: PageHolder, position: Int) {
            holder.zoomView.resetZoom()
            bindImage(holder, urls[position])
            prefetchAdjacentPages(position)
        }

        override fun onViewRecycled(holder: PageHolder) {
            holder.disposable?.dispose()
            holder.disposable = null
            holder.zoomView.animate().cancel()
            holder.zoomView.alpha = 1f
            holder.zoomView.resetZoom()
            holder.zoomView.setImageDrawable(null)
            super.onViewRecycled(holder)
        }

        private fun bindImage(holder: PageHolder, url: String) {
            holder.disposable?.dispose()
            holder.zoomView.animate().cancel()
            holder.retryBox.visibility = GONE
            val thumbPreview = BvImageLoader.getCachedPreviewDrawable(url)
            if (thumbPreview != null) {
                holder.zoomView.alpha = 1f
                holder.zoomView.setImageDrawable(thumbPreview)
                holder.spinner.visibility = GONE
            } else {
                holder.zoomView.alpha = 0f
                holder.zoomView.setImageDrawable(null)
                holder.spinner.visibility = GONE
            }
            val targetMax = max(1280, max(resources.displayMetrics.widthPixels, resources.displayMetrics.heightPixels)).coerceAtMost(1440)
            holder.disposable = BvImageLoader.fetchViewerDrawable(context, url, targetMax) { drawable ->
                holder.spinner.visibility = GONE
                if (drawable != null) {
                    holder.retryBox.visibility = GONE
                    if (holder.zoomView.drawable !== drawable) {
                        val wasEmpty = holder.zoomView.drawable == null
                        holder.zoomView.setImageDrawable(drawable)
                        if (wasEmpty) {
                            if (BvTheme.reduceMotion) {
                                holder.zoomView.alpha = 1f
                            } else {
                                holder.zoomView.alpha = 0f
                                holder.zoomView.animate().alpha(1f).setDuration(120L).start()
                            }
                        } else {
                            holder.zoomView.alpha = 1f
                        }
                    }
                } else if (holder.zoomView.drawable == null) {
                    holder.zoomView.alpha = 1f
                    holder.retryBox.visibility = VISIBLE
                }
            }
        }
    }

    private class ZoomableImageView(context: Context) : ImageView(context) {
        var onSingleTap: (() -> Unit)? = null

        private val matrix = Matrix()
        private var currentScale = 1f
        private var transX = 0f
        private var transY = 0f
        private var lastX = 0f
        private var lastY = 0f
        private var activePointerId = MotionEvent.INVALID_POINTER_ID
        private var zoomAnim: ValueAnimator? = null

        private val scaleDetector = ScaleGestureDetector(
            context,
            object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
                override fun onScale(detector: ScaleGestureDetector): Boolean {
                    zoomAnim?.cancel()
                    val prev = currentScale
                    val next = (prev * detector.scaleFactor).coerceIn(1f, 4f)
                    val factor = next / prev
                    currentScale = next
                    if (next <= 1.01f) {
                        currentScale = 1f
                        transX = 0f
                        transY = 0f
                    } else {
                        val cx = width * 0.5f
                        val cy = height * 0.5f
                        val fx = detector.focusX - cx
                        val fy = detector.focusY - cy
                        transX = fx - (fx - transX) * factor
                        transY = fy - (fy - transY) * factor
                        clampTranslation()
                    }
                    applyMatrix()
                    return true
                }
            },
        )

        private val gestureDetector = GestureDetector(
            context,
            object : GestureDetector.SimpleOnGestureListener() {
                override fun onSingleTapConfirmed(e: MotionEvent): Boolean {
                    onSingleTap?.invoke()
                    return true
                }

                override fun onDoubleTap(e: MotionEvent): Boolean {
                    val startScale = currentScale
                    val startTx = transX
                    val startTy = transY
                    val targetScale = if (startScale > 1.25f) 1f else 2.2f
                    val targetTx: Float
                    val targetTy: Float
                    if (targetScale <= 1.01f) {
                        targetTx = 0f
                        targetTy = 0f
                    } else {
                        val factor = targetScale / startScale
                        val cx = width * 0.5f
                        val cy = height * 0.5f
                        val fx = e.x - cx
                        val fy = e.y - cy
                        val (clampedX, clampedY) = computeClamped(
                            fx - (fx - startTx) * factor,
                            fy - (fy - startTy) * factor,
                            targetScale,
                        )
                        targetTx = clampedX
                        targetTy = clampedY
                    }

                    zoomAnim?.cancel()
                    if (BvTheme.reduceMotion) {
                        currentScale = targetScale
                        transX = targetTx
                        transY = targetTy
                        applyMatrix()
                    } else {
                        zoomAnim = ValueAnimator.ofFloat(0f, 1f).apply {
                            duration = BvTheme.Motion.FADE_MS
                            interpolator = DecelerateInterpolator()
                            addUpdateListener { va ->
                                val t = va.animatedValue as Float
                                currentScale = startScale + (targetScale - startScale) * t
                                transX = startTx + (targetTx - startTx) * t
                                transY = startTy + (targetTy - startTy) * t
                                applyMatrix()
                            }
                            start()
                        }
                    }
                    return true
                }
            },
        )

        init {
            scaleType = ScaleType.MATRIX
        }

        fun currentZoomScale(): Float = currentScale

        fun resetZoom() {
            zoomAnim?.cancel()
            currentScale = 1f
            transX = 0f
            transY = 0f
            applyMatrix()
        }

        override fun setImageDrawable(drawable: Drawable?) {
            super.setImageDrawable(drawable)
            resetZoom()
        }

        override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
            super.onSizeChanged(w, h, oldw, oldh)
            clampTranslation()
            applyMatrix()
        }

        override fun onTouchEvent(event: MotionEvent): Boolean {
            scaleDetector.onTouchEvent(event)
            gestureDetector.onTouchEvent(event)
            parent?.requestDisallowInterceptTouchEvent(currentScale > 1.02f || event.pointerCount > 1)

            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    activePointerId = event.getPointerId(0)
                    lastX = event.x
                    lastY = event.y
                }
                MotionEvent.ACTION_POINTER_DOWN -> {
                    if (event.pointerCount >= 2) {
                        parent?.requestDisallowInterceptTouchEvent(true)
                    }
                }
                MotionEvent.ACTION_MOVE -> {
                    if (!scaleDetector.isInProgress && currentScale > 1.02f) {
                        val idx = event.findPointerIndex(activePointerId)
                        if (idx >= 0) {
                            val x = event.getX(idx)
                            val y = event.getY(idx)
                            transX += x - lastX
                            transY += y - lastY
                            lastX = x
                            lastY = y
                            clampTranslation()
                            applyMatrix()
                        }
                    }
                }
                MotionEvent.ACTION_POINTER_UP -> {
                    val pointerIndex = event.actionIndex
                    if (event.getPointerId(pointerIndex) == activePointerId) {
                        val newIndex = if (pointerIndex == 0) 1 else 0
                        activePointerId = event.getPointerId(newIndex)
                        lastX = event.getX(newIndex)
                        lastY = event.getY(newIndex)
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    activePointerId = MotionEvent.INVALID_POINTER_ID
                    parent?.requestDisallowInterceptTouchEvent(false)
                }
            }
            return true
        }

        private fun baseFitScale(): Float {
            val d = drawable ?: return 1f
            val dw = d.intrinsicWidth.toFloat()
            val dh = d.intrinsicHeight.toFloat()
            val vw = width.toFloat()
            val vh = height.toFloat()
            if (dw <= 0f || dh <= 0f || vw <= 0f || vh <= 0f) return 1f
            return minOf(vw / dw, vh / dh)
        }

        private fun computeClamped(rawTx: Float, rawTy: Float, scale: Float): Pair<Float, Float> {
            val d = drawable ?: return 0f to 0f
            val vw = width.toFloat()
            val vh = height.toFloat()
            if (vw <= 0f || vh <= 0f) return 0f to 0f
            val totalScale = baseFitScale() * scale
            val dispW = d.intrinsicWidth * totalScale
            val dispH = d.intrinsicHeight * totalScale
            val maxDx = ((dispW - vw) * 0.5f).coerceAtLeast(0f)
            val maxDy = ((dispH - vh) * 0.5f).coerceAtLeast(0f)
            return rawTx.coerceIn(-maxDx, maxDx) to rawTy.coerceIn(-maxDy, maxDy)
        }

        private fun clampTranslation() {
            val (cx, cy) = computeClamped(transX, transY, currentScale)
            transX = cx
            transY = cy
        }

        private fun applyMatrix() {
            val d = drawable ?: return
            val vw = width.toFloat()
            val vh = height.toFloat()
            val dw = d.intrinsicWidth.toFloat()
            val dh = d.intrinsicHeight.toFloat()
            if (vw <= 0f || vh <= 0f || dw <= 0f || dh <= 0f) return

            val base = baseFitScale()
            val total = base * currentScale
            matrix.reset()
            matrix.postScale(total, total)
            matrix.postTranslate(
                (vw - dw * total) * 0.5f + transX,
                (vh - dh * total) * 0.5f + transY,
            )
            imageMatrix = matrix
        }
    }
}
