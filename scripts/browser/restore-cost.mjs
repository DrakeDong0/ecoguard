import { mkdir, writeFile } from 'node:fs/promises';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import { launchChrome, delay, until } from './chrome.mjs';
import { startFixtures } from './fixtures.mjs';
import { restoreSchedule, summarizeLifecycles, calibrationFromLifecycles } from './restore-cost-summary.mjs';

const options = Object.fromEntries(process.argv.slice(2).map(arg => {
  if (!arg.startsWith('--')) throw new Error('Use --option=value.');
  const [key, ...value] = arg.slice(2).split('='); return [key, value.length ? value.join('=') : true];
}));
const accepted = ['smoke', 'workload', 'cache', 'restore-probability', 'restore-after-seconds', 'horizon-seconds', 'overhead-cpu-seconds'];
if (Object.keys(options).some(key => !accepted.includes(key))) throw new Error(`Options: ${accepted.join(', ')}`);
const smoke = options.smoke === true;
if (options.smoke !== undefined && !smoke) throw new Error('Use --smoke without a value.');
const config = { tabs: 4, workload: options.workload ?? 'polling', cache: options.cache ?? 'warm',
  restoreProbability: Number(options['restore-probability'] ?? 0.5),
  restoreAfterSeconds: Number(options['restore-after-seconds'] ?? (smoke ? 1 : 60)),
  horizonSeconds: Number(options['horizon-seconds'] ?? (smoke ? 6 : 600)),
  warmupSeconds: smoke ? 0.5 : 30, stabilizationSeconds: smoke ? 2 : 30 };
if (!['static', 'polling', 'heavy'].includes(config.workload) || !['warm', 'cold'].includes(config.cache) ||
    !Number.isFinite(config.restoreProbability) || config.restoreProbability < 0 || config.restoreProbability > 1 ||
    !Number.isFinite(config.horizonSeconds) || config.horizonSeconds < (smoke ? 6 : 600) || config.horizonSeconds > 3600 ||
    !Number.isFinite(config.restoreAfterSeconds) || config.restoreAfterSeconds < 1 ||
    config.restoreAfterSeconds + config.stabilizationSeconds >= config.horizonSeconds) throw new Error('Invalid lifecycle configuration.');
const overhead = options['overhead-cpu-seconds'] === undefined ? undefined : Number(options['overhead-cpu-seconds']);
if (options['overhead-cpu-seconds'] === true) throw new Error('Supply the measured overhead as --overhead-cpu-seconds=VALUE.');
if (overhead !== undefined && (!Number.isFinite(overhead) || overhead < 0)) throw new Error('Overhead must be a measured, nonnegative CPU-seconds value.');
if (overhead !== undefined && (smoke || config.restoreProbability !== 1)) throw new Error('Calibration requires evaluation with --restore-probability=1.');
const root = fileURLToPath(new URL('../../', import.meta.url));
const output = path.join(root, 'build', `restore-cost-${Date.now()}`);
await mkdir(output, { recursive: true });
const runs = [];

