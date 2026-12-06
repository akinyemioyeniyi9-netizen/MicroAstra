"""B26 acceptance of the engine's lucky imaging on synthetic planets.

Predeclared engineering criteria (synthetic, before any device evidence):
  * 3 random sequences of 12 frames, blur 0-5 box passes, shifts up to +/-22 px across and +/-15 px down, noise +/-6,
    keeping 25 %: the reference frame has the least blur; the selected frames are on average at least 1 pass sharper
    than all frames; every selected frame aligns and its shift is recovered exactly;
  * the 25 % lucky stack is closer to the sharp, noiseless disc (rms) than the mean of all 12 aligned frames;
  * with every frame kept, the stack's estimated noise is at most 50 % of the reference frame's;
  * a featureless frame is never stacked, and featureless sequences abstain (MA_AMBIGUOUS);
  * the shared fixture equals the engine's current output.
These test the algorithm, not optics or atmosphere. In CI a missing engine is a failure.
"""
import json
import math
import os
import random
import unittest

from lucky_engine import FIXTURE, MA_AMBIGUOUS, MA_OK, MARGIN, Engine, Planets, engine_path, fixture_text, quantise

W, H = 224, 176


def crop(img, x0, y0, w, h):
    return [img[(y0 + y) * W + x0 + x] for y in range(h) for x in range(w)]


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
        case.assertAlmostEqual(a, b, delta=1e-6, msg=f"{where}; regenerate with python3 validation/b26/lucky_engine.py")
    else:
        case.assertEqual(a, b, where)


def rms(a, b):
    return math.sqrt(sum((x - y) ** 2 for x, y in zip(a, b)) / len(a))


class LuckyAcceptance(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        path = engine_path()
        if path is None or not path.exists():
            if os.environ.get("CI"):
                raise AssertionError("MICROASTRA_CORE_LIB must point at the host engine in CI")
            raise unittest.SkipTest("MICROASTRA_CORE_LIB not set")
        cls.engine = Engine(path)
        cls.planets = Planets(W, H)

    @classmethod
    def tearDownClass(cls):
        cls.engine.close()

    def test_shared_fixture_is_current(self):
        # Sharpness is printed to 6 decimals, so compilers may differ in the last digit; it matches to 1e-6.
        close(self, json.loads(FIXTURE.read_text()), json.loads(fixture_text(self.engine)), "$")

    def test_random_sequences(self):
        ow, oh = W - 2 * MARGIN, H - 2 * MARGIN
        for t in range(3):
            rng = random.Random(2600 + t)
            blur = [rng.randint(0, 5) for _ in range(12)]
            blur[rng.randrange(12)] = 0
            shifts = [(rng.randint(-22, 22), rng.randint(-15, 15)) for _ in range(12)]
            frames = [self.planets.frame(sx, sy, blur[i], 6, rng) for i, (sx, sy) in enumerate(shifts)]
            status, info, lucky = self.engine.lucky(frames, W, H, 25)
            self.assertEqual(status, MA_OK)
            ref = info.reference_frame
            self.assertEqual(blur[ref], min(blur))
            selected = [i for i in range(12) if info.selected_mask >> i & 1]
            self.assertEqual(len(selected), 3)
            self.assertEqual(info.stacked_mask, info.selected_mask)
            self.assertLessEqual(sum(blur[i] for i in selected) / 3, sum(blur) / 12 - 1)
            for i in selected:
                self.assertEqual((info.dx[i], info.dy[i]),
                                 (shifts[i][0] - shifts[ref][0], shifts[i][1] - shifts[ref][1]))
            truth = crop(self.planets.truth(*shifts[ref]), MARGIN, MARGIN, ow, oh)
            status_all, info_all, mean_all = self.engine.lucky(frames, W, H, 100)
            self.assertEqual(status_all, MA_OK)
            self.assertEqual(info_all.stacked_mask, 0xFFF)
            self.assertEqual(info_all.reference_frame, ref)
            self.assertLess(rms(list(lucky), truth), rms(list(mean_all), truth))
            self.assertLessEqual(info_all.stack_noise, 0.5 * info_all.reference_noise)

    def test_featureless_frames(self):
        rng = random.Random(9)
        disc = quantise(self.planets.truth(0, 0), 4, rng)
        flat = bytes([40] * (W * H))
        status, info, _ = self.engine.lucky([disc, flat, disc], W, H, 100)
        self.assertEqual(status, MA_OK)
        self.assertEqual(info.stacked_mask & 0b010, 0)
        status, info, _ = self.engine.lucky([flat, flat, flat], W, H, 100)
        self.assertEqual(status, MA_AMBIGUOUS)


class LogicFixture(unittest.TestCase):
    def test_lucky_logic_fixture_is_current(self):
        import lucky_logic_fixture
        before = lucky_logic_fixture.PATH.read_text(encoding="utf-8")
        lucky_logic_fixture.main()
        self.assertEqual(before, lucky_logic_fixture.PATH.read_text(encoding="utf-8"),
                         "Regenerate with: python3 validation/b26/lucky_logic_fixture.py")


if __name__ == "__main__":
    unittest.main()
