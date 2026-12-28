package com.dsh.bilinative.core

import org.json.JSONArray
import org.json.JSONObject
import java.util.Collections
import java.util.Locale

data class VideoCardItem(
    val bvid: String,
    val aid: Long,
    val cid: Long,
    val title: String,
    val coverUrl: String,
    val durationText: String,
    val durationSeconds: Long,
    val authorName: String,
    val authorMid: Long,
    val viewCount: Long,
    val danmakuCount: Long,
    val likeCount: Long,
    val rcmdReason: String,
    val rcmdReasonType: Int,
    val isFollowed: Boolean,
    val isPopular: Boolean,
    val rank: Int,
    val authorFace: String = "",
    val pubDateSec: Long = 0L,
    val publishedAtText: String = "",
)

data class FeedPage(
    val items: List<VideoCardItem>,
    val hasMore: Boolean,
)

data class VideoPart(
    val cid: Long,
    val page: Int,
    val title: String,
    val durationSec: Long,
)

data class VideoDetail(
    val bvid: String,
    val aid: Long,
    val cid: Long,
    val title: String,
    val desc: String,
    val coverUrl: String,
    val pubDateSec: Long,
    val durationSec: Long,
    val authorMid: Long,
    val authorName: String,
    val authorFace: String,
    val viewCount: Long,
    val danmakuCount: Long,
    val replyCount: Long,
    val likeCount: Long,
    val coinCount: Long,
    val favoriteCount: Long,
    val shareCount: Long,
    val parts: List<VideoPart>,
    val partRawJson: String,
)

data class DashTrackInfo(
    val id: Int,
    val codec: String,
    val codecid: Int,
    val bandwidth: Long,
    val width: Int,
    val height: Int,
    val frameRate: String,
    val url: String,
    val backupUrls: List<String>,
)

data class LoudnessMetadata(
    val valid: Boolean,
    val measuredI: Double,
    val measuredLra: Double,
    val measuredTp: Double,
    val targetI: Double,
    val gainDb: Double,
)

data class PlayerSnapshot(
    val phase: Int,
    val phaseName: String,
    val requestedQn: Int,
    val speed: Double,
    val currentCid: Long,
    val currentPart: Int,
    val errorCode: Int,
    val errorMessage: String,
    val switchState: Int,
    val switchTargetQn: Int,
    val switchKind: Int,
    val switchTargetCid: Long,
    val switchError: String,
    val quality: Int,
    val qualityLabel: String,
    val format: String,
    val durationMs: Long,
    val acceptQuality: List<Int>,
    val mediaType: String,
    val dashVideo: DashTrackInfo?,
    val dashAudio: DashTrackInfo?,
    val progressiveUrls: List<String>,
    val loudness: LoudnessMetadata? = null,
)

data class DanmakuRenderItem(
    val id: Long,
    val mode: Int,
    val text: String,
    val colorInt: Int,
    val fontSize: Float,
    val x: Float,
    val y: Float,
    val width: Float,
    val height: Float,
    val spawnMs: Long = 0L,
    val lifeMs: Long = 9000L,
)

data class SubtitleTrackInfo(
    val id: String,
    val lang: String,
    val langDoc: String,
    val url: String,
    val isAi: Boolean,
)

data class SubtitleCue(
    val fromMs: Long,
    val toMs: Long,
    val content: String,
)

data class VideoshotData(
    val imgXLen: Int,
    val imgYLen: Int,
    val imgXSize: Int,
    val imgYSize: Int,
    val images: List<String>,
    val indexSec: List<Int>,
)

data class HotSearchWord(
    val keyword: String,
    val showName: String,
    val iconUrl: String,
    val position: Int,
)

data class SearchSquareData(
    val hot: List<HotSearchWord>,
    val discover: List<String>,
)

data class SearchDefaultData(
    val showName: String,
    val keyword: String,
)

data class UserSearchItem(
    val mid: Long,
    val uname: String,
    val face: String,
    val sign: String,
    val fans: Long,
    val videos: Int,
    val level: Int,
    val isSenior: Boolean = false,
    val officialVerifyDesc: String = "",
)

data class UserSearchPage(
    val items: List<UserSearchItem>,
    val hasMore: Boolean,
    val total: Int,
)

/**
 * Thread-safe Popular Top-100 BVID index matching iOS `BNBiliClient` popular index cache.
 */
object BvPopularIndexCache {
    @Volatile
    private var bvids: Set<String> = emptySet()

    fun update(items: Collection<String>) {
        if (items.isEmpty()) return
        val next = HashSet<String>(items.size)
        for (id in items) {
            if (id.isNotBlank()) next.add(id)
        }
        bvids = Collections.unmodifiableSet(next)
    }

    fun contains(bvid: String?): Boolean {
        if (bvid.isNullOrBlank()) return false
        return bvids.contains(bvid)
    }

    fun clear() {
        bvids = emptySet()
    }
}

data class CommentEmote(
    val text: String,
    val url: String,
    val size: Int,
)

data class CommentJumpUrl(
    val key: String,
    val title: String,
    val url: String,
    val isSearch: Boolean,
    val icon: String = "",
    val kind: Int = 0,
)

data class CommentAtTarget(
    val mid: Long,
    val name: String,
)

data class CommentPicture(
    val url: String,
    val width: Int,
    val height: Int,
)

data class CommentItem(
    val rpid: Long,
    val oid: Long,
    val type: Int,
    val root: Long,
    val parent: Long,
    val mid: Long,
    val uname: String,
    val avatar: String,
    val level: Int,
    val isSenior: Boolean,
    val isVip: Boolean,
    val vipPinkName: Boolean,
    val subReplyEntryText: String,
    val isUp: Boolean,
    val isTop: Boolean,
    val upLiked: Boolean,
    val message: String,
    val replyBody: String,
    val timeText: String,
    val ctime: Long,
    val location: String,
    val likeCount: Long,
    val liked: Boolean,
    val hated: Boolean,
    val replyCount: Int,
    val replyToName: String,
    val replyToMid: Long,
    val previews: List<CommentItem>,
    val emojis: List<CommentEmote>,
    val jumpUrls: List<CommentJumpUrl>,
    val atTargets: List<CommentAtTarget> = emptyList(),
    val pictures: List<CommentPicture>,
    val upReplied: Boolean = false,
    val noteCvid: Long = 0L,
    val noteUrl: String = "",
    val voteTitle: String = "",
    val voteCount: Long = 0L,
    val cardLabel: String = "",
    val fansMedalName: String = "",
    val fansMedalLevel: Int = 0,
)

