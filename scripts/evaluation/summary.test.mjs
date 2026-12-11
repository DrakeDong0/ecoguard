import { test } from 'node:test';
import assert from 'node:assert/strict';
import { importNativeReport, validateNativeReport } from './native.mjs';
import { summarizeExperiment } from './summary.mjs';
import { experiment, nativeReport } from './fixtures.mjs';

const window = { warmupSeconds: 2, durationSeconds: 10 };

test('native import excludes warmup and derives CPU, observed RSS, system bytes and battery discharge', () => {
  const run = importNativeReport(nativeReport(0), window, 'smoke');
  assert.equal(run.metrics.cpuSeconds, 1);
  assert.equal(run.metrics.rssMedianBytes, 300000000);
  assert.equal(run.metrics.systemReceivedBytes, 100);
  assert.equal(run.metrics.systemSentBytes, 200);
  assert.ok(Math.abs(run.metrics.batteryDischargePercentagePoints - 0.1) < 1e-10);
  assert.deepEqual(run.coverage, { sampleCount: 11, processSampleCount: 11,
    firstElapsedSeconds: 2, lastElapsedSeconds: 12, observedSeconds: 10, maximumSampleGapSeconds: 1 });
  assert.ok(Object.values(run.unavailableReasons).every(value => value === null));
});

test('combined import keeps browser and native attribution separate with counts and treatment-minus-baseline deltas', () => {
  const native = experiment(), browser = experiment('browser');
  const summary = summarizeExperiment({ ...native.manifest, runs: [...native.manifest.runs, ...browser.manifest.runs] },
    [...native.sources, ...browser.sources]);
  assert.equal(summary.components.length, 2);
  const [a, b] = summary.components;
  assert.equal(a.pairCount, 3);
  assert.ok(Math.abs(a.medianDifference.cpuSeconds + 0.5) < 1e-10);
  assert.equal(a.medianDifference.rssMedianBytes, -50000000);
  assert.equal(a.availablePairs.systemReceivedBytes, 3);
  assert.equal(b.medianDifference.cpuSeconds, -0.5);
  assert.equal(b.medianDifference.rssMedianBytes, null);
  assert.equal(b.availablePairs.batteryDischargePercentagePoints, 0);
  assert.equal(b.medianDifference.loopbackBytes, 0);
  assert.equal(a.medianDifference.loopbackBytes, undefined);
  assert.equal(b.medianDifference.systemReceivedBytes, undefined);
  assert.equal(a.units.systemReceivedBytes.scope, 'system-en-interfaces');
  assert.equal(b.units.loopbackBytes.scope, 'fixture-server-loopback');
  assert.equal(summary.energyModel, null);
  assert.match(a.limitations[0], /Smoke/);
});

test('optional energy uses only supplied coefficient, labels modeling and preserves nulls', () => {
  const { manifest, sources } = experiment();
  manifest.energyModel = { joulesPerCPUSecond: 2, source: 'synthetic coefficient, test only' };
  const result = summarizeExperiment(manifest, sources);
  assert.equal(result.energyModel.label, 'modeled-energy');
  assert.ok(Math.abs(result.components[0].medianDifference.modeledEnergyJoules + 1) < 1e-10);
  for (const { report } of sources) {
    report.observations[2].process = null; report.observations[2].processUnavailableReason = 'unavailable';
  }
  const unavailable = summarizeExperiment(manifest, sources).components[0];
  assert.equal(unavailable.medianDifference.cpuSeconds, null);
  assert.equal(unavailable.medianDifference.modeledEnergyJoules, null);
  assert.equal(unavailable.availablePairs.modeledEnergyJoules, 0);
  assert.equal(unavailable.runs[0].unavailableReasons.cpuSeconds, 'unavailable-process-boundary-sample');
  assert.equal(unavailable.runs[0].metrics.rssMedianBytes, 300000000);
  assert.equal(unavailable.runs[0].coverage.processSampleCount, 10);
});

test('missing process readings remain null rather than being filled with zero', () => {
  const report = nativeReport(0);
  for (const sample of report.observations) { sample.process = null; sample.processUnavailableReason = 'unavailable'; }
  const result = importNativeReport(report, window, 'smoke');
  assert.equal(result.metrics.cpuSeconds, null);
  assert.equal(result.metrics.rssMedianBytes, null);
  assert.equal(result.metrics.systemReceivedBytes, 100);
  assert.equal(result.coverage.processSampleCount, 0);
});

