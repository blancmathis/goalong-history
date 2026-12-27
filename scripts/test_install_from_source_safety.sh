#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=install_from_source.sh
source "$SCRIPT_DIR/install_from_source.sh"

# Replacement mechanics are tested independently from the repository-wide audit. The real
# source installer runs that audit before building and again for every bundle copy.
audit_bundle_privacy() {
  return 0
}

TEST_ROOT="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/localhistory-source-install.XXXXXX")"
cleanup_test_root() {
  safe_remove_temporary_directory "$TEST_ROOT" || true
}
trap cleanup_test_root EXIT

make_fixture_bundle() {
  local app_bundle="$1"
  local identifier="$2"
  local build_number="$3"

  /bin/mkdir -p "$app_bundle/Contents/MacOS"
  /bin/cp /bin/echo "$app_bundle/Contents/MacOS/$EXECUTABLE_NAME"
  /bin/cp /bin/echo "$app_bundle/Contents/MacOS/goalong"
  /usr/bin/plutil -create xml1 "$app_bundle/Contents/Info.plist"
  /usr/bin/plutil -insert CFBundleIdentifier -string "$identifier" "$app_bundle/Contents/Info.plist"
  /usr/bin/plutil -insert CFBundleExecutable -string "$EXECUTABLE_NAME" "$app_bundle/Contents/Info.plist"
  /usr/bin/plutil -insert CFBundlePackageType -string APPL "$app_bundle/Contents/Info.plist"
  /usr/bin/plutil -insert CFBundleVersion -string "$build_number" "$app_bundle/Contents/Info.plist"
  /usr/bin/plutil -insert GoalongBuildEdition -string unified "$app_bundle/Contents/Info.plist"
  /usr/bin/plutil -insert LocalHistoryAgentActivityDirectSourceV2 -bool true "$app_bundle/Contents/Info.plist"
  /usr/bin/python3 "$ROOT_DIR/scripts/update_policy.py" --configure-info "$app_bundle/Contents/Info.plist"
  local framework="$app_bundle/Contents/Frameworks/Sparkle.framework"
  mkdir -p "$framework/Resources"
  cp /usr/bin/true "$framework/Sparkle"
  /usr/bin/python3 - "$framework/Resources/Info.plist" <<'PYFIXTURE'
import plistlib,sys
with open(sys.argv[1], 'wb') as f:
    plistlib.dump({'CFBundleIdentifier':'org.sparkle-project.Sparkle','CFBundleExecutable':'Sparkle','CFBundlePackageType':'FMWK','CFBundleShortVersionString':'2.9.6'},f)
PYFIXTURE
  codesign --force --sign - --identifier org.sparkle-project.Sparkle "$framework" >/dev/null 2>&1
  /usr/bin/codesign --force --sign - --identifier "$identifier" "$app_bundle/Contents/MacOS/goalong" >/dev/null 2>&1
  /usr/bin/codesign --force --sign - --identifier "$identifier" "$app_bundle" >/dev/null 2>&1
}

privacy_identity_replacement_allowed \
  'adHoc' 'development' 'cdhash H"old"' 'identifier "ai.goalong.localhistory" and anchor apple generic'
privacy_identity_replacement_allowed \
  'development' 'development' 'identifier "stable"' 'identifier "stable"'
if privacy_identity_replacement_allowed \
    'adHoc' 'adHoc' 'cdhash H"old"' 'cdhash H"new"'; then
  echo "A changed ad-hoc identity was allowed to reset macOS permissions." >&2
  exit 1
fi
if privacy_identity_replacement_allowed \
    'development' 'development' 'identifier "team-one"' 'identifier "team-two"'; then
  echo "A changed certificate-backed identity was allowed to reset macOS permissions." >&2
  exit 1
fi

