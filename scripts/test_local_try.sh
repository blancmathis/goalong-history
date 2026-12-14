#!/bin/bash
# make local (scripts/local_try.sh) with NO_INSTALL=1 and stubbed build/verify steps: no signing, no
# install, no app launch. Checks the base choice, the manifest cap and the offline message.
set -euo pipefail
[[ "$(uname -s)" == Darwin ]] || { echo "test_local_try: skipped (needs macOS)"; exit 0; }
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/goalong-local-try-test.XXXXXX")"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/scripts" "$T/apps"
cp "$SRC/local_try.sh" "$SRC/build_number_policy.sh" "$SRC/perso_handoff.sh" "$T/scripts/"
cat >"$T/scripts/build_app.sh" <<'STUB'
#!/bin/bash
set -e
app="$LOCALHISTORY_OUTPUT_DIR/Goalong History.app"
mkdir -p "$app/Contents"
/usr/libexec/PlistBuddy -c "Add :CFBundleVersion string $LOCALHISTORY_BUILD_NUMBER" "$app/Contents/Info.plist" >/dev/null
if [[ -n "$LOCALHISTORY_PERSO_SOURCE_COMMIT" ]]; then
  /usr/libexec/PlistBuddy -c "Add :GoalongPersoSourceCommit string $LOCALHISTORY_PERSO_SOURCE_COMMIT" "$app/Contents/Info.plist"
fi
STUB
printf '#!/bin/bash\nexit 0\n' | tee "$T/scripts/verify_release_identity.sh" >"$T/scripts/verify_local_bundle.sh"
chmod +x "$T/scripts/"*.sh
install_app() { # BUILD VERSION
  rm -rf "$T/apps/Goalong History.app"; mkdir -p "$T/apps/Goalong History.app/Contents"
  /usr/libexec/PlistBuddy -c "Add :CFBundleVersion string $1" -c "Add :CFBundleShortVersionString string $2" \
    "$T/apps/Goalong History.app/Contents/Info.plist" >/dev/null
}
manifest() { printf '{"product":{"build":"%s","version":"%s"}}' "$1" "$2" >"$T/manifest.json"; }
run() { # extra env... ; output in $out, status in $status
  set +e
  out="$(env -u GITHUB_ACTIONS GOALONG_LOCAL_NO_INSTALL=1 GOALONG_LOCAL_OUT="$T/out" \
    GOALONG_LOCAL_TEST_APP_DIRS="$T/apps" GOALONG_LOCAL_TEST_MANIFEST="$T/manifest.json" "$@" \
    /bin/bash "$T/scripts/local_try.sh" 2>&1)"
  status=$?
  set -e
}
check() { [[ "$1" == "$2" ]] || { echo "FAIL: $3 (got: $out)" >&2; exit 1; }; }

# Base = installed release; try slot built into $OUT, nothing installed.
install_app 30000000.4266167.303702 0.6.90; manifest 30000000.4266167.303702 0.6.90
run
check "$status" 0 "NO_INSTALL run"
[[ "$out" == *"NO_INSTALL=1: stopped before install. App: $T/out/Goalong History.app"* ]] || { echo "FAIL: stop message: $out" >&2; exit 1; }
check "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$T/out/Goalong History.app/Contents/Info.plist")" 30000000.4266167.303799 "try build"
check "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$T/apps/Goalong History.app/Contents/Info.plist")" 30000000.4266167.303702 "installed app untouched"

# Implausible manifest is ignored; the installed release stays the base.
manifest 30000000.99999999.101 9.9.9
run
check "$status" 0 "implausible manifest run"
[[ "$out" == *"implausibly far ahead"* && "$out" == *"(30000000.4266167.303799)"* ]] || { echo "FAIL: manifest cap: $out" >&2; exit 1; }

# Offline with a local try installed: clear message, not "No published release".
install_app 30000000.4266167.303799 0.6.90; rm -f "$T/manifest.json"
run
check "$status" 1 "offline with try"
[[ "$out" == *"already a local try"* && "$out" != *"No published"* ]] || { echo "FAIL: offline message: $out" >&2; exit 1; }

# Simulate a clean checkout without a remote. The only allowed git operations are local reads.
mkdir "$T/bin"
cat >"$T/bin/git" <<'STUB'
#!/bin/bash
[[ "$1" == -C ]] && shift 2
case "$*" in
  'rev-parse HEAD') echo 0123456789abcdef0123456789abcdef01234567 ;;
  'rev-parse --abbrev-ref HEAD') echo "$TEST_BRANCH" ;;
  'status --porcelain --untracked-files=normal'|'status --short') printf '%s' "${TEST_DIRTY:-}" ;;
  *) echo "$*" >>"$TEST_GIT_LOG"; exit 1 ;;
esac
STUB
cat >"$T/scripts/run_swift_tests.sh" <<'STUB'
#!/bin/bash
[[ "$1" == check ]] || exit 3
echo "Tests executed: 1"
exit "${TEST_RESULT:-0}"
STUB
chmod +x "$T/bin/git" "$T/scripts/run_swift_tests.sh"
manifest 30000000.4266167.303702 0.6.90
owner=(PATH="$T/bin:$PATH" GOALONG_LOCAL_PERSO=1 TEST_GIT_LOG="$T/git.log")
for branch in main side perso; do
  run "${owner[@]}" TEST_BRANCH="$branch"
  check "$status" 0 "local build on $branch"
  [[ "$out" == *"of $branch @ 01234567"* && "$out" == *"Tests: 1 passed"* ]] || { echo "FAIL: $out" >&2; exit 1; }
done
run "${owner[@]}" TEST_BRANCH=main TEST_RESULT=1
check "$status" 1 "failed tests prevent installation"
[[ "$out" == *"Tests failed"* ]] || { echo "FAIL: $out" >&2; exit 1; }
run "${owner[@]}" TEST_BRANCH=main TEST_DIRTY=' M edited.swift'
check "$status" 1 "dirty local tree"
[[ "$out" == *"commit (or stash)"* ]] || { echo "FAIL: $out" >&2; exit 1; }
[[ ! -e "$T/git.log" ]] || { echo 'Unexpected git operations:' >&2; cat "$T/git.log" >&2; exit 1; }
if grep -Eq 'git .*push[[:space:]]' "$SRC/local_try.sh"; then echo 'make local must never push.' >&2; exit 1; fi
for target in local perso; do
  recipe="$(make -s -n -C "$SRC/.." "$target" NO_INSTALL=1)"
  [[ "$recipe" == *'GOALONG_LOCAL_PERSO=1'* && "$recipe" != *"git push"* ]] || { echo "FAIL: $target: $recipe"; exit 1; }
done
echo "test_local_try: ok"
