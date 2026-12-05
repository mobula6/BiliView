//! Playback business state.
//!
//! AVPlayer owns decoding, audio and layer output. This module owns the
//! decisions around it: which resource is usable, what the actual quality is,
//! which state transitions are legal, and whether a quality switch has really
//! been prepared. UIKit reports system events (item ready, first frame,
//! play/pause, stall, end, failure) into this machine; it does not invent a
//! second state model in the view controller.

use std::fmt::Write as _;

use crate::dash::{self, CodecCaps, DashSelection};
use crate::json::{self, quote, Json};
use crate::media::{filter_accept_quality, https_url, preferred_url, quality_label};
use crate::model::clean_text;

pub const PHASE_IDLE: i32 = 0;
pub const PHASE_LOADING: i32 = 1;
pub const PHASE_READY: i32 = 2;
pub const PHASE_PLAYING: i32 = 3;
pub const PHASE_PAUSED: i32 = 4;
pub const PHASE_BUFFERING: i32 = 5;
pub const PHASE_FAILED: i32 = 6;
pub const PHASE_ENDED: i32 = 7;

pub const EVENT_PLAY: i32 = 0;
pub const EVENT_PAUSE: i32 = 1;
pub const EVENT_BUFFER_START: i32 = 2;
pub const EVENT_BUFFER_END: i32 = 3;
pub const EVENT_ENDED: i32 = 4;
pub const EVENT_FAILED: i32 = 5;
pub const EVENT_RESET: i32 = 6;

pub const ERROR_NONE: i32 = 0;
pub const ERROR_NETWORK: i32 = 1;
pub const ERROR_TIMEOUT: i32 = 2;
pub const ERROR_FORBIDDEN: i32 = 3;
pub const ERROR_NOT_FOUND: i32 = 4;
pub const ERROR_UNAVAILABLE: i32 = 5;
pub const ERROR_UNSUPPORTED: i32 = 6;
pub const ERROR_MEDIA: i32 = 7;
pub const ERROR_UNKNOWN: i32 = 8;

pub const SWITCH_NONE: i32 = 0;
pub const SWITCH_PREPARING: i32 = 1;
pub const SWITCH_READY: i32 = 2;
pub const SWITCH_FAILED: i32 = 3;

const SWITCH_KIND_NONE: i32 = 0;
const SWITCH_KIND_QUALITY: i32 = 1;
const SWITCH_KIND_PART: i32 = 2;

#[derive(Clone, Debug)]
pub struct Part {
    pub cid: i64,
    pub page: i64,
    pub title: String,
    pub duration_ms: i64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Phase {
    Idle,
    Loading,
    Ready,
    Playing,
    Paused,
    Buffering,
    Failed,
    Ended,
}

impl Phase {
    fn code(self) -> i32 {
        match self {
            Phase::Idle => PHASE_IDLE,
            Phase::Loading => PHASE_LOADING,
            Phase::Ready => PHASE_READY,
            Phase::Playing => PHASE_PLAYING,
            Phase::Paused => PHASE_PAUSED,
            Phase::Buffering => PHASE_BUFFERING,
            Phase::Failed => PHASE_FAILED,
            Phase::Ended => PHASE_ENDED,
        }
    }

    fn name(self) -> &'static str {
        match self {
            Phase::Idle => "idle",
            Phase::Loading => "loading",
            Phase::Ready => "ready",
            Phase::Playing => "playing",
            Phase::Paused => "paused",
            Phase::Buffering => "buffering",
            Phase::Failed => "failed",
            Phase::Ended => "ended",
        }
    }
}

#[derive(Clone, Debug)]
pub struct Segment {
    url: String,
    length_ms: i64,
    size: i64,
}

#[derive(Clone, Debug)]
enum Media {
    Progressive { segments: Vec<Segment> },
    Dash(DashSelection),
}

#[derive(Clone, Debug, Default)]
pub struct LoudnessInfo {
    pub valid: bool,
    pub measured_i: f64,
    pub measured_lra: f64,
    pub measured_tp: f64,
    pub target_i: f64,
    pub gain_db: f64,
}

impl LoudnessInfo {
    fn write_json(&self, out: &mut String) {
        out.push_str("{\"valid\":");
        out.push_str(if self.valid { "true" } else { "false" });
        let _ = write!(
            out,
            ",\"measured_i\":{:.2},\"measured_lra\":{:.2},\"measured_tp\":{:.2},\"target_i\":{:.2},\"gain_db\":{:.2}}}",
            self.measured_i, self.measured_lra, self.measured_tp, self.target_i, self.gain_db
        );
    }
}

#[derive(Clone, Debug)]
pub struct Selection {
    requested_qn: i32,
    quality: i32,
    quality_label: String,
    format: String,
    duration_ms: i64,
    accept_quality: Vec<i32>,
    loudness: LoudnessInfo,
    media: Media,
}

impl Selection {
    fn to_json(&self) -> String {
        let mut out = String::with_capacity(1700);
        out.push_str("{\"requested_qn\":");
        out.push_str(&self.requested_qn.to_string());
        out.push_str(",\"quality\":");
        out.push_str(&self.quality.to_string());
        out.push_str(",\"quality_label\":");
        out.push_str(&quote(&self.quality_label));
        out.push_str(",\"format\":");
        out.push_str(&quote(&self.format));
        out.push_str(",\"duration_ms\":");
        out.push_str(&self.duration_ms.to_string());
        out.push_str(",\"accept_quality\":[");
        for (index, qn) in self.accept_quality.iter().enumerate() {
            if index > 0 {
                out.push(',');
            }
            out.push_str(&qn.to_string());
        }
        out.push_str("],\"loudness\":");
        self.loudness.write_json(&mut out);
        out.push_str(",\"media_type\":");
        match &self.media {
            Media::Progressive { segments } => {
                out.push_str("\"progressive\",\"segments\":[");
                for (index, segment) in segments.iter().enumerate() {
                    if index > 0 {
                        out.push(',');
                    }
                    out.push_str("{\"url\":");
                    out.push_str(&quote(&segment.url));
                    out.push_str(",\"length_ms\":");
                    out.push_str(&segment.length_ms.to_string());
                    out.push_str(",\"size\":");
                    out.push_str(&segment.size.to_string());
                    out.push('}');
                }
                out.push(']');
            }
            Media::Dash(dash) => {
                out.push_str("\"dash\",\"dash\":");
                out.push_str(&dash.to_json());
            }
        }
        out.push('}');
        out
    }

    fn is_dash(&self) -> bool {
        matches!(self.media, Media::Dash(_))
    }

    fn dash_complete(&self) -> bool {
        match &self.media {
            Media::Dash(dash) => dash.complete(),
            _ => false,
        }
    }
}

pub struct Player {
    phase: Phase,
    requested_qn: i32,
    selection: Option<Selection>,
    error: i32,
    error_detail: String,
    switch_state: i32,
    switch_kind: i32,
    switch_target_qn: i32,
    switch_target_cid: i64,
    switch_selection: Option<Selection>,
    switch_error: String,
    parts: Vec<Part>,
    current_cid: i64,
    current_part: usize,
    speed: f64,
    caps: CodecCaps,
    native_dash: bool,
}

