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

test('tuning is opt-in and switching the workspace preserves the preset', async t => {
  const { page, mode } = await open(t, 1280);
  const groups = page.locator('.groups-pane');
  const presets = page.locator('.presets-pane');
  const leather = page.getByRole('button', { name: 'body_leather', exact: true });
  const editor = page.getByRole('region', { name: '材质参数 · body_leather', exact: true });
  assert.equal(await mode.getByRole('checkbox').isChecked(), false);
  assert.equal(await leather.count(), 0);
  assert.deepEqual((await fixtureStatus(page)).paletteReads, []);
  await mode.click();
  await leather.waitFor();
  await groups.waitFor();
  await presets.waitFor();
  await leather.click();
  await editor.getByRole('textbox', { name: 'BaseColor X', exact: true }).waitFor();
  await groups.waitFor({ state: 'hidden' });
  await presets.waitFor({ state: 'hidden' });
  const left = await page.locator('.materials-pane').boundingBox();
  const right = await editor.boundingBox();
  assert.ok(left && right && left.x + left.width < right.x);
  assert.equal(await editor.getByRole('combobox').count(), 0);
  await editor.getByRole('textbox', { name: 'Roughness', exact: true }).waitFor();
  await editor.getByRole('textbox', { name: 'EmissiveIntensity', exact: true }).waitFor();
  assert.ok(await page.getByRole('checkbox', { name: '显示材质 · body_leather' }).isChecked());
  assert.deepEqual((await fixtureStatus(page)).calls, [], 'picking a material must not toggle visibility');
  await editor.getByRole('button', { name: '返回分组', exact: true }).click();
  await groups.waitFor();
  await presets.locator('[data-sort-name="无外套"] button[aria-pressed="true"]').waitFor();
  await leather.click();
  await editor.waitFor();
  await mode.click();
  await editor.waitFor({ state: 'hidden' });
  await presets.waitFor();
  assert.equal(await leather.count(), 0);
});

test('edits all visible parameters and batches the changed vector components', async t => {
  const { page, mode } = await open(t, 1280);
  await mode.click();
  const leather = page.getByRole('button', { name: 'body_leather', exact: true });
  await leather.click();
  const editor = page.getByRole('region', { name: '材质参数 · body_leather', exact: true });
  const x = editor.getByRole('textbox', { name: 'BaseColor X', exact: true });
  const y = editor.getByRole('textbox', { name: 'BaseColor Y', exact: true });
  const roughness = editor.getByRole('textbox', { name: 'Roughness', exact: true });
  await x.fill('0');
  await y.fill('0.86');
  const search = editor.getByRole('textbox', { name: '搜索参数' });
  await search.fill('rough');
  await x.waitFor({ state: 'hidden' });
  await roughness.fill('0.58');
  await roughness.press('Enter');
  await editor.getByRole('button', { name: '取消覆盖 · Roughness', exact: true }).waitFor();
  await search.clear();
  assert.equal(await x.inputValue(), '0', 'filtering preserves a hidden row draft');
  assert.equal(await y.inputValue(), '0.86');
  await page.getByRole('button', { name: 'Fail next action', exact: true }).click();
  await x.press('Enter');
  await page.getByRole('alert').filter({ hasText: '保存失败' }).waitFor();
  assert.equal(await x.inputValue(), '0');
  assert.equal(await y.inputValue(), '0.86');
  assert.equal(await editor.getByRole('button', { name: '取消覆盖 · BaseColor X', exact: true }).count(), 0);
  await x.press('Enter');
  const removeX = editor.getByRole('button', { name: '取消覆盖 · BaseColor X', exact: true });
  await removeX.waitFor();
  const saved = (await fixtureStatus(page)).calls.at(-1);
  assert.equal(saved.preset, '无外套');
  assert.deepEqual(saved.value, { x: 0, y: 0.86 });
  await removeX.click();
  await removeX.waitFor({ state: 'hidden' });
  assert.equal(await x.inputValue(), '0.4');
  assert.equal(await y.inputValue(), '0.86');
  const removed = (await fixtureStatus(page)).calls.at(-1);
  assert.equal(removed.component, 'x');
  assert.equal(Object.hasOwn(removed, 'value'), false);
  await editor.getByRole('button', { name: '返回分组' }).click();
  await page.locator('[data-sort-name="内衬"] button').click();
  await leather.click();
  await y.waitFor();
  assert.equal(await y.inputValue(), '0.5');
  await page.getByRole('button', { name: '武器', exact: true }).click();
  await editor.waitFor({ state: 'hidden' });
  await leather.click();
  await y.waitFor();
  assert.equal((await fixtureStatus(page)).paletteReads.at(-1).bodyId, 'wp00_000_0000');
});

test('switches materials during a slow read and fits the narrow layout', async t => {
  const { page, mode } = await open(t, 390);
  await mode.click();
  await page.getByRole('button', { name: 'Slow next palette', exact: true }).click();
  const leather = page.getByRole('button', { name: 'body_leather', exact: true });
  await leather.click();
  await page.getByRole('button', { name: 'body_lining', exact: true }).click();
  const lining = page.getByRole('region', { name: '材质参数 · body_lining', exact: true });
  await lining.getByText('此材质没有可调参数。').waitFor();
  await page.waitForFunction(() => JSON.parse(document.querySelector('#fixture-controls output').textContent).paletteReads.every(read => read.resolved));
  assert.equal(await page.locator('.palette-panel').count(), 1);
  assert.equal(await lining.locator('input').count(), 0);
  await leather.click();
  const editor = page.getByRole('region', { name: '材质参数 · body_leather', exact: true });
  await editor.getByRole('textbox', { name: 'BaseColor Y', exact: true }).waitFor();
  assert.equal(await editor.evaluate(el => {
    const bounds = el.getBoundingClientRect();
    return el.scrollWidth <= el.clientWidth + 1 && bounds.left >= 0 && bounds.right <= innerWidth + 1;
  }), true);
  await page.getByRole('button', { name: 'Rise only', exact: true }).click();
  await mode.waitFor({ state: 'hidden' });
  await editor.waitFor({ state: 'hidden' });
});
