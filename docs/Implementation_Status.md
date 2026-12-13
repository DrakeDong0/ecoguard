# EcoGuard Implementation Status

## Thirteenth code milestone — Chunk 14 complete · 13 December 2026

Installation/removal, safety and final handoff documentation complete the fourteen planned implementation chunks. Live/manual acceptance and resource targets remain separate pending work; supplied operator instructions are not observations.

- [x] Add [INSTALL.md](../INSTALL.md) with independent component setup, requirements, build/package distinctions, first-run enrollment and disposable workload instructions, observe/pause/resume/export/reset controls, updates, diagnostics and removal. Explain session-scoped browser pause versus persistent native pause, complete watchdog bundles, local ad hoc signing and retained export files.
- [x] Add [SAFETY.md](../SAFETY.md) covering page-inspection blind spots, explicit close/reset semantics, aggressive mode, native opt-in/confirmation/identity checks, niceness/relaunch, suspension/watchdog limits, data lifetimes/permissions and measurement attribution.
- [x] Add [ACCEPTANCE.md](../ACCEPTANCE.md), an operator-run walkthrough with browser/native actions, expected observations, disposable-account/workload constraints, result/evidence template and cleanup. Cover installation/permissions, protected work, unload/restore/manual close, exports/resets, focus/accessibility/displays, stale actions, recovery/sleep and isolated storage failures without marking them passed.
- [x] Add [COMPLETION.md](../COMPLETION.md) mapping all fourteen chunks to artifacts and distinguishing recorded automated/real-Chrome evidence from outstanding manual and resource gates. Link the handoff from the root, release and component guides/acceptance records; update stale browser/frame/aggressive-mode traceability notes and native milestone metadata without changing component versions.
- [x] Re-run the complete automated gate and audit local documentation links/anchors and code fences. Preserve the initial sandbox failure and successful rerun separately. Keep the ignored full design document local and the existing real-Chrome results dated.

Verified on 13 December 2026 on macOS 15.6.1 arm64 with `npm run verify`: all 171 browser tests, 15 evaluation tests, six release-audit tests, 68 native tests and four packaged workload checks passed (264 total). Both component builds, native/workload signatures, extracted app/watchdog signatures/status, live self/system sampling and audited release packaging passed. Evidence: `build/chunk14-verification.log`. The initial sandboxed run could not bind the loopback fixture server (`EPERM`); the permitted run outside the sandbox passed, with initial evidence retained in `build/chunk14-verification-sandbox.log`. The packaged native `--status` reports chunk 14. Local Markdown links/anchors and balanced code fences were checked across the handoff documents, and `git diff --check` passed. No working app was enrolled or controlled. Production browser bytes are unchanged; real-Chrome acceptance was not repeated, and its chunk 13 evidence remains the latest recorded run.

Implementation handoff is complete. Next work is to execute and record the pending operator checks and controlled measurements in [COMPLETION.md](../COMPLETION.md), including native live GUI/sleep/wake, browser/native pickers, fresh installation/removal, paired resource studies, idle overhead and median restore latency. No savings, battery-life or performance-target result is asserted.

## Twelfth code milestone — Chunk 13 complete · 12 December 2026

Full verification now includes audited native/browser release archives and a machine-readable local release manifest. This completes the automated verification/packaging milestone; live GUI acceptance and resource targets remain separate and unmeasured.

- [x] Add `npm run package` to build both components, produce the browser ZIP/checksum and audit a native ZIP plus versioned JSON release manifest/checksum. Retain independent native 0.1.0 / browser 0.1.2 versions, architecture, platform minimums, artifact sizes/hashes and explicit local ad hoc signing limits.
- [x] Rebuild the native app from an empty bundle. Audit exact production app contents, executable modes, architecture, native CLI/bundle version agreement, matching extension source bytes, ZIP contents and browser checksum. Exclude disposable workloads/tests, stale files, unexpected directories and symlinks.
- [x] Preserve fixed ZIP timestamps/order/modes. Extract the native ZIP with macOS `ditto`, verify both app/watchdog signatures, compare extracted bytes and repeat CLI status without starting the GUI or monitoring. Publish the release manifest only after successful packaging checks; invalidate a prior manifest on audit failure.
- [x] Add six packaging regression tests covering archive reproducibility/bytes/modes, unexpected/duplicate/traversal ZIP entries, missing/stale/symlinked files, failed-audit manifest invalidation, prior archive preservation, stale browser bytes and checksum failures. Include release tests and packaging in `npm run verify` alongside browser/native/evaluation/workload checks.
- [x] Update native milestone metadata, root build instructions and the tracked `RELEASE.md` guide. Keep native live focus/accessibility/multi-display/picker/sleep/wake checks and browser OS dialog checks explicitly pending in their acceptance records. Do not infer savings, battery life, overhead or median restore latency from tests or smoke collection.
- [x] Re-run all 16 real-Chrome acceptance checks against extension 0.1.2 in a disposable profile on Chrome 158. Fix the runner's stale assumption that restore always selects the plain fixture: follow the displayed latest confirmed unload, which can now be the inspectable framed page, and reuse that restored fixture for manual-close checks. Preserve the first failed harness report and the successful rerun separately; production extension behavior is unchanged.

