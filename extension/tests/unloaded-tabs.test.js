import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createUnloadedTabsService } from '../unloaded-tabs.js';
import { browser as workerBrowser } from './helpers/browser.js';
import { popup } from './helpers/popup.js';
import { background } from './helpers/background.js';

const tab = (id, fields = {}) => ({ id, discarded: true, active: false, pinned: false, incognito: false, ...fields });
const displayTab = (id, fields = {}) => ({ id, title: 'Untitled tab', url: '', ...fields });
const blankTab = (id, fields = {}) => tab(id, {
  discarded: false, url: 'about:blank', status: 'complete', audible: false, ...fields
});
const checkboxes = p => p.element('unloaded-tabs').children
  .filter(row => row.children[0]?.children[0]?.type === 'checkbox')
  .map(row => row.children[0].children[0]);
function selectAll(p) {
  p.element('select-all-unloaded').checked = true;
  p.element('select-all-unloaded').listeners.change();
}

function browser(initial) {
  const records = new Map(initial.map(value => [value.id, value]));
  const removed = [];
  const tabs = {
    query: async query => {
      assert.ok(query.discarded === true || Object.keys(query).length === 0);
      return [...records.values()];
    },
    get: async id => {
      if (!records.has(id)) throw new Error('No such tab');
      return records.get(id);
    },
    remove: async id => { removed.push(id); records.delete(id); }
  };
  return { records, removed, tabs, service: createUnloadedTabsService(tabs) };
}

test('listing unloaded tabs across windows excludes active, pinned, private and unknown states', async () => {
  const b = browser([
    tab(1, { windowId: 10 }), tab(2, { windowId: 20 }),
    tab(3, { discarded: false }), tab(4, { active: true }), tab(5, { pinned: true }),
    tab(6, { incognito: true }), tab(7, { discarded: undefined }),
    tab(8, { active: undefined }), tab(9, { pinned: undefined }),
    tab(10, { incognito: undefined }), tab(-1)
  ]);
  assert.deepEqual(await b.service.list(), [displayTab(1), displayTab(2)]);
  assert.deepEqual(b.removed, []);
});

test('bulk picker includes every recognized empty page without an idle wait, including active and pinned tabs', async () => {
  const urls = ['about:blank', 'chrome://newtab', 'chrome://newtab/', 'chrome://new-tab-page', 'chrome://new-tab-page/'];
  const b = browser([
    tab(1),
    ...urls.map((url, i) => blankTab(i + 2, { url, active: i === 0, pinned: i === 1, windowId: i + 1 })),
    blankTab(7, { url: 'https://example.org/', title: 'New Tab' }),
    blankTab(8, { url: 'chrome://settings/' }),
    blankTab(9, { url: 'about:blank#draft' }),
    blankTab(10, { status: 'loading' }),
    blankTab(11, { pendingUrl: 'https://example.org/' }),
    blankTab(12, { incognito: true }),
    blankTab(13, { audible: true }),
    blankTab(14, { audible: undefined }),
    blankTab(15, { discarded: true, status: 'unloaded', pinned: true })
  ]);
  const listed = await b.service.list();
  assert.deepEqual(listed, [displayTab(1), ...urls.map((url, i) =>
    displayTab(i + 2, { title: 'Empty tab', url, blank: true })),
  displayTab(15, { title: 'Empty tab', url: 'about:blank', blank: true })]);
  assert.deepEqual(b.removed, []);
});

test('bulk close handles a mixed selection and binds empty tabs to their displayed URL', async () => {
  const b = browser([tab(1), blankTab(2, { active: true }), blankTab(3, { pinned: true }), blankTab(4)]);
  const selection = await b.service.list();
  const blankTabs = selection.filter(tab => tab.blank).map(({ id, url }) => ({ id, url }));
  b.records.set(5, blankTab(5)); // Never selected, even though it is empty.
  assert.deepEqual(await b.service.close(selection.map(tab => tab.id), blankTabs), { closed: 4, skipped: 0, failed: 0 });
  assert.deepEqual(b.removed, [1, 2, 3, 4]);
  assert.ok(b.records.has(5));
});