impl Default for Player {
    fn default() -> Self {
        Self {
            phase: Phase::Idle,
            requested_qn: 64,
            selection: None,
            error: ERROR_NONE,
            error_detail: String::new(),
            switch_state: SWITCH_NONE,
            switch_kind: SWITCH_KIND_NONE,
            switch_target_qn: 0,
            switch_target_cid: 0,
            switch_selection: None,
            switch_error: String::new(),
            parts: Vec::new(),
            current_cid: 0,
            current_part: 0,
            speed: 1.0,
            caps: CodecCaps::default(),
            native_dash: false,
        }
    }
}

impl Player {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn set_capabilities(&mut self, caps: CodecCaps, native_dash: bool) {
        self.caps = caps;
        self.native_dash = native_dash;
    }

    pub fn set_parts(&mut self, cid: i64, body: &str) -> Result<(), String> {
        let root = json::parse(body).map_err(|error| format!("分P数据解析失败：{}", error))?;
        let list = root
            .get("parts")
            .and_then(Json::as_array)
            .ok_or_else(|| "分P数据为空".to_string())?;
        let mut parts = Vec::with_capacity(list.len());
        for entry in list {
            let entry_cid = entry.i64_at("cid");
            if entry_cid <= 0 {
                continue;
            }
            parts.push(Part {
                cid: entry_cid,
                page: entry.i64_at("page").max(1),
                title: entry.str_at("title").to_string(),
                duration_ms: entry.i64_at("duration").max(0) * 1000,
            });
        }
        if parts.is_empty() {
            return Err("视频没有可播放的分P".to_string());
        }
        let target = if parts.iter().any(|part| part.cid == cid) {
            cid
        } else {
            parts[0].cid
        };
        self.parts = parts;
        self.current_cid = target;
        self.current_part = self
            .parts
            .iter()
            .position(|part| part.cid == target)
            .unwrap_or(0);
        self.switch_kind = SWITCH_KIND_NONE;
        self.switch_target_cid = 0;
        Ok(())
    }

    pub fn set_speed(&mut self, speed: f64) -> Result<(), String> {
        let allowed = [0.5f64, 0.75, 1.0, 1.25, 1.5, 2.0];
        if !allowed.iter().any(|candidate| (*candidate - speed).abs() < 0.001) {
            return Err("不支持的播放速度".to_string());
        }
        self.speed = speed;
        Ok(())
    }

    pub fn begin_load(&mut self, preferred_qn: i32) -> Result<(), String> {
        self.phase = Phase::Loading;
        self.selection = None;
        self.error = ERROR_NONE;
        self.error_detail.clear();
        self.requested_qn = preferred_qn.clamp(16, 127);
        self.switch_state = SWITCH_NONE;
        self.switch_kind = SWITCH_KIND_NONE;
        self.switch_target_qn = 0;
        self.switch_target_cid = self.current_cid;
        self.switch_selection = None;
        self.switch_error.clear();
        Ok(())
    }

    pub fn load_playurl(&mut self, body: &str) -> Result<(), String> {
        if self.phase != Phase::Loading {
            return Err("播放器不处于加载状态".to_string());
        }
        match parse_playurl(body, self.requested_qn, self.caps) {
            Ok(selection) => {
                let dash_waiting =
                    !self.native_dash && selection.is_dash() && !selection.dash_complete();
                self.selection = Some(selection);
                self.phase = if dash_waiting { Phase::Loading } else { Phase::Ready };
                self.error = ERROR_NONE;
                self.error_detail.clear();
                Ok(())
            }
            Err(error) => {
                self.phase = Phase::Failed;
                self.error = error.0;
                self.error_detail = error.1.clone();
                Err(error.1)
            }
        }
    }

    /// Feed the two sidx index payloads fetched from the CDN. This is the only
    /// extra step for DASH; the main UI never parses MP4 boxes.
    pub fn set_dash_index(&mut self, video: &[u8], audio: &[u8]) -> Result<(), String> {
        if self.phase != Phase::Loading {
            return Err("播放器不处于加载状态".to_string());
        }
        let Some(selection) = &mut self.selection else {
            return Err("播放资源尚未准备".to_string());
        };
        let Media::Dash(dash) = &mut selection.media else {
            return Err("当前不是分段视频".to_string());
        };
        let result = fill_dash_index(dash, video, audio);
        if result.is_ok() && dash.complete() {
            self.phase = Phase::Ready;
        }
        if let Err(message) = &result {
            self.phase = Phase::Failed;
            self.error = ERROR_UNSUPPORTED;
            self.error_detail = message.clone();
        }
        result
    }

    pub fn begin_switch(&mut self, target_qn: i32) -> Result<(), String> {
        match self.phase {
            Phase::Ready | Phase::Playing | Phase::Paused | Phase::Buffering | Phase::Ended => {}
            _ => return Err("当前状态不能切换画质".to_string()),
        }
        let Some(current) = &self.selection else {
            return Err("当前没有播放资源".to_string());
        };
        let same_high_1080 = (target_qn == 112 || target_qn == 116)
            && (current.quality == 112 || current.quality == 116);
        if target_qn == current.quality || same_high_1080 {
            return Err("已经是当前画质".to_string());
        }
        self.switch_state = SWITCH_PREPARING;
        self.switch_kind = SWITCH_KIND_QUALITY;
        self.switch_target_qn = target_qn.clamp(16, 127);
        self.switch_target_cid = self.current_cid;
        self.switch_selection = None;
        self.switch_error.clear();
        Ok(())
    }

    /// Begin a real episode switch. The caller fetches the target cid's
    /// playurl and indexes through the same prepared-switch pipeline as a
    /// quality change, so the current item keeps playing until the new one is
    /// genuinely ready.
    pub fn begin_part_switch(&mut self, target_cid: i64) -> Result<(), String> {
        match self.phase {
            Phase::Ready | Phase::Playing | Phase::Paused | Phase::Buffering | Phase::Ended => {}
            _ => return Err("当前状态不能切换分P".to_string()),
        }
        if target_cid <= 0 {
            return Err("目标分P无效".to_string());
        }
        if !self.parts.iter().any(|part| part.cid == target_cid) {
            return Err("目标分P不属于当前视频".to_string());
        }
        if target_cid == self.current_cid {
            return Err("已经是当前分P".to_string());
        }
        self.switch_state = SWITCH_PREPARING;
        self.switch_kind = SWITCH_KIND_PART;
        self.switch_target_qn = self.requested_qn;
        self.switch_target_cid = target_cid;
        self.switch_selection = None;
        self.switch_error.clear();
        Ok(())
    }

    pub fn load_switch_playurl(&mut self, body: &str) -> Result<(), String> {
        if self.switch_state != SWITCH_PREPARING {
            return Err("没有正在准备的画质".to_string());
        }
        match parse_playurl(body, self.switch_target_qn, self.caps) {
            Ok(selection) => {
                let waiting =
                    !self.native_dash && selection.is_dash() && !selection.dash_complete();
                self.switch_selection = Some(selection);
                if !waiting {
                    self.switch_state = SWITCH_READY;
                }
                Ok(())
            }
            Err(error) => {
                self.switch_state = SWITCH_FAILED;
                self.switch_error = error.1.clone();
                Err(error.1)
            }
        }
    }

    pub fn set_switch_dash_index(&mut self, video: &[u8], audio: &[u8]) -> Result<(), String> {
        if self.switch_state != SWITCH_PREPARING {
            return Err("没有正在准备的画质".to_string());
        }
        let Some(selection) = &mut self.switch_selection else {
            return Err("目标画质资源尚未准备".to_string());
        };
        let Media::Dash(dash) = &mut selection.media else {
            return Err("目标画质不是分段视频".to_string());
        };
        match fill_dash_index(dash, video, audio) {
            Ok(()) => {
                if dash.complete() {
                    self.switch_state = SWITCH_READY;
                }
                Ok(())
            }
            Err(message) => {
                self.switch_state = SWITCH_FAILED;
                self.switch_error = message.clone();
                Err(message)
            }
        }
    }

