#include <android/bitmap.h>
#include <jni.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "bili_core.h"

/*
 * Safe UTF-8 <-> UTF-16 conversion helpers.
 * Standard JNI NewStringUTF/GetStringUTFChars uses Modified UTF-8 and aborts
 * CheckJNI on 4-byte supplementary plane UTF-8 (e.g., Bilibili Emoji).
 */
static jstring utf8_to_jstring(JNIEnv *env, const char *utf8) {
    if (!utf8) {
        return NULL;
    }
    const uint8_t *p = (const uint8_t *)utf8;
    size_t byte_len = strlen(utf8);
    if (byte_len == 0) {
        jchar empty = 0;
        return (*env)->NewString(env, &empty, 0);
    }

    jchar stack_buf[512];
    jchar *buf = (byte_len + 1 <= 512)
        ? stack_buf
        : (jchar *)malloc((byte_len + 1) * sizeof(jchar));
    if (!buf) {
        return NULL;
    }

    jsize out_len = 0;
    size_t i = 0;
    while (i < byte_len) {
        uint32_t cp = 0xFFFD;
        uint8_t b0 = p[i];
        if (b0 < 0x80) {
            cp = b0;
            i += 1;
        } else if ((b0 & 0xE0) == 0xC0 && i + 1 < byte_len && (p[i + 1] & 0xC0) == 0x80) {
            cp = ((uint32_t)(b0 & 0x1F) << 6) | (uint32_t)(p[i + 1] & 0x3F);
            if (cp < 0x80) cp = 0xFFFD;
            i += 2;
        } else if ((b0 & 0xF0) == 0xE0 && i + 2 < byte_len &&
                   (p[i + 1] & 0xC0) == 0x80 && (p[i + 2] & 0xC0) == 0x80) {
            cp = ((uint32_t)(b0 & 0x0F) << 12) |
                 ((uint32_t)(p[i + 1] & 0x3F) << 6) |
                 (uint32_t)(p[i + 2] & 0x3F);
            if (cp < 0x800 || (cp >= 0xD800 && cp <= 0xDFFF)) cp = 0xFFFD;
            i += 3;
        } else if ((b0 & 0xF8) == 0xF0 && i + 3 < byte_len &&
                   (p[i + 1] & 0xC0) == 0x80 &&
                   (p[i + 2] & 0xC0) == 0x80 &&
                   (p[i + 3] & 0xC0) == 0x80) {
            cp = ((uint32_t)(b0 & 0x07) << 18) |
                 ((uint32_t)(p[i + 1] & 0x3F) << 12) |
                 ((uint32_t)(p[i + 2] & 0x3F) << 6) |
                 (uint32_t)(p[i + 3] & 0x3F);
            if (cp < 0x10000 || cp > 0x10FFFF) cp = 0xFFFD;
            i += 4;
        } else {
            i += 1;
        }

        if (cp <= 0xFFFF) {
            buf[out_len++] = (jchar)cp;
        } else {
            uint32_t v = cp - 0x10000;
            buf[out_len++] = (jchar)(0xD800 + (v >> 10));
            buf[out_len++] = (jchar)(0xDC00 + (v & 0x3FF));
        }
    }

    jstring res = (*env)->NewString(env, buf, out_len);
    if (buf != stack_buf) {
        free(buf);
    }
    return res;
}

static char *jstring_to_utf8(JNIEnv *env, jstring jstr) {
    if (!jstr) {
        return NULL;
    }
    jsize len = (*env)->GetStringLength(env, jstr);
    if (len == 0) {
        char *empty = (char *)malloc(1);
        if (empty) empty[0] = '\0';
        return empty;
    }
    const jchar *chars = (*env)->GetStringChars(env, jstr, NULL);
    if (!chars) {
        return NULL;
    }

    size_t cap = (size_t)len * 3 + 4;
    char *out = (char *)malloc(cap);
    if (!out) {
        (*env)->ReleaseStringChars(env, jstr, chars);
        return NULL;
    }

    size_t pos = 0;
    for (jsize i = 0; i < len; i++) {
        uint32_t c = chars[i];
        if (c >= 0xD800 && c <= 0xDBFF && i + 1 < len) {
            uint32_t lo = chars[i + 1];
            if (lo >= 0xDC00 && lo <= 0xDFFF) {
                c = 0x10000 + (((c - 0xD800) << 10) | (lo - 0xDC00));
                i++;
            } else {
                c = 0xFFFD;
            }
        } else if (c >= 0xD800 && c <= 0xDFFF) {
            c = 0xFFFD;
        }

        if (c < 0x80) {
            out[pos++] = (char)c;
        } else if (c < 0x800) {
            out[pos++] = (char)(0xC0 | (c >> 6));
            out[pos++] = (char)(0x80 | (c & 0x3F));
        } else if (c < 0x10000) {
            out[pos++] = (char)(0xE0 | (c >> 12));
            out[pos++] = (char)(0x80 | ((c >> 6) & 0x3F));
            out[pos++] = (char)(0x80 | (c & 0x3F));
        } else {
            out[pos++] = (char)(0xF0 | (c >> 18));
            out[pos++] = (char)(0x80 | ((c >> 12) & 0x3F));
            out[pos++] = (char)(0x80 | ((c >> 6) & 0x3F));
            out[pos++] = (char)(0x80 | (c & 0x3F));
        }
    }
    out[pos] = '\0';
    (*env)->ReleaseStringChars(env, jstr, chars);
    return out;
}

static jstring take_rust_string(JNIEnv *env, char *ptr) {
    if (!ptr) {
        return NULL;
    }
    jstring res = utf8_to_jstring(env, ptr);
    bili_string_free(ptr);
    return res;
}

#define JNI_FN(name) Java_com_dsh_bilinative_core_BiliCore_##name

JNIEXPORT jstring JNICALL JNI_FN(coreVersion)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return utf8_to_jstring(env, bili_core_version());
}

JNIEXPORT jstring JNICALL JNI_FN(lastError)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return utf8_to_jstring(env, bili_last_error());
}

/* Session & Auth */
JNIEXPORT jint JNICALL JNI_FN(ingestSpi)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *s = jstring_to_utf8(env, body);
    int32_t rc = bili_ingest_spi(s);
    free(s);
    return (jint)rc;
}

JNIEXPORT jint JNICALL JNI_FN(ingestNav)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *s = jstring_to_utf8(env, body);
    int32_t rc = bili_ingest_nav(s);
    free(s);
    return (jint)rc;
}

JNIEXPORT jint JNICALL JNI_FN(ingestNavValidatedForSlot)(JNIEnv *env, jobject thiz, jint slot, jstring body) {
    (void)thiz;
    char *s = jstring_to_utf8(env, body);
    int32_t rc = bili_ingest_nav_validated_for_slot((int32_t)slot, s);
    free(s);
    return (jint)rc;
}

