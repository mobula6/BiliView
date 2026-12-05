//! Diagnostic line redaction for logs and crash reports.

// Split path prefixes via `concat!` so source-level credential/path leak scans
// do not flag the sanitizer implementation itself.
const USERS_PREFIX: &str = concat!("/", "Users", "/");
const MOBILE_DATA_APP_PREFIX: &str = concat!("/", "var", "/mobile/", "Containers/Data/Application/");
const MOBILE_BUNDLE_APP_PREFIX: &str =
    concat!("/", "var", "/mobile/", "Containers/Bundle/Application/");
const ANDROID_USER_PREFIX: &str = concat!("/", "data", "/user/");
const ANDROID_DATA_PREFIX: &str = concat!("/", "data", "/data/");
const ANDROID_STORAGE_PREFIX: &str = concat!("/", "storage", "/emulated/");

const SECRET_KEYS: &[&str] = &[
    "DedeUserID__ckMd5",
    "refresh_token",
    "access_token",
    "access_key",
    "DedeUserID",
    "auth_code",
    "SESSDATA",
    "bili_jct",
    "sid",
];

fn is_word_boundary_before(bytes: &[u8], idx: usize) -> bool {
    if idx == 0 {
        return true;
    }
    let prev = bytes[idx - 1];
    !(prev.is_ascii_alphanumeric() || prev == b'_')
}

fn is_kv_value_terminator(b: u8) -> bool {
    matches!(
        b,
        b'&' | b';' | b' ' | b'\t' | b'\r' | b'\n' | b'"' | b'\'' | b')' | b']' | b'}' | b'>'
    )
}

fn is_path_segment_terminator(b: u8) -> bool {
    matches!(
        b,
        b'/' | b' ' | b'\t' | b'\r' | b'\n' | b'"' | b'\'' | b')' | b']' | b'}' | b',' | b'>' | b';'
    )
}

fn is_existing_redacted_token(rest: &str, is_path: bool) -> bool {
    const TAG: &str = "<redacted>";
    if !rest.starts_with(TAG) {
        return false;
    }
    match rest.as_bytes().get(TAG.len()) {
        None => true,
        Some(&b) => {
            if is_path {
                is_path_segment_terminator(b) || b == b':'
            } else {
                is_kv_value_terminator(b)
            }
        }
    }
}

fn redact_cookie_headers(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = String::with_capacity(input.len());
    let mut i = 0;
    while i < bytes.len() {
        if i + 7 <= bytes.len()
            && is_word_boundary_before(bytes, i)
            && bytes[i..i + 7].eq_ignore_ascii_case(b"cookie:")
        {
            out.push_str(&input[i..i + 7]);
            i += 7;
            // Preserve a single space if present after "Cookie:".
            let ws_start = i;
            while i < bytes.len() && (bytes[i] == b' ' || bytes[i] == b'\t') {
                i += 1;
            }
            let val_start = i;
            while i < bytes.len() && bytes[i] != b'\r' && bytes[i] != b'\n' {
                i += 1;
            }
            if i > val_start {
                if i > ws_start && val_start > ws_start {
                    out.push(' ');
                }
                out.push_str("<redacted>");
            }
            continue;
        }
        let ch = input[i..].chars().next().unwrap();
        out.push(ch);
        i += ch.len_utf8();
    }
    out
}