    /// Commit a prepared selection. The phase is deliberately unchanged: the
    /// caller keeps the current progress and paused/playing intent, then seeks
    /// the new item. It may only be called when the switch is genuinely ready.
    pub fn apply_switch(&mut self) -> Result<(), String> {
        if self.switch_state != SWITCH_READY {
            return Err("目标画质尚未准备好".to_string());
        }
        let Some(selection) = self.switch_selection.take() else {
            return Err("目标画质资源为空".to_string());
        };
        self.requested_qn = self.switch_target_qn;
        self.selection = Some(selection);
        if self.switch_kind == SWITCH_KIND_PART && self.switch_target_cid > 0 {
            self.current_cid = self.switch_target_cid;
            self.current_part = self
                .parts
                .iter()
                .position(|part| part.cid == self.current_cid)
                .unwrap_or(self.current_part);
            self.speed = self.speed.max(0.5);
        }
        self.switch_state = SWITCH_NONE;
        self.switch_kind = SWITCH_KIND_NONE;
        self.switch_target_qn = 0;
        self.switch_target_cid = 0;
        self.switch_error.clear();
        Ok(())
    }

    pub fn cancel_switch(&mut self) {
        self.switch_state = SWITCH_NONE;
        self.switch_kind = SWITCH_KIND_NONE;
        self.switch_target_qn = 0;
        self.switch_target_cid = 0;
        self.switch_selection = None;
        self.switch_error.clear();
    }

    pub fn switch_state(&self) -> i32 {
        self.switch_state
    }

    pub fn event(&mut self, event: i32, argument: i32) -> Result<(), String> {
        let next = match event {
            EVENT_PLAY => match self.phase {
                Phase::Ready | Phase::Paused | Phase::Ended => Phase::Playing,
                _ => return Err("当前状态不能开始播放".to_string()),
            },
            EVENT_PAUSE => match self.phase {
                Phase::Playing | Phase::Buffering => Phase::Paused,
                _ => return Err("当前状态不能暂停".to_string()),
            },
            EVENT_BUFFER_START => match self.phase {
                Phase::Playing => Phase::Buffering,
                _ => return Err("当前状态不能进入缓冲".to_string()),
            },
            EVENT_BUFFER_END => match self.phase {
                Phase::Buffering => Phase::Playing,
                _ => return Err("当前状态不在缓冲".to_string()),
            },
            EVENT_ENDED => match self.phase {
                Phase::Playing | Phase::Paused => Phase::Ended,
                _ => return Err("当前状态不能结束".to_string()),
            },
            EVENT_FAILED => {
                if self.phase == Phase::Idle || self.phase == Phase::Failed {
                    return Err("当前状态不能标记失败".to_string());
                }
                self.error = normalize_error(argument);
                self.error_detail = error_text(self.error).to_string();
                self.switch_state = SWITCH_NONE;
                self.switch_kind = SWITCH_KIND_NONE;
                self.switch_selection = None;
                self.switch_target_qn = 0;
                self.switch_target_cid = 0;
                Phase::Failed
            }
            EVENT_RESET => {
                self.phase = Phase::Idle;
                self.selection = None;
                self.error = ERROR_NONE;
                self.error_detail.clear();
                self.switch_state = SWITCH_NONE;
                self.switch_kind = SWITCH_KIND_NONE;
                self.switch_target_qn = 0;
                self.switch_target_cid = 0;
                self.switch_selection = None;
                self.switch_error.clear();
                return Ok(());
            }
            _ => return Err("未知播放器事件".to_string()),
        };
        self.phase = next;
        Ok(())
    }

    pub fn phase(&self) -> i32 {
        self.phase.code()
    }

    pub fn snapshot_json(&self) -> String {
        let mut out = String::with_capacity(2600 + self.parts.len() * 100);
        out.push_str("{\"version\":2,\"phase\":");
        out.push_str(&self.phase.code().to_string());
        out.push_str(",\"phase_name\":");
        out.push_str(&quote(self.phase.name()));
        out.push_str(",\"requested_qn\":");
        out.push_str(&self.requested_qn.to_string());
        out.push_str(",\"speed\":");
        out.push_str(&format!("{:.2}", self.speed));
        out.push_str(",\"current_cid\":");
        out.push_str(&self.current_cid.to_string());
        out.push_str(",\"current_part\":");
        out.push_str(&self.current_part.to_string());
        out.push_str(",\"error\":");
        out.push_str(&self.error.to_string());
        out.push_str(",\"error_message\":");
        out.push_str(&quote(&self.error_detail));
        out.push_str(",\"switch_state\":");
        out.push_str(&self.switch_state.to_string());
        out.push_str(",\"switch_target_qn\":");
        out.push_str(&self.switch_target_qn.to_string());
        out.push_str(",\"switch_kind\":");
        out.push_str(&self.switch_kind.to_string());
        out.push_str(",\"switch_target_cid\":");
        out.push_str(&self.switch_target_cid.to_string());
        out.push_str(",\"switch_error\":");
        out.push_str(&quote(&self.switch_error));
        if let Some(selection) = &self.selection {
            out.push_str(",\"selection\":");
            out.push_str(&selection.to_json());
        }
        if let Some(selection) = &self.switch_selection {
            out.push_str(",\"switch_selection\":");
            out.push_str(&selection.to_json());
        }
        out.push_str(",\"parts\":[");
        for (index, part) in self.parts.iter().enumerate() {
            if index > 0 {
                out.push(',');
            }
            out.push_str("{\"cid\":");
            out.push_str(&part.cid.to_string());
            out.push_str(",\"page\":");
            out.push_str(&part.page.to_string());
            out.push_str(",\"title\":");
            out.push_str(&quote(&part.title));
            out.push_str(",\"duration_ms\":");
            out.push_str(&part.duration_ms.to_string());
            out.push('}');
        }
        out.push_str("]}");
        out
    }
}

fn fill_dash_index(dash: &mut DashSelection, video: &[u8], audio: &[u8]) -> Result<(), String> {
    if video.is_empty() {
        return Err("视频分段索引为空".to_string());
    }
    let video_segments = dash::parse_sidx(video, dash.video.index_start)?;
    if video_segments.is_empty() {
        return Err("视频分段索引为空".to_string());
    }
    if let Some(audio_track) = &mut dash.audio {
        if audio.is_empty() {
            return Err("音频分段索引为空".to_string());
        }
        let audio_segments = dash::parse_sidx(audio, audio_track.index_start)?;
        if audio_segments.is_empty() {
            return Err("音频分段索引为空".to_string());
        }
        audio_track.segments = audio_segments;
    }
    dash.video.segments = video_segments;
    Ok(())
}

fn normalize_error(code: i32) -> i32 {
    match code {
        ERROR_NETWORK..=ERROR_UNKNOWN => code,
        _ => ERROR_UNKNOWN,
    }
}

