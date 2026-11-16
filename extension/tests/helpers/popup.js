import { readFile } from 'node:fs/promises';
import vm from 'node:vm';
import { createUnloadedTabsService } from '../../unloaded-tabs.js';
import { event } from './browser.js';

const source = (await readFile(new URL('../../popup.js', import.meta.url), 'utf8'))
  .replace(/^import .*;\n/gm, '');

function node(disabled = false) {
  return {
    disabled, textContent: '', value: '', listeners: {}, children: [], attributes: {},
    reportValidity: () => true,
    addEventListener(type, handler) { this.listeners[type] = handler; },
    append(...children) { this.children.push(...children); },
    replaceChildren(...children) { this.children = children; },
    setAttribute(name, value) { this.attributes[name] = value; },
    showModal() { this.open = true; },
    close() { this.open = false; this.listeners.close?.(); }
  };
}

export async function popup(sendMessage, { status = async () => ({
  ok: true, settings: { idleMinutes: 30 }, version: '0.1.0', paused: false
}), managementStatus = async () => ({
  ok: true, currentTab: null, protectedHosts: [], restoreTarget: null
}), tabs = {} } = {}) {
  const elements = new Map();
  const element = id => {
    if (!elements.has(id)) elements.set(id, node(true));
    return elements.get(id);
  };
  const requests = [];
  const tabApi = { onCreated: event(), onUpdated: event(), onRemoved: event(),
    onActivated: event(), onReplaced: event(), ...tabs };
  vm.runInNewContext(source, {
    createUnloadedTabsService,
    document: { getElementById: element, createElement: () => node() },
    chrome: { tabs: tabApi, runtime: { sendMessage: async message => {
      requests.push(structuredClone(message));
      if (message.type === 'status') return status();
      if (message.type === 'managementStatus') return managementStatus();
      return sendMessage(message);
    } } }
  });
  await new Promise(resolve => setImmediate(resolve));
  return { element, requests, tabs: tabApi };
}
