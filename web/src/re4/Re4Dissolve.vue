<script setup lang="ts">
import Re4DamagePresets from './Re4DamagePresets.vue';
import Re4DamageOverrides from './Re4DamageOverrides.vue';
import Re4DissolveThumb from './Re4DissolveThumb.vue';
import Re4EffectRange from './Re4EffectRange.vue';
import Re4Num from './Re4Num.vue';
import { dissolveUses } from './dissolveUse';
import { dissolveLabel, labelOf } from './util';
import { computed, reactive, shallowRef, watch, ref, onBeforeUnmount, onDeactivated, onMounted } from 'vue';
import { ElButton, ElColorPicker, ElDialog, ElInput, ElOption, ElSelect, ElSwitch } from '@reff/ui';
import type { Re4Key, Re4Translate } from './i18n';
import type { Re4Action, Re4DissolveEdge, Re4DissolveLook, Re4DissolveMotion, Re4DissolvePreset, Re4DissolveScan, Re4EffectLabel, Re4EffectProvider, Re4Perform, Re4LiveWrite, Re4Snapshot } from './types';

// 溶解:手动切换时的过渡(全局)、溶解预设库(全局:形状 + 光边覆盖;条件状态 / 整套造型预设 / 状态组选项按名字引用)、
// 其他 mod 注册的效果提供者。和调色页一样:上面选要编辑的预设、新建 / 改名 / 删除,下面编辑它。
const props = defineProps<{ snapshot: Re4Snapshot; busy: boolean; perform: Re4Perform; liveWrite: Re4LiveWrite; t: Re4Translate }>();
const nfOff = computed(() => props.snapshot.settings.newFeatures === false);   // 新版特性关闭:相关界面灰掉、不可改

const BUILTIN = 'avm.builtin';
const en = computed(() => props.snapshot.language === 'en');
const lib = computed(() => props.snapshot.settings.dissolvePresets);
const presets = computed<Re4DissolvePreset[]>(() => Array.isArray(lib.value?.list) ? lib.value!.list : []);
const shapes = computed(() => Array.isArray(lib.value?.shapes) ? lib.value!.shapes : []);
const providers = (): Re4EffectProvider[] => Array.isArray(props.snapshot.effectProviders) ? props.snapshot.effectProviders : [];
const others = () => providers().filter(p => p.id !== BUILTIN);

const pick = (label: Re4EffectLabel | undefined): string | undefined => {
  if (typeof label === 'string') return label;
  if (!label) return undefined;
  return en.value ? (label['en-US'] ?? label['zh-CN']) : (label['zh-CN'] ?? label['en-US']);
};
// 提供者没给显示名时的中文兜底:社区测试包里那个提供者的效果 ID
const KNOWN_ZH: Record<string, string> = { original: '原版紫焰', square: '方块紫焰', hex: '六边形紫焰', height_down: '上下高度扫描',
  violet_cosmos: '紫宙能量', rainbow_radiance: '虹彩辉光', stellar_nebula: '星云流光' };
const effectLabel = (p: Re4EffectProvider, id: string): string => {
  const own = p.labels && !Array.isArray(p.labels) ? pick(p.labels[id]) : undefined;
  return own ?? (en.value ? id : (KNOWN_ZH[id] ?? id));
};
const shapeLabel = (id: string) => id === 'random' ? props.t('effectRandom') : (pick(shapes.value.find(s => s.id === id)?.label) ?? id);

const setting = (id: 'ui_dissolve_enabled' | 'ui_dissolve_time', value: boolean | number) => props.perform({ kind: 'setting', id, value });
const selectOther = (provider: string, effect: unknown) => props.perform({ kind: 'effect-select', provider, effect: String(effect) });

const damage = computed(() => props.snapshot.game === 'RE4' ? props.snapshot.settings.hitDamage : undefined);
const damageOff = computed(() => props.snapshot.settings.hitRecordEnabled === false);
const damageFields = [
  ['size', 'hitSize', 0.25, 5], ['strength', 'hitStrength', 0, 8], ['recovery', 'hitRecovery', 0, 5],
] as const;
type DamageField = typeof damageFields[number][0];
const draft = reactive<Partial<Record<DamageField, number>>>({});
const setDamage = async (key: DamageField, value: number) => {
  if (value === damage.value?.[key]) { delete draft[key]; return; }
  await props.perform({ kind: 'setting', id: `hit_record_${key}`, value });
  delete draft[key];
};
const hitParts = { chest: 'hitChest', back: 'hitBack', belly: 'hitBelly', left: 'hitLeft', right: 'hitRight' } as const;
const part = ref<keyof typeof hitParts>('chest');
const hitMessage = ref<'hitSent' | 'hitCleared'>();
watch([part, () => props.snapshot.character, damageOff], () => { hitMessage.value = undefined; });
async function hitAction(clear: boolean) {
  hitMessage.value = undefined;
  const character = props.snapshot.character;
  const ok = await props.perform(clear ? { kind: 'hit-record-clear', character }
    : { kind: 'hit-record-test', character, part: part.value });
  if (ok && character === props.snapshot.character) hitMessage.value = clear ? 'hitCleared' : 'hitSent';
}

// ---------------------------------------------------------------- 选要编辑的预设
const editing = shallowRef('');
const current = computed(() => presets.value.find(p => p.name === editing.value));
// 没选过 / 选的被删了:选默认那个,默认是随机或空就选第一个
watch(presets, list => {
  if (list.some(p => p.name === editing.value)) return;
  const d = lib.value?.default;
  editing.value = list.find(p => p.name === d)?.name ?? list[0]?.name ?? '';
}, { immediate: true });

