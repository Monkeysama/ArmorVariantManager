-- RE4 配置 v3:规范化、v2 迁移(与 v2 逐层选择等价)、条件状态解算、OpsV3。
local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path
local S = dofile("tests/support.lua")

_G.sdk = {find_type_definition = function() return nil end, is_managed_object = function() return false end}
local Registry = require("ArmorVariantManager_Core.Games.RE4.Conditions.Registry")
local Condition_HP = require("ArmorVariantManager_Core.Games.RE4.Conditions.Condition_HP")
local TM = require("ArmorVariantManager_Core.Games.RE4.TransformManager")
local M3 = require("ArmorVariantManager_Core.Games.RE4.ModelV3")
local OpsV3 = require("ArmorVariantManager_Core.Games.RE4.OpsV3")
local Utils = require("ArmorVariantManager_Core.Games.RE4.Utils")

-- 条件求值换成读 context 表:{ type = "x" } 成立 ⇔ ctx.x == true;血量读 ctx.hp
Registry.eval_condition = function(c, ctx) return ctx[c.type] == true end
Condition_HP.get = function(ctx) return ctx.hp end
local now = 0
M3.clock = function() return now end

local function snap(slot, mats) return {[slot] = {materials = mats}} end
local function rule(preset, flag, extra)
    local r = {preset = preset, logic = "AND", conditions = {{type = flag}}}
    for k, v in pairs(extra or {}) do r[k] = v end
    return r
end

