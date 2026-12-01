import copy
import json
from pathlib import Path
import unittest
from check_pending_baseline import validate

class BaselineTests(unittest.TestCase):
    def setUp(self):
        self.data = json.loads(Path(__file__).with_name("physical_baseline.json").read_text(encoding="utf-8"))

    def test_complete_pending_baseline(self):
        self.assertEqual(validate(self.data), (20, 22))

    def test_reject_missing_or_duplicate_target(self):
        for duplicate in (False, True):
            data = copy.deepcopy(self.data)
            if duplicate:
                data["results"][1] = data["results"][0]
            else:
                data["results"].pop()
            with self.assertRaises(ValueError):
                validate(data)

    def test_reject_unverified_pass_or_measurement(self):
        for field, value in (("status", "PASS"), ("measured_result", 0), ("evidence_ref", "synthetic")):
            data = copy.deepcopy(self.data)
            data["results"][0][field] = value
            with self.assertRaises(ValueError):
                validate(data)

    def test_reject_invented_device_or_physical_check(self):
        self.data["platforms"][0]["device_model"] = "unverified"
        with self.assertRaises(ValueError):
            validate(self.data)
        self.data["platforms"][0]["device_model"] = None
        self.data["physical_checks"][0]["status"] = "PASS"
        with self.assertRaises(ValueError):
            validate(self.data)

    def test_reject_missing_check(self):
        self.data["physical_checks"].pop()
        with self.assertRaises(ValueError):
            validate(self.data)

if __name__ == "__main__":
    unittest.main()
