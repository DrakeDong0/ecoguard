import { DEFAULT_PROTECTED_HOSTS, normalizeProtectedHosts } from './hostname.js';
import { normalizeLearnedHostDelays, MIN_IDLE_MINUTES, MAX_IDLE_MINUTES } from './learning.js';
import { normalizeCostEpisodes, normalizeCostProfiles } from './cost-model.js';

export const VERSION = '0.1.2';
export const DEFAULT_SETTINGS = Object.freeze({
  schemaVersion: 1, idleMinutes: 30, aggressive: false, protectedHosts: DEFAULT_PROTECTED_HOSTS,
  learnedHostDelays: Object.freeze([]), costAware: true, costProfiles: Object.freeze([]), costEpisodes: Object.freeze([])
});

export function normalizeSettings(value) {
  const minutes = value?.idleMinutes;
  const aggressive = value?.aggressive === true;
  return {
    schemaVersion: 1, aggressive,
    idleMinutes: Number.isInteger(minutes) && minutes >= (aggressive ? 1 : MIN_IDLE_MINUTES) && minutes <= MAX_IDLE_MINUTES
      ? minutes : DEFAULT_SETTINGS.idleMinutes,
    protectedHosts: normalizeProtectedHosts(value?.protectedHosts),
    learnedHostDelays: normalizeLearnedHostDelays(value?.learnedHostDelays),
    costAware: value?.costAware !== false,
    costProfiles: normalizeCostProfiles(value?.costProfiles), costEpisodes: normalizeCostEpisodes(value?.costEpisodes)
  };
}

export function createSettingsService(storage) {
  let tail = Promise.resolve();
  const serial = fn => {
    const result = tail.then(fn);
    tail = result.catch(() => {});
    return result;
  };
  return {
    update: updater => serial(async () => {
      const saved = await storage.get('settings');
      const value = normalizeSettings(updater(normalizeSettings(saved.settings)));
      await storage.set({ settings: value });
      return value;
    }),
    read: () => serial(async () => {
      const saved = await storage.get('settings');
      return normalizeSettings(saved.settings);
    }),
    save: (idleMinutes, aggressive, costAware) => serial(async () => {
      if (costAware !== undefined && typeof costAware !== 'boolean') throw new Error('Invalid restore-cost preference.');
      if (aggressive !== undefined && typeof aggressive !== 'boolean') throw new Error('Invalid unloading mode.');
      const saved = await storage.get('settings');
      const previous = normalizeSettings(saved.settings);
      const enabled = aggressive ?? previous.aggressive;
      const minimum = enabled ? 1 : MIN_IDLE_MINUTES;
      if (!Number.isInteger(idleMinutes) || idleMinutes < minimum || idleMinutes > MAX_IDLE_MINUTES) {
        throw new Error(`Choose a whole number from ${minimum} to ${MAX_IDLE_MINUTES} minutes.`);
      }
      const settings = normalizeSettings({ ...previous, idleMinutes, aggressive: enabled, costAware: costAware ?? previous.costAware });
      await storage.set({ settings });
      return settings;
    })
  };
}
