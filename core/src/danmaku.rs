//! Real Bilibili danmaku parsing, indexing and scheduling.
//!
//! The protobuf segment endpoint returns `DmSegMobileReply`; only the stable
//! fields needed by the player are decoded here (progress, mode, colour, font
//! size, weight and text). UIKit draws the active set and owns no timeline
//! decisions. Scheduling is deliberately tied to the media clock, not wall
//! time, so pausing and seeking stay truthful.

use std::fmt::Write as _;

use crate::json::{self, quote, Json};

const MODE_SCROLL: i32 = 1;
const MODE_BOTTOM: i32 = 4;
const MODE_TOP: i32 = 5;
const SCROLL_LIFE_MS: i64 = 9000;
const FIXED_LIFE_MS: i64 = 4200;
const MAX_ACTIVE: usize = 96;
const LANE_HORIZONTAL_GAP: f64 = 26.0;
const TOP_MARGIN: f64 = 14.0;
const BOTTOM_MARGIN: f64 = 14.0;

#[derive(Clone, Debug)]
struct Item {
    id: i64,
    time_ms: i64,
    mode: i32,
    font_size: i32,
    color: u32,
    weight: i32,
    text: String,
}

#[derive(Clone, Debug)]
struct Active {
    id: i64,
    text: String,
    mode: i32,
    color: u32,
    font_size: f64,
    width: f64,
    height: f64,
    lane_height: f64,
    lane: i32,
    spawn_ms: i64,
    life_ms: i64,
}

#[derive(Clone, Debug)]
struct Config {
    enabled: bool,
    opacity: i32,
    font_scale: i32,
    area: i32,
    density: i32,
    speed: i32,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            enabled: true,
            opacity: 88,
            font_scale: 100,
            area: 50,
            density: 1,
            speed: 100,
        }
    }
}

pub struct Engine {
    cid: i64,
    items: Vec<Item>,
    segments: Vec<i32>,
    config: Config,
    last_time_ms: i64,
    cursor: usize,
    active: Vec<Active>,
    revision: u64,
    last_layout_w: f64,
    last_layout_h: f64,
    last_layout_font: f64,
}

impl Default for Engine {
    fn default() -> Self {
        Self {
            cid: 0,
            items: Vec::new(),
            segments: Vec::new(),
            config: Config::default(),
            last_time_ms: -1,
            cursor: 0,
            active: Vec::new(),
            revision: 1,
            last_layout_w: 0.0,
            last_layout_h: 0.0,
            last_layout_font: 0.0,
        }
    }
}

fn read_varint(bytes: &[u8], position: &mut usize) -> Option<u64> {
    let mut value: u64 = 0;
    let mut shift = 0;
    while *position < bytes.len() && shift < 64 {
        let byte = bytes[*position];
        *position += 1;
        value |= ((byte & 0x7f) as u64) << shift;
        if byte & 0x80 == 0 {
            return Some(value);
        }
        shift += 7;
    }
    None
}

fn skip_field(bytes: &[u8], position: &mut usize, wire_type: u64) -> Option<()> {
    match wire_type {
        0 => {
            read_varint(bytes, position)?;
            Some(())
        }
        1 => {
            *position = position.checked_add(8)?;
            (*position <= bytes.len()).then_some(())
        }
        2 => {
            let length = read_varint(bytes, position)? as usize;
            *position = position.checked_add(length)?;
            (*position <= bytes.len()).then_some(())
        }
        5 => {
            *position = position.checked_add(4)?;
            (*position <= bytes.len()).then_some(())
        }
        _ => None,
    }
}

fn read_length<'a>(bytes: &'a [u8], position: &mut usize) -> Option<&'a [u8]> {
    let length = read_varint(bytes, position)? as usize;
    if length > bytes.len().saturating_sub(*position) {
        return None;
    }
    let start = *position;
    *position += length;
    Some(&bytes[start..start + length])
}

