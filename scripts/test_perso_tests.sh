#!/bin/bash
# scripts/perso_tests.sh in a throwaway repository with a fake runner: base choice, record on success only.
set -euo pipefail
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/goalong-perso-tests.XXXXXX")"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/repo/scripts"; cp "$SRC/perso_tests.sh" "$T/repo/scripts/"; cd "$T/repo"
g() { git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }
printf '.build\n' >.gitignore; g init -q; g add -A; g commit -qm one; one="$(git rev-parse HEAD)"
g commit -q --allow-empty -m two; two="$(git rev-parse HEAD)"
printf '#!/bin/bash\necho "base=$GOALONG_CHECK_BASE args=$*" >"%s/seen"\nexit "${FAKE_STATUS:-0}"\n' "$T" >"$T/runner"; chmod +x "$T/runner"
run() { GOALONG_PERSO_TESTS_RUNNER="$T/runner" bash scripts/perso_tests.sh >"$T/out" 2>&1; }
fail() { echo "FAIL: $1" >&2; cat "$T/out" >&2; exit 1; }
stamp=.build/goalong-local/tested-commit
FAKE_STATUS=1 run && fail "a red run must fail"
[[ ! -e $stamp ]] || fail "a red run was recorded"
grep -q '^base=origin/main args=check$' "$T/seen" || fail "no record: base is origin/main"
run || fail "green run"; [[ "$(cat $stamp)" == "$two" ]] || fail "green run not recorded"
echo "$one" >$stamp; run || fail "second green run"
grep -q "^base=$one " "$T/seen" || fail "base is the last tested commit"
[[ "$(cat $stamp)" == "$two" ]] || fail "new commit not recorded"
touch dirty; run && fail "uncommitted files must stop"
echo "test_perso_tests: ok"
