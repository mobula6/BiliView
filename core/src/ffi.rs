//! Narrow C ABI for the Objective-C UIKit layer.
//!
//! Strings crossing into the app are UTF-8 and owned by Rust. The caller must
//! release every non-null `char *` with `bili_string_free`. Returned JSON is
//! small and versioned; the app decodes it once into view models.

use std::cell::RefCell;
use std::ffi::{CStr, CString};
use std::os::raw::{c_char, c_int};

use crate::danmaku;
use crate::dash::CodecCaps;
use crate::player::Player;
use crate::{
    blur, cdn, comment, content, diagnostics, dock, login, model, router, social, startup, state,
    theme_schedule, update,
};

thread_local! {
    static LAST_ERROR: RefCell<CString> = RefCell::new(CString::default());
}

fn set_error(message: &str) {
    if let Ok(text) = CString::new(message.replace('\0', " ")) {
        LAST_ERROR.with(|slot| *slot.borrow_mut() = text);
    }
}

fn string_arg(pointer: *const c_char, name: &str) -> Result<String, String> {
    if pointer.is_null() {
        return Err(format!("{}为空", name));
    }
    let value = unsafe { CStr::from_ptr(pointer) };
    value
        .to_str()
        .map(|text| text.to_string())
        .map_err(|_| format!("{}不是有效文本", name))
}

fn optional_string_arg(pointer: *const c_char) -> String {
    if pointer.is_null() {
        return String::new();
    }
    unsafe { CStr::from_ptr(pointer) }.to_str().unwrap_or("").to_string()
}

fn return_string(value: String) -> *mut c_char {
    match CString::new(value) {
        Ok(text) => text.into_raw(),
        Err(_) => {
            set_error("内部文本包含非法字符");
            std::ptr::null_mut()
        }
    }
}

fn result_string(result: Result<String, String>) -> *mut c_char {
    match result {
        Ok(value) => return_string(value),
        Err(message) => {
            set_error(&message);
            std::ptr::null_mut()
        }
    }
}

fn result_status(result: Result<(), String>) -> c_int {
    match result {
        Ok(()) => 0,
        Err(message) => {
            set_error(&message);
            -1
        }
    }
}

/// Core semantic version compiled from `Cargo.toml`, e.g. "0.9.3".
#[no_mangle]
pub extern "C" fn bili_core_version() -> *const c_char {
    static VERSION: &[u8] = concat!(env!("CARGO_PKG_VERSION"), "\0").as_bytes();
    VERSION.as_ptr() as *const c_char
}

#[no_mangle]
pub extern "C" fn bili_last_error() -> *const c_char {
    // The pointer is valid until the next FFI error on this thread. UIKit reads
    // it immediately after a failed call.
    LAST_ERROR.with(|slot| slot.borrow().as_ptr())
}

/// Release a string returned by this library. Null is accepted.
#[no_mangle]
pub extern "C" fn bili_string_free(pointer: *mut c_char) {
    if pointer.is_null() {
        return;
    }
    unsafe {
        drop(CString::from_raw(pointer));
    }
}

#[no_mangle]
pub extern "C" fn bili_ingest_spi(body: *const c_char) -> c_int {
    let result = string_arg(body, "访客数据").and_then(|text| state::ingest_spi(&text));
    result_status(result)
}

#[no_mangle]
pub extern "C" fn bili_ingest_nav(body: *const c_char) -> c_int {
    let result = string_arg(body, "账号数据").and_then(|text| state::ingest_nav(&text));
    result_status(result)
}

#[no_mangle]
pub extern "C" fn bili_ingest_nav_validated(body: *const c_char) -> c_int {
    let result = string_arg(body, "账号数据").and_then(|text| state::ingest_nav_validated(&text));
    result_status(result)
}

#[no_mangle]
pub extern "C" fn bili_ingest_nav_validated_for_slot(slot: c_int, body: *const c_char) -> c_int {
    let result = explicit_slot(slot).and_then(|idx| {
        string_arg(body, "账号数据").and_then(|text| state::ingest_nav_validated_for_slot(idx, &text))
    });
    result_status(result)
}

fn explicit_slot(slot: c_int) -> Result<usize, String> {
    if slot < 0 {
        return Err("账号槽位无效".to_string());
    }
    state::validate_slot(slot as usize)
}

#[no_mangle]
pub extern "C" fn bili_session_ready() -> c_int {
    if state::session_ready() {
        1
    } else {
        0
    }
}

#[no_mangle]
pub extern "C" fn bili_session_has_visitor() -> c_int {
    if state::has_visitor() {
        1
    } else {
        0
    }
}

#[no_mangle]
pub extern "C" fn bili_session_cookie() -> *mut c_char {
    return_string(state::cookie_header())
}

