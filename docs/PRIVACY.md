---
context_room:
  id: assurance.privacy.local-history
---

# Privacy model

## Default state

On a new install, Computer History, Apple Screen Time, AI conversations, ChatGPT analysis,
external verification and launch at login are all off. The canonical state is
`~/Library/Application Support/LocalHistory/capability-consent.json`, written atomically with
mode `0600`. A missing, unreadable or future-version file fails closed to everything off.

Automatic update checks are the exception: they do not depend on this file. Community builds check the
signed Sparkle feed on GitHub once at launch and then hourly by default. The check sends no history
data or system profile. GitHub receives ordinary connection metadata such as IP address and user
agent. Users can turn off background checks in Réglages › Avancé and still check manually.

## Data Goalong may keep after consent

- foreground app, bundle identifier and accessible window/control context;
- cleaned website address when exposed by the browser and allowed by the user;
- clicks, grouped scrolling, coarse shortcut/navigation activity, typing count and duration;
- lock, sleep, focus, pause and suppression transitions;
- local seals, memories, one normalized record per observed Screen Time day, bounded Computer History and daily recap output;
- for AI conversations only: provider, stable ID, original source reference, timestamps, size,
  fingerprint, status and bounded offsets.

Goalong does not record screenshots, video, microphone, system audio, clipboard contents,
passwords, raw typed characters, exact key codes or reconstructed text.

## Direct-source conversations

Codex, Claude, OpenCode, Gemini and Copilot adapters read the provider’s original local storage
in read-only mode. Conversation text may exist transiently in memory for the current view or an
explicit daily analysis. It is never written as a Goalong transcript, blob, snapshot, version or
normalized conversation archive. Missing, deleted, inaccessible, replaced or changing sources
produce explicit bounded states.

## Disclosure and external processing

Exports contain only selected disclosure. Manual exports require an explicit action; the separately enabled website schedule uses its saved reviewed selection.
Optional ChatGPT analysis is a separate consent: Goalong prepares a bounded context, starts the
fixed local Codex `app-server`, and keeps only the bounded derived recap/proof. Disabling analysis
stops the runtime but does not delete an already generated recap. Clearing history (all of it,
a period or chosen days) also erases the saved recaps of the cleared days, with their local proof package and encrypted response capsule.

The retired commitment uploader remains excluded. The Sparkle update check contacts only the signed release feed and sends no history data. The optional website
sender is an explicit disclosure path, described below and in [`NETWORK.md`](NETWORK.md).

The [selected website analysis](SITE-ANALYSIS.md) is separate from daily analysis: it
uses only the reviewed JSON file and an isolated ChatGPT login, without reading native
archives or provider conversations. Its editable text draft stays transient until an
explicit protected file export; website import remains a separate user action.

### Optional current-action context for Jev

Jev's existing separate consent remains required. **Concentration → Agenda → Donner à Jev
l’action en cours** is an additional preference, disabled by default. While a focus session
is explicitly linked to a planned task, it makes that task's title and next action eligible
for the existing TypeSafe request. These are the member's selected texts and may contain
personal information. No other task fields, task links, documentation contents, agent
questions or answers are imported into this supplement.

