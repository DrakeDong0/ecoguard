// Synthetic observations for validation tests only. Never use as measurement evidence.
import { createHash } from 'node:crypto';

export const context = () => ({ machine: 'synthetic-test-mac', ecoGuardVersion: 'test-build', powerMode: 'test-mode',
  foregroundActivity: 'synthetic idle control', brightnessPercent: 50, idleMinutes: 5 });

export function nativeReport(index, mode = 'baseline') {
  const cpuRate = mode === 'baseline' ? 0.1 : 0.05;
  const rss = mode === 'baseline' ? 300000000 : 250000000;
  return {
    schemaVersion: 1, workload: 'ecoguard-native-v1', kind: 'workload-observations',
    platform: 'synthetic-macOS/arm64', startedAt: new Date(Date.UTC(2026, 11, 11, 0, index)).toISOString(),
    completionReason: 'duration',
    configuration: { durationSeconds: 12, memoryMiB: 256, cpuMilliseconds: 50, intervalMilliseconds: 1000,
      sampleMilliseconds: 1000, headless: false, output: `file:///synthetic/run-${index}.json` },
    observations: Array.from({ length: 13 }, (_, elapsedSeconds) => ({
      elapsedSeconds,
      process: {
        timestampMilliseconds: 1000000 + elapsedSeconds * 1000, monotonicNanoseconds: (1000 + elapsedSeconds) * 1e9,
        identity: { pid: 100 + index, userID: 501, startSeconds: 1700000000 + index, startMicroseconds: 1,
          executablePath: '/synthetic/EcoGuardWorkload.app/Contents/MacOS/EcoGuardWorkload' },
        scope: 'main-process', bundleIdentifier: 'org.example.EcoGuardEvaluationWorkload',
        userCPUNanoseconds: Math.round((1 + elapsedSeconds * cpuRate) * 1e9), systemCPUNanoseconds: 0,
        cumulativeCPUSeconds: 1 + elapsedSeconds * cpuRate,
        residentBytes: rss, cpuPercentOfOneCore: elapsedSeconds === 0 ? null : cpuRate * 100
      }, processUnavailableReason: null,
      system: { timestampMilliseconds: 1000000 + elapsedSeconds * 1000, monotonicNanoseconds: (1000 + elapsedSeconds) * 1e9,
        network: { scope: 'system-en-interfaces', receivedBytes: 1000 + elapsedSeconds * 10,
          sentBytes: 2000 + elapsedSeconds * 20,
          interfaces: [{ index: 1, name: 'en0', receivedBytes: 1000 + elapsedSeconds * 10, sentBytes: 2000 + elapsedSeconds * 20 }] },
        networkUnavailableReason: null,
        power: { scope: 'system', powerSource: 'battery', isCharging: false, batteryPercent: 80 - elapsedSeconds * 0.01 }
      }
    }))
  };
}

export function browserReport(index, pair, mode) {
  return { schemaVersion: 1, pair, mode, kind: 'smoke', browser: 'Chrome/synthetic', platform: 'synthetic/arm64',
    startedAt: new Date(Date.UTC(2026, 11, 11, 1, index)).toISOString(),
    config: { pages: 4, durationSeconds: 10, warmupSeconds: 2 }, elapsedSeconds: 10, discardedTabs: 0,
    samples: [0, 5, 10].map(elapsedSeconds => ({ elapsedSeconds, rssBytes: null,
      processes: [{ id: 1, type: 'browser', cpuTime: elapsedSeconds / (mode === 'baseline' ? 10 : 20) }] })),
    metrics: { cpuSeconds: mode === 'baseline' ? 1 : 0.5, rssMedianBytes: null, loopbackBytes: 100, batteryPercentagePoints: null } };
}

export function experiment(component = 'native') {
  const runs = [], sources = [];
  for (let pair = 1; pair <= 3; pair++) {
    for (const mode of pair % 2 ? ['baseline', 'treatment'] : ['treatment', 'baseline']) {
      const index = runs.length;
      const report = component === 'native' ? nativeReport(index, mode) : browserReport(index, pair, mode);
      runs.push({ component, pair, mode, raw: `run-${index}.json`, actions: [], context: context(),
        ...(component === 'native' ? { window: { warmupSeconds: 2, durationSeconds: 10 } } : {}) });
      sources.push({ report, path: `/synthetic/run-${index}.json`, sha256: createHash('sha256').update(JSON.stringify(report)).digest('hex') });
    }
  }
  return { manifest: { schemaVersion: 1, kind: 'smoke', runs }, sources };
}
