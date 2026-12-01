"""MicroAstra "Aperture Star" mark: single source of geometry for every export.

The mark lives on a 100 x 100 grid:
  * two opposing aperture arcs share one ring (Micro arc = teal, Cosmic arc = violet);
  * a graduated scale of five ticks grows inside the Micro arc (small to large);
  * a concave four-point focal star sits at the optical centre;
  * a single particle dot rests in the lower-right aperture gap.
No external dependencies. Every exporter (SVG, Android vector, PNG) reads from here.
"""
import json
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TOKENS = json.loads((ROOT / "design/tokens.json").read_text())
PAL = TOKENS["palette"]

CENTER = (50.0, 50.0)
RING_R = 34.0
RING_W = 8.0
MICRO_ARC = (100.0, 230.0)    # degrees, y-down, clockwise
COSMIC_ARC = (280.0, 410.0)
TICK_ANGLES = (120.0, 140.0, 160.0, 180.0, 200.0)
TICK_OUTER = 27.0
TICK_LENGTHS = (2.5, 3.5, 4.5, 5.5, 6.5)
TICK_W = 2.2
STAR_ARM = 17.0
STAR_INNER = 3.2
DOT_ANGLE = 75.0
DOT_R = 3.6

# Colour roles per variant: (micro arc, cosmic arc, ticks, star, dot, background or None)
VARIANTS = {
    "dark": (PAL["microDark"], PAL["cosmicDark"], PAL["haze"], PAL["lumen"], PAL["microDark"], None),
    "light": (PAL["microLight"], PAL["cosmicLight"], PAL["slate"], PAL["ink"], PAL["microLight"], None),
    "monochrome": ("#FFFFFF",) * 5 + (None,),
    "icon": (PAL["microDark"], PAL["cosmicDark"], PAL["haze"], PAL["lumen"], PAL["microDark"], PAL["abyss"]),
}


def polar(angle, radius):
    a = math.radians(angle)
    return CENTER[0] + radius * math.cos(a), CENTER[1] + radius * math.sin(a)


def star_points():
    pts = []
    for i in range(8):
        angle = -90 + i * 45
        pts.append(polar(angle, STAR_ARM if i % 2 == 0 else STAR_INNER))
    return pts


def ticks():
    return [(polar(a, TICK_OUTER), polar(a, TICK_OUTER - l)) for a, l in zip(TICK_ANGLES, TICK_LENGTHS)]


def f(v):
    s = f"{v:.2f}".rstrip("0").rstrip(".")
    return "0" if s == "-0" else s


def arc_path(span):
    (x0, y0), (x1, y1) = polar(span[0], RING_R), polar(span[1], RING_R)
    large = 1 if (span[1] - span[0]) > 180 else 0
    return f"M{f(x0)},{f(y0)} A{f(RING_R)},{f(RING_R)} 0 {large} 1 {f(x1)},{f(y1)}"


def star_path():
    p = star_points()
    return "M" + " L".join(f"{f(x)},{f(y)}" for x, y in p) + " Z"


def tick_path():
    return " ".join(f"M{f(a[0])},{f(a[1])} L{f(b[0])},{f(b[1])}" for a, b in ticks())


def dot_center():
    return polar(DOT_ANGLE, RING_R)


def svg(variant):
    micro, cosmic, tick, star, dot, bg = VARIANTS[variant]
    dx, dy = dot_center()
    body = []
    if bg:
        body.append(f'<rect width="100" height="100" fill="{bg}"/>')
    body += [
        f'<path d="{arc_path(MICRO_ARC)}" fill="none" stroke="{micro}" stroke-width="{f(RING_W)}" stroke-linecap="round"/>',
        f'<path d="{arc_path(COSMIC_ARC)}" fill="none" stroke="{cosmic}" stroke-width="{f(RING_W)}" stroke-linecap="round"/>',
        f'<path d="{tick_path()}" fill="none" stroke="{tick}" stroke-width="{f(TICK_W)}" stroke-linecap="round"/>',
        f'<path d="{star_path()}" fill="{star}"/>',
        f'<circle cx="{f(dx)}" cy="{f(dy)}" r="{f(DOT_R)}" fill="{dot}"/>',
    ]
    title = "<title>MicroAstra Aperture Star mark</title>"
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" role="img">{title}' + "".join(body) + "</svg>\n"


def lockup(variant):
    micro, cosmic, tick, star, dot, _ = VARIANTS[variant]
    text = PAL["lumen"] if variant == "dark" else PAL["ink"]
    mark = svg(variant).split('role="img">', 1)[1].rsplit("</svg>", 1)[0]
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 100" role="img">'
        f'<g>{mark}</g>'
        f'<text x="116" y="64" fill="{text}" font-family="-apple-system, Roboto, system-ui, sans-serif" font-size="40" letter-spacing="0.5">'
        '<tspan font-weight="300">Micro</tspan><tspan font-weight="700">Astra</tspan></text>'
        "</svg>\n"
    )


def android_vector(monochrome=False):
    """Adaptive-icon foreground (108dp canvas, 66dp safe zone): mark scaled 0.62 and centred."""
    s = 0.62
    t = f((108 - 100 * s) / 2)
    body = "\n".join(_vector_paths(VARIANTS["monochrome" if monochrome else "dark"], "    "))
    return (
        '<?xml version="1.0" encoding="utf-8"?>\n' + HEADER +
        '<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">\n'
        f'  <group android:scaleX="{s}" android:scaleY="{s}" android:translateX="{t}" android:translateY="{t}">\n'
        + body + "\n  </group>\n</vector>\n"
    )

