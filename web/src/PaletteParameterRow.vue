<script setup lang="ts">
import { computed, shallowRef, useId } from 'vue';
import { ElButton } from '@reff/ui';
import type { Translate } from './i18n';
import type { PaletteComponent, PaletteParameter, PaletteValue } from './types';

const props = defineProps<{
  param: PaletteParameter;
  override?: PaletteValue;
  busy: boolean;
  save: (value?: PaletteValue, component?: PaletteComponent) => Promise<boolean>;
  t: Translate;
}>();
const id = useId();
const components = ['x', 'y', 'z', 'w'] as const;
const drafts = shallowRef<Partial<Record<'scalar' | PaletteComponent, string>>>({});
const invalid = shallowRef(false);
const edited = computed(() => Object.keys(drafts.value).length > 0);
const entries = computed(() => {
  const baseline = props.param.original ?? props.param.value;
  if (props.param.type === 'float') return [{ key: 'scalar' as const, component: undefined,
    saved: typeof props.override === 'number' ? props.override : undefined,
    baseline: typeof baseline === 'number' ? baseline : undefined }];
  const vector = typeof props.override === 'object' ? props.override : undefined;
  return components.map((component, index) => ({ key: component, component,
    saved: vector?.[component], baseline: Array.isArray(baseline) ? baseline[index] : undefined }));
});
function label(component?: PaletteComponent) {
  return component ? props.param.name + ' ' + component.toUpperCase() : props.param.name;
}
function formatValue(value?: number) {
  return value === undefined ? '' : String(Number(value.toPrecision(7)));
}
function change(key: 'scalar' | PaletteComponent, event: Event) {
  invalid.value = false;
  drafts.value = { ...drafts.value, [key]: (event.target as HTMLInputElement).value };
}
async function submit() {
  if (props.busy || !edited.value) return;
  const values: Partial<Record<PaletteComponent, number>> = {};
  let scalar: number | undefined;
  for (const entry of entries.value) {
    const text = drafts.value[entry.key];
    if (text === undefined) continue;
    const value = text.trim() ? Number(text) : NaN;
    if (!Number.isFinite(value) || Math.abs(value) > 3.4028234663852886e38) {
      invalid.value = true;
      return;
    }
    if (entry.component) values[entry.component] = value;
    else scalar = value;
  }
  if (await props.save(scalar ?? values)) drafts.value = {};
}
async function remove(key: 'scalar' | PaletteComponent, component?: PaletteComponent) {
  if (!(await props.save(undefined, component))) return;
  const remaining = { ...drafts.value };
  delete remaining[key];
  drafts.value = remaining;
  invalid.value = false;
}
</script>

<template>
  <form class="palette-parameter" :aria-labelledby="id + '-name'" @submit.prevent="submit">
    <div class="parameter-name">
      <strong :id="id + '-name'">{{ param.name }}</strong>
      <ElButton v-if="edited" native-type="submit" :disabled="busy">{{ t('applyValue') }}</ElButton>
    </div>
    <div class="parameter-values" :class="{ 'parameter-vector': param.type === 'float4' }">
      <div v-for="entry in entries" :key="entry.key" class="parameter-value" :class="{ overridden: entry.saved !== undefined }">
        <label v-if="entry.component" :for="id + '-' + entry.key">{{ entry.component.toUpperCase() }}</label>
        <div class="parameter-input">
          <input :id="id + '-' + entry.key" type="text" inputmode="decimal" spellcheck="false"
            :aria-label="label(entry.component)" :aria-invalid="invalid && drafts[entry.key] !== undefined ? true : undefined"
            :disabled="busy" :value="drafts[entry.key] ?? formatValue(entry.saved ?? entry.baseline)"
            @input="change(entry.key, $event)" />
          <button v-if="entry.saved !== undefined" type="button" class="parameter-reset" :disabled="busy"
            :aria-label="t('paletteRemove') + ' · ' + label(entry.component)" :title="t('paletteRemove')"
            @click="remove(entry.key, entry.component)">
            <svg viewBox="0 0 16 16" aria-hidden="true" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round">
              <path d="M6 3 3 6l3 3M3 6h6a3.2 3.2 0 0 1 0 6H7" />
            </svg>
          </button>
        </div>
      </div>
    </div>
    <p v-if="invalid" class="parameter-error" role="alert">{{ t('validNumber') }}</p>
  </form>
</template>

<style scoped>
.palette-parameter { display: grid; grid-template-columns: minmax(8em, 35%) minmax(0, 1fr); min-height: 38px;
  align-items: center; padding: 5px 0; gap: 6px 12px; border-bottom: 1px solid var(--avm-line); }
.parameter-name { display: flex; flex-wrap: wrap; align-items: center; gap: 3px 8px; min-width: 0; overflow-wrap: anywhere; }
.parameter-name strong { font-weight: 500; }
.parameter-values { display: grid; grid-template-columns: minmax(0, 1fr); min-width: 0; gap: 5px; }
.parameter-vector { grid-template-columns: repeat(4, minmax(0, 1fr)); }
.parameter-value { display: flex; min-width: 0; align-items: center; gap: 4px; color: var(--avm-muted); font-variant-numeric: tabular-nums; }
.parameter-value label { font-size: var(--reff-font-size-xs, 12px); }
.parameter-input { display: flex; flex: 1; min-width: 0; align-items: stretch; background: var(--avm-bg); border: 1px solid var(--avm-line); border-radius: 2px; }
.parameter-input:focus-within { box-shadow: inset 0 0 0 1px var(--avm-ink); }
.overridden .parameter-input { border-color: var(--avm-muted); }
.overridden input { font-weight: 600; }
.parameter-input input { flex: 1; width: 0; min-width: 0; min-height: var(--avm-control-height); border: 0;
  padding-inline: 5px; color: var(--avm-ink); background: transparent; outline: 0; }
.parameter-reset { display: grid; place-items: center; padding: 0 3px; border: 0; border-inline-start: 1px solid var(--avm-line);
  background: transparent; color: var(--avm-ink); }
.parameter-reset:hover:not(:disabled) { background: var(--avm-active); }
.parameter-reset svg { width: 1em; height: 1em; }
.parameter-error { grid-column: 1 / -1; margin: 0; font-size: var(--reff-font-size-xs, 12px); }
@container (max-width: 33em) {
  .palette-parameter { grid-template-columns: minmax(0, 1fr); }
  .parameter-name { justify-content: space-between; }
}
@container (max-width: 21em) {
  .parameter-vector { grid-template-columns: repeat(2, minmax(0, 1fr)); }
}
@media (max-width: 500px) {
  .palette-parameter { grid-template-columns: minmax(0, 1fr); }
  .parameter-vector { grid-template-columns: repeat(2, minmax(0, 1fr)); }
}
</style>
