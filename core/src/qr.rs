//! Minimal zero-dependency QR Code Byte-mode encoder (ISO/IEC 18004, Versions 1..=12, ECC-M).
//! Used on Android so login QR rendering does not need the ~550 KB ZXing Java dependency.

/// Per-version ECC-M specification: (data_bytes, num_blocks_g1, data_per_g1, num_blocks_g2, data_per_g2, ec_per_block).
#[derive(Clone, Copy)]
struct VersionSpec {
    data_cap: usize,
    g1_blocks: usize,
    g1_data: usize,
    g2_blocks: usize,
    g2_data: usize,
    ec_per_block: usize,
}

const SPECS_M: [VersionSpec; 12] = [
    VersionSpec { data_cap: 16,  g1_blocks: 1, g1_data: 16,  g2_blocks: 0, g2_data: 0,  ec_per_block: 10 }, // V1
    VersionSpec { data_cap: 28,  g1_blocks: 1, g1_data: 28,  g2_blocks: 0, g2_data: 0,  ec_per_block: 16 }, // V2
    VersionSpec { data_cap: 44,  g1_blocks: 1, g1_data: 44,  g2_blocks: 0, g2_data: 0,  ec_per_block: 26 }, // V3
    VersionSpec { data_cap: 64,  g1_blocks: 2, g1_data: 32,  g2_blocks: 0, g2_data: 0,  ec_per_block: 18 }, // V4
    VersionSpec { data_cap: 86,  g1_blocks: 2, g1_data: 43,  g2_blocks: 0, g2_data: 0,  ec_per_block: 24 }, // V5
    VersionSpec { data_cap: 108, g1_blocks: 4, g1_data: 27,  g2_blocks: 0, g2_data: 0,  ec_per_block: 16 }, // V6
    VersionSpec { data_cap: 124, g1_blocks: 4, g1_data: 31,  g2_blocks: 0, g2_data: 0,  ec_per_block: 18 }, // V7
    VersionSpec { data_cap: 154, g1_blocks: 2, g1_data: 38,  g2_blocks: 2, g2_data: 39, ec_per_block: 22 }, // V8
    VersionSpec { data_cap: 182, g1_blocks: 3, g1_data: 36,  g2_blocks: 2, g2_data: 37, ec_per_block: 22 }, // V9
    VersionSpec { data_cap: 216, g1_blocks: 4, g1_data: 43,  g2_blocks: 1, g2_data: 44, ec_per_block: 26 }, // V10
    VersionSpec { data_cap: 254, g1_blocks: 1, g1_data: 50,  g2_blocks: 4, g2_data: 51, ec_per_block: 30 }, // V11
    VersionSpec { data_cap: 290, g1_blocks: 6, g1_data: 36,  g2_blocks: 2, g2_data: 37, ec_per_block: 22 }, // V12
];

fn alignment_centers(version: usize) -> Vec<usize> {
    if version <= 1 {
        return Vec::new();
    }
    let count = version / 7 + 2;
    let last = version * 4 + 10;
    let first = 6usize;
    let step = if version == 32 {
        26
    } else {
        let raw = ((last - first) as f64) / ((count - 1) as f64);
        ((raw.ceil() as usize) + 1) & !1
    };
    let mut out = vec![first];
    let mut pos = last;
    while out.len() < count {
        out.push(pos);
        pos = pos.saturating_sub(step);
    }
    out[1..].reverse();
    out
}

fn gf_mul(mut a: u8, mut b: u8) -> u8 {
    let mut res = 0u8;
    for _ in 0..8 {
        if (b & 1) != 0 {
            res ^= a;
        }
        let carry = (a & 0x80) != 0;
        a <<= 1;
        if carry {
            a ^= 0x1d;
        }
        b >>= 1;
    }
    res
}

