import plistlib
from pathlib import Path
import struct
import tempfile
import unittest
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
    def test_camera_switch_must_be_off(self):
        for value in ("YES", None, "$(MA_CAPTURE_VALIDATION_ENABLED)"):
            if value is None:
                self.info.pop("MACaptureValidationEnabled")
            else:
                self.info["MACaptureValidationEnabled"] = value
            self.write()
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
