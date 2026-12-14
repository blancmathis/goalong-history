#!/bin/bash
# Explicit owner action. Signs one tested CI archive locally; never exports signing keys.
set -euo pipefail
# Use the large-asset transport that completed the verified release handoff.
# This changes only the ephemeral Go HTTP transport, never TLS authentication.
export GODEBUG=http2client=0
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
RUN_ID=""
PUBLISH=0
CONFIRM_MAIN=""
LOCAL_DIST=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --run-id) RUN_ID="${2:-}"; shift 2 ;;
    --publish) PUBLISH=1; shift ;;
    --confirm-main) CONFIRM_MAIN="${2:-}"; shift 2 ;;
    --dist) LOCAL_DIST="${2:-}"; shift 2 ;;
    *) echo 'Usage: scripts/publish_local_release.sh (--run-id RUN_ID | --dist DIST) [--publish [--confirm-main SHA]]' >&2; exit 64 ;;
  esac
done
[[ -n "$LOCAL_DIST" || "$RUN_ID" =~ ^[0-9]+$ ]] || { echo 'An exact CI run ID or locally built distribution is required.' >&2; exit 64; }
[[ -z "$LOCAL_DIST" || -z "$RUN_ID" ]] || { echo 'Select only one signing input.' >&2; exit 64; }
[[ "$(uname -s)" == Darwin ]] || { echo 'Local signing requires the owner’s Mac.' >&2; exit 1; }
REPO=blancmathis/goalong-history
REVISION="$(git rev-parse HEAD)"
# Older launch agents pass --dist --publish without an owner-approved commit.
if [[ "$PUBLISH" == 1 && -n "$LOCAL_DIST" && "$CONFIRM_MAIN" != "$REVISION" ]]; then
  echo 'Publishing a local distribution requires --confirm-main with the exact main commit.' >&2
  exit 64
fi
git diff --quiet && git diff --cached --quiet || { echo 'Commit tracked changes before publishing.' >&2; exit 1; }
REMOTE="$(git ls-remote origin refs/heads/main | cut -f1)"
[[ "$REMOTE" == "$REVISION" ]] || { echo 'Only the exact current origin/main revision can be published.' >&2; exit 1; }
WORK="$(mktemp -d /tmp/goalong-local-publish.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
umask 077
if [[ -n "$LOCAL_DIST" ]]; then
  # This path is already signed by the pinned local identity. Hosted CI must
  # independently re-read the three same-tree gates before reusing their tests.
  python3 scripts/local_deploy_policy.py "$REVISION" "$WORK/source-gates.json"
  OUT="$LOCAL_DIST"
  APP="$OUT/Goalong History.app"
  INFO="$APP/Contents/Info.plist"
  test "$(/usr/libexec/PlistBuddy -c 'Print :GoalongSourceRevision' "$INFO")" = "$(git rev-parse "$REVISION^{tree}")"
  bash scripts/verify_release_identity.sh "$APP"
  LOCALHISTORY_APP_PATH="$APP" LOCALHISTORY_REQUIRE_SPARKLE_CONFIGURED=1 bash scripts/verify_local_bundle.sh
  for executable in 'Goalong History' goalong goalong-relauncher goalong-blocking-guard; do
    lipo "$APP/Contents/MacOS/$executable" -verify_arch arm64 x86_64
  done
  lipo "$APP/Contents/Helpers/Goalong Menu Bar.app/Contents/MacOS/goalong-menubar-helper" -verify_arch arm64 x86_64
