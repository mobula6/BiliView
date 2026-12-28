package com.dsh.bilinative.core

import android.app.ActivityManager
import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import android.os.Debug
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.dsh.bilinative.BuildConfig
import com.dsh.bilinative.net.BvNetworkMonitor
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvThemeScheduler
import java.io.File
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 1:1 port of iOS `BNLogManager`:
 * - Toggleable local diagnostic capture (default enabled, persisted)
 * - In-memory ring buffer (max 800 lines) seeded from `bili_diagnostics.log`
 * - 512 KB log rotation -> `bili_diagnostics.prev.log` (keep 40 tail lines in report)
 * - `Thread.UncaughtExceptionHandler` sanitized crash capture (`bili_diagnostics_crash.log`)
 * - Every line sanitized through Rust `BiliCore.sanitizeDiagnosticLine`
 */
object BvLogManager {
    private const val TAG = "BiliView"
    private const val PREF_NAME = "biliview_prefs"
    private const val KEY_ENABLED = "BVDiagnosticsLogEnabled"
    private const val MAX_LINES = 800
    private const val MAX_FILE_BYTES = 512L * 1024L
    private const val PREV_TAIL_LIMIT = 40
    private const val FILE_NAME = "bili_diagnostics.log"
    private const val PREV_FILE_NAME = "bili_diagnostics.prev.log"
    private const val CRASH_FILE_NAME = "bili_diagnostics_crash.log"

    fun interface Listener {
        fun onLogsChanged()
    }

    private val lock = Any()
    private val ring = ArrayDeque<String>(MAX_LINES)
    private val listeners = CopyOnWriteArraySet<Listener>()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val pendingNotify = AtomicBoolean(false)
    private val enabledAtomic = AtomicBoolean(true)

    private var appContext: Context? = null
    private var prefs: SharedPreferences? = null
    private var logDir: File? = null
    private var logFile: File? = null
    private var prevLogFile: File? = null
    private var crashLogFile: File? = null
    private var sessionSeeded = false
    private var crashHandlerInstalled = false

    fun init(context: Context) {
        val app = context.applicationContext
        appContext = app
        val p = app.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
        prefs = p
        enabledAtomic.set(p.getBoolean(KEY_ENABLED, true))

        val dir = File(app.cacheDir, "diagnostics")
        synchronized(lock) {
            logDir = dir
            logFile = File(dir, FILE_NAME)
            prevLogFile = File(dir, PREV_FILE_NAME)
            crashLogFile = File(dir, CRASH_FILE_NAME)
        }
        installCrashHandler()
        Thread({
            try {
                dir.mkdirs()
                val seeded = readSanitizedLines(File(dir, FILE_NAME), limit = MAX_LINES)
                synchronized(lock) {
                    sessionSeeded = true
                    if (seeded.isNotEmpty()) {
                        val existing = ring.toList()
                        ring.clear()
                        val merged = ArrayList<String>(seeded.size + existing.size)
                        merged.addAll(seeded)
                        merged.addAll(existing)
                        val start = (merged.size - MAX_LINES).coerceAtLeast(0)
                        for (idx in start until merged.size) {
                            ring.addLast(merged[idx])
                        }
                    }
                }
                i("BvLogManager initialized (v${BuildConfig.VERSION_NAME})")
            } catch (_: Throwable) {
            }
        }, "bv-log-init").apply { isDaemon = true }.start()
    }

    var isEnabled: Boolean
        get() = enabledAtomic.get()
        set(value) {
            val prev = enabledAtomic.getAndSet(value)
            prefs?.edit()?.putBoolean(KEY_ENABLED, value)?.apply()
            if (prev != value) {
                notifyListeners(coalesced = false)
            }
        }

    fun addListener(listener: Listener) {
        listeners.add(listener)
    }

    fun removeListener(listener: Listener) {
        listeners.remove(listener)
    }

    fun entryCount(): Int = synchronized(lock) {
        seedRingFromDiskLocked()
        ring.size
    }

    fun i(msg: String) = log("I", msg)
    fun w(msg: String) = log("W", msg)
    fun e(msg: String, tr: Throwable? = null) {
        val full = if (tr != null) "$msg | ${tr.javaClass.simpleName}: ${tr.message}" else msg
        log("E", full)
    }

