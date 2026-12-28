//! Personal content: followed dynamics, server watch history, watch later and
//! favourite folders. All pagination cursors and normalized render models live
//! here; UIKit only transports and draws.

use std::collections::{BTreeMap, HashSet};
use std::sync::Mutex;
use std::sync::OnceLock;

use crate::json::{self, quote, Json};
use crate::model::clean_text;
use crate::state;
use crate::wbi;

const API: &str = "https://api.bilibili.com";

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
        "服务暂时不可用，请稍后重试".to_string()
    } else {
        message.to_string()
    })
}

fn object<'a>(root: &'a Json, key: &str) -> Option<&'a Json> {
    root.get(key).filter(|node| matches!(node, Json::Obj(_)))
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

fn seconds(value: Option<&Json>) -> i64 {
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
                text.trim().parse::<i64>().unwrap_or(0)
            }
        }
        _ => 0,
    }
}

fn string_value(value: Option<&Json>) -> String {
    match value {
        Some(Json::Str(text)) => text.trim().to_string(),
        Some(Json::Num(raw)) => raw.clone(),
        _ => String::new(),
    }
}

fn parse_count_value(value: Option<&Json>) -> Option<i64> {
    match value? {
        Json::Num(raw) => raw
            .parse::<f64>()
            .ok()
            .filter(|number| number.is_finite() && *number >= 0.0)
            .map(|number| number.round() as i64),
        Json::Str(text) => {
            let clean = text.trim().replace(',', "");
            if clean.is_empty() || clean == "-" {
                return None;
            }
            if let Some(prefix) = clean.strip_suffix('亿') {
                prefix
                    .trim()
                    .parse::<f64>()
                    .ok()
                    .filter(|number| number.is_finite() && *number >= 0.0)
                    .map(|number| (number * 100_000_000.0).round() as i64)
            } else if let Some(prefix) = clean.strip_suffix('万') {
                prefix
                    .trim()
                    .parse::<f64>()
                    .ok()
                    .filter(|number| number.is_finite() && *number >= 0.0)
                    .map(|number| (number * 10_000.0).round() as i64)
            } else {
                clean
                    .parse::<f64>()
                    .ok()
                    .filter(|number| number.is_finite() && *number >= 0.0)
                    .map(|number| number.round() as i64)
            }
        }
        _ => None,
    }
}

#[derive(Clone, Default)]
struct VideoLite {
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
    published_at: i64,
    publish_time_text: String,
    badge_text: String,
    is_popular: bool,
}

impl VideoLite {
    fn from_node(node: &Json) -> Option<Self> {
        let history = node.get("history");
        let mut bvid = node.str_at("bvid").trim().to_string();
        if bvid.is_empty() {
            if let Some(history) = history {
                bvid = history.str_at("bvid").trim().to_string();
            }
        }
        if bvid.is_empty() {
            bvid = extract_bvid_from_url(node.str_at("jump_url"));
        }
        if bvid.is_empty() {
            bvid = extract_bvid_from_url(node.str_at("url"));
        }
        if bvid.is_empty() {
            bvid = extract_bvid_from_url(node.str_at("uri"));
        }
        if bvid.is_empty() {
            return None;
        }
        let mut aid = node.i64_at("aid");
        if aid == 0 {
            aid = node.i64_at("id");
        }
        if aid == 0 {
            aid = node.i64_at("id_str");
        }
        if aid == 0 {
            if let Some(history) = history {
                aid = history.i64_at("oid");
            }
        }
        let mut cid = node.i64_at("cid");
        if cid == 0 {
            if let Some(history) = history {
                cid = history.i64_at("cid");
            }
        }
        let owner = node.get("owner");
        let upper = node.get("upper");
        let author = {
            let direct = node.str_at("author");
            if !direct.is_empty() {
                direct.to_string()
            } else if let Some(owner) = owner {
                owner.str_at("name").to_string()
            } else if let Some(upper) = upper {
                upper.str_at("name").to_string()
            } else {
                node.str_at("author_name").to_string()
            }
        };
        let mut author_mid = node.i64_at("author_mid");
        if author_mid == 0 {
            if let Some(owner) = owner {
                author_mid = owner.i64_at("mid");
            } else if let Some(upper) = upper {
                author_mid = upper.i64_at("mid");
            } else {
                author_mid = node.i64_at("mid");
            }
        }
        let cover = {
            let direct = node.str_at("cover");
            if direct.is_empty() { node.str_at("pic") } else { direct }
        };
        let mut duration = seconds(node.get("duration"));
        if duration == 0 {
            if let Some(history) = history {
                duration = seconds(history.get("duration"));
            }
        }
        if duration == 0 {
            duration = seconds(node.get("duration_text"));
        }
        let stat = node.get("stat");
        let cnt = node.get("cnt_info");
        let play = stat
            .and_then(|s| parse_count_value(s.get("view")).or_else(|| parse_count_value(s.get("play"))))
            .or_else(|| parse_count_value(node.get("play")))
            .or_else(|| cnt.and_then(|c| parse_count_value(c.get("play"))))
            .unwrap_or(0)
            .max(0);
        let danmaku = stat
            .and_then(|s| parse_count_value(s.get("danmaku")))
            .or_else(|| cnt.and_then(|c| parse_count_value(c.get("danmaku"))))
            .or_else(|| parse_count_value(node.get("danmaku")))
            .or_else(|| parse_count_value(node.get("video_review")))
            .map(|value| value.max(0))
            .unwrap_or(-1);
        let published_at = node
            .i64_at("pubdate")
            .max(node.i64_at("pub_ts"))
            .max(node.i64_at("created"))
            .max(0);
        let publish_time_text = clean_text(node.str_at("pub_time"), true);
        let badge_text = clean_text(node.path_str(&["badge", "text"]), true);
        let is_popular = badge_text.contains("热门");
        let title = {
            let direct = clean_text(node.str_at("title"), true);
            if direct.is_empty() {
                clean_text(node.str_at("show_title"), true)
            } else {
                direct
            }
        };
        if title.is_empty() {
            return None;
        }
        Some(Self {
            bvid,
            aid,
            cid,
            title,
            author: clean_text(&author, true),
            author_mid,
            cover: https_url(&cover),
            duration,
            play,
            danmaku,
            published_at,
            publish_time_text,
            badge_text,
            is_popular,
        })
    }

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
        out.push_str(",\"published_at\":");
        out.push_str(&self.published_at.to_string());
        out.push_str(",\"publish_time_text\":");
        out.push_str(&quote(&self.publish_time_text));
        out.push_str(",\"badge_text\":");
        out.push_str(&quote(&self.badge_text));
        out.push_str(",\"is_popular\":");
        out.push_str(if self.is_popular { "true" } else { "false" });
        out.push('}');
    }
}

// ---------------------------------------------------------------------------
// Followed dynamics
// ---------------------------------------------------------------------------

#[derive(Clone, Default)]
struct DynamicEmoji {
    text: String,
    url: String,
    size: i64,
}

#[derive(Clone, Default)]
struct DynamicImage {
    url: String,
    width: i64,
    height: i64,
}

#[derive(Clone, Default)]
struct ArticleBlock {
    kind: String,
    text: String,
    bold: bool,
    align: String,
    images: Vec<DynamicImage>,
    video: Option<VideoLite>,
}

#[derive(Clone, Default)]
struct DynamicItem {
    id: String,
    kind: String,
    title: String,
    article_id: i64,
    comment_oid: i64,
    comment_type: i64,
    author: String,
    author_mid: i64,
    avatar: String,
    time: String,
    location: String,
    text: String,
    emojis: Vec<DynamicEmoji>,
    images: Vec<DynamicImage>,
    image_total: i64,
    blocks: Vec<ArticleBlock>,
    video: Option<VideoLite>,
    origin: Option<Box<DynamicItem>>,
    like: i64,
    comment: i64,
    forward: i64,
}

fn collect_emoji_from_node(node: &Json, out: &mut Vec<DynamicEmoji>, seen: &mut HashSet<String>) {
    let Some(emoji) = node.get("emoji") else {
        return;
    };
    let text = {
        let direct = emoji.str_at("text").trim();
        if !direct.is_empty() {
            direct
        } else {
            let t = node.str_at("text").trim();
            if !t.is_empty() { t } else { node.str_at("orig_text").trim() }
        }
    };
    if text.is_empty() || seen.contains(text) {
        return;
    }
    let raw_url = {
        let icon = emoji.str_at("icon_url");
        if !icon.is_empty() {
            icon
        } else {
            let direct = emoji.str_at("url");
            if !direct.is_empty() {
                direct
            } else {
                let gif = emoji.str_at("gif_url");
                if !gif.is_empty() { gif } else { emoji.str_at("webp_url") }
            }
        }
    };
    let url = https_url(raw_url);
    if url.is_empty() {
        return;
    }
    seen.insert(text.to_string());
    out.push(DynamicEmoji {
        text: text.to_string(),
        url,
        size: emoji.i64_at("size").max(1),
    });
}

fn collect_rich_text_emojis(nodes: Option<&[Json]>, out: &mut Vec<DynamicEmoji>, seen: &mut HashSet<String>) {
    let Some(list) = nodes else { return };
    for node in list {
        collect_emoji_from_node(node, out, seen);
    }
}

fn collect_dynamic_emojis(dynamic: &Json, major: &Json, out: &mut Vec<DynamicEmoji>, seen: &mut HashSet<String>) {
    collect_rich_text_emojis(
        dynamic.path(&["desc", "rich_text_nodes"]).and_then(Json::as_array),
        out,
        seen,
    );
    collect_rich_text_emojis(
        major.path(&["opus", "summary", "rich_text_nodes"]).and_then(Json::as_array),
        out,
        seen,
    );
    if let Some(paragraphs) = major.path(&["opus", "content", "paragraphs"]).and_then(Json::as_array) {
        for para in paragraphs {
            collect_rich_text_emojis(
                para.path(&["text", "nodes"]).and_then(Json::as_array),
                out,
                seen,
            );
        }
    }
}

fn extract_nodes_text(
    nodes: &[Json],
    emojis: &mut Vec<DynamicEmoji>,
    emoji_seen: &mut HashSet<String>,
) -> (String, bool, i64) {
    let mut line = String::new();
    let mut has_word = false;
    let mut all_bold = true;
    let mut max_font = 0i64;
    for node in nodes {
        collect_emoji_from_node(node, emojis, emoji_seen);
        let word = node.path_str(&["word", "words"]);
        if !word.is_empty() {
            if !word.trim().is_empty() {
                has_word = true;
                let bold_flag = node
                    .path(&["word", "style", "bold"])
                    .and_then(|v| match v {
                        Json::Bool(b) => Some(*b),
                        Json::Num(n) => Some(n == "1"),
                        _ => None,
                    })
                    .unwrap_or(false);
                if !bold_flag {
                    all_bold = false;
                }
                let fs = node.path_i64(&["word", "font_size"]);
                if fs > max_font {
                    max_font = fs;
                }
            }
            line.push_str(word);
            continue;
        }
        let rich = node.path_str(&["rich", "text"]);
        if !rich.is_empty() {
            all_bold = false;
            line.push_str(rich);
            continue;
        }
        let emoji_text = node.path_str(&["emoji", "text"]);
        if !emoji_text.is_empty() {
            all_bold = false;
            line.push_str(emoji_text);
            continue;
        }
        let link_text = node.path_str(&["link", "text"]);
        if !link_text.is_empty() {
            all_bold = false;
            line.push_str(link_text);
            continue;
        }
        let orig = node.str_at("orig_text");
        if !orig.is_empty() {
            all_bold = false;
            line.push_str(orig);
        }
    }
    (line, has_word && all_bold, max_font)
}

fn align_str(para: &Json) -> String {
    match para.path_i64(&["format", "align"]) {
        1 => "center".to_string(),
        2 => "right".to_string(),
        _ => String::new(),
    }
}

