package com.dsh.bilinative.theme

import android.Manifest
import android.content.Context
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import com.dsh.bilinative.core.BiliCore
import java.util.Calendar
import java.util.TimeZone
import java.util.concurrent.CopyOnWriteArraySet
import kotlin.math.abs

/**
 * Automatic theme scheduler matching iOS `BNThemeScheduler`:
 * - Modes: [MODE_MANUAL] (0), [MODE_SUN] (1), [MODE_CUSTOM] (2)
 * - Default custom schedule: 22:00 dark, 07:00 light
 * - Active main-looper transition timer firing 500ms after the next boundary
 * - Manual override suppression until the next boundary when user flips theme manually
 * - Coarse location / cached coordinates / timezone meridian fallback + NOAA sun calculation
 */
object BvThemeScheduler : BvTheme.ThemeListener {
    const val MODE_MANUAL = 0
    const val MODE_SUN = 1
    const val MODE_CUSTOM = 2

    private const val PREF_NAME = "biliview_prefs"
    internal const val KEY_MODE = "BVThemeScheduleMode"
    private const val KEY_DARK_MIN = "BVThemeDarkStartMin"
    private const val KEY_LIGHT_MIN = "BVThemeLightStartMin"
    internal const val KEY_OVERRIDE_UNTIL_MS = "BVThemeScheduleOverrideUntilMs"
    private const val KEY_HAS_LOC = "BVThemeScheduleHasLoc"
    private const val KEY_LAT = "BVThemeScheduleLat"
    private const val KEY_LON = "BVThemeScheduleLon"
    private const val KEY_LOC_UPDATED_SEC = "BVThemeScheduleLocUpdatedAt"
    private const val LOCATION_STALE_SEC = 6L * 3600L

    private const val DEFAULT_DARK_MIN = 22 * 60
    private const val DEFAULT_LIGHT_MIN = 7 * 60

    const val SUN_STATUS_NORMAL = 0
    const val SUN_STATUS_POLAR_DAY = 1
    const val SUN_STATUS_POLAR_NIGHT = 2

    data class SunTimesResult(
        val status: Int,
        val sunriseMin: Int,
        val sunsetMin: Int,
    )