Verified on 12 December 2026 on macOS 15.6.1 arm64 with Node 26.0.0 and Apple Swift 6.2.4: `npm run verify` passed all 171 browser tests, 15 evaluation tests, six release-audit regression tests, 68 native tests and four packaged workload integration checks. Both component builds, native/workload signatures, extracted app/watchdog signatures and CLI status, live self/system sampling and release checksums passed. Evidence: `build/chunk13-verification.log`. The initial sandboxed run could not bind the existing loopback-only fixture server (`EPERM`); the approved run outside the sandbox passed. All 16 isolated real-Chrome checks also passed, with zero unwanted unloads across seven protected fixtures, two eligible pages unloaded and no automatic tab-count reduction. Current evidence: `browser/acceptance-results.json` and `build/chunk13-browser-acceptance.log`; initial harness failure evidence: `build/chunk13-browser-initial-attempt.json`. No working app was enrolled or controlled. Release files are under `build/` and remain ignored. Native GUI/sleep/wake/picker behavior and resource targets remain pending; browser benchmark smoke collection was not repeated in this chunk.

Next: chunk 14 completes installation/removal handoff, safety notes, manual acceptance instructions and the final completion checklist. Pending live/manual checks and unmeasured resource targets must remain explicit.

## Eleventh code milestone — Chunk 12 complete · 11 December 2026

Baseline/treatment import and validated paired summaries now cover the native disposable workload and existing browser collector. This is evaluation tooling; native savings, battery improvement and EcoGuard overhead targets remain unmeasured.

- [x] Add `npm run evaluate -- manifest.json new-summary.json` with versioned per-run mode/pair/context/actions and browser array selection. Resolve relative paths against the manifest, bound input sizes, preserve raw reports, hash manifest/raw sources, refuse symlink inputs and existing outputs, and create owner-only summaries. The importer starts or controls no processes and makes no network requests.
- [x] Require at least three complete sequential pairs per component, alternating observed run order, nonoverlapping timestamps and compatible workload/platform/version/window/experimental conditions. Evaluation runs require two-minute warmup and ten-minute observation; short smoke runs stay explicitly labeled. Browser pair/mode/kind must match the manifest.
- [x] Validate full completed native reports, configuration/identity/clock/CPU consistency, network interface totals and power values. Reject partial/early-exit/malformed inputs. Select real observation boundaries, retain sampling-gap/availability counts and never invent missing samples. Browser validation also rejects CPU counter rollback across a temporary sampling gap.
- [x] Report per-run measurements, units/scopes, treatment-minus-baseline pair differences, available-pair denominators and medians. Keep main-process native CPU/RSS, system-interface bytes/battery and browser process/loopback measurements separate. Preserve nulls with reasons; exclude changed/reset/unavailable network counters and any raw run with AC/UPS/charging/unknown/increasing battery readings from discharge comparisons.
- [x] Offer only explicitly requested CPU-coefficient energy modeling, with supplied positive coefficient/source, a modeled-energy label, null propagation and overflow rejection. Add deterministic native/browser/mixed import and file/CLI tests, a real packaged workload-to-import check and an evaluation guide. Include evaluation tests in full verification.

Verified on 11 December 2026 on macOS arm64 with `npm run verify`: all 171 browser tests, 15 evaluation tests, 68 native tests and 4 packaged workload integration checks passed. Extension/menu-app/workload builds, property lists, app/watchdog/workload signatures, packaged status and live self/system sampling passed. Evidence: `build/chunk12-verification.log`. The initial sandboxed full-suite attempt could not bind the existing loopback browser fixture server; the approved run outside the sandbox passed. No working app was enrolled or controlled. Tests and short fixture checks do not establish paired resource savings, steady-state overhead, restore latency or live GUI/sleep/wake behavior.

Next: chunk 13 audits full verification and packaging, with real performance/manual acceptance results kept separate from automated checks.

## Tenth code milestone — Chunk 11 complete · 10 December 2026

Offline browser fixtures are joined by a separate disposable native AppKit workload and raw resource observations. Baseline/treatment import and combined evaluation remain chunk 12; savings and overhead targets remain unmeasured.

- [x] Reuse the loopback-only fixed browser allocation/edit/media/frame/CPU-network fixtures and existing resource-serving tests. No new external dependencies or network service are introduced.
- [x] Build/sign a separate regular `EcoGuardWorkload.app` with a 256 MiB touched allocation, nominal 50 ms CPU burst per second, twelve-minute lifetime, visible report path and Quit/window-close exit. Keep it outside the menu app bundle and separate from the existing minimal action-test fixture.
- [x] Validate configurable duration/memory/burst/interval/sample bounds, limit periodic sample counts and reject duplicate/unknown options or external PIDs. Support small headless sampler/lifecycle checks without activating a window.
- [x] Sample only the workload's own identity/CPU/RSS plus labeled system network/power; preserve null/error readings and raw elapsed observations. Write private atomic JSON checkpoints, refuse existing output files, retain partial checkpoints on crash and finalize on duration/Quit/INT/TERM. Disclose sampling/checkpoint overhead and retained RSS during suspension.
- [x] Add configuration/private-checkpoint tests and packaged integration checks for actual CPU/RSS, identity, timed exit, TERM, force quit and existing-file preservation. Automated process control targets only launched disposable fixtures. Include the workload in `npm run verify` and document live checks separately in `desktop/WORKLOADS.md` and `desktop/ACCEPTANCE.md`.