USER_SELECTION_ROOT="$TEST_ROOT/select-user"
/bin/mkdir -p "$USER_SELECTION_ROOT/system" "$USER_SELECTION_ROOT/user"
make_fixture_bundle "$USER_SELECTION_ROOT/user/$APP_NAME.app" "$BUNDLE_ID" "user-existing"
select_install_target "$USER_SELECTION_ROOT/system" "$USER_SELECTION_ROOT/user"
[[ "$TARGET_DIR" == "$(cd "$USER_SELECTION_ROOT/user" && pwd -P)" ]]
[[ "$TARGET_APP" == "$TARGET_DIR/$APP_NAME.app" ]]

SYSTEM_SELECTION_ROOT="$TEST_ROOT/select-system"
/bin/mkdir -p "$SYSTEM_SELECTION_ROOT/system" "$SYSTEM_SELECTION_ROOT/user"
make_fixture_bundle "$SYSTEM_SELECTION_ROOT/system/$APP_NAME.app" "$BUNDLE_ID" "system-existing"
select_install_target "$SYSTEM_SELECTION_ROOT/system" "$SYSTEM_SELECTION_ROOT/user"
[[ "$TARGET_DIR" == "$(cd "$SYSTEM_SELECTION_ROOT/system" && pwd -P)" ]]
[[ "$TARGET_APP" == "$TARGET_DIR/$APP_NAME.app" ]]

DOUBLE_SELECTION_ROOT="$TEST_ROOT/select-double"
/bin/mkdir -p "$DOUBLE_SELECTION_ROOT/system" "$DOUBLE_SELECTION_ROOT/user"
make_fixture_bundle "$DOUBLE_SELECTION_ROOT/system/$APP_NAME.app" "$BUNDLE_ID" "system-copy"
make_fixture_bundle "$DOUBLE_SELECTION_ROOT/user/$APP_NAME.app" "$BUNDLE_ID" "user-copy"
set +e
double_selection_output="$(
  select_install_target "$DOUBLE_SELECTION_ROOT/system" "$DOUBLE_SELECTION_ROOT/user" 2>&1
)"
double_selection_status=$?
set -e
if [[ "$double_selection_status" -eq 0 ]] ||
   ! /usr/bin/grep -Fq 'Multiple Goalong History installations were found' <<<"$double_selection_output"; then
  echo "Source target selection did not fail closed for two installed copies." >&2
  exit 1
fi
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$DOUBLE_SELECTION_ROOT/system/$APP_NAME.app/Contents/Info.plist")" == "system-copy" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$DOUBLE_SELECTION_ROOT/user/$APP_NAME.app/Contents/Info.plist")" == "user-copy" ]]

SYMLINK_SELECTION_ROOT="$TEST_ROOT/select-symlink"
/bin/mkdir -p "$SYMLINK_SELECTION_ROOT/system" "$SYMLINK_SELECTION_ROOT/user" "$SYMLINK_SELECTION_ROOT/fixtures"
make_fixture_bundle "$SYMLINK_SELECTION_ROOT/fixtures/$APP_NAME.app" "$BUNDLE_ID" "symlink-target"
/bin/ln -s "$SYMLINK_SELECTION_ROOT/fixtures/$APP_NAME.app" "$SYMLINK_SELECTION_ROOT/user/$APP_NAME.app"
set +e
symlink_selection_output="$(
  select_install_target "$SYMLINK_SELECTION_ROOT/system" "$SYMLINK_SELECTION_ROOT/user" 2>&1
)"
symlink_selection_status=$?
set -e
if [[ "$symlink_selection_status" -eq 0 ]] ||
   ! /usr/bin/grep -Fq 'Refusing symlinked installed app' <<<"$symlink_selection_output"; then
  echo "Source target selection did not reject a symlinked installed app." >&2
  exit 1
fi

TARGET_DIR="$TEST_ROOT/Applications"
TARGET_APP="$TARGET_DIR/$APP_NAME.app"
BACKUP_APP="$TARGET_DIR/.Goalong History.source-install-backup.app"
INSTALL_STAGE_ROOT="$TARGET_DIR/.goalong-history-source-stage.success"
/bin/mkdir -p "$TARGET_DIR" "$INSTALL_STAGE_ROOT"
make_fixture_bundle "$TARGET_APP" "$BUNDLE_ID" "1"
make_fixture_bundle "$INSTALL_STAGE_ROOT/$APP_NAME.app" "$BUNDLE_ID" "2"

