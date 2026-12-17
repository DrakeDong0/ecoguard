import { isBlankTabUrl } from './hostname.js';

function accessible(tab) {
  return Number.isInteger(tab?.id) && tab.id >= 0 && tab.incognito === false && !tab.pendingUrl;
}

function canCloseUnloaded(tab) {
  return accessible(tab) && tab.discarded === true && tab.active === false && tab.pinned === false;
}

function canCloseBlank(tab) {
  // This is an explicit selection, independent of the automatic idle policy.
  return accessible(tab) && isBlankTabUrl(tab.url) &&
    (tab.status === 'complete' || (tab.discarded === true && tab.status === 'unloaded')) &&
    tab.audible === false && typeof tab.active === 'boolean' && typeof tab.pinned === 'boolean';
}

export function createUnloadedTabsService(tabs) {
  return {
    async list() {
      const candidates = await tabs.query({});
      const unique = new Map();
      for (const tab of candidates) {
        const blank = canCloseBlank(tab);
        if (!blank && !canCloseUnloaded(tab)) continue;
        if (!unique.has(tab.id)) unique.set(tab.id, {
          id: tab.id,
          title: typeof tab.title === 'string' && tab.title.trim() ? tab.title : blank ? 'Empty tab' : 'Untitled tab',
          url: typeof tab.url === 'string' ? tab.url : '',
          ...(blank ? { blank: true } : {})
        });
      }
      return [...unique.values()];
    },
    async close(tabIds, blankTabs = []) {
      if (!Array.isArray(tabIds) || !tabIds.every(id => Number.isInteger(id) && id >= 0)) {
        throw new Error('Invalid tab selection. Reopen the popup and try again.');
      }
      const selected = new Set(tabIds);
      if (!Array.isArray(blankTabs) || blankTabs.some(tab => !selected.has(tab?.id) || !isBlankTabUrl(tab?.url)) ||
          new Set(blankTabs.map(tab => tab.id)).size !== blankTabs.length) {
        throw new Error('Invalid empty-tab selection. Reopen the popup and try again.');
      }
      const expectedBlankUrls = new Map(blankTabs.map(tab => [tab.id, tab.url]));
      const result = { closed: 0, skipped: 0, failed: 0 };
      // Use only the selection displayed when the popup opened, never new arrivals.
      for (const id of selected) {
        let tab;
        try { tab = await tabs.get(id); }
        catch { result.skipped++; continue; } // Already closed or no longer accessible.
        const eligible = expectedBlankUrls.has(id)
          ? canCloseBlank(tab) && tab.url === expectedBlankUrls.get(id)
          : canCloseUnloaded(tab);
        if (tab?.id !== id || !eligible) { result.skipped++; continue; }
        // Chrome has no atomic check-and-remove operation. Keep this recheck
        // adjacent to remove and do not await any other work between.
        try { await tabs.remove(id); result.closed++; }
        catch { result.failed++; }
      }
      return result;
    }
  };
}
