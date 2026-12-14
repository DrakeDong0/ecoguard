# EcoGuard

EcoGuard is a local Chromium extension and macOS menu bar app for managing unused resources. The browser extension automatically unloads eligible idle tabs using page safety checks, session activity tracking and alarm-based scheduling (chunks 03–05). Its popup provides an inactivity threshold, pause/resume, tab/site protection, restore-last-unloaded, manual close-unloaded-tabs, history export and confirmed reset controls. Browser implementation, automated real-Chrome acceptance and local release packaging are complete; the native save-picker check remains manual. Native read-only resource sampling, periodic application observations, inactivity/enrollment policy and bounded local storage are implemented (chunks 07–08). Guarded native action APIs and an independent suspension watchdog are implemented (chunk 09). The native menu, settings, enrollment/protection controls, recommendation panel, action confirmations, export and reset are implemented (chunk 10). Offline browser fixtures and a bounded disposable native workload with raw CPU/RSS observations are implemented (chunk 11). Validated paired browser/native import, observed deltas and optional labeled energy modeling are implemented (chunk 12). Full verification and audited local release packaging are implemented (chunk 13). Installation/removal instructions, safety notes, manual acceptance walkthrough and completion checklist complete the implementation handoff (chunk 14). Live/manual acceptance and resource measurements remain separately pending.

Start with [installation, updates and removal](INSTALL.md) and [safety/data notes](SAFETY.md). Use the [manual acceptance walkthrough](ACCEPTANCE.md) to record live checks and the [completion checklist](COMPLETION.md) to distinguish implemented deliverables from outstanding evidence.

## Build and verify

Requirements: macOS 13 or later, Apple Command Line Tools with Swift 5.9 or later, Node.js 20 or later with npm, and Python 3. All dependencies are platform frameworks or standard libraries. No package installation, paid service or account is needed to build locally.

```sh
npm run verify
```

This validates the extension, runs browser, native, evaluation and release-audit tests, builds both components and the disposable workload, verifies native signatures and checks native status, live self/system sampling and workload lifecycle behavior. It also audits release ZIP contents, checksums, executable permissions, architecture and versions, then extracts the native ZIP and verifies its app/watchdog signatures and CLI status. It produces:

- `build/EcoGuard.app` — a native menu bar application.
- `build/extension/` — an unpacked Manifest V3 extension.
- `build/EcoGuardWorkload.app` — a separate disposable evaluation app, excluded from the menu app bundle.
- Native and browser release ZIPs, SHA-256 sidecars and a versioned JSON release manifest under `build/`. See the [local release guide](RELEASE.md) for filenames, checks and remaining acceptance work.

Individual commands:

```sh
npm run check
npm test
npm run test:desktop
npm run build:extension
npm run build:desktop
npm run build:workload
npm run test:workload
npm run test:evaluation
npm run test:release
npm run package
```

For extension-only verification and a ZIP/checksum, use `npm run verify:browser`. Run `npm run test:browser` for isolated real-Chrome acceptance, `npm run fixtures:browser` for offline test pages, and `npm run benchmark:browser -- --smoke` to verify the resource collector. The [standalone browser guide](browser/README.md) covers installation, updates, safety limits, evaluation and removal without building the native app.

## Try the native app

Open `build/EcoGuard.app` in Finder. A leaf icon appears in the macOS menu bar. The app observes regular current-user applications every fifteen seconds and tracks foreground changes. Its menu shows running/saved app rules, candidate counts, active suspension leases, **Pause monitoring** / **Resume monitoring**, **Resume all**, About and Quit. Enrollment defaults to empty, so no app starts as a recommendation candidate. Open **Settings…** to enroll eligible running apps, protect apps and change the inactivity threshold (1–1440 minutes). The menu also offers per-app controls and individual resume. Automatic behavior stops at recommendations; monitoring never lowers priority or suspends an app itself. Pause persists across app restarts, and resuming grants fresh inactivity grace.

Native preferences and the newest 1000 main-process samples / 1000 events are stored atomically in `~/Library/Application Support/EcoGuard/state.json`, with owner-only directory/file permissions. Corrupt, oversized or unsafe saved data pauses monitoring with defaults and a visible menu/Settings warning. Loading does not overwrite the rejected file; explicitly resuming replaces it with the safe state. To remove native local data, quit the app and delete that EcoGuard directory. The independent browser extension's settings are unaffected.