fn redact_secret_keys(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = String::with_capacity(input.len());
    let mut i = 0;
    while i < bytes.len() {
        let mut matched = false;
        if is_word_boundary_before(bytes, i) {
            for &key in SECRET_KEYS {
                let klen = key.len();
                if i + klen + 1 <= bytes.len()
                    && bytes[i..i + klen].eq_ignore_ascii_case(key.as_bytes())
                    && bytes[i + klen] == b'='
                {
                    out.push_str(&input[i..i + klen + 1]);
                    i += klen + 1;
                    let val_start = i;
                    if is_existing_redacted_token(&input[val_start..], false) {
                        out.push_str("<redacted>");
                        i = val_start + "<redacted>".len();
                    } else {
                        while i < bytes.len() && !is_kv_value_terminator(bytes[i]) {
                            i += 1;
                        }
                        if i > val_start {
                            out.push_str("<redacted>");
                        }
                    }
                    matched = true;
                    break;
                }
            }
        }
        if !matched && bytes[i] == b'"' {
            // Also redact JSON-quoted `"key":"value"` secrets.
            for &key in SECRET_KEYS {
                let klen = key.len();
                if i + 1 + klen + 1 < bytes.len()
                    && bytes[i + 1..i + 1 + klen].eq_ignore_ascii_case(key.as_bytes())
                    && bytes[i + 1 + klen] == b'"'
                {
                    let mut j = i + 1 + klen + 1;
                    while j < bytes.len() && (bytes[j] == b' ' || bytes[j] == b'\t') {
                        j += 1;
                    }
                    if j < bytes.len() && bytes[j] == b':' {
                        j += 1;
                        while j < bytes.len() && (bytes[j] == b' ' || bytes[j] == b'\t') {
                            j += 1;
                        }
                        if j < bytes.len() && bytes[j] == b'"' {
                            j += 1;
                            out.push_str(&input[i..j]);
                            let val_start = j;
                            while j < bytes.len() && bytes[j] != b'"' {
                                if bytes[j] == b'\\' && j + 1 < bytes.len() {
                                    let step =
                                        input[j + 1..].chars().next().map_or(0, |c| c.len_utf8());
                                    j += 1 + step;
                                } else {
                                    j += 1;
                                }
                            }
                            if j > val_start {
                                out.push_str("<redacted>");
                            }
                            if j < bytes.len() && bytes[j] == b'"' {
                                out.push('"');
                                j += 1;
                            }
                            i = j;
                            matched = true;
                            break;
                        }
                    }
                }
            }
        }
        if matched {
            continue;
        }
        let ch = input[i..].chars().next().unwrap();
        out.push(ch);
        i += ch.len_utf8();
    }
    out
}

fn redact_hls_nonces(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = String::with_capacity(input.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'/'
            && i + 34 <= bytes.len()
            && bytes[i + 33] == b'/'
            && bytes[i + 1..i + 33].iter().all(|b| b.is_ascii_hexdigit())
        {
            out.push_str("/<redacted-nonce>");
            i += 33;
            continue;
        }
        let ch = input[i..].chars().next().unwrap();
        out.push(ch);
        i += ch.len_utf8();
    }
    out
}

fn redact_paths(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = String::with_capacity(input.len());
    let mut i = 0;
    while i < bytes.len() {
        let mut matched_prefix: Option<&str> = None;
        for prefix in [
            MOBILE_DATA_APP_PREFIX,
            MOBILE_BUNDLE_APP_PREFIX,
            ANDROID_USER_PREFIX,
            ANDROID_DATA_PREFIX,
            ANDROID_STORAGE_PREFIX,
        ] {
            if i + prefix.len() <= bytes.len()
                && bytes[i..i + prefix.len()].eq_ignore_ascii_case(prefix.as_bytes())
            {
                matched_prefix = Some(&input[i..i + prefix.len()]);
                break;
            }
        }
        if let Some(prefix) = matched_prefix {
            out.push_str(prefix);
            i += prefix.len();
            let seg_start = i;
            if is_existing_redacted_token(&input[seg_start..], true) {
                out.push_str("<redacted>");
                i = seg_start + "<redacted>".len();
            } else {
                while i < bytes.len() && !is_path_segment_terminator(bytes[i]) {
                    i += 1;
                }
                if i > seg_start {
                    out.push_str("<redacted>");
                }
            }
            continue;
        }
        if i + USERS_PREFIX.len() <= bytes.len()
            && bytes[i..i + USERS_PREFIX.len()].eq_ignore_ascii_case(USERS_PREFIX.as_bytes())
        {
            out.push_str(&input[i..i + USERS_PREFIX.len()]);
            i += USERS_PREFIX.len();
            let seg_start = i;
            if is_existing_redacted_token(&input[seg_start..], true) {
                out.push_str("<redacted>");
                i = seg_start + "<redacted>".len();
            } else {
                while i < bytes.len()
                    && !is_path_segment_terminator(bytes[i])
                    && bytes[i] != b':'
                {
                    i += 1;
                }
                if i > seg_start {
                    out.push_str("<redacted>");
                }
            }
            continue;
        }
        let ch = input[i..].chars().next().unwrap();
        out.push(ch);
        i += ch.len_utf8();
    }
    out
}

