-- 壳层毛皮的毛丝跟随调色和贴图:改写毛丝材质后把毛皮资源取下再装回,每个材质只装一次。
local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path

local FurShell = require("ArmorVariantManager_Core.Games.RE4.FurShell")
local created, broken = 0, false
_G.sdk = {
    typeof = function(n) return n end,
    find_type_definition = function() end,
    is_managed_object = function(v) return type(v) == "table" end,
    create_resource = function(kind, path)
        assert(kind == "via.render.ShellFurResource")
        if broken then return nil end
        created = created + 1
        local r = {}
        function r:add_ref() return self end
        function r:create_holder()
            local h = { path = path }
            function h:add_ref() return self end
            function h:call() return self.path end
            return h
        end
        return r
    end,
}
_G.Vector4f = { new = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end }

local FUR, CLOTH = { "BaseColor", "Fur_HeightCurve" }, { "BaseColor" }
local function fake(shell)
    local mats = { [0] = CLOTH, FUR, FUR }
    local m = { valid = true, log = {}, values = {} }
    local old = { call = function() return "a.sfur" end }
    m.comp = { resource = old }
    function m.comp:call(k, v)
        if k == "get_Resource" then return self.resource end
        assert(k == "set_Resource")
        self.resource = v
        m.log[#m.log + 1] = v and "on" or "off"
    end
    local go = { call = function() return shell ~= false and m.comp or nil end }
    function m:call(k, j, a, b)
        if k == "get_Valid" then return self.valid
        elseif k == "get_GameObject" then return go
        elseif k == "get_MaterialNum" then return 3
        elseif k == "getMaterialName" then return "mat" .. j
        elseif k == "getMaterialVariableNum" then return #mats[j]
        elseif k == "getMaterialVariableName" then return mats[j][a + 1]
        elseif k == "getMaterialVariableType" then return 4
        elseif k == "getMaterialFloat4" then return self.values[j] or { x = 1, y = 1, z = 1, w = 1 }
        elseif k == "setMaterialFloat4" then self.values[j] = b end
    end
    return m
end
local function run(n) for _ = 1, n or 5 do FurShell.update() end end
local function log(m) local s = table.concat(m.log, " "); m.log = {}; return s end

-- 普通材质不管
local m = fake()
FurShell.touch(m, 0); run()
assert(log(m) == "", "cloth materials leave the fur alone")

-- 毛丝材质:一帧里改几个也只装一次,取下后马上装回
FurShell.touch(m, 1); FurShell.touch(m, 2); FurShell.touch(m, 1)
assert(log(m) == "", "waits for the writes to finish")
run()
assert(log(m) == "off on" and m.comp.resource ~= nil, "both materials share one reattach")
for _ = 1, 20 do FurShell.touch(m, 1); run(1) end
assert(log(m) == "", "later writes reach the strands by themselves")
FurShell.touch(m, 1, true); run()
assert(log(m) == "off on", "texture swaps reattach again")

-- 换了材质文件、换了网格实例都要重装;资源只取一次
local id = "a"
FurShell.identity = function() return id end
FurShell.touch(m, 1); run(); assert(log(m) == "off on")
FurShell.touch(m, 1); run(); assert(log(m) == "")
id = "b"
FurShell.touch(m, 1); run(); assert(log(m) == "off on", "new material file")
local n = fake()
FurShell.touch(n, 1); run(); assert(log(n) == "off on", "another mesh")
assert(created == 1, "the resource is created once per path")
FurShell.forget(n)
FurShell.touch(n, 1); run(); assert(log(n) == "off on", "forgotten meshes start over")

-- 没有 ShellFurMesh、网格已销毁:不报错
FurShell.touch(fake(false), 1); run()
local gone = fake()
FurShell.touch(gone, 1); gone.valid = false
gone.comp.call = function() error("destroyed") end
run(); run(60)

-- 资源还没加载好:晚一点再装
local late = fake()
local res = late.comp.resource
late.comp.resource = nil
FurShell.touch(late, 1); run(); assert(log(late) == "")
late.comp.resource = res
run(40); assert(log(late) == "off on", "retries once the fur resource is there")

-- 建不出资源:报错一次,毛丝保持原样
local bad = fake()
bad.comp.resource = { call = function() return "b.sfur" end }
broken = true
FurShell.touch(bad, 1)
local errors = 0
for _ = 1, 100 do if not pcall(FurShell.update) then errors = errors + 1 end end
assert(errors == 1 and log(bad) == "" and bad.comp.resource, "a failed resource never leaves the strands detached")
broken = false

-- 调色写入会通知
local Palette = require("ArmorVariantManager_Core.Games.RE4.Palette")
Palette.on_touch = FurShell.touch
local p = fake()
Palette.apply_mesh(p, { mat1 = { BaseColor = { x = 0.2 } } }, {})
run()
assert(p.values[1].x == 0.2 and log(p) == "off on", "palette writes reach the strands")

-- 光向脚本写的毛丝模板:没有调色也要让毛丝用上网格的副本,只做一次
local lit = fake()
local base = lit.call
function lit:call(k, j, a, b)
    if j == 2 and k == "getMaterialVariableNum" then return 3 end
    if j == 2 and k == "getMaterialVariableName" and a == 2 then return "LIL_Auto_LightDir" end
    return base(self, k, j, a, b)
end
FurShell.follow(lit); run()
assert(lit.values[2] and not lit.values[1] and log(lit) == "off on", "strands follow the light direction")
FurShell.follow(lit); run()
assert(log(lit) == "")
print("re4_fur_shell ok")
