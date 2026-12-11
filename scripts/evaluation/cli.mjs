import { constants } from 'node:fs';
import { open } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { summarizeExperiment, validateManifest } from './summary.mjs';
import { check } from './validation.mjs';

async function readJSON(filename, maximumBytes) {
  const handle = await open(filename, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
  try {
    const info = await handle.stat();
    check(info.isFile() && info.size > 0 && info.size <= maximumBytes, `Expected a regular JSON file of at most ${maximumBytes} bytes: ${filename}`);
    // A bounded read also protects against an input growing after stat().
    const bytes = Buffer.alloc(maximumBytes + 1);
    let length = 0;
    while (length < bytes.length) {
      const result = await handle.read(bytes, length, bytes.length - length, null);
      if (!result.bytesRead) break;
      length += result.bytesRead;
    }
    check(length <= maximumBytes, `JSON input grew beyond its size limit: ${filename}`);
    const data = bytes.subarray(0, length);
    return { report: JSON.parse(data.toString('utf8')), sha256: createHash('sha256').update(data).digest('hex'), path: filename, byteLength: length };
  } finally { await handle.close(); }
}

export async function evaluateFile(input, output) {
  const filename = path.resolve(input);
  const manifest = await readJSON(filename, 1024 * 1024);
  validateManifest(manifest.report);
  // Read sequentially to bound peak memory and reject before writing anything.
  const sources = [], cache = new Map();
  let totalBytes = 0;
  for (const entry of manifest.report.runs) {
    const rawPath = path.resolve(path.dirname(filename), entry.raw);
    if (!cache.has(rawPath)) {
      const source = await readJSON(rawPath, 16 * 1024 * 1024);
      totalBytes += source.byteLength;
      check(totalBytes <= 64 * 1024 * 1024, 'Raw experiment inputs exceed 64 MiB.');
      cache.set(rawPath, source);
    }
    sources.push(cache.get(rawPath));
  }
  const summary = { ...summarizeExperiment(manifest.report, sources), manifest: { path: filename, sha256: manifest.sha256 } };
  const data = JSON.stringify(summary, null, 2) + '\n';
  if (output) {
    const handle = await open(output, constants.O_WRONLY | constants.O_CREAT | constants.O_EXCL | constants.O_NOFOLLOW, 0o600);
    try { await handle.writeFile(data); await handle.sync(); }
    finally { await handle.close(); }
  }
  return data;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const [input, output, ...extra] = process.argv.slice(2);
  if (!input || input.startsWith('--') || extra.length) {
    console.error('Usage: npm run evaluate -- manifest.json [new-summary.json]');
    process.exitCode = 2;
  } else {
    try { process.stdout.write(await evaluateFile(input, output)); }
    catch (error) { console.error(`Evaluation failed: ${error.message}`); process.exitCode = 1; }
  }
}
