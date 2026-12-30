#!/usr/bin/env python3
"""Generate auditable capability, SBOM, and release manifests from a built app."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import plistlib
import stat
import subprocess
from datetime import datetime, timezone
from pathlib import Path
from typing import Any
from update_policy import manifest_policy


SCHEMA_VERSION = 1
FORBIDDEN_LOCAL_ENTITLEMENTS = {
    "com.apple.security.device.audio-input",
    "com.apple.security.device.microphone",
    "com.apple.security.network.client",
    "com.apple.security.network.server",
    "com.apple.security.automation.apple-events",
    "com.apple.security.cs.disable-library-validation",
    "com.apple.security.get-task-allow",
}
PHONE_LINK_ROUTES = ["POST /v1/pair", "GET /v1/status", "GET /v1/today", "GET /v1/block-lists", "POST /v1/device-usage",
                     "POST /v1/requests", "GET /v1/requests/<id>", "POST /v1/requests/<id>/cancel", "GET /v1/plan", "POST /v1/unpair",
                     "GET /v1/passwords"]
# T-c1 MP: the phone asks the same password as the Mac; see docs/NETWORK.md « Same password as on the Mac ».
PHONE_LINK_PASSWORDS = {
    "route": "GET /v1/passwords",
    "gives": "mac-stored-pbkdf2-sha256-verifiers-salt-hash-iterations-general-and-named",
    "never": "password-tries-or-waits",
    "browsers": "refused",
    "releaseCheck": "running-blocks-own-password-two-passwords-at-once-refused",
    "risk": "stolen-linked-phone-allows-offline-guessing",
}
# T-c1 M: a list change asked from a phone, accepted on the Mac; see docs/NETWORK.md « Phone link ».
PHONE_LINK_LIST_EDITS = {
    "route": "POST /v1/requests kind=change",
    "changes": ["addRange", "removeRange", "setQuota"],
    "path": "same-as-goalong-block-list-put-ask",
    "hardening": "applied-at-once-when-the-app-allows-it",
    "weakening": "mac-window-password-typed-on-the-mac-300-seconds",
    "passwordFromPhone": "refused",
    "lockedRanges": "never-weakened-never-created-from-a-phone",
    "runningBlock": "never-weakened-never-lifted",
    "windows": "one-at-a-time-60-seconds-after-a-refusal-6-per-hour-shared-with-agents",
    "requestStorage": "memory-only-one-hour-own-device-only",
}
# T-mobile D1: the phone app's pages and actions; see docs/NETWORK.md « The phone app (v2) ». D2-D4 add their routes here.
PHONE_LINK_V2 = {
    "routes": ["GET /v2/now", "GET /v2/home", "GET /v2/calendar", "GET /v2/goals", "GET /v2/habits", "GET /v2/journal", "GET /v2/trends",
               "GET /v2/blocking", "GET /v2/focus", "GET /v2/checkins", "GET /v2/settings", "POST /v2/actions"],
    "defaultForEveryDevice": "denied-until-allowed-on-the-mac-per-device",
    "browsers": "refused",
    "sharingSwitches": {"journal": True, "checkins": True, "health": False},
    "actions": ["action.undo", "block.start", "checkin.save", "focus.extend", "focus.outcome", "focus.pause",
                "focus.resume", "focus.start", "focus.stop", "goal.action", "goal.add", "goal.status",
                "goal.update", "goal.value", "habit.delete", "habit.save", "habit.set", "note.add", "note.put",
                "otto.answer", "pause.end", "plan.add", "plan.finish", "plan.place", "plan.remove", "plan.update",
                "run.add", "run.remove", "work.correct"],
    "actionJournal": "local-0600-file-8-days-500-per-device-same-id-same-answer",
    "passwordFromPhone": "refused",
    "lockedBlocks": "never-weakened-never-lifted",
    "neverSent": "window-titles-page-addresses-typed-or-read-text-passwords-file-paths",
}
# T-c1 H: the web page the link serves itself (no data, no token).
PHONE_LINK_WEB_FILES = ["GET /", "GET /manifest.webmanifest", "GET /icon.svg", "GET /apple-touch-icon.png"]
TRANSPORT_MARKERS = {
    "codexAppServer": b"app-server",
    "managedOAuth": b"account/login/start",
    "commitmentUploader": b"The commitment endpoint URL is invalid.",
    "siteSubmission": b"/api/goalong/v1/import",
    "jevClassification": b"https://api.typesafe.ai/v1/systemone",
    "sparkleUpdater": b"SPUStandardUpdaterController",
}


def run(*args: str, cwd: Path | None = None) -> subprocess.CompletedProcess[bytes]:
    return subprocess.run(
        args,
        cwd=str(cwd) if cwd else None,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def tree_digest(path: Path) -> str:
    digest = hashlib.sha256()
    for candidate in sorted(path.rglob("*"), key=lambda value: value.as_posix()):
        relative = candidate.relative_to(path).as_posix().encode("utf-8")
        metadata = candidate.lstat()
        digest.update(len(relative).to_bytes(4, "big"))
        digest.update(relative)
        digest.update(stat.S_IMODE(metadata.st_mode).to_bytes(4, "big"))
        if candidate.is_symlink():
            target = os.readlink(candidate).encode("utf-8")
            digest.update(b"L")
            digest.update(len(target).to_bytes(4, "big"))
            digest.update(target)
        elif candidate.is_file():
            digest.update(b"F")
            digest.update(bytes.fromhex(sha256_file(candidate)))
        elif candidate.is_dir():
            digest.update(b"D")
    return digest.hexdigest()


def git_value(root: Path, *args: str) -> str | None:
    result = run("/usr/bin/git", *args, cwd=root)
    if result.returncode != 0:
        return None
    value = result.stdout.decode("utf-8", "replace").strip()
    return value or None


def parse_codesign_metadata(path: Path) -> dict[str, Any]:
    details = run("/usr/bin/codesign", "-d", "--verbose=4", str(path))
    text = details.stderr.decode("utf-8", "replace")
    fields: dict[str, str] = {}
    authorities: list[str] = []
    for line in text.splitlines():
        if "=" not in line:
            continue
        key, value = line.split("=", 1)
        if key == "Authority":
            authorities.append(value)
        elif key in {"Identifier", "TeamIdentifier", "CDHash", "Signature", "CodeDirectory"}:
            fields[key] = value

    requirement_result = run("/usr/bin/codesign", "-d", "-r-", str(path))
    requirement = None
    if requirement_result.returncode == 0:
        # codesign prints the requirement to stdout and diagnostics to stderr.
        # Accept either stream, but never mistake Executable=... for a requirement.
        requirement = next((
            line.removeprefix("designated => ")
            for stream in (requirement_result.stdout, requirement_result.stderr)
            for line in stream.decode("utf-8", "replace").splitlines()
            if line.startswith("designated => ")
        ), None)

    entitlement_result = run("/usr/bin/codesign", "-d", "--entitlements", ":-", str(path))
    entitlements: dict[str, Any] = {}
    payload = entitlement_result.stdout
    if payload:
        try:
            decoded = plistlib.loads(payload)
            if isinstance(decoded, dict):
                entitlements = decoded
        except Exception:
            pass

    return {
        "identifier": fields.get("Identifier"),
        "teamIdentifier": fields.get("TeamIdentifier"),
        "codeDirectoryHash": fields.get("CDHash"),
        "signature": fields.get("Signature"),
        "authorities": authorities,
        "designatedRequirement": requirement or None,
        "entitlements": entitlements,
        "codesignInspectionSucceeded": details.returncode == 0,
    }


def linked_libraries(path: Path) -> list[str]:
    result = run("/usr/bin/otool", "-L", str(path))
    if result.returncode != 0:
        return []
    libraries: list[str] = []
    for line in result.stdout.decode("utf-8", "replace").splitlines()[1:]:
        value = line.strip().split(" (compatibility version", 1)[0]
        if value:
            libraries.append(value)
    return libraries


def executable_files(app: Path) -> list[Path]:
    roots = [
        app / "Contents" / "MacOS",
        app / "Contents" / "Frameworks",
        app / "Contents" / "Helpers" / "Goalong Menu Bar.app" / "Contents" / "MacOS",
    ]
    files: list[Path] = []
    for root in roots:
        if not root.exists():
            continue
        for path in root.rglob("*"):
            if path.is_symlink() or not path.is_file():
                continue
            if os.access(path, os.X_OK) or run("/usr/bin/file", "-b", str(path)).stdout.startswith(b"Mach-O"):
                files.append(path)
    return sorted(set(files), key=lambda value: value.as_posix())


def inspect_code(app: Path) -> tuple[list[dict[str, Any]], dict[str, bool]]:
    objects: list[dict[str, Any]] = []
    detected = {key: False for key in TRANSPORT_MARKERS}
    for path in executable_files(app):
        data = path.read_bytes()
        for key, marker in TRANSPORT_MARKERS.items():
            detected[key] = detected[key] or marker in data
        objects.append(
            {
                "path": path.relative_to(app).as_posix(),
                "sizeBytes": path.stat().st_size,
                "sha256": sha256_file(path),
                "linkedLibraries": linked_libraries(path),
                "codeSignature": parse_codesign_metadata(path),
            }
        )
    return objects, detected


def entitlement_strings(signatures: list[dict[str, Any]], key: str) -> list[str]:
    values: set[str] = set()
    for signature in signatures:
        value = (signature.get("entitlements") or {}).get(key)
        if isinstance(value, str):
            values.add(value)
        elif isinstance(value, list):
            values.update(item for item in value if isinstance(item, str))
    return sorted(values)


def load_resolved_dependencies(root: Path) -> list[dict[str, Any]]:
    path = root / "Package.resolved"
    if not path.exists():
        return []
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return []
    pins = value.get("pins") or value.get("object", {}).get("pins") or []
    dependencies: list[dict[str, Any]] = []
    for pin in pins:
        state = pin.get("state", {})
        dependencies.append(
            {
                "identity": pin.get("identity") or pin.get("package"),
                "location": pin.get("location") or pin.get("repositoryURL"),
                "version": state.get("version"),
                "revision": state.get("revision"),
            }
        )
    return sorted(dependencies, key=lambda item: str(item.get("identity")))


def capability_manifest(app: Path, edition: str, root: Path) -> dict[str, Any]:
    with (app / "Contents" / "Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    code_objects, detected = inspect_code(app)
    app_signature = parse_codesign_metadata(app)
    app_entitlements = app_signature.get("entitlements") or {}
    signatures = [app_signature] + [
        item.get("codeSignature") or {} for item in code_objects
    ]
    app_groups = entitlement_strings(
        signatures, "com.apple.security.application-groups"
    )
    mach_lookup_services = entitlement_strings(
        signatures, "com.apple.security.temporary-exception.mach-lookup.global-name"
    )
    mach_register_services = entitlement_strings(
        signatures, "com.apple.security.temporary-exception.mach-register.global-name"
    )
    xpc_services = sorted(
        candidate.relative_to(app).as_posix()
        for candidate in app.rglob("*.xpc")
        if candidate.is_dir() and not candidate.is_symlink()
    )
    frameworks = sorted(
        candidate.name
        for candidate in (app / "Contents" / "Frameworks").glob("*.framework")
    ) if (app / "Contents" / "Frameworks").exists() else []
    capability_states = {
        "singlePublicApplication": "present",
        "defaultCapabilityState": "data-access-off-update-checks-configurable",
        "explicitConsentRegistry": "present",
        "firstPartyNetworkTransport": "explicit-site-pairing-submission-and-opt-in-jev",
        "automaticUpdater": "sparkle-signed-user-approved-install",
        "managedChatGPTBridge": "explicit-consent-only",
        "directProviderSourceReaders": "present",
        "processExecution": "fixed-codex-app-server-sparkle-installer-and-self-relauncher-only",
        "fullDiskAccessIsolationService": "not-shipped",
        "osEnforcedNetworkSandbox": "not-enabled",
    }
    declared_network_destinations: list[dict[str, str]] = [
        {"purpose": "explicit-ambiance-pack-download", "destination": "https://github.com/blancmathis/goalong-history/releases/download/ambiance-packs-v1/{orchestra,textures}.tar; at most one redirect to HTTPS release-assets.githubusercontent.com:443", "source": "AmbiancePackDownloader after one explicit member action; GET with no member or Mac identifier"},
        {"purpose": "opt-in-jev-activity-classification", "destination": "https://api.typesafe.ai/v1/systemone", "source": "JevTransport after separate explicit consent; bounded recent context only"},
        {"purpose": "signed-software-updates", "destination": "fixed Community feed and immutable release archives on GitHub/CDN", "source": "pinned Sparkle; no activity data or system profile"},
        {"purpose": "explicit-website-pairing", "destination": "user-confirmed website origin", "source": "GoalongSitePairing after native confirmation"},
        {
            "purpose": "managed-ChatGPT-analysis-after-explicit-consent",
            "destination": "Codex app-server managed account transport",
            "source": "pinned SHA-256-verified Codex executable bundled in Contents/Helpers",
        },
        {
            "purpose": "explicit-selected-website-import",
            "destination": "user-configured HTTPS origin; HTTP loopback for development only",
            "source": "GoalongSiteSubmission after explicit send, consented Health send, or reviewed opt-in schedule",
        },
    ]
    return {
        "schemaVersion": SCHEMA_VERSION,
        "generatedAt": datetime.now(timezone.utc).isoformat(),
        "product": {
            "name": info.get("CFBundleDisplayName") or info.get("CFBundleName"),
            "bundleIdentifier": info.get("CFBundleIdentifier"),
            "version": info.get("CFBundleShortVersionString"),
            "build": info.get("CFBundleVersion"),
            "edition": info.get("GoalongBuildEdition"),
        },
        "blockingModule": {
            "defaultEnabled": False, "level": "standard-in-process",
            "sources": ["BlockingController.swift", "BlockingRules.swift", "BlockingPlus.swift", "BlockingStore.swift", "BlockingEnforcement.swift"],
            "observations": "existing ContextMonitor/AccessibilityEventMonitor; ephemeral host/path and configured keyword matches only; no retained title",
            "keywordTitleRead": "blocking sink only, active-list keywords, after private-window classification",
            "keywordPrivateTitleRead": False, "rawTitleRetention": False,
            "privateClassifierReadsWindowTitle": True,
            "historyIndependent": True, "privateURLRead": False, "network": False,
            "blockingPlus": {
                "reasonAndAttempts": "member reason and per-list daily totals; local only; no retained attempt targets",
                "attemptDedup": "in-memory per list/host or bundle identifier, 10 seconds; continuous veil is one event",
                "appTriggers": "existing workspace launch path and runningApplications, at most 5-second polling while configured; no new observer",
                "focusFilter": False, "nativeShortcuts": False,
                "earnedTime": "normally completed Concentration work phases only, excluding breaks; per-list daily cap and atomic session receipt",
                "jevOrAnalyticsExport": False,
            },
            "effects": ["terminate-listed-apps", "AX-close-tab-or-fixed-pid-command-W", "click-absorbing-panels", "kiosk-shield", "fixed-control-command-Q-lock-shortcut"],
            "store": {"directory": "Blocking", "file": "blocking.json", "directoryMode": "0700", "fileMode": "0600", "symlinks": "refused", "replace": "atomic"},
            "loginItem": "SMAppService.mainApp while locked; macOS approval may be required",
            "privilegedComponent": False, "forcedQuitProtection": False,
            "clockLimit": "forward wall-clock change across reboot cannot be detected",
        },
        "braise": {
            "defaultEnabled": False, "network": False, "newPermissions": [],
            "gammaSource": "BraiseGammaController.swift", "shortcutSource": "BraiseRuntime.swift",
            "effects": ["public-display-gamma-tables", "fixed-control-option-command-R-hotkey"],
            "hardwareBrightnessChanges": False, "contentCapture": False,
            "guardian": "same-executable-fixed-braise-guardian-arguments-stdin-EOF",
            "store": {"directory": "Braise", "file": "settings.json", "directoryMode": "0700", "fileMode": "0600"},
            "legacyImport": "first-explicit-enable-owner-only-bounded-read-only",
            "loginItem": "existing-Goalong-SMAppService-on-explicit-action",
        },
        "jevInterventions": {
            "defaultEnabled": False, "firstWarningSeconds": 15,
            "closeBehavior": "rearm-next-positive-window-preserve-duration-and-effects",
            "moveFromAppearance": 2, "defaultStageMinutes": [2, 5],
            "finalEffect": "dimAndRed", "popupActions": ["close"], "finalStagePersists": True,
            "maximumOpacityPercent": 40, "staleEffectsExpirySeconds": 30,
            "hardwareBrightnessChanges": False, "blocksInput": False,
            "timedBreakStopsRecorder": False,
        },
        "source": {
            "commit": git_value(root, "rev-parse", "HEAD"),
            "dirty": bool(git_value(root, "status", "--porcelain")),
        },
        "bundle": {
            "treeSha256": tree_digest(app),
            "sizeBytes": sum(path.stat().st_size for path in app.rglob("*") if path.is_file() and not path.is_symlink()),
            "frameworks": frameworks,
            "infoPlistNetworkAndUpdateKeys": sorted(
                key for key in info if key.startswith("SU") or key in {"NSAppTransportSecurity"}
            ),
            "privacyUsageDescriptions": {
                key: info[key]
                for key in ("NSAccessibilityUsageDescription", "NSInputMonitoringUsageDescription",
                            "NSCalendarsUsageDescription", "NSCalendarsFullAccessUsageDescription",
                            "NSRemindersUsageDescription", "NSRemindersFullAccessUsageDescription")
                if key in info
            },
            "expectedTCC": [
                {
                    "permission": "Accessibility",
                    "purpose": "foreground app, window and permitted interface context",
                    "usageDescriptionPresent": "NSAccessibilityUsageDescription" in info,
                },
                {
                    "permission": "Input Monitoring",
                    "purpose": "click, scroll and coarse keyboard activity",
                    "usageDescriptionPresent": "NSInputMonitoringUsageDescription" in info,
                },
                {
                    "permission": "Calendars",
                    "purpose": "explicitly enabled, read-only planned events",
                    "usageDescriptionPresent": "NSCalendarsFullAccessUsageDescription" in info,
                },
                {
                    "permission": "Reminders",
                    "purpose": "explicitly enabled, read-only completed and due reminders",
                    "usageDescriptionPresent": "NSRemindersFullAccessUsageDescription" in info,
                },
                {
                    "permission": "Full Disk Access",
                    "purpose": "read Apple Screen Time and enabled provider-owned local histories",
                    "usageDescriptionPresent": False,
                },
            ],
            "appGroups": app_groups,
            "machServices": {
                "lookup": mach_lookup_services,
                "register": mach_register_services,
            },
            "xpcServices": xpc_services,
            "codeSignature": app_signature,
        },
        "network": {
            "declaredDestinations": declared_network_destinations,
            # `make perso` (owner's local build, -DGOALONG_PERSO): absent from every published release.
            "ownerPersoBuilds": {
                "inPublicReleases": False,
                "compileFlag": "GOALONG_PERSO",
                "destination": "https://api.github.com/repos/blancmathis/goalong-history/",
                "method": "GET",
                "session": "ephemeral-no-cookies-cache-credentials",
                "sends": "perso commit, merge commits and a release tag (public identifiers only)",
            },
            "ambiancePacks": {
                "defaultEnabled": False,
                "remoteTransportImplemented": True,
                "destinations": [
                    "https://github.com/blancmathis/goalong-history/releases/download/ambiance-packs-v1/orchestra.tar",
                    "https://github.com/blancmathis/goalong-history/releases/download/ambiance-packs-v1/textures.tar",
                ],
                "redirectHost": "release-assets.githubusercontent.com",
                "redirectPort": 443,
                "maximumRedirects": 1,
                "method": "GET",
                "session": "ephemeral-no-cookies-cache-credentials-custom-headers",
                "initialQueryStrings": False,
                "appConstructedQueryStrings": False,
                "signedGitHubRedirects": "preserved-verbatim-on-the-single-allowed-redirect",
                "signedURLLoggedStoredOrShown": False,
                "releaseAvailability": "not-published-by-this-task",
                "localInstallOverride": "GOALONG_AMBIANCE_PACK_DIR",
                "integrity": "exact-byte-size-and-SHA256-before-atomic-install",
                "automaticDownloads": False,
            },
            "softwareUpdates": manifest_policy(info),
            "osEnforcedDeny": False,
            "jevClassification": {'trigger': 'explicit-jev-consent-and-computer-history', 'destination': 'https://api.typesafe.ai/v1/systemone', 'model': 'jev-1.13.0', 'method': 'POST', 'intervalSeconds': 15, 'windowSeconds': 15, 'consecutiveWarnings': 1, 'skipInactive': True, 'timedBreakSuspends': True, 'privateBrowsing': 'never-sent', 'requestMaximumBytes': 1600, 'acceptedInputTokensMaximum': 999, 'providerTokenizerKnown': False, 'responseMaximumBytes': 65536, 'resourceTimeoutSeconds': 12, 'redirects': 'refused', 'automaticRetry': False, 'authentication': 'user-owned-0600-api-key-file', 'payloadRetention': 'bounded-memory-only', 'extraVisibleText': 'separate-opt-in-with-existing-local-consent', 'workReference': 'explicitly-saved-800-byte-work-and-procrastination-criteria-owner-only', 'relevancePolicy': 'owner-work-and-procrastination-v4'},
            # T-c1: inbound phone link (« Liaison téléphone »), off by default; see docs/NETWORK.md.
            "phoneLink": {
                "direction": "inbound",
                "defaultEnabled": False,
                "trigger": "explicit-member-switch",
                "bindAddresses": ["tailscale-ipv4-100.64.0.0/10-on-utun"],
                "developmentOnlyBindAddresses": ["127.0.0.1"],
                "wildcardBind": False,
                "localWiFi": {
                    # T-c1 P: a second listener for a phone without Tailscale; see docs/NETWORK.md « Local Wi-Fi ».
                    "defaultEnabled": False,
                    "trigger": "explicit-member-switch-apart-from-the-link-switch",
                    "bindAddresses": ["rfc1918-ipv4-of-the-first-en-interface"],
                    "wildcardBind": False,
                    "port": 47735,
                    "developmentPort": 47736,
                    "transport": "TLS-1.2-or-later-HTTP/1.1-JSON",
                    "certificate": "self-signed-ecdsa-p256-10-years-made-on-the-mac",
                    "certificateKey": "login-keychain-non-extractable-never-exported",
                    "clientCheck": "android-app-pins-sha256-of-the-certificate-given-by-the-pairing-qr",
                    "peers": "rfc1918-only",
                    "browserRequests": "any-origin-refused",
                    "webPage": "not-served",
                    "routesTokensAndLimits": "same-as-the-tailscale-listener",
                },
                "port": 47731,
                "developmentPort": 47732,
                "transport": "HTTP/1.1-JSON-inside-Tailscale-WireGuard",
                "peers": "tailscale-100.64.0.0/10-only",
                "pairing": "single-use-8-symbol-code-600s-cancelled-after-5-failures",
                "authentication": "per-device-bearer-token-32-random-bytes",
                "tokenStorage": "sha256-only-0600-file",
                "requestBodyMaximumBytes": 2 * 1024 * 1024,
                "smallRequestBodyMaximumBytes": 8 * 1024,
                "connections": "16-open-4-per-address-10-seconds-except-the-https-proxy-own-address",
                "browserRequests": "refused-unless-origin-is-exactly-the-listeners-own-page-foreign-host-or-non-json-post-no-cors",
                "webPage": {
                    "files": PHONE_LINK_WEB_FILES,
                    "tokenRequired": False,
                    "holdsData": False,
                    "externalResources": False,
                    "contentSecurityPolicy": "default-src-none-inline-script-and-style-by-sha256-self-images-fetch-manifest-no-frames",
                    "clientTokenStorage": "browser-localStorage-of-the-page-origin-no-cookie-no-service-worker",
                    "passwordStorage": "never-sent-once-field-emptied",
                    "transportCheckedByPage": False,
                    # T-c1 J: optional HTTPS, only on the member's click; see docs/NETWORK.md « Web page over HTTPS ».
                    "https": {
                        "defaultEnabled": False,
                        "trigger": "explicit-member-button",
                        "mechanism": "tailscale-serve-tailnet-only-never-funnel",
                        "httpsPort": 47733,
                        "developmentHttpsPort": 47734,
                        "proxyTarget": "this-listener-on-the-tailscale-ipv4",
                        "commands": ["tailscale status --json", "tailscale serve status --json",
                                     "tailscale serve --bg --https=<port> http://<tailscale-ip>:<link-port>",
                                     "tailscale serve --https=<port> off"],
                        "otherServeEntries": "never-changed-checked-before-and-after",
                        "plainPageOnceEnabled": "moved-page-clears-plain-origin-storage-and-goes-to-https",
                        "plainOriginOnceEnabled": "refused",
                        "webDevicesLinkedOverHttp": "removed-on-enable",
                    },
                },
                "wrongPasswordsPerDevicePerDay": 5,
                "routes": PHONE_LINK_ROUTES,
                "writes": "own-device-usage-days-password-checked-releases-and-list-changes-accepted-on-the-mac",
                "releases": "pause-5-or-15-min-or-stop-once-password-lists-only-same-tries-and-waits-as-block-screen",
                "listEdits": PHONE_LINK_LIST_EDITS,
                "passwords": PHONE_LINK_PASSWORDS,
                "v2": PHONE_LINK_V2,
                "outboundRequests": False,
            },
            "sitePairing": {"trigger": "native-confirmed-goalong-history-link", "path": "/api/goalong/v1/native/pairing/claim", "method": "POST", "codeLifetimeSeconds": 300, "singleUse": True, "redirects": "refused", "responseMaximumBytes": 8192, "tokenStorage": "user-owned-0600-file", "activityDataSent": False},
            "siteSubmission": {
                "triggers": ["send-site", "native-reviewed-send-button", "native-consented-health-send-button", "native-reviewed-opt-in-schedule"],
                "automaticSync": "opt-in-previous-day-selected-hour-and-fields-app-open",
                "method": "POST",
                "path": "/api/goalong/v1/import",
                "transport": "HTTPS-or-development-loopback",
                "authentication": "user-owned-0600-upload-token-file",
                "redirects": "refused",
                "requestMaximumBytes": 2 * 1024 * 1024,
                "responseMaximumBytes": 64 * 1024,
                "resourceTimeoutSeconds": 30,
                "automaticRetry": False,
                "rawConversationBodies": False,
                "selectedContextExcerpts": "explicit-reviewed-bounded-opt-in", "localPathsInPayload": "possible-in-selected-context-or-owner-text",
                "verification": "unverified",
                "sharing": "managed-on-site",
            },
        },
        "dataAccess": {
            "readOnlyProviderRoots": [
                "Apple Screen Time private stores",
                "~/.codex",
                "~/.claude",
                "~/.cursor",
                "~/.local/share/opencode",
                "~/.gemini/tmp",
                "VS Code/Cursor workspace storage",
                "explicitly enabled custom provider folders",
                "explicitly selected Apple Health export.xml",
            ],
            "goalongOwnedWriteRoot": "~/Library/Application Support/LocalHistory",
            "userSelectedExportDestinations": True,
            "appleHealthImport": {
                "discovery": False, "sourceMutation": False, "rawXMLRetention": False,
                "archive": "health/YYYY-MM-DD.json", "directoryMode": "0700", "fileMode": "0600",
                "retention": "until-explicit-user-removal", "groups": ["sleep", "heart", "activity", "workouts"],
                "clinicalRecords": False, "gpsRoutes": False, "automaticSync": False,
            },
            "consentRegistry": "~/Library/Application Support/LocalHistory/capability-consent.json",
            "consentRegistryMode": "0600",
            "newInstallDefaults": {
                "ambiance": False,
                "computerHistory": False,
                "jevMonitoring": False,
                "appleScreenTime": False,
                "aiConversations": False,
                "chatGPTAnalysis": False,
                "websiteSubmission": False,
                "remoteVerification": False,
                "launchAtLogin": False,
                "phoneLink": False,
            },
            "enforcement": "reviewed source policy and runtime validation; not an App Sandbox path allowlist",
        },
        "ipc": {
            "protocolVersion": "goalong-readonly-unix-v1",
            "transport": "unix-domain-socket",
            "authentication": "same-user-filesystem-permissions",
            "runtimeDirectoryMode": "0700",
            "socketMode": "0600",
            "commands": ["screen-time"],
            "maximumRequestBytes": 4 * 1024,
            "maximumResponseBytes": 64 * 1024 * 1024,
            "persistsResponses": False,
            "authenticatedSensitiveReader": "not-shipped",
        },
        "capabilities": capability_states,
        "detectedBinaryMarkers": detected,
        "forbiddenLocalEntitlementsPresent": sorted(FORBIDDEN_LOCAL_ENTITLEMENTS.intersection(app_entitlements)),
        "codeObjects": code_objects,
        "limitations": [
            "This manifest inventories the built artifact; the separately published GitHub/Sigstore attestation binds artifact digests to CI provenance but does not prove source-to-binary reproducibility.",
            "Jev classification is opt-in remote inference, not a measurement of attention; its unpublished tokenizer/framing prevents a preflight exact token guarantee. Runtime reported input usage over 999 stops analysis.",
            "Absence of reviewed transport markers does not create an OS network sandbox.",
            "Sparkle authenticates feeds and archives, not an Apple identity. Community updates may require renewed macOS permissions. User approval is required for installation.",
            "Full Disk Access readers still run in the main process; a separately sandboxed reader is not shipped.",
            "The explicit-consent Codex process bridge is an emission path and remains part of the review surface.",
            "Explicit website sends emit only the selected bounded exchange fields; existing server-side sharing rules may disclose authorized dates and fields. This is not an authenticity verification system.",
        ],
    }


def spdx_manifest(app: Path, capabilities: dict[str, Any], root: Path) -> dict[str, Any]:
    product = capabilities["product"]
    dependencies = load_resolved_dependencies(root)
    packages: list[dict[str, Any]] = [
        {
            "SPDXID": "SPDXRef-GoalongHistory",
            "name": product["name"],
            "versionInfo": product["version"],
            "downloadLocation": "NOASSERTION",
            "filesAnalyzed": True,
            "licenseConcluded": "NOASSERTION",
            "licenseDeclared": "MIT",
            "copyrightText": "NOASSERTION",
            "checksums": [{"algorithm": "SHA256", "checksumValue": capabilities["bundle"]["treeSha256"]}],
        }
    ]
    relationships: list[dict[str, str]] = []
    for index, dependency in enumerate(dependencies, start=1):
        identifier = f"SPDXRef-Dependency-{index}"
        packages.append(
            {
                "SPDXID": identifier,
                "name": dependency.get("identity") or f"dependency-{index}",
                "versionInfo": dependency.get("version") or dependency.get("revision") or "NOASSERTION",
                "downloadLocation": dependency.get("location") or "NOASSERTION",
                "filesAnalyzed": False,
                "licenseConcluded": "NOASSERTION",
                "licenseDeclared": "NOASSERTION",
                "copyrightText": "NOASSERTION",
                "externalRefs": ([{
                    "referenceCategory": "PACKAGE-MANAGER",
                    "referenceType": "purl",
                    "referenceLocator": f"pkg:swift/{dependency.get('identity')}@{dependency.get('version')}",
                }] if dependency.get("identity") and dependency.get("version") else []),
            }
        )
        relationships.append(
            {
                "spdxElementId": "SPDXRef-GoalongHistory",
                "relationshipType": "DEPENDS_ON",
                "relatedSpdxElement": identifier,
            }
        )
    return {
        "spdxVersion": "SPDX-2.3",
        "dataLicense": "CC0-1.0",
        "SPDXID": "SPDXRef-DOCUMENT",
        "name": f"{product['name']}-{product['version']}-sbom",
        "documentNamespace": f"https://github.com/blancmathis/goalong-history/spdx/{capabilities['bundle']['treeSha256']}",
        "creationInfo": {
            "created": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "creators": ["Tool: Goalong-History-security-artifact-generator/1"],
        },
        "packages": packages,
        "relationships": relationships,
    }


def release_manifest(
    output: Path,
    app: Path,
    capabilities: dict[str, Any],
    include_release_artifacts: bool,
) -> dict[str, Any]:
    artifacts: list[dict[str, Any]] = [
        {
            "path": app.name,
            "kind": "app-bundle",
            "sizeBytes": capabilities["bundle"]["sizeBytes"],
            "sha256": capabilities["bundle"]["treeSha256"],
        }
    ]
    release_prefix = "Goalong-History-"
    always_included = {"security-capabilities.json", "sbom.spdx.json", "community-appcast.xml"}
    for path in sorted(output.iterdir(), key=lambda value: value.name):
        if path.name == "release-manifest.json":
            continue
        if path.resolve() == app:
            continue
        elif path.is_file() and not path.is_symlink() and (
            path.name in always_included
            or (include_release_artifacts and path.name.startswith(release_prefix))
        ):
            artifacts.append(
                {
                    "path": path.name,
                    "kind": path.suffix.lstrip(".") or "file",
                    "sizeBytes": path.stat().st_size,
                    "sha256": sha256_file(path),
                }
            )
    result = {
        "schemaVersion": SCHEMA_VERSION,
        "generatedAt": datetime.now(timezone.utc).isoformat(),
        "sourceCommit": capabilities["source"]["commit"],
        "sourceDirty": capabilities["source"]["dirty"],
        "product": capabilities["product"],
        "artifacts": artifacts,
    }
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    # Only the final inventory binds provenance: the build-time one runs before the appcast exists.
    if include_release_artifacts and os.environ.get("GITHUB_REF") == "refs/heads/main" and os.environ.get("GITHUB_WORKFLOW") == "Continuous Community macOS release":
        result["sourceTree"] = git_value(Path(__file__).resolve().parents[1], "rev-parse", "HEAD^{tree}")
        # The bundle embeds the source tree; the attestation binds main commit -> tree -> digests.
        if info.get("GoalongSourceRevision") != result["sourceTree"] or result["sourceDirty"]:
            raise ValueError("Final bundle provenance differs from the clean exact main tree")
        result["publisher"] = {"runId": int(os.environ["GITHUB_RUN_ID"]), "runAttempt": int(os.environ["GITHUB_RUN_ATTEMPT"])}
        binding = output / "prepared-binding.json"
        result["compilation"] = json.loads(binding.read_text()) if binding.exists() else {"compiledFromCommit": result["sourceCommit"]}
        import xml.etree.ElementTree as ET
        xml = ET.parse(output / "community-appcast.xml")
        enclosure = xml.find("./channel/item/enclosure")
        archive = next(a for a in artifacts if a["path"] == "Goalong-History-macOS-universal.zip")
        result["fullEnclosure"] = {"url": enclosure.attrib["url"], "sizeBytes": int(enclosure.attrib["length"]),
            "edSignature": enclosure.attrib["{http://www.andymatuschak.org/xml-namespaces/sparkle}edSignature"], "sha256": archive["sha256"]}
        if result["fullEnclosure"]["sizeBytes"] != archive["sizeBytes"]:
            raise ValueError("Enclosure and final archive size disagree")
    return result



def write_json(path: Path, value: dict[str, Any]) -> None:
    path.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", required=True, type=Path)
    parser.add_argument("--edition", required=True, choices=("unified",))
    parser.add_argument("--output-dir", required=True, type=Path)
    parser.add_argument("--source-root", type=Path, default=Path(__file__).resolve().parent.parent)
    parser.add_argument("--include-release-artifacts", action="store_true")
    args = parser.parse_args()

    app = args.app.resolve()
    output = args.output_dir.resolve()
    root = args.source_root.resolve()
    if not (app / "Contents" / "Info.plist").is_file():
        raise SystemExit(f"Incomplete app bundle: {app}")
    output.mkdir(parents=True, exist_ok=True)
    capabilities = capability_manifest(app, args.edition, root)
    write_json(output / "security-capabilities.json", capabilities)
    write_json(output / "sbom.spdx.json", spdx_manifest(app, capabilities, root))
    write_json(
        output / "release-manifest.json",
        release_manifest(output, app, capabilities, args.include_release_artifacts),
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
