"""Release-safety gate for the restricted B15 ledger (redesigned in B19).

What it blocks:
  * any production release, distribution, OEM disclosure, extra spend or final stack
    approval (all must stay false; there is no supported path to true yet);
  * a release build that could open the camera (Android release build type and iOS
    Release configuration must keep the switch off);
  * a development build that opens the camera before camera_activation_authorised, and an
    authorisation without a camera_activation_record limited to development builds (B19: the
    Sponsor's 3 Dec 2026 instruction, with the 5 Dec Sponsor-authorised
    private PR25 iPhone pre-merge validation exception);
  * scientific claims: no scientific target may be recorded as PASS while
    scientific_activation_authorised is false;
  * unevidenced results: every recorded PASS/FAIL needs device, build and evidence
    (validation/b14/check_pending_baseline.py and validation/b16/check_device_results.py).

What it no longer blocks (B19 change, see docs/architecture/bundle-19-corrective.md):
  * recording real device results, including failures, with evidence;
  * marking a platform's physical validation as PARTIAL when such results exist.

This is a regression guard on source and ledgers, not proof of security, legal
compliance or readiness.
"""
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "validation/b14"))
sys.path.insert(0, str(ROOT / "validation/b16"))
import check_pending_baseline  # noqa: E402
import check_device_results  # noqa: E402

