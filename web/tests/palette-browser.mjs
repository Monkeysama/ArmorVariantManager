import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { chromium } from 'playwright-core';

let browser;
before(async () => { browser = await chromium.launch({ channel: process.env.AVM_BROWSER_CHANNEL || 'msedge' }); });
after(async () => { await browser?.close(); });

async function open(t, width, mdf = false, paletteSource = false) {
  const page = await browser.newPage({ viewport: { width, height: 900 } });
  t.after(() => page.close());
  page.setDefaultTimeout(7000);
  const url = new URL('/tests/fixture.html?palette&controls', process.env.AVM_FIXTURE_URL || 'http://127.0.0.1:5178');
  if (mdf) url.searchParams.set('mdf', mdf === 'clear' ? 'clear' : '1');
  if (paletteSource) url.searchParams.set('palette-source', '1');
  await page.goto(url.href);
  const mode = page.locator('.view-options .el-checkbox').filter({ hasText: '材质编辑模式' });
  await mode.waitFor();
  return { page, mode };
}

function fixtureStatus(page) {
  return page.locator('#fixture-controls output').evaluate(el => JSON.parse(el.textContent));
}
function editorFor(page, material = 'body_leather') {
  return page.getByRole('region', { name: '材质参数 · ' + material, exact: true });
}
function valueIn(editor, name) {
  return editor.getByRole('textbox', { name, exact: true });
}
function steps(editor, count) {
  return editor.getByText('修改步数 ' + count, { exact: true }).waitFor();
}
async function enterBody(page, mode) {
  await page.getByRole('button', { name: '身体', exact: true }).click();
  await mode.click();
  const editor = editorFor(page);
  await valueIn(editor, 'BaseColor X').waitFor();
  return editor;
}

test('searches localized summaries and collapsed details without changing material values', async t => {
  const { page, mode } = await open(t, 1280);
  await enterBody(page, mode);
  const editor = page.locator('.palette-panel');
  const filter = editor.locator('.palette-filter input');
  const names = editor.locator('.palette-parameter:visible strong');
  const search = async (query, name) => {
    await filter.fill(query);
    assert.deepEqual(await names.allTextContents(), [name], query);
  };
  await search('表面', 'Roughness');
  await search('粗糙度', 'Roughness');
  await search('nrro.r', 'Roughness');
  await editor.getByRole('button', { name: '参数说明 · Roughness' }).click();
  await editor.getByText('粗糙度 = Roughness × NRRO.R。', { exact: true }).waitFor();
  await search('常用范围 0 – 1', 'Roughness');
  await search('不透明度', 'BaseColor');
  await search('透明遮罩', 'BaseColor');
  await search('亮度倍率', 'EmissiveIntensity');
  await search('关闭发光', 'EmissiveIntensity');
  await page.getByRole('button', { name: 'English only' }).click();
  await editor.getByText('No matching parameters.', { exact: true }).waitFor();
  await search('ALPHA MASK', 'BaseColor');
  await search('disable glow', 'EmissiveIntensity');
  await search('roughness', 'Roughness');
  await editor.getByText('Roughness = Roughness × NRRO.R.', { exact: true }).waitFor();
  assert.deepEqual((await fixtureStatus(page)).calls, []);
});

test('shows the winning parameter components and edits their source without applying another preset', async t => {
  const { page, mode } = await open(t, 390, false, true);
  const editor = await enterBody(page, mode);
  const row = editor.getByRole('form', { name: 'BaseColor', exact: true });
  await row.getByRole('button', { name: /X\/Y\/Z.*当前生效.*身体颜色.*黑 A/ }).click();
  await editor.getByText('黑 A', { exact: true }).waitFor();
  await valueIn(editor, 'BaseColor X').fill('0.7');
  await steps(editor, 1);
  const calls = (await fixtureStatus(page)).calls;
  assert.deepEqual(calls.map(call => call.kind), ['group', 'material-param']);
  assert.equal(calls[0].editPreset, '黑 A');
  assert.equal(calls[1].group, '身体颜色');
  assert.equal(calls[1].preset, '黑 A');
  assert.equal(await row.getByRole('button', { name: /当前生效/ }).count(), 0);
});

