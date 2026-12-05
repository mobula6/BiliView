package com.dsh.bilinative.ui.comment

import android.os.Handler
import android.os.Looper
import android.util.LruCache
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.net.BvHttpClient
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import org.json.JSONObject

/**
 * In-memory LRU metadata resolver for bare Bilibili IDs (`BV...`, `av...`, `cv...`)
 * appearing in comment text when the server payload omits `jump_url[key].title`.
 */
object BvCommentMetaCache {
    private val BV_REGEX = Regex("^BV[0-9A-Za-z]{10}$")
    private val AV_REGEX = Regex("^av(\\d+)$", RegexOption.IGNORE_CASE)
    private val CV_REGEX = Regex("^cv(\\d+)$", RegexOption.IGNORE_CASE)

    private val titleCache = LruCache<String, String>(128)
    private val lock = Any()
    private val inFlight = HashMap<String, MutableList<(String?) -> Unit>>()
    private val semaphore = Semaphore(3)
    private val mainHandler = Handler(Looper.getMainLooper())

    fun isResolvableBareId(rawKey: String): Boolean {
        val k = rawKey.trim()
        return BV_REGEX.matches(k) || AV_REGEX.matches(k) || CV_REGEX.matches(k)
    }

    /**
     * Returns resolved non-blank title, or `null` if unknown or previously failed.
     */
    fun peekTitle(rawKey: String): String? {
        val k = normalizeCacheKey(rawKey)
        val cached = synchronized(lock) { titleCache.get(k) } ?: return null
        return cached.ifBlank { null }
    }

    fun resolveTitle(rawKey: String, scope: CoroutineScope, onResolved: (String?) -> Unit) {
        val k = normalizeCacheKey(rawKey)
        val cached = synchronized(lock) { titleCache.get(k) }
        if (cached != null) {
            onResolved(cached.ifBlank { null })
            return
        }
        if (!isResolvableBareId(rawKey)) {
            onResolved(null)
            return
        }
        val shouldStart: Boolean
        synchronized(lock) {
            val existing = inFlight[k]
            if (existing != null) {
                existing.add(onResolved)
                shouldStart = false
            } else {
                inFlight[k] = arrayListOf(onResolved)
                shouldStart = true
            }
        }
        if (!shouldStart) return

        scope.launch(Dispatchers.IO) {
            val resolved = semaphore.withPermit { fetchTitle(rawKey.trim()) }.orEmpty()
            val callbacks: List<(String?) -> Unit>
            synchronized(lock) {
                titleCache.put(k, resolved)
                callbacks = inFlight.remove(k).orEmpty()
            }
            val result = resolved.ifBlank { null }
            mainHandler.post {
                for (cb in callbacks) {
                    cb(result)
                }
            }
        }
    }

    private fun normalizeCacheKey(rawKey: String): String {
        val k = rawKey.trim()
        return if (BV_REGEX.matches(k)) k else k.lowercase()
    }

    private suspend fun fetchTitle(key: String): String? {
        if (BV_REGEX.matches(key)) {
            val url = BiliCore.apiViewUrl(key) ?: return null
            val body = BvHttpClient.rawGet(url, accountSlot = -1).getOrNull() ?: return null
            val parsed = BiliCore.parseView(body) ?: return null
            return runCatching { JSONObject(parsed).optString("title").trim() }.getOrNull()?.ifBlank { null }
        }
        AV_REGEX.matchEntire(key)?.let { m ->
            val aid = m.groupValues[1].toLongOrNull() ?: return null
            val url = "https://api.bilibili.com/x/web-interface/view?aid=$aid"
            val body = BvHttpClient.rawGet(url, accountSlot = -1).getOrNull() ?: return null
            val parsed = BiliCore.parseView(body) ?: return null
            return runCatching { JSONObject(parsed).optString("title").trim() }.getOrNull()?.ifBlank { null }
        }
        CV_REGEX.matchEntire(key)?.let { m ->
            val cvid = m.groupValues[1].toLongOrNull() ?: return null
            val url = BiliCore.apiArticleDetailUrl(cvid) ?: return null
            val body = BvHttpClient.rawGet(url, accountSlot = -1).getOrNull() ?: return null
            val parsed = BiliCore.parseArticleDetail(cvid, body) ?: return null
            return runCatching { JSONObject(parsed).optString("title").trim() }.getOrNull()?.ifBlank { null }
        }
        return null
    }
}
