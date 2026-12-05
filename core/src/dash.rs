//! DASH resource parsing and sidx segmentation.
//!
//! Bilibili returns separate fragmented-MP4 tracks for video and audio. The
//! core chooses AVC/AAC resources (the codecs the 2017 iPad decodes in
//! hardware on iOS 10), keeps the exact byte ranges, and turns the sidx index
//! into HLS-sized segments. Actual transport and playback stay in UIKit /
//! AVFoundation.

use crate::json::{quote, Json};
use crate::media::{
    filter_accept_quality, https_url, normalize_preferred_qn, preferred_url, quality_label,
};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Segment {
    pub start: i64,
    pub end: i64,
    pub duration_ms: i64,
}

#[derive(Clone, Debug)]
pub struct Track {
    pub id: i32,
    pub codec: String,
    pub codecid: i32,
    pub bandwidth: i64,
    pub width: i32,
    pub height: i32,
    pub frame_rate: String,
    pub url: String,
    pub backup_urls: Vec<String>,
    pub init_start: i64,
    pub init_end: i64,
    pub index_start: i64,
    pub index_end: i64,
    pub segments: Vec<Segment>,
}

impl Track {
    pub fn has_index(&self) -> bool {
        !self.segments.is_empty()
    }

    fn to_json(&self) -> String {
        let mut out = String::with_capacity(512 + self.segments.len() * 48);
        out.push_str("{\"id\":");
        out.push_str(&self.id.to_string());
        out.push_str(",\"codec\":");
        out.push_str(&quote(&self.codec));
        out.push_str(",\"codecid\":");
        out.push_str(&self.codecid.to_string());
        out.push_str(",\"bandwidth\":");
        out.push_str(&self.bandwidth.to_string());
        out.push_str(",\"width\":");
        out.push_str(&self.width.to_string());
        out.push_str(",\"height\":");
        out.push_str(&self.height.to_string());
        out.push_str(",\"frame_rate\":");
        out.push_str(&quote(&self.frame_rate));
        out.push_str(",\"url\":");
        out.push_str(&quote(&self.url));
        out.push_str(",\"backup_urls\":[");
        for (index, url) in self.backup_urls.iter().enumerate() {
            if index > 0 { out.push(','); }
            out.push_str(&quote(url));
        }
        out.push(']');
        out.push_str(",\"init_start\":");
        out.push_str(&self.init_start.to_string());
        out.push_str(",\"init_end\":");
        out.push_str(&self.init_end.to_string());
        out.push_str(",\"index_start\":");
        out.push_str(&self.index_start.to_string());
        out.push_str(",\"index_end\":");
        out.push_str(&self.index_end.to_string());
        out.push_str(",\"segments\":[");
        for (index, segment) in self.segments.iter().enumerate() {
            if index > 0 {
                out.push(',');
            }
            out.push_str("{\"start\":");
            out.push_str(&segment.start.to_string());
            out.push_str(",\"end\":");
            out.push_str(&segment.end.to_string());
            out.push_str(",\"duration_ms\":");
            out.push_str(&segment.duration_ms.to_string());
            out.push('}');
        }
        out.push_str("]}");
        out
    }
}

#[derive(Clone, Debug)]
pub struct DashSelection {
    pub requested_qn: i32,
    pub quality: i32,
    pub quality_label: String,
    pub duration_ms: i64,
    pub accept_quality: Vec<i32>,
    pub video: Track,
    pub audio: Option<Track>,
}

impl DashSelection {
    pub fn to_json(&self) -> String {
        let audio_segs = self.audio.as_ref().map_or(0, |track| track.segments.len());
        let mut out = String::with_capacity(1400 + (self.video.segments.len() + audio_segs) * 48);
        out.push_str("{\"requested_qn\":");
        out.push_str(&self.requested_qn.to_string());
        out.push_str(",\"quality\":");
        out.push_str(&self.quality.to_string());
        out.push_str(",\"quality_label\":");
        out.push_str(&quote(&self.quality_label));
        out.push_str(",\"duration_ms\":");
        out.push_str(&self.duration_ms.to_string());
        out.push_str(",\"accept_quality\":[");
        for (index, qn) in self.accept_quality.iter().enumerate() {
            if index > 0 {
                out.push(',');
            }
            out.push_str(&qn.to_string());
        }
        out.push_str("],\"video\":");
        out.push_str(&self.video.to_json());
        out.push_str(",\"audio\":");
        match &self.audio {
            Some(audio) => out.push_str(&audio.to_json()),
            None => out.push_str("null"),
        }
        out.push('}');
        out
    }

    pub fn complete(&self) -> bool {
        self.video.has_index() && self.audio.as_ref().map_or(true, Track::has_index)
    }
}

fn track_urls(node: &Json) -> (String, Vec<String>) {
    let primary = {
        let value = node.str_at("base_url");
        if value.is_empty() { node.str_at("baseUrl") } else { value }
    };
    let mut backups = Vec::new();
    let array = node
        .get("backup_url")
        .or_else(|| node.get("backupUrl"))
        .and_then(Json::as_array);
    if let Some(items) = array {
        for item in items {
            if let Some(text) = item.as_str() {
                let candidate = https_url(text);
                if !candidate.is_empty() && !backups.contains(&candidate) {
                    backups.push(candidate);
                }
            }
        }
    }
    let primary_url = https_url(primary);
    let preferred = preferred_url(&primary_url, &backups);
    // Never discard the server's original primary just because a standard
    // mirror was preferred. The app's CDN table may still choose either one.
    if preferred != primary_url && !backups.contains(&primary_url) {
        backups.insert(0, primary_url);
    }
    (preferred, backups)
}


