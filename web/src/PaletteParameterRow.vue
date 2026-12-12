<script setup lang="ts">
import { computed, onBeforeUnmount, shallowRef, useId } from 'vue';
import { ElButton, ElColorPicker } from '@reff/ui';
import { localized, type Translate } from './i18n';
import type { PaletteComponent, PaletteParameter, PaletteSource, PaletteValue } from './types';

const props = defineProps<{
  param: PaletteParameter;
  group: string;
  preset: string;
  busy: boolean;
  override?: PaletteValue;
  save: (value?: PaletteValue) => Promise<boolean>;
  t: Translate;
  english?: boolean;
}>();
const emit = defineEmits<{ source: [source: PaletteSource] }>();
const id = useId();
// 材质映射写的含义：行内显示「分组 · 名称」，注释、范围、选项和分量放在可展开的说明里。
const meaning = computed(() => {
  const value = props.param.meaning;
  if (!value) return undefined;
  const text = (item?: Parameters<typeof localized>[0]) => localized(item, !!props.english);
  const group = text(value.group), label = text(value.label);
  const details: string[] = [];
  for (const note of [text(value.groupNote), text(value.note)]) if (note) details.push(note);
  if (value.min !== undefined || value.max !== undefined) {
    details.push(props.t('paletteRange') + ' ' + (value.min ?? '') + ' – ' + (value.max ?? ''));
  }
  const options = Array.isArray(value.options) ? value.options : [];
  if (options.length) details.push(props.t('paletteOptions') + ': ' + options.map(option => option.value + ' = ' + text(option.label)).join(', '));
  const parts = Array.isArray(value.components) ? value.components : [];
  for (const part of parts) {
    const note = text(part.note);
    details.push(part.component.toUpperCase() + ': ' + text(part.label) + (note ? ' — ' + note : ''));
  }
  return { summary: group && label && group !== label ? group + ' · ' + label : label || group, details };
});
const showDetails = shallowRef(false);
const rgbComponents = ['x', 'y', 'z'] as const;
const components = [...rgbComponents, 'w'] as const;
const otherSources = computed(() => {
  const groups = new Map<string, { source: PaletteSource; channels: PaletteComponent[] }>();
  const restored = props.param.restored;
  for (const key of props.param.type === 'float' ? ['scalar'] as const : components) {
    const source = props.param.sources?.[key];
    if (!source || (source.group === props.group && source.preset === props.preset)
      || restored === true || (key !== 'scalar' && restored?.[key] !== undefined)) continue;
    const id = JSON.stringify([source.group, source.preset]);
    const item = groups.get(id) ?? { source, channels: [] };
    if (key !== 'scalar') item.channels.push(key);
    groups.set(id, item);
  }
  return groups;
});
const drafts = shallowRef<Partial<Record<'scalar' | PaletteComponent, string>>>({});
const invalid = shallowRef(false);
const failed = shallowRef(false);
let timer: number | undefined;
let sending: typeof drafts.value | undefined;
let queued = false;
let disposed = false;

