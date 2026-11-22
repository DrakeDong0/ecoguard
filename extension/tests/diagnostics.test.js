import { test } from 'node:test';
import assert from 'node:assert/strict';
import { browser, tab } from './helpers/browser.js';
import { background } from './helpers/background.js';
import { popup } from './helpers/popup.js';

test('diagnostics explains actual eligibility without unloading or resetting idle observations', async () => {
  const b = browser({ tabs: [tab(1), tab(2, { active: true }), tab(3, { pinned: true }),
    tab(4, { incognito: true })], local: { settings: { idleMinutes: 2 } } });
  await b.worker.start();
  b.clock.at = 7 * 60_000;
  const before = structuredClone(b.session);
  let status = await b.worker.diagnosticsStatus();
  assert.deepEqual(status.tabs.map(t => t.reason), ['eligible', 'active-tab', 'pinned-tab']);
  assert.equal(status.tabs[0].idleSeconds, 420);
  assert.equal(status.tabs[0].effectiveIdleMinutes, 2);
  assert.equal(status.lastScanAt, null);
  b.safety.inspect = async () => ({ inspected: false, reason: 'inspection-failed' });
  status = await b.worker.diagnosticsStatus();
  assert.equal(status.tabs[0].reason, 'inspection-failed');
  assert.equal(status.tabs[0].probeReason, 'inspection-failed');
  b.chrome.downloads.search = async () => [{ state: 'in_progress' }];
  assert.equal((await b.worker.diagnosticsStatus()).tabs[0].reason, 'download-in-progress');
  assert.deepEqual(b.session, before);
  assert.deepEqual(b.discarded, []);
});

test('diagnostics reports learned timeouts, reuse protection and paused state', async () => {
  const b = browser({ local: { settings: { idleMinutes: 2, learnedHostDelays: [
    { hostname: 'example.org', idleMinutes: 8, updatedAt: 0 }
  ] } } });
  await b.worker.start();
  b.clock.at = 7 * 60_000;
  const status = await b.worker.diagnosticsStatus();
  assert.equal(status.tabs[0].reason, 'recently-active');
  assert.equal(status.tabs[0].effectiveIdleMinutes, 8);
  await b.worker.setPaused(true);
  assert.equal((await b.worker.diagnosticsStatus()).tabs[0].reason, 'manager-paused');
  await b.worker.setPaused(false);
  b.clock.at = 9 * 60_000;
  for (let i = 0; i < 3; i++) b.chrome.tabs.onActivated.emit({ tabId: 1 });
  await b.worker.settled();
  b.clock.at += 9 * 60_000;
  assert.equal((await b.worker.diagnosticsStatus()).tabs[0].reason, 'frequent-use');
});

test('diagnostic messages are limited to the actual popup and explain scan failures visibly', async () => {
  const b = browser();
  const bg = background(b.chrome, () => b.clock.at);
  assert.equal(await bg.send({ type: 'diagnosticsStatus' },
    { id: 'ecoguard', url: 'https://example.org', tab: { id: 1 } }), undefined);
  assert.equal((await bg.send({ type: 'diagnosticsStatus' })).ok, true);
  const p = await popup(async message => {
    if (message.type !== 'diagnosticsStatus') return { ok: true, tabs: [] };
    return { ok: true, lastScanAt: null, downloadsInProgress: true,
      lastError: 'Storage unavailable', tabs: [{ title: 'Read-only allocation',
        reason: 'download-in-progress', idleSeconds: 420, effectiveIdleMinutes: 2 }] };
  });
  await p.element('check-unloading').listeners.click();
  assert.match(p.element('unloading-status').textContent, /No scan has run/);
  assert.match(p.element('unloading-status').textContent, /Storage unavailable/);
  const [title, reason, timing] = p.element('unloading-reasons').children[0].children;
  assert.equal(title.textContent, 'Read-only allocation');
  assert.match(reason.textContent, /download/);
  assert.match(timing.textContent, /7m 0s idle.*2 min/);
  assert.equal(p.element('check-unloading').disabled, false);
  assert.equal(p.requests.some(m => m.type === 'closeUnloadedTabs'), false);
});
