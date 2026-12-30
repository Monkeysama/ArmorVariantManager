import type { Re4DissolvePreset } from './types';

// 溶解预设的样例图:形状、方向、颜色都按预设的参数现画,公式同 DissolveFX 模板的 fxField 与发光部分。
// 颜色和取色器一致,不做伽马换算。格子大小只取相对大小,太小的格子在卡片上看不清。
const frac = (v: number) => v - Math.floor(v);
const sat = (v: number) => Math.min(1, Math.max(0, v));
const mix = (a: number, b: number, t: number) => a + (b - a) * t;
const smooth = (a: number, b: number, v: number) => { const t = sat((v - a) / (b - a)); return t * t * (3 - 2 * t); };
const rand = (i: number, j: number, k = 0) => frac(Math.sin(i * 127.1 + j * 311.7 + k * 74.7) * 43758.5453);
const timing = (i: number, j: number, k = 0) => 0.05 + 0.9 * rand(i, j, k);

type Cell = [time: number, distance: number];   // 格子的先后,到格子边线的距离(格子边长为 1;没有边线的图案为 1)
type Pattern = (x: number, y: number) => Cell;

const box = (u: number, v: number) => Math.min(frac(u), 1 - frac(u), frac(v), 1 - frac(v));
const square: Pattern = (x, y) => [timing(Math.floor(x), Math.floor(y)), box(x, y)];
function staggered(x: number, y: number) {
  const row = Math.floor(y), shifted = x + (row & 1) * 0.5, col = Math.floor(shifted);
  return { row, col, dx: shifted - col - 0.5, dy: y - row - 0.5 };
}
const circle: Pattern = (x, y) => {
  const c = staggered(x, y), d = Math.hypot(c.dx, c.dy) - 0.41;
  return [d < 0 ? timing(c.row, c.col) : 0.48, Math.abs(d)];
};
const star: Pattern = (x, y) => {
  const c = staggered(x, y), r = Math.hypot(c.dx, c.dy), wedge = 2 * Math.PI / 5;
  const angle = Math.abs(frac((Math.atan2(c.dx, -c.dy) + wedge / 2) / wedge) * wedge - wedge / 2);
  const px = r * Math.cos(angle) - 0.47, py = r * Math.sin(angle);
  const ax = 0.22 * Math.cos(wedge / 2) - 0.47, ay = 0.22 * Math.sin(wedge / 2);
  const t = sat((px * ax + py * ay) / (ax * ax + ay * ay));
  return [px * ay < py * ax ? timing(c.row, c.col) : 0.4, Math.hypot(px - t * ax, py - t * ay)];
};
const triangle: Pattern = (x, y) => {
  const u = x - y / 2, diag = frac(u) + frac(y);
  const side = Math.min(frac(u), 1 - frac(u), Math.abs(diag - 1)) / Math.sqrt(1.25);
  return [timing(Math.floor(u), Math.floor(y), diag > 1 ? 1 : 0), Math.min(side, frac(y), 1 - frac(y))];
};
const hex: Pattern = (x, y) => {
  const h = Math.sqrt(3);
  const ax = Math.round(x), ay = Math.round(y / h) * h, bx = Math.floor(x) + 0.5, by = (Math.floor(y / h) + 0.5) * h;
  const near = (x - ax) ** 2 + (y - ay) ** 2 < (x - bx) ** 2 + (y - by) ** 2;
  const cx = near ? ax : bx, cy = near ? ay : by, dx = Math.abs(x - cx), dy = Math.abs(y - cy);
  return [timing(cx * 2, Math.round(cy / h * 2)), 0.5 - Math.max(dx, dx / 2 + dy * h / 2)];
};
const rect: Pattern = (x, y) => {
  const i = Math.floor(x), j = Math.floor(y), kind = rand(i, j, 5);
  const u = kind < 0.2 || kind > 0.85 ? 2 : 1, v = kind < 0.4 ? 2 : 1;
  const sx = frac(x) * u, sy = frac(y) * v;
  return [timing(i, j, 1 + Math.floor(sx) + 2 * Math.floor(sy)), Math.min(Math.min(frac(sx), 1 - frac(sx)) / u, Math.min(frac(sy), 1 - frac(sy)) / v)];
};
const shards: Pattern = (x, y) => {
  let nearest = 9, second = 9, time = 0;
  for (let j = Math.floor(y) - 1; j <= Math.floor(y) + 1; j++) for (let i = Math.floor(x) - 1; i <= Math.floor(x) + 1; i++) {
    const d = Math.hypot(x - i - 0.08 - 0.84 * rand(i, j, 2), y - j - 0.08 - 0.84 * rand(i, j, 3));
    if (d < nearest) { second = nearest; nearest = d; time = timing(i, j); } else if (d < second) second = d;
  }
  return [time, (second - nearest) / 2];
};
const dots: Pattern = (x, y) => {
  const u = x + y, v = x - y;
  return [0.98 - 0.96 * Math.hypot(u - Math.round(u), v - Math.round(v)) * Math.SQRT2, 1];
};
function noise(x: number, y: number, seed: number) {
  const i = Math.floor(x), j = Math.floor(y), a = smooth(0, 1, x - i), b = smooth(0, 1, y - j);
  return mix(mix(rand(i, j, seed), rand(i + 1, j, seed), a), mix(rand(i, j + 1, seed), rand(i + 1, j + 1, seed), a), b);
}
const cloud: Pattern = (x, y) => [smooth(0.15, 0.85, (noise(x, y, 7) + 0.35 * noise(x * 2, y * 2, 8) + 0.08 * noise(x * 4, y * 4, 9)) / 1.43), 1];
// 模组原样:图案由模组决定,画成细碎的颗粒
const grain: Pattern = (x, y) => [smooth(0.15, 0.85, (noise(x * 2, y * 2, 7) + noise(x * 5, y * 5, 8)) / 2), 1];

