import '../../sdk/build.mjs';
import {build} from 'esbuild';
import {fileURLToPath} from 'node:url';
const root = fileURLToPath(new URL('../../', import.meta.url));
await build({entryPoints: [`${root}/examples/browser/app.mjs`], bundle: true, format: 'esm',
  define: {global: 'globalThis'},
  platform: 'browser', outfile: `${root}/output/browser/app.mjs`, sourcemap: true,
  external: ['/sdk/index.mjs', '/sdk/formio.mjs'], logLevel: 'info'});
