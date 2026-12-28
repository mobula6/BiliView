package com.dsh.bilinative.core

import android.content.Context
import android.os.SystemClock
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvTheme
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.concurrent.CopyOnWriteArraySet

/**
 * Silent background preloader triggered once MainActivity first screen settles:
 * - Always preloads Search Square (hot search + discover) & Search Default placeholder.
 * - When logged in, silently preloads Watch Later, Watch History, and Favorites (folder list + 1st folder),
 *   prefetching initial cover bitmaps and updating caches in-place so opening Search/Personal pages renders immediately.
 */
object BvContentPreloader : AccountSession.MainAccountListener {

    data class SearchSquareCache(
        val hot: List<HotSearchWord>,
        val discover: List<String>,
        val defaultKeyword: String,
        val defaultShowName: String,
        val loadedAtMs: Long,
    )

    data class LaterCache(
        val mid: Long,
        val items: List<LaterItem>,
        val hasMore: Boolean,
        val loadedAtMs: Long,
    )

    data class HistoryCache(
        val mid: Long,
        val items: List<HistoryItem>,
        val hasMore: Boolean,
        val loadedAtMs: Long,
    )

    data class FavoritesCache(
        val mid: Long,
        val folders: List<FavFolder>,
        val firstFolderId: Long,
        val firstItems: List<FavContentItem>,
        val firstHasMore: Boolean,
        val loadedAtMs: Long,
    )

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val mainScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private fun notifyListenersOnMain(listeners: CopyOnWriteArraySet<() -> Unit>) {
        if (listeners.isEmpty()) return
        mainScope.launch {
            for (l in listeners) l()
        }
    }

    private var appContext: Context? = null
    private var accountListenerRegistered = false
    private var lastObservedMid = AccountSession.mainMid()
    private var lastObservedLoggedIn = AccountSession.isMainLoggedIn()

    @Volatile
    private var searchCache: SearchSquareCache? = null
    @Volatile
    private var laterCache: LaterCache? = null
    @Volatile
    private var historyCache: HistoryCache? = null
    @Volatile
    private var favCache: FavoritesCache? = null

    @Volatile
    private var searchInFlight = false
    @Volatile
    private var laterInFlight = false
    @Volatile
    private var historyInFlight = false
    @Volatile
    private var favInFlight = false

    private var activeLaterPages = 0
    private var activeHistoryPages = 0
    private var activeFavPages = 0

    private val searchListeners = CopyOnWriteArraySet<() -> Unit>()
    private val laterListeners = CopyOnWriteArraySet<() -> Unit>()
    private val historyListeners = CopyOnWriteArraySet<() -> Unit>()
    private val favListeners = CopyOnWriteArraySet<() -> Unit>()

    private var preloadStarted = false

    fun startBackgroundPreload(context: Context) {
        val ctx = context.applicationContext
        appContext = ctx
        if (!accountListenerRegistered) {
            accountListenerRegistered = true
            AccountSession.addMainListener(this)
        }
        if (preloadStarted) return
        preloadStarted = true

        scope.launch {
            BvHttpClient.ensureSessionReady()
            delay(350L)
            preloadSearchInternal()
            if (AccountSession.isMainLoggedIn()) {
                val mid = AccountSession.mainMid()
                launch {
                    delay(450L)
                    preloadLaterInternal(ctx, mid)
                }
                launch {
                    delay(800L)
                    preloadHistoryInternal(ctx, mid)
                }
                launch {
                    delay(1150L)
                    preloadFavoritesInternal(ctx, mid)
                }
            }
        }
    }

    override fun onMainAccountChanged(snapshot: AccountsSnapshot) {
        val main = snapshot.mainAccount()
        val loggedIn = main != null && main.loggedIn && !main.expired
        val mid = if (loggedIn && main != null) main.mid else 0L
        if (loggedIn == lastObservedLoggedIn && mid == lastObservedMid) return
        lastObservedLoggedIn = loggedIn
        lastObservedMid = mid
        laterCache = null
        historyCache = null
        favCache = null
        val ctx = appContext ?: return
        if (loggedIn && mid > 0L) {
            scope.launch {
                BvHttpClient.ensureSessionReady()
                launch { preloadLaterInternal(ctx, mid) }
                launch { preloadHistoryInternal(ctx, mid) }
                launch { preloadFavoritesInternal(ctx, mid) }
            }
        }
    }