#[no_mangle]
pub extern "C" fn bili_session_cookie_for_slot(slot: c_int) -> *mut c_char {
    let result = state::normalize_slot(slot).map(state::cookie_header_for_slot);
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_session_buvid3() -> *mut c_char {
    return_string(state::buvid3())
}

#[no_mangle]
pub extern "C" fn bili_api_spi_url() -> *mut c_char {
    return_string(state::spi_url())
}

#[no_mangle]
pub extern "C" fn bili_api_nav_url() -> *mut c_char {
    return_string(state::nav_url())
}

#[no_mangle]
pub extern "C" fn bili_api_feed_url(fresh_idx: c_int) -> *mut c_char {
    result_string(state::feed_url(fresh_idx))
}

#[no_mangle]
pub extern "C" fn bili_api_popular_url(page: c_int) -> *mut c_char {
    result_string(state::popular_url(page))
}

#[no_mangle]
pub extern "C" fn bili_api_search_url(keyword: *const c_char, page: c_int) -> *mut c_char {
    let result = string_arg(keyword, "搜索词").and_then(|text| state::search_url(&text, page));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_api_search_video_url(
    keyword: *const c_char,
    page: c_int,
    order: *const c_char,
) -> *mut c_char {
    let ord = if order.is_null() {
        Ok(String::new())
    } else {
        string_arg(order, "排序")
    };
    let result = string_arg(keyword, "搜索词").and_then(|kw| {
        ord.and_then(|o| state::search_video_url(&kw, page, &o))
    });
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_api_search_user_url(keyword: *const c_char, page: c_int) -> *mut c_char {
    let result = string_arg(keyword, "搜索词").and_then(|text| state::search_user_url(&text, page));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_api_related_url(bvid: *const c_char) -> *mut c_char {
    let result = string_arg(bvid, "视频编号").and_then(|text| state::related_url(&text));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_api_video_tags_url(bvid: *const c_char) -> *mut c_char {
    let result = string_arg(bvid, "视频编号").and_then(|text| state::video_tags_url(&text));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_api_space_card_url(mid: i64) -> *mut c_char {
    result_string(state::space_card_url(mid))
}

#[no_mangle]
pub extern "C" fn bili_api_space_acc_info_url(mid: i64) -> *mut c_char {
    result_string(state::space_acc_info_url(mid))
}

#[no_mangle]
pub extern "C" fn bili_api_space_videos_url(
    mid: i64,
    page: c_int,
    order: *const c_char,
    keyword: *const c_char,
) -> *mut c_char {
    let ord = if order.is_null() {
        Ok(String::new())
    } else {
        string_arg(order, "排序")
    };
    let kw = if keyword.is_null() {
        Ok(String::new())
    } else {
        string_arg(keyword, "关键词")
    };
    let result = ord.and_then(|o| kw.and_then(|k| state::space_videos_url(mid, page, &o, &k)));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_api_player_v2_url(
    aid: i64,
    cid: i64,
    bvid: *const c_char,
) -> *mut c_char {
    let bv = if bvid.is_null() {
        Ok(String::new())
    } else {
        string_arg(bvid, "视频编号")
    };
    result_string(bv.and_then(|text| state::player_v2_url(aid, cid, &text)))
}

#[no_mangle]
pub extern "C" fn bili_api_videoshot_url(
    aid: i64,
    cid: i64,
    bvid: *const c_char,
) -> *mut c_char {
    let bv = if bvid.is_null() {
        Ok(String::new())
    } else {
        string_arg(bvid, "视频编号")
    };
    result_string(bv.and_then(|text| state::videoshot_url(aid, cid, &text)))
}

#[no_mangle]
pub extern "C" fn bili_api_online_total_url(
    aid: i64,
    cid: i64,
    bvid: *const c_char,
) -> *mut c_char {
    let bv = if bvid.is_null() {
        Ok(String::new())
    } else {
        string_arg(bvid, "视频编号")
    };
    result_string(bv.and_then(|text| state::online_total_url(aid, cid, &text)))
}

#[no_mangle]
pub extern "C" fn bili_api_suggest_url(term: *const c_char) -> *mut c_char {
    match string_arg(term, "搜索词") {
        Ok(text) => return_string(state::suggest_url(&text)),
        Err(message) => {
            set_error(&message);
            std::ptr::null_mut()
        }
    }
}

#[no_mangle]
pub extern "C" fn bili_api_view_url(bvid: *const c_char) -> *mut c_char {
    let result = string_arg(bvid, "视频编号").and_then(|text| state::view_url(&text));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_parse_feed(body: *const c_char, source: c_int) -> *mut c_char {
    if !(0..=2).contains(&source) {
        set_error("未知视频列表");
        return std::ptr::null_mut();
    }
    let result = string_arg(body, "视频数据").and_then(|text| model::parse_feed(&text, source));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_parse_suggest(body: *const c_char) -> *mut c_char {
    let result = string_arg(body, "搜索建议").and_then(|text| model::parse_suggest(&text));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_api_search_square_url() -> *mut c_char {
    return_string(state::search_square_url())
}

#[no_mangle]
pub extern "C" fn bili_api_search_default_url() -> *mut c_char {
    return_string(state::search_default_url())
}

#[no_mangle]
pub extern "C" fn bili_api_hot_search_url() -> *mut c_char {
    return_string(state::hot_search_url())
}

#[no_mangle]
pub extern "C" fn bili_parse_search_square(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "搜索广场").and_then(|text| model::parse_search_square(&text)))
}

#[no_mangle]
pub extern "C" fn bili_parse_search_default(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "默认搜索").and_then(|text| model::parse_search_default(&text)))
}

#[no_mangle]
pub extern "C" fn bili_parse_hot_search(body: *const c_char) -> *mut c_char {
    let result = string_arg(body, "热搜数据").and_then(|text| model::parse_hot_search(&text));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_parse_view(body: *const c_char) -> *mut c_char {
    let result = string_arg(body, "视频详情").and_then(|text| model::parse_view(&text));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_parse_related(body: *const c_char) -> *mut c_char {
    let result = string_arg(body, "相关视频").and_then(|text| model::parse_related(&text));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_parse_video_tags(body: *const c_char) -> *mut c_char {
    let result = string_arg(body, "视频标签").and_then(|text| model::parse_video_tags(&text));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_parse_user_search(body: *const c_char) -> *mut c_char {
    let result = string_arg(body, "用户搜索").and_then(|text| model::parse_user_search(&text));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_parse_space_card(body: *const c_char) -> *mut c_char {
    let result = string_arg(body, "UP主信息").and_then(|text| model::parse_space_card(&text));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_parse_space_acc_info(body: *const c_char) -> *mut c_char {
    let result = string_arg(body, "UP主扩展信息").and_then(|text| model::parse_space_acc_info(&text));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_parse_space_videos(body: *const c_char) -> *mut c_char {
    let result = string_arg(body, "投稿列表").and_then(|text| model::parse_space_videos(&text));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_parse_subtitle_tracks(body: *const c_char) -> *mut c_char {
    let result = string_arg(body, "字幕信息")
        .and_then(|text| crate::player::parse_subtitle_tracks(&text));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_parse_online_total(body: *const c_char) -> *mut c_char {
    let result = string_arg(body, "在线人数").and_then(|text| model::parse_online_total(&text));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_parse_subtitle_bcc(body: *const c_char) -> *mut c_char {
    let result = string_arg(body, "字幕内容")
        .and_then(|text| crate::player::parse_subtitle_bcc(&text));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_parse_videoshot(body: *const c_char) -> *mut c_char {
    let result = string_arg(body, "缩略图数据")
        .and_then(|text| crate::player::parse_videoshot(&text));
    result_string(result)
}

/// Opaque Rust-owned player business state.
#[repr(C)]
pub struct BiliPlayerHandle {
    inner: Player,
}

fn player_mut(pointer: *mut BiliPlayerHandle) -> Option<&'static mut BiliPlayerHandle> {
    if pointer.is_null() {
        set_error("播放器句柄为空");
        return None;
    }
    Some(unsafe { &mut *pointer })
}

#[no_mangle]
pub extern "C" fn bili_api_playurl_url(
    bvid: *const c_char,
    cid: i64,
    preferred_qn: c_int,
) -> *mut c_char {
    let result =
        string_arg(bvid, "视频编号").and_then(|text| state::playurl_url(&text, cid, preferred_qn));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_api_danmaku_segment_url(cid: i64, aid: i64, segment: i32) -> *mut c_char {
    result_string(state::danmaku_segment_url(cid, aid, segment))
}

#[no_mangle]
pub extern "C" fn bili_api_playback_heartbeat_url() -> *mut c_char {
    return_string(state::playback_heartbeat_url())
}

#[no_mangle]
pub extern "C" fn bili_api_playback_heartbeat_body(
    aid: i64,
    cid: i64,
    bvid: *const c_char,
    played_time: i64,
    duration: i64,
    completed: c_int,
) -> *mut c_char {
    let result = string_arg(bvid, "视频编号").and_then(|text| {
        state::playback_heartbeat_body(aid, cid, &text, played_time, duration, completed != 0)
    });
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_api_dash_playurl_url(
    bvid: *const c_char,
    cid: i64,
    preferred_qn: c_int,
) -> *mut c_char {
    let result = string_arg(bvid, "视频编号")
        .and_then(|text| state::dash_playurl_url(&text, cid, preferred_qn));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_player_create() -> *mut BiliPlayerHandle {
    Box::into_raw(Box::new(BiliPlayerHandle {
        inner: Player::new(),
    }))
}

#[no_mangle]
pub extern "C" fn bili_player_destroy(pointer: *mut BiliPlayerHandle) {
    if pointer.is_null() {
        return;
    }
    unsafe {
        drop(Box::from_raw(pointer));
    }
}

#[no_mangle]
pub extern "C" fn bili_player_begin_load(
    pointer: *mut BiliPlayerHandle,
    preferred_qn: c_int,
) -> c_int {
    let Some(handle) = player_mut(pointer) else {
        return -1;
    };
    result_status(handle.inner.begin_load(preferred_qn))
}

#[no_mangle]
pub extern "C" fn bili_player_set_capabilities(
    pointer: *mut BiliPlayerHandle,
    allow_hevc: c_int,
    allow_av1: c_int,
    max_video_height: c_int,
    max_fps: c_int,
    native_dash: c_int,
) -> c_int {
    let Some(handle) = player_mut(pointer) else {
        return -1;
    };
    handle.inner.set_capabilities(
        CodecCaps {
            allow_hevc: allow_hevc != 0,
            allow_av1: allow_av1 != 0,
            max_height: max_video_height.max(0),
            max_fps: max_fps.max(0),
        },
        native_dash != 0,
    );
    0
}

#[no_mangle]
pub extern "C" fn bili_player_set_parts(
    pointer: *mut BiliPlayerHandle,
    cid: i64,
    parts_json: *const c_char,
) -> c_int {
    let Some(handle) = player_mut(pointer) else {
        return -1;
    };
    let result = string_arg(parts_json, "分P数据")
        .and_then(|text| handle.inner.set_parts(cid, &text));
    result_status(result)
}

#[no_mangle]
pub extern "C" fn bili_player_begin_part_switch(
    pointer: *mut BiliPlayerHandle,
    target_cid: i64,
) -> c_int {
    let Some(handle) = player_mut(pointer) else {
        return -1;
    };
    result_status(handle.inner.begin_part_switch(target_cid))
}

#[no_mangle]
pub extern "C" fn bili_player_set_speed(pointer: *mut BiliPlayerHandle, speed: f64) -> c_int {
    let Some(handle) = player_mut(pointer) else {
        return -1;
    };
    result_status(handle.inner.set_speed(speed))
}

#[no_mangle]
pub extern "C" fn bili_player_load_playurl(
    pointer: *mut BiliPlayerHandle,
    body: *const c_char,
) -> c_int {
    let Some(handle) = player_mut(pointer) else {
        return -1;
    };
    let result = string_arg(body, "播放数据").and_then(|text| handle.inner.load_playurl(&text));
    result_status(result)
}

#[no_mangle]
pub extern "C" fn bili_player_event(
    pointer: *mut BiliPlayerHandle,
    event: c_int,
    argument: c_int,
) -> c_int {
    let Some(handle) = player_mut(pointer) else {
        return -1;
    };
    result_status(handle.inner.event(event, argument))
}

#[no_mangle]
pub extern "C" fn bili_player_phase(pointer: *mut BiliPlayerHandle) -> c_int {
    let Some(handle) = player_mut(pointer) else {
        return -1;
    };
    handle.inner.phase()
}

fn bytes_arg<'a>(pointer: *const u8, length: i32, name: &str) -> Result<&'a [u8], String> {
    if length < 0 {
        return Err(format!("{}长度无效", name));
    }
    if length == 0 {
        return Ok(&[]);
    }
    if pointer.is_null() {
        return Err(format!("{}为空", name));
    }
    Ok(unsafe { std::slice::from_raw_parts(pointer, length as usize) })
}

#[no_mangle]
pub extern "C" fn bili_player_set_dash_index(
    pointer: *mut BiliPlayerHandle,
    video_index: *const u8,
    video_length: i32,
    audio_index: *const u8,
    audio_length: i32,
) -> c_int {
    let Some(handle) = player_mut(pointer) else {
        return -1;
    };
    let result = bytes_arg(video_index, video_length, "视频索引")
        .and_then(|video| {
            bytes_arg(audio_index, audio_length, "音频索引")
                .map(|audio| (video, audio))
        })
        .and_then(|(video, audio)| handle.inner.set_dash_index(video, audio));
    result_status(result)
}

#[no_mangle]
pub extern "C" fn bili_player_snapshot(pointer: *mut BiliPlayerHandle) -> *mut c_char {
    let Some(handle) = player_mut(pointer) else {
        return std::ptr::null_mut();
    };
    return_string(handle.inner.snapshot_json())
}

#[no_mangle]
pub extern "C" fn bili_player_begin_switch(
    pointer: *mut BiliPlayerHandle,
    target_qn: c_int,
) -> c_int {
    let Some(handle) = player_mut(pointer) else {
        return -1;
    };
    result_status(handle.inner.begin_switch(target_qn))
}

#[no_mangle]
pub extern "C" fn bili_player_load_switch_playurl(
    pointer: *mut BiliPlayerHandle,
    body: *const c_char,
) -> c_int {
    let Some(handle) = player_mut(pointer) else {
        return -1;
    };
    let result =
        string_arg(body, "播放数据").and_then(|text| handle.inner.load_switch_playurl(&text));
    result_status(result)
}

#[no_mangle]
pub extern "C" fn bili_player_set_switch_dash_index(
    pointer: *mut BiliPlayerHandle,
    video_index: *const u8,
    video_length: i32,
    audio_index: *const u8,
    audio_length: i32,
) -> c_int {
    let Some(handle) = player_mut(pointer) else {
        return -1;
    };
    let result = bytes_arg(video_index, video_length, "视频索引")
        .and_then(|video| {
            bytes_arg(audio_index, audio_length, "音频索引")
                .map(|audio| (video, audio))
        })
        .and_then(|(video, audio)| handle.inner.set_switch_dash_index(video, audio));
    result_status(result)
}

#[no_mangle]
pub extern "C" fn bili_player_apply_switch(pointer: *mut BiliPlayerHandle) -> c_int {
    let Some(handle) = player_mut(pointer) else {
        return -1;
    };
    result_status(handle.inner.apply_switch())
}

#[no_mangle]
pub extern "C" fn bili_player_cancel_switch(pointer: *mut BiliPlayerHandle) {
    if let Some(handle) = player_mut(pointer) {
        handle.inner.cancel_switch();
    }
}

#[no_mangle]
pub extern "C" fn bili_player_switch_state(pointer: *mut BiliPlayerHandle) -> c_int {
    let Some(handle) = player_mut(pointer) else {
        return -1;
    };
    handle.inner.switch_state()
}

/// Opaque danmaku engine: protobuf segments, timeline and lane scheduling.
#[repr(C)]
pub struct BiliDanmakuHandle {
    inner: danmaku::Engine,
}

fn danmaku_mut(pointer: *mut BiliDanmakuHandle) -> Option<&'static mut BiliDanmakuHandle> {
    if pointer.is_null() {
        set_error("弹幕句柄为空");
        return None;
    }
    Some(unsafe { &mut *pointer })
}

#[no_mangle]
pub extern "C" fn bili_danmaku_create() -> *mut BiliDanmakuHandle {
    Box::into_raw(Box::new(BiliDanmakuHandle {
        inner: danmaku::Engine::new(),
    }))
}

#[no_mangle]
pub extern "C" fn bili_danmaku_destroy(pointer: *mut BiliDanmakuHandle) {
    if pointer.is_null() {
        return;
    }
    unsafe {
        drop(Box::from_raw(pointer));
    }
}

#[no_mangle]
pub extern "C" fn bili_danmaku_reset(pointer: *mut BiliDanmakuHandle, cid: i64) -> c_int {
    let Some(handle) = danmaku_mut(pointer) else {
        return -1;
    };
    handle.inner.reset(cid);
    0
}

#[no_mangle]
pub extern "C" fn bili_danmaku_ingest(
    pointer: *mut BiliDanmakuHandle,
    segment: i32,
    data: *const u8,
    length: i32,
) -> *mut c_char {
    let Some(handle) = danmaku_mut(pointer) else {
        return std::ptr::null_mut();
    };
    let result = bytes_arg(data, length, "弹幕数据")
        .and_then(|bytes| handle.inner.ingest_segment(segment, bytes))
        .map(|_| handle.inner.config_json());
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_danmaku_configure(
    pointer: *mut BiliDanmakuHandle,
    body: *const c_char,
) -> *mut c_char {
    let Some(handle) = danmaku_mut(pointer) else {
        return std::ptr::null_mut();
    };
    let result = string_arg(body, "弹幕设置")
        .and_then(|text| handle.inner.apply_config(&text))
        .map(|_| handle.inner.config_json());
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_danmaku_seek(pointer: *mut BiliDanmakuHandle, time_ms: i64) {
    if let Some(handle) = danmaku_mut(pointer) {
        handle.inner.seek(time_ms);
    }
}

#[no_mangle]
pub extern "C" fn bili_danmaku_advance(
    pointer: *mut BiliDanmakuHandle,
    time_ms: i64,
    width: f64,
    height: f64,
    base_font: f64,
) -> u64 {
    let Some(handle) = danmaku_mut(pointer) else {
        return 0;
    };
    handle.inner.advance_token(time_ms, width, height, base_font)
}

#[no_mangle]
pub extern "C" fn bili_danmaku_tick(
    pointer: *mut BiliDanmakuHandle,
    time_ms: i64,
    width: f64,
    height: f64,
    base_font: f64,
) -> *mut c_char {
    let Some(handle) = danmaku_mut(pointer) else {
        return std::ptr::null_mut();
    };
    return_string(handle.inner.active_json(time_ms, width, height, base_font))
}

#[no_mangle]
pub extern "C" fn bili_danmaku_snapshot(pointer: *mut BiliDanmakuHandle) -> *mut c_char {
    let Some(handle) = danmaku_mut(pointer) else {
        return std::ptr::null_mut();
    };
    return_string(handle.inner.config_json())
}

#[no_mangle]
pub extern "C" fn bili_login_reset() -> *mut c_char {
    return_string(login::reset())
}

#[no_mangle]
pub extern "C" fn bili_login_reset_for_slot(slot: c_int) -> *mut c_char {
    result_string(explicit_slot(slot).and_then(login::reset_for_slot))
}

#[no_mangle]
pub extern "C" fn bili_api_qr_generate_url() -> *mut c_char {
    return_string(login::generate_url())
}

#[no_mangle]
pub extern "C" fn bili_login_parse_generate(body: *const c_char) -> *mut c_char {
    let result = string_arg(body, "二维码数据").and_then(|text| login::parse_generate(&text));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_login_poll_url() -> *mut c_char {
    result_string(login::poll_url())
}

#[no_mangle]
pub extern "C" fn bili_login_parse_poll(
    body: *const c_char,
    set_cookie: *const c_char,
) -> *mut c_char {
    let result = string_arg(body, "登录数据").and_then(|text| {
        let cookie = if set_cookie.is_null() {
            String::new()
        } else {
            string_arg(set_cookie, "登录 Cookie")?
        };
        login::parse_poll(&text, &cookie)
    });
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_login_snapshot() -> *mut c_char {
    return_string(login::snapshot())
}

#[no_mangle]
pub extern "C" fn bili_login_ingest_cookie(set_cookie: *const c_char) -> *mut c_char {
    result_string(string_arg(set_cookie, "登录 Cookie").and_then(|text| login::ingest_cookie(&text)))
}

#[no_mangle]
pub extern "C" fn bili_login_restore(credential_json: *const c_char) -> *mut c_char {
    let result =
        string_arg(credential_json, "登录状态").and_then(|text| login::restore(&text));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_login_restore_slot(slot: c_int, credential_json: *const c_char) -> *mut c_char {
    let result = explicit_slot(slot)
        .and_then(|idx| string_arg(credential_json, "登录状态").and_then(|text| login::restore_slot(idx, &text)));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_login_logout() -> *mut c_char {
    return_string(login::logout())
}

#[no_mangle]
pub extern "C" fn bili_login_logout_slot(slot: c_int) -> *mut c_char {
    result_string(explicit_slot(slot).and_then(login::logout_slot))
}

#[no_mangle]
pub extern "C" fn bili_session_has_csrf() -> c_int {
    if state::has_csrf() { 1 } else { 0 }
}

#[no_mangle]
pub extern "C" fn bili_session_logged_in() -> c_int {
    if state::logged_in() {
        1
    } else {
        0
    }
}

#[no_mangle]
pub extern "C" fn bili_session_expired() -> c_int {
    if state::session_expired() {
        1
    } else {
        0
    }
}

#[no_mangle]
pub extern "C" fn bili_account_snapshot() -> *mut c_char {
    return_string(state::account_json())
}

#[no_mangle]
pub extern "C" fn bili_accounts_snapshot() -> *mut c_char {
    return_string(state::accounts_snapshot_json())
}

#[no_mangle]
pub extern "C" fn bili_account_mark_slot_expired(slot: c_int) -> c_int {
    result_status(explicit_slot(slot).and_then(state::mark_slot_expired))
}

#[no_mangle]
pub extern "C" fn bili_account_set_main_slot(slot: c_int) -> c_int {
    result_status(explicit_slot(slot).and_then(state::set_main_slot))
}

#[no_mangle]
pub extern "C" fn bili_account_set_default_comment_slot(slot: c_int) -> c_int {
    result_status(explicit_slot(slot).and_then(state::set_default_comment_slot))
}

#[no_mangle]
pub extern "C" fn bili_account_slot_for_mid(mid: i64) -> c_int {
    state::slot_for_mid(mid) as c_int
}

#[no_mangle]
pub extern "C" fn bili_social_reset(bvid: *const c_char, aid: i64, mid: i64, like_count: i64) -> *mut c_char {
    let result = string_arg(bvid, "视频编号").map(|text| social::reset(&text, aid, mid, like_count));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_social_reset_counts(
    bvid: *const c_char,
    aid: i64,
    mid: i64,
    like_count: i64,
    coin_count: i64,
    favorite_count: i64,
    share_count: i64,
) -> *mut c_char {
    let result = string_arg(bvid, "视频编号").map(|text| {
        social::reset_with_counts(&text, aid, mid, like_count, coin_count, favorite_count, share_count)
    });
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_social_snapshot() -> *mut c_char {
    return_string(social::snapshot())
}

fn opt_string_arg(pointer: *const c_char, name: &str) -> Result<String, String> {
    if pointer.is_null() {
        Ok(String::new())
    } else {
        string_arg(pointer, name)
    }
}

#[no_mangle]
pub extern "C" fn bili_social_snapshot_for(bvid: *const c_char) -> *mut c_char {
    result_string(opt_string_arg(bvid, "视频编号").map(|key| social::snapshot_for(&key)))
}

#[no_mangle]
pub extern "C" fn bili_social_ingest_archive(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "互动状态").and_then(|text| social::ingest_archive(&text)))
}

#[no_mangle]
pub extern "C" fn bili_social_ingest_archive_for(bvid: *const c_char, body: *const c_char) -> *mut c_char {
    let result = opt_string_arg(bvid, "视频编号")
        .and_then(|key| string_arg(body, "互动状态").and_then(|text| social::ingest_archive_for(&key, &text)));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_social_ingest_coins(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "投币状态").and_then(|text| social::ingest_coins(&text)))
}

#[no_mangle]
pub extern "C" fn bili_social_ingest_coins_for(bvid: *const c_char, body: *const c_char) -> *mut c_char {
    let result = opt_string_arg(bvid, "视频编号")
        .and_then(|key| string_arg(body, "投币状态").and_then(|text| social::ingest_coins_for(&key, &text)));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_social_ingest_relation(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "关注状态").and_then(|text| social::ingest_relation(&text)))
}

#[no_mangle]
pub extern "C" fn bili_social_ingest_relation_for(bvid: *const c_char, body: *const c_char) -> *mut c_char {
    let result = opt_string_arg(bvid, "视频编号")
        .and_then(|key| string_arg(body, "关注状态").and_then(|text| social::ingest_relation_for(&key, &text)));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_social_ingest_followers(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "粉丝数").and_then(|text| social::ingest_followers(&text)))
}

#[no_mangle]
pub extern "C" fn bili_social_ingest_followers_for(bvid: *const c_char, body: *const c_char) -> *mut c_char {
    let result = opt_string_arg(bvid, "视频编号")
        .and_then(|key| string_arg(body, "粉丝数").and_then(|text| social::ingest_followers_for(&key, &text)));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_social_ingest_favoured(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "收藏状态").and_then(|text| social::ingest_favoured(&text)))
}

#[no_mangle]
pub extern "C" fn bili_social_ingest_favoured_for(bvid: *const c_char, body: *const c_char) -> *mut c_char {
    let result = opt_string_arg(bvid, "视频编号")
        .and_then(|key| string_arg(body, "收藏状态").and_then(|text| social::ingest_favoured_for(&key, &text)));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_social_begin_like(desired: c_int) -> *mut c_char {
    result_string(social::begin_like(desired != 0))
}

#[no_mangle]
pub extern "C" fn bili_social_begin_like_for(bvid: *const c_char, desired: c_int) -> *mut c_char {
    result_string(opt_string_arg(bvid, "视频编号").and_then(|key| social::begin_like_for(&key, desired != 0)))
}

#[no_mangle]
pub extern "C" fn bili_social_finish_like(success: c_int) -> *mut c_char {
    result_string(social::finish_like(success != 0))
}

#[no_mangle]
pub extern "C" fn bili_social_finish_like_for(bvid: *const c_char, success: c_int) -> *mut c_char {
    result_string(opt_string_arg(bvid, "视频编号").and_then(|key| social::finish_like_for(&key, success != 0)))
}

#[no_mangle]
pub extern "C" fn bili_social_begin_follow(desired: c_int) -> *mut c_char {
    result_string(social::begin_follow(desired != 0))
}

#[no_mangle]
pub extern "C" fn bili_social_begin_follow_for(bvid: *const c_char, desired: c_int) -> *mut c_char {
    result_string(opt_string_arg(bvid, "视频编号").and_then(|key| social::begin_follow_for(&key, desired != 0)))
}

#[no_mangle]
pub extern "C" fn bili_social_finish_follow(success: c_int) -> *mut c_char {
    result_string(social::finish_follow(success != 0))
}

#[no_mangle]
pub extern "C" fn bili_social_finish_follow_for(bvid: *const c_char, success: c_int) -> *mut c_char {
    result_string(opt_string_arg(bvid, "视频编号").and_then(|key| social::finish_follow_for(&key, success != 0)))
}

#[no_mangle]
pub extern "C" fn bili_social_begin_favorite(desired: c_int) -> *mut c_char {
    result_string(social::begin_favorite(desired != 0))
}

#[no_mangle]
pub extern "C" fn bili_social_begin_favorite_for(bvid: *const c_char, desired: c_int) -> *mut c_char {
    result_string(opt_string_arg(bvid, "视频编号").and_then(|key| social::begin_favorite_for(&key, desired != 0)))
}

#[no_mangle]
pub extern "C" fn bili_social_finish_favorite(success: c_int) -> *mut c_char {
    result_string(social::finish_favorite(success != 0))
}

#[no_mangle]
pub extern "C" fn bili_social_finish_favorite_for(bvid: *const c_char, success: c_int) -> *mut c_char {
    result_string(opt_string_arg(bvid, "视频编号").and_then(|key| social::finish_favorite_for(&key, success != 0)))
}

#[no_mangle]
pub extern "C" fn bili_social_begin_coin(count: c_int) -> *mut c_char {
    result_string(social::begin_coin(count as i64))
}

#[no_mangle]
pub extern "C" fn bili_social_begin_coin_for(bvid: *const c_char, count: c_int) -> *mut c_char {
    result_string(opt_string_arg(bvid, "视频编号").and_then(|key| social::begin_coin_for(&key, count as i64)))
}

#[no_mangle]
pub extern "C" fn bili_social_finish_coin(success: c_int, count: c_int) -> *mut c_char {
    result_string(social::finish_coin(success != 0, count as i64))
}

#[no_mangle]
pub extern "C" fn bili_social_finish_coin_for(
    bvid: *const c_char,
    success: c_int,
    count: c_int,
) -> *mut c_char {
    result_string(opt_string_arg(bvid, "视频编号").and_then(|key| social::finish_coin_for(&key, success != 0, count as i64)))
}

#[no_mangle]
pub extern "C" fn bili_social_begin_comment_hate(
    rpid: i64,
    desired: c_int,
    liked: c_int,
    count: i64,
) -> *mut c_char {
    result_string(social::begin_comment_hate(rpid, desired != 0, liked != 0, count))
}

#[no_mangle]
pub extern "C" fn bili_social_finish_comment_hate(rpid: i64, success: c_int) -> *mut c_char {
    result_string(social::finish_comment_hate(rpid, success != 0))
}

#[no_mangle]
pub extern "C" fn bili_social_begin_comment_like(rpid: i64, desired: c_int, count: i64) -> *mut c_char {
    result_string(social::begin_comment_like(rpid, desired != 0, count))
}

#[no_mangle]
pub extern "C" fn bili_social_finish_comment_like(rpid: i64, success: c_int) -> *mut c_char {
    result_string(social::finish_comment_like(rpid, success != 0))
}

#[no_mangle]
pub extern "C" fn bili_social_comment_state(rpid: i64) -> *mut c_char {
    return_string(social::comment_state(rpid))
}

#[no_mangle]
pub extern "C" fn bili_api_archive_relation_url(bvid: *const c_char) -> *mut c_char {
    result_string(string_arg(bvid, "视频编号").map(|text| social::archive_relation_url(&text)))
}

#[no_mangle]
pub extern "C" fn bili_api_archive_coins_url(bvid: *const c_char) -> *mut c_char {
    result_string(string_arg(bvid, "视频编号").map(|text| social::coins_url(&text)))
}

#[no_mangle]
pub extern "C" fn bili_api_relation_url(mid: i64) -> *mut c_char {
    return_string(social::relation_url(mid))
}

#[no_mangle]
pub extern "C" fn bili_api_relation_stat_url(mid: i64) -> *mut c_char {
    return_string(social::relation_stat_url(mid))
}

#[no_mangle]
pub extern "C" fn bili_api_fav_state_url(aid: i64) -> *mut c_char {
    return_string(social::fav_state_url(aid))
}

#[no_mangle]
pub extern "C" fn bili_api_fav_folders_url(mid: i64) -> *mut c_char {
    return_string(social::fav_folders_url(mid))
}

#[no_mangle]
pub extern "C" fn bili_api_fav_ids_url(aid: i64) -> *mut c_char {
    return_string(social::fav_ids_url(aid))
}

#[no_mangle]
pub extern "C" fn bili_api_like_body(bvid: *const c_char, like: c_int) -> *mut c_char {
    result_string(string_arg(bvid, "视频编号").and_then(|text| social::like_body(&text, like != 0)))
}

#[no_mangle]
pub extern "C" fn bili_api_coin_body(bvid: *const c_char, multiply: c_int) -> *mut c_char {
    result_string(string_arg(bvid, "视频编号").and_then(|text| social::coin_body(&text, multiply as i64)))
}

#[no_mangle]
pub extern "C" fn bili_api_fav_body(aid: i64, add: *const c_char, del: *const c_char) -> *mut c_char {
    let result = string_arg(add, "收藏夹").and_then(|add_ids| {
        string_arg(del, "收藏夹").and_then(|del_ids| social::fav_body(aid, &add_ids, &del_ids))
    });
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_api_follow_body(mid: i64, act: c_int) -> *mut c_char {
    result_string(social::follow_body(mid, act as i64))
}

#[no_mangle]
pub extern "C" fn bili_api_comment_like_body(oid: i64, rpid: i64, like: c_int) -> *mut c_char {
    result_string(social::comment_like_body(oid, rpid, like != 0))
}

#[no_mangle]
pub extern "C" fn bili_api_comment_hate_body_with_type(
    oid: i64,
    reply_type: c_int,
    rpid: i64,
    hate: c_int,
) -> *mut c_char {
    result_string(social::comment_hate_body_with_type(oid, reply_type as i32, rpid, hate != 0))
}

#[no_mangle]
pub extern "C" fn bili_api_comment_like_body_with_type(
    oid: i64,
    reply_type: c_int,
    rpid: i64,
    like: c_int,
) -> *mut c_char {
    result_string(social::comment_like_body_with_type(oid, reply_type, rpid, like != 0))
}

#[no_mangle]
pub extern "C" fn bili_api_comment_reply_body(oid: i64, root: i64, parent: i64, message: *const c_char) -> *mut c_char {
    let result = string_arg(message, "回复内容").and_then(|text| social::comment_reply_body(oid, root, parent, &text));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_api_comment_reply_body_with_type(
    oid: i64,
    reply_type: c_int,
    root: i64,
    parent: i64,
    message: *const c_char,
) -> *mut c_char {
    let result = string_arg(message, "回复内容")
        .and_then(|text| social::comment_reply_body_with_type(oid, reply_type, root, parent, &text));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_api_comment_reply_body_for_slot(
    slot: c_int,
    oid: i64,
    reply_type: c_int,
    root: i64,
    parent: i64,
    message: *const c_char,
) -> *mut c_char {
    let result = explicit_slot(slot).and_then(|idx| {
        string_arg(message, "回复内容")
            .and_then(|text| social::comment_reply_body_for_slot(idx, oid, reply_type, root, parent, &text))
    });
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_api_comment_delete_body_for_slot(
    slot: c_int,
    oid: i64,
    reply_type: c_int,
    rpid: i64,
) -> *mut c_char {
    let result = explicit_slot(slot).and_then(|idx| {
        social::comment_delete_body_for_slot(idx, oid, reply_type, rpid)
    });
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_social_begin_triple() -> *mut c_char {
    result_string(social::begin_triple())
}

#[no_mangle]
pub extern "C" fn bili_social_begin_triple_for(bvid: *const c_char) -> *mut c_char {
    result_string(opt_string_arg(bvid, "视频编号").and_then(|key| social::begin_triple_for(&key)))
}

#[no_mangle]
pub extern "C" fn bili_social_finish_triple(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "三连结果").and_then(|text| social::finish_triple(&text)))
}

#[no_mangle]
pub extern "C" fn bili_social_finish_triple_for(
    bvid: *const c_char,
    body: *const c_char,
) -> *mut c_char {
    let result = opt_string_arg(bvid, "视频编号")
        .and_then(|key| string_arg(body, "三连结果").and_then(|text| social::finish_triple_for(&key, &text)));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_social_cancel_triple() -> *mut c_char {
    return_string(social::cancel_triple())
}

#[no_mangle]
pub extern "C" fn bili_social_cancel_triple_for(bvid: *const c_char) -> *mut c_char {
    result_string(opt_string_arg(bvid, "视频编号").map(|key| social::cancel_triple_for(&key)))
}

#[no_mangle]
pub extern "C" fn bili_api_triple_body(bvid: *const c_char) -> *mut c_char {
    result_string(string_arg(bvid, "视频编号").and_then(|text| social::triple_body(&text)))
}

#[no_mangle]
pub extern "C" fn bili_api_history_delete_body(kid: *const c_char) -> *mut c_char {
    result_string(string_arg(kid, "历史标识").and_then(|text| social::history_delete_body(&text)))
}

#[no_mangle]
pub extern "C" fn bili_api_history_clear_body() -> *mut c_char {
    result_string(social::history_clear_body())
}

#[no_mangle]
pub extern "C" fn bili_parse_action_result(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "操作结果").and_then(|text| social::parse_action(&text)))
}

#[no_mangle]
pub extern "C" fn bili_parse_comment_reply(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "回复结果").and_then(|text| social::parse_comment_reply(&text)))
}

#[no_mangle]
pub extern "C" fn bili_parse_comment_write_result(body: *const c_char, expect_rpid: c_int) -> *mut c_char {
    result_string(
        string_arg(body, "操作结果")
            .and_then(|text| social::parse_comment_write_result(&text, expect_rpid != 0)),
    )
}

#[no_mangle]
pub extern "C" fn bili_parse_fav_folders(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "收藏夹").and_then(|text| social::parse_fav_folders(&text)))
}

#[no_mangle]
pub extern "C" fn bili_parse_fav_ids(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "收藏位置").and_then(|text| social::parse_fav_ids(&text)))
}


// ---------------------------------------------------------------------------
// Personal content (dynamics, history, watch later, favourites)
// ---------------------------------------------------------------------------

#[no_mangle]
pub extern "C" fn bili_content_reset_dynamic() -> *mut c_char {
    return_string(content::reset_dynamic())
}

#[no_mangle]
pub extern "C" fn bili_content_dynamic_url() -> *mut c_char {
    result_string(content::dynamic_url())
}

#[no_mangle]
pub extern "C" fn bili_content_ingest_dynamic(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "动态数据").and_then(|text| content::ingest_dynamic(&text)))
}

#[no_mangle]
pub extern "C" fn bili_content_dynamic_snapshot() -> *mut c_char {
    return_string(content::dynamic_snapshot_current())
}

#[no_mangle]
pub extern "C" fn bili_api_dynamic_detail_url(dynamic_id: *const c_char) -> *mut c_char {
    result_string(string_arg(dynamic_id, "动态编号").and_then(|text| content::dynamic_detail_url(&text)))
}

#[no_mangle]
pub extern "C" fn bili_content_parse_dynamic_detail(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "动态详情").and_then(|text| content::parse_dynamic_detail(&text)))
}

#[no_mangle]
pub extern "C" fn bili_api_space_dynamic_url(mid: i64, offset: *const c_char) -> *mut c_char {
    result_string(content::space_dynamic_url(mid, &optional_string_arg(offset)))
}

#[no_mangle]
pub extern "C" fn bili_parse_space_dynamic(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "UP主动态").and_then(|text| content::parse_space_dynamic(&text)))
}

#[no_mangle]
pub extern "C" fn bili_api_article_detail_url(cvid: i64) -> *mut c_char {
    result_string(content::article_detail_url(cvid))
}

#[no_mangle]
pub extern "C" fn bili_parse_article_detail(cvid: i64, body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "专栏内容").and_then(|text| content::parse_article_detail(cvid, &text)))
}

#[no_mangle]
pub extern "C" fn bili_content_reset_history() -> *mut c_char {
    return_string(content::reset_history())
}

#[no_mangle]
pub extern "C" fn bili_content_history_url() -> *mut c_char {
    result_string(content::history_url())
}

#[no_mangle]
pub extern "C" fn bili_content_ingest_history(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "观看历史").and_then(|text| content::ingest_history(&text)))
}

#[no_mangle]
pub extern "C" fn bili_content_history_snapshot() -> *mut c_char {
    return_string(content::history_snapshot_current())
}

#[no_mangle]
pub extern "C" fn bili_content_reset_later_list() -> *mut c_char {
    return_string(content::reset_later_list())
}

#[no_mangle]
pub extern "C" fn bili_content_later_url() -> *mut c_char {
    result_string(content::later_url())
}

#[no_mangle]
pub extern "C" fn bili_content_ingest_later(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "稍后再看").and_then(|text| content::ingest_later(&text)))
}

#[no_mangle]
pub extern "C" fn bili_content_later_snapshot() -> *mut c_char {
    return_string(content::later_list_snapshot_current())
}

#[no_mangle]
pub extern "C" fn bili_api_later_body(aid: i64, add: c_int) -> *mut c_char {
    result_string(content::later_body(aid, add != 0))
}

#[no_mangle]
pub extern "C" fn bili_content_reset_later_action(aid: i64) -> *mut c_char {
    return_string(content::reset_later_action(aid))
}

#[no_mangle]
pub extern "C" fn bili_content_begin_later(aid: i64, desired: c_int) -> *mut c_char {
    result_string(content::begin_later(aid, desired != 0))
}

#[no_mangle]
pub extern "C" fn bili_content_finish_later(success: c_int) -> *mut c_char {
    return_string(content::finish_later(success != 0))
}

#[no_mangle]
pub extern "C" fn bili_content_later_action_snapshot() -> *mut c_char {
    return_string(content::later_action_snapshot_current())
}

#[no_mangle]
pub extern "C" fn bili_content_remove_later_item(aid: i64) -> *mut c_char {
    return_string(content::remove_later_item(aid))
}

#[no_mangle]
pub extern "C" fn bili_api_fav_folders_for_url(mid: i64, aid: i64) -> *mut c_char {
    result_string(content::fav_folders_url(mid, aid))
}

#[no_mangle]
pub extern "C" fn bili_content_fav_folders_json(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "收藏夹").and_then(|text| content::fav_folders_json(&text)))
}

#[no_mangle]
pub extern "C" fn bili_content_reset_fav_content(folder: i64, title: *const c_char) -> *mut c_char {
    let name = string_arg(title, "收藏夹名称").unwrap_or_default();
    return_string(content::reset_fav_content(folder, &name))
}

#[no_mangle]
pub extern "C" fn bili_content_select_fav_folder(folder: i64, title: *const c_char) -> *mut c_char {
    let name = if title.is_null() {
        String::new()
    } else {
        string_arg(title, "收藏夹名称").unwrap_or_default()
    };
    return_string(content::select_fav_folder(folder, &name))
}

#[no_mangle]
pub extern "C" fn bili_content_fav_cached_snapshot(folder: i64) -> *mut c_char {
    return_string(content::fav_content_cached_snapshot(folder))
}

#[no_mangle]
pub extern "C" fn bili_content_fav_url() -> *mut c_char {
    result_string(content::fav_content_url())
}

#[no_mangle]
pub extern "C" fn bili_content_ingest_fav(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "收藏内容").and_then(|text| content::ingest_fav_content(&text)))
}

#[no_mangle]
pub extern "C" fn bili_content_fav_snapshot() -> *mut c_char {
    return_string(content::fav_content_snapshot_current())
}

#[no_mangle]
pub extern "C" fn bili_content_remove_fav_item(aid: i64) -> *mut c_char {
    return_string(content::remove_fav_item(aid))
}

#[no_mangle]
pub extern "C" fn bili_content_remove_fav_items(aids_csv: *const c_char) -> *mut c_char {
    let csv = string_arg(aids_csv, "视频列表").unwrap_or_default();
    return_string(content::remove_fav_items(&csv))
}

#[no_mangle]
pub extern "C" fn bili_api_fav_batch_del_body(aids_csv: *const c_char, media_id: i64) -> *mut c_char {
    let result = string_arg(aids_csv, "视频列表")
        .and_then(|text| content::fav_batch_del_body(&text, media_id));
    result_string(result)
}

#[no_mangle]
pub extern "C" fn bili_cdn_order(urls_json: *const c_char) -> *mut c_char {
    result_string(string_arg(urls_json, "播放地址").and_then(|text| {
        cdn::parse_urls(&text).map(|urls| cdn::order_json(&urls))
    }))
}

#[no_mangle]
pub extern "C" fn bili_cdn_note(url: *const c_char, success: c_int, ttfb_ms: c_int) -> c_int {
    let result = string_arg(url, "播放地址").map(|text| cdn::note(&text, success != 0, ttfb_ms as i64));
    match result {
        Ok(_) => 0,
        Err(message) => {
            set_error(&message);
            -1
        }
    }
}

#[no_mangle]
pub extern "C" fn bili_cdn_snapshot() -> *mut c_char {
    return_string(cdn::snapshot_json())
}

#[no_mangle]
pub extern "C" fn bili_startup_reset() {
    startup::reset();
}

#[no_mangle]
pub extern "C" fn bili_startup_mark(name: *const c_char) -> c_int {
    match string_arg(name, "启动阶段") {
        Ok(text) => if startup::mark(&text) { 1 } else { 0 },
        Err(message) => {
            set_error(&message);
            -1
        }
    }
}

#[no_mangle]
pub extern "C" fn bili_startup_snapshot() -> *mut c_char {
    return_string(startup::snapshot_json())
}

#[no_mangle]
pub extern "C" fn bili_comment_list_reset(oid: i64, mode: c_int, upper_mid: i64) -> *mut c_char {
    return_string(comment::reset_list(oid, mode, upper_mid))
}

#[no_mangle]
pub extern "C" fn bili_comment_list_reset_with_type(
    oid: i64,
    reply_type: c_int,
    mode: c_int,
    upper_mid: i64,
) -> *mut c_char {
    return_string(comment::reset_list_with_type(oid, reply_type as i32, mode as i32, upper_mid))
}

#[no_mangle]
pub extern "C" fn bili_comment_list_url() -> *mut c_char {
    result_string(comment::list_url())
}

#[no_mangle]
pub extern "C" fn bili_comment_list_url_for(
    oid: i64,
    reply_type: c_int,
    mode: c_int,
) -> *mut c_char {
    result_string(comment::list_url_for(oid, reply_type as i32, mode as i32))
}

#[no_mangle]
pub extern "C" fn bili_comment_list_ingest(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "评论数据").and_then(|text| comment::ingest_list(&text)))
}