fn parse_opus_paragraphs(
    paragraphs: &[Json],
    emojis: &mut Vec<DynamicEmoji>,
    emoji_seen: &mut HashSet<String>,
    images: &mut Vec<DynamicImage>,
) -> Vec<ArticleBlock> {
    let mut blocks = Vec::new();
    for para in paragraphs {
        let ptype = para.i64_at("para_type");
        let align = align_str(para);
        match ptype {
            3 => {
                blocks.push(ArticleBlock {
                    kind: "divider".to_string(),
                    ..ArticleBlock::default()
                });
            }
            2 => {
                if let Some(pics) = para.path(&["pic", "pics"]).and_then(Json::as_array) {
                    let mut block_imgs = Vec::new();
                    for pic in pics {
                        let url = https_url(pic.str_at("url"));
                        if url.is_empty() {
                            continue;
                        }
                        let w = json_dim(pic, "width", "img_width");
                        let h = json_dim(pic, "height", "img_height");
                        push_unique_image(images, &url, w, h);
                        block_imgs.push(DynamicImage { url, width: w, height: h });
                    }
                    if !block_imgs.is_empty() {
                        blocks.push(ArticleBlock {
                            kind: "image".to_string(),
                            align,
                            images: block_imgs,
                            ..ArticleBlock::default()
                        });
                    }
                }
            }
            4 => {
                if let Some(nodes) = para.path(&["text", "nodes"]).and_then(Json::as_array) {
                    let (raw, bold, _) = extract_nodes_text(nodes, emojis, emoji_seen);
                    let cleaned = clean_text(&raw, false);
                    if !cleaned.is_empty() {
                        blocks.push(ArticleBlock {
                            kind: "quote".to_string(),
                            text: cleaned,
                            bold,
                            align,
                            ..ArticleBlock::default()
                        });
                    }
                }
            }
            5 => {
                let ordered = para.path_i64(&["list", "style"]) == 1;
                if let Some(items) = para.path(&["list", "items"]).and_then(Json::as_array) {
                    let mut lines = Vec::new();
                    for (idx, item) in items.iter().enumerate() {
                        if let Some(nodes) = item.get("nodes").and_then(Json::as_array) {
                            let (raw, _, _) = extract_nodes_text(nodes, emojis, emoji_seen);
                            let cleaned = clean_text(&raw, false);
                            if !cleaned.is_empty() {
                                if ordered {
                                    lines.push(format!("{}. {}", idx + 1, cleaned));
                                } else {
                                    lines.push(format!("• {}", cleaned));
                                }
                            }
                        }
                    }
                    if !lines.is_empty() {
                        blocks.push(ArticleBlock {
                            kind: "list".to_string(),
                            text: lines.join("\n"),
                            align,
                            ..ArticleBlock::default()
                        });
                    }
                }
            }
            6 => {
                if let Some(card) = para.path(&["link_card", "card"]) {
                    if let Some(video) = card.get("ugc").and_then(VideoLite::from_node) {
                        blocks.push(ArticleBlock {
                            kind: "video".to_string(),
                            video: Some(video),
                            ..ArticleBlock::default()
                        });
                    } else {
                        let title = clean_text(card.str_at("title"), true);
                        let desc = clean_text(card.str_at("desc"), false);
                        let summary = if !title.is_empty() && !desc.is_empty() {
                            format!("{}\n{}", title, desc)
                        } else if !title.is_empty() {
                            title
                        } else {
                            desc
                        };
                        if !summary.is_empty() {
                            blocks.push(ArticleBlock {
                                kind: "quote".to_string(),
                                text: summary,
                                ..ArticleBlock::default()
                            });
                        }
                    }
                }
            }
            _ => {
                let nodes_opt = para
                    .path(&["text", "nodes"])
                    .and_then(Json::as_array)
                    .or_else(|| para.path(&["heading", "nodes"]).and_then(Json::as_array));
                if let Some(nodes) = nodes_opt {
                    let (raw, bold, max_font) = extract_nodes_text(nodes, emojis, emoji_seen);
                    let cleaned = clean_text(&raw, false);
                    if !cleaned.is_empty() {
                        let heading_level = para.path_i64(&["heading", "level"]);
                        let is_heading = heading_level > 0
                            || max_font >= 20
                            || (bold && cleaned.chars().count() <= 48 && !cleaned.contains('\n'));
                        blocks.push(ArticleBlock {
                            kind: if is_heading { "heading".to_string() } else { "text".to_string() },
                            text: cleaned,
                            bold,
                            align,
                            ..ArticleBlock::default()
                        });
                    }
                }
            }
        }
    }
    blocks
}

fn blocks_preview_text(blocks: &[ArticleBlock]) -> String {
    let mut lines = Vec::new();
    for block in blocks {
        if !block.text.is_empty() && matches!(block.kind.as_str(), "heading" | "text" | "quote" | "list") {
            lines.push(block.text.as_str());
        }
    }
    lines.join("\n")
}

fn extract_cvid_from_url(raw: &str) -> i64 {
    if let Some(pos) = raw.find("/read/cv") {
        let digits: String = raw[pos + 8..]
            .chars()
            .take_while(|ch| ch.is_ascii_digit())
            .collect();
        return digits.parse::<i64>().unwrap_or(0);
    }
    0
}

fn extract_bvid_from_url(raw: &str) -> String {
    if let Some(pos) = raw.find("BV1") {
        let candidate: String = raw[pos..]
            .chars()
            .take_while(|ch| ch.is_ascii_alphanumeric())
            .collect();
        if candidate.len() >= 10 {
            return candidate;
        }
    }
    String::new()
}

fn json_dim(node: &Json, primary: &str, fallback: &str) -> i64 {
    let v = node.i64_at(primary);
    if v > 0 { v } else { node.i64_at(fallback).max(0) }
}

fn push_unique_image(out: &mut Vec<DynamicImage>, raw: &str, width: i64, height: i64) {
    let url = https_url(raw);
    if url.is_empty() {
        return;
    }
    let w = width.max(0);
    let h = height.max(0);
    if let Some(existing) = out.iter_mut().find(|item| item.url == url) {
        if (existing.width <= 0 || existing.height <= 0) && w > 0 && h > 0 {
            existing.width = w;
            existing.height = h;
        }
        return;
    }
    out.push(DynamicImage { url, width: w, height: h });
}

fn collect_major_images(major: &Json, images: &mut Vec<DynamicImage>) {
    if let Some(items) = major.path(&["draw", "items"]).and_then(Json::as_array) {
        for item in items {
            push_unique_image(
                images,
                item.str_at("src"),
                json_dim(item, "width", "img_width"),
                json_dim(item, "height", "img_height"),
            );
        }
    }
    if let Some(pics) = major.path(&["opus", "pics"]).and_then(Json::as_array) {
        for item in pics {
            push_unique_image(
                images,
                item.str_at("url"),
                json_dim(item, "width", "img_width"),
                json_dim(item, "height", "img_height"),
            );
        }
    }
    if let Some(paragraphs) = major.path(&["opus", "content", "paragraphs"]).and_then(Json::as_array) {
        for para in paragraphs {
            if let Some(pics) = para.path(&["pic", "pics"]).and_then(Json::as_array) {
                for pic in pics {
                    push_unique_image(
                        images,
                        pic.str_at("url"),
                        json_dim(pic, "width", "img_width"),
                        json_dim(pic, "height", "img_height"),
                    );
                }
            }
        }
    }
    if images.is_empty() {
        if let Some(covers) = major.path(&["article", "covers"]).and_then(Json::as_array) {
            for cover in covers {
                if let Some(raw) = cover.as_str() {
                    push_unique_image(images, raw, 0, 0);
                }
            }
        }
    }
    if images.is_empty() {
        let common_cover = major.path_str(&["common", "cover"]);
        if !common_cover.is_empty() {
            push_unique_image(
                images,
                common_cover,
                json_dim(major.get("common").unwrap_or(&Json::Null), "width", "img_width"),
                json_dim(major.get("common").unwrap_or(&Json::Null), "height", "img_height"),
            );
        } else {
            let season_cover = major.path_str(&["ugc_season", "cover"]);
            if !season_cover.is_empty() {
                push_unique_image(images, season_cover, 0, 0);
            }
        }
    }
}

fn parse_dynamic_item(raw: &Json, depth: i64) -> Option<DynamicItem> {
    if !matches!(raw, Json::Obj(_)) {
        return None;
    }
    let modules = raw.get("modules").unwrap_or(&Json::Null);
    let author = modules.get("module_author").unwrap_or(&Json::Null);
    let dynamic = modules.get("module_dynamic").unwrap_or(&Json::Null);
    let major = dynamic.get("major").unwrap_or(&Json::Null);
    let stat = modules.get("module_stat").unwrap_or(&Json::Null);
    let basic = raw.get("basic").unwrap_or(&Json::Null);

    let opus_title = clean_text(major.path_str(&["opus", "title"]), true);
    let opus_jump = major.path_str(&["opus", "jump_url"]);
    let mut title = opus_title.clone();
    if title.is_empty() {
        title = clean_text(major.path_str(&["article", "title"]), true);
    }
    if title.is_empty() {
        title = clean_text(major.path_str(&["common", "title"]), true);
    }
    if title.is_empty() {
        title = clean_text(major.path_str(&["ugc_season", "title"]), true);
    }

    let mut emojis = Vec::new();
    let mut emoji_seen = HashSet::new();
    collect_dynamic_emojis(dynamic, major, &mut emojis, &mut emoji_seen);

    let mut images = Vec::new();
    let blocks = if let Some(paragraphs) = major.path(&["opus", "content", "paragraphs"]).and_then(Json::as_array) {
        parse_opus_paragraphs(paragraphs, &mut emojis, &mut emoji_seen, &mut images)
    } else {
        Vec::new()
    };
    collect_major_images(major, &mut images);

    let mut text = if !blocks.is_empty() {
        blocks_preview_text(&blocks)
    } else if let Some(opus) = major.get("opus") {
        clean_text(opus.path_str(&["summary", "text"]), false)
    } else {
        String::new()
    };
    if text.is_empty() {
        text = clean_text(dynamic.path_str(&["desc", "text"]), false);
    } else {
        let desc = clean_text(dynamic.path_str(&["desc", "text"]), false);
        if !desc.is_empty() && desc != text && !text.contains(&desc) {
            text = format!("{}\n\n{}", desc, text);
        }
    }
    if text.is_empty() {
        text = clean_text(major.path_str(&["article", "desc"]), false);
    }
    if text.is_empty() {
        text = clean_text(major.path_str(&["common", "desc"]), false);
    }
    // Bilibili uses these strings as type placeholders when the author did
    // not write a message. Showing them as body copy would be wrong content.
    if matches!(text.as_str(), "转发动态" | "分享动态" | "发布了动态" | "发布了视频" | "投稿了视频" | "分享视频") {
        text.clear();
    }
    let image_total = images.len() as i64;
    let pub_time = clean_text(author.str_at("pub_time"), true);
    let pub_ts = author.i64_at("pub_ts").max(0);
    let mut video = major
        .get("archive")
        .or_else(|| major.get("ugc_season"))
        .and_then(VideoLite::from_node);
    let is_major_video = video.is_some();
    if video.is_none() {
        video = dynamic
            .path(&["additional", "ugc"])
            .and_then(VideoLite::from_node);
    }
    if is_major_video {
        if let Some(found) = video.as_mut() {
            if found.author.is_empty() {
                found.author = clean_text(author.str_at("name"), true);
            }
            if found.author_mid == 0 {
                found.author_mid = author.i64_at("mid");
            }
            if found.cover.is_empty() {
                found.cover = https_url(major.path_str(&["archive", "cover"]));
            }
            if found.published_at <= 0 && pub_ts > 0 {
                found.published_at = pub_ts;
            }
            if found.publish_time_text.is_empty() && !pub_time.is_empty() {
                found.publish_time_text = pub_time.clone();
            }
        }
    }
    let origin = if depth <= 0 {
        raw.get("orig").and_then(|node| parse_dynamic_item(node, depth + 1)).map(Box::new)
    } else {
        None
    };
    // Forward cards already print the original author above the quoted body.
    // The endpoint sometimes repeats that name in `desc.text`; showing both is
    // duplicate chrome, not user-written text.
    if let Some(origin) = &origin {
        if !origin.author.is_empty() && text.trim() == origin.author {
            text.clear();
        }
    }
    let type_name = raw.str_at("type");
    let kind = if is_major_video {
        "video".to_string()
    } else if type_name.contains("ARTICLE")
        || object(major, "article").is_some()
        || opus_jump.contains("/read/cv")
        || basic.i64_at("comment_type") == 12
        || (!opus_title.is_empty() && !type_name.contains("DRAW") && !type_name.contains("WORD"))
    {
        "article".to_string()
    } else if !images.is_empty() {
        "image".to_string()
    } else if origin.is_some() || type_name.contains("FORWARD") {
        "forward".to_string()
    } else {
        "text".to_string()
    };
    if title.is_empty() && text.is_empty() && video.is_none() && images.is_empty() && origin.is_none() && blocks.is_empty() {
        return None;
    }
    let id = {
        let value = raw.str_at("id_str").trim();
        if value.is_empty() {
            string_value(raw.get("id"))
        } else {
            value.to_string()
        }
    };
    let mut comment_type = basic.i64_at("comment_type");
    let mut comment_oid = basic.i64_at("comment_id_str");
    let mut article_id = major.path_i64(&["article", "id"]);
    if article_id <= 0 && comment_type == 12 && comment_oid > 0 {
        article_id = comment_oid;
    }
    if article_id <= 0 {
        article_id = extract_cvid_from_url(opus_jump);
    }
    if is_major_video && (comment_oid <= 0 || comment_type <= 0) {
        if let Some(found) = &video {
            if found.aid > 0 {
                comment_type = 1;
                comment_oid = found.aid;
            }
        }
    }
    if comment_oid <= 0 || comment_type <= 0 {
        if article_id > 0 {
            comment_type = 12;
            comment_oid = article_id;
        }
    }
    if comment_oid <= 0 || comment_type <= 0 {
        let draw_id = major.path_i64(&["draw", "id"]);
        if draw_id > 0 {
            comment_type = 11;
            comment_oid = draw_id;
        }
    }
    if comment_oid <= 0 || comment_type <= 0 {
        let rid = basic.i64_at("rid_str");
        if rid > 0 && !images.is_empty() {
            comment_type = 11;
            comment_oid = rid;
        }
    }
    if comment_oid <= 0 || comment_type <= 0 {
        if let Ok(dyn_id) = id.parse::<i64>() {
            if dyn_id > 0 {
                comment_type = 17;
                comment_oid = dyn_id;
            }
        }
    }
    let location = {
        let a = clean_text(author.str_at("pub_location_text"), true);
        if !a.is_empty() {
            a
        } else {
            let b = clean_text(modules.path_str(&["module_bottom", "pub_location_text"]), true);
            if !b.is_empty() {
                b
            } else {
                let c = clean_text(basic.str_at("pub_location_text"), true);
                if !c.is_empty() {
                    c
                } else {
                    clean_text(basic.str_at("location"), true)
                }
            }
        }
    };
    let counts = |key: &str| {
        stat.get(key)
            .map(|node| node.i64_at("count"))
            .unwrap_or(0)
            .max(0)
    };
    Some(DynamicItem {
        id,
        kind,
        title,
        article_id,
        comment_oid,
        comment_type,
        author: clean_text(author.str_at("name"), true),
        author_mid: author.i64_at("mid"),
        avatar: https_url(author.str_at("face")),
        time: author.str_at("pub_time").to_string(),
        location,
        text,
        emojis,
        images,
        image_total,
        blocks,
        video,
        origin,
        like: counts("like"),
        comment: counts("comment"),
        forward: counts("forward"),
    })
}