data class CommentListSnapshot(
    val totalCount: Int,
    val hasMore: Boolean,
    val limited: Boolean,
    val items: List<CommentItem>,
)

data class CommentRepliesSnapshot(
    val root: CommentItem?,
    val totalCount: Int,
    val hasMore: Boolean,
    val items: List<CommentItem>,
)

data class LoginSnapshot(
    val targetSlot: Int,
    val state: Int,
    val stateName: String,
    val message: String,
    val qrUrl: String,
    val expiresIn: Long,
    val redirectUrl: String,
    val credentialJson: String,
)

data class AccountSlotInfo(
    val slot: Int,
    val loggedIn: Boolean,
    val hasCsrf: Boolean,
    val expired: Boolean,
    val uname: String,
    val mid: Long,
    val face: String,
)

data class AccountsSnapshot(
    val mainSlot: Int,
    val defaultCommentSlot: Int,
    val slots: List<AccountSlotInfo>,
) {
    fun slot(index: Int): AccountSlotInfo? = slots.firstOrNull { it.slot == index }
    fun mainAccount(): AccountSlotInfo? = slot(mainSlot)
    fun anyLoggedIn(): Boolean = slots.any { it.loggedIn && !it.expired }
}

data class SocialSnapshot(
    val bvid: String,
    val aid: Long,
    val mid: Long,
    val liked: Boolean,
    val likePending: Boolean,
    val likeCount: Long,
    val followed: Boolean,
    val followPending: Boolean,
    val favorited: Boolean,
    val favPending: Boolean,
    val favCount: Long,
    val coinGiven: Int,
    val coinLimit: Int,
    val coinPending: Boolean,
    val coinCount: Long,
    val shareCount: Long,
    val followers: Long,
)

data class ActionResult(
    val ok: Boolean,
    val code: Int,
    val message: String,
)

data class CommentWriteResult(
    val ok: Boolean,
    val rpid: Long,
    val code: Int,
    val message: String,
    val riskControl: Boolean,
    val authExpired: Boolean,
)

data class FavFolder(
    val id: Long,
    val title: String,
    val mediaCount: Int,
    val selected: Boolean,
    val known: Boolean,
)

data class EmoteItem(
    val text: String,
    val url: String,
    val size: Int,
    val isText: Boolean,
)

data class EmotePackage(
    val id: Long,
    val text: String,
    val url: String,
    val type: Int,
    val emotes: List<EmoteItem>,
)

data class DynamicImage(
    val url: String,
    val width: Int,
    val height: Int,
)

data class DynamicBlock(
    val kind: String,
    val text: String,
    val bold: Boolean,
    val align: String,
    val images: List<DynamicImage>,
    val video: VideoCardItem?,
)

data class DynamicItem(
    val id: String,
    val kind: String,
    val title: String,
    val articleId: Long,
    val commentOid: Long,
    val commentType: Int,
    val author: String,
    val authorMid: Long,
    val avatar: String,
    val time: String,
    val location: String = "",
    val text: String,
    val emojis: List<CommentEmote>,
    val imageItems: List<DynamicImage>,
    val imageTotal: Int,
    val blocks: List<DynamicBlock>,
    val video: VideoCardItem?,
    val origin: DynamicItem?,
    val like: Long,
    val comment: Long,
    val forward: Long,
)

data class DynamicFeedSnapshot(
    val offset: String,
    val hasMore: Boolean,
    val items: List<DynamicItem>,
)

data class HistoryItem(
    val video: VideoCardItem,
    val progress: Long,
    val viewedAt: Long,
    val part: String,
    val kid: String,
    val business: String,
)

data class HistorySnapshot(
    val hasMore: Boolean,
    val items: List<HistoryItem>,
)

data class LaterItem(
    val video: VideoCardItem,
    val progress: Long,
    val addedAt: Long,
)

data class LaterSnapshot(
    val hasMore: Boolean,
    val items: List<LaterItem>,
)

data class FavContentItem(
    val video: VideoCardItem,
    val favTime: Long,
)

data class FavContentSnapshot(
    val mediaId: Long,
    val title: String,
    val total: Int,
    val hasMore: Boolean,
    val cached: Boolean,
    val items: List<FavContentItem>,
)

data class SpaceProfile(
    val mid: Long,
    val name: String,
    val avatar: String,
    val sign: String,
    val level: Int,
    val verify: String,
    val vipStatus: Int,
    val followers: Long,
    val followingCount: Long,
    val followed: Boolean,
    val videos: Int,
    val likes: Long,
    val mcnName: String,
)

data class SpaceVideosSnapshot(
    val total: Int,
    val hasMore: Boolean,
    val items: List<VideoCardItem>,
)

object BiliModels {
    fun parseFeedPage(jsonStr: String?): FeedPage {
        if (jsonStr.isNullOrBlank()) return FeedPage(emptyList(), false)
        val obj = JSONObject(jsonStr)
        val arr = obj.optJSONArray("items") ?: JSONArray()
        val list = ArrayList<VideoCardItem>(arr.length())
        for (i in 0 until arr.length()) {
            val item = arr.optJSONObject(i) ?: continue
            list.add(parseVideoCard(item))
        }
        return FeedPage(items = list, hasMore = obj.optBoolean("has_more", false))
    }