const PATTERNS: Record<string, Pattern> = {
  square, circle, star, triangle, hex, rect, shards, dots, cloud, original: grain,
  diamond: (x, y) => square((x + y) * Math.SQRT1_2 * 1.2, (x - y) * Math.SQRT1_2 * 1.2),
};
const MIXED = [hex, star, triangle, shards];   // 随机:并排几种

export interface ThumbField { width: number; height: number; along: Float32Array; time: Float32Array; outline: Float32Array }
const edgeOf = (p: Re4DissolvePreset, key: string) => p.edge.find(e => e.key === key);
const numberOf = (p: Re4DissolvePreset, key: string, fallback: number) => {
  const v = edgeOf(p, key)?.value;
  return typeof v === 'number' ? v : fallback;
};

/** 每个像素的行进位置(0 先溶解,1 最后)与图案;只和形状、方向、格子大小有关 */
export function thumbField(p: Re4DissolvePreset, width: number, height: number): ThumbField {
  const size = width * height, f: ThumbField = { width, height, along: new Float32Array(size), time: new Float32Array(size), outline: new Float32Array(size) };
  const cell = numberOf(p, 'cell_size', 0.15), unit = height / 3.6 * Math.min(1.5, Math.max(0.7, Math.sqrt(cell / 0.15)));
  const s = p.scan, mode = s?.mode ?? 'original';
  let dx = 0, dy = 1;
  if (s && mode === 'uv') { dx = s.u1 - s.u0; dy = s.v0 - s.v1; const l = Math.hypot(dx, dy) || 1; dx /= l; dy /= l; }
  else if (s && !['original', 'map'].includes(mode)) {
    const yaw = s.yaw * Math.PI / 180, pitch = s.pitch * Math.PI / 180;
    dx = Math.cos(pitch) * Math.sin(yaw); dy = Math.sin(pitch);
  }
  const half = Math.abs(dx) * width / 2 + Math.abs(dy) * height / 2 || 1, side = Math.abs(dy) * width / 2 + Math.abs(dx) * height / 2 || 1;
  const strength = Math.hypot(dx, dy);   // 朝向画面的方向在图上没有先后
  for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) {
    const i = y * width + x, px = x + 0.5 - width / 2, py = height / 2 - y - 0.5;
    const h = px * dx + py * dy;
    let along = 0.5 + h / half / 2 * Math.min(1, strength * 1.5);
    if (mode === 'sphere') along = Math.hypot(px, py) / Math.hypot(width / 2, height / 2);
    else if (mode === 'cylinder') along = Math.abs(px * dy - py * dx) / side;
    else if (mode === 'symmetric') along = Math.abs(h) / half;
    if (s?.inward && ['sphere', 'cylinder', 'symmetric'].includes(mode)) along = 1 - along;
    const pattern = p.shape === 'random' ? MIXED[Math.min(3, Math.floor(x / width * 4))] : PATTERNS[p.shape] ?? grain;
    const [time, distance] = pattern(x / unit + 20, y / unit + 20);
    f.along[i] = sat(along); f.time[i] = time;
    f.outline[i] = sat(1.6 - distance * unit / (height / 60));   // 边线固定粗细
  }
  return f;
}

