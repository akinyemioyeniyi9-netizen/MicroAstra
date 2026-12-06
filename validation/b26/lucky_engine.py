"""B26 host access to the engine's lucky imaging, and a synthetic planet generator.

A frame is a banded disc (a stand-in for a planet) blurred by a known number of 3x3 box passes (a stand-in for
seeing), shifted by whole pixels and given uniform noise. These test the algorithm against known blur and shift;
they are not optics, not atmosphere and not a device result.

Run as a script to regenerate shared/conformance/engine_lucky.json, which the Android and iOS binding tests both
run.
"""
import ctypes
import hashlib
import json
import math
import os
import random
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = ROOT / "shared" / "conformance" / "engine_lucky.json"
MA_OK, MA_INVALID_ARGUMENT, MA_AMBIGUOUS = 0, 1, 7
ABI = 1
MAX_FRAMES = 32
MARGIN = 52


class Frame(ctypes.Structure):
    _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32), ("width", ctypes.c_uint32),
                ("height", ctypes.c_uint32), ("pixel_format", ctypes.c_uint32), ("colour_space", ctypes.c_uint32),
                ("row_stride_bytes", ctypes.c_size_t), ("buffer_size_bytes", ctypes.c_size_t),
                ("data", ctypes.c_void_p), ("timestamp_ns", ctypes.c_int64), ("calibration_valid", ctypes.c_uint32)]


class LuckyInfo(ctypes.Structure):
    _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32), ("frame_count", ctypes.c_uint32),
                ("width", ctypes.c_uint32), ("height", ctypes.c_uint32), ("reference_frame", ctypes.c_uint32),
                ("selected_mask", ctypes.c_uint32), ("stacked_mask", ctypes.c_uint32),
                ("sharpness", ctypes.c_double * MAX_FRAMES), ("dx", ctypes.c_int32 * MAX_FRAMES),
                ("dy", ctypes.c_int32 * MAX_FRAMES), ("reference_noise", ctypes.c_double),
                ("stack_noise", ctypes.c_double)]


def engine_path():
    value = os.environ.get("MICROASTRA_CORE_LIB")
    return Path(value) if value else None


class Engine:
    def __init__(self, path):
        self.lib = ctypes.CDLL(str(path))
        self.lib.ma_lucky_stack_gray8.restype = ctypes.c_uint32
        self.ctx = ctypes.c_void_p()
        assert self.lib.ma_context_create(ctypes.byref(self.ctx)) == MA_OK

    def close(self):
        self.lib.ma_context_destroy(self.ctx)

    def lucky(self, frames, width, height, keep_percent):
        bufs = [(ctypes.c_uint8 * len(p)).from_buffer_copy(bytes(p)) for p in frames]
        views = [Frame(ctypes.sizeof(Frame), ABI, width, height, 1, 1, width, len(p), ctypes.cast(b, ctypes.c_void_p),
                       -1, 0) for p, b in zip(frames, bufs)]
        ptrs = (ctypes.POINTER(Frame) * len(views))(*[ctypes.pointer(v) for v in views])
        out = (ctypes.c_uint8 * max(1, (width - 2 * MARGIN) * (height - 2 * MARGIN)))()
        info = LuckyInfo()
        info.struct_size, info.abi_version = ctypes.sizeof(LuckyInfo), ABI
        status = self.lib.ma_lucky_stack_gray8(self.ctx, ptrs, len(views), keep_percent, out, len(out),
                                               ctypes.byref(info))
        return status, info, bytes(out)


def sharp_planet(width, height, cx, cy, radius=30):
    img = [12.0] * (width * height)
    for y in range(height):
        for x in range(width):
            dx, dy = x - cx, y - cy
            if dx * dx + dy * dy <= radius * radius:
                img[y * width + x] = 150 + 60 * math.sin(dy * 0.55) + 20 * math.cos(dx * 0.3)
    return img


