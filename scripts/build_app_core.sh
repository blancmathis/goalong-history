#!/bin/bash
set -euo pipefail

BUILD_EDITION="unified"
APP_NAME="${LOCALHISTORY_APP_NAME:-Goalong History}"
EXECUTABLE_NAME="${LOCALHISTORY_EXECUTABLE_NAME:-Goalong History}"
BUNDLE_ID="${LOCALHISTORY_BUNDLE_ID:-ai.goalong.localhistory}"
PRODUCT_NAME="LocalHistory"
CLI_PRODUCT_NAME="goalong"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export LOCALHISTORY_APP_ENTITLEMENTS="${LOCALHISTORY_APP_ENTITLEMENTS:-$ROOT_DIR/Distribution/GoalongHistory.entitlements}"
CODESIGN_POLICY="$ROOT_DIR/scripts/codesign_policy.sh"
if [[ ! -f "$CODESIGN_POLICY" ]]; then
  echo "Code-signing policy is missing: $CODESIGN_POLICY" >&2
  exit 1
fi
# shellcheck source=codesign_policy.sh
source "$CODESIGN_POLICY"
# shellcheck source=build_number_policy.sh
source "$ROOT_DIR/scripts/build_number_policy.sh"
VERSION="${LOCALHISTORY_VERSION:-0.6.0}"
BUILD_NUMBER="${LOCALHISTORY_BUILD_NUMBER:-1}"
# The git TREE, not the commit: a PR candidate and its merge commit share it.
# The exact main commit is bound by the publisher attestation instead.
SOURCE_REVISION="$(git -C "$ROOT_DIR" rev-parse 'HEAD^{tree}' 2>/dev/null || printf unknown)"
ARCHS="${LOCALHISTORY_ARCHS:-$(uname -m)}"
OUTPUT_DIR="${LOCALHISTORY_OUTPUT_DIR:-$ROOT_DIR/dist}"
SIGN_IDENTITY="${LOCALHISTORY_CODESIGN_IDENTITY:--}"
RUN_TESTS="${LOCALHISTORY_RUN_TESTS:-1}"
BUILD_JOBS="${LOCALHISTORY_BUILD_JOBS:-2}"
SCRATCH_ROOT="${LOCALHISTORY_SCRATCH_ROOT:-}"
BUILD_CONFIGURATION="${LOCALHISTORY_BUILD_CONFIGURATION:-release}"
DEVELOPMENT_BUILD="${LOCALHISTORY_DEVELOPMENT_BUILD:-0}"

case "$BUILD_CONFIGURATION" in
  debug|release) ;;
  *) echo "LOCALHISTORY_BUILD_CONFIGURATION must be debug or release." >&2; exit 1 ;;
esac
case "$DEVELOPMENT_BUILD" in
  0) ;;
  1)
    # LOCALHISTORY_DEV_FAST=1 (make dev FAST=1): the optimized code make perso just compiled, in a dev bundle.
    if [[ ( "$BUILD_CONFIGURATION" != debug && "${LOCALHISTORY_DEV_FAST:-0}" != 1 ) || "${LOCALHISTORY_DISABLE_UPDATES:-0}" != 1 ]]; then
      echo "Development bundles require debug configuration (or LOCALHISTORY_DEV_FAST=1) and disabled updates." >&2
      exit 1
    fi
    ;;
  *) echo "LOCALHISTORY_DEVELOPMENT_BUILD must be 0 or 1." >&2; exit 1 ;;
esac
# After the guard above: make dev reuses the installed release's number (display only).
localhistory_validate_build_number "$BUILD_NUMBER" "$DEVELOPMENT_BUILD"
# The make dev channel (Goalong Dev: data mode, source, DEV icon) exists only in development
# bundles; releases carry no key.
DEV_DATA_MODE="${LOCALHISTORY_DEV_DATA_MODE:-}"
DEV_ICON_SOURCE="${LOCALHISTORY_DEV_ICON_SOURCE:-}"
DEV_SERVER="${LOCALHISTORY_DEV_SERVER:-}"
DEV_SOURCE_BRANCH="${LOCALHISTORY_DEV_SOURCE_BRANCH:-}"
DEV_SOURCE_COMMIT="${LOCALHISTORY_DEV_SOURCE_COMMIT:-}"
# One exact SwiftPM scratch path (make dev reuses the worktree's .build); single architecture only.
SCRATCH_PATH="${LOCALHISTORY_SCRATCH_PATH:-}"
if [[ "$DEVELOPMENT_BUILD" == 1 ]]; then
  case "$DEV_DATA_MODE" in
    clone|keep|fresh|none) ;;  # none: make dev NO_LAUNCH=1 prepared no data
    *) echo "Development bundles require LOCALHISTORY_DEV_DATA_MODE=clone, keep, fresh or none." >&2; exit 1 ;;
  esac
  case "$DEV_SERVER" in
    ''|off|on) ;;
    *) echo "LOCALHISTORY_DEV_SERVER must be on or off." >&2; exit 1 ;;
  esac
