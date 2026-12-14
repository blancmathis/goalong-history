#!/bin/bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CODE_ROOTS=("$ROOT_DIR/Sources" "$ROOT_DIR/Features")
AGENT_ACTIVITY_SOURCE_ROOT="$ROOT_DIR/Features/AgentActivity/Sources"
AGENT_ACTIVITY_APP_ROOT="$ROOT_DIR/Sources/LocalHistoryApp/AgentActivity"
AGENT_ACTIVITY_RUNTIME_ROOTS=(
  "$AGENT_ACTIVITY_SOURCE_ROOT"
  "$AGENT_ACTIVITY_APP_ROOT"
  "$ROOT_DIR/Sources/LocalHistoryApp/AppDelegate.swift"
  "$ROOT_DIR/Sources/LocalHistoryApp/main.swift"
)
AGENT_ACTIVITY_DIRECT_ADAPTER="$AGENT_ACTIVITY_SOURCE_ROOT/SourceAdapters.swift"
AGENT_ACTIVITY_MODELS="$AGENT_ACTIVITY_SOURCE_ROOT/Models.swift"
AGENT_ACTIVITY_MIGRATION="$ROOT_DIR/Sources/LocalHistoryApp/AppPaths.swift"
AGENT_ACTIVITY_RECAP_CONTEXT="$ROOT_DIR/Sources/LocalHistoryApp/ChatGPT/ChatGPTRecapContext.swift"
AGENT_ACTIVITY_RECAP_RUNTIME="$ROOT_DIR/Sources/LocalHistoryApp/ChatGPT/ChatGPTRecapRuntime.swift"
CONTENT_FORBIDDEN='NSPasteboard|UIPasteboard|CGWindowListCreateImage|ScreenCaptureKit|SCStream|AVCaptureSession|keyboardGetUnicodeString|NSEvent\.characters|CGEventKeyboardGetUnicodeString|AudioDeviceCreateIOProcID|AudioDeviceStart|AudioHardwareCreateProcessTap|CMIODeviceStartStream|CMIOStreamCopyBufferQueue|AudioUnitRender'
AMBIANCE_AUDIO_OUTPUT="$ROOT_DIR/Features/Ambiance/Sources/AmbianceAudioOutput.swift"
AMBIANCE_PACK_DOWNLOADER="$ROOT_DIR/Features/Ambiance/Sources/AmbiancePackDownloader.swift"
MICROPHONE_FORBIDDEN='inputNode|AVAudioInputNode|installTap|AVAudioRecorder|AVCaptureDevice|AudioQueueNewInput|kAudioOutputUnitProperty_EnableIO|requestRecordPermission|recordPermission'
SHELL_EXECUTION_FORBIDDEN='NSAppleScript|osascript|NSTask|/bin/sh|/bin/bash'
CODEX_BRIDGE="$ROOT_DIR/Sources/LocalHistoryApp/ChatGPT/CodexAppServerClient.swift"
BRAISE_GAMMA="$ROOT_DIR/Sources/LocalHistoryApp/Braise/BraiseGammaController.swift"
PERSO_SELF_UPDATE="$ROOT_DIR/Sources/LocalHistoryApp/PersoSelfUpdate.swift"
PHONE_LINK_TAILSCALE="$ROOT_DIR/Sources/LocalHistoryApp/PhoneLink/PhoneLinkTailscaleServe.swift"
BRAISE_RUNTIME="$ROOT_DIR/Sources/LocalHistoryApp/Braise/BraiseRuntime.swift"
CLIPBOARD_WRITER="$ROOT_DIR/Sources/LocalHistoryApp/GoalongClipboardWriter.swift"
CLI_CONTRACT="$ROOT_DIR/Sources/LocalHistoryQueryCLI/GoalongCLIContract.swift"
CLI_IMPLEMENTATION="$ROOT_DIR/Sources/LocalHistoryQueryCLI/LocalHistoryQueryCLI.swift"
CLI_HELP_PAGE="$ROOT_DIR/Sources/LocalHistoryApp/CLIHelpPage.swift"
CLI_DOCS="$ROOT_DIR/docs/CLI.md"

failed=false
python3 "$ROOT_DIR/scripts/generate_support_source_allowlist.py" --check || failed=true

if grep -R -nE "$CONTENT_FORBIDDEN" "${CODE_ROOTS[@]}"; then
  echo "Forbidden content-capture API found." >&2
  failed=true
fi

# Owner decision 2026-10-04: device output in one file, never input in any file.
while IFS= read -r match; do
  file="${match%%:*}"
  if [[ "$file" != "$AMBIANCE_AUDIO_OUTPUT" ]]; then
    echo "Audio output API outside the sole Ambiance output boundary: $match" >&2
    failed=true
  fi
done < <(grep -R -nE 'AVAudio(Engine|SourceNode|PlayerNode|MixerNode)' "${CODE_ROOTS[@]}" || true)
# Existing offline exporters/tests already use files and PCM buffers; all new
# Ambiance playback uses of those types are confined to the output file too.
while IFS= read -r match; do
  file="${match%%:*}"
  if [[ "$file" != "$AMBIANCE_AUDIO_OUTPUT" ]]; then
    echo "Playback file/buffer API outside the Ambiance output boundary: $match" >&2
    failed=true
  fi
done < <(grep -R -nE 'AVAudio(File|PCMBuffer)' "$ROOT_DIR/Features/Ambiance/Sources" || true)
if grep -R -nE "$MICROPHONE_FORBIDDEN|MediaPlayer|MusicKit|NSAppleMusicUsageDescription|NSMicrophoneUsageDescription" "${CODE_ROOTS[@]}"; then
  echo "Forbidden microphone or Apple Music API found (including the audio output boundary)." >&2
  failed=true
fi
if grep -nE 'NSMicrophoneUsageDescription|NSAppleMusicUsageDescription' "$ROOT_DIR"/scripts/build*.sh "$ROOT_DIR/scripts/update_policy.py"; then
  echo "Microphone or Apple Music usage description in an Info.plist builder." >&2
  failed=true
fi
if ! ENTITLEMENT_FILES="$(find "$ROOT_DIR" \( -name .build -o -name .git -o -name dist -o -name .ambiance-work \) -prune -o -type f -name '*.entitlements' -print)"; then
  echo "Unable to inventory source entitlements." >&2
  failed=true
fi
while IFS= read -r entitlement; do
  [[ -n "$entitlement" ]] || continue
  if grep -nE 'com\.apple\.security\.device\.(audio-input|microphone)' "$entitlement"; then
    echo "Forbidden microphone entitlement: $entitlement" >&2
    failed=true
  fi
done <<< "$ENTITLEMENT_FILES"

# A user-triggered copy action may write Goalong's own static help text to the clipboard through
# one reviewed Carbon boundary. Clipboard reads remain forbidden everywhere, and pasteboard APIs
# may not spread to another source file.
while IFS= read -r match; do
  file="${match%%:*}"
  if [[ "$file" != "$CLIPBOARD_WRITER" ]]; then
    echo "Pasteboard API outside the reviewed write-only helper: $match" >&2
    failed=true
  fi
done < <(grep -R -nE --include='*.swift' 'Pasteboard(Create|Clear|PutItemFlavor|Copy|Get)' "${CODE_ROOTS[@]}" || true)
if [[ -f "$CLIPBOARD_WRITER" ]]; then
  if ! grep -Fq 'PasteboardClear(clipboard)' "$CLIPBOARD_WRITER" \
    || ! grep -Fq 'PasteboardPutItemFlavor(' "$CLIPBOARD_WRITER"; then
    echo "The reviewed clipboard helper is no longer an explicit clear-and-write boundary." >&2
    failed=true
  fi
  if grep -nE 'Pasteboard(Copy|Get)|NSPasteboard|UIPasteboard' "$CLIPBOARD_WRITER"; then
    echo "The reviewed clipboard helper contains a clipboard read-capable API." >&2
    failed=true
  fi
fi

# The public agent contract must remain honest about formats and explicit local writes:
# active-day Screen Time, a requested proof export and selected compact Health imports.
for contract_surface in "$CLI_CONTRACT" "$CLI_HELP_PAGE" "$CLI_DOCS"; do
  if grep -nE 'Every result is structured JSON|Every command emits sorted JSON|All commands are read-only|identically signed Goalong app' "$contract_surface"; then
    echo "Misleading CLI format, mutation or client-signature claim found in $contract_surface." >&2
    failed=true
  fi
done
for required_fragment in \
  'help --json' \
  'nonzero exit' \
  'active-day' \
  'export-proof' \
  'Foreground' \
  'unknown coverage'; do
  if ! grep -Fq "$required_fragment" "$CLI_CONTRACT"; then
    echo "Canonical CLI safety contract is missing: $required_fragment" >&2
    failed=true
  fi
