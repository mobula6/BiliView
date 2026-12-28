package com.dsh.bilinative.net

import android.content.ComponentCallbacks2
import android.content.Context
import android.content.res.Resources
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.os.SystemClock
import android.util.LruCache
import android.view.animation.DecelerateInterpolator
import android.widget.ImageView
import com.dsh.bilinative.R
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.theme.BvTheme
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.ConnectionPool
import okhttp3.Dispatcher
import okhttp3.Dns
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.FileOutputStream
import java.net.Inet4Address
import java.net.InetAddress
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

interface BvImageDisposable {
    fun dispose()
}

/**
 * Lightweight OkHttp + BitmapFactory image loader replacing Coil:
 * - Zero Coil/Coroutines-image reflection/dependency bloat (~600 KB smaller DEX)
 * - 20 MB hard-capped SHA-256 disk LRU cache
 * - Memory bitmap LRU + 128 hot cover/avatar Drawable LRU cache
 * - Off-thread inSampleSize decode + anti-aliased BitmapShader rounded/circle transform
 */
object BvImageLoader {
    private const val DISK_CAP_BYTES = 48L * 1024L * 1024L
    private val TAG_REQUEST_ID = R.id.bv_image_req_id
    private const val DNS_TTL_MS = 5L * 60L * 1000L

    private lateinit var appContext: Context
    private lateinit var appResources: Resources
    private lateinit var diskCacheDir: File
    private val imageClientLock = Any()
    @Volatile
    private var _imageClient: OkHttpClient? = null
    @Volatile
    private var diskDirEnsured = false

    private val visibleScope = CoroutineScope(SupervisorJob() + Dispatchers.IO.limitedParallelism(10))
    private val commentMediaScope = CoroutineScope(SupervisorJob() + Dispatchers.IO.limitedParallelism(8))
    private val downloadScope = CoroutineScope(SupervisorJob() + Dispatchers.IO.limitedParallelism(16))
    private val prefetchScope = CoroutineScope(SupervisorJob() + Dispatchers.IO.limitedParallelism(3))
    private val inFlightDownloads = ConcurrentHashMap<String, Deferred<ByteArray?>>()
    private val dnsCache = ConcurrentHashMap<String, Pair<Long, List<InetAddress>>>()
    private val nextRequestSeq = AtomicLong(1L)
    private val lastTrimAtMs = AtomicLong(0L)
    private val trimmingDisk = AtomicBoolean(false)
    private val fadeInInterpolator = DecelerateInterpolator()

    /**
     * Zero-probe passive EWMA CDN router across Bilibili interchangeable `/bfs/` mirrors
     * (`i0/i1/i2.hdslb.com`): samples each healthy host lazily using real image requests, then routes
     * to the lowest-latency healthy host for HTTP/2 multiplexing + 1-shot alternate-host failover.
     */
    private object BvImageCdnSelector {
        private val HOSTS = arrayOf("i0.hdslb.com", "i1.hdslb.com", "i2.hdslb.com")
        private const val COOLDOWN_MS = 30_000L
        private val lock = Any()
        private val ewmaMs = DoubleArray(HOSTS.size)
        private val samples = IntArray(HOSTS.size)
        private val failUntilMs = LongArray(HOSTS.size)
        private var rrIdx = 0

        fun rewriteHost(url: String, forcedHost: String? = null): Pair<String, String?> {
            if (!url.startsWith("https://")) return url to null
            val slashIdx = url.indexOf('/', startIndex = 8)
            if (slashIdx <= 8) return url to null
            val origHost = url.substring(8, slashIdx)
            val path = url.substring(slashIdx)
            if (!path.startsWith("/bfs/")) return url to null
            if (HOSTS.none { it.equals(origHost, ignoreCase = true) }) return url to null

            val targetHost = forcedHost ?: pickBestHost(origHost)
            val rewritten = if (targetHost.equals(origHost, ignoreCase = true)) {
                url
            } else {
                "https://$targetHost$path"
            }
            return rewritten to targetHost
        }

        private fun pickBestHost(fallbackHost: String): String {
            val now = System.currentTimeMillis()
            synchronized(lock) {
                for (step in HOSTS.indices) {
                    val idx = (rrIdx + step) % HOSTS.size
                    if (failUntilMs[idx] <= now && samples[idx] == 0) {
                        rrIdx = (idx + 1) % HOSTS.size
                        return HOSTS[idx]
                    }
                }
                var bestIdx = -1
                var bestMs = Double.MAX_VALUE
                for (i in HOSTS.indices) {
                    if (failUntilMs[i] > now) continue
                    val score = if (samples[i] > 0) ewmaMs[i] else 9999.0
                    if (score < bestMs) {
                        bestMs = score
                        bestIdx = i
                    }
                }
                return if (bestIdx >= 0) HOSTS[bestIdx] else fallbackHost
            }
        }

        fun pickAlternateHost(failedHost: String?): String? {
            val now = System.currentTimeMillis()
            synchronized(lock) {
                var bestIdx = -1
                var bestMs = Double.MAX_VALUE
                for (i in HOSTS.indices) {
                    if (HOSTS[i].equals(failedHost, ignoreCase = true)) continue
                    if (failUntilMs[i] > now) continue
                    val score = if (samples[i] > 0) ewmaMs[i] else 100.0
                    if (score < bestMs) {
                        bestMs = score
                        bestIdx = i
                    }
                }
                if (bestIdx >= 0) return HOSTS[bestIdx]
                return HOSTS.firstOrNull { !it.equals(failedHost, ignoreCase = true) }
            }
        }

