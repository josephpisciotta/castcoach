#!/usr/bin/env python3
"""Generates the addon's textures as uncompressed 32-bit TGA files.

The shapes are white with an anti-aliased alpha edge; the addon tints them at
runtime and stretches them with nine-slice margins, so one small texture
serves every card, pill and bar. Standard library only.

    python3 tools/make_media.py
"""

import math
import os
import struct

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "CastCoach", "Media")
SS = 4  # supersampling factor per axis


def write_tga(path, width, height, pixel):
    """pixel(x, y) -> (r, g, b, a) floats in 0..1; y = 0 is the top row."""
    header = struct.pack(
        "<BBBHHBHHHHBB",
        0,  # id length
        0,  # no colour map
        2,  # uncompressed true colour
        0, 0, 0,  # colour map spec
        0, 0,  # origin
        width, height,
        32,  # bits per pixel
        0x08,  # 8 alpha bits, bottom-left origin
    )
    rows = []
    for y in range(height - 1, -1, -1):  # bottom row first
        row = bytearray()
        for x in range(width):
            r, g, b, a = pixel(x, y)
            row += bytes((
                max(0, min(255, round(b * 255))),
                max(0, min(255, round(g * 255))),
                max(0, min(255, round(r * 255))),
                max(0, min(255, round(a * 255))),
            ))
        rows.append(bytes(row))
    with open(path, "wb") as f:
        f.write(header)
        f.write(b"".join(rows))


def coverage(inside, x, y):
    """Fraction of the pixel (x, y) covered by the shape."""
    hits = 0
    for sy in range(SS):
        for sx in range(SS):
            if inside(x + (sx + 0.5) / SS, y + (sy + 0.5) / SS):
                hits += 1
    return hits / (SS * SS)


def rounded_rect(width, height, radius, inset=0.0):
    def inside(px, py):
        x0, y0, x1, y1 = inset, inset, width - inset, height - inset
        if px < x0 or px > x1 or py < y0 or py > y1:
            return False
        r = max(radius - inset, 0)
        cx = min(max(px, x0 + r), x1 - r)
        cy = min(max(py, y0 + r), y1 - r)
        return math.hypot(px - cx, py - cy) <= r
    return inside


def white(alpha):
    return (1.0, 1.0, 1.0, alpha)


def card(size=32, radius=10):
    shape = rounded_rect(size, size, radius)
    return lambda x, y: white(coverage(shape, x, y))


def ring(size=32, radius=10, thickness=1.0):
    outer = rounded_rect(size, size, radius)
    inner = rounded_rect(size, size, radius, inset=thickness)
    return lambda x, y: white(max(0.0, coverage(outer, x, y) - coverage(inner, x, y)))


def dot(size=16):
    c = size / 2
    shape = lambda px, py: math.hypot(px - c, py - c) <= c - 0.5
    return lambda x, y: white(coverage(shape, x, y))


def icon(size=64):
    """Green tile with three dark rising bars: a small stats glyph."""
    tile = rounded_rect(size, size, 14)
    bars = [(16, 36, 24, 48), (28, 26, 36, 48), (40, 16, 48, 48)]

    def in_bar(px, py):
        for x0, y0, x1, y1 in bars:
            r = (x1 - x0) / 2
            cy = min(max(py, y0 + r), y1 - r)
            if x0 <= px <= x1 and math.hypot(px - (x0 + r), py - cy) <= r:
                return True
        return False

    green = (0x1E / 255, 0xD7 / 255, 0x60 / 255)
    ink = (0x12 / 255, 0x12 / 255, 0x12 / 255)

    def pixel(x, y):
        alpha = coverage(tile, x, y)
        t = coverage(in_bar, x, y)
        r = green[0] * (1 - t) + ink[0] * t
        g = green[1] * (1 - t) + ink[1] * t
        b = green[2] * (1 - t) + ink[2] * t
        return (r, g, b, alpha)

    return pixel


def main():
    os.makedirs(OUT, exist_ok=True)
    write_tga(os.path.join(OUT, "card.tga"), 32, 32, card(32, 8))
    write_tga(os.path.join(OUT, "ring.tga"), 32, 32, ring(32, 8, 1.0))
    write_tga(os.path.join(OUT, "pill.tga"), 32, 32, card(32, 16))
    write_tga(os.path.join(OUT, "bar.tga"), 8, 8, card(8, 3))
    write_tga(os.path.join(OUT, "dot.tga"), 16, 16, dot(16))
    write_tga(os.path.join(OUT, "icon.tga"), 64, 64, icon(64))
    for name in sorted(os.listdir(OUT)):
        print(name, os.path.getsize(os.path.join(OUT, name)), "bytes")


if __name__ == "__main__":
    main()
