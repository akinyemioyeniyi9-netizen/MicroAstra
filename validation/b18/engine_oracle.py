"""Python oracle for the C++ registration and aligned stacking engine (B19).

Builds 8-bit synthetic cases from imaging.py, computes the oracle answer with the
float reference, and (optionally) runs the C++ engine through ctypes. Synthetic only;
no claim about real optics, devices or scientific accuracy.
"""
import ctypes
import hashlib
import json
import os
from pathlib import Path

from imaging import aligned_stack, noisy, register, shifted, synthetic

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = ROOT / "shared/conformance/engine_registration.json"
BURST_FIXTURE = ROOT / "shared/conformance/engine_burst.json"
MA_OK, MA_AMBIGUOUS = 0, 7
MAX_FRAMES = 8
BURST_FACTOR, BURST_MARGIN, BURST_RADIUS = 4, 16, 4


def quantise(image):
    return [[int(round(v * 255)) for v in row] for row in image]


def as_float(image8):
    return [[v / 255 for v in row] for row in image8]


def oracle_register(reference8, moving8, radius):
    """(status, dx, dy) using the float reference on the 8-bit values."""
    try:
        dx, dy = register(as_float(reference8), as_float(moving8), radius)
        return MA_OK, dx, dy
    except ValueError as exc:
        if "ambiguous" in str(exc):
            return MA_AMBIGUOUS, 0, 0
        raise


def oracle_stack(frames8, radius):
    """Integer (half-up) mean over the frames aligned with the oracle's shifts."""
    shifts = [(0, 0)]
    for f in frames8[1:]:
        status, dx, dy = oracle_register(frames8[0], f, radius)
        if status != MA_OK:
            return status, shifts, None
        shifts.append((dx, dy))
    h, w, n = len(frames8[0]), len(frames8[0][0]), len(frames8)
    out = [[(2 * sum(f[y + dy][x + dx] for f, (dx, dy) in zip(frames8, shifts)) + n) // (2 * n)
            for x in range(radius, w - radius)] for y in range(radius, h - radius)]
    # Cross-check against the float reference stack: within half an 8-bit step.
    reference, _ = aligned_stack([as_float(f) for f in frames8], radius)
    for row, ref_row in zip(out, reference):
        for v, r in zip(row, ref_row):
            if abs(v - r * 255) > 0.5 + 1e-9:
                raise AssertionError("integer stack disagrees with float reference")
    return MA_OK, shifts, out


def downsample4(image8):
    """4x4 box mean rounded half up, as ma_burst_stack_gray8 level 1."""
    h, w = len(image8) // BURST_FACTOR, len(image8[0]) // BURST_FACTOR
    return [[(sum(image8[4 * y + j][4 * x + i] for j in range(4) for i in range(4)) + 8) // 16
             for x in range(w)] for y in range(h)]


def oracle_burst(frames8):
    """(status, total shifts, coarse shifts, ambiguous mask, stacked) for the two-level burst stack."""
    small = [downsample4(f) for f in frames8]
    coarse, mask = [(0, 0)], 0
    for i, f in enumerate(small[1:], 1):
        status, dx, dy = oracle_register(small[0], f, BURST_RADIUS)
        if status == MA_AMBIGUOUS:
            mask |= 1 << i
            dx = dy = 0
        coarse.append((BURST_FACTOR * dx, BURST_FACTOR * dy))
    h, w = len(frames8[0]), len(frames8[0][0])
    crops = [[row[BURST_MARGIN + cx:w - BURST_MARGIN + cx] for row in f[BURST_MARGIN + cy:h - BURST_MARGIN + cy]]
             for f, (cx, cy) in zip(frames8, coarse)]
    status, fine, stacked = oracle_stack(crops, BURST_RADIUS)
    if status != MA_OK:
        return status, None, coarse, mask, None
    total = [(cx + fx, cy + fy) for (cx, cy), (fx, fy) in zip(coarse, fine)]
    return MA_OK, total, coarse, mask, stacked