elif [[ -n "$DEV_DATA_MODE$DEV_ICON_SOURCE$DEV_SERVER$DEV_SOURCE_BRANCH$DEV_SOURCE_COMMIT$SCRATCH_PATH" ]]; then
  echo "LOCALHISTORY_DEV_* and LOCALHISTORY_SCRATCH_PATH are reserved for development bundles." >&2
  exit 1
fi

# make perso (owner's daily build, scripts/local_try.sh): records the exact source commit so the app
# installs only a release that contains it, and compiles the perso-only GitHub check (GOALONG_PERSO).
# Only beside a make local try base, release configuration, never in CI; releases carry no perso key.
PERSO_SOURCE_COMMIT="${LOCALHISTORY_PERSO_SOURCE_COMMIT:-}"
PERSO_SOURCE_BRANCH="${LOCALHISTORY_PERSO_SOURCE_BRANCH:-}"
PERSO_SWIFT_FLAGS=()
if [[ -n "$PERSO_SOURCE_COMMIT$PERSO_SOURCE_BRANCH" ]]; then
  if ! localhistory_validate_perso_source "$PERSO_SOURCE_COMMIT" || [[ "$DEVELOPMENT_BUILD" != 0 || "$BUILD_CONFIGURATION" != release ]]; then
    echo "LOCALHISTORY_PERSO_* is reserved for make perso (release configuration, a make local try base, outside CI)." >&2
    exit 1
  fi
fi
if [[ -n "$PERSO_SOURCE_COMMIT$PERSO_SOURCE_BRANCH" || ( "$DEVELOPMENT_BUILD" == 1 && "$BUILD_CONFIGURATION" == release ) ]]; then
  # A dev bundle takes the same flags to reuse the same objects. Its own bundle id keeps the perso self-update off
  # (PersoSelfUpdate.begin), and its updates are disabled.
  # Incremental -O build in the perso scratch (.build/goalong-local/scratch, same flags every run): SwiftPM
  # adds -incremental only in debug and drops a bare -Xswiftc -incremental, so a one-line change recompiled
  # all of LocalHistoryApp (287 files, 45-120 s). The response file reaches swiftc: 1 file, ~7 s. Same -O,
  # same toolchain and rpaths. Releases and CI keep whole-module optimization.
  # No debug info: ld and dsymutil then stay small and fast (dsymutil alone took 0.6 GB); atos still names functions.
  PERSO_SWIFT_FLAGS=(-Xswiftc -DGOALONG_PERSO --build-system native -debug-info-format none -Xswiftc -no-whole-module-optimization
    -Xswiftc "@$ROOT_DIR/scripts/perso_swiftc_incremental.rsp")
fi

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "build_app.sh must run on macOS." >&2
  exit 1
fi

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Xcode Command Line Tools are required to build Goalong History." >&2
  exit 1
fi

for tool in xcrun plutil codesign ditto lipo sips iconutil otool; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "Required build tool not found: $tool" >&2
    exit 1
  fi
done

mkdir -p "$OUTPUT_DIR"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/localhistory-build.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT

# A CLI launched outside the app bundle still needs a stable bundle identity so macOS TCC
# can evaluate it against the same certificate-backed designated requirement as the app.
# Without an embedded Info.plist, codesign supplies an identifier but TCC treats the Mach-O
# as an unrelated command-line tool and Goalong's Full Disk Access decision does not apply.
CLI_INFO_PLIST="$WORK_DIR/goalong-Info.plist"
cat > "$CLI_INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>$CLI_PRODUCT_NAME</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$CLI_PRODUCT_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
</dict>
</plist>
PLIST
/usr/bin/plutil -lint "$CLI_INFO_PLIST" >/dev/null
if [[ -n "$SCRATCH_ROOT" ]]; then
  # The linker command must change when embedded metadata changes. Overwriting
  # one plist path does not reliably invalidate SwiftPM's warm link cache.
  mkdir -p "$SCRATCH_ROOT/metadata"
  PLIST_HASH="$(shasum -a 256 "$CLI_INFO_PLIST" | cut -d' ' -f1)"
  IMMUTABLE_PLIST="$SCRATCH_ROOT/metadata/$PLIST_HASH.plist"
  if [[ -f "$IMMUTABLE_PLIST" ]]; then
    cmp "$CLI_INFO_PLIST" "$IMMUTABLE_PLIST"
  else
    cp "$CLI_INFO_PLIST" "$IMMUTABLE_PLIST"
    chmod 444 "$IMMUTABLE_PLIST"
  fi
  CLI_INFO_PLIST="$IMMUTABLE_PLIST"
fi
export LOCALHISTORY_CLI_INFO_PLIST="$CLI_INFO_PLIST"

if [[ "$RUN_TESTS" == "1" ]]; then
  echo "Testing Goalong History…"
  (cd "$ROOT_DIR" && xcrun swift test)
  /usr/bin/python3 "$ROOT_DIR/scripts/test_site_submission_policy.py"
fi

scratch_for_arch() {
  if [[ -n "$SCRATCH_PATH" ]]; then echo "$SCRATCH_PATH"; else echo "${SCRATCH_ROOT:-$WORK_DIR}/build-$1"; fi
}
if [[ -n "$SCRATCH_PATH" && "$ARCHS" == *" "* ]]; then
  echo "LOCALHISTORY_SCRATCH_PATH supports a single architecture." >&2
  exit 1
fi