#[no_mangle]
pub extern "C" fn bili_comment_list_ingest_for(
    oid: i64,
    reply_type: c_int,
    mode: c_int,
    body: *const c_char,
) -> *mut c_char {
    result_string(
        string_arg(body, "评论数据")
            .and_then(|text| comment::ingest_list_for(oid, reply_type as i32, mode as i32, &text)),
    )
}

#[no_mangle]
pub extern "C" fn bili_comment_list_snapshot() -> *mut c_char {
    return_string(comment::list_snapshot())
}

#[no_mangle]
pub extern "C" fn bili_comment_list_snapshot_for(
    oid: i64,
    reply_type: c_int,
    mode: c_int,
) -> *mut c_char {
    return_string(comment::list_snapshot_for(oid, reply_type as i32, mode as i32))
}

#[no_mangle]
pub extern "C" fn bili_comment_preview_url(oid: i64, root: i64) -> *mut c_char {
    return_string(comment::replies_page_url(oid, root, 1))
}

#[no_mangle]
pub extern "C" fn bili_comment_preview_url_with_type(
    oid: i64,
    reply_type: c_int,
    root: i64,
) -> *mut c_char {
    return_string(comment::replies_page_url_with_type(oid, reply_type as i32, root, 1))
}

#[no_mangle]
pub extern "C" fn bili_comment_parse_preview(body: *const c_char, upper_mid: i64) -> *mut c_char {
    result_string(string_arg(body, "回复数据").and_then(|text| comment::parse_reply_preview(&text, upper_mid)))
}

