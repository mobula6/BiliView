//! Response -> render model normalization.
//!
//! UIKit never sees a raw Bilibili response. The core returns a versioned,
//! stable JSON shape: valid UTF-8, absolute HTTPS cover URLs, integer counts,
//! and no HTML markup in titles.

use crate::json::{self, quote, Json};

pub const SOURCE_RECOMMEND: i32 = 0;
pub const SOURCE_POPULAR: i32 = 1;
pub const SOURCE_SEARCH: i32 = 2;

pub fn clean_text(input: &str, collapse_whitespace: bool) -> String {
    if !input.contains('<') && !input.contains('&') {
        let trimmed = input.trim();
        if !collapse_whitespace {
            return trimmed.to_string();
        }
        return trimmed.split_whitespace().collect::<Vec<_>>().join(" ");
    }
    let mut without_tags = String::with_capacity(input.len());
    let mut in_tag = false;
    for ch in input.chars() {
        if in_tag {
            if ch == '>' {
                in_tag = false;
            }
            continue;
        }
        if ch == '<' {
            in_tag = true;
            continue;
        }
        without_tags.push(ch);
    }
    let decoded = decode_entities(&without_tags);
    if !collapse_whitespace {
        return decoded.trim().to_string();
    }
    decoded
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .trim()
        .to_string()
}

fn decode_entities(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let chars: Vec<char> = input.chars().collect();
    let mut i = 0;
    while i < chars.len() {
        if chars[i] != '&' {
            out.push(chars[i]);
            i += 1;
            continue;
        }
        let mut end = i + 1;
        while end < chars.len() && end - i <= 10 && chars[end] != ';' {
            end += 1;
        }
        if end >= chars.len() || chars[end] != ';' {
            out.push('&');
            i += 1;
            continue;
        }
        let entity: String = chars[i + 1..end].iter().collect();
        let replacement = match entity.as_str() {
            "amp" => Some("&".to_string()),
            "lt" => Some("<".to_string()),
            "gt" => Some(">".to_string()),
            "quot" => Some("\"".to_string()),
            "apos" => Some("'".to_string()),
            "nbsp" => Some(" ".to_string()),
            "hellip" => Some("…".to_string()),
            "mdash" => Some("—".to_string()),
            "ndash" => Some("–".to_string()),
            "middot" => Some("·".to_string()),
            _ if entity.starts_with("#x") || entity.starts_with("#X") => {
                u32::from_str_radix(&entity[2..], 16)
                    .ok()
                    .and_then(char::from_u32)
                    .map(|c| c.to_string())
            }
            _ if entity.starts_with('#') => entity[1..]
                .parse::<u32>()
                .ok()
                .and_then(char::from_u32)
                .map(|c| c.to_string()),
            _ => None,
        };
        if let Some(value) = replacement {
            out.push_str(&value);
            i = end + 1;
        } else {
            out.push('&');
            i += 1;
        }
    }
    out
}

fn https_url(raw: &str) -> String {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return String::new();
    }
    if let Some(rest) = trimmed.strip_prefix("//") {
        format!("https://{}", rest)
    } else if let Some(rest) = trimmed.strip_prefix("http://") {
        format!("https://{}", rest)
    } else {
        trimmed.to_string()
    }
}

fn duration_seconds(value: Option<&Json>) -> i64 {
    match value {
        Some(Json::Num(raw)) => raw
            .parse::<f64>()
            .ok()
            .filter(|number| number.is_finite() && *number >= 0.0)
            .map(|number| number.round() as i64)
            .unwrap_or(0),
        Some(Json::Str(text)) => {
            let parts: Vec<&str> = text.trim().split(':').collect();
            if parts.len() == 2 {
                parts[0].parse::<i64>().unwrap_or(0) * 60 + parts[1].parse::<i64>().unwrap_or(0)
            } else if parts.len() == 3 {
                parts[0].parse::<i64>().unwrap_or(0) * 3600
                    + parts[1].parse::<i64>().unwrap_or(0) * 60
                    + parts[2].parse::<i64>().unwrap_or(0)
            } else {
                text.parse::<i64>().unwrap_or(0)
            }
        }
        _ => 0,
    }
}

fn object<'a>(root: &'a Json, key: &str) -> Option<&'a Json> {
    root.get(key).filter(|node| matches!(node, Json::Obj(_)))
}

fn api_error(root: &Json) -> Option<String> {
    let code = root.i64_at("code");
    if code == 0 {
        return None;
    }
    let message = {
        let primary = root.str_at("message");
        if primary.is_empty() {
            root.str_at("msg")
        } else {
            primary
        }
    };
    Some(if message.is_empty() {
        "服务暂时不可用，请稍后重试".to_string()
    } else {
        message.to_string()
    })
}

pub fn parse_feed(body: &str, source: i32) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("数据解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = object(&root, "data").ok_or_else(|| "接口没有返回数据".to_string())?;
    let list = match source {
        SOURCE_RECOMMEND => data.get("item").or_else(|| data.get("items")),
        SOURCE_POPULAR => data.get("list"),
        SOURCE_SEARCH => data.get("result"),
        _ => None,
    }
    .and_then(Json::as_array)
    .ok_or_else(|| "视频列表为空".to_string())?;

    let mut items = Vec::with_capacity(list.len());
    let mut seen = Vec::<String>::new();
    for entry in list {
        if !matches!(entry, Json::Obj(_)) {
            continue;
        }
        if source == SOURCE_RECOMMEND {
            let goto = entry.str_at("goto");
            if !goto.is_empty() && goto != "av" {
                continue;
            }
        }
        let Some(video) = normalize_video(entry, source) else {
            continue;
        };
        if video.bvid.is_empty() || video.title.is_empty() || seen.contains(&video.bvid) {
            continue;
        }
        seen.push(video.bvid.clone());
        items.push(video);
    }

    let has_more = if source == SOURCE_SEARCH {
        let page = data.i64_at("page").max(1);
        let pages = data.i64_at("numPages").max(1);
        page < pages
    } else {
        !items.is_empty()
    };

    let mut out = String::with_capacity(256 + items.len() * 300);
    out.push_str("{\"version\":1,\"source\":");
    out.push_str(&source.to_string());
    out.push_str(",\"has_more\":");
    out.push_str(if has_more { "true" } else { "false" });
    out.push_str(",\"items\":[");
    for (index, video) in items.iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        video.write_json(&mut out);
    }
    out.push_str("]}");
    Ok(out)
}