fn parse_elem(bytes: &[u8]) -> Option<Item> {
    let mut position = 0usize;
    let mut id = 0i64;
    let mut time_ms = -1i64;
    let mut mode = 1i32;
    let mut font_size = 25i32;
    let mut color = 0xFFFFFFu32;
    let mut weight = 0i32;
    let mut text = String::new();
    while position < bytes.len() {
        let tag = read_varint(bytes, &mut position)?;
        let field = (tag >> 3) as i32;
        let wire = tag & 7;
        match (field, wire) {
            (1, 0) => id = read_varint(bytes, &mut position)? as i64,
            (2, 0) => time_ms = read_varint(bytes, &mut position)? as i64,
            (3, 0) => mode = read_varint(bytes, &mut position)? as i32,
            (4, 0) => font_size = read_varint(bytes, &mut position)? as i32,
            (5, 0) => color = (read_varint(bytes, &mut position)? & 0xFFFFFF) as u32,
            (9, 0) => weight = read_varint(bytes, &mut position)? as i32,
            (7, 2) => {
                let payload = read_length(bytes, &mut position)?;
                text = String::from_utf8_lossy(payload)
                    .replace('\r', " ").replace('\n', " ")
                    .trim()
                    .chars()
                    .take(120)
                    .collect();
            }
            _ => skip_field(bytes, &mut position, wire)?,
        }
    }
    if time_ms < 0 || text.is_empty() {
        return None;
    }
    if !matches!(mode, MODE_SCROLL | MODE_TOP | MODE_BOTTOM) {
        return None;
    }
    Some(Item {
        id,
        time_ms,
        mode,
        font_size: font_size.clamp(12, 48),
        color,
        weight,
        text,
    })
}

/// Parse one `DmSegMobileReply` payload. Malformed fields are skipped; a
/// malformed frame returns an error so a corrupt segment is not shown as real.
fn parse_segment(bytes: &[u8]) -> Result<Vec<Item>, String> {
    if bytes.is_empty() {
        return Ok(Vec::new());
    }
    let mut position = 0usize;
    let mut items = Vec::new();
    while position < bytes.len() {
        let tag = read_varint(bytes, &mut position).ok_or_else(|| "弹幕数据不完整".to_string())?;
        let field = (tag >> 3) as i32;
        let wire = tag & 7;
        if field == 1 && wire == 2 {
            let payload = read_length(bytes, &mut position).ok_or_else(|| "弹幕数据不完整".to_string())?;
            if let Some(item) = parse_elem(payload) {
                items.push(item);
            }
        } else if skip_field(bytes, &mut position, wire).is_none() {
            return Err("弹幕数据格式异常".to_string());
        }
    }
    Ok(items)
}

fn estimated_width(text: &str, font_size: f64) -> f64 {
    let units: f64 = text
        .chars()
        .map(|character| if character.is_ascii() { 0.56 } else { 1.0 })
        .sum();
    (units * font_size + 6.0).max(18.0)
}

impl Engine {
    pub fn new() -> Self {
        Self::default()
    }

    fn bump_revision(&mut self) {
        self.revision = self.revision.wrapping_add(1).max(1);
    }

    pub fn reset(&mut self, cid: i64) {
        self.cid = cid;
        self.items.clear();
        self.segments.clear();
        self.last_time_ms = -1;
        self.cursor = 0;
        self.active.clear();
        self.bump_revision();
    }

    pub fn ingest_segment(&mut self, segment: i32, bytes: &[u8]) -> Result<(), String> {
        if segment <= 0 {
            return Err("弹幕分段无效".to_string());
        }
        if self.segments.contains(&segment) {
            return Ok(());
        }
        let mut parsed = parse_segment(bytes)?;
        self.segments.push(segment);
        if parsed.is_empty() {
            return Ok(());
        }
        parsed.sort_by(|a, b| {
            a.time_ms
                .cmp(&b.time_ms)
                .then_with(|| a.mode.cmp(&b.mode))
                .then_with(|| a.id.cmp(&b.id))
        });
        parsed.dedup_by(|later, earlier| {
            if later.id != 0 {
                later.id == earlier.id
            } else {
                later.time_ms == earlier.time_ms
                    && later.text == earlier.text
                    && later.mode == earlier.mode
            }
        });
        let min_t = parsed.first().map(|item| item.time_ms).unwrap_or(0);
        let max_t = parsed.last().map(|item| item.time_ms).unwrap_or(0);
        let append_in_order = self
            .items
            .last()
            .map_or(true, |last| last.time_ms < min_t);
        self.items.extend(parsed);
        if !append_in_order {
            self.items.sort_by(|a, b| {
                a.time_ms
                    .cmp(&b.time_ms)
                    .then_with(|| a.mode.cmp(&b.mode))
                    .then_with(|| a.id.cmp(&b.id))
            });
            self.items.dedup_by(|later, earlier| {
                if later.id != 0 {
                    later.id == earlier.id
                } else {
                    later.time_ms == earlier.time_ms
                        && later.text == earlier.text
                        && later.mode == earlier.mode
                }
            });
        }
        // Only rebuild visible items when the newly arrived segment overlaps
        // the currently visible timeline window; keep sequential next-segment
        // prefetches smooth without clearing active on-screen danmaku.
        if self.last_time_ms >= 0 {
            if max_t >= self.last_time_ms - SCROLL_LIFE_MS && min_t <= self.last_time_ms + 1000 {
                self.last_time_ms = -1;
                self.cursor = 0;
                self.active.clear();
                self.bump_revision();
            } else if !append_in_order {
                let rewind = (self.last_time_ms - SCROLL_LIFE_MS).max(0);
                self.cursor = self.items.partition_point(|item| item.time_ms < rewind);
                self.bump_revision();
            }
        }
        Ok(())
    }

