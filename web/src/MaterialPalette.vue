<script setup lang="ts">
import { computed, shallowRef, watch } from 'vue';
import { ElButton, ElInput } from '@reff/ui';
import PaletteParameterRow from './PaletteParameterRow.vue';
import MdfActions from './MdfActions.vue';
import { localized, type Translate } from './i18n';
import type { LocalizedText, MdfPlan, MdfSelection, MdfStatus, PaletteAction, PaletteMeaning, PaletteParameter, PaletteParameters, PaletteProfileInfo, PaletteSource, PaletteTarget, PaletteValue, PaletteValues } from './types';

const props = defineProps<{
  target: PaletteTarget;
  partLabel?: string;
  group: string;
  preset: string;
  values?: PaletteValues;
  undoCount: number;
  busy: boolean;
  load: (target: PaletteTarget) => Promise<PaletteParameters>;
  planMdf: (selection: MdfSelection) => Promise<MdfPlan>;
  backupRevision: string;
  perform: (action: PaletteAction) => Promise<boolean>;
  t: Translate;
  english?: boolean;
}>();
const emit = defineEmits<{ back: []; source: [source: PaletteSource] }>();
const params = shallowRef<PaletteParameter[]>([]);
const mdf = shallowRef<MdfStatus>();
const profile = shallowRef<PaletteProfileInfo>();
const profileTitle = computed(() => {
  const titles = (Array.isArray(profile.value?.profiles) ? profile.value.profiles : [])
    .map(item => localized(item.label, !!props.english) || item.id);
  if (profile.value?.borrowed) titles.push(props.t('paletteBorrowed'));
  return titles.join(' + ');
});
const profileErrors = computed(() => Array.isArray(profile.value?.errors) ? profile.value.errors : []);
const mdfSelection = computed(() => ({ ...props.target, group: props.group, preset: props.preset }));
const query = shallowRef('');
const attempts = shallowRef(0);
const loading = shallowRef(false);
const error = shallowRef('');
const filter = computed(() => query.value.trim().toLowerCase());
// 材质映射写的含义：行内显示「分组 · 名称」，注释、范围、选项和分量放在可展开的说明里。
function formatMeaning(value?: PaletteMeaning) {
  if (!value) return undefined;
  const text = (item?: LocalizedText) => localized(item, !!props.english);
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
}

// 搜索和展开使用相同语言、相同文本。保留各行组件，过滤时不丢失编辑草稿。
const rows = computed(() => params.value.map(param => {
  const meaning = formatMeaning(param.meaning);
  const search = meaning ? [param.name, meaning.summary, ...meaning.details].join('\n') : param.name;
  return { param, meaning, search: search.toLowerCase() };
}));
const count = computed(() => rows.value.filter(row => row.search.includes(filter.value)).length);

watch([() => props.target, () => attempts.value, () => props.backupRevision], async ([target], [previousTarget], onCleanup) => {
  let current = true;
  onCleanup(() => { current = false; });
  if (target !== previousTarget || !params.value.length) {
    params.value = [];
    profile.value = undefined;
    query.value = '';
    loading.value = true;
  }
  error.value = '';
  try {
    const values = await props.load(target);
    if (current) {
      params.value = values.params;
      mdf.value = values.mdf;
      profile.value = values.profile;
    }
  } catch (reason) {
    if (current) error.value = reason instanceof Error ? reason.message : String(reason);
  } finally {
    if (current) loading.value = false;
  }
}, { immediate: true });

async function save(param: string, value?: PaletteValue) {
  const saved = await props.perform({
    kind: 'material-param', ...props.target, group: props.group, preset: props.preset, param,
    ...(value !== undefined ? { value } : {}),
  });
  if (saved && params.value.some(parameter => parameter.name === param && (parameter.restored || parameter.sources))) attempts.value++;
  return saved;
}
async function undo() {
  const saved = await props.perform({ kind: 'material-undo', bodyId: props.target.bodyId, group: props.group, preset: props.preset });
  if (saved && params.value.some(parameter => parameter.restored || parameter.sources)) attempts.value++;
  return saved;
}
</script>