    // --- Page lifecycle guards (prevent background reset of Rust cursor while page is open) ---

    fun onLaterPageOpened() { activeLaterPages++ }
    fun onLaterPageClosed() { activeLaterPages = (activeLaterPages - 1).coerceAtLeast(0) }

    fun onHistoryPageOpened() { activeHistoryPages++ }
    fun onHistoryPageClosed() { activeHistoryPages = (activeHistoryPages - 1).coerceAtLeast(0) }

    fun onFavoritesPageOpened() { activeFavPages++ }
    fun onFavoritesPageClosed() { activeFavPages = (activeFavPages - 1).coerceAtLeast(0) }

    // --- Peek / InFlight / Listeners ---

    fun peekSearch(): SearchSquareCache? = searchCache
    fun isSearchInFlight(): Boolean = searchInFlight
    fun addSearchListener(listener: () -> Unit) { searchListeners.add(listener) }
    fun removeSearchListener(listener: () -> Unit) { searchListeners.remove(listener) }

    fun updateSearchCache(
        hot: List<HotSearchWord>? = null,
        discover: List<String>? = null,
        defaultKeyword: String? = null,
        defaultShowName: String? = null,
    ) {
        val prev = searchCache
        val nextHot = hot ?: prev?.hot.orEmpty()
        val nextDiscover = discover ?: prev?.discover.orEmpty()
        val nextKw = defaultKeyword ?: prev?.defaultKeyword.orEmpty()
        val nextShow = defaultShowName ?: prev?.defaultShowName.orEmpty()
        searchCache = SearchSquareCache(
            hot = nextHot.toList(),
            discover = nextDiscover.toList(),
            defaultKeyword = nextKw,
            defaultShowName = nextShow,
            loadedAtMs = SystemClock.uptimeMillis(),
        )
    }

    fun peekLater(mid: Long): LaterCache? =
        laterCache?.takeIf { mid > 0L && it.mid == mid && AccountSession.isMainLoggedIn() }

    fun isLaterInFlight(): Boolean = laterInFlight
    fun addLaterListener(listener: () -> Unit) { laterListeners.add(listener) }
    fun removeLaterListener(listener: () -> Unit) { laterListeners.remove(listener) }

    fun updateLaterCache(items: List<LaterItem>, hasMore: Boolean) {
        val mid = AccountSession.mainMid()
        if (mid <= 0L || !AccountSession.isMainLoggedIn()) return
        laterCache = LaterCache(mid, items.toList(), hasMore, SystemClock.uptimeMillis())
    }

    fun refreshLaterSilently(context: Context) {
        val ctx = context.applicationContext
        appContext = ctx
        if (!AccountSession.isMainLoggedIn()) return
        val mid = AccountSession.mainMid()
        if (mid <= 0L) return
        scope.launch { preloadLaterInternal(ctx, mid) }
    }

    fun peekHistory(mid: Long): HistoryCache? =
        historyCache?.takeIf { mid > 0L && it.mid == mid && AccountSession.isMainLoggedIn() }

    fun isHistoryInFlight(): Boolean = historyInFlight
    fun addHistoryListener(listener: () -> Unit) { historyListeners.add(listener) }
    fun removeHistoryListener(listener: () -> Unit) { historyListeners.remove(listener) }

    fun updateHistoryCache(items: List<HistoryItem>, hasMore: Boolean) {
        val mid = AccountSession.mainMid()
        if (mid <= 0L || !AccountSession.isMainLoggedIn()) return
        historyCache = HistoryCache(mid, items.toList(), hasMore, SystemClock.uptimeMillis())
    }

    fun refreshHistorySilently(context: Context) {
        val ctx = context.applicationContext
        appContext = ctx
        if (!AccountSession.isMainLoggedIn()) return
        val mid = AccountSession.mainMid()
        if (mid <= 0L) return
        scope.launch { preloadHistoryInternal(ctx, mid) }
    }

