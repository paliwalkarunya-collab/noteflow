#!/usr/bin/env python3
"""Generate crisp, supersampled PNG and SVG PWA icons for NoteFlow Web Reader."""

import math
import os
import struct
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ICONS_DIR = os.path.join(ROOT, "icons")


def write_png(path: str, width: int, height: int, rgba_bytes: bytes) -> None:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return (
            struct.pack(">I", len(data))
            + tag
            + data
            + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        )

    raw_rows = bytearray()
    stride = width * 4
    for y in range(height):
        raw_rows.append(0)
        start = y * stride
        raw_rows.extend(rgba_bytes[start : start + stride])

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    idat = zlib.compress(bytes(raw_rows), level=9)
    png = (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", idat)
        + chunk(b"IEND", b"")
    )
    with open(path, "wb") as f:
        f.write(png)


def sd_rounded_rect(px: float, py: float, cx: float, cy: float, hw: float, hh: float, r: float) -> float:
    dx = abs(px - cx) - (hw - r)
    dy = abs(py - cy) - (hh - r)
    outside = math.hypot(max(dx, 0.0), max(dy, 0.0))
    inside = min(max(dx, dy), 0.0)
    return outside + inside - r


def sd_segment(px: float, py: float, ax: float, ay: float, bx: float, by: float) -> float:
    vx = bx - ax
    vy = by - ay
    wx = px - ax
    wy = py - ay
    len_sq = vx * vx + vy * vy
    t = 0.0 if len_sq == 0.0 else max(0.0, min(1.0, (wx * vx + wy * vy) / len_sq))
    cx = ax + t * vx
    cy = ay + t * vy
    return math.hypot(px - cx, py - cy)


def blend(dst: tuple[float, float, float, float], src: tuple[float, float, float], alpha: float) -> tuple[float, float, float, float]:
    a = max(0.0, min(1.0, alpha))
    r = dst[0] * (1.0 - a) + src[0] * a
    g = dst[1] * (1.0 - a) + src[1] * a
    b = dst[2] * (1.0 - a) + src[2] * a
    out_a = min(1.0, dst[3] + a * (1.0 - dst[3]))
    return (r, g, b, out_a)


def render_icon(size: int, maskable: bool) -> bytes:
    """Render an anti-aliased NoteFlow Reader icon at `size x size`."""
    buf = bytearray(size * size * 4)
    scale = 0.74 if maskable else 0.90
    aa = 1.15 / size

    bg_outer = (17.0, 17.0, 19.0)       # #111113 deep ink charcoal
    card_fill = (247.0, 246.0, 243.0)   # #F7F6F3 warm paper bone
    spine_tint = (232.0, 230.0, 224.0)  # subtle warm spine
    ink_line = (47.0, 52.0, 55.0)       # #2F3437 charcoal ink
    muted_line = (182.0, 179.0, 172.0)  # soft paper rule
    accent_blue = (47.0, 93.0, 140.0)   # #2F5D8C NoteFlow accent

    for y in range(size):
        ny = (y + 0.5) / size
        for x in range(size):
            nx = (x + 0.5) / size
            col = (bg_outer[0], bg_outer[1], bg_outer[2], 1.0)

            if not maskable:
                # Transparent outside rounded app-icon silhouette
                d_bg = sd_rounded_rect(nx, ny, 0.5, 0.5, 0.48, 0.48, 0.11)
                bg_alpha = max(0.0, min(1.0, 0.5 - d_bg / aa))
                col = (bg_outer[0], bg_outer[1], bg_outer[2], bg_alpha)
                if bg_alpha <= 0.001:
                    idx = (y * size + x) * 4
                    buf[idx : idx + 4] = bytes((0, 0, 0, 0))
                    continue

            # Map into icon safe coordinate space [-0.5, 0.5]
            ux = (nx - 0.5) / scale + 0.5
            uy = (ny - 0.5) / scale + 0.5

            # Outer warm-paper notebook page
            d_page = sd_rounded_rect(ux, uy, 0.5, 0.5, 0.29, 0.34, 0.055)
            page_alpha = max(0.0, min(1.0, 0.5 - d_page / (aa / scale)))
            if page_alpha > 0.0:
                col = blend(col, card_fill, page_alpha)

                # Left binding strip inside notebook
                if ux < 0.315:
                    d_spine = max(d_page, ux - 0.315)
                    sp_a = max(0.0, min(1.0, 0.5 - d_spine / (aa / scale)))
                    col = blend(col, spine_tint, sp_a)

                # Vertical binding rule
                d_rule = abs(ux - 0.315) - 0.008
                d_rule = max(d_rule, d_page + 0.004)
                rule_a = max(0.0, min(1.0, 0.5 - d_rule / (aa / scale)))
                if rule_a > 0.0:
                    col = blend(col, muted_line, rule_a)

            # Editorial text rules on upper half of notebook
            for ly, lx2 in ((0.33, 0.69), (0.41, 0.64), (0.49, 0.56)):
                d_line = sd_segment(ux, uy, 0.385, ly, lx2, ly) - 0.015
                la = max(0.0, min(1.0, 0.5 - d_line / (aa / scale)))
                if la > 0.0:
                    col = blend(col, ink_line if ly == 0.33 else muted_line, la)

            # Accent audio waveform bars on lower-right inside page
            bars = (
                (0.41, 0.045),
                (0.47, 0.085),
                (0.53, 0.115),
                (0.59, 0.072),
                (0.65, 0.042),
            )
            bar_cy = 0.64
            for bx, half_h in bars:
                d_bar = sd_segment(ux, uy, bx, bar_cy - half_h, bx, bar_cy + half_h) - 0.017
                ba = max(0.0, min(1.0, 0.5 - d_bar / (aa / scale)))
                if ba > 0.0:
                    col = blend(col, accent_blue, ba)

            idx = (y * size + x) * 4
            buf[idx] = max(0, min(255, round(col[0])))
            buf[idx + 1] = max(0, min(255, round(col[1])))
            buf[idx + 2] = max(0, min(255, round(col[2])))
            buf[idx + 3] = max(0, min(255, round(col[3] * 255.0)))

    return bytes(buf)


