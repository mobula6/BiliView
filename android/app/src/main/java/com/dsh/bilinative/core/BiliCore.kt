package com.dsh.bilinative.core

/**
 * Direct JNI bridge to `libbili_core.so` (Rust core + thin C JNI layer).
 * All strings are converted as strict UTF-8 <-> UTF-16 in C (`bili_jni.c`),
 * and every Rust-allocated `char*` is freed immediately via `bili_string_free`.
 */
object BiliCore {
    init {
        System.loadLibrary("bili_core")
    }

    const val FEED_RECOMMEND = 0
    const val FEED_POPULAR = 1
    const val FEED_SEARCH = 2

    const val PHASE_IDLE = 0
    const val PHASE_LOADING = 1
    const val PHASE_READY = 2
    const val PHASE_PLAYING = 3
    const val PHASE_PAUSED = 4
    const val PHASE_BUFFERING = 5
    const val PHASE_FAILED = 6
    const val PHASE_ENDED = 7

    const val EVENT_PLAY = 0
    const val EVENT_PAUSE = 1
    const val EVENT_BUFFER_START = 2
    const val EVENT_BUFFER_END = 3
    const val EVENT_ENDED = 4
    const val EVENT_FAILED = 5
    const val EVENT_RESET = 6

    const val SWITCH_NONE = 0
    const val SWITCH_PREPARING = 1
    const val SWITCH_READY = 2
    const val SWITCH_FAILED = 3

    external fun coreVersion(): String
    external fun lastError(): String

    external fun ingestSpi(body: String): Int
    external fun ingestNav(body: String): Int
    external fun ingestNavValidatedForSlot(slot: Int, body: String): Int
    external fun sessionReady(): Int
    external fun sessionHasVisitor(): Int
    external fun sessionCookie(): String?
    external fun sessionCookieForSlot(slot: Int): String?
    external fun sessionBuvid3(): String?

    external fun apiSpiUrl(): String?
    external fun apiNavUrl(): String?
    external fun apiFeedUrl(freshIdx: Int): String?
    external fun apiPopularUrl(page: Int): String?
    external fun apiSearchVideoUrl(keyword: String, page: Int, order: String): String?
    external fun apiSearchUserUrl(keyword: String, page: Int): String?
    external fun apiSuggestUrl(term: String): String?
    external fun apiHotSearchUrl(): String?
    external fun apiSearchSquareUrl(): String?
    external fun apiSearchDefaultUrl(): String?
    external fun apiViewUrl(bvid: String): String?
    external fun apiRelatedUrl(bvid: String): String?
    external fun apiVideoTagsUrl(bvid: String): String?
    external fun apiSpaceCardUrl(mid: Long): String?
    external fun apiSpaceAccInfoUrl(mid: Long): String?
    external fun apiSpaceVideosUrl(mid: Long, page: Int, order: String, keyword: String): String?
    external fun apiPlayurlUrl(bvid: String, cid: Long, preferredQn: Int): String?
    external fun apiDashPlayurlUrl(bvid: String, cid: Long, preferredQn: Int): String?
    external fun apiPlayerV2Url(aid: Long, cid: Long, bvid: String): String?
    external fun apiVideoshotUrl(aid: Long, cid: Long, bvid: String): String?
    external fun apiOnlineTotalUrl(aid: Long, cid: Long, bvid: String): String?
    external fun apiDanmakuSegmentUrl(cid: Long, aid: Long, segment: Int): String?
    external fun apiPlaybackHeartbeatUrl(): String?
    external fun apiPlaybackHeartbeatBody(
        aid: Long,
        cid: Long,
        bvid: String,
        playedTime: Long,
        duration: Long,
        completed: Int,
    ): String?

