/*
 * BiliNative RS core C ABI.
 *
 * Ownership: every non-null char* returned by this library is allocated by
 * Rust and must be released exactly once with bili_string_free(). Input
 * strings are UTF-8 and remain owned by the caller. Functions are called from
 * the UIKit main thread; the library serializes its own state.
 */
#ifndef BILI_CORE_H
#define BILI_CORE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum BiliFeedSource {
    BiliFeedSourceRecommend = 0,
    BiliFeedSourcePopular = 1,
    BiliFeedSourceSearch = 2
} BiliFeedSource;

const char *bili_core_version(void);
const char *bili_last_error(void);
void bili_string_free(char *pointer);

int32_t bili_ingest_spi(const char *body);
int32_t bili_ingest_nav(const char *body);
int32_t bili_ingest_nav_validated(const char *body);
int32_t bili_ingest_nav_validated_for_slot(int32_t slot, const char *body);
int32_t bili_session_ready(void);
int32_t bili_session_has_visitor(void);
char *bili_session_cookie(void);
char *bili_session_cookie_for_slot(int32_t slot);
char *bili_session_buvid3(void);

char *bili_api_spi_url(void);
char *bili_api_nav_url(void);
char *bili_api_feed_url(int32_t fresh_idx);
char *bili_api_popular_url(int32_t page);
char *bili_api_search_url(const char *keyword, int32_t page);
char *bili_api_search_video_url(const char *keyword, int32_t page, const char *order);
char *bili_api_search_user_url(const char *keyword, int32_t page);
char *bili_api_suggest_url(const char *term);
char *bili_api_hot_search_url(void);
char *bili_api_search_square_url(void);
char *bili_api_search_default_url(void);
char *bili_api_view_url(const char *bvid);
char *bili_api_related_url(const char *bvid);
char *bili_api_video_tags_url(const char *bvid);
char *bili_api_space_card_url(int64_t mid);
char *bili_api_space_acc_info_url(int64_t mid);
char *bili_api_space_videos_url(int64_t mid, int32_t page, const char *order, const char *keyword);
char *bili_api_playurl_url(const char *bvid, int64_t cid, int32_t preferred_qn);
char *bili_api_dash_playurl_url(const char *bvid, int64_t cid, int32_t preferred_qn);
char *bili_api_player_v2_url(int64_t aid, int64_t cid, const char *bvid);
char *bili_api_videoshot_url(int64_t aid, int64_t cid, const char *bvid);
char *bili_api_online_total_url(int64_t aid, int64_t cid, const char *bvid);
/* Public protobuf danmaku segment URL (type 1); the app fetches bytes only. */
char *bili_api_danmaku_segment_url(int64_t cid, int64_t aid, int32_t segment);
char *bili_api_playback_heartbeat_url(void);
char *bili_api_playback_heartbeat_body(int64_t aid, int64_t cid, const char *bvid,
                                       int64_t played_time, int64_t duration,
                                       int32_t completed);

char *bili_parse_feed(const char *body, int32_t source);
char *bili_parse_suggest(const char *body);
char *bili_parse_hot_search(const char *body);
char *bili_parse_search_square(const char *body);
char *bili_parse_search_default(const char *body);
char *bili_parse_view(const char *body);
char *bili_parse_related(const char *body);
char *bili_parse_video_tags(const char *body);
char *bili_parse_user_search(const char *body);
char *bili_parse_space_card(const char *body);
char *bili_parse_space_acc_info(const char *body);
char *bili_parse_space_videos(const char *body);
char *bili_parse_subtitle_tracks(const char *body);
char *bili_parse_subtitle_bcc(const char *body);
char *bili_parse_videoshot(const char *body);
char *bili_parse_online_total(const char *body);

/* Playback business state. Opaque handle; create/destroy on the main thread. */
typedef struct BiliPlayerHandle BiliPlayerHandle;

typedef enum BiliPlayerPhase {
    BiliPlayerPhaseIdle = 0,
    BiliPlayerPhaseLoading = 1,
    BiliPlayerPhaseReady = 2,
    BiliPlayerPhasePlaying = 3,
    BiliPlayerPhasePaused = 4,
    BiliPlayerPhaseBuffering = 5,
    BiliPlayerPhaseFailed = 6,
    BiliPlayerPhaseEnded = 7
} BiliPlayerPhase;

