#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 BiliView Contributors
#
# Clean-room procedural artwork generator for BiliView non-Tabler PNG assets.
# Generates all 26 @2x PNGs under ios/Resources/Icons/ with 100% original geometry,
# gradients, and cel-shaded mascot vector art (zero third-party sprites or pixels).

import math
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont


ICONS_DIR = Path(__file__).resolve().parent.parent / "ios" / "Resources" / "Icons"

LEVEL_PALETTE = {
    0: (203, 203, 203, 255),
    1: (203, 203, 203, 255),
    2: (155, 216, 171, 255),
    3: (139, 214, 242, 255),
    4: (255, 199, 156, 255),
    5: (243, 125, 54, 255),
    6: (255, 38, 0, 255),
}


def cubic_bezier(p0, p1, p2, p3, steps=28):
    pts = []
    for i in range(steps + 1):
        t = i / steps
        u = 1.0 - t
        x = (u ** 3) * p0[0] + 3 * (u ** 2) * t * p1[0] + 3 * u * (t ** 2) * p2[0] + (t ** 3) * p3[0]
        y = (u ** 3) * p0[1] + 3 * (u ** 2) * t * p1[1] + 3 * u * (t ** 2) * p2[1] + (t ** 3) * p3[1]
        pts.append((x, y))
    return pts


def quad_bezier(p0, p1, p2, steps=20):
    pts = []
    for i in range(steps + 1):
        t = i / steps
        u = 1.0 - t
        x = (u ** 2) * p0[0] + 2 * u * t * p1[0] + (t ** 2) * p2[0]
        y = (u ** 2) * p0[1] + 2 * u * t * p1[1] + (t ** 2) * p2[1]
        pts.append((x, y))
    return pts


def draw_stroke(draw, pts, width, fill, closed=False):
    if not pts:
        return
    r = width * 0.5
    seq = list(pts) + ([pts[0]] if closed else [])
    for a, b in zip(seq, seq[1:]):
        draw.line([a, b], fill=fill, width=int(round(width)))
    for x, y in pts:
        draw.ellipse([x - r, y - r, x + r, y + r], fill=fill)


def draw_star(draw, cx, cy, outer_r, inner_r, points, fill, angle_offset=-math.pi / 2):
    verts = []
    for i in range(points * 2):
        ang = angle_offset + i * math.pi / points
        rad = outer_r if i % 2 == 0 else inner_r
        verts.append((cx + math.cos(ang) * rad, cy + math.sin(ang) * rad))
    draw.polygon(verts, fill=fill)


def make_vertical_gradient(size, top_rgba, bottom_rgba):
    w, h = size
    grad = Image.new("RGBA", (1, h))
    px = grad.load()
    for y in range(h):
        t = y / max(1, h - 1)
        px[0, y] = tuple(int(round(top_rgba[c] + (bottom_rgba[c] - top_rgba[c]) * t)) for c in range(4))
    return grad.resize((w, h), Image.Resampling.BILINEAR)


def composite_clipped(canvas, layer_img, mask_img):
    masked = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    layer_a = layer_img.getchannel("A")
    combined_a = Image.composite(layer_a, Image.new("L", canvas.size, 0), mask_img)
    r, g, b, _ = layer_img.split()
    masked = Image.merge("RGBA", (r, g, b, combined_a))
    canvas.alpha_composite(masked)


def make_template_monitor(draw, s, variant):
    # Shared clean geometric rounded screen frame for 14pt/16pt metadata icons.
    blk = (0, 0, 0, 255)
    sw = 1.12 * s
    left, top, right, bottom = 1.7 * s, 2.8 * s, 14.3 * s, 13.2 * s
    rx = 2.6 * s
    draw.rounded_rectangle([left, top, right, bottom], radius=rx, outline=blk, width=int(round(sw)))

    if variant == "play":
        # Compact crisp centered play triangle matching classic UI weight.
        p0 = (6.5 * s, 5.7 * s)
        p1 = (6.5 * s, 10.3 * s)
        p2 = (10.5 * s, 8.0 * s)
        draw.polygon([p0, p1, p2], fill=blk)
        draw_stroke(draw, [p0, p1, p2], width=0.55 * s, fill=blk, closed=True)
    elif variant == "danmaku":
        # Two slim staggered barrage bullet rows inside frame.
        bar_w = 1.08 * s
        # Top row: short dot + long bar
        draw_stroke(draw, [(4.1 * s, 6.2 * s), (5.1 * s, 6.2 * s)], width=bar_w, fill=blk)
        draw_stroke(draw, [(6.7 * s, 6.2 * s), (11.9 * s, 6.2 * s)], width=bar_w, fill=blk)
        # Bottom row: long bar + short dot
        draw_stroke(draw, [(4.1 * s, 9.8 * s), (9.3 * s, 9.8 * s)], width=bar_w, fill=blk)
        draw_stroke(draw, [(10.9 * s, 9.8 * s), (11.9 * s, 9.8 * s)], width=bar_w, fill=blk)


def generate_bili_play(size_pt):
    px = size_pt * 2
    ss = 8
    w = h = px * ss
    s = (px * ss) / 16.0
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    make_template_monitor(draw, s, "play")
    return img.resize((px, px), Image.Resampling.LANCZOS)


def generate_bili_danmaku(size_pt):
    px = size_pt * 2
    ss = 8
    w = h = px * ss
    s = (px * ss) / 16.0
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    make_template_monitor(draw, s, "danmaku")
    return img.resize((px, px), Image.Resampling.LANCZOS)


def generate_player_danmaku(size_pt, enabled=True):
    px = size_pt * 2
    ss = 8
    w = h = px * ss
    s = (px * ss) / float(size_pt)
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    blk = (0, 0, 0, 255)

    # Official Bilibili player barrage monitor frame: rounded widescreen shell + 2 staggered bars.
    sw = 1.55 * s
    left, top, right, bottom = 1.7 * s, 3.2 * s, 18.3 * s, 16.4 * s
    rx = 3.2 * s
    draw.rounded_rectangle([left, top, right, bottom], radius=rx, outline=blk, width=int(round(sw)))

    bar_w = 1.45 * s
    draw_stroke(draw, [(4.9 * s, 7.8 * s), (6.0 * s, 7.8 * s)], width=bar_w, fill=blk)
    draw_stroke(draw, [(8.0 * s, 7.8 * s), (15.1 * s, 7.8 * s)], width=bar_w, fill=blk)
    draw_stroke(draw, [(4.9 * s, 11.8 * s), (12.0 * s, 11.8 * s)], width=bar_w, fill=blk)
    draw_stroke(draw, [(14.0 * s, 11.8 * s), (15.1 * s, 11.8 * s)], width=bar_w, fill=blk)

    if enabled:
        # Cut out a clean transparent halo around the bottom-right status badge, then stamp circle + check cutout.
        cx, cy = 15.6 * s, 14.6 * s
        halo_r = 4.35 * s
        alpha = img.getchannel("A")
        adraw = ImageDraw.Draw(alpha)
        adraw.ellipse([cx - halo_r, cy - halo_r, cx + halo_r, cy + halo_r], fill=0)
        img.putalpha(alpha)

        draw = ImageDraw.Draw(img)
        badge_r = 3.35 * s
        draw.ellipse([cx - badge_r, cy - badge_r, cx + badge_r, cy + badge_r], fill=blk)

        alpha = img.getchannel("A")
        adraw = ImageDraw.Draw(alpha)
        chk = [(cx - 1.55 * s, cy + 0.05 * s), (cx - 0.35 * s, cy + 1.25 * s), (cx + 1.65 * s, cy - 1.15 * s)]
        draw_stroke(adraw, chk, width=1.15 * s, fill=0)
        img.putalpha(alpha)
    else:
        # Punch a transparent halo along the diagonal slash, then stroke the slash cleanly.
        p0 = (3.1 * s, 2.2 * s)
        p1 = (16.9 * s, 17.4 * s)
        alpha = img.getchannel("A")
        adraw = ImageDraw.Draw(alpha)
        draw_stroke(adraw, [p0, p1], width=3.1 * s, fill=0)
        img.putalpha(alpha)

        draw = ImageDraw.Draw(img)
        draw_stroke(draw, [p0, p1], width=1.55 * s, fill=blk)

    return img.resize((px, px), Image.Resampling.LANCZOS)


