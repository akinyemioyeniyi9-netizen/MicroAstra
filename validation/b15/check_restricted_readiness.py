"""Check the deliberately restricted B15 release ledger and current camera switches.

This is a narrow regression guard, not proof of security, legal compliance or readiness.
"""
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[2]
FALSE_FIELDS = (
    "production_release_authorised", "distribution_authorised",
    "camera_activation_authorised", "scientific_activation_authorised",
    "final_stack_approved", "oem_disclosure_authorised", "additional_spend_authorised",
)
REVIEWS = {
    "accessibility": "NOT_TESTED_ON_DEVICE",
    "dependency_licensing": "OUTSTANDING", "security_privacy": "OUTSTANDING",
    "regulatory_applicability": "OUTSTANDING", "ip_disclosure": "OUTSTANDING",
    "oem_readiness": "OUTSTANDING",
}
CANDIDATES = {"Android": "DEBUG_APK", "iOS": "UNSIGNED_SIMULATOR_APP"}

def require(condition, message):
    if not condition:
        raise ValueError(message)

def validate(policy, baseline, android, ios):
    require(policy.get("schema_version") == 1 and
            policy.get("scope") == "RESTRICTED_ENGINEERING_READINESS", "Unexpected scope")
    require(all(policy.get(key) is False for key in FALSE_FIELDS), "Unauthorised release or activation")
    require(policy.get("reviews") == REVIEWS, "Unverified review closure")
    require(policy.get("release_claim") == "Engineering prototype only; no physical or scientific acceptance.", "Unsupported claim")
    platforms = policy["platforms"]
    require(len(platforms) == 2 and {p["platform"] for p in platforms} == set(CANDIDATES), "Platform coverage")
    for p in platforms:
        require(p["candidate"] == CANDIDATES[p["platform"]] and
                p["physical_validation"] == "NOT_TESTED" and
                p["production_ready"] is False and
                p["signing_distribution"] == "NOT_APPROVED", "Unsupported platform readiness")
    for key, count in (("results", 20), ("physical_checks", 22)):
        require(len(baseline[key]) == count and
                all(r["status"] == "NOT_TESTED" for r in baseline[key]), "Unverified physical result")
    require(len(re.findall(r'buildConfigField\s*\(\s*"boolean"\s*,\s*"CAPTURE_VALIDATION_ENABLED"\s*,\s*"false"\s*\)', android)) == 1, "Android camera restriction missing")
    require(len(re.findall(r'^let captureValidationEnabled = false\s*$', ios, re.M)) == 1, "iOS camera restriction missing")

def main():
    validate(
        json.loads((ROOT / "validation/b15/restricted_readiness.json").read_text()),
        json.loads((ROOT / "validation/b14/physical_baseline.json").read_text()),
        (ROOT / "android/app/build.gradle.kts").read_text(),
        (ROOT / "ios/Sources/StandardCamera.swift").read_text(),
    )
    print("Restricted readiness ledger and existing camera switches verified. Release remains disabled.")
    print("Source/ledger checks only; no device, licensing, regulatory, security or distribution acceptance.")

if __name__ == "__main__":
    main()
