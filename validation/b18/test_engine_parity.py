"""C++ engine versus Python oracle parity (B19). Synthetic only.

Set MICROASTRA_CORE_LIB to the host shared engine (build/libmicroastra_core_host.so or .dylib).
In CI (CI=true) a missing engine is a failure, not a skip.
"""
import os
import random
import unittest

from engine_oracle import BURST_FIXTURE, FIXTURE, MA_AMBIGUOUS, MA_OK, Engine, blotches, burst_cases, \
    burst_fixture_text, cases, engine_path, fixture_text, oracle_burst, oracle_register, oracle_stack, quantise, \
    shift8
from imaging import noisy, shifted, synthetic


class FixtureTests(unittest.TestCase):
    def test_shared_fixture_is_current(self):
        self.assertEqual(FIXTURE.read_text(), fixture_text(),
                         "Regenerate with: python3 validation/b18/engine_oracle.py")

    def test_burst_fixture_is_current(self):
        self.assertEqual(BURST_FIXTURE.read_text(), burst_fixture_text(),
                         "Regenerate with: python3 validation/b18/engine_oracle.py")

    def test_burst_oracle_recovers_applied_shifts(self):
        for case in burst_cases():
            status, total, _, _, _ = oracle_burst(case["frames"])
            if case["name"].endswith("ambiguous"):
                self.assertEqual(status, MA_AMBIGUOUS)
            else:
                self.assertEqual((status, total), (MA_OK, [tuple(s) for s in case["applied"]]))


class EngineParityTests(unittest.TestCase):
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

    def test_fixed_cases_match_oracle(self):
        for case in cases():
            with self.subTest(case=case["name"]):
                expected = oracle_stack(case["frames"], case["radius"])
                got = self.engine.stack(case["frames"], case["radius"])
                self.assertEqual(got[0], expected[0])
                if expected[0] == MA_OK:
                    self.assertEqual(got[1], expected[1])
                    self.assertEqual(got[2], expected[2])
                    self.assertEqual(expected[1], [tuple(s) for s in case["applied"]])

    def test_random_shifts_match_oracle(self):
        rng = random.Random(1909)
        for trial in range(24):
            seed = rng.randrange(1000)
            radius = rng.randint(1, 4)
            dx, dy = rng.randint(-radius, radius), rng.randint(-radius, radius)
            size = rng.choice((20, 28, 36))
            truth = quantise(synthetic(seed, size))
            moving = quantise(noisy(shifted([[v / 255 for v in r] for r in truth], dx, dy), seed, 0.02))
            with self.subTest(trial=trial, seed=seed, radius=radius, shift=(dx, dy)):
                self.assertEqual(self.engine.register(truth, moving, radius),
                                 oracle_register(truth, moving, radius))

    def test_burst_cases_match_oracle(self):
        for case in burst_cases():
            with self.subTest(case=case["name"]):
                expected = oracle_burst(case["frames"])
                got = self.engine.burst(case["frames"])
                self.assertEqual(got[0], expected[0])
                if expected[0] == MA_OK:
                    self.assertEqual(got[1:], expected[1:])

    def test_random_bursts_match_oracle(self):
        rng = random.Random(2026)
        for trial in range(4):
            seed = rng.randrange(1000)
            base = blotches(seed, 72, 64)
            shifts = [(0, 0)] + [(rng.randint(-18, 18), rng.randint(-18, 18)) for _ in range(2)]
            frames = [shift8(base, dx, dy) for dx, dy in shifts]
            with self.subTest(trial=trial, seed=seed, shifts=shifts):
                expected = oracle_burst(frames)
                self.assertEqual((expected[0], expected[1]), (MA_OK, shifts))
                self.assertEqual(self.engine.burst(frames), expected)

    def test_ambiguous_flat_frames(self):
        flat = [[77] * 12 for _ in range(12)]
        self.assertEqual(self.engine.register(flat, flat, 2)[0], MA_AMBIGUOUS)
        self.assertEqual(oracle_register(flat, flat, 2)[0], MA_AMBIGUOUS)


if __name__ == "__main__":
    unittest.main()