done
if ! grep -Fq 'GoalongCLIContract.usageText' "$CLI_IMPLEMENTATION" \
  || ! grep -Fq 'GoalongCLIContract.agentInstructions' "$CLI_HELP_PAGE"; then
  echo "CLI parser help and in-app agent brief no longer share the canonical contract." >&2
  failed=true
fi
status_block="$(awk '/public static func statusPayload\(/{flag=1} flag{print} /private static func versionEnvelope\(/{if(flag){exit}}' "$CLI_IMPLEMENTATION")"
if echo "$status_block" | grep -nE 'directRead\(|requestScreenTime\(|Data\(contentsOf:.*(codex|claude|opencode)'; then
  echo "Metadata-only CLI status appears to read a conversation body or Apple Screen Time payload." >&2
  failed=true
fi

# The event callback may classify a key transiently, but raw key codes, exact
# modifiers and repeat flags must be discarded before entering the bounded queue.
EVENT_TAP_MONITOR="$ROOT_DIR/Sources/LocalHistoryApp/EventTapMonitor.swift"
if [[ -f "$EVENT_TAP_MONITOR" ]]; then
  pending_input="$(awk '/struct EventTapPendingInput: Equatable/{flag=1} flag{print} /struct EventTapIngressMetrics: Equatable/{if(flag){exit}}' "$EVENT_TAP_MONITOR")"
  if echo "$pending_input" | grep -nE 'keyCode|flagsRawValue|isRepeat'; then
    echo "Raw keyboard detail entered the event-tap ingress buffer." >&2
    failed=true
  fi
  if grep -nE 'keyboardEventAutorepeat|KeyDescriptor|CGEventKeyboardGetUnicodeString' "$EVENT_TAP_MONITOR"; then
    echo "Exact keyboard detail or character decoding returned to the event pipeline." >&2
    failed=true
  fi
fi
if grep -R -nE "$SHELL_EXECUTION_FORBIDDEN" "${CODE_ROOTS[@]}"; then
  echo "Forbidden shell/automation execution API found." >&2
  failed=true
fi

# Match the Swift Process constructor, not public read-only APIs whose names end
# in ByProcess (for example IOPMCopyAssertionsByProcess). Each launcher is reviewed below.
# Process execution is isolated to one reviewed bridge. It may launch only the exact
# Codex executable discovered from reviewed locations, with the fixed `app-server`
# argument. No shell, arbitrary command, or user-provided argument vector is allowed.
while IFS= read -r match; do
  file="${match%%:*}"
  if [[ "$file" != "$BRAISE_GAMMA" && "$file" != "$CODEX_BRIDGE" && "$file" != "$ROOT_DIR/Sources/LocalHistoryApp/PermissionRecovery.swift" && "$file" != "$ROOT_DIR/Sources/LocalHistoryApp/PermissionRepair.swift" && "$file" != "$ROOT_DIR/Sources/LocalHistoryApp/Blocking/GoalongGuardClient.swift" && "$file" != "$PERSO_SELF_UPDATE" && "$file" != "$PHONE_LINK_TAILSCALE" ]]; then
    echo "Unexpected Process API outside the fixed Codex, self-relaunch, Braise restoration guardian and user-confirmed TCC reset boundaries: $match" >&2
    failed=true
  fi
done < <(grep -R -nE '(^|[^[:alnum:]_])Process[[:space:]]*\(' "${CODE_ROOTS[@]}" || true)

# Braise changes only public gamma tables. No capture, event tap or arbitrary child process.
while IFS= read -r match; do
  file="${match%%:*}"
  if [[ "$file" != "$BRAISE_GAMMA" ]]; then
    echo "Gamma API outside the reviewed Braise driver: $match" >&2
    failed=true
  fi
done < <(grep -R -nE 'CG(Get|Set)DisplayTransferByTable|CGDisplayGammaTableCapacity|CGDisplayRestoreColorSyncSettings' "${CODE_ROOTS[@]}" || true)
if [[ -f "$BRAISE_GAMMA" ]]; then
  for fragment in 'process.executableURL = executable' 'process.arguments = ["--braise-guardian", recoveryURL.path]' 'process.environment = [:]' 'Bundle.main.executableURL' 'FileHandle.standardInput.readDataToEndOfFile()'; do
    if ! grep -Fq "$fragment" "$BRAISE_GAMMA"; then
      echo "Braise fixed restoration guardian contract missing: $fragment" >&2
      failed=true
    fi
  done
  if grep -nE 'process.arguments.*CommandLine|/usr/bin/|CGEventTap|CGWindowList|URLSession|DistributedNotificationCenter' "$BRAISE_GAMMA" "$BRAISE_RUNTIME"; then
    echo "Unexpected Braise process, capture or network behavior." >&2
    failed=true
  fi
fi

# Two private-framework loads, each in one reviewed file at a fixed path: the brightness lock (T-048 D2,
# DisplayServices) and the keyboard backlight ceiling (T-060, CoreBrightness KeyboardBrightnessClient).
BRIGHTNESS_DRIVER="$ROOT_DIR/Sources/LocalHistoryApp/Braise/BrightnessLock.swift"
KEYBOARD_DRIVER="$ROOT_DIR/Sources/LocalHistoryApp/KeyboardBacklight/KeyboardBrightnessDriver.swift"
while IFS= read -r match; do
  file="${match%%:*}"
  if [[ "$file" != "$BRIGHTNESS_DRIVER" && "$file" != "$KEYBOARD_DRIVER" ]]; then
    echo "dlopen or private brightness framework outside the reviewed drivers: $match" >&2
    failed=true
  fi
done < <(grep -R -nE '(^|[^[:alnum:]_])dlopen[[:space:]]*\(|DisplayServices\.framework|"DisplayServices[A-Z]|CoreBrightness\.framework|KeyboardBrightnessClient' "${CODE_ROOTS[@]}" | grep -v '^[^:]*:[0-9]*:[[:space:]]*///' || true)
if [[ -f "$BRIGHTNESS_DRIVER" ]] && ! grep -Fq 'static let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"' "$BRIGHTNESS_DRIVER"; then
  echo "Brightness driver must load only the fixed DisplayServices path." >&2
  failed=true
fi
if [[ -f "$KEYBOARD_DRIVER" ]]; then
  if ! grep -Fq 'static let path = "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness"' "$KEYBOARD_DRIVER"; then
    echo "Keyboard backlight driver must load only the fixed CoreBrightness path." >&2
    failed=true
  fi
  if [[ "$(grep -cE 'dlopen[[:space:]]*\(' "$KEYBOARD_DRIVER")" != 1 ]] || grep -nE 'dlopen\([^S]|URLSession|Process\(|CGEventTap' "$KEYBOARD_DRIVER"; then
    echo "Keyboard backlight driver: one dlopen of its fixed path, no network, process or event tap." >&2
    failed=true
  fi
fi

# User-confirmed recovery may only DELETE one Goalong approval. No grant, shell,
# arbitrary executable, environment inheritance, database mutation, or reset All.
PERMISSION_REPAIR="$ROOT_DIR/Sources/LocalHistoryApp/PermissionRepair.swift"
if [[ -f "$PERMISSION_REPAIR" ]]; then
  for fragment in \
    'process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")' \
    'return ["reset", service, bundleIdentifier]' \
    'static let bundleIdentifier = ProductIdentity.bundleIdentifier' \
    'guard bundleID == bundleIdentifier' \
    '.confirmationDialog(' \
    'process.standardOutput = FileHandle.nullDevice' \
    'process.standardError = FileHandle.nullDevice' \
    'process.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory()]' \
    'deadline: .now() + 5'; do
    if ! grep -Fq "$fragment" "$PERMISSION_REPAIR"; then
      echo "Permission reset boundary is missing: $fragment" >&2; failed=true
    fi
  done
  if grep -nE 'return "All"|TCC.db|ProcessInfo.processInfo.environment|process.arguments.*CommandLine' "$PERMISSION_REPAIR"; then
    echo "Permission reset boundary was broadened." >&2; failed=true
  fi
fi
# "Me" is this copy's own Goalong bundle ID (release or Goalong Dev), never another app's.
if ! grep -Fq 'static let bundleIdentifier = GoalongBundleIdentity.current' "$ROOT_DIR/Sources/LocalHistoryApp/ProductIdentity.swift" ||
   ! grep -Fq 'guard let identifier, let own = family.first(where: { $0 == identifier }) else { return release }' "$ROOT_DIR/Sources/LocalHistoryCore/GoalongBuildChannel.swift" ||
   ! grep -Fq 'public static let family: [String] = [release, development]' "$ROOT_DIR/Sources/LocalHistoryCore/GoalongBuildChannel.swift"; then
  echo "Goalong self bundle identity is no longer limited to the Goalong family." >&2; failed=true
fi