JNIEXPORT jint JNICALL JNI_FN(sessionReady)(JNIEnv *env, jobject thiz) {
    (void)env; (void)thiz;
    return (jint)bili_session_ready();
}

JNIEXPORT jint JNICALL JNI_FN(sessionHasVisitor)(JNIEnv *env, jobject thiz) {
    (void)env; (void)thiz;
    return (jint)bili_session_has_visitor();
}

JNIEXPORT jstring JNICALL JNI_FN(sessionCookie)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_session_cookie());
}

JNIEXPORT jstring JNICALL JNI_FN(sessionCookieForSlot)(JNIEnv *env, jobject thiz, jint slot) {
    (void)thiz;
    return take_rust_string(env, bili_session_cookie_for_slot((int32_t)slot));
}

JNIEXPORT jstring JNICALL JNI_FN(sessionBuvid3)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_session_buvid3());
}

/* API URLs */
JNIEXPORT jstring JNICALL JNI_FN(apiSpiUrl)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_api_spi_url());
}

JNIEXPORT jstring JNICALL JNI_FN(apiNavUrl)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_api_nav_url());
}

JNIEXPORT jstring JNICALL JNI_FN(apiFeedUrl)(JNIEnv *env, jobject thiz, jint freshIdx) {
    (void)thiz;
    return take_rust_string(env, bili_api_feed_url((int32_t)freshIdx));
}

JNIEXPORT jstring JNICALL JNI_FN(apiPopularUrl)(JNIEnv *env, jobject thiz, jint page) {
    (void)thiz;
    return take_rust_string(env, bili_api_popular_url((int32_t)page));
}

JNIEXPORT jstring JNICALL JNI_FN(apiSearchVideoUrl)(JNIEnv *env, jobject thiz, jstring keyword, jint page, jstring order) {
    (void)thiz;
    char *k = jstring_to_utf8(env, keyword);
    char *o = jstring_to_utf8(env, order);
    jstring res = take_rust_string(env, bili_api_search_video_url(k, (int32_t)page, o));
    free(k);
    free(o);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiSearchUserUrl)(JNIEnv *env, jobject thiz, jstring keyword, jint page) {
    (void)thiz;
    char *k = jstring_to_utf8(env, keyword);
    jstring res = take_rust_string(env, bili_api_search_user_url(k, (int32_t)page));
    free(k);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiSuggestUrl)(JNIEnv *env, jobject thiz, jstring term) {
    (void)thiz;
    char *t = jstring_to_utf8(env, term);
    jstring res = take_rust_string(env, bili_api_suggest_url(t));
    free(t);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiHotSearchUrl)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_api_hot_search_url());
}

JNIEXPORT jstring JNICALL JNI_FN(apiSearchSquareUrl)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_api_search_square_url());
}

JNIEXPORT jstring JNICALL JNI_FN(apiSearchDefaultUrl)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_api_search_default_url());
}

