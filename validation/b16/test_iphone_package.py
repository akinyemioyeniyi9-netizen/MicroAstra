import plistlib
from pathlib import Path
import struct
import tempfile
import unittest
from unittest import mock
import zipfile
from iphone_package import PREFIX, inspect_ipa

def macho(platform=2, cpu=0x0100000C):
    return struct.pack("<8I6I", 0xFEEDFACF, cpu, 0, 2, 1, 24, 0, 0, 0x32, 24, platform, 0, 0, 0)

class PackageTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = Path(self.tmp.name) / "fixture.ipa"
        self.info = {"CFBundleIdentifier": "com.microastra.foundation",
                     "CFBundleExecutable": "MicroAstra", "CFBundleSupportedPlatforms": ["iPhoneOS"],
                     "MinimumOSVersion": "16.0", "UIDeviceFamily": [1, 2],
                     "NSCameraUsageDescription": "Existing declaration; disabled capture",
                     "MACaptureValidationEnabled": "NO"}
    def write(self, binary=None, extra=None):
        with zipfile.ZipFile(self.path, "w") as z:
            z.writestr(PREFIX + "Info.plist", plistlib.dumps(self.info))
            z.writestr(PREFIX + "MicroAstra", macho() if binary is None else binary)
            if extra:
                z.writestr(extra, b"fixture")
    def test_device(self):
        self.write()
        self.assertEqual(inspect_ipa(self.path)["installation"], "NOT_TESTED")
    def test_camera_switch_needs_authorisation(self):
        # Without the Sponsor record only NO is accepted; with it, YES is too. Missing or unresolved values never pass.
        for authorised, allowed in ((False, ("NO",)), (True, ("NO", "YES"))):
            with mock.patch("iphone_package.camera_authorised", return_value=authorised):
                for value in ("YES", "NO", None, "$(MA_CAPTURE_VALIDATION_ENABLED)"):
                    self.info.pop("MACaptureValidationEnabled", None)
                    if value is not None:
                        self.info["MACaptureValidationEnabled"] = value
                    self.write()
                    if value in allowed:
                        self.assertEqual(inspect_ipa(self.path)["camera_switch"], value)
                    else:
                        with self.assertRaises(ValueError):
                            inspect_ipa(self.path)
    def test_simulator(self):
        self.write(macho(platform=7))
        with self.assertRaises(ValueError):
            inspect_ipa(self.path)
    def test_wrong_cpu(self):
        self.write(macho(cpu=0x01000007))
        with self.assertRaises(ValueError):
            inspect_ipa(self.path)
    def test_unexpected_permission(self):
        self.info["NSMicrophoneUsageDescription"] = "fixture"
        self.write()
        with self.assertRaises(ValueError):
            inspect_ipa(self.path)
    def test_when_in_use_location_allowed(self):
        self.info["NSLocationWhenInUseUsageDescription"] = "fixture"
        self.write()
        inspect_ipa(self.path)
    def test_always_location_rejected(self):
        self.info["NSLocationAlwaysAndWhenInUseUsageDescription"] = "fixture"
        self.write()
        with self.assertRaises(ValueError):
            inspect_ipa(self.path)
    def test_wrong_bundle(self):
        self.info["CFBundleIdentifier"] = "bad"
        self.write()
        with self.assertRaises(ValueError):
            inspect_ipa(self.path)
    def test_traversal(self):
        self.write(extra=PREFIX + "../other")
        with self.assertRaises(ValueError):
            inspect_ipa(self.path)
    def test_signing_data(self):
        self.write(extra=PREFIX + "embedded.mobileprovision")
        with self.assertRaises(ValueError):
            inspect_ipa(self.path)
    def test_truncated(self):
        self.write(b"short")
        with self.assertRaises(ValueError):
            inspect_ipa(self.path)