#[no_mangle]
pub extern "C" fn bili_comment_replies_reset(oid: i64, root: i64, upper_mid: i64, mode: c_int) -> *mut c_char {
    return_string(comment::reset_replies(oid, root, upper_mid, mode as i32))
}

#[no_mangle]
pub extern "C" fn bili_comment_replies_reset_with_type(
    oid: i64,
    reply_type: c_int,
    root: i64,
    upper_mid: i64,
    mode: c_int,
) -> *mut c_char {
    return_string(comment::reset_replies_with_type(oid, reply_type as i32, root, upper_mid, mode as i32))
}

#[no_mangle]
pub extern "C" fn bili_comment_replies_url() -> *mut c_char {
    result_string(comment::replies_url_for_state())
}

#[no_mangle]
pub extern "C" fn bili_comment_replies_url_for(
    oid: i64,
    reply_type: c_int,
    root: i64,
    mode: c_int,
) -> *mut c_char {
    result_string(comment::replies_url_for(oid, reply_type as i32, root, mode as i32))
}

#[no_mangle]
pub extern "C" fn bili_comment_replies_ingest(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "回复数据").and_then(|text| comment::ingest_replies(&text)))
}

#[no_mangle]
pub extern "C" fn bili_comment_replies_ingest_for(
    oid: i64,
    reply_type: c_int,
    root: i64,
    mode: c_int,
    body: *const c_char,
) -> *mut c_char {
    result_string(
        string_arg(body, "回复数据")
            .and_then(|text| comment::ingest_replies_for(oid, reply_type as i32, root, mode as i32, &text)),
    )
}