JNIEXPORT jstring JNICALL JNI_FN(apiViewUrl)(JNIEnv *env, jobject thiz, jstring bvid) {
    (void)thiz;
    char *b = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_api_view_url(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiRelatedUrl)(JNIEnv *env, jobject thiz, jstring bvid) {
    (void)thiz;
    char *b = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_api_related_url(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiVideoTagsUrl)(JNIEnv *env, jobject thiz, jstring bvid) {
    (void)thiz;
    char *b = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_api_video_tags_url(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiSpaceCardUrl)(JNIEnv *env, jobject thiz, jlong mid) {
    (void)thiz;
    return take_rust_string(env, bili_api_space_card_url((int64_t)mid));
}

JNIEXPORT jstring JNICALL JNI_FN(apiSpaceAccInfoUrl)(JNIEnv *env, jobject thiz, jlong mid) {
    (void)thiz;
    return take_rust_string(env, bili_api_space_acc_info_url((int64_t)mid));
}

JNIEXPORT jstring JNICALL JNI_FN(apiSpaceVideosUrl)(JNIEnv *env, jobject thiz, jlong mid, jint page, jstring order, jstring keyword) {
    (void)thiz;
    char *o = jstring_to_utf8(env, order);
    char *k = jstring_to_utf8(env, keyword);
    jstring res = take_rust_string(env, bili_api_space_videos_url((int64_t)mid, (int32_t)page, o, k));
    free(o);
    free(k);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiPlayurlUrl)(JNIEnv *env, jobject thiz, jstring bvid, jlong cid, jint preferredQn) {
    (void)thiz;
    char *b = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_api_playurl_url(b, (int64_t)cid, (int32_t)preferredQn));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiDashPlayurlUrl)(JNIEnv *env, jobject thiz, jstring bvid, jlong cid, jint preferredQn) {
    (void)thiz;
    char *b = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_api_dash_playurl_url(b, (int64_t)cid, (int32_t)preferredQn));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiPlayerV2Url)(JNIEnv *env, jobject thiz, jlong aid, jlong cid, jstring bvid) {
    (void)thiz;
    char *b = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_api_player_v2_url((int64_t)aid, (int64_t)cid, b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiVideoshotUrl)(JNIEnv *env, jobject thiz, jlong aid, jlong cid, jstring bvid) {
    (void)thiz;
    char *b = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_api_videoshot_url((int64_t)aid, (int64_t)cid, b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiOnlineTotalUrl)(JNIEnv *env, jobject thiz, jlong aid, jlong cid, jstring bvid) {
    (void)thiz;
    char *b = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_api_online_total_url((int64_t)aid, (int64_t)cid, b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiDanmakuSegmentUrl)(JNIEnv *env, jobject thiz, jlong cid, jlong aid, jint segment) {
    (void)thiz;
    return take_rust_string(env, bili_api_danmaku_segment_url((int64_t)cid, (int64_t)aid, (int32_t)segment));
}

JNIEXPORT jstring JNICALL JNI_FN(apiPlaybackHeartbeatUrl)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_api_playback_heartbeat_url());
}

JNIEXPORT jstring JNICALL JNI_FN(apiPlaybackHeartbeatBody)(JNIEnv *env, jobject thiz, jlong aid, jlong cid, jstring bvid, jlong playedTime, jlong duration, jint completed) {
    (void)thiz;
    char *b = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_api_playback_heartbeat_body((int64_t)aid, (int64_t)cid, b, (int64_t)playedTime, (int64_t)duration, (int32_t)completed));
    free(b);
    return res;
}

/* Parsers */
JNIEXPORT jstring JNICALL JNI_FN(parseFeed)(JNIEnv *env, jobject thiz, jstring body, jint source) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_feed(b, (int32_t)source));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(parseSuggest)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_suggest(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(parseHotSearch)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_hot_search(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(parseSearchSquare)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_search_square(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(parseSearchDefault)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_search_default(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(parseView)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_view(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(parseRelated)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_related(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(parseVideoTags)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_video_tags(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(parseUserSearch)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_user_search(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(parseSpaceCard)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_space_card(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(parseSpaceAccInfo)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_space_acc_info(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(parseSpaceVideos)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_space_videos(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(parseSubtitleTracks)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_subtitle_tracks(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(parseSubtitleBcc)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_subtitle_bcc(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(parseVideoshot)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_videoshot(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(parseOnlineTotal)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_online_total(b));
    free(b);
    return res;
}

/* Player Handle */
JNIEXPORT jlong JNICALL JNI_FN(playerCreate)(JNIEnv *env, jobject thiz) {
    (void)env; (void)thiz;
    return (jlong)(uintptr_t)bili_player_create();
}

JNIEXPORT void JNICALL JNI_FN(playerDestroy)(JNIEnv *env, jobject thiz, jlong handle) {
    (void)env; (void)thiz;
    bili_player_destroy((BiliPlayerHandle *)(uintptr_t)handle);
}

JNIEXPORT jint JNICALL JNI_FN(playerSetCapabilities)(JNIEnv *env, jobject thiz, jlong handle, jint allowHevc, jint allowAv1, jint maxHeight, jint maxFps, jint nativeDash) {
    (void)env; (void)thiz;
    return (jint)bili_player_set_capabilities((BiliPlayerHandle *)(uintptr_t)handle, (int32_t)allowHevc, (int32_t)allowAv1, (int32_t)maxHeight, (int32_t)maxFps, (int32_t)nativeDash);
}

JNIEXPORT jint JNICALL JNI_FN(playerBeginLoad)(JNIEnv *env, jobject thiz, jlong handle, jint preferredQn) {
    (void)env; (void)thiz;
    return (jint)bili_player_begin_load((BiliPlayerHandle *)(uintptr_t)handle, (int32_t)preferredQn);
}

JNIEXPORT jint JNICALL JNI_FN(playerLoadPlayurl)(JNIEnv *env, jobject thiz, jlong handle, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    int32_t rc = bili_player_load_playurl((BiliPlayerHandle *)(uintptr_t)handle, b);
    free(b);
    return (jint)rc;
}

JNIEXPORT jint JNICALL JNI_FN(playerSetParts)(JNIEnv *env, jobject thiz, jlong handle, jlong cid, jstring partsJson) {
    (void)thiz;
    char *p = jstring_to_utf8(env, partsJson);
    int32_t rc = bili_player_set_parts((BiliPlayerHandle *)(uintptr_t)handle, (int64_t)cid, p);
    free(p);
    return (jint)rc;
}

JNIEXPORT jint JNICALL JNI_FN(playerBeginPartSwitch)(JNIEnv *env, jobject thiz, jlong handle, jlong targetCid) {
    (void)env; (void)thiz;
    return (jint)bili_player_begin_part_switch((BiliPlayerHandle *)(uintptr_t)handle, (int64_t)targetCid);
}

JNIEXPORT jint JNICALL JNI_FN(playerSetSpeed)(JNIEnv *env, jobject thiz, jlong handle, jdouble speed) {
    (void)env; (void)thiz;
    return (jint)bili_player_set_speed((BiliPlayerHandle *)(uintptr_t)handle, (double)speed);
}

JNIEXPORT jint JNICALL JNI_FN(playerEvent)(JNIEnv *env, jobject thiz, jlong handle, jint event, jint argument) {
    (void)env; (void)thiz;
    return (jint)bili_player_event((BiliPlayerHandle *)(uintptr_t)handle, (int32_t)event, (int32_t)argument);
}

JNIEXPORT jint JNICALL JNI_FN(playerPhase)(JNIEnv *env, jobject thiz, jlong handle) {
    (void)env; (void)thiz;
    return (jint)bili_player_phase((BiliPlayerHandle *)(uintptr_t)handle);
}

JNIEXPORT jstring JNICALL JNI_FN(playerSnapshot)(JNIEnv *env, jobject thiz, jlong handle) {
    (void)thiz;
    return take_rust_string(env, bili_player_snapshot((BiliPlayerHandle *)(uintptr_t)handle));
}

JNIEXPORT jint JNICALL JNI_FN(playerBeginSwitch)(JNIEnv *env, jobject thiz, jlong handle, jint targetQn) {
    (void)env; (void)thiz;
    return (jint)bili_player_begin_switch((BiliPlayerHandle *)(uintptr_t)handle, (int32_t)targetQn);
}

JNIEXPORT jint JNICALL JNI_FN(playerLoadSwitchPlayurl)(JNIEnv *env, jobject thiz, jlong handle, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    int32_t rc = bili_player_load_switch_playurl((BiliPlayerHandle *)(uintptr_t)handle, b);
    free(b);
    return (jint)rc;
}

JNIEXPORT jint JNICALL JNI_FN(playerApplySwitch)(JNIEnv *env, jobject thiz, jlong handle) {
    (void)env; (void)thiz;
    return (jint)bili_player_apply_switch((BiliPlayerHandle *)(uintptr_t)handle);
}

JNIEXPORT void JNICALL JNI_FN(playerCancelSwitch)(JNIEnv *env, jobject thiz, jlong handle) {
    (void)env; (void)thiz;
    bili_player_cancel_switch((BiliPlayerHandle *)(uintptr_t)handle);
}

JNIEXPORT jint JNICALL JNI_FN(playerSwitchState)(JNIEnv *env, jobject thiz, jlong handle) {
    (void)env; (void)thiz;
    return (jint)bili_player_switch_state((BiliPlayerHandle *)(uintptr_t)handle);
}

/* Danmaku Handle */
JNIEXPORT jlong JNICALL JNI_FN(danmakuCreate)(JNIEnv *env, jobject thiz) {
    (void)env; (void)thiz;
    return (jlong)(uintptr_t)bili_danmaku_create();
}

JNIEXPORT void JNICALL JNI_FN(danmakuDestroy)(JNIEnv *env, jobject thiz, jlong handle) {
    (void)env; (void)thiz;
    bili_danmaku_destroy((BiliDanmakuHandle *)(uintptr_t)handle);
}

JNIEXPORT jint JNICALL JNI_FN(danmakuReset)(JNIEnv *env, jobject thiz, jlong handle, jlong cid) {
    (void)env; (void)thiz;
    return (jint)bili_danmaku_reset((BiliDanmakuHandle *)(uintptr_t)handle, (int64_t)cid);
}

JNIEXPORT jstring JNICALL JNI_FN(danmakuIngest)(JNIEnv *env, jobject thiz, jlong handle, jint segment, jbyteArray data) {
    (void)thiz;
    if (!data) {
        return take_rust_string(env, bili_danmaku_ingest((BiliDanmakuHandle *)(uintptr_t)handle, (int32_t)segment, NULL, 0));
    }
    jsize len = (*env)->GetArrayLength(env, data);
    jbyte *bytes = (*env)->GetByteArrayElements(env, data, NULL);
    char *out = bili_danmaku_ingest((BiliDanmakuHandle *)(uintptr_t)handle, (int32_t)segment, (const uint8_t *)bytes, (int32_t)len);
    (*env)->ReleaseByteArrayElements(env, data, bytes, JNI_ABORT);
    return take_rust_string(env, out);
}

JNIEXPORT jstring JNICALL JNI_FN(danmakuConfigure)(JNIEnv *env, jobject thiz, jlong handle, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_danmaku_configure((BiliDanmakuHandle *)(uintptr_t)handle, b));
    free(b);
    return res;
}

JNIEXPORT void JNICALL JNI_FN(danmakuSeek)(JNIEnv *env, jobject thiz, jlong handle, jlong timeMs) {
    (void)env; (void)thiz;
    bili_danmaku_seek((BiliDanmakuHandle *)(uintptr_t)handle, (int64_t)timeMs);
}

JNIEXPORT jlong JNICALL JNI_FN(danmakuAdvance)(JNIEnv *env, jobject thiz, jlong handle, jlong timeMs, jdouble width, jdouble height, jdouble baseFont) {
    (void)env; (void)thiz;
    return (jlong)bili_danmaku_advance((BiliDanmakuHandle *)(uintptr_t)handle, (int64_t)timeMs, (double)width, (double)height, (double)baseFont);
}

JNIEXPORT jstring JNICALL JNI_FN(danmakuTick)(JNIEnv *env, jobject thiz, jlong handle, jlong timeMs, jdouble width, jdouble height, jdouble baseFont) {
    (void)thiz;
    return take_rust_string(env, bili_danmaku_tick((BiliDanmakuHandle *)(uintptr_t)handle, (int64_t)timeMs, (double)width, (double)height, (double)baseFont));
}

JNIEXPORT jstring JNICALL JNI_FN(danmakuSnapshot)(JNIEnv *env, jobject thiz, jlong handle) {
    (void)thiz;
    return take_rust_string(env, bili_danmaku_snapshot((BiliDanmakuHandle *)(uintptr_t)handle));
}

/* Login & Dual Account */
JNIEXPORT jstring JNICALL JNI_FN(loginResetForSlot)(JNIEnv *env, jobject thiz, jint slot) {
    (void)thiz;
    return take_rust_string(env, bili_login_reset_for_slot((int32_t)slot));
}

JNIEXPORT jstring JNICALL JNI_FN(apiQrGenerateUrl)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_api_qr_generate_url());
}

JNIEXPORT jstring JNICALL JNI_FN(loginParseGenerate)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_login_parse_generate(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(loginPollUrl)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_login_poll_url());
}

JNIEXPORT jstring JNICALL JNI_FN(loginParsePoll)(JNIEnv *env, jobject thiz, jstring body, jstring setCookie) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    char *c = jstring_to_utf8(env, setCookie);
    jstring res = take_rust_string(env, bili_login_parse_poll(b, c));
    free(b);
    free(c);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(loginRestoreSlot)(JNIEnv *env, jobject thiz, jint slot, jstring credentialJson) {
    (void)thiz;
    char *c = jstring_to_utf8(env, credentialJson);
    jstring res = take_rust_string(env, bili_login_restore_slot((int32_t)slot, c));
    free(c);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(loginLogoutSlot)(JNIEnv *env, jobject thiz, jint slot) {
    (void)thiz;
    return take_rust_string(env, bili_login_logout_slot((int32_t)slot));
}

JNIEXPORT jint JNICALL JNI_FN(sessionLoggedIn)(JNIEnv *env, jobject thiz) {
    (void)env; (void)thiz;
    return (jint)bili_session_logged_in();
}

JNIEXPORT jint JNICALL JNI_FN(sessionHasCsrf)(JNIEnv *env, jobject thiz) {
    (void)env; (void)thiz;
    return (jint)bili_session_has_csrf();
}

JNIEXPORT jstring JNICALL JNI_FN(accountSnapshot)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_account_snapshot());
}

JNIEXPORT jstring JNICALL JNI_FN(accountsSnapshot)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_accounts_snapshot());
}

JNIEXPORT jint JNICALL JNI_FN(accountSetMainSlot)(JNIEnv *env, jobject thiz, jint slot) {
    (void)env; (void)thiz;
    return (jint)bili_account_set_main_slot((int32_t)slot);
}

JNIEXPORT jint JNICALL JNI_FN(accountSetDefaultCommentSlot)(JNIEnv *env, jobject thiz, jint slot) {
    (void)env; (void)thiz;
    return (jint)bili_account_set_default_comment_slot((int32_t)slot);
}

JNIEXPORT jint JNICALL JNI_FN(accountSlotForMid)(JNIEnv *env, jobject thiz, jlong mid) {
    (void)env; (void)thiz;
    return (jint)bili_account_slot_for_mid((int64_t)mid);
}

/* Comments & Emotes */
JNIEXPORT jstring JNICALL JNI_FN(commentListResetWithType)(JNIEnv *env, jobject thiz, jlong oid, jint replyType, jint mode, jlong upperMid) {
    (void)thiz;
    return take_rust_string(env, bili_comment_list_reset_with_type((int64_t)oid, (int32_t)replyType, (int32_t)mode, (int64_t)upperMid));
}

JNIEXPORT jstring JNICALL JNI_FN(commentListUrlFor)(JNIEnv *env, jobject thiz, jlong oid, jint replyType, jint mode) {
    (void)thiz;
    return take_rust_string(env, bili_comment_list_url_for((int64_t)oid, (int32_t)replyType, (int32_t)mode));
}

JNIEXPORT jstring JNICALL JNI_FN(commentListIngestFor)(JNIEnv *env, jobject thiz, jlong oid, jint replyType, jint mode, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_comment_list_ingest_for((int64_t)oid, (int32_t)replyType, (int32_t)mode, b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(commentListSnapshotFor)(JNIEnv *env, jobject thiz, jlong oid, jint replyType, jint mode) {
    (void)thiz;
    return take_rust_string(env, bili_comment_list_snapshot_for((int64_t)oid, (int32_t)replyType, (int32_t)mode));
}

JNIEXPORT jstring JNICALL JNI_FN(commentRepliesResetWithType)(JNIEnv *env, jobject thiz, jlong oid, jint replyType, jlong root, jlong upperMid, jint mode) {
    (void)thiz;
    return take_rust_string(env, bili_comment_replies_reset_with_type((int64_t)oid, (int32_t)replyType, (int64_t)root, (int64_t)upperMid, (int32_t)mode));
}

JNIEXPORT jstring JNICALL JNI_FN(commentRepliesUrlFor)(JNIEnv *env, jobject thiz, jlong oid, jint replyType, jlong root, jint mode) {
    (void)thiz;
    return take_rust_string(env, bili_comment_replies_url_for((int64_t)oid, (int32_t)replyType, (int64_t)root, (int32_t)mode));
}

JNIEXPORT jstring JNICALL JNI_FN(commentRepliesIngestFor)(JNIEnv *env, jobject thiz, jlong oid, jint replyType, jlong root, jint mode, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_comment_replies_ingest_for((int64_t)oid, (int32_t)replyType, (int64_t)root, (int32_t)mode, b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(commentRepliesSnapshotFor)(JNIEnv *env, jobject thiz, jlong oid, jint replyType, jlong root, jint mode) {
    (void)thiz;
    return take_rust_string(env, bili_comment_replies_snapshot_for((int64_t)oid, (int32_t)replyType, (int64_t)root, (int32_t)mode));
}

JNIEXPORT jstring JNICALL JNI_FN(apiEmotePanelUrl)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_api_emote_panel_url());
}

JNIEXPORT jstring JNICALL JNI_FN(apiEmoteDefaultPackagesUrl)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_api_emote_default_packages_url());
}

JNIEXPORT jstring JNICALL JNI_FN(parseEmotePanel)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_emote_panel(b));
    free(b);
    return res;
}

/* CDN, State, Theme Schedule, Diagnostics, Update */
JNIEXPORT jstring JNICALL JNI_FN(cdnOrder)(JNIEnv *env, jobject thiz, jstring urlsJson) {
    (void)thiz;
    char *u = jstring_to_utf8(env, urlsJson);
    jstring res = take_rust_string(env, bili_cdn_order(u));
    free(u);
    return res;
}

JNIEXPORT jint JNICALL JNI_FN(cdnNote)(JNIEnv *env, jobject thiz, jstring url, jint success, jint ttfbMs) {
    (void)thiz;
    char *u = jstring_to_utf8(env, url);
    int32_t rc = bili_cdn_note(u, (int32_t)success, (int32_t)ttfbMs);
    free(u);
    return (jint)rc;
}

JNIEXPORT jint JNICALL JNI_FN(stateThemeDark)(JNIEnv *env, jobject thiz) {
    (void)env; (void)thiz;
    return (jint)bili_state_theme_dark();
}

JNIEXPORT void JNICALL JNI_FN(stateSetThemeDark)(JNIEnv *env, jobject thiz, jint dark) {
    (void)env; (void)thiz;
    bili_state_set_theme_dark((int32_t)dark);
}

JNIEXPORT jint JNICALL JNI_FN(stateDockExpanded)(JNIEnv *env, jobject thiz) {
    (void)env; (void)thiz;
    return (jint)bili_state_dock_expanded();
}

JNIEXPORT void JNICALL JNI_FN(stateSetDockExpanded)(JNIEnv *env, jobject thiz, jint expanded) {
    (void)env; (void)thiz;
    bili_state_set_dock_expanded((int32_t)expanded);
}

JNIEXPORT jstring JNICALL JNI_FN(stateSection)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_state_section());
}

JNIEXPORT jint JNICALL JNI_FN(stateSelectSection)(JNIEnv *env, jobject thiz, jstring section) {
    (void)thiz;
    char *s = jstring_to_utf8(env, section);
    int32_t rc = bili_state_select_section(s);
    free(s);
    return (jint)rc;
}

JNIEXPORT jstring JNICALL JNI_FN(sanitizeDiagnosticLine)(JNIEnv *env, jobject thiz, jstring line) {
    (void)thiz;
    char *l = jstring_to_utf8(env, line);
    jstring res = take_rust_string(env, bili_sanitize_diagnostic_line(l));
    free(l);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(updateCheckParse)(JNIEnv *env, jobject thiz, jstring currentVersion, jstring releaseJson) {
    (void)thiz;
    char *v = jstring_to_utf8(env, currentVersion);
    char *r = jstring_to_utf8(env, releaseJson);
    jstring res = take_rust_string(env, bili_update_check_parse(v, r));
    free(v);
    free(r);
    return res;
}

/* M2 Login & Session Extras */
JNIEXPORT jstring JNICALL JNI_FN(loginSnapshot)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_login_snapshot());
}

