"""A passed official build may be promoted only when its exact commit is current main."""
import os
import re


def require_manual_publication(env):
    """Keep authorization separate from candidate admission and its build fallback."""
    if env.get("GITHUB_EVENT_NAME") != "workflow_dispatch" or env.get("CONFIRM_PUBLICATION") != "true":
        raise ValueError("Explicitly confirm publication in the manual release workflow")
    if env.get("GITHUB_REF") != "refs/heads/main":
        raise ValueError("Manual releases must run from main")
    sha = env.get("GITHUB_SHA", "")
    if not re.fullmatch(r"[0-9a-f]{40}", sha) or (env.get("EXPECTED_MAIN") or sha) != sha:
        raise ValueError("The selected main commit differs from the approved revision")


def validate_staging_run(run: dict, current_main: str) -> None:
    if not re.fullmatch(r"[0-9a-f]{40}", current_main):
        raise ValueError("Expected the complete current main commit")
    if run.get("conclusion") != "success":
        raise ValueError("The entire input workflow must succeed first")
    if run.get("headSha") != current_main:
        raise ValueError("The signing input must match the exact current main commit")
    if run.get("workflowName") not in {
        "Continuous Community macOS release", "Prepare universal archive for local signing"
    }:
        raise ValueError("Unexpected signing-input workflow")
    # The caller reads this run and artifact from the fixed official repository.
    # A branch name is not an authenticity check: an unchanged, tested release
    # candidate remains the same commit after its fast-forward promotion to main.


if __name__ == "__main__":
    try:
        require_manual_publication(os.environ)
    except ValueError as error:
        raise SystemExit(str(error))
