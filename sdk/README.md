# MoonBit JSONLogic SDK

This prebuilt SDK includes the MoonBit evaluator compiled to JavaScript and Wasm GC,
strict JSON loaders, TypeScript declarations and the Form.io adapter. No runtime npm
dependencies or MoonBit compiler are needed by the consuming application.

Build the tarball in the source repository with `npm ci && npm run bundle:sdk`, then
install the resulting `output/sdk-dist/kaigeliang-jsonlogic-sdk-VERSION.tgz` using
`npm install /absolute/path/to/kaigeliang-jsonlogic-sdk-VERSION.tgz`. This is a local
distribution, not a published npm registry package. CI also uploads the tarball.

```js
import {createJsEvaluator} from '@kaigeliang/jsonlogic-sdk';
const js = await createJsEvaluator();
console.log(js.apply({'>=': [{var: 'age'}, 18]}, {age: 22}));
```

Node.js 24+ is required for Wasm GC with JS string builtins:

```js
import {readFile} from 'node:fs/promises';
import {createWasmGcEvaluator} from '@kaigeliang/jsonlogic-sdk';
const wasm = await createWasmGcEvaluator(await readFile(
  new URL(import.meta.resolve('@kaigeliang/jsonlogic-sdk/wasm'))));
console.log(wasm.apply({var: 'amount'}, {amount: 12.5}));
```

For browsers, serve both `sdk/` and `output/sdk/` preserving their relative paths,
or provide explicit compiled-module URLs to the loaders. Wasm GC needs a compatible
modern browser. It reports load errors rather than falling back to JavaScript.

Import `installFormioJsonLogic` and `validateFormioSchema` from
`@kaigeliang/jsonlogic-sdk/formio`. The application supplies its own Form.io renderer.
Only preflighted standard JSONLogic conditions, calculations and validation are
supported. Use one active hook per JS context and call `hook.assertHealthy()` before
accepting a submission; destroy the form before `hook.restore()`.

The SDK rejects non-JSON values, accessors, cycles and unbounded inputs. Evaluation
returns structured errors and captures logs; `apply` throws on failure. Defaults:
100000 evaluation steps and depth 128. See the source repository's
[SDK contract](https://github.com/kaigeliang/moonbit-jsonlogic/blob/main/docs/sdk-formio.md)
for complete limits and compatibility boundaries.

Project code and JSONLogic port: MIT; the JSONLogic semantics originate in Jeremy
Wadhams's json-logic-js. Compiled modules include MoonBit core code under Apache-2.0.
All bundled licenses and MoonBit core notices are preserved in `licenses/`.
