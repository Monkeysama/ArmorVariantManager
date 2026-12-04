<script setup lang="ts">
import { computed, onBeforeUnmount, shallowRef, watch } from 'vue';
import { ElButton, ElCheckbox, ElConfigProvider, REFF_ELEMENT_LOCALES } from '@reff/ui';
import CatalogPane from './CatalogPane.vue';
import MaterialsPane from './MaterialsPane.vue';
import MaterialPalette from './MaterialPalette.vue';
import type { PaletteTarget } from './types';
import ConditionsPane from './ConditionsPane.vue';
import SettingsPane from './SettingsPane.vue';
import HelpPane from './HelpPane.vue';
import PortraitPane from './PortraitPane.vue';
import { useAvm } from './useAvm';
import { useText } from './i18n';

const tab = shallowRef<'parts' | 'conditions' | 'settings' | 'help'>('parts');
const paletteMode = shallowRef(false);
const { client, snapshot, busy, loading, error, notice, perform, connect, documentation, documentationLoading, documentationError, retryDocumentation, loadImports, loadPalette, performPalette, planMdf } = useAvm(computed(() => tab.value === 'help'), paletteMode);
const { t, english } = useText(snapshot);
const showApplying = shallowRef(false);
watch(busy, (applying, _, onCleanup) => {
  if (!applying) {
    showApplying.value = false;
    return;
  }
  const timer = window.setTimeout(() => { showApplying.value = true; }, 200);
  onCleanup(() => window.clearTimeout(timer));
});
const footerStatus = computed(() => showApplying.value ? t('saving') : notice.value || (snapshot.value?.suspended ? t('suspended') : ''));
const theme = computed(() => snapshot.value?.theme ?? 'white');
const worldTheme = computed(() => ['white', 'black', 'glass'].includes(theme.value));
const scaleWithPanel = computed(() => snapshot.value?.settings?.sections
  .find(section => section.id === 'general')?.fields.find(field => field.id === 'reff_scale_with_panel')?.value === true);
const panelScale = shallowRef(1);
const hostClientHeight = shallowRef(0);
function updateDisplay(event: Event) {
  const height = (event as CustomEvent).detail?.display?.clientHeightInViewportPixels;
  hostClientHeight.value = Number.isFinite(height) && height > 0 ? height : 0;
}
window.addEventListener('reff:preferences-changed', updateDisplay);
onBeforeUnmount(() => window.removeEventListener('reff:preferences-changed', updateDisplay));
const panelZoom = computed(() => {
  const height = hostClientHeight.value || snapshot.value?.gameDisplayHeight || 0;
  if (!worldTheme.value || height <= 0) return panelScale.value;
  // 以 4K 下的两倍字号为上限，按游戏客户区高度换算；小面板仍按其实际面积缩放。
  const maximum = Math.max(.75, height / 1080);
  return Math.min(panelScale.value, maximum);
});
watch(scaleWithPanel, (enabled, _, onCleanup) => {
  panelScale.value = 1;
  if (!enabled) return;
  // 观察未缩放的插件容器，避免字体和控件的尺寸变化反过来触发缩放。
  const host = document.getElementById('app')!;
  const resize = () => {
    const { clientWidth: width, clientHeight: height } = host;
    if (width && height) panelScale.value = Math.max(.75, Math.sqrt((width / 1050) * (height / 620)));
  };
  resize();
  const observer = new ResizeObserver(resize);
  observer.observe(host);
  onCleanup(() => observer.disconnect());
});
const disabled = computed(() => busy.value || !snapshot.value?.bodyId);
const backupWarning = computed(() => !!snapshot.value?.bodyId && snapshot.value.backupPending);
const previewOpen = computed(() => snapshot.value?.game === 'Wilds' && snapshot.value.preview?.enabled === true);
const previewIntent = shallowRef<boolean | null>(null);
async function setPreview(value: unknown) {
  previewIntent.value = value === true;
  try { await perform({ kind: 'setting', id: 'portrait_enabled', value: previewIntent.value }); }
  finally { previewIntent.value = null; }
}
watch(() => snapshot.value?.selectionMode, selecting => {
  if (selecting) { setPaletteMode(false); tab.value = 'parts'; }
});
const paletteTarget = shallowRef<PaletteTarget | null>(null);
const paletteAvailable = computed(() => snapshot.value?.game === 'Wilds' && snapshot.value.palette !== undefined);
const paletteReady = computed(() => !!snapshot.value?.materialEditing && !!snapshot.value.palette?.editable
  && snapshot.value.presets.some(preset => preset.name === snapshot.value?.selectedPreset));
const paletteValues = computed(() => {
  const target = paletteTarget.value;
  const current = snapshot.value;
  if (target && current) return current.palette?.presets?.[current.selectedPreset]?.[target.part]?.[target.material];
});
const palettePart = computed(() => snapshot.value?.parts.find(part => part.index === paletteTarget.value?.part));
const paletteTargetAvailable = computed(() => !!palettePart.value?.available
  && palettePart.value.materials.some(material => material.name === paletteTarget.value?.material));
