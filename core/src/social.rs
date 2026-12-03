//! Account interactions: like/unlike, follow, favorite, coin and comment like.
//!
//! Rust owns the confirmed/desired/pending state and request parameters. UIKit
//! sends the form body, then reports the server outcome; it never promotes a
//! local toggle to "confirmed" on its own.

use std::collections::BTreeMap;
use std::sync::Mutex;

use crate::json::{self, quote, Json};
use crate::state;
use crate::wbi;

#[derive(Clone, Debug)]
struct Toggle {
    confirmed: bool,
    desired: bool,
    pending: bool,
    count: i64,
}

impl Toggle {
    fn new(confirmed: bool, count: i64) -> Self {
        Toggle { confirmed, desired: confirmed, pending: false, count }
    }
}

#[derive(Clone, Debug)]
struct CommentLike {
    liked: bool,
    desired: bool,
    hated: bool,
    desired_hated: bool,
    pending: bool,
    count: i64,
}

#[derive(Clone, Debug)]
struct Social {
    bvid: String,
    aid: i64,
    mid: i64,
    like: Toggle,
    follow: Toggle,
    favorite: Toggle,
    coin_given: i64,
    coin_limit: i64,
    coin_pending: bool,
    coin_count: i64,
    share_count: i64,
    followers: i64,
    comments: BTreeMap<i64, CommentLike>,
}

impl Default for Social {
    fn default() -> Self {
        Social {
            bvid: String::new(),
            aid: 0,
            mid: 0,
            like: Toggle::new(false, 0),
            follow: Toggle::new(false, 0),
            favorite: Toggle::new(false, 0),
            coin_given: 0,
            coin_limit: 2,
            coin_pending: false,
            coin_count: 0,
            share_count: 0,
            followers: 0,
            comments: BTreeMap::new(),
        }
    }
}

const MAX_CACHED_SOCIAL: usize = 8;

struct SocialStore {
    states: BTreeMap<String, Social>,
    order: Vec<String>,
    active: String,
    fallback: Social,
}

impl Default for SocialStore {
    fn default() -> Self {
        SocialStore {
            states: BTreeMap::new(),
            order: Vec::new(),
            active: String::new(),
            fallback: Social::default(),
        }
    }
}

impl SocialStore {
    fn touch(&mut self, key: &str) {
        if key.is_empty() { return; }
        self.order.retain(|item| item != key);
        self.order.push(key.to_string());
        while self.order.len() > MAX_CACHED_SOCIAL {
            let oldest = self.order.remove(0);
            if oldest != key {
                self.states.remove(&oldest);
            }
        }
    }

    fn current_mut(&mut self) -> &mut Social {
        let key = self.active.clone();
        if key.is_empty() {
            return &mut self.fallback;
        }
        self.states.entry(key).or_insert_with(Social::default)
    }

    fn current_ref(&self) -> &Social {
        if self.active.is_empty() {
            return &self.fallback;
        }
        self.states.get(&self.active).unwrap_or(&self.fallback)
    }

    fn for_bvid_mut(&mut self, bvid: &str) -> &mut Social {
        let clean = bvid.trim();
        if clean.is_empty() {
            return self.current_mut();
        }
        let key = clean.to_string();
        if !self.states.contains_key(&key) {
            let mut s = Social::default();
            s.bvid = key.clone();
            self.states.insert(key.clone(), s);
        }
        self.touch(&key);
        self.states.get_mut(&key).unwrap()
    }

    fn for_bvid_ref(&self, bvid: &str) -> Option<&Social> {
        let clean = bvid.trim();
        if clean.is_empty() {
            return Some(self.current_ref());
        }
        self.states.get(clean)
    }
}

static SOCIAL_STORE: Mutex<Option<SocialStore>> = Mutex::new(None);

fn with_store<R>(f: impl FnOnce(&mut SocialStore) -> R) -> R {
    let mut guard = SOCIAL_STORE.lock().unwrap_or_else(|error| error.into_inner());
    let store = guard.get_or_insert_with(SocialStore::default);
    f(store)
}

fn with_bvid_mut<R>(bvid: &str, f: impl FnOnce(&mut Social) -> R) -> R {
    with_store(|store| f(store.for_bvid_mut(bvid)))
}

fn api_error(root: &Json) -> Option<String> {
    let code = root.i64_at("code");
    if code == 0 {
        return None;
    }
    Some(error_for_code(code, root.str_at("message")))
}

pub fn error_for_code(code: i64, message: &str) -> String {
    match code {
        -101 => "登录已失效，请重新扫码".to_string(),
        -111 => "安全校验失败，请重试".to_string(),
        -400 => "操作参数有误，请重试".to_string(),
        -403 => "没有权限执行该操作".to_string(),
        -404 => "内容不存在或已删除".to_string(),
        -412 => "请求过于频繁，请稍后再试".to_string(),
        -10403 => "当前账号没有权限".to_string(),
        12002 => "评论区已关闭".to_string(),
        12006 => "评论不存在或已删除".to_string(),
        12009 => "评论内容包含敏感信息".to_string(),
        12015 => "触发风控限制，需要验证".to_string(),
        12016 => "评论内容包含敏感信息".to_string(),
        12022 => "评论已被删除".to_string(),
        12025 => "评论字数过多".to_string(),
        12035 => "当前账号已被 UP 主限制评论".to_string(),
        12051 => "请勿发送重复评论".to_string(),
        12052 => "评论内容过长".to_string(),
        34005 => "硬币不足".to_string(),
        34006 => "已经投过币了".to_string(),
        34007 => "不能给自己的视频投币".to_string(),
        22001 => "评论已删除".to_string(),
        22002 => "评论不可见".to_string(),
        22003 => "回复的评论不存在".to_string(),
        22004 => "评论内容为空".to_string(),
        22005 => "评论包含敏感内容".to_string(),
        22006 => "评论发送过于频繁".to_string(),
        22007 => "评论被折叠".to_string(),
        22008 => "评论被删除".to_string(),
        22009 => "评论被拉黑".to_string(),
        22010 => "评论被限制".to_string(),
        22011 => "评论被审核".to_string(),
        22012 => "评论被关闭".to_string(),
        22013 => "评论被隐藏".to_string(),
        22014 => "评论被屏蔽".to_string(),
        22015 => "评论被折叠".to_string(),
        _ => {
            if message.is_empty() {
                "操作失败，请稍后重试".to_string()
            } else {
                message.to_string()
            }
        }
    }
}

