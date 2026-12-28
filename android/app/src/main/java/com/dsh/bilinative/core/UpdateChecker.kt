package com.dsh.bilinative.core

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.view.ViewGroup
import com.dsh.bilinative.BuildConfig
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.BvDialog
import org.json.JSONObject

/**
 * GitHub Releases update checker backed by Rust `bili_update_check_parse`.
 */
object UpdateChecker {
    suspend fun checkAndPresent(context: Context, toastRoot: ViewGroup) {
        val url = "https://api.github.com/repos/${BuildConfig.BILI_GITHUB_REPO}/releases/latest"
        val body = BvHttpClient.rawGet(url, accountSlot = -2).getOrElse {
            BvComponents.showToast(toastRoot, "检查更新失败：${it.message ?: "网络异常"}", isError = true)
            return
        }
        val parsedJson = BiliCore.updateCheckParse(BuildConfig.VERSION_NAME, body)
        if (parsedJson.isNullOrBlank()) {
            BvComponents.showToast(toastRoot, "更新解析失败", isError = true)
            return
        }
        val obj = JSONObject(parsedJson)
        val hasUpdate = obj.optBoolean("has_update", false)
        val latestVer = obj.optString("latest_version").ifBlank { obj.optString("tag_name") }
        val notes = obj.optString("notes").ifBlank { "包含体验优化与问题修复。" }
        val htmlUrl = obj.optString("html_url")
        val apkUrl = obj.optString("apk_url")
        val targetUrl = apkUrl.ifBlank { htmlUrl }

        if (!hasUpdate) {
            BvDialog.info(
                context = context,
                title = "已是最新版本",
                message = "当前版本 v${BuildConfig.VERSION_NAME} 已是 GitHub 最新正式版 (最新标签 $latestVer)。",
                buttonText = "好",
            )
            return
        }

        val apkName = obj.optString("apk_name")
        val sizeMb = obj.optLong("apk_size", 0L) / (1024.0 * 1024.0)
        val assetInfo = if (apkName.isNotBlank() && sizeMb > 0.1) {
            "\n\n安装包：$apkName (${String.format("%.1f", sizeMb)} MB)"
        } else {
            ""
        }

        BvDialog.confirm(
            context = context,
            title = "发现新版本 v$latestVer",
            message = notes + assetInfo,
            confirmText = "前往下载",
            cancelText = "暂不更新",
        ) {
            if (targetUrl.startsWith("https://")) {
                try {
                    context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(targetUrl)))
                } catch (_: Throwable) {
                }
            }
        }
    }
}