if [[ -f "$CODEX_BRIDGE" ]]; then
  if ! grep -Fq 'process.executableURL = executableURL' "$CODEX_BRIDGE" \
    || ! grep -Fq 'process.arguments = ["app-server"]' "$CODEX_BRIDGE"; then
    echo "Codex bridge no longer pins the reviewed executable and app-server argument." >&2
    failed=true
  fi
  if grep -nE 'process\.arguments[[:space:]]*=.*CommandLine|process\.arguments[[:space:]]*=.*environment|executableURL[[:space:]]*=[[:space:]]*URL\(fileURLWithPath:[[:space:]]*[^e]' "$CODEX_BRIDGE"; then
    echo "Codex bridge appears to accept an unreviewed executable or argument source." >&2
    failed=true
  fi

  # The child process receives a strict environment allow-list so shell tools cannot read API
  # keys, cloud credentials, proxy passwords or SSH-agent sockets inherited by the app.
  if ! grep -Fq 'process.environment = Self.codexEnvironment(' "$CODEX_BRIDGE" \
    || ! grep -Fq 'let allowedKeys = ["HOME", "PATH", "TMPDIR", "USER", "LOGNAME", "LANG", "LC_ALL", "LC_CTYPE"]' "$CODEX_BRIDGE" \
    || ! grep -Fq 'environment["SHELL"] = "/bin/zsh"' "$CODEX_BRIDGE" \
    || ! grep -Fq 'environment["CODEX_HOME"] = codexHomeURL.path' "$CODEX_BRIDGE"; then
    echo "Codex bridge no longer applies the reviewed child-environment allow-list." >&2
    failed=true
  fi

  # Recap agents must fail closed on old Codex versions: experimental permission APIs are
  # enabled, the exact custom profile, working directory and non-expanding workspace roots are
  # requested and verified, and threads remain ephemeral with execution environments disabled.
  for required_fragment in \
    '"experimentalApi": true' \
    '"permissions": Self.recapPermissionProfile' \
    '"runtimeWorkspaceRoots": [workingDirectory.path]' \
    '"ephemeral": true' \
    '"environments": [] as [Any]' \
    'started["activePermissionProfile"]' \
    'started["cwd"]' \
    'Self.workspaceRootsAreConfined(roots, to: workingDirectory)' \
    'rawPaths.isEmpty || pathsMatchExactly(rawPaths, expected: [workingDirectory])' \
    'let profile = siteAnalysisOnly ? Self.siteAnalysisPermissionProfile : Self.recapPermissionProfile' \
    'static let recapPermissionProfile = "goalong-recap"' \
    'static let siteAnalysisPermissionProfile = "goalong-site-analysis"' \
    'default_permissions = "\(profile)"' \
    '[permissions.\(profile).filesystem]' \
    '":minimal" = "read"' \
    '":workspace_roots" = "read"' \
    '[permissions.\(profile).network]' \
    '[agents]' \
    '[features.code_mode]' \
    'web_search = "disabled"' \
    '[features]' \
    'plugins = false' \
    'remote_plugin = false' \
    'goals = false' \
    'memories = false' \
    'shell_tool = false' \
    'Self.pruneEphemeralCodexArtifacts(at: codexHomeURL)' \
    '"plugins", "rollouts", "sessions", "skills"' \
    '"tmp"' \
    'databasePrefixes = ["goals_", "logs_", "memories_", "queue_", "state_"]'; do
    if ! grep -Fq "$required_fragment" "$CODEX_BRIDGE"; then
      echo "Codex recap confinement invariant is missing: $required_fragment" >&2
      failed=true
    fi
  done
  if grep -nE '"sandbox(Policy)?"[[:space:]]*:|readOnlyAccess|workspaceWrite|dangerFullAccess' "$CODEX_BRIDGE"; then
    echo "Codex bridge contains a legacy or broadened sandbox override instead of the reviewed permission profile." >&2
    failed=true
  fi
fi

# The single reviewed website sender is an explicit action only. The retired commitment
# uploader stays physically excluded. Jev has its own explicit-consent bounded audit.
# Every other first-party networking surface is rejected.
SITE_SUBMISSION="$ROOT_DIR/Sources/LocalHistoryQueryCLI/GoalongSiteSubmission.swift"
# `make perso` builds only (-DGOALONG_PERSO, never set by CI): anonymous GETs to GitHub's public API
# for this repository. Public releases compile the inert `#else` branch.
PERSO_TRANSPORT="$ROOT_DIR/Sources/LocalHistoryApp/PersoGitHubTransport.swift"
if [[ -f "$PERSO_TRANSPORT" ]]; then
  perso_network="$(awk '/^ *#if GOALONG_PERSO$/{inside=1; next} /^ *#else$/{inside=0} /^ *#endif$/{inside=0} !inside && /URLSession|HTTPURLResponse|URLRequest/' "$PERSO_TRANSPORT")"
  if [[ -n "$perso_network" ]] \
    || ! grep -Fq 'url.host == "api.github.com"' "$PERSO_TRANSPORT" \
    || ! grep -Fq 'hasPrefix(PersoReleaseGate.apiRepository)' "$PERSO_TRANSPORT" \
    || ! grep -Fq 'request.httpMethod = "GET"' "$PERSO_TRANSPORT" \
    || grep -RnE 'GOALONG_PERSO|LOCALHISTORY_PERSO_' "$ROOT_DIR/.github" >/dev/null 2>&1; then
    echo "Perso GitHub transport must stay a GOALONG_PERSO-only GET to api.github.com for this repository, never enabled by CI." >&2
    failed=true
  fi
fi
while IFS= read -r match; do
  file="${match%%:*}"
  if [[ "$file" != "$SITE_SUBMISSION" && "$file" != "$ROOT_DIR/Sources/LocalHistoryQueryCLI/GoalongSitePairing.swift" && "$file" != "$ROOT_DIR/Sources/LocalHistoryApp/CommitmentUploader.swift" && "$file" != "$ROOT_DIR/Sources/LocalHistoryApp/JevTransport.swift" && "$file" != "$AMBIANCE_PACK_DOWNLOADER" && "$file" != "$PERSO_TRANSPORT" ]]; then
    echo "Unexpected first-party network API outside the reviewed website, optional Jev and Ambiance pack boundaries: $match" >&2
    failed=true
  fi
done < <(grep -R -nE 'URLSession|HTTPURLResponse|URLRequest' "${CODE_ROOTS[@]}" || true)
# T-c1: the only listener is the opt-in phone link, bound to its exact Tailscale address (loopback in Goalong Dev and tests only),
# and, on a second switch, to the exact private (RFC 1918) address of the Wi-Fi with TLS (T-c1 P).
PHONE_LINK_SERVER="$ROOT_DIR/Sources/LocalHistoryApp/PhoneLink/PhoneLinkServer.swift"
while IFS= read -r match; do
  file="${match%%:*}"
  if [[ "$file" != "$PHONE_LINK_SERVER" ]]; then
    echo "Unexpected network listener outside the opt-in phone link: $match" >&2
    failed=true
  fi
done < <(grep -R -nE 'NWListener|NWConnection|^import Network$' "${CODE_ROOTS[@]}" || true)
if [[ -f "$PHONE_LINK_SERVER" ]] && grep -nE '0\.0\.0\.0|IPv4Address\.any|IPv6Address\.any|INADDR_ANY' "$PHONE_LINK_SERVER"; then
  echo "The phone link must bind exact addresses, never a wildcard." >&2
  failed=true
fi
if ! /usr/bin/python3 "$ROOT_DIR/scripts/audit_site_submission.py" --source-root "$ROOT_DIR"; then
  failed=true
fi
if ! grep -Fq '"CommitmentUploader.swift"' "$ROOT_DIR/Package.swift" \
  || ! grep -Fq '"LocalOnlySoftwareUpdateManager.swift"' "$ROOT_DIR/Package.swift" \
  || ! grep -Fq '"AppAttestManager.swift"' "$ROOT_DIR/Package.swift"; then
  echo "The retired network and no-op updater implementations are not physically excluded from the app target." >&2
  failed=true
fi

# Never allow obviously sensitive event fields into the anchor upload model.
ANCHOR_MODEL="$ROOT_DIR/Sources/LocalHistoryCore/SealModels.swift"
if grep -nE 'AnchorUploadRequest' "$ANCHOR_MODEL" >/dev/null; then
  block="$(awk '/public struct AnchorUploadRequest/{flag=1} flag{print} /^}/{if(flag){exit}}' "$ANCHOR_MODEL")"
  if echo "$block" | grep -Ei 'window|url|pointer|keyboard|scroll|applicationName|bundleIdentifier|eventRoots|minuteStart|minuteEnd'; then
    echo "AnchorUploadRequest appears to contain detailed activity fields." >&2
    failed=true
  fi
fi

