import { median } from '../browser/summary.mjs';
import { bounded, check, finite, identityKey, integer, monotonic, nullable, textValue, timestamp } from './validation.mjs';

function validateNetwork(network) {
  check(network?.scope === 'system-en-interfaces' && Array.isArray(network.interfaces) &&
    bounded(network.interfaces.length, 1, 256) && integer(network.receivedBytes) && integer(network.sentBytes),
  'Invalid native system network counters.');
  let rx = 0, tx = 0;
  const names = new Set(), indices = new Set();
  for (const item of network.interfaces) {
    check(typeof item?.name === 'string' && /^en\d+$/.test(item.name) && bounded(item.index, 1, 4294967295) &&
      integer(item.receivedBytes) && integer(item.sentBytes) && !names.has(item.name) && !indices.has(item.index),
    'Invalid or duplicate native network interface.');
    names.add(item.name); indices.add(item.index);
    rx += item.receivedBytes; tx += item.sentBytes;
  }
  check(integer(rx) && integer(tx) && rx === network.receivedBytes && tx === network.sentBytes,
    'Native network totals do not match interfaces or exceed exact integer precision.');
}

function validateSystem(system) {
  check(system && integer(system.timestampMilliseconds) && monotonic(system.monotonicNanoseconds) &&
    system.power?.scope === 'system' && nullable(system.power.batteryPercent, value => finite(value) && value <= 100) &&
    [null, 'ac', 'battery', 'ups'].includes(system.power.powerSource) &&
    [null, true, false].includes(system.power.isCharging), 'Invalid native system/power observation.');
  if (system.network === null) check(textValue(system.networkUnavailableReason), 'Missing native network error.');
  else {
    check(system.networkUnavailableReason === null, 'Conflicting native network result/error.');
    validateNetwork(system.network);
  }
}

function validateConfiguration(config) {
  check(config && bounded(config.durationSeconds, 1, 3600) && bounded(config.memoryMiB, 1, 512) &&
    bounded(config.cpuMilliseconds, 0, 100) && bounded(config.intervalMilliseconds, 100, 5000) &&
    bounded(config.sampleMilliseconds, 250, 15000) && config.cpuMilliseconds * 2 <= config.intervalMilliseconds &&
    Math.floor(config.durationSeconds * 1000 / config.sampleMilliseconds) <= 1000 &&
    typeof config.headless === 'boolean' && textValue(config.output), 'Invalid native workload configuration.');
}

export function validateNativeReport(report) {
  check(report?.schemaVersion === 1 && report.kind === 'workload-observations' &&
    report.workload === 'ecoguard-native-v1' && textValue(report.platform) && timestamp(report.startedAt) &&
    report.completionReason === 'duration' && Array.isArray(report.observations) &&
    bounded(report.observations.length, 2, 1002), 'Invalid, partial or unsupported native workload report.');
  validateConfiguration(report.configuration);
  let previousElapsed = -1, previousSystem = null, previousProcess = null, identity = null;
  let originElapsed = null, originSystem = null;
  for (const observation of report.observations) {
    check(finite(observation?.elapsedSeconds) && observation.elapsedSeconds > previousElapsed,
      'Nonmonotonic native elapsed observations.');
    validateSystem(observation.system);
    if (originElapsed === null) { originElapsed = observation.elapsedSeconds; originSystem = observation.system.monotonicNanoseconds; }
    check(Math.abs((observation.system.monotonicNanoseconds - originSystem) / 1e9 -
      (observation.elapsedSeconds - originElapsed)) <= 2, 'Native elapsed observations disagree with the raw system clock.');
    check(previousSystem === null || observation.system.monotonicNanoseconds > previousSystem,
      'Native system clock moved backwards.');
    previousSystem = observation.system.monotonicNanoseconds;
    if (observation.process === null) {
      check(textValue(observation.processUnavailableReason), 'Missing native process error.');
    } else {
      const sample = observation.process;
      const currentIdentity = identityKey(sample?.identity);
      check(identity === null || identity === currentIdentity, 'Native process identity changed within a run.');
      identity = currentIdentity;
      check(observation.processUnavailableReason === null && sample.scope === 'main-process' &&
        nullable(sample.bundleIdentifier, textValue) && integer(sample.timestampMilliseconds) &&
        monotonic(sample.monotonicNanoseconds) && integer(sample.userCPUNanoseconds) && integer(sample.systemCPUNanoseconds) &&
        finite(sample.cumulativeCPUSeconds) && integer(sample.residentBytes) && nullable(sample.cpuPercentOfOneCore),
      'Invalid native process measurement or conflicting error.');
      check(Math.abs(sample.cumulativeCPUSeconds - (sample.userCPUNanoseconds / 1e9 + sample.systemCPUNanoseconds / 1e9)) < 1e-6,
        'Native CPU seconds do not match raw counters.');
      check(Math.abs(sample.monotonicNanoseconds - observation.system.monotonicNanoseconds) / 1e9 <= 2,
        'Native process and system clocks disagree.');
      check(previousProcess === null || (sample.monotonicNanoseconds > previousProcess.monotonicNanoseconds &&
        sample.userCPUNanoseconds >= previousProcess.userCPUNanoseconds &&
        sample.systemCPUNanoseconds >= previousProcess.systemCPUNanoseconds), 'Native process clock/CPU counter moved backwards.');
      previousProcess = sample;
    }
    previousElapsed = observation.elapsedSeconds;
  }
  const tolerance = Math.max(2, report.configuration.sampleMilliseconds / 1000 * 2);
  check(report.observations[0].elapsedSeconds <= tolerance &&
    Math.abs(previousElapsed - report.configuration.durationSeconds) <= tolerance,
  'Native report does not cover its configured lifetime.');
  return report;
}