validate_app_bundle "$TARGET_APP" >/dev/null 2>&1
replace_staged_bundle "$INSTALL_STAGE_ROOT/$APP_NAME.app" >/dev/null 2>&1
validate_app_bundle "$TARGET_APP" >/dev/null 2>&1
finalize_replacement
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$TARGET_APP/Contents/Info.plist")" == "2" ]]
[[ ! -e "$BACKUP_APP" && ! -L "$BACKUP_APP" ]]

obsolete_local_app="$TEST_ROOT/$OBSOLETE_LOCAL_APP_NAME.app"
make_fixture_bundle "$obsolete_local_app" "$OBSOLETE_LOCAL_BUNDLE_ID" "1"
remove_verified_obsolete_local_bundle "$obsolete_local_app"
[[ ! -e "$obsolete_local_app" && ! -L "$obsolete_local_app" ]]

unexpected_local_app="$TEST_ROOT/unexpected-$OBSOLETE_LOCAL_APP_NAME.app"
make_fixture_bundle "$unexpected_local_app" "example.unrelated.local" "1"
remove_verified_obsolete_local_bundle "$unexpected_local_app"
[[ -d "$unexpected_local_app" && ! -L "$unexpected_local_app" ]]

INSTALL_STAGE_ROOT="$TARGET_DIR/.goalong-history-source-stage.rollback"
/bin/mkdir -p "$INSTALL_STAGE_ROOT"
make_fixture_bundle "$INSTALL_STAGE_ROOT/$APP_NAME.app" "invalid.example.bundle" "3"
if replace_staged_bundle "$INSTALL_STAGE_ROOT/$APP_NAME.app" >/dev/null 2>&1; then
  echo "A staged bundle with the wrong identifier was installed." >&2
  exit 1
fi
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$TARGET_APP/Contents/Info.plist")" == "2" ]]
[[ ! -e "$BACKUP_APP" && ! -L "$BACKUP_APP" ]]

LOG_DIR="$TEST_ROOT/logs"
LOG_FILE="$LOG_DIR/installer.log"
LOG_MAX_BYTES=1024
LOG_BACKUP_COUNT=2
prepare_installer_log
/bin/dd if=/dev/zero of="$LOG_FILE" bs=3072 count=1 >/dev/null 2>&1
trim_log_to_limit "$LOG_FILE"
[[ "$(/usr/bin/stat -f '%z' "$LOG_FILE")" -eq "$LOG_MAX_BYTES" ]]
prepare_installer_log
/bin/dd if=/dev/zero of="$LOG_FILE" bs=2048 count=1 >/dev/null 2>&1
trim_log_to_limit "$LOG_FILE"
prepare_installer_log
[[ -f "$LOG_FILE.1" && -f "$LOG_FILE.2" ]]
[[ "$(/usr/bin/stat -f '%z' "$LOG_FILE.1")" -le "$LOG_MAX_BYTES" ]]
[[ "$(/usr/bin/stat -f '%z' "$LOG_FILE.2")" -le "$LOG_MAX_BYTES" ]]

VERBOSE=1
run_step_state="before"
mutate_run_step_state() {
  run_step_state="after"
  echo "verbose state preservation fixture"
}
run_step "Checking verbose state preservation" mutate_run_step_state \
  >"$TEST_ROOT/run-step-output.log"
[[ "$run_step_state" == "after" ]]
/usr/bin/grep -Fq 'verbose state preservation fixture' "$TEST_ROOT/run-step-output.log"
/usr/bin/grep -Fq 'verbose state preservation fixture' "$LOG_FILE"
VERBOSE=0

