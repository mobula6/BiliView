//! Session, account, API URLs and the handful of app state values Rust owns.
//!
//! Persistence of credentials is deliberately split: iOS Keychain owns the
//! encrypted blob, while this module owns the parsed login state and the cookie
//! header. Rust never writes credentials to disk or logs.

use std::sync::{Mutex, OnceLock};
use std::time::{SystemTime, UNIX_EPOCH};

use crate::json::{self, quote};
use crate::wbi;

const API: &str = "https://api.bilibili.com";
const SUGGEST_API: &str = "https://s.search.bilibili.com";
const KEY_MAX_AGE_SECS: i64 = 43_200;

pub const MAX_ACCOUNT_SLOTS: usize = 2;

#[derive(Default, Clone)]
struct VisitorSession {
    buvid3: String,
    buvid4: String,
    img_key: String,
    sub_key: String,
    keys_at: i64,
}

#[derive(Default, Clone)]
struct AccountSlot {
    sessdata: String,
    bili_jct: String,
    user_id: String,
    ckmd5: String,
    sid: String,
    credentials_at: i64,
    uname: String,
    mid: i64,
    face: String,
    expired: bool,
}

impl AccountSlot {
    fn has_credentials(&self) -> bool {
        !self.sessdata.is_empty()
    }

    fn is_logged_in(&self) -> bool {
        !self.sessdata.is_empty() && !self.expired
    }

    fn clear_secrets(&mut self) {
        self.sessdata.clear();
        self.bili_jct.clear();
        self.user_id.clear();
        self.ckmd5.clear();
        self.sid.clear();
        self.credentials_at = 0;
    }

    fn clear_all(&mut self) {
        self.clear_secrets();
        self.uname.clear();
        self.mid = 0;
        self.face.clear();
        self.expired = false;
    }
}

struct AppState {
    theme_dark: bool,
    dock_expanded: bool,
    section: String,
    visitor: VisitorSession,
    slots: [AccountSlot; MAX_ACCOUNT_SLOTS],
    main_slot: usize,
    default_comment_slot: usize,
}

impl Default for AppState {
    fn default() -> Self {
        Self {
            theme_dark: true,
            dock_expanded: true,
            section: "home".to_string(),
            visitor: VisitorSession::default(),
            slots: [AccountSlot::default(), AccountSlot::default()],
            main_slot: 0,
            default_comment_slot: 0,
        }
    }
}

fn state() -> &'static Mutex<AppState> {
    static STATE: OnceLock<Mutex<AppState>> = OnceLock::new();
    STATE.get_or_init(|| Mutex::new(AppState::default()))
}

fn with_state<T>(f: impl FnOnce(&mut AppState) -> T) -> T {
    let mut guard = state()
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    f(&mut guard)
}

pub fn now_secs() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_secs() as i64)
        .unwrap_or(0)
}

fn https_url(raw: &str) -> String {
    let trimmed = raw.trim();
    if let Some(rest) = trimmed.strip_prefix("//") {
        format!("https://{}", rest)
    } else if let Some(rest) = trimmed.strip_prefix("http://") {
        format!("https://{}", rest)
    } else {
        trimmed.to_string()
    }
}

pub fn normalize_slot(slot: i32) -> Result<usize, String> {
    if slot == -1 {
        return Ok(with_state(|state| state.main_slot));
    }
    if slot >= 0 && (slot as usize) < MAX_ACCOUNT_SLOTS {
        return Ok(slot as usize);
    }
    Err("账号槽位无效".to_string())
}

pub fn validate_slot(slot: usize) -> Result<usize, String> {
    if slot < MAX_ACCOUNT_SLOTS {
        Ok(slot)
    } else {
        Err("账号槽位无效".to_string())
    }
}

pub fn main_slot() -> usize {
    with_state(|state| state.main_slot)
}

#[cfg(test)]
pub fn default_comment_slot() -> usize {
    with_state(|state| state.default_comment_slot)
}

pub fn ingest_spi(body: &str) -> Result<(), String> {
    let root = json::parse(body).map_err(|error| format!("访客标识解析失败：{}", error))?;
    if root.i64_at("code") != 0 {
        return Err("访客标识获取失败".to_string());
    }
    let data = root.get("data").ok_or_else(|| "访客标识为空".to_string())?;
    let b3 = data.str_at("b_3").trim().to_string();
    let b4 = data.str_at("b_4").trim().to_string();
    if b3.is_empty() {
        return Err("访客标识为空".to_string());
    }
    with_state(|state| {
        state.visitor.buvid3 = b3;
        state.visitor.buvid4 = b4;
    });
    Ok(())
}

fn apply_nav_keys(root: &json::Json) -> Result<(), String> {
    let image = root.path_str(&["data", "wbi_img", "img_url"]);
    let sub = root.path_str(&["data", "wbi_img", "sub_url"]);
    if image.is_empty() || sub.is_empty() {
        return Err("WBI 密钥为空".to_string());
    }
    let img_key = wbi::key_from_url(image).ok_or_else(|| "WBI 主密钥格式异常".to_string())?;
    let sub_key = wbi::key_from_url(sub).ok_or_else(|| "WBI 子密钥格式异常".to_string())?;
    with_state(|state| {
        state.visitor.img_key = img_key;
        state.visitor.sub_key = sub_key;
        state.visitor.keys_at = now_secs();
    });
    Ok(())
}

