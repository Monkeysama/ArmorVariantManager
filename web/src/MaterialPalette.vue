<script setup lang="ts">
import { computed, shallowRef, watch } from 'vue';
import { ElButton, ElInput, ElOption, ElSelect } from '@reff/ui';
import type { Translate } from './i18n';
import type { PaletteComponent, PaletteParameter, PaletteTarget, PaletteValues, Perform } from './types';

const props = defineProps<{
  target: PaletteTarget;
  group: string;
  preset: string;
  values?: PaletteValues;
  busy: boolean;
  load: (target: PaletteTarget) => Promise<PaletteParameter[]>;
  perform: Perform;
  t: Translate;
}>();
const params = shallowRef<PaletteParameter[]>([]);
const paramName = shallowRef('');
const attempts = shallowRef(0);
const loading = shallowRef(false);
const error = shallowRef('');
const validation = shallowRef('');
const drafts = shallowRef<Record<string, string | undefined>>({});
const components = ['x', 'y', 'z', 'w'] as const;

watch([() => props.target, attempts], async ([target], _, onCleanup) => {
  let current = true;
  onCleanup(() => { current = false; });
  params.value = [];
  error.value = '';
  loading.value = true;
  try {
    const values = await props.load(target);
    if (!current) return;
    params.value = values;
    paramName.value = (values.find(param => props.values?.[param.name] !== undefined)
      ?? values.find(param => /color/i.test(param.name)) ?? values[0])?.name ?? '';
  } catch (reason) {
    if (current) error.value = reason instanceof Error ? reason.message : String(reason);
  } finally {
    if (current) loading.value = false;
  }
}, { immediate: true });
watch(paramName, () => { drafts.value = {}; validation.value = ''; });

const entries = computed(() => {
  const param = params.value.find(item => item.name === paramName.value);
  if (!param) return [];
  const override = props.values?.[param.name];
  const baseline = param.original ?? param.value;
  if (param.type === 'float') return [{ key: 'value', component: undefined, saved: typeof override === 'number' ? override : undefined,
    baseline: typeof baseline === 'number' ? baseline : undefined }];
  return components.map((component, i) => ({
    key: component, component, saved: typeof override === 'object' ? override[component] : undefined,
    baseline: Array.isArray(baseline) ? baseline[i] : undefined,
  }));
});
function setDraft(key: string, value: string | undefined) {
  drafts.value = { ...drafts.value, [key]: value };
}
async function save(key: string, component: PaletteComponent | undefined, remove: boolean) {
  const text = drafts.value[key];
  const value = remove ? undefined : text?.trim() ? Number(text) : NaN;
  if (!remove && (value === undefined || !Number.isFinite(value) || Math.abs(value) > 3.4028234663852886e38)) {
    validation.value = props.t('validNumber');
    return;
  }
  validation.value = '';
  if (await props.perform({
    kind: 'material-param', ...props.target, group: props.group, preset: props.preset, param: paramName.value,
    ...(component ? { component } : {}), ...(value !== undefined ? { value } : {}),
  })) setDraft(key, undefined);
}
</script>

<template>
  <section class="palette-editor" :aria-label="t('paletteEdit') + ' · ' + target.material">
    <p class="palette-preset">{{ t('palettePreset') }} <strong>{{ preset }}</strong></p>
    <p v-if="loading" class="palette-note" role="status">{{ t('paletteLoading') }}</p>
    <div v-else-if="error" class="palette-error" role="alert">
      <span>{{ error }}</span>
      <ElButton text @click="attempts++">{{ t('paletteRetry') }}</ElButton>
    </div>
    <p v-else-if="!params.length" class="palette-note" role="status">{{ t('paletteEmpty') }}</p>
    <template v-else>
      <ElSelect id="palette-parameter" v-model="paramName" filterable :aria-label="t('paletteParameter')" :disabled="busy" :teleported="false">
        <ElOption v-for="param in params" :key="param.name" :label="param.name" :value="param.name" />
      </ElSelect>
      <form v-for="entry in entries" :key="entry.key" class="palette-value" :class="{ 'palette-component': entry.component }" @submit.prevent="save(entry.key, entry.component, false)">
        <label :for="'palette-' + entry.key">{{ entry.component?.toUpperCase() ?? paramName }}</label>
        <ElInput :id="'palette-' + entry.key" inputmode="decimal" :disabled="busy"
          :model-value="drafts[entry.key] ?? String(entry.saved ?? entry.baseline ?? '')"
          @update:model-value="setDraft(entry.key, $event)" />
        <div class="palette-actions">
          <ElButton native-type="submit" :disabled="busy || drafts[entry.key] === undefined">{{ t('applyValue') }}</ElButton>
          <ElButton v-if="entry.saved !== undefined" text :disabled="busy" @click="save(entry.key, entry.component, true)">{{ t('paletteRemove') }}</ElButton>
          <span v-else class="palette-note">{{ t('paletteInherited') }}</span>
        </div>
      </form>
      <p v-if="validation" role="alert" class="palette-error">{{ validation }}</p>
    </template>
  </section>
</template>

<style scoped>
.palette-editor { background: var(--avm-panel); border-bottom: 1px solid var(--avm-line); padding: 8px; display: grid; gap: 6px; }
.palette-preset, .palette-note, .palette-error { margin: 0; overflow-wrap: anywhere; }
.palette-preset, .palette-note { color: var(--avm-muted); }
.palette-preset strong, .palette-component { grid-template-columns: 2em minmax(5em, 1fr) 11em; }
.palette-value label { color: var(--avm-ink); }
.palette-value { display: grid; grid-template-columns: minmax(2em, 1fr) minmax(5em, 1fr) auto; align-items: center; gap: 6px; }
.palette-component { grid-template-columns: 2em minmax(5em, 1fr) 11em; }
.palette-value label { overflow-wrap: anywhere; }
.palette-actions { display: flex; align-items: center; flex-wrap: wrap; gap: 4px; }
.palette-actions :deep(.el-button + .el-button) { margin-inline-start: 0; }
.palette-error { color: var(--avm-ink); }
@container (max-width: 21em) {
  .palette-value { grid-template-columns: minmax(2em, 1fr) minmax(5em, 2fr); }
  .palette-component { grid-template-columns: 2em minmax(5em, 1fr); }
  .palette-actions { grid-column: 2; }
}
</style>