# make local / make perso export these to install_from_source.sh, which runs this test.
# Child installers must not inherit them: a leaked prebuilt app or local-try flag turns
# the rejection checks below into a real install (and a recursive safety test).
CLEAN_INSTALL_ENV=(env -u LOCALHISTORY_PREBUILT_APP -u GOALONG_LOCAL_TRY -u LOCALHISTORY_RUN_TESTS
  -u LOCALHISTORY_LOCAL_TRY_BASE -u GOALONG_LOCAL_PERSO -u GOALONG_LOCAL_NO_INSTALL -u GOALONG_LOCAL_OUT
  -u GOALONG_INSTALL_DURING_LOCK -u GOALONG_QUIT_WAIT_TENTHS -u GOALONG_QUIT_PROMPT_WAIT_TENTHS)

set +e
test_override_output="$("${CLEAN_INSTALL_ENV[@]}" LOCALHISTORY_RUN_TESTS=0 "$SCRIPT_DIR/install_from_source.sh" 2>&1)"
test_override_status=$?
set -e
if [[ "$test_override_status" -ne 64 ]] || ! /usr/bin/grep -Fq 'Source installation requires the full test suite' <<<"$test_override_output"; then
  echo "Source installation did not reject LOCALHISTORY_RUN_TESTS=0." >&2
  exit 1
fi
set +e
prebuilt_output="$("${CLEAN_INSTALL_ENV[@]}" LOCALHISTORY_PREBUILT_APP=/nonexistent.app "$SCRIPT_DIR/install_from_source.sh" 2>&1)"
prebuilt_status=$?
set -e
if [[ "$prebuilt_status" -ne 64 ]] || ! /usr/bin/grep -Fq 'only accepted from make local' <<<"$prebuilt_output"; then
  echo "Source installation accepted a prebuilt app outside make local." >&2
  exit 1
fi

# make local: refuse when the installed build in the real target folder is newer than the try.
write_build() { # APP BUILD
  /bin/mkdir -p "$1/Contents"
  /usr/bin/printf '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleVersion</key><string>%s</string></dict></plist>' "$2" >"$1/Contents/Info.plist"
}
write_build "$TEST_ROOT/downgrade-src.app" 30000000.4266167.303799
TARGET_DIR="$TEST_ROOT/downgrade-target"
write_build "$TARGET_DIR/$APP_NAME.app" 30000000.4266168.1
if GOALONG_LOCAL_TRY=1 refuse_local_try_downgrade "$TEST_ROOT/downgrade-src.app" 2>/dev/null; then
  echo "make local accepted a downgrade over a newer installed build." >&2
  exit 1
fi
write_build "$TARGET_DIR/$APP_NAME.app" 30000000.4266167.303702
GOALONG_LOCAL_TRY=1 refuse_local_try_downgrade "$TEST_ROOT/downgrade-src.app"
# make local never force-quits and never installs over a scheduled lock.
set +e
sigkill_output="$(GOALONG_LOCAL_TRY=1 GOALONG_QUIT_WAIT_TENTHS=1 GOALONG_QUIT_PROMPT_WAIT_TENTHS=1 GOALONG_LATE_QUIT_DIR="$TEST_ROOT/late-quit" /bin/bash -c '
  source "$1"; /usr/bin/pgrep() { return 0; }; /usr/bin/pkill() { [[ "$1" != -KILL ]] || echo KILLED; return 0; }
  quit_running_goalong goalong-test-never' _ "$SCRIPT_DIR/install_from_source.sh" 2>&1)"
sigkill_status=$?
HOME_LOCK="$TEST_ROOT/home-lock"
/bin/mkdir -p "$HOME_LOCK/Library/Application Support/LocalHistory/Blocking"
/bin/date -v+1H +%s >"$HOME_LOCK/Library/Application Support/LocalHistory/Blocking/locked-until"
lock_output="$("${CLEAN_INSTALL_ENV[@]}" HOME="$HOME_LOCK" GOALONG_LOCAL_TRY=1 /bin/bash -c 'source "$1"; refuse_install_during_severe_block' _ "$SCRIPT_DIR/install_from_source.sh" 2>&1)"
lock_status=$?
set -e
if [[ "$sigkill_status" -ne 1 ]] || [[ "$sigkill_output" == *KILLED* ]] || ! grep -Fq 'never force-quits' <<<"$sigkill_output"; then
  echo "make local quit path force-killed or did not stop: $sigkill_output" >&2
  exit 1
