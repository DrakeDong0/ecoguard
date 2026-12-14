# Native UI acceptance record

Chunk 10 implementation date: 8 December 2026, macOS arm64. This record separates automated checks from live desktop checks; pending items are not claimed as passed.

The chunk 14 [manual walkthrough](../ACCEPTANCE.md#native-walkthrough) supplies operator steps, expected observations and an evidence template for the pending items below. See [installation/removal](../INSTALL.md) and [safety/recovery notes](../SAFETY.md) before running it. Supplying that walkthrough does not complete live acceptance.

## Automated checks

Run `npm run verify` (native-only: `npm run test:desktop`). The native suite uses supplied policy observations, temporary local stores, self sampling and disposable worker/controller processes. AppKit tests construct hidden windows with synthetic app observations, exercise callbacks without process actions and write layout PNGs to `build/desktop-ui/settings.png` and `build/desktop-ui/recommendation.png`. Settings snapshots use an explicit light appearance and opaque test background because a content-view cache omits the window's background; the hidden visual-effect panel does not include a live desktop backdrop.

- Recommendation selection rejects future/stale snapshots, cooldowns and active leases; it ranks observed inactivity and applies one-minute global / thirty-minute per-bundle spacing.
- Resource evidence retains only fresh matching completed CPU intervals; changed identities/bundles, future or expired samples fall back to fresh observations.
- Saved offline rules remain removable, duplicate app instances share one bundle rule row, hard-protected apps cannot become enrollable and missing CPU stays unavailable.
- History-only reset preserves preferences/samples; full reset persists empty paused defaults. Failed reset writes preserve existing state. Exports preserve null readings, units, attribution and data.
- Offscreen controls fit their content bounds. Invalid inactivity values do not call save; periodic updates preserve unsaved edits. Checkbox callbacks retain their displayed process identity. Recommendation actions require button selection; the panel is configured as nonactivating and Escape maps to dismissal.
- Existing integration tests establish stop/timeout/controller-loss/watchdog recovery against disposable workers. They do not establish the behavior of working applications.

Savings dashboard checks (14 December 2026): synthetic observations verify post-action counter intervals, retained memory during a pause, negative reductions for increases, separate summary denominators, missing CPU, short menu-refresh intervals, identity/counter/clock changes, retention, legacy-state loading, export/reset and interrupted restart behavior. Offscreen dashboard snapshots cover empty and populated states, a smaller window, warnings and refresh/export callbacks under `build/desktop-ui/savings*.png`.

Final run results and log location are recorded in `docs/Implementation_Status.md`.

## Chunk 13 release audit — 12 December 2026

The full automated gate also builds the menu app from an empty bundle, checks the exact app/watchdog/signature files and executable modes, and verifies the native architecture, bundle/CLI version agreement and ad hoc signatures. It packages a ZIP, extracts it with macOS `ditto`, repeats both signature checks and runs the extracted app's `--status` without starting its GUI or monitoring. Disposable workloads and tests are excluded from the release app and ZIP. The [local release guide](../RELEASE.md) describes artifacts, checksums and limitations.

These checks establish local packaging integrity. All live GUI items below remain pending.

## Live GUI checks — pending

Use an isolated development data directory/account or review/export existing EcoGuard data first. Never enroll a working app for a destructive or process-control acceptance exercise. Run `npm run build:workload` and open `build/EcoGuardWorkload.app` for the controlled native workload; see [WORKLOADS.md](WORKLOADS.md) for configuration and raw observations. Priority changes can require relaunching that disposable workload.

- Open the release app. Verify menu placement, labels, units, Settings keyboard navigation, enable/threshold persistence and explicit paused refresh. Check long app names, many rows, offline rules, light/dark appearances and a smaller display.
- Enroll only a disposable regular test app, set a one-minute threshold and keep it in the background with enough CPU or RSS evidence. Verify one corner panel appears without changing the active app/key window. Confirm no repeated presentation for that bundle within thirty minutes after presentation/dismissal.
- Use Review recommendation from the menu. Reach each action by keyboard and dismiss with Escape. Check VoiceOver labels and high-contrast settings. Verify panel placement on secondary displays/full-screen Spaces and expiration after one minute.
- Cancel each action confirmation. Then foreground, protect or unenroll the target while a confirmation is open; accepting the stale action must fail safely. Confirm lower priority only on the disposable workload and relaunch it to restore its normal priority if needed.
- Confirm a sixty-second pause on the disposable workload. Verify timeout, foreground activation, individual/all resume, pause monitoring, protect, unenroll, normal quit and sleep/wake recovery. Confirm Show app resumes its lease and activates the existing instance without closing it.
- Accept and cancel the native export picker. Validate the saved JSON against displayed metadata/history, and verify cancellation writes nothing. Exercise history-only and full reset against disposable local data; verify browser data and previous exports remain intact and full reset stays paused across restart.
- Open **Savings dashboard…**. With only the disposable workload enrolled, approve a pause or priority change and verify a waiting row changes to paired CPU/RSS readings on the next full observation interval. Check that an early resume or quit/restart marks unfinished readings unavailable, retained rows reload, increases stay visible and Clear history clears comparisons. Inspect table scrolling, dark appearance and keyboard/VoiceOver access. Live resource differences do not establish causal savings.
- Inject a local storage failure in an isolated test setup. Check visible warning/error feedback, preservation of prior data and recovery despite failed event writes.

No live GUI checks, screen-reader acceptance, multi-display/focus/picker/sleep behavior or resource-savings/overhead targets are marked complete by the offscreen tests.
