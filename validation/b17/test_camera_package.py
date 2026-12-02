import plistlib
from pathlib import Path
import struct
import tempfile
import unittest
import zipfile
from camera_package import APP, PREFIX, inspect

class PackageTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = Path(self.tmp.name) / "test.ipa"
        self.info = {"CFBundleIdentifier": "com.microastra.cameralab", "CFBundleExecutable": APP,
                     "CFBundleSupportedPlatforms": ["iPhoneOS"], "MinimumOSVersion": "16.0",
                     "UIDeviceFamily": [1], "NSCameraUsageDescription": "test"}
    def write(self, platform=2, extra=None):
        binary = struct.pack("<8I6I", 0xFEEDFACF, 0x0100000C, 0, 2, 1, 24, 0, 0, 0x32, 24, platform, 0, 0, 0)
        with zipfile.ZipFile(self.path, "w") as z:
            z.writestr(PREFIX + "Info.plist", plistlib.dumps(self.info))
            z.writestr(PREFIX + APP, binary)
            if extra:
                z.writestr(extra, b"x")
    def test_valid(self):
        self.write()
        self.assertEqual(inspect(self.path)["physical_validation"], "NOT_TESTED")
    def test_default_bundle_rejected(self):
        self.info["CFBundleIdentifier"] = "com.microastra.foundation"
        self.write()
        with self.assertRaises(ValueError): inspect(self.path)
    def test_simulator_rejected(self):
        self.write(platform=7)
        with self.assertRaises(ValueError): inspect(self.path)
    def test_extra_permission_rejected(self):
        self.info["NSMicrophoneUsageDescription"] = "test"
        self.write()
        with self.assertRaises(ValueError): inspect(self.path)
    def test_background_rejected(self):
        self.info["UIBackgroundModes"] = ["audio"]
        self.write()
        with self.assertRaises(ValueError): inspect(self.path)
    def test_signing_rejected(self):
        self.write(extra=PREFIX + "embedded.mobileprovision")
        with self.assertRaises(ValueError): inspect(self.path)
    def test_path_rejected(self):
        self.write(extra=PREFIX + "../outside")
        with self.assertRaises(ValueError): inspect(self.path)
