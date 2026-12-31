// RE4 浏览器夹具（fixture.html?re4）。只在开发服务中使用，不进生产构建。
// 用一份内存里的 v3 配置模拟 Games/RE4/Reff.lua：每次快照都从这份数据重新生成，结算规则同 ModelV3。
//   &re4-v2    先给一份旧配置（configVersion = 2），点「迁移旧配置」后变成 v3
//   &re4-empty 没有角色
//   &re4-parts 多选的「隐藏单件」和折叠在「整套配色」下的分件配色
//   &re4-null  空表按 REFramework 的习惯序列化成 null
import type { HitField, Re4CameraSettings, Re4Action, Re4ConditionDef, Re4DissolveEdge, Re4DissolvePreset, Re4Hotkey, Re4Palette, Re4PaletteMaterial, Re4PaletteOverride, Re4PaletteProfile, Re4PaletteValue, Re4Result, Re4Snapshot, Re4State, Re4StateKind } from '../src/re4/types';

type Win = Window & { reffNativeCall?: (method: string, params: Record<string, unknown>) => Promise<unknown>; re4Calls?: unknown[] };
type Values = Record<string, boolean>;
interface Cond { type: string; op?: string; value: number | string | boolean }
interface State {
  name: string; enabled: boolean; exclusive: boolean; logic: 'AND' | 'OR'; hold: number; fade_in: number; fade_out: number;
  hp?: { upper: number; lower: number; invert: boolean }; base?: string; targets: { group: string; option: string }[]; conditions: Cond[];
  palette?: string;
  dissolve?: string;
}
interface Group { name: string; options: Record<string, Values>; order: string[]; active: string; multi?: boolean; actives?: string[]; under?: string }
interface Config {
  base: { presets: Record<string, Values>; order: string[]; active: string };
  groups: Group[]; auto: boolean; states: State[]; notes: Record<string, string>; armorMirror: boolean; source?: string;
}
interface Preset { id: string; name: string; source: 'user' | 'mod'; match: 'full' | 'partial' | 'none'; config?: Config }

const catalog: Record<string, string[]> = {
  body: ['Skin', 'Jacket', 'Jacket_Torn', 'Shirt'], head: ['Face', 'Blood_Light', 'Blood_Heavy'], hair: ['Hair', 'Clip'],
};
const labels: Record<string, string> = { body: '身体', head: '头部', hair: '头发' };
const allKeys = Object.entries(catalog).flatMap(([slot, mats]) => mats.map(m => `${slot}/${m}`));

// 调色盘夹具:身体和头部的材质按一份简化的 lilToon 映射识别,头发走通用兜底
const paletteProfile: Re4PaletteProfile = {
  id: 'fx_toon', label: { zh: 'lilToon（夹具）', en: 'lilToon (fixture)' }, addon: false,
  sections: [{ id: 'color', label: { zh: '颜色层' } }, { id: 'light', label: { zh: '明暗' } }, { id: 'system', label: { zh: '系统' } }],
  enums: { blend: [{ value: 0, label: { zh: '正常' } }, { value: 1, label: { zh: '相加' } }, { value: 2, label: { zh: '滤色' } }, { value: 3, label: { zh: '相乘' } }] },
  groups: [
    { id: 'main', tier: 'basic', section: 'color', label: { zh: '主色' }, params: [{ param: 'BaseColor', kind: 'color', channels: 'rgb', label: { zh: '主色' }, note: { zh: '原生的基础色乘数' } }] },
    { id: 'main2nd', tier: 'basic', section: 'color', label: { zh: '第二层' }, params: [{ param: 'LIL_Main2ndColor', kind: 'color', channels: 'rgb', label: { zh: '颜色' } },
      { param: 'LIL_Main2ndColor', component: 'w', kind: 'float', min: 0, max: 1, label: { zh: '强度' }, note: { zh: '0 = 关闭这一层' } }] },
    { id: 'shadow', tier: 'basic', section: 'light', label: { zh: '阴影' }, note: { zh: '卡通阴影' }, params: [
      { param: 'LIL_ShadowColor', kind: 'color', channels: 'rgb', label: { zh: '一影颜色', en: '1st shadow colour' } },
      { param: 'LIL_ShadowParam', component: 'x', kind: 'float', min: 0, max: 1, label: { zh: '一影边界', en: '1st border' }, note: { zh: '越大阴影越多' } },
      { param: 'LIL_ShadowParam', component: 'y', kind: 'float', min: 0, max: 1, label: { zh: '一影模糊', en: '1st blur' } },
      { param: 'LIL_ShadowParam2', component: 'z', kind: 'float', min: 0, max: 1, tier: 'more', label: { zh: '阴影混入主色', en: 'Shadow main strength' } }] },
    { id: 'rim', tier: 'more', section: 'system', label: { zh: '边缘光' }, params: [
      { param: 'LIL_RimColor', kind: 'color', channels: 'rgb', label: { zh: '颜色' } },
      { param: 'LIL_RimParam2', component: 'x', kind: 'enum', enum: 'blend', label: { zh: '混合模式' } },
      { param: 'LIL_Switch', component: 'x', kind: 'bool', label: { zh: '总开关' } },
      { param: 'LIL_MatCapST', kind: 'vec', labels: { zh: ['缩放 U', '缩放 V', '偏移 U', '偏移 V'] }, label: { zh: 'UV 缩放 / 偏移' } }] },
    { id: 'shadow_other', tier: 'other', section: 'light', label: { zh: '阴影' }, params: [
      { param: 'LIL_ShadowParam2', component: 'x', kind: 'float', min: 0, max: 1, tier: 'other', label: { zh: '阴影接收（LIL_ShadowParam2）' } },
      { param: 'LIL_ShadowParam2', component: 'y', kind: 'float', min: 0, max: 1, tier: 'other', label: { zh: 'SSS_Channel' } }] },
  ],
};
const paletteBase = (slot: string): Record<string, Re4PaletteValue> => slot === 'hair'
  ? { BaseColor: [0.4, 0.3, 0.2, 1], SpecularColor: [1, 1, 1, 1] }
  : { BaseColor: [1, 1, 1, 1], LIL_ShadowColor: [0.7, 0.6, 0.65, 1], LIL_ShadowParam: [0.5, 0.05, 0.4, 0.05], LIL_ShadowParam2: [1, 0, 0.5, 1],
      LIL_RimColor: [1, 1, 1, 0.5], LIL_RimParam2: [0, 0.5, 1, 1], LIL_Switch: [1, 0, 0.5, 0], LIL_MatCapST: [1, 1, 0, 0], LIL_Main2ndColor: [1, 0.8, 0.9, 0] };
const full = (off: string[] = []): Values => Object.fromEntries(allKeys.map(k => [k, !off.includes(k)]));
const clone = <T>(v: T): T => structuredClone(v);

const live: Record<string, number | boolean | string> = {
  hp_ratio: 76, hp_vital: 0, hp_decreased: false, is_battle: true, is_wheel: false, is_crouch: false, has_armor_mesh: false,
  is_grappled: false, is_paused: false, last_hit_part: 1, stage_id: 47410,
};
const defs: Re4ConditionDef[] = [
  { id: 'hp_ratio', kind: 'number', label: 'HP%', category: 'hp', ops: ['<=', '<', '>=', '>', '=='] },
  { id: 'hp_vital', kind: 'enum', label: '血量等级', category: 'hp', ops: ['==', '~='], options: [{ value: 0, label: '正常' }, { value: 2, label: '危险' }] },
  { id: 'hp_decreased', kind: 'bool', label: '血量减少', category: 'hp' },
  { id: 'is_battle', kind: 'bool', label: '战斗中', category: 'combat' },
  { id: 'is_wheel', kind: 'bool', label: '站定瞄准/举刀', category: 'combat' },
  { id: 'is_crouch', kind: 'bool', label: '蹲下', category: 'move' },
  { id: 'is_grappled', kind: 'bool', label: '被束缚', category: 'damage' },
  { id: 'is_paused', kind: 'bool', label: '游戏暂停', category: 'other' },
  { id: 'last_hit_part', kind: 'enum', label: '上次受击部位', category: 'damage', ops: ['==', '~='], options: [{ value: 0, label: '头 (Head)' }, { value: 1, label: '躯干 (Body)' }] },
  { id: 'has_armor_mesh', kind: 'bool', label: '有护甲', category: 'other' },
  { id: 'stage_id', kind: 'number', label: '所在区域 ID', category: 'other', ops: ['<=', '<', '>=', '>', '=='] },
];

