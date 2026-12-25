-- 玩家部件按网格 opt-in。测试不依赖正在运行的 REFramework。
local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path
local HitRecord = require("ArmorVariantManager_Core.Games.RE4.HitRecord")
local now, writes, probes, errors = 0, 0, 0, {}
os.clock = function() return now end
local function texture(path)
    return { path = path, call = function(_, method)
        if method == "ToString" then return "Resource[" .. path .. "]" end
        if method == "get_ResourcePath" then return path end
        error(method)
    end }
end
local function ref(self) return self end
_G.sdk = {
    is_managed_object = function(m) return not m.dead end,
    typeof = function(t) assert(t == "chainsaw.ParentRTTAttacher"); return t end,
    create_resource = function(kind, path)
        assert(kind == "via.render.TextureResource")
        return { add_ref = ref, create_holder = function(_, cls)
            assert(cls == "via.render.TextureResourceHolder")
            local h = texture(path)
            h.add_ref = ref
            return h
        end }
    end,
}
local function mesh()
    local m = { cloth = 0, mats = { "AS_Jacket", "AS_Skin", "Plain" },
        textures = { texture("null.tex"), texture("skin.tex") } }
    m.go = { call = function(_, method, cls)
        if method == "get_Valid" then return true end
        assert(method == "getComponent(System.Type)" and cls == "chainsaw.ParentRTTAttacher")
        probes = probes + 1
        return m.attacher
    end }
    function m:call(method, j, k, v)
        assert(not self.dead)
        if method == "get_Valid" then return not self.detached end
        assert(not self.detached, "component detached but managed wrapper still exists")
        if method == "get_GameObject" then return m.go end
        if method == "get_MaterialNum" then return #m.mats end
        if method == "getMaterialName" then return m.mats[j+1] end
        if method == "getMaterialVariableNum" then return 2 end
        if method == "getMaterialVariableName" then return k == 1 and "Cloth_ON" or "Other" end
        if method == "getMaterialFloat" then assert(k == 1); return j == 0 and m.cloth or 0 end
        if method == "getMaterialTextureNum" then return j == 2 and 1 or 2 end
        if method == "getMaterialTextureName" then return k == 1 and "RecordSys_rtt" or "Base" end
        assert(k == 1 and j < 2)
        if method == "getMaterialTexture" then return m.textures[j+1] end
        assert(method == "setMaterialTexture")
        writes = writes + 1
        m.textures[j+1] = texture(v.path)
    end
    return m
end

local utils = { slots = function() return {"body", "armor"} end, get_mesh = function(s, k) return s[k] end }
local report = function(key, msg) errors[#errors+1] = key .. ": " .. tostring(msg) end
assert(HitRecord.new({name="RE9"}, utils, report) == nil)
assert(HitRecord.new({name="Onimusha"}, utils, report) == nil)
local api = HitRecord.new({name="RE4"}, utils, report)
local body = mesh()
local source = { body = body, armor = body }
local targets = { {id="player:Leon", source=source}, {id="puppet:Leon", source={body=mesh()}} }
local function tick(dt, replaced)
    now = now + dt
    api.tick(targets, true, replaced)
    assert(#errors == 0, errors[1])
end

tick(0); assert(writes == 0 and probes == 1, "no component; one probe per unique player mesh")
body.attacher = { get_field = function(_, field) assert(field == "useRTT"); return body.rtt end }
tick(1); assert(writes == 0, "not yet attached")
body.rtt = texture("first.rtex")
tick(1); assert(writes == 0, "vanilla opt-out")
body.cloth = 0.2
tick(0.1); assert(writes == 0 and probes == 3, "no per-frame scan")
api.invalidate(); tick(0)
assert(writes == 2 and body.textures[2].path == "first.rtex", "bind the entire opted-in mesh")
tick(1); assert(writes == 2, "different holders with the same ToString do not need another write")
body.rtt = texture("second.rtex")
tick(1); assert(writes == 4 and body.textures[1].path == "second.rtex")
body.textures[1] = texture("replacement.tex")
tick(0, true); assert(writes == 5, "set_Material invalidates even with the same material name")
api.tick(targets, false)
assert(writes == 7 and body.textures[1].path == "replacement.tex" and body.textures[2].path == "skin.tex")
body.textures[1] = texture("second.rtex")
tick(0); assert(writes == 8)
api.reset(); assert(writes == 9 and body.textures[1].path == "second.rtex", "leave pre-bound textures alone")
tick(0)
body.textures[2] = texture("external.tex")
api.reset(); assert(writes == 10 and body.textures[2].path == "external.tex", "do not overwrite later changes")
tick(0)
body.cloth = 0
tick(1); assert(body.textures[2].path == "external.tex", "restore on opt-out")
body.cloth = 1
tick(1); api.tick({}, true)
assert(body.textures[2].path == "external.tex", "target left")
tick(0); body.detached = true; api.reset()
tick(1)
body.detached, body.textures[2] = nil, texture("external.tex")
tick(1); body.dead = true; api.reset()
assert(#errors == 0, errors[1])
print("PASS: RE4 hit records, delayed RTT, whole-mesh opt-in, material/RTT changes, ownership, reset and profile isolation")