test('MDF export and save require tuning while a changed backup can be restored outside tuning', async t => {
  const { page, mode } = await open(t, 1280, true);
  const exportButton = page.getByRole('button', { name: '导出 JSON', exact: true });
  const saveButton = page.getByRole('button', { name: '保存到 MDF', exact: true });
  const restore = page.getByRole('button', { name: '还原 MDF', exact: true });
  assert.equal(await exportButton.count(), 0);
  assert.equal(await saveButton.count(), 0);
  assert.equal(await restore.count(), 0);
  const editor = await enterBody(page, mode);
  assert.equal(await saveButton.isDisabled(), true);
  await exportButton.click();
  const exportForm = editor.locator('.mdf-tools form');
  assert.equal(await exportForm.getByRole('radio', { name: 'v4（兼容旧版）' }).isChecked(), true);
  await editor.getByRole('textbox', { name: '导出文件名' }).fill('BodyBlue');
  await exportForm.getByRole('button', { name: '导出 JSON' }).click();
  await page.getByText('已导出 MHWILDS/BodyBlue.json', { exact: true }).waitFor();
  await exportButton.click();
  await exportForm.getByText('v5（保留新版字段）', { exact: true }).click();
  await editor.getByRole('textbox', { name: '导出文件名' }).fill('BodyBlueV5');
  await exportForm.getByRole('button', { name: '导出 JSON' }).click();
  await page.getByText('已导出 MHWILDS/BodyBlueV5.json', { exact: true }).waitFor();
  await valueIn(editor, 'Roughness').fill('0.55');
  await steps(editor, 1);
  await saveButton.click();
  const confirm = editor.locator('.mdf-tools form');
  await confirm.getByText('natives/STM/armor/body.mdf2.45', { exact: true }).waitFor();
  await confirm.getByText('Roughness', { exact: true }).waitFor();
  await confirm.getByRole('button', { name: '保存到 MDF' }).click();
  await restore.waitFor();
  await confirm.waitFor({ state: 'hidden' });
  assert.equal(await page.getByText(/当前装备的 MDF 文件与备份不同/).count(), 0);
  const file = page.getByText('natives/STM/armor/body.mdf2.45', { exact: true });
  assert.equal(await file.count(), 0, 'the saved file path belongs in the restore confirmation');
  await editor.getByRole('button', { name: '返回分组' }).click();
  await exportButton.waitFor({ state: 'hidden' });
  await saveButton.waitFor({ state: 'hidden' });
  await page.setViewportSize({ width: 390, height: 900 });
  const toolbar = page.locator('#file-tools');
  const find = toolbar.getByRole('button', { name: '自动查找预设', exact: true });
  await restore.click();
  await restore.click();
  await page.getByText(/从备份还原 MDF 文件/).waitFor();
  await file.waitFor();
  assert.equal(await toolbar.getByRole('button', { name: '还原 MDF', exact: true }).count(), 1);
  assert.equal(await find.count(), 0, 'existing equipment presets hide automatic search');
  assert.ok(await restore.boundingBox());
  const confirmRestore = page.getByRole('button', { name: '确认还原', exact: true });
  await page.getByRole('button', { name: 'Skip next MDF status' }).click();
  await restore.waitFor({ state: 'hidden' });
  await file.waitFor();
  assert.equal(await confirmRestore.isDisabled(), true);
  await restore.waitFor();
  await file.waitFor();
  assert.equal(await confirmRestore.isEnabled(), true);
  await page.getByRole('button', { name: 'No character' }).click();
  await restore.waitFor({ state: 'hidden' });
  await file.waitFor();
  assert.equal(await confirmRestore.isDisabled(), true);
  await page.getByRole('button', { name: 'Restore character' }).click();
  await restore.waitFor();
  await file.waitFor();
  await page.getByRole('button', { name: '取消', exact: true }).click();
  await file.waitFor({ state: 'hidden' });
  await restore.click();
  await file.waitFor();
  const equipment = page.locator('.context-strip .equipment-id');
  const currentEquipment = await equipment.innerText();
  await page.getByRole('button', { name: 'Other equipment' }).click();
  await file.waitFor({ state: 'hidden' });
  await page.getByRole('button', { name: 'Restore character' }).click();
  await equipment.filter({ hasText: currentEquipment }).waitFor();
  await restore.click();
  await page.getByRole('button', { name: 'Incompatible MDF layout' }).click();
  await confirmRestore.click();
  await page.getByText(/MDF 布局不一致.*Roughness/).waitFor();
  await file.waitFor();
  await confirmRestore.click();
  await restore.waitFor({ state: 'hidden' });
  await page.getByText('已还原 MDF 文件和游戏内参数。', { exact: true }).waitFor();
  const calls = (await fixtureStatus(page)).calls;
  assert.deepEqual(calls.filter(call => call.kind === 'material-export').map(call => call.presetVersion), [4, 5]);
  assert.ok(calls.find(call => call.kind === 'material-mdf-save').materialEditing);
  assert.equal(calls.find(call => call.kind === 'material-mdf-restore').materialEditing, undefined);
});