        fun recordSuccess(host: String?, elapsedMs: Long) {
            if (host == null) return
            val clamped = elapsedMs.coerceIn(1L, 8000L).toDouble()
            synchronized(lock) {
                val idx = HOSTS.indexOfFirst { it.equals(host, ignoreCase = true) }
                if (idx < 0) return
                failUntilMs[idx] = 0L
                ewmaMs[idx] = if (samples[idx] == 0) clamped else ewmaMs[idx] * 0.75 + clamped * 0.25
                samples[idx] = (samples[idx] + 1).coerceAtMost(1_000_000)
            }
        }

        fun recordFailure(host: String?) {
            if (host == null) return
            val until = System.currentTimeMillis() + COOLDOWN_MS
            synchronized(lock) {
                val idx = HOSTS.indexOfFirst { it.equals(host, ignoreCase = true) }
                if (idx < 0) return
                failUntilMs[idx] = until
            }
        }
    }

    // Byte-bounded hot drawable cache so strong BitmapDrawable references never bypass bitmapCache cap
    private val hotDrawables: LruCache<String, Drawable> by lazy {
        val maxKb = (Runtime.getRuntime().maxMemory() / 1024L).toInt().coerceAtLeast(16384)
        val capKb = if (BvTheme.isLowRamDevice) min(maxKb / 16, 10 * 1024) else min(maxKb / 12, 24 * 1024)
        object : LruCache<String, Drawable>(capKb.coerceAtLeast(2048)) {
            override fun sizeOf(key: String, value: Drawable): Int {
                val bmp = (value as? BitmapDrawable)?.bitmap
                return if (bmp != null && !bmp.isRecycled) {
                    (bmp.allocationByteCount / 1024).coerceAtLeast(1)
                } else {
                    1
                }
            }
        }
    }

    private val thumbUrlCache = LruCache<String, String>(512)

    private val bitmapCache: LruCache<String, Bitmap> by lazy {
        val maxKb = (Runtime.getRuntime().maxMemory() / 1024L).toInt().coerceAtLeast(16384)
        val capKb = if (BvTheme.isLowRamDevice) min(maxKb / 9, 20 * 1024) else min(maxKb / 7, 44 * 1024)
        object : LruCache<String, Bitmap>(capKb.coerceAtLeast(4096)) {
            override fun sizeOf(key: String, value: Bitmap): Int = (value.allocationByteCount / 1024).coerceAtLeast(1)
        }
    }

    fun init(context: Context) {
        if (::appContext.isInitialized) return
        val app = context.applicationContext
        appContext = app
        appResources = app.resources
        diskCacheDir = File(app.cacheDir, "image_cache")
        prefetchScope.launch {
            ensureDiskCacheDir()
            getImageClient()
            trimDiskCacheIfNeeded(force = true)
        }
    }

    private fun ensureDiskCacheDir(): File {
        if (!diskDirEnsured) {
            synchronized(imageClientLock) {
                if (!diskDirEnsured) {
                    diskCacheDir.mkdirs()
                    diskDirEnsured = true
                }
            }
        }
        return diskCacheDir
    }

    private fun getImageClient(): OkHttpClient {
        val existing = _imageClient
        if (existing != null) return existing
        synchronized(imageClientLock) {
            _imageClient?.let { return it }
            val imageDispatcher = Dispatcher().apply {
                maxRequests = 64
                maxRequestsPerHost = 24
            }
            val ipv4CachedDns = object : Dns {
                override fun lookup(hostname: String): List<InetAddress> {
                    val now = System.currentTimeMillis()
                    dnsCache[hostname]?.let { (ts, addrs) ->
                        if (now - ts < DNS_TTL_MS && addrs.isNotEmpty()) return addrs
                    }
                    val raw = Dns.SYSTEM.lookup(hostname)
                    val sorted = if (raw.size > 1) {
                        val v4 = raw.filterIsInstance<Inet4Address>()
                        val other = raw.filter { it !is Inet4Address }
                        if (v4.isNotEmpty()) v4 + other else raw
                    } else {
                        raw
                    }
                    if (sorted.isNotEmpty()) {
                        dnsCache[hostname] = now to sorted
                    }
                    return sorted
                }
            }
            val built = BvHttpClient.cdnClient.newBuilder()
                .dns(ipv4CachedDns)
                .dispatcher(imageDispatcher)
                .connectionPool(ConnectionPool(20, 5, TimeUnit.MINUTES))
                .addInterceptor { chain ->
                    val req = chain.request().newBuilder()
                        .header("Referer", BvHttpClient.REFERER)
                        .header("User-Agent", BvHttpClient.USER_AGENT)
                        .build()
                    chain.proceed(req)
                }
                .build()
            _imageClient = built
            return built
        }
    }

    private fun ensureInitialized(context: Context) {
        if (!::appContext.isInitialized) {
            init(context)
        }
    }

