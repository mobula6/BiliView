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
    light: Vec<u8>,
    med: Vec<u8>,
    heavy: Vec<u8>,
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

    BLUR_SCRATCH.with(|cell| {
        let mut scratch = cell.borrow_mut();
        if scratch.line.len() < need_line {
            scratch.line.resize(need_line, 0);
        }
        let line = &mut scratch.line[..need_line];
        for _pass in 0..3 {
            box_blur_horizontal(pixels, &mut line[..width * 4], width, height, r);
            box_blur_vertical(pixels, &mut line[..height * 4], width, height, r);
        }
    });
    true
}

/// Performs a single-pass fused progressive Gaussian blur on an opaque `RGBA_8888`
/// capture strip (`width * cap_h * 4`) and writes premultiplied progressive output
/// into `dst` (`width * zone_h * 4`).
///
/// The blur radius decreases nonlinearly from heavy (~14dp) at `y = 0` through
/// medium (~5dp) and light (~2.2dp) down to `[0, 0, 0, 0]` at `y = zone_h - 1`.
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
    let heavy_bytes = hw * hh * 4;
    let max_line_bytes = width.max(cap_h) * 4;

    BLUR_SCRATCH.with(|cell| {
        let mut scratch = cell.borrow_mut();
        let BlurScratch {
            line,
            light,
            med,
            heavy,
        } = &mut *scratch;

        if line.len() < max_line_bytes {
            line.resize(max_line_bytes, 0);
        }
        if light.len() < src_bytes {
            light.resize(src_bytes, 0);
        }
        if med.len() < src_bytes {
            med.resize(src_bytes, 0);
        }
        if heavy.len() < heavy_bytes {
            heavy.resize(heavy_bytes, 0);
        }

        let light_slice = &mut light[..src_bytes];
        let med_slice = &mut med[..src_bytes];
        let heavy_slice = &mut heavy[..heavy_bytes];

        // Tier 1: light (~2.2dp) = 1-pass RGB blur with radius 1
        light_slice.copy_from_slice(&src[..src_bytes]);
        box_blur_rgb_horizontal(light_slice, &mut line[..width * 4], width, cap_h, 1);
        box_blur_rgb_vertical(light_slice, &mut line[..cap_h * 4], width, cap_h, 1);

        // Tier 2: medium (~5.0dp) = 2-pass RGB blur with radius 2 on top of light
        med_slice.copy_from_slice(light_slice);
        for _ in 0..2 {
            box_blur_rgb_horizontal(med_slice, &mut line[..width * 4], width, cap_h, 2);
            box_blur_rgb_vertical(med_slice, &mut line[..cap_h * 4], width, cap_h, 2);
        }

        // Tier 3: heavy (~14dp) = 2x downsample med + 2-pass RGB blur with radius 3
        downsample_2x_rgb(med_slice, width, cap_h, heavy_slice, hw, hh);
        for _ in 0..2 {
            box_blur_rgb_horizontal(heavy_slice, &mut line[..hw * 4], hw, hh, 3);
            box_blur_rgb_vertical(heavy_slice, &mut line[..hh * 4], hw, hh, 3);
        }

        // Progressive row-by-row blend with C^2 smootherstep curve
        let row_stride = width * 4;
        let heavy_stride = hw * 4;
        let zone_denom = (zone_h - 1) as f32;
        let fx_scale = (hw as f32) / (width as f32);
        let fy_scale = (hh as f32) / (cap_h as f32);
        let hw_max_f = (hw - 1) as f32;
        let hh_max_f = (hh - 1) as f32;

        for y in 0..zone_h {
            let dst_row = &mut dst[y * row_stride..(y + 1) * row_stride];
            let t = (y as f32) / zone_denom;
            let inv_t = (1.0 - t).clamp(0.0, 1.0);
            let u_pow = inv_t.powf(1.35);
            let sm = u_pow * u_pow * u_pow * (u_pow * (u_pow * 6.0 - 15.0) + 10.0);
            let b = (sm * s).clamp(0.0, 1.0);

            if b <= 0.0001 || y == zone_h - 1 {
                dst_row.fill(0);
                continue;
            }

            let row_off = y * row_stride;
            if b <= 0.30 {
                let a = ((b / 0.30) * 255.0).round().clamp(0.0, 255.0) as u32;
                let a_u8 = a as u8;
                let l_row = &light_slice[row_off..row_off + row_stride];
                for x in 0..width {
                    let i = x * 4;
                    let r = ((((l_row[i] as u32) * a + 128) * 257) >> 16).min(a) as u8;
                    let g = ((((l_row[i + 1] as u32) * a + 128) * 257) >> 16).min(a) as u8;
                    let bl = ((((l_row[i + 2] as u32) * a + 128) * 257) >> 16).min(a) as u8;
                    dst_row[i] = r;
                    dst_row[i + 1] = g;
                    dst_row[i + 2] = bl;
                    dst_row[i + 3] = a_u8;
                }
            } else if b <= 0.65 {
                let w2 = (((b - 0.30) / 0.35) * 256.0).round().clamp(0.0, 256.0) as u32;
                let w1 = 256 - w2;
                let l_row = &light_slice[row_off..row_off + row_stride];
                let m_row = &med_slice[row_off..row_off + row_stride];
                for x in 0..width {
                    let i = x * 4;
                    dst_row[i] = (((l_row[i] as u32) * w1 + (m_row[i] as u32) * w2 + 128) >> 8) as u8;
                    dst_row[i + 1] = (((l_row[i + 1] as u32) * w1 + (m_row[i + 1] as u32) * w2 + 128) >> 8) as u8;
                    dst_row[i + 2] = (((l_row[i + 2] as u32) * w1 + (m_row[i + 2] as u32) * w2 + 128) >> 8) as u8;
                    dst_row[i + 3] = 255;
                }
            } else {
                let w3 = (((b - 0.65) / 0.35) * 256.0).round().clamp(0.0, 256.0) as u32;
                let w2 = 256 - w3;
                let fy = (((y as f32) + 0.5) * fy_scale - 0.5).clamp(0.0, hh_max_f);
                let y0 = fy.floor() as usize;
                let y1 = (y0 + 1).min(hh - 1);
                let wy1 = ((fy - (y0 as f32)) * 256.0).round().clamp(0.0, 256.0) as u32;
                let wy0 = 256 - wy1;
                let h_row0 = &heavy_slice[y0 * heavy_stride..(y0 + 1) * heavy_stride];
                let h_row1 = &heavy_slice[y1 * heavy_stride..(y1 + 1) * heavy_stride];
                let m_row = &med_slice[row_off..row_off + row_stride];

                for x in 0..width {
                    let fx = (((x as f32) + 0.5) * fx_scale - 0.5).clamp(0.0, hw_max_f);
                    let x0 = fx.floor() as usize;
                    let x1 = (x0 + 1).min(hw - 1);
                    let wx1 = ((fx - (x0 as f32)) * 256.0).round().clamp(0.0, 256.0) as u32;
                    let wx0 = 256 - wx1;

                    let i0 = x0 * 4;
                    let i1 = x1 * 4;
                    let hr0 = ((h_row0[i0] as u32) * wx0 + (h_row0[i1] as u32) * wx1 + 128) >> 8;
                    let hr1 = ((h_row1[i0] as u32) * wx0 + (h_row1[i1] as u32) * wx1 + 128) >> 8;
                    let hr = (hr0 * wy0 + hr1 * wy1 + 128) >> 8;

                    let hg0 = ((h_row0[i0 + 1] as u32) * wx0 + (h_row0[i1 + 1] as u32) * wx1 + 128) >> 8;
                    let hg1 = ((h_row1[i0 + 1] as u32) * wx0 + (h_row1[i1 + 1] as u32) * wx1 + 128) >> 8;
                    let hg = (hg0 * wy0 + hg1 * wy1 + 128) >> 8;

                    let hb0 = ((h_row0[i0 + 2] as u32) * wx0 + (h_row0[i1 + 2] as u32) * wx1 + 128) >> 8;
                    let hb1 = ((h_row1[i0 + 2] as u32) * wx0 + (h_row1[i1 + 2] as u32) * wx1 + 128) >> 8;
                    let hb = (hb0 * wy0 + hb1 * wy1 + 128) >> 8;

                    let i = x * 4;
                    dst_row[i] = (((m_row[i] as u32) * w2 + hr * w3 + 128) >> 8) as u8;
                    dst_row[i + 1] = (((m_row[i + 1] as u32) * w2 + hg * w3 + 128) >> 8) as u8;
                    dst_row[i + 2] = (((m_row[i + 2] as u32) * w2 + hb * w3 + 128) >> 8) as u8;
                    dst_row[i + 3] = 255;
                }
            }
        }
    });

    true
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

    for y in 0..height {
        let row_off = y * width * 4;
        let row = &pixels[row_off..row_off + width * 4];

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

        pixels[row_off..row_off + width * 4].copy_from_slice(tmp);
    }
}