function initial(): Config {
  return {
    base: { presets: { '原版': full(['body/Jacket_Torn', 'head/Blood_Light', 'head/Blood_Heavy']), '只穿衬衫': full(['body/Jacket', 'body/Jacket_Torn', 'head/Blood_Light', 'head/Blood_Heavy']) },
      order: ['原版', '只穿衬衫'], active: '原版' },
    groups: [
      { name: '面部', active: '', order: ['干净', '受伤', '血迹重'],
        options: { '干净': { 'head/Blood_Light': false, 'head/Blood_Heavy': false }, '受伤': { 'head/Blood_Light': true }, '血迹重': { 'head/Blood_Light': true, 'head/Blood_Heavy': true } } },
      { name: '外套', active: '穿着', order: ['穿着', '破损', '脱下'],
        options: { '穿着': { 'body/Jacket': true, 'body/Jacket_Torn': false }, '破损': { 'body/Jacket': false, 'body/Jacket_Torn': true }, '脱下': { 'body/Jacket': false, 'body/Jacket_Torn': false } } },
    ],
    auto: true,
    states: [
      { name: '濒死', enabled: true, exclusive: true, logic: 'AND', hold: 0, fade_in: .5, fade_out: 1.5, conditions: [{ type: 'hp_ratio', op: '<=', value: 25 }],
        targets: [{ group: '面部', option: '血迹重' }, { group: '外套', option: '破损' }] },
      { name: '刚挨打', enabled: true, exclusive: false, logic: 'AND', hold: 3, fade_in: .2, fade_out: 1, conditions: [{ type: 'hp_decreased', value: true }],
        targets: [{ group: '面部', option: '受伤' }] },
      { name: '交火', enabled: true, exclusive: false, logic: 'OR', hold: 2, fade_in: 0, fade_out: 0,
        conditions: [{ type: 'is_battle', value: true }, { type: 'is_wheel', value: true }], targets: [{ group: '外套', option: '穿着' }] },
      { name: '蹲下休息', enabled: true, exclusive: false, logic: 'AND', hold: 0, fade_in: .5, fade_out: .5, base: '只穿衬衫',
        conditions: [{ type: 'is_crouch', value: true }], targets: [] },
    ],
    notes: { 'body/Jacket': '皮夹克' }, armorMirror: true,
  };
}

function nullify(value: unknown): unknown {
  if (Array.isArray(value)) return value.length ? value.map(nullify) : null;
  if (value && typeof value === 'object') {
    const entries = Object.entries(value);
    return entries.length ? Object.fromEntries(entries.map(([k, v]) => [k, nullify(v)])) : null;
  }
  return value;
}

