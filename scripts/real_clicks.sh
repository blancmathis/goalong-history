#!/bin/bash
# The real mouse on the screens of the gallery (RealClickTests): the gestures, then the map. One window in front, one mouse: no shards.
# On a throwaway Mac of GitHub only. Usage: scripts/real_clicks.sh OUT MINUTES ONLY(prefixes, in order) PART. Needs a build.
set -u
cd "$(dirname "$0")/.."
OUT="$1"; MINUTES="$2"; ONLY="$3"; PART="${4:-0}"
[ "${GITHUB_ACTIONS:-}" = true ] && [ "${RUNNER_ENVIRONMENT:-}" = github-hosted ] || { echo "real mouse: only on a throwaway Mac of GitHub"; exit 2; }
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
BUNDLE=.build/debug/LocalHistoryPackageTests.xctest
[ -e "$BUNDLE" ] || BUNDLE=.build/debug/LocalHistoryAppTests.xctest
UNTIL=$(( $(date +%s) + MINUTES * 60 ))
HOME_DIR="$(mktemp -d /tmp/goalong-clicks-XXXXXX)"
run() {
  local tries=0 code=1
  # A crash or a hang: started again, without the element that stopped it.
  while [ $code -ne 0 ] && [ $tries -lt 25 ] && [ "$(date +%s)" -lt $UNTIL ]; do
    env -i PATH=/usr/bin:/bin TZ=Europe/Paris HOME="$HOME_DIR" CFFIXED_USER_HOME="$HOME_DIR" GITHUB_ACTIONS=true RUNNER_ENVIRONMENT=github-hosted \
      GOALONG_TESTS_REAL_MOUSE=1 GOALONG_REAL_CLICKS="$OUT" GOALONG_CLICK_SHARD="$PART" GOALONG_CLICK_UNTIL=$UNTIL GOALONG_CLICK_ONLY="$ONLY" \
      /usr/bin/xcrun xctest -AppleLocale fr_FR -AppleLanguages "(fr)" -AppleAccentColor 4 -AppleShowScrollBars WhenScrolling \
      -XCTest "LocalHistoryAppTests.RealClickTests/$1" "$BUNDLE" >> "$OUT/log-$PART-$1.txt" 2>&1
    code=$?; tries=$((tries + 1))
    # A failed assertion is not a stop: the map is whole.
    [ $code -eq 1 ] && grep -q "Executed 1 test" "$OUT/log-$PART-$1.txt" && break
  done
  echo "$1: code $code after $tries start(s)"
}
[ "$PART" != 0 ] || run testGestures
run testEveryElementAnswersTheRealMouse
rm -rf "$HOME_DIR"
python3 scripts/click_map_report.py "$OUT"
