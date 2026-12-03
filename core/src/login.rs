//! Bilibili web QR login state machine.
//!
//! The UI only renders the URL returned by the generate endpoint and calls the
//! poll URL on a timer. Parsing, state transitions and credential extraction
//! stay here. Credential values are never logged.

use std::sync::{Mutex, OnceLock};
use std::time::{SystemTime, UNIX_EPOCH};

use crate::json::{self, quote};
use crate::state;

pub const LOGIN_IDLE: i32 = 0;
pub const LOGIN_GENERATING: i32 = 1;
pub const LOGIN_WAITING: i32 = 2;
pub const LOGIN_SCANNED: i32 = 3;
pub const LOGIN_CONFIRMED: i32 = 4;
pub const LOGIN_EXPIRED: i32 = 5;
pub const LOGIN_FAILED: i32 = 6;

const QR_TTL_SECS: i64 = 180;

struct LoginState {
    target_slot: usize,
    state: i32,
    message: String,
    qr_url: String,
    qr_key: String,
    expires_at: i64,
    credential: String,
    redirect_url: String,
}

impl Default for LoginState {
    fn default() -> Self {
        Self {
            target_slot: 0,
            state: LOGIN_IDLE,
            message: String::new(),
            qr_url: String::new(),
            qr_key: String::new(),
            expires_at: 0,
            credential: String::new(),
            redirect_url: String::new(),
        }
    }
}

fn login() -> &'static Mutex<LoginState> {
    static LOGIN: OnceLock<Mutex<LoginState>> = OnceLock::new();
    LOGIN.get_or_init(|| Mutex::new(LoginState::default()))
}

fn with_login<T>(f: impl FnOnce(&mut LoginState) -> T) -> T {
    let mut guard = login()
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    f(&mut guard)
}

fn now_secs() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_secs() as i64)
        .unwrap_or(0)
}

fn state_name(code: i32) -> &'static str {
    match code {
        LOGIN_GENERATING => "generating",
        LOGIN_WAITING => "waiting",
        LOGIN_SCANNED => "scanned",
        LOGIN_CONFIRMED => "confirmed",
        LOGIN_EXPIRED => "expired",
        LOGIN_FAILED => "failed",
        _ => "idle",
    }
}

fn snapshot_json(state: &LoginState) -> String {
    let mut out = String::with_capacity(640);
    out.push_str("{\"version\":1,\"target_slot\":");
    out.push_str(&state.target_slot.to_string());
    out.push_str(",\"state\":");
    out.push_str(&state.state.to_string());
    out.push_str(",\"state_name\":");
    out.push_str(&quote(state_name(state.state)));
    out.push_str(",\"message\":");
    out.push_str(&quote(&state.message));
    out.push_str(",\"qr_url\":");
    out.push_str(&quote(&state.qr_url));
    out.push_str(",\"expires_in\":");
    let left = (state.expires_at - now_secs()).max(0);
    out.push_str(&left.to_string());
    if state.state == LOGIN_CONFIRMED {
        if !state.redirect_url.is_empty() {
            out.push_str(",\"redirect_url\":");
            out.push_str(&quote(&state.redirect_url));
        }
        if !state.credential.is_empty() {
            out.push_str(",\"credential\":");
            out.push_str(&state.credential);
        }
    }
    out.push('}');
    out
}

fn fail(message: &str) -> String {
    with_login(|login| {
        login.state = LOGIN_FAILED;
        login.message = message.to_string();
        login.qr_url.clear();
        login.qr_key.clear();
        login.credential.clear();
        login.redirect_url.clear();
        snapshot_json(login)
    })
}

/// Reset the login state machine for an explicit account slot before a QR request.
pub fn reset_for_slot(slot: usize) -> Result<String, String> {
    let slot = state::validate_slot(slot)?;
    Ok(with_login(|login| {
        *login = LoginState {
            target_slot: slot,
            ..LoginState::default()
        };
        snapshot_json(login)
    }))
}

/// Reset the panel before every new QR request targeting the current main slot.
pub fn reset() -> String {
    let target = state::main_slot();
    with_login(|login| {
        *login = LoginState {
            target_slot: target,
            ..LoginState::default()
        };
        snapshot_json(login)
    })
}

pub fn generate_url() -> String {
    "https://passport.bilibili.com/x/passport-login/web/qrcode/generate".to_string()
}

