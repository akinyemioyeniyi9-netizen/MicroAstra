"""B23 acceptance of the engine's star alignment, stacking and angular separation on synthetic fields.

Predeclared engineering criteria (synthetic, before any device evidence):
  * 6 random fields, 5 frames each, turns up to +/-3 degrees and shifts up to +/-25 px, noise +/-12: every frame
    aligned; transform error under 0.3 px at the frame corners; stacked rms error at most 60 % of a single frame's;
  * a frame of a different field is left out and the rest still stack;
  * flat frames: the engine abstains (MA_AMBIGUOUS);
  * angular separation equals the pinhole value to 1e-6 degrees and its uncertainty follows the inputs;
  * the shared fixture equals the engine's current output.
These test the algorithm, not optics or sky data. In CI a missing engine is a failure.
"""
import math
import os
import random
import unittest

from star_engine import FIXTURE, MA_AMBIGUOUS, MA_OK, Engine, engine_path, fixture_text, render, star_field


class StarStackAcceptance(unittest.TestCase):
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
                         "Regenerate with: python3 validation/b23/star_engine.py")

    def test_random_fields_align_and_stack(self):
        w, h = 200, 160
        for t in range(6):
            rng = random.Random(t)
            stars = star_field(w, h, rng.randint(25, 45), 700 + t)
            moves = [(0.0, 0.0, 0.0)] + [(rng.uniform(-3, 3), rng.uniform(-25, 25), rng.uniform(-25, 25)) for _ in range(4)]
            frames = [render(stars, w, h, a, tx, ty, 12, 10 * t + i) for i, (a, tx, ty) in enumerate(moves)]
            status, info, out = self.engine.stack(frames, w, h)
            self.assertEqual(status, MA_OK, f"field {t}")
            self.assertEqual(info.aligned_mask, 0b11111, f"field {t}")
            r = info.reference_frame
            ar, rx0, ry0 = math.radians(moves[r][0]), moves[r][1], moves[r][2]
            for i, (a_deg, tx, ty) in enumerate(moves):
                a, e = math.radians(a_deg), math.radians(info.angle_deg[i])
                for qx, qy in [(20, 20), (w - 20, 20), (20, h - 20), (w - 20, h - 20)]:
                    wx, wy = math.cos(a) * qx - math.sin(a) * qy + tx, math.sin(a) * qx + math.cos(a) * qy + ty
                    rx = math.cos(ar) * (wx - rx0) + math.sin(ar) * (wy - ry0)
                    ry = -math.sin(ar) * (wx - rx0) + math.cos(ar) * (wy - ry0)
                    ex = math.cos(e) * qx - math.sin(e) * qy + info.dx[i]
                    ey = math.sin(e) * qx + math.cos(e) * qy + info.dy[i]
                    if i != r:
                        self.assertLess(math.hypot(ex - rx, ey - ry), 0.3, f"field {t} frame {i}")
            clean = render(stars, w, h, *moves[r], 0, 0)
            inner = [y * w + x for y in range(40, h - 40) for x in range(40, w - 40)]
            e_stack = math.sqrt(sum((out[k] - clean[k]) ** 2 for k in inner) / len(inner))
            e_single = math.sqrt(sum((frames[r][k] - clean[k]) ** 2 for k in inner) / len(inner))
            self.assertLess(e_stack, 0.6 * e_single, f"field {t}")

    def test_stray_frame_left_out(self):
        w, h = 200, 160
        stars = star_field(w, h, 40, 1)
        frames = [render(stars, w, h, a, tx, ty, 10, i) for i, (a, tx, ty) in enumerate([(0, 0, 0), (1, 5, 3), (-1, -4, 6)])]
        frames.append(render(star_field(w, h, 60, 2), w, h, 0, 0, 0, 10, 9))
        status, info, _ = self.engine.stack(frames, w, h)
        self.assertEqual(status, MA_OK)
        self.assertEqual(info.aligned_mask, 0b0111)

    def test_flat_frames_abstain(self):
        w, h = 120, 100
        for value in (0, 90, 255):
            status, _, _ = self.engine.stack([bytes([value] * (w * h))] * 3, w, h)
            self.assertEqual(status, MA_AMBIGUOUS)

    def test_angular_separation(self):
        for (fx, p0, p1) in [(1000.0, (500, 400), (1500, 400)), (2800.0, (100, 900), (1900, 300)),
                             (640.0, (320, 240), (321, 240))]:
            status, a = self.engine.angle(fx, fx, 500, 400, 0.0, p0, p1, 0.0)
            self.assertEqual(status, MA_OK)
            u = [(p0[0] - 500) / fx, (p0[1] - 400) / fx, 1.0]
            v = [(p1[0] - 500) / fx, (p1[1] - 400) / fx, 1.0]
            dot = sum(x * y for x, y in zip(u, v))
            truth = math.degrees(math.acos(dot / math.sqrt(sum(x * x for x in u) * sum(x * x for x in v))))
            self.assertAlmostEqual(a.angle_deg, truth, delta=1e-6)
        status, a = self.engine.angle(1000, 1000, 500, 400, 0.02, (490, 400), (510, 400), 0.0)
        self.assertAlmostEqual(a.angle_u_deg / a.angle_deg, 0.02, delta=1e-3)
        status, _ = self.engine.angle(0, 1000, 500, 400, 0.0, (0, 0), (1, 1), 0.0)
        self.assertNotEqual(status, MA_OK)


if __name__ == "__main__":
    unittest.main()
