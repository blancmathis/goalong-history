# Blocage (Cold Turkey intégré)

Blocage is an optional module. The member blocks websites and apps, now or on a weekly program, can
lock a block so it cannot be stopped before its end, and can freeze the whole Mac. The whole
experience is one page of Goalong (`DashboardSection.blocking`).

Target: parity with Cold Turkey Blocker Pro, as far as macOS allows.

| Cold Turkey Pro | Goalong |
| --- | --- |
| Block websites and applications | Lists of sites and apps |
| Start now / schedule (hours, days) | « Bloquer maintenant » + weekly program per list |
| Allowlist ("block everything except") | List mode « Tout bloquer sauf » |
| Locked block, cannot stop, survives quit/restart/uninstall | Lock kinds + program lock; Standard level in the app, Strict level with a system component (see « Niveau strict ») |
| Frozen Turkey | « Geler le Mac » |
| Breaks and allowances | Breaks (N × M min per day) and quota (X min per day) per list |
| Unsupported browsers blocked | Browsers whose address Goalong cannot read are covered during a site block |

## Module convention (shared with Ambiance)

- `UserDefaults` key `goalong.module.blocking.enabled`, default `false`. Read through
  `GoalongModuleStore` (`Sources/LocalHistoryApp/GoalongModules.swift`), cheap, never starts anything.
- Off: no `BlockingController`, no timer, no observer, no window, no file under `Blocking/`, no
  permission request, no system component. The sidebar entry **Garde-fous** (⌘3, one page since
  docs/spec-blocages-20261110.md) holds the block rules and the red screen; it stays visible and only offers the switch.
- On: the page Garde-fous can start blocks and programs. Turning the module on creates
  the controller and reads the store; nothing is blocked until the member starts a block or a
  program.
- Off is refused while anything is locked (locked session, locked program, freeze) and while any
  started block or program window other than `free` runs, a `typing` one included (C8-04: off would stop
  it without its text). Off with nothing of this kind stops every block, removes every window and
  unregisters any system component.
- Settings › Modules holds the switch (one row per module).

## Rules from the owner

- Lists come from the member only. Never from the work-definition agent, Jev, analytics or history.
  Static suggestions (a fixed catalog the member taps to add) are allowed; nothing is added without a
  tap.
- Reuse the existing observation (`ContextMonitor` / `ContextProvider`) and the Jev window technique
  (`JevWarningPanel`: non-activating `NSPanel`). No second polling observer of the foreground.
  App activation, launches and AX focus/title events sample at once; the fallback poll
  (`ContextMonitor.blockingPollInterval`) stays 0.75 s after input in the last 15 s or without
  reliable AX coverage, 2 s / 5 s when idle, 60 s while locked or displays sleep (unlock and wake
  resample at once).
- Visual design (page, veils, shield) is done by the design session. Plumbing never edits
  `BlockingPage*.swift` or `BlockingShieldViews.swift`.

## Vocabulary (French UI)

| Concept | UI word |
| --- | --- |
| List (Cold Turkey "block") | Liste |
| Mode block / allowlist | « Bloquer ces éléments » / « Tout bloquer sauf ces éléments » |
| Manual session | Blocage (« Bloquer maintenant ») |
| Weekly windows | Programme (blocking) / Plages protégées (red screen) |
| Sidebar page holding both | Garde-fous |
| Lock kinds | Libre / Difficile / Mot de passe / Verrouillé |
| Program lock | « Programme verrouillé jusqu'au … » |
| Quota | « X min par jour » |
| Breaks | « Pauses » |
| Frozen Turkey | « Geler le Mac » |
| Friction instead of a block | « Ralentir » (list action), « Renoncer » / « Continuer » |
| Cover without closing | « Recouvrir sans fermer » (list action) |
| Protection level | Standard / Renforcée |

The red screen reuses this program model (`BlockProgram`, range locks, `programWeakening`) for its
own ranges, with one intensity per range: see `docs/BRAISE.md` « Garde-fous et plages protégées ».

## Data model

Code: `Sources/LocalHistoryApp/Blocking/BlockingModel.swift` (types are fixed; logic may be added in
extensions elsewhere).

Store: `~/Library/Application Support/LocalHistory/Blocking/blocking.json`, directory 0700, file
0600, no symlinks, schema version 1. Each save swaps the new file in atomically (`RENAME_SWAP`) and
keeps the replaced generation as `blocking.previous.json`. At launch, an unreadable, unknown-version
or missing `blocking.json` gives way to the previous generation; a damaged file is set aside as
`*.damaged.json`, never deleted. When neither is usable the state starts empty and the page says
so. While Goalong runs, its in-memory state is the reference: a file changed under it is set aside
and rewritten. A store error refuses edits; it is never a lock and never stops « Quitter ».
`locked-until` holds the end of the latest lock (Unix seconds) for `uninstall.sh`; absent = no lock.

- `BlockList`: `id`, `name`, `mode` (`block` | `allowOnly`), `sites: [BlockSiteRule]`,
  `apps: [BlockAppRule]`, `program: BlockProgram`, `quotaMinutesPerDay: Int?` (1…720),
  `breaks: BlockBreaks?` (count 1…12 per day, minutes 1…30), optional
  `exceptions: [BlockSiteRule]?` and `keywords: [String]?` (absent = empty).
  Exceptions use the same normalized host/path as sites. Keywords are trimmed, lowercased,
  NFC, 2…40 characters, at most 50 per list, unique after case/diacritic folding.
  These additive fields keep schema version 1 and old files decode unchanged.
- `BlockSiteRule.pattern`: normalized `host[/path]`. Domain normalization: trim, lowercase, drop
  scheme, `www.`, credentials, port, query, fragment and trailing `/`; IDN to punycode. A domain
  matches itself and its subdomains. Paths match on a segment boundary (`/shorts`, `/shorts/x`,
  not `/shortsx`).
- Local services support `localhost:port[/path]`, `127.0.0.1:port[/path]` and `[::1]:port[/path]`,
  with an explicit port from 1 to 65535. Host and port match exactly; aliases, other ports and
  subdomains are not included. Credentials, query and fragment are discarded. Other IP addresses,
  empty hosts and single-label hosts remain unsupported. A local service needs an ordinary list
  entry: there is no global loopback exemption. Adding one to a protected allow-list still requires
  the native stop/password flow. Listing a browser app in `allowOnly` never allows all its sites.
- `BlockAppRule`: `bundleIdentifier`, `name`, optional `windowTitle` (T-060 L4, see « Window title »).
- `BlockProgram`: `ranges: [BlockProgramRange]` (`id`, `weekdays: Set<Int>` ISO 1 = Monday … 7,
  `startMinute`, `endMinute` in 0…1440; `end <= start` means it ends the next day, `lock:
  BlockLock?` — absent = `free`, read through `effectiveLock`), `lockedUntil: Date?`.
- `BlockSession`: `id`, `listIDs`, `start`, `end`, `lock` (`free` | `typing` | `password` | `locked`),
  `origin` (`manual` | `program(rangeID)`).
