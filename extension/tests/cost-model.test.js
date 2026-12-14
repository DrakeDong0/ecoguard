import { test } from 'node:test';
import assert from 'node:assert/strict';
import { COST_HORIZON_MS as H, evaluateCostBenefit, importCostCalibration, normalizeCostEpisodes } from '../cost-model.js';
import { browser, tab } from './helpers/browser.js';
import { background } from './helpers/background.js';
import { popup } from './helpers/popup.js';

const now = 10 * H;
const profile = overrides => ({ hostname: 'example.org', idleCPUPerSecond: 0.01, restoreCPUSeconds: 4,
  idleBytesPerSecond: 1000, restoreBytes: 10000, restoreLatencyMs: 100, overheadCPUSeconds: 0.1,
  measuredAt: now, pairCount: 3, source: 'Synthetic test fixture', ...overrides });
const episodes = (outcome = 'horizon', durationMs = H) => Array.from({ length: 5 }, (_, i) => ({
  id: `episode-${i}`, hostname: 'example.org', idleMinutes: 6, startedAt: now - 2 * H,
  outcome, durationMs, restoreLatencyMs: outcome === 'restored' ? 100 : null
}));
const config = (overrides = {}) => ({ idleMinutes: 5, costAware: true, costProfiles: [profile()], costEpisodes: episodes(), ...overrides });
const evaluate = settings => evaluateCostBenefit({ hostname: 'example.org', settings, now });

test('break-even includes probability, unloaded duration, overhead and separate network costs', () => {
  const result = evaluate(config());
  assert.equal(result.allow, true); assert.equal(result.estimated, true);
  assert.equal(result.restoreProbability, 1 / 7); assert.equal(result.expectedUnloadedSeconds, 1800);
  assert.equal(result.netCPUSeconds, 18 - 4 / 7 - 0.1);
  assert.equal(result.netBytes, 1800000 - 10000 / 7);
  assert.equal(evaluate(config({ costProfiles: [profile({ idleCPUPerSecond: 0 })] })).reason, 'restore-cost-exceeds-benefit');
  assert.equal(evaluate(config({ costProfiles: [profile({ idleBytesPerSecond: 0 })] })).reason, 'restore-network-cost');
  assert.equal(evaluate(config({ costProfiles: [profile({ restoreLatencyMs: 3001 })] })).reason, 'restore-too-slow');
  assert.equal(evaluate(config({ costEpisodes: episodes('restored', 1000) })).allow, false);
});

test('mature cohorts, exact hosts, idle buckets, expiry and sparse evidence use usual idle rules', () => {
  for (const settings of [config({ costAware: false }), config({ costProfiles: [] }),
    config({ costProfiles: [profile({ measuredAt: now + 1 })] }),
    config({ costProfiles: [profile({ measuredAt: now - 31 * 86400_000 })] }),
    config({ costEpisodes: episodes().slice(0, 4) }),
    config({ costEpisodes: episodes().map(item => ({ ...item, startedAt: now - H + 1 })) }),
    config({ costEpisodes: episodes().map(item => ({ ...item, hostname: 'sub.example.org' })) }),
    config({ costEpisodes: episodes().map(item => ({ ...item, idleMinutes: 60 })) })]) {
    const result = evaluate(settings); assert.equal(result.estimated, false); assert.equal(result.allow, true);
  }
  assert.equal(evaluate(config({ costProfiles: [profile({ measuredAt: 0 })] })).estimated, true);
});

test('calibration validation rejects fabricated units/invalid values and bounds outcomes', () => {
  const calibration = { schemaVersion: 1, kind: 'ecoguard-cost-calibration', horizonMs: H, profiles: [profile()] };
  assert.equal(importCostCalibration(calibration).length, 1);
  for (const invalid of [{ ...calibration, horizonMs: 60 }, { ...calibration, profiles: [profile(), profile()] },
    ...['restoreBytes', 'restoreCPUSeconds', 'idleCPUPerSecond'].map(key => ({ ...calibration, profiles: [profile({ [key]: -1 })] })),
    { ...calibration, profiles: [profile({ pairCount: 2 })] }, { ...calibration, profiles: [profile({ source: '' })] }]) {
    assert.throws(() => importCostCalibration(invalid));
  }
  assert.equal(normalizeCostEpisodes([...episodes(), ...episodes()]).length, 5);
  assert.equal(normalizeCostEpisodes(episodes('horizon', 1)).length, 0);
  assert.equal(normalizeCostEpisodes(Array.from({ length: 600 }, (_, i) => ({ ...episodes()[0], id: `x-${i}` }))).length, 500);
});

