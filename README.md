<div align="center">
  <img src="Distribution/AppIcon.svg" width="112" alt="Goalong History app icon">

# Goalong History

**Private, verifiable activity for macOS.**

A native menu-bar app that turns foreground activity into a clear local timeline, seals it against later rewriting, and lets the user disclose only what they choose.

[Download the free Community Build](https://github.com/blancmathis/goalong-history/releases/tag/latest-main) · [Guide français](GUIDE_FR.md) · [Security and privacy](docs/INDEX.md)
</div>

> **Community Build:** Goalong History is distributed as one free, open-source app. The public
> DMG and ZIP are signed with a pinned Apple Development identity (team 2L5SSLPX46, see
> [`Distribution/release-signing.json`](Distribution/release-signing.json)), but they are not Apple-notarized.
> Verify the published SHA-256/provenance, then use **System Settings → Privacy & Security → Open
> Anyway** if macOS blocks the first launch. Never disable Gatekeeper globally.

> Goalong History is for a Mac you own and use yourself. Never use it to monitor another person without their prior, explicit consent.

## Connect to the Goalong website

On the [Goalong website](https://goalong.spry-crumb-3668.chatgpt.site/goalong.dc.html#sources), open **Sources et connexions → Relier mon Mac**. The button opens Goalong History; confirm the displayed website in the app. No token download, file selection or address copying is needed. A five-minute, single-use link creates a private upload-only access valid for 90 days. It is stored in an owner-only local file and can be revoked from the website. Linking never sends activity or enables local collection; choose a day and review the data separately.

The old file-based setup remains available under **Connexion manuelle et options avancées**. Install the latest Community Build to register the `goalong-history` link handler.

## A Mac installation that feels like a product

Download the universal Community DMG from the latest GitHub release, drag **Goalong History** to
Applications, then open it. The same artifact is available as a ZIP for scripted installation.
Every release includes SHA-256 files, a capability manifest, an SPDX SBOM, an exact source-commit
manifest and a Sigstore-backed GitHub build-provenance attestation.

After installation, open **Goalong History** and follow the native setup assistant. The app is
compatible with macOS 13 Ventura or later. A source build automatically uses an available local
Apple Development identity for stable permissions when one already exists; neither public download
nor source build requires paid Apple Developer Program membership.

The first launch guides the user through focused, skippable screens. Every sensitive capability is off until the user enables it:

1. what Goalong History does;
2. the exact privacy boundary;
3. an explicit Computer History choice, off by default;
4. Accessibility and Input Monitoring, requested only when Computer History was enabled;
5. separate Apple Screen Time and AI-conversation choices, both off by default;
6. a final health check and an explicit “start at login” choice, also off by default.

macOS permission state never counts as Goalong consent. A previously granted Full Disk Access,
Accessibility or Input Monitoring switch cannot silently reactivate a Goalong source.

The installed app also provides a `goalong` terminal command for users and local agents (a DMG install does not create its link: click **Installer la commande** on the app's CLI page, or run the one-line command shown there and in [`docs/CLI.md`](docs/CLI.md)). Original source histories stay read-only and most commands only read. Only when called explicitly, some commands write or send: `session`, `plan`, `review` and `commitment` (focus state), `braise`, `import-health`, `export-proof` (an output file) and `send-site` (website upload); the active-day Screen Time refresh also writes. It exposes Computer History, detailed Apple Screen Time, direct-source AI conversations, available dates, daily recaps, and bounded agent context as JSON without creating query copies or another background process. See [`docs/CLI.md`](docs/CLI.md).

Permission state updates live. Every step includes a direct System Settings route and a safe “set up later” path, so the user is never stranded.

## What the app records

When both the relevant Goalong capability and macOS permission are enabled, Goalong History can store:

- the active app and bundle identifier;
- active window title and accessible control metadata;
- a cleaned browser URL where available and allowed;
- clicks and grouped scroll activity;
- generic shortcut and navigation activity, without exact keys or modifiers;
- typing count and duration, **never the characters**;
- app, window, focus, lock, sleep, pause, and suppression transitions;
- limited Core Graphics input-origin signals.

It does **not** record screenshots, screen video, camera, microphone, system audio, clipboard contents, passwords, or reconstructed typed text.

Recognized and capability-detected private-browser windows are fail-closed. The record keeps a generic private/suppressed coverage state without storing the private URL, window title, click details, or keyboard activity. Browser URL availability still depends on the Accessibility information exposed by that browser; an extension may be needed for browsers that do not expose it. Password managers and secure text-entry contexts are excluded or suppressed as well.

## Local-first by default

Detailed activity is written to the current user’s private Application Support directory.
This abridged tree includes the principal preserved data stores:

```text
~/Library/Application Support/LocalHistory/
├── config.json
├── capability-consent.json   # created after a choice; absence fails closed to all-off
├── sharing-rules.json
├── integrity-state.json
├── diagnostics.log          # legacy only; never included in support exports
├── SupportDiagnostics/
│   └── day-YYYY-MM-DD/       # private, bounded technical journal (+ important/ for errors)
├── SupportReports/           # the last five reports prepared by “Signaler un problème…”
├── events/
│   └── YYYY-MM-DD.jsonl
├── seals/
│   └── YYYY-MM-DD.seals.jsonl
├── receipts/
│   └── YYYY-MM-DD.receipts.jsonl
├── semantic/
├── analysis/
├── memories/
├── computer-history/
├── apple-screen-time/
│   └── days/                # one compact normalized record per Screen Time day
├── agent-activity-v2/
├── chatgpt/
│   ├── recaps/
│   └── proofs/          # small signed metadata, never transcript bodies
└── shares/
```

Directories use mode `0700`; detailed files use mode `0600`.

There is exactly one public application: **Goalong History**, bundle identifier
`ai.goalong.localhistory`. Its compiled target excludes the retired commitment uploader,
App Attest transport. Signed updates use the pinned Sparkle framework. Optional ChatGPT analysis starts the fixed local Codex
`app-server` process only after its own consent. The optional website connector separately exports
selected saved data offline and sends it through explicit actions or a separately enabled schedule,
using a chosen owner-only upload-token file. Scheduling is off by default, runs only while the app is open, and stops on error;
submissions are unverified and existing site sharing rules apply. See the
[website connection contract](docs/CLI.md#website-export-and-account-submission).
The separate **Analyse a website request** flow reads one selected JSON file and uses
an isolated local ChatGPT login. Its result is an editable text draft, exported only
when requested; it never uploads itself. See [selected website analysis](docs/SITE-ANALYSIS.md).
Full Disk Access readers still share the main app process, which is documented as a
remaining limitation rather than hidden behind an “offline” label. See
[`docs/GUARANTEES.md`](docs/GUARANTEES.md).

## Verifiable without forcing disclosure

Each event is separated into independently committed groups:

```text
time · application · website · context · activity · classification · coverage · trust · raw_digest
```

Each group receives a random 256-bit salt and SHA-256 commitment. Those commitments form an event Merkle root. Event roots are chained with a monotonic sequence and the previous event hash.

Once per minute, event roots are committed into a minute Merkle root. The minute anchor is chained to the previous anchor and signed with a P-256 device key. Goalong History first tries Secure Enclave through the modern Data Protection Keychain and falls back to a software Keychain key for a stable certificate-backed build. The pinned Apple Development release build has a stable certificate, so it uses that Keychain path. Only ad-hoc builds (legacy builds and local development builds without a stable certificate) use a user-only local key file and report that lower trust tier instead of creating a Keychain item that would trigger password prompts after recompilation.

Signing identities are scoped to the app's designated code-signing requirement. If that requirement changes, Goalong History records a visible identity rotation and keeps the existing chain data instead of repeatedly requesting access to an incompatible old key. A refused authentication attempt also suspends background signing for that launch, so it can never create a password dialog every minute.

The contextual **Share day** action stores one rule for every observed application and website:

- show the app or website name;
- show only its category;
- hide its identifying details.

Website rules take priority over the containing browser rule. The original JSONL is never rewritten. Export creates a separate `*.signed-share.json` package containing only the selected event-level openings and the hashes required to reconstruct the already-sealed roots. Before writing it, Goalong recomputes the disclosed commitments, day and boundary links, device identities, and every included P-256 signature. `goalong verify-share PATH` repeats those checks offline. Every sealed minute remains represented, so anonymization cannot silently turn into omission. Receipt IDs, trust-tier labels, export time and classifier version remain explicitly unverified metadata in the current package rather than being presented as App Attest proof.

New daily AI analyses use the same honest separation of claims. Goalong signs a
metadata-only context manifest, exact prompt/response hashes, the five-line
result and the run chain into a bounded ES256 proof. The complete prompt and
source conversations are never copied; only the bounded generated response is
temporarily encrypted with a per-run Keychain key. `goalong export-proof` creates
a path-redacted `.goalong-proof`, and `goalong verify-proof` independently checks
its strict ZIP inventory, hashes, source commitments, artifact links and local
signatures offline. Provider authorship, App Attest and an external timestamp
remain separate and are reported as absent unless their own signed evidence is
actually included.

## Optional real-time Jev monitoring

**Jev** (Réglages → Jev), the partner analysis service, provides a
separate, off-by-default TypeSafe consent. **Connecter l’API** (or **Gérer la connexion** once a key exists) opens the protected
API-key sheet; connection management and detailed privacy controls stay out of
the general settings. During observable activity, Jev classifies one
non-overlapping 15-second window. The first confident 15-second procrastination result displays one non-blocking banner.
Explicitly saved productivity criteria (projects, apps/sites and content, 800 UTF-8 bytes total) makes unrelated searches and reading
classifiable as procrastination; work apps and typing alone never prove project relevance. Idle, private/suppressed contexts,
errors and timed breaks reset the streak. Closing rearms the next positive result
without resetting the duration or clearing effects. The popup only offers Close;
pause and disable controls remain in Goalong. From the second presentation the reminder changes
location (configurable), never while visible. Optional local screen-effect stages
(defaults: dim at 2 minutes, dim + red from 5 minutes onward, no later escalation)
are disabled until explicitly enabled; dim/red click-through
overlays never change hardware brightness or system permissions and expire if
fresh results stop. Stage timing and intensity are configurable; the final effect stays combined.
Legacy preferences migrate without enabling effects, Jev or disabled stages.
The initial user-selected policy treats social/video consumption as procrastination
and composition as productive; unknown evidence remains unknown. This is an
interpretation of observable activity, not a measurement of mental attention.

Timed breaks (1–120 minutes, with presets) are also available from the menu bar.
The primary **Faire une pause** action suspends reminders and effects without stopping
local history. **Confidentialité · tout suspendre** is a separately confirmed full
stop in Settings; the underlying global privacy pause remains authoritative. Only compact recent evidence is transmitted to
`api.typesafe.ai`, with a 1600-byte full-JSON budget and a check of returned input
usage. Read [the exact privacy, token and observation limits](docs/JEV-MONITORING.md).

## Native dashboard

The SwiftUI dashboard sidebar has four fixed destinations (⌘1 to ⌘3 and ⌘, in the Présentation menu):

- **Activité** (⌘1) — runtime state, daily metrics, top applications, coverage, local focus
  proxies, hourly/daily charts, 1/7/28-day trends and usage breakdowns, without opening the
  website. See [definitions and coverage limits](docs/LOCAL-ANALYTICS.md);
- **Historique** (⌘2) — one selected-day view with an all-sources timeline and filters for causal
  [Computer History](docs/COMPUTER_HISTORY_PARITY.md), Apple Screen Time and
  [AI conversations](Features/AgentActivity/README.md);
- **Garde-fous** (⌘3) — one page for every block rule: a trigger (now, a weekly range, Jev), what it
  does (site and app lists, red screen, locked brightness) and how hard it is to stop. It also holds
  the lists, the focus sessions and the Jev rule. See [the spec](docs/spec-blocages-20261110.md);
- **Réglages** (⌘,) — ChatGPT connection, **Définition du travail** (your own definition of work and
  the per-context classification you can correct, see [WORK_DEFINITION.md](docs/WORK_DEFINITION.md))
  and a short progressive-disclosure list for recording, sources, privacy, permissions and expert
  controls.

The optional **Ambiance** and **Braise** modules add their own sidebar entry before Réglages only
while they are enabled; they have no numbered shortcut.

Sharing is a contextual share action (**Partager le …**) in the Activité and Historique headers. Privacy, source management,
verification and detailed capture options remain available without occupying permanent sidebar
destinations.

A menu-bar control keeps pause/resume, status, dashboard access, and sharing immediately available.

## Privacy-safe support diagnostics

In **Settings → Advanced (Avancé) → Aide et diagnostic**, mark the moment a problem happens and select **Signaler un problème…**, which opens the support request sheet where you review and export the report (the same action is in the Help menu and the menu-bar menu). The readable JSON report contains technical states, numeric errors, version/signature information, timing, bounded counters and structural summaries of Goalong crashes. It never includes raw activity/history, screenshots, conversations, URLs, window titles, secrets, account/device identifiers, personal paths or old raw log files. Nothing is uploaded automatically.

The local journal is enabled by default, can be disabled or erased without affecting activity history, and retains up to seven UTC dates within a 5.25 MiB disk limit (excluding metadata). A bounded memory fallback remains available when disk logging fails. Permission screens also offer the export and an explicitly confirmed repair of just one Goalong permission, not a global reset. See [the diagnostic schema, safeguards and limitations](docs/SUPPORT_DIAGNOSTICS.md).

## Updates and start at login

Start-at-login is an explicit onboarding choice implemented with Apple’s `SMAppService`. Goalong History no longer installs a hand-written LaunchAgent. Upgrading preserves the local history and settings directory.

A legacy LaunchAgent from versions before 0.4 is removed automatically by the installer. The
Community app checks a fixed, signed release feed at launch and hourly (configurable in Settings).
Click **Update available** in the sidebar or **Check for Updates…** to use Sparkle's native download,
installation and relaunch flow. Both the feed and ZIP are authenticated with Ed25519; installation
always requires approval. Builds without an updater need one initial Community reinstall. Source
builds now include the committed public verification key by default. Explicit offline
builds (`LOCALHISTORY_DISABLE_UPDATES=1`) do not contact the feed. No private key
or paid Apple membership is required to build the updater. See
[`docs/FREE-UPDATES.md`](docs/FREE-UPDATES.md) for the key-preserving local publication workflow. Release inventories and GitHub
provenance remain published for independent inspection.
Updates keep the same pinned signing identity, so macOS privacy grants normally persist. Only a
migration from a legacy ad-hoc build (or a later move to another identity) may ask for approval again.
Goalong preserves the history and settings directory.

## Build from source

Source installation is intentionally a developer path, not the public onboarding path.

Requirements:

- macOS 13 or later;
- Xcode Command Line Tools.

```bash
git clone https://github.com/blancmathis/goalong-history.git
cd goalong-history
./install.sh --source
```

Or run the individual quality gates:

```bash
swift test
./scripts/verify_source_security.sh --with-tests
LOCALHISTORY_ARCHS="$(uname -m)" ./scripts/build_app.sh
```

Useful Make targets:

```bash
make test
make audit
make app
make dmg
make install-source
```

The build script creates the single `.app` bundle, generates the `.icns` asset, writes the release
Info.plist, code signs the bundle, and verifies it. It also generates
`security-capabilities.json`, an SPDX SBOM and `release-manifest.json` from the final signed
artifact. Local builds automatically use a stable Apple Development identity when available.
The free public Community Build is signed with a pinned Apple Development identity (team 2L5SSLPX46, see
`Distribution/release-signing.json`) and is not notarized. CI refuses to publish an ad-hoc build.

## Try or publish

| Goal | Command | Effect |
|---|---|---|
| Try beside the real app | `make dev` | Separate Goalong Dev, own data copy, no Sparkle, nothing published. |
| Install locally | `make local` | Tests the clean commit on the current branch and installs a signed app on this Mac. No Git push. |
| Sync code | Integrate into `main` through the required GitHub checks | Updates the source on GitHub. No public release. |
| Publish an update | Manually confirm the Community release workflow on `main` | Makes an authenticated Sparkle update available to users. |

Use `main` as the single long-lived branch. Temporary branches can stay local.
The older `make perso` command is an alias for `make local`. Sparkle waits for a release that
contains the installed commit. Use `make local NO_INSTALL=1 OUT=/absolute/path` for a dry run.

## Release pipeline

An explicitly requested release on `main` uses both architectures, verifies the single-app security
manifest, creates the branded Community DMG and ZIP, publishes checksums/manifests/SBOM, records a
Sigstore-backed GitHub provenance attestation and replaces the `latest-main` prerelease. No Developer ID or
notarization credential is required. The app checks the signed update feed at launch and hourly; you can
turn checks off in Settings, installation always needs your confirmation, and the Ed25519 signature is
verified (see [`docs/UPDATES_AND_MACOS_PERMISSIONS.md`](docs/UPDATES_AND_MACOS_PERMISSIONS.md)). The separate stable-release workflow also requires manual confirmation on `main`. Pushing a tag does not publish an app.

Release credentials and the exact process are documented in [`docs/RELEASING.md`](docs/RELEASING.md). Installation design principles are documented in [`docs/INSTALLATION_UX.md`](docs/INSTALLATION_UX.md).

## Archived reference verification server

The included backend is deliberately a reference implementation:

```bash
cd server_reference
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
uvicorn app:app --host 127.0.0.1 --port 8787
```

The repository retains a reference server for protocol research, but the single public app does
not contain its commitment uploader or App Attest transport. The explicit website sender uses a
different v2 import contract and does not submit anchors or authenticity proofs. Reintroducing any remote verification path
requires a new explicit design review, consent surface, manifest entry and release gate.

## Honest trust boundary

The defensible local-only claim is:

> The disclosed fields match the included commitments, and the included local device key signed the linked minute anchors.

That local proof does not authenticate the official Goalong build, Apple App Attest,
an external timestamp, or an AI provider. Those stronger claims require their own
independently verifiable evidence and are never inferred from a receipt ID or a
locally saved model name.

It is not proof of a person’s identity, internal attention, or intellectual effort. Hardware HID emulation, another person at the keyboard, remote hardware, and a compromised operating system remain fundamental limits.

## License

MIT. See [`LICENSE`](LICENSE).
