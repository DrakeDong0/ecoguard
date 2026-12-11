import { median, validateRun as validateBrowserRun } from '../browser/summary.mjs';
import { importNativeReport } from './native.mjs';
import { bounded, check, equal, finite, textValue } from './validation.mjs';

export function validateContext(context) {
  check(context && ['machine', 'ecoGuardVersion', 'powerMode', 'foregroundActivity'].every(key => textValue(context[key])) &&
    finite(context.brightnessPercent) && context.brightnessPercent <= 100 && context.idleMinutes === 5,
  'Each run requires machine, EcoGuard version, power mode, foreground activity, brightness (0–100) and a five-minute idle setting.');
  return Object.fromEntries(['machine', 'ecoGuardVersion', 'powerMode', 'foregroundActivity', 'brightnessPercent', 'idleMinutes']
    .map(key => [key, context[key]]));
}

export function validateManifest(manifest) {
  check(manifest?.schemaVersion === 1 && ['smoke', 'evaluation'].includes(manifest.kind) &&
    Array.isArray(manifest.runs) && bounded(manifest.runs.length, 6, 200),
  'Expected a version 1 smoke/evaluation manifest with 6–200 runs.');
  if (manifest.energyModel !== undefined) {
    check(finite(manifest.energyModel?.joulesPerCPUSecond) && manifest.energyModel.joulesPerCPUSecond > 0 &&
      textValue(manifest.energyModel.source), 'Energy modeling requires a positive joulesPerCPUSecond coefficient and its source.');
  }
  for (const run of manifest.runs) {
    check(['native', 'browser'].includes(run?.component) && ['baseline', 'treatment'].includes(run.mode) &&
      bounded(run.pair, 1, 100) && textValue(run.raw) && Array.isArray(run.actions) && run.actions.length <= 1000 &&
      run.actions.every(textValue) && (run.mode !== 'baseline' || run.actions.length === 0),
    'Invalid run component/pair/mode/raw/actions; baseline must have no EcoGuard actions.');
    validateContext(run.context);
    if (run.component === 'native') {
      check(run.window && finite(run.window.warmupSeconds) && finite(run.window.durationSeconds) && run.runIndex === undefined,
        'Native run requires an observation window and cannot select an array index.');
    } else {
      check(run.window === undefined, 'Browser raw reports already define their observation window.');
      check(run.runIndex === undefined || bounded(run.runIndex, 0, 199), 'Invalid browser raw array index.');
    }
  }
  return manifest;
}

function importBrowserReport(raw, entry, kind) {
  const run = validateBrowserRun(raw);
  check(run.pair === entry.pair && run.mode === entry.mode && run.kind === kind, 'Browser raw pair/mode/kind conflicts with manifest.');
  const metrics = { cpuSeconds: run.metrics.cpuSeconds, rssMedianBytes: run.metrics.rssMedianBytes,
    loopbackBytes: run.metrics.loopbackBytes, batteryDischargePercentagePoints: null };
  return {
    startedAt: run.startedAt, elapsedSeconds: run.elapsedSeconds,
    compatibility: { browser: run.browser, platform: run.platform,
      config: Object.fromEntries(['pages', 'durationSeconds', 'warmupSeconds'].map(key => [key, run.config[key]])) },
    metrics, unavailableReasons: Object.fromEntries(Object.entries(metrics).map(([key, value]) =>
      [key, value !== null ? null : key === 'batteryDischargePercentagePoints' ? 'browser-collector-does-not-measure-battery' : 'unavailable-browser-measurement'])),
    coverage: { sampleCount: run.samples.length, rssSampleCount: run.samples.filter(sample => sample.rssBytes !== null).length,
      firstElapsedSeconds: run.samples[0].elapsedSeconds, lastElapsedSeconds: run.samples.at(-1).elapsedSeconds },
    discardedTabs: run.discardedTabs
  };
}

