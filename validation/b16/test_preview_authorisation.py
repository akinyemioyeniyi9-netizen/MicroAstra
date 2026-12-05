import unittest

from preview_authorisation import MAIN_REF, PR25_REF, REPO, validate


class PreviewAuthorisationTests(unittest.TestCase):
    def setUp(self):
        owner = REPO.split("/")[0]
        sha = "a" * 40
        self.args = dict(repo=REPO, ref=PR25_REF, event="workflow_dispatch", actor=owner,
                         triggering_actor=owner, owner=owner, personal_only="true",
                         sha=sha, expected=sha)

    def test_exact_sponsor_pr25(self):
        validate(**self.args)

    def test_main_existing_path(self):
        validate(**dict(self.args, ref=MAIN_REF, expected=""))
        validate(**dict(self.args, ref=MAIN_REF))

    def test_ref_and_identity_fail_closed(self):
        for key, value in (("repo", "other/MicroAstra"), ("ref", "refs/heads/other"),
                           ("event", "pull_request"), ("actor", "other"),
                           ("triggering_actor", "other"), ("owner", "other"),
                           ("personal_only", "false"), ("sha", "not-a-sha"),
                           ("expected", ""), ("expected", "b" * 40)):
            with self.subTest(key=key, value=value):
                with self.assertRaises(ValueError):
                    validate(**dict(self.args, **{key: value}))

    def test_main_mismatched_sha(self):
        with self.assertRaises(ValueError):
            validate(**dict(self.args, ref=MAIN_REF, expected="b" * 40))