test('optional MDF save clears only written components after a successful write', async t => {
  const { page, mode } = await open(t, 390, 'clear');
  const editor = await enterBody(page, mode);
  const x = valueIn(editor, 'BaseColor X');
  const w = valueIn(editor, 'BaseColor W');
  await x.fill('0.82');
  await steps(editor, 1);
  await w.fill('0.74');
  await steps(editor, 2);
  await editor.getByRole('button', { name: '保存到 MDF', exact: true }).click();
  const confirm = editor.locator('.mdf-tools form');
  await confirm.getByText('BaseColor.x', { exact: true }).waitFor();
  const option = confirm.getByRole('checkbox', { name: '清除本次已写入的预设覆盖' });
  assert.equal(await option.isChecked(), false);
  await confirm.getByText('清除本次已写入的预设覆盖', { exact: true }).click();
  assert.equal(await option.isChecked(), true);
  await page.getByRole('button', { name: 'Fail next action', exact: true }).click();
  const save = confirm.getByRole('button', { name: '保存到 MDF', exact: true });
  await save.click();
  await page.getByText(/测试：保存失败/).waitFor();
  assert.equal(await option.isChecked(), true);
  assert.equal(await x.inputValue(), '0.82');
  assert.equal(await w.inputValue(), '0.74');
  await save.click();
  await page.getByText('MDF 已保存，已清除本次写入的预设覆盖。', { exact: true }).waitFor();
  await page.waitForFunction(() => document.querySelector('input[aria-label="BaseColor X"]')?.value === '0.82');
  assert.equal(await x.evaluate(input => input.closest('.parameter-value').classList.contains('overridden')), false);
  assert.equal(await w.evaluate(input => input.closest('.parameter-value').classList.contains('overridden')), true);
  assert.equal(await w.inputValue(), '0.74');
  const saves = (await fixtureStatus(page)).calls.filter(call => call.kind === 'material-mdf-save');
  assert.ok(saves.every(call => call.clearWritten === true && call.preset === '无外套'));
});