// 「来点好玩的」:Lua 抽一套参数放进「惊喜」预设,这里选中它并试播一遍
const surpriseTimer = ref<number>();
const rolling = computed(() => surpriseTimer.value !== undefined && playing.value);
async function surprise(back = false) {
  if (!await props.perform({ kind: 'dissolve-surprise', name: props.t('surpriseName'), back })) return;
  window.clearTimeout(surpriseTimer.value);
  editing.value = lib.value?.surprise || editing.value;
  const m = current.value?.motion;
  if (!m || !ready.value || !hasRange.value || !previewKeys.value.length) return;
  percent.value = 0; playing.value = true;
  surpriseTimer.value = window.setTimeout(() => { surpriseTimer.value = undefined; if (playing.value) restore(); }, (m.rise + (m.mode === 'bounce' ? m.fall : 0)) * 1000);
}
// 新建 / 改名共用一个对话框(同调色页)
const dialog = reactive({ open: false, mode: 'new' as 'new' | 'rename', name: '', from: 'none' });   // from = none / current / kit:<现成样式>
const shown = computed(() => dissolveLabel(props.snapshot, editing.value));
const nameTaken = computed(() => presets.value.some(p => [p.name, labelOf(p)].includes(dialog.name.trim()) && !(dialog.mode === 'rename' && p.name === editing.value)));
const dialogOk = computed(() => !!dialog.name.trim() && dialog.name.trim().length <= 48 && dialog.name.trim() !== 'random' && !nameTaken.value);
function openNew() { Object.assign(dialog, { open: true, mode: 'new', name: '', from: editing.value ? 'current' : 'none' }); }
function openRename() { Object.assign(dialog, { open: true, mode: 'rename', name: shown.value, from: 'none' }); }
async function submitDialog() {
  if (!dialogOk.value) return;
  const name = dialog.name.trim();
  const ok = dialog.mode === 'rename'
    ? await props.perform({ kind: 'dissolve-preset-rename', preset: editing.value, name })
    : await props.perform({ kind: 'dissolve-preset-new', name, from: dialog.from === 'current' && editing.value ? editing.value : undefined,
        kit: dialog.from.startsWith('kit:') ? dialog.from.slice(4) : undefined });
  if (!ok) return;
  dialog.open = false;
  if (presets.value.some(p => p.name === name)) editing.value = name;   // 英文界面里改的可能只是英文名,名字(引用键)没变
}
const confirmDelete = shallowRef(false);
async function doDelete() {
  confirmDelete.value = false;
  await props.perform({ kind: 'dissolve-preset-delete', preset: editing.value });
}

// ---------------------------------------------------------------- 编辑选中的预设
const scan = computed(() => current.value?.scan);
const re4 = computed(() => props.snapshot.game === 'RE4');
const scanModes = { original: 'scanOriginal', map: 'scanMap', uv: 'scanUV', world: 'scanWorld',
  sphere: 'scanSphere', cylinder: 'scanCylinder', symmetric: 'scanSymmetric' } as const;
const spatial = computed(() => ['sphere', 'cylinder', 'symmetric'].includes(scan.value?.mode ?? ''));
const bones = { root: 'scanRoot', Hip: 'scanHip', Spine_1: 'scanSpine', Spine_2: 'scanChest', Head: 'scanHead',
  L_Hand: 'scanLeft', R_Hand: 'scanRight' } as const;
const showModes = { cut: 'scanCut', inverse: 'scanInverse', light: 'scanLight' } as const;
const glowModes = { material: 'scanOriginal', normal: 'scanNormal', off: 'scanOff', animated: 'scanAnimated' } as const;
const bandFields = [['band', 'scanBand'], ['fill', 'scanFill']] as const;
const bandDraft = reactive<Partial<Record<'band' | 'fill', number>>>({});
const scanFields = computed(() => {
  const angles = [['yaw', 'scanYaw', -180, 180], ['pitch', 'scanPitch', -90, 90]] as const;
  const length = ['length', 'scanLength', 0.01, 20] as const;
  if (spatial.value) return [...(scan.value?.mode === 'sphere' ? [] : angles), length,
    ['ox', 'scanOX', -10, 10], ['oy', 'scanOY', -10, 10], ['oz', 'scanOZ', -10, 10]] as const;
  if (scan.value?.mode === 'world') return [...angles, ['height', 'scanHeight', -10, 10], length] as const;
  return [['u0', 'scanU0', -16, 16], ['v0', 'scanV0', -16, 16], ['u1', 'scanU1', -16, 16], ['v1', 'scanV1', -16, 16]] as const;
});
// 拖动中的修改(live)立即作用于试播,不存盘;同时最多一个在途,只发最新的。松手时等在途的发完再正式提交
type LiveEdit = Extract<Re4Action, { kind: 'dissolve-scan' | 'dissolve-motion' | 'dissolve-fx' | 'dissolve-edge' }>;
let pendingEdit: LiveEdit | undefined;
let editFlight: Promise<void> | undefined;
async function sendEdits() {
  while (pendingEdit) { const a = pendingEdit; pendingEdit = undefined; await props.liveWrite({ ...a, live: true }); }
}
async function edit(a: LiveEdit, live = false) {
  if (live) { pendingEdit = a; editFlight ??= sendEdits().finally(() => { editFlight = undefined; }); return true; }
  pendingEdit = undefined;
  if (editFlight) await editFlight;
  return props.perform(a);
}
const setScan = (change: Partial<Re4DissolveScan>, live = false) => edit({ kind: 'dissolve-scan', preset: editing.value, change }, live);
const directions = computed<[string, Partial<Re4DissolveScan>][]>(() => scan.value?.mode !== 'uv' ? [
  ['+Y', { yaw: 0, pitch: 90 }], ['−Y', { yaw: 0, pitch: -90 }],
  ['+X', { yaw: 90, pitch: 0 }], ['−X', { yaw: -90, pitch: 0 }],
  ['+Z', { yaw: 0, pitch: 0 }], ['−Z', { yaw: 180, pitch: 0 }],
] : [
  ['+U', { u0: 0, v0: 0, u1: 1, v1: 0 }], ['−U', { u0: 1, v0: 0, u1: 0, v1: 0 }],
  ['+V', { u0: 0, v0: 0, u1: 0, v1: 1 }], ['−V', { u0: 0, v0: 1, u1: 0, v1: 0 }],
]);
function dragBand(key: 'band' | 'fill', n: number) { bandDraft[key] = n; void setScan({ [key]: n }, true); }
async function setBand(key: 'band' | 'fill', n: number) {
  try { await setScan({ [key]: n }); } finally { delete bandDraft[key]; }
}
// ---------------------------------------------------------------- 新外观与换色
const kits = computed(() => Array.isArray(lib.value?.kits) ? lib.value!.kits! : []);
const look = computed(() => current.value?.fx);
const lookPresets = computed(() => presets.value.filter(p => p.fx?.on));
type LookField = Exclude<keyof Re4DissolveLook, 'on' | 'uv2' | 'curve' | 'color2'>;
const LOOK: [LookField, Re4Key, number][] = [['ahead', 'lookAhead', 1], ['rim', 'lookRim', 4], ['white', 'lookWhite', 3], ['ahead_light', 'lookAheadLight', 4],
  ['ahead_cells', 'lookAheadCells', 1], ['ahead_dark', 'lookAheadDark', 1], ['behind_light', 'lookBehindLight', 4], ['behind_grid', 'lookBehindGrid', 1],
  ['behind_flicker', 'lookFlicker', 1], ['groups', 'lookGroups', 1]];
