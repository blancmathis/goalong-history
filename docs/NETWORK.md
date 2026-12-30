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

In « Bonnes pratiques », a click on a study opens its public PubMed record in the browser. The only
address accepted is `https://pubmed.ncbi.nlm.nih.gov/<number>/`, without a query or a fragment. The
numbers are compiled in the app; nothing about the member is in the address, and nothing opens
without the click.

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

« Liaison téléphone » lets the member's own phone read the day, send its screen time, and ask for a list
change that the Mac accepts (see « List changes » below). It is off by
default and listens only after the member switches it on in the page **Téléphone**. Then
`PhoneLinkServer.swift` binds one exact address, never `0.0.0.0`: the Mac's
Tailscale IPv4 (100.64.0.0/10 on a `utun` interface), port 47731. Without Tailscale nothing listens
there. The local Wi-Fi is a second, separate switch (« Local Wi-Fi » below).
Goalong Dev (port 47732) and the tests also bind `127.0.0.1`; a release never does, so no local page or
other account reaches the link through loopback. A peer outside 100.64.0.0/10 is closed without an answer.
A foreign web page never reaches it either: a request whose `Origin` header is not exactly the origin
of the link's own page (`http://<address>:<port>` of the listener; see « Web page » below), a `Host`
other than the listener's own `<address>:<port>`, a `/v1/` request the browser marks as not
`same-origin` (`Sec-Fetch-Site`), or a `POST` that is not `application/json` is refused before anything
is read from it, and no CORS header is ever sent. Encryption comes from
Tailscale's WireGuard tunnel; Goalong never uses Tailscale Funnel or a public `tailscale serve` (the
optional HTTPS of the web page, below, is a tailnet-only `tailscale serve` the member turns on). The
macOS firewall may ask once whether Goalong may accept incoming connections.

The exchange is HTTP/1.1 with JSON, one request per connection and `Content-Length` only. A body is at
most 8 KiB, or 2 MiB for `POST /v1/device-usage`. At most 16 connections are open, 4 per address, each
for 10 seconds. Pairing uses a single-use 8-symbol code, valid 10 minutes and shown only on the
Mac (also as a QR code); 5 wrong codes cancel it. A paired device then sends a 32-byte random bearer
token. The Mac keeps only its SHA-256, in `PhoneLink/devices.json` (folder `0700`, file `0600`).
Removing a device on the Mac revokes it at once. Each peer is limited to 120 requests a minute. Goalong
Dev never receives the linked devices: `make dev` does not clone `PhoneLink/`.

Web page. For a phone without the app (iPhone, any browser), the same listener serves one page:
`GET /` (HTML with its style sheet and its script inline), `GET /manifest.webmanifest`, `GET /icon.svg`
and `GET /apple-touch-icon.png`. These four files hold no data and need no token; every `/v1/` route
still asks for the device token. The page loads nothing from another host: its
`Content-Security-Policy` is `default-src 'none'` plus the SHA-256 of its one script and its one style
sheet, `img-src`, `connect-src` and `manifest-src` limited to `'self'`, and `frame-ancestors 'none'`
(no frame, no inline handler, no `eval`). The sources are in `Sources/LocalHistoryApp/PhoneLink/Web/`;
`scripts/generate_phone_link_web.py` joins them into `PhoneLinkWebAssets.swift`, and
`PhoneLinkWebTests` fails when the two differ. The page pairs with the same 8-symbol code
(`platform: "web"`), reads the same routes, and can remove its own link (`POST /v1/unpair`).

