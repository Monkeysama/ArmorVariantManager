-- RE4 的 REFF 网页接口:快照 / 操作 / 帮助。只服务 v3 配置(整套造型 + 状态组 + 条件状态 + 预设库);
-- v2 配置在网页上只给"迁移旧配置",ImGui 面板照旧能用 v2。
--
-- 网页只拿到可序列化的数据(字符串、数字、布尔),不传托管对象。改配置一律走 Ops / OpsV3,
-- 和 ImGui 面板同一套语义;存盘与重写由 Main 提供的 commit 完成。
-- 网页维护自己的"当前角色",和 ImGui 面板的选择互不影响;每个操作都带上角色 id,
-- 角色在两次刷新之间变了就拒绝执行,避免改到别人身上。
--
-- 注意:Lua 空表在 JSON 里会变成 null,网页端统一按"缺省"处理。
local Effects = require("ArmorVariantManager_Core.Games.RE4.EffectSettings")
local Motion = require("ArmorVariantManager_Core.Games.RE4.DissolveMotion")
local Ops = require("ArmorVariantManager_Core.Games.RE4.Ops")
local OpsV3 = require("ArmorVariantManager_Core.Games.RE4.OpsV3")
local M3 = require("ArmorVariantManager_Core.Games.RE4.ModelV3")
local Palette = require("ArmorVariantManager_Core.Games.RE4.Palette")
local Mdf2 = require("ArmorVariantManager_Core.Games.RE4.Mdf2")
local MdfReplace = require("ArmorVariantManager_Core.Games.RE4.MdfReplace")
local Dissolve = require("ArmorVariantManager_Core.Games.RE4.Dissolve")
local DissolveStyles = require("ArmorVariantManager_Core.Games.RE4.DissolveStyles")
local SksLink = require("ArmorVariantManager_Core.Games.RE4.SksLink")
-- 默认贴图失效规则;加载失败就不做判断,不影响调色盘本身。
-- RE4:离线材质库生成,按母材质签名认;RE9:由 RE4 的规则合并成一份不分母材质的通用规则(effects_generic)
local profile = require("ArmorVariantManager_Core.Games.RE4.GameProfile")
local is_re9 = profile.re9
local ok_effects, MaterialEffects = pcall(require, is_re9 and "ArmorVariantManager_Core.Games.RE9.MaterialEffects"
    or "ArmorVariantManager_Core.Games.RE4.MaterialEffects")
if profile.name == "Onimusha" then ok_effects = false end
local effects_index = ok_effects and Palette.effects_index(MaterialEffects) or nil
local effects_generic = nil
if ok_effects and type(MaterialEffects) == "table" and type(MaterialEffects.masters) == "table" then
    local m = MaterialEffects.masters[1]
    if type(m) == "table" and m.generic then effects_generic = m end
end
local Bridge = require("ArmorVariantManager_Core.UI.Reff.Bridge")

local Reff = {}

-- 条件在网页下拉框里的分组
local CATEGORY = {
    hp_ratio = "hp", hp_vital = "hp", hp_decreased = "hp", hp_increased = "hp",
    is_crouch = "move", is_walk = "move", is_run = "move", is_quick_turn = "move", is_jumping = "move",
    is_falling = "move", is_landing = "move", is_ladder = "move", is_hook_shot = "move", is_boat = "move",
    is_damaging = "damage", is_upper_body_damage = "damage", is_burning = "damage", is_grappled = "damage", is_jacked = "damage", jack_kind = "damage", invincible_source = "damage", is_dodge_motion = "combat", is_invincible = "damage",
    is_slip_through = "move", is_parent_gimmick = "move", is_crouch_switching = "move",
    last_hit_part = "damage", last_hit_side = "damage",
    is_talk_acting = "other", is_wireless_call = "other", is_event_locked = "other", is_restriction_all = "other",
    is_body_draw_off = "other", chapter = "other", stage_id = "other",
    is_run_start = "move", is_run_loop = "move", is_run_turn = "move", is_idle = "move",
    is_wounded = "damage", dead_type = "damage", is_paused = "other",
    has_armor_mesh = "other", armor_durability = "other",
}

