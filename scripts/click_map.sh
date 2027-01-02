#!/bin/bash
# The click map (ClickMapTests): every element of every gallery screen gets real clicks, in invisible windows.
# For a throwaway Mac (CI): it presses everything, with an empty HOME. On a real Mac: GOALONG_CLICK_MAP_HERE=1.
# Usage: scripts/click_map.sh OUT [MINUTES=10] [SHARDS=3] [ONLY=prefixes] [PART=0] [PARTS=1]. Needs a build (swift build --build-tests).
set -u
cd "$(dirname "$0")/.."
OUT="$1"; MINUTES="${2:-10}"; SHARDS="${3:-3}"; ONLY="${4:-}"; PART="${5:-0}"; PARTS="${6:-1}"
[ -n "${GITHUB_ACTIONS:-}" ] || [ "${GOALONG_CLICK_MAP_HERE:-}" = 1 ] || { echo "click map: only on a throwaway Mac (GITHUB_ACTIONS)"; exit 2; }
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
BUNDLE=.build/debug/LocalHistoryPackageTests.xctest
[ -e "$BUNDLE" ] || BUNDLE=.build/debug/LocalHistoryAppTests.xctest
UNTIL=$(( $(date +%s) + MINUTES * 60 ))
one() {
  local shard=$1 home tries=0 code=1
  home="$(mktemp -d /tmp/goalong-clicks-XXXXXX)"
  # A crash or a hang: started again, without the element that stopped it.
  while [ $code -ne 0 ] && [ $tries -lt 25 ] && [ "$(date +%s)" -lt $UNTIL ]; do
    env -i PATH=/usr/bin:/bin TZ=Europe/Paris HOME="$home" CFFIXED_USER_HOME="$home" GOALONG_CLICK_MAP="$OUT" GOALONG_CLICK_SHARD="$shard/$((SHARDS * PARTS))" \
      GOALONG_CLICK_UNTIL=$UNTIL GOALONG_CLICK_ONLY="$ONLY" /usr/bin/xcrun xctest -AppleLocale fr_FR -AppleLanguages "(fr)" -AppleAccentColor 4 \
      -AppleShowScrollBars WhenScrolling -XCTest LocalHistoryAppTests.ClickMapTests "$BUNDLE" >> "$OUT/log-$shard.txt" 2>&1
    code=$?; tries=$((tries + 1))
  done
  echo "shard $shard: code $code after $tries start(s)"
  rm -rf "$home"
}
for shard in $(seq 0 $((SHARDS - 1))); do one "$((PART * SHARDS + shard))" & done
wait
python3 scripts/click_map_report.py "$OUT"
