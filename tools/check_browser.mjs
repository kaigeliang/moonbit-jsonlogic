#!/usr/bin/env node
/** Run the CLI-first browser regression in an isolated, disposable session. */
import {execFileSync, spawn} from 'node:child_process';
import {mkdir, writeFile} from 'node:fs/promises';
import {fileURLToPath} from 'node:url';
import path from 'node:path';
import net from 'node:net';

const root = fileURLToPath(new URL('../', import.meta.url));
const output = path.join(root, 'output/playwright');
await mkdir(output, {recursive: true});
// Allocate a separate local port; do not stop or replace the interactive demo.
const reservation = net.createServer();
await new Promise(resolve => reservation.listen(0, '127.0.0.1', resolve));
const port = reservation.address().port;
await new Promise(resolve => reservation.close(resolve));
const server = spawn(process.execPath, ['examples/browser/serve.mjs'], {cwd: root,
  env: {...process.env, PORT: String(port)}, stdio: ['ignore', 'pipe', 'pipe']});
const session = `jsonlogic-check-${process.pid}`;
const cli = path.join(root, 'node_modules/.bin/playwright-cli');
function run(args) {
  const result = execFileSync(cli, [`-s=${session}`, ...args], {cwd: root, encoding: 'utf8', timeout: 120000});
  // Some CLI command errors are returned in text instead of a nonzero exit.
  if (/^### Error/m.test(result)) throw new Error(result);
  return result;
}
try {
  await new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('demo server did not start')), 10000);
    server.stdout.once('data', () => { clearTimeout(timer); resolve(); });
    server.once('exit', code => { clearTimeout(timer); reject(new Error(`demo server exited ${code}`)); });
  });
  const config = path.join(output, 'cli.config.json');
  await writeFile(config, JSON.stringify({browser: {browserName: 'chromium',
    launchOptions: {channel: 'chromium', headless: true}, contextOptions: {viewport: {width: 1100, height: 1000}}}}));
  run(['open', `http://127.0.0.1:${port}/`, `--config=${config}`]);
  run(['snapshot']);
  const result = run(['run-code', '--filename=tools/browser-check.cjs']);
  await writeFile(path.join(output, 'browser-cli.log'), result);
  const match = result.match(/### Result\s*\n([\s\S]*?)(?=\n### |$)/);
  if (!match) throw new Error(`CLI did not return a browser report: ${result}`);
  const report = JSON.parse(match[1]);
  if (report.passed !== true || report.rows.length !== 6 || !report.submissionPreservedAcrossBackends ||
      !report.submissionPreservedAfterSelfCheck) throw new Error('incomplete browser report');
  await writeFile(path.join(output, 'browser-report.json'), JSON.stringify(report, null, 2) + '\n');
  console.log('Chromium: 6 actual input scenarios, backend switches and self-check input preservation passed; no browser errors');
} finally {
  try { run(['close']); } catch {}
  server.kill('SIGTERM');
}