fn parse_range(text: &str) -> Option<(i64, i64)> {
    let (start, end) = text.trim().split_once('-')?;
    let start = start.parse::<i64>().ok()?;
    let end = end.parse::<i64>().ok()?;
    if start < 0 || end < start {
        return None;
    }
    Some((start, end))
}

fn segment_base(node: &Json) -> Option<(i64, i64, i64, i64)> {
    let base = node
        .get("segment_base")
        .or_else(|| node.get("SegmentBase"))
        .or(Some(node))?;
    let init = {
        let value = base.str_at("initialization");
        if value.is_empty() { base.str_at("Initialization") } else { value }
    };
    let index = {
        let value = base.str_at("index_range");
        if value.is_empty() { base.str_at("indexRange") } else { value }
    };
    let (init_start, init_end) = parse_range(init)?;
    let (index_start, index_end) = parse_range(index)?;
    Some((init_start, init_end, index_start, index_end))
}

fn parse_track(node: &Json) -> Option<Track> {
    let (url, backup_urls) = track_urls(node);
    if url.is_empty() {
        return None;
    }
    let (init_start, init_end, index_start, index_end) = segment_base(node)?;
    let frame_rate = {
        let text = {
            let value = node.str_at("frameRate");
            if value.is_empty() { node.str_at("frame_rate") } else { value }
        };
        if !text.is_empty() {
            text.to_string()
        } else {
            let numeric = node.i64_at("frameRate");
            if numeric > 0 { numeric.to_string() } else { node.i64_at("frame_rate").to_string() }
        }
    };
    Some(Track {
        id: node.i64_at("id") as i32,
        codec: node.str_at("codecs").to_string(),
        codecid: node.i64_at("codecid") as i32,
        bandwidth: node.i64_at("bandwidth"),
        width: node.i64_at("width") as i32,
        height: node.i64_at("height") as i32,
        frame_rate,
        url,
        backup_urls,
        init_start,
        init_end,
        index_start,
        index_end,
        segments: Vec::new(),
    })
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct CodecCaps {
    pub allow_hevc: bool,
    pub allow_av1: bool,
    pub max_height: i32,
    pub max_fps: i32,
}

impl Default for CodecCaps {
    fn default() -> Self {
        // Exact iOS 10.3.3 hardware baseline: AVC only, up to 4K60.
        Self {
            allow_hevc: false,
            allow_av1: false,
            max_height: 2160,
            max_fps: 61,
        }
    }
}

fn is_avc(track: &Track) -> bool {
    track.codecid == 7 || track.codec.to_ascii_lowercase().starts_with("avc1")
}

fn is_hevc(track: &Track) -> bool {
    let lower = track.codec.to_ascii_lowercase();
    track.codecid == 12 || lower.starts_with("hev1") || lower.starts_with("hvc1")
}

fn is_av1(track: &Track) -> bool {
    track.codecid == 13 || track.codec.to_ascii_lowercase().starts_with("av01")
}

fn is_aac(track: &Track) -> bool {
    track.codec.to_ascii_lowercase().starts_with("mp4a")
}

fn codec_preference_rank(track: &Track, caps: CodecCaps) -> i32 {
    if track.id < 120 {
        // Up to 1080P60: prefer hardware AVC over HEVC/AV1 so legacy OMX HEVC
        // decoders don't stall on 2x playback B-frame/DPB reordering.
        if is_avc(track) {
            3
        } else if caps.allow_hevc && is_hevc(track) {
            2
        } else if caps.allow_av1 && is_av1(track) {
            1
        } else {
            0
        }
    } else if caps.allow_av1 && is_av1(track) {
        3
    } else if caps.allow_hevc && is_hevc(track) {
        2
    } else if is_avc(track) {
        1
    } else {
        0
    }
}

fn is_track_supported(track: &Track, caps: CodecCaps) -> bool {
    let codec_ok = is_avc(track)
        || (caps.allow_hevc && is_hevc(track))
        || (caps.allow_av1 && is_av1(track));
    if !codec_ok {
        return false;
    }
    if caps.max_height > 0 {
        let short_side = track.width.min(track.height);
        if short_side > caps.max_height {
            return false;
        }
    }
    if caps.max_fps > 0 {
        if let Some(fps) = parse_frame_rate(&track.frame_rate) {
            if fps > caps.max_fps as f64 + 1.0 {
                return false;
            }
        }
    }
    if caps == CodecCaps::default() {
        return track.id < 120 || (track.id == 120 && is_decodable_4k(track));
    }
    if track.id == 126 {
        return false;
    }
    if track.id == 125 && !caps.allow_hevc {
        return false;
    }
    true
}

fn h264_level(track: &Track) -> Option<i32> {
    let profile = track.codec.split('.').nth(1)?;
    let level = profile.get(profile.len().saturating_sub(2)..)?;
    i32::from_str_radix(level, 16).ok()
}

pub(crate) fn parse_frame_rate(raw: &str) -> Option<f64> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    if let Some((num_s, den_s)) = trimmed.split_once('/') {
        let num = num_s.trim().parse::<f64>().ok()?;
        let den = den_s.trim().parse::<f64>().ok()?;
        if !num.is_finite() || !den.is_finite() || num <= 0.0 || den <= 0.0 {
            return None;
        }
        return Some(num / den);
    }
    let val = trimmed.parse::<f64>().ok()?;
    if val.is_finite() && val > 0.0 {
        Some(val)
    } else {
        None
    }
}