Verified on 10 December 2026 on macOS arm64 with `npm run verify`: all 170 browser tests, 68 native tests and 4 packaged workload integration checks passed. Extension/menu-app/workload builds, property lists, app/watchdog/workload signatures, packaged status and live self/system sampling passed. Evidence: `build/chunk11-verification.log`. The first sandboxed AppKit workload checks exited before startup; the approved full run outside the sandbox passed. No working app was enrolled or controlled. Live workload enrollment/focus/action UI checks, accessibility, sleep/wake, paired native evaluation, battery measurements and resource targets remain pending.

Next: chunk 12 adds baseline/treatment import, compatibility and measurement validation, observed deltas and optional explicitly modeled energy, preserving unavailable measurements.

## Ninth code milestone — Chunk 10 complete · 8 December 2026

The native menu, settings, app enrollment/protection, corner recommendation panel, explicit action confirmations, individual/all resume, show-app, local JSON export and scoped reset are implemented. Automatic behavior stops at recommendations. Controlled evaluation workloads remain chunk 11.

- [x] Add a reusable AppKit UI target and native Settings window with enabled state, validated 1–1440-minute inactivity setting, running/saved app rules, main-process CPU/RSS units, refresh, warnings and data controls. Preserve unsaved threshold edits across periodic observations. Permit explicit paused snapshots and removal of offline enrollment/protection rules; built-in protection always overrides.
- [x] Add menu app submenus and candidate counts, individual suspended-process resume and Resume all. Revalidate identity/Workspace metadata before enrollment and show-app; show-app resumes the original EcoGuard lease before activation. No app quit/force-quit path is added.
- [x] Present one small nonactivating corner panel with app name, inactivity/resource reason, lower-priority, confirmed pause, show, protect and dismiss. Provide explicit keyboard access through Review recommendation and Escape dismissal. Throttle automatic presentations globally to one per minute and per bundle to thirty minutes after presentation/dismissal; expire panels after a minute and invalidate them when eligibility changes. Suppress presentation during menu tracking/settings/dialogs.
- [x] Bind buttons to the original process observation and repeat live identity, enrollment/protection, foreground, inactivity and resource checks after Cancel-first confirmations. Retain a completed CPU interval only while its matching sample remains within the five-second freshness limit, with fresh live identity checks; reject stale/future/mismatched evidence.
- [x] Export a versioned native JSON snapshot only through a requested native save picker. Add explicit history-only and full-reset scope choices; both request lease recovery first, and full reset saves empty paused defaults. Preserve browser data and prior export files. Failed reset writes leave prior state intact.
- [x] Add deterministic recommendation/resource-evidence/data-control tests and offscreen AppKit layout/callback tests. Record live GUI acceptance separately in `desktop/ACCEPTANCE.md`. No working application receives automated process actions.

Verified on 8 December 2026 on macOS arm64 with `npm run verify`: all 170 browser tests and 65 native tests passed, both release packages built, app/watchdog signatures passed, and packaged CLI capabilities plus live self/system sampling passed. Evidence is in `build/chunk10-verification.log`. The 13 new native tests cover recommendation/resource-evidence freshness, cooldowns, offline rule models, scoped data controls and offscreen AppKit layout/callbacks. Synthetic layouts were rendered and inspected under `build/desktop-ui/`. The initial sandboxed run returned EPERM for existing priority-change tests; the approved run outside the sandbox passed. Offscreen rendering does not establish real focus, screen-reader, picker or sleep/wake behavior; those checks remain explicitly pending in `desktop/ACCEPTANCE.md`.

Next: chunk 11 adds controlled disposable native workloads alongside the existing offline browser fixtures. Resource savings, overhead and battery targets remain unmeasured.

## Eighth code milestone — Chunk 09 complete · 7 December 2026

Guarded lower-priority and confirmed short-suspension APIs are implemented with a separately packaged resume watchdog. Automatic behavior still stops at candidate evaluation. Enrollment/action buttons and recommendation delivery remain chunk 10.

- [x] Require live process/bundle metadata, enrollment, hard/explicit protection, known background status, inactivity and resource checks immediately before an action, including after watchdog startup. Guard individual C mutations with PID/start/owner/executable checks and reject self, PID 0/1, changed identities and already stopped targets.
- [x] Offer a callable lower-priority action with explicit acknowledgement and a warning that restoring normal priority may require relaunch. Set niceness to at least 10, never increase an already lower priority, and preserve observed before/after niceness.
- [x] Require a process-bound, single-use suspension confirmation with a thirty-second continuous-clock lifetime. Supply the warning about unobservable audio/downloads/sync/unsaved work and retained memory for chunk 10's UI.
- [x] Start and arm a separate exec'd watchdog through a bounded ready/armed handshake before STOP. The watchdog owns both STOP and CONT, limits leases to sixty continuous seconds, resumes on controller identity/pipe loss, and attempts recovery on TERM/INT/HUP. Failed startup/readiness/arming/final validation prevents STOP.
- [x] Request early resume on foreground activation, pause, protection, unenrollment, settings/session changes, storage failure and normal quit. Keep Resume all available in the menu and expose active lease counts. History errors never prevent recovery attempts.
- [x] Persist separate attempted/succeeded/failed action events with reasons and optional niceness observations, retain the newest 1000 and read legacy recommendation/dismissal history. Package and ad hoc sign/verify the watchdog with the menu app; expose API/watchdog capability separately from pending UI controls.
- [x] Add disposable worker/controller integration tests for real priority changes, stop/timeout/explicit/pipe-loss resume, actual controller death, identity mismatch, invalid durations, startup/authorization failures, existing stops, confirmation boundaries and policy vetoes. Compile C with strict warnings during native tests. Fixtures stay outside the release package and no working applications are controlled.