    private fun log(level: String, raw: String) {
        if (!enabledAtomic.get()) return
        val normalized = raw.replace('\n', ' ').replace('\r', ' ').trim()
        val sanitized = try {
            BiliCore.sanitizeDiagnosticLine(normalized)
        } catch (_: Throwable) {
            normalized
        } ?: normalized
        val line = "${nowTimeStamp()} [$level] $sanitized"

        when (level) {
            "E" -> Log.e(TAG, sanitized)
            "W" -> Log.w(TAG, sanitized)
            else -> Log.i(TAG, sanitized)
        }

        val fileSnapshot: File?
        val prevSnapshot: File?
        synchronized(lock) {
            if (ring.size >= MAX_LINES) ring.removeFirst()
            ring.addLast(line)
            fileSnapshot = logFile
            prevSnapshot = prevLogFile
        }

        ioExecutor.execute {
            appendLineToDisk(fileSnapshot, prevSnapshot, line)
        }
        notifyListeners(coalesced = true)
    }

    fun recentLines(): List<String> = synchronized(lock) {
        seedRingFromDiskLocked()
        ring.toList()
    }

    fun clearLogs() {
        synchronized(lock) {
            ring.clear()
            sessionSeeded = true
            try { logFile?.delete() } catch (_: Throwable) {}
            try { prevLogFile?.delete() } catch (_: Throwable) {}
            try { crashLogFile?.delete() } catch (_: Throwable) {}
        }
        notifyListeners(coalesced = false)
    }

    fun formattedDiagnosticReport(): String {
        val ctx = appContext
        val nowStr = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(Date())
        val versionCode = try {
            ctx?.packageManager?.getPackageInfo(ctx.packageName, 0)?.let {
                @Suppress("DEPRECATION")
                it.longVersionCode.toString()
            } ?: "1"
        } catch (_: Throwable) {
            "1"
        }
        val coreVer = try {
            BiliCore.coreVersion().ifBlank { "unknown" }
        } catch (_: Throwable) {
            "unknown"
        }
        val dm = ctx?.resources?.displayMetrics
        val screenSpec = if (dm != null) {
            val wDp = (dm.widthPixels / dm.density).toInt()
            val hDp = (dm.heightPixels / dm.density).toInt()
            String.format(Locale.US, "%dx%d @%.1fx", wDp, hDp, dm.density)
        } else {
            "未知"
        }
        val themeState = if (BvTheme.isDark) "深色" else "浅色"
        val scheduleTitle = BvThemeScheduler.currentSummaryTitle()
        val netText = if (BvNetworkMonitor.isOnline) "可用" else "不可用"
        val memMb = readProcessMemoryMb()

        val crashLines: List<String>
        val prevTailLines: List<String>
        val sessionLines: List<String>
        synchronized(lock) {
            seedRingFromDiskLocked()
            crashLines = readSanitizedLines(crashLogFile, limit = 0)
            prevTailLines = readSanitizedLines(prevLogFile, limit = PREV_TAIL_LIMIT)
            sessionLines = ring.toList()
        }

        val rawLines = ArrayList<String>(sessionLines.size + 32)
        rawLines += "=== BiliView 诊断报告 ==="
        rawLines += "生成时间: $nowStr"
        rawLines += "应用版本: ${BuildConfig.VERSION_NAME} ($versionCode)"
        rawLines += "Rust 核心: $coreVer"
        rawLines += "设备型号: ${Build.MANUFACTURER} ${Build.MODEL}"
        rawLines += "系统版本: Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})"
        rawLines += "屏幕参数: $screenSpec"
        rawLines += if (scheduleTitle.isNotBlank()) {
            "外观主题: $themeState · 自动切换: $scheduleTitle"
        } else {
            "外观主题: $themeState"
        }
        rawLines += "网络状态: $netText"
        rawLines += if (memMb >= 0.0) String.format(Locale.US, "内存占用: %.1f MB (PSS)", memMb) else "内存占用: 未知"
        rawLines += "日志记录: ${if (isEnabled) "开启" else "已关闭"} (当前缓存 ${sessionLines.size} 条)"

        if (crashLines.isNotEmpty()) {
            rawLines += ""
            rawLines += "--- 上次异常崩溃记录 (bili_diagnostics_crash.log) ---"
            rawLines.addAll(crashLines)
        }
        if (prevTailLines.isNotEmpty()) {
            rawLines += ""
            rawLines += "--- 轮转日志尾部 (bili_diagnostics.prev.log, 最近 ${prevTailLines.size} 条) ---"
            rawLines.addAll(prevTailLines)
        }

        rawLines += ""
        rawLines += "--- 当前会话日志 (共 ${sessionLines.size} 条) ---"
        if (sessionLines.isNotEmpty()) {
            rawLines.addAll(sessionLines)
        } else {
            rawLines += "(暂无日志记录)"
        }

        return rawLines.joinToString("\n") { entry ->
            if (entry.isEmpty()) "" else sanitizeLineSafe(entry)
        }
    }

