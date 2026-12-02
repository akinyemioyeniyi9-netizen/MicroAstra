import math
import unittest
from imaging import *
from benchmark import run,SEEDS

class ImagingTests(unittest.TestCase):
    def test_integer_shift(self):
        a=synthetic(11)
        self.assertEqual(register(a,shifted(a,-2,1)),(-2,1))
    def test_ambiguous(self):
        a=[[0.5]*16 for _ in range(16)]
        with self.assertRaises(ValueError): register(a,a)
    def test_invalid(self):
        for a in ([],[[math.nan]],[[1.1]],[[0.2],[0.2,0.3]]):
            with self.assertRaises(ValueError): shape(a)
    def test_mismatch(self):
        with self.assertRaises(ValueError): register(synthetic(1),synthetic(1,24))
    def test_bounds(self):
        with self.assertRaises(ValueError): aligned_stack([synthetic(1)],3)
        with self.assertRaises(ValueError): register(synthetic(1),synthetic(1),5)
    def test_exact_phase_roundtrip(self):
        a=synthetic(13)
        self.assertEqual(phase_interlace(phase_samples(a)),a)
    def test_missing_phase_rejected(self):
        p=phase_samples(synthetic(13)); p.pop((1,1))
        with self.assertRaises(ValueError): phase_interlace(p)
    def test_focus_output_is_observed(self):
        f=focus_pair(synthetic(11)); out=focus_stack(f)
        for y,row in enumerate(out,2):
            for x,v in enumerate(row,2):
                self.assertIn(v,[a[y][x] for a in f])
    def test_identical_rmse(self):
        a=synthetic(1)
        self.assertEqual(rmse(a,a),0)
        self.assertIsNone(psnr(a,a))
    def test_synthetic_benchmark(self):
        r=run()
        self.assertEqual(r["physical_validation"],"NOT_TESTED")
        self.assertEqual(r["registration_exact_count"],len(SEEDS))
        for row in r["rows"]:
            self.assertLess(row["noise_aligned_rmse"],row["noise_single_rmse"])
            self.assertLess(row["noise_aligned_rmse"],row["noise_unaligned_rmse"])
            self.assertLess(row["focus_stack_rmse"],row["focus_best_single_rmse"])
            self.assertEqual(row["phase_interlaced_rmse_to_blurred"],0)
            self.assertGreater(row["phase_interlaced_rmse_to_unblurred"],0)

if __name__=="__main__":
    unittest.main()