Open **Savings dashboard…** from the leaf menu to compare CPU and resident memory before and after approved priority changes or pauses. The dashboard shows the newest 200 successful actions, average observed reductions with separate CPU/memory reading counts, and waiting/unavailable states. Increases remain in the averages. CPU compares a complete 5–30 second interval before the action with the first complete 5–30 second interval after success; the after rate uses a new counter checkpoint rather than a monitoring interval that straddles the action. A menu refresh can reuse a completed before sample up to five seconds old. RSS uses the paired snapshots. Interrupted observations, early resumes, process changes and restarts cannot become savings. Pausing retains memory, and observed changes do not establish causation, energy savings or battery-life gains. Comparisons persist locally and are included in **Export local data…**; **Clear history** and **Reset all and pause** both remove them. Existing local data loads without requiring a reset; older actions are not retroactively assigned comparisons.

For a check that does not start the GUI:

```sh
build/EcoGuard.app/Contents/MacOS/EcoGuard --status
build/EcoGuard.app/Contents/MacOS/EcoGuard --sample
```

`--sample` prints two read-only samples of EcoGuard itself, about 250 ms apart, plus system network and power observations as JSON. To sample another accessible process owned by the current user, use `--sample PID`. Invalid arguments return exit code 2; an unavailable process or changed identity returns exit code 1 without a partial report. Nothing is saved unless you redirect the output.

The [native acceptance record](desktop/ACCEPTANCE.md) separates automated policy, action and offscreen layout checks from pending live GUI checks.

For controlled native checks, build and open `build/EcoGuardWorkload.app`. It holds a touched 256 MiB allocation, runs a nominal 50 ms CPU burst each second and exits after twelve minutes. Its window shows the private raw JSON report path. Enroll only this disposable app, then put it in the background to exercise recommendations and explicit actions. The [workload guide](desktop/WORKLOADS.md) covers bounded configuration, short command-line smoke runs, stopping, raw observations and paired-run preparation. Automated checks use small headless workloads and never enroll or control working applications.

For paired summaries, use `npm run evaluate -- manifest.json new-summary.json`. The [evaluation guide](evaluation/README.md) covers native/browser raw imports, alternating pairs, experimental conditions, null measurements, units and optional explicitly modeled energy. Smoke runs validate the tooling; they do not establish savings.

The app uses a local ad hoc signature. It is intended for development on the Mac that builds it, rather than notarized distribution. The Swift build disables SwiftPM's nested build sandbox to work inside restricted development environments; it does not change macOS security settings.

## Try the browser extension

**Restore-aware unloading:** the popup's **Check expected restore costs** option combines imported measurements with local restore outcomes to avoid unloading when the expected CPU, network or latency tradeoff is unfavorable. Sparse/uncalibrated sites keep the existing policy. [Cost definitions, calibration and lifecycle evaluation](browser/RESTORE_COSTS.md) explain the separate units and the new `npm run benchmark:restore` command.

