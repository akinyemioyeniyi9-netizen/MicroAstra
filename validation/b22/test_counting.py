"""B22 acceptance of the engine's object counting on synthetic disc scenes.

Predeclared engineering criteria (synthetic, before any device evidence):
  * separated discs (radius 4-9 px, noise up to +/-15, uneven light): exact count on >= 95 % of
    scenes and every counted centroid within 1 px of a true centre;
  * touching pairs: the reported range [count_low, count_high] contains the true count;
  * flat and random images: the engine abstains (MA_AMBIGUOUS) every time;
  * the shared fixture equals the engine's current output.
These test the algorithm, not optics or specimens. In CI a missing engine is a failure.
"""
import math
import os
import random
import unittest

from counting_engine import COUNTED, FIXTURE, MA_AMBIGUOUS, MA_OK, Engine, engine_path, fixture_text, \
    random_discs, scene


class CountingAcceptance(unittest.TestCase):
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
                         "Regenerate with: python3 validation/b22/counting_engine.py")

    def test_separated_discs(self):
        w, h = 200, 150
        exact = 0
        trials = 20
        for t in range(trials):
            rng = random.Random(t)
            discs = random_discs(w, h, rng.randint(5, 30), 4, 9, 3, 100 + t)
            status, info, objects = self.engine.count(scene(w, h, discs, rng.randint(0, 15), t), w, h)
            self.assertEqual(status, MA_OK, f"trial {t}")
            exact += info.counted == len(discs)
            for o in objects:
                if o.flags & COUNTED:
                    self.assertLess(min(math.hypot(o.cx - x, o.cy - y) for (x, y, _) in discs), 1.0)
        self.assertGreaterEqual(exact, 0.95 * trials)

    def test_touching_pairs_range_contains_truth(self):
        w, h = 200, 150
        evaluated = 0
        for t in range(10):
            rng = random.Random(50 + t)
            discs = random_discs(w, h, 12, 5, 7, 6, 300 + t)
            x, y, r = discs[0]
            # Add a disc touching the first one.
            a = rng.uniform(0, 2 * math.pi)
            nx, ny = x + 2 * r * 0.95 * math.cos(a), y + 2 * r * 0.95 * math.sin(a)
            if not (8 < nx < w - 8 and 8 < ny < h - 8):
                continue
            discs = [d for d in discs[1:] if math.hypot(d[0] - nx, d[1] - ny) > d[2] + r + 6] + [(x, y, r), (nx, ny, r)]
            status, info, _ = self.engine.count(scene(w, h, discs, 6, t), w, h)
            if status == MA_OK:
                evaluated += 1
                self.assertLessEqual(info.count_low, len(discs))
                self.assertGreaterEqual(info.count_high, len(discs), f"trial {t}")
        self.assertGreaterEqual(evaluated, 5)

    def test_abstains_without_objects(self):
        w, h = 160, 120
        self.assertEqual(self.engine.count(bytes([120] * (w * h)), w, h)[0], MA_AMBIGUOUS)
        rng = random.Random(9)
        for _ in range(5):
            noise = bytes(rng.randrange(256) for _ in range(w * h))
            self.assertEqual(self.engine.count(noise, w, h)[0], MA_AMBIGUOUS)


if __name__ == "__main__":
    unittest.main()
