#!/bin/bash
set -euo pipefail

APP_NAME="Goalong History"
EXECUTABLE_NAME="Goalong History"
PREVIOUS_APP_NAME="GoLong History"
LEGACY_APP_NAME="LocalHistory"
OBSOLETE_LOCAL_APP_NAME="Goalong History Local"
OBSOLETE_LOCAL_BUNDLE_ID="ai.goalong.localhistory.local"
BUNDLE_ID="ai.goalong.localhistory"
PRIVACY_MARKER_KEY="LocalHistoryAgentActivityDirectSourceV2"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI_LINK_INSTALLER="$ROOT_DIR/scripts/install_cli_link.sh"
# shellcheck source=install_cli_link.sh
source "$CLI_LINK_INSTALLER"
LOG_DIR="$HOME/Library/Logs/LocalHistory"
LOG_FILE="$LOG_DIR/installer.log"
LOG_MAX_BYTES=$((2 * 1024 * 1024))
LOG_BACKUP_COUNT=2
VERBOSE="${LOCALHISTORY_INSTALL_VERBOSE:-0}"

BUILD_OUTPUT=""
INSTALL_STAGE_ROOT=""
TARGET_DIR=""
TARGET_APP=""
BACKUP_APP=""
REPLACEMENT_ACTIVE=0
ORIGINAL_TARGET_PRESENT=0
# 1 from the moment a running Goalong was asked to quit: from then on, whatever happens, the installed app (the old
# one restored by the rollback, or the new one) is opened again in the background (open -g -j) when the script ends.
# A Goalong that was not running is never opened (T-060, WAS_CLOSED below).
QUIT_DONE=0
# A quit left pending after the password wait (L1L2-04) has exactly one owner: the late watcher of the run that
# gave up, or the newer installation that took it over (`owner` renamed away). `firing` = the watcher reopens now.
LATE_QUIT_DIR="${GOALONG_LATE_QUIT_DIR:-$HOME/Library/Caches/goalong-install-late-quit}"
LATE_POLL_SECONDS="${GOALONG_LATE_POLL_SECONDS:-1}"
QUIT_PIDS=""      # Goalong processes this run asked to quit
INHERITED_PIDS="" # processes whose pending quit this run took over from a late watcher
# F2: the duty taken over stays on disk as this run's own `owner.<token>` until it is settled or handed back,
# so a run killed by SIGKILL leaves it to the next installation instead of losing it.
INHERITED_TOKEN=""
DEFERRED_SIGNAL="" # F6: a signal received while the new app is being opened; honoured once that is settled
# T-060: 1 when no Goalong ran at the quit step and no earlier run left a pending reopen. Then nothing opens
# Goalong: the new bundle is installed (verified, with rollback) and starts when the owner opens it.
WAS_CLOSED=0
# 1 when a make perso goes on during a locked block because its owner had already closed Goalong (owner_closed_goalong).
CLOSED_DURING_LOCK=0

bundle_identifier_from_plist() {
  /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null
}

bundle_identifier_from_signature() {
  local details
  if ! details="$(/usr/bin/codesign -dv --verbose=4 "$1" 2>&1)"; then
    return 1
  fi
  /usr/bin/awk -F= '/^Identifier=/{print $2; exit}' <<<"$details"
}

bundle_signature_kind() {
  local details
  if ! details="$(/usr/bin/codesign -dv --verbose=4 "$1" 2>&1)"; then
    return 1
  fi
  if /usr/bin/grep -Fxq 'Signature=adhoc' <<<"$details"; then
    printf '%s\n' 'adHoc'
  elif /usr/bin/grep -q '^Authority=Apple Development:' <<<"$details"; then
    printf '%s\n' 'development'
  elif /usr/bin/grep -q '^Authority=Developer ID Application:' <<<"$details"; then
    printf '%s\n' 'developerID'
  elif /usr/bin/grep -q '^Authority=' <<<"$details"; then
    printf '%s\n' 'certificateBacked'
  else
    return 1
  fi
}

bundle_designated_requirement() {
  local requirement
  requirement="$(/usr/bin/codesign -d -r- "$1" 2>&1)" || return 1
  /usr/bin/sed -n 's/^designated => //p' <<<"$requirement"
}

privacy_identity_replacement_allowed() {
  local installed_kind="$1"
  local source_kind="$2"
  local installed_requirement="$3"
  local source_requirement="$4"

  # One migration from a build-specific ad-hoc CDHash to a certificate-backed
  # requirement is desirable: later updates signed by that certificate keep TCC.
  if [[ "$installed_kind" == 'adHoc' && "$source_kind" != 'adHoc' ]]; then
    return 0
  fi

  # Otherwise the designated requirement must remain byte-for-byte stable.
  # This rejects repeated ad-hoc rebuilds and certificate/team changes before
  # they can invalidate Accessibility, Input Monitoring, or Full Disk Access.
  [[ -n "$installed_requirement" \
     && "$installed_requirement" == "$source_requirement" ]]
}

verify_replacement_preserves_privacy_identity() {
  local installed_app="$1"
  local source_app="$2"
  local installed_kind
  local source_kind
  local installed_requirement
  local source_requirement

  [[ ! -e "$installed_app" && ! -L "$installed_app" ]] && return 0
  installed_kind="$(bundle_signature_kind "$installed_app")" || return 1
  source_kind="$(bundle_signature_kind "$source_app")" || return 1
  installed_requirement="$(bundle_designated_requirement "$installed_app")" || return 1
  source_requirement="$(bundle_designated_requirement "$source_app")" || return 1

  if privacy_identity_replacement_allowed \
      "$installed_kind" "$source_kind" "$installed_requirement" "$source_requirement"; then
    if [[ "$installed_kind" == 'adHoc' && "$source_kind" != 'adHoc' ]]; then
      echo "  ! Migrating Goalong History from an ad-hoc identity to a stable certificate-backed identity." >&2
      echo "    macOS may require one final approval; later same-identity updates will preserve it." >&2
    fi
    return 0
  fi

  echo "Refusing to replace Goalong History with a different macOS privacy identity." >&2
  echo "Installed: $installed_kind · $installed_requirement" >&2
  echo "Candidate: $source_kind · $source_requirement" >&2
  echo "Use the same signing certificate as the installed app; repeated ad-hoc replacements reset permissions." >&2
  return 1
}

bundle_has_expected_identity() {
  local app_path="$1"
  local plist_identifier
  local signature_identifier

  [[ -d "$app_path" && ! -L "$app_path" ]] || return 1
  plist_identifier="$(bundle_identifier_from_plist "$app_path")" || return 1
  signature_identifier="$(bundle_identifier_from_signature "$app_path")" || return 1
  [[ "$plist_identifier" == "$BUNDLE_ID" && "$signature_identifier" == "$BUNDLE_ID" ]]
}

