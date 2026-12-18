#!/usr/bin/env python3
"""Generate a 1024x1024 R50 Rapid app icon using only the Python standard library."""

from __future__ import annotations

import math
import os
import struct
import sys
import zlib


SIZE = 1024


def clamp(value: float, lo: float = 0.0, hi: float = 1.0) -> float:
    return lo if value < lo else hi if value > hi else value


def mix(a: tuple[float, float, float], b: tuple[float, float, float], t: float) -> tuple[float, float, float]:
    t = clamp(t)
    return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t)


def smoothstep(edge0: float, edge1: float, x: float) -> float:
    t = clamp((x - edge0) / (edge1 - edge0))
    return t * t * (3.0 - 2.0 * t)


def point_in_poly(x: float, y: float, poly: list[tuple[float, float]]) -> bool:
    inside = False
    j = len(poly) - 1
    for i, (xi, yi) in enumerate(poly):
        xj, yj = poly[j]
        intersects = ((yi > y) != (yj > y)) and (x < (xj - xi) * (y - yi) / ((yj - yi) or 1e-9) + xi)
        if intersects:
            inside = not inside
        j = i
    return inside


def dist_to_segment(px: float, py: float, ax: float, ay: float, bx: float, by: float) -> float:
    vx, vy = bx - ax, by - ay
    wx, wy = px - ax, py - ay
    length2 = vx * vx + vy * vy
    t = 0.0 if length2 == 0 else clamp((wx * vx + wy * vy) / length2)
    dx, dy = px - (ax + t * vx), py - (ay + t * vy)
    return math.hypot(dx, dy)


def lightning_coverage(x: float, y: float) -> float:
    # Sharp bolt centered slightly above the optical axis.
    poly = [
        (548, 292),
        (468, 508),
        (522, 508),
        (476, 732),
        (612, 468),
        (548, 468),
        (598, 292),
    ]
    if point_in_poly(x, y, poly):
        return 1.0
    # Soft edge so the glyph stays crisp without looking aliased.
    nearest = min(
        dist_to_segment(x, y, poly[i][0], poly[i][1], poly[(i + 1) % len(poly)][0], poly[(i + 1) % len(poly)][1])
        for i in range(len(poly))
    )
    return 1.0 - smoothstep(0.6, 2.4, nearest)


def wifi_coverage(x: float, y: float) -> float:
    cx, cy = 512.0, 690.0
    dx, dy = x - cx, y - cy
    radius = math.hypot(dx, dy)
    if dy > 18:
        return 0.0
    angle = math.degrees(math.atan2(-dy, dx))
    if angle < 28 or angle > 152:
        return 0.0
    coverage = 0.0
    for ring, width in ((78, 11), (128, 11), (178, 11)):
        coverage = max(coverage, 1.0 - smoothstep(width * 0.35, width, abs(radius - ring)))
    if radius < 16:
        coverage = max(coverage, 1.0 - smoothstep(10, 16, radius))
    return coverage


def render() -> bytes:
    pixels = bytearray(SIZE * SIZE * 4)
    cx = cy = 511.5
    for y in range(SIZE):
        for x in range(SIZE):
            dx = x - cx
            dy = y - cy
            radius = math.hypot(dx, dy)
            angle = math.atan2(dy, dx)

            # Obsidian canvas with a faint vignette.
            vignette = clamp(radius / 740.0)
            color = mix((0.055, 0.058, 0.068), (0.012, 0.013, 0.016), vignette)

            # Outer brushed-metal bezel.
            if 338 <= radius <= 468:
                brush = 0.5 + 0.5 * math.sin(angle * 42.0 + radius * 0.035)
                metal = mix((0.18, 0.19, 0.22), (0.62, 0.64, 0.68), 0.35 + 0.45 * brush)
                shade = 0.55 + 0.45 * math.cos(angle - 0.7)
                metal = (metal[0] * shade, metal[1] * shade, metal[2] * shade)
                edge = min(smoothstep(338, 352, radius), 1.0 - smoothstep(454, 468, radius))
                color = mix(color, metal, edge)

            # Recessed inner barrel.
            if 250 <= radius <= 338:
                barrel = mix((0.07, 0.075, 0.085), (0.16, 0.17, 0.19), (radius - 250) / 88.0)
                color = mix(color, barrel, 0.92)

            # Canon-inspired crimson accent ring.
            crimson = abs(radius - 292)
            if crimson < 16:
                glow = 1.0 - smoothstep(7.0, 16.0, crimson)
                accent = mix((0.55, 0.05, 0.07), (0.90, 0.15, 0.16), 0.55 + 0.45 * math.cos(angle - 0.4))
                color = mix(color, accent, glow)

            # Glass lens with a cool specular highlight.
            if radius <= 248:
                glass = mix((0.04, 0.07, 0.10), (0.10, 0.16, 0.22), 1.0 - radius / 248.0)
                spec = math.exp(-(((x - 430) ** 2) / 18000.0 + ((y - 400) ** 2) / 14000.0))
                glass = mix(glass, (0.72, 0.80, 0.88), spec * 0.55)
                color = mix(color, glass, 0.96)

            # Fine concentric machining marks inside the glass.
            if 70 <= radius <= 230:
                ring = abs(math.sin(radius * 0.42))
                if ring > 0.92:
                    color = mix(color, (0.28, 0.32, 0.36), 0.18)

            bolt = lightning_coverage(x + 0.5, y + 0.5)
            if bolt > 0:
                color = mix(color, (0.97, 0.97, 0.98), bolt)

            wifi = wifi_coverage(x + 0.5, y + 0.5)
            if wifi > 0:
                color = mix(color, (0.90, 0.18, 0.20), wifi * 0.95)

            # Full-bleed square. iOS applies the home-screen mask.
            i = (y * SIZE + x) * 4
            pixels[i] = int(clamp(color[0]) * 255 + 0.5)
            pixels[i + 1] = int(clamp(color[1]) * 255 + 0.5)
            pixels[i + 2] = int(clamp(color[2]) * 255 + 0.5)
            pixels[i + 3] = 255
    return bytes(pixels)


def png_chunk(tag: bytes, data: bytes) -> bytes:
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)


def write_png(path: str, rgba: bytes) -> None:
    raw = bytearray()
    stride = SIZE * 4
    for y in range(SIZE):
        raw.append(0)
        raw.extend(rgba[y * stride : (y + 1) * stride])
    ihdr = struct.pack(">IIBBBBB", SIZE, SIZE, 8, 6, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + png_chunk(b"IHDR", ihdr) + png_chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + png_chunk(b"IEND", b"")
    directory = os.path.dirname(path)
    if directory:
        os.makedirs(directory, exist_ok=True)
    with open(path, "wb") as handle:
        handle.write(png)


def default_output() -> str:
    root = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
    return os.path.join(root, "App", "R50Rapid", "Assets.xcassets", "AppIcon.appiconset", "AppIcon.png")


def main() -> int:
    output = sys.argv[1] if len(sys.argv) > 1 else default_output()
    write_png(output, render())
    size = os.path.getsize(output)
    print(f"Wrote {output} ({size} bytes, {SIZE}x{SIZE})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