    private fun optimizedCoverUrl(rawUrl: String, widthPx: Int, heightPx: Int): String {
        val norm = BiliModels.normalizeHttps(rawUrl)
        if (norm.isBlank() || widthPx <= 0 || heightPx <= 0) return norm
        val memoKey = "$norm|$widthPx|$heightPx"
        thumbUrlCache.get(memoKey)?.let { return it }
        val formatted = try {
            BiliCore.formatThumbUrl(norm, widthPx, heightPx) ?: norm
        } catch (_: Throwable) {
            norm
        }
        thumbUrlCache.put(memoKey, formatted)
        return formatted
    }

    private fun optimizedAvatarUrl(rawUrl: String): String {
        val norm = BiliModels.normalizeHttps(rawUrl)
        if (norm.isBlank()) return norm
        val memoKey = "$norm|96|96"
        thumbUrlCache.get(memoKey)?.let { return it }
        val formatted = try {
            BiliCore.formatThumbUrl(norm, 96, 96) ?: norm
        } catch (_: Throwable) {
            norm
        }
        thumbUrlCache.put(memoKey, formatted)
        return formatted
    }

    private fun optimizedWidthUrl(rawUrl: String, maxWidthPx: Int): String {
        val norm = BiliModels.normalizeHttps(rawUrl)
        if (norm.isBlank() || maxWidthPx <= 0) return norm
        val memoKey = "$norm|$maxWidthPx|0"
        thumbUrlCache.get(memoKey)?.let { return it }
        val formatted = try {
            BiliCore.formatThumbUrl(norm, maxWidthPx, 0) ?: norm
        } catch (_: Throwable) {
            norm
        }
        thumbUrlCache.put(memoKey, formatted)
        return formatted
    }

    private fun canonicalCoverNeedle(rawUrl: String): String {
        val norm = BiliModels.normalizeHttps(rawUrl).trim()
        if (norm.isBlank()) return ""
        val atIdx = norm.indexOf('@')
        val base = if (atIdx > 0) norm.substring(0, atIdx) else norm
        val bfsIdx = base.indexOf("/bfs/")
        return if (bfsIdx >= 0) base.substring(bfsIdx) else base
    }

    fun findCachedCoverDrawable(rawUrl: String): Drawable? {
        if (!::appContext.isInitialized || rawUrl.isBlank()) return null
        val needle = canonicalCoverNeedle(rawUrl)
        if (needle.isBlank()) return null

        var bestHot: Drawable? = null
        var bestHotArea = -1L
        for ((key, drawable) in hotDrawables.snapshot()) {
            if (!key.endsWith("|0") || !key.contains(needle)) continue
            val bmp = (drawable as? BitmapDrawable)?.bitmap
            if (bmp != null && bmp.isRecycled) continue
            val area = if (bmp != null) {
                bmp.width.toLong() * bmp.height.toLong()
            } else {
                drawable.intrinsicWidth.toLong().coerceAtLeast(1L) * drawable.intrinsicHeight.toLong().coerceAtLeast(1L)
            }
            if (area > bestHotArea) {
                bestHotArea = area
                bestHot = drawable
            }
        }
        if (bestHot != null) return bestHot

        var bestBmp: Bitmap? = null
        var bestBmpArea = -1L
        for ((key, bmp) in bitmapCache.snapshot()) {
            if (!key.endsWith("|0") || !key.contains(needle) || bmp.isRecycled) continue
            val area = bmp.width.toLong() * bmp.height.toLong()
            if (area > bestBmpArea) {
                bestBmpArea = area
                bestBmp = bmp
            }
        }
        return bestBmp?.let { BitmapDrawable(appResources, it) }
    }

    fun loadCover(
        imageView: ImageView,
        rawUrl: String,
        widthPx: Int = 0,
        heightPx: Int = 0,
        cornerRadiusPx: Float = 0f,
        placeholder: Drawable? = null,
        fadeInMs: Long = 180L,
    ): BvImageDisposable? {
        if (rawUrl.isBlank()) {
            imageView.animate().cancel()
            imageView.alpha = 1f
            imageView.setTag(TAG_REQUEST_ID, null)
            imageView.setImageDrawable(placeholder)
            return null
        }
        ensureInitialized(imageView.context)

        val url = optimizedCoverUrl(rawUrl, widthPx, heightPx)
        val rawFallback = BiliModels.normalizeHttps(rawUrl)
        val cacheKey = "$url|${widthPx}x${heightPx}|${cornerRadiusPx.toInt()}"

        hotDrawables.get(cacheKey)?.let { cached ->
            imageView.animate().cancel()
            imageView.alpha = 1f
            imageView.setTag(TAG_REQUEST_ID, null)
            imageView.setImageDrawable(cached)
            return null
        }
        bitmapCache.get(cacheKey)?.takeIf { !it.isRecycled }?.let { bmp ->
            val d = BitmapDrawable(appResources, bmp)
            hotDrawables.put(cacheKey, d)
            imageView.animate().cancel()
            imageView.alpha = 1f
            imageView.setTag(TAG_REQUEST_ID, null)
            imageView.setImageDrawable(d)
            return null
        }

        imageView.animate().cancel()
        imageView.alpha = 1f
        imageView.setImageDrawable(placeholder)
        val reqId = nextRequestSeq.getAndIncrement()
        imageView.setTag(TAG_REQUEST_ID, reqId)
        val disposed = AtomicBoolean(false)

        val job = visibleScope.launch {
            val bmp = fetchAndDecodeBitmap(
                url = url,
                cacheKey = cacheKey,
                targetW = widthPx,
                targetH = heightPx,
                cornerRadiusPx = cornerRadiusPx,
                circleCrop = false,
                fallbackRawUrl = rawFallback,
            )
            withContext(Dispatchers.Main.immediate) {
                if (disposed.get() || imageView.getTag(TAG_REQUEST_ID) != reqId) return@withContext
                if (bmp != null && !bmp.isRecycled) {
                    val d = BitmapDrawable(appResources, bmp)
                    hotDrawables.put(cacheKey, d)
                    if (fadeInMs > 0L && !BvTheme.reduceMotion && imageView.isAttachedToWindow) {
                        imageView.animate().cancel()
                        imageView.alpha = 0f
                        imageView.setImageDrawable(d)
                        imageView.animate()
                            .alpha(1f)
                            .setDuration(fadeInMs)
                            .setInterpolator(fadeInInterpolator)
                            .start()
                    } else {
                        imageView.alpha = 1f
                        imageView.setImageDrawable(d)
                    }
                } else if (placeholder != null) {
                    imageView.alpha = 1f
                    imageView.setImageDrawable(placeholder)
                }
            }
        }

        return object : BvImageDisposable {
            override fun dispose() {
                disposed.set(true)
                if (imageView.getTag(TAG_REQUEST_ID) == reqId) {
                    imageView.setTag(TAG_REQUEST_ID, null)
                }
                job.cancel()
            }
        }
    }