    fun peekFavorites(mid: Long): FavoritesCache? =
        favCache?.takeIf { mid > 0L && it.mid == mid && AccountSession.isMainLoggedIn() }

    fun isFavoritesInFlight(): Boolean = favInFlight
    fun addFavoritesListener(listener: () -> Unit) { favListeners.add(listener) }
    fun removeFavoritesListener(listener: () -> Unit) { favListeners.remove(listener) }

    fun updateFavoritesCache(
        folders: List<FavFolder>,
        firstFolderId: Long,
        firstItems: List<FavContentItem>,
        firstHasMore: Boolean,
    ) {
        val mid = AccountSession.mainMid()
        if (mid <= 0L || !AccountSession.isMainLoggedIn()) return
        favCache = FavoritesCache(
            mid = mid,
            folders = folders.toList(),
            firstFolderId = firstFolderId,
            firstItems = firstItems.toList(),
            firstHasMore = firstHasMore,
            loadedAtMs = SystemClock.uptimeMillis(),
        )
    }

    fun refreshFavoritesSilently(context: Context) {
        val ctx = context.applicationContext
        appContext = ctx
        if (!AccountSession.isMainLoggedIn()) return
        val mid = AccountSession.mainMid()
        if (mid <= 0L) return
        scope.launch { preloadFavoritesInternal(ctx, mid) }
    }

    // --- Internal loaders ---

    private suspend fun preloadSearchInternal() {
        if (searchInFlight) return
        searchInFlight = true
        try {
            val squareUrl = BiliCore.apiSearchSquareUrl()
            val targetUrl = squareUrl ?: BiliCore.apiHotSearchUrl()
            var nextHot = searchCache?.hot.orEmpty()
            var nextDiscover = searchCache?.discover.orEmpty()
            var gotSquare = false

            if (!targetUrl.isNullOrBlank()) {
                val body = BvHttpClient.rawGet(targetUrl, accountSlot = -2).getOrNull()
                if (body != null) {
                    if (targetUrl == squareUrl) {
                        val data = BiliModels.parseSearchSquare(BiliCore.parseSearchSquare(body))
                        if (data.hot.isNotEmpty()) {
                            nextHot = data.hot
                            gotSquare = true
                        }
                        if (data.discover.isNotEmpty()) {
                            nextDiscover = data.discover
                            gotSquare = true
                        }
                    } else {
                        val list = BiliModels.parseSuggest(BiliCore.parseHotSearch(body)).mapIndexed { idx, kw ->
                            HotSearchWord(kw, kw, "", idx + 1)
                        }
                        if (list.isNotEmpty()) {
                            nextHot = list
                            gotSquare = true
                        }
                    }
                }
            }

            var nextKw = searchCache?.defaultKeyword.orEmpty()
            var nextShow = searchCache?.defaultShowName.orEmpty()
            val defUrl = BiliCore.apiSearchDefaultUrl()
            if (!defUrl.isNullOrBlank()) {
                val defBody = BvHttpClient.rawGet(defUrl, accountSlot = -2).getOrNull()
                val parsedDef = BiliModels.parseSearchDefault(defBody?.let { BiliCore.parseSearchDefault(it) })
                if (parsedDef != null) {
                    nextKw = parsedDef.keyword
                    nextShow = parsedDef.showName
                }
            }

            if (gotSquare || nextShow.isNotBlank() || nextKw.isNotBlank()) {
                searchCache = SearchSquareCache(
                    hot = nextHot,
                    discover = nextDiscover,
                    defaultKeyword = nextKw,
                    defaultShowName = nextShow,
                    loadedAtMs = SystemClock.uptimeMillis(),
                )
            }
        } catch (_: Throwable) {
        } finally {
            searchInFlight = false
            notifyListenersOnMain(searchListeners)
        }
    }

