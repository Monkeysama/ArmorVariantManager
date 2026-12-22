export type PanelTheme = 'custom' | 'reff' | 'white' | 'black' | 'glass';
export interface Material { name: string; enabled: boolean; hidden: boolean; groups: string[]; owner?: string; editable?: boolean }
export interface Part { index: number; label: string; available: boolean; enabled: boolean; meshLocked: boolean; materials: Material[] }
export interface ConditionTarget { index: number; group: string; preset: string }
export interface ConditionNode { index: number; duration: number; targets: ConditionTarget[] }
export interface ConditionRule {
  index: number; label: string; targets: ConditionTarget[]; chain_nodes?: ConditionNode[];
  [key: string]: boolean | number | string | ConditionTarget[] | ConditionNode[] | undefined;
}
export type ConditionField = {
  key: string; label: string; enabledBy?: string;
  min?: number; max?: number; step?: number; sliderMax?: number; modes?: number[]; options?: { value: number | string; label: string }[];
} & ({ kind: 'boolean'; default: boolean } | { kind: 'number' | 'select'; default: number | string });
export interface ConditionDefinition {
  id: string; label: string; enabled: boolean; priority: number; fields: ConditionField[];
  canAdd: boolean; canRemove: boolean; rules: ConditionRule[]; stateLabel?: string; warning?: string;
}
export interface Conditions {
  enabled: boolean; canEnable: boolean; parallel: boolean; selected: string;
  definitions: ConditionDefinition[]; targets: { name: string; label: string; global: boolean; presets: string[] }[];
  canTestHp?: boolean; canTestDamage?: boolean;
}
export type SettingValue = boolean | number | string;
export interface SettingField {
  id: string; label: string; description?: string; type: 'boolean' | 'number' | 'select' | 'action'; value?: SettingValue;
  min?: number; max?: number; step?: number; options?: { value: string | number; label: string }[];
  disabled?: boolean; reason?: string;
}
export interface SettingsSection {
  id: string; label: string; description?: string; scope: 'global' | 'equipment'; fields: SettingField[];
}
export interface Settings { sections: SettingsSection[] }
export interface DocumentationEntry { title: string; groupTitle?: string; paragraphs: string[] }
export interface DocumentationSection { id: string; title: string; heading?: string; entries: DocumentationEntry[] }
export interface Documentation { sections: DocumentationSection[] }
export interface ImportFile { path: string; name: string }
export interface Imports { bodyId: string; files: ImportFile[] }
export type PaletteComponent = 'x' | 'y' | 'z' | 'w';
export type PaletteValue = number | Partial<Record<PaletteComponent, number>>;
export type PaletteValues = Record<string, PaletteValue>;
export interface PaletteSource { group: string; preset: string }
export interface LocalizedText { zh?: string; en?: string }
export interface PaletteMeaning {
  label?: LocalizedText; group?: LocalizedText; section?: LocalizedText; note?: LocalizedText; groupNote?: LocalizedText;
  tier?: string; min?: number; max?: number;
  components?: { component: string; label?: LocalizedText; note?: LocalizedText }[];
  options?: { value: number | string; label?: LocalizedText }[];
}
export interface PaletteProfileInfo { profiles?: { id: string; label?: LocalizedText }[]; borrowed?: boolean; errors?: string[] }
export interface PaletteParameter {
  name: string; type: 'float' | 'float4'; value?: number | number[]; original?: number | number[];
  restored?: true | Partial<Record<PaletteComponent, number>>;
  sources?: Partial<Record<'scalar' | PaletteComponent, PaletteSource>>;
  meaning?: PaletteMeaning;
}
export interface PaletteTarget { bodyId: string; part: number; material: string }
export interface PaletteParameters extends PaletteTarget {
  params: PaletteParameter[]; reason?: string; mdf?: MdfStatus; profile?: PaletteProfileInfo;
}
export interface MdfStatus { status: 'ok' | 'none' | 'plugin' | 'packed'; path?: string; reason?: string }
export interface MdfPlan { path: string; keys: string[] }
export type MdfSelection = PaletteTarget & { preset: string; group: string };
export interface PaletteSnapshot {
  editable: boolean;
  undoCount?: number;
  presets: Record<string, Record<string, Record<string, PaletteValues>>> | null;
}
export interface Preview { available: boolean; enabled: boolean; status: string; error?: string }
export type ShapeKeyOption = string | 0;
export interface ShapeKeyRow { name: string; available: boolean; options: string[]; option?: ShapeKeyOption }
export interface ShapeSculpt { name: string; folder?: string }
export interface ShapeTiming { mode: 'instant' | 'fade' | 'dissolve'; enter: number; exit: number; curve: 'linear' | 'smooth' | 'in' | 'out' | 'step' }
export interface ShapeSource { group: string; preset: string }
export interface ShapeChannel {
  rawName?: string;
  label?: string; note?: string; category?: 'face' | 'expression' | 'body' | 'clothing' | 'other';
  name: string; parts: string[]; value?: number; saved?: number;
  expression?: boolean; blocked?: string; problem?: string; owner?: string; selected?: boolean; reclaimed?: boolean;
}
export type ShapePreview = (params: { name: string; value: number; bodyId: string; group: string; preset: string }) => Promise<void>;
export interface ShapeKeyEditor {
  working?: boolean; editingGroup?: string;
  sculpts?: ShapeSculpt[]; sculpt?: ShapeSculpt; timing?: ShapeTiming; sources?: ShapeSource[];
  shapeOnly?: boolean; legacyOnly?: boolean; hasChannels?: boolean; channels?: ShapeChannel[]; channelError?: string; available: boolean; editable: boolean; rows: ShapeKeyRow[]; blockedBy?: string; failure?: string }