    external fun parseFeed(body: String, source: Int): String?
    external fun parseSuggest(body: String): String?
    external fun parseHotSearch(body: String): String?
    external fun parseSearchSquare(body: String): String?
    external fun parseSearchDefault(body: String): String?
    external fun parseView(body: String): String?
    external fun parseRelated(body: String): String?
    external fun parseVideoTags(body: String): String?
    external fun parseUserSearch(body: String): String?
    external fun parseSpaceCard(body: String): String?
    external fun parseSpaceAccInfo(body: String): String?
    external fun parseSpaceVideos(body: String): String?
    external fun parseSubtitleTracks(body: String): String?
    external fun parseSubtitleBcc(body: String): String?
    external fun parseVideoshot(body: String): String?
    external fun parseOnlineTotal(body: String): String?

    external fun playerCreate(): Long
    external fun playerDestroy(handle: Long)
    external fun playerSetCapabilities(
        handle: Long,
        allowHevc: Int,
        allowAv1: Int,
        maxHeight: Int,
        maxFps: Int,
        nativeDash: Int,
    ): Int
    external fun playerBeginLoad(handle: Long, preferredQn: Int): Int
    external fun playerLoadPlayurl(handle: Long, body: String): Int
    external fun playerSetParts(handle: Long, cid: Long, partsJson: String): Int
    external fun playerBeginPartSwitch(handle: Long, targetCid: Long): Int
    external fun playerSetSpeed(handle: Long, speed: Double): Int
    external fun playerEvent(handle: Long, event: Int, argument: Int): Int
    external fun playerPhase(handle: Long): Int
    external fun playerSnapshot(handle: Long): String?
    external fun playerBeginSwitch(handle: Long, targetQn: Int): Int
    external fun playerLoadSwitchPlayurl(handle: Long, body: String): Int
    external fun playerApplySwitch(handle: Long): Int
    external fun playerCancelSwitch(handle: Long)
    external fun playerSwitchState(handle: Long): Int

    external fun danmakuCreate(): Long
    external fun danmakuDestroy(handle: Long)
    external fun danmakuReset(handle: Long, cid: Long): Int
    external fun danmakuIngest(handle: Long, segment: Int, data: ByteArray?): String?
    external fun danmakuConfigure(handle: Long, body: String): String?
    external fun danmakuSeek(handle: Long, timeMs: Long)
    external fun danmakuAdvance(
        handle: Long,
        timeMs: Long,
        width: Double,
        height: Double,
        baseFont: Double,
    ): Long
    external fun danmakuTick(
        handle: Long,
        timeMs: Long,
        width: Double,
        height: Double,
        baseFont: Double,
    ): String?
    external fun danmakuSnapshot(handle: Long): String?

    external fun loginResetForSlot(slot: Int): String?
    external fun apiQrGenerateUrl(): String?
    external fun loginParseGenerate(body: String): String?
    external fun loginPollUrl(): String?
    external fun loginParsePoll(body: String, setCookie: String?): String?
    external fun loginRestoreSlot(slot: Int, credentialJson: String): String?
    external fun loginLogoutSlot(slot: Int): String?
    external fun sessionLoggedIn(): Int
    external fun sessionHasCsrf(): Int
    external fun accountSnapshot(): String?
    external fun accountsSnapshot(): String?
    external fun accountSetMainSlot(slot: Int): Int
    external fun accountSetDefaultCommentSlot(slot: Int): Int
    external fun accountSlotForMid(mid: Long): Int

    external fun commentListResetWithType(oid: Long, replyType: Int, mode: Int, upperMid: Long): String?
    external fun commentListUrlFor(oid: Long, replyType: Int, mode: Int): String?
    external fun commentListIngestFor(oid: Long, replyType: Int, mode: Int, body: String): String?
    external fun commentListSnapshotFor(oid: Long, replyType: Int, mode: Int): String?
    external fun commentRepliesResetWithType(
        oid: Long,
        replyType: Int,
        root: Long,
        upperMid: Long,
        mode: Int,
    ): String?
    external fun commentRepliesUrlFor(oid: Long, replyType: Int, root: Long, mode: Int): String?
    external fun commentRepliesIngestFor(
        oid: Long,
        replyType: Int,
        root: Long,
        mode: Int,
        body: String,
    ): String?
    external fun commentRepliesSnapshotFor(oid: Long, replyType: Int, root: Long, mode: Int): String?
    external fun apiEmotePanelUrl(): String?
    external fun apiEmoteDefaultPackagesUrl(): String?
    external fun parseEmotePanel(body: String): String?