    private suspend fun preloadLaterInternal(context: Context, mid: Long) {
        if (laterInFlight || activeLaterPages > 0 || mid <= 0L || !AccountSession.isMainLoggedIn()) return
        laterInFlight = true
        try {
            BiliCore.contentResetLaterList()
            val url = BiliCore.contentLaterUrl()
            if (url.isNullOrBlank()) return
            val body = BvHttpClient.rawGet(url).getOrNull() ?: return
            if (activeLaterPages > 0 || AccountSession.mainMid() != mid) return
            val parsedJson = BiliCore.contentIngestLater(body) ?: return
            val snap = BiliModels.parseLaterSnapshot(parsedJson)
            laterCache = LaterCache(mid, snap.items, snap.hasMore, SystemClock.uptimeMillis())
            prefetchVideoCovers(context, snap.items.asSequence().map { it.video.coverUrl })
        } catch (_: Throwable) {
        } finally {
            laterInFlight = false
            notifyListenersOnMain(laterListeners)
        }
    }

    private suspend fun preloadHistoryInternal(context: Context, mid: Long) {
        if (historyInFlight || activeHistoryPages > 0 || mid <= 0L || !AccountSession.isMainLoggedIn()) return
        historyInFlight = true
        try {
            BiliCore.contentResetHistory()
            val url = BiliCore.contentHistoryUrl()
            if (url.isNullOrBlank()) return
            val body = BvHttpClient.rawGet(url).getOrNull() ?: return
            if (activeHistoryPages > 0 || AccountSession.mainMid() != mid) return
            val parsedJson = BiliCore.contentIngestHistory(body) ?: return
            val snap = BiliModels.parseHistorySnapshot(parsedJson)
            historyCache = HistoryCache(mid, snap.items, snap.hasMore, SystemClock.uptimeMillis())
            prefetchVideoCovers(context, snap.items.asSequence().map { it.video.coverUrl })
        } catch (_: Throwable) {
        } finally {
            historyInFlight = false
            notifyListenersOnMain(historyListeners)
        }
    }

    private suspend fun preloadFavoritesInternal(context: Context, mid: Long) {
        if (favInFlight || activeFavPages > 0 || mid <= 0L || !AccountSession.isMainLoggedIn()) return
        favInFlight = true
        try {
            val foldersUrl = BiliCore.apiFavFoldersForUrl(mid, 0L) ?: return
            val foldersBody = BvHttpClient.rawGet(foldersUrl).getOrNull() ?: return
            if (activeFavPages > 0 || AccountSession.mainMid() != mid) return
            val folders = BiliModels.parseFavFolders(BiliCore.contentFavFoldersJson(foldersBody))
            val firstFolder = folders.firstOrNull()
            var firstItems: List<FavContentItem> = emptyList()
            var firstHasMore = false
            if (firstFolder != null) {
                BiliCore.contentResetFavContent(firstFolder.id, firstFolder.title)
                val favUrl = BiliCore.contentFavUrl()
                if (!favUrl.isNullOrBlank()) {
                    val favBody = BvHttpClient.rawGet(favUrl).getOrNull()
                    if (favBody != null && activeFavPages == 0 && AccountSession.mainMid() == mid) {
                        val parsedJson = BiliCore.contentIngestFav(favBody)
                        if (parsedJson != null) {
                            val snap = BiliModels.parseFavContentSnapshot(parsedJson)
                            firstItems = snap.items
                            firstHasMore = snap.hasMore
                            prefetchVideoCovers(context, snap.items.asSequence().map { it.video.coverUrl })
                        }
                    }
                }
            }
            favCache = FavoritesCache(
                mid = mid,
                folders = folders,
                firstFolderId = firstFolder?.id ?: 0L,
                firstItems = firstItems,
                firstHasMore = firstHasMore,
                loadedAtMs = SystemClock.uptimeMillis(),
            )
        } catch (_: Throwable) {
        } finally {
            favInFlight = false
            notifyListenersOnMain(favListeners)
        }
    }

    private fun prefetchVideoCovers(context: Context, urls: Sequence<String>) {
        val wPx = BvTheme.dp(320)
        val hPx = BvTheme.dp(180)
        urls.filter { it.isNotBlank() }.take(3).forEach { url ->
            BvImageLoader.prefetchCover(context, url, wPx, hPx, 0f)
        }
    }
}