fi
if ! grep -Fq 'blocking password to quit' <<<"$sigkill_output"; then
  echo "make local did not say Goalong asks its password to quit: $sigkill_output" >&2
  exit 1
fi
if [[ "$lock_status" -ne 3 ]] || ! grep -Fq 'scheduled' <<<"$lock_output"; then
  echo "make local did not refuse a locked-until block: $lock_output" >&2
  exit 1
fi

# bugs-mise-a-jour-02: the classic installer never force-quits either. A SIGTERM refused by a protection (a locked
# session that began during the wait) must not end in SIGKILL and a replacement.
set +e
classic_kill_output="$(env -u GOALONG_LOCAL_TRY GOALONG_QUIT_WAIT_TENTHS=1 GOALONG_QUIT_PROMPT_WAIT_TENTHS=1 GOALONG_LATE_QUIT_DIR="$TEST_ROOT/late-quit-classic" GOALONG_LATE_RELAUNCH_SYNC=0 /bin/bash -c '
  source "$1"; /usr/bin/pgrep() { return 0; }; /usr/bin/pkill() { [[ "$1" != -KILL ]] || echo KILLED; return 0; }
  start_late_quit_watch() { :; }
  quit_running_goalong goalong-test-never; echo REPLACED' _ "$SCRIPT_DIR/install_from_source.sh" 2>&1)"
classic_kill_status=$?
set -e
if [[ "$classic_kill_status" -ne 1 ]] || [[ "$classic_kill_output" == *KILLED* ]] || [[ "$classic_kill_output" == *REPLACED* ]] \
   || ! grep -F 'never force-quits' <<<"$classic_kill_output" >/dev/null; then
  echo "classic install quit path force-killed Goalong or went on to replace it: $classic_kill_output" >&2
  exit 1
fi

# bugs-mise-a-jour-03: without a severe block, the continuity guard is still released before the quit, so it cannot
# reopen Goalong in the middle of the replacement. Classic and make local, no marker or a scheduled lock only.
HOME_FREE="$TEST_ROOT/home-free"
/bin/mkdir -p "$HOME_FREE/Library/Application Support/LocalHistory/Blocking"
for local_try in 0 1; do
  release_output="$("${CLEAN_INSTALL_ENV[@]}" HOME="$HOME_FREE" GOALONG_LOCAL_TRY="$local_try" /bin/bash -c '
    source "$1"; release_blocking_guard() { echo "RELEASED $*"; }; refuse_install_during_severe_block' _ "$SCRIPT_DIR/install_from_source.sh" 2>&1)"
  if ! grep -F "RELEASED /Applications/$APP_NAME.app $HOME_FREE/Applications/$APP_NAME.app" <<<"$release_output" >/dev/null; then
    echo "the installer did not release the continuity guard before quitting (local try $local_try): $release_output" >&2
    exit 1
  fi
done
/bin/date -v+1H +%s >"$HOME_FREE/Library/Application Support/LocalHistory/Blocking/locked-until"
release_output="$("${CLEAN_INSTALL_ENV[@]}" HOME="$HOME_FREE" /bin/bash -c '
  source "$1"; release_blocking_guard() { echo "RELEASED"; }; refuse_install_during_severe_block' _ "$SCRIPT_DIR/install_from_source.sh" 2>&1)"
grep -Fx RELEASED <<<"$release_output" >/dev/null || { echo "scheduled lock: guard not released: $release_output" >&2; exit 1; }

