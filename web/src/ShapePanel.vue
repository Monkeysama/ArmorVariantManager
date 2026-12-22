<script setup lang="ts">
import { computed, ref, watch } from 'vue';
import { ElButton, ElCheckbox, ElInput } from '@reff/ui';
import ShapeTools from './ShapeTools.vue';
import type { Perform, ShapeChannel, ShapeKeyEditor as Editor, ShapePreview, Snapshot } from './types';
import type { Translate } from './i18n';

const props = defineProps<{
  snapshot: Snapshot; editor: Editor; busy: boolean; perform: Perform; preview: ShapePreview; t: Translate;
}>();
const search = ref('');
function channelTitle(row: ShapeChannel) {
  const raw = row.rawName || row.name;
  return row.label && row.label !== raw ? row.label + ' · ' + raw : raw;
}
const part = ref('');
const bound = ref(false);
const automatic = ref(false);
const mode = ref<'free' | 'more'>('free');
const filterOpen = ref(false);
const excluded = ref<string[]>([]);
const slot = ref('');
const expanded = ref(new Set<string>());
const categories = { expression: 'shapeExpression', face: 'shapeFace', body: 'shapeBody', clothing: 'shapeClothing', other: 'shapeOther' } as const;
const slots = { helm: 'shapeHead', body: 'shapeTorso', arm: 'shapeArms', wst: 'shapeWaist', leg: 'shapeLegs', other: 'shapeExtra' } as const;
const wildsSlots = ['other', 'arm', 'body', 'helm', 'leg', 'wst'] as const;
function slotOf(id: string) {
  if (props.snapshot.game === 'Wilds') {
    if (/^Player_Face/i.test(id)) return 'helm';
    const index = id.match(/^ch0[23]_\d+_\d{3}([1-5])$/i)?.[1];
    if (index) return wildsSlots[Number(index)];
  }
  const key = id.toLowerCase().match(/(?:^|_)(helm|body|arm|wst|leg)(?:[0-9_]|$)/)?.[1];
  return (key || 'other') as keyof typeof slots;
}
function partName(id: string) { return props.t(slots[slotOf(id)]) + ' · ' + id; }
function category(row: ShapeChannel) { return row.category || (row.expression ? 'expression' : 'other'); }
function switchMode(next: typeof mode.value) { mode.value = next; filterOpen.value = false; }
function reset(defaults: boolean) {
  search.value = ''; slot.value = ''; part.value = ''; bound.value = false; automatic.value = false;
  excluded.value = [];
  if (defaults) filterOpen.value = false;
}
function toggle(key: string) {
  excluded.value = excluded.value.includes(key) ? excluded.value.filter(k => k !== key) : [...excluded.value, key];
}
const draft = ref<{ name: string; value: number }>();
const owner = computed(() => props.snapshot.groups.find(row => row.name === props.snapshot.group)?.label ?? props.snapshot.group);
const preset = computed(() => props.snapshot.selectedPreset);
const channels = computed(() => props.editor.channels ?? []);
const allParts = computed(() => [...new Set(channels.value.flatMap(row => row.parts))]);
const parts = computed(() => allParts.value.filter(id => !slot.value || slotOf(id) === slot.value));
const slotNames = computed(() => [...new Set(allParts.value.map(slotOf))]);
const categoryNames = computed(() => [...new Set(channels.value.map(category))]);
const selectedCount = computed(() => categoryNames.value.filter(name => !excluded.value.includes(name)).length);
const filtered = computed(() => search.value.trim() || part.value || slot.value || bound.value || automatic.value || selectedCount.value !== categoryNames.value.length);
function marked(row: ShapeChannel) { return props.snapshot.selectionMode ? row.selected : row.saved !== undefined; }
const count = computed(() => channels.value.filter(marked).length);
const disabled = computed(() => props.busy || props.snapshot.suspended);
const shown = computed(() => {
  const needle = search.value.trim().toLowerCase();
  return channels.value.filter(row =>
    (!bound.value || marked(row)) &&
    (!automatic.value || row.expression) && !excluded.value.includes(category(row)) &&
    (!slot.value || row.parts.some(id => slotOf(id) === slot.value)) &&
    (!part.value || row.parts.includes(part.value)) &&
    [row.rawName || row.name, row.label || '', row.note || '', props.t(categories[category(row)]), ...row.parts.map(partName)].some(text => text.toLowerCase().includes(needle)));
});
watch(preset, () => { draft.value = undefined; });
watch([() => props.snapshot.group, () => props.snapshot.bodyId], () => {
  draft.value = undefined; expanded.value.clear(); reset(true); switchMode('free');
});
watch(parts, rows => { if (!rows.includes(part.value)) part.value = ''; });
watch(slotNames, names => { if (!names.some(s => s === slot.value)) slot.value = ''; });
watch(() => props.snapshot.selectionMode, () => {
  switchMode('free'); reset(true); draft.value = undefined;
});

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
    <div v-if="!snapshot.selectionMode" class="modes">
      <button class="part-row" :aria-pressed="mode === 'free'" @click="switchMode('free')">{{ t('shapeFree') }}</button>
      <button class="part-row more" :aria-pressed="mode === 'more'" @click="switchMode('more')">{{ t('shapeMore') }}</button>
    </div>
    <div class="shape-target">
      <span v-if="snapshot.selectionMode">{{ t('pickHint') }}</span>
      <span v-else><strong>{{ owner }}</strong> · {{ editor.working || !preset ? t('shapeWorking') : preset }}</span>
      <span v-if="!editor.legacyOnly">{{ t(snapshot.selectionMode ? 'selected' : 'shapeBound') }} {{ count }} / {{ channels.length }}</span>
    </div>
    <p v-if="editor.channelError || editor.failure" role="alert">{{ editor.channelError || editor.failure }}</p>
    <ShapeTools v-if="mode === 'more'" :snapshot="snapshot" :editor="editor" :perform="perform" :disabled="disabled" :t="t" />
    <template v-else-if="editor.legacyOnly">
      <p v-if="!editor.available">{{ t('sksUnavailable') }}</p>
      <p v-else-if="!editor.channelError && !editor.failure" class="empty-note">{{ t('shapeLegacyOnly') }}</p>
    </template>
    <template v-else>
      <div class="shape-filter">
        <ElInput v-model="search" clearable :placeholder="t('shapeSearch')" :aria-label="t('shapeSearch')" />
        <button class="part-row filter-toggle" :aria-expanded="filterOpen" :aria-pressed="!!filtered || filterOpen"
          @click="filterOpen = !filterOpen">{{ t(filtered ? 'shapeFilteredOn' : 'shapeFilter') }}</button>
      </div>
      <section v-if="filterOpen" class="filters">
        <div class="category-list">
          <ElCheckbox :model-value="selectedCount === categoryNames.length && !!selectedCount"
            :indeterminate="selectedCount > 0 && selectedCount < categoryNames.length"
            @change="excluded = selectedCount === categoryNames.length ? [...categoryNames] : []">{{ t('shapeAllCategories') }}</ElCheckbox>
          <ElCheckbox v-for="id in categoryNames" :key="id" :model-value="!excluded.includes(id)" @change="toggle(id)">{{ t(categories[id]) }}</ElCheckbox>
        </div>
        <div class="filter-fields">
          <select v-model="slot" :aria-label="t('shapePart')" @change="part = ''">
            <option value="">{{ t('shapePart') }}</option>
            <option v-for="id in slotNames" :key="id" :value="id">{{ t(slots[id]) }}</option>
          </select>
          <select v-model="part" :aria-label="t('shapeMesh')">
            <option value="">{{ t('shapeMesh') }}</option>
            <option v-for="id in parts" :key="id" :value="id">{{ id }}</option>
          </select>
        </div>
        <div class="filter-fields">
          <ElCheckbox v-model="bound">{{ t(snapshot.selectionMode ? 'selected' : 'shapeOnly') }}</ElCheckbox>
          <ElCheckbox v-if="channels.some(row => row.expression)" v-model="automatic">{{ t('shapeAutoOnly') }}</ElCheckbox>
        </div>
        <small>{{ t('shapeShared') }}</small>
        <div class="filter-fields">
          <ElButton @click="reset(false)">{{ t('shapeClear') }}</ElButton>
          <ElButton @click="reset(true)">{{ t('shapeResetFilter') }}</ElButton>
        </div>
      </section>
      <p v-if="!editor.available">{{ t('sksUnavailable') }}</p>
      <div class="parts-scroll">
        <p v-if="!shown.length && !editor.channelError && (editor.available || channels.length)" class="empty-note">{{ t(channels.length ? 'shapeFiltered' : 'shapeEmpty') }}</p>
        <div v-for="row in shown" :key="row.name" class="shape-row" :class="{ controlled: marked(row) }">
          <div class="shape-name">
            <button v-if="row.parts.length > 1" class="part-row expand" :aria-expanded="expanded.has(row.name)"
              @click="expanded.has(row.name) ? expanded.delete(row.name) : expanded.add(row.name)">{{ t(expanded.has(row.name) ? 'shapeCollapse' : 'shapeExpand') }}</button>
            <ElCheckbox v-if="snapshot.selectionMode" :model-value="!!row.selected" :aria-label="row.rawName || row.name"
              :disabled="disabled || (!row.selected && !!(row.owner || row.problem))"
              @change="on => perform({ kind: 'select-shape', group: snapshot.group, name: row.name, enabled: !!on })">
              {{ channelTitle(row) }}
            </ElCheckbox>
            <strong v-else :title="row.note">{{ channelTitle(row) }}</strong>
            <small v-if="row.expression" class="auto">{{ t('shapeAutomatic') }}</small>
            <small v-if="row.parts.length">{{ row.parts.length > 1 ? row.parts.length + ' ' + t('shapeMeshCount') : partName(row.parts[0]) }}</small>
          </div>
          <div v-if="expanded.has(row.name)" class="shared">
            <span v-for="id in row.parts" :key="id">{{ partName(id) }}</span>
            <small>{{ t('shapeShared') }}</small>
          </div>
          <small v-if="row.owner">{{ t('member') }} · {{ row.owner }}</small>
          <small v-else-if="snapshot.selectionMode && row.problem">{{ t(row.problem === 'ambiguous' ? 'shapeConflict' : 'shapeMissing') }}</small>
          <div v-else-if="!snapshot.selectionMode" class="shape-adjust">
            <template v-if="!row.blocked && !row.problem">
              <input type="range" min="0" max="1" step="0.001" :aria-label="row.rawName || row.name" :disabled="disabled || !editor.editable"
                :value="current(row)" @input="previewWeight(row, $event)" @change="commit(row, $event)" @pointercancel="draft = undefined" />
              <input type="number" min="0" max="1" step="0.001" :aria-label="row.rawName || row.name" :disabled="disabled || !editor.editable"
                :value="current(row).toFixed(3)" @change="commit(row, $event)" @keydown.enter="($event.target as HTMLInputElement).blur()" />
            </template>
            <span v-else class="problem">{{ row.blocked ? t('sksBlocked') + ' · ' + row.blocked : t(row.problem === 'ambiguous' ? 'shapeConflict' : 'shapeMissing') }}
              <template v-if="row.saved !== undefined"> · {{ row.saved.toFixed(3) }}</template>
            </span>
            <ElButton v-if="row.reclaimed && row.saved !== undefined && !row.blocked && !row.problem"
              :disabled="disabled || !editor.editable" @click="save(row,row.saved)">{{ t('shapeReclaim') }}</ElButton>
            <ElButton v-if="row.saved !== undefined" :disabled="disabled" @click="save(row)">{{ t('shapeRelease') }}</ElButton>
            <ElButton v-else-if="!row.problem && !row.blocked" :disabled="disabled || !editor.editable"
              @click="save(row, row.value)">{{ t('shapeTake') }}</ElButton>
          </div>
        </div>
      </div>
      <small v-if="!snapshot.selectionMode && channels.length">{{ t('shapeHint') }}</small>
    </template>
  </section>