-- ============================================================ 规范化
do
    local cfg = M3.normalize({
        version = 3,
        base = {presets = {A = snap("body", {a = true, junk = 1})}, active = "missing"},
        groups = {
            {name = "G1", scope = {"head/x", "head/y", "bad"}, options = {o = snap("head", {x = true, z = false})}, active = "o"},
            {name = "G2", scope = {"head/y", "head/w"}, options = {p = snap("head", {y = true, w = false})}},
            {name = "G1", scope = {}, options = {}},
        },
        conditions = {states = {{name = "s", targets = {{group = "G1", option = "o"}, {group = "G1", option = "x"}}, fade_in = 99}}},
    })
    assert(cfg.base.active == "", "unknown base active falls back to none")
    S.equal(cfg.base.presets.A, {body = {materials = {a = true}}})
    assert(#cfg.groups == 2, "duplicate group names dropped")
    -- 旧配置的 scope 读入时丢掉,也不再过滤选项里的材质(z 原本在作用域外,现在保留)
    assert(cfg.groups[1].scope == nil and cfg.groups[2].scope == nil, "scope is dropped")
    S.equal(cfg.groups[1].options.o, {head = {materials = {x = true, z = false}}})
    S.equal(cfg.groups[2].options.p, {head = {materials = {y = true, w = false}}})
    S.equal(M3.groups_of(cfg)["head/z"], {"G1"})
    S.equal(M3.groups_of(cfg)["head/w"], {"G2"})
    assert(M3.groups_of(cfg)["head/y"][1] == "G2", "groups_of follows the materials the options write")
    assert(cfg.conditions.auto == true)
    local st = cfg.conditions.states[1]
    assert(#st.targets == 1 and st.fade_in == 30 and st.enabled and not st.exclusive and st.logic == "AND")
end

-- ============================================================ v2 -> v3 迁移:每层选择与 v2 一致
local function v2_config()
    return {
        version = 2,
        base = {presets = {Full = snap("body", {a = true}), Shirt = snap("body", {a = false})},
            order = {"Full", "Shirt"}, active = "Full", auto = true,
            rules = {rule("Shirt", "boat", {dissolve_enabled = true, dissolve_hide_time = 0.8})}},
        axes = {
            Face = {presets = {Clean = snap("head", {b1 = false, b2 = false}), Hurt = snap("head", {b1 = true}),
                Bloody = snap("head", {b1 = true, b2 = true})},
                order = {"Hurt", "Bloody", "Clean"}, active = "", auto = true,
                rules = {rule("Bloody", "low"), rule("Hurt", "hit")}},
            Coat = {presets = {Wear = snap("body", {j = true, shared = true}), Torn = snap("body", {j = false, t = true})},
                order = {"Torn", "Wear"}, active = "Wear", auto = true,
                rules = {rule("Torn", "low"), rule("Wear", "battle")}},
            Gear = {presets = {Holster = snap("body", {h = true, shared = false}), Vest = snap("body", {v = true})},
                order = {"Holster", "Vest"}, active = "Holster", auto = false,
                rules = {rule("Vest", "battle")}},
            Plain = {presets = {On = snap("hair", {r = true})}, order = {"On"}, active = "On"},
        },
        axis_order = {"Coat", "Face", "Gear", "Plain"},
    }
end

do
    local v2 = v2_config()
    local apply = TM.axis_apply_order(v2)
    local priority = {}
    for i = #apply, 1, -1 do priority[#priority + 1] = apply[i] end
    local v3, report = M3.migrate_from_v2(v2_config(), priority, "Full outfit")

    -- Gear 和 Coat 都管 body/shared:重叠原样保留,groups 按 v2 的应用顺序排(Coat 是高级组,最后写)
    assert(report.overlaps == nil)
    local gear = M3.find_group(v3, "Gear")
    assert(gear.options.Holster.body.materials.shared == false, "overlapped material kept")
    local order = {}
    for i, g in ipairs(v3.groups) do order[i] = g.name end
    S.equal(order, apply, "groups follow the v2 apply order")
    S.equal(M3.groups_of(v3)["body/shared"], {"Gear", "Coat"})

    local base_state = v3.conditions.states[1]
    assert(base_state.base == "Shirt" and base_state.fade_in == 0.8 and base_state.fade_out == 0.5)
    local gear_state
    for _, st in ipairs(v3.conditions.states) do
        if st.targets[1] and st.targets[1].group == "Gear" then gear_state = st end
    end
    assert(gear_state and gear_state.enabled == false, "rules of an auto-off layer migrate disabled")

    local flags = {"boat", "low", "hit", "battle"}
    for mask = 0, 15 do
        local ctx = {}
        for b, f in ipairs(flags) do ctx[f] = (mask >> (b - 1)) & 1 == 1 end
        local r = M3.resolve(v3, ctx)
        local want_base = TM.pick_active_preset(v2.base, ctx)
        assert(r.picks.base == want_base, "base pick differs for mask " .. mask)
        for name, axis in pairs(v2.axes) do
            local want = TM.pick_active_preset(axis, ctx)
            assert(r.picks["group:" .. name] == want,
                ("group %s differs for mask %d: %s vs %s"):format(name, mask, tostring(r.picks["group:" .. name]), tostring(want)))
        end
    end

    -- 最终材质也和 v2 一致(包括重叠的 body/shared)
    local saved_all, saved_usable = Utils.all_enabled_preset, TM.usable_slots
    Utils.all_enabled_preset = function()
        return {body = {materials = {a = true, j = true, shared = true, t = true, h = true, v = true}},
            head = {materials = {b1 = true, b2 = true}}, hair = {materials = {r = true}}}
    end
    TM.usable_slots = function() return {body = true, head = true, hair = true} end
    v2.armor_mirrors_body, v3.armor_mirrors_body = false, false
    for mask = 0, 15 do
        local ctx = {}
        for b, f in ipairs(flags) do ctx[f] = (mask >> (b - 1)) & 1 == 1 end
        local want = TM.resolve("mig_v2_" .. mask, v2, ctx, nil)
        local got = TM.resolve("mig_v3_" .. mask, v3, ctx, nil)
        S.equal(got, want, "final materials differ for mask " .. mask)
    end
    Utils.all_enabled_preset, TM.usable_slots = saved_all, saved_usable
end

-- ============================================================ 重叠的状态组:靠后的覆盖靠前的
do
    local saved_all, saved_usable = Utils.all_enabled_preset, TM.usable_slots
    Utils.all_enabled_preset = function() return {body = {materials = {coat = true, torn = true}}} end
    TM.usable_slots = function() return {body = true} end
    -- 破损(按条件)在上,外套(手动)在下:脱下时两套都关;穿着对这两个材质是「-」,交给破损组
    local cfg = M3.normalize({
        version = 3, base = {presets = {}},
        groups = {
            {name = "Damage", scope = {"body/coat", "body/torn"},
                options = {Fine = snap("body", {coat = true, torn = false}), Torn = snap("body", {coat = false, torn = true})}, active = "Fine"},
            {name = "Coat", scope = {"body/coat", "body/torn"},
                options = {Wear = {}, Off = snap("body", {coat = false, torn = false})}, active = "Wear"},
        },
        conditions = {states = {{name = "hurt", conditions = {{type = "low"}}, targets = {{group = "Damage", option = "Torn"}}}}},
        armor_mirrors_body = false,
    })
    local function mats(ctx, tag) return (TM.resolve("ov_" .. tag, cfg, ctx, nil)).body.materials end
    S.equal(mats({}, 1), {coat = true, torn = false})
    S.equal(mats({low = true}, 2), {coat = false, torn = true}, "condition reaches the overlapped materials")
    M3.find_group(cfg, "Coat").active = "Off"
    S.equal(mats({low = true}, 3), {coat = false, torn = false}, "lower group wins")
    assert(OpsV3.move_group(cfg, "Coat", -1))
    S.equal(mats({low = true}, 4), {coat = false, torn = true}, "reordering changes who wins")
    Utils.all_enabled_preset, TM.usable_slots = saved_all, saved_usable
end

-- ============================================================ 条件状态解算
local function cfg3(states, extra)
    local cfg = {
        version = 3,
        base = {presets = {Full = snap("body", {a = true}), Shirt = snap("body", {a = false})}, active = "Full"},
        groups = {
            {name = "Face", scope = {"head/b1", "head/b2"}, options = {Hurt = snap("head", {b1 = true}), Bloody = snap("head", {b1 = true, b2 = true})}},
            {name = "Coat", scope = {"body/j"}, options = {Wear = snap("body", {j = true}), Torn = snap("body", {j = false})}, active = "Wear"},
        },
        conditions = {states = states},
    }
    for k, v in pairs(extra or {}) do cfg[k] = v end
    return M3.normalize(cfg)
end
local function st(name, flag, targets, extra)
    local s = {name = name, conditions = {{type = flag}}, targets = targets}
    for k, v in pairs(extra or {}) do s[k] = v end
    return s
end

do
    local cfg = cfg3({
        st("dying", "low", {{group = "Face", option = "Bloody"}, {group = "Coat", option = "Torn"}}, {exclusive = true}),
        st("hit", "hit", {{group = "Face", option = "Hurt"}}),
        st("fight", "battle", {{group = "Coat", option = "Wear"}}, {base = "Shirt"}),
        st("ghost", "battle", {{group = "Face", option = "Missing"}}),
        st("off", "battle", {{group = "Face", option = "Hurt"}}, {enabled = false}),
    })
    local r = M3.resolve(cfg, {})
    assert(r.picks.base == "Full" and r.picks["group:Face"] == nil and r.picks["group:Coat"] == "Wear", "manual picks")
    assert(r.status[1].kind == "idle" and r.status[5].kind == "off")

    r = M3.resolve(cfg, {hit = true, battle = true})
    assert(r.picks["group:Face"] == "Hurt" and r.picks.base == "Shirt" and r.picks["group:Coat"] == "Wear")
    assert(r.status[2].kind == "active" and r.status[3].kind == "active")
    assert(r.status[4].kind == "idle", "state with only broken targets is idle")
    assert(r.targets[4][1].kind == "broken")
    assert(r.layers["group:Face"].prio == 2 and r.layers.base.prio == 3 and r.layers["group:Coat"].prio == 3)

    -- 独占:下面的全部被覆盖
    r = M3.resolve(cfg, {low = true, hit = true, battle = true})
    assert(r.status[1].kind == "active")
    assert(r.status[2].kind == "outranked" and r.status[2].by == 1)
    assert(r.status[3].kind == "outranked" and r.targets[3].base.kind == "lose")
    assert(r.picks.base == "Full", "outranked state does not switch the full outfit")
    assert(r.picks["group:Face"] == "Bloody" and r.picks["group:Coat"] == "Torn")

    -- 不独占时:部分生效
    cfg.conditions.states[1].exclusive = false
    r = M3.resolve(cfg, {low = true, battle = true})
    assert(r.status[3].kind == "partial", "base won, coat lost")
    assert(r.targets[3].base.kind == "win" and r.targets[3][1].kind == "lose" and r.targets[3][1].by == 1)

    -- 总开关关闭
    cfg.conditions.auto = false
    r = M3.resolve(cfg, {low = true})
    assert(r.status[1].kind == "paused" and r.picks["group:Face"] == nil)
end

-- 保持:条件结束后继续 hold 秒
do
    local cfg = cfg3({st("hit", "hit", {{group = "Face", option = "Hurt"}}, {hold = 2})})
    now = 10
    assert(M3.resolve(cfg, {hit = true}).picks["group:Face"] == "Hurt")
    now = 11.5
    local r = M3.resolve(cfg, {})
    assert(r.picks["group:Face"] == "Hurt" and r.status[1].holding, "still held")
    now = 12.5
    assert(M3.resolve(cfg, {}).picks["group:Face"] == nil, "hold expired")
end

-- 按血量驱动:链按上限排序;更靠前的普通状态认领这一层时不驱动
do
    local cfg = cfg3({
        st("hit", "hit", {{group = "Face", option = "Hurt"}}),
        {name = "hp1", hp = {upper = 100, lower = 50}, targets = {{group = "Face", option = "Hurt"}}},
        {name = "hp2", hp = {upper = 50, lower = 0}, targets = {{group = "Face", option = "Bloody"}}},
    })
    local r = M3.resolve(cfg, {hp = 75})
    assert(r.drives["group:Face"] and math.abs(r.drives["group:Face"].chain - 0.5) < 1e-9)
    S.equal(r.drives["group:Face"].names, {"Hurt", "Bloody"})
    assert(r.status[2].kind == "active" and r.status[3].kind == "idle")
    r = M3.resolve(cfg, {hp = 25})
    assert(math.abs(r.drives["group:Face"].chain - 1.5) < 1e-9 and r.status[3].kind == "active")
    r = M3.resolve(cfg, {hp = 25, hit = true})
    assert(r.drives["group:Face"] == nil, "a higher normal state claims the layer")
    assert(r.targets[2][1].kind == "lose" and r.targets[2][1].by == 1)
end

-- ============================================================ OpsV3
do
    local cfg = cfg3({st("fight", "battle", {{group = "Coat", option = "Wear"}}, {base = "Shirt"})})
    -- 改名牵动引用
    assert(OpsV3.rename_group(cfg, "Coat", "Jacket"))
    assert(cfg.conditions.states[1].targets[1].group == "Jacket")
    assert(OpsV3.rename_option(cfg, "Jacket", "Wear", "On"))
    assert(cfg.conditions.states[1].targets[1].option == "On")
    local g = M3.find_group(cfg, "Jacket")
    assert(g.active == "On" and g.order[#g.order] == "On" or g.order[1] == "On")
    assert(OpsV3.rename_base(cfg, "Shirt", "T"))
    assert(cfg.conditions.states[1].base == "T" and cfg.base.presets.T)
    assert(not OpsV3.rename_group(cfg, "Jacket", "Face"), "name collision rejected")

    -- 选项可以写任何材质(没有作用域限制),包括别的组也在写的
    assert(OpsV3.set_option_material(cfg, "Jacket", "On", "body", "sleeve", "on"))
    assert(g.options.On.body.materials.sleeve == true)
    assert(OpsV3.set_option_material(cfg, "Jacket", "On", "head", "b1", "off"), "a material may be written by several groups")
    assert(g.options.On.head.materials.b1 == false)
    assert(OpsV3.set_option_material(cfg, "Jacket", "On", "head", "b1", "none"))
    assert(g.options.On.head == nil, "clearing the last material drops the slot")
    assert(OpsV3.set_option_material(cfg, "Jacket", "Torn", "body", "j", "none"))
    assert(g.options.Torn.body == nil, "empty slot table dropped")
    assert(not OpsV3.set_option_material(cfg, "Nope", "On", "body", "j", "on"), "unknown group")
    assert(OpsV3.scope_add == nil and OpsV3.scope_set == nil, "scope editing is gone")

    -- 选项增删
    local _, _, name = OpsV3.new_option(cfg, "Face")
    assert(name == "1" and M3.find_group(cfg, "Face").active == "1")
    local _, _, dup = OpsV3.duplicate_option(cfg, "Face", "Hurt")
    assert(dup == "Hurt_1" and M3.find_group(cfg, "Face").options.Hurt_1.head.materials.b1 == true)
    assert(OpsV3.delete_option(cfg, "Face", "Hurt_1"))
    assert(OpsV3.set_manual(cfg, "Face", "Hurt") and M3.find_group(cfg, "Face").active == "Hurt")
    assert(not OpsV3.set_manual(cfg, "Face", "Missing"))
    assert(OpsV3.set_manual(cfg, "base", "Full"))

    -- 条件状态
    local _, _, idx = OpsV3.new_state(cfg, "new")
    assert(idx == 2)
    assert(OpsV3.add_condition(cfg, 2, {type = "hit"}))
    assert(OpsV3.set_state_target(cfg, 2, "Face", "Hurt"))
    assert(OpsV3.set_state_target(cfg, 2, "Face", "Bloody") and #cfg.conditions.states[2].targets == 1)
    assert(not OpsV3.change_target_group(cfg, 2, 1, "Missing"))
    assert(OpsV3.change_target_group(cfg, 2, 1, "Jacket"))
    S.equal(cfg.conditions.states[2].targets, {{group = "Jacket", option = g.order[1]}})
    assert(OpsV3.set_state_field(cfg, 2, "exclusive", true))
    assert(not OpsV3.set_state_field(cfg, 2, "logic", "XOR"))
    assert(OpsV3.set_state_field(cfg, 2, "fade_in", 99) and cfg.conditions.states[2].fade_in == 30)
    assert(OpsV3.set_state_hp(cfg, 2, {upper = 120, lower = -3}))
    S.equal(cfg.conditions.states[2].hp, {upper = 100, lower = 0, invert = false})
    assert(OpsV3.set_state_base(cfg, 2, "Full") and not OpsV3.set_state_base(cfg, 2, "Missing"))
    assert(OpsV3.move_state(cfg, 2, 1) and cfg.conditions.states[1].name == "new")
    assert(not OpsV3.move_state(cfg, 1, 5))
    assert(OpsV3.delete_condition(cfg, 1, 1) and #cfg.conditions.states[1].conditions == 0)
    assert(OpsV3.remove_state_target(cfg, 1, 1) and #cfg.conditions.states[1].targets == 0)
    assert(OpsV3.delete_state(cfg, 1) and #cfg.conditions.states == 1)
    assert(OpsV3.set_auto(cfg, false) and cfg.conditions.auto == false)
    assert(OpsV3.delete_group(cfg, "Face") and not M3.find_group(cfg, "Face"))
end

-- ============================================================ TransformManager.resolve 走 v3
do

    local saved_all, saved_usable = Utils.all_enabled_preset, TM.usable_slots
    Utils.all_enabled_preset = function()
        return {body = {materials = {a = true, j = true, x = true}}, head = {materials = {b1 = true, b2 = true}}}
    end
    TM.usable_slots = function() return {body = true, head = true} end
    local cfg = cfg3({
        st("fight", "battle", {{group = "Coat", option = "Torn"}}, {base = "Shirt", fade_in = 0.4, fade_out = 1}),
    }, {armor_mirrors_body = true})
    M3.find_group(cfg, "Face").active = "Hurt"
    local resolved, changed, info = TM.resolve("t1", cfg, {}, nil)
    S.equal(resolved.body.materials, {a = true, j = true, x = true})
    S.equal(resolved.head.materials, {b1 = true, b2 = true})
    S.equal(resolved.armor.materials, resolved.body.materials, "armor mirrors body")
    assert(changed and info.owner.head.b1 == "group:Face" and info.owner.body.j == "group:Coat")
    assert(info.layers["group:Face"].prio == nil, "manual pick has no priority")
    local _, again = TM.resolve("t1", cfg, {}, nil)
    assert(not again, "same picks = unchanged")

    TM.resolve("t10", cfg, {}, nil)
    TM.forget_target("t1")
    local _, fresh = TM.resolve("t1", cfg, {}, nil)
    local _, sibling = TM.resolve("t10", cfg, {}, nil)
    assert(fresh and not sibling, "retiring one instance preserves its sibling")

    resolved, changed, info = TM.resolve("t1", cfg, {battle = true}, nil)
    assert(changed and resolved.body.materials.a == false and resolved.body.materials.j == false)
    assert(info.owner.body.a == "base" and info.layers.base.prio == 1)
    local tr = info.layers.base.rule
    assert(tr.dissolve_enabled and tr.dissolve_hide_time == 0.4 and tr.dissolve_show_time == 1)
    assert(info.v3.status[1].kind == "active")
    Utils.all_enabled_preset, TM.usable_slots = saved_all, saved_usable
end

-- ============================================================ 武器显示
do
    local cfg = cfg3({
        st("aim", "aim", {}, {weapons = "all"}),
        st("walk", "walk", {{group = "Coat", option = "Torn"}}, {weapons = "stowed"}),
        st("junk", "x", {}, {weapons = "bogus"}),
    })
    assert(cfg.conditions.states[3].weapons == nil, "unknown weapons mode dropped")
    local r = M3.resolve(cfg, {})
    assert(r.weapons == nil, "no state -> nil (global switch decides)")
    r = M3.resolve(cfg, {walk = true})
    assert(r.weapons == "stowed" and r.targets[2].weapons.kind == "win" and r.status[2].kind == "active")
    r = M3.resolve(cfg, {aim = true, walk = true})
    assert(r.weapons == "all", "higher state wins weapons")
    assert(r.targets[2].weapons.kind == "lose" and r.targets[2].weapons.by == 1)
    assert(r.status[2].kind == "partial", "coat still won, weapons lost")
    -- 只有武器目标的状态输了 = 被覆盖
    cfg.conditions.states[1], cfg.conditions.states[2] = cfg.conditions.states[2], cfg.conditions.states[1]
    r = M3.resolve(cfg, {aim = true, walk = true})
    assert(r.weapons == "stowed" and r.status[2].kind == "outranked")
    -- 独占状态挡住后面的武器目标
    cfg.conditions.states[1].exclusive = true
    cfg.conditions.states[1].weapons = nil
    r = M3.resolve(cfg, {aim = true, walk = true})
    assert(r.weapons == nil and r.targets[2].weapons.kind == "lose")
    -- 血量状态:进入区间才认领
    local hcfg = cfg3({{name = "hurt", hp = {upper = 50, lower = 0}, targets = {}, weapons = "all"}})
    assert(M3.resolve(hcfg, {hp = 80}).weapons == nil)
    r = M3.resolve(hcfg, {hp = 30})
    assert(r.weapons == "all" and r.status[1].kind == "active")
    -- OpsV3
    assert(OpsV3.set_state_weapons(hcfg, 1, "stowed") and hcfg.conditions.states[1].weapons == "stowed")
    assert(not OpsV3.set_state_weapons(hcfg, 1, "stowed"), "unchanged")
    assert(not OpsV3.set_state_weapons(hcfg, 1, "nope"), "bad mode rejected")
    assert(OpsV3.set_state_weapons(hcfg, 1, "") and hcfg.conditions.states[1].weapons == nil)
    assert(not OpsV3.set_state_weapons(hcfg, 9, "all"), "bad index")
end

-- ============================================================ 部位批量设置
do
    local cfg = M3.new_config()
    cfg.base.presets.A = {body = {materials = {a = true, b = false}}}
    cfg.groups = {{name = "G", options = {O = {body = {materials = {a = true, b = false}}}}, order = {"O"}, active = "O"}}
    local items = {{slot = "body", material = "a"}, {slot = "body", material = "b"}, {slot = "body", material = "c"}}
    local base = cfg.base.presets.A.body.materials
    -- 整套造型:反选时没存的按开算;没有「—」
    assert(OpsV3.bulk_materials(cfg, "base", "A", items, "invert"))
    assert(base.a == false and base.b == true and base.c == false, "base invert, unset counts as on")
    assert(not OpsV3.bulk_materials(cfg, "base", "A", items, "none"), "base has no none")
    assert(OpsV3.bulk_materials(cfg, "base", "A", items, "on") and base.a and base.b and base.c)
    assert(not OpsV3.bulk_materials(cfg, "base", "A", items, "on"), "nothing changed")
    assert(OpsV3.bulk_materials(cfg, "base", "A", items, "off") and base.a == false and base.b == false and base.c == false)
    -- 状态组:反选只翻开 / 关,「—」不动
    local opt = cfg.groups[1].options.O
    assert(OpsV3.bulk_materials(cfg, "G", "O", items, "invert"))
    assert(opt.body.materials.a == false and opt.body.materials.b == true and opt.body.materials.c == nil, "group invert keeps none")
    assert(OpsV3.bulk_materials(cfg, "G", "O", items, "on") and opt.body.materials.c == true)
    assert(OpsV3.bulk_materials(cfg, "G", "O", items, "none") and opt.body == nil, "all none drops the slot")
    assert(not OpsV3.bulk_materials(cfg, "G", "O", items, "invert"), "inverting nothing changes nothing")
    -- 只动给出的材质
    opt.head = {materials = {h = true}}
    assert(OpsV3.bulk_materials(cfg, "G", "O", {{slot = "body", material = "a"}}, "off"))
    assert(opt.head.materials.h == true and opt.body.materials.a == false)
    assert(not OpsV3.bulk_materials(cfg, "G", "Nope", items, "on") and not OpsV3.bulk_materials(cfg, "G", "O", items, "flip"))
end

-- ============================================================ 双语显示名
do
    local Ops = require("ArmorVariantManager_Core.Games.RE4.Ops")
    local cfg = M3.normalize({
        version = 3,
        base = {presets = {["日常"] = {}, ["战斗"] = {}}, order = {"日常", "战斗"}, active = "日常",
            names_en = {["日常"] = "Daily", ["不存在"] = "Ghost", ["战斗"] = ""}},
        groups = {{name = "头发", name_en = "Hair", options = {["长"] = {}, ["短"] = {}}, order = {"长", "短"}, active = "长",
            names_en = {["长"] = "Long", ["没有"] = "x", ["短"] = 3}}},
        conditions = {states = {{name = "受伤", name_en = "Hurt", conditions = {}, targets = {}},
            {name = "无英文", name_en = "", conditions = {}, targets = {}}}},
    })
    local g = cfg.groups[1]
    -- 清洗:只留指向现有项的非空字符串
    assert(cfg.base.names_en["日常"] == "Daily" and cfg.base.names_en["不存在"] == nil and cfg.base.names_en["战斗"] == nil)
    assert(g.name_en == "Hair" and g.names_en["长"] == "Long" and g.names_en["没有"] == nil and g.names_en["短"] == nil)
    assert(cfg.conditions.states[1].name_en == "Hurt" and cfg.conditions.states[2].name_en == nil)
    -- 显示:英文界面有英文名才用,其他情况用名字
    assert(M3.base_label(cfg, "日常", "en") == "Daily" and M3.base_label(cfg, "日常", "zh") == "日常")
    assert(M3.base_label(cfg, "战斗", "en") == "战斗")
    assert(M3.group_label(g, "en") == "Hair" and M3.group_label(g, "zh") == "头发")
    assert(M3.option_label(g, "长", "en") == "Long" and M3.option_label(g, "短", "en") == "短")
    assert(M3.group_label_of(cfg, "头发", "en") == "Hair" and M3.group_label_of(cfg, "没这组", "en") == "没这组")
    assert(M3.option_label_of(cfg, "头发", "长", "en") == "Long" and M3.option_label_of(cfg, "没这组", "长", "en") == "长")
    assert(M3.state_label(cfg.conditions.states[1], "en") == "Hurt" and M3.state_label(cfg.conditions.states[2], "en") == "无英文")
    -- 英文名表全空时不留字段
    -- 调色方案和材质备注
    local pal = M3.normalize({version = 3, palettes = {["夜间"] = {}, ["白天"] = {}}, palette_order = {"夜间", "白天"}, palette_active = "夜间",
        palette_names_en = {["夜间"] = "Night", ["没有"] = "x"},
        material_notes = {body = {Coat = "外套", Tie = "领带"}}, material_notes_en = {body = {Coat = "Coat", Tie = ""}, head = {Lens = "Lens"}, hair = {}}})
    assert(pal.palette_names_en["夜间"] == "Night" and pal.palette_names_en["没有"] == nil)
    assert(M3.palette_label(pal, "夜间", "en") == "Night" and M3.palette_label(pal, "夜间", "zh") == "夜间" and M3.palette_label(pal, "白天", "en") == "白天")
    assert(OpsV3.rename_palette(pal, "夜间", "Dusk", "en") and pal.palettes["夜间"] and pal.palette_names_en["夜间"] == "Dusk" and pal.palette_active == "夜间")
    assert(OpsV3.rename_palette(pal, "夜间", "晚上", "zh") and pal.palette_names_en["晚上"] == "Dusk" and pal.palette_names_en["夜间"] == nil and pal.palette_active == "晚上")
    assert(OpsV3.rename_palette(pal, "白天", "Day", "en") and pal.palettes.Day, "no English name: the name itself changes")
    assert(OpsV3.delete_palette(pal, "晚上") and pal.palette_names_en["晚上"] == nil)
    assert(pal.material_notes_en.body.Tie == nil and pal.material_notes_en.hair == nil)
    assert(M3.note_of(pal, "body", "Coat", "en") == "Coat" and M3.note_of(pal, "body", "Coat", "zh") == "外套")
    assert(M3.note_of(pal, "body", "Tie", "en") == "领带" and M3.note_of(pal, "head", "Lens", "zh") == nil and M3.note_of(pal, "armor", "x", "en") == nil)
    assert(Ops.set_note(pal, "body", "Coat", "Jacket", "en") and pal.material_notes_en.body.Coat == "Jacket" and pal.material_notes.body.Coat == "外套")
    assert(Ops.set_note(pal, "body", "Coat", "大衣", "zh") and pal.material_notes.body.Coat == "大衣" and pal.material_notes_en.body.Coat == "Jacket")
    assert(Ops.set_note(pal, "body", "Coat", "", "en") and M3.note_of(pal, "body", "Coat", "en") == "大衣")
    assert(Ops.set_note(pal, "body", "Tie", "Tie", "en") and pal.material_notes.body.Tie == "Tie")
    local plain = M3.normalize({version = 3, palettes = {A = {}}, palette_names_en = {}, material_notes_en = {body = {}}})
    assert(plain.palette_names_en == nil and plain.material_notes_en == nil)

    local bare = M3.normalize({version = 3, base = {presets = {A = {}}, order = {"A"}, names_en = {}}})
    assert(bare.base.names_en == nil)

    -- 改名:英文界面且有英文名 → 只改英文名,引用键不动
    cfg.conditions.states[1].targets = {{group = "头发", option = "长"}}
    cfg.conditions.states[1].base = "日常"
    assert(OpsV3.rename_base(cfg, "日常", "Everyday", "en"))
    assert(cfg.base.presets["日常"] and cfg.base.names_en["日常"] == "Everyday" and cfg.conditions.states[1].base == "日常")
    assert(not OpsV3.rename_base(cfg, "日常", "Everyday", "en"), "same English name is a no-op")
    assert(OpsV3.rename_group(cfg, "头发", "Hairstyle", "en") and g.name == "头发" and g.name_en == "Hairstyle")
    assert(OpsV3.rename_option(cfg, "头发", "长", "Longer", "en") and g.options["长"] and g.names_en["长"] == "Longer")
    assert(OpsV3.rename_state(cfg, 1, "Injured", "en") and cfg.conditions.states[1].name == "受伤"
        and cfg.conditions.states[1].name_en == "Injured")
    -- 没有英文名的项,英文界面改的是名字本身,不凭空加英文名
    assert(OpsV3.rename_option(cfg, "头发", "短", "Short", "en") and g.options.Short and g.names_en.Short == nil)
    assert(OpsV3.rename_state(cfg, 2, "Plain", "en") and cfg.conditions.states[2].name == "Plain" and cfg.conditions.states[2].name_en == nil)
    -- 中文界面改名字本身,英文名跟着键走
    assert(OpsV3.rename_base(cfg, "日常", "平时", "zh") and cfg.base.names_en["平时"] == "Everyday" and cfg.base.names_en["日常"] == nil)
    assert(cfg.conditions.states[1].base == "平时")
    assert(OpsV3.rename_option(cfg, "头发", "长", "长发", "zh") and g.names_en["长发"] == "Longer" and g.names_en["长"] == nil)
    assert(cfg.conditions.states[1].targets[1].option == "长发")
    assert(OpsV3.rename_group(cfg, "头发", "发型") and g.name == "发型" and g.name_en == "Hairstyle")
    -- 复制:副本的英文名带同样的后缀;删除:英文名一起去掉
    assert(Ops.duplicate_preset(cfg.base, "平时") and cfg.base.names_en["平时_1"] == "Everyday_1")
    assert(OpsV3.duplicate_option(cfg, "发型", "Short") and g.names_en.Short_1 == nil, "no English name, none copied")
    assert(OpsV3.delete_option(cfg, "发型", "长发") and g.names_en["长发"] == nil)
    assert(OpsV3.delete_base(cfg, "平时") and cfg.base.names_en["平时"] == nil and cfg.base.names_en["平时_1"] == "Everyday_1")
end

print("PASS: v3 normalize, v2 migration equivalence (16 condition combinations, picks and final materials), overlapping groups, claims / partial / exclusive / broken / paused, hold, HP chains, OpsV3 edits and bilingual display names")

-- 运行时缓存只跨帧复用静态选择。编辑器、动态条件和实例变化仍实时生效。
do
    local cfg = cfg3({})
    local first, changed, one = TM.resolve("static", cfg, {}, nil, true)
    local second, again, two = TM.resolve("static", cfg, {}, nil, true)
    assert(changed and not again and first == second and one.manual and one.manual == two.manual)
    local _, sibling, other = TM.resolve("static2", cfg, {}, nil, true)
    assert(sibling and other.manual == one.manual)
    cfg.base.active = "Shirt"
    local _, _, edit = TM.resolve("reff:static", cfg, {}, nil)
    assert(edit.picks.base == "Shirt" and not edit.manual)
    TM.invalidate()
    local _, updated, three = TM.resolve("static", cfg, {}, nil, true)
    assert(updated and three.picks.base == "Shirt" and three.manual ~= one.manual)
    TM.forget_target("static")
    assert(select(2, TM.resolve("reff:static", cfg, {}, nil)))
    local dynamic = cfg3({st("fight", "battle", {}, {base="Shirt"})})
    dynamic.conditions.auto = false
    local _, _, paused = TM.resolve("auto", dynamic, {battle=true}, nil, true)
    assert(paused.manual and paused.picks.base == "Full")
    dynamic.conditions.auto = true
    local _, hit, active = TM.resolve("auto", dynamic, {battle=true}, nil, true)
    assert(hit and not active.manual and active.picks.base == "Shirt")
    local _, back, idle = TM.resolve("auto", dynamic, {}, nil, true)
    assert(back and idle.picks.base == "Full")
    -- 条件状态全部停用和没有条件一样复用;启用任意一个立刻恢复逐帧解算,再停用又回到手动选择
    dynamic.conditions.states[1].enabled = false
    local _, _, off = TM.resolve("auto", dynamic, {battle=true}, nil, true)
    local _, still, off2 = TM.resolve("auto", dynamic, {battle=true}, nil, true)
    assert(off.manual and off2.manual == off.manual and not still and off.picks.base == "Full")
    assert(off.v3.status[1].kind == "off")
    dynamic.conditions.states[1].enabled = true
    local _, on, live = TM.resolve("auto", dynamic, {battle=true}, nil, true)
    assert(on and not live.manual and live.picks.base == "Shirt")
end
print("PASS: runtime manual plan reuse, per-instance state, edits and dynamic conditions")
