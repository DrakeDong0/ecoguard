import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm, stat, symlink, writeFile } from 'node:fs/promises';
import { spawnSync } from 'node:child_process';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { evaluateFile } from './cli.mjs';
import { experiment } from './fixtures.mjs';

const cli = fileURLToPath(new URL('./cli.mjs', import.meta.url));
async function withExperiment(callback) {
  const directory = await mkdtemp(path.join(os.tmpdir(), 'ecoguard-evaluation-'));
  const fixture = experiment();
  try {
    for (const [index, source] of fixture.sources.entries()) {
      await writeFile(path.join(directory, `run-${index}.json`), JSON.stringify(source.report));
    }
    const input = path.join(directory, 'manifest.json');
    await writeFile(input, JSON.stringify(fixture.manifest));
    await callback({ directory, input, ...fixture });
  } finally { await rm(directory, { recursive: true, force: true }); }
}

test('file importer resolves relative raw paths, preserves evidence, hashes inputs and creates private new summaries', async () => {
  await withExperiment(async ({ directory, input }) => {
    const raw = await readFile(path.join(directory, 'run-0.json'));
    const output = path.join(directory, 'summary.json');
    const summaryText = await evaluateFile(input, output);
    const summary = JSON.parse(summaryText);
    assert.equal(summary.components[0].pairCount, 3);
    assert.equal(summary.manifest.path, input);
    assert.match(summary.manifest.sha256, /^[a-f0-9]{64}$/);
    assert.equal(summary.components[0].runs[0].source.path, path.join(directory, 'run-0.json'));
    assert.equal(await readFile(output, 'utf8'), summaryText);
    assert.equal((await stat(output)).mode & 0o777, 0o600);
    assert.deepEqual(await readFile(path.join(directory, 'run-0.json')), raw);
    await assert.rejects(evaluateFile(input, output), /EEXIST/);
    assert.equal(await readFile(output, 'utf8'), summaryText);
    await assert.rejects(evaluateFile(input, input), /EEXIST/);
    const link = path.join(directory, 'linked-summary.json');
    await symlink(output, link);
    await assert.rejects(evaluateFile(input, link), /EEXIST|ELOOP/);
    assert.equal(await readFile(output, 'utf8'), summaryText);
  });
});

test('invalid/partial JSON and symlink/directory/oversized sources fail before creating output', async () => {
  await withExperiment(async ({ directory, input, manifest }) => {
    const output = path.join(directory, 'summary.json');
    const raw = path.join(directory, 'run-0.json');
    const original = await readFile(raw);
    for (const data of ['{', JSON.stringify({ schemaVersion: 1 }), ' '.repeat(16 * 1024 * 1024 + 1)]) {
      await writeFile(raw, data);
      await assert.rejects(evaluateFile(input, output));
      await assert.rejects(stat(output), /ENOENT/);
    }
    await writeFile(raw, original);
    manifest.runs[0].raw = 'alias.json';
    await writeFile(input, JSON.stringify(manifest));
    await symlink(raw, path.join(directory, 'alias.json'));
    await assert.rejects(evaluateFile(input, output), /ELOOP/);
    manifest.runs[0].raw = '.';
    await writeFile(input, JSON.stringify(manifest));
    await assert.rejects(evaluateFile(input, output), /regular JSON file/);
    await assert.rejects(stat(output), /ENOENT/);
  });
});

test('CLI emits JSON only on success and gives nonzero argument/validation failures', async () => {
  await withExperiment(async ({ input }) => {
    const result = spawnSync(process.execPath, [cli, input], { encoding: 'utf8' });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(JSON.parse(result.stdout).components[0].pairCount, 3);
    const usage = spawnSync(process.execPath, [cli], { encoding: 'utf8' });
    assert.equal(usage.status, 2);
    assert.equal(usage.stdout, '');
    await writeFile(input, '{}');
    const failed = spawnSync(process.execPath, [cli, input], { encoding: 'utf8' });
    assert.equal(failed.status, 1);
    assert.equal(failed.stdout, '');
    assert.match(failed.stderr, /Evaluation failed/);
  });
});
