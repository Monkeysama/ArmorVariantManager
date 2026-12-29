local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path
local now, refs, loads, scans, writes = 0, 0, 0, 0, 0
local errors = {}
sdk = {
    find_type_definition = function() end,
    is_managed_object = function(m) return m.live end,
    create_resource = function(_, path)
        if path == "missing.tex" then return nil end
        loads = loads + 1
        return {
            add_ref = function(self) refs = refs + 1; return self end,
            release = function() refs = refs - 1 end,
            create_holder = function()
                return { add_ref = function(self) return self end, path = path }
            end
        }
    end
}
local T = require("ArmorVariantManager_Core.Games.RE4.TextureOverrides")
local M = require("ArmorVariantManager_Core.Games.RE4.ModelV3")
local function mesh(orig)
    local m = {live = true, values = {orig, orig}}
    function m:call(method, j, k, h)
        if method == "get_Valid" then return true
        elseif method == "get_GameObject" then return self
        elseif method == "get_MaterialNum" then scans = scans + 1; return 2
        elseif method == "getMaterialName" then return j == 0 and "Jacket" or "Dress"
        elseif method == "getMaterialTextureNum" then return 1
        elseif method == "getMaterialTextureName" then return "BaseDielectricMap"
        elseif method == "getMaterialTexture" then return {call = function() return self.values[j + 1] end}
        elseif method == "setMaterialTexture" then self.values[j + 1] = h.path; writes = writes + 1
        else error(method) end
    end
    return m
