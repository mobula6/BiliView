package com.dsh.bilinative.ui.search

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.content.SharedPreferences
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.os.SystemClock
import android.text.Editable
import android.text.TextUtils
import android.text.TextWatcher
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.ViewOutlineProvider
import android.view.animation.DecelerateInterpolator
import android.view.animation.PathInterpolator
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import com.dsh.bilinative.ui.common.BvLoadingSpinnerView
import android.widget.ScrollView
import android.widget.TextView
import androidx.recyclerview.widget.GridLayoutManager
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.dsh.bilinative.R
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.BvContentPreloader
import com.dsh.bilinative.core.HotSearchWord
import com.dsh.bilinative.core.UserSearchItem
import com.dsh.bilinative.core.VideoCardItem
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.net.BvImageDisposable
import com.dsh.bilinative.net.BvImageLoader
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvGlassBackdropCoordinator
import com.dsh.bilinative.theme.BvGlassView
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.FastGlassBackdropProvider
import com.dsh.bilinative.theme.BvTheme.ColorRole
import com.dsh.bilinative.theme.BvTheme.TextRole
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.BvFilterPillBar
import com.dsh.bilinative.ui.common.BvSwipeRefreshLayout
import com.dsh.bilinative.ui.common.InlineExpandHandleBar
import com.dsh.bilinative.ui.common.NavigationHostView
import com.dsh.bilinative.ui.common.PanelContentView
import com.dsh.bilinative.ui.common.PanelNavigationHost
import com.dsh.bilinative.ui.common.PopInterceptable
import com.dsh.bilinative.ui.common.ProgressiveTopBlurLayout
import com.dsh.bilinative.ui.common.StateOverlayView
import com.dsh.bilinative.ui.feed.VideoCardView
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONArray
import kotlin.math.abs

/**
 * 1:1 port of iOS `BNSearchViewController`:
 * - 3-section Landing Square (Wide >=680dp: TOP-LEFT 52% B站热搜 + TOP-RIGHT 48% 搜索历史 equal height,
 *   BOTTOM 100% 搜索发现 2-col grid; Narrow <680dp: vertical stack) + pull-to-refresh
 * - Dynamic placeholder `"大家都在搜：<showName>"` & empty-Enter defaultKeyword fallback
 * - `BNSearchDiscoverHidden` eye/eye-off toggle, 10-word rotate ("换一换"), 12-item flow-wrap history chips
 *   with 0.45s long-press single delete
 * - Floating `BackgroundElevated` suggestion dropdown (46dp rows, search icon, Separator, hasFocus guard)
 * - Video + UP主 (`UserSearchItem`) results, responsive filter bar (`>=540dp` 1-row / `<540dp` 2-row),
 *   8 skeleton cards, 56dp load-more footer, GPU scroll-hide header, and left-edge swipe back to landing
 */