const lookDraft = reactive<Partial<Record<LookField, number>>>({});
const setLook = (change: Partial<Re4DissolveLook>, live = false) => edit({ kind: 'dissolve-fx', preset: editing.value, change }, live);
function dragLook(key: LookField, n: number) { lookDraft[key] = n; void setLook({ [key]: n }, true); }
async function setLookNumber(key: LookField, n: number) {
  try { await setLook({ [key]: n }); } finally { delete lookDraft[key]; }
}
// 常用的光边项直接列出，其余在高级参数里
const MAIN = ['cell_size', 'color', 'intensity'];
const edges = (main: boolean) => main ? MAIN.flatMap(k => current.value?.edge.find(e => e.key === k) ?? []) : (current.value?.edge ?? []).filter(e => !MAIN.includes(e.key));
const advanced = ref(false);
const setShape = (shape: unknown) => props.perform({ kind: 'dissolve-preset-shape', preset: editing.value, shape: String(shape) });
const edge = (key: string, change: { on?: boolean; value?: number | number[] }, live = false) =>
  edit({ kind: 'dissolve-edge', preset: editing.value, key, ...change }, live);
const EDGE_TEXT: Record<string, [Re4Key, Re4Key]> = {
  color: ['edgeColor', 'edgeColorHint'], width: ['edgeWidth', 'edgeWidthHint'], intensity: ['edgeIntensity', 'edgeIntensityHint'],
  border: ['edgeBorder', 'edgeBorderHint'], noise_weight: ['edgeNoiseWeight', 'edgeNoiseWeightHint'],
  cell_size: ['edgeCellSize', 'edgeCellSizeHint'], flow: ['edgeFlow', 'edgeFlowHint'],
};
const label = (e: Re4DissolveEdge) => EDGE_TEXT[e.key] ? props.t(EDGE_TEXT[e.key][0]) : e.key;
const hint = (e: Re4DissolveEdge) => EDGE_TEXT[e.key] ? props.t(EDGE_TEXT[e.key][1]) : '';

// 颜色:线性 0~1 ↔ 取色器的 #rrggbb(同调色页,不做伽马换算)。
// 和调色页同一个习惯:拖动(active-change)就生效,点取色器外面关掉也保留;停手 250ms 再提交,确定(change)立即提交
const to255 = (v: number) => Math.max(0, Math.min(255, Math.round(v * 255)));
const hex = (v: unknown) => Array.isArray(v) && v.length >= 3 ? '#' + v.slice(0, 3).map(x => to255(Number(x)).toString(16).padStart(2, '0')).join('') : '#ffffff';
// 预设卡片：指着的那张播放样例，以及用在哪里
const hovered = shallowRef('');
const uses = computed(() => dissolveUses(props.snapshot, presets.value.map(p => p.name), props.t));
// 卡片上只写概要（用了一处写名字，多处写数量），完整的在悬停提示和「单独指定」里
const usage = (name: string, full = false) => {
  const use = uses.value.find(u => u.preset === name);
  const own = !use ? [] : full ? use.parts : [use.count === 1 ? use.only : props.t('disUseCount', use.count)];
  return [lib.value?.default === name && props.t('dissolveDefault'), lib.value?.recolor === name && props.t('recolorLabel'),
    ...own, effects.value?.light === name && props.t('disLight')].filter(Boolean).join(props.t('disUseSep')) || props.t('disUnused');
};
const shownColor = reactive(new Map<string, string>());
const timers = new Map<string, ReturnType<typeof setTimeout>>();
function parseColor(value: string | null): number[] | null {
  const m = /^#?([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})/i.exec(value ?? '') ?? /rgba?\((\d+),\s*(\d+),\s*(\d+)/i.exec(value ?? '');
  if (!m) return null;
  const isHex = m[0].startsWith('#') || /^[0-9a-f]{6}/i.test(m[0]);
  return [m[1], m[2], m[3]].map(x => Math.round((isHex ? parseInt(x, 16) : Number(x)) / 255 * 1000) / 1000);
}
const colorKey = (key: string) => editing.value + '|' + key;
const colorOf = (key: string) => shownColor.get(colorKey(key))
  ?? hex(key === 'color2' ? look.value?.color2 : current.value?.edge.find(e => e.key === key)?.value);
async function commitColor(ck: string, preset: string, key: string, rgb: number[]) {
  timers.delete(ck);
  await props.perform(key === 'color2' ? { kind: 'dissolve-fx', preset, change: { color2: rgb } } : { kind: 'dissolve-edge', preset, key, value: rgb });
  if (!timers.has(ck)) shownColor.delete(ck);
}
function setColor(key: string, value: string | null, live = false) {
  const rgb = parseColor(value);
  if (!rgb) return;
  // 刚打开或快照刚刷新时取色器也会发一次 active-change,和当前显示相同就不是在拖
  if (live && hex(rgb).toLowerCase() === colorOf(key).toLowerCase()) return;
  const ck = colorKey(key), preset = editing.value;
  shownColor.set(ck, hex(rgb));
  const old = timers.get(ck);
  if (old) clearTimeout(old);
  if (live) timers.set(ck, setTimeout(() => void commitColor(ck, preset, key, rgb), 250));
  else void commitColor(ck, preset, key, rgb);
}
// 范围由 Lua 按角色保存，包含隐藏材质，以便下次切换显示时沿用。
const page = ref<'dissolve' | 'damage'>('dissolve');
const effects = computed(() => props.snapshot.settings.effects);
const capability = computed(() => effects.value?.shapes);
async function setLight(preset: string) {
  if (await props.perform({ kind: 'dissolve-light', character: props.snapshot.character, preset })) restore();
}
const hasRange = computed(() => props.snapshot.configVersion === 3 && !!props.snapshot.character);
const percent = ref(0);
const failed = ref(false);
const choices = computed(() => {
  const body = new Set(props.snapshot.slots?.find(s => s.id === 'body')?.materials.map(m => m.name));
  return (props.snapshot.slots ?? []).map(slot => ({
    slot, materials: slot.materials.filter(m => m.kind !== 'group' && !(slot.mirrored && body.has(m.name))),
  })).filter(g => g.materials.length);
});
const visible = computed(() => new Set((props.snapshot.look ?? []).filter(m => m.on && m.kind !== 'group').map(m => m.slot + '/' + m.material)));
const available = computed(() => choices.value.flatMap(g => g.materials.map(m => g.slot.id + '/' + m.name)));
const previewKeys = computed(() => {
  const scope = effects.value?.dissolve ?? [];
  return (scope.length ? scope : available.value).filter(key => visible.value.has(key));
});