struct Video {
    bvid: String,
    aid: i64,
    cid: i64,
    title: String,
    author: String,
    author_mid: i64,
    cover: String,
    duration: i64,
    play: i64,
    danmaku: i64,
    reply: i64,
    like: i64,
    published_at: i64,
    rank: i64,
    is_followed: bool,
    rcmd_reason: String,
    rcmd_reason_type: i64,
    is_popular: bool,
}

impl Video {
    fn write_json(&self, out: &mut String) {
        out.push_str("{\"bvid\":");
        out.push_str(&quote(&self.bvid));
        out.push_str(",\"aid\":");
        out.push_str(&self.aid.to_string());
        out.push_str(",\"cid\":");
        out.push_str(&self.cid.to_string());
        out.push_str(",\"title\":");
        out.push_str(&quote(&self.title));
        out.push_str(",\"author\":");
        out.push_str(&quote(&self.author));
        out.push_str(",\"author_mid\":");
        out.push_str(&self.author_mid.to_string());
        out.push_str(",\"cover\":");
        out.push_str(&quote(&self.cover));
        out.push_str(",\"duration\":");
        out.push_str(&self.duration.to_string());
        out.push_str(",\"play\":");
        out.push_str(&self.play.to_string());
        out.push_str(",\"danmaku\":");
        out.push_str(&self.danmaku.to_string());
        out.push_str(",\"reply\":");
        out.push_str(&self.reply.to_string());
        out.push_str(",\"like\":");
        out.push_str(&self.like.to_string());
        out.push_str(",\"published_at\":");
        out.push_str(&self.published_at.to_string());
        out.push_str(",\"rank\":");
        out.push_str(&self.rank.to_string());
        out.push_str(",\"is_followed\":");
        out.push_str(if self.is_followed { "true" } else { "false" });
        out.push_str(",\"rcmd_reason\":");
        out.push_str(&quote(&self.rcmd_reason));
        out.push_str(",\"rcmd_reason_type\":");
        out.push_str(&self.rcmd_reason_type.to_string());
        out.push_str(",\"is_popular\":");
        out.push_str(if self.is_popular { "true" } else { "false" });
        out.push('}');
    }
}

fn format_like_rcmd_reason(like: i64) -> String {
    if like >= 10_000_000 {
        "千万点赞".to_string()
    } else if like >= 1_000_000 {
        "百万点赞".to_string()
    } else if like >= 10_000 {
        format!("{}万点赞", like / 10_000)
    } else {
        String::new()
    }
}

fn normalize_video(entry: &Json, source: i32) -> Option<Video> {
    let bvid = entry.str_at("bvid").trim().to_string();
    if bvid.is_empty() {
        return None;
    }
    let owner = entry.get("owner");
    let stat = entry.get("stat");
    let mut aid = entry.i64_at("aid");
    if aid == 0 {
        // Recommendation cards use `id` for aid. Search/popular return `aid`.
        aid = entry.i64_at("id");
    }
    let author = owner
        .map(|node| node.str_at("name"))
        .unwrap_or_else(|| entry.str_at("author"))
        .to_string();
    let author_mid = owner
        .map(|node| node.i64_at("mid"))
        .unwrap_or_else(|| entry.i64_at("mid"));
    let cover = {
        let value = entry.str_at("pic");
        if value.is_empty() {
            entry.str_at("cover")
        } else {
            value
        }
    };
    let duration_value = entry
        .get("duration")
        .or_else(|| entry.get("length"))
        .cloned();
    let play = stat
        .map(|node| node.i64_at("view"))
        .unwrap_or_else(|| entry.i64_at("play"));
    let danmaku = if let Some(value) = stat
        .and_then(|node| node.get("danmaku"))
        .or_else(|| entry.get("video_review"))
        .or_else(|| entry.get("danmaku"))
    {
        value.as_i64().unwrap_or(0).max(0)
    } else {
        -1
    };
    let reply = stat
        .map(|node| node.i64_at("reply"))
        .unwrap_or_else(|| entry.i64_at("review"));
    let like = stat
        .map(|node| node.i64_at("like"))
        .unwrap_or_else(|| entry.i64_at("like"))
        .max(0);
    let rcmd_reason_node = entry.get("rcmd_reason");
    let mut rcmd_reason = clean_text(
        rcmd_reason_node.map(|node| node.str_at("content")).unwrap_or(""),
        true,
    );
    if rcmd_reason.is_empty() {
        rcmd_reason = clean_text(entry.path_str(&["rcmd_reason_style", "text"]), true);
    }
    let mut rcmd_reason_type = rcmd_reason_node
        .map(|node| node.i64_at("reason_type"))
        .unwrap_or(0);
    let is_followed = entry.i64_at("is_followed") != 0
        || entry.bool_at("is_followed")
        || rcmd_reason_type == 1
        || rcmd_reason == "已关注";
    if source == SOURCE_RECOMMEND {
        if is_followed {
            if rcmd_reason.is_empty() {
                rcmd_reason = "已关注".to_string();
            }
            if rcmd_reason_type == 0 {
                rcmd_reason_type = 1;
            }
        } else if rcmd_reason.is_empty() && rcmd_reason_type == 3 && like >= 10_000 {
            rcmd_reason = format_like_rcmd_reason(like);
        } else if rcmd_reason.is_empty() && like >= 100_000 {
            rcmd_reason = format_like_rcmd_reason(like);
            rcmd_reason_type = 3;
        }
    }
    let is_popular = source == SOURCE_POPULAR || rcmd_reason.contains("热门");
    Some(Video {
        bvid,
        aid,
        cid: entry.i64_at("cid"),
        title: clean_text(entry.str_at("title"), true),
        author: clean_text(&author, true),
        author_mid,
        cover: https_url(&cover),
        duration: duration_seconds(duration_value.as_ref()),
        play: play.max(0),
        danmaku,
        reply: reply.max(0),
        like,
        published_at: entry.i64_at("pubdate").max(entry.i64_at("created")).max(0),
        rank: entry.i64_at("rank").max(0),
        is_followed,
        rcmd_reason,
        rcmd_reason_type,
        is_popular,
    })
}