    fun prefetchCover(
        context: Context,
        rawUrl: String,
        widthPx: Int,
        heightPx: Int,
        cornerRadiusPx: Float,
    ) {
        if (rawUrl.isBlank()) return
        ensureInitialized(context)
        val url = optimizedCoverUrl(rawUrl, widthPx, heightPx)
        val rawFallback = BiliModels.normalizeHttps(rawUrl)
        val cacheKey = "$url|${widthPx}x${heightPx}|${cornerRadiusPx.toInt()}"
        if (hotDrawables.get(cacheKey) != null || bitmapCache.get(cacheKey) != null) return

        prefetchScope.launch {
            val bmp = fetchAndDecodeBitmap(url, cacheKey, widthPx, heightPx, cornerRadiusPx, circleCrop = false, fallbackRawUrl = rawFallback)
            if (bmp != null && !bmp.isRecycled) {
                hotDrawables.put(cacheKey, BitmapDrawable(appResources, bmp))
            }
        }
    }

    fun prefetchAvatar(context: Context, rawUrl: String) {
        if (rawUrl.isBlank()) return
        ensureInitialized(context)
        val url = optimizedAvatarUrl(rawUrl)
        val rawFallback = BiliModels.normalizeHttps(rawUrl)
        val cacheKey = "$url|96x96|circle"
        if (hotDrawables.get(cacheKey) != null || bitmapCache.get(cacheKey) != null) return

        prefetchScope.launch {
            val bmp = fetchAndDecodeBitmap(url, cacheKey, 96, 96, cornerRadiusPx = 0f, circleCrop = true, fallbackRawUrl = rawFallback)
            if (bmp != null && !bmp.isRecycled) {
                hotDrawables.put(cacheKey, BitmapDrawable(appResources, bmp))
            }
        }
    }

    fun loadAvatar(imageView: ImageView, rawUrl: String): BvImageDisposable? {
        if (rawUrl.isBlank()) {
            imageView.setTag(TAG_REQUEST_ID, null)
            imageView.setImageDrawable(null)
            return null
        }
        ensureInitialized(imageView.context)
        val url = optimizedAvatarUrl(rawUrl)
        val rawFallback = BiliModels.normalizeHttps(rawUrl)
        val cacheKey = "$url|96x96|circle"
        hotDrawables.get(cacheKey)?.let { cached ->
            imageView.setTag(TAG_REQUEST_ID, null)
            imageView.setImageDrawable(cached)
            return null
        }
        bitmapCache.get(cacheKey)?.takeIf { !it.isRecycled }?.let { bmp ->
            val d = BitmapDrawable(appResources, bmp)
            hotDrawables.put(cacheKey, d)
            imageView.setTag(TAG_REQUEST_ID, null)
            imageView.setImageDrawable(d)
            return null
        }

        imageView.setImageDrawable(null)
        val reqId = nextRequestSeq.getAndIncrement()
        imageView.setTag(TAG_REQUEST_ID, reqId)
        val disposed = AtomicBoolean(false)

        val job = commentMediaScope.launch {
            val bmp = fetchAndDecodeBitmap(url, cacheKey, 96, 96, cornerRadiusPx = 0f, circleCrop = true, fallbackRawUrl = rawFallback)
            withContext(Dispatchers.Main.immediate) {
                if (disposed.get() || imageView.getTag(TAG_REQUEST_ID) != reqId) return@withContext
                if (bmp != null && !bmp.isRecycled) {
                    val d = BitmapDrawable(appResources, bmp)
                    hotDrawables.put(cacheKey, d)
                    imageView.setImageDrawable(d)
                }
            }
        }

        return object : BvImageDisposable {
            override fun dispose() {
                disposed.set(true)
                if (imageView.getTag(TAG_REQUEST_ID) == reqId) {
                    imageView.setTag(TAG_REQUEST_ID, null)
                }
                job.cancel()
            }
        }
    }