const playing = ref(false);
const motion = computed(() => current.value?.motion);
const triggers = computed(() => (props.snapshot.conditions ?? []).filter(c => c.kind === 'bool' && !c.legacy));
const ready = computed(() => motion.value && (motion.value.mode !== 'action' || triggers.value.some(c => c.id === motion.value?.action)));
const modes = { bounce: 'disBounce', repeat_up: 'disRepeat', action: 'disAction' } as const;
const curves = { linear: 'disLinear', smooth: 'disSmooth', slow: 'disSlow', fast: 'disFast' } as const;
const fields = computed(() => ([
  ['rise', 'disRise', 0.05, 60], ['fall', 'disFall', 0.05, 60], ['hold', 'disHold', 0, 30],
  ['stagger', 'disLag', 0, 2], ['low', 'disLow', 0, motion.value?.high ?? 100],
  ['high', 'disHigh', motion.value?.low ?? 0, 100], ['pulse', 'disPulse', 0, 100],
] as const).filter(([k]) => k === 'hold' ? motion.value?.mode === 'action' : k !== 'fall' || motion.value?.mode !== 'repeat_up'));
const setMotion = (change: Partial<Re4DissolveMotion>, live = false) => edit({ kind: 'dissolve-motion', preset: editing.value, change }, live);
const tints = ['#ff528f', '#ff9ec2', '#ff1405', '#ff1ca6', '#9e2eff', '#2e73ff', '#1ae0f2', '#ffb833', '#ffffff'];
function tint(color: string) {
  void props.perform({ kind: 'dissolve-edge', preset: editing.value, key: 'color', on: true, value: parseColor(color)! });
}
let sending = false, pending = false, active = false;
async function syncPreview() {
  pending = true;
  if (sending) return;
  sending = true;
  while (pending) {
    pending = false;
    const value = previewKeys.value.length && page.value === 'dissolve' && !nfOff.value ? percent.value : 0;
    const play = playing.value && !!ready.value && !!previewKeys.value.length && page.value === 'dissolve' && !nfOff.value;
    if (!value && !active && !play) continue;
    active = play || value > 0;
    failed.value = !await props.liveWrite({ kind: 'dissolve-preview', character: props.snapshot.character,
      owner: 'web', keys: previewKeys.value, percent: value, play, preset: editing.value });
    if (failed.value && play) { active = false; playing.value = false; }
  }
  sending = false;
}
function stopSurprise() { window.clearTimeout(surpriseTimer.value); surpriseTimer.value = undefined; }
function restore() { stopSurprise(); playing.value = false; percent.value = 0; void syncPreview(); }
// KeepAlive 按角色缓存勾选，离开时只还原实际材质和进度。
function leave() { restore(); }
function hidden() { if (document.hidden) leave(); }
watch(page, () => { restore(); hitMessage.value = undefined; });
watch([() => JSON.stringify(previewKeys.value), percent, editing, nfOff, playing, ready, () => JSON.stringify(motion.value)], () => {
  if (!previewKeys.value.length || nfOff.value) percent.value = 0;
  if (!previewKeys.value.length || nfOff.value || !ready.value) playing.value = false;
  void syncPreview();
});
let timer: number;
onMounted(() => {
  timer = window.setInterval(() => { if (active) void syncPreview(); }, 800);
  document.addEventListener('visibilitychange', hidden);
  window.addEventListener('pagehide', leave);
});
onDeactivated(leave);
onBeforeUnmount(() => {
  window.clearInterval(timer);
  document.removeEventListener('visibilitychange', hidden);
  window.removeEventListener('pagehide', leave);
  leave();
});
</script>