<template>
  <section class="palette-panel" :aria-label="t('paletteParameters') + ' · ' + target.material" :aria-busy="loading">
    <header class="palette-heading">
      <div>
        <h2>{{ target.material }}</h2>
        <p>{{ t('palettePreset') }} <strong>{{ preset }}</strong><span v-if="partLabel"> · {{ partLabel.split(' [')[0] }}</span></p>
      </div>
      <div class="palette-history">
        <span role="status" class="count">{{ t('paletteHistory') }} {{ undoCount }}</span>
        <ElButton :disabled="!undoCount" @click="undo">{{ t('paletteUndo') }}</ElButton>
        <ElButton text :disabled="busy" @click="emit('back')">{{ t('paletteBack') }}</ElButton>
      </div>
    </header>
    <MdfActions v-if="mdf && !loading" :selection="mdfSelection" :status="mdf" :edited="!!values && Object.keys(values).length > 0"
      :busy="busy" :plan="planMdf" :perform="perform" :t="t" @cleared="attempts++" />
    <p v-if="!loading && profileTitle" class="palette-note">{{ t('paletteProfile') }}: {{ profileTitle }}</p>
    <p v-if="!loading && profileErrors.length" class="palette-note" role="alert">{{ t('paletteProfileErrors') }}: {{ profileErrors.join(', ') }}</p>
    <p v-if="loading" class="palette-note" role="status">{{ t('paletteLoading') }}</p>
    <div v-else-if="error" class="palette-error" role="alert">
      <span>{{ error }}</span>
      <ElButton text @click="attempts++">{{ t('paletteRetry') }}</ElButton>
    </div>
    <p v-else-if="!params.length" class="palette-note" role="status">{{ t('paletteEmpty') }}</p>
    <template v-else>
      <div class="palette-filter">
        <ElInput v-model="query" clearable :aria-label="t('paletteSearch')" :placeholder="t('paletteSearch')" />
        <span class="count">{{ filter ? count + ' / ' : '' }}{{ params.length }}</span>
      </div>
      <div class="palette-scroll">
        <PaletteParameterRow v-for="{ param, meaning, search } in rows" v-show="search.includes(filter)"
          :key="param.name" :param="param" :meaning="meaning"
          :group="group" :preset="preset" :busy="busy" :override="values?.[param.name]"
          :save="value => save(param.name, value)" :t="t" @source="emit('source', $event)" />
        <p v-if="!count" class="palette-note" role="status">{{ t('paletteNoMatches') }}</p>
      </div>
    </template>
  </section>
</template>

<style scoped>
.palette-panel { display: flex; flex-direction: column; gap: 8px; }
.palette-heading { display: flex; align-items: flex-start; justify-content: space-between; gap: 8px; }
.palette-heading h2 { font-size: inherit; margin: 0; overflow-wrap: anywhere; }
.palette-heading p, .palette-note { margin: 2px 0 0; color: var(--avm-muted); overflow-wrap: anywhere; }
.palette-heading strong { color: var(--avm-ink); font-weight: 600; }
.palette-heading .el-button { flex-shrink: 0; }
.palette-filter { display: flex; align-items: center; gap: 8px; }
.palette-filter .count { flex-shrink: 0; }
.palette-scroll { min-height: 0; overflow: auto; scrollbar-color: var(--avm-line) transparent; }
.palette-error { overflow-wrap: anywhere; }
@media (max-width: 760px) {
  .palette-scroll { max-height: 56vh; }
}
.palette-history { display: flex; align-items: center; flex-wrap: wrap; justify-content: flex-end; gap: 4px 8px; }
@container (max-width: 30em) {
  .palette-heading { flex-wrap: wrap; }
  .palette-history { justify-content: flex-start; }
}
</style>