Verified on 7 December 2026 on macOS arm64 with `npm run verify`: all 170 browser tests and all 52 native tests passed, both packages built, app/watchdog ad hoc signature checks passed, and packaged CLI status plus live self/system sampling checks passed. Evidence is in `build/chunk09-verification.log`. Strict C compilation passed with `-Wall -Wextra -Werror`. The initial sandboxed native run returned EPERM for priority changes; the approved run outside the sandbox completed successfully. The 16 new native tests include watchdog TERM recovery, controller fallback after watchdog KILL, retirement of exited targets, confirmation expiry/replay checks and policy vetoes. No working applications were controlled.

The watchdog cannot execute while the machine sleeps; its continuous deadline causes recovery after waking. Killing both processes, kernel-wide failure and the final conventional PID-based syscall race remain limits. Controller-crash recovery does not produce a durable event from the dead controller. Real menu/focus/sleep and confirmation UI acceptance, resource overhead and battery targets are not claimed here.

Next: chunk 10 adds enrollment/settings controls, the recommendation panel, action confirmations, show-app, export and reset.

## Seventh code milestone — Chunk 08 complete · 1 December 2026

Native inactivity policy and storage are implemented on top of chunk 07's read-only sampler. The menu app now observes regular current-user applications every fifteen seconds. Automatic behavior in this milestone stops at candidate evaluation; recommendation delivery, enrollment UI and process actions remain chunks 09–10.

- [x] Track foreground activation with NSWorkspace's notification center and cross-check running-app bundle/executable metadata against libproc main-process observations. Bound each tick to 256 regular applications and serialize monitor mutations on the main thread.
- [x] Track session activity with monotonic timestamps and full new-process/focus-departure grace. Unknown foreground, sleep/session changes, monitoring/settings changes, PID or bundle changes, clock regression and observation gaps longer than 45 seconds invalidate activity or restart grace. Saved samples never restore authorization or idle age.
- [x] Require explicit bundle-ID enrollment, a valid current-user process identity, known regular non-system bundle/executable paths and known background status. Hard protection for EcoGuard, system paths, Apple apps and known browser/terminal/IDE/communications/password-manager families overrides stale enrollment. Explicit user protection also wins.
- [x] Evaluate default thirty-minute inactivity (validated 1–1440-minute settings), fresh samples no older than five seconds, and CPU at least 2% of one core or main-process RSS at least 200 MiB. Missing CPU remains null; RSS can independently meet the resource threshold. Provide stable decision reasons and a bounded session-level per-bundle thirty-minute presentation/dismissal cooldown. Candidate inspection does not consume cooldown.
- [x] Persist versioned preferences, the newest 1000 main-process samples and newest 1000 events in a single atomic JSON document under `~/Library/Application Support/EcoGuard`. Use owner-only 0700 directories / 0600 staging files, fsync and rename, an 8 MiB read/write limit and whole-document validation. Reject invalid/unknown schemas, values, ownership, public files and symlinked files/directories; recover to paused empty-enrollment defaults with a menu/About warning. Loading preserves rejected-file evidence; explicit resume saves the safe state. Write failure pauses the running monitor.
- [x] Add menu observation/candidate counts and persistent Pause/Resume monitoring, report warnings visibly, stop observers/timer on quit and update native status capabilities. Core settings/enrollment/protection methods are ready for chunk 10's controls. No priority changes, signals, panels or process-control tests are introduced.

Verified on 1 December 2026 on macOS arm64 with `npm run verify`: all 170 browser tests and all 36 native tests passed; both packages built, native property-list/ad hoc signature validation passed, and packaged status plus live self/system sampling checks passed. Evidence is in `build/chunk08-verification.log`. The initial sandboxed attempt could not bind the existing offline browser fixture server to `127.0.0.1`; the authorized rerun completed successfully.

The 19 new native tests cover inactivity/resource/freshness/cooldown boundaries, foreground failure/conflicting identities, protected families, paths/ownership, enrollment/settings corruption, PID/bundle changes and fresh activity grace; plus bounded retention, safe recovery, private permissions, atomic replacement, failed-save preservation, symlinks and oversized files. Tests use supplied policy observations, real self sampling and temporary storage. They do not start application monitoring or act on working apps. Real menu/focus/sleep behavior, recommendation UI and resource-overhead targets remain separate manual/evaluation checks. The built-in protected-family list does not classify every third-party app.

Next: chunk 09 adds guarded lower-priority actions, explicitly confirmed short suspension, an independent resume watchdog and disposable-process recovery tests. Chunk 10 adds the enrollment/settings controls and recommendation panel.

## Sixth code milestone — Chunk 07 complete · 25 November 2026

The native read-only resource sampler is complete. This milestone adds callable samplers and a headless verification command; periodic application monitoring, foreground/enrollment policy, persistence, recommendations and process actions remain chunks 08–10.

