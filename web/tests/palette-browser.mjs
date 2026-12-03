import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { chromium } from 'playwright-core';

let browser;
before(async () => { browser = await chromium.launch({ channel: process.env.AVM_BROWSER_CHANNEL || 'msedge' }); });
after(async () => { await browser?.close(); });

async function open(t, width) {
  const page = await browser.newPage({ viewport: { width, height: 900 } });
  t.after(() => page.close());
  page.setDefaultTimeout(7000);
  const url = new URL('/tests/fixture.html?palette&controls', process.env.AVM_FIXTURE_URL || 'http://127.0.0.1:5178');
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