    pub fn seek(&mut self, _time_ms: i64) {
        self.last_time_ms = -1;
        self.cursor = 0;
        self.active.clear();
        self.bump_revision();
    }

    pub fn apply_config(&mut self, body: &str) -> Result<(), String> {
        let root = json::parse(body).map_err(|error| format!("弹幕设置解析失败：{}", error))?;
        if let Some(value) = root.get("enabled").and_then(Json::as_bool) {
            self.config.enabled = value;
        }
        if let Some(value) = root.get("opacity").and_then(Json::as_i64) {
            self.config.opacity = (value as i32).clamp(20, 100);
        }
        let mut layout_changed = false;
        if let Some(value) = root.get("font_scale").and_then(Json::as_i64) {
            let next = (value as i32).clamp(80, 140);
            layout_changed |= next != self.config.font_scale;
            self.config.font_scale = next;
        }
        if let Some(value) = root.get("area").and_then(Json::as_i64) {
            let next = (value as i32).clamp(25, 100);
            layout_changed |= next != self.config.area;
            self.config.area = next;
        }
        if let Some(value) = root.get("density").and_then(Json::as_i64) {
            let next = (value as i32).clamp(0, 2);
            layout_changed |= next != self.config.density;
            self.config.density = next;
        }
        if let Some(value) = root.get("speed").and_then(Json::as_i64) {
            let next = (value as i32).clamp(75, 150);
            layout_changed |= next != self.config.speed;
            self.config.speed = next;
        }
        if layout_changed {
            self.last_time_ms = -1;
            self.cursor = 0;
            self.active.clear();
            self.bump_revision();
        }
        if !self.config.enabled {
            if !self.active.is_empty() {
                self.active.clear();
            }
            self.bump_revision();
        }
        Ok(())
    }

    pub fn config_json(&self) -> String {
        format!(
            "{{\"enabled\":{},\"opacity\":{},\"font_scale\":{},\"area\":{},\"density\":{},\"speed\":{},\"cid\":{},\"count\":{},\"segments\":{}}}",
            if self.config.enabled { "true" } else { "false" },
            self.config.opacity,
            self.config.font_scale,
            self.config.area,
            self.config.density,
            self.config.speed,
            self.cid,
            self.items.len(),
            self.segments.len()
        )
    }

    fn advance_active(&mut self, time_ms: i64, width: f64, height: f64, base_font: f64) -> (u64, bool) {
        if !self.config.enabled || width <= 1.0 || height <= 1.0 {
            if !self.active.is_empty() {
                self.active.clear();
                self.bump_revision();
            }
            return (self.revision, false);
        }

        let layout_changed = (width - self.last_layout_w).abs() > 0.5
            || (height - self.last_layout_h).abs() > 0.5
            || (base_font - self.last_layout_font).abs() > 0.1;
        if layout_changed {
            self.last_layout_w = width;
            self.last_layout_h = height;
            self.last_layout_font = base_font;
        }

        let mut changed = layout_changed;
        let jump = if self.last_time_ms < 0 {
            true
        } else {
            time_ms < self.last_time_ms - 900 || time_ms > self.last_time_ms + 2200
        };
        if jump {
            self.sync_active(time_ms, width, height, base_font);
            changed = true;
        } else if time_ms >= self.last_time_ms {
            let before = self.active.len();
            self.spawn_until(time_ms, width, height, base_font);
            if self.active.len() != before {
                changed = true;
            }
        }
        let before_retain = self.active.len();
        self.active
            .retain(|item| time_ms >= item.spawn_ms && time_ms - item.spawn_ms < item.life_ms);
        if self.active.len() != before_retain {
            changed = true;
        }
        if self.active.len() > MAX_ACTIVE {
            self.active.truncate(MAX_ACTIVE);
            changed = true;
        }
        self.last_time_ms = time_ms;
        if changed {
            self.bump_revision();
        }
        (self.revision, !self.active.is_empty())
    }

