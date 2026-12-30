<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, shallowRef, watch } from 'vue';
import type { Re4DissolvePreset } from './types';
import { thumbField, thumbPixels, type ThumbField } from './dissolveThumb';

// 溶解预设卡片上的样例图:平时停在半途,active(指着或聚焦卡片)时播放
const props = defineProps<{ preset: Re4DissolvePreset; active: boolean }>();
const WIDTH = 220, HEIGHT = 100, STILL = 0.5, SECONDS = 1.6, PAUSE = 0.4;
const canvas = shallowRef<HTMLCanvasElement>();
// 快照每次刷新都是新对象,内容没变就不重画
const key = computed(() => { const { shape, scan, edge, fx } = props.preset; return JSON.stringify([shape, scan, edge, fx]); });
let field: ThumbField | undefined, frame = 0;
function draw(progress: number) {
  const context = canvas.value?.getContext('2d');
  if (!context) return;
  field ??= thumbField(props.preset, WIDTH, HEIGHT);
  const image = context.createImageData(WIDTH, HEIGHT);
  image.data.set(thumbPixels(props.preset, field, progress));
  context.putImageData(image, 0, 0);
}
function start() {
  cancelAnimationFrame(frame);
  if (!props.active || matchMedia('(prefers-reduced-motion: reduce)').matches) { draw(STILL); return; }
  const begin = performance.now();
  const step = (now: number) => {
    draw(Math.min(1, Math.max(0, (now - begin) / 1000 % (SECONDS + PAUSE)) / SECONDS));
    frame = requestAnimationFrame(step);
  };
  frame = requestAnimationFrame(step);
}
onMounted(start);
watch(() => props.active, start);
watch(key, () => { field = undefined; if (!props.active) draw(STILL); });
onBeforeUnmount(() => cancelAnimationFrame(frame));
</script>

<template><canvas ref="canvas" class="thumb" :width="WIDTH" :height="HEIGHT" aria-hidden="true" /></template>

<style scoped>
.thumb { display: block; width: 100%; aspect-ratio: 11 / 5; border-radius: 4px; margin-bottom: 3px; background: #07090d; }
</style>
