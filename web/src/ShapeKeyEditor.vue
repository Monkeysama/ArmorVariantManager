<script setup lang="ts">
import { ElOption, ElSelect } from '@reff/ui';
import type { Translate } from './i18n';
import type { Perform, ShapeKeyEditor, ShapeKeyOption, ShapeKeyRow } from './types';

const props = defineProps<{ editor: ShapeKeyEditor; preset: string; group: string; disabled: boolean; perform: Perform; t: Translate }>();

function missingOption(row: ShapeKeyRow) {
  return row.option !== undefined && (!row.available || (typeof row.option === 'string' && !row.options.includes(row.option)));
}

function save(row: ShapeKeyRow, option: ShapeKeyOption | '') {
  return props.perform({
    kind: 'shape-key', preset: props.preset, group: props.group, keyGroup: row.name,
    ...(option !== '' ? { option } : {}),
  });
}
</script>

<template>
  <details class="shape-key-editor">
    <summary>{{ t('sksLink') }}</summary>
    <div class="shape-key-fields">
      <p v-if="!editor.available" class="empty-note">{{ t('sksUnavailable') }}</p>
      <p v-else-if="!editor.rows.length" class="empty-note">{{ t('sksNoGroups') }}</p>
      <p v-if="editor.blockedBy" class="empty-note" role="status">{{ t('sksBlocked') }} · {{ editor.blockedBy }}</p>
      <p v-if="editor.failure" class="empty-note" role="alert">{{ editor.failure }}</p>
      <label v-for="row in editor.rows" :key="row.name" class="condition-select">
        <span class="field-label">{{ row.name }}</span>
        <ElSelect :model-value="row.option ?? ''" :aria-label="row.name" :teleported="false" :empty-values="[null, undefined]"
          :disabled="disabled || (row.available && !editor.editable)" @change="value => save(row, value)">
          <ElOption value="" :label="t('sksInherit')" />
          <ElOption v-if="row.available" :value="0" :label="t('sksOff')" />
          <ElOption v-for="option in row.options" :key="option" :value="option" :label="option" />
          <ElOption v-if="missingOption(row)" :value="row.option!" disabled
            :label="`${row.option === 0 ? t('sksOff') : row.option} · ${t('sksMissingOption')}`" />
        </ElSelect>
      </label>
    </div>
  </details>
</template>

<style scoped>
.shape-key-editor { margin-top: 10px; border-top: 1px solid var(--avm-line); flex-shrink: 0; min-width: 0; }
.shape-key-editor summary { padding-block: 6px; cursor: pointer; }
.shape-key-fields { display: grid; gap: 8px; padding: 2px; }
.shape-key-fields .field-label, .shape-key-fields .empty-note { overflow-wrap: anywhere; }
.shape-key-fields .empty-note { margin: 0; }
</style>
