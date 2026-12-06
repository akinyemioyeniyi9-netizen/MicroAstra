"""Writes shared/conformance/sky_logic.json: B25 wording, map projection, sensor attitude and location rules,
computed here independently of the app code. Both apps' tests must reproduce every value.

Run: python3 validation/b25/sky_logic_fixture.py
"""
import json
import math
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
POINTS = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]


def rnd(v):
    """Round half away from zero, as Kotlin roundToInt and Swift .rounded() do for these values."""
    return int(math.floor(abs(v) + 0.5)) * (1 if v >= 0 else -1)


def r6(v):
    return math.floor(v * 1e6 + 0.5) / 1e6 + 0.0


def direction(az):
    return POINTS[rnd((az % 360) / 22.5) % 16]


def position(az, alt):
    if alt < 0:
        return f"below the horizon, {direction(az)}"
    return f"{rnd(alt)}° up, {direction(az)} ({rnd(az % 360) % 360}°)"


def project(az, alt):
    if alt < 0:
        return None
    r = (90 - min(alt, 90)) / 90
    a = math.radians(az)
    return [r6(-r * math.sin(a)), r6(-r * math.cos(a))]


def pointing(east, north, up, decl):
    n = math.sqrt(east * east + north * north + up * up)
    az = 0.0 if math.hypot(east, north) < 1e-9 * n else (math.degrees(math.atan2(east, north)) + decl) % 360
    return [r6(az), r6(math.degrees(math.asin(max(-1, min(1, up / n)))))]


def radius(acc):
    return None if acc < 0 or acc > 30 else max(8.0, acc + 5)


def place(lat, lon):
    if abs(lat) > 90 or abs(lon) > 180:
        return None
    return [rnd(lat * 10) / 10 + 0.0, rnd(lon * 10) / 10 + 0.0]


def parse(text):
    parts = [p for p in re.split(r"[,;\s]+", text.strip()) if p]
    if len(parts) != 2:
        return None
    try:
        lat, lon = float(parts[0]), float(parts[1])
    except ValueError:
        return None
    return place(lat, lon)


def place_text(p):
    lat, lon = p
    return f"{abs(lat):.1f}°{'N' if lat >= 0 else 'S'}, {abs(lon):.1f}°{'E' if lon >= 0 else 'W'}"


def main():
    s = 1 / math.sqrt(2)
    android = [  # row-major device-to-world (x east, y north, z up)
        ("portrait, facing north, upright", [1, 0, 0, 0, 0, -1, 0, 1, 0], 0.0),
        ("flat, screen up (camera to the ground)", [1, 0, 0, 0, 1, 0, 0, 0, 1], 0.0),
        ("portrait facing east, tilted 45 degrees up", [0, -s, -s, -1, 0, 0, 0, s, -s], 0.0),
        ("portrait facing north with 3 degrees east declination", [1, 0, 0, 0, 0, -1, 0, 1, 0], 3.0),
    ]
    ios = [  # row-major reference-to-device, reference x true north, y west, z up
        ("portrait, facing north, upright", [0, -1, 0, 0, 0, 1, -1, 0, 0]),
        ("portrait, facing west, upright", [1, 0, 0, 0, 0, 1, 0, -1, 0]),
        ("flat, screen up (camera to the ground)", [0, -1, 0, 1, 0, 0, 0, 0, 1]),
    ]
    f = {
        "purpose": "B25 sky wording, map projection, camera direction from sensor attitude, compass radius and "
                   "location rules. Android (SkyLogic.kt) and iOS (SkyLogic.swift) must both pass. Computed "
                   "independently by validation/b25/sky_logic_fixture.py.",
        "direction": [{"azimuth": a, "expected": direction(a)} for a in (0, 11.2, 11.3, 45, 100, 191.25, 348.7, 359.9, -10)],
        "position": [{"azimuth": a, "altitude": h, "expected": position(a, h)}
                     for a, h in ((0, 45), (226.4, 23.6), (359.7, 10.2), (90, -3), (180.5, 89.6))],
        "magnitude": [{"value": v, "expected": f"mag {v:.1f}"} for v in (-1.44, 0.03, 2.0, -12.7)],
        "messages": {
            "sun_warning": {"separation": 17.6, "expected": "The Sun is up, about 18° from where the phone points. Turn away from the Sun. Nothing is identified near it."},
            "identified": {"name": "Jupiter", "magnitude": -2.43, "azimuth": 247.1, "altitude": 43.7, "radius": 10.0,
                           "expected": "Brightest catalogued object within 10° of where the phone points: Jupiter (mag -2.4, " + position(247.1, 43.7) + "). The phone's compass can be off by that much, so check by eye."},
            "ambiguous": {"names": ["Capella", "Vega", "Deneb", "Altair", "Polaris"], "radius": 15.0,
                          "expected": "Several objects of similar brightness within 15°: Capella, Vega, Deneb, Altair. Not identified."},
            "nothing": {"radius": 8.0, "expected": "No catalogued object brighter than magnitude 4.5 within 8° of where the phone points."},
        },
        "project": [{"azimuth": a, "altitude": h, "expected": project(a, h)}
                    for a, h in ((0, 90), (0, 0), (90, 0), (180, 45), (270, 30), (45, -1), (123.4, 67.8))],
        "dot": [{"magnitude": m, "expected": r6(min(max(0.022 - 0.0035 * m, 0.006), 0.03))} for m in (-1.44, 0, 2, 4.5, 6)],
        "android_pointing": [{"name": n, "matrix": m, "declination": d,
                              "expected": pointing(-m[2], -m[5], -m[8], d)} for n, m, d in android],
        "ios_pointing": [{"name": n, "matrix": m, "expected": pointing(m[7], -m[6], -m[8], 0.0)} for n, m in ios],
        "radius": [{"accuracy": a, "expected": radius(a)} for a in (-1, 0, 2, 5, 10, 20, 30, 31)],
        "android_accuracy": [{"status": st, "expected": e} for st, e in ((3, 5.0), (2, 10.0), (1, 20.0), (0, -1.0), (-1, -1.0))],
        "parse": [{"text": t, "expected": parse(t)}
                  for t in ("51.5072, -0.1276", "51.5072 -0.1276", " -33.87 ; 151.21 ", "91, 0", "0, 181", "51.5", "", "abc, 1", "-0.04, -0.04")],
    }
    for c in f["parse"]:
        c["text_expected"] = place_text(c["expected"]) if c["expected"] else None
    for c in f["android_pointing"] + f["ios_pointing"]:
        assert c["expected"] is not None
    (ROOT / "shared/conformance/sky_logic.json").write_text(json.dumps(f, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
