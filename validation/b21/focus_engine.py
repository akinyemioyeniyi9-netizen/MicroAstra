"""B21 host access to the engine's focus stacking and a synthetic focus sweep generator.

A synthetic sweep is a non-periodic texture whose three vertical bands are in focus in different
frames (separable Gaussian defocus growing with distance from the in-focus frame), each frame
translated and lightly noised. It tests the algorithm against known truth; it is not optics.

Run as a script to regenerate shared/conformance/engine_focus_stack.json, which the Android and
iOS binding tests both run (they must reproduce the engine output bit for bit).
"""
import ctypes
import hashlib
import json
import math
import os
import random
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = ROOT / "shared" / "conformance" / "engine_focus_stack.json"
MA_OK, MA_INVALID_ARGUMENT = 0, 1
ABI, MAX_FRAMES, BORDER, UNDETERMINED = 1, 16, 20, 255


class Frame(ctypes.Structure):
    _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32), ("width", ctypes.c_uint32),
                ("height", ctypes.c_uint32), ("pixel_format", ctypes.c_uint32), ("colour_space", ctypes.c_uint32),
                ("row_stride_bytes", ctypes.c_size_t), ("buffer_size_bytes", ctypes.c_size_t),
                ("data", ctypes.c_void_p), ("timestamp_ns", ctypes.c_int64), ("calibration_valid", ctypes.c_uint32)]


class FocusInfo(ctypes.Structure):
    _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32), ("frame_count", ctypes.c_uint32),
                ("width", ctypes.c_uint32), ("height", ctypes.c_uint32), ("reference_frame", ctypes.c_uint32),
                ("dx", ctypes.c_int32 * MAX_FRAMES), ("dy", ctypes.c_int32 * MAX_FRAMES),
                ("unaligned_mask", ctypes.c_uint32), ("pixels_from_frame", ctypes.c_uint64 * MAX_FRAMES),
                ("undetermined_pixels", ctypes.c_uint64)]


def engine_path():
    value = os.environ.get("MICROASTRA_CORE_LIB")
    return Path(value) if value else None


class Engine:
    def __init__(self, path):
        self.lib = ctypes.CDLL(str(path))
        self.lib.ma_focus_stack_gray8.restype = ctypes.c_uint32
        self.ctx = ctypes.c_void_p()
        assert self.lib.ma_context_create(ctypes.byref(self.ctx)) == MA_OK

    def close(self):
        self.lib.ma_context_destroy(self.ctx)

    def stack(self, frames, width, height):
        bufs = [(ctypes.c_uint8 * len(f)).from_buffer_copy(bytes(f)) for f in frames]
        views = [Frame(ctypes.sizeof(Frame), ABI, width, height, 1, 1, width, len(f), ctypes.cast(b, ctypes.c_void_p),
                       -1, 0) for f, b in zip(frames, bufs)]
        ptrs = (ctypes.POINTER(Frame) * len(views))(*[ctypes.pointer(v) for v in views])
        n = max(0, (width - 2 * BORDER) * (height - 2 * BORDER))
        out, index = (ctypes.c_uint8 * max(n, 1))(), (ctypes.c_uint8 * max(n, 1))()
        info = FocusInfo()
        info.struct_size, info.abi_version = ctypes.sizeof(FocusInfo), ABI
        status = self.lib.ma_focus_stack_gray8(self.ctx, ptrs, len(frames), out, index, ctypes.c_size_t(n),
                                               ctypes.byref(info))
        return status, info, bytes(out)[:n], bytes(index)[:n]


def _blur(img, w, h, sigma):
    if sigma <= 0:
        return list(img)
    r = int(math.ceil(3 * sigma))
    k = [math.exp(-0.5 * i * i / (sigma * sigma)) for i in range(-r, r + 1)]
    s = sum(k)
    k = [v / s for v in k]
    tmp = [0.0] * (w * h)
    for y in range(h):
        row = img[y * w:(y + 1) * w]
        for x in range(w):
            tmp[y * w + x] = sum(k[i + r] * row[min(w - 1, max(0, x + i))] for i in range(-r, r + 1))
    out = [0.0] * (w * h)
    for y in range(h):
        for x in range(w):
            out[y * w + x] = sum(k[i + r] * tmp[min(h - 1, max(0, y + i)) * w + x] for i in range(-r, r + 1))
    return out


def band_focus(x, w, count):
    """In-focus frame index for scene column x: three vertical bands at 0, mid and last frame."""
    return 0 if x < w // 3 else (count // 2 if x < 2 * w // 3 else count - 1)


def sweep(width, height, count, shifts, seed):
    """Returns (frames, scene, scene_width) where frame_i(x, y) = scene(x - dx_i + 20, y - dy_i + 20)."""
    rng = random.Random(seed)
    sw, sh = width + 40, height + 40
    coarse = _blur([rng.randrange(256) for _ in range(sw * sh)], sw, sh, 3.0)
    scene = [128 + 3.0 * (c - 128) + rng.randrange(81) - 40 for c in coarse]
    levels = {}
    frames = []
    for i in range(count):
        frame = bytearray(width * height)
        for y in range(height):
            for x in range(width):
                sx, sy = x - shifts[i][0] + 20, y - shifts[i][1] + 20
                d = abs(band_focus(sx, sw, count) - i)
                if d not in levels:
                    levels[d] = _blur(scene, sw, sh, 1.6 * d)
                v = levels[d][sy * sw + sx] + rng.randrange(7) - 3
                frame[y * width + x] = max(0, min(255, int(round(v))))
        frames.append(bytes(frame))
    return frames, scene, sw


def fixture_cases():
    w, h, count = 112, 100, 3
    shifts = [(0, 0), (3, -2), (-4, 5)]
    frames, _, _ = sweep(w, h, count, shifts, 2121)
    return [{"name": "three-band-sweep", "width": w, "height": h, "frames_hex": [f.hex() for f in frames],
             "applied_shifts": [list(s) for s in shifts]}]


def fixture_text(engine):
    cases = []
    for case in fixture_cases():
        frames = [bytes.fromhex(f) for f in case["frames_hex"]]
        status, info, out, index = engine.stack(frames, case["width"], case["height"])
        assert status == MA_OK
        n = len(frames)
        cases.append(dict(case, expected_status="OK", expected_width=info.width, expected_height=info.height,
                          expected_reference_frame=info.reference_frame,
                          expected_shifts=[[info.dx[i], info.dy[i]] for i in range(n)],
                          expected_undetermined=info.undetermined_pixels,
                          expected_stack_sha256=hashlib.sha256(out).hexdigest(),
                          expected_index_sha256=hashlib.sha256(index).hexdigest()))
    doc = {"schema_version": 1, "generator": "validation/b21/focus_engine.py",
           "scope": "Synthetic focus sweep; expected values are the shared C++ engine's own output, which both "
                    "apps must reproduce exactly. Not optics, not a device result.",
           "status_codes": {"OK": MA_OK, "INVALID_ARGUMENT": MA_INVALID_ARGUMENT}, "cases": cases}
    return json.dumps(doc, indent=1) + "\n"


if __name__ == "__main__":
    e = Engine(engine_path())
    FIXTURE.write_text(fixture_text(e))
    e.close()
    print(f"wrote {FIXTURE.relative_to(ROOT)}")