/// Hardware probe on iPad7,3 / iOS 10.3.3 proved VideoToolbox hardware-decodes
/// both 4K30 Level 5.2 and 4K60 Level 5.2 (`avc1.640034`, 3840x2160) cleanly
/// when BNHLSServer clamps #EXT-X-STREAM-INF CODECS hex levels > 0x33 to 0x33.
/// Keep 4K bounded to AVC <= Level 5.2 and <= 60 fps.
fn is_decodable_4k(track: &Track) -> bool {
    let max_dim = track.width.max(track.height);
    let is_4k = track.id >= 120 || max_dim >= 3000;
    if !is_4k {
        return true;
    }
    let fps = parse_frame_rate(&track.frame_rate).unwrap_or(0.0);
    let level = h264_level(track).unwrap_or(0);
    fps > 0.0 && fps <= 61.0 && level > 0 && level <= 52
}

fn choose_video(videos: &[Track], requested_qn: i32, caps: CodecCaps) -> Option<Track> {
    let mut candidates: Vec<&Track> = videos
        .iter()
        .filter(|track| is_track_supported(track, caps))
        .collect();
    if candidates.is_empty() {
        return None;
    }
    let has_hd = candidates.iter().any(|track| track.id >= 64);
    if has_hd {
        candidates.retain(|track| track.id >= 64);
    }
    candidates.sort_by_key(|track| (track.id, codec_preference_rank(track, caps), track.bandwidth));
    let requested = if requested_qn <= 0 {
        i32::MAX
    } else {
        normalize_preferred_qn(requested_qn)
    };
    if let Some(track) = candidates
        .iter()
        .rev()
        .find(|track| track.id > 0 && track.id <= requested)
    {
        if (track.id == 116 || track.id == 112) && requested >= 116 {
            let best_116 = candidates
                .iter()
                .rev()
                .find(|candidate| candidate.id == 116)
                .copied();
            let best_112 = candidates
                .iter()
                .rev()
                .find(|candidate| candidate.id == 112)
                .copied();
            if let (Some(t116), Some(t112)) = (best_116, best_112) {
                // Keep 1080P+ when 1080P60 carries noticeably lower bitrate so 60fps never blurs detail.
                if t112.bandwidth > 0 && t112.bandwidth.saturating_mul(100) > t116.bandwidth.saturating_mul(115) {
                    return Some(t112.clone());
                }
            }
        }
        return Some((*track).clone());
    }
    if has_hd {
        candidates.first().map(|track| (*track).clone())
    } else {
        candidates.last().map(|track| (*track).clone())
    }
}

fn choose_audio(audios: &[Track]) -> Option<Track> {
    let mut candidates: Vec<&Track> = audios.iter().filter(|track| is_aac(track)).collect();
    candidates.sort_by_key(|track| track.bandwidth);
    candidates.last().map(|track| (*track).clone())
}

/// Quality rows must come from real supported tracks, not from the requested qn
/// or the server's preference list. Bilibili exposes both 112 (1080P+) and 116
/// (1080P60); we merge them into a single high-1080P row and omit 360P/480P
/// whenever any >=720P track is present.
fn accept_quality(data: &Json, videos: &[Track], caps: CodecCaps) -> Vec<i32> {
    let mut raw: Vec<i32> = videos
        .iter()
        .filter(|track| is_track_supported(track, caps))
        .map(|track| track.id)
        .filter(|id| *id > 0 && !quality_label(*id).is_empty())
        .collect();
    if raw.is_empty() && !videos.iter().any(|track| is_track_supported(track, caps)) {
        if let Some(items) = data.get("accept_quality").and_then(Json::as_array) {
            for item in items {
                if let Some(qn) = item.as_i64() {
                    let qn = qn as i32;
                    if qn > 0 {
                        raw.push(qn);
                    }
                }
            }
        }
    }
    filter_accept_quality(&raw)
}

/// Parse `data` (the object inside a successful playurl response) with default
/// iOS hardware baseline capabilities.
#[allow(dead_code)]
pub fn parse_dash(data: &Json, requested_qn: i32) -> Result<DashSelection, String> {
    parse_dash_with_caps(data, requested_qn, CodecCaps::default())
}