# make perso, locked block, Goalong already closed by its own « Quitter » of this boot and guard ended: installed without
# a quit, a reopening or an unregistered guard. Every other case keeps the refusal (Mathis, 2026-12-27).
HOME_CLOSED="$TEST_ROOT/home-closed"
CLOSED_BLOCKING="$HOME_CLOSED/Library/Application Support/LocalHistory/Blocking"
/bin/mkdir -p "$CLOSED_BLOCKING"
/bin/date -v+1H +%s >"$CLOSED_BLOCKING/guard-until"
write_release() { # REASON BOOT_SESSION
  /bin/rm -f "$CLOSED_BLOCKING/guard-release"
  /usr/bin/printf '{"bootSession":"%s","bootTime":1.5,"pid":4,"reason":"%s","writtenAt":2.5}' "$2" "$1" >"$CLOSED_BLOCKING/guard-release"
}
closed_install() { # EXPECTED_STATUS WHAT PERSO RUNNING_AT_CHECK RUNNING_AT_QUIT
  local output status
  set +e
  output="$("${CLEAN_INSTALL_ENV[@]}" HOME="$HOME_CLOSED" GOALONG_LOCAL_TRY=1 GOALONG_LOCAL_PERSO="$3" AT_CHECK="$4" AT_QUIT="$5" /bin/bash -c '
    source "$1"; release_blocking_guard() { echo RELEASED; }; goalong_or_guard_running() { [[ "$AT_CHECK" == 1 ]]; }
    /usr/bin/pgrep() { [[ "$AT_QUIT" == 1 ]]; }; /usr/bin/pkill() { echo SIGNALLED; }
    refuse_install_during_severe_block; quit_running_goalong goalong-test-never; echo "CLOSED=$WAS_CLOSED"' _ "$SCRIPT_DIR/install_from_source.sh" 2>&1)"
  status=$?
  set -e
  if [[ "$status" -ne "$1" || "$output" == *RELEASED* || "$output" == *SIGNALLED* ]] || { [[ "$1" == 0 ]] && [[ "$output" != *CLOSED=1* ]]; }; then
    echo "closed Goalong during a locked block, $2: status $status, $output" >&2
    exit 1
  fi
}
THIS_BOOT="$(/usr/sbin/sysctl -n kern.bootsessionuuid)"
write_release user_quit "$THIS_BOOT"
closed_install 0 "allowed quit" 1 0 0
closed_install 3 "make local" 0 0 0
closed_install 3 "Goalong or its guard still runs" 1 1 0
closed_install 3 "opened during the installation" 1 0 1
write_release user_quit 00000000-0000-0000-0000-000000000000
closed_install 3 "quit of another boot" 1 0 0
write_release session_end "$THIS_BOOT"
closed_install 3 "end of session" 1 0 0
write_release user_quit "$THIS_BOOT"
/bin/mv "$CLOSED_BLOCKING/guard-release" "$TEST_ROOT/release-elsewhere"
closed_install 3 "no release" 1 0 0
/bin/ln -s "$TEST_ROOT/release-elsewhere" "$CLOSED_BLOCKING/guard-release"
closed_install 3 "linked release" 1 0 0

MARKER_FILE="$TEST_ROOT/legacy-marker"
/usr/bin/printf '%s\n' 'captureFullContents' >"$MARKER_FILE"
set +e
marker_audit_output="$(LOCALHISTORY_AUDIT_BINARY="$MARKER_FILE" "$SCRIPT_DIR/audit_privacy_boundaries.sh" 2>&1)"
marker_audit_status=$?
set -e
if [[ "$marker_audit_status" -eq 0 ]] || ! /usr/bin/grep -Fq 'Legacy Agent Activity content-vault marker found' <<<"$marker_audit_output"; then
  echo "Binary privacy audit did not reject a legacy marker." >&2
  exit 1
fi

echo "Source installer safety tests passed: forced tests, unique target selection, symlink refusal, exact identities, single-app cleanup, staged validation, rollback, verbose state preservation, binary audit and bounded logs."
