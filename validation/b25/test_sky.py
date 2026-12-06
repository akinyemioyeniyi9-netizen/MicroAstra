"""B25 acceptance: engine sky positions against an independent ephemeris, identification rules, fixture.

Needs MICROASTRA_CORE_LIB (the host engine) and the astronomy-engine 2.1.19 pip package (the oracle); both are
required in CI, so a missing one fails rather than skips there.
"""
import json
import os
import random
import re
import unittest

from sky_engine import (BODIES, FIXTURE, MA_INVALID_ARGUMENT, MA_OK, ROOT, STAR, Engine, engine_path, fixture,
                        oracle_body, oracle_star, separation)

try:
    import astronomy  # noqa: F401
    HAVE_ORACLE = True
except ImportError:
    HAVE_ORACLE = False

IN_CI = os.environ.get("CI") == "true"
# Position tolerances (degrees) from the method's stated accuracy, with margin; magnitudes in magnitudes.
POSITION = {"Sun": 0.03, "Moon": 0.5, "Mercury": 0.1, "Venus": 0.1, "Mars": 0.1, "Jupiter": 0.25, "Saturn": 0.25,
            "Uranus": 0.1, "Neptune": 0.1}
MAGNITUDE = {"Sun": 0.1, "Moon": 0.15}
STAR_POSITION = 0.01
START, END = 946684800.0, 2524608000.0  # 2000-01-01 to 2050-01-01


def catalogue():
    rows = []
    for line in (ROOT / "core/src/bright_stars.inc").read_text(encoding="utf-8").splitlines():
        m = re.match(r'\{(\d+), ([-\d.]+), ([-\d.]+), ([-\d.]+), "(.*)"\},$', line)
        if m:
            rows.append((int(m[1]), float(m[2]), float(m[3]), float(m[4]), m[5]))
    return rows


