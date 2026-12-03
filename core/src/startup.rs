//! Playback startup phase timer. UIKit records named moments; Rust owns the
//! ordered model and emits one sanitized JSON snapshot for evidence.

use std::sync::Mutex;
use std::time::Instant;

use crate::json::quote;

#[derive(Default)]
struct Trace {
    started: Option<Instant>,
    total_ms: i64,
    marks: Vec<(String, i64, i64)>,
}

static TRACE: Mutex<Trace> = Mutex::new(Trace { started: None, total_ms: 0, marks: Vec::new() });

fn elapsed_ms(trace: &Trace) -> i64 {
    trace.started.map(|started| started.elapsed().as_millis() as i64).unwrap_or(0)
}

pub fn reset() {
    let mut trace = TRACE.lock().unwrap_or_else(|error| error.into_inner());
    *trace = Trace { started: Some(Instant::now()), total_ms: 0, marks: Vec::new() };
}

pub fn mark(name: &str) -> bool {
    if name.is_empty() {
        return false;
    }
    let mut trace = TRACE.lock().unwrap_or_else(|error| error.into_inner());
    if trace.started.is_none() {
        trace.started = Some(Instant::now());
    }
    if trace.marks.iter().any(|(existing, _, _)| existing == name) {
        return false;
    }
    let at = elapsed_ms(&trace);
    let previous = trace.marks.last().map(|(_, at, _)| *at).unwrap_or(0);
    trace.marks.push((name.to_string(), at, at - previous));
    trace.total_ms = at;
    true
}

pub fn snapshot_json() -> String {
    let mut trace = TRACE.lock().unwrap_or_else(|error| error.into_inner());
    trace.total_ms = elapsed_ms(&trace);
    let mut out = String::from("{\"total_ms\":");
    out.push_str(&trace.total_ms.to_string());
    out.push_str(",\"marks\":[");
    for (index, (name, at, delta)) in trace.marks.iter().enumerate() {
        if index > 0 { out.push(','); }
        out.push_str("{\"name\":");
        out.push_str(&quote(name));
        out.push_str(",\"at_ms\":");
        out.push_str(&at.to_string());
        out.push_str(",\"delta_ms\":");
        out.push_str(&delta.to_string());
        out.push('}');
    }
    out.push_str("]}");
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn marks_keep_order_and_ignore_duplicates() {
        let _guard = crate::TEST_LOCK.lock().unwrap_or_else(|error| error.into_inner());
        reset();
        assert!(mark("detail_request"));
        assert!(!mark("detail_request"));
        assert!(mark("detail_ready"));
        let snapshot = snapshot_json();
        assert!(snapshot.contains("\"name\":\"detail_request\""));
        assert!(snapshot.contains("\"name\":\"detail_ready\""));
        assert_eq!(snapshot.matches("detail_request").count(), 1);
    }
}
