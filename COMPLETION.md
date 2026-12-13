# EcoGuard completion checklist

Handoff date: 13 December 2026. All fourteen planned implementation chunks have deliverables. This is a local development handoff; outstanding live acceptance and measurement work below prevents a claim of fully validated performance or wider distribution readiness. Dated test results are in [docs/Implementation_Status.md](docs/Implementation_Status.md).

## Implemented deliverables

| Chunks | Deliverable | Source or instructions |
| --- | --- | --- |
| 01–02 | Proposal traceability, independent components, repeatable builds | [Traceability](docs/Source_Traceability.md), [README](README.md), `package.json` |
| 03–05 | Browser eligibility/learning, safety probe, serialized alarm worker and bounded state | `extension/`, [browser guide](browser/README.md) |
| 06 | Popup settings, protections, restore, explicit close, export and scoped resets | [Browser controls](browser/README.md#behavior-and-limits) |
| 07–08 | Identity-bound native/system sampling, inactivity/enrollment policy and private atomic storage | `desktop/Sources/EcoGuardCore/`, `desktop/Sources/CResource/` |
| 09 | Guarded explicit priority/suspension and independent recovery watchdog | [Safety/recovery](SAFETY.md#native-actions-and-recovery), native integration tests |
| 10 | Menu, Settings, recommendation panel, confirmations, export/reset | `desktop/Sources/EcoGuardUI/`, [native acceptance record](desktop/ACCEPTANCE.md) |
| 11 | Offline browser fixtures and bounded disposable native workload | [Workloads](desktop/WORKLOADS.md) |
| 12 | Validated paired import, deltas, null propagation and optional labeled energy model | [Evaluation](evaluation/README.md) |
| 13 | Full automated gate, audited app/extension ZIPs, checksums and release manifest | [Release guide](RELEASE.md) |
| 14 | Build/load/observe/pause/resume/export/update/remove instructions, safety notes, operator script and final checklist | [Install](INSTALL.md), [Safety](SAFETY.md), [Manual acceptance](ACCEPTANCE.md), this checklist |

## Evidence and remaining gates

- [x] Full automated gate passed again in chunk 14 on 13 December 2026: 171 browser, 15 evaluation, six release, 68 native and four workload integration checks (264 total), builds, signatures, extracted status and live self/system sampling. Evidence: `build/chunk14-verification.log`; the dated status record retains environment and initial sandbox failure details.
- [x] Isolated real-Chrome functional acceptance passed all 16 checks on Chrome 158 in chunk 13, with zero unwanted unloads across seven protected fixtures and no automatic tab-count reduction. Evidence: [browser/acceptance-results.json](browser/acceptance-results.json). This is the recorded environment, not a claim about every supported Chrome version.
- [x] Installation/removal, safety, manual walkthrough and implementation checklist are supplied in chunk 14. Documentation completion does not mark its operator steps as executed.
- [ ] Operator completes and records fresh install, update, native first run and independent removal using [ACCEPTANCE.md](ACCEPTANCE.md).
- [ ] Browser native Save/Cancel dialogs and permission-prompt appearance have observed operator evidence. Headless downloads do not complete this gate.
- [ ] Native live focus/keyboard/VoiceOver, appearance, multiple displays/Spaces, confirmations, all disposable-workload recovery cases, sleep/wake, save picker, resets and visible storage failures are observed. See [desktop/ACCEPTANCE.md](desktop/ACCEPTANCE.md).
- [ ] Full compatible paired resource runs are collected and summarized with raw evidence and conditions. Smoke collection/import checks do not establish savings.
- [ ] EcoGuard idle median CPU below 1% of one core and main-process RSS below 80 MiB are measured. These remain targets.
- [ ] Local-fixture restore median below two seconds is measured with a sample count and method. A single automated reload does not establish this target.
- [ ] Battery discharge/network results, unwanted-intervention counts and rapid restores are reported with denominators, exclusions and attribution limits. Missing measurements stay unavailable; optional modeled energy is labeled.

Wider store publication, universal native binaries, Developer ID signing and notarization are outside the local release scope. There is no automatic native process-action mode, per-app network/energy attribution or browser/native synchronization to enable at handoff.

When a pending gate is completed, add its date, environment, exact result and evidence path to the corresponding acceptance/status record before checking it off. Keep failures and blocked cases explicit; retain previous dated results as history.
