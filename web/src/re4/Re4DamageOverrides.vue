<script setup lang="ts">
import { computed, reactive } from 'vue';
import { ElColorPicker, ElOption, ElSelect, ElSwitch } from '@reff/ui';
import Re4Num from './Re4Num.vue';
import type { HitField, Re4Perform } from './types';
import type { Re4Translate } from './i18n';

const props = defineProps<{ fields: HitField[]; busy: boolean; perform: Re4Perform; t: Re4Translate }>();
const draft = reactive<Record<string, number>>({});
const groups = computed(() => {
  const map = new Map<string,HitField[]>();
  for (const f of props.fields) {
    if (!map.has(f.group)) map.set(f.group, []);
    map.get(f.group)!.push(f);
  }
  return [...map];
});
async function set(f: HitField, value: number | number[], on = true) {
  await props.perform({ kind:'damage-edit', op:'field', key:f.key, value, on });
  delete draft[f.key];
}
function hex(v: HitField['value']) {
  return Array.isArray(v) ? '#' + v.map(n => Math.round(n * 255).toString(16).padStart(2,'0')).join('') : '#ffffff';
}
function color(f: HitField, s: string | null) {
  if (s && /^#[\da-f]{6}$/i.test(s)) void set(f, [1,3,5].map(i => parseInt(s.slice(i,i+2), 16)/255));
}
</script>
<template>
  <div class="hit-fields">
    <strong>{{ t('fxOverrides') }}</strong>
    <p class="re4-lead">{{ t('fxOverrideHint') }}</p>
    <details v-for="[group, rows] in groups" :key="group" :open="group === groups[0]?.[0] || group === groups[1]?.[0]">
      <summary>{{ group }} <span class="re4-muted re4-small">{{ rows.filter(r => r.on).length }} / {{ rows.length }}</span></summary>
      <div v-for="f in rows" :key="f.key" class="override-row">
        <label :title="f.key"><input type="checkbox" :checked="f.on" :disabled="busy" @change="set(f, f.value, !f.on)" /> {{ f.label }}</label>
        <ElSwitch v-if="f.kind === 'bool'" size="small" :disabled="busy || !f.on" :model-value="f.value === 1" @change="v => set(f,v ? 1 : 0)" />
        <ElSelect v-else-if="f.kind === 'enum'" size="small" :disabled="busy || !f.on" :model-value="Number(f.value)" @change="v => set(f, Number(v))">
          <ElOption v-for="o in f.options" :key="o.value" :value="o.value" :label="o.label" />
        </ElSelect>
        <ElColorPicker v-else-if="f.kind === 'color'" :disabled="busy || !f.on" :model-value="hex(f.value)" @change="v => color(f,v)" />
        <template v-else>
          <input type="range" :aria-label="f.label" :min="f.min" :max="f.max" :step="(f.max ?? 1) <= 1 ? 0.001 : 0.01"
            :disabled="!f.on || busy" :value="draft[f.key] ?? f.value" @input="draft[f.key] = Number(($event.target as HTMLInputElement).value)"
            @change="set(f, Number(($event.target as HTMLInputElement).value))" />
          <Re4Num :value="draft[f.key] ?? Number(f.value)" :min="f.min" :max="f.max" :disabled="!f.on || busy" :aria-label="f.label"
            @preview="v => { draft[f.key] = v; }" @change="v => v !== undefined && (v === Number(f.value) ? void delete draft[f.key] : set(f,v))" />
        </template>
      </div>
    </details>
  </div>
</template>
<style scoped>
.hit-fields { margin-top: 14px; padding-top: 12px; border-top: 1px solid var(--el-border-color); }
details { border: 1px solid var(--el-border-color); border-radius: 5px; margin-top: 6px; padding: 0 10px; }
summary { cursor: pointer; padding: 8px 0; }
summary span { margin-left: 6px; }
.override-row { display: grid; grid-template-columns: minmax(140px, 16em) minmax(90px, 22em) 72px; align-items: center; gap: 10px; margin: 6px 0 10px; }
.override-row label { display: flex; align-items: center; gap: 6px; }
.override-row input { min-width: 0; accent-color: var(--el-color-primary); }
</style>