    fun loadCommentThumb(
        imageView: ImageView,
        rawUrl: String,
        thumbPx: Int,
        cornerRadiusPx: Float,
        placeholder: Drawable? = null,
    ): BvImageDisposable? {
        if (rawUrl.isBlank()) {
            imageView.setTag(TAG_REQUEST_ID, null)
            imageView.setImageDrawable(placeholder)
            return null
        }
        ensureInitialized(imageView.context)
        val url = optimizedCoverUrl(rawUrl, thumbPx, thumbPx)
        val rawFallback = BiliModels.normalizeHttps(rawUrl)
        val cacheKey = "$url|${thumbPx}x${thumbPx}|${cornerRadiusPx.toInt()}"

        hotDrawables.get(cacheKey)?.let { cached ->
            imageView.setTag(TAG_REQUEST_ID, null)
            imageView.setImageDrawable(cached)
            return null
        }
        bitmapCache.get(cacheKey)?.takeIf { !it.isRecycled }?.let { bmp ->
            val d = BitmapDrawable(appResources, bmp)
            hotDrawables.put(cacheKey, d)
            imageView.setTag(TAG_REQUEST_ID, null)
            imageView.setImageDrawable(d)
            return null
        }

        imageView.setImageDrawable(placeholder)
        val reqId = nextRequestSeq.getAndIncrement()
        imageView.setTag(TAG_REQUEST_ID, reqId)
        val disposed = AtomicBoolean(false)
        val job = commentMediaScope.launch {
            val bmp = fetchAndDecodeBitmap(url, cacheKey, thumbPx, thumbPx, cornerRadiusPx, circleCrop = false, fallbackRawUrl = rawFallback)
            withContext(Dispatchers.Main.immediate) {
                if (disposed.get() || imageView.getTag(TAG_REQUEST_ID) != reqId) return@withContext
                if (bmp != null && !bmp.isRecycled) {
                    val d = BitmapDrawable(appResources, bmp)
                    hotDrawables.put(cacheKey, d)
                    imageView.setImageDrawable(d)
                }
            }
        }
        return object : BvImageDisposable {
            override fun dispose() {
                disposed.set(true)
                if (imageView.getTag(TAG_REQUEST_ID) == reqId) {
                    imageView.setTag(TAG_REQUEST_ID, null)
                }
                job.cancel()
            }
        }
    }

    fun prefetchCommentThumb(context: Context, rawUrl: String, thumbPx: Int, cornerRadiusPx: Float) {
        if (rawUrl.isBlank()) return
        ensureInitialized(context)
        val url = optimizedCoverUrl(rawUrl, thumbPx, thumbPx)
        val rawFallback = BiliModels.normalizeHttps(rawUrl)
        val cacheKey = "$url|${thumbPx}x${thumbPx}|${cornerRadiusPx.toInt()}"
        if (hotDrawables.get(cacheKey) != null || bitmapCache.get(cacheKey) != null) return

        prefetchScope.launch {
            val bmp = fetchAndDecodeBitmap(url, cacheKey, thumbPx, thumbPx, cornerRadiusPx, circleCrop = false, fallbackRawUrl = rawFallback)
            if (bmp != null && !bmp.isRecycled) {
                hotDrawables.put(cacheKey, BitmapDrawable(appResources, bmp))
            }
        }
    }

    fun fetchEmojiDrawable(
        context: Context,
        rawUrl: String,
        sizePx: Int,
        onResult: (Drawable?) -> Unit,
    ): BvImageDisposable {
        val disposed = AtomicBoolean(false)
        if (rawUrl.isBlank()) {
            onResult(null)
            return object : BvImageDisposable { override fun dispose() { disposed.set(true) } }
        }
        ensureInitialized(context)
        val url = optimizedCoverUrl(rawUrl, 64, 64)
        val cacheKey = "$url|${sizePx}x${sizePx}|emoji"
        hotDrawables.get(cacheKey)?.let { cached ->
            onResult(cached)
            return object : BvImageDisposable { override fun dispose() { disposed.set(true) } }
        }
        bitmapCache.get(cacheKey)?.takeIf { !it.isRecycled }?.let { bmp ->
            val d = BitmapDrawable(appResources, bmp)
            hotDrawables.put(cacheKey, d)
            onResult(d)
            return object : BvImageDisposable { override fun dispose() { disposed.set(true) } }
        }
        val job = commentMediaScope.launch {
            val bmp = fetchAndDecodeBitmap(url, cacheKey, sizePx, sizePx, cornerRadiusPx = 0f, circleCrop = false)
            val drawable = if (bmp != null && !bmp.isRecycled) {
                BitmapDrawable(appResources, bmp).also { hotDrawables.put(cacheKey, it) }
            } else null
            withContext(Dispatchers.Main.immediate) {
                if (!disposed.get()) onResult(drawable)
            }
        }
        return object : BvImageDisposable {
            override fun dispose() {
                disposed.set(true)
                job.cancel()
            }
        }
    }

    private fun isSquareCropCacheKey(key: String): Boolean {
        if (key.contains("_1c") || key.contains("|circle") || key.contains("|emoji")) return true
        val firstPipe = key.indexOf('|')
        if (firstPipe < 0) return false
        val secondPipe = key.indexOf('|', firstPipe + 1)
        if (secondPipe <= firstPipe + 1) return false
        val dim = key.substring(firstPipe + 1, secondPipe)
        val xIdx = dim.indexOf('x')
        if (xIdx <= 0) return false
        val w = dim.substring(0, xIdx).toIntOrNull() ?: return false
        val h = dim.substring(xIdx + 1).toIntOrNull() ?: return false
        return w > 0 && w == h
    }