pub fn error_text(code: i32) -> &'static str {
    match code {
        ERROR_NETWORK => "网络不可用，请稍后重试",
        ERROR_TIMEOUT => "连接超时，请稍后重试",
        ERROR_FORBIDDEN => "该视频暂时无法播放",
        ERROR_NOT_FOUND => "视频不存在或已失效",
        ERROR_UNAVAILABLE => "当前没有可播放的视频",
        ERROR_UNSUPPORTED => "当前视频格式暂不支持",
        ERROR_MEDIA => "视频播放失败，请重试",
        _ => "视频暂时无法播放",
    }
}

fn parse_playurl(
    body: &str,
    requested_qn: i32,
    caps: CodecCaps,
) -> Result<Selection, (i32, String)> {
    let root = json::parse(body)
        .map_err(|error| (ERROR_UNAVAILABLE, format!("播放数据解析失败：{}", error)))?;
    let code = root.i64_at("code") as i32;
    if code != 0 {
        let kind = match code {
            -404 => ERROR_NOT_FOUND,
            -403 | -10403 | -101 => ERROR_FORBIDDEN,
            _ => ERROR_UNAVAILABLE,
        };
        return Err((kind, error_text(kind).to_string()));
    }
    let data = root
        .get("data")
        .filter(|node| matches!(node, Json::Obj(_)))
        .ok_or_else(|| (ERROR_UNAVAILABLE, error_text(ERROR_UNAVAILABLE).to_string()))?;
    let loudness = parse_loudness(data);
    let mut dash_error: Option<String> = None;
    if data.get("dash").is_some_and(|node| matches!(node, Json::Obj(_))) {
        match dash::parse_dash_with_caps(data, requested_qn, caps) {
            Ok(dash) => {
                let accept = dash.accept_quality.clone();
                let quality = dash.quality;
                let duration = dash.duration_ms;
                return Ok(Selection {
                    requested_qn,
                    quality,
                    quality_label: quality_label(quality).to_string(),
                    format: "dash".to_string(),
                    duration_ms: duration,
                    accept_quality: accept,
                    loudness,
                    media: Media::Dash(dash),
                });
            }
            Err(message) => {
                dash_error = Some(message);
            }
        }
    }
    let Some(durl) = data.get("durl").and_then(Json::as_array) else {
        return Err(match dash_error {
            Some(message) => (ERROR_UNSUPPORTED, message),
            None => (ERROR_UNAVAILABLE, error_text(ERROR_UNAVAILABLE).to_string()),
        });
    };
    let mut segments = Vec::with_capacity(durl.len());
    for entry in durl {
        let primary = https_url(entry.str_at("url"));
        if primary.is_empty() {
            continue;
        }
        let mut backups = Vec::new();
        if let Some(items) = entry.get("backup_url").and_then(Json::as_array) {
            for item in items {
                if let Some(text) = item.as_str() {
                    let candidate = https_url(text);
                    if !candidate.is_empty() {
                        backups.push(candidate);
                    }
                }
            }
        }
        let url = preferred_url(&primary, &backups);
        let length = entry.i64_at("length").max(0);
        let size = entry.i64_at("size").max(0);
        segments.push(Segment {
            url,
            length_ms: length,
            size,
        });
    }
    if segments.is_empty() {
        return Err(match dash_error {
            Some(message) => (ERROR_UNSUPPORTED, message),
            None => (ERROR_UNAVAILABLE, error_text(ERROR_UNAVAILABLE).to_string()),
        });
    }
    let quality = {
        let actual = data.i64_at("quality") as i32;
        if actual > 0 {
            actual
        } else {
            requested_qn
        }
    };
    let mut raw_accept = Vec::new();
    if let Some(items) = data.get("accept_quality").and_then(Json::as_array) {
        for item in items {
            if let Some(qn) = item.as_i64() {
                raw_accept.push(qn as i32);
            }
        }
    }
    if raw_accept.is_empty() {
        raw_accept.push(quality);
    }
    let mut accept_quality = filter_accept_quality(&raw_accept);
    if accept_quality.is_empty() && quality > 0 {
        accept_quality.push(quality);
    }
    let sum_lengths: i64 = segments.iter().map(|segment| segment.length_ms).sum();
    let duration_ms = {
        let declared = data.i64_at("timelength").max(0);
        if declared > 0 {
            declared
        } else {
            sum_lengths
        }
    };
    let format = data.str_at("format").to_string();
    Ok(Selection {
        requested_qn,
        quality,
        quality_label: quality_label(quality).to_string(),
        format,
        duration_ms,
        accept_quality,
        loudness,
        media: Media::Progressive { segments },
    })
}

fn f64_at(node: &Json, key: &str) -> Option<f64> {
    match node.get(key)? {
        Json::Num(raw) | Json::Str(raw) => raw.trim().parse::<f64>().ok().filter(|v| v.is_finite()),
        _ => None,
    }
}

fn parse_loudness(data: &Json) -> LoudnessInfo {
    const TARGET_LUFS: f64 = -15.0;
    let Some(volume) = data.get("volume").filter(|node| matches!(node, Json::Obj(_))) else {
        return LoudnessInfo {
            target_i: TARGET_LUFS,
            ..LoudnessInfo::default()
        };
    };
    let measured_i = match f64_at(volume, "measured_i") {
        Some(value) if (-50.0..=-1.0).contains(&value) => value,
        _ => {
            return LoudnessInfo {
                target_i: TARGET_LUFS,
                ..LoudnessInfo::default()
            };
        }
    };
    let measured_lra = f64_at(volume, "measured_lra").unwrap_or(0.0).clamp(0.0, 40.0);
    let measured_tp = f64_at(volume, "measured_tp").unwrap_or(0.0).clamp(-30.0, 12.0);
    let gain_db = (TARGET_LUFS - measured_i).clamp(-12.0, 9.0);
    LoudnessInfo {
        valid: true,
        measured_i,
        measured_lra,
        measured_tp,
        target_i: TARGET_LUFS,
        gain_db,
    }
}

#[derive(Clone, Debug)]
struct SubtitleTrack {
    id: String,
    lan: String,
    lan_doc: String,
    url: String,
    ai_type: i32,
    is_ai: bool,
    author: String,
    order: usize,
}

fn lan_priority(lan: &str) -> i32 {
    match lan {
        "zh-CN" | "zh-Hans" => 0,
        "zh-Hant" | "zh-HK" | "zh-TW" => 1,
        "zh" | "ai-zh" => 2,
        "en-US" | "en" | "ai-en" => 3,
        _ if lan.starts_with("zh") => 2,
        _ => 4,
    }
}