What the page keeps, and the risk. After pairing, the page keeps the device token and a random device
id in the browser's `localStorage` for the origin `http://<address>:<port>`. It uses no cookie (a
cookie would go to every port of the Mac) and no service worker. The password typed for a pause is never
kept: the page sends it once in `POST /v1/requests` and empties the field before the answer; the browser
may still offer to save it, which the member should decline. A list change asked from the page (« Demander
une modification », see « List changes » below) carries no password at all: it is typed on the Mac. While
such a request waits on the Mac, the page also keeps its follow-up in `localStorage` (the request id, the
list id and name, the change in words, the deadline), so a page opened again goes on reading it; the page
removes it when the request ends or the link goes. Consequences the member should know:
- Anyone who holds the unlocked phone can open the page and read the day, the lists and the plan. They
  cannot lift a block without the password. « Retirer » on the Mac, or « Retirer la liaison » on the
  phone, ends it at once.
- `localStorage` is not encrypted by the page. A script running in the page's origin could read the
  token; the policy above, and the page writing every text of the Mac with `textContent`, are the
  defence. Clearing the browser's site data removes the token (the Mac then still lists the device until
  it is removed there).
- The origin is an address and a port, over plain HTTP inside the tunnel. A browser cannot check that
  Tailscale is connected. With Tailscale off on the phone, 100.64.0.0/10 is also the range of mobile
  operators (CGNAT): a request of an open page (the token, or a typed password) could then leave in
  clear towards another machine at that address, and that machine could serve its own page under the
  same origin. The page is never cached (`no-store`), so it does not open without the Mac; the member
  should use it with Tailscale connected only. The Android app refuses to speak without the VPN; a web
  page has no such check. « Activer l’adresse HTTPS » (below) closes this risk.