fn apply_nav_account_for_slot(slot: usize, root: &json::Json) {
    let data = match root.get("data") {
        Some(data) => data,
        None => return,
    };
    if data.bool_at("isLogin") {
        let uname = data.str_at("uname").to_string();
        let mid = data.i64_at("mid");
        let face = https_url(data.str_at("face"));
        with_state(|state| {
            let s = &mut state.slots[slot];
            s.uname = uname;
            if mid > 0 {
                s.mid = mid;
                if s.user_id.is_empty() {
                    s.user_id = mid.to_string();
                }
            }
            s.face = face;
            s.expired = false;
        });
    }
}

pub fn ingest_nav(body: &str) -> Result<(), String> {
    let root = json::parse(body).map_err(|error| format!("WBI 密钥解析失败：{}", error))?;
    apply_nav_keys(&root)?;
    let slot = main_slot();
    apply_nav_account_for_slot(slot, &root);
    Ok(())
}

/// Fresh nav validation for an explicit account slot. A missing login while
/// this slot still holds credentials means that slot's session expired; its
/// secrets are cleared so it cannot send stale cookies while leaving the other
/// account slot completely untouched.
pub fn ingest_nav_validated_for_slot(slot: usize, body: &str) -> Result<(), String> {
    let slot = validate_slot(slot)?;
    let root = json::parse(body).map_err(|error| format!("账号状态解析失败：{}", error))?;
    let had_credentials = with_state(|state| state.slots[slot].has_credentials());
    apply_nav_keys(&root)?;
    apply_nav_account_for_slot(slot, &root);
    if had_credentials && !root.path(&["data"]).map(|d| d.bool_at("isLogin")).unwrap_or(false) {
        with_state(|state| {
            let s = &mut state.slots[slot];
            s.clear_secrets();
            s.expired = true;
        });
    }
    Ok(())
}

pub fn ingest_nav_validated(body: &str) -> Result<(), String> {
    ingest_nav_validated_for_slot(main_slot(), body)
}

pub fn mark_slot_expired(slot: usize) -> Result<(), String> {
    let slot = validate_slot(slot)?;
    with_state(|state| {
        let s = &mut state.slots[slot];
        s.clear_secrets();
        s.expired = true;
    });
    Ok(())
}

#[cfg(test)]
pub fn clear_visitor() {
    with_state(|state| {
        state.visitor = VisitorSession::default();
    });
}

pub fn session_ready() -> bool {
    with_state(|state| {
        !state.visitor.buvid3.is_empty()
            && !state.visitor.img_key.is_empty()
            && !state.visitor.sub_key.is_empty()
            && now_secs().saturating_sub(state.visitor.keys_at) < KEY_MAX_AGE_SECS
    })
}

pub fn has_visitor() -> bool {
    with_state(|state| !state.visitor.buvid3.is_empty())
}

pub fn has_csrf_for_slot(slot: usize) -> bool {
    if slot >= MAX_ACCOUNT_SLOTS {
        return false;
    }
    with_state(|state| !state.slots[slot].bili_jct.is_empty() && !state.slots[slot].expired)
}

pub fn has_csrf() -> bool {
    has_csrf_for_slot(main_slot())
}

pub fn set_csrf_for_slot(slot: usize, token: &str) {
    if slot >= MAX_ACCOUNT_SLOTS {
        return;
    }
    let clean = token.trim();
    if clean.is_empty() { return; }
    with_state(|state| {
        let s = &mut state.slots[slot];
        s.bili_jct = clean.to_string();
        s.credentials_at = now_secs();
        s.expired = false;
    });
}

pub fn csrf_token_for_slot(slot: usize) -> String {
    if slot >= MAX_ACCOUNT_SLOTS {
        return String::new();
    }
    with_state(|state| {
        let s = &state.slots[slot];
        if s.expired || s.sessdata.is_empty() {
            String::new()
        } else {
            s.bili_jct.clone()
        }
    })
}

pub fn csrf_token() -> String {
    csrf_token_for_slot(main_slot())
}

pub fn logged_in_for_slot(slot: usize) -> bool {
    if slot >= MAX_ACCOUNT_SLOTS {
        return false;
    }
    with_state(|state| state.slots[slot].is_logged_in())
}

pub fn logged_in() -> bool {
    logged_in_for_slot(main_slot())
}

pub fn session_expired_for_slot(slot: usize) -> bool {
    if slot >= MAX_ACCOUNT_SLOTS {
        return false;
    }
    with_state(|state| state.slots[slot].expired)
}

pub fn session_expired() -> bool {
    session_expired_for_slot(main_slot())
}

#[cfg(test)]
pub fn clear_all_slots() {
    clear_credentials_for_slot(0);
    clear_credentials_for_slot(1);
    with_state(|state| {
        state.main_slot = 0;
        state.default_comment_slot = 0;
    });
}

