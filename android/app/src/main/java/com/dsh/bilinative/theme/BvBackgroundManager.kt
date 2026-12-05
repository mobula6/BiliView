package com.dsh.bilinative.theme

import android.content.Context
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ColorFilter
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.RectF
import android.graphics.drawable.Drawable
import android.media.ExifInterface
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.view.View
import android.widget.ImageView
import androidx.core.graphics.ColorUtils
import com.dsh.bilinative.R
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.theme.BvTheme.ColorRole
import java.io.File
import java.io.FileOutputStream
import java.util.Collections
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Custom browse background & dim/blur manager matching iOS `BNBackgroundManager`:
 * - Default mode: [MODE_MIST] (`云雾远山` curated misty ridge preset)
 * - Presets: [MODE_MIST] (`云雾远山`), [MODE_ARCH] (`静谧光影`), [MODE_SOLID] (`纯色默认`), [MODE_CUSTOM] (`相册自选`)
 * - Dim veil slider `[0.45..0.92]` (default `0.72f`, +0.08f on light theme capped at 0.94f)
 * - Soft blur toggle backed by static off-thread 3-pass Rust `bili_blur_rgba_in_place`
 * - Veil dim & theme are composited on GPU inside [PageBackdropDrawable] with zero decode/blur work on slider drag
 */
object BvBackgroundManager {
    const val MODE_SOLID = 0
    const val MODE_ARCH = 1
    const val MODE_MIST = 2
    const val MODE_CUSTOM = 3

    const val MIN_DIM = 0.45f
    const val MAX_DIM = 0.92f
    const val DEFAULT_DIM = 0.72f

    private const val PREF_NAME = "biliview_prefs"
    private const val KEY_MODE = "BVBackgroundMode"
    private const val KEY_DIM = "BVBackgroundDimLevel"
    private const val KEY_BLUR = "BVBackgroundBlurEnabled"
    private const val CUSTOM_FILE = "bg_custom.jpg"
    private const val MAX_DIM_PX = 1080
    private const val BLUR_MAX_PX = 320
    private const val BLUR_RADIUS_PX = 8
    private const val MAX_IMPORT_PX = 2048
    private const val THUMB_MAX_PX = 280