</template>

<style scoped>
.shape-panel { display: flex; flex: 1; flex-direction: column; gap: 8px; min-height: 0; min-width: 0; }
.modes, .group-tabs, .shape-filter, .shape-target, .shape-adjust { display: flex; gap: 7px; align-items: center; }
.modes button { flex: 1; font-weight: 650; }
.modes .more, .filter-toggle { flex: 0 0 auto; min-width: 5.7em; }
.filters { display: grid; gap: 5px; padding: 8px; background: var(--avm-panel); border: 1px solid var(--avm-line);
  max-height: 55%; overflow-y: auto; flex-shrink: 0; }
.category-list, .filter-fields, .profile { display: flex; align-items: center; gap: 3px 10px; flex-wrap: wrap; }
.filters .el-checkbox { margin: 0; }
.filter-fields select, .profile select { flex: 1; min-width: 0; }
.shared { display: grid; gap: 4px; padding-inline-start: 1em; }
.shape-name .expand { min-height: 1.45em; padding: 1px 6px; font-size: .9em; }
.shape-name .auto { padding: 1px 5px; background: var(--avm-raised); }
.shape-name .auto + small { margin-left: 0; }
.group-tabs, .shape-target, .shape-filter { flex-wrap: wrap; }
.group-tabs { max-height: 25%; overflow: auto; }
.group-tabs button { max-width: 100%; overflow-wrap: anywhere; }
.shape-target { justify-content: space-between; gap: 4px; color: var(--avm-muted); overflow-wrap: anywhere; }
.shape-target strong { color: var(--avm-ink); }
.shape-filter .el-input { flex: 1 1 12em; min-width: 8em; }
.shape-filter .el-checkbox { margin: 0; }
.shape-row { display: grid; align-items: center; grid-template-columns: minmax(0, 1fr); gap: 6px 12px;
  padding: 10px 6px; border-bottom: 1px solid var(--avm-line); }