- `BlockDayUsage`: per local day, per list: quota seconds used, breaks taken, current break end.
- `BlockFreeze`: `start`, `end`, `mode` (`shield` | `lockScreen`), `allowedApps: [BlockAppRule]`.
- `BlockingDocument`: `version`, `lists`, `sessions` (manual), `usage`, `freeze`, `clock` (see
  « Clock »).

## Rules

**Matching.** A target is the foreground app (bundle id) plus, for a browser, its URL and ephemeral
keyword evidence from its tab/window title. A list is
*active* when a manual session includes it or one of its program ranges contains now. For an active
list that is not on break and has no quota left:

- `block` mode: the app is blocked if its bundle id is listed; the site is blocked if a rule matches.
- `allowOnly` mode: every regular app is blocked unless listed, except browsers, which follow the
  site rules: a site is blocked unless a rule matches. Browser internal pages (`about:`,
  `chrome://newtab`, `edge://newtab`, Safari start page without URL, `favorites://`) stay allowed.

Several active lists combine: blocked if any active list blocks.

Within a browser list, evaluate in this order: an explicitly blocked browser app; an allowed
internal page; a matching URL exception in `block` mode; a matching keyword; existing site rules.
An exception permits the URL only in its own list and never reopens an explicitly blocked browser
app. `allowOnly` ignores exceptions, and keywords can block even a listed allowed site.

Keywords match whole words, ignoring case and diacritics (`é` = `e`): `sex` does not match `essex`
or `sex2`. A phrase matches consecutive words. URL matching uses the observed host and path,
with `.`, `/`, `-`, `_` as separators; never query, fragment or credentials. An explicit loopback
port remains part of the in-memory address. Title matching
can therefore catch a Google search such as « école - Recherche Google » without reading its query.
Keywords do not apply to non-browser apps.

**Window title (T-060 L4).** An app rule may carry `windowTitle: {match, pattern}` with `match`
`prefix` | `contains` | `regex`. Several rules for the same bundle id combine with OR; a rule without
`windowTitle` covers the whole app. `prefix` and `contains` ignore case and accents. `regex` is an ICU
pattern of at most 256 characters, compiled once and matched on the first 1024 characters of the
title; an invalid pattern is refused by `validate`. `block`: the app is blocked only while the title
of its focused window matches. `allowOnly`: the app is allowed only while it matches. Unreadable title
(no window, AX error): `allowOnly` blocks after the same 3 s as an unreadable address (an activation
starts a fresh window and leaves a cover in place); `block` does not block. Goalong reads the
focused window's AX title only for the app in front and only when an active list holds a condition
for its bundle id; the observation keeps the keys of the matched conditions, never the title, and
the title is never written or logged. A title change without an app change is seen by the regular
sample (about 1 s). Trigger apps take no condition. An older build ignores the key: the rule then
covers the whole app (stronger in `block`, wider in `allowOnly`), and a rewrite by that build drops it.
Under a lock (« stricter only »): in `block`, each rule must stay or widen (adding a condition to a
listed app, or narrowing one, is a weakening); in `allowOnly`, each rule must stay, narrow or go
(adding or tightening a condition is stricter; widening or removing one is a weakening). A
`contains` condition widens a `prefix`/`contains` whose pattern holds it; a `prefix` widens a longer
`prefix`; a regex only equals itself.

**Never blocked.** Goalong itself, Finder, Dock, `loginwindow`, SystemUIServer, Control Center,
Notification Center, Spotlight, `SecurityAgent`/`coreautha` prompts, screensaver, and any process
whose activation policy is not `.regular`. The list is a constant reviewed in tests.

**Quota.** For an active list with `quotaMinutesPerDay`, targets the list would block stay allowed
until today's used seconds reach the quota. Usage grows only while such a target is in the
foreground, unlocked screen, not idle more than 2 min. Day boundary: local midnight.

**Breaks.** For an active list with `breaks`, the member may take a break (`count` per day, `minutes`
each). During a break the list blocks nothing. Breaks are allowed even when locked: they were chosen
before the lock. A break cannot start inside a freeze.

**The session timer during a pause (T-portage E1).** A pause policy and a list's `breaks` carry an optional
`stopsTimer` (absent = the timer goes on). When true, a pause taken during a Concentration session moves the end of
the session and of its block later by the whole granted time, in the same commit (`timerPauses` in the document);
« Continuer » gives back only the untaken part, so the block never ends before its first end. Going back from
« S'arrête » to « Continue » is a weakening.

**Lock kinds (manual sessions).**
- `free`: « Arrêter » ends it.
- `typing`: « Arrêter » asks to retype a random 120-character text (letters and digits, no
  look-alike characters, paste refused). Correct = ends. Only that path ends it: turning the module off is
  refused while it runs; quitting Goalong or restarting the Mac keeps it, and it resumes at the next launch until its end.
- `locked`: cannot be stopped. It ends at `end`.

**Program lock.** While `program.lockedUntil > now`, the list can only get stricter: adding sites or
apps, adding or lengthening ranges, lowering the quota, removing breaks are allowed; removing,
shortening, raising the quota, adding breaks, changing the mode, deleting the list are refused.

**Range lock.** Each program range carries its own lock (`BlockProgramRange.lock`, chosen in the
range popover under « Arrêt »). A window of the range blocks with that lock: `free` stops with
« Arrêter » for today, `typing` asks for the typed text, `password` for the blocking password, and
`locked` cannot be stopped before the window ends. A `password` range without a valid password
counts as `locked`. While `program.lockedUntil > now`, every window of the program is `locked`,
whatever its range lock. Choosing `password` needs a blocking password set first.

**Named passwords (T-060 L2a).** `BlockingDocument.passwordProfiles` (optional, at most 16) holds
named passwords `{id, name (1…40 characters), lock}`; `lock` is the same PBKDF2 credential as the
global `passwordLock` (same derivation, own tries and own waits). A `password` range, session or
held window may carry `passwordProfileID`; nil = the global blocking password. Only that password
stops it, lightens its lists, passes its pauses or lets Goalong quit over it: the global password
does not cover a profile, nor the reverse. A profile that is unknown, deleted or unreadable counts as a
missing password: the rule holds as `locked`. Saving a range that names an unknown or unreadable
profile is refused. Changing the profile of a protected `password` range is a weakening (same refusal
as lowering its lock). A profile is changed only while no block or range uses it, and deleted only
once no rule names it; renaming is free. « Quitter » asks each needed password in turn. The floor copy
(`BlockingFloor`) keeps the profiles like the global password: a lost profile comes back, a replaced
credential is restored, tries and waits never go down. Managed in « Protection » under the blocking
password; the range popover offers the profile once one exists. Builds before L2a ignore
`passwordProfileID` and read such a range as a global-password range (or `locked` without one).