1. Open `chrome://extensions` in Chrome 120 or later.
2. Enable Developer mode, choose Load unpacked and select `build/extension`.
3. Open EcoGuard from the browser's extension menu.
4. Save an inactivity threshold from 2 to 1440 minutes, or enable **Aggressive unloading** for a 1-minute minimum, a 30-second interaction grace, no learned-delay/frequent-use exemptions, and up to ten unload attempts per scan. Click **Save** to apply the mode. Reopen the popup to verify it persisted.
5. Eligible background tabs unload after the threshold (30 minutes by default), with interaction grace of up to five minutes, capped by the configured idle timeout. Selecting an unloaded tab reloads it. **Pause automatic unloading** stops this behavior for the current browser session; **Resume automatic unloading** restarts it. Browser restart clears pause and grants all tabs fresh inactivity grace.
6. The **Close unloaded tabs (N)** button closes the displayed selection of unloaded tabs across all browser windows, including tabs unloaded by Chrome itself. It is disabled when none are available. Active, pinned and private tabs are kept; tabs restored since opening the popup are skipped. Closing runs only when clicked, without an additional prompt, and the popup reports successes, skips and failures.
7. **Protect this tab** prevents automatic unloading until unprotected, closed or the browser session ends. **Protect this site** saves protection for the displayed hostname and its subdomains. Expand **Manage protected sites** to remove an exact saved rule, including a default rule. The popup lists matching rules so inherited parent-site protection remains visible even after removing a narrower rule. These exceptions prevent automatic unloading; the explicit close button still closes its selected unloaded tabs.
8. **Restore last unloaded tab** selects the most recent available tab confirmed as unloaded by EcoGuard and focuses its browser window. Chrome reloads the existing tab normally; closed or navigated tabs are not recreated. The displayed selection is revalidated when clicked. Tabs unloaded only by Chrome are outside this restore control. It is disabled when no confirmed EcoGuard tab is available in the current session.
9. **Export history as JSON** opens Chrome's save dialog for a local metadata-only export. Check Chrome's downloads for completion; canceling or failing an export does not erase history.
10. Under **Reset local data**, choose **Clear history**, **Reset learned delays** or **Reset all EcoGuard data**. Each presents its scope with Cancel and Confirm reset. The full reset restores the 30-minute threshold/default protected sites, clears history/learning/tab exceptions/restore records, grants fresh observation grace and leaves automatic unloading paused for the browser session. It does not close or reload tabs, change page content, clear page edit flags or delete previous export files.
11. **Clear edit protection** is available only when the current page can be inspected and is marked edited. Save work first, review the confirmation and confirm. This clears only the edit flag and restarts interaction grace (up to five minutes, capped by the idle timeout); new edits protect again. Tab/site, media and other safety protections remain independent.

For a manual check, open a disposable background tab and discard it using `chrome://discards`. Reopen EcoGuard and check that the count increases. Click **Close unloaded tabs** and verify that the tab disappears while loaded and pinned tabs remain. Also test restoring or pinning a discarded tab in another window before clicking; it must be skipped. The action reads the browser's discarded state and uses the [Chrome Tabs API](https://developer.chrome.com/docs/extensions/reference/api/tabs#method-remove), without requesting additional permissions. Chrome does not provide an atomic conditional close, so a state change between the final lookup and removal remains a narrow race.

The extension requests `storage`, `tabs`, `alarms` and `downloads`, plus content-script access to HTTP/HTTPS pages. These support local/session state, URL and tab-state checks, minute alarms and a conservative global download veto. Reload the extension, accept any updated permission prompt and refresh existing pages after updating: tracking must begin at document load. Missing page receivers remain protected. The probe retains only an edited flag and an interaction timestamp in each page; inspection returns safety flags on request without collecting typed text or field values. Nothing is sent to a server.

## Source layout

- `extension/` contains the manifest, service worker, popup, preference service and tests.
- `desktop/` is a Swift package with the core/UI libraries, menu app, resume watchdog and a separate disposable workload.
- `scripts/` contains validation, packaging and verification commands.
- `docs/Source_Traceability.md` maps the proposal to planned deliverables.
- `docs/Implementation_Status.md` records completed code milestones and remaining checks.

The full design document stays local and ignored. Generated build products and tool caches also stay out of Git.

## Second code milestone progress

The browser eligibility engine completes design chunk 03 in `extension/hostname.js`, `extension/policy.js` and `extension/learning.js`:

- Normalize hostnames and HTTP/HTTPS URLs, including international domain names.
- Match protected sites by exact hostname or subdomain boundary.
- Exclude active, pinned, audible, private, discarded, browser-protected and loading tabs.
- Apply the configured inactivity threshold and interaction grace capped at the smaller of five minutes and the configured idle timeout.
- Reject unknown tab state and missing or invalid activity timestamps.
- Protect tabs with three activations in the inclusive rolling thirty-minute window.
- Require fresh, matching safety observations and explicit absence of downloads.
- Double an exact hostname's idle delay after a confirmed rapid restore, capped at 24 hours, retaining the newest 100 learned hosts.
- Validate and preserve learned delays through preference saves, with a pure reset helper.

`evaluateBasicEligibility({ tab, activity, settings, now, paused })` provides a preliminary `candidate` result. `evaluateEligibility({ tab, activity, settings, now, paused, safety, downloadsInProgress })` combines it with reuse and safety checks and returns `eligible` plus a reason. All timestamps use epoch milliseconds. Both functions are pure; chunk 05's worker supplies live observations and performs the browser action. Saved inactivity preferences preserve normalized site protections and learning, including when upgrading older settings.

