#!/usr/bin/env python3
"""Export BiliView iOS @2x PNG icons, preset backgrounds, and app icon to Android res/."""
from __future__ import annotations

import math
import pathlib
import re
import shutil
from PIL import Image, ImageDraw

ROOT = pathlib.Path(__file__).resolve().parent.parent
IOS_ICONS = ROOT / "ios" / "Resources" / "Icons"
IOS_BACKGROUNDS = ROOT / "ios" / "Resources" / "Backgrounds"
IOS_APP_ICON = ROOT / "ios" / "Resources" / "AppIcons" / "AppIcon1024.png"

ANDROID_RES = ROOT / "android" / "app" / "src" / "main" / "res"
DRAWABLE_XHDPI = ANDROID_RES / "drawable-xhdpi"
DRAWABLE_NODPI = ANDROID_RES / "drawable-nodpi"

MIPMAP_SIZES = {
    "mipmap-mdpi": 48,
    "mipmap-hdpi": 72,
    "mipmap-xhdpi": 96,
    "mipmap-xxhdpi": 144,
    "mipmap-xxxhdpi": 192,
}


def normalize_icon_name(filename: str) -> str:
    stem = filename
    if stem.endswith("@2x.png"):
        stem = stem[:-7]
    elif stem.endswith(".png"):
        stem = stem[:-4]
    # Normalize camelCase like exitFullscreen -> exit_fullscreen
    stem = re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", stem)
    stem = stem.lower().replace("-", "_")
    stem = re.sub(r"[^a-z0-9_]", "_", stem)
    stem = re.sub(r"_+", "_", stem).strip("_")
    return f"ic_{stem}.png"


RUNTIME_VECTOR_ICONS = [
    ("mood-smile", 24),
    ("keyboard", 24),
    ("backspace", 20),
    ("backspace", 24),
    ("eye", 18),
    ("eye", 20),
    ("eye-off", 18),
    ("eye-off", 20),
    ("sort-bars", 14),
    ("sort-bars", 16),
    ("list", 20),
    ("photo", 20),
    ("headphones", 18),
    ("headphones", 20),
    ("thumb-down", 28),
]

HORIZONTAL_FLIP_ICONS = {
    "ic_thumb_down_20.png",
    "ic_thumb_down_filled_20.png",
    "ic_thumb_down_filled_28.png",
}


def _cubic_bezier(p0, p1, p2, p3, steps=28):
    pts = []
    for i in range(steps + 1):
        t = i / steps
        u = 1.0 - t
        x = (u ** 3) * p0[0] + 3 * (u ** 2) * t * p1[0] + 3 * u * (t ** 2) * p2[0] + (t ** 3) * p3[0]
        y = (u ** 3) * p0[1] + 3 * (u ** 2) * t * p1[1] + 3 * u * (t ** 2) * p2[1] + (t ** 3) * p3[1]
        pts.append((x, y))
    return pts


def _quad_bezier(p0, p1, p2, steps=20):
    pts = []
    for i in range(steps + 1):
        t = i / steps
        u = 1.0 - t
        x = (u ** 2) * p0[0] + 2 * u * t * p1[0] + (t ** 2) * p2[0]
        y = (u ** 2) * p0[1] + 2 * u * t * p1[1] + (t ** 2) * p2[1]
        pts.append((x, y))
    return pts


def _oval_points(x, y, w, h, steps=72):
    cx, cy = x + w * 0.5, y + h * 0.5
    rx, ry = w * 0.5, h * 0.5
    return [
        (cx + rx * math.cos(2.0 * math.pi * i / steps), cy + ry * math.sin(2.0 * math.pi * i / steps))
        for i in range(steps)
    ]


def _rounded_rect_points(x, y, w, h, r, arc_steps=10):
    r = min(r, w * 0.5, h * 0.5)
    pts = []
    corners = [
        (x + w - r, y + r, -math.pi * 0.5, 0.0),
        (x + w - r, y + h - r, 0.0, math.pi * 0.5),
        (x + r, y + h - r, math.pi * 0.5, math.pi),
        (x + r, y + r, math.pi, math.pi * 1.5),
    ]
    for cx, cy, a0, a1 in corners:
        for i in range(arc_steps + 1):
            a = a0 + (a1 - a0) * (i / arc_steps)
            pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    return pts


def _draw_stroke(draw, pts, width, fill, closed=False):
    if not pts:
        return
    rad = width * 0.5
    seq = list(pts) + ([pts[0]] if closed else [])
    w_int = max(1, int(round(width)))
    for a, b in zip(seq, seq[1:]):
        draw.line([a, b], fill=fill, width=w_int)
    for px, py in pts:
        draw.ellipse([px - rad, py - rad, px + rad, py + rad], fill=fill)


