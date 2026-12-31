-- RE4 内置溶解样式(DissolveStyles.lua):全局溶解预设库(迁移、增删改名、默认 / 随机)、
-- 按过渡提示选预设、换噪声图 / 还原(只记路径不碰原 holder)、反向切换不重复记原值、光边覆盖(格子大小取倒数)、
-- 调色写入、定位复位、血量驱动、不带噪声槽的材质不管、"原样 + 无光边"的预设让给其他提供者。
local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path

_G.Vector4f = { new = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end }
local now = 0
os.clock = function() return now end
_G.json = { load_file = function() return nil end, dump_file = function() return true end }

local Dissolve = require("ArmorVariantManager_Core.Games.RE4.Dissolve")
local Styles = require("ArmorVariantManager_Core.Games.RE4.DissolveStyles")

local function tex(path) return { path = path, call = function(self, m) if m == "get_ResourcePath" then return self.path end end } end

local function fake(id, with_noise, v2)
    local m = { id = id, enabled = {}, tex = {}, sets = 0,
        values = { [0] = { x = 0, y = 0, z = 0, w = 0 }, [1] = { x = 1, y = 0, z = 0, w = 0 }, [2] = { x = 0.25, y = 0.6, z = 4, w = 0 },
            [3] = { x = 1, y = 1, z = 1.5, w = 1 } } }
    local vars = { [0] = "Dissolve_Rate", [1] = "Dissolve_Flag", [2] = "Dissolve_Edge", [3] = "Dissolve_Misc" }
    if v2 then
        vars[4], vars[5] = "Dissolve_Limb", "LIL_ShadowStrength"
        m.values[4] = { x = 0, y = 1, z = 0, w = 1 }
    end
    local slots = with_noise and { [0] = "BaseDielectricMap", [1] = "Dissolve_Map", [2] = "Dissolve_NoiseMap" } or { [0] = "BaseDielectricMap" }
    m.tex[0] = tex("orig/base.tex"); m.tex[1] = tex("orig/" .. id .. "_Dissolve_Map.tex"); m.tex[2] = tex("orig/Burn_NoiseMap.tex")
    function m:call(method, j, a, b)
        if method == "getMaterialName" then return "mat" .. j
        elseif method == "get_MaterialNum" then return 1
        elseif method == "getMaterialVariableNum" then return v2 and 6 or 4
        elseif method == "getMaterialVariableName" then return vars[a]
        elseif method == "getMaterialFloat4" then return self.values[a]
        elseif method == "setMaterialFloat4" then self.values[a] = b
        elseif method == "setMaterialsEnable" then self.enabled[j] = a
        elseif method == "getMaterialTextureNum" then return with_noise and 3 or 1
        elseif method == "getMaterialTextureName" then return slots[a]
        elseif method == "getMaterialTexture" then return self.tex[a]
        elseif method == "setMaterialTexture" then self.tex[a] = b; self.sets = self.sets + 1
        end
    end
    return setmetatable(m, { __tostring = function() return "mesh:" .. id end })
end

