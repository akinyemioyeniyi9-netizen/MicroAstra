import copy
import json
from pathlib import Path
import unittest
from check_pending_baseline import validate, summary

class BaselineTests(unittest.TestCase):
    def setUp(self):
        self.data = json.loads(Path(__file__).with_name("physical_baseline.json").read_text(encoding="utf-8"))

    def test_current_ledger(self):
        self.assertEqual(validate(self.data), (20, 22))
        self.assertEqual(summary(self.data)["PASS"], 1)

    def test_reject_missing_or_duplicate_target(self):
        for duplicate in (False, True):
            data = copy.deepcopy(self.data)
            if duplicate:
                data["results"][1] = data["results"][0]
            else:
                data["results"].pop()
            with self.assertRaises(ValueError):
                validate(data)

    def test_reject_result_without_evidence(self):
        for status in ("PASS", "FAIL"):
            data = copy.deepcopy(self.data)
            data["results"][0]["status"] = status
            with self.assertRaises(ValueError):
                validate(data)

    def test_reject_evidence_on_untested_row(self):
        for field, value in (("measured_result", "0"), ("evidence_ref", "synthetic")):
            data = copy.deepcopy(self.data)
            data["results"][0][field] = value
            with self.assertRaises(ValueError):
                validate(data)

    def test_accept_recorded_failure_with_evidence(self):
        row = self.data["results"][0]
        row.update(status="FAIL", device_model="Example phone", evidence_ref="docs/evidence/example.md",
                   measured_result="Fibres not distinguishable at default zoom")
        self.assertEqual(validate(self.data), (20, 22))

    def test_reject_unknown_status(self):
        self.data["results"][0]["status"] = "PASSED_PROBABLY"
        with self.assertRaises(ValueError):
            validate(self.data)

    def test_reject_invented_device_or_physical_check(self):
        self.data["platforms"][0]["device_model"] = "unverified"
        with self.assertRaises(ValueError):
            validate(self.data)
        self.data["platforms"][0]["device_model"] = None
        self.data["physical_checks"][0]["status"] = "PASS"
        with self.assertRaises(ValueError):
            validate(self.data)

    def test_reject_device_result_without_device(self):
        ios = next(p for p in self.data["platforms"] if p["platform"] == "iOS")
        ios["device_model"] = None
        with self.assertRaises(ValueError):
            validate(self.data)

    def test_reject_missing_check(self):
        self.data["physical_checks"].pop()
        with self.assertRaises(ValueError):
            validate(self.data)

if __name__ == "__main__":
    unittest.main()