JNIEXPORT jstring JNICALL JNI_FN(loginIngestCookie)(JNIEnv *env, jobject thiz, jstring setCookie) {
    (void)thiz;
    char *c = jstring_to_utf8(env, setCookie);
    jstring res = take_rust_string(env, bili_login_ingest_cookie(c));
    free(c);
    return res;
}

JNIEXPORT jint JNICALL JNI_FN(accountMarkSlotExpired)(JNIEnv *env, jobject thiz, jint slot) {
    (void)env; (void)thiz;
    return (jint)bili_account_mark_slot_expired((int32_t)slot);
}

JNIEXPORT jint JNICALL JNI_FN(sessionExpired)(JNIEnv *env, jobject thiz) {
    (void)env; (void)thiz;
    return (jint)bili_session_expired();
}

/* M2 Comment Preview */
JNIEXPORT jstring JNICALL JNI_FN(commentPreviewUrlWithType)(JNIEnv *env, jobject thiz, jlong oid, jint replyType, jlong root) {
    (void)thiz;
    return take_rust_string(env, bili_comment_preview_url_with_type((int64_t)oid, (int32_t)replyType, (int64_t)root));
}

JNIEXPORT jstring JNICALL JNI_FN(commentParsePreview)(JNIEnv *env, jobject thiz, jstring body, jlong upperMid) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_comment_parse_preview(b, (int64_t)upperMid));
    free(b);
    return res;
}

