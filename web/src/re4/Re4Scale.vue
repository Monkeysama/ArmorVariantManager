<script setup lang="ts">
import { computed, onBeforeUnmount, onDeactivated, ref, shallowRef, watch } from 'vue';
import Re4Num from './Re4Num.vue';
import type { Re4Translate } from './i18n';
import type { Re4CameraAxis, Re4CameraEdit, Re4LiveWrite, Re4ModelScale, Re4Perform, Re4ScaleVector } from './types';

const props = defineProps<{ scale: Re4ModelScale; character: string; disabled: boolean; busy: boolean;
  t: Re4Translate; perform: Re4Perform; liveWrite: Re4LiveWrite }>();
const saving = ref(false);
const locked = computed(() => props.busy || saving.value);
const name = ref('root');
const search = ref('');
const linked = ref(true);
const mirror = ref(false);
const confirming = ref(false);
const cameraOpen = ref(false);
const cameraDraft = shallowRef<{ field: Re4CameraAxis; value: number }>();
const cameraFields = [
  ['distance', 'scaleDistance'], ['height', 'scaleHeight'], ['shoulder', 'scaleShoulder'], ['fov', 'scaleFov'],
] as const;
const unit = { x: 1, y: 1, z: 1 };
const zero = { x: 0, y: 0, z: 0 };
const channel = ref<'scale' | 'offset'>('scale');
const offset = computed(() => channel.value === 'offset');
const uniform = computed(() => !offset.value && linked.value);
const neutral = computed(() => offset.value ? zero : unit);
const values = computed(() => offset.value ? props.scale.offsets : props.scale.values);
const min = computed(() => offset.value ? props.scale.offsetMin : props.scale.min);
const max = computed(() => offset.value ? props.scale.offsetMax : props.scale.max);
type Axis = keyof Re4ScaleVector;
const axes: Axis[] = ['x', 'y', 'z'];
const draft = shallowRef<Re4ScaleVector>();
const modified = computed(() => new Set([...Object.keys(props.scale.values), ...Object.keys(props.scale.offsets)]));
const available = computed(() => new Set(props.scale.names));
const present = computed(() => available.value.has(name.value));
const saved = computed(() => values.value[name.value] ?? neutral.value);
const shown = computed(() => draft.value ?? saved.value);
const paired = computed(() => present.value && /^[LR]_/.test(name.value)
  && available.value.has((name.value.startsWith('L_') ? 'R_' : 'L_') + name.value.slice(2)));
const rows = computed(() => {
  const names = [...new Set([...available.value, ...modified.value])];
  const q = search.value.trim().toLowerCase();
  return names.map((n, i) => ({ n, depth: props.scale.depths?.[i] ?? 0 }))
    .filter(r => r.n !== 'root' && r.n.toLowerCase().includes(q));
});
function select(n: string) {
  name.value = n;
  confirming.value = mirror.value = false;
  draft.value = undefined;
  const v = props.scale.values[n] ?? unit;
  linked.value = v.x === v.y && v.y === v.z;
}
watch(() => props.scale.open, open => {
  if (open) { channel.value = 'scale'; select('root'); }
}, { immediate: true });
function view(open: boolean) {
  return props.perform({ kind: 'scale-view', character: props.character, open });
}
onDeactivated(() => {
  cancelDrag();
  if (props.scale.open) void view(false);
});
onBeforeUnmount(() => cancelDrag());

// 拖动时最多一个写入在途。松手先排空预览，再提交最终值，避免迟到的预览盖住结果。
function action(value: Re4ScaleVector) {
  return { kind: 'scale-set' as const, character: props.character, channel: channel.value,
    bone: name.value, value, mirror: paired.value && mirror.value };
}
function cameraAction(camera: Re4CameraEdit) {
  return { kind: 'scale-set' as const, character: props.character, camera };
}
type Edit = ReturnType<typeof action> | ReturnType<typeof cameraAction> |
  { kind: 'scale-set'; character: string; cancel: true; live: true };