def generate_bili_hot(size_pt):
    px = size_pt * 2
    ss = 8
    w = h = px * ss
    s = (px * ss) / 16.0
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    blk = (0, 0, 0, 255)

    # Clean hollow outlined flame matching refined official card badge silhouette.
    outer_pts = []
    outer_pts += cubic_bezier((8.5 * s, 1.8 * s), (11.5 * s, 4.3 * s), (13.2 * s, 6.8 * s), (13.0 * s, 9.7 * s))
    outer_pts += cubic_bezier((13.0 * s, 9.7 * s), (12.8 * s, 12.6 * s), (10.7 * s, 14.2 * s), (8.0 * s, 14.2 * s))
    outer_pts += cubic_bezier((8.0 * s, 14.2 * s), (5.0 * s, 14.2 * s), (3.0 * s, 12.1 * s), (3.2 * s, 9.1 * s))
    outer_pts += cubic_bezier((3.2 * s, 9.1 * s), (3.4 * s, 6.9 * s), (4.7 * s, 5.4 * s), (5.4 * s, 4.8 * s))
    outer_pts += cubic_bezier((5.4 * s, 4.8 * s), (5.1 * s, 6.1 * s), (5.5 * s, 7.0 * s), (6.1 * s, 7.2 * s))
    outer_pts += cubic_bezier((6.1 * s, 7.2 * s), (6.0 * s, 4.9 * s), (7.0 * s, 3.0 * s), (8.5 * s, 1.8 * s))
    draw_stroke(draw, outer_pts, width=1.25 * s, fill=blk, closed=True)

    # Small crisp inner flame droplet at lower center
    ir = 1.15 * s
    cx, cy = 8.0 * s, 11.0 * s
    draw.ellipse([cx - ir, cy - ir, cx + ir, cy + ir], outline=blk, width=max(1, int(round(1.05 * s))))
    return img.resize((px, px), Image.Resampling.LANCZOS)


def generate_bili_up(size_pt):
    px = size_pt * 2
    ss = 8
    w = h = px * ss
    s = (px * ss) / 16.0
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    blk = (0, 0, 0, 255)

    draw.rounded_rectangle([1.4 * s, 3.0 * s, 14.6 * s, 13.0 * s], radius=2.6 * s, outline=blk, width=int(round(1.10 * s)))

    # Crisp slim geometric U & P
    lw = 1.05 * s
    u_pts = [(4.1 * s, 5.7 * s), (4.1 * s, 8.7 * s)] + quad_bezier((4.1 * s, 8.7 * s), (4.1 * s, 10.2 * s), (5.55 * s, 10.2 * s), 12) + quad_bezier((5.55 * s, 10.2 * s), (7.0 * s, 10.2 * s), (7.0 * s, 8.7 * s), 12) + [(7.0 * s, 5.7 * s)]
    draw_stroke(draw, u_pts, width=lw, fill=blk)

    draw_stroke(draw, [(9.2 * s, 10.2 * s), (9.2 * s, 5.7 * s)], width=lw, fill=blk)
    p_loop = (
        [(9.2 * s, 5.7 * s), (10.7 * s, 5.7 * s)]
        + quad_bezier((10.7 * s, 5.7 * s), (12.1 * s, 5.7 * s), (12.1 * s, 6.95 * s), 12)
        + quad_bezier((12.1 * s, 6.95 * s), (12.1 * s, 8.2 * s), (10.7 * s, 8.2 * s), 12)
        + [(9.2 * s, 8.2 * s)]
    )
    draw_stroke(draw, p_loop, width=lw, fill=blk)
    return img.resize((px, px), Image.Resampling.LANCZOS)


def _rrect(draw, x0, y0, x1, y1, radius, fill):
    draw.rounded_rectangle([x0, y0, x1, y1], radius=radius, fill=fill)


def _draw_level_digit(draw, digit, x0, y0, x1, y1, t, fill):
    ym0 = (y0 + y1) * 0.5 - t * 0.5 + t * 0.08
    ym1 = ym0 + t
    rr = t * 0.25
    if digit == 0:
        _rrect(draw, x0, y0, x1, y1, rr, fill)
        _rrect(draw, x0 + t, y0 + t, x1 - t, y1 - t, max(1.0, rr * 0.4), (0, 0, 0, 0))
    elif digit == 1:
        cx = (x0 + x1) * 0.5
        _rrect(draw, cx - t * 0.9, y0, cx + t * 0.5, y0 + t, rr * 0.5, fill)
        draw.rectangle([cx - t * 0.5, y0, cx + t * 0.5, y1], fill=fill)
        _rrect(draw, x0 + t * 0.3, y1 - t, x1 - t * 0.3, y1, rr * 0.5, fill)
    elif digit == 2:
        _rrect(draw, x0, y0, x1, y0 + t, rr * 0.5, fill)
        _rrect(draw, x1 - t, y0, x1, ym1, rr * 0.5, fill)
        _rrect(draw, x0, ym0, x1, ym1, rr * 0.5, fill)
        _rrect(draw, x0, ym0, x0 + t, y1, rr * 0.5, fill)
        _rrect(draw, x0, y1 - t, x1, y1, rr * 0.5, fill)
    elif digit == 3:
        _rrect(draw, x0, y0, x1, y0 + t, rr * 0.5, fill)
        _rrect(draw, x0 + t * 0.2, ym0, x1, ym1, rr * 0.5, fill)
        _rrect(draw, x0, y1 - t, x1, y1, rr * 0.5, fill)
        _rrect(draw, x1 - t, y0, x1, y1, rr * 0.5, fill)
    elif digit == 4:
        _rrect(draw, x0, y0, x0 + t, ym1, rr * 0.5, fill)
        _rrect(draw, x0, ym0, x1, ym1, rr * 0.5, fill)
        _rrect(draw, x1 - t, y0, x1, y1, rr * 0.5, fill)
    elif digit == 5:
        _rrect(draw, x0, y0, x1, y0 + t, rr * 0.5, fill)
        _rrect(draw, x0, y0, x0 + t, ym1, rr * 0.5, fill)
        _rrect(draw, x0, ym0, x1, ym1, rr * 0.5, fill)
        _rrect(draw, x1 - t, ym0, x1, y1, rr * 0.5, fill)
        _rrect(draw, x0, y1 - t, x1, y1, rr * 0.5, fill)
    elif digit == 6:
        _rrect(draw, x0, y0, x1, y0 + t, rr * 0.5, fill)
        _rrect(draw, x0, y0, x0 + t, y1, rr * 0.5, fill)
        _rrect(draw, x0, ym0, x1, ym1, rr * 0.5, fill)
        _rrect(draw, x1 - t, ym0, x1, y1, rr * 0.5, fill)
        _rrect(draw, x0, y1 - t, x1, y1, rr * 0.5, fill)