Safety observations must match the tab ID and exact URL, be no older than five seconds, and explicitly report successful inspection and safe page flags. Missing observations reject eligibility. The page probe fulfills this input contract within the documented limits of observable page state.

`applyRestoreFeedback({ settings, discard, tab, now })` returns updated settings after activation of the same confirmed discarded tab on the same hostname within two minutes, including the exact boundary. `resetLearnedDelays(settings)` removes learning while preserving other preferences. The worker persists feedback and consumes each confirmed discard record at most once. The repository foundation corresponds to design chunk 02; design chunk 01 was documentation and traceability.

## Page safety probe — chunk 04

`extension/page-safety.js` runs in the isolated top-level HTTP/HTTPS document from `document_start`. Captured edit events set a sticky flag for form and contenteditable work. Submission, form reset, hash/history navigation and BFCache restoration retain that flag. A full new document starts fresh. Trusted keyboard, pointer, touch, wheel and scroll activity updates interaction time; new documents and BFCache restores receive fresh grace. No input values, page text, media track data or embedded documents are read.

On request, the script checks audio/video playback and attached media providers, including inside open shadow trees. Muted playback and paused elements with attached streams remain protected. Loading, late-attached, hidden/unloaded, failed or oversized inspections return `inspected: false`. Inspection is bounded to 20,000 elements and 100 document/shadow roots.

`createPageSafetyClient({ tabs, now? })` from `extension/page-probe.js` provides `inspect(tab)` and `resetEdits(tab, { confirmed: true })`. Here `tabs` is the Chrome tabs API and `tab` contains the target ID and exact URL. Requests target frame 0 and time out after five seconds. The client validates the response, binds it to the requested tab and URL, strips unexpected data and produces the `safety` input for `evaluateEligibility`. Reset clears only edit protection and restarts interaction grace; it does not override media or inspection failures. Chunk 06 supplies the user-facing confirmation/control. The worker reacquires tab/download state and revalidates immediately before discarding.

Capture/sharing flags conservatively protect attached media providers; false means none observed by this DOM probe. Embedded content does not exempt a tab from unloading, and activity inside embedded documents is not inspected. Unattached capture/WebRTC streams, closed shadow trees, noncomposed edits hidden inside them and proprietary page state remain blind spots. Default protected hosts and conservative policy still apply. Automated tests execute the content script against supplied DOM/event and Chrome message surfaces; real Chrome permission, event delivery and navigation behavior remain manual acceptance checks.

## Browser worker — chunk 05

`extension/worker.js` registers browser listeners synchronously and uses one serialized queue for lifecycle events, scans, preference changes, pause and manual closing. The named `ecoguard-scan` alarm wakes the worker about once a minute; initialization and browser lifecycle wakeups recreate a missing alarm. Duplicate pending scans coalesce. There is no polling interval or persistent worker connection.

Each scan ranks candidates by longest observed inactivity, makes at most two discard attempts and requires successful preliminary and final safety probes. It rechecks downloads and the current tab immediately before calling `chrome.tabs.discard`. Tab/download events and popup mutations invalidate any earlier pending scan synchronously, even when their queued state updates have not run yet. Busy or unreadable downloads, unknown tab/page state, changed URLs and stale probes protect the tab. Browser APIs do not provide atomic conditional discard; changes after the last checks remain a narrow race.

`chrome.storage.session.browserSession` retains activity, the three most recent activations in the rolling window, per-tab protection, pause and confirmed discard records across worker shutdown. Full navigation/replacement and newly observed tabs get fresh grace; switching away from an active tab starts its idle period. Browser restart or extension reload clears session storage and starts observation again. Corrupt session envelopes pause cleanup; corrupt individual observations get fresh grace. Storage failures stop the operation and force a durable-state reload before a later retry.

Local preferences include learned hostname delays. A confirmed rapid restore doubles the effective delay, capped at 24 hours. Discard records are consumed before the preference update, preventing duplicate learning after a crash; an interrupted update can lose that one adjustment. A browser rejection or an API response that does not confirm the same discarded tab never counts as success. The local `browserHistory` holds at most 500 events containing only timestamp, tab ID, hostname, action and reason. Exact URLs are retained only in session observations for navigation binding; history excludes URLs, titles and input values.

### Browser acceptance scenarios

