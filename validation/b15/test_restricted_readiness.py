import copy
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest import mock
import zipfile

from check_restricted_readiness import ALWAYS_FALSE, ROOT, android_switches, ios_switches, load, validate
from inspect_build import inspect_apk, inspect_ios

def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")

class ReleaseGateTests(unittest.TestCase):
    def setUp(self):
        self.policy, self.baseline, self.device, self.android, self.ios = copy.deepcopy(load())

    def check(self):
        validate(self.policy, self.baseline, self.device, self.android, self.ios)

    def test_current_ledgers_pass(self):
        self.check()

    def test_reject_release_distribution_or_spend(self):
        for key in ALWAYS_FALSE:
            with self.subTest(key=key):
                self.policy[key] = True
                with self.assertRaises(ValueError):
                    self.check()
                self.policy[key] = False

    def test_reject_platform_release(self):
        self.policy["platforms"][0]["production_ready"] = True
        with self.assertRaises(ValueError):
            self.check()

    def test_reject_review_clearance(self):
        self.policy["reviews"]["dependency_licensing"] = "PASSED"
        with self.assertRaises(ValueError):
            self.check()

    def test_release_camera_always_blocked(self):
        for platform in ("android", "ios"):
            for authorised in (False, True):
                with self.subTest(platform=platform, authorised=authorised):
                    switches = copy.deepcopy(getattr(self, platform))
                    switches["release"] = True
                    setattr(self, platform, switches)
                    self.policy["camera_activation_authorised"] = authorised
                    with self.assertRaises(ValueError):
                        self.check()
                    self.setUp()

    def test_development_camera_needs_authorisation(self):
        record = self.policy.pop("camera_activation_record")
        self.policy["camera_activation_authorised"] = False
        for platform in ("android", "ios"):
            with self.subTest(platform=platform):
                getattr(self, platform)["debug"] = True
                with self.assertRaises(ValueError):
                    self.check()
        self.policy["camera_activation_authorised"] = True
        with self.assertRaises(ValueError):  # authorised but no record
            self.check()
        self.policy["camera_activation_record"] = record
        self.check()

    def test_camera_record_is_limited_and_complete(self):
        for key, value in (("scope", "ALL_BUILDS"), ("authorised_by", "Agent"), ("instruction_date", "soon"), ("safety", " ")):
            with self.subTest(key=key):
                self.policy["camera_activation_record"][key] = value
                with self.assertRaises(ValueError):
                    self.check()
                self.setUp()
        del self.policy["camera_activation_record"]["safety"]
        with self.assertRaises(ValueError):
            self.check()
        self.setUp()
        self.policy["camera_activation_authorised"] = False
        self.android["debug"] = self.ios["debug"] = False
        with self.assertRaises(ValueError):  # stale record without authorisation
            self.check()

    def test_scientific_pass_needs_activation(self):
        row = self.baseline["results"][0]
        row.update(status="PASS", device_model="Example phone", evidence_ref="docs/evidence/x.md", measured_result="observed")
        self.policy["platforms"][0]["physical_validation"] = "PARTIAL"
        with self.assertRaises(ValueError):
            self.check()
        row["status"] = "FAIL"
        self.check()

    def test_physical_status_must_match_records(self):
        self.policy["platforms"][1]["physical_validation"] = "NOT_TESTED"
        with self.assertRaises(ValueError):
            self.check()
        self.setUp()
        self.policy["platforms"][0]["physical_validation"] = "PARTIAL"
        with self.assertRaises(ValueError):
            self.check()
        self.setUp()
        self.policy["platforms"][1]["physical_validation"] = "PASSED"
        with self.assertRaises(ValueError):
            self.check()

    def test_unevidenced_result_rejected(self):
        self.baseline["physical_checks"][0]["status"] = "PASS"
        with self.assertRaises(ValueError):
            self.check()

    def test_source_switch_parsing(self):
        gradle = read("android/app/build.gradle.kts")
        # Development builds carry the camera under the Sponsor record; release builds never do.
        self.assertEqual(android_switches(gradle), {"debug": True, "release": False})
        with self.assertRaises(ValueError):
            android_switches(gradle.replace('getByName("release") { buildConfigField("boolean", "CAPTURE_VALIDATION_ENABLED", "false") }', ""))
        on = gradle.replace('getByName("release") { buildConfigField("boolean", "CAPTURE_VALIDATION_ENABLED", "false") }',
                            'getByName("release") { buildConfigField("boolean", "CAPTURE_VALIDATION_ENABLED", "true") }')
        self.assertTrue(android_switches(on)["release"])
        pbx, plist, swift = read("ios/MicroAstra.xcodeproj/project.pbxproj"), read("ios/App/Info.plist"), read("ios/Sources/StandardCamera.swift")
        self.assertEqual(ios_switches(pbx, plist, swift), {"debug": True, "release": False})
        self.assertTrue(ios_switches(pbx.replace("name = Release; buildSettings = {MA_CAPTURE_VALIDATION_ENABLED = NO;",
                                                 "name = Release; buildSettings = {MA_CAPTURE_VALIDATION_ENABLED = YES;"), plist, swift)["release"])
        for bad in (
            (pbx.replace("MA_CAPTURE_VALIDATION_ENABLED = NO; ", "", 1), plist, swift),
            (pbx.replace("MA_CAPTURE_VALIDATION_ENABLED = YES; ", "", 1), plist, swift),
            (pbx, plist.replace("$(MA_CAPTURE_VALIDATION_ENABLED)", "YES"), swift),
            (pbx, plist, swift.replace('== "YES" }', '!= "NO" }')),
            (pbx, plist, swift + "\nlet captureValidationEnabled = true\n"),
        ):
            with self.assertRaises(ValueError):
                ios_switches(*bad)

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

    def test_ios_structure_platform_and_camera_switch(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "MicroAstra.app"
            path.mkdir()
            info = {"CFBundleIdentifier": "com.microastra.foundation", "CFBundleExecutable": "MicroAstra",
                    "CFBundleSupportedPlatforms": ["iPhoneSimulator"], "MACaptureValidationEnabled": "NO"}
            (path / "MicroAstra").write_bytes(b"\xca\xfe\xba\xbe" + b"fixture")
            (path / "Info.plist").write_bytes(plistlib.dumps(info))
            self.assertEqual(inspect_ios(path)["kind"], "SIMULATOR_APP")
            for key, value in (("MACaptureValidationEnabled", "MAYBE"), ("CFBundleSupportedPlatforms", ["iPhoneOS"])):
                bad = dict(info, **{key: value})
                (path / "Info.plist").write_bytes(plistlib.dumps(bad))
                with self.assertRaises(ValueError):
                    inspect_ios(path)
            # YES is accepted only while the ledger authorises the development camera.
            (path / "Info.plist").write_bytes(plistlib.dumps(dict(info, MACaptureValidationEnabled="YES")))
            with mock.patch("inspect_build.camera_switch_expected", return_value="NO"):
                with self.assertRaises(ValueError):
                    inspect_ios(path)
            with mock.patch("inspect_build.camera_switch_expected", return_value="YES"):
                self.assertEqual(inspect_ios(path)["kind"], "SIMULATOR_APP")

if __name__ == "__main__":
    unittest.main()