#[no_mangle]
pub extern "C" fn bili_comment_replies_snapshot() -> *mut c_char {
    return_string(comment::replies_snapshot())
}

#[no_mangle]
pub extern "C" fn bili_comment_replies_snapshot_for(
    oid: i64,
    reply_type: c_int,
    root: i64,
    mode: c_int,
) -> *mut c_char {
    return_string(comment::replies_snapshot_for(oid, reply_type as i32, root, mode as i32))
}

#[no_mangle]
pub extern "C" fn bili_api_emote_panel_url() -> *mut c_char {
    return_string(comment::emote_panel_url())
}

#[no_mangle]
pub extern "C" fn bili_api_emote_default_packages_url() -> *mut c_char {
    return_string(comment::emote_default_packages_url())
}

#[no_mangle]
pub extern "C" fn bili_parse_emote_panel(body: *const c_char) -> *mut c_char {
    result_string(string_arg(body, "表情数据").and_then(|text| comment::parse_emote_panel(&text)))
}

#[no_mangle]
pub extern "C" fn bili_state_theme_dark() -> c_int {
    if state::theme_dark() {
        1
    } else {
        0
    }
}

#[no_mangle]
pub extern "C" fn bili_state_set_theme_dark(dark: c_int) {
    state::set_theme_dark(dark != 0);
}