/// Normalize Bilibili `/x/player/wbi/v2` (or `view`) subtitle track metadata
/// into a stable, sorted list distinguishing creator uploads and official AI
/// subtitles.
pub fn parse_subtitle_tracks(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("字幕信息解析失败：{}", error))?;
    let code = root.i64_at("code") as i32;
    if code != 0 {
        return Err("字幕信息获取失败".to_string());
    }
    let data = root
        .get("data")
        .filter(|node| matches!(node, Json::Obj(_)))
        .ok_or_else(|| "字幕数据为空".to_string())?;
    let need_login = data.bool_at("need_login_subtitle");
    let subtitle = data.get("subtitle").filter(|node| matches!(node, Json::Obj(_)));
    let list = subtitle
        .and_then(|node| {
            node.get("subtitles")
                .and_then(Json::as_array)
                .filter(|items| !items.is_empty())
                .or_else(|| node.get("list").and_then(Json::as_array))
        })
        .unwrap_or(&[]);

    let raw_count = list.len();
    let mut tracks: Vec<SubtitleTrack> = Vec::with_capacity(list.len());
    let mut seen_urls: Vec<String> = Vec::new();
    for (order, entry) in list.iter().enumerate() {
        if !matches!(entry, Json::Obj(_)) {
            continue;
        }
        let url = https_url(entry.str_at("subtitle_url"));
        if url.is_empty() || seen_urls.contains(&url) {
            continue;
        }
        seen_urls.push(url.clone());
        let id = {
            let text = entry.str_at("id_str").trim();
            if !text.is_empty() {
                text.to_string()
            } else {
                entry.i64_at("id").to_string()
            }
        };
        let lan = entry.str_at("lan").trim().to_string();
        let lan_doc = {
            let doc = clean_text(entry.str_at("lan_doc"), true);
            if doc.is_empty() { lan.clone() } else { doc }
        };
        let ai_type = entry.i64_at("ai_type") as i32;
        let type_code = entry.i64_at("type") as i32;
        let is_ai = ai_type > 0 || type_code == 1 || lan.starts_with("ai-");
        let author = clean_text(entry.path_str(&["author", "name"]), true);
        tracks.push(SubtitleTrack {
            id,
            lan,
            lan_doc,
            url,
            ai_type,
            is_ai,
            author,
            order,
        });
    }

    tracks.sort_by(|a, b| {
        a.is_ai
            .cmp(&b.is_ai)
            .then_with(|| lan_priority(&a.lan).cmp(&lan_priority(&b.lan)))
            .then_with(|| a.order.cmp(&b.order))
    });

    let mut out = String::with_capacity(128 + tracks.len() * 192);
    out.push_str("{\"version\":1,\"need_login\":");
    out.push_str(if need_login { "true" } else { "false" });
    out.push_str(",\"raw_count\":");
    out.push_str(&raw_count.to_string());
    out.push_str(",\"tracks\":[");
    for (index, track) in tracks.iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        out.push_str("{\"id\":");
        out.push_str(&quote(&track.id));
        out.push_str(",\"lan\":");
        out.push_str(&quote(&track.lan));
        out.push_str(",\"lan_doc\":");
        out.push_str(&quote(&track.lan_doc));
        out.push_str(",\"url\":");
        out.push_str(&quote(&track.url));
        out.push_str(",\"is_ai\":");
        out.push_str(if track.is_ai { "true" } else { "false" });
        out.push_str(",\"ai_type\":");
        out.push_str(&track.ai_type.to_string());
        out.push_str(",\"author\":");
        out.push_str(&quote(&track.author));
        out.push('}');
    }
    out.push_str("]}");
    Ok(out)
}

#[derive(Clone, Debug)]
struct SubtitleCue {
    from_ms: i64,
    to_ms: i64,
    text: String,
}

/// Normalize a Bilibili BCC subtitle JSON payload (`body: [{from, to, content}]`)
/// into millisecond-sorted cues ready for O(1)/O(log N) playback lookup.
pub fn parse_subtitle_bcc(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("字幕内容解析失败：{}", error))?;
    let items = root
        .get("body")
        .or_else(|| root.path(&["data", "body"]))
        .and_then(Json::as_array)
        .ok_or_else(|| "字幕内容为空".to_string())?;
    let mut cues: Vec<SubtitleCue> = Vec::with_capacity(items.len());
    for entry in items {
        if !matches!(entry, Json::Obj(_)) {
            continue;
        }
        let Some(from_s) = f64_at(entry, "from") else {
            continue;
        };
        let Some(to_s) = f64_at(entry, "to") else {
            continue;
        };
        if !from_s.is_finite() || !to_s.is_finite() || from_s < 0.0 || to_s < from_s {
            continue;
        }
        let normalized = entry
            .str_at("content")
            .replace("\r\n", "\n")
            .replace('\r', "\n");
        let text = normalized.trim().to_string();
        if text.is_empty() {
            continue;
        }
        let from_ms = (from_s * 1000.0).round().max(0.0) as i64;
        let to_ms = ((to_s * 1000.0).round() as i64).max(from_ms + 150);
        cues.push(SubtitleCue {
            from_ms,
            to_ms,
            text,
        });
    }
    cues.sort_by(|a, b| a.from_ms.cmp(&b.from_ms).then_with(|| a.to_ms.cmp(&b.to_ms)));
    let mut out = String::with_capacity(64 + cues.len() * 64);
    out.push_str("{\"version\":1,\"cues\":[");
    for (index, cue) in cues.iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        out.push_str("{\"from_ms\":");
        out.push_str(&cue.from_ms.to_string());
        out.push_str(",\"to_ms\":");
        out.push_str(&cue.to_ms.to_string());
        out.push_str(",\"text\":");
        out.push_str(&quote(&cue.text));
        out.push('}');
    }
    out.push_str("]}");
    Ok(out)
}