/* M2 Social & Video Interactions */
JNIEXPORT jstring JNICALL JNI_FN(socialResetCounts)(JNIEnv *env, jobject thiz, jstring bvid, jlong aid, jlong mid, jlong likeCount, jlong coinCount, jlong favCount, jlong shareCount) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_social_reset_counts(bv, (int64_t)aid, (int64_t)mid, (int64_t)likeCount, (int64_t)coinCount, (int64_t)favCount, (int64_t)shareCount));
    free(bv);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(socialSnapshotFor)(JNIEnv *env, jobject thiz, jstring bvid) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_social_snapshot_for(bv));
    free(bv);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(socialIngestArchiveFor)(JNIEnv *env, jobject thiz, jstring bvid, jstring body) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_social_ingest_archive_for(bv, b));
    free(bv);
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(socialIngestCoinsFor)(JNIEnv *env, jobject thiz, jstring bvid, jstring body) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_social_ingest_coins_for(bv, b));
    free(bv);
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(socialIngestRelationFor)(JNIEnv *env, jobject thiz, jstring bvid, jstring body) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_social_ingest_relation_for(bv, b));
    free(bv);
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(socialIngestFollowersFor)(JNIEnv *env, jobject thiz, jstring bvid, jstring body) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_social_ingest_followers_for(bv, b));
    free(bv);
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(socialIngestFavouredFor)(JNIEnv *env, jobject thiz, jstring bvid, jstring body) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_social_ingest_favoured_for(bv, b));
    free(bv);
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(socialBeginLikeFor)(JNIEnv *env, jobject thiz, jstring bvid, jint desired) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_social_begin_like_for(bv, (int32_t)desired));
    free(bv);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(socialFinishLikeFor)(JNIEnv *env, jobject thiz, jstring bvid, jint success) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_social_finish_like_for(bv, (int32_t)success));
    free(bv);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(socialBeginFollowFor)(JNIEnv *env, jobject thiz, jstring bvid, jint desired) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_social_begin_follow_for(bv, (int32_t)desired));
    free(bv);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(socialFinishFollowFor)(JNIEnv *env, jobject thiz, jstring bvid, jint success) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_social_finish_follow_for(bv, (int32_t)success));
    free(bv);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(socialBeginFavoriteFor)(JNIEnv *env, jobject thiz, jstring bvid, jint desired) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_social_begin_favorite_for(bv, (int32_t)desired));
    free(bv);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(socialFinishFavoriteFor)(JNIEnv *env, jobject thiz, jstring bvid, jint success) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_social_finish_favorite_for(bv, (int32_t)success));
    free(bv);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(socialBeginCoinFor)(JNIEnv *env, jobject thiz, jstring bvid, jint count) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_social_begin_coin_for(bv, (int32_t)count));
    free(bv);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(socialFinishCoinFor)(JNIEnv *env, jobject thiz, jstring bvid, jint success, jint count) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_social_finish_coin_for(bv, (int32_t)success, (int32_t)count));
    free(bv);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(socialBeginTripleFor)(JNIEnv *env, jobject thiz, jstring bvid) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_social_begin_triple_for(bv));
    free(bv);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(socialFinishTripleFor)(JNIEnv *env, jobject thiz, jstring bvid, jstring body) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_social_finish_triple_for(bv, b));
    free(bv);
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(socialCancelTripleFor)(JNIEnv *env, jobject thiz, jstring bvid) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_social_cancel_triple_for(bv));
    free(bv);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(socialBeginCommentLike)(JNIEnv *env, jobject thiz, jlong rpid, jint desired, jlong count) {
    (void)thiz;
    return take_rust_string(env, bili_social_begin_comment_like((int64_t)rpid, (int32_t)desired, (int64_t)count));
}