fn rs_ec_bytes(data: &[u8], ec_len: usize) -> Vec<u8> {
    let mut gen = vec![0u8; ec_len];
    gen[ec_len - 1] = 1;
    let mut root = 1u8;
    for _ in 0..ec_len {
        for j in 0..ec_len {
            gen[j] = gf_mul(gen[j], root);
            if j + 1 < ec_len {
                gen[j] ^= gen[j + 1];
            }
        }
        root = gf_mul(root, 0x02);
    }

    let mut rem = vec![0u8; ec_len];
    for &b in data {
        let factor = b ^ rem[0];
        rem.copy_within(1..ec_len, 0);
        rem[ec_len - 1] = 0;
        for j in 0..ec_len {
            rem[j] ^= gf_mul(gen[j], factor);
        }
    }
    rem
}

fn push_bits(buf: &mut Vec<u8>, bit_len: &mut usize, val: u32, count: usize) {
    for shift in (0..count).rev() {
        let bit = ((val >> shift) & 1) as u8;
        let idx = *bit_len / 8;
        if idx >= buf.len() {
            buf.push(0);
        }
        buf[idx] |= bit << (7 - (*bit_len % 8));
        *bit_len += 1;
    }
}

fn set_fn_module(modules: &mut [bool], is_fn: &mut [bool], size: usize, x: usize, y: usize, dark: bool) {
    let idx = y * size + x;
    modules[idx] = dark;
    is_fn[idx] = true;
}

fn draw_finder(modules: &mut [bool], is_fn: &mut [bool], size: usize, cx: usize, cy: usize) {
    for dy in -4isize..=4 {
        for dx in -4isize..=4 {
            let x = cx as isize + dx;
            let y = cy as isize + dy;
            if x >= 0 && x < size as isize && y >= 0 && y < size as isize {
                let d = dx.abs().max(dy.abs());
                let dark = d != 2 && d != 4;
                set_fn_module(modules, is_fn, size, x as usize, y as usize, dark);
            }
        }
    }
}

fn draw_alignment(modules: &mut [bool], is_fn: &mut [bool], size: usize, cx: usize, cy: usize) {
    for dy in -2isize..=2 {
        for dx in -2isize..=2 {
            let dark = dx.abs().max(dy.abs()) != 1;
            set_fn_module(modules, is_fn, size, (cx as isize + dx) as usize, (cy as isize + dy) as usize, dark);
        }
    }
}

fn draw_function_patterns(modules: &mut [bool], is_fn: &mut [bool], version: usize) {
    let size = version * 4 + 17;
    // Timing patterns
    for i in 0..size {
        let dark = i % 2 == 0;
        set_fn_module(modules, is_fn, size, 6, i, dark);
        set_fn_module(modules, is_fn, size, i, 6, dark);
    }
    // Finder patterns + separators
    draw_finder(modules, is_fn, size, 3, 3);
    draw_finder(modules, is_fn, size, size - 4, 3);
    draw_finder(modules, is_fn, size, 3, size - 4);
    // Alignment patterns
    let centers = alignment_centers(version);
    for (i, &cx) in centers.iter().enumerate() {
        for (j, &cy) in centers.iter().enumerate() {
            let corner = (i == 0 && j == 0)
                || (i == 0 && j + 1 == centers.len())
                || (i + 1 == centers.len() && j == 0);
            if !corner {
                draw_alignment(modules, is_fn, size, cx, cy);
            }
        }
    }
    // Reserve format info + dark module
    for i in 0..=5 {
        set_fn_module(modules, is_fn, size, 8, i, false);
        set_fn_module(modules, is_fn, size, i, 8, false);
    }
    set_fn_module(modules, is_fn, size, 8, 7, false);
    set_fn_module(modules, is_fn, size, 8, 8, false);
    set_fn_module(modules, is_fn, size, 7, 8, false);
    for i in 0..8 {
        if i < 7 {
            set_fn_module(modules, is_fn, size, 8, size - 1 - i, false);
        }
        set_fn_module(modules, is_fn, size, size - 1 - i, 8, false);
    }
    set_fn_module(modules, is_fn, size, 8, size - 8, true);

    // Version info for versions >= 7 (18 bits: 6 version bits + 12 BCH)
    if version >= 7 {
        let mut rem = version as u32;
        for _ in 0..12 {
            rem = (rem << 1) ^ ((rem >> 11) * 0x1F25);
        }
        let bits = ((version as u32) << 12) | rem;
        for i in 0..18 {
            let dark = ((bits >> i) & 1) != 0;
            let a = size - 11 + i % 3;
            let b = i / 3;
            set_fn_module(modules, is_fn, size, a, b, dark);
            set_fn_module(modules, is_fn, size, b, a, dark);
        }
    }
}

