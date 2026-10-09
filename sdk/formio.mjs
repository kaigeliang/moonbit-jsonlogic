import {JsonLogicError, serializeJson} from './index.mjs';

// Form.io integration deliberately excludes host-specific operations and collection scope.
const OPERATORS = new Set(['var', 'if', '?:', 'and', 'or', '!', '!!', '==', '!=', '===', '!==',
  '>', '>=', '<', '<=', '+', '-', '*', '/', '%', 'min', 'max', 'cat', 'substr', 'in', 'merge',
  'missing', 'missing_some']);
const fail = (message, path = '') => { throw new JsonLogicError({kind: 'invalid_rule', path, message}); };
const child = (path, key) => `${path}/${String(key).replaceAll('~', '~0').replaceAll('/', '~1')}`;

function checkRule(rule, path = '') {
  if (Array.isArray(rule)) return rule.forEach((value, i) => checkRule(value, child(path, i)));
  if (!rule || typeof rule !== 'object') return;
  const keys = Object.keys(rule);
  if (keys.length !== 1) return; // JSONLogic object literal, not an operation.
  const operator = keys[0];
  if (!OPERATORS.has(operator)) fail(`unsupported Form.io JSONLogic operation: ${operator}`, path);
  const args = rule[operator];
  if (operator === 'var') {
    const name = Array.isArray(args) ? args[0] : args;
    if (typeof name !== 'string' || !/^(data(?:\.|$)|row(?:\.|$)|input$|value$)/.test(name)) {
      fail('Form.io var must be a static data.*, row.*, input or value reference', path);
    }
  }
  checkRule(args, child(path, operator));
}

/** Collect and preflight the three supported JSONLogic settings before rendering. */
export function validateFormioSchema(schema) {
  serializeJson(schema); // Bounds nodes/depth/text and rejects cycles, accessors and host values.
  if (!schema || Array.isArray(schema) || typeof schema !== 'object' || !Array.isArray(schema.components)) {
    fail('Form.io schema must be an object with a components array');
  }
  const rules = [];
  function walk(value, path) {
    if (Array.isArray(value)) return value.forEach((item, i) => walk(item, child(path, i)));
    if (!value || typeof value !== 'object') return;
    if (typeof value.type === 'string' && typeof value.key === 'string') {
      if (value.customConditional || value.customDefaultValue || value.logic?.length || value.validate?.custom) {
        fail('only standard JSONLogic conditions, calculations and validation are supported', path);
      }
      for (const [purpose, rule, suffix] of [
        ['condition', value.conditional?.json, '/conditional/json'],
        ['calculation', value.calculateValue, '/calculateValue'],
        ['validation', value.validate?.json, '/validate/json'],
      ]) {
        if (rule === undefined || rule === null || rule === '') continue;
        if (typeof rule !== 'object') fail('JSONLogic configuration must be a JSON object or array', path + suffix);
        checkRule(rule, path + suffix);
        rules.push({component: value.key, purpose, rule, path: path + suffix});
      }
    }
    // Form.io layout containers nest components through these three properties.
    // Defaults, metadata and rule literals are data, even when they contain type/key.
    for (const key of ['components', 'columns', 'rows']) {
      if (Array.isArray(value[key])) walk(value[key], child(path, key));
    }
  }
  walk(schema, '');
  if (!rules.length) fail('form schema contains no supported JSONLogic rules');
  return rules;
}

/** Form.io empty fields are undefined: omit object fields, map empty array slots to null.
 * Other non-JSON values remain errors. Do not project component/instance/function objects.
 */
function submissionValue(value, state, depth = 0) {
  if (--state.remaining < 0 || depth > 128) fail('Form.io submission traversal limit exceeded');
  if (value === undefined) return undefined;
  if (typeof value === 'string' && value.length > 2097152) fail('Form.io submission string size limit exceeded');
  if (value === null || typeof value === 'string' || typeof value === 'boolean' ||
      typeof value === 'number' && Number.isFinite(value)) return value;
  if (typeof value !== 'object' || !Array.isArray(value) &&
      Object.getPrototypeOf(value) !== Object.prototype && Object.getPrototypeOf(value) !== null) {
    fail('Form.io submission contains a non-JSON value');
  }
  if (Array.isArray(value) && value.length > 100000) fail('Form.io submission array length limit exceeded');
  if (state.active.has(value)) fail('Form.io submission contains a cycle');
  state.active.add(value);
  const result = Array.isArray(value) ? [] : Object.create(null);
  for (const key of Reflect.ownKeys(value)) {
    if (Array.isArray(value) && key === 'length') continue;
    const descriptor = Object.getOwnPropertyDescriptor(value, key);
    if (typeof key !== 'string' || !descriptor.enumerable || !Object.hasOwn(descriptor, 'value')) {
      fail('Form.io submission properties must be enumerable data properties');
    }
    if (Array.isArray(value) && (!/^(0|[1-9][0-9]*)$/.test(key) || Number(key) >= value.length)) {
      fail('Form.io submission array has a non-index property');
    }
    const item = submissionValue(descriptor.value, state, depth + 1);
    if (item !== undefined) result[key] = item;
    else if (Array.isArray(value)) result[key] = null;
  }
  if (Array.isArray(value)) {
    result.length = value.length;
    for (let i = 0; i < result.length; i++) if (!Object.hasOwn(result, i)) result[i] = null;
  }
  state.active.delete(value);
  return result;
}

/** Hook the actual shared @formio/core jsonLogic object; call restore after destroying forms.
 * No fallback to json-logic-js. Only preflighted rule identities (including schema clones) run.
 */
export function installFormioJsonLogic(jsonLogic, evaluator, schema, options = {}) {
  const rules = validateFormioSchema(schema);
  const allowed = new Set(rules.map(({rule}) => serializeJson(rule)));
  const previous = jsonLogic.apply;
  const diagnostics = [];
  let calls = 0;
  function replacement(rule, context = {}) {
    try {
      if (!allowed.has(serializeJson(rule))) fail('JSONLogic rule was not preflighted in this form schema');
      const data = {};
      const state = {remaining: 100000, active: new WeakSet()};
      for (const key of ['data', 'row', 'input', 'value']) {
        const descriptor = Object.getOwnPropertyDescriptor(context, key);
        if (descriptor && !Object.hasOwn(descriptor, 'value')) fail('Form.io evaluation context contains an accessor');
        const item = submissionValue(descriptor?.value, state);
        if (item !== undefined) data[key] = item;
      }
      const result = evaluator.evaluate(rule, data, options.evaluation);
      calls++;
      options.onEvaluation?.({rule, data, result, backend: evaluator.backend});
      if (!result.ok) throw new JsonLogicError(result.error);
      return result.value;
    } catch (error) {
      if (diagnostics.length < 1000) diagnostics.push({kind: error.kind ?? 'invalid_input', path: error.path ?? '', message: error.message});
      throw error;
    }
  }
  jsonLogic.apply = replacement;
  return Object.freeze({
    rules,
    get calls() { return calls; },
    get diagnostics() { return diagnostics.slice(); },
    assertHealthy() {
      if (diagnostics.length) throw new JsonLogicError(diagnostics[0]);
    },
    restore() {
      if (jsonLogic.apply !== replacement) throw new Error('Form.io hook changed since installation');
      jsonLogic.apply = previous;
    },
  });
}
