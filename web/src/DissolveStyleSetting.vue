<script setup lang="ts">
import type { SettingField } from './types';
import { useDissolveStyle } from './useDissolveStyle';

const props = defineProps<{ field: SettingField; disabled: boolean; save: (value: string | number) => Promise<boolean> }>();
const { selected, saving, choose } = useDissolveStyle(() => props.field, value => props.save(value));
</script>

<template>
  <fieldset class="dissolve-style" :disabled="field.disabled || (disabled && !saving)">
    <legend class="field-label">{{ field.label }}</legend>
    <div class="style-options">
      <label v-for="option in field.options" :key="option.value">
        <input type="radio" :name="field.id" :value="option.value" :checked="selected === option.value" @change="choose(option.value)" />
        <span>{{ option.label }}</span>
      </label>
    </div>
  </fieldset>
</template>
