# Paired evaluation — chunk 12

Import preserved browser/native raw reports with a local manifest:

```sh
npm run evaluate -- build/evaluation/manifest.json build/evaluation/summary-01.json
npm run test:evaluation
```

The command prints JSON and optionally saves a **new**, private (`0600`) summary. Existing output files, directories and symlinks are refused. Invalid inputs fail before creating output. Raw inputs are read only; retain them with the manifest. Summary provenance includes absolute source paths, SHA-256 hashes and browser array indices. No application is started, enrolled or controlled by the importer. It uses Node standard libraries and makes no network requests.

Each included component needs at least three complete pairs, numbered from 1, with alternating baseline/treatment order. Either mode may go first in pair 1. Timestamps must establish sequential, nonoverlapping runs, including browser warmup. A `smoke` manifest checks the pipeline and is labeled accordingly. An `evaluation` manifest additionally requires at least 120 seconds of warmup and 600 seconds of observation for every run. Short data cannot be relabeled as an evaluation.

## Collect native runs and create a manifest

Build with `npm run build:workload`. See [the workload guide](../desktop/WORKLOADS.md) for the disposable app, offline browser fixtures and explicit action exercises. Save six native reports as `baseline-1.json`, `treatment-1.json`, `treatment-2.json`, `baseline-2.json`, `baseline-3.json`, `treatment-3.json` under `build/evaluation/`. Use a new output filename each time:

```sh
mkdir -p build/evaluation
build/EcoGuardWorkload.app/Contents/MacOS/EcoGuardWorkload \
  --output "$PWD/build/evaluation/baseline-1.json"
```

Default native runs last twelve minutes: two minutes of warmup plus ten minutes of observation. Use the same workload settings, GUI/headless mode, machine, version, brightness, power mode and foreground activity schedule for every run. For baseline, disable EcoGuard monitoring; for treatment, enable it with a five-minute inactivity threshold and enroll only the disposable workload. Record any actual explicit actions in that run's `actions` list. Native automatic behavior stops at recommendations, so enabling monitoring alone does not suspend or lower priority. Record recommendation-only treatment honestly; never infer that an action happened from a resource difference.

The following creates the manifest after collection. Replace the context values with the conditions used for **all** runs and add accurate treatment action notes (prefer timestamps and durations). If conditions changed, record the change per run: incompatible contexts are rejected rather than silently pooled.

```sh
node --input-type=module <<'JS'
import { writeFile } from 'node:fs/promises';
const context = {
  machine: 'REPLACE: machine/model identifier',
  ecoGuardVersion: 'REPLACE: version and build/revision',
  brightnessPercent: 50,
  powerMode: 'REPLACE: power mode used',
  foregroundActivity: 'REPLACE: fixed control-app/activity schedule',
  idleMinutes: 5
};
const runs = [1, 2, 3].flatMap(pair =>
  (pair % 2 ? ['baseline', 'treatment'] : ['treatment', 'baseline']).map(mode => ({
    component: 'native', pair, mode, raw: `${mode}-${pair}.json`,
    context, actions: [], window: { warmupSeconds: 120, durationSeconds: 600 }
  })));
await writeFile('build/evaluation/manifest.json',
  JSON.stringify({ schemaVersion: 1, kind: 'evaluation', runs }, null, 2) + '\n',
  { flag: 'wx', mode: 0o600 });
JS
```

For a short pipeline exercise, collect six equivalent small headless runs using `--headless --duration-seconds 3 --memory-mib 8 --cpu-ms 20 --interval-ms 100 --sample-ms 250`. Set manifest `kind` to `smoke`, and each window to `{ "warmupSeconds": 1, "durationSeconds": 2 }`. This exercises import only, without establishing resource savings or realistic inactivity behavior. The importer cannot independently verify the experimenter's mode/context/action declarations.

## Import browser runs