else
gh run view "$RUN_ID" --repo "$REPO" --json conclusion,headSha,headBranch,workflowName > "$WORK/run.json"
python3 - "$WORK/run.json" "$REVISION" <<'PY'
import json,sys
sys.path.insert(0, 'scripts')
from release_publication_policy import validate_staging_run
validate_staging_run(json.load(open(sys.argv[1])), sys.argv[2])
PY
gh run download "$RUN_ID" --repo "$REPO" --name "Goalong-Unsigned-Universal-$REVISION" --dir "$WORK/input"
python3 - "$WORK/input" <<'PY'
import hashlib,sys
from pathlib import Path
sys.path.insert(0,'scripts')
from prepare_presigned_release import validate_archive
p=Path(sys.argv[1]);z=p/'Goalong-History-macOS-universal.zip'
expected=(p/'staging-sha256.txt').read_text().split()[0]
assert len(expected)==64 and hashlib.sha256(z.read_bytes()).hexdigest()==expected, 'CI archive checksum mismatch'
validate_archive(z)
PY
[[ ! -L "$ROOT/dist" ]] || { echo 'Refusing symlinked output directory.' >&2; exit 1; }
mkdir -p "$ROOT/dist"
OUT="$(mktemp -d "$ROOT/dist/local-signed.XXXXXX")"
ditto -x -k "$WORK/input/Goalong-History-macOS-universal.zip" "$OUT"
APP="$OUT/Goalong History.app"
INFO="$APP/Contents/Info.plist"
python3 - "$INFO" "$(git rev-parse "$REVISION^{tree}")" <<'PY'
import plistlib,sys
sys.path.insert(0,'scripts')
from update_policy import validate_info
p=plistlib.load(open(sys.argv[1],'rb'))
assert p['GoalongSourceRevision']==sys.argv[2], 'Embedded source tree mismatch'
assert p['CFBundleIdentifier']=='ai.goalong.localhistory'
validate_info(p,require_configured=True)
PY
lipo "$APP/Contents/MacOS/Goalong History" -verify_arch arm64 x86_64
codesign --verify --deep --strict "$APP"
IDENTITY="$(python3 -c 'import json;print(json.load(open("Distribution/release-signing.json"))["certificateSHA1"])')"
source "$ROOT/scripts/source_codesign_identity.sh"
localhistory_verify_source_codesign_identity "$IDENTITY"
SIGN=(--force --timestamp=none --options runtime --sign "$IDENTITY")
FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
codesign "${SIGN[@]}" --identifier ai.goalong.localhistory.codex-runtime "$APP/Contents/Helpers/codex"
codesign "${SIGN[@]}" "$FRAMEWORK/Versions/B/Autoupdate"
codesign "${SIGN[@]}" "$FRAMEWORK/Versions/B/Updater.app"
codesign "${SIGN[@]}" "$FRAMEWORK"
codesign "${SIGN[@]}" --identifier ai.goalong.localhistory "$APP/Contents/MacOS/goalong"
codesign "${SIGN[@]}" --identifier ai.goalong.localhistory.relauncher "$APP/Contents/MacOS/goalong-relauncher"
codesign "${SIGN[@]}" --identifier ai.goalong.localhistory.blocking-guard "$APP/Contents/MacOS/goalong-blocking-guard"
codesign "${SIGN[@]}" --identifier ai.goalong.localhistory.menubar "$APP/Contents/Helpers/Goalong Menu Bar.app"
# Only the app bundle carries entitlements (as in build_app_core.sh); nested code gets none.
codesign "${SIGN[@]}" --identifier ai.goalong.localhistory --entitlements "$ROOT/Distribution/GoalongHistory.entitlements" "$APP"
bash scripts/verify_release_identity.sh "$APP"
LOCALHISTORY_APP_PATH="$APP" LOCALHISTORY_REQUIRE_SPARKLE_CONFIGURED=1 bash scripts/verify_local_bundle.sh
fi
ZIP="$OUT/Goalong-History-macOS-universal.zip"
ditto -c -k --keepParent --norsrc "$APP" "$ZIP"
SHA256="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INFO")"
STAGE="presigned-${REVISION:0:12}-$VERSION"
echo "SIGNED_DIST=$OUT"
if [[ "$PUBLISH" != 1 ]]; then
  echo 'Verified local signature ready. Nothing published; --publish authorizes the release handoff.'
  exit 0
fi
[[ "$(git ls-remote origin refs/heads/main | cut -f1)" == "$REVISION" ]] || { echo 'Main changed while signing; refusing stale publication.' >&2; exit 1; }
# No clobber: the staging checksum is bound explicitly to the publication request.
gh release create "$STAGE" --repo "$REPO" --target "$REVISION" --draft --prerelease --latest=false \
  --title "Local signing input for Goalong $VERSION" \
  --notes "Locally signed input for $REVISION. Awaiting independent CI checks and Ed25519 release signatures. No private signing key was exported." "$ZIP"
GATES=false
[[ -z "$LOCAL_DIST" ]] || GATES=true
gh workflow run continuous-release.yml --repo "$REPO" --ref main -f publish=true -f "expected_sha=$REVISION" \
  -f "signed_stage=$STAGE" -f "signed_sha256=$SHA256" -f "local_gates=$GATES"
echo "SIGNED_STAGE=$STAGE"
echo "Publication requested for $REVISION; wait for CI and verify the public feed before claiming delivery."
echo "CI verifies the final published feed and repackaged archive with the committed public key."
echo "The local ZIP is a signing input; it is not a byte-for-byte reference for CI packaging."