pub fn is_risk_control_code(code: i64) -> bool {
    matches!(code, -412 | 12015 | 12025 | 12035 | 12051 | 22006 | 22009 | 22010 | 22014)
}

fn form(pairs: &[(&str, String)]) -> String {
    pairs
        .iter()
        .map(|(key, value)| format!("{}={}", wbi::percent_encode(key), wbi::percent_encode(value)))
        .collect::<Vec<_>>()
        .join("&")
}

fn csrf() -> Result<String, String> {
    let token = state::csrf_token();
    if token.is_empty() {
        return Err("登录已失效，请重新扫码".to_string());
    }
    Ok(token)
}

fn require_login() -> Result<(), String> {
    if state::logged_in() {
        Ok(())
    } else {
        Err("请先登录".to_string())
    }
}

fn require_write_session() -> Result<(), String> {
    require_login()?;
    if !state::has_csrf() {
        return Err("登录凭据不完整，请重新扫码登录".to_string());
    }
    Ok(())
}

fn csrf_for_slot(slot: usize) -> Result<String, String> {
    let slot = state::validate_slot(slot)?;
    let token = state::csrf_token_for_slot(slot);
    if token.is_empty() {
        return Err("所选账号登录已失效，请重新扫码".to_string());
    }
    Ok(token)
}

fn require_write_session_for_slot(slot: usize) -> Result<(), String> {
    let slot = state::validate_slot(slot)?;
    if !state::logged_in_for_slot(slot) {
        return Err("所选账号未登录或已失效".to_string());
    }
    if !state::has_csrf_for_slot(slot) {
        return Err("所选账号凭据不完整，请重新扫码".to_string());
    }
    Ok(())
}

pub fn reset(bvid: &str, aid: i64, mid: i64, like_count: i64) -> String {
    reset_with_counts(bvid, aid, mid, like_count, 0, 0, 0)
}

pub fn reset_with_counts(
    bvid: &str,
    aid: i64,
    mid: i64,
    like_count: i64,
    coin_count: i64,
    favorite_count: i64,
    share_count: i64,
) -> String {
    let key = bvid.trim().to_string();
    let fresh = Social {
        bvid: key.clone(),
        aid,
        mid,
        like: Toggle::new(false, like_count.max(0)),
        favorite: Toggle::new(false, favorite_count.max(0)),
        coin_count: coin_count.max(0),
        share_count: share_count.max(0),
        ..Social::default()
    };
    let snap = snapshot_json(&fresh);
    with_store(|store| {
        if key.is_empty() {
            store.fallback = fresh;
            store.active.clear();
        } else {
            store.states.insert(key.clone(), fresh);
            store.touch(&key);
            store.active = key;
        }
    });
    snap
}

fn snapshot_json(social: &Social) -> String {
    let mut out = String::from("{\"version\":1,\"bvid\":");
    out.push_str(&quote(&social.bvid));
    out.push_str(",\"aid\":");
    out.push_str(&social.aid.to_string());
    out.push_str(",\"mid\":");
    out.push_str(&social.mid.to_string());
    out.push_str(",\"like\":{\"liked\":");
    out.push_str(if social.like.confirmed { "true" } else { "false" });
    out.push_str(",\"desired\":");
    out.push_str(if social.like.desired { "true" } else { "false" });
    out.push_str(",\"pending\":");
    out.push_str(if social.like.pending { "true" } else { "false" });
    out.push_str(",\"count\":");
    out.push_str(&social.like.count.to_string());
    out.push_str("},\"follow\":{\"followed\":");
    out.push_str(if social.follow.confirmed { "true" } else { "false" });
    out.push_str(",\"desired\":");
    out.push_str(if social.follow.desired { "true" } else { "false" });
    out.push_str(",\"pending\":");
    out.push_str(if social.follow.pending { "true" } else { "false" });
    out.push_str("},\"favorite\":{\"favorited\":");
    out.push_str(if social.favorite.confirmed { "true" } else { "false" });
    out.push_str(",\"desired\":");
    out.push_str(if social.favorite.desired { "true" } else { "false" });
    out.push_str(",\"pending\":");
    out.push_str(if social.favorite.pending { "true" } else { "false" });
    out.push_str(",\"count\":");
    out.push_str(&social.favorite.count.to_string());
    out.push_str("},\"coin\":{\"given\":");
    out.push_str(&social.coin_given.to_string());
    out.push_str(",\"limit\":");
    out.push_str(&social.coin_limit.to_string());
    out.push_str(",\"pending\":");
    out.push_str(if social.coin_pending { "true" } else { "false" });
    out.push_str(",\"count\":");
    out.push_str(&social.coin_count.to_string());
    out.push_str("},\"share_count\":");
    out.push_str(&social.share_count.to_string());
    out.push_str(",\"followers\":");
    out.push_str(&social.followers.to_string());
    out.push_str(",\"comments\":{");
    let mut first = true;
    for (rpid, comment) in &social.comments {
        if !first { out.push(','); }
        first = false;
        out.push_str(&format!("\"{}\":{{\"liked\":", rpid));
        out.push_str(if comment.liked { "true" } else { "false" });
        out.push_str(",\"hated\":");
        out.push_str(if comment.hated { "true" } else { "false" });
        out.push_str(",\"pending\":");
        out.push_str(if comment.pending { "true" } else { "false" });
        out.push_str(",\"count\":");
        out.push_str(&comment.count.to_string());
        out.push('}');
    }
    out.push_str("}}");
    out
}

pub fn snapshot() -> String {
    snapshot_for("")
}

pub fn snapshot_for(bvid: &str) -> String {
    with_store(|store| {
        if let Some(s) = store.for_bvid_ref(bvid) {
            snapshot_json(s)
        } else {
            let mut empty = Social::default();
            empty.bvid = bvid.trim().to_string();
            snapshot_json(&empty)
        }
    })
}

pub fn ingest_archive(body: &str) -> Result<String, String> {
    ingest_archive_for("", body)
}