def render_runtime_vector_icon(name: str, size_dp: int) -> Image.Image:
    """Render an iOS BNTheme.m runtime vector icon at @2x resolution via 8x supersampling."""
    px = size_dp * 2
    ss = 8
    canvas_px = px * ss
    s = canvas_px / 24.0
    scale_factor = size_dp / 24.0
    stroke = 1.65 * s
    blk = (0, 0, 0, 255)
    clr = (0, 0, 0, 0)

    img = Image.new("RGBA", (canvas_px, canvas_px), clr)
    draw = ImageDraw.Draw(img)

    def sc(pt):
        return (pt[0] * s, pt[1] * s)

    def sc_pts(pts):
        return [sc(p) for p in pts]

    if name == "mood-smile":
        _draw_stroke(draw, sc_pts(_oval_points(3.0, 3.0, 18.0, 18.0)), stroke, blk, closed=True)
        draw.ellipse([8.1 * s, 9.0 * s, 10.0 * s, 10.9 * s], fill=blk)
        draw.ellipse([14.0 * s, 9.0 * s, 15.9 * s, 10.9 * s], fill=blk)
        mouth = _quad_bezier((8.9, 14.4), (12.0, 17.5), (15.1, 14.4))
        _draw_stroke(draw, sc_pts(mouth), stroke, blk, closed=False)

    elif name == "keyboard":
        frame = _rounded_rect_points(2.2, 5.4, 19.6, 13.2, 2.2)
        _draw_stroke(draw, sc_pts(frame), stroke, blk, closed=True)
        for y in (9.2, 12.2):
            for x in (6.0, 9.0, 12.0, 15.0, 18.0):
                draw.ellipse([(x - 0.8) * s, (y - 0.8) * s, (x + 0.8) * s, (y + 0.8) * s], fill=blk)
        _draw_stroke(draw, [sc((8.0, 15.2)), sc((16.0, 15.2))], stroke, blk, closed=False)

    elif name == "backspace":
        tag = [(20.5, 6.2), (9.5, 6.2), (3.2, 12.0), (9.5, 17.8), (20.5, 17.8)]
        _draw_stroke(draw, sc_pts(tag), stroke, blk, closed=True)
        _draw_stroke(draw, [sc((12.4, 9.8)), sc((16.8, 14.2))], stroke, blk, closed=False)
        _draw_stroke(draw, [sc((16.8, 9.8)), sc((12.4, 14.2))], stroke, blk, closed=False)

    elif name in ("eye", "eye-off"):
        upper = _cubic_bezier((2.2, 12.0), (5.8, 5.8), (18.2, 5.8), (21.8, 12.0))
        lower = _cubic_bezier((21.8, 12.0), (18.2, 18.2), (5.8, 18.2), (2.2, 12.0))
        _draw_stroke(draw, sc_pts(upper + lower[1:-1]), stroke, blk, closed=True)
        _draw_stroke(draw, sc_pts(_oval_points(9.4, 9.4, 5.2, 5.2)), stroke, blk, closed=True)
        if name == "eye-off":
            _draw_stroke(draw, [sc((3.4, 3.4)), sc((20.6, 20.6))], (1.65 + 1.8) * s, clr, closed=False)
            _draw_stroke(draw, [sc((3.4, 3.4)), sc((20.6, 20.6))], stroke, blk, closed=False)

    elif name == "sort-bars":
        for y in (6.5, 12.0, 17.5):
            _draw_stroke(draw, [sc((4.0, y)), sc((20.0, y))], 1.75 * s, blk, closed=False)

    elif name == "list":
        for y in (6.5, 12.0, 17.5):
            draw.ellipse([3.6 * s, (y - 1.1) * s, 5.8 * s, (y + 1.1) * s], fill=blk)
            _draw_stroke(draw, [sc((8.5, y)), sc((20.0, y))], stroke, blk, closed=False)

    elif name == "photo":
        frame = _rounded_rect_points(3.0, 4.0, 18.0, 16.0, 2.5)
        _draw_stroke(draw, sc_pts(frame), stroke, blk, closed=True)
        draw.ellipse([14.0 * s, 7.2 * s, 16.6 * s, 9.8 * s], fill=blk)
        mountain = [(3.4, 17.2), (9.2, 11.4), (13.4, 15.2), (16.2, 12.6), (20.6, 17.2)]
        _draw_stroke(draw, sc_pts(mountain), stroke, blk, closed=False)

    elif name == "headphones":
        hp_stroke = (1.6 / max(0.5, scale_factor)) * s
        arch = [(4.0, 15.0), (4.0, 12.0)]
        for i in range(37):
            ang = math.pi - (math.pi * i / 36.0)
            arch.append((12.0 + 8.0 * math.cos(ang), 12.0 - 8.0 * math.sin(ang)))
        arch.append((20.0, 15.0))
        _draw_stroke(draw, sc_pts(arch), hp_stroke, blk, closed=False)
        left_cup = _rounded_rect_points(4.0, 13.0, 4.6, 6.8, 1.9)
        right_cup = _rounded_rect_points(15.4, 13.0, 4.6, 6.8, 1.9)
        _draw_stroke(draw, sc_pts(left_cup), hp_stroke, blk, closed=True)
        _draw_stroke(draw, sc_pts(right_cup), hp_stroke, blk, closed=True)

    elif name == "thumb-down":
        cuff = _rounded_rect_points(3.0, 4.0, 3.6, 10.0, 1.2)
        _draw_stroke(draw, sc_pts(cuff), stroke, blk, closed=True)
        hand = (
            [(7.2, 4.0)]
            + _cubic_bezier((15.6, 4.0), (17.1, 4.0), (18.1, 5.0), (18.5, 6.4))
            + _cubic_bezier((19.7, 11.4), (20.1, 12.9), (18.9, 14.0), (17.2, 14.0))
            + [(14.0, 14.0)]
            + _cubic_bezier((14.0, 18.0), (14.0, 19.6), (12.8, 20.4), (11.6, 20.4))
            + _cubic_bezier((11.6, 20.4), (10.8, 20.4), (10.6, 19.6), (10.6, 18.6))
            + [(10.6, 14.0), (7.2, 14.0)]
        )
        _draw_stroke(draw, sc_pts(hand), stroke, blk, closed=True)

    return img.resize((px, px), Image.Resampling.LANCZOS)


