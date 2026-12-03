"""B23 host access to the engine's star alignment and stacking, and a synthetic star-field generator.

Fields are Gaussian stars on a flat sky with uniform noise, seen through a camera that turns and shifts between
frames. They test the algorithm against a known transform; they are not optics, not sky data and not a device
result.

Run as a script to regenerate shared/conformance/engine_star_stack.json, which the Android and iOS binding tests
both run.
"""
import ctypes
import hashlib
import json
import math
import os
import random
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = ROOT / "shared" / "conformance" / "engine_star_stack.json"
MA_OK, MA_INVALID_ARGUMENT, MA_AMBIGUOUS = 0, 1, 7
ABI = 1
MAX_FRAMES = 32


class Frame(ctypes.Structure):
    _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32), ("width", ctypes.c_uint32),
                ("height", ctypes.c_uint32), ("pixel_format", ctypes.c_uint32), ("colour_space", ctypes.c_uint32),
                ("row_stride_bytes", ctypes.c_size_t), ("buffer_size_bytes", ctypes.c_size_t),
                ("data", ctypes.c_void_p), ("timestamp_ns", ctypes.c_int64), ("calibration_valid", ctypes.c_uint32)]


class StackInfo(ctypes.Structure):
    _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32), ("frame_count", ctypes.c_uint32),
                ("width", ctypes.c_uint32), ("height", ctypes.c_uint32), ("reference_frame", ctypes.c_uint32),
                ("aligned_mask", ctypes.c_uint32), ("angle_deg", ctypes.c_double * MAX_FRAMES),
                ("dx", ctypes.c_double * MAX_FRAMES), ("dy", ctypes.c_double * MAX_FRAMES),
                ("matched", ctypes.c_uint32 * MAX_FRAMES), ("residual_px", ctypes.c_double * MAX_FRAMES),
                ("stars_reference", ctypes.c_uint32), ("min_coverage", ctypes.c_uint32)]


class Intrinsics(ctypes.Structure):
    _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32), ("fx", ctypes.c_double),
                ("fy", ctypes.c_double), ("cx", ctypes.c_double), ("cy", ctypes.c_double),
                ("focal_u_rel", ctypes.c_double)]


class Angle(ctypes.Structure):
    _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32), ("angle_deg", ctypes.c_double),
                ("angle_u_deg", ctypes.c_double)]


def engine_path():
    value = os.environ.get("MICROASTRA_CORE_LIB")
    return Path(value) if value else None


class Engine:
    def __init__(self, path):
        self.lib = ctypes.CDLL(str(path))
        self.lib.ma_star_stack_gray8.restype = ctypes.c_uint32
        self.lib.ma_angular_separation.restype = ctypes.c_uint32
        self.lib.ma_angular_separation.argtypes = [ctypes.c_void_p] + [ctypes.c_double] * 5 + [ctypes.c_void_p]
        self.ctx = ctypes.c_void_p()
        assert self.lib.ma_context_create(ctypes.byref(self.ctx)) == MA_OK

    def close(self):
        self.lib.ma_context_destroy(self.ctx)

    def stack(self, frames, width, height):
        bufs = [(ctypes.c_uint8 * len(p)).from_buffer_copy(bytes(p)) for p in frames]
        views = [Frame(ctypes.sizeof(Frame), ABI, width, height, 1, 1, width, len(p), ctypes.cast(b, ctypes.c_void_p),
                       -1, 0) for p, b in zip(frames, bufs)]
        ptrs = (ctypes.POINTER(Frame) * len(views))(*[ctypes.pointer(v) for v in views])
        out = (ctypes.c_uint8 * (width * height))()
        info = StackInfo()
        info.struct_size, info.abi_version = ctypes.sizeof(StackInfo), ABI
        status = self.lib.ma_star_stack_gray8(self.ctx, ptrs, len(views), out, len(out), ctypes.byref(info))
        return status, info, bytes(out)

    def angle(self, fx, fy, cx, cy, focal_u_rel, p0, p1, point_u):
        k = Intrinsics(ctypes.sizeof(Intrinsics), ABI, fx, fy, cx, cy, focal_u_rel)
        out = Angle()
        out.struct_size, out.abi_version = ctypes.sizeof(Angle), ABI
        status = self.lib.ma_angular_separation(ctypes.byref(k), p0[0], p0[1], p1[0], p1[1], point_u,
                                                ctypes.byref(out))
        return status, out


