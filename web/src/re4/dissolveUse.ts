import type { Re4Translate } from './i18n';
import type { Re4Snapshot } from './types';

// 单独指定了溶解预设的地方，按预设归拢；同一组的选项合成一条，整组都用它时只写「全部」。
// 对应 Lua 独立面板 Panel/PageDissolve.lua 的 preset_uses
export interface DissolveUse { preset: string; count: number; parts: string[]; only: string }

type Item = { name: string; label?: string; dissolve?: string };
const list = <T,>(v: T[] | undefined): T[] => Array.isArray(v) ? v : [];   // Lua 空表可能编码成 {}

export function dissolveUses(s: Pick<Re4Snapshot, 'base' | 'groups' | 'states'>, order: string[], t: Re4Translate): DissolveUse[] {
  const uses = new Map<string, DissolveUse>();
  const add = (title: string, items: Item[]) => {
    const by = new Map<string, string[]>();
    for (const o of items) if (o.dissolve) by.set(o.dissolve, [...(by.get(o.dissolve) ?? []), o.label ?? o.name]);
    for (const [preset, names] of by) {
      const use = uses.get(preset) ?? { preset, count: 0, parts: [], only: '' };
      uses.set(preset, use);
      const all = names.length > 1 && names.length === items.length;
      use.count += names.length;
      use.only = title + ' · ' + names[0];
      use.parts.push(all ? t('disUseAll', title) : t('disUseSome', title, names.join(t('disUseSep'))));
    }
  };
  add(t('tabBase'), list(s.base?.presets));
  for (const g of list(s.groups)) add(g.label ?? g.name, list(g.options));
  add(t('tabStates'), list(s.states));
  // 按预设库的顺序；引用的预设已不在库里时排在最后
  const rank = (name: string) => { const i = order.indexOf(name); return i < 0 ? order.length : i; };
  return [...uses.values()].sort((a, b) => rank(a.preset) - rank(b.preset));
}
