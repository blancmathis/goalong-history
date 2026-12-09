---
context_room:
  id: assurance.security.network
---

# Network boundary

## One application

Goalong has one public build, not Local and Connected editions. The app target physically excludes
the retired commitment uploader and App Attest transport. It declares no network client entitlement
and embeds one framework: the pinned Sparkle 2.9.6 updater.

## Intentional external paths

Software updates use Sparkle. Checks run at launch and hourly unless disabled in Settings. They
fetch one fixed feed,
`https://github.com/blancmathis/goalong-history/releases/download/latest-main/community-appcast.xml`,
then the signed release archive it names on GitHub or its CDN, or a smaller signed delta from the
same release when one matches the installed build. They send no activity data or system
profile, and installation needs the user's approval. See [`UPDATE-SECURITY.md`](UPDATE-SECURITY.md).

Owner-only `make perso` builds (compiled with `GOALONG_PERSO`, never by CI, so absent from every
published release) also ask GitHub's public API, anonymously, whether a newer release contains the
build's source commit: GETs to `https://api.github.com/repos/blancmathis/goalong-history/compare/…`
and `…/commits/<sha>/pulls`, ephemeral session, no cookies or credentials. They send public commit
identifiers and a release tag only. A release without that commit is not offered to the perso build.

When the user separately enables ChatGPT analysis, Goalong may launch the reviewed local Codex
binary with the fixed `app-server` argument. Codex owns its authenticated ChatGPT transport.
Goalong passes a bounded daily context and does not expose arbitrary commands, executables,
workspace roots or inherited cloud/API credentials to that child process.

The optional [day coach](COACH.md) uses that same managed transport only after the
member reviews its exact bounded prompt and explicitly sends it. It adds no network
destination. Only selected member-authored plan fields and an optional note are
eligible, after name masking; Mac history, linked documents, URLs and raw agent
messages are not read. The model catalogue is an explicit metadata read without
inference. One operation at a time and a durable pre-send daily attempt cap prevent
background generation loops. The agenda and reminders never invoke this coach.

For [selected website analysis](SITE-ANALYSIS.md), the context is only the selected
JSON request. Contextual session analysis uses the same confined transport with a separately reviewed native interval and selected evidence excerpts. A separate local login profile and restricted temporary workspace are
required; the exported draft is never automatically sent to the website.