- [x] Add a zero-dependency `CResource` SwiftPM target using macOS libproc and routing statistics, linked to the Swift core alongside IOKit.
- [x] Sample PID, current-user ownership, kernel process start seconds/microseconds, executable path, cumulative CPU time and main-process RSS. Reject PID 0/1, unavailable/exiting processes, other owners and expected-identity mismatches; bracket metric reads with fresh identity checks.
- [x] Convert libproc's Mach CPU ticks with `mach_timebase_info` before reporting nanoseconds/seconds, with checked wide arithmetic. CPU percentage uses monotonic elapsed time and one-core units; missing baselines, changed identities and clock/counter regressions yield null. Multiple busy threads can exceed 100%.
- [x] Resolve optional bundle IDs only when the observed executable matches the bundle's main executable; expose this as metadata, not process-action authorization.
- [x] Read 64-bit system RX/TX counters for non-loopback `en<number>` interfaces. Preserve per-interface names/indices, reject overflow and invalidate deltas on interface changes or any counter rollback. Missing counters remain null with a reason. Interface names follow macOS convention rather than proving hardware type.
- [x] Read IOKit AC/battery/UPS source, valid internal-battery percentage and available charging state. Reject malformed/absent/ambiguous capacities and retain explicit JSON nulls. No per-app network, energy or battery-life claims are made.
- [x] Add `EcoGuard --sample [PID]` for two read-only observations (default self), expected-identity validation on the second read, optional CPU percentage and system network delta. Argument failures return 2; unavailable/changed process reads return 1 without partial JSON. No samples are persisted automatically.
- [x] Add `npm run test:desktop` and include native tests plus packaged self-sampling/argument checks in `npm run verify`. Update build status, menu/About descriptions and README usage/measurement limits.

Verified on 25 November 2026 on macOS arm64 using Apple Swift 6.2.4: all 17 native sampler tests and all 170 browser tests passed under `npm run verify`. Both components built, the native release app passed property-list/ad hoc signature checks, and the packaged CLI produced matching self identities, main-bundle metadata, CPU/RSS and system observations. Strict C compilation with `-Wall -Wextra -Werror` also passed. The initial sandboxed full-suite attempt could not bind the existing browser fixture server to `127.0.0.1`; the permitted rerun completed successfully. The verification log and a live self-sampling report are under `build/chunk07-verification.log` and `build/chunk07-sample.json`.

Tests cover self metrics/identity, CPU seconds against independent `getrusage`, invalid/nonexistent PIDs, each expected-identity field, executable-path buffer padding, a disposable child after normal exit, one-core/multicore CPU arithmetic, clock/counter regressions, live interface selection, 64-bit network deltas/overflow/rollbacks, battery data validation and explicit-null encoding. Only self and a disposable child are sampled by process tests; no signals or priority changes are performed. Separate libproc calls cannot eliminate every PID/exec race. Native GUI interaction and performance/battery targets are not claimed by this verification.

Next: chunk 08 adds foreground tracking, enrollment/protection policy, inactivity/cooldown and bounded atomic local storage on top of these read-only observations.

## Browser completion — 13 November 2026

Browser implementation, repeatable automated real-Chrome acceptance, offline fixtures, evaluation tooling and local release packaging are complete. Native milestones remain separate.

- Fixed a real Chrome 157 integration bug: discarding can replace the tab ID. The worker now correlates Chrome's explicit `onReplaced` event with its pending discard, validates the replacement's live URL/window/private/discarded state and retains confirmed history/restore/learning on the replacement ID. Unrelated returned IDs remain unconfirmed. Tab protection follows replacement events.
- All 147 automated tests pass, including replacement confirmation, rejection of unrelated/mismatched replacements, restore feedback after worker restart and fixture/benchmark validation. Reverification added coverage for a temporary replacement lookup failure: tab protection is persisted before the lookup and survives worker restart, while normal unprotection remains usable. The browser test runner also now waits for the requested fixture URL and document completion before opening its popup.
- All 16 real-Chrome acceptance checks pass against the production package in disposable profiles. The run uses the actual five-minute threshold and one-minute alarms; zero unwanted unloads across eight protected fixtures and no automatic tab-count reduction were observed. It covers a real download veto, restore/learning, trusted edits, popup confirmation focus/Escape, completed metadata-only export, reset scopes, manual closing and browser restart.
- Added zero-dependency loopback fixtures and a three-pair alternating browser benchmark with raw observations, metadata/raw-sample validation, null preservation and treatment-minus-baseline summaries. Three short smoke pairs passed. A full 72-minute resource study and battery/energy claims are not part of this verification record.
- Added extension-only verification, deterministic ZIP/checksum packaging and a standalone installation/update/troubleshooting/removal guide. See `browser/README.md` and `browser/ACCEPTANCE.md`.

Native Save/Cancel picker interaction remains unverified. Automatic approval review blocked native Chrome UI inspection because it selected a window containing unrelated private browsing. No UI action was taken in that window. The guided `npm run test:browser:picker` command uses a disposable profile and checks cancellation/history preservation plus a completed empty export when an operator handles the dialogs. The automated headless suite separately verifies a completed nonempty export with download behavior redirected to its output directory. Permission-prompt appearance and other Chromium versions also remain supplementary headed/platform checks.

The dated milestones below are historical records; their earlier pending-browser notes are superseded by this browser completion record where covered by the acceptance evidence.

## First code milestone

Repository and build foundation, corresponding to chunk 02 in the local design. Chunk 01 covered the design document and source traceability.

- [x] Add a zero-dependency Swift package with separate core and executable targets.
- [x] Add a native menu bar shell with build status, About and Quit actions.
- [x] Add native `--status` and `--help` commands for headless verification.
- [x] Add an unpacked Manifest V3 extension with a module service worker and popup.
- [x] Persist and validate the browser's inactivity preference.
- [x] Add extension validation and reproducible packaging commands for both components.
- [x] Ignore generated outputs and caches while preserving the local design ignore rule.
- [x] Document prerequisites and how to run each component.

