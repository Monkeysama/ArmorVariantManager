<script setup lang="ts">
import { computed, shallowRef, watch } from 'vue';
import { ElButton, ElCheckbox, ElInput, ElRadio, ElRadioGroup } from '@reff/ui';
import type { Translate } from './i18n';
import type { MdfPlan, MdfSelection, MdfStatus, PaletteAction } from './types';

const props = defineProps<{
  selection: MdfSelection;
  status: MdfStatus;
  edited: boolean;
  busy: boolean;
  perform: (action: PaletteAction) => Promise<boolean>;
  plan: (selection: MdfSelection) => Promise<MdfPlan>;
  t: Translate;
}>();
const emit = defineEmits<{ cleared: [] }>();
const mode = shallowRef<'export' | 'save' | null>(null);
const name = shallowRef('');
const presetVersion = shallowRef<4 | 5>(4);
const confirmation = shallowRef<MdfPlan | null>(null);
const clearWritten = shallowRef(false);
const pending = shallowRef(false);
const error = shallowRef('');
const canSave = computed(() => props.edited && props.status.status === 'ok');
const validName = computed(() => /^[A-Za-z0-9 _-]{1,64}$/.test(name.value.trim()));
let revision = 0;
function close() {
  revision++;
  mode.value = null;
  pending.value = false;
  confirmation.value = null;
  clearWritten.value = false;
  error.value = '';
}
watch(() => props.selection, close);
function openExport() {
  close();
  name.value = (props.selection.material.replace(/[^A-Za-z0-9_-]+/g, '_').slice(0, 64) || 'Material');
  presetVersion.value = 4;
  mode.value = 'export';
}
async function openSave() {
  close();
  const request = revision;
  mode.value = 'save';
  pending.value = true;
  try {
    const result = await props.plan(props.selection);
    if (request === revision) confirmation.value = result;
  } catch (reason) {
    if (request === revision) error.value = reason instanceof Error ? reason.message : String(reason);
  } finally {
    if (request === revision) pending.value = false;
  }
}
async function apply() {
  const plan = confirmation.value;
  const result = mode.value === 'export'
    ? await props.perform({ kind: 'material-export', ...props.selection, name: name.value.trim(), presetVersion: presetVersion.value })
    : plan && await props.perform({ kind: 'material-mdf-save', ...props.selection, ...plan,
      ...(clearWritten.value ? { clearWritten: true } : {}),
    });
  if (result) {
    if (mode.value === 'save' && clearWritten.value) emit('cleared');
    close();
  }
}
</script>

<template>
  <div class="mdf-tools">
    <div class="button-pair">
      <ElButton :disabled="busy" @click="openExport">{{ t('mdfExport') }}</ElButton>
      <ElButton :disabled="busy || !canSave" @click="openSave">{{ t('mdfSave') }}</ElButton>
    </div>
    <p v-if="!canSave" class="field-note">{{ status.reason || t(status.status === 'ok' ? 'mdfNeedsOverrides' : 'mdfNeedsLoose') }}</p>
    <form v-if="mode" class="delete-confirm restore-confirm" @submit.prevent="apply">
      <template v-if="mode === 'export'">
        <ElInput v-model="name" maxlength="64" :aria-label="t('mdfExportName')" />
        <ElRadioGroup v-model="presetVersion" :disabled="busy" :aria-label="t('mdfExportFormat')">
          <ElRadio :value="4">{{ t('mdfFormatV4') }}</ElRadio>
          <ElRadio :value="5">{{ t('mdfFormatV5') }}</ElRadio>
        </ElRadioGroup>
      </template>
      <template v-else-if="confirmation">
        <p>{{ t('mdfConfirmSave') }}</p>
        <p class="mdf-path">{{ confirmation.path }}</p>
        <p class="mdf-path">{{ confirmation.keys.join(', ') }}</p>
        <ElCheckbox v-model="clearWritten" :disabled="busy">{{ t('mdfClearWritten') }}</ElCheckbox>
      </template>
      <p v-else-if="error" role="alert">{{ error }}</p>
      <p v-else-if="pending" role="status">{{ t('paletteLoading') }}</p>
      <div class="button-pair">
        <ElButton :disabled="busy" @click="close">{{ t('cancel') }}</ElButton>
        <ElButton native-type="submit" :disabled="busy || (mode === 'export' ? !validName : !confirmation)">
          {{ t(mode === 'export' ? 'mdfExport' : 'mdfSave') }}
        </ElButton>
      </div>
    </form>
  </div>
</template>

<style scoped>
.mdf-tools { display: grid; gap: 6px; }
.mdf-path { overflow-wrap: anywhere; }
</style>
