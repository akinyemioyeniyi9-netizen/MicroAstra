"""Independent known-transform geometry checks for B19 consolidation.

Synthetic geometry only. These are not engine parity, image registration,
physical optics or device tests. The matrix maps reference to moving pixels.
Pixel-centre coverage is an analytic reference, not an OpenCV raster mask.
"""

import math
import unittest

WIDTH, HEIGHT = 384, 512
MAX_ERROR_PX = 3.0  # Existing PR24 known-transform acceptance criterion.
MIN_OVERLAP = 0.65  # Existing PR24 valid-overlap criterion.
IDENTITY = (1, 0, 0, 0, 1, 0, 0, 0, 1)


def translation(dx, dy):
    return (1, 0, dx, 0, 1, dy, 0, 0, 1)


def centred_similarity(degrees, scale, cx, cy):
    angle = math.radians(degrees)
    a, b = scale * math.cos(angle), scale * math.sin(angle)
    return (a, b, (1 - a) * cx - b * cy,
            -b, a, b * cx + (1 - a) * cy, 0, 0, 1)


def project(matrix, x, y):
    """Evaluate a homogeneous 3x3 map without an image-processing library."""
    a, b, c, d, e, f, g, h, i = matrix
    z = g * x + h * y + i
    if not math.isfinite(z) or z == 0:
        raise ValueError("undefined projective coordinate")
    result = ((a * x + b * y + c) / z, (d * x + e * y + f) / z)
    if not all(map(math.isfinite, result)):
        raise ValueError("non-finite projective coordinate")
    return result


def control_points(width, height):
    return ((0, 0), (width - 1, 0), (width - 1, height - 1),
            (0, height - 1), (width / 2, height / 2))


def max_control_error(expected, actual, width, height):
    return max(math.dist(project(expected, x, y), project(actual, x, y))
               for x, y in control_points(width, height))


def pixel_centre_overlap(matrix, width, height):
    """Fraction of reference pixel centres mapping inside the moving image."""
    if width <= 0 or height <= 0:
        raise ValueError("invalid image dimensions")
    # A horizon crossing the rectangle invalidates the finite mapping.
    g, h, i = matrix[6:9]
    denominators = [g * x + h * y + i for x, y in control_points(width, height)]
    if not all(map(math.isfinite, denominators)) or min(denominators) <= 0 <= max(denominators):
        raise ValueError("projective horizon intersects image")
    count = 0
    for y in range(height):
        for x in range(width):
            u, v = project(matrix, x, y)
            count += 0 <= u <= width - 1 and 0 <= v <= height - 1
    return count / (width * height)


# Ground truth from the existing PR24 controls, independent of any fitted model.
KNOWN_TRANSFORMS = (
    ("translation", translation(20, -18)),
    ("rotation_scale", centred_similarity(4, 1.04, 192, 256)),
    ("affine", (1.02, .045, -8, -.025, .98, 10, 0, 0, 1)),
    ("planar_perspective", (1, .03, -6, -.02, 1, 8, .00019, -.00013, 1)),
    ("brightness_offset_geometry", translation(8, -10)),
)


class GeometryOracleTests(unittest.TestCase):
    def test_translation_coordinates_and_exact_coverage(self):
        for dx, dy in ((0, 0), (20, -18), (-13, 9), (190, 0), (384, 0)):
            with self.subTest(dx=dx, dy=dy):
                matrix = translation(dx, dy)
                self.assertEqual(project(matrix, 41, 27), (41 + dx, 27 + dy))
                expected = max(0, WIDTH - abs(dx)) * max(0, HEIGHT - abs(dy)) / (WIDTH * HEIGHT)
                self.assertAlmostEqual(pixel_centre_overlap(matrix, WIDTH, HEIGHT), expected)

    def test_similarity_preserves_centre_and_scales_distance(self):
        cx, cy = 192, 256
        matrix = centred_similarity(4, 1.04, cx, cy)
        self.assertAlmostEqual(math.dist(project(matrix, cx, cy), (cx, cy)), 0)
        self.assertAlmostEqual(math.dist(project(matrix, cx + 50, cy), (cx, cy)), 52)

    def test_positive_controls_have_sufficient_ground_truth_overlap(self):
        for name, matrix in KNOWN_TRANSFORMS:
            with self.subTest(name=name):
                self.assertGreaterEqual(pixel_centre_overlap(matrix, WIDTH, HEIGHT), MIN_OVERLAP)

    def test_low_overlap_control_is_below_gate(self):
        self.assertLess(pixel_centre_overlap(translation(190, 0), WIDTH, HEIGHT), MIN_OVERLAP)

    def test_control_error_accepts_equivalent_homogeneous_matrices(self):
        for name, matrix in KNOWN_TRANSFORMS:
            with self.subTest(name=name):
                scaled = tuple(-7 * v for v in matrix)
                self.assertAlmostEqual(max_control_error(matrix, scaled, WIDTH, HEIGHT), 0)

    def test_control_error_detects_a_wrong_translation(self):
        expected = translation(20, -18)
        for error in (2, 3, 4):
            with self.subTest(error=error):
                candidate = translation(20 + error, -18)
                actual = max_control_error(expected, candidate, WIDTH, HEIGHT)
                self.assertAlmostEqual(actual, error)
                self.assertEqual(actual <= MAX_ERROR_PX, error <= 3)

    def test_control_error_detects_a_wrong_scale(self):
        matrix = centred_similarity(0, 1.02, WIDTH / 2, HEIGHT / 2)
        self.assertGreater(max_control_error(IDENTITY, matrix, WIDTH, HEIGHT), MAX_ERROR_PX)

    def test_horizon_and_nonfinite_mapping_rejected(self):
        with self.assertRaises(ValueError):
            pixel_centre_overlap((1, 0, 0, 0, 1, 0, 1, 0, -100), WIDTH, HEIGHT)
        with self.assertRaises(ValueError):
            project((math.inf, 0, 0, 0, 1, 0, 0, 0, 1), 1, 1)
        with self.assertRaises(ValueError):
            pixel_centre_overlap(IDENTITY, 0, HEIGHT)


if __name__ == "__main__":
    unittest.main()
