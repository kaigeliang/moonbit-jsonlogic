import {createJsEvaluator, createWasmGcEvaluator, JsonLogicError, type JsonValue} from '../sdk/index.mjs';
import {installFormioJsonLogic, validateFormioSchema} from '../sdk/formio.mjs';

const evaluator = await createJsEvaluator();
const rule: JsonValue = {'>=': [{var: 'age'}, 18]};
const result = evaluator.evaluate(rule, {age: 20}, {maxSteps: 100});
if (result.ok) {
  const steps: number = result.steps_used;
  console.log(steps, result.value);
} else {
  const error = new JsonLogicError(result.error);
  console.log(error.kind, error.path);
}
await createWasmGcEvaluator(new Uint8Array());
validateFormioSchema({components: []});
installFormioJsonLogic({apply: () => true}, evaluator, {components: []}, {
  onEvaluation(event) { console.log(event.result.ok, event.backend); },
});
// @ts-expect-error only JSON values cross the ABI
evaluator.evaluate(rule, undefined);
// @ts-expect-error budget is numeric
evaluator.evaluate(rule, {}, {maxSteps: '100'});
// @ts-expect-error failure branch has no steps count
if (!result.ok) console.log(result.steps_used);