fn write_dynamic_image(out: &mut String, image: &DynamicImage) {
    out.push_str("{\"url\":");
    out.push_str(&quote(&image.url));
    out.push_str(",\"width\":");
    out.push_str(&image.width.to_string());
    out.push_str(",\"height\":");
    out.push_str(&image.height.to_string());
    out.push('}');
}

fn write_dynamic_item(out: &mut String, item: &DynamicItem) {
    out.push_str("{\"id\":");
    out.push_str(&quote(&item.id));
    out.push_str(",\"kind\":");
    out.push_str(&quote(&item.kind));
    out.push_str(",\"title\":");
    out.push_str(&quote(&item.title));
    out.push_str(",\"article_id\":");
    out.push_str(&item.article_id.to_string());
    out.push_str(",\"comment_oid\":");
    out.push_str(&item.comment_oid.to_string());
    out.push_str(",\"comment_type\":");
    out.push_str(&item.comment_type.to_string());
    out.push_str(",\"author\":");
    out.push_str(&quote(&item.author));
    out.push_str(",\"author_mid\":");
    out.push_str(&item.author_mid.to_string());
    out.push_str(",\"avatar\":");
    out.push_str(&quote(&item.avatar));
    out.push_str(",\"time\":");
    out.push_str(&quote(&item.time));
    out.push_str(",\"location\":");
    out.push_str(&quote(&item.location));
    out.push_str(",\"text\":");
    out.push_str(&quote(&item.text));
    out.push_str(",\"emojis\":[");
    for (index, emoji) in item.emojis.iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        out.push_str("{\"text\":");
        out.push_str(&quote(&emoji.text));
        out.push_str(",\"url\":");
        out.push_str(&quote(&emoji.url));
        out.push_str(",\"size\":");
        out.push_str(&emoji.size.to_string());
        out.push('}');
    }
    out.push_str("],\"images\":[");
    for (index, image) in item.images.iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        out.push_str(&quote(&image.url));
    }
    out.push_str("],\"image_items\":[");
    for (index, image) in item.images.iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        write_dynamic_image(out, image);
    }
    out.push_str("],\"image_total\":");
    out.push_str(&item.image_total.to_string());
    out.push_str(",\"blocks\":[");
    for (index, block) in item.blocks.iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        out.push_str("{\"kind\":");
        out.push_str(&quote(&block.kind));
        out.push_str(",\"text\":");
        out.push_str(&quote(&block.text));
        out.push_str(",\"bold\":");
        out.push_str(if block.bold { "true" } else { "false" });
        out.push_str(",\"align\":");
        out.push_str(&quote(&block.align));
        out.push_str(",\"images\":[");
        for (img_idx, image) in block.images.iter().enumerate() {
            if img_idx > 0 {
                out.push(',');
            }
            write_dynamic_image(out, image);
        }
        out.push_str("],\"video\":");
        match &block.video {
            Some(video) => video.write_json(out),
            None => out.push_str("null"),
        }
        out.push('}');
    }
    out.push_str("],\"video\":");
    match &item.video {
        Some(video) => video.write_json(out),
        None => out.push_str("null"),
    }
    out.push_str(",\"origin\":");
    match &item.origin {
        Some(origin) => write_dynamic_item(out, origin),
        None => out.push_str("null"),
    }
    out.push_str(",\"like\":");
    out.push_str(&item.like.to_string());
    out.push_str(",\"comment\":");
    out.push_str(&item.comment.to_string());
    out.push_str(",\"forward\":");
    out.push_str(&item.forward.to_string());
    out.push('}');
}

#[derive(Default)]
struct DynamicState {
    offset: String,
    has_more: bool,
    items: Vec<DynamicItem>,
}

fn dynamic_state() -> &'static Mutex<Option<DynamicState>> {
    static STATE: OnceLock<Mutex<Option<DynamicState>>> = OnceLock::new();
    STATE.get_or_init(|| Mutex::new(None))
}

fn dynamic_snapshot(state: &DynamicState) -> String {
    let mut out = String::from("{\"version\":1,\"has_more\":");
    out.push_str(if state.has_more { "true" } else { "false" });
    out.push_str(",\"items\":[");
    for (index, item) in state.items.iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        write_dynamic_item(&mut out, item);
    }
    out.push_str("]}");
    out
}

pub fn reset_dynamic() -> String {
    let state = DynamicState { has_more: true, ..DynamicState::default() };
    let snapshot = dynamic_snapshot(&state);
    *dynamic_state().lock().unwrap_or_else(|error| error.into_inner()) = Some(state);
    snapshot
}

pub fn dynamic_url() -> Result<String, String> {
    let guard = dynamic_state().lock().unwrap_or_else(|error| error.into_inner());
    let state = guard.as_ref().ok_or_else(|| "动态列表尚未初始化".to_string())?;
    if !state.has_more {
        return Ok(String::new());
    }
    let mut params: Vec<(&str, String)> = vec![
        ("type", "all".to_string()),
        ("page", "1".to_string()),
        ("timezone_offset", "-480".to_string()),
        ("features", "itemOpusStyle,opusBigCover,onlyfansVote,decorationCard,onlyfansAssetsV2,forwardListHidden,ugcDelete,onlyfansQaCard,commentsNewVersion,avatarAutoTheme".to_string()),
    ];
    if !state.offset.is_empty() {
        params.push(("offset", state.offset.clone()));
    }
    match state::signed_api_url("/x/polymer/web-dynamic/v1/feed/all", &params) {
        Ok(url) => Ok(url),
        Err(_) => {
            let mut url = format!(
                "{}/x/polymer/web-dynamic/v1/feed/all?type=all&page=1&timezone_offset=-480&features=itemOpusStyle,opusBigCover,onlyfansVote,decorationCard,onlyfansAssetsV2,forwardListHidden,ugcDelete,onlyfansQaCard,commentsNewVersion,avatarAutoTheme",
                API
            );
            if !state.offset.is_empty() {
                url.push_str("&offset=");
                url.push_str(&wbi::percent_encode(&state.offset));
            }
            Ok(url)
        }
    }
}

pub fn ingest_dynamic(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("动态解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = object(&root, "data").ok_or_else(|| "接口没有返回动态".to_string())?;
    let list = data.get("items").and_then(Json::as_array).unwrap_or(&[]);
    let mut guard = dynamic_state().lock().unwrap_or_else(|error| error.into_inner());
    let state = guard.as_mut().ok_or_else(|| "动态列表尚未初始化".to_string())?;
    let mut seen: HashSet<String> = state.items.iter().map(|item| item.id.clone()).collect();
    for raw in list {
        if let Some(item) = parse_dynamic_item(raw, 0) {
            if !item.id.is_empty() && !seen.insert(item.id.clone()) {
                continue;
            }
            state.items.push(item);
        }
    }
    state.offset = string_value(data.get("offset"));
    let has_more = data.bool_at("has_more");
    state.has_more = has_more && !state.offset.is_empty();
    if list.is_empty() {
        state.has_more = false;
    }
    Ok(dynamic_snapshot(state))
}

pub fn dynamic_detail_url(id: &str) -> Result<String, String> {
    let clean = id.trim();
    if clean.is_empty() {
        return Err("动态编号无效".to_string());
    }
    let params: Vec<(&str, String)> = vec![
        ("id", clean.to_string()),
        ("timezone_offset", "-480".to_string()),
        ("features", "itemOpusStyle,opusBigCover,onlyfansVote,decorationCard,onlyfansAssetsV2,forwardListHidden,ugcDelete,onlyfansQaCard,commentsNewVersion,avatarAutoTheme".to_string()),
    ];
    match state::signed_api_url("/x/polymer/web-dynamic/v1/detail", &params) {
        Ok(url) => Ok(url),
        Err(_) => Ok(format!(
            "{}/x/polymer/web-dynamic/v1/detail?id={}&timezone_offset=-480&features=itemOpusStyle,opusBigCover,onlyfansVote,decorationCard,onlyfansAssetsV2,forwardListHidden,ugcDelete,onlyfansQaCard,commentsNewVersion,avatarAutoTheme",
            API,
            wbi::percent_encode(clean)
        )),
    }
}

pub fn parse_dynamic_detail(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("动态详情解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = object(&root, "data").ok_or_else(|| "接口没有返回动态详情".to_string())?;
    let raw_item = object(data, "item").ok_or_else(|| "动态内容不存在或已删除".to_string())?;
    let item = parse_dynamic_item(raw_item, 0).ok_or_else(|| "动态内容暂不支持显示".to_string())?;
    let mut out = String::from("{\"version\":1,\"item\":");
    write_dynamic_item(&mut out, &item);
    out.push('}');
    Ok(out)
}

pub fn space_dynamic_url(mid: i64, offset: &str) -> Result<String, String> {
    if mid <= 0 {
        return Err("UP主编号无效".to_string());
    }
    let clean_offset = offset.trim();
    let mut params: Vec<(&str, String)> = vec![
        ("host_mid", mid.to_string()),
        ("timezone_offset", "-480".to_string()),
        ("features", "itemOpusStyle,opusBigCover,onlyfansVote,decorationCard,onlyfansAssetsV2,forwardListHidden,ugcDelete,onlyfansQaCard,commentsNewVersion,avatarAutoTheme".to_string()),
    ];
    if !clean_offset.is_empty() {
        params.push(("offset", clean_offset.to_string()));
    }
    match state::signed_api_url("/x/polymer/web-dynamic/v1/feed/space", &params) {
        Ok(url) => Ok(url),
        Err(_) => {
            let mut url = format!(
                "{}/x/polymer/web-dynamic/v1/feed/space?host_mid={}&timezone_offset=-480&features=itemOpusStyle,opusBigCover,onlyfansVote,decorationCard,onlyfansAssetsV2,forwardListHidden,ugcDelete,onlyfansQaCard,commentsNewVersion,avatarAutoTheme",
                API, mid
            );
            if !clean_offset.is_empty() {
                url.push_str("&offset=");
                url.push_str(&wbi::percent_encode(clean_offset));
            }
            Ok(url)
        }
    }
}

pub fn parse_space_dynamic(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("动态解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = object(&root, "data").ok_or_else(|| "接口没有返回动态".to_string())?;
    let list = data.get("items").and_then(Json::as_array).unwrap_or(&[]);
    let mut items = Vec::new();
    let mut seen = HashSet::new();
    for raw in list {
        if let Some(item) = parse_dynamic_item(raw, 0) {
            if !item.id.is_empty() && !seen.insert(item.id.clone()) {
                continue;
            }
            items.push(item);
        }
    }
    let next_offset = string_value(data.get("offset"));
    let has_more = data.bool_at("has_more") && !next_offset.is_empty() && !list.is_empty();
    let state = DynamicState {
        offset: next_offset,
        has_more,
        items,
    };
    let mut out = String::from("{\"version\":1,\"offset\":");
    out.push_str(&quote(&state.offset));
    out.push_str(",\"has_more\":");
    out.push_str(if state.has_more { "true" } else { "false" });
    out.push_str(",\"items\":[");
    for (index, item) in state.items.iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        write_dynamic_item(&mut out, item);
    }
    out.push_str("]}");
    Ok(out)
}

fn format_unix_ymd(ts: i64) -> String {
    if ts <= 0 {
        return String::new();
    }
    // Shift to UTC+8 without chrono.
    let days = (ts + 8 * 3600).div_euclid(86400);
    let z = days + 719468;
    let era = if z >= 0 { z } else { z - 146096 } / 146097;
    let doe = z - era * 146097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let mut year = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = doy - (153 * mp + 2) / 5 + 1;
    let month = mp + if mp < 10 { 3 } else { -9 };
    if month <= 2 {
        year += 1;
    }
    format!("{:04}-{:02}-{:02}", year, month, day)
}

fn decode_html_entities(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let mut rest = input;
    while let Some(amp) = rest.find('&') {
        out.push_str(&rest[..amp]);
        let after = &rest[amp + 1..];
        if let Some(semi) = after.find(';').filter(|&idx| idx <= 12) {
            let entity = &after[..semi];
            let decoded = match entity {
                "amp" => Some('&'),
                "lt" => Some('<'),
                "gt" => Some('>'),
                "quot" => Some('"'),
                "apos" => Some('\''),
                "nbsp" => Some(' '),
                "mdash" => Some('—'),
                "ndash" => Some('–'),
                "hellip" => Some('…'),
                "ldquo" => Some('“'),
                "rdquo" => Some('”'),
                "lsquo" => Some('‘'),
                "rsquo" => Some('’'),
                "middot" => Some('·'),
                _ if entity.starts_with("#x") || entity.starts_with("#X") => {
                    u32::from_str_radix(&entity[2..], 16).ok().and_then(char::from_u32)
                }
                _ if entity.starts_with('#') => {
                    entity[1..].parse::<u32>().ok().and_then(char::from_u32)
                }
                _ => None,
            };
            if let Some(ch) = decoded {
                out.push(ch);
                rest = &after[semi + 1..];
                continue;
            }
        }
        out.push('&');
        rest = after;
    }
    out.push_str(rest);
    out
}

fn extract_html_attr<'a>(tag: &'a str, name: &str) -> Option<&'a str> {
    let lower = tag.to_ascii_lowercase();
    let bytes = lower.as_bytes();
    let needle = name.as_bytes();
    let mut idx = 0usize;
    while idx + needle.len() + 1 < bytes.len() {
        if &bytes[idx..idx + needle.len()] == needle {
            let prev_ok = idx == 0 || bytes[idx - 1].is_ascii_whitespace();
            if prev_ok {
                let mut pos = idx + needle.len();
                while pos < bytes.len() && bytes[pos].is_ascii_whitespace() {
                    pos += 1;
                }
                if pos < bytes.len() && bytes[pos] == b'=' {
                    pos += 1;
                    while pos < bytes.len() && bytes[pos].is_ascii_whitespace() {
                        pos += 1;
                    }
                    if pos < bytes.len() && (bytes[pos] == b'"' || bytes[pos] == b'\'') {
                        let q = bytes[pos];
                        let start = pos + 1;
                        if let Some(rel_end) = bytes[start..].iter().position(|&b| b == q) {
                            return Some(&tag[start..start + rel_end]);
                        }
                    } else {
                        let start = pos;
                        let end = bytes[start..]
                            .iter()
                            .position(|b| b.is_ascii_whitespace() || *b == b'>' || *b == b'/')
                            .map(|r| start + r)
                            .unwrap_or(bytes.len());
                        if end > start {
                            return Some(&tag[start..end]);
                        }
                    }
                }
            }
        }
        idx += 1;
    }
    None
}