    fun writeExportFile(): File? {
        val ctx = appContext ?: return null
        return try {
            val exportDir = File(ctx.cacheDir, "exports").apply { mkdirs() }
            val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
            val out = File(exportDir, "BiliView_diag_$stamp.txt")
            out.writeText(formattedDiagnosticReport(), Charsets.UTF_8)
            out
        } catch (_: Throwable) {
            null
        }
    }

    private fun seedRingFromDiskLocked() {
        if (sessionSeeded) return
        sessionSeeded = true
        val lines = readSanitizedLines(logFile, limit = MAX_LINES)
        for (line in lines) {
            if (ring.size >= MAX_LINES) ring.removeFirst()
            ring.addLast(line)
        }
    }

    private fun appendLineToDisk(file: File?, prev: File?, line: String) {
        if (file == null) return
        synchronized(lock) {
            try {
                if (file.exists() && file.length() > MAX_FILE_BYTES) {
                    if (prev != null) {
                        prev.delete()
                        file.renameTo(prev)
                    } else {
                        file.delete()
                    }
                }
                FileOutputStream(file, true).use { fos ->
                    fos.write((line + "\n").toByteArray(Charsets.UTF_8))
                }
            } catch (_: Throwable) {
            }
        }
    }

    private fun installCrashHandler() {
        if (crashHandlerInstalled) return
        crashHandlerInstalled = true
        val prevHandler = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
            try {
                if (enabledAtomic.get()) {
                    writeCrashRecord(thread, throwable)
                }
            } catch (_: Throwable) {
            }
            prevHandler?.uncaughtException(thread, throwable)
        }
    }

    private fun writeCrashRecord(thread: Thread, throwable: Throwable) {
        val target = crashLogFile ?: return
        val ts = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(Date())
        val sb = StringBuilder()
        val header = sanitizeLineSafe(
            "crash_time=$ts thread=${thread.name} exception=${throwable.javaClass.name} reason=${throwable.message.orEmpty()}"
        )
        sb.append(header).append('\n')
        val frames = throwable.stackTrace
        val count = minOf(12, frames.size)
        for (i in 0 until count) {
            val frameLine = sanitizeLineSafe(String.format(Locale.US, "  #%02d %s", i, frames[i].toString()))
            sb.append(frameLine).append('\n')
        }
        target.writeText(sb.toString(), Charsets.UTF_8)
    }

    private fun readSanitizedLines(file: File?, limit: Int): List<String> {
        if (file == null || !file.exists()) return emptyList()
        return try {
            val raw = file.readLines(Charsets.UTF_8).filter { it.isNotBlank() }
            val sliced = if (limit > 0 && raw.size > limit) raw.takeLast(limit) else raw
            sliced.map { sanitizeLineSafe(it) }.filter { it.isNotBlank() }
        } catch (_: Throwable) {
            emptyList()
        }
    }

    private fun sanitizeLineSafe(raw: String): String {
        val single = raw.replace('\n', ' ').replace('\r', ' ').trim()
        return try {
            BiliCore.sanitizeDiagnosticLine(single) ?: single
        } catch (_: Throwable) {
            single
        }
    }

    private fun readProcessMemoryMb(): Double {
        val ctx = appContext ?: return -1.0
        return try {
            val am = ctx.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
            val memInfo = am?.getProcessMemoryInfo(intArrayOf(android.os.Process.myPid()))?.firstOrNull()
            if (memInfo != null) {
                memInfo.totalPss / 1024.0
            } else {
                val dbg = Debug.MemoryInfo()
                Debug.getMemoryInfo(dbg)
                dbg.totalPss / 1024.0
            }
        } catch (_: Throwable) {
            -1.0
        }
    }

    private fun notifyListeners(coalesced: Boolean) {
        if (!coalesced) {
            mainHandler.post {
                for (l in listeners) l.onLogsChanged()
            }
            return
        }
        if (!pendingNotify.compareAndSet(false, true)) return
        mainHandler.postDelayed({
            pendingNotify.set(false)
            for (l in listeners) l.onLogsChanged()
        }, 150L)
    }

    private fun nowTimeStamp(): String =
        SimpleDateFormat("HH:mm:ss.SSS", Locale.US).format(Date())
}