    fun interface Listener {
        fun onThemeScheduleChanged()
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val listeners = CopyOnWriteArraySet<Listener>()
    private var appContext: Context? = null
    private var prefs: SharedPreferences? = null

    private var _mode: Int = MODE_MANUAL
    private var _darkStartMin: Int = DEFAULT_DARK_MIN
    private var _lightStartMin: Int = DEFAULT_LIGHT_MIN
    private var manualOverrideUntilMs: Long = 0L

    private var hasSavedLocation: Boolean = false
    private var savedLat: Double = 35.0
    private var savedLon: Double = 120.0
    private var locationUpdatedSec: Long = 0L
    private var _isLocationFetching: Boolean = false
    private var applyingScheduledTheme: Boolean = false
    private var timerRunnable: Runnable? = null

    fun init(context: Context) {
        val app = context.applicationContext
        appContext = app
        val p = app.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
        prefs = p

        _mode = p.getInt(KEY_MODE, MODE_MANUAL).coerceIn(0, 2)
        _darkStartMin = normalizeMinutes(p.getInt(KEY_DARK_MIN, DEFAULT_DARK_MIN))
        _lightStartMin = normalizeMinutes(p.getInt(KEY_LIGHT_MIN, DEFAULT_LIGHT_MIN))
        manualOverrideUntilMs = p.getLong(KEY_OVERRIDE_UNTIL_MS, 0L)
        hasSavedLocation = p.getBoolean(KEY_HAS_LOC, false)
        savedLat = java.lang.Double.longBitsToDouble(
            p.getLong(KEY_LAT, java.lang.Double.doubleToRawLongBits(35.0))
        )
        savedLon = java.lang.Double.longBitsToDouble(
            p.getLong(KEY_LON, java.lang.Double.doubleToRawLongBits(120.0))
        )
        locationUpdatedSec = p.getLong(KEY_LOC_UPDATED_SEC, 0L)

        BvTheme.removeListener(this)
        BvTheme.addListener(this)
        refreshLocationIfAuthorizedAndStale()
        scheduleNextTransitionTimer(System.currentTimeMillis())
    }

    var mode: Int
        get() = _mode
        set(value) {
            val sanitized = value.coerceIn(0, 2)
            if (_mode == sanitized) return
            _mode = sanitized
            prefs?.edit()?.putInt(KEY_MODE, sanitized)?.apply()
            clearManualOverride()
            if (sanitized == MODE_SUN && hasLocationPermission() && (!hasSavedLocation || isLocationStale())) {
                requestLocationRefresh()
            }
            evaluateAndApply()
            notifyChanged()
        }

    var customDarkStartMin: Int
        get() = _darkStartMin
        set(value) {
            val clamped = normalizeMinutes(value)
            if (_darkStartMin == clamped) return
            _darkStartMin = clamped
            prefs?.edit()?.putInt(KEY_DARK_MIN, clamped)?.apply()
            clearManualOverride()
            if (_mode == MODE_CUSTOM) {
                evaluateAndApply()
            } else {
                scheduleNextTransitionTimer(System.currentTimeMillis())
            }
            notifyChanged()
        }

    var customLightStartMin: Int
        get() = _lightStartMin
        set(value) {
            val clamped = normalizeMinutes(value)
            if (_lightStartMin == clamped) return
            _lightStartMin = clamped
            prefs?.edit()?.putInt(KEY_LIGHT_MIN, clamped)?.apply()
            clearManualOverride()
            if (_mode == MODE_CUSTOM) {
                evaluateAndApply()
            } else {
                scheduleNextTransitionTimer(System.currentTimeMillis())
            }
            notifyChanged()
        }

    val isLocationFetching: Boolean
        get() = _isLocationFetching

    fun addListener(listener: Listener) {
        listeners.add(listener)
    }

    fun removeListener(listener: Listener) {
        listeners.remove(listener)
    }

    override fun onThemeChanged(isDark: Boolean) {
        if (applyingScheduledTheme || _mode == MODE_MANUAL) return
        val nowMs = System.currentTimeMillis()
        val scheduledDark = scheduledDarkAt(nowMs)
        if (isDark != scheduledDark) {
            val next = nextTransitionAfter(nowMs)
            if (next != null) {
                manualOverrideUntilMs = next.first
                prefs?.edit()?.putLong(KEY_OVERRIDE_UNTIL_MS, next.first)?.apply()
            }
        } else if (manualOverrideUntilMs != 0L) {
            clearManualOverride()
        }
        notifyChanged()
    }

    fun computeTodaySunTimes(): Pair<Int, Int>? {
        val res = computeSunTimesForCalendar(Calendar.getInstance())
        return when (res.status) {
            SUN_STATUS_POLAR_DAY -> 0 to 1439
            SUN_STATUS_POLAR_NIGHT -> 0 to 0
            else -> res.sunriseMin to res.sunsetMin
        }
    }

    fun computeTodaySunResult(): SunTimesResult = computeSunTimesForCalendar(Calendar.getInstance())

    fun evaluateAndApply() {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            mainHandler.post { evaluateAndApply() }
            return
        }
        val nowMs = System.currentTimeMillis()
        scheduleNextTransitionTimer(nowMs)
        if (_mode == MODE_MANUAL) return

        if (manualOverrideUntilMs > 0L) {
            if (nowMs < manualOverrideUntilMs) return
            clearManualOverride()
        }

        val wantDark = scheduledDarkAt(nowMs)
        BiliCore.stateSetThemeDark(if (wantDark) 1 else 0)
        if (BvTheme.isDark != wantDark) {
            applyingScheduledTheme = true
            try {
                BvTheme.setDark(wantDark, notify = true)
            } finally {
                applyingScheduledTheme = false
            }
        }
    }

    fun hasLocationPermission(): Boolean {
        val ctx = appContext ?: return false
        val coarse = ctx.checkCallingOrSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
        val fine = ctx.checkCallingOrSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
        return coarse || fine
    }