JNIEXPORT jstring JNICALL JNI_FN(socialFinishCommentLike)(JNIEnv *env, jobject thiz, jlong rpid, jint success) {
    (void)thiz;
    return take_rust_string(env, bili_social_finish_comment_like((int64_t)rpid, (int32_t)success));
}

JNIEXPORT jstring JNICALL JNI_FN(socialBeginCommentHate)(JNIEnv *env, jobject thiz, jlong rpid, jint desired, jint liked, jlong count) {
    (void)thiz;
    return take_rust_string(env, bili_social_begin_comment_hate((int64_t)rpid, (int32_t)desired, (int32_t)liked, (int64_t)count));
}

JNIEXPORT jstring JNICALL JNI_FN(socialFinishCommentHate)(JNIEnv *env, jobject thiz, jlong rpid, jint success) {
    (void)thiz;
    return take_rust_string(env, bili_social_finish_comment_hate((int64_t)rpid, (int32_t)success));
}

JNIEXPORT jstring JNICALL JNI_FN(socialCommentState)(JNIEnv *env, jobject thiz, jlong rpid) {
    (void)thiz;
    return take_rust_string(env, bili_social_comment_state((int64_t)rpid));
}

JNIEXPORT jstring JNICALL JNI_FN(apiArchiveRelationUrl)(JNIEnv *env, jobject thiz, jstring bvid) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_api_archive_relation_url(bv));
    free(bv);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiArchiveCoinsUrl)(JNIEnv *env, jobject thiz, jstring bvid) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_api_archive_coins_url(bv));
    free(bv);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiRelationUrl)(JNIEnv *env, jobject thiz, jlong mid) {
    (void)thiz;
    return take_rust_string(env, bili_api_relation_url((int64_t)mid));
}

JNIEXPORT jstring JNICALL JNI_FN(apiRelationStatUrl)(JNIEnv *env, jobject thiz, jlong mid) {
    (void)thiz;
    return take_rust_string(env, bili_api_relation_stat_url((int64_t)mid));
}

JNIEXPORT jstring JNICALL JNI_FN(apiFavStateUrl)(JNIEnv *env, jobject thiz, jlong aid) {
    (void)thiz;
    return take_rust_string(env, bili_api_fav_state_url((int64_t)aid));
}

JNIEXPORT jstring JNICALL JNI_FN(apiFavFoldersForUrl)(JNIEnv *env, jobject thiz, jlong mid, jlong aid) {
    (void)thiz;
    return take_rust_string(env, bili_api_fav_folders_for_url((int64_t)mid, (int64_t)aid));
}

JNIEXPORT jstring JNICALL JNI_FN(apiFavIdsUrl)(JNIEnv *env, jobject thiz, jlong aid) {
    (void)thiz;
    return take_rust_string(env, bili_api_fav_ids_url((int64_t)aid));
}

JNIEXPORT jstring JNICALL JNI_FN(apiLikeBody)(JNIEnv *env, jobject thiz, jstring bvid, jint like) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_api_like_body(bv, (int32_t)like));
    free(bv);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiCoinBody)(JNIEnv *env, jobject thiz, jstring bvid, jint multiply) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_api_coin_body(bv, (int32_t)multiply));
    free(bv);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiFavBody)(JNIEnv *env, jobject thiz, jlong aid, jstring addIds, jstring delIds) {
    (void)thiz;
    char *a = jstring_to_utf8(env, addIds);
    char *d = jstring_to_utf8(env, delIds);
    jstring res = take_rust_string(env, bili_api_fav_body((int64_t)aid, a, d));
    free(a);
    free(d);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiFollowBody)(JNIEnv *env, jobject thiz, jlong mid, jint act) {
    (void)thiz;
    return take_rust_string(env, bili_api_follow_body((int64_t)mid, (int32_t)act));
}

JNIEXPORT jstring JNICALL JNI_FN(apiTripleBody)(JNIEnv *env, jobject thiz, jstring bvid) {
    (void)thiz;
    char *bv = jstring_to_utf8(env, bvid);
    jstring res = take_rust_string(env, bili_api_triple_body(bv));
    free(bv);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiCommentLikeBodyWithType)(JNIEnv *env, jobject thiz, jlong oid, jint replyType, jlong rpid, jint like) {
    (void)thiz;
    return take_rust_string(env, bili_api_comment_like_body_with_type((int64_t)oid, (int32_t)replyType, (int64_t)rpid, (int32_t)like));
}

JNIEXPORT jstring JNICALL JNI_FN(apiCommentHateBodyWithType)(JNIEnv *env, jobject thiz, jlong oid, jint replyType, jlong rpid, jint hate) {
    (void)thiz;
    return take_rust_string(env, bili_api_comment_hate_body_with_type((int64_t)oid, (int32_t)replyType, (int64_t)rpid, (int32_t)hate));
}

