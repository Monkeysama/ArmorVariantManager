<script setup lang="ts">
import { computed } from 'vue';
import { ElButton } from '@reff/ui';
import type { Re4Translate } from './i18n';
import type { Re4Perform, Re4Snapshot } from './types';

// 有完全适用的预设时的提醒,快速切换页和预设页共用。
// 直接替换不再二次确认:加载前当前配置会存入自动保存。
const props = defineProps<{ snapshot: Re4Snapshot; busy: boolean; perform: Re4Perform; t: Re4Translate }>();
const c = () => ({ character: props.snapshot.character });
const better = computed(() => {
  const p = props.snapshot.presets;
  return !p || p.auto || p.dismissed || p.current === 'full' ? [] : p.better;
});
</script>

<template>
  <div v-if="better.length" class="re4-banner info" role="status">
    <span>{{ t('betterHint', better.length, better.map(b => '「' + b.name + '」').join('')) }}</span>
    <span class="re4-row">
      <ElButton v-for="b in better" :key="b.id" size="small" type="primary" :disabled="busy" :title="t('replaceHint')"
        @click="perform({ kind: 'preset-apply', ...c(), id: b.id })">{{ better.length === 1 ? t('replace') : t('replaceWith', b.name) }}</ElButton>
      <ElButton size="small" :disabled="busy" @click="perform({ kind: 'preset-dismiss', ...c() })">{{ t('notNow') }}</ElButton>
    </span>
  </div>
</template>