class SearchPage(
    context: Context,
    private val sharedPool: RecyclerView.RecycledViewPool,
    private val onOpenVideo: (VideoCardItem) -> Unit,
    private val inlineMode: Boolean = false,
    initialKeyword: String = "",
    private val onCloseInline: (() -> Unit)? = null,
    private val onOpenUserSpace: ((mid: Long, name: String, avatar: String) -> Unit)? = null,
    private val onToggleInlineFullscreen: ((SearchPage, Boolean) -> Unit)? = null,
) : FrameLayout(context), PanelContentView, PopInterceptable, FastGlassBackdropProvider {

    companion object {
        private const val PREF_SEARCH = "biliview_search"
        private const val KEY_RECENT = "recent_list"
        private const val KEY_DISCOVER_HIDDEN = "BNSearchDiscoverHidden"
        private const val VIEW_TYPE_VIDEO = 0
        private const val VIEW_TYPE_VIDEO_FOOTER = 102
        private const val MAX_RECENT = 12
        private const val SEARCH_INPUT_RADIUS_DP = 12f
        private const val HOT_REFRESH_COOLDOWN_MS = 30L * 60_000L
    }

    private enum class FooterState { HIDDEN, LOADING, ERROR, END }

    private var scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val prefs: SharedPreferences = context.applicationContext.getSharedPreferences(PREF_SEARCH, Context.MODE_PRIVATE)
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop

    // Header overlay
    private val inlineHandleBar = InlineExpandHandleBar(context)
    private val searchHeaderBar = FrameLayout(context)
    private val searchHeaderCard = object : BvGlassView(context, radiusDp = BvTheme.Radius.SURFACE) {
        var chromeVisible: Boolean = false
            set(value) {
                val nextShadow = value && !(darkGlassOverride && isInlineCompact())
                if (field != value) {
                    field = value
                    clipToOutline = value
                    setShadowEnabled(nextShadow)
                    invalidateOutline()
                    invalidate()
                } else {
                    setShadowEnabled(nextShadow)
                }
            }

        override fun dispatchDraw(canvas: Canvas) {
            if (!chromeVisible) {
                for (i in 0 until childCount) {
                    drawChild(canvas, getChildAt(i), drawingTime)
                }
                return
            }
            super.dispatchDraw(canvas)
        }
    }
    private val headerCardContent = LinearLayout(context)
    private val headerRow = LinearLayout(context)
    private val backBtn = ImageView(context)
    private val searchBarWrap = LinearLayout(context)
    private val searchIcon = BvComponents.createIconView(context, R.drawable.ic_search_18, 18, ColorRole.TextTertiary)
    private val searchInput = EditText(context)
    private val clearBtn = BvComponents.createIconView(context, R.drawable.ic_close_18, 18, ColorRole.TextSecondary)
    private val filterContainer = LinearLayout(context)
    private val typeBar = BvFilterPillBar(context)
    private val sortBar = BvFilterPillBar(context)
    private val filterSpacer = View(context)
    private val inlineHeaderDivider = View(context)

    // Landing-state search bar mirror shown underneath active results during interactive return swipe
    private val landingSearchPreview = LinearLayout(context)
    private val landingPreviewBackBtn = ImageView(context)
    private val landingPreviewWrap = LinearLayout(context)
    private val landingPreviewIcon = BvComponents.createIconView(context, R.drawable.ic_search_18, 18, ColorRole.TextTertiary)
    private val landingPreviewText = TextView(context)
    private var landingPreviewTargetAlpha = 1f

    // Landing 3-section square
    private val landingSwipe = BvSwipeRefreshLayout(context)
    private val landingBottomBlurLayout = ProgressiveTopBlurLayout(context).apply { enableTopBlur = false }
    private val landingScroll = ScrollView(context)
    private val landingContent = LinearLayout(context)
    private val topPairRow = EqualHeightPairLayout(context)

    private val hotCard = LinearLayout(context)
    private val hotHeader = LinearLayout(context)
    private val hotIcon = BvComponents.createIconView(context, R.drawable.ic_flame_18, 18, ColorRole.Rank1)
    private val hotTitle = TextView(context)
    private val hotRefreshBtn = LinearLayout(context)
    private val hotRefreshIcon = BvComponents.createIconView(context, R.drawable.ic_refresh_16, 16, ColorRole.TextSecondary)
    private val hotRefreshText = TextView(context)
    private val hotRowsContainer = LinearLayout(context)
    private val hotStatusLabel = TextView(context)

    private val historyCard = LinearLayout(context)
    private val histHeader = LinearLayout(context)
    private val historyIcon = BvComponents.createIconView(context, R.drawable.ic_history_18, 18, ColorRole.TextSecondary)
    private val historyTitle = TextView(context)
    private val historyClearBtn = LinearLayout(context)
    private val historyClearIcon = BvComponents.createIconView(context, R.drawable.ic_trash_16, 16, ColorRole.TextSecondary)
    private val historyClearText = TextView(context)
    private val historyGrid = HistoryFlowLayout(context)
    private val historyEmptyLabel = TextView(context)

    private val discoverCard = LinearLayout(context)
    private val discoverTitle = TextView(context)
    private val discoverRotateBtn = LinearLayout(context)
    private val discoverRotateIcon = BvComponents.createIconView(context, R.drawable.ic_refresh_16, 16, ColorRole.TextSecondary)
    private val discoverRotateText = TextView(context)
    private val discoverToggleBtn = ImageView(context)
    private val discoverGrid = LinearLayout(context)
    private val discoverHintLabel = TextView(context)

    // Floating suggestions + hint
    private val hintLabel = TextView(context)
    private val suggestionPanel = FrameLayout(context)
    private val suggestionRecycler = RecyclerView(context)

    // Results (Video + UP主) & empty/error overlay
    private val resultsSwipe = BvSwipeRefreshLayout(context)
    private val resultsTopBlurLayout = ProgressiveTopBlurLayout(context)
    private val resultsRecycler = RecyclerView(context)
    private val usersSwipe = BvSwipeRefreshLayout(context)
    private val usersTopBlurLayout = ProgressiveTopBlurLayout(context)
    private val usersRecycler = RecyclerView(context)
    private val stateOverlay = StateOverlayView(context)

    // State
    private val sortOrders = listOf("totalrank", "click", "pubdate", "dm")
    private var searchTypeIndex = 0 // 0=视频, 1=UP主
    private var videoSortIndex = 0
    private var currentKeyword = ""
    private var defaultKeyword = ""
    private var defaultShowName = ""
    private var showingSearchFlow = false
    private var searchHeaderOffsetPx = 0f
    private var searchHeaderSnapAnimator: ValueAnimator? = null
    private var lastHeaderDragDir = 0

    private var hotItems: List<HotSearchWord> = emptyList()
    private var discoverPool: List<String> = emptyList()
    private var discoverOffset = 0
    private var discoverHidden = prefs.getBoolean(KEY_DISCOVER_HIDDEN, false)
    private var hotLoading = false
    private var hotError = false
    private var hasLoadedLanding = false
    private var lastHotRefreshMs = 0L
    private var hotRefreshInFlight = false
    private var squareGen = 0
    private var placeholderGen = 0

    private var suggestions: List<String> = emptyList()
    private var suggestGen = 0
    private var suggestJob: Job? = null
    private var suppressingWatcher = false

    private val resultItems = ArrayList<VideoCardItem>()
    private val seenBvids = HashSet<String>()
    private val userItems = ArrayList<UserSearchItem>()
    private val seenMids = HashSet<Long>()
    private var currentPage = 1
    private var hasMore = true
    private var loading = false
    private var loadingMore = false
    private var showSkeleton = false
    private var footerState = FooterState.HIDDEN
    private var resultGen = 0
    private var transitionGen = 0
    private val slideSpring = PathInterpolator(0.22f, 1f, 0.36f, 1f)

    private var currentWidthDp = 760
    private var currentHeightDp = resources.configuration.screenHeightDp.coerceAtLeast(1)
    private var currentCols = 2
    private var expectedCoverW = 0
    private var expectedCoverH = 0
    private var lastPrefetchPos = -1
    private var topInsetPx = 0
    private var bottomDockInsetPx = 0
    private var isWideLanding = true
    private var compactWideLanding = false
    private var compactFilterLayout = false
    private var darkGlassOverride = false
    private var inlineExpandedFullscreen = false
    private var appliedCardDarkStyle: Boolean? = null
    private var lastAppliedAdapterDark: Boolean? = null

    // Left-edge / mid-screen interactive back to landing
    private var trackingEdgeBack = false
    private var lockedOutVerticalBack = false
    private var edgeDownX = 0f
    private var edgeDownY = 0f
    private var edgeVelocityTracker: VelocityTracker? = null

    private val suggestAdapter = SuggestAdapter()
    private val resultsAdapter = ResultsAdapter()
    private val usersAdapter = UsersAdapter()
    private val gridLayoutManager = GridLayoutManager(context, currentCols)
    private val spacingDecoration = GridSpacingDecoration()
    private val preloadSearchListener: () -> Unit = {
        post {
            if (!inlineMode && hotItems.isEmpty()) {
                hydrateFromPreloaderIfAvailable()
            }
        }
    }

    init {
        buildHeader()
        buildLandingViews()
        buildResultsAndSuggestions()
        layoutHierarchy()

        renderRecentSearches()
        rebuildDiscoverCard()
        rebuildHotCard()
        applyTheme()

        if (!inlineMode) {
            hydrateFromPreloaderIfAvailable()
        }
        if (initialKeyword.isNotBlank()) {
            submitSearch(initialKeyword)
        }
    }

    private fun buildHeader() {
        searchHeaderBar.clipChildren = false
        searchHeaderBar.clipToPadding = false
        searchHeaderBar.setPadding(0, 0, 0, BvTheme.dp(12))

        searchHeaderCard.apply {
            customBackdropSource = this@SearchPage
            enableLiveBlur = false
            clipToOutline = false
            setShadowElevationDp(2.5f)
            setShadowEnabled(false)
            clipChildren = false
            clipToPadding = false
        }
        headerCardContent.apply {
            orientation = LinearLayout.VERTICAL
            clipChildren = false
            clipToPadding = false
        }

        headerRow.orientation = LinearLayout.HORIZONTAL
        headerRow.gravity = Gravity.CENTER_VERTICAL

        backBtn.apply {
            setImageResource(if (inlineMode) R.drawable.ic_arrow_left_18 else R.drawable.ic_arrow_left_20)
            scaleType = ImageView.ScaleType.CENTER_INSIDE
            setPadding(BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8))
            contentDescription = "返回"
            visibility = if (inlineMode) VISIBLE else GONE
            BvComponents.applyPressFeedback(this)
            setOnClickListener { returnToLanding() }
        }
        headerRow.addView(backBtn, LinearLayout.LayoutParams(BvTheme.dp(36), BvTheme.dp(36)).apply {
            marginEnd = BvTheme.dp(8)
        })

        searchBarWrap.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            val leadPad = BvTheme.dp(if (inlineMode) 11 else 14)
            setPadding(leadPad, 0, BvTheme.dp(8), 0)
        }
        searchBarWrap.addView(
            searchIcon,
            LinearLayout.LayoutParams(
                BvTheme.dp(if (inlineMode) 16 else 18),
                BvTheme.dp(if (inlineMode) 16 else 18),
            ).apply {
                marginEnd = BvTheme.dp(8)
            },
        )
        searchInput.apply {
            hint = "搜索视频"
            background = null
            isSingleLine = true
            imeOptions = EditorInfo.IME_ACTION_SEARCH
            setPadding(0, 0, 0, 0)
            setOnFocusChangeListener { _, hasFocus ->
                if (hasFocus) setSearchHeaderCollapsed(false, animated = true)
            }
            setOnEditorActionListener { _, actionId, _ ->
                if (actionId == EditorInfo.IME_ACTION_SEARCH) {
                    val q = text?.toString()?.trim().orEmpty()
                    val resolved = q.ifBlank { defaultKeyword }
                    if (resolved.isNotBlank()) submitSearch(resolved)
                    true
                } else {
                    false
                }
            }
            addTextChangedListener(object : TextWatcher {
                override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
                override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
                override fun afterTextChanged(s: Editable?) {
                    if (suppressingWatcher) return
                    val q = s?.toString()?.trim().orEmpty()
                    clearBtn.visibility = if (q.isEmpty()) GONE else VISIBLE
                    if (q.isEmpty()) {
                        exitSearchToLanding(resignKeyboard = false)
                    } else {
                        onQueryTextChanged(q)
                    }
                }
            })
        }
        searchBarWrap.addView(searchInput, LinearLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, 1f))
        clearBtn.apply {
            visibility = GONE
            setPadding(BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8))
            setOnClickListener {
                suppressingWatcher = true
                searchInput.setText("")
                suppressingWatcher = false
                clearBtn.visibility = GONE
                exitSearchToLanding(resignKeyboard = false)
            }
        }
        searchBarWrap.addView(clearBtn, LinearLayout.LayoutParams(BvTheme.dp(34), BvTheme.dp(34)))

        headerRow.addView(
            searchBarWrap,
            LinearLayout.LayoutParams(0, BvTheme.dp(if (inlineMode) 36 else 44), 1f),
        )
        headerCardContent.addView(headerRow, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        typeBar.setTitles(listOf("视频", "UP主"))
        typeBar.onSelectionChanged = { idx ->
            if (searchTypeIndex != idx) {
                searchTypeIndex = idx
                sortBar.visibility = if (idx == 0) VISIBLE else GONE
                updateFilterBarAppearance()
                updateScrollInsets()
                if (currentKeyword.isNotBlank()) {
                    executeSearch(currentKeyword, reset = true)
                }
            }
        }
        sortBar.setTitles(listOf("综合排序", "最多播放", "最新发布", "最多弹幕"))
        sortBar.onSelectionChanged = { idx ->
            if (videoSortIndex != idx) {
                videoSortIndex = idx
                if (currentKeyword.isNotBlank() && searchTypeIndex == 0) {
                    executeSearch(currentKeyword, reset = true)
                }
            }
        }
        filterContainer.visibility = GONE
        applyFilterContainerOrientation(compact = false)
        headerCardContent.addView(filterContainer, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        inlineHeaderDivider.visibility = GONE
        headerCardContent.addView(inlineHeaderDivider, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 1))

        searchHeaderCard.addView(
            headerCardContent,
            FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT),
        )
        searchHeaderBar.addView(
            searchHeaderCard,
            FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT),
        )

        buildLandingSearchPreview()
    }

    private fun buildLandingSearchPreview() {
        landingSearchPreview.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            visibility = GONE
            isClickable = false
            isFocusable = false
        }
        landingPreviewBackBtn.apply {
            setImageResource(if (inlineMode) R.drawable.ic_arrow_left_18 else R.drawable.ic_arrow_left_20)
            scaleType = ImageView.ScaleType.CENTER_INSIDE
            setPadding(BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8), BvTheme.dp(8))
            visibility = if (inlineMode || isPushedOnHost()) VISIBLE else GONE
        }
        landingSearchPreview.addView(
            landingPreviewBackBtn,
            LinearLayout.LayoutParams(BvTheme.dp(36), BvTheme.dp(36)).apply {
                marginEnd = BvTheme.dp(8)
            },
        )
        landingPreviewWrap.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            val leadPad = BvTheme.dp(if (inlineMode) 11 else 14)
            setPadding(leadPad, 0, BvTheme.dp(8), 0)
        }
        landingPreviewWrap.addView(
            landingPreviewIcon,
            LinearLayout.LayoutParams(
                BvTheme.dp(if (inlineMode) 16 else 18),
                BvTheme.dp(if (inlineMode) 16 else 18),
            ).apply {
                marginEnd = BvTheme.dp(8)
            },
        )
        landingPreviewText.apply {
            text = "搜索视频"
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            setPadding(0, 0, 0, 0)
        }
        landingPreviewWrap.addView(
            landingPreviewText,
            LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f),
        )
        landingSearchPreview.addView(
            landingPreviewWrap,
            LinearLayout.LayoutParams(0, BvTheme.dp(if (inlineMode) 36 else 44), 1f),
        )
    }

    private fun syncLandingSearchPreview() {
        val edgePx = currentEdgePx()
        val handleH = inlineHandleHeightPx()
        val fieldTop = topInsetPx + handleH + BvTheme.dp(if (isInlineCompact()) 6 else 16)
        val fieldH = BvTheme.dp(if (inlineMode) 36 else 44)
        val fieldBottom = BvTheme.dp(if (isInlineCompact()) 6 else 12)
        val headerH = (fieldTop + fieldH + fieldBottom).coerceAtLeast(1).toFloat()
        val clamped = landingScroll.scrollY.coerceAtLeast(0).toFloat().coerceAtMost(headerH)
        val fadeDist = (headerH * 0.82f).coerceAtLeast(1f)
        landingPreviewTargetAlpha = if (clamped >= headerH - 0.5f) {
            0f
        } else {
            (1f - clamped / fadeDist).coerceIn(0f, 1f)
        }
        val lp = (landingSearchPreview.layoutParams as? FrameLayout.LayoutParams)
            ?: FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)
        if (lp.topMargin != fieldTop || lp.leftMargin != edgePx || lp.rightMargin != edgePx) {
            lp.topMargin = fieldTop
            lp.leftMargin = edgePx
            lp.rightMargin = edgePx
            landingSearchPreview.layoutParams = lp
        }
        landingPreviewBackBtn.visibility = if (inlineMode || isPushedOnHost()) VISIBLE else GONE
        landingPreviewText.text = searchInput.hint?.takeIf { it.isNotBlank() } ?: "搜索视频"
        landingSearchPreview.translationY = -clamped
    }

    private fun hideLandingSearchPreview() {
        landingSearchPreview.animate().setListener(null).cancel()
        landingSearchPreview.visibility = GONE
        landingSearchPreview.translationX = 0f
        landingSearchPreview.alpha = 1f
    }

    private fun applyFilterContainerOrientation(compact: Boolean) {
        compactFilterLayout = compact
        filterContainer.removeAllViews()
        if (compact) {
            filterContainer.orientation = LinearLayout.VERTICAL
            filterContainer.addView(typeBar, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(32)))
            filterContainer.addView(
                sortBar,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(32)).apply {
                    topMargin = BvTheme.dp(8)
                },
            )
        } else {
            filterContainer.orientation = LinearLayout.HORIZONTAL
            filterContainer.gravity = Gravity.CENTER_VERTICAL
            filterContainer.addView(typeBar, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(32)))
            filterContainer.addView(filterSpacer, LinearLayout.LayoutParams(0, 1, 1f).apply {
                marginStart = BvTheme.dp(16)
            })
            filterContainer.addView(sortBar, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, BvTheme.dp(32)))
        }
    }

    private fun buildLandingViews() {
        landingContent.orientation = LinearLayout.VERTICAL

        // 1. Hot Search card
        hotCard.orientation = LinearLayout.VERTICAL
        hotCard.setPadding(BvTheme.dp(16), BvTheme.dp(16), BvTheme.dp(16), BvTheme.dp(16))
        hotHeader.orientation = LinearLayout.HORIZONTAL
        hotHeader.gravity = Gravity.CENTER_VERTICAL
        hotHeader.addView(hotIcon, LinearLayout.LayoutParams(BvTheme.dp(18), BvTheme.dp(18)).apply {
            marginEnd = BvTheme.dp(8)
        })
        hotTitle.text = "B站热搜"
        hotHeader.addView(hotTitle, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        hotRefreshBtn.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = BvTheme.dp(34)
            setPadding(BvTheme.dp(8), BvTheme.dp(6), BvTheme.dp(4), BvTheme.dp(6))
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                if (!hotLoading) loadSearchSquare()
            }
        }
        hotRefreshBtn.addView(hotRefreshIcon, LinearLayout.LayoutParams(BvTheme.dp(16), BvTheme.dp(16)).apply {
            marginEnd = BvTheme.dp(4)
        })
        hotRefreshText.text = "刷新"
        hotRefreshBtn.addView(hotRefreshText)
        hotHeader.addView(hotRefreshBtn)
        hotCard.addView(hotHeader, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(34)))

        hotRowsContainer.orientation = LinearLayout.VERTICAL
        hotCard.addView(
            hotRowsContainer,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = BvTheme.dp(8)
            },
        )
        hotStatusLabel.apply {
            gravity = Gravity.CENTER
            minimumHeight = BvTheme.dp(68)
            setOnClickListener {
                if (!hotLoading) loadSearchSquare()
            }
        }
        hotCard.addView(
            hotStatusLabel,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = BvTheme.dp(12)
            },
        )

        // 2. Search History card
        historyCard.orientation = LinearLayout.VERTICAL
        historyCard.setPadding(BvTheme.dp(16), BvTheme.dp(16), BvTheme.dp(16), BvTheme.dp(16))
        histHeader.orientation = LinearLayout.HORIZONTAL
        histHeader.gravity = Gravity.CENTER_VERTICAL
        histHeader.addView(historyIcon, LinearLayout.LayoutParams(BvTheme.dp(18), BvTheme.dp(18)).apply {
            marginEnd = BvTheme.dp(8)
        })
        historyTitle.text = "搜索历史"
        histHeader.addView(historyTitle, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        historyClearBtn.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = BvTheme.dp(34)
            setPadding(BvTheme.dp(8), BvTheme.dp(6), BvTheme.dp(4), BvTheme.dp(6))
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                prefs.edit().remove(KEY_RECENT).apply()
                renderRecentSearches()
            }
        }
        historyClearBtn.addView(historyClearIcon, LinearLayout.LayoutParams(BvTheme.dp(16), BvTheme.dp(16)).apply {
            marginEnd = BvTheme.dp(4)
        })
        historyClearText.text = "清空"
        historyClearBtn.addView(historyClearText)
        histHeader.addView(historyClearBtn)
        historyCard.addView(histHeader, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(34)))

        historyCard.addView(
            historyGrid,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = BvTheme.dp(8)
            },
        )
        historyEmptyLabel.apply {
            text = "暂无搜索历史"
            gravity = Gravity.CENTER
            minimumHeight = BvTheme.dp(68)
        }
        historyCard.addView(
            historyEmptyLabel,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = BvTheme.dp(12)
            },
        )

        // 3. Search Discover card
        discoverCard.orientation = LinearLayout.VERTICAL
        discoverCard.setPadding(BvTheme.dp(16), BvTheme.dp(16), BvTheme.dp(16), BvTheme.dp(16))
        val discHeader = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        discoverTitle.text = "搜索发现"
        discHeader.addView(discoverTitle, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        discoverRotateBtn.apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = BvTheme.dp(34)
            setPadding(BvTheme.dp(8), BvTheme.dp(6), BvTheme.dp(4), BvTheme.dp(6))
            BvComponents.applyPressFeedback(this)
            setOnClickListener { rotateDiscoverTapped() }
        }
        discoverRotateBtn.addView(discoverRotateIcon, LinearLayout.LayoutParams(BvTheme.dp(16), BvTheme.dp(16)).apply {
            marginEnd = BvTheme.dp(4)
        })
        discoverRotateText.text = "换一换"
        discoverRotateBtn.addView(discoverRotateText)
        discHeader.addView(discoverRotateBtn, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            marginEnd = BvTheme.dp(4)
        })
        discoverToggleBtn.apply {
            scaleType = ImageView.ScaleType.CENTER_INSIDE
            setPadding(BvTheme.dp(9), BvTheme.dp(8), BvTheme.dp(9), BvTheme.dp(8))
            BvComponents.applyPressFeedback(this)
            setOnClickListener {
                discoverHidden = !discoverHidden
                prefs.edit().putBoolean(KEY_DISCOVER_HIDDEN, discoverHidden).apply()
                rebuildDiscoverCard()
            }
        }
        discHeader.addView(discoverToggleBtn, LinearLayout.LayoutParams(BvTheme.dp(36), BvTheme.dp(34)))
        discoverCard.addView(discHeader, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(34)))

        discoverGrid.orientation = LinearLayout.VERTICAL
        discoverCard.addView(
            discoverGrid,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = BvTheme.dp(8)
            },
        )
        discoverHintLabel.apply {
            gravity = Gravity.CENTER
            minimumHeight = BvTheme.dp(44)
        }
        discoverCard.addView(
            discoverHintLabel,
            LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = BvTheme.dp(8)
            },
        )

        assembleLandingSections(wide = true)

        landingScroll.isFillViewport = true
        landingScroll.clipToPadding = false
        landingScroll.isVerticalScrollBarEnabled = false
        landingScroll.setOnScrollChangeListener { _, _, scrollY, _, oldScrollY ->
            if (!showingSearchFlow) {
                val dy = scrollY - oldScrollY
                if (!inlineMode) BvGlassBackdropCoordinator.notifyContentScrolled(dy)
                if (dy > BvTheme.dp(4) && searchInput.hasFocus()) {
                    searchInput.clearFocus()
                    hideKeyboard()
                }
                if (!searchInput.hasFocus()) {
                    searchHeaderSnapAnimator?.cancel()
                    searchHeaderSnapAnimator = null
                    if (dy > 0) lastHeaderDragDir = 1 else if (dy < 0) lastHeaderDragDir = -1
                    val headerH = currentSearchHeaderHeightPx()
                    val nextOffset = scrollY.coerceAtLeast(0).toFloat().coerceAtMost(headerH)
                    applySearchHeaderOffset(nextOffset)
                }
            }
        }
        landingScroll.addView(landingContent, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        landingSwipe.isEnabled = !inlineMode
        landingSwipe.setOnRefreshListener { loadLandingData() }
        landingBottomBlurLayout.enableBottomBlur = !inlineMode
        landingBottomBlurLayout.attachScrollView(landingScroll)
        landingBottomBlurLayout.addView(landingScroll, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        landingSwipe.addView(landingBottomBlurLayout, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        landingSwipe.setOnChildScrollUpCallback { _, _ -> landingScroll.canScrollVertically(-1) }
    }

    private fun assembleLandingSections(wide: Boolean) {
        isWideLanding = wide
        (hotCard.parent as? ViewGroup)?.removeView(hotCard)
        (historyCard.parent as? ViewGroup)?.removeView(historyCard)
        (discoverCard.parent as? ViewGroup)?.removeView(discoverCard)
        (topPairRow.parent as? ViewGroup)?.removeView(topPairRow)
        landingContent.removeAllViews()

        if (wide) {
            topPairRow.removeAllViews()
            topPairRow.addView(hotCard)
            topPairRow.addView(historyCard)
            landingContent.addView(
                topPairRow,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT),
            )
            landingContent.addView(
                discoverCard,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                    topMargin = BvTheme.dp(if (compactWideLanding) 12 else 16)
                },
            )
        } else {
            landingContent.addView(
                hotCard,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT),
            )
            landingContent.addView(
                historyCard,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                    topMargin = BvTheme.dp(12)
                },
            )
            landingContent.addView(
                discoverCard,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                    topMargin = BvTheme.dp(12)
                },
            )
        }
    }

    private fun buildResultsAndSuggestions() {
        resultsRecycler.apply {
            setHasFixedSize(true)
            setItemViewCacheSize(12)
            setRecycledViewPool(sharedPool)
            layoutManager = gridLayoutManager
            adapter = resultsAdapter
            addItemDecoration(spacingDecoration)
            itemAnimator = null
            clipToPadding = false
            isVerticalScrollBarEnabled = false
            addOnScrollListener(createResultScrollListener(isUsers = false))
        }
        gridLayoutManager.spanSizeLookup = object : GridLayoutManager.SpanSizeLookup() {
            override fun getSpanSize(position: Int): Int {
                return if (!showSkeleton && position >= resultItems.size) currentCols else 1
            }
        }
        resultsSwipe.isEnabled = !inlineMode
        resultsSwipe.setOnRefreshListener {
            if (currentKeyword.isNotBlank() && !loading) executeSearch(currentKeyword, reset = true)
            else resultsSwipe.isRefreshing = false
        }
        resultsTopBlurLayout.enableBottomBlur = !inlineMode
        resultsTopBlurLayout.attachRecyclerView(resultsRecycler)
        resultsTopBlurLayout.addView(resultsRecycler, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        resultsSwipe.addView(resultsTopBlurLayout, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        resultsSwipe.setOnChildScrollUpCallback { _, _ -> resultsRecycler.canScrollVertically(-1) }
        resultsSwipe.visibility = GONE

        usersRecycler.apply {
            layoutManager = LinearLayoutManager(context)
            adapter = usersAdapter
            itemAnimator = null
            clipToPadding = false
            isVerticalScrollBarEnabled = false
            addOnScrollListener(createResultScrollListener(isUsers = true))
        }
        usersSwipe.isEnabled = !inlineMode
        usersSwipe.setOnRefreshListener {
            if (currentKeyword.isNotBlank() && !loading) executeSearch(currentKeyword, reset = true)
            else usersSwipe.isRefreshing = false
        }
        usersTopBlurLayout.enableBottomBlur = !inlineMode
        usersTopBlurLayout.attachRecyclerView(usersRecycler)
        usersTopBlurLayout.addView(usersRecycler, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        usersSwipe.addView(usersTopBlurLayout, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        usersSwipe.setOnChildScrollUpCallback { _, _ -> usersRecycler.canScrollVertically(-1) }
        usersSwipe.visibility = GONE

        hintLabel.apply {
            gravity = Gravity.CENTER
            maxLines = 2
            visibility = GONE
            setOnClickListener {
                val q = searchInput.text?.toString()?.trim().orEmpty()
                if (q.isNotBlank()) submitSearch(q)
            }
        }

        suggestionRecycler.apply {
            layoutManager = LinearLayoutManager(context)
            adapter = suggestAdapter
            itemAnimator = null
            isVerticalScrollBarEnabled = false
        }
        suggestionPanel.apply {
            elevation = BvTheme.dpF(8f)
            outlineProvider = ViewOutlineProvider.BACKGROUND
            clipToOutline = true
            clipChildren = true
            visibility = GONE
            addView(suggestionRecycler, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        }
    }

    private fun createResultScrollListener(isUsers: Boolean): RecyclerView.OnScrollListener {
        return object : RecyclerView.OnScrollListener() {
            override fun onScrolled(rv: RecyclerView, dx: Int, dy: Int) {
                if (!inlineMode) BvGlassBackdropCoordinator.notifyContentScrolled(dy)
                if (searchHeaderCard.chromeVisible && searchHeaderCard.enableLiveBlur && searchHeaderBar.visibility == VISIBLE) {
                    searchHeaderCard.postInvalidateOnAnimation()
                }
                if (showingSearchFlow && !searchInput.hasFocus()) {
                    val hasItems = if (isUsers) userItems.isNotEmpty() else (!showSkeleton && resultItems.isNotEmpty())
                    if (hasItems) {
                        searchHeaderSnapAnimator?.cancel()
                        searchHeaderSnapAnimator = null
                        val headerH = currentSearchHeaderHeightPx()
                        val scrollOffset = exactTopScrollPx(rv)
                        // Strictly reveal the floating header only near the very top; never pull back mid-list or bottom.
                        val nextOffset = if (scrollOffset <= headerH) {
                            scrollOffset.toFloat().coerceIn(0f, headerH)
                        } else {
                            headerH
                        }
                        if (dy > 0) lastHeaderDragDir = 1 else if (dy < 0) lastHeaderDragDir = -1
                        applySearchHeaderOffset(nextOffset)
                    }
                }
                if (dy <= 0 || loading || loadingMore || !hasMore || footerState == FooterState.ERROR) return
                val lm = rv.layoutManager
                val lastPos = when (lm) {
                    is GridLayoutManager -> lm.findLastVisibleItemPosition()
                    is LinearLayoutManager -> lm.findLastVisibleItemPosition()
                    else -> -1
                }
                val total = if (isUsers) userItems.size else resultItems.size
                if (!isUsers && !showSkeleton && dy >= 0 && lastPos > lastPrefetchPos) {
                    lastPrefetchPos = lastPos
                    prefetchAhead(lastPos + 1)
                }
                val threshold = if (isUsers) 3 else 10
                if (total > 0 && lastPos >= total - threshold && currentKeyword.isNotBlank()) {
                    if (rv.isComputingLayout) rv.post { executeSearch(currentKeyword, reset = false) }
                    else executeSearch(currentKeyword, reset = false)
                }
            }

            override fun onScrollStateChanged(rv: RecyclerView, newState: Int) {
                if (newState == RecyclerView.SCROLL_STATE_DRAGGING) {
                    hideKeyboard()
                } else if (newState == RecyclerView.SCROLL_STATE_IDLE) {
                    snapSearchHeaderOnIdle(rv)
                    if (!inlineMode) {
                        BvGlassBackdropCoordinator.notifyScrollIdle()
                    }
                    if (searchHeaderCard.chromeVisible && searchHeaderCard.enableLiveBlur) {
                        searchHeaderCard.postInvalidateOnAnimation()
                    }
                }
            }
        }
    }

    private fun layoutHierarchy() {
        addView(landingSwipe, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        addView(landingSearchPreview, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        addView(resultsSwipe, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        addView(usersSwipe, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        addView(stateOverlay, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        addView(
            hintLabel,
            FrameLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply {
                topMargin = BvTheme.dp(110)
                leftMargin = BvTheme.dp(24)
                rightMargin = BvTheme.dp(24)
            },
        )
        addView(suggestionPanel, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        inlineHandleBar.apply {
            visibility = if (inlineMode && onToggleInlineFullscreen != null) VISIBLE else GONE
            onRequestExpand = {
                this@SearchPage.translationY = 0f
                onToggleInlineFullscreen?.invoke(this@SearchPage, true)
            }
            onRequestCollapse = {
                this@SearchPage.translationY = 0f
                onToggleInlineFullscreen?.invoke(this@SearchPage, false)
            }
            onRequestDismiss = {
                this@SearchPage.translationY = 0f
                onCloseInline?.invoke()
            }
            onDragDelta = { dy, expanded ->
                this@SearchPage.translationY = if (!expanded) {
                    if (dy >= 0f) {
                        dy.coerceAtMost(BvTheme.dpF(140f))
                    } else {
                        val up = (-dy).coerceAtLeast(0f)
                        -(up / (1f + up / BvTheme.dpF(48f))).coerceAtMost(BvTheme.dpF(24f))
                    }
                } else {
                    dy.coerceAtLeast(0f).coerceAtMost(BvTheme.dpF(140f))
                }
            }
            onDragCancel = {
                this@SearchPage.animate()
                    .translationY(0f)
                    .setDuration(140L)
                    .setInterpolator(DecelerateInterpolator())
                    .start()
            }
        }
        addView(searchHeaderBar, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        addView(inlineHandleBar, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(22), Gravity.TOP))
        searchHeaderBar.addOnLayoutChangeListener { _, _, top, _, bottom, _, oldTop, _, oldBottom ->
            val newH = (bottom - top).coerceAtLeast(0)
            val oldH = (oldBottom - oldTop).coerceAtLeast(0)
            if (newH > 0 && newH != oldH && showingSearchFlow) {
                post {
                    if (!isAttachedToWindow || !showingSearchFlow) return@post
                    val activeRv = if (searchTypeIndex == 0) resultsRecycler else usersRecycler
                    val atTop = !activeRv.canScrollVertically(-1) || exactTopScrollPx(activeRv) <= BvTheme.dp(8)
                    updateScrollInsets()
                    if (atTop) {
                        if (searchTypeIndex == 0) {
                            gridLayoutManager.scrollToPositionWithOffset(0, 0)
                        } else {
                            (usersRecycler.layoutManager as? LinearLayoutManager)?.scrollToPositionWithOffset(0, 0)
                        }
                    }
                }
            }
        }
    }

    private fun prefetchAhead(startIdx: Int) {
        if (expectedCoverW <= 0 || expectedCoverH <= 0 || startIdx >= resultItems.size) return
        val end = (startIdx + currentCols * 2).coerceAtMost(resultItems.size)
        for (i in startIdx until end) {
            BvImageLoader.prefetchCover(context, resultItems[i].coverUrl, expectedCoverW, expectedCoverH, 0f)
        }
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        updateBackButtonVisibility()
        if (inlineMode && !hasLoadedLanding && currentKeyword.isBlank()) {
            ensureLoaded()
        }
    }

    override fun onDetachedFromWindow() {
        super.onDetachedFromWindow()
        BvContentPreloader.removeSearchListener(preloadSearchListener)
        searchHeaderSnapAnimator?.cancel()
        searchHeaderSnapAnimator = null
        hideLandingSearchPreview()
        suggestJob?.cancel()
        edgeVelocityTracker?.recycle()
        edgeVelocityTracker = null
        hotRefreshInFlight = false
        scope.cancel()
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (h > 0) {
            val density = resources.displayMetrics.density.coerceAtLeast(1f)
            val newH = (h / density).toInt()
            if (newH != currentHeightDp) {
                currentHeightDp = newH
                post {
                    if (!isAttachedToWindow) return@post
                    val wantCompactWide = computeCompactWideLanding()
                    if (wantCompactWide != compactWideLanding) {
                        compactWideLanding = wantCompactWide
                        applyLandingCompactMetrics()
                        rebuildHotCard()
                        renderRecentSearches()
                        rebuildDiscoverCard()
                        requestLayout()
                    }
                }
            }
        }
    }

    private fun computeCompactWideLanding(): Boolean {
        if (!isWideLanding || isInlineCompact()) return false
        val density = resources.displayMetrics.density.coerceAtLeast(1f)
        val headerDp = ((topInsetPx + BvTheme.dp(72)) / density).toInt()
        val bottomDockDp = (bottomDockInsetPx / density).toInt()
        val availLandingHeightDp = currentHeightDp - headerDp - bottomDockDp
        val aspect = currentWidthDp.toFloat() / currentHeightDp.coerceAtLeast(1).toFloat()
        return availLandingHeightDp < 560 || aspect >= 1.48f
    }

    private fun applyLandingCompactMetrics() {
        val compact = compactWideLanding || !isWideLanding
        val cardPad = BvTheme.dp(if (compact) 12 else 16)
        hotCard.setPadding(cardPad, cardPad, cardPad, cardPad)
        historyCard.setPadding(cardPad, cardPad, cardPad, cardPad)
        discoverCard.setPadding(cardPad, cardPad, cardPad, cardPad)

        val headerH = BvTheme.dp(if (compact) 30 else 34)
        (hotHeader.layoutParams as? LinearLayout.LayoutParams)?.height = headerH
        (histHeader.layoutParams as? LinearLayout.LayoutParams)?.height = headerH
        val btnMinH = BvTheme.dp(if (compact) 30 else 34)
        val btnPadV = BvTheme.dp(if (compact) 4 else 6)
        hotRefreshBtn.minimumHeight = btnMinH
        hotRefreshBtn.setPadding(BvTheme.dp(8), btnPadV, BvTheme.dp(4), btnPadV)
        historyClearBtn.minimumHeight = btnMinH
        historyClearBtn.setPadding(BvTheme.dp(8), btnPadV, BvTheme.dp(4), btnPadV)

        val bodyTop = BvTheme.dp(if (compact) 6 else 8)
        (hotRowsContainer.layoutParams as? LinearLayout.LayoutParams)?.topMargin = bodyTop
        (historyGrid.layoutParams as? LinearLayout.LayoutParams)?.topMargin = bodyTop
        if (isWideLanding) {
            (discoverCard.layoutParams as? LinearLayout.LayoutParams)?.topMargin = BvTheme.dp(if (compact) 12 else 16)
        }
        hotHeader.requestLayout()
        histHeader.requestLayout()
        hotRowsContainer.requestLayout()
        historyGrid.requestLayout()
        discoverCard.requestLayout()
    }

    private fun isInlineCompact(): Boolean = inlineMode && !inlineExpandedFullscreen

    private fun inlineHandleHeightPx(): Int =
        if (inlineMode && onToggleInlineFullscreen != null) BvTheme.dp(22) else 0

    fun setInlineSheetState(expanded: Boolean, topInset: Int, bottomInset: Int, darkGlass: Boolean) {
        val stateChanged = inlineExpandedFullscreen != expanded || darkGlassOverride != darkGlass
        inlineExpandedFullscreen = expanded
        darkGlassOverride = darkGlass
        translationY = 0f
        inlineHandleBar.setExpandedState(expanded)
        applyInsets(topInset, bottomInset)
        if (stateChanged) {
            applyTheme()
        }
        requestLayout()
    }

    fun setInlineExpandedState(expanded: Boolean) {
        if (inlineExpandedFullscreen == expanded) return
        inlineExpandedFullscreen = expanded
        translationY = 0f
        inlineHandleBar.setExpandedState(expanded)
        applyTheme()
        applyInsets(topInsetPx, bottomDockInsetPx)
        requestLayout()
    }

    fun applyInsets(topPx: Int, bottomPx: Int) {
        val density = resources.displayMetrics.density.coerceAtLeast(1f)
        val targetWidthDp = if (isInlineCompact()) {
            420
        } else if (width > 0) {
            (width / density).toInt().coerceAtLeast(1)
        } else {
            resources.configuration.screenWidthDp
        }
        updateGridWidth(targetWidthDp, bottomPx, topPx)
    }

    fun updateGridWidth(
        widthDp: Int,
        bottomDockInsetPx: Int,
        topInsetPx: Int,
        topDockOcclusionPx: Int = 0,
        bottomDockOcclusionPx: Int = 0,
    ) {
        val density = resources.displayMetrics.density.coerceAtLeast(1f)
        this.currentWidthDp = widthDp
        this.currentHeightDp = if (height > 0) (height / density).toInt() else resources.configuration.screenHeightDp
        this.topInsetPx = topInsetPx
        this.bottomDockInsetPx = bottomDockInsetPx
        val topOcc = if (inlineMode) 0 else topDockOcclusionPx
        val botOcc = if (inlineMode) 0 else bottomDockOcclusionPx
        landingBottomBlurLayout.bottomEdgeOcclusionPx = botOcc
        resultsTopBlurLayout.topEdgeOcclusionPx = topOcc
        resultsTopBlurLayout.bottomEdgeOcclusionPx = botOcc
        usersTopBlurLayout.topEdgeOcclusionPx = topOcc
        usersTopBlurLayout.bottomEdgeOcclusionPx = botOcc

        val edgePx = currentEdgePx()
        val wantCompactFilter = widthDp < 540
        if (wantCompactFilter != compactFilterLayout) {
            applyFilterContainerOrientation(wantCompactFilter)
        }

        val wantWideLanding = widthDp >= 680
        val wideChanged = wantWideLanding != isWideLanding
        if (wideChanged) {
            assembleLandingSections(wantWideLanding)
        }
        val wantCompactWide = computeCompactWideLanding()
        val compactChanged = wantCompactWide != compactWideLanding
        compactWideLanding = wantCompactWide
        if (wideChanged || compactChanged) {
            applyLandingCompactMetrics()
            rebuildHotCard()
        }
        renderRecentSearches()
        rebuildDiscoverCard()

        val cols = when {
            widthDp < 340 -> 1
            widthDp < 620 -> 2
            widthDp < 880 -> 3
            else -> 4
        }
        val totalWidthPx = BvTheme.dp(widthDp).coerceAtLeast(1)
        val usablePx = (totalWidthPx - edgePx * 2 - BvTheme.dp(BvTheme.Layout.GRID_GAP) * (cols - 1)).coerceAtLeast(160)
        expectedCoverW = usablePx / cols
        expectedCoverH = (expectedCoverW * 9f / 16f).toInt().coerceAtLeast(90)

        if (cols != currentCols) {
            currentCols = cols
            gridLayoutManager.spanCount = cols
            spacingDecoration.cols = cols
            resultsRecycler.invalidateItemDecorations()
        }

        updateSearchHeaderAppearance()
        updateScrollInsets()
        updateBackButtonVisibility()
        searchHeaderBar.requestLayout()
    }

    private fun currentEdgePx(): Int {
        val edgeDp = if (isInlineCompact() || currentWidthDp < 420) BvTheme.Layout.EDGE_COMPACT else BvTheme.Layout.EDGE_WIDE
        return BvTheme.dp(edgeDp)
    }

    private fun isHeaderCardMode(): Boolean = showingSearchFlow || filterContainer.visibility == VISIBLE

    private fun resultsTopInsetPx(): Int {
        val handleH = inlineHandleHeightPx()
        val fieldH = BvTheme.dp(if (isInlineCompact()) 36 else 44)
        if (!isHeaderCardMode()) {
            val fieldTop = topInsetPx + handleH + BvTheme.dp(if (isInlineCompact()) 6 else 16)
            val fieldBottom = BvTheme.dp(if (isInlineCompact()) 6 else 12)
            return fieldTop + fieldH + fieldBottom
        }
        val cardTop = topInsetPx + handleH + BvTheme.dp(if (isInlineCompact()) 6 else 10)
        val padV = BvTheme.dp(if (isInlineCompact()) 8 else 10)
        val filterGap = BvTheme.dp(if (isInlineCompact()) 6 else 8)
        val filterH = if (compactFilterLayout && searchTypeIndex == 0) BvTheme.dp(72) else BvTheme.dp(32)
        val formulaBottom = cardTop + padV + fieldH + padV +
            if (filterContainer.visibility == VISIBLE) filterGap + filterH else 0
        val measuredBottom = if (
            filterContainer.visibility == VISIBLE &&
            searchHeaderBar.height > 0 &&
            !searchHeaderBar.isLayoutRequested &&
            !searchHeaderCard.isLayoutRequested
        ) {
            searchHeaderCard.top + searchHeaderCard.height
        } else {
            0
        }
        return maxOf(formulaBottom, measuredBottom) + BvTheme.dp(8)
    }

    private fun updateScrollInsets() {
        val edgePx = currentEdgePx()
        val handleH = inlineHandleHeightPx()
        val fieldTop = topInsetPx + handleH + BvTheme.dp(if (isInlineCompact()) 6 else 16)
        val fieldH = BvTheme.dp(if (isInlineCompact()) 36 else 44)
        val fieldBottom = BvTheme.dp(if (isInlineCompact()) 6 else 12)
        val landingTop = fieldTop + fieldH + fieldBottom

        (landingSwipe.layoutParams as? FrameLayout.LayoutParams)?.topMargin = 0
        landingContent.setPadding(
            edgePx,
            landingTop + BvTheme.dp(4),
            edgePx,
            bottomDockInsetPx + BvTheme.dp(if (compactWideLanding) 16 else 32),
        )
        landingSwipe.setProgressViewOffset(false, landingTop, landingTop + BvTheme.dp(48))

        val resultsTop = resultsTopInsetPx()
        resultsRecycler.setPadding(edgePx, resultsTop, edgePx, bottomDockInsetPx + BvTheme.dp(32))
        usersRecycler.setPadding(edgePx, resultsTop, edgePx, bottomDockInsetPx + BvTheme.dp(24))
        resultsSwipe.setProgressViewOffset(false, resultsTop, resultsTop + BvTheme.dp(48))
        usersSwipe.setProgressViewOffset(false, resultsTop, resultsTop + BvTheme.dp(48))

        val cardTop = topInsetPx + handleH + BvTheme.dp(if (isInlineCompact()) 6 else 10)
        val cardPadV = BvTheme.dp(if (isInlineCompact()) 8 else 10)
        val suggestTop = if (isHeaderCardMode()) {
            val measuredCardBottom = if (
                searchHeaderCard.height > 0 &&
                !searchHeaderCard.isLayoutRequested &&
                filterContainer.visibility != VISIBLE
            ) {
                searchHeaderCard.top + searchHeaderCard.height
            } else {
                0
            }
            maxOf(cardTop + cardPadV + fieldH + cardPadV, measuredCardBottom) + BvTheme.dp(8)
        } else {
            fieldTop + fieldH + BvTheme.dp(8)
        }
        (suggestionPanel.layoutParams as? FrameLayout.LayoutParams)?.apply {
            topMargin = suggestTop
            leftMargin = edgePx
            rightMargin = edgePx
        }
        (hintLabel.layoutParams as? FrameLayout.LayoutParams)?.topMargin = landingTop + BvTheme.dp(24)
    }

    override fun drawFastGlassBackdrop(
        canvas: Canvas,
        srcLeft: Int,
        srcTop: Int,
        srcRight: Int,
        srcBottom: Int,
    ): Boolean {
        if (!showingSearchFlow ||
            searchTypeIndex != 0 ||
            showSkeleton ||
            stateOverlay.visibility == VISIBLE ||
            suggestionPanel.visibility == VISIBLE ||
            resultsSwipe.visibility != VISIBLE
        ) {
            return false
        }
        val rx = resultsSwipe.left.toFloat() + resultsRecycler.left + resultsRecycler.translationX
        val ry = resultsSwipe.top.toFloat() + resultsRecycler.top + resultsRecycler.translationY
        val localTop = srcTop - ry
        val localBottom = srcBottom - ry
        for (i in 0 until resultsRecycler.childCount) {
            val child = resultsRecycler.getChildAt(i) ?: continue
            if (child.visibility != View.VISIBLE || child.alpha <= 0.01f) continue
            val cTop = child.top + child.translationY
            val cBottom = cTop + child.height * child.scaleY
            if (cBottom <= localTop || cTop >= localBottom) continue
            val cLeft = rx + child.left + child.translationX
            val cRight = cLeft + child.width * child.scaleX
            if (cRight <= srcLeft || cLeft >= srcRight) continue
            val cSave = canvas.save()
            canvas.translate(cLeft, ry + cTop)
            if (child is VideoCardView &&
                !child.isNotInterestedOverlayVisible &&
                child.scaleX == 1f &&
                child.scaleY == 1f &&
                child.alpha >= 0.99f
            ) {
                child.drawIntoBlurStrip(canvas, localTop - cTop, localBottom - cTop, simplifiedForHeavyGlass = true)
            } else {
                child.draw(canvas)
            }
            canvas.restoreToCount(cSave)
        }
        return true
    }

    private fun isPushedOnHost(): Boolean = parent is NavigationHostView || parent is PanelNavigationHost

    private fun updateBackButtonVisibility() {
        val show = inlineMode || isPushedOnHost() || showingSearchFlow
        backBtn.visibility = if (show) VISIBLE else GONE
    }

    private fun currentSearchHeaderHeightPx(): Float =
        if (showingSearchFlow) {
            maxOf(searchHeaderBar.height, resultsTopInsetPx()).coerceAtLeast(1).toFloat()
        } else {
            resultsTopInsetPx().coerceAtLeast(1).toFloat()
        }

    private fun applySearchHeaderOffset(offsetPx: Float) {
        val headerH = currentSearchHeaderHeightPx()
        val clamped = offsetPx.coerceIn(0f, headerH)
        searchHeaderOffsetPx = clamped
        searchHeaderBar.translationY = -clamped
        val fadeDist = (headerH * 0.82f).coerceAtLeast(1f)
        searchHeaderBar.alpha = (1f - clamped / fadeDist).coerceIn(0f, 1f)
        searchHeaderBar.visibility = if (clamped >= headerH - 0.5f) INVISIBLE else VISIBLE
        searchHeaderBar.isEnabled = clamped < headerH * 0.55f
        if (searchHeaderCard.chromeVisible && searchHeaderCard.enableLiveBlur && searchHeaderBar.visibility == VISIBLE) {
            searchHeaderCard.invalidate()
        }
        searchHeaderBar.invalidate()
    }

    private fun setSearchHeaderCollapsed(collapsed: Boolean, animated: Boolean) {
        val next = if (collapsed && searchInput.hasFocus()) false else collapsed
        val target = if (next) currentSearchHeaderHeightPx() else 0f
        searchHeaderSnapAnimator?.cancel()
        searchHeaderSnapAnimator = null
        searchHeaderBar.animate().setListener(null).setUpdateListener(null).cancel()
        if (!animated || BvTheme.reduceMotion || !isAttachedToWindow || kotlin.math.abs(searchHeaderOffsetPx - target) <= 0.5f) {
            applySearchHeaderOffset(target)
            return
        }
        val start = searchHeaderOffsetPx
        searchHeaderSnapAnimator = ValueAnimator.ofFloat(start, target).apply {
            duration = BvTheme.Motion.FADE_MS
            interpolator = slideSpring
            addUpdateListener { anim -> applySearchHeaderOffset(anim.animatedValue as Float) }
            start()
        }
    }

    private fun exactTopScrollPx(rv: RecyclerView): Int {
        val lm = rv.layoutManager ?: return Int.MAX_VALUE
        val firstPos = when (lm) {
            is GridLayoutManager -> lm.findFirstVisibleItemPosition()
            is LinearLayoutManager -> lm.findFirstVisibleItemPosition()
            else -> RecyclerView.NO_POSITION
        }
        if (firstPos == RecyclerView.NO_POSITION) return 0
        if (firstPos > 0) return Int.MAX_VALUE
        val firstChild = lm.findViewByPosition(0) ?: rv.getChildAt(0) ?: return 0
        return (rv.paddingTop - lm.getDecoratedTop(firstChild)).coerceAtLeast(0)
    }

    private fun snapSearchHeaderOnIdle(rv: RecyclerView) {
        if (!showingSearchFlow || searchInput.hasFocus()) return
        val headerH = currentSearchHeaderHeightPx()
        val scrollOffset = exactTopScrollPx(rv)
        if (scrollOffset <= BvTheme.dp(4)) {
            setSearchHeaderCollapsed(false, animated = true)
        } else {
            applySearchHeaderOffset(scrollOffset.toFloat().coerceAtMost(headerH))
        }
    }

    fun isScrolledToTop(): Boolean {
        return if (showingSearchFlow) {
            val activeRv = if (searchTypeIndex == 0) resultsRecycler else usersRecycler
            !activeRv.canScrollVertically(-1)
        } else {
            !landingScroll.canScrollVertically(-1)
        }
    }

    private fun hydrateFromPreloaderIfAvailable(): Boolean {
        val cached = BvContentPreloader.peekSearch() ?: return false
        if (cached.hot.isEmpty() && cached.discover.isEmpty() && cached.defaultShowName.isBlank()) {
            return false
        }
        if (cached.hot.isNotEmpty()) hotItems = cached.hot
        if (cached.discover.isNotEmpty()) {
            discoverPool = cached.discover
            discoverOffset = 0
        }
        if (cached.defaultKeyword.isNotBlank()) defaultKeyword = cached.defaultKeyword
        if (cached.defaultShowName.isNotBlank()) {
            defaultShowName = cached.defaultShowName
            val hintText = "大家都在搜：$defaultShowName"
            searchInput.hint = hintText
            landingPreviewText.text = hintText
        }
        hasLoadedLanding = true
        hotLoading = false
        hotError = false
        lastHotRefreshMs = cached.loadedAtMs.coerceAtLeast(1L)
        rebuildHotCard()
        rebuildDiscoverCard()
        BvContentPreloader.removeSearchListener(preloadSearchListener)
        return true
    }

    fun ensureLoaded() {
        if (!hasLoadedLanding) {
            if (!inlineMode && hydrateFromPreloaderIfAvailable()) {
                return
            }
            if (!inlineMode && BvContentPreloader.isSearchInFlight()) {
                BvContentPreloader.addSearchListener(preloadSearchListener)
                return
            }
            hasLoadedLanding = true
            loadLandingData()
        }
    }

    fun onSectionActivated() {
        if (!hasLoadedLanding) {
            ensureLoaded()
        } else if (hotItems.isEmpty()) {
            refreshHotIfNeeded(force = false)
        }
    }

    fun refreshHotIfNeeded(force: Boolean = false) {
        if (inlineMode) return
        if (!force && (showingSearchFlow || searchInput.hasFocus())) return
        if (hotRefreshInFlight) return
        if (!force && hasLoadedLanding && hotItems.isNotEmpty() &&
            (SystemClock.uptimeMillis() - lastHotRefreshMs) < HOT_REFRESH_COOLDOWN_MS
        ) {
            return
        }
        hasLoadedLanding = true
        loadSearchSquare(silent = !force && hotItems.isNotEmpty())
        loadSearchDefaultPlaceholder()
    }

    private fun loadLandingData() {
        loadSearchSquare(silent = false)
        loadSearchDefaultPlaceholder()
    }

    private fun loadSearchDefaultPlaceholder() {
        val gen = ++placeholderGen
        scope.launch {
            BvHttpClient.ensureSessionReady()
            val url = BiliCore.apiSearchDefaultUrl() ?: return@launch
            val body = BvHttpClient.rawGet(url, accountSlot = -2).getOrNull() ?: return@launch
            if (gen != placeholderGen) return@launch
            val parsed = BiliModels.parseSearchDefault(BiliCore.parseSearchDefault(body)) ?: return@launch
            defaultKeyword = parsed.keyword
            defaultShowName = parsed.showName
            if (defaultShowName.isNotBlank()) {
                val hintText = "大家都在搜：$defaultShowName"
                searchInput.hint = hintText
                landingPreviewText.text = hintText
            }
            BvContentPreloader.updateSearchCache(defaultKeyword = defaultKeyword, defaultShowName = defaultShowName)
        }
    }

    private fun loadSearchSquare(silent: Boolean = false) {
        val gen = ++squareGen
        hotRefreshInFlight = true
        if (!silent) {
            hotLoading = true
            hotError = false
            rebuildHotCard()
            if (!discoverHidden && discoverPool.isEmpty()) {
                rebuildDiscoverCard()
            }
        }

        scope.launch {
            try {
                BvHttpClient.ensureSessionReady()
                val squareUrl = BiliCore.apiSearchSquareUrl()
                val url = squareUrl ?: BiliCore.apiHotSearchUrl()
                if (url == null) {
                    if (gen != squareGen) return@launch
                    if (!silent) {
                        hotLoading = false
                        hotError = true
                        landingSwipe.isRefreshing = false
                        rebuildHotCard()
                        renderRecentSearches()
                        rebuildDiscoverCard()
                    }
                    return@launch
                }
                val body = BvHttpClient.rawGet(url, accountSlot = -2).getOrNull()
                if (gen != squareGen) return@launch
                if (!silent) {
                    hotLoading = false
                    landingSwipe.isRefreshing = false
                }

                if (body == null) {
                    if (!silent) {
                        hotError = true
                        if (hotItems.isNotEmpty() || discoverPool.isNotEmpty()) {
                            BvComponents.showToast(this@SearchPage, "刷新热搜失败", isError = true)
                        }
                        rebuildHotCard()
                        renderRecentSearches()
                        rebuildDiscoverCard()
                    }
                    return@launch
                }

                var updated = false
                if (url == squareUrl) {
                    val data = BiliModels.parseSearchSquare(BiliCore.parseSearchSquare(body))
                    if (data.hot.isNotEmpty() || (!silent && hotItems.isEmpty())) {
                        hotItems = data.hot
                        if (data.hot.isNotEmpty()) updated = true
                    }
                    if (data.discover.isNotEmpty() || (!silent && discoverPool.isEmpty())) {
                        discoverPool = data.discover
                        discoverOffset = 0
                        if (data.discover.isNotEmpty()) updated = true
                    }
                } else {
                    val list = BiliModels.parseSuggest(BiliCore.parseHotSearch(body)).mapIndexed { idx, kw ->
                        HotSearchWord(kw, kw, "", idx + 1)
                    }
                    if (list.isNotEmpty() || (!silent && hotItems.isEmpty())) {
                        hotItems = list
                        if (list.isNotEmpty()) updated = true
                    }
                }
                if (updated || hotItems.isNotEmpty() || discoverPool.isNotEmpty()) {
                    lastHotRefreshMs = SystemClock.uptimeMillis()
                }
                hotError = hotItems.isEmpty() && discoverPool.isEmpty()
                BvContentPreloader.updateSearchCache(hot = hotItems, discover = discoverPool)
                rebuildHotCard()
                rebuildDiscoverCard()
            } finally {
                if (gen == squareGen) {
                    hotRefreshInFlight = false
                }
            }
        }
    }

    private fun rotateDiscoverTapped() {
        val total = discoverPool.size
        if (total <= 10) {
            loadSearchSquare()
            return
        }
        discoverOffset = (discoverOffset + 10) % total
        rebuildDiscoverCard()
    }

    fun submitSearch(keyword: String) {
        val clean = keyword.trim()
        if (clean.isEmpty()) return
        suggestJob?.cancel()
        suggestGen++
        suggestions = emptyList()
        hideSuggestionPanel()
        hintLabel.visibility = GONE
        suppressingWatcher = true
        searchInput.setText(clean)
        searchInput.setSelection(clean.length)
        clearBtn.visibility = VISIBLE
        suppressingWatcher = false
        searchInput.clearFocus()
        hideKeyboard()
        saveRecentSearch(clean)
        renderRecentSearches()
        currentKeyword = clean
        executeSearch(clean, reset = true)
    }

    private fun onQueryTextChanged(term: String) {
        suggestJob?.cancel()
        hideLandingSearchPreview()
        val gen = ++suggestGen
        showingSearchFlow = true
        updateBackButtonVisibility()
        setSearchHeaderCollapsed(false, animated = true)
        filterContainer.visibility = GONE
        updateSearchHeaderAppearance()
        updateScrollInsets()
        landingSwipe.visibility = GONE
        resultsSwipe.visibility = GONE
        usersSwipe.visibility = GONE
        stateOverlay.hideAll()
        suggestions = emptyList()
        hideSuggestionPanel()
        hintLabel.text = ""
        hintLabel.visibility = GONE

        suggestJob = scope.launch {
            delay(300L)
            if (gen != suggestGen || !searchInput.hasFocus()) return@launch
            val url = BiliCore.apiSuggestUrl(term) ?: return@launch
            val body = BvHttpClient.rawGet(url, accountSlot = -2).getOrNull() ?: return@launch
            if (gen != suggestGen || !searchInput.hasFocus()) return@launch
            val list = BiliModels.parseSuggest(BiliCore.parseSuggest(body))
            suggestions = list
            if (list.isNotEmpty()) {
                hintLabel.visibility = GONE
                showSuggestionPanel()
            } else {
                hideSuggestionPanel()
                hintLabel.text = "按下搜索键，查找「$term」"
                hintLabel.visibility = VISIBLE
            }
        }
    }

    private fun fadeReveal(view: View) {
        view.animate().setListener(null).cancel()
        if (BvTheme.reduceMotion || !isAttachedToWindow) {
            view.alpha = 1f
            return
        }
        view.alpha = 0f
        view.animate()
            .alpha(1f)
            .setDuration(BvTheme.Motion.RELEASE_MS)
            .setInterpolator(DecelerateInterpolator())
            .start()
    }

    private fun showSuggestionPanel() {
        if (suggestions.isEmpty()) {
            hideSuggestionPanel()
            return
        }
        val wasHidden = suggestionPanel.visibility != VISIBLE
        val targetH = (BvTheme.dp(46) * suggestions.size).coerceAtMost(BvTheme.dp(276))
        (suggestionRecycler.layoutParams as? FrameLayout.LayoutParams)?.height = targetH
        suggestionPanel.visibility = VISIBLE
        if (wasHidden) fadeReveal(suggestionPanel)
        suggestAdapter.notifyDataSetChanged()
    }

    private fun hideSuggestionPanel() {
        suggestionPanel.visibility = GONE
    }

    private fun returnToLanding() {
        if (inlineMode && inlineExpandedFullscreen) {
            hideKeyboard()
            onToggleInlineFullscreen?.invoke(this, false)
            return
        }
        if (inlineMode) {
            hideKeyboard()
            onCloseInline?.invoke()
            return
        }
        if (parent is PanelNavigationHost) {
            hideKeyboard()
            (parent as PanelNavigationHost).pop(animated = true)
            return
        }
        if (parent is NavigationHostView) {
            hideKeyboard()
            (parent as NavigationHostView).pop(animated = true)
            return
        }
        if (!showingSearchFlow) return
        exitSearchToLanding(resignKeyboard = true)
    }

    private fun exitSearchToLanding(resignKeyboard: Boolean, animated: Boolean = true) {
        suggestJob?.cancel()
        suggestGen++
        resultGen++
        val tGen = ++transitionGen
        loading = false
        loadingMore = false
        showSkeleton = false
        resultsSwipe.isRefreshing = false
        usersSwipe.isRefreshing = false
        currentKeyword = ""
        suggestions = emptyList()
        hideSuggestionPanel()
        hintLabel.visibility = GONE
        stateOverlay.hideAll()
        showingSearchFlow = false
        lastHeaderDragDir = 0
        filterContainer.animate().setListener(null).cancel()
        filterContainer.visibility = GONE
        filterContainer.alpha = 1f
        searchHeaderBar.animate().setListener(null).cancel()
        searchHeaderBar.translationX = 0f
        if (resignKeyboard) {
            suppressingWatcher = true
            searchInput.setText("")
            suppressingWatcher = false
            clearBtn.visibility = GONE
            searchInput.clearFocus()
            hideKeyboard()
        }
        updateBackButtonVisibility()
        updateSearchHeaderAppearance()
        updateScrollInsets()
        searchHeaderSnapAnimator?.cancel()
        searchHeaderSnapAnimator = null
        val targetOffset = if (searchInput.hasFocus()) {
            0f
        } else {
            landingScroll.scrollY.coerceAtLeast(0).toFloat().coerceAtMost(currentSearchHeaderHeightPx())
        }
        applySearchHeaderOffset(targetOffset)
        if (!hasLoadedLanding) {
            ensureLoaded()
        }

        val activeResults = if (resultsSwipe.visibility == VISIBLE) resultsSwipe else if (usersSwipe.visibility == VISIBLE) usersSwipe else null
        resultsSwipe.animate().setListener(null).cancel()
        usersSwipe.animate().setListener(null).cancel()
        landingSwipe.animate().setListener(null).cancel()

        if (!animated || BvTheme.reduceMotion || !isAttachedToWindow) {
            hideLandingSearchPreview()
            resultsSwipe.visibility = GONE
            resultsSwipe.translationX = 0f
            resultsSwipe.alpha = 1f
            resultsSwipe.background = null
            usersSwipe.visibility = GONE
            usersSwipe.translationX = 0f
            usersSwipe.alpha = 1f
            usersSwipe.background = null
            landingSwipe.visibility = VISIBLE
            landingSwipe.translationX = 0f
            landingSwipe.alpha = 1f
            if (!inlineMode) {
                BvGlassBackdropCoordinator.invalidateAll()
                post { BvGlassBackdropCoordinator.invalidateAll() }
            }
            return
        }

        val shiftPx = BvTheme.dpF(28f)
        hideLandingSearchPreview()
        val landingShiftPx = BvTheme.dpF(20f)
        val targetHeaderAlpha = searchHeaderBar.alpha
        if (searchHeaderBar.visibility == VISIBLE && targetHeaderAlpha > 0.01f) {
            searchHeaderBar.translationX = -landingShiftPx
            searchHeaderBar.alpha = 0f
            searchHeaderBar.animate()
                .translationX(0f)
                .alpha(targetHeaderAlpha)
                .setDuration(220L)
                .setInterpolator(slideSpring)
                .start()
        }
        if (activeResults != null) {
            activeResults.animate()
                .translationX(shiftPx)
                .alpha(0f)
                .setDuration(200L)
                .setInterpolator(slideSpring)
                .withEndAction {
                    if (transitionGen == tGen && !showingSearchFlow) {
                        resultsSwipe.visibility = GONE
                        resultsSwipe.translationX = 0f
                        resultsSwipe.alpha = 1f
                        resultsSwipe.background = null
                        usersSwipe.visibility = GONE
                        usersSwipe.translationX = 0f
                        usersSwipe.alpha = 1f
                        usersSwipe.background = null
                    }
                }
                .start()
        } else {
            resultsSwipe.visibility = GONE
            usersSwipe.visibility = GONE
        }

        landingSwipe.visibility = VISIBLE
        landingSwipe.translationX = -landingShiftPx
        landingSwipe.alpha = 0f
        landingSwipe.animate()
            .translationX(0f)
            .alpha(1f)
            .setDuration(220L)
            .setInterpolator(slideSpring)
            .withEndAction {
                if (!inlineMode) BvGlassBackdropCoordinator.invalidateAll()
            }
            .start()
    }

    private fun executeSearch(keyword: String, reset: Boolean) {
        if (reset) {
            resultGen++
            val tGen = ++transitionGen
            val wasInLanding = !showingSearchFlow
            loading = true
            loadingMore = false
            lastPrefetchPos = -1
            currentPage = 1
            hasMore = true
            footerState = FooterState.HIDDEN
            showingSearchFlow = true
            updateBackButtonVisibility()
            sortBar.visibility = if (searchTypeIndex == 0) VISIBLE else GONE
            filterContainer.visibility = VISIBLE
            updateSearchHeaderAppearance()
            updateScrollInsets()
            setSearchHeaderCollapsed(false, animated = true)
            hideSuggestionPanel()
            hintLabel.visibility = GONE
            stateOverlay.hideAll()

            resultsSwipe.animate().setListener(null).cancel()
            usersSwipe.animate().setListener(null).cancel()
            filterContainer.animate().setListener(null).cancel()
            landingSwipe.animate().setListener(null).cancel()
            hideLandingSearchPreview()

            val targetPanel: View
            if (searchTypeIndex == 1) {
                showSkeleton = false
                resultsSwipe.visibility = GONE
                usersSwipe.visibility = VISIBLE
                targetPanel = usersSwipe
                userItems.clear()
                seenMids.clear()
                usersAdapter.notifyDataSetChanged()
                (usersRecycler.layoutManager as? LinearLayoutManager)?.scrollToPositionWithOffset(0, 0)
                stateOverlay.showLoading("正在搜索…")
            } else {
                showSkeleton = true
                usersSwipe.visibility = GONE
                resultsSwipe.visibility = VISIBLE
                targetPanel = resultsSwipe
                resultItems.clear()
                seenBvids.clear()
                resultsAdapter.notifyDataSetChanged()
                gridLayoutManager.scrollToPositionWithOffset(0, 0)
            }

            if (BvTheme.reduceMotion || !isAttachedToWindow) {
                landingSwipe.visibility = GONE
                landingSwipe.translationX = 0f
                landingSwipe.alpha = 1f
                filterContainer.alpha = 1f
                targetPanel.translationX = 0f
                targetPanel.alpha = 1f
            } else if (wasInLanding) {
                filterContainer.alpha = 0f
                filterContainer.animate().alpha(1f).setDuration(200L).setInterpolator(slideSpring).start()

                if (landingSwipe.visibility == VISIBLE) {
                    landingSwipe.animate()
                        .translationX(-BvTheme.dpF(18f))
                        .alpha(0f)
                        .setDuration(180L)
                        .setInterpolator(slideSpring)
                        .withEndAction {
                            if (transitionGen == tGen && showingSearchFlow) {
                                landingSwipe.visibility = GONE
                                landingSwipe.translationX = 0f
                                landingSwipe.alpha = 1f
                            }
                        }
                        .start()
                }
                targetPanel.translationX = BvTheme.dpF(28f)
                targetPanel.alpha = 0f
                targetPanel.animate()
                    .translationX(0f)
                    .alpha(1f)
                    .setDuration(220L)
                    .setInterpolator(slideSpring)
                    .start()
            } else {
                landingSwipe.visibility = GONE
                filterContainer.visibility = VISIBLE
                filterContainer.alpha = 1f
                targetPanel.translationX = 0f
                fadeReveal(targetPanel)
            }
        } else {
            if (loading || loadingMore || !hasMore) return
            loadingMore = true
            footerState = FooterState.LOADING
            if (searchTypeIndex == 1) usersAdapter.notifyItemChanged(userItems.size)
            else resultsAdapter.notifyItemChanged(resultItems.size)
        }

        val gen = resultGen
        val pageNum = currentPage
        val targetType = searchTypeIndex
        val order = sortOrders.getOrElse(videoSortIndex) { "totalrank" }

        scope.launch {
            val sessionRes = BvHttpClient.ensureSessionReady()
            if (gen != resultGen) return@launch
            if (sessionRes.isFailure) {
                finishSearchError(targetType, reset, sessionRes.exceptionOrNull()?.message ?: "会话初始化失败")
                return@launch
            }

            val url = if (targetType == 1) {
                BiliCore.apiSearchUserUrl(keyword, pageNum)
            } else {
                BiliCore.apiSearchVideoUrl(keyword, pageNum, order)
            }
            if (url == null) {
                finishSearchError(targetType, reset, BiliCore.lastError().ifBlank { "搜索请求构建失败" })
                return@launch
            }

            val body = BvHttpClient.rawGet(url, accountSlot = -1).getOrElse {
                if (gen == resultGen) {
                    finishSearchError(targetType, reset, "搜索失败，请稍后重试")
                }
                return@launch
            }
            if (gen != resultGen) return@launch

            if (targetType == 1) {
                val parsedJson = BiliCore.parseUserSearch(body)
                if (parsedJson == null) {
                    finishSearchError(targetType, reset, BiliCore.lastError().ifBlank { "没有找到相关 UP 主" })
                    return@launch
                }
                val page = BiliModels.parseUserSearch(parsedJson)
                val start = userItems.size
                var added = 0
                for (u in page.items) {
                    if (seenMids.add(u.mid)) {
                        userItems.add(u)
                        added++
                    }
                }
                loading = false
                loadingMore = false
                usersSwipe.isRefreshing = false
                currentPage = pageNum + 1
                hasMore = page.hasMore && added > 0
                footerState = if (userItems.isEmpty()) FooterState.HIDDEN else if (hasMore) FooterState.LOADING else FooterState.END
                if (userItems.isEmpty()) {
                    usersSwipe.visibility = GONE
                    stateOverlay.showState(
                        isError = false,
                        title = "没有找到相关 UP 主",
                        message = "换个关键词或昵称试试。",
                    )
                } else {
                    stateOverlay.hideAll()
                    usersSwipe.visibility = VISIBLE
                    if (reset) {
                        usersAdapter.notifyDataSetChanged()
                        if (searchHeaderCard.chromeVisible && searchHeaderCard.enableLiveBlur) {
                            searchHeaderCard.postInvalidateDelayed(40L)
                        }
                        if (!usersRecycler.canScrollVertically(-1) || usersRecycler.computeVerticalScrollOffset() <= BvTheme.dp(8)) {
                            usersRecycler.post {
                                if (isAttachedToWindow && showingSearchFlow) {
                                    updateScrollInsets()
                                    (usersRecycler.layoutManager as? LinearLayoutManager)?.scrollToPositionWithOffset(0, 0)
                                }
                            }
                        }
                    } else {
                        if (added > 0) usersAdapter.notifyItemRangeInserted(start, added)
                        usersAdapter.notifyItemChanged(userItems.size)
                    }
                }
            } else {
                val parsedJson = BiliCore.parseFeed(body, BiliCore.FEED_SEARCH)
                if (parsedJson == null) {
                    finishSearchError(targetType, reset, BiliCore.lastError().ifBlank { "没有找到相关视频" })
                    return@launch
                }
                val page = BiliModels.parseFeedPage(parsedJson)
                val start = resultItems.size
                var added = 0
                for (v in page.items) {
                    if (seenBvids.add(v.bvid)) {
                        resultItems.add(v)
                        added++
                    }
                }
                loading = false
                loadingMore = false
                showSkeleton = false
                resultsSwipe.isRefreshing = false
                currentPage = pageNum + 1
                hasMore = page.hasMore && added > 0
                footerState = if (resultItems.isEmpty()) FooterState.HIDDEN else if (hasMore) FooterState.LOADING else FooterState.END
                if (resultItems.isEmpty()) {
                    resultsSwipe.visibility = GONE
                    stateOverlay.showState(
                        isError = false,
                        title = "没有找到相关视频",
                        message = "换个关键词试试，或者换个说法。",
                    )
                } else {
                    stateOverlay.hideAll()
                    resultsSwipe.visibility = VISIBLE
                    if (reset) {
                        resultsAdapter.notifyDataSetChanged()
                        if (searchHeaderCard.chromeVisible && searchHeaderCard.enableLiveBlur) {
                            searchHeaderCard.postInvalidateDelayed(40L)
                        }
                        if (!resultsRecycler.canScrollVertically(-1) || exactTopScrollPx(resultsRecycler) <= BvTheme.dp(8)) {
                            resultsRecycler.post {
                                if (isAttachedToWindow && showingSearchFlow) {
                                    updateScrollInsets()
                                    gridLayoutManager.scrollToPositionWithOffset(0, 0)
                                }
                            }
                        }
                        if (!BvTheme.reduceMotion && isAttachedToWindow) {
                            resultsRecycler.animate().cancel()
                            resultsRecycler.alpha = 0.45f
                            resultsRecycler.animate().alpha(1f).setDuration(180L).setInterpolator(slideSpring).start()
                        }
                    } else {
                        if (added > 0) resultsAdapter.notifyItemRangeInserted(start, added)
                        resultsAdapter.notifyItemChanged(resultItems.size)
                    }
                }
            }
        }
    }

    private fun finishSearchError(targetType: Int, reset: Boolean, msg: String) {
        loading = false
        loadingMore = false
        showSkeleton = false
        resultsSwipe.isRefreshing = false
        usersSwipe.isRefreshing = false
        if (reset) {
            if (targetType == 1) {
                usersAdapter.notifyDataSetChanged()
                if (userItems.isEmpty()) {
                    usersSwipe.visibility = GONE
                    stateOverlay.showState(
                        isError = true,
                        title = "搜索没有完成",
                        message = msg,
                        buttonText = "重试",
                        onAction = { executeSearch(currentKeyword, reset = true) },
                    )
                } else {
                    BvComponents.showToast(this, msg, isError = true)
                }
            } else {
                resultsAdapter.notifyDataSetChanged()
                if (resultItems.isEmpty()) {
                    resultsSwipe.visibility = GONE
                    stateOverlay.showState(
                        isError = true,
                        title = "搜索没有完成",
                        message = msg,
                        buttonText = "重试",
                        onAction = { executeSearch(currentKeyword, reset = true) },
                    )
                } else {
                    BvComponents.showToast(this, msg, isError = true)
                }
            }
        } else {
            footerState = FooterState.ERROR
            if (targetType == 1) usersAdapter.notifyItemChanged(userItems.size)
            else resultsAdapter.notifyItemChanged(resultItems.size)
            BvComponents.showToast(this, "加载更多失败", isError = true)
        }
    }

    private fun rebuildHotCard() {
        hotRowsContainer.removeAllViews()
        val count = hotItems.size.coerceAtMost(10)
        val useTwoCols = (compactWideLanding || (!isInlineCompact() && currentWidthDp >= 340)) && count > 0
        if (useTwoCols) {
            val cols = 2
            val rowCount = (count + cols - 1) / cols
            val rowH = BvTheme.dp(28)
            val vGap = BvTheme.dp(3)
            val hGap = BvTheme.dp(10)
            for (r in 0 until rowCount) {
                val pairRow = LinearLayout(context).apply {
                    orientation = LinearLayout.HORIZONTAL
                    gravity = Gravity.CENTER_VERTICAL
                }
                for (c in 0 until cols) {
                    val idx = r * cols + c
                    if (idx < count) {
                        val word = hotItems[idx]
                        val row = HotRowView(context, word, compact = true) {
                            submitSearch(word.keyword)
                        }
                        pairRow.addView(
                            row,
                            LinearLayout.LayoutParams(0, rowH, 1f).apply {
                                if (c == 0) marginEnd = hGap
                            },
                        )
                    } else {
                        pairRow.addView(
                            View(context),
                            LinearLayout.LayoutParams(0, rowH, 1f).apply {
                                if (c == 0) marginEnd = hGap
                            },
                        )
                    }
                }
                hotRowsContainer.addView(
                    pairRow,
                    LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                        if (r + 1 < rowCount) bottomMargin = vGap
                    },
                )
            }
        } else {
            for (i in 0 until count) {
                val word = hotItems[i]
                val row = HotRowView(context, word, compact = false) {
                    submitSearch(word.keyword)
                }
                hotRowsContainer.addView(
                    row,
                    LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, BvTheme.dp(32)).apply {
                        if (i + 1 < count) bottomMargin = BvTheme.dp(4)
                    },
                )
            }
        }
        if (count > 0) {
            hotRowsContainer.visibility = VISIBLE
            hotStatusLabel.visibility = GONE
        } else {
            hotRowsContainer.visibility = GONE
            if (hotLoading) {
                hotStatusLabel.visibility = GONE
            } else {
                hotStatusLabel.visibility = VISIBLE
                hotStatusLabel.text = "热搜暂时不可用，点按重试"
            }
        }
        hotRefreshBtn.isEnabled = !hotLoading
        hotRefreshBtn.alpha = if (hotLoading) 0.5f else 1f
    }

    private fun loadRecentSearches(): List<String> {
        val raw = prefs.getString(KEY_RECENT, "[]") ?: "[]"
        val arr = runCatching { JSONArray(raw) }.getOrNull() ?: JSONArray()
        val out = ArrayList<String>(arr.length())
        for (i in 0 until arr.length()) {
            val s = arr.optString(i).trim()
            if (s.isNotEmpty()) out.add(s)
        }
        return out
    }

    private fun saveRecentSearch(keyword: String) {
        val list = loadRecentSearches().filterNot { it == keyword }.toMutableList()
        list.add(0, keyword)
        if (list.size > MAX_RECENT) list.subList(MAX_RECENT, list.size).clear()
        val arr = JSONArray()
        list.forEach { arr.put(it) }
        prefs.edit().putString(KEY_RECENT, arr.toString()).apply()
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun renderRecentSearches() {
        historyGrid.removeAllViews()
        val list = loadRecentSearches()
        if (list.isEmpty()) {
            historyClearBtn.visibility = GONE
            historyGrid.visibility = GONE
            historyEmptyLabel.visibility = VISIBLE
            return
        }
        historyClearBtn.visibility = VISIBLE
        historyGrid.visibility = VISIBLE
        historyEmptyLabel.visibility = GONE

        val dark = darkGlassOverride && isInlineCompact()
        val rowH = BvTheme.dp(if (compactWideLanding) 30 else 32)
        val rowGap = BvTheme.dp(if (compactWideLanding) 6 else 8)
        val colGap = BvTheme.dp(8)
        val hPad = BvTheme.dp(if (compactWideLanding) 10 else 12)
        historyGrid.horizontalGap = colGap
        historyGrid.verticalGap = rowGap
        list.forEachIndexed { idx, term ->
            val itemView = TextView(context).apply {
                text = term
                gravity = Gravity.CENTER
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
                setPadding(hPad, 0, hPad, 0)
                BvTheme.applyText(this, TextRole.CommentBody, ColorRole.TextPrimary, darkOverride = dark)
                background = BvComponents.roundedBg(ColorRole.ControlFill, BvTheme.Radius.CONTROL, darkOverride = dark)
                setOnTouchListener { v, ev ->
                    when (ev.actionMasked) {
                        MotionEvent.ACTION_DOWN -> v.alpha = 0.65f
                        MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> v.alpha = 1f
                    }
                    false
                }
                setOnClickListener { submitSearch(term) }
                setOnLongClickListener {
                    performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
                    val updated = loadRecentSearches().toMutableList()
                    if (idx in updated.indices) {
                        updated.removeAt(idx)
                        val arr = JSONArray()
                        updated.forEach { arr.put(it) }
                        prefs.edit().putString(KEY_RECENT, arr.toString()).apply()
                        renderRecentSearches()
                        BvComponents.showToast(this@SearchPage, "已删除该条搜索历史")
                    }
                    true
                }
            }
            historyGrid.addView(
                itemView,
                ViewGroup.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, rowH),
            )
        }
    }

    private fun currentDiscoverBatch(): List<String> {
        val total = discoverPool.size
        if (total <= 0) return emptyList()
        val count = total.coerceAtMost(10)
        val start = discoverOffset % total
        val out = ArrayList<String>(count)
        for (i in 0 until count) {
            out.add(discoverPool[(start + i) % total])
        }
        return out
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun rebuildDiscoverCard() {
        val dark = darkGlassOverride && isInlineCompact()
        discoverGrid.removeAllViews()
        discoverToggleBtn.setImageResource(if (discoverHidden) R.drawable.ic_eye_off_18 else R.drawable.ic_eye_18)
        BvComponents.tintIcon(discoverToggleBtn, ColorRole.TextSecondary, darkOverride = dark)
        discoverToggleBtn.contentDescription = if (discoverHidden) "显示搜索发现" else "隐藏搜索发现"
        discoverRotateBtn.visibility = if (discoverHidden || discoverPool.isEmpty()) GONE else VISIBLE

        val batch = if (discoverHidden) emptyList() else currentDiscoverBatch()
        if (batch.isEmpty()) {
            discoverGrid.visibility = GONE
            discoverHintLabel.visibility = if (hotLoading && !discoverHidden) GONE else VISIBLE
            discoverHintLabel.text = when {
                discoverHidden -> "搜索发现已隐藏，点击右上角图标恢复"
                hotLoading -> ""
                else -> "暂无搜索发现"
            }
            return
        }

        discoverGrid.visibility = VISIBLE
        discoverHintLabel.visibility = GONE

        val cols = if (compactWideLanding) {
            when {
                currentWidthDp >= 840 -> 4
                currentWidthDp >= 640 -> 3
                else -> 2
            }
        } else {
            if (currentWidthDp < 360) 1 else 2
        }
        val rowH = BvTheme.dp(if (compactWideLanding) 30 else 34)
        val rowGap = BvTheme.dp(if (compactWideLanding) 6 else 8)
        val colGap = BvTheme.dp(if (compactWideLanding) 8 else 10)
        val hPad = BvTheme.dp(if (compactWideLanding) 10 else 12)
        val rowCount = (batch.size + cols - 1) / cols
        for (r in 0 until rowCount) {
            val row = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
            }
            for (c in 0 until cols) {
                val idx = r * cols + c
                if (idx < batch.size) {
                    val word = batch[idx]
                    val btn = TextView(context).apply {
                        text = word
                        gravity = Gravity.CENTER_VERTICAL or Gravity.START
                        maxLines = 1
                        ellipsize = TextUtils.TruncateAt.END
                        setPadding(hPad, 0, hPad, 0)
                        BvTheme.applyText(this, TextRole.CommentBody, ColorRole.TextPrimary, darkOverride = dark)
                        background = BvComponents.roundedBg(ColorRole.ControlFill, BvTheme.Radius.CONTROL, darkOverride = dark)
                        setOnTouchListener { v, ev ->
                            when (ev.actionMasked) {
                                MotionEvent.ACTION_DOWN -> v.alpha = 0.65f
                                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> v.alpha = 1f
                            }
                            false
                        }
                        setOnClickListener { submitSearch(word) }
                    }
                    row.addView(
                        btn,
                        LinearLayout.LayoutParams(0, rowH, 1f).apply {
                            if (c + 1 < cols) marginEnd = colGap
                        },
                    )
                } else {
                    row.addView(
                        View(context),
                        LinearLayout.LayoutParams(0, rowH, 1f).apply {
                            if (c + 1 < cols) marginEnd = colGap
                        },
                    )
                }
            }
            discoverGrid.addView(
                row,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                    if (r + 1 < rowCount) bottomMargin = rowGap
                },
            )
        }
    }

    private fun themedColor(role: ColorRole): Int =
        BvTheme.color(role, dark = BvTheme.isDark || darkGlassOverride)

    fun setDarkGlassOverride(enabled: Boolean) {
        if (darkGlassOverride == enabled) return
        darkGlassOverride = enabled
        applyTheme()
    }

    private fun updateSearchHeaderAppearance() {
        val edgePx = currentEdgePx()
        val cardMode = isHeaderCardMode()
        val dark = darkGlassOverride && isInlineCompact()
        val fullHasWall = !inlineMode && BvBackgroundManager.hasWallpaper()
        searchHeaderCard.useSolidThemeBackdrop = !fullHasWall
        val handleH = inlineHandleHeightPx()
        (inlineHandleBar.layoutParams as? FrameLayout.LayoutParams)?.let { hlp ->
            if (hlp.topMargin != topInsetPx) {
                hlp.topMargin = topInsetPx
                inlineHandleBar.layoutParams = hlp
            }
        }
        searchHeaderBar.setBackgroundColor(Color.TRANSPARENT)

        val topMarginPx = topInsetPx + handleH + BvTheme.dp(
            when {
                isInlineCompact() -> 6
                cardMode -> 10
                else -> 16
            },
        )
        val cardLp = (searchHeaderCard.layoutParams as? FrameLayout.LayoutParams)
            ?: FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)
        if (cardLp.topMargin != topMarginPx || cardLp.leftMargin != edgePx || cardLp.rightMargin != edgePx) {
            cardLp.topMargin = topMarginPx
            cardLp.leftMargin = edgePx
            cardLp.rightMargin = edgePx
            searchHeaderCard.layoutParams = cardLp
        }

        if (cardMode) {
            val padH = BvTheme.dp(if (isInlineCompact()) 8 else 12)
            val padV = BvTheme.dp(if (isInlineCompact()) 8 else 10)
            if (headerCardContent.paddingLeft != padH || headerCardContent.paddingTop != padV) {
                headerCardContent.setPadding(padH, padV, padH, padV)
            }
            val filterGap = BvTheme.dp(if (isInlineCompact()) 6 else 8)
            (filterContainer.layoutParams as? LinearLayout.LayoutParams)?.apply {
                topMargin = filterGap
                bottomMargin = 0
                leftMargin = 0
                rightMargin = 0
            }
            if (appliedCardDarkStyle != dark) {
                appliedCardDarkStyle = dark
                if (dark) {
                    searchHeaderCard.setGlassStyle(
                        radiusDp = BvTheme.Radius.SURFACE,
                        tintRole = ColorRole.PlayerMenuScrim,
                        opaqueFallbackRole = ColorRole.PlayerMenuScrimOpaque,
                        borderRole = ColorRole.PlayerMenuBorder,
                    )
                } else {
                    searchHeaderCard.setGlassStyle(
                        radiusDp = BvTheme.Radius.SURFACE,
                        tintRole = ColorRole.DockGlassTint,
                        opaqueFallbackRole = ColorRole.BackgroundElevated,
                        borderRole = ColorRole.DockGlassBorder,
                    )
                }
            }
            searchHeaderCard.enableLiveBlur = !dark
            searchHeaderCard.chromeVisible = true
        } else {
            if (headerCardContent.paddingLeft != 0 || headerCardContent.paddingTop != 0) {
                headerCardContent.setPadding(0, 0, 0, 0)
            }
            searchHeaderCard.enableLiveBlur = false
            searchHeaderCard.chromeVisible = false
        }
        inlineHeaderDivider.visibility = GONE
    }

    private fun updateFilterBarAppearance() {
        typeBar.setDarkGlassOverride(darkGlassOverride)
        sortBar.setDarkGlassOverride(darkGlassOverride)
        typeBar.applyTheme()
        sortBar.applyTheme()
    }

    private fun hideKeyboard() {
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
        imm?.hideSoftInputFromWindow(searchInput.windowToken, 0)
    }

    fun applyTheme() {
        val dark = darkGlassOverride && isInlineCompact()
        val fullHasWall = !inlineMode && BvBackgroundManager.hasWallpaper()
        setBackgroundColor(
            when {
                dark -> Color.TRANSPARENT
                fullHasWall -> Color.TRANSPARENT
                else -> BvTheme.color(ColorRole.Background)
            },
        )
        inlineHandleBar.setDarkGlassOverride(dark)
        inlineHandleBar.background = null
        inlineHandleBar.applyTheme()
        landingBottomBlurLayout.apply {
            useSolidThemeBackdrop = !fullHasWall
            setBottomExternalVisibilityAlpha(if (dark) 0f else 1f)
            invalidateBackdropAndBlur()
        }
        resultsTopBlurLayout.apply {
            useSolidThemeBackdrop = !fullHasWall
            setExternalVisibilityAlpha(if (dark) 0f else 1f)
            setBottomExternalVisibilityAlpha(if (dark) 0f else 1f)
            invalidateBackdropAndBlur()
        }
        usersTopBlurLayout.apply {
            useSolidThemeBackdrop = !fullHasWall
            setExternalVisibilityAlpha(if (dark) 0f else 1f)
            setBottomExternalVisibilityAlpha(if (dark) 0f else 1f)
            invalidateBackdropAndBlur()
        }
        updateSearchHeaderAppearance()
        if (searchHeaderCard.chromeVisible) {
            searchHeaderCard.applyTheme()
        }
        backBtn.background = BvComponents.roundedBg(ColorRole.ControlFill, 18f, darkOverride = dark)
        BvComponents.tintIcon(backBtn, ColorRole.TextPrimary, darkOverride = dark)
        searchBarWrap.background = BvComponents.roundedBg(ColorRole.ControlFill, SEARCH_INPUT_RADIUS_DP, darkOverride = dark)
        BvComponents.tintIcon(searchIcon, ColorRole.TextTertiary, darkOverride = dark)
        BvComponents.tintIcon(clearBtn, ColorRole.TextSecondary, darkOverride = dark)
        BvTheme.applyText(searchInput, TextRole.Body, ColorRole.TextPrimary, darkOverride = dark)
        searchInput.setHintTextColor(themedColor(ColorRole.TextSecondary))
        landingPreviewBackBtn.background = BvComponents.roundedBg(ColorRole.ControlFill, 18f, darkOverride = dark)
        BvComponents.tintIcon(landingPreviewBackBtn, ColorRole.TextPrimary, darkOverride = dark)
        landingPreviewWrap.background = BvComponents.roundedBg(ColorRole.ControlFill, SEARCH_INPUT_RADIUS_DP, darkOverride = dark)
        BvComponents.tintIcon(landingPreviewIcon, ColorRole.TextTertiary, darkOverride = dark)
        BvTheme.applyText(landingPreviewText, TextRole.Body, ColorRole.TextSecondary, darkOverride = dark)
        inlineHeaderDivider.setBackgroundColor(themedColor(ColorRole.Separator))
        updateFilterBarAppearance()

        landingSwipe.setColorSchemeColors(themedColor(ColorRole.Accent))
        landingSwipe.setProgressBackgroundColorSchemeColor(themedColor(ColorRole.BackgroundElevated))
        resultsSwipe.setColorSchemeColors(themedColor(ColorRole.Accent))
        resultsSwipe.setProgressBackgroundColorSchemeColor(themedColor(ColorRole.BackgroundElevated))
        usersSwipe.setColorSchemeColors(themedColor(ColorRole.Accent))
        usersSwipe.setProgressBackgroundColorSchemeColor(themedColor(ColorRole.BackgroundElevated))

        BvComponents.styleSurfaceCard(hotCard, BvTheme.Radius.SURFACE, darkOverride = dark)
        BvComponents.tintIcon(hotIcon, ColorRole.Rank1, darkOverride = dark)
        BvTheme.applyText(hotTitle, TextRole.SectionTitle, ColorRole.TextPrimary, darkOverride = dark)
        BvComponents.tintIcon(hotRefreshIcon, ColorRole.TextSecondary, darkOverride = dark)
        BvTheme.applyText(hotRefreshText, TextRole.Meta, ColorRole.TextSecondary, darkOverride = dark)
        BvTheme.applyText(hotStatusLabel, TextRole.Meta, ColorRole.TextTertiary, darkOverride = dark)
        for (i in 0 until hotRowsContainer.childCount) {
            val child = hotRowsContainer.getChildAt(i)
            if (child is HotRowView) {
                child.applyTheme()
            } else if (child is ViewGroup) {
                for (j in 0 until child.childCount) {
                    (child.getChildAt(j) as? HotRowView)?.applyTheme()
                }
            }
        }

        val effectiveDark = BvTheme.isDark || dark
        val adapterDarkChanged = lastAppliedAdapterDark != effectiveDark
        lastAppliedAdapterDark = effectiveDark

        BvComponents.styleSurfaceCard(historyCard, BvTheme.Radius.SURFACE, darkOverride = dark)
        BvComponents.tintIcon(historyIcon, ColorRole.TextSecondary, darkOverride = dark)
        BvTheme.applyText(historyTitle, TextRole.SectionTitle, ColorRole.TextPrimary, darkOverride = dark)
        BvComponents.tintIcon(historyClearIcon, ColorRole.TextSecondary, darkOverride = dark)
        BvTheme.applyText(historyClearText, TextRole.Meta, ColorRole.TextSecondary, darkOverride = dark)
        BvTheme.applyText(historyEmptyLabel, TextRole.Meta, ColorRole.TextTertiary, darkOverride = dark)
        renderRecentSearches()

        BvComponents.styleSurfaceCard(discoverCard, BvTheme.Radius.SURFACE, darkOverride = dark)
        BvTheme.applyText(discoverTitle, TextRole.SectionTitle, ColorRole.TextPrimary, darkOverride = dark)
        BvComponents.tintIcon(discoverRotateIcon, ColorRole.TextSecondary, darkOverride = dark)
        BvTheme.applyText(discoverRotateText, TextRole.Meta, ColorRole.TextSecondary, darkOverride = dark)
        BvTheme.applyText(discoverHintLabel, TextRole.Meta, ColorRole.TextTertiary, darkOverride = dark)
        rebuildDiscoverCard()

        BvTheme.applyText(hintLabel, TextRole.Body, ColorRole.TextSecondary, darkOverride = dark)
        suggestionPanel.background = BvComponents.roundedBg(ColorRole.BackgroundElevated, BvTheme.Radius.SURFACE, ColorRole.Separator, darkOverride = dark)
        for (i in 0 until suggestionRecycler.childCount) {
            (suggestionRecycler.getChildAt(i) as? SuggestRowView)?.applyTheme(dark)
        }
        if (adapterDarkChanged) {
            suggestionRecycler.setItemViewCacheSize(0)
            suggestionRecycler.recycledViewPool.clear()
            suggestionRecycler.setItemViewCacheSize(2)
            suggestAdapter.notifyDataSetChanged()
        }

        stateOverlay.setDarkGlassOverride(dark)
        stateOverlay.applyTheme()
        for (i in 0 until resultsRecycler.childCount) {
            val child = resultsRecycler.getChildAt(i)
            (child as? VideoCardView)?.apply {
                setDarkGlassOverride(dark)
                applyTheme()
            }
            (child as? FooterView)?.applyTheme(dark)
        }
        if (adapterDarkChanged) {
            resultsRecycler.setItemViewCacheSize(0)
            resultsRecycler.recycledViewPool.clear()
            resultsRecycler.setItemViewCacheSize(12)
            resultsAdapter.notifyDataSetChanged()
        }

        for (i in 0 until usersRecycler.childCount) {
            val child = usersRecycler.getChildAt(i)
            (child as? SearchUserRowView)?.apply {
                setDarkGlassOverride(dark)
                applyTheme()
            }
            (child as? FooterView)?.applyTheme(dark)
        }
        if (adapterDarkChanged) {
            usersRecycler.setItemViewCacheSize(0)
            usersRecycler.recycledViewPool.clear()
            usersRecycler.setItemViewCacheSize(2)
            usersAdapter.notifyDataSetChanged()
        }
    }

    // --- Left-edge swipe-back from search results -> landing ---

    private fun activeSearchFlowView(): View? {
        return when {
            usersSwipe.visibility == VISIBLE -> usersSwipe
            resultsSwipe.visibility == VISIBLE -> resultsSwipe
            else -> null
        }
    }

    private fun isPointInView(v: View, x: Float, y: Float): Boolean {
        if (v.visibility != VISIBLE) return false
        val loc = IntArray(2)
        v.getLocationInWindow(loc)
        val selfLoc = IntArray(2)
        getLocationInWindow(selfLoc)
        val lx = loc[0] - selfLoc[0]
        val ly = loc[1] - selfLoc[1]
        return x >= lx && x <= lx + v.width && y >= ly && y <= ly + v.height
    }

    override fun canInteractivePopAt(x: Float, y: Float): Boolean {
        if (isPointInView(typeBar, x, y) || isPointInView(sortBar, x, y)) return false
        if (searchInput.hasFocus() && isPointInView(searchBarWrap, x, y)) return false
        return true
    }

    fun canHandleEdgeSwipeBack(): Boolean =
        !inlineMode && !isPushedOnHost() && (showingSearchFlow || suggestionPanel.visibility == VISIBLE || searchInput.hasFocus())

    override fun canPanelInteractivePopAt(x: Float, y: Float): Boolean = canInteractivePopAt(x, y)

    override fun onHostBackPressed(): Boolean {
        if (suggestionPanel.visibility == VISIBLE || searchInput.hasFocus()) {
            hideSuggestionPanel()
            searchInput.clearFocus()
            hideKeyboard()
            return true
        }
        if (!inlineMode && !isPushedOnHost() && showingSearchFlow) {
            returnToLanding()
            return true
        }
        return false
    }

    override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
        if (inlineMode || isPushedOnHost() || !showingSearchFlow) return false
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                edgeDownX = ev.x
                edgeDownY = ev.y
                trackingEdgeBack = false
                lockedOutVerticalBack = false
                edgeVelocityTracker?.recycle()
                edgeVelocityTracker = VelocityTracker.obtain().also { it.addMovement(ev) }
            }
            MotionEvent.ACTION_MOVE -> {
                if (lockedOutVerticalBack) return false
                edgeVelocityTracker?.addMovement(ev)
                val dx = ev.x - edgeDownX
                val dy = ev.y - edgeDownY
                val edgeZone = edgeDownX <= BvTheme.dpF(36f)
                if (!edgeZone && abs(dy) > touchSlop && abs(dy) > abs(dx) * 1.15f) {
                    lockedOutVerticalBack = true
                    return false
                }
                if (canInteractivePopAt(edgeDownX, edgeDownY) &&
                    dx > touchSlop &&
                    (edgeZone || dx > abs(dy) * 1.6f)
                ) {
                    trackingEdgeBack = true
                    val activeView = activeSearchFlowView()
                    if (activeView != null) {
                        val fullHasWall = !inlineMode && BvBackgroundManager.hasWallpaper()
                        val dark = darkGlassOverride && isInlineCompact()
                        if (!fullHasWall) {
                            activeView.setBackgroundColor(BvTheme.color(ColorRole.Background, dark = dark))
                        } else {
                            BvBackgroundManager.applyOpaquePageBackdrop(activeView)
                        }
                    }
                    landingSwipe.visibility = VISIBLE
                    val wPx = width.coerceAtLeast(1).toFloat()
                    landingSwipe.alpha = 0.65f
                    landingSwipe.translationX = -wPx * 0.18f
                    syncLandingSearchPreview()
                    if (landingPreviewTargetAlpha > 0.01f) {
                        landingSearchPreview.animate().setListener(null).cancel()
                        landingSearchPreview.visibility = VISIBLE
                        landingSearchPreview.alpha = landingPreviewTargetAlpha * 0.65f
                        landingSearchPreview.translationX = -wPx * 0.18f
                    } else {
                        hideLandingSearchPreview()
                    }
                    return true
                }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                edgeVelocityTracker?.recycle()
                edgeVelocityTracker = null
                trackingEdgeBack = false
                lockedOutVerticalBack = false
            }
        }
        return false
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (!trackingEdgeBack) return super.onTouchEvent(event)
        edgeVelocityTracker?.addMovement(event)
        val w = width.coerceAtLeast(1).toFloat()
        val activeView = activeSearchFlowView()
        when (event.actionMasked) {
            MotionEvent.ACTION_MOVE -> {
                val tx = (event.x - edgeDownX).coerceAtLeast(0f)
                val progress = (tx / w).coerceIn(0f, 1f)
                landingSwipe.alpha = 0.65f + 0.35f * progress
                landingSwipe.translationX = -w * 0.18f * (1f - progress)
                if (landingSearchPreview.visibility == VISIBLE) {
                    landingSearchPreview.alpha = landingPreviewTargetAlpha * (0.65f + 0.35f * progress)
                    landingSearchPreview.translationX = -w * 0.18f * (1f - progress)
                }
                activeView?.translationX = tx
                activeView?.alpha = 1f
                searchHeaderBar.translationX = tx
                if (!inlineMode) BvGlassBackdropCoordinator.notifyTransitionFrame()
                return true
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                val tracker = edgeVelocityTracker
                tracker?.computeCurrentVelocity(1000)
                val vx = tracker?.xVelocity ?: 0f
                tracker?.recycle()
                edgeVelocityTracker = null
                trackingEdgeBack = false
                lockedOutVerticalBack = false

                val tx = (event.x - edgeDownX).coerceAtLeast(0f)
                val finish = event.actionMasked == MotionEvent.ACTION_UP &&
                    (tx >= BvTheme.dpF(90f) || vx >= BvTheme.dpF(320f)) &&
                    vx >= -BvTheme.dpF(120f)
                if (finish) {
                    val dur = if (BvTheme.reduceMotion) 10L else BvTheme.Motion.RELEASE_MS
                    activeView?.animate()?.translationX(w)?.setDuration(dur)?.setInterpolator(slideSpring)?.start()
                    searchHeaderBar.animate()?.translationX(w)?.setDuration(dur)?.setInterpolator(slideSpring)?.start()
                    if (landingSearchPreview.visibility == VISIBLE) {
                        landingSearchPreview.animate()
                            .alpha(landingPreviewTargetAlpha)
                            .translationX(0f)
                            .setDuration(dur)
                            .setInterpolator(slideSpring)
                            .start()
                    }
                    landingSwipe.animate()
                        .alpha(1f)
                        .translationX(0f)
                        .setDuration(dur)
                        .setInterpolator(slideSpring)
                        .withEndAction {
                            activeView?.translationX = 0f
                            activeView?.alpha = 1f
                            activeView?.background = null
                            searchHeaderBar.translationX = 0f
                            filterContainer.alpha = 1f
                            hideLandingSearchPreview()
                            exitSearchToLanding(resignKeyboard = true, animated = false)
                        }
                        .start()
                } else {
                    val dur = if (BvTheme.reduceMotion) 10L else BvTheme.Motion.FADE_MS
                    activeView?.animate()?.translationX(0f)?.setDuration(dur)?.start()
                    searchHeaderBar.animate()?.translationX(0f)?.setDuration(dur)?.start()
                    if (landingSearchPreview.visibility == VISIBLE) {
                        landingSearchPreview.animate()
                            .alpha(landingPreviewTargetAlpha * 0.65f)
                            .translationX(-w * 0.18f)
                            .setDuration(dur)
                            .withEndAction {
                                hideLandingSearchPreview()
                            }
                            .start()
                    }
                    landingSwipe.animate()
                        .alpha(0.65f)
                        .translationX(-w * 0.18f)
                        .setDuration(dur)
                        .withEndAction {
                            activeView?.background = null
                            landingSwipe.translationX = 0f
                            landingSwipe.alpha = 1f
                            if (showingSearchFlow) landingSwipe.visibility = GONE
                            if (!inlineMode) BvGlassBackdropCoordinator.invalidateAll()
                        }
                        .start()
                }
                return true
            }
        }
        return true
    }

    override fun panelUniqueKey(): String = "search:$currentKeyword"
    override fun onPanelDismissInputs() = hideKeyboard()
    override fun onPanelThemeChanged() = applyTheme()
    override fun onPanelTeardown() {
        suggestJob?.cancel()
        scope.cancel()
    }
    override fun onHostThemeChanged() = applyTheme()
    override fun onHostDestroyed() {
        suggestJob?.cancel()
        scope.cancel()
    }

    // --- Helper Views & Adapters ---

    private class HistoryFlowLayout(context: Context) : ViewGroup(context) {
        var horizontalGap: Int = BvTheme.dp(8)
        var verticalGap: Int = BvTheme.dp(8)

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val availW = (MeasureSpec.getSize(widthMeasureSpec) - paddingLeft - paddingRight).coerceAtLeast(0)
            val widthMode = MeasureSpec.getMode(widthMeasureSpec)
            val rowLimitW = if (widthMode == MeasureSpec.UNSPECIFIED || availW <= 0) Int.MAX_VALUE else availW
            // Cap each chip to half-row width so long queries ellipsize cleanly and every row fits at least 2 chips (matching Bilibili official)
            val maxChildW = if (rowLimitW == Int.MAX_VALUE) {
                Int.MAX_VALUE
            } else {
                ((rowLimitW - horizontalGap) / 2).coerceAtLeast(BvTheme.dp(80))
            }
            var curX = 0
            var curY = 0
            var rowH = 0
            var maxRowW = 0

            for (i in 0 until childCount) {
                val child = getChildAt(i)
                if (child.visibility == GONE) continue
                val lp = child.layoutParams
                val childWSpec = if (maxChildW == Int.MAX_VALUE) {
                    MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
                } else {
                    MeasureSpec.makeMeasureSpec(maxChildW, MeasureSpec.AT_MOST)
                }
                val childHSpec = if (lp != null && lp.height > 0) {
                    MeasureSpec.makeMeasureSpec(lp.height, MeasureSpec.EXACTLY)
                } else {
                    MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
                }
                child.measure(childWSpec, childHSpec)
                val cw = child.measuredWidth
                val ch = child.measuredHeight

                if (curX > 0 && curX + horizontalGap + cw > rowLimitW) {
                    maxRowW = maxOf(maxRowW, curX)
                    curY += rowH + verticalGap
                    curX = cw
                    rowH = ch
                } else {
                    if (curX > 0) curX += horizontalGap
                    curX += cw
                    rowH = maxOf(rowH, ch)
                }
            }
            maxRowW = maxOf(maxRowW, curX)
            val totalH = if (rowH > 0) curY + rowH else 0
            val measuredW = if (widthMode == MeasureSpec.EXACTLY) {
                MeasureSpec.getSize(widthMeasureSpec)
            } else {
                (maxRowW + paddingLeft + paddingRight).coerceAtMost(
                    if (widthMode == MeasureSpec.AT_MOST) MeasureSpec.getSize(widthMeasureSpec) else Int.MAX_VALUE,
                )
            }
            setMeasuredDimension(measuredW, resolveSize(totalH + paddingTop + paddingBottom, heightMeasureSpec))
        }

        override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
            val availW = (r - l - paddingLeft - paddingRight).coerceAtLeast(0)
            var curX = paddingLeft
            var curY = paddingTop
            var rowH = 0
            val rightLimit = paddingLeft + availW

            for (i in 0 until childCount) {
                val child = getChildAt(i)
                if (child.visibility == GONE) continue
                val cw = child.measuredWidth
                val ch = child.measuredHeight
                if (curX > paddingLeft && curX + horizontalGap + cw > rightLimit) {
                    curX = paddingLeft
                    curY += rowH + verticalGap
                    rowH = 0
                } else if (curX > paddingLeft) {
                    curX += horizontalGap
                }
                child.layout(curX, curY, curX + cw, curY + ch)
                curX += cw
                rowH = maxOf(rowH, ch)
            }
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    private inner class HotRowView(
        context: Context,
        private val word: HotSearchWord,
        compact: Boolean = false,
        onTap: () -> Unit,
    ) : LinearLayout(context) {
        private val rankTv = TextView(context)
        private val titleTv = TextView(context)
        private val badgeIv = ImageView(context)
        private var badgeDisposable: BvImageDisposable? = null

        init {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            val padH = BvTheme.dp(if (compact) 2 else 4)
            setPadding(padH, 0, padH, 0)
            isClickable = true
            isFocusable = true
            setOnTouchListener { v, ev ->
                when (ev.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        v.background = BvComponents.roundedBg(ColorRole.ControlFill, BvTheme.Radius.CONTROL, darkOverride = darkGlassOverride)
                    }
                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                        v.setBackgroundColor(Color.TRANSPARENT)
                    }
                }
                false
            }
            setOnClickListener { onTap() }

            rankTv.text = word.position.toString()
            rankTv.gravity = Gravity.CENTER
            addView(rankTv, LayoutParams(BvTheme.dp(if (compact) 20 else 24), LayoutParams.WRAP_CONTENT).apply {
                marginEnd = BvTheme.dp(if (compact) 6 else 8)
            })

            titleTv.text = word.showName
            titleTv.maxLines = 1
            titleTv.ellipsize = TextUtils.TruncateAt.END
            addView(titleTv, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))

            val badgeMaxW = BvTheme.dp(if (compact) 28 else 36)
            val badgeH = BvTheme.dp(if (compact) 14 else 16)
            badgeIv.scaleType = ImageView.ScaleType.FIT_CENTER
            badgeIv.adjustViewBounds = true
            badgeIv.maxWidth = badgeMaxW
            badgeIv.visibility = GONE
            addView(badgeIv, LayoutParams(LayoutParams.WRAP_CONTENT, badgeH).apply {
                marginStart = BvTheme.dp(if (compact) 4 else 8)
            })
            if (word.iconUrl.isNotBlank()) {
                badgeDisposable = BvImageLoader.fetchDrawable(context, word.iconUrl, badgeMaxW, badgeH) { drawable ->
                    if (drawable != null && isAttachedToWindow) {
                        badgeIv.setImageDrawable(drawable)
                        badgeIv.visibility = VISIBLE
                    }
                }
            }
            applyTheme()
        }

        override fun onDetachedFromWindow() {
            super.onDetachedFromWindow()
            badgeDisposable?.dispose()
            badgeDisposable = null
        }

        fun applyTheme() {
            val rankRole = when (word.position) {
                1 -> ColorRole.Rank1
                2 -> ColorRole.Rank2
                3 -> ColorRole.Rank3
                else -> ColorRole.TextTertiary
            }
            BvTheme.applyText(rankTv, TextRole.Body, rankRole, monospacedDigits = true, darkOverride = darkGlassOverride)
            BvTheme.applyText(titleTv, TextRole.Body, ColorRole.TextPrimary, darkOverride = darkGlassOverride)
        }
    }

    private class EqualHeightPairLayout(context: Context) : ViewGroup(context) {
        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val totalW = MeasureSpec.getSize(widthMeasureSpec)
            val gap = BvTheme.dp(16)
            if (childCount < 2) {
                super.onMeasure(widthMeasureSpec, heightMeasureSpec)
                return
            }
            val left = getChildAt(0)
            val right = getChildAt(1)
            val pairW = (totalW - gap).coerceAtLeast(0)
            val leftW = (pairW * 0.52f).toInt()
            val rightW = (pairW - leftW).coerceAtLeast(0)

            left.measure(MeasureSpec.makeMeasureSpec(leftW, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED))
            right.measure(MeasureSpec.makeMeasureSpec(rightW, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED))
            val maxH = maxOf(left.measuredHeight, right.measuredHeight)
            left.measure(MeasureSpec.makeMeasureSpec(leftW, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(maxH, MeasureSpec.EXACTLY))
            right.measure(MeasureSpec.makeMeasureSpec(rightW, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(maxH, MeasureSpec.EXACTLY))
            setMeasuredDimension(totalW, maxH)
        }

        override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
            if (childCount < 2) return
            val left = getChildAt(0)
            val right = getChildAt(1)
            val gap = BvTheme.dp(16)
            left.layout(0, 0, left.measuredWidth, left.measuredHeight)
            val rightStart = left.measuredWidth + gap
            right.layout(rightStart, 0, rightStart + right.measuredWidth, right.measuredHeight)
        }
    }

    private inner class SuggestAdapter : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        override fun getItemCount(): Int = suggestions.size
        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            val row = SuggestRowView(parent.context)
            row.layoutParams = RecyclerView.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, BvTheme.dp(46))
            return object : RecyclerView.ViewHolder(row) {}
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
            val term = suggestions[position]
            (holder.itemView as SuggestRowView).bind(term, showDivider = position < suggestions.lastIndex, darkOverride = darkGlassOverride) {
                submitSearch(term)
            }
        }

        override fun onViewRecycled(holder: RecyclerView.ViewHolder) {
            (holder.itemView as? VideoCardView)?.onRecycled()
            super.onViewRecycled(holder)
        }

        override fun onViewAttachedToWindow(holder: RecyclerView.ViewHolder) {
            super.onViewAttachedToWindow(holder)
            (holder.itemView as? SuggestRowView)?.applyTheme(darkGlassOverride)
        }
    }

    private class SuggestRowView(context: Context) : FrameLayout(context) {
        private val row = LinearLayout(context)
        private val icon = BvComponents.createIconView(context, R.drawable.ic_search_18, 18, ColorRole.TextTertiary)
        private val title = TextView(context)
        private val divider = View(context)
        private var darkOverride = false

        init {
            row.orientation = LinearLayout.HORIZONTAL
            row.gravity = Gravity.CENTER_VERTICAL
            row.setPadding(BvTheme.dp(16), 0, BvTheme.dp(16), 0)
            row.addView(icon, LinearLayout.LayoutParams(BvTheme.dp(18), BvTheme.dp(18)).apply {
                marginEnd = BvTheme.dp(14)
            })
            title.maxLines = 1
            title.ellipsize = TextUtils.TruncateAt.END
            row.addView(title, LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            addView(row, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            addView(
                divider,
                LayoutParams(LayoutParams.MATCH_PARENT, 1, Gravity.BOTTOM).apply {
                    leftMargin = BvTheme.dp(48)
                    rightMargin = BvTheme.dp(16)
                },
            )
            BvComponents.applyPressFeedback(this)
            applyTheme(false)
        }

        fun bind(term: String, showDivider: Boolean, darkOverride: Boolean = false, onTap: () -> Unit) {
            title.text = term
            divider.visibility = if (showDivider) VISIBLE else GONE
            setOnClickListener { onTap() }
            applyTheme(darkOverride)
        }

        fun applyTheme(dark: Boolean = darkOverride) {
            darkOverride = dark
            BvComponents.tintIcon(icon, ColorRole.TextTertiary, darkOverride = dark)
            BvTheme.applyText(title, TextRole.Body, ColorRole.TextPrimary, darkOverride = dark)
            divider.setBackgroundColor(BvTheme.color(ColorRole.Separator, dark = BvTheme.isDark || dark))
        }
    }

    private inner class ResultsAdapter : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        override fun getItemCount(): Int = if (showSkeleton) 8 else resultItems.size + if (resultItems.isNotEmpty()) 1 else 0

        override fun getItemViewType(position: Int): Int {
            return if (!showSkeleton && position >= resultItems.size) VIEW_TYPE_VIDEO_FOOTER else VIEW_TYPE_VIDEO
        }

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            return if (viewType == VIEW_TYPE_VIDEO_FOOTER) {
                val footer = FooterView(parent.context) { executeSearch(currentKeyword, reset = false) }
                footer.layoutParams = RecyclerView.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, BvTheme.dp(56))
                object : RecyclerView.ViewHolder(footer) {}
            } else {
                val card = VideoCardView(parent.context)
                card.setDarkGlassOverride(darkGlassOverride)
                card.layoutParams = RecyclerView.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                )
                object : RecyclerView.ViewHolder(card) {}
            }
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
            if (getItemViewType(position) == VIEW_TYPE_VIDEO_FOOTER) {
                (holder.itemView as FooterView).bind(footerState, darkGlassOverride)
            } else {
                val card = holder.itemView as VideoCardView
                card.setDarkGlassOverride(darkGlassOverride)
                card.setExpectedCoverSize(expectedCoverW, expectedCoverH)
                if (showSkeleton) {
                    card.bindSkeleton()
                } else {
                    card.bind(
                        item = resultItems[position],
                        mode = VideoCardView.DisplayMode.SEARCH,
                        onClick = { item ->
                            hideKeyboard()
                            onOpenVideo(item)
                        },
                    )
                }
            }
        }

        override fun onViewRecycled(holder: RecyclerView.ViewHolder) {
            (holder.itemView as? VideoCardView)?.onRecycled()
            super.onViewRecycled(holder)
        }

        override fun onViewAttachedToWindow(holder: RecyclerView.ViewHolder) {
            super.onViewAttachedToWindow(holder)
            when (val v = holder.itemView) {
                is VideoCardView -> {
                    v.setDarkGlassOverride(darkGlassOverride)
                    v.syncThemeIfNeeded()
                }
                is FooterView -> v.applyTheme(darkGlassOverride)
            }
        }
    }

    private inner class UsersAdapter : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        override fun getItemCount(): Int = userItems.size + if (userItems.isNotEmpty()) 1 else 0

        override fun getItemViewType(position: Int): Int = if (position >= userItems.size) 1 else 0

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            return if (viewType == 1) {
                val footer = FooterView(parent.context) { executeSearch(currentKeyword, reset = false) }
                footer.layoutParams = RecyclerView.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, BvTheme.dp(56))
                object : RecyclerView.ViewHolder(footer) {}
            } else {
                val row = SearchUserRowView(parent.context)
                row.setDarkGlassOverride(darkGlassOverride)
                row.layoutParams = RecyclerView.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, BvTheme.dp(96))
                object : RecyclerView.ViewHolder(row) {}
            }
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
            if (getItemViewType(position) == 1) {
                (holder.itemView as FooterView).bind(footerState, darkGlassOverride)
            } else {
                val u = userItems[position]
                val row = holder.itemView as SearchUserRowView
                row.setDarkGlassOverride(darkGlassOverride)
                row.bind(u) {
                    hideKeyboard()
                    if (onOpenUserSpace != null) {
                        onOpenUserSpace.invoke(u.mid, u.uname, u.face)
                    } else {
                        BvComponents.showToast(this@SearchPage, "UP主：${u.uname}")
                    }
                }
            }
        }

        override fun onViewRecycled(holder: RecyclerView.ViewHolder) {
            (holder.itemView as? VideoCardView)?.onRecycled()
            super.onViewRecycled(holder)
        }

        override fun onViewAttachedToWindow(holder: RecyclerView.ViewHolder) {
            super.onViewAttachedToWindow(holder)
            when (val v = holder.itemView) {
                is SearchUserRowView -> {
                    v.setDarkGlassOverride(darkGlassOverride)
                    v.applyTheme()
                }
                is FooterView -> v.applyTheme(darkGlassOverride)
            }
        }
    }

    private class SearchUserRowView(context: Context) : FrameLayout(context) {
        private val card = LinearLayout(context)
        private val avatarBox = FrameLayout(context)
        private val initialLabel = TextView(context)
        private val avatarView = ImageView(context)
        private val avatarRing = View(context)
        private val nameLabel = TextView(context)
        private val levelBadge = ImageView(context)
        private val topLine = object : ViewGroup(context) {
            override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
                val maxW = MeasureSpec.getSize(widthMeasureSpec)
                val gap = BvTheme.dp(8)
                var badgeW = 0
                var badgeH = 0
                if (levelBadge.visibility != GONE) {
                    levelBadge.measure(
                        MeasureSpec.makeMeasureSpec(maxW, MeasureSpec.AT_MOST),
                        MeasureSpec.makeMeasureSpec(BvTheme.dp(12), MeasureSpec.EXACTLY),
                    )
                    badgeW = levelBadge.measuredWidth
                    badgeH = levelBadge.measuredHeight
                }
                val nameAvail = (maxW - if (badgeW > 0) badgeW + gap else 0).coerceAtLeast(0)
                nameLabel.measure(
                    MeasureSpec.makeMeasureSpec(nameAvail, MeasureSpec.AT_MOST),
                    MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED),
                )
                val h = maxOf(nameLabel.measuredHeight, badgeH)
                setMeasuredDimension(maxW, h)
            }

            override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
                val h = b - t
                val nw = nameLabel.measuredWidth
                val nh = nameLabel.measuredHeight
                val nt = (h - nh) / 2
                nameLabel.layout(0, nt, nw, nt + nh)
                if (levelBadge.visibility != GONE) {
                    val bw = levelBadge.measuredWidth
                    val bh = levelBadge.measuredHeight
                    val bl = nw + BvTheme.dp(8)
                    val bt = (h - bh) / 2
                    levelBadge.layout(bl, bt, bl + bw, bt + bh)
                }
            }
        }
        private val metaLabel = TextView(context)
        private val signLabel = TextView(context)
        private val chevron = BvComponents.createIconView(context, R.drawable.ic_chevron_right_18, 18, ColorRole.TextTertiary)
        private var currentUser: UserSearchItem? = null
        private var avatarDisposable: BvImageDisposable? = null
        private var darkGlassOverride = false

        fun setDarkGlassOverride(enabled: Boolean) {
            if (darkGlassOverride == enabled) return
            darkGlassOverride = enabled
            applyTheme()
        }

        init {
            setPadding(0, BvTheme.dp(4), 0, BvTheme.dp(4))
            card.orientation = LinearLayout.HORIZONTAL
            card.gravity = Gravity.CENTER_VERTICAL
            card.setPadding(BvTheme.dp(16), BvTheme.dp(12), BvTheme.dp(16), BvTheme.dp(12))

            initialLabel.gravity = Gravity.CENTER
            avatarView.scaleType = ImageView.ScaleType.CENTER_CROP
            avatarBox.outlineProvider = object : ViewOutlineProvider() {
                override fun getOutline(view: View, outline: android.graphics.Outline) {
                    outline.setOval(0, 0, view.width, view.height)
                }
            }
            avatarBox.clipToOutline = true
            avatarBox.addView(initialLabel, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            avatarBox.addView(avatarView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            avatarBox.addView(avatarRing, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            card.addView(
                avatarBox,
                LinearLayout.LayoutParams(BvTheme.dp(52), BvTheme.dp(52)).apply {
                    marginEnd = BvTheme.dp(12)
                },
            )

            val infoCol = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
            }
            nameLabel.maxLines = 1
            nameLabel.ellipsize = TextUtils.TruncateAt.END
            topLine.addView(nameLabel)
            levelBadge.scaleType = ImageView.ScaleType.FIT_CENTER
            levelBadge.adjustViewBounds = true
            topLine.addView(levelBadge)
            infoCol.addView(topLine, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

            metaLabel.maxLines = 1
            metaLabel.ellipsize = TextUtils.TruncateAt.END
            infoCol.addView(
                metaLabel,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                    topMargin = BvTheme.dp(4)
                },
            )

            signLabel.maxLines = 1
            signLabel.ellipsize = TextUtils.TruncateAt.END
            infoCol.addView(
                signLabel,
                LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                    topMargin = BvTheme.dp(4)
                },
            )

            card.addView(
                infoCol,
                LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f).apply {
                    marginEnd = BvTheme.dp(12)
                },
            )
            card.addView(chevron, LinearLayout.LayoutParams(BvTheme.dp(18), BvTheme.dp(18)))
            addView(card, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            BvComponents.applyPressFeedback(this)
            applyTheme()
        }

        fun bind(user: UserSearchItem, onTap: () -> Unit) {
            currentUser = user
            nameLabel.text = user.uname.ifBlank { "未命名用户" }
            initialLabel.text = user.uname.firstOrNull()?.toString() ?: "U"
            avatarDisposable?.dispose()
            avatarDisposable = null
            if (user.face.isNotBlank()) {
                avatarDisposable = BvImageLoader.loadAvatar(avatarView, user.face)
            } else {
                avatarView.setImageDrawable(null)
            }
            val metaParts = ArrayList<String>(3)
            metaParts.add("${BvComponents.formatCount(user.fans)} 粉丝")
            metaParts.add("${user.videos} 视频")
            if (user.officialVerifyDesc.isNotBlank()) metaParts.add(user.officialVerifyDesc)
            metaLabel.text = metaParts.joinToString(" · ")
            signLabel.text = user.sign.ifBlank { "进入个人空间查看 TA 的全部投稿" }
            setOnClickListener { onTap() }
            applyTheme()
        }

        fun applyTheme() {
            val dark = darkGlassOverride
            BvComponents.styleSurfaceCard(card, BvTheme.Radius.SURFACE, useTranslucentWhenWallpaper = false, darkOverride = dark)
            BvTheme.applyText(initialLabel, TextRole.CardTitle, ColorRole.TextSecondary, darkOverride = dark)
            initialLabel.background = BvComponents.roundedBg(ColorRole.ControlFill, 26f, darkOverride = dark)
            avatarRing.background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(0)
                setStroke(1, BvTheme.color(ColorRole.CardBorder, dark = BvTheme.isDark || dark))
            }
            BvTheme.applyText(nameLabel, TextRole.CardTitle, ColorRole.TextPrimary, darkOverride = dark)
            BvTheme.applyText(metaLabel, TextRole.Meta, ColorRole.TextSecondary, monospacedDigits = true, darkOverride = dark)
            BvTheme.applyText(signLabel, TextRole.Meta, ColorRole.TextTertiary, darkOverride = dark)
            BvComponents.tintIcon(chevron, ColorRole.TextTertiary, darkOverride = dark)

            val u = currentUser
            if (u != null && u.level > 0) {
                val badge = BvTheme.loadSoftenedLevelBadge(context, u.level, u.isSenior)
                if (badge != null) {
                    levelBadge.setImageDrawable(badge)
                    levelBadge.visibility = VISIBLE
                } else {
                    levelBadge.visibility = GONE
                }
            } else {
                levelBadge.visibility = GONE
            }
        }
    }

    private class FooterView(context: Context, onRetry: () -> Unit) : FrameLayout(context) {
        private val label = TextView(context)
        private val spinner = BvLoadingSpinnerView(context)
        private var darkOverride = false

        init {
            minimumHeight = BvTheme.dp(56)
            val inner = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER
            }
            inner.addView(spinner, LinearLayout.LayoutParams(BvTheme.dp(18), BvTheme.dp(18)).apply {
                marginEnd = BvTheme.dp(8)
            })
            inner.addView(label)
            addView(inner, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER))
            setOnClickListener {
                if (label.text.contains("重试")) onRetry()
            }
            applyTheme(false)
        }

        fun bind(state: FooterState, darkOverride: Boolean = false) {
            when (state) {
                FooterState.HIDDEN -> visibility = GONE
                FooterState.LOADING -> {
                    visibility = GONE
                    spinner.visibility = GONE
                }
                FooterState.ERROR -> {
                    visibility = VISIBLE
                    spinner.visibility = GONE
                    label.text = "加载失败，点按重试"
                }
                FooterState.END -> {
                    visibility = VISIBLE
                    spinner.visibility = GONE
                    label.text = "已经到底了"
                }
            }
            applyTheme(darkOverride)
        }

        fun applyTheme(dark: Boolean = darkOverride) {
            darkOverride = dark
            spinner.applyTheme()
            BvTheme.applyText(label, TextRole.Meta, ColorRole.TextTertiary, darkOverride = dark)
        }
    }

    private inner class GridSpacingDecoration : RecyclerView.ItemDecoration() {
        var cols: Int = 2
        override fun getItemOffsets(outRect: Rect, view: View, parent: RecyclerView, state: RecyclerView.State) {
            val pos = parent.getChildAdapterPosition(view)
            if (pos < 0) return
            if (!showSkeleton && pos >= resultItems.size) {
                outRect.set(0, 0, 0, 0)
                return
            }
            val lp = view.layoutParams as? GridLayoutManager.LayoutParams
            val spanIndex = lp?.spanIndex ?: (pos % cols)
            val gap = BvTheme.dp(BvTheme.Layout.GRID_GAP)
            outRect.left = spanIndex * gap / cols
            outRect.right = gap - (spanIndex + 1) * gap / cols
            outRect.bottom = BvTheme.dp(BvTheme.Layout.GRID_LINE_GAP)
        }
    }
}