/// Parse `data` (the object inside a successful playurl response) using explicit
/// device codec capabilities. Returns a selection whose byte ranges are ready
/// immediately for native DASH engines or await `parse_sidx` for HLS adapters.
pub fn parse_dash_with_caps(
    data: &Json,
    requested_qn: i32,
    caps: CodecCaps,
) -> Result<DashSelection, String> {
    let dash = data
        .get("dash")
        .filter(|node| matches!(node, Json::Obj(_)))
        .ok_or_else(|| "当前视频没有可用的清晰度".to_string())?;
    let videos: Vec<Track> = dash
        .get("video")
        .and_then(Json::as_array)
        .map(|items| items.iter().filter_map(parse_track).collect())
        .unwrap_or_default();
    let audios: Vec<Track> = dash
        .get("audio")
        .and_then(Json::as_array)
        .map(|items| items.iter().filter_map(parse_track).collect())
        .unwrap_or_default();
    if videos.is_empty() {
        return Err("当前视频没有可用的视频流".to_string());
    }
    let video = choose_video(&videos, requested_qn, caps)
        .ok_or_else(|| "当前设备不支持该视频编码".to_string())?;
    let audio = if audios.is_empty() {
        None
    } else {
        Some(choose_audio(&audios).ok_or_else(|| "当前设备不支持该音频编码".to_string())?)
    };
    let duration = {
        let seconds = dash.get("duration").and_then(Json::as_i64).unwrap_or(0);
        if seconds > 0 {
            seconds * 1000
        } else {
            data.i64_at("timelength").max(0)
        }
    };
    let quality = video.id;
    let mut accept = accept_quality(data, &videos, caps);
    if quality == 112 {
        for qn in &mut accept {
            if *qn == 116 {
                *qn = 112;
            }
        }
        accept.dedup();
    }
    Ok(DashSelection {
        requested_qn,
        quality,
        quality_label: quality_label(quality).to_string(),
        duration_ms: duration,
        accept_quality: accept,
        video,
        audio,
    })
}

fn be32(bytes: &[u8], at: usize) -> Option<u32> {
    if at + 4 > bytes.len() {
        return None;
    }
    Some(u32::from_be_bytes([bytes[at], bytes[at + 1], bytes[at + 2], bytes[at + 3]]))
}

fn be16(bytes: &[u8], at: usize) -> Option<u16> {
    if at + 2 > bytes.len() {
        return None;
    }
    Some(u16::from_be_bytes([bytes[at], bytes[at + 1]]))
}

fn be64(bytes: &[u8], at: usize) -> Option<u64> {
    if at + 8 > bytes.len() {
        return None;
    }
    let mut value: u64 = 0;
    for index in 0..8 {
        value = (value << 8) | bytes[at + index] as u64;
    }
    Some(value)
}

/// Parse a sidx box fetched from `index_start..index_end` (inclusive). Segment
/// byte ranges are absolute offsets in the original `.m4s` resource.
pub fn parse_sidx(bytes: &[u8], index_start: i64) -> Result<Vec<Segment>, String> {
    if index_start < 0 {
        return Err("视频索引位置无效".to_string());
    }
    let mut offset = 0usize;
    while offset + 8 <= bytes.len() {
        let size = be32(bytes, offset).ok_or_else(|| "视频索引不完整".to_string())? as usize;
        if size < 8 || offset + size > bytes.len() {
            return Err("视频索引格式异常".to_string());
        }
        let kind = &bytes[offset + 4..offset + 8];
        if kind == b"sidx" {
            return parse_sidx_box(bytes, offset, size, index_start);
        }
        offset += size;
    }
    Err("没有找到视频分段索引".to_string())
}