fn normalize_html_block_text(raw: &str) -> String {
    let mut lines = Vec::new();
    for line in raw.replace("\r\n", "\n").replace('\r', "\n").split('\n') {
        let mut collapsed = String::new();
        let mut prev_space = false;
        for ch in line.trim().chars() {
            if ch == ' ' || ch == '\t' || ch == '\u{00a0}' {
                if !prev_space {
                    collapsed.push(' ');
                    prev_space = true;
                }
            } else {
                collapsed.push(ch);
                prev_space = false;
            }
        }
        if !collapsed.is_empty() || lines.last().is_some_and(|prev: &String| !prev.is_empty()) {
            lines.push(collapsed);
        }
    }
    while lines.last().is_some_and(|line| line.is_empty()) {
        lines.pop();
    }
    lines.join("\n")
}

fn flush_html_block(
    buf: &mut String,
    kind: &str,
    bold: bool,
    align: &str,
    blocks: &mut Vec<ArticleBlock>,
) {
    let text = normalize_html_block_text(buf);
    buf.clear();
    if text.is_empty() {
        return;
    }
    blocks.push(ArticleBlock {
        kind: kind.to_string(),
        text,
        bold,
        align: align.to_string(),
        ..ArticleBlock::default()
    });
}

fn parse_article_html(html: &str, images: &mut Vec<DynamicImage>) -> Vec<ArticleBlock> {
    let mut blocks = Vec::new();
    let mut buf = String::new();
    let mut list_items: Vec<String> = Vec::new();
    let mut in_heading = false;
    let mut in_quote = false;
    let mut list_ordered: Option<(bool, usize)> = None;
    let mut in_li = false;
    let mut in_figcaption = false;
    let mut skip_depth = 0usize;
    let mut align = String::new();
    let mut bold_only = true;
    let mut bold_depth = 0usize;
    let mut rest = html;

    while let Some(lt) = rest.find('<') {
        let text_slice = &rest[..lt];
        if skip_depth == 0 && !text_slice.is_empty() {
            let decoded = decode_html_entities(text_slice);
            if !decoded.trim().is_empty() && bold_depth == 0 {
                bold_only = false;
            }
            buf.push_str(&decoded);
        }
        let after_lt = &rest[lt + 1..];
        let Some(gt) = after_lt.find('>') else {
            break;
        };
        let tag_body = after_lt[..gt].trim();
        rest = &after_lt[gt + 1..];
        if tag_body.starts_with('!') || tag_body.starts_with('?') {
            continue;
        }
        let closing = tag_body.starts_with('/');
        let name_slice = tag_body.trim_start_matches('/');
        let tag_name = name_slice
            .split(|ch: char| ch.is_ascii_whitespace() || ch == '/')
            .next()
            .unwrap_or("")
            .to_ascii_lowercase();

        if tag_name == "script" || tag_name == "style" {
            if closing {
                skip_depth = skip_depth.saturating_sub(1);
            } else if !tag_body.ends_with('/') {
                skip_depth += 1;
            }
            continue;
        }
        if skip_depth > 0 {
            continue;
        }

        match tag_name.as_str() {
            "strong" | "b" => {
                if closing {
                    bold_depth = bold_depth.saturating_sub(1);
                } else {
                    bold_depth += 1;
                }
            }
            "br" => {
                if !buf.trim().is_empty() {
                    buf.push('\n');
                }
            }
            "hr" => {
                flush_html_block(&mut buf, "text", false, &align, &mut blocks);
                blocks.push(ArticleBlock {
                    kind: "divider".to_string(),
                    ..ArticleBlock::default()
                });
                bold_only = true;
            }
            "img" => {
                let raw_src = extract_html_attr(tag_body, "data-src")
                    .filter(|s| !s.trim().is_empty())
                    .or_else(|| extract_html_attr(tag_body, "src"))
                    .unwrap_or("");
                let trimmed_src = raw_src.trim();
                if !trimmed_src.is_empty() && !trimmed_src.starts_with("data:") {
                    let kind = if in_heading {
                        "heading"
                    } else if in_quote {
                        "quote"
                    } else {
                        "text"
                    };
                    flush_html_block(&mut buf, kind, false, &align, &mut blocks);
                    let w = extract_html_attr(tag_body, "width")
                        .and_then(|v| v.trim().parse::<i64>().ok())
                        .unwrap_or(0);
                    let h = extract_html_attr(tag_body, "height")
                        .and_then(|v| v.trim().parse::<i64>().ok())
                        .unwrap_or(0);
                    let url = https_url(trimmed_src);
                    if !url.is_empty() {
                        push_unique_image(images, &url, w, h);
                        blocks.push(ArticleBlock {
                            kind: "image".to_string(),
                            align: align.clone(),
                            images: vec![DynamicImage { url, width: w.max(0), height: h.max(0) }],
                            ..ArticleBlock::default()
                        });
                    }
                    bold_only = true;
                }
            }
            "h1" | "h2" | "h3" | "h4" | "h5" | "h6" => {
                if closing {
                    flush_html_block(&mut buf, "heading", true, &align, &mut blocks);
                    in_heading = false;
                    align.clear();
                } else {
                    flush_html_block(&mut buf, "text", false, &align, &mut blocks);
                    in_heading = true;
                    align = html_align(tag_body);
                }
                bold_only = true;
            }
            "blockquote" => {
                if closing {
                    flush_html_block(&mut buf, "quote", false, &align, &mut blocks);
                    in_quote = false;
                    align.clear();
                } else {
                    flush_html_block(&mut buf, "text", false, &align, &mut blocks);
                    in_quote = true;
                    align = html_align(tag_body);
                }
                bold_only = true;
            }
            "ul" | "ol" => {
                let ordered = tag_name == "ol";
                if closing {
                    if in_li {
                        let line = normalize_html_block_text(&buf);
                        buf.clear();
                        if !line.is_empty() {
                            if let Some((is_ord, ref mut count)) = list_ordered {
                                if is_ord {
                                    *count += 1;
                                    list_items.push(format!("{}. {}", *count, line));
                                } else {
                                    list_items.push(format!("• {}", line));
                                }
                            }
                        }
                        in_li = false;
                    }
                    if !list_items.is_empty() {
                        blocks.push(ArticleBlock {
                            kind: "list".to_string(),
                            text: list_items.join("\n"),
                            ..ArticleBlock::default()
                        });
                        list_items.clear();
                    }
                    list_ordered = None;
                } else {
                    flush_html_block(&mut buf, "text", false, &align, &mut blocks);
                    list_items.clear();
                    list_ordered = Some((ordered, 0));
                }
                bold_only = true;
            }
            "li" => {
                if closing {
                    let line = normalize_html_block_text(&buf);
                    buf.clear();
                    if !line.is_empty() {
                        if let Some((is_ord, ref mut count)) = list_ordered {
                            if is_ord {
                                *count += 1;
                                list_items.push(format!("{}. {}", *count, line));
                            } else {
                                list_items.push(format!("• {}", line));
                            }
                        }
                    }
                    in_li = false;
                } else {
                    buf.clear();
                    in_li = true;
                }
                bold_only = true;
            }
            "figcaption" => {
                if closing {
                    flush_html_block(&mut buf, "text", false, "center", &mut blocks);
                    in_figcaption = false;
                } else {
                    flush_html_block(&mut buf, "text", false, &align, &mut blocks);
                    in_figcaption = true;
                }
                bold_only = true;
            }
            "p" | "div" | "section" | "figure" => {
                if in_heading || in_quote || in_li || in_figcaption {
                    if closing && !buf.ends_with('\n') && !buf.trim().is_empty() {
                        buf.push('\n');
                    }
                } else if closing {
                    let text_kind = if bold_only && !buf.trim().is_empty() && buf.trim().chars().count() <= 40 {
                        "heading"
                    } else {
                        "text"
                    };
                    flush_html_block(&mut buf, text_kind, text_kind == "heading", &align, &mut blocks);
                    align.clear();
                    bold_only = true;
                } else {
                    flush_html_block(&mut buf, "text", false, &align, &mut blocks);
                    align = html_align(tag_body);
                    bold_only = true;
                }
            }
            _ => {}
        }
    }
    if skip_depth == 0 && !rest.trim().is_empty() {
        buf.push_str(&decode_html_entities(rest));
    }
    if !list_items.is_empty() {
        blocks.push(ArticleBlock {
            kind: "list".to_string(),
            text: list_items.join("\n"),
            ..ArticleBlock::default()
        });
    }
    flush_html_block(
        &mut buf,
        if in_heading { "heading" } else if in_quote { "quote" } else { "text" },
        in_heading,
        &align,
        &mut blocks,
    );
    blocks
}

fn html_align(tag_body: &str) -> String {
    let lower = tag_body.to_ascii_lowercase();
    if lower.contains("text-align:center") || lower.contains("text-align: center") || lower.contains("ql-align-center") {
        "center".to_string()
    } else if lower.contains("text-align:right") || lower.contains("text-align: right") || lower.contains("ql-align-right") {
        "right".to_string()
    } else {
        String::new()
    }
}

fn extract_balanced_json_after<'a>(haystack: &'a str, marker: &str) -> Option<&'a str> {
    let start_pos = haystack.find(marker)? + marker.len();
    let rest = haystack[start_pos..].trim_start();
    if !rest.starts_with('{') {
        return None;
    }
    let bytes = rest.as_bytes();
    let mut depth = 0usize;
    let mut in_string = false;
    let mut escaped = false;
    for (idx, &b) in bytes.iter().enumerate() {
        if in_string {
            if escaped {
                escaped = false;
            } else if b == b'\\' {
                escaped = true;
            } else if b == b'"' {
                in_string = false;
            }
            continue;
        }
        match b {
            b'"' => in_string = true,
            b'{' => depth += 1,
            b'}' => {
                depth = depth.saturating_sub(1);
                if depth == 0 {
                    return Some(&rest[..=idx]);
                }
            }
            _ => {}
        }
    }
    None
}