# Apple Screen Time private stores are permitted only through the isolated read-only adapter.
APPLE_SYSTEM_SOURCE="$ROOT_DIR/Features/AppleSystemScreenTime/Sources/AppleSystemScreenTimeSource.swift"
if [[ -f "$APPLE_SYSTEM_SOURCE" ]]; then
  for required_fragment in \
    'SQLITE_OPEN_READONLY' \
    'SQLITE_OPEN_NOFOLLOW' \
    'sqlite3_db_readonly(database, "main") == 1' \
    'PRAGMA query_only=ON' \
    'PRAGMA temp_store=MEMORY' \
    'PRAGMA mmap_size=0' \
    'sqlite3_set_authorizer('; do
    if ! grep -Fq "$required_fragment" "$APPLE_SYSTEM_SOURCE"; then
      echo "Apple system Screen Time read-only invariant is missing: $required_fragment" >&2
      failed=true
    fi
  done
  if grep -nE 'sqlite3_exec|SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE|INSERT[[:space:]]|UPDATE[[:space:]]|DELETE[[:space:]]|VACUUM|FileHandle\(forWritingTo:|\.write\(to:' "$APPLE_SYSTEM_SOURCE"; then
    echo "Apple system Screen Time adapter appears capable of mutating Apple-owned stores." >&2
    failed=true
  fi
fi

# LaunchServices is a network-capable escape hatch when handed an HTTP URL. Every app-side open
# must pass through the reviewed policy. Website Sources has its own explicit safe-origin purpose.
WORKSPACE_OPEN_POLICY="$ROOT_DIR/Sources/LocalHistoryApp/WorkspaceOpenPolicy.swift"
if [[ ! -f "$WORKSPACE_OPEN_POLICY" ]] \
  || ! grep -Fq 'GoalongBuildCapabilities.permitsHTTPWorkspaceOpening' "$WORKSPACE_OPEN_POLICY" \
  || ! grep -Fq 'scheme == "https"' "$WORKSPACE_OPEN_POLICY"; then
  echo "The centralized NSWorkspace URL policy is missing or no longer edition-aware." >&2
  failed=true
fi
while IFS= read -r match; do
  file="${match%%:*}"
  if [[ "$file" != "$WORKSPACE_OPEN_POLICY" ]]; then
    echo "NSWorkspace.open bypasses the reviewed policy: $match" >&2
    failed=true
  fi
done < <(grep -R -nE --include='*.swift' 'NSWorkspace\.shared\.open\(' "$ROOT_DIR/Sources/LocalHistoryApp" || true)

# The one-shot relauncher is a fixed executable inside this app. It does not read
# history or grant permissions. The old process must exit before LaunchServices opens the app.
PERMISSION_RECOVERY="$ROOT_DIR/Sources/LocalHistoryApp/PermissionRecovery.swift"
RELAUNCHER="$ROOT_DIR/Sources/GoalongRelauncher/main.swift"
BLOCKING_ENFORCEMENT="$ROOT_DIR/Sources/LocalHistoryApp/Blocking/BlockingEnforcement.swift"
# The blocking guard (spec K) reopens only the app bundle that contains it, quietly, and only
# while a severe block is armed. It never runs commands; the app may only kickstart its own agent.
BLOCKING_GUARD="$ROOT_DIR/Sources/GoalongGuard/main.swift"
GUARD_CLIENT="$ROOT_DIR/Sources/LocalHistoryApp/Blocking/GoalongGuardClient.swift"
# T-048 C4: the app opens only its own nested menu bar helper, quietly, while Control Centre parks its item.
MENUBAR_HOST="$ROOT_DIR/Sources/LocalHistoryApp/MenuBar/MenuBarHelperHost.swift"
MENUBAR_HELPER_DIR="$ROOT_DIR/Sources/GoalongMenuBarHelper"
MENUBAR_RELAY_DIR="$ROOT_DIR/Sources/GoalongMenuBarRelay"
while IFS= read -r match; do
  file="${match%%:*}"
  if [[ "$file" != "$RELAUNCHER" && "$file" != "$BLOCKING_ENFORCEMENT" && "$file" != "$BLOCKING_GUARD" \
    && "$file" != "$MENUBAR_HOST" ]]; then
    echo "Unreviewed application relaunch boundary: $match" >&2
    failed=true
  fi
done < <(grep -R -nE --include='*.swift' 'NSWorkspace\.shared\.openApplication\(' "$ROOT_DIR/Sources" || true)
# The freeze shield can open only a member-selected retained app resolved by bundle identity.
if [[ -f "$BLOCKING_ENFORCEMENT" ]]; then
  for fragment in 'private func openAllowed(_ app: BlockAppRule)' \
    'freeze?.allowedApps.contains(where: { $0.bundleIdentifier == app.bundleIdentifier }) == true' \
    'NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier)' \
    'NSWorkspace.shared.openApplication(at: url, configuration: config)'; do
    if ! grep -Fq "$fragment" "$BLOCKING_ENFORCEMENT"; then
      echo "Blocking allowed-app launch boundary is missing: $fragment" >&2; failed=true
    fi
  done
  if [[ "$(grep -c 'NSWorkspace.shared.openApplication(' "$BLOCKING_ENFORCEMENT")" != 1 ]]; then
    echo "Blocking added an unreviewed application launcher." >&2; failed=true
  fi
fi

for required_fragment in \
  'bundle.bundleIdentifier == ProductIdentity.bundleIdentifier' \
  'child.executableURL = helper' \
  'Contents/MacOS/goalong-relauncher' \
  'helper.resolvingSymlinksInPath() == helper.standardizedFileURL' \
  'child.environment = inherited.filter' \
  'Data("READY\n".utf8)' \
  'private var finished = false'; do
  if ! grep -Fq "$required_fragment" "$PERMISSION_RECOVERY"; then
    echo "Permission relaunch handshake invariant is missing: $required_fragment" >&2
    failed=true
  fi
done
for required_fragment in \
  'getppid() == parentPID' \
  'parent.bundleURL?.resolvingSymlinksInPath() == appURL' \
  'abs(launchDate.timeIntervalSince1970 - launched) < 0.01' \
  'DispatchSource.makeProcessSource(identifier: parentPID, eventMask: .exit' \
  'configuration.createsNewApplicationInstance = false' \
  'NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)' \
  'exitWatch.activate()'; do
  if ! grep -Fq "$required_fragment" "$RELAUNCHER"; then
    echo "One-shot relaunch confinement invariant is missing: $required_fragment" >&2
    failed=true
  fi
done
if grep -nE 'tccutil|SecItem|SecTrust|CGRequest|AXIsProcessTrustedWithOptions|\.set\(.*enabled:' "$PERMISSION_RECOVERY" "$RELAUNCHER"; then
  echo "Permission recovery must not grant access, change trust, or enable recording." >&2
  failed=true
fi
if [[ -f "$BLOCKING_GUARD" ]]; then
  for fragment in 'NSWorkspace.shared.openApplication(at: bundle.appURL, configuration: configuration)' \
    'configuration.activates = false' 'configuration.createsNewApplicationInstance = false' \
    'configuration.promptsUserIfNeeded = false' 'configuration.arguments = [GuardIdentity.relaunchArgument]'; do
    if ! grep -Fq "$fragment" "$BLOCKING_GUARD"; then
      echo "Blocking guard relaunch confinement invariant is missing: $fragment" >&2; failed=true
    fi
  done
  if [[ "$(grep -c 'NSWorkspace.shared.openApplication(' "$BLOCKING_GUARD")" != 1 ]]; then
    echo "The blocking guard added an unreviewed application launcher." >&2; failed=true
  fi
  if grep -R -nE 'Process\(|URLSession|NSApplication\.shared|kill\([^,]*, *SIG(KILL|TERM)' "$BLOCKING_GUARD" "$ROOT_DIR/Sources/GoalongGuardCore"; then
    echo "The blocking guard must not run commands, use the network, become an app or stop processes." >&2; failed=true
  fi
fi
if [[ -f "$MENUBAR_HOST" ]]; then
  for fragment in 'guard let url = Self.helperURL(appURL: appURL, hostID: hostID) else' \
    'Bundle(url: url)?.bundleIdentifier == MenuBarRelay.helperBundleID(host: hostID)' \
    'configuration.activates = false' 'configuration.createsNewApplicationInstance = false' \
    'configuration.promptsUserIfNeeded = false' \
    'NSWorkspace.shared.openApplication(at: url, configuration: configuration)'; do
    if ! grep -Fq "$fragment" "$MENUBAR_HOST"; then
      echo "Menu bar helper launch confinement invariant is missing: $fragment" >&2; failed=true
    fi
  done
  if [[ "$(grep -c 'NSWorkspace.shared.openApplication(' "$MENUBAR_HOST")" != 1 ]]; then
    echo "The menu bar helper host added an unreviewed application launcher." >&2; failed=true
  fi
