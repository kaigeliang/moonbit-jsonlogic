#!/usr/bin/env node
import assert from 'node:assert/strict';
import {readFile, writeFile, mkdir} from 'node:fs/promises';
import {createRequire} from 'node:module';
import {createJsEvaluator, createWasmGcEvaluator} from '../sdk/index.mjs';
const require = createRequire(import.meta.url);
const reference = require('../third_party/json-logic-js/logic.js');
const official = JSON.parse(await readFile(new URL('../third_party/json-logic-js/tests.json', import.meta.url), 'utf8')).filter(Array.isArray);
const edge = JSON.parse(await readFile(new URL('../tests/edge_cases.json', import.meta.url), 'utf8'));
const fixtures = [...official.map(([rule, data, expected], index) => ({id: `official/${index}`, rule, data, expected})),
  ...edge.map(({id, rule, data}) => ({id, rule, data, expected: reference.apply(rule, data)}))];
const evaluators = [await createJsEvaluator(), await createWasmGcEvaluator(await readFile(new URL('../output/sdk/interop.wasm', import.meta.url)))];
const reports = [];
for (const evaluator of evaluators) {
  for (const {id, rule, data, expected} of fixtures) {
    assert.deepEqual(reference.apply(rule, data), expected, `${id}: reference changed`);
    const actual = evaluator.evaluate(rule, data);
    assert.equal(actual.ok, true, `${evaluator.backend}/${id}: ${JSON.stringify(actual)}`);
    assert.deepEqual(actual.value, expected, `${evaluator.backend}/${id}`);
    assert.deepEqual(evaluator.apply(rule, data), expected, `${evaluator.backend}/${id}/apply`);
  }
  let rejected = 0;
  const sparse = new Array(1);
  const cycle = {}; cycle.self = cycle;
  const accessor = {}; Object.defineProperty(accessor, 'secret', {enumerable: true, get() { throw new Error('getter executed'); }});
  const symbol = {}; symbol[Symbol('hidden')] = 1;
  const hidden = {}; Object.defineProperty(hidden, 'secret', {value: 1});
  for (const value of [undefined, NaN, Infinity, 1n, () => 1, Symbol('x'), new Date(), new Map(),
    new Set(), /x/, new Uint8Array([1]), sparse, cycle, accessor, symbol, hidden, {x: undefined}, [undefined]]) {
    const result = evaluator.evaluate({var: ''}, value);
    assert.equal(result.ok, false);
    assert.equal(result.error.kind, 'invalid_input');
    rejected++;
  }
  const checks = [
    [evaluator.evaluateJson('{', '{}'), 'invalid_input'],
    [evaluator.evaluateJson('{}', 'null', {surprise: true}), 'invalid_input'],
    [evaluator.evaluate(true, {}, {maxSteps: 0}), 'invalid_input'],
    [evaluator.evaluate(true, {}, {maxSteps: 1.5}), 'invalid_input'],
    [evaluator.evaluate(true, {}, {maxDepth: 257}), 'invalid_input'],
    [evaluator.evaluate({'+': [1, 2]}, {}, {maxSteps: 1}), 'limit_exceeded'],
    [evaluator.evaluate({var: 'x'}, {x: {x: {x: 1}}}, {maxDepth: 1}), 'limit_exceeded'],
    [evaluator.evaluate({'/': [1, 0]}, {}), 'non_finite_number'],
    [evaluator.evaluate({'unknown': []}, {}), 'invalid_rule'],
    [evaluator.evaluate('\ud800', {}), 'invalid_input'],
    [evaluator.evaluateJson('"' + 'x'.repeat(2097152) + '"', '{}'), 'invalid_input'],
  ];
  for (const [result, kind] of checks) { assert.equal(result.ok, false); assert.equal(result.error.kind, kind); }
  const logged = evaluator.evaluate({log: {var: 'amount'}}, {amount: 12.5});
  assert.deepEqual(logged.logs, [12.5]);
  assert.equal(logged.value, 12.5);
  assert.throws(() => evaluator.apply({bad: []}, {}), error => error.kind === 'invalid_rule');
  const first = evaluator.evaluate(fixtures[0].rule, fixtures[0].data);
  assert.throws(() => assert.deepEqual(first.value, {deliberateMismatch: true}));
  reports.push({backend: evaluator.backend, fixtures: fixtures.length, hostValueRejections: rejected,
    typedErrorChecks: checks.length, capturedLogCheck: true, negativeControl: true, passed: true});
  console.log(`${evaluator.backend}: ${fixtures.length} fixtures, ${rejected} host value rejections, ${checks.length} typed error checks passed`);
}
await mkdir(new URL('../output/sdk', import.meta.url), {recursive: true});
await writeFile(new URL('../output/sdk/report.json', import.meta.url), JSON.stringify({suite: 'sdk-jsonlogic-2.0.5', reports}, null, 2) + '\n');