export interface Snapshot {
  game: 'Wilds' | 'Rise'; version: string; bodyId: string; weapon: boolean; suspended: boolean;
  gameDisplayHeight?: number;
  backupPending: boolean; canImport: boolean;
  groups: { name: string; label: string; global: boolean }[]; group: string;
  presets: { name: string; default: boolean; hotkey?: number; active: boolean }[]; selectedPreset: string;
  parts: Part[]; theme: PanelTheme; language: string; selectionMode: boolean; selectionGlobal: boolean;
  pending: Record<string, Record<string, boolean>>;
  conditions: Conditions | null;
  settings?: Settings;
  preview?: Preview;
  shapeKeys?: ShapeKeyEditor;
  palette?: PaletteSnapshot;
  materialEditing?: boolean;
  mdfBackups?: string[];
  mdfResult?: { path: string; exact?: boolean; reason?: string; cleared?: number };
}
export interface ConditionAction {
  kind: 'condition';
  op: 'parallel' | 'select' | 'enabled' | 'setting' | 'rule_add' | 'rule_delete' | 'rule_set'
    | 'target_add' | 'target_delete' | 'target_set' | 'chain_add' | 'chain_delete' | 'chain_set' | 'test_hp' | 'test_damage';
  condition?: string; rule?: number; node?: number; target?: number; field?: string; value?: boolean | number | string;
}
export type PaletteAction =
  | ({ kind: 'material-param'; preset: string; group: string; param: string; value?: PaletteValue } & PaletteTarget)
  | { kind: 'material-undo'; preset: string; group: string; bodyId: string }
  | ({ kind: 'material-export'; name: string; presetVersion: 4 | 5 } & MdfSelection)
  | ({ kind: 'material-mdf-save'; clearWritten?: boolean } & MdfSelection & MdfPlan);

export type Action =
  | ConditionAction
  | PaletteAction
  | { kind: 'mode'; weapon: boolean }
  | { kind: 'theme'; value: PanelTheme }
  | { kind: 'setting'; id: string; value?: SettingValue }
  | { kind: 'shape-tools'; group: string; preset: string; op: 'copy' | 'reset' | 'timing' | 'sculpt';
      sourceGroup?: string; sourcePreset?: string; sculpt?: ShapeSculpt; timing?: ShapeTiming }
  | { kind: 'preset-key'; group: string; name: string; key: number }
  | { kind: 'shape-value'; preset: string; group: string; name: string; value?: number }
  | { kind: 'shape-key'; preset: string; group: string; keyGroup: string; option?: ShapeKeyOption }
  | { kind: 'reorder-preset' | 'reorder-group'; name: string; offset: -1 | 1 }
  | { kind: 'reorder-preset' | 'reorder-group'; name: string; target: string; after: boolean; group: string; weapon: boolean }
  | { kind: 'group'; name: string; editPreset?: string }
  | { kind: 'preset' | 'delete-preset' | 'default' | 'delete-group'; name: string }
  | { kind: 'save'; name: string; group: string; preset: string }
  | { kind: 'edit-members'; group: string }
  | { kind: 'select-shape'; group: string; name: string; enabled: boolean }
  | { kind: 'remove-member'; group: string; name: string; part: string }
  | { kind: 'create-group'; name: string; global: boolean; editing?: string }
  | { kind: 'mesh'; part: number; enabled: boolean }
  | { kind: 'material' | 'select-material'; part: number; name: string; enabled: boolean }
  | { kind: 'materials'; part: number; group: string; selectionMode: boolean; changes: Record<string, boolean> }
  | { kind: 'selection' | 'selection-global'; enabled: boolean }
  | { kind: 'import-preset'; path: string }
  | { kind: 'material-mdf-restore'; bodyId: string; path: string; weapon: boolean }
  | { kind: 'find' | 'restore' | 'dismiss-backup' };
export type Perform = (action: Action) => Promise<boolean>;