fn draw_format_bits(modules: &mut [bool], is_fn: &mut [bool], size: usize, mask: u32) {
    // ECC Level M = 0b00
    let data = mask & 0b111;
    let mut rem = data;
    for _ in 0..10 {
        rem = (rem << 1) ^ ((rem >> 9) * 0x537);
    }
    let bits = ((data << 10) | rem) ^ 0x5412;

    for i in 0..6 {
        set_fn_module(modules, is_fn, size, 8, i, ((bits >> i) & 1) != 0);
    }
    set_fn_module(modules, is_fn, size, 8, 7, ((bits >> 6) & 1) != 0);
    set_fn_module(modules, is_fn, size, 8, 8, ((bits >> 7) & 1) != 0);
    set_fn_module(modules, is_fn, size, 7, 8, ((bits >> 8) & 1) != 0);
    for i in 9..15 {
        set_fn_module(modules, is_fn, size, 14 - i, 8, ((bits >> i) & 1) != 0);
    }
    for i in 0..8 {
        set_fn_module(modules, is_fn, size, size - 1 - i, 8, ((bits >> i) & 1) != 0);
    }
    for i in 8..15 {
        set_fn_module(modules, is_fn, size, 8, size - 15 + i, ((bits >> i) & 1) != 0);
    }
    set_fn_module(modules, is_fn, size, 8, size - 8, true);
}

fn apply_mask(modules: &mut [bool], is_fn: &[bool], size: usize, mask: u32) {
    for y in 0..size {
        for x in 0..size {
            if is_fn[y * size + x] {
                continue;
            }
            let invert = match mask {
                0 => (x + y) % 2 == 0,
                1 => y % 2 == 0,
                2 => x % 3 == 0,
                3 => (x + y) % 3 == 0,
                4 => (x / 3 + y / 2) % 2 == 0,
                5 => (x * y) % 2 + (x * y) % 3 == 0,
                6 => ((x * y) % 2 + (x * y) % 3) % 2 == 0,
                7 => ((x + y) % 2 + (x * y) % 3) % 2 == 0,
                _ => false,
            };
            if invert {
                modules[y * size + x] = !modules[y * size + x];
            }
        }
    }
}