fn box_blur_vertical(pixels: &mut [u8], tmp: &mut [u8], width: usize, height: usize, radius: usize) {
    let win = (radius * 2 + 1) as u32;
    let inv = box_reciprocal(win);
    let hm1 = (height - 1) as isize;
    let r_isize = radius as isize;
    let stride = width * 4;

    for x in 0..width {
        let col_base = x * 4;
        let mut sr: u32 = 0;
        let mut sg: u32 = 0;
        let mut sb: u32 = 0;
        let mut sa: u32 = 0;

        for dy in -r_isize..=r_isize {
            let sy = dy.clamp(0, hm1) as usize * stride + col_base;
            sr += pixels[sy] as u32;
            sg += pixels[sy + 1] as u32;
            sb += pixels[sy + 2] as u32;
            sa += pixels[sy + 3] as u32;
        }

        for y in 0..height {
            let dst = y * 4;
            tmp[dst] = fast_div_win(sr, inv);
            tmp[dst + 1] = fast_div_win(sg, inv);
            tmp[dst + 2] = fast_div_win(sb, inv);
            tmp[dst + 3] = fast_div_win(sa, inv);

            let out_y = ((y as isize) - r_isize).clamp(0, hm1) as usize * stride + col_base;
            let in_y = ((y as isize) + r_isize + 1).clamp(0, hm1) as usize * stride + col_base;
            sr = sr + pixels[in_y] as u32 - pixels[out_y] as u32;
            sg = sg + pixels[in_y + 1] as u32 - pixels[out_y + 1] as u32;
            sb = sb + pixels[in_y + 2] as u32 - pixels[out_y + 2] as u32;
            sa = sa + pixels[in_y + 3] as u32 - pixels[out_y + 3] as u32;
        }

        for y in 0..height {
            let sy = y * stride + col_base;
            let src = y * 4;
            pixels[sy..sy + 4].copy_from_slice(&tmp[src..src + 4]);
        }
    }
}