## Verification record

Verified on 6 November 2026 with `npm run verify` on an Apple Silicon Mac:

- Extension manifest, packaged asset paths and JavaScript syntax passed validation.
- Five preference-service tests passed, including persistence after worker recreation, invalid input, corrupt data, queued requests and recovery after storage errors.
- The Swift package compiled in release mode without third-party dependencies.
- `build/EcoGuard.app` passed property-list and ad hoc signature validation.
- The native `--status` command returned the expected foundation capabilities; invalid arguments returned exit code 2.
- Both packaged outputs exist, and generated products and the local design document remain ignored by Git.

Real Chrome installation and native GUI interaction remain separate manual checks. Successful compilation and mocked storage tests do not establish those results.

## Further implementation milestones

### Second code milestone first half

Browser eligibility engine, corresponding to the first half of design chunk 03.

- [x] Normalize hostnames and HTTP/HTTPS URLs, including case, trailing dots and international names.
- [x] Match site protections on hostname boundaries and seed the default protected sites.
- [x] Preserve site protections when saving an inactivity preference or loading older settings.
- [x] Add a pure basic eligibility filter for protected tab states, inactivity and recent interaction.
- [x] Reject missing metadata, unobserved activity and invalid or future timestamps.
- [x] Cover exact time boundaries, site matching, protected states and settings persistence with tests.
- [x] Add final safety/reuse decisions and feedback-based threshold adjustment in the second half (completed below).

The first-stage API is `evaluateBasicEligibility({ tab, activity, settings, now, paused })`. Activity uses `lastActiveAt` and optional `lastInteractionAt` in epoch milliseconds, plus an optional `protected` boolean. Tab input uses Chrome's `id`, `url`, `status`, `active`, `pinned`, `audible`, `incognito`, `discarded` and `autoDiscardable` fields. Missing safety-relevant metadata rejects candidacy conservatively. Output contains `candidate` and a stable reason code. Passing the filter includes `requiresSafetyCheck: true`; it never grants final permission to discard a tab.

Verified on 7 November 2026 with `npm run verify`: all 23 tests passed, the extension packaged with the new policy modules, the native release build and signature checks passed, and the design document remained ignored. Policy tests use supplied tab snapshots; real-browser eligibility and intervention behavior have not been exercised in this half.

This half introduces no live tab inspection, additional permissions or automatic cleanup. Page safety probes, scheduled tab unloading, full popup management, native resource metrics, inactivity policy, guarded process actions, recommendation panels and evaluation workloads remain in their respective later chunks.

### Second code milestone second half — Chunk 03 complete

- [x] Add final pure eligibility decisions that preserve basic exclusions and apply learned site delays.
- [x] Protect frequent reuse: three activations in an inclusive rolling thirty-minute window.
- [x] Prune activation observations to the newest three relevant timestamps without mutating input; reject missing or invalid reuse history.
- [x] Require explicit safe page observations and an explicit absence of active downloads.
- [x] Bind safety observations to the tab ID and exact URL and reject future or stale probe timestamps.
- [x] Double exact-host delays on rapid restore up to 1440 minutes, bounding learned hosts at 100 and evicting oldest updates.
- [x] Preserve validated learning when saving preferences or loading older settings; add a pure learning reset.
- [x] Test reuse, safety, feedback and learned-delay boundaries, corruption, eviction, persistence and immutable inputs.

`evaluateEligibility({ tab, activity, settings, now, paused, safety, downloadsInProgress })` returns `{ eligible, reason }` and includes hostname, idle duration and effective threshold when eligible. It first applies `evaluateBasicEligibility`. Activity additionally requires `recentActivations`, an array of epoch-millisecond timestamps; an observed empty array is valid. `pruneRecentActivations(activations, now)` keeps the newest three within the inclusive thirty-minute window, or returns null for invalid observations. Keeping three is sufficient to maintain the three-activation veto; a future worker can append each activation and prune before saving session state.

Safety input requires `inspected: true`, matching `tabId` and exact `url`, `checkedAt`, `lastInteractionAt`, and explicit false values for `edited`, `playingMedia`, `hasEmbeddedFrame`, `capturing` and `sharing`. Probe age may not exceed five seconds; this is an implementation freshness limit. Probe interaction timestamps must be valid and outside the interaction grace (the smaller of five minutes and the configured idle timeout). `downloadsInProgress` must be explicitly false. Unknown states fail closed. The worker must still acquire fresh state and rerun this decision immediately before intervention; a passing pure decision neither inspects a real page nor performs a discard. Capture and proprietary page-state detection retain the design's documented blind spots.

`applyRestoreFeedback({ settings, discard, tab, now })` accepts a confirmed discard record `{ confirmed: true, tabId, hostname, discardedAt }` and a matching active tab with `discarded: false` on the same exact hostname. Restores from zero through two minutes after discard, inclusive, double the greater of the current base and learned delay, capped at 24 hours. Output is `{ adjusted, reason, settings }`. The caller must consume each confirmed discard record once and persist returned settings; those worker responsibilities belong to chunk 05. Learned entries are `{ hostname, idleMinutes, updatedAt }`; normalization keeps the newest valid duplicate and the newest 100 hosts. `resetLearnedDelays(settings)` returns preferences with empty learning for the later reset control.

