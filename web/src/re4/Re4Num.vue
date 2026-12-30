<script setup lang="ts">
import { computed, onBeforeUnmount, onDeactivated, ref, shallowRef, watch } from 'vue';

// RE4 页面统一的数值框：在框上按住左右拖动调值，单击进入输入。没有上下步进按钮。
// 显示最多 3 位小数、去掉末尾的 0（0.58999997 → 0.59）；输入时回车或离开提交，
// 填不成数字就退回当前值；min / max 是硬范围，超出的按边界提交。
// allowEmpty：清空表示"不设"，提交 undefined（例如模型高度）。
// 拖动：每移动 1 像素改 step（省略时按范围估），Shift 慢 10 倍、Ctrl 快 10 倍，Esc 取消。
// 拖动中发 preview；松手发 change。发过 preview 的一定以 change 收尾，取消时 change 的是按下时的值。
const props = defineProps<{
  value?: number | null; min?: number; max?: number; step?: number; placeholder?: string;
  disabled?: boolean; ariaLabel?: string; allowEmpty?: boolean;
}>();
const emit = defineEmits<{ change: [value: number | undefined]; preview: [value: number] }>();

const fmt = (v?: number | null) => typeof v === 'number' && Number.isFinite(v) ? String(Number(v.toFixed(3))) : '';
const input = ref<HTMLInputElement>();
// 拖动中的值。松手后保留到新值传回来，避免先闪回旧值
const held = shallowRef<number>();
const dragging = shallowRef(false);
const shown = computed(() => fmt(held.value ?? props.value));

const clamp = (n: number) => {
  if (props.min !== undefined) n = Math.max(props.min, n);
  if (props.max !== undefined) n = Math.min(props.max, n);
  return Math.round(n * 1000) / 1000;
};
function commit(e: Event) {
  const el = e.target as HTMLInputElement;
  const raw = el.value.trim().replace('，', '.').replace('。', '.');
  if (raw === '') {
    if (props.allowEmpty) { if (props.value !== undefined && props.value !== null) emit('change', undefined); }
    else el.value = shown.value;
    return;
  }
  let n = Number(raw);
  if (!Number.isFinite(n)) { el.value = shown.value; return; }
  n = clamp(n);
  el.value = fmt(n);
  if (n !== props.value) emit('change', n);
}

function autoStep(v: number) {
  const range = props.min !== undefined && props.max !== undefined ? props.max - props.min : Infinity;
  const raw = range < 1000 ? range / 300 : Math.max(Math.abs(v), 10) / 50;
  const p = 10 ** Math.floor(Math.log10(raw)), m = raw / p;
  return (m >= 5 ? 5 : m >= 2 ? 2 : 1) * p;
}
let drag: { id: number; x: number; from: number; start: number; at: number; step: number; sent: boolean } | undefined;
let settle: ReturnType<typeof setTimeout> | undefined;
function listen(on: boolean) {
  const f = on ? window.addEventListener : window.removeEventListener;
  f.call(window, 'blur', cancel);
  f.call(window, 'keydown', key as EventListener, true);
}
function down(e: PointerEvent) {
  const el = input.value;
  if (!el || drag || e.button !== 0 || !e.isPrimary || props.disabled || document.activeElement === el) return;
  e.preventDefault();
  if (document.activeElement instanceof HTMLElement) document.activeElement.blur();
  el.setPointerCapture(e.pointerId);
  const start = clamp(typeof props.value === 'number' ? props.value : 0);
  drag = { id: e.pointerId, x: e.clientX, from: e.clientX, start, at: start, step: props.step ?? autoStep(start), sent: false };
  listen(true);
}
function move(e: PointerEvent) {
  if (!drag || drag.id !== e.pointerId) return;
  if (!dragging.value) {
    if (Math.abs(e.clientX - drag.from) < 3) return;
    dragging.value = true;
  }
  let at = drag.at + (e.clientX - drag.x) * drag.step * (e.shiftKey ? 0.1 : e.ctrlKey ? 10 : 1);
  drag.x = e.clientX;
  if (props.min !== undefined) at = Math.max(props.min, at);
  if (props.max !== undefined) at = Math.min(props.max, at);
  drag.at = at;
  const n = clamp(at);
  if (n === (held.value ?? drag.start)) return;
  held.value = n;
  drag.sent = true;
  emit('preview', n);
}
function up(e: PointerEvent) {
  if (!drag || drag.id !== e.pointerId) return;
  move(e);
  if (dragging.value) return finish(held.value ?? drag.start);
  drag = undefined;
  listen(false);
  input.value?.focus();
  input.value?.select();
}
function finish(n: number) {
  const d = drag;
  if (!d) return;
  drag = undefined;
  dragging.value = false;
  listen(false);
  if (!d.sent) { held.value = undefined; return; }
  held.value = n;
  clearTimeout(settle);
  settle = setTimeout(() => { if (!drag) held.value = undefined; }, 1500);
  emit('change', n);
}
function cancel() { if (drag) finish(drag.start); }
function key(e: KeyboardEvent) {
  if (e.key !== 'Escape') return;
  e.preventDefault();
  e.stopPropagation();
  cancel();
}
watch(() => props.value, () => { if (!drag) held.value = undefined; });
watch(() => props.disabled, off => { if (off) cancel(); else if (!drag) held.value = undefined; });
onDeactivated(cancel);
onBeforeUnmount(() => { cancel(); clearTimeout(settle); });
</script>

<template>
  <input ref="input" class="re4-num" :class="{ dragging }" type="text" inputmode="decimal" autocomplete="off" spellcheck="false" :value="shown"
    :placeholder="placeholder" :disabled="disabled" :aria-label="ariaLabel" @change="commit" @keydown.enter="($event.target as HTMLInputElement).blur()"
    @pointerdown="down" @pointermove="move" @pointerup="up" @pointercancel="cancel" @lostpointercapture="cancel">
</template>

<style>
.re4-num { width: 4.5em; border: 1px solid var(--avm-line); border-radius: 4px; background: transparent; color: inherit; padding: 1px 5px;
  font: inherit; font-size: 12.5px; font-variant-numeric: tabular-nums; text-align: right; }
.re4-num:not(:focus):not(:disabled) { cursor: ew-resize; touch-action: none; }
.re4-num:not(:focus):not(:disabled):hover, .re4-num.dragging { border-color: var(--avm-accent); background: var(--re4-soft); }
.re4-num:focus { outline: none; border-color: var(--avm-accent); }
.re4-num:disabled { opacity: .6; }
.re4-num::placeholder { color: var(--avm-muted); text-align: left; }
</style>
