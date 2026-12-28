#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 BiliView Contributors
"""
Clean-room MIT vector/raster app icon generator for BiliView.

Uses `docs/assets/b3-cream-danmaku-v1.svg` (B3 — 奶油白动感弹幕) as the single
vector source of truth:
  - For iOS AppIcons: strips the outer preview rounded border (`rx="112"`), fills
    the full 512x512 viewBox with opaque cream white `#FFF7FA` so SpringBoard
    never displays a double rounded border, and applies optical centering + scale
    (`0.92` around `(268, 251) -> (256, 256)`) so the rotated TV and all three
    danmaku pills sit optically centered inside iOS's squircle mask without
    clipping at any size from 1024x1024 down to 40x40.
  - Renders at 2048x2048 (4x supersampled) via macOS AppKit/CoreSVG, then exports
    all 10 required AppIcon PNGs as opaque RGB (no alpha channel) using Pillow
    LANCZOS resampling.
  - For `docs/assets/biliview_logo.png`: keeps the `rx="112"` rounded border on a
    transparent 512x512 RGBA canvas with centered framing (`scale=0.88`) for
    README light/dark rendering.
"""

from __future__ import annotations

import argparse
import re
import subprocess
import tempfile
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
SVG_SOURCE = ROOT / "docs" / "assets" / "b3-cream-danmaku-v1.svg"
APP_ICONS_DIR = ROOT / "ios" / "Resources" / "AppIcons"
HERO_LOGO_PATH = ROOT / "docs" / "assets" / "biliview_logo.png"

RENDER_SIZE = 2048
CREAM_BG_RGB = (255, 247, 250)

ICON_SIZES = {
    "AppIcon1024.png": 1024,
    "AppIcon20x20@2x.png": 40,
    "AppIcon29x29@2x.png": 58,
    "AppIcon29x29@3x.png": 87,
    "AppIcon40x40@2x.png": 80,
    "AppIcon40x40@3x.png": 120,
    "AppIcon60x60@2x.png": 120,
    "AppIcon60x60@3x.png": 180,
    "AppIcon76x76@2x.png": 152,
    "AppIcon83.5x83.5@2x.png": 167,
}

SWIFT_SVG_RENDERER = r"""
import AppKit
import Foundation

let args = CommandLine.arguments
guard args.count >= 4, let size = Int(args[3]), size > 0 else {
    fputs("Usage: render <input.svg> <output.png> <size> [opaque]\n", stderr)
    exit(1)
}
let svgURL = URL(fileURLWithPath: args[1])
let outURL = URL(fileURLWithPath: args[2])
let opaqueFill = args.count >= 5 && args[4] == "opaque"

guard let img = NSImage(contentsOf: svgURL) else {
    fputs("Failed to load SVG: \(svgURL.path)\n", stderr)
    exit(2)
}

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: size,
    pixelsHigh: size,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fputs("Failed to create bitmap\n", stderr)
    exit(3)
}

rep.size = NSSize(width: size, height: size)
NSGraphicsContext.saveGraphicsState()
let ctx = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current = ctx
ctx?.imageInterpolation = .high

if opaqueFill {
    NSColor(deviceRed: 1.0, green: 247.0 / 255.0, blue: 250.0 / 255.0, alpha: 1.0).setFill()
} else {
    NSColor.clear.setFill()
}
NSRect(x: 0, y: 0, width: size, height: size).fill()
img.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
NSGraphicsContext.restoreGraphicsState()

guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(4)
}
do {
    try pngData.write(to: outURL)
} catch {
    fputs("Failed to write PNG: \(error)\n", stderr)
    exit(5)
}
"""


def preprocess_svg(raw_svg: str, full_bleed: bool, scale: float, cx: float = 268.0, cy: float = 251.0) -> str:
    """Adjust background rect and optical framing transform for target surface."""
    svg = raw_svg
    if full_bleed:
        svg, n_rect = re.subn(
            r'<rect\s+x="16"[^>]*/>',
            '<rect x="0" y="0" width="512" height="512" fill="#FFF7FA"/>',
            svg,
            count=1,
        )
        if n_rect != 1:
            raise RuntimeError("Expected outer preview <rect x=\"16\" .../> in source SVG")

    target_group = '<g transform="rotate(-10 256 256)">'
    if target_group not in svg:
        raise RuntimeError(f"Expected {target_group} in source SVG")

    wrapped_open = (
        f'<g transform="translate(256 256) scale({scale:.4f}) translate({-cx:.2f} {-cy:.2f})">\n'
        f"  {target_group}"
    )
    svg = svg.replace(target_group, wrapped_open, 1)
    if "</svg>" not in svg:
        raise RuntimeError("Missing closing </svg> tag")
    svg = svg.replace("</svg>", "  </g>\n</svg>", 1)
    return svg


def render_svg_via_swift(svg_text: str, out_png: Path, size: int, opaque: bool, work_dir: Path) -> None:
    swift_file = work_dir / "render_svg.swift"
    if not swift_file.exists():
        swift_file.write_text(SWIFT_SVG_RENDERER, encoding="utf-8")

    svg_file = work_dir / f"{out_png.stem}.svg"
    svg_file.write_text(svg_text, encoding="utf-8")

    cmd = ["swift", str(swift_file), str(svg_file), str(out_png), str(size)]
    if opaque:
        cmd.append("opaque")
    subprocess.run(cmd, check=True)


