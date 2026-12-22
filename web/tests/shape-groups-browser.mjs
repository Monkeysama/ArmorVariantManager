import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { join } from 'node:path';
import { chromium } from 'playwright-core';

let browser;
before(async () => { browser = await chromium.launch({ channel: process.env.AVM_BROWSER_CHANNEL || 'msedge' }); });
after(async () => { await browser?.close(); });

async function selectGame(page, game) {
  await page.locator('.workspace').waitFor();
  if (game === 'Rise') await page.getByRole('button',{name:'Rise only',exact:true}).click();
  await page.locator('.game-identity').getByText(game === 'Rise' ? '崛起' : '荒野', {exact:true}).waitFor();
}

for (const game of ['Rise', 'Wilds']) for (const width of [1280, 390]) {
  test(`${game} legacy SKS presets and member picker at ${width}px`, async t => {
    const page = await browser.newPage({viewport:{width, height:900}, reducedMotion:'reduce'});
    t.after(() => page.close());
    page.setDefaultTimeout(7000);
    await page.goto(new URL('/tests/fixture.html?shape-keys&controls&legacy-only',
      process.env.AVM_FIXTURE_URL || 'http://127.0.0.1:5178').href, {timeout:30000});
    const by = selector => page.locator(selector);
    await selectGame(page, game);
    await by('#fixture-controls').evaluate(el => { el.style.display = 'none'; });
    await by('.shape-panel').getByText(/旧 SKS 键组/).waitFor();
    assert.doesNotMatch(await by('.shape-panel').innerText(), /重新扫描|0\s*\/\s*0/);
    assert.equal(await by('.shape-filter').count(), 0);
    if (process.env.AVM_TEST_OUTPUT) await page.screenshot({path:join(process.env.AVM_TEST_OUTPUT,`${game}-legacy-${width}.png`), fullPage:true});
    await by('.modes .more').click();
    await by('.shape-tools').waitFor();
    await by('.edit-members-button').click();
    await by('.shape-tabs button:last-child').click();
    await by('.shape-row').filter({hasText:'Corset'}).waitFor();
    assert.equal(await by('.shape-panel').getByText(/旧 SKS 键组/).count(), 0);
  });

  test(`${game} mixed group, cancel, pure shape and visibility groups at ${width}px`, async t => {
    const page = await browser.newPage({viewport:{width, height:900}, reducedMotion:'reduce'});
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    const capture = async tag => {
      if (process.env.AVM_TEST_OUTPUT) await page.screenshot({path:join(process.env.AVM_TEST_OUTPUT,`${game}-${tag}-${width}.png`), fullPage:true});
    };
    t.after(async () => { if (!t.passed) await capture('error'); await page.close(); });
    page.setDefaultTimeout(7000);
    page.setDefaultNavigationTimeout(30000);
    await page.goto(new URL('/tests/fixture.html?shape-keys&controls',process.env.AVM_FIXTURE_URL || 'http://127.0.0.1:5178').href);
    const by = selector => page.locator(selector);
    const click = async selector => by(selector).first().click();
    await selectGame(page, game);
    await by('.shape-tabs').waitFor();
    await page.locator('#fixture-controls').evaluate(el => { el.hidden = true; el.style.display = 'none'; });
    assert.equal(await by('.sks-group-list').count(),0);
    await click('.new-group-button');
    await by('#group-name').fill('上衣');
    assert.ok(await by('.create-group-button').isDisabled());
    await click('.material-row .material-name[title="cape_outer"]');
    await by('.chosen-member').waitFor();
    await click('.shape-tabs button:last-child');
    const corset = by('.shape-row').filter({hasText:'Corset'});
    if (game === 'Wilds') {
      assert.equal(await by('.shape-adjust, .height-pane').count(),0);
      await corset.locator('.expand').click();
      const affected = await corset.locator('.shared').textContent();
      assert.match(affected, /身体 · ch03_001_0002/);
      assert.match(affected, /腰部 · ch03_001_0005/);
      await click('.filter-toggle');
      await by('.filter-fields select').first().selectOption('wst');
      assert.equal(await by('.shape-row').count(), 1);
      await by('.filter-fields select').first().selectOption('');
      await click('.filter-toggle');
      await by('.shape-filter input').fill('束腰');
      assert.equal(await by('.shape-row').count(),1);
      await by('.shape-filter input').fill('');
    }
    await corset.locator('.el-checkbox').click();
    await by('.chosen-member').nth(1).waitFor();
    if (game === 'Rise') {
      assert.match(await by('.chosen-member').nth(1).innerText(), /Corset/);
      assert.doesNotMatch(await by('.workspace').innerText(), /#ABCDEF01/);
      await by('.shape-filter input').fill('Corset');
      assert.equal(await by('.shape-row').count(),1);
      await by('.shape-filter input').fill('');
    }
    assert.equal(await by('.shape-panel input[type=range]').count(),0);
    await capture('picker');
    await click('.create-group-button');
    await by('.edit-members-button').waitFor();
    await click('.shape-tabs button:last-child');
    await corset.locator('input[type=range]').waitFor();
    assert.match(await corset.innerText(), /束腰 · Corset/);
    assert.doesNotMatch(await corset.innerText(), /#ABCDEF01/);
    assert.equal(await by('.shape-row').count(),1);
    assert.equal(await by('.shape-panel').getByText('组合选项').count(),0);
    await by('#preset-name').fill('收腰');
    await click('.preset-save-line button');
    await by('.preset-key').selectOption('3');
    await page.waitForFunction(() => document.querySelector('.preset-key')?.value === '3');
    const number = corset.locator('input[type=number]');
    await number.fill('0.8');
    await number.blur();
    await corset.getByText('归还', {exact:true}).waitFor();
    await click('.preset-save-line button');
    await by('.preset-key:enabled').waitFor();
    await capture('mixed');
    await click('.edit-members-button');
    await click('.chosen-member button');
    await by('.chosen-member').nth(1).waitFor({state:'detached'});
    await click('.cancel-group-button');
    await by('.edit-members-button').waitFor();
    await click('.edit-members-button');
    await by('.chosen-member').nth(1).waitFor();
    await click('.chosen-member button');
    await by('.chosen-member').nth(1).waitFor({state:'detached'});
    await click('.create-group-button');
    await by('.edit-members-button').waitFor();
    await corset.locator('input[type=range]').waitFor();
    assert.equal(await by('.shape-tabs, .material-row').count(),0);
    await capture('pure');
    await click('.edit-members-button');
    await click('.chosen-member button');
    await by('.chosen-member').waitFor({state:'detached'});
    await click('.shape-tabs button:first-child');
    await click('.material-row .el-checkbox:not(.is-disabled)');
    await by('.chosen-member').waitFor();
    await click('.create-group-button');
    await by('.edit-members-button').waitFor();
    assert.equal(await by('.shape-tabs, .shape-panel').count(),0);
    assert.deepEqual(errors,[]);
  });
}

test('Wilds shape tools, palette, preview and member selection remain separate', async t => {
  const page = await browser.newPage({viewport:{width:1500,height:940}, reducedMotion:'reduce'});
  t.after(() => page.close());
  page.setDefaultTimeout(8000);
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  const url = new URL('/tests/fixture.html?shape-keys&palette&preview&controls',process.env.AVM_FIXTURE_URL || 'http://127.0.0.1:5178');
  await page.goto(url.href, { timeout:30000 });
  const by = selector => page.locator(selector);
  const click = selector => by(selector).first().click();
  const status = () => by('#fixture-controls output').evaluate(el => JSON.parse(el.textContent));
  const palette = by('.view-options .el-checkbox').filter({hasText:'材质编辑模式'});
  await by('.portrait-viewport').waitFor();
  await by('#fixture-controls').evaluate(el => { el.hidden = true; el.style.display = 'none'; });
  await click('.shape-tabs button:last-child');
  await click('.filter-toggle');
  await by('.filters').getByText('仅自动表情').click();
  assert.equal(await by('.shape-row').count(),3);
  await by('.filters').getByText('仅自动表情').click();
  await click('.modes .more');
  await by('.shape-tools form select').first().selectOption('fade');
  await by('.shape-tools form select').last().selectOption('out');
  await by('.shape-tools form input').first().fill('125');
  await by('.shape-tools form input').last().fill('950');
  await click('.shape-tools form button');
  await by('.shape-tools form button:enabled').waitFor();
  const params=(await status()).calls.findLast(row => row.kind==='shape-tools');
  assert.deepEqual(params.timing,{mode:'fade',curve:'out',enter:125,exit:950});
  await palette.click();
  await by('.palette-workspace').waitFor();
  assert.equal(await by('.shape-panel,.shape-tabs').count(),0);
  await palette.click();
  await by('.new-group-button:visible').waitFor();
  await click('.new-group-button');
  await by('#group-name').waitFor();
  assert.ok(await palette.locator('input').isDisabled());
  await click('.shape-tabs button:last-child');
  await by('.shape-row').filter({hasText:'Corset'}).locator('.el-checkbox').click();
  await by('.chosen-member').waitFor();
  await by('#group-name').fill('上衣');
  if (process.env.AVM_TEST_OUTPUT) await page.screenshot({path:join(process.env.AVM_TEST_OUTPUT,'Wilds-preview-picker.png'),fullPage:true});
  await click('.cancel-group-button');
  await by('.new-group-button').waitFor();
  assert.equal(await by('.portrait-viewport').count(),1);
  const report=await status();
  assert.equal(report.previewRegistrations,1);
  assert.equal(report.previewRemovals,0);
  assert.ok(!report.calls.some(row => ['shape-value','shape-preview','material-param','material','mesh','create-group'].includes(row.kind)));
  assert.deepEqual(errors,[]);
});
