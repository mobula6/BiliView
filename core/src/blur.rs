//! Zero-dependency O(W*H) RGBA image blur, fused progressive top-edge blur,
//! and Bilibili CDN thumbnail URL builder.
//!
//! Used on Android API 26–30 (e.g., Snapdragon 820 / HarmonyOS / Android 10-11 devices)
//! where `RenderEffect` (API 31+) is unavailable, providing crisp real-time
//! frosted glass and progressive edge blur at sub-millisecond cost.

use std::cell::RefCell;

#[derive(Default)]
struct BlurScratch {
    line: Vec<u8>,
    whisper: Vec<u8>,
    light: Vec<u8>,
    med: Vec<u8>,
    heavy: Vec<u8>,
    col_sums: Vec<u32>,
    v_copy: Vec<u8>,
    cached_row_key: (usize, usize, u32),
    row_b: Vec<f32>,
    y_whisper_end: usize,
    y_t2_end: usize,
    y_t3_end: usize,
    y_t4_end: usize,
    cached_xlut_key: (usize, usize),
    x_lut: Vec<(usize, usize, u32, u32)>,
    blend_row0: Vec<u8>,
    blend_row1: Vec<u8>,
}

thread_local! {
    static BLUR_SCRATCH: RefCell<BlurScratch> = RefCell::new(BlurScratch::default());
}

#[inline(always)]
fn box_reciprocal(win: u32) -> u32 {
    ((1u32 << 16) + win / 2) / win
}

#[inline(always)]
fn fast_div_win(sum: u32, inv: u32) -> u8 {
    ((sum * inv + 32768) >> 16) as u8
}

/// Performs a 3-pass separable box blur (closely approximating Gaussian blur)
/// on an in-memory `RGBA_8888` pixel slice of size `width * height * 4`.
/// Returns `true` if blurred successfully, `false` on invalid buffer geometry.
pub fn blur_rgba_in_place(pixels: &mut [u8], width: usize, height: usize, radius: usize) -> bool {
    if width < 2 || height < 2 || radius == 0 {
        return false;
    }
    let expected = match width.checked_mul(height).and_then(|n| n.checked_mul(4)) {
        Some(n) => n,
        None => return false,
    };
    if pixels.len() < expected {
        return false;
    }

    let r = radius.min(64);
    let max_dim = width.max(height);
    let need_line = max_dim * 4;
    let total_bytes = width * height * 4;
    let need_sums = width * 4;

    BLUR_SCRATCH.with(|cell| {
        let mut scratch = cell.borrow_mut();
        let BlurScratch {
            line,
            col_sums,
            v_copy,
            ..
        } = &mut *scratch;
        if line.len() < need_line {
            line.resize(need_line, 0);
        }
        if col_sums.len() < need_sums {
            col_sums.resize(need_sums, 0);
        }
        if v_copy.len() < total_bytes {
            v_copy.resize(total_bytes, 0);
        }
        for _pass in 0..3 {
            box_blur_horizontal(pixels, &mut line[..width * 4], width, height, r);
            box_blur_vertical(
                pixels,
                &mut v_copy[..total_bytes],
                &mut col_sums[..need_sums],
                width,
                height,
                r,
            );
        }
    });
    true
}

