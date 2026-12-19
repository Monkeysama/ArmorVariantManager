// Run against the same REFF fixture as the other browser suites.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { chromium } from 'playwright-core';

let browser;
before(async () => { browser = await chromium.launch({ channel: process.env.AVM_BROWSER_CHANNEL || 'msedge' }); });
after(async () => { await browser?.close(); });

async function open(t, width) {
  const page = await browser.newPage({ viewport: { width, height: 900 }, reducedMotion: 'reduce' });
  t.after(() => page.close());
  page.setDefaultTimeout(7000);
  await page.goto(new URL('/tests/fixture.html?workspace&controls', process.env.AVM_FIXTURE_URL || 'http://127.0.0.1:5178').href);
  await page.locator('.workspace').waitFor();
  return page;
}

for (const width of [390, 1280]) {
  test(`secondary tabs use the full workspace and retain the preset draft at ${width}px`, async t => {
    const page = await open(t, width);
    const tabs = page.locator('.footer-tabs');
    const groups = page.locator('.groups-pane');
    const presets = page.locator('.presets-pane');
    const draft = page.locator('#preset-name');
    await draft.fill('测试草稿');
    for (const name of ['条件变换', '设置', '帮助']) {
      await tabs.getByRole('button', { name, exact: true }).click();
      assert.equal(await groups.isVisible(), false);
      assert.equal(await presets.isVisible(), false);
      const unusedWidth = await page.locator('.workspace').evaluate(workspace => {
        const style = getComputedStyle(workspace);
        return workspace.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight)
          - workspace.querySelector('.detail-column').clientWidth;
      });
      assert.ok(Math.abs(unusedWidth) < 2);
    }
    await tabs.getByRole('button', { name: '部件材质', exact: true }).click();
    assert.equal(await groups.isVisible(), true);
    assert.equal(await presets.isVisible(), true);
    assert.equal(await draft.inputValue(), '测试草稿');
  });
}

for (const game of ['Wilds', 'Rise']) {
  test(`${game} preset hotkey updates the save target without replacing a typed draft`, async t => {
    const page = await open(t, 1280);
    const button = name => page.getByRole('button', { name, exact: true });
    if (game === 'Rise') await button('Rise only').click();
    const name = page.locator('#preset-name');
    const choose = async text => {
      await page.locator('.preset-row').filter({ hasText: text }).click();
      await page.locator('.preset-row[aria-pressed=true]:enabled').filter({ hasText: text }).waitFor();
      assert.equal(await name.inputValue(), text);
    };
    const switchBack = async () => {
      await button('Preset hotkey').click();
      await page.locator('.preset-row[aria-pressed=true]').filter({ hasText: '无外套' }).waitFor();
    };
    await page.locator('.preset-key').selectOption('1');
    await choose('完整上装');
    await switchBack();
    await page.locator('.preset-save-line button').click();
    await page.waitForFunction(() => JSON.parse(document.querySelector('#fixture-controls output').textContent).calls.at(-1)?.kind === 'save');
    const calls = await page.locator('#fixture-controls output').evaluate(el => JSON.parse(el.textContent).calls);
    assert.equal(calls.at(-1).kind, 'save');
    assert.equal(calls.at(-1).name, '无外套');
    assert.equal(calls.at(-1).preset, '无外套');
    assert.equal(calls.at(-1).group, '上身');
    await choose('内衬');
    await name.fill('新预设草稿');
    await switchBack();
    assert.equal(await name.inputValue(), '新预设草稿');
  });
}

test('automatic search waits for equipment with no presets in any group', async t => {
  const page = await open(t, 1280);
  const button = name => page.getByRole('button', { name, exact: true });
  const find = button('自动查找预设');
  assert.equal(await find.count(), 0);
  await button('Empty current group').click();
  await page.getByText('暂无预设', { exact: true }).waitFor();
  assert.equal(await find.count(), 0);
  await button('Equipment without presets').click();
  await find.waitFor();
  const tabs = page.locator('.footer-tabs');
  await tabs.getByRole('button', { name: '设置', exact: true }).click();
  assert.equal(await find.count(), 0);
  await tabs.getByRole('button', { name: '部件材质', exact: true }).click();
  await find.waitFor();
  await button('No character').click();
  await find.waitFor({ state: 'hidden' });
  await button('武器').click();
  await page.locator('.context-strip .equipment-id').filter({ hasText: /^wp00_000_0000$/ }).waitFor();
  await find.waitFor();
  await find.click();
  await page.locator('.preset-row .row-name').filter({ hasText: /^找到的预设$/ }).waitFor();
  assert.equal(await find.count(), 0);
  const calls = await page.locator('#fixture-controls output').evaluate(el => JSON.parse(el.textContent).calls);
  assert.equal(calls.at(-1).kind, 'find');
  assert.equal(calls.at(-1).bodyId, 'wp00_000_0000');
  await button('Rise only').click();
  await page.locator('.import-workflow button').waitFor();
  assert.equal(await find.count(), 0);
});

test('ordinary button labels keep readable hover contrast in each theme', async t => {
  const page = await open(t, 1280);
  const tabs = page.locator('.footer-tabs');
  for (const [name, theme] of [['经典白', 'white'], ['经典黑', 'black'], ['玻璃态', 'glass'],
    ['自有主题', 'custom'], ['跟随 REFF', 'reff']]) {
    if (theme !== 'white') {
      await tabs.getByRole('button', { name: '设置', exact: true }).click();
      await page.locator('.theme-settings').getByText(name, { exact: true }).click();
      await page.locator(`.avm[data-theme="${theme}"]`).waitFor();
      await tabs.getByRole('button', { name: '部件材质', exact: true }).click();
    }
    await page.getByRole('button', { name: '新增分组', exact: true }).click();
    const cancel = page.locator('.cancel-group-button');
    await cancel.hover();
    const ratio = await cancel.evaluate(button => {
      const canvas = document.createElement('canvas').getContext('2d');
      const luminance = color => {
        canvas.clearRect(0, 0, 1, 1);
        canvas.fillStyle = color;
        canvas.fillRect(0, 0, 1, 1);
        const [r, g, b] = Array.from(canvas.getImageData(0, 0, 1, 1).data.slice(0, 3), value => {
          const channel = value / 255;
          return channel <= 0.04045 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4;
        });
        return 0.2126 * r + 0.7152 * g + 0.0722 * b;
      };
      const text = luminance(getComputedStyle(button.querySelector('span')).color);
      const fill = luminance(getComputedStyle(button).backgroundColor);
      return (Math.max(text, fill) + 0.05) / (Math.min(text, fill) + 0.05);
    });
    assert.ok(ratio >= 4.5, `${theme} cancel hover contrast: ${ratio.toFixed(2)}:1`);
    await cancel.click();
  }
});