fi
if [[ -d "$MENUBAR_HELPER_DIR" ]]; then
  # The helper only draws what the app sends and hands clicks back: no command, network, launch,
  # file write, history or permission API.
  if grep -R -nE 'Process\(|URLSession|openApplication|NSWorkspace|FileManager|write\(to|tccutil|SecItem|CGRequest|AXIsProcessTrusted|CGPreflight|SCShareableContent|AVCapture|kill\(|LocalHistory' \
    "$MENUBAR_HELPER_DIR" "$MENUBAR_RELAY_DIR"; then
    echo "The menu bar helper must not run commands, use the network, open apps, write files or touch permissions." >&2
    failed=true
  fi
fi
if [[ -f "$GUARD_CLIENT" ]]; then
  if [[ "$(grep -c 'Process()' "$GUARD_CLIENT")" != 1 ]] \
    || ! grep -Fq 'process.executableURL = URL(fileURLWithPath: "/bin/launchctl")' "$GUARD_CLIENT" \
    || ! grep -Fq 'process.arguments = ["kickstart", "gui/\(getuid())/\(label)"]' "$GUARD_CLIENT"; then
    echo "The guard client may only run /bin/launchctl kickstart (without -k) on its own agent." >&2; failed=true
  fi
fi
if [[ -f "$PERSO_SELF_UPDATE" ]]; then
  # make perso self-update: one Process, only the staged bundle's own relauncher, perso builds only.
  if [[ "$(grep -c 'Process()' "$PERSO_SELF_UPDATE")" != 1 ]] \
    || ! grep -Fq 'let helper = staged.appendingPathComponent("Contents/MacOS/goalong-relauncher")' "$PERSO_SELF_UPDATE" \
    || ! grep -Fq 'PersoSignature.check(candidate: staged, reference: reference)' "$PERSO_SELF_UPDATE" \
    || ! grep -Fq '#if GOALONG_PERSO' "$PERSO_SELF_UPDATE" \
    || grep -nE 'URLSession|NSWorkspace|openApplication|/bin/' "$PERSO_SELF_UPDATE"; then
    echo "The perso self-update may only start the verified staged relauncher, in perso builds." >&2; failed=true
  fi
fi
if [[ -f "$PHONE_LINK_TAILSCALE" ]]; then
  # T-c1 J: one Process, the Tailscale app's own CLI, four fixed argument lists (status, serve status, serve --bg
  # --https=<port> <link>, serve --https=<port> off), only on the member's click. Never Funnel, never a shell.
  if [[ "$(grep -c 'Process()' "$PHONE_LINK_TAILSCALE")" != 1 ]] \
    || ! grep -Fq 'static let executable = "/Applications/Tailscale.app/Contents/MacOS/tailscale"' "$PHONE_LINK_TAILSCALE" \
    || ! grep -Fq 'process.executableURL = URL(fileURLWithPath: executable)' "$PHONE_LINK_TAILSCALE" \
    || ! grep -Fq '["serve", "--bg", "--https=\(httpsPort)", target]' "$PHONE_LINK_TAILSCALE" \
    || ! grep -Fq '["serve", "--https=\(httpsPort)", "off"]' "$PHONE_LINK_TAILSCALE" \
    || grep -nE '"funnel|"reset|"set-config|"advertise|"clear|run\(\[|URLSession|NSWorkspace' "$PHONE_LINK_TAILSCALE" \
    || [[ "$(grep -cE 'await run\(Self\.(statusArguments|serveStatusArguments|enableArguments|disableArguments)' "$PHONE_LINK_TAILSCALE")" != "$(grep -cE 'await run\(' "$PHONE_LINK_TAILSCALE")" ]]; then
    echo "The phone link may only run the Tailscale CLI's fixed serve commands (tailnet HTTPS, never Funnel)." >&2; failed=true
  fi
fi
if grep -R -nE 'Process\(|URLSession|AppPaths|NSApplication\.shared|capability-consent' "$ROOT_DIR/Sources/GoalongRelauncher"; then
  echo "The one-shot relauncher must not execute commands, open history, or become the app." >&2
  failed=true
fi

# The deprecated LocalHistory-derived Screen Time approximation must not return.
if [[ -e "$ROOT_DIR/Sources/LocalHistoryApp/AppleScreenTime/LiveMacScreenTimeSource.swift" ]]; then
  echo "Deprecated LocalHistory-derived Screen Time source is still present." >&2
  failed=true
fi

# Agent Activity is a direct, read-only view over provider-owned histories. Runtime code must
# never regain the old versioned vault or another transcript/payload persistence path. Tests and
# migration documentation are intentionally outside these roots so they can name legacy behavior.
LEGACY_AGENT_ACTIVITY_IDENTIFIERS='captureFullContents|keepEveryVersion|blobsDirectory|manifestsDirectory|materializedDirectory|AgentHookInboxWriter'
if grep -R -nE --include='*.swift' "$LEGACY_AGENT_ACTIVITY_IDENTIFIERS" "${AGENT_ACTIVITY_RUNTIME_ROOTS[@]}"; then
  echo "Legacy Agent Activity content-vault mechanism found in runtime source." >&2
  failed=true
fi

AGENT_ACTIVITY_STORAGE_FILES=(
  "$AGENT_ACTIVITY_SOURCE_ROOT/ActivityStore.swift"
  "$AGENT_ACTIVITY_SOURCE_ROOT/HookInbox.swift"
)
AGENT_ACTIVITY_CONTENT_PATHS='"(blobs?|manifests?|materialized|hook-inbox|snapshots?|versions?|transcripts?|payloads?|contents?|bodies|messages?)"'
if grep -nE "$AGENT_ACTIVITY_CONTENT_PATHS" "${AGENT_ACTIVITY_STORAGE_FILES[@]}"; then
  echo "Agent Activity runtime declares a transcript/content storage path." >&2
  failed=true
fi

# Treat write-capable APIs as an allow-listed boundary, not merely as a list of old
# vault names. A renamed transcript archive must fail this audit unless its writer is
# deliberately reviewed and added here. ActivityStore is limited below to the v2
# metadata files, HookInbox to bounded wake-up signals, and IntegrationInstaller to
# provider hook configuration (never provider history).
AGENT_ACTIVITY_APPROVED_WRITERS=(
  "$AGENT_ACTIVITY_SOURCE_ROOT/ActivityStore.swift"
  "$AGENT_ACTIVITY_SOURCE_ROOT/HookInbox.swift"
  "$AGENT_ACTIVITY_SOURCE_ROOT/IntegrationInstaller.swift"
)
AGENT_ACTIVITY_WRITE_APIS='\.write\(to:|FileHandle\(forWritingTo:|FileHandle\(forUpdating:|createFile\(|copyItem\(|moveItem\(|replaceItem|removeItem\(|O_WRONLY|O_RDWR|O_CREAT|sqlite3_exec|SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE|INSERT[[:space:]]|UPDATE[[:space:]]|DELETE[[:space:]]|VACUUM'
while IFS= read -r match; do
  file="${match%%:*}"
  approved=false
  for writer in "${AGENT_ACTIVITY_APPROVED_WRITERS[@]}"; do
    if [[ "$file" == "$writer" ]]; then
      approved=true
      break
    fi
  done
  if [[ "$approved" != true ]]; then
    echo "Unexpected Agent Activity write-capable API outside the reviewed writers: $match" >&2
    failed=true
  fi
done < <(grep -R -nE --include='*.swift' "$AGENT_ACTIVITY_WRITE_APIS" "${AGENT_ACTIVITY_RUNTIME_ROOTS[@]}" || true)

if [[ -f "$AGENT_ACTIVITY_SOURCE_ROOT/ActivityStore.swift" ]]; then
  for required_fragment in \
    'appendingPathComponent("configuration.json"' \
    'appendingPathComponent("index.json"' \
    'appendingPathComponent("signals"'; do
    if ! grep -Fq "$required_fragment" "$AGENT_ACTIVITY_SOURCE_ROOT/ActivityStore.swift"; then
      echo "Agent Activity metadata-store path invariant is missing: $required_fragment" >&2
      failed=true
    fi
  done
  while IFS= read -r match; do
    if [[ "$match" != *'appendingPathComponent("configuration.json"'* \
      && "$match" != *'appendingPathComponent("index.json"'* \
      && "$match" != *'appendingPathComponent("signals"'* \
      && "$match" != *'appendingPathComponent("\(provider.rawValue).json"'* ]]; then
      echo "Unreviewed Agent Activity metadata-store path: $match" >&2
      failed=true
    fi
  done < <(grep -n 'appendingPathComponent(' "$AGENT_ACTIVITY_SOURCE_ROOT/ActivityStore.swift" || true)
fi