const CLOTH = [0.36, 0.39, 0.45];
/** 画出进度 progress(0~1)时的样子,溶解掉的地方透明 */
export function thumbPixels(p: Re4DissolvePreset, f: ThumbField, progress: number): Uint8ClampedArray {
  const out = new Uint8ClampedArray(f.along.length * 4);
  const color = edgeOf(p, 'color'), own = color?.on && Array.isArray(color.value) ? color.value : [0.8, 0.85, 0.9];
  const fx = p.fx?.on ? p.fx : undefined, second = fx ? fx.color2 : own;
  const continuous = ['dots', 'cloud', 'original'].includes(p.shape);
  const weight = numberOf(p, 'noise_weight', 0.6), light = numberOf(p, 'intensity', 4), border = numberOf(p, 'border', 0);
  const edge = Math.max(numberOf(p, 'width', 0.25), 0.05), ahead = Math.max(fx?.ahead ?? 0, 1e-4), behind = Math.max(fx?.behind ?? 0, 1e-4);
  const from = -Math.max(ahead, edge) - 1e-3, front = fx ? mix(from, 1 + behind + 1e-3, progress) : progress * (1 + 2e-3) - 1e-3;
  const add = [0, 0, 0];
  for (let i = 0; i < f.along.length; i++) {
    const n = f.time[i], outline = f.outline[i], dd = (f.along[i] + weight * (1 - n)) / (1 + weight) - front;
    const id = frac(n * 57.31 + 0.13), warn = dd > 0 ? sat(1 - dd / ahead) : 0, rim = dd > 0 ? sat(1 - dd / edge) : 0;
    let alpha = dd > 0 ? 1 : 0, dark = 0;
    if (fx) {
      const back = dd > 0 ? 0 : sat(1 + dd / behind), warn2 = warn * warn, back2 = back * back;
      const line = smooth(0, 0.7, rim), mid = smooth(0, 0.6, rim), hot = smooth(0.7, 1, rim) ** 2 * fx.white;
      const cells = !continuous && warn2 > 1e-4 && id <= warn2 * fx.ahead_cells ? 0.7 * warn : 0;
      const early = Math.max(cells, continuous ? 0 : outline * warn2 * 0.85) * fx.ahead_light * 0.42 * (1 - line);
      const grid = continuous ? 0 : mix(1, outline, fx.behind_grid);
      const left = back > 1e-5 && fx.behind > 2e-4 && id <= back * 1.3 ? grid : 0;
      const tail = left * (0.35 + 0.65 * back) * fx.behind_light * mix(0.33, 0.9, back2);
      alpha = Math.max(alpha, left);
      dark = sat(fx.ahead_dark) * smooth(0, 0.8, warn);
      for (let c = 0; c < 3; c++) {
        add[c] = (mix(second[c], own[c], mid) * mix(0.5, 1, mid) + hot) * line + mix(second[c], own[c], warn2) * early + mix(second[c], own[c], back2) * tail;
      }
    } else {
      const glow = rim * mix(1, outline, border);
      for (let c = 0; c < 3; c++) add[c] = own[c] * glow;
    }
    if (!alpha) continue;
    // 格线让没溶解的部分也看得出形状
    const cloth = dd > 0 ? (1 - dark) * (1 - 0.28 * outline) * (0.92 + 0.16 * n) : 0;
    for (let c = 0; c < 3; c++) out[i * 4 + c] = 255 * (1 - Math.exp(-(CLOTH[c] * cloth * 1.3 + add[c] * light)));
    out[i * 4 + 3] = 255 * alpha;
  }
  return out;
}
