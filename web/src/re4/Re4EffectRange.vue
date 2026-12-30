<script setup lang="ts">
import { computed, ref } from 'vue';
import { ElButton } from '@reff/ui';
import type { Re4Translate } from './i18n';
import type { Re4Material, Re4Perform, Re4Slot, Re4Snapshot } from './types';

// 参与的材质：溶解与破损共用，按角色保存；不勾选等于全部
const props = defineProps<{ snapshot: Re4Snapshot; page: 'dissolve' | 'damage'; choices: { slot: Re4Slot; materials: Re4Material[] }[];
  visible: Set<string>; busy: boolean; perform: Re4Perform; t: Re4Translate }>();
const open = ref(false);
const useNotes = ref(true);
const selected = computed(() => props.snapshot.settings.effects?.[props.page] ?? []);
const available = computed(() => props.choices.flatMap(g => g.materials.map(m => g.slot.id + '/' + m.name)));
const parts = computed(() => {
  const groups = new Map<string, string[]>();
  for (const { slot, materials } of props.choices) for (const mat of materials) {
    const part = mat.part ?? mat.name;
    groups.set(part, [...(groups.get(part) ?? []), slot.id + '/' + mat.name]);
  }
  return [...groups].filter(([, keys]) => keys.length > 1);
});
const setScope = (keys: string[]) => props.perform({ kind: 'effect-scope', character: props.snapshot.character, page: props.page, keys });
function toggle(keys: string[]) {
  const set = new Set(selected.value);
  const clear = keys.every(k => set.has(k));
  for (const k of keys) clear ? set.delete(k) : set.add(k);
  void setScope([...set]);
}
</script>

<template>
  <div class="range">
    <div class="re4-row">
      <ElButton size="small" :aria-expanded="open" @click="open = !open">{{ open ? '−' : '+' }} {{ t('disPick') }} · {{ selected.length || t('fxAll') }}</ElButton>
      <ElButton v-if="selected.length" size="small" :disabled="busy" @click="setScope([])">{{ t('disClear') }}</ElButton>
      <span class="re4-small re4-muted">{{ t('fxRemember') }}</span>
    </div>
    <p v-if="selected.length && !selected.some(k => available.includes(k))" class="re4-lead">{{ t('fxNotHere') }}</p>
    <template v-if="open">
      <p class="re4-lead">{{ t(page === 'damage' ? 'fxDamageHint' : 'fxDissolveHint') }}</p>
      <div class="re4-row">
        <ElButton v-for="[note, key] in ([[false, 'disOriginalName'], [true, 'disNoteName']] as const)" :key="key" size="small"
          :type="useNotes === note ? 'primary' : undefined" :aria-pressed="useNotes === note" @click="useNotes = note">{{ t(key) }}</ElButton>
      </div>
      <div class="list">
        <div v-if="parts.length" class="re4-row">
          <span class="re4-muted">{{ t('disParts') }}</span>
          <ElButton v-for="[part, keys] in parts" :key="part" size="small" :disabled="busy"
            :type="keys.every(k => selected.includes(k)) ? 'primary' : undefined" @click="toggle(keys)">{{ part }}</ElButton>
        </div>
        <div v-for="{ slot, materials } in choices" :key="slot.id">
          <strong>{{ slot.label }}</strong>
          <div class="options">
            <label v-for="m in materials" :key="m.name" :class="{ 're4-muted': !visible.has(slot.id + '/' + m.name) }"
              :title="[useNotes ? m.name : m.note, !visible.has(slot.id + '/' + m.name) && t('fxHidden')].filter(Boolean).join(' · ')">
              <input type="checkbox" :disabled="busy" :checked="selected.includes(slot.id + '/' + m.name)" @change="toggle([slot.id + '/' + m.name])" />
              {{ useNotes && m.note?.trim() ? m.note : m.name }}
              <span v-if="page === 'dissolve' && m.shapeTest" class="mark" :title="t('scanCompat')">◆</span>
            </label>
          </div>
        </div>
      </div>
    </template>
  </div>
</template>

<style scoped>
.range { display: grid; gap: 6px; min-width: 0; }
.range .el-button + .el-button { margin-left: 0; }
.list { max-height: 14em; overflow: auto; }
.options { display: flex; flex-wrap: wrap; gap: 6px 16px; margin: 6px 0 10px; overflow-wrap: anywhere; }
.options label { display: inline-flex; align-items: center; gap: 4px; cursor: pointer; }
.options input { accent-color: var(--el-color-primary); }
.mark { color: var(--el-color-primary); font-size: .8em; }
</style>