build_arch() {
  local arch="$1"
  local started="$(date +%s)"
  local scratch
  scratch="$(scratch_for_arch "$arch")"
  local logs="${SCRATCH_ROOT:-$WORK_DIR}/logs"
  mkdir -p "$logs"
  local log="$logs/build-$arch.log"
  local cli_log="$logs/build-$arch-cli.log"
  local command=(xcrun swift build -c "$BUILD_CONFIGURATION" -j "$BUILD_JOBS" --product "$PRODUCT_NAME" --arch "$arch" --scratch-path "$scratch" ${PERSO_SWIFT_FLAGS[@]+"${PERSO_SWIFT_FLAGS[@]}"})

  echo "Building ${arch}…"
  set +e
  (cd "$ROOT_DIR" && "${command[@]}") >"$log" 2>&1
  local status=$?
  set -e

  if [[ $status -ne 0 ]]; then
    cat "$log" >&2
    return "$status"
  fi

  local bin_command=(xcrun swift build -c "$BUILD_CONFIGURATION" -j "$BUILD_JOBS" --product "$PRODUCT_NAME" --arch "$arch" --scratch-path "$scratch" ${PERSO_SWIFT_FLAGS[@]+"${PERSO_SWIFT_FLAGS[@]}"} --show-bin-path)
  local bin_dir
  bin_dir="$(cd "$ROOT_DIR" && "${bin_command[@]}")"
  local binary="$bin_dir/$PRODUCT_NAME"
  if [[ ! -x "$binary" ]]; then
    echo "Build completed but $binary was not found." >&2
    return 1
  fi
  cp "$binary" "$WORK_DIR/$PRODUCT_NAME-$arch"

  local cli_command=(xcrun swift build -c "$BUILD_CONFIGURATION" -j "$BUILD_JOBS" --product "$CLI_PRODUCT_NAME" --arch "$arch" --scratch-path "$scratch" ${PERSO_SWIFT_FLAGS[@]+"${PERSO_SWIFT_FLAGS[@]}"})
  if ! (cd "$ROOT_DIR" && "${cli_command[@]}") >"$cli_log" 2>&1; then
    cat "$cli_log" >&2
    return 1
  fi
  local cli_binary="$bin_dir/$CLI_PRODUCT_NAME"
  if [[ ! -x "$cli_binary" ]]; then
    echo "Build completed but $cli_binary was not found." >&2
    return 1
  fi
  cp "$cli_binary" "$WORK_DIR/$CLI_PRODUCT_NAME-$arch"
  local helper_command=(xcrun swift build -c "$BUILD_CONFIGURATION" -j "$BUILD_JOBS" --product goalong-relauncher --arch "$arch" --scratch-path "$scratch" ${PERSO_SWIFT_FLAGS[@]+"${PERSO_SWIFT_FLAGS[@]}"})
  (cd "$ROOT_DIR" && "${helper_command[@]}") >>"$cli_log" 2>&1 || { cat "$cli_log" >&2; return 1; }
  cp "$bin_dir/goalong-relauncher" "$WORK_DIR/goalong-relauncher-$arch"
  local guard_command=(xcrun swift build -c "$BUILD_CONFIGURATION" -j "$BUILD_JOBS" --product goalong-blocking-guard --arch "$arch" --scratch-path "$scratch" ${PERSO_SWIFT_FLAGS[@]+"${PERSO_SWIFT_FLAGS[@]}"})
  (cd "$ROOT_DIR" && "${guard_command[@]}") >>"$cli_log" 2>&1 || { cat "$cli_log" >&2; return 1; }
  cp "$bin_dir/goalong-blocking-guard" "$WORK_DIR/goalong-blocking-guard-$arch"
  local menubar_command=(xcrun swift build -c "$BUILD_CONFIGURATION" -j "$BUILD_JOBS" --product goalong-menubar-helper --arch "$arch" --scratch-path "$scratch" ${PERSO_SWIFT_FLAGS[@]+"${PERSO_SWIFT_FLAGS[@]}"})
  (cd "$ROOT_DIR" && "${menubar_command[@]}") >>"$cli_log" 2>&1 || { cat "$cli_log" >&2; return 1; }
  cp "$bin_dir/goalong-menubar-helper" "$WORK_DIR/goalong-menubar-helper-$arch"
  python3 - "$OUTPUT_DIR/build-$arch-timing.json" "$started" "$arch" <<'PY'
import json,sys,time
from pathlib import Path
Path(sys.argv[1]).write_text(json.dumps({'stage':'build-'+sys.argv[3], 'seconds':round(time.time()-int(sys.argv[2]),3)})+'\n')
PY
}

build_all_archs() {
  local arch
  if [[ "${LOCALHISTORY_PARALLEL_ARCHS:-0}" == 1 ]]; then
    local pids=() status=0 pid
    for arch in $ARCHS; do (build_arch "$arch") & pids+=("$!"); done
    # Inspect every exit status before proceeding to lipo or signing.
    for pid in "${pids[@]}"; do wait "$pid" || status=1; done
    return "$status"
  else
    for arch in $ARCHS; do build_arch "$arch" || return $?; done
  fi
}

build_all_archs

APP_DIR="$WORK_DIR/$APP_NAME.app"
CONTENTS="$APP_DIR/Contents"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"

BINARY_COUNT=0
for arch in $ARCHS; do
  BINARY_COUNT=$((BINARY_COUNT + 1))
done

if [[ $BINARY_COUNT -gt 1 ]]; then
  BINARIES=()
  CLI_BINARIES=()
  for arch in $ARCHS; do
    BINARIES+=("$WORK_DIR/$PRODUCT_NAME-$arch")
    CLI_BINARIES+=("$WORK_DIR/$CLI_PRODUCT_NAME-$arch")
  done
  lipo -create "${BINARIES[@]}" -output "$CONTENTS/MacOS/$EXECUTABLE_NAME"
  lipo -create "${CLI_BINARIES[@]}" -output "$CONTENTS/MacOS/$CLI_PRODUCT_NAME"
else
  first_arch="${ARCHS%% *}"
  cp "$WORK_DIR/$PRODUCT_NAME-$first_arch" "$CONTENTS/MacOS/$EXECUTABLE_NAME"
  cp "$WORK_DIR/$CLI_PRODUCT_NAME-$first_arch" "$CONTENTS/MacOS/$CLI_PRODUCT_NAME"
