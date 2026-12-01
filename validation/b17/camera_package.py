"""Validate a distinct unsigned iPhone camera-lab package; never use for the ordinary app."""
import hashlib
import json
from pathlib import Path, PurePosixPath
import plistlib
import stat
import sys
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "b16"))
from iphone_package import inspect_executable, require

APP = "MicroAstraCameraLab"
PREFIX = "Payload/" + APP + ".app/"

def inspect(path):
    with zipfile.ZipFile(path) as z:
        names = z.namelist()
        require(len(names) == len(set(names)), "Duplicate entries")
        for entry in z.infolist():
            name = entry.filename
            parts = PurePosixPath(name).parts
            require(name.startswith(PREFIX) and ".." not in parts and "\\" not in name, "Unexpected path")
            require(not stat.S_ISLNK(entry.external_attr >> 16), "Unexpected symlink")
            require("embedded.mobileprovision" not in parts and "_CodeSignature" not in parts, "Signing data not allowed")
        require(z.testzip() is None, "Corrupt package")
        info = plistlib.loads(z.read(PREFIX + "Info.plist"))
        require(info.get("CFBundleIdentifier") == "com.microastra.cameralab", "Not the separate validation bundle")
        require(info.get("CFBundleExecutable") == APP, "Wrong executable")
        require(info.get("CFBundleSupportedPlatforms") == ["iPhoneOS"], "Not iPhoneOS")
        require(info.get("MinimumOSVersion") == "16.0", "Unexpected minimum OS")
        require(info.get("UIDeviceFamily") == [1], "iPhone-only required")
        require(not info.get("UIBackgroundModes"), "Background mode forbidden")
        usage = {k for k in info if k.startswith("NS") and "UsageDescription" in k}
        require(usage == {"NSCameraUsageDescription"}, "Only camera permission declaration expected")
        inspect_executable(z.read(PREFIX + APP))
    return {"kind": "CONTROLLED_CAMERA_LAB_UNSIGNED_IPHONEOS", "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
            "bytes": path.stat().st_size, "physical_validation": "NOT_TESTED", "scientific_validation": "NOT_TESTED"}

def package(app, output):
    require(app.is_dir() and app.name == APP + ".app", "Camera lab missing")
    with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED) as z:
        for file in sorted(app.rglob("*")):
            require(not file.is_symlink(), "Unexpected symlink")
            if file.is_file():
                z.write(file, PREFIX + file.relative_to(app).as_posix())
    print(json.dumps(inspect(output), sort_keys=True))

if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("usage: camera_package.py APP OUTPUT_IPA")
    package(Path(sys.argv[1]), Path(sys.argv[2]))