fn box_blur_rgb_horizontal(pixels: &mut [u8], tmp: &mut [u8], width: usize, height: usize, radius: usize) {
    let win = (radius * 2 + 1) as u32;
    let inv = box_reciprocal(win);
    let wm1 = (width - 1) as isize;
    let r_isize = radius as isize;

    for y in 0..height {
        let row_off = y * width * 4;
        let row = &pixels[row_off..row_off + width * 4];

        let mut sr: u32 = 0;
        let mut sg: u32 = 0;
        let mut sb: u32 = 0;

        for dx in -r_isize..=r_isize {
            let sx = dx.clamp(0, wm1) as usize * 4;
            sr += row[sx] as u32;
            sg += row[sx + 1] as u32;
            sb += row[sx + 2] as u32;
        }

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

        pixels[row_off..row_off + width * 4].copy_from_slice(tmp);
    }
}

fn box_blur_rgb_vertical(pixels: &mut [u8], tmp: &mut [u8], width: usize, height: usize, radius: usize) {
    let win = (radius * 2 + 1) as u32;
    let inv = box_reciprocal(win);
    let hm1 = (height - 1) as isize;
    let r_isize = radius as isize;
    let stride = width * 4;

    for x in 0..width {
        let col_base = x * 4;
        let mut sr: u32 = 0;
        let mut sg: u32 = 0;
        let mut sb: u32 = 0;

        for dy in -r_isize..=r_isize {
            let sy = dy.clamp(0, hm1) as usize * stride + col_base;
            sr += pixels[sy] as u32;
            sg += pixels[sy + 1] as u32;
            sb += pixels[sy + 2] as u32;
        }

        for y in 0..height {
            let dst = y * 4;
            tmp[dst] = fast_div_win(sr, inv);
            tmp[dst + 1] = fast_div_win(sg, inv);
            tmp[dst + 2] = fast_div_win(sb, inv);

            let out_y = ((y as isize) - r_isize).clamp(0, hm1) as usize * stride + col_base;
            let in_y = ((y as isize) + r_isize + 1).clamp(0, hm1) as usize * stride + col_base;
            sr = sr + pixels[in_y] as u32 - pixels[out_y] as u32;
            sg = sg + pixels[in_y + 1] as u32 - pixels[out_y + 1] as u32;
            sb = sb + pixels[in_y + 2] as u32 - pixels[out_y + 2] as u32;
        }

        for y in 0..height {
            let sy = y * stride + col_base;
            let src = y * 4;
            pixels[sy] = tmp[src];
            pixels[sy + 1] = tmp[src + 1];
            pixels[sy + 2] = tmp[src + 2];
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
}
