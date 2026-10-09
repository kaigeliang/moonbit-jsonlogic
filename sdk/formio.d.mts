import type {Diagnostic, Evaluation, Evaluator, EvaluateOptions, JsonValue} from './index.mjs';
export interface FormioRule {component: string; purpose: 'condition' | 'calculation' | 'validation'; rule: JsonValue; path: string}
export interface FormioHook {
  readonly rules: FormioRule[];
  readonly calls: number;
  readonly diagnostics: Diagnostic[];
  assertHealthy(): void;
  restore(): void;
}
export function validateFormioSchema(schema: JsonValue): FormioRule[];
export function installFormioJsonLogic(jsonLogic: {apply: (rule: unknown, data?: unknown) => unknown}, evaluator: Evaluator, schema: JsonValue, options?: {
  evaluation?: EvaluateOptions;
  onEvaluation?: (event: {rule: JsonValue; data: JsonValue; result: Evaluation; backend: string}) => void;
}): FormioHook;