fn penalty_score(modules: &[bool], size: usize) -> u32 {
    let mut score = 0u32;
    // Rule 1: runs of >= 5 same-color modules
    for y in 0..size {
        let mut run_color = false;
        let mut run_len = 0u32;
        for x in 0..size {
            let c = modules[y * size + x];
            if c == run_color {
                run_len += 1;
                if run_len == 5 {
                    score += 3;
                } else if run_len > 5 {
                    score += 1;
                }
            } else {
                run_color = c;
                run_len = 1;
            }
        }
    }
    for x in 0..size {
        let mut run_color = false;
        let mut run_len = 0u32;
        for y in 0..size {
            let c = modules[y * size + x];
            if c == run_color {
                run_len += 1;
                if run_len == 5 {
                    score += 3;
                } else if run_len > 5 {
                    score += 1;
                }
            } else {
                run_color = c;
                run_len = 1;
            }
        }
    }
    // Rule 2: 2x2 blocks
    for y in 0..(size - 1) {
        for x in 0..(size - 1) {
            let c = modules[y * size + x];
            if c == modules[y * size + x + 1]
                && c == modules[(y + 1) * size + x]
                && c == modules[(y + 1) * size + x + 1]
            {
                score += 3;
            }
        }
    }
    // Rule 3: finder-like 1:1:3:1:1 patterns
    let pat_a = [true, false, true, true, true, false, true, false, false, false, false];
    let pat_b = [false, false, false, false, true, false, true, true, true, false, true];
    for y in 0..size {
        for x in 0..=(size - 11) {
            let mut m_a = true;
            let mut m_b = true;
            for k in 0..11 {
                let v = modules[y * size + x + k];
                if v != pat_a[k] { m_a = false; }
                if v != pat_b[k] { m_b = false; }
            }
            if m_a || m_b {
                score += 40;
            }
        }
    }
    for x in 0..size {
        for y in 0..=(size - 11) {
            let mut m_a = true;
            let mut m_b = true;
            for k in 0..11 {
                let v = modules[(y + k) * size + x];
                if v != pat_a[k] { m_a = false; }
                if v != pat_b[k] { m_b = false; }
            }
            if m_a || m_b {
                score += 40;
            }
        }
    }
    // Rule 4: dark ratio deviation from 50%
    let dark = modules.iter().filter(|&&b| b).count();
    let pct = (dark * 100) / (size * size);
    let dev = ((pct as isize - 50).abs() as u32) / 5;
    score + dev * 10
}

pub fn encode_qr_matrix(text: &str) -> Result<(usize, Vec<bool>), String> {
    let bytes = text.as_bytes();
    if bytes.is_empty() {
        return Err("二维码内容为空".to_string());
    }

    let mut chosen = None;
    for (idx, spec) in SPECS_M.iter().enumerate() {
        let ver = idx + 1;
        let cc_bits = if ver <= 9 { 8 } else { 16 };
        let header_bits = 4 + cc_bits;
        if header_bits + bytes.len() * 8 <= spec.data_cap * 8 {
            chosen = Some((ver, *spec, cc_bits));
            break;
        }
    }
    let (version, spec, cc_bits) = chosen.ok_or_else(|| "二维码内容过长".to_string())?;

    // 1. Encode Byte-mode bitstream + terminator + padding
    let mut data = Vec::with_capacity(spec.data_cap);
    let mut bit_len = 0usize;
    push_bits(&mut data, &mut bit_len, 0b0100, 4);
    push_bits(&mut data, &mut bit_len, bytes.len() as u32, cc_bits);
    for &b in bytes {
        push_bits(&mut data, &mut bit_len, b as u32, 8);
    }
    let cap_bits = spec.data_cap * 8;
    let term = (cap_bits - bit_len).min(4);
    push_bits(&mut data, &mut bit_len, 0, term);
    if bit_len % 8 != 0 {
        let pad = 8 - (bit_len % 8);
        push_bits(&mut data, &mut bit_len, 0, pad);
    }
    while data.len() < spec.data_cap {
        data.push(0xEC);
        if data.len() < spec.data_cap {
            data.push(0x11);
        }
    }

    // 2. Split blocks + RS EC + interleave
    let total_blocks = spec.g1_blocks + spec.g2_blocks;
    let mut data_blocks: Vec<Vec<u8>> = Vec::with_capacity(total_blocks);
    let mut ec_blocks: Vec<Vec<u8>> = Vec::with_capacity(total_blocks);
    let mut offset = 0usize;
    for i in 0..total_blocks {
        let blen = if i < spec.g1_blocks { spec.g1_data } else { spec.g2_data };
        let slice = data[offset..offset + blen].to_vec();
        offset += blen;
        ec_blocks.push(rs_ec_bytes(&slice, spec.ec_per_block));
        data_blocks.push(slice);
    }

    let max_d = spec.g1_data.max(spec.g2_data);
    let mut codewords = Vec::with_capacity(spec.data_cap + total_blocks * spec.ec_per_block);
    for i in 0..max_d {
        for blk in &data_blocks {
            if i < blk.len() {
                codewords.push(blk[i]);
            }
        }
    }
    for i in 0..spec.ec_per_block {
        for ec in &ec_blocks {
            codewords.push(ec[i]);
        }
    }

    // 3. Draw function patterns + zig-zag codewords
    let size = version * 4 + 17;
    let mut base_modules = vec![false; size * size];
    let mut is_fn = vec![false; size * size];
    draw_function_patterns(&mut base_modules, &mut is_fn, version);

    let mut bit_idx = 0usize;
    let total_bits = codewords.len() * 8;
    let mut right = size as isize - 1;
    let mut upward = true;
    while right >= 1 {
        if right == 6 {
            right = 5;
        }
        for step in 0..size {
            let y = if upward { size - 1 - step } else { step };
            for dx in 0..2isize {
                let x = (right - dx) as usize;
                let idx = y * size + x;
                if !is_fn[idx] {
                    let dark = if bit_idx < total_bits {
                        ((codewords[bit_idx / 8] >> (7 - (bit_idx % 8))) & 1) != 0
                    } else {
                        false
                    };
                    base_modules[idx] = dark;
                    bit_idx += 1;
                }
            }
        }
        right -= 2;
        upward = !upward;
    }

    // 4. Pick lowest-penalty mask
    let mut best_mask = 0u32;
    let mut best_score = u32::MAX;
    let mut best_modules = Vec::new();
    for mask in 0..8u32 {
        let mut trial = base_modules.clone();
        apply_mask(&mut trial, &is_fn, size, mask);
        draw_format_bits(&mut trial, &mut is_fn, size, mask);
        let sc = penalty_score(&trial, size);
        if sc < best_score {
            best_score = sc;
            best_mask = mask;
            best_modules = trial;
        }
    }
    let _ = best_mask;
    Ok((size, best_modules))
}

