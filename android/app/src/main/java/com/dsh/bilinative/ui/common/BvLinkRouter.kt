package com.dsh.bilinative.ui.common

import android.content.Context
import android.view.ViewGroup
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.DynamicItem
import com.dsh.bilinative.core.VideoCardItem
import com.dsh.bilinative.net.BvHttpClient
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.Request
import org.json.JSONObject

/**
 * 1:1 port of iOS `BNLinkRouter`:
 * Resolves `BV` / `av` / `au` / `cv` / `opus` / `space` / `search` / `b23.tv`
 * purely inside the app without handing Bilibili links to an external browser.
 */
object BvLinkRouter {

    interface TargetHandler {
        fun openVideo(card: VideoCardItem)
        fun openUserSpace(mid: Long, name: String)
        fun openSearch(keyword: String)
        fun openDynamic(item: DynamicItem)
        fun openAudio(sid: Long)
    }

    fun openRawTarget(
        context: Context,
        toastHost: ViewGroup,
        rawTarget: String,
        scope: CoroutineScope,
        handler: TargetHandler,
        depth: Int = 0,
    ): Boolean {
        val trimmed = rawTarget.trim()
        if (trimmed.isEmpty()) return false
        val parsed = BiliCore.routerParseTarget(trimmed) ?: return false
        val obj = runCatching { JSONObject(parsed) }.getOrNull() ?: return false
        val kind = obj.optString("kind")

        when (kind) {
            "video" -> {
                val bvid = obj.optString("bvid")
                val aid = obj.optLong("aid", 0L)
                if (bvid.isNotBlank()) {
                    handler.openVideo(emptyVideoCard(bvid = bvid, aid = aid))
                    return true
                }
                if (aid > 0L) {
                    scope.launch {
                        val url = "https://api.bilibili.com/x/web-interface/view?aid=$aid"
                        val body = BvHttpClient.rawGet(url, accountSlot = -1).getOrNull()
                        val parsedDetail = body?.let { BiliModels.parseVideoDetail(BiliCore.parseView(it)) }
                        if (parsedDetail != null && parsedDetail.bvid.isNotBlank()) {
                            handler.openVideo(emptyVideoCard(parsedDetail.bvid, parsedDetail.aid, parsedDetail.cid, parsedDetail.title, parsedDetail.coverUrl, parsedDetail.authorName, parsedDetail.authorMid))
                        } else {
                            BvComponents.showToast(toastHost, "无法加载该视频", centered = true, showIcon = false)
                        }
                    }
                    return true
                }
            }
            "audio" -> {
                val sid = obj.optLong("id", 0L)
                if (sid > 0L) {
                    handler.openAudio(sid)
                    return true
                }
            }
            "space" -> {
                val mid = obj.optLong("mid", 0L)
                val name = obj.optString("name", "")
                if (mid > 0L) {
                    handler.openUserSpace(mid, name)
                    return true
                }
            }
            "search" -> {
                val kw = obj.optString("keyword", "")
                if (kw.isNotBlank()) {
                    handler.openSearch(kw)
                    return true
                }
            }
            "dynamic" -> {
                val dynId = obj.optString("dynamic_id", "")
                if (dynId.isNotBlank()) {
                    scope.launch {
                        val url = BiliCore.apiDynamicDetailUrl(dynId)
                        val body = if (url != null) BvHttpClient.rawGet(url, accountSlot = -1).getOrNull() else null
                        val item = body?.let { BiliModels.parseDynamicDetail(BiliCore.contentParseDynamicDetail(it)) }
                        if (item != null) {
                            handler.openDynamic(item)
                        } else {
                            BvComponents.showToast(toastHost, "动态内容加载失败", centered = true, showIcon = false)
                        }
                    }
                    return true
                }
            }
            "article" -> {
                val cvid = obj.optLong("id", 0L)
                if (cvid > 0L) {
                    scope.launch {
                        val url = BiliCore.apiArticleDetailUrl(cvid)
                        val body = if (url != null) BvHttpClient.rawGet(url, accountSlot = -1).getOrNull() else null
                        val item = body?.let { BiliModels.parseDynamicDetail(BiliCore.parseArticleDetail(cvid, it)) }
                        if (item != null) {
                            handler.openDynamic(item)
                        } else {
                            BvComponents.showToast(toastHost, "专栏内容加载失败", centered = true, showIcon = false)
                        }
                    }
                    return true
                }
            }
            "short_url" -> {
                if (depth >= 4) {
                    BvComponents.showToast(toastHost, "短链接重定向次数过多", centered = true, showIcon = false)
                    return true
                }
                val shortUrl = obj.optString("url", "")
                if (shortUrl.isNotBlank()) {
                    scope.launch {
                        val resolved = withContext(Dispatchers.IO) {
                            runCatching {
                                val req = Request.Builder()
                                    .url(shortUrl)
                                    .header("User-Agent", BvHttpClient.USER_AGENT)
                                    .build()
                                BvHttpClient.cdnClient.newCall(req).execute().use { resp ->
                                    resp.request.url.toString()
                                }
                            }.getOrNull()
                        }
                        if (!resolved.isNullOrBlank() && resolved != shortUrl) {
                            openRawTarget(context, toastHost, resolved, scope, handler, depth + 1)
                        } else {
                            BvComponents.showToast(toastHost, "无法解析该短链接", centered = true, showIcon = false)
                        }
                    }
                    return true
                }
            }
            else -> {
                BvComponents.showToast(toastHost, "暂不支持打开该链接", centered = true, showIcon = false)
                return false
            }
        }
        return false
    }

    private fun emptyVideoCard(
        bvid: String,
        aid: Long = 0L,
        cid: Long = 0L,
        title: String = "",
        cover: String = "",
        author: String = "",
        authorMid: Long = 0L,
    ) = VideoCardItem(
        bvid = bvid,
        aid = aid,
        cid = cid,
        title = title,
        coverUrl = cover,
        durationText = "",
        durationSeconds = 0L,
        authorName = author,
        authorMid = authorMid,
        viewCount = 0L,
        danmakuCount = 0L,
        likeCount = 0L,
        rcmdReason = "",
        rcmdReasonType = 0,
        isFollowed = false,
        isPopular = false,
        rank = 0,
    )
}