function rssBytes(processes) {
  try {
    const values = execFileSync('ps', ['-o', 'rss=', '-p', processes.map(p => p.id).join(',')],
      { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim().split(/\s+/).map(Number);
    return values.length && values.every(Number.isFinite) ? values.reduce((a, b) => a + b, 0) * 1024 : null;
  } catch { return null; }
}

for (let pair = 1; pair <= 3; pair++) {
  const schedule = restoreSchedule(config.restoreProbability, config.tabs, pair * 1234567);
  for (const mode of pair % 2 ? ['baseline', 'treatment'] : ['treatment', 'baseline']) {
    const fixtures = await startFixtures(); let browser;
    try {
      console.log(`Lifecycle pair ${pair}/3 ${mode}: ${config.workload}, ${config.cache} cache, ${schedule.filter(Boolean).length}/${config.tabs} scheduled restores.`);
      browser = await launchChrome();
      const version = await browser.version();
      const { id } = await browser.send('Extensions.loadUnpacked', { path: path.join(root, 'build/extension') });
      const neutral = await browser.page(fixtures.origin, { background: false });
      const popup = await browser.popup(id, neutral);
      const paused = await popup.evaluate('chrome.runtime.sendMessage({type:"setPaused",paused:true})');
      if (!paused?.ok) throw new Error(`Could not pause automatic unloading: ${paused?.error ?? 'no reply'}`);
      await popup.close(); await neutral.detach();
      // A regular extension page is only an API reader/controller. Preference
      // changes above go through the actual action popup's authenticated route.
      const control = await browser.page(`chrome-extension://${id}/popup.html`, { background: false });
      const urls = [];
      for (let i = 0; i < config.tabs; i++) {
        const url = `${fixtures.origin}/lifecycle?workload=${config.workload}&cache=${config.cache}&tab=${i}`;
        urls.push(url);
        const page = await browser.page(url);
        await until(() => page.evaluate('window.lifecycleReady === true'), { label: 'fixture startup' });
        await page.detach();
      }
      await delay(config.warmupSeconds * 1000);
      const samples = [], restores = [];
      const started = performance.now();
      async function sample() {
        const { processInfo: processes } = await browser.send('SystemInfo.getProcessInfo');
        samples.push({ elapsedSeconds: (performance.now() - started) / 1000, processes,
          rssBytes: rssBytes(processes), bodyBytes: fixtures.bytesSent() });
      }
      async function observeUntil(seconds) {
        while ((performance.now() - started) / 1000 < seconds) {
          await delay(Math.min(smoke ? 250 : 1000, Math.max(1, seconds * 1000 - (performance.now() - started))));
          await sample();
        }
      }
      await sample();
      if (mode === 'treatment') {
        const count = await control.evaluate(`(async()=>{let count=0;for(const url of ${JSON.stringify(urls)}){
          const tab=(await chrome.tabs.query({})).find(t=>t.url===url);if(!tab)throw new Error('Missing fixture');
          const result=await chrome.tabs.discard(tab.id);if(!result?.discarded)throw new Error('Unconfirmed discard');count++;
        }return count;})()`);
        if (count !== config.tabs) throw new Error('Incomplete disposable-tab intervention.');
      }
      await observeUntil(config.restoreAfterSeconds);
      const idleBoundary = samples.length - 1;
      for (let i = 0; i < config.tabs; i++) {
        if (!schedule[i]) continue;
        if (config.cache === 'cold') await control.send('Network.clearBrowserCache');
        const restoreStarted = performance.now();
        await control.evaluate(`(async()=>{const tab=(await chrome.tabs.query({})).find(t=>t.url===${JSON.stringify(urls[i])});
          if(!tab)throw new Error('Missing restore target');
          if(tab.discarded!==${mode === 'treatment'})throw new Error('Fixture loaded state changed before scheduled return');
          await chrome.tabs.update(tab.id,{active:true});})()`);
        const target = await until(async () => (await browser.send('Target.getTargets')).targetInfos.find(t => t.type === 'page' && t.url === urls[i]), { label: 'restored target' });
        let page;
        await until(async () => {
          try { page ??= await browser.attach(target.targetId); return await page.evaluate('document.readyState === "complete" && window.lifecycleReady === true'); }
          catch { return false; }
        }, { label: 'usable restored fixture' });
        restores.push({ index: i, latencyMs: performance.now() - restoreStarted });
        await page.detach();
        await sample();
      }
      await control.send('Page.bringToFront');
      if ((performance.now() - started) / 1000 >= config.restoreAfterSeconds + config.stabilizationSeconds) {
        throw new Error('Reloads exceeded the stabilization window; increase the observation configuration.');
      }
      await observeUntil(config.restoreAfterSeconds + config.stabilizationSeconds);
      const restoreBoundary = samples.length - 1;
      await observeUntil(config.horizonSeconds);
      const finalStates = await control.evaluate(`(async()=>{const tabs=await chrome.tabs.query({});return ${JSON.stringify(urls)}.map(url=>{
        const tab=tabs.find(item=>item.url===url);if(!tab)throw new Error('Missing lifecycle fixture');return tab.discarded;});})()`);
      if (finalStates.some((discarded, index) => discarded !== (mode === 'treatment' && !schedule[index]))) {
        throw new Error('A fixture changed its scheduled loaded/unloaded state; lifecycle conditions are invalid.');
      }
      runs.push({ schemaVersion: 1, pair, mode, kind: smoke ? 'smoke' : 'evaluation',
        browser: version.product, platform: `${process.platform}/${process.arch}`, config,
        schedule, samples, idleBoundary, restoreBoundary, restores, finalStates });
      await writeFile(path.join(output, 'runs.json'), JSON.stringify(runs, null, 2) + '\n');
    } finally {
      if (browser) await browser.close();
      await fixtures.close();
    }
  }
}
const summary = summarizeLifecycles(runs);
await writeFile(path.join(output, 'summary.json'), JSON.stringify(summary, null, 2) + '\n');
if (overhead !== undefined) {
  const calibration = calibrationFromLifecycles(summary, { hostname: '127.0.0.1', overheadCPUSeconds: overhead,
    measuredAt: Date.now(), source: `Local ${config.workload} fixture, ${config.cache} cache; ${process.platform}/${process.arch}; supplied measured extension overhead; ${path.basename(output)}` });
  await writeFile(path.join(output, 'calibration.json'), JSON.stringify(calibration, null, 2) + '\n');
}
console.log(`Lifecycle observations and paired summary: ${output}`);
