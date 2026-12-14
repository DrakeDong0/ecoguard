import { median, sampledCpuSeconds } from './summary.mjs';
import { COST_HORIZON_MS, importCostCalibration } from '../../extension/cost-model.js';

export function restoreSchedule(probability, count, seed) {
  if (!Number.isFinite(probability) || probability < 0 || probability > 1 || !Number.isInteger(count) || count < 1 || count > 20) {
    throw new Error('Invalid restore schedule.');
  }
  let state = seed >>> 0;
  return Array.from({ length: count }, () => {
    state = (Math.imul(1664525, state) + 1013904223) >>> 0;
    return state / 4294967296 < probability;
  });
}

export function lifecycleMetrics(samples) {
  if (!Array.isArray(samples) || samples.length < 2) throw new Error('Lifecycle needs at least two samples.');
  let rssByteSeconds = 0, rssAvailable = true;
  const lastCPU = new Map();
  for (let i = 0; i < samples.length; i++) {
    const sample = samples[i], previous = samples[i - 1];
    if (!Number.isFinite(sample.elapsedSeconds) || sample.elapsedSeconds < 0 ||
        !Number.isSafeInteger(sample.bodyBytes) || sample.bodyBytes < 0 ||
        !Array.isArray(sample.processes) || sample.processes.length === 0 ||
        new Set(sample.processes.map(p => p.id)).size !== sample.processes.length ||
        sample.processes.some(p => !Number.isInteger(p.id) || !Number.isFinite(p.cpuTime) || p.cpuTime < 0) ||
        (sample.rssBytes !== null && (!Number.isFinite(sample.rssBytes) || sample.rssBytes < 0))) throw new Error('Invalid lifecycle sample.');
    for (const process of sample.processes) {
      if (lastCPU.has(process.id) && (process.cpuTime < lastCPU.get(process.id) ||
          !previous?.processes.some(item => item.id === process.id))) {
        throw new Error('Process counters reset or reappeared across a sampling gap.');
      }
      lastCPU.set(process.id, process.cpuTime);
    }
    if (!previous) continue;
    const seconds = sample.elapsedSeconds - previous.elapsedSeconds;
    if (seconds <= 0 || sample.bodyBytes < previous.bodyBytes) throw new Error('Lifecycle counters or clock moved backwards.');
    if (sample.rssBytes === null || previous.rssBytes === null) rssAvailable = false;
    else rssByteSeconds += (sample.rssBytes / 2 + previous.rssBytes / 2) * seconds;
  }
  return { cpuSeconds: sampledCpuSeconds(samples), bodyBytes: samples.at(-1).bodyBytes - samples[0].bodyBytes,
    rssMiBMinutes: rssAvailable ? rssByteSeconds / 1_048_576 / 60 : null,
    observedSeconds: samples.at(-1).elapsedSeconds - samples[0].elapsedSeconds };
}

