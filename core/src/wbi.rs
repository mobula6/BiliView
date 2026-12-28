//! WBI request signing.
//!
//! Bilibili's web endpoints expect `wts` + a lexicographically sorted,
//! percent-encoded query and `w_rid = md5(query + mixinKey)`. The permutation
//! table is protocol data, not a style choice.

use crate::md5::md5_hex;

const MIXIN_TAB: [usize; 64] = [
    46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, 27, 43, 5, 49, 33, 9, 42, 19, 29,
    28, 14, 39, 12, 38, 41, 13, 37, 48, 7, 16, 24, 55, 40, 61, 26, 17, 0, 1, 60, 51, 30, 4, 22, 25,
    54, 21, 56, 59, 6, 63, 57, 62, 11, 36, 20, 34, 44, 52,
];

pub fn mixin_key(img_key: &str, sub_key: &str) -> Option<String> {
    let raw = format!("{}{}", img_key, sub_key);
    if raw.chars().count() < 64 {
        return None;
    }
    // The table indexes the 64 ASCII key characters. Keys are hex in practice;
    // reject anything else so we fail closed instead of producing a bad URL.
    if !raw.is_ascii() {
        return None;
    }
    let bytes = raw.as_bytes();
    let mut out = String::with_capacity(32);
    for &index in MIXIN_TAB.iter().take(32) {
        out.push(bytes[index] as char);
    }
    Some(out)
}

/// Extract the key filename from a nav `img_url`/`sub_url` value.
pub fn key_from_url(url: &str) -> Option<String> {
    let file = url.rsplit('/').next()?;
    let stem = file.split('.').next()?;
    if stem.len() >= 16 && stem.bytes().all(|b| b.is_ascii_hexdigit()) {
        Some(stem.to_string())
    } else {
        None
    }
}

pub fn percent_encode(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for byte in input.as_bytes() {
        match byte {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'.' | b'_' | b'~' => {
                out.push(*byte as char)
            }
            _ => out.push_str(&format!("%{:02X}", byte)),
        }
    }
    out
}

pub fn signed_query(params: &[(&str, String)], mixin: &str, wts: i64) -> String {
    let mut pairs: Vec<(&str, String)> = params.to_vec();
    pairs.push(("wts", wts.to_string()));
    pairs.sort_by(|a, b| a.0.cmp(b.0));
    let query = pairs
        .iter()
        .map(|(key, value)| format!("{}={}", percent_encode(key), percent_encode(value)))
        .collect::<Vec<_>>()
        .join("&");
    let signature = md5_hex(format!("{}{}", query, mixin).as_bytes());
    format!("{}&w_rid={}", query, signature)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn extracts_nav_keys() {
        assert_eq!(
            key_from_url("https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png"),
            Some("7cd084941338484aae1ad9425b84077c".to_string())
        );
        assert_eq!(key_from_url("bad"), None);
    }

    #[test]
    fn builds_known_mixin_key() {
        let mixin = mixin_key(
            "7cd084941338484aae1ad9425b84077c",
            "4932caff0ff746eab6f01bf08b70ac45",
        )
        .unwrap();
        assert_eq!(mixin, "ea1db124af3c7062474693fa704f4ff8");
    }

    #[test]
    fn signature_matches_reference_vector() {
        let params = vec![
            ("ps", "12".to_string()),
            ("fresh_type", "4".to_string()),
            ("feed_version", "V8".to_string()),
            ("fresh_idx", "1".to_string()),
            ("fresh_idx_1h", "1".to_string()),
            ("fetch_row", "1".to_string()),
            ("brush", "0".to_string()),
            ("homepage_ver", "1".to_string()),
            ("web_location", "1430650".to_string()),
        ];
        let query = signed_query(&params, "ea1db124af3c7062474693fa704f4ff8", 1_700_000_000);
        assert_eq!(
            query,
            "brush=0&feed_version=V8&fetch_row=1&fresh_idx=1&fresh_idx_1h=1&fresh_type=4&homepage_ver=1&ps=12&web_location=1430650&wts=1700000000&w_rid=d3c812e5b127c8f18cfdeb139c48843a"
        );
    }

    #[test]
    fn encodes_unreserved_and_utf8() {
        assert_eq!(percent_encode("a b/中~_-."), "a%20b%2F%E4%B8%AD~_-.");
    }
}