def downscale_premultiplied_rgba(img_rgba: Image.Image, target_size: int) -> Image.Image:
    """Downscale straight-alpha RGBA cleanly via premultiplied channels to avoid dark edge bleed."""
    src = img_rgba.convert("RGBA")
    w, h = src.size
    r, g, b, a = src.split()
    a_bytes = a.tobytes()

    def premul(ch_bytes: bytes) -> bytes:
        out = bytearray(len(ch_bytes))
        for i, val in enumerate(ch_bytes):
            alpha = a_bytes[i]
            out[i] = (val * alpha + 127) // 255
        return bytes(out)

    pr = Image.frombytes("L", (w, h), premul(r.tobytes())).resize((target_size, target_size), Image.Resampling.LANCZOS)
    pg = Image.frombytes("L", (w, h), premul(g.tobytes())).resize((target_size, target_size), Image.Resampling.LANCZOS)
    pb = Image.frombytes("L", (w, h), premul(b.tobytes())).resize((target_size, target_size), Image.Resampling.LANCZOS)
    pa = a.resize((target_size, target_size), Image.Resampling.LANCZOS)

    pa_bytes = pa.tobytes()

    def unpremul(ch_bytes: bytes) -> bytes:
        out = bytearray(len(ch_bytes))
        for i, val in enumerate(ch_bytes):
            alpha = pa_bytes[i]
            if alpha == 0:
                out[i] = 0
            else:
                v = (val * 255 + alpha // 2) // alpha
                out[i] = 255 if v > 255 else v
        return bytes(out)

    ur = Image.frombytes("L", (target_size, target_size), unpremul(pr.tobytes()))
    ug = Image.frombytes("L", (target_size, target_size), unpremul(pg.tobytes()))
    ub = Image.frombytes("L", (target_size, target_size), unpremul(pb.tobytes()))
    return Image.merge("RGBA", (ur, ug, ub, pa))


def make_squircle_mask(size: int, corner_ratio: float = 0.2237) -> Image.Image:
    big = size * 2
    mask = Image.new("L", (big, big), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [0, 0, big - 1, big - 1],
        radius=int(round(big * corner_ratio)),
        fill=255,
    )
    return mask.resize((size, size), Image.Resampling.LANCZOS)


def export_icons(svg_path: Path, app_icons_dir: Path, hero_path: Path, preview_dir: Path | None = None) -> None:
    raw_svg = svg_path.read_text(encoding="utf-8")
    appicon_svg = preprocess_svg(raw_svg, full_bleed=True, scale=0.92, cx=268.0, cy=251.0)
    logo_svg = preprocess_svg(raw_svg, full_bleed=False, scale=0.88, cx=268.0, cy=251.0)

    with tempfile.TemporaryDirectory() as tmp:
        tmp_dir = Path(tmp)
        appicon_master_png = tmp_dir / "appicon_2048.png"
        logo_master_png = tmp_dir / "logo_2048.png"

        render_svg_via_swift(appicon_svg, appicon_master_png, RENDER_SIZE, opaque=True, work_dir=tmp_dir)
        render_svg_via_swift(logo_svg, logo_master_png, RENDER_SIZE, opaque=False, work_dir=tmp_dir)

        bg_base = Image.new("RGBA", (RENDER_SIZE, RENDER_SIZE), CREAM_BG_RGB + (255,))
        master_rgba = Image.open(appicon_master_png).convert("RGBA")
        master_rgb = Image.alpha_composite(bg_base, master_rgba).convert("RGB")

        app_icons_dir.mkdir(parents=True, exist_ok=True)
        for fname, px in ICON_SIZES.items():
            out_img = master_rgb.resize((px, px), Image.Resampling.LANCZOS).convert("RGB")
            dest = app_icons_dir / fname
            out_img.save(dest, format="PNG", optimize=True)
            print(f"exported {fname} ({px}x{px} {out_img.mode})")

        logo_2048 = Image.open(logo_master_png).convert("RGBA")
        hero_512 = downscale_premultiplied_rgba(logo_2048, 512)
        hero_path.parent.mkdir(parents=True, exist_ok=True)
        hero_512.save(hero_path, format="PNG", optimize=True)
        print(f"exported {hero_path.relative_to(ROOT)} (512x512 {hero_512.mode})")

        if preview_dir is not None:
            preview_dir.mkdir(parents=True, exist_ok=True)
            sheet = Image.new("RGB", (1120, 440), (24, 28, 38))
            sq_512 = master_rgb.resize((320, 320), Image.Resampling.LANCZOS).convert("RGBA")
            sheet.paste(sq_512, (48, 60), make_squircle_mask(320))
            light_panel = Image.new("RGB", (680, 320), (235, 238, 245))
            sheet.paste(light_panel, (400, 60))
            for x_off, sz in [(440, 152), (640, 120), (808, 80), (936, 40)]:
                tile = master_rgb.resize((sz, sz), Image.Resampling.LANCZOS).convert("RGBA")
                sheet.paste(tile, (x_off, 60 + (320 - sz) // 2), make_squircle_mask(sz))
            preview_path = preview_dir / "biliview_icon_springboard_preview.png"
            sheet.save(preview_path, format="PNG", optimize=True)
            print(f"exported preview {preview_path}")


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate BiliView iOS AppIcons and README logo from B3 SVG.")
    parser.add_argument("--svg", type=Path, default=SVG_SOURCE, help="Path to source SVG")
    parser.add_argument("--apply", action="store_true", help="Export AppIcons and docs/assets/biliview_logo.png (default action)")
    parser.add_argument("--preview-dir", type=Path, help="Optional directory to write SpringBoard scale preview")
    args = parser.parse_args()

    export_icons(args.svg, APP_ICONS_DIR, HERO_LOGO_PATH, preview_dir=args.preview_dir)


if __name__ == "__main__":
    main()