#[no_mangle]
pub extern "C" fn bili_state_dock_expanded() -> c_int {
    if state::dock_expanded() {
        1
    } else {
        0
    }
}

#[no_mangle]
pub extern "C" fn bili_state_set_dock_expanded(expanded: c_int) {
    state::set_dock_expanded(expanded != 0);
}

#[no_mangle]
pub extern "C" fn bili_state_section() -> *mut c_char {
    return_string(state::section())
}

#[no_mangle]
pub extern "C" fn bili_state_select_section(section: *const c_char) -> c_int {
    let result = string_arg(section, "页面").and_then(|text| state::select_section(&text));
    result_status(result)
}

#[no_mangle]
pub extern "C" fn bili_theme_compute_sun_times(
    year: i32,
    month: i32,
    day: i32,
    lat_deg: f64,
    lon_deg: f64,
    tz_offset_sec: i32,
    out_sunrise_min: *mut i32,
    out_sunset_min: *mut i32,
) -> i32 {
    if out_sunrise_min.is_null() || out_sunset_min.is_null() {
        set_error("输出指针为空");
        return -1;
    }
    match theme_schedule::compute_sun_times(year, month, day, lat_deg, lon_deg, tz_offset_sec) {
        Ok((status, sunrise_min, sunset_min)) => {
            unsafe {
                *out_sunrise_min = sunrise_min;
                *out_sunset_min = sunset_min;
            }
            status
        }
        Err(message) => {
            set_error(&message);
            -1
        }
    }
}

