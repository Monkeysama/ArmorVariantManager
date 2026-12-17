<script setup lang="ts">
import { computed, ref, watch } from 'vue';
import { ElButton } from '@reff/ui';
import type { Perform, ShapeKeyEditor, ShapeTiming, Snapshot } from './types';
import type { Translate } from './i18n';

const props = defineProps<{ editor: ShapeKeyEditor; snapshot: Snapshot; disabled: boolean; perform: Perform; t: Translate }>();
const source = ref('');
const confirm = ref<'reset' | 'copy'>();
const timing = ref<ShapeTiming>({ mode: 'instant', enter: 300, exit: 300, curve: 'smooth' });
watch(() => JSON.stringify([props.snapshot.bodyId, props.snapshot.group, props.snapshot.selectedPreset, props.editor.timing]), () => {
  timing.value = { mode: 'instant', enter: 300, exit: 300, curve: 'smooth', ...props.editor.timing };
  confirm.value = undefined;
  source.value = '';
}, { immediate: true });
const sources = computed(() => (props.editor.sources ?? []).map(s => ({
  ...s, id: JSON.stringify([s.group, s.preset]), label: (props.snapshot.groups.find(g => g.name === s.group)?.label || s.group) + ' / ' + s.preset,
})));
const target = computed(() => sources.value.find(s => s.id === source.value));
const valid = computed(() => [timing.value.enter, timing.value.exit].every(n => Number.isInteger(n) && n >= 0 && n <= 60000));
async function submit(op: 'reset' | 'copy' | 'timing') {
  if (op === 'copy' && !target.value) return;
  if (await props.perform({ kind: 'shape-tools', op, group: props.snapshot.group, preset: props.snapshot.selectedPreset,
    ...(op === 'copy' ? { sourceGroup: target.value?.group, sourcePreset: target.value?.preset } : {}),
    ...(op === 'timing' ? { timing: { ...timing.value } } : {}) })) confirm.value = undefined;
}
</script>
<template>
  <div class="shape-tools parts-scroll">
    <div class="tool-line">
      <select v-model="source" :aria-label="t('shapeSource')" @change="confirm = undefined">
        <option value="">{{ t('shapeSource') }}</option>
        <option v-for="s in sources" :key="s.id" :value="s.id">{{ s.label }}</option>
      </select>
      <ElButton :disabled="disabled || !target" @click="confirm = 'copy'">{{ t('shapeCopy') }}</ElButton>
      <ElButton :disabled="disabled" @click="confirm = 'reset'">{{ t('shapeFollow') }}</ElButton>
    </div>
    <div v-if="confirm" class="delete-confirm" role="alert">
      <p>{{ t('shapeConfirm') }}</p>
      <div class="tool-line">
        <ElButton @click="confirm = undefined">{{ t('cancel') }}</ElButton>
        <ElButton :disabled="disabled || (confirm === 'copy' && !target)" @click="submit(confirm)">{{ t('shapeConfirmApply') }}</ElButton>
      </div>
    </div>
    <form @submit.prevent="submit('timing')">
      <strong>{{ t('shapeTiming') }}</strong>
      <div class="tool-line">
        <select v-model="timing.mode" :aria-label="t('shapeTiming')">
          <option value="instant">{{ t('shapeInstant') }}</option>
          <option value="dissolve">{{ t('shapeDissolve') }}</option>
          <option value="fade">{{ t('shapeFade') }}</option>
        </select>
        <select v-if="timing.mode !== 'instant'" v-model="timing.curve" :aria-label="t('shapeCurve')">
          <option value="linear">{{ t('shapeLinear') }}</option>
          <option value="smooth">{{ t('shapeSmooth') }}</option>
          <option value="in">{{ t('shapeIn') }}</option>
          <option value="out">{{ t('shapeOut') }}</option>
          <option value="step">{{ t('shapeStep') }}</option>
        </select>
      </div>
      <div v-if="timing.mode === 'fade'" class="tool-line">
        <label>{{ t('shapeEnter') }} <input v-model.number="timing.enter" type="number" step="1" min="0" max="60000" required /></label>
        <label>{{ t('shapeExit') }} <input v-model.number="timing.exit" type="number" step="1" min="0" max="60000" required /></label>
      </div>
      <ElButton type="primary" native-type="submit" :disabled="disabled || !valid">{{ t('shapeSave') }}</ElButton>
    </form>
  </div>
</template>
<style scoped>
.shape-tools { display: grid; align-content: start; gap: 12px; }
.tool-line { display: flex; gap: 6px; align-items: center; flex-wrap: wrap; }
.tool-line select, .tool-line label { flex: 1 1 9em; min-width: 0; }
.tool-line select, .tool-line input { color: var(--avm-ink); background: var(--avm-panel); border: 1px solid var(--avm-line);
  font: inherit; min-height: var(--avm-control-height); padding: 4px 6px; max-width: 100%; }
.tool-line input { width: 7em; }
form { display: grid; gap: 10px; justify-items: start; border-top: 1px solid var(--avm-line); padding-top: 12px; }
</style>
