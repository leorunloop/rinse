#!/usr/bin/env python3
"""根据 design/icon-spec.md（A 纸规格）生成 1024 PNG 与 AppIcon.icns。

生成规则：
1. design/exports/icon-A-paper-1024.png 为 1024x1024 完整正方形底图（不烘焙圆角）。
2. design/exports/AppIcon.iconset/ 按 macOS 824x824 squircle 模板裁剪并按 §4 执行小尺寸降级。
3. 使用系统 iconutil 打包输出 apps/macos/Resources/AppIcon.icns。
"""

from __future__ import annotations

import math
import subprocess
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
EXPORT_DIR = ROOT / "design" / "exports"
ICONSET_DIR = EXPORT_DIR / "AppIcon.iconset"
OUTPUT_ICNS = ROOT / "apps" / "macos" / "Resources" / "AppIcon.icns"

BG_PAPER = (0xF7, 0xF4, 0xEE, 255)
INK_BLACK = (0x16, 0x18, 0x1A, 255)
WATER_TEAL = (0x8F, 0xD9, 0xD3, 255)


def draw_arc_band(
    size: int,
    center_radius: float,
    stroke_width: float,
    start_deg: float,
    end_deg: float,
    color: tuple[int, int, int, int],
    round_caps: bool = False,
) -> Image.Image:
    """用超采样平滑栅格化圆弧，支持平头切口（butt）或圆头（round）。"""
    scale = 4
    hi = size * scale
    cx = hi / 2.0
    cy = hi / 2.0
    r_mid = center_radius * (hi / 1024.0)
    half_w = (stroke_width * (hi / 1024.0)) / 2.0
    r_out = r_mid + half_w
    r_in = max(0.0, r_mid - half_w)

    # 统一转换到 [0, 360) 扫掠角（y 向下：0°=3点钟，90°=6点钟，顺时针增大）
    s = start_deg % 360.0
    e = end_deg % 360.0
    sweep = (e - s) % 360.0
    if sweep == 0:
        sweep = 360.0

    steps = max(256, int(sweep * 3))
    outer_pts = []
    inner_pts = []
    for i in range(steps + 1):
        ang = math.radians(s + sweep * (i / steps))
        ca, sa = math.cos(ang), math.sin(ang)
        outer_pts.append((cx + r_out * ca, cy + r_out * sa))
        inner_pts.append((cx + r_in * ca, cy + r_in * sa))

    layer = Image.new("RGBA", (hi, hi), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    poly = outer_pts + list(reversed(inner_pts))
    draw.polygon(poly, fill=color)

    if round_caps and half_w > 0:
        for deg in (s, s + sweep):
            ang = math.radians(deg)
            px = cx + r_mid * math.cos(ang)
            py = cy + r_mid * math.sin(ang)
            draw.ellipse(
                (px - half_w, py - half_w, px + half_w, py + half_w),
                fill=color,
            )

    return layer.resize((size, size), Image.Resampling.LANCZOS)


def render_square_artwork(px: int) -> Image.Image:
    """按 §3 / §4 规格绘制正方形图标底图（不含圆角）。"""
    canvas = Image.new("RGBA", (px, px), BG_PAPER)

    if px >= 256:
        ring_width = 44.0
        gap_deg = 34.0
        waterline_width = 26.0
        show_waterline = True
    elif px >= 128:
        ring_width = 48.0
        gap_deg = 34.0
        waterline_width = 42.0  # 128px 下相当于 +2px 抗锯齿补偿
        show_waterline = True
    elif px >= 64:
        ring_width = 72.0
        gap_deg = 34.0
        waterline_width = 0.0
        show_waterline = False
    else:
        ring_width = 96.0
        gap_deg = 36.0
        waterline_width = 0.0
        show_waterline = False

    ring_outer_radius = 310.0
    ring_center_radius = ring_outer_radius - ring_width / 2.0
    start_deg = 90.0 + gap_deg / 2.0
    end_deg = 90.0 - gap_deg / 2.0

    ring_layer = draw_arc_band(
        px,
        center_radius=ring_center_radius,
        stroke_width=ring_width,
        start_deg=start_deg,
        end_deg=end_deg,
        color=INK_BLACK,
        round_caps=False,
    )
    canvas.alpha_composite(ring_layer)

    if show_waterline:
        waterline_outer = 226.0
        waterline_center = waterline_outer - waterline_width / 2.0
        waterline_layer = draw_arc_band(
            px,
            center_radius=waterline_center,
            stroke_width=waterline_width,
            start_deg=-15.0,
            end_deg=195.0,
            color=WATER_TEAL,
            round_caps=True,
        )
        canvas.alpha_composite(waterline_layer)

    return canvas


def squircle_mask(px: int) -> Image.Image:
    """生成 macOS HIG 风格圆角矩形模板蒙版（外框 824/1024，平滑超椭圆角）。"""
    scale = 4
    hi = px * scale
    half_box = hi * (824.0 / 1024.0) / 2.0
    cx = hi / 2.0
    cy = hi / 2.0
    # 超椭圆指数 n≈5 接近 macOS 连续圆角曲线
    n = 5.0
    pts = []
    steps = 720
    for i in range(steps):
        t = (2.0 * math.pi * i) / steps
        ct, st = math.cos(t), math.sin(t)
        x = cx + math.copysign(abs(ct) ** (2.0 / n), ct) * half_box
        y = cy + math.copysign(abs(st) ** (2.0 / n), st) * half_box
        pts.append((x, y))

    mask = Image.new("L", (hi, hi), 0)
    ImageDraw.Draw(mask).polygon(pts, fill=255)
    return mask.resize((px, px), Image.Resampling.LANCZOS)


def render_macos_icon(px: int) -> Image.Image:
    """打包成带 macOS 圆角与柔和微投影的 iconset 切片。"""
    square = render_square_artwork(px)
    mask = squircle_mask(px)

    tile = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    tile.paste(square, (0, 0), mask)

    if px < 32:
        return tile

    shadow_alpha = mask.point(lambda p: int(p * 0.16))
    shadow = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    shadow_fill = Image.new("RGBA", (px, px), (20, 22, 24, 255))
    shadow.paste(shadow_fill, (0, max(1, round(px * 0.012))), shadow_alpha)
    blur_radius = max(0.8, px * 0.014)
    shadow = shadow.filter(ImageFilter.GaussianBlur(radius=blur_radius))

    out = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    out.alpha_composite(shadow)
    out.alpha_composite(tile)
    return out


def main() -> None:
    EXPORT_DIR.mkdir(parents=True, exist_ok=True)
    ICONSET_DIR.mkdir(parents=True, exist_ok=True)
    OUTPUT_ICNS.parent.mkdir(parents=True, exist_ok=True)

    # 1. 输出不带圆角的 1024 原图
    square_1024 = render_square_artwork(1024)
    square_1024.save(EXPORT_DIR / "icon-A-paper-1024.png", format="PNG")

    # 2. 输出 Apple iconset 标准 10 张切片
    specs = [
        ("icon_16x16.png", 16),
        ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32),
        ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128),
        ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256),
        ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512),
        ("icon_512x512@2x.png", 1024),
    ]
    for filename, size in specs:
        render_macos_icon(size).save(ICONSET_DIR / filename, format="PNG")

    # 3. 打包为 AppIcon.icns
    subprocess.run(
        ["iconutil", "-c", "icns", str(ICONSET_DIR), "-o", str(OUTPUT_ICNS)],
        check=True,
    )
    print(f"Generated {OUTPUT_ICNS}")


if __name__ == "__main__":
    main()