Verified on 8 November 2026 with `npm run verify`: all 44 tests passed; extension validation and packaging, native release build, app signature and CLI checks passed. These are supplied-observation policy tests; real-browser intervention and GUI checks remain pending.

Chunk 03 changed no browser permissions. The page safety probe follows below.

### Third code milestone — Chunk 04 complete

- [x] Install an isolated, top-level HTTP/HTTPS content script at document start, adding site access for safety tracking.
- [x] Track sticky edits from captured beforeinput, input, change and composition events without reading values, targets or page text.
- [x] Retain edit protection through submission, form reset, same-document navigation and BFCache restoration; start fresh only for a new document or confirmed explicit reset.
- [x] Track trusted interaction timestamps, granting fresh grace on initial observation, BFCache restore and explicit reset.
- [x] Inspect playing audio/video, attached media providers and embedded frames/plugins on demand, including open shadow trees.
- [x] Fail closed on loading/late observation, hidden/unloaded documents, DOM failures, invalid clocks and inspection limits.
- [x] Provide a top-frame inspection/reset client with exact URL binding, validated flags/timestamps, request freshness, a five-second timeout and caller-bound tab identity.
- [x] Require explicit confirmation for edit reset; retain independent media/frame protections and the interaction grace period.
- [x] Validate/package the content script and correct popup/README descriptions of page access.
- [x] Test the actual content-script source and transport together with the existing eligibility policy, including edited and uninspectable pages being ineligible.

`extension/page-safety.js` retains document-local edit and interaction state without polling, worker keepalives, persistent storage or page-world message bridges. It answers same-extension, non-tab `inspectPageSafety` and confirmed `resetPageEdits` messages only when `expectedUrl` matches the current exact URL. It reports safety flags and timestamps, never field values, page text or embedded document contents. Inspection is bounded to 20,000 elements and 100 document/open-shadow roots; exceeding either limit protects the page.

`createPageSafetyClient({ tabs, now? })` in `extension/page-probe.js` exposes `inspect(tab)` and `resetEdits(tab, { confirmed: true })`. Both return a validated policy-compatible safety observation, or `{ inspected: false, reason }`. The client targets frame 0, binds the requested ID and URL before awaiting, rejects cached/future/malformed replies, strips unexpected data and times out within five seconds. Reset clears only the sticky edit flag and refreshes interaction grace; inspection failures remain protected. Scheduling and download/final tab revalidation belong to chunk 05; the user-facing reset control/confirmation belongs to chunk 06.

Muted playing media and any attached media provider are protected. `capturing` and `sharing` conservatively become true for attached providers; false means no such provider was observed, not a global proof of absent capture. Unattached WebRTC/capture streams, closed shadow trees, noncomposed edits inside them and proprietary page state retain documented blind spots. Existing tabs must be refreshed after installing/reloading the extension to establish observation from document start; missing receivers remain protected.

Verified on 11 November 2026 with `npm run verify`: all 64 tests passed, including 20 new page safety/transport tests; extension validation and packaging, native release build, app signature and CLI checks passed. Tests execute the content script with supplied DOM/event and message surfaces; they do not establish real Chrome permission prompts, trusted-event delivery or navigation behavior. Real Chrome and native GUI acceptance remain pending.

Next: chunk 05 connects the policy and probe to browser lifecycle events, alarms, serialized scans, session persistence, download checks, final revalidation and confirmed tab unloading. No automatic unloading is enabled in chunk 04.

### Manual close-unloaded-tabs control — 12 November 2026

User-requested addition, implemented ahead of the remaining chunk 06 controls. The popup displays **Close unloaded tabs (N)** and closes its displayed selection only on an explicit click, without another prompt. The scope includes tabs discarded by Chrome across browser windows. Active, pinned and private tabs are excluded; final lookups skip restored, changed or unavailable tabs. Newly discarded tabs outside the displayed selection are not included. Individual removal failures do not stop the batch; the popup reports closed/skipped/failed counts and refreshes the available count. No additional permissions or automatic actions were added.

Verified with 74 passing tests and `npm run build:extension` (manifest, assets, syntax and packaging). Ten new tests cover service selection, state changes, failures, popup behavior and worker sender validation/routing. These use simulated browser and popup surfaces. Real Chrome checks in the README remain pending. Chrome offers no atomic conditional removal, so a state change after the final lookup can still race with closing. Chunk 05 and the remaining chunk 06 functionality are still pending.

### Fourth code milestone — Chunk 05 complete · 12 November 2026

- [x] Add `extension/worker.js` with synchronous lifecycle listener registration and one queue for scans, events, preferences, pause, feedback and manual close operations.
- [x] Register a named one-minute Chrome alarm, repair missing alarms during initialization/startup/install, and coalesce duplicate pending scans without a polling timer or worker keepalive.
- [x] Persist validated tab observations, activation windows, session tab protection, pause and confirmed discard records in `chrome.storage.session`; give fresh observations, navigation/replacement and new browser sessions full inactivity grace.
- [x] Refresh inactivity when switching away from a previously active tab; retain frequent-use history and remove closed/replaced IDs.
- [x] Rank by longest inactivity, attempt at most two discards per scan, require two successful safety probes, and recheck downloads plus live tab state immediately before discard.
- [x] Invalidate scans synchronously when browser/download events or popup mutations arrive, including events queued before scan execution begins.
- [x] Fail closed on failed/unknown download and page checks, mismatched/future/stale observations and storage failures; reload durable state before retry after unexpected errors.
- [x] Count success only when the browser response confirms the same URL and tab as discarded. Record failed/unconfirmed outcomes separately and stop the batch on persistence failures.
- [x] Consume confirmed restore feedback at most once, persist doubled hostname delays up to 24 hours and keep local history bounded at 500 metadata-only events.
- [x] Add `tabs`, `alarms` and `downloads` permissions; preserve existing content-script access and update manifest validation/packaging.
- [x] Add basic popup pause/resume alongside existing inactivity and explicit close controls; update automatic-unloading descriptions and document real-browser acceptance.