end
local runtime = T.new({
    slots = function() return {"body", "armor"} end,
    get_mesh = function(source, part) return source[part] end
}, function(where, err) errors[#errors + 1] = where .. tostring(err) end, function() return now end)
local api = runtime.api
local cfg = { version = 3, armor_mirrors_body = true, palette_active = "dark",
    palette = {body = {Jacket = {Scale = 1}}},
    palettes = {
        dark = {textures = {body = {Jacket = {BaseDielectricMap = "black.tex"}, Dress = {BaseDielectricMap = "blue.tex"}}}},
        light = {textures = {body = {Jacket = {BaseDielectricMap = false}}}},
    }}
M.normalize(cfg)
M.normalize(cfg)
assert(cfg.palettes.dark.body.Jacket.Scale == 1)
assert(not M.palette_of(cfg, {"dark"}).textures)
assert(not M.palette_blend_of(cfg, {"dark"}, {1}).textures)
local mask = {{body = {Jacket = true}}}
local names = {"dark"}
local source = {body = mesh("white.tex"), armor = mesh("armor.tex")}
local changed = {}
runtime.on_changed = function(m, j)
    if m == source.body or m == source.armor then
        assert(j == 0)
        changed[m] = (changed[m] or 0) + 1
    end
end
local function step(refresh, weights)
    runtime.update("p", "Leon", source, cfg, names, mask, weights, refresh, weights ~= nil)
    runtime.finish({{id = "p"}})
end
step(true)
assert(writes == 0 and loads == 3)
now = 1
step(false)
assert(source.body.values[1] == "black.tex" and source.armor.values[1] == "black.tex")
assert(source.body.values[2] == "white.tex" and writes == 2)
for i = 1, 100 do step(false, {0.8}) end
assert(scans == 2 and loads == 3 and writes == 2)
assert(changed[source.body] == 1 and changed[source.armor] == 1, "only notify the palette for actual writes")
assert(api.set("Leon", "body", "Jacket", "BaseDielectricMap", "red.tex"))
step(false)
now = 2
step(false)
assert(source.body.values[1] == "red.tex" and source.armor.values[1] == "black.tex")
assert(not api.replace("Leon", {body = {Jacket = {BaseDielectricMap = "../bad.tex"}}}))
assert(api.clear("Leon"))
step(false)
assert(source.body.values[1] == "black.tex")
names = {"dark", "light"}
step(true)
assert(source.body.values[1] == "white.tex" and source.armor.values[1] == "armor.tex" and refs == 0)
assert(changed[source.body] == 4 and changed[source.armor] == 2, "restore invalidates the binding too")
runtime.on_changed = nil
names = {"dark"}
step(true)
-- Cancel a pending batch before it can touch a mesh.
names = {}
step(true)
now = 3
step(false)
assert(source.body.values[1] == "white.tex" and refs == 0)
names = {"dark"}
step(true)
now = 4
step(false)
source.body.live = false
source.body = mesh("second.tex")
step(true)
assert(source.body.values[1] == "black.tex")
step(false, {0.1})
assert(source.body.values[1] == "second.tex")
assert(api.set("Leon", "body", "Jacket", "BaseDielectricMap", "missing.tex"))
step(false)
assert(#errors == 1 and errors[1]:find("missing.tex", 1, true))
assert(api.clear("Leon"))
step(false)
now = 5
step(false)
assert(source.body.values[1] == "black.tex")
source.body.values[1] = "other.tex"
runtime.finish({})
assert(source.body.values[1] == "other.tex" and source.armor.values[1] == "armor.tex")
assert(refs == 0 and #errors == 1)
-- Two live targets can share one loaded texture but own distinct originals.
assert(not api.set("Leon", "bad", "Jacket", "BaseDielectricMap", "black.tex"))
assert(api.replace("Leon", {body = {Jacket = {BaseDielectricMap = "custom.tex"}}}))
local a, b = {body = mesh("a.tex")}, {body = mesh("b.tex")}
local function both()
    runtime.update("a", "Leon", a, cfg, {}, nil, nil, false)
    runtime.update("b", "Leon", b, cfg, {}, nil, nil, false)
    runtime.finish({{id = "a"}, {id = "b"}})
end
both()
now = now + 1
both()
assert(refs == 3 and a.body.values[1] == "custom.tex" and b.body.values[1] == "custom.tex")
runtime.finish({{id = "b"}})
assert(a.body.values[1] == "a.tex" and b.body.values[1] == "custom.tex" and refs == 2)
assert(api.set("Leon", "body", "Jacket", "BaseDielectricMap", nil))
runtime.update("b", "Leon", b, cfg, {}, nil, nil, false)
runtime.finish({{id = "b"}})
assert(b.body.values[1] == "b.tex" and refs == 0 and #errors == 1)
-- 溶解换色扣住换贴图:加载好也不换,能查到目标;放开后马上换
do
    local src = {body = mesh("white.tex")}
    local c2 = {palettes = {dark = {textures = {body = {Jacket = {BaseDielectricMap = "black.tex"}}}}}}
    local function go(list, refresh, held) runtime.update("q", "Q", src, c2, list, nil, nil, refresh, nil, held); runtime.finish({{id = "q"}}) end
    go({"dark"}, true, true)
    local list, after = runtime.pending("q", "BaseDielectricMap")
    assert(#list == 1 and list[1].mesh == src.body and list[1].j == 0 and list[1].holder.path == "black.tex" and after > now)
    now = now + 1; go({"dark"}, false)
    assert(src.body.values[1] == "white.tex", "held back")
    runtime.release("q")
    assert(src.body.values[1] == "black.tex" and #runtime.pending("q", "BaseDielectricMap") == 0)
    go({}, true, true)      -- 换回原贴图早已加载好,同样要等前沿
    list = runtime.pending("q", "BaseDielectricMap")
    assert(#list == 1 and list[1].holder.path == "white.tex" and src.body.values[1] == "black.tex")
    go({}, false); assert(src.body.values[1] == "black.tex")
    runtime.release("q"); assert(src.body.values[1] == "white.tex")
    runtime.pending("none", "x"); runtime.release("none")
end
print("PASS: RE4 texture schemes, masks, API precedence, HP, warmup cancellation, mesh swap, restore and resource ownership")