pub fn set_credentials_for_slot(
    slot: usize,
    sessdata: &str,
    bili_jct: &str,
    user_id: &str,
    ckmd5: &str,
    sid: &str,
) -> Result<(), String> {
    let slot = validate_slot(slot)?;
    let sess = sessdata.trim();
    if sess.is_empty() {
        return Err("登录凭据为空".to_string());
    }
    let clean_uid = user_id.trim();
    let parsed_mid = clean_uid.parse::<i64>().unwrap_or(0).max(0);
    with_state(|state| {
        let other = 1 - slot;
        if !state.slots[other].is_logged_in() && state.slots[other].expired {
            let same_uid = (parsed_mid > 0 && state.slots[other].mid == parsed_mid)
                || (!clean_uid.is_empty() && state.slots[other].user_id == clean_uid);
            if same_uid {
                state.slots[other].clear_all();
            }
        }
        let s = &mut state.slots[slot];
        let switching_identity = (s.mid > 0 && parsed_mid > 0 && s.mid != parsed_mid)
            || (!s.user_id.is_empty() && !clean_uid.is_empty() && s.user_id != clean_uid);
        if switching_identity {
            s.uname.clear();
            s.face.clear();
        }
        s.sessdata = sess.to_string();
        s.bili_jct = bili_jct.trim().to_string();
        s.user_id = clean_uid.to_string();
        if parsed_mid > 0 {
            s.mid = parsed_mid;
        }
        s.ckmd5 = ckmd5.trim().to_string();
        s.sid = sid.trim().to_string();
        s.credentials_at = now_secs();
        s.expired = false;

        if !state.slots[state.main_slot].is_logged_in() {
            state.main_slot = slot;
        }
        if !state.slots[state.default_comment_slot].is_logged_in() {
            state.default_comment_slot = slot;
        }
    });
    Ok(())
}

#[cfg(test)]
pub fn set_credentials(
    sessdata: &str,
    bili_jct: &str,
    user_id: &str,
    ckmd5: &str,
    sid: &str,
) -> Result<(), String> {
    set_credentials_for_slot(main_slot(), sessdata, bili_jct, user_id, ckmd5, sid)
}

pub fn restore_credentials_for_slot(slot: usize, body: &str) -> Result<(), String> {
    let slot = validate_slot(slot)?;
    let root = json::parse(body).map_err(|error| format!("登录状态解析失败：{}", error))?;
    let sessdata = root.str_at("sessdata").to_string();
    if sessdata.is_empty() {
        return Err("登录状态为空".to_string());
    }
    set_credentials_for_slot(
        slot,
        &sessdata,
        root.str_at("bili_jct"),
        root.str_at("dede_user_id"),
        root.str_at("dede_user_id_ckmd5"),
        root.str_at("sid"),
    )?;
    let uname = root.str_at("uname").to_string();
    let mid = root.i64_at("mid");
    let face = https_url(root.str_at("face"));
    with_state(|state| {
        let s = &mut state.slots[slot];
        if !uname.is_empty() {
            s.uname = uname;
        }
        if mid > 0 {
            s.mid = mid;
        }
        if !face.is_empty() {
            s.face = face;
        }
    });
    Ok(())
}

#[cfg(test)]
pub fn restore_credentials(body: &str) -> Result<(), String> {
    restore_credentials_for_slot(main_slot(), body)
}

pub fn clear_credentials_for_slot(slot: usize) {
    if slot >= MAX_ACCOUNT_SLOTS {
        return;
    }
    with_state(|state| {
        state.slots[slot].clear_all();
        let other = 1 - slot;
        let other_online = state.slots[other].is_logged_in();
        if state.main_slot == slot {
            state.main_slot = if other_online { other } else { 0 };
        }
        if state.default_comment_slot == slot {
            state.default_comment_slot = if other_online {
                other
            } else if state.slots[state.main_slot].is_logged_in() {
                state.main_slot
            } else {
                0
            };
        }
    });
}

pub fn clear_credentials() {
    let slot = main_slot();
    clear_credentials_for_slot(slot);
}

pub fn set_main_slot(slot: usize) -> Result<(), String> {
    let slot = validate_slot(slot)?;
    with_state(|state| {
        let any_logged_in = state.slots.iter().any(|s| s.is_logged_in());
        if any_logged_in && !state.slots[slot].is_logged_in() {
            return Err("目标账号未登录或已过期".to_string());
        }
        state.main_slot = slot;
        Ok(())
    })
}

pub fn set_default_comment_slot(slot: usize) -> Result<(), String> {
    let slot = validate_slot(slot)?;
    with_state(|state| {
        let any_logged_in = state.slots.iter().any(|s| s.is_logged_in());
        if any_logged_in && !state.slots[slot].is_logged_in() {
            return Err("默认评论账号未登录或已过期".to_string());
        }
        state.default_comment_slot = slot;
        Ok(())
    })
}