onBeforeUnmount(() => {
  disposed = true;
  window.clearTimeout(timer);
});
const entries = computed(() => {
  const baseline = props.param.original ?? props.param.value;
  if (props.param.type === 'float') return [{ key: 'scalar' as const, component: undefined,
    saved: !props.param.restored && typeof props.override === 'number' ? props.override : undefined,
    baseline: typeof baseline === 'number' ? baseline : undefined }];
  const vector = typeof props.override === 'object' ? props.override : undefined;
  return components.map((component, index) => ({ key: component, component,
    saved: typeof props.param.restored === 'object' && props.param.restored[component] !== undefined
      ? undefined : vector?.[component],
    baseline: Array.isArray(baseline) ? baseline[index] : undefined }));
});
const color = computed(() => '#' + entries.value.slice(0, 3).map(entry => {
  const value = Number(drafts.value[entry.key] ?? entry.saved ?? entry.baseline ?? 0);
  const channel = Number.isFinite(value) ? Math.min(1, Math.max(0, value)) : 0;
  return Math.round(channel * 255).toString(16).padStart(2, '0');
}).join(''));
function chooseColor(value: string | null) {
  if (!value || !/^#[0-9a-f]{6}$/i.test(value)) return;
  const next = { ...drafts.value };
  rgbComponents.forEach((component, index) => {
    const start = 1 + index * 2;
    next[component] = String(Number((parseInt(value.slice(start, start + 2), 16) / 255).toFixed(5)));
  });
  drafts.value = next;
  invalid.value = false;
  void submit(true);
}
function label(component?: PaletteComponent) {
  return component ? props.param.name + ' ' + component.toUpperCase() : props.param.name;
}
function formatValue(value?: number) {
  return value === undefined ? '' : String(Number(value.toPrecision(7)));
}
function change(key: 'scalar' | PaletteComponent, event: Event) {
  invalid.value = false;
  failed.value = false;
  drafts.value = { ...drafts.value, [key]: (event.target as HTMLInputElement).value };
  window.clearTimeout(timer);
  timer = window.setTimeout(() => { void submit(); }, 240);
}
async function submit(final = false) {
  window.clearTimeout(timer);
  if (disposed) return;
  if (sending) { queued ||= drafts.value !== sending; return; }
  const submitted = drafts.value;
  if (!Object.keys(submitted).length) return;
  const values: Partial<Record<PaletteComponent, number>> = {};
  let scalar: number | undefined;
  for (const entry of entries.value) {
    const text = submitted[entry.key]?.trim();
    if (text === undefined) continue;
    // 等待小数点或指数后面的数字，避免按键进行到一半时替换输入。
    if (!final && !/^[+-]?(?:\d+(?:\.\d+)?|\.\d+)(?:[eE][+-]?\d+)?$/.test(text)) return;
    const value = text ? Number(text) : NaN;
    if (!Number.isFinite(value) || Math.abs(value) > 3.4028234663852886e38) {
      invalid.value = final;
      return;
    }
    if (entry.component) values[entry.component] = value;
    else scalar = value;
  }
  sending = submitted;
  failed.value = !(await props.save(scalar ?? values));
  sending = undefined;
  if (!failed.value) {
    const remaining = { ...drafts.value };
    for (const entry of entries.value) {
      if (remaining[entry.key] === submitted[entry.key]) delete remaining[entry.key];
    }
    drafts.value = remaining;
  }
  if (queued) {
    queued = false;
    void submit();
  }
}
async function remove() {
  window.clearTimeout(timer);
  queued = false;
  const submitted = drafts.value;
  if (!(await props.save())) return;
  if (drafts.value === submitted) drafts.value = {};
  invalid.value = false;
  failed.value = false;
}
</script>

<template>
  <form class="palette-parameter" :class="{ 'has-color': param.type === 'float4' }" :aria-labelledby="id + '-name'" @submit.prevent="submit(true)">
    <div class="parameter-name">
      <strong :id="id + '-name'">{{ param.name }}</strong>
      <span v-if="meaning?.summary" class="parameter-meaning">{{ meaning.summary }}</span>
      <button v-if="meaning?.details.length" type="button" class="parameter-info" :aria-expanded="showDetails"
        :aria-label="t('paletteDetails') + ' · ' + param.name" :title="t('paletteDetails')" @click="showDetails = !showDetails">i</button>
    </div>
    <div class="parameter-values" :class="{ 'parameter-vector': param.type === 'float4' }">
      <div v-if="param.type === 'float4'" class="parameter-color">
        <ElColorPicker class="parameter-swatch" :model-value="color" color-format="hex" append-to=".avm"
          popper-class="palette-color-popover" :persistent="false"
          :aria-label="t('paletteColor') + ' · ' + param.name" @change="chooseColor" />
        <label :for="id + '-x'">X</label>
      </div>
      <div v-for="entry in entries" :key="entry.key" class="parameter-value" :class="{ overridden: entry.saved !== undefined }">
        <label v-if="entry.component && entry.component !== 'x'" :for="id + '-' + entry.key">{{ entry.component.toUpperCase() }}</label>
        <div class="parameter-input">
          <input :id="id + '-' + entry.key" type="text" inputmode="decimal" spellcheck="false"
            :aria-label="label(entry.component)" :aria-invalid="invalid && drafts[entry.key] !== undefined ? true : undefined"
            :value="drafts[entry.key] ?? formatValue(entry.saved ?? entry.baseline)"
            @input="change(entry.key, $event)" @blur="submit(true)" @keydown.enter.prevent="submit(true)" />
        </div>
      </div>
    </div>
    <div class="parameter-actions">
      <button v-if="override !== undefined" type="button" class="parameter-reset"
        :aria-label="t('paletteRemove') + ' · ' + param.name" :title="t('paletteRemove')" @click="remove">
        <svg viewBox="0 0 16 16" aria-hidden="true" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round">
          <path d="M6 3 3 6l3 3M3 6h6a3.2 3.2 0 0 1 0 6H7" />
        </svg>
      </button>
    </div>
    <div v-if="otherSources.size" class="parameter-sources">
      <button v-for="[key, item] in otherSources" :key="key" type="button" class="parameter-source" :disabled="busy"
        @click="emit('source', item.source)">
        <span v-if="item.channels.length">{{ item.channels.join('/').toUpperCase() }} · </span>{{ t('paletteLiveSource') }}
        {{ item.source.group || t('main') }} / {{ item.source.preset }}
      </button>
    </div>
    <div v-if="showDetails && meaning?.details.length" class="parameter-details">
      <p v-for="(line, index) in meaning.details" :key="index">{{ line }}</p>
    </div>
    <p v-if="invalid" class="parameter-error" role="alert">{{ t('validNumber') }}</p>
    <div v-else-if="failed" class="parameter-error"><ElButton text @click="submit(true)">{{ t('paletteRetryEdit') }}</ElButton></div>
  </form>
</template>

<style scoped>
.palette-parameter { --palette-swatch-size: min(var(--avm-control-height), 2em);
  --palette-leading: calc(var(--palette-swatch-size) + 1.4em + 7px);
  display: grid; grid-template-columns: minmax(8em, 35%) minmax(0, 1fr) 1.8em; min-height: 38px;
  align-items: center; padding: 5px 0; gap: 6px 12px; border-bottom: 1px solid var(--avm-line); }
.parameter-name { display: flex; flex-wrap: wrap; align-items: center; gap: 3px 8px; min-width: 0; overflow-wrap: anywhere; }
.parameter-name strong { font-weight: 500; }
.parameter-meaning { color: var(--avm-muted); font-size: var(--reff-font-size-xs, 12px); }
.parameter-info { width: 1.4em; height: 1.4em; padding: 0; border: 1px solid var(--avm-line); border-radius: 50%;
  background: transparent; color: var(--avm-muted); font-size: var(--reff-font-size-xs, 12px); line-height: 1; }
.parameter-info[aria-expanded="true"] { color: var(--avm-ink); border-color: var(--avm-muted); }
.parameter-details { grid-column: 1 / -1; color: var(--avm-muted); font-size: var(--reff-font-size-xs, 12px); overflow-wrap: anywhere; }
.parameter-details p { margin: 0 0 2px; white-space: pre-line; }
.parameter-values { display: grid; grid-template-columns: minmax(0, 1fr); min-width: 0; gap: 5px; }
.parameter-vector { position: relative; grid-template-columns: repeat(4, minmax(0, 1fr)); }
.parameter-value { display: flex; min-width: 0; align-items: center; gap: 4px; color: var(--avm-muted); font-variant-numeric: tabular-nums; }
.has-color .parameter-name { padding-inline-end: calc(var(--palette-leading) - 12px); }
.parameter-color { position: absolute; inset-inline-end: 100%; inset-block-start: 0; margin-inline-end: 4px;
  display: flex; gap: 4px; align-items: center; min-height: calc(var(--avm-control-height) + 2px); }
.parameter-swatch { height: var(--palette-swatch-size); }
.parameter-swatch :deep(.el-color-picker__trigger) { width: var(--palette-swatch-size); height: var(--palette-swatch-size); padding: 2px; }
:global(.palette-color-popover .el-color-dropdown__link-btn) { display: none; }
.parameter-color label, .parameter-value label { font-size: var(--reff-font-size-xs, 12px); color: var(--avm-muted); }
.parameter-input { display: flex; flex: 1; min-width: 0; align-items: stretch; background: var(--avm-bg); border: 1px solid var(--avm-line); border-radius: 2px; }
.parameter-input:focus-within { box-shadow: inset 0 0 0 1px var(--avm-ink); }
.overridden .parameter-input { border-color: var(--avm-muted); }
.overridden input { font-weight: 600; }
.parameter-input input { flex: 1; width: 0; min-width: 0; min-height: var(--avm-control-height); border: 0;
  padding-inline: 5px; color: var(--avm-ink); background: transparent; outline: 0; }
.parameter-actions { align-self: start; }
.parameter-reset { display: grid; place-items: center; width: 100%; min-height: var(--avm-control-height); padding: 0;
  border: 1px solid var(--avm-line); border-radius: 2px; background: transparent; color: var(--avm-ink); }
.parameter-reset:hover { background: var(--avm-raised); }
.parameter-reset svg { width: 1em; height: 1em; }
.parameter-error { grid-column: 1 / -1; margin: 0; font-size: var(--reff-font-size-xs, 12px); }
.parameter-sources { grid-column: 1 / -1; display: flex; flex-wrap: wrap; gap: 3px 12px; }
.parameter-source { border: 0; padding: 0; background: transparent; color: var(--avm-ink);
  font-size: var(--reff-font-size-xs, 12px); text-align: start; text-decoration: underline; overflow-wrap: anywhere; }
@container (max-width: 33em) {
  .palette-parameter { grid-template-columns: minmax(0, 1fr) 1.8em; }
  .parameter-name { grid-column: 1 / -1; }
  .parameter-name { justify-content: space-between; }
  .has-color .parameter-name { padding-inline-end: 0; }
  .parameter-values { margin-inline-start: var(--palette-leading); }
}
@container (max-width: 21em) {
  .parameter-vector { grid-template-columns: repeat(2, minmax(0, 1fr)); }
}
@media (max-width: 500px) {
  .palette-parameter { grid-template-columns: minmax(0, 1fr) 1.8em; }
  .parameter-name { grid-column: 1 / -1; }
  .has-color .parameter-name { padding-inline-end: 0; }
  .parameter-values { margin-inline-start: var(--palette-leading); }
  .parameter-vector { grid-template-columns: repeat(2, minmax(0, 1fr)); }
}
</style>