/// Normalize Bilibili `/x/player/videoshot?bvid=...&cid=...&index=1` response
/// into sprite sheet metadata + sorted second timestamps.
pub fn parse_videoshot(body: &str) -> Result<String, String> {
    let root = json::parse(body).map_err(|error| format!("缩略图信息解析失败：{}", error))?;
    if root.i64_at("code") as i32 != 0 {
        return Err("缩略图信息获取失败".to_string());
    }
    let data = root
        .get("data")
        .filter(|node| matches!(node, Json::Obj(_)))
        .ok_or_else(|| "缩略图数据为空".to_string())?;
    let raw_x_len = data.i64_at("img_x_len") as i32;
    let raw_y_len = data.i64_at("img_y_len") as i32;
    let img_x_len = if raw_x_len > 0 { raw_x_len.clamp(1, 50) } else { 10 };
    let img_y_len = if raw_y_len > 0 { raw_y_len.clamp(1, 50) } else { 10 };
    let img_x_size = (data.i64_at("img_x_size") as i32).max(0);
    let img_y_size = (data.i64_at("img_y_size") as i32).max(0);
    let pvdata = https_url(data.str_at("pvdata"));

    let mut images: Vec<String> = Vec::new();
    if let Some(items) = data.get("image").and_then(Json::as_array) {
        for item in items {
            if let Some(raw) = item.as_str() {
                let normalized = https_url(raw);
                if !normalized.is_empty() {
                    images.push(normalized);
                }
            }
        }
    }

    let mut index: Vec<i64> = Vec::new();
    if let Some(items) = data.get("index").and_then(Json::as_array) {
        index.reserve(items.len());
        for item in items {
            if let Some(sec) = item.as_i64() {
                index.push(sec.max(0));
            }
        }
    }

    let mut out = String::with_capacity(256 + images.len() * 96 + index.len() * 5);
    let _ = write!(
        out,
        "{{\"version\":1,\"img_x_len\":{},\"img_y_len\":{},\"img_x_size\":{},\"img_y_size\":{},\"pvdata\":{},\"images\":[",
        img_x_len,
        img_y_len,
        img_x_size,
        img_y_size,
        quote(&pvdata)
    );
    for (i, url) in images.iter().enumerate() {
        if i > 0 {
            out.push(',');
        }
        out.push_str(&quote(url));
    }
    out.push_str("],\"index\":[");
    for (i, sec) in index.iter().enumerate() {
        if i > 0 {
            out.push(',');
        }
        out.push_str(&sec.to_string());
    }
    out.push_str("]}");
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE: &str = r#"{
      "code":0,
      "data":{
        "quality":64,
        "format":"mp4720",
        "timelength":69233,
        "accept_quality":[64,16],
        "durl":[{"url":"https://cdn.example/video.mp4","length":69233,"size":6745449}]
      }
    }"#;

    const DASH_SAMPLE: &str = r#"{
      "code":0,
      "data":{
        "quality":80,
        "accept_quality":[80,64,32,16],
        "timelength":404000,
        "dash":{
          "duration":404,
          "video":[
            {"id":80,"codecid":7,"codecs":"avc1.640032","width":1920,"height":1080,"bandwidth":2200000,
            "base_url":"https://upos.example.bilivideo.com/v80.m4s",
            "segment_base":{"initialization":"0-916","index_range":"917-1952"}},
            {"id":32,"codecid":7,"codecs":"avc1.640033","width":852,"height":480,"bandwidth":444901,
            "base_url":"https://upos.example.bilivideo.com/v32.m4s",
            "segment_base":{"initialization":"0-916","index_range":"917-1952"}}
          ],
          "audio":[{"id":30232,"codecs":"mp4a.40.2","bandwidth":93079,
            "base_url":"https://upos.example.bilivideo.com/a.m4s",
            "segment_base":{"initialization":"0-836","index_range":"837-1848"}}]
        }
      }
    }"#;

    fn sidx(entries: &[(u32, u32)]) -> Vec<u8> {
        let count = entries.len() as u16;
        let size = 32 + entries.len() * 12;
        let mut out = Vec::with_capacity(size);
        out.extend_from_slice(&(size as u32).to_be_bytes());
        out.extend_from_slice(b"sidx");
        out.push(0);
        out.extend_from_slice(&[0, 0, 0]);
        out.extend_from_slice(&1u32.to_be_bytes());
        out.extend_from_slice(&1000u32.to_be_bytes());
        out.extend_from_slice(&0u32.to_be_bytes());
        out.extend_from_slice(&0u32.to_be_bytes());
        out.extend_from_slice(&[0, 0]);
        out.extend_from_slice(&count.to_be_bytes());
        for (length, duration) in entries {
            out.extend_from_slice(&length.to_be_bytes());
            out.extend_from_slice(&duration.to_be_bytes());
            out.extend_from_slice(&0u32.to_be_bytes());
        }
        out
    }

    #[test]
    fn loads_real_shape_and_enters_ready() {
        let mut player = Player::new();
        player.begin_load(64).unwrap();
        player.load_playurl(SAMPLE).unwrap();
        assert_eq!(player.phase(), PHASE_READY);
        let snapshot = player.snapshot_json();
        assert!(snapshot.contains("\"quality\":64"));
        assert!(snapshot.contains("\"quality_label\":\"720P\""));
        assert!(snapshot.contains("\"duration_ms\":69233"));
        assert!(snapshot.contains("https://cdn.example/video.mp4"));
    }

    #[test]
    fn dash_waits_for_index_then_becomes_ready() {
        let mut player = Player::new();
        player.begin_load(80).unwrap();
        player.load_playurl(DASH_SAMPLE).unwrap();
        assert_eq!(player.phase(), PHASE_LOADING);
        let snapshot = player.snapshot_json();
        assert!(snapshot.contains("\"media_type\":\"dash\""));
        assert!(snapshot.contains("\"quality\":80"));
        assert!(snapshot.contains("\"quality_label\":\"1080P\""));
        let video = sidx(&[(1000, 5000), (1200, 5000)]);
        let audio = sidx(&[(300, 5000), (320, 5000)]);
        player.set_dash_index(&video, &audio).unwrap();
        assert_eq!(player.phase(), PHASE_READY);
        let snapshot = player.snapshot_json();
        assert!(snapshot.contains("\"start\":973"));
        assert!(snapshot.contains("\"segments\""));
    }

    #[test]
    fn switch_is_only_ready_after_index_and_apply_keeps_phase() {
        let mut player = Player::new();
        player.begin_load(80).unwrap();
        player.load_playurl(DASH_SAMPLE).unwrap();
        player.set_dash_index(&sidx(&[(1000, 5000)]), &sidx(&[(300, 5000)])).unwrap();
        player.event(EVENT_PLAY, 0).unwrap();
        let current = player.snapshot_json();
        assert!(current.contains("\"quality\":80"));
        player.begin_switch(80).unwrap_err(); // same quality
        player.begin_switch(32).unwrap();
        assert_eq!(player.switch_state(), SWITCH_PREPARING);
        player.load_switch_playurl(DASH_SAMPLE).unwrap();
        assert_eq!(player.switch_state(), SWITCH_PREPARING);
        player.set_switch_dash_index(&sidx(&[(1000, 5000)]), &sidx(&[(300, 5000)])).unwrap();
        assert_eq!(player.switch_state(), SWITCH_READY);
        player.apply_switch().unwrap();
        assert_eq!(player.phase(), PHASE_PLAYING);
        assert_eq!(player.switch_state(), SWITCH_NONE);
    }

    #[test]
    fn play_pause_buffer_and_end_are_guarded() {
        let mut player = Player::new();
        player.begin_load(64).unwrap();
        player.load_playurl(SAMPLE).unwrap();
        assert!(player.event(EVENT_PAUSE, 0).is_err());
        player.event(EVENT_PLAY, 0).unwrap();
        assert_eq!(player.phase(), PHASE_PLAYING);
        player.event(EVENT_BUFFER_START, 0).unwrap();
        assert_eq!(player.phase(), PHASE_BUFFERING);
        player.event(EVENT_BUFFER_END, 0).unwrap();
        assert_eq!(player.phase(), PHASE_PLAYING);
        player.event(EVENT_PAUSE, 0).unwrap();
        assert_eq!(player.phase(), PHASE_PAUSED);
        player.event(EVENT_PLAY, 0).unwrap();
        player.event(EVENT_ENDED, 0).unwrap();
        assert_eq!(player.phase(), PHASE_ENDED);
        player.event(EVENT_RESET, 0).unwrap();
        assert_eq!(player.phase(), PHASE_IDLE);
    }

    #[test]
    fn api_error_becomes_failed() {
        let mut player = Player::new();
        player.begin_load(64).unwrap();
        assert!(player
            .load_playurl(r#"{"code":-10403,"message":"no permission"}"#)
            .is_err());
        assert_eq!(player.phase(), PHASE_FAILED);
        assert!(player.snapshot_json().contains("\"error\":3"));
    }

    #[test]
    fn part_switch_uses_the_same_prepared_pipeline_and_updates_cid() {
        let mut player = Player::new();
        player.set_parts(1001, r#"{"parts":[{"cid":1001,"page":1,"title":"上","duration":100},{"cid":1002,"page":2,"title":"下","duration":120}]}"#).unwrap();
        player.begin_load(64).unwrap();
        player.load_playurl(SAMPLE).unwrap();
        player.event(EVENT_PLAY, 0).unwrap();
        player.set_speed(1.5).unwrap();
        player.begin_switch(64).unwrap_err();
        player.begin_part_switch(1001).unwrap_err();
        player.begin_part_switch(1002).unwrap();
        player.load_switch_playurl(SAMPLE).unwrap();
        assert_eq!(player.switch_state(), SWITCH_READY);
        player.apply_switch().unwrap();
        assert_eq!(player.current_cid, 1002);
        assert_eq!(player.phase(), PHASE_PLAYING);
        let snapshot = player.snapshot_json();
        assert!(snapshot.contains("\"current_cid\":1002"));
        assert!(snapshot.contains("\"speed\":1.50"));
        assert!(snapshot.contains("\"title\":\"下\""));
    }

    #[test]
    fn rejects_unknown_speed_and_part() {
        let mut player = Player::new();
        assert!(player.set_speed(3.0).is_err());
        player.set_parts(1, r#"{"parts":[{"cid":1,"page":1,"title":"一","duration":1}]}"#).unwrap();
        player.begin_load(64).unwrap();
        player.load_playurl(SAMPLE).unwrap();
        assert!(player.begin_part_switch(99).is_err());
    }

    #[test]
    fn prefers_a_standard_bilivideo_mirror() {
        let mut player = Player::new();
        player.begin_load(64).unwrap();
        player
            .load_playurl(
                r#"{"code":0,"data":{"quality":64,"timelength":1000,"accept_quality":[64],"durl":[{"url":"https://edge.mountaintoys.cn:4483/a.mp4","backup_url":["https://upos.example.bilivideo.com/a.mp4"]}]}}"#,
            )
            .unwrap();
        let snapshot = player.snapshot_json();
        assert!(snapshot.contains("https://upos.example.bilivideo.com/a.mp4"));
        assert!(!snapshot.contains("mountaintoys"));
    }

    #[test]
    fn selects_the_actual_quality_not_the_requested_one() {
        let mut player = Player::new();
        player.begin_load(64).unwrap();
        player
            .load_playurl(
                r#"{"code":0,"data":{"quality":16,"format":"mp4","timelength":1000,"accept_quality":[16],"durl":[{"url":"http://cdn.example/a.mp4","length":1000}]}}"#,
            )
            .unwrap();
        let snapshot = player.snapshot_json();
        assert!(snapshot.contains("\"quality\":16"));
        assert!(snapshot.contains("\"quality_label\":\"360P\""));
        assert!(snapshot.contains("https://cdn.example/a.mp4"));
    }

    #[test]
    fn loudness_parses_real_volume_and_ignores_sentinel() {
        let mut player = Player::new();
        player.begin_load(64).unwrap();
        player
            .load_playurl(
                r#"{"code":0,"data":{"quality":64,"timelength":1000,"accept_quality":[64,32,16],
                  "volume":{"measured_i":-20.5,"measured_lra":8.2,"measured_tp":-1.5,"target_i":-14},
                  "durl":[{"url":"https://cdn.example/a.mp4","length":1000}]}}"#,
            )
            .unwrap();
        let snapshot = player.snapshot_json();
        assert!(snapshot.contains("\"valid\":true"));
        assert!(snapshot.contains("\"measured_i\":-20.50"));
        assert!(snapshot.contains("\"gain_db\":5.50"));
        assert!(snapshot.contains("\"accept_quality\":[64]"));

        // Bilibili returns 0.001 when unmeasured; must not apply fake gain.
        let mut unmeasured = Player::new();
        unmeasured.begin_load(64).unwrap();
        unmeasured
            .load_playurl(
                r#"{"code":0,"data":{"quality":64,"timelength":1000,"accept_quality":[64],
                  "volume":{"measured_i":0.001,"measured_lra":0.001,"measured_tp":0.001},
                  "durl":[{"url":"https://cdn.example/a.mp4","length":1000}]}}"#,
            )
            .unwrap();
        assert!(unmeasured.snapshot_json().contains("\"valid\":false"));
    }

    #[test]
    fn merged_high_1080p_switch_rejects_duplicate_tier() {
        let body = r#"{
          "code":0,
          "data":{
            "quality":116,
            "accept_quality":[116,112,80],
            "timelength":100000,
            "dash":{
              "duration":100,
              "video":[
                {"id":116,"codecid":7,"codecs":"avc1.640032","width":1920,"height":1080,"frameRate":"60.000","bandwidth":8000000,
                 "base_url":"https://upos.example/v116.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
                {"id":112,"codecid":7,"codecs":"avc1.640032","width":1920,"height":1080,"frameRate":"30.000","bandwidth":5000000,
                 "base_url":"https://upos.example/v112.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
                {"id":80,"codecid":7,"codecs":"avc1.640032","width":1920,"height":1080,"frameRate":"30.000","bandwidth":2500000,
                 "base_url":"https://upos.example/v80.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}
              ],
              "audio":[{"id":30232,"codecs":"mp4a.40.2","bandwidth":93079,
                "base_url":"https://upos.example/a.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}]
            }
          }
        }"#;
        let mut player = Player::new();
        player.begin_load(116).unwrap();
        player.load_playurl(body).unwrap();
        player.set_dash_index(&sidx(&[(1000, 5000)]), &sidx(&[(300, 5000)])).unwrap();
        assert!(player.begin_switch(112).is_err());
        assert!(player.begin_switch(80).is_ok());
    }

    #[test]
    fn subtitle_tracks_sorts_creator_before_ai_and_normalizes_urls() {
        let v2 = r#"{
          "code":0,
          "data":{
            "need_login_subtitle":false,
            "subtitle":{
              "subtitles":[
                {"id":101,"id_str":"101","lan":"ai-zh","lan_doc":"中文（自动生成）","ai_type":1,"type":1,"subtitle_url":"//aisubtitle.hdslb.com/bfs/ai_subtitle/a.json"},
                {"id":102,"id_str":"102","lan":"en-US","lan_doc":"英语","ai_type":0,"type":0,"subtitle_url":"http://i0.hdslb.com/bfs/subtitle/en.json"},
                {"id":103,"id_str":"103","lan":"zh-CN","lan_doc":"中文（中国）","ai_type":0,"type":0,"subtitle_url":"//i0.hdslb.com/bfs/subtitle/zh.json","author":{"name":"字幕君"}},
                {"id":104,"id_str":"104","lan":"zh-HK","lan_doc":"中文（香港）","ai_type":0,"type":0,"subtitle_url":""}
              ]
            }
          }
        }"#;
        let out = parse_subtitle_tracks(v2).unwrap();
        let parsed = json::parse(&out).unwrap();
        assert_eq!(parsed.i64_at("raw_count"), 4);
        assert!(!parsed.bool_at("need_login"));
        let tracks = parsed.get("tracks").and_then(Json::as_array).unwrap();
        assert_eq!(tracks.len(), 3);
        assert_eq!(tracks[0].str_at("lan"), "zh-CN");
        assert!(!tracks[0].bool_at("is_ai"));
        assert_eq!(tracks[0].str_at("author"), "字幕君");
        assert_eq!(tracks[0].str_at("url"), "https://i0.hdslb.com/bfs/subtitle/zh.json");
        assert_eq!(tracks[1].str_at("lan"), "en-US");
        assert!(!tracks[1].bool_at("is_ai"));
        assert_eq!(tracks[1].str_at("url"), "https://i0.hdslb.com/bfs/subtitle/en.json");
        assert_eq!(tracks[2].str_at("lan"), "ai-zh");
        assert!(tracks[2].bool_at("is_ai"));
        assert_eq!(tracks[2].i64_at("ai_type"), 1);
    }

    #[test]
    fn subtitle_bcc_parses_and_sorts_cues_in_milliseconds() {
        let bcc = r#"{
          "font_size":0.4,
          "body":[
            {"from":5.2,"to":8.0,"content":"第二句\r\n换行"},
            {"from":1.25,"to":3.5,"content":"  第一句  "},
            {"from":2.0,"to":4.0,"content":"   "}
          ]
        }"#;
        let out = parse_subtitle_bcc(bcc).unwrap();
        let parsed = json::parse(&out).unwrap();
        let cues = parsed.get("cues").and_then(Json::as_array).unwrap();
        assert_eq!(cues.len(), 2);
        assert_eq!(cues[0].i64_at("from_ms"), 1250);
        assert_eq!(cues[0].i64_at("to_ms"), 3500);
        assert_eq!(cues[0].str_at("text"), "第一句");
        assert_eq!(cues[1].i64_at("from_ms"), 5200);
        assert_eq!(cues[1].i64_at("to_ms"), 8000);
        assert_eq!(cues[1].str_at("text"), "第二句\n换行");
    }

    #[test]
    fn videoshot_parses_sprite_metadata_and_index() {
        let raw = r#"{
          "code":0,
          "data":{
            "pvdata":"//boss.hdslb.com/videoshot/a.bin",
            "img_x_len":10,
            "img_y_len":10,
            "img_x_size":480,
            "img_y_size":270,
            "image":["//bimp.hdslb.com/videoshot/a-0001.jpg","http://bimp.hdslb.com/videoshot/a-0002.jpg"],
            "index":[0,0,5,10,15]
          }
        }"#;
        let out = parse_videoshot(raw).unwrap();
        let parsed = json::parse(&out).unwrap();
        assert_eq!(parsed.i64_at("img_x_len"), 10);
        assert_eq!(parsed.i64_at("img_y_len"), 10);
        assert_eq!(parsed.i64_at("img_x_size"), 480);
        assert_eq!(parsed.i64_at("img_y_size"), 270);
        assert_eq!(parsed.str_at("pvdata"), "https://boss.hdslb.com/videoshot/a.bin");
        let images = parsed.get("images").and_then(Json::as_array).unwrap();
        assert_eq!(images.len(), 2);
        assert_eq!(images[0].as_str().unwrap(), "https://bimp.hdslb.com/videoshot/a-0001.jpg");
        assert_eq!(images[1].as_str().unwrap(), "https://bimp.hdslb.com/videoshot/a-0002.jpg");
        let index = parsed.get("index").and_then(Json::as_array).unwrap();
        assert_eq!(index.len(), 5);
        assert_eq!(index[2].as_i64(), Some(5));
    }

    #[test]
    fn video_only_dash_loads_index_and_enters_ready() {
        let mut p = Player::new();
        p.begin_load(116).unwrap();
        let body = r#"{
          "code":0,
          "data":{
            "quality":64,
            "accept_quality":[64,32,16],
            "timelength":307433,
            "dash":{
              "duration":308,
              "video":[
                {"id":64,"codecid":7,"codecs":"avc1.640033","width":1280,"height":720,"frameRate":"30.000","bandwidth":900000,
                 "base_url":"https://upos.example.bilivideo.com/v64.m4s","segment_base":{"initialization":"0-937","index_range":"938-1721"}}
              ],
              "audio":null,
              "dolby":{"type":0,"audio":null},
              "flac":null
            }
          }
        }"#;
        p.load_playurl(body).unwrap();
        assert_eq!(p.phase(), PHASE_LOADING);
        let mut v_sidx = Vec::with_capacity(44);
        v_sidx.extend_from_slice(&44u32.to_be_bytes());
        v_sidx.extend_from_slice(b"sidx");
        v_sidx.push(0);
        v_sidx.extend_from_slice(&[0, 0, 0]);
        v_sidx.extend_from_slice(&1u32.to_be_bytes());
        v_sidx.extend_from_slice(&1000u32.to_be_bytes());
        v_sidx.extend_from_slice(&0u32.to_be_bytes());
        v_sidx.extend_from_slice(&0u32.to_be_bytes());
        v_sidx.extend_from_slice(&[0, 0]);
        v_sidx.extend_from_slice(&1u16.to_be_bytes());
        v_sidx.extend_from_slice(&500u32.to_be_bytes());
        v_sidx.extend_from_slice(&2000u32.to_be_bytes());
        v_sidx.extend_from_slice(&0u32.to_be_bytes());
        p.set_dash_index(&v_sidx, &[]).unwrap();
        assert_eq!(p.phase(), PHASE_READY);
        let snap = p.snapshot_json();
        assert!(snap.contains("\"audio\":null"));
    }

    #[test]
    fn dash_null_or_unsupported_falls_back_to_durl_when_available() {
        let mut p = Player::new();
        p.begin_load(64).unwrap();
        let body = r#"{
          "code":0,
          "data":{
            "quality":64,
            "format":"mp4720",
            "timelength":12000,
            "accept_quality":[64],
            "dash":null,
            "durl":[{"url":"https://upos.example.bilivideo.com/v.mp4","length":12000,"size":1024000}]
          }
        }"#;
        p.load_playurl(body).unwrap();
        assert_eq!(p.phase(), PHASE_READY);
        assert!(p.snapshot_json().contains("\"media_type\":\"progressive\""));

        let mut p2 = Player::new();
        p2.begin_load(64).unwrap();
        let hevc_with_durl = r#"{
          "code":0,
          "data":{
            "quality":64,
            "format":"mp4720",
            "timelength":12000,
            "accept_quality":[64],
            "dash":{
              "duration":12,
              "video":[{"id":64,"codecid":12,"codecs":"hvc1.1.6.L120.90","width":1280,"height":720,"frameRate":"30.000","bandwidth":900000,
                "base_url":"https://upos.example/hevc.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}],
              "audio":null
            },
            "durl":[{"url":"https://upos.example.bilivideo.com/v.mp4","length":12000,"size":1024000}]
          }
        }"#;
        p2.load_playurl(hevc_with_durl).unwrap();
        assert_eq!(p2.phase(), PHASE_READY);
        assert!(p2.snapshot_json().contains("\"media_type\":\"progressive\""));
    }

    #[test]
    fn native_dash_mode_skips_sidx_and_applies_hevc_caps() {
        let mut p = Player::new();
        p.set_capabilities(
            CodecCaps {
                allow_hevc: true,
                allow_av1: false,
                max_height: 2160,
                max_fps: 60,
            },
            true,
        );
        p.begin_load(120).unwrap();
        let body = r#"{
          "code":0,
          "data":{
            "quality":120,
            "accept_quality":[120,80],
            "timelength":120000,
            "dash":{
              "duration":120,
              "video":[
                {"id":120,"codecid":12,"codecs":"hvc1.1.6.L150.90","width":3840,"height":2160,"frameRate":"60.000","bandwidth":11000000,
                 "base_url":"https://upos.example/hevc4k.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
                {"id":80,"codecid":7,"codecs":"avc1.640032","width":1920,"height":1080,"frameRate":"30.000","bandwidth":3000000,
                 "base_url":"https://upos.example/avc80.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}
              ],
              "audio":[{"id":30232,"codecs":"mp4a.40.2","bandwidth":93079,
                "base_url":"https://upos.example/a.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}]
            }
          }
        }"#;
        p.load_playurl(body).unwrap();
        assert_eq!(p.phase(), PHASE_READY);
        assert!(p.snapshot_json().contains("\"quality\":120"));

        p.begin_switch(80).unwrap();
        p.load_switch_playurl(body).unwrap();
        assert_eq!(p.switch_state(), SWITCH_READY);
        p.apply_switch().unwrap();
        assert!(p.snapshot_json().contains("\"quality\":80"));
    }
}