JNIEXPORT jstring JNICALL JNI_FN(apiCommentReplyBodyForSlot)(JNIEnv *env, jobject thiz, jint slot, jlong oid, jint replyType, jlong root, jlong parent, jstring message) {
    (void)thiz;
    char *m = jstring_to_utf8(env, message);
    jstring res = take_rust_string(env, bili_api_comment_reply_body_for_slot((int32_t)slot, (int64_t)oid, (int32_t)replyType, (int64_t)root, (int64_t)parent, m));
    free(m);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiCommentDeleteBodyForSlot)(JNIEnv *env, jobject thiz, jint slot, jlong oid, jint replyType, jlong rpid) {
    (void)thiz;
    return take_rust_string(env, bili_api_comment_delete_body_for_slot((int32_t)slot, (int64_t)oid, (int32_t)replyType, (int64_t)rpid));
}

JNIEXPORT jstring JNICALL JNI_FN(parseActionResult)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_action_result(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(parseCommentWriteResult)(JNIEnv *env, jobject thiz, jstring body, jint expectRpid) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_comment_write_result(b, (int32_t)expectRpid));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(parseFavFolders)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_fav_folders(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(parseFavIds)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_fav_ids(b));
    free(b);
    return res;
}

/* M2 Personal Content: Dynamics, History, Watch Later, Favorites */
JNIEXPORT jstring JNICALL JNI_FN(contentResetDynamic)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_content_reset_dynamic());
}

JNIEXPORT jstring JNICALL JNI_FN(contentDynamicUrl)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_content_dynamic_url());
}

JNIEXPORT jstring JNICALL JNI_FN(contentIngestDynamic)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_content_ingest_dynamic(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(contentDynamicSnapshot)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_content_dynamic_snapshot());
}

JNIEXPORT jstring JNICALL JNI_FN(apiDynamicDetailUrl)(JNIEnv *env, jobject thiz, jstring dynamicId) {
    (void)thiz;
    char *d = jstring_to_utf8(env, dynamicId);
    jstring res = take_rust_string(env, bili_api_dynamic_detail_url(d));
    free(d);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(contentParseDynamicDetail)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_content_parse_dynamic_detail(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiSpaceDynamicUrl)(JNIEnv *env, jobject thiz, jlong mid, jstring offset) {
    (void)thiz;
    char *o = jstring_to_utf8(env, offset);
    jstring res = take_rust_string(env, bili_api_space_dynamic_url((int64_t)mid, o));
    free(o);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(parseSpaceDynamic)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_space_dynamic(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiArticleDetailUrl)(JNIEnv *env, jobject thiz, jlong cvid) {
    (void)thiz;
    return take_rust_string(env, bili_api_article_detail_url((int64_t)cvid));
}

JNIEXPORT jstring JNICALL JNI_FN(parseArticleDetail)(JNIEnv *env, jobject thiz, jlong cvid, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_parse_article_detail((int64_t)cvid, b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(contentResetHistory)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_content_reset_history());
}

JNIEXPORT jstring JNICALL JNI_FN(contentHistoryUrl)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_content_history_url());
}

JNIEXPORT jstring JNICALL JNI_FN(contentIngestHistory)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_content_ingest_history(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(contentHistorySnapshot)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_content_history_snapshot());
}

JNIEXPORT jstring JNICALL JNI_FN(apiHistoryDeleteBody)(JNIEnv *env, jobject thiz, jstring kid) {
    (void)thiz;
    char *k = jstring_to_utf8(env, kid);
    jstring res = take_rust_string(env, bili_api_history_delete_body(k));
    free(k);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiHistoryClearBody)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_api_history_clear_body());
}

JNIEXPORT jstring JNICALL JNI_FN(contentResetLaterList)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_content_reset_later_list());
}

JNIEXPORT jstring JNICALL JNI_FN(contentLaterUrl)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_content_later_url());
}

JNIEXPORT jstring JNICALL JNI_FN(contentIngestLater)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_content_ingest_later(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(contentLaterSnapshot)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_content_later_snapshot());
}

JNIEXPORT jstring JNICALL JNI_FN(contentRemoveLaterItem)(JNIEnv *env, jobject thiz, jlong aid) {
    (void)thiz;
    return take_rust_string(env, bili_content_remove_later_item((int64_t)aid));
}

JNIEXPORT jstring JNICALL JNI_FN(apiLaterBody)(JNIEnv *env, jobject thiz, jlong aid, jint add) {
    (void)thiz;
    return take_rust_string(env, bili_api_later_body((int64_t)aid, (int32_t)add));
}

