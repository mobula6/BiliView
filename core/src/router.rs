//! Cross-platform in-app Bilibili link router parser.
//!
//! Mirrors `ios/UI/BNLinkRouter.m` so Bilibili video (`BV`/`av`), audio (`au`),
//! column (`cv`), dynamic/opus (`t.bilibili.com` / `/opus`), UP space, search
//! (including `?url=` percent-encoded wrappers), and `b23.tv` short URLs are
//! handled natively across all platforms without launching an external browser.

use crate::json;

fn extract_digits(s: &str) -> String {
    let mut out = String::new();
    for ch in s.chars() {
        if ch.is_ascii_digit() {
            out.push(ch);
        } else {
            break;
        }
    }
    out
}

fn extract_alnum(s: &str) -> String {
    let mut out = String::new();
    for ch in s.chars() {
        if ch.is_ascii_alphanumeric() {
            out.push(ch);
        } else {
            break;
        }
    }
    out
}

fn percent_decode(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let (Some(hi), Some(lo)) = (hex_val(bytes[i + 1]), hex_val(bytes[i + 2])) {
                out.push((hi << 4) | lo);
                i += 3;
                continue;
            }
        } else if bytes[i] == b'+' {
            out.push(b' ');
            i += 1;
            continue;
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn hex_val(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

fn query_param(query: &str, name: &str) -> Option<String> {
    for pair in query.split('&') {
        let (k, v) = match pair.split_once('=') {
            Some(kv) => kv,
            None => continue,
        };
        if k == name && !v.is_empty() {
            return Some(percent_decode(v));
        }
    }
    None
}

fn split_url(raw: &str) -> (&str, &str, &str, &str) {
    let (without_frag, _) = raw.split_once('#').unwrap_or((raw, ""));
    let (base, query) = without_frag.split_once('?').unwrap_or((without_frag, ""));
    let (scheme, rest) = if let Some((s, r)) = base.split_once("://") {
        (s, r)
    } else if let Some(r) = base.strip_prefix("//") {
        ("https", r)
    } else {
        ("", base)
    };
    let (host, path) = match rest.find('/') {
        Some(idx) => (&rest[..idx], &rest[idx..]),
        None => (rest, "/"),
    };
    (scheme, host, path, query)
}

fn is_bili_host(host_lower: &str) -> bool {
    host_lower == "bilibili.com"
        || host_lower.ends_with(".bilibili.com")
        || host_lower == "b23.tv"
        || host_lower.ends_with(".b23.tv")
        || host_lower == "bili2233.cn"
        || host_lower.ends_with(".bili2233.cn")
        || host_lower == "acg.tv"
        || host_lower.ends_with(".acg.tv")
}

fn is_short_host(host_lower: &str) -> bool {
    host_lower == "b23.tv"
        || host_lower.ends_with(".b23.tv")
        || host_lower == "bili2233.cn"
        || host_lower.ends_with(".bili2233.cn")
        || host_lower == "acg.tv"
        || host_lower.ends_with(".acg.tv")
}

fn find_bv(text: &str) -> Option<String> {
    let bytes = text.as_bytes();
    let mut i = 0;
    while i + 10 < bytes.len() {
        if (bytes[i] == b'B' || bytes[i] == b'b') && (bytes[i + 1] == b'V' || bytes[i + 1] == b'v') {
            let boundary_ok = i == 0 || matches!(bytes[i - 1], b'/' | b'=' | b'?' | b'&' | b' ');
            if boundary_ok {
                let candidate = extract_alnum(&text[i..]);
                if (10..=16).contains(&candidate.len()) {
                    return Some(format!("BV{}", &candidate[2..]));
                }
            }
        }
        i += 1;
    }
    None
}

fn capture_after_prefix_digits(haystack: &str, prefix: &str) -> Option<i64> {
    let lower = haystack.to_ascii_lowercase();
    let mut search_from = 0;
    while let Some(pos) = lower[search_from..].find(prefix) {
        let abs = search_from + pos;
        let boundary = abs == 0
            || matches!(
                lower.as_bytes()[abs - 1],
                b'/' | b'=' | b'?' | b'&' | b' ' | b'-'
            );
        if boundary {
            let rest = &lower[abs + prefix.len()..];
            let d = extract_digits(rest);
            if !d.is_empty() {
                if let Ok(v) = d.parse::<i64>() {
                    if v > 0 {
                        return Some(v);
                    }
                }
            }
        }
        search_from = abs + prefix.len();
    }
    None
}

pub fn parse_target_json(raw: &str) -> String {
    parse_target_inner(raw.trim(), 0)
}

fn parse_target_inner(trimmed: &str, depth: usize) -> String {
    if trimmed.is_empty() {
        return "{\"kind\":\"unsupported\",\"url\":\"\"}".to_string();
    }

    // Bare IDs (BV..., av..., cv..., au...)
    let lower_bare = trimmed.to_ascii_lowercase();
    if lower_bare.starts_with("bv") && trimmed.len() >= 10 && trimmed.len() <= 16 && trimmed.bytes().all(|b| b.is_ascii_alphanumeric()) {
        return format!("{{\"kind\":\"video\",\"bvid\":{},\"aid\":0,\"page\":1}}", json::quote(&format!("BV{}", &trimmed[2..])));
    }
    if lower_bare.starts_with("av") && trimmed[2..].bytes().all(|b| b.is_ascii_digit()) && trimmed.len() > 2 {
        if let Ok(aid) = trimmed[2..].parse::<i64>() {
            return format!("{{\"kind\":\"video\",\"bvid\":\"\",\"aid\":{},\"page\":1}}", aid);
        }
    }
    if lower_bare.starts_with("cv") && trimmed[2..].bytes().all(|b| b.is_ascii_digit()) && trimmed.len() > 2 {
        if let Ok(cvid) = trimmed[2..].parse::<i64>() {
            return format!("{{\"kind\":\"article\",\"id\":{}}}", cvid);
        }
    }
    if lower_bare.starts_with("au") && trimmed[2..].bytes().all(|b| b.is_ascii_digit()) && trimmed.len() > 2 {
        if let Ok(auid) = trimmed[2..].parse::<i64>() {
            return format!("{{\"kind\":\"audio\",\"id\":{}}}", auid);
        }
    }

    let normalized = if trimmed.starts_with("//") {
        format!("https:{}", trimmed)
    } else if !trimmed.contains("://") {
        format!("https://{}", trimmed)
    } else {
        trimmed.to_string()
    };

    let (scheme, host, path, query) = split_url(&normalized);
    let scheme_lower = scheme.to_ascii_lowercase();
    let host_lower = host.to_ascii_lowercase();
    let is_bili_scheme = scheme_lower == "bilibili";

    // Unwrap wrapped ?url= redirect targets when inner host is Bilibili
    if depth < 3 {
        if let Some(wrapped) = query_param(query, "url") {
            let (_, wh, _, _) = split_url(&wrapped);
            if is_bili_host(&wh.to_ascii_lowercase()) || wrapped.to_ascii_lowercase().starts_with("bilibili://") {
                return parse_target_inner(&wrapped, depth + 1);
            }
        }
    }

    if !is_bili_scheme && !is_bili_host(&host_lower) {
        return format!("{{\"kind\":\"external\",\"url\":{}}}", json::quote(&normalized));
    }

    let page = query_param(query, "p")
        .and_then(|v| v.parse::<i32>().ok())
        .filter(|&p| p > 0)
        .unwrap_or(1);

    // b23.tv direct BV path vs server redirect
    if is_short_host(&host_lower) {
        if let Some(bv) = find_bv(path) {
            return format!("{{\"kind\":\"video\",\"bvid\":{},\"aid\":0,\"page\":{}}}", json::quote(&bv), page);
        }
        return format!("{{\"kind\":\"short_url\",\"url\":{}}}", json::quote(&normalized));
    }

    // 1. Audio
    if let Some(auid) = capture_after_prefix_digits(path, "au") {
        return format!("{{\"kind\":\"audio\",\"id\":{}}}", auid);
    }
    if is_bili_scheme && host_lower == "music" {
        if let Some(id) = capture_after_prefix_digits(path, "detail/")
            .or_else(|| extract_digits(path.trim_start_matches('/')).parse::<i64>().ok())
        {
            if id > 0 {
                return format!("{{\"kind\":\"audio\",\"id\":{}}}", id);
            }
        }
    }

    // 2. Article / Column
    if let Some(cvid) = capture_after_prefix_digits(path, "cv")
        .or_else(|| capture_after_prefix_digits(path, "read/mobile/"))
    {
        return format!("{{\"kind\":\"article\",\"id\":{}}}", cvid);
    }
    if is_bili_scheme && (host_lower == "article" || host_lower == "read") {
        let tail = path.trim_start_matches('/');
        let tail = tail.strip_prefix("cv").unwrap_or(tail);
        if let Ok(id) = extract_digits(tail).parse::<i64>() {
            if id > 0 {
                return format!("{{\"kind\":\"article\",\"id\":{}}}", id);
            }
        }
    }

    // 3. Dynamic / Opus
    if host_lower == "t.bilibili.com" {
        let dyn_id = extract_digits(path.trim_start_matches('/'));
        if !dyn_id.is_empty() {
            return format!("{{\"kind\":\"dynamic\",\"dynamic_id\":{}}}", json::quote(&dyn_id));
        }
    }
    for prefix in ["/opus/", "/dynamic/"] {
        if let Some(pos) = path.find(prefix) {
            let dyn_id = extract_digits(&path[pos + prefix.len()..]);
            if !dyn_id.is_empty() {
                return format!("{{\"kind\":\"dynamic\",\"dynamic_id\":{}}}", json::quote(&dyn_id));
            }
        }
    }
    if is_bili_scheme && (host_lower == "following" || host_lower == "opus") {
        let tail = path.trim_start_matches('/');
        let tail = tail.strip_prefix("detail/").unwrap_or(tail);
        let dyn_id = extract_digits(tail);
        if !dyn_id.is_empty() {
            return format!("{{\"kind\":\"dynamic\",\"dynamic_id\":{}}}", json::quote(&dyn_id));
        }
    }

    // 4. User Space
    let space_mid = if host_lower == "space.bilibili.com" {
        extract_digits(path.trim_start_matches('/')).parse::<i64>().ok()
    } else if let Some(pos) = path.find("/space/") {
        extract_digits(&path[pos + 7..]).parse::<i64>().ok()
    } else if is_bili_scheme && (host_lower == "space" || host_lower == "author") {
        extract_digits(path.trim_start_matches('/')).parse::<i64>().ok()
    } else {
        None
    };
    if let Some(mid) = space_mid.filter(|&m| m > 0) {
        let name = query_param(query, "name").unwrap_or_default();
        return format!("{{\"kind\":\"space\",\"mid\":{},\"name\":{}}}", mid, json::quote(&name));
    }

    // 5. Search
    let is_search = host_lower == "search.bilibili.com"
        || (is_bili_scheme && host_lower == "search")
        || path.starts_with("/search");
    if is_search {
        let kw = query_param(query, "keyword")
            .or_else(|| query_param(query, "q"))
            .or_else(|| query_param(query, "word"))
            .or_else(|| path.strip_prefix("/all/").map(percent_decode))
            .unwrap_or_default();
        let kw = kw.trim();
        if !kw.is_empty() {
            return format!("{{\"kind\":\"search\",\"keyword\":{}}}", json::quote(kw));
        }
    }

    // 6. Video (`BV...`, `/av...`, or `bilibili://video/<aid>`)
    if let Some(bv) = find_bv(&normalized) {
        return format!("{{\"kind\":\"video\",\"bvid\":{},\"aid\":0,\"page\":{}}}", json::quote(&bv), page);
    }
    if let Some(aid) = capture_after_prefix_digits(&normalized, "av")
        .or_else(|| capture_after_prefix_digits(query, "aid="))
        .or_else(|| {
            if is_bili_scheme && host_lower == "video" {
                extract_digits(path.trim_start_matches('/')).parse::<i64>().ok().filter(|&v| v > 0)
            } else {
                None
            }
        })
    {
        return format!("{{\"kind\":\"video\",\"bvid\":\"\",\"aid\":{},\"page\":{}}}", aid, page);
    }

    format!("{{\"kind\":\"unsupported\",\"url\":{}}}", json::quote(&normalized))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::json;

    #[test]
    fn parses_video_audio_article_dynamic_and_space() {
        let v = json::parse(&parse_target_json("https://www.bilibili.com/video/BV1xx411c7mD?p=3")).unwrap();
        assert_eq!(v.str_at("kind"), "video");
        assert_eq!(v.str_at("bvid"), "BV1xx411c7mD");
        assert_eq!(v.i64_at("page"), 3);

        let a = json::parse(&parse_target_json("https://www.bilibili.com/audio/au123456")).unwrap();
        assert_eq!(a.str_at("kind"), "audio");
        assert_eq!(a.i64_at("id"), 123456);

        let cv = json::parse(&parse_target_json("cv998877")).unwrap();
        assert_eq!(cv.str_at("kind"), "article");
        assert_eq!(cv.i64_at("id"), 998877);

        let dyn_doc = json::parse(&parse_target_json("https://t.bilibili.com/987654321")).unwrap();
        assert_eq!(dyn_doc.str_at("kind"), "dynamic");
        assert_eq!(dyn_doc.str_at("dynamic_id"), "987654321");

        let sp = json::parse(&parse_target_json("https://space.bilibili.com/208259?name=Bili")).unwrap();
        assert_eq!(sp.str_at("kind"), "space");
        assert_eq!(sp.i64_at("mid"), 208259);
        assert_eq!(sp.str_at("name"), "Bili");
    }

    #[test]
    fn unwraps_search_url_wrapper_and_marks_short_urls() {
        let s = json::parse(&parse_target_json(
            "https://www.bilibili.com/h5/redirect?url=https%3A%2F%2Fsearch.bilibili.com%2Fall%3Fkeyword%3D%25E9%2592%25A2%25E7%2590%25B4"
        )).unwrap();
        assert_eq!(s.str_at("kind"), "search");
        assert_eq!(s.str_at("keyword"), "钢琴");

        let short = json::parse(&parse_target_json("https://b23.tv/abcXYZ")).unwrap();
        assert_eq!(short.str_at("kind"), "short_url");
    }

    #[test]
    fn parses_bilibili_app_schemes() {
        let v_aid = json::parse(&parse_target_json("bilibili://video/170001?p=2")).unwrap();
        assert_eq!(v_aid.str_at("kind"), "video");
        assert_eq!(v_aid.i64_at("aid"), 170001);
        assert_eq!(v_aid.i64_at("page"), 2);

        let v_bv = json::parse(&parse_target_json("bilibili://video/BV1xx411c7mD")).unwrap();
        assert_eq!(v_bv.str_at("kind"), "video");
        assert_eq!(v_bv.str_at("bvid"), "BV1xx411c7mD");

        let read_art = json::parse(&parse_target_json("bilibili://read/123456")).unwrap();
        assert_eq!(read_art.str_at("kind"), "article");
        assert_eq!(read_art.i64_at("id"), 123456);

        let opus_dyn = json::parse(&parse_target_json("bilibili://opus/9988776655")).unwrap();
        assert_eq!(opus_dyn.str_at("kind"), "dynamic");
        assert_eq!(opus_dyn.str_at("dynamic_id"), "9988776655");

        let music = json::parse(&parse_target_json("bilibili://music/detail/554433")).unwrap();
        assert_eq!(music.str_at("kind"), "audio");
        assert_eq!(music.i64_at("id"), 554433);
    }
}
