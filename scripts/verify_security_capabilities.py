#!/usr/bin/env python3
"""Fail closed when a generated build-capability manifest contradicts its app."""

from __future__ import annotations

import argparse
import json
import plistlib
import sys
from pathlib import Path
from update_policy import manifest_policy, validate_info


def fail(message: str) -> None:
    print(f"Security capability verification failed: {message}", file=sys.stderr)
    raise SystemExit(1)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--app", required=True, type=Path)
    parser.add_argument("--edition", required=True, choices=("unified",))
    args = parser.parse_args()

    value = json.loads(args.manifest.read_text(encoding="utf-8"))
    with (args.app / "Contents" / "Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    return verify_manifest(value, info, args.edition)


def verify_manifest(value: dict, info: dict, edition: str) -> int:
    if value.get("schemaVersion") != 1:
        fail("unsupported schemaVersion")
    if value.get("product", {}).get("edition") != edition:
        fail("manifest edition does not match the requested edition")
    if info.get("GoalongBuildEdition") != edition:
        fail("Info.plist edition does not match the requested edition")
    if value.get("product", {}).get("bundleIdentifier") != info.get("CFBundleIdentifier"):
        fail("bundle identifier mismatch")
    if not value.get("codeObjects"):
        fail("no signed executable inventory")
    if any(not item.get("sha256") for item in value["codeObjects"]):
        fail("an executable has no SHA-256 digest")

    if value.get("capabilities", {}).get("automaticUpdater") != "sparkle-signed-user-approved-install":
        fail("signed user-approved updater capability is missing")
    if value.get("capabilities", {}).get("firstPartyNetworkTransport") != "explicit-site-pairing-submission-and-opt-in-jev":
        fail("first-party transport differs from explicit website and optional bounded Jev boundaries")
    if value.get("capabilities", {}).get("singlePublicApplication") != "present":
        fail("single public application invariant is missing")
    if value.get("capabilities", {}).get("defaultCapabilityState") != "data-access-off-update-checks-configurable":
        fail("new-install data-access defaults are not off")
    if value.get("capabilities", {}).get("managedChatGPTBridge") != "explicit-consent-only":
        fail("Codex bridge consent state is not explicit")
    if value.get("capabilities", {}).get("processExecution") != "fixed-codex-app-server-sparkle-installer-and-self-relauncher-only":
        fail("process execution is broader than the fixed Codex, update and self-relaunch boundaries")
    if value.get("bundle", {}).get("frameworks") != ["Sparkle.framework"]:
        fail("only the pinned Sparkle framework may be embedded")
    if value.get("bundle", {}).get("appGroups"):
        fail("single app contains an app-group channel")
    mach_services = value.get("bundle", {}).get("machServices", {})
    if mach_services.get("lookup") or mach_services.get("register"):
        fail("single app contains a Mach-service exception")
    if value.get("bundle", {}).get("xpcServices"):
        fail("single app unexpectedly embeds an XPC service")
    if value.get("forbiddenLocalEntitlementsPresent"):
        fail("single app contains a forbidden entitlement")
    if "NSMicrophoneUsageDescription" in info or "NSAppleMusicUsageDescription" in info:
        fail("Ambiance must never declare microphone or Apple Music permission")
    markers = value.get("detectedBinaryMarkers", {})
    if not markers.get("codexAppServer") or not markers.get("managedOAuth"):
        fail("explicit-consent Codex bridge markers are missing")
    if markers.get("commitmentUploader") or markers.get("sparkleUpdater") is not True:
        fail("retired uploader present or signed updater missing")
    if markers.get("jevClassification") is not True:
        fail("optional Jev classification marker is missing")
    if markers.get("siteSubmission") is not True:
        fail("explicit website submission marker is missing")
    try:
        validate_info(info)
        if value.get("network", {}).get("softwareUpdates") != manifest_policy(info):
            fail("update transport does not match the signed, user-approved contract")
    except ValueError as error:
        fail(str(error))
    actual_keys = sorted(key for key in info if key.startswith("SU") or key == "NSAppTransportSecurity")
    if value.get("bundle", {}).get("infoPlistNetworkAndUpdateKeys") != actual_keys:
        fail("update/network key inventory does not match the app")
    if value.get("network", {}).get("osEnforcedDeny") is not False:
        fail("network sandbox state is not reported honestly")
    expected_braise = {
        "defaultEnabled": False, "network": False, "newPermissions": [],
        "gammaSource": "BraiseGammaController.swift", "shortcutSource": "BraiseRuntime.swift",
        "effects": ["public-display-gamma-tables", "fixed-control-option-command-R-hotkey"],
        "hardwareBrightnessChanges": False, "contentCapture": False,
        "guardian": "same-executable-fixed-braise-guardian-arguments-stdin-EOF",
        "store": {"directory": "Braise", "file": "settings.json", "directoryMode": "0700", "fileMode": "0600"},
        "legacyImport": "first-explicit-enable-owner-only-bounded-read-only",
        "loginItem": "existing-Goalong-SMAppService-on-explicit-action",
    }
    if value.get("braise") != expected_braise:
        fail("Braise differs from its optional local gamma/restoration contract")
    expected_pairing = {"trigger": "native-confirmed-goalong-history-link", "path": "/api/goalong/v1/native/pairing/claim", "method": "POST", "codeLifetimeSeconds": 300, "singleUse": True, "redirects": "refused", "responseMaximumBytes": 8192, "tokenStorage": "user-owned-0600-file", "activityDataSent": False}
    if value.get("network", {}).get("sitePairing") != expected_pairing:
        fail("explicit pairing differs from the reviewed contract")
    if info.get("CFBundleURLTypes") != [{"CFBundleURLName": "ai.goalong.website-connection", "CFBundleURLSchemes": ["goalong-history"], "CFBundleTypeRole": "Viewer"}]:
        fail("unexpected website pairing URL handler")
    expected_submission = {
        "triggers": ["send-site", "native-reviewed-send-button", "native-consented-health-send-button", "native-reviewed-opt-in-schedule"], "automaticSync": "opt-in-previous-day-selected-hour-and-fields-app-open",
        "method": "POST", "path": "/api/goalong/v1/import", "transport": "HTTPS-or-development-loopback",
        "authentication": "user-owned-0600-upload-token-file", "redirects": "refused",
        "requestMaximumBytes": 2 * 1024 * 1024, "responseMaximumBytes": 64 * 1024,
        "resourceTimeoutSeconds": 30, "automaticRetry": False, "rawConversationBodies": False,
        "selectedContextExcerpts": "explicit-reviewed-bounded-opt-in", "localPathsInPayload": "possible-in-selected-context-or-owner-text", "verification": "unverified", "sharing": "managed-on-site",
    }
    if value.get("network", {}).get("siteSubmission") != expected_submission:
        fail("explicit website submission constraints differ from the reviewed contract")
    expected_jev = {'trigger': 'explicit-jev-consent-and-computer-history', 'destination': 'https://api.typesafe.ai/v1/systemone', 'model': 'jev-1.13.0', 'method': 'POST', 'intervalSeconds': 15, 'windowSeconds': 15, 'consecutiveWarnings': 1, 'skipInactive': True, 'timedBreakSuspends': True, 'privateBrowsing': 'never-sent', 'requestMaximumBytes': 1600, 'acceptedInputTokensMaximum': 999, 'providerTokenizerKnown': False, 'responseMaximumBytes': 65536, 'resourceTimeoutSeconds': 12, 'redirects': 'refused', 'automaticRetry': False, 'authentication': 'user-owned-0600-api-key-file', 'payloadRetention': 'bounded-memory-only', 'extraVisibleText': 'separate-opt-in-with-existing-local-consent', 'workReference': 'explicitly-saved-800-byte-work-and-procrastination-criteria-owner-only', 'relevancePolicy': 'owner-work-and-procrastination-v4'}
    if value.get("network", {}).get("jevClassification") != expected_jev:
        fail("Jev classification differs from the reviewed opt-in bounded contract")
    if value.get("jevInterventions") != {
        "defaultEnabled": False, "firstWarningSeconds": 15,
        "closeBehavior": "rearm-next-positive-window-preserve-duration-and-effects",
        "moveFromAppearance": 2, "defaultStageMinutes": [2, 5],
        "finalEffect": "dimAndRed", "popupActions": ["close"], "finalStagePersists": True,
        "maximumOpacityPercent": 40, "staleEffectsExpirySeconds": 30,
        "hardwareBrightnessChanges": False, "blocksInput": False,
        "timedBreakStopsRecorder": False,
    }:
        fail("Jev intervention safety contract differs from bounded opt-in local overlays")
    expected_phone_link = {
        "direction": "inbound", "defaultEnabled": False, "trigger": "explicit-member-switch",
        "bindAddresses": ["tailscale-ipv4-100.64.0.0/10-on-utun"], "developmentOnlyBindAddresses": ["127.0.0.1"],
        "wildcardBind": False, "localWiFi": {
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
        "port": 47731, "developmentPort": 47732, "transport": "HTTP/1.1-JSON-inside-Tailscale-WireGuard",
        "peers": "tailscale-100.64.0.0/10-only", "pairing": "single-use-8-symbol-code-600s-cancelled-after-5-failures",
        "authentication": "per-device-bearer-token-32-random-bytes", "tokenStorage": "sha256-only-0600-file",
        "requestBodyMaximumBytes": 2 * 1024 * 1024, "smallRequestBodyMaximumBytes": 8 * 1024,
        "connections": "16-open-4-per-address-10-seconds-except-the-https-proxy-own-address",
        "browserRequests": "refused-unless-origin-is-exactly-the-listeners-own-page-foreign-host-or-non-json-post-no-cors",
        "webPage": {
            "files": ["GET /", "GET /manifest.webmanifest", "GET /icon.svg", "GET /apple-touch-icon.png"],
            "tokenRequired": False, "holdsData": False, "externalResources": False,
            "contentSecurityPolicy": "default-src-none-inline-script-and-style-by-sha256-self-images-fetch-manifest-no-frames",
            "clientTokenStorage": "browser-localStorage-of-the-page-origin-no-cookie-no-service-worker",
            "passwordStorage": "never-sent-once-field-emptied", "transportCheckedByPage": False,
            "https": {
                "defaultEnabled": False, "trigger": "explicit-member-button",
                "mechanism": "tailscale-serve-tailnet-only-never-funnel", "httpsPort": 47733, "developmentHttpsPort": 47734,
                "proxyTarget": "this-listener-on-the-tailscale-ipv4",
                "commands": ["tailscale status --json", "tailscale serve status --json",
                             "tailscale serve --bg --https=<port> http://<tailscale-ip>:<link-port>",
                             "tailscale serve --https=<port> off"],
                "otherServeEntries": "never-changed-checked-before-and-after",
                "plainPageOnceEnabled": "moved-page-clears-plain-origin-storage-and-goes-to-https",
                "plainOriginOnceEnabled": "refused", "webDevicesLinkedOverHttp": "removed-on-enable",
            },
        },
        "wrongPasswordsPerDevicePerDay": 5,
        "routes": ["POST /v1/pair", "GET /v1/status", "GET /v1/today", "GET /v1/block-lists", "POST /v1/device-usage",
                   "POST /v1/requests", "GET /v1/requests/<id>", "POST /v1/requests/<id>/cancel", "GET /v1/plan", "POST /v1/unpair",
                   "GET /v1/passwords"],
        "writes": "own-device-usage-days-password-checked-releases-and-list-changes-accepted-on-the-mac",
        "releases": "pause-5-or-15-min-or-stop-once-password-lists-only-same-tries-and-waits-as-block-screen",
        "listEdits": {
            "route": "POST /v1/requests kind=change", "changes": ["addRange", "removeRange", "setQuota"],
            "path": "same-as-goalong-block-list-put-ask", "hardening": "applied-at-once-when-the-app-allows-it",
            "weakening": "mac-window-password-typed-on-the-mac-300-seconds", "passwordFromPhone": "refused",
            "lockedRanges": "never-weakened-never-created-from-a-phone", "runningBlock": "never-weakened-never-lifted",
            "windows": "one-at-a-time-60-seconds-after-a-refusal-6-per-hour-shared-with-agents",
            "requestStorage": "memory-only-one-hour-own-device-only",
        },
        "passwords": {
            "route": "GET /v1/passwords",
            "gives": "mac-stored-pbkdf2-sha256-verifiers-salt-hash-iterations-general-and-named",
            "never": "password-tries-or-waits", "browsers": "refused",
            "releaseCheck": "running-blocks-own-password-two-passwords-at-once-refused",
            "risk": "stolen-linked-phone-allows-offline-guessing",
        },
        # T-mobile D1: a new route or action of the phone app is reviewed here too.
        "v2": {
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
        },
        "outboundRequests": False,
    }
    if value.get("network", {}).get("phoneLink") != expected_phone_link:
        fail("phone link differs from the reviewed inbound opt-in contract")
    destinations = value.get("network", {}).get("declaredDestinations", [])
    if len(destinations) != 6 or {item.get("purpose") for item in destinations} != {
        "opt-in-jev-activity-classification", "managed-ChatGPT-analysis-after-explicit-consent", "explicit-selected-website-import", "explicit-website-pairing", "signed-software-updates", "explicit-ambiance-pack-download"
    }:
        fail("declared network emission paths differ from the reviewed optional features and signed updater")
    if value.get("ipc", {}).get("authenticatedSensitiveReader") != "not-shipped":
        fail("reader isolation state is not reported honestly")
    defaults = value.get("dataAccess", {}).get("newInstallDefaults", {})
    if not defaults or any(defaults.values()):
        fail("new-install capability defaults are not all false")
    if defaults.get("jevMonitoring") is not False:
        fail("Jev monitoring must be disabled by default")
    if defaults.get("websiteSubmission") is not False:
        fail("website submission must be off until an explicit user action")
    expected_health = {
        "discovery": False, "sourceMutation": False, "rawXMLRetention": False,
        "archive": "health/YYYY-MM-DD.json", "directoryMode": "0700", "fileMode": "0600",
        "retention": "until-explicit-user-removal", "groups": ["sleep", "heart", "activity", "workouts"],
        "clinicalRecords": False, "gpsRoutes": False, "automaticSync": False,
    }
    if value.get("dataAccess", {}).get("appleHealthImport") != expected_health:
        fail("explicit Apple Health import differs from the reviewed local-data contract")
    expected_ipc = {
            "protocolVersion": "goalong-readonly-unix-v1",
            "transport": "unix-domain-socket",
            "authentication": "same-user-filesystem-permissions",
            "runtimeDirectoryMode": "0700",
            "socketMode": "0600",
            "commands": ["screen-time"],
            "maximumRequestBytes": 4 * 1024,
            "maximumResponseBytes": 64 * 1024 * 1024,
            "persistsResponses": False,
    }
    for field, expected in expected_ipc.items():
        if value.get("ipc", {}).get(field) != expected:
            fail(f"read-only IPC manifest mismatch: {field}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