bundle_has_direct_source_privacy_marker() {
  [[ "$(/usr/libexec/PlistBuddy -c "Print :$PRIVACY_MARKER_KEY" "$1/Contents/Info.plist" 2>/dev/null)" == "true" ]]
}

verify_bundle_signature() {
  /usr/bin/codesign --verify --deep --strict --verbose=2 "$1"
}

bundle_has_goalong_cli() {
  local cli="$1/Contents/MacOS/goalong"
  [[ -f "$cli" && ! -L "$cli" && -x "$cli" ]] || return 1
  /usr/bin/codesign --verify --strict --verbose=2 "$cli" >/dev/null 2>&1 || return 1
  [[ "$(bundle_identifier_from_signature "$cli")" == "$BUNDLE_ID" ]]
}

audit_bundle_privacy() {
  local app_path="$1"
  local executable="$app_path/Contents/MacOS/$EXECUTABLE_NAME"

  if [[ ! -f "$executable" || -L "$executable" || ! -r "$executable" || ! -x "$executable" ]]; then
    echo "Expected a readable regular executable at $executable" >&2
    return 1
  fi
  env LOCALHISTORY_AUDIT_BINARY="$executable" "$ROOT_DIR/scripts/audit_privacy_boundaries.sh"
}

bundle_has_single_app_security_policy() {
  local app_path="$1"
  local info_plist="$app_path/Contents/Info.plist"

  [[ -f "$info_plist" && ! -L "$info_plist" ]] || return 1
  [[ "$(/usr/bin/plutil -extract GoalongBuildEdition raw -expect string -o - "$info_plist" 2>/dev/null)" == "unified" ]] \
    || return 1
  /usr/bin/python3 "$ROOT_DIR/scripts/update_policy.py" --verify-info "$info_plist" || return 1
  [[ -d "$app_path/Contents/Frameworks/Sparkle.framework" ]] || return 1
  /usr/bin/codesign --verify --strict "$app_path/Contents/Frameworks/Sparkle.framework" >/dev/null 2>&1
}

validate_app_bundle() {
  local app_path="$1"

  if ! bundle_has_expected_identity "$app_path"; then
    echo "Refusing bundle with an identifier other than $BUNDLE_ID: $app_path" >&2
    return 1
  fi
  if ! bundle_has_direct_source_privacy_marker "$app_path"; then
    echo "Refusing a bundle without the direct-source Agent Activity privacy marker: $app_path" >&2
    return 1
  fi
  if ! bundle_has_goalong_cli "$app_path"; then
    echo "Refusing a bundle without the signed goalong CLI." >&2
    return 1
  fi
  verify_bundle_signature "$app_path" || return 1
  audit_bundle_privacy "$app_path" || return 1
  if ! bundle_has_single_app_security_policy "$app_path"; then
    echo "Refusing a bundle that is not the unified Goalong app with a valid update policy: $app_path" >&2
    return 1
  fi
}

trim_log_to_limit() {
  local path="$1"
  local size
  local temporary

  [[ -e "$path" ]] || return 0
  if [[ ! -f "$path" || -L "$path" ]]; then
    echo "Installer log must be a regular file: $path" >&2
    return 1
  fi
  size="$(/usr/bin/stat -f '%z' "$path")"
  if [[ "$size" -le "$LOG_MAX_BYTES" ]]; then
    return 0
  fi

  temporary="$(/usr/bin/mktemp "$LOG_DIR/.installer-log.XXXXXX")"
  /usr/bin/tail -c "$LOG_MAX_BYTES" "$path" >"$temporary"
  /bin/chmod 600 "$temporary"
  /bin/mv -f "$temporary" "$path"
}

prepare_installer_log() {
  local index
  local source
  local destination

  /bin/mkdir -p "$LOG_DIR"
  /bin/chmod 700 "$LOG_DIR"
  if [[ -L "$LOG_FILE" ]]; then
    echo "Refusing symlinked installer log: $LOG_FILE" >&2
    return 1
  fi
  for ((index = 1; index <= LOG_BACKUP_COUNT; index++)); do
    destination="$LOG_FILE.$index"
    if [[ -e "$destination" || -L "$destination" ]]; then
      if [[ ! -f "$destination" || -L "$destination" ]]; then
        echo "Refusing unexpected installer log backup: $destination" >&2
        return 1
      fi
    fi
  done

  if [[ -f "$LOG_FILE" && -s "$LOG_FILE" ]]; then
    trim_log_to_limit "$LOG_FILE"
    for ((index = LOG_BACKUP_COUNT; index >= 2; index--)); do
      source="$LOG_FILE.$((index - 1))"
      destination="$LOG_FILE.$index"
      if [[ -e "$source" || -L "$source" ]]; then
        if [[ ! -f "$source" || -L "$source" ]]; then
          echo "Refusing unexpected installer log backup: $source" >&2
          return 1
        fi
        /bin/mv -f "$source" "$destination"
      fi
    done
    /bin/mv -f "$LOG_FILE" "$LOG_FILE.1"
  fi

  : >"$LOG_FILE"
  /bin/chmod 600 "$LOG_FILE"
}

run_step() {
  local title="$1"
  local status
  local initial_log_bytes
  shift

  printf '  • %s… ' "$title"
  set +e
  if [[ "$VERBOSE" == "1" ]]; then
    echo
    initial_log_bytes="$(/usr/bin/stat -f '%z' "$LOG_FILE" 2>/dev/null || echo 0)"
    "$@" >>"$LOG_FILE" 2>&1
    status=$?
    /usr/bin/tail -c "+$((initial_log_bytes + 1))" "$LOG_FILE"
  else
    "$@" >>"$LOG_FILE" 2>&1
    status=$?
  fi
  set -e
  trim_log_to_limit "$LOG_FILE"

  if [[ "$status" -eq 0 ]]; then
    if [[ "$VERBOSE" == "1" ]]; then
      echo "    done"
    else
      echo "done"
    fi
    return 0
  fi

  echo "failed"
  echo "See $LOG_FILE" >&2
  /usr/bin/tail -n 40 "$LOG_FILE" >&2 || true
  return "$status"
}

safe_remove_temporary_directory() {
  local path="$1"
  local name

  [[ -n "$path" && -d "$path" && ! -L "$path" ]] || return 0
  name="$(/usr/bin/basename "$path")"
  case "$name" in
    localhistory-source-install.*|.goalong-history-source-stage.*)
      /bin/rm -rf -- "$path"
      ;;
    *)
      echo "Refusing to remove unexpected temporary directory: $path" >&2
      return 1
      ;;
  esac
}

