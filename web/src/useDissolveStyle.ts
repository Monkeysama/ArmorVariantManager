import { computed, nextTick, onScopeDispose, shallowRef, watch } from 'vue';
import type { SettingField } from './types';

export function useDissolveStyle(field: () => SettingField, save: (value: string | number) => Promise<boolean>) {
  const intent = shallowRef<string | number>();
  const saving = shallowRef(false);
  const selected = computed(() => intent.value ?? field().value ?? 'silver');

  // useAvm drops polls started before an action. The next fresh snapshot also
  // picks up changes made in the REFramework menu, even after a stale reply.
  watch(field, () => { if (!saving.value) intent.value = undefined; });
  onScopeDispose(() => { intent.value = undefined; });

  async function choose(value: string | number) {
    if (value === selected.value) return;
    intent.value = value;
    if (saving.value) return;
    saving.value = true;
    try {
      while (intent.value !== undefined) {
        const sent: string | number = intent.value;
        const ok = await save(sent);
        await nextTick();
        if (intent.value !== sent) continue;
        if (!ok || field().value === sent) intent.value = undefined;
        break;
      }
    } finally { saving.value = false; }
  }
  return { selected, saving, choose };
}