async function unloaded() {
  const b = browser({ tabs: [tab(1), tab(2, { active: true })] });
  await b.worker.start(); b.clock.at = 6 * 60_000; await b.worker.scan();
  assert.deepEqual(b.discarded, [1]); return b;
}

test('worker records restore and completion latency once, including service worker recreation', async () => {
  const previous = await unloaded(); previous.clock.at += 1000;
  const b = browser({ tabs: [...previous.records.values()], clock: previous.clock,
    local: previous.local, session: previous.session });
  const worker = b.worker; await worker.start();
  Object.assign(b.records.get(1), { discarded: false, active: true, status: 'loading' });
  b.chrome.tabs.onUpdated.emit(1, { discarded: false, status: 'loading' }); await worker.settled();
  b.clock.at += 250;
  b.records.get(1).status = 'complete'; b.chrome.tabs.onUpdated.emit(1, { status: 'complete' });
  await worker.settled();
  assert.equal(b.local.settings.costEpisodes.length, 1);
  assert.equal(b.local.settings.costEpisodes[0].outcome, 'restored');
  assert.equal(b.local.settings.costEpisodes[0].durationMs, 1000);
  assert.equal(b.local.settings.costEpisodes[0].restoreLatencyMs, 250);
});

test('closed tabs finish episodes; window closure, gaps and navigation remain unknown', async () => {
  const closed = await unloaded(); closed.clock.at += 1000;
  await closed.chrome.tabs.remove(1); await closed.worker.settled();
  assert.equal(closed.local.settings.costEpisodes[0].outcome, 'closed');
  for (const kind of ['window', 'gap', 'navigation']) {
    const b = await unloaded(); b.clock.at += kind === 'gap' ? 151000 : 1000;
    if (kind === 'window') b.chrome.tabs.onRemoved.emit(1, { isWindowClosing: true });
    else if (kind === 'gap') await b.worker.scan();
    else { b.records.get(1).url = 'https://else.example'; b.chrome.tabs.onUpdated.emit(1, { url: 'https://else.example' }); }
    await b.worker.settled(); assert.equal(b.local.settings?.costEpisodes?.length ?? 0, 0, kind);
  }
});

test('horizon completion counts only observed cohorts and export/reset include bounded cost data', async () => {
  const b = await unloaded();
  for (let i = 0; i < 30; i++) { b.clock.at += 60_000; await b.worker.scan(); }
  assert.equal(b.local.settings.costEpisodes[0].outcome, 'horizon');
  assert.equal(b.local.settings.costEpisodes[0].durationMs, H);
  await b.worker.exportHistory();
  const payload = JSON.parse(decodeURIComponent(b.downloads.at(-1).url.split(',')[1]));
  assert.equal(payload.costModel.episodes.length, 1);
  await b.worker.resetLearning(true);
  assert.deepEqual(b.local.settings.costEpisodes, []); assert.deepEqual(b.local.settings.costProfiles, []);
});

test('calibrated gate blocks actual discards in both modes and does not override safety', async () => {
  for (const aggressive of [false, true]) {
    const settings = config({ aggressive, costProfiles: [profile({ idleCPUPerSecond: 0 })] });
    const b = browser({ local: { settings }, clock: { at: now } });
    await b.worker.start(); b.clock.at += 6 * 60_000;
    assert.equal((await b.worker.scan()).discarded, 0);
    assert.equal((await b.worker.diagnosticsStatus()).tabs[0].reason, 'restore-cost-exceeds-benefit');
    await b.worker.saveSettings(5, aggressive, false);
    assert.equal((await b.worker.scan()).discarded, 1);
  }
});

test('popup imports measured profiles and exports; invalid imports preserve previous settings', async () => {
  const b = browser({ clock: { at: now } }); const app = background(b.chrome, () => b.clock.at);
  const ui = await popup(message => app.send(message), { status: () => app.send({ type: 'status' }),
    managementStatus: () => app.send({ type: 'managementStatus' }) });
  const input = ui.element('cost-calibration');
  input.files = [{ size: 100, text: async () => JSON.stringify({ schemaVersion: 1,
    kind: 'ecoguard-cost-calibration', horizonMs: H, profiles: [profile()] }) }];
  await input.listeners.change();
  assert.equal(b.local.settings.costProfiles.length, 1);
  assert.match(ui.element('cost-feedback').textContent, /imported/);
  const before = structuredClone(b.local.settings);
  const failed = await app.send({ type: 'importCostProfiles', calibration: { profiles: [] } });
  assert.equal(failed.ok, false); assert.deepEqual(b.local.settings, before);
});