    fun getCachedPreviewDrawable(rawUrl: String): Drawable? {
        if (rawUrl.isBlank()) return null
        val norm = BiliModels.normalizeHttps(rawUrl)
        val snapHot = hotDrawables.snapshot()
        for ((k, d) in snapHot) {
            if (k.startsWith(norm) && k.endsWith("|viewer")) return d
        }
        val snapBmp = bitmapCache.snapshot()
        for ((k, bmp) in snapBmp) {
            if (k.startsWith(norm) && k.endsWith("|viewer") && !bmp.isRecycled && ::appResources.isInitialized) {
                return BitmapDrawable(appResources, bmp)
            }
        }
        for ((k, d) in snapHot) {
            if (k.startsWith(norm) && !isSquareCropCacheKey(k)) return d
        }
        for ((k, bmp) in snapBmp) {
            if (k.startsWith(norm) && !isSquareCropCacheKey(k) && !bmp.isRecycled && ::appResources.isInitialized) {
                return BitmapDrawable(appResources, bmp)
            }
        }
        return null
    }

    fun prefetchViewerDrawable(context: Context, rawUrl: String, maxWidthPx: Int) {
        if (rawUrl.isBlank()) return
        ensureInitialized(context)
        val clampedW = maxWidthPx.coerceIn(640, 1440)
        val url = optimizedWidthUrl(rawUrl, clampedW)
        val rawFallback = BiliModels.normalizeHttps(rawUrl)
        val cacheKey = "$url|${clampedW}w|viewer"
        if (hotDrawables.get(cacheKey) != null || bitmapCache.get(cacheKey) != null) return

        prefetchScope.launch {
            val bmp = fetchAndDecodeBitmap(url, cacheKey, clampedW, 0, cornerRadiusPx = 0f, circleCrop = false, fallbackRawUrl = rawFallback)
            if (bmp != null && !bmp.isRecycled) {
                hotDrawables.put(cacheKey, BitmapDrawable(appResources, bmp))
            }
        }
    }

    fun fetchViewerDrawable(
        context: Context,
        rawUrl: String,
        maxWidthPx: Int,
        onResult: (Drawable?) -> Unit,
    ): BvImageDisposable {
        val disposed = AtomicBoolean(false)
        if (rawUrl.isBlank()) {
            onResult(null)
            return object : BvImageDisposable { override fun dispose() { disposed.set(true) } }
        }
        ensureInitialized(context)
        val clampedW = maxWidthPx.coerceIn(640, 1440)
        val url = optimizedWidthUrl(rawUrl, clampedW)
        val rawFallback = BiliModels.normalizeHttps(rawUrl)
        val cacheKey = "$url|${clampedW}w|viewer"
        hotDrawables.get(cacheKey)?.let { cached ->
            onResult(cached)
            return object : BvImageDisposable { override fun dispose() { disposed.set(true) } }
        }
        bitmapCache.get(cacheKey)?.takeIf { !it.isRecycled }?.let { bmp ->
            val d = BitmapDrawable(appResources, bmp)
            hotDrawables.put(cacheKey, d)
            onResult(d)
            return object : BvImageDisposable { override fun dispose() { disposed.set(true) } }
        }
        val job = commentMediaScope.launch {
            val bmp = fetchAndDecodeBitmap(url, cacheKey, clampedW, 0, cornerRadiusPx = 0f, circleCrop = false, fallbackRawUrl = rawFallback)
            val drawable = if (bmp != null && !bmp.isRecycled) {
                BitmapDrawable(appResources, bmp).also { hotDrawables.put(cacheKey, it) }
            } else null
            withContext(Dispatchers.Main.immediate) {
                if (!disposed.get()) onResult(drawable)
            }
        }
        return object : BvImageDisposable {
            override fun dispose() {
                disposed.set(true)
                job.cancel()
            }
        }
    }

    fun fetchDrawable(
        context: Context,
        rawUrl: String,
        widthPx: Int,
        heightPx: Int,
        onResult: (Drawable?) -> Unit,
    ): BvImageDisposable {
        val disposed = AtomicBoolean(false)
        if (rawUrl.isBlank()) {
            onResult(null)
            return object : BvImageDisposable {
                override fun dispose() {
                    disposed.set(true)
                }
            }
        }
        ensureInitialized(context)
        val url = BiliModels.normalizeHttps(rawUrl)
        val cacheKey = "$url|${widthPx}x${heightPx}|raw"
        bitmapCache.get(cacheKey)?.takeIf { !it.isRecycled }?.let { bmp ->
            onResult(BitmapDrawable(appResources, bmp))
            return object : BvImageDisposable {
                override fun dispose() {
                    disposed.set(true)
                }
            }
        }

        val job = visibleScope.launch {
            val bmp = fetchAndDecodeBitmap(url, cacheKey, widthPx, heightPx, cornerRadiusPx = 0f, circleCrop = false)
            val drawable = if (bmp != null && !bmp.isRecycled) BitmapDrawable(appResources, bmp) else null
            withContext(Dispatchers.Main.immediate) {
                if (!disposed.get()) onResult(drawable)
            }
        }

        return object : BvImageDisposable {
            override fun dispose() {
                disposed.set(true)
                job.cancel()
            }
        }
    }

