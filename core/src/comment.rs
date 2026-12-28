//! Bilibili comments: one stable model and one cursor state for the panel,
//! plus one paged state for the reply detail. UIKit renders; this module owns
//! parsing, deduplication, preview selection, emoji metadata and pagination.

use std::collections::BTreeMap;
use std::sync::Mutex;

use crate::json::{self, quote, Json};
use crate::media::https_url;
use crate::wbi;

const API: &str = "https://api.bilibili.com";
pub const MODE_LATEST: i32 = 2;
pub const MODE_HOT: i32 = 3;

#[derive(Clone, Debug, PartialEq)]
pub struct Emoji {
    pub text: String,
    pub url: String,
    pub size: i64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Picture {
    pub url: String,
    pub width: i64,
    pub height: i64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct AtTarget {
    pub name: String,
    pub mid: i64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct JumpUrl {
    pub key: String,
    pub title: String,
    pub url: String,
    pub icon: String,
    pub kind: i64,
    pub is_search: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Comment {
    pub rpid: i64,
    pub oid: i64,
    pub root: i64,
    pub parent: i64,
    pub mid: i64,
    pub uname: String,
    pub avatar: String,
    pub message: String,
    pub reply_body: String,
    pub reply_to_name: String,
    pub reply_to_mid: i64,
    pub time_text: String,
    pub location: String,
    pub ctime: i64,
    pub like: i64,
    pub reply_count: i64,
    pub level: i64,
    pub is_senior: bool,
    pub vip_type: i64,
    pub vip_status: i64,
    pub is_vip: bool,
    pub vip_pink_name: bool,
    pub sub_reply_entry_text: String,
    pub is_up: bool,
    pub is_top: bool,
    pub liked: bool,
    pub hated: bool,
    pub up_liked: bool,
    pub up_replied: bool,
    pub note_cvid: i64,
    pub note_url: String,
    pub vote_title: String,
    pub vote_count: i64,
    pub card_label: String,
    pub fans_medal_name: String,
    pub fans_medal_level: i64,
    pub emojis: Vec<Emoji>,
    pub pictures: Vec<Picture>,
    pub at_targets: Vec<AtTarget>,
    pub jump_urls: Vec<JumpUrl>,
    pub replies: Vec<Comment>,
}

#[derive(Clone, Debug, Default)]
pub struct CommentPage {
    pub comments: Vec<Comment>,
    pub total: i64,
    pub mode: i32,
    pub is_end: bool,
    pub limited: bool,
    pub next: i64,
    pub offset: String,
    pub upper_mid: i64,
}

#[derive(Clone, Debug, Default)]
pub struct ReplyPage {
    pub root: Option<Comment>,
    pub replies: Vec<Comment>,
    pub total: i64,
    pub page: i64,
    pub is_end: bool,
    pub upper_mid: i64,
}

fn api_error(root: &Json) -> Option<String> {
    let code = root.i64_at("code");
    if code == 0 {
        return None;
    }
    let message = {
        let primary = root.str_at("message");
        if primary.is_empty() { root.str_at("msg") } else { primary }
    };
    Some(if message.is_empty() {
        "评论服务暂时不可用，请稍后重试".to_string()
    } else {
        message.to_string()
    })
}

fn parse_emojis(content: &Json) -> Vec<Emoji> {
    let mut out = Vec::new();
    if let Some(Json::Obj(pairs)) = content.get("emote") {
        for (key, value) in pairs {
            let text = if !key.is_empty() {
                key.as_str()
            } else {
                value.str_at("text")
            };
            let raw_url = {
                let primary = value.str_at("url");
                if !primary.is_empty() {
                    primary
                } else {
                    let gif = value.str_at("gif_url");
                    if !gif.is_empty() { gif } else { value.str_at("webp_url") }
                }
            };
            let url = https_url(raw_url);
            if text.is_empty() || url.is_empty() {
                continue;
            }
            out.push(Emoji {
                text: text.to_string(),
                url,
                size: value.path_i64(&["meta", "size"]),
            });
        }
    }
    out
}

fn parse_pictures(content: &Json) -> Vec<Picture> {
    let mut out = Vec::new();
    if let Some(list) = content.get("pictures").and_then(Json::as_array) {
        for item in list {
            let raw_url = {
                let primary = item.str_at("img_src");
                if !primary.is_empty() {
                    primary
                } else {
                    let src = item.str_at("src");
                    if !src.is_empty() { src } else { item.str_at("url") }
                }
            };
            let url = https_url(raw_url);
            if url.is_empty() {
                continue;
            }
            out.push(Picture {
                url,
                width: item.i64_at("img_width").max(0),
                height: item.i64_at("img_height").max(0),
            });
        }
    }
    out
}

fn parse_at_targets(content: &Json) -> Vec<AtTarget> {
    let mut out: Vec<AtTarget> = Vec::new();
    if let Some(Json::Obj(pairs)) = content.get("at_name_to_mid") {
        for (name, value) in pairs {
            if name.is_empty() { continue; }
            let mid = value.as_i64().unwrap_or(0);
            if !out.iter().any(|t| t.name == *name) {
                out.push(AtTarget { name: name.clone(), mid });
            }
        }
    }
    if let Some(members) = content.get("members").and_then(Json::as_array) {
        for member in members {
            let name = member.str_at("uname");
            if name.is_empty() { continue; }
            let mid = member.i64_at("mid");
            if let Some(existing) = out.iter_mut().find(|t| t.name == name) {
                if existing.mid <= 0 && mid > 0 { existing.mid = mid; }
            } else {
                out.push(AtTarget { name: name.to_string(), mid });
            }
        }
    }
    out
}

fn normalize_jump_url(raw: &str) -> String {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return String::new();
    }
    if trimmed.starts_with("//") || trimmed.starts_with("http://") || trimmed.starts_with("https://") {
        https_url(trimmed)
    } else {
        trimmed.to_string()
    }
}

fn parse_jump_urls(content: &Json) -> Vec<JumpUrl> {
    let mut out: Vec<JumpUrl> = Vec::new();
    if let Some(Json::Obj(pairs)) = content.get("jump_url") {
        for (key, value) in pairs {
            if key.is_empty() || !matches!(value, Json::Obj(_)) {
                continue;
            }
            if out.iter().any(|item| item.key == *key) {
                continue;
            }
            let raw_url = {
                let pc = value.str_at("pc_url").trim();
                if !pc.is_empty() {
                    pc
                } else {
                    let u = value.str_at("url").trim();
                    if !u.is_empty() {
                        u
                    } else {
                        let app = value.str_at("app_url").trim();
                        if !app.is_empty() { app } else { value.str_at("app_url_schema").trim() }
                    }
                }
            };
            let mut url = normalize_jump_url(raw_url);
            if url.is_empty()
                && (key.starts_with("http://") || key.starts_with("https://") || key.starts_with("//"))
            {
                url = https_url(key);
            }
            let title = value.str_at("title").trim().to_string();
            let raw_icon = {
                let prefix = value.str_at("prefix_icon");
                if !prefix.is_empty() { prefix } else { value.str_at("icon") }
            };
            let icon = https_url(raw_icon);
            let kind = value
                .get("type")
                .and_then(Json::as_i64)
                .or_else(|| value.get("jump_type").and_then(Json::as_i64))
                .unwrap_or(0);
            let url_lower = url.to_ascii_lowercase();
            let app_schema_lower = value.str_at("app_url_schema").trim().to_ascii_lowercase();
            let prefix_icon_raw = value.str_at("prefix_icon");
            let prefix_icon_https = https_url(prefix_icon_raw);
            let extra_word_search = value
                .path(&["extra", "is_word_search"])
                .map(|v| v.as_bool().unwrap_or(false) || v.as_i64().unwrap_or(0) != 0)
                .unwrap_or(false);
            let is_search = extra_word_search
                || value.bool_at("is_word_search")
                || value.i64_at("is_word_search") != 0
                || url_lower.contains("search.bilibili.com")
                || url_lower.starts_with("bilibili://search")
                || app_schema_lower.starts_with("bilibili://search")
                || prefix_icon_raw.to_ascii_lowercase().contains("search")
                || prefix_icon_https.to_ascii_lowercase().contains("search");
            if is_search && url.is_empty() {
                let kw = if !title.is_empty() { title.as_str() } else { key.as_str() };
                url = format!("https://search.bilibili.com/all?keyword={}", wbi::percent_encode(kw));
            }
            if url.is_empty() && title.is_empty() && !is_search {
                continue;
            }
            out.push(JumpUrl {
                key: key.clone(),
                title,
                url,
                icon,
                kind,
                is_search,
            });
        }
    }
    out
}

fn is_bare_id_boundary_before(bytes: &[u8], idx: usize) -> bool {
    idx == 0 || (!bytes[idx - 1].is_ascii_alphanumeric() && bytes[idx - 1] != b'_')
}

fn is_bare_id_boundary_after(bytes: &[u8], end: usize) -> bool {
    end >= bytes.len() || (!bytes[end].is_ascii_alphanumeric() && bytes[end] != b'_')
}

fn append_bare_id_jump_urls(message: &str, out: &mut Vec<JumpUrl>) {
    if message.is_empty() {
        return;
    }
    let mut covered: Vec<(usize, usize)> = Vec::new();
    for jump in out.iter() {
        if jump.key.is_empty() {
            continue;
        }
        let mut from = 0;
        while let Some(pos) = message[from..].find(&jump.key) {
            let abs = from + pos;
            covered.push((abs, abs + jump.key.len()));
            from = abs + jump.key.len();
        }
    }
    let is_covered = |s: usize, e: usize, spans: &[(usize, usize)]| -> bool {
        spans.iter().any(|&(cs, ce)| s < ce && e > cs)
    };

    let bytes = message.as_bytes();
    let mut i = 0;
    while i + 2 < bytes.len() {
        if !is_bare_id_boundary_before(bytes, i) {
            i += 1;
            continue;
        }
        let b0 = bytes[i];
        let b1 = bytes[i + 1];
        if (b0 == b'B' || b0 == b'b') && (b1 == b'V' || b1 == b'v') && i + 12 <= bytes.len() {
            let slice = &bytes[i + 2..i + 12];
            if slice.iter().all(|b| b.is_ascii_alphanumeric()) && is_bare_id_boundary_after(bytes, i + 12) {
                let end = i + 12;
                let key_str = &message[i..end];
                if !is_covered(i, end, &covered) && !out.iter().any(|j| j.key == key_str) {
                    let bvid = format!("BV{}", &key_str[2..]);
                    out.push(JumpUrl {
                        key: key_str.to_string(),
                        title: String::new(),
                        url: format!("https://www.bilibili.com/video/{}", bvid),
                        icon: String::new(),
                        kind: 1,
                        is_search: false,
                    });
                    covered.push((i, end));
                }
                i = end;
                continue;
            }
        }
        let prefix_kind = match (b0.to_ascii_lowercase(), b1.to_ascii_lowercase()) {
            (b'a', b'v') => Some("av"),
            (b'c', b'v') => Some("cv"),
            (b'a', b'u') => Some("au"),
            _ => None,
        };
        if let Some(kind_tag) = prefix_kind {
            let mut end = i + 2;
            while end < bytes.len() && bytes[end].is_ascii_digit() {
                end += 1;
            }
            if end > i + 2 && is_bare_id_boundary_after(bytes, end) {
                let key_str = &message[i..end];
                let num_part = &key_str[2..];
                if !is_covered(i, end, &covered) && !out.iter().any(|j| j.key == key_str) {
                    let url = match kind_tag {
                        "av" => format!("https://www.bilibili.com/video/av{}", num_part),
                        "cv" => format!("https://www.bilibili.com/read/cv{}", num_part),
                        "au" => format!("https://www.bilibili.com/audio/au{}", num_part),
                        _ => String::new(),
                    };
                    out.push(JumpUrl {
                        key: key_str.to_string(),
                        title: String::new(),
                        url,
                        icon: String::new(),
                        kind: 0,
                        is_search: false,
                    });
                    covered.push((i, end));
                }
                i = end;
                continue;
            }
        }
        i += 1;
    }
}

fn strip_reply_colon(after_name: &str) -> Option<&str> {
    let trimmed = after_name.trim_start_matches(' ');
    trimmed.strip_prefix('：').or_else(|| trimmed.strip_prefix(':'))
}

fn extract_reply_target(message: &str, at_targets: &[AtTarget]) -> (String, i64, String) {
    let after_prefix = message
        .strip_prefix("回复 @")
        .or_else(|| message.strip_prefix("回复@"));
    if let Some(rest) = after_prefix {
        let mut best: Option<(&AtTarget, &str)> = None;
        for target in at_targets {
            if target.name.is_empty() { continue; }
            if let Some(after_name) = rest.strip_prefix(&target.name) {
                if let Some(body) = strip_reply_colon(after_name) {
                    if best.map_or(true, |(prev, _)| target.name.len() > prev.name.len()) {
                        best = Some((target, body));
                    }
                }
            }
        }
        if let Some((target, body)) = best {
            return (target.name.clone(), target.mid, body.trim_start().to_string());
        }
        for delim in [" :", "：", ":"] {
            if let Some(idx) = rest.find(delim) {
                let candidate = rest[..idx].trim();
                if !candidate.is_empty() && candidate.chars().count() <= 48 && !candidate.contains('\n') {
                    let body = rest[idx + delim.len()..].trim_start().to_string();
                    let mid = at_targets.iter()
                        .find(|t| t.mid > 0 && t.name == candidate)
                        .or_else(|| at_targets.iter().find(|t| {
                            if t.mid <= 0 { return false; }
                            let trimmed = t.name.trim();
                            trimmed == candidate || trimmed.eq_ignore_ascii_case(candidate)
                        }))
                        .map(|t| t.mid)
                        .unwrap_or(0);
                    return (candidate.to_string(), mid, body);
                }
            }
        }
    }
    (String::new(), 0, message.to_string())
}

fn resolve_missing_reply_to_mids(comments: &mut [Comment], root: Option<&Comment>) {
    if comments.is_empty() {
        return;
    }
    let snapshot: Vec<(i64, i64, String)> = comments
        .iter()
        .filter(|c| c.mid > 0)
        .map(|c| (c.rpid, c.mid, c.uname.clone()))
        .collect();
    for comment in comments.iter_mut() {
        if comment.reply_to_name.is_empty() || comment.reply_to_mid > 0 {
            continue;
        }
        let target = comment.reply_to_name.trim();
        if let Some(r) = root {
            if r.mid > 0 {
                let r_name = r.uname.trim();
                if (comment.parent > 0 && r.rpid == comment.parent)
                    || (!target.is_empty() && (r_name == target || r_name.eq_ignore_ascii_case(target)))
                {
                    comment.reply_to_mid = r.mid;
                    continue;
                }
            }
        }
        if comment.parent > 0 {
            if let Some(&(_, mid, _)) = snapshot.iter().find(|(rpid, _, _)| *rpid == comment.parent) {
                comment.reply_to_mid = mid;
                continue;
            }
        }
        if !target.is_empty() {
            if let Some(&(_, mid, _)) = snapshot.iter().find(|(_, _, uname)| {
                let name = uname.trim();
                name == target || name.eq_ignore_ascii_case(target)
            }) {
                comment.reply_to_mid = mid;
            }
        }
    }
}

fn parse_comment_node(node: &Json, upper_mid: i64, top: bool, with_preview: bool) -> Option<Comment> {
    if !matches!(node, Json::Obj(_)) {
        return None;
    }
    let content = node.get("content").unwrap_or(&Json::Null);
    let member = node.get("member").unwrap_or(&Json::Null);
    let reply_control = node.get("reply_control").unwrap_or(&Json::Null);
    let up_action = node.get("up_action").unwrap_or(&Json::Null);
    let message = content.str_at("message").trim().to_string();
    let emojis = parse_emojis(content);
    let mut pictures = parse_pictures(content);
    let rich_note = content.path(&["rich_text", "note"]);
    let note_url = rich_note
        .map(|n| normalize_jump_url(n.str_at("click_url")))
        .unwrap_or_default();
    let mut note_cvid = rich_note.map(|n| n.i64_at("cvid")).unwrap_or(0).max(0);
    if note_cvid <= 0 && !note_url.is_empty() {
        let parsed = crate::router::parse_target_json(&note_url);
        if let Ok(obj) = json::parse(&parsed) {
            if obj.str_at("kind") == "article" {
                note_cvid = obj.i64_at("id").max(0);
            }
        }
    }
    if pictures.is_empty() {
        if let Some(note_imgs) = rich_note.and_then(|n| n.get("images")).and_then(Json::as_array) {
            for img in note_imgs {
                let raw_url = {
                    let s = img.as_str().unwrap_or("");
                    if !s.is_empty() {
                        s
                    } else {
                        let u = img.str_at("img_src");
                        if !u.is_empty() { u } else { img.str_at("url") }
                    }
                };
                let url = https_url(raw_url);
                if !url.is_empty() {
                    pictures.push(Picture {
                        url,
                        width: img.i64_at("img_width").max(0),
                        height: img.i64_at("img_height").max(0),
                    });
                }
            }
        }
    }
    if message.is_empty() && emojis.is_empty() && pictures.is_empty() && note_url.is_empty() {
        return None;
    }
    let at_targets = parse_at_targets(content);
    let mut jump_urls = parse_jump_urls(content);
    append_bare_id_jump_urls(&message, &mut jump_urls);
    let (vote_title, vote_count) = match content.get("vote") {
        Some(vote) => {
            let t = vote.str_at("title").trim().to_string();
            let c = vote.get("cnt").and_then(Json::as_i64)
                .or_else(|| vote.get("count").and_then(Json::as_i64))
                .unwrap_or(0)
                .max(0);
            (t, c)
        }
        None => (String::new(), 0),
    };
    let card_label = reply_control
        .get("card_label")
        .and_then(Json::as_array)
        .and_then(|arr| arr.first())
        .map(|item| item.str_at("text_content").trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_default();
    let (fans_medal_name, fans_medal_level) = match member.get("fans_detail") {
        Some(fd) => (
            fd.str_at("medal_name").trim().to_string(),
            fd.i64_at("level").max(0),
        ),
        None => (String::new(), 0),
    };
    let (reply_to_name, reply_to_mid, reply_body) = extract_reply_target(&message, &at_targets);
    let mid = member.i64_at("mid");
    let mut time_text = reply_control.str_at("time_desc").to_string();
    for suffix in ["发布", "回复"] {
        if let Some(stripped) = time_text.strip_suffix(suffix) {
            time_text = stripped.trim().to_string();
        }
    }
    let location = reply_control.str_at("location").trim().to_string();
    let reply_count = node
        .get("rcount")
        .and_then(Json::as_i64)
        .unwrap_or_else(|| node.i64_at("count"))
        .max(0);
    let mut previews = Vec::new();
    if with_preview {
        if let Some(list) = node.get("replies").and_then(Json::as_array) {
            for child in list {
                if let Some(comment) = parse_comment_node(child, upper_mid, false, false) {
                    previews.push(comment);
                }
            }
        }
    }
    let vip = member.get("vip").unwrap_or(&Json::Null);
    let vip_type = vip.i64_at("vipType").max(0);
    let vip_status = vip.i64_at("vipStatus").max(0);
    let avatar_subscript = vip.i64_at("avatar_subscript");
    let is_vip = vip_status == 1 && (vip_type > 0 || avatar_subscript > 0);
    let nickname_color = vip.str_at("nickname_color").trim().to_ascii_lowercase();
    let vip_pink_name = vip_status == 1 && (vip_type >= 2 || nickname_color == "#fb7299");
    let sub_reply_entry_text = reply_control.str_at("sub_reply_entry_text").trim().to_string();
    let mut comment = Comment {
        rpid: node.i64_at("rpid"),
        oid: node.i64_at("oid"),
        root: node.i64_at("root"),
        parent: node.i64_at("parent"),
        mid,
        uname: member.str_at("uname").to_string(),
        avatar: https_url(member.str_at("avatar")),
        message,
        reply_body,
        reply_to_name,
        reply_to_mid,
        time_text,
        location,
        ctime: node.i64_at("ctime"),
        like: node.i64_at("like"),
        reply_count,
        level: member
            .path(&["level_info", "current_level"])
            .and_then(Json::as_i64)
            .map(|value| value.clamp(0, 6))
            .unwrap_or(-1),
        is_senior: member.bool_at("is_senior_member") || member.i64_at("is_senior_member") == 1,
        vip_type,
        vip_status,
        is_vip,
        vip_pink_name,
        sub_reply_entry_text,
        is_up: upper_mid > 0 && mid == upper_mid,
        is_top: top || reply_control.bool_at("is_up_top"),
        liked: node.i64_at("action") == 1,
        hated: node.i64_at("action") == 2,
        up_liked: up_action.bool_at("like"),
        up_replied: up_action.bool_at("reply"),
        note_cvid,
        note_url,
        vote_title,
        vote_count,
        card_label,
        fans_medal_name,
        fans_medal_level,
        emojis,
        pictures,
        at_targets,
        jump_urls,
        replies: Vec::new(),
    };
    if !previews.is_empty() {
        resolve_missing_reply_to_mids(&mut previews, Some(&comment));
        comment.replies = previews;
    }
    Some(comment)
}

fn push_comment(out: &mut String, comment: &Comment, with_previews: bool) {
    out.push_str("{\"rpid\":");
    out.push_str(&comment.rpid.to_string());
    out.push_str(",\"oid\":");
    out.push_str(&comment.oid.to_string());
    out.push_str(",\"root\":");
    out.push_str(&comment.root.to_string());
    out.push_str(",\"parent\":");
    out.push_str(&comment.parent.to_string());
    out.push_str(",\"mid\":");
    out.push_str(&comment.mid.to_string());
    out.push_str(",\"uname\":");
    out.push_str(&quote(&comment.uname));
    out.push_str(",\"avatar\":");
    out.push_str(&quote(&comment.avatar));
    out.push_str(",\"message\":");
    out.push_str(&quote(&comment.message));
    out.push_str(",\"reply_body\":");
    out.push_str(&quote(&comment.reply_body));
    out.push_str(",\"reply_to_name\":");
    out.push_str(&quote(&comment.reply_to_name));
    out.push_str(",\"reply_to_mid\":");
    out.push_str(&comment.reply_to_mid.to_string());
    out.push_str(",\"time_text\":");
    out.push_str(&quote(&comment.time_text));
    out.push_str(",\"location\":");
    out.push_str(&quote(&comment.location));
    out.push_str(",\"ctime\":");
    out.push_str(&comment.ctime.to_string());
    out.push_str(",\"like\":");
    out.push_str(&comment.like.to_string());
    out.push_str(",\"reply_count\":");
    out.push_str(&comment.reply_count.to_string());
    out.push_str(",\"level\":");
    out.push_str(&comment.level.to_string());
    out.push_str(",\"is_senior\":");
    out.push_str(if comment.is_senior { "true" } else { "false" });
    out.push_str(",\"vip_type\":");
    out.push_str(&comment.vip_type.to_string());
    out.push_str(",\"vip_status\":");
    out.push_str(&comment.vip_status.to_string());
    out.push_str(",\"is_vip\":");
    out.push_str(if comment.is_vip { "true" } else { "false" });
    out.push_str(",\"vip_pink_name\":");
    out.push_str(if comment.vip_pink_name { "true" } else { "false" });
    out.push_str(",\"sub_reply_entry_text\":");
    out.push_str(&quote(&comment.sub_reply_entry_text));
    out.push_str(",\"is_up\":");
    out.push_str(if comment.is_up { "true" } else { "false" });
    out.push_str(",\"is_top\":");
    out.push_str(if comment.is_top { "true" } else { "false" });
    out.push_str(",\"liked\":");
    out.push_str(if comment.liked { "true" } else { "false" });
    out.push_str(",\"hated\":");
    out.push_str(if comment.hated { "true" } else { "false" });
    out.push_str(",\"up_liked\":");
    out.push_str(if comment.up_liked { "true" } else { "false" });
    out.push_str(",\"up_replied\":");
    out.push_str(if comment.up_replied { "true" } else { "false" });
    out.push_str(",\"note_cvid\":");
    out.push_str(&comment.note_cvid.to_string());
    out.push_str(",\"note_url\":");
    out.push_str(&quote(&comment.note_url));
    out.push_str(",\"vote_title\":");
    out.push_str(&quote(&comment.vote_title));
    out.push_str(",\"vote_count\":");
    out.push_str(&comment.vote_count.to_string());
    out.push_str(",\"card_label\":");
    out.push_str(&quote(&comment.card_label));
    out.push_str(",\"fans_medal_name\":");
    out.push_str(&quote(&comment.fans_medal_name));
    out.push_str(",\"fans_medal_level\":");
    out.push_str(&comment.fans_medal_level.to_string());
    out.push_str(",\"emojis\":[");
    for (index, emoji) in comment.emojis.iter().enumerate() {
        if index > 0 { out.push(','); }
        out.push_str("{\"text\":");
        out.push_str(&quote(&emoji.text));
        out.push_str(",\"url\":");
        out.push_str(&quote(&emoji.url));
        out.push_str(",\"size\":");
        out.push_str(&emoji.size.to_string());
        out.push('}');
    }
    out.push_str("],\"pictures\":[");
    for (index, pic) in comment.pictures.iter().enumerate() {
        if index > 0 { out.push(','); }
        out.push_str("{\"url\":");
        out.push_str(&quote(&pic.url));
        out.push_str(",\"width\":");
        out.push_str(&pic.width.to_string());
        out.push_str(",\"height\":");
        out.push_str(&pic.height.to_string());
        out.push('}');
    }
    out.push_str("],\"at_targets\":[");
    for (index, target) in comment.at_targets.iter().enumerate() {
        if index > 0 { out.push(','); }
        out.push_str("{\"name\":");
        out.push_str(&quote(&target.name));
        out.push_str(",\"mid\":");
        out.push_str(&target.mid.to_string());
        out.push('}');
    }
    out.push_str("],\"jump_urls\":[");
    for (index, jump) in comment.jump_urls.iter().enumerate() {
        if index > 0 { out.push(','); }
        out.push_str("{\"key\":");
        out.push_str(&quote(&jump.key));
        out.push_str(",\"title\":");
        out.push_str(&quote(&jump.title));
        out.push_str(",\"url\":");
        out.push_str(&quote(&jump.url));
        out.push_str(",\"icon\":");
        out.push_str(&quote(&jump.icon));
        out.push_str(",\"type\":");
        out.push_str(&jump.kind.to_string());
        out.push_str(",\"is_search\":");
        out.push_str(if jump.is_search { "true" } else { "false" });
        out.push('}');
    }
    out.push_str("],\"replies\":[");
    if with_previews {
        for (index, reply) in comment.replies.iter().take(3).enumerate() {
            if index > 0 { out.push(','); }
            push_comment(out, reply, false);
        }
    }
    out.push_str("]}");
}

fn comments_json(comments: &[Comment]) -> String {
    let mut out = String::with_capacity(comments.len().saturating_mul(512) + 16);
    out.push('[');
    for (index, comment) in comments.iter().enumerate() {
        if index > 0 { out.push(','); }
        push_comment(&mut out, comment, true);
    }
    out.push(']');
    out
}

/// Parse the first or next page of the main comment endpoint.
pub fn parse_main(body: &str, upper_mid: i64, loaded_before: usize, requested_mode: i32) -> Result<CommentPage, String> {
    let root = json::parse(body).map_err(|error| format!("评论解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = root.get("data").filter(|node| matches!(node, Json::Obj(_)))
        .ok_or_else(|| "接口没有返回评论数据".to_string())?;
    let effective_upper_mid = if upper_mid > 0 {
        upper_mid
    } else {
        data.path_i64(&["upper", "mid"])
    };
    let mut comments = Vec::new();
    let mut seen = std::collections::HashSet::<i64>::new();
    if let Some(top_list) = data.get("top_replies").and_then(Json::as_array) {
        for node in top_list {
            if let Some(comment) = parse_comment_node(node, effective_upper_mid, true, true) {
                if !seen.insert(comment.rpid) { continue; }
                comments.push(comment);
            }
        }
    }
    if let Some(top) = data.get("top") {
        if let Some(comment) = parse_comment_node(top, effective_upper_mid, true, true) {
            if seen.insert(comment.rpid) {
                comments.push(comment);
            }
        }
    }
    if let Some(list) = data.get("replies").and_then(Json::as_array) {
        for node in list {
            if let Some(comment) = parse_comment_node(node, effective_upper_mid, false, true) {
                if !seen.insert(comment.rpid) { continue; }
                comments.push(comment);
            }
        }
    }
    let cursor = data.get("cursor");
    let total = {
        let value = cursor.map(|node| node.i64_at("all_count")).unwrap_or(0);
        if value > 0 { value } else { data.path_i64(&["page", "acount"]) }
    };
    let mode = cursor.map(|node| node.i64_at("mode") as i32).filter(|value| *value == MODE_HOT || *value == MODE_LATEST)
        .unwrap_or(requested_mode);
    let is_end = cursor.map(|node| node.bool_at("is_end")).unwrap_or(true);
    let next = cursor.map(|node| node.i64_at("next")).unwrap_or(0);
    let offset = cursor.map(|node| node.path_str(&["pagination_reply", "next_offset"])).unwrap_or("").to_string();
    let total = total.max((loaded_before + comments.len()) as i64);
    let loaded_after = loaded_before + comments.len();
    let limited = is_end && total as usize > loaded_after;
    Ok(CommentPage {
        comments,
        total,
        mode,
        is_end: is_end || (total > 0 && loaded_after >= total as usize),
        limited,
        next,
        offset,
        upper_mid: effective_upper_mid,
    })
}

/// Parse one page of `/x/v2/reply/reply`; the endpoint also returns the root
/// comment, which lets the detail page render even after a cold start.
pub fn parse_replies(body: &str, upper_mid: i64) -> Result<ReplyPage, String> {
    let root = json::parse(body).map_err(|error| format!("回复解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = root.get("data").filter(|node| matches!(node, Json::Obj(_)))
        .ok_or_else(|| "接口没有返回回复数据".to_string())?;
    let effective_upper_mid = if upper_mid > 0 {
        upper_mid
    } else {
        data.path_i64(&["upper", "mid"])
    };
    let root_comment = data.get("root").and_then(|node| parse_comment_node(node, effective_upper_mid, false, false));
    let mut replies = Vec::new();
    let mut seen = std::collections::HashSet::<i64>::new();
    if let Some(list) = data.get("replies").and_then(Json::as_array) {
        for node in list {
            if let Some(comment) = parse_comment_node(node, effective_upper_mid, false, false) {
                if !seen.insert(comment.rpid) { continue; }
                replies.push(comment);
            }
        }
    }
    let page = data.path_i64(&["page", "num"]).max(1);
    let size = data.path_i64(&["page", "size"]).max(1);
    let total = if page == 1 && replies.is_empty() {
        0
    } else {
        let count = data.path_i64(&["page", "count"]);
        if count > 0 { count } else { root_comment.as_ref().map(|comment| comment.reply_count).unwrap_or(0) }
    };
    resolve_missing_reply_to_mids(&mut replies, root_comment.as_ref());
    // A short first page can still be a guest/anti-abuse preview; only the
    // page arithmetic or an empty page proves the end.
    let is_end = replies.is_empty() || page * size >= total;
    Ok(ReplyPage { root: root_comment, replies, total, page, is_end, upper_mid: effective_upper_mid })
}

/// Parse one reply page without touching the paged reply-detail state. Used to
/// complete the 1-3 reply previews on the main comment list.
pub fn parse_reply_preview(body: &str, upper_mid: i64) -> Result<String, String> {
    let page = parse_replies(body, upper_mid)?;
    Ok(comments_json(&page.replies))
}

fn normalized_reply_type(reply_type: i32) -> i32 {
    if reply_type > 0 { reply_type } else { 1 }
}

pub fn replies_page_url_with_type(oid: i64, reply_type: i32, root_rpid: i64, page: i64) -> String {
    replies_url_with_type(oid, reply_type, root_rpid, page, MODE_HOT)
}

pub fn replies_page_url(oid: i64, root_rpid: i64, page: i64) -> String {
    replies_page_url_with_type(oid, 1, root_rpid, page)
}

pub fn main_url_with_type(oid: i64, reply_type: i32, mode: i32, next: i64, offset: &str) -> String {
    let rtype = normalized_reply_type(reply_type);
    let pagination = format!("{{\"offset\":{}}}", quote(offset));
    let wbi_params: Vec<(&str, String)> = vec![
        ("oid", oid.to_string()),
        ("type", rtype.to_string()),
        ("mode", mode.to_string()),
        ("pagination_str", pagination.clone()),
        ("plat", "1".to_string()),
        ("web_location", "1315875".to_string()),
    ];
    if let Ok(signed) = crate::state::signed_api_url("/x/v2/reply/wbi/main", &wbi_params) {
        return signed;
    }
    let mut url = format!(
        "{}/x/v2/reply/main?type={}&oid={}&mode={}&next={}&plat=1&web_location=1315875",
        API, rtype, oid, mode, next
    );
    if !offset.is_empty() || next == 0 {
        url.push_str("&pagination_str=");
        url.push_str(&wbi::percent_encode(&pagination));
    }
    url
}

#[allow(dead_code)]
pub fn main_url(oid: i64, mode: i32, next: i64, offset: &str) -> String {
    main_url_with_type(oid, 1, mode, next, offset)
}

pub fn replies_url_with_type(oid: i64, reply_type: i32, root_rpid: i64, page: i64, mode: i32) -> String {
    let rtype = normalized_reply_type(reply_type);
    let nohot = if mode == MODE_LATEST { 1 } else { 0 };
    format!(
        "{}/x/v2/reply/reply?type={}&oid={}&root={}&pn={}&ps=20&nohot={}",
        API, rtype, oid, root_rpid, page, nohot
    )
}

#[allow(dead_code)]
pub fn replies_url(oid: i64, root_rpid: i64, page: i64, mode: i32) -> String {
    replies_url_with_type(oid, 1, root_rpid, page, mode)
}

pub fn emote_panel_url() -> String {
    "https://api.bilibili.com/x/emote/user/panel/web?business=reply".to_string()
}

pub fn emote_default_packages_url() -> String {
    "https://api.bilibili.com/x/emote/package?business=reply&ids=1,2,4".to_string()
}

pub fn parse_emote_panel(body: &str) -> Result<String, String> {
    let root = crate::json::parse(body).map_err(|error| format!("表情数据解析失败：{}", error))?;
    if root.i64_at("code") != 0 {
        let msg = {
            let primary = root.str_at("message");
            if primary.is_empty() { root.str_at("msg") } else { primary }
        };
        return Err(if msg.is_empty() {
            "表情面板请求失败".to_string()
        } else {
            msg.to_string()
        });
    }
    let data = root
        .get("data")
        .filter(|node| matches!(node, Json::Obj(_)))
        .ok_or_else(|| "表情数据格式异常".to_string())?;
    let Some(raw_packages) = data
        .get("packages")
        .or_else(|| root.get("packages"))
        .and_then(Json::as_array)
    else {
        return Ok("{\"packages\":[]}".to_string());
    };

    let mut out = String::from("{\"packages\":[");
    let mut pkg_count = 0usize;
    for pkg in raw_packages {
        let Some(raw_emotes) = pkg
            .get("emote")
            .or_else(|| pkg.get("emotes"))
            .and_then(Json::as_array)
        else {
            continue;
        };
        let pkg_id = pkg.i64_at("id");
        let pkg_text = pkg.str_at("text").trim();
        let pkg_url = https_url(pkg.str_at("url"));
        let pkg_type = pkg.i64_at("type");

        let mut emotes_json = String::new();
        let mut em_count = 0usize;
        for em in raw_emotes {
            let em_text = em.str_at("text").trim();
            if em_text.is_empty() {
                continue;
            }
            let em_url = https_url(em.str_at("url"));
            let is_text = pkg_type == 4 || !em_url.starts_with("http");
            let size = em.path_i64(&["meta", "size"]).max(em.i64_at("size")).clamp(1, 2);
            if em_count > 0 {
                emotes_json.push(',');
            }
            em_count += 1;
            emotes_json.push_str("{\"text\":");
            emotes_json.push_str(&crate::json::quote(em_text));
            emotes_json.push_str(",\"url\":");
            emotes_json.push_str(&crate::json::quote(&em_url));
            emotes_json.push_str(&format!(",\"size\":{},\"is_text\":", size));
            emotes_json.push_str(if is_text { "true" } else { "false" });
            emotes_json.push('}');
        }

        if em_count == 0 {
            continue;
        }
        if pkg_count > 0 {
            out.push(',');
        }
        pkg_count += 1;
        out.push_str(&format!("{{\"id\":{},\"text\":", pkg_id));
        out.push_str(&crate::json::quote(pkg_text));
        out.push_str(",\"url\":");
        out.push_str(&crate::json::quote(&pkg_url));
        out.push_str(&format!(",\"type\":{},\"emotes\":[", pkg_type));
        out.push_str(&emotes_json);
        out.push_str("]}");
    }
    out.push_str("]}");
    Ok(out)
}

#[derive(Default)]
struct ListState {
    oid: i64,
    reply_type: i32,
    upper_mid: i64,
    mode: i32,
    next: i64,
    offset: String,
    is_end: bool,
    limited: bool,
    total: i64,
    comments: Vec<Comment>,
}

impl ListState {
    fn snapshot(&self) -> String {
        format!(
            "{{\"version\":1,\"oid\":{},\"reply_type\":{},\"mode\":{},\"total\":{},\"is_end\":{},\"limited\":{},\"next\":{},\"offset\":{},\"comments\":{}}}",
            self.oid,
            normalized_reply_type(self.reply_type),
            self.mode,
            self.total,
            if self.is_end { "true" } else { "false" },
            if self.limited { "true" } else { "false" },
            self.next,
            quote(&self.offset),
            comments_json(&self.comments)
        )
    }
}

#[derive(Default)]
struct ReplyState {
    oid: i64,
    reply_type: i32,
    root_rpid: i64,
    upper_mid: i64,
    mode: i32,
    page: i64,
    total: i64,
    is_end: bool,
    root: Option<Comment>,
    replies: Vec<Comment>,
}

impl ReplyState {
    fn snapshot(&self) -> String {
        let mut out = String::from("{\"version\":1,\"oid\":");
        out.push_str(&self.oid.to_string());
        out.push_str(",\"reply_type\":");
        out.push_str(&normalized_reply_type(self.reply_type).to_string());
        out.push_str(",\"root_rpid\":");
        out.push_str(&self.root_rpid.to_string());
        out.push_str(",\"mode\":");
        out.push_str(&self.mode.to_string());
        out.push_str(",\"page\":");
        out.push_str(&self.page.to_string());
        out.push_str(",\"total\":");
        out.push_str(&self.total.to_string());
        out.push_str(",\"is_end\":");
        out.push_str(if self.is_end { "true" } else { "false" });
        out.push_str(",\"root\":");
        match &self.root {
            Some(comment) => push_comment(&mut out, comment, false),
            None => out.push_str("null"),
        }
        out.push_str(",\"replies\":");
        out.push_str(&comments_json(&self.replies));
        out.push('}');
        out
    }
}

const MAX_CACHED_STATES: usize = 8;

#[derive(Default)]
struct ListStore {
    states: BTreeMap<(i64, i32, i32), ListState>,
    order: Vec<(i64, i32, i32)>,
    active: Option<(i64, i32, i32)>,
}

impl ListStore {
    fn touch(&mut self, key: (i64, i32, i32)) {
        self.order.retain(|item| *item != key);
        self.order.push(key);
        while self.order.len() > MAX_CACHED_STATES {
            let oldest = self.order.remove(0);
            if oldest != key {
                self.states.remove(&oldest);
            }
        }
    }
}

#[derive(Default)]
struct ReplyStore {
    states: BTreeMap<(i64, i32, i64, i32), ReplyState>,
    order: Vec<(i64, i32, i64, i32)>,
    active: Option<(i64, i32, i64, i32)>,
}

impl ReplyStore {
    fn touch(&mut self, key: (i64, i32, i64, i32)) {
        self.order.retain(|item| *item != key);
        self.order.push(key);
        while self.order.len() > MAX_CACHED_STATES {
            let oldest = self.order.remove(0);
            if oldest != key {
                self.states.remove(&oldest);
            }
        }
    }
}

static LIST_STORE: Mutex<Option<ListStore>> = Mutex::new(None);
static REPLY_STORE: Mutex<Option<ReplyStore>> = Mutex::new(None);

fn normalize_mode(mode: i32) -> i32 {
    if mode == MODE_LATEST { MODE_LATEST } else { MODE_HOT }
}

fn list_key(oid: i64, reply_type: i32, mode: i32) -> (i64, i32, i32) {
    (oid, normalized_reply_type(reply_type), normalize_mode(mode))
}

fn reply_key(oid: i64, reply_type: i32, root_rpid: i64, mode: i32) -> (i64, i32, i64, i32) {
    (oid, normalized_reply_type(reply_type), root_rpid, normalize_mode(mode))
}

pub fn reset_list_with_type(oid: i64, reply_type: i32, mode: i32, upper_mid: i64) -> String {
    let key = list_key(oid, reply_type, mode);
    let state = ListState {
        oid,
        reply_type: key.1,
        upper_mid,
        mode: key.2,
        ..ListState::default()
    };
    let snapshot = state.snapshot();
    let mut guard = LIST_STORE.lock().unwrap_or_else(|error| error.into_inner());
    let store = guard.get_or_insert_with(ListStore::default);
    store.states.insert(key, state);
    store.touch(key);
    store.active = Some(key);
    snapshot
}

pub fn reset_list(oid: i64, mode: i32, upper_mid: i64) -> String {
    reset_list_with_type(oid, 1, mode, upper_mid)
}

fn list_url_from_state(state: &ListState) -> String {
    if state.is_end || state.oid <= 0 {
        return String::new();
    }
    main_url_with_type(state.oid, state.reply_type, state.mode, state.next, &state.offset)
}

pub fn list_url() -> Result<String, String> {
    let guard = LIST_STORE.lock().unwrap_or_else(|error| error.into_inner());
    let store = guard.as_ref().ok_or_else(|| "评论列表尚未初始化".to_string())?;
    let key = store.active.ok_or_else(|| "评论列表尚未初始化".to_string())?;
    let state = store.states.get(&key).ok_or_else(|| "评论列表尚未初始化".to_string())?;
    Ok(list_url_from_state(state))
}

pub fn list_url_for(oid: i64, reply_type: i32, mode: i32) -> Result<String, String> {
    let guard = LIST_STORE.lock().unwrap_or_else(|error| error.into_inner());
    let store = guard.as_ref().ok_or_else(|| "评论列表尚未初始化".to_string())?;
    let key = list_key(oid, reply_type, mode);
    let state = store.states.get(&key).ok_or_else(|| "评论列表尚未初始化".to_string())?;
    Ok(list_url_from_state(state))
}

fn ingest_list_into(state: &mut ListState, body: &str) -> Result<String, String> {
    let page = parse_main(body, state.upper_mid, state.comments.len(), state.mode)?;
    if state.upper_mid <= 0 && page.upper_mid > 0 {
        state.upper_mid = page.upper_mid;
    }
    let mut seen: std::collections::HashSet<i64> = state.comments.iter().map(|comment| comment.rpid).collect();
    for comment in page.comments {
        if comment.rpid == 0 || !seen.insert(comment.rpid) { continue; }
        state.comments.push(comment);
    }
    state.total = page.total.max(state.comments.len() as i64);
    state.mode = page.mode;
    state.next = page.next;
    state.offset = page.offset;
    state.is_end = page.is_end;
    state.limited = page.limited && state.total > state.comments.len() as i64;
    Ok(state.snapshot())
}

pub fn ingest_list(body: &str) -> Result<String, String> {
    let mut guard = LIST_STORE.lock().unwrap_or_else(|error| error.into_inner());
    let store = guard.as_mut().ok_or_else(|| "评论列表尚未初始化".to_string())?;
    let key = store.active.ok_or_else(|| "评论列表尚未初始化".to_string())?;
    let state = store.states.get_mut(&key).ok_or_else(|| "评论列表尚未初始化".to_string())?;
    ingest_list_into(state, body)
}

pub fn ingest_list_for(oid: i64, reply_type: i32, mode: i32, body: &str) -> Result<String, String> {
    let mut guard = LIST_STORE.lock().unwrap_or_else(|error| error.into_inner());
    let store = guard.as_mut().ok_or_else(|| "评论列表尚未初始化".to_string())?;
    let key = list_key(oid, reply_type, mode);
    let state = store.states.get_mut(&key).ok_or_else(|| "评论列表尚未初始化".to_string())?;
    ingest_list_into(state, body)
}

pub fn list_snapshot() -> String {
    let guard = LIST_STORE.lock().unwrap_or_else(|error| error.into_inner());
    guard.as_ref()
        .and_then(|store| store.active.and_then(|key| store.states.get(&key)))
        .map(ListState::snapshot)
        .unwrap_or_else(|| "null".to_string())
}

pub fn list_snapshot_for(oid: i64, reply_type: i32, mode: i32) -> String {
    let key = list_key(oid, reply_type, mode);
    let guard = LIST_STORE.lock().unwrap_or_else(|error| error.into_inner());
    guard.as_ref()
        .and_then(|store| store.states.get(&key))
        .map(ListState::snapshot)
        .unwrap_or_else(|| "null".to_string())
}

pub fn reset_replies_with_type(oid: i64, reply_type: i32, root_rpid: i64, upper_mid: i64, mode: i32) -> String {
    let key = reply_key(oid, reply_type, root_rpid, mode);
    let state = ReplyState {
        oid,
        reply_type: key.1,
        root_rpid,
        upper_mid,
        mode: key.3,
        page: 1,
        ..ReplyState::default()
    };
    let snapshot = state.snapshot();
    let mut guard = REPLY_STORE.lock().unwrap_or_else(|error| error.into_inner());
    let store = guard.get_or_insert_with(ReplyStore::default);
    store.states.insert(key, state);
    store.touch(key);
    store.active = Some(key);
    snapshot
}

pub fn reset_replies(oid: i64, root_rpid: i64, upper_mid: i64, mode: i32) -> String {
    reset_replies_with_type(oid, 1, root_rpid, upper_mid, mode)
}

fn reply_url_from_state(state: &ReplyState) -> String {
    if state.is_end || state.oid <= 0 || state.root_rpid <= 0 {
        return String::new();
    }
    replies_url_with_type(state.oid, state.reply_type, state.root_rpid, state.page, state.mode)
}

pub fn replies_url_for_state() -> Result<String, String> {
    let guard = REPLY_STORE.lock().unwrap_or_else(|error| error.into_inner());
    let store = guard.as_ref().ok_or_else(|| "回复列表尚未初始化".to_string())?;
    let key = store.active.ok_or_else(|| "回复列表尚未初始化".to_string())?;
    let state = store.states.get(&key).ok_or_else(|| "回复列表尚未初始化".to_string())?;
    Ok(reply_url_from_state(state))
}

pub fn replies_url_for(oid: i64, reply_type: i32, root_rpid: i64, mode: i32) -> Result<String, String> {
    let guard = REPLY_STORE.lock().unwrap_or_else(|error| error.into_inner());
    let store = guard.as_ref().ok_or_else(|| "回复列表尚未初始化".to_string())?;
    let key = reply_key(oid, reply_type, root_rpid, mode);
    let state = store.states.get(&key).ok_or_else(|| "回复列表尚未初始化".to_string())?;
    Ok(reply_url_from_state(state))
}

fn ingest_replies_into(state: &mut ReplyState, body: &str) -> Result<String, String> {
    let page = parse_replies(body, state.upper_mid)?;
    if state.upper_mid <= 0 && page.upper_mid > 0 {
        state.upper_mid = page.upper_mid;
    }
    if state.root.is_none() {
        state.root = page.root;
    }
    let mut seen: std::collections::HashSet<i64> = state.replies.iter().map(|comment| comment.rpid).collect();
    for comment in page.replies {
        if comment.rpid == 0 || !seen.insert(comment.rpid) { continue; }
        state.replies.push(comment);
    }
    resolve_missing_reply_to_mids(&mut state.replies, state.root.as_ref());
    state.total = page.total.max(state.replies.len() as i64);
    state.page = page.page + 1;
    state.is_end = page.is_end;
    Ok(state.snapshot())
}

pub fn ingest_replies(body: &str) -> Result<String, String> {
    let mut guard = REPLY_STORE.lock().unwrap_or_else(|error| error.into_inner());
    let store = guard.as_mut().ok_or_else(|| "回复列表尚未初始化".to_string())?;
    let key = store.active.ok_or_else(|| "回复列表尚未初始化".to_string())?;
    let state = store.states.get_mut(&key).ok_or_else(|| "回复列表尚未初始化".to_string())?;
    ingest_replies_into(state, body)
}

pub fn ingest_replies_for(
    oid: i64,
    reply_type: i32,
    root_rpid: i64,
    mode: i32,
    body: &str,
) -> Result<String, String> {
    let mut guard = REPLY_STORE.lock().unwrap_or_else(|error| error.into_inner());
    let store = guard.as_mut().ok_or_else(|| "回复列表尚未初始化".to_string())?;
    let key = reply_key(oid, reply_type, root_rpid, mode);
    let state = store.states.get_mut(&key).ok_or_else(|| "回复列表尚未初始化".to_string())?;
    ingest_replies_into(state, body)
}

pub fn replies_snapshot() -> String {
    let guard = REPLY_STORE.lock().unwrap_or_else(|error| error.into_inner());
    guard.as_ref()
        .and_then(|store| store.active.and_then(|key| store.states.get(&key)))
        .map(ReplyState::snapshot)
        .unwrap_or_else(|| "null".to_string())
}

pub fn replies_snapshot_for(oid: i64, reply_type: i32, root_rpid: i64, mode: i32) -> String {
    let key = reply_key(oid, reply_type, root_rpid, mode);
    let guard = REPLY_STORE.lock().unwrap_or_else(|error| error.into_inner());
    guard.as_ref()
        .and_then(|store| store.states.get(&key))
        .map(ReplyState::snapshot)
        .unwrap_or_else(|| "null".to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_main_page_with_top_preview_and_emoji() {
        let body = r#"{"code":0,"data":{"cursor":{"is_end":false,"next":2,"all_count":42,"mode":3,"pagination_reply":{"next_offset":"CAEa"}},"top_replies":[{"rpid":9,"oid":7,"mid":1,"like":5,"rcount":0,"ctime":100,"content":{"message":"置顶"},"member":{"mid":"1","uname":"UP","avatar":"//i0.hdslb.com/a.jpg"},"reply_control":{"is_up_top":true}}],"replies":[{"rpid":10,"oid":7,"mid":2,"like":8,"rcount":3,"ctime":200,"content":{"message":"主评论 [doge]","emote":{"[doge]":{"url":"https://i0.hdslb.com/doge.png","meta":{"size":1}}}},"member":{"mid":"2","uname":"用户","avatar":"https://i0.hdslb.com/u.jpg","level_info":{"current_level":5}},"reply_control":{"time_desc":"4小时前发布"},"replies":[{"rpid":11,"oid":7,"root":10,"parent":10,"mid":3,"like":2,"content":{"message":"第一条回复"},"member":{"mid":"3","uname":"回复者","avatar":""}}]}]}}"#;
        let page = parse_main(body, 2, 0, MODE_HOT).unwrap();
        assert_eq!(page.total, 42);
        assert_eq!(page.comments.len(), 2);
        assert!(page.comments[0].is_top);
        assert!(page.comments[1].is_up);
        assert_eq!(page.comments[1].time_text, "4小时前");
        assert_eq!(page.comments[1].replies.len(), 1);
        assert_eq!(page.comments[1].emojis[0].text, "[doge]");
        assert_eq!(page.next, 2);
        assert_eq!(page.offset, "CAEa");
        assert!(!page.is_end);
        assert!(!page.limited);
    }

    #[test]
    fn marks_limited_when_endpoint_returns_only_hot_preview() {
        let body = r#"{"code":0,"data":{"cursor":{"is_end":true,"all_count":896,"mode":3},"replies":[{"rpid":1,"oid":2,"mid":3,"content":{"message":"only"},"member":{"uname":"a"}}]}}"#;
        let page = parse_main(body, 0, 0, MODE_HOT).unwrap();
        assert!(page.is_end);
        assert!(page.limited);
        assert_eq!(page.total, 896);
    }

    #[test]
    fn parses_reply_page_and_root() {
        let body = r#"{"code":0,"data":{"page":{"num":1,"size":20,"count":2},"root":{"rpid":10,"oid":7,"mid":2,"content":{"message":"根评论"},"member":{"uname":"楼主","avatar":""}},"replies":[{"rpid":11,"oid":7,"root":10,"parent":10,"like":1,"content":{"message":"回复一"},"member":{"uname":"甲"}},{"rpid":12,"oid":7,"root":10,"parent":11,"like":0,"content":{"message":"回复二"},"member":{"uname":"乙"}}]}}"#;
        let page = parse_replies(body, 2).unwrap();
        assert_eq!(page.total, 2);
        assert_eq!(page.root.unwrap().message, "根评论");
        assert_eq!(page.replies.len(), 2);
        assert!(page.is_end);
    }

    #[test]
    fn short_guest_reply_page_is_not_assumed_to_be_the_end() {
        let body = r#"{"code":0,"data":{"page":{"num":1,"size":20,"count":25},"replies":[{"rpid":11,"oid":7,"root":10,"content":{"message":"回复一"},"member":{"uname":"甲"}}]}}"#;
        let page = parse_replies(body, 0).unwrap();
        assert_eq!(page.total, 25);
        assert!(!page.is_end);
    }

    #[test]
    fn encodes_pagination_offset() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        crate::state::clear_visitor();
        let url = main_url(7, MODE_LATEST, 2, "a+b/c=");
        assert!(url.contains("mode=2"));
        assert!(url.contains("pagination_str=%7B%22offset%22%3A%22a%2Bb%2Fc%3D%22%7D"));
        let first = main_url(7, MODE_HOT, 0, "");
        assert!(first.contains("pagination_str=%7B%22offset%22%3A%22%22%7D"));
    }

    #[test]
    fn state_rejects_pages_after_end() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        reset_list(7, MODE_HOT, 1);
        let first = r#"{"code":0,"data":{"cursor":{"is_end":true,"all_count":1,"mode":3},"replies":[{"rpid":1,"oid":7,"mid":2,"content":{"message":"one"},"member":{"uname":"a"}}]}}"#;
        let snapshot = ingest_list(first).unwrap();
        assert!(snapshot.contains("\"is_end\":true"));
        assert_eq!(list_url().unwrap(), "");
        assert!(ingest_list(first).is_ok());
        assert!(list_snapshot().contains("\"comments\":[{\"rpid\":1"));
    }

    #[test]
    fn extracts_upper_mid_from_payload_for_root_and_subreplies() {
        let body = r#"{"code":0,"data":{"upper":{"mid":999},"cursor":{"is_end":true,"all_count":1,"mode":3},"replies":[{"rpid":10,"oid":7,"mid":888,"content":{"message":"问题 <3 [doge]","emote":{"[doge]":{"gif_url":"//i0.hdslb.com/d.gif","meta":{"size":1}}}},"member":{"mid":"888","uname":"路人"},"replies":[{"rpid":11,"oid":7,"root":10,"parent":10,"mid":999,"content":{"message":"回复 @路人 :我来解答"},"member":{"mid":"999","uname":"UP本人"}}]}]}}"#;
        let page = parse_main(body, 0, 0, MODE_HOT).unwrap();
        assert_eq!(page.comments.len(), 1);
        assert!(!page.comments[0].is_up);
        assert_eq!(page.comments[0].message, "问题 <3 [doge]");
        assert_eq!(page.comments[0].emojis[0].url, "https://i0.hdslb.com/d.gif");
        assert_eq!(page.comments[0].replies.len(), 1);
        assert!(page.comments[0].replies[0].is_up);
        assert_eq!(page.comments[0].replies[0].reply_to_name, "路人");
        assert_eq!(page.comments[0].replies[0].reply_body, "我来解答");
    }

    #[test]
    fn parses_pictures_and_image_only_comments() {
        let body = r#"{"code":0,"data":{"cursor":{"is_end":true,"all_count":1,"mode":3},"replies":[{"rpid":20,"oid":7,"mid":5,"content":{"message":"","pictures":[{"img_src":"http://i0.hdslb.com/bfs/new_dyn/a.jpg","img_width":1920,"img_height":1080},{"img_src":"//i0.hdslb.com/bfs/new_dyn/b.png","img_width":800,"img_height":600}]},"member":{"mid":"5","uname":"图图"}}]}}"#;
        let page = parse_main(body, 0, 0, MODE_HOT).unwrap();
        assert_eq!(page.comments.len(), 1);
        assert_eq!(page.comments[0].pictures.len(), 2);
        assert_eq!(page.comments[0].pictures[0].url, "https://i0.hdslb.com/bfs/new_dyn/a.jpg");
        assert_eq!(page.comments[0].pictures[0].width, 1920);
        assert_eq!(page.comments[0].pictures[1].url, "https://i0.hdslb.com/bfs/new_dyn/b.png");
    }

    #[test]
    fn parses_reply_target_with_colon_in_username_and_type_urls() {
        let body = r#"{"code":0,"data":{"page":{"num":1,"size":20,"count":1},"upper":{"mid":77},"replies":[{"rpid":30,"oid":9,"root":10,"parent":29,"content":{"message":"回复 @A : B :同意 [tv_doge]","at_name_to_mid":{"A : B":12345},"emote":{"[tv_doge]":{"url":"https://i0.hdslb.com/tv.png","meta":{"size":1}}}},"member":{"mid":"77","uname":"UP主"}}]}}"#;
        let page = parse_replies(body, 0).unwrap();
        assert_eq!(page.replies.len(), 1);
        let r = &page.replies[0];
        assert!(r.is_up);
        assert_eq!(r.reply_to_name, "A : B");
        assert_eq!(r.reply_to_mid, 12345);
        assert_eq!(r.reply_body, "同意 [tv_doge]");

        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        crate::state::clear_visitor();
        reset_list_with_type(999, 17, MODE_HOT, 77);
        assert!(list_url().unwrap().contains("type=17&oid=999"));
        reset_replies_with_type(999, 11, 10, 77, MODE_LATEST);
        assert!(replies_url_for_state().unwrap().contains("type=11&oid=999&root=10"));
        assert!(replies_page_url_with_type(999, 12, 10, 1).contains("type=12&oid=999&root=10"));
    }

    #[test]
    fn parses_reply_control_location_and_preserves_up_to_three_previews() {
        let body = r#"{"code":0,"data":{"cursor":{"is_end":true,"all_count":1,"mode":3},"replies":[{"rpid":40,"oid":7,"mid":10,"rcount":14,"ctime":1700000000,"content":{"message":"有IP和3条预览"},"member":{"mid":"10","uname":"作者"},"reply_control":{"location":"IP属地：广东","time_desc":"2小时前发布"},"replies":[{"rpid":41,"oid":7,"root":40,"parent":40,"mid":11,"ctime":1700000001,"content":{"message":"一"},"member":{"mid":"11","uname":"甲"},"reply_control":{"location":"IP属地：上海"}},{"rpid":42,"oid":7,"root":40,"parent":40,"mid":12,"ctime":1700000002,"content":{"message":"二"},"member":{"mid":"12","uname":"乙"}},{"rpid":43,"oid":7,"root":40,"parent":40,"mid":13,"ctime":1700000003,"content":{"message":"三"},"member":{"mid":"13","uname":"丙"}}]}]}}"#;
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        reset_list(7, MODE_HOT, 0);
        let snap = ingest_list(body).unwrap();
        assert!(snap.contains("\"location\":\"IP属地：广东\""));
        assert!(snap.contains("\"location\":\"IP属地：上海\""));
        assert!(snap.contains("\"rpid\":41"));
        assert!(snap.contains("\"rpid\":42"));
        assert!(snap.contains("\"rpid\":43"));
    }

    #[test]
    fn explicit_zero_rcount_with_stale_count_and_empty_reply_page_resolve_to_zero() {
        let main_body = r#"{"code":0,"data":{"cursor":{"is_end":true,"all_count":2,"mode":3},"replies":[{"rpid":50,"oid":7,"mid":1,"rcount":0,"count":2,"content":{"message":"已删除子回复"},"member":{"mid":"1","uname":"甲"},"replies":null},{"rpid":51,"oid":7,"mid":2,"count":4,"content":{"message":"缺少rcount回退count"},"member":{"mid":"2","uname":"乙"}}]}}"#;
        let main_page = parse_main(main_body, 0, 0, MODE_HOT).unwrap();
        assert_eq!(main_page.comments[0].reply_count, 0);
        assert_eq!(main_page.comments[1].reply_count, 4);

        let reply_body = r#"{"code":0,"data":{"page":{"num":1,"size":20,"count":2},"root":{"rpid":50,"oid":7,"mid":1,"rcount":0,"count":2,"content":{"message":"已删除子回复"},"member":{"mid":"1","uname":"甲"}},"replies":null}}"#;
        let reply_page = parse_replies(reply_body, 0).unwrap();
        assert_eq!(reply_page.total, 0);
        assert!(reply_page.is_end);
        assert!(reply_page.replies.is_empty());
        assert_eq!(reply_page.root.unwrap().reply_count, 0);
    }

    #[test]
    fn parses_and_serializes_member_level_and_senior_status() {
        let body = r#"{"code":0,"data":{"cursor":{"is_end":true,"all_count":2,"mode":3},"replies":[{"rpid":60,"oid":7,"mid":1,"rcount":1,"content":{"message":"硬核会员"},"member":{"mid":"1","uname":"大佬","is_senior_member":1,"level_info":{"current_level":6}},"replies":[{"rpid":61,"oid":7,"root":60,"parent":60,"mid":2,"content":{"message":"萌新"},"member":{"mid":"2","uname":"萌新","is_senior_member":0,"level_info":{"current_level":0}}}]},{"rpid":62,"oid":7,"mid":3,"content":{"message":"无等级字段"},"member":{"mid":"3","uname":"匿名"}}]}}"#;
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        reset_list(7, MODE_HOT, 0);
        let snap = ingest_list(body).unwrap();
        let page = parse_main(body, 0, 0, MODE_HOT).unwrap();
        assert_eq!(page.comments[0].level, 6);
        assert!(page.comments[0].is_senior);
        assert_eq!(page.comments[0].replies[0].level, 0);
        assert!(!page.comments[0].replies[0].is_senior);
        assert_eq!(page.comments[1].level, -1);
        assert!(!page.comments[1].is_senior);
        assert!(snap.contains("\"level\":6,\"is_senior\":true"));
        assert!(snap.contains("\"level\":0,\"is_senior\":false"));
        assert!(snap.contains("\"level\":-1,\"is_senior\":false"));
    }

    #[test]
    fn parses_action_hated_and_emote_panel() {
        let doc = r#"{
            "code": 0,
            "data": {
                "cursor": { "all_count": 2, "is_end": true, "mode": 3 },
                "replies": [
                    {
                        "rpid": 201,
                        "oid": 99,
                        "root": 0,
                        "parent": 0,
                        "ctime": 1700000000,
                        "like": 5,
                        "action": 2,
                        "rcount": 0,
                        "member": { "mid": "10", "uname": "A" },
                        "content": { "message": "踩测试" }
                    },
                    {
                        "rpid": 202,
                        "oid": 99,
                        "root": 0,
                        "parent": 0,
                        "ctime": 1700000001,
                        "like": 6,
                        "action": 1,
                        "rcount": 0,
                        "member": { "mid": "11", "uname": "B" },
                        "content": { "message": "赞测试" }
                    }
                ]
            }
        }"#;
        let _ = reset_list(99, 3, 0);
        let out = ingest_list(doc).unwrap();
        assert!(out.contains("\"rpid\":201") && out.contains("\"liked\":false,\"hated\":true"));
        assert!(out.contains("\"rpid\":202") && out.contains("\"liked\":true,\"hated\":false"));

        assert_eq!(
            emote_panel_url(),
            "https://api.bilibili.com/x/emote/user/panel/web?business=reply"
        );
        assert_eq!(
            emote_default_packages_url(),
            "https://api.bilibili.com/x/emote/package?business=reply&ids=1,2,4"
        );

        let panel = r#"{
            "code": 0,
            "data": {
                "packages": [
                    {
                        "id": 999,
                        "text": "空包",
                        "url": "http://i0.hdslb.com/empty.png",
                        "type": 1,
                        "emote": []
                    },
                    {
                        "id": 1,
                        "text": "小黄脸",
                        "url": "//i0.hdslb.com/bfs/emote/pkg.png",
                        "type": 1,
                        "emote": [
                            { "text": "[doge]", "url": "http://i0.hdslb.com/doge.png", "meta": { "size": 1 } },
                            { "text": "", "url": "http://i0.hdslb.com/bad.png" },
                            { "text": "[big]", "url": "//i0.hdslb.com/big.png", "meta": { "size": 5 } }
                        ]
                    },
                    {
                        "id": 4,
                        "text": "颜文字",
                        "url": "",
                        "type": 4,
                        "emote": [
                            { "text": "<(￣︶￣)>", "url": "" }
                        ]
                    }
                ]
            }
        }"#;
        let parsed = parse_emote_panel(panel).unwrap();
        assert!(!parsed.contains("\"id\":999"));
        assert!(!parsed.contains("bad.png"));
        assert!(parsed.contains("\"url\":\"https://i0.hdslb.com/bfs/emote/pkg.png\""));
        assert!(parsed.contains("\"text\":\"[doge]\",\"url\":\"https://i0.hdslb.com/doge.png\",\"size\":1,\"is_text\":false"));
        assert!(parsed.contains("\"text\":\"[big]\",\"url\":\"https://i0.hdslb.com/big.png\",\"size\":2,\"is_text\":false"));
        assert!(parsed.contains("\"text\":\"<(￣︶￣)>\",\"url\":\"\",\"size\":1,\"is_text\":true"));
    }

    #[test]
    fn parses_vip_fields_sub_reply_entry_and_up_to_three_previews() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        let doc = r##"{
            "code": 0,
            "data": {
                "cursor": { "all_count": 1, "is_end": true, "mode": 3 },
                "replies": [
                    {
                        "rpid": 301,
                        "oid": 99,
                        "root": 0,
                        "parent": 0,
                        "ctime": 1700000010,
                        "like": 0,
                        "action": 0,
                        "rcount": 5,
                        "member": {
                            "mid": "21",
                            "uname": "VipUser",
                            "level_info": { "current_level": 6 },
                            "is_senior_member": 1,
                            "vip": {
                                "vipType": 2,
                                "vipStatus": 1,
                                "avatar_subscript": 1,
                                "nickname_color": "#FB7299"
                            }
                        },
                        "content": { "message": "主评" },
                        "reply_control": { "sub_reply_entry_text": "共5条回复" },
                        "replies": [
                            { "rpid": 302, "oid": 99, "root": 301, "parent": 301, "ctime": 1700000011, "like": 1, "member": { "mid": "22", "uname": "R1" }, "content": { "message": "one" } },
                            { "rpid": 303, "oid": 99, "root": 301, "parent": 301, "ctime": 1700000012, "like": 0, "member": { "mid": "23", "uname": "R2" }, "content": { "message": "two" } },
                            { "rpid": 304, "oid": 99, "root": 301, "parent": 301, "ctime": 1700000013, "like": 0, "member": { "mid": "24", "uname": "R3" }, "content": { "message": "three" } }
                        ]
                    }
                ]
            }
        }"##;
        let _ = reset_list(99, 3, 0);
        let out = ingest_list(doc).unwrap();
        assert!(out.contains("\"vip_type\":2"));
        assert!(out.contains("\"is_vip\":true"));
        assert!(out.contains("\"vip_pink_name\":true"));
        assert!(out.contains("\"sub_reply_entry_text\":\"共5条回复\""));
        assert!(out.contains("\"rpid\":302") && out.contains("\"rpid\":303") && out.contains("\"rpid\":304"));
    }

    #[test]
    fn parses_jump_urls_and_keeps_backward_compat_when_absent() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        let doc = r##"{
            "code": 0,
            "data": {
                "cursor": { "all_count": 2, "is_end": true, "mode": 3 },
                "replies": [
                    {
                        "rpid": 401,
                        "oid": 99,
                        "root": 0,
                        "parent": 0,
                        "ctime": 1700000100,
                        "like": 3,
                        "rcount": 0,
                        "member": { "mid": "31", "uname": "Linker" },
                        "content": {
                            "message": "看这个 https://www.bilibili.com/video/BV1xx411c7mD 和 BV1ab411c7mD",
                            "jump_url": {
                                "https://www.bilibili.com/video/BV1xx411c7mD": {
                                    "title": "好听的音乐分享",
                                    "pc_url": "http://www.bilibili.com/video/BV1xx411c7mD",
                                    "prefix_icon": "//i0.hdslb.com/bfs/activity-plat/play.png",
                                    "type": 2
                                },
                                "BV1ab411c7mD": {
                                    "title": "第二个视频标题",
                                    "app_url": "bilibili://video/BV1ab411c7mD",
                                    "jump_type": 5
                                }
                            }
                        }
                    },
                    {
                        "rpid": 402,
                        "oid": 99,
                        "root": 0,
                        "parent": 0,
                        "ctime": 1700000101,
                        "like": 0,
                        "rcount": 0,
                        "member": { "mid": "32", "uname": "Plain" },
                        "content": { "message": "无链接普通评论" }
                    }
                ]
            }
        }"##;
        let _ = reset_list(99, 3, 0);
        let out = ingest_list(doc).unwrap();
        assert!(out.contains("\"key\":\"https://www.bilibili.com/video/BV1xx411c7mD\",\"title\":\"好听的音乐分享\",\"url\":\"https://www.bilibili.com/video/BV1xx411c7mD\",\"icon\":\"https://i0.hdslb.com/bfs/activity-plat/play.png\",\"type\":2,\"is_search\":false"));
        assert!(out.contains("\"key\":\"BV1ab411c7mD\",\"title\":\"第二个视频标题\",\"url\":\"bilibili://video/BV1ab411c7mD\",\"icon\":\"\",\"type\":5,\"is_search\":false"));
        assert!(out.contains("\"jump_urls\":[]"));
    }

    #[test]
    fn parses_search_word_jump_url_with_extra_flag_and_synthesizes_url() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        let doc = r##"{
            "code": 0,
            "data": {
                "cursor": { "all_count": 1, "is_end": true, "mode": 3 },
                "replies": [
                    {
                        "rpid": 501,
                        "oid": 99,
                        "root": 0,
                        "parent": 0,
                        "ctime": 1700000200,
                        "like": 10,
                        "rcount": 0,
                        "member": { "mid": "41", "uname": "Searcher" },
                        "content": {
                            "message": "搜一下 鬼畜全明星 还有 B站热梗 和 蓝字视频",
                            "jump_url": {
                                "鬼畜全明星": {
                                    "title": "鬼畜全明星",
                                    "prefix_icon": "//i0.hdslb.com/bfs/activity-plat/search.png",
                                    "extra": { "is_word_search": 1 }
                                },
                                "B站热梗": {
                                    "title": "",
                                    "is_word_search": true,
                                    "app_url_schema": ""
                                },
                                "appSchemaSearch": {
                                    "title": "端内搜",
                                    "app_url_schema": "bilibili://search?keyword=%E7%AB%AF%E5%86%85%E6%90%9C"
                                },
                                "蓝字视频": {
                                    "title": "普通视频",
                                    "pc_url": "https://www.bilibili.com/video/BV1xx411c7mD"
                                }
                            }
                        }
                    }
                ]
            }
        }"##;
        let page = parse_main(doc, 0, 0, MODE_HOT).unwrap();
        let jumps = &page.comments[0].jump_urls;
        assert_eq!(jumps.len(), 4);
        assert!(jumps[0].is_search);
        assert_eq!(
            jumps[0].url,
            format!("https://search.bilibili.com/all?keyword={}", wbi::percent_encode("鬼畜全明星"))
        );
        assert!(jumps[1].is_search);
        assert_eq!(
            jumps[1].url,
            format!("https://search.bilibili.com/all?keyword={}", wbi::percent_encode("B站热梗"))
        );
        assert!(jumps[2].is_search);
        assert_eq!(jumps[2].url, "bilibili://search?keyword=%E7%AB%AF%E5%86%85%E6%90%9C");
        assert!(!jumps[3].is_search);

