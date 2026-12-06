"""B25 host access to the engine's sky positions and pointing identification, and the independent oracle.

The oracle is Astronomy Engine 2.1.19 (MIT, Don Cross; pip package astronomy-engine), a higher-precision
ephemeris (VSOP87 planets, full lunar theory, nutation, aberration). It is only used to check the engine.

Run as a script to regenerate shared/conformance/engine_sky.json, which the Android and iOS binding tests both
run.
"""
import ctypes
import json
import math
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = ROOT / "shared" / "conformance" / "engine_sky.json"
MA_OK, MA_INVALID_ARGUMENT = 0, 1
ABI = 1
BODIES = ["Sun", "Moon", "Mercury", "Venus", "Mars", "Jupiter", "Saturn", "Uranus", "Neptune"]
STAR = 9


class Observer(ctypes.Structure):
    _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32),
                ("latitude_deg", ctypes.c_double), ("longitude_deg", ctypes.c_double)]


class SkyObject(ctypes.Structure):
    _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32), ("kind", ctypes.c_int32),
                ("id", ctypes.c_int32), ("catalogue", ctypes.c_int32), ("ra_deg", ctypes.c_double),
                ("dec_deg", ctypes.c_double), ("azimuth_deg", ctypes.c_double), ("altitude_deg", ctypes.c_double),
                ("magnitude", ctypes.c_double), ("distance_au", ctypes.c_double), ("separation_deg", ctypes.c_double)]


class Identification(ctypes.Structure):
    _fields_ = [("struct_size", ctypes.c_uint32), ("abi_version", ctypes.c_uint32),
                ("candidates_written", ctypes.c_uint32), ("candidates_total", ctypes.c_uint32),
                ("identified", ctypes.c_int32), ("sun_warning", ctypes.c_int32),
                ("sun_separation_deg", ctypes.c_double)]


def engine_path():
    value = os.environ.get("MICROASTRA_CORE_LIB")
    return Path(value) if value else None


def observer(lat, lon):
    return Observer(ctypes.sizeof(Observer), ABI, lat, lon)


def objects(n):
    arr = (SkyObject * n)()
    for o in arr:
        o.struct_size, o.abi_version = ctypes.sizeof(SkyObject), ABI
    return arr


class Engine:
    def __init__(self, path):
        self.lib = ctypes.CDLL(str(path))
        for name in ("ma_sky_body", "ma_sky_star_name", "ma_sky_objects", "ma_sky_identify"):
            getattr(self.lib, name).restype = ctypes.c_uint32
        self.lib.ma_sky_body.argtypes = [ctypes.c_int32, ctypes.c_double, ctypes.POINTER(Observer),
                                         ctypes.POINTER(SkyObject)]
        self.lib.ma_sky_catalogue_size.restype = ctypes.c_uint32
        self.lib.ma_sky_star_name.argtypes = [ctypes.c_int32, ctypes.c_char_p, ctypes.c_uint32]
        self.lib.ma_sky_objects.argtypes = [ctypes.c_double, ctypes.POINTER(Observer), ctypes.c_double, ctypes.c_double,
                                            ctypes.POINTER(SkyObject), ctypes.c_uint32, ctypes.POINTER(ctypes.c_uint32)]
        self.lib.ma_sky_identify.argtypes = [ctypes.c_double, ctypes.POINTER(Observer), ctypes.c_double,
                                             ctypes.c_double, ctypes.c_double, ctypes.POINTER(SkyObject),
                                             ctypes.c_uint32, ctypes.POINTER(Identification)]

    def body(self, body, unix, lat, lon):
        out = objects(1)[0]
        status = self.lib.ma_sky_body(body, unix, ctypes.byref(observer(lat, lon)), ctypes.byref(out))
        return status, out

    def catalogue_size(self):
        return self.lib.ma_sky_catalogue_size()

    def star_name(self, index):
        buf = ctypes.create_string_buffer(64)
        status = self.lib.ma_sky_star_name(index, buf, 64)
        return status, buf.value.decode("utf-8")

    def objects(self, unix, lat, lon, min_alt, max_mag, capacity=2000):
        arr = objects(capacity)
        total = ctypes.c_uint32()
        status = self.lib.ma_sky_objects(unix, ctypes.byref(observer(lat, lon)), min_alt, max_mag, arr, capacity,
                                         ctypes.byref(total))
        return status, list(arr[:min(total.value, capacity)]), total.value

    def identify(self, unix, lat, lon, az, alt, radius, capacity=64):
        arr = objects(capacity)
        info = Identification(ctypes.sizeof(Identification), ABI)
        status = self.lib.ma_sky_identify(unix, ctypes.byref(observer(lat, lon)), az, alt, radius, arr, capacity,
                                          ctypes.byref(info))
        return status, list(arr[:info.candidates_written]), info


def separation(az0, alt0, az1, alt1):
    a0, h0, a1, h1 = map(math.radians, (az0, alt0, az1, alt1))
    c = math.sin(h0) * math.sin(h1) + math.cos(h0) * math.cos(h1) * math.cos(a0 - a1)
    return math.degrees(math.acos(max(-1.0, min(1.0, c))))