    fun isLocationServicesEnabled(): Boolean {
        val ctx = appContext ?: return false
        val lm = ctx.getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return false
        return try {
            lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER) ||
                lm.isProviderEnabled(LocationManager.GPS_PROVIDER) ||
                lm.isProviderEnabled(LocationManager.PASSIVE_PROVIDER)
        } catch (_: Throwable) {
            false
        }
    }

    fun isLocationPermissionDeclaredInManifest(): Boolean {
        val ctx = appContext ?: return false
        return try {
            val info = ctx.packageManager.getPackageInfo(ctx.packageName, PackageManager.GET_PERMISSIONS)
            val perms = info.requestedPermissions ?: emptyArray()
            perms.any {
                it == Manifest.permission.ACCESS_COARSE_LOCATION ||
                    it == Manifest.permission.ACCESS_FINE_LOCATION
            }
        } catch (_: Throwable) {
            false
        }
    }

    fun requestLocationRefresh() {
        val ctx = appContext ?: return
        if (!hasLocationPermission() || !isLocationServicesEnabled()) {
            _isLocationFetching = false
            notifyChanged()
            return
        }
        val lm = ctx.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
        if (lm == null) {
            _isLocationFetching = false
            notifyChanged()
            return
        }
        _isLocationFetching = true
        notifyChanged()

        try {
            val cached = lm.getLastKnownLocation(LocationManager.NETWORK_PROVIDER)
                ?: lm.getLastKnownLocation(LocationManager.PASSIVE_PROVIDER)
                ?: lm.getLastKnownLocation(LocationManager.GPS_PROVIDER)
            if (cached != null) {
                acceptLocation(cached)
                return
            }

            val provider = when {
                lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER) -> LocationManager.NETWORK_PROVIDER
                lm.isProviderEnabled(LocationManager.GPS_PROVIDER) -> LocationManager.GPS_PROVIDER
                else -> null
            }
            if (provider == null) {
                _isLocationFetching = false
                notifyChanged()
                return
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                lm.getCurrentLocation(provider, null, ctx.mainExecutor) { loc ->
                    if (loc != null) {
                        acceptLocation(loc)
                    } else {
                        _isLocationFetching = false
                        notifyChanged()
                    }
                }
                return
            }

            @Suppress("DEPRECATION")
            lm.requestSingleUpdate(provider, object : LocationListener {
                override fun onLocationChanged(location: Location) {
                    acceptLocation(location)
                }

                @Deprecated("Deprecated in Java")
                override fun onStatusChanged(p0: String?, p1: Int, p2: Bundle?) {}
                override fun onProviderEnabled(p0: String) {}
                override fun onProviderDisabled(p0: String) {
                    _isLocationFetching = false
                    notifyChanged()
                }
            }, Looper.getMainLooper())
        } catch (_: SecurityException) {
            _isLocationFetching = false
            notifyChanged()
        } catch (_: Throwable) {
            _isLocationFetching = false
            notifyChanged()
        }
    }

    fun currentSummaryTitle(): String = when (_mode) {
        MODE_CUSTOM -> "${formatMinutes(_darkStartMin)} - ${formatMinutes(_lightStartMin)}"
        MODE_SUN -> "日落到日出"
        else -> "关闭"
    }

    fun locationStatusSummary(): String {
        if (hasSavedLocation) {
            val ns = if (savedLat >= 0.0) "N" else "S"
            val ew = if (savedLon >= 0.0) "E" else "W"
            val prefix = if (hasLocationPermission()) "已定位" else "已缓存位置"
            return String.format("%s (%.1f°%s, %.1f°%s)", prefix, abs(savedLat), ns, abs(savedLon), ew)
        }
        val tzOffsetSec = TimeZone.getDefault().getOffset(System.currentTimeMillis()) / 1000
        val (_, fallbackLon) = resolveCoordinates(tzOffsetSec)
        val ew = if (fallbackLon >= 0.0) "E" else "W"
        return if (!hasLocationPermission() || !isLocationServicesEnabled()) {
            String.format("未授权定位，按时区估算 (%.0f°%s)", abs(fallbackLon), ew)
        } else {
            String.format("按时区估算 (%.0f°%s)", abs(fallbackLon), ew)
        }
    }

    fun nextTransitionSummary(): String {
        if (_mode == MODE_MANUAL) {
            return ""
        }
        if (_mode == MODE_CUSTOM && _darkStartMin == _lightStartMin) {
            return "开启与恢复时间相同，当前不会自动切换。"
        }
        if (_mode == MODE_SUN) {
            val sun = computeTodaySunResult()
            if (sun.status == SUN_STATUS_POLAR_DAY) {
                return "当前所在地处于极昼，全天保持浅色外观。"
            }
            if (sun.status == SUN_STATUS_POLAR_NIGHT) {
                return "当前所在地处于极夜，全天保持深色外观。"
            }
        }

        val nowMs = System.currentTimeMillis()
        val next = nextTransitionAfter(nowMs) ?: return "暂无待执行的自动切换计划。"
        val nextMs = next.first
        val targetDark = next.second

        val nowCal = Calendar.getInstance().apply { timeInMillis = nowMs }
        val nextCal = Calendar.getInstance().apply { timeInMillis = nextMs }
        val tomorrowCal = (nowCal.clone() as Calendar).apply { add(Calendar.DAY_OF_YEAR, 1) }

        val dayText = when {
            sameDay(nowCal, nextCal) -> "今天"
            sameDay(tomorrowCal, nextCal) -> "明天"
            else -> "${nextCal.get(Calendar.MONTH) + 1}月${nextCal.get(Calendar.DAY_OF_MONTH)}日"
        }
        val timeText = String.format("%02d:%02d", nextCal.get(Calendar.HOUR_OF_DAY), nextCal.get(Calendar.MINUTE))
        val actionText = if (targetDark) "切换为深色" else "恢复浅色"

        return if (manualOverrideUntilMs > 0L && nowMs < manualOverrideUntilMs) {
            "已手动切换，将于 $dayText $timeText ${actionText}后恢复自动"
        } else {
            "下次切换：$dayText $timeText $actionText"
        }
    }

    fun formatMinutes(totalMin: Int): String {
        val clamped = normalizeMinutes(totalMin)
        return String.format("%02d:%02d", clamped / 60, clamped % 60)
    }

    private fun acceptLocation(loc: Location) {
        _isLocationFetching = false
        savedLat = loc.latitude
        savedLon = loc.longitude
        hasSavedLocation = true
        locationUpdatedSec = System.currentTimeMillis() / 1000L
        prefs?.edit()
            ?.putBoolean(KEY_HAS_LOC, true)
            ?.putLong(KEY_LAT, java.lang.Double.doubleToRawLongBits(savedLat))
            ?.putLong(KEY_LON, java.lang.Double.doubleToRawLongBits(savedLon))
            ?.putLong(KEY_LOC_UPDATED_SEC, locationUpdatedSec)
            ?.apply()
        clearManualOverride()
        evaluateAndApply()
        notifyChanged()
    }

    private fun refreshLocationIfAuthorizedAndStale() {
        if (_mode == MODE_SUN && hasLocationPermission() && (!hasSavedLocation || isLocationStale())) {
            requestLocationRefresh()
        }
    }

    private fun isLocationStale(): Boolean {
        if (!hasSavedLocation || locationUpdatedSec <= 0L) return true
        val nowSec = System.currentTimeMillis() / 1000L
        return (nowSec - locationUpdatedSec) >= LOCATION_STALE_SEC
    }

    private fun clearManualOverride() {
        if (manualOverrideUntilMs == 0L) return
        manualOverrideUntilMs = 0L
        prefs?.edit()?.remove(KEY_OVERRIDE_UNTIL_MS)?.apply()
    }

    private fun scheduledDarkAt(nowMs: Long): Boolean {
        val cal = Calendar.getInstance().apply { timeInMillis = nowMs }
        val nowMin = cal.get(Calendar.HOUR_OF_DAY) * 60 + cal.get(Calendar.MINUTE)
        return when (_mode) {
            MODE_CUSTOM -> BiliCore.themeShouldBeDarkForWindow(nowMin, _darkStartMin, _lightStartMin) == 1
            MODE_SUN -> {
                val sun = computeSunTimesForCalendar(cal)
                when (sun.status) {
                    SUN_STATUS_POLAR_DAY -> false
                    SUN_STATUS_POLAR_NIGHT -> true
                    else -> BiliCore.themeShouldBeDarkForWindow(nowMin, sun.sunsetMin, sun.sunriseMin) == 1
                }
            }
            else -> BvTheme.isDark
        }
    }

    private fun computeSunTimesForCalendar(cal: Calendar): SunTimesResult {
        val year = cal.get(Calendar.YEAR)
        val month = cal.get(Calendar.MONTH) + 1
        val day = cal.get(Calendar.DAY_OF_MONTH)
        val tzOffsetSec = TimeZone.getDefault().getOffset(cal.timeInMillis) / 1000
        val (lat, lon) = resolveCoordinates(tzOffsetSec)
        val pair = try {
            BiliCore.themeComputeSunTimes(year, month, day, lat, lon, tzOffsetSec)
        } catch (_: Throwable) {
            null
        }
        if (pair != null && pair.size >= 2) {
            val sr = pair[0]
            val ss = pair[1]
            return when {
                sr == 0 && ss == 1439 -> SunTimesResult(SUN_STATUS_POLAR_DAY, 0, 1439)
                sr == 0 && ss == 0 -> SunTimesResult(SUN_STATUS_POLAR_NIGHT, 0, 0)
                else -> SunTimesResult(SUN_STATUS_NORMAL, sr, ss)
            }
        }
        if (abs(lat) > 65.0) {
            val dayOfYear = cal.get(Calendar.DAY_OF_YEAR)
            val northSummer = dayOfYear in 80..265
            val polarDay = (lat >= 0 && northSummer) || (lat < 0 && !northSummer)
            return if (polarDay) {
                SunTimesResult(SUN_STATUS_POLAR_DAY, 0, 1439)
            } else {
                SunTimesResult(SUN_STATUS_POLAR_NIGHT, 0, 0)
            }
        }
        return SunTimesResult(SUN_STATUS_NORMAL, 360, 1080)
    }

    private fun nextTransitionAfter(nowMs: Long): Pair<Long, Boolean>? {
        if (_mode == MODE_MANUAL) return null
        val startOfToday = Calendar.getInstance().apply {
            timeInMillis = nowMs
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }

        if (_mode == MODE_CUSTOM) {
            if (_darkStartMin == _lightStartMin) return null
            var bestMs: Long? = null
            var bestDark = false
            for (offset in 0..1) {
                val dayCal = (startOfToday.clone() as Calendar).apply { add(Calendar.DAY_OF_YEAR, offset) }
                val darkMs = timeOnDay(dayCal, _darkStartMin)
                val lightMs = timeOnDay(dayCal, _lightStartMin)
                if (darkMs > nowMs && (bestMs == null || darkMs < bestMs)) {
                    bestMs = darkMs
                    bestDark = true
                }
                if (lightMs > nowMs && (bestMs == null || lightMs < bestMs)) {
                    bestMs = lightMs
                    bestDark = false
                }
            }
            return bestMs?.let { it to bestDark }
        }

        var bestMs: Long? = null
        var bestDark = false
        for (offset in 0..30) {
            val dayCal = (startOfToday.clone() as Calendar).apply { add(Calendar.DAY_OF_YEAR, offset) }
            val sun = computeSunTimesForCalendar(dayCal)
            if (sun.status != SUN_STATUS_NORMAL) continue
            val sunriseMs = timeOnDay(dayCal, sun.sunriseMin)
            val sunsetMs = timeOnDay(dayCal, sun.sunsetMin)
            if (sunriseMs > nowMs && (bestMs == null || sunriseMs < bestMs)) {
                bestMs = sunriseMs
                bestDark = false
            }
            if (sunsetMs > nowMs && (bestMs == null || sunsetMs < bestMs)) {
                bestMs = sunsetMs
                bestDark = true
            }
            if (bestMs != null) break
        }
        if (bestMs == null) {
            val tomorrow = (startOfToday.clone() as Calendar).apply { add(Calendar.DAY_OF_YEAR, 1) }
            val ms = tomorrow.timeInMillis
            return ms to scheduledDarkAt(ms)
        }
        return bestMs to bestDark
    }

    private fun scheduleNextTransitionTimer(nowMs: Long) {
        timerRunnable?.let { mainHandler.removeCallbacks(it) }
        timerRunnable = null
        if (_mode == MODE_MANUAL) return
        val next = nextTransitionAfter(nowMs) ?: return
        val delayMs = (next.first - nowMs + 500L).coerceAtLeast(500L).coerceAtMost(86_400_000L)
        val runnable = Runnable {
            evaluateAndApply()
            notifyChanged()
        }
        timerRunnable = runnable
        mainHandler.postDelayed(runnable, delayMs)
    }

    private fun timeOnDay(dayBase: Calendar, minuteOfDay: Int): Long {
        val m = normalizeMinutes(minuteOfDay)
        return (dayBase.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, m / 60)
            set(Calendar.MINUTE, m % 60)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis
    }

    private fun sameDay(a: Calendar, b: Calendar): Boolean =
        a.get(Calendar.YEAR) == b.get(Calendar.YEAR) &&
            a.get(Calendar.DAY_OF_YEAR) == b.get(Calendar.DAY_OF_YEAR)

    private fun resolveCoordinates(tzOffsetSec: Int): Pair<Double, Double> {
        val ctx = appContext
        if (ctx != null && hasLocationPermission()) {
            try {
                val lm = ctx.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
                val loc = lm?.getLastKnownLocation(LocationManager.PASSIVE_PROVIDER)
                    ?: lm?.getLastKnownLocation(LocationManager.NETWORK_PROVIDER)
                    ?: lm?.getLastKnownLocation(LocationManager.GPS_PROVIDER)
                if (loc != null) {
                    return loc.latitude to loc.longitude
                }
            } catch (_: Throwable) {
            }
        }
        if (hasSavedLocation) {
            return savedLat to savedLon
        }
        val lon = (tzOffsetSec / 240.0).coerceIn(-180.0, 180.0)
        return 35.0 to lon
    }

    private fun normalizeMinutes(raw: Int): Int = ((raw % 1440) + 1440) % 1440

    private fun notifyChanged() {
        for (l in listeners) l.onThemeScheduleChanged()
    }
}