/// Performs a single-pass fused progressive Gaussian blur on an opaque `RGBA_8888`
/// capture strip (`width * cap_h * 4`) and writes premultiplied progressive output
/// into `dst` (`width * zone_h * 4`).
///
/// The blur intensity follows a concave-up ease-out `(1 - t)^1.85 * strength` across a
/// row-cropped multi-scale half-res Gaussian pyramid (`whisper 0.71px -> light 1.80px ->
/// med 2.81px -> heavy 4.89px` effective texels), never outputting unblurred `src` (so
/// `[1, 2, 1]/4` Nyquist suppression eliminates lower-zone text mosaic) and fading
/// `whisper` with $C^1$ smoothstep alpha down to `[0, 0, 0, 0]` at `y = zone_h - 1`.
pub fn progressive_top_blur_rgba(
    src: &[u8],
    width: usize,
    cap_h: usize,
    dst: &mut [u8],
    zone_h: usize,
    strength: f32,
) -> bool {
    if width < 4 || cap_h < 4 || zone_h < 2 || zone_h > cap_h {
        return false;
    }
    let src_bytes = match width.checked_mul(cap_h).and_then(|n| n.checked_mul(4)) {
        Some(n) => n,
        None => return false,
    };
    let dst_bytes = match width.checked_mul(zone_h).and_then(|n| n.checked_mul(4)) {
        Some(n) => n,
        None => return false,
    };
    if src.len() < src_bytes || dst.len() < dst_bytes {
        return false;
    }

    let s = if strength.is_finite() {
        strength.clamp(0.0, 1.0)
    } else {
        0.0
    };
    if s <= 0.0001 {
        dst[..dst_bytes].fill(0);
        return true;
    }

    let hw = (width / 2).max(2);
    let hh = (cap_h / 2).max(2);
    let max_line_bytes = width.max(cap_h) * 4;
    let half_stride = hw * 4;

    BLUR_SCRATCH.with(|cell| {
        let mut scratch = cell.borrow_mut();
        let BlurScratch {
            line,
            whisper,
            light,
            med,
            heavy,
            col_sums,
            v_copy,
            cached_row_key,
            row_b,
            y_whisper_end,
            y_t2_end,
            y_t3_end,
            y_t4_end,
            cached_xlut_key,
            x_lut,
            blend_row0,
            blend_row1,
        } = &mut *scratch;

        let row_key = (cap_h, zone_h, s.to_bits());
        if *cached_row_key != row_key || row_b.len() < zone_h {
            row_b.resize(zone_h, 0.0);
            let zone_denom = (zone_h - 1) as f32;
            let mut w_end = 0usize;
            let mut t2_end = 0usize;
            let mut t3_end = 0usize;
            let mut t4_end = 0usize;
            for (y, val) in row_b[..zone_h].iter_mut().enumerate() {
                let t = (y as f32) / zone_denom;
                let inv_t = (1.0 - t).clamp(0.0, 1.0);
                let curve = inv_t.powf(1.85);
                let b = (curve * s).clamp(0.0, 1.0);
                *val = b;
                if y + 1 < zone_h {
                    if b > 0.0001 {
                        w_end = y + 1;
                    }
                    if b > 0.24 {
                        t2_end = y + 1;
                    }
                    if b > 0.58 {
                        t3_end = y + 1;
                    }
                    if b > 0.80 {
                        t4_end = y + 1;
                    }
                }
            }
            *y_whisper_end = w_end;
            *y_t2_end = t2_end;
            *y_t3_end = t3_end;
            *y_t4_end = t4_end;
            *cached_row_key = row_key;
        }

        let hh4 = if *y_t4_end > 0 { ((*y_t4_end + 1) / 2 + 5).min(hh).max(2) } else { 0 };
        let hh3 = if *y_t3_end > 0 { ((*y_t3_end + 1) / 2 + 3).max(hh4).min(hh).max(2) } else { 0 };
        let hh2 = if *y_t2_end > 0 { ((*y_t2_end + 1) / 2 + 2).max(hh3).min(hh).max(2) } else { 0 };
        let tier1_h = ((*y_whisper_end + 1).max(hh2 * 2)).min(cap_h).max(2);
        let tier1_h_horiz = (tier1_h + 1).min(cap_h);

        let whisper_bytes = width * tier1_h * 4;
        let v_copy_need = (width * tier1_h_horiz * 4).max(hw * hh2 * 4);
        let light_bytes = hw * hh2 * 4;
        let med_bytes = hw * hh3 * 4;
        let heavy_bytes = hw * hh4 * 4;

        if line.len() < max_line_bytes {
            line.resize(max_line_bytes, 0);
        }
        if whisper.len() < whisper_bytes {
            whisper.resize(whisper_bytes, 0);
        }
        if v_copy.len() < v_copy_need {
            v_copy.resize(v_copy_need, 0);
        }
        if hh2 > 0 && light.len() < light_bytes {
            light.resize(light_bytes, 0);
        }
        if hh3 > 0 {
            if med.len() < med_bytes {
                med.resize(med_bytes, 0);
            }
            if col_sums.len() < hw * 3 {
                col_sums.resize(hw * 3, 0);
            }
            if blend_row0.len() < half_stride {
                blend_row0.resize(half_stride, 0);
            }
            if blend_row1.len() < half_stride {
                blend_row1.resize(half_stride, 0);
            }
        }
        if hh4 > 0 && heavy.len() < heavy_bytes {
            heavy.resize(heavy_bytes, 0);
        }

        if hh2 > 0 {
            let xlut_key = (width, hw);
            if *cached_xlut_key != xlut_key || x_lut.len() < width {
                x_lut.resize(width, (0, 0, 256, 0));
                let fx_scale = (hw as f32) / (width as f32);
                let hw_max_f = (hw - 1) as f32;
                for (x, slot) in x_lut[..width].iter_mut().enumerate() {
                    let fx = (((x as f32) + 0.5) * fx_scale - 0.5).clamp(0.0, hw_max_f);
                    let x0 = fx.floor() as usize;
                    let x1 = (x0 + 1).min(hw - 1);
                    let wx1 = ((fx - (x0 as f32)) * 256.0).round().clamp(0.0, 256.0) as u32;
                    let wx0 = 256 - wx1;
                    *slot = (x0 * 4, x1 * 4, wx0, wx1);
                }
                *cached_xlut_key = xlut_key;
            }
        }

        let src_slice = &src[..src_bytes];

        // Tier 1 (whisper): zero-copy fused [1,2,1]/4 binomial blur (sigma = 0.71 texels, H(pi) = 0).
        binomial_blur_rgb_from_src(
            src_slice,
            &mut v_copy[..],
            &mut whisper[..whisper_bytes],
            width,
            tier1_h,
            cap_h,
        );

        // Tier 2 (light): 2x downsample + 1x binomial pass (effective sigma ~ 1.80 full-res texels).
        if hh2 > 0 {
            let l_slice = &mut light[..light_bytes];
            downsample_2x_rgb(&whisper[..whisper_bytes], width, tier1_h, l_slice, hw, hh2);
            binomial_blur_rgb_pass(l_slice, &mut line[..half_stride], &mut v_copy[..light_bytes], hw, hh2);
        }

        // Tier 3 (med): r=1 box + 1x binomial pass on half-res (effective sigma ~ 2.81 full-res texels).
        if hh3 > 0 {
            let m_slice = &mut med[..med_bytes];
            m_slice.copy_from_slice(&light[..med_bytes]);
            box_blur_rgb_horizontal(m_slice, &mut line[..half_stride], hw, hh3, 1);
            box_blur_rgb_vertical(m_slice, &mut v_copy[..med_bytes], &mut col_sums[..hw * 3], hw, hh3, 1);
            binomial_blur_rgb_pass(m_slice, &mut line[..half_stride], &mut v_copy[..med_bytes], hw, hh3);
        }

        // Tier 4 (heavy): 2x r=2 box pass on cropped half-res top band (effective sigma ~ 4.89 full-res texels).
        if hh4 > 0 {
            let h_slice = &mut heavy[..heavy_bytes];
            h_slice.copy_from_slice(&med[..heavy_bytes]);
            for _ in 0..2 {
                box_blur_rgb_horizontal(h_slice, &mut line[..half_stride], hw, hh4, 2);
                box_blur_rgb_vertical(h_slice, &mut v_copy[..heavy_bytes], &mut col_sums[..hw * 3], hw, hh4, 2);
            }
        }

        // Continuous 4-tier progressive blend
        let row_stride = width * 4;

        for y in 0..zone_h {
            let dst_row = &mut dst[y * row_stride..(y + 1) * row_stride];
            let b = row_b[y];

            if b <= 0.0001 || y == zone_h - 1 {
                dst_row.fill(0);
                continue;
            }

            let row_off = y * row_stride;
            if b <= 0.24 {
                let u = (b / 0.24).clamp(0.0, 1.0);
                let smooth_a = u * u * (3.0 - 2.0 * u);
                let a = (smooth_a * 255.0).round().clamp(0.0, 255.0) as u32;
                let a_u8 = a as u8;
                let w_row = &whisper[row_off..row_off + row_stride];
                for x in 0..width {
                    let i = x * 4;
                    let r = ((((w_row[i] as u32) * a + 128) * 257) >> 16).min(a) as u8;
                    let g = ((((w_row[i + 1] as u32) * a + 128) * 257) >> 16).min(a) as u8;
                    let bl = ((((w_row[i + 2] as u32) * a + 128) * 257) >> 16).min(a) as u8;
                    dst_row[i] = r;
                    dst_row[i + 1] = g;
                    dst_row[i + 2] = bl;
                    dst_row[i + 3] = a_u8;
                }
            } else if b <= 0.58 {
                let x_table = &x_lut[..width];
                let w2 = (((b - 0.24) / 0.34) * 256.0).round().clamp(0.0, 256.0) as u32;
                let w1 = 256 - w2;
                let fy = (((y as f32) - 0.5) * 0.5).clamp(0.0, (hh2 - 1) as f32);
                let y0 = fy.floor() as usize;
                let y1 = (y0 + 1).min(hh2 - 1);
                let wy1 = ((fy - (y0 as f32)) * 256.0).round().clamp(0.0, 256.0) as u32;
                let wy0 = 256 - wy1;
                let l_row0 = &light[y0 * half_stride..(y0 + 1) * half_stride];
                let l_row1 = &light[y1 * half_stride..(y1 + 1) * half_stride];
                let r1 = &whisper[row_off..row_off + row_stride];
                for (x, &(i0, i1, wx0, wx1)) in x_table.iter().enumerate() {
                    let lr0 = ((l_row0[i0] as u32) * wx0 + (l_row0[i1] as u32) * wx1 + 128) >> 8;
                    let lr1 = ((l_row1[i0] as u32) * wx0 + (l_row1[i1] as u32) * wx1 + 128) >> 8;
                    let lr = (lr0 * wy0 + lr1 * wy1 + 128) >> 8;

                    let lg0 = ((l_row0[i0 + 1] as u32) * wx0 + (l_row0[i1 + 1] as u32) * wx1 + 128) >> 8;
                    let lg1 = ((l_row1[i0 + 1] as u32) * wx0 + (l_row1[i1 + 1] as u32) * wx1 + 128) >> 8;
                    let lg = (lg0 * wy0 + lg1 * wy1 + 128) >> 8;

                    let lb0 = ((l_row0[i0 + 2] as u32) * wx0 + (l_row0[i1 + 2] as u32) * wx1 + 128) >> 8;
                    let lb1 = ((l_row1[i0 + 2] as u32) * wx0 + (l_row1[i1 + 2] as u32) * wx1 + 128) >> 8;
                    let lb = (lb0 * wy0 + lb1 * wy1 + 128) >> 8;

                    let i = x * 4;
                    dst_row[i] = (((r1[i] as u32) * w1 + lr * w2 + 128) >> 8) as u8;
                    dst_row[i + 1] = (((r1[i + 1] as u32) * w1 + lg * w2 + 128) >> 8) as u8;
                    dst_row[i + 2] = (((r1[i + 2] as u32) * w1 + lb * w2 + 128) >> 8) as u8;
                    dst_row[i + 3] = 255;
                }
            } else if b <= 0.80 {
                let x_table = &x_lut[..width];
                let w3 = (((b - 0.58) / 0.22) * 256.0).round().clamp(0.0, 256.0) as u32;
                let w2 = 256 - w3;
                let fy = (((y as f32) - 0.5) * 0.5).clamp(0.0, (hh3 - 1) as f32);
                let y0 = fy.floor() as usize;
                let y1 = (y0 + 1).min(hh3 - 1);
                let wy1 = ((fy - (y0 as f32)) * 256.0).round().clamp(0.0, 256.0) as u32;
                let wy0 = 256 - wy1;
                let l0 = &light[y0 * half_stride..(y0 + 1) * half_stride];
                let m0 = &med[y0 * half_stride..(y0 + 1) * half_stride];
                let l1 = &light[y1 * half_stride..(y1 + 1) * half_stride];
                let m1 = &med[y1 * half_stride..(y1 + 1) * half_stride];
                let br0 = &mut blend_row0[..half_stride];
                let br1 = &mut blend_row1[..half_stride];
                for j in (0..half_stride).step_by(4) {
                    br0[j] = (((l0[j] as u32) * w2 + (m0[j] as u32) * w3 + 128) >> 8) as u8;
                    br0[j + 1] = (((l0[j + 1] as u32) * w2 + (m0[j + 1] as u32) * w3 + 128) >> 8) as u8;
                    br0[j + 2] = (((l0[j + 2] as u32) * w2 + (m0[j + 2] as u32) * w3 + 128) >> 8) as u8;
                    br1[j] = (((l1[j] as u32) * w2 + (m1[j] as u32) * w3 + 128) >> 8) as u8;
                    br1[j + 1] = (((l1[j + 1] as u32) * w2 + (m1[j + 1] as u32) * w3 + 128) >> 8) as u8;
                    br1[j + 2] = (((l1[j + 2] as u32) * w2 + (m1[j + 2] as u32) * w3 + 128) >> 8) as u8;
                }
                for (x, &(i0, i1, wx0, wx1)) in x_table.iter().enumerate() {
                    let r0 = ((br0[i0] as u32) * wx0 + (br0[i1] as u32) * wx1 + 128) >> 8;
                    let r1 = ((br1[i0] as u32) * wx0 + (br1[i1] as u32) * wx1 + 128) >> 8;
                    let g0 = ((br0[i0 + 1] as u32) * wx0 + (br0[i1 + 1] as u32) * wx1 + 128) >> 8;
                    let g1 = ((br1[i0 + 1] as u32) * wx0 + (br1[i1 + 1] as u32) * wx1 + 128) >> 8;
                    let b0 = ((br0[i0 + 2] as u32) * wx0 + (br0[i1 + 2] as u32) * wx1 + 128) >> 8;
                    let b1 = ((br1[i0 + 2] as u32) * wx0 + (br1[i1 + 2] as u32) * wx1 + 128) >> 8;
                    let i = x * 4;
                    dst_row[i] = ((r0 * wy0 + r1 * wy1 + 128) >> 8) as u8;
                    dst_row[i + 1] = ((g0 * wy0 + g1 * wy1 + 128) >> 8) as u8;
                    dst_row[i + 2] = ((b0 * wy0 + b1 * wy1 + 128) >> 8) as u8;
                    dst_row[i + 3] = 255;
                }
            } else {
                let x_table = &x_lut[..width];
                let w4 = (((b - 0.80) / 0.20) * 256.0).round().clamp(0.0, 256.0) as u32;
                let w3 = 256 - w4;
                let fy = (((y as f32) - 0.5) * 0.5).clamp(0.0, (hh4 - 1) as f32);
                let y0 = fy.floor() as usize;
                let y1 = (y0 + 1).min(hh4 - 1);
                let wy1 = ((fy - (y0 as f32)) * 256.0).round().clamp(0.0, 256.0) as u32;
                let wy0 = 256 - wy1;
                let m0 = &med[y0 * half_stride..(y0 + 1) * half_stride];
                let h0 = &heavy[y0 * half_stride..(y0 + 1) * half_stride];
                let m1 = &med[y1 * half_stride..(y1 + 1) * half_stride];
                let h1 = &heavy[y1 * half_stride..(y1 + 1) * half_stride];
                let br0 = &mut blend_row0[..half_stride];
                let br1 = &mut blend_row1[..half_stride];
                for j in (0..half_stride).step_by(4) {
                    br0[j] = (((m0[j] as u32) * w3 + (h0[j] as u32) * w4 + 128) >> 8) as u8;
                    br0[j + 1] = (((m0[j + 1] as u32) * w3 + (h0[j + 1] as u32) * w4 + 128) >> 8) as u8;
                    br0[j + 2] = (((m0[j + 2] as u32) * w3 + (h0[j + 2] as u32) * w4 + 128) >> 8) as u8;
                    br1[j] = (((m1[j] as u32) * w3 + (h1[j] as u32) * w4 + 128) >> 8) as u8;
                    br1[j + 1] = (((m1[j + 1] as u32) * w3 + (h1[j + 1] as u32) * w4 + 128) >> 8) as u8;
                    br1[j + 2] = (((m1[j + 2] as u32) * w3 + (h1[j + 2] as u32) * w4 + 128) >> 8) as u8;
                }
                for (x, &(i0, i1, wx0, wx1)) in x_table.iter().enumerate() {
                    let r0 = ((br0[i0] as u32) * wx0 + (br0[i1] as u32) * wx1 + 128) >> 8;
                    let r1 = ((br1[i0] as u32) * wx0 + (br1[i1] as u32) * wx1 + 128) >> 8;
                    let g0 = ((br0[i0 + 1] as u32) * wx0 + (br0[i1 + 1] as u32) * wx1 + 128) >> 8;
                    let g1 = ((br1[i0 + 1] as u32) * wx0 + (br1[i1 + 1] as u32) * wx1 + 128) >> 8;
                    let b0 = ((br0[i0 + 2] as u32) * wx0 + (br0[i1 + 2] as u32) * wx1 + 128) >> 8;
                    let b1 = ((br1[i0 + 2] as u32) * wx0 + (br1[i1 + 2] as u32) * wx1 + 128) >> 8;
                    let i = x * 4;
                    dst_row[i] = ((r0 * wy0 + r1 * wy1 + 128) >> 8) as u8;
                    dst_row[i + 1] = ((g0 * wy0 + g1 * wy1 + 128) >> 8) as u8;
                    dst_row[i + 2] = ((b0 * wy0 + b1 * wy1 + 128) >> 8) as u8;
                    dst_row[i + 3] = 255;
                }
            }
        }
    });

    true
}

