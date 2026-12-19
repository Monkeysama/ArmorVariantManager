<script setup lang="ts">
import { computed, shallowRef, watch } from 'vue';
import { ElButton, ElCheckbox, ElInput, ElTag } from '@reff/ui';
import ImportPresetPane from './ImportPresetPane.vue';
import ShapeKeyEditor from './ShapeKeyEditor.vue';
import type { Imports, Perform, Snapshot } from './types';
import type { Translate } from './i18n';
import { useCatalogSort, type CatalogList } from './useCatalogSort';

const props = defineProps<{ snapshot: Snapshot; active: boolean; busy: boolean; perform: Perform; loadImports: () => Promise<Imports>; t: Translate }>();
const emit = defineEmits<{ notice: [message: string] }>();
const groupName = shallowRef('');
const presetName = shallowRef(props.snapshot.selectedPreset);
const confirmation = shallowRef<{ kind: 'delete-group' | 'delete-preset'; name: string } | null>(null);
const disabled = computed(() => props.busy || !props.snapshot.bodyId);
// 条件目标包含整件装备的预设，当前列表只包含选中的分组。
const showFind = computed(() => props.active && !!props.snapshot.bodyId && !props.snapshot.suspended
  && !props.snapshot.presets.length
  && props.snapshot.conditions?.targets.every(target => target.presets.length === 0) === true);
const groups = computed(() => [
  ...props.snapshot.groups.filter(item => item.name === ''),
  ...props.snapshot.groups.filter(item => item.name !== '' && item.global),
  ...props.snapshot.groups.filter(item => item.name !== '' && !item.global),
]);
const customGroups = computed(() => groups.value.filter(item => item.name !== '' && !item.global));
const group = computed(() => props.snapshot.groups.find(item => item.name === props.snapshot.group));
const selected = computed(() => props.snapshot.presets.find(item => item.name === props.snapshot.selectedPreset));
const sksGroup = shallowRef<string | null>(null);
const sksRows = computed(() => props.snapshot.game !== 'Wilds' || !props.snapshot.bodyId || props.snapshot.weapon || props.snapshot.selectionMode || props.snapshot.suspended
  ? [] : props.snapshot.shapeKeys?.rows ?? []);
const activeSks = computed(() => sksRows.value.find(row => row.name === sksGroup.value));
const unified = computed(() => props.snapshot.game === 'Rise' && !props.snapshot.weapon);
const picking = computed(() => unified.value && props.snapshot.selectionMode);
const editing = computed(() => props.snapshot.shapeKeys?.editingGroup);
const selectedKeys = computed(() => props.snapshot.shapeKeys?.channels?.filter(item => item.selected) ?? []);
const selectedMaterials = computed(() => Object.entries(props.snapshot.pending).flatMap(([part, items]) => {
  const row = props.snapshot.parts.find(p => String(p.index) === part);
  return Object.keys(items).filter(name => items[name]).map(name => ({
    part, name, label: row?.label.split(' [')[0] ?? part, missing: !row?.materials.some(m => m.name === name),
  }));
}));
const selectionCount = computed(() => selectedMaterials.value.length + selectedKeys.value.length);
const showGlobalHint = computed(() => !props.snapshot.selectionGlobal && props.snapshot.parts.some(part =>
  part.materials.some(material => material.owner),
));
const selectionHint = computed(() => {
  if (unified.value) return 'shapeGroupHint';
  return showGlobalHint.value ? 'selectionNeedsGlobal' : 'selectionHelp';
});
const canCreate = computed(() => !disabled.value && (!picking.value || selectionCount.value > 0) && !!(editing.value || groupName.value.trim()));
watch([() => props.snapshot.bodyId, () => props.snapshot.group], () => { confirmation.value = null; });
watch([() => props.snapshot.game, () => props.snapshot.bodyId, () => props.snapshot.weapon, () => props.snapshot.selectionMode], () => {
  groupName.value = '';
});
watch([() => props.snapshot.game, () => props.snapshot.bodyId, () => props.snapshot.weapon, () => props.snapshot.group,
  () => props.snapshot.selectedPreset, () => props.snapshot.suspended, () => props.snapshot.selectionMode], () => {
  sksGroup.value = null;
});
watch(activeSks, row => { if (!row) sksGroup.value = null; });