<template>
  <div v-if="nfOff" class="re4-banner" role="status">{{ t('newFeaturesOffPage') }}</div>
  <div class="re4-main" :class="{ 're4-nf-lock': nfOff }" :inert="nfOff">
    <div v-if="damage" class="fx-tabs" role="group" :aria-label="t('tabEffects')">
      <button v-for="item in (['dissolve', 'damage'] as const)" :key="item" :aria-pressed="page === item"
        @click="page = item">{{ t(item === 'dissolve' ? 'tabDissolve' : 'damageTab') }}</button>
    </div>
    <section v-if="page === 'damage' && hasRange" class="re4-panel re4-panel-body">
      <div class="re4-panel-title">{{ t('fxRange') }}</div>
      <Re4EffectRange :snapshot="snapshot" page="damage" :choices="choices" :visible="visible" :busy="busy" :perform="perform" :t="t" />
    </section>
    <section v-if="page === 'damage' && damage" class="re4-panel re4-panel-body re4-dis-presets">
      <div class="re4-panel-title">{{ t('hitTitle') }}</div>
      <p v-if="damageOff" class="re4-lead">{{ t('hitDisabled') }}</p>
      <template v-else>
        <Re4DamagePresets v-if="effects" :effects="effects" :busy="busy" :perform="perform" :t="t" />
        <div v-for="[field, label, lo, hi] in damageFields" :key="field" class="re4-row hit-row">
          <label :for="'hit-' + field">{{ t(label) }} <small class="re4-muted">{{ t(field === 'strength' ? 'fxScoped' : 'fxShared') }}</small></label>
          <input :id="'hit-' + field" type="range" :min="lo" :max="hi" step="0.05" :disabled="busy"
            :value="draft[field] ?? damage[field]" @input="draft[field] = Number(($event.target as HTMLInputElement).value)"
            @change="setDamage(field, Number(($event.target as HTMLInputElement).value))" />
          <Re4Num :value="draft[field] ?? damage[field]" :aria-label="t(label)" :min="lo" :max="hi" :disabled="busy"
            @preview="v => { draft[field] = v; }" @change="v => v !== undefined && setDamage(field, v)" /> ×
          <ElButton size="small" :disabled="busy || damage[field] === 1" @click="setDamage(field, 1)">{{ t('hitReset') }}</ElButton>
          <ElButton v-if="field === 'recovery'" size="small" :disabled="busy"
            :type="damage.recovery === 0 ? 'primary' : undefined" @click="setDamage('recovery', 0)">{{ t('hitKeep') }}</ElButton>
        </div>
        <p class="re4-lead">{{ t('hitInfo') }}</p>
        <div class="re4-row">
          <ElSelect v-model="part" size="small" :aria-label="t('hitPart')" style="width: 10em">
            <ElOption v-for="(label, id) in hitParts" :key="id" :value="id" :label="t(label)" />
          </ElSelect>
          <ElButton size="small" type="primary" :disabled="busy || !snapshot.character" @click="hitAction(false)">{{ t('hitTest') }}</ElButton>
          <ElButton size="small" :disabled="busy || !snapshot.character" @click="hitAction(true)">{{ t('hitClear') }}</ElButton>
          <span v-if="hitMessage" role="status" class="re4-small">{{ t(hitMessage) }}</span>
          <span v-if="damage.size !== 1" class="re4-muted re4-small">{{ t('hitCount') }} {{ damage.status.scaled }}</span>
        </div>
        <p class="re4-lead">{{ t('hitTestHint') }}</p>
        <Re4DamageOverrides v-if="effects?.fields?.length" :fields="effects.fields" :busy="busy" :perform="perform" :t="t" />
        <div v-if="damage.status.error && damage.size !== 1" role="alert">{{ t('hitError') }} · {{ damage.status.error }}</div>
      </template>
    </section>

    <template v-else>
    <section class="re4-panel re4-panel-body dis">
      <div class="re4-panel-title">{{ t('dissolveTransition') }}</div>
      <div v-if="lib" class="field">
        <span>{{ t('dissolveDefault') }}</span>
        <div class="re4-row">
          <ElSelect :model-value="lib.default" :empty-values="[null, undefined]" :disabled="busy" size="small" style="width: 14em"
            :aria-label="t('dissolveDefault')" @change="v => perform({ kind: 'dissolve-default', preset: String(v) })">
            <ElOption value="random" :label="t('dissolveDefaultRandom')" />
            <ElOption v-for="p in presets" :key="p.name" :value="p.name" :label="labelOf(p)" />
          </ElSelect>
          <span class="re4-muted re4-small">{{ t('dissolveDefaultHint') }}</span>
        </div>
      </div>
      <div class="field">
        <span>{{ t('uiDissolve') }}</span>
        <div class="re4-row">
          <ElSwitch :model-value="snapshot.settings.uiDissolveEnabled" :disabled="busy" size="small" :aria-label="t('uiDissolve')" @change="v => setting('ui_dissolve_enabled', v === true)" />
          <span class="re4-muted re4-small">{{ t('uiDissolveTime') }}</span>
          <Re4Num :value="snapshot.settings.uiDissolveTime" :min="0" :max="30" :disabled="busy" :aria-label="t('uiDissolveTime')"
            @change="v => v !== undefined && setting('ui_dissolve_time', v)" />
          <span class="re4-muted re4-small">{{ t('seconds') }}</span>
        </div>
      </div>
      <div v-if="re4 && lib" class="field">
        <span>{{ t('recolorLabel') }}</span>
        <div class="sub">
          <div class="re4-row">
            <ElSelect :model-value="lib.recolor ?? ''" :empty-values="[null, undefined]" :disabled="busy" size="small" style="width: 14em"
              :aria-label="t('recolorLabel')" @change="v => perform({ kind: 'dissolve-recolor', preset: String(v) })">
              <ElOption value="" :label="t('recolorFade')" />
              <ElOption v-for="p in lookPresets" :key="p.name" :value="p.name" :label="labelOf(p)" />
            </ElSelect>
            <ElSwitch v-if="lib.recolor" :model-value="lib.recolorTint !== false" :disabled="busy" size="small" :active-text="t('recolorTint')"
              @change="v => perform({ kind: 'dissolve-recolor-tint', on: v === true })" />
          </div>
          <p class="re4-lead">{{ t('recolorHint') }}</p>
        </div>
      </div>
      <div v-if="lib && snapshot.configVersion === 3" class="field">
        <span>{{ t('disRefs') }}</span>
        <dl v-if="uses.length" class="uses">
          <template v-for="u in uses" :key="u.preset"><dt>{{ dissolveLabel(snapshot, u.preset) }}</dt><dd>{{ u.parts.join(t('disUseSep')) }}</dd></template>
        </dl>
        <div v-else class="re4-row"><span class="re4-muted re4-small">{{ t('disRefsNone') }}</span></div>
      </div>
      <div v-if="effects?.light" class="field">
        <span>{{ t('disLight') }}</span>
        <div class="re4-row"><span>{{ dissolveLabel(snapshot, effects.light) }}</span>
          <ElButton size="small" :disabled="busy" @click="setLight('')">{{ t('scanStop') }}</ElButton></div>
      </div>
      <div v-if="hasRange" class="field">
        <span>{{ t('disPickTitle') }}</span>
        <Re4EffectRange :snapshot="snapshot" page="dissolve" :choices="choices" :visible="visible" :busy="busy" :perform="perform" :t="t" />
      </div>
    </section>

    <section v-if="lib" class="re4-panel re4-panel-body dis">
      <div class="re4-panel-title">{{ t('dissolvePresets') }}</div>
      <div class="tiles" role="group" :aria-label="t('dissolvePresets')">
        <button v-for="p in presets" :key="p.name" type="button" class="tile" :aria-pressed="p.name === editing" :title="labelOf(p) + ' · ' + usage(p.name, true)" @click="editing = p.name"
          @pointerenter="hovered = p.name" @pointerleave="hovered = ''" @focus="hovered = p.name" @blur="hovered = ''">
          <Re4DissolveThumb :preset="p" :active="hovered === p.name || (rolling && p.name === editing)" />
          <b>{{ labelOf(p) }}</b><small>{{ usage(p.name) }}</small>
        </button>
        <button type="button" class="tile new" :disabled="busy" @click="openNew">+ {{ t('dissolvePresetNew') }}</button>
      </div>
      <div v-if="current" class="re4-row">
        <ElButton size="small" :disabled="busy" @click="openRename">{{ t('rename') }}</ElButton>
        <ElButton size="small" type="danger" plain :disabled="busy" @click="confirmDelete = true">{{ t('delete') }}</ElButton>
      </div>
      <template v-if="hasRange">
        <div class="re4-row dis-progress">
          <label for="dis-progress">{{ t('disPreview') }}</label>
          <ElButton v-if="motion" size="small" :disabled="!playing && (!previewKeys.length || !ready || busy)"
            :type="playing ? 'danger' : 'primary'" @click="stopSurprise(); percent = 0; playing = !playing">{{ t(playing ? 'disStop' : 'disPlay') }}</ElButton>
          <input id="dis-progress" v-model.number="percent" type="range" min="0" max="100" :disabled="!previewKeys.length" @input="playing = false" />
          <output>{{ playing ? '…' : percent + '%' }}</output>
          <ElButton size="small" :disabled="!percent && !playing" @click="restore">{{ t('disRestore') }}</ElButton>
        </div>
        <p class="re4-lead">{{ t('disPreviewHint') }}</p>
        <div v-if="failed" role="alert">{{ t('disFailed') }}</div>
      </template>
      <ElDialog v-model="dialog.open" :title="dialog.mode === 'rename' ? t('dissolvePresetRename') : t('dissolvePresetNew')" width="420px" append-to-body>
        <div class="re4-pal-dialog">
          <ElInput v-model="dialog.name" size="small" :placeholder="t('dissolvePresetName')" maxlength="48" @keyup.enter="submitDialog" />
          <span v-if="nameTaken" class="re4-small re4-bad-text">{{ t('dissolvePresetTaken') }}</span>
          <template v-if="dialog.mode === 'new'">
            <label class="re4-small"><input v-model="dialog.from" type="radio" value="none"> {{ t('dissolveFromNone') }}</label>
            <label v-if="editing" class="re4-small"><input v-model="dialog.from" type="radio" value="current"> {{ t('dissolveFromCurrent', shown) }}</label>
            <template v-if="re4">
              <label v-for="k in kits" :key="k.id" class="re4-small"><input v-model="dialog.from" type="radio" :value="'kit:' + k.id"> {{ t('lookKit', pick(k.label) ?? k.id) }}</label>
            </template>
          </template>
        </div>
        <template #footer>
          <ElButton size="small" @click="dialog.open = false">{{ t('cancel') }}</ElButton>
          <ElButton size="small" type="primary" :disabled="busy || !dialogOk" @click="submitDialog">{{ t('confirm') }}</ElButton>
        </template>
      </ElDialog>
      <ElDialog v-model="confirmDelete" :title="t('dissolvePresetDelete')" width="420px" append-to-body>
        <p class="re4-small">{{ t('dissolvePresetDeleteBody', shown) }}</p>
        <template #footer>
          <ElButton size="small" @click="confirmDelete = false">{{ t('cancel') }}</ElButton>
          <ElButton size="small" type="danger" :disabled="busy" @click="doDelete">{{ t('delete') }}</ElButton>
        </template>
      </ElDialog>
    </section>

    <section v-if="current" class="re4-panel re4-panel-body dis">
      <div class="adjust-head">
        <div class="re4-panel-title">{{ t('dissolveAdjust', shown) }}</div>
        <template v-if="re4">
          <template v-if="lib && current.name === lib.surprise">
            <ElButton size="small" :disabled="busy || !lib.surpriseBack" @click="surprise(true)">{{ t('surpriseBack') }}</ElButton>
            <ElButton size="small" :disabled="busy" :title="t('surpriseKeepTip')" @click="openRename">{{ t('surpriseKeep') }}</ElButton>
          </template>
          <ElButton size="small" type="primary" :disabled="busy" :title="t('surpriseTip')" @click="surprise()">{{ t('surprise') }}</ElButton>
        </template>
      </div>
      <div class="field">
        <span>{{ t('dissolveShape') }}</span>
        <ElSelect :model-value="current.shape" :disabled="busy" size="small" style="width: 12em" :title="t('dissolveShapeLead')" :aria-label="t('dissolveShape')" @change="setShape">
          <ElOption value="random" :label="t('effectRandom')" />
          <ElOption v-for="s in shapes" :key="s.id" :value="s.id" :label="shapeLabel(s.id)" />
        </ElSelect>
      </div>
      <template v-if="scan">
        <div class="field">
          <span>{{ t('scanMode') }}</span>
          <div class="re4-row">
            <template v-for="(key, mode) in scanModes" :key="mode">
              <ElButton v-if="re4 || ['original', 'map', 'uv', 'world'].includes(mode)" size="small" :disabled="busy"
                :type="scan.mode === mode ? 'primary' : undefined" :aria-pressed="scan.mode === mode" @click="setScan({ mode })">{{ t(key) }}</ElButton>
            </template>
            <ElSwitch v-if="scan.mode === 'map' || scan.mode === 'uv'" :model-value="scan.uv2" :disabled="busy"
              size="small" inactive-text="UV1" active-text="UV2" @change="v => setScan({ uv2: v === true })" />
          </div>
        </div>
        <div v-if="scan.mode !== 'original'" class="field">
          <span />
          <div class="sub">
            <p v-if="scan.mode === 'map'" class="re4-lead">{{ t('scanMapHint') }}</p>
            <template v-if="scan.mode === 'uv' || scan.mode === 'world' || (re4 && spatial)">
              <p v-if="!spatial" class="re4-lead">{{ t(scan.mode === 'uv' ? 'scanUVHint' : 'scanWorldHint') }}</p>
              <template v-else>
                <div class="re4-row">
                  <span>{{ t('scanBone') }}</span>
                  <ElSelect :model-value="scan.bone" :aria-label="t('scanBone')" :disabled="busy" size="small" style="width: 15em" :title="t('scanFollow')"
                    @change="bone => setScan({ bone })">
                    <ElOption v-for="(key, bone) in bones" :key="bone" :value="bone" :label="t(key) + ' · ' + bone" />
                  </ElSelect>
                  <ElSwitch :model-value="scan.inward" :disabled="busy" size="small" :active-text="t('scanInward')" @change="v => setScan({ inward: v === true })" />
                </div>
                <p v-if="scan.mode !== 'sphere'" class="re4-lead">{{ t(scan.mode === 'cylinder' ? 'scanCylinderHint' : 'scanSymmetricHint') }}</p>
              </template>
              <div v-if="scan.mode !== 'sphere'" class="re4-row">
                <ElButton v-for="[axis, change] in directions" :key="axis" size="small" :disabled="busy" @click="setScan(change)">{{ axis }}</ElButton>
              </div>
              <div class="re4-row">
                <label v-for="[field, key, lo, hi] in scanFields" :key="field">{{ t(key) }}
                  <Re4Num :value="scan[field]" :min="lo" :max="hi" :disabled="busy" :aria-label="t(key)" @preview="v => setScan({ [field]: v }, true)" @change="v => v !== undefined && setScan({ [field]: v })" />
                </label>
              </div>
            </template>
            <p v-if="re4 && capability && capability.supported < capability.total" class="re4-lead">
              <span class="shape-mark">◆</span> {{ t('scanCap', capability.supported, capability.total) }}<br />{{ t('scanCompat') }}</p>
          </div>
        </div>
      </template>
      <div v-for="e in edges(true)" :key="e.key" class="field">
        <span :title="hint(e)">{{ label(e) }}</span>
        <div class="re4-row">
          <ElSwitch :model-value="e.on" :disabled="busy" size="small" :aria-label="label(e)" @change="v => edge(e.key, { on: v === true })" />
          <template v-if="e.kind === 'color'">
            <ElColorPicker :model-value="colorOf(e.key)" :disabled="!e.on" :aria-label="t('disMain')" @active-change="v => setColor(e.key, v, true)" @change="v => setColor(e.key, v)" />
            <template v-if="re4 && look?.on">
              <span>{{ t('lookColor2') }}</span>
              <ElColorPicker :model-value="colorOf('color2')" :aria-label="t('lookColor2')" @active-change="v => setColor('color2', v, true)" @change="v => setColor('color2', v)" />
            </template>
            <button v-for="c in tints" :key="c" class="dis-tint" type="button" :style="{ background: c }" :aria-label="t('disTint') + ' ' + c" :title="c" :disabled="busy" @click="tint(c)" />
          </template>
          <Re4Num v-else :value="typeof e.value === 'number' ? e.value : undefined" :min="e.min" :max="e.max" :disabled="busy || !e.on"
            :aria-label="label(e)" @preview="v => edge(e.key, { value: v }, true)" @change="v => v !== undefined && edge(e.key, { value: v })" />
          <span v-if="!e.on" class="re4-muted re4-small">{{ t('scanOriginal') }}</span>
        </div>
      </div>
      <div v-if="re4 && look?.on" class="field">
        <label for="look-behind">{{ t('lookBehind') }}</label>
        <div class="re4-row scan-band">
          <input id="look-behind" type="range" min="0" max="1" step="0.01" :disabled="busy" :value="lookDraft.behind ?? look.behind"
            @input="dragLook('behind', ($event.target as HTMLInputElement).valueAsNumber)" @change="setLookNumber('behind', ($event.target as HTMLInputElement).valueAsNumber)" />
          <Re4Num :value="lookDraft.behind ?? look.behind" :min="0" :max="1" :aria-label="t('lookBehind')" :disabled="busy" @preview="v => dragLook('behind', v)" @change="v => v !== undefined && setLookNumber('behind', v)" />
        </div>
      </div>

      <div><ElButton size="small" :aria-expanded="advanced" @click="advanced = !advanced">{{ advanced ? '−' : '+' }} {{ t('disAdvanced') }}</ElButton></div>
      <template v-if="advanced">
        <div v-if="re4 && look" class="group">
          <strong>{{ t('lookSpeed') }}</strong>
          <div class="re4-row">
            <ElButton v-for="(name, curve) in curves" :key="curve" size="small" :disabled="busy"
              :type="look.curve === curve ? 'primary' : undefined" :aria-pressed="look.curve === curve" @click="setLook({ curve })">{{ t(name) }}</ElButton>
            <span class="re4-muted re4-small">{{ t('lookSpeedHint') }}</span>
          </div>
        </div>
        <div v-if="re4 && look" class="group">
          <strong>{{ t('lookTitle') }}</strong>
          <p class="re4-lead">{{ t('lookHint') }} <template v-if="capability">{{ t('lookCap', capability.fx ?? 0, capability.total) }}</template></p>
          <div class="re4-row">
            <ElSwitch :model-value="look.on" :disabled="busy" size="small" :active-text="t('lookOn')" @change="v => setLook({ on: v === true })" />
            <ElSwitch v-if="look.on" :model-value="look.uv2" :disabled="busy" size="small" :active-text="t('lookUv2')" @change="v => setLook({ uv2: v === true })" />
          </div>
          <template v-if="look.on">
            <div v-for="[key, name, hi] in LOOK" :key="key" class="re4-row scan-band">
              <label :for="'look-' + key">{{ t(name) }}</label>
              <input :id="'look-' + key" type="range" min="0" :max="hi" step="0.01" :disabled="busy" :value="lookDraft[key] ?? look[key]"
                @input="dragLook(key, ($event.target as HTMLInputElement).valueAsNumber)"
                @change="setLookNumber(key, ($event.target as HTMLInputElement).valueAsNumber)" />
              <Re4Num :value="lookDraft[key] ?? look[key]" :min="0" :max="hi" :aria-label="t(name)" :disabled="busy" @preview="v => dragLook(key, v)" @change="v => v !== undefined && setLookNumber(key, v)" />
            </div>
          </template>
        </div>
        <div class="group">
          <strong>{{ t('dissolveEdge') }}</strong>
          <p class="re4-lead">{{ t('dissolveEdgeLead') }}</p>
          <div v-if="re4 && scan" class="re4-row">
            <span>{{ t('scanGlow') }}</span>
            <ElButton v-for="(key, glow) in glowModes" :key="glow" size="small" :disabled="busy"
              :type="scan.glow === glow ? 'primary' : undefined" :aria-pressed="scan.glow === glow" @click="setScan({ glow })">{{ t(key) }}</ElButton>
          </div>
          <div v-for="e in edges(false)" :key="e.key" class="re4-row">
            <ElSwitch :model-value="e.on" :disabled="busy" size="small" :aria-label="label(e)" @change="v => edge(e.key, { on: v === true })" />
            <span :class="{ 're4-muted': !e.on }">{{ label(e) }}</span>
            <Re4Num :value="typeof e.value === 'number' ? e.value : undefined" :min="e.min" :max="e.max" :disabled="busy || !e.on"
              :aria-label="label(e)" @preview="v => edge(e.key, { value: v }, true)" @change="v => v !== undefined && edge(e.key, { value: v })" />
            <span class="re4-muted re4-small">{{ hint(e) }}</span>
          </div>
        </div>
        <div v-if="re4 && scan" class="group">
          <strong>{{ t('disBand') }}</strong>
          <div class="re4-row">
            <span>{{ t('scanDisplay') }}</span>
            <ElButton v-for="(key, show) in showModes" :key="show" size="small" :disabled="busy"
              :type="scan.show === show ? 'primary' : undefined" :aria-pressed="scan.show === show" @click="setScan({ show })">{{ t(key) }}</ElButton>
          </div>
          <template v-for="[field, key] in bandFields" :key="field">
            <div v-if="field === 'band' || scan.show === 'light'" class="re4-row scan-band">
              <label :for="'dis-' + field">{{ t(key) }}</label>
              <input :id="'dis-' + field" type="range" min="0" max="1" step="0.01" :value="bandDraft[field] ?? scan[field]"
                :disabled="busy || (field === 'fill' && !scan.band)" @input="dragBand(field, ($event.target as HTMLInputElement).valueAsNumber)"
                @change="setBand(field, ($event.target as HTMLInputElement).valueAsNumber)" />
              <Re4Num :value="bandDraft[field] ?? scan[field]" :min="0" :max="1" :aria-label="t(key)"
                :disabled="busy || (field === 'fill' && !scan.band)" @preview="v => dragBand(field, v)" @change="v => v !== undefined && setBand(field, v)" />
            </div>
          </template>
          <p class="re4-lead">{{ t(scan.show === 'light' ? 'scanLightHint' : 'scanBandHint') }}</p>
          <p v-if="scan.show === 'light' && scan.glow === 'off'" class="re4-small">{{ t('scanLightOff') }}</p>
          <template v-if="snapshot.character && scan.show === 'light'">
            <div v-if="effects?.light !== editing" class="re4-row">
              <ElButton type="primary" size="small" :disabled="busy || !ready" @click="setLight(editing)">{{ t('scanKeep') }}</ElButton>
            </div>
            <p class="re4-lead">{{ t('scanKeepHint') }}</p>
          </template>
        </div>
        <div v-if="motion && hasRange" class="group">
          <strong>{{ t('disMotion') }}</strong>
          <div class="re4-row">
            <ElButton v-for="(name, mode) in modes" :key="mode" size="small" :disabled="busy"
              :type="motion.mode === mode ? 'primary' : undefined" @click="setMotion({ mode })">{{ t(name) }}</ElButton>
          </div>
          <div v-if="motion.mode === 'action'" class="re4-row">
            <ElSelect :model-value="ready ? motion.action : undefined" :placeholder="t('disChoose')" size="small"
              :aria-label="t('disChoose')" style="width: 15em" :disabled="busy" @change="a => setMotion({ action: String(a) })">
              <ElOption v-for="c in triggers" :key="c.id" :value="c.id" :label="c.label" />
            </ElSelect>
            <ElSwitch :model-value="motion.invert" :disabled="busy" size="small" :active-text="t('disInvert')" @change="v => setMotion({ invert: v === true })" />
          </div>
          <div class="re4-row">
            <ElButton v-for="(name, curve) in curves" :key="curve" size="small" :disabled="busy"
              :type="motion.curve === curve ? 'primary' : undefined" @click="setMotion({ curve })">{{ t(name) }}</ElButton>
          </div>
          <div class="re4-row">
            <label v-for="[k, name, min, max] in fields" :key="k">{{ t(name) }}
              <Re4Num :value="motion[k]" :min="min" :max="max" :disabled="busy" :aria-label="t(name)" @preview="v => setMotion({ [k]: v }, true)" @change="v => v !== undefined && setMotion({ [k]: v })" />
            </label>
          </div>
          <p class="re4-lead">{{ t('disMotionHint') }}</p>
          <span class="re4-small re4-muted">REF Dissolve Kit v1.9 · Xiao er</span>
        </div>
      </template>
    </section>

    <section v-if="others().length" class="re4-panel re4-panel-body">
      <div class="re4-panel-title">{{ t('dissolveOthers') }}</div>
      <p class="re4-lead">{{ t('dissolveOthersLead') }}</p>
      <div v-for="p in others()" :key="p.id" class="re4-row">
        <span>{{ pick(p.name) ?? p.id }}</span>
        <ElSelect :model-value="p.mode" :disabled="busy" size="small" style="width: 12em" :aria-label="pick(p.name) ?? p.id"
          @change="v => selectOther(p.id, v)">
          <ElOption value="random" :label="t('effectRandom')" />
          <ElOption v-for="id in p.effects" :key="id" :value="id" :label="effectLabel(p, id)" />
        </ElSelect>
        <span class="re4-muted re4-small">{{ t('dissolveEffectHint') }}</span>
      </div>
    </section>
    </template>
  </div>