export function installRe4Fixture() {
  const params = new URLSearchParams(location.search);
  const re9 = params.has('re9');
  let config = initial();
  if (params.has('re4-parts')) {
    const colours = ['白色', '薄荷', '黑白', '黑金', '黑红', '黑粉', '灰色', '海军蓝', '深蓝'];
    const colour = (name: string, under?: string): Group => ({ name, under, active: under ? '跟随整套' : '白色', order: [...(under ? ['跟随整套'] : []), ...colours],
      options: { ...(under ? { '跟随整套': {} } : {}), ...Object.fromEntries(colours.map(n => [n, { 'body/Shirt': true }])) } });
    const hide = ['护目镜', '外套', '领带', '腰带', '针剂', '绷带', '长袜', '靴子', '耳朵', '尾巴'];
    config.groups.push(colour('整套配色'), ...['外套配色', '连衣裙与领带配色', '腰带、针剂与护目镜配色', '靴子、长袜与绷带配色'].map(n => colour(n, '整套配色')),
      { name: '隐藏单件', multi: true, actives: ['领带'], active: '', order: hide, options: Object.fromEntries(hide.map(n => [n, { 'hair/Clip': false }])) });
    config.states.push({ name: '掉耳朵', enabled: true, exclusive: false, logic: 'AND', hold: 0, fade_in: 0, fade_out: 0,
      conditions: [{ type: 'is_battle', value: true }], targets: [{ group: '隐藏单件', option: '耳朵' }] });
  }
  let version: 2 | 3 = params.has('re4-v2') ? 2 : 3;
  const scopes: Record<string, Partial<Record<'dissolve' | 'damage', string[]>>> = {};
  const rows: HitField[] = [
    {key:'Cloth_ON', group:'衣物破损', label:'受击破洞', kind:'bool', on:false, value:0},
    {key:'LIL_HitRate|x', group:'受击痕迹', label:'痕迹强度', kind:'float', min:0, max:1, on:false, value:0},
    {key:'LIL_HitRate|y', group:'受击痕迹', label:'洞边模式', kind:'enum', on:false, value:0,
      options:['关闭','自选颜色','溶解边','动态溶解边'].map((label,value)=>({value,label}))},
    {key:'LIL_HitColor|rgb', group:'痕迹外观', label:'痕迹颜色', kind:'color', on:false, value:[1,1,1]},
  ];
  const hitPresets = new Map<string, {size:number;strength:number;recovery:number;fields:HitField[]}>();
  let hitSelected: string | undefined;
  const settings = { weaponHideStorage: false, uiDissolveEnabled: true, uiDissolveTime: 1, blockGameMouse: true, heightEnabled: true, hitRecordEnabled: re9 ? undefined : true,
    hitDamage: re9 ? undefined : { size: 1, strength: 1, recovery: 1, status: { scaled: 0 } },
    newFeatures: !params.has('nf-off'), newFeaturesAuto: true, partsOpen: false, extrasInstalled: false };
  // 模型高度(夹具简化:不跟改名 / 删除走)。键:'base|预设' / 'g:组|选项'
  const heights: Record<string, number> = {};
  const scales: Record<string, Record<string, { x: number; y: number; z: number }>> = {};
  const cameras: Record<string, Re4CameraSettings> = {};
  const neutral = { follow: true, distance: 1, height: 0, shoulder: 0, fov: 0 };
  const offsets: typeof scales = {};
  let scaleOpen = '';
  const heightOverride = { enabled: false, cm: 0 };
  // 快捷键(Alt + 数字),规则同 Lua 的 OpsV3.set_hotkey(夹具简化:不跟改名 / 删除走)
  const hotkeys: Record<number, Re4Hotkey> = {};
  const hkStructure = (t: { kind: string; group?: string }) => t.kind === 'group' ? 'group:' + t.group : t.kind;
  const hkCycle = (t: { option?: string; scheme?: string }) => t.option === undefined && t.scheme === undefined;
  const hkSame = (a: Re4Hotkey, b: Re4Hotkey) => hkStructure(a) === hkStructure(b) && hkCycle(a) === hkCycle(b)
    && (a.kind === 'palette' ? a.scheme : a.option) === (b.kind === 'palette' ? b.scheme : b.option);
  let paletteOpen = false, paletteSel: string[] = [];
  // 调色方案(夹具简化:不跟整套造型 / 选项改名走)。'' = 初始(只读,在它上面改会自动新建方案);引用键同 heights
  type Ov = Record<string, Record<string, Re4PaletteOverride>>;
  const schemeOv: Record<string, Ov> = { '': {} };
  let schemeOrder: string[] = [], editing = '';   // editing = 选中的方案(选中就生效)
  const palRefs: Record<string, string> = {};
  const ovOf = (name?: string) => schemeOv[name ?? ''] ?? fail();
  function paletteSnapshot(): Re4Palette {
    const paletteOv = ovOf(editing);
    const materials: Re4PaletteMaterial[] = [], values: Re4Palette['values'] = {}, overrides: Re4Palette['overrides'] = {};
    for (const [slot, mats] of Object.entries(catalog)) for (const material of mats) {
      const key = `${slot}/${material}`, ov = paletteOv[key];
      materials.push({ key, slot, material, note: config.notes[key], main: slot === 'hair' ? undefined : 'fx_toon', addons: [],
        missing: [], generic: slot === 'hair' ? ['BaseColor', 'SpecularColor'] : undefined, overridden: ov ? Object.keys(ov).length : 0,
        replace: slot === 'hair' ? 'packed' : 'ok',
        // 默认贴图失效:边缘光整组(LIL_MaskMap 为黑)、第二层只有颜色(强度仍有效)
        ineffective: slot === 'hair' ? undefined : {
          LIL_RimColor: { comps: 'xyzw', why: [{ texture: 'LIL_MaskMap', null: 'systems/rendering/nullblack' }] },
          LIL_RimParam2: { comps: 'xyzw', why: [{ texture: 'LIL_MaskMap', null: 'systems/rendering/nullblack' }] },
          LIL_Switch: { comps: 'x', why: [{ texture: 'LIL_MaskMap', null: 'systems/rendering/nullblack' }] },
          LIL_MatCapST: { comps: 'xyzw', why: [{ texture: 'LIL_MatCapMap', null: 'systems/rendering/nullblack' }] },
          LIL_Main2ndColor: { comps: 'xyz', why: [{ texture: 'LIL_Main2nd', null: 'systems/rendering/nullblack' }] },
        } });
      overrides[key] = ov ?? false;
      if (!paletteSel.includes(key)) continue;
      const v: Record<string, Re4PaletteValue> = JSON.parse(JSON.stringify(paletteBase(slot)));
      for (const [param, o] of Object.entries(ov ?? {})) {
        if (typeof o === 'number') v[param] = o;
        else { const arr = v[param] as number[]; (['x', 'y', 'z', 'w'] as const).forEach((k, i) => { if (o[k] !== undefined) arr[i] = o[k]!; }); }
      }
      values[key] = v;
    }
    const templates = new Set(paletteSel.map(key => key.startsWith('body/') ? 'Body/RE4_lilToon.mmtr'
      : key.startsWith('head/') ? 'Head/RE4_lilToon.mmtr' : undefined));
    const mmtr = templates.size === 1 ? [...templates][0] : undefined;
    return { materials, profiles: { fx_toon: paletteProfile }, values, overrides, selected: [...paletteSel], mmtr, errors: [], scheme: editing };
  }
  let character = 'Leon';
  let backup: Config | undefined;
  let notice: Re4Snapshot['notice'];
  let locating: { slot: string; material: string } | undefined;
  let solo = false;
  let dismissed = false;
  let previewEnabled = false;
  // 溶解效果提供者:内置样式总在(同游戏里的 avm.builtin);?re4-effects 时再加一个示例的第三方提供者
  let effectMode = 'random';
  // 溶解预设库(全局,同 Lua DissolveStyles):每个预设 = 形状 + 光边覆盖
  const newEdge = (): Re4DissolveEdge[] => [
    { key: 'color', kind: 'color', on: false, value: [1, 0.38, 0.06] },
    { key: 'width', kind: 'float', on: false, value: 0.25, min: 0, max: 1 },
    { key: 'intensity', kind: 'float', on: false, value: 4, min: 0, max: 10 },
    { key: 'border', kind: 'float', on: false, value: 0, min: 0, max: 1 },
    { key: 'noise_weight', kind: 'float', on: false, value: 0.6, min: 0, max: 2 },
    { key: 'cell_size', kind: 'float', on: false, value: 0.667, min: 0.1, max: 10 },
    { key: 'flow', kind: 'float', on: false, value: 1, min: 0, max: 10 },
  ];
  const SHAPES = ['original', 'hex', 'square', 'diamond', 'triangle', 'circle', 'star', 'shards', 'dots', 'cloud', 'rect'];
  const SHAPE_LABELS: Record<string, string> = { original: '模组原样', hex: '六边形', square: '方块', diamond: '菱形', triangle: '三角形', circle: '圆形', star: '五角星', shards: '碎片', dots: '网点', cloud: '云斑', rect: '矩形' };
  const newMotion = () => ({ mode: 'bounce' as const, curve: 'smooth' as const, rise: 2, fall: 2, stagger: 0, low: 0, high: 100, pulse: 0, action: '', invert: false, hold: 0.4 });
  const lights: Record<string, string> = {};
  const newScan = () => ({ bone: 'Spine_2' as const, ox: 0, oy: 0, oz: 0, inward: false,
    show: 'cut' as const, glow: 'material' as const, band: 0, fill: 0, mode: 'original' as const, uv2: false, u0: 0, v0: 0, u1: 0, v1: 1, yaw: 0, pitch: 90, height: 0.9, length: 2 });
  let disList: Re4DissolvePreset[] = [{ name: '默认', shape: 'original', edge: newEdge() },
    { name: '蓝光六边形', shape: 'hex', edge: newEdge().map(e => e.key === 'color' ? { ...e, on: true, value: [0.2, 0.5, 1] } : e) }];
  const newLook = (on = false) => ({ on, uv2: true, curve: (on ? 'fast' : 'linear') as 'fast' | 'linear', color2: [0.05, 0.2, 1], white: 1.2, ahead: 0.14, ahead_light: 1,
    ahead_cells: 0.5, ahead_dark: 0.5, behind: 0.26, behind_light: 1.1, behind_grid: 1, behind_flicker: 0.5, rim: 0, groups: 0 });
  const KITS: Record<string, string> = { shards: '晶片', hex: '蜂窝', ember: '灰烬', bloom: '绯色', dots: '网点', burn: '烧蚀' };
  disList.push({ name: '晶片', shape: 'shards', fx: newLook(true), edge: newEdge() });
  let disSurprise = ''; const disRolls: Re4DissolvePreset[] = [];
  let disDefault = '默认', disRecolor = '', disRecolorTint = true;
  // 溶解预设引用:'base|预设' / 'g:组|选项' → 预设名
  const disRefs: Record<string, string> = { 'base|原版': '蓝光六边形' };
  if (params.has('re4-parts')) for (const g of config.groups) for (const o of g.order) disRefs[`g:${g.name}|${o}`] = g.multi ? '蓝光六边形' : '默认';
  const disPreset = (name: string) => disList.find(p => p.name === name) ?? fail('溶解预设不存在');
  let nextId = 4;
  const presets: Preset[] = [
    { id: 'p0001', name: '日常', source: 'user', match: 'full', config: initial() },
    { id: 'p0002', name: '备用（改材质后）', source: 'user', match: 'partial', config: initial() },
    { id: 'p0003', name: '作者推荐配色', source: 'mod', match: 'none', config: initial() },
  ];
  const autosaves: { name: string; time: number; config: Config }[] = [];
  const calls: unknown[] = [];
  const fail = (message = '操作无效或目标已不存在，请刷新后重试'): never => { throw new Error(message); };
  const wait = () => new Promise(resolve => window.setTimeout(resolve, 60));
  const groupOf = (name: string) => config.groups.find(g => g.name === name);

  function met(c: Cond) {
    const v = live[c.type];
    if (v === undefined) return false;
    if (typeof c.value === 'boolean') return v === c.value;
    const a = Number(v), b = Number(c.value);
    switch (c.op ?? '<=') { case '<=': return a <= b; case '<': return a < b; case '>=': return a >= b; case '>': return a > b; case '~=': return a !== b; default: return a === b; }
  }
  function resolve() {
    const claims: Record<string, { i: number; option: string }> = {};
    const status: { kind: Re4StateKind; by?: number }[] = [];
    const results: { base?: Re4Result; targets: (Re4Result | undefined)[]; palette?: Re4Result }[] = [];
    let stop = 0;
    config.states.forEach((st, k) => {
      const i = k + 1;
      const list = [...(st.base ? [{ key: 'base', option: st.base, valid: !!config.base.presets[st.base], isBase: true }] : []),
        ...st.targets.map(t => ({ key: 'g:' + t.group, option: t.option, valid: !!groupOf(t.group)?.options[t.option], isBase: false }))];
      const res: (Re4Result | undefined)[] = list.map(x => x.valid ? undefined : { kind: 'broken' });
      const hit = st.conditions.length > 0 && (st.logic === 'OR' ? st.conditions.some(met) : st.conditions.every(met));
      if (!st.enabled) status[k] = { kind: 'off' };
      else if (!config.auto) status[k] = { kind: 'paused' };
      else if (st.hp || !hit) status[k] = { kind: 'idle' };
      else if (stop) { list.forEach((_, j) => { res[j] ??= { kind: 'lose', by: stop }; }); status[k] = { kind: 'outranked', by: stop }; }
      else {
        let won = 0, valid = 0, by: number | undefined;
        list.forEach((x, j) => {
          if (res[j]) return;
          valid++;
          if (!claims[x.key]) { claims[x.key] = { i, option: x.option }; won++; res[j] = { kind: 'win' }; }
          else { res[j] = { kind: 'lose', by: claims[x.key].i }; by ??= claims[x.key].i; }
        });
        status[k] = { kind: valid === 0 ? 'idle' : won === 0 ? 'outranked' : won < valid ? 'partial' : 'active', by: won === 0 ? by : undefined };
        if (st.exclusive) stop = i;
      }
      const out: { base?: Re4Result; targets: (Re4Result | undefined)[]; palette?: Re4Result } = { targets: [] };
      list.forEach((x, j) => { if (x.isBase) out.base = res[j]; else out.targets.push(res[j]); });
      // 调色方案不独占:命中且没被独占状态挡住就生效(夹具不算血量状态)
      if (st.palette) out.palette = !schemeOv[st.palette] ? { kind: 'broken' }
        : stop && stop < i ? { kind: 'lose', by: stop } : st.enabled && config.auto && hit && !st.hp ? { kind: 'win' } : undefined;
      if (out.palette?.kind === 'win' && status[k].kind === 'idle') status[k] = { kind: 'active' };
      results[k] = out;
    });
    return { claims, status, results };
  }

  // 界面语言(同 Lua 的 Ops.follow_reff_language:REFF 的语言变了才跟)
  let language: 'zh' | 'en' = 'zh';
  // 英文显示名(Lua 是 base.names_en / groups[i].name_en / names_en / states[i].name_en;夹具从简按名字查,
  // 只设一部分,没设的照样显示中文名)。英文界面且有英文名时快照才带 label
  const EN: Record<string, string> = { '原版': 'Original', '面部': 'Face', '干净': 'Clean', '血迹重': 'Bloody', '濒死': 'Near death', '外套': 'Jacket', '破损': 'Torn', '晶片': 'Shards', '默认': 'Default', '蓝光六边形': 'Blue hexagon', '夹克': 'Jacket', '夜间': 'Night' };
  const lab = (name: string) => language === 'en' && EN[name] ? EN[name] : undefined;
  let reffLanguage = '';
  function snapshot(): Re4Snapshot {
    const base: Re4Snapshot = { game: re9 ? 'RE9' : 'RE4', version: '4.3.4', language, settings: { ...settings },
      supports: re9 ? { height: false, weaponHide: false, mouseGuard: false, mdfReplace: false } : undefined,
      characters: params.has('re4-empty') ? [] : [{ id: 'Leon', label: '里昂', configured: true, targets: ['玩家', '过场傀儡'] }, { id: 'Ada', label: '艾达', configured: false, targets: ['过场傀儡'] }],
      character: params.has('re4-empty') ? '' : character, notice,
      preview: re9 ? undefined : params.has('preview') ? { available: true, enabled: previewEnabled, status: 'preview_live' }
        : { available: false, enabled: previewEnabled, status: 'preview_native_missing' },
      effectProviders: [
        { id: 'avm.builtin', name: { 'zh-CN': '内置样式', 'en-US': 'Built-in' }, mode: 'preset', effects: ['preset'] },
        ...(params.has('re4-effects') ? [{ id: 'demo.fx', name: { 'zh-CN': '示例效果', 'en-US': 'Demo effects' }, mode: effectMode,
          effects: ['original', 'square', 'hex', 'custom_one'], labels: { custom_one: { 'zh-CN': '自定义效果', 'en-US': 'Custom effect' } } }] : []),
      ] };
    for (const preset of disList) preset.scan ??= newScan();
    base.settings.effects = { ...scopes[character] };
    if (!re9) {
      const keys = Object.entries(catalog).flatMap(([slot, names]) => names.map(name => slot + '/' + name));
      const selection = base.settings.effects.dissolve;
      const active = (selection?.length ? selection : keys).filter(k => keys.includes(k));
      base.settings.effects.light = lights[character] ?? '';
      base.settings.effects.shapes = { total: active.length, supported: active.filter(k => keys.indexOf(k) < 2).length,
        forward: active.includes(keys[1]) ? 1 : 0 };
    }
    if (settings.hitDamage) {
      const { size, strength, recovery } = settings.hitDamage;
      Object.assign(base.settings.effects, { fields:rows, presets:[...hitPresets.keys()], selected:hitSelected,
        dirty:!!hitSelected && JSON.stringify(hitPresets.get(hitSelected)) !== JSON.stringify({size,strength,recovery,fields:rows}) });
    }
    base.settings.dissolvePresets = { default: disDefault, recolor: disRecolor, recolorTint: disRecolorTint, surprise: disSurprise, surpriseBack: disRolls.length > 0, kits: Object.entries(KITS).map(([id, zh]) => ({ id, label: { 'zh-CN': zh, 'en-US': id } })),
      list: disList.map(p => ({ name: p.name, label: lab(p.name), fx: { ...(p.fx ?? newLook()) }, motion: { ...(p.motion ?? newMotion()) }, scan: { ...(p.scan ?? newScan()) }, shape: p.shape, edge: p.edge.map(e => ({ ...e, value: Array.isArray(e.value) ? [...e.value] : e.value })) })),
      shapes: SHAPES.map(id => ({ id, label: { 'zh-CN': SHAPE_LABELS[id], 'en-US': id } })) };
    notice = undefined;
    if (params.has('re4-empty')) return base;
    base.configVersion = version;
    if (version === 2) return base;
    const r = resolve();
    const pick = (key: string, manual: string) => r.claims[key]?.option ?? (manual || undefined);
    const effBase = pick('base', config.base.active);
    const look: Values = { ...(effBase ? config.base.presets[effBase] : full()) };
    let height = effBase !== undefined ? heights['base|' + effBase] : undefined;
    let heightSource: Re4Snapshot['heightSource'] = height !== undefined ? { layer: 'base', option: effBase } : undefined;
    for (const g of config.groups) {
      const o = pick('g:' + g.name, g.active);
      if (o && g.options[o]) Object.assign(look, g.options[o]);
      if (o && heights[`g:${g.name}|${o}`] !== undefined) { height = heights[`g:${g.name}|${o}`]; heightSource = { layer: g.name, option: o }; }
    }
    if (heightOverride.enabled) { height = heightOverride.cm; heightSource = { layer: 'override' }; }
    // 生效的调色方案:整套造型 → 状态组 → 条件状态(优先级低的先)
    const activePal: string[] = [];
    const addPal = (n?: string) => { if (n && schemeOv[n]) activePal.push(n); };
    addPal(editing);
    if (effBase) addPal(palRefs['base|' + effBase]);
    for (const g of config.groups) { const o = pick('g:' + g.name, g.active); if (o) addPal(palRefs[`g:${g.name}|${o}`]); }
    for (let k = config.states.length - 1; k >= 0; k--) if (r.results[k].palette?.kind === 'win') addPal(config.states[k].palette);
    const used = (n: string) => Object.values(palRefs).filter(v => v === n).length + config.states.filter(st => st.palette === n).length;
    const states: Re4State[] = config.states.map((st, k) => ({
      palette: st.palette, paletteResult: r.results[k].palette, dissolve: st.dissolve,
      name: st.name, label: lab(st.name), enabled: st.enabled, exclusive: st.exclusive, logic: st.logic, hold: st.hold, fadeIn: st.fade_in, fadeOut: st.fade_out,
      hp: st.hp, base: st.base, baseResult: r.results[k].base, kind: r.status[k].kind, by: r.status[k].by, holding: false,
      targets: st.targets.map((t, j) => ({ ...t, result: r.results[k].targets[j] })),
      conditions: st.conditions.map(c => {
        const def = defs.find(d => d.id === c.type);
        return { ...c, op: c.op as never, label: def?.label ?? c.type, known: !!def, met: met(c),
          valueLabel: def?.kind === 'enum' ? def.options?.find(o => o.value === c.value)?.label : undefined };
      }),
    }));
    const source = presets.find(p => p.id === config.source);
    return { ...base,
      modelScale: re9 ? undefined : { min: .1, max: 3, values: { ...scales[character] }, open: scaleOpen === character,
        offsetMin: -100, offsetMax: 100, offsets: { ...offsets[character] },
        camera: { ...neutral, ...cameras[character] },
        cameraRanges: {
          distance: { min: .5, max: 2, step: .01, default: 1 }, height: { min: -100, max: 100, step: 1, default: 0 },
          shoulder: { min: -100, max: 100, step: 1, default: 0 }, fov: { min: -30, max: 30, step: .5, default: 0 },
        },
        names: ['root', 'Hip', 'Spine_0', 'Spine_1', 'Spine_2', 'Neck_0', 'Head', 'L_UpperArm', 'L_Hand', 'R_UpperArm', 'R_Hand', 'Tail_01', 'L_Wep', 'R_Wep'],
        depths: [0,1,2,3,4,5,6,5,6,5,6,2,7,7] },
      status: { hp: Number(live.hp_ratio), flags: defs.filter(d => d.kind === 'bool' && live[d.id] === true).map(d => d.label) },
      conditions: defs.map(d => ({ ...d, value: live[d.id] as number | boolean })), auto: config.auto, armorMirror: config.armorMirror,
      slots: Object.entries(catalog).map(([id, mats]) => ({ id, label: labels[id], mirrored: false, materials: mats.map(name => ({ name, note: lab(config.notes[`${id}/${name}`] ?? '') ?? config.notes[`${id}/${name}`] })) })),
      look: allKeys.map(k => { const [slot, material] = k.split('/'); return { slot, material, on: look[k] !== false }; }),
      base: { active: config.base.active, effective: effBase, fromState: r.claims.base?.i,
        presets: config.base.order.map(name => ({ name, label: lab(name), values: config.base.presets[name], match: { status: 'ok', skipped: [] }, height: heights['base|' + name], palette: palRefs['base|' + name], dissolve: disRefs['base|' + name] })) },
      groups: config.groups.map(g => ({ name: g.name, label: lab(g.name), active: g.active, effective: pick('g:' + g.name, g.active),
        fromState: r.claims['g:' + g.name]?.i, multi: g.multi, actives: g.multi ? g.actives : undefined, under: g.under,
        follow: g.under ? g.order.find(n => !Object.keys(g.options[n]).length) : undefined,
        options: g.order.map(name => ({ name, ...(g.multi ? { on: g.actives!.includes(name), fromState: r.claims['g:' + g.name]?.option === name ? r.claims['g:' + g.name]?.i : undefined,
          effective: g.actives!.includes(name) || r.claims['g:' + g.name]?.option === name } : {}), label: lab(name), values: g.options[name], height: heights[`g:${g.name}|${name}`], palette: palRefs[`g:${g.name}|${name}`], dissolve: disRefs[`g:${g.name}|${name}`] })) })),
      states, locating, ...(solo ? { solo: true } : {}), height, heightSource, heightOverride: { ...heightOverride },
      palette: paletteOpen ? paletteSnapshot() : undefined,
      hotkeys: Object.values(hotkeys).sort((x, y) => x.digit - y.digit).map(h => ({ ...h, skip: [...h.skip] })),
      palettes: { list: schemeOrder.map(name => ({ name, label: lab(name), used: used(name), materials: Object.keys(schemeOv[name]).length })), active: activePal, selected: editing },
      presets: { current: config.source === 'p0002' ? 'partial' : 'full', dismissed,
        dirty: !source || JSON.stringify({ ...config, source: undefined }) !== JSON.stringify({ ...(source.config ?? initial()), source: undefined }),
        source: source ? { id: source.id, name: source.name, own: source.source === 'user' } : undefined,
        list: presets.map(p => ({ id: p.id, name: p.name, source: p.source, match: p.match })),
        better: config.source === 'p0002' ? [{ id: 'p0001', name: '日常' }] : [],
        autosaves: autosaves.map(a => ({ name: a.name, time: a.time })) },
      backups: { hasBackup: !!backup, hasOnload: true },
    };
  }

  function rename<T>(map: Record<string, T>, order: string[], from: string, to: string) {
    if (!to || map[to] || !map[from]) fail('名称为空或已存在');
    map[to] = map[from]; delete map[from]; order[order.indexOf(from)] = to;
  }
  const move = (order: string[], name: string, offset: number) => {
    const from = order.indexOf(name), to = from + offset;
    if (from < 0 || to < 0 || to >= order.length) fail('无法移动该项');
    order.splice(to, 0, order.splice(from, 1)[0]);
  };
  const stateAt = (i: number) => config.states[i - 1] ?? fail();

  function act(a: Re4Action) {
    if (a.kind === 'character') { character = a.id; return; }
    if (a.kind === 'effect-select') {
      if (!params.has('re4-effects') || a.provider !== 'demo.fx') fail();
      effectMode = a.effect; return;
    }
    // 溶解预设库(全局,不需要当前角色)
    if (a.kind === 'dissolve-light') {
      lights[character] = a.preset;
      return;
    }
    if (a.kind === 'effect-scope') {
      if (character !== a.character) fail();
      (scopes[character] ??= {})[a.page] = a.keys;
      return;
    }
    if (a.kind === 'damage-edit') {
      const h = settings.hitDamage;
      if (!h) return fail();
      const name = a.name ?? '', saved = hitPresets.get(name);
      if (a.op === 'field') {
        const row = rows.find(r => r.key === a.key)!;
        row.on = a.on !== false;
        if (a.value !== undefined) row.value = a.value;
      } else if (a.op === 'reset') {
        h.size=h.strength=h.recovery=1; hitSelected=undefined;
        rows.forEach(r => r.on=false);
      } else if (a.op === 'save' || a.op === 'update') {
        const {size,strength,recovery}=h;
        hitPresets.set(name, structuredClone({size,strength,recovery,fields:rows})); hitSelected=name;
      } else if (saved && a.op === 'apply') {
        const {fields,...params}=structuredClone(saved);
        Object.assign(h,params); rows.splice(0,rows.length,...fields); hitSelected=name;
      } else if (saved && a.op === 'rename' && a.to) {
        hitPresets.set(a.to,saved); hitPresets.delete(name); hitSelected=a.to;
      } else if (a.op === 'delete') { hitPresets.delete(name); hitSelected=undefined; }
      return;
    }
    if (a.kind === 'hit-record-clear' && settings.hitDamage && settings.hitRecordEnabled) return;
    if (a.kind === 'hit-record-test' && settings.hitDamage) {
      if (settings.hitDamage.size !== 1) settings.hitDamage.status.scaled++;
      return;
    }
    if (a.kind === 'dissolve-preview') return;
    if (a.kind === 'dissolve-preset-new') {
      const name = a.name.trim();
      if (!name || name === 'random' || disList.some(p => p.name === name)) fail('已有同名预设');
      const src = a.from ? disPreset(a.from) : undefined;
      disList.push({ name, fx: { ...(src?.fx ?? newLook(!!a.kit)) }, motion: { ...(src?.motion ?? newMotion()) }, scan: { ...(src?.scan ?? newScan()) }, shape: src?.shape ?? 'original', edge: src ? src.edge.map(e => ({ ...e, value: Array.isArray(e.value) ? [...e.value] : e.value })) : newEdge() });
      return;
    }
    if (a.kind === 'dissolve-preset-rename') {
      const p = disPreset(a.preset); const name = a.name.trim();
      if (!name || name === 'random' || disList.some(x => x.name === name)) fail('已有同名预设');
      p.name = name;
      if (disSurprise === a.preset) { disSurprise = ''; disRolls.length = 0; }
      if (disDefault === a.preset) disDefault = name;
      if (disRecolor === a.preset) disRecolor = name;
      for (const k of Object.keys(disRefs)) if (disRefs[k] === a.preset) disRefs[k] = name;
      config.states.forEach(st => { if (st.dissolve === a.preset) st.dissolve = name; });
      return;
    }
    if (a.kind === 'dissolve-preset-delete') {
      disPreset(a.preset); disList = disList.filter(p => p.name !== a.preset);
      if (disSurprise === a.preset) { disSurprise = ''; disRolls.length = 0; }
      if (disDefault === a.preset) disDefault = disList[0]?.name ?? '';
      if (disRecolor === a.preset) disRecolor = '';
      return;
    }
    if (a.kind === 'dissolve-motion') {
      const preset = disPreset(a.preset);
      preset.motion = { ...(preset.motion ?? newMotion()), ...a.change };
      return;
    }
    if (a.kind === 'dissolve-fx') {
      const preset = disPreset(a.preset);
      preset.fx = { ...(preset.fx ?? newLook()), ...a.change };
      if (!preset.fx.on && disRecolor === a.preset) disRecolor = '';
      return;
    }
    if (a.kind === 'dissolve-surprise') {
      if (a.back) { const old = disRolls.pop() ?? fail(); disList = disList.map(p => p.name === disSurprise ? old : p); return; }
      if (disSurprise) disRolls.push(disPreset(disSurprise)); else { disSurprise = a.name; disList.push({ name: a.name, shape: 'hex', edge: newEdge() }); }
      const roll = <T,>(list: T[]) => list[Math.floor(Math.random() * list.length)];
      const next: Re4DissolvePreset = { name: disSurprise, shape: roll(SHAPES.slice(1)), motion: newMotion(), fx: newLook(true),
        scan: { ...newScan(), mode: roll(['world', 'sphere', 'symmetric'] as const), pitch: roll([90, -90]) },
        edge: newEdge().map(e => e.key === 'color' ? { ...e, on: true, value: roll([[1, 0.4, 0.1], [0.2, 1, 0.7], [1, 0.3, 0.7]]) } : e) };
      disList = disList.map(p => p.name === disSurprise ? next : p); return;
    }
    if (a.kind === 'dissolve-recolor-tint') { disRecolorTint = a.on; return; }
    if (a.kind === 'dissolve-recolor') {
      if (a.preset && !disPreset(a.preset).fx?.on) fail();
      disRecolor = a.preset; return;
    }
    if (a.kind === 'dissolve-scan') {
      const preset = disPreset(a.preset);
      preset.scan = { ...(preset.scan ?? newScan()), ...a.change };
      if (preset.scan.show !== 'light' && lights[character] === a.preset) delete lights[character];
      return;
    }
    if (a.kind === 'dissolve-preset-shape') {
      if (a.shape !== 'random' && !SHAPES.includes(a.shape)) fail();
      disPreset(a.preset).shape = a.shape; return;
    }
    if (a.kind === 'dissolve-default') {
      if (a.preset !== 'random') disPreset(a.preset);
      disDefault = a.preset; return;
    }
    if (a.kind === 'dissolve-edge') {
      const e = disPreset(a.preset).edge.find(x => x.key === a.key) ?? fail();
      if (a.on !== undefined) e.on = a.on;
      if (a.value !== undefined) {
        const v = a.value;
        if (e.kind === 'color') {
          if (!Array.isArray(v) || v.length < 3) fail();
          else e.value = v.slice(0, 3).map((c: number) => Math.min(1, Math.max(0, c)));
        } else if (typeof v !== 'number') fail();
        else e.value = Math.min(e.max ?? v, Math.max(e.min ?? v, v));
      }
      return;
    }
    if (a.kind === 'reff-language') { const l = a.value.slice(0, 2).toLowerCase(); if ((l === 'zh' || l === 'en') && l !== reffLanguage) { reffLanguage = l; language = l; } return; }
    if (a.kind === 'setting') {
      if (a.id === 'language') { language = a.value; return; }
      if (a.id === 'weapon_hide_storage') settings.weaponHideStorage = a.value === true;
      else if (a.id === 'block_game_mouse') settings.blockGameMouse = a.value === true;
      else if (a.id === 'hit_record_size' && settings.hitDamage) settings.hitDamage.size = Number(a.value);
      else if (a.id === 'hit_record_strength' && settings.hitDamage) settings.hitDamage.strength = Number(a.value);
      else if (a.id === 'hit_record_recovery' && settings.hitDamage) settings.hitDamage.recovery = Number(a.value);
      else if (a.id === 'hit_record_enabled' && !re9) settings.hitRecordEnabled = a.value === true;
      else if (a.id === 'parts_open') settings.partsOpen = a.value === true;
      else if (a.id === 'height_enabled') settings.heightEnabled = a.value === true;
      else if (a.id === 'new_features') { settings.newFeatures = a.value === true; settings.newFeaturesAuto = false; }
      else if (a.id === 'ui_dissolve_enabled') settings.uiDissolveEnabled = a.value === true;
      else if (a.id === 'portrait_enabled') previewEnabled = a.value === true;
      else if (a.id === 'portrait_distance' || a.id === 'portrait_height') return;
      else settings.uiDissolveTime = Math.round(Number(a.value) * 10) / 10;
      return;
    }
    if (a.character !== character) fail('当前角色已变化，请确认后重试');
    if (a.kind === 'migrate') { if (version === 3) fail(); version = 3; backup = clone(config); notice = { kind: 'migrated', presets: 2 }; return; }
    if (version !== 3) fail('这份配置还是旧版，请先在「杂项」里迁移旧配置');
    switch (a.kind) {
      case 'manual':
        if (a.layer === 'base') { if (a.option && !config.base.presets[a.option]) fail(); config.base.active = a.option; }
        else { const g = groupOf(a.layer) ?? fail(); if (a.option && !g.options[a.option]) fail(); if (g.multi) g.actives = a.option ? [a.option] : []; else g.active = a.option; }
        break;
      case 'option-on': case 'options-set': {
        const g = groupOf(a.group) ?? fail(); if (!g.multi) fail();
        const names = a.kind === 'option-on' ? [a.option] : a.options;
        g.actives = g.order.filter(n => names.includes(n) ? a.on : g.actives!.includes(n)); break; }
      case 'group-under': { const g = groupOf(a.group) ?? fail(); g.under = a.under || undefined; break; }
      case 'auto': config.auto = a.enabled; break;
      case 'armor-mirror': config.armorMirror = a.enabled; break;
      case 'note': if (a.text) config.notes[`${a.slot}/${a.material}`] = a.text; else delete config.notes[`${a.slot}/${a.material}`]; break;
      case 'locate': locating = { slot: a.slot, material: a.material }; window.setTimeout(() => { locating = undefined; }, 3000); break;
      case 'preset-blank': {
        config.base = { presets: {}, order: [], active: '' }; config.groups = []; config.states = []; config.source = undefined;
        for (const k of Object.keys(hotkeys)) delete hotkeys[Number(k)];
        for (const k of Object.keys(schemeOv)) if (k !== '') delete schemeOv[k];
        schemeOrder = []; editing = '';
        if (a.capture) { config.base.presets['1'] = full(); config.base.order.push('1'); config.base.active = '1'; }
        break;
      }
      case 'base-new': { let n = 1; while (config.base.presets[String(n)]) n++; config.base.presets[String(n)] = full(); config.base.order.push(String(n)); config.base.active = String(n); break; }
      case 'base-duplicate': { const src = config.base.presets[a.preset] ?? fail(); const name = `${a.preset}_1`; config.base.presets[name] = clone(src); config.base.order.push(name); config.base.active = name; break; }
      case 'base-rename': rename(config.base.presets, config.base.order, a.preset, a.name); if (config.base.active === a.preset) config.base.active = a.name;
        config.states.forEach(s => { if (s.base === a.preset) s.base = a.name; }); break;
      case 'base-move': move(config.base.order, a.preset, a.offset); break;
      case 'base-delete': if (!config.base.presets[a.preset]) fail(); backup = clone(config); delete config.base.presets[a.preset];
        config.base.order.splice(config.base.order.indexOf(a.preset), 1); if (config.base.active === a.preset) config.base.active = ''; break;
      case 'base-recapture': if (!config.base.presets[a.preset]) fail(); backup = clone(config); config.base.presets[a.preset] = full(); break;
      case 'base-material': (config.base.presets[a.preset] ?? fail())[`${a.slot}/${a.material}`] = a.value; break;
      case 'hotkey-set': {
        if (a.digit < 0 || a.digit > 9) fail();
        const b: Re4Hotkey = { ...a.target, digit: a.digit, cycle: hkCycle(a.target), skip: [] };
        if (hotkeys[a.digit] && hkSame(hotkeys[a.digit], b)) fail();
        for (const [k, x] of Object.entries(hotkeys)) {
          if (hkStructure(x) !== hkStructure(b)) continue;
          if (hkSame(x, b)) { if (b.cycle) b.skip = x.skip; delete hotkeys[Number(k)]; }
          else if (b.cycle) delete hotkeys[Number(k)];
          else if (x.cycle) fail('这个结构已经绑了轮换键');
        }
        hotkeys[a.digit] = b; break; }
      case 'hotkey-clear': if (!hotkeys[a.digit]) fail(); delete hotkeys[a.digit]; break;
      case 'hotkey-skip': {
        const b = Object.values(hotkeys).find(x => x.cycle && hkStructure(x) === hkStructure(a.structure)) ?? fail();
        const at = b.skip.indexOf(a.item);
        if (a.included) { if (at < 0) fail(); b.skip.splice(at, 1); } else { if (at >= 0) fail(); b.skip.push(a.item); }
        break; }
      case 'base-height': if (!config.base.presets[a.preset]) fail();
        if (a.cm === undefined) delete heights['base|' + a.preset]; else heights['base|' + a.preset] = a.cm; break;
      case 'palette-view': paletteOpen = a.open; paletteSel = [...a.keys]; solo = a.open && a.solo === true && a.keys.length > 0; break;
      case 'palette-set': { if (!a.scheme && !editing) { let n = 1; while (schemeOv['方案 ' + n]) n++; editing = '方案 ' + n; schemeOv[editing] = {}; schemeOrder.push(editing); }
        const paletteOv = ovOf(a.scheme || editing); for (const w of a.writes) {
        const key = `${w.slot}/${w.material}`, ov = (paletteOv[key] ??= {});
        if (w.component) { const cur = ov[w.param]; const o = typeof cur === 'object' ? cur : {}; o[w.component] = w.value; ov[w.param] = o; }
        else ov[w.param] = w.value;
      } break; }
      case 'palette-reset': { const paletteOv = ovOf(a.scheme || editing); for (const t of a.targets) {
        const key = `${t.slot}/${t.material}`, ov = paletteOv[key];
        if (!ov) continue;
        if (!a.param) { delete paletteOv[key]; continue; }
        const cur = ov[a.param];
        if (a.component && typeof cur === 'object') { delete cur[a.component]; if (!Object.keys(cur).length) delete ov[a.param]; }
        else delete ov[a.param];
        if (!Object.keys(ov).length) delete paletteOv[key];
      } break; }
      case 'palette-scheme-new': if (!a.name || schemeOv[a.name] || (a.from && !schemeOv[a.from])) fail();
        schemeOv[a.name] = a.from === undefined ? {} : JSON.parse(JSON.stringify(schemeOv[a.from])); schemeOrder.push(a.name); editing = a.name; break;
      case 'palette-scheme-select': if (a.scheme && !schemeOv[a.scheme]) fail(); if (a.scheme === editing) fail(); editing = a.scheme; break;
      case 'palette-scheme-rename': if (!a.scheme || !schemeOv[a.scheme] || !a.name || schemeOv[a.name]) fail();
        schemeOv[a.name] = schemeOv[a.scheme]; delete schemeOv[a.scheme]; schemeOrder = schemeOrder.map(n => n === a.scheme ? a.name : n);
        for (const k of Object.keys(palRefs)) if (palRefs[k] === a.scheme) palRefs[k] = a.name;
        config.states.forEach(st => { if (st.palette === a.scheme) st.palette = a.name; });
        if (editing === a.scheme) editing = a.name; break;
      case 'palette-scheme-delete': if (!a.scheme || !schemeOv[a.scheme]) fail();
        delete schemeOv[a.scheme]; schemeOrder = schemeOrder.filter(n => n !== a.scheme); if (editing === a.scheme) editing = ''; break;
      case 'palette-ref': { const key = a.layer === 'base' ? 'base|' + a.option : `g:${a.layer}|${a.option}`;
        if (a.scheme && !schemeOv[a.scheme]) fail();
        if ((palRefs[key] ?? '') === a.scheme) fail();
        if (a.scheme) palRefs[key] = a.scheme; else delete palRefs[key]; break; }
      case 'state-palette': { const s = stateAt(a.index); if (a.scheme && !schemeOv[a.scheme]) fail(); s.palette = a.scheme || undefined; break; }
      case 'dissolve-ref': { const key = a.layer === 'base' ? 'base|' + a.option : `g:${a.layer}|${a.option}`;
        if (a.preset) disRefs[key] = a.preset; else delete disRefs[key]; break; }
      case 'state-dissolve': { const s = stateAt(a.index); s.dissolve = a.preset || undefined; break; }
      case 'palette-reload': break;
      // 替换 mdf:夹具里只给出完成提示(真实流程要等新 mdf2 加载、再清空涉及的调色配置)
      case 'palette-replace': notice = { kind: 'mdf-replaced', path: `natives/STM/_Chainsaw/Character/ch/${a.slot}.mdf2.32` }; break;
      // 同 Lua:预设名只允许英文;头发的材质假装读不到 mdf2(打包在 pak 里),走运行时数据
      case 'palette-export':
        if (!/^[A-Za-z0-9_-][A-Za-z0-9 _-]{0,63}$/.test(a.name) || /\s$/.test(a.name)) throw new Error('预设名只能用英文字母、数字、空格、- 和 _(1~64 个字符)');
        notice = a.slot === 'hair'
          ? { kind: 'palette-exported', path: `reframework/data/ArmorVariantManager/mdf2_presets/RE4/${a.name}.json`, exact: false, reason: `natives/STM/_Chainsaw/Character/ch/hair.mdf2.32: not found` }
          : { kind: 'palette-exported', path: `reframework/data/ArmorVariantManager/mdf2_presets/RE4/${a.name}.json`, exact: true };
        break;
      case 'scale-view': scaleOpen = a.open ? character : ''; break;
      case 'scale-set': {
        if ('camera' in a) {
          if (!a.live) {
            if ('reset' in a.camera) delete cameras[character];
            else cameras[character] = { ...neutral, ...cameras[character], [a.camera.field]: a.camera.value };
          }
          break;
        }
        if ('cancel' in a) break;
        const offset = a.channel === 'offset';
        const target = offset ? offsets : scales;
        const empty = offset ? 0 : 1;
        if (a.resetAll) { target[character] = {}; break; }
        if (a.live) break;
        const values = target[character] ??= {};
        for (const name of a.mirror ? [a.bone, (a.bone.startsWith('L_') ? 'R_' : 'L_') + a.bone.slice(2)] : [a.bone]) {
          if (a.value.x === empty && a.value.y === empty && a.value.z === empty) delete values[name];
          else values[name] = offset && name !== a.bone ? { ...a.value, x: -a.value.x } : a.value;
        }
        break;
      }
      case 'height-override': if (a.enabled !== undefined) heightOverride.enabled = a.enabled; if (a.cm !== undefined) heightOverride.cm = a.cm; break;
      case 'option-height': { const g = groupOf(a.group) ?? fail(); if (!g.options[a.option]) fail();
        if (a.cm === undefined) delete heights[`g:${a.group}|${a.option}`]; else heights[`g:${a.group}|${a.option}`] = a.cm; break; }
      case 'group-new': if (!a.name || groupOf(a.name)) fail(); config.groups.push({ name: a.name, options: {}, order: [], active: '' }); break;
      case 'group-rename': { const g = groupOf(a.group) ?? fail(); if (!a.name || groupOf(a.name)) fail(); config.states.forEach(s => s.targets.forEach(t => { if (t.group === a.group) t.group = a.name; })); g.name = a.name; break; }
      case 'group-move': { const i = config.groups.findIndex(g => g.name === a.group), j = i + a.offset; if (i < 0 || j < 0 || j >= config.groups.length) fail(); config.groups.splice(j, 0, config.groups.splice(i, 1)[0]); break; }
      case 'group-delete': { const i = config.groups.findIndex(g => g.name === a.group); if (i < 0) fail(); backup = clone(config); config.groups.splice(i, 1); break; }
      case 'option-new': { const g = groupOf(a.group) ?? fail(); let n = 1; while (g.options[String(n)]) n++; const name = a.name ?? String(n);
        g.options[name] = {}; g.order.push(name); g.active = name; break; }
      case 'option-duplicate': { const g = groupOf(a.group) ?? fail(); const src = g.options[a.option] ?? fail(); const name = `${a.option}_1`;
        g.options[name] = clone(src); g.order.splice(g.order.indexOf(a.option) + 1, 0, name); g.active = name; break; }
      case 'option-rename': { const g = groupOf(a.group) ?? fail(); rename(g.options, g.order, a.option, a.name); if (g.active === a.option) g.active = a.name;
        config.states.forEach(s => s.targets.forEach(t => { if (t.group === a.group && t.option === a.option) t.option = a.name; })); break; }
      case 'option-move': { const g = groupOf(a.group) ?? fail(); move(g.order, a.option, a.offset); break; }
      case 'option-delete': { const g = groupOf(a.group) ?? fail(); if (!g.options[a.option]) fail(); backup = clone(config);
        delete g.options[a.option]; g.order.splice(g.order.indexOf(a.option), 1); if (g.active === a.option) g.active = ''; break; }
      case 'option-material': { const g = groupOf(a.group) ?? fail(); const o = g.options[a.option] ?? fail(); const key = `${a.slot}/${a.material}`;
        if (a.value === 'none') delete o[key]; else o[key] = a.value === 'on'; break; }
      // 和 OpsV3.bulk_materials 同规则:整套造型没存的按开算、没有 none;状态组反选时「—」不动
      case 'material-bulk': {
        const base = a.layer === 'base';
        const vals = base ? (config.base.presets[a.option] ?? fail()) : ((groupOf(a.layer) ?? fail()).options[a.option] ?? fail());
        if (base && a.op === 'none') fail();
        for (const { slot, material } of a.items) {
          const key = `${slot}/${material}`; const cur = vals[key];
          if (a.op === 'none') delete vals[key];
          else if (a.op === 'invert') { if (base) vals[key] = cur === false; else if (cur !== undefined) vals[key] = !cur; }
          else vals[key] = a.op === 'on';
        }
        break; }
      case 'state-new': config.states.push({ name: a.name, enabled: true, exclusive: false, logic: 'AND', hold: 0, fade_in: 0, fade_out: 0, targets: [], conditions: [] }); break;
      case 'state-delete': stateAt(a.index); config.states.splice(a.index - 1, 1); break;
      case 'state-move': { stateAt(a.from); if (a.to < 1 || a.to > config.states.length) fail(); config.states.splice(a.to - 1, 0, config.states.splice(a.from - 1, 1)[0]); break; }
      case 'state-rename': if (!a.name) fail(); stateAt(a.index).name = a.name; break;
      case 'state-field': { const s = stateAt(a.index);
        if (a.field === 'enabled' || a.field === 'exclusive') s[a.field] = a.value as boolean;
        else if (a.field === 'logic') s.logic = a.value as 'AND' | 'OR';
        else s[a.field] = Math.max(0, Math.round(Number(a.value) * 10) / 10);
        break; }
      case 'state-hp': stateAt(a.index).hp = a.hp; break;
      case 'state-base': { const s = stateAt(a.index); if (a.preset && !config.base.presets[a.preset]) fail(); s.base = a.preset; break; }
      case 'state-target': { const s = stateAt(a.index); if (!groupOf(a.group)?.options[a.option]) fail();
        const t = s.targets.find(x => x.group === a.group); if (t) t.option = a.option; else s.targets.push({ group: a.group, option: a.option }); break; }
      case 'state-target-group': { const s = stateAt(a.index); const g = groupOf(a.group) ?? fail(); const t = s.targets[a.target - 1] ?? fail();
        t.group = g.name; t.option = g.order[0] ?? ''; break; }
      case 'state-target-remove': { const s = stateAt(a.index); if (!s.targets[a.target - 1]) fail(); s.targets.splice(a.target - 1, 1); break; }
      case 'condition-add': stateAt(a.index).conditions.push({ ...a.condition }); break;
      case 'condition-set': { const s = stateAt(a.index); if (!s.conditions[a.condition_index - 1]) fail(); s.conditions[a.condition_index - 1] = { ...a.condition }; break; }
      case 'condition-delete': { const s = stateAt(a.index); if (!s.conditions[a.condition_index - 1]) fail(); s.conditions.splice(a.condition_index - 1, 1); break; }
      case 'preset-apply': { const p = presets.find(x => x.id === a.id) ?? fail(); if (p.match === 'none') fail();
        autosaves.unshift({ name: `加载「${p.name}」前`, time: Date.now() / 1000, config: clone(config) }); autosaves.splice(5);
        config = clone(p.config ?? initial()); config.source = p.id; dismissed = false; break; }
      case 'preset-save': { if (!a.name) fail(); const id = `p${String(nextId++).padStart(4, '0')}`;
        presets.push({ id, name: a.name, source: 'user', match: 'full', config: clone(config) }); config.source = id; break; }
      case 'preset-update': { const p = presets.find(x => x.id === (a.id ?? config.source) && x.source === 'user') ?? fail();
        autosaves.unshift({ name: `「${p.name}」被覆盖前的内容`, time: Date.now() / 1000, config: clone(p.config ?? initial()) }); autosaves.splice(5);
        p.config = clone(config); config.source = p.id; break; }
      case 'preset-rename': { const p = presets.find(x => x.id === a.id && x.source === 'user') ?? fail(); p.name = a.name; break; }
      case 'preset-delete': { const i = presets.findIndex(x => x.id === a.id && x.source === 'user'); if (i < 0) fail(); presets.splice(i, 1); break; }
      case 'preset-dismiss': dismissed = true; break;
      case 'autosave-restore': { const s = autosaves[a.index - 1] ?? fail(); autosaves.splice(a.index - 1, 1);
        autosaves.unshift({ name: '恢复自动保存前', time: Date.now() / 1000, config: clone(config) }); config = clone(s.config); break; }
      case 'autosave-promote': { const s = autosaves[a.index - 1] ?? fail(); autosaves.splice(a.index - 1, 1);
        presets.push({ id: `p${String(nextId++).padStart(4, '0')}`, name: a.name, source: 'user', match: 'full', config: clone(s.config) }); break; }
      case 'restore': if (a.which === 'backup') { if (!backup) fail(); config = clone(backup!); } break;
    }
  }

  (window as Win).reffNativeCall = async (method, args) => {
    if (method === 'ui.status') return { ready: true, epoch: 1 };
    if (method === 'ui.layout.set') return { padding: 0, override: 0, defaultPadding: 24 };
    // 原生预览槽:只回应能力与登记,不画画面(?re4&preview 用于测试预览框布局与鼠标操作)
    if (method === 'ui.preview.capabilities') return { version: 1, layoutProtocol: 2, maxSlots: 4, composition: 'underlay-alpha', color: 'sdr-unorm8' };
    if (method === 'ui.preview.register') return { pageId: 'avm-re4-preview-fixture' };
    if (method === 'ui.preview.remove') return {};
    await wait();
    const out = (value: Re4Snapshot) => params.has('re4-null') ? nullify(value) : value;
    if (method === 'monkeysama.avm.snapshot') return out(snapshot());
    if (method === 'monkeysama.avm.preview') return snapshot().preview;
    if (method === 'monkeysama.avm.documentation') return { sections: [{ id: 'usage', title: '日常使用', entries: [{ title: '整套造型与状态组', paragraphs: ['整套造型是完整的一套外观。'] }] }] };
    if (method === 'monkeysama.avm.action') { calls.push(args); act(args as unknown as Re4Action); return out(snapshot()); }
    throw new Error(`RE4 fixture: unknown method ${method}`);
  };
  (window as Win).re4Calls = calls;
  // 演示用：控制台里改条件值（例如 re4Live.hp_ratio = 20）
  (window as Win & { re4Live?: typeof live }).re4Live = live;
}
