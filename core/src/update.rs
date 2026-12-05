//! GitHub Releases update checker parser & strict validator.

use crate::json::{self, Json};

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
struct Semver {
    major: u64,
    minor: u64,
    patch: u64,
}

impl Semver {
    fn parse(raw: &str) -> Option<Self> {
        let mut s = raw.trim();
        if let Some(rest) = s.strip_prefix('v').or_else(|| s.strip_prefix('V')) {
            s = rest;
        }
        let core = s.split(['-', '+']).next()?.trim();
        if core.is_empty() {
            return None;
        }
        let parts: Vec<&str> = core.split('.').collect();
        if parts.len() < 2 || parts.len() > 3 {
            return None;
        }
        let parse_num = |part: &str| -> Option<u64> {
            if part.is_empty() || !part.bytes().all(|b| b.is_ascii_digit()) {
                return None;
            }
            part.parse::<u64>().ok()
        };
        let major = parse_num(parts[0])?;
        let minor = parse_num(parts[1])?;
        let patch = if parts.len() == 3 {
            parse_num(parts[2])?
        } else {
            0
        };
        Some(Self {
            major,
            minor,
            patch,
        })
    }

    fn normalized(self) -> String {
        format!("{}.{}.{}", self.major, self.minor, self.patch)
    }
}

fn sanitize_github_url(raw: &str) -> &str {
    let trimmed = raw.trim();
    if !trimmed.starts_with("https://github.com/") {
        return "";
    }
    if trimmed
        .chars()
        .any(|c| c.is_whitespace() || c.is_control() || c == '\\')
    {
        return "";
    }
    trimmed
}

fn truncate_utf8_chars(text: &str, max_chars: usize) -> String {
    let trimmed = text.trim();
    let mut count = 0usize;
    for (idx, _) in trimmed.char_indices() {
        if count == max_chars {
            let mut out = trimmed[..idx].trim_end().to_string();
            out.push_str("...");
            return out;
        }
        count += 1;
    }
    trimmed.to_string()
}