    fun interface Listener {
        fun onBackgroundChanged()
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { runnable ->
        Thread({
            try {
                Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
            } catch (_: Throwable) {
            }
            runnable.run()
        }, "bv-bg-baker").apply {
            isDaemon = true
        }
    }
    private val listeners = CopyOnWriteArraySet<Listener>()
    private var appContext: Context? = null
    private var prefs: SharedPreferences? = null

    // Static base bitmaps keyed purely by (mode, blurred). Never recycled while referenced by Drawables/ImageViews.
    private val baseCache = ConcurrentHashMap<Pair<Int, Boolean>, Bitmap>()
    private val inFlightBase = Collections.newSetFromMap(ConcurrentHashMap<Pair<Int, Boolean>, Boolean>())
    private val thumbnailCache = ConcurrentHashMap<Int, Bitmap>()
    private val thumbsPrewarming = AtomicBoolean(false)

    @Volatile
    private var _mode: Int = MODE_MIST
    @Volatile
    private var _dimLevel: Float = DEFAULT_DIM
    @Volatile
    private var _blurEnabled: Boolean = false

    fun init(context: Context) {
        val ctx = context.applicationContext
        appContext = ctx
        val p = ctx.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
        prefs = p
        val savedMode = p.getInt(KEY_MODE, MODE_MIST)
        _mode = if (savedMode == MODE_CUSTOM && !hasCustomImageFile(ctx)) {
            MODE_MIST
        } else {
            savedMode.coerceIn(MODE_SOLID, MODE_CUSTOM)
        }
        _dimLevel = p.getFloat(KEY_DIM, DEFAULT_DIM).coerceIn(MIN_DIM, MAX_DIM)
        _blurEnabled = p.getBoolean(KEY_BLUR, false)
        if (_mode != MODE_SOLID) {
            prewarmAsync(ctx, _mode)
        }
    }

    var mode: Int
        get() = _mode
        set(value) {
            val ctx = appContext
            if (value == MODE_CUSTOM && (ctx == null || !hasCustomImageFile(ctx))) return
            val clamped = value.coerceIn(MODE_SOLID, MODE_CUSTOM)
            if (_mode == clamped) return
            _mode = clamped
            prefs?.edit()?.putInt(KEY_MODE, clamped)?.apply()
            if (ctx != null && clamped != MODE_SOLID) {
                prewarmAsync(ctx, clamped)
            }
            notifyChanged()
        }

    var dimLevel: Float
        get() = _dimLevel
        set(value) {
            val clamped = value.coerceIn(MIN_DIM, MAX_DIM)
            if (abs(_dimLevel - clamped) < 0.002f) return
            _dimLevel = clamped
            prefs?.edit()?.putFloat(KEY_DIM, clamped)?.apply()
            notifyChanged()
        }

    fun setDimLevelTransient(value: Float) {
        _dimLevel = value.coerceIn(MIN_DIM, MAX_DIM)
    }

    fun commitDimLevel(value: Float) {
        val clamped = value.coerceIn(MIN_DIM, MAX_DIM)
        _dimLevel = clamped
        prefs?.edit()?.putFloat(KEY_DIM, clamped)?.apply()
        notifyChanged()
    }

    var blurEnabled: Boolean
        get() = _blurEnabled
        set(value) {
            if (_blurEnabled == value) return
            _blurEnabled = value
            prefs?.edit()?.putBoolean(KEY_BLUR, value)?.apply()
            appContext?.let { ctx ->
                if (_mode != MODE_SOLID) prewarmAsync(ctx, _mode)
            }
            notifyChanged()
        }

    fun isEffectiveBlur(): Boolean = _blurEnabled && !BvTheme.reduceTransparency

    fun hasWallpaper(): Boolean = _mode != MODE_SOLID

    fun hasCustomImage(): Boolean = appContext?.let { hasCustomImageFile(it) } == true

    fun effectiveVeilAlpha(dark: Boolean): Float =
        if (dark) _dimLevel else min(0.94f, _dimLevel + 0.08f)

    fun addListener(listener: Listener) {
        listeners.add(listener)
    }

    fun removeListener(listener: Listener) {
        listeners.remove(listener)
    }

    fun labelForMode(m: Int): String = when (m) {
        MODE_MIST -> "云雾远山"
        MODE_ARCH -> "静谧光影"
        MODE_CUSTOM -> "相册自选"
        else -> "纯色默认"
    }

    fun currentModeTitle(): String = labelForMode(_mode)

    fun resetToDefaultMinimalist() {
        _dimLevel = DEFAULT_DIM
        _blurEnabled = false
        _mode = MODE_MIST
        prefs?.edit()
            ?.putFloat(KEY_DIM, DEFAULT_DIM)
            ?.putBoolean(KEY_BLUR, false)
            ?.putInt(KEY_MODE, MODE_MIST)
            ?.apply()
        appContext?.let { prewarmAsync(it, MODE_MIST) }
        notifyChanged()
    }

    fun cachedThumbnailForMode(m: Int): Bitmap? {
        if (m == MODE_SOLID) return null
        return thumbnailCache[m]?.takeIf { !it.isRecycled }
    }

    fun prewarmThumbnailsAsync(context: Context, onReady: () -> Unit) {
        val ctx = context.applicationContext
        val targets = listOf(MODE_MIST, MODE_ARCH, MODE_CUSTOM)
        val allCached = targets.all { m ->
            (m == MODE_CUSTOM && !hasCustomImageFile(ctx)) || thumbnailCache[m]?.isRecycled == false
        }
        if (allCached) {
            onReady()
            return
        }
        if (!thumbsPrewarming.compareAndSet(false, true)) return
        worker.execute {
            try {
                for (m in targets) {
                    if (m == MODE_CUSTOM && !hasCustomImageFile(ctx)) continue
                    if (thumbnailCache[m]?.isRecycled == false) continue
                    val bmp = decodeSourceBitmap(ctx, m, THUMB_MAX_PX)
                    if (bmp != null) {
                        thumbnailCache[m] = bmp
                    }
                }
            } finally {
                thumbsPrewarming.set(false)
                mainHandler.post(onReady)
            }
        }
    }

    fun prewarmAsync(context: Context, targetMode: Int = _mode) {
        if (targetMode == MODE_SOLID) return
        val ctx = context.applicationContext
        val sharpKey = targetMode to false
        val blurKey = targetMode to true
        val needSharp = baseCache[sharpKey]?.isRecycled != false
        val needBlur = baseCache[blurKey]?.isRecycled != false
        if (!needSharp && !needBlur) return
        val addedSharp = needSharp && inFlightBase.add(sharpKey)
        val addedBlur = needBlur && inFlightBase.add(blurKey)
        if (!addedSharp && !addedBlur) return

        worker.execute {
            try {
                var sharp = baseCache[sharpKey]?.takeIf { !it.isRecycled }
                var notifyCurrent = false
                if (sharp == null) {
                    val decoded = decodeSourceBitmap(ctx, targetMode, MAX_DIM_PX)
                    if (decoded != null) {
                        sharp = decoded
                        baseCache[sharpKey] = decoded
                        if (_mode == targetMode && !isEffectiveBlur()) {
                            notifyCurrent = true
                        }
                    }
                }
                val curBlurred = baseCache[blurKey]?.takeIf { !it.isRecycled }
                if (curBlurred == null && sharp != null) {
                    val small = scaleToMaxDimensionCopy(sharp, BLUR_MAX_PX)
                    val mutable = if (small.isMutable && small.config == Bitmap.Config.ARGB_8888) {
                        small
                    } else {
                        small.copy(Bitmap.Config.ARGB_8888, true)
                    }
                    BiliCore.blurBitmapInPlace(mutable, BLUR_RADIUS_PX)
                    baseCache[blurKey] = mutable
                    if (_mode == targetMode && isEffectiveBlur()) {
                        notifyCurrent = true
                    }
                }
                if (notifyCurrent) {
                    mainHandler.post { notifyChanged() }
                }
            } finally {
                inFlightBase.remove(sharpKey)
                inFlightBase.remove(blurKey)
            }
        }
    }

    fun getCachedBaseBitmap(
        context: Context,
        targetMode: Int = _mode,
        blurred: Boolean = isEffectiveBlur(),
    ): Bitmap? {
        if (targetMode == MODE_SOLID) return null
        val exact = baseCache[targetMode to blurred]?.takeIf { !it.isRecycled }
        if (exact != null) return exact
        prewarmAsync(context, targetMode)
        return baseCache[targetMode to !blurred]?.takeIf { !it.isRecycled }
    }

    fun importCustomImage(context: Context, uri: Uri, onDone: (Boolean) -> Unit) {
        val app = context.applicationContext
        Thread {
            var ok = false
            try {
                val exifOrientation = readExifOrientation(app, uri)
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                app.contentResolver.openInputStream(uri)?.use { stream ->
                    BitmapFactory.decodeStream(stream, null, bounds)
                }
                val sample = computeInSampleSize(bounds.outWidth, bounds.outHeight, MAX_IMPORT_PX)
                val opts = BitmapFactory.Options().apply {
                    inSampleSize = sample
                    inPreferredConfig = Bitmap.Config.ARGB_8888
                }
                val decoded = app.contentResolver.openInputStream(uri)?.use { stream ->
                    BitmapFactory.decodeStream(stream, null, opts)
                }
                if (decoded != null) {
                    val oriented = applyExifOrientation(decoded, exifOrientation)
                    val normalized = scaleToMaxDimension(oriented, MAX_IMPORT_PX)
                    val outFile = customFile(app)
                    FileOutputStream(outFile).use { fos ->
                        ok = normalized.compress(Bitmap.CompressFormat.JPEG, 84, fos)
                    }
                    if (normalized !== oriented) normalized.recycle()
                    if (oriented !== decoded) oriented.recycle()
                    decoded.recycle()
                }
            } catch (_: Throwable) {
                ok = false
            }
            mainHandler.post {
                if (ok) {
                    thumbnailCache.remove(MODE_CUSTOM)
                    baseCache.remove(MODE_CUSTOM to false)
                    baseCache.remove(MODE_CUSTOM to true)
                    _mode = MODE_CUSTOM
                    prefs?.edit()?.putInt(KEY_MODE, MODE_CUSTOM)?.apply()
                    prewarmAsync(app, MODE_CUSTOM)
                    notifyChanged()
                }
                onDone(ok)
            }
        }.start()
    }

    fun applyToView(imageView: ImageView) {
        if (!hasWallpaper()) {
            imageView.setImageDrawable(null)
            imageView.background = null
            imageView.visibility = View.GONE
            return
        }
        imageView.setImageDrawable(null)
        applyBackdropDrawableToView(imageView)
        imageView.visibility = View.VISIBLE
    }

    private val sliceBitmapPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val sliceVeilPaint = Paint().apply { style = Paint.Style.FILL }
    private val sliceDstRect = RectF()

    fun drawBackdropSlice(
        context: Context,
        canvas: Canvas,
        dstW: Int,
        dstH: Int,
        rootW: Int,
        rootH: Int,
        offsetX: Int,
        offsetY: Int,
        scaleX: Float,
        scaleY: Float,
    ) {
        val dark = BvTheme.isDark
        val fallbackColor = BvTheme.color(ColorRole.Background, dark)
        canvas.drawColor(fallbackColor)
        if (!hasWallpaper() || rootW <= 0 || rootH <= 0) {
            return
        }
        val bmp = getCachedBaseBitmap(context) ?: return
        if (bmp.isRecycled) return

        val srcW = max(1f, bmp.width.toFloat())
        val srcH = max(1f, bmp.height.toFloat())
        val rw = rootW.toFloat()
        val rh = rootH.toFloat()
        val scale = max(rw / srcW, rh / srcH)
        val drawW = srcW * scale
        val drawH = srcH * scale
        val left = (rw - drawW) * 0.5f
        val top = (rh - drawH) * 0.5f
        sliceDstRect.set(left, top, left + drawW, top + drawH)

        val save = canvas.save()
        canvas.clipRect(0, 0, dstW, dstH)
        canvas.scale(scaleX, scaleY)
        canvas.translate(-offsetX.toFloat(), -offsetY.toFloat())
        canvas.drawBitmap(bmp, null, sliceDstRect, sliceBitmapPaint)
        canvas.restoreToCount(save)

        val veilColor = BvTheme.color(ColorRole.BackgroundVeil, dark)
        val veilAlpha = (effectiveVeilAlpha(dark) * 255f).roundToInt().coerceIn(0, 255)
        sliceVeilPaint.color = ColorUtils.setAlphaComponent(veilColor, veilAlpha)
        canvas.drawRect(0f, 0f, dstW.toFloat(), dstH.toFloat(), sliceVeilPaint)
    }

    /**
     * Applies an opaque backdrop onto a pushed full-screen page so underlying
     * `VideoDetailPage` (`SurfaceView`) or `MePage` never bleeds through during
     * navigation transitions.
     */
    fun applyOpaquePageBackdrop(view: View) {
        if (!hasWallpaper()) {
            view.setBackgroundColor(BvTheme.color(ColorRole.Background))
            return
        }
        applyBackdropDrawableToView(view)
    }

    private fun applyBackdropDrawableToView(view: View) {
        val dark = BvTheme.isDark
        val fallbackColor = BvTheme.color(ColorRole.Background, dark)
        val veilColor = BvTheme.color(ColorRole.BackgroundVeil, dark)
        val veilAlpha = (effectiveVeilAlpha(dark) * 255f).roundToInt().coerceIn(0, 255)
        val bmp = getCachedBaseBitmap(view.context)
        val existing = view.background as? PageBackdropDrawable
        if (existing != null) {
            existing.update(bmp, fallbackColor, veilColor, veilAlpha)
        } else {
            view.background = PageBackdropDrawable(bmp, fallbackColor, veilColor, veilAlpha)
        }
    }

    private class PageBackdropDrawable(
        private var bitmap: Bitmap?,
        private var fallbackColor: Int,
        private var veilColor: Int,
        private var veilAlpha: Int,
    ) : Drawable() {
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        private val fallbackPaint = Paint().apply {
            color = fallbackColor
            style = Paint.Style.FILL
        }
        private val veilPaint = Paint().apply {
            color = ColorUtils.setAlphaComponent(veilColor, veilAlpha)
            style = Paint.Style.FILL
        }
        private val dstRect = RectF()

        fun update(bitmap: Bitmap?, fallbackColor: Int, veilColor: Int, veilAlpha: Int): Boolean {
            if (this.bitmap === bitmap &&
                this.fallbackColor == fallbackColor &&
                this.veilColor == veilColor &&
                this.veilAlpha == veilAlpha
            ) {
                return false
            }
            this.bitmap = bitmap
            this.fallbackColor = fallbackColor
            this.veilColor = veilColor
            this.veilAlpha = veilAlpha
            fallbackPaint.color = fallbackColor
            veilPaint.color = ColorUtils.setAlphaComponent(veilColor, veilAlpha)
            invalidateSelf()
            return true
        }

        override fun draw(canvas: Canvas) {
            val b = bounds
            val bw = b.width().toFloat()
            val bh = b.height().toFloat()
            if (bw <= 0f || bh <= 0f) return
            val bmp = bitmap
            if (bmp == null || bmp.isRecycled) {
                canvas.drawRect(b, fallbackPaint)
                return
            }
            val srcW = max(1f, bmp.width.toFloat())
            val srcH = max(1f, bmp.height.toFloat())
            val scale = max(bw / srcW, bh / srcH)
            val drawW = srcW * scale
            val drawH = srcH * scale
            val left = b.left + (bw - drawW) * 0.5f
            val top = b.top + (bh - drawH) * 0.5f
            dstRect.set(left, top, left + drawW, top + drawH)

            val save = canvas.save()
            canvas.clipRect(b)
            canvas.drawRect(b, fallbackPaint)
            canvas.drawBitmap(bmp, null, dstRect, paint)
            canvas.drawRect(b, veilPaint)
            canvas.restoreToCount(save)
        }

        override fun setAlpha(alpha: Int) {
            paint.alpha = alpha
            invalidateSelf()
        }

        override fun setColorFilter(colorFilter: ColorFilter?) {
            paint.colorFilter = colorFilter
            invalidateSelf()
        }

        @Suppress("OVERRIDE_DEPRECATION")
        override fun getOpacity(): Int = PixelFormat.OPAQUE
    }

    private fun decodeSourceBitmap(context: Context, m: Int, maxDimPx: Int): Bitmap? {
        return try {
            when (m) {
                MODE_CUSTOM -> {
                    val file = customFile(context)
                    if (!file.exists()) {
                        null
                    } else {
                        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                        BitmapFactory.decodeFile(file.absolutePath, bounds)
                        val opts = BitmapFactory.Options().apply {
                            inSampleSize = computeInSampleSize(bounds.outWidth, bounds.outHeight, maxDimPx)
                            inPreferredConfig = Bitmap.Config.ARGB_8888
                        }
                        BitmapFactory.decodeFile(file.absolutePath, opts)
                    }
                }
                MODE_ARCH -> decodePresetDrawable(context, R.drawable.bg_preset_arch, maxDimPx)
                MODE_MIST -> decodePresetDrawable(context, R.drawable.bg_preset_mist, maxDimPx)
                else -> null
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun decodePresetDrawable(context: Context, resId: Int, maxDimPx: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeResource(context.resources, resId, bounds)
        val opts = BitmapFactory.Options().apply {
            inSampleSize = computeInSampleSize(bounds.outWidth, bounds.outHeight, maxDimPx)
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        return BitmapFactory.decodeResource(context.resources, resId, opts)
    }

    private fun readExifOrientation(context: Context, uri: Uri): Int {
        return try {
            context.contentResolver.openInputStream(uri)?.use { stream ->
                ExifInterface(stream).getAttributeInt(
                    ExifInterface.TAG_ORIENTATION,
                    ExifInterface.ORIENTATION_NORMAL
                )
            } ?: ExifInterface.ORIENTATION_NORMAL
        } catch (_: Throwable) {
            ExifInterface.ORIENTATION_NORMAL
        }
    }

    private fun applyExifOrientation(bitmap: Bitmap, orientation: Int): Bitmap {
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.setScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.setRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> {
                matrix.setRotate(180f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.setRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.setRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.setRotate(-90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.setRotate(-90f)
            else -> return bitmap
        }
        return Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
    }

    private fun scaleToMaxDimensionCopy(bitmap: Bitmap, maxDim: Int): Bitmap {
        val longest = max(bitmap.width, bitmap.height)
        if (longest <= maxDim || longest <= 0) {
            return bitmap.copy(Bitmap.Config.ARGB_8888, true)
        }
        val ratio = maxDim.toFloat() / longest.toFloat()
        val w = max(1, (bitmap.width * ratio).roundToInt())
        val h = max(1, (bitmap.height * ratio).roundToInt())
        return Bitmap.createScaledBitmap(bitmap, w, h, true)
    }

    private fun scaleToMaxDimension(bitmap: Bitmap, maxDim: Int): Bitmap {
        val longest = max(bitmap.width, bitmap.height)
        if (longest <= maxDim || longest <= 0) return bitmap
        val ratio = maxDim.toFloat() / longest.toFloat()
        val w = max(1, (bitmap.width * ratio).roundToInt())
        val h = max(1, (bitmap.height * ratio).roundToInt())
        return Bitmap.createScaledBitmap(bitmap, w, h, true)
    }

    private fun computeInSampleSize(w: Int, h: Int, maxDim: Int): Int {
        var sample = 1
        while (w / sample > maxDim || h / sample > maxDim) {
            sample *= 2
        }
        return sample
    }

    private fun customFile(context: Context): File = File(context.filesDir, CUSTOM_FILE)

    private fun hasCustomImageFile(context: Context): Boolean = customFile(context).exists()

    private fun notifyChanged() {
        for (l in listeners) l.onBackgroundChanged()
    }
}
