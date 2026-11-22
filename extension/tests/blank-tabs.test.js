import { test } from 'node:test';
import assert from 'node:assert/strict';
import { isBlankTabUrl } from '../hostname.js';
import { browser, tab } from './helpers/browser.js';
import { popup } from './helpers/popup.js';
import { background } from './helpers/background.js';

const blank = (id, fields = {}) => tab(id, { url: 'about:blank', title: 'New Tab', ...fields });

test('blank recognition uses exact URLs and never page titles or arbitrary browser pages', () => {
  for (const url of ['about:blank', 'chrome://newtab/', 'chrome://new-tab-page/']) assert.equal(isBlankTabUrl(url), true);
  for (const url of ['https://example.org/blank', 'chrome://settings/', 'chrome://newtab/?q=draft',
    'about:blank#draft', 'data:text/html,', undefined]) assert.equal(isBlankTabUrl(url), false);
});

test('blank tabs are flagged at the idle boundary without probing, changing observations or automatic closing', async () => {
  const b = browser({ tabs: [blank(1), blank(2, { active:true }), blank(3, { pinned:true }),
    blank(4, { incognito:true }), tab(5, { url:'chrome://settings/' }), tab(6, { title:'New Tab' })],
    local: { settings:{ idleMinutes:2 } } });
  await b.worker.start();
  let blankProbes = 0;
  b.safety.inspect = async target => { if (isBlankTabUrl(target.url)) blankProbes++; return b.safe(target); };
  b.clock.at = 119_999;
  assert.equal((await b.worker.diagnosticsStatus()).tabs[0].canClose, false);
  b.clock.at = 120_000;
  const before = structuredClone(b.session);
  const rows = (await b.worker.diagnosticsStatus()).tabs;
  assert.deepEqual(rows.slice(0,3).map(row => row.reason), ['idle-blank-tab','active-tab','pinned-tab']);
  assert.equal(rows[0].canClose, true);
  assert.equal(rows[0].idleSeconds, 120);
  assert.equal(rows[3].blank, undefined);
  assert.equal(rows.length, 4);
  assert.deepEqual(b.session, before);
  await b.worker.scan();
  assert.deepEqual(b.removed, []);
  assert.equal(b.discarded.includes(1), false);
  assert.equal(blankProbes, 0);
  await b.worker.setPaused(true);
  assert.deepEqual(await b.worker.closeBlankTab(1, 'about:blank'), { closed:1 });
  assert.deepEqual(b.removed, [1]);
});

test('manual blank closing rechecks navigation, activity, protection and idle time', async () => {
  for (const change of [{ active:true }, { pinned:true }, { incognito:true }, { audible:true },
    { status:'loading' }, { pendingUrl:'https://example.org/' }, { url:'https://example.org/' },
    { url:'chrome://newtab/' }]) {
    const b = browser({ tabs:[blank(1)], local:{ settings:{ idleMinutes:2 } } });
    await b.worker.start(); b.clock.at = 120_000;
    Object.assign(b.records.get(1), change);
    await assert.rejects(b.worker.closeBlankTab(1, 'about:blank'), /changed|no longer idle/);
    assert.deepEqual(b.removed, []);
  }
  const b = browser({ tabs:[blank(1)], local:{ settings:{ idleMinutes:2 } } });
  await b.worker.start();
  await assert.rejects(b.worker.closeBlankTab(1, 'about:blank'), /no longer idle/);
  b.clock.at = 120_000;
  b.session.browserSession.tabs[1].protected = true;
  // Recreate the worker to read the durable protected record.
  const { createBrowserWorker } = await import('../worker.js');
  const worker = createBrowserWorker({ chrome:b.chrome, now:()=>b.clock.at, probe:b.safety });
  await worker.start();
  await assert.rejects(worker.closeBlankTab(1, 'about:blank'), /no longer idle/);
  assert.deepEqual(b.removed, []);
});

test('blank close messages require the actual popup and cannot close a web page', async () => {
  const b = browser({ tabs:[blank(1)] });
  const bg = background(b.chrome, ()=>b.clock.at);
  const message = { type:'closeBlankTab', tabId:1, expectedUrl:'about:blank' };
  assert.equal(await bg.send(message, { id:'ecoguard', url:'https://example.org', tab:{ id:1 } }), undefined);
  const reply = await bg.send({ ...message, expectedUrl:'https://example.org' });
  assert.equal(reply.ok, false);
  assert.match(reply.error, /Invalid empty-tab selection/);
  assert.deepEqual(b.removed, []);
});

test('a tab event during the final lookup cancels a stale manual close', async () => {
  const b = browser({ tabs:[blank(1)], local:{ settings:{ idleMinutes:2 } } });
  await b.worker.start(); b.clock.at = 120_000;
  const get = b.chrome.tabs.get;
  let changed = false;
  b.chrome.tabs.get = async id => {
    const snapshot = await get(id);
    if (!changed) {
      changed = true;
      b.records.get(id).active = true;
      b.chrome.tabs.onActivated.emit({ tabId:id, windowId:1 });
    }
    return snapshot;
  };
  await assert.rejects(b.worker.closeBlankTab(1, 'about:blank'), /changed/);
  await b.worker.settled();
  assert.deepEqual(b.removed, []);
});

test('popup offers explicit manual closing for flagged idle blank tabs', async () => {
  const p = await popup(async message => message.type === 'diagnosticsStatus'
    ? { ok:true, tabs:[{ id:1, url:'about:blank', title:'New Tab', blank:true, canClose:true,
      reason:'idle-blank-tab', idleSeconds:120, effectiveIdleMinutes:2 }] }
    : { ok:true, tabs:[], closed:1 });
  await p.element('check-unloading').listeners.click();
  const row = p.element('unloading-reasons').children[0];
  assert.equal(row.children[0].textContent, 'Empty tab');
  const close = row.children.find(child => child.className === 'close-blank-tab');
  assert.equal(p.requests.some(message => message.type === 'closeBlankTab'), false);
  await close.listeners.click();
  assert.equal(close.textContent, 'Closed');
  assert.equal(close.disabled, true);
  assert.deepEqual(p.requests.at(-1), { type:'closeBlankTab', tabId:1, expectedUrl:'about:blank' });
});