typedef enum BiliPlayerEvent {
    BiliPlayerEventPlay = 0,
    BiliPlayerEventPause = 1,
    BiliPlayerEventBufferStart = 2,
    BiliPlayerEventBufferEnd = 3,
    BiliPlayerEventEnded = 4,
    BiliPlayerEventFailed = 5,
    BiliPlayerEventReset = 6
} BiliPlayerEvent;

typedef enum BiliPlayerError {
    BiliPlayerErrorNone = 0,
    BiliPlayerErrorNetwork = 1,
    BiliPlayerErrorTimeout = 2,
    BiliPlayerErrorForbidden = 3,
    BiliPlayerErrorNotFound = 4,
    BiliPlayerErrorUnavailable = 5,
    BiliPlayerErrorUnsupported = 6,
    BiliPlayerErrorMedia = 7,
    BiliPlayerErrorUnknown = 8
} BiliPlayerError;

BiliPlayerHandle *bili_player_create(void);
void bili_player_destroy(BiliPlayerHandle *player);
int32_t bili_player_set_capabilities(BiliPlayerHandle *player,
                                     int32_t allow_hevc,
                                     int32_t allow_av1,
                                     int32_t max_video_height,
                                     int32_t max_fps,
                                     int32_t native_dash);
int32_t bili_player_begin_load(BiliPlayerHandle *player, int32_t preferred_qn);
int32_t bili_player_load_playurl(BiliPlayerHandle *player, const char *body);
/* Episode list and part switching share the prepared media pipeline. */
int32_t bili_player_set_parts(BiliPlayerHandle *player, int64_t current_cid, const char *parts_json);
int32_t bili_player_begin_part_switch(BiliPlayerHandle *player, int64_t target_cid);
int32_t bili_player_set_speed(BiliPlayerHandle *player, double speed);
int32_t bili_player_event(BiliPlayerHandle *player, int32_t event, int32_t argument);
int32_t bili_player_phase(BiliPlayerHandle *player);
int32_t bili_player_set_dash_index(BiliPlayerHandle *player,
                                   const uint8_t *video_index, int32_t video_length,
                                   const uint8_t *audio_index, int32_t audio_length);
char *bili_player_snapshot(BiliPlayerHandle *player);

/* Quality switching. A switch only becomes ready after the target playurl and
 * (for DASH) both sidx indexes are parsed. Applying it never changes the main
 * phase; UIKit keeps progress and paused/playing intent. */
typedef enum BiliSwitchState {
    BiliSwitchStateNone = 0,
    BiliSwitchStatePreparing = 1,
    BiliSwitchStateReady = 2,
    BiliSwitchStateFailed = 3
} BiliSwitchState;

int32_t bili_player_begin_switch(BiliPlayerHandle *player, int32_t target_qn);
int32_t bili_player_load_switch_playurl(BiliPlayerHandle *player, const char *body);
int32_t bili_player_set_switch_dash_index(BiliPlayerHandle *player,
                                          const uint8_t *video_index, int32_t video_length,
                                          const uint8_t *audio_index, int32_t audio_length);
int32_t bili_player_apply_switch(BiliPlayerHandle *player);
void bili_player_cancel_switch(BiliPlayerHandle *player);
int32_t bili_player_switch_state(BiliPlayerHandle *player);

/* Danmaku: protobuf bytes in, active screen set out. Rendering and touch stay
 * in UIKit; time index, lane choice and density live in Rust. */
typedef struct BiliDanmakuHandle BiliDanmakuHandle;
BiliDanmakuHandle *bili_danmaku_create(void);
void bili_danmaku_destroy(BiliDanmakuHandle *danmaku);
int32_t bili_danmaku_reset(BiliDanmakuHandle *danmaku, int64_t cid);
char *bili_danmaku_ingest(BiliDanmakuHandle *danmaku, int32_t segment,
                          const uint8_t *data, int32_t length);
char *bili_danmaku_configure(BiliDanmakuHandle *danmaku, const char *body);
void bili_danmaku_seek(BiliDanmakuHandle *danmaku, int64_t time_ms);
uint64_t bili_danmaku_advance(BiliDanmakuHandle *danmaku, int64_t time_ms,
                              double width, double height, double base_font);
char *bili_danmaku_tick(BiliDanmakuHandle *danmaku, int64_t time_ms,
                        double width, double height, double base_font);
char *bili_danmaku_snapshot(BiliDanmakuHandle *danmaku);