pub fn find_other_slot_with_uid(target_slot: usize, user_id: &str) -> Option<usize> {
    if target_slot >= MAX_ACCOUNT_SLOTS {
        return None;
    }
    let clean = user_id.trim();
    let uid = clean.parse::<i64>().unwrap_or(0);
    if clean.is_empty() && uid <= 0 {
        return None;
    }
    let other = 1 - target_slot;
    with_state(|state| {
        let candidate = &state.slots[other];
        if !candidate.is_logged_in() {
            return None;
        }
        let matches_uid = (uid > 0 && candidate.mid == uid)
            || (!clean.is_empty() && !candidate.user_id.is_empty() && candidate.user_id == clean);
        if matches_uid {
            Some(other)
        } else {
            None
        }
    })
}

pub fn slot_for_mid(mid: i64) -> i32 {
    if mid <= 0 {
        return -1;
    }
    with_state(|state| {
        let order = [state.main_slot, 1 - state.main_slot];
        for &idx in &order {
            let s = &state.slots[idx];
            if s.is_logged_in() && s.mid == mid {
                return idx as i32;
            }
        }
        for &idx in &order {
            let s = &state.slots[idx];
            if s.expired && s.mid == mid {
                return idx as i32;
            }
        }
        -1
    })
}

pub fn credential_json_for_slot(slot: usize) -> String {
    if slot >= MAX_ACCOUNT_SLOTS {
        return String::from("{}");
    }
    with_state(|state| {
        let s = &state.slots[slot];
        let mut out = String::with_capacity(512);
        out.push_str("{\"sessdata\":");
        out.push_str(&quote(&s.sessdata));
        out.push_str(",\"bili_jct\":");
        out.push_str(&quote(&s.bili_jct));
        out.push_str(",\"dede_user_id\":");
        out.push_str(&quote(&s.user_id));
        out.push_str(",\"dede_user_id_ckmd5\":");
        out.push_str(&quote(&s.ckmd5));
        out.push_str(",\"sid\":");
        out.push_str(&quote(&s.sid));
        out.push_str(",\"saved_at\":");
        out.push_str(&s.credentials_at.to_string());
        out.push('}');
        out
    })
}

#[cfg(test)]
pub fn credential_json() -> String {
    credential_json_for_slot(main_slot())
}

pub fn account_json() -> String {
    with_state(|state| {
        let s = &state.slots[state.main_slot];
        let mut out = String::with_capacity(360);
        out.push_str("{\"version\":1,\"logged_in\":");
        out.push_str(if s.sessdata.is_empty() { "false" } else { "true" });
        out.push_str(",\"expired\":");
        out.push_str(if s.expired { "true" } else { "false" });
        out.push_str(",\"uname\":");
        out.push_str(&quote(&s.uname));
        out.push_str(",\"mid\":");
        out.push_str(&s.mid.to_string());
        out.push_str(",\"face\":");
        out.push_str(&quote(&s.face));
        out.push('}');
        out
    })
}

pub fn accounts_snapshot_json() -> String {
    with_state(|state| {
        let mut out = String::with_capacity(768);
        out.push_str("{\"version\":2,\"main_slot\":");
        out.push_str(&state.main_slot.to_string());
        out.push_str(",\"default_comment_slot\":");
        out.push_str(&state.default_comment_slot.to_string());
        out.push_str(",\"slots\":[");
        for (idx, s) in state.slots.iter().enumerate() {
            if idx > 0 {
                out.push(',');
            }
            out.push_str("{\"slot\":");
            out.push_str(&idx.to_string());
            out.push_str(",\"logged_in\":");
            out.push_str(if s.is_logged_in() { "true" } else { "false" });
            out.push_str(",\"has_csrf\":");
            out.push_str(if !s.bili_jct.is_empty() && !s.expired { "true" } else { "false" });
            out.push_str(",\"expired\":");
            out.push_str(if s.expired { "true" } else { "false" });
            out.push_str(",\"uname\":");
            out.push_str(&quote(&s.uname));
            out.push_str(",\"mid\":");
            out.push_str(&s.mid.to_string());
            out.push_str(",\"face\":");
            out.push_str(&quote(&s.face));
            out.push('}');
        }
        out.push_str("]}");
        out
    })
}

pub fn cookie_header_for_slot(slot: usize) -> String {
    if slot >= MAX_ACCOUNT_SLOTS {
        return String::new();
    }
    with_state(|state| {
        let mut parts = Vec::with_capacity(7);
        if !state.visitor.buvid3.is_empty() {
            parts.push(format!("buvid3={}", state.visitor.buvid3));
        }
        if !state.visitor.buvid4.is_empty() {
            parts.push(format!("buvid4={}", state.visitor.buvid4));
        }
        let s = &state.slots[slot];
        if !s.sessdata.is_empty() && !s.expired {
            parts.push(format!("SESSDATA={}", s.sessdata));
            if !s.bili_jct.is_empty() {
                parts.push(format!("bili_jct={}", s.bili_jct));
            }
            if !s.user_id.is_empty() {
                parts.push(format!("DedeUserID={}", s.user_id));
            }
            if !s.ckmd5.is_empty() {
                parts.push(format!("DedeUserID__ckMd5={}", s.ckmd5));
            }
            if !s.sid.is_empty() {
                parts.push(format!("sid={}", s.sid));
            }
        }
        parts.join("; ")
    })
}

