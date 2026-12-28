package com.dsh.bilinative.net

import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import com.dsh.bilinative.R
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BvLogManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.ConnectionPool
import okhttp3.ConnectionSpec
import okhttp3.CookieJar
import okhttp3.Dns
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.TlsVersion
import java.io.ByteArrayInputStream
import java.io.IOException
import java.net.Inet4Address
import java.net.InetAddress
import java.security.KeyStore
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager

object BvEndpoints {
    const val LIKE = "https://api.bilibili.com/x/web-interface/archive/like"
    const val TRIPLE = "https://api.bilibili.com/x/web-interface/archive/like/triple"
    const val COIN = "https://api.bilibili.com/x/web-interface/coin/add"
    const val FAV_DEAL = "https://api.bilibili.com/x/v3/fav/resource/deal"
    const val FAV_BATCH_DEL = "https://api.bilibili.com/x/v3/fav/resource/batch-del"
    const val FOLLOW = "https://api.bilibili.com/x/relation/modify"
    const val COMMENT_LIKE = "https://api.bilibili.com/x/v2/reply/action"
    const val COMMENT_HATE = "https://api.bilibili.com/x/v2/reply/hate"
    const val COMMENT_ADD = "https://api.bilibili.com/x/v2/reply/add"
    const val COMMENT_DEL = "https://api.bilibili.com/x/v2/reply/del"
    const val HISTORY_DELETE = "https://api.bilibili.com/x/v2/history/delete"
    const val HISTORY_CLEAR = "https://api.bilibili.com/x/v2/history/clear"
    const val LATER_ADD = "https://api.bilibili.com/x/v2/history/toview/add"
    const val LATER_DEL = "https://api.bilibili.com/x/v2/history/toview/del"
}

data class HttpResponse(
    val code: Int,
    val body: String,
    val setCookieHeader: String,
)

/**
 * Shared OkHttp client with:
 * - System CA + bundled `res/raw/modern_roots.pem` merged TrustManager (fixes HTTPS on Android 5.0-7.0 without disabling verification)
 * - TLS 1.2+ enforced
 * - No automatic CookieJar (Rust owns all cookies per slot)
 * - WBI/visitor SPI + NAV session warmup matching iOS `BNBiliClient`
 */
object BvHttpClient {
    const val USER_AGENT =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
    const val REFERER = "https://www.bilibili.com/"
    const val ORIGIN = "https://www.bilibili.com"

    private const val PREF_SESSION = "biliview_session"
    private const val KEY_SPI = "BNSavedSpiPayload"
    private const val KEY_NAV = "BNSavedNavPayload"
    private const val KEY_SAVED_AT = "BNSessionSavedAt"
    private const val SESSION_CACHE_AGE_MS = 6L * 60L * 60L * 1000L

    private lateinit var appContext: Context
    private lateinit var prefs: SharedPreferences
    private val clientLock = Any()
    @Volatile
    private var _apiClient: OkHttpClient? = null
    @Volatile
    private var _cdnClient: OkHttpClient? = null
    @Volatile
    private var visitorRestored = false
    @Volatile
    private var sessionReadyFast = false

    val apiClient: OkHttpClient
        get() = ensureClientsInitialized().first

    val cdnClient: OkHttpClient
        get() = ensureClientsInitialized().second

    private val prepareMutex = Mutex()

    fun init(context: Context) {
        val app = context.applicationContext
        appContext = app
        prefs = app.getSharedPreferences(PREF_SESSION, Context.MODE_PRIVATE)
        Thread({
            try {
                ensureClientsInitialized()
                restoreCachedVisitorSessionIfNeeded()
            } catch (_: Throwable) {
            }
        }, "bv-http-init").apply { isDaemon = true }.start()
    }

