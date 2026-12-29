<script setup lang="ts">
import { computed, onDeactivated, ref, shallowRef, watch } from 'vue';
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
type Axis = keyof Re4ScaleVector;
const axes: Axis[] = ['x', 'y', 'z'];
const draft = shallowRef<Re4ScaleVector>();
const modified = computed(() => Object.keys(props.scale.values));
const available = computed(() => new Set(props.scale.names));
const present = computed(() => available.value.has(name.value));
const saved = computed(() => props.scale.values[name.value] ?? unit);
const shown = computed(() => draft.value ?? saved.value);
const paired = computed(() => present.value && /^[LR]_/.test(name.value)
  && available.value.has((name.value.startsWith('L_') ? 'R_' : 'L_') + name.value.slice(2)));
const rows = computed(() => {
  const names = [...available.value, ...modified.value.filter(n => !available.value.has(n))];
  const q = search.value.trim().toLowerCase();
  return names.map((n, i) => ({ n, depth: props.scale.depths?.[i] ?? 0 }))
    .filter(r => r.n !== 'root' && r.n.toLowerCase().includes(q));
});
function select(n: string) {
  name.value = n;
  confirming.value = mirror.value = false;
  draft.value = undefined;
  const v = saved.value;
  linked.value = v.x === v.y && v.y === v.z;
}
watch(() => props.scale.open, open => { if (open) select('root'); }, { immediate: true });
function view(open: boolean) {
  return props.perform({ kind: 'scale-view', character: props.character, open });
}
onDeactivated(() => { if (props.scale.open) void view(false); });

// 拖动时最多一个写入在途。松手先排空预览，再提交最终倍率，避免迟到的预览盖住结果。
function action(value: Re4ScaleVector) {
  return { kind: 'scale-set' as const, character: props.character, bone: name.value, value, mirror: paired.value && mirror.value };
}
function cameraAction(camera: Re4CameraEdit) {
  return { kind: 'scale-set' as const, character: props.character, camera };
}
type Edit = ReturnType<typeof action> | ReturnType<typeof cameraAction>;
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
  return linked.value ? { x: v, y: v, z: v } : { ...shown.value, [axis]: v };
}
function preview(axis: Axis, e: Event) {
  draft.value = vector(axis, (e.target as HTMLInputElement).valueAsNumber);
  queue(action(draft.value));
}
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
  void props.perform({ kind: 'scale-set', character: props.character, resetAll: true });
}
</script>

<template>
  <section class="re4-panel re4-panel-body scale" :class="{ 're4-nf-lock': disabled }" :inert="disabled">
    <button class="heading" :aria-expanded="!!scale.open" :disabled="locked" @click="view(!scale.open)">
      <span>{{ scale.open ? '▾' : '▸' }} {{ t('scaleTitle') }}</span>
      <span class="re4-muted re4-small">{{ t('scaleCount', modified.length) }}</span>
    </button>
    <template v-if="scale.open">
      <div v-if="scale.error" role="alert" class="re4-bad-text">{{ scale.error }}</div>
      <div class="editor">
        <div class="picker">
          <input v-model="search" type="search" :aria-label="t('scaleFind')" :placeholder="t('scaleFind')" spellcheck="false">
          <button :disabled="locked" :aria-pressed="name === 'root'" @click="select('root')">{{ t('scaleRoot') }} · root {{ scale.values.root ? '●' : '' }}</button>
          <div class="bones">
            <button :disabled="locked" v-for="r in rows" :key="r.n" :style="{ paddingLeft: (6 + Math.min(7, r.depth) * 7) + 'px' }"
              :aria-pressed="name === r.n" :title="r.n" @click="select(r.n)">{{ r.n }} {{ scale.values[r.n] ? '●' : '' }}</button>
            <span v-if="!rows.length" class="re4-small re4-muted">{{ t('scaleEmpty') }}</span>
          </div>
        </div>
        <div>
          <strong>{{ name === 'root' ? t('scaleRoot') : name }}</strong>
          <div v-if="present" class="options">
            <label><input v-model="linked" type="checkbox" :disabled="locked" @change="linkAxes">{{ t('scaleLink') }}</label>
            <label v-if="paired"><input v-model="mirror" :disabled="locked" type="checkbox">{{ t('scaleMirror') }}</label>
          </div>
          <p v-else class="re4-muted">{{ t('notOnModel') }}</p>
          <template v-if="present">
            <div v-for="axis in (linked ? axes.slice(0, 1) : axes)" :key="axis" class="axis">
              <span>{{ linked ? 'XYZ' : axis.toUpperCase() }}</span>
              <input type="range" :aria-label="name + ' ' + axis" :min="scale.min" :max="scale.max" step="0.01"
                :value="shown[axis]" :disabled="locked" @input="preview(axis, $event)" @change="save(shown)">
              <Re4Num :aria-label="name + ' ' + axis.toUpperCase()" :value="shown[axis]" :min="scale.min" :max="scale.max"
                :disabled="locked" @change="v => v !== undefined && save(vector(axis, v))" />
            </div>
          </template>
          <p class="re4-small re4-muted">{{ t('scaleHint') }}</p>
        </div>
      </div>
      <div class="re4-seg">
        <template v-if="confirming">
          <span>{{ t('scaleConfirm') }}</span>
          <button :disabled="locked" @click="resetAll">{{ t('yes') }}</button>
          <button @click="confirming = false">{{ t('cancel') }}</button>
        </template>
        <template v-else>
          <button :disabled="locked" @click="view(true)">{{ t('scaleReload') }}</button>
          <button :disabled="locked || (!scale.values[name] && !(paired && mirror))" @click="save(unit)">{{ t('scaleReset') }}</button>
          <button :disabled="locked || !modified.length" @click="confirming = true">{{ t('scaleClear') }}</button>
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