    external fun cdnOrder(urlsJson: String): String?
    external fun cdnNote(url: String, success: Int, ttfbMs: Int): Int

    external fun stateThemeDark(): Int
    external fun stateSetThemeDark(dark: Int)
    external fun stateDockExpanded(): Int
    external fun stateSetDockExpanded(expanded: Int)
    external fun stateSection(): String?
    external fun stateSelectSection(section: String): Int

    external fun sanitizeDiagnosticLine(line: String): String?
    external fun updateCheckParse(currentVersion: String, releaseJson: String): String?

    external fun loginSnapshot(): String?
    external fun loginIngestCookie(setCookie: String): String?
    external fun accountMarkSlotExpired(slot: Int): Int
    external fun sessionExpired(): Int

    external fun commentPreviewUrlWithType(oid: Long, replyType: Int, root: Long): String?
    external fun commentParsePreview(body: String, upperMid: Long): String?

    external fun socialResetCounts(
        bvid: String,
        aid: Long,
        mid: Long,
        likeCount: Long,
        coinCount: Long,
        favCount: Long,
        shareCount: Long,
    ): String?
    external fun socialSnapshotFor(bvid: String): String?
    external fun socialIngestArchiveFor(bvid: String, body: String): String?
    external fun socialIngestCoinsFor(bvid: String, body: String): String?
    external fun socialIngestRelationFor(bvid: String, body: String): String?
    external fun socialIngestFollowersFor(bvid: String, body: String): String?
    external fun socialIngestFavouredFor(bvid: String, body: String): String?
    external fun socialBeginLikeFor(bvid: String, desired: Int): String?
    external fun socialFinishLikeFor(bvid: String, success: Int): String?
    external fun socialBeginFollowFor(bvid: String, desired: Int): String?
    external fun socialFinishFollowFor(bvid: String, success: Int): String?
    external fun socialBeginFavoriteFor(bvid: String, desired: Int): String?
    external fun socialFinishFavoriteFor(bvid: String, success: Int): String?
    external fun socialBeginCoinFor(bvid: String, count: Int): String?
    external fun socialFinishCoinFor(bvid: String, success: Int, count: Int): String?
    external fun socialBeginTripleFor(bvid: String): String?
    external fun socialFinishTripleFor(bvid: String, body: String): String?
    external fun socialCancelTripleFor(bvid: String): String?
    external fun socialBeginCommentLike(rpid: Long, desired: Int, count: Long): String?
    external fun socialFinishCommentLike(rpid: Long, success: Int): String?
    external fun socialBeginCommentHate(rpid: Long, desired: Int, liked: Int, count: Long): String?
    external fun socialFinishCommentHate(rpid: Long, success: Int): String?
    external fun socialCommentState(rpid: Long): String?
    external fun apiArchiveRelationUrl(bvid: String): String?
    external fun apiArchiveCoinsUrl(bvid: String): String?
    external fun apiRelationUrl(mid: Long): String?
    external fun apiRelationStatUrl(mid: Long): String?
    external fun apiFavStateUrl(aid: Long): String?
    external fun apiFavFoldersForUrl(mid: Long, aid: Long): String?
    external fun apiFavIdsUrl(aid: Long): String?
    external fun apiLikeBody(bvid: String, like: Int): String?
    external fun apiCoinBody(bvid: String, multiply: Int): String?
    external fun apiFavBody(aid: Long, addIds: String, delIds: String): String?
    external fun apiFollowBody(mid: Long, act: Int): String?
    external fun apiTripleBody(bvid: String): String?
    external fun apiCommentLikeBodyWithType(oid: Long, replyType: Int, rpid: Long, like: Int): String?
    external fun apiCommentHateBodyWithType(oid: Long, replyType: Int, rpid: Long, hate: Int): String?
    external fun apiCommentReplyBodyForSlot(
        slot: Int,
        oid: Long,
        replyType: Int,
        root: Long,
        parent: Long,
        message: String,
    ): String?
    external fun apiCommentDeleteBodyForSlot(slot: Int, oid: Long, replyType: Int, rpid: Long): String?
    external fun parseActionResult(body: String): String?
    external fun parseCommentWriteResult(body: String, expectRpid: Int): String?
    external fun parseFavFolders(body: String): String?
    external fun parseFavIds(body: String): String?

