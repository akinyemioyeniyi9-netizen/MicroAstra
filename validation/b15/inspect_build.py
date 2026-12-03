"""Inspect local CI build outputs without publishing or installing them."""
import hashlib
import json
from pathlib import Path
import plistlib
import sys
import zipfile

def require(condition, message):
    if not condition:
        raise ValueError(message)

def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(65536), b""):
            h.update(block)
    return h.hexdigest()

def camera_switch_expected():
    """Built apps must carry the camera switch off unless the B15 ledger authorises activation."""
    ledger = json.loads((Path(__file__).with_name("restricted_readiness.json")).read_text(encoding="utf-8"))
    return "YES" if ledger["camera_activation_authorised"] else "NO"

def inspect_apk(path):
    require(path.is_file() and path.suffix == ".apk", "Debug APK missing")
    with zipfile.ZipFile(path) as z:
        names = z.namelist()
        require(len(names) == len(set(names)), "Duplicate archive entries")
        require("AndroidManifest.xml" in names and "classes.dex" in names, "APK structure incomplete")
        libraries = sorted(n for n in names if n.startswith("lib/") and n.endswith("/libmicroastra_jni.so"))
        require(bool(libraries), "Native bridge missing")
        require(z.testzip() is None, "Corrupt ZIP entry")
    return {"kind": "DEBUG_APK", "bytes": path.stat().st_size, "sha256": digest(path),
            "native_bridge_entries": libraries, "physical_validation": "NOT_TESTED"}

def inspect_ios(path):
    require(path.is_dir() and path.suffix == ".app", "Simulator app missing")
    with (path / "Info.plist").open("rb") as f:
        info = plistlib.load(f)
    require(info.get("CFBundleIdentifier") == "com.microastra.foundation", "Unexpected bundle identifier")
    require(info.get("CFBundleSupportedPlatforms") == ["iPhoneSimulator"], "Not a simulator bundle")
    name = info.get("CFBundleExecutable")
    require(isinstance(name, str) and name == "MicroAstra", "Unexpected executable")
    switch = info.get("MACaptureValidationEnabled")
    require(switch in ("YES", "NO") and (switch == "NO" or camera_switch_expected() == "YES"),
            "Built app camera switch missing or enabled without authorisation")
    binary = path / name
    require(binary.is_file() and not binary.is_symlink(), "Executable missing")
    with binary.open("rb") as f:
        magic = f.read(4)
    require(magic in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf", b"\xcf\xfa\xed\xfe",
                      b"\xfe\xed\xfa\xcf", b"\xbe\xba\xfe\xca", b"\xbf\xba\xfe\xca"), "Not a supported Mach-O header")
    return {"kind": "SIMULATOR_APP", "bundle_identifier": info["CFBundleIdentifier"],
            "executable_bytes": binary.stat().st_size, "executable_sha256": digest(binary),
            "camera_switch": switch,
            "physical_validation": "NOT_TESTED"}

if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in ("android", "ios"):
        raise SystemExit("usage: inspect_build.py android|ios PATH")
    output = (inspect_apk if sys.argv[1] == "android" else inspect_ios)(Path(sys.argv[2]))
    print("Restricted build inspection:", json.dumps(output, sort_keys=True))
    print("Structural inspection and fingerprint only. No signing, installation, reproducibility or release acceptance.")