The existing [browser collector](../browser/README.md#resource-evaluation) writes one `runs.json` array. Use one manifest entry per element, with `component: "browser"`, matching `pair`/`mode`, `raw` pointing to that file and `runIndex` selecting its zero-based array position. Supply the same `context` fields and an `actions` list per entry; omit `window`, because browser raw data already defines warmup and observation. For example:

```json
{
  "component": "browser",
  "pair": 1,
  "mode": "baseline",
  "raw": "../browser-evaluation/runs.json",
  "runIndex": 0,
  "context": {
    "machine": "machine/model identifier",
    "ecoGuardVersion": "version and build/revision",
    "brightnessPercent": 50,
    "powerMode": "normal",
    "foregroundActivity": "fixed active control page; no other work",
    "idleMinutes": 5
  },
  "actions": []
}
```

A single browser raw object can also be imported without `runIndex`. Raw paths resolve relative to the manifest. Native and browser entries may share one manifest; validation and summaries keep each component separate. Browser raw pair/mode/kind must agree with the manifest. Existing `node scripts/browser/summary.mjs runs.json` remains available for browser-only summaries without experiment context.

## Measurements, exclusions and interpretation

Every component reports units/scope, raw per-run metrics, pair differences, medians of available pair differences and `availablePairs` denominators. Direction is always **treatment minus baseline**; negative means a lower observed value, including less battery discharge for the battery metric. Null on either side produces a null pair difference. No percentage-savings estimate or success claim is fabricated.

Native import validates the entire completed report, including configuration bounds, stable process identity, monotonic elapsed/process/system clocks, CPU counter consistency, network interface totals and power values. Partial `running`, early Quit, TERM and error reports are rejected. Different platform/workload/configuration/window/context data, duplicate modes/raw sources and incomplete pairs are rejected. Output paths and per-run process identities may differ across runs. Exact byte counters outside JavaScript's safe-integer range are refused; large UInt64 monotonic clocks are used only for ordering/coarse consistency. Manifest files are limited to 1 MiB, raw files to 16 MiB each and distinct raw inputs to 64 MiB total; input file symlinks are refused.

Native observation uses the first real sample at or after each requested boundary. Boundary delay must be within the larger of two seconds or two configured sample intervals. CPU seconds come from the two real boundary counters; a missing process at either boundary produces null CPU. RSS uses only available process samples. Coverage includes boundary times, actual observed duration, available process count and maximum sample gap. Suspension gaps remain gaps, with no interpolation or invented zeroes. Sparse RSS medians are not time-weighted averages, and suspension retains memory. Both native CPU/RSS metrics include the fixture's sampling/checkpoint overhead and exclude helpers and EcoGuard's own overhead.

Native network RX/TX are system `en<number>` counters. Any unavailable network sample, interface membership/index change or per-interface rollback within the observation window makes the network deltas null with a reason. Browser loopback response-body bytes are a different measurement. Do not add them together. Native battery discharge is start minus end percentage within the observation window, available only when **all raw samples including warmup** show battery power, known noncharging state, available capacity and nonincreasing percentages. AC, UPS, charging, unknown values and rising percentages exclude discharge comparisons. Transitions between samples remain unobservable. Neither system metric is attributable to one app.

Browser CPU/RSS reuse the existing raw validation and derived metrics. Reported CPU/RSS must match raw samples; a CPU counter rollback remains invalid even if the process disappeared between samples. RSS sums may double-count shared pages; CPU can miss the final interval of exiting processes. Browser battery data remains null. Discarded-tab counts are retained per run, without treating them as confirmed EcoGuard action or disruption counts.

## Optional modeled energy

Energy is absent by default. To request a model, add this object to the manifest with **your own justified coefficient and source**:

```json
"energyModel": {
  "joulesPerCPUSecond": 1.5,
  "source": "REPLACE: coefficient provenance and assumptions; 1.5 is illustrative only"
}
```

The positive coefficient multiplies each pair's CPU-seconds difference to produce `modeledEnergyJoules`. The output is explicitly labeled `modeled-energy`; missing CPU stays null and overflow is rejected. This is a model, not a measurement of electrical energy or battery-life savings. It does not convert RSS, network bytes or battery percentage to joules.

Paired native savings, EcoGuard idle overhead, protected-work disruption, restore latency and live GUI/sleep/wake acceptance require their own real measurements. Passing import tests or collecting short smoke runs does not establish those targets.