def generate_level_badge(level, is_plus=False):
    w_out, h_out = (72, 28) if is_plus else (52, 28)
    ss = 8
    w, h = w_out * ss, h_out * ss

    # Build opaque colored badge background with subtle crisp stepped shoulder.
    bg_color = LEVEL_PALETTE[level]
    plate = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    pdraw = ImageDraw.Draw(plate)
    rx = 1.6 * ss
    tab_x = 30.5 * ss
    pdraw.rounded_rectangle([2.0 * ss, 4.2 * ss, tab_x + 2.5 * ss, 25.2 * ss], radius=rx, fill=bg_color)
    pdraw.rounded_rectangle([tab_x, 2.0 * ss, (w_out - 2.2) * ss, 25.2 * ss], radius=rx, fill=bg_color)
    pdraw.rectangle([tab_x, 4.2 * ss, tab_x + 3.0 * ss, 25.2 * ss], fill=bg_color)

    # Render bold squared geometric white glyphs on a separate alpha layer so
    # cutout interiors (like inside digit 0) cleanly reveal the plate background.
    glyphs = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    gdraw = ImageDraw.Draw(glyphs)
    white = (255, 255, 255, 255)
    t = 3.0 * ss

    # Bold geometric 'L'
    gdraw.rectangle([4.2 * ss, 7.2 * ss, 4.2 * ss + t, 22.0 * ss], fill=white)
    gdraw.rectangle([4.2 * ss, 22.0 * ss - t, 13.0 * ss, 22.0 * ss], fill=white)

    # Bold geometric 'V'
    v_pts = [
        (16.0 * ss, 7.2 * ss),
        (19.0 * ss, 7.2 * ss),
        (19.0 * ss, 15.8 * ss),
        (22.0 * ss, 18.8 * ss),
        (25.0 * ss, 15.8 * ss),
        (25.0 * ss, 7.2 * ss),
        (28.0 * ss, 7.2 * ss),
        (28.0 * ss, 16.8 * ss),
        (23.4 * ss, 22.0 * ss),
        (20.6 * ss, 22.0 * ss),
        (16.0 * ss, 16.8 * ss),
    ]
    gdraw.polygon(v_pts, fill=white)

    # Bold stepped geometric numeral '0'..'6'
    _draw_level_digit(gdraw, level, 33.2 * ss, 5.2 * ss, 45.4 * ss, 22.0 * ss, t, white)

    if is_plus:
        # Sharp tilted white lightning emblem inside expanded tab
        bolt = [
            (59.6 * ss, 4.6 * ss),
            (49.6 * ss, 13.8 * ss),
            (55.6 * ss, 13.8 * ss),
            (53.4 * ss, 22.0 * ss),
            (64.8 * ss, 11.2 * ss),
            (58.4 * ss, 11.2 * ss),
        ]
        gdraw.polygon(bolt, fill=white)

    plate.alpha_composite(glyphs)
    return plate.resize((w_out, h_out), Image.Resampling.LANCZOS)


def load_cjk_bold_font(size_px):
    candidates = [
        ("/System/Library/Fonts/Hiragino Sans GB.ttc", 2),
        ("/System/Library/Fonts/STHeiti Medium.ttc", 1),
        ("/System/Library/Fonts/PingFang.ttc", 2),
    ]
    for path, idx in candidates:
        if Path(path).exists():
            try:
                return ImageFont.truetype(path, size_px, index=idx)
            except Exception:
                pass
    return None


def generate_vip_badge(kind, dark):
    px = 28
    ss = 8
    w = h = px * ss
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)

    ring_col = (45, 45, 45, 255) if dark else (255, 255, 255, 255)
    disc_col = (255, 114, 159, 255) if kind == "big" else (42, 206, 119, 255)
    ch = "大" if kind == "big" else "小"

    cx = cy = w * 0.5
    r_outer = 13.4 * ss
    r_inner = 11.3 * ss
    draw.ellipse([cx - r_outer, cy - r_outer, cx + r_outer, cy + r_outer], fill=ring_col)
    draw.ellipse([cx - r_inner, cy - r_inner, cx + r_inner, cy + r_inner], fill=disc_col)

    font = load_cjk_bold_font(int(round(13.8 * ss)))
    white = (255, 255, 255, 255)
    if font is not None:
        bbox = draw.textbbox((0, 0), ch, font=font)
        tw = bbox[2] - bbox[0]
        th = bbox[3] - bbox[1]
        tx = cx - tw * 0.5 - bbox[0]
        ty = cy - th * 0.5 - bbox[1] - (0.2 * ss if kind == "big" else 0.05 * ss)
        draw.text((tx, ty), ch, font=font, fill=white, stroke_width=max(1, int(round(0.32 * ss))), stroke_fill=white)
    else:
        # Geometric fallback if no CJK font exists
        lw = 1.8 * ss
        if kind == "big":
            draw_stroke(draw, [(cx - 5.2 * ss, cy - 1.2 * ss), (cx + 5.2 * ss, cy - 1.2 * ss)], lw, white)
            draw_stroke(draw, quad_bezier((cx, cy - 5.4 * ss), (cx, cy + 1.0 * ss), (cx - 5.0 * ss, cy + 5.2 * ss), 12), lw, white)
            draw_stroke(draw, quad_bezier((cx, cy - 0.5 * ss), (cx + 1.6 * ss, cy + 2.8 * ss), (cx + 5.0 * ss, cy + 5.2 * ss), 12), lw, white)
        else:
            draw_stroke(draw, [(cx, cy - 5.5 * ss), (cx, cy + 5.2 * ss), (cx - 1.8 * ss, cy + 4.0 * ss)], lw, white)
            draw_stroke(draw, [(cx - 3.6 * ss, cy - 1.4 * ss), (cx - 5.4 * ss, cy + 2.6 * ss)], lw, white)
            draw_stroke(draw, [(cx + 3.6 * ss, cy - 1.4 * ss), (cx + 5.4 * ss, cy + 2.6 * ss)], lw, white)

    return img.resize((px, px), Image.Resampling.LANCZOS)


def generate_comment_up_badge():
    # Crisp 8x supersampled 24x13pt (@2x = 48x26px) solid pink UP comment badge.
    w_out, h_out = 48, 26
    ss = 8
    w, h = w_out * ss, h_out * ss
    plate = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(plate)
    pink = (251, 114, 153, 255)
    white = (255, 255, 255, 255)

    _rrect(draw, 1.0 * ss, 1.0 * ss, (w_out - 1.0) * ss, (h_out - 1.0) * ss, 4.5 * ss, pink)

    # Squared geometric U & P matching LV0-LV6+ visual weight
    t = 3.0 * ss
    y0, y1 = 5.4 * ss, 20.6 * ss

    # 'U'
    u_x0, u_x1 = 8.4 * ss, 22.4 * ss
    draw.rectangle([u_x0, y0, u_x0 + t, y1 - 2.0 * ss], fill=white)
    draw.rectangle([u_x1 - t, y0, u_x1, y1 - 2.0 * ss], fill=white)
    _rrect(draw, u_x0, y1 - t - 0.2 * ss, u_x1, y1, t * 0.45, white)

    # 'P'
    p_x0, p_x1 = 26.2 * ss, 39.6 * ss
    p_mid1 = y0 + 8.6 * ss
    p_mid0 = p_mid1 - t
    draw.rectangle([p_x0, y0, p_x0 + t, y1], fill=white)
    _rrect(draw, p_x0, y0, p_x1, y0 + t, t * 0.35, white)
    _rrect(draw, p_x0, p_mid0, p_x1, p_mid1, t * 0.35, white)
    _rrect(draw, p_x1 - t, y0, p_x1, p_mid1, t * 0.35, white)

    return plate.resize((w_out, h_out), Image.Resampling.LANCZOS)


def generate_comment_top_badge():
    # Crisp 8x supersampled 30x13pt (@2x = 60x26px) outlined template "置顶" badge.
    w_out, h_out = 60, 26
    ss = 8
    w, h = w_out * ss, h_out * ss
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    blk = (0, 0, 0, 255)

    draw.rounded_rectangle(
        [1.0 * ss, 1.0 * ss, (w_out - 1.0) * ss, (h_out - 1.0) * ss],
        radius=4.5 * ss,
        outline=blk,
        width=int(round(2.0 * ss)),
    )

    label = "置顶"
    font = load_cjk_bold_font(int(round(16.5 * ss)))
    if font is not None:
        bbox = draw.textbbox((0, 0), label, font=font)
        tw = bbox[2] - bbox[0]
        th = bbox[3] - bbox[1]
        tx = w * 0.5 - tw * 0.5 - bbox[0]
        ty = h * 0.5 - th * 0.5 - bbox[1] - 0.3 * ss
        draw.text((tx, ty), label, font=font, fill=blk, stroke_width=max(1, int(round(0.25 * ss))), stroke_fill=blk)
    else:
        # Geometric fallback if no CJK font exists
        draw.rectangle([10 * ss, 6 * ss, 26 * ss, 20 * ss], outline=blk, width=2 * ss)
        draw.rectangle([34 * ss, 6 * ss, 50 * ss, 20 * ss], outline=blk, width=2 * ss)

    return img.resize((w_out, h_out), Image.Resampling.LANCZOS)