ALWAYS_FALSE = (
    "production_release_authorised", "distribution_authorised", "final_stack_approved",
    "oem_disclosure_authorised", "additional_spend_authorised",
)
AUTHORISATIONS = ("camera_activation_authorised", "scientific_activation_authorised")
REVIEWS = {
    "accessibility": "NOT_TESTED_ON_DEVICE",
    "dependency_licensing": "OUTSTANDING", "security_privacy": "OUTSTANDING",
    "regulatory_applicability": "OUTSTANDING", "ip_disclosure": "OUTSTANDING",
    "oem_readiness": "OUTSTANDING",
}
CANDIDATES = {"Android": "DEBUG_APK", "iOS": "UNSIGNED_SIMULATOR_APP"}
PHYSICAL = ("NOT_TESTED", "PARTIAL")
CAMERA_RECORD_KEYS = {"scope", "authorised_by", "instruction_date", "instruction", "effective_on", "release_builds", "safety"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def android_switches(gradle):
    """CAPTURE_VALIDATION_ENABLED per build type; the switch must exist only there."""
    fields = re.findall(r'buildConfigField\s*\(\s*"boolean"\s*,\s*"CAPTURE_VALIDATION_ENABLED"\s*,\s*"(\w+)"\s*\)', gradle)
    found = {}
    for build_type in ("debug", "release"):
        m = re.search(r'getByName\("%s"\)\s*\{[^{}]*buildConfigField\s*\(\s*"boolean"\s*,\s*"CAPTURE_VALIDATION_ENABLED"\s*,\s*"(\w+)"\s*\)[^{}]*\}' % build_type, gradle)
        require(m is not None, f"Android {build_type} camera switch missing")
        found[build_type] = m.group(1)
    require(len(fields) == 2 and set(found.values()) <= {"true", "false"}, "Android camera switch must be set once per build type")
    return {k: v == "true" for k, v in found.items()}


def ios_switches(pbxproj, info_plist, camera_swift):
    """MA_CAPTURE_VALIDATION_ENABLED per app configuration, wired fail-closed into the app."""
    require("<key>MACaptureValidationEnabled</key>\n\t<string>$(MA_CAPTURE_VALIDATION_ENABLED)</string>" in info_plist,
            "iOS Info.plist does not carry the camera build setting")
    require('static func enabled(_ value: Any?) -> Bool { (value as? String) == "YES" }' in camera_swift
            and "let captureValidationEnabled = CaptureSwitch.enabled(Bundle.main.object(forInfoDictionaryKey: CaptureSwitch.infoKey))" in camera_swift
            and len(re.findall(r"\blet captureValidationEnabled\b", camera_swift)) == 1,
            "iOS camera switch is not read fail-closed from the build setting")
    values = re.findall(r"name = (Debug|Release); buildSettings = \{[^}]*?MA_CAPTURE_VALIDATION_ENABLED = (\w+);", pbxproj)
    require(sorted(v[0] for v in values) == ["Debug", "Release"], "iOS camera switch must be set once per app configuration")
    require(all(v[1] in ("YES", "NO") for v in values), "iOS camera switch must be YES or NO")
    return {cfg.lower(): value == "YES" for cfg, value in values}


def validate(policy, baseline, device_results, android, ios):
    require(policy.get("schema_version") == 1 and
            policy.get("scope") == "RESTRICTED_ENGINEERING_READINESS", "Unexpected scope")
    require(all(policy.get(key) is False for key in ALWAYS_FALSE), "Unauthorised release, distribution or spend")
    require(all(isinstance(policy.get(key), bool) for key in AUTHORISATIONS), "Authorisation flags must be booleans")
    require(policy.get("reviews") == REVIEWS, "Unverified review closure")
    require(policy.get("release_claim") == "Engineering prototype only; no physical or scientific acceptance.", "Unsupported claim")
    platforms = policy["platforms"]
    require(len(platforms) == 2 and {p["platform"] for p in platforms} == set(CANDIDATES), "Platform coverage")

    check_pending_baseline.validate(baseline)
    check_device_results.validate(device_results)
    recorded = {r["platform"] for r in baseline["results"] + baseline["physical_checks"] if r["status"] != "NOT_TESTED"}
    recorded.add(device_results["platform"])
    for p in platforms:
        require(p["candidate"] == CANDIDATES[p["platform"]] and p["production_ready"] is False and
                p["signing_distribution"] == "NOT_APPROVED", "Unsupported platform readiness")
        require(p["physical_validation"] in PHYSICAL, "Physical validation cannot be closed in a restricted ledger")
        require((p["physical_validation"] == "PARTIAL") == (p["platform"] in recorded),
                "Physical validation status disagrees with recorded device results")

    if not policy["scientific_activation_authorised"]:
        require(all(r["status"] != "PASS" for r in baseline["results"]),
                "Scientific target recorded as PASS without scientific activation")

    if policy["camera_activation_authorised"]:
        record = policy.get("camera_activation_record")
        require(isinstance(record, dict) and set(record) == CAMERA_RECORD_KEYS and
                record["scope"] == "DEVELOPMENT_BUILDS_ONLY" and record["authorised_by"] == "Sponsor" and
                re.fullmatch(r"\d{4}-\d{2}-\d{2}", record["instruction_date"]) and
                all(isinstance(v, str) and v.strip() for v in record.values()),
                "Camera activation needs a Sponsor record limited to development builds")
    else:
        require("camera_activation_record" not in policy, "Camera activation record without authorisation")

    for platform, switches in (("Android", android), ("iOS", ios)):
        require(switches["release"] is False, f"{platform} release build can open the camera")
        if not policy["camera_activation_authorised"]:
            require(switches["debug"] is False, f"{platform} development build opens the camera without authorisation")


def load():
    read = lambda rel: (ROOT / rel).read_text(encoding="utf-8")  # noqa: E731
    return (
        json.loads(read("validation/b15/restricted_readiness.json")),
        json.loads(read("validation/b14/physical_baseline.json")),
        json.loads(read("validation/b16/iphone_device_results.json")),
        android_switches(read("android/app/build.gradle.kts")),
        ios_switches(read("ios/MicroAstra.xcodeproj/project.pbxproj"), read("ios/App/Info.plist"),
                     read("ios/Sources/StandardCamera.swift")),
    )


def main():
    validate(*load())
    policy = load()[0]
    print("Release gate verified: no release, distribution or spend; release builds keep the camera off;")
    print("development camera only with authorisation; recorded device results carry evidence.")
    if policy["camera_activation_authorised"]:
        print("Development-build camera ON under the Sponsor record of " + policy["camera_activation_record"]["instruction_date"] + ".")
    print("Source/ledger checks only; no device, licensing, regulatory, security or distribution acceptance.")


if __name__ == "__main__":
    main()
