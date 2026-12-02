<script setup lang="ts">
import { ElOption, ElSelect } from '@reff/ui';
import type { SettingField } from './types';
import { useDissolveStyle } from './useDissolveStyle';

const props = defineProps<{ id: string; field: SettingField; disabled: boolean; save: (value: string | number) => Promise<boolean> }>();
const { selected, saving, choose } = useDissolveStyle(() => props.field, value => props.save(value));
</script>

<template>
  <div class="condition-select">
    <label class="field-label" :for="id">{{ field.label }}</label>
    <div class="number-input-line">
      <ElSelect :id="id" :model-value="selected" :disabled="field.disabled || (disabled && !saving)"
        :empty-values="[null, undefined]" :teleported="false" @change="choose">
        <ElOption v-for="option in field.options" :key="option.value" :value="option.value" :label="option.label" />
      </ElSelect>
    </div>
  </div>
</template>