pub fn cookie_header() -> String {
    cookie_header_for_slot(main_slot())
}

pub fn buvid3() -> String {
    with_state(|state| state.visitor.buvid3.clone())
}

pub fn signed_api_url(path: &str, params: &[(&str, String)]) -> Result<String, String> {
    signed_path(path, params)
}

fn signed_path(path: &str, params: &[(&str, String)]) -> Result<String, String> {
    with_state(|state| {
        let mixin = wbi::mixin_key(&state.visitor.img_key, &state.visitor.sub_key)
            .ok_or_else(|| "WBI 密钥尚未准备".to_string())?;
        let query = wbi::signed_query(params, &mixin, now_secs());
        Ok(format!("{}{}?{}", API, path, query))
    })
}

pub fn feed_url(fresh_idx: i32) -> Result<String, String> {
    let index = fresh_idx.max(1).to_string();
    let params: Vec<(&str, String)> = vec![
        ("ps", "12".to_string()),
        ("fresh_type", "4".to_string()),
        ("feed_version", "V8".to_string()),
        ("fresh_idx", index.clone()),
        ("fresh_idx_1h", index),
        ("fetch_row", "1".to_string()),
        ("brush", "0".to_string()),
        ("homepage_ver", "1".to_string()),
        ("web_location", "1430650".to_string()),
    ];
    signed_path("/x/web-interface/wbi/index/top/feed/rcmd", &params)
}

pub fn popular_url(page: i32) -> Result<String, String> {
    let pn = page.max(1);
    Ok(format!("{}/x/web-interface/popular?ps=20&pn={}", API, pn))
}

pub fn search_url(keyword: &str, page: i32) -> Result<String, String> {
    search_video_url(keyword, page, "totalrank")
}

pub fn search_video_url(keyword: &str, page: i32, order: &str) -> Result<String, String> {
    let query = keyword.trim();
    if query.is_empty() {
        return Err("请输入搜索内容".to_string());
    }
    let clean_order = match order.trim() {
        "click" | "pubdate" | "dm" | "stow" => order.trim(),
        _ => "totalrank",
    };
    Ok(format!(
        "{}/x/web-interface/search/type?search_type=video&keyword={}&page={}&order={}",
        API,
        wbi::percent_encode(query),
        page.max(1),
        clean_order
    ))
}

pub fn search_user_url(keyword: &str, page: i32) -> Result<String, String> {
    let query = keyword.trim();
    if query.is_empty() {
        return Err("请输入搜索内容".to_string());
    }
    Ok(format!(
        "{}/x/web-interface/search/type?search_type=bili_user&keyword={}&page={}",
        API,
        wbi::percent_encode(query),
        page.max(1)
    ))
}

pub fn related_url(bvid: &str) -> Result<String, String> {
    let trimmed = bvid.trim();
    if trimmed.is_empty() {
        return Err("视频编号为空".to_string());
    }
    Ok(format!(
        "{}/x/web-interface/archive/related?bvid={}",
        API,
        wbi::percent_encode(trimmed)
    ))
}

pub fn video_tags_url(bvid: &str) -> Result<String, String> {
    let trimmed = bvid.trim();
    if trimmed.is_empty() {
        return Err("视频编号为空".to_string());
    }
    Ok(format!(
        "{}/x/tag/archive/tags?bvid={}",
        API,
        wbi::percent_encode(trimmed)
    ))
}

pub fn space_card_url(mid: i64) -> Result<String, String> {
    if mid <= 0 {
        return Err("UP主编号无效".to_string());
    }
    Ok(format!(
        "{}/x/web-interface/card?mid={}&photo=true",
        API, mid
    ))
}

pub fn space_acc_info_url(mid: i64) -> Result<String, String> {
    if mid <= 0 {
        return Err("UP主编号无效".to_string());
    }
    let params = vec![("mid", mid.to_string())];
    signed_path("/x/space/wbi/acc/info", &params)
}

pub fn space_videos_url(mid: i64, page: i32, order: &str, keyword: &str) -> Result<String, String> {
    if mid <= 0 {
        return Err("UP主编号无效".to_string());
    }
    let clean_order = match order.trim() {
        "click" | "stow" => order.trim(),
        _ => "pubdate",
    };
    let mut params: Vec<(&str, String)> = vec![
        ("mid", mid.to_string()),
        ("ps", "20".to_string()),
        ("pn", page.max(1).to_string()),
        ("order", clean_order.to_string()),
        ("tid", "0".to_string()),
        ("keyword", keyword.trim().to_string()),
    ];
    let _ = &mut params;
    signed_path("/x/space/wbi/arc/search", &params)
}

pub fn suggest_url(term: &str) -> String {
    format!(
        "{}/main/suggest?term={}&main_ver=v1",
        SUGGEST_API,
        wbi::percent_encode(term.trim())
    )
}

pub fn view_url(bvid: &str) -> Result<String, String> {
    let trimmed = bvid.trim();
    if trimmed.is_empty() {
        return Err("视频编号为空".to_string());
    }
    Ok(format!(
        "{}/x/web-interface/view?bvid={}",
        API,
        wbi::percent_encode(trimmed)
    ))
}