def box_blur(img, width, height, passes):
    for _ in range(passes):
        nxt = list(img)
        for y in range(1, height - 1):
            for x in range(1, width - 1):
                s = 0.0
                for j in (-1, 0, 1):
                    r = (y + j) * width + x
                    s += img[r - 1] + img[r] + img[r + 1]
                nxt[y * width + x] = s / 9
        img = nxt
    return img


def quantise(img, noise, rng):
    return bytes(max(0, min(255, int(round(v + (rng.uniform(-noise, noise) if noise else 0))))) for v in img)


def shifted(img, width, height, sx, sy, fill=12.0):
    """img moved by (sx, sy) whole pixels; uncovered pixels take the sky level."""
    out = [fill] * (width * height)
    for y in range(max(0, sy), min(height, height + sy)):
        row, src = y * width, (y - sy) * width - sx
        for x in range(max(0, sx), min(width, width + sx)):
            out[row + x] = img[src + x]
    return out


class Planets:
    """Blurred centred discs, cached per blur, then shifted: the same as rendering each frame directly while the
    disc stays clear of the blur border."""

    def __init__(self, width, height):
        self.width, self.height = width, height
        self.sharp = sharp_planet(width, height, width // 2, height // 2)
        self.blurred = {}

    def frame(self, sx, sy, blur, noise, rng):
        if blur not in self.blurred:
            self.blurred[blur] = box_blur(self.sharp, self.width, self.height, blur)
        return quantise(shifted(self.blurred[blur], self.width, self.height, sx, sy), noise, rng)

    def truth(self, sx, sy):
        return shifted(self.sharp, self.width, self.height, sx, sy)


def fixture_cases():
    w, h = 176, 160
    planets = Planets(w, h)
    plan = [(2, 4, -3), (0, -6, 5), (1, 19, 2), (3, -2, -8)]
    frames = [planets.frame(sx, sy, b, 5, random.Random(260 + i)).hex() for i, (b, sx, sy) in enumerate(plan)]
    flat = bytes([70] * (w * h)).hex()
    return [{"name": "blurred-shifted-disc", "width": w, "height": h, "keep_percent": 50, "frames_hex": frames},
            {"name": "flat-frames", "width": w, "height": h, "keep_percent": 100, "frames_hex": [flat, flat]}]


def fixture_text(engine):
    cases = []
    for case in fixture_cases():
        frames = [bytes.fromhex(f) for f in case["frames_hex"]]
        status, info, out = engine.lucky(frames, case["width"], case["height"], case["keep_percent"])
        n = len(frames)
        cases.append(dict(case, expected_status={MA_OK: "OK", MA_AMBIGUOUS: "AMBIGUOUS"}[status],
                          expected_reference=info.reference_frame, expected_selected_mask=info.selected_mask,
                          expected_stacked_mask=info.stacked_mask,
                          expected_sharpness=[round(info.sharpness[i], 6) for i in range(n)],
                          expected_dx=[info.dx[i] for i in range(n)], expected_dy=[info.dy[i] for i in range(n)],
                          expected_width=info.width, expected_height=info.height,
                          expected_pixels_sha256=hashlib.sha256(out).hexdigest() if status == MA_OK else None))
    doc = {"schema_version": 1, "generator": "validation/b26/lucky_engine.py",
           "scope": "Synthetic blurred and shifted discs; expected values are the shared C++ engine's own output, "
                    "which both apps must reproduce (sharpness to 1e-6, shifts and masks exactly, stacked pixels by "
                    "SHA-256). Not optics, not atmosphere, not a device result.",
           "status_codes": {"OK": MA_OK, "AMBIGUOUS": MA_AMBIGUOUS}, "cases": cases}
    return json.dumps(doc, indent=1) + "\n"


if __name__ == "__main__":
    e = Engine(engine_path())
    FIXTURE.write_text(fixture_text(e))
    e.close()
    print(f"wrote {FIXTURE.relative_to(ROOT)}")
