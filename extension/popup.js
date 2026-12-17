import { createUnloadedTabsService } from './unloaded-tabs.js';

const form = document.getElementById('settings');
const idle = document.getElementById('idle');
const aggressive = document.getElementById('aggressive');
const costAware = document.getElementById('cost-aware');
const costCalibration = document.getElementById('cost-calibration');

function updateIdleRange() {
  idle.min = aggressive.checked ? '1' : '2';
  document.getElementById('idle-range').textContent = `${idle.min}–1440 minutes.`;
}
aggressive.addEventListener('change', () => {
  if (aggressive.checked) idle.value = 1;
  else if (Number(idle.value) < 2) idle.value = 2;
  updateIdleRange();
});
const save = document.getElementById('save');
const feedback = document.getElementById('feedback');
const pause = document.getElementById('pause');
let paused = false;
const closeUnloaded = document.getElementById('close-unloaded');
const unloadedFeedback = document.getElementById('unloaded-feedback');
const unloadedSummary = document.getElementById('unloaded-summary');
const unloadedList = document.getElementById('unloaded-tabs');
const selectAllUnloaded = document.getElementById('select-all-unloaded');
let unloadedTabs = [];
let selectedUnloadedIds = new Set();
let unloadedChecks = new Map();
let unloadedLoading = true;
let unloadedClosing = false;
let unloadedRefreshPromise;
let unloadedRefreshAgain = false;
const protectTab = document.getElementById('protect-tab');
const protectSite = document.getElementById('protect-site');
const protectedSites = document.getElementById('protected-sites');
const protectionFeedback = document.getElementById('protection-feedback');
const restoreLast = document.getElementById('restore-last');
const restoreFeedback = document.getElementById('restore-feedback');
let management;
let managementBusy = true;
let siteRemoveButtons = [];
const resetEdits = document.getElementById('reset-edits');
const exportHistory = document.getElementById('export-history');
const clearHistory = document.getElementById('clear-history');
const resetLearning = document.getElementById('reset-learning');
const resetLocal = document.getElementById('reset-local');
const dataFeedback = document.getElementById('data-feedback');
const confirmation = document.getElementById('confirmation');
let statusReady = false;
let dataBusy = false;
let writesInFlight = 0;
let pendingConfirmation = null;
const readRequests = new Set(['status', 'managementStatus', 'unloadedTabsStatus', 'diagnosticsStatus']);

