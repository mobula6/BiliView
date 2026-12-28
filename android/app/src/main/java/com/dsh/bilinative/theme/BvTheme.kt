package com.dsh.bilinative.theme

import android.app.ActivityManager
import android.content.Context
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.graphics.Typeface
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.os.Build
import android.provider.Settings
import android.util.LruCache
import android.util.TypedValue
import android.widget.TextView
import androidx.core.graphics.ColorUtils
import com.dsh.bilinative.BuildConfig
import com.dsh.bilinative.R
import com.dsh.bilinative.core.BiliCore
import java.util.concurrent.CopyOnWriteArraySet
import kotlin.math.ceil
import kotlin.math.max

/**
 * Single source of visual truth for BiliView Android.
 * Exact 1:1 port of iOS `BNTheme` 64 semantic color roles, 28 text roles,
 * 4dp spacing grid, corner radii, and motion constants.
 */
object BvTheme {
    enum class ColorRole {
        Background,
        BackgroundElevated,
        Surface,
        TextPrimary,
        TextSecondary,
        TextTertiary,
        Separator,
        Accent,
        AccentText,
        AccentSoft,
        OnAccent,
        Skeleton,
        ControlFill,
        Overlay,
        Danger,
        Success,
        MediaScrim,
        OnMedia,
        CardBorder,
        ReplyAuthor,
        ReplyBox,
        CoinGold,
        CoinGoldDeep,
        Mascot22Primary,
        Mascot22Accent,
        Mascot33Primary,
        Mascot33Accent,
        MascotSkin,
        MascotBlush,
        Rank1,
        Rank2,
        Rank3,
        VipPink,
        ReplyLink,
        CoinWoodLight,
        CoinWoodDark,
        CoinSilver,
        CoinSilverEdge,
        Mascot22Hair,
        Mascot22RedTop,
        Mascot22Overalls,
        Mascot22Vest,
        Mascot22Skirt,
        RcmdBadgeBg,
        RcmdBadgeText,
        PopularBadgeFill,
        CoverStatScrim,
        CoverStatForeground,
        CoverStatShadow,
        DockGlassTint,
        DockGlassBorder,
        SurfaceTranslucent,
        BackgroundVeil,
        DockLiquidLensFill,
        DockLiquidLensBorder,
        DockLiquidLensHoverFill,
        DockLiquidLensHoverBorder,
        CommentAux,
        PlayerMenuScrim,
        PlayerMenuScrimOpaque,
        PlayerMenuBorder,
        PlayerMenuText,
        PlayerMenuMutedText,
        PlayerMenuSelectedBg,
        PlayerMenuSelectedText,
        FullscreenCommentsScrim,
        PlayerPopupDarkScrim,
        SwitchOffTrack,
        SwitchKnobShadow,
        DockDivider,
        PlayerSpeedHudBg,
        PlayerSeekScrim,
        CommentDetailBand,
        CollapsedPlayBarDark,
        CommentDivider,
        ComposerGlassTint,
        ComposerGlassBorder,
        ComposerScrim,
        CommentTimeText,
    }