def draw_gold_coin(canvas, cx, cy, r, ss, label_mode="slot"):
    # Warm original stylized coin with rim highlight, ivory-gold face, and crisp emblem.
    gold_shadow = (165, 96, 18, 255)
    gold_rim_top = (255, 224, 108, 255)
    gold_rim_bot = (224, 146, 36, 255)
    face_top = (255, 250, 228, 255)
    face_bot = (255, 228, 152, 255)

    w, h = canvas.size
    d = ImageDraw.Draw(canvas)

    # Outer rim outline / bevel shadow
    d.ellipse([cx - r, cy - r + 1.5 * ss, cx + r, cy + r + 1.5 * ss], fill=gold_shadow)
    rim_mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(rim_mask).ellipse([cx - r, cy - r, cx + r, cy + r], fill=255)
    composite_clipped(canvas, make_vertical_gradient((w, h), gold_rim_top, gold_rim_bot), rim_mask)

    # Inner recessed coin face
    ir = r * 0.77
    face_mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(face_mask).ellipse([cx - ir, cy - ir, cx + ir, cy + ir], fill=255)
    composite_clipped(canvas, make_vertical_gradient((w, h), face_top, face_bot), face_mask)

    d = ImageDraw.Draw(canvas)
    d.ellipse([cx - ir, cy - ir, cx + ir, cy + ir], outline=(198, 134, 34, 180), width=max(1, int(round(1.0 * ss))))

    # Specular crescent on upper-left of face
    hl_r = ir * 0.84
    d.arc([cx - hl_r, cy - hl_r, cx + hl_r, cy + hl_r], start=195, end=275, fill=(255, 255, 255, 210), width=max(2, int(round(2.0 * ss))))

    # Center emblem: crisp solid vertical coin slot with bevel border
    em_col = (222, 138, 26, 255)
    if label_mode == "slot":
        sw = ir * 0.14
        sh = ir * 0.44
        d.rounded_rectangle([cx - sw, cy - sh, cx + sw, cy + sh], radius=sw, fill=em_col)
    else:
        draw_star(d, cx, cy, ir * 0.46, ir * 0.20, 4, fill=em_col)


def generate_coin_block(count):
    out_px = 192
    ss = 4
    w = h = out_px * ss
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))

    # Drop shadow under plaque
    sh = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    sd = ImageDraw.Draw(sh)
    pad = 15 * ss
    sd.rounded_rectangle([pad, pad + 5 * ss, w - pad, h - pad + 5 * ss], radius=28 * ss, fill=(108, 52, 12, 85))
    sh = sh.filter(ImageFilter.GaussianBlur(radius=5 * ss))
    img.alpha_composite(sh)

    # Outer dark chestnut wood border
    d = ImageDraw.Draw(img)
    d.rounded_rectangle([pad - 2 * ss, pad - 2 * ss, w - pad + 2 * ss, h - pad + 2 * ss], radius=30 * ss, fill=(142, 76, 26, 255))

    # Outer beveled honey-wood frame
    frame_mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(frame_mask).rounded_rectangle([pad, pad, w - pad, h - pad], radius=28 * ss, fill=255)
    composite_clipped(img, make_vertical_gradient((w, h), (245, 190, 114, 255), (206, 132, 56, 255)), frame_mask)

    # Top frame highlight edge
    d = ImageDraw.Draw(img)
    d.rounded_rectangle([pad + 2 * ss, pad + 2 * ss, w - pad - 2 * ss, h - pad - 2 * ss], radius=26 * ss, outline=(255, 224, 168, 170), width=int(round(2.0 * ss)))

    # Recessed warm wood panel center
    in_pad = 28 * ss
    panel_mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(panel_mask).rounded_rectangle([in_pad, in_pad, w - in_pad, h - in_pad], radius=20 * ss, fill=255)
    composite_clipped(img, make_vertical_gradient((w, h), (222, 148, 72, 255), (186, 110, 42, 255)), panel_mask)

    # Subtle decorative wood grain rings clipped to inner panel
    grain_layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    gd = ImageDraw.Draw(grain_layer)
    for dy in (-34, -8, 22, 50):
        pts = quad_bezier((in_pad, h * 0.5 + dy * ss), (w * 0.5, h * 0.5 + (dy - 8) * ss), (w - in_pad, h * 0.5 + dy * ss), 20)
        draw_stroke(gd, pts, width=2.2 * ss, fill=(166, 92, 30, 55))
    composite_clipped(img, grain_layer, panel_mask)

    d = ImageDraw.Draw(img)
    d.rounded_rectangle([in_pad, in_pad, w - in_pad, h - in_pad], radius=20 * ss, outline=(146, 78, 24, 190), width=int(round(2.2 * ss)))

    # Corner brass rivets on wooden frame
    rivet_col = (255, 226, 152, 230)
    rivet_dark = (158, 92, 34, 230)
    for rx in (pad + 9 * ss, w - pad - 9 * ss):
        for ry in (pad + 9 * ss, h - pad - 9 * ss):
            d.ellipse([rx - 3.2 * ss, ry - 3.2 * ss, rx + 3.2 * ss, ry + 3.2 * ss], fill=rivet_dark)
            d.ellipse([rx - 2.3 * ss, ry - 2.3 * ss, rx + 2.3 * ss, ry + 2.3 * ss], fill=rivet_col)

    # Coin emblems
    if count == 1:
        draw_gold_coin(img, w * 0.5, h * 0.5, 42 * ss, ss, label_mode="slot")
        d = ImageDraw.Draw(img)
        draw_star(d, w * 0.27, h * 0.30, 8.0 * ss, 2.8 * ss, 4, fill=(255, 246, 188, 245))
        draw_star(d, w * 0.74, h * 0.68, 6.5 * ss, 2.2 * ss, 4, fill=(255, 246, 188, 235))
    else:
        draw_gold_coin(img, w * 0.40, h * 0.45, 34 * ss, ss, label_mode="slot")
        draw_gold_coin(img, w * 0.60, h * 0.55, 34 * ss, ss, label_mode="slot")
        d = ImageDraw.Draw(img)
        draw_star(d, w * 0.72, h * 0.28, 8.5 * ss, 3.0 * ss, 4, fill=(255, 246, 188, 250))
        draw_star(d, w * 0.26, h * 0.68, 7.0 * ss, 2.5 * ss, 4, fill=(255, 246, 188, 240))
        draw_star(d, w * 0.64, h * 0.22, 4.8 * ss, 1.8 * ss, 4, fill=(255, 252, 220, 230))

    return img.resize((out_px, out_px), Image.Resampling.LANCZOS)