test('a selected empty tab cannot close after navigation, pending navigation or changed observable state', async () => {
  for (const change of [
    { url: 'https://example.org/' },
    { url: 'https://example.org/', discarded: true },
    { url: 'chrome://newtab/' },
    { pendingUrl: 'https://example.org/' },
    { status: 'loading' },
    { incognito: true },
    { audible: true }
  ]) {
    const b = browser([blankTab(1)]);
    const [{ id, url }] = await b.service.list();
    Object.assign(b.records.get(1), change);
    assert.deepEqual(await b.service.close([id], [{ id, url }]), { closed: 0, skipped: 1, failed: 0 });
    assert.deepEqual(b.removed, []);
  }
});

test('empty tabs require a valid displayed URL snapshot before closing', async () => {
  const b = browser([blankTab(1)]);
  for (const invalid of [null, {}, [{ id: 2, url: 'about:blank' }], [{ id: 1, url: 'https://example.org/' }],
    [{ id: 1, url: 'about:blank' }, { id: 1, url: 'about:blank' }]]) {
    await assert.rejects(b.service.close([1], invalid), /Invalid empty-tab selection/);
  }
  assert.deepEqual(await b.service.close([1]), { closed: 0, skipped: 1, failed: 0 });
  assert.deepEqual(b.removed, []);
});

test('close rechecks the displayed selection and skips restored, active, pinned or missing tabs', async () => {
  const b = browser([tab(1), tab(2), tab(3), tab(4), tab(5)]);
  const selection = (await b.service.list()).map(tab => tab.id);
  b.records.set(1, tab(1, { discarded: false }));
  b.records.set(2, tab(2, { active: true }));
  b.records.set(3, tab(3, { pinned: true }));
  b.records.delete(4);
  b.records.set(6, tab(6)); // A newly unloaded tab was never shown to the user.
  assert.deepEqual(await b.service.close(selection), { closed: 1, skipped: 4, failed: 0 });
  assert.deepEqual(b.removed, [5]);
  assert.ok(b.records.has(6));
});

test('individual close failures are reported and do not stop the remaining selection', async () => {
  const b = browser([tab(1), tab(2)]);
  const remove = b.tabs.remove;
  b.tabs.remove = async id => {
    if (id === 1) throw new Error('Browser refused');
    await remove(id);
  };
  assert.deepEqual(await b.service.close([1, 2]), { closed: 1, skipped: 0, failed: 1 });
  assert.deepEqual(b.removed, [2]);
});

test('invalid selections cannot close tabs, and duplicate IDs are removed once', async () => {
  const b = browser([tab(1)]);
  for (const selection of [undefined, null, '1', [1, -1], [1, '2'], [1, 1.5]]) {
    await assert.rejects(b.service.close(selection), /Invalid tab selection/);
  }
  assert.deepEqual(b.removed, []);
  assert.deepEqual(await b.service.close([1, 1]), { closed: 1, skipped: 0, failed: 0 });
  assert.deepEqual(b.removed, [1]);
});

test('a mismatched lookup result never closes the requested tab', async () => {
  const b = browser([tab(1)]);
  b.tabs.get = async () => tab(2);
  assert.deepEqual(await b.service.close([1]), { closed: 0, skipped: 1, failed: 0 });
  assert.deepEqual(b.removed, []);
});

