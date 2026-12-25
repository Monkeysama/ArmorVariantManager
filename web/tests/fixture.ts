import type { ConditionAction, ConditionDefinition, ConditionField, ConditionRule, Conditions, ImportFile, PaletteComponent, PaletteValue, PaletteValues, ShapeKeyOption, Snapshot } from '../src/types';
import { settingsFor } from './settings-schema';
import { documentationFor } from './documentation-fixture';

const targetGroups: Conditions['targets'] = [
  { name: '', label: '主预设', global: false, presets: ['日常', '战斗'] },
  { name: '上身', label: '上身', global: false, presets: ['完整上装', '无外套', '内衬'] },
  { name: '腰部装饰', label: '腰部装饰', global: false, presets: ['腰饰开启', '腰饰关闭'] },
  { name: '全局隐藏', label: '全局隐藏', global: true, presets: ['隐藏徽章'] },
];
function fixed(id: string, label: string, key: string, values: (string | number)[], labels: string[] = values.map(String)): ConditionDefinition {
  return { id, label, enabled: false, priority: 1, fields: [], canAdd: false, canRemove: false,
    rules: values.map((value, index) => ({ index: index + 1, label: labels[index], [key]: value, targets: [] })) };
}
function threshold(id: string, label: string, min: number): ConditionDefinition {
  return { id, label, enabled: true, priority: 1, canAdd: true, canRemove: true,
    fields: [{ key: 'threshold', label: id === 'hp' ? 'HP（%）' : 'Monster HP (%)', kind: 'number', min, max: 100, step: 1, default: 50 }],
    rules: [{ index: 1, label, threshold: 50, targets: [{ index: 1, group: '上身', preset: '无外套' }] }, { index: 2, label, threshold: 25, targets: [] }] };
}
function wildsConditions(): Conditions {
  const dissolveFields: ConditionField[] = [
    { key: 'dissolve_enabled', label: '启用溶解过渡', kind: 'boolean', default: false },
    { key: 'dissolve_hide_time', label: '进入时长（秒）', kind: 'number', min: 0, step: .1, sliderMax: 30, default: .5, enabledBy: 'dissolve_enabled' },
    { key: 'dissolve_show_time', label: '退出时长（秒）', kind: 'number', min: 0, step: .1, sliderMax: 30, default: .5, enabledBy: 'dissolve_enabled' },
  ];
  const damageFields: ConditionField[] = [
    { key: 'mode', label: '动作模式', kind: 'select', default: 1, options: [{ value: 1, label: '普通' }, { value: 2, label: '循环' }, { value: 3, label: '链式' }] },
    { key: 'condition_delay', label: '条件延迟（秒）', kind: 'number', min: 0, step: .1, sliderMax: 60, default: 0 },
    { key: 'duration', label: '持续时间（秒）', kind: 'number', min: 0, step: .1, sliderMax: 60, default: 5, modes: [1, 2] },
    { key: 'loop_inactive_time', label: '循环间隔（秒）', kind: 'number', min: 0, step: .1, sliderMax: 60, default: 0, modes: [2] },
    { key: 'loop_count', label: '循环次数（0 为无限）', kind: 'number', min: 0, step: 1, sliderMax: 100, default: 0, modes: [2] },
    { key: 'chain_loop_count', label: '链式循环次数（0 为无限）', kind: 'number', min: 0, step: 1, sliderMax: 100, default: 1, modes: [3] },
  ];
  return { enabled: true, canEnable: false, parallel: false, selected: 'hp', canTestHp: true, canTestDamage: true, targets: structuredClone(targetGroups), definitions: [
    { ...threshold('hp', '血量', 1), stateLabel: '76.0%' },
    fixed('weapon', '武器拔刀状态', 'state', ['sheathed', 'drawn'], ['收刀', '拔刀']),
    { id: 'damage', label: '受击', enabled: true, priority: 3, fields: damageFields, canAdd: false, canRemove: false, stateLabel: '未触发',
      rules: [{ index: 1, label: '受击', mode: 1, condition_delay: 0, duration: 5, loop_inactive_time: 0, loop_count: 0, chain_loop_count: 1,
        targets: [{ index: 1, group: '上身', preset: '完整上装' }], chain_nodes: [{ index: 1, duration: 1, targets: [] }] }] },
    fixed('spirit', '太刀气刃等级', 'level', [1, 2, 3, 4], ['无刃', '白刃', '黄刃', '红刃']),
    fixed('dual_blades', '双刀状态', 'state', ['normal', 'kijin', 'enhancement'], ['普通', '鬼人化', '鬼人强化']),
    fixed('switch_axe', '斩斧状态', 'state', ['sword_normal', 'sword_awakened', 'axe_normal', 'axe_enhanced']),
    fixed('insect_glaive', '操虫棍状态', 'state', ['none', 'white', 'orange', 'red', 'triple']),
    fixed('charge_blade', '盾斧状态', 'state', ['sword', 'axe', 'sword_shield', 'sword_sword', 'sword_shield_sword', 'axe_axe', 'triple']),
    fixed('greatsword_type', '大剑招式类型', 'state', ['0', '1', '2', '3', '5', 'other']),
    fixed('greatsword_level', '大剑蓄力等级', 'level', [0, 1, 2, 3]),
    fixed('bow_level', '弓蓄力等级', 'level', [1, 2, 3, 4]),
    fixed('hammer_level', '大锤蓄力等级', 'level', [0, 1, 2, 3]),
  ].map((definition, index) => ({ ...definition, priority: index + 1, fields: [...definition.fields, ...dissolveFields] })) };
}
function riseConditions(): Conditions {
  return { enabled: true, canEnable: true, parallel: false, selected: 'weapon', targets: structuredClone(targetGroups), definitions: [
    fixed('weapon', 'Weapon state', 'state', ['sheathed', 'drawn'], ['Sheathed', 'Drawn']),
    fixed('scroll', 'Switch Skill Swap', 'state', ['red', 'blue'], ['Red scroll', 'Blue scroll']),
    threshold('monster_hp', 'Monster HP', 0),
    fixed('longsword', 'Spirit level', 'level', [0, 1, 2, 3]),
    fixed('dual_blades', 'Dual blades', 'state', [0, 1, 2]),
    fixed('switch_axe', 'Switch axe', 'state', [0, 1, 2]),
    fixed('charge_axe', 'Charge blade', 'state', [0, 1, 2, 3, 4, 5]),
    fixed('greatsword_level', 'Great sword charge', 'level', [0, 1, 2, 3]),
    fixed('hammer', 'Hammer charge', 'level', [0, 1, 2]),
    fixed('bow', 'Bow charge', 'level', [0, 1, 2, 3]),
  ].map((definition, index) => ({ ...definition, priority: index + 1 })) };
}