export function summarizeLifecycles(runs) {
  if (!Array.isArray(runs) || runs.length < 6) throw new Error('At least three paired lifecycle runs are required.');
  const pairs = new Map(), reference = runs[0];
  for (const run of runs) {
    if (run.schemaVersion !== 1 || !['baseline', 'treatment'].includes(run.mode) ||
        !['smoke', 'evaluation'].includes(run.kind) || !Number.isInteger(run.pair) || run.pair < 1 ||
        run.kind !== reference.kind || run.browser !== reference.browser || run.platform !== reference.platform ||
        !Number.isInteger(run.config?.tabs) || run.config.tabs < 1 || run.config.tabs > 20 ||
        !Number.isFinite(run.config.horizonSeconds) || !Number.isFinite(run.config.warmupSeconds) ||
        !Array.isArray(run.samples) || !Number.isInteger(run.idleBoundary) || !Number.isInteger(run.restoreBoundary) ||
        JSON.stringify(run.config) !== JSON.stringify(reference.config) ||
        !Array.isArray(run.schedule) || run.schedule.length !== run.config.tabs || run.schedule.some(x => typeof x !== 'boolean') ||
        !Array.isArray(run.restores) || run.restores.length !== run.schedule.filter(Boolean).length ||
        new Set(run.restores.map(x => x.index)).size !== run.restores.length ||
        run.restores.some(x => !Number.isInteger(x.index) || run.schedule[x.index] !== true || !Number.isFinite(x.latencyMs) || x.latencyMs < 0) ||
        (run.finalStates !== undefined && (!Array.isArray(run.finalStates) || run.finalStates.length !== run.config.tabs ||
          run.finalStates.some((value, index) => value !== (run.mode === 'treatment' && !run.schedule[index])))) ||
        run.idleBoundary <= 0 || run.restoreBoundary <= run.idleBoundary || run.restoreBoundary >= run.samples.length - 1) {
      throw new Error('Incompatible or incomplete lifecycle runs.');
    }
    const metrics = lifecycleMetrics(run.samples);
    if (Math.abs(metrics.observedSeconds - run.config.horizonSeconds) > 2 ||
        (run.kind === 'evaluation' && (run.config.horizonSeconds < 600 || run.config.warmupSeconds < 30))) {
      throw new Error('Lifecycle observation window is incomplete.');
    }
    const pair = pairs.get(run.pair) ?? {};
    if (pair[run.mode]) throw new Error('Duplicate lifecycle mode.');
    pair[run.mode] = { ...run, metrics }; pairs.set(run.pair, pair);
  }
  const differences = [...pairs].map(([pair, modes]) => {
    const { baseline, treatment } = modes;
    if (!baseline || !treatment || JSON.stringify(baseline.schedule) !== JSON.stringify(treatment.schedule)) throw new Error('Unmatched lifecycle pair.');
    const difference = key => baseline.metrics[key] === null || treatment.metrics[key] === null ? null : baseline.metrics[key] - treatment.metrics[key];
    const phase = (run, start, end) => lifecycleMetrics(run.samples.slice(start, end + 1));
    const bi = phase(baseline, 0, baseline.idleBoundary), ti = phase(treatment, 0, treatment.idleBoundary);
    const br = phase(baseline, baseline.idleBoundary, baseline.restoreBoundary);
    const tr = phase(treatment, treatment.idleBoundary, treatment.restoreBoundary);
    return { pair, cpuSecondsAvoided: difference('cpuSeconds'), bodyBytesAvoided: difference('bodyBytes'),
      rssMiBMinutesReduced: difference('rssMiBMinutes'),
      idleCPUPerTabSecond: (bi.cpuSeconds / bi.observedSeconds - ti.cpuSeconds / ti.observedSeconds) / baseline.config.tabs,
      idleBytesPerTabSecond: (bi.bodyBytes / bi.observedSeconds - ti.bodyBytes / ti.observedSeconds) / baseline.config.tabs,
      restoreCPUExtraPerTab: baseline.schedule.every(Boolean) ? (tr.cpuSeconds - br.cpuSeconds) / baseline.config.tabs : null,
      restoreBytesExtraPerTab: baseline.schedule.every(Boolean) ? (tr.bodyBytes - br.bodyBytes) / baseline.config.tabs : null,
      restoreLatencyMs: treatment.restores.map(item => item.latencyMs),
      restoredCount: baseline.schedule.filter(Boolean).length };
  });
  return { schemaVersion: 1, kind: reference.kind, config: reference.config, pairCount: differences.length,
    direction: 'baseline minus treatment; positive means lower lifecycle resource use', pairs: differences,
    medianCPUSecondsAvoided: median(differences.map(x => x.cpuSecondsAvoided)),
    medianBodyBytesAvoided: median(differences.map(x => x.bodyBytesAvoided)),
    medianRSSMiBMinutesReduced: median(differences.map(x => x.rssMiBMinutesReduced)),
    limitations: ['Smoke runs validate instrumentation, not savings.',
      'Both conditions load EcoGuard with automatic unloading paused; treatment explicitly discards disposable fixture tabs.',
      'CPU covers sampled browser processes and can miss final counters of exiting processes.',
      'RSS integrates summed resident sets; shared pages may be counted more than once. This is not physical memory freed or energy.',
      'Network counts fixture-server response bodies, not physical-interface bytes. Reloads and stabilization are included.',
      'Profiles are specific to the measured fixture, machine and cache condition; do not relabel them as real-site measurements.'] };
}

export function calibrationFromLifecycles(summary, { hostname, overheadCPUSeconds, measuredAt, source }) {
  if (summary.kind !== 'evaluation' || summary.pairCount < 3 || !summary.pairs.every(x => x.restoreCPUExtraPerTab !== null) ||
      !Number.isFinite(overheadCPUSeconds) || overheadCPUSeconds < 0) throw new Error('Calibration requires full evaluation, all tabs restored and measured extension overhead.');
  const profiles = [{ hostname, idleCPUPerSecond: Math.max(0, median(summary.pairs.map(x => x.idleCPUPerTabSecond))),
    idleBytesPerSecond: Math.max(0, median(summary.pairs.map(x => x.idleBytesPerTabSecond))),
    restoreCPUSeconds: Math.max(0, median(summary.pairs.map(x => x.restoreCPUExtraPerTab))),
    restoreBytes: Math.max(0, median(summary.pairs.map(x => x.restoreBytesExtraPerTab))),
    restoreLatencyMs: Math.max(...summary.pairs.flatMap(x => x.restoreLatencyMs)),
    overheadCPUSeconds, pairCount: summary.pairCount, measuredAt, source }];
  const result = { schemaVersion: 1, kind: 'ecoguard-cost-calibration', horizonMs: COST_HORIZON_MS, profiles };
  importCostCalibration(result); return result;
}
