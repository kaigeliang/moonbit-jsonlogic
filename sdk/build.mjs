import {execFileSync} from 'node:child_process';
import {copyFile, mkdir} from 'node:fs/promises';
import {fileURLToPath} from 'node:url';
import path from 'node:path';
const root = fileURLToPath(new URL('../', import.meta.url));
const moon = process.env.MOON ?? 'moon';
for (const target of ['js', 'wasm-gc']) {
  execFileSync(moon, ['build', 'src/interop', '--release', '--deny-warn', '--target', target,
    '--target-dir', 'output/sdk-build'], {cwd: root, stdio: 'inherit'});
}
await mkdir(path.join(root, 'output/sdk'), {recursive: true});
for (const [target, extension, destination] of [['js', 'js', 'interop.mjs'], ['wasm-gc', 'wasm', 'interop.wasm']]) {
  await copyFile(path.join(root, `output/sdk-build/${target}/release/build/kaigeliang/jsonlogic/interop/interop.${extension}`),
    path.join(root, 'output/sdk', destination));
}
console.log('Compiled SDK modules: output/sdk/interop.mjs and output/sdk/interop.wasm');