The isolated real-Chrome runner covers the core scenarios below; see the [browser acceptance record](browser/ACCEPTANCE.md) for observed results and limits. The native Save/Cancel picker remains a guided manual check. These scenarios also support testing other Chromium versions and headed installations.

- Reload the packaged extension, accept its permissions and refresh disposable test pages. Set the threshold to two minutes, leave one simple unedited HTTP/HTTPS page in the background and wait for a minute scan after its grace period. Check that it becomes discarded in `chrome://discards` and remains in the tab strip.
- Keep active tabs in two windows, a pinned tab, an edited form, a media-playing page and a default protected site open. None should be unloaded. An active download should veto all new unloads. Pages opened before observation without a refreshed probe should stay protected.
- Select a discarded test tab and verify normal reload. Within two minutes, this should add a doubled hostname delay under local `settings.learnedHostDelays`; inspect storage from the worker's DevTools only after the unload so inspecting does not keep the worker alive during the run.
- Pause from the popup and wait past a scan; confirm no new unloads. Resume and verify eligible tabs can unload. Use Chrome's extension service-worker stop control, then reopen the popup and confirm preferences, session pause and observation timestamps survived. Restart the browser separately and verify new grace and an unpaused session.
- Reload a background test page before its threshold expires; it should receive fresh inactivity grace. Exercise the manual close-unloaded-tabs button separately using the instructions above.

Automated tests use simulated browser/DOM surfaces, including a test that connects the real worker, transport and content-script sources. These do not establish actual Chrome permissions, trusted-event delivery, alarm timing or resource savings.

## Popup controls — chunk 06

The first half adds current-tab protection, persistent site-rule management and restore-last-unloaded. New handlers use the same popup sender checks and serialized worker queue as existing actions. Tab protection is bound to the displayed tab ID and exact URL, so a stale popup cannot silently target a different page. Site rules are validated hostnames, limited to 500, and match only the hostname itself and subdomains on a dot boundary. Removing a rule does not clear other rules, tab protection, learned delays or safety checks.

Restore uses confirmed session discard records and validates the displayed tab ID, hostname, discard timestamp and live exact URL. It skips unavailable records when finding a candidate and rejects a changed selection on click. Activation triggers the existing rapid-restore feedback path at most once. A window-focus failure is reported as partial success after selecting the tab. No new permissions are required.

Additional scenarios for headed installations and other Chromium versions:

- Protect and unprotect the current ordinary web tab; verify the button state survives popup/worker reopening and protection survives navigation. Restart the browser separately and confirm session tab protection clears.
- Protect a site, reopen the popup and verify the saved rule. Visit a subdomain and confirm the inherited parent rule appears. Remove a rule under **Manage protected sites** and confirm only that rule is removed; remaining matching rules continue protecting the site. Saved rules must survive a browser restart.
- Open a browser settings page and confirm current-tab/site buttons are disabled while saved-site management remains usable.
- Let EcoGuard unload a disposable tab, open the popup from another tab/window and use **Restore last unloaded tab**. Confirm the same tab is selected and its window is focused, with no duplicate tab. Repeat with a closed, navigated or already restored target before clicking; it must report an error and refresh the controls.

The second half completes export and reset controls. History export uses the existing downloads permission and a save dialog, initiated by the worker so closing the popup does not own the download's lifetime. JSON contains schema version, application/version, export time and at most 500 events with timestamp, tab ID, hostname, action and reason. It excludes exact URLs, titles, page contents, preferences and session observations. The popup reports that export started, rather than claiming the file finished saving.

Clearing history preserves preferences, learning, pause and available restore records. Resetting learned delays preserves history, the chosen idle threshold and exceptions; subsequent rapid restores can learn new delays. A full reset changes only EcoGuard's named storage keys and keeps unrelated keys. It first persists pause plus a reset intent in session storage, writes default settings/empty history and fresh session observations, then clears the intent. An interrupted operation is retried on a worker restart within that browser session before scans resume. Storage errors are reported; browser restart/reload still clears session state and pause according to the normal session rules.

The popup inspects current-page safety on demand and explains edit, media and detected capture/sharing protection. Edit reset requires a literal confirmed request bound to the displayed tab ID/exact URL, a fresh successful reset response and a final tab lookup. It records fresh interaction grace and preserves independent protections. Confirmation dialogs support Cancel/Escape, and controls block duplicate or overlapping resets and preference writes. No additional permissions were added.