/* QR login. All snapshots are UTF-8 JSON; credential fields are only present
 * in a confirmed snapshot and must go straight to Keychain, never to logs. */
char *bili_login_reset(void);
char *bili_login_reset_for_slot(int32_t slot);
char *bili_api_qr_generate_url(void);
char *bili_login_parse_generate(const char *body);
char *bili_login_poll_url(void);
char *bili_login_parse_poll(const char *body, const char *set_cookie);
char *bili_login_snapshot(void);
char *bili_login_ingest_cookie(const char *set_cookie);
char *bili_login_restore(const char *credential_json);
char *bili_login_restore_slot(int32_t slot, const char *credential_json);
char *bili_login_logout(void);
char *bili_login_logout_slot(int32_t slot);
int32_t bili_session_logged_in(void);
int32_t bili_session_has_csrf(void);
int32_t bili_session_expired(void);
char *bili_account_snapshot(void);
char *bili_accounts_snapshot(void);
int32_t bili_account_mark_slot_expired(int32_t slot);
int32_t bili_account_set_main_slot(int32_t slot);
int32_t bili_account_set_default_comment_slot(int32_t slot);
int32_t bili_account_slot_for_mid(int64_t mid);

/* Account interactions. Rust owns confirmed/desired/pending state and builds
 * form bodies; UIKit performs NSURLSession and reports success/failure. */
char *bili_social_reset(const char *bvid, int64_t aid, int64_t mid, int64_t like_count);
char *bili_social_reset_counts(const char *bvid, int64_t aid, int64_t mid,
                               int64_t like_count, int64_t coin_count,
                               int64_t favorite_count, int64_t share_count);
char *bili_social_snapshot(void);
char *bili_social_snapshot_for(const char *bvid);
char *bili_social_ingest_archive(const char *body);
char *bili_social_ingest_archive_for(const char *bvid, const char *body);
char *bili_social_ingest_coins(const char *body);
char *bili_social_ingest_coins_for(const char *bvid, const char *body);
char *bili_social_ingest_relation(const char *body);
char *bili_social_ingest_relation_for(const char *bvid, const char *body);
char *bili_social_ingest_followers(const char *body);
char *bili_social_ingest_followers_for(const char *bvid, const char *body);
char *bili_social_ingest_favoured(const char *body);
char *bili_social_ingest_favoured_for(const char *bvid, const char *body);
char *bili_social_begin_like(int32_t desired);
char *bili_social_begin_like_for(const char *bvid, int32_t desired);
char *bili_social_finish_like(int32_t success);
char *bili_social_finish_like_for(const char *bvid, int32_t success);
char *bili_social_begin_follow(int32_t desired);
char *bili_social_begin_follow_for(const char *bvid, int32_t desired);
char *bili_social_finish_follow(int32_t success);
char *bili_social_finish_follow_for(const char *bvid, int32_t success);
char *bili_social_begin_favorite(int32_t desired);
char *bili_social_begin_favorite_for(const char *bvid, int32_t desired);
char *bili_social_finish_favorite(int32_t success);
char *bili_social_finish_favorite_for(const char *bvid, int32_t success);
char *bili_social_begin_coin(int32_t count);
char *bili_social_begin_coin_for(const char *bvid, int32_t count);
char *bili_social_finish_coin(int32_t success, int32_t count);
char *bili_social_finish_coin_for(const char *bvid, int32_t success, int32_t count);
char *bili_social_begin_comment_like(int64_t rpid, int32_t desired, int64_t count);
char *bili_social_finish_comment_like(int64_t rpid, int32_t success);
char *bili_social_begin_comment_hate(int64_t rpid, int32_t desired, int32_t liked, int64_t count);
char *bili_social_finish_comment_hate(int64_t rpid, int32_t success);
char *bili_social_comment_state(int64_t rpid);
char *bili_api_archive_relation_url(const char *bvid);
char *bili_api_archive_coins_url(const char *bvid);
char *bili_api_relation_url(int64_t mid);
char *bili_api_relation_stat_url(int64_t mid);
char *bili_api_fav_state_url(int64_t aid);
char *bili_api_fav_folders_url(int64_t mid);
char *bili_api_fav_ids_url(int64_t aid);
char *bili_api_like_body(const char *bvid, int32_t like);
char *bili_api_coin_body(const char *bvid, int32_t multiply);
char *bili_api_fav_body(int64_t aid, const char *add, const char *del);
char *bili_api_follow_body(int64_t mid, int32_t act);
char *bili_api_comment_like_body(int64_t oid, int64_t rpid, int32_t like);
char *bili_api_comment_like_body_with_type(int64_t oid, int32_t reply_type, int64_t rpid, int32_t like);
char *bili_api_comment_hate_body_with_type(int64_t oid, int32_t reply_type, int64_t rpid, int32_t hate);
char *bili_api_comment_reply_body(int64_t oid, int64_t root, int64_t parent, const char *message);
char *bili_api_comment_reply_body_with_type(int64_t oid, int32_t reply_type, int64_t root, int64_t parent, const char *message);
char *bili_api_comment_reply_body_for_slot(int32_t slot, int64_t oid, int32_t reply_type, int64_t root, int64_t parent, const char *message);
char *bili_api_comment_delete_body_for_slot(int32_t slot, int64_t oid, int32_t reply_type, int64_t rpid);
char *bili_social_begin_triple(void);
char *bili_social_begin_triple_for(const char *bvid);
char *bili_social_finish_triple(const char *body);
char *bili_social_finish_triple_for(const char *bvid, const char *body);
char *bili_social_cancel_triple(void);
char *bili_social_cancel_triple_for(const char *bvid);
char *bili_api_triple_body(const char *bvid);
char *bili_api_history_delete_body(const char *kid);
char *bili_api_history_clear_body(void);
char *bili_parse_action_result(const char *body);
char *bili_parse_comment_reply(const char *body);
char *bili_parse_comment_write_result(const char *body, int32_t expect_rpid);
char *bili_parse_fav_folders(const char *body);
char *bili_parse_fav_ids(const char *body);