**Named passwords, second half (T-060 L2b).** Red-screen ranges and held windows carry the same
`passwordProfileID` (in the red-screen ranges file; builds before L2b read it as global). Each active
window holds its own key; one stop field never lifts windows of two different passwords (« arrêtez-les
une par une »). The brightness lock of the page, « Jev » and « Surveillance » keep the global password
(a Surveillance rule cannot take a profile). « Maintenant » and the « Séance » of the rule editor take a
profile for the session and its red-screen window; a missing or unreadable profile refuses the start.
Rules show and group by `(lock, profile)`; the rule editor, the range editors (lists and red screen) and
the composer show the profile picker under « Mot de passe », with « Nouveau mot de passe… ». Pauses have
no key of their own: a pause gated by « Mot de passe » asks the key of its rule or block (`PausePolicy`
unchanged). With no profile defined nothing changes.

**Range lock can only rise.** While the list is stricter-only, saving a program is refused if any
minute covered at a given lock strength (`typing` < `password` < `locked`) would lose that coverage:
a range keeps or raises its lock, never lowers it (« le verrou d’une plage peut seulement monter »).
Lengthening a range or adding a range at any lock stays allowed.

The red screen's ranges and its brightness lock reuse this rule (docs/BRAISE.md « Garde-fous et
plages protégées », « Verrou de luminosité »): a protected brightness lock can only get darker
or stricter until its end, and arms the guard like a protected range.

Any block in progress whose lock is not `free` (manual session or program window, `typing`,
`password` or `locked`) also makes its lists stricter-only until its end.
During either lock, adding keywords and removing exceptions are allowed; removing keywords or
adding/widening exceptions is refused in French. Replacing an exception is removal plus addition
and is refused even when the replacement narrows its scope. The same protection applies to
password-protected lists.

**Freeze.** `shield`: a full-screen Goalong shield on every display, kiosk presentation options
(no Dock, menu bar, app switching, force quit, session termination); allowed apps can be opened from
the shield and are the only apps allowed to the front. `lockScreen`: lock the session at start and
again within 2 s of every unlock until the end. Both: maximum 24 h, minimum 5 min, always locked.
Shut down and restart stay possible (never trap the Mac); at the next login the freeze resumes if not
over.

**Clock.** Locks end at a wall-clock `end`. Within one boot, keep `(wall, continuous uptime)` pairs:
if the wall clock jumps forward more than 60 s beyond the elapsed continuous time, push every locked
end forward by the jump. Persist the last seen wall time every minute; after a reboot, a wall clock
earlier than the last seen time keeps the remaining durations. Documented limit: across a reboot a
forward clock change cannot be detected by the app alone.

**Time zone.** Blocking follows a time-zone change while the app runs (system notification, or
the next refresh). A protected program window in progress (any lock except « Libre ») is held at
its current end, like after a clock jump, so the change cannot end it early. The usage day in
progress (quotas, breaks, attempts, earned time) keeps its key until its old midnight, so a quota
never resets early; the day can only get longer. After that, future programs, the next usage day
and the timers use the new zone. The window hold is written to disk at once (no one-minute wait),
so a kill right after the change keeps it. The usage day carry lives in memory: if Goalong restarts
during the old day, the usage day uses the new zone at once. Braise, Concentration and the Screen Time archive also follow
the new zone; the menu bar uses it at its next refresh.

### A routine that blocks lists (T-portage E2)

`Routine.block` (Habits/RoutineBlocking.swift) names lists and a limit. The engine reads it through
`BlockingController.routineRules` and computes the blocks beside the programs (BlockingRoutines.swift): origin
`.routine`, never in `sessions` or `heldPrograms` (validation refuses it), always « Libre ». The window goes from the
hour of the routine to its limit (15 min to 6 h, never after 4:00) and ends when the routine is brought to its end.
« Arrêter » writes `programSkips[routine id]` until 4:00 the next morning. A setting changed during its window keeps at most
what was in force; the rest starts with the next window. « Nouvelle interface » off: no routine is read.

### A rule « tant que je n'ai pas fait… » and passes (T-deblocage D1b)

`untilRules`, top level of `blocking.json`: lists, one to three things to do (see D2 below), days,
start, limit hour, lock, passes. An older build ignores the key and keeps it (`unknownKeys`). An unreadable rule is kept as it is and
blocks nothing; the others stay read. `BlockingUntil.swift` is the pure calculation, `BlockingUntilEngine.swift` the hooks.
- A day goes from 4:00 to 4:00, a week from Monday 4:00. Blocks are computed beside the programs: origin `.until`, never in `sessions`
  or `heldPrograms` (validation refuses it). A window that is not « Libre » keeps its day and its end across a zone change (`untilHeld`).
- Not done: closed, whatever is left of the quota, the grace or the earned minutes; the quota is not spent. Every reader goes through
  `BlockingRules.quotaAllows(…blocks:)`. Done: this rule opens until the end of the period; the others stay.
- Not found or unreadable: closes nothing. Not read yet at launch: closed ten seconds at most.
- « Nouvelle interface » cannot be switched off while a rule that is not « Libre » closes its lists: its three switches ask
  `GoalongNewInterface.offRefusal` first, and say which rule and until when at the latest. A preference changed by another way opens
  nothing: such a rule goes on, in its next windows too, and what is done is still read (`untilFactsWhenOff`). « Libre »: off closes nothing.
- Outside its window too, a protected rule keeps the module « Blocage » on (`moduleOffRuleStop`: its stop is asked, « Verrouillé »
  refuses) and keeps the named password it uses: neither deleted nor changed.
- The Mac clock set forward or back does not move a window: time is the trusted one (`BlockingClock`). After a restart with the clock
  set back, a window in progress under « Verrouillé » or « Mot de passe » keeps the time it had left; it can last longer, up to the
  limit hour read on the clock. A clock set forward across a restart is not seen (the known limit of the trusted clock).
- Created or changed during its window: acts at the next one (`since`).
- Passes (`BlockPasses`, also on the ranges of a rule with fixed hours, same id = one counter in `passUses`): one write lowers the
  counter and sets `programSkips` until 4:00, or the end of the range. Passes that add up (`keep` above `count`) count from the write
  of the setting, not from the first use (`startPassCounters`). The period keeps its absolute end: no zone and no date gives one
  back. Refused, with nothing taken, when none is left, under « Verrouillé », or when another block would keep the app closed.
- While it closes, a rule and its passes are read-only at every level. Otherwise anything easier asks the stop of the rule, at any time.
  Protected rules and counters are in the protected copy (`ProtectedFloor`). `block-list put` and `apply` never erase a rule nor its
  passes: a range given without `passes` keeps its own, and so does a range changed in the week editor
  (`BlockingRangePopover.changed`). `blocking evaluate`: `quota.allows` is false while such a rule closes the list.
- What is done comes from `Habits/` through `UntilLinks`, wired in `BlockingRuntime.apply`; any tick, run, new name or deletion makes the
  engine read again at once. A habit counts by its ticked civil days; « C'est fait » ticks the day of the window (at 1:00, the day before)
  and notes it in `HabitBook.declared`. Only a simple habit can be waited for. A routine counts when it reached its last step with one done
  at least (`RoutineRun.isWhole`, never `block.over`); begun again and left, it stays done; started before 4:00, it is on the day before.
