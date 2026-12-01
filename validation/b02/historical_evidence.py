"""Reproduce archived adverse evidence without weakening the candidate scan."""
def verify_historical(expected, coords, records, findings):
    if len(coords) != len(set(coords)) or sorted(coords) != sorted(expected["coordinates"]):
        raise ValueError("Historical coordinates changed; review the archived graph")
    if any(r.get("error") for r in records):
        raise ValueError("Historical POM retrieval incomplete")
    if len(records) != len(coords) or sorted(r["coordinate"] for r in records) != sorted(coords):
        raise ValueError("Historical POM coverage incomplete")
    missing = sorted(r["coordinate"] for r in records if not r.get("licenses"))
    if missing != sorted(expected["missing_licence_metadata"]):
        raise ValueError("Historical licence metadata findings changed")
    actual = sorted((f["coordinate"], f["id"]) for f in findings)
    baseline = sorted(tuple(f) for f in expected["advisory_matches"])
    if actual != baseline:
        raise ValueError("Historical advisory findings changed; investigate and update evidence with review")
