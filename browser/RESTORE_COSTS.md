# Restore-aware unloading

EcoGuard treats unloading as a resource tradeoff over the next **30 minutes**. Keeping a tab can consume background CPU, issue network requests and occupy memory. Restoring it can consume CPU, transfer bytes and delay use. Memory occupancy, CPU time, network bytes and latency are kept separate; none is converted to electrical energy.

The optional **Check expected restore costs** preference defaults on and applies in standard and aggressive modes. Existing safety checks always run first. When a site lacks calibration or enough local evidence, EcoGuard retains its existing idle threshold, rapid-restore learning and frequent-use behavior (the latter two remain standard-mode features). This fallback is reported in **Check background tabs**; it is not an assertion of net savings.

The checkbox controls the decision gate. Bounded local outcome learning continues when the gate is off; the learning reset clears it along with imported profiles.

## Local learning

Each confirmed EcoGuard unload starts a session-only observation tied to that tab's exact URL. Outcomes are restoration, explicit tab closure or reaching the 30-minute horizon while still observed as unloaded. Restoration includes background reloads. Completion latency is an observation proxy from the first observed restored state to `tabs` reporting complete; it does not establish when an arbitrary site becomes usable. The controlled benchmark uses its fixture's explicit readiness marker instead.

Up to 500 completed outcomes are stored locally without page contents, titles or URLs: hostname, idle minutes, start time, unloaded duration, outcome and optional completion latency. Service-worker recreation preserves pending observations within the same browser session. Navigation, window closure, browser restart and observation gaps longer than 150 seconds leave affected episodes unknown; they never become non-restorations. The alarm interval is one minute. Sleep or delayed alarms therefore sacrifice coverage rather than extrapolate savings through an unobserved period.

Estimates use only cohorts whose start was at least 30 minutes ago, so early returns are not compared with still-incomplete nonreturns. Evidence is grouped by exact hostname and idle-duration buckets `[1,2)`, `[2,4)`, `[4,8)` minutes, etc. At least five mature outcomes within 30 days are required. Probability uses a Beta(1,1) prior: `(restored + 1) / (outcomes + 2)`. Expected unloaded duration is the cohort's mean capped duration, ending at restoration, closure or the horizon.

## Decision and units

For measured CPU-avoidance rate `c`, expected unloaded seconds `T`, restoration probability `p`, incremental reload CPU `R`, and attributable extension overhead `O`:

```
gross CPU benefit = c * T
net CPU benefit  = c * T - p * R - O
net bytes avoided = background bytes avoided per second * T - p * incremental reload bytes
```

Unload only when net CPU benefit exceeds **20% of gross CPU benefit**, expected net bytes avoided is nonnegative, and the larger of calibrated latency and available observed reload latencies is at most **3000 ms**. These are explicit product policy budgets, not a confidence interval. Negative estimates remain visible in diagnostics. No weighted sum mixes bytes, CPU-seconds and memory. This first version has no memory-pressure override.

An imported calibration expires after 30 days. Imported measurements must match the actual site, machine and cache/workload conditions. Local restoration behavior is learned, but CPU/network rates are not silently inferred from tab counts or page size. Sparse observations and uncertain applicability remain limitations of this model; the extension cannot guarantee a causal benefit for an individual unload.

## Importing measurements

In the popup, expand **Your local data → Restore cost calibration**, choose a JSON file up to 256 KiB and then keep **Check expected restore costs** enabled. Import replaces the calibrated-site list atomically and preserves learned outcomes and other settings. Up to 100 unique exact-host profiles are accepted. Required shape:

```json
{
  "schemaVersion": 1,
  "kind": "ecoguard-cost-calibration",
  "horizonMs": 1800000,
  "profiles": [{
    "hostname": "example.org",
    "idleCPUPerSecond": 0.01,
    "restoreCPUSeconds": 4,
    "idleBytesPerSecond": 1000,
    "restoreBytes": 100000,
    "restoreLatencyMs": 1200,
    "overheadCPUSeconds": 0.1,
    "pairCount": 3,
    "measuredAt": 1797200000000,
    "source": "Illustrative only: replace every value with measured evidence"
  }]
}
```

