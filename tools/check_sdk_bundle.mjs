#!/usr/bin/env node
/** Install outside the checkout, exercising package exports and both compiled assets. */
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {mkdtemp, readFile, writeFile, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {fileURLToPath} from 'node:url';
import path from 'node:path';
import {createHash} from 'node:crypto';
import {createRequire} from 'node:module';

const root = fileURLToPath(new URL('../', import.meta.url));
const distribution = path.join(root, 'output/sdk-dist');
const pack = JSON.parse(await readFile(path.join(distribution, 'pack.json'), 'utf8'));
const manifest = JSON.parse(await readFile(path.join(distribution, 'package.json'), 'utf8'));
const expectedFiles = ['LICENSE', 'README.md', 'package.json',
  'sdk/index.mjs', 'sdk/index.d.mts', 'sdk/formio.mjs', 'sdk/formio.d.mts',
  'output/sdk/interop.mjs', 'output/sdk/interop.wasm',
  'licenses/json-logic-js-MIT.txt', 'licenses/moonbit-core-LICENSE.txt', 'licenses/moonbit-core-NOTICE.txt'];
assert.deepEqual(pack.files.map(file => file.path).sort(), expectedFiles.sort(), 'only distributable files are packed');
assert.equal(manifest.dependencies, undefined, 'consumer must need no runtime npm dependencies');
assert.equal(manifest.scripts, undefined, 'installation must not run a build');
const reference = createRequire(import.meta.url)('../third_party/json-logic-js/logic.js');
const official = JSON.parse(await readFile(path.join(root, 'third_party/json-logic-js/tests.json'), 'utf8')).filter(Array.isArray);
const edge = JSON.parse(await readFile(path.join(root, 'tests/edge_cases.json'), 'utf8'));
const fixtures = [...official.map(([rule, data, expected], index) => ({id: `official/${index}`, rule, data, expected})),
  ...edge.map(({id, rule, data}) => ({id, rule, data, expected: reference.apply(rule, data)}))];
const app = await mkdtemp(path.join(tmpdir(), 'jsonlogic-sdk-consumer-'));
try {
  await writeFile(path.join(app, 'package.json'), JSON.stringify({private: true, type: 'module'}));
  execFileSync('npm', ['install', '--ignore-scripts', '--no-audit', '--no-fund', '--offline', path.join(distribution, pack.filename)],
    {cwd: app, stdio: 'pipe'});
  const installed = path.join(app, 'node_modules/@kaigeliang/jsonlogic-sdk');
  for (const file of expectedFiles) {
    assert.deepEqual(await readFile(path.join(installed, file)), await readFile(path.join(distribution, file)), `installed ${file}`);
  }
  await writeFile(path.join(app, 'fixtures.json'), JSON.stringify(fixtures));
  await writeFile(path.join(app, 'consumer.mjs'), `
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {createJsEvaluator, createWasmGcEvaluator} from '@kaigeliang/jsonlogic-sdk';
import {installFormioJsonLogic} from '@kaigeliang/jsonlogic-sdk/formio';
const fixtures = JSON.parse(await readFile(new URL('./fixtures.json', import.meta.url)));
const reports = [];
for (const evaluator of [await createJsEvaluator(), await createWasmGcEvaluator(
  await readFile(new URL(import.meta.resolve('@kaigeliang/jsonlogic-sdk/wasm'))))]) {
  for (const {id, rule, data, expected} of fixtures) assert.deepEqual(evaluator.apply(rule, data), expected, id);
  assert.equal(evaluator.evaluate({'+': [1, 2]}, {}, {maxSteps: 1}).error.kind, 'limit_exceeded');
  assert.deepEqual(evaluator.evaluate({log: 12.5}, {}).logs, [12.5]);
  const rule = {'===': [{var: 'data.code'}, 'MOON']};
  const host = {apply: () => false};
  const previous = host.apply;
  const hook = installFormioJsonLogic(host, evaluator, {components: [{type: 'textfield', key: 'code', validate: {json: rule}}]});
  assert.equal(host.apply(structuredClone(rule), {data: {code: 'MOON'}}), true);
  hook.assertHealthy(); hook.restore(); assert.equal(host.apply, previous);
  reports.push({backend: evaluator.backend, fixtures: fixtures.length, formioExport: true, passed: true});
}
console.log(JSON.stringify(reports));
`);
  const reports = JSON.parse(execFileSync(process.execPath, ['consumer.mjs'], {cwd: app, encoding: 'utf8'}));
  const declarations = (await readFile(path.join(root, 'tests/sdk_consumer.mts'), 'utf8'))
    .replaceAll('../sdk/index.mjs', '@kaigeliang/jsonlogic-sdk').replaceAll('../sdk/formio.mjs', '@kaigeliang/jsonlogic-sdk/formio');
  await writeFile(path.join(app, 'consumer.mts'), declarations);
  execFileSync(path.join(root, 'node_modules/.bin/tsc'), ['--strict', '--noEmit', '--target', 'ES2022',
    '--module', 'NodeNext', '--moduleResolution', 'NodeNext', path.join(app, 'consumer.mts')], {cwd: app, stdio: 'pipe'});
  const sha256 = createHash('sha256').update(await readFile(path.join(distribution, pack.filename))).digest('hex');
  await writeFile(path.join(distribution, 'consumer-report.json'), JSON.stringify({
    name: manifest.name, version: manifest.version, tarball: pack.filename, sha256,
    installedOutsideRepository: true, offlineInstall: true, files: expectedFiles, types: true, reports, passed: true,
  }, null, 2) + '\n');
  console.log(`SDK tarball: offline external install, checked exports/types, JS/Wasm GC ${fixtures.length} fixtures each passed`);
} finally { await rm(app, {recursive: true, force: true}); }