def _vector_paths(colours, indent, named=False):
    micro, cosmic, tick, star, dot = colours[:5]
    dx, dy = dot_center()
    dot_path = f"M{f(dx - DOT_R)},{f(dy)} a{f(DOT_R)},{f(DOT_R)} 0 1 0 {f(2 * DOT_R)},0 a{f(DOT_R)},{f(DOT_R)} 0 1 0 {f(-2 * DOT_R)},0 Z"
    pivot = 'android:pivotX="50" android:pivotY="50"'
    sw = f'android:strokeWidth="{f(RING_W)}" android:strokeLineCap="round"'
    if not named:
        return [
            f'{indent}<path android:pathData="{arc_path(MICRO_ARC)}" android:strokeColor="{micro}" {sw}/>',
            f'{indent}<path android:pathData="{arc_path(COSMIC_ARC)}" android:strokeColor="{cosmic}" {sw}/>',
            f'{indent}<path android:pathData="{tick_path()}" android:strokeColor="{tick}" android:strokeWidth="{f(TICK_W)}" android:strokeLineCap="round"/>',
            f'{indent}<path android:pathData="{star_path()}" android:fillColor="{star}"/>',
            f'{indent}<path android:pathData="{dot_path}" android:fillColor="{dot}"/>',
        ]
    return [
        f'{indent}<group android:name="micro" {pivot}><path android:pathData="{arc_path(MICRO_ARC)}" android:strokeColor="{micro}" {sw}/></group>',
        f'{indent}<group android:name="cosmic" {pivot}><path android:pathData="{arc_path(COSMIC_ARC)}" android:strokeColor="{cosmic}" {sw}/></group>',
        f'{indent}<path android:name="ticks" android:strokeAlpha="0" android:pathData="{tick_path()}" android:strokeColor="{tick}" android:strokeWidth="{f(TICK_W)}" android:strokeLineCap="round"/>',
        f'{indent}<group android:name="star" {pivot} android:scaleX="0" android:scaleY="0"><path android:pathData="{star_path()}" android:fillColor="{star}"/><path android:pathData="{dot_path}" android:fillColor="{dot}"/></group>',
    ]


HEADER = "<!-- Generated by design/generate_icons.py from design/brand_geometry.py. Do not edit by hand. -->\n"


def android_launch_mark():
    """Static dark mark at 1:1 for the pre-Android-12 launch window background."""
    body = "\n".join(_vector_paths(VARIANTS["dark"], "  "))
    return ('<?xml version="1.0" encoding="utf-8"?>\n' + HEADER +
            '<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="160dp" android:height="160dp" android:viewportWidth="100" android:viewportHeight="100">\n'
            + body + "\n</vector>\n")


def android_splash():
    """Android 12+ animated splash icon: aperture arcs converge, scale fades in, focal star ignites (900 ms)."""
    s = 0.62
    t = f((108 - 100 * s) / 2)
    body = "\n".join(_vector_paths(VARIANTS["dark"], "          ", named=True))

    def anim(target, objs):
        return (f'  <target android:name="{target}">\n    <aapt:attr name="android:animation">\n      <set>\n'
                + "".join(f"        {o}\n" for o in objs) + "      </set>\n    </aapt:attr>\n  </target>\n")
    dec = 'android:interpolator="@android:interpolator/decelerate_cubic"'
    over = 'android:interpolator="@android:interpolator/overshoot"'
    return ('<?xml version="1.0" encoding="utf-8"?>\n' + HEADER +
            '<animated-vector xmlns:android="http://schemas.android.com/apk/res/android" xmlns:aapt="http://schemas.android.com/aapt">\n'
            '  <aapt:attr name="android:drawable">\n'
            '    <vector android:width="288dp" android:height="288dp" android:viewportWidth="108" android:viewportHeight="108">\n'
            f'      <group android:scaleX="{s}" android:scaleY="{s}" android:translateX="{t}" android:translateY="{t}">\n'
            + body + "\n      </group>\n    </vector>\n  </aapt:attr>\n"
            + anim("micro", [f'<objectAnimator android:valueType="floatType" android:propertyName="rotation" android:valueFrom="-140" android:valueTo="0" android:duration="700" {dec}/>'])
            + anim("cosmic", [f'<objectAnimator android:valueType="floatType" android:propertyName="rotation" android:valueFrom="140" android:valueTo="0" android:duration="700" {dec}/>'])
            + anim("ticks", ['<objectAnimator android:valueType="floatType" android:propertyName="strokeAlpha" android:valueFrom="0" android:valueTo="1" android:startOffset="350" android:duration="350"/>'])
            + anim("star", [f'<objectAnimator android:valueType="floatType" android:propertyName="scaleX" android:valueFrom="0" android:valueTo="1" android:startOffset="500" android:duration="400" {over}/>',
                            f'<objectAnimator android:valueType="floatType" android:propertyName="scaleY" android:valueFrom="0" android:valueTo="1" android:startOffset="500" android:duration="400" {over}/>'])
            + "</animated-vector>\n")