Supplementary headed acceptance for these controls:

- Export nonempty and empty history; verify valid JSON and the documented metadata-only fields. Cancel a save dialog and confirm history remains. Check the completed download separately from the popup's started message.
- Cancel each reset, including with Escape, and confirm no data changed. Confirm history-only and learning-only resets separately and verify unrelated settings/protections survive.
- Confirm a full reset and reopen the popup: defaults, empty history/learning, no tab exceptions or restore records, and paused automatic unloading should be visible. Existing unloaded tabs and edited pages must remain untouched. Resume manually when ready.
- On a disposable edited page, cancel edit reset first, then save work and confirm it. Confirm interaction grace capped by the idle timeout, fresh edits reapplying protection, and independent media/site/tab protections remaining effective. A missing probe or changed page should leave the control disabled or report an error.

Chunk 06 implementation and browser release tooling are complete. The real-Chrome runner now exercises popup layout/dialog focus, trusted edits, alarm-driven unload/restore, download veto/completion, resets and session recovery in an isolated profile. Native save-picker interaction and permission-prompt appearance are not established by that headless run. Native automated verification and local packaging are complete through chunk 13. Full resource studies remain pending; the browser collector, offline workloads, package/checksum and standalone handoff guide are available now.

## Native resource sampler — chunk 07

`desktop/Sources/CResource/` supplies read-only macOS process and interface measurements. `ProcessSampler` in `EcoGuardCore` returns PID, owner UID, kernel start seconds/microseconds, executable path, optional main-app bundle ID, cumulative CPU seconds and RSS bytes. It brackets CPU/RSS reads with identity checks, rejects PID 0/1 and other users, and optionally requires an expected identity. Missing permissions, exited processes and identity changes produce errors rather than invented measurements. These checks narrow process-reuse races; separate libproc reads are not an atomic snapshot or authorization for process actions.

CPU percentage is the change in user plus system CPU nanoseconds divided by elapsed monotonic nanoseconds, multiplied by 100. It measures percent of **one core**, so multithreaded apps may exceed 100%. The first sample, changed identity, non-increasing clock or decreasing counter yields `null`. RSS and CPU cover only the selected process, excluding helpers and children. RSS is resident memory, not memory promised to be freed by suspension. Bundle IDs are metadata resolved only when the executable matches an app bundle's main executable; unavailable IDs remain `null`.

`SystemSampler` reads 64-bit RX/TX byte counters for non-loopback `en<number>` interfaces through `NET_RT_IFLIST2`. The names select Ethernet/Wi-Fi interfaces by macOS convention; they are not a hardware classification guarantee. Loopback, bridge and tunnel interfaces are excluded. Totals describe the system interfaces, never individual apps. Per-interface names and indices accompany the totals; deltas reject changed membership/indices, any counter rollback and overflow. No matching interfaces or an unreadable interface list yields `network: null` with a reason, rather than a zero total.

IOKit supplies the current AC/battery/UPS source independently of battery capacity. Only a present internal battery with valid current/max capacities yields a percentage; missing, malformed, ambiguous or unsupported values remain explicit JSON `null`. Charging state is retained when available. No power settings are changed, and no energy or battery-life savings are inferred.

`npm run test:desktop` exercises real self sampling, CPU units against `getrusage`, expected-identity rejection, invalid/exited PIDs, 64-bit network totals and rollback/interface checks, battery validation and explicit-null encoding. Sampler tests also observe a disposable `/bin/sleep` child, which exits normally. Chunk 09 action tests separately launch and control only their own disposable worker/controller fixtures. `npm run verify` also exercises the packaged executable's self-sampling command.

## Native inactivity policy and storage — chunk 08

`ApplicationMonitor` combines NSWorkspace activation notifications with a fifteen-second timer. Workspace bundle/executable metadata must match libproc observations. Unknown foreground state blocks candidacy; new processes, changed bundle metadata, focus departure, wake/session changes, monitoring changes and observation gaps longer than 45 seconds grant fresh grace. Activity uses monotonic time and is never restored from saved samples. At most 256 regular applications are observed per tick; missing, inaccessible and excess apps cannot become candidates.