function setPaletteMode(value: unknown) {
  paletteMode.value = value === true;
  if (paletteMode.value) tab.value = 'parts';
  else paletteTarget.value = null;
}
function tuneMaterial(part: number, material: string) {
  const current = snapshot.value;
  if (!paletteMode.value || !paletteReady.value || !current) return;
  if (paletteTarget.value?.part === part && paletteTarget.value.material === material) return;
  paletteTarget.value = { bodyId: current.bodyId, part, material };
}
watch([() => snapshot.value?.bodyId, () => snapshot.value?.weapon, () => snapshot.value?.group,
  () => snapshot.value?.selectedPreset, paletteReady], () => { paletteTarget.value = null; });
watch(tab, value => { if (value !== 'parts') setPaletteMode(false); });
watch(paletteTargetAvailable, available => { if (!available) paletteTarget.value = null; });
watch(paletteAvailable, available => { if (!available) setPaletteMode(false); });
const restoreConfirmation = shallowRef(false);
const mdfRestoreTarget = shallowRef<string | null>(null);
const mdfBackups = computed(() => snapshot.value?.mdfBackups ?? []);
const backupRevision = computed(() => mdfBackups.value.join('\n'));
watch(backupRevision, () => {
  if (mdfRestoreTarget.value && !mdfBackups.value.includes(mdfRestoreTarget.value)) mdfRestoreTarget.value = null;
});
watch([() => snapshot.value?.game, () => snapshot.value?.bodyId, () => snapshot.value?.weapon, tab], () => {
  restoreConfirmation.value = false;
  mdfRestoreTarget.value = null;
});
async function restore() {
  if (await perform({ kind: 'restore' })) restoreConfirmation.value = false;
}
async function dismissBackup() {
  if (await perform({ kind: 'dismiss-backup' })) restoreConfirmation.value = false;
}
async function restoreMdf(path: string) {
  if (await perform({ kind: 'material-mdf-restore', path, weapon: snapshot.value?.weapon === true })) mdfRestoreTarget.value = null;
}
</script>

