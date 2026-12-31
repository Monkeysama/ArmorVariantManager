-- DissolveFX 模板:预设里的新外观与现成样式、速度曲线、出现方与消失方共用一条前沿、溶解换色
-- (扫过去、倒着走、给第三套让路、被换装接管、换贴图、超时复位)。
local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path
_G.sdk = { find_type_definition = function() end, is_managed_object = function() return true end }
_G.Vector4f = { new = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end }
_G.json = { load_file = function() end, dump_file = function() return true end }
local now = 0
os.clock = function() return now end
local base = "ArmorVariantManager_Core.Games.RE4."
local Dissolve, Styles, Palette = require(base .. "Dissolve"), require(base .. "DissolveStyles"), require(base .. "Palette")
local Recolor = require(base .. "Recolor")
local function near(a, b, what) assert(math.abs(a - b) < 1e-6, (what or "") .. " " .. tostring(a) .. " ~= " .. tostring(b)) end

-- ============================================================ 预设
local lib = Styles.clean_presets({ order = { "旧" }, items = { ["旧"] = { shape = "hex" } }, default = "旧", recolor = "旧" })
assert(lib.items["旧"].fx.on == false and lib.items["旧"].fx.curve == "linear", "old presets keep their look and even speed")
assert(lib.recolor == nil, "a preset without the new look cannot recolour")
for _, k in ipairs(Styles.KITS) do
    assert(Styles.preset_new(lib, k.id, nil, k.id))
    local it = lib.items[k.id]
    assert(it.fx.on and it.fx.curve == "fast" and it.edge.color.on)
    for key, e in pairs(it.edge) do
        local v = k.item.edge[key].value
        assert(type(v) == "table" and e.value[1] == v[1] or e.value == v, "kit value inside the limits: " .. k.id .. "." .. key)
    end
    for key in pairs(Styles.FX_LIMITS) do
        if k.item.fx[key] then near(it.fx[key], k.item.fx[key], k.id .. "." .. key) end
    end