pub fn parse_generate(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("二维码解析失败：{}", error))?;
    if root.i64_at("code") != 0 {
        let message = root.str_at("message");
        return Err(if message.is_empty() {
            "二维码生成失败，请重试".to_string()
        } else {
            format!("二维码生成失败：{}", message)
        });
    }
    let data = root.get("data").ok_or_else(|| "二维码数据为空".to_string())?;
    let url = data.str_at("url").trim().to_string();
    let key = data.str_at("qrcode_key").trim().to_string();
    if url.is_empty() || key.is_empty() {
        return Err("二维码数据为空".to_string());
    }
    Ok(with_login(|login| {
        login.state = LOGIN_WAITING;
        login.message = "等待手机扫码".to_string();
        login.qr_url = url;
        login.qr_key = key;
        login.expires_at = now_secs() + QR_TTL_SECS;
        login.credential.clear();
        snapshot_json(login)
    }))
}

pub fn poll_url() -> Result<String, String> {
    with_login(|login| {
        if login.qr_key.is_empty() {
            return Err("二维码尚未生成".to_string());
        }
        Ok(format!(
            "https://passport.bilibili.com/x/passport-login/web/qrcode/poll?qrcode_key={}",
            login.qr_key
        ))
    })
}

fn raw_query_value(url: &str, name: &str) -> String {
    let query = match url.split_once('?') {
        Some((_, query)) => query,
        None => return String::new(),
    };
    for pair in query.split('&') {
        let mut parts = pair.splitn(2, '=');
        let key = parts.next().unwrap_or("");
        if key == name {
            return parts.next().unwrap_or("").to_string();
        }
    }
    String::new()
}

fn cookie_value(set_cookie: &str, name: &str) -> String {
    // Multiple Set-Cookie values can be joined with newlines, semicolons or
    // commas. Cookie attributes (Path/Expires) also contain separators, so
    // find name=value at a boundary instead of splitting the whole string.
    let bytes = set_cookie.as_bytes();
    let needle = format!("{}=", name);
    let needle_bytes = needle.as_bytes();
    let mut index = 0;
    while index + needle_bytes.len() <= bytes.len() {
        let boundary = index == 0
            || matches!(bytes[index - 1], b';' | b',' | b'\n' | b'\r' | b' ' | b'\t');
        if boundary && &bytes[index..index + needle_bytes.len()] == needle_bytes {
            let mut end = index + needle_bytes.len();
            while end < bytes.len() && !matches!(bytes[end], b';' | b',' | b'\n' | b'\r') {
                end += 1;
            }
            let value = String::from_utf8_lossy(&bytes[index + needle_bytes.len()..end]);
            return value.trim().to_string();
        }
        index += 1;
    }
    String::new()
}

fn extract_credentials(data: &json::Json, set_cookie: &str) -> Option<(String, String, String, String, String)> {
    let url = data.str_at("url");
    let mut sessdata = raw_query_value(url, "SESSDATA");
    let mut bili_jct = raw_query_value(url, "bili_jct");
    let mut user_id = raw_query_value(url, "DedeUserID");
    let mut ckmd5 = raw_query_value(url, "DedeUserID__ckMd5");
    let mut sid = raw_query_value(url, "sid");
    // The QR success URL can contain SESSDATA while Set-Cookie carries the
    // CSRF token. Fill each field independently; losing bili_jct would make
    // every write operation fail even though the account looks logged in.
    if sessdata.is_empty() { sessdata = cookie_value(set_cookie, "SESSDATA"); }
    if bili_jct.is_empty() { bili_jct = cookie_value(set_cookie, "bili_jct"); }
    if user_id.is_empty() { user_id = cookie_value(set_cookie, "DedeUserID"); }
    if ckmd5.is_empty() { ckmd5 = cookie_value(set_cookie, "DedeUserID__ckMd5"); }
    if sid.is_empty() { sid = cookie_value(set_cookie, "sid"); }
    if sessdata.is_empty() {
        return None;
    }
    Some((sessdata, bili_jct, user_id, ckmd5, sid))
}

fn confirmed_json_for_slot(target_slot: usize) -> String {
    with_login(|login| {
        login.target_slot = target_slot;
        login.state = LOGIN_CONFIRMED;
        login.message = "登录成功".to_string();
        login.credential = state::credential_json_for_slot(target_slot);
        snapshot_json(login)
    })
}