if [[ -f "$AGENT_ACTIVITY_SOURCE_ROOT/HookInbox.swift" ]]; then
  if ! grep -Fq 'maximumSignalFileBytes = 16 * 1_024' "$AGENT_ACTIVITY_SOURCE_ROOT/HookInbox.swift" \
    || ! grep -Fq 'appendingPathComponent("signals"' "$AGENT_ACTIVITY_SOURCE_ROOT/HookInbox.swift"; then
    echo "Agent Activity hook writer is no longer limited to bounded signal metadata." >&2
    failed=true
  fi
  while IFS= read -r match; do
    if [[ "$match" != *'appendingPathComponent("signals"'* \
      && "$match" != *'appendingPathComponent(".writer.lock"'* \
      && "$match" != *'appendingPathComponent("\(provider.rawValue).json"'* ]]; then
      echo "Unreviewed Agent Activity signal-store path: $match" >&2
      failed=true
    fi
  done < <(grep -n 'appendingPathComponent(' "$AGENT_ACTIVITY_SOURCE_ROOT/HookInbox.swift" || true)
fi

# Direct readers, parsers and scanners may inspect original sources but must not write, copy,
# move, delete or mutate them. Persistence is limited to the reviewed metadata store and hook
# signal writer; provider integration configuration is reviewed separately.
AGENT_ACTIVITY_READ_ONLY_FILES=(
  "$AGENT_ACTIVITY_SOURCE_ROOT/SourceAdapters.swift"
  "$AGENT_ACTIVITY_SOURCE_ROOT/TranscriptParser.swift"
  "$AGENT_ACTIVITY_SOURCE_ROOT/Scanner.swift"
  "$AGENT_ACTIVITY_SOURCE_ROOT/Discovery.swift"
)
if grep -nE '\.write\(to:|FileHandle\(forWritingTo:|createFile\(|copyItem\(|moveItem\(|replaceItem|removeItem\(|sqlite3_exec|SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE|INSERT[[:space:]]|UPDATE[[:space:]]|DELETE[[:space:]]|VACUUM' "${AGENT_ACTIVITY_READ_ONLY_FILES[@]}"; then
  echo "Agent Activity direct-source analysis appears capable of mutating source storage." >&2
  failed=true
fi

# The two Codable index structures are the complete on-disk Agent Activity schema. Reject fields
# that could turn either of them into a transcript cache while allowing transient summaries.
if [[ -f "$AGENT_ACTIVITY_MODELS" ]]; then
  persisted_agent_index="$({
    awk '/public struct AgentSourceIndexEntry: Codable/{flag=1} /\/\/\/ An index entry paired with a non-persisted/{flag=0} flag{print}' "$AGENT_ACTIVITY_MODELS"
    awk '/public struct AgentActivityIndex: Codable/{flag=1} /public struct AgentActivityOverview:/{flag=0} flag{print}' "$AGENT_ACTIVITY_MODELS"
  })"
  if echo "$persisted_agent_index" | grep -nEi 'public var [[:alnum:]_]*(content|payload|transcript|body|messages?|excerpt|summary|commands?|tools?|touchedFiles|models?)[[:alnum:]_]*[[:space:]]*:'; then
    echo "Persisted Agent Activity index schema contains transcript-derived content." >&2
    failed=true
  fi
fi

# Daily Activity may project bounded user requests and final assistant replies transiently from
# each provider's original storage. The durable recap schema must remain a small derived
# five-line assessment, never the prompt, source excerpts, paths, transcript bodies or message
# collection.
if [[ -f "$AGENT_ACTIVITY_RECAP_CONTEXT" ]]; then
  for required_fragment in \
    'User-visible dialogue (transient; not persisted by Goalong)' \
    'Only user-authored requests and final assistant replies are included below.' \
    'The final five-line report must paraphrase rather than quote the dialogue.'; do
    if ! grep -Fq "$required_fragment" "$AGENT_ACTIVITY_RECAP_CONTEXT"; then
      echo "Transient Agent Activity recap boundary is missing: $required_fragment" >&2
      failed=true
    fi
  done
fi
if [[ -f "$AGENT_ACTIVITY_RECAP_RUNTIME" ]]; then
  persisted_recap_schema="$(awk '/struct ChatGPTDailyRecap: Codable/{flag=1} /enum ChatGPTRecapPersistence/{flag=0} flag{print}' "$AGENT_ACTIVITY_RECAP_RUNTIME")"
  if echo "$persisted_recap_schema" | grep -nEi 'let [[:alnum:]_]*(prompt|contextData|sourcePath|relativePath|transcript|body|messages?|excerpt|commands?|tools?|touchedFiles)[[:alnum:]_]*[[:space:]]*:'; then
    echo "Daily Activity persistence schema contains source or transcript content fields." >&2
    failed=true
  fi
  for required_fragment in \
    'summaryLines.count == ChatGPTDailyAssessment.requiredSummaryLineCount' \
    'static let maximumMarkdownBytes = 8 * 1_024' \
    'static let maximumJSONBytes = 64 * 1_024'; do
    if ! grep -Fq "$required_fragment" "$AGENT_ACTIVITY_RECAP_RUNTIME"; then
      echo "Bounded Daily Activity persistence invariant is missing: $required_fragment" >&2
      failed=true
    fi
  done
fi

# The retired ChatGPT export importer may clean up an old archive, but cannot read an export or
# create a normalized transcript archive. Daily analysis uses direct provider sources instead.
CHATGPT_HISTORY_STORE="$ROOT_DIR/Sources/LocalHistoryApp/ChatGPT/ChatGPTHistoryStore.swift"
if [[ ! -f "$CHATGPT_HISTORY_STORE" ]] \
  || ! grep -Fq 'throw ChatGPTHistoryStoreError.importsDisabled' "$CHATGPT_HISTORY_STORE" \
  || grep -Fq 'importConversations(' "$AGENT_ACTIVITY_RECAP_RUNTIME"; then
  echo "The retired ChatGPT transcript importer can still be reached or create a second vault." >&2
  failed=true
fi

# The one-time v2 migration may delete the retired vault only after normalizing recognized
# metadata. It must never byte-copy an arbitrary legacy index/configuration into the new store.
if [[ -f "$AGENT_ACTIVITY_MIGRATION" ]]; then
  for required_fragment in \
    'agent-activity-v2' \
    'migrateValidatedConfiguration(' \
    'migrateValidatedIndex(' \
    'migratedIndexJSONContainsOnlyMetadataKeys(' \
    'readRegularFileNoFollow(' \
    'isValidMigratedIndex(' \
    'validatePreparedAgentActivityStore(' \
    'removeRecognizableLegacyQuarantines(' \
    'maximumMigratedConfigurationBytes' \
    'maximumMigratedIndexBytes'; do
    if ! grep -Fq "$required_fragment" "$AGENT_ACTIVITY_MIGRATION"; then
      echo "Agent Activity v2 migration invariant is missing: $required_fragment" >&2
      failed=true
    fi
  done
  if grep -nE 'copyItem\(' "$AGENT_ACTIVITY_MIGRATION"; then
    echo "Agent Activity migration contains an unvalidated byte-copy path." >&2
    failed=true
  fi
  if grep -nE 'mergeMissingSignalFiles|migrateValidatedSignal|maximumMigratedSignalBytes' "$AGENT_ACTIVITY_MIGRATION"; then
    echo "Agent Activity migration must discard regenerable legacy hook signals instead of copying free-form event values." >&2
    failed=true
  fi
fi

# Provider-specific adapters and immutable-at-the-API-boundary SQLite access are mandatory.
# A non-empty OpenCode WAL is deferred: opening the main database with `immutable=1` is the only
# mode that has proven not to create or mutate SQLite sidecars during direct-source analysis.
if [[ ! -f "$AGENT_ACTIVITY_DIRECT_ADAPTER" ]]; then
  echo "Agent Activity direct-source adapter is missing." >&2
  failed=true
else
  for required_fragment in \
    'enum AgentDirectSourceReader' \
    'discoverCodex(' \
    'discoverClaude(' \
    'discoverOpenCode(' \
    'discoverGemini(' \
    'discoverCopilot(' \
    'case .codex:' \
    'case .claudeCode:' \
    'case .openCode:' \
    'case .gemini:' \
    'case .copilot:' \
    'SQLITE_OPEN_READONLY' \
    'SQLITE_OPEN_URI' \
    'mode=ro&immutable=1'; do
    if ! grep -Fq "$required_fragment" "$AGENT_ACTIVITY_DIRECT_ADAPTER"; then
      echo "Agent Activity direct-read invariant is missing: $required_fragment" >&2
      failed=true
    fi
  done
  if grep -nE 'SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE|sqlite3_exec|INSERT[[:space:]]|UPDATE[[:space:]]|DELETE[[:space:]]|VACUUM' "$AGENT_ACTIVITY_DIRECT_ADAPTER"; then
    echo "Agent Activity SQLite adapter is not strictly read-only." >&2
    failed=true
  fi
fi

