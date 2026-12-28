//! Shared media helpers: URL normalization, CDN mirror choice and the single
//! quality-label table used by both progressive and DASH playback.

pub fn https_url(raw: &str) -> String {
    let trimmed = raw.trim();
    if let Some(rest) = trimmed.strip_prefix("//") {
        format!("https://{}", rest)
    } else if let Some(rest) = trimmed.strip_prefix("http://") {
        format!("https://{}", rest)
    } else {
        trimmed.to_string()
    }
}

/// Prefer the standard bilivideo mirrors over occasional non-standard edge
/// hosts such as `*.mountaintoys.cn:4483`. Mirrors come from Bilibili itself;
/// this is resource selection, not a retry pipeline.
pub fn preferred_url(primary: &str, backups: &[String]) -> String {
    for candidate in backups {
        if candidate.contains("bilivideo.com") && !candidate.contains(":4483") {
            return candidate.clone();
        }
    }
    if primary.contains("bilivideo.com") && !primary.contains(":4483") {
        return primary.to_string();
    }
    if let Some(candidate) = backups.first() {
        return candidate.clone();
    }
    primary.to_string()
}

pub fn quality_label(qn: i32) -> &'static str {
    match qn {
        16 => "360P",
        32 => "480P",
        64 => "720P",
        74 => "720P60",
        80 => "1080P",
        112 => "1080P+",
        116 => "1080P60",
        120 => "4K",
        125 => "HDR",
        126 => "杜比视界",
        127 => "8K",
        _ => "",
    }
}

/// Normalize user quality preference across videos:
/// - 112 (1080P+) and 116 (1080P60) share the unified high-1080P tier (canonical 116).
/// - Values below 720P (16/32) are upgraded to 64 (720P) since 360P/480P are
///   removed from user-selectable options.
pub fn normalize_preferred_qn(qn: i32) -> i32 {
    if qn <= 0 {
        return 0;
    }
    if qn == 112 || qn == 116 {
        return 116;
    }
    if qn < 64 {
        return 64;
    }
    qn
}

/// Normalize the selectable quality list exposed to the UI:
/// - Merge 112 (1080P+) and 116 (1080P60) into ONE option (preferring 116 when
///   available, otherwise 112).
/// - Remove 16 (360P) and 32 (480P) whenever at least one >=720P track exists;
///   only keep the single best legacy track (<64) when a video has zero >=720P
///   tracks so playback never fails.
pub fn filter_accept_quality(raw_ids: &[i32]) -> Vec<i32> {
    let mut valid: Vec<i32> = raw_ids
        .iter()
        .copied()
        .filter(|qn| *qn > 0 && !quality_label(*qn).is_empty())
        .collect();
    if valid.is_empty() {
        return valid;
    }
    valid.sort_unstable_by(|a, b| b.cmp(a));
    valid.dedup();

    let has_116 = valid.contains(&116);
    if has_116 {
        valid.retain(|qn| *qn != 112);
    }

    let has_hd = valid.iter().any(|qn| *qn >= 64);
    if has_hd {
        valid.retain(|qn| *qn >= 64);
    } else if let Some(&best_legacy) = valid.first() {
        valid = vec![best_legacy];
    }
    valid
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn filter_accept_merges_112_116_and_drops_sd_when_hd_exists() {
        assert_eq!(
            filter_accept_quality(&[120, 116, 112, 80, 64, 32, 16]),
            vec![120, 116, 80, 64]
        );
        assert_eq!(
            filter_accept_quality(&[112, 80, 64, 32, 16]),
            vec![112, 80, 64]
        );
        assert_eq!(filter_accept_quality(&[80, 64, 32, 16]), vec![80, 64]);
        assert_eq!(filter_accept_quality(&[32, 16]), vec![32]);
        assert_eq!(filter_accept_quality(&[16]), vec![16]);
    }

    #[test]
    fn normalize_preferred_unifies_high_1080p_and_upgrades_sd() {
        assert_eq!(normalize_preferred_qn(112), 116);
        assert_eq!(normalize_preferred_qn(116), 116);
        assert_eq!(normalize_preferred_qn(80), 80);
        assert_eq!(normalize_preferred_qn(32), 64);
        assert_eq!(normalize_preferred_qn(16), 64);
    }
}