test('popup displays unloaded tabs and closes only explicitly selected tabs after a click', async () => {
  let closed = false;
  const p = await popup(async message => {
    if (message.type === 'unloadedTabsStatus') return { ok: true, tabs: closed ? []
      : [displayTab(1, { title: 'Draft', url: 'https://example.org/draft' }), displayTab(2)] };
    assert.equal(message.type, 'closeUnloadedTabs');
    assert.deepEqual(Array.from(message.tabIds), [1, 2]);
    closed = true;
    return { ok: true, closed: 1, skipped: 1, failed: 0 };
  });
  const button = p.element('close-unloaded');
  assert.equal(p.element('unloaded-summary').textContent, 'Unloaded and empty tabs (2)');
  assert.equal(checkboxes(p)[0].attributes['aria-label'], 'Close Draft');
  assert.equal(p.element('unloaded-tabs').children[0].children[0].children[1].children[1].textContent,
    'https://example.org/draft');
  assert.equal(button.textContent, 'Close selected (0)');
  assert.equal(button.disabled, true);
  await button.listeners.click();
  selectAll(p);
  assert.equal(button.textContent, 'Close selected (2)');
  assert.equal(button.disabled, false);
  assert.equal(closed, false);
  await button.listeners.click();
  assert.equal(closed, true);
  assert.equal(button.textContent, 'Close selected (0)');
  assert.equal(button.disabled, true);
  assert.match(p.element('unloaded-feedback').textContent, /Closed 1 tab\. Skipped 1/);
  assert.equal(p.element('idle').value, 30);
});

test('popup lists empty and unloaded tabs together and sends only the selected empty URL snapshots', async () => {
  const b = browser([tab(1), blankTab(2, { active: true }), blankTab(3, { pinned: true }), blankTab(4)]);
  const w = worker(b.tabs);
  const p = await popup(message => w.send(message));
  assert.equal(p.element('unloaded-summary').textContent, 'Unloaded and empty tabs (4)');
  assert.equal(p.element('close-unloaded').disabled, true);
  for (const checkbox of checkboxes(p).slice(0, 3)) {
    checkbox.checked = true;
    checkbox.listeners.change();
  }
  assert.deepEqual(b.removed, []);
  // The selected empty tab navigates and even becomes discarded before the click.
  b.records.set(2, tab(2, { url: 'https://example.org/new-work' }));
  await p.element('close-unloaded').listeners.click();
  assert.deepEqual(p.requests.find(message => message.type === 'closeUnloadedTabs'), {
    type: 'closeUnloadedTabs', tabIds: [1, 2, 3],
    blankTabs: [{ id: 2, url: 'about:blank' }, { id: 3, url: 'about:blank' }]
  });
  assert.deepEqual(b.removed, [1, 3]);
  assert.ok(b.records.has(2));
  assert.ok(b.records.has(4));
  assert.match(p.element('unloaded-feedback').textContent, /Closed 2 tabs\. Skipped 1/);
});

test('refresh clears a selected empty tab when its URL or eligibility kind changes', async () => {
  const empty = displayTab(1, { title: 'Empty tab', url: 'about:blank', blank: true });
  let response = { ok: true, tabs: [empty] };
  const p = await popup(async () => response);
  for (const replacement of [
    displayTab(1, { url: 'https://example.org/new-work' }),
    { ...empty, url: 'chrome://newtab/' }
  ]) {
    const [checkbox] = checkboxes(p);
    checkbox.checked = true;
    checkbox.listeners.change();
    assert.equal(p.element('close-unloaded').textContent, 'Close selected (1)');
    response = { ok: true, tabs: [replacement] };
    p.tabs.onUpdated.emit(1, { url: replacement.url });
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(p.element('close-unloaded').textContent, 'Close selected (0)');
    response = { ok: true, tabs: [empty] };
    p.tabs.onUpdated.emit(1, { url: empty.url });
    await new Promise(resolve => setImmediate(resolve));
  }
});

test('empty-tab picker refreshes after loading, pending-navigation and media changes', async () => {
  const p = await popup(async () => ({ ok: true, tabs: [] }));
  for (const change of [{ status: 'complete' }, { pendingUrl: 'https://example.org/' }, { audible: true }]) {
    const before = p.requests.filter(message => message.type === 'unloadedTabsStatus').length;
    p.tabs.onUpdated.emit(1, change);
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(p.requests.filter(message => message.type === 'unloadedTabsStatus').length, before + 1);
  }
});