    external fun contentResetDynamic(): String?
    external fun contentDynamicUrl(): String?
    external fun contentIngestDynamic(body: String): String?
    external fun contentDynamicSnapshot(): String?
    external fun apiDynamicDetailUrl(dynamicId: String): String?
    external fun contentParseDynamicDetail(body: String): String?
    external fun apiSpaceDynamicUrl(mid: Long, offset: String): String?
    external fun parseSpaceDynamic(body: String): String?
    external fun apiArticleDetailUrl(cvid: Long): String?
    external fun parseArticleDetail(cvid: Long, body: String): String?
    external fun contentResetHistory(): String?
    external fun contentHistoryUrl(): String?
    external fun contentIngestHistory(body: String): String?
    external fun contentHistorySnapshot(): String?
    external fun apiHistoryDeleteBody(kid: String): String?
    external fun apiHistoryClearBody(): String?
    external fun contentResetLaterList(): String?
    external fun contentLaterUrl(): String?
    external fun contentIngestLater(body: String): String?
    external fun contentLaterSnapshot(): String?
    external fun contentRemoveLaterItem(aid: Long): String?
    external fun apiLaterBody(aid: Long, add: Int): String?
    external fun contentFavFoldersJson(body: String): String?
    external fun contentResetFavContent(folder: Long, title: String): String?
    external fun contentSelectFavFolder(folder: Long, title: String): String?
    external fun contentFavCachedSnapshot(folder: Long): String?
    external fun contentFavUrl(): String?
    external fun contentIngestFav(body: String): String?
    external fun contentFavSnapshot(): String?
    external fun contentRemoveFavItem(aid: Long): String?
    external fun contentRemoveFavItems(aidsCsv: String): String?
    external fun apiFavBatchDelBody(aidsCsv: String, mediaId: Long): String?

    external fun themeComputeSunTimes(
        year: Int,
        month: Int,
        day: Int,
        latDeg: Double,
        lonDeg: Double,
        tzOffsetSec: Int,
    ): IntArray?

    external fun themeShouldBeDarkForWindow(
        nowMin: Int,
        darkStartMin: Int,
        lightStartMin: Int,
    ): Int

    external fun dockSnapDrag(
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        curPos: Int,
        curAlign: Int,
    ): String?

    external fun dockResolveMetrics(
        widthDp: Double,
        heightDp: Double,
        pos: Int,
        align: Int,
        expanded: Int,
        capsule: Int,
        edgeHidden: Int,
    ): String?

    external fun routerParseTarget(rawTarget: String): String?
    external fun formatThumbUrl(rawUrl: String, widthPx: Int, heightPx: Int): String?
    external fun blurBitmapInPlace(bitmap: android.graphics.Bitmap, radius: Int): Boolean
    external fun progressiveTopBlur(
        srcBitmap: android.graphics.Bitmap,
        dstBitmap: android.graphics.Bitmap,
        strength: Float,
    ): Boolean
    external fun qrEncodeJson(text: String): String?
}