The supplement exists only for the request. It never changes the saved definition of work.
It is omitted in full if it cannot fit alongside the complete work criteria and the
observations already selected by the ordinary payload builder; the omission is shown locally.
Turning the preference off or changing the active action invalidates pending classification
results. An already-started request may have reached the service and cannot be recalled.
The endpoint, existing consent checks, exclusions, pause rules and request limits are unchanged.
See [Jev monitoring](JEV-MONITORING.md#action-du-plan-en-cours--accord-séparé).

### Website disclosure

`export-site` reads an existing normalized Screen Time archive without refreshing Apple data,
opening provider conversations, modifying source history or contacting a server. Its default v2
payload contains the saved day's device names, kinds, source totals, timezone and provenance.
The user can narrow the devices and explicitly include application durations, measured hourly
usage, domains observed on this Mac, or the saved bounded recap. Missing hourly evidence stays
unknown. Website durations explain browser time and are not added to Screen Time totals.

The default website payload contains no transcripts, captured event bodies, typed characters, full URLs, local paths or source fingerprints. Optional recap text and explicitly selected contextual-rhythm excerpts can contain personal information, including a title, URL or path mentioned within that text. Rich context stays optional and requires its existing local consent. Review the exact preview before sending; selected text is not guaranteed anonymous. Source
consent remains required for every requested detail. Full options and limits belong to
[`CLI.md`](CLI.md#website-export-and-account-submission).

**Envoyer cette journée** (the one-off send button), `send-site`, or the explicitly enabled website schedule sends the selected fields, using the specifically chosen
upload-token file. The native sheet remembers the origin and token-file path, not the token value,
and keeps scheduling off until the reviewed-preview activation button is used. The schedule runs only while the app is open, sends yesterday after the chosen hour, and stops on errors. It can reuse the selected devices, fields and domains; it never includes recap text or recap sections. It never repeats a one-off comment or a past contextual-session interpretation, and any active mask excludes domains. Disabling a native source stops later access; it
does not retract data already submitted to the site. Manage website copies and sharing there.

The native sender cannot grant a sharing audience. Existing website rules for circles, friends,
lists or public sharing can apply to newly submitted dates and fields, so an upload is not a
promise that the data remains private. The receipt states `sharing: "managed-on-site"` and
`verification: "unverified"`. Local signatures and source descriptions do not mint a verified
website badge. Website authenticity verification remains a separate future feature.

### Pre-transmission masking and rhythm

The native mask list matches application names or identifiers exactly, ignoring case. Matching names and IDs are replaced by neutral entries while each source duration remains intact. Any active mask excludes website domains and recap free text from the payload. Source files remain unchanged. The recipient-side mask on the site is a different control.

The native sheet loads a saved recap for local review; no part is selected by default. A separate action can generate that recap through the existing agent flow. The session studio reads an explicitly chosen interval after Computer History consent, preserves unknown boundaries, and lets the user select context excerpts before analysis. An isolated ChatGPT connection or another chosen agent may annotate those fixed episodes. Evidence references and the request fingerprint are checked. Associations and interpretation remain editable; timelines, source context and clock times have separate opt-ins. Any mask removes all session narrative and evidence before upload. This data never certifies attention. See [CLI](CLI.md#session-rhythm-and-pre-transmission-choices).

## Durable foreground-day summaries

`activity-days/<yyyy-MM-dd>.json` stores only closed past-day intervals, app names and IDs,
domains, hashed context keys, coverage reasons and input/passive-evidence totals. No window
title, full URL, visible text, transcript, typed characters or task assignment is stored.
Files are atomic, 0600, capped at 2 MiB and 20 000 intervals; the directory is 0700.
Summary retention is indefinite by default and separately configurable. Day/interval/entry
deletions invalidate affected summaries; clearing local history removes them. Before raw
events expire, retention validates their summary or preserves the original journal.

Computer memories (`memories/`, `computer-history/` and its optional Codex copy) stay until the
person deletes them, but the text seen on screen that they quote leaves them when the original
visible text expires (30 days by default). Sentences, counts, durations, titles of windows and
source proofs stay. This applies to memories written since this rule; earlier ones are not changed.

An automatic unclear work verdict may be re-asked at most three times on different observed
days with five minutes of evidence. The most recent visible-context excerpt stays transient,
is redacted and name-masked, and requires reviewed permission to share visible text for
that application and site. Summary maintenance performs no external analysis or send.

## Developer metadata (2026-10-03)

With AI-conversations consent, T3 metadata can be grouped by project without reading thread titles, messages, payloads or diffs. Separately consented, explicitly selected repositories expose reflog timestamps/action words and FSEvents file counters; commit subjects and file contents are not decoded. Only selected repository names/roots are saved as configuration. File journals contain opaque project IDs and counts, never file paths, and follow detailed-event retention/deletion. The separately selected recap section sends bounded project aggregates without paths and is omitted under global exclusions. See [Developer activity](DEVELOPER_ACTIVITY.md).

## Optional system-source lanes

Goalong can note when an application uses its microphone or a video device is running. It
never opens a capture stream and never records sound or images. Call presence follows the
Computer History consent, recording pause and `captureCallPresence` setting. Only intervals
and application metadata are kept in private `calls/` files, with detailed-event retention.

« Agenda et rappels » has a separate Goalong consent and macOS Calendar / Reminders permissions.
EventKit is read-only; titles and calendar names are cached in memory only. Imported Health
provides bounded numerical context. `notes/` stores a user-written day note (280 characters)
without automatic expiry; day/history deletion removes it. Each new recap lane has a separate,
default-off sharing flag, applies exclusions and masks text before the outgoing field limit.
These lanes never add time to foreground activity. See [API and limits](SYSTEM_SOURCES.md).