test('tuning lists all materials without changing visibility and keeps the selected preset', async t => {
  const { page, mode } = await open(t, 1280);
  const groups = page.locator('.groups-pane');
  const presets = page.locator('.presets-pane');
  assert.equal(await mode.getByRole('checkbox').isChecked(), false);
  assert.equal(await page.locator('.material-row').getByText('cape_outer', { exact: true }).count(), 0);
  assert.deepEqual((await fixtureStatus(page)).paletteReads, []);
  await mode.click();
  const head = editorFor(page, 'head_body_leather');
  await valueIn(head, 'BaseColor X').waitFor();
  assert.equal((await fixtureStatus(page)).paletteReads[0].material, 'head_body_leather');
  await groups.waitFor({ state: 'hidden' });
  await presets.waitFor({ state: 'hidden' });
  const order = await page.locator('.material-picker button').allTextContents();
  assert.deepEqual(order.slice(0, 5), [
    'head_body_leather', 'head_body_lining', 'head_cape_outer', 'head_metal_trim', 'head_guild_emblem',
  ]);
  assert.equal(await page.locator('.material-row').getByRole('checkbox').count(), 0);
  assert.equal(await page.locator('.parts-scroll .bulk-actions').count(), 0);
  const cape = page.getByRole('button', { name: 'cape_outer', exact: true });
  await cape.click();
  const editor = editorFor(page, 'cape_outer');
  await valueIn(editor, 'Roughness').waitFor();
  assert.ok((await page.locator('.materials-pane').boundingBox()).x < (await editor.boundingBox()).x);
  assert.deepEqual(await editor.locator('.parameter-name strong').allTextContents(),
    ['BaseColor', 'Roughness', 'EmissiveIntensity']);
  assert.deepEqual((await fixtureStatus(page)).calls, [], 'picking a foreign material is read-only');
  await valueIn(editor, 'Roughness').fill('0.55');
  await steps(editor, 1);
  const last = (await fixtureStatus(page)).calls.at(-1);
  assert.equal(last.material, 'cape_outer');
  assert.equal(last.group, '上身');
  assert.equal(last.preset, '无外套');
  await editor.getByRole('button', { name: '返回分组' }).click();
  await groups.waitFor();
  await presets.locator('[data-sort-name="无外套"] button[aria-pressed="true"]').waitFor();
  assert.equal(await mode.getByRole('checkbox').isChecked(), false);
});

test('auto-applies changes, counts edits, restores a whole parameter, and undoes across materials', async t => {
  const { page, mode } = await open(t, 1280);
  const editor = await enterBody(page, mode);
  const x = valueIn(editor, 'BaseColor X'), y = valueIn(editor, 'BaseColor Y');
  const undo = editor.getByRole('button', { name: '撤销一步', exact: true });
  const reset = editor.getByRole('button', { name: '还原参数 · BaseColor', exact: true });
  await steps(editor, 0);
  assert.equal(await undo.isEnabled(), false);
  assert.equal(await editor.getByRole('button', { name: '保存', exact: true }).count(), 0);
  await x.fill('0');
  await steps(editor, 1);
  assert.equal(await x.inputValue(), '0');
  await y.fill('0.86');
  await steps(editor, 2);
  await reset.waitFor();
  const lastControl = editor.locator('.palette-parameter').filter({ has: valueIn(page, 'BaseColor X') }).locator('.parameter-actions button');
  assert.equal(await lastControl.getAttribute('aria-label'), '还原参数 · BaseColor');
  await reset.click();
  await steps(editor, 3);
  assert.equal(await x.inputValue(), '0.4');
  assert.equal(await y.inputValue(), '0.5');
  await page.getByRole('button', { name: 'metal_trim', exact: true }).click();
  const metal = editorFor(page, 'metal_trim');
  await steps(metal, 3);
  await metal.getByRole('button', { name: '撤销一步' }).click();
  await steps(metal, 2);
  await page.getByRole('button', { name: 'body_leather', exact: true }).click();
  await y.waitFor();
  assert.equal(await x.inputValue(), '0');
  assert.equal(await y.inputValue(), '0.86');
  await undo.click();
  await steps(editor, 1);
  assert.equal(await x.inputValue(), '0');
  assert.equal(await y.inputValue(), '0.5');
  await undo.click();
  await steps(editor, 0);
  assert.equal(await x.inputValue(), '0.4');
  assert.equal(await reset.count(), 0);
});