fi
HELPER_BINARIES=()
for arch in $ARCHS; do HELPER_BINARIES+=("$WORK_DIR/goalong-relauncher-$arch"); done
lipo -create "${HELPER_BINARIES[@]}" -output "$CONTENTS/MacOS/goalong-relauncher"
chmod 755 "$CONTENTS/MacOS/goalong-relauncher"
GUARD_BINARIES=()
for arch in $ARCHS; do GUARD_BINARIES+=("$WORK_DIR/goalong-blocking-guard-$arch"); done
lipo -create "${GUARD_BINARIES[@]}" -output "$CONTENTS/MacOS/goalong-blocking-guard"
chmod 755 "$CONTENTS/MacOS/goalong-blocking-guard"
# T-048 C4: the menu bar icon under its own bundle id ($BUNDLE_ID.menubar), opened by the app only
# while Control Centre keeps the app's own item parked. A real nested app: Control Centre keys by bundle id.
MENUBAR_HELPER_APP="$CONTENTS/Helpers/Goalong Menu Bar.app"
mkdir -p "$MENUBAR_HELPER_APP/Contents/MacOS"
MENUBAR_BINARIES=()
for arch in $ARCHS; do MENUBAR_BINARIES+=("$WORK_DIR/goalong-menubar-helper-$arch"); done
lipo -create "${MENUBAR_BINARIES[@]}" -output "$MENUBAR_HELPER_APP/Contents/MacOS/goalong-menubar-helper"
chmod 755 "$MENUBAR_HELPER_APP/Contents/MacOS/goalong-menubar-helper"
cat > "$MENUBAR_HELPER_APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>fr</string>
    <key>CFBundleExecutable</key>
    <string>goalong-menubar-helper</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID.menubar</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Goalong Menu Bar</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST
plutil -lint "$MENUBAR_HELPER_APP/Contents/Info.plist" >/dev/null
chmod 755 "$CONTENTS/MacOS/$EXECUTABLE_NAME"
chmod 755 "$CONTENTS/MacOS/$CLI_PRODUCT_NAME"

# Embed the exact SwiftPM artifact. No replacement framework or unpinned download is used.
SPARKLE_FRAMEWORK="$(find "$(scratch_for_arch "${ARCHS%% *}")/artifacts" -type d -name Sparkle.framework -path '*/artifacts/sparkle/Sparkle/*' -print -quit)"
if [[ -z "$SPARKLE_FRAMEWORK" ]]; then
  echo "The pinned Sparkle.framework artifact is missing." >&2
  exit 1
fi
/usr/bin/ditto "$SPARKLE_FRAMEWORK" "$CONTENTS/Frameworks/Sparkle.framework"
# This app is not sandboxed. Sparkle's optional XPC downloader/installer are unnecessary;
# omit them rather than adding Mach-service exceptions or network entitlements.
rm -rf "$CONTENTS/Frameworks/Sparkle.framework/Versions/B/XPCServices"
rm -f "$CONTENTS/Frameworks/Sparkle.framework/XPCServices"
# grep -q exits on the first match; otool then dies of SIGPIPE and pipefail fails the check at random.
if ! /usr/bin/otool -L "$CONTENTS/MacOS/$EXECUTABLE_NAME" | /usr/bin/grep -F '@rpath/Sparkle.framework' >/dev/null; then
  echo "The app did not link the real Sparkle updater." >&2
  exit 1
fi

ICON_SOURCE="${DEV_ICON_SOURCE:-$ROOT_DIR/Distribution/AppIcon.png}"
if [[ ! -f "$ICON_SOURCE" && -f "$ROOT_DIR/scripts/generate_distribution_assets.swift" ]]; then
  GENERATED_ASSETS="$WORK_DIR/generated-assets"
  mkdir -p "$GENERATED_ASSETS"
  xcrun swift "$ROOT_DIR/scripts/generate_distribution_assets.swift" "$GENERATED_ASSETS" >/dev/null
  ICON_SOURCE="$GENERATED_ASSETS/AppIcon.png"
