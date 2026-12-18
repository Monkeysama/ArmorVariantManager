// Start the REFF fixture with npm run dev, then run npm run test:style-browser.
// Playwright drives the installed Edge. AVM_BROWSER_CHANNEL and AVM_FIXTURE_URL are optional.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { chromium } from 'playwright-core';

let browser;
before(async () => { browser = await chromium.launch({ channel: process.env.AVM_BROWSER_CHANNEL || 'msedge' }); });
after(async () => { await browser?.close(); });

async function openSettings(t, legacy) {
  const page = await browser.newPage({ viewport: { width: 1440, height: 960 } });
  t.after(() => page.close());
  page.setDefaultTimeout(7000);
  const url = new URL('/tests/fixture.html?controls', process.env.AVM_FIXTURE_URL || 'http://127.0.0.1:5178');
  if (legacy) url.searchParams.set('legacy-reply', '');
  await page.goto(url.href);
  await page.getByRole('button', { name: 'English / Rise', exact: true }).click();
  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  const field = page.locator('[data-setting="dissolve_style"]');
  const combo = field.getByRole('combobox', { name: 'Dissolve Style', exact: true });
  await combo.waitFor();
  return { page, field, combo, trigger: field.locator('.el-select__wrapper') };
}

for (const legacy of [false, true]) {
  test(`a single option click survives late polls and ${legacy ? 'legacy snapshots' : 'save receipts'}`, async t => {
    const { page, field, combo, trigger } = await openSettings(t, legacy);
    const option = name => field.getByRole('option', { name, exact: true }).locator('span');
    const styleCalls = () => page.locator('#fixture-controls output').evaluate(el =>
      JSON.parse(el.textContent).calls.filter(call => call.id === 'dissolve_style').map(call => call.value));
    assert.equal((await trigger.innerText()).trim(), 'Silver Moon');
    await page.evaluate(() => {
      const original = window.reffNativeCall;
      const race = window.styleRace = { focus: [], clicked: 0 };
      window.addEventListener('message', ({ data }) => {
        if (data?.method === 'ui.input.focus') race.focus.push({ id: data.params.inputId, active: data.params.active });
      });
      document.addEventListener('pointerdown', event => {
        if (event.isTrusted && event.target.closest('[data-setting="dissolve_style"] [role="option"]')) race.clicked++;
      }, true);
      window.reffNativeCall = async (method, params) => {
        if (method === 'monkeysama.avm.snapshot' && !race.releasePoll) {
          const before = await original(method, params);
          await new Promise(resolve => { race.releasePoll = resolve; });
          return before;
        }
        if (method === 'monkeysama.avm.action' && params.id === 'dissolve_style' && !race.releaseSave) {
          await new Promise(resolve => { race.releaseSave = resolve; });
        }
        return original(method, params);
      };
    });
    await trigger.click();
    await option('Ink Bloom').waitFor();
    // Keep the list open across a real background poll, then choose with one physical pointer gesture.
    await page.waitForFunction(() => !!window.styleRace.releasePoll);
    await option('Ink Bloom').click();
    await page.waitForFunction(() => !!window.styleRace.releaseSave);
    assert.equal(await combo.getAttribute('aria-expanded'), 'false');
    assert.equal((await trigger.innerText()).trim(), 'Ink Bloom');
    assert.equal(await page.evaluate(() => window.styleRace.clicked), 1);
    await page.evaluate(() => window.styleRace.releaseSave());
    await page.locator('main[aria-busy="false"]').waitFor();
    await page.evaluate(() => {
      window.styleRace.releasePoll();
      return new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
    });
    assert.equal((await trigger.innerText()).trim(), 'Ink Bloom');
    assert.deepEqual(await styleCalls(), ['ink']);

    await trigger.click();
    await option('Ink Bloom').click();
    await field.getByRole('listbox').waitFor({ state: 'hidden' });
    assert.equal(await combo.getAttribute('aria-expanded'), 'false');
    assert.deepEqual(await styleCalls(), ['ink']);

    await combo.focus();
    await combo.press('Enter');
    await option('Plain Dissolve').waitFor();
    await combo.press('ArrowDown');
    await combo.press('Enter');
    await page.locator('main[aria-busy="false"]').waitFor();
    assert.equal(await combo.getAttribute('aria-expanded'), 'false');
    assert.equal((await trigger.innerText()).trim(), 'Plain Dissolve');
    assert.deepEqual(await styleCalls(), ['ink', 'plain']);

    await page.locator('#setting-dissolve_duration').focus();
    await page.waitForFunction(() => window.styleRace.focus.some(msg => msg.id === 'setting-dissolve_duration' && msg.active));
    assert.equal(await page.evaluate(() => window.styleRace.focus.some(msg => msg.id === 'setting-dissolve_style' && msg.active)), false);
  });
}