    pub fn advance_token(&mut self, time_ms: i64, width: f64, height: f64, base_font: f64) -> u64 {
        let (rev, has_items) = self.advance_active(time_ms, width, height, base_font);
        (rev << 1) | u64::from(has_items)
    }

    pub fn active_json(&mut self, time_ms: i64, width: f64, height: f64, base_font: f64) -> String {
        if !self.config.enabled || width <= 1.0 || height <= 1.0 {
            let _ = self.advance_active(time_ms, width, height, base_font);
            return "{\"items\":[],\"enabled\":false}".to_string();
        }
        let _ = self.advance_active(time_ms, width, height, base_font);
        // Borrow the active set instead of cloning every item (including its
        // String) on every display tick. At 60/80+ fps the old clone allocated
        // thousands of short-lived strings per second.
        let visible = &self.active;
        let mut out = String::with_capacity(64 + visible.len() * 176);
        out.push_str("{\"enabled\":true,\"count\":");
        let _ = write!(out, "{}", visible.len());
        out.push_str(",\"items\":[");
        for (index, item) in visible.iter().enumerate() {
            if index > 0 {
                out.push(',');
            }
            let age = (time_ms - item.spawn_ms) as f64;
            let x = if item.mode == MODE_SCROLL {
                width - (age / item.life_ms as f64) * (width + item.width)
            } else {
                (width - item.width) / 2.0
            };
            let y = if item.mode == MODE_BOTTOM {
                height - BOTTOM_MARGIN - (item.lane as f64 + 1.0) * item.lane_height
            } else {
                TOP_MARGIN + item.lane as f64 * item.lane_height
            };
            let _ = write!(out, "{{\"id\":{},\"t\":", item.id);
            out.push_str(&quote(&item.text));
            let _ = write!(
                out,
                ",\"mode\":{},\"c\":{},\"fs\":{:.1},\"x\":{:.1},\"y\":{:.1},\"w\":{:.1},\"h\":{:.1},\"s\":{},\"l\":{}}}",
                item.mode, item.color, item.font_size, x, y, item.width, item.height, item.spawn_ms, item.life_ms
            );
        }
        out.push_str("]}");
        out
    }

    fn scroll_life_ms(&self) -> i64 {
        ((SCROLL_LIFE_MS as f64) * 100.0 / (self.config.speed.max(75) as f64))
            .round()
            .clamp(5500.0, 12500.0) as i64
    }

    fn slot_height(&self, base_font: f64) -> f64 {
        (base_font * (self.config.font_scale as f64 / 100.0) * 1.40).max(16.0)
    }

    fn item_y_bounds(&self, mode: i32, lane: i32, lane_height: f64, height: f64) -> (f64, f64) {
        if mode == MODE_BOTTOM {
            let bottom = height - BOTTOM_MARGIN - lane as f64 * lane_height;
            (bottom - lane_height, bottom)
        } else {
            let top = TOP_MARGIN + lane as f64 * lane_height;
            (top, top + lane_height)
        }
    }

    fn scroll_cross_fixed_window(
        width: f64,
        scroll_spawn_ms: i64,
        scroll_life_ms: i64,
        scroll_width: f64,
        fixed_width: f64,
    ) -> (f64, f64) {
        let fixed_left = (width - fixed_width) / 2.0 - LANE_HORIZONTAL_GAP;
        let fixed_right = (width + fixed_width) / 2.0 + LANE_HORIZONTAL_GAP;
        let speed = (width + scroll_width) / (scroll_life_ms as f64).max(1.0);
        let t_enter = scroll_spawn_ms as f64 + (width - fixed_right) / speed;
        let t_leave = scroll_spawn_ms as f64 + (width + scroll_width - fixed_left) / speed;
        (t_enter, t_leave)
    }

    fn sync_active(&mut self, time_ms: i64, width: f64, height: f64, base_font: f64) {
        self.active.clear();
        let floor = time_ms - self.scroll_life_ms() - 500;
        self.cursor = self.items.partition_point(|item| item.time_ms < floor);
        self.spawn_until(time_ms, width, height, base_font);
        self.last_time_ms = time_ms;
    }

