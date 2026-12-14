import { test } from 'node:test';
import assert from 'node:assert/strict';
import { restoreSchedule, lifecycleMetrics, summarizeLifecycles, calibrationFromLifecycles } from '../../scripts/browser/restore-cost-summary.mjs';
import { startFixtures } from '../../scripts/browser/fixtures.mjs';

const sample = (elapsedSeconds, cpuTime, bodyBytes, rssBytes = 100 * 1_048_576) => ({ elapsedSeconds, bodyBytes, rssBytes,
  processes: [{ id: 123, type: 'browser', cpuTime }] });
const config = { tabs: 1, horizonSeconds: 600, warmupSeconds: 30, restoreProbability: 1 };
function runs() {
  return [1, 2, 3].flatMap(pair => ['baseline', 'treatment'].map(mode => ({ schemaVersion: 1, pair, mode,
    kind: 'evaluation', browser: 'fixture', platform: 'fixture', config, schedule: [true],
    idleBoundary: 1, restoreBoundary: 2, restores: [{ index: 0, latencyMs: mode === 'treatment' ? 500 : 10 }],
    samples: mode === 'baseline'
      ? [sample(0, 0, 0), sample(60, 6, 60000), sample(90, 9, 90000), sample(600, 60, 600000)]
      : [sample(0, 0, 0), sample(60, 0, 0, 0), sample(90, 5, 100000), sample(600, 56, 610000)]
  })));
}

test('restore schedules are reproducible across pairs, cover probabilities and reject invalid inputs', () => {
  assert.deepEqual(restoreSchedule(0, 4, 1), [false, false, false, false]);
  assert.deepEqual(restoreSchedule(1, 4, 1), [true, true, true, true]);
  assert.deepEqual(restoreSchedule(0.5, 4, 999), restoreSchedule(0.5, 4, 999));
  assert.throws(() => restoreSchedule(1.1, 4, 1));
});

test('lifecycle totals include restore penalties and memory occupancy stays in MiB-minutes', () => {
  const result = summarizeLifecycles(runs());
  assert.equal(result.medianCPUSecondsAvoided, 4);
  assert.equal(result.medianBodyBytesAvoided, -10000);
  assert.equal(result.medianRSSMiBMinutesReduced, 75);
  assert.ok(Math.abs(result.pairs[0].idleCPUPerTabSecond - 0.1) < 1e-9);
  assert.equal(result.pairs[0].restoreCPUExtraPerTab, 2);
  const missingRSS = [sample(0, 0, 0), sample(60, 6, 1, null)];
  assert.equal(lifecycleMetrics(missingRSS).rssMiBMinutes, null);
  assert.throws(() => lifecycleMetrics([sample(1, 0, 1), sample(0, 1, 2)]));
  assert.throws(() => lifecycleMetrics([sample(0, 1, 0), sample(1, 0, 2)]));
  const gap = [sample(0, 1, 0), { ...sample(1, 2, 1), processes: [{ id: 124, type: 'browser', cpuTime: 0 }] }, sample(2, 2, 2)];
  assert.throws(() => lifecycleMetrics(gap), /sampling gap/);
});

test('calibration requires full evaluations, all restores, measured overhead and paired schedules', () => {
  const result = summarizeLifecycles(runs());
  const calibration = calibrationFromLifecycles(result, { hostname: '127.0.0.1', overheadCPUSeconds: 0.2,
    measuredAt: 100, source: 'Synthetic fixture test' });
  assert.equal(calibration.profiles[0].restoreCPUSeconds, 2);
  assert.equal(calibration.profiles[0].overheadCPUSeconds, 0.2);
  assert.equal(calibration.profiles[0].restoreLatencyMs, 500);
  assert.throws(() => calibrationFromLifecycles({ ...result, kind: 'smoke' }, { overheadCPUSeconds: 0 }));
  assert.throws(() => calibrationFromLifecycles(result, {}));
  const incompatible = runs(); incompatible[1].schedule = [false]; incompatible[1].restores = [];
  assert.throws(() => summarizeLifecycles(incompatible));
  const incomplete = runs(); incomplete[1].restores = [];
  assert.throws(() => summarizeLifecycles(incomplete));
  const states = runs(); states[0].finalStates = [true];
  assert.throws(() => summarizeLifecycles(states));
});

test('lifecycle fixtures expose distinct static/polling/heavy loads and explicit cache behavior', async () => {
  const fixtures = await startFixtures();
  try {
    const heavy = await (await fetch(`${fixtures.origin}/lifecycle?workload=heavy&cache=warm`)).text();
    assert.match(heavy, /performance.now\(\)\+100/); assert.match(heavy, /lifecycleReady/);
    assert.doesNotMatch(heavy, /setInterval/);
    const polling = await (await fetch(`${fixtures.origin}/lifecycle?workload=polling`)).text();
    assert.match(polling, /setInterval/);
    const warm = await fetch(`${fixtures.origin}/restore-payload?workload=heavy&cache=warm`);
    assert.match(warm.headers.get('cache-control'), /max-age/);
    assert.equal((await warm.arrayBuffer()).byteLength, 512 * 1024);
    const cold = await fetch(`${fixtures.origin}/restore-payload?cache=cold`);
    assert.equal(cold.headers.get('cache-control'), 'no-store');
    await cold.arrayBuffer();
  } finally { await fixtures.close(); }
});
