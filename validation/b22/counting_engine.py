"""B22 host access to the engine's object counting and synthetic scene generator.

Scenes are dark (or bright) soft-edged discs on an unevenly lit, noisy background. They test the
algorithm against a known count; they are not optics and not specimens.

Run as a script to regenerate shared/conformance/engine_counting.json, which the Android and iOS
binding tests both run.
"""
import ctypes
import hashlib
import json
import math
import os
import random
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = ROOT / "shared" / "conformance" / "engine_counting.json"
MA_OK, MA_INVALID_ARGUMENT, MA_AMBIGUOUS = 0, 1, 7
ABI = 1
COUNTED, CLUMP, UNRESOLVED, EDGE = 1, 2, 4, 8


class Frame(ctypes.Structure):
    _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32), ("width", ctypes.c_uint32),
                ("height", ctypes.c_uint32), ("pixel_format", ctypes.c_uint32), ("colour_space", ctypes.c_uint32),
                ("row_stride_bytes", ctypes.c_size_t), ("buffer_size_bytes", ctypes.c_size_t),
                ("data", ctypes.c_void_p), ("timestamp_ns", ctypes.c_int64), ("calibration_valid", ctypes.c_uint32)]


class Object(ctypes.Structure):
    _fields_ = [("cx", ctypes.c_double), ("cy", ctypes.c_double), ("area_px", ctypes.c_uint32),
                ("flags", ctypes.c_uint32), ("x0", ctypes.c_uint32), ("y0", ctypes.c_uint32),
                ("x1", ctypes.c_uint32), ("y1", ctypes.c_uint32)]


class CountInfo(ctypes.Structure):
    _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32), ("polarity", ctypes.c_uint32),
                ("threshold", ctypes.c_uint32), ("separability", ctypes.c_double), ("counted", ctypes.c_uint32),
                ("clumps", ctypes.c_uint32), ("count_low", ctypes.c_uint32), ("count_high", ctypes.c_uint32),
                ("unresolved", ctypes.c_uint32), ("edge", ctypes.c_uint32), ("median_area_px", ctypes.c_double),
                ("objects_written", ctypes.c_uint32), ("objects_total", ctypes.c_uint32)]


def engine_path():
    value = os.environ.get("MICROASTRA_CORE_LIB")
    return Path(value) if value else None


class Engine:
    def __init__(self, path):
        self.lib = ctypes.CDLL(str(path))
        self.lib.ma_count_objects_gray8.restype = ctypes.c_uint32
        self.ctx = ctypes.c_void_p()
        assert self.lib.ma_context_create(ctypes.byref(self.ctx)) == MA_OK

    def close(self):
        self.lib.ma_context_destroy(self.ctx)

    def count(self, pixels, width, height, polarity=0, min_area=12, capacity=1024):
        buf = (ctypes.c_uint8 * len(pixels)).from_buffer_copy(bytes(pixels))
        frame = Frame(ctypes.sizeof(Frame), ABI, width, height, 1, 1, width, len(pixels),
                      ctypes.cast(buf, ctypes.c_void_p), -1, 0)
        objects = (Object * capacity)()
        info = CountInfo()
        info.struct_size, info.abi_version = ctypes.sizeof(CountInfo), ABI
        status = self.lib.ma_count_objects_gray8(self.ctx, ctypes.byref(frame), polarity, min_area, objects, capacity,
                                                 ctypes.byref(info))
        return status, info, list(objects)[:info.objects_written]


def scene(width, height, discs, noise, seed, bright=False):
    rng = random.Random(seed)
    out = bytearray(width * height)
    for y in range(height):
        for x in range(width):
            v = 150 + 60.0 * x / width
            cover = 0.0
            for (dx, dy, r) in discs:
                if abs(x - dx) > r + 1 or abs(y - dy) > r + 1:
                    continue
                cover = max(cover, min(1.0, max(0.0, r + 0.5 - math.hypot(x - dx, y - dy))))
            v += (70 if bright else -90) * cover
            if noise:
                v += rng.randint(-noise, noise)
            out[y * width + x] = max(0, min(255, int(round(v))))
    return bytes(out)


def random_discs(width, height, n, rmin, rmax, gap, seed):
    """Up to n non-touching discs (centre distance >= r1 + r2 + gap), clear of the edge."""
    rng = random.Random(seed)
    discs = []
    for _ in range(n * 50):
        if len(discs) == n:
            break
        r = rng.uniform(rmin, rmax)
        x, y = rng.uniform(r + 4, width - r - 5), rng.uniform(r + 4, height - r - 5)
        if all(math.hypot(x - a, y - b) >= r + s + gap for (a, b, s) in discs):
            discs.append((x, y, r))
    return discs


def fixture_cases():
    w, h = 160, 120
    discs = random_discs(w, h, 14, 4, 7, 4, 2222)
    return [{"name": "separated-discs", "width": w, "height": h, "pixels_hex": scene(w, h, discs, 8, 22).hex(),
             "polarity": 0, "min_area_px": 12, "true_count": len(discs)},
            {"name": "flat-field", "width": w, "height": h, "pixels_hex": bytes([140] * (w * h)).hex(),
             "polarity": 0, "min_area_px": 12}]


def fixture_text(engine):
    cases = []
    for case in fixture_cases():
        status, info, objects = engine.count(bytes.fromhex(case["pixels_hex"]), case["width"], case["height"],
                                             case["polarity"], case["min_area_px"])
        centroids = ";".join(f"{o.cx:.6f},{o.cy:.6f},{o.area_px},{o.flags}" for o in objects)
        cases.append(dict(case, expected_status={MA_OK: "OK", MA_AMBIGUOUS: "AMBIGUOUS"}[status],
                          expected_counted=info.counted, expected_count_low=info.count_low,
                          expected_count_high=info.count_high, expected_unresolved=info.unresolved,
                          expected_edge=info.edge, expected_objects_total=info.objects_total,
                          expected_objects_sha256=hashlib.sha256(centroids.encode()).hexdigest()))
    doc = {"schema_version": 1, "generator": "validation/b22/counting_engine.py",
           "scope": "Synthetic disc scenes; expected values are the shared C++ engine's own output, which both apps "
                    "must reproduce. Objects hash: 'cx,cy,area,flags' with 6 decimals, joined by ';'. Not optics, "
                    "not specimens, not a device result.",
           "status_codes": {"OK": MA_OK, "AMBIGUOUS": MA_AMBIGUOUS}, "cases": cases}
    return json.dumps(doc, indent=1) + "\n"


if __name__ == "__main__":
    e = Engine(engine_path())
    FIXTURE.write_text(fixture_text(e))
    e.close()
    print(f"wrote {FIXTURE.relative_to(ROOT)}")