`ApplicationPolicy` requires explicit enrollment, a known regular non-system app identity owned by the current user, a fresh sample (at most five seconds old), known background status, and thirty minutes of observed inactivity by default (validated settings: 1–1440 minutes). A candidate must use at least 2% of one core **or** 200 MiB main-process RSS. Missing CPU does not become zero; known RSS can independently satisfy the memory threshold. Candidate checks do not deliver recommendations or consume cooldowns. The session activity tracker provides a bounded, per-bundle thirty-minute cooldown for presentation/dismissal by the later recommendation UI.

Apple/system paths, EcoGuard itself, known browser, terminal, IDE, communication and password-manager bundle families remain protected even when enrolled. Explicit protection overrides enrollment. The built-in family list is conservative rather than an exhaustive classifier of all third-party software; unknown identities fail closed, and enrollment is always explicit. Chunk 09 action APIs repeat these identity/protection checks using fresh live observations.

`DesktopStore` validates the entire versioned JSON document, unique bounded bundle-ID lists, identities, units and measurements. Each write uses a private staging file, fsync and atomic rename. History and samples retain the newest 1000 each; documents larger than 8 MiB, symlinked storage directories/files, public files, invalid values and unknown schemas recover to paused defaults with a warning. Failed writes pause the running monitor. System network/power remain available through `--sample`; this milestone persists main-process observations, not per-app network or energy estimates.

Native tests cover policy identity/foreground/protection exclusions, exact inactivity/resource/freshness/cooldown boundaries, PID and bundle changes, activity reset and bounded storage/corruption handling. They use supplied policy observations, self sampling and temporary storage, without monitoring or controlling working applications. Native menu interaction, real focus/sleep behavior and overhead targets remain manual/evaluation checks.

## Guarded native actions and recovery — chunk 09

`ApplicationMonitor.lowerPriority` and `suspend` back chunk 10's explicit UI controls, with no CLI action mode. Each action rechecks live Workspace bundle/executable metadata, kernel identity, enrollment, explicit/built-in protection, foreground status, observed inactivity and resource evidence. Lower priority requires acknowledgement of the supplied relaunch warning, raises niceness to at least 10 and never raises a process already at a lower priority. macOS may require relaunching the target to restore normal priority. No energy benefit is inferred.

Suspension requires a process-bound, single-use confirmation no older than thirty continuous seconds, checked again after watchdog startup. The supplied warning explains that app audio, downloads, synchronization and unsaved work cannot be inferred, and that suspension retains memory. Already stopped targets are rejected. The separately packaged `EcoGuardWatchdog` uses a bounded ready/armed pipe handshake and owns both SIGSTOP and SIGCONT. No stop occurs if startup, readiness, arming or final authorization fails. Owning both operations avoids a controller issuing a late stop after its watchdog has already resumed and exited.

Each lease has a sixty-second continuous-clock deadline, including sleep time. Controller exit or loss of its pipe requests earlier recovery; the watchdog also handles TERM/INT/HUP by requesting resume. The monitor requests recovery on foreground activation, pause, protection, unenrollment, settings/session changes, storage failure and normal quit. **Resume all** is always in the menu. Every C mutation checks current-user ownership, PID/start time and executable immediately before its syscall; PID 0/1, self and changed identities are rejected. Only individual main processes are targeted. Kernel identity checks narrow the final PID-based syscall race but cannot make it atomic. A sleeping machine cannot run recovery until it wakes; killing both controller and watchdog remains outside the guarantee.

Action history separates attempts, successes and failures, with reason and optional observed before/after niceness. It remains bounded to 1000 entries and reads older recommendation/dismissal records. Recovery proceeds even if history cannot be saved. Watchdog completion is collected on monitor ticks; no durable recovery event can be written by a controller that has crashed. Live GUI focus/sleep behavior and user confirmations remain manual acceptance checks.

`npm run test:desktop` compiles the C code with `-Wall -Wextra -Werror` and builds a test-only `.app` fixture under `build/desktop-tests/`. Integration tests verify real priority changes, stop, timeout/explicit/pipe-loss resume, actual disposable-controller death, startup/authorization failure, already-stopped rejection and identity mismatches. They never enroll or signal working apps. A restricted sandbox may deny `setpriority`; these tests require permission to lower priority on their own workers. The fixture is excluded from the release app.

