package com.dsh.bilinative.theme

import android.content.Context
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.media.ExifInterface
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.View
import android.widget.ImageView
import androidx.core.graphics.ColorUtils
import com.dsh.bilinative.R
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.theme.BvTheme.ColorRole
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.CopyOnWriteArraySet
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Custom browse background & dim/blur manager matching iOS `BNBackgroundManager`:
 * - Default mode: [MODE_MIST] (`云雾远山` curated misty ridge preset)
 * - Presets: [MODE_MIST] (`云雾远山`), [MODE_ARCH] (`静谧光影`), [MODE_SOLID] (`纯色默认`), [MODE_CUSTOM] (`相册自选`)
 * - Dim veil slider `[0.45..0.92]` (default `0.72f`, +0.08f on light theme capped at 0.94f)
 * - Soft blur toggle backed by 3-pass Rust `bili_blur_rgba_in_place` (`BiliCore.blurBitmapInPlace`)
 * - EXIF-aware custom image import resized up to 2048px and saved as JPEG 84%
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
    private const val MAX_DIM_PX = 1280
    private const val MAX_IMPORT_PX = 2048
    private const val THUMB_MAX_PX = 320

    fun interface Listener {
        fun onBackgroundChanged()
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val listeners = CopyOnWriteArraySet<Listener>()
    private var appContext: Context? = null
    private var prefs: SharedPreferences? = null

    private var cachedKey: String = ""
    private var cachedBitmap: Bitmap? = null
    private val thumbnailCache = HashMap<Int, Bitmap>()
    private var _mode: Int = MODE_MIST
    private var _dimLevel: Float = DEFAULT_DIM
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
    }

    var mode: Int
        get() = _mode
        set(value) {
            val ctx = appContext
            if (value == MODE_CUSTOM && (ctx == null || !hasCustomImageFile(ctx))) return
            val clamped = value.coerceIn(MODE_SOLID, MODE_CUSTOM)
            if (_mode == clamped) return
            _mode = clamped
            invalidateCaches()
            prefs?.edit()?.putInt(KEY_MODE, clamped)?.apply()
            notifyChanged()
        }

    var dimLevel: Float
        get() = _dimLevel
        set(value) {
            val clamped = value.coerceIn(MIN_DIM, MAX_DIM)
            if (abs(_dimLevel - clamped) < 0.005f) return
            _dimLevel = clamped
            invalidateCaches()
            prefs?.edit()?.putFloat(KEY_DIM, clamped)?.apply()
            notifyChanged()
        }

    var blurEnabled: Boolean
        get() = _blurEnabled
        set(value) {
            if (_blurEnabled == value) return
            _blurEnabled = value
            invalidateCaches()
            prefs?.edit()?.putBoolean(KEY_BLUR, value)?.apply()
            notifyChanged()
        }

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
        invalidateCaches()
        prefs?.edit()
            ?.putFloat(KEY_DIM, DEFAULT_DIM)
            ?.putBoolean(KEY_BLUR, false)
            ?.putInt(KEY_MODE, MODE_MIST)
            ?.apply()
        notifyChanged()
    }

    fun previewThumbnailForMode(context: Context, m: Int): Bitmap? {
        if (m == MODE_SOLID) return null
        thumbnailCache[m]?.takeIf { !it.isRecycled }?.let { return it }
        val bmp = decodeSourceBitmap(context, m, THUMB_MAX_PX) ?: return null
        thumbnailCache[m] = bmp
        return bmp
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
                    _mode = MODE_CUSTOM
                    invalidateCaches()
                    prefs?.edit()?.putInt(KEY_MODE, MODE_CUSTOM)?.apply()
                    notifyChanged()
                }
                onDone(ok)
            }
        }.start()
    }

    fun applyToView(imageView: ImageView) {
        val m = _mode
        if (m == MODE_SOLID) {
            imageView.setImageDrawable(null)
            imageView.visibility = View.GONE
            return
        }
        val dark = BvTheme.isDark
        val applyBlur = _blurEnabled && !BvTheme.reduceTransparency
        val dimPct = (_dimLevel * 100f).roundToInt()
        val key = "$m:$dark:$dimPct:$applyBlur"
        val bmp = if (cachedKey == key && cachedBitmap != null && !cachedBitmap!!.isRecycled) {
            cachedBitmap
        } else {
            val baked = bakeWallpaper(imageView.context, m, dark, applyBlur)
            if (baked != null) {
                cachedKey = key
                cachedBitmap = baked
            }
            baked
        }
        if (bmp != null) {
            imageView.setImageBitmap(bmp)
            imageView.visibility = View.VISIBLE
        } else {
            imageView.setImageDrawable(null)
            imageView.visibility = View.GONE
        }
    }

    fun bakePreviewBitmap(context: Context, outWidthPx: Int, outHeightPx: Int, dark: Boolean): Bitmap? {
        if (_mode == MODE_SOLID || outWidthPx < 8 || outHeightPx < 8) return null
        val applyBlur = _blurEnabled && !BvTheme.reduceTransparency
        val src = decodeSourceBitmap(context, _mode, if (applyBlur) 420 else 720) ?: return null
        return bakeOntoSize(src, outWidthPx, outHeightPx, dark, applyBlur, blurRadius = 10)
    }

    private fun bakeWallpaper(context: Context, m: Int, dark: Boolean, applyBlur: Boolean): Bitmap? {
        val maxSide = if (applyBlur) 640 else MAX_DIM_PX
        val src = decodeSourceBitmap(context, m, maxSide) ?: return null
        return bakeOntoSize(src, src.width, src.height, dark, applyBlur, blurRadius = 12)
    }

    private fun bakeOntoSize(
        source: Bitmap,
        outW: Int,
        outH: Int,
        dark: Boolean,
        applyBlur: Boolean,
        blurRadius: Int,
    ): Bitmap? {
        val w = max(4, outW)
        val h = max(4, outH)
        val out = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val srcW = max(1f, source.width.toFloat())
        val srcH = max(1f, source.height.toFloat())
        val fillScale = max(w / srcW, h / srcH)
        val drawW = srcW * fillScale
        val drawH = srcH * fillScale
        val left = (w - drawW) * 0.5f
        val top = (h - drawH) * 0.5f
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        canvas.drawBitmap(source, null, RectF(left, top, left + drawW, top + drawH), paint)
        source.recycle()

        if (applyBlur) {
            BiliCore.blurBitmapInPlace(out, blurRadius)
        }

        val veilColor = BvTheme.color(ColorRole.BackgroundVeil, dark)
        val veilAlpha = (effectiveVeilAlpha(dark) * 255f).roundToInt().coerceIn(0, 255)
        val veilPaint = Paint().apply {
            color = ColorUtils.setAlphaComponent(veilColor, veilAlpha)
        }
        canvas.drawRect(0f, 0f, w.toFloat(), h.toFloat(), veilPaint)
        return out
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

    private fun invalidateCaches() {
        cachedKey = ""
        cachedBitmap = null
    }

    private fun notifyChanged() {
        for (l in listeners) l.onBackgroundChanged()
    }
}