pub fn parse_suggest(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("数据解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let tags = root
        .path(&["result", "tag"])
        .and_then(Json::as_array)
        .unwrap_or(&[]);
    let mut items: Vec<String> = Vec::new();
    for tag in tags {
        let value = tag.str_at("value").trim();
        if value.is_empty() || items.iter().any(|existing| existing == value) {
            continue;
        }
        items.push(value.to_string());
        if items.len() >= 8 {
            break;
        }
    }
    let mut out = String::from("{\"items\":[");
    for (index, item) in items.iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        out.push_str(&quote(item));
    }
    out.push_str("]}");
    Ok(out)
}

pub fn parse_hot_search(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("热搜解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let list = root
        .get("list")
        .or_else(|| root.path(&["data", "trending", "list"]))
        .and_then(Json::as_array)
        .unwrap_or(&[]);
    let mut items: Vec<String> = Vec::new();
    for entry in list {
        let value = entry.str_at("keyword").trim();
        if value.is_empty() || items.iter().any(|existing| existing == value) {
            continue;
        }
        items.push(value.to_string());
        if items.len() >= 10 {
            break;
        }
    }
    let mut out = String::from("{\"items\":[");
    for (index, item) in items.iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        out.push_str(&quote(item));
    }
    out.push_str("]}");
    Ok(out)
}