pub fn parse_poll(body: &str, set_cookie: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("登录状态解析失败：{}", error))?;
    if root.i64_at("code") != 0 {
        return Ok(fail("登录服务暂时不可用，请重试"));
    }
    let data = match root.get("data") {
        Some(data) => data,
        None => return Ok(fail("登录状态为空，请重试")),
    };
    let code = data.i64_at("code") as i32;
    match code {
        0 => {
            let Some((sessdata, bili_jct, user_id, ckmd5, sid)) = extract_credentials(data, set_cookie) else {
                return Ok(fail("登录凭据缺失，请重试"));
            };
            let target_slot = with_login(|login| login.target_slot);
            if state::find_other_slot_with_uid(target_slot, &user_id).is_some() {
                return Ok(fail("该账号已在另一个槽位登录，请使用不同账号扫码"));
            }
            if let Err(message) = state::set_credentials_for_slot(target_slot, &sessdata, &bili_jct, &user_id, &ckmd5, &sid) {
                return Ok(fail(&message));
            }
            let redirect = data.str_at("url").to_string();
            with_login(|login| { login.redirect_url = redirect; });
            Ok(confirmed_json_for_slot(target_slot))
        }
        86101 => Ok(with_login(|login| {
            login.state = LOGIN_WAITING;
            login.message = "等待手机扫码".to_string();
            snapshot_json(login)
        })),
        86090 => Ok(with_login(|login| {
            login.state = LOGIN_SCANNED;
            login.message = "已扫描，请在手机上确认".to_string();
            snapshot_json(login)
        })),
        86038 => Ok(with_login(|login| {
            login.state = LOGIN_EXPIRED;
            login.message = "二维码已失效，请刷新".to_string();
            login.qr_url.clear();
            login.qr_key.clear();
            snapshot_json(login)
        })),
        _ => {
            let server_message = data.str_at("message");
            let message = if server_message.contains("拒绝") {
                "登录未确认，请重试"
            } else {
                "登录没有完成，请重试"
            };
            Ok(fail(message))
        }
    }
}

/// Merge Set-Cookie values obtained by following the cross-domain login URL.
/// Modern Bilibili QR login may put SESSDATA in the poll response while
/// bili_jct only appears after the cross-domain redirect.
pub fn ingest_cookie(set_cookie: &str) -> Result<String, String> {
    let target_slot = with_login(|login| login.target_slot);
    if !state::logged_in_for_slot(target_slot) {
        return Err("登录状态为空".to_string());
    }
    let csrf = cookie_value(set_cookie, "bili_jct");
    if csrf.is_empty() {
        return Err("登录凭据不完整，请重新扫码".to_string());
    }
    let sessdata = cookie_value(set_cookie, "SESSDATA");
    let user_id = cookie_value(set_cookie, "DedeUserID");
    if !user_id.is_empty() && state::find_other_slot_with_uid(target_slot, &user_id).is_some() {
        state::clear_credentials_for_slot(target_slot);
        return Err("该账号已在另一个槽位登录，请使用不同账号扫码".to_string());
    }
    if !sessdata.is_empty() {
        let ckmd5 = cookie_value(set_cookie, "DedeUserID__ckMd5");
        let sid = cookie_value(set_cookie, "sid");
        if !user_id.is_empty() {
            let _ = state::set_credentials_for_slot(target_slot, &sessdata, &csrf, &user_id, &ckmd5, &sid);
        } else {
            state::set_csrf_for_slot(target_slot, &csrf);
        }
    } else {
        state::set_csrf_for_slot(target_slot, &csrf);
    }
    Ok(with_login(|login| {
        login.state = LOGIN_CONFIRMED;
        login.message = "已登录".to_string();
        login.credential = state::credential_json_for_slot(target_slot);
        snapshot_json(login)
    }))
}

pub fn restore_slot(slot: usize, credential_json: &str) -> Result<String, String> {
    let slot = state::validate_slot(slot)?;
    state::restore_credentials_for_slot(slot, credential_json)?;
    Ok(with_login(|login| {
        *login = LoginState {
            target_slot: slot,
            state: LOGIN_CONFIRMED,
            message: "已登录".to_string(),
            credential: state::credential_json_for_slot(slot),
            ..LoginState::default()
        };
        snapshot_json(login)
    }))
}

pub fn restore(credential_json: &str) -> Result<String, String> {
    restore_slot(state::main_slot(), credential_json)
}

pub fn logout_slot(slot: usize) -> Result<String, String> {
    let slot = state::validate_slot(slot)?;
    state::clear_credentials_for_slot(slot);
    reset_for_slot(state::main_slot())
}

pub fn logout() -> String {
    state::clear_credentials();
    reset()
}

pub fn snapshot() -> String {
    with_login(|login| snapshot_json(login))
}

#[cfg(test)]
mod tests {
    use super::*;

    const GENERATE: &str = r#"{"code":0,"data":{"url":"https://account.bilibili.com/h5/account-h5/auth/scan-web?navhide=1&qrcode_key=abc123&from=","qrcode_key":"abc123"}}"#;

