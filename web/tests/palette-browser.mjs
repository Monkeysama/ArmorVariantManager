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
  await page.getByRole('button', { name: '调色 · body_leather', exact: true }).waitFor();
  return page;
}

test('saves and removes only the chosen component, with draft retention and preset isolation', async t => {
  const page = await open(t, 1280);
  const status = () => page.locator('#fixture-controls output').evaluate(el => JSON.parse(el.textContent));
  assert.deepEqual((await status()).paletteReads, [], 'no parameter read while the editor is closed');
  const toggle = page.getByRole('button', { name: '调色 · body_leather', exact: true });
  await toggle.click();
  const editor = page.getByRole('region', { name: '调色 · body_leather', exact: true });
  const x = editor.locator('form:has(#palette-x)');
  const y = editor.locator('form:has(#palette-y)');
  await x.locator('input').fill('0');
  await page.getByRole('button', { name: 'Fail next action', exact: true }).click();
  await x.getByRole('button', { name: '保存', exact: true }).click();
  await page.getByRole('alert').filter({ hasText: '保存失败' }).waitFor();
  assert.equal(await x.locator('input').inputValue(), '0');
  assert.equal(await x.getByRole('button', { name: '取消覆盖' }).count(), 0);
  await x.getByRole('button', { name: '保存', exact: true }).click();
  await x.getByRole('button', { name: '取消覆盖' }).waitFor();
  await y.locator('input').fill('0.86');
  await y.locator('input').press('Enter');
  await y.getByRole('button', { name: '取消覆盖' }).waitFor();
  await x.getByRole('button', { name: '取消覆盖' }).click();
  await x.getByText('未覆盖').waitFor();
  assert.equal(await x.locator('input').inputValue(), '0.4');
  assert.equal(await y.locator('input').inputValue(), '0.86');
  const last = (await status()).calls.at(-1);
  assert.equal(last.preset, '无外套');
  assert.equal(last.component, 'x');
  assert.equal(Object.hasOwn(last, 'value'), false);
  await page.locator('[data-sort-list="preset"][data-sort-name="内衬"]').getByRole('button').click();
  await editor.waitFor({ state: 'hidden' });
  await toggle.click();
  await editor.locator('#palette-y').waitFor();
  assert.equal(await editor.locator('#palette-y').inputValue(), '0.5');
  await page.getByRole('button', { name: '武器', exact: true }).click();
  await editor.waitFor({ state: 'hidden' });
  await toggle.click();
  await editor.locator('#palette-y').waitFor();
  assert.equal((await status()).paletteReads.at(-1).bodyId, 'wp00_000_0000');
});

test('discards a stale read and fits the parameter controls at a narrow width', async t => {
  const page = await open(t, 390);
  await page.getByRole('button', { name: 'Slow next palette', exact: true }).click();
  await page.getByRole('button', { name: '调色 · body_leather', exact: true }).click();
  await page.getByRole('button', { name: '调色 · body_lining', exact: true }).click();
  const lining = page.getByRole('region', { name: '调色 · body_lining', exact: true });
  await lining.getByText('此材质没有可调参数。').waitFor();
  await page.waitForFunction(() => JSON.parse(document.querySelector('#fixture-controls output').textContent).paletteReads.every(read => read.resolved));
  assert.equal(await page.locator('.palette-editor').count(), 1);
  assert.equal(await lining.locator('input').count(), 0);
  await page.getByRole('button', { name: '调色 · body_leather', exact: true }).click();
  const editor = page.getByRole('region', { name: '调色 · body_leather', exact: true });
  await editor.locator('#palette-y').waitFor();
  assert.equal(await editor.evaluate(el => {
    const bounds = el.getBoundingClientRect();
    return el.scrollWidth <= el.clientWidth + 1 && bounds.left >= 0 && bounds.right <= innerWidth + 1;
  }), true);
  await editor.getByRole('combobox', { name: '材质参数' }).fill('Roughness');
  await editor.getByRole('option', { name: 'Roughness' }).click();
  await editor.locator('#palette-value').fill('0.58');
  await editor.locator('#palette-value').press('Enter');
  await editor.getByRole('button', { name: '取消覆盖' }).waitFor();
  await page.getByRole('button', { name: 'Rise only', exact: true }).click();
  await page.getByRole('button', { name: '调色 · body_leather', exact: true }).waitFor({ state: 'hidden' });
});