fn build_article_item_from_view_data(cvid: i64, data: &Json) -> DynamicItem {
    let opus = object(data, "opus");
    let raw_title = opus
        .map(|o| o.str_at("title"))
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| data.str_at("title"));
    let title = clean_text(raw_title, true);
    let author_node = object(data, "author").unwrap_or(&Json::Null);
    let stats = object(data, "stats").unwrap_or(&Json::Null);
    let mut emojis = Vec::new();
    let mut emoji_seen = HashSet::new();
    let mut images = Vec::new();
    let mut blocks = Vec::new();

    if let Some(paragraphs) = opus.and_then(|o| o.path(&["content", "paragraphs"])).and_then(Json::as_array) {
        blocks = parse_opus_paragraphs(paragraphs, &mut emojis, &mut emoji_seen, &mut images);
    }
    if blocks.is_empty() {
        let html = data.str_at("content");
        if !html.trim().is_empty() {
            blocks = parse_article_html(html, &mut images);
        }
    }
    let banner = https_url(data.str_at("banner_url"));
    if !banner.is_empty() && !images.iter().any(|img| img.url == banner) {
        let img = DynamicImage { url: banner, width: 0, height: 0 };
        images.insert(0, img.clone());
        blocks.insert(
            0,
            ArticleBlock {
                kind: "image".to_string(),
                images: vec![img],
                ..ArticleBlock::default()
            },
        );
    }
    let mut text = blocks_preview_text(&blocks);
    if text.is_empty() {
        text = clean_text(data.str_at("summary"), false);
    }
    let resolved_id = data.i64_at("id").max(cvid);
    let pub_ts = data.i64_at("publish_time");
    let image_total = images.len() as i64;
    DynamicItem {
        id: if resolved_id > 0 { format!("cv{}", resolved_id) } else { String::new() },
        kind: "article".to_string(),
        title,
        article_id: resolved_id,
        comment_oid: resolved_id,
        comment_type: 12,
        author: clean_text(author_node.str_at("name"), true),
        author_mid: author_node.i64_at("mid"),
        avatar: https_url(author_node.str_at("face")),
        time: format_unix_ymd(pub_ts),
        location: String::new(),
        text,
        emojis,
        images,
        image_total,
        blocks,
        video: None,
        origin: None,
        like: stats.i64_at("like").max(0),
        comment: stats.i64_at("reply").max(0),
        forward: stats.i64_at("share").max(0),
    }
}

pub fn article_detail_url(cvid: i64) -> Result<String, String> {
    if cvid <= 0 {
        return Err("专栏编号无效".to_string());
    }
    let params: Vec<(&str, String)> = vec![("id", cvid.to_string())];
    match state::signed_api_url("/x/article/view", &params) {
        Ok(url) => Ok(url),
        Err(_) => Ok(format!("{}/x/article/view?id={}", API, cvid)),
    }
}

pub fn parse_article_detail(cvid: i64, body: &str) -> Result<String, String> {
    let trimmed = body.trim_start();
    if trimmed.starts_with('{') {
        let root = json::parse(trimmed).map_err(|error| format!("专栏解析失败：{}", error))?;
        if let Some(message) = api_error(&root) {
            return Err(message);
        }
        let data = object(&root, "data").ok_or_else(|| "接口没有返回专栏详情".to_string())?;
        let item = build_article_item_from_view_data(cvid, data);
        if item.blocks.is_empty() && item.title.is_empty() && item.text.is_empty() {
            return Err("专栏内容为空或暂不支持显示".to_string());
        }
        let mut out = String::from("{\"version\":1,\"item\":");
        write_dynamic_item(&mut out, &item);
        out.push('}');
        return Ok(out);
    }

    if let Some(state_json) = extract_balanced_json_after(body, "window.__INITIAL_STATE__=")
        .or_else(|| extract_balanced_json_after(body, "window.__INITIAL_STATE__ ="))
    {
        if let Ok(state) = json::parse(state_json) {
            if let Some(modules) = state.path(&["detail", "modules"]).and_then(Json::as_array) {
                let mut title = String::new();
                let mut author_name = String::new();
                let mut author_mid = 0i64;
                let mut avatar = String::new();
                let mut pub_time = String::new();
                let mut location = String::new();
                let mut emojis = Vec::new();
                let mut emoji_seen = HashSet::new();
                let mut images = Vec::new();
                let mut top_images = Vec::new();
                let mut blocks = Vec::new();
                let mut like = 0i64;
                let mut comment = 0i64;
                let mut forward = 0i64;
                for m in modules {
                    match m.str_at("module_type") {
                        "MODULE_TYPE_TITLE" => {
                            let t = m.path_str(&["module_title", "text"]);
                            if !t.is_empty() {
                                title = clean_text(t, true);
                            }
                        }
                        "MODULE_TYPE_TOP" => {
                            if let Some(pics) = m.path(&["module_top", "display", "album", "pics"]).and_then(Json::as_array) {
                                for pic in pics {
                                    let url = https_url(pic.str_at("url"));
                                    if !url.is_empty() {
                                        top_images.push(DynamicImage {
                                            url,
                                            width: json_dim(pic, "width", "img_width"),
                                            height: json_dim(pic, "height", "img_height"),
                                        });
                                    }
                                }
                            }
                        }
                        "MODULE_TYPE_AUTHOR" => {
                            if let Some(a) = m.get("module_author") {
                                author_name = clean_text(a.str_at("name"), true);
                                author_mid = a.i64_at("mid");
                                avatar = https_url(a.str_at("face"));
                                pub_time = a.str_at("pub_time").to_string();
                                location = clean_text(a.str_at("pub_location_text"), true);
                            }
                        }
                        "MODULE_TYPE_CONTENT" => {
                            if let Some(paragraphs) = m.path(&["module_content", "paragraphs"]).and_then(Json::as_array) {
                                blocks = parse_opus_paragraphs(paragraphs, &mut emojis, &mut emoji_seen, &mut images);
                            }
                        }
                        "MODULE_TYPE_STAT" => {
                            like = m.path_i64(&["module_stat", "like", "count"]).max(0);
                            comment = m.path_i64(&["module_stat", "comment", "count"]).max(0);
                            forward = m.path_i64(&["module_stat", "forward", "count"]).max(0);
                        }
                        _ => {}
                    }
                }
                for top in top_images.into_iter().rev() {
                    if !images.iter().any(|img| img.url == top.url) {
                        images.insert(0, top.clone());
                        blocks.insert(
                            0,
                            ArticleBlock {
                                kind: "image".to_string(),
                                images: vec![top],
                                ..ArticleBlock::default()
                            },
                        );
                    }
                }
                let basic = state.path(&["detail", "basic"]).unwrap_or(&Json::Null);
                let mut comment_oid = basic.i64_at("comment_id_str");
                let mut comment_type = basic.i64_at("comment_type");
                if comment_oid <= 0 || comment_type <= 0 {
                    comment_oid = cvid;
                    comment_type = 12;
                }
                let text = blocks_preview_text(&blocks);
                if !blocks.is_empty() || !title.is_empty() {
                    let image_total = images.len() as i64;
                    let item = DynamicItem {
                        id: if cvid > 0 { format!("cv{}", cvid) } else { String::new() },
                        kind: "article".to_string(),
                        title,
                        article_id: cvid,
                        comment_oid,
                        comment_type,
                        author: author_name,
                        author_mid,
                        avatar,
                        time: pub_time,
                        location,
                        text,
                        emojis,
                        images,
                        image_total,
                        blocks,
                        video: None,
                        origin: None,
                        like,
                        comment,
                        forward,
                    };
                    let mut out = String::from("{\"version\":1,\"item\":");
                    write_dynamic_item(&mut out, &item);
                    out.push('}');
                    return Ok(out);
                }
            }
            if let Some(read_info) = object(&state, "readInfo") {
                let item = build_article_item_from_view_data(cvid, read_info);
                if !item.blocks.is_empty() || !item.title.is_empty() || !item.text.is_empty() {
                    let mut out = String::from("{\"version\":1,\"item\":");
                    write_dynamic_item(&mut out, &item);
                    out.push('}');
                    return Ok(out);
                }
            }
        }
    }

    let mut images = Vec::new();
    let blocks = parse_article_html(body, &mut images);
    if blocks.is_empty() {
        return Err("专栏正文解析为空".to_string());
    }
    let text = blocks_preview_text(&blocks);
    let image_total = images.len() as i64;
    let item = DynamicItem {
        id: if cvid > 0 { format!("cv{}", cvid) } else { String::new() },
        kind: "article".to_string(),
        title: String::new(),
        article_id: cvid,
        comment_oid: cvid,
        comment_type: 12,
        text,
        images,
        image_total,
        blocks,
        ..DynamicItem::default()
    };
    let mut out = String::from("{\"version\":1,\"item\":");
    write_dynamic_item(&mut out, &item);
    out.push('}');
    Ok(out)
}

pub fn dynamic_snapshot_current() -> String {
    dynamic_state()
        .lock()
        .unwrap_or_else(|error| error.into_inner())
        .as_ref()
        .map(dynamic_snapshot)
        .unwrap_or_else(|| "null".to_string())
}

// ---------------------------------------------------------------------------
// Watch history
// ---------------------------------------------------------------------------

#[derive(Clone, Default)]
struct HistoryItem {
    video: VideoLite,
    progress: i64,
    viewed_at: i64,
    part: String,
    kid: String,
    business: String,
}

#[derive(Default)]
struct HistoryState {
    max: i64,
    view_at: i64,
    business: String,
    has_more: bool,
    items: Vec<HistoryItem>,
}

fn history_state() -> &'static Mutex<Option<HistoryState>> {
    static STATE: OnceLock<Mutex<Option<HistoryState>>> = OnceLock::new();
    STATE.get_or_init(|| Mutex::new(None))
}

fn history_snapshot(state: &HistoryState) -> String {
    let mut out = String::from("{\"version\":1,\"has_more\":");
    out.push_str(if state.has_more { "true" } else { "false" });
    out.push_str(",\"items\":[");
    for (index, item) in state.items.iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        out.push_str("{\"video\":");
        item.video.write_json(&mut out);
        out.push_str(",\"progress\":");
        out.push_str(&item.progress.to_string());
        out.push_str(",\"viewed_at\":");
        out.push_str(&item.viewed_at.to_string());
        out.push_str(",\"part\":");
        out.push_str(&quote(&item.part));
        out.push_str(",\"kid\":");
        out.push_str(&quote(&item.kid));
        out.push_str(",\"business\":");
        out.push_str(&quote(&item.business));
        out.push('}');
    }
    out.push_str("]}");
    out
}

pub fn reset_history() -> String {
    let state = HistoryState { has_more: true, ..HistoryState::default() };
    let snapshot = history_snapshot(&state);
    *history_state().lock().unwrap_or_else(|error| error.into_inner()) = Some(state);
    snapshot
}

pub fn history_url() -> Result<String, String> {
    let guard = history_state().lock().unwrap_or_else(|error| error.into_inner());
    let state = guard.as_ref().ok_or_else(|| "观看历史尚未初始化".to_string())?;
    if !state.has_more {
        return Ok(String::new());
    }
    Ok(format!(
        "{}/x/web-interface/history/cursor?max={}&view_at={}&business={}&ps=20",
        API,
        state.max,
        state.view_at,
        wbi::percent_encode(&state.business)
    ))
}

pub fn ingest_history(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("观看历史解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = object(&root, "data").ok_or_else(|| "接口没有返回观看历史".to_string())?;
    let list = data.get("list").and_then(Json::as_array).unwrap_or(&[]);
    let mut guard = history_state().lock().unwrap_or_else(|error| error.into_inner());
    let state = guard.as_mut().ok_or_else(|| "观看历史尚未初始化".to_string())?;
    let mut seen: HashSet<String> = state.items.iter().map(|item| item.video.bvid.clone()).collect();
    for raw in list {
        let Some(video) = VideoLite::from_node(raw) else { continue };
        if !seen.insert(video.bvid.clone()) {
            continue;
        }
        let part = raw.path_str(&["history", "part"]).to_string();
        let business = {
            let value = raw.path_str(&["history", "business"]).trim();
            if value.is_empty() { "archive".to_string() } else { value.to_string() }
        };
        let kid = {
            let direct = string_value(raw.get("kid"));
            if !direct.is_empty() {
                direct
            } else {
                let nested = string_value(raw.path(&["history", "kid"]));
                if !nested.is_empty() {
                    nested
                } else if video.aid > 0 {
                    format!("{}_{}", business, video.aid)
                } else {
                    String::new()
                }
            }
        };
        let raw_progress = raw.i64_at("progress");
        let progress = if raw_progress < 0 && video.duration > 0 {
            video.duration
        } else {
            raw_progress.max(0)
        };
        state.items.push(HistoryItem {
            progress,
            viewed_at: raw.i64_at("view_at").max(0),
            part,
            kid,
            business,
            video,
        });
    }
    let cursor = data.get("cursor").unwrap_or(&Json::Null);
    state.max = cursor.i64_at("max");
    state.view_at = cursor.i64_at("view_at");
    state.business = cursor.str_at("business").to_string();
    state.has_more = cursor.i64_at("max") > 0;
    if list.is_empty() {
        state.has_more = false;
    }
    Ok(history_snapshot(state))
}

pub fn history_snapshot_current() -> String {
    history_state()
        .lock()
        .unwrap_or_else(|error| error.into_inner())
        .as_ref()
        .map(history_snapshot)
        .unwrap_or_else(|| "null".to_string())
}

// ---------------------------------------------------------------------------
// Watch later
// ---------------------------------------------------------------------------

#[derive(Clone, Default)]
struct LaterItem {
    video: VideoLite,
    progress: i64,
    added_at: i64,
}

#[derive(Default)]
struct LaterListState {
    page: i64,
    has_more: bool,
    items: Vec<LaterItem>,
}

#[derive(Default)]
struct LaterActionState {
    aid: i64,
    added: bool,
    pending: bool,
}

fn later_list_state() -> &'static Mutex<Option<LaterListState>> {
    static STATE: OnceLock<Mutex<Option<LaterListState>>> = OnceLock::new();
    STATE.get_or_init(|| Mutex::new(None))
}