<template>
  <ElConfigProvider :locale="REFF_ELEMENT_LOCALES[english ? 'en-US' : 'zh-CN']">
    <main class="avm" :style="scaleWithPanel ? { zoom: panelZoom } : undefined" :class="{ 'world-theme': worldTheme, 'help-open': tab === 'help', 'preview-open': previewOpen }" :data-theme="theme" :aria-busy="busy || loading">
      <header class="avm-header"><div class="identity"><span class="signal-bar"></span><h1>{{ t('title') }}</h1></div><div class="game-identity"><strong>{{ snapshot?.game === 'Rise' ? (english ? 'RISE' : '崛起') : snapshot?.game === 'Wilds' ? (english ? 'WILDS' : '荒野') : 'REFF' }}</strong><span class="version">v{{ snapshot?.version }}</span></div></header>
      <div class="context-strip"><div class="mode-switch" :aria-label="t('armor') + ' / ' + t('weapon')">
          <ElButton :class="{ selected: !snapshot?.weapon }" :disabled="busy || !snapshot" :aria-pressed="!snapshot?.weapon" @click="perform({ kind: 'mode', weapon: false })">{{ t('armor') }}</ElButton>
          <ElButton :class="{ selected: snapshot?.weapon }" :disabled="busy || !snapshot" :aria-pressed="!!snapshot?.weapon" @click="perform({ kind: 'mode', weapon: true })">{{ t('weapon') }}</ElButton>
        </div><span class="equipment-id">{{ snapshot?.bodyId || '—' }}</span>
        <div v-if="snapshot?.game === 'Wilds'" class="view-options">
          <ElCheckbox v-if="snapshot.preview" :model-value="previewIntent ?? previewOpen" :disabled="busy" @change="setPreview">{{ t('preview') }}</ElCheckbox>
          <ElCheckbox v-if="paletteAvailable" :model-value="paletteMode" :disabled="busy" @change="setPaletteMode">{{ t('paletteMode') }}</ElCheckbox>
        </div>
      </div>
      <div id="file-tools" class="file-tools"></div><div class="avm-body">
      <PortraitPane v-if="previewOpen && snapshot?.preview" :client="client" :preview="snapshot.preview" :t="t" />
      <div class="avm-content">
      <div v-if="error" class="error-banner" role="alert"><span>{{ error }}</span><ElButton v-if="!snapshot" :disabled="loading" @click="connect">{{ t('retry') }}</ElButton><button v-else class="dismiss-error" aria-label="关闭 / Dismiss" @click="error = ''">×</button></div>
      <div v-if="!snapshot" class="connection-state"><span v-if="loading" class="connection-dot"></span>{{ loading ? t('loading') : t('wait') }}</div>
      <template v-else>
        <div v-if="!snapshot.bodyId" class="state-banner equipment-loading" role="status">{{ t(snapshot.weapon ? 'weaponLoading' : 'armorLoading') }}</div>
        <div v-if="backupWarning" class="backup-warning state-banner" role="status">
          <p>{{ t('backupChanged') }}</p>
          <div v-if="!restoreConfirmation" class="button-pair backup-actions"><ElButton :disabled="disabled" @click="restoreConfirmation = true">{{ t('restore') }}</ElButton><ElButton :disabled="disabled" @click="dismissBackup">{{ t('ignore') }}</ElButton></div>
          <div v-else class="delete-confirm restore-confirm" role="alert">
            <p>{{ t('confirmRestore') }}</p>
            <div class="button-pair"><ElButton :disabled="busy" @click="restoreConfirmation = false">{{ t('cancel') }}</ElButton><ElButton :disabled="disabled" @click="restore">{{ t('restore') }}</ElButton></div>
          </div>
        </div>
        <div v-if="mdfBackups.length" class="mdf-restore">
          <div class="mdf-restore-buttons">
            <ElButton v-for="path in mdfBackups" :key="path" text :disabled="disabled || snapshot.suspended"
              :aria-expanded="mdfRestoreTarget === path" @click="mdfRestoreTarget = mdfRestoreTarget === path ? null : path">
              {{ t('mdfRestore') }}<template v-if="mdfBackups.length > 1"> · {{ path.slice(path.lastIndexOf('/') + 1) }}</template>
            </ElButton>
          </div>
          <div v-if="mdfRestoreTarget" class="delete-confirm restore-confirm" role="group" :aria-label="t('mdfRestore')">
            <p>{{ t('mdfConfirmRestore') }}</p>
            <p>{{ mdfRestoreTarget }}</p>
            <div class="button-pair backup-actions">
              <ElButton :disabled="busy" @click="mdfRestoreTarget = null">{{ t('cancel') }}</ElButton>
              <ElButton :disabled="disabled || snapshot.suspended" @click="restoreMdf(mdfRestoreTarget)">{{ t('mdfRestoreConfirm') }}</ElButton>
            </div>
          </div>
        </div>
        <div class="workspace" :class="{ 'palette-workspace': paletteTarget }">
          <CatalogPane :active="!paletteTarget" :snapshot="snapshot" :busy="busy" :perform="perform" :load-imports="loadImports" :t="t" @notice="notice = $event" />
          <div class="detail-column"><nav class="footer-tabs" :aria-label="t('title')">
          <button v-for="item in (['parts', 'conditions', 'settings', 'help'] as const)" :key="item" :aria-current="tab === item ? 'page' : undefined" @click="tab = item">{{ t(item) }}</button>
        </nav><MaterialsPane v-show="tab === 'parts'" :snapshot="snapshot" :busy="busy" :perform="perform" :t="t"
          :palette-mode="paletteMode" :can-tune="paletteMode && paletteReady" :tuning="paletteTarget" @tune="tuneMaterial" />
        <ConditionsPane v-show="tab === 'conditions'" :key="snapshot.bodyId" :world-theme="worldTheme" :conditions="snapshot.conditions" :busy="busy" :perform="perform" :t="t" />
        <SettingsPane v-show="tab === 'settings'" :snapshot="snapshot" :busy="busy" :perform="perform" :t="t" />
        <HelpPane v-show="tab === 'help'" :documentation="documentation" :loading="documentationLoading" :error="documentationError" :t="t" @retry="retryDocumentation" />
          </div>
          <MaterialPalette v-if="paletteTarget" :target="paletteTarget" :part-label="palettePart?.label" :group="snapshot.group"
            :preset="snapshot.selectedPreset" :values="paletteValues" :undo-count="snapshot.palette?.undoCount ?? 0"
            :busy="busy" :load="loadPalette" :perform="performPalette" :plan-mdf="planMdf" :backup-revision="backupRevision" :t="t"
            @back="setPaletteMode(false)" />
        </div>
      </template>
      </div>
      </div>
      <footer class="avm-footer">
        <div class="status" role="status">
          <span v-if="showApplying" class="active-dot" aria-hidden="true"></span>
          <span class="status-text" :title="footerStatus">{{ footerStatus }}</span>
        </div>
        <span class="equipment-id" :title="snapshot?.selectedPreset">{{ snapshot?.selectedPreset }}</span>
      </footer>
    </main>
  </ElConfigProvider>
</template>

<style scoped>
.mdf-restore { padding: 4px 12px; }
.mdf-restore-buttons { display: flex; flex-wrap: wrap; gap: 4px 8px; }
.mdf-restore-buttons .el-button { margin: 0; max-width: 100%; white-space: normal; overflow-wrap: anywhere; }
.mdf-restore .restore-confirm { margin-top: 6px; }
</style>
