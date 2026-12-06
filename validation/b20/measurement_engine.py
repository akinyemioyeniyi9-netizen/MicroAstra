"""B20 host access to the shared engine's scale calibration, and synthetic known-pitch targets.

Rendered targets are analytic (blurred dark graduations, illumination gradient, uniform noise).
They test the algorithm against a known truth; they are not optics and not a device result.

Run as a script to regenerate shared/conformance/engine_measurement.json, the fixture that the
Android and iOS binding tests both run.
"""
import ctypes
import json
import math
import os
import random
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = ROOT / "shared" / "conformance" / "engine_measurement.json"
MA_OK, MA_INVALID_ARGUMENT, MA_AMBIGUOUS = 0, 1, 7
ABI = 1


class Frame(ctypes.Structure):
    _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32), ("width", ctypes.c_uint32),
                ("height", ctypes.c_uint32), ("pixel_format", ctypes.c_uint32), ("colour_space", ctypes.c_uint32),
                ("row_stride_bytes", ctypes.c_size_t), ("buffer_size_bytes", ctypes.c_size_t),
                ("data", ctypes.c_void_p), ("timestamp_ns", ctypes.c_int64), ("calibration_valid", ctypes.c_uint32)]


class ScaleRequest(ctypes.Structure):
    _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32), ("x0", ctypes.c_double),
                ("y0", ctypes.c_double), ("x1", ctypes.c_double), ("y1", ctypes.c_double),
                ("band_half_width", ctypes.c_uint32), ("pitch_um", ctypes.c_double), ("pitch_u_um", ctypes.c_double)]


class ScaleCalibration(ctypes.Structure):
    _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32), ("period_px", ctypes.c_double),
                ("period_u_px", ctypes.c_double), ("um_per_px", ctypes.c_double), ("um_per_px_u", ctypes.c_double),
                ("correlation", ctypes.c_double), ("angle_correction_deg", ctypes.c_double),
                ("residual_rms_px", ctypes.c_double), ("graduations", ctypes.c_uint32)]


def engine_path():
    value = os.environ.get("MICROASTRA_CORE_LIB")
    return Path(value) if value else None


class Engine:
    def __init__(self, path):
        self.lib = ctypes.CDLL(str(path))
        self.lib.ma_calibrate_scale_gray8.restype = ctypes.c_uint32
        self.ctx = ctypes.c_void_p()
        assert self.lib.ma_context_create(ctypes.byref(self.ctx)) == MA_OK

    def close(self):
        self.lib.ma_context_destroy(self.ctx)

    def calibrate(self, pixels, width, height, segment, pitch_um, pitch_u_um=0.0, band=4):
        buf = (ctypes.c_uint8 * len(pixels)).from_buffer_copy(bytes(pixels))
        frame = Frame(ctypes.sizeof(Frame), ABI, width, height, 1, 1, width, len(pixels),
                      ctypes.cast(buf, ctypes.c_void_p), -1, 0)
        req = ScaleRequest(ctypes.sizeof(ScaleRequest), ABI, *segment, band, pitch_um, pitch_u_um)
        out = ScaleCalibration()
        out.struct_size, out.abi_version = ctypes.sizeof(ScaleCalibration), ABI
        status = self.lib.ma_calibrate_scale_gray8(self.ctx, ctypes.byref(frame), ctypes.byref(req),
                                                   ctypes.byref(out))
        return status, out


def render_target(width, height, pitch, phi_deg, sigma, noise, seed, gradient=40.0):
    """Dark Gaussian graduations every `pitch` px along direction phi; values 0..255."""
    rng = random.Random(seed)
    phi = math.radians(phi_deg)
    ux, uy = math.cos(phi), math.sin(phi)
    offset = rng.uniform(0, pitch)
    out = bytearray(width * height)
    inv = 1.0 / (2 * sigma * sigma)
    for y in range(height):
        for x in range(width):
            t = x * ux + y * uy + offset
            d = t - round(t / pitch) * pitch
            v = 170 + gradient * x / width - 110 * math.exp(-d * d * inv)
            if noise:
                v += rng.uniform(-noise, noise)
            out[y * width + x] = max(0, min(255, int(round(v))))
    return out


def segment_across(width, height, phi_deg, tilt_deg, half):
    a = math.radians(phi_deg + tilt_deg)
    cx, cy = (width - 1) / 2, (height - 1) / 2
    return (cx - half * math.cos(a), cy - half * math.sin(a), cx + half * math.cos(a), cy + half * math.sin(a))


def fixture_cases():
    """Small cases for the app binding tests: one accepted target and one refused flat field."""
    w, h = 160, 64
    pitch = 11.25
    target = render_target(w, h, pitch, 0, 1.3, 6, 2020)
    return [
        {"name": "ruler-11.25px", "width": w, "height": h, "pixels_hex": bytes(target).hex(),
         "segment": [8, 32, 151, 32], "pitch_um": 1000.0, "pitch_u_um": 5.0, "expected_status": "OK",
         "true_period_px": pitch, "period_tolerance_px": 0.05},
        {"name": "flat-field", "width": w, "height": h, "pixels_hex": bytes([128] * (w * h)).hex(),
         "segment": [8, 32, 151, 32], "pitch_um": 1000.0, "pitch_u_um": 5.0, "expected_status": "AMBIGUOUS"},
    ]


def length_cases():
    """Exact first-order propagation: u_L^2 = (d u_s)^2 + (s sqrt(2) u_p)^2."""
    cases = []
    for (s, us, p, up) in [(2.0, 0.01, (0, 0, 30, 40), 0.5), (0.37, 0.002, (5, 7, 105, 7), 1.0),
                           (12.5, 0.0, (1, 1, 1, 1), 0.5)]:
        d = math.hypot(p[2] - p[0], p[3] - p[1])
        cases.append({"um_per_px": s, "um_per_px_u": us, "points": list(p), "point_u_px": up,
                      "length_um": d * s, "length_u_um": math.hypot(d * us, s * math.sqrt(2) * up)})
    return cases


def scale_bar_cases():
    return [{"um_per_px": 0.8, "width": 1000, "fraction": 0.25, "length_um": 200.0},
            {"um_per_px": 1.3, "width": 1000, "fraction": 0.25, "length_um": 200.0},
            {"um_per_px": 7.7, "width": 4000, "fraction": 0.2, "length_um": 5000.0},
            {"um_per_px": 0.013, "width": 640, "fraction": 0.3, "length_um": 2.0}]


def fixture_text():
    doc = {"schema_version": 1, "generator": "validation/b20/measurement_engine.py",
           "scope": "Synthetic rendered known-pitch targets and exact propagation cases. Not optics, "
                    "not a device result.",
           "status_codes": {"OK": MA_OK, "INVALID_ARGUMENT": MA_INVALID_ARGUMENT, "AMBIGUOUS": MA_AMBIGUOUS},
           "calibration": fixture_cases(), "length": length_cases(), "scale_bar": scale_bar_cases()}
    return json.dumps(doc, indent=1) + "\n"


if __name__ == "__main__":
    FIXTURE.write_text(fixture_text())
    print(f"wrote {FIXTURE.relative_to(ROOT)}")