    private suspend fun fetchAndDecodeBitmap(
        url: String,
        cacheKey: String,
        targetW: Int,
        targetH: Int,
        cornerRadiusPx: Float,
        circleCrop: Boolean,
        fallbackRawUrl: String? = null,
    ): Bitmap? {
        bitmapCache.get(cacheKey)?.takeIf { !it.isRecycled }?.let { return it }

        var bytes = readDiskBytes(url) ?: downloadAndStoreBytes(url, fallbackRawUrl) ?: return null
        bitmapCache.get(cacheKey)?.takeIf { !it.isRecycled }?.let { return it }
        var decoded = decodeSampledBitmap(
            bytes = bytes,
            reqW = targetW,
            reqH = targetH,
            preferRgb565 = BvTheme.isLowRamDevice && !circleCrop && cornerRadiusPx <= 0.5f,
        )
        if (decoded == null && !fallbackRawUrl.isNullOrBlank() && fallbackRawUrl != url) {
            bytes = downloadAndStoreBytes(fallbackRawUrl, null) ?: return null
            writeDiskBytes(url, bytes)
            decoded = decodeSampledBitmap(
                bytes = bytes,
                reqW = targetW,
                reqH = targetH,
                preferRgb565 = BvTheme.isLowRamDevice && !circleCrop && cornerRadiusPx <= 0.5f,
            )
        }
        val baseDecoded = decoded ?: return null

        val finalBmp = when {
            circleCrop -> transformCircle(baseDecoded, max(targetW, 128))
            cornerRadiusPx > 0.5f -> transformRoundedCenterCrop(baseDecoded, targetW, targetH, cornerRadiusPx)
            else -> baseDecoded
        }
        if (finalBmp !== baseDecoded && !baseDecoded.isRecycled) {
            baseDecoded.recycle()
        }
        bitmapCache.put(cacheKey, finalBmp)
        return finalBmp
    }

    private fun readDiskBytes(url: String): ByteArray? {
        val file = File(diskCacheDir, sha256Hex(url))
        if (!file.exists() || !file.isFile) return null
        return try {
            val now = System.currentTimeMillis()
            if (now - file.lastModified() > 600_000L) {
                file.setLastModified(now)
            }
            file.readBytes()
        } catch (_: Throwable) {
            null
        }
    }

    private suspend fun downloadAndStoreBytes(canonicalUrl: String, fallbackRawUrl: String? = null): ByteArray? {
        inFlightDownloads[canonicalUrl]?.let { existing ->
            return existing.await()
        }
        val fresh = downloadScope.async(start = CoroutineStart.LAZY) {
            downloadBytesWithFailover(canonicalUrl, fallbackRawUrl)
        }
        fresh.invokeOnCompletion {
            inFlightDownloads.remove(canonicalUrl, fresh)
        }
        val raced = inFlightDownloads.putIfAbsent(canonicalUrl, fresh)
        if (raced != null) {
            fresh.cancel()
            return raced.await()
        }
        return fresh.await()
    }

    private fun downloadBytesWithFailover(canonicalUrl: String, fallbackRawUrl: String?): ByteArray? {
        val (firstUrl, firstHost) = BvImageCdnSelector.rewriteHost(canonicalUrl)
        val firstResult = executeSingleDownload(firstUrl, firstHost)
        if (firstResult != null) {
            writeDiskBytes(canonicalUrl, firstResult)
            return firstResult
        }
        if (firstHost != null) {
            val altHost = BvImageCdnSelector.pickAlternateHost(firstHost)
            if (altHost != null) {
                val (altUrl, usedAlt) = BvImageCdnSelector.rewriteHost(canonicalUrl, altHost)
                val altResult = executeSingleDownload(altUrl, usedAlt)
                if (altResult != null) {
                    writeDiskBytes(canonicalUrl, altResult)
                    return altResult
                }
            }
        }
        if (!fallbackRawUrl.isNullOrBlank() && fallbackRawUrl != canonicalUrl) {
            val (rawUrl, rawHost) = BvImageCdnSelector.rewriteHost(fallbackRawUrl)
            val rawResult = executeSingleDownload(rawUrl, rawHost)
            if (rawResult != null) {
                writeDiskBytes(canonicalUrl, rawResult)
                return rawResult
            }
        }
        return null
    }