pub fn hot_search_url() -> String {
    format!("{}/main/hotword?limit=10", SUGGEST_API)
}

pub fn search_square_url() -> String {
    format!("{}/x/web-interface/search/square?limit=30", API)
}

pub fn search_default_url() -> String {
    format!("{}/x/web-interface/search/default", API)
}

fn playurl_params(bvid: &str, cid: i64, preferred_qn: i32, fnval: i32) -> Result<Vec<(&'static str, String)>, String> {
    let clean = bvid.trim();
    if clean.is_empty() {
        return Err("视频编号为空".to_string());
    }
    if cid <= 0 {
        return Err("视频分P无效".to_string());
    }
    let qn = preferred_qn.clamp(16, 127);
    Ok(vec![
        ("bvid", clean.to_string()),
        ("cid", cid.to_string()),
        ("qn", qn.to_string()),
        ("fnval", fnval.max(0).to_string()),
        ("fnver", "0".to_string()),
        // DASH clients ask for the fourk bucket so the returned accept_quality
        // can expose real 4K/HDR tracks whenever bit 16 (DASH) is enabled.
        ("fourk", if (fnval & 16) != 0 { "1" } else { "0" }.to_string()),
        ("voice_balance", "1".to_string()),
    ])
}

pub fn player_v2_url(aid: i64, cid: i64, bvid: &str) -> Result<String, String> {
    if cid <= 0 {
        return Err("视频分P无效".to_string());
    }
    let clean = bvid.trim();
    if aid <= 0 && clean.is_empty() {
        return Err("视频编号为空".to_string());
    }
    let mut params: Vec<(&str, String)> = vec![("cid", cid.to_string())];
    if aid > 0 {
        params.push(("aid", aid.to_string()));
    }
    if !clean.is_empty() {
        params.push(("bvid", clean.to_string()));
    }
    signed_path("/x/player/wbi/v2", &params)
}

pub fn videoshot_url(aid: i64, cid: i64, bvid: &str) -> Result<String, String> {
    if cid <= 0 {
        return Err("视频分P无效".to_string());
    }
    let clean = bvid.trim();
    if !clean.is_empty() {
        Ok(format!(
            "{}/x/player/videoshot?bvid={}&cid={}&index=1",
            API,
            wbi::percent_encode(clean),
            cid
        ))
    } else if aid > 0 {
        Ok(format!(
            "{}/x/player/videoshot?aid={}&cid={}&index=1",
            API, aid, cid
        ))
    } else {
        Err("视频编号为空".to_string())
    }
}

pub fn online_total_url(aid: i64, cid: i64, bvid: &str) -> Result<String, String> {
    if cid <= 0 {
        return Err("视频分P无效".to_string());
    }
    let clean = bvid.trim();
    if !clean.is_empty() {
        Ok(format!(
            "{}/x/player/online/total?bvid={}&cid={}",
            API,
            wbi::percent_encode(clean),
            cid
        ))
    } else if aid > 0 {
        Ok(format!(
            "{}/x/player/online/total?aid={}&cid={}",
            API, aid, cid
        ))
    } else {
        Err("视频编号为空".to_string())
    }
}

pub fn playurl_url(bvid: &str, cid: i64, preferred_qn: i32) -> Result<String, String> {
    let params = playurl_params(bvid, cid, preferred_qn, 0)?;
    signed_path("/x/player/wbi/playurl", &params)
}

pub fn dash_playurl_url(bvid: &str, cid: i64, preferred_qn: i32) -> Result<String, String> {
    let params = playurl_params(bvid, cid, preferred_qn, 4048)?;
    signed_path("/x/player/wbi/playurl", &params)
}

pub fn nav_url() -> String {
    format!("{}/x/web-interface/nav", API)
}

pub fn playback_heartbeat_url() -> String {
    format!("{}/x/click-interface/web/heartbeat", API)
}

pub fn playback_heartbeat_body(
    aid: i64,
    cid: i64,
    bvid: &str,
    played_time: i64,
    duration: i64,
    completed: bool,
) -> Result<String, String> {
    if aid <= 0 || cid <= 0 || bvid.trim().is_empty() {
        return Err("播放记录参数无效".to_string());
    }
    let token = csrf_token();
    if token.is_empty() {
        return Err("登录状态缺少 CSRF".to_string());
    }
    let duration = duration.max(0);
    let played = if completed {
        duration
    } else {
        played_time.clamp(0, duration.max(0))
    };
    Ok(format!(
        "aid={}&bvid={}&cid={}&played_time={}&real_played_time={}&type=3&dt=2&play_type=0&csrf={}",
        aid,
        wbi::percent_encode(bvid.trim()),
        cid,
        played,
        played,
        wbi::percent_encode(&token)
    ))
}

pub fn danmaku_segment_url(cid: i64, aid: i64, segment: i32) -> Result<String, String> {
    if cid <= 0 || aid <= 0 {
        return Err("弹幕参数无效".to_string());
    }
    if segment <= 0 {
        return Err("弹幕分段无效".to_string());
    }
    Ok(format!(
        "{}/x/v2/dm/web/seg.so?type=1&oid={}&pid={}&segment_index={}",
        API, cid, aid, segment
    ))
}

