# Browser acceptance record

## Restore-cost feature verification — 14 December 2026

- All 183 extension tests and 15 evaluation tests pass. New coverage checks probability and duration, mature cohorts and idle-duration buckets, CPU/network/latency budgets, profile validation and expiry, interrupted observations, worker recreation, bounded export/reset behavior, popup import and actual discard vetoes in both modes.
- All 16 real-Chrome regression acceptance checks pass against the rebuilt extension. Evidence is in `build/browser-acceptance/results.json`; this includes natural alarms, protection/download vetoes, restore behavior, popup layout, export, resets and browser restart. The real export includes the observed restoration outcome; optional local completion latency remained unavailable in that run.
- The new lifecycle benchmark completed three alternating polling/warm-cache smoke pairs, with matched return schedules of 2/4, 4/4 and 1/4 tabs. Raw observations and the validated summary are in `build/restore-cost-1797244670912/`. This establishes pipeline operation, not resource savings or calibrated real-site costs.
- Three further heavy-page/cold-cache smoke pairs restored all four tabs in each run and passed the scheduled-state checks (`build/restore-cost-1797245104947/`). Neither smoke experiment emits an importable calibration.
- See [Restore-aware unloading](RESTORE_COSTS.md) for the cost model, import contract and full evaluation commands. No real-site calibration, energy savings or full probability/cache/workload sweep is claimed.

Reverified for chunk 13 on 12 December 2026, on macOS 15.6.1 arm64 with Chrome 158.0.8127.109 and extension 0.1.2. The manifest declares Chrome 120 as its minimum; this runtime acceptance record covers only the tested browser build. The original browser completion run used Chrome 157 on 13 November 2026.

The chunk 14 [manual walkthrough](../ACCEPTANCE.md#browser-walkthrough) supplies operator steps and an evidence template for headed installation, permissions and picker checks. See the [safety notes](../SAFETY.md) and [completion checklist](../COMPLETION.md); those remaining checks are not marked passed by supplying instructions.

## Observed checks

- All 171 automated browser tests passed. Manifest/assets/JavaScript validation, extension packaging and regression checks passed. The full project gate also covers native, evaluation, workload and release-audit tests; see [RELEASE.md](../RELEASE.md).
- All 16 isolated real-Chrome acceptance checks passed. The exact successful run is preserved in [acceptance-results.json](acceptance-results.json), including the production-source fingerprint, timestamps, check durations and evidence.
- Real alarms discarded the eligible read-only and inspectable framed pages after the actual two-minute threshold, without reducing the tab count. No unwanted unloads were observed across seven protected fixtures, including active tabs in two windows, edited/media pages, pinned tabs and tab exceptions. Embedded frames alone do not block unloading in the current extension.
- A real in-progress download vetoed an otherwise eligible tab across an alarm. Restore selected and reloaded the existing logical tab, and the confirmed rapid return doubled its host delay. Chrome's replacement tab ID was retained correctly.
- Trusted edit/reset events, popup modal focus/Escape, metadata-only completed export, reset scopes, stale close selection, manual close, browser settings controls, worker shutdown and browser restart passed.
- The three-pair short benchmark smoke protocol completed in the original 13 November run and its raw observations passed summary validation; it was not repeated for chunk 13. Those runs verify collection, not resource savings or steady-state overhead. Raw samples remain in `build/browser-smoke/runs.json` and the derived summary in `build/browser-smoke/summary.json`.
- The production ZIP is reproducible, excludes tests/tooling and has a SHA-256 sidecar under `build/`.

## Integration issue resolved

The first real alarm exposed a gap in the simulated browser: this Chrome build replaces the tab ID when discarding. The old worker rejected the successful unload as unconfirmed, so history, restore and rapid-return learning were unavailable. The fix accepts a new ID only through Chrome's explicit replacement event during the pending discard, validates the live replacement and transfers the confirmed session record. Four regression tests cover successful replacement/restart/learning, unrelated or changed replacements, protection persistence, and recovery after a failed replacement lookup. Known tab protection is persisted before that lookup, so a temporary API error cannot silently remove it; worker restart and subsequent unprotection are also tested.

Reverification also found a navigation-readiness race in the test runner: a newly created target could still contain its initial blank document when the popup was opened. The runner now waits for the requested URL and a complete document before returning a fixture page. The full real-browser run was repeated against the current production-source fingerprint.

The chunk 13 audit found a further runner assumption left over from the earlier frame-protection policy: restore expected the plain page even when the framed page was the most recent confirmed unload. The check now follows the displayed restore target, verifies it matches the latest confirmed unload, and uses that restored fixture for the later stale-selection/manual-close exercise. The initial run passed unloading and download protection before failing that assertion; the corrected full run passed all 16 checks. Logs are retained in `build/chunk13-browser-initial-attempt.log` and `build/chunk13-browser-acceptance.log`; the linked JSON report contains the successful current run. Production extension behavior was unchanged in chunk 13.

## Verification limits

The acceptance runner uses headless Chrome and directs downloads to its disposable output directory. Native Save/Cancel dialogs and permission-prompt appearance are not established by that run. Native UI inspection was blocked by automatic approval review because the tool selected an unrelated private Chrome window. No UI action was taken in that window. The guided `npm run test:browser:picker` command is supplied for direct operator verification of the two OS dialogs.

No full ten-minute-per-run resource study, extension-only overhead measurement, battery-discharge study or median restore-latency target is claimed. The restore check records one automation-observed reload, which is not a median benchmark. Browser totals and loopback response bytes have the attribution limits described in the [browser guide](README.md).

Reproduce functional acceptance with `npm run test:browser`; the current runner uses a two-minute idle timeout, so allow approximately four to six minutes. Reproduce the smoke collector with `npm run benchmark:browser -- --smoke`. Generated screenshots, test exports, raw runs and release files remain under `build/`.