pub fn check_latest_release(current_version: &str, release_json: &str) -> Result<String, String> {
    let current = Semver::parse(current_version)
        .ok_or_else(|| "当前应用版本号格式无效".to_string())?;
    let doc = json::parse(release_json).map_err(|e| format!("发布信息 JSON 无效: {}", e))?;
    if !matches!(doc, Json::Obj(_)) {
        return Err("发布信息根节点必须为对象".to_string());
    }

    let tag_name = doc.str_at("tag_name").trim();
    let draft = doc.bool_at("draft");
    let prerelease = doc.bool_at("prerelease");
    let raw_title = doc.str_at("name").trim();
    let title = if raw_title.is_empty() {
        tag_name
    } else {
        raw_title
    };
    let notes = truncate_utf8_chars(doc.str_at("body"), 600);
    let published_at = doc.str_at("published_at").trim();
    let html_url = sanitize_github_url(doc.str_at("html_url"));

    let mut ipa_url = "";
    let mut ipa_name = "";
    let mut ipa_size: i64 = 0;
    let mut apk_url = "";
    let mut apk_name = "";
    let mut apk_size: i64 = 0;
    let mut apk_is_universal = false;
    if let Some(assets) = doc.get("assets").and_then(Json::as_array) {
        for asset in assets {
            let name = asset.str_at("name").trim();
            let lower = name.to_ascii_lowercase();
            let candidate = sanitize_github_url(asset.str_at("browser_download_url"));
            if candidate.is_empty() {
                continue;
            }
            if ipa_url.is_empty() && lower.ends_with(".ipa") {
                ipa_url = candidate;
                ipa_name = name;
                ipa_size = asset.i64_at("size").max(0);
            } else if lower.ends_with(".apk") {
                let is_uni = lower.contains("universal");
                if apk_url.is_empty() || (is_uni && !apk_is_universal) {
                    apk_url = candidate;
                    apk_name = name;
                    apk_size = asset.i64_at("size").max(0);
                    apk_is_universal = is_uni;
                }
            }
        }
    }

    let latest = Semver::parse(tag_name);
    let has_update = !draft
        && !prerelease
        && latest.map(|v| v > current).unwrap_or(false);
    let latest_version = latest.map(Semver::normalized).unwrap_or_default();

    Ok(format!(
        "{{\"has_update\":{},\"current_version\":{},\"latest_version\":{},\"tag_name\":{},\"title\":{},\"notes\":{},\"html_url\":{},\"ipa_url\":{},\"ipa_name\":{},\"ipa_size\":{},\"apk_url\":{},\"apk_name\":{},\"apk_size\":{},\"published_at\":{}}}",
        has_update,
        json::quote(&current.normalized()),
        json::quote(&latest_version),
        json::quote(tag_name),
        json::quote(title),
        json::quote(&notes),
        json::quote(html_url),
        json::quote(ipa_url),
        json::quote(ipa_name),
        ipa_size,
        json::quote(apk_url),
        json::quote(apk_name),
        apk_size,
        json::quote(published_at),
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_newer_release_and_ipa_asset() {
        let payload = r#"{
            "tag_name": "v0.9.37",
            "name": "BiliView v0.9.37",
            "body": "修复若干问题并优化体验。",
            "html_url": "https://github.com/example/BiliView/releases/tag/v0.9.37",
            "draft": false,
            "prerelease": false,
            "published_at": "2026-12-01T10:00:00Z",
            "assets": [
                {"name": "checksums.txt", "browser_download_url": "https://github.com/example/BiliView/releases/download/v0.9.37/checksums.txt", "size": 120},
                {"name": "BiliView-0.9.37-iOS10.3.3.ipa", "browser_download_url": "https://github.com/example/BiliView/releases/download/v0.9.37/BiliView-0.9.37-iOS10.3.3.ipa", "size": 5242880}
            ]
        }"#;
        let out = check_latest_release("0.9.36", payload).unwrap();
        let parsed = json::parse(&out).unwrap();
        assert!(parsed.bool_at("has_update"));
        assert_eq!(parsed.str_at("current_version"), "0.9.36");
        assert_eq!(parsed.str_at("latest_version"), "0.9.37");
        assert_eq!(parsed.str_at("ipa_name"), "BiliView-0.9.37-iOS10.3.3.ipa");
        assert_eq!(parsed.i64_at("ipa_size"), 5242880);
        assert!(parsed.str_at("ipa_url").starts_with("https://github.com/"));
        assert_eq!(parsed.str_at("apk_url"), "");
    }

    #[test]
    fn detects_universal_apk_alongside_ipa() {
        let payload = r#"{
            "tag_name": "v1.1.0",
            "html_url": "https://github.com/example/BiliView/releases/tag/v1.1.0",
            "draft": false,
            "prerelease": false,
            "assets": [
                {"name": "BiliView-1.1.0-iOS10.3.3.ipa", "browser_download_url": "https://github.com/example/BiliView/releases/download/v1.1.0/BiliView-1.1.0-iOS10.3.3.ipa", "size": 3400000},
                {"name": "BiliView-1.1.0-android-arm64-v8a.apk", "browser_download_url": "https://github.com/example/BiliView/releases/download/v1.1.0/BiliView-1.1.0-android-arm64-v8a.apk", "size": 5000000},
                {"name": "BiliView-1.1.0-android-universal.apk", "browser_download_url": "https://github.com/example/BiliView/releases/download/v1.1.0/BiliView-1.1.0-android-universal.apk", "size": 8000000}
            ]
        }"#;
        let parsed = json::parse(&check_latest_release("1.0.0", payload).unwrap()).unwrap();
        assert!(parsed.bool_at("has_update"));
        assert_eq!(parsed.str_at("ipa_name"), "BiliView-1.1.0-iOS10.3.3.ipa");
        assert_eq!(parsed.str_at("apk_name"), "BiliView-1.1.0-android-universal.apk");
        assert_eq!(parsed.i64_at("apk_size"), 8000000);
    }

    #[test]
    fn treats_same_or_older_version_as_up_to_date() {
        let same = r#"{"tag_name":"v0.9.37","html_url":"https://github.com/example/BiliView/releases/tag/v0.9.37","draft":false,"prerelease":false}"#;
        let p1 = json::parse(&check_latest_release("0.9.37", same).unwrap()).unwrap();
        assert!(!p1.bool_at("has_update"));

        let older = r#"{"tag_name":"v0.9.36","html_url":"https://github.com/example/BiliView/releases/tag/v0.9.36","draft":false,"prerelease":false}"#;
        let p2 = json::parse(&check_latest_release("0.9.37", older).unwrap()).unwrap();
        assert!(!p2.bool_at("has_update"));
    }

    #[test]
    fn ignores_draft_and_prerelease() {
        let draft = r#"{"tag_name":"v0.9.99","html_url":"https://github.com/example/BiliView/releases/tag/v0.9.99","draft":true,"prerelease":false}"#;
        assert!(!json::parse(&check_latest_release("0.9.37", draft).unwrap()).unwrap().bool_at("has_update"));

        let pre = r#"{"tag_name":"v1.0.0","html_url":"https://github.com/example/BiliView/releases/tag/v1.0.0","draft":false,"prerelease":true}"#;
        assert!(!json::parse(&check_latest_release("0.9.37", pre).unwrap()).unwrap().bool_at("has_update"));
    }

    #[test]
    fn rejects_non_github_urls() {
        let payload = r#"{
            "tag_name": "v0.9.38",
            "html_url": "https://evil.example/phish",
            "draft": false,
            "prerelease": false,
            "assets": [
                {"name": "BiliView.ipa", "browser_download_url": "http://github.com/insecure.ipa", "size": 100},
                {"name": "BiliView2.ipa", "browser_download_url": "https://attacker.com/BiliView.ipa", "size": 100}
            ]
        }"#;
        let parsed = json::parse(&check_latest_release("0.9.37", payload).unwrap()).unwrap();
        assert!(parsed.bool_at("has_update"));
        assert_eq!(parsed.str_at("html_url"), "");
        assert_eq!(parsed.str_at("ipa_url"), "");
    }

    #[test]
    fn compares_multidigit_semver_and_two_part_tags() {
        let high_patch = r#"{"tag_name":"V0.9.100-beta1","html_url":"https://github.com/example/BiliView/releases/tag/v0.9.100","draft":false,"prerelease":false}"#;
        let p1 = json::parse(&check_latest_release("0.9.37", high_patch).unwrap()).unwrap();
        assert!(p1.bool_at("has_update"));
        assert_eq!(p1.str_at("latest_version"), "0.9.100");

        let two_part = r#"{"tag_name":"v1.0","html_url":"https://github.com/example/BiliView/releases/tag/v1.0","draft":false,"prerelease":false}"#;
        let p2 = json::parse(&check_latest_release("1.0.0", two_part).unwrap()).unwrap();
        assert!(!p2.bool_at("has_update"));
    }

    #[test]
    fn truncates_long_cjk_notes_cleanly() {
        let long_body: String = "更新".repeat(400);
        let payload = format!(
            "{{\"tag_name\":\"v0.9.38\",\"body\":{},\"html_url\":\"https://github.com/example/BiliView/releases/tag/v0.9.38\",\"draft\":false,\"prerelease\":false}}",
            json::quote(&long_body)
        );
        let parsed = json::parse(&check_latest_release("0.9.37", &payload).unwrap()).unwrap();
        let notes = parsed.str_at("notes");
        assert!(notes.ends_with("..."));
        assert!(notes.chars().count() <= 603);
    }

    #[test]
    fn rejects_invalid_current_version_or_json() {
        assert!(check_latest_release("not-a-version", "{}").is_err());
        assert!(check_latest_release("0.9.37", "not json").is_err());
    }
}