/// Zero-copy 1-pass `[1, 2, 1] / 4` Gaussian binomial blur reading `src` (`width * src_h * 4`)
/// and writing `width * out_h * 4` RGB (alpha forced to `255`) into `dst`.
fn binomial_blur_rgb_from_src(
    src: &[u8],
    tmp_v: &mut [u8],
    dst: &mut [u8],
    width: usize,
    out_h: usize,
    src_h: usize,
) {
    let stride = width * 4;
    let h_horiz = (out_h + 1).min(src_h);

    for y in 0..h_horiz {
        let row_off = y * stride;
        let row = &src[row_off..row_off + stride];
        let out_row = &mut tmp_v[row_off..row_off + stride];
        for x in 0..width {
            let xm = if x == 0 { 1.min(width - 1) } else { x - 1 } * 4;
            let x0 = x * 4;
            let xp = if x + 1 < width { x + 1 } else { x.saturating_sub(1) } * 4;
            out_row[x0] = ((row[xm] as u32 + ((row[x0] as u32) << 1) + row[xp] as u32 + 2) >> 2) as u8;
            out_row[x0 + 1] = ((row[xm + 1] as u32 + ((row[x0 + 1] as u32) << 1) + row[xp + 1] as u32 + 2) >> 2) as u8;
            out_row[x0 + 2] = ((row[xm + 2] as u32 + ((row[x0 + 2] as u32) << 1) + row[xp + 2] as u32 + 2) >> 2) as u8;
            out_row[x0 + 3] = 255;
        }
    }

    for y in 0..out_h {
        let rm = y.saturating_sub(1) * stride;
        let r0 = y * stride;
        let rp = (y + 1).min(h_horiz - 1) * stride;
        let dst_row = &mut dst[r0..r0 + stride];
        for x in 0..width {
            let p = x * 4;
            dst_row[p] = ((tmp_v[rm + p] as u32 + ((tmp_v[r0 + p] as u32) << 1) + tmp_v[rp + p] as u32 + 2) >> 2) as u8;
            dst_row[p + 1] = ((tmp_v[rm + p + 1] as u32 + ((tmp_v[r0 + p + 1] as u32) << 1) + tmp_v[rp + p + 1] as u32 + 2) >> 2) as u8;
            dst_row[p + 2] = ((tmp_v[rm + p + 2] as u32 + ((tmp_v[r0 + p + 2] as u32) << 1) + tmp_v[rp + p + 2] as u32 + 2) >> 2) as u8;
            dst_row[p + 3] = 255;
        }
    }
}