pub fn encode_qr_json(text: &str) -> Result<String, String> {
    let (size, modules) = encode_qr_matrix(text)?;
    let mut bits = String::with_capacity(modules.len());
    for &m in &modules {
        bits.push(if m { '1' } else { '0' });
    }
    Ok(format!("{{\"size\":{},\"modules\":\"{}\"}}", size, bits))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn assert_finder(modules: &[bool], size: usize, ox: usize, oy: usize) {
        for dy in 0..7 {
            for dx in 0..7 {
                let edge = dx == 0 || dx == 6 || dy == 0 || dy == 6;
                let center = (2..=4).contains(&dx) && (2..=4).contains(&dy);
                assert_eq!(modules[(oy + dy) * size + (ox + dx)], edge || center);
            }
        }
    }

    #[test]
    fn encodes_bilibili_login_url_with_valid_finders_and_timing() {
        let url = "https://passport.bilibili.com/h5-app/passport/login/scan?navhide=1&qrcode_key=0123456789abcdef0123456789abcdef";
        let (size, modules) = encode_qr_matrix(url).expect("qr should encode");
        assert_eq!(modules.len(), size * size);
        assert!((size - 17) % 4 == 0);
        assert_finder(&modules, size, 0, 0);
        assert_finder(&modules, size, size - 7, 0);
        assert_finder(&modules, size, 0, size - 7);
        // Dark module at (8, size - 8)
        assert!(modules[(size - 8) * size + 8]);
        // Timing pattern
        assert!(modules[6 * size + 8]);
        assert!(!modules[6 * size + 9]);
        let json = encode_qr_json(url).expect("json");
        assert!(json.starts_with(&format!("{{\"size\":{},\"modules\":\"", size)));
    }

    #[test]
    fn rejects_empty_or_oversized_payload() {
        assert!(encode_qr_matrix("").is_err());
        let huge = "a".repeat(400);
        assert!(encode_qr_matrix(&huge).is_err());
    }
}