- Screens: `Blocages/BlocageUntilRow.swift` (one line per rule in « Blocage », one for unreadable rules), `Blocking/BlockingUntilCover.swift`
  (« C'est fait », « Continuer la routine », « Passer »). A click goes through `BlockingEnforcementBackend.screenAct` to `answer(_:asked:target:)`:
  one write, then the engine decides what opens. A refusal is said on the screen. « C'est fait » has no key. The app is covered, never closed.
- A protected rule that closes now refuses that its habit or routine be deleted, lose a day or a step, or change kind (`refusal`).
  Under « Mot de passe » and « Verrouillé », at any time (`untilHoldRefusal`).

**Several things, and what the Mac measures (T-deblocage D2).** `things` holds one to three things, `need` is `all` (« Tout ») or
`any` (« Une au choix »). Besides `habit` and `routine`: `work` (minutes), `focus` (`sessions` or `minutes`, finished sessions,
breaks left out, a session counts from 15 minutes), `training` (`runs`, `TrainingRun.finished`), on a day or a week, 4:00 to 4:00.
- A thing not found or not planned that day is passed over; none left: the rule closes nothing and says so.
- `Habits/UntilMeasures.swift` reads the same files as Habitudes, on the Mac only: every 30 s while a rule waits for a measure
  (every 5 min far from its hours), never without such a rule. « Vérifier maintenant » reads at once.
- A measure never opens by doubt. Not read yet: closed. Paused, off, undefined, unreadable, or too much time not seen: closed, with its
  reason and « C'est fait » for it alone, noted as declared. Under « Mot de passe » and « Verrouillé », a recording paused or off,
  the hole it leaves, and time never classed offer no « C'est fait »: the recording has to go on, and the time can be classed.
  Known limit: a time zone changed while a rule waits, with another date, puts its measure back to 0 until the period ends.
- `untilMarks`: a goal reached or declared stays done until its period ends, even if the figure goes down, and after a relaunch.
  The marks of protected rules are in `ProtectedFloor`: one that the copy does not know is dropped.
- While a rule that is not « Libre » still waits for work, time classed « hors travail » cannot be classed again as something else, nor the
  definition of work changed (`UntilLinks.reclassifyRefusal`). Time never classed can still be answered.
- A thing removed, replaced or lowered, a thing added under « Une au choix », « Tout » turned into « Une au choix »: easier, so the stop is asked.
- A build of D1b reads `work`, `focus` and `training` as unknown: that whole rule closes nothing, its line says « Ne bloque rien », and
  the rule and its marks are kept. An older build ignores `untilRules`.
- `BlockDefaultLock` (Réglages): the stop level a new rule starts with. « Verrouillé » is never one. No existing rule changes.

## Ralentir (friction)

Decision 2026-10-04 (owner). A list can slow a target down instead of blocking it. Evidence: the
one sec field experiment (Grüning, Riedel, Lorenz-Spreen, PNAS 2023; 280 people, 6 weeks) cut actual
openings of target apps by 57 %. The option to give up had the strongest effect, the waiting time
helped too, the deliberation message did nothing. So: a delay, a « Renoncer » button, no message.

**Model.** `BlockList` gains `action` (`block` | `slowDown`, absent = `block`), `slowDownSeconds`
(3…60, default 10) and `continueMinutes` (1…60, default 10). Additive optional fields, schema stays 1;
an older build ignores them and blocks, which is stricter.

**Rule.** For an active `slowDown` list (not on break, quota left), a target it would block is
slowed instead. If any active `block` list blocks the same target, the block wins.

**Site.** The site veil covers the browser window with the target's name, a countdown of
`slowDownSeconds`, « Renoncer » (enabled at once: closes the tab like a block) and « Continuer »
(enabled when the countdown ends). « Continuer » allows that host (or app) for `continueMinutes`;
after that, the next sample in front shows the veil again. One fact line, no advice: « 3e fois
aujourd'hui ».

**App.** On activation or launch, the app is hidden (`hide()`, never terminated: the member may have
work in it) and the same panel appears, non-activating, centred on the active screen. « Continuer »
unhides and activates it; « Renoncer » leaves it hidden.

**Counts.** `BlockDayUsage` gains, per list: `slowDownShown`, `renounced`, `continued`. The page
shows them; `goalong friction [DAY]` prints them.

**Lock.** Under a program lock or a locked session, `block` → `slowDown` and lowering
`slowDownSeconds` or raising `continueMinutes` are refused (weaker); `slowDown` → `block`, raising
the delay, lowering `continueMinutes` are allowed (stricter).

**Freeze.** Unchanged: a freeze ignores `slowDown` lists.

## Recouvrir sans fermer (T-060 L1)

A list can cover a target instead of closing it. Nothing is terminated, hidden or killed: the app and
the tab keep their work.

**Model.** `action` gains `cover`. Strength: `slowDown` < `cover` < `block`. On disk a cover list is
written `"action":"block","cover":true`, so an older build reads a block (stronger, never a
data reset); the decoder also accepts `"action":"cover"` (CLI input). `cover:true` with
`slowDown` is refused. `block-lists` prints `action: "cover"`; `block-list show` prints the stored
form (`action: "block"`, `cover: true`).

**Stacking.** The strongest active list acts: block, then cover, then slow down.

**App.** When a covered app is in front (activation or sample), Goalong puts a panel over every
screen and Space (`canJoinAllSpaces`, `fullScreenAuxiliary`, under the menu bar) and takes the
keyboard. It says the app, the list and the range end, and offers « Revenir à <app> »: the last
regular app in front that no list stopped (else « Passez à une autre app avec ⌘⇥ »). Goalong in
front keeps the cover. It falls when an allowed app (or an exempt app such as Finder) comes in
front, when the covered app quits, or when the rule no longer covers it (range end, pause, a
stronger rule). Background samples never cover.

**Site.** The usual veil covers the window but the tab is never closed, even for an unreadable
address; it drops when the address is allowed.

**Allow-only.** With `cover`, any unlisted app in front (exemptions aside) is covered.

**Lock.** Under a lock only a stronger action is accepted: `slowDown` → `cover` → `block`.
`block` → `cover` and `cover` → `slowDown` are refused. The page only offers stronger choices.

**Limits.** The site veil does not take the keyboard. An older build that rewrites the file drops
`cover` (the list stays a block).

## Observation (reuse, no second observer)

`ContextMonitor` gains a blocking-only mode:

- It runs when `BlockingController.needsObservation` is true (an active or upcoming-in-60-s list with
  apps, sites or keywords, or a freeze), even if Computer History is off, manually paused or under the
  privacy stop.
- In that mode it samples and calls the blocking sink, but records nothing, feeds neither Jev nor
  activity analysis, and keeps no snapshot after the sample.
- When Computer History is capturing normally, the same samples feed the sink: no extra sampling.
- The sink receives `BlockingObservation`: bundle id, pid, window frame (AX, screen coordinates),
  browser flag, URL (host + path, plus an explicit port for loopback services) when readable,
  private-window flag, at, and a set of
  configured, folded keywords matched in this sample's title. It never contains a raw title.
- Private windows follow the same site, exception, keyword and quota rules as any window. The
  blocking reader reads their address (host + path) and, while keywords are active, their title,
  in memory only, for one sample. The private flag stays on the observation, so the recorder, Jev,
  analytics and diagnostics never keep them, and `blocking.json` keeps only `[list UUID: count]`.
  Unknown apps go through the normal address read in every window. Exclusions of Computer History
  do not hide URLs from the blocking sink (they are privacy choices for history), but the URL never
  reaches the recorder.
- Keyword title reading happens only in the blocking reader, while at least one currently active
  list has keywords. Upcoming lists alone do not enable it. No keyword title read happens without
  active keywords; private windows are read like other windows. The raw title is
  consumed within one read, never cached, compared in `BlockingObservation`, recorded, logged,
  or sent to Jev, analytics or diagnostics. Matching evidence contains configured rules only and
  is recomputed each sample. A pending tab action rechecks its matching keywords before closing.
- Existing privacy classification remains separate: it already reads window `AXTitle`,
  descriptions and chrome labels to detect private markers, even without keywords and in private
  windows. These labels are discarded. Without keywords its 30-second flag cache is unchanged;
  with keywords the flag is recomputed before every sample. Thus the literal prohibition of
  **all** `AXTitle` reads without keywords is not met by this existing classifier; the keyword
  path adds no title read without active keywords.

App launches and activations also arrive through the existing `NSWorkspace` notification path in
`AccessibilityEventMonitor`; reuse it, do not add another one.

## Enforcement, Standard level (in the app)

- **App blocked**: `terminate()`, then `forceTerminate()` after 1 s if still running; show the app
  notice (`BlockedAppNotice`) for 4 s, non-activating, top centre of the active screen. A blocked app
  that relaunches is terminated again (no loop limit while blocked).
- **Site blocked**: cover the browser window frame with the site veil (`BlockedSiteVeil`), a
  non-activating panel that absorbs clicks, follows the window frame on every sample, and sits above
  the window (level `.floating`). Then stop the page: press the browser's « Fermer l'onglet » menu
  item through AX (fallback: `⌘W` posted to that pid). The veil stays 1.5 s after the tab changes,
  then fades.
- **Private window during a site block**: the same site, exception, keyword and quota rules apply.
  A private window whose address stays unreadable falls under the unsupported-browser rule below.
- **Unsupported browser**: a known browser (the configured browser list plus
  `BlockingRules.otherBrowsers`) whose URL stays unreadable for 3 s while a site block is active is
  treated as blocked (« Navigateur non pris en charge »). An app that only shows web content
  (Electron apps, Mail) is not a browser: app rules apply to it, so « Tout bloquer sauf » blocks it
  unless listed. An unknown app becomes a browser for one sample only when its address is read.
- **Accessibility missing**: app blocks still work; site blocks are flagged on the page
  (`siteBlockingAvailable == false`) and every known browser is treated as unsupported.
- **Persistence**: on launch, the controller restores sessions, usage and freeze before the first
  window appears. Launch at login is required while anything is locked: the controller registers
  `SMAppService.mainApp` if needed and shows its state. While a locked block runs, turning launch
  at login off (Settings, onboarding, Braise) records the choice but keeps the item. When nothing
  needs it any more, Blocage removes an item it registered or kept itself if the member's choice
  is off (`blockingForcedLoginItem`). It never removes an item the member turned on, and it never
  re-registers, during the same lock, an item removed in System Settings.
- **Quit**: while anything is locked, « Quitter Goalong » explains it cannot quit and offers to
  close the window. (A forced quit is covered by the Strict level.)

Windows: reuse the `JevWarningPanel` technique. Blocking windows sit above Jev's.

## Strict level (Renforcée)

Decision 2026-10-04 (owner, after GPT Pro `gptpro#bfb651`): **later**. Standard ships first. Strict
is decided together with a move to Developer ID + notarization, which every variant needs: the SDK
states « Apps that contain LaunchDaemons must be notarized » (`SMAppService.h`), a root component
must not ship from the current non-notarized build, and Network Extension needs Developer ID. The
move changes the designated requirement (leaf « Apple Development: … » today), so every member grants
macOS permissions again once.

Target design when it starts (Pro's plan, checked against the code):
- **A package, not the app bundle.** A root daemon `blockingd` (`/Library/PrivilegedHelperTools`,
  `/Library/LaunchDaemons`, root:wheel) keeps commitments, deadlines and quotas, and refuses early
  unlocks. A session companion `Goalong Protection.app` (root-owned, its own `SMAppService.agent`)
  owns observation, veils and app termination under the member's UID. A separate signed `.pkg`
  installs both only when the member turns Strict on; « off » means none of it is installed. A daemon
  inside the main bundle was rejected: moving the app to the Trash then force-quitting ends it
  without a password, so it adds little over Standard.
- **Root keeps commitments, not commands.** XPC with `setCodeSigningRequirement` (macOS 13) per
  role. The app and the CLI share one signing identity, so neither gets mutation rights: only the
  companion. Messages: `hello`, `status`, `prepareCommit`, `commit`, `tighten`, `requestBreak`,
  `endBreak`, `requestRemoval`, `reportHealth`; never a path, command, URL, PID or end date from a
  client. `BlockingEnforcementBackend` is an effects adapter and is not exposed to root as is.
  Visited URLs never reach root.
- **One observer.** `ContextMonitor` sampling is extracted; in Strict the companion owns it and feeds
  history only under its existing consent. The companion needs its own Accessibility approval.
- **Time.** Deadlines on `mach_continuous_time` + boot id; across a reboot the remaining time never
  grows. A forward clock change plus a reboot can still end a lock early (accepted: no time server).
- **Safety.** Freeze ≤ 24 h, locked program horizon ≤ 7 days, a store failure leads to recovery and
  never to an endless lock, a visible and slow safety exit from the freeze, an admin recovery tool
  outside the app. No `hosts`, `pf`, immutable flags or configuration profiles.
- **Network, later.** Blocking before page load and in background tabs needs a
  `NEFilterDataProvider` system extension: a separate phase with its own consent and tests.
- **Promise.** Strict makes « quit Goalong » an act that needs the admin password. It does not stop an
  administrator who wants to remove it.

Lots: 0 contract and distribution, 1 `BlockingPolicyCore`, 2 IPC + daemon, 3 observation extraction
+ companion, 4 product integration, 5 packaging and lifecycle, 6 network filter. No merge to `main`
before Developer ID and recovery tests on a dedicated Mac.

## API for the UI

`@MainActor final class BlockingController: ObservableObject`, created only when the module is on.

- Published state: `lists`, `activeBlocks: [BlockingActiveBlock]` (session or program window: lists,
  start, end, lock, breaks left, break end, quota left), `freeze: BlockFreeze?`,
  `nextProgramStart: (listID, Date)?`, `siteBlockingAvailable`, `browsers:
  [BlockingBrowserSupport]` (name, bundle id, supported), `protection: BlockingProtectionState`,
  `error: String?` (French).
- Lists: `save(_:)`, `delete(_:)`, `editCheck(_ new: BlockList) -> BlockingEditCheck`
  (`allowed` | `refused(String)`), `suggestions: [BlockSuggestion]` (static catalog).
- Rule edits: `addException(_:to:)` (raw URL string), `removeException(_:from:)`
  (`BlockSiteRule`), `addKeyword(_:to:)`, `removeKeyword(_:from:)` (strings), all returning
  `BlockingEditCheck`. Additions normalize and deduplicate; refusals preserve the list.
- Pure explanation: `BlockingController.explain(url:title:list:) -> BlockingMatchExplanation`
  with `blocked`, a typed `reason` and a French `message`. It evaluates one list's matching rules,
  without sessions, quota, breaks or the unreadable-browser fallback. It consumes an
  optional title for that call only. Runtime `activeKeywords` enables the sink's title reads.
- Sessions: `start(listIDs:until:lock:)`, `stop(_:typed:)`, `typingChallenge(for:)`,
  `takeBreak(listID:)`, `endBreak(listID:)`.
- Program: part of `BlockList`; `lockProgram(listID:until:)`.
- Freeze: `startFreeze(until:mode:allowedApps:)`.
- Installed apps for pickers: `installedApps() async -> [BlockAppRule]` (Applications folders, with
  icons fetched by the view).

Every refusal returns a short French reason the page shows as is.

## Tests

- Module off: building the app model creates no controller, timer, window or file under `Blocking/`,
  requests no permission.
- Normalization and matching (subdomains, path boundary, IDN, rejected inputs).
- Exceptions/keywords: per-list precedence, browser-app priority, ignored allowOnly exceptions,
  whole words/diacritics/phrases, URL tokens without query/fragment, title evidence, lock edits in
  both directions, validation limits, old-file decoding and guarded title reads.
- Activity: overnight ranges, ISO weekdays, DST days, several lists, allowOnly with internal pages,
  never-blocked set.
- Quota and breaks across midnight; breaks while locked; no break in a freeze.
- Locks: stop refused; typing challenge; stricter-only edit matrix; program lock.
- Clock jump forward within a boot extends locked ends; unreadable store never unlocks.
- Blocking-only observation records nothing and feeds neither Jev nor analysis.
- All existing checks stay green: `.github/workflows/macos.yml` commands,
  `scripts/verify_source_security.sh`, `scripts/generate_support_source_allowlist.py --check`.

## Engine handoff (Standard level)

The design commit ships the page, the veils, the frozen shield, the module switch, the model and an
in-memory `BlockingController` skeleton. The engine work completes it without changing the UI.

- **Do not edit** (design owner): `Blocking/BlockingPage.swift`, `Blocking/BlockingPageLists.swift`,
  `Blocking/BlockingWeek.swift`, `Blocking/BlockingShieldViews.swift`, `GoalongModulesSettings.swift`.
  Host these views in windows; do not restyle them. If the UI API above must change, keep it
  source-compatible and say so in the report.
- **Scope**: the store (path, modes, atomic writes, versioning, unreadable = stays locked); controller
  timers (refresh at each boundary and at least every 15 s while something is active or upcoming;
  nothing at all while idle), `needsObservation`; the blocking-only mode of `ContextMonitor` and the
  sink; every item of « Enforcement, Standard level »; quota accounting and breaks (the veil's
  `onBreak` calls `takeBreak`); the freeze (shield on every screen with kiosk presentation options,
  kept apps launchable; lockScreen mode with relock); the clock-jump rule; launch at login while
  locked; quit refusal; the browser support list; `BlockingEnforcementBackend` with the Standard
  backend only. No privileged component, helper, daemon, pf or hosts change: that is the Strict
  level, decided separately.
- **Module off** must stay inert (see « Module convention »): no controller, timer, window, file,
  observer or permission request.
- **Tests**: everything in « Tests » above, and fix the existing tests the design commit broke (the
  sidebar now uses `DashboardSection.sidebarSections(modules:)`; Réglages has a new `.modules` pane).
- **Inventories**: add new sources to the support allowlist and the security artifacts
  (`scripts/generate_security_artifacts.py`); update `docs/PERMISSIONS.md` and `docs/GUARANTEES.md`
  for what the module may do once on. No network use.
- **Checks**: `swift build`; the full suite with an isolated `HOME` (two `ChatGPTRecapTests` keychain
  failures are known there); `scripts/verify_source_security.sh`;
  `scripts/generate_support_source_allowlist.py --check`; `./scripts/audit_privacy_boundaries.sh`.
  Never run two `swift build` at once in one worktree.

## Standard engine implementation notes (2026-10-04)

- The page API and design-owned views are preserved. Schema 1 gains optional `clock`,
  `heldPrograms` (locked program windows extended after a clock jump), and `programSkips`
  (a free program stopped for its current window); old schema-1 files remain readable.
- An unreadable/invalid store preserves the last good in-process state and refuses edits only.
  It is never a lock: module-off and « Quitter » stay available. Scheduled deadlines still end normally; an initially unreadable
  store reports an error because missing rules cannot be reconstructed. No store is created while
  the module is off or an enabled module is completely empty.
- Locked allowlists can only shrink by set inclusion (replacing one allowed rule with another is
  refused); quotas can decrease or be removed (no quota means immediate blocking). Removing a
  program lock is refused. A freeze cannot be replaced or shortened while it runs.
- Breaks end at local midnight; usage and break counters reset then. Unreadable browser
  URLs (private or not) fail closed during an eligible site block, including while a quota remains, because no
  address can establish eligible quota accounting. Explicit browser internal pages stay allowed.
- Program times use civil calendar times: a missing DST time advances to the next valid time;
  a repeated time uses its first occurrence. Touching/overlapping windows are merged.
- Screen-lock freeze uses the fixed macOS Control-Command-Q shortcut (no private API, executable,
  helper or shell), with a one-second relock timer while unlocked. Starting it without
  Accessibility is refused in French. If Accessibility is revoked during the freeze, enforcement
  falls back to the shield until it becomes available again. The Standard level cannot prove that the shortcut actually
  locked the session; use shield mode if the OS shortcut is changed or ineffective.
- Shield uses hideDock/hideMenuBar, disableProcessSwitching/disableForceQuit/disableHideApplication.
  `disableSessionTermination` is deliberately omitted: Apple documents that it also disables
  shutdown/restart, contrary to the owner's escape requirement. Kiosk options apply only while
  Goalong is foreground. Allowed apps are launched explicitly from the shield.
  Reference: [Apple presentation options](https://developer.apple.com/documentation/appkit/nsapplication/presentationoptions-swift.struct).
- Continuous time is `mach_continuous_time` (includes sleep). Login-item registration is the main
  app only, with actual SMAppService status published and approval/failure exposed through the page error; permission approval remains the member's action.
- A dormant scheduled program keeps one one-shot boundary timer (next start minus 60 seconds).
  Periodic refresh is limited to active/upcoming/locked work; an enabled module with no pending
  session, program, lock or freeze has no timer. This is the necessary interpretation of
  “nothing while idle” to make automatic starts work. Module-off remains completely inert.
- No destructive live-app/keyboard tests are run against the member's current applications.
  Injected-backend tests establish controller dispatch and rules; physical multi-display kiosk,
  browser-specific AX menu behavior and actual lock/unlock timing remain device acceptance checks.

### Known Standard bypasses

1. Force quit / SIGKILL / process suspension or crash removes all panels and enforcement; deleting
   the app by hand and an unapproved/disabled login item prevent recovery. `uninstall.sh` refuses
   while a lock is active (override `GOALONG_UNINSTALL_DURING_LOCK=1`). Permission/updater relaunches and
   system-directed termination also leave a recovery gap. Another user, recovery/safe mode or
   another OS is outside the process boundary.
2. The member owns the preferences and store. Disabling the module in defaults while Goalong is
   stopped, deleting the store directory or both generations, replacing them with valid JSON,
   restoring an older copy, changing app bundle IDs or moving/replacing the app defeats this level.
   A damaged or deleted `blocking.json` alone gives way to the previous generation; this is not
   cryptographic tamper resistance.
3. Only foreground targets are observed. Background downloads/audio/network use, another browser
   window, offscreen tabs, very quick app/window switches and page execution before tab closure
   can escape. Quota gaps after missed/stale samples are not invented; eligible accounting is
   capped at 15 seconds per interval and can undercount when the process is stalled.
4. Browser identity and AX URL/menu exposure are best effort (private-mode detection only
   decides what history drops). Undetected
   wrappers, spoofed AX metadata, disabled Accessibility, a rejected
   AX/Command-W operation, remapped shortcuts, full-screen Spaces/window ordering and an unknown
   browser without a usable window frame can defeat site enforcement. Missing Accessibility is
   shown and known browsers are covered; it does not grant the app power to stop network traffic.
5. A same-boot forward clock jump is corrected. A forward clock change across reboot, edited clock
   metadata, or a killed process before the minute checkpoint cannot be detected reliably.
6. A regular app may refuse termination during the one-second grace; another user/protected
   process and the reviewed system/non-regular exceptions are intentionally never terminated.
7. Kiosk limitations, allowed-app windows, Mission Control/Spaces/system UI and changed OS lock
   shortcuts remain escape surfaces. Screen locking cannot be guaranteed without a stronger
   component. Shutdown/restart stay possible and resume depends on Goalong launching at login.
8. The design-owned typing field rejects multi-character growth, but cannot distinguish an
   individual pasted character or automated keystrokes from typing; the controller receives text,
   not trusted input provenance. Standard provides a friction challenge, not input attestation.

### Engine verification and local delivery (2026-10-04)

- `swift build`: passed (exit 0).
- Full `swift test` with an isolated `HOME`: 1,561 tests, 48 skipped, 0 failures, 283.6 seconds.
  `BlockingEngineTests`: 30 tests, 0 failures. The two previously known isolated-HOME
  `ChatGPTRecapTests` keychain failures did not reproduce in this run.
- `scripts/verify_source_security.sh`: passed (exit 0).
- `python3 scripts/generate_support_source_allowlist.py --check`: passed (exit 0).
- `./scripts/audit_privacy_boundaries.sh`: passed (exit 0).
- Workflow script validation/regressions: 58 commands, all exit 0. Full packaging, install,
  opt-in rendering and physical browser/multi-display/lock-screen tests were not run for this
  engine handoff. No live app was terminated and no lock shortcut was sent during verification.
- Logs: `/tmp/goalong-blocking-build.log`, `/tmp/goalong-blocking-tests.log`,
  `/tmp/goalong-blocking-security.log`, `/tmp/goalong-blocking-privacy.log`,
  `/tmp/goalong-blocking-workflow.log`. The isolated HOME path is recorded in
  `/tmp/goalong-blocking-test-home.txt`.
- Local commits: `c8457e1` (rules/store/calendar), `5d6012d` (Standard backend), `75af45c`
  (lifecycle/observation/accounting and regression tests), followed by the documentation/inventory
  commit. Branch: `feat/cold-turkey-engine-20261004`; no push or PR. All design-owner files preserved.


## Blocage + engine (2026-10-08)

Spec: `docs/BLOCKING-PLUS-20261008.md`. This engine is stacked on the exceptions/keywords
implementation (#77). Schema remains 1. `BlockList.reason`, `triggers`, `earn` and the new daily
usage fields are optional; old documents decode unchanged. The presentation model now lives in
`BlockingPlus.swift`; SwiftUI view bodies are unchanged, and the new UI is a separate delivery.

### App Intents feasibility gate and fallback

The gate was recorded in `.blocking-plus-work/REPORT.md` before engine work. On Swift 6.2.4,
`AppIntent` and `SetFocusFilterIntent` compile in a SwiftPM executable, but the probe produced no
`.swiftconstvalues` and no `Metadata.appintents`. The available metadata processor returned exit 0
while warning that it extracted no relevant symbols. `scripts/build_app.sh` has no metadata step,
and system discovery was not proved. This is a **NO-GO for this delivery**, not proof that SwiftPM
can never support App Intents. No Xcode project or native intent action is shipped.

The documented fallback is app triggers. `BlockTriggers.focus` and `.focus` origin are reserved;
setting `focus: true` is refused explicitly, and unsupported Focus sessions fail validation.
There is no fabricated Focus-state observer. Apple's actual filter contract uses
[`SetFocusFilterIntent`](https://developer.apple.com/documentation/appintents/defining-your-app-s-focus-filter)
with calls on activation and default parameters on deactivation; that contract remains unverified
in Goalong's delivered bundle.

For Shortcuts, use **Exécuter un script shell** with the existing local CLI (Goalong and both
Blocage/Concentration modules must be running/enabled):

```sh
# Copy list UUIDs from this read-only command:
/Applications/Goalong\ History.app/Contents/MacOS/goalong block-lists
# One free Concentration session which also blocks the selected lists for 25 minutes:
/Applications/Goalong\ History.app/Contents/MacOS/goalong session start --intent "Concentration" --minutes 25 --block LIST_UUID
# Stops that free session and its own phase block; no earned reward for cancellation:
/Applications/Goalong\ History.app/Contents/MacOS/goalong session stop
```

`--block LIST_UUID` can be repeated. These existing commands do **not** provide the two proposed
native actions, a typing lock, or a global stop of all free blocks. The session stop path refuses
a locked current phase and cannot stop unrelated password/typing/locked blocks. Do not advertise
these shell examples as native App Intents parity. See `docs/CLI.md` for installation alternatives.
No command above was run against the installed app during implementation.

### Reason and attempts

`reason` is trimmed and limited to 1…140 Swift characters; an empty edit clears it. It remains
editable under password/program/hard locks. `BlockingListFeedback` supplies the member's sentence,
`reasonLine` in French quotes, `attemptLine` from the second attempt, and `earnedLine`.
`BlockingVeilPresentation.feedback` and the app enforcement block's `feedback` refer to the list
actually selected for presentation, including sessions containing several lists. The Standard
backend retains confirmed app-notice data as `appNoticeFeedback`. Rendering those new lines is
left to the separately owned UI.

Only a confirmed backend presentation records an attempt. A continuous veil or repeated
reenforcement is one event. Leaving and returning to a blocked target (or a fresh app activation)
can record another event; the same list + normalized host/app bundle identifier within 10 seconds
is deduplicated, even across day boundaries. A path change on the same continuously blocked host
does not create another target. Unreadable addresses use the browser bundle identifier
for in-memory deduplication. A readable private address is deduplicated by host like any other,
in memory only, and never retained. Slow-down presentations
keep their existing counters; a firm quota-exhaustion block can count as a blocked attempt.

Only `[list UUID: count]` is persisted as `BlockDayUsage.blocked`, alongside the existing local
`usageHistory` (366 days maximum). Dedup keys and targets remain in memory. There is no Jev,
analytics, site, network or diagnostic export of the reason or these counters.

### Running-app triggers

A configured app activates one free session with origin `.trigger(listID)` while any configured
app is running, including in the background. The existing workspace launch/activation blocking
path refreshes the inventory; the existing controller timer also checks
`NSWorkspace.runningApplications` every five seconds while app triggers are configured. This
covers launches when no observation lane is active and quits (there is no existing termination
registration in this checkout). No new workspace observer, AX reader, history subscription or
permission is added. Unconfigured/off modules have no inventory reads or polling timer.

The last app quitting removes that trigger session by the next five-second check. Relaunch
reconciles persisted trigger sessions against the current inventory, preserving independent
manual/program/commitment sessions. Explicitly stopping a free trigger suppresses it for the
current running-app episode; after all its trigger apps quit it rearms. This suppression is
in-memory and ends when Goalong relaunches. While locked, trigger apps can be added but cannot
be removed (including removing the whole optional configuration).

Goalong and every `neverBlocked` app are refused as triggers. Duplicate/empty identifiers and
empty names are refused. A block-list trigger cannot be in that list's blocked app rules; in an
allow-only list it must be an allowed app. Browser site rules still apply separately.

### Earned quota

`BlockEarn` defaults to 25 work minutes / 5 reward minutes / 60 daily cap minutes. Validation
requires a quota and work 10…120, reward 1…30, cap 5…240. For each eligible list a normally completed
Concentration session adds `floor(work-phase seconds / (workMinutes × 60)) × rewardMinutes × 60`,
limited by the remaining daily cap. Work-phase time is elapsed session time with Pomodoro breaks
and skipped work excluded; it is **not** a Jev verdict or a measurement inferred from history.

Normal completion means the scheduled end (`.completed`) or an explicit manual
`stopSession(outcome: .done)`, including an open session. A bare manual stop, partly/not-done stop,
app-close recovery, module disable or unfinished session grants nothing. Changing the review
outcome later does not grant or replay rewards. Focus persistence must succeed before Blocking
receives the completion. The reward and its optional `earnedSessionIDs` receipt are written in
the same Blocking document, so repeated delivery/relaunch cannot pay the same session twice.

`earnedSeconds` is credited to the local day of the session's actual end; a session spanning
midnight credits its ending day, and a completion detected after midnight can credit history
instead of the new day. Effective quota is base quota plus the recorded earned seconds in every
enforcement/accounting path, including programs, app-force-termination admission and deferred
site actions. Lowering a cap or turning earn off stops/reduces future grants; it does not revoke
time already earned that day. While locked, enabling earn, lowering its work threshold, or
raising its reward/cap is refused. Disabling it, raising the work threshold and reducing
reward/cap are permitted. Remove earn together with a quota if removing the quota.

### Soft limit (T-060 L3)

A quota list may carry `softLimit {warnMinutes?, graceMinutes?, graceSites?}` (minutes 1…30, at most
200 sites, sites only with a grace; refused on a list without quota). Additive field, schema stays 1.
- Warning: once a day per list, when the quota left is at most `warnMinutes` and above 0, while a
  matching target is in front. A quiet banner (non-activating panel, no focus, 6 s) with only the
  list name and the minutes. Marked in `usage.softWarned` before it shows.
- Grace: once the quota is used, the veil and the Blocking page offer « Finir en cours (+N min) »
  once per calendar day. `usage.graceStarts[list]` keeps the trusted start; it resets with the
  usage day. Inside `BlockingRules.quotaAllows` a running grace counts as quota left, so
  `decide` (enforce and `blocking evaluate`), the HUD (`.grace`), tab close and friction agree.
- Grace sites: while the grace runs, only list addresses that match `graceSites` pass; the rest of
  the list stays blocked. Apps are never in a site grace. When the grace ends the block returns.
- Under a lock: adding a grace, raising `graceMinutes`, widening or emptying non-empty
  `graceSites` are refused (weaker). Lowering or removing the grace, removing sites, and any
  `warnMinutes` change are allowed. Taking the configured grace is allowed under a lock.

### API for the separate UI

- `setReason(_:for:)`, `setTriggers(_:for:)`, `setEarn(_:for:)` → `BlockingEditCheck`.
- `addAppTrigger(_:to:)`, `removeAppTrigger(_:from:)` → `BlockingEditCheck`.
- `editCheck(_:)` / `save(_:)` enforce the same normalization, limits and lock constraints.
- Published `attemptsToday: [UUID: Int]`, computed `totalAttemptsToday: Int` (saturating sum),
  published `earnedMinutesToday: [UUID: Double]`, `feedback(for:) → BlockingListFeedback`.
- `BlockingVeilPresentation.feedback`, `BlockingActiveBlock.feedback` on app enforcement,
  `StandardBlockingBackend.appNoticeFeedback` carry the selected list's display data.
- `creditEarnedTime(for: FocusSession) throws → [UUID: Double]` is the Concentration completion
  hook (newly granted seconds per list), not a UI action to award arbitrary minutes.
- `runningApps` initializer injection provides fake workspace inventories for tests; production
  uses the existing `NSWorkspace` inventory. No new observer lifecycle belongs to the UI.

Tests cover reason limits, all new lock fields, confirmed attempts and deduplication, per-target/
per-list counters, midnight and local persistence, background app launch/quit, the actual timer
with a fake inventory, trigger refusal/relaunch/free-stop behavior, earn floor/cap/receipts,
Pomodoro breaks/skips, normal versus cancelled completion, quota enforcement and old-file decoding.

## Garde-fous: one page, one module (T-050 lot C)
- Visible name of the page and of Réglages › Modules: **Garde-fous**. Blocage and Concentration are one row and one
  switch there. The two keys (`goalong.module.blocking.enabled`, `goalong.module.concentration.enabled`) and their
  stops stay separate: the switch sets both, and each part keeps its own refusal (locked block, protected « Surveillance »).
- Vocabulary (S8): « Pause » only lifts a rule for a moment; « Repos » is the short phase of a Pomodoro; « Suspendre
  l’enregistrement » stops recording; « Désactivée » is an off rule; « Tout le Mac » replaces « gel ».
- Identifiers, storage keys and gallery keys keep their old names.