    private fun parseVideoCard(obj: JSONObject): VideoCardItem {
        val durationSec = obj.optLong("duration", 0L)
        val pubSec = obj.optLong("published_at", 0L).let { if (it > 0L) it else obj.optLong("pubdate", 0L) }
        return VideoCardItem(
            bvid = obj.optString("bvid"),
            aid = obj.optLong("aid"),
            cid = obj.optLong("cid"),
            title = obj.optString("title"),
            coverUrl = normalizeHttps(obj.optString("cover")),
            durationText = formatDuration(durationSec),
            durationSeconds = durationSec,
            authorName = obj.optString("author"),
            authorMid = obj.optLong("author_mid"),
            viewCount = obj.optLong("play"),
            danmakuCount = obj.optLong("danmaku"),
            likeCount = obj.optLong("like"),
            rcmdReason = obj.optString("rcmd_reason"),
            rcmdReasonType = obj.optInt("rcmd_reason_type"),
            isFollowed = obj.optBoolean("is_followed", false),
            isPopular = obj.optBoolean("is_popular", false),
            rank = obj.optInt("rank"),
            authorFace = normalizeHttps(obj.optString("author_avatar").ifBlank { obj.optString("face") }),
            pubDateSec = pubSec,
            publishedAtText = obj.optString("published_at_text"),
        )
    }

    fun parseVideoDetail(jsonStr: String?): VideoDetail? {
        if (jsonStr.isNullOrBlank()) return null
        val root = JSONObject(jsonStr)
        val v = root.optJSONObject("video") ?: root
        val pagesArr = v.optJSONArray("pages") ?: JSONArray()
        val parts = ArrayList<VideoPart>(pagesArr.length())
        for (i in 0 until pagesArr.length()) {
            val p = pagesArr.optJSONObject(i) ?: continue
            parts.add(
                VideoPart(
                    cid = p.optLong("cid"),
                    page = p.optInt("page", i + 1),
                    title = p.optString("title"),
                    durationSec = p.optLong("duration"),
                )
            )
        }
        val partsWrap = JSONObject().put("parts", pagesArr).toString()
        return VideoDetail(
            bvid = v.optString("bvid"),
            aid = v.optLong("aid"),
            cid = v.optLong("cid"),
            title = v.optString("title"),
            desc = v.optString("desc"),
            coverUrl = normalizeHttps(v.optString("cover")),
            pubDateSec = v.optLong("published_at"),
            durationSec = v.optLong("duration"),
            authorMid = v.optLong("author_mid"),
            authorName = v.optString("author"),
            authorFace = normalizeHttps(v.optString("author_avatar")),
            viewCount = v.optLong("play"),
            danmakuCount = v.optLong("danmaku"),
            replyCount = v.optLong("reply"),
            likeCount = v.optLong("like"),
            coinCount = v.optLong("coin"),
            favoriteCount = v.optLong("favorite"),
            shareCount = v.optLong("share"),
            parts = parts,
            partRawJson = partsWrap,
        )
    }

    fun parsePlayerSnapshot(jsonStr: String?): PlayerSnapshot? {
        if (jsonStr.isNullOrBlank()) return null
        val obj = JSONObject(jsonStr)
        val sel = obj.optJSONObject("selection")
        val acceptArr = sel?.optJSONArray("accept_quality") ?: JSONArray()
        val accept = ArrayList<Int>(acceptArr.length())
        for (i in 0 until acceptArr.length()) {
            val qn = acceptArr.optInt(i, 0)
            if (qn > 0) accept.add(qn)
        }
        val mediaType = sel?.optString("media_type").orEmpty()
        var dashVideo: DashTrackInfo? = null
        var dashAudio: DashTrackInfo? = null
        val progUrls = mutableListOf<String>()

        val loudness = sel?.optJSONObject("loudness")?.let { lo ->
            LoudnessMetadata(
                valid = lo.optBoolean("valid", false),
                measuredI = lo.optDouble("measured_i", 0.0),
                measuredLra = lo.optDouble("measured_lra", 0.0),
                measuredTp = lo.optDouble("measured_tp", 0.0),
                targetI = lo.optDouble("target_i", -15.0),
                gainDb = lo.optDouble("gain_db", 0.0),
            )
        }

        if (mediaType == "dash" && sel != null) {
            val dash = sel.optJSONObject("dash")
            dashVideo = parseDashTrack(dash?.optJSONObject("video"))
            dashAudio = parseDashTrack(dash?.optJSONObject("audio"))
        } else if (mediaType == "progressive" && sel != null) {
            val segs = sel.optJSONArray("segments") ?: JSONArray()
            for (i in 0 until segs.length()) {
                val u = segs.optJSONObject(i)?.optString("url").orEmpty()
                if (u.isNotBlank()) progUrls.add(normalizeHttps(u))
            }
        }

        return PlayerSnapshot(
            phase = obj.optInt("phase"),
            phaseName = obj.optString("phase_name"),
            requestedQn = obj.optInt("requested_qn"),
            speed = obj.optDouble("speed", 1.0),
            currentCid = obj.optLong("current_cid"),
            currentPart = obj.optInt("current_part"),
            errorCode = obj.optInt("error"),
            errorMessage = obj.optString("error_message"),
            switchState = obj.optInt("switch_state"),
            switchTargetQn = obj.optInt("switch_target_qn"),
            switchKind = obj.optInt("switch_kind"),
            switchTargetCid = obj.optLong("switch_target_cid"),
            switchError = obj.optString("switch_error"),
            quality = sel?.optInt("quality") ?: 0,
            qualityLabel = sel?.optString("quality_label").orEmpty(),
            format = sel?.optString("format").orEmpty(),
            durationMs = sel?.optLong("duration_ms") ?: 0L,
            acceptQuality = accept,
            mediaType = mediaType,
            dashVideo = dashVideo,
            dashAudio = dashAudio,
            progressiveUrls = progUrls,
            loudness = loudness,
        )
    }

