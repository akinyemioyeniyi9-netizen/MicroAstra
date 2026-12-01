"""Verify the deliberately UNMEASURED public baseline. Never grants acceptance."""
import json
from pathlib import Path

TARGETS = (
    "Fibres", "Small insects", "Leaf surface structures", "Individual biological cells",
    "Bacteria", "Distant buildings", "Moon", "Star fields", "Saturn rings",
    "Detailed distant galaxies",
)
PLATFORMS = ("Android", "iOS")
CHECKS = (
    "Installation and native lifecycle", "Permissions and non-solar safety",
    "Optical resolution and calibration", "Measurement accuracy and uncertainty",
    "Matched native and third-party baselines", "CPU and GPU conformance",
    "AI runtime and offline inference", "Latency memory energy and thermal",
    "Accessibility and icon masks", "Privacy storage backup and deletion",
    "Security and dependency obligations",
)

def require(condition, message):
    if not condition:
        raise ValueError(message)

def validate(data):
    require(data["schema_version"] == 1, "Unexpected schema")
    devices = data["platforms"]
    require(len(devices) == 2 and {d["platform"] for d in devices} == set(PLATFORMS), "Platform coverage")
    for d in devices:
        require(d["device_model"] is None and d["os_version"] is None
                and d["installation"] == "NOT_TESTED"
                and d["physical_access"] == "UNCONFIRMED"
                and d["capability_inventory"] == "NOT_TESTED", "Unverified device data")
    rows = data["results"]
    expected = {(p, f"T{i:02d}", name) for p in PLATFORMS for i, name in enumerate(TARGETS, 1)}
    require(len(rows) == len(expected) and {(r["platform"], r["target_id"], r["target"]) for r in rows} == expected, "Missing/duplicate target")
    for r in rows:
        require(r["status"] == "NOT_TESTED", "Physical claim in pending baseline")
        require(all(r[k] is None for k in ("device_model", "threshold_ref", "reference_ref", "baseline_ref", "evidence_ref", "measured_result", "negative_findings")), "Unverified target evidence")
        require(r["restriction"] == "No physical performance or scientific claim authorised.", "Restriction missing")
    checks = data["physical_checks"]
    expected_checks = {(p, c) for p in PLATFORMS for c in CHECKS}
    require(len(checks) == len(expected_checks) and {(r["platform"], r["check"]) for r in checks} == expected_checks, "Missing/duplicate physical check")
    require(all(r["status"] == "NOT_TESTED" and r["evidence_ref"] is None for r in checks), "Unverified physical check")
    return len(rows), len(checks)

if __name__ == "__main__":
    a, b = validate(json.loads(Path(__file__).with_name("physical_baseline.json").read_text(encoding="utf-8")))
    print(f"Baseline ledger validated: {a} target/platform rows and {b} physical checks, all NOT_TESTED.")
    print("Schema/coverage only. No physical validation, scientific claim or release gate passed.")