test('popup keeps the action disabled when there are no unloaded tabs or discovery fails', async () => {
  for (const response of [{ ok: true, tabs: [] }, { ok: false, error: 'Tab discovery failed' }]) {
    const p = await popup(async () => response);
    assert.equal(p.element('close-unloaded').disabled, true);
    if (response.ok) assert.equal(p.element('unloaded-tabs').children[0].textContent, 'No unloaded or empty tabs.');
    else assert.match(p.element('unloaded-feedback').textContent, /Tab discovery failed/);
    await p.element('close-unloaded').listeners.click();
    assert.equal(p.requests.some(message => message.type === 'closeUnloadedTabs'), false);
    assert.equal(p.element('save').disabled, false);
  }
});

test('popup resolves the older worker ID response and excludes restored tabs and new arrivals', async () => {
  const b = browser([tab(1, { title: 'Previously unloaded', url: 'https://example.org/old' }),
    tab(2, { discarded: false }), tab(3, { pinned: true }), tab(4), tab(5, { active: true })]);
  const p = await popup(async message => {
    if (message.type === 'unloadedTabsStatus') return { ok: true, tabIds: [1, 2, 3, 5, 99] };
    assert.deepEqual(Array.from(message.tabIds), [1]);
    return { ok: true, ...await b.service.close(message.tabIds) };
  }, { tabs: b.tabs });
  assert.equal(p.element('unloaded-feedback').textContent, '');
  assert.equal(p.element('unloaded-summary').textContent, 'Unloaded and empty tabs (1)');
  const [checkbox] = checkboxes(p);
  assert.equal(checkbox.attributes['aria-label'], 'Close Previously unloaded');
  assert.equal(p.element('close-unloaded').disabled, true);
  checkbox.checked = true;
  checkbox.listeners.change();
  await p.element('close-unloaded').listeners.click();
  assert.deepEqual(b.removed, [1]);
  assert.equal(p.element('unloaded-summary').textContent, 'Unloaded and empty tabs (0)');
  assert.ok(b.records.has(4));
});

test('popup recovers after discovery failure and preserves only still-available selections on tab events', async () => {
  let response = { ok: true, unexpected: [] };
  const p = await popup(async () => response);
  assert.match(p.element('unloaded-feedback').textContent, /Reload EcoGuard in chrome:\/\/extensions/);
  response = { ok: true, tabs: [displayTab(1), displayTab(2)] };
  p.tabs.onUpdated.emit(1, { discarded: true });
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(p.element('unloaded-feedback').textContent, '');
  const staleCheckbox = checkboxes(p)[0];
  staleCheckbox.checked = true;
  staleCheckbox.listeners.change();
  assert.equal(p.element('close-unloaded').textContent, 'Close selected (1)');
  response = { ok: true, tabs: [displayTab(2), displayTab(3)] };
  p.tabs.onUpdated.emit(1, { discarded: false });
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(p.element('close-unloaded').textContent, 'Close selected (0)');
  assert.equal(p.element('close-unloaded').disabled, true);
  staleCheckbox.listeners.change();
  assert.equal(p.element('close-unloaded').disabled, true);
  assert.equal(p.element('unloaded-summary').textContent, 'Unloaded and empty tabs (2)');
});

test('real popup and worker discover tabs and close only a chosen subset', async () => {
  const b = browser([tab(1), tab(2)]);
  const w = worker(b.tabs);
  const p = await popup(message => w.send(message));
  assert.equal(p.element('unloaded-summary').textContent, 'Unloaded and empty tabs (2)');
  const checkbox = checkboxes(p)[1];
  checkbox.checked = true;
  checkbox.listeners.change();
  assert.equal(p.element('select-all-unloaded').indeterminate, true);
  await p.element('close-unloaded').listeners.click();
  assert.deepEqual(b.removed, [2]);
  assert.equal(p.element('unloaded-summary').textContent, 'Unloaded and empty tabs (1)');
  assert.equal(p.element('close-unloaded').disabled, true);
  assert.match(p.element('unloaded-feedback').textContent, /Closed 1 tab/);
});