def main() -> None:
    DRAWABLE_XHDPI.mkdir(parents=True, exist_ok=True)
    DRAWABLE_NODPI.mkdir(parents=True, exist_ok=True)

    LOSSLESS_WEBP_ICONS = {
        "ic_coin_mascot_22_1.png",
        "ic_coin_mascot_22_2.png",
        "ic_coin_block_1.png",
        "ic_coin_block_2.png",
    }

    exported_icons = 0
    seen: dict[str, pathlib.Path] = {}
    for src in sorted(IOS_ICONS.glob("*.png")):
        # Prefer hyphenated canonical exit-fullscreen over camelCase duplicate if both exist
        target_name = normalize_icon_name(src.name)
        if target_name in seen:
            continue
        seen[target_name] = src
        if target_name in LOSSLESS_WEBP_ICONS:
            old_png = DRAWABLE_XHDPI / target_name
            if old_png.exists():
                old_png.unlink()
            dst = DRAWABLE_XHDPI / f"{pathlib.Path(target_name).stem}.webp"
            with Image.open(src) as img:
                img.convert("RGBA").save(dst, format="WEBP", lossless=True, method=6)
        elif target_name in HORIZONTAL_FLIP_ICONS:
            dst = DRAWABLE_XHDPI / target_name
            with Image.open(src) as img:
                flipped = img.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
                flipped.save(dst, format="PNG", optimize=True)
        else:
            dst = DRAWABLE_XHDPI / target_name
            shutil.copy2(src, dst)
        exported_icons += 1

    rendered_vectors = 0
    for icon_name, size_dp in RUNTIME_VECTOR_ICONS:
        target_name = f"ic_{icon_name.replace('-', '_')}_{size_dp}.png"
        if target_name in seen:
            continue
        img = render_runtime_vector_icon(icon_name, size_dp)
        img.save(DRAWABLE_XHDPI / target_name, format="PNG", optimize=True)
        rendered_vectors += 1

    exported_bgs = 0
    if DRAWABLE_NODPI.exists():
        for old_jpg in DRAWABLE_NODPI.glob("*.jpg"):
            old_jpg.unlink()
    if IOS_BACKGROUNDS.exists():
        for src in sorted(IOS_BACKGROUNDS.glob("*.jpg")):
            dst = DRAWABLE_NODPI / f"{src.stem.lower()}.webp"
            with Image.open(src) as img:
                img.convert("RGB").save(dst, format="WEBP", quality=85, method=6)
            exported_bgs += 1

    if IOS_APP_ICON.exists():
        base_icon = Image.open(IOS_APP_ICON).convert("RGBA")
        for folder, px in MIPMAP_SIZES.items():
            out_dir = ANDROID_RES / folder
            out_dir.mkdir(parents=True, exist_ok=True)
            for old_png in ("ic_launcher.png", "ic_launcher_round.png"):
                p = out_dir / old_png
                if p.exists():
                    p.unlink()
            resized = base_icon.resize((px, px), Image.Resampling.LANCZOS)
            resized.save(out_dir / "ic_launcher.webp", format="WEBP", lossless=True, method=6)
            # Round icon (circular mask)
            mask = Image.new("L", (px, px), 0)
            ImageDraw.Draw(mask).ellipse((0, 0, px - 1, px - 1), fill=255)
            round_img = Image.new("RGBA", (px, px), (0, 0, 0, 0))
            round_img.paste(resized, (0, 0), mask)
            round_img.save(out_dir / "ic_launcher_round.webp", format="WEBP", lossless=True, method=6)

    print(
        f"export_android_assets: ok ({exported_icons} icons, {rendered_vectors} runtime vectors, {exported_bgs} backgrounds, {len(MIPMAP_SIZES)} mipmaps)"
    )


if __name__ == "__main__":
    main()
