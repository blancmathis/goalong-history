#!/bin/bash
# Proves that this throwaway Mac (GitHub only) lets the system's own mouse and keyboard events in: 1 minute, no build of the app.
# Usage: scripts/real_mouse_probe.sh OUT
set -eu
cd "$(dirname "$0")/.."
[ "${GITHUB_ACTIONS:-}" = true ] && [ "${RUNNER_ENVIRONMENT:-}" = github-hosted ] || { echo "real mouse: only on a throwaway Mac of GitHub"; exit 2; }
OUT="$1"; mkdir -p "$OUT"
cat > "$OUT/main.swift" <<'SWIFT'
import AppKit
import ApplicationServices
MainActor.assumeIsolated {
    guard RealMouse.isAllowed else { print("refused"); exit(2) }
    let app = NSApplication.shared
    app.setActivationPolicy(.regular); app.finishLaunching()
    print("accessibility:", AXIsProcessTrusted(), "post events:", CGPreflightPostEventAccess())
    print("screens:", NSScreen.screens.map(\.frame), "visible:", NSScreen.main?.visibleFrame ?? .zero, "in front:", NSWorkspace.shared.frontmostApplication?.localizedName ?? "nothing")
    for window in (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).prefix(12) {
        print("window:", window[kCGWindowOwnerName as String] ?? "", window[kCGWindowLayer as String] ?? "", (window[kCGWindowBounds as String] as? [String: Any])?.description ?? "")
    }
    let found = RealMouse.calibrate()
    for (name, good) in found.sorted(by: { $0.key < $1.key }) { print(good ? "yes" : "NO ", name) }
    exit(found.contains { !$0.value && !$0.key.hasPrefix("(info)") } ? 1 : 0)
}
SWIFT
xcrun swiftc -swift-version 5 -o "$OUT/probe" Tests/LocalHistoryAppTests/Gallery/RealMouse.swift "$OUT/main.swift"
GOALONG_TESTS_REAL_MOUSE=1 "$OUT/probe"
