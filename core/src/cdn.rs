//! Small, explainable CDN health table.
//!
//! Bilibili returns a primary URL plus backup URLs. This module keeps a
//! process-local record per host and stable-orders only those URLs the server
//! already returned. It never invents a host, strips a signature, or probes
//! unrelated servers.

use std::sync::Mutex;

use crate::json::{self, quote, Json};

#[derive(Clone, Debug)]
struct Record {
    host: String,
    success: u32,
    failure: u32,
    ewma_ttfb_ms: f64,
    last_ok_ms: i64,
    last_fail_ms: i64,
}

impl Record {
    fn new(host: &str) -> Self {
        Record {
            host: host.to_string(),
            success: 0,
            failure: 0,
            ewma_ttfb_ms: 0.0,
            last_ok_ms: 0,
            last_fail_ms: 0,
        }
    }

    fn score(&self) -> f64 {
        if self.success == 0 && self.failure == 0 {
            return 0.55;
        }
        let total = (self.success + self.failure) as f64;
        let success_rate = (self.success as f64 + 1.0) / (total + 2.0);
        let latency = if self.ewma_ttfb_ms <= 0.0 {
            0.5
        } else {
            1.0 / (1.0 + self.ewma_ttfb_ms / 450.0)
        };
        let recent = if self.last_ok_ms >= self.last_fail_ms && self.last_ok_ms > 0 { 1.0 } else { 0.0 };
        (success_rate * 0.62 + latency * 0.30 + recent * 0.08).clamp(0.0, 1.0)
    }

    fn quantized(&self) -> i64 {
        (self.score() * 20.0).round() as i64
    }
}

static RECORDS: Mutex<Vec<Record>> = Mutex::new(Vec::new());

pub fn host_of(url: &str) -> String {
    let rest = url.split_once("://").map(|(_, rest)| rest).unwrap_or(url);
    let authority = rest.split('/').next().unwrap_or("");
    if authority.is_empty() {
        return String::new();
    }
    match authority.rsplit_once('@') {
        Some((_, host)) => host.split(':').next().unwrap_or("").to_string(),
        None => authority.split(':').next().unwrap_or("").to_string(),
    }
}

fn with_record<F: FnOnce(&mut Record) -> R, R>(host: &str, fallback: R, action: F) -> R {
    if host.is_empty() {
        return fallback;
    }
    let mut records = RECORDS.lock().unwrap_or_else(|error| error.into_inner());
    let index = records.iter().position(|record| record.host == host);
    let index = match index {
        Some(index) => index,
        None => {
            records.push(Record::new(host));
            records.len() - 1
        }
    };
    action(&mut records[index])
}

pub fn note(url: &str, success: bool, ttfb_ms: i64) -> bool {
    let host = host_of(url);
    if host.is_empty() {
        return false;
    }
    let now = now_ms();
    with_record(&host, false, |record| {
        if success {
            record.success = record.success.saturating_add(1);
            let sample = ttfb_ms.clamp(0, 60_000) as f64;
            record.ewma_ttfb_ms = if record.ewma_ttfb_ms <= 0.0 {
                sample
            } else {
                record.ewma_ttfb_ms * 0.7 + sample * 0.3
            };
            record.last_ok_ms = now;
        } else {
            record.failure = record.failure.saturating_add(1);
            record.last_fail_ms = now;
        }
        true
    })
}

fn now_ms() -> i64 {
    use std::time::{SystemTime, UNIX_EPOCH};
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_millis() as i64)
        .unwrap_or(0)
}

/// Stable sort by a coarse score. Equal or near-equal records keep the
/// server's original order, which avoids route flapping during playback.
pub fn order(urls: &[String]) -> Vec<String> {
    let mut scored: Vec<(usize, i64, String)> = urls
        .iter()
        .enumerate()
        .map(|(index, url)| {
            let host = host_of(url);
            let score = with_record(&host, 11, |record| record.quantized());
            (index, score, url.clone())
        })
        .collect();
    scored.sort_by(|left, right| right.1.cmp(&left.1).then(left.0.cmp(&right.0)));
    scored.into_iter().map(|(_, _, url)| url).collect()
}

pub fn order_json(urls: &[String]) -> String {
    let ordered = order(urls);
    let mut out = String::from("[");
    for (index, url) in ordered.iter().enumerate() {
        if index > 0 { out.push(','); }
        out.push_str(&quote(url));
    }
    out.push(']');
    out
}

pub fn snapshot_json() -> String {
    let records = RECORDS.lock().unwrap_or_else(|error| error.into_inner());
    let mut out = String::from("[");
    for (index, record) in records.iter().enumerate() {
        if index > 0 { out.push(','); }
        out.push_str("{\"host\":");
        out.push_str(&quote(&record.host));
        out.push_str(",\"success\":");
        out.push_str(&record.success.to_string());
        out.push_str(",\"failure\":");
        out.push_str(&record.failure.to_string());
        out.push_str(",\"ttfb_ms\":");
        out.push_str(&format!("{:.0}", record.ewma_ttfb_ms));
        out.push_str(",\"score\":");
        out.push_str(&format!("{:.2}", record.score()));
        out.push('}');
    }
    out.push(']');
    out
}

pub fn parse_urls(json_text: &str) -> Result<Vec<String>, String> {
    let root = json::parse(json_text).map_err(|error| format!("播放地址解析失败：{}", error))?;
    let list = root.as_array().ok_or_else(|| "播放地址列表无效".to_string())?;
    Ok(list.iter().filter_map(|item| match item {
        Json::Str(value) if !value.is_empty() => Some(value.clone()),
        _ => None,
    }).collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn extracts_host_without_path_or_port() {
        assert_eq!(host_of("https://xy1.example.com:4483/a/b?x=1"), "xy1.example.com");
        assert_eq!(host_of("https://example.com/a"), "example.com");
        assert_eq!(host_of(""), "");
    }

    #[test]
    fn failure_demotes_and_success_promotes() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        RECORDS.lock().unwrap_or_else(|error| error.into_inner()).clear();
        let urls = vec![
            "https://primary.example/a".to_string(),
            "https://backup.example/a".to_string(),
        ];
        assert_eq!(order(&urls), urls);
        note(&urls[0], false, 0);
        assert_eq!(order(&urls)[0], urls[1]);
        note(&urls[1], true, 120);
        note(&urls[1], true, 100);
        assert_eq!(order(&urls)[0], urls[1]);
    }

    #[test]
    fn snapshot_contains_hosts_not_queries() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        RECORDS.lock().unwrap_or_else(|error| error.into_inner()).clear();
        note("https://a.example/path?token=secret", true, 80);
        let snapshot = snapshot_json();
        assert!(snapshot.contains("a.example"));
        assert!(!snapshot.contains("secret"));
    }
}
