export type JsonValue = null | boolean | number | string | JsonValue[] | {[key: string]: JsonValue};
export interface EvaluateOptions { maxSteps?: number; maxDepth?: number }
export interface Diagnostic { kind: 'invalid_input' | 'invalid_rule' | 'limit_exceeded' | 'non_finite_number'; path: string; message: string }
export type Evaluation = {ok: true; value: JsonValue; logs: JsonValue[]; steps_used: number} | {ok: false; error: Diagnostic};
export interface Evaluator {
  readonly backend: 'js' | 'wasm-gc';
  evaluate(rule: JsonValue, data: JsonValue, options?: EvaluateOptions): Evaluation;
  evaluateJson(rule: string, data: string, options?: EvaluateOptions): Evaluation;
  apply(rule: JsonValue, data: JsonValue, options?: EvaluateOptions): JsonValue;
}
export class JsonLogicError extends Error { readonly kind: Diagnostic['kind']; readonly path: string; constructor(error: Diagnostic) }
export function serializeJson(value: JsonValue): string;
export function createEvaluator(exports: {evaluate_json(rule: string, data: string, options: string): string}, backend: 'js' | 'wasm-gc'): Evaluator;
export function createJsEvaluator(moduleUrl?: URL | string): Promise<Evaluator>;
export function createWasmGcEvaluator(source?: URL | string | ArrayBuffer | Uint8Array): Promise<Evaluator>;