def oracle_time(unix):
    import astronomy
    return astronomy.Time(unix / 86400.0 - 10957.5)


def oracle_body(body, unix, lat, lon):
    """Topocentric azimuth, geometric altitude and visual magnitude from Astronomy Engine."""
    import astronomy
    t = oracle_time(unix)
    obs = astronomy.Observer(lat, lon, 0)
    b = getattr(astronomy.Body, BODIES[body])
    eq = astronomy.Equator(b, t, obs, True, True)
    hor = astronomy.Horizon(t, obs, eq.ra, eq.dec, astronomy.Refraction.Airless)
    mag = astronomy.Illumination(b, t).mag
    return hor.azimuth, hor.altitude, mag


def oracle_star(ra_j2000, dec_j2000, unix, lat, lon):
    """Azimuth and geometric altitude of a J2000 catalogue position (degrees) precessed and nutated to date."""
    import astronomy
    t = oracle_time(unix)
    obs = astronomy.Observer(lat, lon, 0)
    v = astronomy.VectorFromSphere(astronomy.Spherical(dec_j2000, ra_j2000, 1.0), t)
    eqd = astronomy.EquatorFromVector(astronomy.RotateVector(astronomy.Rotation_EQJ_EQD(t), v))
    hor = astronomy.Horizon(t, obs, eqd.ra, eqd.dec, astronomy.Refraction.Airless)
    return hor.azimuth, hor.altitude


# Fixed cases for the shared fixture: places and times spread over 2000-2049 and both hemispheres.
PLACES = [("London", 51.5072, -0.1276), ("Lagos", 6.5244, 3.3792), ("Sydney", -33.8688, 151.2093),
          ("Tromso", 69.6492, 18.9553)]
TIMES = [946728000.0, 1356998400.0, 1735689600.0, 1765000000.0, 2240611200.0]


def fixture(engine):
    """Engine values (the binding tests reproduce these to 1e-9 deg) plus the oracle values they were checked
    against, and identification cases."""
    bodies = []
    for name, lat, lon in PLACES:
        for unix in TIMES:
            for body in range(9):
                status, o = engine.body(body, unix, lat, lon)
                assert status == MA_OK
                az, alt, mag = oracle_body(body, unix, lat, lon)
                bodies.append({"place": name, "latitude": lat, "longitude": lon, "unix": unix, "body": body,
                               "azimuth": round(o.azimuth_deg, 9), "altitude": round(o.altitude_deg, 9),
                               "magnitude": round(o.magnitude, 9), "oracle_azimuth": round(az, 6),
                               "oracle_altitude": round(alt, 6), "oracle_magnitude": round(mag, 3)})
    identify = []
    unix, lat, lon = 1765000000.0, 51.5072, -0.1276
    status, objs, _ = engine.objects(unix, lat, lon, 15.0, 1.5)
    assert status == MA_OK
    for o in objs[:4]:
        for radius in (5.0, 12.0):
            st, cands, info = engine.identify(unix, lat, lon, o.azimuth_deg, o.altitude_deg, radius)
            assert st == MA_OK
            identify.append({"unix": unix, "latitude": lat, "longitude": lon, "azimuth": round(o.azimuth_deg, 6),
                             "altitude": round(o.altitude_deg, 6), "radius": radius,
                             "expected_identified": info.identified, "expected_total": info.candidates_total,
                             "expected_first": [cands[0].kind, cands[0].id] if cands else None,
                             "expected_sun_warning": info.sun_warning})
    # Abstention on a wide, star-rich circle, and the Sun guard in daytime (pointing 20 degrees from the Sun).
    status, sun = engine.body(0, 1750000000.0, lat, lon)
    extra = [(1765000000.0, 0.0, 60.0, 45.0), (1750000000.0, (sun.azimuth_deg + 20) % 360, sun.altitude_deg, 10.0)]
    for when, az, alt, radius in extra:
        st, cands, info = engine.identify(when, lat, lon, az, alt, radius)
        assert st == MA_OK
        identify.append({"unix": when, "latitude": lat, "longitude": lon, "azimuth": round(az, 6), "altitude": round(alt, 6),
                         "radius": radius, "expected_identified": info.identified, "expected_total": info.candidates_total,
                         "expected_first": [cands[0].kind, cands[0].id] if cands else None,
                         "expected_sun_warning": info.sun_warning})
    names = [{"catalogue": i, "expected": engine.star_name(i)[1]} for i in (0, 1, 2, 4, 50, engine.catalogue_size() - 1)]
    return {"purpose": "B25 engine sky positions (ma_sky_body), pointing identification (ma_sky_identify) and "
                       "catalogue names. Engine values must be reproduced to 1e-9 degree by both apps' bindings; "
                       "oracle_* are Astronomy Engine 2.1.19 values the engine was checked against (validation/b25).",
            "catalogue_size": engine.catalogue_size(), "bodies": bodies, "identify": identify, "names": names}


if __name__ == "__main__":
    path = engine_path()
    if not path:
        raise SystemExit("Set MICROASTRA_CORE_LIB to the host engine library")
    FIXTURE.write_text(json.dumps(fixture(Engine(path)), indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
