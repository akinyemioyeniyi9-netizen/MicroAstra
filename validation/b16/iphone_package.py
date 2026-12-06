"""Narrow unsigned iPhone packaging guard; not signing or installation evidence."""
import hashlib
import json
from pathlib import Path, PurePosixPath
import plistlib
import stat
import struct
import sys
import zipfile

PREFIX = "Payload/MicroAstra.app/"
LEDGER = Path(__file__).resolve().parents[1] / "b15/restricted_readiness.json"

def camera_authorised():
    return json.loads(LEDGER.read_text(encoding="utf-8"))["camera_activation_authorised"] is True
def require(ok, reason):
    if not ok:
        raise ValueError(reason)

def inspect_executable(data):
    require(len(data) >= 32, "Truncated Mach-O")
    magic, cpu, _, filetype, ncmds, size, _, _ = struct.unpack_from("<8I", data)
    require(magic == 0xFEEDFACF and cpu == 0x0100000C and filetype == 2,
            "Expected thin ARM64 Mach-O executable")
    require(32 + size <= len(data), "Truncated load commands")
    offset = 32
    platforms = []
    for _ in range(ncmds):
        require(offset + 8 <= 32 + size, "Truncated command")
        cmd, length = struct.unpack_from("<2I", data, offset)
        require(length >= 8 and offset + length <= 32 + size, "Invalid load command")
        if cmd == 0x32:
            require(length >= 24, "Truncated build version")
            platforms.append(struct.unpack_from("<I", data, offset + 8)[0])
        offset += length
    require(offset == 32 + size and platforms == [2], "Expected iPhoneOS, not simulator")

def inspect_ipa(path):
    with zipfile.ZipFile(path) as z:
        names = z.namelist()
        require(len(names) == len(set(names)), "Duplicate archive entries")
        for entry in z.infolist():
            name = entry.filename
            require(name.startswith(PREFIX) and ".." not in PurePosixPath(name).parts
                    and "\\" not in name, "Unexpected archive path")
            require(not stat.S_ISLNK(entry.external_attr >> 16), "Symlink not allowed")
            require("embedded.mobileprovision" not in PurePosixPath(name).parts
                    and "_CodeSignature" not in PurePosixPath(name).parts, "Unexpected signing data")
        require(z.testzip() is None, "Corrupt IPA")
        info = plistlib.loads(z.read(PREFIX + "Info.plist"))
        require(info.get("CFBundleIdentifier") == "com.microastra.foundation", "Wrong bundle ID")
        require(info.get("CFBundleExecutable") == "MicroAstra", "Wrong executable")
        require(info.get("CFBundleSupportedPlatforms") == ["iPhoneOS"], "Wrong platform")
        require(info.get("MinimumOSVersion") == "16.0", "Deployment target changed")
        require(1 in info.get("UIDeviceFamily", []), "iPhone not supported")
        # Personal preview builds use the Debug configuration; the camera switch stays off unless authorised.
        switch = info.get("MACaptureValidationEnabled")
        require(switch == "NO" or (switch == "YES" and camera_authorised()), "Camera switch missing or enabled without authorisation")
        require(not info.get("UIBackgroundModes"), "Unexpected background capability")
        usages = {k for k in info if k.startswith("NS") and "UsageDescription" in k}
        # B25 adds approximate when-in-use location for the sky map; microphone, photos and tracking stay excluded.
        require(usages <= {"NSCameraUsageDescription", "NSLocationWhenInUseUsageDescription"},
                "Unexpected usage declaration")
        inspect_executable(z.read(PREFIX + "MicroAstra"))
    return {"candidate": "UNSIGNED_IPHONEOS_ARM64_IPA",
            "minimum_ios": "16.0", "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
            "bytes": path.stat().st_size, "installation": "NOT_TESTED", "camera_switch": switch,
            "scientific_validation": "NOT_TESTED"}

def package(app, output):
    require(app.is_dir() and app.name == "MicroAstra.app", "Device application missing")
    with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED) as z:
        for file in sorted(app.rglob("*")):
            require(not file.is_symlink(), "Unexpected symlink")
            if file.is_file():
                z.write(file, PREFIX + file.relative_to(app).as_posix())
    result = inspect_ipa(output)
    print(json.dumps(result, sort_keys=True))
    print("Unsigned structural candidate only; no physical-device, scientific or distribution acceptance.")

if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("usage: iphone_package.py APP OUTPUT_IPA")
    package(Path(sys.argv[1]), Path(sys.argv[2]))