fn later_action_state() -> &'static Mutex<LaterActionState> {
    static STATE: OnceLock<Mutex<LaterActionState>> = OnceLock::new();
    STATE.get_or_init(|| Mutex::new(LaterActionState::default()))
}

fn later_list_snapshot(state: &LaterListState) -> String {
    let mut out = String::from("{\"version\":1,\"has_more\":");
    out.push_str(if state.has_more { "true" } else { "false" });
    out.push_str(",\"items\":[");
    for (index, item) in state.items.iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        out.push_str("{\"video\":");
        item.video.write_json(&mut out);
        out.push_str(",\"progress\":");
        out.push_str(&item.progress.to_string());
        out.push_str(",\"added_at\":");
        out.push_str(&item.added_at.to_string());
        out.push('}');
    }
    out.push_str("]}");
    out
}

pub fn reset_later_list() -> String {
    let state = LaterListState { page: 1, has_more: true, ..LaterListState::default() };
    let snapshot = later_list_snapshot(&state);
    *later_list_state().lock().unwrap_or_else(|error| error.into_inner()) = Some(state);
    snapshot
}

pub fn later_url() -> Result<String, String> {
    let guard = later_list_state().lock().unwrap_or_else(|error| error.into_inner());
    let state = guard.as_ref().ok_or_else(|| "稍后再看尚未初始化".to_string())?;
    if !state.has_more {
        return Ok(String::new());
    }
    Ok(format!(
        "{}/x/v2/history/toview/web?pn={}&ps=20&viewed=0&order=desc",
        API,
        state.page.max(1)
    ))
}

pub fn ingest_later(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("稍后再看解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = object(&root, "data").ok_or_else(|| "接口没有返回稍后再看".to_string())?;
    let list = data.get("list").and_then(Json::as_array).unwrap_or(&[]);
    let mut guard = later_list_state().lock().unwrap_or_else(|error| error.into_inner());
    let state = guard.as_mut().ok_or_else(|| "稍后再看尚未初始化".to_string())?;
    let mut seen: HashSet<String> = state.items.iter().map(|item| item.video.bvid.clone()).collect();
    for raw in list {
        let Some(video) = VideoLite::from_node(raw) else { continue };
        if !seen.insert(video.bvid.clone()) {
            continue;
        }
        state.items.push(LaterItem {
            video,
            progress: raw.i64_at("progress").max(0),
            added_at: raw.i64_at("add_at").max(0),
        });
    }
    state.page += 1;
    let total_count = data.i64_at("count");
    let has_more = match data.get("has_more").and_then(Json::as_bool) {
        Some(flag) => flag,
        None => {
            if total_count > 0 && (state.items.len() as i64) >= total_count {
                false
            } else {
                // `/x/v2/history/toview/web` often ignores `ps=20` and returns the
                // full list on page 1; only treat exact 20-item pages as having more.
                list.len() == 20
            }
        }
    };
    state.has_more = has_more && !list.is_empty();
    Ok(later_list_snapshot(state))
}

pub fn later_list_snapshot_current() -> String {
    later_list_state()
        .lock()
        .unwrap_or_else(|error| error.into_inner())
        .as_ref()
        .map(later_list_snapshot)
        .unwrap_or_else(|| "null".to_string())
}

fn later_action_snapshot(state: &LaterActionState) -> String {
    format!(
        "{{\"version\":1,\"aid\":{},\"added\":{},\"pending\":{}}}",
        state.aid,
        if state.added { "true" } else { "false" },
        if state.pending { "true" } else { "false" }
    )
}

pub fn reset_later_action(aid: i64) -> String {
    let state = LaterActionState { aid, added: false, pending: false };
    let snapshot = later_action_snapshot(&state);
    *later_action_state().lock().unwrap_or_else(|error| error.into_inner()) = state;
    snapshot
}

fn require_write() -> Result<String, String> {
    if !state::logged_in() {
        return Err("请先登录".to_string());
    }
    let csrf = state::csrf_token();
    if csrf.is_empty() {
        return Err("登录凭据不完整，请重新登录".to_string());
    }
    Ok(csrf)
}

pub fn begin_later(aid: i64, desired: bool) -> Result<String, String> {
    require_write()?;
    if aid <= 0 {
        return Err("视频编号无效".to_string());
    }
    let mut guard = later_action_state().lock().unwrap_or_else(|error| error.into_inner());
    if guard.pending {
        return Ok(later_action_snapshot(&guard));
    }
    guard.aid = aid;
    guard.added = desired;
    guard.pending = true;
    Ok(later_action_snapshot(&guard))
}

pub fn finish_later(success: bool) -> String {
    let mut guard = later_action_state().lock().unwrap_or_else(|error| error.into_inner());
    guard.pending = false;
    if !success {
        guard.added = !guard.added;
    }
    later_action_snapshot(&guard)
}

pub fn later_action_snapshot_current() -> String {
    let guard = later_action_state().lock().unwrap_or_else(|error| error.into_inner());
    later_action_snapshot(&guard)
}

pub fn remove_later_item(aid: i64) -> String {
    let mut guard = later_list_state().lock().unwrap_or_else(|error| error.into_inner());
    if let Some(state) = guard.as_mut() {
        state.items.retain(|item| item.video.aid != aid);
        return later_list_snapshot(state);
    }
    "null".to_string()
}

pub fn later_body(aid: i64, add: bool) -> Result<String, String> {
    let csrf = require_write()?;
    if aid <= 0 {
        return Err("视频编号无效".to_string());
    }
    let _ = add;
    Ok(format!(
        "aid={}&csrf={}",
        aid,
        wbi::percent_encode(&csrf)
    ))
}

// ---------------------------------------------------------------------------
// Favourite folders and content
// ---------------------------------------------------------------------------

#[derive(Clone, Default)]
struct FavFolder {
    id: i64,
    title: String,
    media_count: i64,
    selected: bool,
    known: bool,
}

fn parse_fav_folders(body: &str) -> Result<Vec<FavFolder>, String> {
    let root = json::parse(body).map_err(|error| format!("收藏夹解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = object(&root, "data").ok_or_else(|| "接口没有返回收藏夹".to_string())?;
    let list = data.get("list").and_then(Json::as_array).unwrap_or(&[]);
    let mut folders = Vec::new();
    for raw in list {
        let mut id = raw.i64_at("id");
        if id == 0 {
            id = raw.i64_at("media_id");
        }
        if id == 0 {
            continue;
        }
        let known = raw.get("fav_state").is_some();
        folders.push(FavFolder {
            id,
            title: clean_text(raw.str_at("title"), true),
            media_count: raw.i64_at("media_count").max(0),
            selected: raw.i64_at("fav_state") != 0,
            known,
        });
    }
    Ok(folders)
}

pub fn fav_folders_url(mid: i64, aid: i64) -> Result<String, String> {
    if mid <= 0 {
        return Err("账号信息不完整".to_string());
    }
    if aid > 0 {
        Ok(format!(
            "{}/x/v3/fav/folder/created/list-all?up_mid={}&rid={}&type=2&jsonp=jsonp",
            API, mid, aid
        ))
    } else {
        Ok(format!(
            "{}/x/v3/fav/folder/created/list-all?up_mid={}&jsonp=jsonp",
            API, mid
        ))
    }
}

pub fn fav_folders_json(body: &str) -> Result<String, String> {
    let folders = parse_fav_folders(body)?;
    let mut out = String::from("{\"version\":1,\"items\":[");
    for (index, folder) in folders.iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        out.push_str("{\"id\":");
        out.push_str(&folder.id.to_string());
        out.push_str(",\"title\":");
        out.push_str(&quote(&folder.title));
        out.push_str(",\"media_count\":");
        out.push_str(&folder.media_count.to_string());
        out.push_str(",\"selected\":");
        out.push_str(if folder.selected { "true" } else { "false" });
        out.push_str(",\"known\":");
        out.push_str(if folder.known { "true" } else { "false" });
        out.push('}');
    }
    out.push_str("]}");
    Ok(out)
}

#[derive(Clone, Default)]
struct FavItem {
    video: VideoLite,
    fav_time: i64,
}

#[derive(Clone, Default)]
struct FavContentState {
    media_id: i64,
    page: i64,
    has_more: bool,
    title: String,
    total: i64,
    items: Vec<FavItem>,
}

fn fav_content_state() -> &'static Mutex<Option<FavContentState>> {
    static STATE: OnceLock<Mutex<Option<FavContentState>>> = OnceLock::new();
    STATE.get_or_init(|| Mutex::new(None))
}

fn fav_content_cache() -> &'static Mutex<BTreeMap<i64, FavContentState>> {
    static CACHE: OnceLock<Mutex<BTreeMap<i64, FavContentState>>> = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(BTreeMap::new()))
}

fn store_fav_cache(state: &FavContentState) {
    if state.media_id <= 0 {
        return;
    }
    let mut cache = fav_content_cache().lock().unwrap_or_else(|error| error.into_inner());
    if cache.len() >= 24 && !cache.contains_key(&state.media_id) {
        if let Some(evict_id) = cache.keys().copied().find(|id| *id != state.media_id) {
            cache.remove(&evict_id);
        }
    }
    cache.insert(state.media_id, state.clone());
}

fn fav_content_snapshot_with_cached(state: &FavContentState, cached: bool) -> String {
    let mut out = String::from("{\"version\":1,\"media_id\":");
    out.push_str(&state.media_id.to_string());
    out.push_str(",\"title\":");
    out.push_str(&quote(&state.title));
    out.push_str(",\"total\":");
    out.push_str(&state.total.to_string());
    out.push_str(",\"has_more\":");
    out.push_str(if state.has_more { "true" } else { "false" });
    out.push_str(",\"cached\":");
    out.push_str(if cached { "true" } else { "false" });
    out.push_str(",\"items\":[");
    for (index, item) in state.items.iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        out.push_str("{\"video\":");
        item.video.write_json(&mut out);
        out.push_str(",\"fav_time\":");
        out.push_str(&item.fav_time.to_string());
        out.push('}');
    }
    out.push_str("]}");
    out
}

fn fav_content_snapshot(state: &FavContentState) -> String {
    fav_content_snapshot_with_cached(state, false)
}

pub fn reset_fav_content(media_id: i64, title: &str) -> String {
    fav_content_cache()
        .lock()
        .unwrap_or_else(|error| error.into_inner())
        .remove(&media_id);
    let state = FavContentState {
        media_id,
        page: 1,
        has_more: true,
        title: title.to_string(),
        ..FavContentState::default()
    };
    let snapshot = fav_content_snapshot(&state);
    *fav_content_state().lock().unwrap_or_else(|error| error.into_inner()) = Some(state);
    snapshot
}

pub fn select_fav_folder(media_id: i64, title: &str) -> String {
    if let Some(cached) = fav_content_cache()
        .lock()
        .unwrap_or_else(|error| error.into_inner())
        .get(&media_id)
        .cloned()
    {
        let snapshot = fav_content_snapshot_with_cached(&cached, true);
        *fav_content_state().lock().unwrap_or_else(|error| error.into_inner()) = Some(cached);
        return snapshot;
    }
    reset_fav_content(media_id, title)
}

pub fn fav_content_cached_snapshot(media_id: i64) -> String {
    fav_content_cache()
        .lock()
        .unwrap_or_else(|error| error.into_inner())
        .get(&media_id)
        .map(|state| fav_content_snapshot_with_cached(state, true))
        .unwrap_or_else(|| "null".to_string())
}

pub fn fav_content_url() -> Result<String, String> {
    let guard = fav_content_state().lock().unwrap_or_else(|error| error.into_inner());
    let state = guard.as_ref().ok_or_else(|| "收藏夹内容尚未初始化".to_string())?;
    if !state.has_more || state.media_id <= 0 {
        return Ok(String::new());
    }
    Ok(format!(
        "{}/x/v3/fav/resource/list?media_id={}&pn={}&ps=20&keyword=&order=mtime&type=0&tid=0&platform=web",
        API,
        state.media_id,
        state.page.max(1)
    ))
}

