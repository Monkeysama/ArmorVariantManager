<script setup lang="ts">
import { computed } from 'vue';
import type { Translate } from './i18n';
import type { Perform, ShapeKeyEditor, ShapeKeyOption, ShapeKeyRow } from './types';

const props = defineProps<{
  editor: ShapeKeyEditor; row: ShapeKeyRow; preset?: string; group: string; groupLabel: string;
  disabled: boolean; perform: Perform; t: Translate;
}>();

const choices = computed(() => {
  const { row, t } = props;
  const result: { label: string; option?: ShapeKeyOption; unavailable?: boolean }[] = [{ label: t('sksInherit') }];
  if (row.available) {
    result.push({ label: t('sksOff'), option: 0 });
    for (const option of row.options) result.push({ label: option, option });
  }
  if (row.option !== undefined && !result.some(choice => choice.option === row.option)) {
    const label = row.option === 0 ? t('sksOff') : row.option;
    result.push({ label: `${label} · ${t('sksMissingOption')}`, option: row.option, unavailable: true });
  }
  return result;
});

function save(option?: ShapeKeyOption) {
  if (!props.preset || option === props.row.option) return;
  return props.perform({ kind: 'shape-key', preset: props.preset, group: props.group, keyGroup: props.row.name,
    ...(option !== undefined ? { option } : {}) });
}
</script>

<template>
  <div class="pane-heading sks-heading"><h2>{{ row.name }} · {{ t('sksOptions') }}</h2></div>
  <p v-if="preset" class="sks-binding">
    <span>{{ t('sksBinding') }}</span>
    <strong>{{ groupLabel }} / {{ preset }}</strong>
  </p>
  <p v-else class="empty-note">{{ t('sksChoosePreset') }}</p>
  <p v-if="!editor.available" class="empty-note">{{ t('sksUnavailable') }}</p>
  <p v-if="editor.blockedBy" class="empty-note" role="status">{{ t('sksBlocked') }} · {{ editor.blockedBy }}</p>
  <p v-if="editor.failure" class="empty-note" role="alert">{{ editor.failure }}</p>
  <div class="catalog-list sks-options" role="group" :aria-label="row.name">
    <button v-for="choice in choices" :key="choice.option ?? ''" type="button" class="catalog-row preset-row"
      :aria-pressed="choice.option === row.option"
      :disabled="disabled || !preset || choice.unavailable || (row.available && !editor.editable)"
      @click="save(choice.option)">
      <span class="row-name" :title="choice.label">{{ choice.label }}</span>
    </button>
  </div>
</template>

<style scoped>
.sks-heading, .sks-binding { overflow-wrap: anywhere; }
.sks-binding { display: flex; flex-wrap: wrap; gap: 2px 6px; margin: 0 0 8px; color: var(--avm-muted); }
.sks-binding strong { color: var(--avm-ink); font-weight: 600; }
.sks-options .catalog-row { flex-shrink: 0; }
</style>
