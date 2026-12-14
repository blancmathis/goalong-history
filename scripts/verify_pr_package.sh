#!/bin/bash
# Check only the disposable PR package. Publication always uses verify_release_identity.sh.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="${LOCALHISTORY_OUTPUT_DIR:-$ROOT/dist}"
BASE=Goalong-History-macOS-universal
WORK="$(mktemp -d "${TMPDIR:-/tmp}/goalong-pr-package.XXXXXX")"
trap 'rm -rf -- "$WORK"' EXIT

(
  cd "$DIST"
  shasum -a 256 -c "$BASE.zip.sha256" "$BASE.dmg.sha256"
  hdiutil verify "$BASE.dmg"
  ditto -x -k "$BASE.zip" "$WORK"
)

APP="$WORK/Goalong History.app"
INFO="$APP/Contents/Info.plist"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$INFO")" = ai.goalong.localhistory
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INFO")" = "${LOCALHISTORY_VERSION:?}"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$INFO")" = "${LOCALHISTORY_BUILD_NUMBER:?}"

bash "$ROOT/scripts/verify_universal_archs.sh" "$APP"
codesign --verify --all-architectures --deep --strict --verbose=2 "$APP"
for arch in arm64 x86_64; do
  details="$(codesign -d --arch "$arch" --verbose=4 "$APP" 2>&1)"
  grep -Fxq 'Signature=adhoc' <<<"$details"
done

LOCALHISTORY_APP_PATH="$APP" LOCALHISTORY_REQUIRE_SPARKLE_CONFIGURED=1 \
  LOCALHISTORY_REQUIRE_LOCALIZED_NAME=1 "$ROOT/scripts/verify_local_bundle.sh"
python3 "$ROOT/scripts/verify_security_capabilities.py" --manifest "$DIST/security-capabilities.json" \
  --app "$APP" --edition unified
echo "Verified universal PR package (arm64 and x86_64)."