def generate_mascot_pose(count):
    # 100% original cel-shaded anime chibi companion ("Starling Chibi"), 288x312 @2x.
    out_w, out_h = 288, 312
    ss = 4
    w, h = out_w * ss, out_h * ss
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    s = float(ss)

    ink = (74, 48, 68, 255)
    lw = 3.2 * s
    lw_thin = 2.1 * s

    # Color palette (warm sky-periwinkle hair, peach skin, ivory-coral sailor hoodie)
    hair_base = (112, 186, 255, 255)
    hair_shadow = (76, 146, 228, 255)
    hair_hi = (206, 238, 255, 235)
    skin_base = (255, 233, 220, 255)
    skin_shadow = (244, 198, 178, 255)
    top_base = (255, 249, 245, 255)
    top_shadow = (232, 224, 236, 255)
    ribbon_pink = (255, 118, 158, 255)
    ribbon_dark = (224, 78, 122, 255)
    skirt_navy = (78, 94, 142, 255)
    skirt_shadow = (56, 68, 112, 255)
    shoe_col = (242, 108, 148, 255)

    # Gentle hop lift for 2-coin excitement
    y_off = (-6.0 * s) if count == 2 else 0.0
    cx = w * 0.5

    # Soft ground shadow ellipse
    d = ImageDraw.Draw(img)
    sh_rx = (52.0 if count == 1 else 46.0) * s
    sh_y = 294.0 * s
    sh_layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    ImageDraw.Draw(sh_layer).ellipse([cx - sh_rx, sh_y - 8 * s, cx + sh_rx, sh_y + 8 * s], fill=(74, 48, 68, 42))
    img.alpha_composite(sh_layer.filter(ImageFilter.GaussianBlur(radius=3 * s)))
    d = ImageDraw.Draw(img)

    # 1. Back flowing hair & twin tails
    left_tail = (
        cubic_bezier((cx - 48 * s, 96 * s + y_off), (cx - 104 * s, 114 * s + y_off), (cx - 116 * s, 178 * s + y_off), (cx - 88 * s, 214 * s + y_off))
        + cubic_bezier((cx - 88 * s, 214 * s + y_off), (cx - 64 * s, 194 * s + y_off), (cx - 56 * s, 160 * s + y_off), (cx - 42 * s, 124 * s + y_off))
    )
    right_tail = (
        cubic_bezier((cx + 48 * s, 96 * s + y_off), (cx + 106 * s, 114 * s + y_off), (cx + 118 * s, 178 * s + y_off), (cx + 88 * s, 214 * s + y_off))
        + cubic_bezier((cx + 88 * s, 214 * s + y_off), (cx + 64 * s, 194 * s + y_off), (cx + 56 * s, 160 * s + y_off), (cx + 42 * s, 124 * s + y_off))
    )
    for side, tail in ((-1, left_tail), (1, right_tail)):
        d.polygon(tail, fill=hair_shadow)
        inner_tail = [(x * 0.96 + cx * 0.04, y - 3 * s) for (x, y) in tail]
        d.polygon(inner_tail, fill=hair_base)
        # Soft glossy highlight streak on outer curve of twin tail
        streak = quad_bezier((cx + side * 72 * s, 128 * s + y_off), (cx + side * 90 * s, 152 * s + y_off), (cx + side * 86 * s, 180 * s + y_off), 12)
        draw_stroke(d, streak, 3.6 * s, hair_hi)
        draw_stroke(d, tail, lw, ink, closed=True)

    # 2. Legs & shoes (lively jumping pose)
    leg_l = [
        (cx - 22 * s, 224 * s + y_off),
        (cx - 34 * s, 268 * s + y_off),
        (cx - 18 * s, 272 * s + y_off),
        (cx - 8 * s, 226 * s + y_off),
    ]
    if count == 1:
        leg_r = [
            (cx + 8 * s, 226 * s + y_off),
            (cx + 18 * s, 268 * s + y_off),
            (cx + 34 * s, 264 * s + y_off),
            (cx + 22 * s, 224 * s + y_off),
        ]
    else:
        leg_r = [
            (cx + 8 * s, 226 * s + y_off),
            (cx + 32 * s, 256 * s + y_off),
            (cx + 46 * s, 246 * s + y_off),
            (cx + 22 * s, 220 * s + y_off),
        ]

    for leg in (leg_l, leg_r):
        d.polygon(leg, fill=skin_base)
        draw_stroke(d, leg, lw, ink, closed=True)

    # White socks with coral stripe cuff + Mary-Jane shoes
    def draw_shoe_and_sock(kx0, ky0, kx1, ky1):
        mx0, my0 = (kx0 * 0.45 + kx1 * 0.55), (ky0 * 0.45 + ky1 * 0.55)
        d.line([(mx0, my0), (kx1, ky1)], fill=(255, 255, 255, 255), width=int(round(13 * s)))
        d.ellipse([mx0 - 6.5 * s, my0 - 2.0 * s, mx0 + 6.5 * s, my0 + 2.0 * s], fill=ribbon_pink)
        d.ellipse([kx1 - 12 * s, ky1 - 7 * s, kx1 + 12 * s, ky1 + 8 * s], fill=shoe_col, outline=ink, width=int(round(lw_thin)))

    draw_shoe_and_sock(cx - 15 * s, 226 * s + y_off, cx - 26 * s, 270 * s + y_off)
    if count == 1:
        draw_shoe_and_sock(cx + 15 * s, 226 * s + y_off, cx + 26 * s, 266 * s + y_off)
    else:
        draw_shoe_and_sock(cx + 16 * s, 223 * s + y_off, cx + 39 * s, 251 * s + y_off)

    # 3. Torso, pleated navy skirt & coral sailor hoodie
    skirt_pts = (
        [(cx - 30 * s, 198 * s + y_off), (cx + 30 * s, 198 * s + y_off)]
        + quad_bezier((cx + 30 * s, 198 * s + y_off), (cx + 44 * s, 218 * s + y_off), (cx + 48 * s, 232 * s + y_off), 10)
        + quad_bezier((cx + 48 * s, 232 * s + y_off), (cx, 240 * s + y_off), (cx - 48 * s, 232 * s + y_off), 14)
        + quad_bezier((cx - 48 * s, 232 * s + y_off), (cx - 44 * s, 218 * s + y_off), (cx - 30 * s, 198 * s + y_off), 10)
    )
    d.polygon(skirt_pts, fill=skirt_navy)
    for px_off in (-20, 0, 20):
        d.line([(cx + px_off * 0.55 * s, 204 * s + y_off), (cx + px_off * s, 232 * s + y_off)], fill=skirt_shadow, width=int(round(2.4 * s)))
    # Crisp white hem stripe along bottom of sailor skirt
    hem_pts = quad_bezier((cx - 45 * s, 228 * s + y_off), (cx, 236 * s + y_off), (cx + 45 * s, 228 * s + y_off), 14)
    draw_stroke(d, hem_pts, 2.0 * s, (255, 250, 246, 230))
    draw_stroke(d, skirt_pts, lw, ink, closed=True)

    # Arms (raised cheerfully depending on pose)
    if count == 1:
        arm_l = cubic_bezier((cx - 28 * s, 166 * s + y_off), (cx - 60 * s, 152 * s + y_off), (cx - 72 * s, 128 * s + y_off), (cx - 66 * s, 108 * s + y_off))
        arm_r = cubic_bezier((cx + 28 * s, 166 * s + y_off), (cx + 48 * s, 182 * s + y_off), (cx + 50 * s, 198 * s + y_off), (cx + 42 * s, 206 * s + y_off))
    else:
        arm_l = cubic_bezier((cx - 28 * s, 164 * s + y_off), (cx - 64 * s, 144 * s + y_off), (cx - 78 * s, 114 * s + y_off), (cx - 70 * s, 96 * s + y_off))
        arm_r = cubic_bezier((cx + 28 * s, 164 * s + y_off), (cx + 64 * s, 144 * s + y_off), (cx + 78 * s, 114 * s + y_off), (cx + 70 * s, 96 * s + y_off))

    for arm in (arm_l, arm_r):
        draw_stroke(d, arm, 14 * s, ink)
        draw_stroke(d, arm, 9 * s, top_base)
        hx, hy = arm[-1]
        d.ellipse([hx - 7.5 * s, hy - 7.5 * s, hx + 7.5 * s, hy + 7.5 * s], fill=skin_base, outline=ink, width=int(round(lw_thin)))

    # Cozy cream hoodie top
    top_pts = (
        [(cx - 26 * s, 156 * s + y_off), (cx + 26 * s, 156 * s + y_off)]
        + quad_bezier((cx + 26 * s, 156 * s + y_off), (cx + 34 * s, 184 * s + y_off), (cx + 32 * s, 204 * s + y_off), 10)
        + quad_bezier((cx + 32 * s, 204 * s + y_off), (cx, 209 * s + y_off), (cx - 32 * s, 204 * s + y_off), 12)
        + quad_bezier((cx - 32 * s, 204 * s + y_off), (cx - 34 * s, 184 * s + y_off), (cx - 26 * s, 156 * s + y_off), 10)
    )
    d.polygon(top_pts, fill=top_base)
    # Sailor collar accent
    collar = [(cx - 28 * s, 158 * s + y_off), (cx, 182 * s + y_off), (cx + 28 * s, 158 * s + y_off), (cx + 16 * s, 152 * s + y_off), (cx - 16 * s, 152 * s + y_off)]
    d.polygon(collar, fill=skirt_navy, outline=ink)
    draw_stroke(d, top_pts, lw, ink, closed=True)

    # Coral ribbon tie at chest
    tie_l = [(cx, 174 * s + y_off), (cx - 16 * s, 168 * s + y_off), (cx - 14 * s, 182 * s + y_off)]
    tie_r = [(cx, 174 * s + y_off), (cx + 16 * s, 168 * s + y_off), (cx + 14 * s, 182 * s + y_off)]
    tail1 = [(cx - 3 * s, 178 * s + y_off), (cx - 10 * s, 198 * s + y_off), (cx - 2 * s, 196 * s + y_off)]
    tail2 = [(cx + 3 * s, 178 * s + y_off), (cx + 10 * s, 198 * s + y_off), (cx + 2 * s, 196 * s + y_off)]
    for poly in (tail1, tail2, tie_l, tie_r):
        d.polygon(poly, fill=ribbon_pink)
        draw_stroke(d, poly, lw_thin, ink, closed=True)
    d.ellipse([cx - 5 * s, 170 * s + y_off, cx + 5 * s, 179 * s + y_off], fill=ribbon_dark, outline=ink, width=int(round(lw_thin)))

    # 4. Chibi Head & Face
    hx0, hy0, hx1, hy1 = cx - 56 * s, 44 * s + y_off, cx + 56 * s, 158 * s + y_off
    head_pts = (
        cubic_bezier((cx, hy0), (cx + 46 * s, hy0), (hx1, hy0 + 30 * s), (hx1, 108 * s + y_off))
        + cubic_bezier((hx1, 108 * s + y_off), (hx1 - 2 * s, hy1 - 8 * s), (cx + 20 * s, hy1), (cx, hy1))
        + cubic_bezier((cx, hy1), (cx - 20 * s, hy1), (hx0 + 2 * s, hy1 - 8 * s), (hx0, 108 * s + y_off))
        + cubic_bezier((hx0, 108 * s + y_off), (hx0, hy0 + 30 * s), (cx - 46 * s, hy0), (cx, hy0))
    )
    d.polygon(head_pts, fill=skin_base)
    draw_stroke(d, head_pts, lw, ink, closed=True)

    # Blush ovals + cute blush diagonal ticks
    for side in (-1, 1):
        bx = cx + side * 31 * s
        by = 127 * s + y_off
        d.ellipse([bx - 11 * s, by - 5.2 * s, bx + 11 * s, by + 5.2 * s], fill=(255, 166, 186, 180))
        d.line([(bx - 4 * s, by + 2 * s), (bx - 1 * s, by - 2 * s)], fill=(242, 114, 146, 200), width=int(round(1.6 * s)))
        d.line([(bx + 1 * s, by + 2 * s), (bx + 4 * s, by - 2 * s)], fill=(242, 114, 146, 200), width=int(round(1.6 * s)))

    # Big glossy anime eyes + cute expressive eyebrows
    for side in (-1, 1):
        ex = cx + side * 24 * s
        ey = 109 * s + y_off
        brow = quad_bezier((ex - 9 * s, ey - 17 * s), (ex, ey - 22 * s), (ex + 9 * s, ey - 17 * s), 10)
        draw_stroke(d, brow, 2.0 * s, ink)
        if count == 1 and side == 1:
            wink = quad_bezier((ex - 11 * s, ey + 2 * s), (ex, ey - 9 * s), (ex + 12 * s, ey + 2 * s), 14)
            draw_stroke(d, wink, 3.2 * s, ink)
        else:
            d.ellipse([ex - 12 * s, ey - 13 * s, ex + 12 * s, ey + 13 * s], fill=(255, 255, 255, 255))
            d.ellipse([ex - 10.2 * s, ey - 11.5 * s, ex + 10.2 * s, ey + 12 * s], fill=(54, 104, 186, 255))
            d.ellipse([ex - 7.8 * s, ey + 1 * s, ex + 7.8 * s, ey + 11 * s], fill=(106, 198, 255, 255))
            d.ellipse([ex - 4.4 * s, ey - 5 * s, ex + 4.4 * s, ey + 4 * s], fill=(32, 54, 112, 255))
            d.ellipse([ex - 7.5 * s, ey - 9.5 * s, ex - 0.5 * s, ey - 2.5 * s], fill=(255, 255, 255, 255))
            d.ellipse([ex + 2.8 * s, ey + 3.5 * s, ex + 7.2 * s, ey + 8.0 * s], fill=(255, 255, 255, 245))
            lash = quad_bezier((ex - 13 * s, ey - 4 * s), (ex, ey - 16 * s), (ex + 13 * s, ey - 4 * s), 16)
            draw_stroke(d, lash, 3.6 * s, ink)

    # Delicate anime nose dot + smile
    d.ellipse([cx - 1.2 * s, 121 * s + y_off, cx + 1.2 * s, 123.4 * s + y_off], fill=(214, 152, 138, 220))
    if count == 1:
        smile = quad_bezier((cx - 7 * s, 134 * s + y_off), (cx, 141 * s + y_off), (cx + 7 * s, 134 * s + y_off), 12)
        draw_stroke(d, smile, 2.4 * s, ink)
    else:
        mouth = [(cx - 8 * s, 132 * s + y_off), (cx + 8 * s, 132 * s + y_off)] + quad_bezier((cx + 8 * s, 132 * s + y_off), (cx, 145 * s + y_off), (cx - 8 * s, 132 * s + y_off), 14)
        d.polygon(mouth, fill=(238, 104, 130, 255))
        draw_stroke(d, mouth, 2.2 * s, ink, closed=True)

    # 5. Ahoge (drawn behind crown so root merges seamlessly!), Front Hair Crown & Side Locks
    ahoge = cubic_bezier((cx - 2 * s, 32 * s + y_off), (cx - 12 * s, 11 * s + y_off), (cx + 18 * s, 9 * s + y_off), (cx + 22 * s, 25 * s + y_off))
    draw_stroke(d, ahoge, 4.4 * s, ink)
    draw_stroke(d, ahoge, 2.1 * s, hair_base)

    crown_pts = (
        cubic_bezier((cx, 30 * s + y_off), (cx + 58 * s, 30 * s + y_off), (cx + 68 * s, 72 * s + y_off), (cx + 62 * s, 118 * s + y_off))
        + quad_bezier((cx + 62 * s, 118 * s + y_off), (cx + 52 * s, 136 * s + y_off), (cx + 46 * s, 142 * s + y_off), 10)
        + quad_bezier((cx + 46 * s, 142 * s + y_off), (cx + 50 * s, 108 * s + y_off), (cx + 44 * s, 90 * s + y_off), 10)
        + quad_bezier((cx + 44 * s, 90 * s + y_off), (cx + 30 * s, 94 * s + y_off), (cx + 22 * s, 82 * s + y_off), 8)
        + quad_bezier((cx + 22 * s, 82 * s + y_off), (cx + 8 * s, 98 * s + y_off), (cx - 2 * s, 80 * s + y_off), 10)
        + quad_bezier((cx - 2 * s, 80 * s + y_off), (cx - 18 * s, 98 * s + y_off), (cx - 30 * s, 82 * s + y_off), 10)
        + quad_bezier((cx - 30 * s, 82 * s + y_off), (cx - 38 * s, 92 * s + y_off), (cx - 44 * s, 90 * s + y_off), 8)
        + quad_bezier((cx - 44 * s, 90 * s + y_off), (cx - 50 * s, 108 * s + y_off), (cx - 46 * s, 142 * s + y_off), 10)
        + quad_bezier((cx - 46 * s, 142 * s + y_off), (cx - 52 * s, 136 * s + y_off), (cx - 62 * s, 118 * s + y_off), 10)
        + cubic_bezier((cx - 62 * s, 118 * s + y_off), (cx - 68 * s, 72 * s + y_off), (cx - 58 * s, 30 * s + y_off), (cx, 30 * s + y_off))
    )
    draw_stroke(d, crown_pts, lw, ink, closed=True)
    d.polygon(crown_pts, fill=hair_base)
    hi_pts = (
        quad_bezier((cx - 40 * s, 58 * s + y_off), (cx, 44 * s + y_off), (cx + 40 * s, 58 * s + y_off), 16)
        + quad_bezier((cx + 40 * s, 58 * s + y_off), (cx, 54 * s + y_off), (cx - 40 * s, 58 * s + y_off), 16)
    )
    d.polygon(hi_pts, fill=hair_hi)

    # Cute coral scrunchies visible at twin-tail attachment points
    for side in (-1, 1):
        bx = cx + side * 62 * s
        by = 98 * s + y_off
        d.ellipse([bx - 8 * s, by - 7 * s, bx + 8 * s, by + 7 * s], fill=ribbon_pink, outline=ink, width=int(round(lw_thin)))

    # Golden star hairclip on left bangs (brand-new motif!)
    draw_star(d, cx - 34 * s, 68 * s + y_off, 10.5 * s, 4.8 * s, 5, fill=ink)
    draw_star(d, cx - 34 * s, 68 * s + y_off, 8.2 * s, 3.6 * s, 5, fill=(255, 214, 72, 255))

    # 6. Held / Orbiting Gold Coins + Sparkles!
    if count == 1:
        draw_gold_coin(img, cx - 76 * s, 82 * s + y_off, 20 * s, s, label_mode="slot")
        d = ImageDraw.Draw(img)
        draw_star(d, cx - 98 * s, 56 * s + y_off, 7.5 * s, 2.6 * s, 4, fill=(255, 214, 72, 255))
        draw_star(d, cx + 82 * s, 72 * s + y_off, 6.0 * s, 2.0 * s, 4, fill=(255, 214, 72, 240))
    else:
        draw_gold_coin(img, cx - 80 * s, 70 * s + y_off, 20 * s, s, label_mode="slot")
        draw_gold_coin(img, cx + 80 * s, 70 * s + y_off, 20 * s, s, label_mode="slot")
        d = ImageDraw.Draw(img)
        draw_star(d, cx - 102 * s, 44 * s + y_off, 8.5 * s, 3.0 * s, 4, fill=(255, 214, 72, 255))
        draw_star(d, cx + 102 * s, 44 * s + y_off, 8.5 * s, 3.0 * s, 4, fill=(255, 214, 72, 255))
        draw_star(d, cx + 68 * s, 28 * s + y_off, 5.5 * s, 2.0 * s, 4, fill=(255, 232, 130, 245))
        draw_star(d, cx - 64 * s, 28 * s + y_off, 5.5 * s, 2.0 * s, 4, fill=(255, 232, 130, 245))

    return img.resize((out_w, out_h), Image.Resampling.LANCZOS)


