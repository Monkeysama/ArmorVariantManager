<script setup lang="ts">
import { computed, ref, watch } from 'vue';
import { ElButton, ElCheckbox, ElInput } from '@reff/ui';
import ShapeKeyEditor from './ShapeKeyEditor.vue';
import type { Perform, ShapeChannel, ShapeKeyEditor as Editor, ShapePreview, Snapshot } from './types';
import type { Translate } from './i18n';

const props = defineProps<{
  snapshot: Snapshot; editor: Editor; busy: boolean; perform: Perform; preview: ShapePreview; t: Translate;
}>();
const search = ref('');
const part = ref('');
const bound = ref(false);
const automatic = ref(false);
const groupsOpen = ref(false);
const group = ref('');
const draft = ref<{ name: string; value: number }>();
const owner = computed(() => props.snapshot.groups.find(row => row.name === props.snapshot.group)?.label ?? props.snapshot.group);
const preset = computed(() => props.snapshot.selectedPreset);
const active = computed(() => props.editor.rows.find(row => row.name === group.value) ?? props.editor.rows[0]);
const channels = computed(() => props.editor.channels ?? []);
const parts = computed(() => [...new Set(channels.value.flatMap(row => row.parts))]);
const count = computed(() => channels.value.filter(row => row.saved !== undefined).length);
const disabled = computed(() => props.busy || !preset.value || props.snapshot.suspended);
const shown = computed(() => {
  const needle = search.value.trim().toLowerCase();
  return channels.value.filter(row =>
    (!bound.value || row.saved !== undefined) &&
    (!row.expression || row.saved !== undefined || automatic.value) &&
    (!part.value || row.parts.includes(part.value)) &&
    [row.name, ...row.parts].some(text => text.toLowerCase().includes(needle)));
});
watch([preset, () => props.snapshot.group, () => props.snapshot.bodyId], () => { draft.value = undefined; });
watch(parts, rows => { if (!rows.includes(part.value)) part.value = ''; });
watch(active, row => { if (!row) groupsOpen.value = false; });

function current(row: ShapeChannel) {
  return draft.value?.name === row.name ? draft.value.value : row.saved ?? row.value ?? 0;
}
function previewWeight(row: ShapeChannel, event: Event) {
  const input = event.target as HTMLInputElement;
  draft.value = { name: row.name, value: input.valueAsNumber };
  void props.preview({ name: row.name, value: input.valueAsNumber, preset: preset.value,
    bodyId: props.snapshot.bodyId, group: props.snapshot.group });
}
async function save(row: ShapeChannel, value?: number) {
  const pending = draft.value;
  await props.perform({ kind: 'shape-value', name: row.name, group: props.snapshot.group,
    preset: preset.value, ...(value !== undefined ? { value } : {}) });
  if (draft.value === pending) draft.value = undefined;
}
function commit(row: ShapeChannel, event: Event) {
  const input = event.target as HTMLInputElement;
  if (!Number.isFinite(input.valueAsNumber) || input.valueAsNumber < 0 || input.valueAsNumber > 1) {
    input.value = String(row.saved ?? row.value ?? 0);
    draft.value = undefined;
    return;
  }
  void save(row, input.valueAsNumber);
}
</script>