// Browser-only fixture. It is not an entry in the production build.
const initial: Snapshot = {
  game: 'Wilds', version: '5.1.3', bodyId: 'ch03_001_0000', weapon: false, suspended: false, backupPending: false, canImport: false,
  groups: [{ name: '', label: '主预设', global: false }, { name: '上身', label: '上身', global: false }, { name: '腰部装饰', label: '腰部装饰', global: false }, { name: '全局隐藏', label: '全局隐藏', global: true }],
  group: '上身', presets: [{ name: '完整上装', default: true, active: false }, { name: '无外套', default: false, active: true }, { name: '内衬', default: false, active: false }], selectedPreset: '无外套',
  parts: ['头部', '身体', '手臂', '腰部', '腿部', '附加部件'].map((label, index) => ({ index, label, available: index !== 5, enabled: true, meshLocked: index === 0,
    materials: index === 5 ? [] : ['body_leather', 'body_lining', 'cape_outer', 'metal_trim', 'guild_emblem'].map((name, material) => ({ name: index === 1 ? name : `${['head', 'body', 'arm', 'waist', 'leg'][index]}_${name}`, enabled: material !== 2, hidden: material === 4, owner: material < 2 ? '上身' : undefined, groups: material === 4 ? ['全局隐藏'] : [] })),
  })), theme: 'white', language: 'zh-CN', selectionMode: false, selectionGlobal: false, pending: {}, conditions: wildsConditions(), settings: settingsFor('Wilds'),
};
let state = structuredClone(initial);
const workspaceFixture = new URLSearchParams(location.search).has('workspace');
const paletteFixture = new URLSearchParams(location.search).has('palette');
const paletteSourceFixture = new URLSearchParams(location.search).has('palette-source');
const mdfFixture = new URLSearchParams(location.search).has('mdf');
const mdfClearFixture = new URLSearchParams(location.search).get('mdf') === 'clear';
const mdfPath = 'natives/STM/armor/body.mdf2.45';
const mdfKeys = [mdfClearFixture ? 'BaseColor.x' : 'Roughness'];
let mdfChanged = false;
let mdfBakedX: number | undefined;
let omitNextMdfStatus = false;
let incompatibleMdfLayout = false;
const paletteValues = new Map<string, Record<string, Record<string, PaletteValues>>>();
function paletteKey(preset: string) { return JSON.stringify([state.bodyId, state.group, preset]); }
let historyKey = '';
let paletteHistory: { material: PaletteValues; param: string; before?: PaletteValue }[] = [];
function history() {
  const key = paletteKey(state.selectedPreset);
  if (key !== historyKey) { historyKey = key; paletteHistory = []; }
  return paletteHistory;
}
if (paletteFixture) {
  for (const part of state.parts) {
    const cape = part.materials.find(material => material.name.endsWith('cape_outer'));
    if (cape) cape.owner = '腰部装饰';
  }
}
if (paletteSourceFixture) state.groups.push({ name: '身体颜色', label: '身体颜色', global: true });
let slowPaletteRead = false;
const paletteReads: Record<string, unknown>[] = [];
const freeValues = new Map<string, number>();
const freeId = (name: string) => JSON.stringify([state.group, state.selectedPreset, name]);
const shapeKeyValues = new Map<string, Map<string, ShapeKeyOption>>();
const shapeOnlyGroups = new Set<string>();
const members = new Map<string, { materials: Snapshot['pending']; keys: string[] }>();
const stagedKeys = new Set<string>();
let editingGroup: string | undefined;
const shapeKeyFixture = new URLSearchParams(location.search).has('shape-keys');
const emptyShapeKeyFixture = new URLSearchParams(location.search).has('empty-sks');
function presetShapeKeyValues() {
  const id = JSON.stringify([state.group, state.selectedPreset]);
  if (!shapeKeyValues.has(id)) shapeKeyValues.set(id, new Map());
  return shapeKeyValues.get(id)!;
}
if (shapeKeyFixture) presetShapeKeyValues().set('旧版键组', '已移除的选项');
if (new URLSearchParams(location.search).has('legacy-only')) {
  state.group = '旧组合';
  state.groups.push({ name: state.group, label: state.group, global: false });
  shapeOnlyGroups.add(state.group);
  members.set(state.group, { materials: {}, keys: [] });
  presetShapeKeyValues().set('Coat', 0);
}
const scalePreferences = new Map<string, boolean>();
const previewFixture = new URLSearchParams(location.search).has('preview');
const previewSeam = new URLSearchParams(location.search).has('preview-seam');
if (previewFixture) state.preview = { available: true, enabled: true, status: previewSeam ? 'preview_live' : 'preview_waiting' };
const catalogFixture = new URLSearchParams(location.search).has('catalog');
if (catalogFixture) {
  state.group = '';
  const lining = state.parts[1].materials[1];
  lining.hidden = true;
  lining.groups = ['全局隐藏'];
}
if (new URLSearchParams(location.search).has('workspace')) {
  state.presets.push(...Array.from({ length: 40 }, (_, index) => ({ name: `预设 ${index + 1}`, active: false, default: false })));
  state.parts[1].materials.push(...Array.from({ length: 70 }, (_, index) => ({ name: `body_detail_${index}`, enabled: index % 2 === 0, hidden: false, groups: [] })));
}
const layoutFixture = new URLSearchParams(location.search).has('layout');
if (layoutFixture) {
  state.bodyId = 'ch03_037_0012'; state.backupPending = true;
  state.groups = [{ name: '', label: '默认分组', global: false }, ...['内裤', '帽子', '触手', '上衣', '鞋子'].map(name => ({ name, label: name, global: false }))];
  state.group = '内裤'; state.selectedPreset = '';
  state.presets = [{ name: '隐藏', default: true, active: true }, { name: '显示', default: false, active: false }];
  state.parts = ['头部', '身体', '手臂', '腰部', '腿部', '投射器'].map((label, index) => ({
    index, label: `${label} [ch03_037_${['0012', '0012', '0011', '0015', '0014', '0016'][index]}]`, available: true, enabled: true, meshLocked: false,
    materials: index === 1 ? ['SB_panty', 'SB_panty_MT', '身体内衬_透明与金属混合材质\nBody_lining_translucent_and_metallic_surface', 'VeryLongMaterialNameWithoutSeparators_ForEquipmentBodyInnerLining_037_0012'].map((name, material) => ({ name, enabled: material !== 1, hidden: false, owner: '内裤', groups: [] })) : [],
  }));
}
if (new URLSearchParams(location.search).has('unloaded')) {
  state.bodyId = ''; state.groups = []; state.group = ''; state.presets = []; state.selectedPreset = ''; state.parts = [];
  state.backupPending = true;
  const section = state.settings!.sections.find(section => section.id === 'ground_clipping')!;
  section.fields.forEach(field => { field.disabled = true; field.reason = '请切换到防具差分，待检测到 Body ID 后配置陷地修复。'; });
}
if (new URLSearchParams(location.search).has('height-unavailable')) {
  const section = state.settings!.sections.find(section => section.id === 'ground_clipping')!;
  section.fields.forEach(field => { field.disabled = true; field.reason = '场景切换中，暂时无法调整高度。'; });
}
let failNext = false;
let failNextDocumentation = false;
let slowNextDocumentation = false;
let failNextImports = false;
let slowNextImports = false;
let emptyImports = false;
let emptyTables = false;
let active = 0;
let peak = 0;
let polls = 0;
const calls: Record<string, unknown>[] = [];
const layouts: Record<string, unknown>[] = [];
const previewCalls: Record<string, unknown>[] = [];
let previewRegistrations = 0, previewRemovals = 0;
// 模拟原生向内取整的裁剪与白色游戏底，暴露状态栏交界的亚像素缝。
const previewUnderlay = previewSeam ? document.createElement('div') : undefined;
if (previewUnderlay) {
  document.body.style.background = '#fff';
  previewUnderlay.style.cssText = 'position:fixed;z-index:-1;background:#111819;pointer-events:none';
  document.body.append(previewUnderlay);
}
window.addEventListener('message', event => {
  if (event.data?.type === 'reff:preview-layout') {
    layouts.push(event.data); if (layouts.length > 50) layouts.shift(); renderStatus();
    if (previewUnderlay) {
      const clip = event.data.slots[0]?.clip;
      previewUnderlay.style.display = clip ? 'block' : 'none';
      if (clip) Object.assign(previewUnderlay.style, { left: `${Math.ceil(clip[0])}px`, top: `${Math.ceil(clip[1])}px`,
        width: `${Math.floor(clip[0] + clip[2]) - Math.ceil(clip[0])}px`, height: `${Math.floor(clip[1] + clip[3]) - Math.ceil(clip[1])}px` });
    }
  }
});
const documents: { game: Snapshot['game']; language: string }[] = [];
const imports: { bodyId: string; weapon: boolean }[] = [];
const importFiles: ImportFile[] = [
  { path: 'ArmorVariantManager/pl001_0000.json', name: 'pl001_0000.json' },
  { path: 'ArmorVariantManager/pl001_0000.json.backup', name: 'pl001_0000.json [backup]' },
  { path: 'ArmorVariantManager/wp00_0000.json', name: 'wp00_0000.json' },
];
let status: HTMLOutputElement | undefined;
const sortInput = { nativeDragStarts: 0, captures: 0, releases: 0 };
function renderStatus() { if (status) status.textContent = JSON.stringify({ polls, peak, calls, documents, imports, paletteReads, layouts, sortInput, previewCalls, previewRegistrations, previewRemovals }); }
for (const [type, counter] of [['dragstart', 'nativeDragStarts'], ['gotpointercapture', 'captures'], ['lostpointercapture', 'releases']] as const) {
  document.addEventListener(type, event => {
    if (!(event.target instanceof Element) || !event.target.closest('.catalog-list')) return;
    sortInput[counter] += 1; renderStatus();
  }, true);
}
const wait = (delay = 120) => new Promise(resolve => setTimeout(resolve, delay));
function snapshot(materialEditing = false) {
  const value = structuredClone(state);
  if (mdfFixture && value.bodyId) value.mdfBackups = mdfChanged ? [mdfPath] : [];
  if (paletteFixture && state.game === 'Wilds') {
    value.materialEditing = materialEditing && !state.selectionMode;
    if (state.group && !value.materialEditing && !state.selectionMode) {
      value.parts.forEach(part => { part.materials = part.materials.filter(material => material.owner === state.group); });
    }
    value.palette = { editable: !!state.bodyId && !state.selectionMode && !state.suspended, undoCount: history().length,
      presets: Object.fromEntries(state.presets.flatMap(preset => {
        const values = paletteValues.get(paletteKey(preset.name));
        return values ? [[preset.name, structuredClone(values)]] : [];
      })) };
  }
  if (shapeKeyFixture && !state.weapon) {
    const values = presetShapeKeyValues();
    value.shapeKeys = { available: true, editable: !!state.bodyId && !state.suspended, rows: emptyShapeKeyFixture ? [] : [
      { name: 'materials', available: true, options: ['A', 'B'], option: values.get('materials') },
      { name: 'Coat', available: true, options: ['Open', 'Closed'], option: values.get('Coat') },
      ...(values.has('旧版键组') ? [{ name: '旧版键组', available: false, options: [], option: values.get('旧版键组') }] : []),
    ] };
    {
      const wilds = state.game === 'Wilds';
      const face = wilds ? 'Player_Face_Hunter' : 'f_wst279';
      const body = wilds ? 'ch03_001_0002' : 'f_body279';
      const owned = members.get(state.group);
      value.shapeKeys.editingGroup = editingGroup;
      value.shapeKeys.shapeOnly = !state.selectionMode && shapeOnlyGroups.has(state.group);
      value.shapeKeys.legacyOnly = value.shapeKeys.shapeOnly && owned?.keys.length === 0;
      value.shapeKeys.hasChannels = state.selectionMode || !owned || !!owned.keys.length || value.shapeKeys.legacyOnly;
      value.shapeKeys.sources = [{group:'',preset:'日常'}];
      value.shapeKeys.channels = [
        { name: 'eye_close_L', label: '左眼：闭眼', parts: [face], value: .7, expression: true },
        { name: 'eye_close_R', label: '右眼：闭眼', parts: [face], value: .44, expression: true },
        { name: 'mouth_a', label: '嘴型：a', parts: [face], value: .05, expression: true },
        { name: 'option_morph_narrow', label: '脸型收窄', category: 'face' as const, parts: [face], value: .4 },
        { name: 'option_jaw_short', label: '短下巴', category: 'face' as const, parts: [face, body], value: .28 },
        { name: 'option_cheek_pout_L', parts: [face], value: .1 },
        { name: 'option_cheek_pout_R', parts: [face], value: .1 },
        { name: 'option_nose_up', parts: [face], value: 0 },

        { name: wilds ? 'Corset' : '#ABCDEF01', rawName: wilds ? undefined : 'Corset', label: '束腰', category: 'clothing' as const, parts: wilds ? [body,'ch03_001_0005'] : [body], value: .3 },
        { name: 'Cape', parts: [body], value: .22, blocked: 'OtherMod' },
      ].filter(row => state.selectionMode || !owned || owned.keys.includes(row.name)).map(row => ({
        ...row, saved: freeValues.get(freeId(row.name)), selected: stagedKeys.has(row.name),
        owner: !state.selectionGlobal ? [...members].find(([group, entry]) =>
          group !== (state.selectionMode ? editingGroup : state.group) && entry.keys.includes(row.name))?.[0] : undefined,
      }));
    }
  }
  const scale = value.settings!.sections.flatMap(section => section.fields).find(field => field.id === 'reff_scale_with_panel')!;
  scale.value = scalePreferences.get(value.game + ':' + value.theme) ?? ['white', 'black', 'glass'].includes(value.theme);
  if (catalogFixture) {
    const global = state.groups.find(group => group.name === state.group)?.global;
    for (const part of value.parts) {
      for (const material of part.materials) {
        material.editable = state.group === '' ? !material.owner : global ? material.groups.includes(state.group) : material.owner === state.group;
        if (global) material.hidden = false;
      }
      if (state.group !== '' && !state.selectionMode) part.materials = part.materials.filter(material => material.editable);
    }
  }
  if (state.selectionMode) {
    for (const part of value.parts) {
      for (const material of part.materials) material.editable = state.selectionGlobal || !material.owner;
    }
  }
  if (!state.bodyId) value.conditions = null;
  return value;
}
function applyCondition(request: ConditionAction) {
  const conditions = state.conditions!;
  if (request.op === 'parallel') { conditions.parallel = !!request.value; return; }
  if (request.op === 'enabled') { conditions.enabled = !!request.value; return; }
  if (request.op === 'select') { conditions.selected = String(request.value); return; }
  if (request.op === 'test_hp' || request.op === 'test_damage') return;
  const definition = conditions.definitions.find(item => item.id === request.condition)!;
  if (request.op === 'setting') {
    if (request.field === 'enabled') definition.enabled = !!request.value; else definition.priority = Number(request.value);
    return;
  }
  if (request.op === 'rule_add') {
    const rule: ConditionRule = { index: definition.rules.length + 1, label: definition.label, targets: [] };
    definition.fields.forEach(field => { rule[field.key] = field.default; }); definition.rules.push(rule); return;
  }
  if (request.op === 'rule_delete') { definition.rules.splice(request.rule! - 1, 1); definition.rules.forEach((rule, index) => { rule.index = index + 1; }); return; }
  const rule = definition.rules[request.rule! - 1];
  if (request.op === 'rule_set') { rule[request.field!] = request.value; return; }
  if (request.op === 'chain_add') { rule.chain_nodes!.push({ index: rule.chain_nodes!.length + 1, duration: 1, targets: [] }); return; }
  if (request.op === 'chain_delete') { rule.chain_nodes!.splice(request.node! - 1, 1); rule.chain_nodes!.forEach((node, index) => { node.index = index + 1; }); return; }
  const node = request.node ? rule.chain_nodes![request.node - 1] : undefined;
  if (request.op === 'chain_set') { node!.duration = Number(request.value); return; }
  const targets = (node ?? rule).targets;
  if (request.op === 'target_add') { targets.push({ index: targets.length + 1, group: '', preset: state.game === 'Rise' ? '日常' : '' }); return; }
  if (request.op === 'target_delete') { targets.splice(request.target! - 1, 1); targets.forEach((target, index) => { target.index = index + 1; }); return; }
  const target = targets[request.target! - 1];
  if (request.field === 'group') { target.group = String(request.value); target.preset = ''; }
  else target.preset = String(request.value);
}
(window as Window & { reffNativeCall?: (method: string, params: Record<string, unknown>) => Promise<unknown> }).reffNativeCall = async (method, params) => {
  if (method === 'ui.status') return { ready: true, epoch: 1 };
  if (method === 'ui.layout.set') { layouts.push(params); renderStatus(); return { padding: 0, override: 0, defaultPadding: 24 }; }
  if (method === 'ui.preview.capabilities') return { version: 1, layoutProtocol: new URLSearchParams(location.search).has('legacy-preview') ? undefined : 2, maxSlots: 4, composition: 'underlay-alpha', color: 'sdr-unorm8' };
  if (method === 'ui.preview.register') { previewRegistrations++; renderStatus(); return { pageId: 'avm-preview-fixture' }; }
  if (method === 'ui.preview.remove') { previewRemovals++; renderStatus(); return {}; }
  if (method === 'monkeysama.avm.preview') {
    previewCalls.push(params); if (previewCalls.length > 50) previewCalls.shift(); renderStatus();
    return { ...state.preview, status: params.visible ? state.preview?.status : 'preview_disabled' };
  }
  if (method === 'monkeysama.avm.action' && params.kind === 'material-params' && paletteFixture) {
    const entry = { ...params, resolved: false };
    paletteReads.push(entry); renderStatus();
    const { bodyId, part, material } = params;
    const parameters = state.bodyId === bodyId && material !== 'body_lining' ? [
      { name: 'BaseColor', type: 'float4', value: [mdfBakedX ?? 0.4, 0.5, 0.6, 1],
        meaning: { label: { zh: '底色', en: 'Base colour' }, components: [
          { component: 'w', label: { zh: '不透明度', en: 'Opacity' }, note: { zh: '乘以透明遮罩', en: 'Multiplies the alpha mask' } },
        ] },
        ...(paletteSourceFixture && material === 'body_leather' ? {
          sources: Object.fromEntries(['x','y','z'].map(key => [key, { group: '身体颜色', preset: '黑 A' }])),
        } : {}) },
      { name: 'Roughness', type: 'float', value: 0.3, meaning: {
        group: { zh: '表面', en: 'Surface' }, label: { zh: '粗糙度', en: 'Roughness' },
        note: { zh: '粗糙度 = Roughness × NRRO.R。', en: 'Roughness = Roughness × NRRO.R.' }, min: 0, max: 1 } },
      { name: 'EmissiveIntensity', type: 'float', value: 1, meaning: {
        label: { zh: '自发光强度', en: 'Emission strength' }, groupNote: { zh: '亮度倍率', en: 'Brightness multiplier' },
        options: [{ value: 0, label: { zh: '关闭发光', en: 'Disable glow' } }] } },
    ] : null;
    const delay = slowPaletteRead ? 1200 : 80; slowPaletteRead = false;
    await wait(delay);
    entry.resolved = true; renderStatus();
    return { bodyId, part, material, params: parameters,
      profile: { profiles: [{ id: 'wilds_common', label: { zh: '荒野通用参数', en: 'Wilds shared parameters' } }] },
      ...(mdfFixture && params.materialEditing === true ? { mdf: { status: 'ok', path: mdfPath } } : {}) };
  }
  if (!['monkeysama.avm.snapshot', 'monkeysama.avm.action', 'monkeysama.avm.documentation', 'monkeysama.avm.imports'].includes(method)) throw new Error(`Fixture: unknown method ${method}`);
  active += 1; peak = Math.max(active, peak);
  try {
    if (method === 'monkeysama.avm.documentation') {
      documents.push({ game: state.game, language: state.language }); renderStatus();
      const value = documentationFor(state.game, state.language);
      const delay = slowNextDocumentation ? 1400 : 120; slowNextDocumentation = false;
      await wait(delay);
      if (failNextDocumentation) { failNextDocumentation = false; throw new Error('测试：帮助读取失败'); }
      return value;
    }
    if (method === 'monkeysama.avm.imports') {
      imports.push({ bodyId: state.bodyId, weapon: state.weapon }); renderStatus();
      const value = { bodyId: state.bodyId, files: emptyImports ? {} : importFiles.filter(file => state.weapon || !file.name.startsWith('wp')) };
      const delay = slowNextImports ? 1400 : 120; slowNextImports = false;
      await wait(delay);
      if (failNextImports) { failNextImports = false; throw new Error('测试：无法读取配置目录'); }
      return structuredClone(value);
    }
    await wait();
    if (method === 'monkeysama.avm.snapshot') {
      polls += 1;
      if (emptyTables) return { ...structuredClone(state), bodyId: '', groups: null, presets: {}, parts: null, pending: null, conditions: null };
      const value = snapshot(params?.materialEditing === true);
      if (omitNextMdfStatus) {
        omitNextMdfStatus = false;
        delete value.mdfBackups;
      }
      return value;
    }
    calls.push(params);
    if (failNext) { failNext = false; throw new Error('测试：保存失败，名称已保留'); }
    const kind = params.kind as string;
    if (!['theme', 'mode', 'setting'].includes(kind) && params.bodyId !== state.bodyId) throw new Error('装备已变化，请重试');
    if (mdfFixture && kind === 'material-mdf-plan') {
      if (!params.materialEditing) throw new Error('需要编辑模式');
      return { path: mdfPath, keys: mdfKeys };
    }
    if (mdfFixture && (kind === 'material-mdf-save' || kind === 'material-export' || kind === 'material-mdf-restore')) {
      if (kind === 'material-mdf-restore') {
        if (!mdfChanged || params.path !== mdfPath) throw new Error('没有 MDF 备份');
        if (incompatibleMdfLayout) {
          incompatibleMdfLayout = false;
          throw new Error('MDF 布局不一致，已停止还原（cloth 的参数 Roughness 类型不同）');
        }
        mdfChanged = false;
      } else {
        if (!params.materialEditing) throw new Error('需要编辑模式');
        if (kind === 'material-export' && params.presetVersion !== 4 && params.presetVersion !== 5) throw new Error('JSON 格式无效');
        if (kind === 'material-mdf-save') {
          if (params.path !== mdfPath || JSON.stringify(params.keys) !== JSON.stringify(mdfKeys)) throw new Error('目标已变化');
          mdfChanged = true;
          if (mdfClearFixture && params.clearWritten === true) {
            const color = paletteValues.get(paletteKey(state.selectedPreset))?.[String(params.part)]?.[String(params.material)]?.BaseColor;
            if (typeof color === 'object') {
              mdfBakedX = color.x;
              delete color.x;
            }
          }
        }
      }
      return { ...snapshot(params.materialEditing === true),
        mdfResult: kind === 'material-export' ? { path: `MHWILDS/${params.name}.json`, exact: true }
          : { path: mdfPath, cleared: kind === 'material-mdf-save' && params.clearWritten === true ? mdfKeys.length : undefined } };
    }
    if (kind === 'condition') applyCondition(params as unknown as ConditionAction);
    else if (kind === 'material-param' && paletteFixture) {
      if (params.group !== state.group || params.preset !== state.selectedPreset || state.selectionMode) throw new Error('装备或分组已变化');
      const key = paletteKey(String(params.preset));
      const preset = paletteValues.get(key) ?? {};
      paletteValues.set(key, preset);
      const material = (preset[String(params.part)] ??= {})[String(params.material)] ??= {};
      const param = String(params.param);
      const before = structuredClone(material[param]);
      if (params.component) {
        const component = params.component as PaletteComponent;
        const current = material[param];
        const vector = typeof current === 'object' ? current : {};
        if (typeof params.value === 'number') vector[component] = params.value;
        else delete vector[component];
        if (Object.keys(vector).length) material[param] = vector;
        else delete material[param];
      } else if (typeof params.value === 'number') material[param] = params.value;
      else if (typeof params.value === 'object' && params.value) {
        const current = material[param];
        material[param] = { ...(typeof current === 'object' ? current : {}), ...params.value };
      } else delete material[param];
      if (JSON.stringify(before) !== JSON.stringify(material[param])) history().push({ material, param, before });
    }
    else if (kind === 'material-undo' && paletteFixture) {
      if (params.group !== state.group || params.preset !== state.selectedPreset || state.selectionMode) throw new Error('预设已变化');
      const step = history().pop();
      if (step) {
        if (step.before === undefined) delete step.material[step.param];
        else step.material[step.param] = step.before;
      }
    }
    else if (kind === 'shape-tools' && shapeKeyFixture) {
      if (params.op === 'reset') freeValues.clear();
    }
    else if ((kind === 'shape-value' || kind === 'shape-preview') && shapeKeyFixture) {
      if (state.weapon || params.group !== state.group || params.preset !== state.selectedPreset) throw new Error('装备或分组已变化');
      if (kind === 'shape-value') {
        const id = freeId(String(params.name));
        if (params.value === undefined) freeValues.delete(id);
        else freeValues.set(id, Number(params.value));
      }
    }
    else if (kind === 'shape-key' && shapeKeyFixture) {
      if (state.weapon || params.group !== state.group || params.preset !== state.selectedPreset) throw new Error('装备或分组已变化');
      const group = String(params.keyGroup);
      if (params.option === undefined) presetShapeKeyValues().delete(group);
      else presetShapeKeyValues().set(group, params.option as ShapeKeyOption);
    }
    else if (kind === 'theme') state.theme = params.value as Snapshot['theme'];
    else if (kind === 'setting') {
      const field = state.settings!.sections.flatMap(section => section.fields).find(field => field.id === params.id);
      if (!field || field.disabled) throw new Error(field?.reason ?? '设置不存在');
      const section = state.settings!.sections.find(section => section.fields.includes(field))!;
      if (section.scope === 'equipment' && (!state.bodyId || state.weapon || params.bodyId !== state.bodyId)) throw new Error('当前装备不支持该设置');
      if (field.id === 'portrait_camera.reset') {
        const defaults = { distance: 2.8, horizontal: 0, vertical: 0, light_intensity: 1, refresh_fps: 30 };
        for (const [key, value] of Object.entries(defaults)) section.fields.find(item => item.id === 'portrait_camera.' + key)!.value = value;
      } else if (field.id === 'ground_clipping_reset') {
        section.fields.find(item => item.id === 'ground_clipping_enabled')!.value = true;
        section.fields.find(item => item.id === 'ground_clipping_height_cm')!.value = 0;
      } else field.value = params.value as typeof field.value;
      if (field.id === 'reff_scale_with_panel') scalePreferences.set(state.game + ':' + state.theme, field.value === true);
      if (field.id === 'language') state.language = field.value === 'en' ? 'en-US' : 'zh-CN';
      if (field.id === 'portrait_enabled' && state.preview) state.preview.enabled = field.value === true;
      if (field.id === 'dissolve_mode') section.fields.find(item => item.id === 'dissolve_style')!.disabled = field.value !== 'universal';
      if (field.id === 'dissolve_style' && params.reply === 'ack' && !new URLSearchParams(location.search).has('legacy-reply')) return { saved: true };
    } else if (kind === 'reorder-group' || kind === 'reorder-preset') {
      const direct = params.target !== undefined;
      const items: Array<Snapshot['groups'][number] | Snapshot['presets'][number]> = kind === 'reorder-group'
        ? state.groups.filter(item => item.name !== '' && (!direct || !item.global)) : state.presets;
      const index = items.findIndex(item => item.name === params.name);
      if (direct && (params.group !== state.group || params.weapon !== state.weapon)) throw new Error('装备或分组已变化');
      const target = direct ? items.findIndex(item => item.name === params.target) : index + Number(params.offset);
      const destination = direct ? target + (params.after ? 1 : 0) - (index < target ? 1 : 0) : target;
      if (index < 0 || target < 0 || target >= items.length || destination < 0 || destination >= items.length) throw new Error('无法移动该项');
      if (params.target !== params.name) items.splice(destination, 0, items.splice(index, 1)[0]);
      if (kind === 'reorder-group') state.groups = [state.groups.find(item => item.name === '')!, ...(direct ? state.groups.filter(item => item.global) : []), ...(items as Snapshot['groups'])];
    }
    else if (kind === 'mode') { state.weapon = !!params.weapon; state.bodyId = state.weapon ? 'wp00_000_0000' : initial.bodyId; }
    else if (kind === 'group') {
      state.group = String(params.name);
      if (paletteSourceFixture && params.editPreset === '黑 A') {
        state.presets = [{ name: '黑 A', default: true, active: true }];
        state.selectedPreset = '黑 A';
      } else state.selectedPreset = '';
    }
    else if (kind === 'preset' || kind === 'save') {
      const name = String(params.name);
      if (!state.presets.some(item => item.name === name)) state.presets.push({ name, active: false, default: false });
      state.selectedPreset = name; state.presets.forEach(item => { item.active = item.name === name; });
    } else if (kind === 'default') state.presets.forEach(item => { item.default = item.name === params.name; });
    else if (kind === 'delete-preset') { state.presets = state.presets.filter(item => item.name !== params.name); state.selectedPreset = ''; }
    else if (kind === 'delete-group') { shapeOnlyGroups.delete(String(params.name)); state.groups = state.groups.filter(item => item.name !== params.name); state.group = ''; }
    else if (kind === 'preset-key') {
      state.presets.find(item => item.name === params.name)!.hotkey = Number(params.key);
    }
    else if (kind === 'create-group') {
      if (!state.selectionMode) throw new Error('请先进入选择分组材质模式');
      const name = String(params.name);
      if (!Object.values(state.pending).some(part => Object.values(part).some(Boolean))) {
        if (state.weapon || !stagedKeys.size) throw new Error('请选择成员');
        shapeOnlyGroups.add(name);
      } else shapeOnlyGroups.delete(name);
      if (!state.weapon) members.set(name, {materials: state.pending, keys: [...stagedKeys]});
      if (!editingGroup) {
        state.groups.push({ name, label: name, global: !!params.global });
        state.selectedPreset = '';
        state.presets = [];
      }
      state.group = name; state.selectionMode = false; state.selectionGlobal = false; state.pending = {};
      editingGroup = undefined; stagedKeys.clear();
    }
    else if (kind === 'selection' || kind === 'edit-members') {
      editingGroup = kind === 'edit-members' ? state.group : undefined;
      const selected = editingGroup ? members.get(editingGroup) : undefined;
      state.selectionMode = !!editingGroup || !!params.enabled;
      state.selectionGlobal = !!editingGroup && !!state.groups.find(group => group.name === editingGroup)?.global;
      state.pending = structuredClone(selected?.materials ?? {});
      stagedKeys.clear(); selected?.keys.forEach(name => stagedKeys.add(name));
    }
    else if (kind === 'select-shape') {
      if (params.enabled) stagedKeys.add(String(params.name));
      else stagedKeys.delete(String(params.name));
    }
    else if (kind === 'remove-member') delete state.pending[String(params.part)][String(params.name)];
    else if (kind === 'selection-global') {
      state.selectionGlobal = !!params.enabled;
      if (!state.selectionGlobal) {
        for (const part of state.parts) {
          const pending = state.pending[String(part.index)];
          if (!pending) continue;
          for (const material of part.materials) if (material.owner) delete pending[material.name];
        }
      }
    }
    else if (kind === 'mesh') { const part = state.parts.find(item => item.index === params.part); if (part) part.enabled = !!params.enabled; }
    else if (kind === 'material' || kind === 'select-material' || kind === 'materials') {
      if (kind === 'materials' && (params.group !== state.group || params.selectionMode !== state.selectionMode)) throw new Error('分组或选择模式已变化');
      const selecting = kind === 'select-material' || (kind === 'materials' && state.selectionMode);
      const changes = kind === 'materials' ? params.changes as Record<string, boolean> : { [String(params.name)]: !!params.enabled };
      const part = state.parts.find(item => item.index === params.part);
      const projected = snapshot().parts.find(item => item.index === params.part);
      for (const [name, enabled] of Object.entries(changes)) {
        const material = projected?.materials.find(item => item.name === name);
        if (!material || (material.editable === false && (!selecting || enabled))) throw new Error('材质不属于当前分组');
        if (selecting) {
          const pending = state.pending[String(params.part)] ??= {};
          if (enabled) pending[name] = true;
          else delete pending[name];
        } else {
          part!.materials.find(item => item.name === name)!.enabled = enabled;
        }
      }
    }
    else if (kind === 'restore') { state.backupPending = false; state.parts.forEach(part => { part.enabled = true; part.materials.forEach(material => { material.enabled = true; }); }); }
    else if (kind === 'dismiss-backup') state.backupPending = false;
    else if (kind === 'find' && workspaceFixture) {
      const name = '找到的预设';
      state.presets = [{ name, default: true, active: true }];
      state.selectedPreset = name;
      state.conditions!.targets[0].presets = [name];
    }
    else if (kind === 'import-preset') {
      if (!state.canImport || !importFiles.some(file => file.path === params.path)) throw new Error('无法导入该文件');
      state.group = ''; state.groups = [{ name: '', label: 'Main presets', global: false }];
      state.presets = [{ name: 'Imported preset', default: true, active: true }]; state.selectedPreset = 'Imported preset';
      state.backupPending = false;
    }
    return snapshot(params?.materialEditing === true);
  } finally { active -= 1; renderStatus(); }
};
window.addEventListener('message', event => {
  if (event.data?.type === 'reff:request') window.postMessage({ type: 'reff:response', id: event.data.id, ok: true, result: {} }, '*');
});