    private fun ensureClientsInitialized(): Pair<OkHttpClient, OkHttpClient> {
        val existingApi = _apiClient
        val existingCdn = _cdnClient
        if (existingApi != null && existingCdn != null) {
            return existingApi to existingCdn
        }
        synchronized(clientLock) {
            val a = _apiClient
            val c = _cdnClient
            if (a != null && c != null) return a to c

            val dnsCache = ConcurrentHashMap<String, Pair<Long, List<InetAddress>>>()
            val ipv4CachedDns = object : Dns {
                override fun lookup(hostname: String): List<InetAddress> {
                    val now = System.currentTimeMillis()
                    dnsCache[hostname]?.let { (ts, addrs) ->
                        if (now - ts < 180_000L && addrs.isNotEmpty()) return addrs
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

            val modernTlsSpec = ConnectionSpec.Builder(ConnectionSpec.MODERN_TLS)
                .tlsVersions(TlsVersion.TLS_1_3, TlsVersion.TLS_1_2)
                .build()

            val apiBuilder = OkHttpClient.Builder()
                .cookieJar(CookieJar.NO_COOKIES)
                .dns(ipv4CachedDns)
                .connectionPool(ConnectionPool(12, 5, TimeUnit.MINUTES))
                .connectionSpecs(listOf(modernTlsSpec, ConnectionSpec.COMPATIBLE_TLS))
                .connectTimeout(12, TimeUnit.SECONDS)
                .readTimeout(18, TimeUnit.SECONDS)
                .writeTimeout(18, TimeUnit.SECONDS)

            // Android 10+ (API 29+) ships modern root CAs; skip synchronous PEM parsing on startup
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                val trustManager = buildMergedTrustManager(appContext)
                val sslProto = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) "TLS" else "TLSv1.2"
                val sslSocketFactory = SSLContext.getInstance(sslProto).apply {
                    init(null, arrayOf(trustManager), null)
                }.socketFactory
                apiBuilder.sslSocketFactory(sslSocketFactory, trustManager)
            }

            val builtApi = apiBuilder.build()

            val builtCdn = newCdnClient(builtApi)

            _apiClient = builtApi
            _cdnClient = builtCdn
            return builtApi to builtCdn
        }
    }

    internal fun newCdnClient(baseClient: OkHttpClient): OkHttpClient =
        baseClient.newBuilder()
            .cookieJar(CookieJar.NO_COOKIES)
            .connectTimeout(10, TimeUnit.SECONDS)
            .readTimeout(24, TimeUnit.SECONDS)
            .followRedirects(true)
            .followSslRedirects(true)
            .addNetworkInterceptor { chain ->
                val request = chain.request()
                if (request.header("Cookie") == null) {
                    chain.proceed(request)
                } else {
                    chain.proceed(request.newBuilder().removeHeader("Cookie").build())
                }
            }
            .build()

    private fun restoreCachedVisitorSessionIfNeeded() {
        if (visitorRestored) return
        synchronized(clientLock) {
            if (visitorRestored) return
            visitorRestored = true
            val savedAt = prefs.getLong(KEY_SAVED_AT, 0L)
            if (System.currentTimeMillis() - savedAt > SESSION_CACHE_AGE_MS) return
            val spi = prefs.getString(KEY_SPI, null)
            if (!spi.isNullOrBlank()) BiliCore.ingestSpi(spi)
            val nav = prefs.getString(KEY_NAV, null)
            if (!nav.isNullOrBlank()) BiliCore.ingestNav(nav)
        }
    }

    suspend fun ensureSessionReady(): Result<Unit> {
        if (sessionReadyFast) return Result.success(Unit)
        return withContext(Dispatchers.IO) {
            AccountSession.awaitRestored()
            restoreCachedVisitorSessionIfNeeded()
            if (BiliCore.sessionReady() == 1) {
                sessionReadyFast = true
                return@withContext Result.success(Unit)
            }
            prepareMutex.withLock {
                if (BiliCore.sessionReady() == 1) {
                    sessionReadyFast = true
                    return@withContext Result.success(Unit)
                }
                if (BiliCore.sessionHasVisitor() == 0) {
                    val spiUrl = BiliCore.apiSpiUrl()
                        ?: return@withContext Result.failure(IllegalStateException(BiliCore.lastError()))
                    val spiBody = rawGet(spiUrl, accountSlot = -2).getOrElse {
                        return@withContext Result.failure(it)
                    }
                    if (BiliCore.ingestSpi(spiBody) != 0) {
                        return@withContext Result.failure(IllegalStateException(BiliCore.lastError()))
                    }
                    prefs.edit().putString(KEY_SPI, spiBody).apply()
                }

                val navUrl = BiliCore.apiNavUrl()
                    ?: return@withContext Result.failure(IllegalStateException(BiliCore.lastError()))
                val navBody = rawGet(navUrl, accountSlot = -1).getOrElse {
                    return@withContext Result.failure(it)
                }
                if (BiliCore.ingestNav(navBody) != 0) {
                    return@withContext Result.failure(IllegalStateException(BiliCore.lastError()))
                }
                prefs.edit()
                    .putString(KEY_NAV, navBody)
                    .putLong(KEY_SAVED_AT, System.currentTimeMillis())
                    .apply()

                if (BiliCore.sessionReady() == 1) {
                    sessionReadyFast = true
                    Result.success(Unit)
                } else {
                    Result.failure(IllegalStateException("会话初始化未完成"))
                }
            }
        }
    }

    suspend fun refreshSession(): Result<Unit> = withContext(Dispatchers.IO) {
        sessionReadyFast = false
        AccountSession.awaitRestored()
        prepareMutex.withLock {
            val spiUrl = BiliCore.apiSpiUrl()
                ?: return@withLock Result.failure(IllegalStateException(BiliCore.lastError()))
            val spiBody = rawGet(spiUrl, accountSlot = -2).getOrElse {
                return@withLock Result.failure(it)
            }
            if (BiliCore.ingestSpi(spiBody) != 0) {
                return@withLock Result.failure(IllegalStateException(BiliCore.lastError()))
            }
            prefs.edit().putString(KEY_SPI, spiBody).apply()

            val navUrl = BiliCore.apiNavUrl()
                ?: return@withLock Result.failure(IllegalStateException(BiliCore.lastError()))
            val navBody = rawGet(navUrl, accountSlot = -1).getOrElse {
                return@withLock Result.failure(it)
            }
            if (BiliCore.ingestNav(navBody) != 0) {
                return@withLock Result.failure(IllegalStateException(BiliCore.lastError()))
            }
            prefs.edit()
                .putString(KEY_NAV, navBody)
                .putLong(KEY_SAVED_AT, System.currentTimeMillis())
                .apply()

            if (BiliCore.sessionReady() == 1) {
                sessionReadyFast = true
                Result.success(Unit)
            } else {
                Result.failure(IllegalStateException("会话刷新未完成"))
            }
        }
    }

    suspend fun rawGet(url: String, accountSlot: Int = -1): Result<String> = withContext(Dispatchers.IO) {
        try {
            val builder = Request.Builder()
                .url(url)
                .get()
                .header("User-Agent", USER_AGENT)
                .header("Referer", REFERER)
                .header("Accept", "application/json, text/plain, */*")
                .header("Accept-Language", "zh-CN,zh;q=0.9")

            cookieForSlot(accountSlot)?.takeIf { it.isNotBlank() }?.let {
                builder.header("Cookie", it)
            }

            apiClient.newCall(builder.build()).execute().use { resp ->
                val body = resp.body?.string().orEmpty()
                if (!resp.isSuccessful) {
                    BvLogManager.w("GET HTTP ${resp.code}: $url")
                    return@withContext Result.failure(IOException("HTTP ${resp.code}"))
                }
                Result.success(body)
            }
        } catch (t: Throwable) {
            BvLogManager.w("GET failed: $url | ${t.message}")
            Result.failure(t)
        }
    }

    suspend fun rawGetBytes(url: String): Result<ByteArray> = withContext(Dispatchers.IO) {
        try {
            val builder = Request.Builder()
                .url(url)
                .get()
                .header("User-Agent", USER_AGENT)
                .header("Referer", REFERER)
            cdnClient.newCall(builder.build()).execute().use { resp ->
                if (!resp.isSuccessful) {
                    return@withContext Result.failure(IOException("HTTP ${resp.code}"))
                }
                Result.success(resp.body?.bytes() ?: ByteArray(0))
            }
        } catch (t: Throwable) {
            BvLogManager.w("GET bytes failed: $url | ${t.message}")
            Result.failure(t)
        }
    }

    suspend fun rawPost(url: String, formBody: String, accountSlot: Int = -1): Result<String> = withContext(Dispatchers.IO) {
        try {
            val reqBody = formBody.toRequestBody("application/x-www-form-urlencoded; charset=utf-8".toMediaType())
            val builder = Request.Builder()
                .url(url)
                .post(reqBody)
                .header("User-Agent", USER_AGENT)
                .header("Referer", REFERER)
                .header("Origin", ORIGIN)
                .header("Accept", "application/json, text/plain, */*")
                .header("Accept-Language", "zh-CN,zh;q=0.9")
            cookieForSlot(accountSlot)?.takeIf { it.isNotBlank() }?.let {
                builder.header("Cookie", it)
            }
            apiClient.newCall(builder.build()).execute().use { resp ->
                val body = resp.body?.string().orEmpty()
                if (!resp.isSuccessful) {
                    BvLogManager.w("POST HTTP ${resp.code}: $url")
                    return@withContext Result.failure(IOException("HTTP ${resp.code}"))
                }
                Result.success(body)
            }
        } catch (t: Throwable) {
            BvLogManager.w("POST failed: $url | ${t.message}")
            Result.failure(t)
        }
    }

    suspend fun rawGetResponse(url: String, accountSlot: Int = -1): Result<HttpResponse> = withContext(Dispatchers.IO) {
        try {
            val builder = Request.Builder()
                .url(url)
                .get()
                .header("User-Agent", USER_AGENT)
                .header("Referer", REFERER)
                .header("Accept", "application/json, text/plain, */*")
                .header("Accept-Language", "zh-CN,zh;q=0.9")

            cookieForSlot(accountSlot)?.takeIf { it.isNotBlank() }?.let {
                builder.header("Cookie", it)
            }

            apiClient.newCall(builder.build()).execute().use { resp ->
                val body = resp.body?.string().orEmpty()
                val setCookie = resp.headers("Set-Cookie").joinToString("\n")
                Result.success(HttpResponse(resp.code, body, setCookie))
            }
        } catch (t: Throwable) {
            BvLogManager.w("GET failed: $url | ${t.message}")
            Result.failure(t)
        }
    }

    suspend fun rawPostResponse(url: String, formBody: String, accountSlot: Int = -1): Result<HttpResponse> = withContext(Dispatchers.IO) {
        try {
            val reqBody = formBody.toRequestBody("application/x-www-form-urlencoded; charset=utf-8".toMediaType())
            val builder = Request.Builder()
                .url(url)
                .post(reqBody)
                .header("User-Agent", USER_AGENT)
                .header("Referer", REFERER)
                .header("Origin", ORIGIN)
                .header("Accept", "application/json, text/plain, */*")
                .header("Accept-Language", "zh-CN,zh;q=0.9")
            cookieForSlot(accountSlot)?.takeIf { it.isNotBlank() }?.let {
                builder.header("Cookie", it)
            }
            apiClient.newCall(builder.build()).execute().use { resp ->
                val body = resp.body?.string().orEmpty()
                val setCookie = resp.headers("Set-Cookie").joinToString("\n")
                Result.success(HttpResponse(resp.code, body, setCookie))
            }
        } catch (t: Throwable) {
            BvLogManager.w("POST failed: $url | ${t.message}")
            Result.failure(t)
        }
    }

    suspend fun followCrossDomainCookies(redirectUrl: String): String = withContext(Dispatchers.IO) {
        if (redirectUrl.isBlank()) return@withContext ""
        try {
            val builder = Request.Builder()
                .url(redirectUrl)
                .get()
                .header("User-Agent", USER_AGENT)
                .header("Referer", REFERER)
            apiClient.newCall(builder.build()).execute().use { resp ->
                resp.headers("Set-Cookie").joinToString("\n")
            }
        } catch (_: Throwable) {
            ""
        }
    }

    private fun cookieForSlot(slot: Int): String? {
        return when {
            slot == -2 -> null
            slot < 0 -> BiliCore.sessionCookie()
            else -> BiliCore.sessionCookieForSlot(slot)
        }
    }

    private fun buildMergedTrustManager(context: Context): X509TrustManager {
        val defaultTmf = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).apply {
            init(null as KeyStore?)
        }
        val sysTm = defaultTmf.trustManagers.filterIsInstance<X509TrustManager>().first()

        val bundledRoots = try {
            val pemBytes = context.resources.openRawResource(R.raw.modern_roots).use { it.readBytes() }
            val cf = CertificateFactory.getInstance("X.509")
            val certs = cf.generateCertificates(ByteArrayInputStream(pemBytes))
                .filterIsInstance<X509Certificate>()
            if (certs.isEmpty()) null else {
                val ks = KeyStore.getInstance(KeyStore.getDefaultType()).apply { load(null, null) }
                certs.forEachIndexed { idx, cert -> ks.setCertificateEntry("modern_$idx", cert) }
                val tmf = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).apply {
                    init(ks)
                }
                tmf.trustManagers.filterIsInstance<X509TrustManager>().firstOrNull()
            }
        } catch (_: Throwable) {
            null
        } ?: return sysTm

        return object : X509TrustManager {
            override fun checkClientTrusted(chain: Array<out X509Certificate>, authType: String) {
                sysTm.checkClientTrusted(chain, authType)
            }

            override fun checkServerTrusted(chain: Array<out X509Certificate>, authType: String) {
                try {
                    sysTm.checkServerTrusted(chain, authType)
                } catch (e: Exception) {
                    bundledRoots.checkServerTrusted(chain, authType)
                }
            }

            override fun getAcceptedIssuers(): Array<X509Certificate> {
                return sysTm.acceptedIssuers + bundledRoots.acceptedIssuers
            }
        }
    }
}