    private fun parseDashTrack(obj: JSONObject?): DashTrackInfo? {
        if (obj == null) return null
        val url = normalizeHttps(obj.optString("url"))
        if (url.isBlank()) return null
        val backupsArr = obj.optJSONArray("backup_urls") ?: JSONArray()
        val backups = ArrayList<String>(backupsArr.length())
        for (i in 0 until backupsArr.length()) {
            val u = normalizeHttps(backupsArr.optString(i))
            if (u.isNotBlank()) backups.add(u)
        }
        return DashTrackInfo(
            id = obj.optInt("id"),
            codec = obj.optString("codec"),
            codecid = obj.optInt("codecid"),
            bandwidth = obj.optLong("bandwidth"),
            width = obj.optInt("width"),
            height = obj.optInt("height"),
            frameRate = obj.optString("frame_rate"),
            url = url,
            backupUrls = backups,
        )
    }

    fun parseDanmakuTick(jsonStr: String?): List<DanmakuRenderItem> {
        if (jsonStr.isNullOrBlank()) return emptyList()
        val obj = JSONObject(jsonStr)
        if (!obj.optBoolean("enabled", true)) return emptyList()
        val arr = obj.optJSONArray("items") ?: return emptyList()
        val out = ArrayList<DanmakuRenderItem>(arr.length())
        for (i in 0 until arr.length()) {
            val item = arr.optJSONObject(i) ?: continue
            val rgb = item.optInt("c", 0xFFFFFF)
            val mode = item.optInt("mode", 1)
            val defaultLife = if (mode == 1) 9000L else 4200L
            out.add(
                DanmakuRenderItem(
                    id = item.optLong("id"),
                    mode = mode,
                    text = item.optString("t"),
                    colorInt = (0xFF000000L.toInt() or (rgb and 0x00FFFFFF)),
                    fontSize = item.optDouble("fs", 18.0).toFloat(),
                    x = item.optDouble("x", 0.0).toFloat(),
                    y = item.optDouble("y", 0.0).toFloat(),
                    width = item.optDouble("w", 0.0).toFloat(),
                    height = item.optDouble("h", 0.0).toFloat(),
                    spawnMs = item.optLong("s", 0L),
                    lifeMs = item.optLong("l", defaultLife).coerceAtLeast(1L),
                )
            )
        }
        return out
    }

    fun parseSubtitleTracks(jsonStr: String?): List<SubtitleTrackInfo> {
        if (jsonStr.isNullOrBlank()) return emptyList()
        val obj = JSONObject(jsonStr)
        val arr = obj.optJSONArray("tracks") ?: return emptyList()
        val out = ArrayList<SubtitleTrackInfo>(arr.length())
        for (i in 0 until arr.length()) {
            val t = arr.optJSONObject(i) ?: continue
            out.add(
                SubtitleTrackInfo(
                    id = t.optString("id"),
                    lang = t.optString("lan"),
                    langDoc = t.optString("lan_doc").ifBlank { t.optString("lan") },
                    url = normalizeHttps(t.optString("url")),
                    isAi = t.optBoolean("is_ai", false),
                )
            )
        }
        return out
    }

    fun parseSubtitleCues(jsonStr: String?): List<SubtitleCue> {
        if (jsonStr.isNullOrBlank()) return emptyList()
        val obj = JSONObject(jsonStr)
        val arr = obj.optJSONArray("cues") ?: return emptyList()
        val out = ArrayList<SubtitleCue>(arr.length())
        for (i in 0 until arr.length()) {
            val c = arr.optJSONObject(i) ?: continue
            out.add(
                SubtitleCue(
                    fromMs = c.optLong("from_ms"),
                    toMs = c.optLong("to_ms"),
                    content = c.optString("text"),
                )
            )
        }
        return out
    }

    fun parseVideoshot(jsonStr: String?): VideoshotData? {
        if (jsonStr.isNullOrBlank()) return null
        val obj = JSONObject(jsonStr)
        val imgsArr = obj.optJSONArray("images") ?: return null
        val imgs = ArrayList<String>(imgsArr.length())
        for (i in 0 until imgsArr.length()) {
            val u = normalizeHttps(imgsArr.optString(i))
            if (u.isNotBlank()) imgs.add(u)
        }
        if (imgs.isEmpty()) return null
        val idxArr = obj.optJSONArray("index") ?: return null
        val idx = ArrayList<Int>(idxArr.length())
        for (i in 0 until idxArr.length()) idx.add(idxArr.optInt(i))
        return VideoshotData(
            imgXLen = obj.optInt("img_x_len", 10).coerceAtLeast(1),
            imgYLen = obj.optInt("img_y_len", 10).coerceAtLeast(1),
            imgXSize = obj.optInt("img_x_size", 160).coerceAtLeast(1),
            imgYSize = obj.optInt("img_y_size", 90).coerceAtLeast(1),
            images = imgs,
            indexSec = idx,
        )
    }