let pending: Edit | undefined;
let flight: Promise<void> | undefined;
async function send() {
  while (pending) {
    const a = pending;
    pending = undefined;
    await props.liveWrite({ ...a, live: true });
  }
}
function vector(axis: Axis, v: number) {
  return uniform.value ? { x: v, y: v, z: v } : { ...shown.value, [axis]: v };
}
// 横拖相对于按下时的值。只捕获数字框左侧的空白区域，保留框内的原生文本选择。
let drag: { id: number; x: number; start: number; axis: Axis } | undefined;
function startDrag(axis: Axis, e: PointerEvent) {
  if (drag || e.button !== 0 || !e.isPrimary || locked.value || props.disabled) return;
  if (document.activeElement instanceof HTMLInputElement) document.activeElement.blur();
  if (locked.value) return;
  e.preventDefault();
  (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
  drag = { id: e.pointerId, x: e.clientX, start: shown.value[axis], axis };
  window.addEventListener('blur', cancelDrag);
}
function moveDrag(e: PointerEvent) {
  if (!drag || drag.id !== e.pointerId) return;
  const dx = e.clientX - drag.x;
  if (!draft.value && Math.abs(dx) < 3) return;
  const v = drag.start + dx * (offset.value ? 0.05 : 0.005);
  const n = Math.max(min.value, Math.min(max.value, Math.round(v * 1000) / 1000));
  if (shown.value[drag.axis] === n) return;
  draft.value = vector(drag.axis, n);
  queue(action(draft.value));
}
function endDrag(e: PointerEvent) {
  if (!drag || drag.id !== e.pointerId) return;
  moveDrag(e);
  if (!draft.value || draft.value[drag.axis] === drag.start) return cancelDrag();
  drag = undefined;
  window.removeEventListener('blur', cancelDrag);
  void save(draft.value);
}
function cancelDrag() {
  if (!drag) return;
  drag = undefined;
  window.removeEventListener('blur', cancelDrag);
  if (draft.value) {
    draft.value = undefined;
    queue({ kind: 'scale-set', character: props.character, cancel: true, live: true });
  }
}
watch(() => props.disabled || !props.scale.open || !present.value, stop => { if (stop) cancelDrag(); });
function previewCamera(field: Re4CameraAxis, e: Event) {
  cameraDraft.value = { field, value: (e.target as HTMLInputElement).valueAsNumber };
  queue(cameraAction(cameraDraft.value));
}
function queue(a: Edit) {
  pending = a;
  flight ??= send().finally(() => { flight = undefined; });
}
function save(value: Re4ScaleVector) {
  return commit(action(value));
}
function saveCamera(camera: Re4CameraEdit) {
  return commit(cameraAction(camera));
}
async function commit(a: Edit) {
  saving.value = true;
  pending = undefined;
  try {
    if (flight) await flight;
    await props.perform(a);
  } finally {
    draft.value = undefined;
    cameraDraft.value = undefined;
    saving.value = false;
  }
}
function linkAxes() {
  const { x, y, z } = shown.value;
  if (linked.value && (x !== y || x !== z)) void save({ x, y: x, z: x });
}
function resetAll() {
  confirming.value = false;
  void props.perform({ kind: 'scale-set', character: props.character, channel: channel.value, resetAll: true });
}
</script>

<template>
  <section class="re4-panel re4-panel-body scale" :class="{ 're4-nf-lock': disabled }" :inert="disabled">
    <button class="heading" :aria-expanded="!!scale.open" :disabled="locked" @click="view(!scale.open)">
      <span>{{ scale.open ? '▾' : '▸' }} {{ t('scaleTitle') }}</span>
      <span class="re4-muted re4-small">{{ t('scaleCount', modified.size) }}</span>
    </button>
    <template v-if="scale.open">
      <div v-if="scale.error" role="alert" class="re4-bad-text">{{ scale.error }}</div>
      <div class="editor">
        <div class="picker">
          <input v-model="search" type="search" :aria-label="t('scaleFind')" :placeholder="t('scaleFind')" spellcheck="false">
          <button :disabled="locked" :aria-pressed="name === 'root'" @click="select('root')">{{ t('scaleRoot') }} · root {{ modified.has('root') ? '●' : '' }}</button>
          <div class="bones">
            <button :disabled="locked" v-for="r in rows" :key="r.n" :style="{ paddingLeft: (6 + Math.min(7, r.depth) * 7) + 'px' }"
              :aria-pressed="name === r.n" :title="r.n" @click="select(r.n)">{{ r.n }} {{ modified.has(r.n) ? '●' : '' }}</button>
            <span v-if="!rows.length" class="re4-small re4-muted">{{ t('scaleEmpty') }}</span>
          </div>
        </div>
        <div>
          <strong>{{ name === 'root' ? t('scaleRoot') : name }}</strong>
          <div v-if="scale.offsetMin !== undefined" class="re4-seg modes">
            <button :aria-pressed="!offset" :disabled="locked" @click="channel = 'scale'; confirming = false">{{ t('scaleMode') }}</button>
            <button :aria-pressed="offset" :disabled="locked" @click="channel = 'offset'; confirming = false">{{ t('offsetMode') }}</button>
          </div>
          <div v-if="present && (!offset || paired)" class="options">
            <label v-if="!offset"><input v-model="linked" type="checkbox" :disabled="locked" @change="linkAxes">{{ t('scaleLink') }}</label>
            <label v-if="paired"><input v-model="mirror" :disabled="locked" type="checkbox">{{ t('scaleMirror') }}</label>
          </div>
          <p v-if="!present" class="re4-muted">{{ t('notOnModel') }}</p>
          <template v-if="present">
            <div v-for="axis in (uniform ? axes.slice(0, 1) : axes)" :key="channel + axis" class="drag-row">
              <div class="drag-zone" :aria-disabled="locked" :title="t('scaleDrag')"
                @pointerdown="startDrag(axis, $event)" @pointermove="moveDrag" @pointerup="endDrag"
                @pointercancel="cancelDrag" @lostpointercapture="cancelDrag">
                {{ uniform ? 'XYZ' : axis.toUpperCase() }}
              </div>
              <Re4Num :aria-label="name + ' ' + (offset ? 'cm ' : '') + axis.toUpperCase()"
                :value="shown[axis]" :min="min" :max="max" :disabled="locked"
                @change="v => v !== undefined && save(vector(axis, v))" />
            </div>
            <p class="re4-small re4-muted">{{ t('scaleDrag') }}</p>
          </template>
          <p class="re4-small re4-muted">{{ t(offset ? 'offsetHint' : 'scaleHint') }}</p>
        </div>
      </div>
      <div class="re4-seg">
        <template v-if="confirming">
          <span>{{ t(offset ? 'offsetConfirm' : 'scaleConfirm') }}</span>
          <button :disabled="locked" @click="resetAll">{{ t('yes') }}</button>
          <button @click="confirming = false">{{ t('cancel') }}</button>
        </template>
        <template v-else>
          <button :disabled="locked" @click="view(true)">{{ t('scaleReload') }}</button>
          <button :disabled="locked || (!values[name] && !(paired && mirror))" @click="save(neutral)">{{ t('scaleReset') }}</button>
          <button :disabled="locked || !Object.keys(values).length" @click="confirming = true">{{ t(offset ? 'offsetClear' : 'scaleClear') }}</button>
        </template>
      </div>
      <div v-if="name === 'root' && scale.camera && scale.cameraRanges" class="camera">
        <div class="camera-top">
          <label><input type="checkbox" :checked="scale.camera.follow" :disabled="locked"
            @change="saveCamera({ field: 'follow', value: !scale.camera.follow })">{{ t('scaleFollow') }}</label>
          <button class="adjust" :aria-expanded="cameraOpen" :disabled="locked" @click="cameraOpen = !cameraOpen">
            {{ cameraOpen ? '▾' : '▸' }} {{ t('scaleCamera') }}
          </button>
        </div>
        <template v-if="cameraOpen">
          <div v-for="[field, label] in cameraFields" :key="field" class="axis">
            <span>{{ t(label) }}</span>
            <input type="range" :aria-label="t(label)" :min="scale.cameraRanges[field].min" :max="scale.cameraRanges[field].max"
              :step="scale.cameraRanges[field].step" :disabled="locked"
              :value="cameraDraft?.field === field ? cameraDraft.value : scale.camera[field]"
              @input="previewCamera(field, $event)"
              @change="saveCamera({ field, value: ($event.target as HTMLInputElement).valueAsNumber })">
            <Re4Num :aria-label="t(label)" :value="cameraDraft?.field === field ? cameraDraft.value : scale.camera[field]"
              :min="scale.cameraRanges[field].min" :max="scale.cameraRanges[field].max" :disabled="locked"
              @change="v => v !== undefined && saveCamera({ field, value: v })" />
          </div>
          <div class="camera-foot">
            <span class="re4-small re4-muted">{{ t('scaleCameraHint') }}</span>
            <button class="adjust" :disabled="locked" @click="saveCamera({ reset: true })">{{ t('scaleCameraReset') }}</button>
          </div>
        </template>
      </div>
    </template>
  </section>
</template>

<style scoped>
.heading, .picker button { border: 0; background: transparent; color: inherit; font: inherit; cursor: pointer; text-align: left; width: 100%; }
.heading, .options, .axis { display: flex; align-items: center; gap: 10px; }
.heading { justify-content: space-between; padding: 4px 0; }
.editor { display: grid; grid-template-columns: minmax(10em, 38%) minmax(0, 1fr); gap: 16px; margin: 12px 0; }
.picker { border: 1px solid var(--avm-line); border-radius: 6px; overflow: hidden; }
.picker input { width: 100%; background: transparent; color: inherit; border: 0; border-bottom: 1px solid var(--avm-line); padding: 7px; font: inherit; }
.picker button { display: block; padding: 4px 6px; white-space: nowrap; text-overflow: ellipsis; overflow: hidden; }
.picker button[aria-pressed=true], .picker button:hover { color: var(--avm-accent); background: var(--re4-soft); }
.bones { overflow: auto; height: 152px; }
strong { overflow-wrap: anywhere; }
.modes { margin: 9px 0; }
.modes button[aria-pressed=true] { color: var(--avm-accent); background: var(--re4-soft); border-color: var(--avm-accent); }
.drag-row { display: flex; align-items: center; }
.drag-zone { flex: 1; display: flex; align-items: center; justify-content: space-between; min-height: 30px; padding: 0 8px;
  color: var(--avm-muted); border-radius: 4px; cursor: ew-resize; touch-action: none; user-select: none; }
.drag-zone[aria-disabled=true] { cursor: default; }
.drag-zone[aria-disabled=false]:is(:hover, :active) { background: var(--re4-soft); color: var(--avm-accent); }
.drag-zone[aria-disabled=false]:is(:hover, :active)::after { content: '↔'; }
.options { flex-wrap: wrap; margin: 10px 0; }
.axis { font-variant-numeric: tabular-nums; margin: 6px 0; }
.axis span { width: 2em; }
.axis input[type=range] { min-width: 0; flex: 1; accent-color: var(--avm-accent); }
.camera { margin-top: 12px; padding-top: 10px; border-top: 1px solid var(--avm-line); }
.camera-top, .camera-foot { display: flex; align-items: center; justify-content: space-between; gap: 10px; }
.camera-top { flex-wrap: wrap; }
.camera-top label { display: inline-flex; align-items: center; gap: 5px; cursor: pointer; }
.camera-top input { accent-color: var(--avm-accent); }
.camera .axis span { width: 7em; }
.camera .axis { margin: 9px 0; }
.camera-foot { margin-top: 12px; }
.adjust { background: transparent; color: var(--avm-accent); border: 1px solid var(--avm-line); border-radius: 5px; padding: 5px 10px; font: inherit; cursor: pointer; white-space: nowrap; }
.adjust:hover { background: var(--re4-soft); }
@media (max-width: 820px) { .editor { grid-template-columns: 1fr; } }
</style>