function summarizeGroup(component, runs, kind, energyModel) {
  const reference = runs[0];
  const pairs = new Map();
  for (const run of runs) {
    check(equal(run.compatibility, reference.compatibility) && equal(run.context, reference.context),
      `Incompatible ${component} workload, platform, version, window or experimental conditions.`);
    const pair = pairs.get(run.pair) ?? {};
    check(!pair[run.mode], `Duplicate ${component} ${run.mode} in pair ${run.pair}.`);
    pair[run.mode] = run;
    pairs.set(run.pair, pair);
  }
  check(pairs.size >= 3, `At least three complete ${component} baseline/treatment pairs are required.`);
  const ordered = [...pairs].sort(([a], [b]) => a - b);
  let previousEnd = -Infinity, previousFirstMode = null;
  const metrics = Object.keys(reference.metrics);
  const deltas = ordered.map(([pair, { baseline, treatment }], index) => {
    check(pair === index + 1 && baseline && treatment, `Missing or incomplete sequential ${component} pair.`);
    const chronology = [baseline, treatment].sort((a, b) => Date.parse(a.startedAt) - Date.parse(b.startedAt));
    check(chronology[0].mode !== previousFirstMode, `Alternate baseline/treatment order between ${component} pairs.`);
    previousFirstMode = chronology[0].mode;
    for (const run of chronology) {
      const start = Date.parse(run.startedAt);
      // Browser startedAt is the start of observation; its warmup precedes it.
      const warmup = component === 'browser' ? run.compatibility.config.warmupSeconds : 0;
      check(start - warmup * 1000 >= previousEnd, `Overlapping or out-of-order ${component} runs.`);
      previousEnd = start + run.elapsedSeconds * 1000;
    }
    const difference = Object.fromEntries(metrics.map(key => [key,
      baseline.metrics[key] === null || treatment.metrics[key] === null ? null : treatment.metrics[key] - baseline.metrics[key]]));
    if (energyModel) difference.modeledEnergyJoules = difference.cpuSeconds === null ? null : difference.cpuSeconds * energyModel.joulesPerCPUSecond;
    check(Object.values(difference).every(value => value === null || Number.isFinite(value)), 'Metric difference/model overflow.');
    return { pair, order: chronology.map(run => run.mode), difference };
  });
  const keys = Object.keys(deltas[0].difference);
  const units = {
    cpuSeconds: { unit: 'CPU seconds', scope: component === 'native' ? 'workload-main-process' : 'sampled-Chrome-processes' },
    rssMedianBytes: { unit: 'bytes', scope: component === 'native' ? 'workload-main-process-RSS' : 'summed-Chrome-process-RSS' },
    ...(component === 'native' ? {
      systemReceivedBytes: { unit: 'bytes received', scope: 'system-en-interfaces' },
      systemSentBytes: { unit: 'bytes sent', scope: 'system-en-interfaces' }
    } : { loopbackBytes: { unit: 'response-body bytes', scope: 'fixture-server-loopback' } }),
    batteryDischargePercentagePoints: { unit: 'battery percentage points discharged', scope: 'system' },
    ...(energyModel ? { modeledEnergyJoules: { unit: 'joules', scope: 'modeled-from-CPU-coefficient' } } : {})
  };
  return {
    component, kind, pairCount: pairs.size, compatibility: reference.compatibility, context: reference.context,
    direction: 'treatment minus baseline', units, pairs: deltas,
    availablePairs: Object.fromEntries(keys.map(key => [key, deltas.filter(pair => pair.difference[key] !== null).length])),
    medianDifference: Object.fromEntries(keys.map(key => [key, median(deltas.map(pair => pair.difference[key]))])),
    runs,
    limitations: [
      ...(kind === 'smoke' ? ['Smoke data checks the import pipeline only; it does not establish savings or steady-state behavior.'] : []),
      'Paired differences are observations; foreground work, scheduling and other system activity can affect results.',
      'Context and explicit action notes are supplied by the experimenter; this importer cannot verify EcoGuard state or actions.',
      ...(component === 'native' ? [
        'CPU/RSS cover the disposable workload main process, including its sampler/checkpoint overhead; helpers and EcoGuard overhead are excluded.',
        'RSS is the median of available real samples, not a time-weighted mean or physical memory freed. Suspension retains memory and creates sampling gaps.',
        'Network RX/TX and battery discharge are system observations, not per-app measurements. Missing samples, interface changes or rollbacks make network deltas unavailable.',
        'Battery comparisons require battery-only, explicitly noncharging samples with nonincreasing percentage throughout the raw run, including warmup. Transitions between samples are unobservable.'
      ] : [
        'CPU covers sampled Chrome processes and can miss the final CPU interval of exiting processes.',
        'RSS sums available process resident sets and can double-count shared pages; it is not physical memory freed.',
        'Network bytes are fixture-server loopback response bodies, distinct from native system-interface counters. Battery is unavailable.',
        'Browser totals do not isolate extension-only overhead; discarded-tab counts alone do not establish safety or restore speed.'
      ]),
      ...(energyModel ? ['Modeled energy is CPU-seconds difference times the supplied coefficient, not measured electrical energy or battery-life savings.'] :
        ['No energy conversion was requested; no energy or battery-life savings are inferred.'])
    ]
  };
}

// The loader supplies untouched parsed raw reports plus source hashes. Keeping
// import separate from filesystem access makes validation deterministic.
export function summarizeExperiment(manifest, sources) {
  validateManifest(manifest);
  check(Array.isArray(sources) && sources.length === manifest.runs.length, 'One raw source is required per manifest entry.');
  const groups = new Map(), seen = new Set();
  manifest.runs.forEach((entry, index) => {
    const source = sources[index];
    const sourceKey = `${source?.sha256}:${entry.runIndex ?? ''}`;
    check(source && /^[a-f0-9]{64}$/.test(source.sha256) && textValue(source.path) && !seen.has(sourceKey),
      'Raw reports must be distinct and have SHA-256 provenance.');
    seen.add(sourceKey);
    let raw = source.report;
    if (entry.runIndex !== undefined) {
      check(Array.isArray(raw) && raw[entry.runIndex] !== undefined, 'Browser array index does not select an existing raw run.');
      raw = raw[entry.runIndex];
    }
    const imported = entry.component === 'native' ? importNativeReport(raw, entry.window, manifest.kind) :
      importBrowserReport(raw, entry, manifest.kind);
    const group = groups.get(entry.component) ?? [];
    group.push({ pair: entry.pair, mode: entry.mode, ...imported, context: validateContext(entry.context), actions: entry.actions,
      source: { path: source.path, sha256: source.sha256, ...(entry.runIndex !== undefined ? { runIndex: entry.runIndex } : {}) } });
    groups.set(entry.component, group);
  });
  return {
    schemaVersion: 1, kind: manifest.kind, direction: 'treatment minus baseline',
    energyModel: manifest.energyModel ? { label: 'modeled-energy', joulesPerCPUSecond: manifest.energyModel.joulesPerCPUSecond,
      source: manifest.energyModel.source } : null,
    components: [...groups].map(([component, runs]) => summarizeGroup(component, runs, manifest.kind, manifest.energyModel)),
    limitations: ['Component metrics are kept separate. Do not add browser loopback bytes to native system bytes, or sum simultaneous system battery/network observations.',
      'Keep the manifest and every raw report alongside this summary; source hashes identify inputs without replacing the raw evidence.',
      'This summary does not measure EcoGuard idle overhead, protected-work disruption or restore latency. Those require separate acceptance/evaluation runs.']
  };
}