    enum class TextRole(val sp: Float, val lineHeightDp: Float, val weight: Int) {
        PageTitle(22f, 28f, Typeface.BOLD),
        SectionTitle(16f, 22f, Typeface.BOLD),
        CardTitle(14.5f, 20f, Typeface.NORMAL),
        Body(14f, 21f, Typeface.NORMAL),
        Meta(12f, 16f, Typeface.NORMAL),
        Micro(11.5f, 14f, Typeface.NORMAL),
        DockLabel(10.5f, 13f, Typeface.NORMAL),
        Button(14f, 18f, Typeface.BOLD),
        Statistic(20f, 24f, Typeface.BOLD),
        CommentBody(15.5f, 24f, Typeface.NORMAL),
        CommentMeta(13f, 18f, Typeface.NORMAL),
        CommentPreview(13.5f, 20f, Typeface.NORMAL),
        CommentName(13f, 18f, Typeface.NORMAL),
        CommentTime(11f, 15f, Typeface.NORMAL),
        Badge(9.5f, 12f, Typeface.BOLD),
        DetailTitle(17.5f, 25f, Typeface.BOLD),
        DetailAuthor(14.5f, 20f, Typeface.BOLD),
        DetailMeta(12f, 16f, Typeface.NORMAL),
        RelatedTitle(14.5f, 20f, Typeface.NORMAL),
        CommentHeading(17f, 22f, Typeface.BOLD),
        CommentTab(15f, 20f, Typeface.NORMAL),
        CommentTabActive(15f, 20f, Typeface.BOLD),
        CommentInput(15f, 20f, Typeface.NORMAL),
        SettingTitle(16f, 22f, Typeface.NORMAL),
        PlayerMenu(15f, 20f, Typeface.NORMAL),
        PlayerTitle(15f, 20f, Typeface.BOLD),
        PlayerControl(13.5f, 18f, Typeface.NORMAL),
        PlayerControlCompact(12f, 16f, Typeface.NORMAL),
    }

    object Space {
        const val S2 = 2
        const val S4 = 4
        const val S8 = 8
        const val S12 = 12
        const val S16 = 16
        const val S20 = 20
        const val S24 = 24
        const val S32 = 32
    }

    object Radius {
        const val CONTROL = 8f
        const val INNER_CONTROL = 7f
        const val SEGMENT_TRACK = 10f
        const val BADGE = 6f
        const val COVER = 10f
        const val SURFACE = 16f
        const val PANEL = 16f
        const val DOCK_INNER = 20f
        const val DOCK = 25f
        const val MICRO = 4f
        const val CHIP = 3f
    }

    object Layout {
        const val EDGE_WIDE = 24
        const val EDGE_COMPACT = 12
        const val PANEL_INSET = 16
        const val GRID_GAP = 10
        const val GRID_LINE_GAP = 12
        const val TOUCH_TARGET_MIN = 44
        const val DOCK_HEIGHT = 54
    }

    object Motion {
        const val PRESS_MS = 140L
        const val RELEASE_MS = 180L
        const val FADE_MS = 200L
        const val PANEL_MS = 280L
        const val PAGE_MS = 340L
        const val FULLSCREEN_MS = 260L
        const val SPRING_DAMPING = 0.94f
        const val PARALLAX_RATIO = 0.24f
    }

    const val PURE_BLACK = 0xFF000000.toInt()
    const val PURE_WHITE = 0xFFFFFFFF.toInt()
    const val QR_FOREGROUND = PURE_BLACK
    const val QR_BACKGROUND = PURE_WHITE

    fun interface ThemeListener {
        fun onThemeChanged(dark: Boolean)
    }

    internal const val PREF_NAME = "biliview_prefs"
    internal const val KEY_DARK = "BNThemeDark"
    internal const val KEY_REDUCE_TRANSPARENCY = "BVReduceTransparency"

    private val listeners = CopyOnWriteArraySet<ThemeListener>()
    private var prefs: SharedPreferences? = null
    private var density: Float = 1f
    private var scaledDensity: Float = 1f

    @Volatile
    var isDark: Boolean = true
        private set

    @Volatile
    var reduceTransparency: Boolean = false
        private set

    @Volatile
    var isLowRamDevice: Boolean = false
        private set

    @Volatile
    var reduceMotion: Boolean = false
        private set

    private val darkPalette = IntArray(ColorRole.entries.size)
    private val lightPalette = IntArray(ColorRole.entries.size)

    private val mediumTypeface: Typeface by lazy {
        if (Build.VERSION.SDK_INT >= 28) {
            Typeface.create(Typeface.DEFAULT, 500, false)
        } else {
            Typeface.create("sans-serif-medium", Typeface.NORMAL)
        }
    }

    private val semiboldTypeface: Typeface by lazy {
        if (Build.VERSION.SDK_INT >= 28) {
            Typeface.create(Typeface.DEFAULT, 600, false)
        } else {
            Typeface.create("sans-serif-medium", Typeface.BOLD)
        }
    }