## Native controls and recommendations — chunk 10

The menu lists application resource snapshots, current candidate counts, enrollment/protection controls, suspended processes, individual resume and **Resume all**. **Show app** resumes an EcoGuard lease for that process and activates its existing app so you can review work and close it through its own interface. EcoGuard never quits or force-quits another app. In **Settings…**, enrolled and protected bundle rules remain visible even after an app exits, so you can remove saved rules. Built-in protection cannot be removed. Paused monitoring permits an explicit **Refresh apps** snapshot without restarting observation or granting action eligibility. Periodic updates preserve an unsaved inactivity-field edit.

Eligible enrolled background apps can produce a small corner recommendation with their name, configured inactivity reason and main-process CPU/RSS observations. Routine presentation uses a nonactivating panel and does not make it the key window. **Review recommendation…** in the menu explicitly makes an existing recommendation keyboard reachable; Escape dismisses it. There is at most one panel, at least a minute between automatic presentations, and a thirty-minute per-bundle presentation/dismissal cooldown. The panel expires after a minute, disappears when its target loses eligibility and is suppressed during settings, menu tracking and user dialogs. Observation after restart begins with full inactivity grace.

**Lower priority…** and **Pause for 60 seconds…** each display their own Cancel-first confirmation. The action repeats live identity, foreground, enrollment/protection and inactivity checks after confirmation. CPU uses the latest completed monitoring interval only while that same process sample is at most five seconds old; otherwise resources are freshly sampled. This avoids authorizing from old data or replacing a valid CPU interval with an immediate near-zero second-read rate. A target that becomes active, protected, changed or otherwise ineligible is rejected. The prior watchdog and resume paths remain independent of the panel.

**Export local data…** opens a native JSON save picker. The export contains versioned native preferences, process identity (including executable paths), main-process samples and bounded event history, with attribution labels. It does not clear data. Cancelling writes nothing. **Reset local data…** explains two explicit choices: **Clear history** preserves preferences and samples; **Reset all and pause** removes native preferences/rules/samples/events, restores defaults and leaves monitoring paused. Both first request resume of active leases. Neither modifies browser data or existing exports. Failed saves retain the prior in-memory data; recovery errors remain visible.

`npm run test:desktop` also verifies recommendation spacing/selection and freshness, offline rule rows, reset/export semantics, threshold validation, unsaved-edit preservation, identity-bound UI callbacks and nonactivating panel configuration. It writes offscreen synthetic layout PNGs under `build/desktop-ui/`; it does not automate actions on working apps or claim live focus, native picker, sleep/wake or multi-display acceptance. See [desktop/ACCEPTANCE.md](desktop/ACCEPTANCE.md) for those separately recorded checks.

## Platform references

The extension follows [Chrome's unpacked-extension workflow](https://developer.chrome.com/docs/extensions/get-started/tutorial/hello-world), [local/session storage API](https://developer.chrome.com/docs/extensions/reference/api/storage), [Tabs API](https://developer.chrome.com/docs/extensions/reference/api/tabs), [alarm scheduling](https://developer.chrome.com/docs/extensions/reference/api/alarms), [download state queries](https://developer.chrome.com/docs/extensions/reference/api/downloads), [isolated content scripts](https://developer.chrome.com/docs/extensions/develop/concepts/content-scripts) and [message passing](https://developer.chrome.com/docs/extensions/develop/concepts/messaging). The native package uses [Swift Package Manager](https://docs.swift.org/package-manager/PackageDescription/PackageDescription.html) and [AppKit status items](https://developer.apple.com/documentation/appkit/nsstatusitem).

Native sampling uses the installed SDK's `libproc.h`, `sys/proc_info.h`, `net/if.h`, `net/route.h` and IOKit power-source headers. See Apple's [libproc implementation](https://github.com/apple-oss-distributions/xnu/blob/main/libsyscall/wrappers/libproc/libproc.c) and [IOPowerSources documentation](https://developer.apple.com/documentation/iokit/1523839-iopscopypowersourcesinfo) for the platform interfaces and ownership rules. Foreground tracking uses NSWorkspace's [frontmost application](https://developer.apple.com/documentation/appkit/nsworkspace/frontmostapplication) and its own notification center's [activation notifications](https://developer.apple.com/documentation/appkit/nsworkspace/didactivateapplicationnotification).