/// Separable 1-pass `[1, 2, 1] / 4` Gaussian binomial blur over RGB channels (alpha forced to `255`).
fn binomial_blur_rgb_pass(
    pixels: &mut [u8],
    tmp_row: &mut [u8],
    v_copy: &mut [u8],
    width: usize,
    height: usize,
) {
    let stride = width * 4;
    let total = height * stride;

    for y in 0..height {
        let row_off = y * stride;
        let row = &pixels[row_off..row_off + stride];
        for x in 0..width {
            let xm = if x == 0 { 1.min(width - 1) } else { x - 1 } * 4;
            let x0 = x * 4;
            let xp = if x + 1 < width { x + 1 } else { x.saturating_sub(1) } * 4;
            tmp_row[x0] = ((row[xm] as u32 + ((row[x0] as u32) << 1) + row[xp] as u32 + 2) >> 2) as u8;
            tmp_row[x0 + 1] = ((row[xm + 1] as u32 + ((row[x0 + 1] as u32) << 1) + row[xp + 1] as u32 + 2) >> 2) as u8;
            tmp_row[x0 + 2] = ((row[xm + 2] as u32 + ((row[x0 + 2] as u32) << 1) + row[xp + 2] as u32 + 2) >> 2) as u8;
            tmp_row[x0 + 3] = 255;
        }
        pixels[row_off..row_off + stride].copy_from_slice(&tmp_row[..stride]);
    }

    v_copy[..total].copy_from_slice(&pixels[..total]);
    for y in 0..height {
        let rm = y.saturating_sub(1) * stride;
        let r0 = y * stride;
        let rp = (y + 1).min(height - 1) * stride;
        let dst_row = &mut pixels[r0..r0 + stride];
        for x in 0..width {
            let p = x * 4;
            dst_row[p] = ((v_copy[rm + p] as u32 + ((v_copy[r0 + p] as u32) << 1) + v_copy[rp + p] as u32 + 2) >> 2) as u8;
            dst_row[p + 1] = ((v_copy[rm + p + 1] as u32 + ((v_copy[r0 + p + 1] as u32) << 1) + v_copy[rp + p + 1] as u32 + 2) >> 2) as u8;
            dst_row[p + 2] = ((v_copy[rm + p + 2] as u32 + ((v_copy[r0 + p + 2] as u32) << 1) + v_copy[rp + p + 2] as u32 + 2) >> 2) as u8;
            dst_row[p + 3] = 255;
        }
    }
}

