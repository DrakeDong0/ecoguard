import { normalizeHostname } from './hostname.js';

export const COST_HORIZON_MS = 30 * 60_000;
export const MIN_COST_EPISODES = 5;
export const MAX_COST_EPISODES = 500;
const finite = value => typeof value === 'number' && Number.isFinite(value) && value >= 0;

export function normalizeCostProfiles(value) {
  if (!Array.isArray(value)) return [];
  const profiles = new Map();
  for (const entry of value) {
    const hostname = normalizeHostname(entry?.hostname);
    if (!hostname || !['idleCPUPerSecond', 'restoreCPUSeconds', 'idleBytesPerSecond',
      'restoreBytes', 'restoreLatencyMs', 'overheadCPUSeconds'].every(key => finite(entry[key]) && entry[key] <= 1e12) ||
      !Number.isInteger(entry.pairCount) || entry.pairCount < 3 ||
      typeof entry.source !== 'string' || !entry.source.trim() || entry.source.length > 256 ||
      !finite(entry.measuredAt)) continue;
    profiles.set(hostname, Object.fromEntries(['hostname', 'idleCPUPerSecond', 'restoreCPUSeconds',
      'idleBytesPerSecond', 'restoreBytes', 'restoreLatencyMs', 'overheadCPUSeconds', 'pairCount',
      'source', 'measuredAt'].map(key => [key, key === 'hostname' ? hostname : entry[key]])));
  }
  return [...profiles.values()].slice(-100);
}

export function normalizeCostEpisodes(value) {
  if (!Array.isArray(value)) return [];
  const unique = new Map();
  for (const entry of value) {
    const hostname = normalizeHostname(entry?.hostname);
    if (!hostname || typeof entry.id !== 'string' || !/^[\w-]{1,80}$/.test(entry.id) ||
      !finite(entry.startedAt) || !finite(entry.idleMinutes) || entry.idleMinutes < 1 || entry.idleMinutes > 1440 ||
      !finite(entry.durationMs) || entry.durationMs > COST_HORIZON_MS ||
      !['restored', 'closed', 'horizon'].includes(entry.outcome) ||
      (entry.outcome === 'horizon' && entry.durationMs !== COST_HORIZON_MS) ||
      (entry.restoreLatencyMs !== null && !finite(entry.restoreLatencyMs))) continue;
    unique.set(entry.id, { id: entry.id, hostname, startedAt: entry.startedAt,
      idleMinutes: entry.idleMinutes, durationMs: entry.durationMs, outcome: entry.outcome, restoreLatencyMs: entry.restoreLatencyMs });
  }
  return [...unique.values()].sort((a, b) => a.startedAt - b.startedAt).slice(-MAX_COST_EPISODES);
}

export function importCostCalibration(value) {
  if (JSON.stringify(value)?.length > 256 * 1024) throw new Error('Calibration must be at most 256 KiB.');
  if (value?.schemaVersion !== 1 || value.kind !== 'ecoguard-cost-calibration' ||
      value.horizonMs !== COST_HORIZON_MS || !Array.isArray(value.profiles) ||
      value.profiles.length < 1 || value.profiles.length > 100) throw new Error('Invalid cost calibration file.');
  const profiles = normalizeCostProfiles(value.profiles);
  if (profiles.length !== value.profiles.length) throw new Error('Invalid or duplicate calibrated site profiles.');
  return profiles;
}

/** Costs stay in their original units. Twenty percent is a policy margin,
 * not a physical conversion or a statistical confidence interval. */
export function evaluateCostBenefit({ hostname, settings, now, idleForMs }) {
  const fallback = reason => ({ allow: true, reason, estimated: false });
  if (settings?.costAware === false) return fallback('cost-check-disabled');
  const profile = normalizeCostProfiles(settings?.costProfiles).find(item => item.hostname === hostname);
  if (!profile || !finite(now) || profile.measuredAt > now || now - profile.measuredAt > 30 * 86400_000) {
    return fallback('cost-profile-unavailable');
  }
  // Only mature cohorts enter the estimate: early restores must not be counted
  // while still-open episodes from the same cohort are missing from the data.
  const episodes = normalizeCostEpisodes(settings?.costEpisodes).filter(item => item.hostname === hostname &&
    Math.floor(Math.log2(item.idleMinutes)) === Math.floor(Math.log2(Math.max(1, (idleForMs ?? settings.idleMinutes * 60_000) / 60_000))) &&
    item.startedAt <= now - COST_HORIZON_MS && item.startedAt >= now - 30 * 86400_000);
  if (episodes.length < MIN_COST_EPISODES) return fallback('cost-learning-insufficient');
  const restoreProbability = (episodes.filter(item => item.outcome === 'restored').length + 1) / (episodes.length + 2);
  const expectedUnloadedSeconds = episodes.reduce((sum, item) => sum + item.durationMs / 1000, 0) / episodes.length;
  const grossCPUSeconds = profile.idleCPUPerSecond * expectedUnloadedSeconds;
  const expectedRestoreCPUSeconds = restoreProbability * profile.restoreCPUSeconds;
  const netCPUSeconds = grossCPUSeconds - expectedRestoreCPUSeconds - profile.overheadCPUSeconds;
  const netBytes = profile.idleBytesPerSecond * expectedUnloadedSeconds - restoreProbability * profile.restoreBytes;
  const observedLatencies = episodes.filter(item => item.outcome === 'restored' && finite(item.restoreLatencyMs))
    .map(item => item.restoreLatencyMs);
  const restoreLatencyMs = Math.max(profile.restoreLatencyMs, ...observedLatencies);
  const reason = netCPUSeconds <= 0.2 * grossCPUSeconds ? 'restore-cost-exceeds-benefit'
    : netBytes < 0 ? 'restore-network-cost' : restoreLatencyMs > 3000 ? 'restore-too-slow' : 'cost-beneficial';
  return { allow: reason === 'cost-beneficial', reason, estimated: true, sampleCount: episodes.length,
    restoreProbability, expectedUnloadedSeconds, netCPUSeconds, netBytes, restoreLatencyMs };
}