test('Wilds toggles universal dissolve independently and keeps the saved style', async t => {
  const page = await browser.newPage({ viewport: { width: 1440, height: 960 } });
  t.after(() => page.close());
  page.setDefaultTimeout(7000);
  await page.goto(new URL('/tests/fixture.html?controls', process.env.AVM_FIXTURE_URL || 'http://127.0.0.1:5178').href);
  await page.getByRole('button', { name: '设置', exact: true }).click();
  const mode = page.getByRole('checkbox', { name: '启用通用溶解' });
  const manual = page.getByRole('checkbox', { name: '手动切换时播放溶解' });
  const toggle = async control => {
    await control.locator('..').click();
    await page.locator('main[aria-busy="false"]').waitFor();
  };
  const style = page.locator('[data-setting="dissolve_style"]');
  const combo = style.getByRole('combobox', { name: '溶解风格' });
  const select = async (control, label) => {
    await control.locator('.el-select__wrapper').click();
    await control.getByRole('option', { name: label, exact: true }).click();
    await page.locator('main[aria-busy="false"]').waitFor();
  };
  await combo.waitFor();
  assert.equal(await combo.isDisabled(), true);
  assert.equal(await mode.isChecked(), false);
  assert.equal(await manual.isChecked(), true);
  await toggle(mode);
  assert.equal(await mode.isChecked(), true);
  assert.equal(await combo.isEnabled(), true);
  for (const label of ['琥珀裂晶', '墨染洇花', '普通溶解', '银紫流光']) {
    await select(style, label);
    assert.equal((await style.locator('.el-select__wrapper').innerText()).trim(), label);
  }
  const writes = await page.locator('#fixture-controls output').evaluate(el =>
    JSON.parse(el.textContent).calls.filter(call => call.id === 'dissolve_style').map(call => [call.value, call.reply]));
  assert.deepEqual(writes, ['amber', 'ink', 'plain', 'silver'].map(value => [value, 'ack']));
  await select(style, '墨染洇花');
  await toggle(manual);
  assert.equal(await manual.isChecked(), false);
  assert.equal(await combo.isEnabled(), true);
  await toggle(mode);
  assert.equal(await combo.isDisabled(), true);
  await toggle(mode);
  assert.equal(await combo.isEnabled(), true);
  assert.equal(await manual.isChecked(), false);
  assert.equal((await style.locator('.el-select__wrapper').innerText()).trim(), '墨染洇花');
  assert.deepEqual(await page.locator('#fixture-controls output').evaluate(el =>
    JSON.parse(el.textContent).calls.filter(call => call.id === 'dissolve_mode').map(call => call.value)),
    ['universal', 'original', 'universal']);

  await page.getByRole('button', { name: 'Fail next action', exact: true }).click();
  await toggle(mode);
  assert.equal(await combo.isEnabled(), true, 'a failed write must not disable the style');
  await page.locator('[data-setting="dissolve_mode"]').getByRole('button', { name: '保存', exact: true }).click();
  await page.locator('main[aria-busy="false"]').waitFor();
  assert.equal(await combo.isDisabled(), true);
  assert.equal(await mode.isChecked(), false);
});

for (const placement of ['top', 'bottom']) {
  test(`all ${placement}-opening style rows are clickable at their final coordinates on entry`, async t => {
    const { page, field, combo, trigger } = await openSettings(t);
    // Place the live control near the relevant viewport edge; Popper chooses the direction.
    await page.addStyleTag({ content: '#fixture-controls { display: none !important } .avm { zoom: 1 !important }' });
    await field.evaluate((el, side) => {
      document.querySelector('.avm').append(el);
      Object.assign(el.style, { position: 'fixed', zIndex: '100', width: '250px', left: '260px',
        top: side === 'top' ? 'calc(100vh - 115px)' : '130px' });
    }, placement);
    await trigger.click();
    const popper = field.locator('.el-select__popper');
    await page.waitForFunction(() => {
      const menu = document.querySelector('[data-setting="dissolve_style"] .el-select__popper');
      return menu?.getBoundingClientRect().height && !menu.className.includes('enter-');
    });
    assert.equal(await popper.getAttribute('data-popper-placement'), placement + '-start');
    const centers = await field.getByRole('option').evaluateAll(rows => rows.map(row => {
      const rect = row.getBoundingClientRect();
      return { x: rect.x + rect.width / 2, y: rect.y + rect.height / 2, label: row.textContent };
    }));
    await combo.press('Escape');
    await popper.waitFor({ state: 'hidden' });
    await trigger.evaluate((button, points) => {
      button.addEventListener('click', () => {
        window.styleOpened = performance.now();
        window.firstStyleHits = new Promise(resolve => requestAnimationFrame(() => {
          resolve(points.map(p => document.elementFromPoint(p.x, p.y)?.closest('[role="option"]')?.textContent));
        }));
      }, { once: true });
    }, centers);

    const bounds = await trigger.boundingBox();
    await page.mouse.click(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2);
    assert.deepEqual(await page.evaluate(() => window.firstStyleHits), centers.map(point => point.label));
    // Reproduce the fast in-game gesture; never wait for the option locator to become stable.
    await page.evaluate(() => new Promise(resolve => setTimeout(resolve, Math.max(0, 83 - (performance.now() - window.styleOpened)))));
    const ink = centers.find(point => point.label === 'Ink Bloom');
    await page.mouse.click(ink.x, ink.y);
    await page.waitForFunction(() => JSON.parse(document.querySelector('#fixture-controls output').textContent)
      .calls.some(call => call.id === 'dissolve_style'));
    assert.equal((await trigger.innerText()).trim(), ink.label);
    assert.equal(await combo.getAttribute('aria-expanded'), 'false');
    assert.deepEqual(await page.locator('#fixture-controls output').evaluate(el =>
      JSON.parse(el.textContent).calls.filter(call => call.id === 'dissolve_style').map(call => call.value)), ['ink']);
  });
}
