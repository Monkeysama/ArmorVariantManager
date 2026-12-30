-- 壳层毛皮随分界线变长、缩短;切回上一套时分界线原路返回。
local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path

_G.Vector4f = { new = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end }
local now = 100
os.clock = function() return now end
local Dissolve = require("ArmorVariantManager_Core.Games.RE4.Dissolve")
local Styles = require("ArmorVariantManager_Core.Games.RE4.DissolveStyles")

_G.sdk = { is_managed_object = function() return true end, typeof = function(n) return n end }
local FUR, CLOTH = { "BaseColor", "Fur_HeightCurve" }, { "Dissolve_Rate", "Dissolve_Flag" }
local LENGTH = 0.016
local function fake(...)
    local mats = { ... }
    local m = { enabled = {}, values = {}, names = {} }
    for i = 1, #mats do m.names[i - 1] = "mat" .. i end
    local shells = {}
    for i = 1, #mats do
        if mats[i] == FUR then
            local p = { h = LENGTH }
            function p:call(k, a)
                if k == "get_MaterialName" then return m.names[i - 1] elseif k == "get_ShellHeight" then return self.h
                elseif k == "set_ShellHeight" then self.h = a end
            end
            shells[#shells + 1], m.shell = p, p
        end
    end
    local comp = {}
    function comp:call(k, a) if k == "getFurParametersCount" then return #shells elseif k == "getFurParameters" then return shells[a + 1] end end
    local go = {}
    function go:call(k, t) if k == "getComponent(System.Type)" and t == "via.render.ShellFurMesh" then return comp end end
    function m:get_address() return self end
    function m:call(method, j, a, b)
        local vars = j and mats[j + 1]
        if method == "getMaterialVariableType" then return 4
        elseif method == "getMaterialTextureNum" then return 0
        elseif method == "get_Valid" then return true
        elseif method == "get_GameObject" then return go
        elseif method == "getMaterialName" then return self.names[j]
        elseif method == "get_MaterialNum" then return #mats
        elseif method == "getMaterialVariableNum" then return #vars
        elseif method == "getMaterialVariableName" then return vars[a + 1]
        elseif method == "getMaterialFloat4" then return self.values[j .. "_" .. a] or { x = 1, y = 0, z = 0, w = 0 }
        elseif method == "setMaterialFloat4" then self.values[j .. "_" .. a] = b
        elseif method == "setMaterialsEnable" then self.enabled[j] = a end
    end
    return m
end
local function near(a, b) return math.abs(a - b) < 1e-3 end
-- 全长记作 2
local function raw(m) return m.shell.h / LENGTH * 2 end
local function len(m, j) return m.enabled[j] and raw(m) or 0 end
local function set(m, j, want, how, instant)
    Dissolve.use(how); Dissolve.set_material(m, j, want, m.enabled[j], instant); Dissolve.use(nil)
end
local function tick(n) for _ = 1, n do now = now + 0.05; Dissolve.update() end end
local ON = { enabled = true, dur = 1.0, forward = true }

-- 没有位置(也没有内置样式):最后长出、最先缩回
local m = fake(CLOTH, CLOTH, FUR)
m.enabled = { [0] = true, [1] = false, [2] = false }
Dissolve.update()
local function outfit(new, how) set(m, 0, not new, how); set(m, 1, new, how); set(m, 2, new, how) end
outfit(true, ON)
assert(m.enabled[2] == false, "stays off until it grows")
tick(15); outfit(true, ON); assert(near(len(m, 2), 0), "still flat at 75 percent")
-- 第二帧起归别的层写、没有过渡设置,也不能提前显示
outfit(true, nil); assert(near(len(m, 2), 0), "a later writer without a transition does not end the growth")
tick(3); assert(len(m, 2) > 0.2 and len(m, 2) < 1.9, "growing near the end")
tick(4); assert(near(len(m, 2), 2) and not Dissolve.any_running(), "full length at the end")
outfit(false, ON); tick(2); assert(len(m, 2) > 0.2 and len(m, 2) < 1.9, "shrinks first")
local before = len(m, 2)
outfit(true, ON); assert(near(len(m, 2), before), "a reversal continues from the current length")
tick(25); assert(near(len(m, 2), 2))
outfit(false, ON); tick(25)
assert(m.enabled[2] == false and near(raw(m), 2), "the length is restored once hidden")

-- 瞬间开关与复位
set(m, 2, true, ON); tick(4); set(m, 2, true, nil, true)
assert(near(len(m, 2), 2) and not Dissolve.is_animating(m, 2), "instant change shows the full length")
set(m, 2, false, nil); set(m, 2, true, ON); tick(4); Dissolve.reset_mesh(m)
assert(near(raw(m), 2), "reset_mesh restores the length")

-- 血量驱动
local d = fake(FUR); d.enabled[0] = true
local function drive(on, p) Dissolve.drive_material(d, 0, on, p, d.enabled[0]) end
drive(false, 0); assert(near(len(d, 0), 2))
drive(false, 0.1); assert(len(d, 0) > 0.2 and len(d, 0) < 1.9)
drive(false, 0.5); assert(near(len(d, 0), 0))
drive(false, 1); assert(d.enabled[0] == false)
drive(true, 0.95); assert(len(d, 0) > 0.2 and len(d, 0) < 1.9)
drive(true, 1); assert(near(len(d, 0), 2))

-- 世界方向 + 高度范围:按分界线扫过的位置生长
local lib = { default = "v", items = { v = { scan = { mode = "world", yaw = 0, pitch = -90, height = 1, length = 2 },
    fx = { on = true, curve = "linear", ahead = 0.1, behind = 0.1 }, edge = {} } } }
local presets = Styles.clean_presets(lib)
Dissolve.styles = Styles.new({ load_texture = function() end, presets = function() return presets end,
    masters = function() return {} end, resource = function() end, position = function() return { x = 0, y = 0, z = 0 } end })
local plan = Dissolve.styles.fur_plan(nil, { 1.4, 1.6 })
assert(plan.fx and near(plan.from, (0.2 + 0.1) / 1.2) and near(plan.to, (0.3 + 0.1) / 1.2), "height range turns into front positions")
assert(Dissolve.styles.fur_plan(nil, nil).from == nil)
local function run(name, show, reverse)
    local f = fake(FUR); f.names[0] = name; f.enabled[0] = not show
    set(f, 0, show, { enabled = true, dur = 1, forward = true, reverse = reverse })
    local a, b, last
    for t = 1, 20 do
        local v = len(f, 0)
        assert(not last or (show and v >= last - 1e-6 or not show and v <= last + 1e-6), "length moves one way"); last = v
        if v > 0.01 and v < 1.99 then a = a or t; b = t end
        now = now + 0.05; Dissolve.update()
    end
    tick(2); assert(f.enabled[0] == show and near(raw(f), 2))
    return a / 20, b / 20
end
Dissolve.fur_ranges = { high = { 1.4, 1.6 }, low = { 0.3, 0.4 } }
local h1, h2 = run("high", true, false); local l1, l2 = run("low", true, false)
assert(h1 > 0.3 and h2 < 0.65 and l1 > h2, "from top to bottom the high fur grows first")
local h3, h4 = run("high", false, true); local l3, l4 = run("low", false, true)
assert(l4 < h3 and h4 < 0.75, "on the way back the low fur shrinks first")
local h5, h6 = run("high", false, false)
assert(h6 <= 0.35, "leaving downwards: gone before the front arrives")

-- 分界线原路返回:两套衣服各自的写法与正放相同,比例倒着走
local FX = { "Dissolve_Rate", "Dissolve_Flag", "Dissolve_Edge", "Dissolve_EdgeColor", "Dissolve_Misc", "Dissolve_Limb",
    "DissolveFX_Switch", "DissolveFX_Color2", "DissolveFX_Ahead", "DissolveFX_Behind", "DissolveFX_Rim" }
local c = fake(FX, FX); c.enabled = { [0] = true, [1] = false }
local FXM = "MasterMaterial/RE4_lilToon2_DissolveFX.mmtr"
Dissolve.styles = Styles.new({ load_texture = function() end, presets = function() return presets end,
    masters = function() return { mat1 = FXM, mat2 = FXM } end, resource = function() return FXM end,
    position = function() return { x = 0, y = 0, z = 0 } end, vec4 = Vector4f.new })
Dissolve.resource = function() return FXM end
Dissolve.register_effect_provider(Dissolve.styles.provider)
local function pass(new, reverse)
    local how = { enabled = true, dur = 1, forward = true, reverse = reverse }
    set(c, 0, not new, how); set(c, 1, new, how); tick(6)
    local out = { c.values["0_0"].x, c.values["1_0"].x, c.values["0_1"] and c.values["0_1"].y, c.values["1_1"] and c.values["1_1"].y }
    tick(20); return out
end
local a, b = pass(true, false), pass(false, true)
assert(near(a[1], a[2]) and near(a[1], 0.3) and a[3] == 0 and a[4] == 1, "both outfits share one front")
assert(near(b[1], b[2]) and near(b[1], 0.7) and b[3] == 0 and b[4] == 1, "the same front runs backwards")
print("re4 dissolve fur ok")