def generate_solid_thumb(size_pt, down=False):
    px = size_pt * 2
    ss = 8
    w = h = px * ss
    s = (px * ss) / 24.0
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    blk = (0, 0, 0, 255)

    # Cuff (matching V3 solid thumb proportions: left cuff + gap + full palm/thumb)
    draw.rounded_rectangle([3.0 * s, 10.0 * s, 7.2 * s, 20.6 * s], radius=1.5 * s, fill=blk)

    # Hand body + rounded raised thumb
    pts = (
        [(8.8 * s, 20.6 * s), (8.8 * s, 10.2 * s)]
        + quad_bezier((8.8 * s, 10.2 * s), (11.2 * s, 6.2 * s), (12.2 * s, 3.8 * s), 12)
        + cubic_bezier((12.2 * s, 3.8 * s), (12.9 * s, 2.5 * s), (14.6 * s, 2.7 * s), (15.1 * s, 4.1 * s))
        + quad_bezier((15.1 * s, 4.1 * s), (15.4 * s, 5.2 * s), (14.4 * s, 8.8 * s), 10)
        + [(19.0 * s, 8.8 * s)]
        + cubic_bezier((19.0 * s, 8.8 * s), (20.9 * s, 8.8 * s), (21.6 * s, 10.4 * s), (21.2 * s, 12.1 * s))
        + [(19.9 * s, 18.4 * s)]
        + cubic_bezier((19.9 * s, 18.4 * s), (19.5 * s, 20.0 * s), (18.2 * s, 20.6 * s), (16.8 * s, 20.6 * s))
        + [(8.8 * s, 20.6 * s)]
    )
    draw.polygon(pts, fill=blk)
    draw_stroke(draw, pts, width=0.9 * s, fill=blk, closed=True)
    if down:
        img = img.rotate(180)
    return img.resize((px, px), Image.Resampling.LANCZOS)


