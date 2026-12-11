import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, readFile, rm, stat, writeFile } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { importNativeReport } from '../evaluation/native.mjs';

const root = fileURLToPath(new URL('../../', import.meta.url));
const binary = path.join(root, 'build/EcoGuardWorkload.app/Contents/MacOS/EcoGuardWorkload');

async function run(args, exercise = async () => {}) {
  const child = spawn(binary, args, { stdio: ['ignore', 'pipe', 'pipe'] });
  const ended = once(child, 'exit');
  let stdout = '', stderr = '';
  child.stdout.on('data', data => { stdout += data; });
  child.stderr.on('data', data => { stderr += data; });
  const timeout = setTimeout(() => child.kill('SIGKILL'), 15000);
  try {
    await Promise.race([
      exercise(child),
      ended.then(([code, signal]) => {
        if (code !== 0) throw new Error(`Workload exited before exercise completed: ${code ?? signal}. ${stderr}`);
      })
    ]);
    const [code, signal] = await ended;
    return { code, signal, stdout, stderr, pid: child.pid };
  } finally {
    clearTimeout(timeout);
    if (child.exitCode === null && child.signalCode === null) {
      child.kill('SIGKILL'); await ended;
    }
  }
}

test('packaged disposable workload records real CPU/RSS and exits at its bound', { timeout: 20000 }, async () => {
  const directory = await mkdtemp(path.join(os.tmpdir(), 'ecoguard-workload-'));
  try {
    const output = path.join(directory, 'run.json');
    const result = await run(['--headless', '--duration-seconds', '2', '--memory-mib', '8',
      '--cpu-ms', '20', '--interval-ms', '100', '--sample-ms', '250', '--output', output]);
    assert.equal(result.code, 0, `${result.signal ?? ''} ${result.stderr}`);
    const report = JSON.parse(await readFile(output, 'utf8'));
    assert.equal(report.schemaVersion, 1);
    assert.equal(report.workload, 'ecoguard-native-v1');
    assert.equal(report.completionReason, 'duration');
    assert.equal(report.kind, 'workload-observations');
    assert.ok(report.observations.length >= 3);
    const first = report.observations[0], last = report.observations.at(-1);
    assert.ok(last.elapsedSeconds >= 2 && last.elapsedSeconds < 10);
    assert.equal(first.process.cpuPercentOfOneCore, null);
    assert.ok(last.process.cumulativeCPUSeconds > first.process.cumulativeCPUSeconds);
    assert.ok(last.process.cpuPercentOfOneCore >= 0);
    for (const sample of report.observations) {
      assert.equal(sample.process.identity.pid, result.pid);
      assert.deepEqual(sample.process.identity, first.process.identity);
      assert.equal(sample.process.bundleIdentifier, 'org.example.EcoGuardEvaluationWorkload');
      assert.equal(sample.process.scope, 'main-process');
      assert.ok(sample.process.residentBytes >= 8 * 1024 * 1024);
      assert.equal(sample.processUnavailableReason, null);
      assert.equal(sample.system.power.scope, 'system');
    }
    assert.equal((await stat(output)).mode & 0o777, 0o600);
    const imported = importNativeReport(report, { warmupSeconds: 0, durationSeconds: 2 }, 'smoke');
    assert.ok(imported.metrics.cpuSeconds > 0);
    assert.ok(imported.metrics.rssMedianBytes >= 8 * 1024 * 1024);
    assert.ok(imported.coverage.observedSeconds >= 1.5);
  } finally { await rm(directory, { recursive: true, force: true }); }
});

test('TERM finishes only the launched child and preserves its partial observations', { timeout: 20000 }, async () => {
  const directory = await mkdtemp(path.join(os.tmpdir(), 'ecoguard-workload-'));
  try {
    const output = path.join(directory, 'term.json');
    const result = await run(['--headless', '--duration-seconds', '30', '--memory-mib', '1',
      '--cpu-ms', '0', '--output', output], async child => {
      await once(child.stdout, 'data');
      const partial = JSON.parse(await readFile(output, 'utf8'));
      assert.equal(partial.completionReason, 'running');
      assert.equal(partial.observations[0].process.identity.pid, child.pid);
      child.kill('SIGTERM');
    });
    assert.equal(result.code, 0, result.stderr);
    const report = JSON.parse(await readFile(output, 'utf8'));
    assert.equal(report.completionReason, 'sigterm');
    assert.ok(report.observations.length >= 2);
    assert.ok(report.observations.at(-1).elapsedSeconds < 10);
  } finally { await rm(directory, { recursive: true, force: true }); }
});

test('CLI refuses external targets, unsafe allocations and existing raw runs', async () => {
  const directory = await mkdtemp(path.join(os.tmpdir(), 'ecoguard-workload-'));
  try {
    const output = path.join(directory, 'existing.json');
    await writeFile(output, 'keep previous run');
    for (const args of [['--pid', String(process.pid)], ['--memory-mib', '513'], ['--duration-seconds', '0']]) {
      assert.equal((await run(args)).code, 2);
    }
    const result = await run(['--headless', '--output', output]);
    assert.equal(result.code, 1, result.stderr);
    assert.equal(await readFile(output, 'utf8'), 'keep previous run');
  } finally { await rm(directory, { recursive: true, force: true }); }
});

test('force quitting the launched child leaves a readable running checkpoint', { timeout: 20000 }, async () => {
  const directory = await mkdtemp(path.join(os.tmpdir(), 'ecoguard-workload-'));
  try {
    const output = path.join(directory, 'partial.json');
    // Intentional KILL is confined to this handle's own disposable child.
    await assert.rejects(run(['--headless', '--duration-seconds', '30', '--memory-mib', '1',
      '--cpu-ms', '0', '--output', output], async child => {
      await once(child.stdout, 'data');
      child.kill('SIGKILL');
      await once(child, 'exit');
    }), /SIGKILL/);
    const report = JSON.parse(await readFile(output, 'utf8'));
    assert.equal(report.completionReason, 'running');
    assert.ok(report.observations.length >= 1);
  } finally { await rm(directory, { recursive: true, force: true }); }
});