fn downsample_2x_rgb(
    src: &[u8],
    src_w: usize,
    src_h: usize,
    dst: &mut [u8],
    dst_w: usize,
    dst_h: usize,
) {
    let src_stride = src_w * 4;
    let dst_stride = dst_w * 4;
    for dy in 0..dst_h {
        let sy0 = (dy * 2).min(src_h - 1);
        let sy1 = (sy0 + 1).min(src_h - 1);
        let r0 = &src[sy0 * src_stride..sy0 * src_stride + src_stride];
        let r1 = &src[sy1 * src_stride..sy1 * src_stride + src_stride];
        let out = &mut dst[dy * dst_stride..dy * dst_stride + dst_stride];
        for dx in 0..dst_w {
            let sx0 = (dx * 2).min(src_w - 1) * 4;
            let sx1 = ((dx * 2 + 1).min(src_w - 1)) * 4;
            let di = dx * 4;
            out[di] = ((r0[sx0] as u32 + r0[sx1] as u32 + r1[sx0] as u32 + r1[sx1] as u32 + 2) >> 2) as u8;
            out[di + 1] = ((r0[sx0 + 1] as u32 + r0[sx1 + 1] as u32 + r1[sx0 + 1] as u32 + r1[sx1 + 1] as u32 + 2) >> 2) as u8;
            out[di + 2] = ((r0[sx0 + 2] as u32 + r0[sx1 + 2] as u32 + r1[sx0 + 2] as u32 + r1[sx1 + 2] as u32 + 2) >> 2) as u8;
            out[di + 3] = 255;
        }
    }
}

fn box_blur_horizontal(pixels: &mut [u8], tmp: &mut [u8], width: usize, height: usize, radius: usize) {
    let win = (radius * 2 + 1) as u32;
    let inv = box_reciprocal(win);
    let wm1 = (width - 1) as isize;
    let r_isize = radius as isize;
    let row_bytes = width * 4;
    let split_edges = width > radius * 2 + 2;
    let mid_end = if split_edges { width - radius - 1 } else { 0 };

    for y in 0..height {
        let row_off = y * row_bytes;
        let row = &pixels[row_off..row_off + row_bytes];

        let mut sr: u32 = 0;
        let mut sg: u32 = 0;
        let mut sb: u32 = 0;
        let mut sa: u32 = 0;

        for dx in -r_isize..=r_isize {
            let sx = dx.clamp(0, wm1) as usize * 4;
            sr += row[sx] as u32;
            sg += row[sx + 1] as u32;
            sb += row[sx + 2] as u32;
            sa += row[sx + 3] as u32;
        }

        if split_edges {
            for x in 0..radius {
                let dst = x * 4;
                tmp[dst] = fast_div_win(sr, inv);
                tmp[dst + 1] = fast_div_win(sg, inv);
                tmp[dst + 2] = fast_div_win(sb, inv);
                tmp[dst + 3] = fast_div_win(sa, inv);

                let in_x = (x + radius + 1) * 4;
                sr = sr + row[in_x] as u32 - row[0] as u32;
                sg = sg + row[in_x + 1] as u32 - row[1] as u32;
                sb = sb + row[in_x + 2] as u32 - row[2] as u32;
                sa = sa + row[in_x + 3] as u32 - row[3] as u32;
            }
            for x in radius..mid_end {
                let dst = x * 4;
                tmp[dst] = fast_div_win(sr, inv);
                tmp[dst + 1] = fast_div_win(sg, inv);
                tmp[dst + 2] = fast_div_win(sb, inv);
                tmp[dst + 3] = fast_div_win(sa, inv);

                let out_x = (x - radius) * 4;
                let in_x = (x + radius + 1) * 4;
                sr = sr + row[in_x] as u32 - row[out_x] as u32;
                sg = sg + row[in_x + 1] as u32 - row[out_x + 1] as u32;
                sb = sb + row[in_x + 2] as u32 - row[out_x + 2] as u32;
                sa = sa + row[in_x + 3] as u32 - row[out_x + 3] as u32;
            }
            for x in mid_end..width {
                let dst = x * 4;
                tmp[dst] = fast_div_win(sr, inv);
                tmp[dst + 1] = fast_div_win(sg, inv);
                tmp[dst + 2] = fast_div_win(sb, inv);
                tmp[dst + 3] = fast_div_win(sa, inv);

                let out_x = (x - radius) * 4;
                let in_x = ((x as isize) + r_isize + 1).clamp(0, wm1) as usize * 4;
                sr = sr + row[in_x] as u32 - row[out_x] as u32;
                sg = sg + row[in_x + 1] as u32 - row[out_x + 1] as u32;
                sb = sb + row[in_x + 2] as u32 - row[out_x + 2] as u32;
                sa = sa + row[in_x + 3] as u32 - row[out_x + 3] as u32;
            }
        } else {
            for x in 0..width {
                let dst = x * 4;
                tmp[dst] = fast_div_win(sr, inv);
                tmp[dst + 1] = fast_div_win(sg, inv);
                tmp[dst + 2] = fast_div_win(sb, inv);
                tmp[dst + 3] = fast_div_win(sa, inv);

                let out_x = ((x as isize) - r_isize).clamp(0, wm1) as usize * 4;
                let in_x = ((x as isize) + r_isize + 1).clamp(0, wm1) as usize * 4;
                sr = sr + row[in_x] as u32 - row[out_x] as u32;
                sg = sg + row[in_x + 1] as u32 - row[out_x + 1] as u32;
                sb = sb + row[in_x + 2] as u32 - row[out_x + 2] as u32;
                sa = sa + row[in_x + 3] as u32 - row[out_x + 3] as u32;
            }
        }

        pixels[row_off..row_off + row_bytes].copy_from_slice(tmp);
    }
}

