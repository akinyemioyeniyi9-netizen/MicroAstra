"""Validate the B14 physical baseline ledger. Never grants acceptance.

B19: rows may now hold real recorded outcomes (PASS, FAIL, BLOCKED) instead of being
forced to NOT_TESTED, but only with evidence. NOT_TESTED rows must carry no evidence
fields, so nothing can look measured without being recorded. Whether a scientific
target may be PASS is decided by the B15 release gate (scientific activation).
"""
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
STATUSES = ("NOT_TESTED", "PASS", "FAIL", "BLOCKED")
RESULT_EVIDENCE = ("device_model", "threshold_ref", "reference_ref", "baseline_ref", "evidence_ref", "measured_result", "negative_findings")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def filled(value):
    return isinstance(value, str) and value.strip() != ""


def validate(data):
    require(data["schema_version"] == 1, "Unexpected schema")
    devices = data["platforms"]
    require(len(devices) == 2 and {d["platform"] for d in devices} == set(PLATFORMS), "Platform coverage")
    for d in devices:
        require(d["installation"] in STATUSES and d["capability_inventory"] in STATUSES, "Unknown device status")
        require(d["physical_access"] in ("UNCONFIRMED", "CONFIRMED"), "Unknown physical access")
        tested = d["installation"] != "NOT_TESTED" or d["capability_inventory"] != "NOT_TESTED"
        if tested:
            require(d["physical_access"] == "CONFIRMED" and filled(d["device_model"]) and filled(d["os_version"]),
                    "Device result without device model, OS version and confirmed access")
        else:
            require(d["device_model"] is None and d["os_version"] is None and d["physical_access"] == "UNCONFIRMED",
                    "Unverified device data")
    rows = data["results"]
    expected = {(p, f"T{i:02d}", name) for p in PLATFORMS for i, name in enumerate(TARGETS, 1)}
    require(len(rows) == len(expected) and {(r["platform"], r["target_id"], r["target"]) for r in rows} == expected, "Missing/duplicate target")
    for r in rows:
        require(r["status"] in STATUSES, "Unknown target status")
        require(r["restriction"] == "No physical performance or scientific claim authorised.", "Restriction missing")
        if r["status"] == "NOT_TESTED":
            require(all(r[k] is None for k in RESULT_EVIDENCE), "Unverified target evidence")
        else:
            require(all(filled(r[k]) for k in ("device_model", "evidence_ref", "measured_result")),
                    "Recorded target result without device, evidence and measured result")
    checks = data["physical_checks"]
    expected_checks = {(p, c) for p in PLATFORMS for c in CHECKS}
    require(len(checks) == len(expected_checks) and {(r["platform"], r["check"]) for r in checks} == expected_checks, "Missing/duplicate physical check")
    for r in checks:
        require(r["status"] in STATUSES, "Unknown check status")
        if r["status"] == "NOT_TESTED":
            require(r["evidence_ref"] is None, "Unverified physical check")
        else:
            require(filled(r["evidence_ref"]) and filled(r.get("scope")), "Recorded check without evidence and scope")
    return len(rows), len(checks)


def summary(data):
    rows = data["results"] + data["physical_checks"]
    return {s: sum(r["status"] == s for r in rows) for s in STATUSES}


if __name__ == "__main__":
    data = json.loads(Path(__file__).with_name("physical_baseline.json").read_text(encoding="utf-8"))
    a, b = validate(data)
    counts = ", ".join(f"{k} {v}" for k, v in summary(data).items())
    print(f"Baseline ledger validated: {a} target/platform rows and {b} physical checks ({counts}).")
    print("Schema, coverage and evidence fields only. No scientific claim or release gate passed.")