class Sky(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        path = engine_path()
        if not path or not path.exists():
            if IN_CI:
                raise AssertionError("MICROASTRA_CORE_LIB is required in CI")
            raise unittest.SkipTest("MICROASTRA_CORE_LIB not set")
        if not HAVE_ORACLE:
            if IN_CI:
                raise AssertionError("astronomy-engine is required in CI")
            raise unittest.SkipTest("astronomy-engine not installed")
        cls.engine = Engine(path)

    def test_bodies_match_the_oracle(self):
        rnd = random.Random(25)
        worst = {}
        for _ in range(300):
            unix, lat, lon = rnd.uniform(START, END), rnd.uniform(-75, 75), rnd.uniform(-180, 180)
            for body, name in enumerate(BODIES):
                status, o = self.engine.body(body, unix, lat, lon)
                self.assertEqual(MA_OK, status)
                az, alt, mag = oracle_body(body, unix, lat, lon)
                sep = separation(o.azimuth_deg, o.altitude_deg, az, alt)
                worst[name] = max(worst.get(name, 0.0), sep)
                self.assertLessEqual(sep, POSITION[name], (name, unix, lat, lon))
                self.assertLessEqual(abs(o.magnitude - mag), MAGNITUDE.get(name, 0.1), (name, unix))
        print("worst position error (deg):", {k: round(v, 4) for k, v in worst.items()})

    def test_catalogue_stars_match_the_oracle(self):
        stars = catalogue()
        self.assertEqual(len(stars), self.engine.catalogue_size())
        rnd = random.Random(26)
        worst = 0.0
        for _ in range(20):
            unix, lat, lon = rnd.uniform(START, END), rnd.uniform(-75, 75), rnd.uniform(-180, 180)
            status, objs, _ = self.engine.objects(unix, lat, lon, -90.0, 4.5)
            self.assertEqual(MA_OK, status)
            for o in objs:
                if o.kind != STAR:
                    continue
                hip, ra, dec, mag, _ = stars[o.catalogue]
                self.assertEqual((hip, mag), (o.id, round(o.magnitude, 2)))
                az, alt = oracle_star(ra, dec, unix, lat, lon)
                worst = max(worst, separation(o.azimuth_deg, o.altitude_deg, az, alt))
        self.assertLessEqual(worst, STAR_POSITION)

    def test_objects_are_brightest_first_and_filtered(self):
        status, objs, total = self.engine.objects(1765000000.0, 51.5, -0.13, 10.0, 3.0)
        self.assertEqual(MA_OK, status)
        self.assertEqual(total, len(objs))
        self.assertTrue(all(o.altitude_deg >= 10 and o.magnitude <= 3 for o in objs))
        self.assertEqual(sorted(o.magnitude for o in objs), [o.magnitude for o in objs])
        status, few, total2 = self.engine.objects(1765000000.0, 51.5, -0.13, 10.0, 3.0, capacity=3)
        self.assertEqual((MA_OK, 3, total), (status, len(few), total2))

    def test_identification_names_a_lone_bright_object_and_abstains_otherwise(self):
        unix, lat, lon = 1765000000.0, 51.5072, -0.1276
        status, objs, _ = self.engine.objects(unix, lat, lon, 20.0, 1.0)
        self.assertEqual(MA_OK, status)
        named = 0
        for target in objs:
            if target.kind == 0:
                continue
            status, cands, info = self.engine.identify(unix, lat, lon, target.azimuth_deg, target.altitude_deg, 3.0)
            self.assertEqual(MA_OK, status)
            self.assertGreaterEqual(info.candidates_total, 1)
            self.assertEqual((target.kind, target.id), (cands[0].kind, cands[0].id))
            self.assertLess(cands[0].separation_deg, 1e-6)
            if info.identified == 0:
                named += 1
                self.assertTrue(len(cands) == 1 or cands[1].magnitude - cands[0].magnitude >= 1.0)
            else:
                self.assertTrue(info.sun_warning or cands[1].magnitude - cands[0].magnitude < 1.0)
        self.assertGreater(named, 0)
        # A circle wider than 20 degrees is too uncertain to name anything.
        status, cands, info = self.engine.identify(unix, lat, lon, 0.0, 60.0, 45.0)
        self.assertEqual(MA_OK, status)
        self.assertGreater(info.candidates_total, 2)
        self.assertEqual(-1, info.identified)  # wider than 20 degrees: candidates only
        for radius in (10.0, 20.0):
            status, cands, info = self.engine.identify(unix, lat, lon, 0.0, 60.0, radius)
            self.assertEqual(MA_OK, status)
            if len(cands) >= 2 and cands[1].magnitude - cands[0].magnitude < 1.0:
                self.assertEqual(-1, info.identified)

    def test_sun_nearby_blocks_identification(self):
        lat, lon = 51.5072, -0.1276
        for unix in (1750000000.0, 1765000000.0, 1735740000.0):
            status, sun = self.engine.body(0, unix, lat, lon)
            if sun.altitude_deg < 5:
                continue
            status, cands, info = self.engine.identify(unix, lat, lon, sun.azimuth_deg + 20, max(sun.altitude_deg, 5), 10.0)
            self.assertEqual(MA_OK, status)
            self.assertEqual(1, info.sun_warning)
            self.assertEqual(-1, info.identified)
            return
        self.fail("no daytime case")

    def test_invalid_arguments(self):
        status, _ = self.engine.body(9, 1765000000.0, 0, 0)
        self.assertEqual(MA_INVALID_ARGUMENT, status)
        status, _ = self.engine.body(0, 1765000000.0, 91, 0)
        self.assertEqual(MA_INVALID_ARGUMENT, status)
        status, _ = self.engine.body(0, 3.0e9, 0, 0)  # after 2050: outside the elements' validity
        self.assertEqual(MA_INVALID_ARGUMENT, status)
        status, _, info = self.engine.identify(1765000000.0, 0, 0, 0, 30, 0.5)
        self.assertEqual((MA_INVALID_ARGUMENT, -1), (status, info.identified))
        status, _, _ = self.engine.identify(1765000000.0, 0, 0, 0, 30, 46)
        self.assertEqual(MA_INVALID_ARGUMENT, status)
        self.assertEqual(MA_INVALID_ARGUMENT, self.engine.star_name(-1)[0])
        self.assertEqual(MA_INVALID_ARGUMENT, self.engine.star_name(self.engine.catalogue_size())[0])
        self.assertEqual((MA_OK, "Sirius"), self.engine.star_name(0))

    def test_fixture_is_current(self):
        # Compilers may differ in the last printed digit, so numbers match to 1e-6.
        close(self, json.loads(FIXTURE.read_text(encoding="utf-8")), json.loads(json.dumps(fixture(self.engine))), "$")


def close(case, a, b, where):
    if isinstance(a, dict):
        case.assertEqual(sorted(a), sorted(b), where)
        for k in a:
            close(case, a[k], b[k], f"{where}.{k}")
    elif isinstance(a, list):
        case.assertEqual(len(a), len(b), where)
        for i, (x, y) in enumerate(zip(a, b)):
            close(case, x, y, f"{where}[{i}]")
    elif isinstance(a, float) or isinstance(b, float):
        case.assertAlmostEqual(a, b, delta=1e-6, msg=where)
    else:
        case.assertEqual(a, b, where)


class LogicFixture(unittest.TestCase):
    def test_sky_logic_fixture_is_current(self):
        import sky_logic_fixture
        path = ROOT / "shared/conformance/sky_logic.json"
        before = path.read_text(encoding="utf-8")
        sky_logic_fixture.main()
        self.assertEqual(before, path.read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