#[no_mangle]
pub extern "C" fn bili_theme_should_be_dark_for_window(
    now_min: i32,
    dark_start_min: i32,
    light_start_min: i32,
) -> i32 {
    theme_schedule::should_be_dark_for_window(now_min, dark_start_min, light_start_min)
}

#[no_mangle]
pub extern "C" fn bili_sanitize_diagnostic_line(line: *const c_char) -> *mut c_char {
    if line.is_null() {
        return return_string(String::new());
    }
    let text = unsafe { CStr::from_ptr(line) }.to_string_lossy();
    return_string(diagnostics::sanitize_line(&text))
}

#[no_mangle]
pub extern "C" fn bili_update_check_parse(
    current_version: *const c_char,
    release_json: *const c_char,
) -> *mut c_char {
    let result = string_arg(current_version, "当前版本").and_then(|cur| {
        string_arg(release_json, "发布信息").and_then(|json| update::check_latest_release(&cur, &json))
    });
    result_string(result)
}

// ---------------------------------------------------------------------------
// Cross-platform Dock layout, Link Router, Thumb URL & Blur
// ---------------------------------------------------------------------------

#[no_mangle]
pub extern "C" fn bili_dock_snap_drag(
    x: f64,
    y: f64,
    width: f64,
    height: f64,
    cur_pos: i32,
    cur_align: i32,
) -> *mut c_char {
    return_string(dock::snap_drag_json(x, y, width, height, cur_pos, cur_align))
}