pub fn ingest_fav_content(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("收藏内容解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = object(&root, "data").ok_or_else(|| "接口没有返回收藏内容".to_string())?;
    let list = data.get("medias").and_then(Json::as_array).unwrap_or(&[]);
    let mut guard = fav_content_state().lock().unwrap_or_else(|error| error.into_inner());
    let state = guard.as_mut().ok_or_else(|| "收藏夹内容尚未初始化".to_string())?;
    if state.title.is_empty() {
        state.title = data.path_str(&["info", "title"]).to_string();
    }
    state.total = data.path_i64(&["info", "media_count"]).max(0);
    let mut seen: HashSet<String> = state.items.iter().map(|item| item.video.bvid.clone()).collect();
    for raw in list {
        let Some(video) = VideoLite::from_node(raw) else { continue };
        if !seen.insert(video.bvid.clone()) {
            continue;
        }
        state.items.push(FavItem {
            video,
            fav_time: raw.i64_at("fav_time").max(0),
        });
    }
    let has_more = match data.get("has_more").and_then(Json::as_bool) {
        Some(flag) => flag,
        None => list.len() >= 20,
    };
    state.has_more = has_more && !list.is_empty();
    state.page += 1;
    store_fav_cache(state);
    Ok(fav_content_snapshot(state))
}

pub fn fav_content_snapshot_current() -> String {
    fav_content_state()
        .lock()
        .unwrap_or_else(|error| error.into_inner())
        .as_ref()
        .map(fav_content_snapshot)
        .unwrap_or_else(|| "null".to_string())
}

fn parse_aids_csv(aids_csv: &str) -> Vec<i64> {
    let mut seen = HashSet::new();
    let mut out = Vec::new();
    for part in aids_csv.split(',') {
        if let Ok(aid) = part.trim().parse::<i64>() {
            if aid > 0 && seen.insert(aid) {
                out.push(aid);
            }
        }
    }
    out
}

pub fn fav_batch_del_body(aids_csv: &str, media_id: i64) -> Result<String, String> {
    let csrf = require_write()?;
    if media_id <= 0 {
        return Err("收藏夹编号无效".to_string());
    }
    let aids = parse_aids_csv(aids_csv);
    if aids.is_empty() {
        return Err("请选择要取消收藏的视频".to_string());
    }
    let resources = aids
        .iter()
        .map(|aid| format!("{}:2", aid))
        .collect::<Vec<_>>()
        .join(",");
    Ok(format!(
        "resources={}&media_id={}&platform=web&csrf={}",
        wbi::percent_encode(&resources),
        media_id,
        wbi::percent_encode(&csrf)
    ))
}

pub fn remove_fav_items(aids_csv: &str) -> String {
    let aids: HashSet<i64> = parse_aids_csv(aids_csv).into_iter().collect();
    if aids.is_empty() {
        return fav_content_snapshot_current();
    }
    let mut active_media_id = 0i64;
    let result = {
        let mut guard = fav_content_state().lock().unwrap_or_else(|error| error.into_inner());
        if let Some(state) = guard.as_mut() {
            active_media_id = state.media_id;
            let before = state.items.len();
            state.items.retain(|item| !aids.contains(&item.video.aid));
            let removed = before.saturating_sub(state.items.len()) as i64;
            if removed > 0 {
                state.total = (state.total - removed).max(state.items.len() as i64);
            }
            fav_content_snapshot(state)
        } else {
            "null".to_string()
        }
    };
    if active_media_id > 0 {
        let mut cache = fav_content_cache().lock().unwrap_or_else(|error| error.into_inner());
        if let Some(cached) = cache.get_mut(&active_media_id) {
            let before = cached.items.len();
            cached.items.retain(|item| !aids.contains(&item.video.aid));
            let removed = before.saturating_sub(cached.items.len()) as i64;
            if removed > 0 {
                cached.total = (cached.total - removed).max(cached.items.len() as i64);
            }
        }
    }
    result
}

pub fn remove_fav_item(aid: i64) -> String {
    remove_fav_items(&aid.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::TEST_LOCK;

    #[test]
    fn parses_video_text_and_forward_dynamics() {
        let body = r#"{"code":0,"data":{"has_more":true,"offset":"abc","items":[
            {"id_str":"1","type":"DYNAMIC_TYPE_AV","modules":{"module_author":{"mid":9,"name":"UP","face":"//i0.hdslb.com/a.jpg","pub_time":"昨天 20:15"},"module_dynamic":{"desc":{"text":"新视频来了"},"major":{"type":"MAJOR_TYPE_ARCHIVE","archive":{"aid":7,"bvid":"BV1xx","title":"标题","cover":"//i0.hdslb.com/c.jpg","duration_text":"12:34","stat":{"view":1234}}}}},"module_stat":{"like":{"count":3},"comment":{"count":2},"forward":{"count":1}}},
            {"id_str":"2","type":"DYNAMIC_TYPE_DRAW","modules":{"module_author":{"mid":8,"name":"画师","face":""},"module_dynamic":{"desc":{"text":"图片动态"},"major":{"type":"MAJOR_TYPE_DRAW","draw":{"items":[{"src":"//i0.hdslb.com/1.jpg"},{"src":"//i0.hdslb.com/2.jpg"}]}}}}},
            {"id_str":"3","type":"DYNAMIC_TYPE_FORWARD","modules":{"module_author":{"mid":7,"name":"转发者"},"module_dynamic":{"desc":{"text":"转发理由"}}},"orig":{"id_str":"4","type":"DYNAMIC_TYPE_WORD","modules":{"module_author":{"mid":6,"name":"原作者"},"module_dynamic":{"desc":{"text":"原文"}}}}}
        ]}}"#;
        let _guard = TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        reset_dynamic();
        let snapshot = ingest_dynamic(body).unwrap();
        assert!(snapshot.contains("\"kind\":\"video\""));
        assert!(snapshot.contains("\"kind\":\"image\""));
        assert!(snapshot.contains("\"kind\":\"forward\""));
        assert!(snapshot.contains("https://i0.hdslb.com/1.jpg"));
        assert!(snapshot.contains("\"duration\":754"));
        assert!(snapshot.contains("\"origin\":{\"id\":\"4\""));
        assert!(snapshot.contains("\"has_more\":true"));
    }

    #[test]
    fn history_cursor_and_progress_are_normalized() {
        let body = r#"{"code":0,"data":{"cursor":{"max":99,"view_at":1700,"business":"archive","ps":20},"list":[{"title":"看过","cover":"//i0.hdslb.com/h.jpg","author_name":"UP","author_mid":5,"view_at":1699,"progress":123,"duration":600,"history":{"oid":77,"bvid":"BV1h","cid":88,"part":"P1 第一集"}}]}}"#;
        let _guard = TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        reset_history();
        let snapshot = ingest_history(body).unwrap();
        assert!(snapshot.contains("\"bvid\":\"BV1h\""));
        assert!(snapshot.contains("\"progress\":123"));
        assert!(snapshot.contains("\"part\":\"P1 第一集\""));
        assert!(snapshot.contains("\"has_more\":true"));
        assert!(history_url().unwrap().contains("max=99"));
    }

    #[test]
    fn history_negative_progress_normalizes_to_duration() {
        let body = r#"{"code":0,"data":{"cursor":{"max":0,"view_at":0,"business":"archive","ps":20},"list":[{"title":"看完了","cover":"//i0.hdslb.com/done.jpg","author_name":"UP","author_mid":5,"view_at":1699,"progress":-1,"duration":600,"history":{"oid":78,"bvid":"BV1done","cid":89,"part":""}}]}}"#;
        let _guard = TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        reset_history();
        let snapshot = ingest_history(body).unwrap();
        assert!(snapshot.contains("\"bvid\":\"BV1done\""));
        assert!(snapshot.contains("\"progress\":600"));
    }

    #[test]
    fn later_action_rolls_back_on_failure() {
        let _guard = TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        state::clear_credentials();
        state::set_credentials("sess", "csrf", "42", "ck", "sid").unwrap();
        reset_later_action(7);
        let started = begin_later(7, true).unwrap();
        assert!(started.contains("\"pending\":true"));
        let failed = finish_later(false);
        assert!(failed.contains("\"added\":false"));
        assert!(failed.contains("\"pending\":false"));
        state::clear_credentials();
    }

    #[test]
    fn parses_favourite_folders_with_per_folder_state() {
        let body = r#"{"code":0,"data":{"list":[{"id":1,"title":"默认收藏夹","media_count":12,"fav_state":1,"attr":0},{"id":2,"title":"稍后","media_count":3,"fav_state":0,"attr":0}]}}"#;
        let folders = parse_fav_folders(body).unwrap();
        assert_eq!(folders.len(), 2);
        assert!(folders[0].selected);
        assert!(folders[0].known);
        assert!(!folders[1].selected);
    }

    #[test]
    fn favourite_content_keeps_upper_and_has_more() {
        let body = r#"{"code":0,"data":{"info":{"title":"默认收藏夹","media_count":2},"has_more":true,"medias":[{"id":7,"bvid":"BV1f","title":"收藏视频","cover":"//i0.hdslb.com/f.jpg","duration":300,"upper":{"mid":5,"name":"UP"},"fav_time":1700,"cnt_info":{"play":9}}]}}"#;
        let _guard = TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        reset_fav_content(1, "");
        let snapshot = ingest_fav_content(body).unwrap();
        assert!(snapshot.contains("\"author\":\"UP\""));
        assert!(snapshot.contains("\"has_more\":true"));
        assert!(snapshot.contains("\"total\":2"));
        assert!(snapshot.contains("\"bvid\":\"BV1f\""));
    }

    #[test]
    fn dynamic_parses_comment_oid_type_opus_and_article() {
        let body = r#"{"code":0,"data":{"item":{"id_str":"99001","type":"DYNAMIC_TYPE_ARTICLE","basic":{"comment_id_str":"7788","comment_type":12},"modules":{"module_author":{"mid":15,"name":"专栏作者","face":"//i0.hdslb.com/u.jpg","pub_time":"2026-11-20"},"module_dynamic":{"major":{"type":"MAJOR_TYPE_OPUS","opus":{"title":"长文章标题","pics":[{"url":"//i0.hdslb.com/p1.jpg"}],"content":{"paragraphs":[{"para_type":1,"text":{"nodes":[{"word":{"words":"第一段正文"}}]}},{"para_type":1,"text":{"nodes":[{"word":{"words":"第二段正文"}}]}}]}}}},"module_stat":{"like":{"count":10},"comment":{"count":5},"forward":{"count":2}}}}}}"#;
        let snapshot = parse_dynamic_detail(body).unwrap();
        assert!(snapshot.contains("\"kind\":\"article\""));
        assert!(snapshot.contains("\"title\":\"长文章标题\""));
        assert!(snapshot.contains("\"comment_oid\":7788"));
        assert!(snapshot.contains("\"comment_type\":12"));
        assert!(snapshot.contains("第一段正文\\n第二段正文"));
        assert!(snapshot.contains("https://i0.hdslb.com/p1.jpg"));
    }

    #[test]
    fn fav_cache_and_batch_delete_work() {
        let body = r#"{"code":0,"data":{"info":{"title":"默认","media_count":2},"has_more":false,"medias":[{"id":101,"bvid":"BV1a","title":"视频A","cover":"//i0.hdslb.com/a.jpg","duration":60,"upper":{"mid":1,"name":"UP1"}},{"id":102,"bvid":"BV1b","title":"视频B","cover":"//i0.hdslb.com/b.jpg","duration":90,"upper":{"mid":2,"name":"UP2"}}]}}"#;
        let _guard = TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        state::clear_credentials();
        state::set_credentials("sess", "csrf_tok", "42", "ck", "sid").unwrap();
        reset_fav_content(55, "默认");
        ingest_fav_content(body).unwrap();

        let del_body = fav_batch_del_body("101,102,101", 55).unwrap();
        assert!(del_body.contains("resources=101%3A2%2C102%3A2"));
        assert!(del_body.contains("media_id=55"));
        assert!(del_body.contains("csrf=csrf_tok"));

        reset_fav_content(66, "其它");
        let cached = select_fav_folder(55, "默认");
        assert!(cached.contains("\"cached\":true"));
        assert!(cached.contains("\"bvid\":\"BV1a\""));

        let after_del = remove_fav_items("101");
        assert!(!after_del.contains("\"bvid\":\"BV1a\""));
        assert!(after_del.contains("\"bvid\":\"BV1b\""));
        assert!(fav_content_cached_snapshot(55).contains("\"total\":1"));
        state::clear_credentials();
    }

    #[test]
    fn later_non_paginated_response_clears_has_more() {
        let mut items = Vec::new();
        for idx in 1..=25 {
            items.push(format!(
                "{{\"aid\":{},\"bvid\":\"BV{}\",\"title\":\"T{}\",\"pic\":\"//i0.hdslb.com/x.jpg\",\"duration\":100,\"owner\":{{\"mid\":1,\"name\":\"UP\"}}}}",
                idx, idx, idx
            ));
        }
        let body = format!("{{\"code\":0,\"data\":{{\"count\":25,\"list\":[{}]}}}}", items.join(","));
        let _guard = TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        reset_later_list();
        let snapshot = ingest_later(&body).unwrap();
        assert!(snapshot.contains("\"has_more\":false"));
    }

    #[test]
    fn dynamic_parses_rich_text_node_emojis() {
        let body = r#"{"code":0,"data":{"has_more":false,"offset":"","items":[
            {"id_str":"55","type":"DYNAMIC_TYPE_WORD","modules":{"module_author":{"mid":12,"name":"UPTuber","pub_time":"2026-11-18"},"module_dynamic":{"desc":{"text":"004构型预测[Mygo表情包_Love]","rich_text_nodes":[{"type":"RICH_TEXT_NODE_TYPE_TEXT","text":"004构型预测"},{"type":"RICH_TEXT_NODE_TYPE_EMOJI","text":"[Mygo表情包_Love]","emoji":{"text":"[Mygo表情包_Love]","icon_url":"http://i0.hdslb.com/bfs/emote/mygo_love.png","size":2}}]}}}}
        ]}}"#;
        let _guard = TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        reset_dynamic();
        let snapshot = ingest_dynamic(body).unwrap();
        assert!(snapshot.contains("[Mygo表情包_Love]"));
        assert!(snapshot.contains("https://i0.hdslb.com/bfs/emote/mygo_love.png"));
        assert!(snapshot.contains("\"size\":2"));
    }

    #[test]
    fn dynamic_parses_image_dimensions() {
        let body = r#"{"code":0,"data":{"has_more":false,"offset":"","items":[
            {"id_str":"66","type":"DYNAMIC_TYPE_DRAW","modules":{"module_author":{"mid":1,"name":"DrawUP"},"module_dynamic":{"major":{"type":"MAJOR_TYPE_DRAW","draw":{"items":[{"src":"//i0.hdslb.com/v1.jpg","width":1080,"height":1920}]}}}}},
            {"id_str":"67","type":"DYNAMIC_TYPE_ARTICLE","modules":{"module_author":{"mid":2,"name":"OpusUP"},"module_dynamic":{"major":{"type":"MAJOR_TYPE_OPUS","opus":{"pics":[{"url":"//i0.hdslb.com/v2.jpg","img_width":750,"img_height":3000}]}}}}}
        ]}}"#;
        let _guard = TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        reset_dynamic();
        let snapshot = ingest_dynamic(body).unwrap();
        assert!(snapshot.contains("\"image_items\":[{\"url\":\"https://i0.hdslb.com/v1.jpg\",\"width\":1080,\"height\":1920}]"));
        assert!(snapshot.contains("\"image_items\":[{\"url\":\"https://i0.hdslb.com/v2.jpg\",\"width\":750,\"height\":3000}]"));
    }

    #[test]
    fn dynamic_parses_structured_opus_blocks_and_article_id() {
        let url = dynamic_detail_url("991").unwrap();
        assert!(url.contains("opusBigCover"));
        let body = r#"{"code":0,"data":{"item":{"id_str":"991","type":"DYNAMIC_TYPE_ARTICLE","basic":{"comment_id_str":"54034924","comment_type":12},"modules":{"module_author":{"mid":15,"name":"专栏作者","face":"//i0.hdslb.com/u.jpg","pub_time":"2026-11-20"},"module_dynamic":{"major":{"type":"MAJOR_TYPE_OPUS","opus":{"title":"深度解析","jump_url":"//www.bilibili.com/read/cv54034924","content":{"paragraphs":[{"para_type":1,"text":{"nodes":[{"word":{"words":"一、背景介绍","font_size":22,"style":{"bold":true}}}]}},{"para_type":4,"text":{"nodes":[{"word":{"words":"引用一句原话"}}]}},{"para_type":3},{"para_type":5,"list":{"style":1,"items":[{"nodes":[{"word":{"words":"第一条"}}]},{"nodes":[{"word":{"words":"第二条"}}]}]}},{"para_type":2,"pic":{"pics":[{"url":"//i0.hdslb.com/fig1.jpg","width":1200,"height":800}]}},{"para_type":6,"link_card":{"card":{"ugc":{"aid":9001,"bvid":"BV1ugc","title":"关联视频","cover":"//i0.hdslb.com/v.jpg","duration_text":"05:10","owner":{"mid":15,"name":"专栏作者"}}}}}]}}}}}}}}"#;
        let snapshot = parse_dynamic_detail(body).unwrap();
        assert!(snapshot.contains("\"article_id\":54034924"));
        assert!(snapshot.contains("\"kind\":\"heading\""));
        assert!(snapshot.contains("\"kind\":\"quote\""));
        assert!(snapshot.contains("\"kind\":\"divider\""));
        assert!(snapshot.contains("\"kind\":\"list\""));
        assert!(snapshot.contains("1. 第一条\\n2. 第二条"));
        assert!(snapshot.contains("\"kind\":\"image\""));
        assert!(snapshot.contains("\"kind\":\"video\""));
        assert!(snapshot.contains("\"bvid\":\"BV1ugc\""));
    }

    #[test]
    fn article_view_parses_legacy_html_and_opus_payloads() {
        let html_json = r#"{"code":0,"data":{"id":334455,"title":"旧版专栏","banner_url":"//i0.hdslb.com/banner.jpg","publish_time":1700000000,"author":{"mid":88,"name":"作者A","face":"//i0.hdslb.com/f.jpg"},"stats":{"like":12,"reply":3,"share":1},"content":"<h2>小节标题</h2><p>正文&amp;细节<br>第二行</p><blockquote>引文&ldquo;测试&rdquo;</blockquote><figure><img data-src=\"//i0.hdslb.com/inline.png\" width=\"1000\" height=\"600\"><figcaption>图注说明</figcaption></figure><hr><ul><li>列表甲</li><li>列表乙</li></ul>"}}"#;
        let parsed = parse_article_detail(334455, html_json).unwrap();
        assert!(parsed.contains("\"article_id\":334455"));
        assert!(parsed.contains("\"comment_oid\":334455"));
        assert!(parsed.contains("\"comment_type\":12"));
        assert!(parsed.contains("\"title\":\"旧版专栏\""));
        assert!(parsed.contains("https://i0.hdslb.com/banner.jpg"));
        assert!(parsed.contains("\"kind\":\"heading\",\"text\":\"小节标题\""));
        assert!(parsed.contains("正文&细节\\n第二行"));
        assert!(parsed.contains("引文“测试”"));
        assert!(parsed.contains("https://i0.hdslb.com/inline.png"));
        assert!(parsed.contains("\"kind\":\"divider\""));
        assert!(parsed.contains("• 列表甲\\n• 列表乙"));

        let ssr_html = r#"<!doctype html><html><script>window.__INITIAL_STATE__={"detail":{"basic":{"comment_id_str":"778899","comment_type":12},"modules":[{"module_type":"MODULE_TYPE_TITLE","module_title":{"text":"SSR专栏"}},{"module_type":"MODULE_TYPE_AUTHOR","module_author":{"mid":99,"name":"SSR作者","face":"//i0.hdslb.com/a.jpg","pub_time":"2026-11-22"}},{"module_type":"MODULE_TYPE_CONTENT","module_content":{"paragraphs":[{"para_type":1,"text":{"nodes":[{"word":{"words":"SSR正文内容"}}]}}]}}]}};</script></html>"#;
        let ssr_parsed = parse_article_detail(778899, ssr_html).unwrap();
        assert!(ssr_parsed.contains("\"title\":\"SSR专栏\""));
        assert!(ssr_parsed.contains("\"author\":\"SSR作者\""));
        assert!(ssr_parsed.contains("SSR正文内容"));
    }

    #[test]
    fn dynamic_word_with_null_article_field_stays_text() {
        let body = r#"{"code":0,"data":{"has_more":false,"offset":"","items":[
            {"id_str":"881","type":"DYNAMIC_TYPE_WORD","basic":{"comment_id_str":"881","comment_type":17},"modules":{"module_author":{"mid":12,"name":"作者"},"module_dynamic":{"desc":{"text":"纯文字动态"},"major":{"type":"MAJOR_TYPE_OPUS","article":null,"opus":{"jump_url":"//www.bilibili.com/opus/881","summary":{"text":"纯文字动态"}}}}}},
            {"id_str":"882","type":"DYNAMIC_TYPE_DRAW","basic":{"comment_id_str":"552","comment_type":11},"modules":{"module_author":{"mid":13,"name":"画师"},"module_dynamic":{"major":{"type":"MAJOR_TYPE_OPUS","article":null,"opus":{"title":"图集小标题","jump_url":"//www.bilibili.com/opus/882","pics":[{"url":"//i0.hdslb.com/p.jpg"}]}}}}}
        ]}}"#;
        let _guard = TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        reset_dynamic();
        let snapshot = ingest_dynamic(body).unwrap();
        assert!(snapshot.contains("\"id\":\"881\",\"kind\":\"text\""));
        assert!(snapshot.contains("\"id\":\"882\",\"kind\":\"image\""));
    }

    #[test]
    fn dynamic_video_parses_danmaku_pub_time_and_hot_badge() {
        let body = r#"{"code":0,"data":{"has_more":false,"offset":"","items":[
            {"id_str":"910","type":"DYNAMIC_TYPE_AV","modules":{
                "module_author":{"mid":42,"name":"科技UP","face":"//i0.hdslb.com/u.jpg","pub_time":"50分钟前","pub_ts":1795580000},
                "module_dynamic":{"major":{"type":"MAJOR_TYPE_ARCHIVE","archive":{"aid":555,"bvid":"BV1dynHot","title":"测试动态视频","cover":"//i0.hdslb.com/c.jpg","duration_text":"08:12","badge":{"text":"热门"},"stat":{"play":"5.2万","danmaku":"1.4万"}}}}
            }}
        ]}}"#;
        let _guard = TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        reset_dynamic();
        let snapshot = ingest_dynamic(body).unwrap();
        let doc = json::parse(&snapshot).unwrap();
        let items = doc.get("items").and_then(Json::as_array).unwrap();
        assert_eq!(items.len(), 1);
        let video = items[0].get("video").unwrap();
        assert_eq!(video.i64_at("play"), 52_000);
        assert_eq!(video.i64_at("danmaku"), 14_000);
        assert_eq!(video.i64_at("published_at"), 1795580000);
        assert_eq!(video.str_at("publish_time_text"), "50分钟前");
        assert_eq!(video.str_at("badge_text"), "热门");
        assert_eq!(video.bool_at("is_popular"), true);
    }

    #[test]
    fn space_dynamic_url_and_parser_work() {
        assert!(space_dynamic_url(0, "").is_err());
        let first_url = space_dynamic_url(946974, "").unwrap();
        assert!(first_url.contains("/x/polymer/web-dynamic/v1/feed/space"));
        assert!(first_url.contains("host_mid=946974"));
        let next_url = space_dynamic_url(946974, "12345_67").unwrap();
        assert!(next_url.contains("offset=12345_67"));

        let body = r#"{"code":0,"data":{"has_more":true,"offset":"98765","items":[
            {"id_str":"201","type":"DYNAMIC_TYPE_WORD","modules":{"module_author":{"mid":946974,"name":"影视飓风","pub_time":"2小时前"},"module_dynamic":{"desc":{"text":"今天准备拍一期新片"}}}},
            {"id_str":"201","type":"DYNAMIC_TYPE_WORD","modules":{"module_author":{"mid":946974,"name":"影视飓风"},"module_dynamic":{"desc":{"text":"重复条目应去重"}}}}
        ]}}"#;
        let parsed = parse_space_dynamic(body).unwrap();
        let doc = json::parse(&parsed).unwrap();
        assert_eq!(doc.str_at("offset"), "98765");
        assert_eq!(doc.bool_at("has_more"), true);
        let items = doc.get("items").and_then(Json::as_array).unwrap();
        assert_eq!(items.len(), 1);
        assert_eq!(items[0].str_at("id"), "201");
        assert_eq!(items[0].i64_at("author_mid"), 946974);
    }

    #[test]
    fn dynamic_parses_additional_ugc_video_and_pub_location_without_changing_kind() {
        let body = r#"{
            "code": 0,
            "data": {
                "item": {
                    "id_str": "1277798795474632705",
                    "type": "DYNAMIC_TYPE_DRAW",
                    "basic": { "comment_type": 11, "comment_id_str": "417656101" },
                    "modules": {
                        "module_author": {
                            "mid": 15832838,
                            "name": "喜欢就买JustBuy",
                            "pub_time": "2026年12月04日 09:51",
                            "pub_location_text": "发布于 广东"
                        },
                        "module_dynamic": {
                            "desc": { "text": "周末分享" },
                            "major": {
                                "type": "MAJOR_TYPE_DRAW",
                                "draw": { "items": [{ "src": "//i0.hdslb.com/p1.jpg", "width": 1000, "height": 800 }] }
                            },
                            "additional": {
                                "type": "ADDITIONAL_TYPE_UGC",
                                "ugc": {
                                    "id_str": "117722620953793",
                                    "title": "最如鱼得水的轻薄办公本 联想 瑞天 14 新品速览",
                                    "jump_url": "//www.bilibili.com/video/BV18tkCzwEBq",
                                    "cover": "http://i0.hdslb.com/bfs/archive/d87e.jpg",
                                    "duration": "06:47",
                                    "stat": { "play": "6789", "danmaku": "12" }
                                }
                            }
                        },
                        "module_stat": { "like": { "count": 106 }, "comment": { "count": 22 }, "forward": { "count": 0 } }
                    }
                }
            }
        }"#;
        let out = parse_dynamic_detail(body).unwrap();
        let doc = json::parse(&out).unwrap();
        let item = doc.get("item").unwrap();
        assert_eq!(item.str_at("kind"), "image");
        assert_eq!(item.str_at("location"), "发布于 广东");
        assert_eq!(item.i64_at("comment_oid"), 417656101);
        assert_eq!(item.i64_at("comment_type"), 11);
        let vid = item.get("video").unwrap();
        assert_eq!(vid.str_at("bvid"), "BV18tkCzwEBq");
        assert_eq!(vid.i64_at("aid"), 117722620953793);
        assert_eq!(vid.i64_at("duration"), 407);
        assert_eq!(vid.i64_at("play"), 6789);
        assert_eq!(vid.i64_at("danmaku"), 12);
    }
}