def generate_outline_thumb_down(size_pt):
    px = size_pt * 2
    ss = 8
    w = h = px * ss
    s = (px * ss) / 24.0
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    blk = (0, 0, 0, 255)
    lw = 1.8 * s

    draw.rounded_rectangle([3.2 * s, 10.2 * s, 7.4 * s, 20.2 * s], radius=1.2 * s, outline=blk, width=max(1, int(round(lw))))
    pts = (
        [(7.4 * s, 10.2 * s)]
        + quad_bezier((7.4 * s, 10.2 * s), (10.5 * s, 6.2 * s), (11.6 * s, 3.9 * s), 12)
        + cubic_bezier((11.6 * s, 3.9 * s), (12.4 * s, 2.6 * s), (14.4 * s, 2.8 * s), (14.8 * s, 4.3 * s))
        + quad_bezier((14.8 * s, 4.3 * s), (15.0 * s, 5.4 * s), (14.2 * s, 9.0 * s), 10)
        + [(18.8 * s, 9.0 * s)]
        + cubic_bezier((18.8 * s, 9.0 * s), (20.6 * s, 9.0 * s), (21.2 * s, 10.5 * s), (20.9 * s, 12.1 * s))
        + [(19.7 * s, 18.0 * s)]
        + cubic_bezier((19.7 * s, 18.0 * s), (19.3 * s, 19.6 * s), (18.0 * s, 20.2 * s), (16.6 * s, 20.2 * s))
        + [(7.4 * s, 20.2 * s)]
    )
    draw_stroke(draw, pts, width=lw, fill=blk, closed=False)
    img = img.rotate(180)
    return img.resize((px, px), Image.Resampling.LANCZOS)


def generate_coin_filled(size_pt):
    px = size_pt * 2
    ss = 8
    w = h = px * ss
    s = (px * ss) / 24.0
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    blk = (0, 0, 0, 255)
    clr = (0, 0, 0, 0)

    r = 9.5 * s
    cx, cy = 12.0 * s, 12.0 * s
    draw.ellipse([cx - r, cy - r, cx + r, cy + r], fill=blk)
    # Knockout horizontal top bar, center crossbar, and vertical stem matching Bilibili coin glyph
    kw = 1.95 * s
    draw_stroke(draw, [(8.3 * s, 8.2 * s), (15.7 * s, 8.2 * s)], width=kw, fill=clr)
    draw_stroke(draw, [(12.0 * s, 8.2 * s), (12.0 * s, 16.5 * s)], width=kw, fill=clr)
    draw_stroke(draw, [(8.9 * s, 12.3 * s), (15.1 * s, 12.3 * s)], width=kw, fill=clr)
    return img.resize((px, px), Image.Resampling.LANCZOS)


def generate_share_filled(size_pt):
    px = size_pt * 2
    ss = 8
    w = h = px * ss
    s = (px * ss) / 24.0
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    blk = (0, 0, 0, 255)

    # Curved solid forward/repost arrow matching V3 HTML share-f
    pts = (
        [(13.2 * s, 3.6 * s), (21.2 * s, 11.0 * s), (13.2 * s, 18.6 * s), (13.2 * s, 14.2 * s)]
        + cubic_bezier((13.2 * s, 14.2 * s), (8.2 * s, 14.2 * s), (4.8 * s, 15.8 * s), (2.8 * s, 19.6 * s))
        + cubic_bezier((2.8 * s, 19.6 * s), (3.5 * s, 13.4 * s), (6.7 * s, 9.2 * s), (13.2 * s, 8.4 * s))
        + [(13.2 * s, 3.6 * s)]
    )
    draw.polygon(pts, fill=blk)
    draw_stroke(draw, pts, width=0.7 * s, fill=blk, closed=True)
    return img.resize((px, px), Image.Resampling.LANCZOS)