fi
if [[ -f "$ICON_SOURCE" ]]; then
  ICONSET="$WORK_DIR/LocalHistory.iconset"
  mkdir -p "$ICONSET"
  sips -z 16 16 "$ICON_SOURCE" --out "$ICONSET/icon_16x16.png" >/dev/null
  sips -z 32 32 "$ICON_SOURCE" --out "$ICONSET/icon_16x16@2x.png" >/dev/null
  sips -z 32 32 "$ICON_SOURCE" --out "$ICONSET/icon_32x32.png" >/dev/null
  sips -z 64 64 "$ICON_SOURCE" --out "$ICONSET/icon_32x32@2x.png" >/dev/null
  sips -z 128 128 "$ICON_SOURCE" --out "$ICONSET/icon_128x128.png" >/dev/null
  sips -z 256 256 "$ICON_SOURCE" --out "$ICONSET/icon_128x128@2x.png" >/dev/null
  sips -z 256 256 "$ICON_SOURCE" --out "$ICONSET/icon_256x256.png" >/dev/null
  sips -z 512 512 "$ICON_SOURCE" --out "$ICONSET/icon_256x256@2x.png" >/dev/null
  sips -z 512 512 "$ICON_SOURCE" --out "$ICONSET/icon_512x512.png" >/dev/null
  sips -z 1024 1024 "$ICON_SOURCE" --out "$ICONSET/icon_512x512@2x.png" >/dev/null
  iconutil -c icns "$ICONSET" -o "$CONTENTS/Resources/LocalHistory.icns"
fi

# The interface is written in French. Declaring it as the only localization makes
# macOS format dates and numbers in French and localize standard panels (Save,
# Share, alerts) to match, while keeping the user's region conventions.
cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>fr</string>
    <key>CFBundleLocalizations</key>
    <array><string>fr</string></array>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundleExecutable</key>
    <string>$EXECUTABLE_NAME</string>
    <key>CFBundleIconFile</key>
    <string>LocalHistory</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleURLTypes</key>
    <array><dict>
        <key>CFBundleURLName</key><string>ai.goalong.website-connection</string>
        <key>CFBundleURLSchemes</key><array><string>goalong-history</string></array>
        <key>CFBundleTypeRole</key><string>Viewer</string>
    </dict></array>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>LocalHistoryAgentActivityDirectSourceV2</key>
    <true/>
    <key>GoalongBuildEdition</key>
    <string>$BUILD_EDITION</string>
    <key>GoalongSourceRevision</key>
    <string>$SOURCE_REVISION</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSAccessibilityUsageDescription</key>
    <string>Goalong History utilise l’accessibilité uniquement pour reconnaître l’app et la fenêtre au premier plan dans votre historique. Le Temps d’écran est lu directement dans les fichiers d’Apple, en arrière-plan ; Goalong ne pilote jamais Réglages Système et n’envoie aucune saisie.</string>
    <key>NSInputMonitoringUsageDescription</key>
    <string>Goalong History utilise la surveillance de l’entrée pour compter les clics, défilements, raccourcis et la durée de frappe. Il ne conserve jamais les caractères tapés, les mots de passe ni le presse-papiers.</string>
    <key>NSCalendarsUsageDescription</key>
    <string>Goalong lit vos événements (heures et titres) pour comparer le temps prévu au temps observé sur ce Mac. Rien n’est modifié. Rien ne quitte ce Mac sans votre accord.</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>Goalong lit vos événements (heures et titres) pour comparer le temps prévu au temps observé sur ce Mac. Rien n’est modifié. Rien ne quitte ce Mac sans votre accord.</string>
    <key>NSRemindersUsageDescription</key>
    <string>Goalong lit vos rappels terminés pour montrer ce que vous avez accompli dans la journée. Rien n’est modifié. Rien ne quitte ce Mac sans votre accord.</string>
    <key>NSRemindersFullAccessUsageDescription</key>
    <string>Goalong lit vos rappels terminés pour montrer ce que vous avez accompli dans la journée. Rien n’est modifié. Rien ne quitte ce Mac sans votre accord.</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 Goalong. All rights reserved.</string>
</dict>
</plist>
PLIST