function sortable(list: CatalogList, name: string) {
  return props.active && !picking.value && !activeSks.value && !props.snapshot.suspended && !disabled.value
    && (list === 'group' ? customGroups.value : props.snapshot.presets).some(item => item.name === name);
}
const { begin: beginDrag, cancel: cancelDrag, acceptClick, rowClass } = useCatalogSort({ sortable,
  commit: (list, name, target, after) => props.perform({ kind: list === 'group' ? 'reorder-group' : 'reorder-preset',
    name, target, after, group: props.snapshot.group, weapon: props.snapshot.weapon }),
});
watch([() => props.snapshot.game, () => props.snapshot.bodyId, () => props.snapshot.weapon, () => props.snapshot.group,
  () => props.snapshot.selectionMode, () => props.snapshot.suspended, () => props.busy, () => props.active, sksGroup], cancelDrag, { flush: 'sync' });

async function moveWithKey(event: KeyboardEvent, list: CatalogList, name: string) {
  if (!event.altKey || (event.key !== 'ArrowUp' && event.key !== 'ArrowDown') || !sortable(list, name)) return;
  event.preventDefault();
  const names = (list === 'group' ? customGroups.value : props.snapshot.presets).map(item => item.name);
  const index = names.indexOf(name), target = names[index + (event.key === 'ArrowUp' ? -1 : 1)];
  if (target) await props.perform({ kind: list === 'group' ? 'reorder-group' : 'reorder-preset', name,
    target, after: event.key === 'ArrowDown', group: props.snapshot.group, weapon: props.snapshot.weapon });
}

async function startGroup() {
  if (await props.perform({ kind: 'selection', enabled: true })) confirmation.value = null;
}

async function chooseGroup(name: string) {
  if (activeSks.value) {
    sksGroup.value = null;
    if (name === props.snapshot.group) return;
  }
  if (await props.perform({ kind: 'group', name })) presetName.value = '';
}
function chooseSksGroup(name: string) {
  confirmation.value = null;
  sksGroup.value = name;
}
async function choosePreset(name: string) {
  if (await props.perform({ kind: 'preset', name })) presetName.value = name;
}
async function create() {
  if (!canCreate.value) return;
  const name = editing.value || groupName.value.trim();
  const wasEditing = !!editing.value;
  if (await props.perform({ kind: 'create-group', name, global: props.snapshot.selectionGlobal, editing: editing.value })) {
    groupName.value = ''; emit('notice', `${props.t(wasEditing ? 'saved' : 'created')} · ${name}`);
  }
}
async function save() {
  const name = presetName.value.trim();
  if (name && await props.perform({ kind: 'save', name })) emit('notice', `${props.t('saved')} · ${name}`);
}
async function remove() {
  const target = confirmation.value;
  if (target && await props.perform(target)) {
    confirmation.value = null;
    if (target.kind === 'delete-preset') presetName.value = '';
  }
}
</script>

