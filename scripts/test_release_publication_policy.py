#!/usr/bin/env python3
from pathlib import Path
import re
import subprocess
import sys
import unittest
from release_publication_policy import require_manual_publication, validate_staging_run

SHA = 'a' * 40
ROOT = Path(__file__).resolve().parents[1]


class PublicationPolicyTests(unittest.TestCase):
    def test_only_explicit_dispatch_of_the_approved_main_commit_is_allowed(self):
        manual = dict(GITHUB_EVENT_NAME="workflow_dispatch", GITHUB_REF="refs/heads/main",
                      CONFIRM_PUBLICATION="true", GITHUB_SHA=SHA)
        require_manual_publication(manual)
        require_manual_publication(dict(manual, EXPECTED_MAIN=SHA))
        for field, value in [
            ("GITHUB_EVENT_NAME", "push"), ("GITHUB_EVENT_NAME", "pull_request"),
            ("GITHUB_REF", "refs/heads/perso"), ("GITHUB_REF", "refs/tags/v1.0.0"),
            ("GITHUB_REF", "refs/heads/side"), ("CONFIRM_PUBLICATION", ""),
            ("CONFIRM_PUBLICATION", "false"), ("GITHUB_SHA", SHA[:8]),
            ("EXPECTED_MAIN", "b" * 40),
        ]:
            with self.subTest(field=field, value=value), self.assertRaises(ValueError):
                require_manual_publication(dict(manual, **{field: value}))

    def test_publishers_are_manual_and_fail_closed(self):
        for name in ("continuous-release.yml", "release.yml"):
            workflow = (ROOT / ".github/workflows" / name).read_text()
            triggers = workflow.split("\non:\n", 1)[1].split("\n\n", 1)[0]
            self.assertEqual(re.findall(r"^  ([\w-]+):", triggers, re.MULTILINE), ["workflow_dispatch"])
            self.assertRegex(triggers, r"(?s)publish:.*?type: boolean\s+required: true\s+default: false")
            self.assertIn("CONFIRM_PUBLICATION: ${{ inputs.publish }}", workflow)
            self.assertLess(workflow.index("python3 scripts/release_publication_policy.py"),
                            workflow.index("bash scripts/import_release_signing_identity.sh"))
        rolling = (ROOT / ".github/workflows/continuous-release.yml").read_text()
        self.assertIn("needs.authorize.result == 'success'", rolling)
        self.assertIn("needs.promote-prepared.result == 'success' && needs.promote-prepared.outputs.result == 'fallback'", rolling)
        self.assertIn("EXPECTED_MAIN: ${{ inputs.expected_sha }}", rolling)

    def test_pr_package_is_read_only_and_cannot_supply_a_public_release(self):
        workflow = (ROOT / ".github/workflows/prepare-candidate-release.yml").read_text()
        self.assertIn("on:\n  pull_request:\n    branches: [main]", workflow)
        self.assertIn("permissions:\n  contents: read", workflow)
        self.assertIn("persist-credentials: false", workflow)
        self.assertIn("  prepare:\n", workflow)
        self.assertIn("LOCALHISTORY_CODESIGN_IDENTITY: '-'", workflow)
        self.assertIn("LOCALHISTORY_ARCHS: arm64 x86_64", workflow)
        self.assertIn("LOCALHISTORY_REQUIRE_SPARKLE_CONFIGURED: 1", workflow)
        for forbidden in ("secrets.", "secrets[", ": write", "import_release_signing_identity",
                          "generate_sparkle_appcast", "prepare_candidate_release.py", "gh release",
                          "actions/upload-artifact", "actions/attest"):
            self.assertNotIn(forbidden, workflow)
        self.assertLess(workflow.index("scripts/build_app.sh"), workflow.index("scripts/package_release.sh"))
        self.assertLess(workflow.index("scripts/package_release.sh"), workflow.index("scripts/verify_pr_package.sh"))
        with self.assertRaises(ValueError):
            validate_staging_run(dict(self.run_info(), workflowName=workflow.splitlines()[0].split(": ", 1)[1]), SHA)

    def test_old_scheduled_command_cannot_request_a_release(self):
        # A non-existent directory ensures this test can never reach a real repository.
        result = subprocess.run([sys.executable, str(ROOT / "scripts/local_auto_deploy.py"),
                                 "--repository", str(ROOT / "no-such-fixture")],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("--publish", result.stderr)
        self.assertIn("--build-only", result.stderr)

    def run_info(self):
        return dict(conclusion='success', headSha=SHA, headBranch='main',
                    workflowName='Prepare universal archive for local signing')
    def test_exact_tested_commit_can_be_promoted_without_recompilation(self):
        r = self.run_info()
        validate_staging_run(r, SHA)
        r['headBranch'] = 'release-candidate'
        validate_staging_run(r, SHA)
    def test_main_branch_name_cannot_authorize_a_stale_commit(self):
        r = self.run_info(); r['headSha'] = 'b' * 40
        with self.assertRaises(ValueError): validate_staging_run(r, SHA)
    def test_failed_or_running_or_cancelled_builds_are_rejected(self):
        for value in [None, '', 'failure', 'cancelled', 'skipped']:
            r = self.run_info(); r['conclusion'] = value
            with self.assertRaises(ValueError): validate_staging_run(r, SHA)
    def test_unrelated_workflow_cannot_produce_a_release_input(self):
        r = self.run_info(); r['workflowName'] = 'macOS quality gate'
        with self.assertRaises(ValueError): validate_staging_run(r, SHA)
    def test_short_or_invalid_revision_is_rejected(self):
        for value in ['aaaaaaa', 'A'*40, '../main', 'main']:
            with self.assertRaises(ValueError): validate_staging_run(self.run_info(), value)
if __name__ == '__main__': unittest.main()
