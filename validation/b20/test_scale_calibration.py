"""B20 statistical acceptance of the engine's scale calibration on rendered known-pitch targets.

Predeclared engineering criteria (synthetic, before any device evidence):
  * accepted on >= 95 % of valid targets (pitch 5-30 px, tilt up to 10 degrees, noise up to +/-20);
  * every accepted period within 0.5 % of truth;
  * coverage: |error| <= 2 u (k=2) on >= 90 % of accepted targets, so the reported uncertainty is
    not overconfident;
  * negative controls (flat field, random noise) are refused every time.
These test the algorithm, not optics. Set MICROASTRA_CORE_LIB to the host engine; in CI a missing
engine is a failure, not a skip.
"""
import os
import random
import unittest

from measurement_engine import FIXTURE, MA_AMBIGUOUS, MA_OK, Engine, engine_path, fixture_text, render_target, \
    segment_across


class FixtureTests(unittest.TestCase):
    def test_shared_fixture_is_current(self):
        self.assertEqual(FIXTURE.read_text(), fixture_text(),
                         "Regenerate with: python3 validation/b20/measurement_engine.py")


class ScaleCalibrationAcceptance(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        path = engine_path()
        if path is None or not path.exists():
            if os.environ.get("CI"):
                raise AssertionError("MICROASTRA_CORE_LIB must point at the host engine in CI")
            raise unittest.SkipTest("MICROASTRA_CORE_LIB not set")
        cls.engine = Engine(path)

    @classmethod
    def tearDownClass(cls):
        cls.engine.close()

    def test_random_targets(self):
        rng = random.Random(2020)
        w, h = 220, 220
        trials, accepted, covered = 200, 0, 0
        worst = 0.0
        for i in range(trials):
            pitch = rng.uniform(5, 30)
            phi = rng.uniform(-40, 40)
            tilt = rng.uniform(-10, 10)
            img = render_target(w, h, pitch, phi, rng.uniform(0.8, 2.0), rng.uniform(0, 20), 7000 + i)
            seg = segment_across(w, h, phi, tilt, 100)
            status, out = self.engine.calibrate(img, w, h, seg, 1000.0)
            if status != MA_OK:
                continue
            accepted += 1
            err = abs(out.period_px - pitch)
            worst = max(worst, err / pitch)
            self.assertLess(err / pitch, 0.005, f"trial {i}: pitch {pitch:.3f} got {out.period_px:.3f}")
            if err <= 2 * out.period_u_px:
                covered += 1
        self.assertGreaterEqual(accepted, 0.95 * trials)
        self.assertGreaterEqual(covered, 0.90 * accepted, f"coverage {covered}/{accepted}")
        print(f"\nB20 synthetic: accepted {accepted}/{trials}, k=2 coverage {covered}/{accepted}, "
              f"worst relative error {worst:.5f}")

    def test_negative_controls_are_refused(self):
        w, h = 240, 120
        rng = random.Random(7)
        seg = (10, 60, 229, 60)
        flat = bytes([128] * (w * h))
        self.assertEqual(self.engine.calibrate(flat, w, h, seg, 1000.0)[0], MA_AMBIGUOUS)
        for _ in range(10):
            noise = bytes(rng.randrange(256) for _ in range(w * h))
            self.assertEqual(self.engine.calibrate(noise, w, h, seg, 1000.0)[0], MA_AMBIGUOUS)


if __name__ == "__main__":
    unittest.main()
