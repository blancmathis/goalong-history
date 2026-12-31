#!/bin/bash
# make perso-tests: the tests of what make perso installed before testing it. Runs make check on the files
# changed since the last commit whose tests passed here (.build/goalong-local/tested-commit), not since the
# installed build (make perso just installed this one). Success records this commit.
# A failure means the installed app has a tested regression: repair it and run make perso again at once.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STAMP="$ROOT/.build/goalong-local/tested-commit"
cd "$ROOT"
[[ -z "$(git status --porcelain --untracked-files=normal)" ]] || { echo "make perso-tests tests a commit: commit your changes first." >&2; exit 1; }
head="$(git rev-parse HEAD)"
base="$(cat "$STAMP" 2>/dev/null || true)"
if [[ ! "$base" =~ ^[0-9a-f]{40}$ ]] || ! git merge-base --is-ancestor "$base" HEAD 2>/dev/null; then base="origin/main"; fi
echo "Tests of ${head:0:8} since ${base:0:12} (last tested)"
GOALONG_CHECK_BASE="$base" "${GOALONG_PERSO_TESTS_RUNNER:-$ROOT/scripts/run_swift_tests.sh}" check
[[ "$(git rev-parse HEAD)" == "$head" ]] || { echo "HEAD changed during the tests: not recorded." >&2; exit 1; }
mkdir -p "${STAMP%/*}"
printf '%s\n' "$head" >"$STAMP"
echo "Tested: ${head:0:8}"
