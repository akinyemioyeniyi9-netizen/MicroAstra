"""Validate recorded physical-device results for the B16 iPhone preview (B19).

Recording a failure is allowed and expected; inventing a result is not. Every outcome
group needs a count and named coverage, counts must add up, and FAIL or NOT_TESTED
groups must say what happens next. Not acceptance of anything.
"""
import json
from pathlib import Path

STATUSES = ("PASS", "FAIL", "NOT_TESTED")
REQUIRED_TEXT = ("scope", "date", "tester", "device_model", "os_version", "evidence_ref")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def validate(data):
    require(data.get("schema_version") == 1 and data.get("platform") in ("Android", "iOS"), "Unexpected schema")
    require(data.get("evidence_class") == "PHYSICAL_DEVICE", "Device results must be physical-device evidence")
    require(all(isinstance(data.get(k), str) and data[k].strip() for k in REQUIRED_TEXT), "Missing device, date, tester or evidence")
    build = data.get("build") or {}
    require(isinstance(build.get("description"), str) and build["description"].strip(), "Build not identified")
    if build.get("source_sha") is None or build.get("ipa_sha256") is None:
        require(isinstance(build.get("note"), str) and "not" in build["note"], "Missing build hashes must be explained")
    summary = data["summary"]
    groups = data["outcomes"]
    counts = {s: 0 for s in STATUSES}
    for g in groups:
        require(g["status"] in STATUSES and isinstance(g["count"], int) and g["count"] > 0, "Invalid outcome group")
        require(g["covers"] and all(isinstance(c, str) and c.strip() for c in g["covers"]), "Outcome without coverage")
        if g["status"] != "PASS":
            require(isinstance(g.get("follow_up"), str) and g["follow_up"].strip(), "FAIL/NOT_TESTED needs a follow-up")
        counts[g["status"]] += g["count"]
    require(summary == {"total": sum(counts.values()), "pass": counts["PASS"], "fail": counts["FAIL"],
                        "not_tested": counts["NOT_TESTED"]}, "Summary does not match outcomes")
    return summary


if __name__ == "__main__":
    s = validate(json.loads(Path(__file__).with_name("iphone_device_results.json").read_text(encoding="utf-8")))
    print(f"B16 iPhone device results recorded: {s['pass']}/{s['total']} passed, {s['fail']} failed, {s['not_tested']} not tested.")
    print("Physical-device record for one build only. No scientific, accessibility or release acceptance.")
