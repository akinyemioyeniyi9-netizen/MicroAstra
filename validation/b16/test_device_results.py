import copy
import json
from pathlib import Path
import unittest
from check_device_results import validate

class DeviceResultsTests(unittest.TestCase):
    def setUp(self):
        self.data = json.loads(Path(__file__).with_name("iphone_device_results.json").read_text(encoding="utf-8"))

    def test_recorded_b16_results(self):
        self.assertEqual(validate(self.data), {"total": 20, "pass": 18, "fail": 1, "not_tested": 1})
        failed = [g["covers"] for g in self.data["outcomes"] if g["status"] == "FAIL"]
        self.assertEqual(failed, [["Light and dark appearance"]])

    def test_reject_inflated_summary(self):
        self.data["summary"]["pass"] = 20
        with self.assertRaises(ValueError):
            validate(self.data)

    def test_reject_failure_without_follow_up(self):
        for g in self.data["outcomes"]:
            g.pop("follow_up", None)
        with self.assertRaises(ValueError):
            validate(self.data)

    def test_reject_simulator_as_device_evidence(self):
        self.data["evidence_class"] = "SIMULATOR"
        with self.assertRaises(ValueError):
            validate(self.data)

    def test_reject_missing_device_or_unexplained_build(self):
        for mutate in (lambda d: d.update(device_model=""), lambda d: d["build"].pop("note")):
            data = copy.deepcopy(self.data)
            mutate(data)
            with self.assertRaises(ValueError):
                validate(data)

if __name__ == "__main__":
    unittest.main()
