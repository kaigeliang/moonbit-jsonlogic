export const SCENARIOS = [
  {id: 'adult-valid', data: {age: 20, quantity: 2, price: 12.5, code: 'MOON'}, total: 25, visible: true, valid: true},
  {id: 'minor-invalid', data: {age: 17, quantity: 3, price: 9, code: 'WRONG'}, total: 27, visible: false, valid: false},
  {id: 'adult-boundary-zero', data: {age: 18, quantity: 0, price: 5, code: 'MOON'}, total: 0, visible: true, valid: true},
];

export async function runFormioScenarios(form, hook) {
  const rows = [];
  for (const scenario of SCENARIOS) {
    await form.setSubmission({data: {...scenario.data}});
    // setSubmission resolves before the debounced derived-data cycle. Flush the actual
    // renderer's public checkData method, which invokes its calculations/conditions.
    form.checkData(form.data, {});
    const valid = form.checkValidity(form.data, true);
    hook.assertHealthy();
    const actual = {total: form.getComponent('total').dataValue,
      visible: form.getComponent('adultNote').visible, valid};
    const expected = {total: scenario.total, visible: scenario.visible, valid: scenario.valid};
    rows.push({id: scenario.id, expected, actual,
      passed: actual.total === expected.total && actual.visible === expected.visible && actual.valid === expected.valid});
  }
  return rows;
}