def generate_people(size_pt):
    px = size_pt * 2
    ss = 8
    w = h = px * ss
    s = (px * ss) / 24.0
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    blk = (0, 0, 0, 255)
    lw = 1.75 * s

    draw.ellipse([(9.0 - 3.4) * s, (8.2 - 3.4) * s, (9.0 + 3.4) * s, (8.2 + 3.4) * s], outline=blk, width=max(1, int(round(lw))))
    arch = cubic_bezier((3.2 * s, 19.5 * s), (3.8 * s, 15.2 * s), (6.2 * s, 14.1 * s), (9.0 * s, 14.1 * s)) + cubic_bezier((9.0 * s, 14.1 * s), (11.8 * s, 14.1 * s), (14.2 * s, 15.2 * s), (14.8 * s, 19.5 * s))
    draw_stroke(draw, arch, width=lw, fill=blk)
    head2 = cubic_bezier((15.4 * s, 5.1 * s), (18.6 * s, 5.9 * s), (18.6 * s, 10.5 * s), (15.4 * s, 11.3 * s))
    draw_stroke(draw, head2, width=lw, fill=blk)
    shoulder2 = quad_bezier((17.4 * s, 14.4 * s), (19.9 * s, 15.3 * s), (20.8 * s, 19.5 * s), 14)
    draw_stroke(draw, shoulder2, width=lw, fill=blk)
    return img.resize((px, px), Image.Resampling.LANCZOS)


def generate_eplist(size_pt):
    px = size_pt * 2
    ss = 8
    w = h = px * ss
    s = (px * ss) / 24.0
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    blk = (0, 0, 0, 255)
    lw = 2.4 * s
    draw_stroke(draw, [(6.0 * s, 8.5 * s), (6.0 * s, 18.0 * s)], width=lw, fill=blk)
    draw_stroke(draw, [(12.0 * s, 11.0 * s), (12.0 * s, 18.0 * s)], width=lw, fill=blk)
    draw_stroke(draw, [(18.0 * s, 6.0 * s), (18.0 * s, 18.0 * s)], width=lw, fill=blk)
    return img.resize((px, px), Image.Resampling.LANCZOS)


def generate_chevron_down(size_pt):
    px = size_pt * 2
    ss = 8
    w = h = px * ss
    s = (px * ss) / 24.0
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    blk = (0, 0, 0, 255)
    draw_stroke(draw, [(6.0 * s, 9.0 * s), (12.0 * s, 15.0 * s), (18.0 * s, 9.0 * s)], width=2.0 * s, fill=blk)
    return img.resize((px, px), Image.Resampling.LANCZOS)


def generate_dots(size_pt, vertical=False):
    px = size_pt * 2
    ss = 8
    w = h = px * ss
    s = (px * ss) / 24.0
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    blk = (0, 0, 0, 255)
    r = 1.75 * s
    for pos in (5.5, 12.0, 18.5):
        cx = 12.0 * s if vertical else pos * s
        cy = pos * s if vertical else 12.0 * s
        draw.ellipse([cx - r, cy - r, cx + r, cy + r], fill=blk)
    return img.resize((px, px), Image.Resampling.LANCZOS)


def generate_sliders(size_pt):
    px = size_pt * 2
    ss = 8
    w = h = px * ss
    s = (px * ss) / 24.0
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    blk = (0, 0, 0, 255)
    lw = 1.85 * s
    draw_stroke(draw, [(4.0 * s, 7.0 * s), (13.0 * s, 7.0 * s)], width=lw, fill=blk)
    draw_stroke(draw, [(19.0 * s, 7.0 * s), (20.2 * s, 7.0 * s)], width=lw, fill=blk)
    draw.ellipse([13.6 * s, 4.6 * s, 18.4 * s, 9.4 * s], outline=blk, width=max(1, int(round(lw))))
    draw_stroke(draw, [(4.0 * s, 17.0 * s), (7.0 * s, 17.0 * s)], width=lw, fill=blk)
    draw_stroke(draw, [(13.0 * s, 17.0 * s), (20.2 * s, 17.0 * s)], width=lw, fill=blk)
    draw.ellipse([7.6 * s, 14.6 * s, 12.4 * s, 19.4 * s], outline=blk, width=max(1, int(round(lw))))
    return img.resize((px, px), Image.Resampling.LANCZOS)


def generate_plus(size_pt):
    px = size_pt * 2
    ss = 8
    w = h = px * ss
    s = (px * ss) / 24.0
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    blk = (0, 0, 0, 255)
    lw = 2.4 * s
    draw_stroke(draw, [(12.0 * s, 5.0 * s), (12.0 * s, 19.0 * s)], width=lw, fill=blk)
    draw_stroke(draw, [(5.0 * s, 12.0 * s), (19.0 * s, 12.0 * s)], width=lw, fill=blk)
    return img.resize((px, px), Image.Resampling.LANCZOS)


def main():
    ICONS_DIR.mkdir(parents=True, exist_ok=True)
    outputs = {}

    for sz in (14, 16):
        outputs[f"bili-play_{sz}@2x.png"] = generate_bili_play(sz)
        outputs[f"bili-danmaku_{sz}@2x.png"] = generate_bili_danmaku(sz)
        outputs[f"bili-up_{sz}@2x.png"] = generate_bili_up(sz)

    outputs["player-danmaku-on_20@2x.png"] = generate_player_danmaku(20, enabled=True)
    outputs["player-danmaku-off_20@2x.png"] = generate_player_danmaku(20, enabled=False)

    for sz in (12, 14):
        outputs[f"bili-hot_{sz}@2x.png"] = generate_bili_hot(sz)

    # Solid 28pt V3 video detail action icons + 20pt comment icons
    outputs["thumb-up-filled_28@2x.png"] = generate_solid_thumb(28, down=False)
    outputs["thumb-up-filled_20@2x.png"] = generate_solid_thumb(20, down=False)
    outputs["thumb-down-filled_28@2x.png"] = generate_solid_thumb(28, down=True)
    outputs["thumb-down-filled_20@2x.png"] = generate_solid_thumb(20, down=True)
    outputs["thumb-down_20@2x.png"] = generate_outline_thumb_down(20)
    outputs["coin-filled_28@2x.png"] = generate_coin_filled(28)
    outputs["share-filled_28@2x.png"] = generate_share_filled(28)

    # Line icons for V3 detail metadata, collection, related videos, and player danmaku settings
    outputs["people_16@2x.png"] = generate_people(16)
    outputs["eplist_16@2x.png"] = generate_eplist(16)
    outputs["sliders_20@2x.png"] = generate_sliders(20)
    outputs["dots-vertical_18@2x.png"] = generate_dots(18, vertical=True)
    outputs["dots_20@2x.png"] = generate_dots(20, vertical=False)
    for sz in (14, 16, 20):
        outputs[f"chevron-down_{sz}@2x.png"] = generate_chevron_down(sz)
    for sz in (14, 16):
        outputs[f"plus_{sz}@2x.png"] = generate_plus(sz)

    for lvl in range(7):
        outputs[f"badge_level_{lvl}@2x.png"] = generate_level_badge(lvl, is_plus=False)
    outputs["badge_level_6_plus@2x.png"] = generate_level_badge(6, is_plus=True)

    outputs["badge_big_vip@2x.png"] = generate_vip_badge("big", dark=False)
    outputs["badge_big_vip_dark@2x.png"] = generate_vip_badge("big", dark=True)
    outputs["badge_small_vip@2x.png"] = generate_vip_badge("small", dark=False)
    outputs["badge_small_vip_dark@2x.png"] = generate_vip_badge("small", dark=True)
    outputs["badge_comment_up@2x.png"] = generate_comment_up_badge()
    outputs["badge_comment_top@2x.png"] = generate_comment_top_badge()

    outputs["coin_block_1@2x.png"] = generate_coin_block(1)
    outputs["coin_block_2@2x.png"] = generate_coin_block(2)

    outputs["coin_mascot_22_1@2x.png"] = generate_mascot_pose(1)
    outputs["coin_mascot_22_2@2x.png"] = generate_mascot_pose(2)

    for name, image in sorted(outputs.items()):
        dest = ICONS_DIR / name
        image.save(dest, format="PNG", optimize=True)
        print(f"wrote {dest.relative_to(ICONS_DIR.parent.parent.parent)} ({image.size[0]}x{image.size[1]})")


if __name__ == "__main__":
    main()