    private fun executeSingleDownload(url: String, trackedHost: String?): ByteArray? {
        val req = Request.Builder().url(url).build()
        val t0 = SystemClock.elapsedRealtime()
        return try {
            ensureDiskCacheDir()
            getImageClient().newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) {
                    if (resp.code >= 500 || resp.code == 429) {
                        BvImageCdnSelector.recordFailure(trackedHost)
                    }
                    return null
                }
                val bytes = resp.body?.bytes() ?: return null
                if (bytes.isEmpty()) return null
                BvImageCdnSelector.recordSuccess(trackedHost, SystemClock.elapsedRealtime() - t0)
                bytes
            }
        } catch (_: Throwable) {
            BvImageCdnSelector.recordFailure(trackedHost)
            null
        }
    }

    private fun writeDiskBytes(url: String, bytes: ByteArray) {
        val name = sha256Hex(url)
        val tmp = File(diskCacheDir, "$name.tmp")
        val dst = File(diskCacheDir, name)
        try {
            FileOutputStream(tmp).use { it.write(bytes) }
            if (!tmp.renameTo(dst)) {
                tmp.delete()
            }
            val now = System.currentTimeMillis()
            if (now - lastTrimAtMs.get() > 15_000L) {
                prefetchScope.launch { trimDiskCacheIfNeeded(force = false) }
            }
        } catch (_: Throwable) {
            tmp.delete()
        }
    }

    private fun decodeSampledBitmap(
        bytes: ByteArray,
        reqW: Int,
        reqH: Int,
        preferRgb565: Boolean,
    ): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null

        val targetW = if (reqW > 0) reqW else bounds.outWidth
        val targetH = if (reqH > 0) reqH else bounds.outHeight
        var sample = 1
        while (bounds.outWidth / (sample * 2) >= targetW && bounds.outHeight / (sample * 2) >= targetH) {
            sample *= 2
        }

        val opts = BitmapFactory.Options().apply {
            inSampleSize = sample.coerceAtLeast(1)
            inPreferredConfig = if (preferRgb565) Bitmap.Config.RGB_565 else Bitmap.Config.ARGB_8888
        }
        return try {
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
        } catch (_: OutOfMemoryError) {
            onTrimMemory(ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW)
            try {
                opts.inSampleSize = (opts.inSampleSize * 2).coerceAtLeast(2)
                opts.inPreferredConfig = Bitmap.Config.RGB_565
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
            } catch (_: Throwable) {
                null
            }
        }
    }

    private fun transformRoundedCenterCrop(src: Bitmap, reqW: Int, reqH: Int, radiusPx: Float): Bitmap {
        val outW = if (reqW > 0) reqW else src.width
        val outH = if (reqH > 0) reqH else src.height
        val out = Bitmap.createBitmap(outW.coerceAtLeast(1), outH.coerceAtLeast(1), Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val shader = BitmapShader(src, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
        val scale = max(outW.toFloat() / src.width.toFloat(), outH.toFloat() / src.height.toFloat())
        val dx = (outW - src.width * scale) * 0.5f
        val dy = (outH - src.height * scale) * 0.5f
        shader.setLocalMatrix(Matrix().apply {
            setScale(scale, scale)
            postTranslate(dx, dy)
        })
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG).apply {
            this.shader = shader
        }
        val rect = RectF(0f, 0f, outW.toFloat(), outH.toFloat())
        val r = min(radiusPx, min(outW, outH) * 0.5f)
        canvas.drawRoundRect(rect, r, r, paint)
        return out
    }

    private fun transformCircle(src: Bitmap, targetSizePx: Int): Bitmap {
        val size = min(src.width, src.height).coerceIn(48, targetSizePx.coerceAtLeast(64))
        val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val shader = BitmapShader(src, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
        val scale = max(size.toFloat() / src.width.toFloat(), size.toFloat() / src.height.toFloat())
        val dx = (size - src.width * scale) * 0.5f
        val dy = (size - src.height * scale) * 0.5f
        shader.setLocalMatrix(Matrix().apply {
            setScale(scale, scale)
            postTranslate(dx, dy)
        })
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG).apply {
            this.shader = shader
        }
        val half = size * 0.5f
        canvas.drawCircle(half, half, half, paint)
        return out
    }

    private fun trimDiskCacheIfNeeded(force: Boolean) {
        if (!::diskCacheDir.isInitialized || !trimmingDisk.compareAndSet(false, true)) return
        try {
            lastTrimAtMs.set(System.currentTimeMillis())
            val files = diskCacheDir.listFiles() ?: return
            var total = 0L
            for (f in files) {
                if (f.isDirectory) {
                    f.deleteRecursively()
                } else {
                    total += f.length()
                }
            }
            if (!force && total <= DISK_CAP_BYTES) return
            if (total <= DISK_CAP_BYTES) return

            val targetBytes = (DISK_CAP_BYTES * 8L) / 10L
            val sorted = files.filter { it.isFile }.sortedBy { it.lastModified() }
            for (f in sorted) {
                if (total <= targetBytes) break
                val len = f.length()
                if (f.delete()) {
                    total -= len
                }
            }
        } catch (_: Throwable) {
        } finally {
            trimmingDisk.set(false)
        }
    }

    private fun sha256Hex(input: String): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(input.toByteArray(Charsets.UTF_8))
        val hex = CharArray(digest.size * 2)
        val chars = "0123456789abcdef"
        for (i in digest.indices) {
            val v = digest[i].toInt() and 0xFF
            hex[i * 2] = chars[v ushr 4]
            hex[i * 2 + 1] = chars[v and 0x0F]
        }
        return String(hex)
    }

    fun clearMemoryCache() {
        hotDrawables.evictAll()
        bitmapCache.evictAll()
    }

    fun clearAllCaches() {
        clearMemoryCache()
        if (::diskCacheDir.isInitialized) {
            diskCacheDir.listFiles()?.forEach { it.deleteRecursively() }
        }
    }

    @Suppress("DEPRECATION")
    fun onTrimMemory(level: Int) {
        if (level >= ComponentCallbacks2.TRIM_MEMORY_MODERATE) {
            hotDrawables.evictAll()
            bitmapCache.evictAll()
        } else if (level >= ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW) {
            hotDrawables.trimToSize(16)
            bitmapCache.trimToSize(bitmapCache.size() / 2)
        }
    }
}