    fun parseSearchSquare(jsonStr: String?): SearchSquareData {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") {
            return SearchSquareData(emptyList(), emptyList())
        }
        val obj = JSONObject(jsonStr)
        val hotArr = obj.optJSONArray("hot") ?: JSONArray()
        val hotOut = ArrayList<HotSearchWord>(hotArr.length())
        for (i in 0 until hotArr.length()) {
            val h = hotArr.optJSONObject(i) ?: continue
            val kw = h.optString("keyword")
            if (kw.isBlank()) continue
            hotOut.add(
                HotSearchWord(
                    keyword = kw,
                    showName = h.optString("show_name").ifBlank { kw },
                    iconUrl = normalizeHttps(h.optString("icon")),
                    position = i + 1,
                )
            )
        }
        val discArr = obj.optJSONArray("discover") ?: JSONArray()
        val discOut = ArrayList<String>(discArr.length())
        for (i in 0 until discArr.length()) {
            val term = discArr.optString(i).trim()
            if (term.isNotBlank()) discOut.add(term)
        }
        return SearchSquareData(hot = hotOut, discover = discOut)
    }

    fun parseSearchSquareHot(jsonStr: String?): List<HotSearchWord> = parseSearchSquare(jsonStr).hot

    fun parseSearchDefault(jsonStr: String?): SearchDefaultData? {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") return null
        val obj = JSONObject(jsonStr)
        val kw = obj.optString("keyword").trim()
        val show = obj.optString("show_name").trim()
        if (kw.isBlank() && show.isBlank()) return null
        return SearchDefaultData(
            showName = show.ifBlank { kw },
            keyword = kw.ifBlank { show },
        )
    }

    fun parseUserSearch(jsonStr: String?): UserSearchPage {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") {
            return UserSearchPage(emptyList(), hasMore = false, total = 0)
        }
        val obj = JSONObject(jsonStr)
        val arr = obj.optJSONArray("items") ?: JSONArray()
        val items = ArrayList<UserSearchItem>(arr.length())
        for (i in 0 until arr.length()) {
            val u = arr.optJSONObject(i) ?: continue
            val mid = u.optLong("mid")
            val uname = u.optString("name").ifBlank { u.optString("uname") }
            if (mid <= 0L || uname.isBlank()) continue
            items.add(
                UserSearchItem(
                    mid = mid,
                    uname = uname,
                    face = normalizeHttps(u.optString("avatar").ifBlank { u.optString("face") }),
                    sign = u.optString("sign"),
                    fans = u.optLong("fans"),
                    videos = u.optInt("videos"),
                    level = u.optInt("level"),
                    isSenior = u.optBoolean("is_senior", false),
                    officialVerifyDesc = u.optString("verify").ifBlank { u.optString("official_verify_desc") },
                )
            )
        }
        return UserSearchPage(
            items = items,
            hasMore = obj.optBoolean("has_more", false),
            total = obj.optInt("total", items.size),
        )
    }

    fun parseSuggest(jsonStr: String?): List<String> {
        if (jsonStr.isNullOrBlank()) return emptyList()
        val obj = JSONObject(jsonStr)
        val arr = obj.optJSONArray("items") ?: return emptyList()
        val out = ArrayList<String>(arr.length())
        for (i in 0 until arr.length()) {
            val term = arr.optString(i)
            if (term.isNotBlank()) out.add(term)
        }
        return out
    }

    fun parseCommentList(jsonStr: String?): CommentListSnapshot {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") {
            return CommentListSnapshot(0, false, false, emptyList())
        }
        val obj = JSONObject(jsonStr)
        val replyType = obj.optInt("reply_type", 1)
        val arr = obj.optJSONArray("comments") ?: JSONArray()
        val items = ArrayList<CommentItem>(arr.length())
        for (i in 0 until arr.length()) {
            val c = arr.optJSONObject(i) ?: continue
            items.add(parseCommentItem(c, replyType))
        }
        return CommentListSnapshot(
            totalCount = obj.optInt("total"),
            hasMore = !obj.optBoolean("is_end", true),
            limited = obj.optBoolean("limited", false),
            items = items,
        )
    }

    fun parseCommentReplies(jsonStr: String?): CommentRepliesSnapshot {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") {
            return CommentRepliesSnapshot(null, 0, false, emptyList())
        }
        val obj = JSONObject(jsonStr)
        val replyType = obj.optInt("reply_type", 1)
        val rootObj = obj.optJSONObject("root")
        val arr = obj.optJSONArray("replies") ?: JSONArray()
        val items = ArrayList<CommentItem>(arr.length())
        for (i in 0 until arr.length()) {
            val c = arr.optJSONObject(i) ?: continue
            items.add(parseCommentItem(c, replyType))
        }
        return CommentRepliesSnapshot(
            root = rootObj?.let { parseCommentItem(it, replyType) },
            totalCount = obj.optInt("total"),
            hasMore = !obj.optBoolean("is_end", true),
            items = items,
        )
    }

    private fun parseCommentItem(obj: JSONObject, replyType: Int): CommentItem {
        val emojis = parseEmotes(obj.optJSONArray("emojis"))
        val jumpUrls = parseJumpUrls(obj.optJSONArray("jump_urls"))
        val atTargets = parseAtTargets(obj.optJSONArray("at_targets"))
        val pictures = parsePictures(obj.optJSONArray("pictures"))
        val prevArr = obj.optJSONArray("replies") ?: JSONArray()
        val previews = ArrayList<CommentItem>(prevArr.length())
        for (i in 0 until prevArr.length()) {
            val p = prevArr.optJSONObject(i) ?: continue
            previews.add(parseCommentItem(p, replyType))
        }
        return CommentItem(
            rpid = obj.optLong("rpid"),
            oid = obj.optLong("oid"),
            type = replyType,
            root = obj.optLong("root"),
            parent = obj.optLong("parent"),
            mid = obj.optLong("mid"),
            uname = obj.optString("uname"),
            avatar = normalizeHttps(obj.optString("avatar")),
            level = obj.optInt("level"),
            isSenior = obj.optBoolean("is_senior", false),
            isVip = obj.optBoolean("is_vip", false),
            vipPinkName = obj.optBoolean("vip_pink_name", false),
            subReplyEntryText = obj.optString("sub_reply_entry_text"),
            isUp = obj.optBoolean("is_up", false),
            isTop = obj.optBoolean("is_top", false),
            upLiked = obj.optBoolean("up_liked", false),
            message = obj.optString("message"),
            replyBody = obj.optString("reply_body"),
            timeText = obj.optString("time_text"),
            ctime = obj.optLong("ctime"),
            location = obj.optString("location"),
            likeCount = obj.optLong("like"),
            liked = obj.optBoolean("liked", false),
            hated = obj.optBoolean("hated", false),
            replyCount = obj.optInt("reply_count"),
            replyToName = obj.optString("reply_to_name"),
            replyToMid = obj.optLong("reply_to_mid"),
            previews = previews,
            emojis = emojis,
            jumpUrls = jumpUrls,
            atTargets = atTargets,
            pictures = pictures,
            upReplied = obj.optBoolean("up_replied", false),
            noteCvid = obj.optLong("note_cvid", 0L),
            noteUrl = obj.optString("note_url"),
            voteTitle = obj.optString("vote_title"),
            voteCount = obj.optLong("vote_count", 0L),
            cardLabel = obj.optString("card_label"),
            fansMedalName = obj.optString("fans_medal_name"),
            fansMedalLevel = obj.optInt("fans_medal_level", 0),
        )
    }

    private fun parseAtTargets(arr: JSONArray?): List<CommentAtTarget> {
        if (arr == null || arr.length() == 0) return emptyList()
        val out = ArrayList<CommentAtTarget>(arr.length())
        for (i in 0 until arr.length()) {
            val t = arr.optJSONObject(i) ?: continue
            val name = t.optString("name").trim()
            val mid = t.optLong("mid", 0L)
            if (name.isNotBlank()) {
                out.add(CommentAtTarget(mid = mid, name = name))
            }
        }
        return out
    }

    private fun parseEmotes(arr: JSONArray?): List<CommentEmote> {
        if (arr == null || arr.length() == 0) return emptyList()
        val out = ArrayList<CommentEmote>(arr.length())
        for (i in 0 until arr.length()) {
            val e = arr.optJSONObject(i) ?: continue
            out.add(
                CommentEmote(
                    text = e.optString("text"),
                    url = normalizeHttps(e.optString("url")),
                    size = e.optInt("size", 1),
                )
            )
        }
        return out
    }

    private fun parseJumpUrls(arr: JSONArray?): List<CommentJumpUrl> {
        if (arr == null || arr.length() == 0) return emptyList()
        val out = ArrayList<CommentJumpUrl>(arr.length())
        for (i in 0 until arr.length()) {
            val j = arr.optJSONObject(i) ?: continue
            out.add(
                CommentJumpUrl(
                    key = j.optString("key"),
                    title = j.optString("title"),
                    url = j.optString("url"),
                    isSearch = j.optBoolean("is_search", false),
                    icon = normalizeHttps(j.optString("icon")),
                    kind = j.optInt("kind", 0),
                )
            )
        }
        return out
    }

    private fun parsePictures(arr: JSONArray?): List<CommentPicture> {
        if (arr == null || arr.length() == 0) return emptyList()
        val out = ArrayList<CommentPicture>(arr.length())
        for (i in 0 until arr.length()) {
            val p = arr.optJSONObject(i) ?: continue
            val url = normalizeHttps(p.optString("url"))
            if (url.isNotBlank()) {
                out.add(
                    CommentPicture(
                        url = url,
                        width = p.optInt("width", 0),
                        height = p.optInt("height", 0),
                    )
                )
            }
        }
        return out
    }

    fun normalizeHttps(raw: String): String {
        val t = raw.trim()
        return when {
            t.startsWith("//") -> "https:$t"
            t.startsWith("http://") -> "https://${t.removePrefix("http://")}"
            else -> t
        }
    }

    fun formatDuration(seconds: Long): String {
        val s = seconds.coerceAtLeast(0)
        val hrs = s / 3600
        val mins = (s % 3600) / 60
        val secs = s % 60
        return if (hrs > 0) {
            String.format("%d:%02d:%02d", hrs, mins, secs)
        } else {
            String.format("%02d:%02d", mins, secs)
        }
    }

    fun formatCount(value: Long): String {
        val n = value.coerceAtLeast(0L)
        if (n >= 100_000_000L) {
            val v = n / 100_000_000.0
            return String.format(Locale.US, if (v >= 10.0) "%.0f亿" else "%.1f亿", v)
        }
        if (n >= 10_000L) {
            val v = n / 10_000.0
            return String.format(Locale.US, if (v >= 10.0) "%.0f万" else "%.1f万", v)
        }
        return n.toString()
    }

    fun parseLoginSnapshot(jsonStr: String?): LoginSnapshot? {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") return null
        val obj = JSONObject(jsonStr)
        val credObj = obj.optJSONObject("credential")
        return LoginSnapshot(
            targetSlot = obj.optInt("target_slot", 0),
            state = obj.optInt("state", 0),
            stateName = obj.optString("state_name"),
            message = obj.optString("message"),
            qrUrl = obj.optString("qr_url"),
            expiresIn = obj.optLong("expires_in", 0L),
            redirectUrl = obj.optString("redirect_url"),
            credentialJson = credObj?.toString().orEmpty(),
        )
    }

    fun parseAccountsSnapshot(jsonStr: String?): AccountsSnapshot {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") {
            return AccountsSnapshot(0, 0, listOf(
                AccountSlotInfo(0, false, false, false, "", 0L, ""),
                AccountSlotInfo(1, false, false, false, "", 0L, ""),
            ))
        }
        val obj = JSONObject(jsonStr)
        val arr = obj.optJSONArray("slots") ?: JSONArray()
        val slots = ArrayList<AccountSlotInfo>(arr.length())
        for (i in 0 until arr.length()) {
            val s = arr.optJSONObject(i) ?: continue
            slots.add(
                AccountSlotInfo(
                    slot = s.optInt("slot", i),
                    loggedIn = s.optBoolean("logged_in", false),
                    hasCsrf = s.optBoolean("has_csrf", false),
                    expired = s.optBoolean("expired", false),
                    uname = s.optString("uname"),
                    mid = s.optLong("mid", 0L),
                    face = normalizeHttps(s.optString("face")),
                )
            )
        }
        return AccountsSnapshot(
            mainSlot = obj.optInt("main_slot", 0),
            defaultCommentSlot = obj.optInt("default_comment_slot", 0),
            slots = slots,
        )
    }

    fun parseSocialSnapshot(jsonStr: String?): SocialSnapshot? {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") return null
        val obj = JSONObject(jsonStr)
        val like = obj.optJSONObject("like") ?: JSONObject()
        val follow = obj.optJSONObject("follow") ?: JSONObject()
        val fav = obj.optJSONObject("favorite") ?: JSONObject()
        val coin = obj.optJSONObject("coin") ?: JSONObject()
        return SocialSnapshot(
            bvid = obj.optString("bvid"),
            aid = obj.optLong("aid"),
            mid = obj.optLong("mid"),
            liked = like.optBoolean("liked", false),
            likePending = like.optBoolean("pending", false),
            likeCount = like.optLong("count"),
            followed = follow.optBoolean("followed", false),
            followPending = follow.optBoolean("pending", false),
            favorited = fav.optBoolean("favorited", false),
            favPending = fav.optBoolean("pending", false),
            favCount = fav.optLong("count"),
            coinGiven = coin.optInt("given"),
            coinLimit = coin.optInt("limit", 2),
            coinPending = coin.optBoolean("pending", false),
            coinCount = coin.optLong("count"),
            shareCount = obj.optLong("share_count"),
            followers = obj.optLong("followers"),
        )
    }

    fun parseActionResult(jsonStr: String?): ActionResult {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") {
            return ActionResult(false, -1, "请求失败")
        }
        val obj = JSONObject(jsonStr)
        return ActionResult(
            ok = obj.optBoolean("ok", false),
            code = obj.optInt("code", -1),
            message = obj.optString("message"),
        )
    }

    fun parseCommentWriteResult(jsonStr: String?): CommentWriteResult {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") {
            return CommentWriteResult(false, 0L, -1, "请求失败", riskControl = false, authExpired = false)
        }
        val obj = JSONObject(jsonStr)
        return CommentWriteResult(
            ok = obj.optBoolean("ok", false),
            rpid = obj.optLong("rpid", 0L),
            code = obj.optInt("code", -1),
            message = obj.optString("message"),
            riskControl = obj.optBoolean("risk_control", false),
            authExpired = obj.optBoolean("auth_expired", false),
        )
    }

    fun parseFavFolders(jsonStr: String?): List<FavFolder> {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") return emptyList()
        val trimmed = jsonStr.trim()
        val arr = if (trimmed.startsWith("[")) {
            JSONArray(trimmed)
        } else {
            JSONObject(trimmed).optJSONArray("items") ?: return emptyList()
        }
        val out = ArrayList<FavFolder>(arr.length())
        for (i in 0 until arr.length()) {
            val f = arr.optJSONObject(i) ?: continue
            out.add(
                FavFolder(
                    id = f.optLong("id"),
                    title = f.optString("title"),
                    mediaCount = f.optInt("media_count"),
                    selected = f.optBoolean("selected", false),
                    known = f.optBoolean("known", false),
                )
            )
        }
        return out
    }

    fun parseFavIds(jsonStr: String?): Set<Long> {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") return emptySet()
        val arr = JSONArray(jsonStr)
        val out = HashSet<Long>(arr.length())
        for (i in 0 until arr.length()) {
            val id = arr.optLong(i)
            if (id > 0L) out.add(id)
        }
        return out
    }

    fun parseEmotePanel(jsonStr: String?): List<EmotePackage> {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") return emptyList()
        val obj = JSONObject(jsonStr)
        val arr = obj.optJSONArray("packages") ?: return emptyList()
        val out = ArrayList<EmotePackage>(arr.length())
        for (i in 0 until arr.length()) {
            val p = arr.optJSONObject(i) ?: continue
            val eArr = p.optJSONArray("emotes") ?: JSONArray()
            val emotes = ArrayList<EmoteItem>(eArr.length())
            for (j in 0 until eArr.length()) {
                val e = eArr.optJSONObject(j) ?: continue
                emotes.add(
                    EmoteItem(
                        text = e.optString("text"),
                        url = normalizeHttps(e.optString("url")),
                        size = e.optInt("size", 1),
                        isText = e.optBoolean("is_text", false),
                    )
                )
            }
            if (emotes.isNotEmpty()) {
                out.add(
                    EmotePackage(
                        id = p.optLong("id"),
                        text = p.optString("text"),
                        url = normalizeHttps(p.optString("url")),
                        type = p.optInt("type"),
                        emotes = emotes,
                    )
                )
            }
        }
        return out
    }

    fun parseDynamicFeed(jsonStr: String?): DynamicFeedSnapshot {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") {
            return DynamicFeedSnapshot("", false, emptyList())
        }
        val obj = JSONObject(jsonStr)
        val arr = obj.optJSONArray("items") ?: JSONArray()
        val out = ArrayList<DynamicItem>(arr.length())
        for (i in 0 until arr.length()) {
            val item = arr.optJSONObject(i) ?: continue
            out.add(parseDynamicItem(item))
        }
        return DynamicFeedSnapshot(
            offset = obj.optString("offset"),
            hasMore = obj.optBoolean("has_more", false),
            items = out,
        )
    }

    fun parseDynamicDetail(jsonStr: String?): DynamicItem? {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") return null
        val obj = JSONObject(jsonStr)
        val item = obj.optJSONObject("item") ?: return null
        return parseDynamicItem(item)
    }

    private fun parseDynamicImages(obj: JSONObject): List<DynamicImage> {
        val imgItems = obj.optJSONArray("image_items")
        if (imgItems != null && imgItems.length() > 0) {
            val out = ArrayList<DynamicImage>(imgItems.length())
            for (i in 0 until imgItems.length()) {
                val n = imgItems.optJSONObject(i) ?: continue
                val u = normalizeHttps(n.optString("url"))
                if (u.isNotBlank()) out.add(DynamicImage(u, n.optInt("width"), n.optInt("height")))
            }
            return out
        }
        val imgs = obj.optJSONArray("images") ?: return emptyList()
        val out = ArrayList<DynamicImage>(imgs.length())
        for (i in 0 until imgs.length()) {
            val raw = imgs.opt(i)
            when (raw) {
                is JSONObject -> {
                    val u = normalizeHttps(raw.optString("url"))
                    if (u.isNotBlank()) out.add(DynamicImage(u, raw.optInt("width"), raw.optInt("height")))
                }
                is String -> {
                    val u = normalizeHttps(raw)
                    if (u.isNotBlank()) out.add(DynamicImage(u, 0, 0))
                }
            }
        }
        return out
    }

    private fun parseDynamicItem(obj: JSONObject): DynamicItem {
        val blocksArr = obj.optJSONArray("blocks") ?: JSONArray()
        val blocks = ArrayList<DynamicBlock>(blocksArr.length())
        for (i in 0 until blocksArr.length()) {
            val b = blocksArr.optJSONObject(i) ?: continue
            val bImgsArr = b.optJSONArray("images")
            val bImgs = ArrayList<DynamicImage>(bImgsArr?.length() ?: 0)
            if (bImgsArr != null) {
                for (j in 0 until bImgsArr.length()) {
                    val im = bImgsArr.optJSONObject(j) ?: continue
                    val u = normalizeHttps(im.optString("url"))
                    if (u.isNotBlank()) bImgs.add(DynamicImage(u, im.optInt("width"), im.optInt("height")))
                }
            }
            val bVideo = b.optJSONObject("video")?.let { parseVideoCard(it) }
            blocks.add(
                DynamicBlock(
                    kind = b.optString("kind"),
                    text = b.optString("text"),
                    bold = b.optBoolean("bold", false),
                    align = b.optString("align"),
                    images = bImgs,
                    video = bVideo,
                )
            )
        }
        val videoObj = obj.optJSONObject("video")
        val originObj = obj.optJSONObject("origin")
        return DynamicItem(
            id = obj.optString("id"),
            kind = obj.optString("kind"),
            title = obj.optString("title"),
            articleId = obj.optLong("article_id"),
            commentOid = obj.optLong("comment_oid"),
            commentType = obj.optInt("comment_type", 17),
            author = obj.optString("author"),
            authorMid = obj.optLong("author_mid"),
            avatar = normalizeHttps(obj.optString("avatar")),
            time = obj.optString("time"),
            location = obj.optString("location"),
            text = obj.optString("text"),
            emojis = parseEmotes(obj.optJSONArray("emojis")),
            imageItems = parseDynamicImages(obj),
            imageTotal = obj.optInt("image_total"),
            blocks = blocks,
            video = videoObj?.let { parseVideoCard(it) },
            origin = originObj?.let { parseDynamicItem(it) },
            like = obj.optLong("like"),
            comment = obj.optLong("comment"),
            forward = obj.optLong("forward"),
        )
    }

    fun parseHistorySnapshot(jsonStr: String?): HistorySnapshot {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") return HistorySnapshot(false, emptyList())
        val obj = JSONObject(jsonStr)
        val arr = obj.optJSONArray("items") ?: JSONArray()
        val items = ArrayList<HistoryItem>(arr.length())
        for (i in 0 until arr.length()) {
            val h = arr.optJSONObject(i) ?: continue
            val v = h.optJSONObject("video") ?: continue
            items.add(
                HistoryItem(
                    video = parseVideoCard(v),
                    progress = h.optLong("progress"),
                    viewedAt = h.optLong("viewed_at"),
                    part = h.optString("part"),
                    kid = h.optString("kid"),
                    business = h.optString("business"),
                )
            )
        }
        return HistorySnapshot(obj.optBoolean("has_more", false), items)
    }

    fun parseLaterSnapshot(jsonStr: String?): LaterSnapshot {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") return LaterSnapshot(false, emptyList())
        val obj = JSONObject(jsonStr)
        val arr = obj.optJSONArray("items") ?: JSONArray()
        val items = ArrayList<LaterItem>(arr.length())
        for (i in 0 until arr.length()) {
            val l = arr.optJSONObject(i) ?: continue
            val v = l.optJSONObject("video") ?: continue
            items.add(
                LaterItem(
                    video = parseVideoCard(v),
                    progress = l.optLong("progress"),
                    addedAt = l.optLong("added_at"),
                )
            )
        }
        return LaterSnapshot(obj.optBoolean("has_more", false), items)
    }

    fun parseFavContentSnapshot(jsonStr: String?): FavContentSnapshot {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") {
            return FavContentSnapshot(0L, "", 0, false, false, emptyList())
        }
        val obj = JSONObject(jsonStr)
        val arr = obj.optJSONArray("items") ?: JSONArray()
        val items = ArrayList<FavContentItem>(arr.length())
        for (i in 0 until arr.length()) {
            val f = arr.optJSONObject(i) ?: continue
            val v = f.optJSONObject("video") ?: continue
            items.add(FavContentItem(parseVideoCard(v), f.optLong("fav_time")))
        }
        return FavContentSnapshot(
            mediaId = obj.optLong("media_id"),
            title = obj.optString("title"),
            total = obj.optInt("total"),
            hasMore = obj.optBoolean("has_more", false),
            cached = obj.optBoolean("cached", false),
            items = items,
        )
    }

    fun parseSpaceProfile(jsonStr: String?): SpaceProfile? {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") return null
        val root = JSONObject(jsonStr)
        val p = root.optJSONObject("profile") ?: root
        val mid = p.optLong("mid")
        if (mid <= 0L) return null
        return SpaceProfile(
            mid = mid,
            name = p.optString("name"),
            avatar = normalizeHttps(p.optString("avatar")),
            sign = p.optString("sign"),
            level = p.optInt("level"),
            verify = p.optString("verify"),
            vipStatus = p.optInt("vip_status"),
            followers = p.optLong("followers"),
            followingCount = p.optLong("following_count"),
            followed = p.optBoolean("followed", false),
            videos = p.optInt("videos"),
            likes = p.optLong("likes"),
            mcnName = p.optString("mcn_name"),
        )
    }

    fun parseSpaceVideos(jsonStr: String?): SpaceVideosSnapshot {
        if (jsonStr.isNullOrBlank() || jsonStr == "null") {
            return SpaceVideosSnapshot(0, false, emptyList())
        }
        val obj = JSONObject(jsonStr)
        val arr = obj.optJSONArray("items") ?: JSONArray()
        val items = ArrayList<VideoCardItem>(arr.length())
        for (i in 0 until arr.length()) {
            val v = arr.optJSONObject(i) ?: continue
            items.add(parseVideoCard(v))
        }
        return SpaceVideosSnapshot(
            total = obj.optInt("total"),
            hasMore = obj.optBoolean("has_more", false),
            items = items,
        )
    }
}