if [[ "$DEVELOPMENT_BUILD" == 1 ]]; then
  /usr/bin/plutil -insert GoalongDevelopmentBuild -bool YES "$CONTENTS/Info.plist"
  /usr/bin/plutil -insert GoalongBuildChannel -string dev "$CONTENTS/Info.plist"
  /usr/bin/plutil -insert GoalongDevDataMode -string "$DEV_DATA_MODE" "$CONTENTS/Info.plist"
  /usr/bin/plutil -insert GoalongDevSourceBranch -string "${DEV_SOURCE_BRANCH:-unknown}" "$CONTENTS/Info.plist"
  /usr/bin/plutil -insert GoalongDevSourceCommit -string "${DEV_SOURCE_COMMIT:-unknown}" "$CONTENTS/Info.plist"
  /usr/bin/plutil -insert GoalongDevBuiltAt -string "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$CONTENTS/Info.plist"
  /usr/bin/plutil -insert GoalongDevServer -bool "$([[ "$DEV_SERVER" == on ]] && echo YES || echo NO)" "$CONTENTS/Info.plist"
  # Goalong Dev never claims goalong-history:// links: they always open the installed Goalong.
  /usr/bin/plutil -remove CFBundleURLTypes "$CONTENTS/Info.plist"
fi
if [[ -n "$PERSO_SOURCE_COMMIT" ]]; then
  /usr/bin/plutil -insert GoalongPersoSourceCommit -string "$PERSO_SOURCE_COMMIT" "$CONTENTS/Info.plist"
  /usr/bin/plutil -insert GoalongPersoSourceBranch -string "${PERSO_SOURCE_BRANCH:-unknown}" "$CONTENTS/Info.plist"
  /usr/bin/plutil -insert GoalongPersoBuiltAt -string "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$CONTENTS/Info.plist"
fi
/usr/bin/python3 "$ROOT_DIR/scripts/update_policy.py" --configure-info "$CONTENTS/Info.plist"
plutil -lint "$CONTENTS/Info.plist" >/dev/null

# Spec K: the blocking guard agent. The app registers it with SMAppService when the member starts a
# severe block, or once the member accepted that Goalong reopens after a forced quit (T-059 lot 5,
# guard-continuity); launchd keeps it alive (never faster than every 10 s) until it exits 0.
GUARD_LABEL="$BUNDLE_ID.blocking-guard"
mkdir -p "$CONTENTS/Library/LaunchAgents"
cat > "$CONTENTS/Library/LaunchAgents/$GUARD_LABEL.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$GUARD_LABEL</string>
    <key>BundleProgram</key>
    <string>Contents/MacOS/goalong-blocking-guard</string>
    <key>AssociatedBundleIdentifiers</key>
    <array><string>$BUNDLE_ID</string></array>
    <key>KeepAlive</key>
    <dict><key>SuccessfulExit</key><false/></dict>
    <key>RunAtLoad</key>
    <true/>
    <key>MachServices</key>
    <dict><key>$GUARD_LABEL</key><true/></dict>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
    <key>ProcessType</key>
    <string>Standard</string>
    <key>ThrottleInterval</key>
    <integer>10</integer>
</dict>
</plist>
PLIST
plutil -lint "$CONTENTS/Library/LaunchAgents/$GUARD_LABEL.plist" >/dev/null

if [[ "$SIGN_IDENTITY" == "-" ]]; then
  # Hardened Runtime library validation rejects ad-hoc signed dynamic frameworks
  # because neither side has a Team ID. Development bundles stay ad-hoc without
  # runtime; certificate-backed bundles keep Hardened Runtime.
  SIGN_ARGS=(--force --sign "$SIGN_IDENTITY")
else
  SIGN_TIMESTAMP_ARGUMENT="$(localhistory_codesign_timestamp_argument "$SIGN_IDENTITY")"
  SIGN_ARGS=(--force --options runtime --sign "$SIGN_IDENTITY" "$SIGN_TIMESTAMP_ARGUMENT")
fi

# Ship the reviewed native sign-in runtime; end users never install a CLI.
mkdir -p "$CONTENTS/Helpers" "$CONTENTS/Resources/ThirdParty"
python3 "$ROOT_DIR/scripts/prepare_codex_runtime.py" \
  --cache "${LOCALHISTORY_RUNTIME_CACHE:-$ROOT_DIR/.build/goalong-runtime-cache}" \
  --output "$CONTENTS/Helpers/codex" --archs $ARCHS
mv "$CONTENTS/Helpers/CODEX-LICENSE.txt" "$CONTENTS/Resources/ThirdParty/CODEX-LICENSE.txt"
mv "$CONTENTS/Helpers/codex-runtime.json" "$CONTENTS/Resources/ThirdParty/codex-runtime.json"
codesign "${SIGN_ARGS[@]}" --identifier "$BUNDLE_ID.codex-runtime" "$CONTENTS/Helpers/codex"