def main() -> None:
    os.makedirs(ICONS_DIR, exist_ok=True)
    svg = """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128" fill="none">
  <rect x="4" y="4" width="120" height="120" rx="28" fill="#111113"/>
  <rect x="29" y="22" width="70" height="84" rx="8" fill="#F7F6F3"/>
  <path d="M44 22v84" stroke="#D6D3CB" stroke-width="2.5"/>
  <path d="M54 44h33" stroke="#2F3437" stroke-width="4.5" stroke-linecap="round"/>
  <path d="M54 55h27" stroke="#B6B3AC" stroke-width="4" stroke-linecap="round"/>
  <path d="M54 66h19" stroke="#B6B3AC" stroke-width="4" stroke-linecap="round"/>
  <path d="M56 80v9M63 75v19M70 71v27M77 77v15M84 80v9" stroke="#2F5D8C" stroke-width="4.2" stroke-linecap="round"/>
</svg>
"""
    with open(os.path.join(ICONS_DIR, "icon.svg"), "w", encoding="utf-8") as f:
        f.write(svg)

    targets = [
        ("icon-192.png", 192, False),
        ("icon-512.png", 512, False),
        ("icon-maskable-512.png", 512, True),
        ("apple-touch-icon.png", 180, True),
    ]
    for filename, sz, maskable in targets:
        pixels = render_icon(sz, maskable=maskable)
        out_path = os.path.join(ICONS_DIR, filename)
        write_png(out_path, sz, sz, pixels)
        print(f"Wrote {out_path} ({sz}x{sz}, maskable={maskable})")

    # Write a 32x32 PNG-wrapped favicon.ico at reader_web root so /favicon.ico never 404s
    fav_pixels = render_icon(32, maskable=False)
    fav_png_path = os.path.join(ICONS_DIR, "favicon-32.png")
    write_png(fav_png_path, 32, 32, fav_pixels)
    with open(fav_png_path, "rb") as f:
        png_data = f.read()
    ico_header = struct.pack("<HHH", 0, 1, 1)
    ico_entry = struct.pack("<BBBBHHII", 32, 32, 0, 0, 1, 32, len(png_data), 6 + 16)
    ico_path = os.path.join(ROOT, "favicon.ico")
    with open(ico_path, "wb") as f:
        f.write(ico_header + ico_entry + png_data)
    print(f"Wrote {ico_path} (32x32 ICO)")


if __name__ == "__main__":
    main()