/* Personal content: dynamics, server watch history, watch later and favourite
 * folders. Pagination cursors live in Rust; snapshots are UTF-8 JSON. */
char *bili_content_reset_dynamic(void);
char *bili_content_dynamic_url(void);
char *bili_content_ingest_dynamic(const char *body);
char *bili_content_dynamic_snapshot(void);
char *bili_api_dynamic_detail_url(const char *dynamic_id);
char *bili_content_parse_dynamic_detail(const char *body);
char *bili_api_space_dynamic_url(int64_t mid, const char *offset);
char *bili_parse_space_dynamic(const char *body);
char *bili_api_article_detail_url(int64_t cvid);
char *bili_parse_article_detail(int64_t cvid, const char *body);
char *bili_content_reset_history(void);
char *bili_content_history_url(void);
char *bili_content_ingest_history(const char *body);
char *bili_content_history_snapshot(void);
char *bili_content_reset_later_list(void);
char *bili_content_later_url(void);
char *bili_content_ingest_later(const char *body);
char *bili_content_later_snapshot(void);
char *bili_api_later_body(int64_t aid, int32_t add);
char *bili_content_reset_later_action(int64_t aid);
char *bili_content_begin_later(int64_t aid, int32_t desired);
char *bili_content_finish_later(int32_t success);
char *bili_content_later_action_snapshot(void);
char *bili_content_remove_later_item(int64_t aid);
char *bili_api_fav_folders_for_url(int64_t mid, int64_t aid);
char *bili_content_fav_folders_json(const char *body);
char *bili_content_reset_fav_content(int64_t folder, const char *title);
char *bili_content_select_fav_folder(int64_t folder, const char *title);
char *bili_content_fav_cached_snapshot(int64_t folder);
char *bili_content_fav_url(void);
char *bili_content_ingest_fav(const char *body);
char *bili_content_fav_snapshot(void);
char *bili_content_remove_fav_item(int64_t aid);
char *bili_content_remove_fav_items(const char *aids_csv);
char *bili_api_fav_batch_del_body(const char *aids_csv, int64_t media_id);

/* CDN health is process-local and only orders URLs returned by Bilibili. */
char *bili_cdn_order(const char *urls_json);
int32_t bili_cdn_note(const char *url, int32_t success, int32_t ttfb_ms);
char *bili_cdn_snapshot(void);

/* Ordered first-frame timing model. */
void bili_startup_reset(void);
int32_t bili_startup_mark(const char *name);
char *bili_startup_snapshot(void);

/* Comments: Rust owns pagination, dedupe, preview selection and emoji
 * metadata. Every snapshot is UTF-8 JSON. */