    init {
        for (role in ColorRole.entries) {
            darkPalette[role.ordinal] = computeColor(role, dark = true)
            lightPalette[role.ordinal] = computeColor(role, dark = false)
        }
    }

    fun init(context: Context) {
        val app = context.applicationContext
        density = app.resources.displayMetrics.density
        @Suppress("DEPRECATION")
        scaledDensity = app.resources.displayMetrics.scaledDensity
        val am = app.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
        isLowRamDevice = am?.isLowRamDevice == true || (am?.memoryClass ?: 256) <= 128
        reduceMotion = try {
            Settings.Global.getFloat(app.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f
        } catch (_: Throwable) {
            false
        }
        val p = app.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
        prefs = p
        isDark = if (p.contains(KEY_DARK)) p.getBoolean(KEY_DARK, true) else true
        reduceTransparency = p.getBoolean(KEY_REDUCE_TRANSPARENCY, false)
    }

    fun setDark(dark: Boolean, notify: Boolean = true) {
        if (isDark == dark) return
        isDark = dark
        prefs?.edit()?.putBoolean(KEY_DARK, dark)?.apply()
        try {
            BiliCore.stateSetThemeDark(if (dark) 1 else 0)
        } catch (_: Throwable) {
        }
        if (notify) {
            for (listener in listeners) listener.onThemeChanged(dark)
        }
    }

    fun toggleDark() = setDark(!isDark, notify = true)

    fun setReduceTransparency(enabled: Boolean) {
        if (reduceTransparency == enabled) return
        reduceTransparency = enabled
        prefs?.edit()?.putBoolean(KEY_REDUCE_TRANSPARENCY, enabled)?.apply()
        for (listener in listeners) listener.onThemeChanged(isDark)
    }

    fun addListener(listener: ThemeListener) {
        listeners.add(listener)
    }

    fun removeListener(listener: ThemeListener) {
        listeners.remove(listener)
    }

    fun color(role: ColorRole): Int = if (isDark) darkPalette[role.ordinal] else lightPalette[role.ordinal]

    fun color(role: ColorRole, dark: Boolean): Int = if (dark) darkPalette[role.ordinal] else lightPalette[role.ordinal]

    fun dp(value: Int): Int = (value * density + 0.5f).toInt()
    fun dpF(value: Float): Float = value * density
    fun spF(value: Float): Float = value * scaledDensity

    fun semiboldTypeface(): Typeface = semiboldTypeface

    fun lineSpacingDp(role: TextRole): Float = when (role) {
        TextRole.PageTitle -> 2.0f
        TextRole.SectionTitle -> 2.0f
        TextRole.CardTitle -> 2.0f
        TextRole.Body -> 3.5f
        TextRole.CommentBody -> 4.5f
        TextRole.CommentPreview -> 2.5f
        TextRole.DetailTitle -> 2.5f
        TextRole.RelatedTitle -> 1.5f
        else -> 0.0f
    }

    fun applyText(
        view: TextView,
        role: TextRole,
        colorRole: ColorRole = ColorRole.TextPrimary,
        monospacedDigits: Boolean = false,
        darkOverride: Boolean = false,
    ) {
        view.setTextSize(TypedValue.COMPLEX_UNIT_SP, role.sp)
        view.setTextColor(color(colorRole, dark = isDark || darkOverride))
        view.typeface = when (role) {
            TextRole.PageTitle, TextRole.SectionTitle, TextRole.Button, TextRole.Statistic,
            TextRole.Badge, TextRole.DetailTitle, TextRole.DetailAuthor, TextRole.CommentHeading,
            TextRole.CommentTabActive, TextRole.PlayerTitle -> semiboldTypeface
            TextRole.CardTitle, TextRole.RelatedTitle, TextRole.DockLabel, TextRole.PlayerMenu,
            TextRole.PlayerControl -> mediumTypeface
            else -> Typeface.DEFAULT
        }
        view.fontFeatureSettings = if (monospacedDigits) "tnum" else null
        val spacingDp = lineSpacingDp(role)
        val extraPx = if (spacingDp > 0f && view.maxLines != 1) dpF(spacingDp) else 0f
        view.setLineSpacing(extraPx, 1.0f)
    }

    private val softenedBadgeCache = LruCache<String, Bitmap>(32)

    /**
     * Softened comment/space level badge matching iOS `BNTheme.commentLevelBadgeImageForLevel:isSenior:`
     * (alpha 0.80 dark / 0.84 light + subtle Background glaze, scaled to 12dp height).
     */
    fun loadSoftenedLevelBadge(context: Context, level: Int, isSenior: Boolean): Drawable? {
        val clamped = level.coerceIn(0, 6)
        val senior = isSenior && clamped >= 6
        val resId = if (senior) {
            R.drawable.ic_badge_level_6_plus
        } else {
            when (clamped) {
                0 -> R.drawable.ic_badge_level_0
                1 -> R.drawable.ic_badge_level_1
                2 -> R.drawable.ic_badge_level_2
                3 -> R.drawable.ic_badge_level_3
                4 -> R.drawable.ic_badge_level_4
                5 -> R.drawable.ic_badge_level_5
                else -> R.drawable.ic_badge_level_6
            }
        }
        val dark = isDark
        val key = "${resId}_${if (dark) "d" else "l"}"
        var bmp = softenedBadgeCache.get(key)
        if (bmp == null || bmp.isRecycled) {
            val src = BitmapFactory.decodeResource(context.resources, resId) ?: return null
            val targetH = dp(12).coerceAtLeast(12)
            val ratio = if (src.height > 0) targetH.toFloat() / src.height.toFloat() else 1f
            val targetW = max(dp(16), ceil(src.width * ratio).toInt())
            val out = Bitmap.createBitmap(targetW, targetH, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(out)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG).apply {
                alpha = if (dark) 204 else 214
            }
            canvas.drawBitmap(src, null, Rect(0, 0, targetW, targetH), paint)
            src.recycle()

            val glazePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = ColorUtils.setAlphaComponent(
                    color(ColorRole.Background, dark),
                    if (dark) 36 else 26,
                )
                xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_ATOP)
            }
            canvas.drawRect(0f, 0f, targetW.toFloat(), targetH.toFloat(), glazePaint)
            softenedBadgeCache.put(key, out)
            bmp = out
        }
        return BitmapDrawable(context.resources, bmp).apply {
            setBounds(0, 0, bmp.width, bmp.height)
        }
    }

    fun commentLevelBackgroundColor(level: Int, isSenior: Boolean): Int {
        if (isSenior && level >= 6) {
            return if (isDark) argb(0xFF461E18) else argb(0xFFFFE5DC)
        }
        return when (level.coerceIn(0, 6)) {
            0, 1 -> if (isDark) argb(0xFF2B303A) else argb(0xFFECEDF0)
            2 -> if (isDark) argb(0xFF1C3629) else argb(0xFFE4F5EC)
            3 -> if (isDark) argb(0xFF193145) else argb(0xFFE3F2FD)
            4 -> if (isDark) argb(0xFF3C2816) else argb(0xFFFFF0DE)
            5 -> if (isDark) argb(0xFF3F1F1B) else argb(0xFFFDEBE8)
            else -> if (isDark) argb(0xFF3D1C28) else argb(0xFFFCE8EF)
        }
    }

    fun commentLevelForegroundColor(level: Int, isSenior: Boolean): Int {
        if (isSenior && level >= 6) {
            return if (isDark) argb(0xFFFF8B5E) else argb(0xFFCE3212)
        }
        return when (level.coerceIn(0, 6)) {
            0, 1 -> if (isDark) argb(0xFFA4ACB8) else argb(0xFF747C87)
            2 -> if (isDark) argb(0xFF6ED49D) else argb(0xFF1D854E)
            3 -> if (isDark) argb(0xFF6BB9F5) else argb(0xFF1A76BF)
            4 -> if (isDark) argb(0xFFF5AB56) else argb(0xFFC26612)
            5 -> if (isDark) argb(0xFFFF8470) else argb(0xFFCF3B23)
            else -> if (isDark) argb(0xFFFF7094) else argb(0xFFC92650)
        }
    }

    val isAutomationEnabled: Boolean
        get() = BuildConfig.BILI_AUTOMATION

    private var cachedScrimWidth = 0
    private var cachedScrimHeight = 0
    private var cachedScrimRadius = 0f
    private var cachedScrimBitmap: android.graphics.Bitmap? = null
    private var cachedScrimDrawable: android.graphics.drawable.BitmapDrawable? = null

    /**
     * Global pre-rendered bottom dark cover gradient drawable with rounded bottom
     * corners baked directly into the bitmap so VideoCardView stays 100% free of
     * per-card allocations, hardware clipToOutline passes, and layout churn.
     */
    fun getCoverScrimDrawable(
        res: android.content.res.Resources,
        widthPx: Int,
        heightPx: Int,
        bottomRadiusPx: Float,
    ): android.graphics.drawable.BitmapDrawable {
        val w = widthPx.coerceAtLeast(16)
        val h = heightPx.coerceAtLeast(16)
        val existingDrawable = cachedScrimDrawable
        if (existingDrawable != null && cachedScrimWidth == w && cachedScrimHeight == h && cachedScrimRadius == bottomRadiusPx) {
            return existingDrawable
        }
        val bmp = android.graphics.Bitmap.createBitmap(w, h, android.graphics.Bitmap.Config.ARGB_8888)
        val canvas = android.graphics.Canvas(bmp)
        val path = android.graphics.Path()
        val rect = android.graphics.RectF(0f, 0f, w.toFloat(), h.toFloat())
        val radii = floatArrayOf(0f, 0f, 0f, 0f, bottomRadiusPx, bottomRadiusPx, bottomRadiusPx, bottomRadiusPx)
        path.addRoundRect(rect, radii, android.graphics.Path.Direction.CW)
        canvas.clipPath(path)

        val paint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG)
        val shader = android.graphics.LinearGradient(
            0f,
            0f,
            0f,
            h.toFloat(),
            intArrayOf(0x00000000, rgba(0x000000, 0.24f), rgba(0x000000, 0.62f)),
            floatArrayOf(0f, 0.45f, 1f),
            android.graphics.Shader.TileMode.CLAMP,
        )
        paint.shader = shader
        canvas.drawRect(rect, paint)
        cachedScrimBitmap = bmp
        cachedScrimWidth = w
        cachedScrimHeight = h
        cachedScrimRadius = bottomRadiusPx
        val drawable = android.graphics.drawable.BitmapDrawable(res, bmp)
        cachedScrimDrawable = drawable
        return drawable
    }

    private fun argb(hex: Long): Int = hex.toInt()

    private fun rgba(rgb: Int, alpha: Float): Int {
        val a = (alpha.coerceIn(0f, 1f) * 255f + 0.5f).toInt()
        return (a shl 24) or (rgb and 0x00FFFFFF)
    }

    private fun computeColor(role: ColorRole, dark: Boolean): Int {
        if (dark) {
            return when (role) {
                ColorRole.Background -> argb(0xFF11131C)
                ColorRole.BackgroundElevated -> argb(0xFF181B27)
                ColorRole.Surface -> argb(0xFF1E2230)
                ColorRole.TextPrimary -> argb(0xFFF4F3F8)
                ColorRole.TextSecondary -> argb(0xFFA2A8B8)
                ColorRole.TextTertiary -> argb(0xFF7B8296)
                ColorRole.Separator -> argb(0xFF2A2F40)
                ColorRole.Accent -> argb(0xFFFB7299)
                ColorRole.AccentText -> argb(0xFFFF8CB0)
                ColorRole.AccentSoft -> argb(0xFF38202C)
                ColorRole.OnAccent -> argb(0xFFFFFFFF)
                ColorRole.Skeleton -> argb(0xFF252A3A)
                ColorRole.ControlFill -> argb(0xFF262B3B)
                ColorRole.Overlay -> rgba(0x000000, 0.64f)
                ColorRole.Danger -> argb(0xFFFF7373)
                ColorRole.Success -> argb(0xFF72D6A0)
                ColorRole.MediaScrim -> rgba(0x000000, 0.66f)
                ColorRole.OnMedia -> argb(0xFFFFFFFF)
                ColorRole.CardBorder -> argb(0xFF2E3447)
                ColorRole.ReplyAuthor -> argb(0xFF6AB8F7)
                ColorRole.ReplyBox -> rgba(0xFFFFFF, 0.065f)
                ColorRole.CoinGold -> argb(0xFFFFC947)
                ColorRole.CoinGoldDeep -> argb(0xFFD48B16)
                ColorRole.Mascot22Primary -> argb(0xFF8D5A44)
                ColorRole.Mascot22Accent -> argb(0xFFFF6B8B)
                ColorRole.Mascot33Primary -> argb(0xFF88A8CC)
                ColorRole.Mascot33Accent -> argb(0xFF59B3F5)
                ColorRole.MascotSkin -> argb(0xFFFCE2D0)
                ColorRole.MascotBlush -> argb(0xFFFF9EB3)
                ColorRole.Rank1 -> argb(0xFFFF6B8B)
                ColorRole.Rank2 -> argb(0xFFFF9F5A)
                ColorRole.Rank3 -> argb(0xFFFFC947)
                ColorRole.VipPink -> argb(0xFFFB7299)
                ColorRole.ReplyLink -> argb(0xFF38BDF8)
                ColorRole.CoinWoodLight -> argb(0xFFD29A6A)
                ColorRole.CoinWoodDark -> argb(0xFF8E5D36)
                ColorRole.CoinSilver -> argb(0xFFEAEFF5)
                ColorRole.CoinSilverEdge -> argb(0xFF9099A6)
                ColorRole.Mascot22Hair -> argb(0xFF53B9F6)
                ColorRole.Mascot22RedTop -> argb(0xFFF2535A)
                ColorRole.Mascot22Overalls -> argb(0xFF3E74D8)
                ColorRole.Mascot22Vest -> argb(0xFFBA947A)
                ColorRole.Mascot22Skirt -> argb(0xFF7A6C70)
                ColorRole.RcmdBadgeBg -> argb(0xFF3B2316)
                ColorRole.RcmdBadgeText -> argb(0xFFFF8A4C)
                ColorRole.PopularBadgeFill -> argb(0xFFE85812)
                ColorRole.CoverStatScrim -> rgba(0x000000, 0.46f)
                ColorRole.CoverStatForeground -> rgba(0xFFFFFF, 0.88f)
                ColorRole.CoverStatShadow -> rgba(0x000000, 0.38f)
                ColorRole.DockGlassTint -> rgba(0x181B27, 0.48f)
                ColorRole.DockGlassBorder -> rgba(0xFFFFFF, 0.14f)
                ColorRole.SurfaceTranslucent -> rgba(0x1E2230, 0.88f)
                ColorRole.BackgroundVeil -> argb(0xFF11131C)
                ColorRole.DockLiquidLensFill -> rgba(0xFFFFFF, 0.20f)
                ColorRole.DockLiquidLensBorder -> rgba(0xFFFFFF, 0.38f)
                ColorRole.DockLiquidLensHoverFill -> rgba(0xFB7299, 0.34f)
                ColorRole.DockLiquidLensHoverBorder -> rgba(0xFB7299, 0.58f)
                ColorRole.CommentAux -> argb(0xFF7B8296)
                ColorRole.PlayerMenuScrim -> rgba(0x14161F, 0.56f)
                ColorRole.PlayerMenuScrimOpaque -> rgba(0x1B1E2A, 0.94f)
                ColorRole.PlayerMenuBorder -> rgba(0xFFFFFF, 0.14f)
                ColorRole.PlayerMenuText -> rgba(0xFFFFFF, 0.92f)
                ColorRole.PlayerMenuMutedText -> rgba(0xFFFFFF, 0.50f)
                ColorRole.PlayerMenuSelectedBg -> rgba(0xFB7299, 0.22f)
                ColorRole.PlayerMenuSelectedText -> argb(0xFFFB7299)
                ColorRole.FullscreenCommentsScrim -> rgba(0x14161F, 0.74f)
                ColorRole.PlayerPopupDarkScrim -> rgba(0x14161F, 0.86f)
                ColorRole.SwitchOffTrack -> rgba(0x787880, 0.36f)
                ColorRole.SwitchKnobShadow -> rgba(0x000000, 0.24f)
                ColorRole.DockDivider -> rgba(0xFFFFFF, 0.09f)
                ColorRole.PlayerSpeedHudBg -> rgba(0x14161F, 0.38f)
                ColorRole.PlayerSeekScrim -> rgba(0x000000, 0.26f)
                ColorRole.CommentDetailBand -> argb(0xFF000000)
                ColorRole.CollapsedPlayBarDark -> argb(0xFF1F1F24)
                ColorRole.CommentDivider -> rgba(0xFFFFFF, 0.09f)
                ColorRole.ComposerGlassTint -> rgba(0x181B27, 0.56f)
                ColorRole.ComposerGlassBorder -> rgba(0xFFFFFF, 0.14f)
                ColorRole.ComposerScrim -> rgba(0x000000, 0.50f)
                ColorRole.CommentTimeText -> rgba(0xA2A8B8, 0.52f)
            }
        }
        return when (role) {
            ColorRole.Background -> argb(0xFFFBF8FA)
            ColorRole.BackgroundElevated -> argb(0xFFFFFFFF)
            ColorRole.Surface -> argb(0xFFFFFFFF)
            ColorRole.TextPrimary -> argb(0xFF18191C)
            ColorRole.TextSecondary -> argb(0xFF61666D)
            ColorRole.TextTertiary -> argb(0xFF9499A0)
            ColorRole.Separator -> argb(0xFFECE7EF)
            ColorRole.Accent -> argb(0xFFFB7299)
            ColorRole.AccentText -> argb(0xFFBE2E5E)
            ColorRole.AccentSoft -> argb(0xFFFFF0F5)
            ColorRole.OnAccent -> argb(0xFFFFFFFF)
            ColorRole.Skeleton -> argb(0xFFEFEAF2)
            ColorRole.ControlFill -> argb(0xFFEFEFF2)
            ColorRole.Overlay -> rgba(0x000000, 0.48f)
            ColorRole.Danger -> argb(0xFFC62832)
            ColorRole.Success -> argb(0xFF1B7A4A)
            ColorRole.MediaScrim -> rgba(0x000000, 0.64f)
            ColorRole.OnMedia -> argb(0xFFFFFFFF)
            ColorRole.CardBorder -> argb(0xFFEAE4EE)
            ColorRole.ReplyAuthor -> argb(0xFF1D6FA5)
            ColorRole.ReplyBox -> rgba(0x18191C, 0.06f)
            ColorRole.CoinGold -> argb(0xFFF5A623)
            ColorRole.CoinGoldDeep -> argb(0xFFC87B0E)
            ColorRole.Mascot22Primary -> argb(0xFF7A4B36)
            ColorRole.Mascot22Accent -> argb(0xFFFB7299)
            ColorRole.Mascot33Primary -> argb(0xFF6E92BC)
            ColorRole.Mascot33Accent -> argb(0xFF00AEEC)
            ColorRole.MascotSkin -> argb(0xFFFFE7D6)
            ColorRole.MascotBlush -> argb(0xFFFF99AE)
            ColorRole.Rank1 -> argb(0xFFFB7299)
            ColorRole.Rank2 -> argb(0xFFEA6A1A)
            ColorRole.Rank3 -> argb(0xFFD98B14)
            ColorRole.VipPink -> argb(0xFFFB7299)
            ColorRole.ReplyLink -> argb(0xFF0071A5)
            ColorRole.CoinWoodLight -> argb(0xFFCE9565)
            ColorRole.CoinWoodDark -> argb(0xFF906038)
            ColorRole.CoinSilver -> argb(0xFFEBF0F5)
            ColorRole.CoinSilverEdge -> argb(0xFF969FAB)
            ColorRole.Mascot22Hair -> argb(0xFF53B9F6)
            ColorRole.Mascot22RedTop -> argb(0xFFF2535A)
            ColorRole.Mascot22Overalls -> argb(0xFF3E74D8)
            ColorRole.Mascot22Vest -> argb(0xFFBA947A)
            ColorRole.Mascot22Skirt -> argb(0xFF786A6D)
            ColorRole.RcmdBadgeBg -> argb(0xFFFFF0E6)
            ColorRole.RcmdBadgeText -> argb(0xFFD85012)
            ColorRole.PopularBadgeFill -> argb(0xFFFF661A)
            ColorRole.CoverStatScrim -> rgba(0x000000, 0.56f)
            ColorRole.CoverStatForeground -> rgba(0xFFFFFF, 0.94f)
            ColorRole.CoverStatShadow -> rgba(0x000000, 0.45f)
            ColorRole.DockGlassTint -> rgba(0xFFF7FA, 0.56f)
            ColorRole.DockGlassBorder -> rgba(0x2B2D4B, 0.10f)
            ColorRole.SurfaceTranslucent -> rgba(0xFFFFFF, 0.90f)
            ColorRole.BackgroundVeil -> argb(0xFFFBF8FA)
            ColorRole.DockLiquidLensFill -> rgba(0xFFF7FA, 0.72f)
            ColorRole.DockLiquidLensBorder -> rgba(0xFFFFFF, 0.90f)
            ColorRole.DockLiquidLensHoverFill -> rgba(0xFB7299, 0.24f)
            ColorRole.DockLiquidLensHoverBorder -> rgba(0xFB7299, 0.50f)
            ColorRole.CommentAux -> argb(0xFF9499A0)
            ColorRole.PlayerMenuScrim -> rgba(0x161923, 0.52f)
            ColorRole.PlayerMenuScrimOpaque -> rgba(0x202432, 0.94f)
            ColorRole.PlayerMenuBorder -> rgba(0xFFFFFF, 0.14f)
            ColorRole.PlayerMenuText -> rgba(0xFFFFFF, 0.92f)
            ColorRole.PlayerMenuMutedText -> rgba(0xFFFFFF, 0.50f)
            ColorRole.PlayerMenuSelectedBg -> rgba(0xFB7299, 0.22f)
            ColorRole.PlayerMenuSelectedText -> argb(0xFFFB7299)
            ColorRole.FullscreenCommentsScrim -> rgba(0x14161F, 0.74f)
            ColorRole.PlayerPopupDarkScrim -> rgba(0x14161F, 0.86f)
            ColorRole.SwitchOffTrack -> argb(0xFFE5E5EA)
            ColorRole.SwitchKnobShadow -> rgba(0x000000, 0.16f)
            ColorRole.DockDivider -> rgba(0x2B2D4B, 0.08f)
            ColorRole.PlayerSpeedHudBg -> rgba(0x14161F, 0.38f)
            ColorRole.PlayerSeekScrim -> rgba(0x000000, 0.26f)
            ColorRole.CommentDetailBand -> argb(0xFFF1F2F3)
            ColorRole.CollapsedPlayBarDark -> argb(0xFFFB7299)
            ColorRole.CommentDivider -> rgba(0x18191C, 0.10f)
            ColorRole.ComposerGlassTint -> rgba(0x18191C, 0.09f)
            ColorRole.ComposerGlassBorder -> rgba(0x18191C, 0.12f)
            ColorRole.ComposerScrim -> rgba(0x000000, 0.48f)
            ColorRole.CommentTimeText -> rgba(0x61666D, 0.58f)
        }
    }
}