        let _ = reset_list(99, MODE_HOT, 0);
        let snap = ingest_list(doc).unwrap();
        assert!(snap.contains("\"key\":\"鬼畜全明星\""));
        assert!(snap.contains("\"is_search\":true"));
        assert!(snap.contains("\"is_search\":false"));
    }

    #[test]
    fn resolves_missing_reply_to_mid_from_parent_and_siblings() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        let main_doc = r##"{
            "code": 0,
            "data": {
                "cursor": { "all_count": 1, "is_end": true, "mode": 3 },
                "replies": [
                    {
                        "rpid": 600,
                        "oid": 99,
                        "root": 0,
                        "parent": 0,
                        "mid": 1001,
                        "content": { "message": "主楼评论" },
                        "member": { "mid": "1001", "uname": "RootOwner" },
                        "replies": [
                            {
                                "rpid": 601,
                                "oid": 99,
                                "root": 600,
                                "parent": 600,
                                "mid": 1002,
                                "content": {
                                    "message": "回复 @RootOwner : 顶楼主",
                                    "at_name_to_mid": { " rootowner ": 0 }
                                },
                                "member": { "mid": "1002", "uname": "Alice" }
                            },
                            {
                                "rpid": 602,
                                "oid": 99,
                                "root": 600,
                                "parent": 601,
                                "mid": 1003,
                                "content": { "message": "回复 @未知旧名 : 按parent找Alice" },
                                "member": { "mid": "1003", "uname": "Bob" }
                            },
                            {
                                "rpid": 603,
                                "oid": 99,
                                "root": 600,
                                "parent": 9999,
                                "mid": 1004,
                                "content": {
                                    "message": "回复 @bob : 按兄弟uname大小写忽略找Bob",
                                    "at_name_to_mid": { "  BOB  ": 1003 }
                                },
                                "member": { "mid": "1004", "uname": "Carol" }
                            }
                        ]
                    }
                ]
            }
        }"##;
        let main_page = parse_main(main_doc, 0, 0, MODE_HOT).unwrap();
        let previews = &main_page.comments[0].replies;
        assert_eq!(previews.len(), 3);
        assert_eq!(previews[0].reply_to_mid, 1001);
        assert_eq!(previews[1].reply_to_mid, 1002);
        assert_eq!(previews[2].reply_to_mid, 1003);

        let reply_p1 = r##"{
            "code": 0,
            "data": {
                "page": { "num": 1, "size": 2, "count": 4 },
                "root": {
                    "rpid": 700,
                    "oid": 99,
                    "mid": 2001,
                    "content": { "message": "楼层主评论" },
                    "member": { "mid": "2001", "uname": "FloorRoot" }
                },
                "replies": [
                    {
                        "rpid": 701,
                        "oid": 99,
                        "root": 700,
                        "parent": 700,
                        "mid": 2002,
                        "content": { "message": "回复 @FloorRoot : 第一页" },
                        "member": { "mid": "2002", "uname": "SiblingOne" }
                    },
                    {
                        "rpid": 702,
                        "oid": 99,
                        "root": 700,
                        "parent": 8888,
                        "mid": 2003,
                        "content": { "message": "回复 @siblingone : 同页按uname大小写找" },
                        "member": { "mid": "2003", "uname": "SiblingTwo" }
                    }
                ]
            }
        }"##;
        let parsed_p1 = parse_replies(reply_p1, 0).unwrap();
        assert_eq!(parsed_p1.replies[0].reply_to_mid, 2001);
        assert_eq!(parsed_p1.replies[1].reply_to_mid, 2002);

        reset_replies(99, 700, 0, MODE_HOT);
        let _ = ingest_replies(reply_p1).unwrap();
        let reply_p2 = r##"{
            "code": 0,
            "data": {
                "page": { "num": 2, "size": 2, "count": 4 },
                "replies": [
                    {
                        "rpid": 703,
                        "oid": 99,
                        "root": 700,
                        "parent": 701,
                        "mid": 2004,
                        "content": { "message": "回复 @改名后 : 跨页按parent rpid找" },
                        "member": { "mid": "2004", "uname": "SiblingThree" }
                    },
                    {
                        "rpid": 704,
                        "oid": 99,
                        "root": 700,
                        "parent": 9999,
                        "mid": 2005,
                        "content": { "message": "回复 @FLOORROOT : 跨页无root字段找state.root" },
                        "member": { "mid": "2005", "uname": "SiblingFour" }
                    }
                ]
            }
        }"##;
        let snap_p2 = ingest_replies(reply_p2).unwrap();
        assert!(snap_p2.contains("\"rpid\":703"));
        assert!(snap_p2.contains("\"reply_to_name\":\"改名后\",\"reply_to_mid\":2002"));
        assert!(snap_p2.contains("\"reply_to_name\":\"FLOORROOT\",\"reply_to_mid\":2001"));
    }

    #[test]
    fn keyed_comment_and_reply_states_do_not_cross_corrupt() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        crate::state::clear_visitor();
        reset_list_with_type(1001, 1, MODE_HOT, 10);
        let p1_a = r#"{"code":0,"data":{"cursor":{"is_end":false,"next":2,"all_count":20,"mode":3},"replies":[{"rpid":8001,"oid":1001,"mid":10,"content":{"message":"Video A page 1"},"member":{"mid":"10","uname":"OwnerA"}}]}}"#;
        ingest_list_for(1001, 1, MODE_HOT, p1_a).unwrap();

        // Open Video B while Video A stays mounted: must not clobber oid 1001's pagination cursor.
        reset_list_with_type(2002, 1, MODE_HOT, 20);
        let p1_b = r#"{"code":0,"data":{"cursor":{"is_end":true,"next":0,"all_count":1,"mode":3},"replies":[{"rpid":9001,"oid":2002,"mid":20,"content":{"message":"Video B only"},"member":{"mid":"20","uname":"OwnerB"}}]}}"#;
        let snap_b = ingest_list_for(2002, 1, MODE_HOT, p1_b).unwrap();
        assert!(snap_b.contains("\"rpid\":9001"));
        assert!(!snap_b.contains("\"rpid\":8001"));

        let next_a = list_url_for(1001, 1, MODE_HOT).unwrap();
        assert!(next_a.contains("oid=1001") && next_a.contains("next=2"));
        assert_eq!(list_url_for(2002, 1, MODE_HOT).unwrap(), "");
        let snap_a = list_snapshot_for(1001, 1, MODE_HOT);
        assert!(snap_a.contains("\"rpid\":8001"));
        assert!(!snap_a.contains("\"rpid\":9001"));

        // Reply pagination isolation as well.
        reset_replies_with_type(1001, 1, 8001, 10, MODE_HOT);
        let r_a = r#"{"code":0,"data":{"page":{"num":1,"size":20,"count":25},"replies":[{"rpid":8101,"oid":1001,"root":8001,"mid":11,"content":{"message":"Reply A"},"member":{"uname":"RA"}}]}}"#;
        ingest_replies_for(1001, 1, 8001, MODE_HOT, r_a).unwrap();

        reset_replies_with_type(2002, 1, 9001, 20, MODE_HOT);
        let r_b = r#"{"code":0,"data":{"page":{"num":1,"size":20,"count":1},"replies":[{"rpid":9101,"oid":2002,"root":9001,"mid":21,"content":{"message":"Reply B"},"member":{"uname":"RB"}}]}}"#;
        ingest_replies_for(2002, 1, 9001, MODE_HOT, r_b).unwrap();

        assert!(replies_url_for(1001, 1, 8001, MODE_HOT).unwrap().contains("oid=1001"));
        assert!(replies_snapshot_for(1001, 1, 8001, MODE_HOT).contains("\"rpid\":8101"));
        assert!(!replies_snapshot_for(1001, 1, 8001, MODE_HOT).contains("\"rpid\":9101"));
    }

    #[test]
    fn parses_bare_ids_note_vote_card_label_and_fans_medal() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        let doc = r##"{
            "code": 0,
            "data": {
                "cursor": { "all_count": 1, "is_end": true, "mode": 3 },
                "replies": [
                    {
                        "rpid": 9901,
                        "oid": 99,
                        "mid": 55,
                        "ctime": 1700000500,
                        "like": 42,
                        "up_action": { "like": true, "reply": true },
                        "member": {
                            "mid": "55",
                            "uname": "FanUser",
                            "fans_detail": { "medal_name": "小电视", "level": 12 }
                        },
                        "reply_control": {
                            "card_label": [ { "text_content": "热评" } ]
                        },
                        "content": {
                            "message": "推荐看 BV1xx411c7mD 和 cv123456 还有 https://www.bilibili.com/video/BV1ab411c7mD",
                            "jump_url": {
                                "https://www.bilibili.com/video/BV1ab411c7mD": {
                                    "title": "已有标题的视频",
                                    "pc_url": "https://www.bilibili.com/video/BV1ab411c7mD"
                                }
                            },
                            "rich_text": {
                                "note": {
                                    "click_url": "https://www.bilibili.com/read/cv888777",
                                    "cvid": 888777
                                }
                            },
                            "vote": {
                                "title": "你喜欢哪个版本？",
                                "cnt": 1234
                            }
                        }
                    }
                ]
            }
        }"##;
        let _ = reset_list(99, MODE_HOT, 0);
        let snap = ingest_list(doc).unwrap();
        assert!(snap.contains("\"up_replied\":true"));
        assert!(snap.contains("\"note_cvid\":888777"));
        assert!(snap.contains("\"note_url\":\"https://www.bilibili.com/read/cv888777\""));
        assert!(snap.contains("\"vote_title\":\"你喜欢哪个版本？\",\"vote_count\":1234"));
        assert!(snap.contains("\"card_label\":\"热评\""));
        assert!(snap.contains("\"fans_medal_name\":\"小电视\",\"fans_medal_level\":12"));
        assert!(snap.contains("\"key\":\"BV1xx411c7mD\""));
        assert!(snap.contains("\"key\":\"cv123456\""));
        assert!(!snap.contains("\"key\":\"BV1ab411c7mD\""));
    }

    #[test]
    fn main_url_prefers_wbi_and_json_escapes_offset_when_keys_ready() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        crate::state::clear_visitor();
        crate::state::ingest_nav(
            r#"{"code":0,"data":{"isLogin":false,"wbi_img":{"img_url":"https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png","sub_url":"https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png"}}}"#,
        )
        .unwrap();
        let url = main_url_with_type(417948025, 11, MODE_LATEST, 2, "{\"cursor\":2}");
        assert!(url.starts_with("https://api.bilibili.com/x/v2/reply/wbi/main?"));
        assert!(url.contains("type=11"));
        assert!(url.contains("oid=417948025"));
        assert!(url.contains("mode=2"));
        assert!(url.contains("w_rid="));
        assert!(url.contains("wts="));
        assert!(!url.contains("&next="));
        assert!(url.contains("%5C%22cursor%5C%22%3A2"));
        crate::state::clear_visitor();
    }
}