<template>
  <section v-show="active" class="pane groups-pane" :aria-label="t('groups')">
    <div class="pane-heading"><h2>{{ t('groups') }}</h2><span class="count">{{ groups.length + sksRows.length }}</span></div>
    <div class="catalog-list" @dragstart.prevent>
      <div v-for="item in groups" :key="item.name" class="sortable-row" :class="rowClass('group', item.name)"
        data-sort-list="group" :data-sort-name="item.name">
      <button class="catalog-row" :aria-pressed="!activeSks && snapshot.group === item.name" :disabled="disabled || picking"
        :draggable="false" :data-sortable="sortable('group', item.name)" :aria-keyshortcuts="item.name && !item.global ? 'Alt+ArrowUp Alt+ArrowDown' : undefined"
        @pointerdown="beginDrag($event, 'group', item.name)"
        @keydown="moveWithKey($event, 'group', item.name)" @click="acceptClick($event) && chooseGroup(item.name)">
        <span class="row-name" :title="item.label">{{ item.label }}</span><span v-if="item.global" class="row-tag">{{ t('global') }}</span>
        <svg v-if="item.name && !item.global" class="drag-handle" viewBox="0 0 16 16" :aria-label="t('sort')" role="img"><path d="M5 3h1m4 0h1M5 8h1m4 0h1M5 13h1m4 0h1" /></svg>
      </button>
      </div>
      <div v-if="sksRows.length" class="sks-group-list" role="group" :aria-label="t('sksLink')">
        <button v-for="row in sksRows" :key="row.name" class="catalog-row" :aria-pressed="activeSks?.name === row.name"
          :disabled="disabled" @click="chooseSksGroup(row.name)">
          <span class="row-name" :title="row.name">{{ row.name }}</span><span class="row-tag">SKS</span>
        </button>
      </div>
    </div>
    <div v-if="!activeSks" class="pane-actions"><strong class="action-heading">{{ t('groupActions') }}</strong>
      <template v-if="!snapshot.selectionMode">
        <ElButton class="new-group-button" :disabled="disabled" @click="startGroup">{{ t('newGroup') }}</ElButton>
        <ElButton v-if="unified && snapshot.group" class="edit-members-button" :disabled="disabled"
          @click="perform({kind:'edit-members',group:snapshot.group})">{{ t('editMembers') }}</ElButton>
      </template>
      <template v-else>
        <p class="field-note">{{ t('selected') }} {{ selectionCount }} · {{ t(selectionHint) }}</p>
        <strong v-if="editing">{{ t('editMembers') }} · {{ editing }}</strong>
        <template v-else>
        <label for="group-name" class="field-label">{{ t('groupName') }}</label>
        <ElInput id="group-name" v-model="groupName" :disabled="disabled" @keyup.enter="create" />
        <ElCheckbox class="global-group-toggle" :model-value="snapshot.selectionGlobal" :disabled="disabled"
          @change="(value: boolean | string | number) => perform({ kind: 'selection-global', enabled: !!value })">{{ t('global') }}</ElCheckbox>
        </template>
        <div class="button-pair">
          <ElButton class="create-group-button" :disabled="!canCreate" @click="create">{{ t(editing ? 'confirm' : 'create') }}</ElButton>
          <ElButton class="cancel-group-button" :disabled="disabled" @click="perform({ kind: 'selection', enabled: false })">{{ t('cancel') }}</ElButton>
        </div>
      </template>
      <ElButton v-if="!picking" class="quiet-danger" :disabled="disabled || snapshot.group === ''" @click="confirmation = { kind: 'delete-group', name: snapshot.group }">{{ t('delete') }}{{ ' · ' + (group?.label ?? '') }}</ElButton>
      <div v-if="!picking && confirmation?.kind === 'delete-group'" class="delete-confirm" role="alert">
        <p>{{ t('confirmDelete') }}「{{ confirmation.name }}」？</p>
        <div class="button-pair"><ElButton @click="confirmation = null">{{ t('cancel') }}</ElButton><ElButton :disabled="disabled" @click="remove">{{ t('confirm') }}</ElButton></div>
      </div>
    </div>
  </section>
  <section v-show="active" class="pane presets-pane" :aria-label="t(activeSks ? 'sksOptions' : 'presets')">
    <template v-if="picking">
      <div class="pane-heading"><h2>{{ t('selectedMembers') }}</h2><span class="count">{{ selectionCount }}</span></div>
      <div class="catalog-list chosen-members">
        <p v-if="!selectionCount" class="empty-note">{{ t('pickHint') }}</p>
        <strong v-if="selectedMaterials.length">{{ t('meshView') }} · {{ selectedMaterials.length }}</strong>
        <div v-for="item in selectedMaterials" :key="JSON.stringify([item.part,item.name])" class="chosen-member">
          <span>{{ item.name }}<small>{{ item.label }}{{ item.missing ? ' · ' + t('shapeMissing') : '' }}</small></span>
          <ElButton :disabled="disabled" @click="perform({ kind:'remove-member',group:snapshot.group,part:item.part,name:item.name })">{{ t('removeMember') }}</ElButton>
        </div>
        <strong v-if="selectedKeys.length">{{ t('shapePanel') }} · {{ selectedKeys.length }}</strong>
        <div v-for="key in selectedKeys" :key="key.name" class="chosen-member">
          <span>{{ key.name }}<small v-if="key.problem || key.label">{{ key.problem ? t('shapeMissing') : key.label }}</small></span>
          <ElButton :disabled="disabled" @click="perform({ kind:'select-shape',group:snapshot.group,name:key.name,enabled:false })">{{ t('removeMember') }}</ElButton>
        </div>
      </div>
      <p v-if="editing" class="field-note">{{ t('memberPrune') }}</p>
    </template>
    <ShapeKeyEditor v-else-if="activeSks && snapshot.shapeKeys" :row="activeSks" :editor="snapshot.shapeKeys"
      :preset="selected?.name" :group="snapshot.group" :group-label="group?.label ?? t('main')"
      :disabled="disabled" :perform="perform" :t="t" />
    <template v-else>
    <div class="pane-heading"><h2>{{ group?.label ?? t('main') }} · {{ t('presets') }}</h2><span class="count">{{ snapshot.presets.length }}</span></div>

    <div class="catalog-list" @dragstart.prevent>
      <div v-for="item in snapshot.presets" :key="item.name" class="sortable-row" :class="rowClass('preset', item.name)"
        data-sort-list="preset" :data-sort-name="item.name">
      <button class="catalog-row preset-row" :aria-pressed="snapshot.selectedPreset === item.name" :disabled="disabled"
        :draggable="false" :data-sortable="sortable('preset', item.name)" aria-keyshortcuts="Alt+ArrowUp Alt+ArrowDown"
        @pointerdown="beginDrag($event, 'preset', item.name)"
        @keydown="moveWithKey($event, 'preset', item.name)" @click="acceptClick($event) && choosePreset(item.name)">
        <span class="row-name" :title="item.name">{{ item.name }}</span>
        <ElTag v-if="item.default" class="avm-tag tag-default" size="small">{{ t('default') }}</ElTag>
        <span v-if="item.active" class="active-dot" :title="t('active')" :aria-label="t('active')"></span>
        <svg class="drag-handle" viewBox="0 0 16 16" :aria-label="t('sort')" role="img"><path d="M5 3h1m4 0h1M5 8h1m4 0h1M5 13h1m4 0h1" /></svg>
      </button>
      </div>
      <p v-if="!snapshot.presets.length" class="empty-note">{{ t('none') }}</p>
    </div>
    <form class="pane-actions" @submit.prevent="save">
      <label for="preset-name" class="field-label">{{ t('presetName') }}</label>
      <div class="preset-save-line">
        <ElInput id="preset-name" v-model="presetName" :disabled="disabled" />
        <ElButton type="primary" native-type="submit" :disabled="disabled || !presetName.trim()">{{ t('save') }}</ElButton>
      </div>
      <div class="button-pair">
        <ElButton :disabled="disabled || !selected" @click="confirmation = { kind: 'delete-preset', name: snapshot.selectedPreset }">{{ t('delete') }}</ElButton>
        <ElButton :disabled="disabled || !selected" @click="perform({ kind: 'default', name: snapshot.selectedPreset })">{{ t('setDefault') }}</ElButton>
      </div>
      <select v-if="snapshot.game === 'Rise' && !snapshot.weapon && selected" class="preset-key"
        :aria-label="t('noKey')" :value="selected.hotkey ?? 0" :disabled="disabled"
        @change="perform({kind:'preset-key',group:snapshot.group,name:selected.name,key:Number(($event.target as HTMLSelectElement).value)})">
        <option value="0">{{ t('noKey') }}</option>
        <option v-for="key in 12" :key="key" :value="key">Ctrl+F{{ key }}</option>
      </select>
      <div v-if="confirmation?.kind === 'delete-preset'" class="delete-confirm" role="alert">
        <p>{{ t('confirmDelete') }}「{{ confirmation.name }}」？</p>
        <div class="button-pair"><ElButton @click="confirmation = null">{{ t('cancel') }}</ElButton><ElButton :disabled="disabled" @click="remove">{{ t('confirm') }}</ElButton></div>
      </div>

    </form>
    </template>
    <Teleport to="#file-tools">
      <ImportPresetPane v-if="snapshot.game === 'Rise' && !picking && snapshot.canImport" :snapshot="snapshot" :busy="busy" :perform="perform" :load-imports="loadImports" :t="t" @imported="presetName = ''" />
      <ElButton v-if="!picking && showFind" :disabled="disabled" @click="perform({ kind: 'find' })">{{ t('find') }}</ElButton>
    </Teleport>
  </section>
</template>

<style scoped>
.preset-key { width:100%; font:inherit; color:inherit; background:var(--avm-surface, Canvas); border:1px solid var(--avm-line); padding:4px; }
.chosen-members > strong { display:block; padding: .65em 0 .35em; }
.chosen-member { display:flex; align-items:center; gap:6px; padding:6px 0; border-bottom:1px solid var(--avm-line); }
.chosen-member span { flex:1; min-width:0; overflow-wrap:anywhere; }
.chosen-member small { display:block; color:var(--avm-muted); margin-top:3px; }
.chosen-member .el-button { flex:none; padding-inline:.5em; }
.sks-group-list { flex-shrink: 0; margin-top: 8px; padding-top: 4px; border-top: 1px solid var(--avm-line); }
</style>
