import { test } from 'node:test';
import assert from 'node:assert/strict';
import { effectScope, nextTick, shallowRef } from 'vue';
import { useDissolveStyle } from '../src/useDissolveStyle.ts';
import { withDissolveStyle } from '../src/snapshot.ts';

function fixture(value) {
  const field = shallowRef({ value });
  const calls = [];
  const scope = effectScope();
  const choice = scope.run(() => useDissolveStyle(() => field.value, style => new Promise(resolve => calls.push({ style, resolve }))));
  return { field, calls, scope, ...choice };
}

test('one click selects immediately, survives a stale reply, and follows subsequent snapshots', async () => {
  const f = fixture('silver');
  const saving = f.choose('ink');
  assert.equal(f.selected.value, 'ink');
  f.field.value = { value: 'silver' };
  await nextTick();
  assert.equal(f.selected.value, 'ink');
  f.calls[0].resolve(true);
  await saving;
  assert.equal(f.selected.value, 'ink');
  await f.choose('ink');
  assert.equal(f.calls.length, 1);
  for (const value of ['ink', 'amber']) {
    f.field.value = { value };
    await nextTick();
    assert.equal(f.selected.value, value);
  }
  f.scope.stop();
});

test('rapid changes send the first and last requested style, and failure restores the last saved selection', async () => {
  const f = fixture('silver');
  const saving = f.choose('amber');
  await f.choose('plain');
  await f.choose('ink');
  await f.choose('ink');
  assert.deepEqual(f.calls.map(call => call.style), ['amber']);
  f.field.value = { value: 'amber' };
  f.calls[0].resolve(true);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(f.selected.value, 'ink');
  assert.deepEqual(f.calls.map(call => call.style), ['amber', 'ink']);
  f.calls[1].resolve(false);
  await saving;
  assert.equal(f.selected.value, 'amber');
  assert.equal(f.saving.value, false);
  f.scope.stop();
});

test('a missing style defaults to silver, and removing the Rise control discards queued input', async () => {
  const f = fixture(undefined);
  assert.equal(f.selected.value, 'silver');
  const saving = f.choose('plain');
  await f.choose('ink');
  f.scope.stop();
  f.calls[0].resolve(true);
  await saving;
  assert.equal(f.calls.length, 1);
});

for (const sectionId of ['dissolve', 'transitions']) test(`a save receipt updates only the style in ${sectionId}`, () => {
  const original = { parts: [{}], groups: [{}], settings: { sections: [
    { id: 'general', fields: [] },
    { id: sectionId, fields: [{ id: 'dissolve_enabled', value: true }, { id: 'dissolve_style', value: 'silver' }] },
  ] } };
  const updated = withDissolveStyle(original, 'ink');
  const oldFields = original.settings.sections[1].fields;
  const newFields = updated.settings.sections[1].fields;
  assert.equal(newFields[1].value, 'ink');
  assert.equal(oldFields[1].value, 'silver');
  assert.equal(newFields[0], oldFields[0]);
  assert.equal(updated.settings.sections[0], original.settings.sections[0]);
  assert.equal(updated.parts, original.parts);
  assert.equal(updated.groups, original.groups);
});