Verified on 12 November 2026 with `npm run verify`: all 99 tests passed (25 additions since the manual-close milestone), extension validation/packaging, native release build, app signature and CLI checks passed. Worker tests cover restart/new-session recovery, concurrent events, coalesced scans, tab changes, download vetoes, protected fixtures, final revalidation, failed discards, storage recovery and consumed rapid-restore feedback. The real worker/transport/content-script integration test uses simulated DOM and browser surfaces; no user's tabs were changed by tests.

Actual Chrome permission prompts, trusted-event delivery, unload/restore behavior, service-worker shutdown and alarm timing remain pending manual acceptance in the README. Chrome does not provide an atomic conditional discard, so a state change after final validation remains a narrow race. Cross-storage crash recovery favors at-most-once feedback: consumption can succeed before a failed preference write, losing one adjustment. Pause is session-scoped and clears on browser restart/extension reload; history and learned settings remain local. Exact URLs appear only in session observations, never history.

Next: chunk 06 finishes site/tab protection UI, restore-last-unloaded, history export, local data reset and confirmed edit reset. Automatic unloading now runs; automatic closing does not. Native resource monitoring and actions remain in later chunks.

### Fifth code milestone, first half — Chunk 06 partially complete · 12 November 2026

- [x] Add current-tab protect/unprotect buttons backed by session state and live tab-ID/exact-URL validation. Protection follows navigation within the tab, survives worker shutdown and clears with the browser session.
- [x] Add persistent protection for the current hostname and its subdomains; expose the saved rules, including defaults, with individually labeled removal controls and inherited-rule explanations.
- [x] Validate hostname/boolean input, enforce the 500-site bound and preserve unrelated preferences, learned delays and protections. Popup mutations invalidate scans before entering the serialized queue.
- [x] Add restore-last-unloaded with a displayed hostname, confirmed session-record selection and live revalidation. Select the existing tab and focus its window; never recreate a closed/navigated tab or restore a Chrome-only discard.
- [x] Route all new commands through the existing same-extension popup sender restriction; disable controls during requests and show validation, browser, storage and partial window-focus errors.
- [x] Add a scrollable popup layout and regression coverage for persistence, stale targets, inherited rules, duplicate clicks, rejected writes, restore feedback and background message routing.

This is the first half requested by the user. Chunk 06 remains incomplete: history export, local data/learned-delay reset and confirmed edit reset belong to its second half. No additional permissions were added. Manual Chrome protection/restore/focus checks are documented in the README and remain pending; automated checks use simulated browser and popup surfaces.

Verified on 12 November 2026 with `npm run verify`: all 119 tests passed (20 new tests), extension validation/packaging, native release build, app signature and CLI checks passed. Restore selection also preserves actual discard order when timestamps tie, including across worker restart. Real Chrome popup layout, protection, reload and window-focus behavior remain pending manual acceptance.

### Fifth code milestone, second half — Chunk 06 implementation complete · 12 November 2026

- [x] Export bounded, versioned history JSON through the worker using Chrome's save dialog and existing downloads permission. Include only export/application metadata and recorded event metadata; report initiation separately from completion and preserve history on cancellation/errors.
- [x] Add separately confirmed history-only and learned-delay resets that preserve unrelated settings, protections and session restore records. New rapid restores can learn delays again.
- [x] Add confirmed full local reset: restore default preferences, clear history/learning/tab exceptions/restore records, grant fresh grace and leave automatic unloading paused. Reset only named EcoGuard keys; leave tabs, page content/edit flags and existing export files untouched.
- [x] Persist reset intent and pause before data changes; retry an interrupted full reset on a same-session worker restart before enabling scans.
- [x] Inspect current-page safety on demand and expose edit/media/frame/capture protection explanations. Bind edit reset to the displayed tab/exact URL and literal confirmation; require a fresh successful probe response and final tab validation, then preserve interaction grace and independent protections.
- [x] Add accessible modal confirmations with Cancel/Escape, duplicate-action guards, reset/preference-write coordination, useful error feedback and refreshed controls/counts after success or partial failure.

Chunk 06 implementation is now complete. Real Chrome acceptance for popup layout/focus, save dialogs, download completion, trusted events, unload/restore and navigation remains pending in the README. No new permissions or production dependencies were introduced. Evaluation workloads/results, final verification and handoff remain later overall-project chunks.

Verified on 12 November 2026 with `npm run verify`: all 140 tests passed (21 new tests), extension validation/packaging, native release build, app signature and CLI checks passed. Added coverage includes metadata-only/empty exports, cancellation/errors, strict reset confirmation, preserved data, interrupted-reset recovery, scan invalidation, real edit-reset transport/content-script behavior, stale page targets, popup Cancel/Escape and preference-write coordination. Tests use simulated browser/DOM surfaces and do not download files, clear the user's installed extension data or modify the user's tabs.