pub fn parse_search_square(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("搜索推荐解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let Some(list) = root
        .path(&["data", "trending", "list"])
        .or_else(|| root.path(&["data", "list"]))
        .or_else(|| root.get("list"))
        .and_then(Json::as_array)
    else {
        return Ok("{\"hot\":[],\"discover\":[]}".to_string());
    };

    let mut hot: Vec<(String, String, String)> = Vec::new();
    let mut discover: Vec<String> = Vec::new();
    let mut seen: Vec<String> = Vec::new();

    for item in list {
        let raw_kw = item.str_at("keyword");
        let kw = clean_text(
            if raw_kw.is_empty() { item.str_at("show_name") } else { raw_kw },
            true,
        );
        if kw.is_empty() {
            continue;
        }
        let raw_show = item.str_at("show_name");
        let show = clean_text(if raw_show.is_empty() { &kw } else { raw_show }, true);
        if seen.iter().any(|existing| existing == &kw || existing == &show) {
            continue;
        }
        seen.push(kw.clone());
        if show != kw {
            seen.push(show.clone());
        }
        if hot.len() < 10 {
            let icon = https_url(item.str_at("icon"));
            hot.push((kw, show, icon));
        } else if discover.len() < 20 {
            discover.push(show);
        } else {
            break;
        }
    }

    let mut out = String::from("{\"hot\":[");
    for (idx, (kw, show, icon)) in hot.iter().enumerate() {
        if idx > 0 {
            out.push(',');
        }
        out.push_str("{\"keyword\":");
        out.push_str(&quote(kw));
        out.push_str(",\"show_name\":");
        out.push_str(&quote(show));
        out.push_str(",\"icon\":");
        out.push_str(&quote(icon));
        out.push('}');
    }
    out.push_str("],\"discover\":[");
    for (idx, term) in discover.iter().enumerate() {
        if idx > 0 {
            out.push(',');
        }
        out.push_str(&quote(term));
    }
    out.push_str("]}");
    Ok(out)
}

pub fn parse_search_default(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("默认搜索解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = object(&root, "data").ok_or_else(|| "默认搜索格式异常".to_string())?;
    let raw_kw = data.str_at("keyword");
    let kw = clean_text(
        if raw_kw.is_empty() { data.str_at("name") } else { raw_kw },
        true,
    );
    let raw_show = data.str_at("show_name");
    let show = clean_text(if raw_show.is_empty() { &kw } else { raw_show }, true);
    Ok(format!(
        "{{\"keyword\":{},\"show_name\":{}}}",
        quote(&kw),
        quote(&show)
    ))
}

#[cfg(test)]
mod round7_search_tests {
    use super::*;
    use crate::state::{search_default_url, search_square_url};

    #[test]
    fn parses_search_square_with_hot_limit_and_deduped_discover() {
        assert_eq!(
            search_square_url(),
            "https://api.bilibili.com/x/web-interface/search/square?limit=30"
        );
        assert_eq!(
            search_default_url(),
            "https://api.bilibili.com/x/web-interface/search/default"
        );

        let mut entries = String::new();
        for i in 1..=12 {
            if i > 1 {
                entries.push(',');
            }
            entries.push_str(&format!(
                "{{\"keyword\":\"kw{}\",\"show_name\":\"热搜{}\",\"icon\":\"http://i0.hdslb.com/{}.png\"}}",
                i, i, i
            ));
        }
        // Duplicate of hot item #2 and duplicate of discover item #11, plus a valid #13
        entries.push_str(",{\"keyword\":\"kw2\",\"show_name\":\"热搜2\",\"icon\":\"\"}");
        entries.push_str(",{\"keyword\":\"kw11\",\"show_name\":\"热搜11\",\"icon\":\"\"}");
        entries.push_str(",{\"keyword\":\"kw13\",\"show_name\":\"<b>发现13</b>\",\"icon\":\"\"}");

        let body = format!("{{\"code\":0,\"data\":{{\"trending\":{{\"list\":[{}]}}}}}}", entries);
        let parsed = parse_search_square(&body).unwrap();
        let doc = json::parse(&parsed).unwrap();
        let hot = doc.get("hot").and_then(Json::as_array).unwrap();
        let discover = doc.get("discover").and_then(Json::as_array).unwrap();
        assert_eq!(hot.len(), 10);
        assert_eq!(hot[0].str_at("keyword"), "kw1");
        assert_eq!(hot[0].str_at("icon"), "https://i0.hdslb.com/1.png");
        assert_eq!(discover.len(), 3);
        assert_eq!(discover[0].as_str(), Some("热搜11"));
        assert_eq!(discover[1].as_str(), Some("热搜12"));
        assert_eq!(discover[2].as_str(), Some("发现13"));
    }

    #[test]
    fn parses_search_default_name_and_keyword() {
        let with_name = r#"{"code":0,"data":{"name":"黑神话悟空","show_name":"大家都在搜：黑神话悟空"}}"#;
        assert_eq!(
            parse_search_default(with_name).unwrap(),
            "{\"keyword\":\"黑神话悟空\",\"show_name\":\"大家都在搜：黑神话悟空\"}"
        );

        let with_keyword = r#"{"code":0,"data":{"keyword":"iPad Pro","show_name":""}}"#;
        assert_eq!(
            parse_search_default(with_keyword).unwrap(),
            "{\"keyword\":\"iPad Pro\",\"show_name\":\"iPad Pro\"}"
        );
    }
}

pub fn parse_view(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("数据解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = object(&root, "data").ok_or_else(|| "视频信息为空".to_string())?;
    let mut video =
        normalize_video(data, SOURCE_POPULAR).ok_or_else(|| "视频信息不完整".to_string())?;
    video.title = clean_text(data.str_at("title"), true);
    if video.author.is_empty() {
        video.author = clean_text(data.path_str(&["owner", "name"]), true);
    }
    let cover = data.str_at("pic");
    video.cover = https_url(&cover);
    let desc = clean_text(data.str_at("desc"), false);
    let published_at = data.i64_at("pubdate").max(video.published_at);
    let copyright = data.i64_at("copyright");
    let pages = data.get("pages").and_then(Json::as_array).unwrap_or(&[]);

    let mut base = String::with_capacity(768 + desc.len());
    video.write_json(&mut base);
    base.pop(); // replace the closing brace

    base.push_str(",\"author_avatar\":");
    base.push_str(&quote(&https_url(data.path_str(&["owner", "face"]))));
    base.push_str(",\"desc\":");
    base.push_str(&quote(&desc));
    base.push_str(",\"published_at\":");
    base.push_str(&published_at.to_string());
    base.push_str(",\"copyright\":");
    base.push_str(&copyright.to_string());
    base.push_str(",\"like\":");
    base.push_str(&data.path_i64(&["stat", "like"]).max(0).to_string());
    base.push_str(",\"coin\":");
    base.push_str(&data.path_i64(&["stat", "coin"]).max(0).to_string());
    base.push_str(",\"favorite\":");
    base.push_str(&data.path_i64(&["stat", "favorite"]).max(0).to_string());
    base.push_str(",\"share\":");
    base.push_str(&data.path_i64(&["stat", "share"]).max(0).to_string());
    base.push_str(",\"pages\":[");
    for (index, page) in pages.iter().enumerate() {
        if index > 0 {
            base.push(',');
        }
        base.push_str("{\"cid\":");
        base.push_str(&page.i64_at("cid").to_string());
        base.push_str(",\"page\":");
        base.push_str(&page.i64_at("page").to_string());
        base.push_str(",\"title\":");
        base.push_str(&quote(&clean_text(page.str_at("part"), true)));
        base.push_str(",\"duration\":");
        base.push_str(&page.i64_at("duration").max(0).to_string());
        base.push('}');
    }
    base.push_str("]");
    if let Some(season) = object(data, "ugc_season") {
        let season_title = clean_text(season.str_at("title"), true);
        let season_id = season.i64_at("id");
        let ep_count = season.i64_at("ep_count").max(0);
        let mut episodes: Vec<Video> = Vec::new();
        if let Some(sections) = season.get("sections").and_then(Json::as_array) {
            for section in sections {
                let Some(eps) = section.get("episodes").and_then(Json::as_array) else { continue };
                for ep in eps {
                    let bvid = ep.str_at("bvid").trim().to_string();
                    if bvid.is_empty() { continue; }
                    let arc = ep.get("arc");
                    let page = ep.get("page");
                    let ep_title = {
                        let t = clean_text(ep.str_at("title"), true);
                        if t.is_empty() {
                            clean_text(arc.map(|n| n.str_at("title")).unwrap_or(""), true)
                        } else {
                            t
                        }
                    };
                    if ep_title.is_empty() { continue; }
                    let cid = ep.i64_at("cid").max(page.map(|p| p.i64_at("cid")).unwrap_or(0));
                    let aid = ep.i64_at("aid").max(arc.map(|a| a.i64_at("aid")).unwrap_or(0));
                    let cover = https_url(arc.map(|a| a.str_at("pic")).unwrap_or(""));
                    let duration = arc
                        .map(|a| a.i64_at("duration"))
                        .unwrap_or(0)
                        .max(page.map(|p| p.i64_at("duration")).unwrap_or(0))
                        .max(0);
                    let play = arc.map(|a| a.path_i64(&["stat", "view"])).unwrap_or(0).max(0);
                    let author = clean_text(arc.map(|a| a.path_str(&["author", "name"])).unwrap_or(&video.author), true);
                    let author_mid = arc.map(|a| a.path_i64(&["author", "mid"])).unwrap_or(video.author_mid);
                    episodes.push(Video {
                        bvid,
                        aid,
                        cid,
                        title: ep_title,
                        author: if author.is_empty() { video.author.clone() } else { author },
                        author_mid: if author_mid > 0 { author_mid } else { video.author_mid },
                        cover,
                        duration,
                        play,
                        danmaku: -1,
                        reply: 0,
                        like: 0,
                        published_at: arc.map(|a| a.i64_at("pubdate")).unwrap_or(0).max(0),
                        rank: 0,
                        is_followed: false,
                        rcmd_reason: String::new(),
                        rcmd_reason_type: 0,
                        is_popular: false,
                    });
                }
            }
        }
        if !episodes.is_empty() {
            base.push_str(",\"collection\":{\"id\":");
            base.push_str(&season_id.to_string());
            base.push_str(",\"title\":");
            base.push_str(&quote(&season_title));
            base.push_str(",\"ep_count\":");
            base.push_str(&ep_count.max(episodes.len() as i64).to_string());
            base.push_str(",\"episodes\":[");
            for (index, ep) in episodes.iter().enumerate() {
                if index > 0 { base.push(','); }
                ep.write_json(&mut base);
            }
            base.push_str("]}");
        }
    }
    base.push('}');

    Ok(format!("{{\"version\":1,\"video\":{}}}", base))
}

fn format_related_rcmd_reason(like: i64, coin: i64) -> String {
    if like >= 10_000 {
        format_like_rcmd_reason(like)
    } else if coin >= 2_000 && coin > like {
        format!("{}千投币", coin / 1_000)
    } else if like >= 1_000 {
        format!("{}千点赞", like / 1_000)
    } else if coin >= 1_000 {
        format!("{}千投币", coin / 1_000)
    } else {
        String::new()
    }
}

pub fn parse_related(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("相关视频解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let list = root
        .get("data")
        .and_then(Json::as_array)
        .unwrap_or(&[]);
    let mut items = Vec::with_capacity(list.len().min(20));
    let mut seen = Vec::<String>::new();
    for entry in list {
        if !matches!(entry, Json::Obj(_)) { continue; }
        let Some(mut video) = normalize_video(entry, SOURCE_POPULAR) else { continue; };
        if video.bvid.is_empty() || video.title.is_empty() || seen.contains(&video.bvid) {
            continue;
        }
        if video.rcmd_reason.is_empty() {
            let str_reason = entry
                .get("rcmd_reason")
                .and_then(Json::as_str)
                .map(|s| clean_text(s, true))
                .unwrap_or_default();
            if !str_reason.is_empty() {
                video.rcmd_reason = str_reason;
                video.rcmd_reason_type = 3;
            } else {
                let coin = entry.path_i64(&["stat", "coin"]).max(0);
                let synthesized = format_related_rcmd_reason(video.like, coin);
                if !synthesized.is_empty() {
                    video.rcmd_reason = synthesized;
                    video.rcmd_reason_type = 3;
                }
            }
        }
        seen.push(video.bvid.clone());
        items.push(video);
        if items.len() >= 20 { break; }
    }
    let mut out = String::with_capacity(128 + items.len() * 280);
    out.push_str("{\"version\":1,\"has_more\":false,\"items\":[");
    for (index, video) in items.iter().enumerate() {
        if index > 0 { out.push(','); }
        video.write_json(&mut out);
    }
    out.push_str("]}");
    Ok(out)
}

pub fn parse_video_tags(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("标签解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let list = root
        .get("data")
        .and_then(Json::as_array)
        .unwrap_or(&[]);
    let mut out = String::from("{\"version\":1,\"tags\":[");
    let mut first = true;
    let mut count = 0usize;
    for entry in list {
        let name = clean_text(entry.str_at("tag_name"), true);
        if name.is_empty() { continue; }
        if !first { out.push(','); }
        first = false;
        out.push_str("{\"id\":");
        out.push_str(&entry.i64_at("tag_id").to_string());
        out.push_str(",\"name\":");
        out.push_str(&quote(&name));
        out.push('}');
        count += 1;
        if count >= 12 { break; }
    }
    out.push_str("]}");
    Ok(out)
}

pub fn parse_user_search(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("用户搜索解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = object(&root, "data").ok_or_else(|| "搜索结果为空".to_string())?;
    let list = data.get("result").and_then(Json::as_array).unwrap_or(&[]);
    let page = data.i64_at("page").max(1);
    let pages = data.i64_at("numPages").max(1);
    let has_more = page < pages && !list.is_empty();

    let mut out = String::with_capacity(256 + list.len() * 240);
    out.push_str("{\"version\":1,\"has_more\":");
    out.push_str(if has_more { "true" } else { "false" });
    out.push_str(",\"items\":[");
    let mut first = true;
    let mut seen = Vec::<i64>::new();
    for entry in list {
        let mid = entry.i64_at("mid");
        let name = clean_text(entry.str_at("uname"), true);
        if mid <= 0 || name.is_empty() || seen.contains(&mid) { continue; }
        seen.push(mid);
        if !first { out.push(','); }
        first = false;
        let avatar = https_url(entry.str_at("upic"));
        let sign = clean_text(entry.str_at("usign"), true);
        let fans = entry.i64_at("fans").max(0);
        let videos = entry.i64_at("videos").max(0);
        let level = entry.i64_at("level").max(0);
        let verify = clean_text(entry.path_str(&["official_verify", "desc"]), true);
        out.push_str("{\"mid\":");
        out.push_str(&mid.to_string());
        out.push_str(",\"name\":");
        out.push_str(&quote(&name));
        out.push_str(",\"avatar\":");
        out.push_str(&quote(&avatar));
        out.push_str(",\"sign\":");
        out.push_str(&quote(&sign));
        out.push_str(",\"fans\":");
        out.push_str(&fans.to_string());
        out.push_str(",\"videos\":");
        out.push_str(&videos.to_string());
        out.push_str(",\"level\":");
        out.push_str(&level.to_string());
        out.push_str(",\"verify\":");
        out.push_str(&quote(&verify));
        out.push('}');
    }
    out.push_str("]}");
    Ok(out)
}

pub fn parse_space_card(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("UP主信息解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = object(&root, "data").ok_or_else(|| "UP主信息为空".to_string())?;
    let card = object(data, "card").ok_or_else(|| "UP主资料为空".to_string())?;
    let mid = card.i64_at("mid");
    let name = clean_text(card.str_at("name"), true);
    let avatar = https_url(card.str_at("face"));
    let sign = clean_text(card.str_at("sign"), false);
    let level = card.path_i64(&["level_info", "current_level"]).max(0);
    let verify = clean_text(card.path_str(&["Official", "title"]), true);
    let vip_status = card
        .path_i64(&["vip", "status"])
        .max(card.path_i64(&["vip", "vipStatus"]))
        .max(0);
    let follower = data.i64_at("follower").max(card.i64_at("fans")).max(0);
    let following_count = card.i64_at("attention").max(card.i64_at("friend")).max(0);
    let followed = data.bool_at("following");
    let archive_count = data.i64_at("archive_count").max(0);
    let like_num = data.i64_at("like_num").max(0);

    let mut out = String::with_capacity(512);
    out.push_str("{\"version\":1,\"profile\":{\"mid\":");
    out.push_str(&mid.to_string());
    out.push_str(",\"name\":");
    out.push_str(&quote(&name));
    out.push_str(",\"avatar\":");
    out.push_str(&quote(&avatar));
    out.push_str(",\"sign\":");
    out.push_str(&quote(&sign));
    out.push_str(",\"level\":");
    out.push_str(&level.to_string());
    out.push_str(",\"verify\":");
    out.push_str(&quote(&verify));
    out.push_str(",\"vip_status\":");
    out.push_str(&vip_status.to_string());
    out.push_str(",\"followers\":");
    out.push_str(&follower.to_string());
    out.push_str(",\"following_count\":");
    out.push_str(&following_count.to_string());
    out.push_str(",\"followed\":");
    out.push_str(if followed { "true" } else { "false" });
    out.push_str(",\"videos\":");
    out.push_str(&archive_count.to_string());
    out.push_str(",\"likes\":");
    out.push_str(&like_num.to_string());
    out.push_str("}}");
    Ok(out)
}

pub fn parse_space_acc_info(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("UP主扩展信息解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = object(&root, "data").ok_or_else(|| "UP主扩展信息为空".to_string())?;
    let mid = data.i64_at("mid");
    let name = clean_text(data.str_at("name"), true);
    let avatar = https_url(data.str_at("face"));
    let sign = clean_text(data.str_at("sign"), false);
    let level = data.i64_at("level").max(0);
    let verify = clean_text(data.path_str(&["official", "title"]), true);
    let vip_status = data
        .path_i64(&["vip", "status"])
        .max(data.path_i64(&["vip", "vipStatus"]))
        .max(0);
    let mcn_name = if let Some(mcn) = object(data, "mcn_info") {
        let mut s = clean_text(mcn.str_at("mcn_name"), true);
        if s.is_empty() {
            s = clean_text(mcn.str_at("name"), true);
        }
        if s.is_empty() {
            s = clean_text(mcn.str_at("show_name"), true);
        }
        if s.is_empty() {
            s = clean_text(mcn.str_at("title"), true);
        }
        s
    } else {
        String::new()
    };
    let followed = data.bool_at("is_followed");

    let mut out = String::with_capacity(512);
    out.push_str("{\"version\":1,\"profile\":{\"mid\":");
    out.push_str(&mid.to_string());
    out.push_str(",\"name\":");
    out.push_str(&quote(&name));
    out.push_str(",\"avatar\":");
    out.push_str(&quote(&avatar));
    out.push_str(",\"sign\":");
    out.push_str(&quote(&sign));
    out.push_str(",\"level\":");
    out.push_str(&level.to_string());
    out.push_str(",\"verify\":");
    out.push_str(&quote(&verify));
    out.push_str(",\"vip_status\":");
    out.push_str(&vip_status.to_string());
    out.push_str(",\"mcn_name\":");
    out.push_str(&quote(&mcn_name));
    out.push_str(",\"followed\":");
    out.push_str(if followed { "true" } else { "false" });
    out.push_str("}}");
    Ok(out)
}

pub fn parse_space_videos(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("投稿列表解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = object(&root, "data").ok_or_else(|| "投稿数据为空".to_string())?;
    let list = data
        .path(&["list", "vlist"])
        .and_then(Json::as_array)
        .unwrap_or(&[]);
    let page = data.get("page");
    let pn = page.map(|p| p.i64_at("pn")).unwrap_or(1).max(1);
    let ps = page.map(|p| p.i64_at("ps")).unwrap_or(20).max(1);
    let count = page.map(|p| p.i64_at("count")).unwrap_or(0).max(0);

    let mut items = Vec::with_capacity(list.len());
    let mut seen = Vec::<String>::new();
    for entry in list {
        if !matches!(entry, Json::Obj(_)) { continue; }
        let Some(video) = normalize_video(entry, SOURCE_SEARCH) else { continue; };
        if video.bvid.is_empty() || video.title.is_empty() || seen.contains(&video.bvid) {
            continue;
        }
        seen.push(video.bvid.clone());
        items.push(video);
    }
    let has_more = !items.is_empty() && (pn * ps < count);
    let mut out = String::with_capacity(256 + items.len() * 280);
    out.push_str("{\"version\":1,\"total\":");
    out.push_str(&count.to_string());
    out.push_str(",\"has_more\":");
    out.push_str(if has_more { "true" } else { "false" });
    out.push_str(",\"items\":[");
    for (index, video) in items.iter().enumerate() {
        if index > 0 { out.push(','); }
        video.write_json(&mut out);
    }
    out.push_str("]}");
    Ok(out)
}

pub fn parse_online_total(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("在线人数解析失败：{}", error))?;
    if root.i64_at("code") != 0 {
        let message = root.str_at("message");
        return Err(if message.is_empty() {
            "在线人数获取失败".to_string()
        } else {
            message.to_string()
        });
    }
    let data = root.get("data").unwrap_or(&Json::Null);
    let mut total = data.str_at("total").trim().to_string();
    if total.is_empty() {
        if let Some(num) = data.get("total").and_then(Json::as_i64) {
            if num > 0 {
                total = num.to_string();
            }
        }
    }
    let mut count = data.str_at("count").trim().to_string();
    if count.is_empty() {
        if let Some(num) = data.get("count").and_then(Json::as_i64) {
            if num > 0 {
                count = num.to_string();
            }
        }
    }
    let show_switch = data.get("show_switch");
    let hide_total = show_switch
        .map(|s| s.get("total").is_some() && !s.bool_at("total"))
        .unwrap_or(false);
    let hide_count = show_switch
        .map(|s| s.get("count").is_some() && !s.bool_at("count"))
        .unwrap_or(false);
    let text = if !hide_total && !total.is_empty() && total != "0" {
        format!("{}人正在看", total)
    } else if !hide_count && !count.is_empty() && count != "0" {
        format!("{}人正在看", count)
    } else {
        String::new()
    };
    let mut out = String::with_capacity(96);
    out.push_str("{\"version\":1,\"total\":");
    out.push_str(&quote(&total));
    out.push_str(",\"count\":");
    out.push_str(&quote(&count));
    out.push_str(",\"text\":");
    out.push_str(&quote(&text));
    out.push('}');
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_view_extracts_ugc_season_collection() {
        let body = r#"{
            "code": 0,
            "data": {
                "bvid": "BV1main",
                "aid": 100,
                "cid": 200,
                "title": "Main Title",
                "pic": "//i0.hdslb.com/a.jpg",
                "duration": 120,
                "pubdate": 1700000000,
                "owner": {"mid": 42, "name": "UP", "face": "//i0.hdslb.com/f.jpg"},
                "stat": {"view": 1000, "danmaku": 10, "reply": 5, "like": 50, "coin": 20, "favorite": 15, "share": 3},
                "pages": [{"cid": 200, "page": 1, "part": "P1", "duration": 120}],
                "ugc_season": {
                    "id": 99,
                    "title": "My Season",
                    "ep_count": 2,
                    "sections": [{
                        "episodes": [
                            {"bvid": "BV1ep1", "aid": 101, "cid": 201, "title": "Ep 1", "arc": {"pic": "http://i0.hdslb.com/1.jpg", "duration": 90, "stat": {"view": 500}}},
                            {"bvid": "BV1ep2", "aid": 102, "cid": 202, "title": "Ep 2", "arc": {"pic": "//i0.hdslb.com/2.jpg", "duration": 150, "stat": {"view": 800}}}
                        ]
                    }]
                }
            }
        }"#;
        let out = parse_view(body).unwrap();
        let parsed = json::parse(&out).unwrap();
        let col = parsed.path(&["video", "collection"]).unwrap();
        assert_eq!(col.str_at("title"), "My Season");
        let eps = col.get("episodes").and_then(Json::as_array).unwrap();
        assert_eq!(eps.len(), 2);
        assert_eq!(eps[0].str_at("bvid"), "BV1ep1");
        assert_eq!(eps[0].str_at("cover"), "https://i0.hdslb.com/1.jpg");
    }

    #[test]
    fn parses_related_tags_user_search_and_space() {
        let rel = parse_related(r#"{"code":0,"data":[{"bvid":"BV1r1","aid":1,"title":"Rel 1","pic":"//i0/a.jpg","duration":60,"owner":{"name":"A","mid":7},"stat":{"view":100}}]}"#).unwrap();
        assert!(rel.contains("\"bvid\":\"BV1r1\""));
        let tags = parse_video_tags(r#"{"code":0,"data":[{"tag_id":5,"tag_name":"科普"}]}"#).unwrap();
        assert!(tags.contains("\"name\":\"科普\""));
        let users = parse_user_search(r#"{"code":0,"data":{"page":1,"numPages":3,"result":[{"mid":77,"uname":"<em>Tester</em>","upic":"//i0/u.jpg","usign":"bio","fans":1234,"videos":12,"level":6,"official_verify":{"desc":"UP"}}]}}"#).unwrap();
        assert!(users.contains("\"has_more\":true"));
        assert!(users.contains("\"name\":\"Tester\""));
        let card = parse_space_card(r#"{"code":0,"data":{"card":{"mid":"77","name":"Tester","face":"//i0/u.jpg","sign":"hi","level_info":{"current_level":6},"Official":{"title":"认证"}},"follower":999,"following":true,"archive_count":15,"like_num":8888}}"#).unwrap();
        assert!(card.contains("\"followed\":true"));
        assert!(card.contains("\"followers\":999"));
        let vids = parse_space_videos(r#"{"code":0,"data":{"page":{"pn":1,"ps":20,"count":25},"list":{"vlist":[{"bvid":"BV1s1","aid":10,"title":"Space Vid","author":"Tester","mid":77,"pic":"//i0/v.jpg","length":"02:05","play":300,"video_review":4,"created":1700000100}]}}}"#).unwrap();
        assert!(vids.contains("\"has_more\":true"));
        assert!(vids.contains("\"duration\":125"));
    }

    #[test]
    fn parses_online_total_watchers() {
        let out = parse_online_total(r#"{"code":0,"data":{"total":"6000+","count":"661","show_switch":{"total":true,"count":true}}}"#).unwrap();
        let parsed = json::parse(&out).unwrap();
        assert_eq!(parsed.str_at("total"), "6000+");
        assert_eq!(parsed.str_at("count"), "661");
        assert_eq!(parsed.str_at("text"), "6000+人正在看");

        let fallback = parse_online_total(r#"{"code":0,"data":{"total":"0","count":42,"show_switch":{"total":false,"count":true}}}"#).unwrap();
        let parsed_fb = json::parse(&fallback).unwrap();
        assert_eq!(parsed_fb.str_at("text"), "42人正在看");

        let hidden = parse_online_total(r#"{"code":0,"data":{"total":"100","count":"10","show_switch":{"total":false,"count":false}}}"#).unwrap();
        assert_eq!(json::parse(&hidden).unwrap().str_at("text"), "");
    }

    #[test]
    fn parses_recommend_badges_and_high_like_labels() {
        let body = r#"{"code":0,"data":{"item":[
            {"bvid":"BV1fol","id":1,"cid":11,"title":"Followed Vid","pic":"//i0/1.jpg","duration":90,"is_followed":1,"owner":{"mid":10,"name":"UpFol"},"stat":{"view":1000,"danmaku":24,"like":500}},
            {"bvid":"BV1lk3","id":2,"cid":12,"title":"Like 3W","pic":"//i0/2.jpg","duration":90,"is_followed":0,"rcmd_reason":{"content":"3万点赞","reason_type":3},"owner":{"mid":11,"name":"Up3W"},"stat":{"view":20000,"danmaku":80,"like":31000}},
            {"bvid":"BV1lk15","id":3,"cid":13,"title":"High Like Fallback","pic":"//i0/3.jpg","duration":90,"is_followed":0,"owner":{"mid":12,"name":"UpHigh"},"stat":{"view":500000,"danmaku":0,"like":152000}},
            {"bvid":"BV1mil","id":4,"cid":14,"title":"Million Like","pic":"//i0/4.jpg","duration":90,"is_followed":0,"owner":{"mid":13,"name":"UpMil"},"stat":{"view":3000000,"danmaku":900,"like":1200000}},
            {"bvid":"BV1norm","id":5,"cid":15,"title":"Normal 2W","pic":"//i0/5.jpg","duration":90,"is_followed":0,"owner":{"mid":14,"name":"UpNorm"},"stat":{"view":80000,"danmaku":12,"like":25000}}
        ]}}"#;
        let parsed = parse_feed(body, SOURCE_RECOMMEND).unwrap();
        let doc = json::parse(&parsed).unwrap();
        let items = doc.get("items").and_then(Json::as_array).unwrap();
        assert_eq!(items.len(), 5);
        assert_eq!(items[0].bool_at("is_followed"), true);
        assert_eq!(items[0].str_at("rcmd_reason"), "已关注");
        assert_eq!(items[0].i64_at("danmaku"), 24);
        assert_eq!(items[1].str_at("rcmd_reason"), "3万点赞");
        assert_eq!(items[1].i64_at("rcmd_reason_type"), 3);
        assert_eq!(items[2].str_at("rcmd_reason"), "15万点赞");
        assert_eq!(items[2].i64_at("rcmd_reason_type"), 3);
        assert_eq!(items[2].i64_at("danmaku"), 0);
        assert_eq!(items[3].str_at("rcmd_reason"), "百万点赞");
        assert_eq!(items[4].str_at("rcmd_reason"), "");
        assert_eq!(items[4].i64_at("rcmd_reason_type"), 0);

        let pop = parse_feed(
            r#"{"code":0,"data":{"list":[{"bvid":"BV1pop","aid":9,"cid":19,"title":"Pop","pic":"//i0/p.jpg","duration":60,"owner":{"mid":1,"name":"UP"},"stat":{"view":100,"danmaku":5},"rcmd_reason":{"content":"百万播放"}}]}}"#,
            SOURCE_POPULAR,
        )
        .unwrap();
        let pop_doc = json::parse(&pop).unwrap();
        let pop_item = &pop_doc.get("items").and_then(Json::as_array).unwrap()[0];
        assert_eq!(pop_item.bool_at("is_popular"), true);
        assert_eq!(pop_item.str_at("rcmd_reason"), "百万播放");
    }

    #[test]
    fn parses_view_copyright_space_vip_mcn_and_related_badges() {
        let view = parse_view(
            r#"{"code":0,"data":{"bvid":"BV1cr","aid":5,"cid":6,"title":"T","pic":"//i0/a.jpg","duration":60,"pubdate":1700000000,"copyright":1,"owner":{"mid":42,"name":"UP"},"stat":{"view":100}}}"#,
        )
        .unwrap();
        let view_doc = json::parse(&view).unwrap();
        assert_eq!(view_doc.path_i64(&["video", "copyright"]), 1);

        let card = parse_space_card(
            r#"{"code":0,"data":{"card":{"mid":"77","name":"Vip","face":"//i0/u.jpg","sign":"hi","level_info":{"current_level":6},"vip":{"status":1},"Official":{"title":"知名UP主"}},"follower":10,"following":false,"archive_count":5,"like_num":99}}"#,
        )
        .unwrap();
        let card_doc = json::parse(&card).unwrap();
        assert_eq!(card_doc.path_i64(&["profile", "vip_status"]), 1);

        let acc_with_mcn = parse_space_acc_info(
            r#"{"code":0,"data":{"mid":77,"name":"Vip","face":"//i0/u.jpg","sign":"bio","level":6,"official":{"title":"认证"},"vip":{"status":1},"mcn_info":{"mcn_id":123,"mcn_name":"星辰文化"}}}"#,
        )
        .unwrap();
        let acc_doc = json::parse(&acc_with_mcn).unwrap();
        assert_eq!(acc_doc.path_str(&["profile", "mcn_name"]), "星辰文化");
        assert_eq!(acc_doc.path_i64(&["profile", "vip_status"]), 1);

        let acc_null_mcn = parse_space_acc_info(
            r#"{"code":0,"data":{"mid":78,"name":"Solo","face":"//i0/s.jpg","sign":"","level":4,"mcn_info":null}}"#,
        )
        .unwrap();
        assert_eq!(
            json::parse(&acc_null_mcn)
                .unwrap()
                .path_str(&["profile", "mcn_name"]),
            ""
        );

        let rel = parse_related(
            r#"{"code":0,"data":[
                {"bvid":"BV1r1","aid":1,"title":"Like Badge","pic":"//i0/1.jpg","duration":60,"owner":{"name":"A","mid":7},"stat":{"view":1000,"like":2500,"coin":300}},
                {"bvid":"BV1r2","aid":2,"title":"Coin Badge","pic":"//i0/2.jpg","duration":60,"owner":{"name":"B","mid":8},"stat":{"view":1000,"like":1200,"coin":2600}}
            ]}"#,
        )
        .unwrap();
        let rel_doc = json::parse(&rel).unwrap();
        let items = rel_doc.get("items").and_then(Json::as_array).unwrap();
        assert_eq!(items[0].str_at("rcmd_reason"), "2千点赞");
        assert_eq!(items[1].str_at("rcmd_reason"), "2千投币");
    }
}