char *bili_comment_list_reset(int64_t oid, int32_t mode, int64_t upper_mid);
char *bili_comment_list_reset_with_type(int64_t oid, int32_t reply_type, int32_t mode, int64_t upper_mid);
char *bili_comment_list_url(void);
char *bili_comment_list_url_for(int64_t oid, int32_t reply_type, int32_t mode);
char *bili_comment_list_ingest(const char *body);
char *bili_comment_list_ingest_for(int64_t oid, int32_t reply_type, int32_t mode, const char *body);
char *bili_comment_list_snapshot(void);
char *bili_comment_list_snapshot_for(int64_t oid, int32_t reply_type, int32_t mode);
char *bili_comment_preview_url(int64_t oid, int64_t root);
char *bili_comment_preview_url_with_type(int64_t oid, int32_t reply_type, int64_t root);
char *bili_comment_parse_preview(const char *body, int64_t upper_mid);
char *bili_comment_replies_reset(int64_t oid, int64_t root, int64_t upper_mid, int32_t mode);
char *bili_comment_replies_reset_with_type(int64_t oid, int32_t reply_type, int64_t root, int64_t upper_mid, int32_t mode);
char *bili_comment_replies_url(void);
char *bili_comment_replies_url_for(int64_t oid, int32_t reply_type, int64_t root, int32_t mode);
char *bili_comment_replies_ingest(const char *body);
char *bili_comment_replies_ingest_for(int64_t oid, int32_t reply_type, int64_t root, int32_t mode, const char *body);
char *bili_comment_replies_snapshot(void);
char *bili_comment_replies_snapshot_for(int64_t oid, int32_t reply_type, int64_t root, int32_t mode);
char *bili_api_emote_panel_url(void);
char *bili_api_emote_default_packages_url(void);
char *bili_parse_emote_panel(const char *body);

int32_t bili_state_theme_dark(void);
void bili_state_set_theme_dark(int32_t dark);
int32_t bili_state_dock_expanded(void);
void bili_state_set_dock_expanded(int32_t expanded);
char *bili_state_section(void);
int32_t bili_state_select_section(const char *section);

/* Theme scheduling (NOAA solar ephemeris + dark/light window evaluation). */
int32_t bili_theme_compute_sun_times(int32_t year, int32_t month, int32_t day,
                                     double lat_deg, double lon_deg, int32_t tz_offset_sec,
                                     int32_t *out_sunrise_min, int32_t *out_sunset_min);
int32_t bili_theme_should_be_dark_for_window(int32_t now_min,
                                             int32_t dark_start_min,
                                             int32_t light_start_min);

/* Diagnostic log line redaction; release non-null result with bili_string_free(). */
char *bili_sanitize_diagnostic_line(const char *line);

/* Parses a GitHub Releases `/releases/latest` JSON payload against `current_version`
   and returns normalized update metadata JSON, or NULL on error; release with bili_string_free(). */
char *bili_update_check_parse(const char *current_version, const char *release_json);

/* Cross-platform Dock 4-edge 12-slot snap & geometry metrics. */
char *bili_dock_snap_drag(double x, double y, double width, double height, int32_t cur_pos, int32_t cur_align);
char *bili_dock_resolve_metrics(double width_dp, double height_dp, int32_t pos, int32_t align,
                                int32_t expanded, int32_t capsule, int32_t edge_hidden);

/* Cross-platform in-app link target parser & Bili CDN thumbnail URL builder. */
char *bili_router_parse_target(const char *raw_target);
char *bili_format_thumb_url(const char *raw_url, uint32_t width_px, uint32_t height_px);

/* In-place 3-pass fast RGBA blur for Android API < 31 / software backdrop buffers. Returns 1 on success. */
int32_t bili_blur_rgba_in_place(uint8_t *pixels, uint32_t width, uint32_t height, uint32_t radius);

/* Single-pass fused progressive top-edge blur (opaque src [width x cap_h] -> premultiplied dst [width x zone_h]). Returns 1 on success. */
int32_t bili_progressive_top_blur(const uint8_t *src_pixels, uint32_t width, uint32_t cap_height,
                                  uint8_t *dst_pixels, uint32_t zone_height, float strength);

/* Encodes UTF-8 string into QR matrix JSON {"size": N, "modules": "0101..."}; release with bili_string_free(). */
char *bili_qr_encode_json(const char *text);

#ifdef __cplusplus
}
#endif

#endif /* BILI_CORE_H */
