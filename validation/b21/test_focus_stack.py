"""B21 acceptance of the engine's focus stacking on synthetic focus sweeps.

Predeclared engineering criteria (synthetic, before any device evidence):
  * relative shifts between frames recovered exactly;
  * the chosen frame equals the in-focus frame on >= 95 % of pixels at least 10 px from a band edge;
  * the stacked image is closer to the sharp scene than the best single frame (mean absolute error
    at most 60 % of the best single frame's);
  * the shared fixture equals the engine's current output.
These test the algorithm, not optics. Set MICROASTRA_CORE_LIB to the host engine; in CI a missing
engine is a failure, not a skip.
"""
import os
import random
import unittest

from focus_engine import BORDER, FIXTURE, MA_OK, Engine, band_focus, engine_path, fixture_text, sweep


class FocusStackAcceptance(unittest.TestCase):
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

    def test_shared_fixture_is_current(self):
        self.assertEqual(FIXTURE.read_text(), fixture_text(self.engine),
                         "Regenerate with: python3 validation/b21/focus_engine.py")

    def test_random_sweeps(self):
        rng = random.Random(21)
        w, h = 120, 100
        for trial in range(4):
            count = rng.choice([3, 5])
            shifts = [(0, 0)] + [(rng.randint(-12, 12), rng.randint(-12, 12)) for _ in range(count - 1)]
            frames, scene, sw = sweep(w, h, count, shifts, 500 + trial)
            status, info, out, index = self.engine.stack(frames, w, h)
            self.assertEqual(status, MA_OK)
            ref = info.reference_frame
            for i in range(count):
                self.assertEqual((info.dx[i], info.dy[i]),
                                 (shifts[i][0] - shifts[ref][0], shifts[i][1] - shifts[ref][1]))
            ow, oh = info.width, info.height
            checked = correct = 0
            err_stack = 0.0
            err_frames = [0.0] * count
            for y in range(oh):
                for x in range(ow):
                    sx, sy = x + BORDER - shifts[ref][0] + 20, y + BORDER - shifts[ref][1] + 20
                    truth = scene[sy * sw + sx]
                    err_stack += abs(out[y * ow + x] - truth)
                    for i in range(count):
                        fx, fy = x + BORDER + info.dx[i], y + BORDER + info.dy[i]
                        err_frames[i] += abs(frames[i][fy * w + fx] - truth)
                    if min(abs(sx - sw // 3), abs(sx - 2 * sw // 3)) < 10:
                        continue
                    checked += 1
                    correct += index[y * ow + x] == band_focus(sx, sw, count)
            self.assertGreaterEqual(correct, 0.95 * checked, f"trial {trial}")
            self.assertLessEqual(err_stack, 0.6 * min(err_frames), f"trial {trial}")


if __name__ == "__main__":
    unittest.main()