-- deps(都由 Main.start 提供):
--   version, global_config, save_global_settings, T
--   targets()                      -> Targets.collect()
--   groups(targets)                -> collect_character_groups
--   pick_group(groups, order, id)  -> pick_character_group
--   resolve_key(target), cfg_key(id), register_kind(id), load_config(id, source, allow_kin)
--   commit(id, changed, reapply), reset_ui_state(), request_reapply()
--   char_display(char), target_label(target), slot_label(slot), visible_slots(source)
--   TransformManager, Registry, Utils, documentation
--   snapshot_before_destructive, has_backup, has_onload_backup, restore_backup, restore_onload_backup,
--   start_preview, get_preview
--   preview(可选):Portrait.connect 的网页接口 { snapshot(), action(request) }
--   v3:migrate_to_v3, preset_view, dismiss_preset_hint, apply_preset, save_current_as_preset,
--      update_source_preset, restore_autosave, promote_autosave, preset_lib, new_blank_config
--   调色:palette_profiles, palette_masters, palette_profile_errors, palette_dump, all_meshes, forget_palette
function Reff.new(deps)
    local controller = {}
    local selected = nil
    local scale_view  -- 只在展开模型调整时传骨骼列表，按当前角色隔离
    local notice = nil     -- 一次性提示(迁移结果之类),随下一份快照交给网页
    local T, TM, Registry, Utils = deps.T, deps.TransformManager, deps.Registry, deps.Utils

    -- 调色盘:只有网页开着调色页时快照才带 palette(参数多,不必每次都读)。
    -- palette_sel = 网页选中的材质键("slot/材质"),只给它们读当前值;
    -- palette_cache[mesh|序号] = { name, has = {参数 = 类型}, main, addons, missing },mesh 换实例就是新键
    local palette_open, palette_sel, palette_cache = false, {}, {}
    -- 换图和恢复不改变 MDF 路径。只在成功写回后让这一个材质重新识别贴图。
    function controller.texture_changed(mesh, j)
        palette_cache[tostring(mesh) .. "|" .. j] = nil
    end
    local palette_dirty = false   -- 拖动中的实时写入还没存盘
    -- 一份调色覆盖表(方案)。scheme = "" / nil 表示「选中的那一份」:初始(mdf2 原值)只读,
    -- create = true 时选着初始就自动新建一个方案并选中,接住这次修改。方案不存在返回 nil
    local function palette_table(cfg, scheme, create)
        if scheme == nil or scheme == "" then
            if create then OpsV3.ensure_palette(cfg, deps.global_config.language == "zh" and "方案" or "Scheme") end
            scheme = cfg.palette_active
        end
        return type(scheme) == "string" and type(cfg.palettes) == "table" and cfg.palettes[scheme] or nil
    end
    -- 调色页编辑的就是选中的那一份:cfg.palette_active(选中就生效),没有 = 初始
    local function selected_scheme(cfg) return cfg.palette_active or "" end

    local function language() return deps.global_config.language == "zh" and "zh" or "en" end

    -- 当前角色 = 网页选中的那一组;没选过或已离场时退回主控。和面板同一套分组。
    local function current()
        local groups, order = deps.groups(deps.targets())
        if #order == 0 then return nil, groups, order end
        local group = deps.pick_group(groups, order, selected)
        selected = group.gid
        local target = group.rep
        local kind_id = group.key or group.gid
        local _, how = deps.resolve_key(target)
        deps.register_kind(kind_id)
        -- 同 apply_target:只有身份认不出来时才允许跨角色认亲
        local config = deps.load_config(kind_id, target.source, how == "legacy")
        return { group = group, target = target, kind_id = kind_id, config = config,
                 context = target.context }, groups, order
    end

    -- 全身预览拍谁:网页选中的那一组的代表模型;没选过或已离场时退回主控(同 current,但不读配置)
    function controller.preview_target(expected)
        local groups, order = deps.groups(deps.targets())
        if #order == 0 then return nil end
        local group = deps.pick_group(groups, order, selected)
        if expected and (not group or group.gid ~= expected) then return nil end
        return group and group.rep or nil
    end

    local function condition_defs(context)
        local out = {}
        for _, def in ipairs(Registry.all()) do
            -- legacy = 被合成条件取代的旧布尔:界面不在下拉框里列(已经在用它的条件照常显示)
            local row = { id = def.id, kind = def.kind, label = T(def.label_key),
                category = def.category or CATEGORY[def.id] or "combat", legacy = def.legacy or nil }
            if def.kind == "number" then row.ops = Registry.NUM_OPS
            elseif def.kind == "enum" then
                row.ops = Registry.ENUM_OPS
                row.options = {}
                for _, o in ipairs(def.options and def.options(context, language()) or {}) do
                    row.options[#row.options + 1] = { value = o.value, label = o.label }
                end
            end
            if context or def.scene then
                local ok, value = pcall(def.get, context)
                if ok and (type(value) == "number" or type(value) == "boolean") then row.value = value end
            end
            out[#out + 1] = row
        end
        return out
    end

    local function result_of(r)
        if not r then return nil end
        return { kind = r.kind, by = r.by }
    end

    -- 显示名(双语,见 ModelV3 的 *_label):和名字一样时不发,界面上没有 label 就显示 name
    local function label_if(name, label) if label ~= name then return label end end

    local function state_row(st, i, v3, context)
        local s = v3.status[i] or { kind = "idle" }
        local t = v3.targets[i] or {}
        local row = { name = st.name, label = label_if(st.name, M3.state_label(st, language())), enabled = st.enabled, exclusive = st.exclusive, logic = st.logic,
            hold = st.hold, fadeIn = st.fade_in, fadeOut = st.fade_out, base = st.base,
            baseResult = result_of(t.base), kind = s.kind, by = s.by, holding = s.holding == true,
            hp = st.hp and { upper = st.hp.upper, lower = st.hp.lower, invert = st.hp.invert } or nil,
            targets = {}, conditions = {}, palette = st.palette, paletteResult = result_of(t.palette),
            dissolve = st.dissolve,
            weapons = st.weapons, weaponsResult = result_of(t.weapons) }
        for j, tg in ipairs(st.targets) do
            row.targets[j] = { group = tg.group, option = tg.option, result = result_of(t[j]) }
        end
        for ci, c in ipairs(st.conditions) do
            local def = Registry.get(c.type)
            local cr = { type = tostring(c.type), op = c.op, value = c.value, known = def ~= nil,
                label = def and T(def.label_key) or tostring(c.type) }
            if def and def.kind == "enum" and def.value_label then cr.valueLabel = def.value_label(c.value, language()) end
            if def and (context or def.scene) then cr.met = Registry.eval_condition(c, context) == true end
            row.conditions[ci] = cr
        end
        return row
    end

    local function values_of(preset)
        local out = {}
        for slot, data in pairs(preset or {}) do
            if type(data) == "table" and type(data.materials) == "table" then
                for m, v in pairs(data.materials) do out[M3.key_of(slot, m)] = v == true end
            end
        end
        return out
    end

    -- 整套造型的逐槛位闸门:全部对不上 → mismatch;部分对不上 → partial(列出被跳过的槛位)
    local function base_match(source, preset)
        local usable = TM.usable_slots(source, preset)
        local skipped = {}
        for _, slot in ipairs(Utils.slots(source)) do
            local sd = preset and preset[slot]
            local has_stored = type(sd) == "table" and next(sd.materials or {}) ~= nil
            if has_stored and Utils.get_mesh(source, slot) and not usable[slot] then
                skipped[#skipped + 1] = deps.slot_label(slot)
            end
        end
        if next(usable) == nil then return { status = "mismatch", skipped = skipped } end
        return { status = (#skipped > 0) and "partial" or "ok", skipped = skipped }
    end

    -- 一个材质的识别结果(缓存)。missing = 映射里写了、但这个材质没有或类型不对的参数
    local function palette_info(mesh, j, profiles, resource, path_of)
        local key = tostring(mesh) .. "|" .. j
        local c = palette_cache[key]
        if c and c.resource == resource then return c end
        local name = mesh:call("getMaterialName", j)
        local vars = Palette.read_vars(mesh, j)
        local has = {}
        for n, v in pairs(vars) do has[n] = v.t end
        -- 先认母材质(离线材质库):自动生成的原版母材质映射按它匹配,默认贴图失效也按它判断
        local textures, master = nil, nil
        if effects_index then
            local ok_m = pcall(function()
                if effects_generic then
                    -- RE9:没法列出贴图槽,只按规则里用到、材质上又有对应参数的槽名逐个查
                    textures = Palette.read_textures_by_name(mesh, j, Palette.rule_slots(effects_generic, has))
                    master = effects_generic
                else
                    textures = Palette.read_textures(mesh, j)
                    master = Palette.find_master(effects_index, mesh:call("getMaterialVariableNum", j), textures, path_of, name)
                end
            end)
            if not ok_m then textures, master = nil, nil end
        end
        local main, addons = Palette.match(profiles, has, master and not master.generic and master.id or nil)
        -- 母材质没认出来(改过的原版材质、别的作者的母材质):按参数名借用已有映射的含义
        if not main then main = Palette.fallback(profiles, has, addons) end
        local missing, seen = {}, {}
        local all = {}
        if main then all[1] = main end
        for _, a in ipairs(addons) do all[#all + 1] = a end
        for _, p in ipairs(all) do
            for _, g in ipairs(p.groups) do
                for _, e in ipairs(g.params) do
                    if not seen[e.param] and not Palette.entry_usable(e, has) then seen[e.param] = true; missing[#missing + 1] = e.param end
                end
            end
        end
        local ids = {}
        for _, a in ipairs(addons) do ids[#ids + 1] = a.id end
        -- 哪些参数因为贴图槽绑了默认(null)贴图而改了不生效
        local dead = nil
        if master then
            local ok_d, d = pcall(Palette.ineffective, effects_index, master, textures)
            if ok_d then dead = d end
        end
        c = { name = name, vars = vars, has = has, main = main, addons = ids, addon_list = addons, missing = missing,
              generic = (not main) and Palette.generic(has) or nil, ineffective = dead }
        c.resource = resource
        if main and main.has_slots then c.textures = textures end
        palette_cache[key] = c
        return c
    end

    -- 读到的 float 是 float32 转来的,JSON 里会写成 0.20000000298023224 这种 17 位小数;
    -- 留 3 位有效数字足够显示,快照能小一大截(REFF 单条消息上限 256KB,超了回包被丢,网页只报 TIMEOUT)
    local function compact(x)
        if type(x) ~= "number" or x ~= x then return x end
        return tonumber(string.format("%.3g", x)) or x
    end

    -- 界面会列出的参数:主映射 + 附加映射里的项,没有主映射时是通用兜底的颜色。没列出的参数不用发值
    local function mapped_params(c)
        if c.mapped then return c.mapped end
        local set = {}
        local profiles = { c.main }
        for _, a in ipairs(c.addon_list or {}) do profiles[#profiles + 1] = a end
        for _, prof in ipairs(profiles) do
            for _, g in ipairs(prof.groups or {}) do
                for _, e in ipairs(g.params or {}) do set[e.param] = true end
            end
        end
        for _, name in ipairs(c.generic or {}) do set[name] = true end
        c.mapped = set
        return set
    end
    -- 失效说明:判断灰不灰只要失效的分量;原因(贴图名 + null 贴图路径)只有悬停提示用,只给第一个选中的材质
    local function comps_only(dead)
        if not dead then return nil end
        local out = {}
        for param, d in pairs(dead) do out[param] = { comps = d.comps, why = {} } end
        return out
    end

    local function palette_snapshot(cur)
        local profiles = deps.palette_profiles()
        local source, config = cur.target.source, cur.config
        local scheme = selected_scheme(config)
        local pal = palette_table(config, scheme) or {}
        local out = { materials = {}, profiles = {}, values = {}, overrides = {}, selected = {},
                      errors = deps.palette_profile_errors(), scheme = scheme }
        local used, live, sel, listed, bound = {}, {}, {}, {}, {}
        for _, k in ipairs(palette_sel) do sel[k] = true end
        local first_key = palette_sel[1]
        local common_mmtr, all_shapes = nil, profile.name == "RE4"
        out.replacing = MdfReplace.busy()
        -- 护甲同步身体外观时护甲的调色照抄身体(按材质名),护甲的材质不列出来
        for _, slot in ipairs(deps.visible_slots(source, config.armor_mirrors_body == true)) do
            local mesh = Utils.get_mesh(source, slot)
            -- 「替换 mdf」能不能用:ok / packed(不是松散文件)/ plugin(原生插件太旧)
            local replace = profile.name == "RE4" and mesh and MdfReplace.check(mesh) or nil
            local masters
            local function path_of(name)
                if not masters then masters = deps.palette_masters and deps.palette_masters(mesh) or {} end
                return masters[name]
            end
            local resource = profile.name == "RE4" and Utils.get_material_identity(mesh) or nil
            local ok, count = pcall(function() return mesh and mesh:call("get_MaterialNum") or 0 end)
            for j = 0, (ok and count or 0) - 1 do
                local okc, c = pcall(palette_info, mesh, j, profiles, resource, path_of)
                if okc and type(c.name) == "string" then
                    live[tostring(mesh) .. "|" .. j] = true
                    local key = slot .. "/" .. c.name
                    -- 同名材质(同一 mesh 里重复的名字)只列第一个;写入时也按名字,一起改
                    if not listed[key] then
                        listed[key] = true
                        local ov = (pal[slot] or {})[c.name]
                        local n = 0
                        for _ in pairs(ov or {}) do n = n + 1 end
                        -- 左栏列表只要名字、备注、改了几项;缺的参数、失效说明(按参数列贴图,很占地方)、
                        -- 通用兜底、能否替换 mdf 只有右栏用,只给选中的材质带
                        local chosen = sel[key] == true
                        out.materials[#out.materials + 1] = { key = key, slot = slot, material = c.name,
                            note = M3.note_of(config, slot, c.name, language()), main = c.main and c.main.id or nil, addons = c.addons,
                            missing = chosen and c.missing or nil, generic = chosen and c.generic or nil, overridden = n,
                            ineffective = chosen and (key == first_key and c.ineffective or comps_only(c.ineffective)) or nil,
                            replace = chosen and replace or nil }
                        out.overrides[key] = ov or false
                        if sel[key] then
                            -- 映射只给选中的材质带(界面只按选中的材质列参数),省得每份快照都把所有映射发一遍
                            if c.main then used[c.main.id] = c.main end
                            if #palette_sel == 1 and c.textures then
                                c.bound = c.bound or Palette.bound_groups(c.main.groups, c.textures)
                                bound[c.main.id] = c.bound
                            end
                            for _, a in ipairs(c.addon_list) do used[a.id] = a end
                            out.selected[#out.selected + 1] = key
                            -- 比较完整路径，不能以调色映射或文件名判断。每个选中的部位只查一次。
                            local path = path_of(c.name)
                            if not DissolveStyles.shape_kind(path) then all_shapes = false end
                            if common_mmtr ~= false then
                                if not path or (common_mmtr and common_mmtr:lower() ~= path:lower()) then
                                    common_mmtr = false
                                else
                                    common_mmtr = common_mmtr or path
                                end
                            end
                            -- 当前值叠加上覆盖值:改完到下一帧才真正写进 mesh,直接读会读到旧值,界面就跳回去了
                            local values = {}
                            local mapped = mapped_params(c)
                            for name, var in pairs(c.vars) do if mapped[name] then
                                local v = Palette.read_value(mesh, j, var, name)
                                if type(v) == "table" then for i = 1, 4 do v[i] = compact(v[i]) end else v = compact(v) end
                                local o = ov and ov[name]
                                if type(o) == "number" and var.t == Palette.TYPE_FLOAT then v = o
                                elseif type(o) == "table" and type(v) == "table" then
                                    for k, i in pairs({ x = 1, y = 2, z = 3, w = 4 }) do if type(o[k]) == "number" then v[i] = o[k] end end
                                end
                                values[name] = v
                            end end
                            out.values[key] = values
                        end
                    end
                end
            end
        end
        if common_mmtr and #out.selected == #palette_sel then out.mmtr = common_mmtr end
        for key in pairs(palette_cache) do if not live[key] then palette_cache[key] = nil end end
        for id, p in pairs(used) do
            local groups = bound[id] or p.groups
            -- 兼容混选旧模板。只改快照，不能改共享的内置材质库。
            if id == "re4_dissolve_v2" and not all_shapes then
                groups = {}
                for i, group in ipairs(p.groups) do
                    local copy = {}
                    for k, v in pairs(group) do copy[k] = v end
                    copy.params = {}
                    for j, def in ipairs(group.params) do copy.params[j] = type(def.legacy) == "table" and def.legacy or def end
                    groups[i] = copy
                end
            end
            out.profiles[id] = { id = p.id, label = p.label, addon = p.addon, enums = p.enums, groups = groups, sections = p.sections }
        end
        return out
    end

    local function v3_snapshot(snapshot, cur)
        local context, config, source = cur.context, cur.config, cur.target.source
        snapshot.status = { flags = {} }
        if context or is_re9 then
            if context then snapshot.status.hp = TM.get_character_hp_percent(context) end
            for _, def in ipairs(Registry.visible()) do
                local ok, value = pcall(def.get, context)
                if def.kind == "bool" then
                    if ok and value == true then snapshot.status.flags[#snapshot.status.flags + 1] = T(def.label_key) end
                elseif def.merged and ok and type(value) == "number" and value ~= 0 then
                    snapshot.status.flags[#snapshot.status.flags + 1] = T(def.label_key) .. "：" .. def.value_label(value, language())
                end
            end
        end
        snapshot.conditions = condition_defs(context)
        snapshot.auto = config.conditions.auto
        snapshot.armorMirror = config.armor_mirrors_body == true

        -- 解算一遍拿到各层选择、条件状态结果和最终材质。缓存键单独起一个,不干扰应用循环的变化检测。
        local resolved, _, info = TM.resolve("reff:" .. tostring(cur.target.id), config, context, source)
        local v3 = info.v3

        -- 当前模型各槛位的材质(编辑、作用域、最终材质都按这个列)
        snapshot.slots, snapshot.look = {}, {}
        local scope = Effects.scope(deps.global_config, "dissolve", cur.group.gid)
        local shapes = { total = 0, supported = 0, forward = 0, fx = 0 }
        if profile.name == "RE4" and not palette_open and snapshot.settings.effects then snapshot.settings.effects.shapes = shapes end
        for _, slot in ipairs(deps.visible_slots(source)) do
            local mesh = Utils.get_mesh(source, slot)
            local masters = profile.name == "RE4" and not palette_open and mesh and deps.palette_masters and deps.palette_masters(mesh) or {}
            local row = { id = slot, label = deps.slot_label(slot), materials = {},
                mirrored = slot == "armor" and config.armor_mirrors_body == true }
            local seen = {}
            for _, m in ipairs(Utils.get_material_names(mesh)) do
                if not seen[m] then
                    seen[m] = true
                    -- kind = "group":网格可见性组(Utils.visibility_*),界面单列一段
                    local kind = Utils.Viscon.is_name(m) and "group" or nil
                    local shape = DissolveStyles.shape_kind(masters[m])
                    if not kind and Effects.includes(scope, slot, m, config.armor_mirrors_body) then
                        shapes.total = shapes.total + 1
                        if shape then shapes.supported = shapes.supported + 1 end
                        if DissolveStyles.has_fx(masters[m]) then shapes.fx = shapes.fx + 1 end
                        if shape == "forward" then shapes.forward = shapes.forward + 1 end
                    end
                    row.materials[#row.materials + 1] = { name = m, part = not kind and Motion.part(m) or nil,
                        shapeTest = shape, note = M3.note_of(config, slot, m, language()), kind = kind }
                    local data = resolved[slot]
                    snapshot.look[#snapshot.look + 1] = { slot = slot, material = m, kind = kind,
                        on = not (data and data.materials[m] == false) }
                end
            end
            snapshot.slots[#snapshot.slots + 1] = row
        end

        local base = config.base
        local base_layer = info.layers.base or {}
        snapshot.base = { active = base.active, effective = v3.picks.base, fromState = base_layer.prio, presets = {} }
        for _, name in ipairs(base.order) do
            snapshot.base.presets[#snapshot.base.presets + 1] = { name = name, label = label_if(name, M3.base_label(config, name, language())),
                values = values_of(base.presets[name]),
                match = base_match(source, base.presets[name]), height = (base.heights or {})[name],
                palette = (base.palettes or {})[name], dissolve = (base.dissolves or {})[name], sks = (base.sks or {})[name] }
        end

        snapshot.groups = {}
        for _, g in ipairs(config.groups) do
            local key = M3.layer_key(g.name)
            local multi = M3.is_multi(g)
            local row = { name = g.name, label = label_if(g.name, M3.group_label(g, language())), active = g.active, effective = (not multi) and v3.picks[key] or nil,
                fromState = (not multi) and (info.layers[key] or {}).prio or nil, options = {}, bases = g.bases,
                shown = M3.group_shown_for(g, v3.picks.base), multi = multi, actives = multi and (g.actives or {}) or nil, under = g.under }
            for _, name in ipairs(g.order) do
                local o = { name = name, label = label_if(name, M3.option_label(g, name, language())), values = values_of(g.options[name]), height = (g.heights or {})[name],
                    palette = (g.palettes or {})[name], dissolve = (g.dissolves or {})[name], sks = (g.sks or {})[name] }
                if multi then
                    -- 复选组:每个选项各自的手动开关、这一帧是否生效、被哪个条件状态接管
                    local okey = M3.option_key(g.name, name)
                    o.on = M3.is_on(g, name)
                    o.effective = v3.picks[okey] ~= nil
                    o.fromState = (info.layers[okey] or {}).prio
                    if o.fromState and (row.fromState == nil or o.fromState < row.fromState) then row.fromState = o.fromState end
                end
                row.options[#row.options + 1] = o
                -- 折叠到另一组的单选组里,什么都不改的选项(「跟随整套」)和「（无）」是一回事
                if g.under and not multi and not row.follow and next(o.values) == nil and not (o.height or o.palette or o.dissolve)
                    and next(o.sks or {}) == nil then row.follow = name end
            end
            snapshot.groups[#snapshot.groups + 1] = row
        end

        -- SKS 键组联动:可选的键组(nil = 没装 SKS 1.1+)和这一帧解算出的 { 键组 -> 选项 }
        local ident = cur.target.ident
        snapshot.sks = SksLink.view(ident and ident.head_mesh)
        if snapshot.sks then snapshot.sks.want = M3.sks_of(config, v3.picks) end

        -- 这一帧生效的模型高度(厘米,nil = 不抬高;总开关关掉时也照算,界面上另外标出)
        -- heightSource:来自哪一层("override" / "base" / 状态组名 + 选项名);heightOverride:快速切换页的全局覆盖
        local cm, src = M3.height_of(config, v3.picks)
        snapshot.height, snapshot.heightSource = cm, src
        local o = config.height_override
        snapshot.heightOverride = { enabled = type(o) == "table" and o.enabled == true, cm = type(o) == "table" and o.cm or 0 }

        if profile.name == "RE4" and deps.model_scale then
            local s = {
                values = config.model_scale or {}, min = M3.SCALE_MIN, max = M3.SCALE_MAX,
                offsets = config.model_offset or {}, offsetMin = M3.OFFSET_MIN, offsetMax = M3.OFFSET_MAX,
            }
            snapshot.modelScale = s
            if scale_view == cur.group.gid and snapshot.settings.newFeatures then
                s.open = true
                s.camera = M3.camera_values(config.model_camera)
                s.cameraRanges = M3.CAMERA_RANGES
                local ok, list = pcall(deps.model_scale.catalog, source)
                if ok then
                    s.names, s.depths = list.names, list.depths
                    s.error = deps.model_scale.status(source)
                else
                    s.error = tostring(list)
                end
            end
        end

        -- 调色方案:列表(按 palette_order)、各自被引用几次、这一帧生效的(从下到上,不含编辑预览)
        local schemes = config.palettes or {}
        local used = {}
        local function count(n) if type(n) == "string" then used[n] = (used[n] or 0) + 1 end end
        for _, n in pairs(base.palettes or {}) do count(n) end
        for _, g in ipairs(config.groups) do for _, n in pairs(g.palettes or {}) do count(n) end end
        for _, st in ipairs(config.conditions.states) do count(st.palette) end
        snapshot.palettes = { list = {}, active = M3.palette_layers(config, v3), selected = config.palette_active or "" }
        for _, n in ipairs(config.palette_order or {}) do
            local mats = 0
            for _, ms in pairs(schemes[n] or {}) do for _ in pairs(ms) do mats = mats + 1 end end
            snapshot.palettes.list[#snapshot.palettes.list + 1] = { name = n, label = label_if(n, M3.palette_label(config, n, language())), used = used[n] or 0, materials = mats }
        end

        -- 快捷键(Alt + 数字):全部绑定,按数字排;网页据此在各处显示 / 判断互斥
        snapshot.hotkeys = {}
        for d = 0, 9 do
            local b = (config.hotkeys or {})[tostring(d)]
            if b then
                local row = { digit = d, kind = b.kind, group = b.group, option = b.option, scheme = b.scheme,
                    cycle = M3.hotkey_is_cycle(b), skip = {} }
                for k, n in ipairs(b.skip or {}) do row.skip[k] = n end
                snapshot.hotkeys[#snapshot.hotkeys + 1] = row
            end
        end

        if palette_open then
            local ok, pal = pcall(palette_snapshot, cur)
            snapshot.palette = ok and pal or { error = tostring(pal) }
        end

        snapshot.states = {}
        for i, st in ipairs(config.conditions.states) do snapshot.states[i] = state_row(st, i, v3, context) end

        local preview = deps.get_preview()
        if preview and preview.target_id == cur.target.id then
            if preview.hold then snapshot.solo = true
            else snapshot.locating = { slot = preview.slot, material = preview.mat } end
        end

        local view = deps.preset_view(cur.kind_id, source)
        local p = { current = view.current, dismissed = view.dismissed == true, dirty = view.dirty == true, list = {}, better = {}, autosaves = {} }
        if view.source then p.source = { id = view.source.id, name = deps.preset_lib.label(view.source), own = view.source.source == "user" } end
        for _, r in ipairs(view.presets) do
            -- override:这份是覆盖某个 mod 预设的自己的副本(界面归在模组自带一类,可恢复原版)
            p.list[#p.list + 1] = { id = r.entry.id, name = deps.preset_lib.label(r.entry), source = r.entry.source, match = r.match,
                override = r.entry.override_of ~= nil or nil }
        end
        for _, e in ipairs(view.better) do p.better[#p.better + 1] = { id = e.id, name = deps.preset_lib.label(e) } end
        if view.blanked then p.blanked = true end
        if view.auto then p.auto = deps.preset_lib.label(view.auto) end
        for k, a in ipairs(view.autosaves) do p.autosaves[k] = { name = a.name, time = a.time } end
        snapshot.presets = p
        snapshot.backups = { hasBackup = deps.has_backup(cur.kind_id) == true,
            hasOnload = deps.has_onload_backup(cur.kind_id) == true }
    end

    -- REFF 单条消息上限 256KB:超了 Lua 的回包会被原生端直接丢掉,网页等不到回复只报 TIMEOUT。
    -- 调色页选很多材质时数值最占地方,超了就先只留第一个材质的数值,还超就不带调色数据,并在调色页提示。
    -- 只在装了 REFF 时检查(独立面板不走消息通道)
    local MESSAGE_BUDGET = 240 * 1024
    local function encoded_size(value)
        local ok, s = pcall(json.dump_string, value)
        return ok and type(s) == "string" and #s or 0
    end
    local function fit_message(snapshot)
        local pal = snapshot.palette
        if not pal or not rawget(_G, "reff_native") or type(json) ~= "table" or not json.dump_string then return end
        -- 只选一个材质时远到不了上限;多选才检查,省得每份快照都多编码一次
        if not pal.selected or #pal.selected < 2 then return end
        if encoded_size(snapshot) <= MESSAGE_BUDGET then return end
        local zh = language() == "zh"
        local first = pal.selected and pal.selected[1]
        local keep = {}
        if first then keep[first] = pal.values[first] end
        pal.values = keep
        pal.error = zh and "选中的材质太多，数据超出了界面通信的上限：先只显示第一个材质的数值，批量修改照常生效。少选几个即可恢复"
            or "Too many materials selected for the UI link: only the first one's values are shown; edits still apply to all. Select fewer to restore"
        if encoded_size(snapshot) <= MESSAGE_BUDGET then return end
        snapshot.palette = { error = zh and "调色数据超出了界面通信的上限，请少选几个材质" or "Palette data is too large for the UI link; select fewer materials",
            materials = pal.materials, selected = pal.selected, mmtr = pal.mmtr, scheme = pal.scheme, errors = pal.errors, profiles = {}, values = {}, overrides = pal.overrides }
    end

    function controller.snapshot()
        local g = deps.global_config
        local snapshot = { game = deps.game or "RE4", version = deps.version, language = language(),
            settings = { weaponHideStorage = g.weapon_hide_storage == true,
                uiDissolveEnabled = g.ui_dissolve_enabled ~= false, blockGameMouse = g.block_game_mouse ~= false,
                heightEnabled = g.height_enabled ~= false,
                hitRecordEnabled = g.hit_record_enabled,
                hitDamage = deps.hit_record and { size = g.hit_record_size, strength = g.hit_record_strength,
                    recovery = g.hit_record_recovery, status = deps.hit_record.damage.status() } or nil,
                -- 新版特性:生效值、是否为自动、关掉后是否还有装过的钩子(要 Reset Scripts 才完全卸下)
                newFeatures = deps.features_on == nil or deps.features_on() == true,
                newFeaturesAuto = g.new_features == nil,
                partsOpen = g.parts_open == true,
                extrasInstalled = deps.extras_installed ~= nil and deps.extras_installed() == true,
                uiDissolveTime = tonumber(g.ui_dissolve_time) or 1.0,
                -- 「溶解」页的溶解预设库(全局,见 DissolveStyles):{ default, list = { name, shape, edge }, shapes }
                dissolvePresets = profile.name ~= "Onimusha" and DissolveStyles.presets_view(type(g.dissolve_presets) == "table" and g.dissolve_presets
                    or DissolveStyles.clean_presets({}, nil), language()) or nil,
                previewDistance = tonumber(g.portrait_distance) or 3.0, previewHeight = tonumber(g.portrait_height) or 0.0 },
            -- 别的 mod 注册的溶解效果提供者(EffectProviders.lua);没有就是空表,杂项页不显示这一行
            effectProviders = Dissolve.get_effect_providers(),
            characters = {}, character = "", notice = notice,
            -- RE9 没有的功能(见 Main.lua 里 is_re9 的分支);RE4 不发,网页按全部可用处理
            supports = profile.name ~= "RE4" and { height = false, weaponHide = is_re9, mouseGuard = false, mdfReplace = false } or nil,
            preview = deps.preview and deps.preview.snapshot() or nil }
        notice = nil
        local cur, groups, order = current()
        for _, gid in ipairs(order) do
            local group = groups[gid]
            local row = { id = gid, label = deps.char_display(group.char) or gid,
                configured = group.key ~= nil, targets = {} }
            for _, t in ipairs(group.targets) do row.targets[#row.targets + 1] = deps.target_label(t) end
            snapshot.characters[#snapshot.characters + 1] = row
        end
        snapshot.settings.effects = Effects.view(g, cur and cur.group.gid, language())
        if scale_view and (not cur or cur.group.gid ~= scale_view or not snapshot.settings.newFeatures) then
            scale_view = nil
            deps.model_scale.preview(nil)
        end
        if not cur then return snapshot end
        snapshot.character = cur.group.gid
        snapshot.configVersion = M3.is_v3(cur.config) and 3 or 2
        if snapshot.configVersion == 3 then v3_snapshot(snapshot, cur) end
        fit_message(snapshot)
        local scale = snapshot.modelScale
        if scale and scale.names and rawget(_G, "reff_native") and json and json.dump_string
            and encoded_size(snapshot) > MESSAGE_BUDGET then
            scale.names, scale.depths = nil, nil
            scale.error = language() == "zh" and "骨骼列表过长，请使用独立面板" or "Joint list too large. Use the standalone panel."
        end
        return snapshot
    end

    local function integer(value) return math.tointeger(tonumber(value)) end
    local function str(value) return type(value) == "string" and value or nil end

    -- v3 的操作。返回 changed, reapply;已经自己存过盘的返回 "saved"。
    local actions = {
        manual = function(p, cfg)
            local layer, option = str(p.layer), str(p.option) or ""
            local changed, reapply = OpsV3.set_manual(cfg, layer, option)
            if changed then return changed, reapply end
            -- 点的就是当前状态(单选组再点已选中的选项、复选组全关时再点「—」):没什么要改,照常回快照
            local g = layer ~= "base" and M3.find_group(cfg, layer) or nil
            if g and (option == "" or g.options[option]) then
                local already = M3.is_multi(g) and option == "" or (not M3.is_multi(g) and g.active == option)
                if already then return "saved" end
            end
            return false
        end,
        -- 复选组:打开 / 关闭一个选项;选择方式(on = 复选)
        ["option-on"] = function(p, cfg) return OpsV3.set_option_on(cfg, str(p.group), str(p.option), p.on == true) end,
        -- 一次开关多个选项(「全部」、拖动连选)
        ["options-set"] = function(p, cfg) return OpsV3.set_options_on(cfg, str(p.group), p.options, p.on == true) end,
        ["group-multi"] = function(p, cfg) return OpsV3.set_group_multi(cfg, str(p.group), p.on == true) end,
        auto = function(p, cfg) return OpsV3.set_auto(cfg, p.enabled == true) end,
        ["armor-mirror"] = function(p, cfg) return Ops.set_armor_mirror(cfg, p.enabled == true) end,
        note = function(p, cfg) return Ops.set_note(cfg, p.slot, p.material, p.text, language()) end,
        -- 定位只是临时预览,不改配置
        locate = function(p, _, cur)
            if type(p.slot) ~= "string" or type(p.material) ~= "string" then return false end
            deps.start_preview(cur.target.id, p.slot, p.material)
            return "saved"
        end,

        -- 整套造型。新建 = 抓当前外观;删除和重新抓取不可逆,先留还原点
        ["base-new"] = function(_, cfg, cur) return Ops.new_preset(cfg.base, Utils.capture_current_as_preset(cur.target.source)) end,
        ["base-duplicate"] = function(p, cfg) return Ops.duplicate_preset(cfg.base, p.preset) end,
        ["base-rename"] = function(p, cfg) return OpsV3.rename_base(cfg, p.preset, p.name, language()) end,
        ["base-move"] = function(p, cfg) return Ops.move_preset(cfg.base, p.preset, integer(p.offset)) end,
        ["base-delete"] = function(p, cfg, cur)
            if not cfg.base.presets[p.preset] then return false end
            deps.snapshot_before_destructive(cur.kind_id)
            return OpsV3.delete_base(cfg, p.preset)
        end,
        ["base-recapture"] = function(p, cfg, cur)
            local prev = cfg.base.presets[p.preset]
            if not prev then return false end
            deps.snapshot_before_destructive(cur.kind_id)
            local source = cur.target.source
            return Ops.replace_preset(cfg.base, p.preset,
                Utils.capture_preserving_unmatched(source, prev, TM.usable_slots(source, prev)))
        end,
        -- 调色盘。view:网页打开 / 关闭调色页、换选中的材质(不改配置)
        ["palette-view"] = function(p, cfg, cur)
            -- 换贴图后重开页面刷新绑定。保持页面打开时沿用缓存，避免每帧重新枚举。
            if p.open == true and not palette_open then
                for key, row in pairs(palette_cache) do if row.textures then palette_cache[key] = nil end end
            end
            palette_open = p.open == true

            local keys = {}
            for _, k in ipairs(type(p.keys) == "table" and p.keys or {}) do
                if type(k) == "string" and #keys < 64 then keys[#keys + 1] = k end
            end
            palette_sel = keys
            deps.set_solo(cur and cur.target and cur.target.id, (palette_open and p.solo == true) and keys or nil)
            -- 拖动后没点确定就关了面板 / 换了材质:实时改动已经生效,这里补存一次
            if palette_dirty then palette_dirty = false; return true, false end
            return "saved"
        end,
        -- set:writes = { { slot, material, param, component?, value }, ... }(整体调色一次发一批)
        -- live = 拖动中:只改内存里的配置并重写模型,不存盘;松手 / 确定时再发一次不带 live 的,存盘
        ["palette-set"] = function(p, cfg)
            local changed = false
            -- 选着初始时自动新建方案:这算改了配置结构,即使是拖动中也要存盘
            local had = cfg.palette_active
            local pal = palette_table(cfg, str(p.scheme), true)
            if not pal then return false end
            if cfg.palette_active ~= had then p.live = nil end
            for _, w in ipairs(type(p.writes) == "table" and p.writes or {}) do
                if Palette.set_in(pal, w) then changed = true end
            end
            if p.live == true then
                if changed then palette_dirty = true; deps.request_reapply() end
                return "saved"
            end
            -- 最终值和最后一次拖动的值一样时 changed 为 false,但拖动中的改动还没存盘
            if not changed and not palette_dirty then return "saved" end
            palette_dirty = false
            return true, true
        end,
        -- reset:targets = { { slot, material }, ... };param / component 可选(缺省 = 全部)
        ["palette-reset"] = function(p, cfg)
            local changed = false
            local pal = palette_table(cfg, str(p.scheme))
            for _, t in ipairs(type(p.targets) == "table" and p.targets or {}) do
                if type(t) == "table" and Palette.reset_in(pal, t.slot, t.material, str(p.param), str(p.component)) then changed = true end
            end
            if not changed then return "saved" end
            return true, true
        end,
        ["palette-reload"] = function()
            deps.palette_profiles(true)
            palette_cache = {}
            if deps.forget_mdf2 then deps.forget_mdf2() end
            return "saved"
        end,
        -- 导出 mdf2 材质预设(RE Mesh Editor 格式,见 Mdf2.lua):写到 data/ArmorVariantManager/mdf2_presets/RE4/<预设名>.json,
        -- 拷进插件的 Presets/RE4/ 就能在 Blender 里套用。参数值用当前的(调色改过的也在)。
        -- 材质头、Flags、Padding、贴图、MMTRS / GPBF 取自 mod 的 mdf2(原生插件读 natives/STM/...);
        -- 读不到(原版材质在 pak 里、原生插件太旧)时只用运行时数据,通知里标明是近似值和原因
        ["palette-export"] = function(p, _, cur)
            local name = str(p.name)
            if not Mdf2.valid_name(name) then error(T("reff_preset_name_invalid")) end
            local mesh = Utils.get_mesh(cur.target.source, str(p.slot))
            local count = mesh and mesh:call("get_MaterialNum") or 0
            for j = 0, count - 1 do
                if mesh:call("getMaterialName", j) == p.material then
                    local preset, reason = Mdf2.export(mesh, j, p.material, Palette, effects_index)
                    local directory = profile.config_dir .. "/mdf2_presets/" .. profile.name .. "/"
                    local path = directory .. name .. ".json"
                    if not deps.palette_dump(path, preset) then return false end
                    notice = { kind = "palette-exported", path = "reframework/data/" .. path, exact = reason == nil, reason = reason }
                    return "saved"
                end
            end
            return false
        end,

        -- 模型高度:cm = nil 清除
        -- 替换 mdf:把这个槽位网格的 mdf2 里涉及的调色覆盖值写进原文件并当场换上,随后清空这些覆盖值(见 MdfReplace.lua)。
        -- 换上要等几帧(资源异步加载),清配置和存盘在那时做;这里只开始
        ["palette-replace"] = function(p, cfg, cur)
            if profile.name ~= "RE4" then return false end
            local slot = str(p.slot)
            local mesh = Utils.get_mesh(cur.target.source, slot)
            if not mesh then return false end
            local kind_id = cur.kind_id
            -- 写进去的是选中方案里这个槽位的值(写完从方案里清掉,它们成了新的初始);选着初始时没有可写的
            local pal = palette_table(cfg, "")
            if not pal then error(T("reff_replace_nothing")) end
            local ok, info = pcall(MdfReplace.start, {
                mesh = mesh, overrides = pal[slot],
                meshes = deps.all_meshes, forget = deps.forget_palette, reapply = deps.request_reapply,
                clear = function(names)
                    local mats = pal[slot]
                    if not mats then return end
                    for name in pairs(names) do mats[name] = nil end
                    if next(mats) == nil then pal[slot] = nil end
                    deps.commit(kind_id, true, true)
                end,
                log = function(msg) if log and log.info then log.info("[AVM] " .. msg) end end,
            })
            if not ok then
                local msg = tostring(info):gsub("^.-%.lua:%d+: ", "")
                local KNOWN = { busy = "reff_replace_busy", ["nothing to write"] = "reff_replace_nothing", ["not replaceable"] = "reff_replace_packed" }
                error(KNOWN[msg] and T(KNOWN[msg]) or msg)
            end
            notice = { kind = "mdf-replaced", path = info.path }
            return "saved"
        end,
        -- 调色方案。new:from = nil 空方案 / "" 复制常驻 / 方案名 复制那个;建好就切到它编辑
        -- from = nil:空方案(= 初始);方案名:复制那个方案
        ["palette-scheme-new"] = function(p, cfg) return OpsV3.new_palette(cfg, str(p.name), str(p.from)) end,
        -- 选中:选中的方案一直生效,调色页也编辑它;scheme = "" 只用常驻调色
        ["palette-scheme-select"] = function(p, cfg) return OpsV3.set_palette_active(cfg, str(p.scheme) or "") end,
        ["palette-scheme-rename"] = function(p, cfg) return OpsV3.rename_palette(cfg, str(p.scheme), str(p.name), language()) end,
        ["palette-scheme-delete"] = function(p, cfg, cur)
            if not palette_table(cfg, str(p.scheme)) or str(p.scheme) == "" then return false end
            deps.snapshot_before_destructive(cur.kind_id)
            return OpsV3.delete_palette(cfg, p.scheme)
        end,
        -- 引用:layer = "base" / 状态组名 + option;scheme = "" 取消
        ["palette-ref"] = function(p, cfg) return OpsV3.set_palette_ref(cfg, str(p.layer), str(p.option), str(p.scheme) or "") end,
        ["state-palette"] = function(p, cfg) return OpsV3.set_state_palette(cfg, integer(p.index), str(p.scheme) or "") end,
        -- 溶解预设引用(预设在全局库):整套造型预设 / 状态组选项、条件状态
        ["dissolve-ref"] = function(p, cfg) return OpsV3.set_dissolve_ref(cfg, str(p.layer), str(p.option), str(p.preset) or "") end,
        -- SKS 键组引用:整套造型预设 / 状态组选项;value = 选项名 / 0(不选任何选项)/ ""(这一层不写)
        ["sks-ref"] = function(p, cfg)
            local v = p.value
            if type(v) == "number" then v = (v == 0) and 0 or nil elseif type(v) ~= "string" then v = "" end
            if v == nil then return false end
            return OpsV3.set_sks_ref(cfg, str(p.layer), str(p.option), str(p.group), v)
        end,
        ["state-dissolve"] = function(p, cfg) return OpsV3.set_state_dissolve(cfg, integer(p.index), str(p.preset) or "") end,
        ["state-weapons"] = function(p, cfg) return OpsV3.set_state_weapons(cfg, integer(p.index), str(p.mode) or "") end,
        ["base-height"] = function(p, cfg) return OpsV3.set_height(cfg, "base", p.preset, p.cm) end,
        -- 快捷键(Alt + 数字):target = { kind = "base" / "group" / "palette", group?, option? / scheme? },
        -- 没有 option / scheme = 轮换整个结构;clear 清掉一个键;skip:轮换里包不包括某一项(item = "" 是「（无）」/「初始」)
        ["hotkey-set"] = function(p, cfg)
            local t = type(p.target) == "table" and p.target or nil
            if not t then return false end
            return OpsV3.set_hotkey(cfg, p.digit, { kind = str(t.kind), group = str(t.group), option = str(t.option), scheme = str(t.scheme) })
        end,
        ["hotkey-clear"] = function(p, cfg) return OpsV3.set_hotkey(cfg, p.digit, nil) end,
        ["hotkey-skip"] = function(p, cfg)
            local s = type(p.structure) == "table" and p.structure or {}
            return OpsV3.set_hotkey_skip(cfg, { kind = str(s.kind), group = str(s.group) }, str(p.item), p.included == true)
        end,
        ["option-height"] = function(p, cfg) return OpsV3.set_height(cfg, p.group, p.option, p.cm) end,
        ["scale-view"] = function(p, cfg, cur)
            if profile.name ~= "RE4" or not deps.model_scale or p.character ~= cur.group.gid then return false end
            if p.open == true and not deps.features_on() then return false end
            scale_view = p.open == true and p.character or nil
            deps.model_scale.preview(nil)
            if scale_view then deps.model_scale.refresh() end
            return "saved"
        end,
        ["scale-set"] = function(p, cfg, cur)
            local scale = deps.model_scale
            if profile.name ~= "RE4" or not scale or p.character ~= cur.group.gid or not deps.features_on() then return false end
            if p.cancel == true and p.live == true then
                if scale.previewing(cfg) then scale.preview(nil) end
                return "saved"
            end
            local known = (p.resetAll == true or p.camera ~= nil) and {} or scale.catalog(cur.target.source).known
            local draft = { model_scale = cfg.model_scale, model_camera = cfg.model_camera, model_offset = cfg.model_offset }
            if not OpsV3.set_model_scale(draft, p, known) then return false end
            if p.live == true then
                scale.preview(cfg, draft.model_scale, draft.model_camera, draft.model_offset)
                return "saved"
            end
            scale.preview(nil)
            local previous, camera, offsets = cfg.model_scale, cfg.model_camera, cfg.model_offset
            cfg.model_scale, cfg.model_camera, cfg.model_offset = draft.model_scale, draft.model_camera, draft.model_offset
            local ok, result, saved = pcall(deps.commit, cur.kind_id, true, false)
            if not ok or saved == false then
                cfg.model_scale, cfg.model_camera, cfg.model_offset = previous, camera, offsets
                error(not ok and result or (language() == "zh" and "无法保存模型或镜头设置" or "Could not save model or camera settings"))
            end
            return "saved"
        end,
        ["height-override"] = function(p, cfg)
            local enabled = nil
            if p.enabled ~= nil then enabled = p.enabled == true end
            return OpsV3.set_height_override(cfg, enabled, p.cm)
        end,
        ["base-material"] = function(p, cfg)
            return Ops.set_material(cfg.base.presets[p.preset], p.slot, p.material, p.value == true, true)
        end,

        -- 状态组
        ["group-new"] = function(p, cfg) return OpsV3.new_group(cfg, str(p.name)) end,
        ["group-rename"] = function(p, cfg) return OpsV3.rename_group(cfg, p.group, str(p.name), language()) end,
        ["group-move"] = function(p, cfg) return OpsV3.move_group(cfg, p.group, integer(p.offset)) end,
        -- 造型归属:bases = 整套造型预设名的列表,空 = 全部
        ["group-bases"] = function(p, cfg)
            local list = {}
            for _, n in ipairs(type(p.bases) == "table" and p.bases or {}) do if type(n) == "string" then list[#list + 1] = n end end
            return OpsV3.set_group_bases(cfg, p.group, list)
        end,
        -- 快速切换页里折叠到另一组的「分件」下面;under = "" 取消
        ["group-under"] = function(p, cfg) return OpsV3.set_group_under(cfg, p.group, str(p.under)) end,
        ["group-delete"] = function(p, cfg, cur)
            if not M3.find_group(cfg, p.group) then return false end
            deps.snapshot_before_destructive(cur.kind_id)
            return OpsV3.delete_group(cfg, p.group)
        end,
        ["option-new"] = function(p, cfg) return OpsV3.new_option(cfg, p.group, str(p.name)) end,
        ["option-duplicate"] = function(p, cfg) return OpsV3.duplicate_option(cfg, p.group, p.option) end,
        ["option-rename"] = function(p, cfg) return OpsV3.rename_option(cfg, p.group, p.option, str(p.name), language()) end,
        ["option-move"] = function(p, cfg) return OpsV3.move_option(cfg, p.group, p.option, integer(p.offset)) end,
        ["option-delete"] = function(p, cfg, cur)
            local g = M3.find_group(cfg, p.group)
            if not g or not g.options[p.option] then return false end
            deps.snapshot_before_destructive(cur.kind_id)
            return OpsV3.delete_option(cfg, p.group, p.option)
        end,
        ["option-material"] = function(p, cfg)
            return OpsV3.set_option_material(cfg, p.group, p.option, p.slot, p.material, p.value)
        end,
        -- 一个部位的材质批量设置(全部 — / 关 / 开、反选):layer = "base" 或状态组名,items = { { slot, material } }
        ["material-bulk"] = function(p, cfg)
            return OpsV3.bulk_materials(cfg, str(p.layer), str(p.option), type(p.items) == "table" and p.items or nil, str(p.op))
        end,

        -- 条件状态
        ["state-new"] = function(p, cfg) return OpsV3.new_state(cfg, str(p.name)) end,
        ["state-delete"] = function(p, cfg) return OpsV3.delete_state(cfg, integer(p.index)) end,
        ["state-move"] = function(p, cfg) return OpsV3.move_state(cfg, integer(p.from), integer(p.to)) end,
        ["state-rename"] = function(p, cfg) return OpsV3.rename_state(cfg, integer(p.index), str(p.name), language()) end,
        ["state-field"] = function(p, cfg) return OpsV3.set_state_field(cfg, integer(p.index), p.field, p.value) end,
        ["state-hp"] = function(p, cfg)
            return OpsV3.set_state_hp(cfg, integer(p.index), type(p.hp) == "table" and p.hp or nil)
        end,
        ["state-base"] = function(p, cfg) return OpsV3.set_state_base(cfg, integer(p.index), str(p.preset)) end,
        ["state-target"] = function(p, cfg) return OpsV3.set_state_target(cfg, integer(p.index), p.group, p.option) end,
        ["state-target-group"] = function(p, cfg) return OpsV3.change_target_group(cfg, integer(p.index), integer(p.target), p.group) end,
        ["state-target-remove"] = function(p, cfg) return OpsV3.remove_state_target(cfg, integer(p.index), integer(p.target)) end,
        ["condition-add"] = function(p, cfg, cur)
            local c = type(p.condition) == "table" and p.condition or {}
            local cond = Ops.make_condition(Registry.get(c.type), c.op, c.value, cur.context, language())
            if not cond then return false end
            return OpsV3.add_condition(cfg, integer(p.index), cond)
        end,
        ["condition-set"] = function(p, cfg, cur)
            local c = type(p.condition) == "table" and p.condition or {}
            local cond = Ops.make_condition(Registry.get(c.type), c.op, c.value, cur.context, language())
            if not cond then return false end
            return OpsV3.set_condition(cfg, integer(p.index), integer(p.condition_index), cond)
        end,
        ["condition-delete"] = function(p, cfg) return OpsV3.delete_condition(cfg, integer(p.index), integer(p.condition_index)) end,

        -- 预设库
        ["preset-apply"] = function(p, _, cur) return deps.apply_preset(cur.kind_id, str(p.id)) and "saved" end,
        ["preset-save"] = function(p, _, cur) return deps.save_current_as_preset(cur.kind_id, str(p.name)) and "saved" end,
        ["preset-update"] = function(p, _, cur) return deps.update_source_preset(cur.kind_id, str(p.id)) and "saved" end,
        -- 新建空白配置;capture = 同时抓取当前外观作为整套造型
        ["preset-blank"] = function(p, _, cur) return deps.new_blank_config(cur.kind_id, cur.target.source, p.capture == true) and "saved" end,
        ["preset-rename"] = function(p) return deps.preset_lib.rename(str(p.id), str(p.name)) and "saved" end,
        ["preset-delete"] = function(p) return deps.preset_lib.delete(str(p.id)) and "saved" end,
        -- 恢复原版:删掉覆盖 mod 预设的那份;当前配置的来源指向它时改回原 mod 预设
        ["preset-revert"] = function(p, cfg)
            local ok, mod_id = deps.preset_lib.revert(str(p.id))
            if not ok then return false end
            -- 改了来源要存当前配置(changed),否则预设库已经自己存过盘
            if cfg.source_preset == str(p.id) then cfg.source_preset = mod_id; return true, false end
            return "saved"
        end,
        ["preset-dismiss"] = function(_, _, cur) return deps.dismiss_preset_hint(cur.kind_id, cur.target.source) and "saved" end,
        ["autosave-restore"] = function(p, _, cur) return deps.restore_autosave(cur.kind_id, integer(p.index)) and "saved" end,
        ["autosave-promote"] = function(p, _, cur) return deps.promote_autosave(cur.kind_id, integer(p.index), str(p.name)) and "saved" end,
        restore = function(p, _, cur)
            local ok = (p.which == "backup" and deps.restore_backup(cur.kind_id))
                or (p.which == "onload" and deps.restore_onload_backup(cur.kind_id))
            if not ok then return false end
            deps.request_reapply()
            return "saved"
        end,
    }

    local DISSOLVE_LIVE = { ["dissolve-motion"] = true, ["dissolve-scan"] = true, ["dissolve-edge"] = true, ["dissolve-fx"] = true }
    local dissolve_unsaved   -- 拖动中改过、还没存盘的溶解预设
    function controller.action(p)
        p = type(p) == "table" and p or {}
        if p.kind == "dissolve-light" then
            local cur = current()
            if not cur or cur.group.gid ~= p.character then error(T("reff_character_changed")) end
            if profile.name ~= "RE4" or not deps.features_on()
                or not Effects.light(deps.global_config, p.character, p.preset, Registry) then error(T("reff_action_rejected")) end
            deps.save_global_settings()
            return controller.snapshot()
        end
        if p.kind == "effect-scope" or p.kind == "damage-edit" then
            local g = deps.global_config
            if not g.effects or not deps.features_on() then error(T("reff_action_rejected")) end
            if p.kind == "effect-scope" then
                local cur = current()
                if not cur or cur.group.gid ~= p.character then error(T("reff_character_changed")) end
                if (p.page == "damage" and not deps.hit_record) or not Effects.select(g, p.page, p.character, p.keys) then
                    error(T("reff_action_rejected"))
                end
            elseif not deps.hit_record or not Effects.edit(g, p) then
                error(T("reff_action_rejected"))
            end
            deps.save_global_settings()
            deps.request_reapply()
            if deps.hit_record then deps.hit_record.invalidate() end
            return controller.snapshot()
        end
        if p.kind == "hit-record-test" or p.kind == "hit-record-clear" then
            local cur = current()
            if not deps.hit_record or not cur or cur.group.gid ~= p.character then error(T("reff_action_rejected")) end
            local damage = deps.hit_record.damage
            local ok, reason
            if p.kind == "hit-record-clear" then ok, reason = damage.clear(cur.target)
            else ok = damage.test(cur.target, p.part) end
            if reason == "unavailable" then
                error(language() == "zh" and "受击记录尚未准备好或正在恢复，请稍后重试。"
                    or "Hit record unavailable or already recovering. Try again shortly.")
            end
            if not ok then
                error(language() == "zh" and "当前玩家的衣物未接入受击记录，请检查 Cloth_ON、LIL_HitRate 和接图开关。"
                    or "No hit record on the active player mesh. Check Cloth_ON, LIL_HitRate and auto-binding.")
            end
            return controller.snapshot()
        end
        if p.kind == "dissolve-preview" then
            local preview = Dissolve.preview
            if not preview or (p.owner ~= "web" and p.owner ~= "panel") then error(T("reff_action_rejected")) end
            if p.play ~= true and not (tonumber(p.percent) and tonumber(p.percent) > 0) then
                preview.stop(p.owner)
            else
                local cur = p.character and current()
                if not cur or cur.group.gid ~= p.character then error(T("reff_character_changed")) end
                if not deps.features_on() or deps.get_preview() or type(p.keys) ~= "table" then error(T("reff_action_rejected")) end
                local scope = Effects.scope(deps.global_config, "dissolve", cur.group.gid)
                local requested = p.keys
                if #requested == 0 then
                    requested = {}
                    for _, slot in ipairs(deps.visible_slots(cur.target.source)) do
                        local mesh = Utils.get_mesh(cur.target.source, slot)
                        for _, name in ipairs(Utils.get_material_names(mesh)) do
                            if not Utils.Viscon.is_name(name) then requested[#requested+1] = slot .. "/" .. name end
                        end
                    end
                end
                local keys, allowed = {}, {}
                for _, key in ipairs(requested) do
                    if type(key) ~= "string" then error(T("reff_action_rejected")) end
                    local slot, name = key:match("^([^/]+)/(.+)$")
                    if slot and Effects.includes(scope, slot, name, cur.config.armor_mirrors_body) then
                        keys[#keys + 1] = #key .. ":" .. key
                        allowed[#allowed + 1] = key
                    end
                end
                p.keys, p.selection = allowed, table.concat(keys)
                p.motion, p.condition = nil, nil
                if p.play == true then
                    local preset = deps.global_config.dissolve_presets.items[p.preset]
                    if not preset or not preset.motion then preview.stop(p.owner); error(T("reff_action_rejected")) end
                    p.motion = preset.motion
                    if p.motion.mode == "action" then
                        local def = Registry.get(p.motion.action)
                        if not def or def.kind ~= "bool" or def.legacy then preview.stop(p.owner); error(T("reff_action_rejected")) end
                        p.condition = def.get
                    end
                end
                local ok, err = pcall(preview.set, cur.target, p, deps.visible_slots, cur.config.armor_mirrors_body == true)
                if not ok then preview.stop(p.owner); error(err) end
            end
            return { live = true }
        end
        if p.kind == "character" then
            if Dissolve.preview then Dissolve.preview.stop() end
            selected = p.id
            deps.set_solo(nil)
            palette_sel = {}    -- 选中的材质键是按角色的
            return controller.snapshot()
        end
        if p.kind == "setting" then
            if not Ops.set_global(deps.global_config, p.id, p.value) then error(T("reff_action_rejected")) end
            deps.save_global_settings()
            if deps.hit_record and (p.id == "hit_record_enabled" or Ops.hit_limits[p.id]) then
                deps.hit_record.invalidate()
                if p.id == "hit_record_enabled" then deps.request_reapply() end
            end
            return controller.snapshot()
        end
        -- 网页收到 REFF 的语言偏好时发来;和上次跟随的一样就什么都不改
        if p.kind == "reff-language" then
            if Ops.follow_reff_language(deps.global_config, p.value) then deps.save_global_settings() end
            return controller.snapshot()
        end
        -- 溶解预设库(全局,不需要当前角色)
        local renamed    -- 改的是名字本身(不是英文显示名),引用要跟着改
        local dissolve_ops = {
            ["dissolve-preset-new"] = function(lib) return DissolveStyles.preset_new(lib, p.name, type(p.from) == "string" and p.from or nil,
                type(p.kit) == "string" and p.kit or nil) end,
            ["dissolve-preset-rename"] = function(lib)
                local ok, key = DissolveStyles.preset_rename(lib, p.preset, p.name, language())
                if not ok then return false end
                renamed = key
                if key and deps.rename_dissolve then deps.rename_dissolve(p.preset, p.name) end
                return true
            end,
            ["dissolve-preset-delete"] = function(lib) return DissolveStyles.preset_delete(lib, p.preset) end,
            ["dissolve-motion"] = function(lib) return Motion.change(lib, p.preset, p.change) end,
            ["dissolve-scan"] = function(lib) return DissolveStyles.preset_scan(lib, p.preset, p.change) end,
            ["dissolve-preset-shape"] = function(lib) return DissolveStyles.preset_shape(lib, p.preset, p.shape) end,
            ["dissolve-edge"] = function(lib) return DissolveStyles.preset_edge(lib, p.preset, p.key, p.on, p.value) end,
            ["dissolve-fx"] = function(lib) return DissolveStyles.preset_fx(lib, p.preset, p.change) end,
            ["dissolve-surprise"] = function(lib)
                if profile.name ~= "RE4" then return false end
                p.preset = DissolveStyles.preset_surprise(lib, p.name, p.back == true) or nil
                return p.preset ~= nil
            end,
            ["dissolve-recolor"] = function(lib) return DissolveStyles.preset_recolor(lib, p.preset) end,
            ["dissolve-recolor-tint"] = function(lib) return DissolveStyles.preset_recolor_tint(lib, p.on) end,
            ["dissolve-default"] = function(lib) return DissolveStyles.preset_default(lib, p.preset) end,
        }
        if dissolve_ops[p.kind] then
            local g = deps.global_config
            if type(g.dissolve_presets) ~= "table" then g.dissolve_presets = DissolveStyles.clean_presets({}, nil) end
            -- live = 数字框 / 滑条拖动中:只改内存并更新试播,不存盘。松手时再发一次不带 live 的;
            -- 那次的值可能和内存里的一样,仍要存盘
            local live = p.live == true and DISSOLVE_LIVE[p.kind] == true
            if not dissolve_ops[p.kind](g.dissolve_presets) and (live or p.preset == nil or dissolve_unsaved ~= p.preset) then error(T("reff_action_rejected")) end
            if live then
                dissolve_unsaved = p.preset
                if Dissolve.preview then Dissolve.preview.refresh() end
                return { live = true }
            end
            dissolve_unsaved = nil
            if profile.name == "RE4" then
                Effects.update_lights(g, p.preset, renamed and p.name or nil)
                if Dissolve.preview and p.preset then Dissolve.preview.stop_lights(p.preset) end
            end
            deps.save_global_settings()
            if Dissolve.preview then
                if p.kind == "dissolve-preset-delete" or renamed then Dissolve.preview.stop()
                else Dissolve.preview.refresh() end
            end
            return controller.snapshot()
        end
        if p.kind == "effect-select" then
            local ok = Dissolve.set_effect_selection(p.provider, p.effect)
            if not ok then error(T("reff_action_rejected")) end
            return controller.snapshot()
        end
        local cur = current()
        if not cur or (p.character and p.character ~= cur.group.gid) then error(T("reff_character_changed")) end

        if p.kind == "migrate" then
            local report = deps.migrate_to_v3(cur.kind_id)
            if not report then error(T("reff_action_rejected")) end
            notice = { kind = "migrated", presets = #(report.presets or {}) }
            deps.reset_ui_state()
            return controller.snapshot()
        end
        -- 其他操作只认 v3:v2 配置要先迁移
        if not M3.is_v3(cur.config) then error(T("reff_needs_migration")) end
        local handler = actions[p.kind]
        if not handler then error(T("reff_action_rejected")) end
        local changed, reapply = handler(p, cur.config, cur)
        if not changed then error(T("reff_action_rejected")) end
        -- 调色或缩放拖动中(live):只改了内存、不存盘,回一个小确认就够了 —— 每一步都重建、编码、发送整份快照,
        -- 网页再整页重算,拖动就会一顿一顿的。松手那一次不带 live,照常返回完整快照
        if (p.kind == "palette-set" or p.kind == "scale-set") and p.live == true and changed == "saved" then return { live = true } end
        if changed ~= "saved" then deps.commit(cur.kind_id, changed, reapply) end
        -- 面板上正在填的表单按旧值缓存,改过之后让它重新读
        deps.reset_ui_state()
        return controller.snapshot()
    end

    -- 全身预览的心跳(可见、尺寸);没有预览能力时如实报告
    function controller.preview(request)
        if not deps.preview then return { available = false, enabled = false, status = "preview_native_missing" } end
        return deps.preview.action(request)
    end

    function controller.documentation()
        local docs = deps.documentation[language()] or deps.documentation.en
        local out = { sections = {} }
        for _, section in ipairs(docs) do
            local row = { id = section.id, title = section.title, entries = {} }
            for _, entry in ipairs(section.entries) do
                local paragraphs = {}
                for _, para in ipairs(entry.paragraphs) do paragraphs[#paragraphs + 1] = para end
                row.entries[#row.entries + 1] = { title = entry.title, paragraphs = paragraphs }
            end
            out.sections[#out.sections + 1] = row
        end
        return out
    end

    return controller
end

-- REFF 未安装时 Bridge 直接返回 nil,REF 原生面板照常可用。
function Reff.connect(deps)
    local controller = Reff.new(deps)
    return controller, Bridge.register(controller)
end

return Reff