safe_remove_backup_bundle() {
  local path="$1"
  local expected="$TARGET_DIR/.Goalong History.source-install-backup.app"

  [[ ! -e "$path" && ! -L "$path" ]] && return 0
  if [[ "$path" != "$expected" || ! -d "$path" || -L "$path" ]]; then
    echo "Refusing to remove unexpected rollback bundle: $path" >&2
    return 1
  fi
  if ! bundle_has_expected_identity "$path"; then
    echo "Refusing to remove rollback bundle with an unexpected identifier: $path" >&2
    return 1
  fi
  verify_bundle_signature "$path" >/dev/null 2>&1 || return 1
  /bin/rm -rf -- "$path"
}

rollback_replacement() {
  local failed_app=""

  if [[ "$REPLACEMENT_ACTIVE" -ne 1 ]]; then
    return 0
  fi

  if [[ -n "$TARGET_APP" && ( -e "$TARGET_APP" || -L "$TARGET_APP" ) ]]; then
    if [[ -n "$INSTALL_STAGE_ROOT" && -d "$INSTALL_STAGE_ROOT" && ! -L "$INSTALL_STAGE_ROOT" ]]; then
      failed_app="$INSTALL_STAGE_ROOT/failed-$APP_NAME.app"
      /bin/mv "$TARGET_APP" "$failed_app" 2>/dev/null || true
    fi
  fi
  if [[ "$ORIGINAL_TARGET_PRESENT" -eq 1 && -d "$BACKUP_APP" && ! -L "$BACKUP_APP" && ! -e "$TARGET_APP" ]]; then
    /bin/mv "$BACKUP_APP" "$TARGET_APP" 2>/dev/null || true
  fi
  REPLACEMENT_ACTIVE=0
}

# Open the installed app again, in the background and hidden (never takes the focus). Used after any exit
# that follows the quit request. The duty to reopen ends only when `open` succeeded (L1L2-05): a failure
# returns 1 and keeps QUIT_DONE, so the caller rolls back and the cleanup tries the old app.
relaunch_installed_app() {
  [[ "$QUIT_DONE" -eq 1 ]] || return 0
  local attempt
  if [[ -n "$TARGET_APP" && -d "$TARGET_APP" && ! -L "$TARGET_APP" ]]; then
    for attempt in 1 2 3; do
      if /usr/bin/open -g -j "$TARGET_APP" >>"$LOG_FILE" 2>&1; then QUIT_DONE=0; return 0; fi
      (( attempt == 3 )) || /bin/sleep 1
    done
    echo "  ! Goalong could not be reopened automatically; open it from $TARGET_APP." >&2
  else
    echo "  ! No installed Goalong found to reopen at $TARGET_APP." >&2
  fi
  return 1
}

# The pending quit is owned by exactly one watcher, through its own file `owner.<token>` (pids, one line).
# A new token per watcher: a superseded watcher never mistakes a newer owner file for its own.
write_late_quit_owner() { # TOKEN PID...
  local token="$1"; shift
  /bin/mkdir -p "$LATE_QUIT_DIR" || return 1
  printf '%s\n' "$*" >"$LATE_QUIT_DIR/tmp.$token" && /bin/mv -f "$LATE_QUIT_DIR/tmp.$token" "$LATE_QUIT_DIR/owner.$token"
}

# Password timeout path: Goalong may still quit later (the password is typed after we gave up), even after
# hours. Watch those exact processes, with no time limit, while this watcher still owns the pending quit; then
# open the installed app again. Never forces anything. A newer installation takes the duty over by renaming
# this watcher's owner file away: the watcher then stops without opening anything (L1L2-04).
late_quit_watch() { # TOKEN PID...
  local token="$1" pid alive; shift
  while :; do
    [[ -f "$LATE_QUIT_DIR/owner.$token" ]] || return 0
    alive=0
    for pid in "$@"; do kill -0 "$pid" 2>/dev/null && alive=1; done
    if (( alive == 0 )); then
      /bin/mv "$LATE_QUIT_DIR/owner.$token" "$LATE_QUIT_DIR/firing" 2>/dev/null || return 0
      QUIT_DONE=1
      relaunch_installed_app || true
      /bin/rm -f "$LATE_QUIT_DIR/firing"
      return 0
    fi
    /bin/sleep "$LATE_POLL_SECONDS"
  done
}