JNIEXPORT jstring JNICALL JNI_FN(contentFavFoldersJson)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_content_fav_folders_json(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(contentResetFavContent)(JNIEnv *env, jobject thiz, jlong folder, jstring title) {
    (void)thiz;
    char *t = jstring_to_utf8(env, title);
    jstring res = take_rust_string(env, bili_content_reset_fav_content((int64_t)folder, t));
    free(t);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(contentSelectFavFolder)(JNIEnv *env, jobject thiz, jlong folder, jstring title) {
    (void)thiz;
    char *t = jstring_to_utf8(env, title);
    jstring res = take_rust_string(env, bili_content_select_fav_folder((int64_t)folder, t));
    free(t);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(contentFavCachedSnapshot)(JNIEnv *env, jobject thiz, jlong folder) {
    (void)thiz;
    return take_rust_string(env, bili_content_fav_cached_snapshot((int64_t)folder));
}

JNIEXPORT jstring JNICALL JNI_FN(contentFavUrl)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_content_fav_url());
}

JNIEXPORT jstring JNICALL JNI_FN(contentIngestFav)(JNIEnv *env, jobject thiz, jstring body) {
    (void)thiz;
    char *b = jstring_to_utf8(env, body);
    jstring res = take_rust_string(env, bili_content_ingest_fav(b));
    free(b);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(contentFavSnapshot)(JNIEnv *env, jobject thiz) {
    (void)thiz;
    return take_rust_string(env, bili_content_fav_snapshot());
}

JNIEXPORT jstring JNICALL JNI_FN(contentRemoveFavItem)(JNIEnv *env, jobject thiz, jlong aid) {
    (void)thiz;
    return take_rust_string(env, bili_content_remove_fav_item((int64_t)aid));
}

JNIEXPORT jstring JNICALL JNI_FN(contentRemoveFavItems)(JNIEnv *env, jobject thiz, jstring aidsCsv) {
    (void)thiz;
    char *c = jstring_to_utf8(env, aidsCsv);
    jstring res = take_rust_string(env, bili_content_remove_fav_items(c));
    free(c);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(apiFavBatchDelBody)(JNIEnv *env, jobject thiz, jstring aidsCsv, jlong mediaId) {
    (void)thiz;
    char *c = jstring_to_utf8(env, aidsCsv);
    jstring res = take_rust_string(env, bili_api_fav_batch_del_body(c, (int64_t)mediaId));
    free(c);
    return res;
}

/* M3 NOAA Solar Ephemeris Theme Schedule */
JNIEXPORT jintArray JNICALL JNI_FN(themeComputeSunTimes)(JNIEnv *env, jobject thiz, jint year, jint month, jint day, jdouble latDeg, jdouble lonDeg, jint tzOffsetSec) {
    (void)thiz;
    int32_t sunrise = 0;
    int32_t sunset = 0;
    int32_t rc = bili_theme_compute_sun_times((int32_t)year, (int32_t)month, (int32_t)day, (double)latDeg, (double)lonDeg, (int32_t)tzOffsetSec, &sunrise, &sunset);
    if (rc != 0) return NULL;
    jintArray out = (*env)->NewIntArray(env, 2);
    if (!out) return NULL;
    jint buf[2] = { (jint)sunrise, (jint)sunset };
    (*env)->SetIntArrayRegion(env, out, 0, 2, buf);
    return out;
}

JNIEXPORT jint JNICALL JNI_FN(themeShouldBeDarkForWindow)(JNIEnv *env, jobject thiz, jint nowMin, jint darkStartMin, jint lightStartMin) {
    (void)env; (void)thiz;
    return (jint)bili_theme_should_be_dark_for_window((int32_t)nowMin, (int32_t)darkStartMin, (int32_t)lightStartMin);
}

JNIEXPORT jstring JNICALL JNI_FN(dockSnapDrag)(JNIEnv *env, jobject thiz, jdouble x, jdouble y, jdouble width, jdouble height, jint curPos, jint curAlign) {
    (void)thiz;
    return take_rust_string(env, bili_dock_snap_drag((double)x, (double)y, (double)width, (double)height, (int32_t)curPos, (int32_t)curAlign));
}

JNIEXPORT jstring JNICALL JNI_FN(dockResolveMetrics)(JNIEnv *env, jobject thiz, jdouble widthDp, jdouble heightDp, jint pos, jint align, jint expanded, jint capsule, jint edgeHidden) {
    (void)thiz;
    return take_rust_string(env, bili_dock_resolve_metrics((double)widthDp, (double)heightDp, (int32_t)pos, (int32_t)align, (int32_t)expanded, (int32_t)capsule, (int32_t)edgeHidden));
}

JNIEXPORT jstring JNICALL JNI_FN(routerParseTarget)(JNIEnv *env, jobject thiz, jstring rawTarget) {
    (void)thiz;
    char *t = jstring_to_utf8(env, rawTarget);
    jstring res = take_rust_string(env, bili_router_parse_target(t));
    free(t);
    return res;
}

JNIEXPORT jstring JNICALL JNI_FN(formatThumbUrl)(JNIEnv *env, jobject thiz, jstring rawUrl, jint widthPx, jint heightPx) {
    (void)thiz;
    char *u = jstring_to_utf8(env, rawUrl);
    jstring res = take_rust_string(env, bili_format_thumb_url(u, (uint32_t)(widthPx > 0 ? widthPx : 0), (uint32_t)(heightPx > 0 ? heightPx : 0)));
    free(u);
    return res;
}

JNIEXPORT jboolean JNICALL JNI_FN(blurBitmapInPlace)(JNIEnv *env, jobject thiz, jobject bitmap, jint radius) {
    (void)thiz;
    if (!bitmap || radius <= 0) return JNI_FALSE;
    AndroidBitmapInfo info;
    if (AndroidBitmap_getInfo(env, bitmap, &info) != ANDROID_BITMAP_RESULT_SUCCESS) return JNI_FALSE;
    if (info.format != ANDROID_BITMAP_FORMAT_RGBA_8888 || info.width < 2 || info.height < 2) return JNI_FALSE;
    if (info.stride != info.width * 4) return JNI_FALSE;
    void *pixels = NULL;
    if (AndroidBitmap_lockPixels(env, bitmap, &pixels) != ANDROID_BITMAP_RESULT_SUCCESS || !pixels) return JNI_FALSE;
    int32_t ok = bili_blur_rgba_in_place((uint8_t *)pixels, info.width, info.height, (uint32_t)radius);
    AndroidBitmap_unlockPixels(env, bitmap);
    return ok != 0 ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jboolean JNICALL JNI_FN(progressiveTopBlur)(
    JNIEnv *env,
    jobject thiz,
    jobject srcBitmap,
    jobject dstBitmap,
    jfloat strength
) {
    (void)thiz;
    if (!srcBitmap || !dstBitmap || (*env)->IsSameObject(env, srcBitmap, dstBitmap)) return JNI_FALSE;
    AndroidBitmapInfo srcInfo;
    AndroidBitmapInfo dstInfo;
    if (AndroidBitmap_getInfo(env, srcBitmap, &srcInfo) != ANDROID_BITMAP_RESULT_SUCCESS) return JNI_FALSE;
    if (AndroidBitmap_getInfo(env, dstBitmap, &dstInfo) != ANDROID_BITMAP_RESULT_SUCCESS) return JNI_FALSE;
    if (srcInfo.format != ANDROID_BITMAP_FORMAT_RGBA_8888 ||
        dstInfo.format != ANDROID_BITMAP_FORMAT_RGBA_8888 ||
        srcInfo.width < 4 ||
        srcInfo.height < 4 ||
        dstInfo.width != srcInfo.width ||
        dstInfo.height < 2 ||
        dstInfo.height > srcInfo.height ||
        srcInfo.stride != srcInfo.width * 4 ||
        dstInfo.stride != dstInfo.width * 4) {
        return JNI_FALSE;
    }
    void *srcPixels = NULL;
    void *dstPixels = NULL;
    if (AndroidBitmap_lockPixels(env, srcBitmap, &srcPixels) != ANDROID_BITMAP_RESULT_SUCCESS || !srcPixels) {
        return JNI_FALSE;
    }
    if (AndroidBitmap_lockPixels(env, dstBitmap, &dstPixels) != ANDROID_BITMAP_RESULT_SUCCESS || !dstPixels) {
        AndroidBitmap_unlockPixels(env, srcBitmap);
        return JNI_FALSE;
    }
    int32_t ok = bili_progressive_top_blur(
        (const uint8_t *)srcPixels,
        srcInfo.width,
        srcInfo.height,
        (uint8_t *)dstPixels,
        dstInfo.height,
        (float)strength
    );
    AndroidBitmap_unlockPixels(env, dstBitmap);
    AndroidBitmap_unlockPixels(env, srcBitmap);
    return ok != 0 ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jstring JNICALL JNI_FN(qrEncodeJson)(JNIEnv *env, jobject thiz, jstring text) {
    (void)thiz;
    char *t = jstring_to_utf8(env, text);
    jstring res = take_rust_string(env, bili_qr_encode_json(t));
    free(t);
    return res;
}