Web page over HTTPS (T-c1 J). Off by default. In Réglages › Téléphone, « Activer l’adresse HTTPS » runs,
once, the Tailscale app's own CLI (`/Applications/Tailscale.app/Contents/MacOS/tailscale`, no shell, at
most 20 s each): `status --json` (this Mac's `<name>.ts.net`), `serve status --json`, then
`serve --bg --https=47733 http://<tailscale address>:47731` (Goalong Dev: 47734 → 47732), then
`serve status --json` again. Tailscale then answers `https://<name>.ts.net:47733` inside the tailnet with
its own certificate and passes each request to the link's listener, keeping the `Host`. Goalong never
runs `tailscale funnel`, never `serve reset`, and never touches another entry: a port already in the
configuration (the member's own 443, 8443, a Funnel port…) is refused before anything is run; after the
change the new entry must not be open to Funnel and every other entry, Funnel included, must be exactly
as before, otherwise the page says so. « Retirer l’adresse HTTPS » runs `serve --https=47733 off`
with the same checks. The other machines of the tailnet reach the same listener as before; nothing is
open to the Internet.
- Once HTTPS is on, the listener accepts the `Host` `<name>.ts.net:47733` and the `Origin`
  `https://<name>.ts.net:47733`, and refuses the plain page's `Origin` (`http://<address>:<port>`):
  no browser speaks to the link over plain HTTP any more. The Android app (no `Origin`, the address of
  the QR code, VPN checked by the app) is unchanged. `GET /` at the plain address returns a short page
  that empties the plain origin's `localStorage` and goes to the HTTPS address. Browsers linked before
  (their token sits in the plain origin) are removed on the Mac; they pair again at the HTTPS address.
- Why this closes the risk: with Tailscale off, `<name>.ts.net` does not lead to this Mac, and no other
  machine holds its certificate, so the browser stops before sending a token or a password. Open the
  page at the HTTPS address only (a home-screen icon made from the plain address must be made again).
- All browsers arrive through Tailscale's proxy, i.e. from this Mac's own Tailscale address: that one
  address may hold all 16 connections, and the 120 requests a minute are shared by them.
- Not checked on a real Mac (a test must not change the member's Tailscale): the CLI's exact output,
  the peer address the proxy uses, and Safari on a real iPhone. If the proxy's requests were refused,
  the page fails closed; « Retirer l’adresse HTTPS » restores the plain address.
- On an iPhone, the page added to the home screen has its own storage: it is paired on its own, and
  shows as a second device on the Mac.

Routes: `GET /`, `GET /manifest.webmanifest`, `GET /icon.svg`, `GET /apple-touch-icon.png` (the page,
no data), `POST /v1/unpair` (the device removes itself), `POST /v1/pair`, `GET /v1/status`, `GET /v1/today` (devices' active time, lists, quotas,
pauses), `GET /v1/block-lists` (the lists, read: names, ranges, apps, sites and their exceptions, quota and soft
limit, the exact stop of each range, cover, a range stopped for this time), `GET /v1/plan` (the day's items, agenda and agent
processes, without links or instructions) and `POST /v1/device-usage` (the phone's own days, stored as
`goalong device-usage import` would; a phone cannot write another device's file). `POST /v1/requests`
asks for a 5 or 15 minute pause, or « Arrêter cette fois », on a « Mot de passe » block only: the typed
password goes through the block screen's own check (same tries and waits), and each device also has its
own budget of 5 wrong passwords a day; a « Verrouillé » block is never lifted.

Same password as on the Mac (T-c1 MP). A « Mot de passe » range is lifted with its named password (T-060 L2
profile) when it has one, else with the general password, on the Mac and on the phone alike.
- `GET /v1/block-lists` and `GET /v1/today` name that password: `passwordId` (`general` or the profile's id),
  `passwordName` (the profile's name, shown only) and, per list, `passwordIds`. Names only: never a secret.
- `POST /v1/requests` (pause, « Arrêter cette fois ») checks the running block's own password, with that
  password's tries and waits. A list blocked at once by two different passwords is refused (403): the phone
  has one field; it is lifted on the Mac.
- `GET /v1/passwords` gives a linked app the verifiers the Mac already keeps, so the phone can ask the same
  password locally: for the general password and each named one, `pbkdf2-sha256`, the iteration count, the
  16-byte salt, the 32-byte hash and the date it was set. Never the password, never the tries or waits. A
  device linked as a browser (`platform: "web"`) is refused (403): a page cannot keep them safe. Blocking
  module off → 503.
- Risk, accepted: a stolen linked phone allows an offline guessing attack on these passwords. PBKDF2 with
  200 000 rounds or more slows it down, it does not prevent it. Only devices holding a link token receive the
  verifiers, through Tailscale (WireGuard) or the pinned-TLS Wi-Fi listener. A short password stays weak.
  Removing the phone on the Mac stops new copies, not the copy already on the phone: change the password.
- A password changed on the Mac reaches the phone at its next sync; until then the old one still lifts the
  phone's own blocks (never the Mac's).

List changes (T-c1 M): `POST /v1/requests` with `kind: "change"` asks to add a range (« Libre » or « Mot de
passe »), remove a range, or set the daily quota of one list. It gives the phone no new power: the change
becomes the `block-list put` an agent would send and takes the path of `goalong block-list put --ask`.
- A change that only hardens, or that nothing protects, is applied at once (200), as without a password.
- A change that weakens a « Mot de passe » list answers `202 pending` and opens the « Demande de
  modification » window on the Mac. The window names the phone and says the change; the member types the
  password **on the Mac** (same tries and waits as in the app). Nothing changes before « Accepter ». The
  window stays 300 seconds, whether the phone reads or sleeps.
- The phone never sends a password on this path: a `password` field is refused (400) and never tried.
- Never by this path: removing a « Verrouillé » range, creating one, weakening a list that has a
  « Verrouillé » or « Difficile » range, weakening a list while it blocks or under a program lock (403).
  It never lifts a running block.
- One window at a time, 60 seconds after a refusal, an expiry or a cancel, 6 windows an hour at most,
  shared with the agents' asks (429 with the wait).
- `GET /v1/requests/<id>` reads the request (`pending`, `applied`, `declined`, `expired`, `failed`) and
  `POST /v1/requests/<id>/cancel` closes it. Requests are kept in memory only, for the phone that made
  them, one hour after their end; removing the phone closes its open request.

The phone app (v2, T-mobile D1). Same listeners, port, token, `Host` check and limits as above. The phone reads
pages the Mac has computed and sends one gesture at a time. Every answer is `{v, asOf, day, timeZone, state, data}`
with an `ETag`; an unchanged page is a 304 without a body.
- **Nothing leaves before a click on the Mac.** Each linked device has its own rights, kept beside its token hash in
  `PhoneLink/devices.json`. Only the two phone screens of the Mac's window give them: « Autoriser l’app complète sur
  … » on a linked phone, or the choices shown before a pairing code; no route, link, command or agent does. A device
  without them (every device linked before this lot) reads `state: "denied"` with `data: null`, and its actions are refused (403).
  Switches per device: journal and answers with the app, health off at first. A right withdrawn while a page is
  being computed holds: the answer is `denied`.
- A device linked as a browser (`platform: "web"`) is refused on every `/v2/` route (403).
- `GET /v2/now`: the print of each page, the running session (words typed as its intent, start, end, phase, list
  names), the running blocks (list names, stop level, end), Otto's question as a code with the title it is about,
  the questions due (morning, evening), and whether the recording is paused. Otto's notes and the questions follow
  the « answers and notes » switch.
- `GET /v2/goals`: the goals (title, « done when », why, date, measure, values, state, actions) and the lists with a daily
  time (name, time used, limit).
- `GET /v2/habits` (T-mobile D2): the habits (name, anchor, target, marks of the week and of 30 days, amounts, streak,
  the names of the lists that wait for it) and the routines (name, hour, steps, last runs). Right: the app.
- `GET /v2/checkins`: the questions of a day with the person's own answers, and the quick notes still open. Right:
  « answers and notes ». These words, the intent of a session and the names given in Goalong are the only text a person
  typed that leaves; what the Mac recorded from the keyboard never does.
- `GET /v2/focus`: the running session and what it allows (stop, pause and its gate, more minutes), the sessions planned
  today, the last session not reviewed yet (its intent).
- `GET /v2/blocking`: the rules (names of the lists, days, hours, stop level, reason, pauses left), the rules « tant que je n’ai
  pas fait… » (lists, hours, stop level, and each thing waited for: its name, amount, period, done or not) and the lists that
  can be started. Never the sites, apps or words of a list: the v1 route `/v1/block-lists` gives them as before.
- `GET /v2/settings`: whether the recording runs, each source and its state as a code, what leaves the Mac as a code, and
  the switches of this device.
- The measured pages (T-mobile D3), read only, with the figures of the Mac's own pages. The measures are read when a
  phone asks, at most once a minute, and kept in memory only:
  - `GET /v2/home`: the measured time by class and by hour or day, the day plan (title, project, start, end, state of
    each slot), the first slot of tomorrow, four goals, eight habits, the score, the lists with a daily time, and the
    seven applications or sites used most (`null` when the « journal » switch is off).
  - `GET /v2/calendar`: 1 to 42 days: slots of the plan, actions without an hour, dates of goals, and the events of
    the macOS calendar when the member linked it (title and hours; never the calendar's name, guests, place or notes).
    What comes back every day is only counted.
  - `GET /v2/journal` (« journal » switch): the rows of one day: hours, class, task name, applications and sites. A
    private stretch has no name. With the « answers and notes » switch, the answers to the questions of that day as the
    member wrote them.
  - `GET /v2/trends` (« journal » switch): 4, 12 or 52 weeks: time by class, applications, sites, task names, workouts
    done and planned. With the « health » switch (off at first), the mean sleep and steps of each week.
  - None of them holds a window title or a page address.
- Reading a page changes no list, block, plan, habit, routine or answer on the Mac, and opens no window there.
- `POST /v2/actions`: goals (`goal.add`, `goal.update`, `goal.status`, `goal.value`, `goal.action`), habits (`habit.set`,
  `habit.save`, `habit.delete`), with the « answers and notes » switch the answers (`checkin.save`) and the notes
  (`note.add`, `note.put`), and `action.undo` (ten minutes, in memory). The plan of a day (`plan.add`, `plan.update`,
  `plan.remove`, `plan.place`, `plan.finish`), the session (`focus.start`, `focus.pause`, `focus.resume`,
  `focus.extend`, `focus.stop`, `focus.outcome`), Otto's question (`otto.answer`), a new block (`block.start`), the end of a pause (`pause.end`: it only closes the list again) and,
  with the « journal » switch, what a row of the Journal counts for (`work.correct`: the window titles stay on the Mac).
  The runs of the phone (`run.add`, `run.remove`): hours, length, distance, climb and time of each kilometre, received
  and kept on this Mac only (`Runs/runs.json`, 0600). Never a position, a track or a place: an unknown field in a run is
  refused (400). No page of the v2 sends them back.
  Never sent and never accepted here: a password (a `password` field anywhere is refused, 400). No action lifts,
  pauses or shortens a block, free ones included; a test tries every action served while a « Verrouillé » list blocks.
- Each gesture is done once. `PhoneLink/actions.json` (0600, on the Mac only) keeps, for 8 days and 500 gestures a
  device, the gesture's id, the SHA-256 of its body and the answer given; it goes when the device is removed.
- Never sent by the v2: window titles, page addresses, typed or read text, captures, AI conversations, file paths,
  passwords, keys and proofs.
- `GET /v1/status` and `POST /v1/pair` name what the Mac serves (`apiVersions`, `capabilities`); nothing personal.

Local Wi-Fi (T-c1 P). For a phone without Tailscale. Off by default; the switch « Par le Wi-Fi (sans
Tailscale) » appears once the link is on, and acts only while it is on. A second listener then binds the
exact private address (RFC 1918: 10/8, 172.16/12, 192.168/16) of the first `en` interface that has one,
never `0.0.0.0`, a `utun` or a `bridge`, port 47735 (Goalong Dev: 47736). It follows the address
(checked every 30 s); without a private address nothing listens. Only private peers are served.
- Encryption: TLS 1.2 or later, with a self-signed ECDSA P-256 certificate made once on the Mac
  (common name « Goalong <name of the Mac> », 10 years, written in DER by `PhoneLinkTLS.swift`). Its key is
  made in the login keychain, not extractable, and never leaves it. Tests use a keychain of their own.
- The pairing QR code carries the SHA-256 of the certificate (`tls=`, 64 hex digits). The Android app
  pins it: any other certificate is refused, with no system authority and no name check. The code is
  shown only on the Mac, so a machine on the same Wi-Fi cannot get it.
- Same routes, tokens, limits and refusals as the Tailscale listener, and `Host` must be exactly
  `<address>:<port>`. A request with any `Origin` is refused (400) and the web page and its files are not
  served (404): a browser cannot pin a certificate, so the web page (iPhone) stays Tailscale only; the
  page says so.
- Limits: a phone linked by Wi-Fi works only on the same local network. If the router gives the Mac a
  new address, the phone must be paired again (the page advises reserving the Mac's address in the
  router). If the certificate is lost (keychain reset), a new one is made and the phones pair again.
  The macOS firewall may ask once more for the new port.

Uploaded days are accepted from 62 days back to tomorrow. Goalong sends nothing on its own: it only answers. The exact contract is kept with the task notes
(`.orchestrateur/T-c1-liaison-contrat.md`); the security inventory lists it as `network.phoneLink`.

## Honest limitation

The main app is not App-Sandboxed. Source-level restrictions on these reviewed paths are not an
OS-enforced network deny. The chosen website receives the disclosed fields and token; its account
isolation, token revocation and sharing enforcement require separate server-side validation.
Verify the exact source and bundle with [`BUILD-VERIFICATION.md`](BUILD-VERIFICATION.md).
