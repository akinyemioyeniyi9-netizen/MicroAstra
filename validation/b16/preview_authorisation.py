"""Fail-closed policy for the existing encrypted personal preview delivery."""
import os
import re

REPO = "akinyemioyeniyi9-netizen/MicroAstra"
PR25_REF = "refs/heads/bundle-19/mandate-corrective"
MAIN_REF = "refs/heads/main"


def validate(repo, ref, event, actor, triggering_actor, owner, personal_only, sha, expected):
    if repo != REPO or event != "workflow_dispatch" or personal_only != "true":
        raise ValueError("Not an authorised personal preview dispatch")
    if owner != REPO.split("/")[0] or not re.fullmatch(r"[0-9a-f]{40}", sha):
        raise ValueError("Unexpected owner or source SHA")
    if ref == PR25_REF:
        if actor != owner or triggering_actor != owner or expected != sha:
            raise ValueError("Pre-merge PR25 requires Sponsor dispatch and exact reviewed SHA")
    elif ref == MAIN_REF:
        if expected and expected != sha:
            raise ValueError("Main source does not match expected SHA")
    else:
        raise ValueError("Branch not authorised for personal preview")


if __name__ == "__main__":
    validate(*(os.environ.get(k, "") for k in (
        "GITHUB_REPOSITORY", "GITHUB_REF", "GITHUB_EVENT_NAME", "ACTOR",
        "TRIGGERING_ACTOR", "OWNER", "PERSONAL_ONLY", "GITHUB_SHA", "EXPECTED_SHA",
    )))
