import { DEFAULT_PROTECTED_HOSTS, normalizeProtectedHosts } from './hostname.js';
import { normalizeLearnedHostDelays, MIN_IDLE_MINUTES, MAX_IDLE_MINUTES } from './learning.js';

export const VERSION = '0.1.0';
export const DEFAULT_SETTINGS = Object.freeze({
  schemaVersion: 1, idleMinutes: 30, protectedHosts: DEFAULT_PROTECTED_HOSTS,
  learnedHostDelays: Object.freeze([])
});

export function normalizeSettings(value) {
  const minutes = value?.idleMinutes;
  return {
    schemaVersion: 1,
    idleMinutes: Number.isInteger(minutes) && minutes >= MIN_IDLE_MINUTES && minutes <= MAX_IDLE_MINUTES
      ? minutes : DEFAULT_SETTINGS.idleMinutes,
    protectedHosts: normalizeProtectedHosts(value?.protectedHosts),
    learnedHostDelays: normalizeLearnedHostDelays(value?.learnedHostDelays)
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
    save: idleMinutes => serial(async () => {
      if (!Number.isInteger(idleMinutes) || idleMinutes < MIN_IDLE_MINUTES || idleMinutes > MAX_IDLE_MINUTES) {
        throw new Error(`Choose a whole number from ${MIN_IDLE_MINUTES} to ${MAX_IDLE_MINUTES} minutes.`);
      }
      const saved = await storage.get('settings');
      const settings = normalizeSettings({ ...normalizeSettings(saved.settings), idleMinutes });
      await storage.set({ settings });
      return settings;
    })
  };
}