.shape-name { display: flex; flex-wrap: wrap; align-items: center; gap: 4px 8px; min-width: 0; overflow-wrap: anywhere; }
.shape-name strong { font-weight: 550; flex: 1 1 auto; }
.shape-name small { margin-left: auto; }
.controlled { background: color-mix(in srgb, var(--world-signal) 12%, var(--avm-panel)); box-shadow: inset 3px 0 var(--world-signal); padding-left: 10px; }
.shape-panel small, .problem { color: var(--avm-muted); font-size: .88em; }
.shape-panel p { margin: 0; }
.shape-name :deep(.el-checkbox) { min-width: 0; height: auto; white-space: normal; margin: 0; }
.shape-name :deep(.el-checkbox__label) { overflow-wrap: anywhere; }
.shape-adjust input[type=range], .problem { flex: 1; min-width: 0; margin: 0; accent-color: var(--avm-accent); overflow-wrap: anywhere; }
.shape-panel select, input[type=number] { background: var(--avm-panel); color: var(--avm-ink); font: inherit; border: 1px solid var(--avm-line);
  border-radius: 4px; padding: 4px 6px; max-width: 100%; min-height: var(--avm-control-height); }
input[type=number] { width: 5.7em; font-variant-numeric: tabular-nums; }
.controlled .el-button { --el-button-bg-color: var(--world-signal); --el-button-text-color: var(--world-on-signal); }
</style>
