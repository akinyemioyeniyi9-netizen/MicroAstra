import copy
import json
from pathlib import Path
import plistlib
import tempfile
import unittest
import zipfile

from check_restricted_readiness import ROOT, FALSE_FIELDS, validate
from inspect_build import inspect_apk, inspect_ios

class RestrictedReadinessTests(unittest.TestCase):
    def setUp(self):
        self.policy = json.loads((ROOT / "validation/b15/restricted_readiness.json").read_text())
        self.baseline = json.loads((ROOT / "validation/b14/physical_baseline.json").read_text())
        self.android = (ROOT / "android/app/build.gradle.kts").read_text()
        self.ios = (ROOT / "ios/Sources/StandardCamera.swift").read_text()

    def check(self):
        validate(self.policy, self.baseline, self.android, self.ios)

    def test_current_restrictions(self):
        self.check()

    def test_reject_each_activation(self):
        for key in FALSE_FIELDS:
            with self.subTest(key=key):
                self.policy[key] = True
                with self.assertRaises(ValueError):
                    self.check()
                self.policy[key] = False

    def test_reject_platform_release(self):
        self.policy["platforms"][0]["production_ready"] = True
        with self.assertRaises(ValueError):
            self.check()

    def test_reject_invented_physical_result(self):
        self.baseline["results"][0]["status"] = "PASS"
        with self.assertRaises(ValueError):
            self.check()

    def test_reject_review_clearance(self):
        self.policy["reviews"]["dependency_licensing"] = "PASSED"
        with self.assertRaises(ValueError):
            self.check()

    def test_reject_camera_switch_changes(self):
        self.android = self.android.replace('"CAPTURE_VALIDATION_ENABLED", "false"', '"CAPTURE_VALIDATION_ENABLED", "true"')
        with self.assertRaises(ValueError):
            self.check()
        self.android = (ROOT / "android/app/build.gradle.kts").read_text()
        self.ios = self.ios.replace("let captureValidationEnabled = false", "let captureValidationEnabled = true")
        with self.assertRaises(ValueError):
            self.check()

    def test_apk_structure(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "app-debug.apk"
            with zipfile.ZipFile(path, "w") as z:
                z.writestr("AndroidManifest.xml", b"fixture")
                z.writestr("classes.dex", b"fixture")
                z.writestr("lib/arm64-v8a/libmicroastra_jni.so", b"fixture")
            self.assertEqual(inspect_apk(path)["kind"], "DEBUG_APK")
            with zipfile.ZipFile(path, "w") as z:
                z.writestr("AndroidManifest.xml", b"fixture")
            with self.assertRaises(ValueError):
                inspect_apk(path)

    def test_ios_structure_and_platform(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "MicroAstra.app"
            path.mkdir()
            info = {"CFBundleIdentifier": "com.microastra.foundation", "CFBundleExecutable": "MicroAstra",
                    "CFBundleSupportedPlatforms": ["iPhoneSimulator"]}
            (path / "MicroAstra").write_bytes(b"\xca\xfe\xba\xbe" + b"fixture")
            (path / "Info.plist").write_bytes(plistlib.dumps(info))
            self.assertEqual(inspect_ios(path)["kind"], "SIMULATOR_APP")
            info["CFBundleSupportedPlatforms"] = ["iPhoneOS"]
            (path / "Info.plist").write_bytes(plistlib.dumps(info))
            with self.assertRaises(ValueError):
                inspect_ios(path)

if __name__ == "__main__":
    unittest.main()