</template>

<style scoped>
.shape-mark { color: var(--el-color-primary); font-size: .8em; }
.scan-cap { margin: 8px 0; }
.scan-band label { min-width: 8em; }
.scan-band input[type="range"] { flex: 1; min-width: 6em; max-width: 24em; accent-color: var(--el-color-primary); }
.fx-tabs { display: flex; width: min(100%, 320px); gap: 4px; border: 1px solid var(--el-border-color); border-radius: 6px; padding: 3px; }
.fx-tabs button { flex: 1; color: inherit; background: transparent; font: inherit; cursor: pointer; padding: 6px 14px; border: none; border-radius: 4px; }
.fx-tabs button[aria-pressed=true] { background: var(--el-color-primary); color: #102122; font-weight: 600; }
.fx-tabs button:hover { box-shadow: inset 0 0 0 1px var(--el-color-primary); }
.hit-row label { min-width: 12em; }
.hit-row input[type="range"] { flex: 1; max-width: 22em; min-width: 8em; accent-color: var(--el-color-primary); }
.dis-tint { cursor: pointer; width: 22px; height: 22px; border-radius: 50%; border: 1px solid var(--el-border-color); }
.dis-progress input { accent-color: var(--el-color-primary); }
.dis-progress input { accent-color: var(--el-color-primary); }
.dis-progress input { flex: 1; min-width: 50px; }
.dis-progress output { min-width: 4em; text-align: right; font-variant-numeric: tabular-nums; }
.re4-dis-presets .re4-row { gap: 6px; }
.dis { gap: 10px; }
.dis .el-button + .el-button, .re4-dis-presets .el-button + .el-button { margin-left: 0; }
.dis label { display: inline-flex; gap: 4px; align-items: center; }
.field { display: grid; grid-template-columns: 7em minmax(0, 1fr); gap: 4px 12px; align-items: start; }
.field > :first-child { padding-top: 3px; color: var(--avm-muted); }
.sub, .group { display: grid; gap: 8px; min-width: 0; }
.group { border-top: 1px solid var(--el-border-color); padding-top: 10px; }
.tiles { display: grid; grid-template-columns: repeat(auto-fill, minmax(116px, 1fr)); gap: 8px; }
.tile { display: grid; gap: 2px; align-content: start; padding: 7px 8px; text-align: left; font: inherit; color: inherit; background: transparent; border: 1px solid var(--el-border-color); border-radius: 8px; cursor: pointer; min-width: 0; overflow-wrap: anywhere; }
.tile small { color: var(--avm-muted); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.uses { display: grid; grid-template-columns: max-content minmax(0, 1fr); gap: 4px 14px; margin: 0; padding-top: 3px; }
.uses dt { max-width: 14em; overflow-wrap: anywhere; }
.uses dd { margin: 0; color: var(--avm-muted); }
.tile:hover { border-color: var(--el-color-primary); }
.tile[aria-pressed=true] { border-color: var(--el-color-primary); box-shadow: inset 0 0 0 1px var(--el-color-primary); }
.tile.new { align-content: center; text-align: center; border-style: dashed; }
.adjust-head { display: flex; flex-wrap: wrap; gap: 6px; align-items: center; }
.adjust-head .re4-panel-title { flex: 1 1 auto; min-width: 0; overflow-wrap: anywhere; }
@media (max-width: 560px) { .uses { grid-template-columns: minmax(0, 1fr); } .field { grid-template-columns: minmax(0, 1fr); } .field > span:empty { display: none; } }
</style>
