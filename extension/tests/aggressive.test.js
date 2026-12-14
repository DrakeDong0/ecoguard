import { test } from 'node:test';
import assert from 'node:assert/strict';
import { browser, tab } from './helpers/browser.js';
import { popup } from './helpers/popup.js';
import { background } from './helpers/background.js';
import { createSettingsService, normalizeSettings } from '../settings.js';
import { evaluateEligibility, applyRestoreFeedback } from '../policy.js';

const learned = [{ hostname:'example.org', idleMinutes:60, updatedAt:0 }];
const config = { idleMinutes:1, aggressive:true, protectedHosts:[], learnedHostDelays:learned };
const now = 120_000;
const target = tab(1);
const activity = { lastActiveAt:0, lastInteractionAt:0, recentActivations:[0, 1, 2] };
const safety = { inspected:true, tabId:1, url:target.url, checkedAt:now, lastInteractionAt:now-30_000,
  edited:false, playingMedia:false, capturing:false, sharing:false };
const decide = changes => evaluateEligibility({ tab:target, activity, safety, now,
  settings:config, downloadsInProgress:false, ...changes });

test('aggressive mode persists with a one-minute timeout and rejects invalid mode or standard one-minute settings', async () => {
  const b = browser({ local:{ settings:{ idleMinutes:2, learnedHostDelays:learned } } });
  const service = createSettingsService(b.chrome.storage.local);
  await service.save(1, true);
  assert.equal((await createSettingsService(b.chrome.storage.local).read()).aggressive, true);
  assert.equal((await service.read()).idleMinutes, 1);
  await assert.rejects(service.save(1, false), /whole number/);
  await assert.rejects(service.save(1, 'true'), /Invalid unloading mode/);
  await assert.rejects(service.save(0, true), /whole number/);
  await service.save(2, false);
  assert.deepEqual((await service.read()).learnedHostDelays, learned);
  assert.equal(normalizeSettings({ aggressive:'true', idleMinutes:1 }).aggressive, false);
});

test('aggressive decisions ignore learned delays and frequency but enforce 30-second interaction grace', () => {
  assert.equal(decide().eligible, true);
  assert.equal(decide({ safety:{ ...safety, lastInteractionAt:now-29_999 } }).reason, 'recent-interaction');
  assert.equal(decide({ activity:{ ...activity, lastInteractionAt:now-29_999 } }).reason, 'recent-interaction');
  assert.equal(decide({ activity:{ ...activity, lastActiveAt:now-59_999 } }).reason, 'recently-active');
  assert.equal(decide({ settings:{ ...config, aggressive:false, idleMinutes:2 } }).reason, 'recently-active');
});

test('aggressive unloading retains page safety, browser protection, explicit exceptions and downloads vetoes', () => {
  for (const [field, reason] of [['active','active-tab'], ['pinned','pinned-tab'], ['audible','audible-tab'],
    ['incognito','private-tab'], ['discarded','already-discarded']]) {
    assert.equal(decide({ tab:{ ...target, [field]:true } }).reason, reason);
  }
  assert.equal(decide({ tab:{ ...target, autoDiscardable:false } }).reason, 'browser-protected');
  assert.equal(decide({ paused:true }).reason, 'manager-paused');
  assert.equal(decide({ activity:{ ...activity, protected:true } }).reason, 'protected-tab');
  assert.equal(decide({ settings:{ ...config, protectedHosts:['example.org'] } }).reason, 'protected-site');
  assert.equal(decide({ downloadsInProgress:true }).reason, 'download-in-progress');
  assert.equal(decide({ safety:{ inspected:false } }).reason, 'inspection-failed');
  assert.equal(decide({ activity:{ ...activity, recentActivations:undefined } }).reason, 'unknown-reuse');
  for (const [field, reason] of [['edited','edited-page'], ['playingMedia','playing-media'],
    ['capturing','capturing'], ['sharing','sharing']]) {
    assert.equal(decide({ safety:{ ...safety, [field]:true } }).reason, reason);
  }
  assert.equal(decide({ safety:{ ...safety, url:'https://other.example/' } }).reason, 'mismatched-safety');
  assert.equal(decide({ safety:{ ...safety, checkedAt:now-5_001 } }).reason, 'stale-safety');
});

test('aggressive scans unload at one minute, cap attempts at ten, and keep blank tabs manual', async () => {
  const b = browser({ tabs:[...Array.from({ length:12 }, (_, i)=>tab(i+1)), tab(13,{url:'about:blank'})], local:{ settings:config } });
  await b.worker.start();
  b.clock.at = 59_999;
  await b.worker.scan();
  assert.deepEqual(b.discarded, []);
  b.clock.at = 60_000;
  const diagnostics = await b.worker.diagnosticsStatus();
  assert.equal(diagnostics.maxUnloadsPerScan, 10);
  assert.equal(diagnostics.tabs[0].effectiveIdleMinutes, 1);
  assert.equal(diagnostics.tabs[0].reason, 'eligible');
  assert.deepEqual(await b.worker.scan(), { discarded:10, attempted:10, reason:'complete' });
  assert.deepEqual(b.discarded, [1,2,3,4,5,6,7,8,9,10]);
  assert.deepEqual(b.removed, []);
});

test('rapid restores in aggressive mode preserve learned rules for standard mode without adding delays', () => {
  const result = applyRestoreFeedback({ settings:config, now,
    discard:{ confirmed:true, tabId:1, hostname:'example.org', discardedAt:now-1 },
    tab:{ ...target, active:true } });
  assert.equal(result.adjusted, false);
  assert.deepEqual(result.settings.learnedHostDelays, learned);
});

test('popup mode selection sets a one-minute timeout, saves the mode and restores standard minimum', async () => {
  const p = await popup(async () => ({ ok:true, tabs:[] }));
  const toggle = p.element('aggressive');
  toggle.checked = true;
  toggle.listeners.change();
  assert.equal(p.element('idle').value, 1);
  assert.equal(p.element('idle').min, '1');
  await p.element('settings').listeners.submit({ preventDefault(){} });
  assert.deepEqual(p.requests.at(-1), { type:'saveSettings', idleMinutes:1, aggressive:true, costAware:true });
  toggle.checked = false;
  toggle.listeners.change();
  assert.equal(p.element('idle').value, 2);
  assert.equal(p.element('idle').min, '2');
});

test('popup message routing saves aggressive mode and standard mode resumes its original learning rules', async () => {
  const b = browser({ local:{ settings:{ idleMinutes:2, learnedHostDelays:learned } } });
  const bg = background(b.chrome, ()=>b.clock.at);
  const result = await bg.send({type:'saveSettings', idleMinutes:1, aggressive:true});
  assert.equal(result.ok, true);
  assert.equal(result.settings.aggressive, true);
  b.clock.at = 120_000;
  assert.equal((await bg.send({type:'diagnosticsStatus'})).tabs[0].effectiveIdleMinutes, 1);
  await bg.send({type:'saveSettings', idleMinutes:2, aggressive:false});
  assert.equal((await bg.send({type:'diagnosticsStatus'})).tabs[0].effectiveIdleMinutes, 60);
});