function networkMetric(observations, key) {
  let previous = null;
  for (const { system: { network } } of observations) {
    if (network === null) return { value: null, reason: 'unavailable-network-sample' };
    const current = [...network.interfaces].sort((a, b) => a.name.localeCompare(b.name));
    if (previous && (current.length !== previous.length || current.some((item, index) => {
      const old = previous[index];
      return item.name !== old.name || item.index !== old.index || item.receivedBytes < old.receivedBytes || item.sentBytes < old.sentBytes;
    }))) return { value: null, reason: 'network-interface-change-or-counter-rollback' };
    previous = current;
  }
  return { value: observations.at(-1).system.network[key] - observations[0].system.network[key], reason: null };
}

function batteryMetric(observations, allObservations) {
  let previous = null;
  for (const { system: { power } } of allObservations) {
    if (power.powerSource !== 'battery' || power.isCharging !== false || power.batteryPercent === null) {
      return { value: null, reason: 'requires-battery-only-known-noncharging-samples' };
    }
    if (previous !== null && power.batteryPercent > previous) return { value: null, reason: 'battery-percentage-increased' };
    previous = power.batteryPercent;
  }
  return { value: observations[0].system.power.batteryPercent - observations.at(-1).system.power.batteryPercent, reason: null };
}

export function importNativeReport(raw, window, kind) {
  const report = validateNativeReport(raw);
  check(window && finite(window.warmupSeconds) && finite(window.durationSeconds) && window.durationSeconds >= 1 &&
    window.warmupSeconds + window.durationSeconds <= report.configuration.durationSeconds,
  'Invalid native observation window.');
  check(kind !== 'evaluation' || (window.warmupSeconds >= 120 && window.durationSeconds >= 600),
    'Evaluation requires at least 120 seconds of warmup and 600 seconds of observation.');
  // Select real boundary samples. Never fill suspension gaps or interpolate zeroes.
  const first = report.observations.findIndex(sample => sample.elapsedSeconds >= window.warmupSeconds);
  const last = report.observations.findIndex(sample => sample.elapsedSeconds >= window.warmupSeconds + window.durationSeconds);
  const tolerance = Math.max(2, report.configuration.sampleMilliseconds / 1000 * 2);
  check(first >= 0 && last > first && report.observations[first].elapsedSeconds - window.warmupSeconds <= tolerance &&
    report.observations[last].elapsedSeconds - window.warmupSeconds - window.durationSeconds <= tolerance,
  'Native observation window lacks real boundary samples (possibly suspended).');
  const observations = report.observations.slice(first, last + 1);
  const start = observations[0], end = observations.at(-1);
  const cpu = start.process === null || end.process === null
    ? { value: null, reason: 'unavailable-process-boundary-sample' }
    : { value: (end.process.userCPUNanoseconds - start.process.userCPUNanoseconds) / 1e9 +
        (end.process.systemCPUNanoseconds - start.process.systemCPUNanoseconds) / 1e9, reason: null };
  const rss = observations.flatMap(sample => sample.process === null ? [] : [sample.process.residentBytes]);
  const metrics = { cpuSeconds: cpu, rssMedianBytes: { value: median(rss), reason: rss.length ? null : 'unavailable-process-samples' },
    systemReceivedBytes: networkMetric(observations, 'receivedBytes'), systemSentBytes: networkMetric(observations, 'sentBytes'),
    batteryDischargePercentagePoints: batteryMetric(observations, report.observations) };
  const { output, ...config } = report.configuration;
  return {
    startedAt: report.startedAt, elapsedSeconds: report.observations.at(-1).elapsedSeconds,
    compatibility: { workload: report.workload, platform: report.platform, config, window },
    metrics: Object.fromEntries(Object.entries(metrics).map(([key, metric]) => [key, metric.value])),
    unavailableReasons: Object.fromEntries(Object.entries(metrics).map(([key, metric]) => [key, metric.reason])),
    coverage: { sampleCount: observations.length, processSampleCount: rss.length,
      firstElapsedSeconds: start.elapsedSeconds, lastElapsedSeconds: end.elapsedSeconds,
      observedSeconds: end.elapsedSeconds - start.elapsedSeconds,
      maximumSampleGapSeconds: Math.max(...observations.slice(1).map((sample, index) => sample.elapsedSeconds - observations[index].elapsedSeconds)) }
  };
}