test('unavailable network, interface changes and counter rollbacks invalidate the whole network delta', () => {
  for (const mutate of [
    sample => { sample.system.network = null; sample.system.networkUnavailableReason = 'unavailable'; },
    sample => { sample.system.network.interfaces[0].index = 2; },
    sample => { sample.system.network.interfaces[0].name = 'en1'; },
    sample => { sample.system.network.receivedBytes = sample.system.network.interfaces[0].receivedBytes = 1; }
  ]) {
    const report = nativeReport(0); mutate(report.observations[5]);
    const result = importNativeReport(report, window, 'smoke');
    assert.equal(result.metrics.systemReceivedBytes, null);
    assert.equal(result.metrics.systemSentBytes, null);
    assert.ok(result.unavailableReasons.systemReceivedBytes);
  }
});

test('AC, charging, unknown power and rising battery percentages exclude battery discharge including warmup', () => {
  for (const change of [{ powerSource: 'ac' }, { powerSource: 'ups' }, { powerSource: null },
    { isCharging: true }, { isCharging: null }, { batteryPercent: null }, { batteryPercent: 90 }]) {
    const report = nativeReport(0); Object.assign(report.observations[5].system.power, change);
    const result = importNativeReport(report, window, 'smoke');
    assert.equal(result.metrics.batteryDischargePercentagePoints, null);
    assert.ok(result.unavailableReasons.batteryDischargePercentagePoints);
  }
  const report = nativeReport(0); report.observations[0].system.power.powerSource = 'ac';
  assert.equal(importNativeReport(report, window, 'smoke').metrics.batteryDischargePercentagePoints, null);
});

test('suspension gaps retain coverage and endpoint CPU without interpolating RSS; missing boundaries reject', () => {
  const report = nativeReport(0);
  report.observations = report.observations.filter(sample => sample.elapsedSeconds < 3 || sample.elapsedSeconds > 9);
  const result = importNativeReport(report, window, 'smoke');
  assert.equal(result.metrics.cpuSeconds, 1);
  assert.equal(result.coverage.maximumSampleGapSeconds, 8);
  assert.equal(result.coverage.processSampleCount, 4);
  assert.throws(() => importNativeReport(report, { warmupSeconds: 3, durationSeconds: 9 }, 'smoke'), /boundary/);
});

test('native report rejects malformed, partial, identity-switched, regressed or precision-losing observations', () => {
  for (const mutate of [
    r => { r.schemaVersion = 2; }, r => { r.workload = 'unknown'; }, r => { r.startedAt = 'invalid'; },
    r => { r.completionReason = 'running'; }, r => { r.completionReason = 'quit'; }, r => { r.completionReason = 'sigterm'; },
    r => { r.configuration.memoryMiB = 513; }, r => { r.configuration.cpuMilliseconds = 1000; },
    r => { r.configuration.sampleMilliseconds = 1; }, r => { r.configuration.headless = 'false'; },
    r => { r.observations[3].elapsedSeconds = 1; }, r => { r.observations[3].system.monotonicNanoseconds = 1; },
    r => { for (const sample of r.observations) sample.system.monotonicNanoseconds *= 10; },
    r => { for (const sample of r.observations) sample.process.monotonicNanoseconds += 10e9; },
    r => { r.observations[3].process.identity.pid++; }, r => { r.observations[3].process.identity.startMicroseconds++; },
    r => { r.observations[3].process.identity.executablePath = 'relative'; },
    r => { r.observations[3].process.cumulativeCPUSeconds = 2; },
    r => { r.observations[3].process.userCPUNanoseconds = 0; r.observations[3].process.cumulativeCPUSeconds = 0; },
    r => { r.observations[3].process.residentBytes = -1; }, r => { delete r.observations[3].process; },
    r => { r.observations[3].processUnavailableReason = 'conflicting error'; },
    r => { r.observations[3].system.network.receivedBytes++; },
    r => { r.observations[3].system.network.interfaces.push({ ...r.observations[3].system.network.interfaces[0] }); },
    r => { r.observations[3].system.network.receivedBytes = 2 ** 53; },
    r => { r.observations[3].system.power.batteryPercent = 101; },
    r => { delete r.observations[3].system.power.isCharging; },
    r => { r.observations = r.observations.slice(0, 3); }
  ]) {
    const report = nativeReport(0); mutate(report);
    assert.throws(() => validateNativeReport(report), undefined, mutate.toString());
  }
});