# Audit only an explicitly supplied build artifact. This avoids treating an unrelated stale
# .build product as the current build while still letting CI and release workflows verify the
# linked binary: LOCALHISTORY_AUDIT_BINARY=/path/to/Goalong\ History.
if [[ -n "${LOCALHISTORY_AUDIT_BINARY:-}" ]]; then
  if [[ ! -f "$LOCALHISTORY_AUDIT_BINARY" || -L "$LOCALHISTORY_AUDIT_BINARY" || ! -r "$LOCALHISTORY_AUDIT_BINARY" ]]; then
    echo "LOCALHISTORY_AUDIT_BINARY is not a readable binary: $LOCALHISTORY_AUDIT_BINARY" >&2
    failed=true
  elif [[ ! -x /usr/bin/strings ]]; then
    echo "/usr/bin/strings is required to audit LOCALHISTORY_AUDIT_BINARY." >&2
    failed=true
  else
    STRINGS_AUDIT_OUTPUT="$(/usr/bin/mktemp "${TMPDIR:-/tmp}/goalong-history-strings.XXXXXX")"
    set +e
    /usr/bin/strings "$LOCALHISTORY_AUDIT_BINARY" \
      | /usr/bin/grep -nE "$LEGACY_AGENT_ACTIVITY_IDENTIFIERS" >"$STRINGS_AUDIT_OUTPUT"
    STRINGS_PIPELINE_STATUS=("${PIPESTATUS[@]}")
    set -e
    if [[ "${STRINGS_PIPELINE_STATUS[0]}" -ne 0 ]]; then
      echo "/usr/bin/strings failed while auditing LOCALHISTORY_AUDIT_BINARY." >&2
      failed=true
    elif [[ "${STRINGS_PIPELINE_STATUS[1]}" -eq 0 ]]; then
      /bin/cat "$STRINGS_AUDIT_OUTPUT"
      echo "Legacy Agent Activity content-vault marker found in the built binary." >&2
      failed=true
    elif [[ "${STRINGS_PIPELINE_STATUS[1]}" -ne 1 ]]; then
      echo "/usr/bin/grep failed while auditing LOCALHISTORY_AUDIT_BINARY." >&2
      failed=true
    fi
    /bin/rm -f -- "$STRINGS_AUDIT_OUTPUT"
  fi
fi

# Only the reviewed, exact-version Sparkle dependency may enter the updater supply chain.
if ! /usr/bin/python3 "$ROOT_DIR/scripts/audit_update_dependency.py"; then
  failed=true
fi
if ! grep -Fq 'capabilityConsents.isEnabled(.appleScreenTime)' "$ROOT_DIR/Sources/LocalHistoryApp/AppDelegate.swift" \
  || ! grep -Fq 'configureReadOnlyQueryServer()' "$ROOT_DIR/Sources/LocalHistoryApp/AppDelegate.swift" \
  || ! grep -Fq 'the CLI never reads Apple' "$ROOT_DIR/Sources/LocalHistoryQueryCLI/LocalHistoryQueryCLI.swift" \
  || ! grep -Fq 'capability: "aiConversations"' "$ROOT_DIR/Sources/LocalHistoryQueryCLI/LocalHistoryQueryCLI.swift" \
  || ! grep -Fq 'status: "consentRequired"' "$ROOT_DIR/Sources/LocalHistoryQueryCLI/LocalHistoryQueryCLI.swift"; then
  echo "A protected-source app/CLI consent boundary is missing." >&2
  failed=true
fi

# T-043 T1 (R282-8): preferences go through GoalongDefaults only. The app gets UserDefaults.standard there; a test or
# gallery process gets one throwaway suite, so no test reads or writes this Mac's real settings.
# R-286 F3: also refused: UserDefaults() and UserDefaults(suiteName: nil) (both the standard domain), `.standard`
# passed as a `defaults:`/`userDefaults:` argument or as `@AppStorage(…, store: .standard)`, any CFPreferences call,
# [[NSUserDefaults alloc] init], in .swift and Objective-C (.m/.h) files. Comments are removed before matching, with
# string literals kept intact ("https://…" no longer hides the rest of the line). Allowed on purpose: `@AppStorage`
# without `store:`. In the app it is the standard domain as before; in a test process the headless hook routes
# +standardUserDefaults (which @AppStorage uses) to the throwaway suite, and every test target links that hook.
# T-043 T1 tour 3: the hook also keeps every bare suite name (`UserDefaults(suiteName: "x-<UUID>")`) in the throwaway
# HOME. So `UserDefaults(suiteName:` / `initWithSuiteName:` is refused outside the test targets that link the hook (and
# GoalongDefaults.swift), and every .testTarget in Package.swift must depend on GoalongHeadlessTestSupport.
if ! python3 - "$ROOT_DIR" <<'PY'
import pathlib, re, sys
root = pathlib.Path(sys.argv[1])
hook = "GoalongHeadlessTestSupport"

def test_targets(package):
    """(name, path, dependencies text) of each .testTarget( … ) call, parentheses balanced, strings skipped."""
    found, start = [], 0
    while (start := package.find(".testTarget(", start)) >= 0:
        i, depth, string = start + len(".testTarget("), 1, False
        while i < len(package) and depth:
            c = package[i]
            if string:
                if c == "\\": i += 1
                elif c == '"': string = False
            elif c == '"': string = True
            elif c == "(": depth += 1
            elif c == ")": depth -= 1
            i += 1
        body = package[start:i]
        name = re.search(r'name\s*:\s*"([^"]+)"', body)
        path = re.search(r'path\s*:\s*"([^"]+)"', body)
        deps = re.search(r'dependencies\s*:\s*\[([^\]]*)\]', body)
        name = name.group(1) if name else "?"
        found.append((name, (path.group(1) if path else f"Tests/{name}").rstrip("/"), deps.group(1) if deps else ""))
        start = i
    return found

hooked, unhooked = [], []
for name, path, deps in test_targets((root / "Package.swift").read_text(encoding="utf-8")):
    (hooked if f'"{hook}"' in deps else unhooked).append(path)
    if f'"{hook}"' not in deps:
        print(f"Package.swift: testTarget {name} does not depend on {hook} (its tests would reach this Mac's preferences)", file=sys.stderr)
hooked.append(f"Tests/{hook}")
suite_pattern = re.compile(r"\bUserDefaults\s*\(\s*suiteName\s*:|\binitWithSuiteName\s*:")
allowed = {"Features/AppleScreenTime/Sources/GoalongDefaults.swift",
           "Tests/LocalHistoryAppTests/GoalongDefaultsIsolationTests.swift",
           "Tests/GoalongHeadlessTestSupport/GoalongHeadlessTestSupport.m"}
pattern = re.compile(r"UserDefaults\s*\.\s*standard\b|UserDefaults\??\s*=\s*\.standard\b|standardUserDefaults"
                     r"|UserDefaults\(\s*suiteName:\s*(GoalongBundleIdentity|Bundle\.main|\"ai\.goalong)"
                     r"|\bUserDefaults\s*\(\s*(suiteName\s*:\s*nil\s*)?\)"
                     r"|\b(defaults|userDefaults)\s*:\s*\.standard\b|@AppStorage\s*\([^)]*\bstore\s*:\s*\.standard\b"
                     r"|\bCFPreferences\w*|\[\s*\[\s*NSUserDefaults\s+alloc\s*\]\s*init\s*\]")

def without_comments(text):
    """Blanks // and /* */ comments, keeps string literals and newlines (line numbers stay right)."""
    out, i, n, string = [], 0, len(text), None
    while i < n:
        c = text[i]
        if string:
            out.append(c)
            if c == "\\" and i + 1 < n:
                out.append(text[i + 1]); i += 2; continue
            if string == '"' and c == "\n":
                string = None; i += 1; continue   # a one-line literal never spans lines (keeps a stray quote local)
            if text.startswith(string, i):
                out.append(text[i + 1:i + len(string)]); i += len(string); string = None; continue
            i += 1
        elif text.startswith('"""', i):
            out.append('"""'); i += 3; string = '"""'
        elif c == '"':
            out.append(c); i += 1; string = '"'
        elif text.startswith("//", i):
            while i < n and text[i] != "\n": i += 1
        elif text.startswith("/*", i):
            close = text.find("*/", i + 2)
            close = n if close < 0 else close + 2
            out.append("\n" * text.count("\n", i, close)); i = close
        else:
            out.append(c); i += 1
    return "".join(out)

bad = []
for folder in ("Sources", "Features", "Tests"):
    for path in sorted(p for p in (root / folder).rglob("*") if p.suffix in (".swift", ".m", ".h")):
        relative = path.relative_to(root).as_posix()
        if relative in allowed:
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        code = without_comments(text)
        lines = text.splitlines()
        for match in pattern.finditer(code):
            number = code.count("\n", 0, match.start()) + 1
            bad.append(f"{relative}:{number}: {lines[number - 1].strip() if number <= len(lines) else match.group(0)}")