fn box_blur_vertical(
    pixels: &mut [u8],
    src_copy: &mut [u8],
    col_sums: &mut [u32],
    width: usize,
    height: usize,
    radius: usize,
) {
    let win = (radius * 2 + 1) as u32;
    let inv = box_reciprocal(win);
    let hm1 = (height - 1) as isize;
    let r_isize = radius as isize;
    let stride = width * 4;
    let total = height * stride;
    src_copy[..total].copy_from_slice(&pixels[..total]);
    col_sums[..stride].fill(0);

    for dy in -r_isize..=r_isize {
        let sy = dy.clamp(0, hm1) as usize * stride;
        let row = &src_copy[sy..sy + stride];
        for (sum, &px) in col_sums[..stride].iter_mut().zip(row.iter()) {
            *sum += px as u32;
        }
    }

    for y in 0..height {
        let dst_row = &mut pixels[y * stride..(y + 1) * stride];
        for (d, &sum) in dst_row.iter_mut().zip(col_sums[..stride].iter()) {
            *d = fast_div_win(sum, inv);
        }
        let out_y = ((y as isize) - r_isize).clamp(0, hm1) as usize * stride;
        let in_y = ((y as isize) + r_isize + 1).clamp(0, hm1) as usize * stride;
        let out_row = &src_copy[out_y..out_y + stride];
        let in_row = &src_copy[in_y..in_y + stride];
        for i in 0..stride {
            col_sums[i] = col_sums[i] + in_row[i] as u32 - out_row[i] as u32;
        }
    }
}

fn box_blur_rgb_horizontal(pixels: &mut [u8], tmp: &mut [u8], width: usize, height: usize, radius: usize) {
    let win = (radius * 2 + 1) as u32;
    let inv = box_reciprocal(win);
    let wm1 = (width - 1) as isize;
    let r_isize = radius as isize;
    let row_bytes = width * 4;
    let split_edges = width > radius * 2 + 2;
    let mid_end = if split_edges { width - radius - 1 } else { 0 };

    for y in 0..height {
        let row_off = y * row_bytes;
        let row = &pixels[row_off..row_off + row_bytes];

        let mut sr: u32 = 0;
        let mut sg: u32 = 0;
        let mut sb: u32 = 0;

        for dx in -r_isize..=r_isize {
            let sx = dx.clamp(0, wm1) as usize * 4;
            sr += row[sx] as u32;
            sg += row[sx + 1] as u32;
            sb += row[sx + 2] as u32;
        }

        if split_edges {
            for x in 0..radius {
                let dst = x * 4;
                tmp[dst] = fast_div_win(sr, inv);
                tmp[dst + 1] = fast_div_win(sg, inv);
                tmp[dst + 2] = fast_div_win(sb, inv);
                tmp[dst + 3] = 255;

                let in_x = (x + radius + 1) * 4;
                sr = sr + row[in_x] as u32 - row[0] as u32;
                sg = sg + row[in_x + 1] as u32 - row[1] as u32;
                sb = sb + row[in_x + 2] as u32 - row[2] as u32;
            }
            for x in radius..mid_end {
                let dst = x * 4;
                tmp[dst] = fast_div_win(sr, inv);
                tmp[dst + 1] = fast_div_win(sg, inv);
                tmp[dst + 2] = fast_div_win(sb, inv);
                tmp[dst + 3] = 255;

                let out_x = (x - radius) * 4;
                let in_x = (x + radius + 1) * 4;
                sr = sr + row[in_x] as u32 - row[out_x] as u32;
                sg = sg + row[in_x + 1] as u32 - row[out_x + 1] as u32;
                sb = sb + row[in_x + 2] as u32 - row[out_x + 2] as u32;
            }
            for x in mid_end..width {
                let dst = x * 4;
                tmp[dst] = fast_div_win(sr, inv);
                tmp[dst + 1] = fast_div_win(sg, inv);
                tmp[dst + 2] = fast_div_win(sb, inv);
                tmp[dst + 3] = 255;

                let out_x = (x - radius) * 4;
                let in_x = ((x as isize) + r_isize + 1).clamp(0, wm1) as usize * 4;
                sr = sr + row[in_x] as u32 - row[out_x] as u32;
                sg = sg + row[in_x + 1] as u32 - row[out_x + 1] as u32;
                sb = sb + row[in_x + 2] as u32 - row[out_x + 2] as u32;
            }
        } else {
            for x in 0..width {
                let dst = x * 4;
                tmp[dst] = fast_div_win(sr, inv);
                tmp[dst + 1] = fast_div_win(sg, inv);
                tmp[dst + 2] = fast_div_win(sb, inv);
                tmp[dst + 3] = 255;

                let out_x = ((x as isize) - r_isize).clamp(0, wm1) as usize * 4;
                let in_x = ((x as isize) + r_isize + 1).clamp(0, wm1) as usize * 4;
                sr = sr + row[in_x] as u32 - row[out_x] as u32;
                sg = sg + row[in_x + 1] as u32 - row[out_x + 1] as u32;
                sb = sb + row[in_x + 2] as u32 - row[out_x + 2] as u32;
            }
        }

        pixels[row_off..row_off + row_bytes].copy_from_slice(tmp);
    }
}

fn box_blur_rgb_vertical(
    pixels: &mut [u8],
    src_copy: &mut [u8],
    col_sums: &mut [u32],
    width: usize,
    height: usize,
    radius: usize,
) {
    let win = (radius * 2 + 1) as u32;
    let inv = box_reciprocal(win);
    let hm1 = (height - 1) as isize;
    let r_isize = radius as isize;
    let stride = width * 4;
    let total = height * stride;
    src_copy[..total].copy_from_slice(&pixels[..total]);
    let sums = &mut col_sums[..width * 3];
    sums.fill(0);

    for dy in -r_isize..=r_isize {
        let sy = dy.clamp(0, hm1) as usize * stride;
        let row = &src_copy[sy..sy + stride];
        for x in 0..width {
            let p = x * 4;
            let s = x * 3;
            sums[s] += row[p] as u32;
            sums[s + 1] += row[p + 1] as u32;
            sums[s + 2] += row[p + 2] as u32;
        }
    }

    for y in 0..height {
        let dst_row = &mut pixels[y * stride..(y + 1) * stride];
        let out_y = ((y as isize) - r_isize).clamp(0, hm1) as usize * stride;
        let in_y = ((y as isize) + r_isize + 1).clamp(0, hm1) as usize * stride;
        let out_row = &src_copy[out_y..out_y + stride];
        let in_row = &src_copy[in_y..in_y + stride];
        for x in 0..width {
            let p = x * 4;
            let s = x * 3;
            dst_row[p] = fast_div_win(sums[s], inv);
            dst_row[p + 1] = fast_div_win(sums[s + 1], inv);
            dst_row[p + 2] = fast_div_win(sums[s + 2], inv);
            sums[s] = sums[s] + in_row[p] as u32 - out_row[p] as u32;
            sums[s + 1] = sums[s + 1] + in_row[p + 1] as u32 - out_row[p + 1] as u32;
            sums[s + 2] = sums[s + 2] + in_row[p + 2] as u32 - out_row[p + 2] as u32;
        }
    }
}

