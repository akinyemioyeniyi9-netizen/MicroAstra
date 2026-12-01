"""Deterministic MicroAstra raster and vector exports. Standard library only.

  python3 design/generate_icons.py          -> opaque iOS 1024px AppIcon, launch marks, 32-128px samples
  python3 design/generate_icons.py --sync   -> also rewrites committed SVG and Android vector exports

Rasters are git-ignored and regenerated in CI. Vectors are committed and verified by check_design.py.
"""
import binascii
import math
import struct
import sys
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import brand_geometry as g  # noqa: E402

ROOT = g.ROOT


def rgb(hexstr):
    return tuple(int(hexstr[i:i + 2], 16) for i in (1, 3, 5))


def chunk(tag, payload):
    return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", binascii.crc32(tag + payload) & 0xFFFFFFFF)


def png(n, pixels, alpha):
    raw = bytearray()
    stride = 4 if alpha else 3
    for y in range(n):
        raw.append(0)
        raw += pixels[y * n * stride:(y + 1) * n * stride]
    colour_type = 6 if alpha else 2
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", n, n, 8, colour_type, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))


def _arc_sdf(span):
    a0, a1 = span
    r, hw = g.RING_R, g.RING_W / 2
    e0, e1 = g.polar(a0, r), g.polar(a1, r)

    def d(x, y):
        dx, dy = x - g.CENTER[0], y - g.CENTER[1]
        ang = math.degrees(math.atan2(dy, dx)) % 360
        rel = (ang - a0) % 360
        if rel <= a1 - a0:
            return abs(math.hypot(dx, dy) - r) - hw
        return min(math.hypot(x - e0[0], y - e0[1]), math.hypot(x - e1[0], y - e1[1])) - hw
    return d


def _segment_sdf(a, b, hw):
    ax, ay = a
    bx, by = b
    vx, vy = bx - ax, by - ay
    vv = vx * vx + vy * vy

    def d(x, y):
        t = max(0.0, min(1.0, ((x - ax) * vx + (y - ay) * vy) / vv))
        return math.hypot(x - ax - t * vx, y - ay - t * vy) - hw
    return d


def _polygon_sdf(pts):
    edges = list(zip(pts, pts[1:] + pts[:1]))

    def d(x, y):
        best = float("inf")
        inside = False
        for (x1, y1), (x2, y2) in edges:
            vx, vy = x2 - x1, y2 - y1
            t = max(0.0, min(1.0, ((x - x1) * vx + (y - y1) * vy) / (vx * vx + vy * vy)))
            best = min(best, math.hypot(x - x1 - t * vx, y - y1 - t * vy))
            if (y1 > y) != (y2 > y) and x < x1 + (y - y1) * vx / (y2 - y1):
                inside = not inside
        return -best if inside else best
    return d


def _circle_sdf(c, r):
    return lambda x, y: math.hypot(x - c[0], y - c[1]) - r


def layers(variant):
    micro, cosmic, tick, star, dot, _ = g.VARIANTS[variant]
    out = [(_arc_sdf(g.MICRO_ARC), rgb(micro), (10, 10, 90, 90)),
           (_arc_sdf(g.COSMIC_ARC), rgb(cosmic), (10, 10, 90, 90))]
    for a, b in g.ticks():
        box = (min(a[0], b[0]) - 2, min(a[1], b[1]) - 2, max(a[0], b[0]) + 2, max(a[1], b[1]) + 2)
        out.append((_segment_sdf(a, b, g.TICK_W / 2), rgb(tick), box))
    s = g.STAR_ARM + 1
    out.append((_polygon_sdf(g.star_points()), rgb(star), (50 - s, 50 - s, 50 + s, 50 + s)))
    c = g.dot_center()
    out.append((_circle_sdf(c, g.DOT_R), rgb(dot), (c[0] - 5, c[1] - 5, c[0] + 5, c[1] + 5)))
    return out


def render(n, variant="icon", mark_fraction=0.7, background=None, alpha=False, glow=None):
    """Render the mark centred at mark_fraction of an n x n canvas, optionally over a radial glow."""
    bg = rgb(background or g.PAL["abyss"])
    stride = 4 if alpha else 3
    base = bytes(bg) + (b"\x00" if alpha else b"")
    px = bytearray(base * (n * n))
    if glow and not alpha:
        hi = rgb(glow)
        for y in range(n):
            for x in range(n):
                t = max(0.0, 1 - math.hypot(x + 0.5 - n / 2, y + 0.5 - n / 2) / (n * 0.62)) ** 2
                i = (y * n + x) * 3
                px[i:i + 3] = bytes(int(round(b * (1 - t) + h * t)) for b, h in zip(bg, hi))
    scale = n * mark_fraction / 100.0          # pixels per mark unit
    offset = n * (1 - mark_fraction) / 2
    for sdf, colour, (x0, y0, x1, y1) in layers(variant):
        px0, py0 = max(0, int(offset + x0 * scale)), max(0, int(offset + y0 * scale))
        px1, py1 = min(n, int(offset + x1 * scale) + 2), min(n, int(offset + y1 * scale) + 2)
        for py in range(py0, py1):
            my = (py + 0.5 - offset) / scale
            row = py * n * stride
            for pxx in range(px0, px1):
                mx = (pxx + 0.5 - offset) / scale
                cov = 0.5 - sdf(mx, my) * scale
                if cov <= 0:
                    continue
                cov = min(1.0, cov)
                i = row + pxx * stride
                for c in range(3):
                    px[i + c] = int(round(px[i + c] * (1 - cov) + colour[c] * cov))
                if alpha:
                    px[i + 3] = max(px[i + 3], int(round(255 * cov)))
    return png(n, px, alpha)


def sync_vectors():
    logo = ROOT / "design/logo"
    logo.mkdir(exist_ok=True)
    for v in ("dark", "light", "monochrome", "icon"):
        (logo / f"aperture-star-{v}.svg").write_text(g.svg(v))
    for v in ("dark", "light"):
        (logo / f"lockup-horizontal-{v}.svg").write_text(g.lockup(v))
    res = ROOT / "android/app/src/main/res/drawable"
    (res / "ic_launcher_foreground.xml").write_text(g.android_vector())
    (res / "ic_launcher_monochrome.xml").write_text(g.android_vector(monochrome=True))
    (res / "launch_mark.xml").write_text(g.android_launch_mark())
    (res / "splash_animated.xml").write_text(g.android_splash())


def main():
    if "--sync" in sys.argv:
        sync_vectors()
    icon = ROOT / "ios/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
    icon.write_bytes(render(1024, glow=g.PAL["nebula"]))
    launch = ROOT / "ios/App/Assets.xcassets/LaunchMark.imageset"
    for factor in (1, 2, 3):
        # Transparent mark only; the launch background colour comes from the LaunchBackground colour set.
        (launch / f"LaunchMark@{factor}x.png").write_bytes(render(96 * factor, "dark", 1.0, alpha=True))
    out = ROOT / "design/generated"
    out.mkdir(exist_ok=True)
    for n in (32, 48, 64, 128):
        (out / f"icon-{n}.png").write_bytes(render(n, glow=g.PAL["nebula"]))
    (out / "mark-light-512.png").write_bytes(render(512, "light", 0.8, background=g.PAL["mist"]))


if __name__ == "__main__":
    main()