# Explicit inside-out signing; never use --deep to sign nested executable code.
SPARKLE_VERSION_DIR="$CONTENTS/Frameworks/Sparkle.framework/Versions/B"
codesign "${SIGN_ARGS[@]}" "$SPARKLE_VERSION_DIR/Autoupdate"
codesign "${SIGN_ARGS[@]}" "$SPARKLE_VERSION_DIR/Updater.app"
codesign "${SIGN_ARGS[@]}" "$CONTENTS/Frameworks/Sparkle.framework"
codesign "${SIGN_ARGS[@]}" --identifier "$BUNDLE_ID" "$CONTENTS/MacOS/$CLI_PRODUCT_NAME"
codesign "${SIGN_ARGS[@]}" --identifier "$BUNDLE_ID.relauncher" "$CONTENTS/MacOS/goalong-relauncher"
codesign "${SIGN_ARGS[@]}" --identifier "$BUNDLE_ID.blocking-guard" "$CONTENTS/MacOS/goalong-blocking-guard"
# The nested helper app before the outer app; no entitlements.
codesign "${SIGN_ARGS[@]}" --identifier "$BUNDLE_ID.menubar" "$MENUBAR_HELPER_APP"

APP_SIGN_ARGS=(--force --sign "$SIGN_IDENTITY" --identifier "$BUNDLE_ID")
if [[ "$SIGN_IDENTITY" != "-" ]]; then
  APP_SIGN_ARGS+=(--options runtime "$SIGN_TIMESTAMP_ARGUMENT")
  if [[ -n "${LOCALHISTORY_APP_ENTITLEMENTS:-}" ]]; then
    if [[ ! -f "$LOCALHISTORY_APP_ENTITLEMENTS" ]]; then
      echo "LOCALHISTORY_APP_ENTITLEMENTS does not exist: $LOCALHISTORY_APP_ENTITLEMENTS" >&2
      exit 1
    fi
    APP_SIGN_ARGS+=(--entitlements "$LOCALHISTORY_APP_ENTITLEMENTS")
  fi
fi
codesign "${APP_SIGN_ARGS[@]}" "$APP_DIR"
codesign --verify --strict --verbose=2 "$APP_DIR"

rm -rf "$OUTPUT_DIR/$APP_NAME.app"
ditto "$APP_DIR" "$OUTPUT_DIR/$APP_NAME.app"

if [[ "$DEVELOPMENT_BUILD" == 0 ]]; then
  # make local / make perso (local_try.sh) skip this pre-signing check: build_app.sh re-signs the app and
  # verifies the final bundle with the same and stricter settings (10 s saved). Release and CI keep both.
  [[ "${LOCALHISTORY_FINAL_VERIFY_ONLY:-0}" == 1 ]] \
    || LOCALHISTORY_APP_PATH="$OUTPUT_DIR/$APP_NAME.app" "$ROOT_DIR/scripts/verify_local_bundle.sh"
  # verify_local_bundle.sh runs this same audit on the final binary: make local / make perso run it once.
  [[ "${LOCALHISTORY_FINAL_VERIFY_ONLY:-0}" == 1 ]] \
    || LOCALHISTORY_AUDIT_BINARY="$OUTPUT_DIR/$APP_NAME.app/Contents/MacOS/$EXECUTABLE_NAME" \
      "$ROOT_DIR/scripts/audit_privacy_boundaries.sh"
fi
# dev_app.sh verifies the finalized identity/signature; audit/tests are separate iteration steps.

echo
printf 'Built %s %s (%s)\n' "$APP_NAME" "$VERSION" "$ARCHS"
printf 'Output: %s\n' "$OUTPUT_DIR/$APP_NAME.app"
printf 'Edition: %s\n' "$BUILD_EDITION"
echo "Sparkle: pinned framework; signed feed enabled only with a release public key"
echo "Retired commitment uploader and App Attest transport: physically absent"
echo "Website transport: reviewed manual sends and opt-in previous-day schedule; disabled by default"
echo "Optional ChatGPT analysis: delegated to Codex after explicit consent"