/// Normalizes a Bilibili image URL to HTTPS and appends an exact WebP
/// thumbnail suffix (`@Ww_Hh_1c.webp`) when hosted on `hdslb.com`/`biliimg.com`
/// so list scrolling avoids fetching/decoding full 1080p covers.
pub fn format_thumb_url(raw_url: &str, width_px: u32, height_px: u32) -> String {
    let trimmed = raw_url.trim();
    if trimmed.is_empty() {
        return String::new();
    }
    let https = if trimmed.starts_with("//") {
        format!("https:{}", trimmed)
    } else if let Some(rest) = trimmed.strip_prefix("http://") {
        format!("https://{}", rest)
    } else {
        trimmed.to_string()
    };

    if width_px == 0 {
        return https;
    }

    let (base, query) = https.split_once('?').unwrap_or((&https, ""));
    let host_and_path = base.strip_prefix("https://").unwrap_or(base);
    let (host, path) = host_and_path.split_once('/').unwrap_or((host_and_path, ""));
    let host_lower = host.to_ascii_lowercase();
    let is_bili_img = host_lower.contains("hdslb.com") || host_lower.contains("biliimg.com");
    if !is_bili_img || path.is_empty() || base.contains('@') {
        return https;
    }

    let path_lower = path.to_ascii_lowercase();
    if path_lower.ends_with(".gif") || path_lower.ends_with(".svg") {
        return https;
    }

    if height_px == 0 {
        let w = width_px.clamp(64, 1600);
        return if query.is_empty() {
            format!("{}@{}w.webp", base, w)
        } else {
            format!("{}@{}w.webp?{}", base, w, query)
        };
    }

    let w = width_px.clamp(64, 1280);
    let h = height_px.clamp(64, 1280);
    if query.is_empty() {
        format!("{}@{}w_{}h_1c.webp", base, w, h)
    } else {
        format!("{}@{}w_{}h_1c.webp?{}", base, w, h, query)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn uniform_buffer_stays_unchanged_after_blur() {
        let mut buf = vec![120u8; 32 * 24 * 4];
        assert!(blur_rgba_in_place(&mut buf, 32, 24, 6));
        assert!(buf.iter().all(|&b| b == 120));
    }

    #[test]
    fn impulse_spreads_smoothly_preserving_alpha() {
        let w = 16;
        let h = 16;
        let mut buf = vec![0u8; w * h * 4];
        for px in buf.chunks_exact_mut(4) {
            px[3] = 255;
        }
        let center = (8 * w + 8) * 4;
        buf[center] = 255;
        buf[center + 1] = 255;
        buf[center + 2] = 255;

        assert!(blur_rgba_in_place(&mut buf, w, h, 3));
        assert!(buf[center] < 200);
        assert!(buf[(8 * w + 9) * 4] > 0);
        assert!(buf.chunks_exact(4).all(|px| px[3] == 255));
    }

    #[test]
    fn builds_bili_webp_thumbnail_url_safely() {
        assert_eq!(
            format_thumb_url("http://i0.hdslb.com/bfs/archive/abc.jpg", 440, 248),
            "https://i0.hdslb.com/bfs/archive/abc.jpg@440w_248h_1c.webp"
        );
        assert_eq!(
            format_thumb_url("http://i0.hdslb.com/bfs/new_dyn/pic.png", 1280, 0),
            "https://i0.hdslb.com/bfs/new_dyn/pic.png@1280w.webp"
        );
        assert_eq!(
            format_thumb_url("https://i0.hdslb.com/bfs/archive/abc.jpg@100w.webp", 440, 248),
            "https://i0.hdslb.com/bfs/archive/abc.jpg@100w.webp"
        );
        assert_eq!(
            format_thumb_url("https://i0.hdslb.com/bfs/emote/anim.gif", 100, 100),
            "https://i0.hdslb.com/bfs/emote/anim.gif"
        );
        assert_eq!(
            format_thumb_url("https://i0.hdslb.com/bfs/new_dyn/pic.webp", 164, 164),
            "https://i0.hdslb.com/bfs/new_dyn/pic.webp@164w_164h_1c.webp"
        );
        assert_eq!(
            format_thumb_url("https://i0.hdslb.com/bfs/new_dyn/pic.webp@100w.webp", 164, 164),
            "https://i0.hdslb.com/bfs/new_dyn/pic.webp@100w.webp"
        );
        assert_eq!(
            format_thumb_url("https://i0.hdslb.com/bfs/new_dyn/anim.gif", 164, 164),
            "https://i0.hdslb.com/bfs/new_dyn/anim.gif"
        );
        assert_eq!(
            format_thumb_url("https://example.com/pic.jpg", 400, 300),
            "https://example.com/pic.jpg"
        );
    }

    #[test]
    fn fixed_point_blur_preserves_every_uniform_value() {
        for &val in &[0u8, 1, 63, 120, 128, 254, 255] {
            for &rad in &[1usize, 2, 3, 6, 12, 64] {
                let mut buf = vec![val; 32 * 16 * 4];
                assert!(blur_rgba_in_place(&mut buf, 32, 16, rad));
                assert!(
                    buf.iter().all(|&b| b == val),
                    "val={} rad={} drifted",
                    val,
                    rad
                );
            }
        }
    }

    #[test]
    fn progressive_top_blur_uniform_preserves_color_and_zero_bottom_seam() {
        let w = 64usize;
        let cap_h = 36usize;
        let zone_h = 26usize;
        let mut src = vec![0u8; w * cap_h * 4];
        for px in src.chunks_exact_mut(4) {
            px[0] = 42;
            px[1] = 135;
            px[2] = 210;
            px[3] = 255;
        }
        let mut dst = vec![99u8; w * zone_h * 4];
        assert!(progressive_top_blur_rgba(&src, w, cap_h, &mut dst, zone_h, 1.0));

        // Top row is opaque and retains exact uniform RGB
        for x in 0..w {
            let i = x * 4;
            assert_eq!(&dst[i..i + 4], &[42, 135, 210, 255]);
        }

        // Bottom row is strictly [0, 0, 0, 0] for zero GPU upscale seam
        let bot_off = (zone_h - 1) * w * 4;
        assert!(dst[bot_off..bot_off + w * 4].iter().all(|&b| b == 0));

        // Every pixel is validly premultiplied (rgb <= a)
        for px in dst.chunks_exact(4) {
            assert!(px[0] <= px[3]);
            assert!(px[1] <= px[3]);
            assert!(px[2] <= px[3]);
        }
    }

    #[test]
    fn progressive_top_blur_monotonic_defocus_and_edge_cases() {
        let w = 64usize;
        let cap_h = 36usize;
        let zone_h = 26usize;
        let mut src = vec![0u8; w * cap_h * 4];
        for y in 0..cap_h {
            for x in 0..w {
                let c = if (x / 6) & 1 == 0 { 240 } else { 20 };
                let i = (y * w + x) * 4;
                src[i] = c;
                src[i + 1] = c;
                src[i + 2] = c;
                src[i + 3] = 255;
            }
        }
        let mut dst = vec![0u8; w * zone_h * 4];
        assert!(progressive_top_blur_rgba(&src, w, cap_h, &mut dst, zone_h, 1.0));

        let row_range = |row: usize| -> u8 {
            let off = row * w * 4;
            let mut min_v = 255u8;
            let mut max_v = 0u8;
            for x in 4..(w - 4) {
                let v = dst[off + x * 4];
                min_v = min_v.min(v);
                max_v = max_v.max(v);
            }
            max_v - min_v
        };

        // Top heavy row should smooth 6px stripes more than middle row, and middle more than lower opaque row
        let range_top = row_range(0);
        let range_mid = row_range(7);
        let range_lower = row_range(12);
        assert!(
            range_top < range_mid && range_mid < range_lower,
            "expected progressive reduction: top={} mid={} lower={}",
            range_top,
            range_mid,
            range_lower
        );

        // Zero strength zeroes out dst cleanly
        assert!(progressive_top_blur_rgba(&src, w, cap_h, &mut dst, zone_h, 0.0));
        assert!(dst.iter().all(|&b| b == 0));

        // Invalid dimensions return false
        assert!(!progressive_top_blur_rgba(&src, 2, cap_h, &mut dst, 2, 1.0));
        assert!(!progressive_top_blur_rgba(&src, w, 4, &mut dst, 5, 1.0));
        assert!(!progressive_top_blur_rgba(&src, w, cap_h, &mut dst, 1, 1.0));
    }

    #[test]
    fn row_major_vertical_and_lut_repeat_calls_are_deterministic() {
        let w = 180usize;
        let cap_h = 52usize;
        let zone_h = 38usize;
        let mut src = vec![0u8; w * cap_h * 4];
        for y in 0..cap_h {
            for x in 0..w {
                let i = (y * w + x) * 4;
                src[i] = ((x * 7 + y * 13) & 0xff) as u8;
                src[i + 1] = ((x * 11 + y * 3) & 0xff) as u8;
                src[i + 2] = ((x * 5 + y * 17) & 0xff) as u8;
                src[i + 3] = 255;
            }
        }
        let mut dst_a = vec![0u8; w * zone_h * 4];
        let mut dst_b = vec![0u8; w * zone_h * 4];
        assert!(progressive_top_blur_rgba(&src, w, cap_h, &mut dst_a, zone_h, 0.96));
        assert!(progressive_top_blur_rgba(&src, w, cap_h, &mut dst_b, zone_h, 0.96));
        assert_eq!(dst_a, dst_b);

        let mut blur_a = src.clone();
        let mut blur_b = src;
        assert!(blur_rgba_in_place(&mut blur_a, w, cap_h, 6));
        assert!(blur_rgba_in_place(&mut blur_b, w, cap_h, 6));
        assert_eq!(blur_a, blur_b);
    }

    #[test]
    fn binomial_and_gentle_strength_preserve_uniform_and_smooth_tail() {
        let w = 48usize;
        let cap_h = 40usize;
        let zone_h = 34usize;

        for &val in &[0u8, 17, 128, 255] {
            let mut buf = vec![val; w * cap_h * 4];
            let mut tmp_row = vec![0u8; w * 4];
            let mut v_copy = vec![0u8; w * cap_h * 4];
            binomial_blur_rgb_pass(&mut buf, &mut tmp_row, &mut v_copy, w, cap_h);
            for px in buf.chunks_exact(4) {
                assert_eq!(&px[..3], &[val, val, val]);
                assert_eq!(px[3], 255);
            }

            let mut src = vec![0u8; w * cap_h * 4];
            for px in src.chunks_exact_mut(4) {
                px[0] = val;
                px[1] = val;
                px[2] = val;
                px[3] = 255;
            }
            let mut dst = vec![77u8; w * zone_h * 4];
            assert!(progressive_top_blur_rgba(&src, w, cap_h, &mut dst, zone_h, 0.54));
            assert_eq!(&dst[..4], &[val, val, val, 255]);
            for px in dst.chunks_exact(4) {
                assert!(px[0] <= px[3] && px[1] <= px[3] && px[2] <= px[3]);
            }
            let bot = (zone_h - 1) * w * 4;
            assert!(dst[bot..bot + w * 4].iter().all(|&b| b == 0));
        }

        // At gentle app strength 0.54, stripes soften at top and alpha decays monotonically to 0.
        let mut stripes = vec![0u8; w * cap_h * 4];
        for y in 0..cap_h {
            for x in 0..w {
                let c = if (x / 5) & 1 == 0 { 235 } else { 25 };
                let i = (y * w + x) * 4;
                stripes[i] = c;
                stripes[i + 1] = c;
                stripes[i + 2] = c;
                stripes[i + 3] = 255;
            }
        }
        let mut out = vec![0u8; w * zone_h * 4];
        assert!(progressive_top_blur_rgba(&stripes, w, cap_h, &mut out, zone_h, 0.54));
        let top_diff = out[2 * 4] as i32 - out[7 * 4] as i32;
        assert!(top_diff.abs() < 210, "expected gentle softening at y=0, diff={}", top_diff);
        let mut prev_alpha = out[3];
        assert_eq!(prev_alpha, 255);
        for y in 1..zone_h {
            let a = out[y * w * 4 + 3];
            assert!(a <= prev_alpha, "alpha must decay monotonically: row {} {} > {}", y, a, prev_alpha);
            prev_alpha = a;
        }
        assert_eq!(prev_alpha, 0);

        // Nyquist checkerboard (1-texel 240/20/240/20 mosaic) must collapse to 0 contrast in lower rows!
        let mut nyquist = vec![0u8; w * cap_h * 4];
        for y in 0..cap_h {
            for x in 0..w {
                let c = if ((x + y) & 1) == 0 { 240 } else { 20 };
                let i = (y * w + x) * 4;
                nyquist[i] = c;
                nyquist[i + 1] = c;
                nyquist[i + 2] = c;
                nyquist[i + 3] = 255;
            }
        }
        let mut nyq_out = vec![0u8; w * zone_h * 4];
        assert!(progressive_top_blur_rgba(&nyquist, w, cap_h, &mut nyq_out, zone_h, 0.54));
        for y in 0..zone_h {
            let off = y * w * 4;
            let mut min_v = 255u8;
            let mut max_v = 0u8;
            for x in 4..(w - 4) {
                let v = nyq_out[off + x * 4];
                min_v = min_v.min(v);
                max_v = max_v.max(v);
            }
            assert_eq!(
                max_v - min_v,
                0,
                "expected 0 Nyquist mosaic contrast on row {} (min={}, max={})",
                y,
                min_v,
                max_v
            );
        }
    }
}