The optional website connector is a separate first-party HTTP path. Explicit `goalong send-site`, reviewed native send buttons, and the separately enabled schedule send selected saved data. `export-site` and the native preview stay offline; enabling a source or
remembering a website does not enable scheduling. The opt-in schedule sends the previous day after the chosen hour only while the app runs, using the reviewed device/field/mask selection and one destination. Selected devices, fields and domains are eligible; an active mask excludes domains. Scheduled sends never include recap text or recap sections. One-off comments and past contextual-session analyses are never repeated. A failed or uncertain attempt stops scheduling and is never retried automatically. Source consent is checked again immediately before sending. The exact command contract is in
[`CLI.md`](CLI.md#website-export-and-account-submission); the field and audience boundary is in
[`PRIVACY.md`](PRIVACY.md#website-disclosure).

The sender posts to `/api/goalong/v1/import` at the user-selected HTTPS origin, using an upload-only
bearer token read from a specifically selected, owner-owned regular file with mode `0600`.
The file remains local; its token is sent in the Authorization header, never in command arguments,
stdout or error messages. The ephemeral session uses no cookies, cache or ambient credentials,
refuses redirects and performs no automatic retry. Remote plain HTTP is rejected; literal loopback
and `localhost` HTTP origins are permitted only for development. The client bounds the request
duration and receipt size. An uncertain failure requires checking the site's import history before
retrying. Review the implementation in
[`GoalongSiteSubmission.swift`](../Sources/LocalHistoryQueryCLI/GoalongSiteSubmission.swift).

Goalong may also open a reviewed HTTPS documentation or account-login URL after an explicit user
action. It does not perform that HTTP request itself.

### Ambiance packs — explicit download

The optional Ambiance module defaults to off. Its compiled catalog pins the HTTPS
archives `orchestra.tar` and `textures.tar` under
`https://github.com/blancmathis/goalong-history/releases/download/ambiance-packs-v1/`.
The release has not been created or uploaded by this task. An explicit `download(id)`
action starts one ephemeral GET in `AmbiancePackDownloader.swift`. There is no launch,
activation, timer or background download, retained session, cookie, cache, credential,
custom header, member/Mac identifier or automatic retry. The initial request must be
the exact catalog URL on `github.com`, without a query. Only one redirect, from that
URL to `https://release-assets.githubusercontent.com` on port 443, is allowed. An
omitted port means HTTPS port 443. A second redirect, another host, HTTP, another
port, or a first request to the asset host is refused. The security inventory
lists this path among its six declared network destinations (ambiance download, Jev, updates, website pairing, managed ChatGPT analysis, website submission).

The owner's clarification of 2026-10-04 permits GitHub's own signed redirect query,
preserved exactly as received. Goalong never constructs or changes a query string,
logs, stores or displays the signed URL. The redirected request is a fresh plain
GET without forwarded headers or a body. Transport errors are replaced by a pack
error before reaching the UI, since Foundation errors can contain the failing URL.
The earlier HEAD observation identified this release-asset host; no GitHub pack is
downloaded by this task. See [`AMBIANCE-IMPLEMENTATION.md`](AMBIANCE-IMPLEMENTATION.md).

An explicit install action can instead read pinned archives from the absolute local
folder `GOALONG_AMBIANCE_PACK_DIR`. It verifies the exact size and SHA-256, extracts only
regular flat files into a private staging directory, then renames the complete pack to
`AppPaths.applicationSupportDirectory/Ambiance/<packId>/`. This development override
makes no network request. Debug builds also accept `GOALONG_AMBIANCE_PACK_TEST_URL`,
strictly `http://127.0.0.1:<port>/`, for the same catalog archives served locally.
That seam refuses every redirect and is absent from Release builds. Downloaded
temporary files are deleted after installation, failure or cancellation. Personal
audio remains at its original path and is never uploaded.

### Jev activity classification — opt-in

Jev classifies recent activity against the member's focus rules. It runs only after separate
explicit consent, from `JevTransport.swift`. It sends one POST to the fixed endpoint
`https://api.typesafe.ai/v1/systemone` with a Bearer key. The request holds only a bounded
recent context: the body is at most `JevPayload.maximumRequestBytes` (1600 UTF-8 bytes) and
the input is capped at 999 tokens. The session is ephemeral, with no cookie, cache or stored
credential. Redirects are refused. Timeouts are 10 s per request and 12 s per resource.
There is no retry in this transport. See [`JEV-MONITORING.md`](JEV-MONITORING.md).

The separate **Donner à Jev l’action en cours** preference is off by default. If enabled,
only a task explicitly linked to the current focus session may add its title and next action
to the existing `state.goals` value. The four saved work criteria stay intact and are never
rewritten. This temporary supplement shares their 800-byte budget and the same 1600-byte
request limit. The normal request is built first; if the complete supplement does not fit,
that exact normal request is sent and Goalong shows a local omission notice. No observation
row is shortened or removed to accommodate the action. There is no extra request or endpoint.
The selected action is checked before sending and after awaiting the response; changing it
or disabling the preference invalidates a pending result. Task context links, documentation,
agent questions and answers are not added to this payload.

### Website pairing — explicit claim

A `goalong-history://connect?site=<origin>#<code>` link starts pairing. Goalong first shows
the website origin for native confirmation. After the member confirms, `GoalongSitePairing.swift`
sends one POST to `<origin>/api/goalong/v1/native/pairing/claim`. The body holds only the
43-character single-use code. The session is ephemeral, with no cookie, cache or stored
credential, and redirects are refused. Timeouts are 25 s per request and 30 s per resource.
The response is capped at 8 KiB. Goalong accepts only a token with scope `upload:private`
for the same origin. It saves the token in a private `0700` folder as a `0600` file. A failed
or expired claim is not retried.

### Phone link — inbound, opt-in

« Liaison téléphone » lets the member's own phone read the day and send its screen time. It is off by
default and listens only after the member switches it on in the page **Téléphone**. Then
`PhoneLinkServer.swift` binds one exact address, never `0.0.0.0` and never the local Wi-Fi: the Mac's
Tailscale IPv4 (100.64.0.0/10 on a `utun` interface), port 47731. Without Tailscale nothing listens.
Goalong Dev (port 47732) and the tests also bind `127.0.0.1`; a release never does, so no local page or
other account reaches the link through loopback. A peer outside 100.64.0.0/10 is closed without an answer.
A web page never reaches it either: a request with an `Origin` header, a `Host` other than the listener's
own `<address>:<port>`, or a `POST` that is not `application/json` is refused before anything is read
from it, and no CORS header is ever sent. Encryption comes from
Tailscale's WireGuard tunnel; Goalong never uses Tailscale Funnel or a public `tailscale serve`. The
macOS firewall may ask once whether Goalong may accept incoming connections.

The exchange is HTTP/1.1 with JSON, one request per connection and `Content-Length` only. A body is at
most 8 KiB, or 2 MiB for `POST /v1/device-usage`. At most 16 connections are open, 4 per address, each
for 10 seconds. Pairing uses a single-use 8-symbol code, valid 10 minutes and shown only on the
Mac (also as a QR code); 5 wrong codes cancel it. A paired device then sends a 32-byte random bearer
token. The Mac keeps only its SHA-256, in `PhoneLink/devices.json` (folder `0700`, file `0600`).
Removing a device on the Mac revokes it at once. Each peer is limited to 120 requests a minute. Goalong
Dev never receives the linked devices: `make dev` does not clone `PhoneLink/`.

Routes: `POST /v1/pair`, `GET /v1/status`, `GET /v1/today` (devices' active time, lists, quotas,
pauses), `GET /v1/block-lists` (read-only lists), `GET /v1/plan` (the day's items, agenda and agent
processes, without links or instructions) and `POST /v1/device-usage` (the phone's own days, stored as
`goalong device-usage import` would; a phone cannot write another device's file). `POST /v1/requests`
asks for a 5 or 15 minute pause, or « Arrêter cette fois », on a « Mot de passe » block only: the typed
password goes through the block screen's own check (same tries and waits), and each device also has its
own budget of 5 wrong passwords a day; a « Verrouillé » block is never lifted, and lists cannot be edited.
Uploaded days are accepted from 62 days back to tomorrow. Goalong sends nothing on its own: it only answers. The exact contract is kept with the task notes
(`.orchestrateur/T-c1-liaison-contrat.md`); the security inventory lists it as `network.phoneLink`.

## Honest limitation

The main app is not App-Sandboxed. Source-level restrictions on these reviewed paths are not an
OS-enforced network deny. The chosen website receives the disclosed fields and token; its account
isolation, token revocation and sharing enforcement require separate server-side validation.
Verify the exact source and bundle with [`BUILD-VERIFICATION.md`](BUILD-VERIFICATION.md).
