<script setup lang="ts">
import { computed, ref } from 'vue';
import { ElButton, ElDialog, ElInput, ElOption, ElSelect } from '@reff/ui';
import type { Re4Perform, Re4Settings } from './types';
import type { Re4Translate } from './i18n';

const props = defineProps<{ effects: NonNullable<Re4Settings['effects']>; busy: boolean; perform: Re4Perform; t: Re4Translate }>();
const names = computed(() => props.effects.presets ?? []);
const mode = ref<'save' | 'rename' | 'delete' | 'update'>();
const input = ref('');
const target = ref('');
const naming = computed(() => mode.value === 'save' || mode.value === 'rename');
const taken = computed(() => names.value.includes(input.value.trim()));
const title = computed(() => props.t(mode.value === 'rename' ? 'rename' : mode.value === 'delete' ? 'delete' : mode.value === 'update' ? 'fxUpdate' : 'fxSave'));
function open(action: NonNullable<typeof mode.value>) {
  target.value = props.effects.selected ?? '';
  input.value = action === 'rename' ? target.value : '';
  mode.value = action;
}
async function submit() {
  const op = mode.value;
  if (!op || props.busy || (naming.value && (!input.value.trim() || taken.value))) return;
  if (await props.perform({kind: 'damage-edit', op, name: op === 'save' ? input.value.trim() : target.value,
    to: op === 'rename' ? input.value.trim() : undefined})) mode.value = undefined;
}
const apply = (name: string) => props.perform({kind:'damage-edit', op:'apply', name});
</script>
<template>
  <div class="damage-presets">
    <div class="re4-row">
      <strong>{{ t('fxPresets') }}</strong>
      <ElSelect v-if="names.length" :model-value="effects.selected" size="small" style="width: 13em"
        :placeholder="t('fxNoPreset')" :aria-label="t('fxPresets')" :disabled="busy" @change="n => apply(String(n))">
        <ElOption v-for="name in names" :key="name" :value="name" :label="name" />
      </ElSelect>
      <span v-if="effects.dirty" class="re4-muted re4-small">{{ t('fxPending') }}</span>
      <ElButton v-if="effects.selected && effects.dirty" size="small" :disabled="busy" @click="apply(effects.selected)">{{ t('fxApply') }}</ElButton>
      <ElButton type="primary" size="small" :disabled="busy" @click="open('save')">{{ t('fxSave') }}</ElButton>
      <template v-if="effects.selected">
        <ElButton size="small" :disabled="busy || !effects.dirty" @click="open('update')">{{ t('fxUpdate') }}</ElButton>
        <ElButton size="small" :disabled="busy" @click="open('rename')">{{ t('rename') }}</ElButton>
        <ElButton size="small" type="danger" plain :disabled="busy" @click="open('delete')">{{ t('delete') }}</ElButton>
      </template>
      <ElButton size="small" :disabled="busy" @click="perform({kind:'damage-edit',op:'reset'})">{{ t('fxReset') }}</ElButton>
    </div>
    <p class="re4-lead">{{ t('fxPresetsHint') }}</p>
    <ElDialog :model-value="!!mode" :title="title" width="390px" append-to-body @close="mode = undefined">
      <template v-if="naming">
        <ElInput v-model="input" size="small" maxlength="48" :placeholder="t('dissolvePresetName')" @keyup.enter="submit" />
        <span v-if="taken" class="re4-small re4-bad-text">{{ t('dissolvePresetTaken') }}</span>
      </template>
      <p v-else>{{ t(mode === 'delete' ? 'fxDeleteAsk' : 'fxUpdateAsk', target) }}</p>
      <template #footer>
        <ElButton size="small" @click="mode = undefined">{{ t('cancel') }}</ElButton>
        <ElButton size="small" :type="mode === 'delete' ? 'danger' : 'primary'" :disabled="busy || (naming && (!input.trim() || taken))" @click="submit">{{ t('confirm') }}</ElButton>
      </template>
    </ElDialog>
  </div>
</template>
<style scoped>
.damage-presets { margin-bottom: 12px; border-bottom: 1px solid var(--el-border-color); padding-bottom: 8px; }
.re4-row { flex-wrap: wrap; gap: 6px; }
.re4-row .el-button + .el-button { margin-left: 0; }
</style>