-- ---------------------------------------------------------------- 预设库
local lib = Styles.clean_presets(nil, { shape = "hex", edge = { width = { on = true, value = 0.5 } } })
assert(#lib.order == 1 and lib.order[1] == Styles.DEFAULT_PRESET and lib.default == Styles.DEFAULT_PRESET, "legacy migrates to one default preset")
assert(lib.items[Styles.DEFAULT_PRESET].shape == "hex" and lib.items[Styles.DEFAULT_PRESET].edge.width.on, "legacy shape and edge kept")
assert(Styles.clean_presets(nil, { shape = "bogus" }).items[Styles.DEFAULT_PRESET].shape == "original", "unknown legacy shape -> original")
local read = Styles.clean_presets({ order = { "b", "a", "a" }, items = { a = { shape = "square" }, b = { shape = "zzz" }, random = {}, [""] = {}, c = {} },
    default = "gone" })
assert(table.concat(read.order, ",") == "b,a,c" and read.items.b.shape == "original" and read.items.random == nil, "order / names / shapes cleaned")
assert(read.default == "b", "missing default falls back to the first")
assert(Styles.clean_presets({ items = {}, default = "random" }).default == "random", "random default kept")
assert(Styles.clean_presets({}, nil).default == nil and #Styles.clean_presets({}, nil).order == 0, "empty library stays empty")
assert(Styles.preset_new(lib, "蓝光", nil) and lib.items["蓝光"].shape == "original")
assert(not Styles.preset_new(lib, "蓝光"), "duplicate name rejected")
assert(not Styles.preset_new(lib, "random"), "reserved name rejected")
assert(Styles.preset_new(lib, "复制", Styles.DEFAULT_PRESET) and lib.items["复制"].shape == "hex" and lib.items["复制"].edge.width.value == 0.5)
lib.items["复制"].edge.width.value = 0.9
assert(lib.items[Styles.DEFAULT_PRESET].edge.width.value == 0.5, "duplicate is a deep copy")
assert(Styles.preset_shape(lib, "蓝光", "square") and not Styles.preset_shape(lib, "蓝光", "nope"))
assert(Styles.preset_edge(lib, "蓝光", "color", true, { 0.1, 0.2, 1 }) and lib.items["蓝光"].edge.color.on)
assert(not Styles.preset_edge(lib, "没有", "color", true))
assert(Styles.preset_rename(lib, "复制", "金光") and lib.items["金光"] and not lib.items["复制"] and lib.order[3] == "金光")
assert(Styles.preset_default(lib, "金光") and lib.default == "金光")
assert(Styles.preset_rename(lib, "金光", "金") and lib.default == "金", "rename follows the default")
assert(Styles.preset_delete(lib, "金") and lib.default == Styles.DEFAULT_PRESET, "deleting the default falls back to the first")
assert(Styles.preset_default(lib, "random") and not Styles.preset_default(lib, "没有"))
-- 英文显示名:只用来显示,英文界面里改名改的是它,引用键不动;以前补进来的库后来带了英文名就补上
do
    local en = Styles.clean_presets({order = {"晶片", "灰烬"}, items = {["晶片"] = {name_en = "Shards"}, ["灰烬"] = {name_en = ""}}, default = "晶片"})
    local v = Styles.presets_view(en, "en").list
    assert(v[1].name == "晶片" and v[1].label == "Shards" and v[2].label == nil and Styles.presets_view(en, "zh").list[1].label == nil)
    local ok, key = Styles.preset_rename(en, "晶片", "Crystal", "en")
    assert(ok and key == false and en.items["晶片"].name_en == "Crystal" and en.default == "晶片")
    ok, key = Styles.preset_rename(en, "晶片", "碎晶", "zh")
    assert(ok and key and en.items["碎晶"].name_en == "Crystal" and en.default == "碎晶")
    assert(Styles.preset_rename(en, "灰烬", "Ember", "en") and en.items.Ember, "no English name: the name itself changes")
    assert(Styles.preset_new(en, "copy", "碎晶") and en.items.copy.name_en == nil)
    local mine, seen = Styles.clean_presets({items = {["晶片"] = {}, ["自己的"] = {}}}), {["晶片"] = true, ["删了"] = true}
    local own = {items = {["晶片"] = {shape = "hex", name_en = "Shards"}, ["删了"] = {name_en = "Gone"}}}
    assert(Styles.adopt_presets(mine, seen, own) and mine.items["晶片"].name_en == "Shards" and mine.items["晶片"].shape == "original" and not mine.items["删了"])
    assert(not Styles.adopt_presets(mine, seen, own), "nothing left to fill in")
end

local view = Styles.presets_view(lib)
assert(view.default == "random" and #view.list == 2 and view.list[2].name == "蓝光" and #view.list[2].edge == #Styles.EDGE and #view.shapes == #Styles.LIST)

-- ---------------------------------------------------------------- 按过渡用预设
local presets = Styles.clean_presets({ order = { "原样", "六边形", "只改光边", "随机形状" }, items = {
    ["原样"] = { shape = "original" },
    ["六边形"] = { shape = "hex" },
    ["只改光边"] = { shape = "original", edge = { width = { on = true, value = 0.5 }, border = { on = true, value = 1 },
        cell_size = { on = true, value = 2 } } },
    ["随机形状"] = { shape = "random" },
}, default = "原样" }, nil)
local loaded = {}
local origin = { x = 3, y = 2, z = 6 }
local styles = Styles.new({
    position = function() return origin end,
    load_texture = function(path) loaded[#loaded + 1] = path; return tex(path) end,
    presets = function() return presets end,
    random = function(n) return n end,
    vec4 = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end,
})
Dissolve.styles = styles
Dissolve.register_effect_provider(styles.provider)
local function tick(n) for _ = 1, n do now = now + 0.1; Dissolve.update() end end
local function run(preset, mesh, want, cur)
    Dissolve.use({ enabled = true, dur = 0.5, forward = true, preset = preset })
    Dissolve.set_material(mesh, 0, want, cur)
    Dissolve.use(nil)
end

styles.preload(); styles.preload()
assert(#loaded == 10 and styles.loaded_count() == #Styles.LIST - 1, "preload each style noise once")

for _, id in ipairs({ "diamond", "triangle", "circle", "star", "shards" }) do
    assert(Styles.preset_shape(presets, "原样", id))
    local shape = fake(id, true)
    run("原样", shape, true, false)
    assert(shape.tex[2].path:lower():find("_" .. id .. "_noisemap.tex", 1, true))
    tick(10)
    assert(shape.tex[2].path == "orig/Burn_NoiseMap.tex")
end
assert(Styles.preset_shape(presets, "原样", "original"))

local a = fake("a", true)
run(nil, a, false, true)
assert(a.sets == 0 and a.values[2].x == 0.25, "default original preset does not take over")
tick(10)

run("六边形", a, true, false)
assert(a.tex[2].path == "ArmorVariantManager/Dissolve/Dissolve_Hex_NoiseMap.tex", "hinted preset swaps the noise")
assert(a.tex[1].path == "orig/a_Dissolve_Map.tex" and a.tex[0].path == "orig/base.tex", "other slots untouched")
tick(2)
run("六边形", a, false, true)
assert(a.tex[2].path:find("Hex"), "still hex during reversal")
tick(10)
assert(a.tex[2].path == "orig/Burn_NoiseMap.tex", "restored to the original path: " .. a.tex[2].path)
assert(loaded[#loaded] == "orig/Burn_NoiseMap.tex", "restore loads the original by path")

local b = fake("b", true)
run("已删除", b, false, true)
assert(b.sets == 0, "missing preset falls back to the default")
tick(10)

local c = fake("c", true)
run("只改光边", c, false, true)
assert(c.sets == 0, "original shape keeps the noise map")
assert(c.values[2].x == 0.5 and c.values[2].y == 0.6 and c.values[2].z == 4 and c.values[2].w == 1, "only overridden edge components written")
assert(c.values[3].z == 0.5 and c.values[3].w == 1, "cell size 2 -> tiling 0.5")
tick(10)
assert(c.values[2].x == 0.25 and c.values[2].w == 0 and c.values[3].z == 1.5, "edge restored after the round")

local r = fake("r", true)
run("随机形状", r, false, true)
assert(r.tex[2].path:find("Rect"), "random shape draws from the styles: " .. r.tex[2].path)
tick(10)

presets.default = "random"
local d = fake("d", true)
run(nil, d, false, true)
assert(d.tex[2].path:find("Rect"), "random default draws among presets")
tick(10)
presets.default = "原样"

local plain = fake("plain", false)
run("六边形", plain, false, true)
assert(plain.sets == 0, "materials without a noise slot are left alone")
tick(10)

local e = fake("e", true)
run("六边形", e, false, true)
assert(e.tex[2].path:find("Hex"))
Dissolve.reset_mesh(e)
assert(e.tex[2].path == "orig/Burn_NoiseMap.tex", "preview reset restores immediately")

local f = fake("f", true)
run("只改光边", f, false, true)
styles.on_param_write(f, 0, "Dissolve_Edge", { 0.3, 0.7, 4, 0 })
assert(f.values[2].x == 0.5 and f.values[2].y == 0.7 and f.values[2].w == 1, "palette write updates the base, overrides re-applied")
tick(10)
assert(f.values[2].x == 0.3 and f.values[2].y == 0.7 and f.values[2].w == 0, "restore to the palette-updated value")

presets.default = "六边形"
local h = fake("h", true)
for i = 1, 5 do Dissolve.drive_material(h, 0, true, 0.15 * i, true) end
assert(h.tex[2].path:find("Hex") and h.sets == 1, "HP drive swaps once with the default preset")
Dissolve.drive_material(h, 0, true, 1, true)
tick(1)
assert(h.tex[2].path == "orig/Burn_NoiseMap.tex", "HP drive end restores")
presets.default = "原样"

-- ---------------------------------------------------------------- 光边覆盖的规范化 / 校验
local edge = Styles.clean_edge({ width = { on = true, value = 5 }, color = { on = true, value = { 2, 0.5, "x" } }, tiling = { on = true, value = 3 } })
assert(edge.width.on and edge.width.value == 1, "width clamped")
assert(edge.color.value[1] == 1 and edge.color.value[2] == 0.38, "invalid colour falls back to the default")
assert(edge.tiling == nil, "old tiling key ignored")
assert(not Styles.set_edge(edge, "nope", true) and not Styles.set_edge(edge, "width", "yes") and not Styles.set_edge(edge, "color", nil, { 1, 2 }))
Styles.set_edge(edge, "cell_size", nil, 0)
assert(edge.cell_size.value == 0.1, "cell size clamped above zero")

-- ---------------------------------------------------------------- 角色配置里的引用(OpsV3 / ModelV3 / Ops)
local M3 = require("ArmorVariantManager_Core.Games.RE4.ModelV3")
local OpsV3 = require("ArmorVariantManager_Core.Games.RE4.OpsV3")
local Ops = require("ArmorVariantManager_Core.Games.RE4.Ops")
local cfg = M3.normalize({ base = { presets = { ["日常"] = {}, ["战斗"] = {} }, order = { "日常", "战斗" },
    dissolves = { ["日常"] = "六边形", ["不存在的预设"] = "x", ["战斗"] = 3 } },
    groups = { { name = "外套", options = { ["穿"] = {}, ["脱"] = {} }, order = { "穿", "脱" }, dissolves = { ["脱"] = "金光" } } },
    conditions = { states = { { name = "低血量", conditions = {}, targets = {}, dissolve = "蓝光" }, { name = "空", conditions = {}, targets = {}, dissolve = "" } } } })
assert(cfg.base.dissolves["日常"] == "六边形" and cfg.base.dissolves["不存在的预设"] == nil and cfg.base.dissolves["战斗"] == nil, "base refs cleaned")
assert(cfg.groups[1].dissolves["脱"] == "金光" and cfg.conditions.states[1].dissolve == "蓝光" and cfg.conditions.states[2].dissolve == nil)
assert(OpsV3.set_dissolve_ref(cfg, "base", "战斗", "蓝光") and cfg.base.dissolves["战斗"] == "蓝光")
assert(not OpsV3.set_dissolve_ref(cfg, "base", "没有", "蓝光") and not OpsV3.set_dissolve_ref(cfg, "没有的组", "穿", "x"))
assert(OpsV3.set_dissolve_ref(cfg, "外套", "脱", "") and cfg.groups[1].dissolves == nil, "clearing the last ref drops the table")
assert(OpsV3.set_state_dissolve(cfg, 2, "金光") and cfg.conditions.states[2].dissolve == "金光" and not OpsV3.set_state_dissolve(cfg, 9, "x"))
assert(OpsV3.rename_dissolve_refs(cfg, "蓝光", "冰蓝") and cfg.base.dissolves["战斗"] == "冰蓝" and cfg.conditions.states[1].dissolve == "冰蓝")
assert(not OpsV3.rename_dissolve_refs(cfg, "没有", "x"), "nothing to rename")
-- 预设改名 / 删除时引用跟着走
assert(Ops.rename_preset(cfg.base, "日常", "平时"))
assert(cfg.base.dissolves["平时"] == "六边形" and cfg.base.dissolves["日常"] == nil, "preset rename carries the dissolve ref")

-- 新模板按预设临时复用 Flag / Limb / Misc，过渡结束还原。
assert(presets.items["原样"].scan.mode == "original")
assert(Styles.preset_new(presets, "扫描"))
assert(Styles.preset_scan(presets, "扫描", { mode = "uv", uv2 = true, u0 = 1, v1 = 0 }))
assert(not Styles.preset_scan(presets, "扫描", { u1 = 1 }), "reject coincident endpoints")
assert(not Styles.preset_scan(presets, "扫描", { mode = "other" }))
assert(Styles.preset_new(presets, "贴图", "扫描"))
assert(Styles.preset_scan(presets, "贴图", { mode = "map" }))
presets = Styles.clean_presets(presets)
local v = fake("scan", true, true)
run("扫描", v, false, true)
tick(1)
assert(v.values[1].x == 2 and v.values[1].z == 1 and v.values[4].x == 1 and v.values[4].z == 0)
tick(10)
assert(v.values[1].x == 1 and v.values[1].z == 0 and v.values[4].x == 0 and v.values[4].y == 1)
run("贴图", v, true, false)
tick(1)
assert(v.values[1].x == 1 and v.values[1].z == 1 and v.values[4].x == 0)
tick(10)
assert(Styles.preset_scan(presets, "扫描", { mode = "world", yaw = 90, pitch = 0, length = 4, height = 1 }))
run("扫描", v, false, true)
tick(1)
assert(v.values[1].x == 3 and v.values[3].x == 90 and v.values[3].y == 0 and v.values[3].z == 1.5)
assert(v.values[4].x == 1 and v.values[4].y == 3 and v.values[4].w == 4)
origin.x = 6
tick(1)
assert(v.values[4].x == 4, "world origin follows the character")
tick(10)
assert(v.values[1].x == 1 and v.values[3].x == 1 and v.values[3].y == 1 and v.values[4].w == 1)
run("扫描", a, false, true)
tick(1)
assert(a.values[1].x == 1 and a.values[3].x == 1, "no directional override on a legacy template")
tick(10)

-- 同一网格上，对象空间的外套和世界空间的前向层应在同一高度溶解。
do
    local coat, glass = fake("coat", false, true), fake("glass", false, true)
    local mesh = { call = function(_, method, j, ...)
        return (j == 0 and coat or glass):call(method, j, ...)
    end }
    local pos = { x = 52.03, y = 24.95182, z = 17.31 }
    local q = { x = 0, y = 0, z = 0, w = 1 }
    local scan = Styles.clean_presets(nil, { scan = { mode = "world" } })
    local mix = Styles.new({
        masters = function() return {
            mat0 = "Dimcirui/RE4_lilToon2_Dissolve_ObjectTest.mmtr",
            mat1 = "Dimcirui/RE4_lilToon2_TransparentDepth_AnimDissolve.mmtr",
        } end,
        presets = function() return scan end,
        position = function() return pos end,
        object_pose = function() return pos, q end,
        vec4 = Vector4f.new,
    })
    local function bind()
        assert(mix.provider.begin_transaction({ id = "mix" }))
        for j = 0, 1 do assert(mix.provider.bind_material("mix", mesh, j)) end
    end
    local function near(a, b) assert(math.abs(a - b) < 1e-5, tostring(a) .. " vs " .. tostring(b)) end
    bind()
    near(coat.values[4].y, -0.1)
    near(glass.values[4].y, 24.85182)
    near(coat.values[4].y + 0.59 * coat.values[4].w, glass.values[4].y + 0.59 * glass.values[4].w - pos.y)
    pos.y = 31
    mix.update_world()
    near(coat.values[4].y, -0.1)
    near(glass.values[4].y, 30.9)
    mix.provider.end_transaction("mix")
    assert(Styles.preset_scan(scan, scan.default, { yaw = 90, pitch = 0 }))
    bind()
    near(coat.values[4].x, -1)
    q.y, q.w = math.sqrt(0.5), math.sqrt(0.5)
    mix.update_world()
    near(coat.values[4].x, 0)
    near(coat.values[4].z, -1)
    near(coat.values[3].x, 0)
    near(glass.values[3].x, 90)
    near(glass.values[4].x, pos.x - 1)
    mix.provider.end_transaction("mix")
    for _, part in ipairs({coat, glass}) do
        assert(part.values[4].y == 1 and part.values[3].x == 1 and part.values[3].z == 1.5)
    end
end

print("PASS: RE4 built-in dissolve styles (preset library: migrate / clean / new / duplicate / rename / delete / default / random; per-transition preset, missing -> default, noise swap/restore by path, reversal, edge-only presets, cell size inverted, random shape, plain materials, preview reset, palette write, HP drive)")

-- 动态播放必须复用预览事务，不受面板续租影响，也不能把光边乘数累积到下一帧。
do
    local Motion = require("ArmorVariantManager_Core.Games.RE4.DissolveMotion")
    assert(Motion.part("AS_Jacket_Metal_T") == "AS_Jacket")
    assert(Motion.part("UV7_Stocking_1") == "Stocking")
    local library = Styles.clean_presets(nil, nil)
    local name = library.default
    assert(Motion.change(library, name, { rise = 0.2, fall = 0.2, curve = "linear", pulse = 50, stagger = 0.1 }))
    assert(not Motion.change(library, name, { low = 85, high = 60 }))
    assert(not Motion.change(library, name, { curve = "bad" }))
    assert(Styles.preset_new(library, "copy", name))
    local settings = Styles.clean_presets(library).items.copy.motion
    assert(settings.pulse == 50 and settings.rise == 0.2)
    local sty = Styles.new({ presets = function() return library end, vec4 = Vector4f.new })
    local mesh = fake("preview", false)
    local native = 0.12
    local base = mesh.call
    function mesh:call(method, j, k, val)
        if method == "getMaterialName" then return j == 0 and "Coat" or "Sleeve_Emi" end
        if j == 1 then
            if method == "getMaterialVariableNum" then return 1 end
            if method == "getMaterialVariableName" then return "DissolveRate" end
            if method == "getMaterialFloat" then return native end
            if method == "setMaterialFloat" then native = val; return end
        end
        return base(self, method, j, k, val)
    end
    local utils = { visibility_layout = function() return { m = 2 } end,
        visibility_name = function(m, j) return m:call("getMaterialName", j) end,
        visibility_get = function() return true end, get_mesh = function() return mesh end }
    local preview = require("ArmorVariantManager_Core.Games.RE4.DissolvePreview").new(utils, Dissolve, sty.provider)
    local target = { id = "Leon", context = {} }
    local p = { owner = "web", preset = name, motion = settings, keys = { "body/Coat", "body/Sleeve_Emi" } }
    local function play() preview.set(target, p, function() return { "body" } end) end
    local function tick(dt) now = now + dt; preview.tick({ target }, true) end
    local function close(a,b) assert(math.abs(a - b) < 1e-5, tostring(a) .. " ~= " .. tostring(b)) end
    play()
    close(mesh.values[2].z, 2)
    tick(0.1); play(); tick(0.1)
    close(mesh.values[0].x, 1); close(mesh.values[2].z, 6); close(native, 0.5)
    tick(0.1)
    close(mesh.values[0].x, 0.5); close(mesh.values[2].z, 4); close(native, 1)
    preview.stop("panel"); close(native, 1)
    preview.stop("web"); close(mesh.values[0].x, 0); close(native, 0.12); close(mesh.values[2].z, 4)
    p.motion = Motion.clean({ mode = "action", hold = 0.15, rise = 0.1, fall = 0.1 })
    p.condition = function(ctx) return ctx.hit end
    target.context.hit = true
    play(); tick(0.1); close(native, 1)
    target.context.hit = false
    tick(0.1); close(native, 1)
    tick(0.1); tick(0.1); close(native, 0)
    tick(4); close(native, 0.12)
    p.motion = Motion.clean({ mode = "repeat_up", rise = 0.3, low = 40, high = 40, pulse = 50 })
    play(); tick(0.1); close(native, 0.4); assert(mesh.values[2].z > 2)
    preview.interrupt(mesh, 0); close(native, 0.12); close(mesh.values[2].z, 4)
    print("PASS: RE dissolve motion grouping, presets, envelope, trigger, scalar rate, pulse and cleanup")
end