if (new URLSearchParams(location.search).has('controls')) {
  const toolbar = document.querySelector<HTMLDivElement>('#fixture-controls')!;
  toolbar.style.cssText = 'padding:8px;display:flex;gap:8px;flex-wrap:wrap;background:#ddd;color:#111;font:12px sans-serif';
  const add = (name: string, action: () => void) => { const button = document.createElement('button'); button.textContent = name; button.onclick = action; toolbar.append(button); };
  add('Fail next action', () => { failNext = true; });
  if (paletteFixture) add('Slow next palette', () => { slowPaletteRead = true; });
  if (mdfFixture) add('Skip next MDF status', () => { omitNextMdfStatus = true; });
  if (mdfFixture) add('Incompatible MDF layout', () => { incompatibleMdfLayout = true; });
  add('Backup pending', () => { state.backupPending = true; });
  add('Other equipment', () => { state.bodyId = 'ch03_002_0000'; });
  if (workspaceFixture) {
    add('Preset hotkey', () => {
      const target = state.presets.find(item => item.hotkey === 1);
      if (!target) return;
      state.selectedPreset = target.name;
      state.presets.forEach(item => { item.active = item === target; });
    });
    add('Empty current group', () => {
      state.presets = []; state.selectedPreset = '';
      state.conditions!.targets.find(target => target.name === state.group)!.presets = [];
    });
    add('Equipment without presets', () => {
      state.bodyId = state.weapon ? 'wp00_001_0000' : 'ch03_002_0000';
      state.group = ''; state.presets = []; state.selectedPreset = '';
      state.conditions!.targets.forEach(target => { target.presets = []; });
    });
  }
  add('Fail next help', () => { failNextDocumentation = true; });
  add('Slow next help', () => { slowNextDocumentation = true; });
  add('Fail next imports', () => { failNextImports = true; });
  add('Slow next imports', () => { slowNextImports = true; });
  add('Empty import list', () => { emptyImports = !emptyImports; });
  add('No character', () => { state.bodyId = ''; });
  add('Restore character', () => { state.bodyId = initial.bodyId; });
  add('Empty Lua tables', () => { emptyTables = !emptyTables; });
  add('English / Rise', () => { state.language = 'en-US'; state.game = 'Rise'; state.canImport = true; state.conditions = riseConditions(); state.settings = settingsFor('Rise'); });
  add('Chinese / Wilds', () => { state.language = 'zh-CN'; state.game = 'Wilds'; state.canImport = false; state.conditions = wildsConditions(); state.settings = settingsFor('Wilds'); });
  add('English only', () => { state.language = 'en-US'; });
  add('Chinese only', () => { state.language = 'zh-CN'; });
  if (layoutFixture) add('Long English labels', () => {
    state.language = 'en-US';
    state.groups[1].label = 'Underwear and inner lining';
    state.presets[0].name = 'Hide the selected equipment materials';
    state.parts.forEach((part, index) => { part.label = part.label.replace(/^[^[]+/, ['Head armor ', 'Body and inner lining ', 'Arm equipment ', 'Waist decorations ', 'Leg armor ', 'Slinger attachment '][index]); });
  });
  add('Rise only', () => { state.game = 'Rise'; state.canImport = true; state.conditions = riseConditions(); state.settings = settingsFor('Rise'); });
  add('Preview unavailable', () => { if (state.preview) state.preview.available = false; state.settings!.sections.find(section => section.id === 'preview')?.fields.forEach(field => { field.disabled = true; field.reason = '预览模块未加载'; }); });
  add('Preview awaiting compositor', () => { if (state.preview) state.preview.status = 'preview_compositor_waiting'; });
  add('Preview drawn', () => { if (state.preview) state.preview.status = 'preview_live'; });
  add('Condition warning', () => { state.conditions!.definitions[0].warning = '生命值模块尚未初始化'; });
  add('REFF amber', () => window.postMessage({ type: 'reff:preferences', preferences: { language: 'zh-CN', appearance: { preset: 'amber', accent: '#f1ba68', background: '#201c17', surface: '#2b251d', backgroundOpacity: .94, cornerRadius: 6, surfaceBlur: 8, textScale: 1 } } }, '*'));
  add('REFF violet / 140%', () => window.postMessage({ type: 'reff:preferences', preferences: { language: 'zh-CN', appearance: { preset: 'violet', accent: '#c8a0ef', background: '#1b1823', surface: '#272031', backgroundOpacity: .94, cornerRadius: 6, surfaceBlur: 8, textScale: 1.4 } } }, '*'));
  status = document.createElement('output'); status.style.cssText = 'flex-basis:100%;max-height:60px;overflow:auto'; toolbar.append(status); renderStatus();
}
void import('../src/main');