start_late_quit_watch() { # PID...
  (( $# > 0 )) || return 0
  local token="$$.$RANDOM$RANDOM.$(/bin/date +%s)"
  write_late_quit_owner "$token" "$@" || { echo "  ! Could not record the pending quit; reopen Goalong by hand if it quits." >&2; return 0; }
  if [[ "${GOALONG_LATE_RELAUNCH_SYNC:-0}" == 1 ]]; then
    late_quit_watch "$token" "$@"
  else
    ( set +e; trap - EXIT; late_quit_watch "$token" "$@" ) >/dev/null 2>&1 </dev/null &
    disown 2>/dev/null || true
  fi
}

# A reopen already firing finishes first (it takes a few seconds). Only a `firing` left for 30 s is stale (its
# watcher died): only then is it removed.
wait_late_quit_firing() {
  local waited=0
  while [[ -e "$LATE_QUIT_DIR/firing" ]] && (( waited < 300 )); do /bin/sleep 0.1; waited=$((waited + 1)); done
  [[ ! -e "$LATE_QUIT_DIR/firing" ]] || /bin/rm -f "$LATE_QUIT_DIR/firing"
}

# Just before this run asks Goalong to quit (F2): take over a quit left pending by an earlier run, so its watcher
# can never reopen the old bundle in the middle of this replacement. Each owner file is renamed to this run's own
# (atomic: a watcher that fires at the same time loses its file or keeps it, never both). A watcher that fired
# just before the rename finishes its reopen before this run goes on (F3).
take_late_quit_obligation() {
  local owner pids mine
  wait_late_quit_firing
  INHERITED_TOKEN="${INHERITED_TOKEN:-$$.$RANDOM$RANDOM.$(/bin/date +%s)}"
  mine="$LATE_QUIT_DIR/owner.$INHERITED_TOKEN"
  pids="$INHERITED_PIDS $(/bin/cat "$mine" 2>/dev/null || true)"
  for owner in "$LATE_QUIT_DIR"/owner.*; do
    [[ -f "$owner" && "$owner" != "$mine" ]] || continue
    /bin/mv "$owner" "$LATE_QUIT_DIR/taken.$INHERITED_TOKEN" 2>/dev/null || continue
    pids="$pids $(/bin/cat "$LATE_QUIT_DIR/taken.$INHERITED_TOKEN" 2>/dev/null || true)"
    # shellcheck disable=SC2086
    write_late_quit_owner "$INHERITED_TOKEN" $pids || true
    /bin/rm -f "$LATE_QUIT_DIR/taken.$INHERITED_TOKEN"
  done
  INHERITED_PIDS="$(echo $pids)"
  wait_late_quit_firing
}

# The quit taken over is settled (or handed to a new watcher): drop this run's owner file.
drop_inherited_late_quit() {
  INHERITED_PIDS=""
  [[ -z "$INHERITED_TOKEN" ]] || /bin/rm -f "$LATE_QUIT_DIR/owner.$INHERITED_TOKEN"
}

# At exit: a quit this run took over and did not settle is handed to a new watcher (still running), or, if
# Goalong quit meanwhile, reopened now with the rest of the cleanup.
hand_back_late_quit() {
  [[ -n "$INHERITED_PIDS" ]] || return 0
  local pid alive=()
  # A newer installation took this run's owner file over: the duty is its own now.
  if [[ -n "$INHERITED_TOKEN" && ! -f "$LATE_QUIT_DIR/owner.$INHERITED_TOKEN" ]]; then INHERITED_PIDS=""; return 0; fi
  for pid in $INHERITED_PIDS; do kill -0 "$pid" 2>/dev/null && alive+=("$pid"); done
  if (( ${#alive[@]} > 0 )); then start_late_quit_watch "${alive[@]}"; else QUIT_DONE=1; fi
  drop_inherited_late_quit
}

cleanup() {
  local status=$?
  rollback_replacement || true
  hand_back_late_quit || true
  relaunch_installed_app || true
  safe_remove_temporary_directory "$INSTALL_STAGE_ROOT" || true
  safe_remove_temporary_directory "$BUILD_OUTPUT" || true
  exit "$status"
}

recover_interrupted_replacement() {
  [[ ! -e "$BACKUP_APP" && ! -L "$BACKUP_APP" ]] && return 0
  if [[ ! -d "$BACKUP_APP" || -L "$BACKUP_APP" ]] || ! bundle_has_expected_identity "$BACKUP_APP"; then
    echo "An unexpected rollback artifact requires manual inspection: $BACKUP_APP" >&2
    return 1
  fi

  if [[ ! -e "$TARGET_APP" && ! -L "$TARGET_APP" ]]; then
    /bin/mv "$BACKUP_APP" "$TARGET_APP"
    if ! verify_bundle_signature "$TARGET_APP"; then
      echo "Restored the prior app, but its signature no longer validates: $TARGET_APP" >&2
      return 1
    fi
    echo "Restored the previous app after an interrupted source installation."
    return 0
  fi

  if ! bundle_has_expected_identity "$TARGET_APP" || ! verify_bundle_signature "$TARGET_APP"; then
    echo "Both an installed app and a rollback app exist; refusing to choose between them." >&2
    return 1
  fi
  safe_remove_backup_bundle "$BACKUP_APP"
}

preflight_existing_target() {
  [[ ! -e "$TARGET_APP" && ! -L "$TARGET_APP" ]] && return 0
  if [[ ! -d "$TARGET_APP" || -L "$TARGET_APP" ]] ||
     ! bundle_has_expected_identity "$TARGET_APP" ||
     ! verify_bundle_signature "$TARGET_APP" >/dev/null 2>&1; then
    echo "Refusing to replace an unexpected item at $TARGET_APP" >&2
    return 1
  fi
}

set_verified_target_directory() {
  local requested_directory="$1"
  local canonical_directory

  if [[ -z "$requested_directory" || ! -d "$requested_directory" || -L "$requested_directory" || ! -w "$requested_directory" ]]; then
    echo "Refusing an unavailable, symlinked, or non-writable application directory: $requested_directory" >&2
    return 1
  fi
  canonical_directory="$(cd "$requested_directory" && pwd -P)" || return 1
  if [[ -z "$canonical_directory" || "$canonical_directory" == "/" ]]; then
    echo "Refusing unsafe application directory: $canonical_directory" >&2
    return 1
  fi
  TARGET_DIR="$canonical_directory"
}

select_install_target() {
  local system_directory="${1:-/Applications}"
  local user_directory="${2:-$HOME/Applications}"
  local directory
  local app_name
  local candidate
  local selected_directory=""
  local existing_count=0
  local -a application_names=("$APP_NAME" "$PREVIOUS_APP_NAME" "$LEGACY_APP_NAME")

  for directory in "$system_directory" "$user_directory"; do
    if [[ -e "$directory" || -L "$directory" ]]; then
      if [[ ! -d "$directory" || -L "$directory" ]]; then
        echo "Refusing unsafe application directory: $directory" >&2
        return 1
      fi
    fi

    for app_name in "${application_names[@]}"; do
      candidate="$directory/$app_name.app"
      [[ ! -e "$candidate" && ! -L "$candidate" ]] && continue
      if [[ -L "$candidate" ]]; then
        echo "Refusing symlinked installed app: $candidate" >&2
        return 1
      fi
      if [[ ! -d "$candidate" ]] ||
         ! bundle_has_expected_identity "$candidate" ||
         ! verify_bundle_signature "$candidate" >/dev/null 2>&1; then
        echo "Refusing unexpected or invalid installed app: $candidate" >&2
        return 1
      fi
      existing_count=$((existing_count + 1))
      selected_directory="$directory"
    done
  done

  if [[ "$existing_count" -gt 1 ]]; then
    echo "Multiple Goalong History installations were found; refusing to create or remove a second copy." >&2
    return 1
  fi

  if [[ "$existing_count" -eq 0 ]]; then
    if [[ -d "$system_directory" && ! -L "$system_directory" && -w "$system_directory" ]]; then
      selected_directory="$system_directory"
    else
      if [[ -L "$user_directory" || ( -e "$user_directory" && ! -d "$user_directory" ) ]]; then
        echo "Refusing unsafe user application directory: $user_directory" >&2
        return 1
      fi
      /bin/mkdir -p "$user_directory"
      selected_directory="$user_directory"
    fi
  fi

  set_verified_target_directory "$selected_directory"
  TARGET_APP="$TARGET_DIR/$APP_NAME.app"
  BACKUP_APP="$TARGET_DIR/.Goalong History.source-install-backup.app"
}

unregister_login_item_if_possible() {
  local app_path="$1"
  local executable_name="$2"
  local executable="$app_path/Contents/MacOS/$executable_name"

  [[ -d "$app_path" && ! -L "$app_path" ]] || return 0
  bundle_has_expected_identity "$app_path" || return 0
  verify_bundle_signature "$app_path" >/dev/null 2>&1 || return 0
  [[ -f "$executable" && ! -L "$executable" && -x "$executable" ]] || return 0

  if "$executable" --unregister-login-item >>"$LOG_FILE" 2>&1; then
    echo "  ✓ Login item unregistered from $app_path"
  else
    echo "  ! Could not unregister the login item from $app_path; continuing with legacy cleanup." >&2
  fi
  trim_log_to_limit "$LOG_FILE"
}

# Spec K: the latest future end among the lock markers of a Blocking folder (locked-until and the
# blocking guard's guard-until), or 0. Only regular files are read; a link is ignored.
goalong_marker_until() { # MARKER_FILE: its end when it is a regular file in the future, else 0
  local value
  [[ -f "$1" && ! -L "$1" ]] || { echo 0; return; }
  value="$(/usr/bin/head -c 12 "$1" | /usr/bin/tr -cd '0-9')"
  if [[ -n "$value" ]] && (( value > $(/bin/date +%s) )); then echo "$value"; else echo 0; fi
}
goalong_severe_block_until() { # BLOCKING_DIR
  local marker value latest=0
  for marker in "$1/locked-until" "$1/guard-until"; do
    value="$(goalong_marker_until "$marker")"
    if (( value > latest )); then latest="$value"; fi
  done
  echo "$latest"
}

# Spec K: stop the blocking guard agent and remove its registration, so it cannot reopen Goalong
# during a replacement or a removal. Only builds that know --unregister-guard are run (an older
# build would start the full app); the app itself refuses (exit 3) during a severe block unless
# GOALONG_UNINSTALL_DURING_LOCK=1 or GOALONG_INSTALL_DURING_LOCK=1.
# --unregister-guard runs first: with the override it leaves guard-override, so the running app neither
# registers the guard again when its connection drops nor ignores the SIGTERM that follows.
release_blocking_guard() { # APP_PATH...
  local app executable guard_status
  for app in "$@"; do
    executable="$app/Contents/MacOS/$EXECUTABLE_NAME"
    [[ -x "$executable" ]] || continue
    /usr/bin/grep -qaF -- '--unregister-guard' "$executable" 2>/dev/null || continue
    guard_status=0
    "$executable" --unregister-guard >/dev/null 2>&1 || guard_status=$?
    # Exit 4: the guard may still be registered, or this copy has no known guard.
    # The replacement or removal goes on (stopping here would leave a
    # half-done install or a bundle that cannot be removed), but the person is told.
    if [[ "$guard_status" -eq 4 ]]; then
      echo "  ! Goalong n’a pas pu confirmer que le service de protection de $app est supprimé. Si Goalong se rouvre seul, retirez-le dans Réglages Système › Général › Ouverture." >&2
    elif [[ "$guard_status" -ne 0 ]]; then
      # 3 = refused by a severe block, anything else = crash or unknown: same follow-through, but say it.
      echo "  ! Le service de protection de $app n’a pas été retiré (code $guard_status). Si Goalong se rouvre seul, retirez-le dans Réglages Système › Général › Ouverture." >&2
    fi
  done
  /bin/launchctl bootout "gui/$UID/$BUNDLE_ID.blocking-guard" >/dev/null 2>&1 || true
}
# make perso only (Mathis, 2026-12-27: a locked block must not stop the updates of a Goalong already closed).
# True when Goalong is closed by its own allowed « Quitter » of this boot (guard-release) and its guard has ended:
# nothing is enforced now, nothing can reopen the app during the copy, and the block, kept in the data, resumes when the
# owner opens Goalong. A kill, a crash or a token of another boot is not a quit: the refusal stays.
goalong_or_guard_running() {
  local name
  for name in "$EXECUTABLE_NAME" "$PREVIOUS_APP_NAME" "$LEGACY_APP_NAME" "$OBSOLETE_LOCAL_APP_NAME"; do
    if /usr/bin/pgrep -x "$name" >/dev/null 2>&1; then return 0; fi
  done
  /usr/bin/pgrep -f 'Contents/MacOS/goalong-blocking-guard' >/dev/null 2>&1
}
owner_closed_goalong() { # BLOCKING_DIR
  local release="$1/guard-release" reason session boot
  [[ "${GOALONG_LOCAL_PERSO:-}" == 1 && -f "$release" && ! -L "$release" ]] || return 1
  reason="$(/usr/bin/plutil -extract reason raw -o - "$release" 2>/dev/null || true)"
  session="$(/usr/bin/plutil -extract bootSession raw -o - "$release" 2>/dev/null || true)"
  boot="$(/usr/sbin/sysctl -n kern.bootsessionuuid 2>/dev/null || true)"
  [[ "$reason" == user_quit && -n "$boot" && "$session" == "$boot" ]] || return 1
  ! goalong_or_guard_running
}

# Spec K: during a severe block the blocking guard would reopen the old app in the middle of the copy,
# and the block is a commitment. Refuse (exit 3) unless GOALONG_INSTALL_DURING_LOCK=1, which first
# stops and unregisters the guard.
# Only guard-until (a severe block already running) refuses: a locked session that has not started yet
# arms nothing, and only gets the note it always had.
refuse_install_during_severe_block() {
  local until blocking="$HOME/Library/Application Support/LocalHistory/Blocking"
  if [[ "${GOALONG_LOCAL_TRY:-}" == 1 ]]; then
    # make local never installs over a block, running (guard-until) or scheduled (locked-until).
    until="$(goalong_severe_block_until "$blocking")"
    if (( until > 0 )) && owner_closed_goalong "$blocking"; then
      # The guard has ended by itself: nothing to unregister, and its release token stays as it is.
      CLOSED_DURING_LOCK=1
      echo "Goalong was closed by its owner during a locked block (until $(/bin/date -r "$until" '+%Y-%m-%d %H:%M')): replaced without opening it; the block resumes when Goalong opens."
      return 0
    fi
    if (( until > 0 )); then
      echo "A locked block is active or scheduled until $(/bin/date -r "$until" '+%Y-%m-%d %H:%M'). make local did not replace Goalong History; run it again after that time." >&2
      exit 3
    fi
  fi
  until="$(goalong_marker_until "$blocking/guard-until")"
  if (( until == 0 )); then
    if (( $(goalong_marker_until "$blocking/locked-until") > 0 )); then
      echo "A locked block is active or scheduled: Goalong History reopens at the end of this installation and resumes it."
    fi
    # bugs-mise-a-jour-03: no severe block, but the continuity guard (reopen after a forced quit) may be armed. It
    # cannot tell the installer's SIGTERM from a crash and would reopen Goalong during the replacement. Hand the
    # reopen duty to this installer first: --unregister-guard removes guard-continuity and the service, and is
    # never refused here (no guard-until). The reopened app arms its guard again (a severe block at once).
    release_blocking_guard "/Applications/$APP_NAME.app" "$HOME/Applications/$APP_NAME.app"
    return 0
  fi
  # No installed copy (forced uninstall without --purge-data): no guard can reopen anything during the
  # copy. The new app reads the block from its kept data and arms its own guard again.
  if [[ ! -d "/Applications/$APP_NAME.app" && ! -d "$HOME/Applications/$APP_NAME.app" ]]; then
    echo "A locked block is active, but no installed Goalong History was found: installing; the block resumes at launch."
    return 0
  fi
  if [[ "${GOALONG_INSTALL_DURING_LOCK:-}" != 1 ]]; then
    echo "A locked block is active until $(/bin/date -r "$until" '+%Y-%m-%d %H:%M'). Goalong History was not replaced." >&2
    echo "Run this again after that time, or: GOALONG_INSTALL_DURING_LOCK=1 (Goalong reopens and resumes the block)." >&2
    exit 3
  fi
  release_blocking_guard "/Applications/$APP_NAME.app" "$HOME/Applications/$APP_NAME.app"
}

# Ask the running app to quit with SIGTERM: it flushes its history, seals the minute and closes its journal.
# Wait for it (8 s by default), then for its password prompt; never force it. Names are executable names.
# None running and no pending reopen: nothing to quit, and Goalong stays closed (WAS_CLOSED, T-060).
quit_running_goalong() {
  local name waited=0 limit="${GOALONG_QUIT_WAIT_TENTHS:-80}" running=0
  # T-060: never open a Goalong the owner had closed (a block could start at once, mid-game). Only what this run
  # closes, or a reopen an earlier run still owes (INHERITED_PIDS), is opened again.
  for name in "$@"; do if /usr/bin/pgrep -x "$name" >/dev/null 2>&1; then running=1; fi; done
  if (( running == 0 )) && [[ -z "$INHERITED_PIDS" ]]; then
    WAS_CLOSED=1 QUIT_DONE=0 QUIT_PIDS=""
    return 0
  fi
  if (( CLOSED_DURING_LOCK == 1 )); then
    # Opened since the check: the block runs again, so this run never asks Goalong to quit.
    echo "Goalong was opened during this installation and a locked block is active. Nothing was replaced; run make perso again: Goalong installs it itself." >&2
    exit 3
  fi
  QUIT_DONE=1
  QUIT_PIDS="$(for name in "$@"; do /usr/bin/pgrep -x "$name" 2>/dev/null || true; done | /usr/bin/tr '\n' ' ')"
  for name in "$@"; do /usr/bin/pkill -TERM -x "$name" >/dev/null 2>&1 || true; done
  while (( waited < limit )); do
    running=0
    for name in "$@"; do
      if /usr/bin/pgrep -x "$name" >/dev/null 2>&1; then running=1; fi
    done
    (( running == 0 )) && { drop_inherited_late_quit; return 0; }
    /bin/sleep 0.1
    waited=$((waited + 1))
  done
  # Never force-quit (bugs-mise-a-jour-02): a SIGTERM refused by a protection (a « Mot de passe » rule, or a locked
  # session that started during this wait) is a commitment, not a slow quit. Every installer, make local or classic,
  # waits for Goalong's own password prompt, then gives up without replacing anything.
  {
    # A protection the member can pass (a « Mot de passe » rule, even idle) makes Goalong ignore SIGTERM and show
    # its own « Quitter » prompt instead (Mathis, 2026-11-21): wait for that password, never force-quit.
    # Without a protection Goalong quits by itself; a window shows only for a « Mot de passe » protection. Builds before
    # the run-loop quit fix (2026-11-22) can also hang in their quit without any window: then only quitting by hand helps.
    echo "Goalong has not quit yet. If Goalong shows its blocking password to quit for this install, type it there (waiting up to $(( ${GOALONG_QUIT_PROMPT_WAIT_TENTHS:-1200} / 10 )) s)." >&2
    waited=0 limit="${GOALONG_QUIT_PROMPT_WAIT_TENTHS:-1200}"
    while (( waited < limit )); do
      running=0
      for name in "$@"; do
        if /usr/bin/pgrep -x "$name" >/dev/null 2>&1; then running=1; fi
      done
      (( running == 0 )) && { drop_inherited_late_quit; return 0; }
      /bin/sleep 0.1
      waited=$((waited + 1))
    done
    echo "Goalong is still running after SIGTERM and a wait; the installer never force-quits it. Nothing was replaced: Goalong is reopened if it quits later (password typed afterwards); run the installation again." >&2
    # This watcher now owns the pending quit (with any quit this run took over), and the cleanup must not
    # reopen Goalong while it still runs.
    # shellcheck disable=SC2086
    start_late_quit_watch $QUIT_PIDS $INHERITED_PIDS
    drop_inherited_late_quit; QUIT_DONE=0
    exit 1
  }
}

# make local only: the installed build in the folder the installer will really replace (any known
# app name there) must not be newer than the bundle about to be installed. Returns 1 to refuse.
refuse_local_try_downgrade() { # SOURCE_APP (after select_install_target)
  [[ "${GOALONG_LOCAL_TRY:-}" == 1 ]] || return 0
  local source_build installed_build name newest
  source_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$1/Contents/Info.plist" 2>/dev/null || true)"
  for name in "$APP_NAME" "$PREVIOUS_APP_NAME" "$LEGACY_APP_NAME"; do
    [[ -d "$TARGET_DIR/$name.app" && ! -L "$TARGET_DIR/$name.app" ]] || continue
    installed_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$TARGET_DIR/$name.app/Contents/Info.plist" 2>/dev/null || true)"
    [[ -n "$installed_build" && -n "$source_build" ]] || continue
    newest="$(printf '%s\n%s\n' "$installed_build" "$source_build" | /usr/bin/sort -t. -k1,1n -k2,2n -k3,3n | /usr/bin/tail -1)"
    if [[ "$newest" != "$source_build" ]]; then
      echo "Installed build $installed_build in $TARGET_DIR is newer than $source_build; run make local again." >&2
      return 1
    fi
  done
}

replace_staged_bundle() {
  local staged_app="$1"

  ORIGINAL_TARGET_PRESENT=0
  REPLACEMENT_ACTIVE=1
  if [[ -e "$TARGET_APP" || -L "$TARGET_APP" ]]; then
    ORIGINAL_TARGET_PRESENT=1
    if ! /bin/mv "$TARGET_APP" "$BACKUP_APP"; then
      REPLACEMENT_ACTIVE=0
      return 1
    fi
  fi

  if ! /bin/mv "$staged_app" "$TARGET_APP"; then
    rollback_replacement
    return 1
  fi
  if ! validate_app_bundle "$TARGET_APP"; then
    rollback_replacement
    return 1
  fi
}

finalize_replacement() {
  # The new app is in place and validated: from here the rollback must never put the old one back.
  REPLACEMENT_ACTIVE=0
  if [[ "$ORIGINAL_TARGET_PRESENT" -eq 1 ]]; then
    safe_remove_backup_bundle "$BACKUP_APP" \
      || echo "  ! The previous app copy could not be removed; the next installation cleans it up." >&2
  fi
  return 0
}

remove_verified_legacy_bundle() {
  local legacy_app="$1"

  [[ ! -e "$legacy_app" && ! -L "$legacy_app" ]] && return 0
  if [[ ! -d "$legacy_app" || -L "$legacy_app" ]] ||
     ! bundle_has_expected_identity "$legacy_app" ||
     ! verify_bundle_signature "$legacy_app" >/dev/null 2>&1; then
    echo "Refusing to remove an unexpected or invalid legacy app: $legacy_app" >&2
    return 1
  fi
  /bin/rm -rf -- "$legacy_app"
}

remove_verified_obsolete_local_bundle() {
  local app_path="$1"

  [[ ! -e "$app_path" && ! -L "$app_path" ]] && return 0
  [[ -d "$app_path" && ! -L "$app_path" ]] || return 0
  [[ "$(bundle_identifier_from_plist "$app_path" 2>/dev/null || true)" == "$OBSOLETE_LOCAL_BUNDLE_ID" ]] \
    || return 0
  [[ "$(bundle_identifier_from_signature "$app_path" 2>/dev/null || true)" == "$OBSOLETE_LOCAL_BUNDLE_ID" ]] \
    || return 0
  verify_bundle_signature "$app_path" >/dev/null 2>&1 || return 0
  /bin/rm -rf -- "$app_path"
}

post_install_cleanup() {
  local step_failed=0
  remove_verified_legacy_bundle "/Applications/$PREVIOUS_APP_NAME.app" || step_failed=1
  remove_verified_legacy_bundle "$HOME/Applications/$PREVIOUS_APP_NAME.app" || step_failed=1
  remove_verified_legacy_bundle "/Applications/$LEGACY_APP_NAME.app" || step_failed=1
  remove_verified_legacy_bundle "$HOME/Applications/$LEGACY_APP_NAME.app" || step_failed=1
  remove_verified_obsolete_local_bundle "/Applications/$OBSOLETE_LOCAL_APP_NAME.app" || step_failed=1
  remove_verified_obsolete_local_bundle "$HOME/Applications/$OBSOLETE_LOCAL_APP_NAME.app" || step_failed=1
  [[ "$step_failed" -eq 0 ]] || echo "  ! Some old app copies were not removed; Goalong itself is installed." >&2
  return 0
}

main() {
  local source_app
  local source_build_number
  local selected_target_directory
  local staged_app

  # make local (scripts/local_try.sh) hands over a bundle it built, signed and verified; the
  # replacement below still re-verifies it and keeps every identity and block check.
  local prebuilt_app="${LOCALHISTORY_PREBUILT_APP:-}"
  if [[ -n "$prebuilt_app" && "${GOALONG_LOCAL_TRY:-}" != 1 ]]; then
    echo "LOCALHISTORY_PREBUILT_APP is only accepted from make local." >&2
    exit 64
  fi
  if [[ -z "$prebuilt_app" && -n "${LOCALHISTORY_RUN_TESTS+x}" && "${LOCALHISTORY_RUN_TESTS}" != "1" ]]; then
    echo "Source installation requires the full test suite; LOCALHISTORY_RUN_TESTS must be 1." >&2
    exit 64
  fi
  prepare_installer_log
  trap cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  trap 'exit 129' HUP

  if ! /usr/bin/xcode-select -p >/dev/null 2>&1; then
    echo "Xcode Command Line Tools are needed only for source installation." >&2
    echo "Run: xcode-select --install" >&2
    exit 1
  fi

  run_step "Checking source installer safety" "$ROOT_DIR/scripts/test_install_from_source_safety.sh"
  run_step "Checking code-signing network policy" /bin/bash "$ROOT_DIR/scripts/test_codesign_policy.sh"
  run_step "Checking privacy boundaries" "$ROOT_DIR/scripts/audit_privacy_boundaries.sh"

  if [[ -n "$prebuilt_app" ]]; then
    source_app="$prebuilt_app"
  else
    BUILD_OUTPUT="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/localhistory-source-install.XXXXXX")"
    source_build_number="${LOCALHISTORY_BUILD_NUMBER:-$(/bin/date -u +%Y%m%d.%H%M%S)}"
    run_step "Testing and building the native app" env \
      LOCALHISTORY_VERSION="${LOCALHISTORY_VERSION:-0.6.0}" \
      LOCALHISTORY_BUILD_NUMBER="$source_build_number" \
      LOCALHISTORY_ARCHS="$(/usr/bin/uname -m)" \
      LOCALHISTORY_OUTPUT_DIR="$BUILD_OUTPUT" \
      LOCALHISTORY_RUN_TESTS=1 \
      "$ROOT_DIR/scripts/build_app.sh"
    source_app="$BUILD_OUTPUT/$APP_NAME.app"
  fi
  if [[ ! -d "$source_app" || -L "$source_app" ]]; then
    echo "The source build did not produce a regular app bundle at $source_app" >&2
    exit 1
  fi
  run_step "Verifying the source bundle" validate_app_bundle "$source_app"

  select_install_target
  refuse_local_try_downgrade "$source_app" || exit 1
  selected_target_directory="$TARGET_DIR"
  recover_interrupted_replacement
  preflight_existing_target
  run_step "Preserving macOS privacy identity" \
    verify_replacement_preserves_privacy_identity "$TARGET_APP" "$source_app"

  INSTALL_STAGE_ROOT="$(/usr/bin/mktemp -d "$TARGET_DIR/.goalong-history-source-stage.XXXXXX")"
  /bin/chmod 700 "$INSTALL_STAGE_ROOT"
  staged_app="$INSTALL_STAGE_ROOT/$APP_NAME.app"
  run_step "Staging the verified source bundle" /usr/bin/ditto "$source_app" "$staged_app"
  run_step "Verifying the staged bundle" validate_app_bundle "$staged_app"
  select_install_target
  if [[ "$TARGET_DIR" != "$selected_target_directory" ]]; then
    echo "The selected application location changed during installation; refusing replacement." >&2
    exit 1
  fi
  refuse_local_try_downgrade "$source_app" || exit 1
  recover_interrupted_replacement
  preflight_existing_target
  run_step "Rechecking macOS privacy identity" \
    verify_replacement_preserves_privacy_identity "$TARGET_APP" "$staged_app"
  # Preserve the native login item during an in-place update. Unregister only
  # obsolete bundles that are actually being removed, never the current target.
  unregister_login_item_if_possible "/Applications/$PREVIOUS_APP_NAME.app" "$PREVIOUS_APP_NAME"
  unregister_login_item_if_possible "$HOME/Applications/$PREVIOUS_APP_NAME.app" "$PREVIOUS_APP_NAME"
  unregister_login_item_if_possible "/Applications/$LEGACY_APP_NAME.app" "$LEGACY_APP_NAME"
  unregister_login_item_if_possible "$HOME/Applications/$LEGACY_APP_NAME.app" "$LEGACY_APP_NAME"

  refuse_install_during_severe_block
  /bin/launchctl bootout "gui/$UID" "$HOME/Library/LaunchAgents/$BUNDLE_ID.plist" >/dev/null 2>&1 || true
  /bin/rm -f -- "$HOME/Library/LaunchAgents/$BUNDLE_ID.plist"
  # F2: only now, right before the quit, so a password typed during the build is still reopened by its watcher.
  take_late_quit_obligation
  quit_running_goalong "$EXECUTABLE_NAME" "$PREVIOUS_APP_NAME" "$LEGACY_APP_NAME" "$OBSOLETE_LOCAL_APP_NAME"

  run_step "Installing with rollback protection" replace_staged_bundle "$staged_app"
  run_step "Validating the installed bundle" validate_app_bundle "$TARGET_APP"
  # The new app is installed: link and cleanup failures are warnings, never an exit (the app must reopen).
  run_step "Installing the goalong terminal command" install_goalong_cli_link "$TARGET_APP" \
    || echo "  ! The goalong terminal command was not installed; run scripts/install_cli_link.sh later." >&2
  complete_installation
  printf '\nInstalled from source at %s\n' "$TARGET_APP"
  if (( WAS_CLOSED == 1 )); then
    echo "Goalong était fermé : il n'a pas été ouvert. Le nouveau build (signature vérifiée) démarre quand tu ouvres Goalong ; son démarrage n'est pas encore prouvé."
  fi
}

# bugs-mise-a-jour-04: `open` returning 0 is not a start. A perso build (Info.plist GoalongPersoBuiltAt) writes
# PersoUpdate/health.json {pid, builtAt} once applicationDidFinishLaunching completed, never after a fatal start.
# The transaction: the health file is removed before the open, so only the app this run opened can prove itself
# (a live Goalong pid and the installed bundle's build time). Other builds write no health: `open` stays the proof.
INSTALL_HEALTH_FILE_REL="Library/Application Support/LocalHistory/PersoUpdate/health.json"
installed_built_at() {
  /usr/bin/plutil -extract GoalongPersoBuiltAt raw -o - "$TARGET_APP/Contents/Info.plist" 2>/dev/null || true
}

# Argument: the bundle build time. 0: the new app proved its start. 1: no Goalong process is left (it died, or never started).
# 2: a Goalong still runs without health at the deadline (same 45 s as the perso relauncher).
await_install_health() {
  local built_at="$1" health="$HOME/$INSTALL_HEALTH_FILE_REL" waited=0 limit="${GOALONG_INSTALL_HEALTH_TENTHS:-450}"
  local seen=0 pids pid built
  while (( waited < limit )); do
    pids="$(/usr/bin/pgrep -x "$EXECUTABLE_NAME" 2>/dev/null || true)"
    pid="$(/usr/bin/plutil -extract pid raw -o - "$health" 2>/dev/null || true)"
    built="$(/usr/bin/plutil -extract builtAt raw -o - "$health" 2>/dev/null || true)"
    if [[ -n "$pid" && "$built" == "$built_at" ]] && grep -Fx -- "$pid" <<<"$pids" >/dev/null; then return 0; fi
    if [[ -n "$pids" ]]; then seen=1
    # Gone after it was seen, or never seen within 10 s of an accepted open: it did not start.
    elif (( seen == 1 || waited >= 100 )); then return 1; fi
    /bin/sleep 0.1
    waited=$((waited + 1))
  done
  return 2
}

# The new app gave no proof: ask it to quit like the old one (SIGTERM, never SIGKILL: a protection may refuse it).
# 0 when no Goalong is left, so the old app can be put back without a live candidate on top of it.
stop_unhealthy_install() {
  local waited=0 limit="${GOALONG_QUIT_WAIT_TENTHS:-80}"
  /usr/bin/pkill -TERM -x "$EXECUTABLE_NAME" >/dev/null 2>&1 || true
  while (( waited < limit )); do
    /usr/bin/pgrep -x "$EXECUTABLE_NAME" >/dev/null 2>&1 || return 0
    /bin/sleep 0.1
    waited=$((waited + 1))
  done
  return 1
}

# The new app is in place: open it before the old copy is dropped. If it cannot be opened, exit 1: the cleanup
# puts the old app back and opens it (L1L2-05). A perso build must also prove its start (bugs-mise-a-jour-04):
# until then the backup and the duty to reopen stay; without proof the old app comes back, unless the new one
# refuses to quit (then it keeps running and the backup is kept for the next installation).
# F6: a signal during the open is deferred until the replacement is final, so the cleanup never puts the old
# bundle back under the new app that is already running.
complete_installation() {
  DEFERRED_SIGNAL=""
  trap 'DEFERRED_SIGNAL=130' INT
  trap 'DEFERRED_SIGNAL=143' TERM
  trap 'DEFERRED_SIGNAL=129' HUP
  local built_at health_status=0
  if (( WAS_CLOSED == 1 )); then
    # T-060: Goalong was closed: install only. The signature was verified above; no start to prove now.
    finalize_replacement
    trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP
    [[ -z "$DEFERRED_SIGNAL" ]] || exit "$DEFERRED_SIGNAL"
    post_install_cleanup
    return 0
  fi
  built_at="$(installed_built_at)"
  [[ -z "$built_at" ]] || /bin/rm -f -- "$HOME/$INSTALL_HEALTH_FILE_REL"
  if ! relaunch_installed_app; then
    trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP
    echo "The new Goalong could not be opened; the previous version is put back." >&2
    exit 1
  fi
  if [[ -n "$built_at" ]]; then
    await_install_health "$built_at" || health_status=$?
    if (( health_status == 2 )) && ! stop_unhealthy_install; then
      # Never forced: the new app stays, the old copy is kept beside it (the next installation removes it).
      REPLACEMENT_ACTIVE=0
      trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP
      echo "The new Goalong did not confirm its start and did not quit; it keeps running. The previous copy stays at $BACKUP_APP." >&2
      exit 1
    fi
    if (( health_status != 0 )); then
      QUIT_DONE=1
      trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP
      echo "The new Goalong did not confirm its start; the previous version is put back." >&2
      exit 1
    fi
  fi
  finalize_replacement
  trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP
  [[ -z "$DEFERRED_SIGNAL" ]] || exit "$DEFERRED_SIGNAL"
  post_install_cleanup
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