const checkUnloading = document.getElementById('check-unloading');
checkUnloading.disabled = false;
checkUnloading.addEventListener('click', async () => {
  if (checkUnloading.disabled) return;
  checkUnloading.disabled = true;
  const output = document.getElementById('unloading-status');
  const list = document.getElementById('unloading-reasons');
  list.replaceChildren();
  output.textContent = 'Checking tab safety and idle time…';
  const reasons = {
    'active-tab': 'Active in its window', 'pinned-tab': 'Pinned',
    'audible-tab': 'Playing sound', 'already-discarded': 'Already unloaded',
    'browser-protected': 'Chrome prevents automatic unloading',
    'protected-tab': 'Tab protection enabled', 'protected-site': 'Site protection enabled',
    'recently-active': 'Waiting for idle timeout', 'recent-interaction': 'Recent page interaction',
    'frequent-use': 'Visited at least 3 times within 30 minutes',
    'restore-cost-exceeds-benefit': 'Expected CPU restore cost outweighs the benefit',
    'restore-network-cost': 'Expected reload traffic exceeds background traffic avoided',
    'restore-too-slow': 'Restoration exceeds the 3-second latency budget',
    'inspection-failed': 'Page safety check unavailable — refresh this page',
    'download-in-progress': 'A download is still in progress',
    'unknown-downloads': 'Cannot read download status', 'edited-page': 'Page marked edited',
    'playing-media': 'Media is playing',
    capturing: 'Media capture detected', sharing: 'Media sharing detected',
    'manager-paused': 'Automatic unloading is paused',
    'idle-blank-tab': 'Idle empty tab — flagged for cleanup',
    'loading-or-unknown': 'Still loading or navigating',
    'unknown-activity': 'Waiting for a fresh idle observation',
    eligible: 'Eligible now; waiting for the next scan'
  };
  try {
    const result = await request({ type: 'diagnosticsStatus' });
    output.textContent = result.lastScanAt
      ? `Last scan: ${new Date(result.lastScanAt).toLocaleTimeString()}.`
      : 'No scan has run in this browser session yet.';
    output.textContent += ` Up to ${result.maxUnloadsPerScan ?? 2} unloads per scan.`;
    if (result.lastError) output.textContent += ` Worker error: ${result.lastError}`;
    if (result.downloadsInProgress === true) output.textContent += ' An active download blocks all automatic unloading.';
    for (const tab of result.tabs) {
      const row = document.createElement('li');
      if (tab.blank) row.className = 'blank-tab';
      const idleTime = tab.idleSeconds === null ? 'unknown idle time' : `${Math.floor(tab.idleSeconds / 60)}m ${tab.idleSeconds % 60}s idle`;
      const title = document.createElement('strong');
      title.className = 'diagnostic-title';
      const tabTitle = tab.title?.trim();
      title.textContent = (/^https?:\/\//i.test(tabTitle) ? tab.hostname : tabTitle)
        || tab.hostname || (tab.blank ? 'Empty tab' : 'Untitled tab');
      if (tab.blank) {
        const badge = document.createElement('span');
        badge.className = 'blank-tab-badge';
        badge.textContent = 'Empty tab';
        row.append(badge);
      }
      const reason = document.createElement('p');
      reason.className = 'diagnostic-reason';
      reason.textContent = reasons[tab.reason] ?? tab.reason;
      const timing = document.createElement('p');
      timing.className = 'diagnostic-timing';
      timing.textContent = `${idleTime} · effective timeout ${tab.effectiveIdleMinutes} min`;
      row.append(title, reason, timing);
      if (tab.probeReason) {
        const safety = document.createElement('p');
        safety.className = 'diagnostic-safety';
        safety.textContent = `Safety: ${reasons[tab.probeReason] ?? tab.probeReason}.`;
        row.append(safety);
      }
      if (tab.cost) {
        const estimate = document.createElement('p');
        estimate.className = 'hint';
        estimate.textContent = tab.cost.estimated
          ? `Estimated over 30 min: ${Math.round(tab.cost.restoreProbability * 100)}% restore chance; ${tab.cost.netCPUSeconds.toFixed(2)} CPU-s and ${Math.round(tab.cost.netBytes)} bytes net avoided (${tab.cost.sampleCount} observations).`
          : `Restore cost: ${tab.cost.reason === 'cost-check-disabled' ? 'check disabled' : 'usual idle rules; calibration or mature history unavailable'}.`;
        row.append(estimate);
      }
      if (tab.blank && tab.canClose) {
        const close = document.createElement('button');
        close.type = 'button';
        close.className = 'close-blank-tab';
        close.textContent = 'Close empty tab';
        close.setAttribute('aria-label', `Close empty tab: ${tab.title}`);
        close.addEventListener('click', async () => {
          if (close.disabled || dataBusy || pendingConfirmation) return;
          close.disabled = true;
          try {
            await request({ type: 'closeBlankTab', tabId: tab.id, expectedUrl: tab.url });
            reason.textContent = 'Empty tab closed.';
            close.textContent = 'Closed';
          } catch (error) {
            reason.textContent = error.message;
            close.textContent = 'Check tabs again';
          }
        });
        row.append(close);
      }
      list.append(row);
    }
  } catch (error) { output.textContent = error.message; }
  finally { checkUnloading.disabled = false; }
});

async function request(message) {
  const mutation = !readRequests.has(message.type);
  if (mutation) { writesInFlight++; updateDataButtons(); }
  try {
    const response = await chrome.runtime.sendMessage(message);
    if (!response?.ok) throw new Error(response?.error ?? 'EcoGuard did not respond. Reload the extension.');
    if (response.settings) {
      idle.value = response.settings.idleMinutes;
      aggressive.checked = response.settings.aggressive === true;
      costAware.checked = response.settings.costAware !== false;
      updateIdleRange();
    }
    if (response.version) document.getElementById('version').textContent = response.version;
    return response;
  } finally {
    if (mutation) { writesInFlight--; updateDataButtons(); }
  }
}

form.addEventListener('submit', async event => {
  event.preventDefault();
  if (save.disabled || dataBusy || pendingConfirmation) return;
  if (!form.reportValidity()) return;
  save.disabled = true;
  try {
    await request({ type: 'saveSettings', idleMinutes: Number(idle.value), aggressive: aggressive.checked === true, costAware: costAware.checked === true });
    feedback.textContent = 'Preference saved on this device.';
  } catch (error) { feedback.textContent = error.message; }
  finally { save.disabled = dataBusy || !!pendingConfirmation || !statusReady; }
});

function showPauseState(value) {
  paused = value;
  pause.textContent = paused ? 'Resume automatic unloading' : 'Pause automatic unloading';
  feedback.textContent = paused ? 'Automatic unloading is paused for this browser session.'
    : '';
}

pause.addEventListener('click', async () => {
  if (pause.disabled || dataBusy || pendingConfirmation) return;
  pause.disabled = true;
  try { showPauseState((await request({ type: 'setPaused', paused: !paused })).paused); }
  catch (error) { feedback.textContent = error.message; }
  finally { pause.disabled = dataBusy || !!pendingConfirmation || !statusReady; }
});

async function refreshStatus() {
  statusReady = false;
  const response = await request({ type: 'status' });
  statusReady = true;
  showPauseState(response.paused === true);
  if (response.lastError) feedback.textContent += ` Last worker error: ${response.lastError}`;
  const count = response.historyCount ?? 0;
  const learned = response.settings.learnedHostDelays?.length ?? 0;
  document.getElementById('data-summary').textContent = `${count} history events · ${learned} learned site delays`;
  document.getElementById('cost-summary').textContent = `${response.settings.costProfiles?.length ?? 0} calibrated sites · ${response.settings.costEpisodes?.length ?? 0} recorded unload outcomes. Estimates use a 30-minute horizon, at least 5 mature outcomes, a 20% CPU margin, no net extra network bytes and a 3-second reload budget. Profiles expire after 30 days. Memory and energy are not converted to CPU savings.`;
  updateAllButtons();
}

refreshStatus().catch(error => { feedback.textContent = error.message; });

function unloadedBusy() {
  return unloadedLoading || unloadedClosing || dataBusy || !!pendingConfirmation;
}

function updateUnloadedControls() {
  const busy = unloadedBusy();
  closeUnloaded.textContent = `Close selected (${selectedUnloadedIds.size})`;
  closeUnloaded.disabled = busy || selectedUnloadedIds.size === 0;
  selectAllUnloaded.disabled = busy || unloadedTabs.length === 0;
  selectAllUnloaded.checked = unloadedTabs.length > 0 && selectedUnloadedIds.size === unloadedTabs.length;
  selectAllUnloaded.indeterminate = selectedUnloadedIds.size > 0 && selectedUnloadedIds.size < unloadedTabs.length;
  for (const [id, checkbox] of unloadedChecks) {
    checkbox.disabled = busy;
    checkbox.checked = selectedUnloadedIds.has(id);
  }
}

function renderUnloadedTabs() {
  unloadedSummary.textContent = `Unloaded and empty tabs (${unloadedTabs.length})`;
  unloadedList.replaceChildren();
  unloadedChecks = new Map();
  for (const tab of unloadedTabs) {
    const row = document.createElement('li');
    const label = document.createElement('label');
    label.className = 'unloaded-option';
    const checkbox = document.createElement('input');
    checkbox.type = 'checkbox';
    checkbox.value = String(tab.id);
    checkbox.setAttribute('aria-label', `Close ${tab.title}`);
    const text = document.createElement('span');
    text.className = 'tab-description';
    const title = document.createElement('span');
    title.className = 'tab-title';
    title.textContent = tab.title;
    title.title = tab.title;
    const url = document.createElement('span');
    url.className = 'tab-url';
    url.textContent = tab.url;
    url.title = tab.url;
    text.append(title, url);
    label.append(checkbox, text);
    row.append(label);
    unloadedList.append(row);
    unloadedChecks.set(tab.id, checkbox);
    checkbox.addEventListener('change', () => {
      if (unloadedBusy() || unloadedChecks.get(tab.id) !== checkbox) return;
      if (checkbox.checked) selectedUnloadedIds.add(tab.id);
      else selectedUnloadedIds.delete(tab.id);
      updateUnloadedControls();
    });
  }
  if (!unloadedTabs.length) {
    const empty = document.createElement('li');
    empty.className = 'hint';
    empty.textContent = 'No unloaded or empty tabs.';
    unloadedList.append(empty);
  }
  updateUnloadedControls();
}

selectAllUnloaded.addEventListener('change', () => {
  if (unloadedBusy()) return;
  selectedUnloadedIds = new Set(selectAllUnloaded.checked ? unloadedTabs.map(tab => tab.id) : []);
  updateUnloadedControls();
});

async function refreshUnloadedTabs() {
  if (unloadedRefreshPromise) { unloadedRefreshAgain = true; return unloadedRefreshPromise; }
  unloadedLoading = true;
  updateUnloadedControls();
  unloadedRefreshPromise = (async () => {
    do {
      unloadedRefreshAgain = false;
      const previousTabs = new Map(unloadedTabs.map(tab => [tab.id, tab]));
      const response = await request({ type: 'unloadedTabsStatus' });
      if (Array.isArray(response.tabs)) {
        unloadedTabs = response.tabs;
      } else if (Array.isArray(response.tabIds) &&
          response.tabIds.every(id => Number.isInteger(id) && id >= 0)) {
        // An already-running worker can still return the pre-picker response
        // after the unpacked files are rebuilt. Resolve its IDs from live tabs.
        const ids = new Set(response.tabIds);
        unloadedTabs = (ids.size ? await createUnloadedTabsService(chrome.tabs).list() : [])
          .filter(tab => ids.has(tab.id));
      } else {
        throw new Error('Could not load unloaded tabs. Reload EcoGuard in chrome://extensions and reopen the popup.');
      }
      const available = new Map(unloadedTabs.map(tab => [tab.id, tab]));
      selectedUnloadedIds = new Set([...selectedUnloadedIds].filter(id => {
        const before = previousTabs.get(id), after = available.get(id);
        return after && (before?.blank === true) === (after.blank === true) &&
          (after.blank !== true || before.url === after.url);
      }));
      renderUnloadedTabs();
    } while (unloadedRefreshAgain);
    return unloadedTabs.length;
  })();
  try { return await unloadedRefreshPromise; }
  catch (error) {
    unloadedTabs = [];
    selectedUnloadedIds.clear();
    renderUnloadedTabs();
    throw error;
  } finally {
    unloadedLoading = false;
    unloadedRefreshPromise = undefined;
    updateUnloadedControls();
  }
}

closeUnloaded.addEventListener('click', async () => {
  if (closeUnloaded.disabled || unloadedBusy() || selectedUnloadedIds.size === 0) return;
  const tabIds = [...selectedUnloadedIds];
  const blankTabs = unloadedTabs.filter(tab => tab.blank && selectedUnloadedIds.has(tab.id))
    .map(({ id, url }) => ({ id, url }));
  unloadedClosing = true;
  updateUnloadedControls();
  unloadedFeedback.textContent = 'Closing selected tabs…';
  let summary;
  try {
    const result = await request({ type: 'closeUnloadedTabs', tabIds, ...(blankTabs.length ? { blankTabs } : {}) });
    summary = `Closed ${result.closed} tab${result.closed === 1 ? '' : 's'}.`;
    if (result.skipped) summary += ` Skipped ${result.skipped} changed or unavailable tab${result.skipped === 1 ? '' : 's'}.`;
    if (result.failed) summary += ` Could not close ${result.failed} tab${result.failed === 1 ? '' : 's'}; try again.`;
  } catch (error) { summary = error.message; }
  unloadedFeedback.textContent = summary;
  try { await refreshUnloadedTabs(); }
  catch (error) { unloadedFeedback.textContent = `${summary} Could not refresh the count: ${error.message}`; }
  unloadedClosing = false;
  updateUnloadedControls();
  try { await refreshManagement(); }
  catch (error) { protectionFeedback.textContent = error.message; }
});

refreshUnloadedTabs().then(() => { unloadedFeedback.textContent = ''; })
  .catch(error => { unloadedFeedback.textContent = error.message; });

function unloadedTabsChanged() {
  if (unloadedClosing) return; // The close handler refreshes after the whole batch.
  refreshUnloadedTabs().then(() => { unloadedFeedback.textContent = ''; })
    .catch(error => { unloadedFeedback.textContent = error.message; });
}
chrome.tabs?.onUpdated?.addListener((id, change) => {
  if (['discarded', 'pinned', 'url', 'pendingUrl', 'status', 'audible', 'title']
    .some(key => Object.hasOwn(change, key))) unloadedTabsChanged();
});
for (const event of ['onCreated', 'onRemoved', 'onActivated', 'onReplaced']) {
  chrome.tabs?.[event]?.addListener(unloadedTabsChanged);
}

function updateManagementButtons() {
  const busy = managementBusy || dataBusy || !!pendingConfirmation;
  protectTab.disabled = busy || !management?.currentTab;
  protectSite.disabled = busy || !management?.currentTab ||
    management.protectedHosts.includes(management.currentTab.hostname);
  restoreLast.disabled = busy || !management?.restoreTarget;
  for (const button of siteRemoveButtons) button.disabled = busy;
  updateDataButtons();
}

function renderManagement() {
  const tab = management.currentTab;
  const currentSite = document.getElementById('current-site');
  currentSite.textContent = tab?.hostname ?? '';
  currentSite.hidden = !tab;
  protectTab.textContent = tab?.protected ? 'Unprotect this tab' : 'Protect this tab';
  protectSite.textContent = tab && management.protectedHosts.includes(tab.hostname)
    ? 'This site is protected' : 'Protect this site';
  const states = [];
  if (tab?.protected) states.push('This tab is protected for the browser session.');
  if (tab?.matchingHosts.length) states.push(`Site protection: ${tab.matchingHosts.join(', ')}.`);
  document.getElementById('protection-state').textContent = states.join(' ') ||
    (tab ? '' : 'Protection controls are unavailable for this page.');
  const safety = tab?.safety;
  const pageStates = [];
  if (safety?.inspected === true) {
    if (safety.edited) pageStates.push('Edited page protection is active.');
    if (safety.playingMedia) pageStates.push('Playing media is protected.');
    if (safety.capturing || safety.sharing) pageStates.push('Detected capture/sharing is protected.');
  } else pageStates.push('Page safety is unavailable. Refresh the page and reopen EcoGuard; uncertain pages stay protected.');
  document.getElementById('edit-state').textContent = pageStates.join(' ');
  protectedSites.replaceChildren();
  siteRemoveButtons = [];
  for (const hostname of management.protectedHosts) {
    const row = document.createElement('li');
    const name = document.createElement('span');
    name.textContent = hostname;
    const remove = document.createElement('button');
    remove.type = 'button';
    remove.textContent = 'Remove';
    remove.setAttribute('aria-label', `Remove protection for ${hostname} and its subdomains`);
    remove.addEventListener('click', () => managementAction(remove, protectionFeedback,
      { type: 'setSiteProtection', hostname, protected: false },
      `Removed protection for ${hostname} and its subdomains.`));
    row.append(name, remove);
    protectedSites.append(row);
    siteRemoveButtons.push(remove);
  }
  if (!management.protectedHosts.length) {
    const row = document.createElement('li');
    row.textContent = 'No protected sites.';
    protectedSites.append(row);
  }
  document.getElementById('restore-target').textContent = management.restoreTarget
    ? `Last available: ${management.restoreTarget.hostname}. Selecting it reloads the existing tab.`
    : 'No tabs unloaded by EcoGuard are available to restore.';
}

async function refreshManagement() {
  managementBusy = true;
  updateManagementButtons();
  // If refresh fails, leave controls disabled rather than acting on stale state.
  management = await request({ type: 'managementStatus' });
  renderManagement();
  managementBusy = false;
  updateManagementButtons();
}

async function managementAction(button, output, message, success) {
  if (button.disabled || managementBusy || dataBusy || pendingConfirmation) return;
  managementBusy = true;
  updateManagementButtons();
  output.textContent = 'Working…';
  try {
    const result = await request(message);
    output.textContent = result.focusFailed
      ? 'Tab selected, but its window could not be focused. Select its window to view it.' : success;
  } catch (error) { output.textContent = error.message; }
  try { await refreshManagement(); }
  catch (error) { output.textContent += ` Could not refresh controls: ${error.message}`; }
  if (message.type === 'restoreLastUnloaded') {
    try { await refreshUnloadedTabs(); }
    catch (error) { unloadedFeedback.textContent = error.message; }
  }
}

protectTab.addEventListener('click', () => managementAction(protectTab, protectionFeedback,
  { type: 'setTabProtection', tabId: management?.currentTab?.tabId,
    expectedUrl: management?.currentTab?.url, protected: !management?.currentTab?.protected },
  management?.currentTab?.protected ? 'Tab protection removed. Other protections still apply.'
    : 'Tab protected for this browser session.'));

protectSite.addEventListener('click', () => managementAction(protectSite, protectionFeedback,
  { type: 'setSiteProtection', hostname: management?.currentTab?.hostname, protected: true },
  'Site and subdomains protected on this device.'));

restoreLast.addEventListener('click', () => managementAction(restoreLast, restoreFeedback,
  { type: 'restoreLastUnloaded', target: management?.restoreTarget }, 'Selected the unloaded tab for reload.'));

refreshManagement().then(() => { protectionFeedback.textContent = ''; })
  .catch(error => { protectionFeedback.textContent = error.message; });

function updateDataButtons() {
  const blocked = !statusReady || dataBusy || writesInFlight > 0 || !!pendingConfirmation || managementBusy;
  for (const button of [exportHistory, clearHistory, resetLearning, resetLocal, costCalibration]) button.disabled = blocked;
  const safety = management?.currentTab?.safety;
  resetEdits.disabled = blocked || safety?.inspected !== true || safety.edited !== true;
}

function updateAllButtons() {
  const blocked = dataBusy || !!pendingConfirmation || !statusReady;
  idle.disabled = blocked;
  aggressive.disabled = blocked;
  costAware.disabled = blocked;
  save.disabled = blocked;
  pause.disabled = blocked;
  updateUnloadedControls();
  updateManagementButtons();
}

function confirmReset(button, message, description, success, output = dataFeedback) {
  if (button.disabled || dataBusy || writesInFlight > 0 || pendingConfirmation) return;
  pendingConfirmation = { message: { ...message, confirmed: true }, success, output };
  document.getElementById('confirmation-text').textContent = description;
  try { confirmation.showModal(); }
  catch (error) { pendingConfirmation = null; output.textContent = error.message; }
  updateAllButtons();
}

async function dataAction(message, success, output = dataFeedback) {
  if (dataBusy) return;
  dataBusy = true;
  updateAllButtons();
  output.textContent = 'Working…';
  try {
    const result = await request(message);
    output.textContent = message.type === 'exportHistory'
      ? `History export started (${result.eventCount} events). Check Chrome's downloads for completion.` : success;
  } catch (error) { output.textContent = error.message; }
  // Refresh even after errors: a reset or browser action may have partly completed.
  for (const refresh of [refreshStatus, refreshManagement, refreshUnloadedTabs]) {
    try { await refresh(); }
    catch (error) { output.textContent += ` Could not refresh: ${error.message}`; }
  }
  dataBusy = false;
  updateAllButtons();
}

document.getElementById('confirm-reset').addEventListener('click', async () => {
  if (!pendingConfirmation || dataBusy) return;
  const action = pendingConfirmation;
  pendingConfirmation = null;
  confirmation.close();
  await dataAction(action.message, action.success, action.output);
});

function cancelReset() {
  pendingConfirmation = null;
  updateAllButtons();
}
document.getElementById('cancel-reset').addEventListener('click', () => { confirmation.close(); cancelReset(); });
confirmation.addEventListener('cancel', cancelReset);
confirmation.addEventListener('close', cancelReset);

exportHistory.addEventListener('click', () => {
  if (exportHistory.disabled || pendingConfirmation) return;
  return dataAction({ type: 'exportHistory' });
});

costCalibration.addEventListener('change', async () => {
  if (costCalibration.disabled || dataBusy || pendingConfirmation) return;
  const file = costCalibration.files?.[0];
  if (!file) return;
  const output = document.getElementById('cost-feedback');
  try {
    if (file.size > 256 * 1024) throw new Error('Calibration must be at most 256 KiB.');
    const calibration = JSON.parse(await file.text());
    await dataAction({ type: 'importCostProfiles', calibration }, 'Measured site profiles imported.', output);
  } catch (error) { output.textContent = error.message; }
  finally { costCalibration.value = ''; }
});
clearHistory.addEventListener('click', () => confirmReset(clearHistory, { type: 'clearHistory' },
  'Delete EcoGuard history on this device? Settings, protections, learned delays and available restore records stay unchanged. Export history first if you want a copy.',
  'History cleared. Other settings and protections were preserved.'));
resetLearning.addEventListener('click', () => confirmReset(resetLearning, { type: 'resetLearning' },
  'Clear all learned site delays, restore outcomes and imported cost profiles? Your inactivity setting, protections and history stay unchanged. New observations restart learning.',
  'Learned delays reset. Other settings and history were preserved.'));
resetLocal.addEventListener('click', () => confirmReset(resetLocal, { type: 'resetLocalData' },
  'Reset all EcoGuard data? This clears history, learned delays, restore outcomes, cost profiles, tab protections and restore records, restores standard unloading, the 30-minute threshold and default protected sites, and pauses automatic unloading. Existing tabs and page edit flags stay unchanged. Export history first if you want a copy.',
  'EcoGuard data reset to defaults. Automatic unloading is paused; resume when ready.'));
resetEdits.addEventListener('click', () => confirmReset(resetEdits,
  { type: 'resetPageEdits', tabId: management?.currentTab?.tabId, expectedUrl: management?.currentTab?.url },
  `Clear edit protection for ${management?.currentTab?.hostname}? Save your work first. This does not save or erase page content. Further edits protect the page again. Interaction grace lasts up to five minutes (30 seconds in aggressive mode), capped by your idle timeout; all other safety checks still apply.`,
  'Edit protection cleared. Interaction grace and all other protections still apply.', protectionFeedback));
