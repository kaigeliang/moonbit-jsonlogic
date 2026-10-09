async (page) => {
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  page.on('console', message => { if (message.type() === 'error') errors.push(message.text()); });
  await page.reload();
  const rows = [];
  const status = page.getByRole('status');
  const validate = page.getByRole('button', {name: '验证当前表单'});
  const selector = page.getByRole('combobox', {name: '执行目标'});
  const readData = async () => {
    await validate.click();
    return JSON.parse(await page.locator('#checks').textContent()).data;
  };
  let preserved;
  for (const backend of ['js', 'wasm-gc']) {
    if (backend !== 'js') await selector.selectOption(backend);
    await page.waitForFunction(backend => document.querySelector('#status').textContent.startsWith(`${backend} 已接入`), backend);
    await validate.waitFor({state: 'visible'});
    if (preserved && JSON.stringify(await readData()) !== JSON.stringify(preserved)) {
      throw new Error('backend switching lost the current submission');
    }
    for (const scenario of [
      {id: 'minor-invalid', age: '17', quantity: '3', price: '9', code: 'WRONG', total: '27', visible: false, valid: false},
      {id: 'adult-valid', age: '20', quantity: '2', price: '12.5', code: 'MOON', total: '25', visible: true, valid: true},
      {id: 'adult-boundary-zero', age: '18', quantity: '0', price: '5', code: 'MOON', total: '0', visible: true, valid: true},
    ]) {
      await page.getByRole('textbox', {name: /Age \/ 年龄/}).fill(scenario.age);
      await page.getByRole('textbox', {name: /Quantity \/ 数量/}).fill(scenario.quantity);
      await page.getByRole('textbox', {name: /Unit price \/ 单价/}).fill(scenario.price);
      await page.getByRole('textbox', {name: /Code \/ 输入 MOON/}).fill(scenario.code);
      await page.waitForFunction(({total, visible}) => {
        const input = document.querySelector('input[name="data[total]"]');
        const note = document.querySelector('input[name="data[adultNote]"]');
        return input?.value === total && Boolean(note?.getClientRects().length) === visible;
      }, scenario);
      await validate.click();
      const check = JSON.parse(await page.locator('#checks').textContent());
      if (check.backend !== backend || check.valid !== scenario.valid || check.diagnostics.length || check.calls <= 0) {
        throw new Error(`${backend}/${scenario.id}: validation differs: ${JSON.stringify(check)}`);
      }
      const trace = JSON.parse(await page.locator('#trace').textContent());
      if (trace.backend !== backend || trace.result.ok !== true) throw new Error('incorrect backend trace');
      rows.push({backend, id: scenario.id, total: Number(scenario.total), visible: scenario.visible, valid: check.valid, calls: check.calls, passed: true});
      await page.screenshot({path: `output/playwright/${backend}-${scenario.id}.png`, fullPage: true});
    }
    // Use inputs distinct from every fixture, so leaving the last fixture fails.
    await page.getByRole('textbox', {name: /Age \/ 年龄/}).fill('23');
    await page.getByRole('textbox', {name: /Code \/ 输入 MOON/}).fill('PRESERVE');
    preserved = await readData();
    await page.getByRole('button', {name: '运行接入验证'}).click();
    await page.waitForFunction(backend => document.querySelector('#status').textContent.startsWith(`${backend}：3 个真实渲染器场景全部通过`), backend);
    const result = JSON.parse(await page.locator('#checks').textContent());
    if (!result.passed || result.rows.length !== 3 || result.diagnostics.length) throw new Error('renderer self-check failed');
    if (JSON.stringify(await readData()) !== JSON.stringify(preserved)) throw new Error('self-check overwrote user inputs');
  }
  // Returning to JS exercises destruction/restoration and a second hook install.
  await selector.selectOption('js');
  await page.waitForFunction(() => document.querySelector('#status').textContent.startsWith('js 已接入'));
  if (JSON.stringify(await readData()) !== JSON.stringify(preserved)) throw new Error('returning to JS lost user inputs');
  if (errors.length) throw new Error(`browser errors: ${JSON.stringify(errors)}`);
  return {suite: 'formio-real-browser', passed: true, rows, backendReload: true,
    submissionPreservedAcrossBackends: true, submissionPreservedAfterSelfCheck: true, errors};
}