    fn spawn_until(&mut self, time_ms: i64, width: f64, height: f64, base_font: f64) {
        let scroll_life = self.scroll_life_ms();
        let cap = self.density_limit().min(MAX_ACTIVE);
        while self.cursor < self.items.len() {
            let item = &self.items[self.cursor];
            if item.time_ms > time_ms {
                break;
            }
            let age = time_ms - item.time_ms;
            let life = if item.mode == MODE_SCROLL { scroll_life } else { FIXED_LIFE_MS };
            if age < life && self.active.len() < cap {
                let clone = item.clone();
                self.spawn(clone, time_ms, width, height, base_font, age);
            }
            self.cursor += 1;
        }
    }

    fn lane_count(&self, height: f64, line_height: f64) -> i32 {
        let usable = (height - TOP_MARGIN) * self.config.area as f64 / 100.0;
        ((usable / line_height).floor() as i32).clamp(1, 24)
    }

    fn density_limit(&self) -> usize {
        match self.config.density {
            0 => 22,
            2 => 72,
            _ => 42,
        }
    }

    fn scroll_conflicts_in_lane(
        &self,
        lane: i32,
        spawn_ms: i64,
        width: f64,
        height: f64,
        text_width: f64,
        life_ms: i64,
        slot_height: f64,
    ) -> bool {
        let (cand_y0, cand_y1) = self.item_y_bounds(MODE_SCROLL, lane, slot_height, height);
        for entry in &self.active {
            if entry.mode == MODE_SCROLL {
                if entry.lane != lane {
                    continue;
                }
                if spawn_ms < entry.spawn_ms {
                    return true;
                }
                let elapsed = (spawn_ms - entry.spawn_ms) as f64;
                let prev_left = width
                    - (elapsed / entry.life_ms as f64) * (width + entry.width);
                let prev_right = prev_left + entry.width;
                if prev_right + LANE_HORIZONTAL_GAP > width {
                    return true;
                }
                let prev_exit = entry.spawn_ms + entry.life_ms;
                if prev_exit > spawn_ms {
                    let exit_elapsed = (prev_exit - spawn_ms) as f64;
                    let new_left_at_exit = width
                        - (exit_elapsed / life_ms as f64) * (width + text_width);
                    if new_left_at_exit < LANE_HORIZONTAL_GAP {
                        return true;
                    }
                }
            } else {
                let (other_y0, other_y1) =
                    self.item_y_bounds(entry.mode, entry.lane, entry.lane_height, height);
                if cand_y0 >= other_y1 - 1.0 || other_y0 >= cand_y1 - 1.0 {
                    continue;
                }
                let (t_enter, t_leave) = Self::scroll_cross_fixed_window(
                    width,
                    spawn_ms,
                    life_ms,
                    text_width,
                    entry.width,
                );
                let fixed_start = entry.spawn_ms as f64;
                let fixed_end = (entry.spawn_ms + entry.life_ms) as f64;
                if t_enter < fixed_end && t_leave > fixed_start {
                    return true;
                }
            }
        }
        false
    }

    fn choose_scroll_lane(
        &self,
        spawn_ms: i64,
        width: f64,
        height: f64,
        lanes: i32,
        text_width: f64,
        life_ms: i64,
        slot_height: f64,
    ) -> Option<i32> {
        for lane in 0..lanes {
            if !self.scroll_conflicts_in_lane(
                lane,
                spawn_ms,
                width,
                height,
                text_width,
                life_ms,
                slot_height,
            ) {
                return Some(lane);
            }
        }
        None
    }

    fn fixed_conflicts_in_lane(
        &self,
        mode: i32,
        lane: i32,
        spawn_ms: i64,
        width: f64,
        height: f64,
        text_width: f64,
        slot_height: f64,
    ) -> bool {
        let (cand_y0, cand_y1) = self.item_y_bounds(mode, lane, slot_height, height);
        let cand_start = spawn_ms as f64;
        let cand_end = (spawn_ms + FIXED_LIFE_MS) as f64;
        for entry in &self.active {
            if entry.mode == mode && entry.lane == lane {
                let entry_end = entry.spawn_ms + entry.life_ms;
                if spawn_ms < entry_end && spawn_ms + FIXED_LIFE_MS > entry.spawn_ms {
                    return true;
                }
            }
            let (other_y0, other_y1) =
                self.item_y_bounds(entry.mode, entry.lane, entry.lane_height, height);
            if cand_y0 >= other_y1 - 1.0 || other_y0 >= cand_y1 - 1.0 {
                continue;
            }
            if entry.mode == MODE_SCROLL {
                let (t_enter, t_leave) = Self::scroll_cross_fixed_window(
                    width,
                    entry.spawn_ms,
                    entry.life_ms,
                    entry.width,
                    text_width,
                );
                if t_enter < cand_end && t_leave > cand_start {
                    return true;
                }
            } else {
                let other_start = entry.spawn_ms as f64;
                let other_end = (entry.spawn_ms + entry.life_ms) as f64;
                if cand_start < other_end && cand_end > other_start {
                    return true;
                }
            }
        }
        false
    }