for folder in ("Sources", "Features", "Tests"):
    for path in sorted(p for p in (root / folder).rglob("*") if p.suffix in (".swift", ".m", ".h")):
        relative = path.relative_to(root).as_posix()
        if relative == "Features/AppleScreenTime/Sources/GoalongDefaults.swift":
            continue
        if any(relative.startswith(target + "/") for target in hooked):
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        code = without_comments(text)
        lines = text.splitlines()
        for match in suite_pattern.finditer(code):
            number = code.count("\n", 0, match.start()) + 1
            bad.append(f"{relative}:{number}: suite outside the hooked test targets: {lines[number - 1].strip() if number <= len(lines) else match.group(0)}")
for entry in bad:
    print(entry, file=sys.stderr)
sys.exit(1 if bad or unhooked else 0)
PY
then
  echo "Preferences outside GoalongDefaults (use GoalongDefaults.standard: tests must never reach this Mac's settings)." >&2
  failed=true
fi

# R14b: a view reads a dashboard store only through the store it observes. `model.<store>.<x>` in a view would read
# a value without observing it, so the view would stay frozen when the value changes. Only the model, the stores and
# the app shell (which own them) may reach a store through another object; a store kept in a view is observed.
# Every way to write such a read is caught: `self.model.<store>.<x>`, a line break before `.<x>`, `(model.<store>).<x>`
# and a local alias of the store (allowed only in an `init`, to seed a value once, or in a file that observes the
# store). The other observable objects of the model (the conversations runtime, the profile studio) follow the same
# rule for their values; calling one of their methods is an action, not a read. The examples below must be caught
# (or pass): the rule checks itself before it checks the sources.
if ! python3 - "$ROOT_DIR" <<'PY'
import pathlib, re, sys
root = pathlib.Path(sys.argv[1])
owners = {"DashboardStores.swift", "AppDelegate.swift", "DashboardWindowController.swift"}
STORE_TYPES = {"navigation": "DashboardNavigation", "runtime": "DashboardRuntimeState", "snapshot": "DashboardSnapshotStore",
               "settings": "DashboardSettingsState", "alert": "DashboardAlertCenter", "device": "DashboardDeviceState"}
K = r"(?:" + "|".join(STORE_TYPES) + r")Store"
CHAIN = r"(?:\w+\??\s*\.\s*)+"
through = re.compile(r"(?<![\w$])(?!self\b)\w+\??\s*\.\s*" + K + r"\??\s*\.\s*\$?[A-Za-z_]")
parenthesized = re.compile(r"\(\s*" + CHAIN + K + r"\??\s*\)\??\s*\.\s*\$?[A-Za-z_]")
alias = re.compile(r"(?:\b(?:let|var)\s+|,\s*)(\w+)\s*=\s*" + CHAIN + r"(" + "|".join(STORE_TYPES) + r")Store\b(?!\s*\??\s*[.(])")
other = re.compile(r"(?<![\w$])(?!self\b)\w+\??\s*\.\s*(?:agentActivityRuntime|profileStudio)\??\s*\.\s*(?!\w+\s*\()\$?[A-Za-z_]\w*")
kept = re.compile(r"^[ \t]*(?:(?:private|fileprivate|internal)(?:\(set\))?[ \t]+)*(?:let|var)[ \t]+\w+[ \t]*:[ \t]*"
                  r"(?:" + "|".join(STORE_TYPES.values()) + r")\b[^\n]*$", re.M)
scope = re.compile(r"\binit\s*[(<]|\bfunc\s+\w|\bvar\s+\w+\s*:[^\n=]*\{")
# Read once when the task starts (its id is the day and the lanes, as before R14b), not in the body.
allowed = {("GoalongAnalyticsPage.swift", "model.agentActivityRuntime.overview")}

def without_comments(text):
    text = re.sub(r"/\*.*?\*/", lambda m: "\n" * m.group(0).count("\n"), text, flags=re.S)
    return re.sub(r"//[^\n]*", "", text)

def findings(name, code):
    lines, found = code.splitlines(), []
    def line(match): return code.count("\n", 0, match.start()) + 1
    for rule, label in [(through, "store read without observing it"), (parenthesized, "store read without observing it"),
                        (other, "model object read without observing it")]:
        for match in rule.finditer(code):
            text = re.sub(r"\s+", "", match.group(0))
            if (name, text) not in allowed:
                found.append((line(match), f"{label}: {text}"))
    for match in alias.finditer(code):
        scopes = list(scope.finditer(code, 0, match.start()))
        in_init = bool(scopes) and scopes[-1].group(0).startswith("init")
        observed = re.search(r"@(?:ObservedObject|StateObject|EnvironmentObject)\s+(?:(?:private|fileprivate|internal)\s+)?var\s+\w+\s*:\s*"
                             + STORE_TYPES[match.group(2)] + r"\b", code)
        if not in_init and not observed:
            found.append((line(match), f"store alias without observing it: {match.group(0).strip(', ')}"))
    for match in kept.finditer(code):
        number = line(match)
        previous = lines[number - 2].strip() if number > 1 else ""
        if not re.fullmatch(r"@(ObservedObject|StateObject|EnvironmentObject)", previous):  # wrapper on the line above
            found.append((number, f"store kept without @ObservedObject: {lines[number - 1].strip()}"))
    return found

VIEW = "struct Sample: View {\n    let model: DashboardViewModel\n    @ObservedObject var runtimeStore: DashboardRuntimeState\n%s\n}\n"
caught = {
    "self.model": "    var body: some View { Text(self.model.navigationStore.selectedDay.description) }",
    "line break": "    var body: some View {\n        Text(model.snapshotStore\n            .snapshot.day.description)\n    }",
    "parentheses": "    var body: some View { Text((model.snapshotStore).snapshot.day.description) }",
    "local alias": "    var body: some View {\n        let navigation = model.navigationStore\n        return Text(navigation.selectedDay.description)\n    }",
    "model object": "    var body: some View { Text(\"\\(model.agentActivityRuntime.configuration.watchedFolders.count)\") }",
}
passing = {
    "observed": "    var body: some View { Text(runtimeStore.runtime.title) }",
    "init seed": "    @State var day: Date\n    init(model: DashboardViewModel) {\n        self.model = model\n        let navigation = model.navigationStore\n"
                 "        _runtimeStore = ObservedObject(wrappedValue: model.runtimeStore)\n        _day = State(initialValue: navigation.selectedDay)\n    }",
    "action": "    var body: some View { Button(\"Lire\") { model.agentActivityRuntime.scanNow() } }",
    "self": "    var body: some View { Text(self.runtimeStore.runtime.title) }",
}
broken = [f"self-test: the {case} example is not caught" for case, body in caught.items() if not findings("Sample.swift", VIEW % body)]
broken += [f"self-test: the {case} example is caught: {findings('Sample.swift', VIEW % body)}"
           for case, body in passing.items() if findings("Sample.swift", VIEW % body)]
if broken:
    print("\n".join(broken), file=sys.stderr)
    sys.exit(1)

bad = []
for path in sorted((root / "Sources").rglob("*.swift")):
    name = path.name
    if name in owners or name.startswith("DashboardViewModel"):
        continue
    code = without_comments(path.read_text(encoding="utf-8", errors="replace"))
    lines = code.splitlines()
    for number, message in findings(name, code):
        bad.append(f"{path.relative_to(root)}:{number}: {message} ({lines[number - 1].strip()})")
for entry in bad:
    print(entry, file=sys.stderr)
sys.exit(1 if bad else 0)
PY
then
  echo "Dashboard store read without observing it (R14b: observe the store with @ObservedObject, set from model.<store> in init)." >&2
  failed=true
fi

if [[ "$failed" == true ]]; then
  echo "Privacy-boundary audit failed. Review the matches above." >&2
  exit 1
fi

echo "Privacy-boundary audit passed: sensitive capture APIs remain prohibited; Apple Screen Time and Agent Activity sources remain direct-read and read-only; the CLI cannot bypass Goalong consent; Agent Activity persists only bounded metadata; Process execution is confined to the fixed Codex bridge, bundled one-shot self-relauncher, confirmed single-service Goalong permission reset and same-executable Braise restoration guardian; public gamma APIs are confined to the Braise driver; private DisplayServices brightness is confined to the brightness-lock driver; output-only Ambiance audio is confined to one file with microphone APIs and rights prohibited everywhere; first-party networking is confined to confirmed website pairing, reviewed sends, separately consented bounded Jev classification and explicit pinned Ambiance pack downloads; the only listener is the opt-in phone link on its exact Tailscale address, and on its exact private Wi-Fi address with pinned TLS by a second switch (loopback in Goalong Dev only); retired uploaders remain absent; the only remote Swift dependency is exact-pinned Sparkle for signed, user-approved updates."
