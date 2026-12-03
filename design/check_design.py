"""MicroAstra brand system checks (run in CI after design/generate_icons.py).

1. WCAG 2.x contrast for every text/background pairing the apps use (>= 4.5:1).
2. Opaque 1024px iOS AppIcon and transparent LaunchMark rasters.
3. Committed vector exports (SVG logos, Android icon/launch/splash vectors) equal the geometry source.
4. Android (Kotlin, colors.xml) and iOS (Swift) tokens stay in sync with design/tokens.json.
Visual device legibility and screen-reader behaviour are verified separately, not here.
"""
import re
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import brand_geometry as g  # noqa: E402

root = g.ROOT
t = g.PAL
failures = []


def check(ok, message):
    print(("ok   " if ok else "FAIL ") + message)
    if not ok:
        failures.append(message)


def lum(hexstr):
    v = [int(hexstr[i:i + 2], 16) / 255 for i in (1, 3, 5)]
    return sum(a * b for a, b in zip((.2126, .7152, .0722), [(x / 12.92 if x <= .04045 else ((x + .055) / 1.055) ** 2.4) for x in v]))


def ratio(a, b):
    x, y = sorted([lum(t[a]), lum(t[b])])
    return (y + .05) / (x + .05)


# 1. Contrast: (foreground, background) pairs used for text in both themes.
for a, b in [("lumen", "abyss"), ("lumen", "nebula"), ("haze", "abyss"), ("haze", "nebula"), ("microDark", "abyss"),
             ("cosmicDark", "abyss"), ("cosmicDark", "nebula"), ("abyss", "microDark"), ("abyss", "cosmicDark"),
             ("ink", "mist"), ("slate", "mist"), ("slate", "white"), ("microLight", "mist"), ("microLight", "white"),
             ("cosmicLight", "white"), ("white", "microLight"), ("white", "cosmicLight"),
             ("microDark", "nebula"), ("lumen", "void"), ("haze", "void"), ("cosmicLight", "mist"), ("slate", "mist")]:
    r = ratio(a, b)
    check(r >= 4.5, f"contrast {a}/{b}: {r:.2f}:1")

# 1b. Composited surfaces used by the redesign (WCAG AA 4.5:1 for text), checked in both themes.
def blend(fg_hex, alpha, bg_hex):
    f = [int(fg_hex[i:i + 2], 16) for i in (1, 3, 5)]
    b = [int(bg_hex[i:i + 2], 16) for i in (1, 3, 5)]
    return "#" + "".join(f"{round(fc * alpha + bc * (1 - alpha)):02X}" for fc, bc in zip(f, b))
def hex_ratio(a, b):
    def l(h):
        def c(v):
            v /= 255
            return v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4
        r_, g_, b_ = (int(h[i:i + 2], 16) for i in (1, 3, 5))
        return 0.2126 * c(r_) + 0.7152 * c(g_) + 0.0722 * c(b_)
    x, y = sorted((l(a), l(b)), reverse=True)
    return (x + 0.05) / (y + 0.05)
for label, fg, bg in [
    ("safety banner text, dark", "#FDF3C7", blend("#FCD34D", 0.16, t["abyss"])),
    ("safety banner text, light", "#3D2200", blend("#8A4C00", 0.10, t["mist"])),
    ("caution chip text, dark", "#FCD34D", blend("#FCD34D", 0.16, t["nebula"])),
    ("caution chip text, light", "#8A4C00", blend("#8A4C00", 0.12, t["white"])),
    ("micro chip text, light", t["microLight"], blend(t["microLight"], 0.12, t["white"])),
    ("cosmic chip text, light", t["cosmicLight"], blend(t["cosmicLight"], 0.12, t["white"])),
    ("micro chip text, dark", t["microDark"], blend(t["microDark"], 0.16, t["nebula"])),
    ("cosmic chip text, dark", t["cosmicDark"], blend(t["cosmicDark"], 0.16, t["nebula"])),
    # Worst case: overlays drawn on a white image. All overlay labels sit on an 85% black scrim; badge chips add their 16% tint.
    ("viewer caption over scrim on white image", "#FFFFFF", blend("#000000", 0.85, "#FFFFFF")),
    ("viewer badge (caution) over scrim", "#FCD34D", blend("#FCD34D", 0.16, blend("#000000", 0.85, "#FFFFFF"))),
    ("viewer badge (micro) over scrim", t["microDark"], blend(t["microDark"], 0.16, blend("#000000", 0.85, "#FFFFFF"))),
    ("viewer badge (cosmic) over scrim", t["cosmicDark"], blend(t["cosmicDark"], 0.16, blend("#000000", 0.85, "#FFFFFF"))),
    ("selected segment label, dark", t["abyss"], t["microDark"]),
    ("selected segment label, light", "#FFFFFF", t["microLight"]),
]:
    r = hex_ratio(fg, bg)
    check(r >= 4.5, f"contrast {label}: {r:.2f}:1")

