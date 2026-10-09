#!/usr/bin/env node
import assert from 'node:assert/strict';
import {readFile, writeFile, mkdir} from 'node:fs/promises';
import {JSDOM} from 'jsdom';
import {createRequire} from 'node:module';
import {createJsEvaluator, createWasmGcEvaluator} from '../sdk/index.mjs';
import {installFormioJsonLogic, validateFormioSchema} from '../sdk/formio.mjs';
import {runFormioScenarios} from '../examples/browser/scenarios.mjs';
const reference = createRequire(import.meta.url)('../third_party/json-logic-js/logic.js');
const dom = new JSDOM('<!doctype html><html><body><div id="form"></div></body></html>', {
  url: 'http://localhost/', pretendToBeVisual: true,
});
const window = dom.window;
for (const key of ['window', 'document', 'navigator', 'location', 'self', 'HTMLElement', 'HTMLInputElement',
  'Element', 'Node', 'NodeList', 'HTMLCollection', 'DocumentFragment', 'Event', 'CustomEvent', 'MouseEvent', 'KeyboardEvent',
  'MutationObserver', 'DOMParser', 'HTMLCanvasElement', 'getComputedStyle']) {
  Object.defineProperty(globalThis, key, {value: key === 'self' ? window : window[key], configurable: true});
}
globalThis.requestAnimationFrame = window.requestAnimationFrame.bind(window);
globalThis.cancelAnimationFrame = window.cancelAnimationFrame.bind(window);
window.matchMedia ??= () => ({matches: false, addListener() {}, removeListener() {}});
globalThis.matchMedia = window.matchMedia;
globalThis.innerWidth = window.innerWidth;
const {Formio} = await import('@formio/js/form');
const {jsonLogic} = await import('@formio/core/utils');
const schema = JSON.parse(await readFile(new URL('../examples/browser/form.json', import.meta.url), 'utf8'));
assert.equal(validateFormioSchema(schema).length, 3);
const layouts = {components: [
  {type: 'columns', key: 'columns', columns: [{components: [schema.components[3]]}]},
  {type: 'table', key: 'table', rows: [[{components: [schema.components[4]]}]]},
  {type: 'panel', key: 'panel', components: [schema.components[5]],
    defaultValue: {type: 'textfield', key: 'literal', customConditional: 'opaque data'},
    metadata: {type: 'textfield', key: 'literal', calculateValue: {_sum: [1]}}},
]};
assert.deepEqual(validateFormioSchema(layouts).map(row => row.purpose), ['calculation', 'condition', 'validation']);
for (const setting of ['condition', 'calculation', 'validation']) {
  const invalid = structuredClone(schema);
  if (setting === 'condition') invalid.components[4].conditional.json = {_sum: [1, 2]};
  if (setting === 'calculation') invalid.components[3].calculateValue = {getDate: 'now'};
  if (setting === 'validation') invalid.components[5].validate.json = {if: [true, true, {_sum: [1]}]};
  assert.throws(() => validateFormioSchema(invalid), error => error.kind === 'invalid_rule');
}
const cyclic = {components: []}; cyclic.self = cyclic;
const accessor = {components: []}; Object.defineProperty(accessor, 'boom', {enumerable: true, get() { throw new Error('getter must not run'); }});
const huge = {components: new Array(100001)};
let nested = {}; for (let i = 0; i < 258; i++) nested = {next: nested};
for (const invalid of [cyclic, accessor, huge, {components: [], nested}, []]) {
  assert.throws(() => validateFormioSchema(invalid), error => error instanceof Error && error.name === 'JsonLogicError');
}
const evaluators = [await createJsEvaluator(), await createWasmGcEvaluator(await readFile(new URL('../output/sdk/interop.wasm', import.meta.url)))];
const reports = [];
const observations = [];
for (const evaluator of evaluators) {
  const previous = jsonLogic.apply;
  const hook = installFormioJsonLogic(jsonLogic, evaluator, schema, {onEvaluation(event) {
    assert.equal(event.result.ok, true, 'Form.io rule must produce a successful SDK result');
    assert.deepEqual(event.result.value, reference.apply(event.rule, event.data),
      'actual renderer rule and context must match pinned json-logic-js');
    observations.push(structuredClone({...event, source: 'actual-formio-renderer-jsdom'}));
  }});
  const form = await Formio.createForm(document.querySelector('#form'), structuredClone(schema), {noAlerts: true});
  try {
    const rows = await runFormioScenarios(form, hook);
    assert.ok(rows.every(row => row.passed), JSON.stringify(rows, null, 2));
    assert.ok(hook.calls >= 3);
    hook.assertHealthy();
    const categories = new Set(observations.filter(row => row.backend === evaluator.backend).map(row =>
      hook.rules.find(item => JSON.stringify(item.rule) === JSON.stringify(row.rule))?.purpose));
    assert.deepEqual([...categories].sort(), ['calculation', 'condition', 'validation']);
    assert.throws(() => assert.equal(rows[0].actual.total, rows[0].expected.total + 1));
    reports.push({backend: evaluator.backend, renderer: '@formio/js@5.6.1', environment: 'jsdom@26.1.0',
      rows, calls: hook.calls, purposes: [...categories].sort(), negativeControl: true,
      ruleAccessorAndToJsonRejected: true, nestedLayoutAndOpaqueDataPreflight: true, passed: true});
  } finally {
    await form.destroy();
    hook.restore();
    assert.equal(jsonLogic.apply, previous, 'hook restores actual upstream apply function');
  }
  // Form.io may swallow rule errors. Health gate must retain and reject the diagnostic.
  const broken = installFormioJsonLogic(jsonLogic, evaluator, schema, {evaluation: {maxSteps: 1}});
  assert.throws(() => jsonLogic.apply(schema.components[3].calculateValue, {data: {quantity: 2, price: 3}}));
  assert.throws(() => broken.assertHealthy(), error => error.kind === 'limit_exceeded');
  broken.restore();
  const guarded = installFormioJsonLogic(jsonLogic, evaluator, schema);
  const hugeData = new Array(100001);
  assert.throws(() => jsonLogic.apply(schema.components[3].calculateValue, {data: hugeData}));
  assert.throws(() => guarded.assertHealthy());
  guarded.restore();
  for (const property of ['getter', 'toJSON']) {
    let invoked = false;
    const hostile = structuredClone(schema.components[3].calculateValue);
    if (property === 'getter') Object.defineProperty(hostile, '*', {enumerable: true,
      get() { invoked = true; return [1, 2]; }});
    else hostile.toJSON = () => { invoked = true; return schema.components[3].calculateValue; };
    const strict = installFormioJsonLogic(jsonLogic, evaluator, schema);
    try {
      assert.throws(() => jsonLogic.apply(hostile, {data: {quantity: 2, price: 3}}), error => error.kind === 'invalid_input');
      assert.equal(invoked, false, `${property} must not execute before preflight rejection`);
      assert.equal(strict.calls, 0);
      assert.throws(() => strict.assertHealthy(), error => error.kind === 'invalid_input');
    } finally { strict.restore(); }
  }
  console.log(`${evaluator.backend}: three actual Form.io renderer scenarios passed; hook restoration and error gate passed`);
}
await mkdir(new URL('../output/sdk', import.meta.url), {recursive: true});
await writeFile(new URL('../output/sdk/formio-report.json', import.meta.url), JSON.stringify({reports}, null, 2) + '\n');
await writeFile(new URL('../output/sdk/formio-observations.json', import.meta.url), JSON.stringify({
  renderer: '@formio/js@5.6.1', environment: 'jsdom@26.1.0', observations,
}, null, 2) + '\n');
await writeFile(new URL('../output/sdk/formio-native-input.json', import.meta.url), JSON.stringify({
  rules: observations.map((row, i) => ({id: `formio/${row.backend}/${i}`, rule: row.rule})),
  records: observations.map((row, i) => ({id: `formio/${row.backend}/${i}`, data: row.data})),
  observations,
}, null, 2) + '\n');
window.close();