    fn choose_fixed_lane(
        &self,
        mode: i32,
        spawn_ms: i64,
        width: f64,
        height: f64,
        lanes: i32,
        text_width: f64,
        slot_height: f64,
    ) -> Option<i32> {
        for lane in 0..lanes {
            if !self.fixed_conflicts_in_lane(mode, lane, spawn_ms, width, height, text_width, slot_height) {
                return Some(lane);
            }
        }
        None
    }

    fn spawn(
        &mut self,
        item: Item,
        time_ms: i64,
        width: f64,
        height: f64,
        base_font: f64,
        age: i64,
    ) {
        let slot_height = self.slot_height(base_font);
        let lanes = self.lane_count(height, slot_height);
        let lane_cap = (lanes as usize) * 3;
        if self.active.len() >= self.density_limit().min(lane_cap) || self.active.len() >= MAX_ACTIVE {
            return;
        }
        // Very low-weight entries are the first to go under reduced density.
        if self.config.density == 0 && item.weight > 0 && item.weight < 4 {
            return;
        }
        let life = if item.mode == MODE_SCROLL {
            self.scroll_life_ms()
        } else {
            FIXED_LIFE_MS
        };
        if age < 0 || age >= life {
            return;
        }
        let spawn_ms = time_ms - age;
        let size_factor = (item.font_size as f64 / 25.0).clamp(0.84, 1.18);
        let font_size = (base_font * size_factor * self.config.font_scale as f64 / 100.0)
            .clamp(10.0, 32.0);
        let line_height = slot_height;
        let text_width = estimated_width(&item.text, font_size);
        let lane = if item.mode == MODE_SCROLL {
            match self.choose_scroll_lane(spawn_ms, width, height, lanes, text_width, life, slot_height) {
                Some(lane) => lane,
                None => return,
            }
        } else {
            match self.choose_fixed_lane(item.mode, spawn_ms, width, height, lanes, text_width, slot_height) {
                Some(lane) => lane,
                None => return,
            }
        };
        self.active.push(Active {
            id: item.id,
            text: item.text,
            mode: item.mode,
            color: item.color,
            font_size,
            width: text_width,
            height: line_height,
            lane_height: slot_height,
            lane,
            spawn_ms,
            life_ms: life,
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn varint(mut value: u64) -> Vec<u8> {
        let mut out = Vec::new();
        loop {
            let byte = (value & 0x7f) as u8;
            value >>= 7;
            if value == 0 {
                out.push(byte);
                break;
            }
            out.push(byte | 0x80);
        }
        out
    }

    fn field_varint(field: u64, value: u64) -> Vec<u8> {
        let mut out = varint(field << 3);
        out.extend(varint(value));
        out
    }

    fn field_bytes(field: u64, bytes: &[u8]) -> Vec<u8> {
        let mut out = varint((field << 3) | 2);
        out.extend(varint(bytes.len() as u64));
        out.extend_from_slice(bytes);
        out
    }

    fn elem(id: u64, progress: u64, mode: u64, text: &str, color: u64) -> Vec<u8> {
        let mut out = field_varint(1, id);
        out.extend(field_varint(2, progress));
        out.extend(field_varint(3, mode));
        out.extend(field_varint(4, 25));
        out.extend(field_varint(5, color));
        out.extend(field_bytes(7, text.as_bytes()));
        out.extend(field_varint(9, 10));
        out.extend(field_varint(13, 1048576));
        out
    }

    fn segment(items: &[Vec<u8>]) -> Vec<u8> {
        let mut out = Vec::new();
        for item in items {
            out.extend(field_bytes(1, item));
        }
        out
    }

    #[test]
    fn parses_real_protobuf_shape_and_ignores_unknown_fields() {
        let bytes = segment(&[
            elem(1, 1000, 1, "普通弹幕", 0xFFFFFF),
            elem(2, 2000, 5, "顶部", 0xFF0000),
            elem(3, 3000, 4, "底部", 0x00FF00),
            elem(4, 4000, 7, "高级弹幕", 0xFFFFFF),
        ]);
        let parsed = parse_segment(&bytes).unwrap();
        assert_eq!(parsed.len(), 3);
        assert_eq!(parsed[0].text, "普通弹幕");
        assert_eq!(parsed[1].mode, MODE_TOP);
        assert_eq!(parsed[2].color, 0x00FF00);
    }

    #[test]
    fn ingest_sorts_and_dedupes_by_id() {
        let mut engine = Engine::new();
        engine.reset(42);
        let first = segment(&[elem(1, 900, 1, "后", 0xFFFFFF)]);
        let second = segment(&[
            elem(2, 100, 1, "先", 0xFFFFFF),
            elem(1, 900, 1, "后", 0xFFFFFF),
        ]);
        engine.ingest_segment(2, &second).unwrap();
        engine.ingest_segment(1, &first).unwrap();
        let json = engine.active_json(1000, 1112.0, 625.0, 17.0);
        assert!(json.contains("\"count\":2"));
        assert!(json.contains("先"));
        assert!(json.contains("后"));
    }

    #[test]
    fn seek_does_not_replay_expired_danmaku() {
        let mut engine = Engine::new();
        engine.reset(1);
        engine
            .ingest_segment(1, &segment(&[
                elem(1, 1000, 1, "早", 0xFFFFFF),
                elem(2, 9500, 1, "近", 0xFFFFFF),
            ]))
            .unwrap();
        engine.active_json(10000, 1000.0, 600.0, 17.0);
        engine.seek(10000);
        let json = engine.active_json(10000, 1000.0, 600.0, 17.0);
        assert!(!json.contains("早"));
        assert!(json.contains("近"));
    }

    #[test]
    fn pause_freezes_and_config_disables_output() {
        let mut engine = Engine::new();
        engine.reset(1);
        engine
            .ingest_segment(1, &segment(&[elem(1, 1000, 5, "顶部", 0xFFFFFF)]))
            .unwrap();
        let first = engine.active_json(1000, 1000.0, 600.0, 17.0);
        let again = engine.active_json(1000, 1000.0, 600.0, 17.0);
        assert_eq!(first, again);
        engine.apply_config(r#"{"enabled":false}"#).unwrap();
        let off = engine.active_json(1000, 1000.0, 600.0, 17.0);
        assert!(off.contains("\"items\":[]"));
    }

    #[test]
    fn config_clamps_and_survives_reset() {
        let mut engine = Engine::new();
        engine
            .apply_config(r#"{"enabled":true,"opacity":1,"font_scale":999,"area":10,"density":9}"#)
            .unwrap();
        let snapshot = engine.config_json();
        assert!(snapshot.contains("\"opacity\":20"));
        assert!(snapshot.contains("\"font_scale\":140"));
        assert!(snapshot.contains("\"area\":25"));
        assert!(snapshot.contains("\"density\":2"));
        engine.reset(9);
        assert!(engine.config_json().contains("\"opacity\":20"));
    }

    #[test]
    fn scroll_positions_move_left_across_ticks() {
        let mut engine = Engine::new();
        engine.reset(1);
        engine
            .ingest_segment(1, &segment(&[elem(1, 1000, 1, "移动", 0xFFFFFF)]))
            .unwrap();
        let early = engine.active_json(1000, 1000.0, 600.0, 17.0);
        let later = engine.active_json(4500, 1000.0, 600.0, 17.0);
        let read_x = |text: &str| -> f64 {
            let key = "\"x\":";
            let at = text.find(key).unwrap() + key.len();
            text[at..].split(',').next().unwrap().parse().unwrap()
        };
        assert!(read_x(&later) < read_x(&early));
    }

    #[test]
    fn seek_resync_spreads_close_items_across_lanes_without_overlap() {
        let mut engine = Engine::new();
        engine.reset(1);
        engine
            .ingest_segment(1, &segment(&[
                elem(1, 5000, 1, "第一条比较长的滚动弹幕", 0xFFFFFF),
                elem(2, 5100, 1, "第二条同时段的滚动弹幕", 0xFFFFFF),
                elem(3, 5200, 1, "第三条同时段的滚动弹幕", 0xFFFFFF),
            ]))
            .unwrap();
        engine.seek(5300);
        let _ = engine.active_json(5300, 1112.0, 834.0, 21.0);
        let lanes: Vec<i32> = engine.active.iter().map(|a| a.lane).collect();
        assert_eq!(lanes, vec![0, 1, 2]);
    }

    #[test]
    fn fast_long_scroll_does_not_overtake_short_scroll_in_same_lane() {
        let mut engine = Engine::new();
        engine.reset(1);
        engine
            .ingest_segment(1, &segment(&[
                elem(1, 1000, 1, "短", 0xFFFFFF),
                elem(2, 2200, 1, "这是一条非常非常长因此速度也更快的弹幕内容测试追尾检测", 0xFFFFFF),
            ]))
            .unwrap();
        let _ = engine.active_json(1000, 800.0, 600.0, 21.0);
        let _ = engine.active_json(2200, 800.0, 600.0, 21.0);
        assert_eq!(engine.active.len(), 2);
        assert_ne!(engine.active[0].lane, engine.active[1].lane);
    }

    #[test]
    fn top_fixed_and_scroll_avoid_same_lane_overlap() {
        let mut engine = Engine::new();
        engine.reset(1);
        engine
            .ingest_segment(1, &segment(&[
                elem(1, 1000, 5, "顶部固定居中弹幕", 0xFF0000),
                elem(2, 1100, 1, "同一时段会穿过屏幕中央的滚动弹幕", 0xFFFFFF),
                elem(3, 1200, 5, "第二个顶部弹幕", 0x00FF00),
            ]))
            .unwrap();
        let _ = engine.active_json(1000, 1112.0, 834.0, 21.0);
        let _ = engine.active_json(1100, 1112.0, 834.0, 21.0);
        let _ = engine.active_json(1200, 1112.0, 834.0, 21.0);
        assert_eq!(engine.active.len(), 3);
        assert_ne!(engine.active[0].lane, engine.active[1].lane);
        assert_ne!(engine.active[0].lane, engine.active[2].lane);
        assert_ne!(engine.active[1].lane, engine.active[2].lane);
    }

    #[test]
    fn sequential_segment_append_preserves_active_window_without_clearing() {
        let mut engine = Engine::new();
        engine.reset(7);
        let seg1 = segment(&[
            elem(1, 5000, 1, "第一分段滚动", 0xFFFFFF),
            elem(2, 5500, 5, "第一分段顶部", 0xFFFFFF),
        ]);
        engine.ingest_segment(1, &seg1).unwrap();
        let _ = engine.active_json(6000, 1112.0, 625.0, 21.0);
        assert_eq!(engine.active.len(), 2);

        let seg2 = segment(&[
            elem(3, 360_500, 1, "第二分段弹幕", 0xFFFFFF),
            elem(4, 361_000, 1, "第二分段稍后", 0xFFFFFF),
        ]);
        engine.ingest_segment(2, &seg2).unwrap();
        assert_eq!(engine.active.len(), 2);
        assert_eq!(engine.last_time_ms, 6000);
        assert_eq!(engine.items.len(), 4);
    }

    #[test]
    fn out_of_order_earlier_segment_merges_dedupes_and_rewinds_cursor() {
        let mut engine = Engine::new();
        engine.reset(8);
        let seg2 = segment(&[
            elem(10, 400_000, 1, "第二段首条", 0xFFFFFF),
            elem(11, 402_000, 1, "第二段次条", 0xFFFFFF),
        ]);
        engine.ingest_segment(2, &seg2).unwrap();
        let json = engine.active_json(402_500, 1112.0, 625.0, 21.0);
        assert!(json.contains("第二段次条"));

        let seg1 = segment(&[
            elem(1, 5_000, 1, "第一段补充", 0xFFFFFF),
            elem(10, 400_000, 1, "第二段首条", 0xFFFFFF),
        ]);
        engine.ingest_segment(1, &seg1).unwrap();
        assert_eq!(engine.items.len(), 3);
        let after = engine.active_json(403_000, 1112.0, 625.0, 21.0);
        assert!(after.contains("第二段首条"));
        assert!(after.contains("第二段次条"));
    }

    #[test]
    fn advance_token_stays_stable_between_spawns_and_changes_on_spawn_and_expire() {
        let mut engine = Engine::new();
        engine.reset(9);
        engine
            .ingest_segment(1, &segment(&[elem(1, 1000, 1, "稳定弹幕", 0xFFFFFF)]))
            .unwrap();
        let t0 = engine.advance_token(1000, 1000.0, 600.0, 18.0);
        assert_eq!(t0 & 1, 1);
        let t1 = engine.advance_token(1200, 1000.0, 600.0, 18.0);
        assert_eq!(t1, t0);
        let t2 = engine.advance_token(1500, 1000.0, 600.0, 18.0);
        assert_eq!(t2, t0);
        let t_expire = engine.advance_token(10500, 1000.0, 600.0, 18.0);
        assert_ne!(t_expire, t0);
        assert_eq!(t_expire & 1, 0);
    }
}