The numbers above are **synthetic documentation values**, not measurements or defaults. All quantities are nonnegative and finite. CPU is CPU-seconds, rates are CPU-seconds/second and response-body bytes/second, and latency is milliseconds. Reload costs are **additional costs compared with activating an already loaded tab**, not its original load cost. `overheadCPUSeconds` is an independently measured, attributable total for one decision over the horizon, including monitoring/unload overhead not already covered by the idle-rate measurement. Avoid double counting. Record its measurement source. At least three paired trials are required.

**Export history as JSON** includes the bounded profiles and outcomes under `costModel`. **Reset learned delays…** clears delays, profiles, outcomes and pending cost observations after confirmation. **Clear history…** keeps learning, including cost profiles/outcomes. Full reset removes both and restores the enabled cost preference along with the standard defaults.

## Lifecycle benchmark

```sh
# Three short alternating pairs, only for validating the instrumentation.
npm run benchmark:restore -- --smoke

# Full evaluation: 30 s warmup + 600 s lifecycle per run, three paired trials.
npm run benchmark:restore -- --workload=polling --cache=warm --restore-probability=0.5 --restore-after-seconds=60

# Repeat with static/heavy pages, warm/cold cache, return probabilities
# 0, 0.25, 0.5, 0.75, 1, and different return delays within the horizon.
```

Only disposable localhost fixture pages are controlled. Each run has its own temporary Chrome profile. Both baseline and treatment load EcoGuard with automatic unloading paused. Treatment explicitly discards the four fixture tabs after sampling begins; baseline leaves them loaded. A seeded Bernoulli schedule selects returns, and each baseline/treatment pair uses the identical schedule. The configured probability is not the observed fraction in four tabs; raw schedules and actual counts are retained. Restored tabs finish their scripted startup, then both runs continue through stabilization and the rest of the horizon. Failures and incomplete restore windows fail the run, preserving earlier completed runs.

Timestamped `build/restore-cost-*/` directories contain `runs.json` and `summary.json`. Positive **baseline minus treatment** differences mean lower observed lifecycle CPU, response-body bytes or integrated summed RSS. Negative results are retained. Idle and reload phases are also reported. Warm fixtures allow cached reload payloads; cold runs clear cache before each return. Static pages have no repeating background work, polling pages issue a 64 KiB fetch and a 10 ms burst every two seconds, and heavy pages perform a 100 ms startup burst and fetch a 512 KiB payload.

The whole lifecycle includes reload and stabilization. Memory is integrated summed process RSS in MiB-minutes, not physical memory freed; shared pages can be counted repeatedly. CPU sampling can miss final counters when a process exits. Server body bytes exclude protocol overhead and are not physical-interface traffic. Both arms include the extension, so this protocol does not independently isolate its monitoring overhead. Use the separate idle on/off experiment (`npm run benchmark:browser -- --idle`) or another justified measurement for that overhead. Do not run other browser benchmarks concurrently during a full evaluation.

To produce an importable **fixture-only** calibration, run a full evaluation with every tab restored and supply independently measured overhead as `--overhead-cpu-seconds=VALUE`. The runner then emits `calibration.json` for **127.0.0.1 only**. Smoke runs cannot emit calibration. Profiles use median paired idle-rate/restore-cost differences with negative fitted cost/rate values clamped to zero; raw signed differences remain in the summary. Reload latency uses the maximum observed fixture latency. Loopback bytes are only a calibration proxy for this local workload. Do not relabel a fixture profile as a real-site measurement. Real sites require their own controlled paired measurements under comparable cache and network conditions. Full workload sweeps, real-site calibrations and energy claims remain separate research work.