<template>
  <section class="shape-panel" :aria-label="t('shapePanel')">
    <div class="modes">
      <button class="part-row" :aria-pressed="!groupsOpen" @click="groupsOpen = false">{{ t('shapeFree') }}</button>
      <button v-if="active" class="part-row" :aria-pressed="groupsOpen" @click="groupsOpen = true">{{ t('shapeGroups') }}</button>
    </div>
    <template v-if="groupsOpen && active">
      <div class="group-tabs">
        <button v-for="row in editor.rows" :key="row.name" class="part-row" :aria-pressed="row.name === active.name"
          @click="group = row.name">{{ row.name }}</button>
      </div>
      <div class="parts-scroll">
        <ShapeKeyEditor :row="active" :editor="editor" :preset="preset" :group="snapshot.group" :group-label="owner"
          :disabled="disabled" :perform="perform" :t="t" />
      </div>
    </template>
    <template v-else>
      <div class="shape-target">
        <span v-if="preset">{{ t('sksBinding') }} <strong>{{ owner }} / {{ preset }}</strong></span>
        <span v-else>{{ t('sksChoosePreset') }}</span>
        <span>{{ t('shapeBound') }} {{ count }} / {{ channels.length }}</span>
      </div>
      <div class="shape-filter">
        <ElInput v-model="search" clearable :placeholder="t('shapeSearch')" :aria-label="t('shapeSearch')" />
        <select v-if="parts.length > 1" v-model="part" :aria-label="t('shapePart')">
          <option value="">{{ t('shapePart') }}</option>
          <option v-for="id in parts" :key="id" :value="id">{{ id }}</option>
        </select>
        <ElCheckbox v-model="bound">{{ t('shapeBound') }}</ElCheckbox>
        <ElCheckbox v-if="channels.some(row => row.expression)" v-model="automatic">{{ t('shapeAutomatic') }}</ElCheckbox>
      </div>
      <p v-if="editor.channelError || editor.failure" role="alert">{{ editor.channelError || editor.failure }}</p>
      <p v-if="!editor.available">{{ t('sksUnavailable') }}</p>
      <div class="parts-scroll">
        <p v-if="!shown.length" class="empty-note">{{ t(channels.length ? 'shapeFiltered' : 'shapeEmpty') }}</p>
        <div v-for="row in shown" :key="row.name" class="shape-row" :class="{ controlled: row.saved !== undefined }">
          <div class="shape-name">
            <strong>{{ row.name }}</strong>
            <small>{{ row.parts.join(' · ') }}{{ row.expression ? ' · ' + t('shapeAutomatic') : '' }}</small>
          </div>
          <div class="shape-adjust">
            <template v-if="!row.blocked && !row.problem">
              <input type="range" min="0" max="1" step="0.001" :aria-label="row.name" :disabled="disabled || !editor.editable"
                :value="current(row)" @input="previewWeight(row, $event)" @change="commit(row, $event)" @pointercancel="draft = undefined" />
              <input type="number" min="0" max="1" step="0.001" :aria-label="row.name" :disabled="disabled || !editor.editable"
                :value="current(row).toFixed(3)" @change="commit(row, $event)" @keydown.enter="($event.target as HTMLInputElement).blur()" />
            </template>
            <span v-else class="problem">{{ row.blocked ? t('sksBlocked') + ' · ' + row.blocked : t(row.problem === 'ambiguous' ? 'shapeConflict' : 'shapeMissing') }}
              <template v-if="row.saved !== undefined"> · {{ row.saved.toFixed(3) }}</template>
            </span>
            <ElButton v-if="row.saved !== undefined" :disabled="disabled" @click="save(row)">{{ t('shapeRelease') }}</ElButton>
            <ElButton v-else-if="!row.problem && !row.blocked" :disabled="disabled || !editor.editable"
              @click="save(row, row.value)">{{ t('shapeTake') }}</ElButton>
          </div>
        </div>
      </div>
      <small v-if="preset && channels.length">{{ t('shapeHint') }}</small>
    </template>
  </section>
</template>

<style scoped>
.shape-panel { display: flex; flex: 1; flex-direction: column; gap: 8px; min-height: 0; min-width: 0; }
.modes, .group-tabs, .shape-filter, .shape-target, .shape-adjust { display: flex; gap: 7px; align-items: center; }
.modes button { flex: 1; }
.group-tabs, .shape-target, .shape-filter { flex-wrap: wrap; }
.group-tabs { max-height: 25%; overflow: auto; }
.group-tabs button { max-width: 100%; overflow-wrap: anywhere; }
.shape-target { justify-content: space-between; gap: 4px; color: var(--avm-muted); overflow-wrap: anywhere; }
.shape-target strong { color: var(--avm-ink); }
.shape-filter .el-input { flex: 1 1 12em; min-width: 8em; }
.shape-filter .el-checkbox { margin: 0; }
.shape-row { display: grid; align-items: center; grid-template-columns: minmax(0, 1fr) minmax(16em, 1.4fr); gap: 6px 12px;
  padding: 10px 6px; border-bottom: 1px solid var(--avm-line); }
.shape-name { display: grid; gap: 3px; min-width: 0; overflow-wrap: anywhere; }
.shape-name strong { font-weight: 550; }
.controlled { background: color-mix(in srgb, var(--world-signal) 12%, var(--avm-panel)); box-shadow: inset 3px 0 var(--world-signal); padding-left: 10px; }
.shape-panel small, .problem { color: var(--avm-muted); font-size: .88em; }
.shape-panel p { margin: 0; }
.shape-adjust input[type=range], .problem { flex: 1; min-width: 0; margin: 0; accent-color: var(--avm-accent); overflow-wrap: anywhere; }
.shape-panel select, input[type=number] { background: var(--avm-panel); color: var(--avm-ink); font: inherit; border: 1px solid var(--avm-line);
  border-radius: 4px; padding: 4px 6px; max-width: 100%; min-height: var(--avm-control-height); }
input[type=number] { width: 5.7em; font-variant-numeric: tabular-nums; }
@container (max-width: 34em) {
  .shape-row { grid-template-columns: minmax(0, 1fr); }
}
</style>