def blotches(seed, w, h):
    """Non-periodic blurred noise (synthetic, not optics) that survives a 4x reduction without aliasing."""
    import random
    rng = random.Random(seed)
    noise = [[rng.randrange(200) for _ in range(w)] for _ in range(h)]
    out = []
    for y in range(h):
        row = []
        for x in range(w):
            vals = [noise[yy][xx] for yy in range(max(0, y - 4), min(h, y + 5)) for xx in range(max(0, x - 4), min(w, x + 5))]
            v = (sum(vals) // len(vals) - 100) * 8 + 128 + noise[y][x] % 16 - 8
            row.append(max(0, min(255, v)))
        out.append(row)
    return out


def shift8(image8, dx, dy):
    """moving(x, y) = image(x - dx, y - dy), zero fill; same convention as imaging.shifted."""
    h, w = len(image8), len(image8[0])
    return [[image8[y - dy][x - dx] if 0 <= y - dy < h and 0 <= x - dx < w else 0 for x in range(w)] for y in range(h)]


def burst_cases():
    out = []
    for seed, shifts in ((5, [(0, 0), (9, -6), (-13, 10)]), (17, [(0, 0), (3, 14), (-15, -2), (6, 5)])):
        base = blotches(seed, 76, 68)
        out.append({"name": f"burst-{seed}", "frames": [shift8(base, dx, dy) for dx, dy in shifts], "applied": shifts})
    flat = [[128] * 64 for _ in range(64)]
    out.append({"name": "burst-flat-ambiguous", "frames": [flat, flat], "applied": [(0, 0), (0, 0)]})
    return out


def burst_fixture():
    rows = []
    for case in burst_cases():
        frames = case["frames"]
        status, total, _, _, stacked = oracle_burst(frames)
        flat = bytes(v for row in stacked for v in row) if stacked else b""
        rows.append({
            "name": case["name"],
            "width": len(frames[0][0]),
            "height": len(frames[0]),
            "frames_hex": [bytes(v for row in f for v in row).hex() for f in frames],
            "expected_status": "OK" if status == MA_OK else "AMBIGUOUS",
            "expected_shifts": [list(s) for s in total] if status == MA_OK else None,
            "expected_width": len(frames[0][0]) - 40 if stacked else None,
            "expected_height": len(frames[0]) - 40 if stacked else None,
            "expected_stack_sha256": hashlib.sha256(flat).hexdigest() if stacked else None,
        })
    return {
        "schema_version": 1,
        "generator": "validation/b18/engine_oracle.py",
        "scope": "Synthetic 8-bit burst phantoms only. Not optics, not a device result, not a measurement.",
        "status_codes": {"OK": MA_OK, "AMBIGUOUS": MA_AMBIGUOUS},
        "cases": rows,
    }


def burst_fixture_text():
    return json.dumps(burst_fixture(), indent=1) + "\n"


def cases():
    """Fixed cases: shifted noisy phantoms (expected to register) and one flat frame pair."""
    out = []
    for seed, shifts in ((11, [(0, 0), (2, -1), (-2, 1), (1, 2)]),
                         (23, [(0, 0), (-3, 0), (0, 3)]),
                         (37, [(0, 0), (1, 1)])):
        truth = synthetic(seed, 32)
        frames = [quantise(noisy(shifted(truth, dx, dy), seed * 10 + i, 0.03))
                  for i, (dx, dy) in enumerate(shifts)]
        out.append({"name": f"phantom-{seed}", "radius": 3, "frames": frames, "applied": shifts})
    flat = [[128] * 16 for _ in range(16)]
    out.append({"name": "flat-ambiguous", "radius": 2, "frames": [flat, flat], "applied": [(0, 0), (0, 0)]})
    return out


def fixture():
    rows = []
    for case in cases():
        frames = case["frames"]
        status, shifts, stacked = oracle_stack(frames, case["radius"])
        flat = bytes(v for row in stacked for v in row) if stacked else b""
        rows.append({
            "name": case["name"],
            "width": len(frames[0][0]),
            "height": len(frames[0]),
            "radius": case["radius"],
            "frames_hex": [bytes(v for row in f for v in row).hex() for f in frames],
            "expected_status": "OK" if status == MA_OK else "AMBIGUOUS",
            "expected_shifts": [list(s) for s in shifts] if status == MA_OK else None,
            "expected_stack_sha256": hashlib.sha256(flat).hexdigest() if stacked else None,
        })
    return {
        "schema_version": 1,
        "generator": "validation/b18/engine_oracle.py",
        "scope": "Synthetic 8-bit phantoms only. Not optics, not a device result, not a measurement.",
        "status_codes": {"OK": MA_OK, "AMBIGUOUS": MA_AMBIGUOUS},
        "cases": rows,
    }


def fixture_text():
    return json.dumps(fixture(), indent=1) + "\n"


class Engine:
    """ctypes binding to the host shared build (microastra_core_host)."""

    class Frame(ctypes.Structure):
        _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32),
                    ("width", ctypes.c_uint32), ("height", ctypes.c_uint32),
                    ("pixel_format", ctypes.c_uint32), ("colour_space", ctypes.c_uint32),
                    ("row_stride_bytes", ctypes.c_size_t), ("buffer_size_bytes", ctypes.c_size_t),
                    ("data", ctypes.c_void_p), ("timestamp_ns", ctypes.c_int64),
                    ("calibration_valid", ctypes.c_uint32)]

    class Registration(ctypes.Structure):
        _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32),
                    ("dx", ctypes.c_int32), ("dy", ctypes.c_int32),
                    ("best_sse", ctypes.c_uint64), ("second_sse", ctypes.c_uint64),
                    ("support_pixels", ctypes.c_uint64)]

    class Stack(ctypes.Structure):
        _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32),
                    ("frame_count", ctypes.c_uint32), ("width", ctypes.c_uint32),
                    ("height", ctypes.c_uint32), ("dx", ctypes.c_int32 * MAX_FRAMES),
                    ("dy", ctypes.c_int32 * MAX_FRAMES), ("failed_frame", ctypes.c_uint32)]

    class Burst(ctypes.Structure):
        _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32),
                    ("frame_count", ctypes.c_uint32), ("width", ctypes.c_uint32),
                    ("height", ctypes.c_uint32), ("dx", ctypes.c_int32 * MAX_FRAMES),
                    ("dy", ctypes.c_int32 * MAX_FRAMES), ("coarse_dx", ctypes.c_int32 * MAX_FRAMES),
                    ("coarse_dy", ctypes.c_int32 * MAX_FRAMES), ("coarse_ambiguous_mask", ctypes.c_uint32),
                    ("failed_frame", ctypes.c_uint32)]

    def __init__(self, path):
        self.lib = ctypes.CDLL(str(path))
        self.ctx = ctypes.c_void_p()
        if self.lib.ma_context_create(ctypes.byref(self.ctx)) != MA_OK:
            raise RuntimeError("engine context unavailable")
        self._keep = []

    def close(self):
        self.lib.ma_context_destroy(self.ctx)

    def _frame(self, image8):
        h, w = len(image8), len(image8[0])
        buf = (ctypes.c_uint8 * (w * h)).from_buffer_copy(bytes(v for row in image8 for v in row))
        self._keep.append(buf)
        return self.Frame(ctypes.sizeof(self.Frame), 1, w, h, 1, 1, w, w * h,
                          ctypes.cast(buf, ctypes.c_void_p), -1, 0)

    def register(self, reference8, moving8, radius):
        a, b = self._frame(reference8), self._frame(moving8)
        out = self.Registration(ctypes.sizeof(self.Registration), 1)
        status = self.lib.ma_register_translation_gray8(self.ctx, ctypes.byref(a), ctypes.byref(b),
                                                        ctypes.c_uint32(radius), ctypes.byref(out))
        return status, out.dx, out.dy

    def stack(self, frames8, radius):
        frames = [self._frame(f) for f in frames8]
        pointers = (ctypes.POINTER(self.Frame) * len(frames))(*[ctypes.pointer(f) for f in frames])
        h, w = len(frames8[0]), len(frames8[0][0])
        size = (w - 2 * radius) * (h - 2 * radius)
        out = (ctypes.c_uint8 * size)()
        info = self.Stack(ctypes.sizeof(self.Stack), 1)
        status = self.lib.ma_aligned_stack_gray8(self.ctx, pointers, ctypes.c_uint32(len(frames)),
                                                 ctypes.c_uint32(radius), out, ctypes.c_size_t(size),
                                                 ctypes.byref(info))
        shifts = [(info.dx[i], info.dy[i]) for i in range(len(frames))]
        ow = w - 2 * radius
        rows = [list(out[y * ow:(y + 1) * ow]) for y in range(h - 2 * radius)]
        return status, shifts, rows


    def burst(self, frames8):
        frames = [self._frame(f) for f in frames8]
        pointers = (ctypes.POINTER(self.Frame) * len(frames))(*[ctypes.pointer(f) for f in frames])
        h, w = len(frames8[0]), len(frames8[0][0])
        ow, oh = w - 40, h - 40
        out = (ctypes.c_uint8 * (ow * oh))()
        info = self.Burst(ctypes.sizeof(self.Burst), 1)
        status = self.lib.ma_burst_stack_gray8(self.ctx, pointers, ctypes.c_uint32(len(frames)), out,
                                               ctypes.c_size_t(ow * oh), ctypes.byref(info))
        n = len(frames)
        total = [(info.dx[i], info.dy[i]) for i in range(n)]
        coarse = [(info.coarse_dx[i], info.coarse_dy[i]) for i in range(n)]
        rows = [list(out[y * ow:(y + 1) * ow]) for y in range(oh)]
        return status, total, coarse, info.coarse_ambiguous_mask, rows


def engine_path():
    value = os.environ.get("MICROASTRA_CORE_LIB", "")
    return Path(value) if value else None


if __name__ == "__main__":
    FIXTURE.parent.mkdir(parents=True, exist_ok=True)
    FIXTURE.write_text(fixture_text())
    BURST_FIXTURE.write_text(burst_fixture_text())
    print(f"Wrote {FIXTURE.relative_to(ROOT)} and {BURST_FIXTURE.relative_to(ROOT)} (synthetic only)")