test('failed saves keep the draft and do not add an undo step', async t => {
  const { page, mode } = await open(t, 1280);
  const editor = await enterBody(page, mode);
  const rough = valueIn(editor, 'Roughness');
  await page.getByRole('button', { name: 'Fail next action', exact: true }).click();
  await rough.fill('0.73');
  await page.getByRole('alert').filter({ hasText: '保存失败' }).waitFor();
  await steps(editor, 0);
  assert.equal(await rough.inputValue(), '0.73');
  await editor.getByRole('button', { name: '重试修改' }).click();
  await steps(editor, 1);
  await editor.getByRole('button', { name: '返回分组' }).click();
  await page.locator('[data-sort-name="内衬"] button').click();
  await mode.click();
  await steps(editor, 0);
  assert.equal(await rough.inputValue(), '0.3');
});

test('switches materials during a slow read and fits the narrow layout', async t => {
  const { page, mode } = await open(t, 390);
  await page.getByRole('button', { name: 'Slow next palette', exact: true }).click();
  await mode.click();
  await page.getByRole('button', { name: 'body_lining', exact: true }).click();
  const lining = editorFor(page, 'body_lining');
  await lining.getByText('此材质没有可调参数。').waitFor();
  await page.waitForFunction(() => JSON.parse(document.querySelector('#fixture-controls output').textContent).paletteReads.every(read => read.resolved));
  assert.equal(await page.locator('.palette-panel').count(), 1);
  assert.equal(await lining.locator('input').count(), 0);
  await page.getByRole('button', { name: 'body_leather', exact: true }).click();
  const editor = editorFor(page);
  await valueIn(editor, 'BaseColor Y').waitFor();
  assert.equal(await editor.evaluate(el => {
    const bounds = el.getBoundingClientRect();
    return el.scrollWidth <= el.clientWidth + 1 && bounds.left >= 0 && bounds.right <= innerWidth + 1;
  }), true);
  await page.getByRole('button', { name: 'Rise only', exact: true }).click();
  await mode.waitFor({ state: 'hidden' });
  await editor.waitFor({ state: 'hidden' });
});

for (const width of [1280, 390]) {
  test(`confirmed color is one undo step and preserves W at ${width}px`, async t => {
    const { page, mode } = await open(t, width);
    const editor = await enterBody(page, mode);
    const x = valueIn(editor, 'BaseColor X');
    const picker = editor.getByRole('button', { name: '选择颜色 · BaseColor', exact: true });
    const pickerBounds = await picker.boundingBox(), xBounds = await x.boundingBox();
    const scalarBounds = await valueIn(editor, 'Roughness').boundingBox();
    assert.ok(pickerBounds && xBounds && scalarBounds && pickerBounds.x + pickerBounds.width <= xBounds.x);
    assert.ok(Math.abs(xBounds.x - scalarBounds.x) <= 1);
    const w = valueIn(editor, 'BaseColor W');
    await w.fill('0.37');
    await steps(editor, 1);
    await picker.click();
    const dropdown = page.locator('.el-color-picker__panel:visible');
    await dropdown.locator('.el-color-dropdown__value input').fill('#336699');
    await dropdown.locator('.el-color-dropdown__btn').click();
    await steps(editor, 2);
    assert.deepEqual((await fixtureStatus(page)).calls.at(-1).value, { x: 0.2, y: 0.4, z: 0.6 });
    assert.equal(await x.inputValue(), '0.2');
    assert.equal(await w.inputValue(), '0.37');
    await editor.getByRole('button', { name: '撤销一步' }).click();
    await steps(editor, 1);
    assert.equal(await x.inputValue(), '0.4');
    assert.equal(await w.inputValue(), '0.37');
  });
}