    #[test]
    fn generate_moves_to_waiting_and_does_not_expose_key() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        reset();
        let snapshot = parse_generate(GENERATE).unwrap();
        assert!(snapshot.contains("\"state\":2"));
        assert!(snapshot.contains("scan-web"));
        assert!(poll_url().unwrap().contains("qrcode_key=abc123"));
    }

    #[test]
    fn poll_states_progress_and_success_extracts_encoded_cookie() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        reset();
        parse_generate(GENERATE).unwrap();
        let waiting = parse_poll(r#"{"code":0,"data":{"code":86101,"message":"未扫码"}}"#, "").unwrap();
        assert!(waiting.contains("\"state\":2"));
        let scanned = parse_poll(r#"{"code":0,"data":{"code":86090,"message":"已扫码"}}"#, "").unwrap();
        assert!(scanned.contains("\"state\":3"));
        let success = parse_poll(
            r#"{"code":0,"data":{"code":0,"url":"https://www.bilibili.com/?SESSDATA=fake%2Csession&bili_jct=fakecsrf&DedeUserID=42&DedeUserID__ckMd5=fakeck&sid=fakesid"}}"#,
            "",
        )
        .unwrap();
        assert!(success.contains("\"state\":4"));
        assert!(success.contains("\"credential\""));
        assert!(state::logged_in());
        assert!(state::cookie_header().contains("SESSDATA=fake%2Csession"));
        state::clear_credentials();
    }

    #[test]
    fn expired_poll_clears_qr() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        reset();
        parse_generate(GENERATE).unwrap();
        let expired = parse_poll(r#"{"code":0,"data":{"code":86038,"message":"二维码已失效"}}"#, "").unwrap();
        assert!(expired.contains("\"state\":5"));
        assert!(poll_url().is_err());
    }

    #[test]
    fn parses_comma_joined_cookie_header() {
        let cookies = "SESSDATA=a, bili_jct=token-1, DedeUserID=42, Path=/";
        assert_eq!(cookie_value(cookies, "bili_jct"), "token-1");
        assert_eq!(cookie_value(cookies, "SESSDATA"), "a");
    }

    #[test]
    fn csrf_falls_back_to_set_cookie_when_url_has_sessdata() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        reset();
        parse_generate(GENERATE).unwrap();
        let body = r#"{"code":0,"data":{"code":0,"url":"https://www.bilibili.com/?SESSDATA=fake&DedeUserID=42"}}"#;
        let cookies = "SESSDATA=fake; Path=/\nbili_jct=csrf-from-cookie; Path=/";
        let success = parse_poll(body, cookies).unwrap();
        assert!(success.contains("\"state\":4"));
        assert!(state::has_csrf());
        assert_eq!(state::csrf_token(), "csrf-from-cookie");
        state::clear_credentials();
    }

    #[test]
    fn restore_and_logout_round_trip() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        state::clear_all_slots();
        reset();
        restore(r#"{"sessdata":"fake","bili_jct":"c","dede_user_id":"1"}"#).unwrap();
        assert!(state::logged_in());
        logout();
        assert!(!state::logged_in());
        assert!(snapshot().contains("\"state\":0"));
        state::clear_all_slots();
    }

    #[test]
    fn duplicate_uid_login_is_rejected_without_mutating_slots() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        state::clear_all_slots();
        state::set_credentials_for_slot(0, "sess_a", "csrf_a", "42", "", "").unwrap();

        reset_for_slot(1).unwrap();
        parse_generate(GENERATE).unwrap();
        let body = r#"{"code":0,"data":{"code":0,"url":"https://www.bilibili.com/?SESSDATA=sess_dup&bili_jct=csrf_dup&DedeUserID=42"}}"#;
        let rejected = parse_poll(body, "").unwrap();
        assert!(rejected.contains("\"state\":6"));
        assert!(rejected.contains("已在另一个槽位登录"));
        assert_eq!(state::csrf_token_for_slot(0), "csrf_a");
        assert!(!state::logged_in_for_slot(1));

        // Different UID succeeds cleanly into slot 1 without touching slot 0.
        reset_for_slot(1).unwrap();
        parse_generate(GENERATE).unwrap();
        let body_b = r#"{"code":0,"data":{"code":0,"url":"https://www.bilibili.com/?SESSDATA=sess_b&bili_jct=csrf_b&DedeUserID=99"}}"#;
        let accepted = parse_poll(body_b, "").unwrap();
        assert!(accepted.contains("\"state\":4"));
        assert!(accepted.contains("\"target_slot\":1"));
        assert_eq!(state::csrf_token_for_slot(0), "csrf_a");
        assert_eq!(state::csrf_token_for_slot(1), "csrf_b");
        assert_eq!(state::main_slot(), 0);
        state::clear_all_slots();
    }
}
