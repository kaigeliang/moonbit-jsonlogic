import {Formio} from '@formio/js/form';
import {jsonLogic} from '@formio/core/utils';
import {createJsEvaluator, createWasmGcEvaluator} from '/sdk/index.mjs';
import {installFormioJsonLogic} from '/sdk/formio.mjs';
import schema from './form.json';
import {runFormioScenarios} from './scenarios.mjs';

const status = document.querySelector('#status');
const checks = document.querySelector('#checks');
const trace = document.querySelector('#trace');
const selector = document.querySelector('#backend');
let form, hook;
let loading = false;
const loaders = {js: createJsEvaluator, 'wasm-gc': createWasmGcEvaluator};

function setBusy(busy) {
  loading = busy;
  selector.disabled = busy;
  document.querySelector('#validate').disabled = busy;
  document.querySelector('#run-checks').disabled = busy;
  document.querySelector('#form').inert = busy;
}

async function start(backend) {
  setBusy(true);
  status.textContent = `正在加载 ${backend}…`;
  const evaluator = await loaders[backend]();
  const submission = form ? structuredClone(form.submission) : null;
  if (form) { await form.destroy(); form = null; }
  if (hook) { hook.restore(); hook = null; }
  hook = installFormioJsonLogic(jsonLogic, evaluator, schema, {onEvaluation(event) {
    trace.textContent = JSON.stringify(event, null, 2);
  }});
  form = await Formio.createForm(document.querySelector('#form'), structuredClone(schema), {
    noAlerts: true,
    hooks: {beforeSubmit(submission, next) {
      try { hook.assertHealthy(); next(); }
      catch (error) { next(error.message); }
    }},
  });
  if (submission) {
    await form.setSubmission(submission);
    form.checkData(form.data, {});
  }
  hook.assertHealthy();
  status.textContent = `${backend} 已接入；${hook.rules.length} 条 JSONLogic 配置，${hook.calls} 次 MoonBit 调用`;
  setBusy(false);
  checks.textContent = '可修改年龄、数量、单价和校验码，然后验证当前表单。';
}
function failed(error) {
  loading = false;
  document.querySelector('#form').inert = false;
  selector.disabled = false;
  document.querySelector('#validate').disabled = true;
  document.querySelector('#run-checks').disabled = true;
  status.textContent = `接入失败：${error.message}`;
  checks.textContent = error.stack ?? error.message;
}
selector.addEventListener('change', () => start(selector.value).catch(failed));
document.querySelector('#validate').addEventListener('click', () => {
  if (loading) return;
  try {
    const valid = form.checkValidity(form.data, true);
    hook.assertHealthy();
    status.textContent = `${selector.value}：表单${valid ? '验证通过' : '验证未通过'}；已执行 ${hook.calls} 次 MoonBit 调用`;
    checks.textContent = JSON.stringify({backend: selector.value, valid, data: form.data,
      diagnostics: hook.diagnostics, calls: hook.calls}, null, 2);
  } catch (error) { failed(error); }
});
document.querySelector('#run-checks').addEventListener('click', async () => {
  if (loading) return;
  setBusy(true);
  try {
    const submission = structuredClone(form.submission);
    let rows;
    try { rows = await runFormioScenarios(form, hook); }
    finally {
      await form.setSubmission(submission);
      form.checkData(form.data, {});
      hook.assertHealthy();
    }
    const passed = rows.every(row => row.passed);
    checks.textContent = JSON.stringify({backend: selector.value, passed, rows,
      calls: hook.calls, diagnostics: hook.diagnostics}, null, 2);
    status.textContent = `${selector.value}：${rows.length} 个真实渲染器场景${passed ? '全部通过' : '出现差异'}；${hook.calls} 次 MoonBit 调用`;
    setBusy(false);
  } catch (error) { failed(error); }
});
start(selector.value).catch(failed);
