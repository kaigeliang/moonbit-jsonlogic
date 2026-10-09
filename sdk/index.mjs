/** JSON-text boundary around the compiled MoonBit interpreter. */
const MAX_TEXT_UNITS = 2097152;
const pointer = (path, key) => `${path}/${String(key).replaceAll('~', '~0').replaceAll('/', '~1')}`;

export class JsonLogicError extends Error {
  constructor(error) {
    super(error.message);
    this.name = 'JsonLogicError';
    this.kind = error.kind;
    this.path = error.path;
  }
}
const invalid = (message, path = '') => ({ok: false, error: {kind: 'invalid_input', path, message}});

/** Do not let JSON.stringify silently erase or coerce non-JSON host values. */
function jsonText(value) {
  const active = new WeakSet();
  let visits = 0;
  function visit(item, path, depth) {
    if (++visits > 100000 || depth > 256) throw new JsonLogicError(invalid('host JSON traversal limit exceeded', path).error);
    if (typeof item === 'string' && item.length > MAX_TEXT_UNITS) throw new JsonLogicError(invalid('JSON string exceeds size limit', path).error);
    if (item === null || typeof item === 'string' || typeof item === 'boolean') return;
    if (typeof item === 'number' && Number.isFinite(item)) return;
    if (typeof item !== 'object') throw new JsonLogicError(invalid('value is not a JSON value', path).error);
    const proto = Object.getPrototypeOf(item);
    if (Array.isArray(item) && item.length > 100000) throw new JsonLogicError(invalid('host JSON array limit exceeded', path).error);
    if (!Array.isArray(item) && proto !== Object.prototype && proto !== null) {
      throw new JsonLogicError(invalid('only plain JSON objects and arrays are accepted', path).error);
    }
    if (active.has(item)) throw new JsonLogicError(invalid('cyclic JSON value', path).error);
    active.add(item);
    const keys = Reflect.ownKeys(item);
    for (const key of keys) {
      if (Array.isArray(item) && key === 'length') continue;
      const descriptor = Object.getOwnPropertyDescriptor(item, key);
      if (typeof key !== 'string' || !descriptor.enumerable || !Object.hasOwn(descriptor, 'value')) {
        throw new JsonLogicError(invalid('JSON properties must be enumerable data properties', path).error);
      }
      if (Array.isArray(item) && (!/^(0|[1-9][0-9]*)$/.test(key) || Number(key) >= item.length)) {
        throw new JsonLogicError(invalid('array has a non-index property', path).error);
      }
      visit(descriptor.value, pointer(path, key), depth + 1);
    }
    if (Array.isArray(item) && keys.length !== item.length + 1) {
      throw new JsonLogicError(invalid('sparse arrays are not JSON arrays', path).error);
    }
    active.delete(item);
  }
  visit(value, '', 0);
  const text = JSON.stringify(value);
  if (text.length > MAX_TEXT_UNITS) throw new JsonLogicError(invalid('JSON document exceeds size limit').error);
  return text;
}

/** Strict JSON serialization, shared with the Form.io schema preflight. */
export function serializeJson(value) { return jsonText(value); }

/** Wrap a compiled module. This low-level constructor does not select a backend. */
export function createEvaluator(exports, backend) {
  if (typeof exports?.evaluate_json !== 'function') throw new TypeError('compiled module has no evaluate_json export');
  function evaluateJson(rule, data, options = {}) {
    try {
      if (typeof rule !== 'string' || typeof data !== 'string') return invalid('evaluateJson requires JSON text strings');
      if (rule.length > MAX_TEXT_UNITS || data.length > MAX_TEXT_UNITS) return invalid('JSON document exceeds size limit');
      const result = JSON.parse(exports.evaluate_json(rule, data, jsonText(options)));
      if (typeof result?.ok !== 'boolean') throw new Error('invalid compiled evaluator response');
      return result;
    } catch (error) {
      if (error instanceof JsonLogicError) return {ok: false, error: {kind: error.kind, path: error.path, message: error.message}};
      throw error;
    }
  }
  function evaluate(rule, data, options = {}) {
    try { return evaluateJson(jsonText(rule), jsonText(data), options); }
    catch (error) {
      if (error instanceof JsonLogicError) return {ok: false, error: {kind: error.kind, path: error.path, message: error.message}};
      throw error;
    }
  }
  return Object.freeze({
    backend,
    evaluate,
    evaluateJson,
    apply(rule, data, options = {}) {
      const result = evaluate(rule, data, options);
      if (!result.ok) throw new JsonLogicError(result.error);
      return result.value;
    },
  });
}

export async function createJsEvaluator(moduleUrl = new URL('../output/sdk/interop.mjs', import.meta.url)) {
  return createEvaluator(await import(String(moduleUrl)), 'js');
}

/** Requires Wasm GC and WebAssembly JS string builtins. Never silently falls back. */
export async function createWasmGcEvaluator(source = new URL('../output/sdk/interop.wasm', import.meta.url)) {
  let bytes = source;
  if (!(source instanceof ArrayBuffer) && !ArrayBuffer.isView(source)) {
    const response = await fetch(source);
    if (!response.ok) throw new Error(`cannot load Wasm GC module: HTTP ${response.status}`);
    bytes = await response.arrayBuffer();
  }
  let instance;
  try {
    ({instance} = await WebAssembly.instantiate(bytes, {}, {
      builtins: ['js-string'], importedStringConstants: '_',
    }));
  } catch (error) {
    if (error instanceof TypeError && error.message.includes('module="_"')) {
      throw new Error('Wasm GC SDK requires WebAssembly JS string builtins and imported string constants; use Node.js 24+ or a compatible modern browser', {cause: error});
    }
    throw error;
  }
  return createEvaluator(instance.exports, 'wasm-gc');
}
