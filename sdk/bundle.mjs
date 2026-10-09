/** Build a self-contained local npm tarball; never publishes to a registry. */
import './build.mjs';
import {execFileSync} from 'node:child_process';
import {copyFile, mkdir, readFile, rm, writeFile} from 'node:fs/promises';
import {homedir} from 'node:os';
import {fileURLToPath} from 'node:url';
import path from 'node:path';

const root = fileURLToPath(new URL('../', import.meta.url));
const directory = path.join(root, 'output/sdk-dist');
const version = (await readFile(path.join(root, 'moon.mod'), 'utf8')).match(/^version = "([^"]+)"/m)[1];
await rm(directory, {recursive: true, force: true});
for (const folder of ['sdk', 'output/sdk', 'licenses']) await mkdir(path.join(directory, folder), {recursive: true});
for (const file of ['index.mjs', 'index.d.mts', 'formio.mjs', 'formio.d.mts']) {
  await copyFile(path.join(root, 'sdk', file), path.join(directory, 'sdk', file));
}
for (const file of ['interop.mjs', 'interop.wasm']) {
  await copyFile(path.join(root, 'output/sdk', file), path.join(directory, 'output/sdk', file));
}
await copyFile(path.join(root, 'LICENSE'), path.join(directory, 'LICENSE'));
await copyFile(path.join(root, 'third_party/json-logic-js/LICENSE'), path.join(directory, 'licenses/json-logic-js-MIT.txt'));
const core = process.env.MOON_CORE ?? path.join(process.env.MOON_HOME ?? path.join(homedir(), '.moon'), 'lib/core');
for (const file of ['LICENSE', 'NOTICE']) {
  await copyFile(path.join(core, file), path.join(directory, 'licenses', `moonbit-core-${file}.txt`));
}
await copyFile(path.join(root, 'sdk/README.md'), path.join(directory, 'README.md'));
const manifest = {
  name: '@kaigeliang/jsonlogic-sdk', version, description: 'MoonBit JSONLogic JS and Wasm GC evaluators with Form.io integration',
  type: 'module', license: 'MIT', engines: {node: '>=24'},
  repository: {type: 'git', url: 'https://github.com/kaigeliang/moonbit-jsonlogic.git'},
  exports: {
    '.': {types: './sdk/index.d.mts', import: './sdk/index.mjs'},
    './formio': {types: './sdk/formio.d.mts', import: './sdk/formio.mjs'},
    './wasm': './output/sdk/interop.wasm', './module': './output/sdk/interop.mjs',
  },
  files: ['sdk/', 'output/sdk/', 'licenses/', 'LICENSE', 'README.md'],
};
await writeFile(path.join(directory, 'package.json'), JSON.stringify(manifest, null, 2) + '\n');
const [packed] = JSON.parse(execFileSync('npm', ['pack', '--json', '--ignore-scripts', '--pack-destination', directory],
  {cwd: directory, encoding: 'utf8'}));
await writeFile(path.join(directory, 'pack.json'), JSON.stringify(packed, null, 2) + '\n');
console.log(`Relocatable SDK: output/sdk-dist/${packed.filename} (${packed.entryCount} files)`);