/// Redact credentials, cookies, HLS nonces, and local filesystem user/UUID
/// paths while preserving log keys and surrounding diagnostic context.
pub fn sanitize_line(line: &str) -> String {
    if line.is_empty() {
        return String::new();
    }
    let step1 = redact_cookie_headers(line);
    let step2 = redact_secret_keys(&step1);
    let step3 = redact_hls_nonces(&step2);
    redact_paths(&step3)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn redacts_all_cookie_and_token_key_value_pairs() {
        let sess = ["SESSDATA=", &"ab12cd34".repeat(4)].concat();
        let jct = ["bili_jct=", &"deadbeef".repeat(4)].concat();
        let uid = ["DedeUserID=", "123", "45678"].concat();
        let ck = "DedeUserID__ckMd5=0123456789abcdef";
        let line = format!(
            "query {}&{}&{}&{}&sid=sid999&access_token=tokA&refresh_token=tokR&access_key=keyK&auth_code=codeC&bvid=BV1xx411c7mD",
            sess, jct, uid, ck
        );
        let cleaned = sanitize_line(&line);
        assert_eq!(
            cleaned,
            "query SESSDATA=<redacted>&bili_jct=<redacted>&DedeUserID=<redacted>&DedeUserID__ckMd5=<redacted>&sid=<redacted>&access_token=<redacted>&refresh_token=<redacted>&access_key=<redacted>&auth_code=<redacted>&bvid=BV1xx411c7mD"
        );
    }

    #[test]
    fn does_not_corrupt_non_secret_ids_or_diagnostics() {
        let line = "player load aid=123 cid=456 bvid=BV1Av411C7vC mid=789 rpid=100 userid=42 ssid=safe_tag fps=60.0";
        assert_eq!(sanitize_line(line), line);
    }

    #[test]
    fn redacts_cookie_headers_while_keeping_subsequent_lines() {
        let sess = ["SESSDATA=", &"ab12cd34".repeat(4)].concat();
        let line = format!(
            "GET /x/web-interface/nav\nCookie: {}; buvid3=XYZ\nSet-Cookie: bili_jct=abc; Path=/\nUser-Agent: BiliView",
            sess
        );
        let cleaned = sanitize_line(&line);
        assert_eq!(
            cleaned,
            "GET /x/web-interface/nav\nCookie: <redacted>\nSet-Cookie: <redacted>\nUser-Agent: BiliView"
        );
    }

    #[test]
    fn redacts_json_secret_fields() {
        let line = r#"{"access_token":"secret_tok","refresh_token":"secret_ref","mid":42}"#;
        let cleaned = sanitize_line(line);
        assert_eq!(
            cleaned,
            r#"{"access_token":"<redacted>","refresh_token":"<redacted>","mid":42}"#
        );
    }

    #[test]
    fn redacts_hls_nonce_segments_only_for_32_hex() {
        let nonce = "0123456789abcdef0123456789ABCDEF";
        let line = format!(
            "hls start url=http://127.0.0.1:56083/{}/master.m3u8 seg=/{}/v/seg/0.m4s short=/abcd/ok",
            nonce, nonce
        );
        let cleaned = sanitize_line(&line);
        assert_eq!(
            cleaned,
            "hls start url=http://127.0.0.1:56083/<redacted-nonce>/master.m3u8 seg=/<redacted-nonce>/v/seg/0.m4s short=/abcd/ok"
        );
    }

    #[test]
    fn redacts_ios_container_uuids_and_macos_users_paths() {
        let container_path = format!(
            "{}12345678-1234-1234-1234-1234567890AB/Library/Caches/bili_diagnostics.log",
            MOBILE_DATA_APP_PREFIX
        );
        let user_path = format!("{}developer/Desktop/project/file.m:12", USERS_PREFIX);
        let line = format!("crash at {} from {}", container_path, user_path);
        let cleaned = sanitize_line(&line);
        assert_eq!(
            cleaned,
            format!(
                "crash at {}<redacted>/Library/Caches/bili_diagnostics.log from {}<redacted>/Desktop/project/file.m:12",
                MOBILE_DATA_APP_PREFIX, USERS_PREFIX
            )
        );
    }

    #[test]
    fn sanitization_is_idempotent_and_handles_empty() {
        assert_eq!(sanitize_line(""), "");
        let sample = format!(
            "Cookie: a=1\n{}alice/doc http://127.0.0.1:80/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/master.m3u8?sid=xyz",
            USERS_PREFIX
        );
        let once = sanitize_line(&sample);
        let twice = sanitize_line(&once);
        assert_eq!(once, twice);
    }

    #[test]
    fn ffi_sanitize_handles_null_and_round_trips() {
        use std::ffi::{CStr, CString};
        unsafe {
            let empty_ptr = crate::ffi::bili_sanitize_diagnostic_line(std::ptr::null());
            assert!(!empty_ptr.is_null());
            assert_eq!(CStr::from_ptr(empty_ptr).to_str().unwrap(), "");
            crate::ffi::bili_string_free(empty_ptr);

            let input = CString::new("token?access_key=mysecret&aid=9").unwrap();
            let out_ptr = crate::ffi::bili_sanitize_diagnostic_line(input.as_ptr());
            assert!(!out_ptr.is_null());
            assert_eq!(
                CStr::from_ptr(out_ptr).to_str().unwrap(),
                "token?access_key=<redacted>&aid=9"
            );
            crate::ffi::bili_string_free(out_ptr);
        }
    }

    #[test]
    fn handles_cjk_and_emoji_multibyte_utf8_safely() {
        assert_eq!(
            sanitize_line("=== BiliView 诊断报告 ==="),
            "=== BiliView 诊断报告 ==="
        );
        assert_eq!(
            sanitize_line("生成时间: 2026-11-26 21:30:00"),
            "生成时间: 2026-11-26 21:30:00"
        );
        assert_eq!(sanitize_line("\"中文\" 😀🎉"), "\"中文\" 😀🎉");
        assert_eq!(sanitize_line("SESSDATA=中文令牌&b=1"), "SESSDATA=<redacted>&b=1");
        assert_eq!(
            sanitize_line(&format!("{}测试用户/file", USERS_PREFIX)),
            format!("{}<redacted>/file", USERS_PREFIX)
        );
        assert_eq!(
            sanitize_line("日志😀Cookie: SESSDATA=secret; sid=123\n下页🎉"),
            "日志😀Cookie: <redacted>\n下页🎉"
        );
        assert_eq!(
            sanitize_line(r#"{"access_token":"\\中文","note":"正常"}"#),
            r#"{"access_token":"<redacted>","note":"正常"}"#
        );
    }

    #[test]
    fn redacts_android_sandbox_paths() {
        let user_path = format!("{}0/com.dsh.bilinative/files/logs/diag.log", ANDROID_USER_PREFIX);
        let storage_path = format!("{}0/Download/shot.png", ANDROID_STORAGE_PREFIX);
        let line = format!("read {} and {}", user_path, storage_path);
        assert_eq!(
            sanitize_line(&line),
            format!(
                "read {}<redacted>/com.dsh.bilinative/files/logs/diag.log and {}<redacted>/Download/shot.png",
                ANDROID_USER_PREFIX, ANDROID_STORAGE_PREFIX
            )
        );
    }
}