test('summary rejects incompatible metadata, missing/duplicate pairs, source reuse and bad experimental conditions', () => {
  for (const mutate of [
    ({ manifest: m }) => { m.schemaVersion++; }, ({ manifest: m }) => { m.runs.pop(); },
    ({ manifest: m }) => { m.runs[1].mode = 'baseline'; }, ({ manifest: m }) => { m.runs[1].pair = 4; },
    ({ manifest: m }) => { m.runs[1].context.machine = 'other'; },
    ({ manifest: m }) => { m.runs[1].context.ecoGuardVersion = 'other'; },
    ({ manifest: m }) => { m.runs[1].context.brightnessPercent = 101; },
    ({ manifest: m }) => { m.runs[1].context.idleMinutes = 1; },
    ({ manifest: m }) => { m.runs[1].window.warmupSeconds = 1; },
    ({ manifest: m }) => { m.runs[0].actions = ['unexpected baseline action']; },
    ({ manifest: m }) => { m.energyModel = { joulesPerCPUSecond: 0, source: 'test' }; },
    ({ manifest: m }) => { m.energyModel = { joulesPerCPUSecond: 1 }; },
    ({ sources: s }) => { s[1].sha256 = s[0].sha256; },
    ({ sources: s }) => { s[1].report.platform = 'other'; },
    ({ sources: s }) => { s[1].report.configuration.memoryMiB = 255; },
    ({ sources: s }) => { s[1].report.configuration.headless = true; },
    ({ sources: s }) => { s[1].report.startedAt = s[0].report.startedAt; },
    ({ sources: s }) => { [s[2].report.startedAt, s[3].report.startedAt] = [s[3].report.startedAt, s[2].report.startedAt]; }
  ]) {
    const fixture = experiment(); mutate(fixture);
    assert.throws(() => summarizeExperiment(fixture.manifest, fixture.sources), undefined, mutate.toString());
  }
  const fixture = experiment(); fixture.manifest.energyModel = { joulesPerCPUSecond: Number.MAX_VALUE, source: 'overflow test' };
  // Make the CPU difference large enough to overflow the model.
  for (const source of fixture.sources.filter((_, i) => [0, 3, 4].includes(i))) {
    for (const sample of source.report.observations) {
      sample.process.userCPUNanoseconds *= 100; sample.process.cumulativeCPUSeconds *= 100;
    }
  }
  assert.throws(() => summarizeExperiment(fixture.manifest, fixture.sources), /overflow/);
});

test('evaluation enforces real warmup/observation minimums rather than relabeling smoke data', () => {
  const { manifest, sources } = experiment(); manifest.kind = 'evaluation';
  assert.throws(() => summarizeExperiment(manifest, sources), /120 seconds/);
  assert.throws(() => importNativeReport(nativeReport(0), { warmupSeconds: 0, durationSeconds: 13 }, 'smoke'), /window/);
});

test('complete evaluation accepts three alternating pairs with 120-second warmup and 600-second observation', () => {
  const { manifest, sources } = experiment();
  manifest.kind = 'evaluation';
  manifest.runs.forEach(run => { run.window = { warmupSeconds: 120, durationSeconds: 600 }; });
  for (const [index, { report }] of sources.entries()) {
    report.configuration.durationSeconds = 720;
    report.startedAt = new Date(Date.UTC(2026, 11, 11, index)).toISOString();
    for (const sample of report.observations) {
      sample.elapsedSeconds *= 60;
      sample.system.monotonicNanoseconds = sample.process.monotonicNanoseconds = (1000 + sample.elapsedSeconds) * 1e9;
    }
  }
  const summary = summarizeExperiment(manifest, sources).components[0];
  assert.equal(summary.kind, 'evaluation');
  assert.equal(summary.pairCount, 3);
  assert.equal(summary.runs[0].coverage.observedSeconds, 600);
  assert.ok(!summary.limitations.some(value => value.startsWith('Smoke')));
});

test('browser arrays import by index with provenance and reject conflicting metadata or raw metrics', () => {
  const { manifest, sources } = experiment('browser');
  const report = sources.map(source => source.report);
  const shared = { ...sources[0], report };
  manifest.runs.forEach((run, runIndex) => { run.runIndex = runIndex; run.raw = 'runs.json'; });
  const result = summarizeExperiment(manifest, sources.map(() => shared));
  assert.equal(result.components[0].runs[5].source.runIndex, 5);
  for (const mutate of [
    r => { r.pair++; }, r => { r.mode = 'baseline'; }, r => { r.metrics.cpuSeconds = 100; },
    r => { r.samples[0].elapsedSeconds = 3; }, r => { r.browser = 'other'; }
  ]) {
    const fixture = experiment('browser'); mutate(fixture.sources[1].report);
    assert.throws(() => summarizeExperiment(fixture.manifest, fixture.sources));
  }
  manifest.runs[1].runIndex = 100;
  assert.throws(() => summarizeExperiment(manifest, sources.map(() => shared)), /index/);
});