#[no_mangle]
pub extern "C" fn bili_dock_resolve_metrics(
    width_dp: f64,
    height_dp: f64,
    pos: i32,
    align: i32,
    expanded: i32,
    capsule: i32,
    edge_hidden: i32,
) -> *mut c_char {
    return_string(dock::resolve_metrics_json(
        width_dp,
        height_dp,
        pos,
        align,
        expanded != 0,
        capsule != 0,
        edge_hidden != 0,
    ))
}

#[no_mangle]
pub extern "C" fn bili_router_parse_target(raw_target: *const c_char) -> *mut c_char {
    if raw_target.is_null() {
        return return_string("{\"kind\":\"unsupported\",\"url\":\"\"}".to_string());
    }
    let text = unsafe { CStr::from_ptr(raw_target) }.to_string_lossy();
    return_string(router::parse_target_json(&text))
}

#[no_mangle]
pub extern "C" fn bili_format_thumb_url(
    raw_url: *const c_char,
    width_px: u32,
    height_px: u32,
) -> *mut c_char {
    if raw_url.is_null() {
        return return_string(String::new());
    }
    let text = unsafe { CStr::from_ptr(raw_url) }.to_string_lossy();
    return_string(blur::format_thumb_url(&text, width_px, height_px))
}

#[no_mangle]
pub extern "C" fn bili_blur_rgba_in_place(
    pixels: *mut u8,
    width: u32,
    height: u32,
    radius: u32,
) -> i32 {
    if pixels.is_null() || width < 2 || height < 2 || radius == 0 {
        return 0;
    }
    let byte_len = match (width as usize)
        .checked_mul(height as usize)
        .and_then(|n| n.checked_mul(4))
    {
        Some(n) => n,
        None => return 0,
    };
    let slice = unsafe { std::slice::from_raw_parts_mut(pixels, byte_len) };
    if blur::blur_rgba_in_place(slice, width as usize, height as usize, radius as usize) {
        1
    } else {
        0
    }
}

#[no_mangle]
pub extern "C" fn bili_progressive_top_blur(
    src_pixels: *const u8,
    width: u32,
    cap_height: u32,
    dst_pixels: *mut u8,
    zone_height: u32,
    strength: f32,
) -> i32 {
    if src_pixels.is_null()
        || dst_pixels.is_null()
        || width < 4
        || cap_height < 4
        || zone_height < 2
        || zone_height > cap_height
    {
        return 0;
    }
    let w = width as usize;
    let ch = cap_height as usize;
    let zh = zone_height as usize;
    let src_len = match w.checked_mul(ch).and_then(|n| n.checked_mul(4)) {
        Some(n) => n,
        None => return 0,
    };
    let dst_len = match w.checked_mul(zh).and_then(|n| n.checked_mul(4)) {
        Some(n) => n,
        None => return 0,
    };
    let src_start = src_pixels as usize;
    let dst_start = dst_pixels as usize;
    if src_start < dst_start + dst_len && dst_start < src_start + src_len {
        return 0;
    }
    let src_slice = unsafe { std::slice::from_raw_parts(src_pixels, src_len) };
    let dst_slice = unsafe { std::slice::from_raw_parts_mut(dst_pixels, dst_len) };
    if blur::progressive_top_blur_rgba(src_slice, w, ch, dst_slice, zh, strength) {
        1
    } else {
        0
    }
}

#[no_mangle]
pub extern "C" fn bili_qr_encode_json(text: *const c_char) -> *mut c_char {
    result_string(string_arg(text, "二维码内容").and_then(|value| crate::qr::encode_qr_json(&value)))
}
