<script setup lang="ts">
import { computed, shallowRef, watch } from 'vue';
import { ElButton, ElCheckbox } from '@reff/ui';
import ConditionNumber from './ConditionNumber.vue';
import ConditionSelect from './ConditionSelect.vue';
import DissolveStyleSetting from './DissolveStyleSetting.vue';
import type { SettingField, SettingValue } from './types';
import type { Translate } from './i18n';

const props = defineProps<{ field: SettingField; disabled: boolean; save: (value?: SettingValue) => Promise<boolean>; t: Translate }>();
// Keep the existing mode strings on the bridge and in GlobalSettings.json.
const modeToggle = computed(() => props.field.id === 'dissolve_mode');
const checked = computed(() => modeToggle.value ? props.field.value === 'universal' : !!props.field.value);
const draft = shallowRef(checked.value);
const saveState = shallowRef<'idle' | 'saving' | 'retry'>('idle');
const id = computed(() => `setting-${props.field.id.replace(/\./g, '-')}`);
watch(checked, value => { if (saveState.value === 'idle') draft.value = value; });
async function toggle(value: boolean | string | number = draft.value) {
  draft.value = !!value;
  saveState.value = 'saving';
  const next = modeToggle.value ? (draft.value ? 'universal' : 'original') : draft.value;
  if (await props.save(next)) {
    saveState.value = 'idle';
    draft.value = checked.value;
  } else saveState.value = 'retry';
}
</script>

<template>
  <div class="setting-control" :data-setting="field.id">
    <ElButton v-if="field.type === 'action'" :disabled="disabled" @click="save()">{{ field.label }}</ElButton>
    <div v-else-if="field.type === 'boolean' || modeToggle" class="setting-toggle-line">
      <ElCheckbox :id="id" :model-value="draft" :disabled="disabled" :aria-describedby="field.description || field.reason ? id + '-note' : undefined" @change="toggle">{{ field.label }}</ElCheckbox>
      <ElButton v-if="saveState === 'retry'" :disabled="disabled" @click="toggle()">{{ t('applyValue') }}</ElButton>
    </div>
    <ConditionNumber v-else-if="field.type === 'number'" :id="id" :value="field.value as number" :label="field.label" :min="field.min" :max="field.max" :step="field.step" :disabled="disabled" :save="save" :t="t" />
    <DissolveStyleSetting v-else-if="field.id === 'dissolve_style'" :id="id" :field="field" :disabled="disabled" :save="save" />
    <ConditionSelect v-else :value="field.value as string | number" :label="field.label" :options="field.options ?? []" :disabled="disabled" :save="save" :t="t" />
    <p v-if="field.description || field.reason" :id="id + '-note'" class="setting-note">{{ field.description }}<span v-if="field.reason" class="setting-reason">{{ field.reason }}</span></p>
  </div>
</template>