pub fn spi_url() -> String {
    format!("{}/x/frontend/finger/spi", API)
}

pub fn theme_dark() -> bool {
    with_state(|state| state.theme_dark)
}

pub fn set_theme_dark(value: bool) {
    with_state(|state| state.theme_dark = value);
}

pub fn dock_expanded() -> bool {
    with_state(|state| state.dock_expanded)
}

pub fn set_dock_expanded(value: bool) {
    with_state(|state| state.dock_expanded = value);
}

pub fn section() -> String {
    with_state(|state| state.section.clone())
}

pub fn select_section(section: &str) -> Result<(), String> {
    match section {
        "home" | "popular" | "dynamic" | "search" | "me" | "settings" => {
            with_state(|state| state.section = section.to_string());
            Ok(())
        }
        _ => Err("未知页面".to_string()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn section_only_accepts_known_ids() {
        assert!(select_section("home").is_ok());
        assert!(select_section("dynamic").is_ok());
        assert!(select_section("history").is_err());
        assert_eq!(section(), "dynamic");
        assert!(select_section("home").is_ok());
    }

    #[test]
    fn visitor_ingest_requires_data() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        assert!(ingest_spi("{\"code\":0,\"data\":{\"b_3\":\"x\"}}").is_ok());
        assert!(ingest_spi("{\"code\":-1}").is_err());
        assert!(cookie_header().contains("buvid3=x"));
    }

    #[test]
    fn credentials_round_trip_and_cookie() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        clear_credentials();
        set_credentials("sess%2Cdata", "csrf", "42", "ck", "sid").unwrap();
        assert!(logged_in());
        assert!(cookie_header().contains("SESSDATA=sess%2Cdata"));
        assert!(cookie_header().contains("bili_jct=csrf"));
        let stored = credential_json();
        clear_credentials();
        restore_credentials(&stored).unwrap();
        assert!(logged_in());
        clear_credentials();
        assert!(!logged_in());
    }

    #[test]
    fn validated_nav_marks_expired_and_clears_credentials() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        clear_all_slots();
        set_credentials("sess", "csrf", "42", "ck", "sid").unwrap();
        let body = r#"{"code":-101,"data":{"isLogin":false,"wbi_img":{"img_url":"https://i0.hdslb.com/bfs/wbi/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.png","sub_url":"https://i0.hdslb.com/bfs/wbi/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.png"}}}"#;
        ingest_nav_validated(body).unwrap();
        assert!(session_expired());
        assert!(!logged_in());
        assert!(!cookie_header().contains("SESSDATA"));
        clear_all_slots();
    }

    #[test]
    fn dual_slots_isolate_cookie_and_csrf() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        clear_all_slots();
        set_credentials_for_slot(0, "sess_main", "csrf_main", "1001", "ck0", "sid0").unwrap();
        set_credentials_for_slot(1, "sess_sub", "csrf_sub", "2002", "ck1", "sid1").unwrap();

        let c0 = cookie_header_for_slot(0);
        let c1 = cookie_header_for_slot(1);
        assert!(c0.contains("SESSDATA=sess_main") && c0.contains("bili_jct=csrf_main"));
        assert!(!c0.contains("sess_sub") && !c0.contains("csrf_sub"));
        assert!(c1.contains("SESSDATA=sess_sub") && c1.contains("bili_jct=csrf_sub"));
        assert!(!c1.contains("sess_main") && !c1.contains("csrf_main"));
        assert_eq!(csrf_token_for_slot(0), "csrf_main");
        assert_eq!(csrf_token_for_slot(1), "csrf_sub");
        clear_all_slots();
    }

    #[test]
    fn nav_expiry_only_expires_target_slot() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        clear_all_slots();
        set_credentials_for_slot(0, "sess_0", "csrf_0", "1001", "", "").unwrap();
        set_credentials_for_slot(1, "sess_1", "csrf_1", "2002", "", "").unwrap();
        ingest_nav_validated_for_slot(
            1,
            r#"{"code":0,"data":{"isLogin":true,"mid":2002,"uname":"副号B","face":"//i0.hdslb.com/b.jpg","wbi_img":{"img_url":"https://i0.hdslb.com/bfs/wbi/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.png","sub_url":"https://i0.hdslb.com/bfs/wbi/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.png"}}}"#,
        ).unwrap();
        ingest_nav_validated_for_slot(
            1,
            r#"{"code":-101,"data":{"isLogin":false,"wbi_img":{"img_url":"https://i0.hdslb.com/bfs/wbi/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.png","sub_url":"https://i0.hdslb.com/bfs/wbi/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.png"}}}"#,
        ).unwrap();

        assert!(logged_in_for_slot(0));
        assert!(!session_expired_for_slot(0));
        assert!(cookie_header_for_slot(0).contains("SESSDATA=sess_0"));

        assert!(!logged_in_for_slot(1));
        assert!(session_expired_for_slot(1));
        assert!(!cookie_header_for_slot(1).contains("SESSDATA"));
        let snap = accounts_snapshot_json();
        assert!(snap.contains("副号B"));
        clear_all_slots();
    }

    #[test]
    fn switching_main_slot_preserves_default_comment_slot() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        clear_all_slots();
        set_credentials_for_slot(0, "sess_0", "csrf_0", "1001", "", "").unwrap();
        set_credentials_for_slot(1, "sess_1", "csrf_1", "2002", "", "").unwrap();
        set_default_comment_slot(1).unwrap();
        assert_eq!(main_slot(), 0);
        assert_eq!(default_comment_slot(), 1);

        set_main_slot(1).unwrap();
        assert_eq!(main_slot(), 1);
        assert_eq!(default_comment_slot(), 1);

        set_main_slot(0).unwrap();
        assert_eq!(main_slot(), 0);
        assert_eq!(default_comment_slot(), 1);
        clear_all_slots();
    }

    #[test]
    fn logout_main_slot_auto_promotes_remaining_online_slot() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        clear_all_slots();
        set_credentials_for_slot(0, "sess_0", "csrf_0", "1001", "", "").unwrap();
        set_credentials_for_slot(1, "sess_1", "csrf_1", "2002", "", "").unwrap();
        assert_eq!(main_slot(), 0);
        clear_credentials_for_slot(0);
        assert!(!logged_in_for_slot(0));
        assert!(logged_in_for_slot(1));
        assert_eq!(main_slot(), 1);
        assert_eq!(default_comment_slot(), 1);
        assert!(cookie_header().contains("SESSDATA=sess_1"));

        // Re-login slot 0 and logout secondary slot 0 leaves main slot 1 untouched.
        set_credentials_for_slot(0, "sess_0b", "csrf_0b", "1001", "", "").unwrap();
        assert_eq!(main_slot(), 1);
        clear_credentials_for_slot(0);
        assert_eq!(main_slot(), 1);
        assert!(logged_in_for_slot(1));
        clear_all_slots();
    }

    #[test]
    fn slot_for_mid_matches_both_accounts() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        clear_all_slots();
        set_credentials_for_slot(0, "sess_0", "csrf_0", "1001", "", "").unwrap();
        set_credentials_for_slot(1, "sess_1", "csrf_1", "2002", "", "").unwrap();
        assert_eq!(slot_for_mid(1001), 0);
        assert_eq!(slot_for_mid(2002), 1);
        assert_eq!(slot_for_mid(9999), -1);
        assert_eq!(slot_for_mid(0), -1);
        clear_all_slots();
    }

    #[test]
    fn legacy_single_account_restore_maps_to_slot_zero() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        clear_all_slots();
        restore_credentials(r#"{"sessdata":"legacy","bili_jct":"legacy_jct","dede_user_id":"777","uname":"老号","mid":777}"#).unwrap();
        assert_eq!(main_slot(), 0);
        assert!(logged_in_for_slot(0));
        assert!(!logged_in_for_slot(1));
        assert_eq!(slot_for_mid(777), 0);
        clear_all_slots();
    }

    #[test]
    fn videoshot_url_builds_bvid_or_aid_query() {
        let with_bvid = videoshot_url(12, 345, "BV1xx411c7mD").unwrap();
        assert_eq!(
            with_bvid,
            "https://api.bilibili.com/x/player/videoshot?bvid=BV1xx411c7mD&cid=345&index=1"
        );
        let with_aid = videoshot_url(12, 345, "").unwrap();
        assert_eq!(
            with_aid,
            "https://api.bilibili.com/x/player/videoshot?aid=12&cid=345&index=1"
        );
        assert!(videoshot_url(0, 345, "").is_err());
        assert!(videoshot_url(12, 0, "BV1xx").is_err());
    }

    #[test]
    fn online_total_url_builds_bvid_or_aid_query() {
        let with_bvid = online_total_url(12, 345, "BV1xx411c7mD").unwrap();
        assert_eq!(
            with_bvid,
            "https://api.bilibili.com/x/player/online/total?bvid=BV1xx411c7mD&cid=345"
        );
        let with_aid = online_total_url(12, 345, "").unwrap();
        assert_eq!(
            with_aid,
            "https://api.bilibili.com/x/player/online/total?aid=12&cid=345"
        );
        assert!(online_total_url(0, 345, "").is_err());
        assert!(online_total_url(12, 0, "BV1xx").is_err());
    }

    #[test]
    fn dash_playurl_params_enable_4048_and_fourk() {
        let params = playurl_params("BV1xx411c7mD", 345, 116, 4048).unwrap();
        assert!(params.iter().any(|(k, v)| *k == "fnval" && v == "4048"));
        assert!(params.iter().any(|(k, v)| *k == "fourk" && v == "1"));
        let durl_params = playurl_params("BV1xx411c7mD", 345, 80, 0).unwrap();
        assert!(durl_params.iter().any(|(k, v)| *k == "fnval" && v == "0"));
        assert!(durl_params.iter().any(|(k, v)| *k == "fourk" && v == "0"));
    }
}