fn parse_sidx_box(bytes: &[u8], offset: usize, size: usize, index_start: i64) -> Result<Vec<Segment>, String> {
    if size < 32 {
        return Err("视频索引过短".to_string());
    }
    let version = bytes[offset + 8];
    if version > 1 {
        return Err("不支持的分段索引版本".to_string());
    }
    let header = if version == 0 { 32 } else { 40 };
    if size < header {
        return Err("视频索引过短".to_string());
    }
    let timescale = be32(bytes, offset + 16).ok_or_else(|| "视频索引不完整".to_string())? as i64;
    if timescale <= 0 {
        return Err("视频时间基无效".to_string());
    }
    let (first_offset, count_at) = if version == 0 {
        (be32(bytes, offset + 24).ok_or_else(|| "视频索引不完整".to_string())? as i64, offset + 30)
    } else {
        let raw = be64(bytes, offset + 28).ok_or_else(|| "视频索引不完整".to_string())?;
        let fo = i64::try_from(raw).map_err(|_| "视频索引偏移无效".to_string())?;
        (fo, offset + 38)
    };
    let count = be16(bytes, count_at)
        .ok_or_else(|| "视频索引不完整".to_string())? as usize;
    if count > 50_000 || header + count * 12 > size {
        return Err("视频分片数量异常".to_string());
    }
    let media_start = index_start + offset as i64 + size as i64 + first_offset;
    let mut cursor = media_start;
    let mut segments = Vec::with_capacity(count);
    for index in 0..count {
        let entry = offset + header + index * 12;
        let word1 = be32(bytes, entry).ok_or_else(|| "视频索引不完整".to_string())?;
        let duration = be32(bytes, entry + 4).ok_or_else(|| "视频索引不完整".to_string())? as i64;
        if word1 >> 31 != 0 {
            return Err("不支持分层视频索引".to_string());
        }
        let length = (word1 & 0x7fff_ffff) as i64;
        if length <= 0 {
            return Err("视频分片长度无效".to_string());
        }
        let duration_ms = ((duration * 1000 + timescale / 2) / timescale).max(1);
        segments.push(Segment {
            start: cursor,
            end: cursor + length - 1,
            duration_ms,
        });
        cursor += length;
    }
    Ok(segments)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::json;

    fn sample() -> Json {
        json::parse(
            r#"{
              "quality":64,
              "accept_quality":[80,64,32,16],
              "timelength":404000,
              "dash":{
                "duration":404,
                "video":[
                  {"id":32,"codecid":7,"codecs":"avc1.640033","width":852,"height":480,"bandwidth":444901,
                   "base_url":"https://edge.mountaintoys.cn:4483/v.m4s",
                   "backup_url":["https://upos.example.bilivideo.com/v32.m4s"],
                   "segment_base":{"initialization":"0-916","index_range":"917-1952"}},
                  {"id":16,"codecid":7,"codecs":"avc1.640033","width":640,"height":360,"bandwidth":310188,
                   "base_url":"https://upos.example.bilivideo.com/v16.m4s",
                   "segment_base":{"initialization":"0-916","index_range":"917-1952"}}
                ],
                "audio":[
                  {"id":30216,"codecs":"mp4a.40.2","bandwidth":65709,
                   "base_url":"https://upos.example.bilivideo.com/a16.m4s",
                   "segment_base":{"initialization":"0-836","index_range":"837-1848"}},
                  {"id":30232,"codecs":"mp4a.40.2","bandwidth":93079,
                   "base_url":"https://edge.mountaintoys.cn:4483/a.m4s",
                   "backup_url":["https://upos.example.bilivideo.com/a32.m4s"],
                   "segment_base":{"initialization":"0-836","index_range":"837-1848"}}
                ]
              }
            }"#,
        )
        .unwrap()
    }

    #[test]
    fn chooses_avc_and_highest_aac_and_prefers_bilivideo() {
        let selection = parse_dash(&sample(), 80).unwrap();
        assert_eq!(selection.quality, 32);
        assert_eq!(selection.quality_label, "480P");
        assert_eq!(selection.video.url, "https://upos.example.bilivideo.com/v32.m4s");
        let audio = selection.audio.as_ref().expect("expected audio track");
        assert_eq!(audio.url, "https://upos.example.bilivideo.com/a32.m4s");
        assert!(selection.video.backup_urls.iter().any(|url| url.contains("mountaintoys.cn")));
        assert!(audio.backup_urls.iter().any(|url| url.contains("mountaintoys.cn")));
        assert_eq!(selection.video.init_start, 0);
        assert_eq!(selection.video.index_end, 1952);
        assert!(!selection.complete());
    }

    fn sidx(count: u16) -> Vec<u8> {
        let size = 32 + count as usize * 12;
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
        for index in 0..count {
            let length = 100u32 + index as u32 * 100;
            out.extend_from_slice(&length.to_be_bytes());
            out.extend_from_slice(&(500u32 + index as u32 * 200).to_be_bytes());
            out.extend_from_slice(&0u32.to_be_bytes());
        }
        out
    }

    #[test]
    fn four_k_accepts_level_5_2_at_60fps_and_rejects_above_envelope() {
        let body = r#"{
          "quality":120,
          "accept_quality":[120,80],
          "timelength":100000,
          "dash":{
            "duration":100,
            "video":[
              {"id":120,"codecid":7,"codecs":"avc1.640034","width":3840,"height":2160,"frameRate":"60.000","bandwidth":17000000,
               "base_url":"https://upos.example/v4k60.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":80,"codecid":7,"codecs":"avc1.640032","width":1920,"height":1080,"frameRate":"60.000","bandwidth":4000000,
               "base_url":"https://upos.example/v80.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":120,"codecid":7,"codecs":"avc1.640033","width":3840,"height":2160,"frameRate":"29.412","bandwidth":12000000,
               "base_url":"https://upos.example/v4k30.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}
            ],
            "audio":[{"id":30232,"codecs":"mp4a.40.2","bandwidth":93079,
              "base_url":"https://upos.example/a.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}]
          }
        }"#;
        let selection = parse_dash(&json::parse(body).unwrap(), 120).unwrap();
        assert_eq!(selection.quality, 120);
        assert_eq!(selection.video.frame_rate, "60.000");
        assert_eq!(selection.video.codec, "avc1.640034");
        assert_eq!(selection.accept_quality, vec![120, 80]);

        let level_six = r#"{
          "quality":120,
          "accept_quality":[120,80],
          "timelength":100000,
          "dash":{
            "duration":100,
            "video":[
              {"id":120,"codecid":7,"codecs":"avc1.64003c","width":3840,"height":2160,"frameRate":"60.000","bandwidth":17000000,
               "base_url":"https://upos.example/v4k_l60.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":120,"codecid":7,"codecs":"avc1.640034","width":3840,"height":2160,"frameRate":"120.000","bandwidth":22000000,
               "base_url":"https://upos.example/v4k_120fps.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":80,"codecid":7,"codecs":"avc1.640032","width":1920,"height":1080,"frameRate":"60.000","bandwidth":4000000,
               "base_url":"https://upos.example/v80.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}
            ],
            "audio":[{"id":30232,"codecs":"mp4a.40.2","bandwidth":93079,
              "base_url":"https://upos.example/a.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}]
          }
        }"#;
        let fallback = parse_dash(&json::parse(level_six).unwrap(), 120).unwrap();
        assert_eq!(fallback.quality, 80);
        assert_eq!(fallback.accept_quality, vec![80]);
    }

    #[test]
    fn merges_112_and_116_into_unified_option_and_drops_sd_tracks() {
        let both = r#"{
          "quality":80,
          "accept_quality":[120,116,112,80,64,32,16],
          "timelength":100000,
          "dash":{
            "duration":100,
            "video":[
              {"id":120,"codecid":7,"codecs":"avc1.640033","width":3840,"height":2160,"frameRate":"29.412","bandwidth":17000000,
               "base_url":"https://upos.example/v4k.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":116,"codecid":7,"codecs":"avc1.640032","width":1920,"height":1080,"frameRate":"60.000","bandwidth":8000000,
               "base_url":"https://upos.example/v116.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":112,"codecid":7,"codecs":"avc1.640032","width":1920,"height":1080,"frameRate":"30.000","bandwidth":5000000,
               "base_url":"https://upos.example/v112.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":80,"codecid":7,"codecs":"avc1.640032","width":1920,"height":1080,"frameRate":"30.000","bandwidth":2500000,
               "base_url":"https://upos.example/v80.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":32,"codecid":7,"codecs":"avc1.64001F","width":852,"height":480,"frameRate":"30.000","bandwidth":450000,
               "base_url":"https://upos.example/v32.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}
            ],
            "audio":[{"id":30232,"codecs":"mp4a.40.2","bandwidth":93079,
              "base_url":"https://upos.example/a.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}]
          }
        }"#;
        let data = json::parse(both).unwrap();
        let via_112 = parse_dash(&data, 112).unwrap();
        assert_eq!(via_112.quality, 116);
        assert_eq!(via_112.quality_label, "1080P60");
        assert_eq!(via_112.accept_quality, vec![120, 116, 80]);

        let via_116 = parse_dash(&data, 116).unwrap();
        assert_eq!(via_116.quality, 116);
        assert_eq!(via_116.accept_quality, vec![120, 116, 80]);

        // Old SD preference upgrades to >=720P when HD tracks exist.
        let from_sd = parse_dash(&data, 32).unwrap();
        assert_eq!(from_sd.quality, 80);

        let only_112 = r#"{
          "quality":80,
          "accept_quality":[112,80,64,32,16],
          "timelength":100000,
          "dash":{
            "duration":100,
            "video":[
              {"id":112,"codecid":7,"codecs":"avc1.640032","width":1920,"height":1080,"frameRate":"30.000","bandwidth":5000000,
               "base_url":"https://upos.example/v112.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":80,"codecid":7,"codecs":"avc1.640032","width":1920,"height":1080,"frameRate":"30.000","bandwidth":2500000,
               "base_url":"https://upos.example/v80.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}
            ],
            "audio":[{"id":30232,"codecs":"mp4a.40.2","bandwidth":93079,
              "base_url":"https://upos.example/a.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}]
          }
        }"#;
        let plus_only = parse_dash(&json::parse(only_112).unwrap(), 116).unwrap();
        assert_eq!(plus_only.quality, 112);
        assert_eq!(plus_only.quality_label, "1080P+");
        assert_eq!(plus_only.accept_quality, vec![112, 80]);
    }

    #[test]
    fn sidx_maps_absolute_segment_ranges_and_durations() {
        let bytes = sidx(2);
        let segments = parse_sidx(&bytes, 1000).unwrap();
        assert_eq!(segments.len(), 2);
        assert_eq!(segments[0].start, 1056);
        assert_eq!(segments[0].end, 1155);
        assert_eq!(segments[0].duration_ms, 500);
        assert_eq!(segments[1].start, 1156);
        assert_eq!(segments[1].end, 1355);
        assert_eq!(segments[1].duration_ms, 700);
    }

    #[test]
    fn sidx_ignores_earliest_presentation_time_and_uses_first_offset() {
        let mut v0 = sidx(2);
        // Set non-zero earliest_presentation_time (368) at offset 20 and first_offset (16) at offset 24.
        v0[20..24].copy_from_slice(&368u32.to_be_bytes());
        v0[24..28].copy_from_slice(&16u32.to_be_bytes());
        let segs_v0 = parse_sidx(&v0, 1000).unwrap();
        assert_eq!(segs_v0[0].start, 1000 + v0.len() as i64 + 16);
        assert_eq!(segs_v0[0].end, segs_v0[0].start + 99);

        // Version 1 sidx with non-zero ept (64-bit) and first_offset = 24.
        let size = 40 + 12;
        let mut v1 = Vec::with_capacity(size);
        v1.extend_from_slice(&(size as u32).to_be_bytes());
        v1.extend_from_slice(b"sidx");
        v1.push(1);
        v1.extend_from_slice(&[0, 0, 0]);
        v1.extend_from_slice(&1u32.to_be_bytes());
        v1.extend_from_slice(&16000u32.to_be_bytes());
        v1.extend_from_slice(&368u64.to_be_bytes());
        v1.extend_from_slice(&24u64.to_be_bytes());
        v1.extend_from_slice(&[0, 0]);
        v1.extend_from_slice(&1u16.to_be_bytes());
        v1.extend_from_slice(&512u32.to_be_bytes());
        v1.extend_from_slice(&80000u32.to_be_bytes());
        v1.extend_from_slice(&0u32.to_be_bytes());
        let segs_v1 = parse_sidx(&v1, 2000).unwrap();
        assert_eq!(segs_v1[0].start, 2000 + size as i64 + 24);
        assert_eq!(segs_v1[0].end, segs_v1[0].start + 511);
        assert_eq!(segs_v1[0].duration_ms, 5000);
    }

    #[test]
    fn rejects_index_without_sidx() {
        assert!(parse_sidx(b"not a box", 0).is_err());
    }

    #[test]
    fn low_bitrate_116_falls_back_to_higher_bitrate_112_and_refuses_hevc() {
        let raw = r#"{
          "quality":80,
          "accept_quality":[116,112,80],
          "timelength":100000,
          "dash":{
            "duration":100,
            "video":[
              {"id":116,"codecid":12,"codecs":"hvc1.1.6.L120.90","width":1920,"height":1080,"frameRate":"60.000","bandwidth":9000000,
               "base_url":"https://upos.example/hevc116.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":116,"codecid":7,"codecs":"avc1.640032","width":1920,"height":1080,"frameRate":"60.000","bandwidth":2200000,
               "base_url":"https://upos.example/avc116.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":112,"codecid":7,"codecs":"avc1.640032","width":1920,"height":1080,"frameRate":"30.000","bandwidth":5400000,
               "base_url":"https://upos.example/avc112.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":80,"codecid":7,"codecs":"avc1.640032","width":1920,"height":1080,"frameRate":"30.000","bandwidth":1800000,
               "base_url":"https://upos.example/avc80.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}
            ],
            "audio":[{"id":30232,"codecs":"mp4a.40.2","bandwidth":93079,
              "base_url":"https://upos.example/a.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}]
          }
        }"#;
        let sel = parse_dash(&json::parse(raw).unwrap(), 116).unwrap();
        assert_eq!(sel.quality, 112);
        assert_eq!(sel.video.codecid, 7);
        assert_eq!(sel.video.bandwidth, 5400000);
        assert_eq!(sel.accept_quality, vec![112, 80]);
    }

    #[test]
    fn fractional_frame_rate_4k_is_accepted() {
        assert!((parse_frame_rate("30000/1001").unwrap() - 29.97).abs() < 0.01);
        assert!((parse_frame_rate("60000/1001").unwrap() - 59.94).abs() < 0.01);
        assert!((parse_frame_rate("16000/672").unwrap() - 23.81).abs() < 0.01);
        let raw = r#"{
          "quality":120,
          "accept_quality":[120,80],
          "timelength":100000,
          "dash":{
            "duration":100,
            "video":[
              {"id":120,"codecid":7,"codecs":"avc1.640033","width":3840,"height":2160,"frameRate":"30000/1001","bandwidth":15500000,
               "base_url":"https://upos.example/v4k_ntsc.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":120,"codecid":7,"codecs":"avc1.640034","width":3840,"height":2160,"frameRate":"60000/1001","bandwidth":18500000,
               "base_url":"https://upos.example/v4k60_ntsc.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":80,"codecid":7,"codecs":"avc1.640032","width":1920,"height":1080,"frameRate":"30000/1001","bandwidth":3200000,
               "base_url":"https://upos.example/v80.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}
            ],
            "audio":[{"id":30232,"codecs":"mp4a.40.2","bandwidth":93079,
              "base_url":"https://upos.example/a.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}]
          }
        }"#;
        let sel = parse_dash(&json::parse(raw).unwrap(), 120).unwrap();
        assert_eq!(sel.quality, 120);
        assert_eq!(sel.video.bandwidth, 18500000);
        assert_eq!(sel.accept_quality, vec![120, 80]);
    }

    #[test]
    fn parses_video_only_dash_when_audio_is_null_or_empty() {
        let silent = r#"{
          "quality":64,
          "accept_quality":[64,32,16],
          "timelength":307433,
          "dash":{
            "duration":308,
            "video":[
              {"id":64,"codecid":7,"codecs":"avc1.640033","width":1280,"height":720,"frameRate":"30.000","bandwidth":900000,
               "base_url":"https://upos.example.bilivideo.com/v64.m4s","segment_base":{"initialization":"0-937","index_range":"938-1721"}},
              {"id":32,"codecid":7,"codecs":"avc1.640033","width":852,"height":480,"frameRate":"30.000","bandwidth":450000,
               "base_url":"https://upos.example.bilivideo.com/v32.m4s","segment_base":{"initialization":"0-937","index_range":"938-1721"}},
              {"id":32,"codecid":12,"codecs":"hvc1.1.6.L120.90","width":852,"height":480,"frameRate":"30.000","bandwidth":350000,
               "base_url":"https://upos.example.bilivideo.com/v32_hevc.m4s","segment_base":{"initialization":"0-937","index_range":"938-1721"}}
            ],
            "audio":null,
            "dolby":{"type":0,"audio":null},
            "flac":null
          }
        }"#;
        let sel = parse_dash(&json::parse(silent).unwrap(), 116).unwrap();
        assert_eq!(sel.quality, 64);
        assert!(sel.audio.is_none());
        assert!(!sel.complete());
        assert!(sel.to_json().contains("\"audio\":null"));
    }

    #[test]
    fn vertical_1080p_is_not_misclassified_as_4k() {
        let vertical = r#"{
          "quality":80,
          "accept_quality":[80,64],
          "timelength":60000,
          "dash":{
            "duration":60,
            "video":[
              {"id":80,"codecid":7,"codecs":"avc1.640032","width":1080,"height":2340,"frameRate":"","bandwidth":2400000,
               "base_url":"https://upos.example.bilivideo.com/v80.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}
            ],
            "audio":[]
          }
        }"#;
        let sel = parse_dash(&json::parse(vertical).unwrap(), 80).unwrap();
        assert_eq!(sel.quality, 80);
        assert!(sel.audio.is_none());
    }

    #[test]
    fn android_legacy_caps_filter_4k_60fps_and_hevc() {
        let body = r#"{
          "quality":80,
          "accept_quality":[120,116,80],
          "timelength":100000,
          "dash":{
            "duration":100,
            "video":[
              {"id":120,"codecid":12,"codecs":"hvc1.1.6.L150.90","width":3840,"height":2160,"frameRate":"60.000","bandwidth":12000000,
               "base_url":"https://upos.example/hevc4k.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":116,"codecid":7,"codecs":"avc1.640032","width":1920,"height":1080,"frameRate":"60.000","bandwidth":8000000,
               "base_url":"https://upos.example/avc116.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":80,"codecid":7,"codecs":"avc1.640028","width":1920,"height":1080,"frameRate":"30.000","bandwidth":2800000,
               "base_url":"https://upos.example/avc80.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}
            ],
            "audio":[{"id":30232,"codecs":"mp4a.40.2","bandwidth":93079,
              "base_url":"https://upos.example/a.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}]
          }
        }"#;
        let legacy_caps = CodecCaps {
            allow_hevc: false,
            allow_av1: false,
            max_height: 1080,
            max_fps: 30,
        };
        let legacy_sel = parse_dash_with_caps(&json::parse(body).unwrap(), 120, legacy_caps).unwrap();
        assert_eq!(legacy_sel.quality, 80);
        assert_eq!(legacy_sel.video.codecid, 7);
        assert_eq!(legacy_sel.accept_quality, vec![80]);

        let modern_caps = CodecCaps {
            allow_hevc: true,
            allow_av1: false,
            max_height: 2160,
            max_fps: 60,
        };
        let modern_sel = parse_dash_with_caps(&json::parse(body).unwrap(), 120, modern_caps).unwrap();
        assert_eq!(modern_sel.quality, 120);
        assert_eq!(modern_sel.video.codecid, 12);
        assert_eq!(modern_sel.accept_quality, vec![120, 116, 80]);
    }

    #[test]
    fn prefers_avc_for_1080p_and_hevc_for_4k_when_hevc_enabled() {
        let body = r#"{
          "quality":80,
          "accept_quality":[120,80],
          "timelength":100000,
          "dash":{
            "duration":100,
            "video":[
              {"id":120,"codecid":12,"codecs":"hvc1.1.6.L150.90","width":3840,"height":2160,"frameRate":"60.000","bandwidth":12000000,
               "base_url":"https://upos.example/hevc4k.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":120,"codecid":7,"codecs":"avc1.640033","width":3840,"height":2160,"frameRate":"30.000","bandwidth":15000000,
               "base_url":"https://upos.example/avc4k.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":80,"codecid":12,"codecs":"hvc1.1.6.L120.90","width":1920,"height":1080,"frameRate":"30.000","bandwidth":3500000,
               "base_url":"https://upos.example/hevc1080.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":80,"codecid":7,"codecs":"avc1.640028","width":1920,"height":1080,"frameRate":"30.000","bandwidth":2200000,
               "base_url":"https://upos.example/avc1080.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}
            ],
            "audio":[{"id":30232,"codecs":"mp4a.40.2","bandwidth":93079,
              "base_url":"https://upos.example/a.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}]
          }
        }"#;
        let modern_caps = CodecCaps {
            allow_hevc: true,
            allow_av1: false,
            max_height: 2160,
            max_fps: 60,
        };
        let root = json::parse(body).unwrap();
        let sel_1080 = parse_dash_with_caps(&root, 80, modern_caps).unwrap();
        assert_eq!(sel_1080.quality, 80);
        assert_eq!(sel_1080.video.codecid, 7);

        let sel_4k = parse_dash_with_caps(&root, 120, modern_caps).unwrap();
        assert_eq!(sel_4k.quality, 120);
        assert_eq!(sel_4k.video.codecid, 12);
    }

    #[test]
    fn ios_default_caps_rejects_hdr_dv_8k_tracks() {
        let body = r#"{
          "quality":80,
          "accept_quality":[127,126,125,80],
          "timelength":100000,
          "dash":{
            "duration":100,
            "video":[
              {"id":127,"codecid":12,"codecs":"hvc1.2.4.L180.90","width":7680,"height":4320,"frameRate":"60.000","bandwidth":40000000,
               "base_url":"https://upos.example/8k.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":126,"codecid":12,"codecs":"dvh1.05.06","width":3840,"height":2160,"frameRate":"60.000","bandwidth":22000000,
               "base_url":"https://upos.example/dv.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":125,"codecid":12,"codecs":"hvc1.2.4.L150.90","width":3840,"height":2160,"frameRate":"60.000","bandwidth":18000000,
               "base_url":"https://upos.example/hdr.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}},
              {"id":80,"codecid":7,"codecs":"avc1.640032","width":1920,"height":1080,"frameRate":"30.000","bandwidth":2800000,
               "base_url":"https://upos.example/v80.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}
            ],
            "audio":[{"id":30232,"codecs":"mp4a.40.2","bandwidth":93079,
              "base_url":"https://upos.example/a.m4s","segment_base":{"initialization":"0-100","index_range":"101-200"}}]
          }
        }"#;
        let sel = parse_dash(&json::parse(body).unwrap(), 127).unwrap();
        assert_eq!(sel.quality, 80);
        assert_eq!(sel.accept_quality, vec![80]);
    }
}
