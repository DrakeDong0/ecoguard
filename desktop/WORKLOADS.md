# Controlled evaluation workloads — chunk 11

Use disposable local fixtures to check resource observations and EcoGuard behavior before collecting paired measurements. These fixtures provide raw observations. The [chunk 12 evaluation guide](../evaluation/README.md) covers combined import/validation and baseline/treatment summaries; no native savings or battery improvement is established here.

## Browser fixtures

Run `npm run fixtures:browser` and open `http://127.0.0.1:8765`. The server binds only loopback and serves fixed generated resources with no external dependencies or file serving. The index links to a 32 MiB touched allocation, an editable draft, generated playing media, an embedded frame and a CPU/loopback-fetch workload. A separate slow download exercises the download veto. Close the test tabs and stop the server with Ctrl+C when finished.

`npm test` checks fixed-resource serving and path/method rejection. `npm run test:browser` separately exercises protected states and unload/restore in isolated real Chrome. See [the browser guide](../browser/README.md) for browser acceptance and the existing browser-only collector. Loopback payload bytes are fixture traffic, separate from the native sampler's physical-interface network counters.

## Native disposable app

```sh
npm run build:workload
open -n build/EcoGuardWorkload.app
```

This separate regular AppKit app has bundle ID `org.example.EcoGuardEvaluationWorkload`. It does not modify EcoGuard preferences, enroll itself, signal another process, change priority, access working documents or make network requests. It is not embedded in `EcoGuard.app`. The existing tiny `desktop/Tests/Fixtures/ActionFixture.c` remains dedicated to watchdog/priority integration tests.

Defaults retain a touched 256 MiB allocation and schedule one 50 ms CPU burst per second on a single serial utility queue. This is a nominal 5% of one CPU core, affected by scheduling and power management. The allocation meets the policy's 200 MiB evidence threshold initially on typical local runs, but actual RSS is sampled rather than assumed; macOS may compress or reclaim pages. Suspension retains memory. The workload exits after 720 seconds of awake runtime, including time spent suspended while the machine is awake. It writes an initial checkpoint after allocation, periodic observations and a final checkpoint on timeout, Quit, window close, INT or TERM. A suspended app cannot sample or respond until resumed. Close the window or choose Quit to finish early.

The window and stdout show the report path. By default it is a unique `EcoGuardWorkload-<UUID>.json` in the current user's temporary directory. Supply a new output path to preserve observations under `build/` instead. Existing files, directories and symlinks are refused before allocating memory. Report checkpoints use private temporary files and atomic replacement with mode `0600`. Missing parent directories and write failures produce a nonzero exit; a crash/force quit leaves the most recent completed checkpoint with `completionReason: "running"`.

## Short automated run

```sh
build/EcoGuardWorkload.app/Contents/MacOS/EcoGuardWorkload \
  --headless --duration-seconds 3 --memory-mib 8 \
  --cpu-ms 20 --interval-ms 100 --sample-ms 250 \
  --output "$PWD/build/native-smoke-01.json"
```

Headless mode creates no window and does not activate the app. It still uses the AppKit event loop and requires a macOS login session. It is for sampler/lifecycle checks; use the regular app for live enrollment/focus checks. Invalid arguments exit with status 2; runtime failures exit with status 1. There is no PID or process-action argument. `--help` lists all options.

Bounds are 1–3600 seconds, 1–512 MiB, 0–100 ms per CPU burst, 100–5000 ms between bursts and 250–15000 ms between samples. Bursts may occupy at most half an interval. Configurations allowing more than 1000 periodic samples are refused, bounding retained observations and checkpoint work. Use a longer sample interval for long runs. `--cpu-ms 0` supplies a memory-only workload with periodic instrumentation.

`npm run test:workload` builds/signs the bundle and checks real CPU/RSS readings, self identity, timed exit, TERM completion, force-quit checkpoint preservation, existing-file refusal and rejection of external PID/unbounded inputs. Tests signal only the child they launch. `npm run verify` includes these checks and the native configuration/private-checkpoint tests. AppKit startup, the existing `setpriority` tests and local browser server may require running outside a restrictive development sandbox. These automated checks do not establish live GUI focus, enrollment, VoiceOver or sleep/wake acceptance.

## Observe and exercise explicit actions

1. Build/open `EcoGuard.app` and the regular workload. In EcoGuard Settings, enroll only **EcoGuard Workload** and set a one-minute inactivity threshold for a short demonstration.
2. Put the workload in the background. Allow fresh observation grace and monitoring ticks. Check the candidate/panel resource labels and confirm they refer to the workload's main process. Unknown/insufficient evidence must stay ineligible.
3. Exercise Cancel first. Then use the explicit lower-priority or confirmed short-pause action only on the workload. Check **Resume all**, foreground resume and timeout resume as listed in [ACCEPTANCE.md](ACCEPTANCE.md). Relaunch the workload to restore normal priority if necessary. Never reuse a working app for these checks.
4. Finish the workload, remove its enrollment rule and restore your preferred inactivity setting. Keep desired exports; delete only unwanted fixture reports and the generated workload bundle to clean up. No persistent service is installed.

## Raw observations and paired evaluation

Each versioned report identifies workload `ecoguard-native-v1`, configuration, OS/architecture, start time, completion reason and ordered elapsed-time observations. Each observation retains the sampled PID/start/owner/executable identity, cumulative CPU seconds, CPU percent of one core and main-process RSS bytes, plus system network/power observations. First-sample CPU rate and unavailable readings remain explicit `null`; errors are retained. The touched-memory size is configuration, not a measurement of resident bytes or memory freed.

Sampling, AppKit, JSON serialization and checkpoint I/O consume resources inside the measured workload. This fixture measures itself and therefore cannot measure EcoGuard's own overhead. Its network and battery readings describe the system, not the workload. Missing observations during suspension must not be invented or interpolated as zero. Physical-interface counters exclude the browser fixture's loopback traffic. A partial `running`, error or early-quit report must not silently count as a completed paired evaluation run.

For the intended evaluation, warm up for two minutes and observe for ten, using equivalent configurations and at least three pairs with alternating baseline/treatment order. Set the same five-minute inactivity threshold for those runs. Record versions, brightness, power mode, foreground activity, actual explicit actions and AC/battery transitions alongside raw exports. Keep these raw fixture reports and label baseline/treatment, experimental conditions and explicit actions in a separate versioned manifest; see [the evaluation guide](../evaluation/README.md). Use a unique output filename on each run. Capture EcoGuard's export as well if recommendations/actions are exercised. Report network and battery only within their attribution limits and exclude AC/charging runs from discharge comparisons. The importer reports validated observed differences; actual paired native measurements, savings and overhead targets remain pending.