# 1c. Appearance follows the system: no forced light/dark override anywhere in either app.
ios_src = "".join(p_.read_text() for p_ in (root / "ios").rglob("*") if p_.suffix in (".swift", ".plist", ".pbxproj"))
android_src = "".join(p_.read_text() for p_ in (root / "android/app/src/main").rglob("*") if p_.suffix in (".kt", ".xml"))
check(not re.search(r"preferredColorScheme|UIUserInterfaceStyle|overrideUserInterfaceStyle", ios_src), "iOS follows the system appearance (no override)")
check(not re.search(r"setDefaultNightMode|forceDarkAllowed|isSystemInDarkTheme\(\)\s*&&\s*false", android_src), "Android follows the system appearance (no override)")

# 2. Rasters.
icon = (root / "ios/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png").read_bytes()
check(icon[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack(">IIBBBBB", icon[16:29]) == (1024, 1024, 8, 2, 0, 0, 0),
      "AppIcon is an opaque 1024px RGB PNG")
for factor in (1, 2, 3):
    p = root / f"ios/App/Assets.xcassets/LaunchMark.imageset/LaunchMark@{factor}x.png"
    ok = p.exists() and struct.unpack(">IIBBBBB", p.read_bytes()[16:29]) == (144 * factor, 144 * factor, 8, 6, 0, 0, 0)
    check(ok, f"LaunchMark@{factor}x is a {144 * factor}px RGBA PNG")

# 3. Vector exports match the geometry source.
expected = {f"design/logo/focal-eye-{v}.svg": g.svg(v) for v in ("dark", "light", "monochrome", "icon")}
expected.update({f"design/logo/lockup-horizontal-{v}.svg": g.lockup(v) for v in ("dark", "light")})
res = "android/app/src/main/res/drawable/"
expected.update({res + "ic_launcher_foreground.xml": g.android_vector(), res + "ic_launcher_monochrome.xml": g.android_vector(True),
                 res + "launch_mark.xml": g.android_launch_mark(), res + "splash_animated.xml": g.android_splash()})
for rel, text in expected.items():
    p = root / rel
    check(p.exists() and p.read_text() == text, f"{rel} matches design/brand_geometry.py (run generate_icons.py --sync)")

# 4. Platform token parity.
kotlin = (root / "android/app/src/main/java/com/microastra/foundation/BrandTokens.kt").read_text()
swift = (root / "ios/Sources/BrandTokens.swift").read_text()
colors_xml = (root / "android/app/src/main/res/values/colors.xml").read_text()
for name, value in t.items():
    snake = re.sub(r"([A-Z])", r"_\1", name).upper()
    hexv = value[1:].upper()
    check(re.search(rf"const val {snake} = 0xFF{hexv}L", kotlin) is not None, f"Kotlin BrandPalette.{snake} = {value}")
    check(re.search(rf"static let {name}: UInt32 = 0x{hexv}\b", swift) is not None, f"Swift BrandPalette.{name} = {value}")
check(f'<color name="brand_abyss">{t["abyss"]}</color>' in colors_xml, "Android colors.xml brand_abyss matches tokens")
launch_bg = (root / "ios/App/Assets.xcassets/LaunchBackground.colorset/Contents.json").read_text()
check(all(f'"0x{t["abyss"][i:i + 2]}"' in launch_bg for i in (1, 3, 5)), "iOS LaunchBackground colour set matches abyss")


def num(v):
    return f"{v:g}"


geometry = {"AXIS_Y": ("axisY", g.AXIS_Y), "CELL_X": ("cellX", g.CELL_X), "CELL_R": ("cellRadius", g.CELL_R),
            "CELL_W": ("cellWidth", g.CELL_W), "NUCLEUS_R": ("nucleusRadius", g.NUCLEUS_R), "LENS_X": ("lensX", g.LENS_X),
            "LENS_H": ("lensHalfHeight", g.LENS_H), "LENS_T": ("lensHalfThickness", g.LENS_T), "LENS_W": ("lensWidth", g.LENS_W),
            "LENS_FILL": ("lensFill", g.LENS_FILL), "STAR_X": ("starX", g.STAR_X), "STAR_ARM": ("starArm", g.STAR_ARM),
            "STAR_INNER": ("starInner", g.STAR_INNER), "RAY_W": ("rayWidth", g.RAY_W)}
for k_name, (s_name, value) in geometry.items():
    kv = re.search(rf"const val {k_name} = ([0-9.]+)f", kotlin)
    sv = re.search(rf"static let {s_name} = ([0-9.]+)", swift)
    check(kv is not None and float(kv.group(1)) == value and sv is not None and float(sv.group(1)) == value,
          f"geometry {k_name}/{s_name} = {num(value)} on both platforms")
offsets_k = re.search(r"RAY_OFFSETS = floatArrayOf\(([^)]*)\)", kotlin)
offsets_s = re.search(r"rayOffsets: \[Double\] = \[([^\]]*)\]", swift)
want = [float(v) for v in g.RAY_OFFSETS]
check(offsets_k is not None and [float(v.strip().rstrip("f")) for v in offsets_k.group(1).split(",")] == want
      and offsets_s is not None and [float(v) for v in offsets_s.group(1).split(",")] == want,
      f"ray offsets {want} on both platforms")
check(all(abs(o) < g.LENS_H for o in g.RAY_OFFSETS), "every ray crosses the lens inside its outline")
motion = g.TOKENS["motion"]
for k_name, s_name, key in [("LAUNCH_TOTAL_MS", "launchTotalMs", "launchTotalMs"), ("SCREEN_TRANSITION_MS", "screenTransitionMs", "screenTransitionMs"),
                            ("CELL_MS", "cellMs", "cellMs"), ("RAYS_MS", "raysMs", "raysMs"), ("LENS_MS", "lensMs", "lensMs"),
                            ("FOCUS_MS", "focusMs", "focusMs"), ("STAR_IGNITE_MS", "starIgniteMs", "starIgniteMs")]:
    check(f"const val {k_name} = {motion[key]}" in kotlin and f"static let {s_name} = {float(motion[key])}" in swift,
          f"motion {key} = {motion[key]} ms on both platforms")
check(max(end for end in (s + d for s, d in g.SPLASH.values())) <= 1000, "Android 12 splash animation finishes within 1 s")

# Camera layout (PR 17 audit): while a camera runs, the live preview and the capture control share one screen that
# does not scroll. Source-level guard; the CI screenshots and device testing confirm the rendered result.
def between(text, start, end):
    i = text.find(start)
    j = text.find(end, i + len(start)) if i >= 0 else -1
    return text[i:j] if i >= 0 and j > i else ""
ios_flow = (root / "ios/Sources/CaptureFlow.swift").read_text()
cam_ios = between(ios_flow, "private struct CameraScreen: View {", "struct CameraPreview")
check("CameraPreview(" in cam_ios and "ShutterButton(" in cam_ios and "ScrollView" not in cam_ios and ".frame(height: CaptureLayout.bar)" in cam_ios,
      "iOS instrument camera layout: preview and shutter bar together, no scrolling")
android_flow = (root / "android/app/src/main/java/com/microastra/foundation/CaptureFlow.kt").read_text()
cam_android = between(android_flow, "private fun CameraScreen(", "// MARK: Result")
check("TextureView(" in cam_android and "ShutterButton(" in cam_android and "verticalScroll" not in cam_android and "CaptureLayout.BAR.dp" in cam_android,
      "Android instrument camera layout: preview and shutter bar together, no scrolling")
# Sun safety (mock-up 05): the Telescope camera starts only through the Sun check, which is reset for every session.
for name, flow in (("iOS", ios_flow), ("Android", android_flow)):
    check("CameraStartGate.needsSunCheck(instrument)" in flow and "CameraStartGate.canStart(instrument, sunConfirmed" in flow
          and "sunConfirmed = true" in flow and "sunConfirmed = false" in flow, f"{name} Telescope camera starts only after the per-session Sun check")
main_kt = (root / "android/app/src/main/java/com/microastra/foundation/MainActivity.kt").read_text()
check("InstrumentFlow(Instrument.valueOf(current)" in main_kt and "ScreenScaffold(current" in main_kt, "Android instrument screens are not wrapped in an outer scroll")
lab = (root / "validation/b17/CameraLab.swift").read_text()
cam_lab = between(lab, "private func cameraScreen(", "private var showManual")
check("LivePreview(" in cam_lab and "captureBar(" in cam_lab and "ScrollView" not in cam_lab and "LabShutter(" in between(lab, "private func captureBar(", "private func manualPanel("),
      "Camera Lab camera layout: live preview and shutter together, no scrolling")
hooks = between(lab, "private let preview: (layout: Bool, manual: Bool) = {", "}()")
check("#if targetEnvironment(simulator)" in hooks and "return (false, false)" in hooks, "Camera Lab layout preview hook compiled out of device builds")
check(between(ios_flow, "enum FlowPreview {", "struct InstrumentFlow").count("#if DEBUG && targetEnvironment(simulator)") == 2,
      "iOS flow preview hooks are simulator debug only")
check('BuildConfig.DEBUG&&intent?.getBooleanExtra("microastra.cameraLayoutPreview"' in main_kt
      and 'if(BuildConfig.DEBUG) intent?.getStringExtra("microastra.previewRoute")' in main_kt, "Android flow preview hooks are debug only")
check("Synthetic test pattern · not a capture" in ios_flow and "Synthetic test pattern · not a capture" in android_flow,
      "Synthetic result preview is labelled on both platforms")

if failures:
    sys.exit(f"{len(failures)} design check(s) failed")
print("Brand tokens, contrast, rasters and vector exports passed; visual device legibility not tested here.")
