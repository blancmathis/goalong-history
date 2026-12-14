#!/bin/bash
# PRs and releases must carry both architectures throughout the app.
set -euo pipefail
APP="${1:?Expected an app bundle}"
for binary in "MacOS/Goalong History" MacOS/goalong MacOS/goalong-relauncher MacOS/goalong-blocking-guard \
              "Helpers/Goalong Menu Bar.app/Contents/MacOS/goalong-menubar-helper" Helpers/codex \
              Frameworks/Sparkle.framework/Sparkle; do
  # Xcode 27.2's lipo can parse a second architecture as another input file.
  for arch in arm64 x86_64; do
    if ! lipo "$APP/Contents/$binary" -verify_arch "$arch"; then
      echo "Missing or invalid $arch slice in $binary" >&2
      exit 1
    fi
  done
done