def star_field(width, height, n, seed):
    rng = random.Random(seed)
    return [(rng.uniform(20, width - 20), rng.uniform(20, height - 20), rng.uniform(40, 220), rng.uniform(1.0, 1.6))
            for _ in range(n)]


def render(stars, width, height, angle_deg, tx, ty, noise, seed):
    """The field seen by a frame whose points map to the reference by x_ref = R(angle) x + t."""
    rng = random.Random(seed)
    a = math.radians(angle_deg)
    c, s = math.cos(a), math.sin(a)
    img = [30.0] * (width * height)
    for (x0, y0, amp, sigma) in stars:
        px, py = x0 - tx, y0 - ty
        x, y = c * px + s * py, -s * px + c * py
        for j in range(-6, 7):
            for i in range(-6, 7):
                xi, yi = int(round(x)) + i, int(round(y)) + j
                if 0 <= xi < width and 0 <= yi < height:
                    d2 = (xi - x) ** 2 + (yi - y) ** 2
                    img[yi * width + xi] += amp * math.exp(-d2 / (2 * sigma * sigma))
    out = bytearray(width * height)
    for k, v in enumerate(img):
        if noise:
            v += rng.uniform(-noise, noise)
        out[k] = max(0, min(255, int(round(v))))
    return bytes(out)


def fixture_cases():
    w, h = 160, 128
    stars = star_field(w, h, 30, 2323)
    moves = [(0, 0, 0), (1.1, 4.2, -2.5), (-0.7, -6.1, 3.8)]
    frames = [render(stars, w, h, a, tx, ty, 8, 50 + i).hex() for i, (a, tx, ty) in enumerate(moves)]
    flat = bytes([70] * (w * h)).hex()
    return [{"name": "turning-star-field", "width": w, "height": h, "frames_hex": frames},
            {"name": "flat-frames", "width": w, "height": h, "frames_hex": [flat, flat]}]


def fixture_text(engine):
    cases = []
    for case in fixture_cases():
        frames = [bytes.fromhex(f) for f in case["frames_hex"]]
        status, info, out = engine.stack(frames, case["width"], case["height"])
        n = len(frames)
        cases.append(dict(case, expected_status={MA_OK: "OK", MA_AMBIGUOUS: "AMBIGUOUS"}[status],
                          expected_reference=info.reference_frame, expected_aligned_mask=info.aligned_mask,
                          expected_angle_deg=[round(info.angle_deg[i], 6) for i in range(n)],
                          expected_dx=[round(info.dx[i], 6) for i in range(n)],
                          expected_dy=[round(info.dy[i], 6) for i in range(n)],
                          expected_pixels_sha256=hashlib.sha256(out).hexdigest() if status == MA_OK else None))
    doc = {"schema_version": 1, "generator": "validation/b23/star_engine.py",
           "scope": "Synthetic star fields; expected values are the shared C++ engine's own output, which both apps "
                    "must reproduce (transform to 1e-6, stacked pixels by SHA-256). Not optics, not sky data, not a "
                    "device result.",
           "status_codes": {"OK": MA_OK, "AMBIGUOUS": MA_AMBIGUOUS}, "cases": cases}
    return json.dumps(doc, indent=1) + "\n"


if __name__ == "__main__":
    e = Engine(engine_path())
    FIXTURE.write_text(fixture_text(e))
    e.close()
    print(f"wrote {FIXTURE.relative_to(ROOT)}")