test('popup blocks repeated clicks while closing and reports failures without losing the count', async () => {
  let finish;
  const p = await popup(message => message.type === 'unloadedTabsStatus'
    ? { ok: true, tabs: [displayTab(1)] }
    : new Promise(resolve => { finish = resolve; }));
  const button = p.element('close-unloaded');
  selectAll(p);
  const pending = button.listeners.click();
  assert.equal(button.disabled, true);
  await button.listeners.click();
  assert.equal(p.requests.filter(message => message.type === 'closeUnloadedTabs').length, 1);
  finish({ ok: true, closed: 0, skipped: 0, failed: 1 });
  await pending;
  assert.match(p.element('unloaded-feedback').textContent, /Could not close 1 tab/);
  assert.equal(button.textContent, 'Close selected (1)');
  assert.equal(button.disabled, false);
});

test('popup pause/resume reflects confirmed worker state and reports rejected changes', async () => {
  let fail = false;
  const p = await popup(async message => {
    if (message.type === 'unloadedTabsStatus') return { ok: true, tabs: [] };
    if (fail) return { ok: false, error: 'Pause could not be saved' };
    return { ok: true, paused: message.paused };
  });
  const pause = p.element('pause');
  assert.equal(pause.textContent, 'Pause automatic unloading');
  await pause.listeners.click();
  assert.equal(pause.textContent, 'Resume automatic unloading');
  assert.match(p.element('feedback').textContent, /paused/);
  fail = true;
  await pause.listeners.click();
  assert.equal(pause.textContent, 'Resume automatic unloading');
  assert.match(p.element('feedback').textContent, /Pause could not be saved/);
  fail = false;
  await pause.listeners.click();
  assert.equal(pause.textContent, 'Pause automatic unloading');
  assert.equal(pause.disabled, false);
});

function worker(tabs) {
  const chrome = workerBrowser({ tabs: [], local: {} }).chrome;
  Object.assign(chrome.tabs, tabs);
  return background(chrome);
}

test('worker restricts tab closing to its own popup and routes the explicit selection', async () => {
  const b = browser([tab(1), tab(2)]);
  const w = worker(b.tabs);
  for (const sender of [
    { id: 'other', url: 'chrome-extension://ecoguard/popup.html' },
    { id: 'ecoguard', url: 'https://example.com', tab: { id: 1 } },
    { id: 'ecoguard', url: 'chrome-extension://ecoguard/other.html' }
  ]) {
    assert.equal(await w.send({ type: 'closeUnloadedTabs', tabIds: [1] }, sender), undefined);
  }
  assert.deepEqual(b.removed, []);
  assert.deepEqual(await w.send({ type: 'unloadedTabsStatus' }),
    { ok: true, tabs: [displayTab(1), displayTab(2)] });
  assert.deepEqual(await w.send({ type: 'closeUnloadedTabs', tabIds: [1] }),
    { ok: true, closed: 1, skipped: 0, failed: 0 });
  assert.deepEqual(b.removed, [1]);
  assert.equal((await w.send({ type: 'status' })).settings.idleMinutes, 30);
});

test('worker returns discovery and validation errors to the popup', async () => {
  const b = browser([tab(1)]);
  b.tabs.query = async () => { throw new Error('Tab discovery failed'); };
  const w = worker(b.tabs);
  assert.deepEqual(await w.send({ type: 'unloadedTabsStatus' }), { ok: false, error: 'Tab discovery failed' });
  assert.equal((await w.send({ type: 'closeUnloadedTabs' })).ok, false);
  assert.deepEqual(b.removed, []);
});