pub fn ingest_archive_for(bvid: &str, body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("互动状态解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = root.get("data").ok_or_else(|| "互动状态为空".to_string())?;
    Ok(with_bvid_mut(bvid, |social| {
        social.like.confirmed = data.bool_at("like");
        social.like.desired = social.like.confirmed;
        social.favorite.confirmed = data.bool_at("favorite");
        social.favorite.desired = social.favorite.confirmed;
        social.follow.confirmed = data.bool_at("attention");
        social.follow.desired = social.follow.confirmed;
        social.coin_given = data.i64_at("coin").clamp(0, social.coin_limit);
        snapshot_json(social)
    }))
}

pub fn ingest_coins(body: &str) -> Result<String, String> {
    ingest_coins_for("", body)
}

pub fn ingest_coins_for(bvid: &str, body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("投币状态解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = root.get("data").ok_or_else(|| "投币状态为空".to_string())?;
    Ok(with_bvid_mut(bvid, |social| {
        social.coin_given = data.i64_at("multiply").clamp(0, social.coin_limit);
        snapshot_json(social)
    }))
}

pub fn ingest_relation(body: &str) -> Result<String, String> {
    ingest_relation_for("", body)
}

pub fn ingest_relation_for(bvid: &str, body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("关注状态解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = root.get("data").ok_or_else(|| "关注状态为空".to_string())?;
    let attribute = data.i64_at("attribute");
    Ok(with_bvid_mut(bvid, |social| {
        social.follow.confirmed = attribute == 2 || attribute == 6;
        social.follow.desired = social.follow.confirmed;
        if data.i64_at("follower") > 0 {
            social.followers = data.i64_at("follower");
        }
        snapshot_json(social)
    }))
}

pub fn ingest_followers(body: &str) -> Result<String, String> {
    ingest_followers_for("", body)
}

pub fn ingest_followers_for(bvid: &str, body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("粉丝数解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = root.get("data").ok_or_else(|| "粉丝数为空".to_string())?;
    Ok(with_bvid_mut(bvid, |social| {
        social.followers = data.i64_at("follower");
        snapshot_json(social)
    }))
}

pub fn ingest_favoured(body: &str) -> Result<String, String> {
    ingest_favoured_for("", body)
}

pub fn ingest_favoured_for(bvid: &str, body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("收藏状态解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = root.get("data").ok_or_else(|| "收藏状态为空".to_string())?;
    Ok(with_bvid_mut(bvid, |social| {
        social.favorite.confirmed = data.bool_at("favoured");
        social.favorite.desired = social.favorite.confirmed;
        snapshot_json(social)
    }))
}

pub fn begin_like(desired: bool) -> Result<String, String> {
    begin_like_for("", desired)
}

pub fn begin_like_for(bvid: &str, desired: bool) -> Result<String, String> {
    require_write_session()?;
    Ok(with_bvid_mut(bvid, |social| {
        if social.like.pending || social.like.confirmed == desired {
            return snapshot_json(social);
        }
        social.like.desired = desired;
        social.like.pending = true;
        snapshot_json(social)
    }))
}

pub fn finish_like(success: bool) -> Result<String, String> {
    finish_like_for("", success)
}

pub fn finish_like_for(bvid: &str, success: bool) -> Result<String, String> {
    Ok(with_bvid_mut(bvid, |social| {
        if !social.like.pending {
            return snapshot_json(social);
        }
        social.like.pending = false;
        if success {
            let was = social.like.confirmed;
            social.like.confirmed = social.like.desired;
            if was != social.like.confirmed {
                social.like.count += if social.like.confirmed { 1 } else { -1 };
                social.like.count = social.like.count.max(0);
            }
        } else {
            social.like.desired = social.like.confirmed;
        }
        snapshot_json(social)
    }))
}

pub fn begin_follow(desired: bool) -> Result<String, String> {
    begin_follow_for("", desired)
}

pub fn begin_follow_for(bvid: &str, desired: bool) -> Result<String, String> {
    require_write_session()?;
    Ok(with_bvid_mut(bvid, |social| {
        if social.follow.pending || social.follow.confirmed == desired {
            return snapshot_json(social);
        }
        social.follow.desired = desired;
        social.follow.pending = true;
        snapshot_json(social)
    }))
}

pub fn finish_follow(success: bool) -> Result<String, String> {
    finish_follow_for("", success)
}

pub fn finish_follow_for(bvid: &str, success: bool) -> Result<String, String> {
    Ok(with_bvid_mut(bvid, |social| {
        if !social.follow.pending {
            return snapshot_json(social);
        }
        social.follow.pending = false;
        if success {
            let was = social.follow.confirmed;
            social.follow.confirmed = social.follow.desired;
            if was != social.follow.confirmed {
                social.followers += if social.follow.confirmed { 1 } else { -1 };
                social.followers = social.followers.max(0);
            }
        } else {
            social.follow.desired = social.follow.confirmed;
        }
        snapshot_json(social)
    }))
}

pub fn begin_favorite(desired: bool) -> Result<String, String> {
    begin_favorite_for("", desired)
}

pub fn begin_favorite_for(bvid: &str, desired: bool) -> Result<String, String> {
    require_write_session()?;
    Ok(with_bvid_mut(bvid, |social| {
        if social.favorite.pending || social.favorite.confirmed == desired {
            return snapshot_json(social);
        }
        social.favorite.desired = desired;
        social.favorite.pending = true;
        snapshot_json(social)
    }))
}

pub fn finish_favorite(success: bool) -> Result<String, String> {
    finish_favorite_for("", success)
}

pub fn finish_favorite_for(bvid: &str, success: bool) -> Result<String, String> {
    Ok(with_bvid_mut(bvid, |social| {
        if !social.favorite.pending {
            return snapshot_json(social);
        }
        social.favorite.pending = false;
        if success {
            if social.favorite.desired && !social.favorite.confirmed {
                social.favorite.count += 1;
            } else if !social.favorite.desired && social.favorite.confirmed && social.favorite.count > 0 {
                social.favorite.count -= 1;
            }
            social.favorite.confirmed = social.favorite.desired;
        } else {
            social.favorite.desired = social.favorite.confirmed;
        }
        snapshot_json(social)
    }))
}

pub fn begin_coin(count: i64) -> Result<String, String> {
    begin_coin_for("", count)
}

pub fn begin_coin_for(bvid: &str, count: i64) -> Result<String, String> {
    require_write_session()?;
    with_bvid_mut(bvid, |social| {
        let count = count.clamp(1, social.coin_limit);
        if social.coin_pending || count > social.coin_limit - social.coin_given {
            return Err("投币数量超过可用上限".to_string());
        }
        social.coin_pending = true;
        Ok(snapshot_json(social))
    })
}

pub fn finish_coin(success: bool, count: i64) -> Result<String, String> {
    finish_coin_for("", success, count)
}

pub fn finish_coin_for(bvid: &str, success: bool, count: i64) -> Result<String, String> {
    Ok(with_bvid_mut(bvid, |social| {
        if !social.coin_pending {
            return snapshot_json(social);
        }
        social.coin_pending = false;
        if success {
            let before = social.coin_given;
            let after = (before + count.clamp(0, social.coin_limit)).min(social.coin_limit);
            let delta = (after - before).max(0);
            social.coin_given = after;
            social.coin_count += delta;
        }
        snapshot_json(social)
    }))
}

pub fn begin_comment_like(rpid: i64, desired: bool, count: i64) -> Result<String, String> {
    require_write_session()?;
    if rpid <= 0 {
        return Err("评论不存在".to_string());
    }
    Ok(with_store(|store| {
        let social = store.current_mut();
        let entry = social.comments.entry(rpid).or_insert(CommentLike {
            liked: !desired,
            desired: !desired,
            hated: false,
            desired_hated: false,
            pending: false,
            count: count.max(0),
        });
        if entry.pending || entry.liked == desired {
            return snapshot_json(social);
        }
        entry.desired = desired;
        entry.pending = true;
        snapshot_json(social)
    }))
}

fn finish_comment_like_on(social: &mut Social, rpid: i64, success: bool) -> String {
    if let Some(entry) = social.comments.get_mut(&rpid) {
        if !entry.pending {
            return snapshot_json(social);
        }
        entry.pending = false;
        if success {
            let was = entry.liked;
            entry.liked = entry.desired;
            if was != entry.liked {
                entry.count += if entry.liked { 1 } else { -1 };
                entry.count = entry.count.max(0);
            }
            if entry.liked {
                entry.hated = false;
                entry.desired_hated = false;
            }
        } else {
            entry.desired = entry.liked;
        }
    }
    snapshot_json(social)
}

pub fn finish_comment_like(rpid: i64, success: bool) -> Result<String, String> {
    Ok(with_store(|store| {
        if store.current_ref().comments.contains_key(&rpid) {
            return finish_comment_like_on(store.current_mut(), rpid, success);
        }
        for s in store.states.values_mut() {
            if s.comments.contains_key(&rpid) {
                return finish_comment_like_on(s, rpid, success);
            }
        }
        if store.fallback.comments.contains_key(&rpid) {
            return finish_comment_like_on(&mut store.fallback, rpid, success);
        }
        snapshot_json(store.current_ref())
    }))
}

pub fn begin_comment_hate(rpid: i64, desired: bool, liked: bool, count: i64) -> Result<String, String> {
    require_write_session()?;
    if rpid <= 0 {
        return Err("评论不存在".to_string());
    }
    Ok(with_store(|store| {
        let social = store.current_mut();
        let entry = social.comments.entry(rpid).or_insert(CommentLike {
            liked,
            desired: liked,
            hated: !desired,
            desired_hated: !desired,
            pending: false,
            count: count.max(0),
        });
        if entry.pending || entry.hated == desired {
            return snapshot_json(social);
        }
        entry.desired_hated = desired;
        entry.pending = true;
        snapshot_json(social)
    }))
}

fn finish_comment_hate_on(social: &mut Social, rpid: i64, success: bool) -> String {
    if let Some(entry) = social.comments.get_mut(&rpid) {
        if !entry.pending {
            return snapshot_json(social);
        }
        entry.pending = false;
        if success {
            entry.hated = entry.desired_hated;
            if entry.hated && entry.liked {
                entry.liked = false;
                entry.desired = false;
                entry.count = (entry.count - 1).max(0);
            }
        } else {
            entry.desired_hated = entry.hated;
        }
    }
    snapshot_json(social)
}

pub fn finish_comment_hate(rpid: i64, success: bool) -> Result<String, String> {
    Ok(with_store(|store| {
        if store.current_ref().comments.contains_key(&rpid) {
            return finish_comment_hate_on(store.current_mut(), rpid, success);
        }
        for s in store.states.values_mut() {
            if s.comments.contains_key(&rpid) {
                return finish_comment_hate_on(s, rpid, success);
            }
        }
        if store.fallback.comments.contains_key(&rpid) {
            return finish_comment_hate_on(&mut store.fallback, rpid, success);
        }
        snapshot_json(store.current_ref())
    }))
}

pub fn comment_state(rpid: i64) -> String {
    with_store(|store| {
        let found = store.current_ref().comments.get(&rpid)
            .or_else(|| store.states.values().find_map(|s| s.comments.get(&rpid)))
            .or_else(|| store.fallback.comments.get(&rpid));
        if let Some(entry) = found {
            format!(
                "{{\"rpid\":{},\"liked\":{},\"hated\":{},\"pending\":{},\"count\":{}}}",
                rpid,
                if entry.liked { "true" } else { "false" },
                if entry.hated { "true" } else { "false" },
                if entry.pending { "true" } else { "false" },
                entry.count
            )
        } else {
            format!("{{\"rpid\":{},\"liked\":false,\"hated\":false,\"pending\":false,\"count\":0}}", rpid)
        }
    })
}

pub fn like_body(bvid: &str, like: bool) -> Result<String, String> {
    require_write_session()?;
    let csrf = csrf()?;
    Ok(form(&[
        ("bvid", bvid.to_string()),
        ("like", if like { "1" } else { "2" }.to_string()),
        ("csrf", csrf),
    ]))
}

pub fn coin_body(bvid: &str, multiply: i64) -> Result<String, String> {
    require_write_session()?;
    if !(1..=2).contains(&multiply) {
        return Err("投币数量必须是 1 或 2".to_string());
    }
    let csrf = csrf()?;
    Ok(form(&[
        ("bvid", bvid.to_string()),
        ("multiply", multiply.to_string()),
        ("select_like", "0".to_string()),
        ("csrf", csrf),
    ]))
}

pub fn fav_body(aid: i64, add: &str, del: &str) -> Result<String, String> {
    require_write_session()?;
    if aid <= 0 || (add.is_empty() && del.is_empty()) {
        return Err("请选择收藏夹".to_string());
    }
    let csrf = csrf()?;
    Ok(form(&[
        ("rid", aid.to_string()),
        ("type", "2".to_string()),
        ("add_media_ids", add.to_string()),
        ("del_media_ids", del.to_string()),
        ("csrf", csrf),
    ]))
}

pub fn follow_body(mid: i64, act: i64) -> Result<String, String> {
    require_write_session()?;
    if mid <= 0 || !(act == 1 || act == 2) {
        return Err("关注参数无效".to_string());
    }
    let csrf = csrf()?;
    Ok(form(&[
        ("fid", mid.to_string()),
        ("act", act.to_string()),
        ("re_src", "14".to_string()),
        ("csrf", csrf),
    ]))
}

pub fn begin_triple() -> Result<String, String> {
    begin_triple_for("")
}

pub fn begin_triple_for(bvid: &str) -> Result<String, String> {
    require_write_session()?;
    with_bvid_mut(bvid, |social| {
        if social.like.pending || social.coin_pending || social.favorite.pending {
            return Err("互动操作正在进行中，请稍候".to_string());
        }
        social.like.pending = true;
        social.coin_pending = true;
        social.favorite.pending = true;
        Ok(snapshot_json(social))
    })
}

pub fn finish_triple(body: &str) -> Result<String, String> {
    finish_triple_for("", body)
}

pub fn finish_triple_for(bvid: &str, body: &str) -> Result<String, String> {
    with_bvid_mut(bvid, |social| {
        social.like.pending = false;
        social.coin_pending = false;
        social.favorite.pending = false;
        let root = match json::parse(body) {
            Ok(root) => root,
            Err(error) => {
                return Err(format!("三连结果解析失败：{}", error));
            }
        };
        if let Some(message) = api_error(&root) {
            return Err(message);
        }
        let data = root.get("data").unwrap_or(&Json::Null);
        if data.bool_at("like") {
            if !social.like.confirmed {
                social.like.count += 1;
            }
            social.like.confirmed = true;
            social.like.desired = true;
        }
        if data.bool_at("fav") {
            if !social.favorite.confirmed {
                social.favorite.count += 1;
            }
            social.favorite.confirmed = true;
            social.favorite.desired = true;
        }
        if data.bool_at("coin") {
            let added = data.i64_at("multiply").clamp(1, social.coin_limit);
            let before = social.coin_given;
            let after = (before + added).min(social.coin_limit);
            let delta = (after - before).max(0);
            social.coin_given = after;
            social.coin_count += delta;
        }
        Ok(snapshot_json(social))
    })
}

pub fn cancel_triple() -> String {
    cancel_triple_for("")
}

pub fn cancel_triple_for(bvid: &str) -> String {
    with_bvid_mut(bvid, |social| {
        social.like.pending = false;
        social.coin_pending = false;
        social.favorite.pending = false;
        snapshot_json(social)
    })
}

pub fn triple_body(bvid: &str) -> Result<String, String> {
    require_write_session()?;
    let clean = bvid.trim();
    if clean.is_empty() {
        return Err("视频编号为空".to_string());
    }
    let csrf = csrf()?;
    Ok(form(&[
        ("bvid", clean.to_string()),
        ("csrf", csrf),
    ]))
}

pub fn history_delete_body(kid: &str) -> Result<String, String> {
    require_write_session()?;
    let clean = kid.trim();
    if clean.is_empty() {
        return Err("历史记录标识为空".to_string());
    }
    let csrf = csrf()?;
    Ok(form(&[
        ("kid", clean.to_string()),
        ("csrf", csrf),
    ]))
}

pub fn history_clear_body() -> Result<String, String> {
    require_write_session()?;
    let csrf = csrf()?;
    Ok(form(&[("csrf", csrf)]))
}

pub fn comment_like_body(oid: i64, rpid: i64, like: bool) -> Result<String, String> {
    comment_like_body_with_type(oid, 1, rpid, like)
}

pub fn comment_like_body_with_type(oid: i64, reply_type: i32, rpid: i64, like: bool) -> Result<String, String> {
    require_write_session()?;
    if oid <= 0 || rpid <= 0 {
        return Err("评论不存在".to_string());
    }
    let rtype = if reply_type > 0 { reply_type } else { 1 };
    let csrf = csrf()?;
    Ok(form(&[
        ("oid", oid.to_string()),
        ("type", rtype.to_string()),
        ("rpid", rpid.to_string()),
        ("action", if like { "1" } else { "0" }.to_string()),
        ("csrf", csrf),
    ]))
}

pub fn comment_hate_body_with_type(oid: i64, reply_type: i32, rpid: i64, hate: bool) -> Result<String, String> {
    require_write_session()?;
    if oid <= 0 || rpid <= 0 {
        return Err("评论不存在".to_string());
    }
    let rtype = if reply_type > 0 { reply_type } else { 1 };
    let csrf = csrf()?;
    Ok(form(&[
        ("oid", oid.to_string()),
        ("type", rtype.to_string()),
        ("rpid", rpid.to_string()),
        ("action", (if hate { 1 } else { 0 }).to_string()),
        ("csrf", csrf),
    ]))
}

pub fn comment_reply_body(oid: i64, root: i64, parent: i64, message: &str) -> Result<String, String> {
    comment_reply_body_with_type(oid, 1, root, parent, message)
}

pub fn comment_reply_body_with_type(oid: i64, reply_type: i32, root: i64, parent: i64, message: &str) -> Result<String, String> {
    comment_reply_body_for_slot(state::main_slot(), oid, reply_type, root, parent, message)
}

pub fn comment_reply_body_for_slot(
    slot: usize,
    oid: i64,
    reply_type: i32,
    root: i64,
    parent: i64,
    message: &str,
) -> Result<String, String> {
    require_write_session_for_slot(slot)?;
    let text = message.trim();
    if oid <= 0 || text.is_empty() {
        return Err("回复内容不能为空".to_string());
    }
    if root < 0 || parent < 0 || ((root > 0) != (parent > 0)) {
        return Err("回复目标参数异常".to_string());
    }
    if text.chars().count() > 1000 {
        return Err("回复内容过长".to_string());
    }
    let rtype = if reply_type > 0 { reply_type } else { 1 };
    let csrf = csrf_for_slot(slot)?;
    let mut params = vec![
        ("oid", oid.to_string()),
        ("type", rtype.to_string()),
    ];
    if root > 0 {
        params.push(("root", root.to_string()));
        params.push(("parent", parent.to_string()));
    }
    params.push(("message", text.to_string()));
    params.push(("plat", "1".to_string()));
    params.push(("csrf", csrf));
    Ok(form(&params))
}

pub fn comment_delete_body_for_slot(
    slot: usize,
    oid: i64,
    reply_type: i32,
    rpid: i64,
) -> Result<String, String> {
    require_write_session_for_slot(slot)?;
    if oid <= 0 || rpid <= 0 {
        return Err("评论不存在".to_string());
    }
    let rtype = if reply_type > 0 { reply_type } else { 1 };
    let csrf = csrf_for_slot(slot)?;
    Ok(form(&[
        ("oid", oid.to_string()),
        ("type", rtype.to_string()),
        ("rpid", rpid.to_string()),
        ("csrf", csrf),
    ]))
}

#[cfg(test)]
mod round7_comment_tests {
    use super::*;
    use crate::state;

    #[test]
    fn comment_reply_supports_top_level_and_rejects_half_set() {
        let _guard = crate::TEST_LOCK.lock().unwrap();
        state::clear_all_slots();
        state::set_credentials("sess_abc", "csrf999", "12345", "", "").unwrap();

        let top = comment_reply_body_with_type(9001, 1, 0, 0, "前排支持").unwrap();
        assert!(top.contains("oid=9001"));
        assert!(top.contains("type=1"));
        assert!(!top.contains("root="));
        assert!(!top.contains("parent="));
        assert!(top.contains("csrf=csrf999"));

        let child = comment_reply_body_with_type(9001, 17, 77, 88, "回复一下").unwrap();
        assert!(child.contains("type=17"));
        assert!(child.contains("root=77"));
        assert!(child.contains("parent=88"));

        assert!(comment_reply_body_with_type(9001, 1, 77, 0, "缺parent").is_err());
        assert!(comment_reply_body_with_type(9001, 1, 0, 88, "缺root").is_err());
        assert!(comment_reply_body_with_type(9001, 1, -1, 0, "负数").is_err());

        let hate_body = comment_hate_body_with_type(9001, 1, 555, true).unwrap();
        assert!(hate_body.contains("oid=9001") && hate_body.contains("rpid=555") && hate_body.contains("action=1"));
        let unhate_body = comment_hate_body_with_type(9001, 11, 555, false).unwrap();
        assert!(unhate_body.contains("type=11") && unhate_body.contains("action=0"));

        state::clear_all_slots();
    }

    #[test]
    fn comment_reply_and_delete_use_exact_slot_csrf_no_fallback() {
        let _guard = crate::TEST_LOCK.lock().unwrap();
        state::clear_all_slots();
        state::set_credentials_for_slot(0, "sess_0", "csrf_slot_0", "1001", "", "").unwrap();

        // Slot 1 is not logged in: MUST error and NEVER borrow slot 0's csrf.
        assert!(comment_reply_body_for_slot(1, 9001, 1, 0, 0, "尝试发言").is_err());
        assert!(comment_delete_body_for_slot(1, 9001, 1, 777).is_err());

        // Log slot 1 in: slot 1 gets csrf_slot_1 and slot 0 keeps csrf_slot_0.
        state::set_credentials_for_slot(1, "sess_1", "csrf_slot_1", "2002", "", "").unwrap();
        let reply1 = comment_reply_body_for_slot(1, 9001, 1, 0, 0, "副号发言").unwrap();
        assert!(reply1.contains("csrf=csrf_slot_1"));
        assert!(!reply1.contains("csrf_slot_0"));

        let del1 = comment_delete_body_for_slot(1, 9001, 17, 555).unwrap();
        assert!(del1.contains("oid=9001"));
        assert!(del1.contains("type=17"));
        assert!(del1.contains("rpid=555"));
        assert!(del1.contains("csrf=csrf_slot_1"));
        assert!(!del1.contains("csrf_slot_0"));

        // Mark slot 1 expired: MUST reject even though slot 0 is still active.
        state::mark_slot_expired(1).unwrap();
        assert!(comment_reply_body_for_slot(1, 9001, 1, 0, 0, "再发").is_err());
        assert!(comment_delete_body_for_slot(1, 9001, 1, 555).is_err());
        assert!(comment_reply_body_for_slot(0, 9001, 1, 0, 0, "主号发").unwrap().contains("csrf=csrf_slot_0"));

        state::clear_all_slots();
    }

    #[test]
    fn parse_comment_write_result_flags_risk_control_and_auth_expired() {
        let ok = parse_comment_write_result(r#"{"code":0,"data":{"rpid":888999}}"#, true).unwrap();
        assert!(ok.contains("\"ok\":true"));
        assert!(ok.contains("\"rpid\":888999"));
        assert!(ok.contains("\"risk_control\":false"));

        let risk = parse_comment_write_result(r#"{"code":12015,"message":"需要验证码"}"#, true).unwrap();
        assert!(risk.contains("\"ok\":false"));
        assert!(risk.contains("\"code\":12015"));
        assert!(risk.contains("\"risk_control\":true"));
        assert!(risk.contains("\"auth_expired\":false"));

        let dup = parse_comment_write_result(r#"{"code":12051,"message":"重复"}"#, true).unwrap();
        assert!(dup.contains("\"risk_control\":true"));

        let freq = parse_comment_write_result(r#"{"code":-412,"message":"blocked"}"#, false).unwrap();
        assert!(freq.contains("\"risk_control\":true"));

        let exp = parse_comment_write_result(r#"{"code":-101,"message":"账号未登录"}"#, false).unwrap();
        assert!(exp.contains("\"ok\":false"));
        assert!(exp.contains("\"auth_expired\":true"));
        assert!(exp.contains("\"risk_control\":false"));
    }

    #[test]
    fn comment_like_and_hate_are_mutually_exclusive() {
        let _guard = crate::TEST_LOCK.lock().unwrap();
        state::clear_all_slots();
        state::set_credentials("sess_abc", "csrf999", "12345", "", "").unwrap();
        with_store(|store| { store.current_mut().comments.remove(&7001); });

        // Start liked with count 10, then hate succeeds -> unlikes, count becomes 9, hated true.
        let s1 = begin_comment_hate(7001, true, true, 10).unwrap();
        assert!(s1.contains("\"7001\":{\"liked\":true,\"hated\":false,\"pending\":true,\"count\":10}"));
        let s2 = finish_comment_hate(7001, true).unwrap();
        assert!(s2.contains("\"7001\":{\"liked\":false,\"hated\":true,\"pending\":false,\"count\":9}"));

        // Now like succeeds -> clears hated, liked becomes true, count returns to 10.
        begin_comment_like(7001, true, 9).unwrap();
        let s3 = finish_comment_like(7001, true).unwrap();
        assert!(s3.contains("\"7001\":{\"liked\":true,\"hated\":false,\"pending\":false,\"count\":10}"));

        let st = comment_state(7001);
        assert_eq!(st, "{\"rpid\":7001,\"liked\":true,\"hated\":false,\"pending\":false,\"count\":10}");

        with_store(|store| { store.current_mut().comments.remove(&7001); });
        state::clear_credentials();
    }
}

pub fn archive_relation_url(bvid: &str) -> String {
    format!("https://api.bilibili.com/x/web-interface/archive/relation?bvid={}", wbi::percent_encode(bvid))
}

pub fn coins_url(bvid: &str) -> String {
    format!("https://api.bilibili.com/x/web-interface/archive/coins?bvid={}", wbi::percent_encode(bvid))
}

pub fn relation_url(mid: i64) -> String {
    format!("https://api.bilibili.com/x/relation?fid={}", mid)
}

pub fn relation_stat_url(mid: i64) -> String {
    format!("https://api.bilibili.com/x/relation/stat?vmid={}", mid)
}

pub fn fav_state_url(aid: i64) -> String {
    format!("https://api.bilibili.com/x/v2/fav/video/favoured?aid={}", aid)
}

pub fn fav_folders_url(mid: i64) -> String {
    format!("https://api.bilibili.com/x/v3/fav/folder/created/list-all?up_mid={}", mid)
}

pub fn fav_ids_url(aid: i64) -> String {
    format!("https://api.bilibili.com/x/v3/fav/resource/ids?aid={}", aid)
}

pub fn parse_action(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("操作结果解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    Ok("{\"ok\":true}".to_string())
}

pub fn parse_comment_reply(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("回复结果解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = root.get("data").ok_or_else(|| "回复结果为空".to_string())?;
    let rpid = data.i64_at("rpid");
    if rpid <= 0 {
        return Err("回复已提交但没有返回编号，请刷新确认".to_string());
    }
    Ok(format!("{{\"rpid\":{}}}", rpid))
}

pub fn parse_comment_write_result(body: &str, expect_rpid: bool) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("操作结果解析失败：{}", error))?;
    let code = root.i64_at("code");
    let raw_message = root.str_at("message");
    if code == 0 {
        let rpid = root.get("data").map(|d| d.i64_at("rpid")).unwrap_or(0);
        if expect_rpid && rpid <= 0 {
            return Ok(format!(
                "{{\"ok\":false,\"rpid\":0,\"code\":0,\"message\":{},\"risk_control\":false,\"auth_expired\":false}}",
                quote("回复已提交但没有返回编号，请刷新确认")
            ));
        }
        return Ok(format!(
            "{{\"ok\":true,\"rpid\":{},\"code\":0,\"message\":\"\",\"risk_control\":false,\"auth_expired\":false}}",
            rpid.max(0)
        ));
    }
    let msg = error_for_code(code, raw_message);
    let auth_expired = matches!(code, -101 | -111);
    let risk_control = is_risk_control_code(code)
        || (!auth_expired
            && (raw_message.contains("风控")
                || raw_message.contains("验证")
                || raw_message.contains("频繁")
                || raw_message.contains("拦截")));
    Ok(format!(
        "{{\"ok\":false,\"rpid\":0,\"code\":{},\"message\":{},\"risk_control\":{},\"auth_expired\":{}}}",
        code,
        quote(&msg),
        if risk_control { "true" } else { "false" },
        if auth_expired { "true" } else { "false" }
    ))
}

pub fn parse_fav_folders(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("收藏夹解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = root.get("data").ok_or_else(|| "收藏夹为空".to_string())?;
    let list = data.get("list").and_then(Json::as_array).ok_or_else(|| "没有收藏夹".to_string())?;
    let mut out = String::from("[");
    for (index, item) in list.iter().enumerate() {
        if index > 0 { out.push(','); }
        out.push_str("{\"id\":");
        out.push_str(&item.i64_at("id").to_string());
        out.push_str(",\"title\":");
        out.push_str(&quote(item.str_at("title")));
        out.push_str(",\"media_count\":");
        out.push_str(&item.i64_at("media_count").to_string());
        out.push('}');
    }
    out.push(']');
    Ok(out)
}

pub fn parse_fav_ids(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("收藏位置解析失败：{}", error))?;
    if let Some(message) = api_error(&root) {
        return Err(message);
    }
    let data = root.get("data").ok_or_else(|| "收藏位置为空".to_string())?;
    let mut ids = Vec::<i64>::new();
    if let Some(list) = data.as_array() {
        for item in list {
            match item {
                Json::Num(raw) => {
                    if let Ok(id) = raw.parse::<i64>() { ids.push(id); }
                }
                Json::Obj(_) => {
                    let id = item.i64_at("id").max(item.i64_at("fid"));
                    if id > 0 { ids.push(id); }
                }
                _ => {}
            }
        }
    } else if let Some(list) = data.get("list").and_then(Json::as_array) {
        for item in list {
            let id = item.i64_at("id").max(item.i64_at("fid"));
            if id > 0 { ids.push(id); }
        }
    }
    ids.sort_unstable();
    ids.dedup();
    let mut out = String::from("[");
    for (index, id) in ids.iter().enumerate() {
        if index > 0 { out.push(','); }
        out.push_str(&id.to_string());
    }
    out.push(']');
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn like_toggle_is_pending_then_confirmed_and_reversible() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        // State requires login for begin; tests exercise the finish transitions.
        reset("BV1", 1, 2, 100);
        begin_like(true).unwrap_err();
        with_store(|store| {
            let social = store.current_mut();
            social.like.pending = true;
            social.like.desired = true;
        });
        let snapshot = finish_like(true).unwrap();
        assert!(snapshot.contains("\"liked\":true"));
        assert!(snapshot.contains("\"count\":101"));
        with_store(|store| {
            let social = store.current_mut();
            social.like.pending = true;
            social.like.desired = false;
        });
        let snapshot = finish_like(true).unwrap();
        assert!(snapshot.contains("\"liked\":false"));
        assert!(snapshot.contains("\"count\":100"));
    }

    #[test]
    fn failed_like_restores_confirmed_state() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        reset("BV1", 1, 2, 10);
        with_store(|store| {
            let social = store.current_mut();
            social.like.confirmed = false;
            social.like.desired = true;
            social.like.pending = true;
        });
        let snapshot = finish_like(false).unwrap();
        assert!(snapshot.contains("\"liked\":false"));
        assert!(snapshot.contains("\"pending\":false"));
    }

    #[test]
    fn comment_like_state_supports_reply_rows() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        reset("BV1", 1, 2, 10);
        with_store(|store| {
            store.current_mut().comments.insert(55, CommentLike { liked: false, desired: true, hated: false, desired_hated: false, pending: true, count: 7 });
        });
        let snapshot = finish_comment_like(55, true).unwrap();
        assert!(snapshot.contains("\"55\":{\"liked\":true"));
        assert!(snapshot.contains("\"count\":8"));
    }

    #[test]
    fn parses_fav_folders_and_ids() {
        let folders = parse_fav_folders(r#"{"code":0,"data":{"list":[{"id":9,"title":"默认","media_count":3},{"id":10,"title":"收藏","media_count":0}]}}"#).unwrap();
        assert!(folders.contains("\"id\":9"));
        assert!(folders.contains("默认"));
        let ids = parse_fav_ids(r#"{"code":0,"data":[{"id":9},{"id":10}]}"#).unwrap();
        assert_eq!(ids, "[9,10]");
    }

    #[test]
    fn error_codes_are_user_language() {
        assert_eq!(error_for_code(-101, ""), "登录已失效，请重新扫码");
        assert_eq!(error_for_code(34005, ""), "硬币不足");
        assert!(error_for_code(-999, "服务错误").contains("服务错误"));
    }

    #[test]
    fn triple_like_updates_all_three_and_clears_pending() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        state::clear_credentials();
        state::set_credentials("sess", "csrf123", "42", "ck", "sid").unwrap();
        reset("BV1triple", 10, 20, 50);
        let body = triple_body("BV1triple").unwrap();
        assert!(body.contains("bvid=BV1triple"));
        assert!(body.contains("csrf=csrf123"));
        begin_triple().unwrap();
        let snap = finish_triple(r#"{"code":0,"data":{"like":true,"coin":true,"fav":true,"multiply":2}}"#).unwrap();
        assert!(snap.contains("\"liked\":true"));
        assert!(snap.contains("\"count\":51"));
        assert!(snap.contains("\"favorited\":true"));
        assert!(snap.contains("\"given\":2"));
        assert!(snap.contains("\"pending\":false"));
        let hist_del = history_delete_body("archive_123").unwrap();
        assert!(hist_del.contains("kid=archive_123"));
        assert!(history_clear_body().unwrap().contains("csrf=csrf123"));
        assert!(comment_like_body_with_type(99, 11, 888, true).unwrap().contains("type=11"));
        assert!(comment_reply_body_with_type(99, 17, 10, 10, "ok").unwrap().contains("type=17"));
        state::clear_credentials();
    }

    #[test]
    fn social_counts_initialize_and_update_on_coin_favorite_triple() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        state::clear_credentials();
        state::set_credentials("sess", "csrf123", "42", "ck", "sid").unwrap();
        let initial = reset_with_counts("BV1counts", 10, 20, 50, 30, 40, 12);
        assert!(initial.contains("\"share_count\":12"));
        assert!(initial.contains("\"coin\":{\"given\":0,\"limit\":2,\"pending\":false,\"count\":30}"));
        assert!(initial.contains("\"favorite\":{\"favorited\":false,\"desired\":false,\"pending\":false,\"count\":40}"));

        begin_coin(2).unwrap();
        let coined = finish_coin(true, 2).unwrap();
        assert!(coined.contains("\"coin\":{\"given\":2,\"limit\":2,\"pending\":false,\"count\":32}"));

        begin_favorite(true).unwrap();
        let faved = finish_favorite(true).unwrap();
        assert!(faved.contains("\"favorite\":{\"favorited\":true,\"desired\":true,\"pending\":false,\"count\":41}"));

        let _ = reset_with_counts("BV1counts2", 11, 20, 50, 30, 40, 12);
        begin_triple().unwrap();
        let tripled = finish_triple(r#"{"code":0,"data":{"like":true,"coin":true,"fav":true,"multiply":2}}"#).unwrap();
        assert!(tripled.contains("\"count\":32"));
        assert!(tripled.contains("\"count\":41"));
        state::clear_credentials();
    }

    #[test]
    fn keyed_social_states_do_not_cross_corrupt() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        state::clear_credentials();
        state::set_credentials("sess", "csrf123", "42", "ck", "sid").unwrap();
        reset_with_counts("BV_MAIN", 100, 11, 500, 20, 30, 5);
        ingest_archive_for("BV_MAIN", r#"{"code":0,"data":{"like":false,"favorite":true,"attention":true,"coin":1}}"#).unwrap();

        // Inline video B resets social state while Main video A remains mounted.
        reset_with_counts("BV_INLINE", 200, 22, 80, 3, 4, 1);
        ingest_archive_for("BV_INLINE", r#"{"code":0,"data":{"like":true,"favorite":false,"attention":false,"coin":0}}"#).unwrap();

        // Main video A state and toggles remain isolated on BV_MAIN!
        begin_like_for("BV_MAIN", true).unwrap();
        let snap_main = finish_like_for("BV_MAIN", true).unwrap();
        assert!(snap_main.contains("\"bvid\":\"BV_MAIN\""));
        assert!(snap_main.contains("\"liked\":true") && snap_main.contains("\"count\":501"));
        assert!(snap_main.contains("\"favorited\":true"));
        assert!(snap_main.contains("\"given\":1"));

        let snap_inline = snapshot_for("BV_INLINE");
        assert!(snap_inline.contains("\"bvid\":\"BV_INLINE\""));
        assert!(snap_inline.contains("\"liked\":true") && snap_inline.contains("\"count\":80"));
        assert!(snap_inline.contains("\"favorited\":false"));
        state::clear_credentials();
    }
}
