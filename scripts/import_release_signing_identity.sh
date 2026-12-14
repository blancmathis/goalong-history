#!/bin/bash
# Only an explicitly configured encrypted CI credential is read. No developer key export.
set -euo pipefail
: "${RUNNER_TEMP:?GitHub-hosted runner required}"
: "${GITHUB_ENV:?GitHub environment file required}"
: "${MACOS_SIGNING_CERTIFICATE_P12:?Stable signing certificate is not configured; refusing an ad-hoc public release}"
: "${MACOS_SIGNING_CERTIFICATE_PASSWORD:?Missing encrypted certificate password}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KEYCHAIN="$RUNNER_TEMP/goalong-release-signing.keychain-db"
ARCHIVE="$RUNNER_TEMP/goalong-release-signing.p12"
umask 077
KEYCHAIN_PASSWORD="$(openssl rand -hex 32)"
echo "::add-mask::$KEYCHAIN_PASSWORD"
trap 'rm -f "$ARCHIVE"' EXIT
printf '%s' "$MACOS_SIGNING_CERTIFICATE_P12" | base64 --decode > "$ARCHIVE"
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings -lut 3600 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security import "$ARCHIVE" -k "$KEYCHAIN" -P "$MACOS_SIGNING_CERTIFICATE_PASSWORD" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null
# Keep the runner's existing keychains searchable: tests store and delete their own items there.
EXISTING_KEYCHAINS=()
while IFS= read -r line; do
  line="${line//\"/}"; line="${line#"${line%%[![:space:]]*}"}"
  [[ -n "$line" && "$line" != "$KEYCHAIN" ]] && EXISTING_KEYCHAINS+=("$line")
done < <(security list-keychains -d user)
security list-keychains -d user -s "$KEYCHAIN" "${EXISTING_KEYCHAINS[@]}"
IDENTITY="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["certificateSHA1"])' "$ROOT/Distribution/release-signing.json")"
[[ "$IDENTITY" =~ ^[0-9A-F]{40}$ ]] || { echo "::error::Invalid signing certificate pin."; exit 1; }
# Report only the reason, never the contents of the runner's signing keychain.
VALID_IDENTITIES="$(security find-identity -v -p codesigning "$KEYCHAIN")"
if ! grep -Fq "$IDENTITY" <<<"$VALID_IDENTITIES"; then
  ALL_IDENTITIES="$(security find-identity -p codesigning "$KEYCHAIN")"
  if grep -Eq "$IDENTITY.*CSSMERR_TP_CERT_EXPIRED" <<<"$ALL_IDENTITIES"; then
    echo "::error::The pinned Apple signing certificate has expired. Review renewal and macOS permission continuity in docs/PERMISSION_LIFECYCLE.md."
  else
    echo "::error::The imported archive has no valid signing identity matching Distribution/release-signing.json."
  fi
  exit 1
fi
echo "LOCALHISTORY_CODESIGN_IDENTITY=$IDENTITY" >> "$GITHUB_ENV"