end
assert(not Styles.preset_new(lib, "x", nil, "nope") and not lib.items.x)
assert(not Styles.preset_recolor(lib, "旧") and Styles.preset_recolor(lib, "bloom") and lib.recolor == "bloom")
assert(Styles.preset_rename(lib, "bloom", "绯") and lib.recolor == "绯")
assert(Styles.presets_view(lib).recolor == "绯" and #Styles.presets_view(lib).kits == #Styles.KITS)
assert(Styles.clean_presets(lib).recolor == "绯", "survives saving and loading")
do  -- 角色配置自带的预设:只补一次,不覆盖同名,删除后不再补回
    local mine = Styles.clean_presets({ items = { A = { shape = "hex" } }, default = "A" })
    local own = { order = { "B", "A", "C" }, items = { A = { shape = "square" }, B = { shape = "zzz", fx = { on = true } }, C = {}, random = {} }, default = "B", recolor = "B" }
    local seen = {}
    assert(Styles.adopt_presets(mine, seen, own))
    assert(table.concat(mine.order, ",") == "A,B,C" and mine.items.A.shape == "hex" and mine.items.B.shape == "original")
    assert(mine.default == "A" and mine.recolor == "B" and mine.items.B ~= own.items.B)
    assert(not Styles.adopt_presets(mine, seen, own), "second read changes nothing")
    assert(Styles.preset_delete(mine, "B") and Styles.preset_rename(mine, "C", "D"))
    assert(not Styles.adopt_presets(mine, seen, own) and not mine.items.B and not mine.items.C and not mine.recolor)
    local chosen = Styles.clean_presets({ items = { X = { fx = { on = true } } }, recolor = "X" })
    assert(Styles.adopt_presets(chosen, {}, own) and chosen.recolor == "X", "the player's own choice stays")
    local plain = Styles.clean_presets({ items = { B = {} } })
    assert(Styles.adopt_presets(plain, {}, own) and not plain.recolor, "a same-named preset without the new look cannot recolour")
    for _, bad in ipairs({ false, "x", {}, { items = 3 } }) do assert(not Styles.adopt_presets(mine, {}, bad)) end
end
assert(Styles.preset_fx(lib, "绯", { on = false }) and lib.recolor == nil, "turning the look off also stops the recolour")
assert(Styles.preset_fx(lib, "绯", { on = true, ahead = 9 }) and lib.items["绯"].fx.ahead == 1)
assert(not Styles.preset_fx(lib, "绯", { curve = "nope" }) and not Styles.preset_fx(lib, "绯", { ahead = 0 / 0 }))
assert(not Styles.preset_fx(lib, "绯", { color2 = { 1 } }) and lib.items["绯"].fx.color2)
Styles.preset_fx(lib, "绯", { ahead = 0.09 }); Styles.preset_recolor(lib, "绯")

do  -- 来点好玩的:只动自己的预设,每次都换样子,可以退回,改名后留下
    local mine = Styles.clean_presets({ items = { A = { shape = "hex" }, ["惊喜"] = { shape = "star" } }, default = "A" })
    local a, own = mine.items.A, mine.items["惊喜"]
    assert(not Styles.preset_surprise(mine, "惊喜", true) and not Styles.preset_surprise(mine, "random") and not mine.surprise)
    assert(Styles.preset_surprise(mine, "惊喜") == "惊喜 2" and mine.surprise == "惊喜 2" and mine.default == "A")
    local shapes, before = {}, nil
    for _ = 1, 500 do
        before = mine.items["惊喜 2"]
        assert(Styles.preset_surprise(mine, "惊喜") == "惊喜 2")
        local it = mine.items["惊喜 2"]
        assert(it.shape ~= before.shape and it.shape ~= "random" and it.fx.on, "a different pattern every time")
        local s, b = it.scan, before.scan
        assert(s.mode ~= b.mode or s.yaw ~= b.yaw or s.pitch ~= b.pitch or s.bone ~= b.bone or s.inward ~= b.inward, "a different way every time")
        assert(math.max(table.unpack(it.edge.color.value)) >= 0.99 and it.edge.intensity.value <= 2.5, "bright, not blown out")
        shapes[it.shape] = true
    end
    for _, s in ipairs(Styles.LIST) do assert(shapes[s.id], "never rolled " .. s.id) end
    assert(#mine.order == 3 and mine.items.A == a and mine.items["惊喜"] == own, "other presets stay as they are")
    assert(Styles.presets_view(mine).surprise == "惊喜 2" and Styles.presets_view(mine).surpriseBack)
    assert(Styles.preset_surprise(mine, nil, true) and mine.items["惊喜 2"] == before)
    for _ = 1, 19 do assert(Styles.preset_surprise(mine, nil, true)) end
    assert(not Styles.preset_surprise(mine, nil, true) and not Styles.presets_view(mine).surpriseBack, "only the last 20 are kept")
    assert(Styles.clean_presets(mine).surprise == "惊喜 2", "survives saving and loading")
    assert(Styles.preset_default(mine, "惊喜 2") and Styles.preset_rename(mine, "惊喜 2", "留下") and not mine.surprise and mine.default == "留下")
    assert(Styles.preset_surprise(mine, "惊喜") == "惊喜 2" and mine.items["留下"].fx.on and not Styles.presets_view(mine).surpriseBack)
    assert(Styles.preset_delete(mine, "惊喜 2") and not mine.surprise and Styles.presets_view(mine).surprise == "")
end

-- ============================================================ 假网格
local FX = "MasterMaterial/RE4_lilToon2_DissolveFX.mmtr"
local VARS = { "Dissolve_Rate", "Dissolve_Flag", "Dissolve_Edge", "Dissolve_EdgeColor", "Dissolve_Misc", "Dissolve_Limb", "LIL_ShadowStrength",
    "DissolveFX_Switch", "DissolveFX_Color2", "DissolveFX_Ahead", "DissolveFX_Behind", "DissolveFX_Rim", "Look2_UseBaseMap",
    "Look2_BaseColor", "Look2_ShadowColor", "BaseColor", "LIL_ShadowColor", "Mode" }
local FLOAT = { LIL_ShadowStrength = true, Look2_UseBaseMap = true, Mode = true }
local SLOTS = { "BaseDielectricMap", "Dissolve_NoiseMap", "Look2_BaseMap" }
local function tex(p) return { path = p, call = function(s, m) if m == "get_ResourcePath" then return s.path end end } end
local function mesh(master)
    local m = { master = master or FX, v = {}, on = true, tex = { tex("a/base.tex"), tex("a/noise.tex"), tex("null/white.tex") }, get_address = function(s) return s end }
    for _, n in ipairs(VARS) do m.v[n] = FLOAT[n] and 0.0 or { x = 0, y = 0, z = 0, w = 0 } end
    m.v.Dissolve_Flag.x, m.v.BaseColor = 1, { x = 1, y = 1, z = 1, w = 1 }
    m.v.LIL_ShadowColor = { x = 0.5, y = 0.5, z = 0.5, w = 1 }
    function m:call(method, j, a, b)
        if method == "get_MaterialNum" then return 1
        elseif method == "getMaterialName" then return "Coat"
        elseif method == "getMaterialVariableNum" then return #VARS
        elseif method == "getMaterialVariableName" then return self.names and not self.names[VARS[a + 1]] and "-" or VARS[a + 1]
        elseif method == "getMaterialVariableType" then return FLOAT[VARS[a + 1]] and 1 or 4
        elseif method == "getMaterialFloat" then return self.v[VARS[a + 1]]
        elseif method == "getMaterialFloat4" then local t = self.v[VARS[a + 1]]; return { x = t.x, y = t.y, z = t.z, w = t.w }
        elseif method == "setMaterialFloat" then assert(FLOAT[VARS[a + 1]] and math.type(b) == "float", VARS[a + 1]); self.v[VARS[a + 1]] = b
        elseif method == "setMaterialFloat4" then assert(not FLOAT[VARS[a + 1]], VARS[a + 1]); self.v[VARS[a + 1]] = b
        elseif method == "getMaterialTextureNum" then return #SLOTS
        elseif method == "getMaterialTextureName" then return SLOTS[a + 1]
        elseif method == "getMaterialTexture" then return self.tex[a + 1]
        elseif method == "setMaterialTexture" then self.tex[a + 1] = b
        elseif method == "setMaterialsEnable" then self.on = a
        elseif method == "get_Valid" then return true
        elseif method == "get_GameObject" then return self end
    end
    return m
end
local touched = {}
local styles = Styles.new({ on_texture = function(m) touched[m] = (touched[m] or 0) + 1 end, load_texture = tex, presets = function() return lib end,
    masters = function(m) return { Coat = m.master } end, resource = function(m) return m.master end,
    position = function() return { x = 0, y = 1, z = 0 } end, vec4 = Vector4f.new })
Dissolve.styles, Dissolve.resource = styles, function(m) return m.master end
Palette.effect_base = styles.palette_base
Dissolve.register_effect_provider(styles.provider)
local function run(seconds) for _ = 1, math.floor(seconds / 0.05 + 0.5) do now = now + 0.05; Dissolve.update() end end
local function switch(m, on, preset) Dissolve.use({ enabled = true, dur = 1, preset = preset }); Dissolve.set_material(m, 0, on, m.on); Dissolve.use(nil) end

-- ============================================================ 出现与消失共用一条前沿,曲线开头快
local old, new = mesh(), mesh()
new.on = false
switch(old, false, "shards"); switch(new, true, "shards")
assert(old.v.DissolveFX_Switch.x == 1 and old.v.DissolveFX_Switch.y == 0 and old.v.Dissolve_Flag.x == 4)
near(old.v.DissolveFX_Ahead.x, 0.14); near(old.v.DissolveFX_Color2.z, 1)
assert(new.on and new.v.Dissolve_Rate.x == 0 and new.v.Dissolve_Flag.y == 1, "appearing starts from nothing")
run(0.5)
near(old.v.Dissolve_Rate.x, 0.75, "fast start"); near(new.v.Dissolve_Rate.x, old.v.Dissolve_Rate.x, "one front")
assert(old.v.Dissolve_Flag.y == 0 and new.v.Dissolve_Flag.y == 1)
switch(old, true, "shards"); switch(new, false, "shards")   -- 中途反向:两边都不跳,也不换画法
near(old.v.Dissolve_Rate.x, 0.75); near(new.v.Dissolve_Rate.x, 0.75)
assert(old.v.Dissolve_Flag.y == 0 and new.v.Dissolve_Flag.y == 1)
run(0.4)
near(new.v.Dissolve_Rate.x, old.v.Dissolve_Rate.x); assert(old.v.Dissolve_Rate.x < 0.75)
run(1)
assert(old.on == true and new.on == false)
for _, m in ipairs({ old, new }) do
    assert(m.v.Dissolve_Rate.x == 0 and m.v.Dissolve_Flag.x == 1 and m.v.Dissolve_Flag.y == 0 and m.v.DissolveFX_Switch.x == 0, "restored")
    assert(m.tex[2].path == "a/noise.tex")
end
-- 连续的图案:按格子随机的几项不写,调高了也不会出噪点
assert(Styles.preset_new(lib, "网点", nil, "dots") and Styles.preset_new(lib, "烧蚀", nil, "burn"))
assert(Styles.preset_fx(lib, "烧蚀", { ahead_cells = 0.5, behind = 0.2, behind_grid = 0, behind_flicker = 1 }))
for name, file in pairs({ ["网点"] = "Dots", ["烧蚀"] = "Cloud" }) do
    local m = mesh()
    switch(m, false, name)
    assert(m.tex[2].path:find("Dissolve_" .. file .. "_NoiseMap", 1, true), m.tex[2].path)
    assert(m.v.DissolveFX_Ahead.z == 0 and m.v.DissolveFX_Behind.z == 1 and m.v.DissolveFX_Behind.w == 0)
    run(1.1)
    assert(m.on == false and m.tex[2].path == "a/noise.tex")
end
-- 旧模板用同一个预设:只取曲线和光边,出现仍是倒放
local plain = mesh("x/RE4_lilToon2_Dissolve.mmtr"); plain.on = false
switch(plain, true, "shards")
assert(plain.v.Dissolve_Rate.x == 1 and plain.v.Dissolve_Flag.y == 0 and plain.v.DissolveFX_Switch.x == 0)
run(0.5); near(plain.v.Dissolve_Rate.x, 0.25); run(1)
-- 旧预设在新模板上:匀速、倒放
local keep = mesh(); keep.on = false
switch(keep, true, "旧"); run(0.5)
near(keep.v.Dissolve_Rate.x, 0.5); assert(keep.v.Dissolve_Flag.y == 0); run(1)
-- 血量驱动:出现方同样共用前沿
local hp = mesh(); lib.default = "shards"
Dissolve.drive_material(hp, 0, true, 0.25, true)
assert(hp.v.Dissolve_Flag.y == 1); near(hp.v.Dissolve_Rate.x, 0.25)
Dissolve.drive_material(hp, 0, true, 1, true); run(0.05)
assert(hp.v.Dissolve_Rate.x == 0 and hp.v.Dissolve_Flag.y == 0); lib.default = "旧"

-- 毛丝模板:参数少一些,同一个预设照样用;换过贴图、还原贴图后各通知一次
local FUR = "MasterMaterial/RE4_lilToon2_Fur_DissolveFX.mmtr"
local function fur()
    local m = mesh(FUR); m.names = { Fur_HeightCurve = true }
    for _, n in ipairs({ "Dissolve_Rate", "Dissolve_Flag", "Dissolve_Edge", "Dissolve_EdgeColor", "Dissolve_Misc", "Dissolve_Limb", "DissolveFX_Switch",
        "DissolveFX_Color2", "DissolveFX_Ahead", "DissolveFX_Behind", "Look2_BaseColor", "BaseColor", "LIL_ShadowColor" }) do m.names[n] = true end
    return m
end
assert(Styles.shape_kind(FUR) == "opaque" and Styles.has_fx(FUR) and not Styles.has_fx("x/RE4_lilToon2_Fur.mmtr"))
local strands, cloth = fur(), mesh()
switch(strands, false, "shards"); switch(cloth, false, "shards"); run(0.5)
for _, n in ipairs({ "Dissolve_Rate", "Dissolve_Flag", "Dissolve_Limb", "Dissolve_Misc", "Dissolve_Edge", "Dissolve_EdgeColor", "DissolveFX_Ahead", "DissolveFX_Behind" }) do
    for _, c in ipairs({ "x", "y", "z", "w" }) do near(strands.v[n][c], cloth.v[n][c], "strands follow the clothes " .. n) end
end
assert(touched[strands] == 1 and strands.on); run(1)
assert(not strands.on and touched[strands] == 2 and strands.v.Dissolve_Rate.x == 0 and strands.tex[2].path == "a/noise.tex")
do
    local m = fur()
    Styles.preset_shape(lib, "绯", "shards")
    assert(Dissolve.recolor_begin(m, 0, "绯", { Look2_BaseColor = { 1, 0.4, 0.5, 1 }, Look2_ShadowColor = { 0, 0, 0, 1 } }, { 1, 0, 0 }))
    assert(m.v.DissolveFX_Switch.y == 1 and m.v.Look2_BaseColor.y == 0.4 and m.v.Look2_ShadowColor.w == 0, "only what the template has")
    Dissolve.recolor_end(m, 0)
    assert(m.v.DissolveFX_Switch.y == 0 and m.v.Look2_BaseColor.x == 0)
end

-- ============================================================ 溶解换色。loop 与 Main 的每帧顺序相同
local pending, committed = nil, 0
local service = { release = function() if pending then pending.mesh.tex[1] = pending.holder; pending = nil; committed = committed + 1 end end,
    pending = function() if pending then return { pending }, pending.after end return {}, 0 end }
local rc = Recolor.new({ dissolve = Dissolve, styles = styles, palette = Palette, textures = function() return service end })
local WHITE = {}
local ROSE = { Coat = { BaseColor = { x = 1, y = 0.4, z = 0.5 }, LIL_ShadowColor = { x = 0.2 }, LIL_ShadowStrength = 1 } }
local BLACK = { Coat = { BaseColor = { x = 0, y = 0, z = 0 } } }
local NAMES = { white = WHITE, rose = ROSE, black = BLACK }
local function wardrobe(m)
    local w = { state = {}, sig = "white", last = WHITE, want = "white" }
    function w.frame()
        now = now + 0.05
        Dissolve.update()
        local fade = w.fade
        local waiting = fade and rc.route(fade, w.want)
        local changed = w.want ~= w.sig
        local from = w.sig
        if not waiting then w.sig = w.want end
        if not fade and changed then
            local pal = NAMES[w.want]
            local plan = Palette.fade_begin(m, pal, w.state, w.discrete or {})
            fade = { plans = plan and { [m] = { mesh = m, plan = plan } } or {}, pal = pal, dur = 1, elapsed = 0, last = now,
                sig = w.want, from_sig = from, from_pal = w.last }
            w.last = pal
            w.swept = rc.begin(fade, "player", m, "绯", function() return true end)
            if w.swept then w.fade = fade else Palette.apply_mesh(m, pal, w.state) end
        elseif fade and rc.step(fade) then
            Palette.apply_mesh(m, fade.pal, w.state)
            rc.finish(fade, "player")
            w.fade, w.last = nil, fade.pal
        end
    end
    function w.go(name, seconds) w.want = name; for _ = 1, math.floor(seconds / 0.05 + 0.5) do w.frame() end end
    return w
end
local function idle(m)
    assert(m.v.Dissolve_Rate.x == 0 and m.v.DissolveFX_Switch.x == 0 and m.v.DissolveFX_Switch.y == 0 and m.v.Look2_BaseColor.x == 0
        and m.v.Look2_UseBaseMap == 0 and m.tex[3].path == "null/white.tex" and not Dissolve.is_animating(m, 0), "everything borrowed is back")
end

-- 光边跟随目标方案:代表色优先,其次最鲜艳的颜色,黑白灰交还预设
do
    local cfg = { armor_mirrors_body = true, palette_glow = { gold = { 1, 0.6, 0.1 } }, palettes = {
        mint = { body = { Coat = { BaseColor = { x = 0.6, y = 1, z = 0.9 }, LIL_Main3rdColor = { x = 0, y = 0, z = 1 } }, Boot = { BaseColor = { x = 1, y = 1, z = 1 } } } },
        gold = { textures = { body = { Coat = { BaseDielectricMap = "a.tex" } } } },
        grey = { body = { Coat = { BaseColor = { x = 0.3, y = 0.3, z = 0.3 }, LIL_ShadowColor = { x = 1, y = 0, z = 0 } } } } } }
    local g = Recolor.scheme_glow(cfg, "mint")
    assert(g[2] == 1 and g[1] < 0.2 and g[3] > 0.7, "the base colour decides, made vivid")
    assert(Recolor.scheme_glow(cfg, "grey") == nil, "grey schemes have no hue; shadow colours do not count")
    local tint = Recolor.tints(cfg, { "mint", "gold", "grey" }, { [3] = { body = { Boot = true } } })
    assert(tint("body", "Coat")[2] == 0.6 and tint("armor", "Coat")[2] == 0.6, "the topmost scheme that writes the material")
    assert(tint("body", "Boot")[2] == 1 and tint("hair", "Coat") == nil)
    local m = mesh()
    assert(Dissolve.recolor_begin(m, 0, "绯", { Look2_BaseColor = { 1, 0, 0, 1 } }, { 1, 0.5, 0 }))
    near(m.v.Dissolve_EdgeColor.y, 0.5); near(m.v.DissolveFX_Rim.y, 0.5); near(m.v.DissolveFX_Rim.w, 0.35); near(m.v.DissolveFX_Color2.y, 0.5 ^ 2.2); near(m.v.DissolveFX_Color2.w, 1.2)
    Dissolve.recolor_end(m, 0); near(m.v.Dissolve_EdgeColor.y, 0); near(m.v.DissolveFX_Rim.y, 0)
    assert(Dissolve.recolor_begin(m, 0, "绯", { Look2_BaseColor = { 1, 0, 0, 1 } })); near(m.v.Dissolve_EdgeColor.y, 0.25, "no scheme colour: the preset's own"); Dissolve.recolor_end(m, 0)
    assert(lib.recolor_tint ~= false and Styles.preset_recolor_tint(lib, false) and Styles.clean_presets(lib).recolor_tint == false)
    assert(Styles.presets_view(lib).recolorTint == false and Styles.preset_recolor_tint(lib, true) and not Styles.preset_recolor_tint(lib, true))
    local M3, Ops3 = require("ArmorVariantManager_Core.Games.RE4.ModelV3"), require("ArmorVariantManager_Core.Games.RE4.OpsV3")
    local full = M3.normalize({ version = 3, palettes = { a = {}, b = {} }, palette_glow = { a = { 2, 0.5, 0 }, b = { 1 }, gone = { 1, 1, 1 } } })
    assert(full.palette_glow.a[1] == 1 and full.palette_glow.b == nil and full.palette_glow.gone == nil)
    assert(Ops3.new_palette(full, "c", "a") and Ops3.rename_palette(full, "a", "d") and Ops3.delete_palette(full, "c"))
    assert(full.palette_glow.d[2] == 0.5 and full.palette_glow.a == nil and full.palette_glow.c == nil)
end

local c = mesh(); local w = wardrobe(c)
w.go("rose", 0.55)
assert(w.swept and c.v.DissolveFX_Switch.x == 1 and c.v.DissolveFX_Switch.y == 1 and c.v.Dissolve_Flag.y == 0 and c.on)
assert(c.v.BaseColor.y == 1 and c.v.LIL_ShadowColor.x == 0.5, "the old colours stay ahead of the front")
near(c.v.Look2_BaseColor.y, 0.4); near(c.v.Look2_ShadowColor.x, 0.2); near(c.v.Look2_ShadowColor.y, 0.5, "unchanged components are carried over")
near(c.v.Dissolve_Rate.x, 0.75); near(c.v.LIL_ShadowStrength, 0.5, "the rest still fades")
w.go("rose", 0.6)
near(c.v.BaseColor.y, 0.4); near(c.v.LIL_ShadowColor.x, 0.2); assert(c.v.LIL_ShadowStrength == 1); idle(c)
-- 走到一半切回去:倒着走,回到开始的颜色
w.go("white", 0.4); local r = c.v.Dissolve_Rate.x
w.go("rose", 0.05); assert(c.v.Dissolve_Rate.x < r and c.v.Dissolve_Rate.x > r - 0.2, "turns round without a jump")
w.go("rose", 0.5); near(c.v.BaseColor.y, 0.4); assert(c.v.LIL_ShadowStrength == 1); idle(c)
-- 走到一半要第三套:先快速走完,再扫第三套,中间不闪
w.go("white", 0.2); w.go("black", 0.05)
near(c.v.Look2_BaseColor.y, 1, "still showing the running one")
w.go("black", 0.3); near(c.v.BaseColor.y, 1, "the running one was finished first"); near(c.v.Look2_BaseColor.y, 0)
w.go("black", 1.2); near(c.v.BaseColor.y, 0); near(c.v.LIL_ShadowColor.x, 0.5); idle(c)

-- 换贴图:等加载好再扫,新贴图走在 Look2_BaseMap,走完才换原槽
local t = mesh(); local wt = wardrobe(t)
pending = { mesh = t, j = 0, holder = tex("b/black.tex"), after = now + 0.35 }
wt.go("rose", 0.3)
assert(t.v.Dissolve_Rate.x == 0 and t.v.Look2_UseBaseMap == 0 and t.tex[1].path == "a/base.tex", "waits for the texture")
wt.go("rose", 0.6)
assert(t.v.Dissolve_Rate.x > 0.3 and t.v.Look2_UseBaseMap == 1 and t.tex[3].path == "b/black.tex" and t.tex[1].path == "a/base.tex")
wt.go("rose", 0.7); assert(t.tex[1].path == "b/black.tex" and committed == 1); idle(t)

-- 混合模式要变、旧模板、没有方向的材质:不扫
local d = mesh(); local wd = wardrobe(d); wd.discrete = { Mode = true }
NAMES.mode = { Coat = { BaseColor = { x = 0 }, Mode = 1 } }
wd.go("mode", 0.1); assert(wd.swept == false and d.v.BaseColor.x == 0); idle(d)
local o = mesh("x/RE4_lilToon2_Dissolve.mmtr"); local wo = wardrobe(o)
wo.go("rose", 0.1); assert(wo.swept == false); idle(o)

-- 扫到一半被脱掉:让位给换装,结束后颜色是新的
local s = mesh(); local ws = wardrobe(s)
ws.go("rose", 0.6); switch(s, false, "shards")
assert(s.v.DissolveFX_Switch.y == 0 and s.v.Dissolve_Rate.x == 0, "the outfit change starts from a whole material")
ws.go("rose", 0.05); near(s.v.BaseColor.y, 0.4, "past half way: already the new colour")
ws.go("rose", 1.2); assert(s.on == false); near(s.v.BaseColor.y, 0.4); idle(s)
-- 正在出现的材质一开始就是新颜色,正在消失的保持旧颜色
local a, b = mesh(), mesh(); a.on = false; local wa, wb = wardrobe(a), wardrobe(b)
switch(a, true, "shards"); switch(b, false, "shards")
local plan = Palette.fade_begin(a, ROSE, wa.state, {})
local plan2 = Palette.fade_begin(b, ROSE, wb.state, {})
local extra = mesh(); local plan3 = Palette.fade_begin(extra, ROSE, {}, {})
local fade = { plans = { a = { mesh = a, plan = plan }, b = { mesh = b, plan = plan2 }, e = { mesh = extra, plan = plan3 } }, dur = 1, elapsed = 0, last = now, pal = ROSE }
assert(rc.begin(fade, "p", a, "绯", function() return true end) and #fade.sweeps == 1)
now = now + 0.05; rc.step(fade); near(a.v.BaseColor.y, 0.4); near(b.v.BaseColor.y, 1)
-- 没人推进(目标离场):超时复位
run(0.7); idle(extra)
-- 定位预览立即复位
local z = mesh(); local wz = wardrobe(z); wz.go("rose", 0.3); Dissolve.reset_mesh(z); idle(z)

print("PASS: RE4 DissolveFX presets and kits, eased transitions, one front for both outfits, recolour sweep, reverse, hurry, textures, hand-over and lease")
