-- RE4 调色盘:映射清洗与识别(主映射 + 附加映射、优先级、外部覆盖内置、generic 兜底)、
-- 配置的写入 / 取消 / 清洗,以及写到 mesh 上:原值缓存、只动改过的分量、取消后还原、Dissolve_Flag 同步。
local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path

_G.sdk = { find_type_definition = function() return nil end, is_managed_object = function() return false end }
_G.Vector4f = { new = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end }
local Palette = require("ArmorVariantManager_Core.Games.RE4.Palette")
local Builtin = require("ArmorVariantManager_Core.Games.RE4.PaletteProfiles")
local M3 = require("ArmorVariantManager_Core.Games.RE4.ModelV3")

local function near(a, b) return math.abs(a - b) < 1e-6 end

-- ---------------------------------------------------------------- 内置映射
local profiles, by_id = Palette.load_profiles(Builtin, {})
assert(by_id.re4_liltoon and by_id.re4_transparent and by_id.re4_dissolve, "three built-in profiles")
assert(by_id.re4_dissolve.addon and not by_id.re4_liltoon.addon)
local entries = 0
for _, g in ipairs(by_id.re4_liltoon.groups) do entries = entries + #g.params end
assert(entries == 114, "lilToon profile keeps all 114 entries, got " .. entries)
assert(#by_id.re4_liltoon.sections == 5 and by_id.re4_liltoon.groups[1].section == "color", "sections and group sections survive cleaning")
for _, p in ipairs(profiles) do
    local known = {}
    for _, s in ipairs(p.sections) do known[s.id] = true end
    for _, g in ipairs(p.groups) do assert(known[g.section], p.id .. ": group " .. g.id .. " has a declared section") end
end

local F, F4 = Palette.TYPE_FLOAT, Palette.TYPE_FLOAT4
local liltoon = { LIL_Switch = F4, BaseColor = F4, LIL_ShadowColor = F4, LIL_ShadowParam = F4, Metallic = F }
local lil_dis = { LIL_Switch = F4, BaseColor = F4, Dissolve_Rate = F4, Dissolve_Flag = F4, Dissolve_Edge = F4 }
local glass = { LIL_EmissionParam = F4, Bulb_Color = F4, BaseColor = F4, Alpha = F, Dissolve_Rate = F4, Dissolve_Flag = F4 }
local vanilla = { BaseColor = F4, RimColor = F4, Metallic = F, Wind_SpeedXYZ = F4 }

local main, addons = Palette.match(profiles, liltoon)
assert(main.id == "re4_liltoon" and #addons == 0, "plain lilToon")
main, addons = Palette.match(profiles, lil_dis)
assert(main.id == "re4_liltoon" and #addons == 1 and addons[1].id == "re4_dissolve", "dissolve lilToon gets the addon")
main, addons = Palette.match(profiles, glass)
assert(main.id == "re4_transparent" and #addons == 1, "transparent + dissolve addon")
main, addons = Palette.match(profiles, vanilla)
assert(main == nil and #addons == 0, "vanilla material has no profile")

-- lilToon v2(RE4_lilToon2 / RE9_lilToon_Record):单义参数名,v1 映射认不出,v2 映射与溶解附加映射认得出
do
    assert(by_id.liltoon_v2 and not by_id.liltoon_v2.addon, "v2 profile is built in")
    local v2 = { BaseColor = F4, LIL_Auto_LightDir = F4, LIL_ShadowStrength = F, LIL_ShadowColor = F4, LIL_RecordLit = F }
    local m, ad = Palette.match(profiles, v2)
    assert(m.id == "liltoon_v2" and #ad == 0, "plain v2 lilToon")
    v2.Dissolve_Rate, v2.Dissolve_Flag = F4, F4
    m, ad = Palette.match(profiles, v2)
    assert(m.id == "liltoon_v2" and #ad == 1 and ad[1].id == "re4_dissolve_v2", "directional v2 gets a separate addon")
    local mode = ad[1].groups[1].params[1]
    assert(mode.param == "Dissolve_Flag" and mode.kind == "enum" and #ad[1].enums[mode.enum] == 4)
    local glow
    for _, field in ipairs(ad[1].groups[1].params) do
        if field.param == "Dissolve_Flag" and field.component == "w" then glow = field end
    end
    assert(glow.kind == "enum" and ad[1].enums[glow.enum][3].value == 2)
    assert(glow.legacy.kind == "float" and glow.legacy.max == 1)
    assert(Palette.discrete_params(profiles)["Dissolve_Flag|w"])
    assert(by_id.re4_dissolve.groups[1].params[1].kind == "bool", "legacy flag is still boolean")
    -- 写深度的半透明模板:共有参数走 v2 映射,独有参数由附加映射补上
    local depth = { BaseColor = F4, LIL_Auto_LightDir = F4, LIL_ShadowStrength = F, ShallowColor = F4, VolumeBlend = F, RoughTransparent_Blur = F, Alpha = F }
    m, ad = Palette.match(profiles, depth)
    assert(m.id == "liltoon_v2" and #ad == 1 and ad[1].id == "liltoon_v2_transparent_depth", "translucent v2 lilToon gets the addon")
    depth.Dissolve_Rate, depth.Dissolve_Flag = F4, F4
    depth.Cloth_ON, depth.use_DamagemaskON, depth.use_Damagemask_SecondaryUV = F, F, F
    depth.UseRecode, depth.Rec_use_SecondaryUV, depth.Rec_RTTChannelControl = F, F, F4
    m, ad = Palette.match(profiles, depth)
    assert(#ad == 3 and m.id == "liltoon_v2")
    local damage = by_id.liltoon_v2_cloth_damage.groups[1].params
    assert(damage[1].param == "Cloth_ON" and damage[1].label.zh == "受击破洞")
    assert(Builtin.params.Cloth_ON[1].label.zh == "受击破洞")
    assert(#damage == 6 and damage[6].component == "y" and Palette.entry_usable(damage[6], depth))
    m = Palette.match(profiles, liltoon)
    assert(m.id == "re4_liltoon", "v1 lilToon still uses the v1 profile")
    local names = {}
    for _, g in ipairs(by_id.liltoon_v2.groups) do
        for _, e in ipairs(g.params) do names[e.param] = true end
    end
    for _, old in ipairs({ "LIL_Switch", "LIL_Light", "LIL_ShadowParam", "LIL_RimParam", "LIL_LightDir", "LIL_Time" }) do
        assert(not names[old], "v2 profile has no v1 name " .. old)
    end
    assert(names.LIL_RecordLit and names.LIL_MatCapZRotCancel and names.LIL_UseShadow1Tex, "v2-only parameters are mapped")
end
-- 受击痕迹不依赖受击破洞。颜色编辑只占 RGB，w 单独控制亮度或宽度。
do
    local has = { LIL_HitRate=F4, LIL_HitRange=F4, LIL_HitColor=F4, LIL_HitAnim=F4, LIL_HitEdge=F4 }
    local _, ad = Palette.match(profiles, has)
    assert(#ad == 1 and ad[1].id == "liltoon_v2_hit")
    local hit, fields = ad[1], {}
    for _, group in ipairs(hit.groups) do
        assert(group.section == "hit")
        for _, e in ipairs(group.params) do
            assert(Palette.entry_usable(e, has))
            local key = e.param .. "|" .. (e.component or e.channels)
            assert(not fields[key], key)
            fields[key] = e
        end
    end
    for param in pairs(has) do
        local rgb = param == "LIL_HitColor" or param == "LIL_HitEdge"
        for _, ch in ipairs(rgb and {"rgb", "w"} or {"x","y","z","w"}) do
            local e = assert(fields[param .. "|" .. ch])
            if param == "LIL_HitRate" and (ch == "y" or ch == "w") then
                local opts = hit.enums[e.enum]
                assert(e.kind=="enum" and #opts==(ch=="y" and 4 or 2))
                for i, opt in ipairs(opts) do assert(opt.value==i-1) end
            else
                assert(e.kind==(ch=="rgb" and "color" or "float"))
            end
        end
    end
    local steps = Palette.discrete_params(ad)
    assert(steps["LIL_HitRate|y"] and steps["LIL_HitRate|w"] and not steps["LIL_HitRate|x"])
end

local gen = Palette.generic(vanilla)
assert(#gen == 2 and gen[1] == "BaseColor" and gen[2] == "RimColor", "generic lists *Color float4 only, sorted")

-- 按参数名回退:原版母材质加了溶解参数,签名对不上 → 借最接近的原版映射的含义,溶解交给附加映射,其余原样列出
do
    local base = by_id.auto_character_default
    local mod = { Dissolve_Rate = F4, Dissolve_Flag = F4, Dissolve_Edge = F4, My_Unknown = F, My_TintColor = F4, My_Vec = F4 }
    local nbase = 0
    for _, g in ipairs(base.groups) do
        for _, e in ipairs(g.params) do
            if not mod[e.param] then nbase = nbase + 1 end
            mod[e.param] = (e.kind == "float" and not e.component) and F or F4
        end
    end
    local m, ad = Palette.match(profiles, mod)          -- 不给 master:模拟认不出母材质
    assert(m == nil and #ad == 1 and ad[1].id == "re4_dissolve", "modified vanilla material: no main, dissolve addon only")
    local fb = Palette.fallback(profiles, mod, ad)
    assert(fb and fb.fallback and fb.id:match("^avm%.fallback%."), "fallback profile built")
    assert(fb.id == Palette.fallback(profiles, mod, ad).id, "same parameter table gives the same id")
    local owners, unmapped, dissolve_listed = {}, nil, false
    for _, g in ipairs(fb.groups) do
        if g.id == "unmapped" then unmapped = g end
        for _, e in ipairs(g.params) do
            if e.param == "Dissolve_Flag" or e.param == "Dissolve_Edge" or e.param == "Dissolve_Rate" then dissolve_listed = g.id .. ":" .. e.param end
            if g.id ~= "unmapped" then owners[g.id:match("^(.-)/")] = true end
            if e.enum then assert(fb.enums[e.enum], "borrowed enum is carried over: " .. e.enum) end
        end
    end
    assert(owners.auto_character_default, "closest vanilla profile lends its meanings")
    assert(not dissolve_listed, "addon parameters are not repeated: " .. tostring(dissolve_listed))
    assert(unmapped and unmapped.tier == "other", "unknown parameters go to the other tier")
    local kinds = {}
    for _, e in ipairs(unmapped.params) do kinds[e.param] = e.kind end
    assert(kinds.My_Unknown == "float" and kinds.My_TintColor == "color" and kinds.My_Vec == "vec", "raw params typed by name and type")
    for _, g in ipairs(fb.groups) do
        if g.section then
            local ok = false
            for _, s in ipairs(fb.sections) do if s.id == g.section then ok = true end end
            assert(ok, "fallback group section is declared: " .. g.section)
        end
    end
    -- 被映射 ignore 的参数不进「未识别」
    local ign
    for _, p in ipairs(profiles) do if p.ignore[1] then ign = p.ignore[1]; break end end
    if ign then
        local only = { [ign] = F4, Other = F }
        local fb2 = Palette.fallback(profiles, only, {})
        for _, e in ipairs(fb2.groups[#fb2.groups].params) do assert(e.param ~= ign, "ignored parameter stays hidden") end
    end
    assert(Palette.fallback(profiles, {}, {}) == nil, "nothing to list → nil")
end

-- 能不能用:类型要对得上
local e_color = { param = "BaseColor", kind = "color" }
local e_comp = { param = "LIL_ShadowParam", kind = "float", component = "x" }
local e_float = { param = "Metallic", kind = "float" }
assert(Palette.entry_usable(e_color, liltoon) and Palette.entry_usable(e_comp, liltoon) and Palette.entry_usable(e_float, liltoon))
assert(not Palette.entry_usable({ param = "Metallic", kind = "color" }, liltoon), "float param cannot be a colour")
assert(not Palette.entry_usable({ param = "BaseColor", kind = "float" }, liltoon), "float4 needs a component")
assert(not Palette.entry_usable(e_color, {}), "missing param")

-- 外部映射:同 id 覆盖内置;优先级更高的先命中;格式不对的丢掉
local custom = { id = "my_toon", priority = 200, match = { all = { "LIL_Switch" }, none = { "Dissolve_Rate" } },
    groups = { { id = "a", params = { { param = "BaseColor", kind = "color" }, { param = "X", kind = "nope" } } } } }
local override = { id = "re4_transparent", priority = 100, match = { all = { "Bulb_Color" } }, groups = { { id = "b", params = { { param = "Alpha", kind = "float" } } } } }
local broken = { id = "bad", match = {}, groups = {} }
local p2, by2 = Palette.load_profiles(Builtin, { custom, override, broken, "junk" })
assert(by2.my_toon and #by2.my_toon.groups[1].params == 1, "invalid entries are dropped, the profile is kept")
assert(by2.bad == nil, "a profile without match rules is rejected")
assert(by2.re4_transparent.source == "data" and #by2.re4_transparent.groups == 1, "data profile replaces the built-in one with the same id")
assert(Palette.match(p2, liltoon).id == "my_toon", "higher priority wins")
assert(Palette.match(p2, lil_dis).id == "re4_liltoon", "none rule excludes")

-- ---------------------------------------------------------------- 配置
local cfg = {}
assert(Palette.set(cfg, { slot = "body", material = "Skin", param = "BaseColor", component = "x", value = 0.5 }))
assert(Palette.set(cfg, { slot = "body", material = "Skin", param = "BaseColor", component = "y", value = 0.25 }))
assert(Palette.set(cfg, { slot = "body", material = "Skin", param = "Metallic", value = 0.123456789 }))
assert(not Palette.set(cfg, { slot = "body", material = "Skin", param = "Metallic", value = 0.123456789 }), "same value is a no-op")
assert(not Palette.set(cfg, { slot = "body", material = "Skin", param = "BaseColor", component = "q", value = 1 }), "bad component")
assert(not Palette.set(cfg, { slot = "body", material = "Skin", param = "BaseColor", component = "x", value = 0 / 0 }), "NaN rejected")
local skin = cfg.palette.body.Skin
assert(skin.BaseColor.x == 0.5 and skin.BaseColor.y == 0.25 and skin.BaseColor.z == nil, "float4 stores only the changed components")
assert(near(skin.Metallic, 0.12346), "values are rounded to 1e-5")
assert(Palette.reset(cfg, "body", "Skin", "BaseColor", "x") and skin.BaseColor.x == nil and skin.BaseColor.y == 0.25)
assert(Palette.reset(cfg, "body", "Skin", "BaseColor", "y") and skin.BaseColor == nil, "last component removes the param")
assert(not Palette.reset(cfg, "body", "Skin", "BaseColor"), "nothing left to reset")
assert(Palette.reset(cfg, "body", "Skin") and cfg.palette.body == nil, "reset the whole material and drop empty tables")
local cleaned = Palette.clean({ body = { Skin = { A = 1, B = { x = 1, y = "no" }, C = { y = 0 / 0 }, D = "x" } }, hair = {} })
assert(cleaned.body.Skin.A == 1 and cleaned.body.Skin.B.x == 1 and cleaned.body.Skin.B.y == nil and cleaned.body.Skin.C == nil and cleaned.body.Skin.D == nil and cleaned.hair == nil)
-- ModelV3 一起清洗,空的不留;旧的常驻调色迁移成选中的「常驻」方案(见 re4_palette_schemes.lua)
assert(M3.normalize({ palette = { body = {} } }).palette == nil and M3.normalize({ palette = { body = {} } }).palettes == nil)
local migrated = M3.normalize({ palette = { body = { Skin = { A = 2 } } } })
assert(migrated.palette == nil and migrated.palettes[migrated.palette_active].body.Skin.A == 2)

-- ---------------------------------------------------------------- 写到 mesh 上
local function fake_mesh(mats)
    local m = { mats = mats, writes = 0 }
    function m:call(method, j, k, v)
        if method == "get_MaterialNum" then return #self.mats end
        local mat = self.mats[j + 1]
        if false then
        elseif method == "getMaterialName" then return mat.name
        elseif method == "getMaterialVariableNum" then return #mat.vars
        elseif method == "getMaterialVariableName" then return mat.vars[k + 1].name
        elseif method == "getMaterialVariableType" then return mat.vars[k + 1].t
        elseif method == "getMaterialFloat" then return mat.vars[k + 1].v
        elseif method == "getMaterialFloat4" then local x = mat.vars[k + 1].v; return { x = x[1], y = x[2], z = x[3], w = x[4] }
        elseif method == "setMaterialFloat" then mat.vars[k + 1].v = v; self.writes = self.writes + 1
        elseif method == "setMaterialFloat4" then mat.vars[k + 1].v = { v.x, v.y, v.z, v.w }; self.writes = self.writes + 1
        end
    end
    return m
end
local function var(mesh, j, name) for _, x in ipairs(mesh.mats[j + 1].vars) do if x.name == name then return x.v end end end
-- REFramework 的旧 Lua 绑定按数值子类型传参。破损开关来自 JSON 整数，而调色值一般已经是浮点数。
do
    local Effects = require("ArmorVariantManager_Core.Games.RE4.EffectSettings")
    local g = { hit_record_enabled = true }
    Effects.load(g)
    local coat = fake_mesh({
        { name = "Jacket", vars = { { name = "Cloth_ON", t = F, v = 0.0 } } },
        { name = "Belt", vars = { { name = "Cloth_ON", t = F, v = 0.0 } } },
    })
    local utils = { slots = function() return {"body"} end, get_mesh = function() return coat end,
        get_material_names = function() return {"Jacket", "Belt"} end }
    local scope, st = { ["body/Jacket"] = true }, {}
    local pal = { body = { Belt = { Cloth_ON = 1.0 } } }
    for _, n in ipairs({1, 0, 1}) do
        assert(Effects.edit(g, {op="field", key="Cloth_ON", value=n}))
        local merged = Effects.overlay(g, scope, {}, utils, pal)
        Palette.apply_mesh(coat, merged.body, st)
        local v = var(coat, 0, "Cloth_ON")
        assert(v == n and math.type(v) == "float", "setMaterialFloat needs a Lua float for Cloth_ON")
        assert(var(coat, 1, "Cloth_ON") == 1.0)
    end
    Palette.apply_mesh(coat, pal.body, st)
    assert(var(coat, 0, "Cloth_ON") == 0.0)
end

local mesh = fake_mesh({
    { name = "Skin", vars = { { name = "BaseColor", t = F4, v = { 1, 1, 1, 1 } }, { name = "Metallic", t = F, v = 0.2 },
                              { name = "Dissolve_Flag", t = F4, v = { 1, 0, 0, 0 } } } },
    { name = "Hair", vars = { { name = "BaseColor", t = F4, v = { 0.5, 0.5, 0.5, 1 } } } },
    { name = "Skin", vars = { { name = "BaseColor", t = F4, v = { 1, 1, 1, 1 } } } },   -- 同名材质
})
local state, synced = {}, {}
local function apply(ov) Palette.apply_mesh(mesh, ov, state, function(_, j, p, v) synced[#synced + 1] = { j, p, v } end) end

apply(nil)
assert(mesh.writes == 0, "nothing to do without overrides")
local rev0 = Palette.revision()
apply({ Skin = { BaseColor = { x = 0.2, z = 0.4 }, Metallic = 0.9 } })
assert(Palette.revision() > rev0, "revision goes up when values are written (the preview copy re-copies on change)")
local bc = var(mesh, 0, "BaseColor")
assert(near(bc[1], 0.2) and near(bc[2], 1) and near(bc[3], 0.4) and near(bc[4], 1), "only the overridden components change")
assert(near(var(mesh, 0, "Metallic"), 0.9) and near(var(mesh, 2, "BaseColor")[1], 0.2), "float written; same-named materials both follow")
assert(near(var(mesh, 1, "BaseColor")[1], 0.5), "other materials untouched")

-- 别的系统(溶解动画之类)改了没覆盖的分量:重写时保持它
mesh.mats[1].vars[1].v[2] = 0.7
apply({ Skin = { BaseColor = { x = 0.3 }, Metallic = 0.9 } })
bc = var(mesh, 0, "BaseColor")
assert(near(bc[1], 0.3) and near(bc[2], 0.7) and near(bc[3], 1), "z returns to its original once no longer overridden; y keeps the live value")

-- 取消全部覆盖:写回原值,之后不再写
apply(nil)
bc = var(mesh, 0, "BaseColor")
assert(near(bc[1], 1) and near(bc[3], 1) and near(var(mesh, 0, "Metallic"), 0.2), "originals restored")
local writes, rev1 = mesh.writes, Palette.revision()
apply(nil)
assert(Palette.revision() == rev1, "no writes, no new revision")
assert(mesh.writes == writes and next(state[tostring(mesh)].touched) == nil, "nothing tracked after restoring")

-- Dissolve_Flag:写入时回调(Main 用它同步溶解过渡的底值)
apply({ Skin = { Dissolve_Flag = { x = 0 } } })
assert(var(mesh, 0, "Dissolve_Flag")[1] == 0, "flag x written")
local last = synced[#synced]
assert(last[2] == "Dissolve_Flag" and last[3][1] == 0, "on_write receives the full written value")

-- 草稿
local draft = Palette.draft(mesh, 0)
assert(draft.groups[1].params[1].param == "BaseColor" and draft.groups[1].params[1].kind == "color" and draft.groups[1].params[2].kind == "float")

-- prune:换装后旧 mesh 的状态丢掉
Palette.prune(state, {})
assert(next(state) == nil)

-- 默认贴图失效:路径规范化、按签名认母材质、规则求值
assert(Palette.norm_texture("natives/STM/Systems\\Rendering\\NullBlack.tex.143221013") == "systems/rendering/nullblack")
assert(Palette.norm_texture("systems/rendering/NullBlack.tex") == "systems/rendering/nullblack" and Palette.norm_texture(nil) == nil)
local fx = Palette.effects_index({
    nulls = { "systems/rendering/nullblack", "systems/rendering/nullwhite" },
    masters = { { id = "m", params = 3, textures = { "MapB", "MapA" }, rules = {
        { "Glow", "xyz", "MapA", { 1 } }, { "Glow", "w", "MapB", { 2 } }, { "MapA_UV", "x", "MapA", "*" },
    } } },
})
assert(Palette.find_master(fx, 3, { MapA = "x", MapB = "y" }).id == "m", "signature match")
assert(Palette.find_master(fx, 99, { MapA = "x", MapB = "y" }).id == "m", "texture-set fallback when the param count differs")
assert(Palette.find_master(fx, 3, { MapA = "x" }) == nil, "different slots: unknown master")
local m = Palette.find_master(fx, 3, { MapA = "x", MapB = "y" })
assert(Palette.ineffective(fx, m, { MapA = "some/real/texture", MapB = "systems/rendering/nullblack" }) == nil, "real textures: nothing dead")
local dead = Palette.ineffective(fx, m, { MapA = "systems/rendering/nullblack", MapB = "systems/rendering/nullwhite" })
assert(dead.Glow.comps == "xyzw" and #dead.Glow.why == 2, "components merged across slots, both reasons kept")
assert(dead.MapA_UV.comps == "x", "'*' rule fires on any null texture")
dead = Palette.ineffective(fx, m, { MapA = "systems/rendering/nullwhite", MapB = false })
assert(dead.MapA_UV and dead.Glow == nil, "white MapA only kills the any-null rule")

-- 按母材质匹配(自动生成的原版映射):只在认出的母材质上命中,名字匹配的手写映射优先级更高
do
    local list = Palette.load_profiles({
        { id = "auto_x", priority = 10, match = { master = { "m/a.mmtr", "m/a_8weight.mmtr" } },
          groups = { { id = "base", params = { { param = "BaseColor", kind = "color", channels = "rgb" } } } } },
        { id = "hand", priority = 100, match = { all = { "LIL_Switch" } },
          groups = { { id = "main", params = { { param = "BaseColor", kind = "color", channels = "rgb" } } } } },
    })
    local has = { BaseColor = Palette.TYPE_FLOAT4 }
    assert(Palette.match(list, has, "m/a_8weight.mmtr").id == "auto_x", "shared-signature master matches the auto profile")
    assert(Palette.match(list, has, nil) == nil and Palette.match(list, has, "m/other.mmtr") == nil, "unknown master: no auto profile")
    has.LIL_Switch = Palette.TYPE_FLOAT4
    assert(Palette.match(list, has, "m/a.mmtr").id == "hand", "a hand-written match wins over the auto profile")
end
-- 内置映射里的自动原版映射:每份都按母材质匹配
local autos = 0
assert(type(Builtin.params) == "table" and next(Builtin.params), "built-in profiles ship a shared parameter dictionary")
for _, p in ipairs(Builtin.profiles) do
    if p.id:find("^auto_") then autos = autos + 1; assert(p.match.master and #p.match.master > 0 and p.priority < 100, p.id) end
end
assert(autos >= 10, "auto vanilla profiles shipped: " .. autos)

-- 真实规则(离线材质库):lilToon 的 LIL_EmissiveMap 绑 NullBlack 时自发光颜色失效
local Effects = require("ArmorVariantManager_Core.Games.RE4.MaterialEffects")
local fxr = Palette.effects_index(Effects)
do
    local count, mapped = 0, {}
    for _, master in ipairs(Effects.masters) do
        local id = master.id:match("/(re4_endfield[23]_[^/]+)%.mmtr$")
        if id then
            count = count + 1
            local p, tex, fields = assert(by_id[id]), {}, {}
            for _, t in ipairs(master.textures) do tex[t] = "custom/test" end
            for _, g in ipairs(p.groups) do
                for _, t in ipairs(g.slots or {}) do assert(tex[t], id .. " bad slot " .. t) end
                for _, e in ipairs(g.params) do
                    assert(e.label.zh and e.label.en and not e.param:find("_Auto_") and e.param ~= "EF_DebugView")
                    fields[e.param] = (fields[e.param] or "") .. (e.kind == "color" and "xyz" or e.component or "x")
                end
            end
            mapped[id] = fields
            local resolve = function(name)
                assert(master.path_required and name == "Part", "only identical layouts need a file lookup")
                return "SiInkV18\\" .. id:upper() .. ".MMTR.221007879"
            end
            assert(Palette.find_master(fxr, master.params, tex, resolve, "Part") == master, id)
            if master.path_required then
                assert(not Palette.find_master(fxr, master.params, tex))
                assert(not Palette.find_master(fxr, master.params, tex, function() return false end))
                assert(not Palette.find_master(fxr, master.params, tex, function() return "x/Other_" .. id .. ".mmtr" end))
            end
            if tex.EF_MatcapTex then tex.EF_MatcapTex = Palette.norm_texture("natives\\STM\\systems\\rendering\\NullBlack.tex.143221013") end
            if tex.EF_EmissionMap then tex.EF_EmissionMap = "systems/rendering/nullblack" end
            local dead = Palette.ineffective(fxr, master, tex) or {}
            if fields.EF_EmissionColor then assert(dead.EF_EmissionColor.comps == fields.EF_EmissionColor) end
            if id:find("_eye") then
                assert(dead.EF_MatcapColor.comps == "w" and not dead.EF_UseMatcap, "black RGB still has alpha one")
            end
        end
    end
    assert(count == 15)
    local cutout = { EF3_ClothTint=F4, EF3_ProbeControl=F4, EF3_AlphaClip=F, EF3_SourceP=F, EF_ClearCoatColor=F4 }
    assert(Palette.match(profiles, cutout).id == "re4_endfield3_cutoutforward")
    assert(mapped.re4_endfield3_cutoutforward.EF3_ClothTint == "xyzw")
    assert(mapped.re4_endfield3_cutoutforward.EF3_AlphaClip == "x")
    assert(not mapped.re4_endfield3_clothforward.EF3_AlphaClip)
    local stepped = Palette.discrete_params(profiles)
    assert(stepped.EF_EmotionIndex and not stepped.EF_UseMatcap and not stepped.EF_ClearCoat)
    assert(not stepped.couples.EF_ClearCoat and not stepped.couples["EF3_Adjustment|w"])
    local cloth = { EF3_ClothTint=F4, EF_ClearCoatColor=F4, EF3_ProbeControl=F4, EF3_SourceP=F }
    local common = Palette.match(profiles, cloth)
    assert(common.id == "re4_endfield3_shared")
    for _, g in ipairs(common.groups) do
        for _, e in ipairs(g.params) do assert(e.param ~= "EF_ClearCoatColor") end
    end
    for _, role in ipairs({"cloth", "outline", "sheer"}) do
        local id = "re4_endfield3_" .. role .. "forward"
        assert(Palette.match(profiles, cloth, "_chainsaw/mastermaterial/dimcirui/" .. id .. ".mmtr").id == id)
    end
    assert(mapped.re4_endfield3_outlineforward.EF_ClearCoatColor == "xyz")
    assert(not mapped.re4_endfield3_outlineforward.EF_ClearCoat and not mapped.re4_endfield3_outlineforward.EF_EmissionColor)
    assert(mapped.re4_endfield3_sheerforward.EF3_ClothTint == "xyzw" and mapped.re4_endfield3_clothforward.EF3_ClothTint == "xyz")
    local skin = { EF_SDFStrength=F, EF_EmotionBlend=F, EF_ToonNormal=F, EF_Auto_LightDir=F4 }
    assert(Palette.match(profiles, skin).id == "re4_endfield2_skin")
    skin.EF3_Body, skin.EF3_Response, skin.EF3_Auto_KeyDir = F, F, F4
    assert(Palette.match(profiles, skin).id == "re4_endfield3_skin")
    assert(not mapped.re4_endfield3_skinforward.BaseColor and mapped.re4_endfield3_skinforward.EF3_AdjustBlend == "xyzw")
    local forward = { EF3_Body=F, EF_SDFStrength=F, EF3_ProbeControl=F4, EF3_Adjustment=F4, EF3_NativeMode=F }
    local skin_forward = Palette.match(profiles, forward)
    assert(skin_forward.id == "re4_endfield3_skinforward")
    assert(mapped[skin_forward.id].EF3_NativeMode == "x" and stepped.EF3_NativeMode)
    for _, name in ipairs(skin_forward.ignore) do assert(name ~= "EF3_NativeMode") end
    for _, group in ipairs(skin_forward.groups) do
        for _, e in ipairs(group.params) do
            if e.param == "EF3_NativeMode" then
                assert(group.id == "local" and e.kind == "enum" and #e.options == 4)
                assert(Palette.entry_usable(e, forward) and not Palette.entry_usable(e, {}))
                for i, option in ipairs(e.options) do
                    assert(option.value == i - 1 and option.label.zh and option.label.en)
                end
            end
        end
    end
    local g = by_id.re4_endfield3_sheerforward.groups
    local old = g[1].note
    local annotated = Palette.bound_groups(g, { BaseDielectricMap = "custom/silk" })
    assert(annotated[1].note.zh:find("BaseDielectricMap = silk", 1, true) and g[1].note == old)
    local mesh = fake_mesh({{name="Line", vars={
        {name="EF_ClearCoatColor", t=F4, v={0.35, 1.5, 1, 0}}, {name="EF_Auto_LightDir", t=F4, v={1,0,0,1}}
    }}})
    local state = {}
    Palette.apply_mesh(mesh, {Line={EF_ClearCoatColor={y=2.2}}}, state)
    local line = var(mesh, 0, "EF_ClearCoatColor")
    assert(line[1] == 0.35 and line[2] == 2.2 and line[3] == 1 and mesh.writes == 1)
    Palette.apply_mesh(mesh, {}, state)
    assert(var(mesh, 0, "EF_ClearCoatColor")[2] == 1.5 and mesh.writes == 2)
    print("PASS: Endfield RE4 v2/v3 signatures, shared layouts, slots, channel-specific nulls and sparse restore")
end
local lil
for _, mm in ipairs(Effects.masters) do if mm.id:find("re4_liltoon.mmtr", 1, true) then lil = mm end end
local tex = {}
for _, n in ipairs(lil.textures) do tex[n] = "some/real/texture" end
assert(Palette.find_master(fxr, lil.params, tex) == lil, "lilToon recognised by its signature")
assert(Palette.ineffective(fxr, lil, tex) == nil, "all real textures: nothing dead")
tex.LIL_EmissiveMap = "systems/rendering/nullblack"
local d = Palette.ineffective(fxr, lil, tex)
assert(d and d.LIL_EmissionColor and d.LIL_EmissionColor.comps:find("x") and d.LIL_EmissionColor.why[1].texture == "LIL_EmissiveMap",
    "black emissive map kills the emission colour")
do
    local depth
    for _, mm in ipairs(Effects.masters) do if mm.id:find("re4_liltoon2_transparentdepth.mmtr", 1, true) then depth = mm end end
    assert(depth.params == 122 and #depth.textures == 24)
    local legacy, directional
    for _, mm in ipairs(Effects.masters) do
        if mm.id == depth.id and mm.params == 116 then legacy = mm end
        if mm.id:find("re4_liltoon2_transparentdepth_dissolve.mmtr", 1, true) then directional = mm end
    end
    local old, slots = {}, {}
    for _, n in ipairs(legacy.textures) do old[n] = "real" end
    assert(#legacy.textures == 20 and Palette.find_master(fxr, 116, old) == legacy)
    assert(directional.params == 129 and #directional.textures == 26)
    for _, n in ipairs(directional.textures) do slots[n] = "real" end
    assert(Palette.find_master(fxr, 129, slots) == directional)
    slots.Dissolve_Map, slots.Dissolve_NoiseMap = "systems/rendering/nullblack", "systems/rendering/nullblack"
    local inactive = Palette.ineffective(fxr, directional, slots)
    assert(not inactive.Dissolve_Limb and not inactive.Dissolve_Flag and inactive.Dissolve_Misc.comps == "z")
    local dt = {}
    for _, n in ipairs(depth.textures) do dt[n] = "some/real/texture" end
    assert(Palette.find_master(fxr, depth.params, dt) == depth, "translucent v2 lilToon recognised by its signature")
    dt.AlphaTranslucentOcclusionCavityMap = "systems/rendering/nullblack"
    local dd = Palette.ineffective(fxr, depth, dt)
    assert(dd and dd.Alpha and not dd.Metallic, "black ATOC map kills the opacity")
end


-- RE9:按名字哈希查贴图槽(TDB 没有 getMaterialTextureNum / Name),规则用 RE4 合并来的通用规则
-- 哈希值在 RE9 里核对过:WetMap_Tiling_Offset 查到变量 3,NormalRoughnessMap 查到贴图槽 9
assert(Palette.name_hash("WetMap_Tiling_Offset") == 1333267882)
assert(Palette.name_hash("NormalRoughnessMap") == 3409247632)
local RE9Effects = require("ArmorVariantManager_Core.Games.RE9.MaterialEffects")
local generic = RE9Effects.masters[1]
assert(generic.generic and #generic.rules > 0)
local rule
for _, r in ipairs(generic.rules) do if type(r[4]) == "table" then rule = r; break end end
assert(rule, "generic rules keep null-specific rules")
local slot_hash = Palette.name_hash(rule[3])
local null_path = RE9Effects.nulls[rule[4][1]]
local re9_mesh = { call = function(_, method, j, a)
    if method == "getMaterialTextureIndex" then return a == slot_hash and 4 or 255 end
    if method == "getMaterialTexture" then
        return a == 4 and { call = function(_, m) if m == "get_ResourcePath" then return null_path .. ".tex" end end } or nil
    end
    error("not in TDB: " .. tostring(method))
end }
local slots = Palette.rule_slots(generic, { [rule[1]] = Palette.TYPE_FLOAT4 })
local found = false
for _, s in ipairs(slots) do if s == rule[3] then found = true end end
assert(found and not Palette.rule_slots(generic, {})[1], "only slots of parameters the material has")
local re9_tex = Palette.read_textures_by_name(re9_mesh, 0, slots)
assert(re9_tex[rule[3]] == null_path)
local re9_dead = Palette.ineffective(Palette.effects_index(RE9Effects), generic, re9_tex)
assert(re9_dead and re9_dead[rule[1]] and re9_dead[rule[1]].why[1].texture == rule[3])

print("PASS: RE4 palette: built-in profiles (114 lilToon entries), main + addon matching, priority, data override, generic fallback, type checks, sparse overrides, reset/clean, mesh writes (components, same-named materials, live components kept, restore), Dissolve_Flag sync, draft export and prune, null-texture effects (normalise, signature + texture-set match, merged components, any-null rules, real lilToon emission rule), master-matched auto vanilla profiles, RE9 name-hash texture lookup with generic rules")

-- 只给鬼武者的应用路径使用名称索引。完整枚举仍供界面、导出和回退使用。
do
    local profile = require("ArmorVariantManager_Core.Games.RE4.GameProfile")
    local function make(mode)
        local m = fake_mesh({{name="Skin", vars={
            {name="BaseColor",t=F4,v={0.2,0.5,0.7,1}}, {name="Gloss",t=F,v=0.25},
            {name="Metallic",t=F,v=0.4} }}})
        local raw, counts = m.call, {index=0, names=0, types=0}
        function m:call(method, j, k, v)
            if method == "getMaterialVariableIndex" then
                counts.index = counts.index + 1
                if mode == "missing" then error("method unavailable") end
                if mode == "wrong" then return 0 end
                if mode == "range" then return 255 end
                for i,item in ipairs(self.mats[j+1].vars) do
                    if Palette.name_hash(item.name) == k then return i-1 end
                end
                return -1
            elseif method == "getMaterialVariableName" then
                assert(k >= 0 and k < 3)
                counts.names = counts.names + 1
            elseif method == "getMaterialVariableType" then
                counts.types = counts.types + 1
                if mode == "badType" and counts.types == 1 then return 99 end
            end
            return raw(self, method, j, k, v)
        end
        return m, counts
    end
    local gloss = {Skin={Gloss=0.75}}
    for _,game in ipairs({"RE4", "RE9"}) do
        profile.select(game)
        local m, c = make()
        Palette.apply_mesh(m, gloss, {})
        assert(c.index==0 and c.names==3 and var(m,0,"Gloss")==0.75)
    end
    profile.select("Onimusha")
    local details = {}
    Palette.perf = {clock=os.clock, detail=function(key) details[key]=(details[key] or 0)+1 end}
    local m, c = make()
    local state = {}
    Palette.apply_mesh(m, gloss, state)
    Palette.apply_mesh(m, gloss, state)
    assert(c.index==1 and c.names==1 and c.types==1 and details.paletteDirect==1)
    assert(Palette.original(state,m,0,"Gloss")==0.25)
    assert(Palette.original(state,m,0,"Metallic")==0.4 and c.index==2)
    Palette.apply_mesh(m, {Skin={BaseColor={x=0.9},Metallic=0.8}}, state)
    assert(c.index==3 and var(m,0,"Gloss")==0.25 and var(m,0,"Metallic")==0.8)
    assert(var(m,0,"BaseColor")[1]==0.9 and var(m,0,"BaseColor")[2]==0.5)
    Palette.apply_mesh(m, nil, state)
    assert(c.index==3 and var(m,0,"BaseColor")[1]==0.2 and var(m,0,"Metallic")==0.4)
    Palette.prune(state, {})
    Palette.apply_mesh(m, gloss, state)
    assert(c.index==4 and details.paletteFallback==nil)
    assert(Palette.read_vars(m,0).BaseColor.k==0 and c.names==7, "explicit enumeration remains complete")
    for _,mode in ipairs({"missing","wrong","range","badType"}) do
        local item, calls = make(mode)
        local fresh = {}
        Palette.apply_mesh(item, gloss, fresh)
        assert(var(item,0,"Gloss")==0.75 and var(item,0,"BaseColor")[1]==0.2)
        Palette.apply_mesh(item, {Skin={Metallic=0.6,Missing=1}}, fresh)
        assert(calls.index==1 and var(item,0,"Gloss")==0.25 and var(item,0,"Metallic")==0.6)
    end
    assert(details.paletteFallback==4)
    Palette.perf = nil
end
print("PASS: Onimusha direct palette lookup, material fallback, original values, restore and prune")
